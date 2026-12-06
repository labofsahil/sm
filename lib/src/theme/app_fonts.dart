import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_theme.dart';

/// Warm the typefaces the UI asks for so no screen paints once in a fallback
/// face and then swaps. Everything here is bundled in `assets/google_fonts`,
/// so this is local file I/O, not a download.
abstract final class AppFonts {
  static Future<void> preload() async {
    // Building the theme registers the text-theme families and weights.
    AppTheme.darkTheme;

    for (final weight in [
      FontWeight.w400,
      FontWeight.w500,
      FontWeight.w600,
      FontWeight.w700,
      FontWeight.w800,
      FontWeight.w900,
    ]) {
      GoogleFonts.outfit(fontWeight: weight);
      GoogleFonts.inter(fontWeight: weight);
    }
    GoogleFonts.robotoMono();

    await GoogleFonts.pendingFonts();
  }
}
