import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../models/transfer_item.dart';
import '../rust/api/sendme.dart';
import '../services/storage_service.dart';
import 'history_controller.dart';

/// Owns the send and receive transfer state machines plus their speed and
/// elapsed-time metrics. The dashboard renders whatever this exposes and
/// forwards user intents to [startSharing], [stopSharing],
/// [startDownloading] and [cancelDownloading].
class TransferController extends ChangeNotifier {
  TransferController({
    required HistoryController history,
    Future<String?> Function()? resolveDefaultDestination,
  })  : _history = history,
        _resolveDefaultDestination = resolveDefaultDestination ??
            StorageService.defaultDownloadDirectory;

  final HistoryController _history;
  final Future<String?> Function() _resolveDefaultDestination;

  /// Called when a download needs a destination and none is available, so the
  /// dashboard can open the folder picker.
  VoidCallback? onDestinationRequired;
  bool _destinationSettled = false;

  // Send state
  int _sendGeneration = 0;
  String? _sendPath;
  FolderStats? _folderStats;
  bool _isSending = false;
  bool _isImporting = false;
  String? _sendTicket;
  String _sendStatus = '';
  double _sendProgress = 0.0;
  String? _sendError;
  StreamSubscription<SendProgress>? _sendSub;

  // Receive state
  int _receiveGeneration = 0;
  final TextEditingController ticketController = TextEditingController();
  final TextEditingController destController = TextEditingController();
  bool _isReceiving = false;
  String _receiveStatus = '';
  double _receiveProgress = 0.0;
  String? _receiveError;
  StreamSubscription<ReceiveProgress>? _receiveSub;

  // Speed and elapsed time tracking
  DateTime? _receiveStartTime;
  DateTime? _lastSpeedCalcTime;
  BigInt _lastDownloadedBytes = BigInt.zero;
  String? _receiveSpeed;
  String? _elapsedTime;
  Timer? _metricsTimer;

  bool _disposed = false;

  // Send getters
  String? get sendPath => _sendPath;
  FolderStats? get folderStats => _folderStats;
  bool get isSending => _isSending;
  bool get isImporting => _isImporting;
  String? get sendTicket => _sendTicket;
  String get sendStatus => _sendStatus;
  double get sendProgress => _sendProgress;
  String? get sendError => _sendError;

  // Receive getters
  bool get isReceiving => _isReceiving;
  String get receiveStatus => _receiveStatus;
  double get receiveProgress => _receiveProgress;
  String? get receiveSpeed => _receiveSpeed;
  String? get elapsedTime => _elapsedTime;
  String? get receiveError => _receiveError;

  /// Sets a picked send file selection.
  void selectSendFile(String path) {
    if (_disposed) return;
    _sendPath = path;
    _folderStats = null;
    _sendError = null;
    notifyListeners();
  }

  /// Sets a picked send folder selection with its inspected stats.
  void selectSendFolder(String path, FolderStats stats) {
    if (_disposed) return;
    _sendPath = path;
    _folderStats = stats;
    _sendError = null;
    notifyListeners();
  }

  void clearSendSelection() {
    if (_disposed) return;
    _sendPath = null;
    _folderStats = null;
    _sendError = null;
    notifyListeners();
  }

  void reportSendError(String message) {
    if (_disposed) return;
    _sendError = message;
    notifyListeners();
  }

