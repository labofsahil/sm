import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/transfer_item.dart';
import '../rust/api/sendme.dart';
import '../services/sendme_bridge.dart';
import '../services/storage_service.dart';

/// Owns the receiving side of the app: the Rust receive stream, transfer
/// metrics and the state the Receive tab renders.
class ReceiveController extends ChangeNotifier {
  ReceiveController({
    required SendmeBridge bridge,
    required Future<String> Function() tempDirectory,
    Future<bool> Function(String path)? isWritable,
    this.onTransferCompleted,
    this.onFilesExported,
    DateTime Function() now = DateTime.now,
  }) : _bridge = bridge,
       _tempDirectory = tempDirectory,
       _isWritable = isWritable ?? StorageService.isDirectoryWritable,
       _now = now;

  final SendmeBridge _bridge;
  final Future<String> Function() _tempDirectory;
  final Future<bool> Function(String path) _isWritable;
  final DateTime Function() _now;

  /// Called once a download finished and its files are on disk.
  final Future<void> Function(TransferItem item)? onTransferCompleted;

  /// Called with the exported paths so the platform can index them.
  final void Function(List<String> paths)? onFilesExported;

  bool _isReceiving = false;
  String _status = '';
  double _progress = 0;
  String? _error;
  String? _speed;
  String _elapsed = '00:00';
  String? _destination;
  StreamSubscription<ReceiveProgress>? _sub;
  Timer? _metricsTimer;
  DateTime? _startedAt;
  DateTime? _lastSpeedCalcTime;
  BigInt _lastDownloadedBytes = BigInt.zero;
  int _generation = 0;
  bool _disposed = false;

  bool get isReceiving => _isReceiving;

  String get status => _status;

  double get progress => _progress;

  String? get error => _error;

  String? get speed => _speed;

  /// Elapsed time of the running transfer as `mm:ss`.
  String get elapsed => _elapsed;

  /// Folder the last transfer was saved to.
  String? get destination => _destination;

  /// Downloads [ticket] into [destination].
  Future<void> start({
    required String ticket,
    required String destination,
  }) async {
    if (_isReceiving) return;
    final ticketStr = ticket.trim();
    final dest = destination.trim();
    if (ticketStr.isEmpty || dest.isEmpty) return;
    if (_isForbiddenDestination(dest)) {
      _error =
          'Cannot save to root or system directories. Please choose a valid writable folder.';
      notifyListeners();
      return;
    }

    final generation = ++_generation;
    _destination = dest;
    _isReceiving = true;
    _status = 'Connecting...';
    _progress = 0;
    _error = null;
    notifyListeners();
    _startMetrics();

    try {
      if (!await _isWritable(dest)) {
        if (_disposed || generation != _generation) return;
        _fail(
          'Cannot write to $dest. Grant storage access or pick another folder.',
        );
        return;
      }
      final tempDir = await _tempDirectory();
      if (_disposed || generation != _generation) return;
      _sub = _bridge
          .startReceive(
            ticketStr: ticketStr,
            tempDir: tempDir,
            destinationDir: dest,
          )
          .listen(
            (event) {
              if (_disposed || generation != _generation) return;
              event.when(
                connecting: () => _setStatus('Connecting to peer...'),
                connected: () => _setStatus('Connected. Handshaking...'),
                retrievingMetadata: () => _setStatus('Retrieving metadata...'),
                downloading: (bytesDownloaded, totalBytes, percentage) {
                  _updateSpeed(bytesDownloaded);
                  _status =
                      'Downloading: ${StorageService.formatBytes(bytesDownloaded)} / ${StorageService.formatBytes(totalBytes)}';
                  _progress = percentage / 100.0;
                  notifyListeners();
                },
                downloadDone: (totalBytes) {
                  _status = 'Download complete. Exporting...';
                  _progress = 1.0;
                  _speed = null;
                  notifyListeners();
                },
                exporting: (fileName, bytesExported, bytesTotal) {
                  _status = 'Exporting: $fileName';
                  _progress = bytesTotal > BigInt.zero
                      ? bytesExported.toDouble() / bytesTotal.toDouble()
                      : 0.0;
                  notifyListeners();
                },
                finished: (totalFiles, totalBytes, exportedPaths) {
                  _stopMetrics();
                  if (exportedPaths.isNotEmpty) {
                    onFilesExported?.call(exportedPaths);
                  }
                  _isReceiving = false;
                  _status = 'Success! Saved to $dest';
                  _progress = 1.0;
                  _speed = null;
                  notifyListeners();
                  onTransferCompleted?.call(
                    TransferItem(
                      isSend: false,
                      path: dest,
                      ticket: ticketStr,
                      status: 'Completed',
                      size: totalBytes,
                      timestamp: DateTime.now(),
                      files: exportedPaths,
                    ),
                  );
                },
                failed: (error) {
                  _fail(error);
                },
              );
            },
            onError: (Object error) {
              if (_disposed || generation != _generation) return;
              _fail(error.toString());
            },
          );
    } catch (error) {
      if (_disposed || generation != _generation) return;
      _fail(error.toString());
    }
  }

