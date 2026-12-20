/// The cloud engines' keys never reach the model (spec
/// 2026-11-20-cloud-engine-keys, §6.4): agents always see and edit the
/// `.env` files (the user's decision of 2026-11-21), so what they read is
/// filtered instead of refused.
///
/// - [CloudKeyScrubber] replaces, in every tool result, the values of the
///   four key variables of the project's `.env` (every line, duplicates
///   too) with `[valore nascosto: NOME]`, and the value of any `NOME=…`
///   line of the four names, whatever file or command printed it (a nested
///   `.env`, `.env.local`, `printenv`). The other variables reach the model
///   as they are.
/// - [hideCloudKeys] does the same for a text that comes from outside a
///   tool: a file attached to the chat goes into the prompt.
/// - [restoreEnvPlaceholders] turns the placeholders an agent copied back
///   into the real values when it rewrites a `.env`, from that same file
///   only: rewriting it never destroys the key it could not see, and a
///   key never travels into another file (`.env.production` is often
///   committed).
library;

import 'dart:io';

import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/cloud/project_env_file.dart';
import '../../../core/services/cloud/project_env_store.dart';
import '../../../core/services/env_vault/age_cli.dart' show hideAgeSecretKeys;
import '../vault/vault_privacy.dart' show secretPlaceholder;

/// What the model reads in place of the value of [name]. When the `.env`
/// holds more than one value of [name], [n] says which, by its order in the
/// file: each line of a doubled name keeps its own key when an agent
/// writes the file back (review of e788f740,
/// evr5-fuzz-rewrite-overwrites-earlier-duplicate-key).
String hiddenValue(String name, [int? n]) =>
    n == null ? '[valore nascosto: $name]' : '[valore nascosto: $name ($n)]';

final RegExp _hiddenValue = RegExp(
  r'\[valore nascosto: ([A-Za-z0-9_.-]+)(?: \(([0-9]+)\))?\]',
);

/// The values of [name] in [env], trimmed (what a scrubber hides), each
/// once, in file order.
List<String> _distinctValues(ProjectEnvFile env, String name) => [
  ...{
    for (final e in env.entries)
      if (e.name == name) e.value.trim(),
  },
];

final RegExp _assignment = RegExp(
  r'^(\s*(?:export\s+)?)([A-Za-z_][A-Za-z0-9_.-]*)(\s*=)(.*)$',
);

/// Whether [value] looks like a real cloud key and not a dummy such as
/// `lm-studio`, `changeme` or `your-openai-key-here`: no spaces, and either
/// a `sk-`/`AIza` prefix with at least 30 characters, or at least 32
/// characters with a letter and a digit.
bool looksLikeCloudKey(String value) {
  if (value.isEmpty || value.contains(RegExp(r'\s'))) return false;
  if ((value.startsWith('sk-') || value.startsWith('AIza')) &&
      value.length >= 30) {
    return true;
  }
  return value.length >= 32 &&
      value.contains(RegExp(r'[A-Za-z]')) &&
      value.contains(RegExp(r'[0-9]'));
}

/// Hides the values of the cloud keys of one project's `.env`.
class CloudKeyScrubber {
  /// With [realKeysOnly] only the values that pass [looksLikeCloudKey] are
  /// hidden (text the person wrote, the prompt); without it, every value of
  /// [minValueLength] characters or more (tool results, attachments).
  CloudKeyScrubber(this.workspaceRoot, {this.realKeysOnly = false});

  final bool realKeysOnly;

  /// Shorter values are not searched in a text: they would hide ordinary
  /// words, and no key is that short.
  static const int minValueLength = 8;

  final String workspaceRoot;

  DateTime? _modified;
  int? _size;

  /// Value → its placeholder, longest value first.
  List<(String, String)> _secrets = const [];

