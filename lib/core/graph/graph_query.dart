/// A small, Obsidian-like query language over a graph's nodes, shared by
/// «Filtra», the colour groups and the search (spec F3 §6.1–6.2).
///
/// ```
/// query  = and { "OR" and } ;     "OR" upper case and alone; "or" is text
/// and    = unary { unary } ;      juxtaposition = AND, tighter than OR
/// unary  = [ "-" ] term ;         "-" stuck to its term; alone it is text
/// term   = field ":" fvalue | text ;   a field only if this graph knows it
/// fvalue = quoted | bare | "*" ;  "*" = the node has the field at all
/// text   = quoted | bare ;
/// quoted = '"' { char | '\"' } '"' ;
/// bare   = 1+ chars that are neither space nor '"' ;
/// ```
///
/// No parentheses and no regex, on purpose. Everything is case
/// insensitive: text fields match substrings, closed sets whole values, a
/// node without the field never matches (and `-field:x` takes it). A
/// `path:` value that starts with «/» matches from the start of the path,
/// as in a `.gitignore`: the code graph's paths start at the project's
/// folder (`path:/lib/` is the top `lib/`, not `pkg/lib/`). Italian
/// aliases (`type:compito`, `outcome:fallita`, …) resolve while parsing.
/// Pure Dart: no Flutter, so it runs anywhere a graph does.
library;

import 'dart:typed_data';

/// How a field compares its values.
enum QueryFieldKind {
  /// Substring of [QueryableGraph.lowerFieldOf].
  text,

  /// Whole value of [QueryableGraph.lowerFieldOf] (a closed set).
  exact,

  /// [QueryableGraph.hasType].
  type,

  /// A bit of [QueryableGraph.relationMaskOf].
  relation,
}

/// The fields of the language, and which of them each graph knows. A
/// `name:value` whose name the graph does not know is plain text
/// (`dart:io`, `fix: build`).
abstract final class QueryFields {
  static const kinds = <String, QueryFieldKind>{
    'path': QueryFieldKind.text,
    'file': QueryFieldKind.text,
    'label': QueryFieldKind.text,
    'ext': QueryFieldKind.exact,
    'outcome': QueryFieldKind.exact,
    'verdict': QueryFieldKind.exact,
    // Scritto da un'esecuzione: solo `run:*` (F4 spec §3.8).
    'run': QueryFieldKind.exact,
    'type': QueryFieldKind.type,
    'tag': QueryFieldKind.type,
    'relation': QueryFieldKind.relation,
  };

  /// The assistant's memory (runs, files, commands).
  static const memory = {
    'path',
    'file',
    'label',
    'type',
    'tag',
    'relation',
    'outcome',
    'verdict',
  };

  /// A project's code (folders, files, libraries, symbols). `run:*` is a
  /// file an agent's run wrote, `verdict:` the verdict of the last run
  /// that wrote it, with the memory's words (F4 spec §3.8): without the
  /// runs on the project's files, no file has them.
  static const code = {
    'path',
    'file',
    'ext',
    'label',
    'type',
    'tag',
    'relation',
    'run',
    'verdict',
  };

  /// `tag:` is another name for `type:`.
  static const _synonyms = {'tag': 'type'};

