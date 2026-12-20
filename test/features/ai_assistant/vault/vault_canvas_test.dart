import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_fingerprint.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §6, D17 and §16 commit 13: one JSON Canvas 1.0 board per project
// with runs that wrote or proposed files, in the format Obsidian 1.14.4
// writes back (tabs, one node per line, keys in the order written, no
// final line break), so opening it never rewrites it. The golden board of
// rete7 was written by Obsidian itself in a scratch instance (§17.2).

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const homeDir = '/home/utente';
const rete7 = '$homeDir/agent_workspace/rete7';

Map<String, dynamic> canvasJson(String text) =>
    jsonDecode(text) as Map<String, dynamic>;

List<Map<String, dynamic>> nodesOf(String text) => [
  for (final n in canvasJson(text)['nodes'] as List) (n as Map).cast(),
];

List<Map<String, dynamic>> edgesOf(String text) => [
  for (final e in canvasJson(text)['edges'] as List) (e as Map).cast(),
];

/// A run of a board: [files] are the names of its files, by folder.
VaultBoardRun run(
  int n, {
  Map<String, List<String>> files = const {},
  RunTone tone = RunTone.passed,
  bool proposed = false,
}) {
  final start = DateTime.utc(2026, 10, 1).add(Duration(hours: n));
  return VaultBoardRun(
    id: 'task:$n',
    note: VaultRef('esecuzioni/2026-10/run $n.md', 'run $n'),
    tone: RunToneInfo(
      tone: tone,
      word: switch (tone) {
        RunTone.passed => 'passata',
        RunTone.attention => 'bloccata',
        RunTone.failed || RunTone.external => 'fallita',
        RunTone.unknown => 'completata',
      },
      reason: tone == RunTone.external ? 'errore di comunicazione' : null,
    ),
    startedAt: start,
    endedAt: start.add(const Duration(minutes: 10)),
    proposed: proposed,
    files: [
      for (final MapEntry(key: folder, value: names) in files.entries)
        for (final name in names)
          VaultBoardFile(
            key: 'file:/p/${folder.isEmpty ? '' : '$folder/'}$name',
            folder: folder,
            note: VaultRef(
              'codice/p/${folder.isEmpty ? '' : '$folder/'}$name.md',
              name,
            ),
          ),
    ],
  );
}

String board(List<VaultBoardRun> runs, {VaultRef? runsView}) =>
    renderProjectCanvas(
      VaultBoard(
        project: const VaultRef('progetti/p.md', 'p'),
        runs: runs,
        runsView: runsView,
      ),
    );

/// A canvas with [nodes] and [edges], each a JSON object.
String canvas(List<Object> nodes, [List<Object> edges = const []]) =>
    jsonEncode({'nodes': nodes, 'edges': edges});

Map<String, Object> textNode(String id, {Object x = 0, Object? color}) => {
  'id': id,
  'type': 'text',
  'x': x,
  'y': 0,
  'width': 100,
  'height': 50,
  'text': 'x',
  'color': ?color,
};

