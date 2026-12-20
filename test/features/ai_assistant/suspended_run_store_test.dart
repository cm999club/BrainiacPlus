import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_codec.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// O2 (plan 2026-11-13, task 5): one file per office task stopped at a
/// question, only this user's, never bigger than 8 MB, and never a file
/// a newer build wrote thrown away.
void main() {
  late Directory root;
  late Directory dir;
  late JsonFileSuspendedRunStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('suspended_runs');
    dir = Directory('${root.path}/background_runs');
    store = JsonFileSuspendedRunStore(dir);
  });
  tearDown(() => root.deleteSync(recursive: true));

  const run = SuspendedRun(
    conversation: [
      AgentTurn('system', 'regole'),
      AgentTurn('user', 'scegli il DB'),
      AgentTurn('assistant', 'Chiedo.'),
      AgentTurn('user', 'Domande consegnate alla persona.'),
    ],
    request: 1,
    dirty: {'/p'},
    endReason: SegmentEndReason.asked,
  );

  const id = 'bgtask:1789000000000000';

  Future<File> fileOf(String taskId) async => (await store.fileFor(taskId))!;

  test('save then load gives the same run back', () async {
    expect(await store.save(id, run), isTrue);

    final loaded = await store.load(id);

    expect(loaded.lost, isNull);
    final back = loaded.run!;
    expect(back.conversation.map((t) => '${t.role}:${t.content}'), [
      for (final t in run.conversation) '${t.role}:${t.content}',
    ]);
    expect(back.request, 1);
    expect(back.dirty, {'/p'});
    expect(back.endReason, SegmentEndReason.asked);
  });

  test('the file is only this user\'s (0600), and no .tmp is left', () async {
    await store.save(id, run);

    final file = await fileOf(id);
    expect(file.statSync().mode & 0x1ff, 0x180, reason: 'rw------- (0600)');
    expect(dir.listSync().map((e) => e.uri.pathSegments.last), [
      file.uri.pathSegments.last,
    ], reason: 'nothing else in the folder, no .tmp');
  });

  test('a run past 8 MB is not saved, and no file is left', () async {
    final big = SuspendedRun(
      conversation: [
        const AgentTurn('system', 's'),
        AgentTurn('user', 'a' * (9 * 1024 * 1024)),
      ],
      request: 1,
      endReason: SegmentEndReason.asked,
    );

    expect(await store.save(id, big), isFalse);
    expect(await (await fileOf(id)).exists(), isFalse);
    expect(
      dir.existsSync() ? dir.listSync() : const <FileSystemEntity>[],
      isEmpty,
    );
  });

  test('a run too big for the same task drops the older one: it belonged '
      'to an older question', () async {
    await store.save(id, run);
    final big = SuspendedRun(
      conversation: [AgentTurn('user', 'a' * (kSuspendedRunMaxBytes + 1))],
      request: 0,
    );

    expect(await store.save(id, big), isFalse);
    expect((await store.load(id)).lost, ResumeLost.notSaved);
  });

  test('a missing file is notSaved', () async {
    final loaded = await store.load(id);
    expect(loaded.run, isNull);
    expect(loaded.lost, ResumeLost.notSaved);
  });

  test('a file of a newer version is newerFormat, and stays byte for byte '
      'even through a sweep that keeps nothing', () async {
    final file = await fileOf(id);
    file.parent.createSync(recursive: true);
    final text = jsonEncode({
      'format': kSuspendedRunFormat,
      'version': 2,
      'somethingNew': [1, 2, 3],
    });
    file.writeAsStringSync(text);

    final loaded = await store.load(id);
    expect(loaded.run, isNull);
    expect(loaded.lost, ResumeLost.newerFormat);

    await store.sweep(const {});

    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), text);
  });

  test('a broken file is unreadable, and stays where it is', () async {
    final file = await fileOf(id);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('{"format": "brainiac.suspended-run", "vers');

    expect((await store.load(id)).lost, ResumeLost.unreadable);
    expect(file.existsSync(), isTrue);
  });

  test(
    'sweep drops our files of tasks it does not keep, and only those',
    () async {
      const kept = 'bgtask:1';
      const gone = 'bgtask:2';
      await store.save(kept, run);
      await store.save(gone, run);
      final stranger = File('${dir.path}/note.txt')..writeAsStringSync('mia');
      final odd = File('${dir.path}/a b.json')..writeAsStringSync('{}');

      await store.sweep({kept});

      expect(await (await fileOf(kept)).exists(), isTrue);
      expect(await (await fileOf(gone)).exists(), isFalse);
      expect(stranger.existsSync(), isTrue, reason: 'not a name of ours');
      expect(odd.existsSync(), isTrue, reason: 'not a name of ours');
    },
  );

  test('sweep drops our .json.tmp left by a crash once it is older than '
      'kSuspendedRunTmpMaxAge, kept task or not; a recent one and anything '
      'not ours stay', () async {
    dir.createSync(recursive: true);
    final old = DateTime.now().subtract(
      kSuspendedRunTmpMaxAge + const Duration(minutes: 1),
    );
    File put(String name, {DateTime? at}) {
      final f = File('${dir.path}/$name')..writeAsStringSync('{"half');
      if (at != null) f.setLastModifiedSync(at);
      return f;
    }

    final orphan = put('bgtask+1.json.tmp', at: old);
    final orphanKept = put('bgtask+2.json.tmp', at: old);
    final writing = put('bgtask+3.json.tmp');
    final notOurs = put('appunti.json.tmp.bak', at: old);
    final badName = put('non nostro!.json.tmp', at: old);
    final outside = File('${root.path}/fuori.json.tmp')
      ..writeAsStringSync('fuori');
    final link = Link('${dir.path}/bgtask+4.json.tmp')
      ..createSync(outside.path);
    outside.setLastModifiedSync(old);

    await store.sweep({'bgtask:2'});

    expect(orphan.existsSync(), isFalse);
    expect(orphanKept.existsSync(), isFalse);
    expect(writing.existsSync(), isTrue, reason: 'a save may be writing it');
    expect(notOurs.existsSync(), isTrue);
    expect(badName.existsSync(), isTrue);
    expect(link.existsSync(), isTrue, reason: 'links are never followed');
    expect(outside.readAsStringSync(), 'fuori');
  });

  test('delete removes the file, and a second delete is fine', () async {
    await store.save(id, run);
    await store.delete(id);
    expect(await (await fileOf(id)).exists(), isFalse);
    await store.delete(id);
  });

  test('a task id that is not a plain name never becomes a path', () async {
    for (final bad in ['../x', 'a/b', '', 'x' * 81, 'a b', '.', '..']) {
      expect(await store.fileFor(bad), isNull, reason: bad);
      await expectLater(store.save(bad, run), throwsArgumentError);
      expect((await store.load(bad)).lost, ResumeLost.notSaved);
      await store.delete(bad);
    }
    expect(
      root.listSync().map(
        (e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last,
      ),
      everyElement('background_runs'),
      reason: 'nothing written next to the folder',
    );
    expect(
      dir.existsSync() ? dir.listSync() : const <FileSystemEntity>[],
      isEmpty,
    );
  });

  test('two ids that differ only by «:» never share a file', () async {
    final a = await store.fileFor('bgtask:1');
    final b = await store.fileFor('bgtask_1');
    expect(a!.path, isNot(b!.path));
  });

  group('MemorySuspendedRunStore', () {
    test('behaves like the file store for the queue', () async {
      final mem = MemorySuspendedRunStore();
      expect((await mem.load(id)).lost, ResumeLost.notSaved);
      expect(await mem.save(id, run), isTrue);
      expect((await mem.load(id)).run!.request, 1);
      await mem.sweep(const {});
      expect((await mem.load(id)).lost, ResumeLost.notSaved);
      await mem.save(id, run);
      await mem.delete(id);
      expect(mem.saved, isEmpty);
    });
  });
}
