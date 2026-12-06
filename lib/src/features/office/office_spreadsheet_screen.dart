import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../../shared/theme/arc_icons.dart';
import '../../shared/widgets/dynamic_island_notification.dart';
import 'office_csv.dart';
import 'office_history.dart';
import 'office_platform.dart';

typedef _Cell = ({int row, int column});

class OfficeSpreadsheetScreen extends StatefulWidget {
  const OfficeSpreadsheetScreen(
      {super.key,
      required this.path,
      required this.name,
      required this.onPrintLayout});

  final String path;
  final String name;
  final VoidCallback onPrintLayout;

  @override
  State<OfficeSpreadsheetScreen> createState() =>
      _OfficeSpreadsheetScreenState();
}

class _OfficeSpreadsheetScreenState extends State<OfficeSpreadsheetScreen> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  final _passwordInput = TextEditingController();
  List<String> _names = const [];
  List<List<String>> _rows = const [];
  int _columns = 0;
  int _sheet = 0;
  bool _busy = true;
  String? _error;
  String? _ticket;
  String? _password;
  Timer? _deadline;
  _Cell? _selectionStart;
  _Cell? _selectionEnd;
  bool _extending = false;

  static const _cellWidth = 144.0;

  double _rowHeight(BuildContext context) =>
      math.max(48, MediaQuery.textScalerOf(context).scale(16) + 16);

  @override
  void initState() {
    super.initState();
    _sheet = math.max(0, OfficeHistoryEntry.read(widget.path)?.sheet ?? 0);
    unawaited(_load(_sheet));
  }

  Future<void> _load(int sheet) async {
    final previous = _ticket;
    if (previous != null) unawaited(cancelOfficeRequest(previous));
    final ticket = newOfficeTicket();
    _ticket = ticket;
    _deadline?.cancel();
    _deadline = Timer(const Duration(seconds: 90), () => _cancel('timeout'));
    setState(() {
      _busy = true;
      _error = null;
      _sheet = sheet;
    });
    String? path;
    try {
      final data =
          await officeChannel.invokeMapMethod<String, Object?>('sheet', {
        'path': widget.path,
        'index': sheet,
        'password': _password,
        'ticket': ticket,
      });
      final dataPath = data?['path'];
      if (dataPath is! String) throw const FormatException('conversion');
      path = dataPath;
      final result = await compute(_readSheet, dataPath);
      if (!mounted || _ticket != ticket) return;
      setState(() {
        _rows = result.$1;
        _columns = result.$2;
        _names = (data?['names'] as List?)?.whereType<String>().toList() ?? [];
        _selectionStart = _selectionEnd = null;
        _extending = false;
      });
      unawaited(OfficeHistoryEntry.save(
          path: widget.path, name: widget.name, sheet: sheet, opened: true));
    } on PlatformException catch (failure) {
      if (mounted && _ticket == ticket) {
        if (failure.code == 'wrong_password') _password = null;
        _error = failure.code;
      }
    } on FormatException catch (failure) {
      if (mounted && _ticket == ticket) _error = failure.message;
    } on FileSystemException {
      if (mounted && _ticket == ticket) _error = 'conversion';
    } on MissingPluginException {
      if (mounted && _ticket == ticket) _error = 'engine';
    } finally {
      if (path != null) unawaited(discardOfficeOutput(path));
      if (mounted && _ticket == ticket) {
        _ticket = null;
        _deadline?.cancel();
        setState(() => _busy = false);
      }
    }
  }

  void _cancel([String code = 'cancelled']) {
    final ticket = _ticket;
    if (ticket == null) return;
    _ticket = null;
    _deadline?.cancel();
    unawaited(cancelOfficeRequest(ticket));
    setState(() {
      _error = code;
      _busy = false;
    });
  }

  void _unlock() {
    if (_passwordInput.text.isEmpty) return;
    _password = _passwordInput.text;
    _passwordInput.clear();
    unawaited(_load(_sheet));
  }

  String _value(int row, int column) =>
      column <= _rows[row - 1].length ? _rows[row - 1][column - 1] : '';

  void _select(_Cell cell) {
    setState(() {
      if (!_extending || _selectionStart == null) _selectionStart = cell;
      _selectionEnd = cell;
      _extending = false;
    });
  }

  ({int top, int bottom, int left, int right})? get _range {
    final start = _selectionStart;
    final end = _selectionEnd;
    if (start == null || end == null) return null;
    return (
      top: math.min(start.row, end.row),
      bottom: math.max(start.row, end.row),
      left: math.min(start.column, end.column),
      right: math.max(start.column, end.column),
    );
  }

  Future<void> _copy() async {
    final range = _range;
    if (range == null) return;
    String field(String value) => value.contains(RegExp(r'[\t\n\r"]'))
        ? '"${value.replaceAll('"', '""')}"'
        : value;
    final text = [
      for (var row = range.top; row <= range.bottom; row++)
        [
          for (var col = range.left; col <= range.right; col++)
            field(_value(row, col))
        ].join('\t'),
    ].join('\n');
    if (text.length > 240000) {
      if (mounted) {
        DynamicIslandNotification.show(
            context, 'Select a smaller range to copy.');
      }
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      DynamicIslandNotification.show(context, 'Copied selected cells.');
    }
  }

  Future<void> _goToCell() async {
    var value = '';
    final cell = await showDialog<_Cell>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Go to cell'),
        content: TextField(
          autofocus: true,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          decoration:
              const InputDecoration(labelText: 'Cell address', hintText: 'D42'),
          onChanged: (text) => value = text,
          onSubmitted: (text) => Navigator.pop(context, parseOfficeCell(text)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, parseOfficeCell(value)),
              child: const Text('Go')),
        ],
      ),
    );
    if (!mounted) return;
    if (cell == null || cell.row > _rows.length || cell.column > _columns) {
      if (cell != null || value.isNotEmpty) {
        DynamicIslandNotification.show(
            context, 'Enter a cell within the sheet.');
      }
      return;
    }
    _select(cell);
    _horizontal.jumpTo(((cell.column - 1) * _cellWidth)
        .clamp(0, _horizontal.position.maxScrollExtent));
    _vertical.jumpTo(((cell.row - 1) * _rowHeight(context))
        .clamp(0, _vertical.position.maxScrollExtent));
  }

  @override
  void dispose() {
    _deadline?.cancel();
    if (_ticket case final ticket?) unawaited(cancelOfficeRequest(ticket));
    _horizontal.dispose();
    _vertical.dispose();
    _passwordInput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (!_busy && _error == null && _columns > 0)
            IconButton(
                tooltip: 'Go to cell',
                icon: const Icon(ArcIcons.search),
                onPressed: _goToCell),
          PopupMenuButton<String>(
            tooltip: 'Document actions',
            icon: const Icon(ArcIcons.more),
            onSelected: (action) {
              if (action == 'print') widget.onPrintLayout();
              if (action == 'share') {
                unawaited(SharePlus.instance.share(ShareParams(
                    files: [XFile(widget.path, name: widget.name)])));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'print', child: Text('Print layout')),
              PopupMenuItem(value: 'share', child: Text('Share original')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (!_busy && _error == null && _range != null)
              Material(
                  color: scheme.surfaceContainer,
                  child: Row(
                    children: [
                      Expanded(
                          child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 12),
                        child: Text(_extending
                            ? 'Tap the last cell'
                            : '${officeColumnName(_selectionStart!.column)}${_selectionStart!.row}'),
                      )),
                      IconButton(
                          tooltip: 'Extend selection',
                          icon: const Icon(ArcIcons.selectAll),
                          onPressed: () => setState(() => _extending = true)),
                      IconButton(
                          tooltip: 'Copy selected cells',
                          icon: const Icon(ArcIcons.copy),
                          onPressed: _copy),
                    ],
                  )),
            Expanded(
                child: _busy || _error != null ? _status() : _table(context)),
            if (_names.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    for (var index = 0; index < _names.length; index++)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: ChoiceChip(
                          label: Text(_names[index].isEmpty
                              ? 'Sheet ${index + 1}'
                              : _names[index]),
                          selected: _sheet == index,
                          onSelected: _busy
                              ? null
                              : (selected) {
                                  if (selected) unawaited(_load(index));
                                },
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _table(BuildContext context) {
    if (_rows.isEmpty) return const Center(child: Text('This sheet is empty.'));
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final range = _range;
    return TableView.builder(
      key: ValueKey(_sheet),
      pinnedRowCount: 1,
      pinnedColumnCount: 1,
      horizontalDetails: ScrollableDetails.horizontal(controller: _horizontal),
      verticalDetails: ScrollableDetails.vertical(controller: _vertical),
      diagonalDragBehavior: DiagonalDragBehavior.free,
      rowCount: _rows.length + 1,
      columnCount: _columns + 1,
      rowBuilder: (_) =>
          TableSpan(extent: FixedTableSpanExtent(_rowHeight(context))),
      columnBuilder: (index) =>
          TableSpan(extent: FixedTableSpanExtent(index == 0 ? 64 : _cellWidth)),
      cellBuilder: (context, vicinity) {
        final row = vicinity.row;
        final column = vicinity.column;
        final title = row == 0
            ? officeColumnName(column)
            : column == 0
                ? '$row'
                : _value(row, column);
        final heading = row == 0 || column == 0;
        final selected = !heading &&
            range != null &&
            row >= range.top &&
            row <= range.bottom &&
            column >= range.left &&
            column <= range.right;
        return TableViewCell(
          child: Semantics(
            selected: selected,
            label: heading ? null : '${officeColumnName(column)}$row',
            child: Material(
              color: heading
                  ? scheme.surfaceContainerHigh
                  : selected
                      ? scheme.primaryContainer
                      : scheme.surface,
              child: InkWell(
                onTap:
                    heading ? null : () => _select((row: row, column: column)),
                child: Container(
                  alignment: heading
                      ? Alignment.center
                      : AlignmentDirectional.centerStart,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                      border: BorderDirectional(
                    end: BorderSide(color: scheme.outlineVariant),
                    bottom: BorderSide(color: scheme.outlineVariant),
                  )),
                  child:
                      Text(title, overflow: TextOverflow.ellipsis, maxLines: 1),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _status() {
    final locked = _error == 'password' || _error == 'wrong_password';
    return Center(
        child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy) ...[
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                const Text('Preparing sheet…'),
                TextButton(onPressed: _cancel, child: const Text('Cancel')),
              ] else if (locked) ...[
                const Text('Unlock workbook'),
                TextField(
                  controller: _passwordInput,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                      labelText: 'Document password',
                      errorText: _error == 'wrong_password'
                          ? 'Incorrect password'
                          : null),
                  onSubmitted: (_) => _unlock(),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: _unlock, child: const Text('Unlock')),
              ] else ...[
                Text(
                    switch (_error) {
                      'sheet_size' =>
                        'This sheet is too large for the cell grid.',
                      'size' => 'This file exceeds the 32 MB viewing limit.',
                      'cancelled' => 'Opening was cancelled.',
                      'timeout' => 'This sheet took too long to open.',
                      _ => 'The sheet could not be opened.',
                    },
                    textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: () => _load(_sheet),
                    child: const Text('Try again')),
                TextButton(
                    onPressed: widget.onPrintLayout,
                    child: const Text('Open print layout')),
              ],
            ],
          )),
    ));
  }
}

Future<(List<List<String>>, int)> _readSheet(String path) async {
  final rows = parseOfficeCsv(await File(path).readAsString());
  final columns = rows.fold<int>(0, (cols, row) => math.max(cols, row.length));
  return (rows, columns);
}
