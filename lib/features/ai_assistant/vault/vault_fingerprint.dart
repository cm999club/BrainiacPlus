import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'vault_yaml_reader.dart';

// The three fingerprints of a vault file (F6 spec §8.2, D4). Pure Dart
// (D20).
//
// Obsidian rewrites what the app wrote without anyone changing it: it
// re-serialises a `.base` and a `.canvas` in its own format when a view
// closes, and when it updates a link after a rename it shortens the link,
// changes its text when that was the old name, and re-serialises the whole
// frontmatter (§1.4). None of that makes a note the user's. So a file has
// three fingerprints, all SHA-256 (D19):
// - `raw`, of the bytes: «identical», nothing to write;
// - `content`, of what the file means — a note's frontmatter read back
//   and put in a canonical order, its body; a `.base`'s tree; a
//   `.canvas`'s JSON with sorted keys: «the same meaning», a
//   re-serialisation is no change. The comments of a frontmatter or a
//   `.base`, which the tree drops, count in order, and so do the blanks at
//   the end of a line of the body (two spaces are a line break): the app
//   writes neither, Obsidian adds neither, so only the user does;
// - `own`, of `content` with every `[[…]]` reduced to `[[]]`, target and
//   text, and every Markdown link to a note of the vault to `[]()`, in a
//   note and in a canvas's texts and labels: «still the app's», a link
//   Obsidian updated after a rename is no change.
// A file the reader cannot read back has `content = own = raw`: any byte
// changed makes it the user's, the prudent choice.
//
// What `own` reduces has changed once, so the manifest says which version
// computed its fingerprints ([vaultFingerprintVersion]); the writer brings
// an older manifest's to this one before it compares anything.

/// The three fingerprints of one file, as lowercase hexadecimal SHA-256.
class VaultFingerprints {
  const VaultFingerprints({
    required this.raw,
    required this.content,
    required this.own,
  });

  final String raw;
  final String content;
  final String own;

  /// Whether only the bytes were fingerprinted: the file could not be read
  /// back, or is of no kind the vault reads.
  bool get bytesOnly => content == raw && own == raw;

  @override
  bool operator ==(Object other) =>
      other is VaultFingerprints &&
      other.raw == raw &&
      other.content == content &&
      other.own == own;

  @override
  int get hashCode => Object.hash(raw, content, own);

  @override
  String toString() =>
      'VaultFingerprints(raw: ${raw.substring(0, 8)}, '
      'content: ${content.substring(0, 8)}, own: ${own.substring(0, 8)})';
}

/// The version of the fingerprints this build computes, recorded in the
/// manifest (§8.1): 1, the F6 as shipped — `own` reduces only `[[…]]`; 2 —
/// `own` also reduces a Markdown link to a note of the vault (§19.2).
/// `raw` and `content` are the same in both.
const int vaultFingerprintVersion = 2;

/// SHA-256 of [bytes], as lowercase hexadecimal.
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// The fingerprints of [text], written as UTF-8, at [path].
VaultFingerprints fingerprintText(String path, String text) =>
    fingerprintBytes(path, utf8.encode(text));

/// The fingerprints of the file at [path] (its extension says how it is
/// read) with [bytes] in it, as [version] computes them — an older one only
/// to recognise what an older build recorded. Never throws: what does not
/// read back is fingerprinted by its bytes alone.
VaultFingerprints fingerprintBytes(
  String path,
  List<int> bytes, {
  int version = vaultFingerprintVersion,
}) {
  final raw = sha256Hex(bytes);
  final lower = path.toLowerCase();
  final unlinked = version < 2 ? _wikilinksUnlinked : _unlinked;
  final forms = lower.endsWith('.md')
      ? _readOr(bytes, (text) => _noteForms(text, unlinked))
      : lower.endsWith('.base')
      ? _readOr(bytes, _baseForms)
      : lower.endsWith('.canvas')
      ? _readOr(bytes, (text) => _canvasForms(text, unlinked))
      : null;
  if (forms == null) {
    return VaultFingerprints(raw: raw, content: raw, own: raw);
  }
  final (content, own) = forms;
  return VaultFingerprints(
    raw: raw,
    content: sha256Hex(utf8.encode(content)),
    own: sha256Hex(utf8.encode(own)),
  );
}

/// The canonical forms of `content` and `own`, or null when the file does
/// not read back.
(String, String)? _readOr(
  List<int> bytes,
  (String, String) Function(String text) read,
) {
  try {
    final text = utf8.decode(bytes).replaceAll('\r\n', '\n');
    return read(text);
  } catch (_) {
    // Malformed UTF-8, YAML outside the subset, JSON that does not parse:
    // the bytes are all there is to compare.
    return null;
  }
}

/// A wikilink or an embed's link: `[[`, anything but a line break, the
/// first `]]`. An escaped `\[\[` is not one.
final RegExp _wikilink = RegExp(r'\[\[[^\n]*?\]\]');

/// A Markdown link: an unescaped `[`, its text (escapes, nothing that
/// opens or closes a bracket, no line break), `](`, a target — between
/// `<` `>`, or without blanks and with its parentheses balanced — `)`.
final RegExp _markdownLink = RegExp(
  r'(?<!\\)\[(?:\\.|[^\[\]\\\n])*\]'
  r'\((<[^<>\n]*>|(?:[^()\s<>]|\([^()\s<>]*\))*)\)',
);

