import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../shared/theme/arc_icons.dart';
import 'package:pdfrx/pdfrx.dart';
import '../pdf_layout_tools.dart';
import '../pdf_page_tools.dart';
import '../pdf_review_tools.dart';
import '../utils/run_tool_action.dart';
import '../utils/tools_directory_util.dart';
import '../widgets/tool_scaffold.dart';
import '../widgets/in_app_pdf_selector.dart';

enum AdvancedPdfTool {
  resize(
      'Resize pages', 'Fit selected pages to a paper size', ArcIcons.fitPage),
  insert('Add or replace pages', 'Insert a blank page, image, or PDF page',
      ArcIcons.add),
  spread('Split two-page scans', 'Cut book spreads into individual pages',
      ArcIcons.split),
  interleave('Interleave PDFs', 'Combine front and back scans', ArcIcons.merge),
  blanks('Remove blank pages', 'Review likely blank pages before removal',
      ArcIcons.remove),
  header(
      'Add a header or footer', 'Stamp text on selected pages', ArcIcons.title),
  overlay('Overlay a PDF', 'Apply a letterhead or background', ArcIcons.merge),
  attachments('Manage PDF attachments', 'Open, extract, or remove files',
      ArcIcons.package),
  comments('Export comments', 'Save a text report of written annotations',
      ArcIcons.document),
  booklet('Create a booklet', 'Arrange pages for printing and folding',
      ArcIcons.reading);

  const AdvancedPdfTool(this.title, this.subtitle, this.icon);
  final String title;
  final String subtitle;
  final IconData icon;

  bool get usesRange =>
      this == resize ||
      this == spread ||
      this == header ||
      this == overlay ||
      this == comments;
}

enum _Paper { a4, letter, custom }

class AdvancedPdfToolPage extends StatefulWidget {
  const AdvancedPdfToolPage({super.key, required this.tool});

  final AdvancedPdfTool tool;

  @override
  State<AdvancedPdfToolPage> createState() => _AdvancedPdfToolPageState();
}

class _AdvancedPdfToolPageState extends State<AdvancedPdfToolPage> {
  final _range = TextEditingController();
  final _position = TextEditingController(text: '1');
  final _otherPage = TextEditingController(text: '1');
  final _width = TextEditingController(text: '210');
  final _height = TextEditingController(text: '297');
  final _stamp = TextEditingController();
  final _checked = <int>{};
  String? _source;
  String? _other;
  String? _error;
  List<int>? _blankPages;
  List<PdfAttachmentEntry>? _attachments;
  _Paper _paper = _Paper.a4;
  InsertPageSource _insertion = InsertPageSource.blank;
  StampPosition _stampPosition = StampPosition.topCenter;
  bool _busy = false;
  bool _reverse = false;
  bool _rtl = false;
  bool _replace = false;
  bool _landscape = false;
  bool _fit = true;
  bool _behind = true;
  double _cut = .5;

