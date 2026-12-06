import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../shared/theme/arc_icons.dart';
import '../../shared/utils/glass_bottom_sheet.dart';
import '../../shared/widgets/dynamic_island_notification.dart';

import 'office_history.dart';
import 'office_platform.dart';
import 'office_spreadsheet_screen.dart';
import 'office_text_screen.dart';

enum _OfficeAction {
  open,
  share,
  zoomIn,
  zoomOut,
  fit,
  export,
  outline,
  bookmarks,
  presentation,
}

class OfficeViewerScreen extends StatefulWidget {
  const OfficeViewerScreen({
    super.key,
    required this.path,
    required this.name,
    this.printLayout = false,
  });

  final String path;
  final String name;
  final bool printLayout;

  static Future<void> open(BuildContext context, String path, String name,
      {bool replace = false, bool printLayout = false}) async {
    final navigator = Navigator.of(context);
    final route = MaterialPageRoute<void>(
        builder: (_) => OfficeViewerScreen(
            path: path, name: name, printLayout: printLayout));
    if (replace) {
      await navigator.pushReplacement<void, void>(route);
    } else {
      await navigator.push(route);
    }
  }

  static Future<void> pick(BuildContext context, {bool replace = false}) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: officeFormats,
      );
      if (!context.mounted || result == null) return;
      final file = result.files.single;
      final path = file.path;
      if (path == null) {
        DynamicIslandNotification.show(
            context, 'The document could not be read.');
        return;
      }
      final local = await preservePickedOfficeFile(path, file.name);
      if (context.mounted) {
        await open(context, local, file.name, replace: replace);
      }
    } on FileSystemException catch (failure) {
      if (context.mounted) {
        DynamicIslandNotification.show(
            context,
            failure.message.contains('32 MB')
                ? failure.message
                : 'The document could not be copied.');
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
  int _initialPage = 1;
  List<int> _bookmarks = const [];
  String? _ticket;
  Timer? _deadline;
  bool _exporting = false;
  bool get _isText =>
      !widget.printLayout && p.extension(widget.name).toLowerCase() == '.txt';
  bool get _isGrid =>
      !widget.printLayout &&
      const ['.xls', '.xlsx'].contains(p.extension(widget.name).toLowerCase());
  bool get _isWord =>
      const ['.doc', '.docx'].contains(p.extension(widget.name).toLowerCase());

  bool get _slides =>
      RegExp(r'\.pptx?$', caseSensitive: false).hasMatch(widget.name);

  @override
  void initState() {
    super.initState();
    if (_isText || _isGrid) return;
    final history = OfficeHistoryEntry.read(widget.path);
    _initialPage = history?.page ?? 1;
    _bookmarks = history?.bookmarks ?? const [];
    unawaited(_convert());
  }

  Future<void> _convert([String? password]) async {
    final ticket = newOfficeTicket();
    _ticket = ticket;
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 90), () => _cancel('timeout'));
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final path = await officeChannel.invokeMethod<String>('convert', {
        'path': widget.path,
        'password': password,
        'ticket': ticket,
      });
      if (!mounted || _ticket != ticket) {
        if (path != null) unawaited(discardOfficeOutput(path));
        return;
      }
      setState(() {
        _preview = path;
        _error = path == null ? 'conversion' : null;
        _loading = false;
      });
    } on PlatformException catch (failure) {
      if (mounted && _ticket == ticket) {
        setState(() {
          _loading = false;
          _error = failure.code;
        });
      }
    } on MissingPluginException {
      if (mounted && _ticket == ticket) {
        setState(() {
          _loading = false;
          _error = 'engine';
        });
      }
    } finally {
      if (_ticket == ticket) {
        _deadline?.cancel();
        _ticket = null;
      }
    }
  }

  void _cancel([String code = 'cancelled']) {
    final ticket = _ticket;
    if (ticket == null) return;
    _ticket = null;
    _deadline?.cancel();
    unawaited(cancelOfficeRequest(ticket));
    if (mounted) {
      setState(() {
        _loading = false;
        _error = code;
      });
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
      if (_pageCount > 0) unawaited(_savePosition());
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
    unawaited(_savePosition(opened: true));
  }

  Future<void> _savePosition({bool opened = false}) => OfficeHistoryEntry.save(
        path: widget.path,
        name: widget.name,
        page: _page,
        bookmarks: _bookmarks,
        opened: opened,
      );

  Future<void> _exportPdf() async {
    if (_exporting || _preview == null) return;
    setState(() => _exporting = true);
    try {
      final saved = await const MethodChannel('com.arcpdf.app/office_export')
          .invokeMethod<bool>('savePdf', {
        'path': _preview,
        'name': '${p.basenameWithoutExtension(widget.name)}.pdf',
      });
      if (saved == true && mounted) {
        DynamicIslandNotification.show(context, 'PDF saved.');
      }
    } on PlatformException {
      if (mounted) {
        DynamicIslandNotification.show(context, 'The PDF could not be saved.');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _outline() async {
    final nodes = await _viewer.document.loadOutline();
    if (!mounted) return;
    final entries = <({String label, int page, int depth})>[];
    void visit(List<PdfOutlineNode> list, int depth) {
      for (final node in list) {
        if (node.dest case final dest?) {
          entries.add((label: node.title, page: dest.pageNumber, depth: depth));
        }
        visit(node.children, depth + 1);
      }
    }

    visit(nodes, 0);
    await _showLinks(
        'Headings', entries, 'This document has no heading outline.');
  }

  Future<void> _showLinks(String title,
      List<({String label, int page, int depth})> entries, String empty) async {
    final selected = await showAppBottomSheet<int>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (entries.isEmpty)
            Padding(padding: const EdgeInsets.all(16), child: Text(empty)),
          if (entries.isNotEmpty)
            Flexible(
                child: Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        return ListTile(
                          contentPadding: EdgeInsetsDirectional.only(
                              start: 16 + math.min(entry.depth, 4) * 12,
                              end: 16),
                          title: Text(entry.label),
                          trailing: Text('${entry.page}'),
                          onTap: () => Navigator.pop(context, entry.page),
                        );
                      },
                    ))),
        ],
      ),
    );
    if (mounted && selected != null && _viewer.isReady) await _goTo(selected);
  }

  Future<void> _showSearchResults(PdfTextSearcher searcher) async {
    final matches = List<PdfPageTextRange>.of(searcher.matches);
    final selection = await showAppBottomSheet<PdfPageTextRange>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Search results',
              style: Theme.of(context).textTheme.titleMedium),
          Flexible(
              child: Material(
                  type: MaterialType.transparency,
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final match = matches[index];
                      final fullText = match.pageText.fullText;
                      final start = math.max(match.start - 34, 0);
                      final end = math.min(match.end + 48, fullText.length);
                      final kind = _slides ? 'Slide' : 'Page';
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (index == 0 ||
                                matches[index - 1].pageNumber !=
                                    match.pageNumber)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                child: Text('$kind ${match.pageNumber}',
                                    style:
                                        Theme.of(context).textTheme.labelLarge),
                              ),
                            ListTile(
                              title: Text(
                                  fullText
                                      .substring(start, end)
                                      .replaceAll(RegExp(r'\s+'), ' '),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.pop(context, match),
                            ),
                          ]);
                    },
                  ))),
        ],
      ),
    );
    if (mounted && selection != null) {
      final index = searcher.matches.indexOf(selection);
      if (index >= 0) await searcher.goToMatchOfIndex(index);
    }
  }

  Future<void> _present() async {
    final page = await Navigator.of(context).push<int>(
      MaterialPageRoute(
          builder: (_) => _PresentationScreen(
                document: _viewer.document,
                initialPage: _page,
                onPageChanged: (page) {
                  _page = page;
                  unawaited(_savePosition());
                },
              )),
    );
    if (mounted && _viewer.isReady) await _goTo(page ?? _page);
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
      case _OfficeAction.fit:
        if (_viewer.isReady) {
          await _viewer.goTo(_viewer.calcMatrixForFit(pageNumber: _page));
        }
      case _OfficeAction.export:
        await _exportPdf();
      case _OfficeAction.outline:
        await _outline();
      case _OfficeAction.bookmarks:
        await _showLinks(
            'Bookmarks',
            [
              for (final page in _bookmarks)
                (label: 'Page $page', page: page, depth: 0),
            ],
            'Use the bookmark button to save a page.');
      case _OfficeAction.presentation:
        await _present();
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
    if (preview != null) unawaited(discardOfficeOutput(preview));
    _deadline?.cancel();
    final ticket = _ticket;
    if (ticket != null) unawaited(cancelOfficeRequest(ticket));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isText) {
      return OfficeTextScreen(
          path: widget.path,
          name: widget.name,
          onPrintLayout: () => openPrintLayout(context));
    }
    if (_isGrid) {
      return OfficeSpreadsheetScreen(
        path: widget.path,
        name: widget.name,
        onPrintLayout: () => openPrintLayout(context),
      );
    }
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
                      if (_pageCount > 0 && _isWord)
                        IconButton(
                          tooltip: _bookmarks.contains(_page)
                              ? 'Remove bookmark'
                              : 'Bookmark page',
                          icon: Icon(_bookmarks.contains(_page)
                              ? ArcIcons.bookmarkSelected
                              : ArcIcons.bookmark),
                          onPressed: () {
                            final next = _bookmarks.toSet();
                            if (!next.remove(_page)) next.add(_page);
                            setState(() => _bookmarks = next.toList()..sort());
                            unawaited(_savePosition());
                          },
                        ),
                      PopupMenuButton<_OfficeAction>(
                        icon: const Icon(ArcIcons.more),
                        tooltip: 'Document actions',
                        onSelected: _perform,
                        itemBuilder: (context) => [
                          if (_pageCount > 0) ...[
                            if (_slides)
                              const PopupMenuItem(
                                  value: _OfficeAction.presentation,
                                  child: Text('Present full screen')),
                            if (_isWord) ...[
                              const PopupMenuItem(
                                  value: _OfficeAction.outline,
                                  child: Text('Headings')),
                              const PopupMenuItem(
                                  value: _OfficeAction.bookmarks,
                                  child: Text('Bookmarks')),
                            ],
                            const PopupMenuItem(
                                value: _OfficeAction.fit,
                                child: Text('Fit to screen')),
                            PopupMenuItem(
                                enabled: !_exporting,
                                value: _OfficeAction.export,
                                child: const Text('Save as PDF')),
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

  Future<void> openPrintLayout(BuildContext context) =>
      OfficeViewerScreen.open(context, widget.path, widget.name,
          printLayout: true);

  Widget _document(String preview, ThemeData theme) {
    return PdfViewer.file(
      preview,
      controller: _viewer,
      initialPageNumber: _initialPage,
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
                TextButton(onPressed: _cancel, child: const Text('Cancel')),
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
                    'cancelled' => 'Opening was cancelled.',
                    'timeout' => 'This document took too long to open.',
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
                        child: TextButton(
                          onPressed: searcher.matches.isEmpty
                              ? null
                              : () => _showSearchResults(searcher),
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

class _PresentationScreen extends StatefulWidget {
  const _PresentationScreen(
      {required this.document,
      required this.initialPage,
      required this.onPageChanged});

  final PdfDocument document;
  final int initialPage;
  final ValueChanged<int> onPageChanged;

  @override
  State<_PresentationScreen> createState() => _PresentationScreenState();
}

class _PresentationScreenState extends State<_PresentationScreen> {
  late final _controller = PageController(initialPage: widget.initialPage - 1);
  late int _page = widget.initialPage;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  @override
  void dispose() {
    _controller.dispose();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTap: () => setState(() => _showControls = !_showControls),
              child: PageView.builder(
                controller: _controller,
                itemCount: widget.document.pages.length,
                onPageChanged: (index) {
                  setState(() => _page = index + 1);
                  widget.onPageChanged(_page);
                },
                itemBuilder: (context, index) => Center(
                  child: PdfPageView(
                      document: widget.document, pageNumber: index + 1),
                ),
              ),
            ),
            if (_showControls)
              PositionedDirectional(
                top: 0,
                start: 8,
                child: SafeArea(
                    child: IconButton.filledTonal(
                  tooltip: 'Exit presentation',
                  icon: const Icon(ArcIcons.close),
                  onPressed: () => Navigator.pop(context, _page),
                )),
              ),
          ],
        ),
      );
}
