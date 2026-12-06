import 'dart:convert';

import 'package:arcpdf/src/features/office/office_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MethodChannel viewer;
  late List<MethodCall> commands;

  setUp(() {
    commands = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'create':
          viewer =
              MethodChannel('com.arcpdf.app/office_document/${args['id']}');
          messenger.setMockMethodCallHandler(viewer, (call) async {
            commands.add(call);
            return null;
          });
          return 0;
        case 'resize':
          return {'width': args['width'], 'height': args['height']};
        default:
          return null;
      }
    });
  });

  Future<void> emit(
      WidgetTester tester, String method, Object arguments) async {
    await messenger.handlePlatformMessage(
      viewer.name,
      const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> mount(WidgetTester tester, {double textScale = 2}) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const OfficeViewerScreen(
            path: '/example.xlsx', name: 'Example.xlsx'),
      ),
    );
    await tester.pump();
    expect(commands.single.method, 'start');
  }

  testWidgets('navigates sheets and sends find commands at large text sizes',
      (tester) async {
    await mount(tester);
    await emit(
        tester,
        'document',
        jsonEncode({
          'type': 'views',
          'names': ['Budget', 'Summary']
        }));
    await emit(tester, 'document',
        jsonEncode({'type': 'rendered', 'position': 0, 'partial': false}));
    await tester.tap(find.text('Budget · 1/2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Summary'));
    await tester.pump();
    expect(commands.last.method, 'render');
    expect(commands.last.arguments, 1);
    await emit(tester, 'document',
        jsonEncode({'type': 'rendered', 'position': 1, 'partial': false}));
    await tester.tap(find.byTooltip('Document actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zoom in'));
    await tester.pumpAndSettle();
    expect(commands.last.method, 'zoom');
    expect(commands.last.arguments, isTrue);
    await tester.tap(find.byTooltip('Find text'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Total');
    await tester.pump(const Duration(milliseconds: 200));
    expect(commands.last.method, 'find');
    expect(commands.last.arguments, 'Total');
    await emit(tester, 'matches', {'index': 0, 'count': 2});
    expect(find.text('1 of 2 matches'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps password entry and retry inside the app', (tester) async {
    await mount(tester, textScale: 3);
    await emit(tester, 'document',
        jsonEncode({'type': 'password', 'incorrect': false}));
    await tester.enterText(find.byType(TextField), 'example');
    await tester.tap(find.widgetWithText(FilledButton, 'Unlock'));
    await tester.pump();
    expect(commands.last.method, 'unlock');
    expect(commands.last.arguments, 'example');
    await emit(tester, 'document',
        jsonEncode({'type': 'password', 'incorrect': true}));
    expect(find.text('Incorrect password'), findsOneWidget);
    await emit(
        tester,
        'document',
        jsonEncode(
            {'type': 'error', 'message': 'The document is unavailable.'}));
    expect(find.text('The document is unavailable.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(commands.last.method, 'start');
    expect(tester.takeException(), isNull);
  });
}
