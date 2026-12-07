import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as native;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'pdf_page_tools.dart';
import 'tools_service.dart';
import 'utils/page_selection.dart';

enum InsertPageSource { blank, image, pdf }

const pdfA4 = Size(595.28, 841.89);
const pdfLetter = Size(612, 792);

typedef _Layer = ({PdfPage content, bool fit, bool overlay});
typedef _NativeLayer = ({int page, Size size, bool fit, bool overlay});
typedef _NativeSheet = ({Size size, List<List<_NativeLayer>> slots});
typedef _Sheet = ({Size size, List<List<_Layer>> slots});

abstract final class PdfLayoutTools {
  static Future<String> insert(
    String input,
    String output, {
    required int position,
    required bool replace,
    required InsertPageSource kind,
    String? other,
    int otherPage = 1,
  }) async {
    final document = await PdfDocument.openFile(input);
    PdfDocument? insertion;
    Directory? staging;
    try {
      final pages = document.pages;
      if (position < 1 || position > pages.length + (replace ? 0 : 1)) {
        throw FormatException(replace
            ? 'Enter a page number in the original PDF.'
            : 'Choose a position between 1 and ${pages.length + 1}.');
      }
      switch (kind) {
        case InsertPageSource.blank:
          final neighbor = pages[math.min(position, pages.length) - 1];
          final blank = sf.PdfDocument();
          try {
            ToolsService.addPage(blank, Size(neighbor.width, neighbor.height));
            insertion = await PdfDocument.openData(
                Uint8List.fromList(blank.saveSync()));
          } finally {
            blank.dispose();
          }
        case InsertPageSource.image:
          if (other == null) throw const FormatException('Choose an image.');
          staging = await (await getTemporaryDirectory())
              .createTemp('arcpdf_insert_');
          final imagePath = '${staging.path}/image.pdf';
          final converted = await ToolsService.imagesToPdf([other], imagePath,
              pageSize: ImagePdfPageSize.fitImage);
          if (converted == null) {
            throw const FormatException('The image could not be opened.');
          }
          insertion = await PdfDocument.openFile(converted);
        case InsertPageSource.pdf:
          if (other == null) {
            throw const FormatException('Choose a second PDF.');
          }
          insertion = await PdfDocument.openFile(other);
      }
      final selected = kind == InsertPageSource.pdf ? otherPage : 1;
      if (selected < 1 || selected > insertion.pages.length) {
        throw const FormatException(
            'Choose a page that exists in the second PDF.');
      }
      return await _assemble(output, [
        ...pages.take(position - 1),
        insertion.pages[selected - 1],
        ...pages.skip(position - (replace ? 0 : 1)),
      ]);
    } finally {
      await insertion?.dispose();
      await document.dispose();
      await staging?.delete(recursive: true);
    }
  }

  static Future<String> interleave(String fronts, String backs, String output,
          {bool reverseBacks = false}) =>
      _withTwo(fronts, backs, (first, second) {
        final a = first.pages;
        final b = reverseBacks ? second.pages.reversed.toList() : second.pages;
        return _assemble(output, [
          for (var index = 0;
              index < math.max(a.length, b.length);
              index++) ...[
            if (index < a.length) a[index],
            if (index < b.length) b[index],
          ],
        ]);
      });

  static Future<List<int>> findBlankPages(String input) async {
    final document = await PdfDocument.openFile(input);
    try {
      final blank = <int>[];
      for (final page in document.pages) {
        final scale = 310 / math.max(page.width, page.height);
        final bitmap = await page.render(
            fullWidth: math.max(1.0, page.width * scale),
            fullHeight: math.max(1.0, page.height * scale),
            backgroundColor: 0xffffffff);
        if (bitmap == null) continue;
        try {
          final pixels = bitmap.pixels;
          var marked = 0;
          for (var index = 0; index < pixels.length && marked < 3; index += 4) {
            if (math.min(pixels[index],
                    math.min(pixels[index + 1], pixels[index + 2])) <
                205) {
              marked++;
            }
          }
          if (marked < 3) blank.add(page.pageNumber);
        } finally {
          bitmap.dispose();
        }
      }
      return blank;
    } finally {
      await document.dispose();
    }
  }

  static Future<String> removePages(
      String input, String output, Set<int> removed) async {
    final document = await PdfDocument.openFile(input);
    try {
      return await _assemble(output, [
        for (final page in document.pages)
          if (!removed.contains(page.pageNumber)) page,
      ]);
    } finally {
      await document.dispose();
    }
  }

  static Future<String> splitSpreads(
      String input, String output, String selection,
      {double cut = .5, bool rightToLeft = false}) async {
    if (!(cut >= .1 && cut <= .9)) {
      throw const FormatException('Choose a cut from 10% to 90%.');
    }
    final count = await ToolsService.readPageCount(input);
    final spreads = _selectedPages(selection, count).toSet();
    final left = Rect.fromLTRB(0, 0, cut, 1);
    final right = Rect.fromLTRB(cut, 0, 1, 1);
    return PdfPageTools.organize(input, output, [
      for (var number = 1; number <= count; number++)
        if (spreads.contains(number)) ...[
          (number: number, turns: 0, crop: rightToLeft ? right : left),
          (number: number, turns: 0, crop: rightToLeft ? left : right),
        ] else
          (number: number, turns: 0, crop: fullPageCrop),
    ]);
  }

