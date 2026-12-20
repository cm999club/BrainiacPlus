import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/graph/force_layout.dart';
import '../../../core/graph/graph_groups.dart';
import '../../../core/graph/graph_query.dart';
import '../../../core/graph/graph_timeline.dart';
import '../../../core/graph/local_graph.dart';
import '../../../core/graph/graph_view_settings.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../../core/widgets/graph/graph_canvas.dart';
import '../../../core/widgets/graph/graph_display_section.dart';
import '../../../core/widgets/graph/graph_filters_section.dart';
import '../../../core/widgets/graph/graph_forces_section.dart';
import '../../../core/widgets/graph/graph_groups_section.dart';
import '../../../core/widgets/graph/graph_info_bar.dart';
import '../../../core/widgets/graph/graph_legend.dart';
import '../../../core/widgets/graph/graph_local_strip.dart';
import '../../../core/widgets/graph/graph_panel_section.dart';
import '../../../core/widgets/graph/graph_search_row.dart';
import '../../../core/widgets/graph/graph_settings_panel.dart';
import '../../../core/widgets/graph/graph_timeline_strip.dart';
import '../../../core/widgets/graph/graph_view_settings_provider.dart';
import '../../../core/widgets/graph/keyed_graph_canvas.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/controllers/run_overlay_providers.dart';
import '../../dashboard/widgets/hud/hud_background.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../screens/agent_runs_screen.dart';
import '../vault/widgets/obsidian_first_open_sheet.dart';
import '../vault/widgets/vault_notes.dart';
import '../widgets/run_files_section.dart';
import 'agent_run_info.dart';
import 'knowledge_graph.dart';
import 'knowledge_graph_controller.dart';
import 'knowledge_graph_view.dart';
import 'memory_graph_model.dart';
import 'memory_graph_query.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';

/// Full-screen view of the assistant's knowledge graph — the memory of every
/// task it has run and what each touched. Interactive: the field on top
/// takes a graph query (spec F3 §6) and highlights the nodes it takes,
/// dimming the rest (it hides nothing, and never moves the map); ‹ ›, Enter
/// and Shift+Enter walk the matches, selecting and centring each, and ⏷
/// makes the query the map's filter. ⚙ floats the settings panel over the
/// map: its «Filtri» take nodes out, and the map resettles warm; its
/// «Gruppi» colour the nodes they take (the first wins) and turn the rest
/// neutral, without moving the map; its «Display» draws arrows, sets from
/// which zoom names show (relative to the fit), the nodes' size and the
/// links' thickness, again without moving the map; its «Forze» steer the
/// running layout, so the map spreads or tightens while a slider moves.
/// The legend lists the
/// types on the map with their counts, then the groups, which a tap turns
/// off and on.
///
/// A tap on a node selects it: the info bar along the bottom says what it
/// is, and «Apri» (or Enter, a double click, the node's menu) drills into
/// it — a run's detail, a small card for anything else. «Vicinato» (on the
/// bar, in the node's menu, in a run's detail, or «Tutto | Vicinato» by
/// the search) shows only the nodes around one (spec F3 §5): the strip
/// above the bar sets the depth and the directions, says «mostrati X di Y»
/// and shows more. A Vicinato whose root the map cannot show (the filters
/// hide it, or it is gone) says so in the strip's place, with «Azzera
/// filtri» and ✕, which forgets it. Esc deselects first, then leaves (or
/// forgets) the Vicinato, then goes back.
///
/// 🌱 «Crescita» in the header plays the map's time-lapse (F4 spec §6): run
/// by run, the nodes appear when they were born ([memoryTimeline]), and the
/// last step is the map as it is. It needs at least 10 dated nodes in 3
/// moments, and says how many there are when it is off. The strip above
/// the bar and the Vicinato's plays, pauses and scrubs; Esc stops the
/// time-lapse before anything else, and so does any change of what the
/// map shows (a filter, the Vicinato, a new run).
///
/// The map is laid out only once the graph's settings are loaded: one
/// opening, one layout, already filtered.
class KnowledgeGraphScreen extends ConsumerStatefulWidget {
  const KnowledgeGraphScreen({super.key, this.localRoot});

  /// Opens in the Vicinato of this node, selected (the runs list's
  /// «Vicinato»).
  final String? localRoot;

  /// «Preset ▾» of the memory's groups (spec F3 §2.5). «Per verdetto»
  /// first (F4 spec §3.4): every run recorded since the decision ledger has
  /// one, the installed app's memory included, and its groups say the
  /// verdict words of Agent Runs and the run detail, in the plural.
  static final List<GraphGroupPreset> groupPresets = List.unmodifiable([
    GraphGroupPreset(
      name: 'Per verdetto',
      groups: [
        GraphGroup(
          query: 'verdict:failed',
          argb: HudTheme.danger.toARGB32(),
          name: 'fallite',
        ),
        GraphGroup(
          query: 'verdict:blocked',
          argb: HudTheme.amber.toARGB32(),
          name: 'bloccate',
        ),
        GraphGroup(
          query: 'verdict:passedWithConditions',
          argb: HudTheme.accentGlow.toARGB32(),
          name: 'passate con riserva',
        ),
        GraphGroup(
          query: 'verdict:passed',
          argb: HudTheme.ok.toARGB32(),
          name: 'passate',
        ),
        GraphGroup(
          query: 'type:task -verdict:*',
          argb: HudTheme.indigo.toARGB32(),
          name: 'senza verdetto',
        ),
      ],
    ),
    GraphGroupPreset(
      name: 'Per esito',
      groups: [
        GraphGroup(
          query: 'outcome:failed OR outcome:interrupted',
          argb: HudTheme.danger.toARGB32(),
          name: 'fallite',
        ),
        GraphGroup(
          query: 'outcome:stopped OR outcome:cancelled',
          argb: HudTheme.amber.toARGB32(),
          name: 'fermate',
        ),
        GraphGroup(
          query: 'outcome:completed',
          argb: HudTheme.ok.toARGB32(),
          name: 'completate',
        ),
        GraphGroup(
          query: 'type:task -outcome:*',
          argb: HudTheme.indigo.toARGB32(),
          name: 'senza esito',
        ),
      ],
    ),
  ]);