  /// Aborts the running transfer.
  Future<void> cancel() async {
    if (!_isReceiving) return;
    final generation = ++_generation;
    _stopMetrics();
    await _sub?.cancel();
    _sub = null;
    try {
      await _bridge.cancelReceive();
    } catch (_) {
      // The Rust side already stopped; nothing to recover from here.
    }
    if (_disposed || generation != _generation) return;
    _isReceiving = false;
    _status = 'Cancelled';
    _progress = 0.0;
    _speed = null;
    notifyListeners();
  }

  void _setStatus(String status) {
    _status = status;
    notifyListeners();
  }

  void _fail(String error) {
    _stopMetrics();
    _isReceiving = false;
    _error = error;
    _status = 'Failed: $error';
    _speed = null;
    notifyListeners();
  }

  void _updateSpeed(BigInt bytesDownloaded) {
    final now = _now();
    final last = _lastSpeedCalcTime;
    if (last == null) return;
    final msDiff = now.difference(last).inMilliseconds;
    if (msDiff < 800) return;
    final bytesDiff = bytesDownloaded - _lastDownloadedBytes;
    if (bytesDiff >= BigInt.zero && msDiff > 0) {
      _speed = formatSpeed(bytesDiff.toDouble() / (msDiff / 1000.0));
    }
    _lastSpeedCalcTime = now;
    _lastDownloadedBytes = bytesDownloaded;
  }

  /// `1.4 MB/s` in whole-decade units; `512 KB/s` below a megabyte.
  static String formatSpeed(double bytesPerSecond) {
    final mbPerSec = bytesPerSecond / (1024.0 * 1024.0);
    if (mbPerSec >= 1) return '${mbPerSec.toStringAsFixed(1)} MB/s';
    final kbPerSec = bytesPerSecond / 1024.0;
    return '${kbPerSec.toStringAsFixed(0)} KB/s';
  }

  void _startMetrics() {
    _metricsTimer?.cancel();
    _startedAt = _now();
    _lastSpeedCalcTime = _now();
    _lastDownloadedBytes = BigInt.zero;
    _speed = '0 KB/s';
    _elapsed = '00:00';
    _metricsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final startedAt = _startedAt;
      if (!_isReceiving || startedAt == null) return;
      final elapsed = _now().difference(startedAt);
      final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
      final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
      _elapsed = '$minutes:$seconds';
      notifyListeners();
    });
  }

  void _stopMetrics() {
    _metricsTimer?.cancel();
    _metricsTimer = null;
  }

  /// True for the filesystem root and for `/sys` and `/proc` themselves and
  /// anything inside them. Paths that merely share the prefix, such as
  /// `/sys-backups` or `/procurement/incoming`, are allowed.
  static bool _isForbiddenDestination(String dest) {
    final normalized = dest.replaceFirst(RegExp(r'/+$'), '');
    if (normalized.isEmpty) return true;
    for (final root in const ['/sys', '/proc']) {
      if (normalized == root || normalized.startsWith('$root/')) return true;
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _stopMetrics();
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
