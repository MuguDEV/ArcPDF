import 'package:arcpdf/src/shared/theme/arc_icons.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../pdf/application/pdf_error_handler.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../tools_service.dart';
import '../pdf_page_tools.dart';
import '../utils/run_tool_action.dart';
import '../widgets/in_app_pdf_selector.dart';
import '../utils/tools_directory_util.dart';
import '../job_queue.dart';

import '../../../shared/widgets/empty_state.dart';
import '../widgets/tool_scaffold.dart';
import '../../pdf/domain/pdf_file_item.dart';

class RearrangePagesPage extends StatefulWidget {
  final PdfFileItem? initialFile;
  const RearrangePagesPage({super.key, this.initialFile, this.openDocument});

  final Future<PdfDocument> Function(String)? openDocument;

  @override
  State<RearrangePagesPage> createState() => _RearrangePagesPageState();
}

class _RearrangePagesPageState extends State<RearrangePagesPage> {
  String? _selectedFile;
  PdfDocument? _document;
  List<_OrganizedPage> _pageOrder = [];
  final _selected = <_OrganizedPage>{};
  bool _saving = false;
  bool _showGrid = true;
  _OrganizedPage? _previewPage;
  int _loadGeneration = 0;

  @override
  void dispose() {
    _document?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialFile != null) {
      _loadPdf(widget.initialFile!.path);
    }
  }

  Future<void> _pickFile() async {
    final paths = await InAppPdfSelector.show(context, allowMultiple: false);
    if (!mounted) return;
    if (paths != null && paths.isNotEmpty) {
      _loadPdf(paths.first);
    }
  }

  Future<void> _loadPdf(String path) async {
    final generation = ++_loadGeneration;
    final previous = _document;
    setState(() {
      _selectedFile = path;
      _document = null;
      _pageOrder = [];
      _selected.clear();
      _previewPage = null;
    });
    await previous?.dispose();
    try {
      final doc = await (widget.openDocument ?? PdfDocument.openFile)(path);
      if (!mounted || generation != _loadGeneration) {
        await doc.dispose();
        return;
      }
      setState(() {
        _document = doc;
        _pageOrder = List.generate(doc.pages.length, (i) => _OrganizedPage(i));
      });
    } catch (e) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _selectedFile = null);
        PdfErrorHandler.show(context, e, contextMessage: 'Failed to load PDF.');
      }
    }
  }

  Future<void> _processPdf({bool extract = false}) async {
    final input = _selectedFile;
    final pages = _pageOrder
        .where((page) => !extract || _selected.contains(page))
        .toList();
    if (input == null || pages.isEmpty || _saving) return;
    final edits = [
      for (final page in pages)
        (
          number: page.originalIndex + 1,
          turns: page.turns,
          crop: page.crop,
        ),
    ];
    final pageNumbers = edits.map((edit) => edit.number).toList();
    final hasEdits = pageNumbers.toSet().length != pageNumbers.length ||
        edits.any((edit) => edit.turns != 0 || edit.crop != fullPageCrop);
    final progress =
        ValueNotifier(const JobProgress(percentage: 0, stage: 'Preparing…'));
    VoidCallback? cancel;
    setState(() => _saving = true);
    try {
      await runToolAction(context,
          title: 'Saving PDF',
          inputPaths: [input],
          progress: hasEdits ? null : progress,
          onCancel: hasEdits ? null : () => cancel?.call(), action: () async {
        final dir = await ToolsDirectoryUtil.getDefaultOutputDirectory();
        final label = extract ? 'Extracted' : 'Organized';
        final output = p.join(
            dir, '${label}_${DateTime.now().microsecondsSinceEpoch}.pdf');
        if (hasEdits) return PdfPageTools.organize(input, output, edits);
        return ToolsService.rearrangePdf(input, output, pageNumbers,
            onProgress: (value) => progress.value = value,
            onHandle: (handle) => cancel = handle.cancel);
      });
    } finally {
      progress.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  void _rotate(_OrganizedPage page) {
    setState(() {
      page.turns = (page.turns + 1) % 4;
      page.crop = rotatePageCrop(page.crop);
    });
  }

  Future<void> _crop(_OrganizedPage page) async {
    final document = _document;
    if (document == null) return;
    final source = document.pages[page.originalIndex];
    final crop = await showDialog<Rect>(
      context: context,
      builder: (_) => _CropPageDialog(
        aspect: page.turns.isOdd
            ? source.height / source.width
            : source.width / source.height,
        crop: page.crop,
        preview: RotatedBox(
          quarterTurns: page.turns,
          child: PdfPageView(
              document: document, pageNumber: page.originalIndex + 1),
        ),
      ),
    );
    if (!mounted ||
        crop == null ||
        _document != document ||
        !_pageOrder.contains(page)) {
      return;
    }
    setState(() => page.crop = crop);
  }

  void _duplicateSelected() {
    setState(() {
      _pageOrder = [
        for (final page in _pageOrder) ...[
          page,
          if (_selected.contains(page)) page.duplicate(),
        ],
      ];
    });
  }

  void _movePage(int from, int to) {
    setState(() {
      final page = _pageOrder.removeAt(from);
      _pageOrder.insert(to, page);
    });
  }

  Widget _pageMenu(_OrganizedPage page, int index) => PopupMenuButton<String>(
        icon: const Icon(ArcIcons.menu),
        tooltip: 'Actions for page ${index + 1}',
        enabled: !_saving,
        onSelected: (action) {
          final currentIndex = _pageOrder.indexOf(page);
          if (currentIndex < 0) return;
          switch (action) {
            case 'rotate':
              _rotate(page);
            case 'crop':
              _crop(page);
            case 'duplicate':
              setState(
                  () => _pageOrder.insert(currentIndex + 1, page.duplicate()));
            case 'remove':
              if (_pageOrder.length <= 1) return;
              setState(() {
                _pageOrder.remove(page);
                _selected.remove(page);
                if (_previewPage == page) _previewPage = null;
              });
            case 'earlier':
              if (currentIndex > 0) _movePage(currentIndex, currentIndex - 1);
            case 'later':
              if (currentIndex < _pageOrder.length - 1) {
                _movePage(currentIndex, currentIndex + 1);
              }
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
              value: 'earlier',
              enabled: index > 0,
              child: const Text('Move earlier')),
          PopupMenuItem(
              value: 'later',
              enabled: index + 1 < _pageOrder.length,
              child: const Text('Move later')),
          const PopupMenuItem(value: 'rotate', child: Text('Rotate clockwise')),
          const PopupMenuItem(value: 'crop', child: Text('Crop margins')),
          const PopupMenuItem(
              value: 'duplicate', child: Text('Duplicate page')),
          PopupMenuItem(
              value: 'remove',
              enabled: _pageOrder.length > 1,
              child: const Text('Remove page')),
        ],
      );

  Widget _pagePreview(_OrganizedPage page) => RepaintBoundary(
        child: RotatedBox(
          quarterTurns: page.turns,
          child: PdfPageView(
            document: _document,
            pageNumber: page.originalIndex + 1,
          ),
        ),
      );

  Widget _buildPageGrid() {
    if (_pageOrder.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final preview = _previewPage ?? _pageOrder.first;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 180,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 184,
            ),
            itemCount: _pageOrder.length,
            itemBuilder: (context, index) {
              final page = _pageOrder[index];
              return Material(
                key: ObjectKey(page),
                color: preview == page
                    ? theme.colorScheme.secondaryContainer
                    : theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _previewPage = page),
                        child: Semantics(
                          label: 'Preview page ${index + 1}',
                          selected: preview == page,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: _pagePreview(page),
                          ),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Checkbox(
                          semanticLabel: 'Select page ${index + 1}',
                          value: _selected.contains(page),
                          onChanged: (selected) => setState(() {
                            if (selected == true) {
                              _selected.add(page);
                            } else {
                              _selected.remove(page);
                            }
                          }),
                        ),
                        Expanded(
                          child: Text('${index + 1}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        _pageMenu(page, index),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          flex: 2,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Expanded(child: _pagePreview(preview)),
                const SizedBox(height: 8),
                Text(
                    'Page ${_pageOrder.indexOf(preview) + 1} · Source ${preview.originalIndex + 1}'),
                if (preview.crop != fullPageCrop) const Text('Cropped'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canShowGrid = MediaQuery.sizeOf(context).width >= 880;

    return ToolScaffold(
      maxWidth: 880,
      appBar: AppBar(
        title: const Text('Organize pages'),
        actions: [
          if (canShowGrid && _pageOrder.isNotEmpty)
            IconButton(
              tooltip: _showGrid ? 'Use page list' : 'Use page grid',
              icon: Icon(_showGrid ? ArcIcons.listNumbers : ArcIcons.grid),
              onPressed: () => setState(() => _showGrid = !_showGrid),
            ),
          if (_pageOrder.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'Page order actions',
              enabled: !_saving,
              onSelected: (action) {
                if (action == 'reverse') {
                  setState(() => _pageOrder = _pageOrder.reversed.toList());
                } else {
                  _duplicateSelected();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'reverse',
                  enabled: _pageOrder.length > 1,
                  child: const Text('Reverse page order'),
                ),
                PopupMenuItem(
                  value: 'duplicate',
                  enabled: _selected.isNotEmpty,
                  child: const Text('Duplicate selected pages'),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _selectedFile == null
                ? const ArcEmptyState(
                    icon: ArcIcons.grid,
                    title: 'No PDF selected',
                    subtitle: 'Choose a PDF to organize its pages.',
                  )
                : _document == null
                    ? const Center(child: CircularProgressIndicator())
                    : canShowGrid && _showGrid
                        ? _buildPageGrid()
                        : ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            padding: const EdgeInsets.symmetric(
                                vertical: 16, horizontal: 16),
                            itemCount: _pageOrder.length,
                            onReorderItem: _movePage,
                            proxyDecorator: (child, index, animation) {
                              return AnimatedBuilder(
                                animation: animation,
                                builder: (BuildContext context, Widget? child) {
                                  final double animValue = Curves.easeInOut
                                      .transform(animation.value);
                                  final double elevation =
                                      lerpDouble(0, 8, animValue)!;
                                  return Material(
                                    elevation: elevation,
                                    color: Colors.transparent,
                                    shadowColor: Colors.black26,
                                    borderRadius: BorderRadius.circular(24),
                                    child: child,
                                  );
                                },
                                child: child,
                              );
                            },
                            itemBuilder: (context, index) {
                              final page = _pageOrder[index];
                              final originalIndex = page.originalIndex;
                              return Container(
                                key: ObjectKey(page),
                                margin: const EdgeInsets.only(bottom: 12.0),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(24),
                                  border: Border.all(
                                    color: theme.colorScheme.outlineVariant
                                        .withValues(alpha: 0.5),
                                    width: 1.0,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        semanticLabel:
                                            'Select page ${index + 1}',
                                        value: _selected.contains(page),
                                        onChanged: (selected) => setState(() {
                                          if (selected == true) {
                                            _selected.add(page);
                                          } else {
                                            _selected.remove(page);
                                          }
                                        }),
                                      ),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: SizedBox(
                                          width: 60,
                                          height: 80,
                                          child: RotatedBox(
                                            quarterTurns: page.turns,
                                            child: PdfPageView(
                                              document: _document,
                                              pageNumber: originalIndex + 1,
                                              alignment: Alignment.center,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Text(
                                          'Page ${index + 1} · Source ${originalIndex + 1}${page.crop != fullPageCrop ? '\nCropped' : ''}',
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          _pageMenu(page, index),
                                          const SizedBox(height: 4),
                                          ReorderableDragStartListener(
                                            index: index,
                                            child: MouseRegion(
                                              cursor: SystemMouseCursors.grab,
                                              child: Icon(ArcIcons.drag,
                                                  color: theme.colorScheme
                                                      .onSurfaceVariant
                                                      .withValues(alpha: 0.5)),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selected.isNotEmpty)
                    FilledButton.icon(
                      onPressed:
                          _saving ? null : () => _processPdf(extract: true),
                      icon: const Icon(ArcIcons.split),
                      label:
                          Text('Extract selected pages (${_selected.length})'),
                    ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    children: [
                      OutlinedButton(
                        onPressed: _saving ? null : _pickFile,
                        child: Text(_selectedFile == null
                            ? 'Select PDF'
                            : 'Change PDF'),
                      ),
                      FilledButton(
                        onPressed: !_saving && _pageOrder.isNotEmpty
                            ? _processPdf
                            : null,
                        child: const Text('Save PDF'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

class _OrganizedPage {
  _OrganizedPage(this.originalIndex,
      {this.turns = 0, this.crop = fullPageCrop});

  final int originalIndex;
  int turns;
  Rect crop;

  _OrganizedPage duplicate() =>
      _OrganizedPage(originalIndex, turns: turns, crop: crop);
}

class _CropPageDialog extends StatefulWidget {
  const _CropPageDialog(
      {required this.preview, required this.crop, required this.aspect});

  final Widget preview;
  final Rect crop;
  final double aspect;

  @override
  State<_CropPageDialog> createState() => _CropPageDialogState();
}

class _CropPageDialogState extends State<_CropPageDialog> {
  late Rect _crop = widget.crop;

  Widget _slider(String label, double value, ValueChanged<double> onChanged) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$label · ${(value * 100).round()}%'),
          Slider(
            value: value.clamp(0.0, .9),
            max: .9,
            divisions: 90,
            label: '${(value * 100).round()}%',
            semanticFormatterCallback: (value) =>
                '$label, ${(value * 100).round()} percent',
            onChanged: onChanged,
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Crop margins'),
        content: SizedBox(
          width: 340,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 200,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: widget.aspect,
                    child: LayoutBuilder(builder: (context, size) {
                      final width = size.maxWidth;
                      final height = size.maxHeight;
                      final shade = Theme.of(context)
                          .colorScheme
                          .scrim
                          .withValues(alpha: .55);
                      return Stack(fit: StackFit.expand, children: [
                        widget.preview,
                        Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: _crop.top * height,
                            child: ColoredBox(color: shade)),
                        Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            height: (1 - _crop.bottom) * height,
                            child: ColoredBox(color: shade)),
                        Positioned(
                            left: 0,
                            top: _crop.top * height,
                            height: _crop.height * height,
                            width: _crop.left * width,
                            child: ColoredBox(color: shade)),
                        Positioned(
                            right: 0,
                            top: _crop.top * height,
                            height: _crop.height * height,
                            width: (1 - _crop.right) * width,
                            child: ColoredBox(color: shade)),
                      ]);
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _slider(
                  'Left',
                  _crop.left,
                  (value) => setState(() => _crop = Rect.fromLTRB(
                      value.clamp(0.0, _crop.right - .06),
                      _crop.top,
                      _crop.right,
                      _crop.bottom))),
              _slider(
                  'Top',
                  _crop.top,
                  (value) => setState(() => _crop = Rect.fromLTRB(
                      _crop.left,
                      value.clamp(0.0, _crop.bottom - .06),
                      _crop.right,
                      _crop.bottom))),
              _slider(
                  'Right',
                  1 - _crop.right,
                  (value) => setState(() => _crop = Rect.fromLTRB(
                      _crop.left,
                      _crop.top,
                      (1 - value).clamp(_crop.left + .06, 1.0),
                      _crop.bottom))),
              _slider(
                  'Bottom',
                  1 - _crop.bottom,
                  (value) => setState(() => _crop = Rect.fromLTRB(
                      _crop.left,
                      _crop.top,
                      _crop.right,
                      (1 - value).clamp(_crop.top + .06, 1.0)))),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => setState(() => _crop = fullPageCrop),
              child: const Text('Reset')),
          TextButton(
              onPressed: () => Navigator.pop(context, _crop),
              child: const Text('Apply crop')),
        ],
      );
}
