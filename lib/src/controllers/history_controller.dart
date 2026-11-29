import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/transfer_item.dart';
import '../services/storage_service.dart';

/// Persistent backing for the transfer history.
abstract class HistoryStore {
  Future<List<TransferItem>> load();

  Future<void> save(List<TransferItem> items);
}

/// Stores history in the app support directory through [StorageService].
class FileHistoryStore implements HistoryStore {
  const FileHistoryStore();

  @override
  Future<List<TransferItem>> load() => StorageService.loadHistory();

  @override
  Future<void> save(List<TransferItem> items) =>
      StorageService.saveHistory(items);
}

/// Owns the transfer history list and its persistence.
///
/// Entries are inserted newest first. Writes are serialised so a slow save can
/// never overwrite a newer one, and a failed write never drops the in-memory
/// list.
class HistoryController extends ChangeNotifier {
  HistoryController({HistoryStore store = const FileHistoryStore()})
    : _store = store;

  final HistoryStore _store;
  final List<TransferItem> _items = [];
  Future<void>? _load;
  Future<void> _saveChain = Future<void>.value();
  bool _disposed = false;

  List<TransferItem> get items => List<TransferItem>.unmodifiable(_items);

  bool get isEmpty => _items.isEmpty;

  /// Loads the saved history once; later adds wait for this so a late load can
  /// never reorder or drop an entry.
  Future<void> load() {
    return _load ??= _loadFromStore();
  }

  Future<void> _loadFromStore() async {
    List<TransferItem> saved;
    try {
      saved = await _store.load();
    } catch (error) {
      debugPrint('Failed to load transfer history: $error');
      return;
    }
    if (saved.isEmpty || _disposed) return;
    _items.insertAll(0, saved);
    notifyListeners();
  }

  Future<void> add(TransferItem item, {bool dedupe = false}) async {
    await load();
    if (_disposed) return;
    if (dedupe && _items.any((entry) => entry.ticket == item.ticket)) return;
    _items.insert(0, item);
    notifyListeners();
    _persist();
  }

  /// Marks the sharing session for [ticket] as stopped.
  Future<void> markStopped(String ticket) async {
    final index = _items.indexWhere(
      (entry) => entry.isSend && entry.ticket == ticket,
    );
    if (index == -1) return;
    _items[index] = _items[index].copyWith(status: 'Stopped');
    notifyListeners();
    _persist();
  }

  Future<void> remove(TransferItem item) async {
    await load();
    if (_disposed || !_items.remove(item)) return;
    notifyListeners();
    _persist();
  }

  Future<void> clear() async {
    if (_disposed) return;
    _items.clear();
    notifyListeners();
    _persist();
  }

  void _persist() {
    final snapshot = List<TransferItem>.unmodifiable(_items);
    _saveChain = _saveChain.then((_) async {
      try {
        await _store.save(snapshot);
      } catch (error) {
        debugPrint('Failed to save transfer history: $error');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
