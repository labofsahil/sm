import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_theme.dart';

/// Warm the typefaces the UI asks for so no screen paints once in a fallback
/// face and then swaps. Everything here is bundled in `assets/google_fonts`,
/// so this is local file I/O, not a download.
abstract final class AppFonts {
  static Future<void> preload() async {
    // Building the theme registers the text-theme families and weights.
    AppTheme.light;

    // Only the weights the type tokens ask for, and only faces that ship in
    // assets/google_fonts. Asking for a weight that is not bundled throws.
    GoogleFonts.outfit(fontWeight: FontWeight.w700);
    GoogleFonts.inter(fontWeight: FontWeight.w400);
    GoogleFonts.inter(fontWeight: FontWeight.w600);
    GoogleFonts.inter(fontWeight: FontWeight.w700);
    GoogleFonts.robotoMono(fontWeight: FontWeight.w400);

    await GoogleFonts.pendingFonts();
  }
}
