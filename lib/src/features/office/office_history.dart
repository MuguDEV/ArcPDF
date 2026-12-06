import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/local_boxes.dart';

const officeFormats = ['doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt'];
const officeInputLimit = 32 * 1024 * 1024;
const _keyPrefix = 'officeReading:';

class OfficeHistoryEntry {
  const OfficeHistoryEntry({
    required this.path,
    required this.name,
    required this.openedAt,
    this.page = 1,
    this.sheet = 0,
    this.line = 1,
    this.bookmarks = const [],
  });

  final String path;
  final String name;
  final DateTime openedAt;
  final int page;
  final int sheet;
  final int line;
  final List<int> bookmarks;

  String get format => p.extension(name).replaceFirst('.', '').toLowerCase();

  static OfficeHistoryEntry? read(String path) {
    if (!Hive.isBoxOpen(LocalBoxes.sessions)) return null;
    return _decode(
        path, Hive.box<dynamic>(LocalBoxes.sessions).get('$_keyPrefix$path'));
  }

  static OfficeHistoryEntry? _decode(String path, Object? value) {
    if (value is! Map ||
        value['name'] is! String ||
        value['openedAt'] is! int) {
      return null;
    }
    return OfficeHistoryEntry(
      path: path,
      name: value['name'] as String,
      openedAt: DateTime.fromMillisecondsSinceEpoch(value['openedAt'] as int),
      page: value['page'] is int ? value['page'] as int : 1,
      sheet: value['sheet'] is int ? value['sheet'] as int : 0,
      line: value['line'] is int ? value['line'] as int : 1,
      bookmarks:
          (value['bookmarks'] as List?)?.whereType<int>().toList() ?? const [],
    );
  }

  static Future<void> save({
    required String path,
    required String name,
    int? page,
    int? sheet,
    int? line,
    List<int>? bookmarks,
    bool opened = false,
  }) async {
    if (!Hive.isBoxOpen(LocalBoxes.sessions)) return;
    final box = Hive.box<dynamic>(LocalBoxes.sessions);
    final previous = read(path);
    await box.put('$_keyPrefix$path', {
      'name': name,
      'openedAt': opened || previous == null
          ? DateTime.now().millisecondsSinceEpoch
          : previous.openedAt.millisecondsSinceEpoch,
      'page': page ?? previous?.page ?? 1,
      'sheet': sheet ?? previous?.sheet ?? 0,
      'line': line ?? previous?.line ?? 1,
      'bookmarks': bookmarks ?? previous?.bookmarks ?? const <int>[],
    });
  }
}

final officeHistoryProvider =
    StreamProvider<List<OfficeHistoryEntry>>((ref) async* {
  if (!Hive.isBoxOpen(LocalBoxes.sessions)) {
    yield const [];
    return;
  }
  final box = Hive.box<dynamic>(LocalBoxes.sessions);
  List<OfficeHistoryEntry> snapshot() => box.keys
      .whereType<String>()
      .where((key) => key.startsWith(_keyPrefix))
      .map((key) => OfficeHistoryEntry._decode(
          key.substring(_keyPrefix.length), box.get(key)))
      .whereType<OfficeHistoryEntry>()
      .toList();
  yield snapshot();
  await for (final change in box.watch()) {
    if (change.key is String && (change.key as String).startsWith(_keyPrefix)) {
      yield snapshot();
    }
  }
});

/// Android's file picker supplies a cache file. Keep a stable, private copy so
/// reopening survives cache eviction and a new selection of the same document.
Future<String> preservePickedOfficeFile(String path, String name) async {
  final source = File(path);
  if (await source.length() > officeInputLimit) {
    throw const FileSystemException(
        'This file exceeds the 32 MB viewing limit.');
  }
  final root = await getApplicationSupportDirectory();
  final staging = await Directory(p.join(root.path, 'office-imports'))
      .create(recursive: true);
  final temporary = await staging.createTemp('copy-');
  try {
    final imported = File(p.join(temporary.path, p.basename(name)));
    final sink = imported.openWrite();
    try {
      var size = 0;
      await sink.addStream(source.openRead().map((data) {
        size += data.length;
        if (size > officeInputLimit) {
          throw const FileSystemException(
              'This file exceeds the 32 MB viewing limit.');
        }
        return data;
      }));
    } finally {
      await sink.close();
    }
    final hash = await sha256.bind(imported.openRead()).first;
    final directory = await Directory(p.join(staging.path, hash.toString()))
        .create(recursive: true);
    final destination = p.join(directory.path, p.basename(name));
    if (!await File(destination).exists()) await imported.rename(destination);
    return destination;
  } finally {
    await temporary.delete(recursive: true);
  }
}
