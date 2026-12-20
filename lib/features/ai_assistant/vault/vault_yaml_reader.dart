// A reader for the subset of YAML the vault writes and Obsidian rewrites
// (F6 spec §4.6): block maps and block lists, nested by indentation; flow
// lists of scalars (`[a, b]`); plain, '…' and "…" scalars on one line,
// typed as the YAML 1.2 core schema types them; literal blocks (`|`, `|-`,
// `|+`, with an indentation indicator), which is how Obsidian rewrites a
// value with a line break; full-line and trailing comments. Pure Dart
// (D20). `package:yaml` is only a transitive
// dependency and `pubspec.yaml` is not touched, so this is the parser of
// the tests and of the fingerprints (§8.2).
//
// Anything outside the subset — folded blocks, anchors, tags, flow maps,
// nested flow lists, multi-line scalars, duplicate keys — is a
// FormatException, never a guess: a fingerprint then falls back to the
// bytes.

/// The frontmatter of a note, or null when [text] does not start with a
/// `---` line closed by another `---` line. Throws a [FormatException]
/// when the block is outside the subset. [comments], when given, gets the
/// block's comments ([readYamlSubset]).
Map<String, Object?>? readFrontmatter(String text, {List<String>? comments}) {
  final normal = text.replaceAll('\r\n', '\n');
  if (!normal.startsWith('---\n')) return null;
  final rest = normal.substring(4);
  if (rest.startsWith('---') && (rest.length == 3 || rest[3] == '\n')) {
    return <String, Object?>{};
  }
  final close = RegExp(r'\n---(\n|$)').firstMatch(rest);
  if (close == null) return null;
  return readYamlSubset(rest.substring(0, close.start + 1), comments: comments);
}

/// The document [source], whose root is a block map. Throws a
/// [FormatException] outside the subset. [comments], when given, gets
/// every comment of the document in order — on a line of its own or after
/// a value, from its `#` to the end of the line, white space at the end
/// dropped: the reader drops them from the tree, the user may have written
/// them (§8.2). A line of a literal block is its text, never a comment.
Map<String, Object?> readYamlSubset(String source, {List<String>? comments}) {
  final lines = <_Line>[];
  final found = <int, String>{};
  final raw = source.replaceAll('\r\n', '\n').split('\n');
  for (var i = 0; i < raw.length; i++) {
    final line = raw[i];
    var indent = 0;
    while (indent < line.length && line[indent] == ' ') {
      indent++;
    }
    final content = _trimWhite(line.substring(indent));
    if (content.startsWith('#')) found[i] = content;
    if (content.isEmpty || content.startsWith('#')) continue;
    if (line.length > indent && line[indent] == '\t') {
      throw FormatException('a tab in the indentation', source, i);
    }
    lines.add(_Line(i, indent, content));
  }
  void give() => comments?.addAll([
    for (final n in found.keys.toList()..sort()) found[n]!,
  ]);
  if (lines.isEmpty) {
    give();
    return <String, Object?>{};
  }
  // The text after the last line break is no line.
  if (raw.isNotEmpty && raw.last.isEmpty) raw.removeLast();
  final parser = _Parser(source, lines, raw, found);
  final root = parser.parseMap(lines.first.indent);
  if (parser.pos < lines.length) {
    final l = lines[parser.pos];
    throw FormatException('unexpected indentation', source, l.number);
  }
  give();
  return root;
}

/// [s] without YAML white space (spaces and tabs only: a no-break space
/// is content) at either end.
String _trimWhite(String s) {
  var start = 0, end = s.length;
  while (start < end && (s[start] == ' ' || s[start] == '\t')) {
    start++;
  }
  while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t')) {
    end--;
  }
  return s.substring(start, end);
}

class _Line {
  final int number;
  final int indent;
  final String content;
  const _Line(this.number, this.indent, this.content);
}

class _Parser {
  final String source;
  final List<_Line> lines;

  /// Every line of [source], blank and comment lines included: a literal
  /// block reads them as they are.
  final List<String> raw;

  /// The comments, by line number: the full-line ones from the start, the
  /// ones after a value as they are read; a literal block takes back its
  /// lines.
  final Map<int, String> comments;
  int pos = 0;

  _Parser(this.source, this.lines, this.raw, this.comments);

