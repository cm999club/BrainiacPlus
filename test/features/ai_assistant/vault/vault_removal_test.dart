import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_lock.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'vault_png.dart';

// F6 spec §16 commit 27: «Togli le note dell'app». It removes the files of
// the manifest that are still the app's — the ownership fingerprint the
// export goes by (§8.2), so a link Obsidian updated does not make a note
// the user's — and the app's folders left empty, after a confirmation. It
// leaves the files the user changed, the files the app did not write,
// `.obsidian/`, Obsidian's `.trash/` and the copies in
// `.brainiac-vault/backup/`, and says what is left. Without a manifest of
// this memory nothing is provably the app's, so nothing goes. A removal
// turns the vault off first: no export after it writes the notes again.
// Vaults are made from the invented fixture in temporary folders.
//
// With VAULT_REMOVAL_PNG=<folder> the confirmation and the card after a
// removal are also drawn with the system's fonts.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const fixtureHome = '/home/utente';
const rete7 = '$fixtureHome/agent_workspace/rete7';

late Map<String, dynamic> fixtureGraph;

/// Whether this process can write where a folder's permissions say it may
/// not (root): the refusal tests need a disk that refuses.
bool get runningAsRoot {
  final id = Process.runSync('id', ['-u']);
  return '${id.stdout}'.trim() == '0';
}

