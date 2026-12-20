import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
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

// F6 spec §10, §13 and §16 commit 25: what the user removed or changed,
// back to the app on request. «Rimetti le note tolte» writes again only the
// notes the user removed; «Riprendi le note dell'app», «Ripristina le
// viste» and a board's «Ripristina» first copy each changed file to
// `.brainiac-vault/backup/<AAAA-MM-GG HH.MM>/` with its path, then write it
// again: from there it is the app's. The confirmation lists the paths. A
// file the app did not write is never touched; one whose source the memory
// no longer has cannot be written again, and the report says so. Vaults
// are made from the invented fixture in temporary folders.
//
// With VAULT_RECOVERY_PNG=<folder> the card's problems with their buttons,
// and a confirmation, are also drawn with the system's fonts.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const fixtureHome = '/home/utente';
const rete7 = '$fixtureHome/agent_workspace/rete7';

/// A run the memory forgets: its note is the archive's.
const forgotten = 'task:1791735173214';

late Map<String, dynamic> fixtureGraph;

Map<String, dynamic> without(Map<String, dynamic> graph, String id) => {
  'nodes': [
    for (final n in graph['nodes'] as List)
      if ((n as Map)['id'] != id) n,
  ],
  'edges': [
    for (final e in graph['edges'] as List)
      if ((e as Map)['from'] != id && e['to'] != id) e,
  ],
};

final backupName = RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}( \(\d+\))?$');

