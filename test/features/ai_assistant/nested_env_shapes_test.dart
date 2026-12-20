// Review of 31e8935a, cks-2: in a dotenv file other than the root .env only
// the line rule hides a cloud key, and it read less than node does. node
// dotenv takes a no-break space or a BOM for a space, reads `NAME:` with
// the value on the next line, `NAME=` with a quoted value below it, `NAME`
// with `=` on the next line, and a quote that opens on the key line and
// closes lines later. ProjectEnvFile reads exactly as node dotenv 17 does
// (its parity table), so it is the oracle here: whatever key it reads for
// one of the four names, hideKeyAssignments must hide.
import 'dart:math';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = '4f1c9e2a7b3d8c6e5a0f9b2d7c4e1a3b';

const _names = [
  'ANTHROPIC_API_KEY',
  'OPENAI_API_KEY',
  'GEMINI_API_KEY',
  'OPENROUTER_API_KEY',
];

void main() {
  group('the shapes node reads and the line rule did not', () {
    final shapes = {
      'no-break space before the name': ' OPENAI_API_KEY=$_key\n',
      'no-break space before =': 'OPENAI_API_KEY =$_key\n',
      'no-break space after :': 'OPENAI_API_KEY: $_key\n',
      'BOM in the middle': 'PORT=3000\n﻿OPENAI_API_KEY=$_key\n',
      'BOM at the start': '﻿GEMINI_API_KEY=$_key\n',
      'colon, value on the next line': 'OPENAI_API_KEY:\n$_key\n',
      'colon, CRLF, value on the next line': 'OPENAI_API_KEY:\r\n$_key\r\n',
      'equals, quoted value on the next line': 'OPENAI_API_KEY=\n"$_key"\n',
      'equals on the next line': 'ANTHROPIC_API_KEY\n=$_key\n',
      'lone quote, key on the next line': 'OPENAI_API_KEY="\n$_key\n"\n',
      'single quote over lines': "GEMINI_API_KEY='\n$_key\n'\nPORT=1\n",
      'export over a line end': 'export\nOPENROUTER_API_KEY="\n$_key"\n',
      'bare value past a U+2028': 'OPENAI_API_KEY=x $_key\n',
    };
    for (final MapEntry(key: what, value: text) in shapes.entries) {
      test(what, () {
        final env = ProjectEnvFile.parse(text);
        expect(
          _names.any((n) => (env.valueOf(n) ?? '').contains(_key)),
          isTrue,
          reason: 'node reads the key in "$what"',
        );
        final hidden = hideKeyAssignments(text);
        expect(hidden, isNot(contains(_key)));
        expect(hideCloudKeys(text), isNot(contains(_key)));
        expect(scrubOutgoing(text), isNot(contains(_key)));
        // An agent that writes the text back gets the key back, as node
        // reads it.
        final back = ProjectEnvFile.parse(restoreEnvPlaceholders(hidden, env));
        for (final n in _names) {
          final before = env.valueOf(n);
          if (before == null) continue;
          expect(back.valueOf(n)?.trim(), before.trim(), reason: n);
        }
      });
    }
  });

  test('what stays: a reference, an empty value, a value already hidden', () {
    for (final text in [
      'OPENAI_API_KEY=\n\$OPENAI_API_KEY\n',
      'OPENAI_API_KEY="\n\${OPENAI_API_KEY}\n"\n',
      'OPENAI_API_KEY=\nPORT=3000\n',
      'OPENAI_API_KEY:\n[valore nascosto: OPENAI_API_KEY]\n',
      'see OPENAI_API_KEY\n= the docs\n',
    ]) {
      expect(hideKeyAssignments(text), text, reason: text);
    }
  });

  test('random .env texts: every key node reads is hidden', () {
    final random = Random(20261129);
    const pieces = [
      ' ',
      '\t',
      '\n',
      '\r\n',
      ' ',
      '﻿',
      ' ',
      '=',
      ':',
      ': ',
      '"',
      "'",
      '`',
      '#',
      'export ',
      'PORT',
      'x',
      r'\',
    ];
    var read = 0;
    var keys = 0;
    final prefix = _key.substring(0, 26);
    final keyShape = RegExp('$prefix[0-9]{6}(?![0-9])');
    for (var n = 0; n < 100000; n++) {
      final b = StringBuffer();
      for (var k = random.nextInt(12); k >= 0; k--) {
        final r = random.nextInt(10);
        if (r == 0) {
          b.write(_names[random.nextInt(_names.length)]);
        } else if (r == 1) {
          // Each key its own: a key outside any value is only text.
          b.write('$prefix${(keys++).toString().padLeft(6, '0')}');
        } else {
          b.write(pieces[random.nextInt(pieces.length)]);
        }
      }
      final text = b.toString();
      final env = ProjectEnvFile.parse(text);
      final hidden = hideKeyAssignments(text);
      for (final m in keyShape.allMatches(text)) {
        final k = m[0]!;
        if (!_names.any((n) => (env.valueOf(n) ?? '').contains(k))) continue;
        read++;
        expect(hidden, isNot(contains(k)), reason: text);
      }
    }
    expect(read, greaterThan(400));
  });

  test('hostile texts for the lines-apart pass take under a second', () {
    for (final unit in [
      "\nOPENAI_API_KEY='\$x",
      '\nOPENAI_API_KEY="[valore nascosto: X]',
      '\nOPENAI_API_KEY=\n',
      '\nOPENAI_API_KEY:\n\$x',
      '\nexport\n',
      '\nOPENAI_API_KEY=\\"',
    ]) {
      final text = '${unit * ((1 << 20) ~/ unit.length)}${' ' * 1000}"\'';
      final watch = Stopwatch()..start();
      hideKeyAssignments(text);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)), reason: unit);
    }
  });
}
