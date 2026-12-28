import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class PasteCancelled implements Exception {}

/// Progress and cancellation for one copy/move run. Listen to it for updates.
class PasteJob extends ChangeNotifier {
  PasteJob({required this.isCut, required this.totalItems});

  final bool isCut;
  final int totalItems;
  int itemIndex = 0;
  String currentName = '';
  int totalBytes = 0;
  int doneBytes = 0;
  bool cancelRequested = false;
  bool finished = false;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  /// Null while the size is still unknown.
  double? get fraction => totalBytes <= 0 ? null : (doneBytes / totalBytes).clamp(0.0, 1.0);

  void cancel() {
    cancelRequested = true;
    notifyListeners();
  }

  void startItem(int index, String name) {
    itemIndex = index;
    currentName = name;
    notifyListeners();
  }

  void finish() {
    finished = true;
    notifyListeners();
  }

  void checkCancelled() {
    if (cancelRequested) throw PasteCancelled();
  }

  static Future<int> sizeOf(String path) async {
    var total = 0;
    try {
      if (await Directory(path).exists()) {
        await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
          if (e is File) total += await e.length();
        }
      } else {
        total = await File(path).length();
      }
    } on FileSystemException catch (e) {
      debugPrint('Size check failed for $path: $e');
    }
    return total;
  }

  /// Copies a file or folder to [to], which must not exist yet.
  Future<void> copy(String from, String to) async {
    checkCancelled();
    if (await Directory(from).exists()) {
      await Directory(to).create(recursive: true);
      await for (final e in Directory(from).list(followLinks: false)) {
        await copy(e.path, p.join(to, p.basename(e.path)));
      }
    } else {
      await _copyFile(File(from), File(to));
    }
  }

  Future<void> _copyFile(File from, File to) async {
    final input = await from.open();
    try {
      final output = await to.open(mode: FileMode.write);
      try {
        final buffer = Uint8List(1024 * 1024);
        while (true) {
          checkCancelled();
          final read = await input.readInto(buffer);
          if (read <= 0) break;
          await output.writeFrom(buffer, 0, read);
          doneBytes += read;
          final now = DateTime.now();
          if (now.difference(_lastTick).inMilliseconds > 100) {
            _lastTick = now;
            notifyListeners();
          }
        }
      } finally {
        await output.close();
      }
    } finally {
      await input.close();
    }
    try {
      await to.setLastModified(await from.lastModified());
    } on FileSystemException catch (e) {
      debugPrint('Could not keep modified time for ${to.path}: $e');
    }
  }
}
