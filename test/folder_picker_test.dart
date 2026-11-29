import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:my_app/src/widgets/folder_picker_modal.dart';

void main() {
  setUpAll(() {
    // Tests never have network access, so let google_fonts fail fast instead of
    // waiting on an HTTP request.
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('folder picker builds before initialization and can close early', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('sendme-picker-');
    addTearDown(() => directory.deleteSync(recursive: true));

    final exceptions = <Object?>[];
    final failures = <Object>[];

    await runZonedGuarded(
      () async {
        await tester.pumpWidget(
          MaterialApp(home: FolderPickerModal(initialPath: directory.path)),
        );
        exceptions.add(tester.takeException());
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        exceptions.add(tester.takeException());
      },
      (error, stack) {
        // google_fonts loads its families at runtime. With no network and no
        // bundled font asset every load fails, and the package reports that as
        // an unhandled async error. Only those font failures are expected;
        // everything else (StateError, FlutterError, TestFailure) is recorded
        // and fails the assertion below.
        if (_isExpectedFontLoadFailure(error)) return;
        failures.add(error);
      },
    );

    expect(failures, isEmpty);
    expect(exceptions, everyElement(isNull));
  });
}

bool _isExpectedFontLoadFailure(Object error) {
  if (error is! Exception) return false;
  final message = error.toString();
  return message.contains('GoogleFonts.config.allowRuntimeFetching') ||
      message.contains('google_fonts was unable to load font');
}
