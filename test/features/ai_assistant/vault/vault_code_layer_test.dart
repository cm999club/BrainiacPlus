import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_code_notes.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_lock.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §8.4, §12 and §16 commit 15: the code layer, project by project.
// Turned on, a project gets one note per code and test file of the app's
// own scan; turned off, or when a file leaves a trustworthy scan, the
// app's intact code notes go. A note the user changed stays theirs and
// leaves the manifest; a note a run wrote stays (D5). A scan that failed,
// was cut short or lost more than half the files deletes nothing, and the
// report says so; a project past 2,000 code and test files is refused.
// Projects and memories are invented, in temporary folders.

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const runId = 'task:1791735173214';

/// bp's sources: who imports whom. README.md is a document, not code.
const bpSources = <String, String>{
  'pubspec.yaml': 'name: bp\n',
  'lib/main.dart': "import 'src/a.dart';\n",
  'lib/src/a.dart': '',
  'lib/src/b.dart': "import 'a.dart';\n",
  'test/a_test.dart': "import 'package:bp/src/a.dart';\n",
  'README.md': '# bp\n',
};

/// A memory with one run on [project] that wrote its lib/main.dart, or an
/// empty one.
Map<String, dynamic> memoryOf(String project, {bool withRun = true}) => {
  'nodes': [
    if (withRun) ...[
      {
        'id': runId,
        'type': 'task',
        'label': 'Una richiesta inventata',
        'props': {
          'outcome': 'completed',
          'source': 'inline',
          'planMode': 'false',
          'project': project,
          'root': project,
          'startedAt': DateTime.utc(2026, 10, 11, 16, 12, 53).toIso8601String(),
          'durationMs': '60000',
          'verdict': 'passed',
          'stopCode': 'done',
        },
      },
      {
        'id': 'file:$project/lib/main.dart',
        'type': 'file',
        'label': 'main.dart',
        'props': {'path': 'lib/main.dart'},
      },
    ],
  ],
  'edges': [
    if (withRun)
      {'from': runId, 'to': 'file:$project/lib/main.dart', 'relation': 'wrote'},
  ],
};

/// The lines of the section `## <title>` of [text].
List<String> section(String text, String title) {
  final start = text.indexOf('## $title\n');
  if (start < 0) return const [];
  final rest = text.substring(start + title.length + 4);
  final end = rest.indexOf('\n\n');
  return (end < 0 ? rest : rest.substring(0, end)).trimRight().split('\n');
}

VaultManifest manifestOf(String root) =>
    (readVaultManifest(root) as ManifestLoaded).manifest;

Map<String, String> codeEntriesOf(VaultManifest m) => {
  for (final MapEntry(key: path, value: entry) in m.entries.entries)
    if (entry.kind == 'code') path: entry.source,
};

