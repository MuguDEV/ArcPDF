import 'dart:async';
import 'dart:collection';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:convert';
import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../../core/utils/logger.dart';

class PdfThumbnailCache {
  static const _decodeTimeout = Duration(seconds: 12);
  static final _memCache = <(String, bool, String), ui.Image>{};
  static const int _maxMemCacheBytes = 12 * 1024 * 1024;
  static int _cachedBytes = 0;
  static const _maxDiskBytes = 40 * 1024 * 1024;
  static const _diskLifetime = Duration(days: 30);
  static var _writesUntilTrim = 0;
  static Future<void>? _diskTrim;
  static String? _cacheDir;

  static final Queue<_ThumbnailTask> _taskQueue = Queue<_ThumbnailTask>();
  static final Map<(String, bool, String), _ThumbnailTask> _inFlight = {};
  static int _activeTasks = 0;
  static const int _maxConcurrentTasks = 4;

  static Future<String> get _dir async {
    if (_cacheDir != null) return _cacheDir!;
    final dir = await getApplicationSupportDirectory();
    final thumbDir = Directory('${dir.path}/thumbnails');
    await thumbDir.create(recursive: true);
    _cacheDir = thumbDir.path;
    return _cacheDir!;
  }

  static String _key(String path, String version) =>
      sha256.convert(utf8.encode('$path\u0000$version')).toString();

  static ui.Image? getCached(String pdfPath,
      {bool lowPowerMode = false, String cacheVersion = ''}) {
    final key = (pdfPath, lowPowerMode, cacheVersion);
    final image = _memCache.remove(key);
    if (image != null) _memCache[key] = image;
    return image?.clone();
  }

  static int _imageBytes(ui.Image image) => image.width * image.height * 4;

  static void _addToMemCache((String, bool, String) key, ui.Image image) {
    final previous = _memCache.remove(key);
    if (previous != null) {
      _cachedBytes -= _imageBytes(previous);
      previous.dispose();
    }
    _memCache[key] = image;
    _cachedBytes += _imageBytes(image);
    while (_cachedBytes > _maxMemCacheBytes) {
      final evicted = _memCache.remove(_memCache.keys.first)!;
      _cachedBytes -= _imageBytes(evicted);
      evicted.dispose();
    }
  }

  static Future<ui.Image?> getThumbnail(String pdfPath,
          {bool lowPowerMode = false, String cacheVersion = ''}) =>
      requestThumbnail(pdfPath,
              lowPowerMode: lowPowerMode, cacheVersion: cacheVersion)
          .image;

  static PdfThumbnailRequest requestThumbnail(String pdfPath,
      {required bool lowPowerMode, required String cacheVersion}) {
    final cached = getCached(pdfPath,
        lowPowerMode: lowPowerMode, cacheVersion: cacheVersion);
    if (cached != null) return PdfThumbnailRequest(Future.value(cached), () {});

    final key = (pdfPath, lowPowerMode, cacheVersion);
    final task = _inFlight.putIfAbsent(key, () {
      final task = _ThumbnailTask(key);
      _taskQueue.add(task);
      return task;
    });
    final result = Completer<ui.Image?>();
    task.requests.add(result);
    _processQueue();
    return PdfThumbnailRequest(result.future, () {
      if (!task.requests.remove(result)) return;
      result.complete(null);
      if (task.requests.isEmpty && _taskQueue.remove(task)) {
        _inFlight.remove(key);
      }
    });
  }

  static void _processQueue() {
    while (_activeTasks < _maxConcurrentTasks && _taskQueue.isNotEmpty) {
      _activeTasks++;
      unawaited(_runTask(_taskQueue.removeFirst()));
    }
  }

  static Future<void> _runTask(_ThumbnailTask task) async {
    final (path, _, _) = task.key;
    ui.Image? image;
    try {
      image = await _generateThumbnail(task);
    } catch (e, stackTrace) {
      final name = path.split(RegExp(r'[/\\]')).last;
      AppLogger.error('Failed to generate thumbnail for $name', e, stackTrace);
    } finally {
      _inFlight.remove(task.key);
      _activeTasks--;
      for (final request in task.requests) {
        request.complete(image?.clone());
      }
      task.requests.clear();
      if (image != null) _addToMemCache(task.key, image);
      _processQueue();
    }
  }