  static Future<String> resize(String input, String output, Size paper,
      {String selection = '', bool fit = true}) async {
    _validatePaper(paper);
    final source = await PdfDocument.openFile(input);
    try {
      final selected = _selectedPages(selection, source.pages.length).toSet();
      if (!fit &&
          source.pages.any((page) =>
              selected.contains(page.pageNumber) &&
              (page.width > paper.width + .01 ||
                  page.height > paper.height + .01))) {
        throw const FormatException(
            'Choose larger paper or turn on Scale to fit.');
      }
      return await _composeSelected(
          input, null, output, source.pages, selected, [
        for (final page in source.pages)
          if (selected.contains(page.pageNumber))
            (
              size: paper,
              slots: [
                [(content: page, fit: fit, overlay: false)]
              ]
            ),
      ]);
    } finally {
      await source.dispose();
    }
  }

  static Future<String> overlay(
          String input, String layer, String output, String selection,
          {bool behind = true, int overlayPage = 1}) =>
      _withTwo(input, layer, (base, overlay) async {
        final pages = _selectedPages(selection, base.pages.length).toSet();
        if (overlayPage < 1 || overlayPage > overlay.pages.length) {
          throw const FormatException(
              'Choose a page that exists in the overlay PDF.');
        }
        final layerPage = overlay.pages[overlayPage - 1];
        return _composeSelected(input, layer, output, base.pages, pages, [
          for (final page in base.pages)
            if (pages.contains(page.pageNumber))
              (
                size: Size(page.width, page.height),
                slots: [
                  [
                    if (behind) (content: layerPage, fit: true, overlay: true),
                    (content: page, fit: false, overlay: false),
                    if (!behind) (content: layerPage, fit: true, overlay: true),
                  ]
                ],
              ),
        ]);
      });

  static Future<String> booklet(String input, String output,
      {bool rightToLeft = false,
      Size paper = const Size(841.89, 595.28)}) async {
    _validatePaper(paper);
    final source = await PdfDocument.openFile(input);
    try {
      final count = source.pages.length;
      if (count == 0) throw const FormatException('The PDF has no pages.');
      final padded = (count + 3) ~/ 4 * 4;
      final sheets = <_Sheet>[];
      for (var index = 0; index < padded ~/ 2; index++) {
        final spread = index.isEven
            ? [padded - index, index + 1]
            : [index + 1, padded - index];
        sheets.add((
          size: paper,
          slots: [
            for (final page in rightToLeft ? spread.reversed : spread)
              [
                if (page <= count)
                  (content: source.pages[page - 1], fit: true, overlay: false)
              ],
          ],
        ));
      }
      return await ToolsService.save(
          await _drawSheets(input, null, sheets, booklet: true), output);
    } finally {
      await source.dispose();
    }
  }

  static List<int> _selectedPages(String selection, int count) {
    if (count < 1) throw const FormatException('The PDF has no pages.');
    return selection.trim().isEmpty
        ? List.generate(count, (index) => index + 1)
        : parsePageSelection(selection, pageCount: count);
  }

  static void _validatePaper(Size size) {
    if (!size.isFinite || size.shortestSide < 72 || size.longestSide > 3600) {
      throw const FormatException(
          'Paper dimensions must be from 1 to 50 inches.');
    }
  }

  static Future<T> _withTwo<T>(String first, String second,
      Future<T> Function(PdfDocument, PdfDocument) action) async {
    final source = await PdfDocument.openFile(first);
    PdfDocument? other;
    try {
      other = await PdfDocument.openFile(second);
      return await action(source, other);
    } finally {
      await other?.dispose();
      await source.dispose();
    }
  }

  static Future<String> _assemble(String path, List<PdfPage> pages) async {
    if (pages.isEmpty) throw const FormatException('Keep at least one page.');
    final document = await PdfDocument.createNew(sourceName: path);
    try {
      document.pages = pages;
      return await ToolsService.save(await document.encodePdf(), path);
    } finally {
      await document.dispose();
    }
  }

  static Future<String> _composeSelected(
      String input,
      String? overlay,
      String output,
      List<PdfPage> pages,
      Set<int> selected,
      List<_Sheet> sheets) async {
    final bytes = await _drawSheets(input, overlay, sheets);
    if (selected.length == pages.length) {
      return ToolsService.save(bytes, output);
    }
    final composed = await PdfDocument.openData(bytes);
    try {
      var index = 0;
      return await _assemble(output, [
        for (final page in pages)
          selected.contains(page.pageNumber) ? composed.pages[index++] : page,
      ]);
    } finally {
      await composed.dispose();
    }
  }

