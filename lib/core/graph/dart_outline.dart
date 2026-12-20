/// The public declarations of a Dart file without their bodies (spec F7
/// §4.6): what code that uses the file can call, in a few hundred
/// characters instead of the file's thousands. Pure Dart, no analyzer.
///
/// Un piccolo lettore, parente di quello di `parseDartDirectives`: salta
/// commenti (anche annidati), stringhe (grezze, triple, con
/// l'interpolazione) e annotazioni, e tiene la profondità di graffe, tonde
/// e quadre. Al livello 0 legge i tipi, le funzioni, i getter e le
/// variabili; dentro un tipo i membri pubblici, fino al primo `{`, `=>`,
/// `;` o `=` di primo livello. I corpi, le liste di inizializzazione, i
/// valori di default e i letterali non entrano mai. Un file troncato o
/// malformato dà le voci lette fino a lì.
library;

/// What an [OutlineEntry] declares.
enum OutlineKind {
  classType,
  mixinType,
  enumType,

  /// An `extension type`, which is a type.
  extensionType,

  /// A plain `extension … on`, which is not.
  extension,
  typedef,

  /// Top-level.
  function,
  variable,

  /// Top-level or member.
  getter,
  setter,

  /// Members.
  constructor,
  method,
  operator,
  field,
}

/// One public declaration of a Dart file.
final class OutlineEntry {
  const OutlineEntry({
    required this.line,
    required this.kind,
    required this.name,
    required this.text,
    this.owner,
  });

  /// The 1-based line its first word is on (annotations not counted).
  final int line;

  final OutlineKind kind;

  /// The declared name: `WaterGrid`, `WaterGrid.fromLevel` for a named
  /// constructor, `==` for an operator.
  final String name;

  /// The declaration on one line, without body, initializer or defaults:
  /// `factory WaterGrid.fromLevel(Level level)`.
  final String text;

  /// The type a member belongs to; null at the top level.
  final String? owner;

  /// Whether this declares a type others can name: a class, mixin, enum or
  /// extension type (not an extension, not a typedef).
  bool get declaresType =>
      kind == OutlineKind.classType ||
      kind == OutlineKind.mixinType ||
      kind == OutlineKind.enumType ||
      kind == OutlineKind.extensionType;

  @override
  String toString() => 'L$line ${owner == null ? '' : '  '}$text';
}

/// Entries [outlineText] shows at most (§4.6).
const int outlineMaxEntries = 40;

/// Characters [outlineText] gives at most (§4.6); the views of §4.4 ask
/// for less.
const int outlineMaxChars = 1600;

/// A constructor or method signature past this is cut, naming what is
/// left (F7-Q13).
const int outlineMaxSignature = 110;

/// Values an enum's entry lists.
const int outlineMaxEnumValues = 12;

/// A type header or variable line past this is cut with «…».
const int _maxLineChars = 160;

/// The public declarations of the Dart [source], in file order.
List<OutlineEntry> dartOutline(String source) => _OutlineReader(source).read();

/// [entries] as text, one per line, members indented by two spaces: at
/// most [maxEntries] entries and [maxChars] characters, then
/// `…+N members: read_file with start_line=L` for the first left out —
/// `…+N members` without [readHint], for a reader that has the file
/// already (after its own write, F7-AGT-02).
String outlineText(
  List<OutlineEntry> entries, {
  int maxEntries = outlineMaxEntries,
  int maxChars = outlineMaxChars,
  bool readHint = true,
}) {
  final lines = [
    for (final e in entries) e.owner == null ? e.text : '  ${e.text}',
  ];
  // ends[k]: i caratteri delle prime k righe unite da a capo.
  final ends = List<int>.filled(lines.length + 1, 0);
  for (var k = 0; k < lines.length; k++) {
    ends[k + 1] = ends[k] + (k == 0 ? 0 : 1) + lines[k].length;
  }
  if (lines.length <= maxEntries && ends[lines.length] <= maxChars) {
    return lines.join('\n');
  }
  String tail(int shown) {
    final left = lines.length - shown;
    final members = '…+$left member${left == 1 ? '' : 's'}';
    return readHint
        ? '$members: read_file with start_line=${entries[shown].line}'
        : members;
  }

  final most = lines.length - 1 < maxEntries ? lines.length - 1 : maxEntries;
  for (var k = most; k > 0; k--) {
    if (ends[k] + 1 + tail(k).length <= maxChars) {
      return '${lines.take(k).join('\n')}\n${tail(k)}';
    }
  }
  return tail(0);
}

