import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../rust/api/sendme.dart';
import '../services/storage_service.dart';

/// One file or folder queued for sharing in the Send tab.
@immutable
class SendSelectionItem {
  const SendSelectionItem({
    required this.path,
    required this.name,
    required this.isFolder,
    this.sizeBytes,
    this.fileCount,
  });

  final String path;
  final String name;
  final bool isFolder;
  final int? sizeBytes;
  final int? fileCount;

  SendSelectionItem copyWith({int? sizeBytes, int? fileCount}) {
    return SendSelectionItem(
      path: path,
      name: name,
      isFolder: isFolder,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      fileCount: fileCount ?? this.fileCount,
    );
  }
}

/// Extracts the display basename from a file or folder path.
String sendItemName(String path) {
  final trimmed = path.endsWith(Platform.pathSeparator) && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final segments = trimmed.split(Platform.pathSeparator);
  final last = segments.isEmpty ? '' : segments.last;
  return last.isEmpty ? trimmed : last;
}

/// Owns the send and receive transfer state machines plus their speed and
/// elapsed-time metrics. The dashboard renders whatever this exposes and
/// forwards user intents to [startSharing], [stopSharing],
/// [startDownloading] and [cancelDownloading].
class TransferController extends ChangeNotifier {
  TransferController({Future<String?> Function()? resolveDefaultDestination})
    : _resolveDefaultDestination =
          resolveDefaultDestination ?? StorageService.defaultDownloadDirectory {
    ticketController.addListener(_clearReceiveErrorOnEdit);
  }

  /// A message from the previous attempt should not outlive the edit that
  /// answers it.
  void _clearReceiveErrorOnEdit() {
    if (_disposed || _receiveError == null || _isReceiving) return;
    _receiveError = null;
    notifyListeners();
  }

  final Future<String?> Function() _resolveDefaultDestination;

  /// Called when a download needs a destination and none is available, so the
  /// dashboard can open the folder picker.
  VoidCallback? onDestinationRequired;
  Future<void>? _destinationInit;

  // Send state
  int _sendGeneration = 0;
  int _sendSelectionGeneration = 0;
  int _nextSizeLookupToken = 0;
  final Map<String, int> _sizeLookupTokens = <String, int>{};

  /// Monotonic counter incremented on every send selection change.
  int get sendSelectionGeneration => _sendSelectionGeneration;
  final List<SendSelectionItem> _sendItems = [];
  List<SendSelectionItem> _sendItemsSnapshot = const [];
  bool _isSending = false;
  bool _isImporting = false;
  String? _sendTicket;
  String _sendStatus = '';
  double _sendProgress = 0.0;
  String? _sendError;
  StreamSubscription<SendProgress>? _sendSub;
  SendPeerState _peerState = SendPeerState.waiting;
  Timer? _peerTimer;

  // Receive state
  int _receiveGeneration = 0;
  bool _startingReceive = false;
  final TextEditingController ticketController = TextEditingController();
  final TextEditingController destController = TextEditingController();
  bool _isReceiving = false;
  String _receiveStatus = '';
  double _receiveProgress = 0.0;
  String? _receiveError;
  bool _receiveComplete = false;
  BigInt _receivedFiles = BigInt.zero;
  String _receivedDestination = '';
  StreamSubscription<ReceiveProgress>? _receiveSub;

  // Speed and elapsed time tracking
  DateTime? _receiveStartTime;
  DateTime? _lastSpeedCalcTime;
  BigInt _lastDownloadedBytes = BigInt.zero;
  bool _hasSpeedSample = false;
  String? _receiveSpeed;
  String? _elapsedTime;
  Timer? _metricsTimer;

  bool _disposed = false;

  // Send getters
  List<SendSelectionItem> get sendItems => _sendItemsSnapshot;
  bool get hasSendSelection => _sendItems.isNotEmpty;
  bool get isSending => _isSending;
  bool get isImporting => _isImporting;

  /// Whether the other phone has joined the active send session.
  SendPeerState get peerState => _peerState;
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

  /// True from the moment a download finishes until the user starts another
  /// one, so the completion stays on screen instead of vanishing with the form.
  bool get receiveComplete => _receiveComplete;
  BigInt get receivedFiles => _receivedFiles;
  String get receivedDestination => _receivedDestination;

