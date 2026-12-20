// Writing the vault's text (F6 spec §4.6). Pure Dart (D20).
//
// Frontmatter is written the way Obsidian's own YAML library writes it
// (`yaml.stringify(…, {nullStr: "", lineWidth: 0})`, read in the 1.14.4
// bundle): when Obsidian re-serialises a note's properties — after a link
// in them is updated, or a property is edited — nothing changes. Where the
// spec's prudent rule quotes more than the library would (a leading `-`,
// `?` or `:`, YAML 1.1 booleans, document markers), the content
// fingerprint (§8.2) absorbs the difference.
//
// Body text is neutralised: whatever a model or a page wrote, Obsidian
// shows it as written and never runs it — no HTML, no Templater `<%`, no
// code spans, no Dataview, no links but http(s).

/// The YAML scalar for [value]: a string plain where the library would leave
/// it plain (and the prudent rule agrees), otherwise quoted as the library
/// quotes it; an int or a double as JavaScript prints it (`140.0` → `140`);
/// a bool; a [DateTime] as its wall-clock date and time to the second.
String yamlValue(Object? value) {
  if (value == null) return '';
  if (value is bool) return value ? 'true' : 'false';
  if (value is int) return value.toString();
  if (value is double) return _jsNumber(value);
  if (value is DateTime) return isoLocalDateTime(value);
  if (value is String) return _yamlString(value);
  throw ArgumentError.value(
    value,
    'value',
    'not a YAML scalar the vault writes',
  );
}

String _jsNumber(double v) {
  if (v.isNaN) return '.nan';
  if (v.isInfinite) return v > 0 ? '.inf' : '-.inf';
  if (v == v.truncateToDouble() && v.abs() < 1e21) {
    final s = v.toStringAsFixed(0);
    return s == '-0' ? '0' : s;
  }
  return v.toString();
}

String _two(int n) => n.toString().padLeft(2, '0');
String _four(int n) => n.toString().padLeft(4, '0');

