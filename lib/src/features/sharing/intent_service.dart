import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../pdf/application/pdf_library_controller.dart';
import '../pdf/domain/pdf_file_item.dart';
import '../pdf/viewer/pdf_viewer_screen.dart';
import '../pdf/viewer/multi_tab_viewer_screen.dart';
import '../pdf/application/open_tabs_provider.dart';
import '../tools/conversion_service.dart';
import '../tools/pages/conversion_page.dart';
import '../navigation/navigation_controller.dart';

final intentServiceProvider = Provider<IntentService>((ref) {
  final service = IntentService(ref);
  ref.onDispose(service.dispose);
  ref.listen<bool>(splashDoneProvider, (prev, isDone) {
    if (isDone && !service.splashCompleter.isCompleted) {
      service.splashCompleter.complete();
    }
  });
  return service;
});

class IntentService {
  IntentService(this.ref, {Widget Function(PdfFileItem)? viewerBuilder})
      : _viewerBuilder = viewerBuilder {
    if (ref.read(splashDoneProvider)) {
      splashCompleter.complete();
    }
  }

  static const _shareImportChannel =
      MethodChannel('com.arcpdf.app/share_import');

  final Ref ref;
  final Widget Function(PdfFileItem)? _viewerBuilder;
  StreamSubscription<List<SharedMediaFile>>? _intentDataStreamSubscription;
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final Completer<void> splashCompleter = Completer<void>();
  final Set<String> _pendingPaths = {};
  Future<void> _pendingIntent = Future<void>.value();
  bool _initialized = false;
  bool _disposed = false;

  void init() {
    if (_initialized || _disposed) return;
    _initialized = true;
    final receiver = ReceiveSharingIntent.instance;
    try {
      _intentDataStreamSubscription = receiver.getMediaStream().listen(
            (files) => unawaited(_handleSharedFiles(files)),
            onError: (Object _) => debugPrint('Incoming file stream failed.'),
          );
    } catch (_) {
      debugPrint('Incoming file stream is unavailable.');
    }
    unawaited(_loadInitialMedia(receiver));
  }

  Future<void> _loadInitialMedia(ReceiveSharingIntent receiver) async {
    try {
      final files = await receiver.getInitialMedia();
      if (_disposed) return;
      await _handleSharedFiles(files);
      if (files.isNotEmpty) await receiver.reset();
    } catch (_) {
      debugPrint('Initial incoming files could not be loaded or reset.');
    }
  }

  String? _localPath(SharedMediaFile media) {
    if (media.type != SharedMediaType.file) return null;
    try {
      var path = media.path;
      if (path.toLowerCase().startsWith('file:')) {
        path = Uri.parse(path).toFilePath(windows: Platform.isWindows);
      }
      // A content:// URI must be resolved by the native plugin, not treated
      // as a local path. Never fetch incoming URLs or open relative paths.
      if (!p.isAbsolute(path) || path.contains('\u0000')) return null;
      if (!path.toLowerCase().endsWith('.pdf') &&
          media.mimeType?.toLowerCase() != 'application/pdf') {
        return null;
      }
      return p.normalize(path);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveLocalPath(SharedMediaFile media) async {
    final local = _localPath(media);
    if (local != null) return local;
    final mime = media.mimeType?.toLowerCase();
    final contentUri = media.path.toLowerCase();
    if (media.type != SharedMediaType.file ||
        !contentUri.startsWith('content://') ||
        (mime != null &&
            mime != 'application/pdf' &&
            !contentUri.endsWith('.pdf'))) {
      return null;
    }
    try {
      return await _shareImportChannel.invokeMethod<String>('copyContentUri', {
        'uri': media.path,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _handleSharedFiles(List<SharedMediaFile> files) async {
    if (_disposed) return;
    final paths = <String>[];
    for (final media in files) {
      final path = await _resolveLocalPath(media);
      if (path != null && _pendingPaths.add(path)) paths.add(path);
    }
    String? web;
    if (paths.isEmpty) {
      for (final media in files) {
        if (media.type != SharedMediaType.text &&
            media.type != SharedMediaType.url) {
          continue;
        }
        final candidate = RegExp(r'https?://[^\s<>]+', caseSensitive: false)
            .firstMatch(media.path)
            ?.group(0);
        if (candidate != null &&
            ConversionService.webUri(candidate) != null &&
            _pendingPaths.add(candidate)) {
          web = candidate;
          break;
        }
      }
      if (web == null) return;
    }
    final sharedWeb = web;
    _pendingIntent = _pendingIntent.then((_) async {
      try {
        if (_disposed) return;
        if (sharedWeb != null) {
          final navigator = await _readyNavigator();
          if (navigator != null) {
            unawaited(navigator.push<void>(MaterialPageRoute<void>(
              builder: (_) => ConversionPage(
                  tool: PdfConversion.web, initialUrl: sharedWeb),
            )));
          }
        } else {
          await _openValidPdfs(paths);
        }
      } catch (_) {
        // Plugin/filesystem/navigation failures must not escape an unawaited
        // stream callback or poison the queue for subsequent incoming files.
        debugPrint('Incoming PDF could not be opened.');
      } finally {
        _pendingPaths.removeAll(paths);
        if (sharedWeb != null) _pendingPaths.remove(sharedWeb);
      }
    });
  }

  Future<PdfFileItem?> _readPdf(String path) async {
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final file = File(path);
      final handle = await file.open();
      try {
        if (String.fromCharCodes(await handle.read(5)) != '%PDF-') return null;
      } finally {
        await handle.close();
      }
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return PdfFileItem(
        path: path,
        name: p.basename(path),
        sizeBytes: stat.size,
        lastModified: stat.modified,
        locationLabel: p.basename(p.dirname(path)),
      );
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _openValidPdfs(List<String> paths) async {
    final items = <PdfFileItem>[];
    for (final path in paths) {
      if (_disposed) return;
      final item = await _readPdf(path);
      if (item != null) items.add(item);
    }
    if (items.isEmpty || _disposed) return;
    final navigator = await _readyNavigator();
    if (navigator == null) return;
    for (final item in items) {
      if (_disposed) return;
      try {
        await ref.read(pdfLibraryControllerProvider.notifier).markRecent(item);
      } catch (_) {
        debugPrint('Incoming PDF recent history could not be saved.');
      }
    }
    if (_disposed || !navigator.mounted) return;
    final viewerBuilder = _viewerBuilder;
    final Widget page;
    if (items.length == 1) {
      page = viewerBuilder?.call(items.single) ??
          PdfViewerScreen(item: items.single);
    } else {
      final tabs = ref.read(openTabsProvider.notifier);
      for (final item in items) {
        tabs.openTab(item);
      }
      page = MultiTabViewerScreen(
        viewerBuilder:
            viewerBuilder == null ? null : (_, item) => viewerBuilder(item),
      );
    }
    unawaited(
        navigator.push<void>(MaterialPageRoute<void>(builder: (_) => page)));
  }

  Future<NavigatorState?> _readyNavigator() async {
    await splashCompleter.future;
    if (_disposed) return null;

    // The key belongs to the root Navigator: its context has no Navigator
    // ancestor. Use the NavigatorState directly, after its first frame.
    NavigatorState? navigator;
    for (var attempt = 0; attempt < 30 && !_disposed; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      navigator = navigatorKey.currentState;
      if (navigator != null && navigator.mounted) break;
    }
    if (_disposed || navigator == null || !navigator.mounted) return null;
    return navigator;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _intentDataStreamSubscription?.cancel();
    if (!splashCompleter.isCompleted) splashCompleter.complete();
    _pendingPaths.clear();
  }
}
