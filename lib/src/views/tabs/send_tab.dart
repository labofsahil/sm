import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../rust/api/sendme.dart';
import '../../services/storage_service.dart';
import '../../state/transfer_controller.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/code_plate.dart';
import '../../widgets/common/step_intro.dart';
import '../../widgets/common/surfaces.dart';
import '../../widgets/qr_dialog.dart';

/// Step 1: choose one or more files/folders to send. Step 2: show the code and
/// let the bytes land.
class SendTab extends StatelessWidget {
  const SendTab({
    super.key,
    required this.sendItems,
    required this.isSending,
    required this.isImporting,
    required this.sendTicket,
    required this.sendStatus,
    required this.sendProgress,
    required this.sendError,
    this.peerState = SendPeerState.waiting,
    required this.onPickFiles,
    required this.onPickFolder,
    required this.onRemoveItem,
    required this.onClearSelection,
    required this.onStartSharing,
    required this.onStopSharing,
    required this.onCopyTicket,
    required this.onShareTicket,
    this.onRetryFileSizes,
  });

  final List<SendSelectionItem> sendItems;
  final bool isSending;
  final bool isImporting;
  final String? sendTicket;
  final String sendStatus;
  final double sendProgress;
  final String? sendError;
  final SendPeerState peerState;
  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;
  final void Function(String path) onRemoveItem;
  final VoidCallback onClearSelection;
  final VoidCallback onStartSharing;
  final VoidCallback onStopSharing;
  final void Function(String ticket) onCopyTicket;
  final void Function(String ticket) onShareTicket;
  final VoidCallback? onRetryFileSizes;

  bool get _hasUnknownFileSize =>
      sendItems.any((item) => !item.isFolder && item.sizeBytes == null);

  int get _totalFiles => sendItems.fold<int>(
    0,
    (sum, item) => sum + (item.isFolder ? (item.fileCount ?? 0) : 1),
  );

  int get _totalKnownBytes =>
      sendItems.fold<int>(0, (sum, item) => sum + (item.sizeBytes ?? 0));

  bool get _allFolders =>
      sendItems.isNotEmpty && sendItems.every((item) => item.isFolder);

  String _itemDetail(SendSelectionItem item) {
    if (item.isFolder) {
      final count = item.fileCount ?? 0;
      final label = count == 1 ? '1 file' : '$count files';
      return '$label · ${StorageService.formatBytes(item.sizeBytes ?? 0)}';
    }
    if (item.sizeBytes != null) {
      return StorageService.formatBytes(item.sizeBytes);
    }
    return 'File';
  }

  String? get _summaryTitle {
    if (sendItems.isEmpty) return null;
    if (sendItems.length == 1) return sendItems.first.name;
    final hasFolders = sendItems.any((item) => item.isFolder);
    if (!hasFolders) return '${sendItems.length} files selected';
    return '${sendItems.length} items selected';
  }

  String get _summaryDetail {
    if (sendItems.isEmpty) return '';
    if (sendItems.length == 1) return _itemDetail(sendItems.first);
    final fileCount = _totalFiles;
    final fileLabel = fileCount == 1 ? '1 file' : '$fileCount files';
    final totalBytes = _totalKnownBytes;
    if (_hasUnknownFileSize && totalBytes == 0) {
      return fileLabel;
    }
    final sizeLabel = StorageService.formatBytes(totalBytes);
    return '$fileLabel · $sizeLabel';
  }

  String? get _qrLabel {
    if (sendItems.isEmpty) return null;
    if (sendItems.length == 1) return sendItems.first.name;
    final hasFolders = sendItems.any((item) => item.isFolder);
    return hasFolders
        ? '${sendItems.length} items'
        : '${sendItems.length} files';
  }

  IconData get _summaryIcon {
    if (sendItems.length > 1) return FLucideIcons.files;
    if (_allFolders) return FLucideIcons.folder;
    return FLucideIcons.fileText;
  }