/// `2026-10-11T18:12:53`: [t]'s fields, no time zone (Obsidian's
/// `datetime` property).
String isoLocalDateTime(DateTime t) =>
    '${isoDate(t)}T${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// `2026-10-13`: [t]'s year, month and day (Obsidian's `date` property).
String isoDate(DateTime t) =>
    '${_four(t.year)}-${_two(t.month)}-${_two(t.day)}';

// The library's own test for a plain scalar (stringifyString.ts,
// plainString), and the spec's prudent first characters on top of it.
final RegExp _libraryNotPlain = RegExp(
  r'''^[\n\t ,[\]{}#&*!|>'"%@`]|^[?-]$|^[?-][ \t]|[\n:][ \t]|[ \t]\n|[\n\t ]#|[\n\t :]$''',
);
final RegExp _prudentFirst = RegExp(r'^[-?:]');
final RegExp _documentMarker = RegExp(r'^(%|---|\.\.\.)');

// What a YAML reader could take for another type: the 1.2 core schema the
// library uses, plus the 1.1 booleans and nulls other readers still apply.
final List<RegExp> _otherTypes = [
  RegExp(r'^(?:~|[Nn]ull|NULL)?$'),
  RegExp(r'^(?:[Tt]rue|TRUE|[Ff]alse|FALSE)$'),
  RegExp(r'^(?:y|Y|yes|Yes|YES|n|N|no|No|NO|on|On|ON|off|Off|OFF)$'),
  RegExp(r'^0o[0-7]+$'),
  RegExp(r'^[-+]?[0-9]+$'),
  RegExp(r'^0x[0-9a-fA-F]+$'),
  RegExp(r'^[-+]?\.(?:inf|Inf|INF)$|^\.(?:nan|NaN|NAN)$'),
  RegExp(r'^[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)[eE][-+]?[0-9]+$'),
  RegExp(r'^[-+]?(?:\.[0-9]+|[0-9]+\.[0-9]*)$'),
];

/// A character (a rune) the vault never leaves raw in YAML: C0 (tab and
/// newline included), DEL, C1, the line and paragraph separators, the BOM
/// and an unpaired surrogate.
bool _needsEscape(int rune) =>
    rune < 0x20 ||
    (rune >= 0x7F && rune <= 0x9F) ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune == 0xFEFF ||
    (rune >= 0xD800 && rune <= 0xDFFF);

String _yamlString(String s) {
  // By rune: a well-formed surrogate pair is one character, not two
  // surrogates.
  final escapes = s.runes.any(_needsEscape);
  final plain =
      s.isNotEmpty &&
      !escapes &&
      !_libraryNotPlain.hasMatch(s) &&
      !_prudentFirst.hasMatch(s) &&
      !_documentMarker.hasMatch(s) &&
      !_otherTypes.any((t) => t.hasMatch(s));
  if (plain) return s;
  // The library's quotedString: single quotes when there is a double quote
  // and no single one, and nothing that needs an escape.
  if (!escapes && s.contains('"') && !s.contains("'")) return "'$s'";
  return _doubleQuoted(s);
}

String _doubleQuoted(String s) {
  final buf = StringBuffer('"');
  for (final unit in s.runes) {
    switch (unit) {
      case 0x22:
        buf.write(r'\"');
      case 0x5C:
        buf.write(r'\\');
      case 0x00:
        buf.write(r'\0');
      case 0x07:
        buf.write(r'\a');
      case 0x08:
        buf.write(r'\b');
      case 0x09:
        buf.write(r'\t');
      case 0x0A:
        buf.write(r'\n');
      case 0x0B:
        buf.write(r'\v');
      case 0x0C:
        buf.write(r'\f');
      case 0x0D:
        buf.write(r'\r');
      case 0x1B:
        buf.write(r'\e');
      default:
        if (unit < 0x20) {
          buf.write('\\x${unit.toRadixString(16).padLeft(2, '0')}');
        } else if (_needsEscape(unit)) {
          final hex = unit.toRadixString(16).toUpperCase().padLeft(4, '0');
          buf.write('\\u$hex');
        } else {
          buf.writeCharCode(unit);
        }
    }
  }
  buf.write('"');
  return buf.toString();
}

final RegExp _propertyKey = RegExp(r'^[a-z_][a-z0-9_]*$');

/// A note's frontmatter: `---`, one `key: value` per entry in [properties]'
/// order (null values left out), lists as blocks (`  - item`, `[]` when
/// empty), `---`. Keys come from the code: lower case, digits and `_`.
String frontmatter(Map<String, Object?> properties) {
  final buf = StringBuffer('---\n');
  properties.forEach((key, value) {
    if (!_propertyKey.hasMatch(key)) {
      throw ArgumentError.value(key, 'key', 'not a vault property name');
    }
    if (value == null) return;
    if (value is List) {
      if (value.isEmpty) {
        buf.writeln('$key: []');
        return;
      }
      buf.writeln('$key:');
      for (final item in value) {
        buf.writeln(item == null ? '  -' : '  - ${yamlValue(item)}');
      }
      return;
    }
    buf.writeln('$key: ${yamlValue(value)}');
  });
  buf.write('---\n');
  return buf.toString();
}

// ── Markdown ────────────────────────────────────────────────────────────

const String _escapedInMarkdown = r'\`*_[]#|=^~${}@';
final RegExp _uriScheme = RegExp(
  r'(?<![A-Za-z0-9+.\-])([A-Za-z][A-Za-z0-9+.\-]*):(?=\S)',
);
final RegExp _embeddedUri = RegExp(
  r'(?<![A-Za-z0-9+.\-])([A-Za-z][A-Za-z0-9+.\-]*):(?=//)',
);

// An http(s) URL, kept whole so its link works: Obsidian shows escapes
// inside an autolink as backslashes and puts them in the href (checked in
// 1.14.4). Only characters that cannot leave the link or start anything
// that runs: no space, `<`, `>`, backtick, `[`, `]`, `|`, `{`, `}`, `$`,
// `\`, `^`, quotes or non-ASCII; a `%%` ends it too.
final RegExp _httpUrl = RegExp(
  r"(?<![A-Za-z0-9+.\-])https?://[A-Za-z0-9\-._~:/?#@!&'()*+,;=%]+",
  caseSensitive: false,
);
final RegExp _orderedMarker = RegExp(r'^([0-9]{1,9})([.)])');

/// [text] as one line of Markdown that Obsidian shows as written and never
/// runs (§4.6): NUL and the other controls dropped, line breaks and tabs →
/// a space, the ends trimmed; `&`, `<`, `>` as entities (no HTML, no
/// Templater `<%`); a backslash before ``\ ` * _ [ ] # | = ^ ~ $ { } @``
/// (no code span, so no Dataview `$=`, no `{{`, no tags, links, embeds or
/// e-mail links) and before each `%` of a `%%` (no comments); `<scheme>\:`
/// for every URI scheme but http and https; a leading list, rule or
/// numbered marker escaped. An http(s) URL is kept whole, with `&` as
/// `&amp;` and any other `<scheme>://` inside it neutralised.
String mdText(String text) {
  final flat = StringBuffer();
  for (final rune in text.replaceAll('\r\n', '\n').runes) {
    if (rune == 0x0A ||
        rune == 0x0D ||
        rune == 0x09 ||
        rune == 0x2028 ||
        rune == 0x2029) {
      flat.write(' ');
    } else if (rune < 0x20 || (rune >= 0x7F && rune <= 0x9F)) {
      continue;
    } else {
      flat.writeCharCode(rune);
    }
  }
  final s = flat.toString().trim();
  final out = StringBuffer();
  var last = 0;
  for (final m in _httpUrl.allMatches(s)) {
    if (m.start < last) continue;
    var url = m[0]!;
    final comment = url.indexOf('%%');
    if (comment >= 0) url = url.substring(0, comment);
    out.write(_escapeProse(s.substring(last, m.start)));
    out.write(_escapeUrl(url));
    last = m.start + url.length;
  }
  out.write(_escapeProse(s.substring(last)));
  var result = out.toString();
  if (result.startsWith('-') || result.startsWith('+')) {
    result = '\\$result';
  }
  return result.replaceFirstMapped(_orderedMarker, (m) => '${m[1]}\\${m[2]}');
}

String _escapeProse(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    switch (c) {
      case '&':
        out.write('&amp;');
      case '<':
        out.write('&lt;');
      case '>':
        out.write('&gt;');
      case '%':
        final pair =
            (i > 0 && s[i - 1] == '%') || (i + 1 < s.length && s[i + 1] == '%');
        out.write(pair ? r'\%' : '%');
      default:
        if (_escapedInMarkdown.contains(c)) out.write('\\');
        out.write(c);
    }
  }
  return out.toString().replaceAllMapped(_uriScheme, (m) {
    final lower = m[1]!.toLowerCase();
    if (lower == 'http' || lower == 'https') return m[0]!;
    return '${m[1]}\\:';
  });
}

