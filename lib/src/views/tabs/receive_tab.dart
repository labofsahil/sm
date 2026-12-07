import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../widgets/common/step_intro.dart';
import '../../widgets/common/surfaces.dart';

/// Step 1: paste the code and choose where the bytes land. Step 2: watch them
/// arrive.
class ReceiveTab extends StatelessWidget {
  const ReceiveTab({
    super.key,
    required this.ticketController,
    required this.destController,
    required this.isReceiving,
    required this.receiveStatus,
    required this.receiveProgress,
    this.receiveSpeed,
    this.elapsedTime,
    required this.receiveError,
    required this.onPickDestFolder,
    required this.onShowStorageInfo,
    required this.onStartDownloading,
    required this.onCancelDownloading,
  });

  final TextEditingController ticketController;
  final TextEditingController destController;
  final bool isReceiving;
  final String receiveStatus;
  final double receiveProgress;
  final String? receiveSpeed;
  final String? elapsedTime;
  final String? receiveError;
  final VoidCallback onPickDestFolder;
  final VoidCallback onShowStorageInfo;
  final VoidCallback onStartDownloading;
  final VoidCallback onCancelDownloading;

  Future<void> _pasteTicket(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!context.mounted) return;
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    HapticFeedback.selectionClick();
    ticketController.text = text;
    ticketController.selection = TextSelection.collapsed(offset: text.length);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xxl,
        AppSpace.xl,
        AppSpace.huge,
      ),
      children: [
        StepIntro(
          eyebrow: isReceiving
              ? 'Receive · Step 2 of 2'
              : 'Receive · Step 1 of 2',
          headline: isReceiving
              ? 'Saving the files to this phone.'
              : 'Paste the code the other phone shows.',
          body: isReceiving
              ? 'Leave the app open. Downloads are written straight into the '
                    'folder below.'
              : 'The sender reads out or shows a share code. Paste it here, '
                    'pick a folder, and the files come across directly.',
        ),
        const SizedBox(height: AppSpace.xxl),
        if (isReceiving) ..._active() else ..._form(context),
      ],
    );
  }

  List<Widget> _form(BuildContext context) {
    return [
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: ticketController,
        builder: (context, value, _) {
          final hasText = value.text.trim().isNotEmpty;
          return FTextField(
            control: FTextFieldControl.managed(controller: ticketController),
            label: const Text('Share code'),
            hint: 'nodeticket1…',
            description: const Text(
              'Long codes are fine — paste the whole thing.',
            ),
            error: receiveError == null ? null : Text(receiveError!),
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            minLines: 1,
            maxLines: 3,
            clearable: (_) => false,
            suffixBuilder: (context, style, variants) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasText)
                  _FieldAction(
                    icon: FLucideIcons.x,
                    label: 'Clear code',
                    onPress: ticketController.clear,
                  ),
                _FieldAction(
                  icon: FLucideIcons.clipboardPaste,
                  label: 'Paste code',
                  onPress: () => _pasteTicket(context),
                ),
              ],
            ),
          );
        },
      ),
      const SizedBox(height: AppSpace.xl),
      FTextField(
        control: FTextFieldControl.managed(controller: destController),
        label: const Text('Save to'),
        description: const Text('Files are saved in a new subfolder here.'),
        keyboardType: TextInputType.text,
        readOnly: true,
        clearable: (_) => false,
        suffixBuilder: (context, style, variants) => _FieldAction(
          icon: FLucideIcons.folderOpen,
          label: 'Change folder',
          onPress: onPickDestFolder,
        ),
      ),
      const SizedBox(height: AppSpace.sm),
      Align(
        alignment: Alignment.centerLeft,
        child: _TextAction(
          icon: FLucideIcons.hardDrive,
          label: 'Storage and permissions',
          onPress: onShowStorageInfo,
        ),
      ),
      const SizedBox(height: AppSpace.xl),
      SizedBox(
        height: 52,
        child: FButton(
          onPress: onStartDownloading,
          child: const Text('Download'),
        ),
      ),
      const SizedBox(height: AppSpace.xxl),
      const InfoNote(
        icon: FLucideIcons.lock,
        text:
            'The code proves the sender is who they say. Files never touch a '
            'server on the way.',
      ),
    ];
  }

  List<Widget> _active() {
    return [
      PaperCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    receiveStatus.isEmpty ? 'Connecting' : receiveStatus,
                    style: AppText.bodyStrong,
                  ),
                ),
                Text(
                  '${(receiveProgress * 100).clamp(0, 100).round()}%',
                  style: AppText.numeric.copyWith(color: AppColors.muted),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            FDeterminateProgress(
              value: receiveProgress.clamp(0, 1),
              semanticsLabel: 'Download progress',
            ),
            const SizedBox(height: AppSpace.lg),
            Row(
              children: [
                _Stat(label: 'Speed', value: receiveSpeed ?? '—'),
                const SizedBox(width: AppSpace.xxl),
                _Stat(label: 'Elapsed', value: elapsedTime ?? '0s'),
              ],
            ),
            const SizedBox(height: AppSpace.lg),
            Row(
              children: [
                const Icon(
                  FLucideIcons.folderOpen,
                  size: 14,
                  color: AppColors.muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    destController.text.isEmpty
                        ? 'Download folder'
                        : destController.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.small,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpace.lg),
      SizedBox(
        height: 48,
        child: FButton(
          onPress: onCancelDownloading,
          variant: FButtonVariant.outline,
          child: const Text('Cancel'),
        ),
      ),
      const SizedBox(height: AppSpace.xxl),
      const InfoNote(
        icon: FLucideIcons.wifi,
        text:
            'Keep both phones on the same network and this screen open until '
            'the transfer finishes.',
      ),
    ];
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: AppText.eyebrow.copyWith(
            color: AppColors.muted,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 2),
        Text(value, style: AppText.numeric.copyWith(color: AppColors.ink)),
      ],
    );
  }
}

class _FieldAction extends StatelessWidget {
  const _FieldAction({
    required this.icon,
    required this.label,
    required this.onPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onPress,
        child: InkWell(
          onTap: onPress,
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 18, color: AppColors.muted),
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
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
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: AppColors.muted),
                const SizedBox(width: 6),
                Text(label, style: AppText.small),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
