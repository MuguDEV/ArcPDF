import 'dart:io';

import 'package:arcpdf/src/features/office/office_spreadsheet_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('switches sheets and jumps to visible cells', (tester) async {
    final root = Directory.systemTemp.createTempSync('arcpdf-spreadsheet-test');
    addTearDown(() => root.deleteSync(recursive: true));
    final sheetA = File('${root.path}/first.csv')
      ..writeAsStringSync('Budget,42\nCash,24');
    final sheetB = File('${root.path}/second.csv')
      ..writeAsStringSync('Summary,99');
    const channel = MethodChannel('com.arcpdf.app/libreoffice');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'sheet') return null;
      final index = (call.arguments as Map)['index'];
      return {
        'path': index == 0 ? sheetA.path : sheetB.path,
        'names': ['First', 'Second']
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: OfficeSpreadsheetScreen(
        path: '/local/sheet.xlsx',
        name: 'Workbook.xlsx',
        onPrintLayout: () {},
      ),
    ));
    Future<void> settleGrid() async {
      await tester.pump();
      await tester.runAsync(() async {
        for (var wait = 0;
            wait < 50 && find.text('Preparing sheet…').evaluate().isNotEmpty;
            wait++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Preparing sheet…'), findsNothing);
    }

    await settleGrid();
    expect(find.text('Budget'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    await tester.tap(find.byTooltip('Go to cell'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'B2');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('B2'), findsOneWidget);
    expect(find.byTooltip('Copy selected cells'), findsOneWidget);
    await tester.tap(find.text('Second'));
    await settleGrid();
    expect(find.text('Summary'), findsOneWidget);
    expect(find.byTooltip('Copy selected cells'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
