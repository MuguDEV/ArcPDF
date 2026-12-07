import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as native;
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'job_queue.dart';
import 'tool_failure.dart';
import 'tools_service.dart';
import 'utils/page_selection.dart';

enum StampPosition {
  topLeft,
  topCenter,
  topRight,
  bottomLeft,
  bottomCenter,
  bottomRight
}

enum PageStamp { numbers, watermark, headerFooter }

typedef PageEdit = ({int number, int turns, Rect crop});

const fullPageCrop = Rect.fromLTRB(0, 0, 1, 1);

/// Rotates a selection expressed in top-left display coordinates.
Rect rotatePageCrop(Rect crop) =>
    Rect.fromLTRB(1 - crop.bottom, crop.left, 1 - crop.top, crop.right);

abstract final class PdfPageTools {
  static Future<String> flatten(String source, String output,
          {bool forms = true, bool annotations = true}) =>
      Isolate.run(() async {
        if (!forms && !annotations) {
          throw const FormatException('Choose what to flatten.');
        }
        final document =
            sf.PdfDocument(inputBytes: File(source).readAsBytesSync());
        try {
          if (forms) document.form.flattenAllFields();
          if (annotations) {
            for (var index = 0; index < document.pages.count; index++) {
              document.pages[index].annotations.flattenAllAnnotations();
            }
          }
          return await ToolsService.save(document.saveSync(), output);
        } finally {
          document.dispose();
        }
      });

  static Future<String> contactSheet(
    String source,
    String output,
    String selection, {
    int pagesPerSheet = 4,
    bool landscape = false,
    bool labels = true,
    void Function(JobProgress)? onProgress,
  }) async {
    if (![2, 4, 6, 9].contains(pagesPerSheet)) {
      throw const FormatException('Choose 2, 4, 6, or 9 pages per sheet.');
    }
    final pages = _pages(selection, await ToolsService.readPageCount(source));
    final scratch =
        await (await getTemporaryDirectory()).createTemp('arcpdf_sheet_');
    try {
      final images = await ToolsService.pdfToImages(
        source,
        scratch.path,
        pageSelection: selection,
        dpi: 120,
        quality: 84,
        onProgress: (progress) => onProgress?.call(JobProgress(
            percentage: progress.percentage * .9, stage: 'Rendering pages…')),
      );
      if (images == null) {
        throw StateError('The selected pages could not be rendered.');
      }
      onProgress?.call(
          const JobProgress(percentage: .94, stage: 'Arranging sheets…'));
      final result = await _writeContactSheet(
          images, output, pages, pagesPerSheet, landscape, labels);
      onProgress?.call(
          const JobProgress(percentage: 1, stage: 'Contact sheet saved'));
      return result;
    } finally {
      await scratch.delete(recursive: true);
    }
  }

  static Future<String> _writeContactSheet(String images, String output,
          List<int> pages, int perSheet, bool landscape, bool labels) =>
      Isolate.run(() => _composeContactSheet(
          images, output, pages, perSheet, landscape, labels));

