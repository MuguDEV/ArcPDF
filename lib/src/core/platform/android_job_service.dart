import 'dart:io';

import 'package:flutter/services.dart';

class InterruptedJob {
  const InterruptedJob({
    required this.title,
    this.stagingPath,
  });

  final String title;
  final String? stagingPath;
}

class AndroidJobService {
  const AndroidJobService._();

  static const _channel = MethodChannel('com.arcpdf.app/job_service');

  static Future<void> start({
    required String jobId,
    required String title,
    required String stage,
    String? stagingPath,
  }) =>
      _notify('start', {
        'jobId': jobId,
        'title': title,
        'stage': stage,
        'stagingPath': stagingPath,
      });

  static Future<void> update({
    required String jobId,
    required String stage,
    double? progress,
  }) =>
      _notify('update', {
        'jobId': jobId,
        'stage': stage,
        'progress': progress == null ? null : (progress * 100).round(),
      });

  static Future<void> finish(String jobId) =>
      _notify('finish', {'jobId': jobId});

  // Notifications are best-effort. A restricted foreground service must
  // never fail a file operation or escape from an unawaited callback.
  static Future<void> _notify(String method, Map<String, Object?> data) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, data);
    } on PlatformException {
      // Android can deny foreground-service starts while backgrounded.
    } on MissingPluginException {
      // Non-app Flutter engines may not register this Android channel.
    }
  }

  static Future<List<InterruptedJob>> recover() async {
    if (!Platform.isAndroid) return const [];
    final jobs =
        await _channel.invokeListMethod<Map<Object?, Object?>>('recover');
    return [
      for (final job in jobs ?? const <Map<Object?, Object?>>[])
        InterruptedJob(
          title: job['title'] as String? ?? 'PDF operation',
          stagingPath: job['stagingPath'] as String?,
        ),
    ];
  }

  static Future<void> clearRecovery() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('clearRecovery');
  }
}
