import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:share_plus/share_plus.dart';

import '../../shared/theme/arc_icons.dart';
import '../../shared/utils/glass_bottom_sheet.dart';
import 'office_history.dart';

enum _TextAction { wrap, numbers, smaller, larger, print, share }

class OfficeTextScreen extends StatefulWidget {
  const OfficeTextScreen(
      {super.key,
      required this.path,
      required this.name,
      required this.onPrintLayout});
  final String path;
  final String name;
  final VoidCallback onPrintLayout;

  @override
  State<OfficeTextScreen> createState() => _OfficeTextScreenState();
}

class _OfficeTextScreenState extends State<OfficeTextScreen> {
  final _controller = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  final _search = TextEditingController();
  List<String>? _lines;
  bool _failed = false;
  bool _wrap = true;
  bool _numbers = false;
  bool _searching = false;
  double _scale = 1;
  int _line = 0;
  int _longest = 0;
  Timer? _positionSave;

  @override
  void initState() {
    super.initState();
    _line = math.max(0, (OfficeHistoryEntry.read(widget.path)?.line ?? 1) - 1);
    _positions.itemPositions.addListener(_track);
    unawaited(_load());
  }

  Future<void> _load() async {
    final path = widget.path;
    try {
      final result = await compute(_readText, path);
      if (!mounted) return;
      setState(() {
        _lines = result.$1;
        _longest = result.$2;
        _line = _line.clamp(0, result.$1.length - 1);
      });
      unawaited(_save(opened: true));
    } on FileSystemException {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _track() {
    final visible = _positions.itemPositions.value
        .where((item) => item.itemTrailingEdge > 0);
    if (visible.isEmpty) return;
    final next = visible.map((item) => item.index).reduce(math.min);
    if (next == _line) return;
    _line = next;
    _positionSave?.cancel();
    _positionSave = Timer(const Duration(milliseconds: 250), _save);
  }

  Future<void> _save({bool opened = false}) => OfficeHistoryEntry.save(
        path: widget.path,
        name: widget.name,
        line: _line + 1,
        opened: opened,
      );

  Future<void> _find() async {
    final query = _search.text.trim().toLowerCase();
    final lines = _lines;
    if (query.isEmpty || lines == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final matches = await compute(_findLines, (lines, query));
    if (!mounted) return;
    final line = await showAppBottomSheet<int>(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Search results',
              style: Theme.of(context).textTheme.titleMedium),
          if (matches.length > 500)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                  'Showing the first 500 matches. Refine your search to see fewer results.'),
            ),
          if (matches.isEmpty)
            const Padding(
                padding: EdgeInsets.all(16), child: Text('No matches')),
          if (matches.isNotEmpty)
            Flexible(
                child: Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: math.min(matches.length, 500),
                      itemBuilder: (context, index) {
                        final line = matches[index];
                        return ListTile(
                          leading: Text('${line + 1}'),
                          title: Text(lines[line],
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () => Navigator.pop(context, line),
                        );
                      },
                    ))),
        ],
      ),
    );
    if (mounted && line != null && _controller.isAttached) {
      _controller.jumpTo(index: line);
    }
  }

  void _action(_TextAction action) {
    switch (action) {
      case _TextAction.wrap:
        setState(() => _wrap = !_wrap);
      case _TextAction.numbers:
        setState(() => _numbers = !_numbers);
      case _TextAction.smaller:
        setState(() => _scale = math.max(.8, _scale - .1));
      case _TextAction.larger:
        setState(() => _scale = math.min(2, _scale + .1));
      case _TextAction.print:
        widget.onPrintLayout();
      case _TextAction.share:
        unawaited(SharePlus.instance.share(
          ShareParams(files: [XFile(widget.path, name: widget.name)]),
        ));
    }
  }

  @override
  void dispose() {
    _positions.itemPositions.removeListener(_track);
    _positionSave?.cancel();
    if (_lines != null) unawaited(_save());
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _lines;
    final base = theme.textTheme.bodyMedium!;
    final style = base.copyWith(
        fontFamily: 'monospace', fontSize: (base.fontSize ?? 14) * _scale);
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _search,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(hintText: 'Find in document'),
                onSubmitted: (_) => unawaited(_find()),
              )
            : Text(widget.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (_searching) ...[
            IconButton(
                tooltip: 'Show search results',
                icon: const Icon(ArcIcons.search),
                onPressed: _find),
            IconButton(
                tooltip: 'Close search',
                icon: const Icon(ArcIcons.close),
                onPressed: () {
                  _search.clear();
                  setState(() => _searching = false);
                }),
          ] else ...[
            if (lines != null)
              IconButton(
                  tooltip: 'Find text',
                  icon: const Icon(ArcIcons.search),
                  onPressed: () => setState(() => _searching = true)),
            PopupMenuButton<_TextAction>(
              tooltip: 'Document actions',
              icon: const Icon(ArcIcons.more),
              onSelected: _action,
              itemBuilder: (context) => [
                CheckedPopupMenuItem(
                    value: _TextAction.wrap,
                    checked: _wrap,
                    child: const Text('Word wrap')),
                CheckedPopupMenuItem(
                    value: _TextAction.numbers,
                    checked: _numbers,
                    child: const Text('Line numbers')),
                const PopupMenuItem(
                    value: _TextAction.larger, child: Text('Larger text')),
                const PopupMenuItem(
                    value: _TextAction.smaller, child: Text('Smaller text')),
                const PopupMenuItem(
                    value: _TextAction.print, child: Text('Print layout')),
                const PopupMenuItem(
                    value: _TextAction.share, child: Text('Share original')),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(
        top: false,
        child: _failed
            ? const Center(
                child: Text('The text file is unavailable or exceeds 32 MB.'))
            : lines == null
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: (context, constraints) {
                    final list = ScrollablePositionedList.builder(
                      itemScrollController: _controller,
                      itemPositionsListener: _positions,
                      initialScrollIndex: _line,
                      padding: const EdgeInsets.all(16),
                      itemCount: lines.length,
                      itemBuilder: (_, index) => Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_numbers)
                            Padding(
                              padding:
                                  const EdgeInsetsDirectional.only(end: 12),
                              child: Text('${index + 1}',
                                  style: style.copyWith(
                                      color:
                                          theme.colorScheme.onSurfaceVariant)),
                            ),
                          Expanded(
                              child: Text(
                                  lines[index].isEmpty ? ' ' : lines[index],
                                  softWrap: _wrap,
                                  style: style)),
                        ],
                      ),
                    );
                    return SelectionArea(
                      child: _wrap
                          ? list
                          : SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(
                                width: math.max(
                                    constraints.maxWidth,
                                    MediaQuery.textScalerOf(context)
                                                .scale(style.fontSize!) *
                                            math.min(_longest, 50000) +
                                        96),
                                child: list,
                              ),
                            ),
                    );
                  }),
      ),
    );
  }
}

Future<(List<String>, int)> _readText(String path) async {
  final file = File(path);
  if (await file.length() > officeInputLimit) {
    throw const FileSystemException('File exceeds the viewing limit.');
  }
  final bytes = await file.readAsBytes();
  final String text;
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    final units = <int>[];
    final littleEndian = bytes[0] == 0xff;
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add(littleEndian
          ? bytes[i] | bytes[i + 1] << 8
          : bytes[i] << 8 | bytes[i + 1]);
    }
    text = String.fromCharCodes(units);
  } else {
    text = utf8.decode(bytes, allowMalformed: true);
  }
  final lines = const LineSplitter().convert(text);
  if (lines.isEmpty) lines.add('');
  return (
    lines,
    lines.fold<int>(0, (longest, line) => math.max(longest, line.length))
  );
}

List<int> _findLines((List<String>, String) search) {
  final (lines, query) = search;
  final results = <int>[];
  for (var index = 0; index < lines.length && results.length <= 500; index++) {
    if (lines[index].toLowerCase().contains(query)) results.add(index);
  }
  return results;
}