  static Future<String> _composeContactSheet(String images, String output,
      List<int> pages, int perSheet, bool landscape, bool labels) async {
    final document = sf.PdfDocument();
    try {
      const portrait = sf.PdfPageSize.a4;
      final size = landscape ? Size(portrait.height, portrait.width) : portrait;
      final columns = perSheet == 9
          ? 3
          : perSheet == 2 && !landscape
              ? 1
              : 2;
      final rows = perSheet ~/ columns;
      const margin = 24.0;
      const gap = 12.0;
      final width = (size.width - margin * 2 - gap * (columns - 1)) / columns;
      final height = (size.height - margin * 2 - gap * (rows - 1)) / rows;
      final pictureHeight = height - (labels ? 16 : 0);
      final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 10);
      final caption = sf.PdfStringFormat(alignment: sf.PdfTextAlignment.center);
      for (var start = 0; start < pages.length; start += perSheet) {
        final graphics = ToolsService.addPage(document, size).graphics;
        for (var index = start;
            index < math.min(start + perSheet, pages.length);
            index++) {
          final number = pages[index];
          final bitmap = sf.PdfBitmap(
              File(p.join(images, 'page_$number.jpg')).readAsBytesSync());
          final slot = index - start;
          final left = margin + (slot % columns) * (width + gap);
          final top = margin + (slot ~/ columns) * (height + gap);
          final scale =
              math.min(width / bitmap.width, pictureHeight / bitmap.height);
          final pictureWidth = bitmap.width * scale;
          final drawnHeight = bitmap.height * scale;
          graphics.drawImage(
              bitmap,
              Rect.fromLTWH(
                  left + (width - pictureWidth) / 2,
                  top + (pictureHeight - drawnHeight) / 2,
                  pictureWidth,
                  drawnHeight));
          if (labels) {
            graphics.drawString('Page $number', font,
                format: caption,
                bounds:
                    Rect.fromLTWH(left, top + pictureHeight + 2, width, 14));
          }
        }
      }
      return await ToolsService.save(document.saveSync(), output);
    } finally {
      document.dispose();
    }
  }

  static Future<String> organize(
      String sourcePath, String outputPath, List<PageEdit> edits) async {
    final source = await PdfDocument.openFile(sourcePath);
    PdfDocument? output;
    try {
      if (edits.isEmpty ||
          edits.any((edit) =>
              edit.number < 1 ||
              edit.number > source.pages.length ||
              !edit.crop.isFinite ||
              !fullPageCrop.contains(edit.crop.topLeft) ||
              edit.crop.right > 1 ||
              edit.crop.bottom > 1 ||
              edit.crop.width < .05 ||
              edit.crop.height < .05)) {
        throw const FormatException('Select valid pages and crop margins.');
      }
      output = await PdfDocument.createNew(sourceName: outputPath);
      output.pages = [
        for (final edit in edits)
          source.pages[edit.number - 1]
              .rotatedBy(PdfPageRotation.values[edit.turns % 4]),
      ];
      await output.assemble();
      final crops = <int, Rect>{
        for (var index = 0; index < edits.length; index++)
          if (edits[index].crop != fullPageCrop) index: edits[index].crop,
      };
      if (crops.isNotEmpty) {
        await output.useNativeDocumentHandle((address) {
          final api = native.getPdfium(modulePath: Pdfrx.pdfiumModulePath);
          final document = native.FPDF_DOCUMENT.fromAddress(address);
          using((arena) {
            final box = arena<native.FS_RECTF>();
            for (final entry in crops.entries) {
              final page = api.FPDF_LoadPage(document, entry.key);
              if (page == nullptr) {
                throw StateError('Could not load the page to crop it.');
              }
              try {
                if (api.FPDF_GetPageBoundingBox(page, box) == 0) {
                  throw StateError('Could not read the PDF page bounds.');
                }
                var crop = entry.value;
                final inverseTurns = (-api.FPDFPage_GetRotation(page)) % 4;
                for (var index = 0; index < inverseTurns; index++) {
                  crop = rotatePageCrop(crop);
                }
                final width = box.ref.right - box.ref.left;
                final height = box.ref.top - box.ref.bottom;
                api.FPDFPage_SetCropBox(
                    page,
                    box.ref.left + width * crop.left,
                    box.ref.top - height * crop.bottom,
                    box.ref.left + width * crop.right,
                    box.ref.top - height * crop.top);
              } finally {
                api.FPDF_ClosePage(page);
              }
            }
          });
        });
      }
      return await ToolsService.save(await output.encodePdf(), outputPath);
    } finally {
      await output?.dispose();
      await source.dispose();
    }
  }

  static Future<String> stamp(
    String source,
    String output, {
    required PageStamp kind,
    String selection = '',
    StampPosition position = StampPosition.bottomCenter,
    int start = 1,
    String text = '',
    String? imagePath,
    double opacity = .3,
  }) =>
      Isolate.run(() => _stamp(source, output, kind, selection, position, start,
          text.trim(), imagePath, opacity));

  static Future<String> _stamp(
      String source,
      String output,
      PageStamp kind,
      String selection,
      StampPosition position,
      int start,
      String text,
      String? imagePath,
      double opacity) async {
    if (kind == PageStamp.numbers && (start < 0 || start > 999999)) {
      throw const FormatException('Enter a starting number from 0 to 999999.');
    }
    if (kind == PageStamp.headerFooter && text.isEmpty) {
      throw const FormatException('Enter header or footer text.');
    }
    if (kind == PageStamp.watermark &&
        (text.isEmpty && imagePath == null || !(opacity > 0 && opacity <= 1))) {
      throw const FormatException('Enter watermark text or choose an image.');
    }
    final document = sf.PdfDocument(inputBytes: File(source).readAsBytesSync());
    try {
      final pages = _pages(selection, document.pages.count);
      sf.PdfBitmap? logo;
      if (kind == PageStamp.watermark && imagePath != null) {
        final image = File(imagePath);
        if (image.lengthSync() > 12 * 1024 * 1024) {
          throw const FormatException(
              'Choose a PNG or JPEG smaller than 12 MB.');
        }
        logo = sf.PdfBitmap(image.readAsBytesSync());
      }
      final systemFont = File('/system/fonts/Roboto-Regular.ttf');
      final fontBytes = Platform.isAndroid && systemFont.existsSync()
          ? systemFont.readAsBytesSync()
          : null;
      sf.PdfFont fontAt(double size) => fontBytes == null
          ? sf.PdfStandardFont(sf.PdfFontFamily.helvetica, size)
          : sf.PdfTrueTypeFont(fontBytes, size);
      final format = sf.PdfStringFormat(alignment: sf.PdfTextAlignment.center);
      for (var index = 0; index < pages.length; index++) {
        final graphics = document.pages[pages[index] - 1].graphics;
        final size = graphics.clientSize;
        final shortSide = size.shortestSide;
        if (shortSide <= 1) continue;
        final state = graphics.save();
        try {
          if (kind != PageStamp.watermark) {
            final label = kind == PageStamp.numbers ? '${start + index}' : text;
            final pointSize = math.min(11.0, shortSide * .12);
            var font = kind == PageStamp.numbers
                ? sf.PdfStandardFont(sf.PdfFontFamily.helvetica, pointSize)
                : fontAt(pointSize);
            var labelSize = font.measureString(label);
            final margin = math.min(20.0, shortSide * .10);
            final maxWidth = size.width - margin * 2 - 1;
            if (labelSize.width > maxWidth) {
              font = fontAt(pointSize * maxWidth / labelSize.width);
              labelSize = font.measureString(label);
            }
            final left = switch (position) {
              StampPosition.topLeft || StampPosition.bottomLeft => margin,
              StampPosition.topRight ||
              StampPosition.bottomRight =>
                size.width - margin - labelSize.width,
              _ => (size.width - labelSize.width) / 2,
            };
            final top = position.index < 3
                ? margin
                : size.height - margin - labelSize.height;
            graphics.drawString(label, font,
                bounds: Rect.fromLTWH(
                    left, top, labelSize.width + .5, labelSize.height + .5));
          } else {
            graphics.setTransparency(opacity, alphaBrush: opacity);
            if (logo != null) {
              final scale = math.min(
                  size.width * .5 / logo.width, size.height * .4 / logo.height);
              final width = logo.width * scale;
              final height = logo.height * scale;
              graphics.drawImage(
                  logo,
                  Rect.fromLTWH((size.width - width) / 2,
                      (size.height - height) / 2, width, height));
            } else {
              var font = fontAt(math.min(52, shortSide * .11));
              final measured = font.measureString(text);
              final width = size.width * .84;
              if (measured.width > width) {
                font = fontAt(font.size * width / measured.width);
              }
              final height = font.measureString(text).height + 2;
              graphics.drawString(text, font,
                  brush: sf.PdfBrushes.gray,
                  format: format,
                  bounds: Rect.fromLTWH((size.width - width) / 2,
                      (size.height - height) / 2, width, height));
            }
          }
        } finally {
          graphics.restore(state);
        }
      }
      return await ToolsService.save(document.saveSync(), output);
    } finally {
      document.dispose();
    }
  }

  static Future<List<String>> extractImages(
      String source, String outputParent, String selection,
      {void Function(JobProgress)? onProgress}) async {
    final document = await PdfDocument.openFile(source);
    Directory? staging;
    try {
      final pages = _pages(selection, document.pages.length);
      staging = await Directory(outputParent).createTemp('EmbeddedImages_');
      final files = <String>[];
      for (var index = 0; index < pages.length; index++) {
        final page = pages[index];
        onProgress?.call(JobProgress(
            percentage: index / pages.length,
            stage: 'Reading images on page $page'));
        final directory = staging.path;
        final modulePath = Pdfrx.pdfiumModulePath;
        files.addAll(await document.useNativeDocumentHandle((address) =>
            _extractPageInBackground(address, page, directory, modulePath)));
      }
      if (files.isEmpty) {
        throw const ToolFailure(ToolFailureCode.unsupportedFile,
            'No supported embedded images were found on the selected pages.');
      }
      onProgress?.call(const JobProgress(percentage: 1, stage: 'Images saved'));
      return files;
    } catch (_) {
      await staging?.delete(recursive: true);
      rethrow;
    } finally {
      await document.dispose();
    }
  }

  static List<int> _pages(String selection, int count) {
    if (count < 1) throw const FormatException('The PDF has no pages.');
    return selection.trim().isEmpty
        ? List.generate(count, (index) => index + 1)
        : parsePageSelection(selection, pageCount: count);
  }
}

