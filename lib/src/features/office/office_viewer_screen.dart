import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';

import '../../shared/theme/arc_icons.dart';
import '../../shared/utils/glass_bottom_sheet.dart';
import '../../shared/widgets/dynamic_island_notification.dart';

enum _OfficeAction { open, share, zoomIn, zoomOut }

const _officeChannel = MethodChannel('com.arcpdf.app/libreoffice');

class OfficeViewerScreen extends StatefulWidget {
  const OfficeViewerScreen({
    super.key,
    required this.path,
    required this.name,
  });

  static const _formats = ['doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt'];

  final String path;
  final String name;

  static Future<void> pick(BuildContext context, {bool replace = false}) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _formats,
      );
      if (!context.mounted || result == null) return;
      final file = result.files.single;
      final path = file.path;
      if (path == null) {
        DynamicIslandNotification.show(
            context, 'The document could not be read.');
        return;
      }
      final route = MaterialPageRoute<void>(
        builder: (_) => OfficeViewerScreen(path: path, name: file.name),
      );
      final navigator = Navigator.of(context);
      if (replace) {
        await navigator.pushReplacement<void, void>(route);
      } else {
        await navigator.push(route);
      }
    } on PlatformException {
      if (context.mounted) {
        DynamicIslandNotification.show(
            context, 'The document picker could not open.');
      }
    }
  }

  @override
  State<OfficeViewerScreen> createState() => _OfficeViewerScreenState();
}

class _OfficeViewerScreenState extends State<OfficeViewerScreen> {
  final _viewer = PdfViewerController();
  final _search = TextEditingController();
  final _password = TextEditingController();
  PdfTextSearcher? _searcher;
  String? _preview;
  String? _error;
  bool _loading = true;
  bool _searching = false;
  bool _showControls = true;
  int _page = 1;
  int _pageCount = 0;

  bool get _slides =>
      RegExp(r'\.pptx?$', caseSensitive: false).hasMatch(widget.name);

  @override
  void initState() {
    super.initState();
    unawaited(_convert());
  }

