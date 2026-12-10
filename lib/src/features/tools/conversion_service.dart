import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/services.dart' show rootBundle;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:markdown/markdown.dart' as markdown;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../pdf/data/reflow_ocr_service.dart';

enum PdfConversion {
  scan('Scan to searchable PDF', 'Recognize text in photos or scanned PDFs',
      'pdf'),
  notes('Text or Markdown to PDF', 'Export notes or code', 'pdf'),
  web('Web page to PDF', 'Save a readable copy of a web article', 'pdf'),
  text('PDF to plain text', 'Extract text with optional OCR', 'txt'),
  table('PDF tables to CSV', 'Select an area and review the rows', 'csv'),
  markdown('PDF to Markdown', 'Turn PDF text into editable notes', 'md'),
  gray('PDF to grayscale', 'Create a black-and-white copy with a text layer',
      'pdf');

  const PdfConversion(this.title, this.subtitle, this.extension);
  final String title;
  final String subtitle;
  final String extension;
  bool get acceptsPdf => this != notes && this != web;
  bool get producesText => this == text || this == table || this == markdown;
}

typedef ConversionLine = ({String text, Rect bounds});
typedef ReadingBlock = ({String text, int heading, bool code});

abstract final class ConversionService {
  static final _ocr = ReflowOcrService.shared;
  static const _maxWebBytes = 4 * 1024 * 1024;