Future<List<String>> _extractPageInBackground(
        int address, int pageNumber, String folder, String? modulePath) =>
    Isolate.run(() => _extractPage(address, pageNumber, folder, modulePath));

List<String> _extractPage(
    int address, int pageNumber, String folder, String? modulePath) {
  final api = native.getPdfium(modulePath: modulePath);
  final page = api.FPDF_LoadPage(
      native.FPDF_DOCUMENT.fromAddress(address), pageNumber - 1);
  if (page == nullptr) throw StateError('Could not load the selected page.');
  try {
    final files = <String>[];
    var imageNumber = 0;
    void visit(native.FPDF_PAGEOBJECT object, int depth) {
      if (object == nullptr) return;
      switch (api.FPDFPageObj_GetType(object)) {
        case native.FPDF_PAGEOBJ_FORM:
          if (depth >= 32) return;
          final count = api.FPDFFormObj_CountObjects(object);
          for (var index = 0; index < count; index++) {
            visit(api.FPDFFormObj_GetObject(object, index), depth + 1);
          }
        case native.FPDF_PAGEOBJ_IMAGE:
          imageNumber++;
          final result = _imageBytes(api, object);
          if (result == null) return;
          final path = p.join(folder,
              'page_${pageNumber}_image_$imageNumber.${result.extension}');
          File(path).writeAsBytesSync(result.bytes);
          files.add(path);
      }
    }

    final count = api.FPDFPage_CountObjects(page);
    for (var index = 0; index < count; index++) {
      visit(api.FPDFPage_GetObject(page, index), 0);
    }
    return files;
  } finally {
    api.FPDF_ClosePage(page);
  }
}

