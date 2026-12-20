// Review of cbfefde6 (evr4-open-quote-on-key-line-destroyed,
// evr4-colon-separator-key-shown, evr4-cr-only-line-ends,
// evr4-key-value-backticks-glued-hash): a project's Node app reads its .env
// with node dotenv, so BrainiacPlus reads it the same way, or a key the app
// uses is not a key for the scrubber, and a key the scrubber hides is not
// the one the app sends. The table holds node dotenv 17's own reading of
// the check's 85 shapes and more; tool/dotenv_node_parity.js fills it.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:flutter_test/flutter_test.dart';

/// Values that ask for every way of writing: bare, each kind of quote, line
/// ends, a backslash before a quote, a line separator.
const _values = [
  'semplice',
  '',
  ' spazi attorno ',
  'con # cancelletto',
  'dice "sì"',
  "it's",
  'a`b',
  r'C:\temp\new',
  r'back\slash\',
  'riga uno\nriga due',
  '-----BEGIN PRIVATE KEY-----\nMIIEfakeBODY\n-----END PRIVATE KEY-----',
  'ritorno\r\na capo',
  'tutte \' " ` insieme',
  'x\u2028y',
];

/// The shapes whose last line is `NAME:` with nothing after it: node takes
/// the next line as its value, so a variable added below it is never read
/// alone (shape 89, as node reads it).
const _swallowsWhatFollows = {'89-colon-at-file-end'};

/// A value with every kind of quote is read only through node's bare
/// value, which runs past a U+2028 line end into the next line: no form
/// carries it there (shape 107).
const _noForm = {('107-ls-after-quoted', 'tutte \' " ` insieme')};

void main() {
  final table =
      jsonDecode(
            File(
              'test/core/services/cloud/fixtures/dotenv_node_parity.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final shapes = [
    for (final s in table['shapes'] as List) s as Map<String, dynamic>,
  ];

  test('the table is node dotenv 17, every shape filled', () {
    expect(table['dotenv'], startsWith('17.'));
    expect(shapes.length, greaterThanOrEqualTo(85));
    for (final s in shapes) {
      expect(s['node'], isA<Map<String, dynamic>>(), reason: '${s['id']}');
    }
  });

  // Review of e788f740, evr5-fuzz-blank-block-dart-regexp-gives-up: the
  // parser runs no regular expression any more; node's own LINE, on texts
  // short enough for Dart's RegExp, says what every step must find.
  test("random text: what node's own LINE reads, byte for byte back", () {
    final random = Random(20261124);
    for (var i = 0; i < 20000; i++) {
      final text = [
        for (var k = random.nextInt(40); k >= 0; k--)
          _soup[random.nextInt(_soup.length)],
      ].join();
      final env = ProjectEnvFile.parse(text);
      expect(_lastWins(env), _nodeParse(text), reason: jsonEncode(text));
      expect(env.serialize(), text, reason: jsonEncode(text));
    }
  });

  test('every character as a space, or not, as JavaScript says', () {
    for (var c = 0; c < 0x10000; c++) {
      if (c >= 0xD800 && c <= 0xDFFF) continue;
      final ch = String.fromCharCode(c);
      for (final text in [
        '${ch}A=1$ch',
        'A=x${ch}y$ch',
        'A:${ch}v',
        'A=$ch"q"$ch# c',
        'export${ch}B=2',
      ]) {
        expect(
          _lastWins(ProjectEnvFile.parse(text)),
          _nodeParse(text),
          reason: 'U+${c.toRadixString(16)}: ${jsonEncode(text)}',
        );
      }
    }
  });

  for (final shape in shapes) {
    final id = shape['id'] as String;
    final text = shape['text'] as String;
    final node = (shape['node'] as Map).cast<String, String>();

    test('$id: read as node reads it, written back byte for byte', () {
      final env = ProjectEnvFile.parse(text);
      expect(_lastWins(env), node);
      expect(env.serialize(), text);
    });

    test('$id: a value written is read back by node, the rest unchanged', () {
      final env = ProjectEnvFile.parse(text);
      final names = {
        ...node.keys,
        if (!_swallowsWhatFollows.contains(id)) 'NUOVA',
      };
      for (final name in names) {
        for (final value in _values) {
          if (_noForm.contains((id, value))) continue;
          final next = env.withValue(name, value);
          expect(_lastWins(ProjectEnvFile.parse(next.serialize())), {
            ...node,
            name: value,
          }, reason: '$name = ${jsonEncode(value)}\n${next.serialize()}');
        }
      }
    });

    test('$id: without a name, the others read as before', () {
      final env = ProjectEnvFile.parse(text);
      for (final name in node.keys) {
        final next = env.without(name);
        expect(
          _lastWins(ProjectEnvFile.parse(next.serialize())),
          {...node}..remove(name),
          reason: '$name\n${next.serialize()}',
        );
      }
    });
  }
}

Map<String, String> _lastWins(ProjectEnvFile env) => {
  for (final e in env.entries) e.name: e.value,
};

/// node dotenv 17's parse() (lib/main.js) with its own expressions. Dart's
/// RegExp reads them as V8 does, but on a long run of blank lines it gives
/// up where V8 does not (review of e788f740), so it is the oracle only for
/// short texts: the parser itself runs no expression.
Map<String, String> _nodeParse(String src) {
  final line = RegExp(
    r"""(?:^|^)\s*(?:export\s+)?([\w.-]+)(?:\s*=\s*?|:\s+?)(\s*'(?:\\'|[^'])*'|\s*"(?:\\"|[^"])*"|\s*`(?:\\`|[^`])*`|[^#\r\n]+)?\s*(?:#.*)?(?:$|$)""",
    multiLine: true,
  );
  final obj = <String, String>{};
  for (final m in line.allMatches(src.replaceAll(RegExp(r'\r\n?'), '\n'))) {
    var value = (m[2] ?? '').replaceAll(RegExp(r'^\s+|\s+$'), '');
    final maybeQuote = value.isEmpty ? '' : value[0];
    value = value.replaceAllMapped(
      RegExp(r"""^(['"`])([\s\S]*)\1$""", multiLine: true),
      (q) => q[2]!,
    );
    if (maybeQuote == '"') {
      value = value.replaceAll(r'\n', '\n').replaceAll(r'\r', '\r');
    }
    obj[m[1]!] = value;
  }
  return obj;
}

/// The pieces of the random texts: every character node's LINE treats
/// apart, the spaces JavaScript knows and some it does not.
const _soup = [
  '"', "'", '`', '#', '=', ':', r'\', ' ', '\t', '\r', '\n', '\r\n', //
  ' ', '﻿', '\u0085', '​', '᠎', '　', ' ',
  ' ', '\v', '\f', '\u0000', r'$', '{', '}', 'export', 'export ',
  'A', 'B', 'x', '1', '-', '.', '_', 'è', '😀', r'\n', r'\r', r'\"', r"\'",
  r'\`', r'\\', '# c', '=""', "=''", '=``', ': ', 'NAME=', 'NAME: ', ' = ',
  '\n\n', '\r\r', '\n\r', '"\n', "'\n", '`\n', '\n\n\n  \n',
];
