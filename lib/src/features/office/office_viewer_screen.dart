import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../shared/theme/arc_icons.dart';
import '../../shared/utils/glass_bottom_sheet.dart';
import '../../shared/widgets/dynamic_island_notification.dart';

enum _OfficeAction { open, share, zoomIn, zoomOut }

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
  final _search = TextEditingController();
  final _password = TextEditingController();
  MethodChannel? _channel;
  Timer? _loadTimeout;
  Timer? _findDelay;
  List<String> _sections = const [];
  int _section = 0;
  int _preview = 0;
  bool _busy = true;
  bool _ready = false;
  bool _searching = false;
  bool _needsPassword = false;
  bool _incorrectPassword = false;
  bool _partial = false;
  int? _matches;
  int _match = 0;
  String? _error;

  String get _sectionType {
    final ext = widget.name.split('.').last.toLowerCase();
    if (ext == 'xls' || ext == 'xlsx') return 'sheet';
    if (ext == 'ppt' || ext == 'pptx') return 'slide';
    return 'page';
  }

  String _sectionLabel(int index) {
    final name = _sections[index].trim();
    final kind = _sectionType;
    return name.isEmpty
        ? '${kind[0].toUpperCase()}${kind.substring(1)} ${index + 1}'
        : name;
  }

  void _attach(int viewId) {
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('com.arcpdf.app/office_document/$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted || channel != _channel) return;
      if (call.method == 'matches') {
        if (!_searching || _busy || _search.text.trim().isEmpty) return;
        final args = call.arguments as Map;
        setState(() {
          _matches = args['count'] as int;
          _match = args['index'] as int;
        });
        return;
      }
      if (call.method != 'document' || call.arguments is! String) return;
      final event =
          jsonDecode(call.arguments as String) as Map<String, dynamic>;
      switch (event['type']) {
        case 'views':
          setState(() => _sections = List<String>.from(event['names'] as List));
        case 'rendered':
          _loadTimeout?.cancel();
          setState(() {
            _section = event['position'] as int;
            _partial = event['partial'] == true;
            _ready = true;
            _busy = false;
            _needsPassword = false;
          });
          if (_searching) _find(_search.text);
        case 'password':
          _loadTimeout?.cancel();
          setState(() {
            _needsPassword = true;
            _incorrectPassword = event['incorrect'] == true;
            _busy = false;
          });
        case 'error':
          _fail(event['message'] as String);
      }
    });
    _startTimeout();
    unawaited(_send('start'));
  }

  Future<void> _send(String method, [Object? argument]) async {
    final channel = _channel;
    try {
      await channel?.invokeMethod<void>(method, argument);
    } on PlatformException {
      if (mounted && channel == _channel) {
        _fail('The document viewer could not respond. Try again.');
      }
    }
  }

  void _startTimeout() {
    _loadTimeout?.cancel();
    _loadTimeout = Timer(const Duration(seconds: 35), () {
      if (mounted) _fail('The document took too long to open.');
    });
  }

  void _fail(String message) {
    _loadTimeout?.cancel();
    setState(() {
      _error = message;
      _busy = _ready = _needsPassword = false;
      _searching = false;
    });
  }

  void _retry() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _password.clear();
    _search.clear();
    setState(() {
      _preview++;
      _error = null;
      _busy = true;
      _partial = false;
      _sections = const [];
      _section = 0;
      _matches = null;
    });
  }

  void _openSection(int index) {
    if (_busy || index == _section || index < 0 || index >= _sections.length) {
      return;
    }
    setState(() {
      _busy = true;
      _matches = null;
    });
    _startTimeout();
    unawaited(_send('render', index));
  }

  Future<void> _chooseSection() async {
    final selected = await showAppBottomSheet<int>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Go to $_sectionType',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Flexible(
            child: Material(
              type: MaterialType.transparency,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _sections.length,
                itemBuilder: (context, index) => ListTile(
                  selected: index == _section,
                  leading: Text('${index + 1}'),
                  title: Text(_sectionLabel(index)),
                  trailing:
                      index == _section ? const Icon(ArcIcons.selected) : null,
                  onTap: () => Navigator.pop(context, index),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (mounted && selected != null) _openSection(selected);
  }

  void _find(String query) {
    _findDelay?.cancel();
    setState(() => _matches = null);
    _findDelay = Timer(const Duration(milliseconds: 200), () {
      if (mounted && _searching && !_busy) {
        unawaited(_send('find', query.trim()));
      }
    });
  }

  void _closeSearch() {
    _findDelay?.cancel();
    _search.clear();
    setState(() {
      _searching = false;
      _matches = null;
    });
    unawaited(_send('find', ''));
  }

  void _unlock() {
    if (_password.text.isEmpty) return;
    final password = _password.text;
    _password.clear();
    setState(() {
      _busy = true;
      _needsPassword = false;
    });
    _startTimeout();
    unawaited(_send('unlock', password));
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
        await _send('zoom', true);
      case _OfficeAction.zoomOut:
        await _send('zoom', false);
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _findDelay?.cancel();
    _loadTimeout?.cancel();
    _search.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final titleSize = theme.textTheme.titleLarge?.fontSize ?? 22;
    final toolbarHeight = math.max(
      kToolbarHeight,
      MediaQuery.textScalerOf(context).scale(titleSize) + 20,
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: toolbarHeight,
        title: _searching
            ? TextField(
                controller: _search,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _find,
                decoration: InputDecoration(
                  hintText: _sections.length > 1
                      ? 'Find in $_sectionType'
                      : 'Find in document',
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
                if (_ready)
                  IconButton(
                    icon: const Icon(ArcIcons.search),
                    tooltip: 'Find text',
                    onPressed:
                        _busy ? null : () => setState(() => _searching = true),
                  ),
                PopupMenuButton<_OfficeAction>(
                  icon: const Icon(ArcIcons.more),
                  tooltip: 'Document actions',
                  onSelected: _perform,
                  itemBuilder: (context) => [
                    if (_ready) ...[
                      const PopupMenuItem(
                        value: _OfficeAction.zoomIn,
                        child: Text('Zoom in'),
                      ),
                      const PopupMenuItem(
                        value: _OfficeAction.zoomOut,
                        child: Text('Zoom out'),
                      ),
                      const PopupMenuItem(
                        value: _OfficeAction.share,
                        child: Text('Share original'),
                      ),
                    ],
                    const PopupMenuItem(
                      value: _OfficeAction.open,
                      child: Text('Open another document'),
                    ),
                  ],
                ),
              ],
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            IgnorePointer(
              ignoring: !_ready || _busy,
              child: ExcludeSemantics(
                excluding: !_ready,
                child: AndroidView(
                  key: ValueKey(_preview),
                  viewType: 'com.arcpdf.app/office_document',
                  creationParams: {'path': widget.path, 'dark': dark},
                  creationParamsCodec: const StandardMessageCodec(),
                  onPlatformViewCreated: _attach,
                ),
              ),
            ),
            if (!_ready) Positioned.fill(child: _initialState(theme)),
          ],
        ),
      ),
      bottomNavigationBar: _ready ? _readerControls(theme) : null,
    );
  }

  Widget _initialState(ThemeData theme) {
    final error = _error;
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  const Text('Opening document…'),
                ] else if (_needsPassword) ...[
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
                      errorText:
                          _incorrectPassword ? 'Incorrect password' : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _unlock, child: const Text('Unlock')),
                ] else if (error != null) ...[
                  const Icon(ArcIcons.error),
                  const SizedBox(height: 12),
                  Text(error, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(
                      onPressed: _retry, child: const Text('Try again')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _readerControls(ThemeData theme) {
    if (!_busy && !_partial && !_searching && _sections.length < 2) return null;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_partial)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('This sheet is too large to display in full.'),
              ),
            if (_searching)
              _navigationRow(
                previousLabel: 'Previous match',
                nextLabel: 'Next match',
                onPrevious: (_matches ?? 0) > 0
                    ? () => unawaited(_send('findNext', false))
                    : null,
                onNext: (_matches ?? 0) > 0
                    ? () => unawaited(_send('findNext', true))
                    : null,
                center: Semantics(
                  liveRegion: true,
                  child: Text(
                    switch (_matches) {
                      null => _search.text.trim().isEmpty
                          ? 'Enter text to find'
                          : 'Finding matches…',
                      0 => 'No matches',
                      final count => '${_match + 1} of $count matches',
                    },
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            if (_sections.length > 1)
              _navigationRow(
                previousLabel: 'Previous $_sectionType',
                nextLabel: 'Next $_sectionType',
                onPrevious: !_busy && _section > 0
                    ? () => _openSection(_section - 1)
                    : null,
                onNext: !_busy && _section < _sections.length - 1
                    ? () => _openSection(_section + 1)
                    : null,
                center: TextButton(
                  onPressed: _busy ? null : _chooseSection,
                  child: Text(
                    '${_sectionLabel(_section)} · ${_section + 1}/${_sections.length}',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _navigationRow({
    required String previousLabel,
    required String nextLabel,
    required VoidCallback? onPrevious,
    required VoidCallback? onNext,
    required Widget center,
  }) {
    return Row(
      children: [
        IconButton(
          icon: const Icon(ArcIcons.previous),
          tooltip: previousLabel,
          onPressed: onPrevious,
        ),
        Expanded(child: center),
        IconButton(
          icon: const Icon(ArcIcons.next),
          tooltip: nextLabel,
          onPressed: onNext,
        ),
      ],
    );
  }
}