  /// [text] with every key value replaced by [hiddenValue].
  String scrub(String text) {
    final out = hideValues(text);
    // And the age key of the encrypted .env copy, wherever it shows (spec
    // 2026-11-23-env-github, §6.8).
    return hideAgeSecretKeys(hideKeyAssignments(out));
  }

  /// Only the values of the project's `.env`, by the rule of this scrubber;
  /// no `NOME=…` line rule.
  String hideValues(String text) {
    _refresh();
    var out = text;
    for (final (value, placeholder) in _secrets) {
      if (out.contains(value)) out = out.replaceAll(value, placeholder);
    }
    return out;
  }

  void _refresh() {
    final stat = projectEnvFile(workspaceRoot).statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      _modified = null;
      _size = null;
      _secrets = const [];
      return;
    }
    if (stat.modified == _modified && stat.size == _size) return;
    _modified = stat.modified;
    _size = stat.size;
    final env = readProjectEnvSync(workspaceRoot);
    // Every line, not the last one only: a duplicate's earlier value is a
    // key too, with its own number.
    final found = <(String, String)>[];
    for (final name in kCloudKeyEnvVars) {
      final values = _distinctValues(env, name);
      for (var i = 0; i < values.length; i++) {
        final placeholder = values.length > 1
            ? hiddenValue(name, i + 1)
            : hiddenValue(name);
        for (final value in {values[i], ..._withoutStrayQuote(values[i])}) {
          if (realKeysOnly
              ? looksLikeCloudKey(value)
              : value.length >= minValueLength) {
            found.add((value, placeholder));
          }
        }
      }
    }
    _secrets = found..sort((a, b) => b.$1.length.compareTo(a.$1.length));
  }
}

/// The key in a value node reads with a quote that never closed, or with a
/// closing quote and none before it (`"sk-…`, `sk-…"`): the key without
/// that quote, which the person meant and copied elsewhere (review of
/// cbfefde6, evr4-open-quote-on-key-line-destroyed).
Iterable<String> _withoutStrayQuote(String value) sync* {
  if (value.length < 2) return;
  const quotes = '"\'`';
  final first = value[0], last = value[value.length - 1];
  final opens = quotes.contains(first), closes = quotes.contains(last);
  final paired = opens && closes && first == last;
  if (opens && !paired) yield value.substring(1).trim();
  if (closes && !paired) yield value.substring(0, value.length - 1).trim();
}

/// Only the `.env` values that pass [looksLikeCloudKey], no line rule: for
/// the text the person wrote and the prompt.
String hideCloudKeyValues(String text, {required String projectPath}) =>
    CloudKeyScrubber(projectPath, realKeysOnly: true).hideValues(text);

/// [text] as the model may read it when it comes from outside a tool (a
/// file attached to the chat): the values of [projectPath]'s cloud keys
/// hidden wherever they appear, and every `NOME=…` line of the four names.
/// Without a project, the lines only.
String hideCloudKeys(String text, {String? projectPath}) => projectPath == null
    ? hideAgeSecretKeys(hideKeyAssignments(text))
    : CloudKeyScrubber(projectPath).scrub(text);

/// One of the four names, anywhere: where it starts an assignment is
/// judged around it ([hideKeyAssignments]).
final RegExp _cloudKeyName = RegExp(kCloudKeyEnvVars.join('|'));

/// JavaScript's `\s`, the spaces node dotenv's LINE skips (line ends
/// included).
bool _isJsSpace(int c) =>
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

/// A space inside a line, as node reads one: a no-break space or a BOM
/// before the name or around `=` is a space to it (review of 31e8935a,
/// cks-2), not only a blank or a tab.
bool _isBlank(int c) => _isJsSpace(c) && !_isLineEnd(c);

/// `[A-Za-z0-9_.-]`: a name that goes on (`ANTHROPIC_API_KEY_OLD`) or a
/// longer one ending in a cloud name (`MY_OPENAI_API_KEY`) is not ours.
bool _isNameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x2E ||
    c == 0x2D;

