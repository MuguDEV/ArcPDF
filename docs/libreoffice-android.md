# LibreOffice on Android

ArcPDF uses LibreOfficeKit to export Word, PowerPoint, and Excel print layouts
to a temporary PDF displayed by pdfrx. Excel's cell grid loads one sheet at a
time through LibreOffice's CSV export and builds only visible rows and columns.
It displays formatted values. It does not show charts, cell styling, or
editable formulas. Plain text is read directly by Flutter. Office documents
remain read-only.

The native engine runs in ArcPDF's private `:office` process. On Android
versions supporting per-process network permissions, the manifest denies
Internet access to this process. The bundled LibreOffice configuration
disables macros and active embedded content and blocks links from untrusted
locations. The app keeps a private copy of picked and shared Office files for
Recent and resume. PDF previews and CSV output are temporary. Cancelling a
running native conversion ends the dedicated worker process, and the next
conversion clears its in-progress files. Completed previews are deleted when
the reader closes. Saving a PDF streams the preview to the location you choose
in Android's save dialog.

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

## Performance checks

The Android runtime workflow logs conversion time and peak resident memory
for the LibreOffice worker process. On a debug build, capture the same metrics
on a physical Android phone with `adb logcat -s ArcLibreOffice:I`. Start with
a fresh app process for cold-open comparisons and use the same input files.
The logged duration covers native preparation and conversion, before Flutter's
first page paint.

## Third-party source and notices

LibreOffice is distributed under the Mozilla Public License 2.0. The exact
F-Droid build source links and bundled notice are provided in
[NOTICE.txt](../android/app/src/main/assets/libreoffice/NOTICE.txt). The Java
bindings come from the corresponding LibreOffice source tag. ArcPDF adapts
initialization to accept an Android service context.
