import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_lock.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §8.6, D11 and §16 commit 7: one memory per vault, one writer at
// a time. An instance with another memory never writes; a lock created
// exclusively, with the pid and the start time of its process, keeps two
// instances apart, and a lock left by a dead process, by a pid since
// reused, or by this very process (its writers go through one queue), is
// taken over.

late Directory dir;
String get root => dir.path;

/// A machine where only the processes in [alive] live, started when it
/// says.
class FakeProbe implements ProcessProbe {
  const FakeProbe(this.alive);
  final Map<int, String> alive;

  @override
  String? startTimeOf(int pid) => alive[pid];
}

/// A machine where every process lives, all started at the same time.
class AllAlive implements ProcessProbe {
  const AllAlive();

  @override
  String? startTimeOf(int pid) => '1';
}

void writeLock(VaultLockOwner owner) {
  File(vaultLockPath(root))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(owner.toJson()));
}

VaultLockOwner lockOwner() => VaultLockOwner.fromJson(
  jsonDecode(File(vaultLockPath(root)).readAsStringSync()),
);

/// Every file and folder under the vault, hidden ones too, with its bytes
/// and its modification time: «no writes» is this map unchanged.
Map<String, String> snapshot() => {
  for (final e in dir.listSync(recursive: true, followLinks: false))
    p.relative(e.path, from: root): e is File
        ? '${e.lastModifiedSync().microsecondsSinceEpoch} '
              '${base64.encode(e.readAsBytesSync())}'
        : 'dir',
};

PlannedFile note(String text) => PlannedFile(
  path: 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md',
  kind: 'run',
  source: 'task:1',
  text: text,
);

VaultReport export(
  String memory, {
  String text = 'A\n',
  VaultLocking locking = const VaultLocking(wait: Duration(milliseconds: 10)),
}) => applyVaultPlan(
  root,
  create: true,
  memory: memory,
  plan: (_) => VaultWork(files: [note(text)]),
  locking: locking,
);

