import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/tabs/logs_tab.dart';

import 'support/test_fonts.dart';

List<String> _logs(int count) => List.generate(
  count,
  (i) =>
      '2026-12-05T10:00:${(i % 60).toString().padLeft(2, '0')}Z  INFO '
      'transfer event number $i for the sendme client',
);

Future<ScrollController> _pumpLogs(
  WidgetTester tester,
  List<String> logs,
  double width,
) async {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final scroll = ScrollController();
  addTearDown(scroll.dispose);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => AppShell(child: child ?? const SizedBox()),
      home: Scaffold(
        body: LogsTab(
          logs: logs,
          scrollController: scroll,
          onCopyLogs: () {},
          onClearLogs: () {},
        ),
      ),
    ),
  );
  await tester.pump();
  return scroll;
}

void main() {
  setUpAll(loadBundledFonts);

  for (final width in [320.0, 360.0, 412.0]) {
    testWidgets('log header fits a ${width.toInt()} px phone', (tester) async {
      await _pumpLogs(tester, _logs(251), width);

      expect(tester.takeException(), isNull);
      expect(find.text('LOGS'), findsOneWidget);
      expect(find.text('251 of 251 lines'), findsOneWidget);
      expect(find.byTooltip('Copy logs'), findsOneWidget);
      expect(find.byTooltip('Clear logs'), findsOneWidget);
    });
  }

  testWidgets('the level filter narrows the visible lines', (tester) async {
    final logs = [
      '2026-12-05T10:00:00Z [ERROR] failed to bind relay',
      '2026-12-05T10:00:01Z [INFO] serving 3 blobs',
      '2026-12-05T10:00:02Z [WARN] relay latency high',
    ];
    await _pumpLogs(tester, logs, 360);

    expect(find.text('3 of 3 lines'), findsOneWidget);

    await tester.tap(find.text('ERROR'));
    await tester.pump();

    expect(find.text('1 of 3 lines'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search filters and offers a clear action', (tester) async {
    final logs = [
      '2026-12-05T10:00:00Z [INFO] importing file',
      '2026-12-05T10:00:01Z [INFO] exporting blob',
    ];
    await _pumpLogs(tester, logs, 360);

    await tester.enterText(find.byType(EditableText).first, 'exporting');
    await tester.pump();

    expect(find.text('1 of 2 lines'), findsOneWidget);
    expect(find.byTooltip('Clear search'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();

    expect(find.text('2 of 2 lines'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the header still fits with large accessibility text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _pumpLogs(tester, _logs(12), 360);

    expect(tester.takeException(), isNull);
    expect(find.text('LOGS'), findsOneWidget);
  });

  testWidgets('an empty log buffer shows guidance, not a blank panel', (
    tester,
  ) async {
    await _pumpLogs(tester, const [], 360);

    expect(find.textContaining('No logs yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a filter with no matches offers a way back', (tester) async {
    await _pumpLogs(tester, _logs(4), 360);

    await tester.tap(find.text('ERROR'));
    await tester.pump();

    expect(find.textContaining('Nothing matches'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pump();
    // Let the button's double-tap window expire before the test ends.
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('4 of 4 lines'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('log lines are selectable so a line can be copied', (
    tester,
  ) async {
    await _pumpLogs(tester, _logs(3), 360);

    expect(find.byType(SelectableText), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the level filter chip can be activated by a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await _pumpLogs(tester, _logs(2), 360);

    final node = tester.getSemantics(find.bySemanticsLabel('ERROR filter'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('info lines containing the word error stay out of ERROR filter', (
    tester,
  ) async {
    final logs = [
      '[INFO][iroh] connection closed without error',
      '[ERROR][rust_lib_sendme] bind failed',
    ];
    await _pumpLogs(tester, logs, 360);

    await tester.tap(find.text('ERROR'));
    await tester.pump();

    expect(find.text('1 of 2 lines'), findsOneWidget);
    expect(find.text('[ERROR][rust_lib_sendme] bind failed'), findsOneWidget);
    expect(
      find.text('[INFO][iroh] connection closed without error'),
      findsNothing,
    );
  });

  testWidgets('copy and clear actions are disabled when logs are empty', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpLogs(tester, const [], 360);

    for (final label in ['Copy logs', 'Clear logs']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
        reason: label,
      );
    }
    semantics.dispose();
  });
}
