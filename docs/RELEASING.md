# ArcPDF release guide

Install ArcPDF from the [latest stable GitHub release](https://github.com/MuguDEV/ArcPDF/releases/latest).
Choose the universal APK if you are unsure which ABI your Android device uses.

| Release asset | Purpose |
| --- | --- |
| `ArcPDF-<tag>-universal.apk` | Install on any of the three supported Android ABIs |
| `ArcPDF-<tag>-arm64-v8a.apk` | Install on 64-bit ARM |
| `ArcPDF-<tag>-armeabi-v7a.apk` | Install on 32-bit ARM |
| `ArcPDF-<tag>-x86_64.apk` | Install on 64-bit x86 |
| `ArcPDF-<tag>.aab` | Publish through Google Play |
| `SHA256SUMS.txt` | Verify the APK and AAB downloads |

To check a single download, compare the hash from `sha256sum <file>` with
that file's entry in `SHA256SUMS.txt`. On PowerShell, use
`Get-FileHash <file> -Algorithm SHA256`. To verify every asset at once on
Linux, put all the files in one directory and run
`sha256sum --check --strict SHA256SUMS.txt`.

## Publish a stable release

1. Confirm the changes have passed [CI](https://github.com/MuguDEV/ArcPDF/actions/workflows/ci.yml)
   and are merged into `Main`.
2. Open [ArcPDF Release](https://github.com/MuguDEV/ArcPDF/actions/workflows/auto_release.yml)
   in GitHub Actions, choose **Run workflow**, select `Main`, and choose the
   version bump. Choose **patch** for fixes, **minor** for compatible features,
   or **major** for a breaking change.
3. Wait for the build, validation, and publish jobs. The workflow commits the
   version bump to `pubspec.yaml` and publishes the verified assets at the
   matching `v<version>` tag. GitHub marks that release **Latest** so the in-app
   updater can find it.
4. Check the [latest release page](https://github.com/MuguDEV/ArcPDF/releases/latest)
   for the universal APK, three per-ABI APKs, AAB, and checksum manifest.

A regular push to `Main` also produces production-signed assets at
`v<version>-build.<run-number>`. The manually dispatched stable release updates
the **Latest** designation. The APK assemble builds all four APKs together.
Gradle packages the AAB in a separate invocation with matching version and
signing settings.

## Production signing and validation

Set these repository Actions secrets using the release keystore already
associated with ArcPDF distribution:

| Secret | Value |
| --- | --- |
| `ARCPDF_KEYSTORE_BASE64` | Base64-encoded keystore file |
| `ARCPDF_KEYSTORE_PASSWORD` | Keystore password |
| `ARCPDF_KEY_ALIAS` | Alias of the signing key |
| `ARCPDF_KEY_PASSWORD` | Signing key password |

Use the same signing key for updates to an installed copy. The release
workflow decodes the keystore on the runner, verifies each APK with
`apksigner`, checks its signing certificate against the configured keystore,
and validates the ABI libraries, alignment, and checksums before publication.

The **Preview APK** and **Packaging comparison** workflows use temporary
signing keys for test artifacts. Use the **ArcPDF Release** workflow for
distribution. See the [Android build and cache guide](optimization/PHASE_02_5_BUILD_SPEED.md)
for local APK builds and cache behavior.
