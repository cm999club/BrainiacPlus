import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_yaml_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §7, D9 and §16 commit 14: a vault the app creates gets three
// files in `.obsidian/`, once — it opens on the index, in reading mode, and
// its graph is coloured by tone — and from then on `.obsidian/` is
// Obsidian's and the user's: never written again, never in the manifest.

const memory = '/home/utente/.brainiac/knowledge_graph.json';

late Directory dir;
String get root => dir.path;

File file(String path) => File(p.join(root, path));

Object? readJson(String path) => jsonDecode(file(path).readAsStringSync());

VaultReport export({Map<String, String>? preseed}) => applyVaultPlan(
  root,
  create: true,
  memory: memory,
  plan: (_) => VaultWork(
    files: [
      PlannedFile(
        path: homeNotePath,
        kind: 'home',
        source: homeSource,
        text: '---\ntipo: indice\n---\n\nIndice.\n',
      ),
    ],
  ),
  preseed: preseed ?? vaultPreseed(),
);

VaultManifest manifest() =>
    (readVaultManifest(root) as ManifestLoaded).manifest;

const preseeded = [
  '.obsidian/app.json',
  '.obsidian/graph.json',
  '.obsidian/types.json',
];

/// Whether the graph of Obsidian 1.14.4 leaves out the file at [path] (the
/// vault path) with the filter [search], `-path:<term>`, read as its search
/// reads it (obsidian.asar: the tokenizer, the `path:` operator and its
/// matcher, run on node): a plain term is a substring of the path without
/// regard to case, `/…/` a regular expression with the flags `gmi`.
bool hiddenFromGraph(String search, String path) {
  expect(search, startsWith('-path:'));
  final term = search.substring('-path:'.length);
  final pattern = term.length > 2 && term.startsWith('/') && term.endsWith('/')
      ? RegExp(
          term.substring(1, term.length - 1),
          caseSensitive: false,
          multiLine: true,
        )
      : RegExp(RegExp.escape(term), caseSensitive: false);
  return pattern.hasMatch(path);
}

