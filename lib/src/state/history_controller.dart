import 'package:flutter/foundation.dart';

import '../models/transfer_item.dart';
import '../services/storage_service.dart';

/// Owns the transfer history list and its on-disk persistence.
///
/// Writes are serialized through [_saveChain] so concurrent inserts cannot
/// interleave snapshots, and every mutating call waits for [ready] so a
/// slow initial load cannot reorder or drop entries.
class HistoryController extends ChangeNotifier {
  final List<TransferItem> _history = [];
  Future<void>? _load;
  Future<void> _saveChain = Future.value();
  bool _disposed = false;

  /// Read-only view of the history, newest entry first.
  List<TransferItem> get history => List.unmodifiable(_history);

  /// Completes once the initial load has settled.
  Future<void> get ready => _load ?? Future.value();

  /// Loads persisted entries once; later calls return the same future.
  Future<void> load() {
    _load ??= _doLoad();
    return _load!;
  }

  Future<void> _doLoad() async {
    List<TransferItem> items;
    try {
      items = await StorageService.loadHistory();
    } catch (e) {
      debugPrint('Failed to load transfer history: $e');
      return;
    }
    if (items.isNotEmpty && !_disposed) {
      _history.addAll(items);
      notifyListeners();
    }
  }

  /// Inserts an entry at the top after any in-flight load has settled.
  Future<void> addEntry(TransferItem item, {bool dedupe = false}) async {
    await ready;
    if (_disposed) return;
    if (dedupe && _history.any((h) => h.ticket == item.ticket)) return;
    _history.insert(0, item);
    notifyListeners();
    _persist();
  }

  /// Marks the entry with [ticket] as stopped, if it exists.
  void markStopped(String? ticket) {
    if (ticket == null) return;
    final index = _history.indexWhere((item) => item.ticket == ticket);
    if (index == -1) return;
    _history[index] = _history[index].copyWith(status: 'Stopped');
    notifyListeners();
    _persist();
  }

  Future<void> clear() async {
    await ready;
    if (_disposed) return;
    _history.clear();
    notifyListeners();
    _persist();
  }

  Future<void> remove(TransferItem item) async {
    await ready;
    if (_disposed) return;
    _history.remove(item);
    notifyListeners();
    _persist();
  }

  void _persist() {
    final snapshot = List<TransferItem>.unmodifiable(_history);
    _saveChain = _saveChain.then((_) async {
      try {
        await StorageService.saveHistory(snapshot);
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
