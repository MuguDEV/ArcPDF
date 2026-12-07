import 'dart:io';
import 'dart:ui';

import 'package:arcpdf/src/features/tools/pdf_page_tools.dart';
import 'package:arcpdf/src/features/tools/tools_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late String input;

  setUp(() async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    directory = await Directory.systemTemp.createTemp('page_tools_test_');
    input = p.join(directory.path, 'source.pdf');
    final document = sf.PdfDocument();
    final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
    final photo = img.Image(width: 16, height: 12);
    img.fill(photo, color: img.ColorRgb8(221, 47, 31));
    final first = ToolsService.addPage(document, const Size(200, 300));
    first.graphics.drawString('First page', font,
        bounds: const Rect.fromLTWH(36, 48, 100, 16));
    first.graphics.drawImage(sf.PdfBitmap(img.encodeJpg(photo)),
        const Rect.fromLTWH(30, 80, 88, 55));
    final second = ToolsService.addPage(document, const Size(250, 400),
        rotation: sf.PdfPageRotateAngle.rotateAngle90);
    second.graphics.drawString('Second page', font,
        bounds: const Rect.fromLTWH(30, 50, 100, 16));
    try {
      await File(input).writeAsBytes(document.saveSync());
    } finally {
      document.dispose();
    }
  });

  tearDown(() => directory.delete(recursive: true));

  test('organizing imports selected pages and crops the rotated view',
      () async {
    final path = p.join(directory.path, 'organized.pdf');
    await PdfPageTools.organize(input, path, [
      (number: 2, turns: 0, crop: fullPageCrop),
      (number: 1, turns: 1, crop: const Rect.fromLTRB(.1, .2, .75, .95)),
    ]);
    final output = await PdfDocument.openFile(path);
    addTearDown(output.dispose);
    expect(output.pages.length, 2);
    expect(output.pages.last.rotation, PdfPageRotation.clockwise90);
    expect(output.pages.last.width, closeTo(195, .01));
    expect(output.pages.last.height, closeTo(150, .01));
    final text = await output.pages.last.loadStructuredText();
    expect(text.fullText, contains('First page'));
    final source = await PdfDocument.openFile(input);
    addTearDown(source.dispose);
    expect(source.pages.first.width, 200);
    expect(source.pages.first.rotation, PdfPageRotation.none);
  });

  test('page numbers apply to the requested pages and remain visible',
      () async {
    final path = p.join(directory.path, 'numbered.pdf');
    await PdfPageTools.stamp(input, path,
        kind: PageStamp.numbers,
        selection: '2',
        start: 42,
        position: StampPosition.bottomRight);
    final output = await PdfDocument.openFile(path);
    addTearDown(output.dispose);
    expect((await output.pages.first.loadStructuredText()).fullText,
        isNot(contains('42')));
    final page = output.pages.last;
    final text = await page.loadStructuredText();
    final number = text.fragments.singleWhere((part) => part.text == '42');
    expect(number.bounds.center.x, greaterThan(page.width / 2));
    expect(number.bounds.center.y, lessThan(page.height / 2));
  });

  test('text and logo watermarks can be saved on selected pages', () async {
    final textPath = p.join(directory.path, 'text.pdf');
    await PdfPageTools.stamp(input, textPath,
        kind: PageStamp.watermark, selection: '1', text: 'Confidential');
    final textOutput = await PdfDocument.openFile(textPath);
    addTearDown(textOutput.dispose);
    expect((await textOutput.pages.first.loadStructuredText()).fullText,
        contains('Confidential'));
    final logoPath = p.join(directory.path, 'logo.png');
    final logo = img.Image(width: 11, height: 9);
    img.fill(logo, color: img.ColorRgb8(0, 80, 150));
    await File(logoPath).writeAsBytes(img.encodePng(logo));
    final stamped = p.join(directory.path, 'logo-stamped.pdf');
    await PdfPageTools.stamp(input, stamped,
        kind: PageStamp.watermark, selection: '2', imagePath: logoPath);
    final images =
        await PdfPageTools.extractImages(stamped, directory.path, '2');
    final extracted = img.decodeImage(await File(images.single).readAsBytes())!;
    expect((extracted.width, extracted.height), (11, 9));
  });

  test('extraction returns a native photo at its embedded resolution',
      () async {
    final files = await PdfPageTools.extractImages(input, directory.path, '1');
    expect(p.basename(files.single), 'page_1_image_1.jpg');
    final photo = img.decodeJpg(await File(files.single).readAsBytes())!;
    expect((photo.width, photo.height), (16, 12));
    expect(photo.getPixel(0, 0).r, greaterThan(200));
  });
}
