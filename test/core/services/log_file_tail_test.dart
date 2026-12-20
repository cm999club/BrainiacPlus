import 'dart:io';

import 'package:brainiac_plus/core/services/log_file_tail.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('log_tail'));
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'a short file comes back whole, with when it was last written',
    () async {
      final f = File('${dir.path}/a.log')..writeAsStringSync('uno\ndue\n');
      final t = (await LogFileTail.read(f.path))!;
      expect(t.text, 'uno\ndue\n');
      expect(t.modified, f.lastModifiedSync());
    },
  );

  test('a long file: only the end, starting on a whole line', () async {
    final f = File(
      '${dir.path}/b.log',
    )..writeAsStringSync([for (var i = 0; i < 1000; i++) 'riga $i'].join('\n'));
    final t = (await LogFileTail.read(f.path, maxBytes: 100))!;
    expect(t.text.length, lessThanOrEqualTo(100));
    expect(t.text.split('\n').first, startsWith('riga '));
    expect(t.text, endsWith('riga 999'));
  });

  test('no file: null', () async {
    expect(await LogFileTail.read('${dir.path}/missing.log'), isNull);
  });
}