void main() {
  late String memoryA;
  late String memoryB;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vault_lock_test_');
    final memories = Directory.systemTemp.createTempSync('vault_memories_');
    addTearDown(() => memories.deleteSync(recursive: true));
    memoryA = p.join(memories.resolveSymbolicLinksSync(), 'a', 'kg.json');
    memoryB = p.join(memories.resolveSymbolicLinksSync(), 'b', 'kg.json');
    for (final m in [memoryA, memoryB]) {
      File(m)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"nodes": [], "edges": []}');
    }
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('one memory per vault', () {
    test('a vault of another memory: no writes at all, and the report says '
        'whose it is', () {
      expect(export(memoryA).status, VaultExportStatus.exported);
      File(p.join(vaultTmpDir(root), 'avanzo.part'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('x');
      final before = snapshot();

      final report = export(memoryB, text: 'B\n');
      expect(report.status, VaultExportStatus.otherMemory);
      expect(report.otherMemory, memoryA);
      expect(report.written, isEmpty);
      expect(snapshot(), before);
    });

    test('the same memory through a symbolic link is the same memory', () {
      final linked = p.join(p.dirname(p.dirname(memoryA)), 'collegata');
      Link(linked).createSync(p.dirname(memoryA));
      final throughLink = p.join(linked, 'kg.json');

      expect(export(throughLink).status, VaultExportStatus.exported);
      final m = (readVaultManifest(root) as ManifestLoaded).manifest;
      expect(m.memory, memoryA);
      expect(export(memoryA, text: 'B\n').status, VaultExportStatus.exported);
      expect(
        export(throughLink, text: 'C\n').status,
        VaultExportStatus.exported,
      );
    });

    test('a memory file that does not exist yet is named by its resolved '
        'folder', () {
      final fresh = p.join(p.dirname(memoryA), 'nuova.json');
      expect(resolveMemoryPath(fresh), fresh);
      expect(
        resolveMemoryPath(p.join(p.dirname(memoryA), '..', 'a', 'nuova.json')),
        fresh,
      );
    });

    test('«collega a questa memoria» rewrites only the memory field', () {
      export(memoryA);
      final before =
          jsonDecode(File(vaultManifestPath(root)).readAsStringSync())
              as Map<String, Object?>;

      expect(
        relinkVaultMemory(root, memory: memoryB),
        VaultRelinkResult.relinked,
      );
      final after =
          jsonDecode(File(vaultManifestPath(root)).readAsStringSync())
              as Map<String, Object?>;
      expect(after['memory'], memoryB);
      expect({...after}..remove('memory'), {...before}..remove('memory'));

      expect(export(memoryB, text: 'B\n').status, VaultExportStatus.exported);
      expect(export(memoryA).status, VaultExportStatus.otherMemory);
      expect(File(vaultLockPath(root)).existsSync(), isFalse);
    });

    test('«collega» on a folder without a manifest changes nothing', () {
      expect(
        relinkVaultMemory(root, memory: memoryB),
        VaultRelinkResult.noManifest,
      );
      expect(dir.listSync(), isEmpty);
    });
  });

  group('one writer at a time', () {
    test('the lock holds the pid, the start time of the process and the '
        'memory, and is gone after the export', () {
      final seen = <VaultLockOwner>[];
      final report = applyVaultPlan(
        root,
        create: true,
        memory: memoryA,
        plan: (_) {
          seen.add(lockOwner());
          return VaultWork(files: [note('A\n')]);
        },
      );
      expect(report.status, VaultExportStatus.exported);
      expect(seen.single.pid, pid);
      expect(seen.single.startTime, const ProcProbe().startTimeOf(pid));
      expect(seen.single.memory, memoryA);
      expect(File(vaultLockPath(root)).existsSync(), isFalse);
    });

    test('exclusive create: of two creators only one wins', () async {
      final r = root;
      final m = memoryA;
      // Every contender leaves a mark once its attempt is decided; a winner
      // holds the lock until all six have, so a contender that a busy
      // machine starts late still finds it taken (no timing to guess).
      final marks = Directory.systemTemp.createTempSync('vault_lock_marks_');
      addTearDown(() => marks.deleteSync(recursive: true));
      final markDir = marks.path;
      const contenders = 6;
      // Each one another process, alive: a lock of this very process is
      // always left over (its writers go through one queue, §8.6).
      Future<bool> contender(int i) => Isolate.run(() {
        final attempt = VaultLock.acquire(
          r,
          memory: m,
          locking: VaultLocking(
            probe: const AllAlive(),
            pid: 1000 + i,
            wait: const Duration(milliseconds: 100),
          ),
        );
        File('$markDir/$i').writeAsStringSync('');
        if (attempt is! VaultLockHeld) return false;
        // Capped well under the test's own 30 s timeout; released in any
        // case, so a failure never leaves the lock in the vault.
        final until = DateTime.now().add(const Duration(seconds: 10));
        try {
          while (Directory(markDir).listSync().length < contenders &&
              DateTime.now().isBefore(until)) {
            sleep(const Duration(milliseconds: 10));
          }
        } finally {
          attempt.lock.release();
        }
        return true;
      });
      final won = await Future.wait([
        for (var i = 0; i < contenders; i++) contender(i),
      ]);
      expect(won.where((w) => w), hasLength(1));
      expect(File(vaultLockPath(r)).existsSync(), isFalse);
    });

    test('a live process with the same start time: wait once, then give '
        'up, and the lock is left as it was', () {
      const other = VaultLockOwner(
        pid: 123,
        startTime: '777',
        memory: '/m',
        token: 'altra',
      );
      writeLock(other);
      final bytes = File(vaultLockPath(root)).readAsStringSync();
      final waits = <Duration>[];
      final attempt = VaultLock.acquire(
        root,
        memory: memoryA,
        locking: VaultLocking(
          probe: const FakeProbe({123: '777', 456: '1'}),
          pid: 456,
          wait: const Duration(seconds: 2),
          sleep: waits.add,
        ),
      );
      expect(attempt, isA<VaultLockBusy>());
      expect((attempt as VaultLockBusy).owner?.pid, 123);
      expect(waits, [const Duration(seconds: 2)]);
      expect(File(vaultLockPath(root)).readAsStringSync(), bytes);
    });

    test('a dead process: the lock is taken over at once', () {
      writeLock(
        const VaultLockOwner(
          pid: 123,
          startTime: '777',
          memory: '/m',
          token: 'x',
        ),
      );
      final waits = <Duration>[];
      final attempt = VaultLock.acquire(
        root,
        memory: memoryA,
        locking: VaultLocking(
          probe: const FakeProbe({456: '1'}),
          pid: 456,
          sleep: waits.add,
        ),
      );
      expect(attempt, isA<VaultLockHeld>());
      expect(waits, isEmpty);
      expect(lockOwner().pid, 456);
      expect(lockOwner().startTime, '1');
      (attempt as VaultLockHeld).lock.release();
      expect(File(vaultLockPath(root)).existsSync(), isFalse);
    });

    test('a pid reused by another process (another start time): taken '
        'over', () {
      writeLock(
        const VaultLockOwner(
          pid: 123,
          startTime: '777',
          memory: '/m',
          token: 'x',
        ),
      );
      final attempt = VaultLock.acquire(
        root,
        memory: memoryA,
        locking: VaultLocking(
          probe: const FakeProbe({123: '999', 456: '1'}),
          pid: 456,
          sleep: (_) {},
        ),
      );
      expect(attempt, isA<VaultLockHeld>());
      expect(lockOwner().pid, 456);
    });

    test('a lock that does not read (a writer died between creating it and '
        'filling it): taken over after the wait', () {
      File(vaultLockPath(root))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      final waits = <Duration>[];
      final attempt = VaultLock.acquire(
        root,
        memory: memoryA,
        locking: VaultLocking(
          probe: const FakeProbe({456: '1'}),
          pid: 456,
          sleep: waits.add,
        ),
      );
      expect(attempt, isA<VaultLockHeld>());
      expect(waits, hasLength(1));
      expect(lockOwner().pid, 456);
    });

    test('release removes only the lock it holds', () {
      final held = VaultLock.acquire(root, memory: memoryA) as VaultLockHeld;
      writeLock(
        const VaultLockOwner(pid: 1, startTime: '1', memory: '/m', token: 'y'),
      );
      held.lock.release();
      expect(lockOwner().token, 'y');
    });

    test('the real /proc: this process lives and keeps its start time; a pid '
        'past pid_max does not', () {
      const probe = ProcProbe();
      final start = probe.startTimeOf(pid);
      expect(start, isNotNull);
      expect(int.tryParse(start!), isNotNull);
      expect(probe.startTimeOf(pid), start);
      expect(probe.startTimeOf(999999999), isNull);
    });

    test('an export under a live foreign lock writes nothing', () {
      export(memoryA);
      writeLock(
        const VaultLockOwner(
          pid: 123,
          startTime: '777',
          memory: '/m',
          token: 'un altro export',
        ),
      );
      final before = snapshot();
      final report = export(
        memoryA,
        text: 'B\n',
        locking: VaultLocking(
          probe: const FakeProbe({123: '777', 456: '1'}),
          pid: 456,
          sleep: (_) {},
        ),
      );
      expect(report.status, VaultExportStatus.busy);
      expect(report.written, isEmpty);
      expect(snapshot(), before);
    });

    test('a vault moved away during this process\'s export: the lock that '
        'went with it is left over, and the moved vault exports at once', () {
      final vault = p.join(root, 'BrainiacPlus Vault');
      final moved = p.join(root, 'Vault vecchio');
      Directory(vault).createSync();
      VaultReport exportTo(
        String at,
        String version, {
        VaultWriterHooks hooks = const VaultWriterHooks(),
      }) => applyVaultPlan(
        at,
        create: true,
        memory: memoryA,
        plan: (_) => VaultWork(
          files: [
            for (var i = 0; i < 3; i++)
              PlannedFile(
                path: 'esecuzioni/run-$i.md',
                kind: 'run',
                source: 'task:$i',
                text: '$version $i\n',
              ),
          ],
        ),
        hooks: hooks,
        // The real pid and /proc, as in the app.
        locking: VaultLocking(sleep: (_) {}),
      );
      exportTo(vault, 'a');
      exportTo(
        vault,
        'b',
        hooks: VaultWriterHooks(
          afterRename: (_, n) {
            if (n == 1) Directory(vault).renameSync(moved);
          },
        ),
      );
      // «Cambia…» to where it went: this process, the same session.
      expect(File(vaultLockPath(moved)).existsSync(), isTrue);
      final report = exportTo(moved, 'c');
      expect(report.status, VaultExportStatus.exported);
      expect(File(vaultLockPath(moved)).existsSync(), isFalse);
    });

    test('a vault moved during this process\'s export and moved back (Ctrl+Z '
        'in the file manager, or out of the trash): the lock left behind in '
        'the same folder is left over too', () {
      final vault = p.join(root, 'BrainiacPlus Vault');
      final away = p.join(root, 'Vault spostato');
      Directory(vault).createSync();
      VaultReport exportOnce(
        String version, {
        VaultWriterHooks hooks = const VaultWriterHooks(),
      }) => applyVaultPlan(
        vault,
        create: true,
        memory: memoryA,
        plan: (_) => VaultWork(
          files: [
            for (var i = 0; i < 3; i++)
              PlannedFile(
                path: 'esecuzioni/run-$i.md',
                kind: 'run',
                source: 'task:$i',
                text: '$version $i\n',
              ),
          ],
        ),
        hooks: hooks,
        // The real pid and /proc, as in the app.
        locking: VaultLocking(sleep: (_) {}),
      );
      exportOnce('a');
      final cut = exportOnce(
        'b',
        hooks: VaultWriterHooks(
          afterRename: (_, n) {
            if (n == 1) Directory(vault).renameSync(away);
          },
        ),
      );
      expect(cut.status, VaultExportStatus.missingRoot);
      Directory(away).renameSync(vault);
      expect(File(vaultLockPath(vault)).existsSync(), isTrue);

      final report = exportOnce('c');
      expect(report.status, VaultExportStatus.exported);
      expect(File(vaultLockPath(vault)).existsSync(), isFalse);
    });

    test('a live writer of another process stays the holder, even of a lock '
        'taken where the folder was before', () {
      writeLock(
        VaultLockOwner(
          pid: 123,
          startTime: '777',
          memory: memoryA,
          token: 'altra',
          root: p.join(p.dirname(root), 'altrove'),
        ),
      );
      final attempt = VaultLock.acquire(
        root,
        memory: memoryA,
        locking: VaultLocking(
          probe: const FakeProbe({123: '777', 456: '1'}),
          pid: 456,
          sleep: (_) {},
        ),
      );
      expect(attempt, isA<VaultLockBusy>());
    });

    test('the lock is gone after an error, and after a crash of the plan', () {
      expect(
        () => applyVaultPlan(
          root,
          create: true,
          memory: memoryA,
          plan: (_) => throw StateError('un errore del piano'),
        ),
        throwsStateError,
      );
      expect(File(vaultLockPath(root)).existsSync(), isFalse);

      export(memoryA);
      Process.runSync('chmod', ['a-w', p.join(root, 'esecuzioni', '2026-10')]);
      addTearDown(() => Process.runSync('chmod', ['-R', 'u+w', root]));
      export(memoryA, text: 'B\n');
      expect(File(vaultLockPath(root)).existsSync(), isFalse);
    });

    test('a vault folder the disk refuses: the export fails, says why, and '
        'writes nothing', () {
      export(memoryA);
      Process.runSync('chmod', ['-R', 'a-w', root]);
      addTearDown(() => Process.runSync('chmod', ['-R', 'u+w', root]));
      final probe = File(p.join(root, vaultHiddenDir, '.probe'));
      try {
        probe.writeAsStringSync('x');
        probe.deleteSync();
        markTestSkipped('the disk ignores permissions here');
        return;
      } on FileSystemException {
        // Read-only, as wanted.
      }
      final report = export(memoryA, text: 'B\n');
      expect(report.status, VaultExportStatus.failed);
      expect(report.errors, isNotEmpty);
      expect(report.written, isEmpty);
    });
  });
}
