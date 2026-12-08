import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:arcpdf/src/features/tools/pdf_page_tools.dart';
import 'package:arcpdf/src/features/tools/tools_service.dart';
import 'package:arcpdf/src/features/tools/utils/page_selection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
// Generate a real XMP packet in the fixture.
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/pdf_document/pdf_document_information.dart'
    show PdfDocumentInformationHelper;

class _SheetPaths extends PathProviderPlatform {
  _SheetPaths(this.directory);
  final String directory;

  @override
  Future<String?> getTemporaryPath() async => directory;
}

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

  test('reversed pages and duplicates keep independent edits', () async {
    final path = p.join(directory.path, 'duplicates.pdf');
    await PdfPageTools.organize(input, path, [
      (number: 2, turns: 0, crop: fullPageCrop),
      (number: 1, turns: 1, crop: const Rect.fromLTRB(0, 0, .8, 1)),
      (number: 1, turns: 0, crop: fullPageCrop),
    ]);
    final output = await PdfDocument.openFile(path);
    addTearDown(output.dispose);
    expect(output.pages.map((page) => page.width), [400, 240, 200]);
    expect(output.pages.map((page) => page.rotation), [
      PdfPageRotation.clockwise90,
      PdfPageRotation.clockwise90,
      PdfPageRotation.none,
    ]);
    final text = await Future.wait(
        output.pages.map((page) => page.loadStructuredText()));
    expect(text.map((page) => page.fullText.trim()),
        ['Second page', 'First page', 'First page']);
  });

  test('removing properties rewrites Info and XMP while keeping page content',
      () async {
    final path = p.join(directory.path, 'with_properties.pdf');
    final document = sf.PdfDocument();
    final info = document.documentInformation
      ..title = 'InternalTitle123'
      ..author = 'PrivateAuthor456'
      ..creator = 'HiddenCreator789'
      ..subject = 'HiddenSubject';
    PdfDocumentInformationHelper.getHelper(info).xmpMetadata;
    final page = document.pages.add();
    page.graphics.drawString('Keep visible text',
        sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12));
    final original = document.saveSync();
    document.dispose();
    final before = latin1.decode(original);
    expect(before, contains('/Metadata'));
    expect(before, contains('PrivateAuthor456'));
    await File(path).writeAsBytes(original);
    final output = p.join(directory.path, 'without_properties.pdf');
    await ToolsService.removePdfDocumentProperties(path, output);
    final after = latin1.decode(await File(output).readAsBytes());
    expect(after, isNot(contains('/Metadata')));
    expect(after, isNot(contains('PrivateAuthor456')));
    expect(after, isNot(contains('HiddenCreator789')));
    final savedInfo = await ToolsService.readPdfMetadata(output);
    expect(savedInfo?.author, '');
    expect(savedInfo?.title, '');
    final documentView = await PdfDocument.openFile(output);
    addTearDown(documentView.dispose);
    final text = await documentView.pages.single.loadStructuredText();
    expect(text.fullText, contains('Keep visible text'));
    expect(await File(path).readAsBytes(), original);
    await expectLater(ToolsService.removePdfDocumentProperties(path, path),
        throwsA(isA<FileSystemException>()));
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

  test('fixed intervals include leftovers and parity saves separate files',
      () async {
    final intervals =
        planPdfSplit('2', pageCount: 5, mode: PdfSplitMode.interval);
    expect(intervals.map((group) => group.selection.pages), [
      [1, 2],
      [3, 4],
      [5]
    ]);
    expect(() => planPdfSplit('0', pageCount: 5, mode: PdfSplitMode.interval),
        throwsFormatException);
    final parity =
        planPdfSplit('', pageCount: 5, mode: PdfSplitMode.oddAndEven);
    expect(parity.map((group) => group.selection.pages), [
      [1, 3, 5],
      [2, 4]
    ]);
    expect(
        planPdfSplit('', pageCount: 1, mode: PdfSplitMode.oddAndEven)
            .single
            .filename,
        'odd_pages.pdf');
    final output = await ToolsService.splitPdfSelection(
        input, directory.path, '',
        mode: PdfSplitMode.oddAndEven);
    for (final (name, expected) in [
      ('odd_pages.pdf', 'First page'),
      ('even_pages.pdf', 'Second page')
    ]) {
      final pdf = await PdfDocument.openFile(p.join(output!, name));
      addTearDown(pdf.dispose);
      expect((await pdf.pages.single.loadStructuredText()).fullText,
          contains(expected));
    }
  });

  test(
      'flatten preserves the field value and makes a visible annotation static',
      () async {
    final source = p.join(directory.path, 'form.pdf');
    final document = sf.PdfDocument();
    final page = ToolsService.addPage(document, const Size(200, 300));
    document.form.fields.add(sf.PdfTextBoxField(
      page,
      'name',
      const Rect.fromLTWH(20, 40, 160, 30),
      text: 'Alice Example',
    ));
    page.annotations.add(sf.PdfRectangleAnnotation(
        const Rect.fromLTWH(40, 100, 100, 40), 'Example',
        innerColor: sf.PdfColor(220, 30, 30)));
    await File(source).writeAsBytes(document.saveSync());
    document.dispose();
    final path = p.join(directory.path, 'flattened.pdf');
    await PdfPageTools.flatten(source, path);
    final output = sf.PdfDocument(inputBytes: await File(path).readAsBytes());
    addTearDown(output.dispose);
    expect(output.form.fields.count, 0);
    expect(output.pages[0].annotations.count, 0);
    final rendered = await PdfDocument.openFile(path);
    addTearDown(rendered.dispose);
    final flattened = rendered.pages.single;
    expect((await flattened.loadStructuredText()).fullText,
        contains('Alice Example'));
    final bitmap = (await flattened.render())!;
    addTearDown(bitmap.dispose);
    final pixel = (120 * bitmap.width + 80) * 4;
    expect(bitmap.pixels[pixel + 2], greaterThan(180));
    expect(bitmap.pixels[pixel + 1], lessThan(80));
  });

  test('contact sheet preserves selection order and uses landscape A4',
      () async {
    final savedProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SheetPaths(directory.path);
    addTearDown(() => PathProviderPlatform.instance = savedProvider);
    final path = p.join(directory.path, 'contact.pdf');
    await PdfPageTools.contactSheet(input, path, '2,1',
        pagesPerSheet: 2, landscape: true);
    final output = await PdfDocument.openFile(path);
    addTearDown(output.dispose);
    final sheet = output.pages.single;
    expect(sheet.width, closeTo(sf.PdfPageSize.a4.height, .01));
    expect(sheet.height, closeTo(sf.PdfPageSize.a4.width, .01));
    final text = (await sheet.loadStructuredText()).fullText;
    expect(text, matches(RegExp(r'Page 2[\s\S]*Page 1')));
  });
}
