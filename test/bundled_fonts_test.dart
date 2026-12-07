import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Variants the UI asks google_fonts for. Each one must exist as
/// `assets/google_fonts/<Family>-<Style>.ttf`, otherwise the app silently
/// falls back to a system face (and, with runtime fetching disabled, logs a
/// load error on a device with no network).
const _variants = [
  'Inter-Regular.ttf',
  'Inter-Medium.ttf',
  'Inter-SemiBold.ttf',
  'Inter-Bold.ttf',
  'Inter-ExtraBold.ttf',
  'Inter-Black.ttf',
  'Outfit-Bold.ttf',
  'Outfit-ExtraBold.ttf',
  'Outfit-Black.ttf',
  'RobotoMono-Regular.ttf',
];

void main() {
  testWidgets('every typeface the UI uses ships inside the app', (
    tester,
  ) async {
    for (final name in _variants) {
      final bytes = await rootBundle.load('assets/google_fonts/$name');
      expect(bytes.lengthInBytes, greaterThan(1000), reason: name);

      final header = bytes.buffer.asUint8List(0, 4);
      final isTrueType =
          (header[0] == 0x00 &&
              header[1] == 0x01 &&
              header[2] == 0x00 &&
              header[3] == 0x00) ||
          String.fromCharCodes(header) == 'true' ||
          String.fromCharCodes(header) == 'OTTO';
      expect(isTrueType, isTrue, reason: '$name is not a font file');
    }
  });
}
