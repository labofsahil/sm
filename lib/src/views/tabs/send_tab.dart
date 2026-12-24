import 'dart:io';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api/sendme.dart';
import '../../services/storage_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/code_plate.dart';
import '../../widgets/common/step_intro.dart';
import '../../widgets/common/surfaces.dart';
import '../../widgets/qr_dialog.dart';

/// Step 1: choose what to send. Step 2: show the code and let the bytes land.
class SendTab extends StatelessWidget {
  const SendTab({
    super.key,
    required this.sendPath,
    this.fileSizeBytes,
    required this.folderStats,
    required this.isSending,
    required this.isImporting,
    required this.sendTicket,
    required this.sendStatus,
    required this.sendProgress,
    required this.sendError,
    this.peerState = SendPeerState.waiting,
    required this.onPickFile,
    required this.onPickFolder,
    required this.onClearSelection,
    required this.onStartSharing,
    required this.onStopSharing,
    required this.onCopyTicket,
    required this.onShareTicket,
    this.onRetryFileSize,
  });

  final String? sendPath;
  final int? fileSizeBytes;
  final FolderStats? folderStats;
  final bool isSending;
  final bool isImporting;
  final String? sendTicket;
  final String sendStatus;
  final double sendProgress;
  final String? sendError;
  final SendPeerState peerState;
  final VoidCallback onPickFile;
  final VoidCallback onPickFolder;
  final VoidCallback onClearSelection;
  final VoidCallback onStartSharing;
  final VoidCallback onStopSharing;
  final void Function(String ticket) onCopyTicket;
  final void Function(String ticket) onShareTicket;
  final VoidCallback? onRetryFileSize;

  String? get _name {
    final path = sendPath;
    if (path == null) return null;
    final trimmed = path.endsWith(Platform.pathSeparator)
        ? path.substring(0, path.length - 1)
        : path;
    final segments = trimmed.split(Platform.pathSeparator);
    return segments.isEmpty ? trimmed : segments.last;
  }

  String get _detail {
    if (folderStats != null) {
      final stats = folderStats!;
      final files = stats.fileCount == 1
          ? '1 file'
          : '${stats.fileCount} files';
      return '$files · ${StorageService.formatBytes(stats.totalBytes)}';
    }
    if (fileSizeBytes != null) {
      return StorageService.formatBytes(fileSizeBytes);
    }
    return 'File';
  }

