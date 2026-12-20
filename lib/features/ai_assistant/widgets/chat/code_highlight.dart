/// Colori nel codice delle risposte, scritti a mano: il pubspec chiede
/// l'ok per ogni dipendenza, e a un blocco di chat basta distinguere
/// commenti, stringhe, numeri, parole chiave e tipi.
///
/// Puro (niente widget) così si prova da solo. Non è un parser: un token
/// che non riconosce resta testo semplice, e nessun carattere si perde —
/// unendo i pezzi si riottiene il codice esatto.
library;

import 'dart:convert';

enum CodeTokenKind { plain, comment, string, number, keyword, type, tag }

class CodeToken {
  final String text;
  final CodeTokenKind kind;
  const CodeToken(this.text, this.kind);

  @override
  String toString() => '${kind.name}:$text';
}

/// Le famiglie di sintassi: decidono come si scrivono i commenti e quali
/// parole sono chiave.
enum _Family { cLike, hash, markup, json, none }

const _cLikeKeywords = {
  // Dart, JS/TS, Java, Kotlin, Go, Rust, C/C++, Swift: l'unione basta,
  // una parola chiave di un altro linguaggio è raramente un nome.
  'abstract', 'as', 'async', 'await', 'break', 'case', 'catch', 'class',
  'const', 'continue', 'default', 'defer', 'do', 'else', 'enum', 'export',
  'extends', 'extension', 'false', 'final', 'finally', 'fn', 'for', 'func',
  'function', 'fun', 'go', 'if', 'impl', 'implements', 'import', 'in',
  'interface', 'is', 'late', 'let', 'library', 'match', 'mixin', 'mod',
  'mut', 'new', 'null', 'nil', 'override', 'package', 'part', 'private',
  'protected', 'pub', 'public', 'required', 'return', 'sealed', 'self',
  'static', 'struct', 'super', 'switch', 'this', 'throw', 'throws', 'trait',
  'true', 'try', 'type', 'typedef', 'typeof', 'undefined', 'use', 'val',
  'var', 'void', 'when', 'where', 'while', 'with', 'yield', 'int', 'double',
  'bool', 'string', 'char', 'float', 'long', 'short', 'unsigned', 'auto',
  'namespace', 'template', 'typename', 'include', 'define', 'object',
  'record', 'dynamic', 'get', 'set', 'factory', 'operator', 'guard', 'protocol',
};

const _hashKeywords = {
  // Python, shell, YAML, TOML, Ruby.
  'and', 'as', 'assert', 'async', 'await', 'break', 'class', 'continue',
  'def', 'del', 'elif', 'else', 'except', 'False', 'finally', 'for', 'from',
  'global', 'if', 'import', 'in', 'is', 'lambda', 'None', 'nonlocal', 'not',
  'or', 'pass', 'raise', 'return', 'True', 'try', 'while', 'with', 'yield',
  'then', 'fi', 'done', 'esac', 'function', 'local', 'export', 'echo',
  'case', 'do', 'true', 'false', 'null', 'yes', 'no', 'end', 'module',
  'require', 'self', 'sudo', 'cd',
};

_Family _familyOf(String? language) {
  final l = (language ?? '').toLowerCase();
  if (l.isEmpty) return _Family.none;
  if (l == 'json' || l == 'jsonc') return _Family.json;
  if (const {'html', 'xml', 'svg', 'vue', 'xhtml'}.contains(l)) {
    return _Family.markup;
  }
  if (const {
    'python',
    'py',
    'bash',
    'sh',
    'shell',
    'zsh',
    'console',
    'yaml',
    'yml',
    'toml',
    'ruby',
    'rb',
    'dockerfile',
    'makefile',
    'ini',
    'conf',
    'r',
    'perl',
    'powershell',
    'ps1',
  }.contains(l)) {
    return _Family.hash;
  }
  if (const {
    'text',
    'txt',
    'plain',
    'md',
    'markdown',
    'codice',
    'diff',
  }.contains(l)) {
    return _Family.none;
  }
  return _Family.cLike;
}

final _cLike = RegExp(
  r'(//[^\n]*|/\*[\s\S]*?(?:\*/|$))' // 1 commento
  r'|("(?:[^"\\\n]|\\.)*"?|'
  r"'(?:[^'\\\n]|\\.)*'?|`(?:[^`\\]|\\.)*`?)" // 2 stringa
  r'|(\b(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b)' // 3 numero
  r'|(@?\b[A-Za-z_][A-Za-z0-9_]*\b)', // 4 nome
);

