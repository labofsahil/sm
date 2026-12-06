import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// The empty view used by every list in the app: what is missing, and the next
/// thing to do about it.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.xxl,
        vertical: AppSpace.huge,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.border),
            ),
            child: Icon(icon, size: 24, color: AppColors.muted),
          ),
          const SizedBox(height: AppSpace.lg),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppText.bodyStrong.copyWith(fontSize: 16),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            body,
            textAlign: TextAlign.center,
            style: AppText.small,
          ),
          if (action != null) ...[
            const SizedBox(height: AppSpace.lg),
            action!,
          ],
        ],
      ),
    );
  }
}

/// A bordered paper card. Used for grouped content instead of drop shadows.
class PaperCard extends StatelessWidget {
  const PaperCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.lg),
    this.background = AppColors.bg,
    this.borderColor = AppColors.border,
    this.semanticLabel,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color background;
  final Color borderColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: borderColor),
      ),
      child: child,
    );

    if (semanticLabel == null) return card;
    return Semantics(
      label: semanticLabel,
      container: true,
      child: card,
    );
  }
}

/// A section heading with an optional trailing action, used above grouped
/// lists inside a tab.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.caption,
  });

  final String title;
  final Widget? trailing;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title.toUpperCase(), style: AppText.eyebrow),
              if (caption != null) ...[
                const SizedBox(height: 2),
                Text(caption!, style: AppText.small),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// A 44 px icon action with a tooltip and a screen-reader label.
class QuietIconAction extends StatelessWidget {
  const QuietIconAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPress,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPress;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        enabled: enabled,
        child: FButton.icon(
          onPress: enabled ? onPress : null,
          variant: FButtonVariant.ghost,
          size: FButtonSizeVariant.sm,
          child: Icon(icon, size: 18, color: enabled ? AppColors.muted : AppColors.faint),
        ),
      ),
    );
  }
}
