import '../rust/api/sendme.dart' as rust;
import '../rust/api/sendme.dart' show ReceiveProgress, SendProgress;
import '../rust/api/simple.dart' as rust_logs;

/// The slice of the Rust backend the UI depends on.
///
/// Transfer state lives in `SendController` / `ReceiveController`; this seam
/// keeps those controllers free of the generated flutter_rust_bridge API so
/// they can be unit tested with a fake instead of the native library.
abstract class SendmeBridge {
  Stream<SendProgress> startSend({
    required String path,
    required String tempDir,
  });

  Future<void> stopSend();

  Stream<ReceiveProgress> startReceive({
    required String ticketStr,
    required String tempDir,
    required String destinationDir,
  });

  Future<void> cancelReceive();

  Future<List<String>> readDebugLogs();
}

/// [SendmeBridge] backed by the live Rust library.
class RustSendmeBridge implements SendmeBridge {
  const RustSendmeBridge();

  @override
  Stream<SendProgress> startSend({
    required String path,
    required String tempDir,
  }) => rust.startSend(path: path, tempDir: tempDir);

  @override
  Future<void> stopSend() => rust.stopSend();

  @override
  Stream<ReceiveProgress> startReceive({
    required String ticketStr,
    required String tempDir,
    required String destinationDir,
  }) => rust.startReceive(
    ticketStr: ticketStr,
    tempDir: tempDir,
    destinationDir: destinationDir,
  );

  @override
  Future<void> cancelReceive() => rust.cancelReceive();

  @override
  Future<List<String>> readDebugLogs() => rust_logs.getDebugLogs();
}
