import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/src/controllers/history_controller.dart';
import 'package:my_app/src/models/transfer_item.dart';

class _FakeStore implements HistoryStore {
  _FakeStore({this.initial = const <TransferItem>[]});

  final List<TransferItem> initial;
  List<TransferItem> saved = const <TransferItem>[];

  @override
  Future<List<TransferItem>> load() async => initial;

  @override
  Future<void> save(List<TransferItem> items) async => saved = items;
}

TransferItem _item(String ticket, {bool isSend = true}) => TransferItem(
  isSend: isSend,
  path: '/data/$ticket',
  ticket: ticket,
  status: isSend ? 'Sharing' : 'Completed',
  size: BigInt.from(10),
  timestamp: DateTime(2026, 1, 1),
  files: ['/data/$ticket'],
);

void main() {
  test('loads saved entries before the newest one', () async {
    final store = _FakeStore(initial: [_item('old')]);
    final controller = HistoryController(store: store);
    addTearDown(controller.dispose);

    await controller.load();
    await controller.add(_item('new'));
    await pumpEventQueue();

    expect(controller.items.map((item) => item.ticket), ['new', 'old']);
    expect(store.saved.map((item) => item.ticket), ['new', 'old']);
  });

  test('dedupe keeps one entry per ticket', () async {
    final controller = HistoryController(store: _FakeStore());
    addTearDown(controller.dispose);

    await controller.add(_item('same'), dedupe: true);
    await controller.add(_item('same'), dedupe: true);
    await controller.add(_item('same'));

    expect(controller.items.length, 2);
  });

  test('receives are kept even with the same ticket', () async {
    final controller = HistoryController(store: _FakeStore());
    addTearDown(controller.dispose);

    await controller.add(_item('ticket'));
    await controller.add(_item('ticket', isSend: false));

    expect(controller.items.length, 2);
  });

  test('markStopped flips only the matching share', () async {
    final controller = HistoryController(store: _FakeStore());
    addTearDown(controller.dispose);

    await controller.add(_item('ticket-1'));
    await controller.add(_item('ticket-2'));

    await controller.markStopped('ticket-1');
    await pumpEventQueue();

    expect(controller.items.first.status, 'Sharing');
    expect(
      controller.items.firstWhere((item) => item.ticket == 'ticket-1').status,
      'Stopped',
    );
  });

  test('remove deletes the entry by identity', () async {
    final controller = HistoryController(store: _FakeStore());
    addTearDown(controller.dispose);

    final keep = _item('keep');
    await controller.add(_item('drop'));
    await controller.add(keep);

    await controller.remove(keep);

    expect(controller.items.map((item) => item.ticket), ['drop']);
  });

  test('clear empties the list and the store', () async {
    final store = _FakeStore();
    final controller = HistoryController(store: store);
    addTearDown(controller.dispose);

    await controller.add(_item('one'));
    await controller.clear();
    await pumpEventQueue();

    expect(controller.items, isEmpty);
    expect(store.saved, isEmpty);
  });

  test('a failing store never breaks the in-memory list', () async {
    final controller = HistoryController(store: _FailingStore());
    addTearDown(controller.dispose);

    await controller.load();
    await controller.add(_item('kept'));
    await pumpEventQueue();

    expect(controller.items.single.ticket, 'kept');
  });
}

class _FailingStore implements HistoryStore {
  @override
  Future<List<TransferItem>> load() async => throw const FileSystemFailure();

  @override
  Future<void> save(List<TransferItem> items) async =>
      throw const FileSystemFailure();
}

class FileSystemFailure implements Exception {
  const FileSystemFailure();
}