  Never _fail(String why, _Line line) =>
      throw FormatException(why, source, line.number);

  Map<String, Object?> parseMap(int indent) {
    final map = <String, Object?>{};
    while (pos < lines.length) {
      final line = lines[pos];
      if (line.indent < indent) break;
      if (line.indent > indent) _fail('unexpected indentation', line);
      if (line.content.startsWith('- ') || line.content == '-') {
        _fail('a list item where a key was expected', line);
      }
      final entry = _splitKey(line.content, line);
      pos++;
      if (map.containsKey(entry.key)) _fail('a duplicate key', line);
      map[entry.key] = entry.value.isEmpty
          ? _nested(indent, line)
          : entry.value.startsWith('|')
          ? _literal(entry.value, indent, line)
          : _scalarOrFlow(entry.value, line);
    }
    return map;
  }

  /// The value of a key with nothing after its colon: a block below it
  /// (a map more indented, or a list at the same indentation or more), or
  /// null.
  Object? _nested(int indent, _Line owner) {
    if (pos >= lines.length) return null;
    final next = lines[pos];
    final isItem = next.content.startsWith('- ') || next.content == '-';
    if (isItem && next.indent >= indent) return parseList(next.indent);
    if (next.indent > indent) return parseMap(next.indent);
    return null;
  }

  List<Object?> parseList(int indent) {
    final list = <Object?>[];
    while (pos < lines.length) {
      final line = lines[pos];
      if (line.indent < indent) break;
      if (line.indent > indent) _fail('unexpected indentation', line);
      if (!(line.content.startsWith('- ') || line.content == '-')) break;
      final rest = line.content == '-' ? '' : line.content.substring(2);
      final restTrim = _trimWhite(rest);
      final itemIndent = indent + 2 + (rest.length - restTrim.length);
      if (restTrim.isEmpty) {
        pos++;
        final next = pos < lines.length ? lines[pos] : null;
        if (next != null && next.indent > indent) {
          final isItem = next.content.startsWith('- ') || next.content == '-';
          list.add(isItem ? parseList(next.indent) : parseMap(next.indent));
        } else {
          list.add(null);
        }
      } else if (_looksLikeKey(restTrim)) {
        // `- key: value` opens a map whose keys line up after the dash.
        lines[pos] = _Line(line.number, itemIndent, restTrim);
        list.add(parseMap(itemIndent));
      } else {
        pos++;
        list.add(
          restTrim.startsWith('|')
              ? _literal(restTrim, indent, line)
              : _scalarOrFlow(restTrim, line),
        );
      }
    }
    return list;
  }

  static final _blockHeader = RegExp(
    r'^\|(?:([1-9])([-+])?|([-+])([1-9])?)?(?:[ \t]+#.*)?$',
  );

  /// The literal block after [owner], whose [header] is `|`, `|-`, `|+`,
  /// with an optional indentation indicator: every line after it more
  /// indented than [parentIndent], blank ones included, less the block's
  /// indentation (the indicator's, or the first line's), joined with line
  /// breaks; strip (`-`) drops the final one, clip keeps one, keep (`+`)
  /// keeps the blank lines after it too.
  String _literal(String header, int parentIndent, _Line owner) {
    final m = _blockHeader.firstMatch(header);
    if (m == null) _fail('a block header outside the subset', owner);
    if (header.indexOf('#') case final hash when hash > 0) {
      comments[owner.number] = _trimWhite(header.substring(hash));
    }
    final indicator = int.tryParse(m[1] ?? m[4] ?? '');
    final chomp = m[2] ?? m[3] ?? '';
    final body = <String>[];
    var i = owner.number + 1;
    int? blockIndent = indicator == null ? null : parentIndent + indicator;
    for (; i < raw.length; i++) {
      final l = raw[i];
      if (l.trim().isEmpty) {
        body.add(l);
        continue;
      }
      var spaces = 0;
      while (spaces < l.length && l[spaces] == ' ') {
        spaces++;
      }
      if (spaces <= parentIndent) break;
      blockIndent ??= spaces;
      if (spaces < blockIndent) {
        _fail('a block line less indented than the block', owner);
      }
      body.add(l);
    }
    final indent = blockIndent ?? parentIndent + 1;
    final text = [
      for (final l in body)
        l.trim().isEmpty
            ? (l.length > indent ? l.substring(indent) : '')
            : l.substring(indent),
    ];
    var end = text.length;
    while (end > 0 && text[end - 1].isEmpty) {
      end--;
    }
    final content = text.sublist(0, end).join('\n');
    final trailing = text.length - end;
    // Its lines are text, `#` or not.
    for (var n = owner.number + 1; n < i; n++) {
      comments.remove(n);
    }
    while (pos < lines.length && lines[pos].number < i) {
      pos++;
    }
    return switch (chomp) {
      '-' => content,
      '+' => end == 0 ? '\n' * trailing : '$content\n${'\n' * trailing}',
      _ => end == 0 ? '' : '$content\n',
    };
  }

