import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../rust/api/sendme.dart';
import '../services/storage_service.dart';
import '../state/log_controller.dart';
import '../state/transfer_controller.dart';
import '../theme/app_theme.dart';
import '../theme/forui_theme.dart';
import '../widgets/common/brand_mark.dart';
import '../widgets/common/status_pill.dart';
import '../widgets/folder_picker_modal.dart';
import 'tabs/logs_tab.dart';
import 'tabs/receive_tab.dart';
import 'tabs/send_tab.dart';

/// The app shell: a plain-language header, three tabs, and every transfer
/// action in one place.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late final FTabControl _tabs = FTabControl.managed(initial: 0);
  late final LogController _logs;
  late final TransferController _transfer;
  final ScrollController _logsScrollController = ScrollController();
  bool _pickingSendFile = false;
  bool _pickingSendFolder = false;
  bool _pickingDestFolder = false;

  @override
  void initState() {
    super.initState();
    _logs = LogController();
    _transfer = TransferController();
    _transfer.onDestinationRequired = _pickDestFolder;
    unawaited(_transfer.initializeDestination());
    _logs.onAppended = _scrollLogsToBottom;
    _logs.start();
  }

  void _scrollLogsToBottom() {
    if (!_logsScrollController.hasClients) return;
    // Measure before the new lines lay out so multi-line batches above 48px
    // still auto-scroll when the user was already near the bottom.
    if (_logsScrollController.position.extentAfter > 48) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logsScrollController.hasClients) return;
      _logsScrollController.jumpTo(
        _logsScrollController.position.maxScrollExtent,
      );
    });
  }

  @override
  void dispose() {
    _logs.onAppended = null;
    _logs.dispose();
    _transfer.onDestinationRequired = null;
    _transfer.dispose();
    _logsScrollController.dispose();
    super.dispose();
  }

  Future<void> _pickSendFiles() async {
    if (_pickingSendFile) return;
    _pickingSendFile = true;
    try {
      final files = await FilePicker.pickFiles();
      final paths = files
          .map((file) => file.path)
          .whereType<String>()
          .where((path) => path.isNotEmpty)
          .toList(growable: false);
      if (paths.isNotEmpty) {
        _transfer.addSendFiles(paths);
      }
    } catch (e) {
      _transfer.reportSendError('Could not open those files: $e');
    } finally {
      _pickingSendFile = false;
    }
  }

  Future<void> _pickSendFolder() async {
    if (_pickingSendFolder) return;
    _pickingSendFolder = true;
    try {
      if (Platform.isAndroid) {
        final hasPermission = await StorageService.checkStoragePermission();
        if (!hasPermission && mounted) {
          final proceed = await _showStoragePermissionDialog();
          if (proceed != true) return;
        }
      }

      if (!mounted) return;
      final selectedPath = await FolderPickerModal.show(
        context,
        initialPath: _transfer.sendItems.isNotEmpty
            ? _transfer.sendItems.last.path
            : null,
      );
      if (selectedPath != null && selectedPath.isNotEmpty) {
        if (selectedPath == '/' || selectedPath == '\\') {
          if (mounted) {
            AppToast.warn(
              context,
              'Pick a specific folder — the whole root cannot be shared.',
            );
          }
          return;
        }

        final selectionGeneration = _transfer.sendSelectionGeneration;
        final stats = await StorageService.inspectFolder(selectedPath);
        if (!mounted ||
            _transfer.sendSelectionGeneration != selectionGeneration) {
          return;
        }
        _transfer.addSendFolder(selectedPath, stats);
      }
    } catch (e) {
      _transfer.reportSendError('Could not read that folder: $e');
    } finally {
      _pickingSendFolder = false;
    }
  }

  Future<void> _pickDestFolder() async {
    if (_pickingDestFolder) return;
    _pickingDestFolder = true;
    try {
      final selectedPath = await FolderPickerModal.show(
        context,
        initialPath: _transfer.destController.text,
      );
      if (selectedPath != null && selectedPath.isNotEmpty) {
        if (selectedPath == '/' || selectedPath == '\\') {
          if (mounted) {
            AppToast.warn(context, 'Pick a specific folder to save into.');
          }
          return;
        }
        if (!mounted) return;
        _transfer.destController.text = selectedPath;
      }
    } catch (e) {
      if (mounted) {
        AppToast.warn(context, 'Could not open the folder list: $e');
      }
    } finally {
      _pickingDestFolder = false;
    }
  }

  Future<bool?> _showStoragePermissionDialog() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Allow all files?', style: AppText.title),
        content: Text(
          'Sendme needs All Files Access to share a whole folder and to save '
          'downloads into Downloads/Sendme.\n\nYou can grant it in settings; '
          'picking a single file works without it.',
          style: AppText.body.copyWith(color: AppColors.muted),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          0,
          AppSpace.lg,
          AppSpace.lg,
        ),
        actions: [
          FButton(
            onPress: () => Navigator.pop(ctx, false),
            variant: FButtonVariant.ghost,
            size: FButtonSizeVariant.sm,
            child: const Text('Not now'),
          ),
          FButton(
            onPress: () {
              Navigator.pop(ctx, true);
              StorageService.requestStoragePermission();
            },
            size: FButtonSizeVariant.sm,
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
  }

  void _showStorageInfoDialog() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Where files are saved', style: AppText.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Downloads keep the sender\'s folder structure. Browse them with '
              'your file manager.',
              style: AppText.body.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpace.lg),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.control),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                _transfer.destController.text.isEmpty
                    ? 'Downloads/Sendme'
                    : _transfer.destController.text,
                style: AppText.numeric.copyWith(fontSize: 12),
              ),
            ),
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          0,
          AppSpace.lg,
          AppSpace.lg,
        ),
        actions: [
          FButton(
            onPress: () => Navigator.pop(context),
            size: FButtonSizeVariant.sm,
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  void _copyLogsToClipboard() {
    final logs = _logs.logs;
    if (logs.isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: logs.join('\n'))));
    AppToast.confirm(context, 'Logs copied');
  }

  void _copyTicket(String text) {
    if (text.isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    AppToast.confirm(context, 'Share code copied');
  }

  void _shareTicket(String text) {
    if (text.isEmpty) return;
    unawaited(
      SharePlus.instance.share(
        ShareParams(text: text, subject: 'Sendme share code'),
      ),
    );
  }

  void _clearLogs() {
    _logs.clear();
    AppToast.confirm(context, 'Logs cleared');
  }

  (String, StatusTone) get _status {
    if (_transfer.isReceiving) return ('Receiving', StatusTone.active);
    if (_transfer.isSending) {
      return switch (_transfer.peerState) {
        SendPeerState.connected => ('Sending', StatusTone.live),
        SendPeerState.finished => ('Ended', StatusTone.idle),
        SendPeerState.waiting => ('Sharing', StatusTone.live),
      };
    }
    if (_transfer.sendError != null || _transfer.receiveError != null) {
      return ('Needs attention', StatusTone.error);
    }
    if (_transfer.receiveComplete) return ('Done', StatusTone.live);
    return ('Idle', StatusTone.idle);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _transfer,
      builder: (context, _) {
        final (statusLabel, tone) = _status;
        return FScaffold(
          // Keep FScaffold outside SafeArea so its background paints behind the
          // status bar, display cutouts, and bottom navigation bar instead of
          // exposing an unpainted black window strip.
          header: SafeArea(
            bottom: false,
            child: _DashboardHeader(label: statusLabel, tone: tone),
          ),
          childPad: false,
          child: SafeArea(
            top: false,
            child: FTabs(
              control: _tabs,
              expands: true,
              children: [
                FTabEntry(
                  label: const Text('Send'),
                  child: _TabViewport(
                    child: SendTab(
                      sendItems: _transfer.sendItems,
                      isSending: _transfer.isSending,
                      isImporting: _transfer.isImporting,
                      sendTicket: _transfer.sendTicket,
                      sendStatus: _transfer.sendStatus,
                      sendProgress: _transfer.sendProgress,
                      sendError: _transfer.sendError,
                      peerState: _transfer.peerState,
                      onPickFiles: _pickSendFiles,
                      onPickFolder: _pickSendFolder,
                      onRemoveItem: _transfer.removeSendItem,
                      onClearSelection: _transfer.clearSendSelection,
                      onStartSharing: _transfer.startSharing,
                      onStopSharing: _transfer.stopSharing,
                      onCopyTicket: _copyTicket,
                      onShareTicket: _shareTicket,
                      onRetryFileSizes: _transfer.retrySendFileSizes,
                    ),
                  ),
                ),
                FTabEntry(
                  label: const Text('Receive'),
                  child: _TabViewport(
                    child: ReceiveTab(
                      ticketController: _transfer.ticketController,
                      destController: _transfer.destController,
                      isReceiving: _transfer.isReceiving,
                      receiveStatus: _transfer.receiveStatus,
                      receiveProgress: _transfer.receiveProgress,
                      receiveSpeed: _transfer.receiveSpeed,
                      elapsedTime: _transfer.elapsedTime,
                      receiveError: _transfer.receiveError,
                      receiveComplete: _transfer.receiveComplete,
                      receivedFiles: _transfer.receivedFiles,
                      receivedDestination: _transfer.receivedDestination,
                      onReceiveAnother: _transfer.dismissReceiveResult,
                      onPickDestFolder: _pickDestFolder,
                      onShowStorageInfo: _showStorageInfoDialog,
                      onStartDownloading: _transfer.startDownloading,
                      onCancelDownloading: _transfer.cancelDownloading,
                    ),
                  ),
                ),
                FTabEntry(
                  label: const Text('Logs'),
                  child: _TabViewport(
                    child: ListenableBuilder(
                      listenable: _logs,
                      builder: (context, _) => LogsTab(
                        logs: _logs.logs,
                        scrollController: _logsScrollController,
                        onCopyLogs: _copyLogsToClipboard,
                        onClearLogs: _clearLogs,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Keeps the reading column comfortable on tablets and wide windows instead of
/// stretching a phone layout edge to edge.
class _TabViewport extends StatelessWidget {
  const _TabViewport({required this.child});

  final Widget child;

  static const double maxWidth = 640;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= maxWidth) return child;
        return Center(
          child: Container(
            width: maxWidth,
            height: constraints.maxHeight,
            decoration: const BoxDecoration(
              border: Border.symmetric(
                vertical: BorderSide(color: AppColors.border),
              ),
            ),
            child: child,
          ),
        );
      },
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({required this.label, required this.tone});

  final String label;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.lg,
        AppSpace.xl,
        AppSpace.sm,
      ),
      child: Row(
        children: [
          const BrandMark(size: 36),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Sendme', style: AppText.title.copyWith(fontSize: 18)),
                const SizedBox(height: 1),
                Text(
                  'Device to device, no account',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.small.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          StatusPill(label: label, tone: tone),
        ],
      ),
    );
  }
}
