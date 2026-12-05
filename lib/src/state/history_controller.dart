import 'package:flutter/foundation.dart';

import '../models/transfer_item.dart';
import '../services/storage_service.dart';

/// Owns the transfer history list and its on-disk persistence.
///
/// Writes are serialized through [_saveChain] so concurrent inserts cannot
/// interleave snapshots, and every mutating call waits for [ready] so a
/// slow initial load cannot reorder or drop entries.
///
/// A failed read is remembered in [_loadFailed]. While it stands, nothing is
/// written until the stored rows have been read and merged with the entries
/// this session produced, so an unreadable history file is never replaced by a
/// partial list. [clear] is the one exception: the user asked to discard the
/// stored rows, so it overwrites the file.
class HistoryController extends ChangeNotifier {
  HistoryController({
    Future<List<TransferItem>> Function()? loadHistory,
    Future<void> Function(List<TransferItem> items)? saveHistory,
  })  : _loadHistory = loadHistory ?? StorageService.loadHistory,
        _saveHistory = saveHistory ?? StorageService.saveHistory;

  final Future<List<TransferItem>> Function() _loadHistory;
  final Future<void> Function(List<TransferItem> items) _saveHistory;

  final List<TransferItem> _history = [];
  List<TransferItem> _snapshot = const [];
  Future<void>? _load;
  Future<void> _saveChain = Future.value();
  bool _loadFailed = false;
  bool _disposed = false;

  /// Advanced by [clear]; reads that started earlier discard their result.
  int _clearGeneration = 0;

  /// Read-only view of the history, newest entry first.
  List<TransferItem> get history => _snapshot;

  /// Completes once the initial load has settled.
  Future<void> get ready => _load ?? Future.value();

  /// Loads persisted entries once; later calls return the same future.
  Future<void> load() {
    _load ??= _doLoad();
    return _load!;
  }

  Future<void> _doLoad() async {
    final generation = _clearGeneration;
    try {
      final stored = await _loadHistory();
      if (_disposed || generation != _clearGeneration) return;
      _loadFailed = false;
      _mergeIntoHistory(stored);
      notifyListeners();
    } catch (e) {
      if (generation != _clearGeneration) return;
      _loadFailed = true;
      debugPrint('Failed to load transfer history: $e');
    }
  }

  /// Inserts an entry at the top after any in-flight load has settled.
  Future<void> addEntry(TransferItem item, {bool dedupe = false}) async {
    await ready;
    await _retryFailedLoad();
    if (_disposed) return;
    if (dedupe && _history.any((h) => h.ticket == item.ticket)) return;
    _history.insert(0, item);
    _refreshSnapshot();
    notifyListeners();
    _persist();
  }

  /// Marks the sent entry with [ticket] as stopped, if it exists.
  ///
  /// Receive rows keep their status: cancelling a share tells nothing about a
  /// completed download.
  void markStopped(String? ticket) {
    if (ticket == null) return;
    final index =
        _history.indexWhere((item) => item.isSend && item.ticket == ticket);
    if (index == -1) return;
    _history[index] = _history[index].copyWith(status: 'Stopped');
    _refreshSnapshot();
    notifyListeners();
    _persist();
  }

  Future<void> clear() async {
    await ready;
    if (_disposed) return;
    _clearGeneration++;
    _history.clear();
    _refreshSnapshot();
    // An explicit clear may discard rows the app could not read.
    _loadFailed = false;
    notifyListeners();
    _persist();
  }

  Future<void> remove(TransferItem item) async {
    await ready;
    await _retryFailedLoad();
    if (_disposed) return;
    _history.remove(item);
    _refreshSnapshot();
    notifyListeners();
    _persist();
  }

  /// Re-reads the stored history after a failed load and merges it with the
  /// entries already in memory. Leaves [_loadFailed] set if the retry fails,
  /// and discards the read if Clear ran while it was in flight.
  Future<void> _retryFailedLoad() async {
    if (!_loadFailed) return;
    final generation = _clearGeneration;
    final List<TransferItem> stored;
    try {
      stored = await _loadHistory();
    } catch (e) {
      debugPrint('Stored transfer history is still unreadable: $e');
      return;
    }
    if (_disposed || generation != _clearGeneration) return;
    _loadFailed = false;
    _mergeIntoHistory(stored);
    notifyListeners();
  }

  /// Folds [stored] rows into memory, keeping rows added since the read.
  void _mergeIntoHistory(List<TransferItem> stored) {
    if (stored.isEmpty) {
      _refreshSnapshot();
      return;
    }
    final current = List<TransferItem>.of(_history);
    _history
      ..clear()
      ..addAll(_merge(stored, current));
    _refreshSnapshot();
  }

  void _refreshSnapshot() {
    _snapshot = List<TransferItem>.unmodifiable(_history);
  }

  static String _keyOf(TransferItem item) =>
      '${item.isSend}|${item.ticket}|${item.timestamp.toIso8601String()}'
      '|${item.path}';

  /// Combines [stored] rows with [memory] rows, newest first, without
  /// duplicates. Memory wins when the same transfer appears in both.
  static List<TransferItem> _merge(
    List<TransferItem> stored,
    List<TransferItem> memory,
  ) {
    final seen = <String>{};
    final merged = <TransferItem>[];
    for (final item in [...memory, ...stored]) {
      if (seen.add(_keyOf(item))) merged.add(item);
    }
    merged.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return merged;
  }

  void _persist() {
    _saveChain = _saveChain.then((_) async {
      if (_loadFailed) {
        final generation = _clearGeneration;
        final List<TransferItem> stored;
        try {
          stored = await _loadHistory();
        } catch (e) {
          debugPrint('Keeping stored transfer history untouched: $e');
          return;
        }
        // A Clear that ran during the read owns the file now: the entries this
        // save carries are newer, so write them without restoring old rows.
        if (generation == _clearGeneration) {
          _loadFailed = false;
          _mergeIntoHistory(stored);
          if (!_disposed) notifyListeners();
        }
      }
      try {
        await _saveHistory(List<TransferItem>.unmodifiable(_history));
      } catch (e) {
        debugPrint('Failed to save transfer history: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
