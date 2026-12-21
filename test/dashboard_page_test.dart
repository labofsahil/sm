import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sendme/main.dart';
import 'package:sendme/src/rust/api/sendme.dart';
import 'package:sendme/src/rust/frb_generated.dart';
import 'package:sendme/src/theme/app_theme.dart';
import 'package:sendme/src/theme/forui_theme.dart';
import 'package:sendme/src/views/dashboard_page.dart';

import 'support/test_fonts.dart';

/// Pumps the real dashboard shell. The Rust bridge and path_provider are not
/// registered under `flutter test`; both failures are absorbed by the
/// controllers, which is exactly what this smoke test checks.
Future<void> _pumpDashboard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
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
  // Tears the page down so its log timer and controllers stop before the
  // framework checks for pending work.
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadBundledFonts);

  testWidgets('the shell renders on a 360 px phone', (tester) async {
    await _pumpDashboard(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Sendme'), findsOneWidget);
    expect(find.text('Idle'), findsOneWidget);
    expect(find.text('Pick the file, then show the code.'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('every section can be opened from the tab bar', (tester) async {
    await _pumpDashboard(tester);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.text('Paste the code the other phone shows.'), findsOneWidget);

    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(find.text('LOGS'), findsOneWidget);

    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Pick the file, then show the code.'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('the header clears the system status bar', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => AppShell(child: child ?? const SizedBox()),
        home: const DashboardPage(),
      ),
    );
    await tester.pump();

    expect(tester.getTopLeft(find.text('Sendme')).dy, greaterThanOrEqualTo(24));
    expect(tester.getTopLeft(find.text('Idle')).dy, greaterThanOrEqualTo(24));

    // FScaffold must extend behind the status bar so its background paints the
    // top inset instead of leaving an unpainted black strip.
    expect(tester.getTopLeft(find.byType(FScaffold)).dy, 0);
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.descendant(
        of: find.byType(FScaffold),
        matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      ),
    );
    expect(region.value, AppTheme.systemOverlayStyle);

    await _dispose(tester);
  });

  testWidgets('the app root boots into the dashboard', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const SendmeApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Sendme'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('pending file picker does not block other pickers', (
    tester,
  ) async {
    final previous = FilePickerPlatform.instance;
    final completer = Completer<PlatformFile?>();
    final fakePicker = _PendingFilePicker(completer);
    FilePickerPlatform.instance = fakePicker;
    addTearDown(() => FilePickerPlatform.instance = previous);

    await _pumpDashboard(tester);

    await tester.tap(find.text('Choose a file'));
    await tester.pump();
    await tester.tap(find.text('Choose a file'));
    await tester.pump();
    expect(fakePicker.pickCalls, 1);

    await tester.tap(find.text('Receive'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Change folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Choose a folder'), findsOneWidget);

    await tester.tap(find.byTooltip('Close folder picker'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    completer.complete(null);
    await tester.pump();

    await _dispose(tester);
  });

  testWidgets(
    'logs tab auto-scrolls on multi-line batches near bottom but not when scrolled up',
    (tester) async {
      final batches = <List<String>>[
        List.generate(30, (i) => '[INFO] initial line $i'),
        List.generate(8, (i) => '[INFO] appended near bottom ${30 + i}'),
        List.generate(8, (i) => '[INFO] appended while scrolled ${38 + i}'),
      ];
      RustLib.initMock(api: _FakeLogRustApi(() => batches));
      addTearDown(RustLib.dispose);

      await _pumpDashboard(tester);
      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();

      // First poll populates enough lines to make the list scrollable.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final controller = tester
          .widgetList<ListView>(find.byType(ListView))
          .firstWhere((lv) => lv.scrollDirection == Axis.vertical)
          .controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(controller.position.extentAfter, 0);

      // Second poll adds 8 lines (> 48px height) while at bottom: must follow.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(controller.position.extentAfter, 0);
      expect(find.text('[INFO] appended near bottom 37'), findsOneWidget);

      // User scrolls up to read older lines; next batch must not yank viewport.
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(controller.position.extentAfter, greaterThan(48));

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(controller.position.pixels, 0);
      expect(find.text('[INFO] appended while scrolled 45'), findsNothing);

      await _dispose(tester);
    },
  );
}

class _PendingFilePicker extends FilePickerPlatform {
  _PendingFilePicker(this._completer);

  final Completer<PlatformFile?> _completer;
  int pickCalls = 0;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    pickCalls++;
    return _completer.future;
  }
}

class _FakeLogRustApi implements RustLibApi {
  _FakeLogRustApi(this._batches);

  final List<List<String>> Function() _batches;
  int _index = 0;

  @override
  Future<List<String>> crateApiSimpleGetDebugLogs() async {
    final list = _batches();
    if (_index >= list.length) return const [];
    return list[_index++];
  }

  @override
  Future<void> crateApiSendmeCancelReceive() async {}

  @override
  String crateApiSimpleGreet({required String name}) => 'Hello $name';

  @override
  Future<void> crateApiSimpleInitApp() async {}

  @override
  SendPeerState crateApiSendmeSendPeerState() => SendPeerState.waiting;

  @override
  Stream<ReceiveProgress> crateApiSendmeStartReceive({
    required String ticketStr,
    required String tempDir,
    required String destinationDir,
  }) => const Stream.empty();

  @override
  Stream<SendProgress> crateApiSendmeStartSend({
    required String path,
    required String tempDir,
  }) => const Stream.empty();

  @override
  Future<void> crateApiSendmeStopSend() async {}
}