void main() {
  late Directory tmp;
  late String home;
  late String ws;
  late String bp;
  late String vault;
  late String memoryFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vault_code_layer_');
    home = tmp.resolveSymbolicLinksSync();
    ws = p.join(home, 'BrainiacPlus', 'agent_workspace');
    bp = p.join(home, 'sviluppo', 'bp');
    vault = p.join(home, 'Documents', 'BrainiacPlus Vault');
    memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    for (final MapEntry(key: rel, value: text) in bpSources.entries) {
      File(p.join(bp, rel))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String read(String path) => File(p.join(vault, path)).readAsStringSync();
  bool exists(String path) => File(p.join(vault, path)).existsSync();

  /// One export of the app, into [vault] (created by the first); with
  /// [scope], an export after a run in those projects (§8.5).
  VaultReport export({
    Set<String> code = const {},
    Map<String, dynamic>? graph,
    Set<String>? scope,
    List<String> also = const [],
    VaultLimits limits = const VaultLimits(),
  }) => exportVaultNow(
    VaultRequest(
      root: vault,
      input: VaultInput(
        graph: graph ?? memoryOf(bp),
        memory: memoryFile,
        home: home,
        projects: [
          VaultProject(bp, kind: 'Flutter'),
          for (final other in also) VaultProject(other, kind: 'Flutter'),
        ],
        agentWorkspace: ws,
        wallClock: rome,
        codeProjects: code,
        codeScope: scope,
        limits: limits,
      ),
      create: !Directory(vault).existsSync(),
      projectRoots: [ws, p.join(home, 'sviluppo')],
      rules: const VaultRootRules(temporary: []),
      locking: const VaultLocking(wait: Duration(milliseconds: 10)),
    ),
  );

  group('turning a project on and off', () {
    test('on: one note per code and test file, linked to one another; the '
        'file a run wrote stays a file note; the project says so', () {
      final report = export(code: {bp});
      expect(report.status, VaultExportStatus.exported);
      expect(report.errors, isEmpty);
      expect(report.codeIssues, isEmpty);

      final m = manifestOf(vault);
      expect(codeEntriesOf(m), {
        'codice/bp/lib/src/a.dart.md': 'file:$bp/lib/src/a.dart',
        'codice/bp/lib/src/b.dart.md': 'file:$bp/lib/src/b.dart',
        'codice/bp/test/a_test.dart.md': 'file:$bp/test/a_test.dart',
      });
      final main = m.entries['codice/bp/lib/main.dart.md']!;
      expect(main.kind, 'file');
      expect(main.touched, isTrue);
      // A document is not code: README.md has no note.
      expect(exists('codice/bp/README.md.md'), isFalse);
      // The scan the deletions will be measured against: all its files.
      expect(m.scans, {bp: 5});

      final a = read('codice/bp/lib/src/a.dart.md');
      expect(a, contains('\ntipo: file\n'));
      expect(a, contains('\ngenere: codice\n'));
      expect(a, contains('\nesecuzioni: 0\n'));
      expect(a, contains('\n  - brainiac/file\n'));
      expect(section(a, 'Importato da'), [
        '- [[codice/bp/lib/main.dart.md|lib/main.dart]]',
        '- [[codice/bp/lib/src/b.dart.md|lib/src/b.dart]]',
        '- [[codice/bp/test/a_test.dart.md|test/a_test.dart]]',
      ]);
      expect(
        read('codice/bp/test/a_test.dart.md'),
        contains('\ngenere: test\n'),
      );
      // The note of the file the run wrote now links its imports.
      expect(section(read('codice/bp/lib/main.dart.md'), 'Importa'), [
        '- [[codice/bp/lib/src/a.dart.md|lib/src/a.dart]]',
      ]);
      final project = read('progetti/bp.md');
      expect(project, contains('\ncodice_nel_vault: true\n'));
      expect(project, contains('\nfile_scansionati: 5\n'));

      // Again, nothing changed: nothing to write.
      final again = export(code: {bp});
      expect(again.writes, 0);
      expect(again.removed, isEmpty);
    });

    test('a file gone from a trustworthy scan: its intact note goes', () {
      export(code: {bp});
      File(p.join(bp, 'lib/src/b.dart')).deleteSync();

      final report = export(code: {bp});
      expect(report.removed, ['codice/bp/lib/src/b.dart.md']);
      expect(report.released, isEmpty);
      expect(exists('codice/bp/lib/src/b.dart.md'), isFalse);
      final m = manifestOf(vault);
      expect(m.entries.containsKey('codice/bp/lib/src/b.dart.md'), isFalse);
      expect(m.scans, {bp: 4});
      // Its importer's note follows: one importer fewer.
      expect(
        section(read('codice/bp/lib/src/a.dart.md'), 'Importato da'),
        isNot(contains('- [[codice/bp/lib/src/b.dart.md|lib/src/b.dart]]')),
      );
    });

    test('off: the intact code notes go, the file a run wrote stays, a code '
        'note the user changed stays and leaves the manifest', () {
      export(code: {bp});
      final changed = File(p.join(vault, 'codice/bp/lib/src/b.dart.md'));
      changed.writeAsStringSync(
        '${changed.readAsStringSync()}\nUn appunto mio.\n',
      );

      final report = export();
      expect(report.errors, isEmpty);
      expect(
        report.removed,
        unorderedEquals([
          'codice/bp/lib/src/a.dart.md',
          'codice/bp/test/a_test.dart.md',
        ]),
      );
      expect(report.released, ['codice/bp/lib/src/b.dart.md']);
      expect(report.changed, isEmpty);
      expect(exists('codice/bp/lib/src/a.dart.md'), isFalse);
      expect(exists('codice/bp/test/a_test.dart.md'), isFalse);
      expect(read('codice/bp/lib/src/b.dart.md'), contains('Un appunto mio.'));
      expect(exists('codice/bp/lib/main.dart.md'), isTrue);

      final m = manifestOf(vault);
      expect(m.entries.keys.where((k) => k.startsWith('codice/')), [
        'codice/bp/lib/main.dart.md',
      ]);
      expect(m.entries['codice/bp/lib/main.dart.md']!.kind, 'file');
      expect(m.scans, isEmpty);
      // The app's folder left empty goes; the one with the user's note
      // stays.
      expect(report.removedDirs, contains('codice/bp/test'));
      expect(
        Directory(p.join(vault, 'codice/bp/lib/src')).existsSync(),
        isTrue,
      );
      expect(read('progetti/bp.md'), contains('\ncodice_nel_vault: false\n'));

      // From then on the changed note is the user's: never written, never
      // removed, never counted.
      final again = export();
      expect(again.writes, 0);
      expect(again.removed, isEmpty);
      expect(again.released, isEmpty);
      expect(again.foreign, isEmpty);
      expect(again.changed, isEmpty);
    });

    test('a file a run once wrote stays a file note even after the memory '
        'forgot the run, with the layer on and then off', () {
      export(code: {bp});
      final forgot = memoryOf(bp, withRun: false);
      export(code: {bp}, graph: forgot);
      final entry = manifestOf(vault).entries['codice/bp/lib/main.dart.md']!;
      expect(entry.kind, 'file');
      expect(entry.touched, isTrue);

      final off = export(graph: forgot);
      expect(off.removed, isNot(contains('codice/bp/lib/main.dart.md')));
      expect(exists('codice/bp/lib/main.dart.md'), isTrue);
      expect(
        manifestOf(vault).entries['codice/bp/lib/main.dart.md']!.kind,
        'file',
      );
    });

    test('off removes even when the project\'s folder is gone: turning '
        'off is the user\'s word, not a scan', () {
      export(code: {bp});
      Directory(bp).renameSync(p.join(home, 'altrove'));
      final report = export();
      expect(report.removed, hasLength(3));
      expect(codeEntriesOf(manifestOf(vault)), isEmpty);
    });

    test('a copy of bp in the layer too: its code notes are twins of bp\'s, '
        'and moving the folder above both follows each to its own place', () {
      final copy = p.join(home, 'sviluppo', 'bp-copia');
      for (final MapEntry(key: rel, value: text) in bpSources.entries) {
        File(p.join(copy, rel))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      VaultReport both() => export(code: {bp, copy}, also: [copy]);
      expect(both().errors, isEmpty);
      final before = manifestOf(vault);
      for (final rel in [
        'lib/src/a.dart',
        'lib/src/b.dart',
        'test/a_test.dart',
      ]) {
        expect(
          before.entries['codice/bp-copia/$rel.md']!.own,
          before.entries['codice/bp/$rel.md']!.own,
          reason: rel,
        );
      }
      Directory(p.join(vault, 'archivio')).createSync();
      Directory(
        p.join(vault, 'codice'),
      ).renameSync(p.join(vault, 'archivio', 'codice'));

      final report = both();
      expect(report.gone, isEmpty);
      expect(report.changed, isEmpty);
      expect(report.followed, hasLength(8));
      for (final f in report.followed) {
        expect(f.to, 'archivio/${f.from}');
      }
      // The links come back with the full path, to the notes' new places.
      expect(
        section(read('archivio/codice/bp-copia/lib/src/a.dart.md'), 'Importa'),
        isEmpty,
      );
      expect(section(read('archivio/codice/bp/lib/src/b.dart.md'), 'Importa'), [
        '- [[archivio/codice/bp/lib/src/a.dart.md|lib/src/a.dart]]',
      ]);
      expect(
        section(read('archivio/codice/bp-copia/lib/src/b.dart.md'), 'Importa'),
        ['- [[archivio/codice/bp-copia/lib/src/a.dart.md|lib/src/a.dart]]'],
      );

      final again = both();
      expect(again.gone, isEmpty);
      expect(again.writes, 0);
    });
  });

  group('after a run, only its project (§8.5)', () {
    late String bq;
    setUp(() {
      bq = p.join(home, 'sviluppo', 'bq');
      for (final MapEntry(key: rel, value: text) in const {
        'pubspec.yaml': 'name: bq\n',
        'lib/main.dart': "import 'src/c.dart';\n",
        'lib/src/c.dart': '',
      }.entries) {
        File(p.join(bq, rel))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
    });

    /// An export with both projects in the code layer; bp has the run.
    VaultReport both({
      Set<String>? scope,
      VaultLimits limits = const VaultLimits(),
    }) => export(code: {bp, bq}, scope: scope, also: [bq], limits: limits);

    test('an unchanged vault: a scoped export writes nothing, and links '
        'to the code notes it leaves out as before', () {
      final full = both();
      expect(full.errors, isEmpty);
      expect(
        codeEntriesOf(manifestOf(vault)).values,
        unorderedEquals([
          'file:$bp/lib/src/a.dart',
          'file:$bp/lib/src/b.dart',
          'file:$bp/test/a_test.dart',
          'file:$bq/lib/main.dart',
          'file:$bq/lib/src/c.dart',
        ]),
      );

      // A run in the sandbox: no project of the layer is rescanned, yet
      // bp's main.dart still links lib/src/a.dart, and bq's note still
      // says how many files its scan had.
      for (final scope in [
        <String>{},
        {bp},
        {bq},
        {ws},
      ]) {
        final scoped = both(scope: scope);
        expect(scoped.errors, isEmpty, reason: '$scope');
        expect(scoped.writes, 0, reason: '$scope');
        expect(scoped.removed, isEmpty, reason: '$scope');
        expect(scoped.changed, isEmpty, reason: '$scope');
      }
      expect(section(read('codice/bp/lib/main.dart.md'), 'Importa'), [
        '- [[codice/bp/lib/src/a.dart.md|lib/src/a.dart]]',
      ]);
      expect(read('progetti/bq.md'), contains('\nfile_scansionati: 2\n'));
      expect(read('progetti/bq.md'), contains('\ncodice_nel_vault: true\n'));
    });

    test('a project the layer held back reads the same in a scoped export '
        'as in the full one: not in the vault, its last scan, its notes '
        'unlinked — and nothing is rewritten', () {
      expect(both().errors, isEmpty);
      // Both grow past a ceiling of 4 code and test files: bp has the
      // run, so a scoped export scans it anyway; bq has none.
      void add(String root, String rel) => File(p.join(root, rel))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('');
      add(bp, 'lib/src/z.dart');
      for (final rel in ['lib/src/d.dart', 'lib/src/e.dart', 'lib/f.dart']) {
        add(bq, rel);
      }
      const four = VaultLimits(codeFilesPerProject: 4);

      final full = both(limits: four);
      expect(full.errors, isEmpty);
      expect(
        {for (final i in full.codeIssues) i.project: i.problem},
        {bp: VaultCodeProblem.tooManyFiles, bq: VaultCodeProblem.tooManyFiles},
      );
      final bpNote = read('progetti/bp.md');
      final bqNote = read('progetti/bq.md');
      expect(bpNote, contains('\ncodice_nel_vault: false\n'));
      expect(bpNote, contains('\nfile_scansionati: 6\n'));
      expect(bqNote, contains('\ncodice_nel_vault: false\n'));
      expect(bqNote, contains('\nfile_scansionati: 5\n'));
      // The notes held back stay on disk, unlinked.
      expect(exists('codice/bp/lib/src/a.dart.md'), isTrue);
      expect(section(read('codice/bp/lib/main.dart.md'), 'Importa'), [
        '- lib/src/a.dart',
      ]);
      final notes = {
        for (final path in [
          'progetti/bp.md',
          'progetti/bq.md',
          'codice/bp/lib/main.dart.md',
        ])
          path: read(path),
      };

      for (final scope in [
        {bq},
        {bp},
        <String>{},
      ]) {
        final scoped = both(scope: scope, limits: four);
        expect(scoped.errors, isEmpty, reason: '$scope');
        expect(scoped.written, isEmpty, reason: '$scope');
        expect(scoped.removed, isEmpty, reason: '$scope');
        for (final MapEntry(key: path, value: text) in notes.entries) {
          expect(read(path), text, reason: '$scope: $path');
        }
      }

      // bq back under the ceiling in a scoped export of its own: in the
      // vault again, and the exports that leave it out say so too.
      for (final rel in ['lib/src/d.dart', 'lib/src/e.dart']) {
        File(p.join(bq, rel)).deleteSync();
      }
      final back = both(scope: {bq}, limits: four);
      expect(back.codeIssues, isEmpty);
      expect(read('progetti/bq.md'), contains('\ncodice_nel_vault: true\n'));
      expect(read('progetti/bq.md'), contains('\nfile_scansionati: 3\n'));
      final afterRun = both(scope: {bp}, limits: four);
      expect(afterRun.written, isEmpty);
      expect(read('progetti/bq.md'), contains('\ncodice_nel_vault: true\n'));
      expect(read('progetti/bq.md'), contains('\nfile_scansionati: 3\n'));
    });

    test('a manifest of the F6 as shipped, without verdicts: a scoped '
        'export goes by the scans as before, and each rescan writes the '
        'project\'s verdict', () {
      expect(both().errors, isEmpty);
      final file = File(vaultManifestPath(vault));
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      expect(json.remove('verdicts'), isNotNull);
      file.writeAsStringSync(jsonEncode(json));

      final scoped = both(scope: {bp});
      expect(scoped.errors, isEmpty);
      expect(scoped.written, isEmpty);
      expect(read('progetti/bq.md'), contains('\ncodice_nel_vault: true\n'));
      expect(read('progetti/bq.md'), contains('\nfile_scansionati: 2\n'));
      expect(section(read('codice/bp/lib/main.dart.md'), 'Importa'), [
        '- [[codice/bp/lib/src/a.dart.md|lib/src/a.dart]]',
      ]);
      expect(manifestOf(vault).verdicts, {
        bp: const VaultCodeVerdict(inVault: true, files: 5),
      });

      expect(both().written, isEmpty);
      expect(manifestOf(vault).verdicts, {
        bp: const VaultCodeVerdict(inVault: true, files: 5),
        bq: const VaultCodeVerdict(inVault: true, files: 2),
      });
    });

    test('a file gone from the other project: its note is neither '
        'rewritten nor removed until a full export', () {
      both();
      File(p.join(bq, 'lib/src/c.dart')).deleteSync();

      final scoped = both(scope: {bp});
      expect(scoped.removed, isEmpty);
      expect(scoped.writes, 0);
      expect(exists('codice/bq/lib/src/c.dart.md'), isTrue);
      final m = manifestOf(vault);
      expect(m.entries.containsKey('codice/bq/lib/src/c.dart.md'), isTrue);
      expect(m.scans[bq], 2);

      final full = both();
      expect(full.removed, ['codice/bq/lib/src/c.dart.md']);
      expect(manifestOf(vault).scans[bq], 1);
    });

    test('the run\'s own project is rescanned: a file gone from it goes', () {
      both();
      File(p.join(bp, 'lib/src/b.dart')).deleteSync();
      final scoped = both(scope: {bp});
      expect(scoped.removed, ['codice/bp/lib/src/b.dart.md']);
      expect(exists('codice/bq/lib/src/c.dart.md'), isTrue);
    });

    test('a note of the other project the user changed is still counted', () {
      both();
      final mine = File(p.join(vault, 'codice/bq/lib/src/c.dart.md'));
      mine.writeAsStringSync('${mine.readAsStringSync()}\nUn appunto mio.\n');
      final scoped = both(scope: {bp});
      expect(scoped.changed, ['codice/bq/lib/src/c.dart.md']);
      expect(read('codice/bq/lib/src/c.dart.md'), contains('Un appunto mio.'));
    });

    test('what a scoped export reads: the scans of the run\'s project and '
        'of the projects the runs wrote in', () {
      VaultInput inputOf(Set<String>? scope) => VaultInput(
        graph: memoryOf(bp),
        memory: memoryFile,
        home: home,
        projects: [VaultProject(bp), VaultProject(bq)],
        agentWorkspace: ws,
        codeProjects: {bp, bq},
        codeScope: scope,
      );
      expect(vaultDiskNeeds(inputOf(null)).scan, {bp, bq});
      expect(vaultDiskNeeds(inputOf(const {})).scan, {bp});
      expect(vaultDiskNeeds(inputOf({bq})).scan, {bp, bq});
      expect(vaultDiskNeeds(inputOf({bq})).projects, [bp, bq]);
    });
  });

  group('the deletion guard', () {
    const fakeBp = '/home/utente/sviluppo/bp';
    const fakeMemory = '/home/utente/.brainiac/knowledge_graph.json';
    final scanned = ['lib/main.dart', 'lib/src/a.dart', 'README.md'];

    SourceGraph scanOf(List<String> files, {bool truncated = false}) =>
        SourceGraph.build(
          root: fakeBp,
          files: files,
          packageName: 'bp',
          readDart: (_) => '',
          truncated: truncated,
        );

    VaultInput inputOf(
      Set<String> code, {
      VaultLimits limits = const VaultLimits(),
      List<String> projects = const [fakeBp],
    }) => VaultInput(
      graph: const {'nodes': [], 'edges': []},
      memory: fakeMemory,
      home: '/home/utente',
      projects: [for (final path in projects) VaultProject(path)],
      wallClock: rome,
      codeProjects: code,
      limits: limits,
    );

    VaultDisk diskOf(VaultProjectDisk bpDisk) =>
        VaultDisk(projects: {fakeBp: bpDisk});

    VaultReport apply(VaultInput input, VaultDisk disk) => applyVaultPlan(
      vault,
      create: true,
      memory: fakeMemory,
      plan: (m) => planVault(input, m, disk: disk),
    );

    setUp(() => Directory(vault).createSync(recursive: true));

    /// A first export with bp's code layer on a trustworthy scan.
    void turnedOn() {
      final report = apply(
        inputOf({fakeBp}),
        diskOf(VaultProjectDisk(exists: true, scan: scanOf(scanned))),
      );
      expect(report.errors, isEmpty);
      expect(codeEntriesOf(manifestOf(vault)).keys, [
        'codice/bp/lib/main.dart.md',
        'codice/bp/lib/src/a.dart.md',
      ]);
      expect(manifestOf(vault).scans, {fakeBp: 3});
    }

    void nothingRemoved(VaultReport report) {
      expect(report.removed, isEmpty);
      expect(report.released, isEmpty);
      expect(codeEntriesOf(manifestOf(vault)), hasLength(2));
      expect(exists('codice/bp/lib/main.dart.md'), isTrue);
      expect(exists('codice/bp/lib/src/a.dart.md'), isTrue);
      expect(manifestOf(vault).scans, {fakeBp: 3});
    }

    test('a failed scan deletes nothing, and the report says so', () {
      turnedOn();
      for (final disk in const [
        VaultProjectDisk(exists: false),
        VaultProjectDisk(exists: true),
      ]) {
        final report = apply(inputOf({fakeBp}), diskOf(disk));
        nothingRemoved(report);
        expect(report.codeIssues.single.project, fakeBp);
        expect(report.codeIssues.single.problem, VaultCodeProblem.scanFailed);
      }
      // A project in the layer whose folder was never read at all.
      final report = apply(inputOf({fakeBp}), const VaultDisk());
      nothingRemoved(report);
      expect(report.codeIssues.single.problem, VaultCodeProblem.scanFailed);
    });

    test('a truncated scan writes no code note and deletes nothing', () {
      turnedOn();
      final report = apply(
        inputOf({fakeBp}),
        diskOf(
          VaultProjectDisk(
            exists: true,
            scan: scanOf(['lib/main.dart'], truncated: true),
          ),
        ),
      );
      nothingRemoved(report);
      expect(report.written.where((w) => w.startsWith('codice/')), isEmpty);
      expect(report.codeIssues.single.problem, VaultCodeProblem.truncated);
    });

    test('a scan with less than half the files of the last trustworthy one '
        'deletes nothing; half of them is trustworthy again', () {
      turnedOn();
      // 1 file of 3: a disk half unmounted, a branch switched.
      final shrunk = apply(
        inputOf({fakeBp}),
        diskOf(VaultProjectDisk(exists: true, scan: scanOf(['lib/main.dart']))),
      );
      nothingRemoved(shrunk);
      final issue = shrunk.codeIssues.single;
      expect(issue.problem, VaultCodeProblem.shrunk);
      expect(issue.files, 1);
      expect(issue.previous, 3);

      // 2 of 3 is not less than half: the scan is believed, a.dart goes.
      final believed = apply(
        inputOf({fakeBp}),
        diskOf(
          VaultProjectDisk(
            exists: true,
            scan: scanOf(['lib/main.dart', 'README.md']),
          ),
        ),
      );
      expect(believed.codeIssues, isEmpty);
      expect(believed.removed, ['codice/bp/lib/src/a.dart.md']);
      expect(manifestOf(vault).scans, {fakeBp: 2});
    });

    test('past 2,000 code and test files a project is refused: no note '
        'written, none removed; 2,000 is still in', () {
      List<String> files(int n) => [
        for (var i = 0; i < n; i++) 'lib/f${i.toString().padLeft(4, '0')}.dart',
      ];
      final atLimit = planVault(
        inputOf({fakeBp}),
        VaultManifest(
          memory: fakeMemory,
          createdAt: DateTime.utc(2026, 10, 19),
        ),
        disk: diskOf(VaultProjectDisk(exists: true, scan: scanOf(files(2000)))),
      );
      expect(atLimit.codeNotes, hasLength(2000));
      expect(atLimit.code.issues, isEmpty);

      turnedOn();
      final report = apply(
        inputOf({fakeBp}),
        diskOf(
          VaultProjectDisk(
            exists: true,
            scan: scanOf([...files(2000), 'test/f_test.dart', 'README.md']),
          ),
        ),
      );
      nothingRemoved(report);
      expect(report.written.where((w) => w.startsWith('codice/')), isEmpty);
      final issue = report.codeIssues.single;
      expect(issue.problem, VaultCodeProblem.tooManyFiles);
      expect(issue.files, 2001);
      expect(read('progetti/bp.md'), contains('\ncodice_nel_vault: false\n'));
      expect(
        vaultCodeIssueSentence(issue, name: 'bp'),
        'bp · troppi file: 2.001 (al più 2.000)',
      );
    });

    test('past the vault\'s notes no new project joins the layer; one '
        'already in it stays', () {
      const other = '/home/utente/sviluppo/altro';
      final otherScan = SourceGraph.build(
        root: other,
        files: const ['lib/x.dart', 'lib/y.dart'],
        packageName: 'altro',
        readDart: (_) => '',
      );
      VaultDisk both() => VaultDisk(
        projects: {
          fakeBp: VaultProjectDisk(exists: true, scan: scanOf(scanned)),
          other: VaultProjectDisk(exists: true, scan: otherScan),
        },
      );
      const projects = [fakeBp, other];
      // The notes but the code layer's.
      final rest = planVault(
        inputOf(const {}, projects: projects),
        VaultManifest(
          memory: fakeMemory,
          createdAt: DateTime.utc(2026, 10, 19),
        ),
        disk: both(),
      ).files.length;

      apply(inputOf({other}, projects: projects), both());
      expect(codeEntriesOf(manifestOf(vault)), hasLength(2));

      // altro's 2 notes are in; bp's 2 would pass the ceiling by one.
      final full = apply(
        inputOf(
          {fakeBp, other},
          projects: projects,
          limits: VaultLimits(notes: rest + 3),
        ),
        both(),
      );
      expect(full.codeIssues.single.project, fakeBp);
      expect(full.codeIssues.single.problem, VaultCodeProblem.tooManyNotes);
      expect(codeEntriesOf(manifestOf(vault)).keys, [
        'codice/altro/lib/x.dart.md',
        'codice/altro/lib/y.dart.md',
      ]);
      expect(
        vaultCodeIssueSentence(full.codeIssues.single, name: 'bp'),
        'bp · il vault ha già troppe note (al più ${rest + 3})',
      );

      // At the ceiling exactly, it joins.
      final fits = apply(
        inputOf(
          {fakeBp, other},
          projects: projects,
          limits: VaultLimits(notes: rest + 4),
        ),
        both(),
      );
      expect(fits.codeIssues, isEmpty);
      expect(codeEntriesOf(manifestOf(vault)), hasLength(4));
    });

    test('the card\'s words for a scan it does not believe', () {
      for (final problem in const [
        VaultCodeProblem.scanFailed,
        VaultCodeProblem.truncated,
        VaultCodeProblem.shrunk,
      ]) {
        expect(
          vaultCodeIssueSentence(VaultCodeIssue(fakeBp, problem), name: 'bp'),
          'Scansione di bp incompleta: non tolgo note',
        );
      }
    });

    test('the writer removes only the app\'s untouched code notes', () {
      turnedOn();
      final report = applyVaultPlan(
        vault,
        memory: fakeMemory,
        plan: (m) {
          final plan = planVault(
            inputOf({fakeBp}),
            m,
            disk: diskOf(VaultProjectDisk(exists: true, scan: scanOf(scanned))),
          );
          // A plan that asks too much: the project's note and the index.
          return VaultWork(
            files: [
              for (final f in plan.files)
                if (f.kind != 'project' && f.kind != 'home') f,
            ],
            code: VaultCodeChanges(
              remove: {plan.projectNotes['project:$fakeBp']!, homeNotePath},
            ),
          );
        },
      );
      expect(report.removed, isEmpty);
      expect(report.errors.map((e) => e.path), [
        homeNotePath,
        'progetti/bp.md',
      ]);
      expect(exists('progetti/bp.md'), isTrue);
      expect(exists(homeNotePath), isTrue);
    });
  });
}
