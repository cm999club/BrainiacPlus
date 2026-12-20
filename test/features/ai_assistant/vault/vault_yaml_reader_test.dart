import 'dart:math';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_text.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_yaml_reader.dart';
import 'package:flutter_test/flutter_test.dart';

// F6 spec §4.6: the tests have no YAML parser (`package:yaml` is only
// transitive), so the app reads back the subset it writes and Obsidian
// rewrites — block maps and lists, `[a, b]`, plain, '…' and "…" scalars —
// for these tests and for the fingerprints (§8.2). Anything else is a
// FormatException: a fingerprint then falls back to the bytes.

void main() {
  group('the reader reads back what the writer writes', () {
    final samples = <Object?>[
      'fallita',
      'errore di comunicazione',
      'lib/main.dart',
      '[[progetti/rete7.md|rete7]]',
      '- x',
      'a: b',
      'a #b',
      'true',
      'No',
      '1e3',
      '0x1F',
      '',
      ' spazi ',
      r'a\b',
      'riga\nriga\ttab\u0000\u0001\u001b\u007F\u0085\u2028\u2029\uFEFF',
      '"citato"',
      "l'apice",
      '"a" e \'b\'',
      'caffè \u{1F600}',
      '2026-10-11T18:12:53',
      1091,
      -3,
      88.9,
      0.30000000000000004,
      true,
      false,
    ];

    test('every value, alone', () {
      for (final v in samples) {
        final doc = readYamlSubset('k: ${yamlValue(v)}\n');
        expect(doc['k'], v, reason: '$v');
      }
    });

    test('10,000 random strings come back as they were', () {
      const pool = [
        'a',
        'Z',
        '0',
        '9',
        ' ',
        ' ',
        '-',
        '?',
        ':',
        ',',
        '[',
        ']',
        '{',
        '}',
        '#',
        '&',
        '*',
        '!',
        '|',
        '>',
        "'",
        '"',
        '%',
        '@',
        '`',
        '.',
        '~',
        r'\',
        '/',
        '\n',
        '\t',
        '\r',
        '\u0000',
        '\u0001',
        '\u001b',
        '\u007F',
        '\u0085',
        '\u00A0',
        '\u2028',
        '\u2029',
        '\uFEFF',
        'è',
        '\u{1F600}',
        'e',
        'E',
        '+',
        '_',
        'x',
      ];
      final random = Random(7);
      for (var n = 0; n < 10000; n++) {
        final length = random.nextInt(12);
        final s = [
          for (var i = 0; i < length; i++) pool[random.nextInt(pool.length)],
        ].join();
        final written = yamlValue(s);
        expect(readYamlSubset('k: $written\n')['k'], s, reason: written);
        expect(readYamlSubset('l:\n  - $written\n')['l'], [s], reason: written);
      }
    });

    test('a whole frontmatter, block lists included', () {
      final values = <String, Object?>{
        for (var i = 0; i < samples.length; i++) 'k$i': samples[i],
        'tags': ['brainiac/esecuzione', '- x', 'true', 7],
      };
      final fm = frontmatter(values);
      final body = fm.substring(4, fm.length - 4); // between the --- lines
      expect(readYamlSubset(body), values);
      expect(readFrontmatter('$fm\nIl corpo.\n'), values);
    });

    test('single-quoted, flow lists and what Obsidian writes', () {
      final doc = readYamlSubset(
        "a: 'it''s'\n"
        'b: [x, "y z", 3, true]\n'
        'c: []\n'
        'd:\n'
        'e: ~\n'
        'f: 1.5e3\n'
        'g: 0o17\n'
        'h: 0x1F\n'
        'i: .inf\n'
        'j: plain # comment\n'
        '# a whole comment line\n'
        'k: -.5\n',
      );
      expect(doc['a'], "it's");
      expect(doc['b'], ['x', 'y z', 3, true]);
      expect(doc['c'], <Object?>[]);
      expect(doc['d'], isNull);
      expect(doc['e'], isNull);
      expect(doc['f'], 1500.0);
      expect(doc['g'], 15);
      expect(doc['h'], 31);
      expect(doc['i'], double.infinity);
      expect(doc['j'], 'plain');
      expect(doc['k'], -0.5);
    });

    test('nested block maps and lists of maps, as in a .base file', () {
      final doc = readYamlSubset(
        'filters:\n'
        '  and:\n'
        '    - file.inFolder("esecuzioni")\n'
        '    - tipo == "esecuzione"\n'
        'views:\n'
        '  - type: table\n'
        '    name: Tutte\n'
        '    order:\n'
        '      - file.name\n'
        '      - esito\n'
        '  - type: cards\n'
        '    name: "Da guardare"\n',
      );
      expect(doc, {
        'filters': {
          'and': ['file.inFolder("esecuzioni")', 'tipo == "esecuzione"'],
        },
        'views': [
          {
            'type': 'table',
            'name': 'Tutte',
            'order': ['file.name', 'esito'],
          },
          {'type': 'cards', 'name': 'Da guardare'},
        ],
      });
    });

    test('every double-quoted escape YAML 1.2 defines, and quoted keys', () {
      final doc = readYamlSubset(
        r'a: "\0\a\b\t\n\v\f\r\e\ \"\/\\\N\_\L\P\x41\u00e8\U0001F600"'
        '\n'
        '"chiave: con due punti": 1\n'
        "'chiave # apice': [a, 'b, c', \"d\"]\n",
      );
      expect(
        doc['a'],
        '\u0000\u0007\b\t\n\u000B\f\r\u001B "/\\\u0085\u00A0'
        '\u2028\u2029Aè\u{1F600}',
      );
      expect(doc['chiave: con due punti'], 1);
      expect(doc['chiave # apice'], ['a', 'b, c', 'd']);
    });

    test('a list item that opens a block, and empty items', () {
      final doc = readYamlSubset(
        'a:\n'
        '  -\n'
        '    - x\n'
        '  -\n'
        '    k: v\n'
        '  -\n'
        'b:\n'
        '- y\n',
      );
      expect(doc['a'], [
        ['x'],
        {'k': 'v'},
        null,
      ]);
      expect(doc['b'], ['y']);
    });

    test(
      'what the subset does not cover is a FormatException, never a guess',
      () {
        for (final bad in [
          'a: |x\n  block\n',
          'a: |-\n\tblock\n',
          'a: |-\n    uno\n  due\n',
          'a: >\n  folded\n',
          'a: &x 1\n',
          'a: !tag 1\n',
          'a: {b: 1}\n',
          'a: "unterminated\n',
          "a: 'unterminated\n",
          'a: [x, [y]]\n',
          '  a: 1\nb: 2\n',
          'a: 1\na: 2\n',
          'just text\n',
          'a:\n\t- x\n',
          'a: "x" y\n',
          'a: [x y\n',
          'a: [x] y\n',
          r'a: "\q"'
              '\n',
          r'a: "\xZZ"'
              '\n',
          r'a: "\u12"'
              '\n',
          '"a" b: 1\n',
          'a: - x\n',
          'a: b: c\n',
          '- x\n',
        ]) {
          expect(() => readYamlSubset(bad), throwsFormatException, reason: bad);
        }
      },
    );

    group('literal blocks, as Obsidian writes a value with a line break', () {
      test('strip, clip and keep', () {
        expect(readYamlSubset('a: |-\n  uno\n  due\n'), {'a': 'uno\ndue'});
        expect(readYamlSubset('a: |\n  uno\n  due\n'), {'a': 'uno\ndue\n'});
        expect(readYamlSubset('a: |+\n  uno\n\n'), {'a': 'uno\n\n'});
        expect(readYamlSubset('a: |-\nb: 1\n'), {'a': '', 'b': 1});
      });

      test('an indentation indicator keeps the leading spaces', () {
        expect(readYamlSubset('a: |2-\n    rientrato\n  x\n'), {
          'a': '  rientrato\nx',
        });
      });

      test('blank lines, # and key: value inside are content; the block '
          'ends at the next key', () {
        expect(
          readYamlSubset('a: |-\n  uno\n\n  # non un commento\n  b: c\nb: 2\n'),
          {'a': 'uno\n\n# non un commento\nb: c', 'b': 2},
        );
      });

      test('a list item can be a block', () {
        expect(readYamlSubset('l:\n  - |-\n    uno\n    due\n  - x\n'), {
          'l': ['uno\ndue', 'x'],
        });
      });

      test('the writer\'s quoted value and Obsidian\'s block are one value', () {
        for (final value in ['riga\nriga', 'a\n\nb', ' spazio\nx']) {
          final written = readYamlSubset('a: ${yamlValue(value)}\n');
          final lines = value.split('\n');
          final indicator = value.startsWith(' ') ? '2' : '';
          final block = readYamlSubset(
            'a: |$indicator-\n${lines.map((l) => l.isEmpty ? '' : '  $l').join('\n')}\n',
          );
          expect(block, written, reason: value);
        }
      });
    });

    test('the comments the tree drops are given in order: on a line of '
        'their own, after a plain, a quoted or a flow value, after a block '
        'header; a line of a literal block is its text, not one', () {
      final comments = <String>[];
      final tree = readYamlSubset(
        '# in testa\n'
        'a: 1 # dopo un valore  \n'
        'b: "x" # dopo le virgolette\n'
        'c: [1, 2] # dopo una lista\n'
        'd: |- # dopo l\'intestazione\n'
        '  riga\n'
        '  # testo del blocco\n'
        'e:\n'
        '    # rientrato\n'
        '  - f # in una lista\n',
        comments: comments,
      );
      expect(tree, {
        'a': 1,
        'b': 'x',
        'c': [1, 2],
        'd': 'riga\n# testo del blocco',
        'e': ['f'],
      });
      expect(comments, [
        '# in testa',
        '# dopo un valore',
        '# dopo le virgolette',
        '# dopo una lista',
        '# dopo l\'intestazione',
        '# rientrato',
        '# in una lista',
      ]);

      final only = <String>[];
      expect(readYamlSubset('# solo\n', comments: only), isEmpty);
      expect(only, ['# solo']);
      final front = <String>[];
      expect(
        readFrontmatter('---\na: 1\n# mia\n---\n# titolo\n', comments: front),
        {'a': 1},
      );
      expect(front, ['# mia'], reason: 'the body is not the frontmatter');
    });

    test('readFrontmatter: no block, or an unterminated one, is null', () {
      expect(readFrontmatter('Solo testo.\n'), isNull);
      expect(readFrontmatter('---\na: 1\n'), isNull);
      expect(readFrontmatter('---\n---\ncorpo'), <String, Object?>{});
    });
  });
}
