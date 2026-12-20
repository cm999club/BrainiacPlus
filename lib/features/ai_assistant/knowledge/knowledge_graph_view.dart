import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/force_layout.dart';
import '../../../core/graph/graph_view_settings.dart';
import '../../../core/widgets/graph/graph_canvas.dart';
import '../../../core/widgets/graph/graph_view_model.dart';
import '../../../core/widgets/graph/keyed_graph_canvas.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'knowledge_graph.dart';
import 'knowledge_graph_controller.dart';
import 'memory_graph_model.dart';

/// Renders the shared knowledge graph as a Jarvis-style constellation: tasks,
/// the files and commands they produced, and the relations between them, laid
/// out by force and drawn as light. Makes the assistant's otherwise-invisible
/// memory tangible.
class KnowledgeGraphView extends ConsumerWidget {
  /// The graph to show; null = the whole memory ([knowledgeGraphProvider]).
  /// The knowledge screen passes the memory less what its filters take out.
  final KnowledgeGraph? graph;

  /// See [GraphConstellation.viewInsets].
  final EdgeInsets viewInsets;

  /// See [GraphConstellation.groups].
  final List<GraphGroup> groups;

  /// See [GraphConstellation.display].
  final GraphDisplay display;

  /// See [GraphConstellation.layoutParams].
  final ForceLayoutParams layoutParams;

  /// See [GraphConstellation.highlightedNodeIds].
  final Set<String>? highlightedNodeIds;

  /// See [GraphConstellation.selectedNodeId].
  final String? selectedNodeId;

  /// See [GraphConstellation.onNodeTap].
  final void Function(GraphNode node)? onNodeTap;

  /// See [GraphConstellation.nodeActions].
  final List<GraphNodeAction<GraphNode>> nodeActions;

  /// See [GraphConstellation.controller].
  final KeyedGraphController? controller;

  /// See [GraphConstellation.hiddenOf].
  final Uint8List Function(List<String> keys)? hiddenOf;

  const KnowledgeGraphView({
    super.key,
    this.graph,
    this.viewInsets = EdgeInsets.zero,
    this.groups = const [],
    this.display = const GraphDisplay(),
    this.layoutParams = const ForceLayoutParams(),
    this.highlightedNodeIds,
    this.selectedNodeId,
    this.onNodeTap,
    this.nodeActions = const [],
    this.controller,
    this.hiddenOf,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final KnowledgeGraph graph =
        this.graph ?? ref.watch(knowledgeGraphProvider);
    if (graph.nodes.isEmpty) return const _EmptyState();
    return GraphConstellation(
      graph: graph,
      highlightedNodeIds: highlightedNodeIds,
      selectedNodeId: selectedNodeId,
      onNodeTap: onNodeTap,
      nodeActions: nodeActions,
      controller: controller,
      viewInsets: viewInsets,
      groups: groups,
      display: display,
      layoutParams: layoutParams,
      hiddenOf: hiddenOf,
    );
  }
}

/// Renders any [KnowledgeGraph] as the HUD constellation. Reused by the agent
/// memory view and the per-project code map. [onNodeTap] fires when a node is
/// clicked (the memory selects it, the code map opens a file preview), and
/// [nodeActions] are what the user can do on a node (see [GraphNodeAction]).
///
/// An adapter: [KnowledgeGraph] → [MemoryGraphModel] → [KeyedGraphCanvas].
/// Nodes in id order (a deterministic seed), a force layout that pans,
/// zooms and drags. A new graph instance with the same content changes
/// nothing; one that adds or swaps nodes starts its layout from the
/// positions its nodes had, by id, so an agent run growing the graph or the
/// code map moving to another file never reshuffles what the user has
/// already seen.
class GraphConstellation extends StatefulWidget {
  final KnowledgeGraph graph;
  final void Function(GraphNode node)? onNodeTap;

  /// See [GraphCanvas.nodeActions], on the graph's nodes.
  final List<GraphNodeAction<GraphNode>> nodeActions;
  final String? selectedNodeId;

  /// The search's matches, by node id: the rest is dimmed, not hidden, and
  /// screen readers hear which is which. Null = no search. Searching never
  /// moves the map (the layout runs on the whole graph).
  final Set<String>? highlightedNodeIds;

  /// Steers the view by node id (e.g. centre a search match).
  final KeyedGraphController? controller;