/// A target with a scheme (`https:`, `file:`): outside the vault.
final RegExp _scheme = RegExp(r'^<?[A-Za-z][A-Za-z0-9+.\-]*:');

/// [s] with every wikilink reduced to `[[]]` and every Markdown link to a
/// note of the vault — the fallback of `vaultLink` for a name no wikilink
/// can carry, which Obsidian updates after a rename just the same — to
/// `[]()`. A link to the web or to a file outside the vault stays:
/// Obsidian never rewrites it.
String _unlinked(String s) => _wikilinksUnlinked(s).replaceAllMapped(
  _markdownLink,
  (m) => _scheme.hasMatch(m[1]!) ? m[0]! : '[]()',
);

/// [s] with every wikilink reduced to `[[]]`, and nothing else: the `own`
/// of version 1.
String _wikilinksUnlinked(String s) => s.replaceAll(_wikilink, '[[]]');

(String, String) _noteForms(String text, String Function(String) unlinked) {
  final comments = <String>[];
  final props = readFrontmatter(text, comments: comments);
  final body = props == null ? text : _afterFrontmatter(text);
  String form(Object? frontmatter, String body, List<String> comments) =>
      _withComments(
        _canonical({'frontmatter': frontmatter, 'body': body}),
        comments,
      );
  return (
    form(props, body, comments),
    form(_mapStrings(props, unlinked), unlinked(body), [
      for (final c in comments) unlinked(c),
    ]),
  );
}

/// [form] followed by [comments], when there are any, on a line of their
/// own (a canonical form has no line break): a file without comments keeps
/// the fingerprints it always had.
String _withComments(String form, List<String> comments) =>
    comments.isEmpty ? form : '$form\n${_canonical(comments)}';

/// [text] after its frontmatter's closing `---` line.
String _afterFrontmatter(String text) {
  final rest = text.substring(4);
  if (rest.startsWith('---') && (rest.length == 3 || rest[3] == '\n')) {
    return rest.length == 3 ? '' : rest.substring(4);
  }
  final close = RegExp(r'\n---(\n|$)').firstMatch(rest)!;
  return rest.substring(close.end);
}

(String, String) _baseForms(String text) {
  final comments = <String>[];
  final tree = readYamlSubset(text, comments: comments);
  final form = _withComments(_canonical(tree), comments);
  return (form, form);
}

(String, String) _canvasForms(String text, String Function(String) unlinked) {
  final json = jsonDecode(text);
  if (json is! Map) throw const FormatException('a canvas is a JSON object');
  return (_canonical(json), _canonical(_canvasUnlinked(json, unlinked)));
}

/// [json] with the links in every node's `text` and every group's `label`
/// reduced by [unlinked]: what Obsidian rewrites after a rename.
Object? _canvasUnlinked(
  Map<dynamic, dynamic> json,
  String Function(String) unlinked,
) => {
  for (final MapEntry(:key, :value) in json.entries)
    key: key == 'nodes' && value is List
        ? [
            for (final node in value)
              node is Map
                  ? {
                      for (final MapEntry(key: k, value: v) in node.entries)
                        k: (k == 'text' || k == 'label') && v is String
                            ? unlinked(v)
                            : v,
                    }
                  : node,
          ]
        : value,
};

/// [value] with [f] applied to every string inside it.
Object? _mapStrings(Object? value, String Function(String) f) =>
    switch (value) {
      final String s => f(s),
      final List<Object?> list => [for (final v in list) _mapStrings(v, f)],
      final Map<Object?, Object?> map => {
        for (final MapEntry(:key, :value) in map.entries)
          key: _mapStrings(value, f),
      },
      _ => value,
    };

/// One canonical text for a tree of maps, lists and scalars: map keys
/// sorted, numbers as JavaScript has them (an integral double is an
/// integer), strings JSON-escaped, so two readings of the same meaning
/// give the same bytes.
String _canonical(Object? value) {
  final out = StringBuffer();
  void write(Object? v) {
    switch (v) {
      case null:
        out.write('null');
      case final bool b:
        out.write(b ? 'true' : 'false');
      case final num n:
        out.write(_number(n));
      case final String s:
        out.write(jsonEncode(s));
      case final List<Object?> list:
        out.write('[');
        for (var i = 0; i < list.length; i++) {
          if (i > 0) out.write(',');
          write(list[i]);
        }
        out.write(']');
      case final Map<Object?, Object?> map:
        final keys = map.keys.map((k) => '$k').toList()..sort();
        final byKey = {for (final e in map.entries) '${e.key}': e.value};
        out.write('{');
        for (var i = 0; i < keys.length; i++) {
          if (i > 0) out.write(',');
          out.write('${jsonEncode(keys[i])}:');
          write(byKey[keys[i]]);
        }
        out.write('}');
      default:
        throw FormatException('not a value a vault file holds: $v');
    }
  }

  write(value);
  return out.toString();
}

String _number(num n) {
  if (n is int) return '$n';
  final d = n.toDouble();
  if (d.isNaN) return 'NaN';
  if (d.isInfinite) return d > 0 ? 'Infinity' : '-Infinity';
  if (d == d.truncateToDouble() && d.abs() < 1e21) {
    return d.toStringAsFixed(0).replaceFirst(RegExp(r'^-0$'), '0');
  }
  return '$d';
}
