package com.arcpdf.build

import org.gradle.api.DefaultTask
import org.gradle.api.file.ConfigurableFileCollection
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.FileSystemOperations
import org.gradle.api.provider.ListProperty
import org.gradle.api.tasks.CacheableTask
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import javax.inject.Inject

/** Stages the Android PDFium binary from the Flutter native-assets hook as a JNI library. */
@CacheableTask
abstract class StagePdfiumTask @Inject constructor(
    private val fileSystemOperations: FileSystemOperations,
) : DefaultTask() {
    @get:Input abstract val abis: ListProperty<String>

    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val pdfiumLibraries: ConfigurableFileCollection

    @get:OutputDirectory abstract val outputDirectory: DirectoryProperty

    @TaskAction
    fun stage() {
        val files = pdfiumLibraries.files.associateBy { it.parentFile.name }
        val libraries = abis.get().associateWith { abi ->
            val rustAbi = RustAbi.all.single { it.abi == abi }
            files.getValue("android-${rustAbi.pdfiumArch}").also {
                ElfValidator.validate(it, rustAbi)
            }
        }
        fileSystemOperations.sync {
            into(outputDirectory)
            libraries.forEach { (abi, library) -> from(library) { into(abi) } }
        }
    }
}