  void _refreshSendItemsSnapshot() {
    _sendItemsSnapshot = List<SendSelectionItem>.unmodifiable(_sendItems);
  }

  /// Appends one or more picked file paths (deduplicating against existing
  /// selections) and resolves their byte sizes asynchronously.
  void addSendFiles(Iterable<String> paths) {
    if (_disposed) return;
    final existing = _sendItems.map((item) => item.path).toSet();
    final addedPaths = <String>[];
    for (final rawPath in paths) {
      final path = rawPath.trim();
      if (path.isEmpty || path == '/' || path == '\\') continue;
      if (!existing.add(path)) continue;
      _sendItems.add(
        SendSelectionItem(
          path: path,
          name: sendItemName(path),
          isFolder: false,
        ),
      );
      addedPaths.add(path);
    }
    if (addedPaths.isEmpty) return;
    _sendSelectionGeneration++;
    _sendError = null;
    _refreshSendItemsSnapshot();
    notifyListeners();
    for (final path in addedPaths) {
      unawaited(_resolveSendFileSize(path));
    }
  }

  /// Retries resolving byte sizes for any selected files whose size lookup
  /// previously failed and is not already in flight.
  void retrySendFileSizes() {
    if (_disposed) return;
    for (final item in _sendItems) {
      if (item.isFolder || item.sizeBytes != null) continue;
      if (_sizeLookupTokens.containsKey(item.path)) continue;
      unawaited(_resolveSendFileSize(item.path));
    }
  }

  Future<void> _resolveSendFileSize(String path) async {
    final token = ++_nextSizeLookupToken;
    _sizeLookupTokens[path] = token;
    try {
      final length = await File(path).length();
      if (_disposed || _sizeLookupTokens[path] != token) return;
      final index = _sendItems.indexWhere((item) => item.path == path);
      if (index == -1) return;
      _sendItems[index] = _sendItems[index].copyWith(sizeBytes: length);
      _refreshSendItemsSnapshot();
      notifyListeners();
    } catch (_) {
      // File may be virtual or temporarily unreadable; SendTab falls back
      // cleanly and retries on subsequent rebuilds.
    } finally {
      if (!_disposed && _sizeLookupTokens[path] == token) {
        _sizeLookupTokens.remove(path);
      }
    }
  }

  /// Appends a picked folder selection with its inspected stats, skipping
  /// duplicates already present in the batch.
  void addSendFolder(String path, FolderStats stats) {
    if (_disposed) return;
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/' || trimmed == '\\') return;
    if (_sendItems.any((item) => item.path == trimmed)) return;
    _sendSelectionGeneration++;
    _sendItems.add(
      SendSelectionItem(
        path: trimmed,
        name: sendItemName(trimmed),
        isFolder: true,
        sizeBytes: stats.totalBytes,
        fileCount: stats.fileCount,
      ),
    );
    _sendError = null;
    _refreshSendItemsSnapshot();
    notifyListeners();
  }

  /// Removes a single queued file or folder from the current send batch.
  void removeSendItem(String path) {
    if (_disposed) return;
    final index = _sendItems.indexWhere((item) => item.path == path);
    if (index == -1) return;
    _sendItems.removeAt(index);
    _sizeLookupTokens.remove(path);
    _sendSelectionGeneration++;
    _sendError = null;
    _refreshSendItemsSnapshot();
    notifyListeners();
  }

