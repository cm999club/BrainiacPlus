import 'dart:typed_data';

import '../../../core/graph/graph_filter.dart';
import '../../../core/graph/graph_query.dart';
import '../../../core/graph/graph_view_settings.dart';
import 'knowledge_graph.dart';

/// [graph] less the nodes [filters] take out (spec F3 §6.3), with only the
/// edges between the nodes that stay; [graph] itself when they take
/// nothing out, so an unfiltered view keeps its identity. [graph] is never
/// written.
KnowledgeGraph filterMemoryGraph(KnowledgeGraph graph, GraphFilters filters) {
  final query = GraphQuery.parse(filters.query, fields: QueryFields.memory);
  if ((query.isEmpty || !query.isValid) && filters.orphans) return graph;
  final nodes = graph.nodes;
  final edges = graph.edges;
  final index = <String, int>{
    for (var i = 0; i < nodes.length; i++) nodes[i].id: i,
  };
  final sources = <int>[];
  final targets = <int>[];
  for (final e in edges) {
    final a = index[e.from];
    final b = index[e.to];
    if (a == null || b == null) continue;
    sources.add(a);
    targets.add(b);
  }
  final out = excludedBy(
    query,
    MemoryGraphQuery(nodes, edges),
    orphans: filters.orphans,
    edgeSources: Int32List.fromList(sources),
    edgeTargets: Int32List.fromList(targets),
  );
  if (!out.contains(1)) return graph;
  final kept = KnowledgeGraph();
  for (var i = 0; i < nodes.length; i++) {
    if (out[i] == 0) kept.upsertNode(nodes[i]);
  }
  for (final e in edges) {
    final a = index[e.from];
    final b = index[e.to];
    if (a == null || b == null || out[a] != 0 || out[b] != 0) continue;
    kept.addEdge(e.from, e.to, e.relation);
  }
  return kept;
}

/// The assistant's memory as a [QueryableGraph]: node `i` is `nodes[i]`
/// (pass `MemoryGraphModel.nodes` and the masks line up with the canvas).
///
/// Fields (spec F3 §6.2): bare text looks into the label and the
/// `props['path']`; `path:` and `file:` (its basename) read that path,
/// slashes normalised; `label:`; `type:` (alias `tag:`) is the node type;
/// `relation:` any edge touching the node; `outcome:` and `verdict:` the
/// run's props. Lower-case strings and relation masks are computed once,
/// here.
class MemoryGraphQuery implements QueryableGraph {
  factory MemoryGraphQuery(List<GraphNode> nodes, Iterable<GraphEdge> edges) {
    final n = nodes.length;
    final index = <String, int>{for (var i = 0; i < n; i++) nodes[i].id: i};
    final masks = List<int>.filled(n, 0);
    for (final e in edges) {
      final a = index[e.from];
      final b = index[e.to];
      if (a == null || b == null) continue;
      final bit = 1 << e.relation.index;
      masks[a] |= bit;
      masks[b] |= bit;
    }
    String? lowerProp(GraphNode node, String key) {
      final v = node.props[key];
      return v == null || v.isEmpty ? null : v.toLowerCase();
    }

    final labels = [for (final node in nodes) node.label.toLowerCase()];
    final paths = [
      for (final node in nodes)
        switch (node.props['path']) {
          null || '' => null,
          final p => normalizeQueryPath(p),
        },
    ];
    return MemoryGraphQuery._(
      labels: labels,
      paths: paths,
      texts: [
        for (var i = 0; i < n; i++)
          paths[i] == null ? labels[i] : '${labels[i]}\u0000${paths[i]}',
      ],
      types: [for (final node in nodes) node.type.name.toLowerCase()],
      outcomes: [for (final node in nodes) lowerProp(node, 'outcome')],
      verdicts: [for (final node in nodes) lowerProp(node, 'verdict')],
      masks: masks,
    );
  }

  MemoryGraphQuery._({
    required List<String> labels,
    required List<String?> paths,
    required List<String> texts,
    required List<String> types,
    required List<String?> outcomes,
    required List<String?> verdicts,
    required List<int> masks,
  }) : _labels = labels,
       _paths = paths,
       _texts = texts,
       _types = types,
       _outcomes = outcomes,
       _verdicts = verdicts,
       _masks = masks;

  final List<String> _labels;
  final List<String?> _paths;
  final List<String> _texts;
  final List<String> _types;
  final List<String?> _outcomes;
  final List<String?> _verdicts;
  final List<int> _masks;

  /// What the memory's query fields offer on focus (spec F3 §6.1).
  static const suggestions = [
    QuerySuggestion('type:compito', 'solo le run'),
    QuerySuggestion('outcome:fallita', 'run fallite'),
    // `-outcome:*` da solo prende anche file e comandi, che l'esito non
    // l'hanno mai: con `type:compito` resta «run senza dati».
    QuerySuggestion('type:compito -outcome:*', 'run senza dati'),
    QuerySuggestion('relation:scritto', 'file scritti e chi li ha scritti'),
    QuerySuggestion('path:lib/', 'file sotto lib/'),
  ];

  /// Relation names as the language spells them, to their bit.
  static final Map<String, int> _relationBits = {
    for (final r in EdgeRelation.values)
      if (r != EdgeRelation.unknown) r.name.toLowerCase(): r.index,
  };

  @override
  int get nodeCount => _labels.length;

  @override
  Set<String> get fields => QueryFields.memory;

  @override
  String lowerTextOf(int node) => _texts[node];

  @override
  String? lowerFieldOf(int node, String field) => switch (field) {
    'label' => _labels[node],
    'path' => _paths[node],
    'file' => switch (_paths[node]) {
      null => null,
      final p => p.substring(p.lastIndexOf('/') + 1),
    },
    'outcome' => _outcomes[node],
    'verdict' => _verdicts[node],
    _ => null,
  };

  @override
  bool hasType(int node, String type) => _types[node] == type;

  @override
  int relationMaskOf(int node) => _masks[node];

  @override
  int relationBit(String relation) => _relationBits[relation] ?? -1;
}
