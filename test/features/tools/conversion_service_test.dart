import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:arcpdf/src/features/tools/conversion_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Markdown notes preserve headings, list items and code', () {
    final blocks = ConversionService.readNotes(
      '# Title\n\n- Item\n\n```\ncode\n```',
      useMarkdown: true,
    );
    expect(blocks.first, (text: 'Title', heading: 1, code: false));
    expect(blocks[1].text, '- Item');
    expect(blocks[2].code, isTrue);
  });

  test('PDF generation produces a PDF from editable notes', () async {
    final blocks = ConversionService.readNotes('One line', useMarkdown: false);
    final bytes = await ConversionService.notesPdf(blocks, numbers: true);
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
  });

  test('multilingual notes retain supported scripts in PDF text', () async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    const source = 'ArcPDF café नमस्ते தமிழ் 中文';
    final bytes = await ConversionService.notesPdf(
      ConversionService.readNotes(source, useMarkdown: false),
      numbers: false,
    );
    final document = await PdfDocument.openData(bytes);
    addTearDown(document.dispose);
    final text = await document.pages.single.loadStructuredText();
    expect(text.fullText.replaceAll(RegExp(r'\s+'), ' ').trim(), source);
  });

  test('a long paragraph continues across PDF pages', () async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    final bytes = await ConversionService.notesPdf(
      ConversionService.readNotes(
        '${List.filled(1200, 'Long paragraph.').join(' ')} End marker.',
        useMarkdown: true,
      ),
      numbers: false,
    );
    final result = await PdfDocument.openData(bytes);
    addTearDown(result.dispose);
    expect(result.pages.length, greaterThan(1));
    final text = await result.pages.last.loadStructuredText();
    expect(
        text.fullText.replaceAll(RegExp(r'\s+'), ' '), endsWith('End marker.'));
  });

  test('grayscale PDF keeps searchable text and page dimensions', () async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    final input = await ConversionService.notesPdf(
      ConversionService.readNotes('Searchable notes', useMarkdown: false),
      numbers: false,
    );
    final source = await PdfDocument.openData(input);
    addTearDown(source.dispose);
    final sourceLines = await ConversionService.pageLines(source.pages.single);
    expect(sourceLines.single.text, 'Searchable notes');
    final bytes = await ConversionService.renderCopy(
      source,
      [1],
      grayscale: true,
      recognized: {},
    );
    final result = await PdfDocument.openData(bytes);
    addTearDown(result.dispose);
    expect(result.pages.single.width, closeTo(source.pages.single.width, .01));
    expect(
        result.pages.single.height, closeTo(source.pages.single.height, .01));
    final text = await result.pages.single.loadStructuredText();
    expect(text.fullText.replaceAll(RegExp(r'\s+'), ' ').trim(),
        'Searchable notes');
  });

  test(
      'CSV excludes cells outside the selection and quotes embedded punctuation',
      () {
    final csv = ConversionService.csv([
      (text: 'Title', bounds: const Rect.fromLTWH(0, 4, 40, 12)),
      (text: 'One, two', bounds: const Rect.fromLTWH(20, 40, 45, 12)),
      (text: '"Value"', bounds: const Rect.fromLTWH(120, 40, 44, 12)),
      (text: 'Next row', bounds: const Rect.fromLTWH(20, 65, 42, 12)),
    ], const Rect.fromLTRB(10, 25, 200, 100));
    expect(csv, '"One, two","""Value"""\r\n"Next row"');
  });

  test('web conversion only accepts HTTP and HTTPS addresses', () {
    expect(ConversionService.webUri('https://example.org/a')?.path, '/a');
    expect(ConversionService.webUri('file:///download/private.pdf'), isNull);
    expect(ConversionService.webUri('https://user@example.org/'), isNull);
  });
}
