# Phase 2.5 Android build

## Build and outputs

Run `tool/build_android.sh full` or `./tool/build_android.ps1 full`. The
command invokes Flutter once and assembles one release variant. Flutter enables
ABI splits and the app's Gradle configuration also enables AGP's universal
output for that assemble.

| Output in `build/app/outputs/flutter-apk/` | ABI coverage |
| --- | --- |
| `app-release.apk` | `arm64-v8a`, `armeabi-v7a`, `x86_64` |
| `app-arm64-v8a-release.apk` | `arm64-v8a` |
| `app-armeabi-v7a-release.apk` | `armeabi-v7a` |
| `app-x86_64-release.apk` | `x86_64` |

The APKs share the signing configuration and build name. The universal APK
uses the base version code and the three ABI APKs retain Flutter's version-code
offsets. Obfuscation symbols go to `build/symbols/full`. Keep these symbols with
the matching release for crash diagnosis. The release workflow assembles the
APKs first and packages the AAB for Play in a separate Gradle invocation using
the same build name, build number, targets, and symbol directory.

The scripts also offer `debug`, `preview`, and `preview-compressed` for ARM64.
They pass additional arguments to Flutter, including `--no-pub` for callers that
have already run `flutter pub get`. Normal local runs use Flutter's dependency
resolution. The `full` command always builds all three supported ABIs. For
other ABI selections, call Flutter with the matching `--target-platform`.
Direct Gradle runs can set `ARCPDF_ABIS` to infer Flutter targets. When both
values are set, `ARCPDF_ABIS` must cover all selected Flutter targets.

## Cache and incremental behavior

- **Flutter and Dart packages.** GitHub Actions caches the Flutter SDK and pub
  cache with `subosito/flutter-action`. The build workflows resolve dependencies
  once before running Flutter with `--no-pub`.
- **Gradle.** Local and CI builds enable the Gradle build cache, parallel
  execution, and the daemon. `gradle/actions/setup-gradle` restores Gradle
  state. Preview runs can save and restore state scoped to their branch. The
  release workflow saves on `Main`. The configuration cache stays disabled for
  Flutter plugin compatibility. `tool/ci_gradle_workers.sh` selects a worker
  count from CPU count and RAM and budgets Cargo jobs.
- **Rust.** `buildRustIndexerArm64`, `buildRustIndexerArmV7`, and
  `buildRustIndexerX64` produce ABI-scoped JNI directories under
  `build/app/generated/rustJni/`. Gradle tracks crate inputs, Rust/Cargo
  version, compiler flags, features, and the NDK version. Cargo reuses its
  compiler cache under `.arc-build/cargo-target/<triple>` and CI restores
  per-ABI caches with `Swatinem/rust-cache`. Set `ARCPDF_RUST_TARGET_DIR` to
  relocate that cache or `ARCPDF_CARGO_JOBS` to override Cargo's budget.
- **PDFium.** The selected variant's Flutter native-assets hook downloads the
  pinned PDFium libraries. Its staging task validates their ELF headers, ABI
  and segment alignment and copies them to
  `build/app/generated/pdfiumJni/<variant>/`. Gradle can reuse the staged
  outputs. CI caches the hook's Android libraries by ABI set and
  `pubspec.lock`, so dependency changes use a new cache key. The Rust compiler
  tasks can run independently of the Flutter hook.
- **Android SDK.** `tool/setup_android_sdk.sh` installs only the missing
  platform, build-tools and NDK packages. Set `ARCPDF_SKIP_PRECACHE=1` to
  skip Flutter engine precaching. The build scripts preserve build outputs
  between runs.

## CI and release verification

`packaging_compare.yml` runs on PRs that touch build inputs and checks all four
APKs for both modern and compressed native packaging. Manual runs default to
ARM64 and can opt into all ABIs or an AAB comparison. It uses a throwaway key.
Its strict validator checks the APK contents, native libraries, packaged
alignment, and signing. Use `packaging_validate.yml` to revalidate the
artifact from an earlier run by run ID.

`preview.yml` provides downloadable, throwaway-signed APKs without publishing a
release. Select `all` to get four APKs. `auto_release.yml` on `Main` builds
production-signed files, validates checksums, APK ABI coverage, ZIP alignment
and certificates, then publishes the GitHub release. The production keystore
is supplied by repository secrets.

## Measuring rebuilds

Run `time tool/build_android.sh full` twice from the same checkout using the
same toolchain and flags. To measure partial rebuilds, repeat after a Dart
change and after a Rust change. Gradle's task output shows which Rust tasks
were up to date. Compare only runs with the same inputs, host, and cache state.
