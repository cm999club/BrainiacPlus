import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_code_notes.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_opt_ins.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_settings_card.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'vault_png.dart';

// F6 spec §8.4, §8.5, §10, §11 and §16 commit 24: the opt-ins and the code
// layer per project, in the card and in the notes. Turned on, an opt-in
// adds its block to the notes the memory still has; turned off, its block
// leaves every intact note of the app — the archive's too, which the plan
// no longer renders — and the notes the user changed keep it and are
// counted. Every change of an opt-in or of a project's code layer is a
// full export. The memory is the invented fixture; projects, vaults and
// memories live in temporary folders.
//
// With VAULT_OPTINS_PNG=<folder> the card is also drawn with the system's
// fonts, its opt-ins and its code section open.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const fixtureHome = '/home/utente';
const rete7 = '$fixtureHome/agent_workspace/rete7';

/// Two runs the memory forgets (the 200 ceiling): one with a request, a
/// command and an error; one with commands and an error.
const pruned = ['task:1791735173214', 'task:1792200000000'];

late Map<String, dynamic> fixtureGraph;

/// [graph] without the runs [ids] and their edges.
Map<String, dynamic> without(Map<String, dynamic> graph, List<String> ids) => {
  'nodes': [
    for (final n in graph['nodes'] as List)
      if (!ids.contains((n as Map)['id'])) n,
  ],
  'edges': [
    for (final e in graph['edges'] as List)
      if (!ids.contains((e as Map)['from']) && !ids.contains(e['to'])) e,
  ],
};

const allOn = VaultNoteOptions(
  requests: true,
  commands: true,
  errors: true,
  projectMemory: true,
);

/// [on] for one opt-in only.
VaultNoteOptions only(VaultOptIn on) => VaultNoteOptions(
  requests: on == VaultOptIn.requests,
  commands: on == VaultOptIn.commands,
  errors: on == VaultOptIn.errors,
  projectMemory: on == VaultOptIn.projectMemory,
);

/// The texts of [plan], by path.
Map<String, String> textsOf(VaultPlan plan) => {
  for (final f in plan.files) f.path: f.text,
};

/// Every note of the vault at [root] outside its hidden folders, by path.
Map<String, String> notesIn(String root) => {
  for (final f in Directory(root).listSync(recursive: true).whereType<File>())
    if (!p
        .relative(f.path, from: root)
        .split(p.separator)
        .any((part) => part.startsWith('.')))
      p.relative(f.path, from: root): f.readAsStringSync(),
};

