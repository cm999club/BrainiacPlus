import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:flutter_test/flutter_test.dart';

/// A graph made of rows: every node is a map of lower-case field values,
/// plus a 'text' (what bare text looks into), a set of types and a set of
/// relations. Enough to drive [evaluate] without any real adapter.
class _RowGraph implements QueryableGraph {
  _RowGraph(this.rows, {Set<String>? fields})
    : fields = fields ?? QueryFields.memory;

  final List<Map<String, Object>> rows;

  @override
  final Set<String> fields;

  static const _relations = ['wrote', 'ran', 'partof', 'imports'];

  @override
  int get nodeCount => rows.length;

  @override
  String lowerTextOf(int node) => rows[node]['text'] as String? ?? '';

  @override
  String? lowerFieldOf(int node, String field) => rows[node][field] as String?;

  @override
  bool hasType(int node, String type) =>
      (rows[node]['types'] as Set<String>? ?? const {}).contains(type);

  @override
  int relationMaskOf(int node) {
    var mask = 0;
    for (final r in rows[node]['relations'] as Set<String>? ?? const {}) {
      mask |= 1 << _relations.indexOf(r);
    }
    return mask;
  }

  @override
  int relationBit(String relation) => _relations.indexOf(relation);
}

GraphQuery _parse(String source, {Set<String>? fields}) =>
    GraphQuery.parse(source, fields: fields ?? QueryFields.memory);

/// The nodes of [g] that [source] takes, by index.
List<int> _hits(String source, _RowGraph g) {
  final mask = evaluate(_parse(source, fields: g.fields), g);
  return [
    for (var i = 0; i < mask.length; i++)
      if (mask[i] == 1) i,
  ];
}

