import 'dart:convert';
import 'dart:ui';

import 'package:arcpdf/src/features/tools/conversion_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
