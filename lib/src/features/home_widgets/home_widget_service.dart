import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../pdf/application/pdf_library_controller.dart';
import '../pdf/data/reading_progress_repository.dart';
import '../pdf/domain/pdf_file_item.dart';
import '../pdf/home/widgets/pdf_thumbnail_cache.dart';

final homeWidgetServiceProvider = Provider<HomeWidgetService>((ref) {
  final service = HomeWidgetService(ref);
  if (!Platform.isAndroid) return service;
  final initial = ref.read(pdfLibraryControllerProvider);
  service.updateLibrary(initial.items);
  service.updateRecents(initial.recents);
  ref.listen(pdfLibraryControllerProvider, (previous, next) {
    final libraryChanged = !identical(previous?.items, next.items);
    if (libraryChanged) service.updateLibrary(next.items);
    if (!identical(previous?.recents, next.recents)) {
      service.updateRecents(next.recents);
    } else if (libraryChanged) {
      service.refresh();
    }
  });
  final pages = Hive.box<int>('reading_progress_pages').watch().listen((event) {
    if (event.key == service.latestPath) service.refresh();
  });
  ref.onDispose(() {
    service.dispose();
    unawaited(pages.cancel());
  });
  return service;
});

final hideWidgetDetailsProvider = FutureProvider<bool>((ref) {
  return ref.read(homeWidgetServiceProvider).isHidden();
});

class HomeWidgetService {
  HomeWidgetService(this._ref);

  static const channel = MethodChannel('com.arcpdf.app/home_widgets');
  static const _libraryChannel = MethodChannel('com.arcpdf.app/widget_library');

  final Ref _ref;
  Map<String, DateTime> _recents = const {};
  String? latestPath;
  int _revision = 0;
  bool _disposed = false;
  final _generatingThumbnails = <(String, String)>{};

  Future<T?> _invoke<T>(
    MethodChannel target,
    String method, [
    Object? arguments,
  ]) async {
    if (!Platform.isAndroid) return null;
    try {
      return await target.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<String?> takeOpenPath() => _invoke<String>(channel, 'takeOpenPath');

  Future<bool> isHidden() async =>
      await _invoke<bool>(channel, 'isHidden') ?? false;

  Future<void> setHidden(bool value) async {
    await _invoke<void>(channel, 'setHidden', value);
    if (!value) refresh();
  }

  Future<void> removeDocument(String path) async {
    if (latestPath == path) _revision++;
    await _invoke<void>(channel, 'removeDocument', path);
    if (latestPath == path) refresh();
  }

  Future<void> recordOpened(PdfFileItem item) async {
    if (item.path == latestPath) return;
    if (_isVaultPreview(item.path)) return;
    final openedAt = _recents[item.path];
    if (openedAt != null &&
        !_recents.values.any((other) => other.isAfter(openedAt))) {
      return;
    }
    try {
      await _ref.read(pdfLibraryControllerProvider.notifier).markRecent(item);
    } catch (_) {
      // Launcher integration is optional to the reader.
    }
  }

  void updateLibrary(List<PdfFileItem> items) {
    final paths = items
        .where((item) => !item.isCorrupted)
        .map((item) => item.path)
        .toList(growable: false);
    unawaited(_invoke<void>(_libraryChannel, 'writeLibrary', paths));
  }

  void updateRecents(Map<String, DateTime> recents) {
    _recents = recents;
    refresh();
  }

  void refresh() {
    if (Platform.isAndroid && !_disposed) unawaited(_refresh(++_revision));
  }

  Future<void> _refresh(int revision) async {
    final recents = _recents.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    String? candidate;
    for (final entry in recents) {
      final path = entry.key;
      // Vault copies live in app-private storage and are validated again by
      // Android before a document becomes readable or visible in a widget.
      if (_isVaultPreview(path)) continue;
      if (await File(path).exists()) {
        candidate = path;
        break;
      }
      if (_disposed || revision != _revision) return;
    }
    if (_disposed || revision != _revision) return;
    latestPath = candidate;
    final page = candidate == null
        ? 1
        : _ref
            .read(readingProgressRepositoryProvider)
            .getLastReadPage(candidate);
    final version = await _invoke<String>(channel, 'updateLatest', {
      'path': candidate,
      'page': page,
    });
    if (!_disposed && candidate != null && version != null) {
      unawaited(_updateThumbnail(candidate, version));
    }
  }

  Future<void> _updateThumbnail(String path, String version) async {
    if (!_generatingThumbnails.add((path, version))) return;
    ui.Image? image;
    try {
      image = await PdfThumbnailCache.getThumbnail(
        path,
        lowPowerMode: true,
        cacheVersion: version,
      );
      if (_disposed ||
          latestPath != path ||
          image == null ||
          image.width > 512 ||
          image.height > 512) {
        return;
      }
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!_disposed && latestPath == path && bytes != null) {
        await _invoke<void>(channel, 'updateThumbnail', {
          'path': path,
          'version': version,
          'bytes': bytes.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
        });
      }
    } catch (_) {
      // The title and saved page remain usable without a preview.
    } finally {
      image?.dispose();
      _generatingThumbnails.remove((path, version));
    }
  }

  bool _isVaultPreview(String path) => path
      .split(Platform.pathSeparator)
      .any((segment) => segment.startsWith('arcpdf_vault_'));

  void dispose() => _disposed = true;
}
