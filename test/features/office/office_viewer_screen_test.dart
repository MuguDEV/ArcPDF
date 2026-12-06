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
      expect(call.arguments, {'path': '/example.docx', 'password': null});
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
