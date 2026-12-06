package com.arcpdf.build

import java.io.File
import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.zip.ZipFile
import org.gradle.api.DefaultTask
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.provider.ListProperty
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.TaskAction

abstract class StageLibreOfficeTask : DefaultTask() {
    @get:Input abstract val abis: ListProperty<String>
    @get:Internal abstract val downloadDirectory: DirectoryProperty
    @get:OutputDirectory abstract val assets: DirectoryProperty
    @get:OutputDirectory abstract val libraries: DirectoryProperty

    private data class Archive(val versionCode: Int, val sha256: String)

    // F-Droid's LibreOffice Viewer 26.2.7.3 release, one APK per ABI.
    private val archives = mapOf(
        "arm64-v8a" to Archive(135, "e921bfb14170824572eb1e33643538803681226427948c245084f5e6356c3775"),
        "armeabi-v7a" to Archive(134, "010ce43e7b6e9bcbe1e4fc6d3096d4d93f35f83338594800fae748d07cb3757e"),
        "x86_64" to Archive(133, "4c1162398ce8d96ff9dad91165945892f7f57428f3a59a08085d9dd39c125469"),
    )

    @TaskAction
    fun stage() {
        val assetsDirectory = assets.get().asFile
        val librariesDirectory = libraries.get().asFile
        assetsDirectory.deleteRecursively()
        librariesDirectory.deleteRecursively()
        abis.get().forEachIndexed { index, abi ->
            ZipFile(download(archives.getValue(abi))).use { archive ->
                val entries = archive.entries().asSequence().filterNot { it.isDirectory }
                for (entry in entries) {
                    val name = entry.name
                    val destination = when {
                        name.startsWith("lib/$abi/") && name.endsWith(".so") ->
                            File(librariesDirectory, name.removePrefix("lib/"))
                        index == 0 && assetRoots.any(name::startsWith) ->
                            File(assetsDirectory, name.removePrefix("assets/"))
                        else -> continue
                    }
                    check(destination.canonicalPath.startsWith(
                        (if (name.startsWith("lib/")) librariesDirectory else assetsDirectory)
                            .canonicalPath + File.separator,
                    )) { "Invalid LibreOffice archive path: $name" }
                    destination.parentFile.mkdirs()
                    archive.getInputStream(entry).use { input ->
                        destination.outputStream().buffered().use { output -> input.copyTo(output) }
                    }
                }
            }
            check(File(librariesDirectory, "$abi/liblo-native-code.so").isFile) {
                "LibreOffice native library is missing for $abi."
            }
        }
        check(File(assetsDirectory, "unpack/program/sofficerc").isFile)
    }

    private fun download(archive: Archive): File {
        val directory = downloadDirectory.get().asFile.apply { mkdirs() }
        val filename = "org.documentfoundation.libreoffice_${archive.versionCode}.apk"
        val target = File(directory, filename)
        if (target.isFile && digest(target) == archive.sha256) return target

        val connection = URI("https://f-droid.org/repo/$filename").toURL().openConnection().apply {
            connectTimeout = 30_000
            readTimeout = 60_000
        }
        val temporary = Files.createTempFile(directory.toPath(), "libreoffice-", ".apk").toFile()
        try {
            connection.getInputStream().use { input ->
                temporary.outputStream().buffered().use { output -> input.copyTo(output) }
            }
            check(digest(temporary) == archive.sha256) {
                "SHA-256 mismatch for the LibreOffice archive $filename."
            }
            Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            return target
        } finally {
            temporary.delete()
        }
    }

    private fun digest(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buffer = ByteArray(64 * 1024)
            var count = input.read(buffer)
            while (count != -1) {
                digest.update(buffer, 0, count)
                count = input.read(buffer)
            }
        }
        return java.util.HexFormat.of().formatHex(digest.digest())
    }

    private companion object {
        val assetRoots = listOf("assets/program/", "assets/share/", "assets/unpack/")
    }
}