void main() {
  group('parse', () {
    // source → the query in canonical form, or the error and its offset.
    const table = <String, String>{
      '': '',
      '"a b"': '"a b"',
      'a b': '"a" "b"',
      'dart:io': '"dart:io"',
      'package:flutter': '"package:flutter"',
      'fix: build': '"fix:" "build"',
      'path:/home/x/': 'path:"/home/x/"',
      'outcome:*': 'outcome:*',
      '-outcome:*': '-outcome:*',
      '-': '"-"',
      '- a': '"-" "a"',
      '-a': '-"a"',
      '-"a b"': '-"a b"',
      'a OR b': '"a" OR "b"',
      'a b OR c': '"a" "b" OR "c"',
      'a or b': '"a" "or" "b"',
      '"OR"': '"or"',
      // OR è un operatore solo da solo: una parola che ne comincia è testo.
      'ORDER': '"order"',
      'a ORb': '"a" "orb"',
      'Path:LIB': 'path:"lib"',
      'tag:compito': 'type:"task"',
      'outcome:"*"': 'outcome:"*"',
      'verdict:"con riserva"': 'verdict:"passedwithconditions"',
      r'"say \"hi\""': r'"say \"hi\""',
      r'"lib\core"': r'"lib\core"',
      'a"b c"': '"a" "b c"',
      'ext:dart': '"ext:dart"',
    };
    for (final MapEntry(key: source, value: canonical) in table.entries) {
      test('«$source» → «$canonical»', () {
        final q = _parse(source);
        expect(q.error, isNull, reason: q.error?.message);
        expect(q.toString(), canonical);
      });
    }

    const errors = <String, int>{
      '"aperta': 0,
      'a "aperta': 2,
      'path:': 0,
      'a -path:': 3,
      'path:""': 0,
      'OR a': 0,
      'a OR': 2,
      'a OR OR b': 5,
      'OR': 0,
    };
    for (final MapEntry(key: source, value: offset) in errors.entries) {
      test('«$source» is an error at $offset', () {
        final q = _parse(source);
        expect(q.isValid, isFalse);
        expect(q.error!.offset, offset);
        expect(q.error!.message, isNotEmpty);
      });
    }

    test('the messages say what is wrong, in Italian', () {
      expect(_parse('"aperta').error!.message, 'Virgolette non chiuse');
      expect(_parse('path:').error!.message, 'Manca il valore dopo «path:»');
      expect(_parse('OR a').error!.message, 'OR senza niente prima');
      expect(_parse('a OR').error!.message, 'OR senza niente dopo');
      expect(_parse('a OR OR b').error!.message, 'Due OR di fila');
    });

    test('a field is a field only for a graph that knows it', () {
      expect(
        _parse('ext:dart', fields: QueryFields.code).toString(),
        'ext:"dart"',
      );
      expect(
        _parse('outcome:failed', fields: QueryFields.code).toString(),
        '"outcome:failed"',
      );
      // Non è un campo del codice: «outcome:» resta testo, non un errore.
      expect(_parse('outcome:', fields: QueryFields.code).isValid, isTrue);
    });

    test('paths lose backslashes and a leading ./', () {
      expect(_parse(r'path:.\lib\core').toString(), 'path:"lib/core"');
      expect(_parse('path:./lib/').toString(), 'path:"lib/"');
      expect(_parse('file:Main.DART').toString(), 'file:"main.dart"');
    });

    test('an ext value loses its dot', () {
      expect(
        _parse('ext:.Dart', fields: QueryFields.code).toString(),
        'ext:"dart"',
      );
    });

    test('empty and blank queries are valid and empty', () {
      expect(_parse('').isEmpty, isTrue);
      expect(_parse('   ').isEmpty, isTrue);
      expect(_parse('a').isEmpty, isFalse);
      expect(_parse('"aperta').isEmpty, isFalse);
    });
  });

  group('evaluate', () {
    final g = _RowGraph([
      {'text': 'build app', 'label': 'build app'}, // 0
      {'text': 'build ui', 'label': 'build ui'}, // 1
      {'text': 'test'}, // 2
      {
        'text': 'release',
        'outcome': 'failed',
        'types': {'task'},
      }, // 3
      {
        'text': 'deploy',
        'outcome': 'completed',
        'verdict': 'passedwithconditions',
        'types': {'task'},
        'relations': {'wrote'},
      }, // 4
      {
        'text': 'main.dart\u0000lib/core/main.dart',
        'path': 'lib/core/main.dart',
        'file': 'main.dart',
        'types': {'file'},
        'relations': {'wrote'},
      }, // 5
      {
        'text': 'canary',
        'verdict': 'passed',
        'types': {'task'},
      }, // 6
    ]);

    test('the empty query takes everything', () {
      expect(_hits('', g), [0, 1, 2, 3, 4, 5, 6]);
    });

    test('juxtaposition is AND, and binds tighter than OR', () {
      expect(_hits('build app', g), [0]);
      expect(_hits('build app OR test', g), [0, 2]);
      expect(_hits('test OR build app', g), [0, 2]);
    });

    test('a minus negates its term only', () {
      expect(_hits('build -app', g), [1]);
      expect(_hits('-build', g), [2, 3, 4, 5, 6]);
    });

    test('a lower-case or is text', () {
      expect(_hits('build or app', g), isEmpty);
    });

    test('nothing is case sensitive', () {
      expect(_hits('BUILD App', g), [0]);
      expect(_hits('OUTCOME:FAILED', g), [3]);
      expect(_hits('PATH:LIB/Core', g), [5]);
    });

    test('a backslash path matches the slash path', () {
      expect(_hits(r'path:lib\core', g), [5]);
    });

    test('a path: value that starts with «/» matches from the start of the '
        'path, as in a .gitignore', () {
      final paths = _RowGraph([
        {'text': '', 'path': '/lib/a.dart'}, // 0
        {'text': '', 'path': '/pkg/lib/b.dart'}, // 1
        {'text': '', 'path': 'lib/c.dart'}, // 2
      ]);
      expect(_hits('path:lib/', paths), [0, 1, 2]);
      expect(_hits('path:/lib/', paths), [0]);
      expect(_hits('-path:/lib/', paths), [1, 2]);
      // Solo il campo path: il testo resta una sottostringa.
      expect(_hits('path:/home/x/', paths), isEmpty);
    });

    test('aliases: outcome:fallita = failed, type:compito = task, '
        'verdict:"con riserva" = passedWithConditions', () {
      expect(_hits('outcome:fallita', g), _hits('outcome:failed', g));
      expect(_hits('outcome:fallita', g), [3]);
      expect(_hits('type:compito', g), [3, 4, 6]);
      expect(_hits('verdict:"con riserva"', g), [4]);
      expect(_hits('verdict:conriserva', g), [4]);
    });

    test('closed sets compare whole values, text fields substrings', () {
      expect(_hits('verdict:passed', g), [6]);
      expect(_hits('label:buil', g), [0, 1]);
      expect(_hits('path:core/', g), [5]);
      expect(_hits('file:main', g), [5]);
      expect(_hits('outcome:fail', g), isEmpty);
    });

    test('an unknown value of a closed set takes nothing, without error', () {
      final q = _parse('outcome:boh');
      expect(q.isValid, isTrue);
      expect(_hits('outcome:boh', g), isEmpty);
      expect(_hits('type:boh', g), isEmpty);
      expect(_hits('relation:boh', g), isEmpty);
    });

    test('a node without the field does not match; negated, it does', () {
      expect(_hits('outcome:failed', g), [3]);
      expect(_hits('-outcome:failed', g), [0, 1, 2, 4, 5, 6]);
      expect(_hits('outcome:*', g), [3, 4]);
      expect(_hits('-outcome:*', g), [0, 1, 2, 5, 6]);
      expect(_hits('type:task -outcome:*', g), [6]);
    });

    test('relation: reads the mask', () {
      expect(_hits('relation:wrote', g), [4, 5]);
      expect(_hits('relation:scritto', g), [4, 5]);
      expect(_hits('relation:ran', g), isEmpty);
      expect(_hits('relation:*', g), [4, 5]);
      expect(_hits('-relation:*', g), [0, 1, 2, 3, 6]);
    });

    test('a query in error takes nothing', () {
      expect(_hits('"aperta', g), isEmpty);
      expect(_hits('a OR', g), isEmpty);
    });

    test('the mask has one byte per node', () {
      final mask = evaluate(_parse('build'), g);
      expect(mask, isA<Uint8List>());
      expect(mask.length, g.nodeCount);
    });
  });

  group('suggestions', () {
    const examples = [
      QuerySuggestion('type:compito', 'solo le run'),
      QuerySuggestion('type:compito -outcome:*', 'run senza dati'),
      QuerySuggestion('ext:dart', 'file Dart'),
      QuerySuggestion('path:lib/', 'sotto lib/'),
    ];

    test('only the examples whose fields the graph knows', () {
      expect(
        [for (final s in suggestionsFor(QueryFields.memory, examples)) s.text],
        ['type:compito', 'type:compito -outcome:*', 'path:lib/'],
      );
      expect(
        [for (final s in suggestionsFor(QueryFields.code, examples)) s.text],
        ['type:compito', 'ext:dart', 'path:lib/'],
      );
    });

    test('a suggestion knows its fields', () {
      expect(const QuerySuggestion('type:compito -outcome:*', '').fields, {
        'type',
        'outcome',
      });
    });
  });
}
