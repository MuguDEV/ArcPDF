package com.arcpdf.build

import org.gradle.api.DefaultTask
import org.gradle.api.file.ConfigurableFileCollection
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.FileSystemOperations
import org.gradle.api.provider.MapProperty
import org.gradle.api.provider.ListProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.IgnoreEmptyDirectories
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import org.gradle.process.ExecOperations
import java.io.File
import javax.inject.Inject

/**
 * Builds libarcpdf_indexer.so for one ABI in <outputDirectory>/<abi>/.
 *
 * Gradle tracks local outputs. Cargo manages the separate compiler cache.
 */
abstract class BuildRustAbiTask @Inject constructor(
    private val execOperations: ExecOperations,
    private val fileSystemOperations: FileSystemOperations,
) : DefaultTask() {

    @get:Input abstract val abi: Property<String>
    @get:Input abstract val rustTarget: Property<String>
    @get:Input abstract val clangPrefix: Property<String>
    @get:Input abstract val minSdk: Property<Int>
    @get:Input abstract val ndkVersion: Property<String>
    @get:Input abstract val cargoExecutable: Property<String>
    @get:Input abstract val toolchainVersion: Property<String>

    /** Features passed to cargo, sorted for a stable input value. */
    @get:Input abstract val cargoFeatures: ListProperty<String>

    /** Compiler flag environment (RUSTFLAGS and friends) that changes the produced binary. */
    @get:Input abstract val compilerFlags: MapProperty<String, String>

    @get:Input abstract val sdkPath: Property<String>

    /** Cargo.toml, Cargo.lock, build.rs, Cargo config files and the crate sources. */
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    @get:IgnoreEmptyDirectories
    abstract val crateInputs: ConfigurableFileCollection

    @get:Internal abstract val crateDirectory: DirectoryProperty
    @get:Internal abstract val cargoTargetDirectory: DirectoryProperty

    /** CARGO_BUILD_JOBS budget; does not change the produced binary, so it is not an input. */
    @get:Internal abstract val cargoJobs: Property<Int>

    @get:OutputDirectory abstract val outputDirectory: DirectoryProperty

    @TaskAction
    fun build() {
        val target = rustTarget.get()
        val os = System.getProperty("os.name").lowercase()
        val host = when {
            os.startsWith("windows") -> "windows-x86_64"
            os.startsWith("mac") -> "darwin-x86_64"
            os.startsWith("linux") -> "linux-x86_64"
            else -> error("Unsupported Android NDK host: $os")
        }
        val ndkBin = File(sdkPath.get(), "ndk/${ndkVersion.get()}/toolchains/llvm/prebuilt/$host/bin")
        val windows = host.startsWith("windows")
        val llvmAr = ndkBin.resolve(if (windows) "llvm-ar.exe" else "llvm-ar")
        val clangSuffix = if (windows) ".cmd" else ""
        val clang = ndkBin.resolve("${clangPrefix.get()}${minSdk.get()}-clang$clangSuffix")
        require(clang.isFile && llvmAr.isFile) { "NDK clang or llvm-ar is missing in $ndkBin" }

        val envTriple = target.replace('-', '_')
        val cargoTarget = cargoTargetDirectory.get().asFile
        val crate = crateDirectory.get().asFile
        val features = cargoFeatures.get()

        val command = mutableListOf(cargoExecutable.get(), "build", "--release", "--locked", "--target", target)
        if (features.isNotEmpty()) command += listOf("--features", features.joinToString(","))

        execOperations.exec {
            workingDir = crate
            commandLine(command)
            environment("CARGO_TARGET_${envTriple.uppercase()}_LINKER", clang.absolutePath)
            environment("CC_$envTriple", clang.absolutePath)
            environment("AR_$envTriple", llvmAr.absolutePath)
            environment("CARGO_TARGET_DIR", cargoTarget.absolutePath)
            environment("CARGO_BUILD_JOBS", cargoJobs.get().toString())
        }

        val indexer = cargoTarget.resolve("$target/release/libarcpdf_indexer.so")
        val rustAbi = RustAbi.all.first { it.abi == abi.get() }
        ElfValidator.validate(indexer, rustAbi)
        val destination = outputDirectory.get().dir(abi.get())
        fileSystemOperations.sync {
            from(indexer)
            into(destination)
        }
    }
}
