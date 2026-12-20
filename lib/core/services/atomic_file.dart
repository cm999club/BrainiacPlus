/// A file written in place is truncated first and filled over several turns
/// of the event loop: a quit, a crash or a reader in between finds it half
/// written. Written beside it and renamed over it, the file always holds a
/// whole content, the old one or the new one.
library;

import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// The writes started by this isolate so far: each takes its own number, so
/// two writes of the same file in one isolate never share a temporary file.
int _writes = 0;

/// Sixteen random hex digits, drawn once by each isolate: a static is
/// per-isolate, while the pid is the process's, so two isolates of one
/// process (an isolate that saves a cache, the UI isolate) would otherwise
/// both name their first write `<path>.<pid>.1.tmp`.
final String _isolateTag = () {
  final random = Random.secure();
  return [
    for (var i = 0; i < 8; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}();

/// The temporary path of the next write of [path]:
/// `<path>.<pid>.<tag>.<n>.tmp`, where the tag is random per isolate and `n`
/// counts the writes of this isolate.
@visibleForTesting
String atomicTempPath(String path) =>
    '$path.$pid.$_isolateTag.${++_writes}.tmp';

/// Writes [content] to [file] whole or not at all.
///
/// The parent folder is created; the text goes to a temporary file beside
/// [file] (see [atomicTempPath]: named by the process, by the isolate and by
/// the write, so no two writers share one), flushed, then renamed over
/// [file]. Two callers at once each rename a complete file, and the last
/// rename wins. On a failure the temporary file is removed and the error is
/// thrown.
Future<void> writeStringAtomic(File file, String content) async {
  await file.parent.create(recursive: true);
  final temp = File(atomicTempPath(file.path));
  try {
    await temp.writeAsString(content, flush: true);
    await temp.rename(file.path);
  } catch (_) {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (_) {
      // The error that matters is the write's.
    }
    rethrow;
  }
}
