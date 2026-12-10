# ArcPDF

<p align="center">
  <img src="assets/icon.png" width="128" alt="ArcPDF application icon">
</p>

<p align="center">
  A local-first PDF library, reader, reflow engine, and document toolkit for Android.
</p>

<p align="center">
  <a href="https://github.com/MuguDEV/ArcPDF/actions/workflows/ci.yml?query=branch%3AMain"><img alt="CI status for static analysis and tests on Main" src="https://github.com/MuguDEV/ArcPDF/actions/workflows/ci.yml/badge.svg?branch=Main"></a>
  <a href="https://github.com/MuguDEV/ArcPDF/releases/latest"><img alt="Latest stable release" src="https://img.shields.io/github/v/release/MuguDEV/ArcPDF"></a>
  <a href="LICENSE"><img alt="License: AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-242424"></a>
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.47.9-242424">
  <img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-242424">
</p>

ArcPDF keeps document discovery, reading history, annotations, processing, and
security data on the device. It combines a Flutter/Material 3 interface, PDFium
rendering, and a Rust native runtime for concurrent scanning, BLAKE3 duplicate
detection, structural PDF operations, and document reflow analysis.

> [!IMPORTANT]
> ArcPDF is under active development. Back up important documents before using
> editing tools.

## Contents

- [Download and install](#download-and-install)
- [What is new](#what-is-new)
- [Features](#features)
- [Architecture](#architecture)
- [Privacy, permissions, and security](#privacy-permissions-and-security)
- [Build from source](#build-from-source)
- [Testing and performance](#testing-and-performance)
- [Contributing](#contributing)
- [Documentation](#documentation)
- [Known limitations](#known-limitations)

## Download and install

ArcPDF supports Android 7.0 (API 24) and later. For most users, download
`ArcPDF-<tag>-universal.apk` from the [latest stable release](https://github.com/MuguDEV/ArcPDF/releases/latest)
and open it with Android's package installer. The per-ABI APKs are smaller
downloads for devices with a known CPU architecture.

| Asset suffix | Choose it for |
| --- | --- |
| `-universal.apk` | Any supported device, including devices with an unknown ABI |
| `-arm64-v8a.apk` | 64-bit ARM devices |
| `-armeabi-v7a.apk` | 32-bit ARM devices |
| `-x86_64.apk` | 64-bit x86 devices and emulators |
| `.aab` | Android App Bundle for distribution through Google Play |

The release page also includes `SHA256SUMS.txt`. Official builds use the
production signing key. CI preview and packaging-comparison artifacts use
temporary keys and serve as test builds. See the [release guide](docs/RELEASING.md).

## What is new

The current `Main` branch includes the work completed after the older 1.4.x
documentation and website screenshots:

- Rust job runtime with structured progress, cooperative cancellation, bounded
  workers, typed errors, and atomic output publication.
- Concurrent PDF discovery with persistent scan metadata, BLAKE3 hashes, and
  duplicate groups with reclaimable-space calculations.
- Duplicate cleanup that lets the user keep one copy and remove selected
  duplicates safely.
- Native PDFium merge, split, and organize paths that avoid loading every input
  PDF into Dart memory.
- A structured reflow engine with glyph geometry, reading-order reconstruction,
  headings, paragraphs, lists, tables, figures, charts, equations, footnotes,
  repeated-header removal, source anchors, and versioned caching.
- Selective on-device OCR for scanned pages identified by the layout pass. It
  uses the ML Kit Latin text recognition module delivered by Google Play
  services (one-time download, then recognition runs offline on the device).
- Reader layouts for continuous, single-page, and two-page viewing, plus vertical
  or horizontal navigation, fit-width, fit-page, rotation, fullscreen, and
  auto-scroll.
- Text selection, copy/share, search highlights, annotations, notes, freehand
  drawing, read aloud, named bookmarks, thumbnails, outline navigation, and
  automatic reading-position restore.
- Gesture arbitration so selection and pinch zoom take priority over document-tab
  navigation; tab switching is restricted to safe edge gestures.
- Correctly refreshed chart/figure crops in reflow mode and page navigation that
  resets to the start of the selected reflow page.
- Real operation progress UI, cancellation, background-service integration,
  previews, actual before/after sizes, and actionable failure messages.
- Configurable PDF-to-image DPI/format/quality and image-to-PDF page sizing,
  orientation, margins, image fit, and EXIF-aware processing.
- A unified monochrome Material 3 system, Lucide icon vocabulary, adaptive type,
  accessible touch targets, reduced-motion behavior, and a compact navigation
  dock.
- A new ArcPDF monogram used by the launcher and in-app identity surfaces.

## Features

### Local PDF library

- Scans accessible device storage and incrementally publishes discovered PDFs.
- Uses cached file metadata and native concurrent traversal to reduce repeat work.
- Searches filenames with typo-tolerant matching.
- Filters by recent files, downloads, large files, folders, duplicate groups, and
  document categories such as books, receipts, resumes, statements, and tickets.
- Shows favorites, recent history, reading progress, file size, location, modified
  time, encryption state, and generated thumbnails.
- Pin PDFs from their library rows. Pinned files appear first in the flat list
  and display their most recent reading page.
- Supports rename, delete, share, open-with, metadata actions, tags, multi-select,
  and incoming Android `VIEW`, `SEND`, and `SEND_MULTIPLE` PDF intents.
- Coalesces thumbnail work, bounds native concurrency, caches rendered previews,
  and disposes evicted native images.

### Duplicate detection and cleanup

- BLAKE3 content hashes distinguish true duplicate files from matching names.
- Hashes are reused while size and modification metadata remain unchanged.
- Duplicate groups report copy count, file locations, and reclaimable bytes.
- Cleanup requires an explicit copy to keep and verifies files again before
  deletion so a changed file is not removed using stale scan data.

### Reader

- Continuous, single-page, and two-page layouts.
- Vertical scrolling and horizontal page-swipe modes.
- Pinch zoom, double-tap smart zoom, fit-width, fit-page, and page rotation.
- Page-number entry, previous/next controls, thumbnails, and document outline.
- Full-text search with highlighted matches, page-numbered snippets, and
  previous/next navigation. **Return to reading** restores the view from before
  the first result jump.
- Text selection with visible high-contrast handles, copy, share, highlight,
  underline, strikethrough, note, and selection-aware gesture handling.
- Freehand ink with undo/redo history and configurable annotation colors.
- Named bookmarks and a bookmark list.
- Read aloud through Android text-to-speech with completion-state handling.
- Fullscreen, page-color inversion, keep-awake, auto-scroll, and distraction-free
  controls.
- Automatic resume using page, zoom, and normalized viewport coordinates.
- Multiple open documents with a Chrome-like reader tab strip and edge-only tab
  gestures when selection, drawing, and zoom are inactive.
- Share a document, export the current page as an image, print, or open document
  information from the reader.

### Structured reflow

Reflow is not a plain text dump. ArcPDF builds a page-aware block model:

- Extracts glyph text, bounds, font size, baseline, and source coordinates.
- Reconstructs line and column reading order.
- Joins wrapped lines while preserving headings, paragraphs, lists, equations,
  footnotes, and page boundaries.
- Detects aligned table cells and preserves rows and columns.
- Finds image regions and captions.
- Detects vector chart regions while rejecting page borders and decorative paths.
- Removes repeated running headers, footers, and page numbers.
- Runs OCR only on pages that need it and merges recognized elements back into
  page coordinates.
- Keeps a source page and rectangle for every block so readers can return to the
  original page.
- Caches output by file hash, engine version, and analysis settings.

Reflow accuracy depends on the PDF. Complex handwriting, uncommon scripts,
nested tables, multi-layer diagrams, and unusual reading orders may fall back to
a rendered source region.

### PDF tools

All tools work locally and publish output only after the operation succeeds.

| Tool | Current behavior |
| --- | --- |
| Merge PDFs | Reorder inputs and combine them through the native PDF backend. |
| Split PDF | Create files by page range, fixed intervals, or odd and even page numbers. |
| Organize pages | Reorder, reverse, duplicate, rotate, crop, remove, or extract pages into a new PDF. |
| Compress PDF | Choose a quality profile, preview estimated/actual sizes, and process pages with bounded workers. |
| Edit metadata | Update title, author, subject, and keywords, or save a copy with document properties and document-level XMP removed. |
| Add page numbers | Choose pages, the starting number, and a header or footer position. |
| Add watermark | Stamp selected pages with centered text or a PNG or JPEG logo at adjustable opacity. |
| Extract embedded images | Save embedded photos and bitmap graphics at their stored pixel dimensions. |
| Flatten PDF | Turn supported form fields and annotations into static content in a separate copy. |
| Create contact sheet | Fit 2, 4, 6, or 9 selected pages on each A4 sheet with optional labels. |
| Images to PDF | Choose page size, orientation, margins, fit, and image quality; normalize image orientation. |
| PDF to images | Export JPEG or PNG with configurable DPI and JPEG quality. |

The operation layer distinguishes permission denial, full storage, encrypted or
corrupted PDFs, unsupported input, missing files, invalid page selections,
existing outputs, and timeouts. The progress dialog shows stages and completion
instead of presenting every failure as a generic error.

In **Organize pages**, select the checkboxes to extract pages in the current
order. The page order menu reverses the list or duplicates the selection.
Each duplicate starts with the selected page’s crop and rotation and can
be edited independently. Cropping changes the visible page area. Hidden
content can still exist in the PDF.

**Remove properties and save a copy** removes document-level information
and XMP. Page content, annotations, and attachments may contain their own
personal information.

**Extract embedded images** keeps standalone JPEG streams and saves other
supported image encodings as PNG. It skips unsupported image objects and
vector drawings. Use **PDF to Images** to render complete pages.

**Create contact sheet** uses rendered page thumbnails and supports both
portrait and landscape A4. Choose **Flatten PDF** to keep existing page
text and graphics while making supported form fields or annotations static.

### Page editing and review

Open **Tools → Page editing and review** for these offline tools.

| Tool | How to use it |
| --- | --- |
| Resize pages | Set A4, Letter, or custom dimensions. Scale to fit or center content at its original size on larger paper. |
| Add or replace pages | Choose a position and insert a blank page, an image, or a selected page from another PDF. |
| Split two-page scans | Preview the cut line and choose the reading direction. Pages outside the selection stay in the output. |
| Interleave PDFs | Pair a fronts PDF with a backs PDF, optionally reversing the back stack. Unmatched pages are included. |
| Remove blank pages | Scan for likely blanks, then review and select the candidates to remove. |
| Add a header or footer | Position text along the top or bottom of selected pages. |
| Overlay a PDF | Place one page from a second PDF above or behind selected pages. An opaque page can hide layers below it. |
| Manage PDF attachments | Open or extract document attachments, or save a PDF copy with selected attachments removed. |
| Export comments | Save written annotations as a text report with page numbers and authors where available. |
| Create a booklet | Impose pages on landscape sheets with blank padding and optional right-to-left order. Print double-sided and flip on the short edge. |

Resize, overlay, and booklet exports compose page graphics and text. On
composed pages, interactive fields and annotations are omitted. Flatten those
elements first if their visible appearance needs to be included.

### Conversion tools

Open **Tools → Conversion** to create searchable scans, convert plain text or
Markdown to PDF, and save a web article as a PDF. Share an HTTP or HTTPS link
to ArcPDF from Android to prefill Web page to PDF. The tool exports readable
article text and does not run the page's scripts.

Export selected PDF pages to JPG or PNG, plain text, or Markdown. To export a
table, choose one page, drag around it in **Select table on page**, and review
and edit the CSV before saving. Grayscale and
searchable scan exports flatten the page graphics and add a selectable text
layer where text is available. OCR requires the on-device Android OCR module.
Image imports support HEIC and HEIF on devices that can decode them.

### Security and data

- Optional app lock with biometrics, PIN, or pattern.
- Encrypted vault for documents separated from the normal library.
- Local backup and restore for ArcPDF application data.
- Sanitized rotating diagnostics with an in-app viewer and export flow.
- No ArcPDF account and no document-upload service.
- Update checks and optional Google Fonts access use the network; PDF processing
  itself is local.

### In-app updates

Open **Settings → What’s New** or the update banner in the library to compare
the installed version with the latest stable release and read its notes. The
screen shows the Markdown sections provided with the official GitHub release.
Use the `viewer`, `library`, and `tools` pull request labels to group generated
release notes. Unlabeled changes appear under **Other changes**.
When an Android update APK is available, open the installer from this screen
or use the GitHub release page.

### Interface and accessibility

- Material 3 behavior with ArcPDF's restrained monochrome design language.
- Shared `ArcTheme`, `ArcTypography`, and `ArcIcons` systems.
- Five stable destinations: Home, Favorites, Recent, Tools, and Settings.
- The library uses two columns when the window and text size allow it.
  The tools grid reflows as the window changes, and tool forms and settings
  stay centered on wide displays.
- A shorter navigation dock frees space in landscape. The reader keeps the
  document viewport wide and centers its controls on tablets.
- Layouts respect enlarged text, RTL, light and dark themes, high contrast,
  reduced motion, and low-power mode.
- Keyboard focus, semantic labels, tooltips, minimum touch targets, and scrollable
  dialogs/sheets where content can grow.
- Performance presets control reader cache, preload extent, thumbnails, effects,
  worker counts, and optional high-refresh-rate behavior.

## Architecture

```text
Flutter UI / Riverpod state / Hive metadata
                    │
          commands, progress, results
                    ▼
             Dart–Rust FFI bridge
                    │
              Rust job runtime
       ┌────────────┼──────────────┐
       │            │              │
 concurrent scan  PDFium tools   reflow analysis
 + BLAKE3         merge/split/   + versioned cache
 duplicates       organize       + selective OCR
```

Important modules:

| Path | Responsibility |
| --- | --- |
| `lib/src/features/pdf/` | Library, scanner integration, reader, tabs, annotations, reflow, favorites, and history. |
| `lib/src/features/tools/` | Tool screens, validation, job queue, progress, typed failures, and Dart processing fallbacks. |
| `lib/src/core/native/` | Dart API for the shared native job runtime. |
| `lib/src/core/platform/` | Android storage and foreground-job channels. |
| `lib/src/features/security/` | App lock and authentication UI. |
| `lib/src/features/vault/` | Encrypted document vault lifecycle. |
| `lib/src/features/settings/` | Appearance, accessibility, performance, backup, diagnostics, and update settings. |
| `lib/src/shared/` | ArcPDF design tokens, icon registry, and shared widgets. |
| `native/arcpdf_indexer/` | Rust scanner, BLAKE3 cache, scheduler, PDFium operations, and reflow engine. |
| `android/app/src/main/kotlin/` | Android activity, OCR channel, file provider, and foreground job service. |
| `test/` | Unit, widget, lifecycle, regression, layout, scanner, reader, and tool tests. |
| `tool/` | Developer benchmarks and maintenance utilities. |

State is kept locally with Hive and platform storage. Riverpod coordinates
application state. `pdfrx` renders interactive pages, while the native engine
uses the packaged PDFium library for structural operations and extraction.

## Privacy, permissions, and security

ArcPDF requests permissions used by current Android features:

| Permission | Why it is requested |
| --- | --- |
| Storage access | Discover and manage PDFs in user-accessible storage. |
| All-files access on Android 11+ | Required by the current whole-device PDF scanner. This permission has Play policy implications. |
| Biometrics | Unlock app-lock and vault flows. |
| Notifications and foreground data service | Keep long document jobs visible when Android requires a foreground service. |
| Internet | Update checks and optional remote font retrieval. Documents are not uploaded by ArcPDF. |
| Vibration | Optional haptic feedback. |
| Install packages | Hand an explicitly downloaded update APK to Android's installer. |

Security-sensitive code should be reviewed independently before high-risk use.
The repository's older audit documents are snapshots, not a current security
certification. Known security work is listed under [Known limitations](#known-limitations).

## Build from source

### Requirements

- Flutter 3.47.9 with its bundled Dart SDK and JDK 17, matching CI.
- Android SDK Platform 36, Build Tools 36.0.0, Platform Tools, and NDK 28.2.13676358.
- Rust 1.92.0, matching CI, with the Android targets for the APKs you want.
- Clang on Linux when running Flutter tests, for the PDFium native-assets hook.

### Clone and prepare

```bash
git clone https://github.com/MuguDEV/ArcPDF.git
cd ArcPDF
rustup toolchain install 1.92.0 --profile minimal
rustup override set 1.92.0
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter pub get
```

### Run during development

```bash
flutter run
```

### Build a release

From the repository root, build all four APKs in one Gradle assemble:

```bash
tool/build_android.sh full
```

On PowerShell, run `./tool/build_android.ps1 full` after installing the targets.

| File in `build/app/outputs/flutter-apk/` | Supported devices |
| --- | --- |
| `app-release.apk` | Universal APK covering all three supported ABIs |
| `app-arm64-v8a-release.apk` | 64-bit ARM |
| `app-armeabi-v7a-release.apk` | 32-bit ARM |
| `app-x86_64-release.apk` | 64-bit x86 |

Use `tool/build_android.sh preview` for a smaller ARM64-only release build or
`tool/build_android.sh debug` for an ARM64 debug build. On Linux, run
`tool/setup_android_sdk.sh` to install missing SDK packages. Re-running the
build from the same checkout reuses Gradle and Cargo outputs. The Android
build stages the matching PDFium libraries automatically.

Local release APKs use the Android debug key by default. To use your own key,
set `ARCPDF_KEYSTORE_PATH`, `ARCPDF_STORE_PASSWORD`, `ARCPDF_KEY_ALIAS` and
`ARCPDF_KEY_PASSWORD` in the build environment. The release workflow also
produces a signed Android App Bundle for Play distribution. See the
[Android build and cache documentation](docs/optimization/PHASE_02_5_BUILD_SPEED.md). See also the
[reader, library, and APK performance guide](docs/optimization/READER_LIBRARY_PERFORMANCE.md).

## Testing and performance

The [CI workflow](https://github.com/MuguDEV/ArcPDF/actions/workflows/ci.yml)
runs Flutter analysis and tests, Rust tests, Android Kotlin unit tests, Gradle
build-logic tests, and Python packaging-validator tests. Run the following
checks locally before opening a pull request:

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
cargo test --locked --manifest-path native/arcpdf_indexer/Cargo.toml
python3 -m unittest discover -s tool/tests
git diff --check
```

The [Preview APK workflow](https://github.com/MuguDEV/ArcPDF/actions/workflows/preview.yml)
and the release build report each APK's size, its change from the previous build
with the same configuration, and the largest ZIP entry changes. A gain of
512 KiB or more is highlighted in the Actions log.

On wide screens, the reader opens thumbnails, bookmarks, the document outline,
and search results in a side panel. Organize Pages opens in a grid with a larger
preview and can switch to a drag-and-drop list.

Run the native scanner benchmark with:

```bash
dart run tool/benchmark_native_scanner.dart <pdf-directory>
```

Performance work includes lazy lists, coalesced thumbnail work, bounded image
decoding, native concurrent traversal, cached BLAKE3 hashes, memory-aware worker
settings, reader cache presets, reduced-motion paths, and native image disposal.
These are engineering measures—not a guarantee of a fixed frame rate on every
device.

Validate significant changes on a low-memory device, Android API 24 and a current
Android version, 320 dp and tablet layouts, 200–300% text scaling, accessibility
settings, large/scanned/encrypted/malformed PDFs, and low-storage conditions.

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before
starting substantial work.

Short workflow:

1. Open or choose an issue and describe the user problem.
2. Create a focused branch from `Main`.
3. Preserve local-first behavior and avoid unrelated refactors.
4. Add tests for behavior, lifecycle, accessibility, and failure paths.
5. Run Flutter analysis/tests and Rust tests when native code changes.
6. Document user-visible behavior and migration, permission, or security impact.
7. Open a pull request with screenshots for UI work and measured evidence for
   performance claims.

Do not commit generated output, personal configuration, private PDFs,
credentials, signing material, or diagnostics containing user data.

## Documentation

- [Documentation index](docs/README.md) — current documents and historical status.
- [Release guide](docs/RELEASING.md) — signing, release workflows, and asset verification.
- [Contributor guide](CONTRIBUTING.md) — style, testing, commits, and pull requests.
- [UI refinement notes](docs/UI_REFINEMENT.md) — dated implementation record.
- [Code audit](docs/CODE_AUDIT.md) — dated audit snapshot; some findings changed.
- [Performance documentation](docs/perf/) — baseline, decisions, and results.
- [GitHub Pages source](docs/index.html) and the
  [published site](https://mugudev.github.io/ArcPDF/).

When documentation conflicts with source code, `pubspec.yaml`, current tests,
and the implementation on `Main` are authoritative. Historical documents are
kept because they explain earlier decisions and should not be silently rewritten
as if they were current validation.

## Known limitations

- Android is the supported product platform.
- Whole-device discovery uses `MANAGE_EXTERNAL_STORAGE`, which requires careful
  user explanation and Google Play policy review.
- Reflow and OCR are heuristic. Complex layouts and non-Latin scanned text may
  need source-page fallback.
- Compression is lossy and cannot guarantee a smaller output for every PDF.
- Structural editing may not preserve every interactive form, signature, outline,
  link, or unusual PDF object. Keep the original.
- Vault/authentication code has not received an independent security audit. The
  historical audit identified authenticated-encryption, credential KDF,
  throttling, and crash-recovery work that still needs migration design.
- Google Play distribution and broad physical-device compatibility testing are
  outside the GitHub release validation.

## License

ArcPDF is licensed under the [GNU Affero General Public License v3.0](LICENSE).
If you distribute a modified version or provide it as a network service, review
the license obligations for providing corresponding source code.