/// The type [type] declared in [entries] (a class, mixin, enum or
/// extension type) followed by its members; empty when [entries] does not
/// declare it.
List<OutlineEntry> outlineOfType(List<OutlineEntry> entries, String type) {
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    if (e.owner != null || !e.declaresType || e.name != type) continue;
    var end = i + 1;
    while (end < entries.length && entries[end].owner == type) {
      end++;
    }
    return entries.sublist(i, end);
  }
  return const [];
}

// ---------------------------------------------------------------------------

/// The reader ran into the end of the source mid-declaration.
final class _Eof implements Exception {
  const _Eof();
}

const int _lbrace = 0x7B; // {
const int _rbrace = 0x7D; // }
const int _lparen = 0x28; // (
const int _rparen = 0x29; // )
const int _lbracket = 0x5B; // [
const int _rbracket = 0x5D; // ]
const int _lt = 0x3C; // <
const int _gt = 0x3E; // >
const int _eq = 0x3D; // =
const int _semi = 0x3B; // ;
const int _colon = 0x3A; // :
const int _comma = 0x2C; // ,
const int _dot = 0x2E; // .
const int _atSign = 0x40; // @
const int _slash = 0x2F; // /
const int _star = 0x2A; // *
const int _quote = 0x27; // '
const int _dquote = 0x22; // "
const int _backslash = 0x5C; // \
const int _dollar = 0x24; // $
const int _question = 0x3F; // ?
const int _newline = 0x0A;
const int _hash = 0x23; // #
const int _bang = 0x21; // !
const int _bom = 0xFEFF;
const int _lowerR = 0x72; // r

bool _isIdentStart(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == _dollar;

bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 0x30 && c <= 0x39);

bool _isSpace(int c) =>
    c == 0x20 || c == 0x09 || c == _newline || c == 0x0D || c == 0x0C;

/// Words before a type keyword that are part of the type's header.
const _typeModifiers = {
  'abstract',
  'sealed',
  'final',
  'base',
  'interface',
  'mixin',
  'macro',
  'augment',
};

/// Words that are never the name before a parameter list.
const _notNames = {
  'Function',
  'static',
  'external',
  'abstract',
  'final',
  'const',
  'late',
  'var',
  'covariant',
  'factory',
  'augment',
};

/// Operators a class can declare, longest first.
const _operators = [
  '>>>',
  '[]=',
  '==',
  '[]',
  '<=',
  '>=',
  '<<',
  '>>',
  '~/',
  '+',
  '-',
  '*',
  '/',
  '%',
  '<',
  '>',
  '|',
  '^',
  '&',
  '~',
];

enum _End { body, semicolon, arrow, equals, colon, close }

enum _TokType { word, group, angle, op, punct }

/// One piece of a declaration's header: a word, a whole `(…)`/`[…]`
/// group, a whole `<…>` type list, an operator after `operator`, or one
/// other character.
final class _Tok {
  const _Tok(this.type, this.start, this.end, [this.word, this.open = 0]);
  final _TokType type;
  final int start;
  final int end;
  final String? word;

  /// For a group, its opening character.
  final int open;

  bool get isParens => type == _TokType.group && open == _lparen;
}

final class _Header {
  const _Header(this.toks, this.end, this.at);
  final List<_Tok> toks;
  final _End end;

  /// Where the terminator is (not consumed).
  final int at;
}

enum _Section { positional, optional, named }

final class _Param {
  const _Param(this.text, this.name, this.required, this.section);
  final String text;
  final String name;
  final bool required;
  final _Section section;
}

final class _Draft {
  const _Draft(this.offset, this.kind, this.name, this.text, this.owner);
  final int offset;
  final OutlineKind kind;
  final String name;
  final String text;
  final String? owner;
}

class _OutlineReader {
  _OutlineReader(this.s) : n = s.length;

  final String s;
  final int n;
  int pos = 0;
  final _drafts = <_Draft>[];

  int _at(int i) => i < n ? s.codeUnitAt(i) : -1;

  List<OutlineEntry> read() {
    try {
      _topLevel();
    } on _Eof {
      // Le voci lette fino a lì.
    }
    return _withLines();
  }

  List<OutlineEntry> _withLines() {
    final out = <OutlineEntry>[];
    var line = 1;
    var p = 0;
    for (final d in _drafts) {
      while (p < d.offset) {
        if (s.codeUnitAt(p) == _newline) line++;
        p++;
      }
      out.add(
        OutlineEntry(
          line: line,
          kind: d.kind,
          name: d.name,
          text: d.text,
          owner: d.owner,
        ),
      );
    }
    return out;
  }