  /// Italian (and spaced) names for the values of the closed sets, to the
  /// lower-case canonical value. Unknown values are no error: they match
  /// nothing.
  static const aliases = <String, Map<String, String>>{
    'type': {
      'compito': 'task',
      'comando': 'command',
      'configurazione': 'config',
      'progetto': 'project',
      'nota': 'note',
      'agente': 'agent',
      'cartella': 'folder',
      'libreria': 'library',
      'simbolo': 'symbol',
      'codice': 'code',
      'documento': 'doc',
      'piattaforma': 'platform',
    },
    'relation': {
      'scritto': 'wrote',
      'eseguito': 'ran',
      'partedi': 'partof',
      'importa': 'imports',
      // Le scritture simulate di un'esecuzione di Piano (F4, D3).
      'proposto': 'proposed',
    },
    'outcome': {
      'completata': 'completed',
      'fermata': 'stopped',
      'fallita': 'failed',
      'annullata': 'cancelled',
      'interrotta': 'interrupted',
    },
    'verdict': {
      // Le parole di Agent Runs e del dettaglio (F4 §3.4); «superata» resta
      // per i filtri salvati prima.
      'passata': 'passed',
      'superata': 'passed',
      'passataconriserva': 'passedwithconditions',
      'passata con riserva': 'passedwithconditions',
      'conriserva': 'passedwithconditions',
      'con riserva': 'passedwithconditions',
      'bloccata': 'blocked',
      'fallita': 'failed',
    },
  };
}

/// A graph the language can look into: one row per node, by index. The
/// adapters compute their lower-case strings once per graph, so a query
/// over 11k nodes stays within a few milliseconds.
abstract interface class QueryableGraph {
  int get nodeCount;

  /// The fields this graph knows, lower case (a subset of
  /// [QueryFields.kinds]): [QueryFields.memory] or [QueryFields.code].
  Set<String> get fields;

  /// What bare text looks into, lower case (label, path, …; parts joined
  /// by a NUL so a match never straddles two of them).
  String lowerTextOf(int node);

  /// A text or exact field of [node], lower case and, for `path`,
  /// normalised by [normalizeQueryPath]; null when the node lacks it.
  String? lowerFieldOf(int node, String field);

  /// Whether [node] is of the canonical lower-case [type].
  bool hasType(int node, String type);

  /// The relations of the edges touching [node], one bit each.
  int relationMaskOf(int node);

  /// The bit of the canonical lower-case [relation] in
  /// [relationMaskOf], or −1 when this graph has no such relation.
  int relationBit(String relation);
}

