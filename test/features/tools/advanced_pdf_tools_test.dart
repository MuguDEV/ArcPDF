import 'dart:io';
import 'dart:ui';

import 'package:arcpdf/src/features/tools/pdf_layout_tools.dart';
import 'package:arcpdf/src/features/tools/pdf_page_tools.dart';
import 'package:arcpdf/src/features/tools/pdf_review_tools.dart';
import 'package:arcpdf/src/features/tools/tools_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  String file(String name) => p.join(directory.path, '$name.pdf');

  Future<String> fixture(String name, List<String> labels,
      {bool review = false,
      sf.PdfPageRotateAngle rotation =
          sf.PdfPageRotateAngle.rotateAngle0}) async {
    final document = sf.PdfDocument();
    try {
      final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 15);
      for (final label in labels) {
        final page = ToolsService.addPage(document, const Size(400, 240),
            rotation: rotation);
        if (label.isNotEmpty) {
          page.graphics.drawString(label, font,
              bounds: const Rect.fromLTWH(24, 24, 120, 24));
        }
        if (review) {
          page.annotations.add(sf.PdfRectangleAnnotation(
              const Rect.fromLTWH(140, 80, 80, 40), 'Review this',
              author: 'Taylor', color: sf.PdfColor(200, 40, 40)));
        }
      }
      if (review) {
        document.attachments.add(sf.PdfAttachment('../note.txt', [65, 66, 67]));
        document.attachments.add(sf.PdfAttachment('keep.txt', [49]));
      }
      return await ToolsService.save(document.saveSync(), file(name));
    } finally {
      document.dispose();
    }
  }

  Future<PdfDocument> open(String output) async {
    final document = await PdfDocument.openFile(output);
    addTearDown(document.dispose);
    return document;
  }

  Future<String> pageText(PdfPage page) async =>
      (await page.loadStructuredText()).fullText.trim();

  setUp(() async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    directory = await Directory.systemTemp.createTemp('layout_pdf_test_');
  });
  tearDown(() => directory.delete(recursive: true));

  test('resize composes selected pages and keeps untouched pages', () async {
    final source = await fixture('source', ['One', 'Two', 'Three']);
    final path = await PdfLayoutTools.resize(source, file('resized'), pdfA4,
        selection: '2', fit: false);
    final result = await open(path);
    expect(result.pages.map((page) => page.width),
        [400, closeTo(pdfA4.width, .05), 400]);
    expect(
        await Future.wait(result.pages.map(pageText)), ['One', 'Two', 'Three']);
  });

  test('resize respects the visual coordinates of rotated source pages',
      () async {
    final source = await fixture('rotated', ['Marker'],
        rotation: sf.PdfPageRotateAngle.rotateAngle90);
    final original = (await open(source)).pages.single;
    final result = (await open(await PdfLayoutTools.resize(
            source, file('rotated-fit'), pdfA4,
            fit: false)))
        .pages
        .single;
    Future<Rect> inkBounds(PdfPage page) async {
      final bitmap = (await page.render(backgroundColor: 0xffffffff))!;
      try {
        var left = bitmap.width;
        var right = 0;
        var top = bitmap.height;
        var bottom = 0;
        final pixels = bitmap.pixels;
        for (var y = 0; y < bitmap.height; y++) {
          for (var x = 0; x < bitmap.width; x++) {
            if (pixels[(y * bitmap.width + x) * 4] >= 128) continue;
            if (x < left) left = x;
            if (x > right) right = x;
            if (y < top) top = y;
            if (y > bottom) bottom = y;
          }
        }
        expect(right, greaterThan(left));
        expect(bottom, greaterThan(top));
        return Rect.fromLTRB(left.toDouble(), top.toDouble(), right.toDouble(),
            bottom.toDouble());
      } finally {
        bitmap.dispose();
      }
    }

    final before = await inkBounds(original);
    final after = await inkBounds(result);
    expect(after.width, closeTo(before.width, 2));
    expect(after.height, closeTo(before.height, 2));
    expect(after.left - before.left,
        closeTo((result.width - original.width) / 2, 2));
    expect(after.top - before.top,
        closeTo((result.height - original.height) / 2, 2));
  });

  test('insert blank and replace with a selected page from a second PDF',
      () async {
    final source = await fixture('source', ['One', 'Two']);
    final other = await fixture('other', ['Alpha', 'Beta']);
    final inserted = await open(await PdfLayoutTools.insert(
        source, file('inserted'),
        position: 2, replace: false, kind: InsertPageSource.blank));
    expect(await Future.wait(inserted.pages.map(pageText)), ['One', '', 'Two']);
    final replaced = await open(await PdfLayoutTools.insert(
        source, file('replaced'),
        position: 2,
        replace: true,
        kind: InsertPageSource.pdf,
        other: other,
        otherPage: 2));
    expect(await Future.wait(replaced.pages.map(pageText)), ['One', 'Beta']);
  });

  test('an image can be appended as a visible PDF page', () async {
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    addTearDown(() => PathProviderPlatform.instance = previous);
    final source = await fixture('source', ['One']);
    final image = img.Image(width: 100, height: 80);
    img.fill(image, color: img.ColorRgb8(190, 15, 20));
    final imageFile = File(p.join(directory.path, 'image.png'));
    await imageFile.writeAsBytes(img.encodePng(image));
    final result = await open(await PdfLayoutTools.insert(
        source, file('appended'),
        position: 2,
        replace: false,
        kind: InsertPageSource.image,
        other: imageFile.path));
    expect(result.pages.length, 2);
    final appended = (await result.pages.last.render())!;
    addTearDown(appended.dispose);
    final center =
        ((appended.height ~/ 2) * appended.width + appended.width ~/ 2) * 4;
    expect(appended.pixels[center + 2], greaterThan(160));
    expect(appended.pixels[center + 1], lessThan(40));
  });

  test('interleave reverses backs and keeps an unmatched front', () async {
    final fronts = await fixture('fronts', ['Front1', 'Front2', 'Front3']);
    final backs = await fixture('backs', ['Back2', 'Back1']);
    final result = await open(await PdfLayoutTools.interleave(
        fronts, backs, file('interleaved'),
        reverseBacks: true));
    expect(await Future.wait(result.pages.map(pageText)),
        ['Front1', 'Back1', 'Front2', 'Back2', 'Front3']);
  });

  test('splitting a spread yields two crop boxes in reading order', () async {
    final source = await fixture('source', ['Spread', 'Keep']);
    final result = await open(await PdfLayoutTools.splitSpreads(
        source, file('split'), '1',
        cut: .4, rightToLeft: true));
    expect(result.pages.map((page) => page.width), [240, 160, 400]);
    expect(await pageText(result.pages.last), 'Keep');
  });

  test('blank detection requires explicit page removal and keeps marked pages',
      () async {
    final source = await fixture('source', ['One', '', 'Three']);
    expect(await PdfLayoutTools.findBlankPages(source), [2]);
    final kept =
        await open(await PdfLayoutTools.removePages(source, file('kept'), {2}));
    expect(await Future.wait(kept.pages.map(pageText)), ['One', 'Three']);
  });

  test('overlay retains both content streams and leaves unselected pages alone',
      () async {
    final source = await fixture('source', ['Original', 'Keep']);
    final layer = await fixture('layer', ['Letterhead']);
    final result = await open(
        await PdfLayoutTools.overlay(source, layer, file('overlay'), '1'));
    final text = await pageText(result.pages.first);
    expect(text, contains('Original'));
    expect(text, contains('Letterhead'));
    expect(await pageText(result.pages.last), 'Keep');
  });

  test('booklet pads to a folded sheet and places pages on the correct sides',
      () async {
    final source = await fixture('source', ['One', 'Two', 'Three']);
    final result =
        await open(await PdfLayoutTools.booklet(source, file('booklet')));
    expect(result.pages.length, 2);
    final first = await result.pages.first.loadStructuredText();
    expect(first.fullText.trim(), 'One');
    expect(first.fragments.first.bounds.center.x,
        greaterThan(result.pages.first.width / 2));
    final second = await result.pages.last.loadStructuredText();
    final left = second.fragments.firstWhere((item) => item.text == 'Two');
    final right = second.fragments.firstWhere((item) => item.text == 'Three');
    expect(left.bounds.center.x, lessThan(result.pages.last.width / 2));
    expect(right.bounds.center.x, greaterThan(result.pages.last.width / 2));
  });

  test('header can be stamped on just the requested page', () async {
    final source = await fixture('source', ['One', 'Two']);
    final output = await PdfPageTools.stamp(source, file('header'),
        kind: PageStamp.headerFooter,
        selection: '2',
        text: 'Reference 401',
        position: StampPosition.topLeft);
    final result = await open(output);
    expect(await pageText(result.pages.first), 'One');
    expect(await pageText(result.pages.last), contains('Reference 401'));
  });

  test('attachments list, extract safely, and remove only selected entries',
      () async {
    final source = await fixture('source', ['Review'], review: true);
    final entries = await PdfReviewTools.attachments(source);
    final note = entries.firstWhere((entry) => entry.name.endsWith('note.txt'));
    final extracted =
        await PdfReviewTools.extractAttachment(source, directory.path, note);
    expect(p.basename(extracted), 'note.txt');
    expect(await File(extracted).readAsString(), 'ABC');
    final copy =
        await PdfReviewTools.removeAttachments(source, file('clean'), [note]);
    expect((await PdfReviewTools.attachments(copy)).map((entry) => entry.name),
        ['keep.txt']);
    expect(await PdfReviewTools.attachments(source), hasLength(2));
  });

  test('comment report includes page number, author, and comment text',
      () async {
    final source =
        await fixture('source', ['Review1', 'Review2'], review: true);
    final output = p.join(directory.path, 'comments.txt');
    await PdfReviewTools.exportComments(source, output, '2');
    expect(
        await File(output).readAsString(), 'Page 2 · Taylor\nReview this\n\n');
  });
}
