/// The text of a project's `.env`, read as node dotenv 17 reads it and
/// written without losing a line (spec 2026-11-20-cloud-engine-keys, §6.3).
/// Pure Dart.
///
/// The reading is node dotenv's `parse` (lib/main.js, version 17) ported as
/// it is (review of cbfefde6): the same line expression, the same `\r\n?`
/// made `\n`, the same trims and quote rules. The expression runs by hand
/// ([_scan], review of e788f740), in a time that grows with the file and
/// never gives up. A project's Node app and BrainiacPlus see the same
/// variables, so the key the app sends is the key the scrubber hides. In
/// short:
/// - `NAME=value` or `NAME: value`, with an optional `export `;
/// - a value in `"…"`, `'…'` or `` `…` `` may go over several lines; only
///   `"…"` knows escapes, and only `\n` and `\r`;
/// - a bare value loses the spaces around it and ends at `#`, spaced or
///   not;
/// - a quote that does not close is part of a bare value: `"sk-…` reads
///   `"sk-…`;
/// - CR, CRLF and LF all end a line;
/// - a name given twice is worth its last line.
///
/// node's own reading of every shape the check tried is a table,
/// `dotenv_node_parity.json`, beside the tests of this file.
///
/// Every line is kept as it was written; only a value the app changes is
/// written again, in a form node reads back as it was given.
library;

/// One variable of the file, in file order.
class EnvEntry {
  const EnvEntry(this.name, this.value);

  final String name;
  final String value;
}

class _EnvLine {
  const _EnvLine.raw(this.text, this.eol)
    : name = null,
      value = null,
      written = null,
      head = '',
      suffix = '',
      exported = false;

  const _EnvLine.entry({
    required this.text,
    required this.eol,
    required String this.name,
    required String this.value,
    required String this.written,
    required this.head,
    required this.suffix,
    required this.exported,
  });

  /// The line as written, without its line ending; a variable over several
  /// lines keeps the line ends inside it as they are.
  final String text;

  /// `\n`, `\r\n`, `\r`, U+2028 or U+2029; empty for a last line without
  /// one.
  final String eol;

  final String? name;

  /// The value as node reads it.
  final String? value;

  /// The value as it is written, quotes included, without the spaces
  /// around it and a trailing comment: what a comparison of two files
  /// reads, since loaders do not agree on every escape.
  final String? written;

  /// The text before the value: `export NAME=`, `NAME: `.
  final String head;

  /// The text after the value: spaces and a `# comment`.
  final String suffix;

  /// Whether the variable is written with `export `.
  final bool exported;
}

/// Where node's lines end: CRLF, CR and LF, which node turns into LF, and
/// U+2028 and U+2029, which end a line for its expression though node
/// keeps them in the text.
final RegExp _lineEnd = RegExp('\r\n?|\n|\u2028|\u2029');

/// JavaScript's `\s`, the spaces of node's expressions: Dart's own idea of
/// a space (its `trim`) also takes U+0085, which node keeps.
bool _isSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// Where JavaScript's `^`, `$` and `.` see a line end.
bool _isLineEnd(int c) => c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;

/// `[\w.-]`, the characters of a name.
bool _isNameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x2E ||
    c == 0x2D;

int _skipSpaces(String s, int i) {
  var k = i;
  while (k < s.length && _isSpace(s.codeUnitAt(k))) {
    k++;
  }
  return k;
}

/// The start of the line after the first line end at or after [i]; -1
/// when there is none.
int _nextLine(String s, int i) {
  for (var k = i; k < s.length; k++) {
    if (_isLineEnd(s.codeUnitAt(k))) return k + 1;
  }
  return -1;
}

