import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_code_notes.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_yaml_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §4.2, §4.3 and §16 commit 10: the notes of the files the runs
// touched and of the projects — structure from the app's own scan, never a
// byte of a file; the description, scrubbed; the memory as a link unless
// «Memoria dei progetti» says otherwise; rules as a link, skills by name.
// Memories are invented (test/fixtures/vault/memory.json and the small ones
// built here), never a copy of a real one.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const homeDir = '/home/utente';
const workspace = '$homeDir/agent_workspace';
const rete7 = '$workspace/rete7';

/// A run of the memory's JSON.
Map<String, dynamic> task(
  String id, {
  required DateTime startedAt,
  int durationMs = 60000,
  String verdict = 'passed',
  String stopCode = 'done',
  String project = rete7,
}) => {
  'id': id,
  'type': 'task',
  'label': 'Una richiesta inventata',
  'props': {
    'outcome': verdict == 'passed' ? 'completed' : 'failed',
    'source': 'inline',
    'planMode': 'false',
    'project': project,
    'root': project,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'durationMs': '$durationMs',
    'verdict': verdict,
    'stopCode': stopCode,
  },
};

Map<String, dynamic> wrote(String run, String file) => {
  'from': run,
  'to': 'file:$file',
  'relation': 'wrote',
};

/// rete7's sources, as the scan would read them: who imports whom.
const rete7Sources = <String, String>{
  'lib/main.dart':
      "import 'package:flutter/material.dart';\n"
      "import 'game/water_grid.dart';\n",
  'lib/app.dart': "import 'main.dart';\n",
  'lib/game/water_grid.dart':
      "import 'dart:math';\n"
      "import 'package:collection/collection.dart';\n"
      "import '../util.dart';\n",
  'lib/ui/hud.dart': "import 'package:rete7/game/water_grid.dart';\n",
  'lib/util.dart': '',
  'test/water_grid_test.dart': "import 'package:rete7/game/water_grid.dart';\n",
  'README.md': '',
};

SourceGraph rete7Scan() => SourceGraph.build(
  root: rete7,
  files: rete7Sources.keys,
  packageName: 'rete7',
  readDart: (f) => rete7Sources[f],
);

/// The touches of a memory with two runs on water_grid.dart: the first
/// started first and ended last (it failed, the engine went away), the
/// second started later and passed before it.
RunTouches twoWriters() {
  final graph = KnowledgeGraph.fromJson({
    'nodes': [
      task(
        'task:1',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12, 53),
        durationMs: 1091000,
        verdict: 'failed',
        stopCode: 'transportError',
      ),
      task('task:2', startedAt: DateTime.utc(2026, 10, 11, 16, 20)),
      {
        'id': 'file:$rete7/lib/game/water_grid.dart',
        'type': 'file',
        'label': 'water_grid.dart',
        'props': {'path': 'lib/game/water_grid.dart'},
      },
    ],
    'edges': [
      wrote('task:1', '$rete7/lib/game/water_grid.dart'),
      wrote('task:2', '$rete7/lib/game/water_grid.dart'),
    ],
  });
  return RunTouches.of(graph);
}

const rete7Ref = VaultRef('progetti/rete7.md', 'rete7');

VaultRef runRef(String id) =>
    VaultRef('esecuzioni/2026-10/$id.md', 'nota di $id');

VaultRef unlinkedSibling(String rel) => VaultRef.unlinked(rel);

/// The placeholder of a hidden secret as a note's Markdown shows it.
final shownPlaceholder = secretPlaceholder
    .replaceAll('[', r'\[')
    .replaceAll(']', r'\]');

String frontmatterOf(String text) =>
    text.substring(0, text.indexOf('\n---\n', 4) + 5);
String bodyOf(String text) => text.substring(frontmatterOf(text).length);