  @override
  ConsumerState<KnowledgeGraphScreen> createState() =>
      _KnowledgeGraphScreenState();
}

class _KnowledgeGraphScreenState extends ConsumerState<KnowledgeGraphScreen> {
  /// The highlight follows the field after this pause in typing.
  static const _searchPause = Duration(milliseconds: 150);

  /// The layout hears of the «Forze» at most this often: a slider sends a
  /// change per pointer move.
  static const _forcesPause = Duration(milliseconds: 100);

  static const _scope = GraphSettingsScope.memory();

  final _search = TextEditingController();
  final _view = KeyedGraphController();
  Timer? _searchTimer;

  /// The forces the map is laid out with: the saved ones from the first
  /// build, then the panel's, batched by [_forcesPause].
  GraphForces? _layoutForces;
  ForceLayoutParams _layoutParams = const ForceLayoutParams();
  Timer? _forcesTimer;

  /// Held from the start: the screen saves a pending change when it goes,
  /// and `ref` is no longer usable in [dispose].
  late final GraphViewSettingsNotifier _settings;

  /// The query the map shows, trimmed; empty = no search.
  String _query = '';

  /// The match walked to last (index into the matches), or -1.
  int _walked = -1;
  String? _selectedId;

  /// Whether walking the search made the selection: clearing the field
  /// drops it then, not a node the user tapped.
  bool _selectedBySearch = false;

  /// The selected node as the map shows it (null when none, or filtered
  /// out): what the info bar and Esc act on.
  GraphNode? _shown;

  /// The Vicinato's root, by id; null = the whole graph («Tutto»).
  String? _localRoot;

  /// «Mostra altri»: nodes added to the Vicinato's caps.
  int _localExtra = 0;

  // Il Vicinato mostrato, ricalcolato solo quando cambia uno dei suoi
  // ingressi: la stessa istanza vuol dire nessun nuovo layout.
  (KnowledgeGraph, String, GraphLocalSettings, int)? _localFor;
  MemoryLocalGraph? _local;

  /// What the user can do on a node (spec F3 §2.6): the info bar's
  /// buttons, the node's menu, Enter and a double click, screen readers.
  late final List<GraphNodeAction<GraphNode>> _actions = [
    GraphNodeAction(
      id: 'open',
      label: context.l10n.kgOpen,
      icon: AppIcons.open,
      primary: true,
      appliesTo: (_) => true,
      run: _open,
    ),
    GraphNodeAction(
      id: 'local',
      label: context.l10n.cgLocal,
      icon: AppIcons.neighbourhood,
      appliesTo: (node) => node.id != _localRoot,
      run: _enterLocal,
    ),
    GraphNodeAction(
      id: 'code',
      label: context.l10n.kgOpenCode,
      icon: AppIcons.fileCode,
      appliesTo: (node) => _inCode(node) != null,
      run: (node) {
        final at = _inCode(node);
        if (at == null) return;
        unawaited(
          openInCodeGraph(context, projectRoot: at.root, absolutePath: at.path),
        );
      },
    ),
    // La nota del nodo nel vault Obsidian (F6 spec §9.4), dove c'è.
    GraphNodeAction(
      id: 'vault',
      label: 'Obsidian',
      icon: AppIcons.vault,
      appliesTo: (node) => _vaultNote(node) != null,
      run: (node) {
        final note = _vaultNote(node);
        if (note != null) unawaited(openInObsidian(context, ref, note));
      },
    ),
  ];

  /// The note of a run, a file or a project in the vault, if it has one.
  String? _vaultNote(GraphNode node) =>
      ref.read(vaultNotesProvider).valueOrNull?.ofNode(node);

  /// Where the code graph shows a file node of the memory (F4 spec §5.6):
  /// its id is an absolute path (D1) inside a project of the dashboard. A
  /// relative id of a run without a base has no place (D2). The projects
  /// are the dashboard's, once it has read them.
  ({String root, String path})? _inCode(GraphNode node) {
    if (node.type != NodeType.file || !node.id.startsWith('file:')) {
      return null;
    }
    final path = node.id.substring('file:'.length);
    if (!p.posix.isAbsolute(path) || !ref.exists(workspaceProjectsProvider)) {
      return null;
    }
    final located = ref.read(projectLocatorProvider).locate(path);
    return located == null ? null : (root: located.root, path: path);
  }