  @override
  Widget build(BuildContext context) {
    final retryFileSize = onRetryFileSize;
    if (sendPath != null &&
        folderStats == null &&
        fileSizeBytes == null &&
        retryFileSize != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) retryFileSize();
      });
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xxl,
        AppSpace.xl,
        AppSpace.huge,
      ),
      children: [
        StepIntro(
          eyebrow: isSending ? 'Send · Step 2 of 2' : 'Send · Step 1 of 2',
          headline: isSending
              ? 'Show this code to the other phone.'
              : 'Pick the file, then show the code.',
          body: isSending
              ? 'The transfer starts on its own once the other phone joins. '
                    'Keep this screen open until it finishes.'
              : 'Choose what to send and the app prints a short code the other '
                    'phone scans. No account and no upload.',
        ),
        const SizedBox(height: AppSpace.xxl),
        if (isSending) ..._active(context) else ..._chooser(context),
      ],
    );
  }

  List<Widget> _chooser(BuildContext context) {
    final hasSelection = sendPath != null;
    return [
      if (!hasSelection)
        PaperCard(
          semanticLabel: 'Choose a file or folder to share',
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.xl,
            vertical: AppSpace.xxl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: AppColors.accentSoft,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: const Icon(
                    FLucideIcons.upload,
                    size: 24,
                    color: AppColors.accent,
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.lg),
              Text(
                'Nothing chosen yet',
                textAlign: TextAlign.center,
                style: AppText.bodyStrong.copyWith(fontSize: 16),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                'Send one file, or a whole folder with everything inside it.',
                textAlign: TextAlign.center,
                style: AppText.small,
              ),
              const SizedBox(height: AppSpace.xl),
              SizedBox(
                height: 50,
                child: FButton(
                  onPress: isImporting ? null : onPickFile,
                  child: const Text('Choose a file'),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              SizedBox(
                height: 48,
                child: FButton(
                  onPress: isImporting ? null : onPickFolder,
                  variant: FButtonVariant.outline,
                  child: const Text('Pick a folder'),
                ),
              ),
              if (isImporting) ...[
                const SizedBox(height: AppSpace.md),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: FCircularProgress(),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Text('Reading the folder…', style: AppText.small),
                  ],
                ),
              ],
            ],
          ),
        )
      else ...[
        PaperCard(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Icon(
                      folderStats != null
                          ? FLucideIcons.folder
                          : FLucideIcons.fileText,
                      size: 20,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _name ?? 'File',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.bodyStrong,
                        ),
                        const SizedBox(height: 3),
                        Text(_detail, style: AppText.small),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              Row(
                children: [
                  _QuietAction(
                    icon: FLucideIcons.refreshCw,
                    label: 'Change',
                    onPress: folderStats != null ? onPickFolder : onPickFile,
                  ),
                  const SizedBox(width: AppSpace.xs),
                  _QuietAction(
                    icon: FLucideIcons.x,
                    label: 'Clear',
                    onPress: onClearSelection,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.xl),
        SizedBox(
          height: 52,
          child: FButton(
            onPress: onStartSharing,
            child: const Text('Show code'),
          ),
        ),
      ],
      if (sendError != null) ...[
        const SizedBox(height: AppSpace.lg),
        FAlert(
          title: Text(sendError!),
          subtitle: const Text('Check the selection and try again.'),
          variant: FAlertVariant.destructive,
          icon: const Icon(FLucideIcons.triangleAlert, size: 18),
        ),
      ],
      const SizedBox(height: AppSpace.xxl),
      const InfoNote(
        icon: FLucideIcons.wifi,
        text:
            'Both phones on the same Wi-Fi finish fastest. Nothing is '
            'uploaded to a server.',
      ),
    ];
  }

  List<Widget> _active(BuildContext context) {
    final ticket = sendTicket ?? '';
    final hasTicket = ticket.isNotEmpty;
    final name = _name;
    return [
      ShareCodePlate(
        ticket: hasTicket ? ticket : 'Waiting for the share code…',
        peerState: peerState,
        onCopy: hasTicket ? () => onCopyTicket(ticket) : null,
        onShare: hasTicket ? () => onShareTicket(ticket) : null,
        onQr: hasTicket
            ? () => QrDialog.show(context, ticket: ticket, fileName: name)
            : null,
      ),
      const SizedBox(height: AppSpace.lg),
      PaperCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    sendStatus.isEmpty
                        ? 'Waiting for the other phone'
                        : sendStatus,
                    style: AppText.bodyStrong,
                  ),
                ),
                if (sendProgress > 0 && sendProgress < 1)
                  Text(
                    '${(sendProgress * 100).clamp(0, 100).round()}%',
                    style: AppText.numeric.copyWith(color: AppColors.muted),
                  ),
              ],
            ),
            if (sendProgress > 0 && sendProgress < 1) ...[
              const SizedBox(height: AppSpace.md),
              FDeterminateProgress(
                value: sendProgress.clamp(0, 1),
                semanticsLabel: 'Transfer progress',
              ),
            ],
            if (name != null) ...[
              const SizedBox(height: AppSpace.md),
              Row(
                children: [
                  Icon(
                    folderStats != null
                        ? FLucideIcons.folder
                        : FLucideIcons.fileText,
                    size: 14,
                    color: AppColors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$name · $_detail',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.small,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: AppSpace.lg),
      SizedBox(
        height: 48,
        child: FButton(
          onPress: onStopSharing,
          variant: FButtonVariant.outline,
          child: const Text('Stop sharing'),
        ),
      ),
      const SizedBox(height: AppSpace.xxl),
      const InfoNote(
        icon: FLucideIcons.lock,
        text:
            'The code works only while this screen is open. Closing it ends '
            'the share.',
      ),
    ];
  }
}

class _QuietAction extends StatelessWidget {
  const _QuietAction({
    required this.icon,
    required this.label,
    required this.onPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPress,
      child: Material(
        color: const Color(0x00000000),
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: InkWell(
          onTap: onPress,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: AppColors.accent),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: AppText.label.copyWith(color: AppColors.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