  static Future<ui.Image?> _generateThumbnail(_ThumbnailTask task) async {
    final (pdfPath, lowPowerMode, cacheVersion) = task.key;
    // Missing sources must not resurrect an orphaned disk thumbnail.
    if (!await File(pdfPath).exists()) return null;

    // 180px covers a 52dp tile at 3x without rendering a full-size preview.
    final targetWidth = lowPowerMode ? 150 : 180;
    File? file;
    try {
      file = File('${await _dir}/${_key(pdfPath, cacheVersion)}.png');
      if (await file.exists()) {
        final buffer =
            await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes());
        final codec = await ui.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: (width, height) {
            final scale =
                math.min(1.0, math.min(targetWidth / width, 320 / height));
            return ui.TargetImageSize(
              width: math.max(1, (width * scale).round()),
              height: math.max(1, (height * scale).round()),
            );
          },
        );
        try {
          final image = (await codec.getNextFrame()).image;
          return image;
        } finally {
          codec.dispose();
        }
      }
    } catch (_) {
      // Disk caching is optional: unreadable/corrupt entries can be regenerated.
    }

    final trace =
        kDebugMode ? (TimelineTask()..start('PdfThumbnailCache.decode')) : null;
    PdfDocument? doc;
    PdfImage? pdfImage;
    try {
      if (task.requests.isEmpty) return null;
      final open = PdfDocument.openFile(pdfPath);
      doc = await open.timeout(_decodeTimeout, onTimeout: () {
        unawaited(open
            .then((lateDoc) => lateDoc.dispose())
            .catchError((Object _) {}));
        throw TimeoutException('Thumbnail document open timed out');
      });
      if (doc.pages.isEmpty || task.requests.isEmpty) return null;

      final page = doc.pages.first;
      final scale = [
        targetWidth / page.width,
        320 / page.height,
        2.0,
      ].reduce((a, b) => a < b ? a : b);
      if (!scale.isFinite || scale <= 0) return null;
      final cancel = page.createCancellationToken();
      final deadline = Timer(_decodeTimeout, cancel.cancel);
      try {
        pdfImage = await page.render(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          cancellationToken: cancel,
          priority: PdfPageRenderPriority.low,
        );
      } finally {
        // Wait for PDFium to unwind before closing the document.
        deadline.cancel();
      }
      if (pdfImage == null) return null;

      final image = await pdfImage.createImage();
      if (file != null) {
        final diskImage = image.clone();
        unawaited(_writeThumbnail(file, diskImage));
      }
      return image;
    } finally {
      try {
        pdfImage?.dispose();
      } finally {
        try {
          await doc?.dispose();
        } finally {
          trace?.finish();
        }
      }
    }
  }

  static Future<void> _trimDisk(Directory directory) async {
    try {
      final cutoff = DateTime.now().subtract(_diskLifetime);
      final entries = <({File file, FileStat stat})>[];
      var bytes = 0;
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is! File || !entry.path.endsWith('.png')) continue;
        final stat = await entry.stat();
        entries.add((file: entry, stat: stat));
        bytes += stat.size;
      }
      entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final entry in entries) {
        if (bytes <= _maxDiskBytes && !entry.stat.modified.isBefore(cutoff)) {
          break;
        }
        try {
          await entry.file.delete();
          bytes -= entry.stat.size;
        } on FileSystemException {
          // Another cache operation may already have removed this entry.
        }
      }
    } on FileSystemException {
      // Caching is optional.
    }
  }

  static Future<void> _writeThumbnail(File file, ui.Image image) async {
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final staging = await file.parent.createTemp('.write_');
      try {
        final temporary = await File('${staging.path}/image').writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        await temporary.rename(file.path);
      } finally {
        await staging.delete(recursive: true);
      }
      if (--_writesUntilTrim <= 0 && _diskTrim == null) {
        _writesUntilTrim = 16;
        _diskTrim = _trimDisk(file.parent).whenComplete(() => _diskTrim = null);
        unawaited(_diskTrim);
      }
    } catch (_) {
      // Encoding and disk writes are best-effort, including their async errors.
    } finally {
      image.dispose();
    }
  }
}

class PdfThumbnailRequest {
  PdfThumbnailRequest(this.image, this.cancel);

  final Future<ui.Image?> image;
  final VoidCallback cancel;
}

class _ThumbnailTask {
  _ThumbnailTask(this.key);

  final (String, bool, String) key;
  final requests = <Completer<ui.Image?>>{};
}