String _escapeUrl(String url) {
  final scheme = url.indexOf(':');
  final head = url.substring(0, scheme + 1);
  final rest = url
      .substring(scheme + 1)
      .replaceAll('&', '&amp;')
      .replaceAllMapped(_embeddedUri, (m) {
        final lower = m[1]!.toLowerCase();
        if (lower == 'http' || lower == 'https') return m[0]!;
        return '${m[1]}\\:';
      });
  return '$head$rest';
}

// ── Italian formatting ──────────────────────────────────────────────────

/// [value] the Italian way: decimal comma, a dot every three digits, at most
/// [decimals] decimals and no trailing zeros (`88,9`, `846.990`, `140`).
String itNumber(num value, {int decimals = 1}) {
  var s = value is int
      ? value.toString()
      : value.toDouble().toStringAsFixed(decimals);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  var negative = s.startsWith('-');
  if (negative) s = s.substring(1);
  final dot = s.indexOf('.');
  final whole = dot < 0 ? s : s.substring(0, dot);
  final fraction = dot < 0 ? '' : s.substring(dot + 1);
  if (whole == '0' && fraction.isEmpty) negative = false;
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write('.');
    grouped.write(whole[i]);
  }
  return '${negative ? '-' : ''}$grouped${fraction.isEmpty ? '' : ',$fraction'}';
}

/// A duration to the second: `18 min 11 s`, `42 s`, `1 h 5 min` (no
/// seconds past an hour), never a zero part but `0 s`.
String itDuration(Duration d) {
  final total = (d.inMilliseconds + 500) ~/ 1000;
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  if (h > 0) return m > 0 ? '$h h $m min' : '$h h';
  if (m > 0) return s > 0 ? '$m min $s s' : '$m min';
  return '$s s';
}

const List<String> _shortMonths = [
  'gen', 'feb', 'mar', 'apr', 'mag', 'giu', //
  'lug', 'ago', 'set', 'ott', 'nov', 'dic',
];
const List<String> _longMonths = [
  'gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno', //
  'luglio', 'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre',
];
const List<String> _weekdays = [
  'lunedì',
  'martedì',
  'mercoledì',
  'giovedì',
  'venerdì',
  'sabato',
  'domenica',
];

/// `11 ott`: never `11/10`, which an English interface reads as 10 November.
String itDayMonth(DateTime t) => '${t.day} ${_shortMonths[t.month - 1]}';

/// `11 ott 2026`.
String itDayMonthYear(DateTime t) => '${itDayMonth(t)} ${t.year}';

/// `18:12`.
String itTime(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// `11 ott 18:12`: the text of a link to a run (§3.4).
String itDayMonthTime(DateTime t) => '${itDayMonth(t)} ${itTime(t)}';

/// `28 ottobre`: a day of the year being read, in a sentence.
String itDayLongMonth(DateTime t) => '${t.day} ${_longMonths[t.month - 1]}';

/// `martedì 13 ottobre 2026`: the first words of a day's recap.
String itLongDate(DateTime t) =>
    '${_weekdays[t.weekday - 1]} ${t.day} ${_longMonths[t.month - 1]} ${t.year}';