void main() {
  setUpAll(() {
    fixtureGraph =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });

  group('the writer', () {
    late Directory tmp;
    late String vault;
    late String memoryFile;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_recovery_');
      final home = tmp.resolveSymbolicLinksSync();
      vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    VaultReport export({
      VaultRecovery recovery = const VaultRecovery(),
      Map<String, dynamic>? graph,
    }) => exportVaultNow(
      VaultRequest(
        root: vault,
        input: VaultInput(
          graph: graph ?? fixtureGraph,
          memory: memoryFile,
          home: fixtureHome,
          projects: const [VaultProject(rete7)],
          agentWorkspace: '$fixtureHome/agent_workspace',
          wallClock: rome,
        ),
        create: !Directory(vault).existsSync(),
        rules: const VaultRootRules(temporary: []),
        recovery: recovery,
      ),
    );

    File file(String path) => File(p.join(vault, path));
    String read(String path) => file(path).readAsStringSync();
    VaultManifest manifest() =>
        (readVaultManifest(vault) as ManifestLoaded).manifest;
    String noteOf(String source) => manifest().entries.entries
        .firstWhere((e) => e.value.source == source)
        .key;
    List<String> backups() {
      final dir = Directory(p.join(vault, vaultHiddenDir, 'backup'));
      if (!dir.existsSync()) return const [];
      return [
        for (final f in dir.listSync(recursive: true).whereType<File>())
          p.relative(f.path, from: dir.path),
      ]..sort();
    }

    test('«Rimetti» writes again only the notes the user removed, and they '
        'are no longer gone', () {
      export();
      final a = noteOf('task:1791819010000');
      final b = noteOf('task:1791904860000');
      final changed = noteOf('task:1792000000000');
      final appA = read(a);
      final appB = read(b);
      file(a).deleteSync();
      file(b).deleteSync();
      file(changed).writeAsStringSync('${read(changed)}\nmia\n');
      // A file of the user's where the plan writes nothing of the app's.
      file('Appunti miei.md').writeAsStringSync('miei\n');
      final second = export();
      expect(second.gone, containsAll([a, b]));
      expect(file(a).existsSync(), isFalse);

      final report = export(
        recovery: VaultRecovery(putBack: {a, b, changed, 'Appunti miei.md'}),
      );
      expect(report.putBack, unorderedEquals([a, b]));
      expect(report.gone, isEmpty);
      expect(read(a), appA);
      expect(read(b), appB);
      expect(manifest().entries[a]!.gone, isFalse);
      expect(read(changed), endsWith('\nmia\n'));
      expect(report.changed, contains(changed));
      expect(read('Appunti miei.md'), 'miei\n');
      expect(backups(), isEmpty, reason: '«Rimetti» copies nothing');
      // The app's again: nothing to write.
      expect(export().written, isEmpty);
    });

    test('«Riprendi» copies each changed note to the backup with its path, '
        'then writes the app\'s again', () {
      export();
      final a = noteOf('task:1791819010000');
      final project = noteOf(projectSource(rete7));
      final appA = read(a);
      final appProject = read(project);
      file(a).writeAsStringSync('${read(a)}\nUna riga mia.\n');
      file(project).writeAsStringSync('Tutta mia.\n');
      final mine = {a: read(a), project: read(project)};
      expect(export().changed, containsAll([a, project]));

      final report = export(recovery: VaultRecovery(takeBack: {a, project}));
      expect(report.takenBack, unorderedEquals([a, project]));
      expect(report.changed, isEmpty);
      expect(read(a), appA);
      expect(read(project), appProject);

      final folder = report.backup!;
      expect(p.posix.dirname(folder), '$vaultHiddenDir/backup');
      expect(p.posix.basename(folder), matches(backupName));
      for (final path in [a, project]) {
        expect(
          File(p.join(vault, folder, path)).readAsStringSync(),
          mine[path],
          reason: path,
        );
      }
      expect(backups(), hasLength(2));
      // The app's again.
      final next = export();
      expect(next.written, isEmpty);
      expect(next.changed, isEmpty);
    });

    test('«Ripristina le viste» and a board\'s «Ripristina»: the same, for '
        'the .base and the .canvas', () {
      export();
      final view = noteOf('base:Esecuzioni');
      final board = noteOf(canvasSource(rete7));
      final appView = read(view);
      final appBoard = read(board);
      file(view).writeAsStringSync('views:\n  - type: table\n    name: Mia\n');
      final moved = (jsonDecode(read(board)) as Map<String, dynamic>)
        ..['nodes'] = [
          for (final n in (jsonDecode(read(board)) as Map)['nodes'] as List)
            {...(n as Map), 'x': (n['x'] as int) + 40},
        ];
      file(board).writeAsStringSync(jsonEncode(moved));
      final changed = export();
      expect(changed.changedViews, [view]);
      expect(changed.changedBoards, [board]);

      final report = export(recovery: VaultRecovery(takeBack: {view, board}));
      expect(report.takenBack, unorderedEquals([view, board]));
      expect(read(view), appView);
      expect(read(board), appBoard);
      expect(
        File(p.join(vault, report.backup!, view)).readAsStringSync(),
        'views:\n  - type: table\n    name: Mia\n',
      );
      expect(
        jsonDecode(
          File(p.join(vault, report.backup!, board)).readAsStringSync(),
        ),
        moved,
      );
    });

    test('files the app did not write are never touched, whatever the '
        'request names', () {
      export();
      // A note of the user's at a path the plan wants: not the app's.
      final project = noteOf(projectSource(rete7));
      file(project).deleteSync();
      final m = manifest();
      saveVaultManifest(
        vault,
        m.copyWith(entries: {...m.entries}..remove(project)),
      );
      file(project).writeAsStringSync('Il mio rete7.\n');
      file('Appunti miei.md').writeAsStringSync('miei\n');
      expect(export().foreign, [project]);

      final report = export(
        recovery: VaultRecovery(
          putBack: {project, 'Appunti miei.md', 'non/ce.md'},
          takeBack: {project, 'Appunti miei.md', 'non/ce.md'},
        ),
      );
      expect(report.foreign, [project]);
      expect(report.takenBack, isEmpty);
      expect(report.putBack, isEmpty);
      expect(read(project), 'Il mio rete7.\n');
      expect(read('Appunti miei.md'), 'miei\n');
      expect(file('non/ce.md').existsSync(), isFalse);
      expect(backups(), isEmpty);
    });

    test('an archive note — its run forgotten — cannot be written again: '
        'changed, it is left as the user\'s; removed, it is forgotten', () {
      export();
      final run = noteOf(forgotten);
      final recap = manifest().entries.entries
          .firstWhere(
            (e) =>
                e.value.kind == 'recap' &&
                (e.value.runs ?? const []).contains(forgotten),
          )
          .key;
      file(run).writeAsStringSync('${read(run)}\nmia\n');
      file(recap).deleteSync();
      final graph = without(fixtureGraph, forgotten);
      final before = export(graph: graph);
      expect(before.changed, contains(run));
      expect(before.gone, contains(recap));

      final report = export(
        graph: graph,
        recovery: VaultRecovery(putBack: {recap}, takeBack: {run}),
      );
      expect(report.notRecovered, unorderedEquals([run, recap]));
      expect(report.takenBack, isEmpty);
      expect(report.putBack, isEmpty);
      expect(read(run), endsWith('\nmia\n'));
      expect(file(recap).existsSync(), isFalse);
      expect(manifest().entries.containsKey(run), isFalse);
      expect(manifest().entries.containsKey(recap), isFalse);
      expect(backups(), isEmpty);
      // Nothing left to say about them.
      final after = export(graph: graph);
      expect(after.changed, isNot(contains(run)));
      expect(after.gone, isNot(contains(recap)));
    });

    test('the backup folder is the local minute; a second one in the same '
        'minute gets « (2)»', () {
      Directory(vault).createSync(recursive: true);
      const path = 'note.md';
      VaultReport apply(VaultRecovery recovery) => applyVaultPlan(
        vault,
        create: true,
        memory: memoryFile,
        plan: (manifest) => const VaultWork(
          files: [
            PlannedFile(
              path: path,
              kind: 'run',
              source: 'task:1',
              text: '---\ntipo: esecuzione\n---\nDell\'app.\n',
            ),
          ],
        ),
        clock: () => DateTime(2026, 10, 19, 12, 2, 30),
        recovery: recovery,
      );
      apply(const VaultRecovery());
      for (final (i, text) in ['Prima.\n', 'Seconda.\n'].indexed) {
        File(p.join(vault, path)).writeAsStringSync(text);
        final report = apply(const VaultRecovery(takeBack: {path}));
        expect(
          report.backup,
          '$vaultHiddenDir/backup/2026-10-19 12.02${i == 0 ? '' : ' (2)'}',
        );
        expect(
          File(p.join(vault, report.backup!, path)).readAsStringSync(),
          text,
        );
      }
    });

    test('a backup the disk refuses: the file is left as the user\'s, and '
        'the report says why', () {
      export();
      final a = noteOf('task:1791819010000');
      file(a).writeAsStringSync('${read(a)}\nmia\n');
      final mine = read(a);
      // A file where the backup folder goes.
      File(p.join(vault, vaultHiddenDir, 'backup'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      final report = export(recovery: VaultRecovery(takeBack: {a}));
      expect(report.takenBack, isEmpty);
      expect(report.errors.map((e) => e.path), contains(a));
      expect(read(a), mine);
    });
  });

  group('the queue', () {
    test('a recovery is a full export with what to put back and take back; '
        'merged, the sets join', () async {
      final jobs = <VaultSyncJob>[];
      final sync = VaultSyncController(
        export: (job) async {
          jobs.add(job);
          return const VaultReport();
        },
        enabled: () async => true,
      );
      addTearDown(sync.dispose);
      await sync.recover(putBack: {'a.md'}, takeBack: {'b.md'});
      expect(jobs.single.full, isTrue);
      expect(jobs.single.putBack, {'a.md'});
      expect(jobs.single.takeBack, {'b.md'});

      final merged = const VaultSyncJob(
        scope: {'/p'},
        takeBack: {'c.md'},
      ).merge(const VaultSyncJob.full(putBack: {'a.md'}, takeBack: {'b.md'}));
      expect(merged.full, isTrue);
      expect(merged.putBack, {'a.md'});
      expect(merged.takeBack, {'c.md', 'b.md'});
    });
  });

  group('the card', () {
    late Directory tmp;
    late String home;
    late String documents;
    late String defaultRoot;
    late String memoryFile;
    late _Store store;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_recovery_card_');
      home = tmp.resolveSymbolicLinksSync();
      documents = p.join(home, 'Documents');
      defaultRoot = p.join(documents, vaultDefaultFolderName);
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      store = _Store(jsonEncode({'enabled': true}));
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

    /// The run notes the vault has, sorted.
    List<String> runNotes() => [
      for (final e
          in (readVaultManifest(defaultRoot) as ManifestLoaded)
              .manifest
              .entries
              .entries)
        if (e.value.kind == 'run') e.key,
    ]..sort();

    Future<_FakeSync> pump(
      WidgetTester tester,
      VaultSyncState state, {
      Size size = const Size(800, 2200),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sync = _FakeSync(state);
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

    final changedState = VaultSyncState(
      report: const VaultReport(
        changed: [
          'esecuzioni/2026-10/a.md',
          'esecuzioni/2026-10/b.md',
          'Esecuzioni.base',
          'canvas/rete7.canvas',
        ],
      ),
      at: DateTime.utc(2026, 10, 19, 10),
    );

    for (final (kind, label, takeBack) in [
      (
        'changed',
        'Riprendi le note dell\'app',
        {'esecuzioni/2026-10/a.md', 'esecuzioni/2026-10/b.md'},
      ),
      ('views', 'Ripristina le viste', {'Esecuzioni.base'}),
      ('board', 'Ripristina', {'canvas/rete7.canvas'}),
    ]) {
      testWidgets('«$label» asks first, listing the paths, then takes them '
          'back', (tester) async {
        final sync = await pump(tester, changedState);
        expect(
          find.descendant(
            of: key('vault.problem.$kind.action'),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
        await tester.tap(key('vault.problem.$kind.action'));
        await tester.pumpAndSettle();
        expect(key('vault.recover.dialog'), findsOneWidget);
        for (final path in takeBack) {
          expect(
            find.descendant(
              of: key('vault.recover.dialog'),
              matching: find.text(path),
            ),
            findsOneWidget,
            reason: path,
          );
        }
        expect(
          find.textContaining('.brainiac-vault/backup/'),
          findsOneWidget,
          reason: 'the dialog says where the copies go',
        );
        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();
        expect(sync.recovered, isEmpty);

        await tester.tap(key('vault.problem.$kind.action'));
        await tester.pumpAndSettle();
        await tester.tap(key('vault.recover.confirm'));
        await tester.pumpAndSettle();
        expect(sync.recovered, hasLength(1));
        expect(sync.recovered.single.$1, isEmpty);
        expect(sync.recovered.single.$2, takeBack);
      });
    }

    testWidgets('«Rimetti le note tolte» asks first, listing the notes, then '
        'puts them back', (tester) async {
      final notes = runNotes().take(2).toList();
      for (final path in notes) {
        File(p.join(defaultRoot, path)).deleteSync();
      }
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
          rules: const VaultRootRules(temporary: []),
        ),
      );
      final sync = await pump(tester, const VaultSyncState());
      expect(
        find.descendant(
          of: key('vault.problem.gone.action'),
          matching: find.text('Rimetti le note tolte'),
        ),
        findsOneWidget,
      );
      await tester.tap(key('vault.problem.gone.action'));
      await tester.pumpAndSettle();
      for (final path in notes) {
        expect(
          find.descendant(
            of: key('vault.recover.dialog'),
            matching: find.text(path),
          ),
          findsOneWidget,
        );
      }
      await tester.tap(key('vault.recover.confirm'));
      await tester.pumpAndSettle();
      expect(sync.recovered, hasLength(1));
      expect(sync.recovered.single.$1, notes.toSet());
      expect(sync.recovered.single.$2, isEmpty);
    });

    testWidgets('what could not be written again is said', (tester) async {
      await pump(
        tester,
        VaultSyncState(
          report: const VaultReport(notRecovered: ['esecuzioni/2026-10/x.md']),
          at: DateTime.utc(2026, 10, 19, 10),
        ),
      );
      expect(
        find.descendant(
          of: key('vault.problem.notRecovered'),
          matching: find.text(
            '1 file non si può riscrivere: la memoria non lo ha più',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('while an export runs the buttons wait', (tester) async {
      await pump(
        tester,
        VaultSyncState(
          running: true,
          report: changedState.report,
          at: changedState.at,
        ),
      );
      expect(
        tester
            .widget<SettingsAction>(key('vault.problem.changed.action'))
            .onPressed,
        isNull,
      );
    });

    final pngDir = Platform.environment['VAULT_RECOVERY_PNG'];
    group(
      'PNG',
      () {
        setUpAll(loadVaultPngFonts);
        for (final size in const [Size(800, 1500), Size(1366, 1200)]) {
          testWidgets('the problems and a confirmation at $size', (
            tester,
          ) async {
            final notes = runNotes().take(2).toList();
            await pump(
              tester,
              VaultSyncState(
                report: VaultReport(
                  changed: [...notes, 'Esecuzioni.base', 'canvas/rete7.canvas'],
                ),
                at: DateTime.now().subtract(const Duration(minutes: 2)),
              ),
              size: size,
            );
            await tester.pumpAndSettle();
            final name = '${size.width.toInt()}x${size.height.toInt()}';
            await saveVaultPng(
              tester,
              key('png'),
              p.join(pngDir!, 'recovery-$name.png'),
            );
            await tester.tap(key('vault.problem.changed.action'));
            await tester.pumpAndSettle();
            await saveVaultPng(
              tester,
              key('png'),
              p.join(pngDir, 'recovery-confirm-$name.png'),
            );
          }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
        }
      },
      skip: pngDir == null
          ? 'set VAULT_RECOVERY_PNG=<folder> to draw them'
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

/// The queue, as the card sees it: what it was asked to recover.
class _FakeSync extends VaultSyncController {
  _FakeSync(VaultSyncState initial)
    : super(export: (_) async => null, enabled: () async => true) {
    state = initial;
  }

  final recovered = <(Set<String>, Set<String>)>[];

  @override
  Future<VaultReport?> recover({
    Set<String> putBack = const {},
    Set<String> takeBack = const {},
  }) async {
    recovered.add((putBack, takeBack));
    return state.report;
  }
}
