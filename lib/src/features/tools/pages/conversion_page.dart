import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../shared/theme/arc_icons.dart';
import '../conversion_service.dart';
import '../tools_service.dart';
import '../utils/page_selection.dart';
import '../widgets/tool_scaffold.dart';
import '../widgets/in_app_pdf_selector.dart';

class ConversionPage extends StatefulWidget {
  const ConversionPage({super.key, required this.tool, this.initialUrl});

  final PdfConversion tool;
  final String? initialUrl;

  @override
  State<ConversionPage> createState() => _ConversionPageState();
}

class _ConversionPageState extends State<ConversionPage> {
  final _input = TextEditingController();
  final _range = TextEditingController();
  final _tableArea = TextEditingController(text: '0, 0, 100, 100');
  final _photos = <String>[];
  String? _path;
  int _pageCount = 0;
  bool _busy = false;
  bool _ocr = false;
  bool _numbers = false;
  bool _straighten = true;
  bool _markdown = true;
  String? _error;

  PdfConversion get _tool => widget.tool;

  @override
  void initState() {
    super.initState();
    _input.text = widget.initialUrl ?? '';
  }

  @override
  void dispose() {
    _input.dispose();
    _range.dispose();
    _tableArea.dispose();
    super.dispose();
  }

  Future<void> _pickPdf() async {
    final paths = await InAppPdfSelector.show(context, allowMultiple: false);
    if (!mounted || paths == null || paths.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pages = await ToolsService.readPageCount(paths.first);
      if (!mounted) return;
      if (pages < 1) {
        throw const FormatException('The selected PDF could not be opened.');
      }
      setState(() {
        _path = paths.first;
        _photos.clear();
        _pageCount = pages;
        _range.text =
            _tool == PdfConversion.table || pages == 1 ? '1' : '1-$pages';
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The selected PDF could not be opened.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto() async {
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 3000,
        maxHeight: 3000,
      );
      if (!mounted || photo == null) return;
      setState(() {
        _path = null;
        _photos.add(photo.path);
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'The camera could not be opened.');
    }
  }

  Future<void> _pickText() async {
    try {
      final file = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md', 'markdown'],
      );
      final path = file?.files.single.path;
      if (path == null || !mounted) return;
      if (await File(path).length() > 1024 * 1024) {
        throw const FormatException('Choose a text file smaller than 1 MB.');
      }
      final text = await File(path).readAsString();
      if (!mounted) return;
      setState(() {
        _input.text = text;
        _markdown = !path.toLowerCase().endsWith('.txt');
        _error = null;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'The text file could not be read.');
    }
  }

  Future<void> _convert() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    Directory? staging;
    PdfDocument? source;
    try {
      final input = _input.text;
      Uint8List? bytes;
      String? text;
      if (_tool == PdfConversion.notes) {
        bytes = await ConversionService.notesPdf(
          ConversionService.readNotes(input, useMarkdown: _markdown),
          numbers: _numbers,
        );
      } else if (_tool == PdfConversion.web) {
        final uri = ConversionService.webUri(input);
        if (uri == null) {
          throw const FormatException('Enter an HTTP or HTTPS web address.');
        }
        bytes = await ConversionService.notesPdf(
            await ConversionService.readWeb(uri),
            numbers: false);
      } else {
        var path = _path;
        if (_photos.isNotEmpty) {
          staging =
              await (await getTemporaryDirectory()).createTemp('arcpdf_scan_');
          final photos = _straighten
              ? await compute(ConversionService.straightenPhotos,
                  (List.of(_photos), staging.path))
              : List.of(_photos);
          path = await ToolsService.imagesToPdf(
            photos,
            p.join(staging.path, 'scan.pdf'),
          );
        }
        if (path == null) {
          throw const FormatException('Choose a file or take a photo.');
        }
        source = await PdfDocument.openFile(path);
        final pages = _photos.isNotEmpty
            ? List.generate(source.pages.length, (index) => index + 1)
            : parsePageSelection(_range.text, pageCount: source.pages.length);
        if (_tool == PdfConversion.table && pages.length != 1) {
          throw const FormatException('Choose one page for the table.');
        }
        final ocrPages = <int>[];
        if (_ocr || _tool == PdfConversion.scan) {
          for (final number in pages) {
            if ((await ConversionService.pageLines(source.pages[number - 1]))
                .isEmpty) {
              ocrPages.add(number);
            }
          }
        }
        final recognized = ocrPages.isEmpty
            ? <int, List<ConversionLine>>{}
            : await ConversionService.recognize(path, ocrPages,
                splitColumns: _tool == PdfConversion.table);
        if (_tool == PdfConversion.scan &&
            ocrPages.length == pages.length &&
            recognized.values.every((lines) => lines.isEmpty)) {
          throw const FormatException(
              'No readable text was found in these scans.');
        }
        if (!_tool.producesText) {
          bytes = await ConversionService.renderCopy(source, pages,
              grayscale: _tool == PdfConversion.gray, recognized: recognized);
        } else {
          final output = StringBuffer();
          for (final number in pages) {
            final page = source.pages[number - 1];
            final lines = recognized[number] ??
                await ConversionService.pageLines(page,
                    splitColumns: _tool == PdfConversion.table);
            if (_tool == PdfConversion.table) {
              output.write(ConversionService.csv(lines, _crop(page)));
              continue;
            }
            if (lines.isEmpty) continue;
            if (_tool == PdfConversion.markdown) {
              output.writeln('## Page $number\n');
              final heights = lines.map((line) => line.bounds.height).toList()
                ..sort();
              final typical = heights[heights.length ~/ 2];
              for (final line in lines) {
                final heading = line.bounds.height > typical * 1.5 &&
                    line.text.length < 100;
                output.writeln(
                    '${heading ? '### ' : ''}${line.text.replaceFirst(RegExp(r'^[•◦] '), '- ')}');
              }
            } else if (recognized.containsKey(number)) {
              output.writeln(lines.map((line) => line.text).join('\n'));
            } else {
              output.writeln((await page.loadStructuredText()).fullText.trim());
            }
            output.writeln();
          }
          text = output.toString().trimRight();
          if (text.isEmpty) {
            throw const FormatException(
                'No text was found in the selected area.');
          }
        }
      }
      await source?.dispose();
      source = null;
      if (!mounted) return;
      final base =
          _path == null ? _tool.name : p.basenameWithoutExtension(_path!);
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _ConversionPreview(
          name: '${base}_${_tool.name}.${_tool.extension}',
          pdfBytes: bytes,
          text: text,
        ),
      ));
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Conversion failed. Check the source, available storage, and page selection.');
      }
    } finally {
      await source?.dispose();
      await staging?.delete(recursive: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectTable() async {
    final path = _path;
    if (path == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    PdfDocument? document;
    try {
      document = await PdfDocument.openFile(path);
      final selected =
          parsePageSelection(_range.text, pageCount: document.pages.length);
      if (selected.length != 1) {
        throw const FormatException('Choose one page for the table.');
      }
      if (!mounted) return;
      final opened = document;
      final route = MaterialPageRoute<Rect>(
        builder: (_) => _TableSelection(
            document: opened, page: opened.pages[selected.single - 1]),
      );
      final area = await Navigator.of(context).push(route);
      await route.completed;
      if (mounted && area != null) {
        setState(() => _tableArea.text = [
              area.left,
              area.top,
              area.right,
              area.bottom,
            ]
                .map((coordinate) => (coordinate * 100).toStringAsFixed(2))
                .join(', '));
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The table preview could not be opened.');
      }
    } finally {
      await document?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Rect _crop(PdfPage page) {
    final parts = _tableArea.text
        .split(',')
        .map((part) => double.tryParse(part.trim()))
        .toList();
    if (parts.length != 4 ||
        parts.any((n) => n == null || !n.isFinite || n < 0 || n > 100) ||
        parts[0]! >= parts[2]! ||
        parts[1]! >= parts[3]!) {
      throw const FormatException(
          'Enter left, top, right, and bottom percentages in increasing order.');
    }
    return Rect.fromLTRB(
        parts[0]! * page.width / 100,
        parts[1]! * page.height / 100,
        parts[2]! * page.width / 100,
        parts[3]! * page.height / 100);
  }

  @override
  Widget build(BuildContext context) {
    return ToolScaffold(
      appBar: AppBar(title: Text(_tool.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_tool.acceptsPdf) ...[
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickPdf,
                icon: const Icon(ArcIcons.folderOpen),
                label: Text(_path == null ? 'Select PDF' : p.basename(_path!)),
              ),
              if (_tool == PdfConversion.scan) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _addPhoto,
                  icon: const Icon(ArcIcons.image),
                  label: const Text('Take a photo'),
                ),
                if (_photos.isNotEmpty)
                  SwitchListTile(
                    title: const Text('Straighten photos'),
                    value: _straighten,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _straighten = value),
                  ),
                for (var i = 0; i < _photos.length; i++)
                  ListTile(
                    title: Text('Photo ${i + 1}'),
                    trailing: IconButton(
                      tooltip: 'Remove photo ${i + 1}',
                      icon: const Icon(ArcIcons.close),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _photos.removeAt(i)),
                    ),
                  ),
              ],
              if (_path != null)
                TextField(
                  enabled: !_busy,
                  controller: _range,
                  decoration: InputDecoration(
                      labelText: 'Pages ($_pageCount total)',
                      hintText: '1-3, 5'),
                ),
              if (_tool == PdfConversion.table && _path != null)
                OutlinedButton(
                  onPressed: _busy ? null : _selectTable,
                  child: const Text('Select table on page'),
                ),
              if (_tool == PdfConversion.table)
                TextField(
                  enabled: !_busy,
                  controller: _tableArea,
                  decoration: const InputDecoration(
                    labelText: 'Table area (%)',
                    helperText: 'Left, top, right, bottom',
                  ),
                ),
              if (_tool.producesText)
                SwitchListTile(
                  title: const Text('Use OCR on scanned pages'),
                  value: _ocr,
                  onChanged:
                      _busy ? null : (value) => setState(() => _ocr = value),
                ),
              if (_tool == PdfConversion.gray || _tool == PdfConversion.scan)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                      'Exports page images with a selectable text layer. Original links and forms are flattened.'),
                ),
            ] else ...[
              if (_tool == PdfConversion.notes)
                OutlinedButton(
                    onPressed: _busy ? null : _pickText,
                    child: const Text('Open text or Markdown file')),
              TextField(
                controller: _input,
                enabled: !_busy,
                keyboardType: _tool == PdfConversion.web
                    ? TextInputType.url
                    : TextInputType.multiline,
                maxLines: _tool == PdfConversion.web ? 1 : 10,
                maxLength: _tool == PdfConversion.web ? 4096 : 1000000,
                decoration: InputDecoration(
                    labelText: _tool == PdfConversion.web
                        ? 'Web address'
                        : 'Document text'),
              ),
              if (_tool == PdfConversion.notes) ...[
                SwitchListTile(
                    title: const Text('Format as Markdown'),
                    value: _markdown,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _markdown = value)),
                SwitchListTile(
                    title: const Text('Number code and plain text lines'),
                    value: _numbers,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _numbers = value)),
              ] else
                const Text(
                    'Saves the readable article text. Interactive content and page styling are omitted.'),
            ],
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (_busy) const LinearProgressIndicator(),
            FilledButton.icon(
              onPressed: _busy ? null : _convert,
              icon: const Icon(ArcIcons.view),
              label: const Text('Preview output'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConversionPreview extends StatefulWidget {
  const _ConversionPreview({required this.name, this.pdfBytes, this.text});
  final String name;
  final Uint8List? pdfBytes;
  final String? text;

  @override
  State<_ConversionPreview> createState() => _ConversionPreviewState();
}

class _ConversionPreviewState extends State<_ConversionPreview> {
  late final _editor = TextEditingController(text: widget.text);
  bool _saving = false;

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: 'Save converted file',
        fileName: widget.name,
        bytes: widget.pdfBytes ?? Uint8List.fromList(utf8.encode(_editor.text)),
      );
      if (mounted && path != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('File saved.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save the file.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.pdfBytes;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Output preview'),
        actions: [
          IconButton(
              tooltip: 'Save output',
              icon: const Icon(ArcIcons.save),
              onPressed: _saving ? null : _save),
        ],
      ),
      body: SafeArea(
        child: bytes == null
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _editor,
                  expands: true,
                  minLines: null,
                  maxLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(
                      labelText: 'Review and edit output'),
                ),
              )
            : PdfViewer.data(bytes, sourceName: widget.name),
      ),
    );
  }
}