  void clearSendSelection() {
    if (_disposed) return;
    _sendSelectionGeneration++;
    _sizeLookupTokens.clear();
    _sendItems.clear();
    _sendError = null;
    _refreshSendItemsSnapshot();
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
    if (_sendItems.isEmpty) {
      _sendError = 'Select at least one file or folder to share.';
      notifyListeners();
      return;
    }
    final paths = _sendItems.map((item) => item.path).toList(growable: false);
    if (paths.any((path) => path.isEmpty || path == '/' || path == '\\')) {
      _sendError =
          'Cannot share root directory. Please select valid files or folders.';
      notifyListeners();
      return;
    }

    _isSending = true;
    _isImporting = true;
    _stopPeerPolling();
    _sendTicket = null;
    _sendStatus = 'Initializing...';
    _sendProgress = 0.0;
    _sendError = null;
    notifyListeners();

    try {
      final temp = await getTemporaryDirectory();
      if (_disposed || generation != _sendGeneration) return;
      _sendSub = startSend(paths: paths, tempDir: temp.path).listen(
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
            importDone: (_) {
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
              _sendStatus = 'Waiting for the other phone to connect';
              _sendProgress = 1.0;
              _startPeerPolling();
              notifyListeners();
            },
            failed: (error) {
              _isSending = false;
              _isImporting = false;
              _stopPeerPolling();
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
          _stopPeerPolling();
          _sendError = e.toString();
          _sendStatus = 'Error: $e';
          notifyListeners();
        },
        onDone: () {
          if (_disposed || generation != _sendGeneration) return;
          if (_isSending && _sendTicket == null) {
            _isSending = false;
            _isImporting = false;
            _stopPeerPolling();
            _sendError ??= 'Share setup ended unexpectedly.';
            _sendStatus = 'Failed: $_sendError';
            notifyListeners();
          }
        },
      );
    } catch (e) {
      if (_disposed || generation != _sendGeneration) return;
      _isSending = false;
      _isImporting = false;
      _stopPeerPolling();
      _sendError = e.toString();
      _sendStatus = 'Error: $e';
      notifyListeners();
    }
  }