  Future<void> _convert([String? password]) async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final path = await _officeChannel.invokeMethod<String>('convert', {
        'path': widget.path,
        'password': password,
      });
      if (!mounted) {
        if (path != null) unawaited(_discard(path));
        return;
      }
      setState(() {
        _preview = path;
        _error = path == null ? 'conversion' : null;
        _loading = false;
      });
    } on PlatformException catch (failure) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = failure.code;
        });
      }
    }
  }

  Future<void> _discard(String path) async {
    try {
      await _officeChannel.invokeMethod<void>('discard', path);
    } on PlatformException {
      // The worker also expires abandoned previews from its cache.
    } on MissingPluginException catch (_) {
      // The Flutter engine may have already unregistered this channel.
    }
  }

  void _unlock() {
    final password = _password.text;
    if (password.isEmpty) return;
    _password.clear();
    unawaited(_convert(password));
  }

  void _pageChanged(int? page) {
    if (mounted && page != null && _page != page) {
      setState(() => _page = page);
    }
  }

  void _ready(PdfDocument document, PdfViewerController controller) {
    if (!mounted) return;
    _searcher?.dispose();
    _searcher = PdfTextSearcher(controller);
    setState(() {
      _pageCount = document.pages.length;
      _page = controller.pageNumber ?? 1;
    });
  }

  Future<void> _goTo(int page) => _viewer.goToPage(pageNumber: page);

  Future<void> _showPages() async {
    final selected = await showAppBottomSheet<int>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_slides ? 'Slides' : 'Pages',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Flexible(
            child: Material(
              type: MaterialType.transparency,
              child: GridView.builder(
                shrinkWrap: true,
                itemCount: _pageCount,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 156,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                itemBuilder: (context, index) {
                  final page = index + 1;
                  return OutlinedButton(
                    onPressed: () => Navigator.pop(context, page),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: page == _page
                          ? Theme.of(context).colorScheme.surfaceContainerHigh
                          : null,
                      padding: const EdgeInsets.all(8),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: PdfPageView(
                            document: _viewer.document,
                            pageNumber: page,
                          ),
                        ),
                        Text('$page', maxLines: 1),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
    if (mounted && selected != null && _viewer.isReady) await _goTo(selected);
  }

  Future<void> _perform(_OfficeAction action) async {
    switch (action) {
      case _OfficeAction.open:
        await OfficeViewerScreen.pick(context, replace: true);
      case _OfficeAction.share:
        try {
          await SharePlus.instance.share(
            ShareParams(files: [XFile(widget.path, name: widget.name)]),
          );
        } on PlatformException {
          if (mounted) {
            DynamicIslandNotification.show(
                context, 'The document could not be shared.');
          }
        }
      case _OfficeAction.zoomIn:
        if (_viewer.isReady) await _viewer.zoomUp();
      case _OfficeAction.zoomOut:
        if (_viewer.isReady) await _viewer.zoomDown();
    }
  }

  void _closeSearch() {
    _search.clear();
    _searcher?.resetTextSearch();
    setState(() => _searching = false);
  }

  @override
  void dispose() {
    _searcher?.dispose();
    _search.dispose();
    _password.dispose();
    final preview = _preview;
    if (preview != null) unawaited(_discard(preview));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _preview;
    final titleSize = theme.textTheme.titleLarge?.fontSize ?? 22;
    final toolbarHeight = math.max(
      kToolbarHeight,
      MediaQuery.textScalerOf(context).scale(titleSize) + 20,
    );
    return Scaffold(
      appBar: !_showControls
          ? null
          : AppBar(
              toolbarHeight: toolbarHeight,
              title: _searching
                  ? TextField(
                      controller: _search,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (value) => _searcher?.startTextSearch(value),
                      decoration: const InputDecoration(
                        hintText: 'Find in document',
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    )
                  : Text(widget.name, overflow: TextOverflow.ellipsis),
              actions: _searching
                  ? [
                      IconButton(
                        icon: const Icon(ArcIcons.close),
                        tooltip: 'Close search',
                        onPressed: _closeSearch,
                      ),
                    ]
                  : [
                      if (_pageCount > 0)
                        IconButton(
                          icon: const Icon(ArcIcons.search),
                          tooltip: 'Find text',
                          onPressed: () => setState(() => _searching = true),
                        ),
                      PopupMenuButton<_OfficeAction>(
                        icon: const Icon(ArcIcons.more),
                        tooltip: 'Document actions',
                        onSelected: _perform,
                        itemBuilder: (context) => [
                          if (_pageCount > 0) ...[
                            const PopupMenuItem(
                              value: _OfficeAction.zoomIn,
                              child: Text('Zoom in'),
                            ),
                            const PopupMenuItem(
                              value: _OfficeAction.zoomOut,
                              child: Text('Zoom out'),
                            ),
                          ],
                          const PopupMenuItem(
                            value: _OfficeAction.share,
                            child: Text('Share original'),
                          ),
                          const PopupMenuItem(
                            value: _OfficeAction.open,
                            child: Text('Open another document'),
                          ),
                        ],
                      ),
                    ],
            ),
      body: SafeArea(
        top: !_showControls,
        child: preview == null ? _status(theme) : _document(preview, theme),
      ),
      bottomNavigationBar:
          _showControls && _pageCount > 0 ? _navigation(theme) : null,
    );
  }

  Widget _document(String preview, ThemeData theme) {
    return PdfViewer.file(
      preview,
      controller: _viewer,
      params: PdfViewerParams(
        onViewerReady: _ready,
        onPageChanged: _pageChanged,
        backgroundColor: theme.colorScheme.surfaceContainerLow,
        pageDropShadow: null,
        sizeDelegateProvider: const PdfViewerSizeDelegateProviderLegacy(
          maxScale: 8,
        ),
        textSelectionParams: const PdfTextSelectionParams(enabled: true),
        layoutPages: _slides ? _slideLayout : null,
        pageAnchor: _slides ? PdfPageAnchor.all : PdfPageAnchor.top,
        pagePaintCallbacks: [
          if (_searcher case final searcher?)
            searcher.pageTextMatchPaintCallback,
        ],
        viewerOverlayBuilder: (context, size, _) => [
          PdfOverlayInteractionRegion(
            onTap: (_) {
              if (_searching) return false;
              setState(() => _showControls = !_showControls);
              return true;
            },
            child: SizedBox.fromSize(size: size),
          ),
        ],
        errorBannerBuilder: (context, error, stackTrace, documentRef) =>
            const Center(
                child: Text('The document preview could not be read.')),
      ),
    );
  }

  PdfPageLayout _slideLayout(List<PdfPage> pages, PdfViewerParams params) {
    final height =
        pages.fold<double>(0, (h, page) => math.max(h, page.height)) +
            params.margin * 2;
    var left = params.margin;
    final layouts = <Rect>[];
    for (final page in pages) {
      layouts.add(Rect.fromLTWH(
        left,
        (height - page.height) / 2,
        page.width,
        page.height,
      ));
      left += page.width + params.margin;
    }
    return PdfPageLayout(
        pageLayouts: layouts, documentSize: Size(left, height));
  }

  Widget _status(ThemeData theme) {
    final passwordRequired = _error == 'password' || _error == 'wrong_password';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loading) ...[
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                const Text('Preparing document…'),
              ] else if (passwordRequired) ...[
                Text('Unlock document', style: theme.textTheme.titleLarge),
                const SizedBox(height: 16),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _unlock(),
                  decoration: InputDecoration(
                    labelText: 'Document password',
                    errorText: _error == 'wrong_password'
                        ? 'Incorrect password'
                        : null,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: _unlock, child: const Text('Unlock')),
              ] else ...[
                const Icon(ArcIcons.error),
                const SizedBox(height: 12),
                Text(
                  switch (_error) {
                    'missing' => 'The selected file is unavailable.',
                    'size' => 'This file exceeds the 32 MB viewing limit.',
                    'output_size' =>
                      'This document produces a preview that is too large.',
                    'engine' =>
                      'LibreOffice could not start. Try opening the file again.',
                    _ =>
                      'This document could not be opened. It may be damaged or unsupported.',
                  },
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => unawaited(_convert()),
                  child: const Text('Try again'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _navigation(ThemeData theme) {
    final kind = _slides ? 'slide' : 'page';
    final searcher = _searcher;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: _searching && searcher != null
            ? ListenableBuilder(
                listenable: searcher,
                builder: (context, child) => Row(
                  children: [
                    IconButton(
                      icon: const Icon(ArcIcons.previous),
                      tooltip: 'Previous match',
                      onPressed:
                          searcher.hasMatches ? searcher.goToPrevMatch : null,
                    ),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          searcher.isSearching
                              ? 'Finding matches…'
                              : searcher.matches.isEmpty
                                  ? (_search.text.trim().isEmpty
                                      ? 'Enter text to find'
                                      : 'No matches')
                                  : '${(searcher.currentIndex ?? 0) + 1} of ${searcher.matches.length} matches',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(ArcIcons.next),
                      tooltip: 'Next match',
                      onPressed:
                          searcher.hasMatches ? searcher.goToNextMatch : null,
                    ),
                  ],
                ),
              )
            : Row(
                children: [
                  IconButton(
                    icon: const Icon(ArcIcons.previous),
                    tooltip: 'Previous $kind',
                    onPressed: _page > 1 ? () => _goTo(_page - 1) : null,
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: _showPages,
                      child: Text(
                        '${_slides ? 'Slide' : 'Page'} $_page of $_pageCount',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(ArcIcons.next),
                    tooltip: 'Next $kind',
                    onPressed:
                        _page < _pageCount ? () => _goTo(_page + 1) : null,
                  ),
                ],
              ),
      ),
    );
  }
}