  @override
  Widget build(BuildContext context) {
    final retryFileSizes = onRetryFileSizes;
    if (_hasUnknownFileSize && retryFileSizes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) retryFileSizes();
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
              : 'Pick files, then show the code.',
          body: isSending
              ? 'The transfer starts on its own once the other phone joins. '
                    'Keep this screen open until it finishes.'
              : 'Choose one or more files or folders and the app prints a '
                    'code the other phone scans. No account and no upload.',
        ),
        const SizedBox(height: AppSpace.xxl),
        if (isSending) ..._active(context) else ..._chooser(context),
      ],
    );
  }

  List<Widget> _chooser(BuildContext context) {
    final hasSelection = sendItems.isNotEmpty;
    return [
      if (!hasSelection)
        PaperCard(
          semanticLabel: 'Choose files or a folder to share',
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
                'Send one or more files, or mix in whole folders.',
                textAlign: TextAlign.center,
                style: AppText.small,
              ),
              const SizedBox(height: AppSpace.xl),
              SizedBox(
                height: 50,
                child: FButton(
                  onPress: isImporting ? null : onPickFiles,
                  child: const Text('Choose files'),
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
                    child: Icon(_summaryIcon, size: 20, color: AppColors.text),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _summaryTitle ?? 'Files',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.bodyStrong,
                        ),
                        const SizedBox(height: 3),
                        Text(_summaryDetail, style: AppText.small),
                      ],
                    ),
                  ),
                ],
              ),
              if (sendItems.length > 1) ...[
                const SizedBox(height: AppSpace.md),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: AppSpace.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: sendItems.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final item = sendItems[index];
                      return _SelectedItemRow(
                        item: item,
                        detail: _itemDetail(item),
                        onRemove: () => onRemoveItem(item.path),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: AppSpace.md),
              Wrap(
                spacing: AppSpace.xs,
                runSpacing: AppSpace.xs,
                children: [
                  _QuietAction(
                    icon: FLucideIcons.filePlus,
                    label: 'Add files',
                    onPress: onPickFiles,
                  ),
                  _QuietAction(
                    icon: FLucideIcons.folderPlus,
                    label: 'Add folder',
                    onPress: onPickFolder,
                  ),
                  _QuietAction(
                    icon: FLucideIcons.x,
                    label: sendItems.length == 1 ? 'Clear' : 'Clear all',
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
    final title = _summaryTitle;
    return [
      ShareCodePlate(
        ticket: hasTicket ? ticket : 'Waiting for the share code…',
        peerState: peerState,
        onCopy: hasTicket ? () => onCopyTicket(ticket) : null,
        onShare: hasTicket ? () => onShareTicket(ticket) : null,
        onQr: hasTicket
            ? () => QrDialog.show(context, ticket: ticket, fileName: _qrLabel)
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
            if (title != null) ...[
              const SizedBox(height: AppSpace.md),
              Row(
                children: [
                  Icon(_summaryIcon, size: 14, color: AppColors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      sendItems.length == 1
                          ? '$title · $_summaryDetail'
                          : _summaryDetail,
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

class _SelectedItemRow extends StatelessWidget {
  const _SelectedItemRow({
    required this.item,
    required this.detail,
    required this.onRemove,
  });

  final SendSelectionItem item;
  final String detail;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          item.isFolder ? FLucideIcons.folder : FLucideIcons.fileText,
          size: 16,
          color: item.isFolder ? AppColors.accent : AppColors.muted,
        ),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.label.copyWith(fontSize: 13),
              ),
              Text(detail, style: AppText.small.copyWith(fontSize: 12)),
            ],
          ),
        ),
        Tooltip(
          message: 'Remove ${item.name}',
          child: Semantics(
            button: true,
            label: 'Remove ${item.name}',
            excludeSemantics: true,
            onTap: onRemove,
            child: InkWell(
              onTap: onRemove,
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(FLucideIcons.x, size: 15, color: AppColors.muted),
              ),
            ),
          ),
        ),
      ],
    );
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
