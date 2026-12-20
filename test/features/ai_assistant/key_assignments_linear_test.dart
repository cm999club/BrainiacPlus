// Review of 31e8935a, cks-4: hideKeyAssignments runs on every tool result
// and MCP answer, and its doc says it is linear, but every name it took for
// the start of a line scanned to the line end again when its value stayed
// (`:OPENAI_API_KEY=$x` repeated: about 23 s on 1 MiB). The fix reads the
// rest of each line once; the oracle below is the rule before the fix, and
// the new one must give the same text on any input.
import 'dart:math';

import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:flutter_test/flutter_test.dart';

const _names = [
  'ANTHROPIC_API_KEY',
  'OPENAI_API_KEY',
  'GEMINI_API_KEY',
  'OPENROUTER_API_KEY',
];

// ── The rule as it was at 31e8935a (quadratic, same output) ────────────

final RegExp _oracleName = RegExp(_names.join('|'));
// Since cks-2 a blank is any JavaScript space inside a line, as node reads.
bool _blank(int c) =>
    (c == 0x20 ||
        (c >= 0x09 && c <= 0x0D) ||
        c == 0xA0 ||
        c == 0x1680 ||
        (c >= 0x2000 && c <= 0x200A) ||
        c == 0x202F ||
        c == 0x205F ||
        c == 0x3000 ||
        c == 0xFEFF) &&
    !_lineEnd(c);
bool _nameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x2E ||
    c == 0x2D;
bool _lineEnd(int c) => c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;
bool _mayStart(String s, int i) {
  if (i == 0 || _lineEnd(s.codeUnitAt(i - 1))) return true;
  final c = s.codeUnitAt(i - 1);
  if (c == 0x3A) return true;
  if (c != 0x2D) return false;
  var k = i - 2;
  while (k >= 0 && s.codeUnitAt(k) >= 0x30 && s.codeUnitAt(k) <= 0x39) {
    k--;
  }
  return k < i - 2 && k >= 0 && s.codeUnitAt(k) == 0x2D;
}

/// null: no start; true: a real line start; false: after grep's prefix.
bool? _starts(String s, int at) {
  bool atLine(int i) => i == 0 || _lineEnd(s.codeUnitAt(i - 1));
  var i = at;
  while (i > 0 && _blank(s.codeUnitAt(i - 1))) {
    i--;
  }
  if (_mayStart(s, i)) return atLine(i);
  if (i == at || i < 6 || !s.startsWith('export', i - 6)) return null;
  var j = i - 6;
  while (j > 0 && _blank(s.codeUnitAt(j - 1))) {
    j--;
  }
  return _mayStart(s, j) ? atLine(j) : null;
}

bool _startsHidden(String value) {
  var j = 0;
  if (value.isNotEmpty && '"\'`'.contains(value[0])) j++;
  while (j < value.length && _blank(value.codeUnitAt(j))) {
    j++;
  }
  return value.startsWith('[valore nascosto:', j);
}

String oracle(String text) {
  if (!_names.any(text.contains)) return text;
  final out = StringBuffer();
  var copied = 0;
  for (final m in _oracleName.allMatches(text)) {
    if (m.start < copied) continue;
    final atLine = _starts(text, m.start);
    if (atLine == null) continue;
    var i = m.end;
    if (i < text.length && _nameChar(text.codeUnitAt(i))) continue;
    if (i + 1 < text.length &&
        text.codeUnitAt(i) == 0x3A &&
        _blank(text.codeUnitAt(i + 1))) {
      i++;
    } else {
      while (i < text.length && _blank(text.codeUnitAt(i))) {
        i++;
      }
      if (i >= text.length || text.codeUnitAt(i) != 0x3D) continue;
      i++;
    }
    while (i < text.length && _blank(text.codeUnitAt(i))) {
      i++;
    }
    var end = i;
    // Since cks-2 the value runs to CR or LF, past a U+2028, as in node.
    while (end < text.length &&
        text.codeUnitAt(end) != 0x0A &&
        text.codeUnitAt(end) != 0x0D) {
      end++;
    }
    final value = text.substring(i, end).trimRight();
    if (value.isEmpty ||
        value.startsWith(r'$') ||
        value.startsWith(r'"$') ||
        // Since cks-2: only a value that starts with a placeholder, after
        // its quote and spaces.
        _startsHidden(value) ||
        value == '"' ||
        value == "'" ||
        value == '`') {
      continue;
    }
    // Since cks-5: an unquoted value with `(` before any blank is code;
    // after a `:` that is not a line start, one with a blank before
    // anything but a comment is prose.
    if (!'"\'`'.contains(value[0])) {
      final b = value
          .split('')
          .indexWhere((c) => c == '(' || _blank(c.codeUnitAt(0)));
      if (b >= 0 && value[b] == '(') continue;
      if (b >= 0 && !atLine) {
        var c = b;
        while (c < value.length && _blank(value.codeUnitAt(c))) {
          c++;
        }
        if (value[c] != '#') continue;
      }
    }
    out
      ..write(text.substring(copied, i))
      ..write(hiddenValue(m[0]!));
    copied = end;
  }
  if (copied == 0) return text;
  out.write(text.substring(copied));
  return out.toString();
}

// ────────────────────────────────────────────────────────────────────────

String repeated(String unit, int size) => unit * (size ~/ unit.length);

void main() {
  test('long lines of names whose values stay take under a second', () {
    for (final unit in [
      r':OPENAI_API_KEY=$x',
      r': GEMINI_API_KEY: $x',
      r'-1-OPENAI_API_KEY=$x',
      ':OPENAI_API_KEY=[valore nascosto: X] ',
      ':OPENAI_API_KEY="\$x" ',
      ':ANTHROPIC_API_KEY=     ',
    ]) {
      for (final size in [64 << 10, 1 << 20]) {
        final text = repeated(unit, size);
        final watch = Stopwatch()..start();
        final got = hideKeyAssignments(text);
        expect(
          watch.elapsed,
          lessThan(const Duration(seconds: 1)),
          reason: '$unit at $size',
        );
        if (size == 64 << 10) {
          expect(debugHideLineAssignments(text), oracle(text), reason: unit);
        }
        expect(got.length, lessThanOrEqualTo(text.length * 2));
      }
    }
  });

  test(
    'the one-line rule gives the text it gave before the fix, on random texts',
    () {
      final random = Random(20261129);
      const pieces = [
        'ANTHROPIC_API_KEY',
        'OPENAI_API_KEY',
        'GEMINI_API_KEY',
        'OPENROUTER_API_KEY',
        'MY_OPENAI_API_KEY',
        'export',
        '=',
        ':',
        ': ',
        ' ',
        '\t',
        '\n',
        '\r\n',
        ' ',
        ' ',
        '\u0085',
        '﻿',
        r'$x',
        r'"$x"',
        '"',
        "'",
        '`',
        'sk-made-up-123',
        '[valore nascosto: X]',
        'path/.env:12:',
        '-3-',
        '#',
        'abc',
        '(',
        ' #c',
        '.',
      ];
      for (var n = 0; n < 20000; n++) {
        final b = StringBuffer();
        for (var k = random.nextInt(14); k >= 0; k--) {
          b.write(pieces[random.nextInt(pieces.length)]);
        }
        final text = b.toString();
        expect(debugHideLineAssignments(text), oracle(text), reason: text);
      }
    },
  );
}
