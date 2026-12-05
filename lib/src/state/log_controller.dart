import 'dart:async';

import 'package:flutter/foundation.dart';

import '../rust/api/simple.dart';

/// Polls the Rust in-memory log buffer once a second and keeps the most
/// recent 1,000 lines for the Debug Logs tab.
class LogController extends ChangeNotifier {
  static const int maxLines = 1000;

  final List<String> _logs = [];
  List<String> _snapshot = const [];
  Timer? _timer;
  bool _inFlight = false;
  bool _disposed = false;

  /// Called after new lines are appended, so the view can auto-scroll.
  void Function()? onAppended;

  /// Read-only view of the buffered log lines, rebuilt only when they change.
  List<String> get logs => _snapshot;

  /// Starts the one-second poll loop.
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  Future<void> _poll() async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final newLogs = await getDebugLogs();
      if (newLogs.isNotEmpty && !_disposed) {
        _logs.addAll(newLogs);
        if (_logs.length > maxLines) {
          _logs.removeRange(0, _logs.length - maxLines);
        }
        _refreshSnapshot();
        notifyListeners();
        onAppended?.call();
      }
    } catch (_) {
      // A rejected getDebugLogs future must not surface as an unhandled
      // async error; polling resumes on the next tick.
    } finally {
      _inFlight = false;
    }
  }

  void clear() {
    _logs.clear();
    _refreshSnapshot();
    notifyListeners();
  }

  void _refreshSnapshot() {
    _snapshot = List<String>.unmodifiable(_logs);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