  Future<void> startSharing() async {
    if (_isSending) return;
    final generation = ++_sendGeneration;
    final path = _sendPath;
    var totalSize = BigInt.zero;
    if (path == null || path == '/' || path == '\\') {
      _sendError =
          'Cannot share root directory. Please select a valid file or folder.';
      notifyListeners();
      return;
    }

    _isSending = true;
    _isImporting = true;
    _sendTicket = null;
    _sendStatus = 'Initializing...';
    _sendProgress = 0.0;
    _sendError = null;
    notifyListeners();

    try {
      final temp = await getTemporaryDirectory();
      if (_disposed || generation != _sendGeneration) return;
      _sendSub = startSend(path: path, tempDir: temp.path).listen(
        (progress) {
          if (_disposed || generation != _sendGeneration) return;
          progress.when(
            importing: (fileName, bytesDone, bytesTotal) {
              _isImporting = true;
              _sendStatus = 'Importing: $fileName';
              _sendProgress = bytesTotal > BigInt.zero
                  ? bytesDone.toDouble() / bytesTotal.toDouble()
                  : 0.0;
              notifyListeners();
            },
            importDone: (size) {
              totalSize = size;
              _isImporting = false;
              _sendStatus = 'Import complete. Sharing...';
              _sendProgress = 1.0;
              notifyListeners();
            },
            startingEndpoint: () {
              _sendStatus = 'Starting Iroh node...';
              _sendProgress = 0.0;
              notifyListeners();
            },
            sharing: (ticket) {
              _isSending = true;
              _sendTicket = ticket;
              _sendStatus = 'Active & Available';
              _sendProgress = 1.0;
              notifyListeners();
              unawaited(
                _history.addEntry(
                  TransferItem(
                    isSend: true,
                    path: path,
                    ticket: ticket,
                    status: 'Sharing',
                    size: totalSize,
                    timestamp: DateTime.now(),
                    files: [path],
                  ),
                  dedupe: true,
                ),
              );
            },
            failed: (error) {
              _isSending = false;
              _isImporting = false;
              _sendError = error;
              _sendStatus = 'Failed: $error';
              notifyListeners();
            },
          );
        },
        onError: (Object e) {
          if (_disposed || generation != _sendGeneration) return;
          _isSending = false;
          _isImporting = false;
          _sendError = e.toString();
          _sendStatus = 'Error: $e';
          notifyListeners();
        },
      );
    } catch (e) {
      if (_disposed || generation != _sendGeneration) return;
      _isSending = false;
      _isImporting = false;
      _sendError = e.toString();
      _sendStatus = 'Error: $e';
      notifyListeners();
    }
  }

  Future<void> stopSharing() async {
    final generation = ++_sendGeneration;
    await _sendSub?.cancel();
    try {
      await stopSend();
    } catch (_) {}

    await _history.ready;
    if (_disposed || generation != _sendGeneration) return;
    _history.markStopped(_sendTicket);
    _isSending = false;
    _isImporting = false;
    _sendTicket = null;
    _sendStatus = '';
    _sendProgress = 0.0;
    notifyListeners();
  }

  /// Fills the receive destination with the platform's Sendme folder.
  ///
  /// The resolved default is only applied while the field is still empty, so a
  /// folder the user types or picks while this runs is never replaced.
  Future<void> initializeDestination() async {
    if (_destinationSettled) return;
    _destinationSettled = true;
    if (_disposed || destController.text.trim().isNotEmpty) return;
    String? defaultDir;
    try {
      defaultDir = await _resolveDefaultDestination();
    } catch (e) {
      debugPrint('Failed to resolve the default download folder: $e');
    }
    if (_disposed || defaultDir == null || defaultDir.trim().isEmpty) return;
    if (destController.text.trim().isNotEmpty) return;
    destController.text = defaultDir.trim();
    notifyListeners();
  }

  Future<void> startDownloading() async {
    if (_isReceiving) return;
    await initializeDestination();
    if (_disposed) return;
    final generation = ++_receiveGeneration;
    final ticketStr = ticketController.text.trim();
    final dest = destController.text.trim();
    if (ticketStr.isEmpty) return;
    if (dest.isEmpty) {
      _receiveError = 'Choose a folder to save the download into.';
      notifyListeners();
      onDestinationRequired?.call();
      return;
    }

    if (dest == '/' || dest.startsWith('/sys') || dest.startsWith('/proc')) {
      _receiveError =
          'Cannot save to root or system directories. Please choose a valid writable folder.';
      notifyListeners();
      return;
    }

    _isReceiving = true;
    _receiveStatus = 'Connecting...';
    _receiveProgress = 0.0;
    _receiveError = null;
    notifyListeners();

    _startMetricsTimer();

    try {
      final destDir = Directory(dest);
      if (!await destDir.exists()) {
        await destDir.create(recursive: true);
      }
      final temp = await getTemporaryDirectory();
      if (_disposed || generation != _receiveGeneration) return;
      _receiveSub =
          startReceive(
            ticketStr: ticketStr,
            tempDir: temp.path,
            destinationDir: dest,
          ).listen(
            (progress) {
              if (_disposed || generation != _receiveGeneration) return;
              progress.when(
                connecting: () {
                  _receiveStatus = 'Connecting to peer...';
                  notifyListeners();
                },
                connected: () {
                  _receiveStatus = 'Connected. Handshaking...';
                  notifyListeners();
                },
                retrievingMetadata: () {
                  _receiveStatus = 'Retrieving metadata...';
                  notifyListeners();
                },
                downloading: (bytesDownloaded, totalBytes, percentage) {
                  _updateReceiveSpeed(bytesDownloaded);
                  _receiveStatus =
                      'Downloading: ${StorageService.formatBytes(bytesDownloaded)} / ${StorageService.formatBytes(totalBytes)}';
                  _receiveProgress = percentage / 100.0;
                  notifyListeners();
                },
                downloadDone: (totalBytes) {
                  _receiveStatus = 'Download complete. Exporting...';
                  _receiveProgress = 1.0;
                  _receiveSpeed = null;
                  notifyListeners();
                },
                exporting: (fileName, bytesExported, bytesTotal) {
                  _receiveStatus = 'Exporting: $fileName';
                  _receiveProgress = bytesTotal > BigInt.zero
                      ? bytesExported.toDouble() / bytesTotal.toDouble()
                      : 0.0;
                  notifyListeners();
                },
                finished: (totalFiles, totalBytes, exportedPaths) {
                  _stopMetricsTimer();
                  if (exportedPaths.isNotEmpty) {
                    unawaited(StorageService.scanFiles(exportedPaths));
                  }
                  _isReceiving = false;
                  _receiveStatus = 'Success! Saved to $dest';
                  _receiveProgress = 1.0;
                  _receiveSpeed = null;
                  notifyListeners();
                  unawaited(
                    _history.addEntry(
                      TransferItem(
                        isSend: false,
                        path: dest,
                        ticket: ticketStr,
                        status: 'Completed',
                        size: totalBytes,
                        timestamp: DateTime.now(),
                        files: exportedPaths,
                      ),
                    ),
                  );
                },
                failed: (error) {
                  _stopMetricsTimer();
                  _isReceiving = false;
                  _receiveError = error;
                  _receiveStatus = 'Failed: $error';
                  _receiveSpeed = null;
                  notifyListeners();
                },
              );
            },
            onError: (Object e) {
              if (_disposed || generation != _receiveGeneration) return;
              _stopMetricsTimer();
              _isReceiving = false;
              _receiveError = e.toString();
              _receiveStatus = 'Error: $e';
              _receiveSpeed = null;
              notifyListeners();
            },
          );
    } catch (e) {
      if (_disposed || generation != _receiveGeneration) return;
      _stopMetricsTimer();
      _isReceiving = false;
      _receiveError = e.toString();
      _receiveStatus = 'Error: $e';
      _receiveSpeed = null;
      notifyListeners();
    }
  }