void main() {
  setUpAll(() {
    fixtureGraph =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });

  group('the writer', () {
    late Directory tmp;
    late String home;
    late String vault;
    late String memoryFile;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_removal_');
      home = tmp.resolveSymbolicLinksSync();
      vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    });
    tearDown(() {
      // A folder a test made read-only is given back first.
      Process.runSync('chmod', ['-R', 'u+rwX', tmp.path]);
      tmp.deleteSync(recursive: true);
    });

    VaultReport export({
      VaultRecovery recovery = const VaultRecovery(),
      bool? create,
      VaultLocking locking = const VaultLocking(),
    }) => exportVaultNow(
      VaultRequest(
        root: vault,
        input: VaultInput(
          graph: fixtureGraph,
          memory: memoryFile,
          home: fixtureHome,
          projects: const [VaultProject(rete7)],
          agentWorkspace: '$fixtureHome/agent_workspace',
          wallClock: rome,
        ),
        create: create ?? !Directory(vault).existsSync(),
        rules: const VaultRootRules(temporary: []),
        recovery: recovery,
        locking: locking,
      ),
    );

    VaultRemovalReport remove({
      String? memory,
      VaultWriterHooks hooks = const VaultWriterHooks(),
      VaultLocking locking = const VaultLocking(),
    }) => removeVaultNotes(
      vault,
      memory: memory ?? memoryFile,
      hooks: hooks,
      locking: locking,
    );

    File file(String path) => File(p.join(vault, path));
    String read(String path) => file(path).readAsStringSync();
    VaultManifest manifest() =>
        (readVaultManifest(vault) as ManifestLoaded).manifest;
    String noteOf(String source) => manifest().entries.entries
        .firstWhere((e) => e.value.source == source)
        .key;

    /// Every file and folder under [dir], by path relative to it, with the
    /// bytes of the files: what must not change.
    Map<String, String> snapshot(String dir) {
      final root = Directory(dir);
      if (!root.existsSync()) return const {};
      return {
        for (final e in root.listSync(recursive: true, followLinks: false))
          p.relative(e.path, from: dir): e is File
              ? sha256Hex(e.readAsBytesSync())
              : e.runtimeType.toString(),
      };
    }

    test('only the app\'s intact files and its empty folders go; changed '
        'files, the user\'s files and .obsidian/ stay; the report says what '
        'is left', () {
      export();
      final before = manifest();
      final run = noteOf('task:1791819010000');
      final view = noteOf('base:Esecuzioni');
      final index = noteOf('home');
      file(run).writeAsStringSync('${read(run)}\nUna riga mia.\n');
      file(view).writeAsStringSync('views:\n  - type: table\n    name: Mia\n');
      final mineRun = read(run);
      // A link Obsidian updated after a rename: the note is still the app's.
      final linked = read(
        index,
      ).replaceFirst(RegExp(r'\[\[[^\]]*\]\]'), '[[Altrove]]');
      expect(linked, isNot(read(index)));
      file(index).writeAsStringSync(linked);
      // The user's files: at the root, and inside a folder of the app.
      final mine = '${p.posix.dirname(run)}/mia.md';
      file('Appunti miei.md').writeAsStringSync('miei\n');
      file(mine).writeAsStringSync('mia\n');
      // Obsidian's: its settings, its trash.
      file('.obsidian/workspace.json').writeAsStringSync('{}');
      file('.trash/vecchia.md')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('vecchia\n');
      final obsidian = snapshot(p.join(vault, '.obsidian'));
      expect(obsidian, isNotEmpty, reason: 'the preseed and the workspace');

      final report = remove();
      expect(report.status, VaultRemovalStatus.removed);
      expect(report.errors, isEmpty);
      expect(report.complete, isTrue);

      final intact = before.entries.keys.toSet()..removeAll({run, view});
      expect(report.removed, unorderedEquals(intact));
      for (final path in intact) {
        expect(file(path).existsSync(), isFalse, reason: path);
      }
      expect(report.changed, unorderedEquals([run, view]));
      expect(read(run), mineRun);
      expect(read(view), 'views:\n  - type: table\n    name: Mia\n');
      expect(read('Appunti miei.md'), 'miei\n');
      expect(read(mine), 'mia\n');
      expect(report.foreign, unorderedEquals(['Appunti miei.md', mine]));
      expect(snapshot(p.join(vault, '.obsidian')), obsidian);
      expect(read('.trash/vecchia.md'), 'vecchia\n');
      expect(report.hidden, unorderedEquals(['.obsidian', '.trash']));

      // The app's folders: the empty ones go, deepest first; the ones that
      // still hold a file stay, and are said.
      bool holds(String dir) =>
          [run, view, mine].any((f) => p.posix.isWithin(dir, f));
      for (final dir in before.dirs) {
        expect(
          Directory(p.join(vault, dir)).existsSync(),
          holds(dir),
          reason: dir,
        );
      }
      expect(report.keptDirs, unorderedEquals(before.dirs.where(holds)));
      expect(
        report.removedDirs,
        unorderedEquals(before.dirs.where((d) => !holds(d))),
      );

      // The bookkeeping went: no longer a vault of the app.
      expect(readVaultManifest(vault), isA<ManifestMissing>());
      expect(Directory(p.join(vault, vaultHiddenDir)).existsSync(), isFalse);
      expect(Directory(vault).existsSync(), isTrue);
    });

    test('a file the user saves between the check and the removal stays '
        'theirs', () {
      export();
      final run = noteOf('task:1791819010000');
      final report = remove(
        hooks: VaultWriterHooks(
          beforeRemove: (path) {
            if (path == run) file(run).writeAsStringSync('Salvata ora.\n');
          },
        ),
      );
      expect(read(run), 'Salvata ora.\n');
      expect(report.changed, [run]);
      expect(report.removed, isNot(contains(run)));
      expect(report.errors, isEmpty);
    });

    test('what the journal recorded of an export cut short is the app\'s '
        'too, and goes', () {
      export();
      const extra = 'Nota interrotta.md';
      expect(
        () => applyVaultPlan(
          vault,
          memory: memoryFile,
          plan: (m) => const VaultWork(
            files: [
              PlannedFile(
                path: extra,
                kind: 'run',
                source: 'task:42',
                text: '---\ntipo: esecuzione\n---\nInterrotta.\n',
              ),
            ],
          ),
          hooks: VaultWriterHooks(
            afterRename: (path, renames) => throw StateError('cut short'),
          ),
        ),
        throwsStateError,
      );
      expect(file(extra).existsSync(), isTrue);
      expect(manifest().entries.containsKey(extra), isFalse);

      final report = remove();
      expect(report.removed, contains(extra));
      expect(file(extra).existsSync(), isFalse);
      expect(report.foreign, isEmpty);
    });

    test('without a manifest of this memory nothing goes, and no '
        '.brainiac-vault/ is made', () {
      // No manifest: a folder of the user's.
      Directory(vault).createSync(recursive: true);
      file('Appunti miei.md').writeAsStringSync('miei\n');
      final none = remove();
      expect(none.status, VaultRemovalStatus.noManifest);
      expect(none.removed, isEmpty);
      expect(read('Appunti miei.md'), 'miei\n');
      expect(Directory(p.join(vault, vaultHiddenDir)).existsSync(), isFalse);
      file('Appunti miei.md').deleteSync();

      export(create: true);
      final all = snapshot(vault);

      // Another memory's vault.
      final other = remove(memory: p.join(home, 'altra', 'memoria.json'));
      expect(other.status, VaultRemovalStatus.otherMemory);
      expect(other.otherMemory, resolveMemoryPath(memoryFile));
      expect(snapshot(vault), all);

      // Another writer holding the lock: another process, alive (one of
      // this process would be left over, §8.6).
      final held =
          VaultLock.acquire(
                vault,
                memory: resolveMemoryPath(memoryFile),
                locking: const VaultLocking(probe: _AllAlive(), pid: 999999999),
              )
              as VaultLockHeld;
      final busy = remove(
        locking: const VaultLocking(
          probe: _AllAlive(),
          wait: Duration(milliseconds: 10),
        ),
      );
      held.lock.release();
      expect(busy.status, VaultRemovalStatus.busy);
      expect(snapshot(vault), all);

      // A manifest this app does not read.
      File(vaultManifestPath(vault)).writeAsStringSync('{"schema": 99}');
      final unreadable = remove();
      expect(unreadable.status, VaultRemovalStatus.unreadable);
      expect(unreadable.removed, isEmpty);
      for (final MapEntry(key: path, value: hash) in all.entries) {
        if (path == '$vaultHiddenDir/manifest.json') continue;
        expect(snapshot(vault)[path], hash, reason: path);
      }

      // No folder at all.
      tmp.deleteSync(recursive: true);
      expect(remove().status, VaultRemovalStatus.missingRoot);
      tmp.createSync();
    });

    group('the vault\'s folder moved away during the removal', () {
      late String moved;
      setUp(() => moved = p.join(home, 'Documents', 'Vault spostato'));

      /// It stopped (missingRoot), said what went before, made nothing
      /// again where the folder was; the moved folder keeps its manifest
      /// and every other note.
      void stoppedAfterOne(VaultRemovalReport report) {
        expect(report.status, VaultRemovalStatus.missingRoot);
        expect(report.complete, isFalse);
        expect(report.removed, hasLength(1));
        expect(report.errors, isEmpty);
        expect(FileSystemEntity.typeSync(vault), FileSystemEntityType.notFound);
        final left = (readVaultManifest(moved) as ManifestLoaded).manifest;
        expect(left.entries.keys, contains(report.removed.single));
        for (final path in left.entries.keys) {
          if (path == report.removed.single) continue;
          expect(File(p.join(moved, path)).existsSync(), isTrue, reason: path);
        }
      }

      test('between two notes: the notes left are not taken for ones the '
          'user removed, nor the removal for a complete one', () {
        export();
        var seen = 0;
        final report = remove(
          hooks: VaultWriterHooks(
            afterRemove: (_) {
              if (++seen == 1) Directory(vault).renameSync(moved);
            },
          ),
        );
        stoppedAfterOne(report);
      });

      test('while a note is being checked: what the disk could no longer '
          'reach is not an error, and the note removed before is said', () {
        export();
        var seen = 0;
        final report = remove(
          hooks: VaultWriterHooks(
            beforeRemove: (_) {
              if (++seen == 2) Directory(vault).renameSync(moved);
            },
          ),
        );
        stoppedAfterOne(report);
      });
    });

    test('a link or a folder at a note\'s path, a note behind a linked '
        'folder, a path out of the vault: never removed through', () {
      export();
      final m = manifest();
      // A link at a run note's path, to a copy with the same bytes.
      final run = noteOf('task:1791819010000');
      final outside = Directory(p.join(home, 'fuori'))..createSync();
      final copy = File(p.join(outside.path, 'copia.md'))
        ..writeAsStringSync(read(run));
      file(run).deleteSync();
      Link(p.join(vault, run)).createSync(copy.path);
      // The recaps' folder moved out, a link in its place.
      final recaps = [
        for (final MapEntry(key: path, value: e) in m.entries.entries)
          if (e.kind == 'recap') path,
      ];
      expect(recaps, isNotEmpty);
      final recapDir = p.posix.dirname(recaps.first);
      final behind = [
        for (final path in m.entries.keys)
          if (p.posix.isWithin(recapDir, path)) path,
      ];
      final moved = p.join(outside.path, recapDir);
      Directory(p.join(vault, recapDir)).renameSync(moved);
      Link(p.join(vault, recapDir)).createSync(moved);
      // An entry and a folder whose paths leave the vault, with the bytes
      // there and the folder empty.
      final escape = File(p.join(home, 'Documents', 'importante.md'))
        ..writeAsStringSync('importante\n');
      final empty = Directory(p.join(home, 'Documents', 'vuota'))..createSync();
      final fp = fingerprintBytes('x.md', escape.readAsBytesSync());
      saveVaultManifest(
        vault,
        manifest().copyWith(
          entries: {
            ...manifest().entries,
            '../importante.md': VaultEntry(
              kind: 'run',
              source: 'task:fuori',
              raw: fp.raw,
              content: fp.content,
              own: fp.own,
            ),
          },
          dirs: [...manifest().dirs, '../vuota'],
        ),
      );
      final out = snapshot(outside.path);

      final report = remove();
      expect(snapshot(outside.path), out);
      expect(escape.readAsStringSync(), 'importante\n');
      expect(empty.existsSync(), isTrue);
      expect(Link(p.join(vault, run)).existsSync(), isTrue);
      expect(Link(p.join(vault, recapDir)).existsSync(), isTrue);
      expect(report.changed, containsAll([run, ...behind]));
      expect(report.removed, isNot(contains('../importante.md')));
    });

    test('a disk that refuses: what could not go is said, and the manifest '
        'keeps it for another try', () {
      export();
      final run = noteOf('task:1791819010000');
      final dir = p.posix.dirname(run);
      final stuck = [
        for (final path in manifest().entries.keys)
          if (p.posix.dirname(path) == dir) path,
      ];
      Process.runSync('chmod', ['a-w', p.join(vault, dir)]);

      final first = remove();
      expect(first.status, VaultRemovalStatus.removed);
      expect(first.complete, isFalse);
      expect(first.errors.map((e) => e.path), unorderedEquals(stuck));
      for (final path in stuck) {
        expect(file(path).existsSync(), isTrue, reason: path);
      }
      // Kept for another try, with only what is left.
      expect(manifest().entries.keys, unorderedEquals(stuck));

      Process.runSync('chmod', ['u+w', p.join(vault, dir)]);
      final again = remove();
      expect(again.complete, isTrue);
      expect(again.removed, unorderedEquals(stuck));
      expect(readVaultManifest(vault), isA<ManifestMissing>());
    }, skip: runningAsRoot ? 'root writes where a folder refuses' : null);

    test('the copies in .brainiac-vault/backup/ stay: of the app\'s folder '
        'only they are left', () {
      export();
      final run = noteOf('task:1791819010000');
      file(run).writeAsStringSync('${read(run)}\nmia\n');
      final taken = export(recovery: VaultRecovery(takeBack: {run}));
      expect(taken.backup, isNotNull);
      final copies = snapshot(p.join(vault, vaultHiddenDir, 'backup'));
      expect(copies, isNotEmpty);

      final report = remove();
      expect(report.complete, isTrue);
      expect(report.removed, contains(run), reason: 'the app\'s again');
      expect(snapshot(p.join(vault, vaultHiddenDir, 'backup')), copies);
      expect(
        [
          for (final e in Directory(
            p.join(vault, vaultHiddenDir),
          ).listSync(followLinks: false))
            p.basename(e.path),
        ],
        ['backup'],
      );
      expect(report.hidden, contains('$vaultHiddenDir/backup'));
    });

    group('the other instance\'s export, its request made while the vault '
        'was there, comes after «Togli»', () {
      // Two instances (§8.6): this one removes the app's notes; the
      // other one built its request while the manifest was there (the
      // queue's check), and only then reached the lock. The folder is no
      // longer a vault of the app (§19.4): only «Crea il vault» makes one.

      /// Nothing of the app's is back: no manifest, no journal, no note.
      void stillRemoved(VaultReport report) {
        expect(report.written, isEmpty);
        expect(readVaultManifest(vault), isA<ManifestMissing>());
        expect(holdsVaultRecords(vault), isFalse);
        expect([
          for (final e in Directory(vault).listSync(recursive: true))
            if (e is File &&
                !p
                    .split(p.relative(e.path, from: vault))
                    .any((part) => part.startsWith('.')))
              p.relative(e.path, from: vault),
        ], isEmpty);
        expect(report.status, VaultExportStatus.notVault);
      }

      /// The other instance's export, after it found this one's removal
      /// holding the lock: the removal runs during its one wait.
      VaultReport waitingOnTheRemoval() {
        final held =
            VaultLock.acquire(
                  vault,
                  memory: resolveMemoryPath(memoryFile),
                  locking: const VaultLocking(
                    probe: _AllAlive(),
                    pid: 999999998,
                  ),
                )
                as VaultLockHeld;
        return export(
          create: false,
          locking: VaultLocking(
            probe: const _AllAlive(),
            pid: 999999999,
            sleep: (_) {
              held.lock.release();
              expect(remove().complete, isTrue);
            },
          ),
        );
      }

      test('it waited on the lock, a copy in backup/ keeping '
          '.brainiac-vault/: it writes nothing', () {
        export();
        File(
            p.join(vault, vaultHiddenDir, 'backup', '2026-10-20 10.00', 'x.md'),
          )
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('mia\n');
        final copies = snapshot(p.join(vault, vaultHiddenDir, 'backup'));

        stillRemoved(waitingOnTheRemoval());
        expect(snapshot(p.join(vault, vaultHiddenDir, 'backup')), copies);
        expect(
          [
            for (final e in Directory(
              p.join(vault, vaultHiddenDir),
            ).listSync(followLinks: false))
              p.basename(e.path),
          ],
          ['backup'],
        );
      });

      test('it waited on the lock, and .brainiac-vault/ went with the '
          'removal: it writes nothing, and it did not fail', () {
        export();
        final report = waitingOnTheRemoval();
        stillRemoved(report);
        expect(report.errors, isEmpty);
      });

      test('it reached the lock after the removal: it writes nothing, and '
          'makes no .brainiac-vault/', () {
        export();
        expect(remove().complete, isTrue);
        expect(Directory(p.join(vault, vaultHiddenDir)).existsSync(), isFalse);

        stillRemoved(export(create: false));
        expect(Directory(p.join(vault, vaultHiddenDir)).existsSync(), isFalse);
      });

      test('«Crea il vault» makes it again (once .obsidian/ is gone: D18)', () {
        export();
        expect(remove().complete, isTrue);
        Directory(p.join(vault, '.obsidian')).deleteSync(recursive: true);
        final made = export(create: true);
        expect(made.status, VaultExportStatus.exported);
        expect(made.written, isNotEmpty);
        expect(readVaultManifest(vault), isA<ManifestLoaded>());
      });
    });
  });

  group('the queue', () {
    test('a removal runs with the vault off, after the export that runs, and '
        'what was waiting is dropped', () async {
      var on = true;
      final exports = <VaultSyncJob>[];
      final running = Completer<void>();
      var removals = 0;
      final sync = VaultSyncController(
        export: (job) async {
          exports.add(job);
          await running.future;
          return const VaultReport();
        },
        enabled: () async => on,
        remove: () async {
          removals++;
          return const VaultRemovalReport(removed: ['a.md']);
        },
        timer: (delay, callback) => Timer(Duration.zero, () {}),
      );
      addTearDown(sync.dispose);

      final first = sync.regenerate();
      await pumpEventQueue();
      expect(sync.state.running, isTrue);
      sync.schedule('/p');
      on = false;
      final removal = sync.removeAppNotes();
      expect(sync.state.removing, isTrue);
      running.complete();
      await first;
      final report = await removal;

      expect(exports, hasLength(1));
      expect(removals, 1);
      expect(report?.removed, ['a.md']);
      expect(sync.state.removal?.removed, ['a.md']);
      expect(sync.state.removing, isFalse);
      expect(sync.state.running, isFalse);

      // An export after it is the vault back: the removal is no longer news.
      on = true;
      await sync.regenerate();
      expect(sync.state.removal, isNull);
    });

    test('the app\'s queue removes at the settings\' folder, for this '
        'memory, in an isolate', () async {
      final tmp = Directory.systemTemp.createTempSync('vault_removal_queue_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final home = tmp.resolveSymbolicLinksSync();
      final vault = p.join(home, 'Vault mio');
      final memory = p.join(home, '.brainiac', 'knowledge_graph.json');
      exportVaultNow(
        VaultRequest(
          root: vault,
          input: VaultInput(
            graph: fixtureGraph,
            memory: memory,
            home: fixtureHome,
            projects: const [VaultProject(rete7)],
            agentWorkspace: '$fixtureHome/agent_workspace',
            wallClock: rome,
          ),
          create: true,
          rules: const VaultRootRules(temporary: []),
        ),
      );
      final store = _Store(jsonEncode({'enabled': false, 'root': vault}));
      final c = ProviderContainer(
        overrides: [
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(store),
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: p.join(home, 'Documents'),
              support: p.join(home, '.local', 'share', 'app'),
            ),
          ),
          vaultMemoryPathProvider.overrideWithValue(memory),
        ],
      );
      addTearDown(c.dispose);
      await c.read(vaultSettingsProvider.notifier).loaded;

      final report = await c.read(vaultSyncProvider.notifier).removeAppNotes();
      expect(report?.complete, isTrue);
      expect(report?.removed, isNotEmpty);
      expect(readVaultManifest(vault), isA<ManifestMissing>());
      expect(c.read(vaultSyncProvider).removal?.removed, report?.removed);
      // No longer a vault of the app: an export does not write it (§19.4).
      // `.obsidian/` stayed, so «Crea il vault» refuses the folder (D18)
      // until it goes; then the vault is back.
      VaultReport exportAgain({required bool create}) => exportVaultNow(
        VaultRequest(
          root: vault,
          input: VaultInput(
            graph: fixtureGraph,
            memory: memory,
            home: fixtureHome,
            projects: const [VaultProject(rete7)],
            agentWorkspace: '$fixtureHome/agent_workspace',
            wallClock: rome,
          ),
          create: create,
          rules: const VaultRootRules(temporary: []),
        ),
      );
      expect(exportAgain(create: false).status, VaultExportStatus.notVault);
      expect(exportAgain(create: true).status, VaultExportStatus.refused);
      Directory(p.join(vault, '.obsidian')).deleteSync(recursive: true);
      expect(exportAgain(create: true).status, VaultExportStatus.exported);
      expect(readVaultManifest(vault), isA<ManifestLoaded>());
      // Another memory's instance removes nothing.
      final other = ProviderContainer(
        overrides: [
          vaultSettingsStoreProvider.overrideWithValue(store),
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: p.join(home, 'Documents'),
              support: p.join(home, '.local', 'share', 'app'),
            ),
          ),
          vaultMemoryPathProvider.overrideWithValue(p.join(home, 'altra.json')),
        ],
      );
      addTearDown(other.dispose);
      await other.read(vaultSettingsProvider.notifier).loaded;
      final refused = await other
          .read(vaultSyncProvider.notifier)
          .removeAppNotes();
      expect(refused?.status, VaultRemovalStatus.otherMemory);
      expect(readVaultManifest(vault), isA<ManifestLoaded>());
    });

    test('a removal that throws is said as one that failed', () async {
      final sync = VaultSyncController(
        export: (job) async => const VaultReport(),
        enabled: () async => false,
        remove: () async => throw StateError('boom'),
      );
      addTearDown(sync.dispose);
      final report = await sync.removeAppNotes();
      expect(report?.status, VaultRemovalStatus.failed);
      expect(report?.errors.single.message, contains('boom'));
      expect(sync.state.removing, isFalse);
    });
  });

  group('the card', () {
    late Directory tmp;
    late String home;
    late String documents;
    late String defaultRoot;
    late String memoryFile;
    late _Store store;
    late List<String> opened;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_removal_card_');
      home = tmp.resolveSymbolicLinksSync();
      documents = p.join(home, 'Documents');
      defaultRoot = p.join(documents, vaultDefaultFolderName);
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      store = _Store(jsonEncode({'enabled': true}));
      opened = [];
      exportVaultNow(
        VaultRequest(
          root: defaultRoot,
          input: VaultInput(
            graph: fixtureGraph,
            memory: memoryFile,
            home: fixtureHome,
            projects: const [VaultProject(rete7)],
            agentWorkspace: '$fixtureHome/agent_workspace',
            wallClock: rome,
          ),
          create: true,
          rules: const VaultRootRules(temporary: []),
        ),
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<_FakeSync> pump(
      WidgetTester tester,
      VaultSyncState state, {
      Size size = const Size(800, 2200),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sync = _FakeSync(state, store);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            vaultSupportedProvider.overrideWithValue(true),
            vaultSettingsStoreProvider.overrideWithValue(store),
            vaultSyncProvider.overrideWith((ref) => sync),
            vaultPlacesProvider.overrideWithValue(
              () async => VaultPlaces(
                home: home,
                documents: documents,
                support: p.join(home, '.local', 'share', 'app'),
              ),
            ),
            vaultMemoryPathProvider.overrideWithValue(memoryFile),
            vaultRootContextProvider.overrideWith(
              (ref) async => VaultRootContext(home: home, memory: memoryFile),
            ),
            vaultRootRulesProvider.overrideWithValue(
              const VaultRootRules(temporary: []),
            ),
            vaultCardDiskReaderProvider.overrideWithValue(
              (root, memory) async => readVaultCardDisk(root, memory: memory),
            ),
            obsidianInstalledProvider.overrideWith((ref) async => true),
            obsidianVaultKnownProvider.overrideWithValue(
              (vault, home) async => ObsidianVaultKnown.yes,
            ),
            folderOpenerProvider.overrideWithValue((path) async {
              opened.add(path);
              return true;
            }),
          ],
          child: RepaintBoundary(
            key: const ValueKey('png'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: DecoratedBox(
                  decoration: AppTheme.backgroundGradient(true),
                  child: ListView(
                    padding: SettingsSpacing.page,
                    children: const [VaultSettingsSection()],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      return sync;
    }

    Finder key(String k) => find.byKey(ValueKey(k));
    bool enabled() =>
        (jsonDecode(store.value!) as Map<String, dynamic>)['enabled'] == true;

    /// What a removal of the fixture's vault leaves, as the card is told.
    const after = VaultRemovalReport(
      removed: [
        'BrainiacPlus.md',
        'esecuzioni/2026-10/a.md',
        'esecuzioni/2026-10/b.md',
        'Esecuzioni.base',
        'Riepiloghi.base',
        'canvas/rete7.canvas',
      ],
      removedDirs: ['canvas', 'riepiloghi'],
      changed: ['esecuzioni/2026-10/c.md'],
      foreign: ['Appunti miei.md', 'Idee.md'],
      keptDirs: ['esecuzioni', 'esecuzioni/2026-10'],
      hidden: ['.obsidian', '.trash', '$vaultHiddenDir/backup'],
    );

    testWidgets('«Togli le note dell\'app» asks first, then turns the vault '
        'off and removes', (tester) async {
      final disk = readVaultCardDisk(defaultRoot, memory: memoryFile);
      final sync = await pump(tester, const VaultSyncState());
      expect(key('vault.remove'), findsOneWidget);
      await tester.ensureVisible(key('vault.remove'));
      await tester.tap(key('vault.remove'));
      await tester.pumpAndSettle();
      expect(key('vault.remove.dialog'), findsOneWidget);
      for (final text in [
        '${disk.notes} note',
        '${disk.views} viste',
        'nessuno ha cambiato',
        '.obsidian/',
        '.brainiac-vault/backup/',
        'Il vault si spegne',
      ]) {
        expect(
          find.descendant(
            of: key('vault.remove.dialog'),
            matching: find.textContaining(text),
          ),
          findsWidgets,
          reason: text,
        );
      }
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(sync.removals, 0);
      expect(enabled(), isTrue);

      await tester.tap(key('vault.remove'));
      await tester.pumpAndSettle();
      await tester.tap(key('vault.remove.confirm'));
      await tester.pumpAndSettle();
      expect(sync.removals, 1);
      expect(enabled(), isFalse, reason: 'off before the removal');
      expect(sync.enabledAtRemoval, isFalse);
    });

    testWidgets('while an export runs the button waits', (tester) async {
      await pump(tester, const VaultSyncState(running: true));
      expect(
        tester.widget<SettingsAction>(key('vault.remove')).onPressed,
        isNull,
      );
    });

    testWidgets('off, after a removal: what went, what is left, and «Apri '
        'la cartella»', (tester) async {
      store.value = jsonEncode({'enabled': false});
      await pump(tester, const VaultSyncState(removal: after));
      expect(
        tester.widget<Text>(key('vault.removal')).data,
        'Ho tolto 3 note, 2 viste e 1 board dell\'app, e 2 cartelle rimaste '
        'vuote.',
      );
      for (final (k, text) in [
        ('changed', '1 file cambiato da te: resta, ora è tuo'),
        ('foreign', '2 file tuoi: restano'),
        ('dirs', '2 cartelle dell\'app non sono vuote: restano'),
        (
          'hidden',
          'Restano anche .obsidian/ (le impostazioni di Obsidian), .trash/ '
              '(il cestino di Obsidian) e le copie in .brainiac-vault/backup/',
        ),
      ]) {
        expect(
          find.descendant(of: key('vault.left.$k'), matching: find.text(text)),
          findsOneWidget,
          reason: k,
        );
      }
      await tester.tap(find.text('1 file cambiato da te: resta, ora è tuo'));
      await tester.pump();
      expect(find.text('esecuzioni/2026-10/c.md'), findsOneWidget);
      await tester.tap(key('vault.removal.openFolder'));
      await tester.pump();
      expect(opened, [defaultRoot]);
      // Nothing of the vault on: the folder, the status, the buttons.
      for (final k in ['vault.folder', 'vault.status', 'vault.remove']) {
        expect(key(k), findsNothing, reason: k);
      }
    });

    testWidgets('a removal that could not finish: the files not removed, and '
        '«Riprova»', (tester) async {
      store.value = jsonEncode({'enabled': false});
      final sync = await pump(
        tester,
        const VaultSyncState(
          removal: VaultRemovalReport(
            removed: ['a.md'],
            errors: [
              VaultIssue('esecuzioni/2026-10/b.md', 'Permission denied'),
            ],
          ),
        ),
      );
      expect(
        find.descendant(
          of: key('vault.left.errors'),
          matching: find.text('1 file non tolto: il disco non lo permette'),
        ),
        findsOneWidget,
      );
      await tester.tap(key('vault.left.errors.action'));
      await tester.pump();
      expect(sync.removals, 1);
    });

    testWidgets('nothing to remove, and nothing provably the app\'s', (
      tester,
    ) async {
      store.value = jsonEncode({'enabled': false});
      await pump(
        tester,
        const VaultSyncState(
          removal: VaultRemovalReport(status: VaultRemovalStatus.noManifest),
        ),
      );
      expect(
        find.text('Qui non c\'è un vault dell\'app: non ho tolto niente.'),
        findsOneWidget,
      );
    });

    test('a removal the folder left half-way says what went before it '
        'did', () {
      expect(
        vaultRemovalSentence(
          const VaultRemovalReport(
            status: VaultRemovalStatus.missingRoot,
            removed: ['a.md', 'b.md', 'Esecuzioni.base'],
          ),
        ),
        'La cartella del vault se n\'è andata a metà: ho tolto 2 note e 1 '
        'vista dell\'app, il resto è andato con lei.',
      );
      expect(
        vaultRemovalSentence(
          const VaultRemovalReport(status: VaultRemovalStatus.missingRoot),
        ),
        'La cartella del vault non c\'è più: niente da togliere.',
      );
    });

    testWidgets('while it runs', (tester) async {
      store.value = jsonEncode({'enabled': false});
      await pump(tester, const VaultSyncState(removing: true));
      expect(
        tester.widget<Text>(key('vault.removal')).data,
        'Tolgo le note dell\'app…',
      );
    });

    final pngDir = Platform.environment['VAULT_REMOVAL_PNG'];
    group(
      'PNG',
      () {
        setUpAll(loadVaultPngFonts);
        for (final size in const [Size(800, 1300), Size(1366, 1000)]) {
          final name = '${size.width.toInt()}x${size.height.toInt()}';
          testWidgets('the button and its confirmation at $size', (
            tester,
          ) async {
            await pump(tester, const VaultSyncState(), size: size);
            await tester.ensureVisible(key('vault.remove'));
            await tester.pumpAndSettle();
            await saveVaultPng(
              tester,
              key('png'),
              p.join(pngDir!, 'removal-button-$name.png'),
            );
            await tester.tap(key('vault.remove'));
            await tester.pumpAndSettle();
            await saveVaultPng(
              tester,
              key('png'),
              p.join(pngDir, 'removal-confirm-$name.png'),
            );
          }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
          for (final (state, report) in [
            ('after', after),
            (
              'refused',
              const VaultRemovalReport(
                removed: ['a.md', 'b.md'],
                changed: ['esecuzioni/2026-10/c.md'],
                errors: [
                  VaultIssue('esecuzioni/2026-10/d.md', 'Permission denied'),
                ],
                hidden: ['.obsidian', vaultHiddenDir],
              ),
            ),
          ]) {
            testWidgets('the card $state a removal at $size', (tester) async {
              store.value = jsonEncode({'enabled': false});
              await pump(tester, VaultSyncState(removal: report), size: size);
              await tester.tap(
                find.byKey(const ValueKey('vault.left.changed')).first,
              );
              await tester.pumpAndSettle();
              await saveVaultPng(
                tester,
                key('png'),
                p.join(pngDir!, 'removal-$state-$name.png'),
              );
            }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
          }
        }
      },
      skip: pngDir == null
          ? 'set VAULT_REMOVAL_PNG=<folder> to draw them'
          : null,
    );
  });
}

/// A store holding [value].
class _Store implements VaultSettingsStore {
  _Store([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

/// The queue, as the card sees it: how many removals it was asked for, and
/// whether the vault was still on in [store] when it was.
class _FakeSync extends VaultSyncController {
  _FakeSync(VaultSyncState initial, this.store)
    : super(export: (_) async => null, enabled: () async => true) {
    state = initial;
  }

  final _Store store;
  var removals = 0;
  bool? enabledAtRemoval;

  @override
  Future<VaultRemovalReport?> removeAppNotes() async {
    removals++;
    enabledAtRemoval =
        (jsonDecode(store.value!) as Map<String, dynamic>)['enabled'] == true;
    return state.removal;
  }
}

/// A machine where every process lives, all started at the same time.
class _AllAlive implements ProcessProbe {
  const _AllAlive();

  @override
  String? startTimeOf(int pid) => '1';
}
