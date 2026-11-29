import 'dart:async';

import 'package:flutter/foundation.dart';

/// Polls the Rust log buffer and exposes it as append-only lines.
///
/// Polling is stopped while the app is not resumed so a backgrounded client
/// does not wake the CPU every second for logs nobody is looking at.
class LogsController extends ChangeNotifier {
  LogsController({
    required Future<List<String>> Function() read,
    Duration pollInterval = const Duration(seconds: 1),
    int maxLines = 1000,
  }) : _read = read,
       _pollInterval = pollInterval,
       _maxLines = maxLines;

  final Future<List<String>> Function() _read;
  final Duration _pollInterval;
  final int _maxLines;

  final List<String> _lines = [];
  Timer? _timer;
  bool _enabled = false;
  bool _appResumed = true;
  bool _pollInFlight = false;
  bool _disposed = false;
  int _revision = 0;

  /// Snapshot of the collected lines, oldest first.
  List<String> get lines => List<String>.unmodifiable(_lines);

  bool get isEmpty => _lines.isEmpty;

  /// Increments every time new lines arrive, so a view can follow the tail.
  int get revision => _revision;

  bool get isPolling => _timer != null;

  void start() {
    _enabled = true;
    _syncTimer();
    unawaited(_poll());
  }

  void stop() {
    _enabled = false;
    _syncTimer();
  }

  /// Pauses polling when the app leaves the foreground and resumes it on
  /// return.
  void setAppResumed(bool resumed) {
    if (_appResumed == resumed) return;
    _appResumed = resumed;
    _syncTimer();
  }

  void clear() {
    if (_lines.isEmpty) return;
    _lines.clear();
    notifyListeners();
  }

  void _syncTimer() {
    if (_enabled && _appResumed) {
      _timer ??= Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _poll() async {
    if (_pollInFlight || _disposed) return;
    _pollInFlight = true;
    try {
      final newLines = await _read();
      if (_disposed || newLines.isEmpty) return;
      _lines.addAll(newLines);
      if (_lines.length > _maxLines) {
        _lines.removeRange(0, _lines.length - _maxLines);
      }
      _revision++;
      notifyListeners();
    } catch (_) {
      // A rejected read must not surface as an unhandled async error;
      // polling resumes on the next tick.
    } finally {
      _pollInFlight = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