void main() {
  setUpAll(() {
    fixtureGraph =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });

  group('the blocks', () {
    test('each opt-in has its block; without them a note is the one the '
        'plan writes with them off', () {
      // A project with its memory, and the sandbox with the global one.
      const bp = '/home/utente/sviluppo/bp';
      const ws = '/home/utente/agent_workspace';
      const memory = VaultProjectDisk(
        exists: true,
        memoryFile: '$bp/.brainiac/memory.md',
        memoryText: '- Usa sempre Riverpod\n- La griglia è 8×8\n',
      );
      const global = VaultProjectDisk(
        exists: true,
        memoryFile: '$ws/.brainiac/memory.md',
        memoryText: '- Rispondi in italiano\n',
      );
      VaultPlan plan(VaultNoteOptions options) => planVault(
        VaultInput(
          graph: fixtureGraph,
          memory: '/home/utente/.brainiac/knowledge_graph.json',
          home: fixtureHome,
          projects: const [VaultProject(rete7), VaultProject(bp)],
          agentWorkspace: ws,
          options: options,
          wallClock: rome,
        ),
        VaultManifest(memory: '/m', createdAt: DateTime.utc(2026, 10, 19)),
        disk: const VaultDisk(projects: {bp: memory}, sandbox: global),
      );

      final off = textsOf(plan(const VaultNoteOptions()));
      final on = textsOf(plan(allOn));
      expect(on.keys, off.keys);
      for (final optIn in VaultOptIn.values) {
        expect(
          on.values.where((t) => holdsVaultOptIn(t, optIn)),
          isNotEmpty,
          reason: '$optIn: a note of the fixture shows it',
        );
        expect(
          off.values.where((t) => holdsVaultOptIn(t, optIn)),
          isEmpty,
          reason: '$optIn: off, no note shows it',
        );
        final alone = textsOf(plan(only(optIn)));
        for (final MapEntry(key: path, value: text) in alone.entries) {
          for (final other in VaultOptIn.values) {
            if (other != optIn) {
              expect(holdsVaultOptIn(text, other), isFalse, reason: path);
            }
          }
          expect(withoutVaultOptIns(text, {optIn}), off[path], reason: path);
        }
      }
      for (final MapEntry(key: path, value: text) in on.entries) {
        expect(
          withoutVaultOptIns(text, VaultOptIn.values.toSet()),
          off[path],
          reason: path,
        );
        // Taking out what is not there changes nothing.
        expect(
          withoutVaultOptIns(off[path]!, VaultOptIn.values.toSet()),
          off[path],
        );
      }
    });

    test('the plan withholds the opt-ins that are off', () {
      expect(const VaultNoteOptions().withheld, VaultOptIn.values.toSet());
      expect(allOn.withheld, isEmpty);
      expect(only(VaultOptIn.errors).withheld, {
        VaultOptIn.requests,
        VaultOptIn.commands,
        VaultOptIn.projectMemory,
      });
      final plan = planVault(
        VaultInput(
          graph: fixtureGraph,
          memory: '/m',
          home: fixtureHome,
          options: only(VaultOptIn.commands),
          wallClock: rome,
        ),
        VaultManifest(memory: '/m', createdAt: DateTime.utc(2026, 10, 19)),
      );
      expect(plan.withheld, {
        VaultOptIn.requests,
        VaultOptIn.errors,
        VaultOptIn.projectMemory,
      });
    });

    test('a block the user left half (no end) and text that only names a '
        'block are left as they are', () {
      const half =
          '---\ntipo: esecuzione\n---\n**fallita**\n\n'
          '%% brainiac:richiesta %%\n> [!quote] Richiesta\n> ciao\n\n'
          '## Numeri\n- 1 min\n';
      expect(withoutVaultOptIns(half, VaultOptIn.values.toSet()), half);
      const named = 'Scrivo %% brainiac:comandi %% in una riga.\n';
      expect(holdsVaultOptIn(named, VaultOptIn.commands), isFalse);
      expect(withoutVaultOptIns(named, VaultOptIn.values.toSet()), named);
    });
  });

  group('on the disk', () {
    late Directory tmp;
    late String home;
    late String ws;
    late String bp;
    late String vault;
    late String memoryFile;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_opt_ins_');
      home = tmp.resolveSymbolicLinksSync();
      ws = p.join(home, 'BrainiacPlus', 'agent_workspace');
      bp = p.join(home, 'sviluppo', 'bp');
      vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      File(p.join(bp, '.brainiac', 'memory.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('- Usa sempre Riverpod\n- La griglia è 8×8\n');
      File(p.join(ws, '.brainiac', 'memory.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('- Rispondi in italiano\n');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    /// One export of the app into [vault] (created by the first).
    VaultReport export(
      VaultNoteOptions options, {
      Map<String, dynamic>? graph,
      bool withBp = true,
    }) => exportVaultNow(
      VaultRequest(
        root: vault,
        input: VaultInput(
          graph: graph ?? fixtureGraph,
          memory: memoryFile,
          home: fixtureHome,
          projects: [const VaultProject(rete7), if (withBp) VaultProject(bp)],
          agentWorkspace: ws,
          options: options,
          wallClock: rome,
        ),
        create: !Directory(vault).existsSync(),
        rules: const VaultRootRules(temporary: []),
      ),
    );

    String read(String path) => File(p.join(vault, path)).readAsStringSync();

    VaultManifest manifest() =>
        (readVaultManifest(vault) as ManifestLoaded).manifest;

    /// The path of the note whose source is [source].
    String noteOf(String source) => manifest().entries.entries
        .firstWhere((e) => e.value.source == source)
        .key;

    test('turning each opt-in off takes its block out of every intact note '
        'of the app, the archive\'s included', () {
      expect(export(allOn).status, VaultExportStatus.exported);
      final first = notesIn(vault);
      for (final optIn in VaultOptIn.values) {
        expect(
          first.values.where((t) => holdsVaultOptIn(t, optIn)),
          isNotEmpty,
          reason: '$optIn is in some note',
        );
      }
      final archived = [for (final id in pruned) noteOf(id)];
      final bpNote = noteOf(projectSource(bp));
      for (final path in archived) {
        expect(holdsVaultOptIn(read(path), VaultOptIn.errors), isTrue);
      }

      // The memory forgets two runs, bp leaves the dashboard: their notes
      // are the archive's now. Every opt-in off.
      final report = export(
        const VaultNoteOptions(),
        graph: without(fixtureGraph, pruned),
        withBp: false,
      );
      expect(report.status, VaultExportStatus.exported);
      expect(report.changed, isEmpty);
      expect(report.keptText, isEmpty);
      for (final path in [...archived, bpNote]) {
        expect(report.written, contains(path), reason: path);
      }
      final after = notesIn(vault);
      for (final MapEntry(key: path, value: text) in after.entries) {
        for (final optIn in VaultOptIn.values) {
          expect(holdsVaultOptIn(text, optIn), isFalse, reason: '$path $optIn');
        }
      }
      // Still there, the same notes but the blocks.
      for (final path in [...archived, bpNote]) {
        expect(
          after[path],
          withoutVaultOptIns(first[path]!, VaultOptIn.values.toSet()),
        );
      }
      // Still the app's: a third export writes nothing.
      final again = export(
        const VaultNoteOptions(),
        graph: without(fixtureGraph, pruned),
        withBp: false,
      );
      expect(again.written, isEmpty);
    });

    test('one opt-in off leaves the others where they are', () {
      export(allOn);
      export(
        const VaultNoteOptions(
          requests: true,
          errors: true,
          projectMemory: true,
        ),
        graph: without(fixtureGraph, pruned),
      );
      final archived = read(noteOf(pruned.first));
      expect(holdsVaultOptIn(archived, VaultOptIn.commands), isFalse);
      expect(holdsVaultOptIn(archived, VaultOptIn.requests), isTrue);
      expect(holdsVaultOptIn(archived, VaultOptIn.errors), isTrue);
    });

    test('notes the user changed keep the text, and are counted by opt-in', () {
      export(allOn);
      final archived = noteOf(pruned.first);
      final kept = noteOf('task:1791819010000');
      final bpNote = noteOf(projectSource(bp));
      for (final path in [archived, kept, bpNote]) {
        File(
          p.join(vault, path),
        ).writeAsStringSync('${read(path)}\nUna riga mia.\n');
      }

      final report = export(
        const VaultNoteOptions(),
        graph: without(fixtureGraph, pruned),
      );
      expect(report.changed, containsAll([archived, kept, bpNote]));
      expect(
        report.keptText[VaultOptIn.requests],
        unorderedEquals([archived, kept]),
      );
      expect(
        report.keptText[VaultOptIn.commands],
        unorderedEquals([archived, kept]),
      );
      expect(report.keptText[VaultOptIn.errors], [archived]);
      expect(report.keptText[VaultOptIn.projectMemory], [bpNote]);
      for (final path in [archived, kept, bpNote]) {
        expect(read(path), endsWith('Una riga mia.\n'), reason: path);
      }
      // A note changed with the block taken out is not counted.
      File(p.join(vault, kept)).writeAsStringSync(
        withoutVaultOptIns(read(kept), VaultOptIn.values.toSet()),
      );
      final next = export(
        const VaultNoteOptions(),
        graph: without(fixtureGraph, pruned),
      );
      expect(next.keptText[VaultOptIn.requests], [archived]);
    });

    test('turning an opt-in on adds it to the notes the memory has, not to '
        'the archive', () {
      export(const VaultNoteOptions());
      export(const VaultNoteOptions(), graph: without(fixtureGraph, pruned));
      final report = export(
        const VaultNoteOptions(commands: true),
        graph: without(fixtureGraph, pruned),
      );
      expect(report.written, isNotEmpty);
      expect(
        holdsVaultOptIn(read(noteOf(pruned.first)), VaultOptIn.commands),
        isFalse,
      );
      expect(
        holdsVaultOptIn(
          read(noteOf('task:1791819010000')),
          VaultOptIn.commands,
        ),
        isTrue,
      );
    });
  });

  group('the code count', () {
    late Directory tmp;
    late String root;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_code_count_');
      root = p.join(tmp.resolveSymbolicLinksSync(), 'bp');
      for (final rel in [
        'pubspec.yaml',
        'lib/main.dart',
        'lib/src/a.dart',
        'test/a_test.dart',
        'README.md',
        'tools/inner/pubspec.yaml',
        'tools/inner/lib/x.dart',
      ]) {
        File(p.join(root, rel))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(rel.endsWith('.yaml') ? 'name: x\n' : '');
      }
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('code and test files, as the layer brings them: no documents, no '
        'file of a project inside it', () {
      final inner = p.join(root, 'tools', 'inner');
      final counts = countVaultCodeFiles([root, inner, p.join(root, 'no')]);
      expect(counts[root]?.files, 3);
      expect(counts[inner]?.files, 1);
      expect(counts[p.join(root, 'no')]?.files, isNull);
      expect(countVaultCodeFiles([root])[root]?.files, 4);
    });

    test('the sentence of a project over the ceiling', () {
      expect(
        vaultCodeCountSentence(const VaultCodeCount(files: 2341)),
        'troppi file: 2.341 (al più 2.000)',
      );
      expect(vaultCodeCountSentence(const VaultCodeCount(files: 2000)), isNull);
      expect(
        vaultCodeCountSentence(const VaultCodeCount(truncated: true)),
        'troppi file: più di 5.000 (al più 2.000)',
      );
      expect(
        vaultCodeCountSentence(const VaultCodeCount()),
        'La cartella non si legge',
      );
    });
  });

  group('the card', () {
    late Directory tmp;
    late String home;
    late String documents;
    late String defaultRoot;
    late String memoryFile;
    late _Store store;
    late Map<String, VaultCodeCount> counts;
    late List<List<String>> counted;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('vault_opt_card_');
      home = tmp.resolveSymbolicLinksSync();
      documents = p.join(home, 'Documents');
      Directory(documents).createSync();
      defaultRoot = p.join(documents, vaultDefaultFolderName);
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      store = _Store();
      counted = [];
      counts = {
        '$fixtureHome/sviluppo/bp': const VaultCodeCount(files: 14),
        '$fixtureHome/sviluppo/verdeurbano': const VaultCodeCount(files: 2341),
      };
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    void settingsAre(VaultSettings settings) =>
        store.value = jsonEncode(settings.toJson());

    Future<_FakeSync> pump(
      WidgetTester tester, {
      VaultSyncState state = const VaultSyncState(),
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
            workspaceProjectsProvider.overrideWith(
              (ref) async => const [
                WorkspaceProject(
                  name: 'bp',
                  path: '$fixtureHome/sviluppo/bp',
                  hasLib: true,
                  kind: ProjectKind.flutter,
                ),
                WorkspaceProject(
                  name: 'verdeurbano',
                  path: '$fixtureHome/sviluppo/verdeurbano',
                  hasLib: true,
                  kind: ProjectKind.flutter,
                ),
              ],
            ),
            vaultCodeCountReaderProvider.overrideWithValue((projects) async {
              counted.add(projects);
              return {
                for (final project in projects)
                  project: counts[project] ?? const VaultCodeCount(),
              };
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

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
    }

    Finder key(String k) => find.byKey(ValueKey(k));

    Switch switchOf(WidgetTester tester, String k) => tester.widget<Switch>(
      find.descendant(of: key(k), matching: find.byType(Switch)),
    );

    testWidgets('off: no opt-in and no code section', (tester) async {
      settingsAre(const VaultSettings());
      await pump(tester);
      for (final k in [
        'vault.requests',
        'vault.commands',
        'vault.errors',
        'vault.memory',
        'vault.code',
      ]) {
        expect(key(k), findsNothing, reason: k);
      }
    });

    testWidgets('on: the four opt-ins with the words of §10, off by default; '
        'a tap turns one on and saves it', (tester) async {
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);
      for (final (k, title, sentence) in [
        (
          'vault.requests',
          'Testo delle richieste',
          'Le prime 80 lettere di ciò che hai chiesto, in ogni esecuzione.',
        ),
        (
          'vault.commands',
          'Comandi',
          'La prima riga di ogni comando, al più 120 caratteri; mai il resto '
              '(un heredoc porta il contenuto dei file).',
        ),
        (
          'vault.errors',
          'Testo degli errori',
          'La prima riga dell\'errore di un\'esecuzione fallita, al più 200 '
              'caratteri: può contenere indirizzi e risposte di un server.',
        ),
        (
          'vault.memory',
          'Memoria dei progetti',
          'Il testo di .brainiac/memory.md nella nota del progetto, al più '
              '4.000 caratteri; senza, un link al file.',
        ),
      ]) {
        expect(
          find.descendant(of: key(k), matching: find.text(title)),
          findsOneWidget,
          reason: k,
        );
        expect(
          find.descendant(of: key(k), matching: find.text(sentence)),
          findsOneWidget,
          reason: k,
        );
        expect(switchOf(tester, k).value, isFalse, reason: k);
      }
      expect(
        find.text(
          'Spegnendoli il testo sparisce dalle note dell\'app che non hai '
          'cambiato; copie già fatte da backup, sincronizzazioni o dal '
          'recupero file di Obsidian restano.',
        ),
        findsOneWidget,
      );

      await tester.tap(key('vault.errors'));
      await settle(tester);
      expect(switchOf(tester, 'vault.errors').value, isTrue);
      final saved = jsonDecode(store.value!) as Map<String, dynamic>;
      expect(saved['errors'], isTrue);
      expect(saved['requests'], isFalse);
    });

    testWidgets('the changed notes that keep an opt-in\'s text, counted', (
      tester,
    ) async {
      settingsAre(const VaultSettings(enabled: true));
      Directory(defaultRoot).createSync(recursive: true);
      saveVaultManifest(
        defaultRoot,
        VaultManifest(
          memory: memoryFile,
          createdAt: DateTime.utc(2026, 10, 19),
        ),
      );
      await pump(
        tester,
        state: VaultSyncState(
          report: const VaultReport(
            changed: ['a.md', 'b.md', 'c.md', 'progetti/bp.md'],
            keptText: {
              VaultOptIn.requests: ['a.md', 'b.md', 'c.md'],
              VaultOptIn.projectMemory: ['progetti/bp.md'],
            },
          ),
          at: DateTime.utc(2026, 10, 19, 10),
        ),
      );
      expect(
        find.descendant(
          of: key('vault.problem.text.requests'),
          matching: find.text(
            '3 note cambiate da te contengono ancora il testo delle richieste',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('vault.problem.text.projectMemory'),
          matching: find.text(
            '1 nota cambiata da te contiene ancora il testo della memoria '
            'dei progetti',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('c.md'), findsNothing);
      await tester.tap(
        find.text(
          '3 note cambiate da te contengono ancora il testo delle richieste',
        ),
      );
      await settle(tester);
      expect(find.text('c.md'), findsOneWidget);
    });

    testWidgets('the code section: closed, then one row per project with its '
        'files; over 2,000 disabled with the count; a tap saves the project', (
      tester,
    ) async {
      settingsAre(const VaultSettings(enabled: true));
      await pump(tester);
      expect(
        find.text(
          'Una nota per ogni file di codice e di test, con import e '
          'dipendenti. Mai il contenuto.',
        ),
        findsOneWidget,
      );
      expect(key('vault.code.0'), findsNothing);
      expect(counted, isEmpty, reason: 'nothing scanned while closed');

      await tester.tap(key('vault.code'));
      await settle(tester);
      expect(counted.single, unorderedEquals(counts.keys));
      expect(
        find.descendant(
          of: key('vault.code.0'),
          matching: find.text('verdeurbano · 2.341 file'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: key('vault.code.0'),
          matching: find.text('troppi file: 2.341 (al più 2.000)'),
        ),
        findsOneWidget,
      );
      expect(switchOf(tester, 'vault.code.0').onChanged, isNull);
      expect(
        find.descendant(
          of: key('vault.code.1'),
          matching: find.text('bp · 14 file'),
        ),
        findsOneWidget,
      );
      expect(switchOf(tester, 'vault.code.1').value, isFalse);

      await tester.tap(key('vault.code.1'));
      await settle(tester);
      expect(switchOf(tester, 'vault.code.1').value, isTrue);
      expect(jsonDecode(store.value!)['codeProjects'], [
        '$fixtureHome/sviluppo/bp',
      ]);
      await tester.tap(key('vault.code.1'));
      await settle(tester);
      expect(jsonDecode(store.value!)['codeProjects'], isEmpty);
    });

    // The look, with the system's fonts: only on request.
    final pngDir = Platform.environment['VAULT_OPTINS_PNG'];
    group(
      'PNG',
      () {
        setUpAll(loadVaultPngFonts);
        for (final size in const [Size(800, 1900), Size(1366, 1500)]) {
          testWidgets('opt-ins and the code layer at $size', (tester) async {
            settingsAre(
              const VaultSettings(
                enabled: true,
                requests: true,
                errors: true,
                codeProjects: ['$fixtureHome/sviluppo/bp'],
              ),
            );
            // A vault «Crea il vault» made from the fixture.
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
            await pump(
              tester,
              size: size,
              state: VaultSyncState(
                report: const VaultReport(
                  changed: [
                    'esecuzioni/2026-10/2026-10-14 01.55 rete7.md',
                    'esecuzioni/2026-10/2026-10-13 21.17 rete7.md',
                  ],
                  keptText: {
                    VaultOptIn.commands: [
                      'esecuzioni/2026-10/2026-10-14 01.55 rete7.md',
                      'esecuzioni/2026-10/2026-10-13 21.17 rete7.md',
                    ],
                  },
                ),
                at: DateTime.now().subtract(const Duration(minutes: 2)),
              ),
            );
            await tester.tap(key('vault.code'));
            await tester.pumpAndSettle();
            await saveVaultPng(
              tester,
              key('png'),
              p.join(
                pngDir!,
                'optins-${size.width.toInt()}x${size.height.toInt()}.png',
              ),
            );
          }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
        }
      },
      skip: pngDir == null
          ? 'set VAULT_OPTINS_PNG=<folder> to draw them'
          : null,
    );

    testWidgets('a project already on stays one the user can turn off, even '
        'over the ceiling or off the dashboard', (tester) async {
      settingsAre(
        const VaultSettings(
          enabled: true,
          codeProjects: [
            '$fixtureHome/sviluppo/verdeurbano',
            '$fixtureHome/vecchio',
          ],
        ),
      );
      await pump(tester);
      await tester.tap(key('vault.code'));
      await settle(tester);
      expect(switchOf(tester, 'vault.code.0').value, isTrue);
      expect(switchOf(tester, 'vault.code.0').onChanged, isNotNull);
      expect(
        find.descendant(
          of: key('vault.code.2'),
          matching: find.textContaining('vecchio'),
        ),
        findsWidgets,
      );
      expect(switchOf(tester, 'vault.code.2').value, isTrue);
      await tester.tap(key('vault.code.2'));
      await settle(tester);
      expect(jsonDecode(store.value!)['codeProjects'], [
        '$fixtureHome/sviluppo/verdeurbano',
      ]);
    });
  });

  group('the queue', () {
    late Directory tmp;
    late String home;
    late String documents;
    late String bp;
    late String memoryFile;
    late _Store store;
    late List<VaultRequest> requests;
    late Future<VaultReport> Function(VaultRequest) exporter;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('vault_opt_queue_');
      home = tmp.resolveSymbolicLinksSync();
      documents = p.join(home, 'Documents');
      bp = p.join(home, 'sviluppo', 'bp');
      memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
      for (final MapEntry(key: rel, value: text) in const {
        'pubspec.yaml': 'name: bp\n',
        'lib/main.dart': "import 'src/a.dart';\n",
        'lib/src/a.dart': '',
        'lib/src/b.dart': "import 'a.dart';\n",
        'test/a_test.dart': "import 'package:bp/src/a.dart';\n",
      }.entries) {
        File(p.join(bp, rel))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      store = _Store(jsonEncode({'enabled': true}));
      requests = [];
      exporter = (request) async {
        requests.add(request);
        return const VaultReport();
      };
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            (ref) => appKnowledgeGraphController(ref, persistPath: memoryFile),
          ),
          workspaceProjectsProvider.overrideWith(
            (ref) async => [
              WorkspaceProject(
                name: 'bp',
                path: bp,
                hasLib: true,
                kind: ProjectKind.flutter,
              ),
            ],
          ),
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(store),
          // No timer fires on its own here.
          vaultSyncTimerProvider.overrideWithValue(
            (delay, callback) => Timer(const Duration(days: 1), callback),
          ),
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
            ),
          ),
          vaultExporterProvider.overrideWithValue((r) => exporter(r)),
          vaultRootRulesProvider.overrideWithValue(
            const VaultRootRules(temporary: []),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> idle(ProviderContainer c) async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      while (c.read(vaultSyncProvider).running) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('the stored value loading is not a change: nothing exports', () async {
      store.value = jsonEncode({'enabled': true, 'requests': true});
      final c = container();
      c.read(vaultSyncProvider);
      await c.read(vaultSettingsProvider.notifier).loaded;
      await idle(c);
      expect(c.read(vaultSettingsProvider).requests, isTrue);
      expect(requests, isEmpty);
    });

    test(
      'every opt-in, and a project\'s code layer, changed: a full export',
      () async {
        final c = container();
        c.read(vaultSyncProvider);
        final settings = c.read(vaultSettingsProvider.notifier);
        await settings.loaded;
        // The vault is there: «Crea il vault» made it.
        File(vaultManifestPath(p.join(documents, vaultDefaultFolderName)))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{}');

        final changes = <VaultSettings Function(VaultSettings)>[
          (s) => s.copyWith(requests: true),
          (s) => s.copyWith(commands: true),
          (s) => s.copyWith(errors: true),
          (s) => s.copyWith(projectMemory: true),
          (s) => s.withCodeProject(bp, on: true),
          (s) => s.withCodeProject(bp, on: false),
          (s) => s.copyWith(errors: false),
        ];
        for (final (i, change) in changes.indexed) {
          await settings.update(change);
          await idle(c);
          expect(requests, hasLength(i + 1), reason: '$i');
          expect(requests.last.input.codeScope, isNull, reason: '$i');
        }
        expect(requests.last.input.options.requests, isTrue);
        expect(requests.last.input.options.errors, isFalse);
        expect(requests.last.input.codeProjects, isEmpty);

        // Not an opt-in: the switch and the folder are the card's to export.
        await settings.update((s) => s.copyWith(root: p.join(home, 'Altro')));
        await settings.update((s) => s.copyWith(enabled: false));
        await idle(c);
        expect(requests, hasLength(changes.length));
      },
    );

    test('turning a project\'s code layer off removes its intact code '
        'notes, as at commit 15', () async {
      store.value = jsonEncode({
        'enabled': true,
        'codeProjects': [bp],
      });
      exporter = exportVault;
      final c = container();
      final sync = c.read(vaultSyncProvider.notifier);
      await c.read(vaultSettingsProvider.notifier).loaded;
      final made = await sync.create();
      expect(made?.status, VaultExportStatus.exported);
      final vault = p.join(documents, vaultDefaultFolderName);
      Map<String, VaultEntry> code() => {
        for (final e
            in (readVaultManifest(vault) as ManifestLoaded)
                .manifest
                .entries
                .entries)
          if (e.value.kind == 'code') e.key: e.value,
      };
      expect(code(), hasLength(4));
      // One the user changed: theirs, it stays and leaves the manifest.
      final changed = code().keys.first;
      File(p.join(vault, changed)).writeAsStringSync('mia\n');

      await c
          .read(vaultSettingsProvider.notifier)
          .update((s) => s.withCodeProject(bp, on: false));
      await idle(c);
      final report = c.read(vaultSyncProvider).report!;
      expect(report.removed, hasLength(3));
      expect(report.released, [changed]);
      expect(code(), isEmpty);
      expect(File(p.join(vault, changed)).readAsStringSync(), 'mia\n');
    });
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

/// The queue, as the card sees it.
class _FakeSync extends VaultSyncController {
  _FakeSync(VaultSyncState initial)
    : super(export: (_) async => null, enabled: () async => true) {
    state = initial;
  }

  @override
  Future<VaultReport?> regenerate() async => state.report;
}
