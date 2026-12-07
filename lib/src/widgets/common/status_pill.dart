import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

enum StatusTone { idle, active, live, error }

/// A single state word with a dot, used in the header so the app always says
/// whether it is idle, sharing or receiving.
class StatusPill extends StatefulWidget {
  const StatusPill({super.key, required this.label, required this.tone});

  final String label;
  final StatusTone tone;

  @override
  State<StatusPill> createState() => _StatusPillState();
}

class _StatusPillState extends State<StatusPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  bool get _animating => widget.tone == StatusTone.active;

  void _sync() {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_animating && !reduceMotion) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 1;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  (Color, Color) get _colors => switch (widget.tone) {
    StatusTone.idle => (AppColors.muted, AppColors.surface),
    StatusTone.active => (AppColors.accent, AppColors.accentSoft),
    StatusTone.live => (AppColors.success, AppColors.successSoft),
    StatusTone.error => (AppColors.danger, AppColors.dangerSoft),
  };

  @override
  Widget build(BuildContext context) {
    final (dot, background) = _colors;
    return Semantics(
      label: 'Status: ${widget.label}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: dot.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: _pulse.drive(Tween(begin: 0.35, end: 1.0)),
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              widget.label,
              style: AppText.label.copyWith(
                fontSize: 12,
                color: dot,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