/// JavaScript's `trim`.
String _jsTrim(String s) {
  var a = 0;
  var b = s.length;
  while (a < b && _isSpace(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && _isSpace(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(a, b);
}

/// One variable as node dotenv 17's LINE finds it in node's text.
class _Hit {
  const _Hit({
    required this.lead,
    required this.exported,
    required this.name,
    required this.valueStart,
    required this.raw,
    required this.end,
  });

  /// Where `export` or the name begins.
  final int lead;
  final bool exported;
  final String name;

  /// Where the value as written begins: right after `=`, or after `:` and
  /// the one space it needs.
  final int valueStart;

  /// The value as written, the spaces before it included; empty when LINE
  /// took none.
  final String raw;

  /// Where LINE's match ends, and its next search starts.
  final int end;
}

/// The variables of node's text [s], found as node dotenv 17 finds them,
/// running its LINE (lib/main.js) `exec` after `exec`:
///
///     (?:^|^)\s*(?:export\s+)?([\w.-]+)(?:\s*=\s*?|:\s+?)
///     (\s*'(?:\\'|[^'])*'|\s*"(?:\\"|[^"])*"|\s*`(?:\\`|[^`])*`|[^#\r\n]+)?
///     \s*(?:#.*)?(?:$|$)
///
/// by hand, without a regular expression (review of e788f740,
/// evr5-fuzz-blank-block-dart-regexp-gives-up): its leading `\s*` crossed
/// every blank line after each line start, and some 25 000 of them before
/// a comment made Dart's RegExp give up after 14 s, reading nothing. Every
/// step below is what LINE's backtracking settles on; the parity table and
/// node's own LINE, run on random text by the tests, hold them to it.
Iterable<_Hit> _scan(String s) sync* {
  var at = 0;
  while (at <= s.length) {
    // `^`: the start of the text or of a line.
    if (at > 0 && !_isLineEnd(s.codeUnitAt(at - 1))) {
      at = _nextLine(s, at);
      if (at < 0) return;
    }
    // `\s*` takes every space, across lines; the rest starts with a name
    // character, so it never takes fewer. A line start inside the same
    // spaces reaches the same place and reads the same: when nothing reads
    // there, the next try is the line after it.
    final r = _skipSpaces(s, at);
    if (r >= s.length) return;
    final hit = _variableAt(s, r);
    if (hit == null) {
      at = _nextLine(s, r);
      if (at < 0) return;
      continue;
    }
    yield hit;
    at = hit.end;
  }
}

/// LINE at [r], the first character after the spaces that start it:
/// `export` and its spaces when a variable follows them, else a name at
/// [r]. Null when no variable starts there.
_Hit? _variableAt(String s, int r) {
  if (s.startsWith('export', r) &&
      r + 6 < s.length &&
      _isSpace(s.codeUnitAt(r + 6))) {
    final hit = _variableFrom(s, r, _skipSpaces(s, r + 6));
    if (hit != null) return hit;
  }
  return _variableFrom(s, r, r);
}

/// The variable whose name starts at [x]. A shorter name never reads
/// (`=` or `:` would have to follow a name character), and once `=` or
/// `:` and a space follow it, the rest of LINE always matches: `\s*?` and
/// `\s+?` stay as short as they may.
_Hit? _variableFrom(String s, int lead, int x) {
  final n = s.length;
  var y = x;
  while (y < n && _isNameChar(s.codeUnitAt(y))) {
    y++;
  }
  if (y == x) return null;
  final w = _skipSpaces(s, y);
  final int v;
  if (w < n && s.codeUnitAt(w) == 0x3D) {
    v = w + 1;
  } else if (y + 1 < n &&
      s.codeUnitAt(y) == 0x3A &&
      _isSpace(s.codeUnitAt(y + 1))) {
    v = y + 2;
  } else {
    return null;
  }
  final (raw, end) = _valueAt(s, v);
  return _Hit(
    lead: lead,
    exported: x != lead,
    name: s.substring(x, y),
    valueStart: v,
    raw: raw,
    end: end,
  );
}

/// LINE's value and end from [v]: a quoted value when a quote opens after
/// the spaces and closes where the end of a line may follow; else the text
/// up to `#` or the line end; else none. The value as written, and where
/// LINE's match ends.
(String, int) _valueAt(String s, int v) {
  final n = s.length;
  final open = _skipSpaces(s, v);
  if (open < n) {
    final q = s.codeUnitAt(open);
    if (q == 0x27 || q == 0x22 || q == 0x60) {
      for (final close in _closings(s, open, q)) {
        final end = _end(s, close + 1);
        if (end != null) return (s.substring(v, close + 1), end);
      }
    }
  }
  if (v < n) {
    final c = s.codeUnitAt(v);
    if (c != 0x23 && c != 0x0A && c != 0x0D) {
      var z = v + 1;
      while (z < n) {
        final d = s.codeUnitAt(z);
        if (d == 0x23 || d == 0x0A || d == 0x0D) break;
        z++;
      }
      // At `#`, a line end or the end of the text: the end always matches.
      return (s.substring(v, z), _end(s, z)!);
    }
  }
  return ('', _end(s, v)!);
}

/// Where the quote [q] opened at [open] may close, in the order LINE's
/// backtracking tries them: the first [q] that no backslash escapes, then
/// the escaped ones before it, the last first.
Iterable<int> _closings(String s, int open, int q) sync* {
  final escaped = <int>[];
  for (var k = open + 1; k < s.length; k++) {
    if (s.codeUnitAt(k) != q) continue;
    if (k >= open + 2 && s.codeUnitAt(k - 1) == 0x5C) {
      escaped.add(k);
    } else {
      yield k;
      break;
    }
  }
  yield* escaped.reversed;
}

/// LINE's `\s*(?:#.*)?(?:$|$)` from [f]: past a comment, its line end;
/// else the end of the spaces when the text ends there; else the last line
/// end inside them. Null when other text follows the spaces on their line.
int? _end(String s, int f) {
  final n = s.length;
  final g = _skipSpaces(s, f);
  if (g < n && s.codeUnitAt(g) == 0x23) {
    var h = g + 1;
    while (h < n && !_isLineEnd(s.codeUnitAt(h))) {
      h++;
    }
    return h;
  }
  if (g == n) return n;
  for (var t = g - 1; t >= f; t--) {
    if (_isLineEnd(s.codeUnitAt(t))) return t;
  }
  return null;
}

/// node's `value.replace(/^(['"`])([\s\S]*)\1$/mg, '$2')`, by hand: at each
/// line start that opens a quote, the last quote of that kind that ends a
/// line, if it comes later, closes it.
String _stripQuotes(String s) {
  final n = s.length;
  int lastClosing(int q) {
    for (var k = n - 1; k >= 0; k--) {
      if (s.codeUnitAt(k) == q &&
          (k + 1 == n || _isLineEnd(s.codeUnitAt(k + 1)))) {
        return k;
      }
    }
    return -1;
  }

  final closing = {
    0x27: lastClosing(0x27),
    0x22: lastClosing(0x22),
    0x60: lastClosing(0x60),
  };
  final out = StringBuffer();
  var copied = 0;
  var i = 0;
  while (i < n) {
    if (i > 0 && !_isLineEnd(s.codeUnitAt(i - 1))) {
      i = _nextLine(s, i);
      if (i < 0) break;
      continue;
    }
    final close = closing[s.codeUnitAt(i)];
    if (close != null && close > i) {
      out
        ..write(s.substring(copied, i))
        ..write(s.substring(i + 1, close));
      copied = close + 1;
      i = close + 1;
      continue;
    }
    i++;
  }
  out.write(s.substring(copied));
  return out.toString();
}

/// The value node gives to [raw], the text its LINE took after the `=`.
String _nodeValue(String raw) {
  var value = _jsTrim(raw);
  final maybeQuote = value.isEmpty ? -1 : value.codeUnitAt(0);
  value = _stripQuotes(value);
  if (maybeQuote == 0x22) {
    value = value.replaceAll(r'\n', '\n').replaceAll(r'\r', '\r');
  }
  return value;
}

/// A value that may be written bare: no space, `#`, quote, `=` or
/// backslash, which other loaders read in their own ways.
final RegExp _bareNeedsQuotes = RegExp(r'''[\s#"'`=\\]''');

/// [value] in double quotes, its line ends as `\n` and `\r`.
String _doubleQuoted(String value) =>
    '"${value.replaceAll('\r', r'\r').replaceAll('\n', r'\n')}"';

/// The ways to write [value] after `=`, the plainest first. Each is tried
/// in the file, and the first that node reads back as [value], every other
/// variable as it was, is kept.
Iterable<String> _forms(String value, String eol, {required bool glued}) {
  // A comment glued to the value (`"old"#note`) is read into a bare value
  // by python-dotenv: a closing quote keeps it out for both.
  final bare = !glued && !_bareNeedsQuotes.hasMatch(value);
  final raw = value.contains('\r') ? null : value.replaceAll('\n', eol);
  return <String>{
    if (bare) value,
    if (!value.contains('"')) _doubleQuoted(value),
    if (raw != null && !value.contains("'")) "'$raw'",
    if (raw != null && !value.contains('`')) '`$raw`',
    // node takes the quotes off a value that holds the same kind, when
    // nothing else on the line ends it.
    _doubleQuoted(value),
    if (raw != null) "'$raw'",
    if (raw != null) '`$raw`',
  };
}

/// A `.env`, immutable: every change returns a new file.
class ProjectEnvFile {
  const ProjectEnvFile._(this._lines, this._bom);

  static const ProjectEnvFile empty = ProjectEnvFile._([], false);

  final List<_EnvLine> _lines;
  final bool _bom;

  static ProjectEnvFile parse(String text) {
    var body = text;
    final bom = body.startsWith('\uFEFF');
    if (bom) body = body.substring(1);

    final texts = <String>[];
    final eols = <String>[];
    var from = 0;
    for (final m in _lineEnd.allMatches(body)) {
      texts.add(body.substring(from, m.start));
      eols.add(m[0]!);
      from = m.end;
    }
    if (from < body.length) {
      texts.add(body.substring(from));
      eols.add('');
    }

    // node's text: each line end one character, CR and CRLF made LF.
    final starts = <int>[];
    final nodeText = StringBuffer();
    for (var i = 0; i < texts.length; i++) {
      starts.add(nodeText.length);
      nodeText.write(texts[i]);
      final eol = eols[i];
      if (eol.isNotEmpty) {
        nodeText.write(eol == '\u2028' || eol == '\u2029' ? eol : '\n');
      }
    }

    // The line that holds the character at [pos] of node's text.
    int lineOf(int pos) {
      var lo = 0;
      var hi = starts.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (starts[mid] <= pos) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return lo;
    }

    final lines = <_EnvLine>[];
    var next = 0;
    for (final hit in _scan(nodeText.toString())) {
      final lead = hit.lead;
      final name = hit.name;
      final sepEnd = hit.valueStart;
      final raw = hit.raw;
      final written = _jsTrim(raw);
      // The variable's lines: from `export` or its name to the end of its
      // value, or of its `=` when it has none.
      final first = lineOf(lead);
      final last = lineOf(raw.isEmpty ? sepEnd - 1 : sepEnd + raw.length - 1);
      for (; next < first; next++) {
        lines.add(_EnvLine.raw(texts[next], eols[next]));
      }
      final text = StringBuffer();
      for (var k = first; k <= last; k++) {
        text.write(texts[k]);
        if (k < last) text.write(eols[k]);
      }
      final end = starts[last] + texts[last].length;
      // Where [pos] of node's text falls in [text], as written.
      int offset(int pos) {
        final p = pos > end ? end : pos;
        final at = lineOf(p);
        var o = p - starts[at];
        for (var k = first; k < at; k++) {
          o += texts[k].length + eols[k].length;
        }
        return o;
      }

      final valueStart = written.isEmpty
          ? sepEnd
          : sepEnd + _skipSpaces(raw, 0);
      final asWritten = text.toString();
      lines.add(
        _EnvLine.entry(
          text: asWritten,
          eol: eols[last],
          name: name,
          value: _nodeValue(raw),
          written: written,
          head: asWritten.substring(0, offset(valueStart)),
          suffix: asWritten.substring(offset(valueStart + written.length)),
          exported: hit.exported,
        ),
      );
      next = last + 1;
    }
    for (; next < texts.length; next++) {
      lines.add(_EnvLine.raw(texts[next], eols[next]));
    }
    return ProjectEnvFile._(List.unmodifiable(lines), bom);
  }

  /// The variables, in file order, a doubled name twice.
  List<EnvEntry> get entries => [
    for (final l in _lines)
      if (l.name != null) EnvEntry(l.name!, l.value!),
  ];

  /// The lines that are neither a variable, a comment nor blank, trimmed:
  /// text node does not read. They are content all the same (review of
  /// 7a8aa9c6, vault-f10): a writer keeps them, a comparison counts them.
  List<String> get unreadLines => [
    for (final l in _lines)
      if (l.name == null &&
          l.text.trim().isNotEmpty &&
          !l.text.trim().startsWith('#'))
        l.text.trim(),
  ];

  /// [name]'s value as it is written ([_EnvLine.written]): its last line
  /// wins. Null when absent.
  String? writtenOf(String name) {
    for (final l in _lines.reversed) {
      if (l.name == name) return l.written;
    }
    return null;
  }

  /// The value of [name]: its last line wins. Null when absent.
  String? valueOf(String name) {
    for (final l in _lines.reversed) {
      if (l.name == name) return l.value;
    }
    return null;
  }

  /// The lines of [names] as they are written, for a file that carries only
  /// them (the whole-file secret of GitHub): the last line of each name
  /// present, in file order, each ended by `\n`. No comment, no blank line,
  /// no BOM; a value is never written again, so a loader reads it as it
  /// reads the `.env` (quotes decide what `$` means to some of them).
  String linesFor(Iterable<String> names) {
    final wanted = names.toSet();
    final last = <String, int>{};
    for (var i = 0; i < _lines.length; i++) {
      final name = _lines[i].name;
      if (name != null && wanted.contains(name)) last[name] = i;
    }
    final keep = last.values.toList()..sort();
    return keep.map((i) => '${_lines[i].text}\n').join();
  }

  /// The names written more than once.
  Set<String> get duplicateNames {
    final seen = <String>{};
    final twice = <String>{};
    for (final l in _lines) {
      final n = l.name;
      if (n != null && !seen.add(n)) twice.add(n);
    }
    return twice;
  }

  /// The line ending the file uses: its first CRLF, CR or LF, `\n` when it
  /// has none.
  String get _eol {
    for (final l in _lines) {
      if (l.eol == '\n' || l.eol == '\r\n' || l.eol == '\r') return l.eol;
    }
    return '\n';
  }

  /// The file's text with line [at] written as [text].
  String _textWith(int at, String text) {
    final out = StringBuffer(_bom ? '\uFEFF' : '');
    for (var i = 0; i < _lines.length; i++) {
      out
        ..write(i == at ? text : _lines[i].text)
        ..write(_lines[i].eol);
    }
    return out.toString();
  }

  /// The file's text with [line] added at the end.
  String _textPlus(String line, String eol) {
    final open = _lines.isNotEmpty && _lines.last.eol.isEmpty;
    return '${serialize()}${open ? eol : ''}$line$eol';
  }

  /// [name] set to [value]: its last line changes in place; a new name
  /// goes at the end. The value is written in the plainest form node reads
  /// back as [value], every other variable as it was; a line node would
  /// read otherwise is written again as `NAME=value`. Only a value no form
  /// carries (every kind of quote with a `#`, a CR with a written `\n`) is
  /// written in double quotes all the same.
  ProjectEnvFile withValue(String name, String value) {
    var at = -1;
    for (var i = _lines.length - 1; i >= 0 && at < 0; i--) {
      if (_lines[i].name == name) at = i;
    }
    final want = <(String, String)>[
      for (var i = 0; i < _lines.length; i++)
        if (_lines[i].name case final n?)
          (n, i == at ? value : _lines[i].value!),
      if (at < 0) (name, value),
    ];
    final eol = _eol;
    final line = at < 0 ? null : _lines[at];
    final export = line != null && line.exported ? 'export ' : '';
    final candidates = <String>{
      if (line != null)
        for (final w in _forms(value, eol, glued: line.suffix.startsWith('#')))
          '${line.head}$w${line.suffix}',
      for (final w in _forms(value, eol, glued: false)) '$export$name=$w',
    };
    String fileWith(String text) =>
        at < 0 ? _textPlus(text, eol) : _textWith(at, text);
    for (final text in candidates) {
      final next = ProjectEnvFile.parse(fileWith(text));
      if (next._reads(want)) return next;
    }
    return ProjectEnvFile.parse(
      fileWith('$export$name=${_doubleQuoted(value)}'),
    );
  }

  bool _reads(List<(String, String)> want) {
    final got = entries;
    if (got.length != want.length) return false;
    for (var i = 0; i < got.length; i++) {
      if (got[i].name != want[i].$1 || got[i].value != want[i].$2) {
        return false;
      }
    }
    return true;
  }

  /// The file without any line of [name], read again: a line gone may
  /// change what node reads around it.
  ProjectEnvFile without(String name) {
    final out = StringBuffer(_bom ? '\uFEFF' : '');
    for (final l in _lines) {
      if (l.name == name) continue;
      out
        ..write(l.text)
        ..write(l.eol);
    }
    return ProjectEnvFile.parse(out.toString());
  }

  String serialize() {
    final out = StringBuffer(_bom ? '\uFEFF' : '');
    for (final l in _lines) {
      out
        ..write(l.text)
        ..write(l.eol);
    }
    return out.toString();
  }
}
