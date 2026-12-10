import 'dart:async';
import 'dart:io';

import 'package:arcpdf/src/features/settings/settings_controller.dart';
import 'package:arcpdf/src/features/tools/pages/merge_pdfs_page.dart';
import 'package:arcpdf/src/features/tools/conversion_service.dart';
import 'package:arcpdf/src/features/tools/pages/rearrange_pages_page.dart';
import 'package:arcpdf/src/features/pdf/domain/pdf_file_item.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:arcpdf/src/features/tools/tool_action_dialog.dart';
import 'package:arcpdf/src/features/tools/utils/run_tool_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

class _MockBox extends Mock implements Box<dynamic> {}

class _Document extends Mock implements rx.PdfDocument {}

void main() {
  Future<void> pumpWithSettings(WidgetTester tester, Widget child) async {
    final box = _MockBox();
    when(() => box.get(any(), defaultValue: any(named: 'defaultValue')))
        .thenAnswer((call) => call.namedArguments[#defaultValue]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsControllerProvider
            .overrideWith((ref) => SettingsController(box)),
      ],
      child: child,
    ));
  }

  PdfFileItem initialFile() => PdfFileItem(
      path: '/missing/initial.pdf',
      name: 'initial.pdf',
      sizeBytes: 10,
      lastModified: DateTime(2026),
      locationLabel: 'Tools');

  testWidgets('rearrange initializes its supplied source path', (tester) async {
    final document = _Document();
    when(() => document.pages).thenReturn([]);
    when(() => document.dispose()).thenAnswer((_) async {});
    String? opened;
    await tester.pumpWidget(MaterialApp(
        home: RearrangePagesPage(
      initialFile: initialFile(),
      openDocument: (path) async {
        opened = path;
        return document;
      },
    )));
    await tester.pump();
    expect(opened, '/missing/initial.pdf');
    expect(find.text('Change PDF'), findsOneWidget);
    expect(find.textContaining('No PDF selected'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    verify(() => document.dispose()).called(1);
  });

  testWidgets('rearrange disposes a document that opens after unmount',
      (tester) async {
    final document = _Document();
    when(() => document.dispose()).thenAnswer((_) async {});
    final completer = Completer<rx.PdfDocument>();
    await tester.pumpWidget(MaterialApp(
        home: RearrangePagesPage(
      initialFile: initialFile(),
      openDocument: (_) => completer.future,
    )));
    await tester.pumpWidget(const SizedBox());
    completer.complete(document);
    await tester.pump();
    verify(() => document.dispose()).called(1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('organizer duplicates a selected page and reverses the order',
      (tester) async {
    final source = await tester.runAsync(() async {
      rx.Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
      final bytes = await ConversionService.notesPdf(
        ConversionService.readNotes('Example page', useMarkdown: false),
        numbers: false,
      );
      return rx.PdfDocument.openData(bytes);
    });
    await tester.pumpWidget(MaterialApp(
      home: RearrangePagesPage(
          initialFile: initialFile(), openDocument: (_) async => source!),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions for page 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate page'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · Source 1'), findsOneWidget);
    expect(find.text('Page 2 · Source 1'), findsOneWidget);
    final first = find
        .ancestor(
            of: find.text('Page 1 · Source 1'), matching: find.byType(Row))
        .first;
    await tester
        .tap(find.descendant(of: first, matching: find.byType(Checkbox)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Page order actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate selected pages'));
    await tester.pumpAndSettle();
    expect(find.text('Page 3 · Source 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Page order actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reverse page order'));
    await tester.pumpAndSettle();
    expect(find.text('Extract selected pages (1)'), findsOneWidget);
    final selected =
        tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(selected.map((checkbox) => checkbox.value), [false, false, true]);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 780);
    addTearDown(tester.view.reset);

    await tester.pumpAndSettle();
    expect(find.byTooltip('Use page list'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('Page 1 · Source 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions for page 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move later'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Use page list'));
    await tester.pumpAndSettle();
    expect(find.byType(ReorderableListView), findsOneWidget);
    expect(find.text('Extract selected pages (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('merge deduplicates inputs and uses adjusted reorder indices',
      (tester) async {
    final box = _MockBox();
    when(() => box.get(any(), defaultValue: any(named: 'defaultValue')))
        .thenAnswer((call) => call.namedArguments[#defaultValue]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsControllerProvider
            .overrideWith((ref) => SettingsController(box))
      ],
      child: const MaterialApp(
          home: MergePdfsPage(initialFiles: [
        '/missing/a.pdf',
        '/missing/b.pdf',
        '/missing/c.pdf',
        '/missing/a.pdf',
      ])),
    ));
    expect(tester.takeException(), isNull);
    var list =
        tester.widget<ReorderableListView>(find.byType(ReorderableListView));
    expect(list.itemCount, 3);
    list.onReorderItem!(0, 2);
    await tester.pump();
    expect(tester.getTopLeft(find.text('b')).dy,
        lessThan(tester.getTopLeft(find.text('c')).dy));
    expect(tester.getTopLeft(find.text('c')).dy,
        lessThan(tester.getTopLeft(find.text('a')).dy));
    list = tester.widget<ReorderableListView>(find.byType(ReorderableListView));
    list.onReorderItem!(2, 0);
    await tester.pump();
    expect(tester.getTopLeft(find.text('a')).dy,
        lessThan(tester.getTopLeft(find.text('b')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading blocks back and exceptions dismiss it with a failure',
      (tester) async {
    final completer = Completer<String?>();
    await pumpWithSettings(
        tester,
        MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                      body: TextButton(
                          onPressed: () => runToolAction(context,
                              title: 'Working', action: () => completer.future),
                          child: const Text('Run')),
                    ))));
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Working'), findsOneWidget);
    final dialogContext = tester.element(find.byType(ToolActionDialog));
    await Navigator.of(dialogContext).maybePop();
    await tester.pump();
    expect(find.text('Working'), findsOneWidget);
    completer.completeError(StateError('Output directory unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsNothing);
    expect(find.text('Couldn’t complete operation'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completion does not pop a route pushed above loading',
      (tester) async {
    final completer = Completer<String?>();
    final key = GlobalKey<NavigatorState>();
    await pumpWithSettings(
        tester,
        MaterialApp(
          navigatorKey: key,
          home: Builder(
              builder: (context) => TextButton(
                    onPressed: () => runToolAction(context,
                        title: 'Working', action: () => completer.future),
                    child: const Text('Run'),
                  )),
        ));
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    key.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Other route'))));
    await tester.pumpAndSettle();
    completer.complete(null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Other route'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completion after caller disposal does not use its context',
      (tester) async {
    final completer = Completer<String?>();
    final key = GlobalKey<NavigatorState>();
    await pumpWithSettings(
        tester,
        MaterialApp(
            navigatorKey: key, home: const Scaffold(body: Text('Home'))));
    final page = MaterialPageRoute<void>(
        builder: (context) => Scaffold(
                body: TextButton(
              onPressed: () => runToolAction(context,
                  title: 'Working', action: () => completer.future),
              child: const Text('Run'),
            )));
    key.currentState!.push(page);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    key.currentState!.removeRoute(page);
    await tester.pump(const Duration(milliseconds: 500));
    completer.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Error'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing output share is actionable and keeps the dialog open',
      (tester) async {
    await pumpWithSettings(
        tester,
        const MaterialApp(
            home: Scaffold(
                body: ToolActionDialog(
          title: 'Saved',
          message: 'Done',
          isLoading: false,
          outputPath: '/missing/output.pdf',
        ))));
    await tester.runAsync(() async {
      await tester.tap(find.text('Share'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to open or share'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('result preview reports actual input and output sizes',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('arcpdf_result_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final inputA = File('${directory.path}/input-a.pdf')
      ..writeAsBytesSync(List<int>.filled(2048, 1));
    final inputB = File('${directory.path}/input-b.pdf')
      ..writeAsBytesSync(List<int>.filled(1024, 2));
    final outputA = File('${directory.path}/output-a.pdf')
      ..writeAsBytesSync(List<int>.filled(1024, 3));
    final outputB = File('${directory.path}/output-b.pdf')
      ..writeAsBytesSync(List<int>.filled(512, 4));

    await pumpWithSettings(
      tester,
      MaterialApp(
        home: Scaffold(
          body: ToolActionDialog(
            title: 'Success',
            message: 'Saved',
            isLoading: false,
            outputPath: directory.path,
            inputPaths: [inputA.path, inputB.path],
            outputFiles: [outputA.path, outputB.path],
            resultKind: ToolResultKind.compression,
          ),
        ),
      ),
    );
    for (var tick = 0; tick < 10; tick++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
      if (find.text('Input  3.0 KB').evaluate().isNotEmpty) break;
    }

    expect(find.text('Input  3.0 KB'), findsOneWidget);
    expect(find.text('Output  1.5 KB'), findsOneWidget);
    expect(find.text('1.5 KB smaller (50%)'), findsOneWidget);
    expect(find.text('2 output files'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
