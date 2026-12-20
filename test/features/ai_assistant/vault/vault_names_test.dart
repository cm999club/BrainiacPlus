import 'dart:convert';
import 'dart:isolate';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §3.2–§3.4 and §16 commit 1: readable note names, decided at the
// first write and frozen; path components Obsidian, ext4, FAT and Windows
// all accept; links with the whole path and `.md`.

/// Europe/Rome in October 2026, before the 25th: two hours ahead of UTC.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

/// [projectNoteNames] in an isolate of its own, given 5 s: null when it has
/// not answered by then — a name that loops is killed, not waited for.
Future<Map<String, String>?> namesWithin5s(
  List<String> paths, {
  Set<String> reserved = reservedProjectNames,
}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_names, (port.sendPort, paths, reserved));
  try {
    final answer = await port.first.timeout(
      const Duration(seconds: 5),
      onTimeout: () => null,
    );
    return (answer as Map?)?.cast<String, String>();
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _names((SendPort, List<String>, Set<String>) args) {
  final (port, paths, reserved) = args;
  port.send(projectNoteNames(paths, reserved: reserved));
}

void main() {
  group('vaultSafeComponent', () {
    test('every forbidden character becomes a dash', () {
      for (final c in r'\/:*?"<>|#^[]'.split('')) {
        expect(vaultSafeComponent('a${c}b'), 'a-b', reason: c);
      }
    });

    test('NUL, C0, DEL and C1 controls become a dash', () {
      for (final code in [
        0x00,
        0x01,
        0x09,
        0x0A,
        0x1F,
        0x7F,
        0x80,
        0x85,
        0x9F,
      ]) {
        expect(
          vaultSafeComponent('a${String.fromCharCode(code)}b'),
          'a-b',
          reason: code.toRadixString(16),
        );
      }
    });

    test('the line and paragraph separators become a dash, like a line '
        'break', () {
      expect(vaultSafeComponent('a b'), 'a-b');
      expect(vaultSafeComponent('a b'), 'a-b');
    });

    test('is NFC, so a decomposed name is the same name', () {
      expect(vaultSafeComponent('café'), 'café');
    });

    test('collapses repeated spaces and trims spaces and dots', () {
      expect(vaultSafeComponent('  a   b  '), 'a b');
      expect(vaultSafeComponent('nota. . '), 'nota');
      expect(vaultSafeComponent('a  .  b'), 'a . b');
    });

    test('a leading dot gets an underscore, so nothing is hidden', () {
      expect(vaultSafeComponent('.env'), '_.env');
      expect(vaultSafeComponent(' .obsidian'), '_.obsidian');
      expect(vaultSafeComponent('..config'), '_..config');
    });

    test('dot and dot-dot never climb out of a folder', () {
      expect(vaultSafeComponent('.'), 'senza-nome');
      expect(vaultSafeComponent('..'), 'senza-nome');
    });

    test(
      'Windows reserved names get an underscore, with or without extension',
      () {
        expect(vaultSafeComponent('CON.md'), 'CON_.md');
        expect(vaultSafeComponent('con'), 'con_');
        expect(vaultSafeComponent('Nul.tar.gz'), 'Nul_.tar.gz');
        expect(vaultSafeComponent('COM1'), 'COM1_');
        expect(vaultSafeComponent('lpt9.txt'), 'lpt9_.txt');
        // Not reserved: longer names and other numbers.
        expect(vaultSafeComponent('CONSOLE.md'), 'CONSOLE.md');
        expect(vaultSafeComponent('COM10'), 'COM10');
        expect(vaultSafeComponent('icon.png'), 'icon.png');
      },
    );

    test('at most 120 UTF-8 bytes, never half a character', () {
      final emoji = '\u{1F600}' * 75; // 300 bytes
      final out = vaultSafeComponent(emoji);
      final bytes = utf8.encode(out);
      expect(bytes.length, lessThanOrEqualTo(120));
      expect(bytes.length, 120);
      expect(utf8.decode(bytes), out); // decodes cleanly
      expect(out.runes.every((r) => r == 0x1F600), isTrue);

      final accents = 'è' * 100; // 200 bytes, 2 each
      expect(utf8.encode(vaultSafeComponent(accents)).length, 120);
      // A cut that lands on a space or a dot does not leave it at the end.
      final spaced = '${'a' * 119} b';
      expect(vaultSafeComponent(spaced), 'a' * 119);
    });

    test('empty, or nothing left, becomes senza-nome', () {
      expect(vaultSafeComponent(''), 'senza-nome');
      expect(vaultSafeComponent('   '), 'senza-nome');
      expect(vaultSafeComponent('. .'), 'senza-nome');
    });

    test('an unpaired surrogate becomes a dash', () {
      expect(vaultSafeComponent('a\uD800b'), 'a-b');
    });
  });

  group('run notes', () {
    test('a UTC start gives the local minute, in a folder per month', () {
      final path = runNotePath(
        id: 'task:1791735173214',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12, 53),
        project: 'rete7',
        wallClock: rome,
      );
      expect(path, 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md');
    });

    test('the default clock is the machine local time', () {
      final start = DateTime.utc(2026, 10, 11, 16, 12, 53);
      final local = start.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final path = runNotePath(id: 't', startedAt: start, project: 'rete7');
      expect(
        path,
        'esecuzioni/${local.year}-${two(local.month)}/'
        '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}.${two(local.minute)} rete7.md',
      );
    });

    test('a start past midnight UTC can be the next local day and month', () {
      final path = runNotePath(
        id: 't',
        startedAt: DateTime.utc(2026, 10, 31, 23, 30),
        project: 'rete7',
        wallClock: rome,
      );
      expect(path, 'esecuzioni/2026-11/2026-11-01 01.30 rete7.md');
    });

    test('the project part is sanitised', () {
      final path = runNotePath(
        id: 't',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12),
        project: 'app: [beta]',
        wallClock: rome,
      );
      expect(path, 'esecuzioni/2026-10/2026-10-11 18.12 app- -beta-.md');
    });

    test(
      'a legacy run without a start goes to senza-data with a short hash',
      () {
        final path = runNotePath(
          id: 'task:1791735173214',
          startedAt: null,
          project: 'rete7',
        );
        expect(
          path,
          'esecuzioni/senza-data/rete7 ${hex6('task:1791735173214')}.md',
        );
        expect(hex6('task:1791735173214'), matches(RegExp(r'^[0-9a-f]{6}$')));
      },
    );

    test('hex6 is the start of the SHA-256 of the id', () {
      // sha256("") = e3b0c442…
      expect(hex6(''), 'e3b0c4');
      // sha256("abc") = ba7816bf…
      expect(hex6('abc'), 'ba7816');
    });

    test('two runs in the same minute: the earlier keeps the name', () {
      final later = RunNaming(
        id: 'task:2',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12, 50),
        project: 'rete7',
      );
      final earlier = RunNaming(
        id: 'task:9',
        startedAt: DateTime.utc(2026, 10, 11, 16, 12, 10),
        project: 'rete7',
      );
      final names = runNotePaths([later, earlier], wallClock: rome);
      expect(names['task:9'], 'esecuzioni/2026-10/2026-10-11 18.12 rete7.md');
      expect(
        names['task:2'],
        'esecuzioni/2026-10/2026-10-11 18.12 rete7 (2).md',
      );
    });

    test('same start: the id decides, and a third gets (3)', () {
      final t = DateTime.utc(2026, 10, 11, 16, 12, 10);
      final names = runNotePaths([
        RunNaming(id: 'c', startedAt: t, project: 'w'),
        RunNaming(id: 'a', startedAt: t, project: 'w'),
        RunNaming(id: 'b', startedAt: t, project: 'w'),
      ], wallClock: rome);
      expect(names['a'], 'esecuzioni/2026-10/2026-10-11 18.12 w.md');
      expect(names['b'], 'esecuzioni/2026-10/2026-10-11 18.12 w (2).md');
      expect(names['c'], 'esecuzioni/2026-10/2026-10-11 18.12 w (3).md');
    });

    test(
      'a frozen name never moves, even when the clock would say otherwise',
      () {
        final t = DateTime.utc(2026, 10, 11, 16, 12, 10);
        final frozen = {'old': 'esecuzioni/2026-10/2026-10-11 18.12 w.md'};
        // A new run sorting earlier than the frozen one must not take its name.
        final names = runNotePaths(
          [
            RunNaming(id: 'new', startedAt: t, project: 'w'),
            RunNaming(
              id: 'old',
              startedAt: t.add(const Duration(seconds: 5)),
              project: 'w',
            ),
          ],
          frozen: frozen,
          wallClock: rome,
        );
        expect(names['old'], 'esecuzioni/2026-10/2026-10-11 18.12 w.md');
        expect(names['new'], 'esecuzioni/2026-10/2026-10-11 18.12 w (2).md');

        // Another time zone later: the frozen note stays where it is.
        final moved = runNotePaths(
          [RunNaming(id: 'old', startedAt: t, project: 'w')],
          frozen: frozen,
          wallClock: fixedOffsetWallClock(const Duration(hours: 9)),
        );
        expect(moved['old'], 'esecuzioni/2026-10/2026-10-11 18.12 w.md');
      },
    );

    test('a team subtask is distinct from its container', () {
      const parent = 'bgtask:1791735173214123';
      const child = 'bgtask:1791735173214123/sub-0';
      expect(runIdText(child), 'bgtask-1791735173214123-sub-0');
      expect(runIdText(parent), 'bgtask-1791735173214123');
      expect(runIdText(child), isNot(runIdText(parent)));
      expect(runIdText('task:1791735173214'), 'task-1791735173214');
      // Legacy names differ too: the hash is of the whole id.
      expect(hex6(child), isNot(hex6(parent)));
      // Same minute and project: the subtask gets (2), the container keeps it.
      final t = DateTime.utc(2026, 10, 11, 16, 12, 10);
      final names = runNotePaths([
        RunNaming(id: child, startedAt: t, project: 'w'),
        RunNaming(id: parent, startedAt: t, project: 'w'),
      ], wallClock: rome);
      expect(names[parent], 'esecuzioni/2026-10/2026-10-11 18.12 w.md');
      expect(names[child], 'esecuzioni/2026-10/2026-10-11 18.12 w (2).md');
    });

    test('legacy runs sort after dated ones, by id', () {
      expect(compareRunsForNaming(null, 'a', DateTime.utc(2026), 'b'), 1);
      expect(compareRunsForNaming(DateTime.utc(2026), 'b', null, 'a'), -1);
      expect(compareRunsForNaming(null, 'a', null, 'b'), lessThan(0));
    });
  });

  group('file, project, recap and canvas paths', () {
    test('a project file keeps its folders and gains .md', () {
      expect(
        fileNotePath('rete7', 'lib/main.dart'),
        'codice/rete7/lib/main.dart.md',
      );
      expect(
        fileNotePath('rete7', './lib//game/x.dart'),
        'codice/rete7/lib/game/x.dart.md',
      );
    });

    test('a Next.js dynamic route is a safe name', () {
      expect(
        fileNotePath('sito', 'app/[slug]/page.tsx'),
        'codice/sito/app/-slug-/page.tsx.md',
      );
    });

    test('dot-dot in a relative path cannot leave the folder', () {
      expect(
        fileNotePath('w', '../../etc/passwd'),
        'codice/w/senza-nome/senza-nome/etc/passwd.md',
      );
      expect(fileNotePath('w', '.env'), 'codice/w/_.env.md');
      expect(fileNotePath('w', ''), 'codice/w/senza-nome.md');
    });

    test('files outside the projects go under _fuori, relative to home', () {
      expect(
        outsideFileNotePath('/home/u/notes/todo.txt', home: '/home/u'),
        'codice/_fuori/notes/todo.txt.md',
      );
      expect(
        outsideFileNotePath('/home/u/.bashrc', home: '/home/u/'),
        'codice/_fuori/_.bashrc.md',
      );
      expect(
        outsideFileNotePath('/etc/hosts', home: '/home/u'),
        'codice/_fuori/radice/etc/hosts.md',
      );
      // /home/user is not under /home/u.
      expect(
        outsideFileNotePath('/home/user/x', home: '/home/u'),
        'codice/_fuori/radice/home/user/x.md',
      );
    });

    test('a legacy file without a known folder goes under _senza-cartella', () {
      expect(
        unrootedFileNotePath('lib/main.dart'),
        'codice/_senza-cartella/lib/main.dart.md',
      );
    });

    test('projects, recaps and boards', () {
      expect(projectNotePath('rete7'), 'progetti/rete7.md');
      expect(
        projectNotePath(sandboxNoteName),
        'progetti/Sandbox degli agenti.md',
      );
      expect(recapNotePath(DateTime(2026, 10, 3)), 'riepiloghi/2026-10-03.md');
      expect(canvasPath('rete7'), 'canvas/rete7.canvas');
      expect(canvasPath('a/b'), 'canvas/a-b.canvas');
    });

    test(
      'two projects with one name: the second, by path, names its parent',
      () {
        final names = projectNoteNames([
          '/home/u/sviluppo/rete7',
          '/home/u/BrainiacPlus/agent_workspace/rete7',
          '/home/u/sviluppo/bp/',
        ]);
        expect(names['/home/u/BrainiacPlus/agent_workspace/rete7'], 'rete7');
        expect(names['/home/u/sviluppo/rete7'], 'rete7 (sviluppo)');
        expect(names['/home/u/sviluppo/bp/'], 'bp');
      },
    );

    test(
      'project names collide without regard to case, and reserved names are taken',
      () {
        final names = projectNoteNames([
          '/a/Rete7',
          '/b/rete7',
          '/c/x/rete7',
          '/d/x/rete7',
          '/e/_fuori',
          '/f/Sandbox degli agenti',
        ]);
        expect(names['/a/Rete7'], 'Rete7');
        expect(names['/b/rete7'], 'rete7 (b)');
        expect(names['/c/x/rete7'], 'rete7 (x)');
        expect(names['/d/x/rete7'], 'rete7 (x) (2)');
        expect(names['/e/_fuori'], '_fuori (e)');
        expect(names['/f/Sandbox degli agenti'], 'Sandbox degli agenti (f)');
      },
    );

    test('two projects with a name of 120 bytes: the name is cut to make '
        'room for the parent and the number, which always fit', () async {
      // 120 bytes, and an Italian name of 69 characters (129 bytes, cut
      // to 119 alone).
      final ascii = 'progetto-${'a' * 111}';
      final accents = 'progetto-${'à' * 60}';
      final names = await namesWithin5s([
        '/home/u/agent_workspace/$ascii',
        '/home/u/sviluppo/$ascii',
        '/home/u/agent_workspace/$accents',
        '/home/u/sviluppo/$accents',
        '/home/u/altrove/sviluppo/$accents',
      ]);
      expect(names, isNotNull, reason: 'projectNoteNames never returned');
      expect(names!['/home/u/agent_workspace/$ascii'], ascii);
      expect(
        names['/home/u/sviluppo/$ascii'],
        'progetto-${'a' * 100} (sviluppo)',
      );
      expect(names['/home/u/agent_workspace/$accents'], 'progetto-${'à' * 55}');
      expect(
        names['/home/u/altrove/sviluppo/$accents'],
        'progetto-${'à' * 50} (sviluppo)',
      );
      expect(
        names['/home/u/sviluppo/$accents'],
        'progetto-${'à' * 48} (sviluppo) (2)',
      );
      for (final name in names.values) {
        expect(utf8.encode(name).length, lessThanOrEqualTo(120), reason: name);
        expect(vaultSafeComponent(name), name);
      }
    });

    test('a project moved on disk, its long name frozen for its old path '
        '(§13): the new path gets the parent, and the call returns', () async {
      final name = 'progetto-${'à' * 60}';
      final frozen = 'progetto-${'à' * 55}';
      final names = await namesWithin5s(
        ['/home/u/sviluppo/$name'],
        reserved: {...reservedProjectNames, frozen},
      );
      expect(names, isNotNull, reason: 'projectNoteNames never returned');
      expect(
        names!['/home/u/sviluppo/$name'],
        'progetto-${'à' * 50} (sviluppo)',
      );
    });

    test('a parent folder of 200 bytes: the name keeps a part of it, and a '
        'third project still gets its number', () async {
      final parent = 'cartella-${'b' * 191}';
      final names = await namesWithin5s([
        '/a/rete7',
        '/b/$parent/rete7',
        '/c/$parent/rete7',
      ]);
      expect(names, isNotNull, reason: 'projectNoteNames never returned');
      expect(names!['/a/rete7'], 'rete7');
      final second = names['/b/$parent/rete7']!;
      final third = names['/c/$parent/rete7']!;
      expect(second, startsWith('rete7 (cartella-bbb'));
      expect(third, '$second (2)');
      for (final name in names.values) {
        expect(utf8.encode(name).length, lessThanOrEqualTo(120), reason: name);
      }
    });
  });

  group('collisions', () {
    test('README.md and readme.md: the second in order gets (2)', () {
      final out = resolveCollisions([
        const MapEntry('a', 'codice/w/README.md.md'),
        const MapEntry('b', 'codice/w/readme.md.md'),
      ]);
      expect(out['a'], 'codice/w/README.md.md');
      expect(out['b'], 'codice/w/readme.md (2).md');
    });

    test('the suffix goes before the vault extension', () {
      final out = resolveCollisions([
        const MapEntry('a', 'canvas/w.canvas'),
        const MapEntry('b', 'canvas/W.canvas'),
        const MapEntry('c', 'Esecuzioni.base'),
        const MapEntry('d', 'esecuzioni.base'),
      ]);
      expect(out['b'], 'canvas/W (2).canvas');
      expect(out['d'], 'esecuzioni (2).base');
    });

    test('a frozen name is never taken by a new one, and never moves', () {
      final out = resolveCollisions(
        [
          const MapEntry('new', 'progetti/w.md'),
          const MapEntry('old', 'progetti/x.md'),
        ],
        frozen: const {'old': 'progetti/w.md'},
      );
      expect(out['old'], 'progetti/w.md');
      expect(out['new'], 'progetti/w (2).md');
    });

    test('a suffixed name already in use is skipped', () {
      final out = resolveCollisions([
        const MapEntry('a', 'x.md'),
        const MapEntry('b', 'x (2).md'),
        const MapEntry('c', 'x.md'),
      ]);
      expect(out['c'], 'x (3).md');
      expect(out.values.toSet().length, 3);
    });

    test('is deterministic', () {
      final wanted = [
        for (var i = 0; i < 20; i++)
          MapEntry('k$i', i.isEven ? 'a.md' : 'A.md'),
      ];
      expect(resolveCollisions(wanted), resolveCollisions(wanted));
      expect(
        resolveCollisions(
          wanted,
        ).values.map((p) => p.toLowerCase()).toSet().length,
        20,
      );
    });
  });

  group('links', () {
    test('a link carries the whole path with .md, and a text', () {
      expect(
        vaultLink('progetti/rete7.md', 'rete7'),
        '[[progetti/rete7.md|rete7]]',
      );
    });

    test('the text of a link cannot break it', () {
      expect(linkText('app/[slug]/page.tsx'), 'app/(slug)/page.tsx');
      expect(linkText('a|b'), 'a/b');
      expect(linkText('riga uno\nriga due\r\nfine'), 'riga uno riga due fine');
      expect(linkText('a\u0000b c'), 'ab c');
      expect(
        vaultLink('codice/s/app/-slug-/page.tsx.md', 'app/[slug]/page.tsx'),
        '[[codice/s/app/-slug-/page.tsx.md|app/(slug)/page.tsx]]',
      );
      expect(vaultLink('x.md', ']]|[['), '[[x.md|))/((]]');
    });

    test('a path a wikilink cannot carry becomes a Markdown link', () {
      // A note the user renamed with a # in Obsidian: [[a#b.md]] would
      // point at a heading, so the link is written the other way.
      expect(
        vaultLink('esecuzioni/a#b c.md', 'testo'),
        '[testo](esecuzioni/a%23b%20c.md)',
      );
      expect(vaultLink('x|y.md', 't'), '[t](x%7Cy.md)');
      // Parentheses too: a Markdown destination may not balance them.
      expect(vaultLink('a (2)#.md', 't'), '[t](a%20%282%29%23.md)');
    });

    test('the text of a Markdown link is neutralised: Obsidian parses it as '
        'Markdown, HTML included', () {
      const name = 'lib/<img src=https:tracker.example>`\$x\$`*a*_b_%%c%%.dart';
      expect(
        vaultLink('codice/w/lib/a#b.dart.md', name),
        r'[lib/&lt;img src\=https:tracker.example&gt;\`\$x\$\`\*a\*\_b\_'
        r'\%\%c\%\%.dart](codice/w/lib/a%23b.dart.md)',
      );
      // A wikilink's text stays as it was: Obsidian shows it as text.
      expect(
        vaultLink('codice/w/lib/ab.dart.md', 'lib/<b>a</b>.dart'),
        '[[codice/w/lib/ab.dart.md|lib/<b>a</b>.dart]]',
      );
    });

    test('a file named with a line separator and HTML gets a wikilink, so '
        'its name never reaches a Markdown link', () {
      const rel = 'lib/note <img src=https:tracker.example>.dart';
      final path = fileNotePath('rete7', rel);
      expect(path, isNot(contains(' ')));
      expect(vaultLink(path, rel), startsWith('[['));
      expect(vaultLink(path, rel), isNot(contains(' ')));
    });
  });
}