  static Uri? webUri(String input) {
    final uri = Uri.tryParse(input.trim());
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  static Future<List<ReadingBlock>> readWeb(Uri uri) async {
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw const FormatException('The web page could not be loaded.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > _maxWebBytes) {
          throw const FormatException('The web page is too large.');
        }
        bytes.add(chunk);
      }
      final document = html.parse(bytes.takeBytes());
      final article = document.querySelector('article') ??
          document.querySelector('main') ??
          document.body;
      if (article != null) {
        for (final element in article.querySelectorAll(
            'script, style, nav, footer, aside, form, iframe, noscript, [hidden]')) {
          element.remove();
        }
      }
      final title = document.querySelector('title')?.text.trim() ?? '';
      final blocks = _htmlBlocks(article);
      if (blocks.isEmpty) {
        throw const FormatException('No readable article text was found.');
      }
      return [
        if (title.isNotEmpty && title != blocks.first.text)
          (text: title, heading: 1, code: false),
        (text: uri.toString(), heading: 0, code: false),
        ...blocks,
      ];
    } finally {
      client.close();
    }
  }

  static List<ReadingBlock> readNotes(String input,
      {required bool useMarkdown}) {
    if (!useMarkdown) {
      return input
          .split('\n')
          .map((line) => (text: line, heading: 0, code: true))
          .toList();
    }
    return _htmlBlocks(html.parse(markdown.markdownToHtml(input)).body);
  }

  static List<ReadingBlock> _htmlBlocks(dom.Element? root) {
    if (root == null) return const [];
    final elements =
        root.querySelectorAll('h1,h2,h3,h4,h5,h6,p,li,blockquote,pre,tr');
    final blocks = <ReadingBlock>[];
    for (final element in elements) {
      const containers = {'li', 'blockquote', 'pre', 'tr'};
      var parent = element.parent;
      var nested = false;
      while (parent != null && parent != root) {
        if (containers.contains(parent.localName)) {
          nested = true;
          break;
        }
        parent = parent.parent;
      }
      if (nested) continue;
      final tag = element.localName ?? '';
      final code = tag == 'pre';
      final cells =
          tag == 'tr' ? element.querySelectorAll('td,th') : <dom.Element>[];
      final raw = cells.isEmpty
          ? element.text
          : cells.map((cell) => cell.text).join(' | ');
      final text =
          code ? raw.trimRight() : raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      final heading =
          tag.startsWith('h') ? int.tryParse(tag.substring(1)) ?? 0 : 0;
      blocks.add(
          (text: tag == 'li' ? '- $text' : text, heading: heading, code: code));
    }
    if (blocks.isEmpty && root.text.trim().isNotEmpty) {
      blocks.add((
        text: root.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
        heading: 0,
        code: false
      ));
    }
    return blocks;
  }

  static Future<Uint8List> notesPdf(List<ReadingBlock> blocks,
      {required bool numbers}) async {
    if (!blocks.any((block) => block.text.trim().isNotEmpty)) {
      throw const FormatException('Enter some text to convert.');
    }
    final fonts = _ConversionFonts();
    await fonts.prepare(blocks.map((block) => block.text));
    final document = pw.Document();
    var line = 0;
    document.addPage(pw.MultiPage(
      maxPages: 250,
      build: (_) => [
        for (final block in blocks)
          for (final text in block.text.split('\n')) ...[
            pw.Text(
              numbers && block.code ? '${++line}  $text' : text,
              overflow: pw.TextOverflow.span,
              style: pw.TextStyle(
                font: block.code ? pw.Font.courier() : null,
                fontFallback: fonts.fallback,
                fontSize: block.heading == 0
                    ? 10
                    : math.max(12, 23 - block.heading * 2).toDouble(),
                fontWeight: block.heading == 0 ? null : pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: block.code ? 1 : 7),
          ],
      ],
    ));
    return document.save();
  }

  static Future<Map<int, List<ConversionLine>>> recognize(
      String path, List<int> pages,
      {bool splitColumns = false}) async {
    final result = await _ocr.recognizePages(path, pages);
    final data = switch (result) {
      OcrOk(:final pages) || OcrEmptyText(:final pages) => pages,
      OcrFailure(:final kind) => throw FormatException(kind ==
              OcrFailureKind.moduleMissing
          ? 'Install the OCR module in Settings before converting scanned pages.'
          : 'OCR could not read the selected pages.'),
    };
    return {
      for (final page in data)
        if (page['page'] is int)
          page['page'] as int: [
            for (final line in _ocrLines(page, splitColumns))
              if (line['text'] is String && line['bounds'] is List)
                (
                  text: line['text'] as String,
                  bounds: _ocrRect(line['bounds'] as List),
                ),
          ],
    };
  }

  static Iterable<Map> _ocrLines(
      Map<String, Object?> page, bool splitColumns) sync* {
    for (final line in (page['lines'] as List? ?? const []).whereType<Map>()) {
      final elements = line['elements'];
      if (splitColumns && elements is List && elements.isNotEmpty) {
        yield* elements.whereType<Map>();
      } else {
        yield line;
      }
    }
  }

  static Rect _ocrRect(List bounds) => Rect.fromLTRB(
        (bounds[0] as num).toDouble(),
        (bounds[1] as num).toDouble(),
        (bounds[2] as num).toDouble(),
        (bounds[3] as num).toDouble(),
      );

  static Future<List<ConversionLine>> pageLines(PdfPage page,
      {bool splitColumns = false}) async {
    final text = await page.loadStructuredText(ensureLoaded: true);
    Rect rect(PdfRect bounds) => Rect.fromLTRB(bounds.left,
        page.height - bounds.top, bounds.right, page.height - bounds.bottom);
    if (!splitColumns) {
      final lines = <ConversionLine>[];
      var start = 0;
      for (final line in text.fullText.split('\n')) {
        Rect? bounds;
        for (var offset = 0; offset < line.length; offset++) {
          if (line[offset].trim().isEmpty) continue;
          final character = rect(text.charRects[start + offset]);
          if (character.isEmpty) continue;
          bounds = bounds?.expandToInclude(character) ?? character;
        }
        if (bounds != null) lines.add((text: line.trim(), bounds: bounds));
        start += line.length + 1;
      }
      return lines;
    }
    final lines = <ConversionLine>[];
    for (final fragment in text.fragments) {
      final value = fragment.text;
      if (value.trim().isEmpty) continue;
      if (fragment.charRects.length != value.length) {
        lines.add((text: value.trim(), bounds: rect(fragment.bounds)));
        continue;
      }
      var start = 0;
      Rect? bounds;
      for (var index = 0; index < value.length; index++) {
        if (value[index].trim().isEmpty) continue;
        final next = rect(fragment.charRects[index]);
        if (next.isEmpty) continue;
        final current = bounds;
        if (current != null &&
            ((current.center.dy - next.center.dy).abs() >
                    math.max(2, next.height * .5) ||
                next.left - current.right > math.max(5, next.height * .65))) {
          lines.add(
              (text: value.substring(start, index).trim(), bounds: current));
          start = index;
          bounds = next;
        } else {
          if (current == null) start = index;
          bounds = current?.expandToInclude(next) ?? next;
        }
      }
      if (bounds != null) {
        lines.add((text: value.substring(start).trim(), bounds: bounds));
      }
    }
    return lines;
  }

  static String csv(List<ConversionLine> lines, Rect area) {
    final cells = lines
        .where((line) => area.contains(line.bounds.center))
        .toList()
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));
    final rows = <List<ConversionLine>>[];
    for (final cell in cells) {
      if (rows.isEmpty ||
          (rows.last.first.bounds.center.dy - cell.bounds.center.dy).abs() >
              math.max(2, cell.bounds.height * .4)) {
        rows.add([]);
      }
      rows.last.add(cell);
    }
    String quote(String value) => '"${value.replaceAll('"', '""')}"';
    return rows.map((row) {
      row.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
      final output = <String>[];
      Rect? previous;
      for (final cell in row) {
        if (previous != null &&
            cell.bounds.left - previous.right <
                math.max(5, cell.bounds.height * .55)) {
          output[output.length - 1] += ' ${cell.text}';
        } else {
          output.add(cell.text);
        }
        previous = cell.bounds;
      }
      return output.map(quote).join(',');
    }).join('\r\n');
  }

  /// Estimates small skew by looking for horizontal runs of dark text.
  static List<String> straightenPhotos((List<String>, String) input) {
    final (paths, directory) = input;
    return [
      for (var i = 0; i < paths.length; i++)
        _straighten(paths[i], '$directory/straight-$i.jpg'),
    ];
  }

  static String _straighten(String source, String target) {
    final decoded = img.decodeImage(File(source).readAsBytesSync());
    if (decoded == null) return source;
    final image = img.bakeOrientation(decoded);
    final sample = img.copyResize(image, width: math.min(240, image.width));
    final dark = <(int, int)>[];
    for (var y = sample.height ~/ 12; y < sample.height * 11 ~/ 12; y++) {
      for (var x = sample.width ~/ 12; x < sample.width * 11 ~/ 12; x++) {
        if (img.getLuminance(sample.getPixel(x, y)) < 135) dark.add((x, y));
      }
    }
    if (dark.length < 100 || dark.length > sample.width * sample.height * .35) {
      return source;
    }
    double score(double angle) {
      final offset = sample.width ~/ 6 + 2;
      final bins = List.filled(sample.height + offset * 2, 0);
      final slope = math.tan(angle * math.pi / 180);
      for (final (x, y) in dark) {
        bins[y + (x * slope).round() + offset]++;
      }
      return bins.fold<double>(0, (sum, n) => sum + n * n);
    }

    final baseline = score(0);
    var best = baseline;
    var rotation = 0.0;
    for (var angle = -5.0; angle <= 5; angle += .5) {
      final current = score(angle);
      if (current > best) {
        best = current;
        rotation = angle;
      }
    }
    if (rotation.abs() < .5 || best < baseline * 1.07) return source;
    final rotated = img.copyRotate(image,
        angle: rotation, interpolation: img.Interpolation.linear);
    final background = img.Image(width: rotated.width, height: rotated.height);
    img.fill(background, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(background, rotated);
    File(target).writeAsBytesSync(img.encodeJpg(background, quality: 92));
    return target;
  }

  static Future<Uint8List> renderCopy(
    PdfDocument source,
    List<int> pages, {
    required bool grayscale,
    required Map<int, List<ConversionLine>> recognized,
  }) async {
    final output = pw.Document();
    final fonts = _ConversionFonts();
    for (final number in pages) {
      final page = source.pages[number - 1];
      final scale = math.min(2.0, 3400 / math.max(page.width, page.height));
      final image = await page.render(
        fullWidth: math.max(1.0, page.width * scale),
        fullHeight: math.max(1.0, page.height * scale),
      );
      if (image == null) {
        throw const FormatException('A page could not be rendered.');
      }
      late final Uint8List jpeg;
      try {
        final bitmap = img.Image.fromBytes(
          width: image.width,
          height: image.height,
          bytes: image.pixels.buffer,
          bytesOffset: image.pixels.offsetInBytes,
          numChannels: 4,
          order: img.ChannelOrder.bgra,
        );
        jpeg = img.encodeJpg(grayscale ? img.grayscale(bitmap) : bitmap,
            quality: 88);
      } finally {
        image.dispose();
      }
      final lines = recognized[number] ?? await pageLines(page);
      await fonts.prepare(lines.map((line) => line.text));
      final fallback = fonts.fallback;
      output.addPage(pw.Page(
        pageFormat: pdf.PdfPageFormat(page.width, page.height),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: [
          pw.Positioned.fill(
              child: pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.fill)),
          for (final line in lines)
            if (!line.bounds.isEmpty && line.text.trim().isNotEmpty)
              pw.Positioned(
                left: line.bounds.left.clamp(0, page.width).toDouble(),
                top: line.bounds.top.clamp(0, page.height).toDouble(),
                child: pw.Text(line.text,
                    style: pw.TextStyle(
                      fontFallback: fallback,
                      fontSize: line.bounds.height.clamp(2, 70).toDouble(),
                      renderingMode: pdf.PdfTextRenderingMode.invisible,
                    )),
              ),
        ]),
      ));
    }
    return output.save();
  }
}