final _hash = RegExp(
  r'(#[^\n]*)' // 1 commento
  r'|("(?:[^"\\\n]|\\.)*"?|'
  r"'(?:[^'\\\n]|\\.)*'?)" // 2 stringa
  r'|(\b\d+(?:\.\d+)?\b)' // 3 numero
  r'|(\$?\b[A-Za-z_][A-Za-z0-9_-]*\b)', // 4 nome
);

final _json = RegExp(
  r'("(?:[^"\\\n]|\\.)*"\s*:)' // 1 chiave
  r'|("(?:[^"\\\n]|\\.)*"?)' // 2 stringa
  r'|(-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)' // 3 numero
  r'|(\b(?:true|false|null)\b)', // 4 costante
);

final _markup = RegExp(
  r'(<!--[\s\S]*?(?:-->|$))' // 1 commento
  r'|(</?[A-Za-z][A-Za-z0-9-]*|/?>)' // 2 tag
  r'|("[^"\n]*"?|'
  r"'[^'\n]*'?)", // 3 valore
);

/// Il [code] diviso in pezzi colorati per [language]. Un linguaggio che non
/// conosce resta un pezzo solo, semplice.
List<CodeToken> highlightCode(String code, String? language) {
  final family = _familyOf(language);
  if (family == _Family.none || code.isEmpty) {
    return [CodeToken(code, CodeTokenKind.plain)];
  }
  // Un blocco enorme (un file letto per intero) non vale migliaia di span:
  // oltre questa soglia resta testo semplice.
  if (code.length > 60000) return [CodeToken(code, CodeTokenKind.plain)];
  final tokens = <CodeToken>[];
  var last = 0;
  void plain(int end) {
    if (end > last) {
      tokens.add(CodeToken(code.substring(last, end), CodeTokenKind.plain));
    }
  }

  final pattern = switch (family) {
    _Family.cLike => _cLike,
    _Family.hash => _hash,
    _Family.json => _json,
    _Family.markup => _markup,
    _Family.none => _cLike,
  };
  for (final m in pattern.allMatches(code)) {
    if (m.end == m.start) continue;
    plain(m.start);
    final text = m.group(0)!;
    final kind = switch (family) {
      _Family.json =>
        m.group(1) != null
            ? CodeTokenKind.tag
            : m.group(2) != null
            ? CodeTokenKind.string
            : m.group(3) != null
            ? CodeTokenKind.number
            : CodeTokenKind.keyword,
      _Family.markup =>
        m.group(1) != null
            ? CodeTokenKind.comment
            : m.group(2) != null
            ? CodeTokenKind.tag
            : CodeTokenKind.string,
      _ =>
        m.group(1) != null
            ? CodeTokenKind.comment
            : m.group(2) != null
            ? CodeTokenKind.string
            : m.group(3) != null
            ? CodeTokenKind.number
            : _nameKind(text, family),
    };
    tokens.add(CodeToken(text, kind));
    last = m.end;
  }
  plain(code.length);
  return _merge(tokens);
}

CodeTokenKind _nameKind(String name, _Family family) {
  if (name.startsWith('@')) return CodeTokenKind.tag;
  final keywords = family == _Family.hash ? _hashKeywords : _cLikeKeywords;
  if (keywords.contains(name)) return CodeTokenKind.keyword;
  if (family == _Family.cLike &&
      name.length > 1 &&
      name.codeUnitAt(0) >= 0x41 &&
      name.codeUnitAt(0) <= 0x5A) {
    return CodeTokenKind.type;
  }
  return CodeTokenKind.plain;
}

/// I pezzi semplici di fila diventano uno: meno span da disegnare.
List<CodeToken> _merge(List<CodeToken> tokens) {
  final out = <CodeToken>[];
  for (final t in tokens) {
    if (out.isNotEmpty &&
        out.last.kind == CodeTokenKind.plain &&
        t.kind == CodeTokenKind.plain) {
      out[out.length - 1] = CodeToken(
        out.last.text + t.text,
        CodeTokenKind.plain,
      );
    } else {
      out.add(t);
    }
  }
  return out;
}

/// Un JSON scritto su una riga sola (un risultato di uno strumento MCP)
/// diventa leggibile: indentato di due spazi. Null se non è JSON, o se è
/// già su più righe (chi l'ha scritto ha scelto come mostrarlo).
String? prettyJson(String text) {
  final t = text.trim();
  if (t.length < 2 || t.contains('\n')) return null;
  final first = t[0];
  if (first != '{' && first != '[') return null;
  try {
    final value = jsonDecode(t);
    if (value is! Map && value is! List) return null;
    return const JsonEncoder.withIndent('  ').convert(value);
  } on FormatException {
    return null;
  }
}