  bool _looksLikeKey(String content) {
    if (content.startsWith('"') || content.startsWith("'")) return false;
    if (content.startsWith('[') || content.startsWith('{')) return false;
    return _keyColon(content) >= 0;
  }

  /// The index of the colon that ends a plain key, or -1.
  int _keyColon(String content) {
    for (var i = 0; i < content.length; i++) {
      if (content[i] == ':' &&
          (i + 1 == content.length || content[i + 1] == ' ')) {
        return i;
      }
      if (content[i] == ' ' &&
          i + 1 < content.length &&
          content[i + 1] == '#') {
        return -1;
      }
    }
    return -1;
  }

  MapEntry<String, String> _splitKey(String content, _Line line) {
    if (content.startsWith('"') || content.startsWith("'")) {
      final (key, end) = _quoted(content, 0, line);
      final after = _trimWhite(content.substring(end));
      if (!after.startsWith(':')) _fail('a key without a colon', line);
      return MapEntry(key, _trimWhite(after.substring(1)));
    }
    final colon = _keyColon(content);
    if (colon <= 0) _fail('a line that is not key: value', line);
    final key = _trimWhite(content.substring(0, colon));
    return MapEntry(key, _trimWhite(content.substring(colon + 1)));
  }

  Object? _scalarOrFlow(String text, _Line line) {
    if (text.startsWith('[')) return _flowList(text, line);
    return _scalar(text, line, inFlow: false).$1;
  }

  List<Object?> _flowList(String text, _Line line) {
    final items = <Object?>[];
    var i = 1;
    while (true) {
      while (i < text.length && text[i] == ' ') {
        i++;
      }
      if (i >= text.length) _fail('an unterminated flow list', line);
      if (text[i] == ']') {
        i++;
        break;
      }
      if (text[i] == '[' || text[i] == '{') {
        _fail('a nested flow collection', line);
      }
      final (value, end) = _scalar(text.substring(i), line, inFlow: true);
      items.add(value);
      i += end;
      while (i < text.length && text[i] == ' ') {
        i++;
      }
      if (i >= text.length) _fail('an unterminated flow list', line);
      if (text[i] == ',') {
        i++;
      } else if (text[i] != ']') {
        _fail('a flow list without commas', line);
      }
    }
    _trailing(text.substring(i), line);
    return items;
  }

  /// Only spaces and a comment may follow a value.
  void _trailing(String rest, _Line line) {
    final t = _trimWhite(rest);
    if (t.isEmpty) return;
    if (t.startsWith('#') && rest.startsWith(' ')) {
      comments[line.number] = t;
      return;
    }
    _fail('text after a value', line);
  }

  /// A scalar at the start of [text] and how many characters it took.
  (Object?, int) _scalar(String text, _Line line, {required bool inFlow}) {
    if (text.startsWith('"') || text.startsWith("'")) {
      final (value, end) = _quoted(text, 0, line);
      if (!inFlow) _trailing(text.substring(end), line);
      return (value, end);
    }
    final first = text.isEmpty ? '' : text[0];
    if ('|>&*!%@`{'.contains(first) && first.isNotEmpty) {
      _fail('a YAML construct outside the subset', line);
    }
    var end = text.length;
    for (var i = 0; i < text.length; i++) {
      if (inFlow && (text[i] == ',' || text[i] == ']')) {
        end = i;
        break;
      }
      if (text[i] == '#' && i > 0 && text[i - 1] == ' ') {
        end = i;
        break;
      }
    }
    final plain = _trimWhite(text.substring(0, end));
    if (end < text.length && text[end] == '#') {
      comments[line.number] = _trimWhite(text.substring(end));
    }
    if (!inFlow && plain.contains(': ')) {
      _fail('a nested mapping on one line', line);
    }
    if (RegExp(r'^[-?:]( |$)').hasMatch(plain)) {
      _fail('an indicator where a scalar was expected', line);
    }
    return (_typed(plain), end);
  }