  void _emit(
    int offset,
    OutlineKind kind,
    String name,
    String text,
    String? owner,
  ) => _drafts.add(_Draft(offset, kind, name, text, owner));

  // --- Livello 0 e corpi dei tipi -------------------------------------------

  void _topLevel() {
    if (n > 0 && s.codeUnitAt(0) == _bom) pos++;
    if (_at(pos) == _hash && _at(pos + 1) == _bang) _skipLine();
    while (true) {
      _skipTrivia();
      if (pos >= n) return;
      final c = s.codeUnitAt(pos);
      if (c == _atSign) {
        _skipAnnotation();
        continue;
      }
      if (c == _rbrace ||
          c == _rparen ||
          c == _rbracket ||
          c == _semi ||
          c == _comma) {
        pos++;
        continue;
      }
      _declaration(null);
    }
  }

  /// The members of the type [owner], up to and past its closing `}`.
  void _members(String owner) {
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _rbrace) {
        pos++;
        return;
      }
      if (c == _atSign) {
        _skipAnnotation();
        continue;
      }
      if (c == _semi || c == _comma || c == _rparen || c == _rbracket) {
        pos++;
        continue;
      }
      _declaration(owner);
    }
  }

  void _declaration(String? owner) {
    final start = pos;
    final h = _header();
    if (owner == null && _typeDeclaration(h, start)) return;
    final first = h.toks.isEmpty ? null : h.toks.first.word;
    if (owner == null &&
        (first == 'import' ||
            first == 'export' ||
            first == 'part' ||
            first == 'library')) {
      _finish(h);
      return;
    }
    _member(h, start, owner);
  }

  /// A class, mixin, enum, extension or typedef at [start]; false when
  /// [h] is none of them.
  bool _typeDeclaration(_Header h, int start) {
    final toks = h.toks;
    var i = 0;
    while (i < toks.length &&
        toks[i].type == _TokType.word &&
        _typeModifiers.contains(toks[i].word) &&
        !(toks[i].word == 'mixin' && _wordAt(toks, i + 1) != 'class')) {
      i++;
    }
    final keyword = _wordAt(toks, i);
    OutlineKind kind;
    String? name;
    switch (keyword) {
      case 'class':
        kind = OutlineKind.classType;
        name = _wordAt(toks, i + 1);
      case 'mixin':
        kind = OutlineKind.mixinType;
        name = _wordAt(toks, i + 1);
      case 'enum':
        kind = OutlineKind.enumType;
        name = _wordAt(toks, i + 1);
      case 'extension':
        if (_wordAt(toks, i + 1) == 'type') {
          kind = OutlineKind.extensionType;
          var j = i + 2;
          if (_wordAt(toks, j) == 'const') j++;
          name = _wordAt(toks, j);
        } else {
          kind = OutlineKind.extension;
          final next = _wordAt(toks, i + 1);
          name = next == 'on' ? null : next;
        }
      case 'typedef':
        kind = OutlineKind.typedef;
        if (h.end == _End.equals) {
          name = _wordAt(toks, i + 1);
        } else {
          for (var k = i + 1; k < toks.length; k++) {
            if (toks[k].isParens) {
              name = _wordAt(toks, k - 1);
              break;
            }
          }
        }
      default:
        return false;
    }
    final public = name != null && !name.startsWith('_');
    if (h.end == _End.equals) {
      // `class A = B with M;`, `typedef F = …;`
      pos++;
      _skipExpression();
      if (public) {
        _emit(start, kind, name, _cut(_norm(start, pos - 1)), null);
      }
      return true;
    }
    if (h.end != _End.body) {
      final at = h.at;
      _finish(h);
      if (public && h.end == _End.semicolon) {
        _emit(start, kind, name, _cut(_norm(start, at)), null);
      }
      return true;
    }
    if (!public) {
      _skipGroup(_lbrace, _rbrace);
      return true;
    }
    final head = _cut(_norm(start, h.at));
    pos++; // {
    if (kind == OutlineKind.enumType) {
      final values = <String>[];
      final more = _enumValues(values);
      final shown = values.take(outlineMaxEnumValues).join(', ');
      final left = values.length - outlineMaxEnumValues;
      final list = values.isEmpty
          ? '{}'
          : '{ $shown${left > 0 ? ', …+$left' : ''} }';
      _emit(start, kind, name, '$head $list', null);
      if (more) _members(name);
      return true;
    }
    _emit(start, kind, name, head, null);
    _members(name);
    return true;
  }

  /// An enum's values into [values], past the `;` that starts its members
  /// (true) or the `}` that closes it (false).
  bool _enumValues(List<String> values) {
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _rbrace) {
        pos++;
        return false;
      }
      if (c == _semi) {
        pos++;
        return true;
      }
      if (c == _atSign) {
        _skipAnnotation();
        continue;
      }
      if (!_isIdentStart(c)) {
        pos++;
        continue;
      }
      final name = _identifier();
      if (!name.startsWith('_')) values.add(name);
      _skipTrivia();
      if (_at(pos) == _lt) {
        _skipAngle();
        _skipTrivia();
      }
      if (_at(pos) == _dot) {
        pos++;
        _skipTrivia();
        if (pos < n && _isIdentStart(s.codeUnitAt(pos))) _identifier();
        _skipTrivia();
      }
      if (_at(pos) == _lparen) _skipGroup(_lparen, _rparen);
    }
  }

  /// A function, getter, setter or variable at the top level ([owner]
  /// null), or a member of [owner].
  void _member(_Header h, int start, String? owner) {
    final toks = h.toks;
    if (toks.isEmpty) {
      _finish(h);
      return;
    }
    // operator
    for (var i = 0; i + 1 < toks.length; i++) {
      if (toks[i].word == 'operator' && toks[i + 1].type == _TokType.op) {
        final group = _parensAfter(toks, i + 1);
        _finish(h);
        if (group != null && owner != null) {
          _emit(
            start,
            OutlineKind.operator,
            s.substring(toks[i + 1].start, toks[i + 1].end),
            _signature(start, group),
            owner,
          );
        }
        return;
      }
    }
    // getter: `get` then its name, and nothing after
    for (var i = 0; i + 1 < toks.length; i++) {
      if (toks[i].word == 'get' &&
          toks[i + 1].type == _TokType.word &&
          i + 2 == toks.length) {
        final name = toks[i + 1].word!;
        final text = _cut(_norm(start, toks[i + 1].end));
        _finish(h);
        if (!name.startsWith('_')) {
          _emit(start, OutlineKind.getter, name, text, owner);
        }
        return;
      }
    }
    // setter: `set` then its name and one parameter group
    for (var i = 0; i + 2 < toks.length; i++) {
      if (toks[i].word == 'set' &&
          toks[i + 1].type == _TokType.word &&
          toks[i + 2].isParens) {
        final name = toks[i + 1].word!;
        final text = _signature(start, toks[i + 2]);
        _finish(h);
        if (!name.startsWith('_')) {
          _emit(start, OutlineKind.setter, name, text, owner);
        }
        return;
      }
    }
    // function, method or constructor: a name right before `(…)`
    for (var i = 0; i < toks.length; i++) {
      final t = toks[i];
      if (t.type != _TokType.word || _notNames.contains(t.word)) continue;
      final group = _parensAfter(toks, i);
      if (group == null) continue;
      var name = t.word!;
      var own = name;
      var kind = owner == null ? OutlineKind.function : OutlineKind.method;
      if (owner != null) {
        final dotted =
            i >= 2 &&
            toks[i - 1].type == _TokType.punct &&
            s.codeUnitAt(toks[i - 1].start) == _dot &&
            toks[i - 2].word == owner;
        if (dotted) {
          kind = OutlineKind.constructor;
          name = '$owner.$own';
        } else if (name == owner) {
          kind = OutlineKind.constructor;
          own = '';
        }
      }
      final text = _signature(start, group);
      _finish(h);
      if (!own.startsWith('_')) _emit(start, kind, name, text, owner);
      return;
    }
    // variable or field: `type a, b` before `=`, `;`
    final names = <String>[];
    int? firstName;
    for (var i = 0; i < toks.length; i++) {
      final t = toks[i];
      final last = i == toks.length - 1;
      final beforeComma =
          !last &&
          toks[i + 1].type == _TokType.punct &&
          s.codeUnitAt(toks[i + 1].start) == _comma;
      if (t.type == _TokType.word && (last || beforeComma)) {
        firstName ??= t.start;
        names.add(t.word!);
      }
    }
    if (firstName == null) {
      _finish(h);
      return;
    }
    final prefix = _norm(start, firstName);
    if (h.end == _End.equals) {
      pos++;
      if (_skipExpression(stopAtComma: true)) _moreDeclarators(names);
    } else {
      _finish(h);
    }
    final shown = [
      for (final name in names)
        if (!name.startsWith('_')) name,
    ];
    if (shown.isEmpty) return;
    final text = _cut(
      prefix.isEmpty ? shown.join(', ') : '$prefix ${shown.join(', ')}',
    );
    _emit(
      start,
      owner == null ? OutlineKind.variable : OutlineKind.field,
      shown.first,
      text,
      owner,
    );
  }

  /// The `(…)` group right after the token at [i], or after a `<…>` that
  /// follows it.
  _Tok? _parensAfter(List<_Tok> toks, int i) {
    if (i + 1 < toks.length && toks[i + 1].isParens) return toks[i + 1];
    if (i + 2 < toks.length &&
        toks[i + 1].type == _TokType.angle &&
        toks[i + 2].isParens) {
      return toks[i + 2];
    }
    return null;
  }

  String? _wordAt(List<_Tok> toks, int i) =>
      i < toks.length && toks[i].type == _TokType.word ? toks[i].word : null;

  /// The rest of a declaration whose header ended with [h].
  void _finish(_Header h) {
    switch (h.end) {
      case _End.body:
        _skipGroup(_lbrace, _rbrace);
      case _End.semicolon:
        pos++;
      case _End.arrow:
        pos += 2;
        _skipExpression();
      case _End.equals:
        pos++;
        _skipExpression();
      case _End.colon:
        pos++;
        if (_skipInitializers()) _skipGroup(_lbrace, _rbrace);
      case _End.close:
        break;
    }
  }

  /// After `int a = 1,`: the next names and their initializers, past `;`.
  void _moreDeclarators(List<String> names) {
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      if (!_isIdentStart(s.codeUnitAt(pos))) {
        _skipExpression();
        return;
      }
      names.add(_identifier());
      _skipTrivia();
      final c = _at(pos);
      if (c == _eq) {
        pos++;
        if (_skipExpression(stopAtComma: true)) continue;
        return;
      }
      if (c == _comma) {
        pos++;
        continue;
      }
      _skipExpression();
      return;
    }
  }

  // --- La testata di una dichiarazione --------------------------------------

  /// The tokens of a declaration's header, up to its terminator: `{`,
  /// `;`, `=>`, `=`, `:` (an initializer list) or a `}` that closes the
  /// enclosing type. The cursor stays on the terminator.
  _Header _header() {
    final toks = <_Tok>[];
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (_isIdentStart(c)) {
        final start = pos;
        final word = _identifier();
        toks.add(_Tok(_TokType.word, start, pos, word));
        if (word == 'operator') {
          final op = _operatorSymbol();
          if (op != null) toks.add(op);
        }
        continue;
      }
      switch (c) {
        case _lbrace:
          return _Header(toks, _End.body, pos);
        case _semi:
          return _Header(toks, _End.semicolon, pos);
        case _rbrace:
          return _Header(toks, _End.close, pos);
        case _colon:
          return _Header(toks, _End.colon, pos);
        case _eq:
          if (_at(pos + 1) == _gt) return _Header(toks, _End.arrow, pos);
          if (_at(pos + 1) != _eq) return _Header(toks, _End.equals, pos);
          toks.add(_Tok(_TokType.punct, pos, pos + 2));
          pos += 2;
        case _lparen:
        case _lbracket:
          final start = pos;
          _skipGroup(c, c == _lparen ? _rparen : _rbracket);
          toks.add(_Tok(_TokType.group, start, pos, null, c));
        case _lt:
          final start = pos;
          _skipAngle();
          toks.add(_Tok(_TokType.angle, start, pos));
        case _atSign:
          _skipAnnotation();
        case _quote:
        case _dquote:
          final start = pos;
          _skipString();
          toks.add(_Tok(_TokType.punct, start, pos));
        default:
          toks.add(_Tok(_TokType.punct, pos, pos + 1));
          pos++;
      }
    }
  }

  /// The operator after `operator`, or null when a `(` follows (a method
  /// named `operator`).
  _Tok? _operatorSymbol() {
    _skipTrivia();
    for (final op in _operators) {
      if (s.startsWith(op, pos)) {
        final start = pos;
        pos += op.length;
        return _Tok(_TokType.op, start, pos);
      }
    }
    return null;
  }

  // --- Firme e parametri ----------------------------------------------------

  /// The header from [start] to [group], then [group] read as parameters:
  /// required ones first, defaults dropped, cut past [outlineMaxSignature]
  /// naming what is left.
  String _signature(int start, _Tok group) {
    final prefix = _norm(start, group.start);
    final params = _params(group);
    final full = '$prefix${_renderParams(params, params.length)}';
    if (full.length <= outlineMaxSignature) return full;
    String? best;
    String? shortest = full;
    for (var k = params.length - 1; k >= 0; k--) {
      final cut = '$prefix${_renderParams(params, k)}';
      if (cut.length <= outlineMaxSignature) {
        best = cut;
        break;
      }
      if (cut.length < shortest!.length) shortest = cut;
    }
    return best ?? shortest!;
  }

  /// [params] as a parameter list, the first [shown] of them, then
  /// `…+N params (k required: a, b)` for the rest.
  String _renderParams(List<_Param> params, int shown) {
    final items = <(String, _Section)>[
      for (var k = 0; k < shown; k++) (params[k].text, params[k].section),
    ];
    if (shown < params.length) {
      final left = params.length - shown;
      final required = [
        for (var k = shown; k < params.length; k++)
          if (params[k].required) params[k].name,
      ];
      final which = required.isEmpty
          ? ''
          : ' (${required.length} required: ${required.join(', ')})';
      items.add((
        '…+$left param${left == 1 ? '' : 's'}$which',
        params[shown].section,
      ));
    }
    final b = StringBuffer('(');
    var open = _Section.positional;
    var sep = false;
    for (final (text, section) in items) {
      if (section != _Section.positional && open == _Section.positional) {
        if (sep) b.write(', ');
        b.write(section == _Section.optional ? '[' : '{');
        open = section;
        sep = false;
      }
      if (sep) b.write(', ');
      b.write(text);
      sep = true;
    }
    if (open == _Section.optional) b.write(']');
    if (open == _Section.named) b.write('}');
    b.write(')');
    return b.toString();
  }

  /// The parameters of the `(…)` [group]: positional ones as written, then
  /// the optional ones, or the named ones with the `required` first.
  List<_Param> _params(_Tok group) {
    final saved = pos;
    final positional = <_Param>[];
    final optional = <_Param>[];
    final requiredNamed = <_Param>[];
    final named = <_Param>[];
    final end = group.end - 1;
    var section = _Section.positional;
    pos = group.start + 1;
    try {
      while (true) {
        _skipTrivia();
        if (pos >= end) break;
        final c = s.codeUnitAt(pos);
        if (c == _lbracket || c == _lbrace) {
          section = c == _lbracket ? _Section.optional : _Section.named;
          pos++;
          continue;
        }
        if (c == _rbracket || c == _rbrace || c == _comma) {
          pos++;
          continue;
        }
        final from = pos;
        var defaultAt = -1;
        while (true) {
          _skipTrivia();
          if (pos >= end) break;
          final d = s.codeUnitAt(pos);
          if (d == _comma) break;
          if ((d == _rbracket || d == _rbrace) &&
              section != _Section.positional) {
            break;
          }
          if (d == _atSign && defaultAt < 0) {
            _skipAnnotation();
            continue;
          }
          if (_atString(pos)) {
            _skipString();
            continue;
          }
          if (d == _lparen || d == _lbracket || d == _lbrace) {
            _skipGroup(d, _closerOf(d));
            continue;
          }
          if (d == _lt && defaultAt < 0) {
            _skipAngle();
            continue;
          }
          if (defaultAt < 0 &&
              ((d == _eq && _at(pos + 1) != _gt && _at(pos + 1) != _eq) ||
                  (d == _colon && section == _Section.named))) {
            defaultAt = pos;
          }
          pos++;
        }
        final text = _norm(from, defaultAt >= 0 ? defaultAt : pos);
        if (text.isEmpty) continue;
        final name = _paramName(text);
        switch (section) {
          case _Section.positional:
            positional.add(_Param(text, name, true, section));
          case _Section.optional:
            optional.add(_Param(text, name, false, section));
          case _Section.named:
            final required = text.startsWith('required ');
            (required ? requiredNamed : named).add(
              _Param(text, name, required, section),
            );
        }
      }
    } on _Eof {
      // Il gruppo è già stato letto per intero: qui non succede.
    } finally {
      pos = saved;
    }
    return [...positional, ...optional, ...requiredNamed, ...named];
  }

  /// A parameter's name: the last word, or for an old-style function
  /// parameter (`int f(int x)`) the word before its list.
  static String _paramName(String text) {
    var t = text;
    if (t.endsWith('?')) t = t.substring(0, t.length - 1).trimRight();
    if (t.endsWith(')')) {
      var depth = 0;
      var k = t.length - 1;
      for (; k >= 0; k--) {
        final c = t.codeUnitAt(k);
        if (c == _rparen) depth++;
        if (c == _lparen && --depth == 0) break;
      }
      if (k > 0) t = t.substring(0, k).trimRight();
      if (t.endsWith('>')) {
        final open = t.indexOf('<');
        if (open > 0) t = t.substring(0, open).trimRight();
      }
    }
    var b = t.length;
    while (b > 0 && _isIdentPart(t.codeUnitAt(b - 1))) {
      b--;
    }
    return t.substring(b);
  }

  // --- Testo su una riga ------------------------------------------------------

  /// The source from [from] to [to] on one line: comments and annotations
  /// out, whitespace collapsed, `, ` after every comma, no space inside
  /// brackets, no trailing comma.
  String _norm(int from, int to) {
    final saved = pos;
    final b = StringBuffer();
    var last = -1;
    var space = false;
    var comma = false;
    var i = from;
    try {
      while (i < to) {
        final c = s.codeUnitAt(i);
        if (_isSpace(c)) {
          space = true;
          i++;
          continue;
        }
        if (c == _slash && (_at(i + 1) == _slash || _at(i + 1) == _star)) {
          pos = i;
          _skipTrivia();
          i = pos;
          space = true;
          continue;
        }
        if (c == _atSign) {
          pos = i;
          _skipAnnotation();
          i = pos;
          space = true;
          continue;
        }
        final closer =
            c == _rparen || c == _rbracket || c == _rbrace || c == _gt;
        if (comma && !closer) {
          b.write(', ');
          last = _comma;
          space = false;
        }
        comma = false;
        if (c == _comma) {
          comma = true;
          i++;
          continue;
        }
        if (space &&
            last != -1 &&
            last != _comma &&
            last != _lparen &&
            last != _lbracket &&
            last != _lbrace &&
            last != _lt &&
            last != _dot &&
            c != _rparen &&
            c != _rbracket &&
            c != _rbrace &&
            c != _dot &&
            c != _question) {
          b.write(' ');
        }
        space = false;
        if (_atString(i)) {
          pos = i;
          _skipString();
          b.write(s.substring(i, pos));
          i = pos;
          last = _quote;
          continue;
        }
        b.writeCharCode(c);
        last = c;
        i++;
      }
    } on _Eof {
      // Un pezzo già letto: non succede.
    } finally {
      pos = saved;
    }
    return b.toString();
  }

  static String _cut(String text) => text.length <= _maxLineChars
      ? text
      : '${text.substring(0, _maxLineChars - 1)}…';

  // --- Salti -----------------------------------------------------------------

  void _skipLine() {
    while (pos < n && s.codeUnitAt(pos) != _newline) {
      pos++;
    }
  }

  /// Whitespace and comments (block comments nest); [_Eof] when a block
  /// comment never closes.
  void _skipTrivia() {
    while (pos < n) {
      final c = s.codeUnitAt(pos);
      if (_isSpace(c)) {
        pos++;
      } else if (c == _slash && _at(pos + 1) == _slash) {
        _skipLine();
      } else if (c == _slash && _at(pos + 1) == _star) {
        _skipBlockComment();
      } else {
        return;
      }
    }
  }

  void _skipBlockComment() {
    pos += 2;
    var depth = 1;
    while (depth > 0) {
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _slash && _at(pos + 1) == _star) {
        depth++;
        pos += 2;
      } else if (c == _star && _at(pos + 1) == _slash) {
        depth--;
        pos += 2;
      } else {
        pos++;
      }
    }
  }

  String _identifier() {
    final start = pos++;
    while (pos < n && _isIdentPart(s.codeUnitAt(pos))) {
      pos++;
    }
    return s.substring(start, pos);
  }

  /// A string literal starts at [i]: a quote, or `r` and a quote that is
  /// not the end of a longer word.
  bool _atString(int i) {
    final c = _at(i);
    if (c == _quote || c == _dquote) return true;
    if (c != _lowerR) return false;
    final q = _at(i + 1);
    return (q == _quote || q == _dquote) &&
        (i == 0 || !_isIdentPart(s.codeUnitAt(i - 1)));
  }

  /// Past the string literal at the cursor. A single-quoted string that
  /// meets a line break ends there (the file is broken; go on).
  void _skipString() {
    var raw = false;
    if (s.codeUnitAt(pos) == _lowerR) {
      raw = true;
      pos++;
    }
    final q = s.codeUnitAt(pos);
    final triple = _at(pos + 1) == q && _at(pos + 2) == q;
    pos += triple ? 3 : 1;
    while (true) {
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == q) {
        if (!triple) {
          pos++;
          return;
        }
        if (_at(pos + 1) == q && _at(pos + 2) == q) {
          pos += 3;
          return;
        }
        pos++;
        continue;
      }
      if (!triple && c == _newline) return;
      if (!raw) {
        if (c == _backslash) {
          pos += 2;
          continue;
        }
        if (c == _dollar && _at(pos + 1) == _lbrace) {
          pos++;
          _skipGroup(_lbrace, _rbrace);
          continue;
        }
      }
      pos++;
    }
  }

  static int _closerOf(int open) => switch (open) {
    _lparen => _rparen,
    _lbracket => _rbracket,
    _ => _rbrace,
  };

  /// Past the group opened at the cursor by [open] and closed by [close],
  /// strings and comments skipped. The hot loop: bodies are most of a file.
  void _skipGroup(int open, int close) {
    final s = this.s;
    final n = this.n;
    var p = pos + 1;
    var depth = 1;
    while (true) {
      if (p >= n) {
        pos = n;
        throw const _Eof();
      }
      final c = s.codeUnitAt(p);
      if (c == close) {
        p++;
        if (--depth == 0) {
          pos = p;
          return;
        }
      } else if (c == open) {
        depth++;
        p++;
      } else if (c == _slash) {
        final d = p + 1 < n ? s.codeUnitAt(p + 1) : -1;
        if (d == _slash) {
          p += 2;
          while (p < n && s.codeUnitAt(p) != _newline) {
            p++;
          }
        } else if (d == _star) {
          pos = p;
          _skipBlockComment();
          p = pos;
        } else {
          p++;
        }
      } else if (c == _quote || c == _dquote) {
        pos = p;
        _skipString();
        p = pos;
      } else if (c == _lowerR && _atString(p)) {
        pos = p;
        _skipString();
        p = pos;
      } else {
        p++;
      }
    }
  }

  /// Past a `<…>` type list at the cursor. It stops, without going
  /// further, at a character no type list holds.
  void _skipAngle() {
    var depth = 0;
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _lt) {
        depth++;
        pos++;
      } else if (c == _gt) {
        pos++;
        if (--depth <= 0) return;
      } else if (c == _lparen || c == _lbracket) {
        _skipGroup(c, _closerOf(c));
      } else if (c == _lbrace ||
          c == _rbrace ||
          c == _semi ||
          c == _rparen ||
          c == _rbracket ||
          c == _eq) {
        return;
      } else {
        pos++;
      }
    }
  }

  /// Past `@name(.name)*(<…>)?(…)?`.
  void _skipAnnotation() {
    pos++;
    _skipTrivia();
    if (pos >= n || !_isIdentStart(s.codeUnitAt(pos))) return;
    _identifier();
    while (_at(pos) == _dot) {
      pos++;
      if (pos >= n || !_isIdentStart(s.codeUnitAt(pos))) return;
      _identifier();
    }
    _skipTrivia();
    if (_at(pos) == _lt) {
      _skipAngle();
      _skipTrivia();
    }
    if (_at(pos) == _lparen) _skipGroup(_lparen, _rparen);
  }

  /// Past an expression and the `;` that ends it; with [stopAtComma],
  /// past a `,` at its level too (true then). A `}` that closes the
  /// enclosing type ends it without being consumed.
  bool _skipExpression({bool stopAtComma = false}) {
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _semi) {
        pos++;
        return false;
      }
      if (c == _comma && stopAtComma) {
        pos++;
        return true;
      }
      if (c == _rbrace) return false;
      if (_atString(pos)) {
        _skipString();
      } else if (c == _lparen || c == _lbracket || c == _lbrace) {
        _skipGroup(c, _closerOf(c));
      } else if (_isIdentStart(c)) {
        _identifier();
      } else {
        pos++;
      }
    }
  }

  /// Past a constructor's initializer list, up to its body (true, the
  /// cursor on its `{`) or past its `;` (false). A `{` after an operator,
  /// a `>` or `const` is a literal; after a value it is the body.
  bool _skipInitializers() {
    var afterValue = false;
    String? lastWord;
    while (true) {
      _skipTrivia();
      if (pos >= n) throw const _Eof();
      final c = s.codeUnitAt(pos);
      if (c == _semi) {
        pos++;
        return false;
      }
      if (c == _rbrace) return false;
      if (c == _lbrace) {
        if (afterValue && lastWord != 'const') return true;
        _skipGroup(_lbrace, _rbrace);
        afterValue = true;
        lastWord = null;
        continue;
      }
      if (_atString(pos)) {
        _skipString();
        afterValue = true;
        lastWord = null;
      } else if (c == _lparen || c == _lbracket) {
        _skipGroup(c, _closerOf(c));
        afterValue = true;
        lastWord = null;
      } else if (_isIdentPart(c)) {
        lastWord = _isIdentStart(c) ? _identifier() : null;
        if (lastWord == null) pos++;
        afterValue = true;
      } else {
        pos++;
        afterValue = false;
        lastWord = null;
      }
    }
  }
}
