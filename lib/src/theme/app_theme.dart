import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Daylight Desk tokens.
///
/// One accent, calm paper neutrals, one display face (Outfit), one text face
/// (Inter) and one mono face for codes and numbers. Every colour, size and
/// radius in the app comes from here so no screen invents its own.
abstract final class AppColors {
  // Ink
  static const Color ink = Color(0xFF071726);
  static const Color text = Color(0xFF12232E);
  static const Color muted = Color(0xFF56677A);
  static const Color faint = Color(0xFF7C8B9A);

  // Paper
  static const Color bg = Color(0xFFFFFFFF);
  static const Color surface = Color(0xFFF5F8FB);
  static const Color surfaceAlt = Color(0xFFEDF2F8);
  static const Color border = Color(0xFFDCE4EC);
  static const Color borderStrong = Color(0xFFBECCDB);

  // Accent
  static const Color accent = Color(0xFF0B5FD9);
  static const Color accentStrong = Color(0xFF0847A6);
  static const Color accentSoft = Color(0xFFE9F1FD);

  // Status
  static const Color success = Color(0xFF067647);
  static const Color successSoft = Color(0xFFECFDF3);
  static const Color warning = Color(0xFFB54708);
  static const Color warningSoft = Color(0xFFFFF8EB);
  static const Color danger = Color(0xFFB42318);
  static const Color dangerSoft = Color(0xFFFEF3F2);

  // The share-code plate: the one dark surface in the app, so the code reads
  // as the artifact it is.
  static const Color plate = Color(0xFF0F2231);
  static const Color plateText = Color(0xFFE8F1F8);
  static const Color plateMuted = Color(0xFF9FB4C6);
}

abstract final class AppSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;
}

abstract final class AppRadius {
  static const double control = 10;
  static const double card = 16;
  static const double pill = 999;
}

/// The type scale: seven steps, no ad-hoc sizes anywhere else.
abstract final class AppText {
  static TextStyle get hero => GoogleFonts.outfit(
    fontSize: 27,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: AppColors.ink,
  );

  static TextStyle get title => GoogleFonts.outfit(
    fontSize: 20,
    height: 1.25,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    color: AppColors.ink,
  );

  static TextStyle get body => GoogleFonts.inter(
    fontSize: 15,
    height: 1.5,
    fontWeight: FontWeight.w400,
    color: AppColors.text,
  );

  static TextStyle get bodyStrong => GoogleFonts.inter(
    fontSize: 15,
    height: 1.45,
    fontWeight: FontWeight.w600,
    color: AppColors.ink,
  );

  static TextStyle get small => GoogleFonts.inter(
    fontSize: 13,
    height: 1.45,
    fontWeight: FontWeight.w400,
    color: AppColors.muted,
  );

  static TextStyle get label => GoogleFonts.inter(
    fontSize: 12,
    height: 1.3,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
    color: AppColors.text,
  );

  /// The step marker above each screen: "Send · Step 1 of 2".
  static TextStyle get eyebrow => GoogleFonts.inter(
    fontSize: 11,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.1,
    color: AppColors.accent,
  );

  static TextStyle get numeric => GoogleFonts.robotoMono(
    fontSize: 13,
    height: 1.4,
    fontWeight: FontWeight.w400,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: AppColors.text,
  );

  static TextStyle get code => GoogleFonts.robotoMono(
    fontSize: 15,
    height: 1.55,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.3,
    color: AppColors.plateText,
  );

  static TextStyle get logLine => GoogleFonts.robotoMono(
    fontSize: 12,
    height: 1.55,
    fontWeight: FontWeight.w400,
    color: AppColors.text,
  );
}

/// Material surfaces (bottom sheets, dialogs, snackbars and the native picker
/// wrappers) follow the same tokens as the Forui widgets.
abstract final class AppTheme {
  /// Shared edge-to-edge bar styling so [SystemChrome] and [FScaffold] never
  /// disagree about icon brightness or system bar contrast scrims.
  static const SystemUiOverlayStyle systemOverlayStyle = SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.dark,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  );

  static ThemeData get light {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: Brightness.light,
        ).copyWith(
          primary: AppColors.accent,
          onPrimary: Colors.white,
          surface: AppColors.bg,
          onSurface: AppColors.text,
          error: AppColors.danger,
          outline: AppColors.border,
        );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.bg,
      splashFactory: InkSparkle.splashFactory,
      textTheme: TextTheme(
        bodyMedium: AppText.body,
        bodySmall: AppText.small,
        labelLarge: AppText.label,
        titleMedium: AppText.bodyStrong,
        titleLarge: AppText.title,
      ),
      dividerColor: AppColors.border,
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.card),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.accent,
      ),
    );
  }
}