  (String, int) _quoted(String text, int start, _Line line) {
    final quote = text[start];
    final buf = StringBuffer();
    var i = start + 1;
    while (i < text.length) {
      final c = text[i];
      if (quote == "'") {
        if (c == "'") {
          if (i + 1 < text.length && text[i + 1] == "'") {
            buf.write("'");
            i += 2;
            continue;
          }
          return (buf.toString(), i + 1);
        }
        buf.write(c);
        i++;
        continue;
      }
      if (c == '"') return (buf.toString(), i + 1);
      if (c != r'\') {
        buf.write(c);
        i++;
        continue;
      }
      if (i + 1 >= text.length) break;
      final e = text[i + 1];
      i += 2;
      switch (e) {
        case '0':
          buf.writeCharCode(0x00);
        case 'a':
          buf.writeCharCode(0x07);
        case 'b':
          buf.writeCharCode(0x08);
        case 't' || '\t':
          buf.writeCharCode(0x09);
        case 'n':
          buf.writeCharCode(0x0A);
        case 'v':
          buf.writeCharCode(0x0B);
        case 'f':
          buf.writeCharCode(0x0C);
        case 'r':
          buf.writeCharCode(0x0D);
        case 'e':
          buf.writeCharCode(0x1B);
        case ' ':
          buf.write(' ');
        case '"':
          buf.write('"');
        case '/':
          buf.write('/');
        case r'\':
          buf.write(r'\');
        case 'N':
          buf.writeCharCode(0x85);
        case '_':
          buf.writeCharCode(0xA0);
        case 'L':
          buf.writeCharCode(0x2028);
        case 'P':
          buf.writeCharCode(0x2029);
        case 'x' || 'u' || 'U':
          final size = e == 'x' ? 2 : (e == 'u' ? 4 : 8);
          if (i + size > text.length) _fail('a short escape', line);
          final code = int.tryParse(text.substring(i, i + size), radix: 16);
          if (code == null) _fail('a bad escape', line);
          buf.writeCharCode(code);
          i += size;
        default:
          _fail('an unknown escape', line);
      }
    }
    _fail('an unterminated quoted scalar', line);
  }

  static final _null = RegExp(r'^(?:~|[Nn]ull|NULL)?$');
  static final _bool = RegExp(r'^(?:[Tt]rue|TRUE|[Ff]alse|FALSE)$');
  static final _oct = RegExp(r'^0o([0-7]+)$');
  static final _int = RegExp(r'^[-+]?[0-9]+$');
  static final _hex = RegExp(r'^0x([0-9a-fA-F]+)$');
  static final _inf = RegExp(r'^([-+]?)\.(?:inf|Inf|INF)$');
  static final _nan = RegExp(r'^\.(?:nan|NaN|NAN)$');
  static final _float = RegExp(
    r'^[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)(?:[eE][-+]?[0-9]+)?$',
  );

  /// A plain scalar typed by the YAML 1.2 core schema, as Obsidian's
  /// library types it.
  Object? _typed(String s) {
    if (_null.hasMatch(s)) return null;
    if (_bool.hasMatch(s)) return s.toLowerCase() == 'true';
    final oct = _oct.firstMatch(s);
    if (oct != null) return int.parse(oct[1]!, radix: 8);
    final hex = _hex.firstMatch(s);
    if (hex != null) return int.parse(hex[1]!, radix: 16);
    if (_int.hasMatch(s)) return int.tryParse(s) ?? double.parse(s);
    final inf = _inf.firstMatch(s);
    if (inf != null) {
      return inf[1] == '-' ? double.negativeInfinity : double.infinity;
    }
    if (_nan.hasMatch(s)) return double.nan;
    if (_float.hasMatch(s)) return double.parse(s);
    return s;
  }
}
