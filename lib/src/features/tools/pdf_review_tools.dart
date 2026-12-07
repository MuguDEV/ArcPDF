import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'tools_service.dart';
import 'utils/page_selection.dart';

typedef PdfAttachmentEntry = ({int index, String name});

abstract final class PdfReviewTools {
  static Future<List<PdfAttachmentEntry>> attachments(String input) => _withPdf(
      input,
      (document) => [
            for (var index = 0; index < document.attachments.count; index++)
              (index: index, name: document.attachments[index].fileName),
          ]);

  static Future<String> extractAttachment(
          String input, String folder, PdfAttachmentEntry entry) =>
      _withPdf(input, (document) async {
        _checkAttachment(document, entry);
        final name = _safeAttachmentName(entry.name);
        final directory = await Directory(folder).createTemp('Attachment_');
        try {
          return await ToolsService.save(document.attachments[entry.index].data,
              p.join(directory.path, name));
        } catch (_) {
          await directory.delete(recursive: true);
          rethrow;
        }
      });

  static Future<String> removeAttachments(
          String input, String output, List<PdfAttachmentEntry> entries) =>
      _withPdf(input, (document) async {
        if (entries.isEmpty) {
          throw const FormatException('Select attachments to remove.');
        }
        for (final entry in entries) {
          _checkAttachment(document, entry);
        }
        final indices = entries.map((entry) => entry.index).toSet().toList()
          ..sort((a, b) => b.compareTo(a));
        for (final index in indices) {
          document.attachments.removeAt(index);
        }
        return await ToolsService.save(document.saveSync(), output);
      });

  static Future<String> exportComments(
          String input, String output, String selection) =>
      _withPdf(input, (document) async {
        final pages = selection.trim().isEmpty
            ? List.generate(document.pages.count, (index) => index + 1)
            : parsePageSelection(selection, pageCount: document.pages.count);
        final report = StringBuffer();
        for (final number in pages) {
          final annotations = document.pages[number - 1].annotations;
          final seen = <(String, String)>{};
          for (var index = 0; index < annotations.count; index++) {
            final annotation = annotations[index];
            final comment = annotation.text.trim();
            final author = annotation.author.trim();
            if (comment.isEmpty || !seen.add((author, comment))) continue;
            report.writeln(
                author.isEmpty ? 'Page $number' : 'Page $number · $author');
            report.writeln(comment);
            report.writeln();
          }
        }
        if (report.isEmpty) {
          throw const FormatException(
              'No written comments were found on the selected pages.');
        }
        return await ToolsService.save(utf8.encode(report.toString()), output);
      });

  static void _checkAttachment(
      sf.PdfDocument document, PdfAttachmentEntry entry) {
    if (entry.index < 0 ||
        entry.index >= document.attachments.count ||
        document.attachments[entry.index].fileName != entry.name) {
      throw const FormatException(
          'The attachments have changed. Select the PDF again.');
    }
  }

  static String _safeAttachmentName(String name) {
    final leaf = name
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'[\x00-\x1f\x7f:*?"<>|]'), '_')
        .trim();
    if (leaf.isEmpty || leaf == '.' || leaf == '..') return 'attachment';
    final runes = leaf.runes;
    if (utf8.encode(leaf).length <= 240) return leaf;
    final extension = p.extension(leaf);
    return '${String.fromCharCodes(runes.take(48))}${extension.length <= 12 ? extension : ''}';
  }

  static Future<T> _withPdf<T>(
          String input, FutureOr<T> Function(sf.PdfDocument) action) =>
      Isolate.run(() async {
        final document =
            sf.PdfDocument(inputBytes: File(input).readAsBytesSync());
        try {
          return await action(document);
        } finally {
          document.dispose();
        }
      });
}
