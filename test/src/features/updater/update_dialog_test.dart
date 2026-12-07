import 'package:arcpdf/src/features/updater/update_dialog.dart';
import 'package:arcpdf/src/features/updater/updater_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows release notes and the selected APK at large text sizes',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const apk = GitHubReleaseAsset(
      name: 'ArcPDF-arm64-v8a.apk',
      url: 'https://github.com/MuguDEV/ArcPDF/releases/download/v2/arm.apk',
      size: 97000000,
    );
    bool? result;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(3),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            child: const Text('Review'),
            onPressed: () async {
              result = await showUpdateDetails(
                context,
                GitHubRelease(
                  version: 'v2.0.0',
                  url: 'https://github.com/MuguDEV/ArcPDF/releases/tag/v2.0.0',
                  body: 'Read documents offline.',
                ),
                apk: apk,
              );
            },
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('What’s new in v2.0.0'), findsOneWidget);
    expect(find.text('ArcPDF-arm64-v8a.apk · 97.0 MB'), findsOneWidget);
    await tester.ensureVisible(find.text('Download APK'));
    await tester.tap(find.text('Download APK'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(tester.takeException(), isNull);
  });
}
