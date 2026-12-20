import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/graph_filter.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:flutter_test/flutter_test.dart';

/// A graph of named nodes, each with a type: enough for the filters.
class _Graph implements QueryableGraph {
  _Graph(this.names, this.types);

  final List<String> names;
  final List<String> types;

  @override
  int get nodeCount => names.length;

  @override
  Set<String> get fields => QueryFields.memory;

  @override
  String lowerTextOf(int node) => names[node];

  @override
  String? lowerFieldOf(int node, String field) =>
      field == 'label' ? names[node] : null;

  @override
  bool hasType(int node, String type) => types[node] == type;

  @override
  int relationMaskOf(int node) => 0;

  @override
  int relationBit(String relation) => -1;
}

GraphQuery _q(String s) => GraphQuery.parse(s, fields: QueryFields.memory);

void main() {
  // run → a, run → b, a → a (self-loop), c alone, d → e.
  final g = _Graph(
    ['run', 'a', 'b', 'c', 'd', 'e'],
    ['task', 'file', 'file', 'task', 'command', 'file'],
  );
  final sources = Int32List.fromList([0, 0, 1, 4]);
  final targets = Int32List.fromList([1, 2, 1, 5]);

  List<int> excluded(String query, {bool orphans = true}) => excludedBy(
    _q(query),
    g,
    orphans: orphans,
    edgeSources: sources,
    edgeTargets: targets,
  ).toList();

  test('no filter takes nothing out', () {
    expect(excluded(''), [0, 0, 0, 0, 0, 0]);
  });

  test('«Filtra» takes out what the query does not take', () {
    expect(excluded('type:file'), [1, 0, 0, 1, 1, 0]);
    expect(excluded('-type:file'), [0, 1, 1, 0, 0, 1]);
  });

  test('a query in error takes nothing out (the settings keep the last '
      'valid one; this is the safe side)', () {
    expect(excluded('"aperta'), [0, 0, 0, 0, 0, 0]);
  });

  test('«Orfani» off takes out the nodes without an edge to a node that '
      'stays; a self-loop links nothing', () {
    expect(excluded('', orphans: false), [0, 0, 0, 1, 0, 0]);
  });

  test('orphans are counted after the other filters, as in Obsidian', () {
    // Senza «run», a e b restano senza vicini (a ha solo sé stesso).
    expect(excluded('-type:task', orphans: false), [1, 1, 1, 1, 0, 0]);
    // d resta, e no: d diventa orfano.
    expect(excluded('-label:e', orphans: false), [0, 0, 0, 1, 1, 1]);
  });
}