  // La memoria filtrata, ricalcolata solo quando cambiano il grafo o i
  // filtri: un'istanza nuova vuol dire una topologia nuova per la mappa.
  KnowledgeGraph? _filteredFrom;
  GraphFilters? _filteredBy;
  KnowledgeGraph? _filtered;

  // Il time-lapse (F4 spec §6): la sua linea del tempo, calcolata una volta
  // per grafo mostrato, l'orologio mentre è aperto e il grafo che suona.
  KnowledgeGraph? _timelineFor;
  GraphTimeline? _timeline;
  GraphTimelinePlayback? _playback;
  KnowledgeGraph? _playing;
  List<String> _playingIds = const [];
  String _playingSource = '';
  int _grownRevision = -1;
  KnowledgeGraph? _grown;

  // Le corrispondenze dell'ultima ricerca, ricalcolate solo quando cambia
  // il grafo o la query: il Set è la maschera che il canvas confronta.
  KnowledgeGraph? _matchesGraph;
  String? _matchesQuery;
  List<String> _matchIds = const [];
  Set<String>? _matchSet;
  GraphQueryError? _searchError;

  @override
  void initState() {
    super.initState();
    _settings = ref.read(graphViewSettingsProvider(_scope).notifier);
    _localRoot = widget.localRoot;
    _selectedId = widget.localRoot;
  }

  @override
  void dispose() {
    _dropTimeline();
    unawaited(_settings.flush());
    _searchTimer?.cancel();
    _forcesTimer?.cancel();
    _search.dispose();
    _view.dispose();
    super.dispose();
  }

  /// The settings once loaded; null before.
  GraphViewSettings? get _current {
    final settings = ref.read(graphViewSettingsProvider(_scope));
    return settings.valueOrNull ??
        (settings.hasError ? GraphViewSettings.defaultsFor(_scope) : null);
  }

  void _change(GraphViewSettings Function(GraphViewSettings) edit) {
    final current = _current;
    if (current != null) _settings.change(edit(current));
  }

  void _setFilters(GraphFilters filters) =>
      _change((s) => s.copyWith(filters: filters));

  void _resetFilters() => _setFilters(const GraphFilters());

  void _setPanel(bool open) => _change((s) => s.copyWith(panelOpen: open));

  void _setGroups(List<GraphGroup> groups) =>
      _change((s) => s.copyWith(groups: () => List.unmodifiable(groups)));

  void _setDisplay(GraphDisplay display) =>
      _change((s) => s.copyWith(display: display));

  /// The forces change in the settings now, and reach the running layout
  /// within [_forcesPause] (the latest of what came meanwhile).
  void _setForces(GraphForces forces) {
    _change((s) => s.copyWith(forces: forces));
    _forcesTimer ??= Timer(_forcesPause, _applyForces);
  }

  void _applyForces() {
    _forcesTimer = null;
    final current = _current;
    if (!mounted || current == null || current.forces == _layoutForces) {
      return;
    }
    setState(() => _useForces(current.forces));
  }

  void _useForces(GraphForces forces) {
    _layoutForces = forces;
    _layoutParams = forceLayoutParamsOf(forces);
  }

  /// A tap on a group in the legend turns it off, or back on.
  void _toggleGroup(int index) => _change((s) {
    final groups = [...?s.groups];
    if (index >= groups.length) return s;
    groups[index] = groups[index].copyWith(enabled: !groups[index].enabled);
    return s.copyWith(groups: () => List.unmodifiable(groups));
  });

  /// The memory less what [filters] take out (the same instance while
  /// neither changes).
  KnowledgeGraph _filteredGraph(KnowledgeGraph source, GraphFilters filters) {
    if (identical(source, _filteredFrom) && filters == _filteredBy) {
      return _filtered!;
    }
    _filteredFrom = source;
    _filteredBy = filters;
    return _filtered = filterMemoryGraph(source, filters);
  }

