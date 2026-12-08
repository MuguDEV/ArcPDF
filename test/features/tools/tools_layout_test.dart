import 'package:arcpdf/src/shared/theme/arc_icons.dart';
import 'package:arcpdf/src/features/settings/settings_controller.dart';
import 'package:arcpdf/src/features/tools/conversion_service.dart';
import 'package:arcpdf/src/features/tools/pages/advanced_pdf_tool_page.dart';
import 'package:arcpdf/src/features/tools/pages/pdf_page_utility_page.dart';
import 'package:arcpdf/src/features/tools/tools_screen.dart';
import 'package:arcpdf/src/features/tools/widgets/tool_card.dart';
import 'package:arcpdf/src/shared/theme/arc_theme.dart';
import 'package:arcpdf/src/theme/arc_typography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:mocktail/mocktail.dart';

class _Box extends Mock implements Box<dynamic> {}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('all tools remain readable at 320px and 3x text in $brightness',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final box = _Box();
      when(() => box.get(any(), defaultValue: any(named: 'defaultValue')))
          .thenAnswer((call) => call.namedArguments[#defaultValue]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          settingsControllerProvider
              .overrideWith((ref) => SettingsController(box)),
        ],
        child: MaterialApp(
          theme: buildArcTheme(
            brightness: brightness,
            textTheme: ArcTypography.textTheme(brightness,
                family: AppFontFamily.system),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(3),
                disableAnimations: true),
            child: child!,
          ),
          home: const ToolsScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Merge PDFs'), findsOneWidget);
      expect(find.text(PdfConversion.values.last.title), findsNothing,
          reason: 'Off-screen rows should not be mounted on entry');
      for (final title in [
        'Merge PDFs',
        'Split PDF',
        'Organize pages',
        'Compress PDF',
        'Edit metadata',
        for (final tool in PageUtility.values) tool.title,
        for (final tool in AdvancedPdfTool.values) tool.title,
        'Images to PDF',
        'PDF to Images',
        for (final tool in PdfConversion.values) tool.title,
      ]) {
        await tester.scrollUntilVisible(find.text(title), 200);
        await tester.pumpAndSettle();
        final card = find.ancestor(
            of: find.text(title), matching: find.byType(ToolCard));
        expect(tester.getSize(card).height, greaterThan(80));
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('tool cards activate once by touch and keyboard', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ToolCard(
      title: 'Merge PDFs',
      subtitle: 'Combine documents',
      icon: ArcIcons.merge,
      onTap: () => taps++,
    ))));
    await tester.tap(find.text('Merge PDFs'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 2);
  });
}
