import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §8.3 and §16 commit 6: a plan is applied without touching what
// the app did not write. A note the user renamed or moved is followed, what
// Obsidian rewrites after a rename stays the app's, a note the user changed
// is theirs; an export cut short is picked up from the journal, a lost
// manifest is rebuilt by adoption. Every test works in its own temporary
// folder.

late Directory dir;
String get root => dir.path;

const memory = '/home/utente/.brainiac/knowledge_graph.json';

const runPath = 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md';
const projectPath = 'progetti/rete7.md';

String fixture(String name) =>
    File('test/fixtures/vault/obsidian/$name').readAsStringSync();

PlannedFile planned(
  String path,
  String text, {
  String kind = 'run',
  String? source,
  bool? touched,
  List<String>? runs,
}) => PlannedFile(
  path: path,
  kind: kind,
  source: source ?? 'task:$path',
  text: text,
  touched: touched,
  runs: runs,
);

/// [files] at the paths the manifest froze for their sources (D6), as the
/// plan (commit 8) will hand them over.
List<PlannedFile> atFrozen(VaultManifest manifest, List<PlannedFile> files) {
  final frozen = frozenPathsOf(manifest);
  return [
    for (final f in files)
      switch (frozen[f.source]) {
        final path? when path != f.path => PlannedFile(
          path: path,
          kind: f.kind,
          source: f.source,
          text: f.text,
          touched: f.touched,
          runs: f.runs,
        ),
        _ => f,
      },
  ];
}

VaultReport export(
  List<PlannedFile> files, {
  VaultWriterHooks hooks = const VaultWriterHooks(),
}) => applyVaultPlan(
  root,
  create: true,
  memory: memory,
  plan: (manifest) => VaultWork(files: atFrozen(manifest, files)),
  hooks: hooks,
);

File file(String path) => File(p.join(root, path));
String read(String path) => file(path).readAsStringSync();
void write(String path, String text) {
  file(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);
}

void move(String from, String to) {
  file(to).parent.createSync(recursive: true);
  file(from).renameSync(p.join(root, to));
}

VaultManifest manifest() => switch (readVaultManifest(root)) {
  ManifestLoaded(:final manifest) => manifest,
  final other => throw StateError('no manifest: $other'),
};

class _Crash implements Exception {
  const _Crash();
}

/// Whether the disk refuses writes under [path] once it is read-only: not
/// for a user that ignores permissions (root).
bool readOnlyHolds(String path) {
  final probe = File(p.join(path, '.probe'));
  try {
    probe.writeAsStringSync('x');
    probe.deleteSync();
    return false;
  } on FileSystemException {
    return true;
  }
}

void chmod(String mode, String path) {
  final r = Process.runSync('chmod', ['-R', mode, path]);
  if (r.exitCode != 0) throw StateError('chmod: ${r.stderr}');
}