  /// The sending phone only learns that the other phone joined through the
  /// Rust session, so the small peer flag is polled while a share is live.
  void _startPeerPolling() {
    _peerTimer?.cancel();
    _peerState = SendPeerState.waiting;
    _peerTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (_disposed || !_isSending) return;
      final SendPeerState state;
      try {
        state = sendPeerState();
      } catch (_) {
        return;
      }
      if (state == _peerState) return;
      _peerState = state;
      _sendStatus = switch (state) {
        SendPeerState.connected => 'Sending to the other phone…',
        // The serving side cannot tell a finished download from a cancelled
        // one, so this stays neutral instead of promising the files arrived.
        SendPeerState.finished => 'The other phone left the session',
        SendPeerState.waiting => 'Waiting for the other phone to connect',
      };
      notifyListeners();
    });
  }

  void _stopPeerPolling() {
    _peerTimer?.cancel();
    _peerTimer = null;
    _peerState = SendPeerState.waiting;
  }

  Future<void> stopSharing() async {
    _stopPeerPolling();
    final generation = ++_sendGeneration;
    await _sendSub?.cancel();
    try {
      await stopSend();
    } catch (_) {}
    if (_disposed || generation != _sendGeneration) return;
    _isSending = false;
    _isImporting = false;
    _sendTicket = null;
    _sendStatus = '';
    _sendProgress = 0.0;
    notifyListeners();
  }

  /// Fills the receive destination with the platform's Sendme folder.
  ///
  /// The lookup runs once and both startup and the Download action await the
  /// same future. The resolved default is only applied while the field is still
  /// empty, so a folder the user picks while this runs is never replaced.
  Future<void> initializeDestination() {
    return _destinationInit ??= _resolveDestination();
  }

  Future<void> _resolveDestination() async {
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
    if (_isReceiving || _startingReceive) return;
    _startingReceive = true;
    try {
      final watched = _receiveGeneration;
      await initializeDestination();
      if (_disposed || watched != _receiveGeneration) return;
      if (_isReceiving) return;
      final ticketStr = ticketController.text.trim();
      if (ticketStr.isEmpty) {
        _receiveError =
            'Paste the share ticket you were sent, then start the download.';
        notifyListeners();
        return;
      }
      final dest = destController.text.trim();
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
      final generation = ++_receiveGeneration;
      _receiveStatus = 'Connecting...';
      _receiveProgress = 0.0;
      _receiveError = null;
      _receiveComplete = false;
      notifyListeners();

      _startMetricsTimer();

      try {
        final destDir = Directory(dest);
        if (!await destDir.exists()) {
          await destDir.create(recursive: true);
        }
        final temp = await getTemporaryDirectory();
        if (_disposed || generation != _receiveGeneration) return;
        // At most one live receive subscription: drop a previous one first.
        await _receiveSub?.cancel();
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
                    _receiveProgress = receiveBarProgress(
                      downloaded: percentage / 100.0,
                    );
                    notifyListeners();
                  },
                  downloadDone: (totalBytes) {
                    _receiveProgress = receiveBarProgress(downloaded: 1);
                    _receiveStatus = 'Download complete. Writing the files...';
                    _receiveSpeed = null;
                    notifyListeners();
                  },
                  exporting: (fileName, bytesExported, bytesTotal) {
                    _receiveProgress = receiveBarProgress(
                      exported: bytesTotal > BigInt.zero
                          ? bytesExported.toDouble() / bytesTotal.toDouble()
                          : 0,
                    );
                    _receiveStatus = fileName.isEmpty
                        ? 'Writing the files to this phone...'
                        : 'Writing $fileName';
                    notifyListeners();
                  },
                  finished: (totalFiles, totalBytes, exportedPaths) {
                    _stopMetricsTimer();
                    if (exportedPaths.isNotEmpty) {
                      unawaited(StorageService.scanFiles(exportedPaths));
                    }
                    _isReceiving = false;
                    _receiveStatus = 'Success! Saved to $dest';
                    _receiveComplete = true;
                    _receivedFiles = totalFiles;
                    _receivedDestination = dest;
                    _receiveProgress = 1.0;
                    _receiveSpeed = null;
                    notifyListeners();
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
              onDone: () {
                if (_disposed || generation != _receiveGeneration) return;
                if (_isReceiving) {
                  _stopMetricsTimer();
                  _isReceiving = false;
                  _receiveSpeed = null;
                  _receiveError ??= 'Download ended unexpectedly.';
                  _receiveStatus = 'Failed: $_receiveError';
                  notifyListeners();
                }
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
    } finally {
      _startingReceive = false;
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

  /// Returns the receive tab to its "paste a code" form after a finished
  /// download, ready for the next transfer.
  void dismissReceiveResult() {
    if (_disposed) return;
    _receiveComplete = false;
    _receiveStatus = '';
    _receiveProgress = 0.0;
    _receivedFiles = BigInt.zero;
    _receivedDestination = '';
    _receiveError = null;
    ticketController.clear();
    notifyListeners();
  }

  void _updateReceiveSpeed(BigInt bytesDownloaded) {
    final now = DateTime.now();
    if (_lastSpeedCalcTime == null) return;
    final msDiff = now.difference(_lastSpeedCalcTime!).inMilliseconds;
    final minWindowMs = _hasSpeedSample ? 600 : 200;
    if (msDiff >= minWindowMs) {
      final bytesDiff = bytesDownloaded - _lastDownloadedBytes;
      if (bytesDiff >= BigInt.zero && msDiff > 0) {
        final bytesPerSec = bytesDiff.toDouble() / (msDiff / 1000.0);
        _receiveSpeed = formatTransferSpeed(bytesPerSec);
        _hasSpeedSample = true;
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
    _hasSpeedSample = false;
    _receiveSpeed = '0 B/s';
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
    _peerTimer?.cancel();
    _sendSub?.cancel();
    _receiveSub?.cancel();
    ticketController.removeListener(_clearReceiveErrorOnEdit);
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

/// The share of the progress bar the receive bar owns while bytes are still
/// arriving. Writing them to the destination folder fills the rest, so a
/// finished download never snaps back to 0% when the export phase starts.
const double _downloadShareOfReceiveBar = 0.9;

/// Combines the two phases of a receive into one bar value.
///
/// Pass [downloaded] while bytes are arriving (0 to 1) or [exported] while the
/// files are being written to the destination (0 to 1). Both phases always
/// advance and never move the bar backwards.
double receiveBarProgress({double? downloaded, double? exported}) {
  if (downloaded != null) {
    return downloaded.clamp(0.0, 1.0) * _downloadShareOfReceiveBar;
  }
  final done = (exported ?? 0.0).clamp(0.0, 1.0);
  return _downloadShareOfReceiveBar + done * (1 - _downloadShareOfReceiveBar);
}

/// Formats a transfer rate in bytes per second into a compact readable string.
String formatTransferSpeed(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 B/s';
  if (bytesPerSecond < 1024) {
    return '${bytesPerSecond.round()} B/s';
  }
  if (bytesPerSecond < 1024 * 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
}