/// A path as queries compare it: `\` → `/`, without a leading `./`, lower
/// case.
String normalizeQueryPath(String path) {
  var p = path.replaceAll(r'\', '/').toLowerCase();
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  return p;
}

/// What went wrong in a query, at which character of the source.
class GraphQueryError {
  const GraphQueryError(this.message, this.offset);

  /// Short and in Italian: it shows under the field.
  final String message;
  final int offset;

  @override
  String toString() => 'GraphQueryError($offset: $message)';
}

/// One condition on a node.
sealed class QueryTerm {
  const QueryTerm({required this.negated});

  /// `-term`: the node matches when the condition does not hold.
  final bool negated;
}

/// Bare or quoted text: a substring of [QueryableGraph.lowerTextOf].
final class TextTerm extends QueryTerm {
  const TextTerm(this.value, {super.negated = false});

  /// Lower case.
  final String value;

  @override
  String toString() => '${negated ? '-' : ''}${_quote(value)}';
}

/// `field:value` or `field:*`.
final class FieldTerm extends QueryTerm {
  const FieldTerm(this.field, this.value, {super.negated = false});

  /// Canonical name (`tag` is `type`).
  final String field;

  /// Lower case, aliases resolved, paths normalised; null for `*` (the
  /// node has the field, whatever its value).
  final String? value;

  QueryFieldKind get kind => QueryFields.kinds[field]!;

  @override
  String toString() =>
      '${negated ? '-' : ''}$field:${value == null ? '*' : _quote(value!)}';
}

String _quote(String value) => '"${value.replaceAll('"', r'\"')}"';

/// A parsed query: OR of ANDs of terms, or the first error in it.
class GraphQuery {
  const GraphQuery._(this.source, this.clauses, this.error);

  /// Parses [source] for a graph that knows [fields]; never throws. A
  /// query in error keeps the first error, left to right, and takes
  /// nothing.
  factory GraphQuery.parse(String source, {required Set<String> fields}) {
    try {
      return GraphQuery._(source, _Parser(source, fields).parse(), null);
    } on GraphQueryError catch (e) {
      return GraphQuery._(source, const [], e);
    }
  }

  final String source;

  /// Each clause is an AND of its terms; the query is the OR of its
  /// clauses. Empty for an empty (or blank) query, which takes everything.
  final List<List<QueryTerm>> clauses;

  final GraphQueryError? error;

  bool get isValid => error == null;

  /// Valid and without terms: the query takes every node.
  bool get isEmpty => isValid && clauses.isEmpty;

  /// The canonical fields its terms name (`tag:` is `type`): what the
  /// query depends on besides the text, e.g. the runs on a code graph's
  /// files (`run`, `verdict`). Empty for a query in error.
  Set<String> get namedFields => {
    for (final clause in clauses)
      for (final term in clause)
        if (term is FieldTerm) term.field,
  };

  /// The query in canonical form: terms quoted, lower case, aliases
  /// resolved (`type:"task"`, `-outcome:*`, `"a" OR "b"`).
  @override
  String toString() =>
      isValid ? clauses.map((c) => c.join(' ')).join(' OR ') : error.toString();
}

class _Parser {
  _Parser(this.s, this.fields);

  final String s;
  final Set<String> fields;
  int i = 0;

  static bool _space(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
  static const _quoteChar = 0x22; // "
  static const _minus = 0x2D; // -

  List<List<QueryTerm>> parse() {
    final clauses = <List<QueryTerm>>[];
    var current = <QueryTerm>[];
    int? lastOr; // offset of an OR still waiting for its right side
    while (true) {
      while (i < s.length && _space(s.codeUnitAt(i))) {
        i++;
      }
      if (i >= s.length) break;
      final start = i;
      if (_isOr()) {
        if (lastOr != null) throw GraphQueryError('Due OR di fila', start);
        if (current.isEmpty) {
          throw GraphQueryError('OR senza niente prima', start);
        }
        clauses.add(current);
        current = <QueryTerm>[];
        lastOr = start;
        i += 2;
        continue;
      }
      current.add(_unary());
      lastOr = null;
    }
    if (lastOr != null) throw GraphQueryError('OR senza niente dopo', lastOr);
    if (current.isNotEmpty) clauses.add(current);
    return clauses;
  }

  /// `OR`, alone: followed by a space or the end.
  bool _isOr() =>
      s.startsWith('OR', i) &&
      (i + 2 == s.length || _space(s.codeUnitAt(i + 2)));

  QueryTerm _unary() {
    var negated = false;
    if (s.codeUnitAt(i) == _minus &&
        i + 1 < s.length &&
        !_space(s.codeUnitAt(i + 1))) {
      negated = true;
      i++;
    }
    if (s.codeUnitAt(i) == _quoteChar) {
      return TextTerm(_quoted().toLowerCase(), negated: negated);
    }
    final start = i;
    final bare = _bare();
    final colon = bare.indexOf(':');
    if (colon > 0) {
      final name = bare.substring(0, colon).toLowerCase();
      if (fields.contains(name)) {
        final field = QueryFields._synonyms[name] ?? name;
        var raw = bare.substring(colon + 1);
        if (raw == '*') return FieldTerm(field, null, negated: negated);
        if (raw.isEmpty && i < s.length && s.codeUnitAt(i) == _quoteChar) {
          raw = _quoted();
        }
        if (raw.isEmpty) {
          throw GraphQueryError('Manca il valore dopo «$name:»', start);
        }
        return FieldTerm(field, _canonical(field, raw), negated: negated);
      }
    }
    return TextTerm(bare.toLowerCase(), negated: negated);
  }

  /// Bare chars up to a space, a quote or the end.
  String _bare() {
    final start = i;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (_space(c) || c == _quoteChar) break;
      i++;
    }
    return s.substring(start, i);
  }

  /// A quoted string starting at [i]; `\"` is a quote, any other backslash
  /// stays (Windows paths).
  String _quoted() {
    final start = i;
    final out = StringBuffer();
    i++; // the opening quote
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x5C && i + 1 < s.length && s.codeUnitAt(i + 1) == _quoteChar) {
        out.writeCharCode(_quoteChar);
        i += 2;
        continue;
      }
      if (c == _quoteChar) {
        i++;
        return out.toString();
      }
      out.writeCharCode(c);
      i++;
    }
    throw GraphQueryError('Virgolette non chiuse', start);
  }

  static String _canonical(String field, String raw) {
    final lower = raw.toLowerCase();
    if (field == 'path') return normalizeQueryPath(lower);
    if (field == 'ext') {
      return lower.startsWith('.') ? lower.substring(1) : lower;
    }
    return QueryFields.aliases[field]?[lower] ?? lower;
  }
}

