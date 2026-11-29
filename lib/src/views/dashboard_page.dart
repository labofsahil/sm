import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';

import '../controllers/history_controller.dart';
import '../controllers/logs_controller.dart';
import '../controllers/receive_controller.dart';
import '../controllers/send_controller.dart';
import '../services/sendme_bridge.dart';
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

/// Shell for the four transfer screens.
///
/// All transfer state lives in the controllers below; this widget only wires
/// platform UI (pickers, dialogs, clipboard, share sheet) to them.
class _DashboardPageState extends State<DashboardPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabController;
  late final SendmeBridge _bridge;
  late final HistoryController _history;
  late final SendController _send;
  late final ReceiveController _receive;
  late final LogsController _logs;

  final TextEditingController _ticketController = TextEditingController();
  final TextEditingController _destController = TextEditingController();
  final ScrollController _logsScrollController = ScrollController();

  int _lastLogRevision = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    WidgetsBinding.instance.addObserver(this);

    _bridge = const RustSendmeBridge();
    _history = HistoryController();
    _send = SendController(
      bridge: _bridge,
      tempDirectory: StorageService.tempDirectory,
      onShareStarted: (item) => _history.add(item, dedupe: true),
      onShareStopped: _history.markStopped,
    );
    _receive = ReceiveController(
      bridge: _bridge,
      tempDirectory: StorageService.tempDirectory,
      onTransferCompleted: (item) => _history.add(item),
      onFilesExported: _scanExportedFiles,
    );
    _logs = LogsController(read: _bridge.readDebugLogs)
      ..addListener(_followLogTail)
      ..start();

    _history.load();
    _resolveDefaultDestination();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _logs.setAppResumed(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _logs
      ..removeListener(_followLogTail)
      ..dispose();
    _tabController.dispose();
    _ticketController.dispose();
    _destController.dispose();
    _logsScrollController.dispose();
    super.dispose();
    unawaited(_shutDownTransfers());
  }

  /// Stops the native side first and only then disposes the controllers, so a
  /// share stopped by leaving the page still finishes its history transition
  /// instead of leaving the entry stuck at `Sharing`.
  Future<void> _shutDownTransfers() async {
    try {
      await _send.stop();
    } catch (error) {
      debugPrint('Failed to stop sharing while leaving the page: $error');
    }
    try {
      await _receive.cancel();
    } catch (error) {
      debugPrint(
        'Failed to cancel the download while leaving the page: $error',
      );
    }
    _history.dispose();
    _send.dispose();
    _receive.dispose();
  }

  /// `Download/Sendme` only when it is writable, otherwise an app-scoped
  /// folder the app can always write to.
  Future<void> _resolveDefaultDestination() async {
    try {
      final path = await StorageService.defaultReceiveDirectory();
      if (!mounted || _destController.text.isNotEmpty) return;
      _destController.text = path;
    } catch (error) {
      debugPrint('Failed to resolve the default receive folder: $error');
    }
  }

  void _scanExportedFiles(List<String> paths) {
    unawaited(StorageService.scanFiles(paths));
  }

  void _followLogTail() {
    if (_logs.revision == _lastLogRevision) return;
    _lastLogRevision = _logs.revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_logsScrollController.hasClients) return;
      _logsScrollController.jumpTo(
        _logsScrollController.position.maxScrollExtent,
      );
    });
  }

  Future<void> _pickSendFile() async {
    try {
      final file = await FilePicker.pickFile();
      final path = file?.path;
      if (path == null || !mounted) return;
      _send.select(path);
    } catch (error) {
      if (!mounted) return;
      _send.reportError('Error picking file: $error');
    }
  }

  Future<void> _pickSendFolder() async {
    try {
      if (Platform.isAndroid) {
        final hasPermission = await StorageService.checkStoragePermission();
        if (!hasPermission && mounted) {
          final proceed = await _confirmStoragePermission();
          if (proceed != true) return;
        }
      }

      if (!mounted) return;
      final selectedPath = await FolderPickerModal.show(
        context,
        initialPath: _send.path,
      );
      if (selectedPath == null || selectedPath.isEmpty) return;
      if (selectedPath == '/' || selectedPath == '\\') {
        _showSnackBar(
          'Cannot share root directory. Please select a specific folder.',
        );
        return;
      }

      final stats = await StorageService.inspectFolder(selectedPath);
      if (!mounted) return;
      _send.select(selectedPath, stats: stats);
    } catch (error) {
      if (!mounted) return;
      _send.reportError('Error picking folder: $error');
    }
  }

  Future<void> _pickDestFolder() async {
    try {
      final selectedPath = await FolderPickerModal.show(
        context,
        initialPath: _destController.text,
      );
      if (selectedPath == null || selectedPath.isEmpty || !mounted) return;
      if (selectedPath == '/' || selectedPath == '\\') {
        _showSnackBar(
          'Cannot use root directory. Please select a specific folder.',
        );
        return;
      }
      _destController.text = selectedPath;
    } catch (error) {
      _showSnackBar('Error picking folder: $error');
    }
  }

  Future<bool?> _confirmStoragePermission() {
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
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppTheme.textMuted),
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
          'Incoming files are saved to the folder below. Without All Files Access the app uses a private folder '
          'it can always write to.\n\nCurrent Location:\n${_destController.text}\n\n'
          'Browse it from your File Manager, or tap "Open Folder" on a history entry.',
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

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _copyLogsToClipboard() {
    final lines = _logs.lines;
    if (lines.isEmpty) return;
    Clipboard.setData(ClipboardData(text: lines.join('\n')));
    _showCopiedSnackBar('Logs copied to clipboard');
  }

  void _copyToClipboard(String text) {
    Clipboard.setData(ClipboardData(text: text));
    _showCopiedSnackBar('Ticket copied to clipboard');
  }

  void _showCopiedSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: AppTheme.emeraldAccentColor),
            const SizedBox(width: 8),
            Text(message),
          ],
        ),
      ),
    );
  }

  void _shareTicket(String text) {
    // ignore: deprecated_member_use
    Share.share(text, subject: 'Sendme P2P Ticket');
  }

  void _deleteHistoryEntry(int index) {
    final items = _history.items;
    if (index < 0 || index >= items.length) return;
    _history.remove(items[index]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            gradient: AppTheme.backgroundGradient,
          ),
          child: AnimatedBuilder(
            animation: Listenable.merge([_send, _receive, _history, _logs]),
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                _buildTabBar(),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      SendTab(
                        controller: _send,
                        onPickFile: _pickSendFile,
                        onPickFolder: _pickSendFolder,
                        onCopyTicket: _copyToClipboard,
                        onShareTicket: _shareTicket,
                      ),
                      ReceiveTab(
                        controller: _receive,
                        ticketController: _ticketController,
                        destController: _destController,
                        onPickDestFolder: _pickDestFolder,
                        onShowStorageInfo: _showStorageInfoDialog,
                      ),
                      HistoryTab(
                        history: _history.items,
                        onClearHistory: _history.clear,
                        onDeleteItem: _deleteHistoryEntry,
                      ),
                      LogsTab(
                        logs: _logs.lines,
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
      ),
    );
  }

  Widget _buildHeader() {
    final active = _send.isSending || _receive.isReceiving;
    final label = _send.isSending
        ? 'SHARING'
        : _receive.isReceiving
        ? 'DOWNLOADING'
        : 'IDLE';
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
                      color: AppTheme.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Semantics(
            label: 'Status: $label',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: (active ? AppTheme.emeraldColor : Colors.grey)
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(30),
                border: Border.all(
                  color: (active ? AppTheme.emeraldColor : Colors.grey)
                      .withValues(alpha: active ? 0.3 : 0.2),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active)
                    const PulseDot(color: AppTheme.emeraldAccentColor)
                  else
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
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: active
                          ? AppTheme.emeraldAccentColor
                          : AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
          fontSize: 12,
        ),
        unselectedLabelStyle: GoogleFonts.inter(
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        tabs: const [
          _DashboardTab(icon: Icons.send_rounded, label: 'Share'),
          _DashboardTab(icon: Icons.download_rounded, label: 'Receive'),
          _DashboardTab(icon: Icons.history_rounded, label: 'History'),
          _DashboardTab(icon: Icons.terminal_rounded, label: 'Logs'),
        ],
      ),
    );
  }
}

/// One tab in the segmented control: icon and label share a row so the label
/// never clips on narrow phones, and the 48 dp height keeps a full touch target.
class _DashboardTab extends StatelessWidget {
  const _DashboardTab({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Tab(
      height: 48,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}