void main() {
  setUp(() {
    dir = Directory.systemTemp.createTempSync('vault_writer_test_');
  });
  tearDown(() {
    chmod('u+w', root);
    dir.deleteSync(recursive: true);
  });

  group('§8.3, row by row', () {
    test('not on disk, not in the manifest: written, its folders created '
        'and recorded', () {
      final report = export([planned(runPath, 'A\n')]);
      expect(report.written, [runPath]);
      expect(read(runPath), 'A\n');
      final m = manifest();
      expect(m.memory, memory);
      final entry = m.entries[runPath]!;
      expect(entry.kind, 'run');
      expect(entry.source, 'task:$runPath');
      expect(entry.raw, sha256Hex('A\n'.codeUnits));
      expect(entry.gone, isFalse);
      expect(m.dirs, ['esecuzioni', 'esecuzioni/2026-10']);
      expect(m.exportedAt, isNotNull);
    });

    test('touched and runs are recorded', () {
      export([
        planned(
          'codice/rete7/lib/main.dart.md',
          'f\n',
          kind: 'file',
          source: 'file:/w/lib/main.dart',
          touched: true,
        ),
        planned(
          'riepiloghi/2026-10-13.md',
          'r\n',
          kind: 'recap',
          source: 'recap:2026-10-13',
          runs: const ['task:1', 'task:2'],
        ),
      ]);
      final m = manifest();
      expect(m.entries['codice/rete7/lib/main.dart.md']!.touched, isTrue);
      expect(m.entries['riepiloghi/2026-10-13.md']!.runs, ['task:1', 'task:2']);
    });

    test('not on disk, in the manifest: a renamed file with the same bytes '
        'is followed', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      move(runPath, 'esecuzioni/2026-10/Prima prova.md');

      final report = export(files);
      expect(report.followed.single.from, runPath);
      expect(report.followed.single.to, 'esecuzioni/2026-10/Prima prova.md');
      expect(report.written, isEmpty);
      expect(report.same, ['esecuzioni/2026-10/Prima prova.md']);
      expect(file(runPath).existsSync(), isFalse);
      final m = manifest();
      expect(m.entries.keys, ['esecuzioni/2026-10/Prima prova.md']);
      expect(m.entries.values.single.source, 'task:$runPath');
    });

    test('a note moved to another folder is followed too', () {
      final files = [planned(projectPath, 'P\n', kind: 'project')];
      export(files);
      move(projectPath, 'archivio/miei/rete7.md');

      final report = export(files);
      expect(report.followed.single.to, 'archivio/miei/rete7.md');
      expect(report.written, isEmpty);
      expect(manifest().entries.keys, ['archivio/miei/rete7.md']);
    });

    // The note of a file shows the path in its project; the project is
    // only in links, which `own` reduces. The same file in two projects of
    // the same shape (a copy, two projects of one recipe) has one `own`.
    String twin(String project, String rel) =>
        '---\ntipo: file\nprogetto: "[[progetti/$project.md|$project]]"\n'
        'percorso: $rel\n---\n\n$rel · codice · '
        '[[progetti/$project.md|$project]]\n';
    List<PlannedFile> twins(List<String> projects, List<String> rels) => [
      for (final project in projects)
        for (final rel in rels)
          planned(
            'codice/$project/$rel.md',
            twin(project, rel),
            kind: 'code',
            source: 'file:/w/$project/$rel',
          ),
    ];
    void moveFolder(String from, String to) {
      Directory(p.dirname(p.join(root, to))).createSync(recursive: true);
      Directory(p.join(root, from)).renameSync(p.join(root, to));
    }

    test('twins moved with the folder above them: each follows its own '
        'place', () {
      final files = twins(
        ['rete7', 'rete7-copia'],
        ['lib/main.dart', 'test/widget_test.dart'],
      );
      export(files);
      expect(
        fingerprintText('a.md', twin('rete7', 'lib/main.dart')).own,
        fingerprintText('a.md', twin('rete7-copia', 'lib/main.dart')).own,
      );
      moveFolder('codice', 'archivio/codice');

      final report = export(files);
      expect(report.gone, isEmpty);
      expect(
        {for (final f in report.followed) f.from: f.to},
        {for (final f in files) f.path: 'archivio/${f.path}'},
      );
      expect(report.written, isEmpty);
      final m = manifest();
      for (final f in files) {
        expect(m.entries['archivio/${f.path}']!.source, f.source);
      }
      final again = export(files);
      expect(again.followed, isEmpty);
      expect(again.gone, isEmpty);
      expect(again.writes, 0);
    });

    test('twins renamed alike in place follow too; a twin deleted while the '
        'other moved: the moved one follows, the deleted one is gone', () {
      final files = twins(['a', 'b', 'c'], ['lib/main.dart']);
      export(files);
      move('codice/a/lib/main.dart.md', 'codice/a/lib/principale.dart.md');
      move('codice/b/lib/main.dart.md', 'codice/b/lib/principale.dart.md');
      file('codice/c/lib/main.dart.md').deleteSync();

      final report = export(files);
      expect(
        {for (final f in report.followed) f.from: f.to},
        {
          'codice/a/lib/main.dart.md': 'codice/a/lib/principale.dart.md',
          'codice/b/lib/main.dart.md': 'codice/b/lib/principale.dart.md',
        },
      );
      expect(report.gone, ['codice/c/lib/main.dart.md']);
    });

    test('twins their paths cannot tell apart are gone, and neither copy is '
        'taken', () {
      final files = twins(['a', 'b'], ['f']);
      export(files);
      move('codice/a/f.md', 'altrove/uno/f.md');
      move('codice/b/f.md', 'altrove/due/f.md');

      final report = export(files);
      expect(report.followed, isEmpty);
      expect(report.gone, ['codice/a/f.md', 'codice/b/f.md']);
      expect(manifest().entries.keys, ['codice/a/f.md', 'codice/b/f.md']);
    });

    test('two candidates: the entry is gone, and neither copy is taken', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      write('copia uno.md', 'A\n');
      write('altrove/copia due.md', 'A\n');
      file(runPath).deleteSync();

      final report = export(files);
      expect(report.followed, isEmpty);
      expect(report.gone, [runPath]);
      expect(report.written, isEmpty);
      expect(file(runPath).existsSync(), isFalse);
      final m = manifest();
      expect(m.entries[runPath]!.gone, isTrue);
      expect(m.entries.keys, [runPath]);
    });

    test('no candidate: the entry is gone', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      file(runPath).deleteSync();
      final report = export(files);
      expect(report.gone, [runPath]);
      expect(manifest().entries[runPath]!.gone, isTrue);
    });

    test('a candidate in a hidden folder (Obsidian\'s .trash/) is not '
        'followed', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      move(runPath, '.trash/2026-10-11 18.12 rete7.md');
      final report = export(files);
      expect(report.followed, isEmpty);
      expect(report.gone, [runPath]);
    });

    test('not on disk and gone: nothing, export after export', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      file(runPath).deleteSync();
      export(files);

      final report = export([planned(runPath, 'B\n')]);
      expect(report.written, isEmpty);
      expect(report.gone, [runPath]);
      expect(file(runPath).existsSync(), isFalse);
    });

    test('gone, then put back by the user with the app\'s bytes: the app\'s '
        'again', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      file(runPath).deleteSync();
      export(files);
      write(runPath, 'A\n');

      final report = export([planned(runPath, 'B\n')]);
      expect(report.gone, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), 'B\n');
    });

    test('on disk and the app\'s: rewritten when the plan says something '
        'else', () {
      export([planned(runPath, 'A\n')]);
      final report = export([planned(runPath, 'B\n')]);
      expect(report.written, [runPath]);
      expect(read(runPath), 'B\n');
      expect(manifest().entries[runPath]!.raw, sha256Hex('B\n'.codeUnits));
    });

    test('on disk and the app\'s with the same meaning (Obsidian '
        're-serialised the .base): not written, only raw updated', () {
      final written = fixture('Esecuzioni-written.base');
      final obsidian = fixture('Esecuzioni-obsidian.base');
      final files = [
        planned(
          'Esecuzioni.base',
          written,
          kind: 'base',
          source: 'base:Esecuzioni',
        ),
      ];
      export(files);
      write('Esecuzioni.base', obsidian);

      final report = export(files);
      expect(report.written, isEmpty);
      expect(report.same, ['Esecuzioni.base']);
      expect(read('Esecuzioni.base'), obsidian);
      expect(
        manifest().entries['Esecuzioni.base']!.raw,
        fingerprintText('Esecuzioni.base', obsidian).raw,
      );
      expect(export(files).written, isEmpty);
    });

    test('the same for a .canvas Obsidian re-serialised', () {
      final written = fixture('rete7-written.canvas');
      final files = [
        planned(
          'canvas/rete7.canvas',
          written,
          kind: 'canvas',
          source: 'canvas:/w',
        ),
      ];
      export(files);
      write('canvas/rete7.canvas', fixture('rete7-obsidian.canvas'));
      final report = export(files);
      expect(report.written, isEmpty);
      expect(report.same, ['canvas/rete7.canvas']);
    });

    test('a .canvas whose links Obsidian updated is the app\'s, and gets its '
        'full-path links back', () {
      final written = fixture('rete7-written.canvas');
      final files = [
        planned(
          'canvas/rete7.canvas',
          written,
          kind: 'canvas',
          source: 'canvas:/w',
        ),
      ];
      export(files);
      write('canvas/rete7.canvas', fixture('rete7-after-rename.canvas'));
      final report = export(files);
      expect(report.changed, isEmpty);
      expect(report.written, ['canvas/rete7.canvas']);
      expect(read('canvas/rete7.canvas'), written);
    });

    test('on disk and changed by the user: untouched and counted — notes, '
        'views and boards apart', () {
      final canvas = fixture('rete7-written.canvas');
      final base = fixture('Esecuzioni-written.base');
      final files = [
        planned(runPath, fixture('run-written.md')),
        planned('Esecuzioni.base', base, kind: 'base', source: 'base:E'),
        planned(
          'canvas/rete7.canvas',
          canvas,
          kind: 'canvas',
          source: 'canvas:/w',
        ),
      ];
      export(files);
      final userNote = read(runPath).replaceFirst('tono: "esterno"', 'tono: x');
      final userBase = base.replaceFirst('direction: DESC', 'direction: ASC');
      final userCanvas = canvas.replaceFirst('"x": 0', '"x": 40');
      write(runPath, userNote);
      write('Esecuzioni.base', userBase);
      write('canvas/rete7.canvas', userCanvas);

      final report = export(files);
      expect(report.written, isEmpty);
      expect(report.changed, [
        runPath,
        'Esecuzioni.base',
        'canvas/rete7.canvas',
      ]);
      expect(report.changedNotes, [runPath]);
      expect(report.changedViews, ['Esecuzioni.base']);
      expect(report.changedBoards, ['canvas/rete7.canvas']);
      expect(read(runPath), userNote);
      expect(read('Esecuzioni.base'), userBase);
      expect(read('canvas/rete7.canvas'), userCanvas);
      // The manifest still holds what the app wrote: the note stays the
      // user's, export after export.
      expect(export(files).changed, hasLength(3));
    });

    test('a comment in the frontmatter or a .base, or a line break (two '
        'spaces at the end of a line), the user added: theirs — the next '
        'export leaves them, and so does «Togli le note dell\'app»', () {
      const commented = 'esecuzioni/2026-10/2026-10-12 09.30 rete7.md';
      List<PlannedFile> files(String summary) => [
        planned(runPath, '${fixture('run-written.md')}$summary\n'),
        planned(commented, '${fixture('run-written.md')}$summary\n'),
        planned(
          'Esecuzioni.base',
          fixture('Esecuzioni-written.base'),
          kind: 'base',
          source: 'base:E',
        ),
      ];
      export(files('Riassunto.'));
      final userBreak = read(
        runPath,
      ).replaceFirst('## Numeri\n', '## Numeri  \n');
      final userComment = read(commented).replaceFirst(
        'tono: "esterno"\n',
        'tono: "esterno"\n'
            '# NB: il deploy di venerdì dipende da questa, chiedere a Luca\n',
      );
      final userBase = read(
        'Esecuzioni.base',
      ).replaceFirst('formulas:\n', '# la mia vista\nformulas:\n');
      write(runPath, userBreak);
      write(commented, userComment);
      write('Esecuzioni.base', userBase);

      final report = export(files('Riassunto aggiornato.'));
      expect(report.written, isEmpty);
      expect(
        report.changed,
        unorderedEquals([runPath, commented, 'Esecuzioni.base']),
      );
      expect(read(runPath), userBreak);
      expect(read(commented), userComment);
      expect(read('Esecuzioni.base'), userBase);

      final removal = removeVaultNotes(root, memory: memory);
      expect(removal.removed, isEmpty);
      expect(removal.changed, [commented, runPath, 'Esecuzioni.base']..sort());
      expect(read(runPath), userBreak);
      expect(read(commented), userComment);
      expect(read('Esecuzioni.base'), userBase);
    });

    test('on disk and not in the manifest, identical to the plan: adopted, '
        'nothing written', () {
      write(runPath, 'tipo: esecuzione\n');
      final report = export([planned(runPath, 'tipo: esecuzione\n')]);
      expect(report.adopted, [runPath]);
      expect(report.written, isEmpty);
      expect(manifest().entries[runPath], isNotNull);
    });

    test('identical in meaning (Obsidian\'s quotes): adopted too', () {
      write(runPath, fixture('run-after-rename.md'));
      final text = fixture(
        'run-after-rename.md',
      ).replaceFirst('esito: fallita', 'esito: "fallita"');
      final report = export([planned(runPath, text)]);
      expect(report.adopted, [runPath]);
      expect(report.written, isEmpty);
    });

    test('empty, as a link clicked in Obsidian leaves it: adopted and '
        'written', () {
      write(runPath, '');
      write(projectPath, '  \n\t\n');
      final report = export([
        planned(runPath, 'A\n'),
        planned(projectPath, 'P\n', kind: 'project'),
      ]);
      expect(report.adopted, [runPath, projectPath]);
      expect(report.written, [runPath, projectPath]);
      expect(read(runPath), 'A\n');
      expect(read(projectPath), 'P\n');
    });

    test('named by the journal with the same bytes: adopted', () {
      write(runPath, 'A\n');
      final fp = fingerprintText(runPath, 'A\n');
      VaultJournal(root).append(
        VaultJournalEntry(
          path: runPath,
          kind: 'run',
          source: 'task:$runPath',
          raw: fp.raw,
          content: fp.content,
          own: fp.own,
        ),
      );
      final report = export([planned(runPath, 'B\n')]);
      expect(report.adopted, [runPath]);
      expect(report.foreign, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), 'B\n');
    });

    test('anything else: not ours — untouched, counted, not written', () {
      write(runPath, 'Le mie note\n');
      final report = export([planned(runPath, 'A\n')]);
      expect(report.foreign, [runPath]);
      expect(report.written, isEmpty);
      expect(read(runPath), 'Le mie note\n');
      expect(manifest().entries, isEmpty);
      // And it stays so.
      expect(export([planned(runPath, 'A\n')]).foreign, [runPath]);
    });

    test('a folder or a link where a note should be: never written '
        'through', () {
      Directory(p.join(root, runPath)).createSync(recursive: true);
      final outside = Directory.systemTemp.createTempSync('vault_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      Link(p.join(root, 'codice')).createSync(outside.path);
      final report = export([
        planned(runPath, 'A\n'),
        planned('codice/rete7/lib/main.dart.md', 'F\n', kind: 'file'),
      ]);
      expect(report.foreign, [runPath, 'codice/rete7/lib/main.dart.md']);
      expect(report.written, isEmpty);
      expect(outside.listSync(), isEmpty);
    });

    test('a plan that names one path twice, or a path it may not write: '
        'errors, the rest written', () {
      final report = export([
        planned(runPath, 'A\n'),
        planned(runPath, 'B\n', source: 'task:other'),
        planned('../fuori.md', 'X\n'),
        planned('.obsidian/app.json', '{}'),
        planned('/assoluto.md', 'X\n'),
      ]);
      expect(report.written, [runPath]);
      expect(read(runPath), 'A\n');
      expect(report.errors.map((e) => e.path), [
        runPath,
        '../fuori.md',
        '.obsidian/app.json',
        '/assoluto.md',
      ]);
      expect(File(p.join(p.dirname(root), 'fuori.md')).existsSync(), isFalse);
    });

    test('an entry of the manifest the plan no longer has stays as it is '
        '(the archive, D5), and a change to it is counted', () {
      export([planned(runPath, 'A\n'), planned(projectPath, 'P\n')]);
      final report = export([planned(projectPath, 'P\n')]);
      expect(read(runPath), 'A\n');
      expect(report.written, isEmpty);
      expect(manifest().entries.keys, containsAll([runPath, projectPath]));

      write(runPath, 'mia\n');
      expect(export([planned(projectPath, 'P\n')]).changed, [runPath]);
    });

    test('an archive entry Obsidian re-serialised stays the app\'s, with '
        'its raw updated; put back after removal, it is the app\'s again', () {
      final base = fixture('Esecuzioni-written.base');
      final keep = [planned(projectPath, 'P\n')];
      export([...keep, planned('Esecuzioni.base', base, kind: 'base')]);
      write('Esecuzioni.base', fixture('Esecuzioni-obsidian.base'));
      final report = export(keep);
      expect(report.changed, isEmpty);
      expect(
        manifest().entries['Esecuzioni.base']!.raw,
        fingerprintText(
          'Esecuzioni.base',
          fixture('Esecuzioni-obsidian.base'),
        ).raw,
      );

      file('Esecuzioni.base').deleteSync();
      expect(export(keep).gone, ['Esecuzioni.base']);
      write('Esecuzioni.base', fixture('Esecuzioni-obsidian.base'));
      expect(export(keep).gone, isEmpty);
      expect(manifest().entries['Esecuzioni.base']!.gone, isFalse);
    });

    test('a note the user changed and then put back as the plan has it: the '
        'app\'s again', () {
      export([planned(runPath, 'A\n')]);
      write(runPath, 'mia\n');
      expect(export([planned(runPath, 'B\n')]).changed, [runPath]);
      write(runPath, 'B\n');
      final report = export([planned(runPath, 'B\n')]);
      expect(report.adopted, [runPath]);
      expect(export([planned(runPath, 'C\n')]).written, [runPath]);
    });

    test('a path the manifest holds for another source is never taken by '
        'the plan', () {
      export([planned(runPath, 'A\n', source: 'task:1')]);
      final report = export([planned(runPath, 'B\n', source: 'task:2')]);
      expect(report.errors.single.path, runPath);
      expect(report.written, isEmpty);
      expect(read(runPath), 'A\n');
    });
  });

  group('what Obsidian does after a rename stays the app\'s', () {
    test('short links, changed link text and unquoted frontmatter: still '
        'the app\'s, and the full-path links come back', () {
      for (final (written, after) in [
        ('run-written.md', 'run-after-rename.md'),
        ('team-part-written.md', 'team-part-after-rename.md'),
      ]) {
        final files = [planned(runPath, fixture(written))];
        export(files);
        write(runPath, fixture(after));
        final report = export(files);
        expect(report.changed, isEmpty, reason: after);
        expect(report.written, [runPath], reason: after);
        expect(read(runPath), fixture(written), reason: after);
      }
    });

    test('the project note renamed in Obsidian is followed, and the run '
        'links to its new name with the full path', () {
      const project = '---\ntipo: progetto\n---\nUn gioco d\'acqua.\n';
      final run = fixture('run-written.md');
      export([
        planned(projectPath, project, kind: 'project', source: 'project:/w'),
        planned(runPath, run),
      ]);
      // What Obsidian does: the same bytes at a new name, the links to it
      // in the run shortened, the run's frontmatter re-serialised.
      move(projectPath, 'progetti/Water Seven.md');
      write(runPath, fixture('run-after-rename.md'));

      final report = applyVaultPlan(
        root,
        memory: memory,
        plan: (m) {
          final at = frozenPathsOf(m)['project:/w']!;
          final name = p.basenameWithoutExtension(at);
          return VaultWork(
            files: [
              planned(at, project, kind: 'project', source: 'project:/w'),
              planned(
                runPath,
                run.replaceAll('[[progetti/rete7.md|rete7]]', '[[$at|$name]]'),
              ),
            ],
          );
        },
      );
      expect(report.followed.single.to, 'progetti/Water Seven.md');
      expect(report.changed, isEmpty);
      expect(report.written, [runPath]);
      expect(
        read(runPath),
        contains('progetto: "[[progetti/Water Seven.md|Water Seven]]"'),
      );
      expect(read('progetti/Water Seven.md'), project);
    });

    test('a value of the frontmatter changed in Obsidian makes the note the '
        'user\'s', () {
      final files = [planned(runPath, fixture('run-written.md'))];
      export(files);
      final mine = fixture(
        'run-after-rename.md',
      ).replaceFirst('esito: fallita', 'esito: passata');
      write(runPath, mine);
      final report = export(files);
      expect(report.changed, [runPath]);
      expect(report.written, isEmpty);
      expect(read(runPath), mine);
    });
  });

  group('an export cut short, a manifest lost', () {
    List<PlannedFile> plan(String version) => [
      for (var i = 0; i < 4; i++)
        planned('esecuzioni/2026-10/n$i.md', '$version $i\n'),
    ];

    VaultWriterHooks crashAfter(int renames) => VaultWriterHooks(
      afterRename: (path, n) {
        if (n == renames) throw const _Crash();
      },
    );

    test('a throw after 2 renames in a new vault: the next export adopts '
        'them from the journal, though the plan changed', () {
      expect(
        () => export(plan('A'), hooks: crashAfter(2)),
        throwsA(isA<_Crash>()),
      );
      // The manifest was saved before the first note: none of them in it.
      expect(manifest().entries, isEmpty);
      expect(VaultJournal(root).read(), hasLength(2));

      final report = export(plan('B'));
      expect(report.adopted, [
        'esecuzioni/2026-10/n0.md',
        'esecuzioni/2026-10/n1.md',
      ]);
      expect(report.foreign, isEmpty);
      expect(report.written, hasLength(4));
      for (var i = 0; i < 4; i++) {
        expect(read('esecuzioni/2026-10/n$i.md'), 'B $i\n');
      }
      expect(VaultJournal(root).read(), isEmpty);
    });

    test('the same in a vault with a manifest: the rewritten notes are not '
        'taken for the user\'s', () {
      export(plan('A'));
      expect(
        () => export(plan('B'), hooks: crashAfter(2)),
        throwsA(isA<_Crash>()),
      );
      final report = export(plan('C'));
      expect(report.changed, isEmpty);
      expect(report.written, hasLength(4));
      expect(read('esecuzioni/2026-10/n1.md'), 'C 1\n');
    });

    test('a journal whose last line was torn inside «à» (a disk that filled '
        'up): the whole lines are still the app\'s, not the user\'s', () {
      const city = 'progetti/Città.md';
      final files = [
        planned(city, 'A\n', kind: 'project', source: 'project:/u/Città'),
      ];
      export(files);
      // An export cut short: the new bytes renamed into place, journalled,
      // then the next line stopped inside a letter.
      write(city, 'B\n');
      final b = fingerprintText(city, 'B\n');
      final journal = VaultJournal(root)
        ..append(
          VaultJournalEntry(
            path: city,
            kind: 'project',
            source: 'project:/u/Città',
            raw: b.raw,
            content: b.content,
            own: b.own,
          ),
        );
      File(journal.path).writeAsBytesSync([
        ...'{"path":"progetti/Citt'.codeUnits,
        0xC3,
      ], mode: FileMode.append);

      final report = export([
        planned(city, 'C\n', kind: 'project', source: 'project:/u/Città'),
      ]);
      expect(report.errors, isEmpty);
      expect(report.changed, isEmpty);
      expect(report.adopted, [city]);
      expect(read(city), 'C\n');
    });

    test('a journal holding only a torn line (an export cut short inside its '
        'first one): the next export\'s lines are not glued to it, and the '
        'notes it rewrote before a crash stay the app\'s', () {
      export(plan('A'));
      File(
        VaultJournal(root).path,
      ).writeAsStringSync('{"path":"esecuzioni/2026-10/n0.md","ki');
      expect(
        () => export(plan('B'), hooks: crashAfter(2)),
        throwsA(isA<_Crash>()),
      );
      expect(VaultJournal(root).read().map((l) => l.path), [
        'esecuzioni/2026-10/n0.md',
        'esecuzioni/2026-10/n1.md',
      ]);

      final report = export(plan('C'));
      expect(report.changed, isEmpty);
      expect(report.adopted, [
        'esecuzioni/2026-10/n0.md',
        'esecuzioni/2026-10/n1.md',
      ]);
      expect(read('esecuzioni/2026-10/n0.md'), 'C 0\n');
    });

    test('the vault\'s folder moved away during an export: the export '
        'stops, nothing is made again where it was, and the moved vault goes '
        'on from its journal', () {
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
        memory: memory,
        plan: (manifest) => VaultWork(
          files: atFrozen(manifest, [
            for (var i = 0; i < 4; i++)
              planned('esecuzioni/run-$i.md', '$version $i\n'),
          ]),
        ),
        hooks: hooks,
      );
      exportTo(vault, 'a');

      final cut = exportTo(
        vault,
        'b',
        hooks: VaultWriterHooks(
          afterRename: (_, n) {
            if (n == 1) Directory(vault).renameSync(moved);
          },
        ),
      );
      expect(cut.status, VaultExportStatus.missingRoot);
      expect(cut.written, ['esecuzioni/run-0.md']);
      expect(FileSystemEntity.typeSync(vault), FileSystemEntityType.notFound);

      final next = exportTo(moved, 'b');
      expect(next.status, VaultExportStatus.exported);
      expect(next.adopted, ['esecuzioni/run-0.md']);
      expect(next.changed, isEmpty);
      expect(next.gone, isEmpty);
      expect(next.written, [
        for (var i = 1; i < 4; i++) 'esecuzioni/run-$i.md',
      ]);
    });

    test('the manifest is saved every 100 writes: a throw after 120 leaves '
        '100 in it and 20 in the journal', () {
      final many = [
        for (var i = 0; i < 150; i++) planned('codice/f$i.md', '$i\n'),
      ];
      expect(
        () => export(many, hooks: crashAfter(120)),
        throwsA(isA<_Crash>()),
      );
      expect(manifest().entries, hasLength(100));
      expect(VaultJournal(root).read(), hasLength(20));

      final report = export(many);
      expect(report.adopted, hasLength(20));
      expect(report.same, hasLength(120));
      expect(report.written, hasLength(30));
      expect(manifest().entries, hasLength(150));
    });

    test('a deleted manifest is rebuilt by adoption; a note the user '
        'changed is no longer the app\'s', () {
      final files = [
        planned(runPath, 'A\n'),
        planned(projectPath, 'P\n', kind: 'project'),
        planned(
          'Esecuzioni.base',
          fixture('Esecuzioni-written.base'),
          kind: 'base',
        ),
      ];
      export(files);
      write(projectPath, 'mia\n');
      File(vaultManifestPath(root)).deleteSync();

      final report = export(files);
      expect(report.manifestState, VaultManifestState.missing);
      expect(report.adopted, [runPath, 'Esecuzioni.base']);
      expect(report.foreign, [projectPath]);
      expect(report.written, isEmpty);
      expect(
        manifest().entries.keys,
        unorderedEquals([runPath, 'Esecuzioni.base']),
      );
    });

    test('only «Crea il vault» makes a vault: without it a folder holding '
        'none of the app\'s records gets nothing, not even .brainiac-vault/; '
        'one whose manifest was lost, its journal left, is written', () {
      final files = [planned(runPath, 'A\n')];
      VaultReport exportInto() => applyVaultPlan(
        root,
        memory: memory,
        plan: (manifest) => VaultWork(files: atFrozen(manifest, files)),
      );

      final refused = exportInto();
      expect(refused.status, VaultExportStatus.notVault);
      expect(refused.written, isEmpty);
      expect(dir.listSync(), isEmpty);

      export(files);
      File(vaultManifestPath(root)).deleteSync();
      expect(holdsVaultRecords(root), isTrue, reason: 'the journal');
      final rebuilt = exportInto();
      expect(rebuilt.status, VaultExportStatus.exported);
      expect(rebuilt.manifestState, VaultManifestState.missing);
      expect(rebuilt.adopted, [runPath]);
      expect(manifest().entries.keys, [runPath]);
    });

    test('a corrupt manifest is rebuilt the same way, and the report says '
        'so', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      File(vaultManifestPath(root)).writeAsStringSync('{"schema": 1, "entr');

      final report = export(files);
      expect(report.manifestState, VaultManifestState.unreadable);
      expect(report.manifestProblem, isNotEmpty);
      expect(report.adopted, [runPath]);
      expect(manifest().entries.keys, [runPath]);
    });

    test('tmp/ is emptied of what an export left there', () {
      write('.brainiac-vault/tmp/note-1-0.part', 'mezza');
      write('.brainiac-vault/tmp/vecchia/x', 'x');
      export([planned(runPath, 'A\n')]);
      expect(Directory(vaultTmpDir(root)).listSync(), isEmpty);
    });

    test('the folders the app created are removed when empty; the others '
        'never', () {
      Directory(p.join(root, 'esecuzioni')).createSync();
      Directory(p.join(root, 'mia/vuota')).createSync(recursive: true);
      final files = [
        planned(runPath, 'A\n'),
        planned('codice/rete7/lib/a.dart.md', 'F\n', kind: 'file'),
      ];
      export(files);
      expect(manifest().dirs, [
        'codice',
        'codice/rete7',
        'codice/rete7/lib',
        'esecuzioni/2026-10',
      ]);

      move('codice/rete7/lib/a.dart.md', 'a.dart.md');
      file(runPath).deleteSync();
      final report = export(files);
      // Deepest first, so a parent is empty once its children are gone.
      expect(report.removedDirs, [
        'codice/rete7/lib',
        'codice/rete7',
        'esecuzioni/2026-10',
        'codice',
      ]);
      expect(Directory(p.join(root, 'codice')).existsSync(), isFalse);
      expect(Directory(p.join(root, 'esecuzioni')).existsSync(), isTrue);
      expect(Directory(p.join(root, 'mia/vuota')).existsSync(), isTrue);
      expect(manifest().dirs, isEmpty);
    });

    test('a folder of the app the user filled stays', () {
      final files = [planned(runPath, 'A\n')];
      export(files);
      write('esecuzioni/2026-10/mia.md', 'mia\n');
      file(runPath).deleteSync();
      export(files);
      expect(
        Directory(p.join(root, 'esecuzioni/2026-10')).existsSync(),
        isTrue,
      );
      expect(manifest().dirs, ['esecuzioni', 'esecuzioni/2026-10']);
    });

    test('a read-only vault: reported, never thrown; the manifest and the '
        'journal stay as they were', () {
      export([planned(runPath, 'A\n')]);
      final before = File(vaultManifestPath(root)).readAsStringSync();
      chmod('a-w', root);
      if (!readOnlyHolds(root)) {
        markTestSkipped('the disk ignores permissions here');
        return;
      }
      final report = export([
        planned(runPath, 'B\n'),
        planned(projectPath, 'P\n', kind: 'project'),
      ]);
      expect(report.errors, isNotEmpty);
      expect(report.written, isEmpty);
      expect(File(vaultManifestPath(root)).readAsStringSync(), before);
      expect(VaultJournal(root).read(), isEmpty);
      chmod('u+w', root);
      expect(export([planned(runPath, 'B\n')]).written, [runPath]);
    });

    test('a read-only folder of notes: the rename fails, the manifest keeps '
        'what is on disk, and the next export goes on', () {
      export([planned(runPath, 'A\n')]);
      chmod('a-w', p.join(root, 'esecuzioni'));
      if (!readOnlyHolds(p.join(root, 'esecuzioni/2026-10'))) {
        markTestSkipped('the disk ignores permissions here');
        return;
      }
      final report = export([planned(runPath, 'B\n')]);
      expect(report.errors.map((e) => e.path), [runPath]);
      expect(read(runPath), 'A\n');
      expect(manifest().entries[runPath]!.raw, sha256Hex('A\n'.codeUnits));
      expect(VaultJournal(root).read(), isEmpty);

      chmod('u+w', root);
      final next = export([planned(runPath, 'B\n')]);
      expect(next.changed, isEmpty);
      expect(next.written, [runPath]);
    });

    test('a save the user makes before the re-check wins', () {
      export([planned(runPath, 'A\n')]);
      final report = export(
        [planned(runPath, 'B\n')],
        hooks: VaultWriterHooks(
          beforeRecheck: (path) {
            if (path == runPath) write(runPath, 'la mia versione\n');
          },
        ),
      );
      expect(report.written, isEmpty);
      expect(report.changed, [runPath]);
      expect(read(runPath), 'la mia versione\n');
      expect(manifest().entries[runPath]!.raw, sha256Hex('A\n'.codeUnits));
      expect(Directory(vaultTmpDir(root)).listSync(), isEmpty);
      expect(export([planned(runPath, 'B\n')]).changed, [runPath]);
    });

    test('a note the user creates before the re-check is not overwritten', () {
      final report = export(
        [planned(runPath, 'A\n')],
        hooks: VaultWriterHooks(beforeRecheck: (path) => write(path, 'mia\n')),
      );
      expect(report.written, isEmpty);
      expect(report.foreign, [runPath]);
      expect(read(runPath), 'mia\n');
    });
  });

  group('a manifest the shipped F6 wrote (fingerprints 1, own reducing only '
      '[[…]]): a Markdown link to the vault does not make a note the '
      'user\'s', () {
    // What the shipped F6 wrote for a run whose project note the user had
    // renamed with a #: the fallback Markdown link, in the frontmatter and
    // in the body, and a wikilink besides.
    const shipped =
        '---\ntipo: esecuzione\n'
        'progetto: "[rete7 #1](progetti/rete7%20%231.md)"\n---\n\n'
        '**passata** · [rete7 \\#1](progetti/rete7%20%231.md) · '
        '[[esecuzioni/2026-10/altra.md|altra]]\n';
    // What this build plans for it: the name as text in the frontmatter.
    const now =
        '---\ntipo: esecuzione\nprogetto: "rete7 #1"\n---\n\n'
        '**passata** · [rete7 \\#1](progetti/rete7%20%231.md) · '
        '[[esecuzioni/2026-10/altra.md|altra]]\n';
    const board = 'canvas/rete7.canvas';
    String canvas(int x) =>
        '{"nodes":[{"id":"a","type":"text",'
        '"text":"[rete7 1](progetti/rete7%20%231.md)",'
        '"x":$x,"y":0,"width":10,"height":10}],"edges":[]}';

    /// The `own` the shipped F6 recorded: the `content` of the text with
    /// every wikilink written `[[]]` — Markdown links left as they are.
    String ownShipped(String path, String text) => fingerprintText(
      path,
      text.replaceAll(RegExp(r'\[\[[^\n]*?\]\]'), '[[]]'),
    ).content;

    Map<String, Object?> shippedEntry(String path, String kind, String text) =>
        {
          'kind': kind,
          'source': 'task:$path',
          'raw': sha256Hex(utf8.encode(text)),
          'content': fingerprintText(path, text).content,
          'own': ownShipped(path, text),
          'gone': false,
        };

    /// The vault as the shipped F6 left it: [files] (path → kind, text) on
    /// disk, and its manifest — no `fingerprints`, the `own` it computed.
    void shippedVault(Map<String, (String, String)> files) {
      for (final MapEntry(key: path, value: (_, text)) in files.entries) {
        write(path, text);
      }
      File(vaultManifestPath(root))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'schema': 1,
            'app': 'BrainiacPlus',
            'memory': memory,
            'preseeded': false,
            'createdAt': '2026-10-19T09:30:00.000Z',
            'dirs': <String>[],
            'scans': <String, Object?>{},
            'entries': {
              for (final MapEntry(key: path, value: (kind, text))
                  in files.entries)
                path: shippedEntry(path, kind, text),
            },
          }),
        );
    }

    Map<String, Object?> manifestJson() =>
        jsonDecode(File(vaultManifestPath(root)).readAsStringSync())
            as Map<String, Object?>;

    test('a note and a board as the app wrote them: the app\'s, rewritten '
        'as the plan has them, not «cambiate da te»', () {
      shippedVault({runPath: ('run', shipped), board: ('canvas', canvas(0))});
      final files = [
        planned(runPath, now),
        planned(board, canvas(10), kind: 'canvas'),
      ];
      final report = export(files);
      expect(report.changed, isEmpty);
      expect(report.foreign, isEmpty);
      expect(report.written, [runPath, board]);
      expect(read(runPath), now);
      expect(read(board), canvas(10));
      expect(manifestJson()['fingerprints'], vaultFingerprintVersion);
      expect(
        manifest().entries[runPath]!.own,
        fingerprintText(runPath, now).own,
      );
      expect(export(files).writes, 0);
    });

    test('the same note Obsidian rewrote before the upgrade (a wikilink '
        'shortened after a rename): still the app\'s by the own it '
        'recorded', () {
      shippedVault({runPath: ('run', shipped)});
      write(
        runPath,
        shipped.replaceAll(
          '[[esecuzioni/2026-10/altra.md|altra]]',
          '[[altra]]',
        ),
      );
      final report = export([planned(runPath, now)]);
      expect(report.changed, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), now);
    });

    test('an archive note (the plan no longer has it), untouched: the '
        'app\'s, and a link Obsidian updates after that leaves it so', () {
      shippedVault({runPath: ('run', shipped)});
      expect(export(const []).changed, isEmpty);
      final entry = manifest().entries[runPath]!;
      expect(entry.fingerprints, fingerprintText(runPath, shipped));
      expect(entry.ownVersion, isNull);
      write(runPath, shipped.replaceAll('%231.md)', '%232.md)'));
      expect(export(const []).changed, isEmpty);
    });

    test('«Togli le note dell\'app» removes it: it is the app\'s', () {
      shippedVault({runPath: ('run', shipped)});
      final report = removeVaultNotes(root, memory: memory);
      expect(report.changed, isEmpty);
      expect(report.removed, [runPath]);
      expect(file(runPath).existsSync(), isFalse);
    });

    test('renamed by the user before the upgrade: followed', () {
      shippedVault({runPath: ('run', shipped)});
      const renamed = 'esecuzioni/2026-10/rinominata.md';
      move(runPath, renamed);
      final report = export([planned(runPath, now)]);
      expect(report.followed.single.to, renamed);
      expect(report.changed, isEmpty);
      expect(report.written, [renamed]);
      expect(read(renamed), now);
    });

    test('in Obsidian\'s trash it is gone; put back an export later, it is '
        'the app\'s again', () {
      shippedVault({runPath: ('run', shipped)});
      const trashed = '.trash/2026-10-11 18.12 rete7.md';
      move(runPath, trashed);
      expect(export([planned(runPath, now)]).gone, [runPath]);
      // Not there to check: the manifest keeps the version its own is of.
      expect(manifestJson()['fingerprints'], vaultFingerprintVersion);
      expect(manifest().entries[runPath]!.ownVersion, 1);
      move(trashed, runPath);
      final report = export([planned(runPath, now)]);
      expect(report.foreign, isEmpty);
      expect(report.changed, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), now);
    });

    test('a write of the shipped F6 cut short (its journal): the app\'s', () {
      shippedVault({runPath: ('run', shipped)});
      final redone = shipped.replaceFirst('**passata**', '**fallita**');
      write(runPath, redone);
      VaultJournal(root).append(
        VaultJournalEntry(
          path: runPath,
          kind: 'run',
          source: 'task:$runPath',
          raw: sha256Hex(utf8.encode(redone)),
          content: fingerprintText(runPath, redone).content,
          own: ownShipped(runPath, redone),
        ),
      );
      final report = export([planned(runPath, now)]);
      expect(report.changed, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), now);
    });

    test('its manifest lost, a write of the shipped F6 in the journal: '
        'rebuilt, the app\'s', () {
      write(runPath, shipped);
      VaultJournal(root).append(
        VaultJournalEntry(
          path: runPath,
          kind: 'run',
          source: 'task:$runPath',
          raw: sha256Hex(utf8.encode(shipped)),
          content: fingerprintText(runPath, shipped).content,
          own: ownShipped(runPath, shipped),
        ),
      );
      final report = applyVaultPlan(
        root,
        memory: memory,
        plan: (m) => VaultWork(files: [planned(runPath, now)]),
      );
      expect(report.manifestState, VaultManifestState.missing);
      expect(report.adopted, [runPath]);
      expect(report.changed, isEmpty);
      expect(report.written, [runPath]);
      expect(read(runPath), now);
    });

    test('changed by the user before the upgrade: still theirs', () {
      shippedVault({runPath: ('run', shipped)});
      final mine = shipped.replaceFirst('**passata**', '**passata, bene**');
      write(runPath, mine);
      for (var i = 0; i < 2; i++) {
        final report = export([planned(runPath, now)]);
        expect(report.changed, [runPath]);
        expect(report.written, isEmpty);
        expect(read(runPath), mine);
        expect(manifest().entries[runPath]!.ownVersion, 1);
      }
      // Undone by the user: the app's again.
      write(runPath, shipped);
      expect(export([planned(runPath, now)]).written, [runPath]);
      expect(manifest().entries[runPath]!.ownVersion, isNull);
    });

    test('twins, one of them checked already, both moved onto one file '
        'that is each\'s by one version: it is neither\'s', () {
      const a = 'codice/rete7/lib/main.dart.md';
      const b = 'codice/rete7-copia/lib/main.dart.md';
      const text =
          '---\ntipo: file\n---\n\n'
          '[rete7 \\#1](progetti/rete7%20%231.md)\n';
      write(a, text);
      File(vaultManifestPath(root))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'schema': 1,
            'fingerprints': vaultFingerprintVersion,
            'memory': memory,
            'createdAt': '2026-10-19T09:30:00.000Z',
            'entries': {
              a: {...shippedEntry(a, 'file', text), 'ownVersion': 1},
              b: {
                ...shippedEntry(b, 'file', text),
                'own': fingerprintText(b, text).own,
              },
            },
          }),
        );
      move(a, 'archivio/main.dart.md');
      final report = export(const []);
      expect(report.followed, isEmpty);
      expect(report.gone, unorderedEquals([a, b]));
      expect(manifest().entries.keys, unorderedEquals([a, b]));
    });
  });

  test('acceptance: the same plan twice — the second export makes 0 '
      'writes', () {
    final files = [
      planned(runPath, fixture('run-written.md')),
      planned(
        'esecuzioni/2026-10/2026-10-14 10.03 rete7.md',
        fixture('team-part-written.md'),
        source: 'bgtask:1/sub-1',
      ),
      planned(projectPath, 'P\n', kind: 'project', source: 'project:/w'),
      planned(
        'Esecuzioni.base',
        fixture('Esecuzioni-written.base'),
        kind: 'base',
        source: 'base:Esecuzioni',
      ),
      planned(
        'canvas/rete7.canvas',
        fixture('rete7-written.canvas'),
        kind: 'canvas',
        source: 'canvas:/w',
      ),
      planned('BrainiacPlus.md', 'Indice\n', kind: 'home', source: 'home'),
    ];
    final first = export(files);
    expect(first.written, hasLength(6));
    final bytes = {
      for (final f in files) f.path: file(f.path).readAsBytesSync(),
    };
    final second = export(files);
    expect(second.written, isEmpty);
    expect(second.same, hasLength(6));
    expect(second.errors, isEmpty);
    for (final f in files) {
      expect(file(f.path).readAsBytesSync(), bytes[f.path]);
    }
  });
}
