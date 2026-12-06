import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// The step marker, headline and one-sentence explanation that opens each
/// screen. Left aligned so the eye lands on the action below it.
class StepIntro extends StatelessWidget {
  const StepIntro({
    super.key,
    required this.eyebrow,
    required this.headline,
    required this.body,
  });

  final String eyebrow;
  final String headline;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(eyebrow.toUpperCase(), style: AppText.eyebrow),
        const SizedBox(height: AppSpace.md),
        Semantics(
          header: true,
          child: Text(headline, style: AppText.hero),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(body, style: AppText.body.copyWith(color: AppColors.muted)),
      ],
    );
  }
}

/// A quiet, full-width note under an action: an icon and one line of plain
/// language. Used for "no account needed" and recovery hints.
class InfoNote extends StatelessWidget {
  const InfoNote({
    super.key,
    required this.icon,
    required this.text,
    this.tone = InfoTone.neutral,
  });

  final IconData icon;
  final String text;
  final InfoTone tone;

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg) = switch (tone) {
      InfoTone.neutral => (AppColors.muted, AppColors.surface),
      InfoTone.accent => (AppColors.accent, AppColors.accentSoft),
      InfoTone.success => (AppColors.success, AppColors.successSoft),
      InfoTone.warning => (AppColors.warning, AppColors.warningSoft),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.md,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: fg),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              text,
              style: AppText.small.copyWith(color: fg, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

enum InfoTone { neutral, accent, success, warning }
