import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class FolderStats {
  final int fileCount;
  final int totalBytes;

  const FolderStats({required this.fileCount, required this.totalBytes});
}

class StorageService {
  static const MethodChannel _channel = MethodChannel('com.sendme.app/storage');

  /// Check whether the app has external storage permissions (or All Files Access on Android 11+).
  static Future<bool> checkStoragePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final bool? granted = await _channel.invokeMethod<bool>(
        'checkStoragePermission',
      );
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Request storage permission from the user (launches All Files Access settings or runtime permission).
  static Future<bool> requestStoragePermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'requestStoragePermission',
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Trigger Android MediaScanner so downloaded files show up in Gallery/Files apps.
  static Future<void> scanFiles(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return;
    try {
      await _channel.invokeMethod('scanFiles', {'paths': paths});
    } catch (_) {}
  }

  /// Launch Android system intent to open a folder.
  static Future<bool> openFolder(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final bool? success = await _channel.invokeMethod<bool>('openFolder', {
        'path': path,
      });
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Resolves the platform Sendme folder downloads are saved into by default.
  ///
  /// On Android the public `Download/Sendme` folder wins when it accepts
  /// writes; otherwise app-specific external storage is used, then app
  /// documents. Other platforms use the downloads directory, then documents.
  /// Only when none of them is writable does this return null, so the caller
  /// can ask the user to pick a folder.
  static Future<String?> defaultDownloadDirectory() async {
    if (Platform.isAndroid) {
      try {
        final String? publicDir = await _channel.invokeMethod<String>(
          'defaultDownloadDirectory',
        );
        if (publicDir != null && publicDir.isNotEmpty) {
          final String? path = await _prepareFolder(publicDir);
          if (path != null) return path;
        }
      } catch (_) {
        // Fall through to app-specific storage.
      }
      try {
        final Directory? external = await getExternalStorageDirectory();
        if (external != null) {
          final String? path = await _prepareFolder(_sendmeIn(external));
          if (path != null) return path;
        }
      } catch (_) {
        // Fall through to app documents.
      }
    } else {
      try {
        final Directory? downloads = await getDownloadsDirectory();
        if (downloads != null) {
          final String? path = await _prepareFolder(_sendmeIn(downloads));
          if (path != null) return path;
        }
      } catch (_) {
        // Fall through to app documents.
      }
    }
    try {
      final Directory documents = await getApplicationDocumentsDirectory();
      return await _prepareFolder(_sendmeIn(documents));
    } catch (_) {
      return null;
    }
  }

  static String _sendmeIn(Directory base) =>
      '${base.path}${Platform.pathSeparator}Sendme';

  static Future<String?> _prepareFolder(String path) async {
    try {
      final Directory dir = Directory(path);
      if (!await dir.exists()) await dir.create(recursive: true);
      return await isWritableFolder(path) ? path : null;
    } catch (_) {
      return null;
    }
  }

  /// Checks that [folder] accepts writes without touching anything already in
  /// it: the probe lives in a uniquely named temporary subdirectory that is
  /// removed again in a `finally` block.
  @visibleForTesting
  static Future<bool> isWritableFolder(String folder) async {
    Directory? probeDir;
    try {
      final String name =
          '.sendme_probe_${DateTime.now().microsecondsSinceEpoch}'
          '_${_probeSequence++}';
      probeDir = Directory('$folder${Platform.pathSeparator}$name');
      await probeDir.create();
      await File(
        '${probeDir.path}${Platform.pathSeparator}probe',
      ).writeAsString('');
      return true;
    } catch (_) {
      return false;
    } finally {
      final Directory? created = probeDir;
      if (created != null) {
        try {
          await created.delete(recursive: true);
        } catch (_) {
          // Best effort: a leftover empty probe folder is harmless.
        }
      }
    }
  }

  static int _probeSequence = 0;

  /// Scan a folder to compute total files and total byte size.
  static Future<FolderStats> inspectFolder(String folderPath) async {
    int count = 0;
    int totalBytes = 0;
    try {
      final dir = Directory(folderPath);
      if (await dir.exists()) {
        await for (final entity
            in dir
                .list(recursive: true, followLinks: false)
                .handleError((Object _) {})) {
          if (entity is File) {
            count++;
            try {
              totalBytes += await entity.length();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    return FolderStats(fileCount: count, totalBytes: totalBytes);
  }

  /// Format dynamic byte values (BigInt, int, num, double) into human readable strings.
  static String formatBytes(dynamic bytes) {
    if (bytes == null) return '0 B';
    double size;
    if (bytes is BigInt) {
      size = bytes.toDouble();
    } else if (bytes is num) {
      size = bytes.toDouble();
    } else {
      return '0 B';
    }
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    int i = 0;
    while (size >= 1024 && i < suffixes.length - 1) {
      size /= 1024;
      i++;
    }
    return '${size.toStringAsFixed(2)} ${suffixes[i]}';
  }
}
