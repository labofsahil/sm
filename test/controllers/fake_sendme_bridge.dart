import 'dart:async';

import 'package:my_app/src/rust/api/sendme.dart';
import 'package:my_app/src/services/sendme_bridge.dart';

/// In-memory [SendmeBridge] so controller tests never load the native library.
class FakeSendmeBridge implements SendmeBridge {
  final StreamController<SendProgress> sendEvents =
      StreamController<SendProgress>.broadcast();
  final StreamController<ReceiveProgress> receiveEvents =
      StreamController<ReceiveProgress>.broadcast();

  int startSendCalls = 0;
  int stopSendCalls = 0;
  int startReceiveCalls = 0;
  int cancelReceiveCalls = 0;
  String? lastSendPath;
  String? lastDestination;

  List<String> logs = const <String>[];

  @override
  Stream<SendProgress> startSend({
    required String path,
    required String tempDir,
  }) {
    startSendCalls++;
    lastSendPath = path;
    return sendEvents.stream;
  }

  @override
  Future<void> stopSend() async {
    stopSendCalls++;
  }

  @override
  Stream<ReceiveProgress> startReceive({
    required String ticketStr,
    required String tempDir,
    required String destinationDir,
  }) {
    startReceiveCalls++;
    lastDestination = destinationDir;
    return receiveEvents.stream;
  }

  @override
  Future<void> cancelReceive() async {
    cancelReceiveCalls++;
  }

  @override
  Future<List<String>> readDebugLogs() async => logs;

  Future<void> close() async {
    await sendEvents.close();
    await receiveEvents.close();
  }
}
