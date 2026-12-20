import 'dart:io';
import 'dart:isolate';

import 'package:brainiac_plus/core/services/atomic_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atomic_file_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  List<String> names(Directory d) => [
    for (final e in d.listSync()) e.uri.pathSegments.lastWhere((s) => s != ''),
  ]..sort();

  test('writes, replaces and leaves no .tmp', () async {
    final file = File('${dir.path}/cache.json');
    await writeStringAtomic(file, 'first');
    expect(await file.readAsString(), 'first');
    await writeStringAtomic(file, 'second, longer than the first');
    expect(await file.readAsString(), 'second, longer than the first');
    await writeStringAtomic(file, '2nd');
    expect(await file.readAsString(), '2nd');
    expect(names(dir), ['cache.json']);
  });

  test('creates the parent folder', () async {
    final file = File('${dir.path}/a/b/cache.json');
    await writeStringAtomic(file, 'deep');
    expect(await file.readAsString(), 'deep');
    expect(names(Directory('${dir.path}/a/b')), ['cache.json']);
  });

  test('two writes at once never leave a mixed file', () async {
    final file = File('${dir.path}/cache.json');
    // Different lengths: two writers sharing one temporary file would leave
    // the short one's text over the long one's tail.
    final long = 'a' * 400000;
    final short = 'b' * 100000;
    for (var round = 0; round < 5; round++) {
      await Future.wait([
        writeStringAtomic(file, long),
        writeStringAtomic(file, short),
      ]);
      expect(await file.readAsString(), anyOf(long, short));
      expect(names(dir), ['cache.json']);
    }
  });

  test('two isolates of one process never share a temporary file', () async {
    // The pid is the process's and the counter the isolate's: two isolates
    // would both name their first write `<path>.<pid>.1.tmp`, unless a tag
    // of the isolate's own is in the name.
    final temps = await Future.wait([
      Isolate.run(() => atomicTempPath('/x/cache.json')),
      Isolate.run(() => atomicTempPath('/x/cache.json')),
    ]);
    expect(temps[0], isNot(temps[1]));
    for (final name in temps) {
      expect(name, startsWith('/x/cache.json.$pid.'));
      expect(name, endsWith('.1.tmp'));
    }
    expect(
      atomicTempPath('/x/cache.json'),
      isNot(atomicTempPath('/x/cache.json')),
      reason: 'in one isolate the counter tells two writes apart',
    );
  });

  test('two isolates writing at once leave a whole file', () async {
    final path = '${dir.path}/cache.json';
    final long = 'a' * 400000;
    final short = 'b' * 100000;
    // Both isolates wait for the same instant, so their writes overlap.
    final start = DateTime.now().add(const Duration(milliseconds: 500));
    Future<void> writer(String text) => Isolate.run(() async {
      await Future<void>.delayed(start.difference(DateTime.now()));
      for (var i = 0; i < 25; i++) {
        await writeStringAtomic(File(path), text);
      }
    });
    await Future.wait([writer(long), writer(short)]);
    expect(await File(path).readAsString(), anyOf(long, short));
    expect(names(dir), ['cache.json']);
  });
}
