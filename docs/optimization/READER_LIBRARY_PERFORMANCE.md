# Reader, library, and APK performance

## Reader

The reader prioritizes the initial viewport, enables nearby page prefetch
once it has drawn, and defers text search setup until the reader enters a
query. Outline parsing starts when you open the outline. Page dimensions
still load progressively in the background so search, navigation, and
extraction can reach pages you have not visited.

The PDF renderer shares the selected performance preset's image budget
across open readers. Hidden tabs and a backgrounded app cancel scheduled
renders and release PDF images. During a pinch or fast pan, the renderer can
reuse a lower-resolution page image while it waits briefly to render the
sharp visible area. The memory budget covers estimates for cached and pending
images. Active visible pixels can briefly exceed it. Android memory pressure
temporarily pauses nearby prefetch while visible pages continue to render.

The reader and native workers share one PDFium lock. Reflow releases it
between pages and groups the extracted geometry outside the lock. Native
export releases it between imports and saves. PDFium can still hold the lock
for the duration of a single large import or save.

## Library and exports

The scanner re-enumerates storage on refresh, opens each candidate to check
access, and reuses a prior PDF header check and duplicate digest when the
file's identity and timestamps match. Replacements, deletions, and changes
that preserve the file size and modification time are handled on the next scan.
The library reuses rows for unchanged entries. Both flat and folder views
build rows lazily. Thumbnail requests shared across rows reuse one render and
queued requests are dropped when the last requesting row leaves the list.

PDF image export overlaps one encoder with the next page render. Compression
spills compressed pages to a temporary directory, limits the number of raw
pages in memory, and checks for cancellation between pages. Android's native
merge imports one source at a time and buffers writes to the staged output.
The destination PDF still needs working memory for its document structure.

## Comparing builds

The Preview APK and release workflow summaries show APK bytes, uncompressed
entry totals, fonts, assets, native libraries and byte-identical entries.
They also record the single APK build duration and exact cache hits for the
Flutter SDK, Dart dependencies, PDFium and each Rust target. The Gradle action
reports restores in its own summary. Run the same branch and ABI set twice
when comparing cold and warm builds. Use the same architecture and native
packaging mode for size comparisons.

The APK report describes the ZIP. To measure installed storage, compare
Android's app storage figures after clean installs of both builds on the same
device, before opening any PDFs. Run the standalone report on existing APKs
with:

```sh
python3 tool/apk_packaging_report.py path/to/app-arm64-v8a-release.apk
```

## Comparing reader and scanner performance

1. Use the same Android device, ABI, reader settings, and PDFs for both
   builds. Include a text-heavy PDF, a long scanned PDF, and an image-heavy PDF.
   Keep the starting page and zoom the same.
2. Open each PDF after restarting the app. In the exported diagnostic logs,
   compare `reader.first_viewport_render` and its `elapsedMs` field. It
   measures from reader creation until the visible page images have been
   painted, and covers the resume page when the reader reopens a document.
3. In a Flutter profile build, record DevTools frame timing for a repeatable
   scroll and pinch sequence. Check slow frames against the device refresh
   rate. Compare peak process memory using `adb shell dumpsys meminfo
   com.arcpdf.app` during that sequence, PDF-to-image export, and a multi-file
   merge. Test that cancelling an export leaves no partial output.
4. To compare native library scans on Linux with 2,000 fixture files, run:

   ```sh
   cargo build --locked --release --manifest-path native/arcpdf_indexer/Cargo.toml
   dart tool/benchmark_native_scanner.dart native/arcpdf_indexer/target/release/libarcpdf_indexer.so
   ```

   The benchmark reports cold and warm wall times, native times, and cache hits.
   On Android, also try a library refresh after adding, replacing, and deleting
   files, and verify that the changes appear.