  const GraphConstellation({
    super.key,
    required this.graph,
    this.onNodeTap,
    this.nodeActions = const [],
    this.selectedNodeId,
    this.highlightedNodeIds,
    this.controller,
    this.viewInsets = EdgeInsets.zero,
    this.groups = const [],
    this.display = const GraphDisplay(),
    this.layoutParams = const ForceLayoutParams(),
    this.marks,
    this.hiddenOf,
  });

  /// The nodes not painted, as a mask over the view's keys (the
  /// time-lapse's reveal, F4 spec §6.2: `GraphTimelinePlayback.unbornMask`):
  /// asked at every build with the same keys while the view stays, so a
  /// mask that keeps its instance changes nothing. Null = all painted.
  final Uint8List Function(List<String> keys)? hiddenOf;

  /// Bands covered by what the screen lays over the map (its chips, a
  /// panel): see [GraphCanvas.viewInsets].
  final EdgeInsets viewInsets;

  /// What agents' runs left on the nodes, by node id: `RunTone.index + 1`
  /// (see [GraphViewModel.marks]), the white ring and the tone's badge (F4
  /// spec §5.2, the code map). Null = no marks, the map of before. A
  /// change repaints and never moves the map.
  final Map<String, int>? marks;

  /// Colour groups (spec F3 §6.4): the first that takes a node paints it,
  /// and while one paints the rest goes neutral. A change repaints the
  /// nodes and never moves the map.
  final List<GraphGroup> groups;

  /// The panel's «Display»: see [GraphCanvas.display].
  final GraphDisplay display;

  /// The layout's forces: see [GraphCanvas.layoutParams].
  final ForceLayoutParams layoutParams;

  @override
  State<GraphConstellation> createState() => _GraphConstellationState();
}

class _GraphConstellationState extends State<GraphConstellation> {
  late MemoryGraphModel _model;

  Set<String>? _maskFor;
  GraphViewModel? _maskView;
  Uint8List? _mask;

  @override
  void initState() {
    super.initState();
    _model = MemoryGraphModel.of(
      widget.graph,
      groups: widget.groups,
      marks: widget.marks,
    );
  }

  @override
  void didUpdateWidget(GraphConstellation old) {
    super.didUpdateWidget(old);
    if (identical(old.graph, widget.graph) &&
        listEquals(old.groups, widget.groups) &&
        mapEquals(old.marks, widget.marks)) {
      return;
    }
    final next = MemoryGraphModel.of(
      widget.graph,
      groups: widget.groups,
      marks: widget.marks,
    );
    // Stesso grafo, istanza nuova (la mappa del codice si ricostruisce a
    // ogni build): la vista resta, i nodi si aggiornano (props). Il resto
    // (layout tenuto o portato per id) lo decide il canvas per chiave.
    _model = next.view.sameContent(_model.view)
        ? _model.withNodes(next.nodes)
        : next;
  }

  /// The search mask over the view: a new list only when the matches or
  /// the view change (the canvas reads it as immutable).
  Uint8List? _highlighted() {
    final matches = widget.highlightedNodeIds;
    if (matches == null) return null;
    final view = _model.view;
    if (identical(matches, _maskFor) && identical(view, _maskView)) {
      return _mask;
    }
    final keys = view.keys;
    final mask = Uint8List(keys.length);
    for (var i = 0; i < keys.length; i++) {
      if (matches.contains(keys[i])) mask[i] = 1;
    }
    _maskFor = matches;
    _maskView = view;
    return _mask = mask;
  }

  /// The node at index [i] of the view shown now.
  GraphNode _nodeAt(int i) => _model.nodes[i];

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onNodeTap;
    return KeyedGraphCanvas(
      model: _model.view,
      selectedKey: widget.selectedNodeId,
      highlighted: _highlighted(),
      onNodeTap: onTap == null ? null : (i) => onTap(_nodeAt(i)),
      nodeActions: [for (final a in widget.nodeActions) a.on<int>(_nodeAt)],
      controller: widget.controller,
      viewInsets: widget.viewInsets,
      display: widget.display,
      layoutParams: widget.layoutParams,
      hidden: widget.hiddenOf?.call(_model.view.keys),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.hub_outlined,
            size: 56,
            color: HudTheme.accent.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 16),
          const Text(
            'MEMORIA VUOTA',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Manda un compito all\'agente: i file e i comandi\nche tocca compariranno qui.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