  void _onQueryChanged(String _) {
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchPause, _applyQuery);
  }

  /// Shows what the field says now (a pending pause is cut short).
  void _applyQuery() {
    _searchTimer?.cancel();
    _searchTimer = null;
    if (!mounted) return;
    final query = _search.text.trim();
    if (query == _query) return;
    setState(() {
      _query = query;
      _walked = -1;
      // Svuotare il campo toglie anche la selezione che la ricerca ha dato.
      if (query.isEmpty && _selectedBySearch) _deselectNow();
    });
  }

  /// The ids the query takes in [graph], in the memory's rank (runs
  /// first). A query in error takes nothing and highlights nothing: the
  /// row says why instead.
  List<String> _matchesIn(KnowledgeGraph graph) {
    if (identical(graph, _matchesGraph) && _query == _matchesQuery) {
      return _matchIds;
    }
    final query = _query;
    _matchesGraph = graph;
    _matchesQuery = query;
    _searchError = null;
    _matchSet = null;
    if (query.isEmpty) return _matchIds = const [];
    final parsed = GraphQuery.parse(query, fields: QueryFields.memory);
    if (!parsed.isValid) {
      _searchError = parsed.error;
      return _matchIds = const [];
    }
    final nodes = graph.nodes;
    final taken = evaluate(parsed, MemoryGraphQuery(nodes, graph.edges));
    final hits = MemoryGraphModel.byRank(graph, [
      for (var i = 0; i < nodes.length; i++)
        if (taken[i] == 1) nodes[i],
    ]);
    _matchIds = [for (final n in hits) n.id];
    _matchSet = _matchIds.toSet();
    return _matchIds;
  }

  /// What the map shows: the memory less the filters, then, in the
  /// Vicinato, the nodes around its root (null when not in the Vicinato,
  /// or its root is filtered out).
  (KnowledgeGraph, MemoryLocalGraph?) _shownGraph(
    KnowledgeGraph source,
    GraphViewSettings settings,
  ) {
    final graph = _filteredGraph(source, settings.filters);
    final root = _localRoot;
    if (root == null || graph.nodeById(root) == null) return (graph, null);
    final key = (graph, root, settings.local, _localExtra);
    // Il grafo si confronta per identità: un'istanza nuova è un grafo nuovo.
    if (_localFor != key) {
      _localFor = key;
      _local = MemoryGraphModel.local(
        graph,
        root,
        settings.local,
        extra: _localExtra,
      );
    }
    return (_local!.graph, _local);
  }

  /// Selects the next ([step] 1) or previous (-1) match and centres it at
  /// the zoom where labels are full (after «Soglia del testo»).
  void _walk(int step) {
    _applyQuery();
    final settings = _current;
    if (settings == null) return;
    final (graph, _) = _shownGraph(ref.read(knowledgeGraphProvider), settings);
    final matches = _matchesIn(graph);
    if (matches.isEmpty) return;
    final n = matches.length;
    final next = _walked < 0
        ? (step > 0 ? 0 : n - 1)
        : ((_walked + step) % n + n) % n;
    final id = matches[next];
    setState(() {
      _walked = next;
      _selectedId = id;
      _selectedBySearch = true;
    });
    // Dopo il frame: la barra d'info appena comparsa è già un inset, e il
    // nodo va al centro di quel che resta sopra di lei.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _view.centreOnKey(id, minScale: _view.labelFadeEnd);
    });
  }

  /// ⏷: what the search says becomes «Filtra» (the nodes it does not take
  /// leave the map).
  void _useSearchAsFilter(String query) {
    final parsed = GraphQuery.parse(query, fields: QueryFields.memory);
    if (parsed.isEmpty || !parsed.isValid) return;
    _change((s) => s.copyWith(filters: s.filters.copyWith(query: query)));
  }

  void _select(GraphNode node) => setState(() {
    _selectedId = node.id;
    _selectedBySearch = false;
  });

  void _deselectNow() {
    _selectedId = null;
    _selectedBySearch = false;
  }

  void _deselect() => setState(_deselectNow);

  /// Esc: stops the time-lapse, else deselects when a node is selected,
  /// else leaves the Vicinato (or forgets one whose root the map cannot
  /// show); otherwise the page goes back.
  bool _onEscape() {
    if (_playback != null) {
      _closeTimeline();
      return true;
    }
    if (_shown != null) {
      _deselect();
      return true;
    }
    if (_local != null && _localRoot != null) {
      _exitLocal();
      return true;
    }
    if (_localRoot != null && _current != null) {
      _forgetLocal();
      return true;
    }
    return false;
  }

  /// «Vicinato» on [node]: the map shows the nodes around it, selected.
  void _enterLocal(GraphNode node) {
    setState(() {
      _localRoot = node.id;
      _localExtra = 0;
      _selectedId = node.id;
      _selectedBySearch = false;
    });
    _fitAfterFrame();
  }

  /// «Tutto»: back to the whole graph; the selection stays.
  void _exitLocal() {
    setState(() {
      _localRoot = null;
      _localExtra = 0;
    });
    _fitAfterFrame();
  }

  /// ✕ on a Vicinato whose root the map cannot show (the filters hide it,
  /// or it is gone): it is forgotten, and the selection it came with, so
  /// neither comes back on its own when the filters change.
  void _forgetLocal() => setState(() {
    if (_selectedId == _localRoot) _deselectNow();
    _localRoot = null;
    _localExtra = 0;
  });

  /// «Azzera filtri» on a Vicinato whose root the filters hide: it shows.
  void _resetFiltersForLocal() {
    _resetFilters();
    _fitAfterFrame();
  }

  /// The Vicinato's depth and directions, saved with the graph's settings.
  void _setLocal(GraphLocalSettings local) {
    setState(() => _localExtra = 0);
    _change((s) => s.copyWith(local: local));
  }

  void _showMore() => setState(() => _localExtra += LocalGraphRequest.moreStep);

  /// A map that changed its nodes is fitted again once laid out anew.
  void _fitAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _view.fit();
  });

  /// «Apri»: a run's detail (whose «Vicinato» enters the mode on it), a
  /// small card for anything else.
  void _open(GraphNode node) {
    if (node.type == NodeType.task) {
      showRunDetailSheet(
        context,
        ref,
        node.id,
        onLocal: (id) {
          final run = ref.read(knowledgeGraphProvider).nodeById(id);
          if (run != null && mounted) _enterLocal(run);
        },
      );
    } else {
      _showNodeInfoSheet(context, node);
    }
  }

  /// The time-lapse of [graph], once per instance.
  GraphTimeline _timelineOf(KnowledgeGraph graph) {
    if (!identical(graph, _timelineFor)) {
      _timelineFor = graph;
      _timeline = memoryTimeline(graph);
    }
    return _timeline!;
  }

  /// 🌱: plays [graph] (the map as shown) run by run; again, it closes.
  void _toggleTimeline(KnowledgeGraph graph) {
    if (_playback != null) {
      _closeTimeline();
      return;
    }
    final timeline = _timelineOf(graph);
    if (!memoryPlayable(timeline)) return;
    final nodes = graph.nodes;
    var runs = 0;
    for (final n in nodes) {
      if (n.type == NodeType.task &&
          AgentRunInfo.fromNode(n).startedAt != null) {
        runs++;
      }
    }
    final playback = GraphTimelinePlayback(
      timeline,
      units: nodes.length,
      reducedMotion: MediaQuery.disableAnimationsOf(context),
    )..addListener(_onTimelineFrame);
    setState(() {
      _playback = playback;
      _playing = graph;
      _playingIds = [for (final n in nodes) n.id];
      _playingSource = context.l10n.cgRunsN(runs);
      _grown = null;
      _grownRevision = -1;
    });
  }

  void _onTimelineFrame() {
    if (mounted) setState(() {});
  }

  /// ✕, Esc, 🌱 again: back to the whole map.
  void _closeTimeline() => setState(_dropTimeline);

  void _dropTimeline() {
    _playback
      ?..removeListener(_onTimelineFrame)
      ..dispose();
    _playback = null;
    _playing = null;
    _playingIds = const [];
    _grown = null;
    _grownRevision = -1;
  }

  /// The map at the step shown while it grows: only the nodes born by then
  /// and the links among them, once per frame; at the last step the map
  /// itself, so nothing is laid out again.
  KnowledgeGraph _grownGraph(KnowledgeGraph graph, GraphTimelinePlayback p) {
    if (p.atEnd) return graph;
    if (_grownRevision == p.revision && _grown != null) return _grown!;
    final unborn = p.unbornMask(_playingIds);
    final nodes = graph.nodes;
    final grown = KnowledgeGraph();
    final born = <String>{};
    for (var i = 0; i < nodes.length; i++) {
      if (unborn[i] == 0) {
        grown.upsertNode(nodes[i]);
        born.add(nodes[i].id);
      }
    }
    for (final e in graph.edges) {
      if (born.contains(e.from) && born.contains(e.to)) {
        grown.addEdge(e.from, e.to, e.relation);
      }
    }
    _grownRevision = p.revision;
    return _grown = grown;
  }

  /// Whether [id] is not born yet at the step the time-lapse shows.
  bool _unbornNow(String id) {
    final p = _playback;
    if (p == null || p.atEnd) return false;
    final born = p.timeline.bornAt(id);
    return born != null && born.isAfter(p.moment);
  }

  /// How many links [node] has in the whole memory (filters aside).
  int _linksOf(GraphNode node) => ref
      .read(knowledgeGraphProvider)
      .edges
      .where((e) => e.from == node.id || e.to == node.id)
      .length;

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(knowledgeGraphProvider);
    // Le note del vault arrivano dopo: la barra rifà le sue azioni.
    ref.watch(vaultNotesProvider);
    final loaded = ref.watch(graphViewSettingsProvider(_scope));
    final settings =
        loaded.valueOrNull ??
        (loaded.hasError ? GraphViewSettings.defaultsFor(_scope) : null);
    final (graph, local) = settings == null
        ? (source, null)
        : _shownGraph(source, settings);
    if (local == null) {
      // Nessun Vicinato in vista (o la sua radice è filtrata via).
      _local = null;
      _localFor = null;
    }
    var playback = _playback;
    if (playback != null && !identical(graph, _playing)) {
      // La mappa è cambiata (un filtro, il Vicinato, un'esecuzione nuova):
      // il time-lapse si ferma e torna la mappa intera.
      final stale = playback;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_playback, stale)) _closeTimeline();
      });
      playback = null;
    }
    final grows = playback?.mode == GraphTimelineMode.growth;
    final mapGraph = playback != null && grows
        ? _grownGraph(graph, playback)
        : graph;
    final matches = _matchesIn(graph);
    final id = _selectedId;
    _shown = id == null || settings == null || _unbornNow(id)
        ? null
        : mapGraph.nodeById(id);
    // Il primo layout parte già con le forze salvate.
    if (_layoutForces == null && settings != null) _useForces(settings.forces);

    return PageEscapeScope(
      onEscape: _onEscape,
      child: Scaffold(
        body: HudBackground(
          child: SafeArea(
            child: Column(
              children: [
                _header(context, graph, settings, playing: playback != null),
                _legend(graph, settings?.groups ?? const []),
                _searchRow(matches.length, local: local != null),
                Expanded(
                  // Niente mappa finché le impostazioni non ci sono: la si
                  // dispone una volta sola, già filtrata.
                  child: settings == null
                      ? const SizedBox.expand()
                      : _map(
                          source,
                          graph,
                          settings,
                          local,
                          mapGraph: mapGraph,
                          playback: playback,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The map, with the settings panel floating over it when open, and
  /// along its bottom the selected node's info bar and, above it, the
  /// Vicinato's strip; both span the map's width and are insets of it.
  Widget _map(
    KnowledgeGraph source,
    KnowledgeGraph graph,
    GraphViewSettings settings,
    MemoryLocalGraph? local, {
    required KnowledgeGraph mapGraph,
    required GraphTimelinePlayback? playback,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) => _mapIn(
        constraints.maxWidth,
        source,
        graph,
        settings,
        local,
        mapGraph: mapGraph,
        playback: playback,
      ),
    );
  }

  /// [graph] is the map as shown, [mapGraph] what the canvas lays out: the
  /// same, or the nodes born by the step while the time-lapse grows.
  Widget _mapIn(
    double width,
    KnowledgeGraph source,
    KnowledgeGraph graph,
    GraphViewSettings settings,
    MemoryLocalGraph? local, {
    required KnowledgeGraph mapGraph,
    required GraphTimelinePlayback? playback,
  }) {
    const margin = GraphPanelHost.margin;
    final selected = _shown;
    final root = local == null ? null : graph.nodeById(_localRoot ?? '');
    // Un Vicinato chiesto (dalla lista delle run, o prima di un filtro) la
    // cui radice non è sulla mappa: lo si dice dove andrebbe la striscia.
    final hiddenRoot = local == null ? _localRoot : null;
    final barHeight = selected == null ? 0.0 : GraphInfoBar.height + margin;
    final stripHeight = root != null
        ? GraphLocalStrip.heightFor(width - 2 * margin) + margin
        : hiddenRoot != null
        ? GraphLocalHiddenStrip.heightFor(width - 2 * margin) + margin
        : 0.0;
    final timelineHeight = playback == null
        ? 0.0
        : GraphTimelineStrip.heightFor(width - 2 * margin) + margin;
    // Barra e strisce prendono tutta la larghezza: il pannello si ferma
    // sopra di loro.
    final bands = barHeight + stripHeight + timelineHeight;
    final band = bands == 0 ? 0.0 : bands + margin;
    return GraphPanelHost(
      open: settings.panelOpen,
      bottom: band,
      panel: GraphSettingsPanel(
        onClose: () => _setPanel(false),
        sections: [
          GraphPanelSection(
            title: context.l10n.cgFiltersCaps,
            initiallyExpanded: true,
            child: GraphFiltersSection(
              filters: settings.filters,
              fields: QueryFields.memory,
              suggestions: MemoryGraphQuery.suggestions,
              onChanged: _setFilters,
            ),
          ),
          GraphPanelSection(
            title: context.l10n.cgGroupsCaps,
            child: GraphGroupsSection(
              groups: settings.groups ?? const [],
              fields: QueryFields.memory,
              presets: KnowledgeGraphScreen.groupPresets,
              suggestions: MemoryGraphQuery.suggestions,
              onChanged: _setGroups,
            ),
          ),
          GraphPanelSection(
            title: context.l10n.cgDisplayCaps,
            child: GraphDisplaySection(
              display: settings.display,
              onChanged: _setDisplay,
            ),
          ),
          GraphPanelSection(
            title: context.l10n.cgForcesCaps,
            child: GraphForcesSection(
              forces: settings.forces,
              onChanged: _setForces,
            ),
          ),
        ],
      ),
      builder: (context, insets) {
        // Memoria vuota: lo stato vuoto della vista, filtri o no.
        if (source.nodes.isEmpty) return const KnowledgeGraphView();
        if (graph.nodes.isEmpty) {
          return Padding(
            padding: insets,
            child: GraphNoNodesState(onReset: _resetFilters),
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            KnowledgeGraphView(
              graph: mapGraph,
              hiddenOf: playback?.mode == GraphTimelineMode.reveal
                  ? playback!.unbornMask
                  : null,
              highlightedNodeIds: _matchSet,
              selectedNodeId: _selectedId,
              controller: _view,
              viewInsets: insets.copyWith(bottom: band),
              // La memoria parte senza gruppi: i colori del tipo dicono già
              // molto su qualche decina di nodi.
              groups: settings.groups ?? const [],
              display: settings.display,
              layoutParams: _layoutParams,
              onNodeTap: _select,
              nodeActions: _actions,
            ),
            if (local != null && root != null)
              Positioned(
                left: margin,
                right: margin,
                bottom: margin + barHeight,
                child: GraphLocalStrip(
                  key: const ValueKey('graph.localStrip'),
                  rootLabel: root.label,
                  settings: settings.local,
                  shown: local.shown,
                  reached: local.reached,
                  onChanged: _setLocal,
                  onMore: _showMore,
                  onClose: _exitLocal,
                ),
              ),
            if (hiddenRoot != null)
              Positioned(
                left: margin,
                right: margin,
                bottom: margin + barHeight,
                child: _hiddenRootStrip(source, hiddenRoot),
              ),
            if (playback != null)
              Positioned(
                left: margin,
                right: margin,
                bottom: margin + barHeight + stripHeight,
                child: GraphTimelineStrip(
                  key: const ValueKey('timeline.strip'),
                  playback: playback,
                  source: _playingSource,
                  onClose: _closeTimeline,
                ),
              ),
            if (selected != null)
              Positioned(
                left: margin,
                right: margin,
                bottom: margin,
                child: _infoBar(selected),
              ),
          ],
        );
      },
    );
  }

  /// The Vicinato of [id] the map cannot show: hidden by the filters, or
  /// no longer in the memory.
  Widget _hiddenRootStrip(KnowledgeGraph source, String id) {
    final node = source.nodeById(id);
    return GraphLocalHiddenStrip(
      key: const ValueKey('graph.localHidden'),
      rootLabel: node?.label,
      message: node == null
          ? context.l10n.kgGoneFromMemory
          : context.l10n.cgHiddenByFilters,
      onReset: node == null ? null : _resetFiltersForLocal,
      onClose: _forgetLocal,
    );
  }

  Widget _infoBar(GraphNode node) {
    final style = GraphNodeStyle.of(node.type);
    final path = node.props['path'];
    return GraphInfoBar<GraphNode>(
      key: const ValueKey('graph.infoBar'),
      node: node,
      icon: style.icon,
      colour: style.color,
      kind: MemoryGraphModel.typeNames[node.type]!,
      title: node.label,
      details: [
        if (node.type == NodeType.task) ...[
          MemoryGraphModel.outcomeName(node.props['outcome']),
          ?MemoryGraphModel.dayOf(node),
        ] else if (path != null && path != node.label)
          path,
        MemoryGraphModel.linksText(_linksOf(node)),
      ],
      actions: _actions,
      onClose: _deselect,
    );
  }

  /// The types on the map with their counts, then the groups that can
  /// paint; a tap on a group turns it off and on.
  Widget _legend(KnowledgeGraph graph, List<GraphGroup> groups) {
    final counts = <NodeType, int>{};
    for (final n in graph.nodes) {
      counts[n.type] = (counts[n.type] ?? 0) + 1;
    }
    return GraphLegend(
      types: [
        for (final type in NodeType.values)
          GraphLegendType(
            style: GraphNodeStyle.of(type),
            name: MemoryGraphModel.typeNames[type]!,
            count: counts[type] ?? 0,
          ),
      ],
      groups: groups,
      fields: QueryFields.memory,
      onToggle: _toggleGroup,
    );
  }

  /// The search ([GraphSearchRow]), then «Tutto | Vicinato», where [local]
  /// says which one the map shows.
  Widget _searchRow(int count, {required bool local}) => GraphSearchRow(
    controller: _search,
    fields: QueryFields.memory,
    suggestions: MemoryGraphQuery.suggestions,
    searching: _query.isNotEmpty,
    error: _searchError,
    count: count,
    onChanged: _onQueryChanged,
    onWalk: _walk,
    onUseAsFilter: _useSearchAsFilter,
    mode: ({required compact}) => _ModeSelector(
      local: local,
      compact: compact,
      onAll: local ? _exitLocal : null,
      // Il Vicinato parte dal nodo selezionato: senza, non c'è da dove.
      onLocal: !local && _shown != null ? () => _enterLocal(_shown!) : null,
    ),
  );

  /// Non-task nodes get a lightweight identity card: type, label, links.
  void _showNodeInfoSheet(BuildContext context, GraphNode node) {
    final links = _linksOf(node);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xF0101418),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              MemoryGraphModel.typeNames[node.type]!,
              style: TextStyle(
                color: HudTheme.accent,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              node.label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              MemoryGraphModel.linksText(links),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Below this width the header drops the counts and shortens the chip,
  /// so the title still reads.
  static const _compactHeader = 700.0;

  Widget _header(
    BuildContext context,
    KnowledgeGraph graph,
    GraphViewSettings? settings, {
    required bool playing,
  }) {
    final nodes = graph.nodes.length;
    final edges = graph.edges.length;
    final active = settings == null ? 0 : activeFilterCount(settings.filters);
    final open = settings?.panelOpen ?? false;
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < _compactHeader;
            return Row(
              children: [
                const PageNavCluster(),
                const SizedBox(width: 4),
                // Expanded: il grappolo a sinistra è cresciuto di un
                // hamburger, e un titolo a larghezza fissa faceva traboccare
                // la riga a 768px invece di accorciarsi. I conteggi stanno
                // con il titolo e cedono il posto per primi: la legenda li
                // ripete, 🌱 «Crescita» e i filtri no.
                Expanded(
                  child: _titleAndCounts(
                    counts: compact
                        ? null
                        : '$nodes ${nodes == 1 ? 'NODO' : context.l10n.kgNodes} · '
                              '$edges ${edges == 1 ? 'COLLEGAMENTO' : context.l10n.kgLinks}',
                  ),
                ),
                if (active > 0) ...[
                  const SizedBox(width: 8),
                  GraphFiltersChip(
                    count: active,
                    onReset: _resetFilters,
                    compact: compact,
                  ),
                ],
                const SizedBox(width: 4),
                _growthButton(
                  graph,
                  settings,
                  playing: playing,
                  compact: compact,
                ),
                IconButton(
                  tooltip: context.l10n.cgGraphSettings,
                  isSelected: open,
                  onPressed: settings == null ? null : () => _setPanel(!open),
                  icon: const Icon(AppIcons.slidersHorizontal, size: 18),
                  color: HudTheme.accent,
                  style: IconButton.styleFrom(
                    backgroundColor: open
                        ? HudTheme.accent.withValues(alpha: 0.18)
                        : Colors.transparent,
                  ),
                ),
                // L'icona «Esecuzioni degli agenti» viveva qui: adesso è una
                // riga con un nome scritto nella sidebar, raggiungibile da
                // ogni pagina invece che solo da questa.
              ],
            );
          },
        ),
      ),
    );
  }

  /// The title, then [counts] at the right end of the room left, only
  /// when they fit beside at least [_titleRoom] of title.
  static const _titleRoom = 120.0;

  static const _countsStyle = TextStyle(
    color: HudTheme.accent,
    fontFamily: 'monospace',
    fontSize: 11,
    letterSpacing: 1,
  );

  Widget _titleAndCounts({required String? counts}) {
    final title = PageTitle(
      child: Text(
        context.l10n.kgTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: 3,
        ),
      ),
    );
    if (counts == null) return title;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: counts, style: _countsStyle),
          maxLines: 1,
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final width = painter.width;
        painter.dispose();
        final fits = constraints.maxWidth >= width + 10 + _titleRoom;
        return Row(
          children: [
            Expanded(child: title),
            if (fits) ...[
              const SizedBox(width: 10),
              Text(counts, maxLines: 1, style: _countsStyle),
            ],
          ],
        );
      },
    );
  }

  /// 🌱 «Crescita» (F4 spec §6.3): the glyph and its name, never ▶; only
  /// the glyph in a [compact] header, the name kept for tooltips and
  /// screen readers. Off, with the counts in its tooltip, while the map
  /// has too few dated nodes or moments; selected while the time-lapse is
  /// open, when a tap closes it.
  Widget _growthButton(
    KnowledgeGraph graph,
    GraphViewSettings? settings, {
    required bool playing,
    required bool compact,
  }) {
    final timeline = settings == null ? null : _timelineOf(graph);
    final playable = timeline != null && memoryPlayable(timeline);
    final String tooltip;
    if (playing) {
      tooltip = context.l10n.cgCloseGrowth;
    } else if (playable || timeline == null) {
      tooltip = context.l10n.cgPlayGrowth;
    } else {
      final nodes = timeline.datedNodes;
      final moments = timeline.moments;
      tooltip = context.l10n.kgNotPlayable(
        memoryMinDatedNodes,
        memoryMinMoments,
        nodes,
        moments,
      );
    }
    final onPressed = playing || playable ? () => _toggleTimeline(graph) : null;
    final background = playing
        ? HudTheme.accent.withValues(alpha: 0.18)
        : Colors.transparent;
    const key = ValueKey('timeline.open');
    final Widget button = compact
        ? IconButton(
            key: key,
            onPressed: onPressed,
            isSelected: playing,
            icon: const Icon(AppIcons.sprout, size: 18),
            color: HudTheme.accent,
            style: IconButton.styleFrom(backgroundColor: background),
          )
        : TextButton.icon(
            key: key,
            onPressed: onPressed,
            icon: const Icon(AppIcons.sprout, size: 16),
            label: Text(
              context.l10n.cgGrowth,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            style: TextButton.styleFrom(
              foregroundColor: HudTheme.accent,
              // Spento: il nome resta leggibile, il tooltip dice perché.
              disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
              backgroundColor: background,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 36),
              visualDensity: VisualDensity.compact,
            ),
          );
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        selected: playing,
        label: context.l10n.cgGrowth,
        excludeSemantics: true,
        onTap: onPressed,
        child: button,
      ),
    );
  }
}

