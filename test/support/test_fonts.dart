import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Loads the bundled typefaces once, before any widget is pumped.
///
/// `google_fonts` loads its faces asynchronously; without this, a load that
/// finishes after a test has disposed its tree trips the scheduler's
/// "animation still running" check. The app ships every face it asks for, so
/// the load is a local asset read.
Future<void> loadBundledFonts() async {
  GoogleFonts.config.allowRuntimeFetching = false;

  // The exact variants the tokens ask for — all present in assets.
  GoogleFonts.outfit(fontWeight: FontWeight.w700);
  GoogleFonts.inter(fontWeight: FontWeight.w400);
  GoogleFonts.inter(fontWeight: FontWeight.w600);
  GoogleFonts.inter(fontWeight: FontWeight.w700);
  GoogleFonts.robotoMono(fontWeight: FontWeight.w400);

  TestWidgetsFlutterBinding.ensureInitialized();
  await GoogleFonts.pendingFonts();
}