  @override
  void dispose() {
    for (final controller in [
      _range,
      _position,
      _otherPage,
      _width,
      _height,
      _stamp
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPdf({bool other = false}) async {
    final paths = await InAppPdfSelector.show(context, allowMultiple: false);
    if (!mounted || paths == null || paths.isEmpty) return;
    setState(() {
      _error = null;
      if (other) {
        _other = paths.first;
      } else {
        _source = paths.first;
        _blankPages = null;
        _attachments = null;
        _checked.clear();
        _range.clear();
      }
    });
    if (!other && widget.tool == AdvancedPdfTool.attachments) {
      await _inspect();
    }
  }

  Future<void> _pickImage() async {
    try {
      final result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp']);
      final path = result?.files.single.path;
      if (mounted && path != null) setState(() => _other = path);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the image picker.');
    }
  }

  Future<void> _inspect() async {
    final source = _source;
    if (source == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.tool == AdvancedPdfTool.blanks) {
        final pages = await PdfLayoutTools.findBlankPages(source);
        if (mounted) {
          setState(() {
            _blankPages = pages;
            _checked.clear();
          });
        }
      } else {
        final attachments = await PdfReviewTools.attachments(source);
        if (mounted) setState(() => _attachments = attachments);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'The PDF could not be inspected.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _attachmentAction(PdfAttachmentEntry entry, bool open) async {
    final source = _source;
    if (source == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!open) {
        await runToolAction(context, title: 'Extracting attachment',
            action: () async {
          final folder = await ToolsDirectoryUtil.getDefaultOutputDirectory();
          return PdfReviewTools.extractAttachment(source, folder, entry);
        });
      } else {
        final directory = await getTemporaryDirectory();
        final file = await PdfReviewTools.extractAttachment(
            source, directory.path, entry);
        if (!mounted) return;
        final result = await OpenFile.open(file);
        if (mounted && result.type != ResultType.done) {
          setState(() => _error = 'No app could open this attachment.');
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The attachment could not be opened.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Size _paperSize() {
    final paper = switch (_paper) {
      _Paper.a4 => pdfA4,
      _Paper.letter => pdfLetter,
      _Paper.custom => Size((double.tryParse(_width.text) ?? 0) * 72 / 25.4,
          (double.tryParse(_height.text) ?? 0) * 72 / 25.4),
    };
    return _landscape ? Size(paper.height, paper.width) : paper;
  }

  Future<void> _save() async {
    final input = _source;
    if (input == null || _busy) return;
    final tool = widget.tool;
    final other = _other;
    final selection = _range.text;
    final paper = _paperSize();
    final position = int.tryParse(_position.text) ?? 0;
    final otherPage = int.tryParse(_otherPage.text) ?? 0;
    final stamp = _stamp.text;
    final checked = Set<int>.of(_checked);
    final attachments = [
      for (final entry in _attachments ?? const <PdfAttachmentEntry>[])
        if (checked.contains(entry.index)) entry,
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await runToolAction(
        context,
        title: tool.title,
        inputPaths: [input],
        action: () async {
          final directory =
              await ToolsDirectoryUtil.getDefaultOutputDirectory();
          final extension = tool == AdvancedPdfTool.comments ? 'txt' : 'pdf';
          final result = p.join(directory,
              '${tool.name}_${DateTime.now().microsecondsSinceEpoch}.$extension');
          return switch (tool) {
            AdvancedPdfTool.resize => PdfLayoutTools.resize(
                input, result, paper,
                selection: selection, fit: _fit),
            AdvancedPdfTool.insert => PdfLayoutTools.insert(input, result,
                position: position,
                replace: _replace,
                kind: _insertion,
                other: other,
                otherPage: otherPage),
            AdvancedPdfTool.spread => PdfLayoutTools.splitSpreads(
                input, result, selection,
                cut: _cut, rightToLeft: _rtl),
            AdvancedPdfTool.interleave => PdfLayoutTools.interleave(
                input, other!, result,
                reverseBacks: _reverse),
            AdvancedPdfTool.blanks =>
              PdfLayoutTools.removePages(input, result, checked),
            AdvancedPdfTool.header => PdfPageTools.stamp(input, result,
                kind: PageStamp.headerFooter,
                selection: selection,
                position: _stampPosition,
                text: stamp),
            AdvancedPdfTool.overlay => PdfLayoutTools.overlay(
                input, other!, result, selection,
                behind: _behind, overlayPage: otherPage),
            AdvancedPdfTool.attachments =>
              PdfReviewTools.removeAttachments(input, result, attachments),
            AdvancedPdfTool.comments =>
              PdfReviewTools.exportComments(input, result, selection),
            AdvancedPdfTool.booklet => PdfLayoutTools.booklet(input, result,
                rightToLeft: _rtl,
                paper: Size(paper.longestSide, paper.shortestSide)),
          };
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _switch(String title, bool state, ValueChanged<bool> change) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        value: state,
        onChanged: _busy ? null : (value) => setState(() => change(value)),
      );

  Widget _field(TextEditingController controller, String label,
          {bool decimal = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          controller: controller,
          enabled: !_busy,
          decoration: InputDecoration(labelText: label),
        ),
      );

  Widget _menu<T>(String label, T value, Map<T, String> choices,
          ValueChanged<T> change) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<T>(
          isExpanded: true,
          initialValue: value,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final entry in choices.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: _busy ? null : (next) => setState(() => change(next as T)),
        ),
      );

  Widget _chooseOther(String label, {bool image = false}) =>
      OutlinedButton.icon(
        onPressed:
            _busy ? null : (image ? _pickImage : () => _pickPdf(other: true)),
        icon: Icon(image ? ArcIcons.image : ArcIcons.folderOpen),
        label: Text(_other == null ? label : p.basename(_other!),
            maxLines: 2, overflow: TextOverflow.ellipsis),
      );

  @override
  Widget build(BuildContext context) {
    final tool = widget.tool;
    final needsOther = tool == AdvancedPdfTool.interleave ||
        tool == AdvancedPdfTool.overlay ||
        (tool == AdvancedPdfTool.insert &&
            _insertion != InsertPageSource.blank);
    final needsSelection =
        tool == AdvancedPdfTool.blanks || tool == AdvancedPdfTool.attachments;
    final canSave = !_busy &&
        _source != null &&
        (!needsOther || _other != null) &&
        (!needsSelection || _checked.isNotEmpty);
    final controls = <Widget>[
      OutlinedButton.icon(
        onPressed: _busy ? null : _pickPdf,
        icon: const Icon(ArcIcons.folderOpen),
        label: Text(
            _source == null
                ? (tool == AdvancedPdfTool.interleave
                    ? 'Choose fronts PDF'
                    : 'Select PDF')
                : p.basename(_source!),
            maxLines: 2,
            overflow: TextOverflow.ellipsis),
      ),
      const SizedBox(height: 12),
      if (tool.usesRange)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextField(
            controller: _range,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Pages',
              hintText: 'All pages',
              helperText: 'Use commas and ranges, such as 1, 3-5.',
              helperMaxLines: 3,
            ),
          ),
        ),
      if (tool == AdvancedPdfTool.resize ||
          tool == AdvancedPdfTool.booklet) ...[
        _menu(
            'Paper',
            _paper,
            const {
              _Paper.a4: 'A4',
              _Paper.letter: 'Letter',
              _Paper.custom: 'Custom',
            },
            (value) => _paper = value),
        if (_paper == _Paper.custom) ...[
          _field(_width, 'Width (mm)', decimal: true),
          _field(_height, 'Height (mm)', decimal: true),
        ],
      ],
      if (tool == AdvancedPdfTool.resize) ...[
        _switch('Landscape', _landscape, (value) => _landscape = value),
        _switch('Scale to fit', _fit, (value) => _fit = value),
      ],
      if (tool == AdvancedPdfTool.insert) ...[
        _switch('Replace a page', _replace, (value) => _replace = value),
        _field(_position,
            _replace ? 'Replace page number' : 'Insert before page number'),
        if (!_replace)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('To append, enter one more than the last page number.'),
          ),
        _menu('Insert from', _insertion, const {
          InsertPageSource.blank: 'Blank page',
          InsertPageSource.image: 'Image',
          InsertPageSource.pdf: 'Another PDF',
        }, (value) {
          _insertion = value;
          _other = null;
        }),
        if (_insertion != InsertPageSource.blank)
          _chooseOther(
              _insertion == InsertPageSource.image
                  ? 'Choose image'
                  : 'Choose second PDF',
              image: _insertion == InsertPageSource.image),
        if (_insertion == InsertPageSource.pdf)
          _field(_otherPage, 'Page in second PDF'),
      ],
      if (tool == AdvancedPdfTool.interleave) ...[
        _chooseOther('Choose backs PDF'),
        _switch('Reverse back pages', _reverse, (value) => _reverse = value),
      ],
      if (tool == AdvancedPdfTool.spread) ...[
        if (_source case final String source)
          _SpreadPreview(path: source, selection: _range, cut: _cut),
        Text('Cut line · ${(_cut * 100).round()}% from the left'),
        Slider(
            value: _cut,
            min: .1,
            max: .9,
            divisions: 80,
            label: '${(_cut * 100).round()}%',
            onChanged: _busy ? null : (value) => setState(() => _cut = value)),
      ],
      if (tool == AdvancedPdfTool.spread || tool == AdvancedPdfTool.booklet)
        _switch('Right-to-left reading order', _rtl, (value) => _rtl = value),
      if (tool == AdvancedPdfTool.booklet)
        const Text(
            'Print double-sided in landscape and flip on the short edge.'),
      if (tool == AdvancedPdfTool.header) ...[
        TextField(
            controller: _stamp,
            enabled: !_busy,
            maxLength: 160,
            decoration:
                const InputDecoration(labelText: 'Header or footer text')),
        _menu(
            'Position',
            _stampPosition,
            const {
              StampPosition.topLeft: 'Top left',
              StampPosition.topCenter: 'Top center',
              StampPosition.topRight: 'Top right',
              StampPosition.bottomLeft: 'Bottom left',
              StampPosition.bottomCenter: 'Bottom center',
              StampPosition.bottomRight: 'Bottom right',
            },
            (value) => _stampPosition = value),
      ],
      if (tool == AdvancedPdfTool.overlay) ...[
        _chooseOther('Choose overlay PDF'),
        _field(_otherPage, 'Page in overlay PDF'),
        _switch('Place behind content', _behind, (value) => _behind = value),
      ],
      if (tool == AdvancedPdfTool.blanks && _source != null)
        OutlinedButton(
            onPressed: _busy ? null : _inspect,
            child: const Text('Find blank pages')),
      if (_blankPages != null)
        Text(_blankPages!.isEmpty
            ? 'No likely blank pages found.'
            : 'Select the pages to remove after reviewing the thumbnails.'),
      if (_attachments != null && _attachments!.isEmpty)
        const Text('No document attachments found.'),
      if (_error != null)
        Text(_error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
      if (_busy) const LinearProgressIndicator(),
    ];
    final blanks = _blankPages ?? const <int>[];
    final attachments = _attachments ?? const <PdfAttachmentEntry>[];
    return ToolScaffold(
      appBar: AppBar(title: Text(tool.title)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: controls.length + blanks.length + attachments.length,
                itemBuilder: (context, index) {
                  if (index < controls.length) return controls[index];
                  index -= controls.length;
                  if (index < blanks.length) {
                    final page = blanks[index];
                    return _BlankPageRow(
                        path: _source!,
                        page: page,
                        checked: _checked.contains(page),
                        onChanged: _busy
                            ? null
                            : (value) {
                                setState(() => value
                                    ? _checked.add(page)
                                    : _checked.remove(page));
                              });
                  }
                  final entry = attachments[index - blanks.length];
                  return ListTile(
                    leading: Checkbox(
                      value: _checked.contains(entry.index),
                      semanticLabel: 'Select ${entry.name} for removal',
                      onChanged: _busy
                          ? null
                          : (value) {
                              setState(() => value == true
                                  ? _checked.add(entry.index)
                                  : _checked.remove(entry.index));
                            },
                    ),
                    title: Text(entry.name, overflow: TextOverflow.ellipsis),
                    trailing: PopupMenuButton<bool>(
                      enabled: !_busy,
                      tooltip: 'Attachment actions',
                      onSelected: (open) => _attachmentAction(entry, open),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: true, child: Text('Open')),
                        PopupMenuItem(
                            value: false, child: Text('Extract copy')),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: canSave ? _save : null,
                  child: Text(switch (tool) {
                    AdvancedPdfTool.attachments =>
                      'Save copy without selected files',
                    AdvancedPdfTool.comments => 'Export report',
                    _ => 'Save PDF copy',
                  }),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlankPageRow extends StatelessWidget {
  const _BlankPageRow({
    required this.path,
    required this.page,
    required this.checked,
    this.onChanged,
  });

  final String path;
  final int page;
  final bool checked;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        title: Text('Page $page'),
        value: checked,
        onChanged:
            onChanged == null ? null : (value) => onChanged!(value == true),
        secondary: SizedBox(
          width: 48,
          height: 64,
          child: PdfDocumentViewBuilder.file(path,
              builder: (context, document) =>
                  PdfPageView(document: document, pageNumber: page)),
        ),
      );
}

class _SpreadPreview extends StatelessWidget {
  const _SpreadPreview(
      {required this.path, required this.selection, required this.cut});

  final String path;
  final TextEditingController selection;
  final double cut;

  @override
  Widget build(BuildContext context) => PdfDocumentViewBuilder.file(
        path,
        useProgressiveLoading: false,
        builder: (context, document) {
          if (document == null || document.pages.isEmpty) {
            return const SizedBox.shrink();
          }
          return ValueListenableBuilder<TextEditingValue>(
            valueListenable: selection,
            builder: (context, value, _) {
              final first =
                  int.tryParse(value.text.trim().split(RegExp(r'[,\-]')).first);
              final page = document
                  .pages[(first ?? 1).clamp(1, document.pages.length) - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SizedBox(
                  height: 192,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: page.width / page.height,
                      child: LayoutBuilder(
                        builder: (context, viewport) => Stack(
                          fit: StackFit.expand,
                          children: [
                            PdfPageView(
                                document: document,
                                pageNumber: page.pageNumber),
                            Positioned(
                              left: viewport.maxWidth * cut - 2,
                              top: 0,
                              bottom: 0,
                              width: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color:
                                      Theme.of(context).colorScheme.onSurface,
                                  border: Border.symmetric(
                                      vertical: BorderSide(
                                    color:
                                        Theme.of(context).colorScheme.surface,
                                  )),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
}