  static Future<Uint8List> _drawSheets(
      String input, String? overlay, List<_Sheet> sheets,
      {bool booklet = false}) {
    final layout = <_NativeSheet>[
      for (final sheet in sheets)
        (
          size: sheet.size,
          slots: [
            for (final slot in sheet.slots)
              [
                for (final layer in slot)
                  (
                    page: layer.content.pageNumber,
                    size: Size(layer.content.width, layer.content.height),
                    fit: layer.fit,
                    overlay: layer.overlay,
                  ),
              ],
          ],
        ),
    ];
    // Work on PDFium's own isolate so native font callbacks stay on their
    // owner. Each raw document is opened and closed there.
    return PdfrxEntryFunctions.instance.compute(_composeInWorker, (
      input: input,
      overlay: overlay,
      layout: layout,
      booklet: booklet,
      module: Pdfrx.pdfiumModulePath
    ));
  }

  static Uint8List _composeInWorker(
      ({
        String input,
        String? overlay,
        List<_NativeSheet> layout,
        bool booklet,
        String? module,
      }) request) {
    final api = native.getPdfium(modulePath: request.module);
    return using((arena) {
      native.FPDF_DOCUMENT open(String path) {
        final handle = api.FPDF_LoadDocument(
            path.toNativeUtf8(allocator: arena).cast(), nullptr);
        if (handle == nullptr) {
          throw StateError('Could not open the PDF for composition.');
        }
        return handle;
      }

      final source = open(request.input);
      var overlay = native.FPDF_DOCUMENT.fromAddress(0);
      var output = native.FPDF_DOCUMENT.fromAddress(0);
      try {
        if (request.overlay case final String path) overlay = open(path);
        output = api.FPDF_CreateNewDocument();
        if (output == nullptr) {
          throw StateError('Could not create the output PDF.');
        }
        for (var index = 0; index < request.layout.length; index++) {
          _drawSheet(api, output, source, overlay, index, request.layout[index],
              request.booklet);
        }
        final bytes = BytesBuilder();
        final writer = NativeCallable<
            Int Function(Pointer<native.FPDF_FILEWRITE>, Pointer<Void>,
                UnsignedLong)>.isolateLocal(
          (Pointer<native.FPDF_FILEWRITE> file, Pointer<Void> data, int size) {
            bytes.add(data.cast<Uint8>().asTypedList(size));
            return size;
          },
          exceptionalReturn: 0,
        );
        try {
          final file = arena<native.FPDF_FILEWRITE>();
          file.ref
            ..version = 1
            ..WriteBlock = writer.nativeFunction;
          if (api.FPDF_SaveAsCopy(output, file, native.FPDF_NO_INCREMENTAL) ==
              0) {
            throw StateError('Could not write the output PDF.');
          }
          return bytes.takeBytes();
        } finally {
          writer.close();
        }
      } finally {
        if (output != nullptr) api.FPDF_CloseDocument(output);
        if (overlay != nullptr) api.FPDF_CloseDocument(overlay);
        api.FPDF_CloseDocument(source);
      }
    });
  }

  static void _drawSheet(
      native.PDFium api,
      native.FPDF_DOCUMENT dest,
      native.FPDF_DOCUMENT input,
      native.FPDF_DOCUMENT overlay,
      int index,
      _NativeSheet sheet,
      bool booklet) {
    final page =
        api.FPDFPage_New(dest, index, sheet.size.width, sheet.size.height);
    if (page == nullptr) throw StateError('Could not create the output page.');
    try {
      final slotWidth = sheet.size.width / sheet.slots.length;
      final margin = booklet ? 12.0 : 0.0;
      using((arena) {
        final matrix = arena<native.FS_MATRIX>();
        for (var slot = 0; slot < sheet.slots.length; slot++) {
          for (final layer in sheet.slots[slot]) {
            final template = api.FPDF_NewXObjectFromPage(
                dest, layer.overlay ? overlay : input, layer.page - 1);
            if (template == nullptr) {
              throw StateError('Could not import page graphics.');
            }
            final object = api.FPDF_NewFormObjectFromXObject(template);
            api.FPDF_CloseXObject(template);
            if (object == nullptr) {
              throw StateError('Could not place page graphics.');
            }
            final size = layer.size;
            final scale = layer.fit
                ? math.min((slotWidth - 2 * margin) / size.width,
                    (sheet.size.height - 2 * margin) / size.height)
                : 1.0;
            matrix.ref
              ..a = scale
              ..b = 0
              ..c = 0
              ..d = scale
              ..e = slotWidth * slot + (slotWidth - size.width * scale) / 2
              ..f = (sheet.size.height - size.height * scale) / 2;
            if (api.FPDFPageObj_TransformF(object, matrix) == 0) {
              api.FPDFPageObj_Destroy(object);
              throw StateError('Could not position page graphics.');
            }
            if (api.FPDFPage_InsertObject(page, object) == 0) {
              throw StateError('Could not insert page graphics.');
            }
          }
        }
      });
      if (api.FPDFPage_GenerateContent(page) == 0) {
        throw StateError('Could not write the output page.');
      }
    } finally {
      api.FPDF_ClosePage(page);
    }
  }
}