({Uint8List bytes, String extension})? _imageBytes(
    native.PDFium api, native.FPDF_PAGEOBJECT object) {
  return using((arena) {
    final width = arena<UnsignedInt>();
    final height = arena<UnsignedInt>();
    if (api.FPDFImageObj_GetImagePixelSize(object, width, height) == 0 ||
        width.value * height.value > 24 * 1024 * 1024) {
      return null;
    }
    // An unwrapped JPEG stream already contains a complete image file.
    if (api.FPDFImageObj_GetImageFilterCount(object) == 1) {
      final filter = arena<Char>(32);
      api.FPDFImageObj_GetImageFilter(object, 0, filter.cast(), 32);
      if (filter.cast<Utf8>().toDartString() == 'DCTDecode') {
        final length = api.FPDFImageObj_GetImageDataRaw(object, nullptr, 0);
        if (length >= 3 && length <= 48 * 1024 * 1024) {
          final data = arena<Uint8>(length);
          if (api.FPDFImageObj_GetImageDataRaw(object, data.cast(), length) ==
                  length &&
              data[0] == 0xff &&
              data[1] == 0xd8 &&
              data[2] == 0xff) {
            return (
              bytes: Uint8List.fromList(data.asTypedList(length)),
              extension: 'jpg'
            );
          }
        }
      }
    }
    final bitmap = api.FPDFImageObj_GetBitmap(object);
    if (bitmap == nullptr) return null;
    try {
      final w = api.FPDFBitmap_GetWidth(bitmap);
      final h = api.FPDFBitmap_GetHeight(bitmap);
      final stride = api.FPDFBitmap_GetStride(bitmap);
      final pixels = api.FPDFBitmap_GetBuffer(bitmap);
      final layout = switch (api.FPDFBitmap_GetFormat(bitmap)) {
        native.FPDFBitmap_Gray => (1, img.ChannelOrder.red),
        native.FPDFBitmap_BGR => (3, img.ChannelOrder.bgr),
        native.FPDFBitmap_BGRx || native.FPDFBitmap_BGRA => (
            4,
            img.ChannelOrder.bgra
          ),
        _ => null,
      };
      if (layout == null ||
          w < 1 ||
          h < 1 ||
          stride < w * layout.$1 ||
          pixels == nullptr) {
        return null;
      }
      final bytes = pixels.cast<Uint8>().asTypedList(stride * h);
      final image = img.Image.fromBytes(
          width: w,
          height: h,
          bytes: bytes.buffer,
          bytesOffset: bytes.offsetInBytes,
          rowStride: stride,
          numChannels: layout.$1,
          order: layout.$2);
      if (api.FPDFBitmap_GetFormat(bitmap) == native.FPDFBitmap_BGRx) {
        return (
          bytes: img.encodePng(image.convert(numChannels: 3)),
          extension: 'png'
        );
      }
      return (bytes: img.encodePng(image), extension: 'png');
    } finally {
      api.FPDFBitmap_Destroy(bitmap);
    }
  });
}
