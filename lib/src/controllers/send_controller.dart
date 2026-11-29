import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/transfer_item.dart';
import '../rust/api/sendme.dart';
import '../services/sendme_bridge.dart';
import '../services/storage_service.dart';

/// Owns the sharing side of the app: what is selected, the Rust send stream and
/// the state the Share tab renders.
class SendController extends ChangeNotifier {
  SendController({
    required SendmeBridge bridge,
    required Future<String> Function() tempDirectory,
    this.onShareStarted,
    this.onShareStopped,
  }) : _bridge = bridge,
       _tempDirectory = tempDirectory;

  final SendmeBridge _bridge;
  final Future<String> Function() _tempDirectory;

  /// Called once a ticket exists for the running share.
  final Future<void> Function(TransferItem item)? onShareStarted;

  /// Called when the running share is stopped by the user.
  final Future<void> Function(String ticket)? onShareStopped;

  String? _path;
  FolderStats? _folderStats;
  bool _isSending = false;
  bool _isImporting = false;
  bool _isPreparing = false;
  String? _ticket;
  String _status = '';
  double _progress = 0;
  String? _error;
  StreamSubscription<SendProgress>? _sub;
  Future<void>? _shareStarted;
  int _generation = 0;
  bool _disposed = false;

  String? get path => _path;

  FolderStats? get folderStats => _folderStats;

  bool get isSending => _isSending;

  bool get isImporting => _isImporting;

  String? get ticket => _ticket;

  String get status => _status;

  double get progress => _progress;

  String? get error => _error;

  /// Picks a file ([stats] null) or folder (with its inspected [stats]).
  void select(String path, {FolderStats? stats}) {
    _path = path;
    _folderStats = stats;
    _error = null;
    notifyListeners();
  }

  void clearSelection() {
    if (_path == null && _error == null) return;
    _path = null;
    _folderStats = null;
    _error = null;
    notifyListeners();
  }

  /// Surfaces a picker failure next to the selection area.
  void reportError(String message) {
    _error = message;
    notifyListeners();
  }

  /// Imports [path] into the blob store and starts publishing a ticket.
  Future<void> start() async {
    if (_isSending || _isImporting || _isPreparing) return;
    final generation = ++_generation;
    final path = _path;
    if (path == null || path == '/' || path == '\\') {
      _error = 'Select a file or folder to share first.';
      notifyListeners();
      return;
    }

    _error = null;
    _isPreparing = true;
    _isImporting = true;
    _progress = 0;
    _status = 'Preparing...';
    notifyListeners();

    var totalSize = BigInt.zero;
    try {
      final tempDir = await _tempDirectory();
      if (_disposed || generation != _generation) return;
      _sub = _bridge
          .startSend(path: path, tempDir: tempDir)
          .listen(
            (event) {
              if (_disposed || generation != _generation) return;
              event.when(
                importing: (fileName, bytesDone, bytesTotal) {
                  _isImporting = true;
                  _status = 'Importing: $fileName';
                  _progress = bytesTotal > BigInt.zero
                      ? bytesDone.toDouble() / bytesTotal.toDouble()
                      : 0.0;
                  notifyListeners();
                },
                importDone: (size) {
                  totalSize = size;
                  _isImporting = false;
                  _status = 'Import complete. Sharing...';
                  _progress = 1.0;
                  notifyListeners();
                },
                startingEndpoint: () {
                  _status = 'Starting Iroh node...';
                  _progress = 0.0;
                  notifyListeners();
                },
                sharing: (ticket) {
                  _isImporting = false;
                  _isPreparing = false;
                  _isSending = true;
                  _ticket = ticket;
                  _status = 'Active & Available';
                  _progress = 1.0;
                  notifyListeners();
                  _shareStarted = _recordShareStart(
                    TransferItem(
                      isSend: true,
                      path: path,
                      ticket: ticket,
                      status: 'Sharing',
                      size: totalSize,
                      timestamp: DateTime.now(),
                      files: [path],
                    ),
                  );
                },
                failed: (error) {
                  _isImporting = false;
                  _isPreparing = false;
                  _isSending = false;
                  _error = error;
                  _status = 'Failed: $error';
                  notifyListeners();
                },
              );
            },
            onError: (Object error) {
              if (_disposed || generation != _generation) return;
              _isImporting = false;
              _isPreparing = false;
              _isSending = false;
              _error = error.toString();
              _status = 'Error: $error';
              notifyListeners();
            },
          );
    } catch (error) {
      if (_disposed || generation != _generation) return;
      _isImporting = false;
      _isPreparing = false;
      _isSending = false;
      _error = error.toString();
      _status = 'Error: $error';
      notifyListeners();
    }
  }

  /// Keeps the history write for a fresh share so [stop] can wait for the entry
  /// to exist before marking the same ticket stopped.
  Future<void>? _recordShareStart(TransferItem item) {
    final onShareStarted = this.onShareStarted;
    if (onShareStarted == null) return null;
    return onShareStarted(item).catchError((Object error) {
      debugPrint('Failed to record the share in history: $error');
    });
  }

  /// Stops publishing and gives the Rust node back.
  Future<void> stop() async {
    final ticket = _ticket;
    final shareStarted = _shareStarted;
    _shareStarted = null;
    final generation = ++_generation;
    await _sub?.cancel();
    _sub = null;
    try {
      await _bridge.stopSend();
    } catch (error) {
      debugPrint('Failed to stop sharing: $error');
    }
    if (_disposed) return;
    if (generation == _generation) {
      _isSending = false;
      _isImporting = false;
      _ticket = null;
      _progress = 0.0;
      _status = '';
      notifyListeners();
    }
    if (ticket != null) {
      await shareStarted;
      if (_disposed) return;
      await onShareStopped?.call(ticket);
    }
    if (generation == _generation) _isPreparing = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
