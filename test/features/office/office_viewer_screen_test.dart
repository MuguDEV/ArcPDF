import 'dart:async';

import 'package:arcpdf/src/features/office/office_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.arcpdf.app/libreoffice');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> mount(WidgetTester tester, {double scale = 3}) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const OfficeViewerScreen(
          path: '/example.docx',
          name: 'Example.docx',
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('requests local conversion and reports a size limit',
      (tester) async {
    final result = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'convert');
      final args = call.arguments as Map;
      expect(args['path'], '/example.docx');
      expect(args['password'], isNull);
      expect(args['ticket'], isA<String>());
      return result.future;
    });
    await mount(tester);
    expect(find.text('Preparing document…'), findsOneWidget);
    result.completeError(PlatformException(code: 'size'));
    await tester.pumpAndSettle();
    expect(find.text('This file exceeds the 32 MB viewing limit.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancels the active conversion and discards a late preview',
      (tester) async {
    final conversion = Completer<String>();
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'convert' ? conversion.future : null;
    });
    await mount(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final ticket = (calls.first.arguments as Map)['ticket'];
    expect(calls.last.method, 'cancel');
    expect(calls.last.arguments, ticket);
    expect(find.text('Opening was cancelled.'), findsOneWidget);
    conversion.complete('/late.pdf');
    await tester.pumpAndSettle();
    expect(calls.last.method, 'discard');
    expect(calls.last.arguments, '/late.pdf');
    expect(find.text('Opening was cancelled.'), findsOneWidget);
  });

  testWidgets('sends passwords to LibreOffice and allows another attempt',
      (tester) async {
    final passwords = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final password = (call.arguments as Map)['password'];
      passwords.add(password);
      throw PlatformException(
          code: password == null ? 'password' : 'wrong_password');
    });
    await mount(tester);
    expect(find.text('Unlock document'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'invalid');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(passwords, [null, 'invalid']);
    expect(find.text('Incorrect password'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
    expect(tester.takeException(), isNull);
  });
}