/// One byte per node of [g]: 1 when [q] takes it. A query in error takes
/// nothing; an empty one takes everything.
Uint8List evaluate(GraphQuery q, QueryableGraph g) {
  final n = g.nodeCount;
  final out = Uint8List(n);
  if (!q.isValid) return out;
  if (q.clauses.isEmpty) return out..fillRange(0, n, 1);
  // Bit di ogni relazione nominata: si chiede al grafo una volta sola.
  final bits = <String, int>{};
  for (final clause in q.clauses) {
    for (final t in clause) {
      if (t is FieldTerm && t.kind == QueryFieldKind.relation) {
        final v = t.value;
        if (v != null) bits[v] = g.relationBit(v);
      }
    }
  }
  bool holds(QueryTerm t, int node) {
    final hit = switch (t) {
      TextTerm(:final value) => g.lowerTextOf(node).contains(value),
      FieldTerm(:final field, :final value, :final kind) => switch (kind) {
        QueryFieldKind.text => switch (g.lowerFieldOf(node, field)) {
          null => false,
          final f =>
            value == null ||
                (field == 'path' && value.startsWith('/')
                    ? f.startsWith(value)
                    : f.contains(value)),
        },
        QueryFieldKind.exact => switch (g.lowerFieldOf(node, field)) {
          null => false,
          final f => value == null || f == value,
        },
        // Ogni nodo ha un tipo: `type:*` li prende tutti.
        QueryFieldKind.type => value == null || g.hasType(node, value),
        QueryFieldKind.relation => switch (value) {
          null => g.relationMaskOf(node) != 0,
          final v =>
            bits[v]! >= 0 && (g.relationMaskOf(node) >> bits[v]!) & 1 == 1,
        },
      },
    };
    return hit != t.negated;
  }

  for (var node = 0; node < n; node++) {
    for (final clause in q.clauses) {
      var all = true;
      for (final t in clause) {
        if (!holds(t, node)) {
          all = false;
          break;
        }
      }
      if (all) {
        out[node] = 1;
        break;
      }
    }
  }
  return out;
}

/// An example under a query field: the text a tap puts in the field, and
/// what it does, in a few Italian words.
class QuerySuggestion {
  const QuerySuggestion(this.text, this.hint);

  final String text;
  final String hint;

  /// The fields [text] names (`type:compito -outcome:*` → type, outcome).
  Set<String> get fields => {
    for (final m in _fieldName.allMatches(text)) m.group(1)!.toLowerCase(),
  };

  static final _fieldName = RegExp(r'(?:^|\s)-?([A-Za-z]+):');

  @override
  bool operator ==(Object other) =>
      other is QuerySuggestion && other.text == text && other.hint == hint;

  @override
  int get hashCode => Object.hash(text, hint);
}

/// The [examples] a graph that knows [fields] can use, in their order: the
/// suggestions under a query field come from the graph's own fields.
List<QuerySuggestion> suggestionsFor(
  Set<String> fields,
  List<QuerySuggestion> examples,
) => [
  for (final e in examples)
    if (fields.containsAll(e.fields)) e,
];
