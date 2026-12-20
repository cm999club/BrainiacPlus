import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../core/graph/graph_groups.dart';
import '../../../core/graph/graph_topology.dart';
import '../../../core/graph/graph_view_settings.dart';
import '../../../core/graph/local_graph.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../../core/widgets/graph/graph_view_model.dart';
import 'agent_run_info.dart';
import 'knowledge_graph.dart';
import 'memory_graph_query.dart';

/// A [KnowledgeGraph] as a graph view: one node per graph node, keyed by
/// its id and in id order (a deterministic seed), styled by its type, with
/// a spoken label for screen readers; edges to a node the graph lacks are
/// dropped, and every other one points from its source to its target (an
/// arrow at the file a run wrote, the command it ran).
///
/// With colour [groups] (spec F3 §6.4) the first group that takes a node
/// gives it its colour, and while any group paints, the nodes no group
/// takes go [GraphNodeStyle.rest]; the glyph always says the type. Groups
/// change styles only: the same graph with other groups is the same layout.
///
/// With `marks` (F4 spec §5.2: the code map's files agents wrote) the nodes
/// they name, by id, carry them into [GraphViewModel.marks]: the ring and
/// the badge. Marks repaint, they never change the layout either.
@immutable
class MemoryGraphModel {
  const MemoryGraphModel._(this.nodes, this.view);

  factory MemoryGraphModel.of(
    KnowledgeGraph graph, {
    List<GraphGroup> groups = const [],
    Map<String, int>? marks,
  }) {
    final nodes = graph.nodes..sort((a, b) => a.id.compareTo(b.id));
    final keys = [for (final n in nodes) n.id];
    final index = {for (var i = 0; i < keys.length; i++) keys[i]: i};
    final sources = <int>[];
    final targets = <int>[];
    for (final e in graph.edges) {
      final a = index[e.from];
      final b = index[e.to];
      if (a == null || b == null) continue;
      sources.add(a);
      targets.add(b);
    }
    final winners = groups.isEmpty
        ? null
        : groupWinners(groups, MemoryGraphQuery(nodes, graph.edges));
    final (styles, palette) = winners == null
        ? (
            Uint8List.fromList([for (final n in nodes) n.type.index]),
            GraphNodeStyle.palette,
          )
        : _grouped(nodes, groups, winners);
    return MemoryGraphModel._(
      List.unmodifiable(nodes),
      GraphViewModel(
        keys: keys,
        labels: [for (final n in nodes) n.label],
        semanticLabels: [for (final n in nodes) semanticLabelOf(n)],
        styles: styles,
        palette: palette,
        edgeSources: Int32List.fromList(sources),
        edgeTargets: Int32List.fromList(targets),
        // Ogni arco della memoria va da chi agisce a cosa tocca: la run
        // scrive il file, esegue il comando. Una freccia sul secondo.
        edgeDirected: Uint8List(sources.length)
          ..fillRange(0, sources.length, edgeForward),
        marks: _marksOf(keys, marks),
      ),
    );
  }

  /// [marks] by node id (see [GraphViewModel.marks]: `RunTone.index + 1`)
  /// as a column in [keys]' order; ids the graph lacks are ignored. Null
  /// when no node is marked: the view of a map without runs stays the one
  /// it was.
  static Uint8List? _marksOf(List<String> keys, Map<String, int>? marks) {
    if (marks == null || marks.isEmpty) return null;
    final column = Uint8List(keys.length);
    var any = false;
    for (var i = 0; i < keys.length; i++) {
      final mark = marks[keys[i]];
      if (mark == null || mark == 0) continue;
      column[i] = mark;
      any = true;
    }
    return any ? column : null;
  }

  /// Styles and palette when groups paint: one style per distinct colour ×
  /// glyph. The canvas paints its styles in palette order, so the rest
  /// comes first and the groups after it from the last to the first: the
  /// first group, the one that wins, is drawn on top.
  static (Uint8List, List<GraphNodeStyle>) _grouped(
    List<GraphNode> nodes,
    List<GraphGroup> groups,
    Int32List winners,
  ) {
    // Strato di pittura di un nodo: 0 il resto, poi i gruppi dall'ultimo.
    int layer(int i) => winners[i] < 0 ? 0 : groups.length - winners[i];
    final order = List<int>.generate(nodes.length, (i) => i)
      ..sort((a, b) {
        final d = layer(a) - layer(b);
        return d != 0 ? d : nodes[a].type.index - nodes[b].type.index;
      });
    final palette = <GraphNodeStyle>[];
    final index = <GraphNodeStyle, int>{};
    final styles = Uint8List(nodes.length);
    for (final i in order) {
      final type = GraphNodeStyle.of(nodes[i].type);
      final w = winners[i];
      final style = GraphNodeStyle.grouped(
        w < 0 ? GraphNodeStyle.rest : Color(groups[w].argb),
        type,
      );
      styles[i] = index.putIfAbsent(style, () {
        palette.add(style);
        return palette.length - 1;
      });
    }
    return (styles, List.unmodifiable(palette));
  }

  /// What a screen reader says for [node]: its kind in Italian, its name in
  /// quotes and, for a run, its outcome and the day it started — «run
  /// fallita, “build app”, 08/10/2026», «file, “main.dart”».
  static String semanticLabelOf(GraphNode node) {
    final kind = switch (node.type) {
      NodeType.task => 'run ${outcomeName(node.props['outcome'])}',
      NodeType.file => 'file',
      NodeType.config => 'configurazione',
      NodeType.command => 'comando',
      NodeType.agent => 'agente',
      NodeType.project => 'progetto',
      NodeType.note => 'nota',
      NodeType.unknown => 'nodo',
    };
    final day = node.type == NodeType.task ? dayOf(node) : null;
    return [kind, '“${node.label}”', ?day].join(', ');
  }

