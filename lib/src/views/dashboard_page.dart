import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';

import '../state/history_controller.dart';
import '../state/log_controller.dart';
import '../state/transfer_controller.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common/pulse_dot.dart';
import '../widgets/folder_picker_modal.dart';
import 'tabs/history_tab.dart';
import 'tabs/logs_tab.dart';
import 'tabs/receive_tab.dart';
import 'tabs/send_tab.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late final HistoryController _history;
  late final LogController _logs;
  late final TransferController _transfer;
  final ScrollController _logsScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _history = HistoryController();
    _logs = LogController();
    _transfer = TransferController(history: _history);
    _transfer.onDestinationRequired = _pickDestFolder;
    unawaited(_history.load());
    unawaited(_transfer.initializeDestination());
    _logs.onAppended = _scrollLogsToBottom;
    _logs.start();
  }

  void _scrollLogsToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logsScrollController.hasClients) {
        _logsScrollController.jumpTo(
          _logsScrollController.position.maxScrollExtent,
        );
      }
    });
  }

  @override
  void dispose() {
    _logs.dispose();
    _transfer.onDestinationRequired = null;
    _transfer.dispose();
    _history.dispose();
    _logsScrollController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _pickSendFile() async {
    try {
      final file = await FilePicker.pickFile();
      final path = file?.path;
      if (path != null) {
        _transfer.selectSendFile(path);
      }
    } catch (e) {
      _transfer.reportSendError('Error picking file: $e');
    }
  }

  Future<void> _pickSendFolder() async {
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
        initialPath: _transfer.sendPath,
      );
      if (selectedPath != null && selectedPath.isNotEmpty) {
        if (selectedPath == '/' || selectedPath == '\\') {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Cannot share root directory. Please select a specific folder.',
                ),
              ),
            );
          }
          return;
        }

        final stats = await StorageService.inspectFolder(selectedPath);
        if (!mounted) return;
        _transfer.selectSendFolder(selectedPath, stats);
      }
    } catch (e) {
      _transfer.reportSendError('Error picking folder: $e');
    }
  }

  Future<void> _pickDestFolder() async {
    try {
      final selectedPath = await FolderPickerModal.show(
        context,
        initialPath: _transfer.destController.text,
      );
      if (selectedPath != null && selectedPath.isNotEmpty) {
        if (selectedPath == '/' || selectedPath == '\\') {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Cannot use root directory. Please select a specific folder.',
                ),
              ),
            );
          }
          return;
        }
        if (!mounted) return;
        _transfer.destController.text = selectedPath;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error picking folder: $e')));
      }
    }
  }

  Future<bool?> _showStoragePermissionDialog() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(
          'Storage Permission Required',
          style: GoogleFonts.inter(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Sendme requires All Files Access to share entire directories and their contents over P2P.\n\nPlease enable permission in Settings.',
          style: GoogleFonts.inter(
            color: Colors.grey[300],
            fontSize: 13,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx, true);
              StorageService.requestStoragePermission();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  void _showStorageInfoDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(
          'Storage Location Info',
          style: GoogleFonts.inter(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Files and folders are saved directly to your device\'s public Downloads folder (Downloads/Sendme).\n\n'
          'Current Location:\n${_transfer.destController.text}\n\n'
          'You can open this folder using your File Manager or tap "Open Folder" in the History tab to browse complete nested folder structures.',
          style: GoogleFonts.inter(
            color: Colors.grey[300],
            fontSize: 13,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'OK',
              style: GoogleFonts.inter(
                color: AppTheme.primaryLight,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _copyLogsToClipboard() {
    final logs = _logs.logs;
    if (logs.isEmpty) return;
    Clipboard.setData(ClipboardData(text: logs.join('\n')));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle, color: AppTheme.emeraldAccentColor),
            SizedBox(width: 8),
            Text('Logs copied to clipboard'),
          ],
        ),
      ),
    );
  }

  void _copyToClipboard(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle, color: AppTheme.emeraldAccentColor),
            SizedBox(width: 8),
            Text('Ticket copied to clipboard'),
          ],
        ),
      ),
    );
  }

  void _shareTicket(String text) {
    unawaited(
      SharePlus.instance.share(
        ShareParams(text: text, subject: 'Sendme P2P Ticket'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_transfer, _history, _logs]),
      builder: (context, _) {
        return Scaffold(
          body: SafeArea(
            child: Container(
              decoration: const BoxDecoration(
                gradient: AppTheme.backgroundGradient,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(),
                  _buildTabBar(),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        SendTab(
                          sendPath: _transfer.sendPath,
                          folderStats: _transfer.folderStats,
                          isSending: _transfer.isSending,
                          isImporting: _transfer.isImporting,
                          sendTicket: _transfer.sendTicket,
                          sendStatus: _transfer.sendStatus,
                          sendProgress: _transfer.sendProgress,
                          sendError: _transfer.sendError,
                          onPickFile: _pickSendFile,
                          onPickFolder: _pickSendFolder,
                          onClearSelection: _transfer.clearSendSelection,
                          onStartSharing: _transfer.startSharing,
                          onStopSharing: _transfer.stopSharing,
                          onCopyTicket: _copyToClipboard,
                          onShareTicket: _shareTicket,
                        ),
                        ReceiveTab(
                          ticketController: _transfer.ticketController,
                          destController: _transfer.destController,
                          isReceiving: _transfer.isReceiving,
                          receiveStatus: _transfer.receiveStatus,
                          receiveProgress: _transfer.receiveProgress,
                          receiveSpeed: _transfer.receiveSpeed,
                          elapsedTime: _transfer.elapsedTime,
                          receiveError: _transfer.receiveError,
                          onPickDestFolder: _pickDestFolder,
                          onShowStorageInfo: _showStorageInfoDialog,
                          onStartDownloading: _transfer.startDownloading,
                          onCancelDownloading: _transfer.cancelDownloading,
                        ),
                        HistoryTab(
                          history: _history.history,
                          onClearHistory: _history.clear,
                          onDeleteItem: (index) async {
                            final item = _history.history[index];
                            await _history.remove(item);
                          },
                        ),
                        LogsTab(
                          logs: _logs.logs,
                          scrollController: _logsScrollController,
                          onCopyLogs: _copyLogsToClipboard,
                          onClearLogs: _logs.clear,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: AppTheme.logoGradient,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.primary.withValues(alpha: 0.3),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.swap_horizontal_circle_outlined,
                  color: Colors.white,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SENDME',
                    style: GoogleFonts.outfit(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    'Iroh Peer-to-Peer Portal',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: Colors.grey[500],
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
          // Status badge
          _transfer.isSending || _transfer.isReceiving
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.emeraldColor.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: AppTheme.emeraldAccentColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const PulseDot(color: AppTheme.emeraldAccentColor),
                      const SizedBox(width: 6),
                      Text(
                        _transfer.isSending ? 'SHARING' : 'DOWNLOADING',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.emeraldAccentColor,
                        ),
                      ),
                    ],
                  ),
                )
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: Colors.grey.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Colors.grey,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'IDLE',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey[400],
                        ),
                      ),
                    ],
                  ),
                ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: AppTheme.primaryGradient,
          boxShadow: [
            BoxShadow(
              color: AppTheme.primaryDark.withValues(alpha: 0.2),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        labelColor: Colors.white,
        unselectedLabelColor: Colors.grey[500],
        labelStyle: GoogleFonts.inter(
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
        unselectedLabelStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        tabs: const [
          Tab(
            text: 'Share Files',
            icon: Icon(Icons.send_rounded, size: 18),
            iconMargin: EdgeInsets.only(bottom: 4),
          ),
          Tab(
            text: 'Receive Files',
            icon: Icon(Icons.download_rounded, size: 18),
            iconMargin: EdgeInsets.only(bottom: 4),
          ),
          Tab(
            text: 'History',
            icon: Icon(Icons.history_rounded, size: 18),
            iconMargin: EdgeInsets.only(bottom: 4),
          ),
          Tab(
            text: 'Debug Logs',
            icon: Icon(Icons.terminal_rounded, size: 18),
            iconMargin: EdgeInsets.only(bottom: 4),
          ),
        ],
      ),
    );
  }
}