bool _isLineEnd(int c) => c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;

/// What Dart's `trimRight` takes off: its whitespace inside a line.
bool _isTrimmed(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// What a value already hidden carries.
const String _marker = '[valore nascosto:';

/// Whether the value at [i] (its last character at [last]) starts with a
/// placeholder: after its opening quote, if any, and the spaces after it.
bool _startsHidden(String s, int i, int last) {
  var j = i;
  final c = s.codeUnitAt(j);
  if (c == 0x22 || c == 0x27 || c == 0x60) j++;
  while (j <= last && _isBlank(s.codeUnitAt(j))) {
    j++;
  }
  return s.startsWith(_marker, j);
}

/// Whether [i] is where a line of a `.env` may begin in [s]: the start of
/// the text or of a line, or right after what grep puts before a line it
/// prints: `path:12: ` (the agent's grep), `path:12:`, `path:`, `12:`, a
/// context line's `path-12-` (review of e788f740,
/// evr5-fuzz-grep-lines-skip-key-assignment-rule).
bool _lineMayStart(String s, int i) {
  if (i == 0 || _isLineEnd(s.codeUnitAt(i - 1))) return true;
  final c = s.codeUnitAt(i - 1);
  if (c == 0x3A) return true; // :
  if (c != 0x2D) return false; // -
  var k = i - 2;
  while (k >= 0 && s.codeUnitAt(k) >= 0x30 && s.codeUnitAt(k) <= 0x39) {
    k--;
  }
  return k < i - 2 && k >= 0 && s.codeUnitAt(k) == 0x2D;
}

/// Whether the name at [at] in [s] begins a `.env` line: after the start
/// of one ([_lineMayStart]), blanks, and `export` with its blanks. True at
/// a real line start, false after grep's prefix (`path:12:`, `-3-`) or
/// another `:`, null when it does not begin one.
bool? _assignmentStart(String s, int at) {
  bool atLine(int i) => i == 0 || _isLineEnd(s.codeUnitAt(i - 1));
  var i = at;
  while (i > 0 && _isBlank(s.codeUnitAt(i - 1))) {
    i--;
  }
  if (_lineMayStart(s, i)) return atLine(i);
  if (i == at || i < 6 || !s.startsWith('export', i - 6)) return null;
  var j = i - 6;
  while (j > 0 && _isBlank(s.codeUnitAt(j - 1))) {
    j--;
  }
  return _lineMayStart(s, j) ? atLine(j) : null;
}

/// [text] with the value of every `NOME=…` or `NOME: …` line of the four
/// cloud key names replaced by [hiddenValue], quoted or not, `export` or
/// not, at the start of a line or after grep's `path:N:` before it. An empty value, a
/// reference (`$VAR`, `${VAR}`) and a placeholder stay. Linear: it runs on
/// every tool result, whatever its size.
///
/// First the values node reads over more than one line (review of
/// 31e8935a, cks-2): a quoted value that opens on a later line or closes on
/// one (`NOME=` and `"chiave"` below it, `NOME="` and the key on the next
/// line), `NOME:` with the value on the next line, `NOME` with `=` on the
/// next line ([_hideSpreadAssignments]).
String hideKeyAssignments(String text) {
  if (!kCloudKeyEnvVars.any(text.contains)) return text;
  return _hideLineAssignments(_hideSpreadAssignments(text));
}

/// The one-line rule alone, for the test that holds it to its older form.
String debugHideLineAssignments(String text) => _hideLineAssignments(text);

String _hideLineAssignments(String text) {
  final out = StringBuffer();
  var copied = 0;
  // What a value needs to know about the rest of its line, found once per
  // line (review of 31e8935a, cks-4): many names on one line whose values
  // stay (`:OPENAI_API_KEY=$x` repeated) each scanned to the line end
  // again, quadratic on a long line. The values start in text order, so a
  // value that starts at or before [lineEnd] has the same line end, and
  // what [lastSolid] says from [lineFrom] holds from it.
  var lineFrom = -1;
  var lineEnd = -1;
  var lastSolid = -1;
  // The first blank or `(` at or after a value's start, inside its line:
  // values start in text order, so it only moves on.
  var nextBreak = -1;
  for (final m in _cloudKeyName.allMatches(text)) {
    if (m.start < copied) continue;
    final atLine = _assignmentStart(text, m.start);
    if (atLine == null) continue;
    var i = m.end;
    if (i < text.length && _isNameChar(text.codeUnitAt(i))) continue;
    if (i + 1 < text.length &&
        text.codeUnitAt(i) == 0x3A && // :
        _isBlank(text.codeUnitAt(i + 1))) {
      // `NOME: valore`, as node dotenv reads it: `:` right after the name,
      // then a blank (review of cbfefde6, evr4-colon-separator-key-shown).
      i++;
    } else {
      while (i < text.length && _isBlank(text.codeUnitAt(i))) {
        i++;
      }
      if (i >= text.length || text.codeUnitAt(i) != 0x3D) continue; // =
      i++;
    }
    while (i < text.length && _isBlank(text.codeUnitAt(i))) {
      i++;
    }
    if (lineFrom < 0 || i > lineEnd) {
      lineFrom = i;
      lineEnd = i;
      // node's bare value stops only at CR or LF: past a U+2028 it goes on
      // (review of 31e8935a, cks-2).
      while (lineEnd < text.length &&
          text.codeUnitAt(lineEnd) != 0x0A &&
          text.codeUnitAt(lineEnd) != 0x0D) {
        lineEnd++;
      }
      lastSolid = lineEnd - 1;
      while (lastSolid >= i && _isTrimmed(text.codeUnitAt(lastSolid))) {
        lastSolid--;
      }
    }
    final end = lineEnd;
    // The value is text[i..lastSolid], what `trimRight` leaves of the line.
    if (lastSolid < i) continue; // empty
    final first = text.codeUnitAt(i);
    if (first == 0x24 || // $
        (first == 0x22 && i < lastSolid && text.codeUnitAt(i + 1) == 0x24) ||
        // Already hidden: the value starts with a placeholder, in quotes
        // or not. One further on (a value spread over lines, hidden first)
        // does not keep this one (review of 31e8935a, cks-2).
        _startsHidden(text, i, lastSolid) ||
        // The quote that opens a value over several lines hides nothing,
        // and a rewrite would lose it (review of e788f740).
        (lastSolid == i && (first == 0x22 || first == 0x27 || first == 0x60))) {
      continue;
    }
    // An unquoted value with `(` before any blank is code, not a key
    // (`OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")`). After a `:` that
    // is not a line start (`Passo 2: OPENAI_API_KEY = la chiave`,
    // `KeyError: OPENAI_API_KEY=None nel log`, grep's `path:N:` too), one
    // with a blank before anything but a comment is prose. A key has
    // neither (review of 31e8935a, cks-5); a quoted value is hidden as
    // before.
    if (first != 0x22 && first != 0x27 && first != 0x60) {
      if (nextBreak < i) {
        nextBreak = i;
        while (nextBreak <= lastSolid) {
          final c = text.codeUnitAt(nextBreak);
          if (c == 0x28 || _isBlank(c)) break; // (
          nextBreak++;
        }
      }
      if (nextBreak <= lastSolid) {
        if (text.codeUnitAt(nextBreak) == 0x28) continue;
        if (!atLine) {
          var c = nextBreak;
          while (c < lastSolid && _isBlank(text.codeUnitAt(c))) {
            c++;
          }
          if (text.codeUnitAt(c) != 0x23) continue; // #: a comment follows
        }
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

/// The values of the four names that node dotenv reads across a line end,
/// which [_hideLineAssignments] cannot see on one line: where node's LINE
/// starts a variable at a name (after spaces that hold a line end, or at
/// the start of the text, `export` allowed), its separator (`=` after any
/// spaces, line ends included; `:` and one space, a line end included) and
/// its value: a quoted one, hidden inside its quotes up to the quote node
/// would end it at (never later), so a rewrite puts the key back between
/// them; else the bare text from the separator to `#` or CR or LF. Values
/// on the name's own line are [_hideLineAssignments]'s; values already
/// hidden, empty ones and references stay. Linear: each search for a
/// closing quote, a line end or a placeholder only moves forward.
String _hideSpreadAssignments(String text) {
  final n = text.length;
  final out = StringBuffer();
  var copied = 0;
  // Per quote: from where the last search started, and what it found (-1:
  // none up to the end).
  final searchedFrom = <int, int>{};
  final found = <int, int>{};
  int closing(int q, int open) {
    if (open + 1 < n && text.codeUnitAt(open + 1) == q) return open + 1;
    final from = searchedFrom[q];
    if (from != null && from < open) {
      final f = found[q]!;
      if (f < 0 || f > open) return f;
    }
    var k = open + 1;
    for (; k < n; k++) {
      if (text.codeUnitAt(k) != q) continue;
      if (k >= open + 2 && text.codeUnitAt(k - 1) == 0x5C) continue;
      break;
    }
    final f = k < n ? k : -1;
    searchedFrom[q] = open;
    found[q] = f;
    return f;
  }

  int skipSpaces(int i) {
    var k = i;
    while (k < n && _isJsSpace(text.codeUnitAt(k))) {
      k++;
    }
    return k;
  }

  bool lineEndIn(int from, int to) {
    for (var k = from; k < to; k++) {
      if (_isLineEnd(text.codeUnitAt(k))) return true;
    }
    return false;
  }

  // Whether the spaces before [at] reach the start of the text or hold a
  // line end: node's `^\s*`.
  bool afterLineStart(int at) {
    var i = at;
    var lineEnd = false;
    while (i > 0 && _isJsSpace(text.codeUnitAt(i - 1))) {
      i--;
      if (_isLineEnd(text.codeUnitAt(i))) lineEnd = true;
    }
    if (i == 0 || lineEnd) return true;
    if (i == at || i < 6 || !text.startsWith('export', i - 6)) return false;
    return afterLineStart(i - 6);
  }

  // Whether node's LINE may end after the closing quote at [close]: past
  // spaces, a comment, the end of the text or a line end among them. Kept
  // per quote, which skipped values share.
  final ends = <int, bool>{};
  bool endsValue(int close) => ends.putIfAbsent(close, () {
    final g = skipSpaces(close + 1);
    return g == n || text.codeUnitAt(g) == 0x23 || lineEndIn(close + 1, g);
  });

  // Per quote: the last escaped one (a backslash before it) after which
  // LINE may end, found once from the end of the text; -1: none.
  final escaped = <int, int>{};
  int escapedEnd(int q) => escaped.putIfAbsent(q, () {
    for (var k = n - 1; k > 0; k--) {
      if (text.codeUnitAt(k) == q &&
          text.codeUnitAt(k - 1) == 0x5C &&
          endsValue(k)) {
        return k;
      }
    }
    return -1;
  });

  // The next placeholder at or after a value's start: the starts only
  // grow, so the search never goes back.
  var nextMarker = -2;
  void hide(int from, int to, String name) {
    var a = from;
    while (a < to && _isJsSpace(text.codeUnitAt(a))) {
      a++;
    }
    if (a == to || a < copied) return;
    if (text.codeUnitAt(a) == 0x24) return; // $: a reference
    if (nextMarker != -1 && nextMarker < a) {
      nextMarker = text.indexOf(_marker, a);
    }
    if (nextMarker >= 0 && nextMarker < to) return; // already hidden
    // Only now, once per hidden value: skipped values that share a closing
    // quote would each walk back over the same spaces.
    var b = to;
    while (b > a && _isJsSpace(text.codeUnitAt(b - 1))) {
      b--;
    }
    out
      ..write(text.substring(copied, a))
      ..write(hiddenValue(name));
    copied = b;
  }

  // The first line end at or after a quoted value's start: the starts only
  // grow, so the search never goes back.
  var nextLineEnd = -2;

  for (final m in _cloudKeyName.allMatches(text)) {
    if (m.start < copied) continue;
    final y = m.end;
    if (y < n && _isNameChar(text.codeUnitAt(y))) continue;
    if (!afterLineStart(m.start)) continue;
    final name = m[0]!;
    final w = skipSpaces(y);
    int v;
    // Whether the separator already left the name's line.
    bool apart;
    if (w < n && text.codeUnitAt(w) == 0x3D) {
      v = w + 1;
      apart = lineEndIn(y, w);
    } else if (y + 1 < n &&
        text.codeUnitAt(y) == 0x3A &&
        _isJsSpace(text.codeUnitAt(y + 1))) {
      v = y + 2;
      apart = _isLineEnd(text.codeUnitAt(y + 1));
      // node reads CRLF as one line end.
      if (text.codeUnitAt(y + 1) == 0x0D &&
          v < n &&
          text.codeUnitAt(v) == 0x0A) {
        v++;
      }
    } else {
      continue;
    }
    // The bare text node reads from [v] when no quote does: to `#` or CR
    // or LF.
    int bareEnd() {
      var z = v;
      while (z < n) {
        final d = text.codeUnitAt(z);
        if (d == 0x23 || d == 0x0A || d == 0x0D) break;
        z++;
      }
      return z;
    }

    final open = skipSpaces(v);
    final q = open < n ? text.codeUnitAt(open) : -1;
    final quoted = q == 0x22 || q == 0x27 || q == 0x60;
    var close = quoted ? closing(q, open) : -1;
    // No quote of its kind closes it unescaped: node then tries the escaped
    // ones, the last first, and keeps the first after which LINE may end.
    if (quoted && close < 0) {
      final e = escapedEnd(q);
      if (e > open + 1) close = e;
    }
    if (close > open) {
      if (nextLineEnd != -1 && nextLineEnd < open) {
        nextLineEnd = -1;
        for (var k = open; k < n; k++) {
          if (_isLineEnd(text.codeUnitAt(k))) {
            nextLineEnd = k;
            break;
          }
        }
      }
      final crosses =
          lineEndIn(v, open) || (nextLineEnd >= 0 && nextLineEnd < close);
      // All on the name's line: [_hideLineAssignments] hides it whole.
      if (!apart && !crosses) continue;
      if (endsValue(close)) {
        // node's value: between these quotes.
        hide(open + 1, close, name);
      } else {
        // node tries the escaped quotes before it, then the bare text up to
        // CR or LF (past a U+2028): all of it, from the second character.
        final z = bareEnd();
        hide(open + 1, z > close ? z : close, name);
      }
      continue;
    }
    if (!apart || v >= n) continue;
    hide(v, bareEnd(), name);
  }
  if (copied == 0) return text;
  out.write(text.substring(copied));
  return out.toString();
}

/// The cloud key names whose placeholder [text] still carries.
Set<String> hiddenNamesIn(String text) => {
  for (final m in _hiddenValue.allMatches(text))
    if (kCloudKeyEnvVars.contains(m.group(1))) m.group(1)!,
};

/// [text], about to be written as a `.env`, with the placeholders turned
/// back into real values:
/// - `[valore nascosto: NOME]`, anywhere, becomes the value of `NOME`;
/// - the vault's [secretPlaceholder] in a `NOME=…` line becomes the value of
///   `NOME`.
///
/// Values come from [current] alone (the file being written, as it is on
/// disk): a name it does not know keeps its placeholder. A value goes back
/// trimmed, as it was hidden, so a rewrite never grows it by the spaces
/// around it.
///
/// A numbered placeholder `NOME (n)` was numbered by the scrubber after the
/// project's root `.env`, [numberedFrom] (null: [current] is that file). It
/// stands for the n-th value of `NOME` there, and it goes back only when
/// [current] holds that same value (in its own form, a stray quote
/// included); otherwise it stays a placeholder, so a key never travels from
/// the root `.env` into another file, and a rewrite of `.env.local` never
/// swaps or drops its keys (review of 31e8935a, cks-1). Plain ones take the
/// lines of [current] that no numbered placeholder stands for, one each in
/// order when the text holds one per such line, and otherwise the last of
/// them, the value node reads (review of e788f740,
/// evr5-fuzz-rewrite-overwrites-earlier-duplicate-key).
String restoreEnvPlaceholders(
  String text,
  ProjectEnvFile current, {
  ProjectEnvFile? numberedFrom,
}) {
  String? valueOf(String name) => current.valueOf(name);
  final numbering = numberedFrom ?? current;

  List<String> linesOf(String name) => [
    for (final e in current.entries)
      if (e.name == name) e.value.trim(),
  ];

  Set<String> forms(String v) => {v, ..._withoutStrayQuote(v)};

  /// The value of [current] that is [value] of the root `.env`, in the form
  /// [current] writes it; null when [current] does not hold it.
  String? sameIn(String name, String value) {
    final wanted = forms(value);
    for (final w in _distinctValues(current, name)) {
      if (forms(w).any(wanted.contains)) return w;
    }
    return null;
  }

  /// The values of [name] in [current] that a numbered placeholder stands
  /// for: the root values, in [current]'s form, when the root `.env` has
  /// more than one (a single value is shown with a plain placeholder).
  Set<String> numberedIn(String name) {
    final root = _distinctValues(numbering, name);
    if (root.length < 2) return const {};
    return {for (final v in root) ?sameIn(name, v)};
  }

  final plain = <String, int>{};
  for (final m in _hiddenValue.allMatches(text)) {
    if (m.group(2) == null) plain[m.group(1)!] = (plain[m.group(1)!] ?? 0) + 1;
  }
  final used = <String, int>{};
  final restored = text.replaceAllMapped(_hiddenValue, (m) {
    final name = m.group(1)!;
    final lines = linesOf(name);
    if (lines.isEmpty) return m.group(0)!;
    final n = m.group(2);
    if (n != null) {
      final values = _distinctValues(numbering, name);
      final i = (int.tryParse(n) ?? 0) - 1;
      if (i < 0 || i >= values.length) return m.group(0)!;
      return sameIn(name, values[i]) ?? m.group(0)!;
    }
    final taken = numberedIn(name);
    final own = [
      for (final l in lines)
        if (!taken.contains(l)) l,
    ];
    final pool = own.isEmpty ? lines : own;
    final k = used[name] = (used[name] ?? -1) + 1;
    return plain[name] == pool.length ? pool[k] : pool.last;
  });
  if (!restored.contains(secretPlaceholder)) return restored;

  final out = StringBuffer();
  var from = 0;
  while (from <= restored.length) {
    final nl = restored.indexOf('\n', from);
    final end = nl < 0 ? restored.length : nl;
    var line = restored.substring(from, end);
    final crlf = line.endsWith('\r');
    if (crlf) line = line.substring(0, line.length - 1);
    final m = _assignment.firstMatch(line);
    if (m != null && m.group(4)!.contains(secretPlaceholder)) {
      final value = valueOf(m.group(2)!);
      if (value != null) {
        line =
            '${m.group(1)}${m.group(2)}${m.group(3)}'
            '${m.group(4)!.replaceAll(secretPlaceholder, value)}';
      }
    }
    out.write(line);
    if (crlf) out.write('\r');
    if (nl < 0) break;
    out.write('\n');
    from = nl + 1;
  }
  return out.toString();
}