  /// Each type as the legend, the info bar and the card name it.
  static const typeNames = {
    NodeType.task: 'COMPITO',
    NodeType.file: 'FILE',
    NodeType.config: 'CONFIGURAZIONE',
    NodeType.command: 'COMANDO',
    NodeType.agent: 'AGENTE',
    NodeType.project: 'PROGETTO',
    NodeType.note: 'NOTA',
    NodeType.unknown: 'ALTRO',
  };

  /// A run's [outcome] in Italian, lower case: «fallita», «senza esito».
  static String outcomeName(String? outcome) =>
      _outcomes[outcome] ?? 'senza esito';

  /// The day [node] started (dd/MM/yyyy, local time), or null.
  static String? dayOf(GraphNode node) => _day(node.props['startedAt']);

  /// «1 collegamento», «3 collegamenti».
  static String linksText(int links) =>
      '$links ${links == 1 ? 'collegamento' : 'collegamenti'}';

  static const _outcomes = {
    'completed': 'completata',
    'failed': 'fallita',
    'stopped': 'fermata',
    'cancelled': 'annullata',
    'interrupted': 'interrotta',
  };

  /// dd/MM/yyyy in local time, or null when [iso] is missing or unreadable.
  static String? _day(String? iso) {
    final at = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (at == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(at.day)}/${two(at.month)}/${at.year}';
  }

  /// [nodes] in the memory's rank (spec §5): runs first, the latest first
  /// — the one that **ended** last (F4 spec, D16), compared as instants, so
  /// UTC and old local times sort together — a run without a start date
  /// after the dated ones, then the most linked, then by id. Search results
  /// are walked in this order.
  static List<GraphNode> byRank(
    KnowledgeGraph graph,
    Iterable<GraphNode> nodes,
  ) {
    final degree = <String, int>{};
    for (final e in graph.edges) {
      if (e.from == e.to) continue;
      degree[e.from] = (degree[e.from] ?? 0) + 1;
      degree[e.to] = (degree[e.to] ?? 0) + 1;
    }
    final ended = {
      for (final n in nodes)
        if (n.type == NodeType.task) n.id: AgentRunInfo.fromNode(n).endedAt,
    };
    int rank(GraphNode a, GraphNode b) {
      final runA = a.type == NodeType.task;
      final runB = b.type == NodeType.task;
      if (runA != runB) return runA ? -1 : 1;
      if (runA) {
        final sa = ended[a.id];
        final sb = ended[b.id];
        if (sa != null || sb != null) {
          if (sa == null) return 1;
          if (sb == null) return -1;
          final c = sb.compareTo(sa);
          if (c != 0) return c;
        }
      }
      final d = (degree[b.id] ?? 0) - (degree[a.id] ?? 0);
      return d != 0 ? d : a.id.compareTo(b.id);
    }

    return nodes.toList()..sort(rank);
  }

  /// The Vicinato of [rootId] in [graph] (spec F3 §5): the nodes within
  /// [settings]' depth, walked along the edges' direction (every edge of
  /// the memory points from → to: Uscenti from a run reaches what it
  /// wrote and ran, Entranti into a file the runs that wrote it), capped
  /// per depth plus [extra] in the memory's rank ([byRank]: the latest
  /// runs first). An empty graph when [rootId] is not in [graph].
  static MemoryLocalGraph local(
    KnowledgeGraph graph,
    String rootId,
    GraphLocalSettings settings, {
    int extra = 0,
  }) {
    final nodes = graph.nodes..sort((a, b) => a.id.compareTo(b.id));
    final index = {for (var i = 0; i < nodes.length; i++) nodes[i].id: i};
    final root = index[rootId];
    if (root == null) {
      return (graph: KnowledgeGraph(), shown: 0, reached: 0);
    }
    final edges = [
      for (final e in graph.edges)
        if (index.containsKey(e.from) && index.containsKey(e.to)) e,
    ];
    final topology = GraphTopology(
      nodes.length,
      Int32List.fromList([for (final e in edges) index[e.from]!]),
      Int32List.fromList([for (final e in edges) index[e.to]!]),
      Uint8List(edges.length)..fillRange(0, edges.length, edgeForward),
    );
    final rankOf = Int32List(nodes.length);
    final ranked = byRank(graph, nodes);
    for (var r = 0; r < ranked.length; r++) {
      rankOf[index[ranked[r].id]!] = r;
    }
    final result = localGraph(
      topology,
      LocalGraphRequest(
        roots: Int32List.fromList([root]),
        depth: settings.depth,
        incoming: settings.incoming,
        outgoing: settings.outgoing,
        neighbourLinks: settings.neighbourLinks,
        extra: extra,
      ),
      byRank: (a, b) => rankOf[a] - rankOf[b],
    );
    final kept = KnowledgeGraph();
    for (final i in result.nodes) {
      kept.upsertNode(nodes[i]);
    }
    for (final e in result.edges) {
      final edge = edges[e];
      kept.addEdge(edge.from, edge.to, edge.relation);
    }
    return (graph: kept, shown: result.shown, reached: result.reached);
  }

  /// The graph's nodes in [view] order: `nodes[i]` is node `i`.
  final List<GraphNode> nodes;
  final GraphViewModel view;

  /// The same view with [fresh] nodes (same ids, newer props).
  MemoryGraphModel withNodes(List<GraphNode> fresh) =>
      MemoryGraphModel._(fresh, view);
}

/// A Vicinato of the memory: the nodes kept around the root and the edges
/// between them, «mostrati [shown] di [reached]».
typedef MemoryLocalGraph = ({KnowledgeGraph graph, int shown, int reached});
