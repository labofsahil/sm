import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Builds the Forui design system from the Daylight Desk tokens so Forui
/// widgets and the hand-written surfaces share one palette.
abstract final class AppForuiTheme {
  static FThemeData get data {
    final colors = FColors.neutralLight.copyWith(
      brightness: Brightness.light,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      background: AppColors.bg,
      foreground: AppColors.text,
      primary: AppColors.accent,
      primaryForeground: const Color(0xFFFFFFFF),
      secondary: AppColors.surface,
      secondaryForeground: AppColors.text,
      muted: AppColors.surface,
      mutedForeground: AppColors.muted,
      card: AppColors.bg,
      border: AppColors.border,
      destructive: AppColors.danger,
      destructiveForeground: const Color(0xFFFFFFFF),
      error: AppColors.danger,
      errorForeground: const Color(0xFFFFFFFF),
      barrier: const Color(0x8C0A1A27),
    );

    return FThemeData(
      touch: true,
      debugLabel: 'daylight-desk',
      colors: colors,
    );
  }
}

/// Wraps the app in the Forui theme and installs the toast host once, so every
/// screen can raise the same confirmation.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return FTheme(
      data: AppForuiTheme.data,
      child: FToaster(child: child),
    );
  }
}

/// The one place a confirmation toast is raised from.
abstract final class AppToast {
  static void confirm(BuildContext context, String message) {
    if (!context.mounted) return;
    showFToast(
      context: context,
      title: Text(message, style: AppText.bodyStrong),
      icon: Icon(FLucideIcons.circleCheck, color: AppColors.success),
    );
  }

  static void warn(BuildContext context, String message) {
    if (!context.mounted) return;
    showFToast(
      context: context,
      title: Text(message, style: AppText.bodyStrong),
      icon: Icon(FLucideIcons.triangleAlert, color: AppColors.warning),
    );
  }
}
