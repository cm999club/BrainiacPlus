import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/features/dashboard/machine/cache_cleaner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late Directory cache;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cache_cleaner_');
    cache = Directory('${tmp.path}/.cache')..createSync();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  void writeBytes(String path, int n) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(n, 1));
  }

  test('elenca le cartelle figlie col loro peso, dalla più grande', () async {
    writeBytes('${cache.path}/pip/a.whl', 1000);
    writeBytes('${cache.path}/pip/b.whl', 500);
    writeBytes('${cache.path}/npm/c.tgz', 300);
    writeBytes('${cache.path}/loose.txt', 9999); // un file, non una cartella

    final list = await CacheCleaner(cache).list();

    expect(list.map((e) => e.name), ['pip', 'npm']);
    expect(list.first.bytes, 1500);
    expect(list.last.bytes, 300);
  });

  test('un symlink dentro la cache non si segue né si elenca', () async {
    final outside = Directory('${tmp.path}/outside')..createSync();
    writeBytes('${outside.path}/secret.bin', 4000);
    Link('${cache.path}/trap').createSync(outside.path);

    final list = await CacheCleaner(cache).list();

    expect(list.map((e) => e.name), isNot(contains('trap')));
  });

  test('svuota una cartella della cache, e la cache resta', () async {
    writeBytes('${cache.path}/pip/a.whl', 1000);
    final cleaner = CacheCleaner(cache);
    final entry = (await cleaner.list()).single;

    final result = await cleaner.clear(entry);

    expect(result.ok, isTrue);
    expect(result.freedBytes, 1000);
    expect(Directory('${cache.path}/pip').existsSync(), isFalse);
    expect(cache.existsSync(), isTrue);
  });

  test('non cancella mai la cache stessa, né niente fuori da essa', () async {
    final outside = Directory('${tmp.path}/outside')..createSync();
    writeBytes('${outside.path}/keep.bin', 10);
    final cleaner = CacheCleaner(cache);

    final rootEntry = CacheEntry(name: '.cache', path: cache.path, bytes: 0);
    final outsideEntry = CacheEntry(
      name: 'outside',
      path: outside.path,
      bytes: 0,
    );
    final dotDot = CacheEntry(
      name: '..',
      path: '${cache.path}/../outside',
      bytes: 0,
    );

    for (final e in [rootEntry, outsideEntry, dotDot]) {
      final r = await cleaner.clear(e);
      expect(r.ok, isFalse, reason: e.path);
      expect(r.error, isNotNull);
    }
    expect(outside.existsSync(), isTrue);
    expect(cache.existsSync(), isTrue);
  });

  test('un symlink nella cache non viene svuotato seguendolo', () async {
    final outside = Directory('${tmp.path}/outside')..createSync();
    writeBytes('${outside.path}/keep.bin', 10);
    Link('${cache.path}/trap').createSync(outside.path);
    final entry = CacheEntry(
      name: 'trap',
      path: '${cache.path}/trap',
      bytes: 0,
    );

    final result = await CacheCleaner(cache).clear(entry);

    expect(result.ok, isFalse);
    expect(File('${outside.path}/keep.bin').existsSync(), isTrue);
  });

  test('su un Mac la cache è in Library/Caches, altrove in .cache', () {
    expect(
      cacheFolderOf(HostOs.macos, home: '/Users/me'),
      '/Users/me/Library/Caches',
    );
    expect(cacheFolderOf(HostOs.linux, home: '/home/me'), '/home/me/.cache');
  });
}