void main() {
  group('validateJsonCanvas', () {
    test('a good canvas has no problems, the golden board neither', () {
      expect(
        validateJsonCanvas(
          canvas(
            [
              textNode('a', color: '#C4C1E6'),
              textNode('b', color: '4'),
              {
                'id': 'g',
                'type': 'group',
                'x': 0,
                'y': 0,
                'width': 10,
                'height': 10,
                'label': 'lib',
              },
            ],
            [
              {
                'id': 'e',
                'fromNode': 'a',
                'fromSide': 'right',
                'toNode': 'g',
                'toSide': 'left',
              },
            ],
          ),
        ),
        isEmpty,
      );
      expect(
        validateJsonCanvas(
          File('test/fixtures/vault/golden/rete7.canvas').readAsStringSync(),
        ),
        isEmpty,
      );
    });

    test('rejects duplicate ids', () {
      expect(validateJsonCanvas(canvas([textNode('a'), textNode('a')])), [
        contains('a'),
      ]);
      // An edge's id is an id too.
      expect(
        validateJsonCanvas(
          canvas(
            [textNode('a'), textNode('b')],
            [
              {'id': 'a', 'fromNode': 'a', 'toNode': 'b'},
            ],
          ),
        ),
        isNotEmpty,
      );
    });

    test('rejects coordinates and sizes that are not integers', () {
      expect(validateJsonCanvas(canvas([textNode('a', x: 1.5)])), [
        contains('x'),
      ]);
      expect(validateJsonCanvas(canvas([textNode('a', x: '0')])), isNotEmpty);
    });

    test('rejects dangling edges', () {
      expect(
        validateJsonCanvas(
          canvas(
            [textNode('a')],
            [
              {'id': 'e', 'fromNode': 'a', 'toNode': 'nessuno'},
            ],
          ),
        ),
        [contains('nessuno')],
      );
    });

    test('rejects colours outside "1"–"6" and #RRGGBB', () {
      for (final bad in ['0', '7', 'red', '#12345', '#1234567', '#GGGGGG', 4]) {
        expect(
          validateJsonCanvas(canvas([textNode('a', color: bad)])),
          isNotEmpty,
          reason: '$bad',
        );
      }
      for (final good in ['1', '6', '#4ADE80', '#c4c1e6']) {
        expect(
          validateJsonCanvas(canvas([textNode('a', color: good)])),
          isEmpty,
          reason: good,
        );
      }
    });

    test('rejects what is not a canvas, an unknown type, a bad side', () {
      expect(validateJsonCanvas('[]'), isNotEmpty);
      expect(validateJsonCanvas('{'), isNotEmpty);
      expect(
        validateJsonCanvas(
          canvas([
            {...textNode('a'), 'type': 'nota'},
          ]),
        ),
        isNotEmpty,
      );
      expect(
        validateJsonCanvas(
          canvas(
            [textNode('a'), textNode('b')],
            [
              {'id': 'e', 'fromNode': 'a', 'fromSide': 'su', 'toNode': 'b'},
            ],
          ),
        ),
        isNotEmpty,
      );
    });
  });

  group('the board of rete7', () {
    late Map<String, dynamic> fixture;
    setUpAll(() {
      fixture =
          jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
              as Map<String, dynamic>;
    });

    VaultPlan plan() => planVault(
      VaultInput(
        graph: fixture,
        memory: '$homeDir/.brainiac/knowledge_graph.json',
        home: homeDir,
        projects: const [VaultProject(rete7)],
        agentWorkspace: '$homeDir/agent_workspace',
        wallClock: rome,
      ),
      VaultManifest(
        memory: '$homeDir/.brainiac/knowledge_graph.json',
        createdAt: DateTime.utc(2026, 10, 19),
      ),
    );

    test('equals its golden, written by Obsidian', () {
      final boards = plan().files.where((f) => f.kind == 'canvas').toList();
      expect(boards.map((f) => (f.path, f.source)), [
        ('canvas/rete7.canvas', 'canvas:$rete7'),
      ]);
      expect(
        boards.single.text,
        File('test/fixtures/vault/golden/rete7.canvas').readAsStringSync(),
      );
      expect(validateJsonCanvas(boards.single.text), isEmpty);
      expect(
        fingerprintText('canvas/rete7.canvas', boards.single.text).bytesOnly,
        isFalse,
      );
    });

    test('a file of another project, or outside every project, is in a '
        'group of its own', () {
      final graph = jsonDecode(jsonEncode(fixture)) as Map<String, dynamic>;
      (graph['edges'] as List).addAll([
        for (final to in [
          'file:$homeDir/note/da fare.txt',
          'file:$homeDir/sviluppo/altro/lib/x.dart',
          'file:$homeDir/sviluppo/altro/README.md',
        ])
          {'from': 'task:1791735173214', 'to': to, 'relation': 'wrote'},
      ]);
      final text = planVault(
        VaultInput(
          graph: graph,
          memory: '$homeDir/.brainiac/knowledge_graph.json',
          home: homeDir,
          projects: const [
            VaultProject(rete7),
            VaultProject('$homeDir/sviluppo/altro'),
          ],
          agentWorkspace: '$homeDir/agent_workspace',
          wallClock: rome,
        ),
        VaultManifest(
          memory: '$homeDir/.brainiac/knowledge_graph.json',
          createdAt: DateTime.utc(2026, 10, 19),
        ),
      ).files.singleWhere((f) => f.source == 'canvas:$rete7').text;
      final groups = [
        for (final n in nodesOf(text))
          if (n['type'] == 'group') n['label'],
      ];
      // The folders by name (`~` after the letters), the root last.
      expect(groups, [
        'altro',
        'altro/lib',
        'lib',
        'lib/game',
        'lib/ui',
        'test',
        '~/note',
        '(radice del progetto)',
      ]);
      expect(
        text,
        contains('[[codice/_fuori/note/da fare.txt.md|da fare.txt]]'),
      );
      expect(validateJsonCanvas(text), isEmpty);
    });

    test('the project note and the index link to it; the sandbox has '
        'none', () {
      final p = plan();
      expect(p.boards, {'canvas:$rete7': 'canvas/rete7.canvas'});
      final project = p.files.firstWhere(
        (f) => f.source == projectSource(rete7),
      );
      expect(
        project.text,
        contains('\n\nBoard: [[canvas/rete7.canvas|rete7]]\n\n'),
      );
      final sandbox = p.files.firstWhere((f) => f.source == sandboxSource);
      expect(sandbox.text, isNot(contains('canvas/')));
      expect(
        p.files.last.text,
        contains('## Board\n- [[canvas/rete7.canvas|rete7]]\n'),
      );
    });
  });

  group('renderProjectCanvas', () {
    test('only the runs with files are drawn; the others are counted in '
        'the head', () {
      final text = board([
        run(
          1,
          files: {
            'lib': ['a.dart'],
          },
        ),
        run(2, tone: RunTone.external),
        run(3, tone: RunTone.external),
        run(4, tone: RunTone.attention),
        run(
          5,
          files: {
            '': ['README.md'],
          },
          tone: RunTone.failed,
        ),
      ]);
      final nodes = nodesOf(text);
      final head = nodes.first;
      expect(head['id'], 'head');
      expect(
        head['text'],
        '## [[progetti/p.md|p]]\n'
        '5 esecuzioni · +3 senza file (1 da guardare, 2 fermate da fuori)',
      );
      final runs = [
        for (final n in nodes)
          if ((n['id'] as String).startsWith('run-')) n,
      ];
      expect(runs.map((n) => n['text']), [
        '**[[esecuzioni/2026-10/run 1.md|run 1]]**\npassata\n1 file',
        '**[[esecuzioni/2026-10/run 5.md|run 5]]**\nfallita\n1 file',
      ]);
      expect(runs.map((n) => n['color']), ['#4ADE80', '#EF4444']);
    });

    test('the head says nothing more when every run wrote files; Plan '
        'mode proposes', () {
      final text = board([
        run(
          1,
          files: {
            'lib': ['a.dart', 'b.dart'],
          },
          proposed: true,
        ),
      ]);
      final nodes = nodesOf(text);
      expect(nodes.first['text'], '## [[progetti/p.md|p]]\n1 esecuzione');
      expect(nodes[1]['text'], endsWith('\npassata\n2 file proposti'));
    });

    test('45 runs with files: the 30 that ended last, and «e altre 15»', () {
      final runs = [
        for (var i = 0; i < 45; i++)
          run(
            i,
            files: {
              'lib': ['f$i.dart'],
            },
          ),
      ];
      final text = board(
        runs.reversed.toList(),
        runsView: const VaultRef('Esecuzioni.base', 'Esecuzioni'),
      );
      final nodes = nodesOf(text);
      final drawn = [
        for (final n in nodes)
          if ((n['id'] as String).startsWith('run-')) n,
      ];
      expect(drawn, hasLength(30));
      // The 30 most recent, oldest at the top.
      expect(drawn.first['text'], startsWith('**[[esecuzioni/2026-10/run 15'));
      expect(drawn.last['text'], startsWith('**[[esecuzioni/2026-10/run 44'));
      final more = nodes.singleWhere((n) => n['id'] == 'more');
      expect(more['text'], 'e altre 15 in [[Esecuzioni.base|Esecuzioni]]');
      expect(more['y'], greaterThan(drawn.last['y'] as int));
      // Only the files of the drawn runs.
      final files = [
        for (final n in nodes)
          if ((n['id'] as String).startsWith('file-')) n,
      ];
      expect(files, hasLength(30));
      expect(validateJsonCanvas(text), isEmpty);
    });

    test('more than 3 files of a folder: one edge to its group; up to 3, '
        'one edge per file', () {
      final text = board([
        run(
          1,
          files: {
            'lib': ['a.dart', 'b.dart', 'c.dart', 'd.dart'],
            'test': ['a_test.dart', 'b_test.dart', 'c_test.dart'],
          },
        ),
      ]);
      final nodes = {for (final n in nodesOf(text)) n['id']: n};
      final edges = edgesOf(text);
      final targets = [for (final e in edges) nodes[e['toNode']]!];
      expect(
        targets.where((n) => n['type'] == 'group').map((n) => n['label']),
        ['lib'],
      );
      expect(targets.where((n) => n['type'] == 'text').map((n) => n['text']), [
        '[[codice/p/test/a_test.dart.md|a_test.dart]]',
        '[[codice/p/test/b_test.dart.md|b_test.dart]]',
        '[[codice/p/test/c_test.dart.md|c_test.dart]]',
      ]);
      for (final e in edges) {
        expect(e.keys, ['id', 'fromNode', 'fromSide', 'toNode', 'toSide']);
        expect(e['fromSide'], 'right');
        expect(e['toSide'], 'left');
      }
    });

    test('a group per folder, the project\'s root labelled «(radice del '
        'progetto)», last', () {
      final text = board([
        run(
          1,
          files: {
            '': ['README.md'],
            'lib/ui': ['hud.dart'],
            'lib': ['main.dart'],
          },
        ),
      ]);
      final groups = [
        for (final n in nodesOf(text))
          if (n['type'] == 'group') n['label'],
      ];
      expect(groups, ['lib', 'lib/ui', '(radice del progetto)']);
    });

    test('nothing overlaps: runs in a column, groups stacked, each file '
        'inside its group', () {
      final text = board([
        for (var i = 0; i < 6; i++)
          run(
            i,
            files: {
              'lib': ['m$i.dart', 'n$i.dart'],
              if (i.isEven) 'test': ['t$i.dart'],
              if (i == 3) '': ['README.md'],
            },
          ),
      ]);
      final nodes = nodesOf(text);
      (int, int, int, int) box(Map<String, dynamic> n) => (
        n['x'] as int,
        n['y'] as int,
        (n['x'] as int) + (n['width'] as int),
        (n['y'] as int) + (n['height'] as int),
      );
      bool overlap((int, int, int, int) a, (int, int, int, int) b) =>
          a.$1 < b.$3 && b.$1 < a.$3 && a.$2 < b.$4 && b.$2 < a.$4;
      bool inside((int, int, int, int) a, (int, int, int, int) b) =>
          a.$1 >= b.$1 && a.$2 >= b.$2 && a.$3 <= b.$3 && a.$4 <= b.$4;

      final groups = [
        for (final n in nodes)
          if (n['type'] == 'group') n,
      ];
      final cards = [
        for (final n in nodes)
          if (n['type'] != 'group') n,
      ];
      for (var i = 0; i < nodes.length; i++) {
        for (var j = i + 1; j < nodes.length; j++) {
          final a = nodes[i];
          final b = nodes[j];
          if (a['type'] == 'group' || b['type'] == 'group') continue;
          expect(overlap(box(a), box(b)), isFalse, reason: '$a\n$b');
        }
      }
      for (var i = 0; i < groups.length; i++) {
        for (var j = i + 1; j < groups.length; j++) {
          expect(overlap(box(groups[i]), box(groups[j])), isFalse);
        }
      }
      // Every file card is inside exactly one group; no run card is.
      for (final c in cards) {
        final holders = groups.where((g) => inside(box(c), box(g))).length;
        final isFile = (c['id'] as String).startsWith('file-');
        expect(holders, isFile ? 1 : 0, reason: '$c');
      }
    });

    test('no edge labels; ids stable and kept when another run comes', () {
      final a = run(
        1,
        files: {
          'lib': ['a.dart'],
        },
      );
      final b = run(
        2,
        files: {
          'lib': ['b.dart'],
        },
      );
      final first = board([a]);
      final again = board([a]);
      final more = board([a, b]);
      expect(again, first);
      final ids = {for (final n in nodesOf(first)) n['id']};
      final later = {for (final n in nodesOf(more)) n['id']};
      expect(later.containsAll(ids), isTrue);
      expect(
        {
          for (final e in edgesOf(more)) e['id'],
        }.containsAll({for (final e in edgesOf(first)) e['id']}),
        isTrue,
      );
      for (final e in edgesOf(more)) {
        expect(e.containsKey('label'), isFalse);
      }
      for (final id in later) {
        expect(
          id,
          matches(RegExp(r'^(head|more|(run|file|group)-[0-9a-f]+)$')),
        );
      }
      expect(validateJsonCanvas(more), isEmpty);
    });

    test('Obsidian\'s format: tabs, one node per line, no final line break, '
        'text that is not ASCII left as it is', () {
      final text = board([
        run(
          1,
          files: {
            'lib': ['caffè.dart'],
          },
          tone: RunTone.external,
        ),
      ]);
      expect(text, startsWith('{\n\t"nodes":[\n\t\t{"id":"head",'));
      expect(text, contains('\n\t],\n\t"edges":[\n\t\t{"id":"'));
      expect(text, endsWith('}\n\t]\n}'));
      expect(text.endsWith('\n'), isFalse);
      expect(text, contains('·'));
      expect(text, contains('caffè.dart'));
      expect(text, isNot(contains(r'\u')));
      for (final line in text.split('\n')) {
        if (line.startsWith('\t\t')) {
          expect(jsonDecode(line.replaceFirst(RegExp(r',$'), '')), isA<Map>());
        }
      }
      // The key order of a card as Obsidian keeps it.
      expect(nodesOf(text)[1].keys, [
        'id',
        'type',
        'x',
        'y',
        'width',
        'height',
        'text',
        'color',
      ]);
    });

    test('colours from the tone, as the app draws them', () {
      expect(runToneRgb, {
        RunTone.passed: 0x4ADE80,
        RunTone.attention: 0xF59E0B,
        RunTone.failed: 0xEF4444,
        RunTone.external: 0xC4C1E6,
        RunTone.unknown: 0xC4C1E6,
      });
      expect(rgbHex(0x4ADE80), '#4ADE80');
      expect(rgbHex(0x0000FF), '#0000FF');
    });
  });
}
