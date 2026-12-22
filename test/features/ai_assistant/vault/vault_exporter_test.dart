import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart'
    show appHomeDir;
import 'package:brainiac_plus/features/ai_assistant/vault/vault_bases.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_lock.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §3.1, §8.7 and §16 commit 8: the runs and the index, planned by
// a pure function on the manifest's frozen names, exported in an isolate
// into a dedicated vault whose folder is checked before it is created. The
// memory is the invented fixture test/fixtures/vault/memory.json.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const homeDir = '/home/utente';
const rete7 = '$homeDir/agent_workspace/rete7';
const workspace = '$homeDir/agent_workspace';
const memoryFile = '$homeDir/.brainiac/knowledge_graph.json';

late Map<String, dynamic> fixtureGraph;
late Directory tmp;

final emptyManifest = VaultManifest(
  memory: memoryFile,
  createdAt: DateTime.utc(2026, 10, 19),
);

VaultInput input({Map<String, dynamic>? graph, WallClock? wallClock}) =>
    VaultInput(
      graph: graph ?? fixtureGraph,
      memory: memoryFile,
      home: homeDir,
      projects: const [VaultProject(rete7)],
      agentWorkspace: workspace,
      wallClock: wallClock ?? rome,
    );

/// Every test folder is under the system's /tmp: the temporary-folder
/// check is tested on its own, with the real rules.
const testRules = VaultRootRules(temporary: []);

VaultRequest request(
  String root, {
  bool create = false,
  Map<String, dynamic>? graph,
  WallClock? wallClock,
}) => VaultRequest(
  root: root,
  input: input(graph: graph, wallClock: wallClock),
  create: create,
  rules: testRules,
  locking: const VaultLocking(wait: Duration(milliseconds: 10)),
);

VaultManifest manifestOf(String root) =>
    (readVaultManifest(root) as ManifestLoaded).manifest;

/// A task node of the memory's JSON.
Map<String, dynamic> task(
  String id, {
  required DateTime startedAt,
  String? project = rete7,
  String verdict = 'passed',
  String stopCode = 'done',
}) => {
  'id': id,
  'type': 'task',
  'label': 'Un\'esecuzione inventata',
  'props': {
    'outcome': verdict == 'passed' ? 'completed' : 'failed',
    'source': 'inline',
    'planMode': 'false',
    'project': ?project,
    'root': project ?? workspace,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'durationMs': '60000',
    'verdict': verdict,
    'stopCode': stopCode,
    'completionTokens': '100',
  },
};

Map<String, dynamic> withTasks(List<Map<String, dynamic>> tasks) => {
  'nodes': [...fixtureGraph['nodes'] as List, ...tasks],
  'edges': fixtureGraph['edges'],
};

/// A memory of 200 runs over 30 days, on 10 projects and the sandbox, that
/// wrote 50 files: the size §8.7 budgets the plan for.
Map<String, dynamic> syntheticMemory() {
  final nodes = <Map<String, dynamic>>[];
  final edges = <Map<String, dynamic>>[];
  final projects = [
    for (var i = 0; i < 10; i++) '$homeDir/sviluppo/progetto_$i',
  ];
  for (var f = 0; f < 50; f++) {
    final project = projects[f % 10];
    nodes.add({
      'id': 'file:$project/lib/modulo_$f.dart',
      'type': 'file',
      'label': 'modulo_$f.dart',
      'props': {'path': 'lib/modulo_$f.dart'},
    });
  }
  const verdicts = ['passed', 'failed', 'passedWithConditions', 'blocked'];
  for (var r = 0; r < 200; r++) {
    final id = 'task:${1790000000000 + r * 3600000}';
    final project = r % 11 == 10 ? null : projects[r % 10];
    nodes.add(
      task(
        id,
        startedAt: DateTime.utc(2026, 9, 19).add(Duration(hours: r * 18 ~/ 5)),
        project: project,
        verdict: verdicts[r % 4],
        stopCode: r % 4 == 1 ? 'transportError' : 'done',
      ),
    );
    if (project != null) {
      for (var k = 0; k < r % 3; k++) {
        final f = (r + k * 10) % 50;
        if (f % 10 != r % 10) continue;
        edges.add({
          'from': id,
          'to': 'file:${projects[f % 10]}/lib/modulo_$f.dart',
          'relation': 'wrote',
        });
      }
      edges.add({'from': id, 'to': 'command:flutter test', 'relation': 'ran'});
    }
  }
  nodes.add({'id': 'command:flutter test', 'type': 'command', 'label': ''});
  return {'nodes': nodes, 'edges': edges};
}