/// «Tutto | Vicinato»: the whole graph, or the nodes around the selected
/// one. «Vicinato» needs a selection: without one it is off, and its
/// tooltip says what to do. [compact] (a narrow search row) shows the
/// icons only; tooltips and screen readers keep the names.
class _ModeSelector extends StatelessWidget {
  const _ModeSelector({
    required this.local,
    required this.onAll,
    required this.onLocal,
    this.compact = false,
  });

  final bool local;
  final VoidCallback? onAll;
  final VoidCallback? onLocal;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            key: const ValueKey('graph.mode.all'),
            label: context.l10n.kgAll,
            compactIcon: AppIcons.network,
            selected: !local,
            onTap: onAll,
            tooltip: context.l10n.kgAllHint,
          ),
          _segment(
            key: const ValueKey('graph.mode.local'),
            label: context.l10n.cgLocal,
            icon: AppIcons.neighbourhood,
            compactIcon: AppIcons.neighbourhood,
            selected: local,
            onTap: onLocal,
            tooltip: local || onLocal != null
                ? context.l10n.kgLocalHint
                : context.l10n.cgLocalPick,
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback? onTap,
    required String tooltip,
    required IconData compactIcon,
    IconData? icon,
  }) {
    // Spento solo quando non si può entrare: il segmento già scelto resta
    // acceso, anche se toccarlo non cambia niente.
    final enabled = selected || onTap != null;
    final colour = selected
        ? HudTheme.accent
        : Colors.white.withValues(alpha: enabled ? 0.8 : 0.55);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        key: key,
        container: true,
        button: true,
        selected: selected,
        enabled: enabled,
        label: label,
        // L'azione sul nodo stesso: excludeSemantics toglie quella
        // dell'InkWell.
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            height: 32,
            width: compact ? 36 : null,
            padding: compact
                ? null
                : const EdgeInsets.symmetric(horizontal: 10),
            alignment: compact ? Alignment.center : null,
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: compact
                ? Icon(compactIcon, size: 16, color: colour)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 13, color: colour),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        label,
                        style: TextStyle(
                          color: colour,
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
