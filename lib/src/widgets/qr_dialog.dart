import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../theme/app_theme.dart';
import '../theme/forui_theme.dart';
import 'common/surfaces.dart';

/// The scan-or-copy dialog for the share code.
class QrDialog extends StatelessWidget {
  const QrDialog({
    super.key,
    required this.ticket,
    this.fileName,
    this.onDismiss,
  });

  final String ticket;
  final String? fileName;
  final VoidCallback? onDismiss;

  static Future<void> show(
    BuildContext context, {
    required String ticket,
    String? fileName,
  }) {
    return showFDialog<void>(
      context: context,
      builder: (context, style, animation) => FDialog(
        animation: animation,
        builder: (context, style) => QrDialog(
          ticket: ticket,
          fileName: fileName,
          onDismiss: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  void _copy(BuildContext context) {
    unawaited(Clipboard.setData(ClipboardData(text: ticket)));
    AppToast.confirm(context, 'Share code copied');
  }

  void _share() {
    unawaited(
      SharePlus.instance.share(
        ShareParams(text: ticket, subject: 'Sendme share code'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: const Icon(
                  FLucideIcons.qrCode,
                  size: 18,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Scan to connect', style: AppText.title),
                    const SizedBox(height: 2),
                    Text(
                      fileName?.isNotEmpty == true
                          ? 'Sharing · $fileName'
                          : 'The other phone scans this',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.small,
                    ),
                  ],
                ),
              ),
              if (onDismiss != null)
                QuietIconAction(
                  icon: FLucideIcons.x,
                  label: 'Close',
                  onPress: onDismiss!,
                ),
            ],
          ),
          const SizedBox(height: AppSpace.xl),
          Center(
            child: Container(
              padding: const EdgeInsets.all(AppSpace.lg),
              decoration: BoxDecoration(
                color: AppColors.bg,
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.border),
              ),
              child: QrImageView(
                data: ticket,
                version: QrVersions.auto,
                errorCorrectionLevel: QrErrorCorrectLevel.L,
                size: 196,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: AppColors.plate,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: AppColors.plate,
                ),
                errorStateBuilder: (context, error) => SizedBox(
                  width: 196,
                  height: 196,
                  child: Center(
                    child: Text(
                      'Code is too long for a QR image. Use Copy code or Share instead.',
                      textAlign: TextAlign.center,
                      style: AppText.small,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.md,
            ),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(color: AppColors.border),
            ),
            child: Text(
              ticket,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.numeric.copyWith(fontSize: 11, height: 1.5),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(
                child: FButton(
                  onPress: () => _copy(context),
                  variant: FButtonVariant.outline,
                  child: const Text('Copy code'),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: FButton(onPress: _share, child: const Text('Share')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