class _TableSelection extends StatefulWidget {
  const _TableSelection({required this.document, required this.page});
  final PdfDocument document;
  final PdfPage page;

  @override
  State<_TableSelection> createState() => _TableSelectionState();
}

class _TableSelectionState extends State<_TableSelection> {
  Offset? _start;
  Rect? _area;

  Offset _normalized(Offset position, Size size) => Offset(
        (position.dx / size.width).clamp(0, 1).toDouble(),
        (position.dy / size.height).clamp(0, 1).toDouble(),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Select table'),
          actions: [
            TextButton(
              onPressed: _area == null || _area!.isEmpty
                  ? null
                  : () => Navigator.pop(context, _area),
              child: const Text('Use area'),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Drag around the table you want to export.')),
              Expanded(child: LayoutBuilder(
                builder: (context, constraints) {
                  final scale = math.min(
                      constraints.maxWidth / widget.page.width,
                      constraints.maxHeight / widget.page.height);
                  final size = Size(
                      widget.page.width * scale, widget.page.height * scale);
                  final area = _area;
                  final color = Theme.of(context).colorScheme.primary;
                  return Center(
                      child: SizedBox.fromSize(
                    size: size,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (details) => setState(() {
                        _start = _normalized(details.localPosition, size);
                        _area = null;
                      }),
                      onPanUpdate: (details) => setState(() => _area =
                          Rect.fromPoints(_start!,
                              _normalized(details.localPosition, size))),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          PdfPageView(
                              document: widget.document,
                              pageNumber: widget.page.pageNumber),
                          if (area != null)
                            Positioned.fromRect(
                              rect: Rect.fromLTRB(
                                  area.left * size.width,
                                  area.top * size.height,
                                  area.right * size.width,
                                  area.bottom * size.height),
                              child: DecoratedBox(
                                  decoration: BoxDecoration(
                                border: Border.all(color: color, width: 2),
                                color: color.withValues(alpha: .15),
                              )),
                            ),
                        ],
                      ),
                    ),
                  ));
                },
              )),
            ],
          ),
        ),
      );
}