void main() {
  setUp(() {
    dir = Directory.systemTemp.createTempSync('vault_preseed_test_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a new folder gets app.json, graph.json and types.json as in §7, '
      'and the manifest says preseeded', () {
    final report = export();
    expect(report.errors, isEmpty);
    expect(report.preseeded, preseeded);
    expect(manifest().preseeded, isTrue);
    // Not the app's files: not in the manifest.
    expect(manifest().entries.keys, [homeNotePath]);

    expect(readJson('.obsidian/app.json'), {
      'openBehavior': 'file:BrainiacPlus.md',
      'defaultViewMode': 'preview',
    });

    final graph = readJson('.obsidian/graph.json')! as Map<String, dynamic>;
    expect(graph.keys, ['search', 'showArrow', 'showOrphans', 'colorGroups']);
    expect(graph['search'], r'-path:/\.canvas$/');
    expect(graph['showArrow'], isTrue);
    expect(graph['showOrphans'], isTrue);
    expect(graph['colorGroups'], [
      for (final (query, rgb) in [
        ('tag:#brainiac/tono/passata', 0x4ADE80),
        ('tag:#brainiac/tono/attenzione', 0xF59E0B),
        ('tag:#brainiac/tono/fallita', 0xEF4444),
        ('tag:#brainiac/tono/esterno', 0xC4C1E6),
        ('tag:#brainiac/tono/senza-verdetto', 0xC4C1E6),
        ('tag:#brainiac/file', 0x6366F1),
        ('tag:#brainiac/progetto', 0xFB923C),
        ('tag:#brainiac/riepilogo', 0xA78BFA),
      ])
        {
          'query': query,
          'color': {'a': 1, 'rgb': rgb},
        },
    ]);

    expect(readJson('.obsidian/types.json'), {
      'types': {
        'inizio': 'datetime',
        'fine': 'datetime',
        'ultima_scrittura': 'datetime',
        'giorno': 'date',
        'durata_s': 'number',
        'file_scritti': 'number',
        'token_in': 'number',
        'token_out': 'number',
        'energia_gpu_wh': 'number',
        'esecuzioni': 'number',
        'importato_da': 'number',
        'dipendenti': 'number',
        'file_toccati': 'number',
        'file_scansionati': 'number',
        'passate': 'number',
        'da_guardare': 'number',
        'fallite': 'number',
        'fermate_da_fuori': 'number',
        'prima_dei_verdetti': 'number',
        'risposte_chat': 'number',
        'esiste': 'checkbox',
        'codice_nel_vault': 'checkbox',
      },
    });
    // As Obsidian writes its configuration: two spaces, no final line break.
    final app = file('.obsidian/app.json').readAsStringSync();
    expect(app, startsWith('{\n  "openBehavior"'));
    expect(app.endsWith('}'), isTrue);
  });

  test('the graph leaves out the boards, wherever they are, and only them: '
      'a note with «canvas» in its path stays in it', () {
    final search =
        jsonDecode(vaultPreseed()['graph.json']!)['search'] as String;
    for (final board in [
      canvasPath('rete7'),
      canvasPath('canvas-demo'),
      'archivio/canvas/rete7.canvas',
    ]) {
      expect(hiddenFromGraph(search, board), isTrue, reason: board);
    }
    for (final note in [
      fileNotePath('rete7', 'lib/game/canvas_painter.dart'),
      fileNotePath('BrainiacPlus', 'lib/core/widgets/graph/graph_canvas.dart'),
      fileNotePath('canvas-demo', 'lib/main.dart'),
      projectNotePath('canvas-demo'),
      runNotePath(
        id: 'task:1791735173214',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12),
        project: 'canvas-demo',
        wallClock: fixedOffsetWallClock(const Duration(hours: 2)),
      ),
      homeNotePath,
    ]) {
      expect(hiddenFromGraph(search, note), isFalse, reason: note);
    }
  });

  test('every tone colours the graph, and no other key is written', () {
    final tones = {for (final (query, _) in vaultGraphColourGroups) query};
    for (final tone in RunTone.values) {
      expect(tones, contains('tag:#brainiac/tono/${runToneWords[tone]}'));
    }
    expect(vaultPreseed().keys, ['app.json', 'graph.json', 'types.json']);
    // Nothing about links: whether to update them stays the user's choice.
    expect(vaultPreseed()['app.json'], isNot(contains('alwaysUpdateLinks')));
  });

  test('an existing .obsidian/ gets nothing, then or later', () {
    file('.obsidian/app.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');
    final report = export();
    expect(report.preseeded, isEmpty);
    expect(file('.obsidian/app.json').readAsStringSync(), '{}');
    expect(file('.obsidian/graph.json').existsSync(), isFalse);
    expect(manifest().preseeded, isFalse);

    // Even once the user has removed it: the vault is no longer new.
    Directory(p.join(root, '.obsidian')).deleteSync(recursive: true);
    expect(export().preseeded, isEmpty);
    expect(Directory(p.join(root, '.obsidian')).existsSync(), isFalse);
  });

  test('a vault inside another one gets nothing', () {
    Directory(p.join(root, '.obsidian')).createSync();
    final inner = p.join(root, 'dentro');
    Directory(inner).createSync();
    final report = applyVaultPlan(
      inner,
      create: true,
      memory: memory,
      plan: (_) => const VaultWork(files: []),
      preseed: vaultPreseed(),
    );
    expect(report.preseeded, isEmpty);
    expect(Directory(p.join(inner, '.obsidian')).existsSync(), isFalse);
  });

  test('nothing on the second export, even if the user deleted the '
      'files', () {
    expect(export().preseeded, preseeded);
    for (final path in preseeded) {
      file(path).deleteSync();
    }
    final second = export();
    expect(second.preseeded, isEmpty);
    for (final path in preseeded) {
      expect(file(path).existsSync(), isFalse, reason: path);
    }
    expect(manifest().preseeded, isTrue);

    // And the user's own changes stay: Obsidian's and the user's.
    file('.obsidian/app.json').writeAsStringSync('{"mio": true}');
    export();
    expect(file('.obsidian/app.json').readAsStringSync(), '{"mio": true}');
  });

  test('a first export cut short: the manifest, saved before the first '
      'note, keeps the folder a vault of the app, and the next export takes '
      'the notes from the journal', () {
    final notes = [
      for (var i = 0; i < 3; i++)
        PlannedFile(
          path: 'esecuzioni/n$i.md',
          kind: 'run',
          source: 'task:$i',
          text: 'n $i\n',
        ),
    ];
    VaultReport first({VaultWriterHooks hooks = const VaultWriterHooks()}) =>
        applyVaultPlan(
          root,
          create: true,
          memory: memory,
          plan: (_) => VaultWork(files: notes),
          preseed: vaultPreseed(),
          hooks: hooks,
        );
    expect(
      () => first(
        hooks: VaultWriterHooks(
          afterRename: (_, n) {
            if (n == 2) throw StateError('l\'app si chiude');
          },
        ),
      ),
      throwsStateError,
    );
    expect(readVaultManifest(root), isA<ManifestLoaded>());
    expect(manifest().preseeded, isTrue);
    expect(manifest().entries, isEmpty);
    expect(VaultJournal(root).read(), hasLength(2));
    // «Crea il vault» does not take the app's own `.obsidian/` for a vault
    // of the user's.
    expect(
      checkVaultRoot(
        root,
        home: '/home/utente',
        memory: memory,
        rules: const VaultRootRules(temporary: []),
      ).ok,
      isTrue,
    );

    final next = first();
    expect(next.manifestState, VaultManifestState.loaded);
    expect(next.adopted, ['esecuzioni/n0.md', 'esecuzioni/n1.md']);
    expect(next.written, ['esecuzioni/n2.md']);
    expect(next.preseeded, isEmpty);
    expect(manifest().entries, hasLength(3));
  });

  test('a manifest the app cannot read is rebuilt, not a new vault: '
      'nothing', () {
    File(vaultManifestPath(root))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"schema": 99}');
    final report = export();
    expect(report.manifestState, VaultManifestState.unreadable);
    expect(report.preseeded, isEmpty);
    expect(Directory(p.join(root, '.obsidian')).existsSync(), isFalse);
  });

  test('a folder that refuses .obsidian/: the report says so, and the '
      'manifest does not say preseeded', () {
    // The app's hidden folder is writable, the vault's folder is not.
    Directory(p.join(root, vaultHiddenDir)).createSync();
    Process.runSync('chmod', ['555', root]);
    addTearDown(() => Process.runSync('chmod', ['755', root]));
    final report = export();
    expect(report.preseeded, isEmpty);
    expect(report.errors.map((e) => e.path), contains('.obsidian'));
    expect(manifest().preseeded, isFalse);
  });

  test('another memory\'s vault, or a busy one, gets nothing', () {
    saveVaultManifest(
      root,
      VaultManifest(
        memory: '/altrove/knowledge_graph.json',
        createdAt: DateTime.utc(2026, 10, 19),
      ),
    );
    expect(export().status, VaultExportStatus.otherMemory);
    expect(Directory(p.join(root, '.obsidian')).existsSync(), isFalse);
  });

  test('«Crea il vault» seeds it, with the types of every property the '
      'notes write', () {
    final fixture =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
    final vault = p.join(root, 'BrainiacPlus Vault');
    final input = VaultInput(
      graph: fixture,
      memory: memory,
      home: '/home/utente',
      projects: const [VaultProject('/home/utente/agent_workspace/rete7')],
      agentWorkspace: '/home/utente/agent_workspace',
      wallClock: fixedOffsetWallClock(const Duration(hours: 2)),
    );
    final report = exportVaultNow(
      VaultRequest(
        root: vault,
        input: input,
        create: true,
        rules: const VaultRootRules(temporary: []),
      ),
    );
    expect(report.errors, isEmpty);
    expect(report.preseeded, preseeded);

    final types =
        (jsonDecode(
                  File(
                    p.join(vault, '.obsidian/types.json'),
                  ).readAsStringSync(),
                )
                as Map)['types']
            as Map;
    final plan = planVault(
      input,
      (readVaultManifest(vault) as ManifestLoaded).manifest,
    );
    final dateTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$');
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    var checked = 0;
    for (final f in plan.files.where((f) => f.path.endsWith('.md'))) {
      final props = readFrontmatter(f.text) ?? const {};
      for (final MapEntry(:key, :value) in props.entries) {
        final want = switch (value) {
          num() => 'number',
          bool() => 'checkbox',
          final String s when dateTime.hasMatch(s) => 'datetime',
          final String s when date.hasMatch(s) => 'date',
          _ => null,
        };
        if (want == null) continue;
        checked++;
        expect(types[key], want, reason: '${f.path}: $key');
      }
    }
    expect(checked, greaterThan(100));
  });
}
