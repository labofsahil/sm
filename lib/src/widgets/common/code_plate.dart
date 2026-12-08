import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api/sendme.dart';
import '../../theme/app_theme.dart';

/// The share code, presented as the artifact it is: a dark plate on paper with
/// a live marker, the code itself in mono, and one clear way to move it to the
/// other phone.
class ShareCodePlate extends StatelessWidget {
  const ShareCodePlate({
    super.key,
    required this.ticket,
    required this.onCopy,
    required this.onShare,
    required this.onQr,
    this.peerState = SendPeerState.waiting,
  });

  final String ticket;

  /// Live state of the session the code belongs to, shown on the plate marker.
  final SendPeerState peerState;

  /// Null while the share code is still being prepared: the action is then
  /// shown disabled instead of acting on an empty ticket.
  final VoidCallback? onCopy;
  final VoidCallback? onShare;
  final VoidCallback? onQr;

  @override
  Widget build(BuildContext context) {
    // A whole ticket is five mono lines on a phone, so the code box grows with
    // the screen instead of clipping its last line; only very long codes scroll.
    final maxCodeHeight = (MediaQuery.sizeOf(context).height * 0.24).clamp(
      96.0,
      240.0,
    );
    return Container(
      decoration: BoxDecoration(
        color: AppColors.plate,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.lg,
        AppSpace.xl,
        AppSpace.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'SHARE CODE',
                  style: AppText.eyebrow.copyWith(color: AppColors.plateMuted),
                ),
              ),
              _LiveMarker(state: peerState),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Semantics(
            label:
                'Share code. ${ticket.length} characters. Use copy, share '
                'or the QR code to send it to the other phone.',
            excludeSemantics: true,
            child: Container(
              constraints: BoxConstraints(maxHeight: maxCodeHeight),
              child: SingleChildScrollView(
                child: SelectableText(
                  ticket,
                  style: AppText.code.copyWith(fontSize: 13, height: 1.6),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          Container(
            height: 1,
            color: AppColors.plateText.withValues(alpha: 0.12),
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(
                child: _PlateButton(
                  icon: FLucideIcons.copy,
                  label: 'Copy code',
                  primary: true,
                  onPress: onCopy,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              _PlateIconButton(
                icon: FLucideIcons.share2,
                label: 'Share code',
                onPress: onShare,
              ),
              const SizedBox(width: AppSpace.sm),
              _PlateIconButton(
                icon: FLucideIcons.qrCode,
                label: 'Show QR code',
                onPress: onQr,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveMarker extends StatelessWidget {
  const _LiveMarker({required this.state});

  final SendPeerState state;

  @override
  Widget build(BuildContext context) {
    final (label, dot, text) = switch (state) {
      SendPeerState.waiting => (
        'Waiting',
        const Color(0xFFF2C744),
        const Color(0xFFF6DF9B),
      ),
      SendPeerState.connected => (
        'Sending',
        const Color(0xFF3DD68C),
        const Color(0xFF8FE3B8),
      ),
      // Neutral, not green: a closed connection does not prove the other
      // phone kept the files.
      SendPeerState.finished => (
        'Ended',
        const Color(0xFF8C9AA8),
        const Color(0xFFC3CCD6),
      ),
    };
    return Semantics(
      liveRegion: true,
      label: 'Share status: $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: dot.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: AppText.label.copyWith(color: text, letterSpacing: 0.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlateButton extends StatelessWidget {
  const _PlateButton({
    required this.icon,
    required this.label,
    required this.onPress,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPress;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? const Color(0xFFFFFFFF) : AppColors.plateText;
    final content = Material(
      color: primary ? AppColors.accent : const Color(0x00000000),
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        onTap: onPress,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: Container(
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.control),
            border: primary
                ? null
                : Border.all(
                    color: AppColors.plateText.withValues(alpha: 0.22),
                  ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: AppSpace.sm),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: fg, fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPress,
      child: Opacity(opacity: onPress == null ? 0.45 : 1, child: content),
    );
  }
}

class _PlateIconButton extends StatelessWidget {
  const _PlateIconButton({
    required this.icon,
    required this.label,
    required this.onPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onPress,
        child: Opacity(
          opacity: onPress == null ? 0.45 : 1,
          child: Material(
            color: const Color(0x00000000),
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: InkWell(
              onTap: onPress,
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  border: Border.all(
                    color: AppColors.plateText.withValues(alpha: 0.22),
                  ),
                ),
                child: Icon(icon, size: 18, color: AppColors.plateText),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