final RegExp _wikilink = RegExp(
  r'!?\[\[([^\]|#\n]*)(?:#[^\]|\n]*)?(?:\|[^\]\n]*)?\]\]',
);
final RegExp _markdownLink = RegExp(
  r'(?<!\\)\[[^\]\n]*?(?<!\\)\]\(([^)\s]+)\)',
);

/// The vault paths every link of [text] points to: wikilinks, embeds, and
/// Markdown links that are not to the web or to a file outside the vault.
List<String> linkTargets(String text) => [
  for (final m in _wikilink.allMatches(text)) m[1]!,
  for (final m in _markdownLink.allMatches(text))
    if (!RegExp(r'^(https?|file):').hasMatch(m[1]!)) Uri.decodeFull(m[1]!),
];

/// The app home of this test file, flutter_test_config's temporary one,
/// checked before a fake token is written into it: never the real home.
Directory tempAppHome() {
  final home = appHomeDir()!;
  expect(
    p.isWithin(Directory.systemTemp.path, home),
    isTrue,
    reason: 'the app home $home is not a temporary folder',
  );
  return Directory(home);
}

void main() {
  setUpAll(() {
    fixtureGraph =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vault_exporter_test_');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('checkVaultRoot: each refusal with its sentence', () {
    late String home;
    String at(String rel) => p.join(home, rel);
    void mkdir(String rel) => Directory(at(rel)).createSync(recursive: true);

    setUp(() {
      home = p.join(tmp.resolveSymbolicLinksSync(), 'home');
      mkdir('Documents');
    });

    VaultRootCheck check(
      String path, {
      bool flatpak = false,
      String? memory,
      VaultRootRules rules = testRules,
    }) => checkVaultRoot(
      path,
      home: home,
      memory: memory ?? at('.brainiac/knowledge_graph.json'),
      projectRoots: [at('sviluppo'), at('BrainiacPlus/agent_workspace')],
      projects: [at('sviluppo/rete7')],
      agentWorkspace: at('BrainiacPlus/agent_workspace'),
      flatpak: flatpak,
      rules: rules,
    );

    void refused(VaultRootCheck c, VaultRootProblem problem, String sentence) {
      expect(c.problem, problem);
      expect(c.ok, isFalse);
      expect(c.sentence, sentence);
    }

    test('a new folder under Documents, an empty one, one with only '
        '.trash/: fine', () {
      expect(check(at('Documents/BrainiacPlus Vault')).ok, isTrue);
      mkdir('Documents/vuota');
      expect(check(at('Documents/vuota')).ok, isTrue);
      mkdir('Documents/cestino/.trash');
      expect(check(at('Documents/cestino')).ok, isTrue);
    });

    test('a relative path', () {
      refused(
        check('Documents/vault'),
        VaultRootProblem.notAbsolute,
        'Serve il percorso intero della cartella.',
      );
    });

    test('a temporary folder: /tmp, /var/tmp, /run/user', () {
      for (final path in ['/tmp/vault', '/var/tmp/v', '/run/user/1000/v']) {
        refused(
          check(path, rules: const VaultRootRules()),
          VaultRootProblem.temporary,
          'È una cartella temporanea: Obsidian non la vede e sparirebbe al '
          'riavvio.',
        );
      }
    });

    test('a project root, a project, the agents\' sandbox, or inside one', () {
      for (final rel in [
        'sviluppo',
        'sviluppo/vault',
        'sviluppo/rete7',
        'sviluppo/rete7/note',
        'BrainiacPlus/agent_workspace/vault',
      ]) {
        refused(
          check(at(rel)),
          VaultRootProblem.insideProjects,
          'Gli agenti scrivono qui: scegli una cartella fuori dai progetti.',
        );
      }
    });

    test('.git below \$HOME refuses; .git at \$HOME (dotfiles) does not', () {
      mkdir('.git');
      expect(check(at('Documents/BrainiacPlus Vault')).ok, isTrue);
      mkdir('repo/.git');
      for (final rel in ['repo', 'repo/vault', 'repo/a/b/vault']) {
        refused(
          check(at(rel)),
          VaultRootProblem.insideGit,
          'È dentro un repository git: finirebbe in git status.',
        );
      }
    });

    test('an ancestor with .obsidian/ is refused; the folder itself only '
        'when it is not a vault of BrainiacPlus', () {
      mkdir('note/.obsidian');
      const sentence =
          'È dentro un vault Obsidian che usi già. Per ora il vault di '
          'BrainiacPlus è una cartella sua: scegline una fuori.';
      refused(
        check(at('note/brainiac')),
        VaultRootProblem.insideVault,
        sentence,
      );
      refused(check(at('note')), VaultRootProblem.insideVault, sentence);

      final ours = at('Documents/BrainiacPlus Vault');
      Directory(p.join(ours, '.obsidian')).createSync(recursive: true);
      saveVaultManifest(
        ours,
        VaultManifest(
          memory: at('.brainiac/knowledge_graph.json'),
          createdAt: DateTime.utc(2026, 10, 19),
        ),
      );
      expect(check(ours).ok, isTrue);
      // Even a vault of BrainiacPlus inside a vault of the user's is not.
      final nested = at('note/ours');
      Directory(p.join(nested, '.obsidian')).createSync(recursive: true);
      saveVaultManifest(nested, manifestOf(ours));
      refused(check(nested), VaultRootProblem.insideVault, sentence);
    });

    test('the Flatpak check uses the resolved path', () {
      final outside = p.join(tmp.resolveSymbolicLinksSync(), 'fuori');
      Directory(outside).createSync();
      refused(
        check(p.join(outside, 'vault'), flatpak: true),
        VaultRootProblem.flatpakHidden,
        'Obsidian non la vedrebbe.',
      );
      expect(check(p.join(outside, 'vault')).ok, isTrue);

      // Under $HOME by name, outside it on the disk.
      Link(at('collegata')).createSync(outside);
      refused(
        check(at('collegata/vault'), flatpak: true),
        VaultRootProblem.flatpakHidden,
        'Obsidian non la vedrebbe.',
      );
      // Outside $HOME by name, under it on the disk.
      final door = p.join(outside, 'porta');
      Link(door).createSync(at('Documents'));
      expect(check(p.join(door, 'vault'), flatpak: true).ok, isTrue);
    });

    test('a file, not a folder', () {
      File(at('Documents/nota.txt')).writeAsStringSync('x');
      refused(
        check(at('Documents/nota.txt')),
        VaultRootProblem.notAFolder,
        'È un file, non una cartella.',
      );
    });

    test('a folder with files of the user\'s', () {
      File(at('Documents/piena/appunti.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('miei');
      refused(
        check(at('Documents/piena')),
        VaultRootProblem.notEmpty,
        'Ci sono già dei file tuoi.',
      );
    });

    test('a vault of another memory names both', () {
      final vault = at('Documents/BrainiacPlus Vault');
      // A manifest is saved only into a folder that is there.
      Directory(vault).createSync(recursive: true);
      saveVaultManifest(
        vault,
        VaultManifest(
          memory: at('.brainiac/knowledge_graph.json'),
          createdAt: DateTime.utc(2026, 10, 19),
        ),
      );
      File(p.join(vault, 'BrainiacPlus.md')).writeAsStringSync('indice');
      expect(check(vault).ok, isTrue);
      final other = check(
        vault,
        memory: at('BrainiacPlus/.brainiac/knowledge_graph.json'),
      );
      expect(other.problem, VaultRootProblem.otherMemory);
      expect(
        other.sentence,
        'Questo vault è della memoria di ~/.brainiac; questa istanza usa '
        '~/BrainiacPlus/.brainiac.',
      );
      expect(other.otherMemory, at('.brainiac/knowledge_graph.json'));
    });
  });

  group('the plan', () {
    test('the same input gives the same plan', () {
      final a = planVault(input(), emptyManifest);
      final b = planVault(input(), emptyManifest);
      expect(a.files.map((f) => f.path), b.files.map((f) => f.path));
      expect(a.files.map((f) => f.text), b.files.map((f) => f.text));
      // And the same after the memory's own JSON round trip.
      final c = planVault(
        input(graph: jsonDecode(jsonEncode(fixtureGraph))),
        emptyManifest,
      );
      expect(c.files.map((f) => f.text), a.files.map((f) => f.text));
    });

    test('the runs and the index, at their names', () {
      final plan = planVault(input(), emptyManifest);
      expect(plan.files.last.path, 'BrainiacPlus.md');
      expect(plan.files.last.kind, 'home');
      final runs = plan.files.where((f) => f.kind == 'run').toList();
      expect(runs, hasLength(12));
      expect(
        plan.runNotes['task:1791735173214'],
        'esecuzioni/2026-10/2026-10-11 18.12 rete7.md',
      );
      // No project: the sandbox's; the agents' folder: the sandbox's too.
      expect(
        plan.runNotes['task:1792100000000'],
        'esecuzioni/2026-10/2026-10-16 14.00 sandbox.md',
      );
      expect(
        plan.runNotes['task:1791000000000'],
        startsWith('esecuzioni/senza-data/sandbox '),
      );
      expect(plan.projectNames, {rete7: 'rete7'});
      for (final f in runs) {
        expect(f.source, matches(RegExp(r'^(bg)?task:')));
      }
    });

    test('the three views, at their names; one the user moved keeps the '
        'path the export followed it to', () {
      final plan = planVault(input(), emptyManifest);
      final bases = plan.files.where((f) => f.kind == 'base').toList();
      expect(bases.map((f) => f.path), [
        'Esecuzioni.base',
        'Codice toccato.base',
        'Riepiloghi.base',
      ]);
      expect(bases.map((f) => f.source), [
        'base:Esecuzioni',
        'base:Codice toccato',
        'base:Riepiloghi',
      ]);
      expect(bases.map((f) => f.text), [for (final b in vaultBases) b.text]);
      expect(plan.bases, {
        'base:Esecuzioni': 'Esecuzioni.base',
        'base:Codice toccato': 'Codice toccato.base',
        'base:Riepiloghi': 'Riepiloghi.base',
      });

      final moved = emptyManifest.copyWith(
        entries: {
          'viste/Le mie esecuzioni.base': const VaultEntry(
            kind: 'base',
            source: 'base:Esecuzioni',
            raw: 'r',
            content: 'c',
            own: 'o',
          ),
        },
      );
      final followed = planVault(input(), moved);
      expect(followed.bases['base:Esecuzioni'], 'viste/Le mie esecuzioni.base');
      final home = followed.files.last.text;
      expect(
        home,
        contains('- [[viste/Le mie esecuzioni.base|Le mie esecuzioni]]\n'),
      );
      expect(home, contains('![[viste/Le mie esecuzioni.base#Da guardare]]'));
    });

    test('a run on a project the dashboard does not have is named by its '
        'folder', () {
      final plan = planVault(
        input(
          graph: withTasks([
            task(
              'task:1792500000000',
              startedAt: DateTime.utc(2026, 10, 18, 7),
              project: '$homeDir/sviluppo/vecchio',
            ),
          ]),
        ),
        emptyManifest,
      );
      expect(
        plan.runNotes['task:1792500000000'],
        'esecuzioni/2026-10/2026-10-18 09.00 vecchio.md',
      );
    });

    test('no planned link points to a missing file', () {
      final plan = planVault(input(), emptyManifest);
      final paths = {for (final f in plan.files) f.path};
      var links = 0;
      for (final f in plan.files) {
        for (final target in linkTargets(f.text)) {
          links++;
          expect(paths, contains(target), reason: '${f.path} → $target');
        }
      }
      // The team's parts and parent link to each other, the runs to their
      // projects and files, the files and projects back to the runs.
      expect(links, greaterThan(0));
      final failed = plan.files.firstWhere(
        (f) => f.source == 'task:1791735173214',
      );
      expect(
        failed.text,
        contains('\nprogetto: "[[progetti/rete7.md|rete7]]"\n'),
      );
      expect(
        failed.text,
        contains(
          '\n- [[codice/rete7/lib/game/water_grid.dart.md|'
          'lib/game/water_grid.dart]]\n',
        ),
      );
    });

    test('the index: what the vault is, the legend, no link to what is not '
        'written', () {
      final home = planVault(input(), emptyManifest).files.last.text;
      expect(
        home,
        startsWith('---\ntipo: indice\ntags:\n  - brainiac/indice\n---\n'),
      );
      expect(
        home,
        contains(
          'Le note di queste cartelle le scrive BrainiacPlus e si aprono in '
          'lettura.\n',
        ),
      );
      expect(home, contains('Per appunti tuoi usa altre cartelle.'));
      expect(home, contains('## Legenda del grafo\nverde passata ✓'));
      expect(home, contains('Settings → General → Language → Italiano.'));
      // The three views, rete7's board, the projects the plan writes, the
      // sandbox last, the recaps of the 7 most recent days (no `now` in
      // this input), and «Da guardare» embedded.
      expect(linkTargets(home), [
        'Esecuzioni.base',
        'Codice toccato.base',
        'Riepiloghi.base',
        'canvas/rete7.canvas',
        'progetti/rete7.md',
        'progetti/Sandbox degli agenti.md',
        for (var day = 17; day >= 11; day--) 'riepiloghi/2026-10-$day.md',
        'Esecuzioni.base',
      ]);
      expect(
        home,
        contains(
          '## Viste\n- [[Esecuzioni.base|Esecuzioni]]\n'
          '- [[Codice toccato.base|Codice toccato]]\n'
          '- [[Riepiloghi.base|Riepiloghi]]\n',
        ),
      );
      expect(
        home,
        contains('## Da guardare\n![[Esecuzioni.base#Da guardare]]'),
      );

      final full = renderHomeNote(
        const HomeLinks(
          views: [VaultRef('Esecuzioni.base', 'Esecuzioni')],
          projects: [VaultRef('progetti/rete7.md', 'rete7')],
          toLookAt: VaultRef('Esecuzioni.base', 'Esecuzioni'),
        ),
      );
      expect(full, contains('## Viste\n- [[Esecuzioni.base|Esecuzioni]]'));
      expect(full, contains('## Progetti\n- [[progetti/rete7.md|rete7]]'));
      expect(full, contains('![[Esecuzioni.base#Da guardare]]'));
    });

    test('a name the manifest froze wins across a time-zone change', () {
      final root = p.join(tmp.path, 'vault');
      expect(
        exportVaultNow(request(root, create: true)).status,
        VaultExportStatus.exported,
      );
      final before = manifestOf(root).entries.keys.toSet();
      final london = fixedOffsetWallClock(const Duration(hours: 1));

      // Fresh, the names would move an hour.
      final fresh = planVault(input(wallClock: london), emptyManifest);
      expect(
        fresh.runNotes['task:1791735173214'],
        'esecuzioni/2026-10/2026-10-11 17.12 rete7.md',
      );
      final frozen = planVault(input(wallClock: london), manifestOf(root));
      expect(
        frozen.runNotes['task:1791735173214'],
        'esecuzioni/2026-10/2026-10-11 18.12 rete7.md',
      );

      final report = exportVaultNow(request(root, wallClock: london));
      expect(report.errors, isEmpty);
      expect(manifestOf(root).entries.keys.toSet(), before);
    });
  });

  test('the report counts written, same, changed, foreign, gone, followed, '
      'adopted, errors and ms', () {
    final root = p.join(tmp.path, 'vault');
    final first = exportVaultNow(request(root, create: true));
    // 12 runs, 9 files, rete7 and the sandbox, 7 days, 3 views, rete7's
    // board, the index.
    expect(first.writes, 35);
    expect(first.errors, isEmpty);

    String at(String rel) => p.join(root, rel);
    const renamed = 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md';
    const changed = 'esecuzioni/2026-10/2026-10-12 09.30 rete7.md';
    const removed = 'esecuzioni/2026-10/2026-10-13 11.01 rete7.md';
    const mine = 'esecuzioni/2026-10/2026-10-18 09.00 rete7.md';
    const empty = 'esecuzioni/2026-10/2026-10-18 10.00 rete7.md';
    File(at(renamed)).renameSync(at('esecuzioni/2026-10/Prima prova.md'));
    final text = File(at(changed)).readAsStringSync();
    File(at(changed)).writeAsStringSync(
      text.replaceFirst('esito: passata', 'esito: rivista da me'),
    );
    File(at(removed)).deleteSync();
    File(at(mine)).writeAsStringSync('Le mie note del 18\n');
    File(at(empty)).writeAsStringSync('');

    final report = exportVaultNow(
      request(
        root,
        graph: withTasks([
          task('task:1792600000000', startedAt: DateTime.utc(2026, 10, 18, 7)),
          task('task:1792700000000', startedAt: DateTime.utc(2026, 10, 18, 8)),
        ]),
      ),
    );
    expect(report.status, VaultExportStatus.exported);
    expect(report.followed.single.from, renamed);
    expect(report.followed.single.to, 'esecuzioni/2026-10/Prima prova.md');
    expect(report.changed, [changed]);
    expect(report.gone, [removed]);
    expect(report.foreign, [mine]);
    expect(report.adopted, [empty]);
    // The empty note adopted and written; the notes and the board that
    // list the renamed run link to its new path; rete7 has two more runs,
    // on a new day the index lists among the last 7.
    expect(report.written, [
      empty,
      'codice/rete7/README.md.md',
      'codice/rete7/lib/game/water_grid.dart.md',
      'codice/rete7/lib/main.dart.md',
      'progetti/rete7.md',
      'riepiloghi/2026-10-11.md',
      'riepiloghi/2026-10-18.md',
      'canvas/rete7.canvas',
      'BrainiacPlus.md',
    ]);
    expect(report.same, hasLength(26));
    expect(report.errors, isEmpty);
    expect(report.ms, isNonNegative);
    expect(File(at(mine)).readAsStringSync(), 'Le mie note del 18\n');
  });

  test('the project note renamed with a # (no wikilink can carry it), then '
      'renamed again: the Markdown links Obsidian updated leave every note '
      'the app\'s, and the frontmatter holds the name as text', () {
    final root = p.join(tmp.path, 'vault');
    String at(String rel) => p.join(root, rel);
    String read(String rel) => File(at(rel)).readAsStringSync();
    const run = 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md';
    exportVaultNow(request(root, create: true));

    // Obsidian 1.14.4 only warns about the # and renames.
    File(at('progetti/rete7.md')).renameSync(at('progetti/rete7 #1.md'));
    final first = exportVaultNow(request(root));
    expect(first.followed.single.to, 'progetti/rete7 #1.md');
    expect(first.changed, isEmpty);
    expect(first.written, contains(run));
    expect(read(run), contains('\nprogetto: "rete7 #1"\n'));
    expect(read(run), contains('[rete7 \\#1](progetti/rete7%20%231.md)'));
    expect(read(run), isNot(contains('](progetti/rete7%20%231.md)"')));

    // Renamed again: Obsidian updates the Markdown links to it everywhere.
    File(at('progetti/rete7 #1.md')).renameSync(at('progetti/rete7 #2.md'));
    for (final f in Directory(root).listSync(recursive: true)) {
      if (f is! File || !RegExp(r'\.(md|canvas)$').hasMatch(f.path)) continue;
      final text = f.readAsStringSync();
      final updated = text.replaceAll(
        'progetti/rete7%20%231.md',
        'progetti/rete7%20%232.md',
      );
      if (updated != text) f.writeAsStringSync(updated);
    }
    final second = exportVaultNow(request(root));
    expect(second.followed.single.to, 'progetti/rete7 #2.md');
    expect(second.changed, isEmpty);
    expect(second.written, containsAll([run, 'BrainiacPlus.md']));
    expect(read(run), contains('\nprogetto: "rete7 #2"\n'));
    expect(read(run), contains('[rete7 \\#2](progetti/rete7%20%232.md)'));
    expect(exportVaultNow(request(root)).writes, 0);
  });

  test('a vault is created only on «Crea il vault», after the checks; a '
      'folder that has gone is not recreated', () {
    final gone = p.join(tmp.path, 'non-c-e');
    final missing = exportVaultNow(request(gone));
    expect(missing.status, VaultExportStatus.missingRoot);
    expect(Directory(gone).existsSync(), isFalse);

    Directory(p.join(tmp.path, 'repo', '.git')).createSync(recursive: true);
    // The checks below $HOME: this test's $HOME is the temporary folder.
    final inRepo = p.join(tmp.path, 'repo', 'vault');
    final refused = exportVaultNow(
      VaultRequest(
        root: inRepo,
        input: VaultInput(
          graph: fixtureGraph,
          memory: memoryFile,
          home: tmp.path,
          wallClock: rome,
        ),
        create: true,
        rules: testRules,
      ),
    );
    expect(refused.status, VaultExportStatus.refused);
    expect(
      refused.refusal,
      'È dentro un repository git: finirebbe in git status.',
    );
    expect(Directory(inRepo).existsSync(), isFalse);

    final ok = p.join(tmp.path, 'Documents', 'BrainiacPlus Vault');
    expect(
      exportVaultNow(request(ok, create: true)).status,
      VaultExportStatus.exported,
    );
    expect(File(p.join(ok, 'BrainiacPlus.md')).existsSync(), isTrue);
  });

  test('«Crea il vault» on a vault of another memory offers to link it', () {
    final root = p.join(tmp.path, 'vault');
    exportVaultNow(request(root, create: true));
    final other = exportVaultNow(
      VaultRequest(
        root: root,
        input: VaultInput(
          graph: fixtureGraph,
          memory: '$homeDir/BrainiacPlus/.brainiac/knowledge_graph.json',
          home: homeDir,
          wallClock: rome,
        ),
        create: true,
        rules: testRules,
      ),
    );
    expect(other.status, VaultExportStatus.otherMemory);
    expect(other.otherMemory, memoryFile);
    expect(
      other.refusal,
      startsWith('Questo vault è della memoria di ~/.brainiac;'),
    );
  });

  group('the export scrubs with the secrets of the caller', () {
    String allNotes(String root) => [
      for (final f in Directory(root).listSync(recursive: true))
        if (f is File && f.path.endsWith('.md')) f.readAsStringSync(),
    ].join('\n');

    Map<String, dynamic> graphWith(String prompt, String project) => {
      'nodes': [
        {
          'id': 'task:1',
          'type': 'task',
          'label': prompt,
          'props': {
            'outcome': 'completed',
            'source': 'inline',
            'project': project,
            'root': project,
            'startedAt': '2026-10-14T08:00:00.000Z',
            'durationMs': '60000',
          },
        },
      ],
      'edges': [],
    };

    VaultRequest withRequests(
      String root,
      Map<String, dynamic> graph, {
      List<String> known = const [],
      List<VaultProject> projects = const [VaultProject(rete7)],
      VaultNoteOptions options = const VaultNoteOptions(requests: true),
    }) => VaultRequest(
      root: root,
      input: VaultInput(
        graph: graph,
        memory: memoryFile,
        home: homeDir,
        projects: projects,
        agentWorkspace: workspace,
        wallClock: rome,
        options: options,
        knownSecrets: known,
      ),
      create: true,
      rules: testRules,
      locking: const VaultLocking(wait: Duration(milliseconds: 10)),
    );

    test('a carried token value is hidden in the excerpts, which read no '
        'disk for tokens', () async {
      // Not a gateway shape: only a known value hides it.
      const carried = 'carriedvalue-98765-xyz';
      // In the app home's token file but not carried: the excerpts hide
      // only what the request carries (the project files they read are
      // another path, tested below).
      const onDisk = 'ondiskvalue-12345-abc';
      final home = tempAppHome();
      File('${home.path}/.brainiac/gateway/claude-code.token')
        ..createSync(recursive: true)
        ..writeAsStringSync('$onDisk\n');
      final root = p.join(tmp.path, 'vault');
      final report = await exportVault(
        withRequests(
          root,
          graphWith('apri con $carried e poi $onDisk', rete7),
          known: [carried],
        ),
      );
      expect(report.status, VaultExportStatus.exported);
      final notes = allNotes(root);
      expect(notes, contains('apri con'));
      expect(notes, isNot(contains(carried)));
      expect(
        notes,
        contains(onDisk),
        reason: 'the excerpts hide only what the request carries',
      );
    });

    test('the isolate reads the caller\'s home: a token only in its token '
        'file is hidden in a project file the export reads', () async {
      // The test's app home is a temp one (flutter_test_config): the
      // export's isolate starts with `$HOME` and must be told to use it.
      const secret = 'homeonlyvalue-24680-qrs';
      final home = tempAppHome();
      File('${home.path}/.brainiac/gateway/claude-code.token')
        ..createSync(recursive: true)
        ..writeAsStringSync('$secret\n');
      final project = Directory(p.join(tmp.path, 'proj2'))..createSync();
      Directory(p.join(project.path, '.brainiac')).createSync();
      File(
        p.join(project.path, '.brainiac', 'memory.md'),
      ).writeAsStringSync('- il ponte usa $secret per entrare\n');
      final root = p.join(tmp.path, 'vault');
      final report = await exportVault(
        withRequests(
          root,
          graphWith('niente di segreto', project.path),
          projects: [VaultProject(project.path)],
          options: const VaultNoteOptions(projectMemory: true),
        ),
      );
      expect(report.status, VaultExportStatus.exported);
      final notes = allNotes(root);
      expect(notes, contains('il ponte usa'), reason: 'memory was exported');
      expect(notes, isNot(contains(secret)));
    });

    test('the .env value of the run\'s project is hidden through the '
        'project path', () async {
      final project = Directory(p.join(tmp.path, 'proj'))..createSync();
      File(
        p.join(project.path, '.env'),
      ).writeAsStringSync('ANTHROPIC_API_KEY=lm-studio-proxy\n');
      final root = p.join(tmp.path, 'vault');
      final report = await exportVault(
        withRequests(
          root,
          graphWith('usa lm-studio-proxy per entrare', project.path),
          projects: [VaultProject(project.path)],
        ),
      );
      expect(report.status, VaultExportStatus.exported);
      final notes = allNotes(root);
      expect(notes, contains('per entrare'));
      expect(notes, isNot(contains('lm-studio-proxy')));
    });
  });

  group('acceptance: in an isolate, inside the budget (§8.7)', () {
    test('the first export of the fixture writes it all, the next ones '
        'nothing', () async {
      final root = p.join(tmp.path, 'vault');
      final first = await exportVault(request(root, create: true));
      expect(first.status, VaultExportStatus.exported);
      expect(first.writes, 35);
      final again = [
        for (var i = 0; i < 3; i++) await exportVault(request(root)),
      ];
      for (final r in again) {
        expect(r.writes, 0);
        expect(r.errors, isEmpty);
      }
    });

    test('the first export of the fixture within 300 ms, the next ones '
        'within 100 ms', () async {
      final root = p.join(tmp.path, 'vault');
      final first = await exportVault(request(root, create: true));
      expect(first.status, VaultExportStatus.exported);
      expect(first.ms, lessThanOrEqualTo(300));
      final again = [
        for (var i = 0; i < 3; i++) await exportVault(request(root)),
      ];
      expect(again.map((r) => r.ms).reduce(min), lessThanOrEqualTo(100));
    }, tags: ['perf']);

    test('planVault on 200 runs, 50 files, 11 projects, 30 days: no '
        'step worse than linear', () {
      final graph = syntheticMemory();
      final big = input(graph: graph);
      final plan = planVault(big, emptyManifest);
      expect(plan.files.where((f) => f.kind == 'run'), hasLength(200));
      // The ten of the runs and the dashboard's rete7.
      expect(plan.projectNames, hasLength(11));
      // A guard against a plan that grows worse than linearly, not a
      // benchmark: alone it takes about 17 ms (2026-10-25, after the review
      // fixes), and under the full suite's parallel load the best of five
      // reached 31 ms against the old 30 ms budget, and 61 ms on a GitHub
      // runner. The best of ten under 150 ms still catches a quadratic step,
      // which costs ten times as much.
      final times = <int>[];
      for (var i = 0; i < 10; i++) {
        final watch = Stopwatch()..start();
        planVault(big, emptyManifest);
        times.add(watch.elapsedMilliseconds);
      }
      expect(times.reduce(min), lessThanOrEqualTo(150));
    });
  });
}