/// The lines of the section `## <title>` of [text].
List<String> section(String text, String title) {
  final start = text.indexOf('## $title\n');
  if (start < 0) return const [];
  final rest = text.substring(start + title.length + 4);
  final end = rest.indexOf('\n\n');
  return (end < 0 ? rest : rest.substring(0, end)).trimRight().split('\n');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('vault_code_notes_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('a file\'s note (§4.2)', () {
    test('the exact frontmatter: the last run to finish wins, the '
        'dependents are BlastIndex\'s, no list of links', () {
      final scan = rete7Scan();
      final touches = twoWriters();
      final text = renderFileNote(
        VaultFileNote(
          shownPath: 'lib/game/water_grid.dart',
          project: rete7Ref,
          writes: touches.all,
          scan: scan,
          relativePath: 'lib/game/water_grid.dart',
        ),
        run: runRef,
        sibling: unlinkedSibling,
        wallClock: rome,
      );
      final radius = BlastIndex(
        scan,
      ).radiusOf(scan.indexOf('lib/game/water_grid.dart')!);
      expect(radius.direct, 3);
      expect(radius.withinTwo, 3);
      expect(
        frontmatterOf(text),
        '---\n'
        'tipo: file\n'
        'progetto: "[[progetti/rete7.md|rete7]]"\n'
        'percorso: lib/game/water_grid.dart\n'
        'genere: codice\n'
        'esecuzioni: 2\n'
        'ultimo_esito: fallita\n'
        'ultima_scrittura: 2026-10-11T18:31:04\n'
        'importato_da: ${radius.direct}\n'
        'dipendenti: ${radius.withinTwo}\n'
        'tags:\n'
        '  - brainiac/file\n'
        '---\n',
      );
      // The frontmatter's only link is the project's.
      expect('[['.allMatches(frontmatterOf(text)), hasLength(1));
      expect(readFrontmatter(text)?['esecuzioni'], 2);

      final body = bodyOf(text);
      expect(RegExp(r'^# ', multiLine: true).hasMatch(body), isFalse);
      expect(
        body,
        startsWith(
          '\nlib/game/water\\_grid.dart · codice · '
          '[[progetti/rete7.md|rete7]]\n',
        ),
      );
      expect(section(body, 'Scritto da'), [
        '- [[esecuzioni/2026-10/task:1.md|nota di task:1]] · fallita · '
            'errore di comunicazione',
        '- [[esecuzioni/2026-10/task:2.md|nota di task:2]] · passata',
      ]);
      expect(section(body, 'Importa'), ['- lib/util.dart']);
      expect(section(body, 'Importato da'), [
        '- lib/main.dart',
        '- lib/ui/hud.dart',
        '- test/water\\_grid\\_test.dart',
      ]);
      expect(section(body, 'Librerie'), ['- collection', '- dart\\:math']);
      expect(body, isNot(contains('ciclo')));
    });

    test('a file only of the code layer: esecuzioni 0, no ultimo_*', () {
      final text = renderFileNote(
        VaultFileNote(
          shownPath: 'lib/util.dart',
          project: rete7Ref,
          scan: rete7Scan(),
          relativePath: 'lib/util.dart',
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      final head = frontmatterOf(text);
      expect(head, contains('\nesecuzioni: 0\n'));
      expect(head, isNot(contains('ultimo_esito')));
      expect(head, isNot(contains('ultima_scrittura')));
      expect(bodyOf(text), isNot(contains('## Scritto da')));
      expect(section(bodyOf(text), 'Importato da'), [
        '- lib/game/water\\_grid.dart',
      ]);
    });

    test('60 imports: 50 links, then «e altri 10»; the plan\'s notes linked, '
        'the others named', () {
      final sources = <String, String>{
        'lib/hub.dart': [
          for (var i = 0; i < 60; i++) "import 'm$i.dart';",
        ].join('\n'),
        for (var i = 0; i < 60; i++) 'lib/m$i.dart': '',
      };
      final scan = SourceGraph.build(
        root: rete7,
        files: sources.keys,
        packageName: 'rete7',
        readDart: (f) => sources[f],
      );
      final text = renderFileNote(
        VaultFileNote(
          shownPath: 'lib/hub.dart',
          project: rete7Ref,
          scan: scan,
          relativePath: 'lib/hub.dart',
        ),
        run: runRef,
        sibling: (rel) => rel == 'lib/m0.dart'
            ? const VaultRef('codice/rete7/lib/m0.dart.md', 'lib/m0.dart')
            : VaultRef.unlinked(rel),
      );
      final imports = section(bodyOf(text), 'Importa');
      expect(imports, hasLength(51));
      expect(imports.last, '- e altri 10');
      expect(imports.first, '- [[codice/rete7/lib/m0.dart.md|lib/m0.dart]]');
      expect(imports.where((l) => l.contains('[[')), hasLength(1));
    });

    test('a file the scan does not list is «altro», without importers; an '
        'import cycle is said', () {
      final yaml = renderFileNote(
        VaultFileNote(
          shownPath: 'pubspec.yaml',
          project: rete7Ref,
          writes: twoWriters().all,
          scan: rete7Scan(),
          relativePath: 'pubspec.yaml',
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(frontmatterOf(yaml), contains('\ngenere: altro\n'));
      expect(frontmatterOf(yaml), isNot(contains('importato_da')));
      expect(frontmatterOf(yaml), isNot(contains('dipendenti')));
      expect(bodyOf(yaml), isNot(contains('## Importa')));
      expect(yaml, isNot(contains('Non c\'è più')));

      // A source file the scan of its project no longer lists is gone: its
      // kind is still its path's; a project not scanned says nothing.
      final gone = renderFileNote(
        VaultFileNote(
          shownPath: 'test/gone_test.dart',
          project: rete7Ref,
          writes: twoWriters().all,
          scan: rete7Scan(),
          relativePath: 'test/gone_test.dart',
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(frontmatterOf(gone), contains('\ngenere: test\n'));
      expect(frontmatterOf(gone), isNot(contains('importato_da')));
      expect(
        bodyOf(gone),
        contains(
          '[[progetti/rete7.md|rete7]]\n\nNon c\'è più nella '
          'cartella del progetto.\n',
        ),
      );
      final unscanned = renderFileNote(
        const VaultFileNote(
          shownPath: 'lib/x.dart',
          project: rete7Ref,
          relativePath: 'lib/x.dart',
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(frontmatterOf(unscanned), contains('\ngenere: altro\n'));
      expect(unscanned, isNot(contains('Non c\'è più')));

      // Outside every project: no project, its path from $HOME.
      final outside = renderFileNote(
        const VaultFileNote(shownPath: '~/note/x.py'),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(frontmatterOf(outside), isNot(contains('progetto')));
      expect(frontmatterOf(outside), contains('\npercorso: ~/note/x.py\n'));

      const cycle = <String, String>{
        'lib/a.dart': "import 'b.dart';",
        'lib/b.dart': "import 'c.dart';",
        'lib/c.dart': "import 'a.dart';",
      };
      final looped = renderFileNote(
        VaultFileNote(
          shownPath: 'lib/a.dart',
          project: rete7Ref,
          scan: SourceGraph.build(
            root: rete7,
            files: cycle.keys,
            packageName: 'rete7',
            readDart: (f) => cycle[f],
          ),
          relativePath: 'lib/a.dart',
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(looped, contains('\nÈ in un ciclo d\'import di 3 file.\n'));
    });

    test('a Plan run\'s proposal is listed apart, never counted', () {
      final graph = KnowledgeGraph.fromJson({
        'nodes': [
          {
            ...task('task:3', startedAt: DateTime.utc(2026, 10, 15, 10)),
            'props': {
              ...(task(
                    'task:3',
                    startedAt: DateTime.utc(2026, 10, 15, 10),
                  )['props']
                  as Map),
              'planMode': 'true',
            },
          },
        ],
        'edges': [
          {
            'from': 'task:3',
            'to': 'file:$rete7/lib/plan.dart',
            'relation': 'proposed',
          },
        ],
      });
      final touches = RunTouches.of(graph);
      final text = renderFileNote(
        VaultFileNote(
          shownPath: 'lib/plan.dart',
          project: rete7Ref,
          proposals: touches.proposedOf('task:3'),
        ),
        run: runRef,
        sibling: unlinkedSibling,
      );
      expect(frontmatterOf(text), contains('\nesecuzioni: 0\n'));
      expect(section(bodyOf(text), 'Proposto da (modalità Piano)'), [
        '- [[esecuzioni/2026-10/task:3.md|nota di task:3]] · passata',
      ]);
    });
  });

  group('a project\'s note (§4.3)', () {
    AgentRunInfo info(String id, DateTime at, {String verdict = 'passed'}) =>
        AgentRunInfo.fromNode(
          GraphNode.fromJson(task(id, startedAt: at, verdict: verdict)),
        );

    final runs = [
      info('task:1', DateTime.utc(2026, 10, 11, 16)),
      info('task:2', DateTime.utc(2026, 10, 12, 8), verdict: 'failed'),
    ];
    const files = [
      VaultRef('codice/rete7/lib/main.dart.md', 'lib/main.dart'),
      VaultRef('codice/rete7/README.md.md', 'README.md'),
    ];

    String render({
      String? description,
      VaultProjectDisk? disk,
      bool sandbox = false,
      VaultNoteOptions options = const VaultNoteOptions(),
    }) => renderProjectNote(
      VaultProjectNote(
        folder: sandbox ? workspace : rete7,
        sandbox: sandbox,
        kind: sandbox ? null : 'Flutter',
        description: description,
        disk: disk ?? VaultProjectDisk(exists: true, scan: rete7Scan()),
        runs: runs,
        files: files,
      ),
      run: runRef,
      options: options,
      wallClock: rome,
    );

    test('the exact frontmatter, no list of links', () {
      expect(
        frontmatterOf(render()),
        '---\n'
        'tipo: progetto\n'
        'cartella: /home/utente/agent_workspace/rete7\n'
        'genere: Flutter\n'
        'esiste: true\n'
        'esecuzioni: 2\n'
        'file_toccati: 2\n'
        'codice_nel_vault: false\n'
        'file_scansionati: 7\n'
        'tags:\n'
        '  - brainiac/progetto\n'
        '---\n',
      );
      final body = bodyOf(render());
      expect(section(body, 'Esecuzioni'), [
        '- [[esecuzioni/2026-10/task:2.md|nota di task:2]] · fallita',
        '- [[esecuzioni/2026-10/task:1.md|nota di task:1]] · passata',
      ]);
      expect(section(body, 'File toccati'), [
        '- [[codice/rete7/lib/main.dart.md|lib/main.dart]]',
        '- [[codice/rete7/README.md.md|README.md]]',
      ]);
      // A folder that is gone, not scanned.
      final gone = frontmatterOf(
        render(disk: const VaultProjectDisk(exists: false)),
      );
      expect(gone, contains('\nesiste: false\n'));
      expect(gone, isNot(contains('file_scansionati')));
    });

    test('the description: its first line on top, all of it under '
        '«Descrizione»; a generator\'s text is none; a key is hidden', () {
      final body = bodyOf(
        render(
          description:
              'Un gioco di acqua e tubi.\nSi gioca a #livelli.\n\n'
              'Ogni livello ha una griglia.',
        ),
      );
      expect(body, startsWith('\nUn gioco di acqua e tubi.\n\n'));
      expect(
        body,
        contains(
          '## Descrizione\nUn gioco di acqua e tubi.\nSi gioca a \\#livelli.\n'
          '\nOgni livello ha una griglia.\n',
        ),
      );

      final one = bodyOf(render(description: 'Un gioco di acqua.'));
      expect(one, startsWith('\nUn gioco di acqua.\n\n'));
      expect(one, isNot(contains('## Descrizione')));

      for (final none in [null, '', '  ', 'A new Flutter project.']) {
        final b = bodyOf(render(description: none));
        expect(b, startsWith('\n$noDescriptionLine\n'), reason: '$none');
        expect(b, isNot(contains('## Descrizione')));
      }

      const key = 'sk-abcdefghijklmnopqrstuvwx1234567890';
      final secret = render(description: 'Il server usa api_key=$key');
      expect(secret, isNot(contains('abcdefghijklmnop')));
      expect(secret, contains(shownPlaceholder));
    });

    test('memory.md: a file:// link without the opt-in; with it the text, '
        'scrubbed, at most 4,000, in its block', () {
      final memory = [
        '- [2026-10-01] la griglia è 8x8',
        '- [2026-10-02] password=hunter2 sul server di prova',
        '- [2026-10-02] si entra con mysql -u root -pS3cretMem2026',
        for (var i = 0; i < 200; i++) '- [2026-10-03] fatto numero $i: acqua',
      ].join('\n');
      final disk = VaultProjectDisk(
        exists: true,
        memoryFile: '$rete7/.brainiac/memory.md',
        memoryText: memory,
      );
      final off = render(disk: disk);
      expect(section(bodyOf(off), 'Memoria del progetto'), [
        '[.brainiac/memory.md]'
            '(file:///home/utente/agent_workspace/rete7/.brainiac/memory.md)',
      ]);
      expect(off, isNot(contains('griglia è 8x8')));

      final on = render(
        disk: disk,
        options: const VaultNoteOptions(projectMemory: true),
      );
      final lines = section(bodyOf(on), 'Memoria del progetto');
      expect(lines[1], '%% brainiac:memoria %%');
      expect(lines[2], '- \\[2026-10-01\\] la griglia è 8x8');
      expect(lines[3], isNot(contains('hunter2')));
      expect(lines[3], contains(shownPlaceholder));
      // Read as a command line, as every text behind an opt-in.
      expect(lines[4], isNot(contains('S3cretMem2026')));
      expect(lines[4], contains(shownPlaceholder));
      expect(lines[lines.length - 2], '- … (troncata)');
      expect(lines.last, '%% brainiac:fine %%');
      final kept = lines.sublist(2, lines.length - 2).join('\n');
      expect(kept.length, lessThanOrEqualTo(4000 + 200 * 4));
      expect(on, isNot(contains('fatto numero 199')));
    });

    test('the sandbox: its own first line, the global memory, no rules nor '
        'skills', () {
      final text = render(
        sandbox: true,
        disk: const VaultProjectDisk(
          exists: true,
          memoryFile: '$workspace/.brainiac/memory.md',
          rulesFile: '$workspace/CLAUDE.md',
          skills: ['deploy'],
        ),
      );
      expect(bodyOf(text), startsWith('\n$sandboxFirstLine\n'));
      expect(section(bodyOf(text), 'Memoria globale'), [
        '[.brainiac/memory.md]'
            '(file:///home/utente/agent_workspace/.brainiac/memory.md)',
      ]);
      expect(text, isNot(contains('## Skill')));
      expect(text, isNot(contains('## Regole')));
      expect(frontmatterOf(text), isNot(contains('genere')));
    });

    test('on the disk: rules only as a link, skills only as names, the '
        'memory\'s text only when asked', () {
      final project = p.join(tmp.path, 'progetto con spazi (1)');
      void write(String rel, String text) => File(p.join(project, rel))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
      write('.brainiac/rules.md', 'SENTINELLA-REGOLE: mai così');
      write('.brainiac/skills/rilascio.md', 'SENTINELLA-SKILL passo 1');
      write('.brainiac/memory.md', '- SENTINELLA-MEMORIA');
      write('lib/main.dart', '// SENTINELLA-CODICE\n');

      final plain = readVaultProjectDisk(project);
      expect(plain.exists, isTrue);
      expect(plain.scan, isNull);
      expect(plain.memoryFile, p.join(project, '.brainiac/memory.md'));
      expect(plain.memoryText, isNull);
      expect(plain.rulesFile, p.join(project, '.brainiac/rules.md'));
      expect(plain.skills, ['rilascio']);

      final text = renderProjectNote(
        VaultProjectNote(folder: project, disk: plain),
        run: runRef,
      );
      expect(text, isNot(contains('SENTINELLA')));
      expect(section(bodyOf(text), 'Skill'), ['- rilascio']);
      expect(section(bodyOf(text), 'Regole'), [
        '[.brainiac/rules.md](${Uri.file(p.join(project, '.brainiac/rules.md')).toString().replaceAll('(', '%28').replaceAll(')', '%29')})',
      ]);
      expect(text, contains('%20%281%29'));

      final asked = readVaultProjectDisk(project, scan: true, memoryText: true);
      expect(asked.scan?.files, ['lib/main.dart']);
      expect(asked.memoryText, '- SENTINELLA-MEMORIA');

      final global = readVaultProjectDisk(project, rulesAndSkills: false);
      expect(global.rulesFile, isNull);
      expect(global.skills, isEmpty);

      expect(readVaultProjectDisk(p.join(tmp.path, 'non-c-e')).exists, isFalse);
    });
  });

  group('in the plan', () {
    late Map<String, dynamic> fixture;
    setUpAll(() {
      fixture =
          jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
              as Map<String, dynamic>;
    });

    VaultInput input() => VaultInput(
      graph: fixture,
      memory: '$homeDir/.brainiac/knowledge_graph.json',
      home: homeDir,
      projects: const [
        VaultProject(rete7, description: 'Un gioco.', kind: 'Flutter'),
        VaultProject('$homeDir/sviluppo/bp', kind: 'Flutter'),
      ],
      agentWorkspace: workspace,
      wallClock: rome,
    );

    final emptyManifest = VaultManifest(
      memory: '$homeDir/.brainiac/knowledge_graph.json',
      createdAt: DateTime.utc(2026, 10, 19),
    );

    test('what to read: every project\'s folder, the scan of those the runs '
        'wrote in, the sandbox', () {
      final needs = vaultDiskNeeds(input());
      expect(needs.projects, [rete7, '$homeDir/sviluppo/bp']);
      expect(needs.scan, {rete7});
      expect(needs.sandbox, workspace);
    });

    test('a note for every file the runs touched, every project and the '
        'sandbox; the runs link to them', () {
      final plan = planVault(
        input(),
        emptyManifest,
        disk: VaultDisk(
          projects: {
            rete7: VaultProjectDisk(exists: true, scan: rete7Scan()),
            '$homeDir/sviluppo/bp': const VaultProjectDisk(exists: true),
          },
          sandbox: const VaultProjectDisk(exists: true),
        ),
      );
      final byKind = <String, List<PlannedFile>>{};
      for (final f in plan.files) {
        byKind.putIfAbsent(f.kind, () => []).add(f);
      }
      expect(byKind['run'], hasLength(12));
      expect(byKind['file']!.map((f) => f.path), [
        'codice/_senza-cartella/lib/old.dart.md',
        'codice/rete7/README.md.md',
        'codice/rete7/lib/game/water_grid.dart.md',
        'codice/rete7/lib/level2.dart.md',
        'codice/rete7/lib/main.dart.md',
        'codice/rete7/lib/plan.dart.md',
        'codice/rete7/lib/plan_old.dart.md',
        'codice/rete7/lib/ui/hud.dart.md',
        'codice/rete7/test/hud_test.dart.md',
      ]);
      expect(byKind['project']!.map((f) => (f.path, f.source)), [
        ('progetti/Sandbox degli agenti.md', 'sandbox'),
        ('progetti/bp.md', 'project:$homeDir/sviluppo/bp'),
        ('progetti/rete7.md', 'project:$rete7'),
      ]);
      expect(plan.files.last.kind, 'home');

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

      final main = plan.files.firstWhere(
        (f) => f.path == 'codice/rete7/lib/main.dart.md',
      );
      expect(main.touched, isTrue);
      // Three runs wrote it; the one that ended last was cut short by the
      // app's closing.
      expect(frontmatterOf(main.text), contains('\nesecuzioni: 3\n'));
      expect(frontmatterOf(main.text), contains('\nultimo_esito: fallita\n'));
      expect(
        section(bodyOf(main.text), 'Scritto da').first,
        startsWith(
          '- [[esecuzioni/2026-10/2026-10-17 17.00 rete7.md|17 ott 17:00]]',
        ),
      );
      expect(section(bodyOf(main.text), 'Importa'), [
        '- [[codice/rete7/lib/game/water_grid.dart.md|'
            'lib/game/water_grid.dart]]',
      ]);
      final plan2 = plan.files.firstWhere(
        (f) => f.path == 'codice/rete7/lib/plan.dart.md',
      );
      expect(plan2.touched, isFalse);

      final project = plan.files.firstWhere(
        (f) => f.path == 'progetti/rete7.md',
      );
      expect(frontmatterOf(project.text), contains('\nesecuzioni: 10\n'));
      expect(frontmatterOf(project.text), contains('\nfile_toccati: 6\n'));
      expect(bodyOf(project.text), startsWith('\nUn gioco.\n'));
      final sandbox = plan.files.firstWhere((f) => f.source == 'sandbox');
      expect(frontmatterOf(sandbox.text), contains('\nesecuzioni: 2\n'));
      expect(section(bodyOf(sandbox.text), 'File toccati'), [
        '- [[codice/_senza-cartella/lib/old.dart.md|lib/old.dart]]',
      ]);

      final home = plan.files.last.text;
      expect(section(home, 'Progetti'), [
        '- [[progetti/bp.md|bp]]',
        '- [[progetti/rete7.md|rete7]]',
        '- [[progetti/Sandbox degli agenti.md|Sandbox degli agenti]]',
      ]);
    });
  });

  test(
    'acceptance: a sentinel in a source file never reaches a note',
    () async {
      final home = tmp.resolveSymbolicLinksSync();
      final ws = p.join(home, 'agent_workspace');
      final project = p.join(ws, 'rete7');
      const sentinel = 'SENTINELLA-7f3a-NON-USCIRE';
      void write(String rel, String text) => File(p.join(project, rel))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
      write('pubspec.yaml', 'name: rete7\n# $sentinel\n');
      write(
        'lib/main.dart',
        "// $sentinel\nimport 'game/water_grid.dart';\n"
            "const s = '$sentinel';\n",
      );
      write(
        'lib/game/water_grid.dart',
        "import 'dart:math';\n/* $sentinel */\nclass WaterGrid {}\n",
      );
      write('README.md', '# $sentinel\n');
      write('.brainiac/rules.md', sentinel);
      write('.brainiac/skills/rilascio.md', sentinel);
      write('.brainiac/memory.md', sentinel);
      write('.brainiac/description.md', 'Un gioco di acqua.');

      final graph = {
        'nodes': [
          task(
            'task:1791735173214',
            startedAt: DateTime.utc(2026, 10, 11, 16, 12, 53),
            project: project,
          ),
          {
            'id': 'file:$project/lib/main.dart',
            'type': 'file',
            'label': 'main.dart',
            'props': {'path': 'lib/main.dart'},
          },
          {
            'id': 'file:$project/lib/game/water_grid.dart',
            'type': 'file',
            'label': 'water_grid.dart',
            'props': {'path': 'lib/game/water_grid.dart'},
          },
        ],
        'edges': [
          wrote('task:1791735173214', '$project/lib/main.dart'),
          wrote('task:1791735173214', '$project/lib/game/water_grid.dart'),
        ],
      };
      final vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
      final report = await exportVault(
        VaultRequest(
          root: vault,
          input: VaultInput(
            graph: graph,
            memory: p.join(home, '.brainiac', 'knowledge_graph.json'),
            home: home,
            projects: [
              VaultProject(project, description: 'Un gioco di acqua.'),
            ],
            agentWorkspace: ws,
            wallClock: rome,
          ),
          create: true,
          projectRoots: [ws],
          rules: const VaultRootRules(temporary: []),
        ),
      );
      expect(report.status, VaultExportStatus.exported);
      expect(report.errors, isEmpty);
      final notes = [
        for (final e in Directory(vault).listSync(recursive: true))
          if (e is File) e,
      ];
      expect(
        notes.map((f) => p.relative(f.path, from: vault)),
        containsAll([
          'codice/rete7/lib/main.dart.md',
          'codice/rete7/lib/game/water_grid.dart.md',
          'progetti/rete7.md',
        ]),
      );
      for (final f in notes) {
        expect(
          f.readAsStringSync(),
          isNot(contains(sentinel)),
          reason: p.relative(f.path, from: vault),
        );
      }
      // The structure did get there.
      final grid = File(
        p.join(vault, 'codice/rete7/lib/game/water_grid.dart.md'),
      ).readAsStringSync();
      expect(grid, contains('\nimportato_da: 1\n'));
      expect(grid, contains('## Librerie\n- dart\\:math'));
      expect(scanSourceGraphSync(project).files, contains('lib/main.dart'));
    },
  );
}
