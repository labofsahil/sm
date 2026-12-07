import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';

import 'support/test_fonts.dart';

/// The shipped shell is a Forui tab strip, so the width and switching checks
/// live here against the real dashboard.
Future<void> _pumpAt(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => AppShell(child: child ?? const SizedBox()),
      home: const DashboardPage(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadBundledFonts);

  for (final width in [320.0, 360.0, 412.0]) {
    testWidgets('three tabs fit a ${width.toInt()} px phone without overflow', (
      tester,
    ) async {
      await _pumpAt(tester, width);

      expect(tester.takeException(), isNull);
      for (final tab in ['Send', 'Receive', 'Logs']) {
        expect(find.text(tab), findsOneWidget);
      }

      await _dispose(tester);
    });
  }

  for (final width in [768.0, 1280.0]) {
    testWidgets('wide windows keep a readable column at ${width.toInt()} px', (
      tester,
    ) async {
      await _pumpAt(tester, width);

      expect(tester.takeException(), isNull);
      final headline = tester.getSize(
        find.text('Pick the file, then show the code.'),
      );
      expect(headline.width, lessThanOrEqualTo(600));

      await _dispose(tester);
    });
  }

  testWidgets('tapping a tab switches the visible section', (tester) async {
    await _pumpAt(tester, 360);

    expect(find.text('Pick the file, then show the code.'), findsOneWidget);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();

    expect(find.text('Paste the code the other phone shows.'), findsOneWidget);
    expect(find.text('Pick the file, then show the code.'), findsNothing);

    await _dispose(tester);
  });

  testWidgets('the tab strip exposes the section names to screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpAt(tester, 360);

    expect(find.bySemanticsLabel(RegExp('Receive')), findsWidgets);

    semantics.dispose();
    await _dispose(tester);
  });
}