  Future<void> cancelDownloading() async {
    final generation = ++_receiveGeneration;
    _stopMetricsTimer();
    await _receiveSub?.cancel();
    try {
      await cancelReceive();
    } catch (_) {}

    if (_disposed || generation != _receiveGeneration) return;
    _isReceiving = false;
    _receiveStatus = 'Cancelled';
    _receiveProgress = 0.0;
    _receiveSpeed = null;
    notifyListeners();
  }

  void _updateReceiveSpeed(BigInt bytesDownloaded) {
    final now = DateTime.now();
    if (_lastSpeedCalcTime == null) return;
    final msDiff = now.difference(_lastSpeedCalcTime!).inMilliseconds;
    if (msDiff >= 800) {
      final bytesDiff = bytesDownloaded - _lastDownloadedBytes;
      if (bytesDiff >= BigInt.zero && msDiff > 0) {
        final bytesPerSec = bytesDiff.toDouble() / (msDiff / 1000.0);
        final mbPerSec = bytesPerSec / (1024.0 * 1024.0);
        _receiveSpeed = '${mbPerSec.toStringAsFixed(1)} MB/s';
      }
      _lastSpeedCalcTime = now;
      _lastDownloadedBytes = bytesDownloaded;
    }
  }

  void _startMetricsTimer() {
    _metricsTimer?.cancel();
    _receiveStartTime = DateTime.now();
    _lastSpeedCalcTime = DateTime.now();
    _lastDownloadedBytes = BigInt.zero;
    _receiveSpeed = '0 MB/s';
    _elapsedTime = '00:00';

    _metricsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_isReceiving || _receiveStartTime == null) return;
      final elapsed = DateTime.now().difference(_receiveStartTime!);
      final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
      final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
      _elapsedTime = '$minutes:$seconds';
      notifyListeners();
    });
  }

  void _stopMetricsTimer() {
    _metricsTimer?.cancel();
    _metricsTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _sendGeneration++;
    _receiveGeneration++;
    if (_isSending) {
      unawaited(_stopQuietly(stopSend, 'Failed to stop sharing'));
    }
    if (_isReceiving) {
      unawaited(_stopQuietly(cancelReceive, 'Failed to cancel download'));
    }
    _metricsTimer?.cancel();
    _sendSub?.cancel();
    _receiveSub?.cancel();
    ticketController.dispose();
    destController.dispose();
    super.dispose();
  }

  Future<void> _stopQuietly(
    Future<void> Function() stop,
    String message,
  ) async {
    try {
      await stop();
    } catch (e) {
      debugPrint('$message: $e');
    }
  }
}