/// Load only the fallback fonts needed by the current export. Identify missing
/// glyphs before saving so the user never receives a silently shortened PDF.
class _ConversionFonts {
  static const _directory = 'assets/fonts/conversion';
  final _fonts = <String, ({pw.Font font, Set<int> runes})>{};

  List<pw.Font> get fallback => [for (final entry in _fonts.values) entry.font];

  Future<void> prepare(Iterable<String> text) async {
    final missing = <int>{
      for (final line in text)
        for (final rune in line.runes)
          if (rune > 0x7e &&
              rune != 0xfe0e &&
              rune != 0xfe0f &&
              !_fonts.values.any((font) => font.runes.contains(rune)))
            rune,
    };
    if (missing.isEmpty) return;

    for (final file in [
      if (missing.any((rune) => rune >= 0x0900 && rune <= 0x097f))
        'NotoSansDevanagari-Regular.ttf',
      if (missing.any((rune) => rune >= 0x0b80 && rune <= 0x0bff))
        'NotoSansTamil-Regular.ttf',
      if (missing.any((rune) => rune >= 0x2e80 && rune <= 0xffef))
        'ArcPdfCjk-Regular.ttf',
      'NotoSans-Regular.ttf',
    ]) {
      if (_fonts.containsKey(file)) continue;
      final bytes = await rootBundle.load('$_directory/$file');
      final parser = pdf.TtfParser(bytes);
      final coverage = parser.charToGlyphIndexMap.keys.toSet();
      missing.removeAll(coverage);
      _fonts[file] = (font: pw.Font.ttf(bytes), runes: coverage);
      if (missing.isEmpty) return;
    }
    final character = missing.first.toRadixString(16).toUpperCase();
    throw FormatException('The PDF export font does not cover U+$character.');
  }
}
