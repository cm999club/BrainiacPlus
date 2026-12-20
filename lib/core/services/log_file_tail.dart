import 'dart:convert';
import 'dart:io';

/// The end of a log file, read directly: the control scripts' `log` gives
/// 30 lines, and on Qwen 30 lines are a minute and a half of progress
/// ticks. Reading the file itself gives hours of history for the same cost.
class LogFileTail {
  LogFileTail._();

  /// The last [maxBytes] of [path] (starting on a whole line) and when the
  /// file was last written; null when there is no such file.
  static Future<({String text, DateTime modified})?> read(
    String path, {
    int maxBytes = 512 * 1024,
  }) async {
    final file = File(path);
    RandomAccessFile? raf;
    try {
      if (!await file.exists()) return null;
      final modified = await file.lastModified();
      raf = await file.open();
      final length = await raf.length();
      final start = length > maxBytes ? length - maxBytes : 0;
      await raf.setPosition(start);
      var text = utf8.decode(
        await raf.read(length - start),
        allowMalformed: true,
      );
      // Cut in the middle of a line: drop the half line.
      if (start > 0) {
        final nl = text.indexOf('\n');
        text = nl < 0 ? '' : text.substring(nl + 1);
      }
      return (text: text, modified: modified);
    } on FileSystemException {
      return null;
    } finally {
      await raf?.close();
    }
  }
}
