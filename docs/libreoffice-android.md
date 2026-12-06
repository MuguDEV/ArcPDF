# LibreOffice on Android

ArcPDF uses LibreOfficeKit to export Word, Excel, PowerPoint, and plain text to
a temporary PDF. The Flutter reader uses pdfrx, the same renderer as ArcPDF's
PDF reader. It offers page thumbnails, text search and selection, and zoom.
Excel follows print pagination. Office documents remain read-only.

The native engine runs in ArcPDF's private `:office` process. On Android
versions supporting per-process network permissions, the manifest denies
Internet access to this process. The bundled LibreOffice configuration
disables macros and active embedded content and blocks links from untrusted
locations. Previews are created in private cache and discarded when the reader
closes. Abandoned files expire during a subsequent conversion.

## Building

Gradle's `stageLibreOffice` task downloads the pinned LibreOffice Viewer
26.2.7.3 F-Droid APK for each selected ABI and verifies its SHA-256 before
extracting the engine and its runtime assets. Downloads are reused from
`~/.gradle/caches/arcpdf-libreoffice`. The first build needs network access.
The installed app converts files locally.

`tool/build_android.sh preview` builds an ARM64 APK.
`tool/build_android.sh full` builds a universal APK and three ABI splits.
The engine substantially increases APK size. Architecture-specific APKs
only carry the engine for their architecture.

## Third-party source and notices

LibreOffice is distributed under the Mozilla Public License 2.0. The exact
F-Droid build source links and bundled notice are provided in
[NOTICE.txt](../android/app/src/main/assets/libreoffice/NOTICE.txt). The Java
bindings come from the corresponding LibreOffice source tag. ArcPDF adapts
initialization to accept an Android service context.
