import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/code_graph_query.dart';
import '../../../core/graph/code_graph_view.dart';
import '../../../core/graph/code_local_graph.dart';
import '../../../core/graph/code_symbols.dart';
import '../../../core/graph/force_layout.dart';
import '../../../core/graph/graph_groups.dart';
import '../../../core/graph/graph_query.dart';
import '../../../core/graph/graph_timeline.dart';
import '../../../core/graph/graph_view_settings.dart';
import '../../../core/graph/graphify_graph.dart';
import '../../../core/graph/graphify_graph_loader.dart';
import '../../../core/graph/local_graph.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../../../core/platform/panel_windows.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../../core/widgets/graph/graph_canvas.dart';
import '../../../core/widgets/graph/graph_display_section.dart';
import '../../../core/widgets/graph/graph_filters_section.dart';
import '../../../core/widgets/graph/graph_forces_section.dart';
import '../../../core/widgets/graph/graph_groups_section.dart';
import '../../../core/widgets/graph/graph_info_bar.dart';
import '../../../core/widgets/graph/graph_legend.dart';
import '../../../core/widgets/graph/graph_local_strip.dart';
import '../../../core/widgets/graph/graph_panel_section.dart';
import '../../../core/widgets/graph/graph_scene.dart';
import '../../../core/widgets/graph/graph_search_row.dart';
import '../../../core/widgets/graph/graph_settings_panel.dart';
import '../../../core/widgets/graph/graph_timeline_strip.dart';
import '../../../core/widgets/graph/graph_view_model.dart';
import '../../../core/widgets/graph/graph_view_settings_provider.dart';
import '../../../core/widgets/graph/keyed_graph_canvas.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/widgets/hud_tap_target.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/knowledge/run_touches.dart';
import '../../ai_assistant/observability/prom_history.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/screens/agent_runs_screen.dart' show memoryFileLabel;
import '../../ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import '../../ai_assistant/vault/widgets/vault_notes.dart';
import '../controllers/code_graph_exploration_provider.dart';
import '../controllers/project_detail_provider.dart';
import '../controllers/projects_provider.dart';
import '../controllers/run_overlay_providers.dart';
import '../services/code_graph_model.dart';
import '../services/file_births.dart';
import '../services/project_run_overlay.dart';
import '../widgets/code_graph_badge.dart';
import '../widgets/runs_sheet.dart';
import '../widgets/hud/hud_background.dart';
import '../widgets/hud/hud_theme.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Opens a detached OS window (see [openPanelWindow]).
typedef PanelWindowOpener = Future<void> Function(PanelWindowArgs args);

/// A project's code graph, full screen (spec F3 §2.3): the project's files
/// and Dart imports as the app reads them ([projectSourceGraphProvider]),
/// for every project, with or without graphify.
///
/// It opens on the folders (one bubble per folder, as big as its files,
/// links as thick as the imports between them, arrows where they point),
/// or on the files when the project has at most
/// [CodeGraphView.filesLevelMaxCodeFiles] of code. A tap selects a node
/// and the info bar says what it is: a folder opens in place into its
/// files («Apri la cartella»), a file goes back to the editor («Apri
/// nell'editor», what the screen pops with), opens in a window of its own,
/// or folds back into its folder. The strip under the search lists the
/// folders opened (or closed, at the Files level), each with ✕, and
/// «Azzera».
///
/// The field on top takes a graph query (spec F3 §6) and highlights what
/// it takes, dimming the rest: «N risultati · K in cartelle chiuse» counts
/// the files, folders and libraries it takes, and ‹ › (Enter, Shift+Enter)
/// walk them, opening the folder a file is in. ⚙ floats the panel:
/// «Filtri» take files out (and bring tests, documents and libraries in),
/// «Gruppi» colour them («Per area», the folders, until the user sets
/// some), «Display» and «Forze» as on the knowledge graph. The legend
/// lists the kinds on the map, then the groups, which a tap turns off and
/// on. The settings are the project's (`.brainiac/graph.json`).
///
/// «Vicinato» (on the bar, in the node's menu, or «Cartelle | File |
/// Vicinato» with a node selected) shows only the files around a file, a
/// folder's files or a library, by their imports (spec F3 §5): the strip
/// above the bar sets the depth and the directions (Entranti = who
/// imports, Uscenti = what is imported; off, with the reason, where the
/// imports are not read), says «mostrati X di Y» and shows more.
///
/// Where graphify ran, a file graphify knows can show its symbols around
/// it («Mostra i simboli», at most [CodeSymbols.maxPerFile]); the header
/// says how fresh they are, and the search finds every symbol, showing
/// its file's to reach it.
///
/// Opened on a file ([focusPath], the one open in the editor), it shows
/// the Vicinato of that file at [depth] (the map's «1|2»), the file
/// selected, and its folder open below. Esc deselects, then leaves the
/// Vicinato, then goes back.
///
/// Who wrote a file and who depends on it (F4 spec §5.1): a file or a
/// folder an agent's run wrote has a pill in the info bar («⏻ fallita ·
/// ieri»), and a tap on it lists those runs ([RunsSheet]), whose detail's
/// «Grafo» selects and centres a file here, in place. A Dart file's details
/// say how many files depend on it, directly or through one other, when
/// that is more than its importers; «Impatto» shows them, a Vicinato two
/// imports deep, incoming only, that never touches the saved settings: Esc
/// or ✕ go back to the user's own Vicinato, and only a change of the strip
/// is saved.
///
/// The files agents' runs wrote are marked on the map (F4 spec §3.7, §5.1):
/// a white ring, and where the node shows its glyph a badge with the tone
/// of the last run (✓ ! ✕ ⏻), unless «Esecuzioni sui file» in Display is
/// off; the legend lists them by tone, and the header says how many files
/// were written («◯ 6 FILE SCRITTI DA AGENTI», what is not seen in its
/// tooltip). A tap on the header or on a legend entry highlights them in
/// the search («Evidenzia»: nothing saved), the header turning «Test» on
/// when a written test is hidden.
///
/// 🌱 «Crescita» in the header plays the map's time-lapse (F4 spec §6): the
/// first press reads when git added each file («Leggo la storia di
/// git…»), then the files appear as they were added and light up as runs
/// wrote them, step by step, until the map is the one shown. Up to 500
/// units the map grows (the final view's folders, keys that only appear,
/// the layout going on from where they were); above, or with reduced
/// motion, the whole map is revealed. It needs 3 moments of runs' writes
/// or 10 of git, and says how many there are when it is off. Esc stops it
/// first, and so does any change of what the map shows.
///
/// It remembers where the user was, per project, for the app's session
/// ([codeGraphExplorationProvider]): level, openings, symbols, Vicinato,
/// selection, camera and where every node was. ⤢ again (or «Apri
/// nell'editor» and back) finds the same view, laid out warm from the same
/// places, with the file now open in the editor shown on top. A reload
/// that removed an open folder drops only that opening; one the filters
/// hide stays open, and shows again when they let it.
class CodeGraphScreen extends ConsumerStatefulWidget {
  const CodeGraphScreen({
    super.key,
    required this.projectPath,
    required this.projectName,
    this.focusPath,
    this.depth,
    this.impact = false,
    this.openWindow,
  });

  final String projectPath;
  final String projectName;

  /// The file to start on (absolute under [projectPath], or relative to
  /// it): its Vicinato shows, it is selected and its folder opens.
  final String? focusPath;

  /// The depth of [focusPath]'s Vicinato (the code map's «1|2»); null =
  /// the saved one.
  final int? depth;

  /// Opens [focusPath] with «Impatto» (the editor's «usato da N»): who
  /// depends on it, until Esc goes back to the saved Vicinato.
  final bool impact;

  /// «In una finestra»; null = [openPanelWindow].
  final PanelWindowOpener? openWindow;

  /// What a map without import arcs says, and why «Frecce» does nothing.
  static const noArcs =
      'Gli import non si leggono per questo linguaggio: vedi cartelle e '
      'file, senza collegamenti';
  static const noArcsShort = 'Gli import non si leggono per questo linguaggio';

  /// Why «Esecuzioni sui file» does nothing on a project no run wrote.
  static const noRuns =
      'Nessuna esecuzione ha ancora scritto in questo progetto';

  /// What a Dart project whose files import no other says.
  static const noImports =
      'Nessun file del progetto ne importa un altro: vedi cartelle e file, '
      'senza collegamenti';

  @override
  ConsumerState<CodeGraphScreen> createState() => _CodeGraphScreenState();
}

class _CodeGraphScreenState extends ConsumerState<CodeGraphScreen> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  /// The layout hears of the «Forze» at most this often.
  static const _forcesPause = Duration(milliseconds: 100);

  /// The highlight follows the field after this pause in typing.
  static const _searchPause = Duration(milliseconds: 150);

  late final GraphSettingsScope _scope = GraphSettingsScope.code(
    widget.projectPath,
  );

  /// Held from the start: `ref` is no longer usable in [dispose].
  late final GraphViewSettingsNotifier _settings;
  final _view = KeyedGraphController();

  /// Where the user was the last time in this session (commit 22): read
  /// when the screen opens, written when it goes.
  late final CodeGraphExploration _memory;

  /// [CodeGraphScreen.focusPath] still to show on top of a view found
  /// again: the file the editor has open now may be another one.
  bool _focusPending = false;

  /// The file of the node left selected, in a view found again: a focus on
  /// it changes nothing.
  String? _leftOnFile;

  /// The camera found again, set once the map is on screen.
  ({double scale, Offset offset})? _camera;

  /// Where the nodes were, by key: the first layout starts from there
  /// (later ones from the map's own memory, which is fresher).
  Map<String, Offset>? _seed;

  /// Where the user is in the levels of detail; null until the sources
  /// and the settings arrive (the level to start at depends on both).
  CodeViewState? _state;

  /// The level the project starts at, for «Azzera».
  CodeLevel _startLevel = CodeLevel.folders;

  String? _selectedKey;

  /// The Vicinato the map shows instead of the levels; null = the levels.
  CodeLocalRoot? _localRoot;

  /// «Mostra altri»: nodes added to the Vicinato's caps.
  int _localExtra = 0;

  /// The Vicinato's depth as the map's «1|2» opened it, until the user
  /// picks one in the strip; null = the saved one.
  int? _localDepth;

  /// «Impatto»: the Vicinato shows who depends on its root (depth 2,
  /// incoming only) instead of the saved settings, until Esc, ✕ or a
  /// change of the strip (F4 spec, D14).
  bool _impact = false;

  /// The runs' clock of the last build: what «ieri» is said against.
  DateTime? _now;

  // Il Vicinato mostrato, ricalcolato solo quando cambia uno dei suoi
  // ingressi; null quando la radice non c'è (filtrata via, sparita).
  Object? _localFor;
  CodeLocalGraph? _local;

  // I simboli di graphify, indicizzati una volta per grafo.
  GraphifyGraph? _symbolsFrom;
  CodeSymbols? _symbols;

  /// When graphify last wrote its graph, read once per graph: a file
  /// changed after it may have other symbols.
  DateTime? _symbolsWritten;

  // Le query sui sorgenti: i nodi, poi le maschere dei filtri, ricalcolati
  // solo quando cambiano i sorgenti o i filtri (o le esecuzioni sui file,
  // per un «Filtra» che le nomina).
  CodeGraphQuery? _queryGraph;
  GraphFilters? _maskedBy;
  ProjectRunOverlay? _maskedRuns;
  CodeFilterMasks? _masks;
  List<GraphGroupPreset>? _presets;

  // La vista mostrata, ricostruita solo quando cambiano i sorgenti, i
  // filtri o lo stato: la stessa istanza vuol dire nessun nuovo layout.
  SourceGraph? _builtFrom;
  CodeViewState? _builtFor;
  CodeFilterMasks? _builtWith;
  CodeLocalGraph? _builtLocal;
  CodeSymbols? _builtSymbols;
  CodeGraphView? _shown;

  // Il modello: la vista con i colori dei gruppi. Gruppi nuovi, modello
  // nuovo sullo stesso layout; così le esecuzioni sui file.
  List<GraphGroup>? _paintedWith;
  ProjectRunOverlay? _markedWith;
  bool? _marksOn;
  CodeGraphModel? _finalCode;

  /// The model on the map: [_finalCode], or a step of the time-lapse.
  CodeGraphModel? _code;

  // Il time-lapse (F4 spec §6): git letto al primo 🌱, la linea del tempo
  // della vista finale (ricalcolata solo quando cambiano vista, nascite o
  // esecuzioni), l'orologio mentre è aperto e il fotogramma del passo.
  bool _gitAsked = false;
  bool _growthPending = false;
  (CodeGraphView, FileBirths?, RunTouches)? _timelineFor;
  GraphTimeline? _timeline;
  int _timelineRuns = 0;
  bool _timelineGit = false;

  /// The whole project's timeline, every file of the sources: what says
  /// whether there is something to play (D10), while the steps are those
  /// of the map as shown ([_timeline]), so each step changes the map.
  GraphTimeline? _timelineWhole;
  SourceGraph? _fileKeysFor;
  List<String> _fileKeys = const [];
  GraphTimelinePlayback? _playback;
  CodeGraphView? _playingView;
  GraphTimeline? _playingTimeline;
  List<RunTouch> _playingTouches = const [];
  String _playingSource = '';
  int _stepRevision = -1;
  CodeGraphModel? _stepFrom;
  _Step? _step;

  /// The step on the map now, or null: the map itself.
  _Step? _stepShown;

  // La query della ricerca con le esecuzioni sui file (`run:*`,
  // `verdict:`), rifatta solo quando cambiano la query del sorgente o le
  // esecuzioni.
  CodeGraphQuery? _searchGraph;
  (CodeGraphQuery, ProjectRunOverlay?)? _searchGraphFor;

  /// Which group takes each node of the query, for the last groups and
  /// query painted.
  final _groupWinners = GroupWinnersMemo();

  /// How the map inherits its layout when the view changes: the files of a
  /// folder that opens spiral out of it, a folder that closes lands among
  /// its files.
  GraphCarry? _carry;

  GraphForces? _layoutForces;
  ForceLayoutParams _layoutParams = const ForceLayoutParams();
  Timer? _forcesTimer;

  final _search = TextEditingController();
  Timer? _searchTimer;

  /// The query the map shows, trimmed; empty = no search.
  String _query = '';

  /// The match walked to last, by key and by place, or none.
  String? _walkedKey;
  int _walked = -1;

  /// Whether walking the search made the selection: clearing the field
  /// drops it then, not a node the user tapped.
  bool _selectedBySearch = false;

  // Le corrispondenze dell'ultima ricerca, ricalcolate solo quando cambiano
  // la vista o la query: la maschera è quella che il canvas confronta.
  (CodeGraphView, String, CodeGraphQuery)? _searchedFor;
  CodeSearchResult? _found;
  GraphQueryError? _searchError;

  late final List<GraphNodeAction<int>> _actions = [
    GraphNodeAction(
      id: 'openFolder',
      label: _t.cgOpenFolder,
      icon: AppIcons.folderOpen,
      primary: true,
      appliesTo: (u) => _kindOf(u) == CodeUnitKind.folder,
      run: _openFolder,
    ),
    GraphNodeAction(
      id: 'editor',
      label: _t.cgOpenEditor,
      icon: AppIcons.edit,
      primary: true,
      appliesTo: (u) =>
          _kindOf(u) == CodeUnitKind.file || _kindOf(u) == CodeUnitKind.symbol,
      run: _openInEditor,
    ),
    GraphNodeAction(
      id: 'window',
      label: _t.cgInWindow,
      icon: AppIcons.open,
      appliesTo: (u) => _kindOf(u) == CodeUnitKind.file,
      run: _openInWindow,
    ),
    // La nota del file nel vault Obsidian (F6 spec §9.4), dove c'è.
    GraphNodeAction(
      id: 'vault',
      label: 'Obsidian',
      icon: AppIcons.vault,
      appliesTo: (u) => _vaultNote(u) != null,
      run: (u) {
        final note = _vaultNote(u);
        if (note != null) unawaited(openInObsidian(context, ref, note));
      },
    ),
    GraphNodeAction(
      id: 'local',
      label: context.l10n.cgLocal,
      icon: AppIcons.neighbourhood,
      // Dall'«Impatto» si torna al Vicinato dello stesso nodo.
      appliesTo: (u) =>
          _kindOf(u) != null &&
          (_impact || _code!.view.keys[u] != _localRoot?.key),
      run: _enterLocal,
    ),
    GraphNodeAction(
      id: 'impact',
      label: _t.cgImpact,
      icon: AppIcons.radar,
      appliesTo: _canImpact,
      run: (u) => _enterLocal(u, impact: true),
    ),
    GraphNodeAction(
      id: 'showSymbols',
      label: _t.cgShowSymbols,
      icon: AppIcons.braces,
      appliesTo: (u) => _canShowSymbols(u),
      run: _showSymbols,
    ),
    GraphNodeAction(
      id: 'hideSymbols',
      label: _t.cgHideSymbols,
      icon: AppIcons.visibilityOff,
      appliesTo: (u) => _symbolFileOf(u) != null,
      run: _hideSymbols,
    ),
    GraphNodeAction(
      id: 'closeFolder',
      label: _t.cgCloseFolder,
      icon: AppIcons.folder,
      // Nel Vicinato le cartelle non ci sono: niente da richiudere.
      appliesTo: (u) => _kindOf(u) == CodeUnitKind.file && _localRoot == null,
      run: _closeFolderOf,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _settings = ref.read(graphViewSettingsProvider(_scope).notifier);
    _memory = ref.read(codeGraphExplorationProvider(widget.projectPath));
    if (!_memory.isEmpty) {
      _state = _memory.state;
      _startLevel = _memory.startLevel;
      _selectedKey = _memory.selectedKey;
      _leftOnFile = _memory.selectedFile;
      _camera = _memory.camera;
      _seed = _memory.positions.isEmpty ? null : _memory.positions;
      _localRoot = _memory.local;
      _localDepth = _memory.localDepth;
      _focusPending = widget.focusPath != null;
    }
  }

  /// Leaving (back, «Apri nell'editor»): the view is remembered for the
  /// next ⤢. In [deactivate], not in [dispose]: the map, a child, is
  /// still there to say where its nodes and its camera are.
  @override
  void deactivate() {
    _remember();
    super.deactivate();
  }

  void _remember() {
    final state = _state;
    if (state == null) return;
    _memory
      ..state = state
      ..startLevel = _startLevel
      ..selectedKey = _selectedKey
      ..selectedFile = _selectedFile()
      ..local = _localRoot
      ..localDepth = _localDepth;
    // Senza mappa a schermo (impostazioni ancora da leggere) resta la
    // camera di prima.
    if (_view.positions == null) return;
    final positions = _view.positionsByKey();
    if (positions.isNotEmpty) _memory.positions = positions;
    _memory.camera = _view.autoFit
        ? null
        : (scale: _view.scale, offset: _view.offset);
  }

  /// The file of the selected node: a file's path, a symbol's file; null
  /// for a folder, a library or none.
  String? _selectedFile() {
    final key = _selectedKey;
    if (key == null) return null;
    final view = _code?.view;
    final unit = view?.indexOf(key);
    if (view != null && unit != null) {
      return switch (view.kindOf(unit)) {
        CodeUnitKind.file => view.pathOf(unit),
        CodeUnitKind.symbol => view.source.files[view.symbolFileOf(unit)],
        _ => null,
      };
    }
    return key.startsWith('file:') ? key.substring('file:'.length) : null;
  }

  @override
  void dispose() {
    _dropTimeline();
    unawaited(_settings.flush());
    _forcesTimer?.cancel();
    _searchTimer?.cancel();
    _search.dispose();
    _view.dispose();
    super.dispose();
  }

  CodeUnitKind? _kindOf(int unit) {
    final view = _code?.view;
    if (view == null || unit < 0 || unit >= view.unitCount) return null;
    return view.kindOf(unit);
  }

  /// The note of a file unit in the vault, if it has one.
  String? _vaultNote(int unit) {
    if (_kindOf(unit) != CodeUnitKind.file) return null;
    final notes = ref.read(vaultNotesProvider).valueOrNull;
    if (notes == null) return null;
    return notes.ofFile(p.join(widget.projectPath, _code!.view.pathOf(unit)));
  }

  // ---------------------------------------------------------------- settings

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

  void _setPanel(bool open) => _change((s) => s.copyWith(panelOpen: open));

  void _setFilters(GraphFilters filters) =>
      _change((s) => s.copyWith(filters: filters));

  void _resetFilters() => _setFilters(const GraphFilters());

  /// «Azzera filtri» on a Vicinato whose root they hide: the defaults, and,
  /// when the root has no file of code, the switch its kind needs (a
  /// library's «Librerie», a test's «Test», a document's «Documenti», a
  /// platform file's «Piattaforme»), so the root shows again.
  void _showRoot(CodeLocalRoot root) {
    final source = _queryGraph?.source;
    final kinds = <SourceKind>{
      for (final f in root.files)
        if (source?.indexOf(f) case final i?) source!.kindOf(i),
    };
    _setFilters(
      kinds.contains(SourceKind.code)
          ? const GraphFilters()
          : GraphFilters(
              tests: kinds.contains(SourceKind.test),
              docs: kinds.contains(SourceKind.doc),
              libraries: root.libraries.isNotEmpty,
              platforms: kinds.contains(SourceKind.platform),
            ),
    );
  }

  void _setGroups(List<GraphGroup> groups) =>
      _change((s) => s.copyWith(groups: () => List.unmodifiable(groups)));

  /// A tap on a group in the legend turns it off, or back on. The groups
  /// shown (the computed «Per area», when the user set none) become the
  /// user's.
  void _toggleGroup(int index) {
    final current = _current;
    if (current == null) return;
    final groups = [..._groupsOf(current)];
    if (index >= groups.length) return;
    groups[index] = groups[index].copyWith(enabled: !groups[index].enabled);
    _setGroups(groups);
  }

  void _setDisplay(GraphDisplay display) =>
      _change((s) => s.copyWith(display: display));

  /// The forces change in the settings now, and reach the running layout
  /// within [_forcesPause].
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

  /// The groups that paint: the user's, or «Per area» computed from the
  /// files the filters keep while the user has set none (spec F3 §2.5: a
  /// default that is never written down).
  List<GraphGroup> _groupsOf(GraphViewSettings settings) =>
      settings.groups ?? (_presets?.first.groups ?? const []);

  // -------------------------------------------------------------- the view

  /// [path] relative to the project, or null when it is outside it.
  String? _relative(String? path) {
    if (path == null || path.isEmpty) return null;
    final unified = path.replaceAll(r'\', '/');
    if (!p.isAbsolute(unified)) return p.posix.normalize(unified);
    final root = p.normalize(widget.projectPath);
    if (!p.isWithin(root, unified)) return null;
    return p.relative(unified, from: root).replaceAll(r'\', '/');
  }

  /// graphify's symbols of [graph], indexed once per graph; null without
  /// graphify.
  CodeSymbols? _symbolsFor(GraphifyGraph? graph) {
    if (!identical(graph, _symbolsFrom)) {
      _symbolsFrom = graph;
      _symbols = graph == null ? null : CodeSymbols(graph);
      _symbolsWritten = null;
    }
    return _symbols;
  }

  /// [source]'s files and libraries less what [filters] take out, worked
  /// out again only when either changes (or graphify's symbols do: the
  /// search looks into them too). A «Filtra» that names the runs (`run:*`,
  /// `verdict:`, F4 spec §3.8) reads them from [runs], and again when they
  /// change; masks that come out the same stay the same instance, so a
  /// rescan that says the same moves nothing.
  CodeFilterMasks _masksFor(
    SourceGraph source,
    GraphFilters filters,
    ProjectRunOverlay? runs,
  ) {
    var g = _queryGraph;
    if (g == null ||
        !identical(g.symbols, _symbols) ||
        !(identical(g.source, source) ||
            g.source.fingerprint == source.fingerprint)) {
      g = _queryGraph = CodeGraphQuery(source, symbols: _symbols);
      _masks = null;
    }
    final byRuns = namesRuns(filters.query) ? runs : null;
    if (_masks == null ||
        filters != _maskedBy ||
        !identical(byRuns, _maskedRuns)) {
      final onlyRuns = _masks != null && filters == _maskedBy;
      _maskedBy = filters;
      _maskedRuns = byRuns;
      final masks = codeFilterMasks(
        byRuns == null ? g : _runsQueryOf(byRuns),
        filters,
      );
      final old = _masks;
      if (onlyRuns &&
          old != null &&
          listEquals(old.files, masks.files) &&
          listEquals(old.libraries, masks.libraries)) {
        return old;
      }
      _masks = masks;
      // I preset sul solo codice che «Filtra» tiene: accendere «Test» o
      // «Documenti» non rimescola i colori delle aree.
      final code = g.source;
      _presets = CodeGraphModel.presetsOf(
        code,
        excludedFiles: Uint8List.fromList([
          for (var i = 0; i < code.fileCount; i++)
            masks.files[i] != 0 || code.kindOf(i) != SourceKind.code ? 1 : 0,
        ]),
      );
    }
    return _masks!;
  }

  /// The view of [state] on [source], with what [masks] keep.
  CodeGraphView _build(
    SourceGraph source,
    CodeViewState state,
    CodeFilterMasks masks,
    GraphFilters filters,
  ) => _viewOf(source, state, masks, filters, null);

  /// The view of [state] on [source] with what [masks] keep, or, with
  /// [local], the Vicinato's files at the Files level. With [unborn] (per
  /// file, the time-lapse's growth) those files are left out too, while
  /// «importa X, importato da Y» counts as without them and the folders
  /// are cut at [folderDepth]: the final view's (F4 spec §6.2).
  CodeGraphView _viewOf(
    SourceGraph source,
    CodeViewState state,
    CodeFilterMasks masks,
    GraphFilters filters,
    CodeLocalGraph? local, {
    Uint8List? unborn,
    int? folderDepth,
  }) {
    Uint8List out(Uint8List base) {
      if (unborn == null) return base;
      final both = Uint8List(base.length);
      for (var i = 0; i < base.length; i++) {
        both[i] = base[i] != 0 || (i < unborn.length && unborn[i] != 0) ? 1 : 0;
      }
      return both;
    }

    if (local != null) {
      // Il Vicinato: i file tenuti, a livello File, con i loro simboli.
      return CodeGraphView.build(
        source,
        CodeViewState(level: CodeLevel.files, symbolFiles: state.symbolFiles),
        excludedFiles: out(local.excludedFiles),
        excludedLibraries: local.excludedLibraries,
        excludedArcs: local.excludedArcs,
        keepLibraryLink: local.keepsLibraryLink,
        // «importa X, importato da Y» resta quello del file, fra i file
        // che i filtri tengono: non quello degli archi del Vicinato.
        countsExcludedFiles: masks.files,
        tests: true,
        docs: true,
        platforms: true,
        libraries: filters.libraries,
        symbols: _symbols,
        folderDepth: folderDepth,
      );
    }
    return CodeGraphView.build(
      source,
      state,
      excludedFiles: out(masks.files),
      excludedLibraries: masks.libraries,
      countsExcludedFiles: unborn == null ? null : masks.files,
      // Le maschere tengono già fuori test, documenti e piattaforme spenti.
      tests: true,
      docs: true,
      platforms: true,
      libraries: filters.libraries,
      symbols: _symbols,
      folderDepth: folderDepth,
    );
  }

  /// Where the map starts on [source]: its level, and [widget.focusPath]
  /// shown and selected.
  CodeViewState _initialState(
    SourceGraph source,
    CodeFilterMasks masks,
    GraphFilters filters,
  ) {
    _startLevel = CodeGraphView.initialLevel(
      source,
      excludedFiles: masks.files,
    );
    return _withFocus(
      source,
      CodeViewState(level: _startLevel),
      masks,
      filters,
      local: true,
    );
  }

  /// [state] with the file of [widget.focusPath] shown and selected: its
  /// folder opened at the Folders level, no longer closed at the Files
  /// level; with [local], the map shows its Vicinato at [widget.depth]. A
  /// file the view does not show (a test, a document, one gone, one the
  /// filters take out) changes nothing.
  CodeViewState _withFocus(
    SourceGraph source,
    CodeViewState state,
    CodeFilterMasks masks,
    GraphFilters filters, {
    required bool local,
  }) {
    final focus = _relative(widget.focusPath);
    final file = focus == null ? null : source.indexOf(focus);
    if (focus == null || file == null) return state;
    final probe = _build(source, state, masks, filters);
    if (probe.unitOfFile(file) < 0) return state;
    _selectedKey = 'file:$focus';
    _selectedBySearch = false;
    if (local) {
      // Il Vicinato del file, alla profondità della mappa; sotto, le
      // cartelle con la sua aperta.
      _localRoot = CodeLocalRoot(
        key: 'file:$focus',
        label: p.posix.basename(focus),
        files: [focus],
      );
      _localDepth = widget.impact ? null : widget.depth;
      _impact = widget.impact;
      _localExtra = 0;
    }
    final fit = _revealing(probe, state, folder: probe.folderOfFile(file));
    // Si costruisce la mappa: quello che è caduto lo si dice dopo il frame.
    if (fit != null && fit.dropped) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sayFit(fit));
    }
    return fit?.state ?? state;
  }

  /// [state] with [folder] shown as its files (opened at the Folders
  /// level, no longer closed at the Files level) and [symbols]' symbols
  /// shown, held within [CodeGraphView.maxUnits] on [levels], a view of the
  /// levels ([fitCodeView]: the oldest symbols, then the oldest openings
  /// go first). Null when it shows them so already.
  CodeViewFit? _revealing(
    CodeGraphView levels,
    CodeViewState state, {
    String? folder,
    String? symbols,
  }) {
    var next = state;
    String? newFolder;
    if (folder != null) {
      if (state.level == CodeLevel.files) {
        if (state.closedFolders.contains(folder)) {
          next = next.copyWith(
            closedFolders: {...state.closedFolders}..remove(folder),
          );
        }
      } else if (!state.openFolders.contains(folder)) {
        next = next.copyWith(openFolders: [...state.openFolders, folder]);
        newFolder = folder;
      }
    }
    String? newSymbols;
    if (symbols != null && !state.symbolFiles.contains(symbols)) {
      next = next.copyWith(symbolFiles: [...state.symbolFiles, symbols]);
      newSymbols = symbols;
    }
    if (identical(next, state)) return null;
    return fitCodeView(
      levels,
      next,
      newFolder: newFolder,
      newSymbols: newSymbols,
    );
  }

  /// The levels [state] shows on [view]'s sources: [view] itself, or, in
  /// the Vicinato, the view the levels would show (the cap is theirs).
  CodeGraphView _levelsFor(CodeGraphView view, CodeViewState state) =>
      _localRoot == null || _masks == null || _maskedBy == null
      ? view
      : _build(view.source, state, _masks!, _maskedBy!);

  /// The model of [source] in the current state and [settings], built
  /// again only when either changed: a reload that read the same files
  /// keeps the view, one that removed an open folder drops only that
  /// opening, and new groups repaint the same layout.
  CodeGraphModel _modelFor(
    SourceGraph source,
    GraphViewSettings settings,
    ProjectRunOverlay? runs,
  ) {
    final filters = settings.filters;
    final masks = _masksFor(source, filters, runs);
    var state = _state ??= _initialState(source, masks, filters);
    if (_focusPending) {
      _focusPending = false;
      // Il file aperto adesso, se è un altro da quello lasciato selezionato
      // (un file, o il file di un simbolo): sopra la vista ritrovata (nel
      // Vicinato, la sua nuova radice).
      final focus = _relative(widget.focusPath);
      if (focus != null && (focus != _leftOnFile || widget.impact)) {
        state = _state = _withFocus(
          source,
          state,
          masks,
          filters,
          local: _localRoot != null || widget.impact,
        );
      }
    }
    final kept = state.keepingFiles((f) => source.indexOf(f) != null);
    if (!identical(kept, state)) state = _state = kept;
    final local = _localIn(source, masks, settings);
    final shown = _shown;
    var view = shown;
    if (view == null ||
        state != _builtFor ||
        !identical(masks, _builtWith) ||
        !identical(local, _builtLocal) ||
        !identical(_symbols, _builtSymbols) ||
        !(identical(source, _builtFrom) ||
            source.fingerprint == _builtFrom!.fingerprint)) {
      if (local != null) {
        view = _viewOf(source, state, masks, filters, local);
      } else {
        view = _build(source, state, masks, filters);
        // Cade solo l'apertura di una cartella che non c'è più (un
        // ricaricamento l'ha tolta): una che i filtri nascondono resta, e
        // torna aperta quando si vede di nuovo.
        final there = {
          for (var f = 0; f < source.folders.length; f++) view.cutFolderOf(f),
        };
        final open = state.keepingFolders(there.contains);
        if (!identical(open, state)) {
          state = _state = open;
          view = _build(source, state, masks, filters);
        }
      }
      _carry = shown == null ? null : codeCarry(shown, view);
      _builtFrom = source;
      _builtFor = state;
      _builtWith = masks;
      _builtLocal = local;
      _builtSymbols = _symbols;
      _shown = view;
    }
    final groups = _groupsOf(settings);
    final code = _finalCode;
    if (code != null &&
        identical(code.view, view) &&
        _sameGroups(groups, _paintedWith) &&
        identical(runs, _markedWith) &&
        settings.display.runs == _marksOn) {
      return code;
    }
    _paintedWith = groups;
    _markedWith = runs;
    _marksOn = settings.display.runs;
    final next = _paint(view, settings, runs);
    // Una rilettura dà esecuzioni nuove anche quando dicono lo stesso: lo
    // stesso modello, allora, non uno uguale.
    if (code != null &&
        identical(code.view, view) &&
        next.model.sameContent(code.model)) {
      return code;
    }
    return _finalCode = next;
  }

  /// [view] painted: the groups' colours, the runs' marks and who depends
  /// on what. The groups read the runs on the files, as the search does
  /// («Per esecuzione», and any group naming `run:` or `verdict:`):
  /// through [query] when given, else through [runs].
  CodeGraphModel _paint(
    CodeGraphView view,
    GraphViewSettings settings,
    ProjectRunOverlay? runs, {
    CodeGraphQuery? query,
  }) {
    final groups = _groupsOf(settings);
    final g = query ?? _runsQueryOf(runs);
    return CodeGraphModel.of(
      view,
      groups: groups,
      // Le query dei gruppi su tutti i nodi, una volta per gruppi e query:
      // a ogni passo del time-lapse cambia solo la vista (F4-PERF-2).
      winners: codeUnitWinners(view, g, _groupWinners.of(groups, g)),
      // L'indice delle sorgenti della vista: una rilettura uguale tiene la
      // vista, e i suoi indici dei file.
      blast: BlastIndex.of(view.source),
      runs: runs,
      tests: settings.filters.tests,
      // «Esecuzioni sui file»: un'altra pittura, mai un altro layout.
      marks: settings.display.runs,
    );
  }

  /// The Vicinato's depth and directions: the saved ones, with the depth
  /// the map opened it at until the user picks one.
  GraphLocalSettings _localSettings(GraphViewSettings settings) {
    if (_impact) {
      return settings.local.copyWith(depth: 2, incoming: true, outgoing: false);
    }
    final depth = _localDepth;
    return depth == null
        ? settings.local
        : settings.local.copyWith(
            depth: depth.clamp(
              GraphLocalSettings.depthRange.min,
              GraphLocalSettings.depthRange.max,
            ),
          );
  }

  /// What the Vicinato keeps of [source] (the same instance while none of
  /// its inputs changes), or null: not in the Vicinato, or its root is not
  /// on the map (the filters take it out, or it is gone).
  CodeLocalGraph? _localIn(
    SourceGraph source,
    CodeFilterMasks masks,
    GraphViewSettings settings,
  ) {
    final root = _localRoot;
    if (root == null) return _local = null;
    final local = _localSettings(settings);
    final key = (
      source.fingerprint,
      masks,
      root,
      local,
      _localExtra,
      settings.filters.libraries,
    );
    if (key == _localFor) return _local;
    _localFor = key;
    final files = [
      for (final f in root.files)
        if (source.indexOf(f) case final i? when masks.files[i] == 0) i,
    ];
    final libraries = [
      if (settings.filters.libraries)
        for (final name in root.libraries)
          if (_queryGraph!.libraryIndexOf(name) case final l?
              when masks.libraries[l] == 0)
            l,
    ];
    if (files.isEmpty && libraries.isEmpty) return _local = null;
    return _local = codeLocalGraph(
      source,
      masks,
      rootFiles: files,
      rootLibraries: libraries,
      settings: local,
      libraries: settings.filters.libraries,
      extra: _localExtra,
    );
  }

  /// «Vicinato» on [unit]: the map shows the files around it (a folder's
  /// files, a symbol's file, a library), selected. With [impact]
  /// («Impatto»), who depends on it instead, without saving anything.
  void _enterLocal(int unit, {bool impact = false}) {
    final view = _code?.view;
    if (view == null || unit < 0 || unit >= view.unitCount) return;
    final key = view.keys[unit];
    final source = view.source;
    final root = switch (view.kindOf(unit)) {
      CodeUnitKind.folder => CodeLocalRoot(
        key: key,
        label: _titleOf(view, unit),
        files: [for (final f in view.filesOf(unit)) source.files[f]],
      ),
      CodeUnitKind.file => CodeLocalRoot(
        key: key,
        label: view.labelOf(unit),
        files: [view.pathOf(unit)],
      ),
      CodeUnitKind.library => CodeLocalRoot(
        key: key,
        label: view.pathOf(unit),
        libraries: [view.pathOf(unit)],
      ),
      // Il Vicinato di un simbolo è quello del suo file, e la striscia lo
      // dice.
      CodeUnitKind.symbol => CodeLocalRoot(
        key: key,
        label:
            '${view.labelOf(unit)} · '
            '${p.posix.basename(source.files[view.symbolFileOf(unit)])}',
        files: [source.files[view.symbolFileOf(unit)]],
      ),
    };
    setState(() {
      _localRoot = root;
      _localExtra = 0;
      _impact = impact;
      // L'«Impatto» non porta la profondità della mappa: Esc torna al
      // Vicinato salvato.
      if (impact) _localDepth = null;
      _selectedKey = key;
      _selectedBySearch = false;
    });
    _fitAfterFrame();
  }

  /// Whether «Impatto» applies to [unit]: a Dart file or a folder, where
  /// the sources say who depends on what; not on the root of the Impatto
  /// shown. Hidden elsewhere, as «importa» is (F4-UX-16): the details say
  /// why («dipendenze: solo nel Dart»).
  bool _canImpact(int unit) {
    final code = _code;
    final kind = _kindOf(unit);
    if (code == null || !code.knowsDependents) return false;
    if (_impact && code.view.keys[unit] == _localRoot?.key) return false;
    return kind == CodeUnitKind.folder ||
        (kind == CodeUnitKind.file && code.view.pathOf(unit).endsWith('.dart'));
  }

  /// Esc or ✕ on the «Impatto»: back to the user's own Vicinato of the
  /// same root, the selection kept.
  void _exitImpact() {
    setState(() {
      _impact = false;
      _localExtra = 0;
    });
    _fitAfterFrame();
  }

  String _titleOf(CodeGraphView view, int unit) =>
      view.pathOf(unit) == '.' ? view.labelOf(unit) : view.pathOf(unit);

  /// Back to the levels; the selection stays.
  void _exitLocal() {
    setState(() {
      _localRoot = null;
      _localExtra = 0;
      _localDepth = null;
      _impact = false;
    });
    _fitAfterFrame();
  }

  /// ✕ on a Vicinato whose root the map cannot show: forgotten, with the
  /// selection it came with.
  void _forgetLocal() => setState(() {
    if (_selectedKey == _localRoot?.key) _deselectNow();
    _localRoot = null;
    _localExtra = 0;
    _localDepth = null;
    _impact = false;
  });

  /// The Vicinato's depth and directions, saved with the graph's settings;
  /// the depth the map opened it at gives way, and so does the «Impatto»:
  /// what the strip shows now is what is saved.
  void _setLocal(GraphLocalSettings local) {
    setState(() {
      _localExtra = 0;
      _localDepth = null;
      _impact = false;
    });
    _change((s) => s.copyWith(local: local));
  }

  void _showMore() => setState(() => _localExtra += LocalGraphRequest.moreStep);

  /// A map that changed its nodes is fitted again once laid out anew.
  void _fitAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _view.fit();
  });

  /// Whether «Mostra i simboli» applies to [unit]: a file graphify has
  /// symbols for, not showing them yet.
  bool _canShowSymbols(int unit) {
    final view = _code?.view;
    final symbols = _symbols;
    if (view == null || symbols == null || _kindOf(unit) != CodeUnitKind.file) {
      return false;
    }
    final path = view.pathOf(unit);
    return symbols.has(path) && !view.showsSymbolsOf(path);
  }

  /// The file whose symbols [unit] stands for: a symbol's file, or a file
  /// showing its symbols; null otherwise.
  String? _symbolFileOf(int unit) {
    final view = _code?.view;
    switch (_kindOf(unit)) {
      case CodeUnitKind.symbol:
        return view!.source.files[view.symbolFileOf(unit)];
      case CodeUnitKind.file:
        final path = view!.pathOf(unit);
        return view.showsSymbolsOf(path) ? path : null;
      default:
        return null;
    }
  }

  /// «Mostra i simboli»: the file's symbols around it.
  void _showSymbols(int unit) {
    final state = _state;
    final view = _code?.view;
    if (state == null || view == null) return;
    final fit = _revealing(
      _levelsFor(view, state),
      state,
      symbols: view.pathOf(unit),
    );
    if (fit == null) return;
    _setState(fit.state);
    _sayFit(fit);
  }

  /// «Nascondi i simboli» (on a symbol, or on its file): they go, and the
  /// file is selected.
  void _hideSymbols(int unit) {
    final path = _symbolFileOf(unit);
    if (path != null) _hideSymbolsOf(path, select: 'file:$path');
  }

  void _hideSymbolsOf(String path, {String? select}) {
    final state = _state;
    if (state == null) return;
    _setState(
      state.copyWith(
        symbolFiles: [
          for (final f in state.symbolFiles)
            if (f != path) f,
        ],
      ),
      select: select,
    );
  }

  /// Whether graphify wrote its graph before [path] last changed: the
  /// file's symbols may be others now. False when either cannot be read.
  bool _symbolsOlderThan(String path) {
    try {
      final written = _symbolsWritten ??= File(
        GraphifyGraphLoader.graphPath(widget.projectPath),
      ).lastModifiedSync();
      return File(
        p.join(widget.projectPath, path),
      ).lastModifiedSync().isAfter(written);
    } on FileSystemException {
      return false;
    }
  }

  static bool _sameGroups(List<GraphGroup> a, List<GraphGroup>? b) {
    if (identical(a, b)) return true;
    if (b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _setState(CodeViewState next, {String? select, bool deselect = false}) {
    setState(() {
      _state = next;
      if (select != null) {
        _selectedKey = select;
        _selectedBySearch = false;
      } else if (deselect) {
        _selectedKey = null;
        _selectedBySearch = false;
      }
    });
  }

  /// «Cartelle» or «File»: that level (leaving the Vicinato), nothing
  /// opened; the files showing their symbols keep them.
  void _setLevel(CodeLevel level) {
    final state = _state;
    if (_localRoot != null) {
      _localRoot = null;
      _localExtra = 0;
      _localDepth = null;
      _impact = false;
      if (state?.level == level) {
        setState(() {});
        _fitAfterFrame();
        return;
      }
    }
    if (state?.level == level) return;
    _setState(
      CodeViewState(level: level, symbolFiles: state?.symbolFiles ?? const []),
    );
  }

  /// «Apri la cartella»: at the Folders level the folder becomes its files,
  /// closing the oldest openings first past [CodeGraphView.maxUnits]; at
  /// the Files level a closed folder shows its files again. Its most
  /// connected file is selected (the folder's node is gone: Enter and the
  /// screen reader keep a place), and a screen reader hears what opened.
  void _openFolder(int unit) {
    final code = _code;
    final state = _state;
    if (code == null || state == null) return;
    final view = code.view;
    final folder = view.pathOf(unit);
    final fit = _revealing(view, state, folder: folder);
    if (fit == null) return;
    final opened = fit.state.level == CodeLevel.files
        ? !fit.state.closedFolders.contains(folder)
        : fit.state.openFolders.contains(folder);
    int? top;
    if (opened) {
      for (final f in view.filesOf(unit)) {
        if (top == null || _degreeOf(view, f) > _degreeOf(view, top)) top = f;
      }
    }
    _setState(
      fit.state,
      select: top == null ? null : 'file:${view.source.files[top]}',
      deselect: top == null,
    );
    _sayFit(fit);
    if (opened) {
      _announce(_t.cgOpened(folder, view.cardinalityOf(unit)));
    }
  }

  static int _degreeOf(CodeGraphView view, int file) =>
      view.importsOf(file) + view.importedByOf(file);

  /// Says [message] to a screen reader.
  void _announce(String message) {
    if (!mounted) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        TextDirection.ltr,
      ),
    );
  }

  /// What [fitCodeView] took away to stay under the cap, said: «Ho nascosto
  /// i simboli di a.dart e richiuso lib/x per restare sotto i 2.000 nodi».
  void _sayFit(CodeViewFit fit) {
    if (!fit.dropped) return;
    final what = [
      if (fit.unshown.isNotEmpty)
        _t.cgHidSymbols(fit.unshown.map(p.posix.basename).join(', ')),
      if (fit.closed.isNotEmpty) _t.cgReclosed(fit.closed.join(', ')),
    ];
    _say(_t.cgFitSaid(what.join(_t.cgAnd)));
  }

  /// «Chiudi la cartella» on a file: its folder is one bubble again, and
  /// selected.
  void _closeFolderOf(int unit) {
    final code = _code;
    final state = _state;
    if (code == null || state == null) return;
    final view = code.view;
    final folder = view.folderOfFile(view.filesOf(unit).first);
    _setState(
      state.level == CodeLevel.folders
          ? state.copyWith(
              openFolders: [
                for (final f in state.openFolders)
                  if (f != folder) f,
              ],
            )
          : state.copyWith(closedFolders: {...state.closedFolders, folder}),
      select: 'dir:$folder',
    );
  }

  /// ✕ on the strip: an open folder closes, a closed one opens.
  void _undoOpening(String folder) {
    final state = _state;
    if (state == null) return;
    _setState(
      state.level == CodeLevel.folders
          ? state.copyWith(
              openFolders: [
                for (final f in state.openFolders)
                  if (f != folder) f,
              ],
            )
          : state.copyWith(
              closedFolders: {...state.closedFolders}..remove(folder),
            ),
    );
  }

  /// «Azzera»: back to the level the project starts at, nothing opened and
  /// no symbols shown.
  void _resetOpenings() => _setState(CodeViewState(level: _startLevel));

  /// The absolute path of a file unit, if the file is still on disk;
  /// otherwise says so and reads the sources again.
  String? _existingFile(int unit) {
    final code = _code;
    if (code == null) return null;
    final view = code.view;
    final relative = view.kindOf(unit) == CodeUnitKind.symbol
        ? view.source.files[view.symbolFileOf(unit)]
        : view.pathOf(unit);
    final absolute = p.join(widget.projectPath, relative);
    if (File(absolute).existsSync()) return absolute;
    _say(_t.cgFileGone);
    ref.invalidate(projectSourceGraphProvider(widget.projectPath));
    return null;
  }

  /// «Apri nell'editor»: back to the project, with this file open.
  void _openInEditor(int unit) {
    final path = _existingFile(unit);
    if (path != null) Navigator.of(context).pop(path);
  }

  /// «In una finestra»: the file in a document window of its own; the
  /// screen stays.
  Future<void> _openInWindow(int unit) async {
    final path = _existingFile(unit);
    if (path == null) return;
    final open = widget.openWindow ?? (args) => openPanelWindow(args);
    try {
      await open(
        PanelWindowArgs(
          DetachablePanel.document,
          extras: {
            'path': path,
            'title': p.basename(path),
            'project': widget.projectPath,
          },
        ),
      );
    } catch (e) {
      _say(_t.cgCannotOpenWindow('$e'));
    }
  }

  /// A message that floats above the info bar's band, so the bar's
  /// buttons stay usable while it shows.
  void _say(String message) {
    if (!mounted) return;
    const margin = GraphPanelHost.margin;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(
            16,
            0,
            16,
            GraphInfoBar.height + 3 * margin,
          ),
        ),
      );
  }

  void _select(int unit) {
    final code = _code;
    if (code == null || unit < 0 || unit >= code.view.unitCount) return;
    setState(() {
      _selectedKey = code.view.keys[unit];
      _selectedBySearch = false;
    });
  }

  void _deselectNow() {
    _selectedKey = null;
    _selectedBySearch = false;
  }

  /// The selected unit as the map shows it, or null.
  int? get _selectedUnit {
    final key = _selectedKey;
    return key == null ? null : _code?.view.indexOf(key);
  }

  /// Esc: stops the time-lapse; then leaves the «Impatto» for the saved
  /// Vicinato; then deselects when
  /// a node is selected, else leaves the Vicinato (or forgets one whose
  /// root the map cannot show); otherwise the page goes back.
  bool _onEscape() {
    // Il time-lapse si ferma prima di tutto.
    if (_playback != null || _growthPending) {
      _closeTimeline();
      return true;
    }
    // L'«Impatto» si chiude per primo: torna il Vicinato salvato.
    if (_impact && _localRoot != null) {
      _exitImpact();
      return true;
    }
    if (_selectedUnit != null) {
      setState(_deselectNow);
      return true;
    }
    if (_localRoot != null) {
      if (_local != null) {
        _exitLocal();
      } else {
        _forgetLocal();
      }
      return true;
    }
    return false;
  }

  void _retry() =>
      ref.invalidate(projectSourceGraphProvider(widget.projectPath));

  // ----------------------------------------------------------------- search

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
      _walkedKey = null;
      // Svuotare il campo toglie anche la selezione che la ricerca ha dato.
      if (query.isEmpty && _selectedBySearch) _deselectNow();
    });
  }

  /// What the query takes on [view] (the same instance while neither
  /// changes). A query in error takes nothing: the row says why instead.
  CodeSearchResult? _searchIn(CodeGraphView view) {
    final query = _query;
    final g = _runsQuery();
    final key = (view, query, g);
    if (_searchedFor == key) return _found;
    _searchedFor = key;
    _searchError = null;
    if (query.isEmpty) return _found = null;
    final parsed = GraphQuery.parse(query, fields: QueryFields.code);
    if (!parsed.isValid) _searchError = parsed.error;
    return _found = searchCode(parsed, g, view);
  }

  /// The sources' query with the runs on the files ([_markedWith]): what
  /// `run:*` and `verdict:` look into (F4 spec §3.8).
  CodeGraphQuery _runsQuery() => _runsQueryOf(_markedWith);

  /// The sources' query with [runs] on the files: what the search, «Filtra»
  /// and the groups look into; the same instance for the same sources and
  /// runs.
  CodeGraphQuery _runsQueryOf(ProjectRunOverlay? runs) {
    final base = _queryGraph!;
    final key = (base, runs);
    final known = _searchGraphFor;
    if (known != null &&
        identical(known.$1, base) &&
        identical(known.$2, runs)) {
      return _searchGraph!;
    }
    _searchGraphFor = key;
    return _searchGraph = base.withRuns(
      CodeGraphModel.queryRunsOf(runs, base.source),
    );
  }

  /// «Evidenzia» [query] (F4 spec §5.1, D14): the search shows it, as if
  /// typed; nothing is saved.
  void _highlight(String query) {
    _search.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _applyQuery();
  }

  /// A tap on «◯ N FILE SCRITTI DA AGENTI»: every file a run wrote,
  /// highlighted, and «Test» on when one of them is a test the filters
  /// hide (a change of the filters, seen in their chip and undone there).
  void _highlightRuns() {
    final runs = _markedWith;
    final masks = _masks;
    final source = _queryGraph?.source;
    final current = _current;
    if (runs != null &&
        masks != null &&
        source != null &&
        current != null &&
        !current.filters.tests) {
      for (var f = 0; f < source.fileCount; f++) {
        if (masks.files[f] != 0 &&
            source.kindOf(f) == SourceKind.test &&
            runs.ofFile(f) != null) {
          _setFilters(current.filters.copyWith(tests: true));
          break;
        }
      }
    }
    _highlight(CodeGraphModel.runQueryOf(null));
  }

  /// Selects the next ([step] 1) or previous (-1) match and centres it at
  /// the zoom where labels are full (after «Soglia del testo»). A file
  /// inside a closed folder opens the folder first (spec F3 §6.5).
  void _walk(int step) {
    _applyQuery();
    final code = _code;
    final state = _state;
    if (code == null || state == null) return;
    final view = code.view;
    final matches = _searchIn(view)?.keys ?? const <String>[];
    if (matches.isEmpty) return;
    final n = matches.length;
    // Da dove si era: per chiave, perché aprire una cartella può togliere
    // la sua bolla dalle corrispondenze.
    final at = _walkedKey == null ? -1 : matches.indexOf(_walkedKey!);
    final from = at >= 0 ? at : _walked;
    final next = from < 0
        ? (step > 0 ? 0 : n - 1)
        : ((from + step) % n + n) % n;
    final key = matches[next];
    var select = key;
    CodeViewFit? fit;
    if (view.indexOf(key) == null) {
      // Da mostrare: un file in una cartella chiusa la apre, un simbolo
      // mostra i simboli del suo file (e apre la sua cartella), sotto il
      // tetto dei 2.000 nodi.
      String? path;
      String? symbols;
      if (key.startsWith('file:')) {
        path = key.substring('file:'.length);
      } else if (key.startsWith('sym:')) {
        final graph = _symbols!.graph;
        final node = graph.indexOf(key.substring('sym:'.length))!;
        path = symbols = graph.sourceFileOf(node)!;
        // Oltre i primi maxPerFile il simbolo non c'è: si va al suo file.
        if (_symbols!.of(path).indexOf(node) >= CodeSymbols.maxPerFile) {
          select = 'file:$path';
        }
      }
      final file = path == null ? null : view.source.indexOf(path);
      if (file != null) {
        final levels = _levelsFor(view, state);
        fit = _revealing(
          levels,
          state,
          folder: _localRoot == null ? levels.folderOfFile(file) : null,
          symbols: symbols,
        );
      }
    }
    setState(() {
      if (fit != null) _state = fit.state;
      _walked = next;
      _walkedKey = key;
      _selectedKey = select;
      _selectedBySearch = true;
    });
    if (fit != null) _sayFit(fit);
    // Dopo il frame: la barra d'info appena comparsa è già un inset, e il
    // nodo (anche uno appena uscito dalla sua cartella) è sulla mappa.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _view.centreOnKey(select, minScale: _view.labelFadeEnd);
    });
  }

  /// ⏷: what the search says becomes «Filtra».
  void _useSearchAsFilter(String query) {
    final current = _current;
    if (current == null) return;
    _setFilters(current.filters.copyWith(query: query));
  }

  // ------------------------------------------------------------- time-lapse

  /// The `file:` key of every file of [source], by file index: what the
  /// timeline's masks are asked over (one list per sources).
  List<String> _fileKeysOf(SourceGraph source) {
    if (!identical(source, _fileKeysFor)) {
      _fileKeysFor = source;
      _fileKeys = List.unmodifiable([for (final f in source.files) 'file:$f']);
    }
    return _fileKeys;
  }

  /// The time-lapse of [view] (the map as shown: its files, not the ones
  /// the filters or the Vicinato leave out, so every step changes it), from
  /// git's [births] and the memory's [touches]; worked out again only when
  /// one of them changes. [_timelineWhole] is the project's: lumenbistro's
  /// code was added in 8 moments of git, its 1,019 files in 31.
  GraphTimeline _timelineOf(
    CodeGraphView view,
    FileBirths? births,
    RunTouches touches,
  ) {
    final known = _timelineFor;
    if (known != null &&
        identical(known.$1, view) &&
        identical(known.$2, births) &&
        identical(known.$3, touches)) {
      return _timeline!;
    }
    _timelineFor = (view, births, touches);
    final source = view.source;
    final hidden = Uint8List(source.fileCount);
    for (var f = 0; f < source.fileCount; f++) {
      if (view.unitOfFile(f) < 0) hidden[f] = 1;
    }
    final within = touches.within(source.root);
    _timelineWhole = codeTimeline(source, births, within);
    final timeline = codeTimeline(
      source,
      births,
      within,
      excludedFiles: hidden,
    );
    // Le esecuzioni datate che hanno scritto un file della mappa: la fonte
    // che la striscia nomina.
    final root = p.posix.normalize(source.root);
    final runs = <String>{
      for (final t in within)
        if (t.endedAt != null && t.absolutePath != null)
          if (source.indexOf(p.posix.relative(t.absolutePath!, from: root))
              case final f? when hidden[f] == 0)
            t.runId,
    };
    _timelineRuns = runs.length;
    _timelineGit = births != null && births.bornAt.isNotEmpty;
    return _timeline = timeline;
  }

  /// Whether the time-lapse of the map has something to show: the project
  /// has the moments D10 asks ([codePlayable]), and the map at least a
  /// step. Null until git has answered.
  bool? get _playable {
    final whole = _timelineWhole;
    final shown = _timeline;
    if (whole == null || shown == null) return null;
    return codePlayable(whole) && shown.stepCount > 0;
  }

  /// Where the time-lapse's steps come from, after «CRESCITA ·».
  String get _timelineSource {
    final runs = _timelineRuns;
    final said = _t.cgRunsN(runs);
    if (!_timelineGit) return _t.cgNoGitHistory(said);
    return runs == 0 ? _t.cgGitOnly : 'git + $said';
  }

  /// Why 🌱 is off for [t]: what D10 asks, and what there is.
  String _notPlayable(GraphTimeline t) => _t.cgNotPlayable(
    _t.cgRunsN(t.touchMoments),
    _t.cgGitMomentsN(t.bornMoments),
    codeMinTouchMoments,
    codeMinBornMoments,
  );

  /// 🌱: git is read first, the first time («Leggo la storia di git…»),
  /// and the time-lapse starts once the map's timeline is known (the next
  /// frame); again, it closes.
  void _toggleTimeline() {
    if (_playback != null || _growthPending) {
      _closeTimeline();
      return;
    }
    setState(() {
      _gitAsked = true;
      _growthPending = true;
    });
  }

  /// Plays the map as shown, when its timeline has something to show;
  /// otherwise says why (🌱 is off from now on, the same words in its
  /// tooltip).
  void _startTimeline() {
    final code = _finalCode;
    final timeline = _timeline;
    if (!mounted ||
        code == null ||
        timeline == null ||
        !identical(_timelineFor?.$1, code.view)) {
      return;
    }
    if (_playable != true) {
      setState(() {});
      _say(_notPlayable(_timelineWhole!));
      return;
    }
    final source = code.view.source;
    final playback = GraphTimelinePlayback(
      timeline,
      units: code.view.unitCount,
      reducedMotion: MediaQuery.disableAnimationsOf(context),
    )..addListener(_onTimelineFrame);
    setState(() {
      _playback = playback;
      _playingView = code.view;
      _playingTimeline = timeline;
      _playingTouches = ref.read(runTouchesProvider).within(source.root);
      _playingSource = _timelineSource;
      _stepRevision = -1;
      _step = null;
    });
  }

  void _onTimelineFrame() {
    if (mounted) setState(() {});
  }

  /// ✕, Esc, 🌱 again, a change of the map: back to the whole map.
  void _closeTimeline() => setState(_dropTimeline);

  void _dropTimeline() {
    _growthPending = false;
    _playback
      ?..removeListener(_onTimelineFrame)
      ..dispose();
    _playback = null;
    _playingView = null;
    _playingTimeline = null;
    _playingTouches = const [];
    _stepRevision = -1;
    _step = null;
  }

  /// What the map shows at [p]'s step, on [code] (the final model), once
  /// per frame: while it grows, the view with only the files born by
  /// then, cut as the final one; in a reveal, the final view with the
  /// unborn units hidden. The marks are the runs' that had ended by then
  /// (a run without a date from the start). Null at the last step, which
  /// is the map itself.
  _Step? _stepOf(
    CodeGraphModel code,
    GraphViewSettings settings,
    GraphTimelinePlayback playback,
  ) {
    if (playback.atEnd) return null;
    if (playback.revision == _stepRevision && identical(code, _stepFrom)) {
      return _step;
    }
    final view = code.view;
    final source = view.source;
    final unborn = playback.unbornMask(_fileKeysOf(source));
    final finalRuns = _markedWith;
    final runs = finalRuns == null
        ? null
        : ProjectRunOverlay.build(
            source,
            _playingTouches,
            runsInProject: finalRuns.runsInProject,
            until: playback.moment,
          );
    var stepView = view;
    Uint8List? hidden;
    if (playback.mode == GraphTimelineMode.reveal) {
      hidden = unbornUnitsOf(view, unborn);
    } else if (_hidesAny(view, unborn)) {
      stepView = _viewOf(
        source,
        _builtFor!,
        _builtWith!,
        _maskedBy!,
        _builtLocal,
        unborn: unborn,
        folderDepth: view.folderDepth,
      );
    }
    _stepRevision = playback.revision;
    _stepFrom = code;
    // Nessuna esecuzione ha scritto un file della mappa (né alla fine né,
    // quindi, a un passo) e la vista è la finale: il passo cambia solo la
    // maschera dei non nati, il modello è quello finale. Prima lo si
    // ridipingeva a ogni passo (etichette, gruppi, impatto: ~0,5 ms su
    // mille unità) per buttarlo dopo il confronto (F4-PERF-1).
    if (identical(stepView, view) &&
        (finalRuns == null || finalRuns.touchedFiles == 0)) {
      return _step = _Step(code, hidden, runs);
    }
    // I gruppi che nominano le esecuzioni le leggono al passo.
    final byRuns = _groupsOf(settings).any((g) => namesRuns(g.query));
    final painted = _paint(
      stepView,
      settings,
      runs,
      query: byRuns
          ? _queryGraph!.withRuns(CodeGraphModel.queryRunsOf(runs, source))
          : _runsQueryOf(finalRuns),
    );
    return _step = _Step(painted, hidden, runs);
  }

  /// Whether [unborn] (per file) takes out a file [view] shows.
  static bool _hidesAny(CodeGraphView view, Uint8List unborn) {
    for (var f = 0; f < unborn.length; f++) {
      if (unborn[f] != 0 && view.unitOfFile(f) >= 0) return true;
    }
    return false;
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final scan = ref.watch(projectSourceGraphProvider(widget.projectPath));
    // Le note del vault arrivano dopo: la barra rifà le sue azioni.
    ref.watch(vaultNotesProvider);
    final loaded = ref.watch(graphViewSettingsProvider(_scope));
    final settings =
        loaded.valueOrNull ??
        (loaded.hasError ? GraphViewSettings.defaultsFor(_scope) : null);
    if (_layoutForces == null && settings != null) _useForces(settings.forces);
    // I simboli di graphify, se c'è: non si aspettano, arrivano quando
    // arrivano.
    _symbolsFor(
      ref.watch(projectCodeGraphProvider(widget.projectPath)).valueOrNull,
    );
    final source = scan.valueOrNull;
    // Le esecuzioni sui file: null finché la scansione non c'è. L'orologio
    // dei «8 h fa» solo dove qualcuno ha scritto.
    final runs = ref.watch(projectRunOverlayProvider(widget.projectPath));
    _now = runs != null && runs.touchedFiles > 0
        ? ref.watch(runClockProvider).valueOrNull
        : null;
    // Niente vista finché le impostazioni non ci sono: i filtri decidono
    // le unità, e la mappa si dispone una volta sola.
    final whole = source == null || source.fileCount == 0 || settings == null
        ? null
        : _modelFor(source, settings, runs);

    // Il time-lapse: git si legge al primo 🌱; la linea del tempo è della
    // mappa com'è.
    final births = _gitAsked
        ? ref.watch(fileBirthsProvider(widget.projectPath))
        : null;
    final gitKnown = births != null && (births.hasValue || births.hasError);
    final timeline = whole == null || !gitKnown
        ? null
        : _timelineOf(
            whole.view,
            births.valueOrNull,
            ref.watch(runTouchesProvider),
          );
    if (_growthPending && timeline != null) {
      _growthPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _startTimeline());
    }
    var playback = _playback;
    if (playback != null &&
        (whole == null ||
            !identical(whole.view, _playingView) ||
            !identical(timeline, _playingTimeline))) {
      // La mappa è cambiata (un filtro, un livello, il Vicinato, una
      // rilettura, un'esecuzione nuova): il time-lapse si ferma e torna la
      // mappa intera.
      final stale = playback;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(_playback, stale)) _closeTimeline();
      });
      playback = null;
    }
    final step = whole == null || playback == null
        ? null
        : _stepOf(whole, settings!, playback);
    final code = step?.code ?? whole;
    _code = code;
    _stepShown = step;
    final found = code == null ? null : _searchIn(code.view);

    return PageEscapeScope(
      onEscape: _onEscape,
      child: Scaffold(
        body: HudBackground(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(
                  whole,
                  settings,
                  refreshing: source != null && scan.isLoading,
                  timeline: timeline,
                  playing: playback != null,
                ),
                if (code != null && whole != null && settings != null) ...[
                  _legend(code, settings),
                  _searchRow(code, found),
                  if (source!.truncated)
                    _Notice(
                      key: ValueKey('codeGraph.truncated'),
                      text: _t.cgTruncated,
                    ),
                  // Senza archi: per un linguaggio che non si legge, o
                  // perché nessun file Dart ne importa un altro. Niente da
                  // dire sugli import se la mappa non ha codice.
                  if (source.arcCount == 0 && _showsCode(code.view))
                    source.readsImports
                        ? _Notice(
                            key: ValueKey('codeGraph.noImports'),
                            text: context.l10n.cgNoImports,
                          )
                        : _Notice(
                            key: ValueKey('codeGraph.noArcs'),
                            text: context.l10n.cgNoArcs,
                          ),
                  if (_growthPending && timeline == null)
                    _Notice(
                      key: ValueKey('codeGraph.readingGit'),
                      text: _t.cgReadingGit,
                    ),
                  _openingsStrip(whole),
                ],
                Expanded(
                  child: _body(
                    scan,
                    source,
                    code,
                    settings,
                    found,
                    step: step,
                    playback: playback,
                    empty: whole?.view.unitCount == 0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(
    AsyncValue<SourceGraph> scan,
    SourceGraph? source,
    CodeGraphModel? code,
    GraphViewSettings? settings,
    CodeSearchResult? found, {
    required _Step? step,
    required GraphTimelinePlayback? playback,
    required bool empty,
  }) {
    if (source == null) {
      final error = scan.error;
      if (scan.hasError && error is! SourceScanCancelled) {
        // Il perché in italiano; le parole del sistema nel tooltip.
        final why = error is SourceScanException
            ? error.reason
            : _t.cgUnexpected;
        return _Placeholder(
          key: const ValueKey('codeGraph.error'),
          icon: AppIcons.warning,
          text: _t.cgCannotRead(why),
          tooltip: error is SourceScanException ? error.message : '$error',
          action: TextButton.icon(
            onPressed: _retry,
            icon: const Icon(AppIcons.refresh, size: 16),
            label: Text(_t.cgRetry),
            style: TextButton.styleFrom(foregroundColor: HudTheme.accent),
          ),
        );
      }
      return _Placeholder(
        key: ValueKey('codeGraph.loading'),
        icon: AppIcons.folderOpen,
        text: _t.cgReadingFiles,
        busy: true,
      );
    }
    if (source.fileCount == 0) {
      return _Placeholder(
        key: ValueKey('codeGraph.empty'),
        icon: AppIcons.folder,
        text: _t.cgNoSources,
      );
    }
    // Niente mappa finché le impostazioni non ci sono: la si dispone una
    // volta sola, con i filtri e le forze salvati.
    if (settings == null || code == null) return const SizedBox.expand();
    // Le frecce e i versi del Vicinato hanno senso dove gli import si
    // leggono, anche se nessuno c'è.
    return _map(
      code,
      settings,
      found,
      readsImports: source.readsImports,
      step: step,
      playback: playback,
      empty: empty,
    );
  }

  /// Whether [source] has platform folders (a Flutter project's): only
  /// then «Piattaforme» is in the panel.
  static bool _hasPlatforms(SourceGraph source) {
    for (var i = 0; i < source.fileCount; i++) {
      if (source.kindOf(i) == SourceKind.platform) return true;
    }
    return false;
  }

  /// Whether [view] shows a file of code (alone or inside a folder).
  static bool _showsCode(CodeGraphView view) {
    final source = view.source;
    for (var i = 0; i < source.fileCount; i++) {
      if (view.unitOfFile(i) >= 0 && source.kindOf(i) == SourceKind.code) {
        return true;
      }
    }
    return false;
  }

  /// The map, with the settings panel floating over it when open and the
  /// selected node's info bar along its bottom, an inset of the map. A map
  /// the filters emptied says so in its place, the panel still at hand.
  Widget _map(
    CodeGraphModel code,
    GraphViewSettings settings,
    CodeSearchResult? found, {
    required bool readsImports,
    required _Step? step,
    required GraphTimelinePlayback? playback,
    required bool empty,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) => _mapIn(
        constraints.biggest,
        code,
        settings,
        found,
        readsImports: readsImports,
        step: step,
        playback: playback,
        empty: empty,
      ),
    );
  }

  /// The height the fit keeps for the map at least, above the info bar and
  /// the Vicinato strip: past it they cover the map's bottom instead of
  /// squeezing it to a dot (460×380 left it 46 px, less than the fit's
  /// padding).
  static const _minFitHeight = 2 * GraphScene.fitPadding + 40;

  /// [code] is what the canvas shows: the map, or a step of the
  /// time-lapse ([step], [playback]); [empty] says whether the map itself
  /// (not a step) has nothing to show.
  Widget _mapIn(
    Size size,
    CodeGraphModel code,
    GraphViewSettings settings,
    CodeSearchResult? found, {
    required bool readsImports,
    required _Step? step,
    required GraphTimelinePlayback? playback,
    required bool empty,
  }) {
    const margin = GraphPanelHost.margin;
    final width = size.width;
    final selected = _selectedUnit;
    final root = _localRoot;
    final local = root == null ? null : _local;
    final barHeight = selected == null ? 0.0 : GraphInfoBar.height + margin;
    final stripHeight = root == null
        ? 0.0
        : (local != null
                  ? GraphLocalStrip.heightFor(width - 2 * margin)
                  : GraphLocalHiddenStrip.heightFor(width - 2 * margin)) +
              margin;
    final timelineHeight = playback == null
        ? 0.0
        : GraphTimelineStrip.heightFor(width - 2 * margin) + margin;
    // Barra e strisce prendono tutta la larghezza: il pannello si ferma
    // sopra di loro.
    final bands = barHeight + stripHeight + timelineHeight;
    final band = bands == 0 ? 0.0 : bands + margin;
    final fitBottom = math.min(
      band,
      math.max(0.0, size.height - _minFitHeight),
    );
    final grows = playback?.mode == GraphTimelineMode.growth;
    final seed = empty ? null : _seed;
    if (!empty) _seed = null;
    final camera = empty ? null : _camera;
    if (camera != null) {
      // La camera ritrovata, dopo il primo frame della mappa (prima il
      // canvas non ha ancora una misura).
      _camera = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _view.jumpTo(scale: camera.scale, offset: camera.offset);
        }
      });
    }
    final g = _queryGraph!;
    return GraphPanelHost(
      open: settings.panelOpen,
      bottom: band,
      panel: GraphSettingsPanel(
        onClose: () => _setPanel(false),
        sections: [
          GraphPanelSection(
            title: _t.cgFiltersCaps,
            initiallyExpanded: true,
            child: GraphFiltersSection(
              filters: settings.filters,
              fields: g.fields,
              suggestions: CodeGraphQuery.suggestions,
              code: true,
              platforms: _hasPlatforms(g.source),
              onChanged: _setFilters,
            ),
          ),
          GraphPanelSection(
            title: _t.cgGroupsCaps,
            child: GraphGroupsSection(
              groups: _groupsOf(settings),
              fields: g.fields,
              presets: _presets ?? const [],
              suggestions: CodeGraphQuery.suggestions,
              onChanged: _setGroups,
            ),
          ),
          GraphPanelSection(
            title: _t.cgDisplayCaps,
            child: GraphDisplaySection(
              display: settings.display,
              onChanged: _setDisplay,
              arrowsDisabledReason: readsImports
                  ? null
                  : context.l10n.cgNoArcsShort,
              showRuns: true,
              runsDisabledReason: (_markedWith?.touchedFiles ?? 0) > 0
                  ? null
                  : context.l10n.cgNoRuns,
            ),
          ),
          GraphPanelSection(
            title: _t.cgForcesCaps,
            child: GraphForcesSection(
              forces: settings.forces,
              onChanged: _setForces,
            ),
          ),
        ],
      ),
      builder: (context, insets) {
        if (empty) {
          return Padding(
            padding: insets,
            child: activeFilterCount(settings.filters) > 0
                ? GraphNoNodesState(
                    onReset: _resetFilters,
                    // Un filtro sulle esecuzioni dove nessuna ha scritto
                    // (F4 spec §3.8): il perché, non solo il vuoto.
                    reason:
                        namesRuns(settings.filters.query) &&
                            (_markedWith?.touchedFiles ?? 0) == 0
                        ? context.l10n.cgNoRuns
                        : null,
                  )
                : _Placeholder(
                    key: const ValueKey('codeGraph.empty'),
                    icon: AppIcons.folder,
                    text: _t.cgOnlyTestsDocs,
                    action: TextButton.icon(
                      onPressed: () => _setFilters(
                        settings.filters.copyWith(tests: true, docs: true),
                      ),
                      icon: const Icon(AppIcons.fileText, size: 16),
                      label: Text(_t.cgShowTestsDocs),
                      style: TextButton.styleFrom(
                        foregroundColor: HudTheme.accent,
                      ),
                    ),
                  ),
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            KeyedGraphCanvas(
              model: code.model,
              // Nel time-lapse le unità si portano per chiave, e la crescita
              // riparte sempre tiepida (F4 spec §6.2).
              carry: playback == null ? _carry : null,
              forceWarm: grows,
              seed: seed,
              selectedKey: _selectedKey,
              hidden: step?.hidden,
              highlighted: found?.highlighted,
              onNodeTap: _select,
              nodeActions: _actions,
              controller: _view,
              // Le «Forze» dell'utente, e al livello Cartelle il richiamo
              // delle unità fuori dal gruppo principale (spec F3 §4.4).
              layoutParams: _layoutParams.withDetachedGravity(
                code.view.detachedGravity,
              ),
              viewInsets: insets.copyWith(bottom: fitBottom),
              display: settings.display,
            ),
            if (root != null)
              Positioned(
                left: margin,
                right: margin,
                bottom: margin + barHeight,
                child: local != null
                    ? GraphLocalStrip(
                        key: const ValueKey('graph.localStrip'),
                        rootLabel: root.label,
                        settings: _localSettings(settings),
                        shown: local.shown,
                        reached: local.reached,
                        onChanged: _setLocal,
                        onMore: _showMore,
                        onClose: _impact ? _exitImpact : _exitLocal,
                        purpose: _impact ? _t.cgImpactPurpose : null,
                        directionsDisabledReason: local.directed || readsImports
                            ? null
                            : context.l10n.cgNoArcsShort,
                      )
                    : GraphLocalHiddenStrip(
                        key: const ValueKey('graph.localHidden'),
                        rootLabel: root.label,
                        message: _rootGone(root)
                            ? _t.cgGone
                            : _t.cgHiddenByFilters,
                        onReset: _rootGone(root) ? null : () => _showRoot(root),
                        onClose: _forgetLocal,
                      ),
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
                child: _infoBar(code, selected),
              ),
          ],
        );
      },
    );
  }

  /// Whether none of [root]'s files and libraries is in the sources any
  /// more (otherwise the filters hide it).
  bool _rootGone(CodeLocalRoot root) {
    final g = _queryGraph;
    if (g == null) return false;
    return root.files.every((f) => g.source.indexOf(f) == null) &&
        root.libraries.every((l) => g.libraryIndexOf(l) == null);
  }

  Widget _infoBar(CodeGraphModel code, int unit) {
    final style = GraphNodeStyle.code(code.kindOf(unit));
    final view = code.view;
    final symbolsOf = _symbolFileOf(unit);
    return GraphInfoBar<int>(
      key: const ValueKey('graph.infoBar'),
      node: unit,
      icon: style.icon,
      colour: style.color,
      kind: code.kindNameOf(unit),
      title: code.titleOf(unit),
      pill: _pillOf(code, unit),
      details: [
        ...code.detailsOf(unit),
        // graphify ha letto il file prima della sua ultima modifica.
        if (symbolsOf != null && _symbolsOlderThan(symbolsOf)) _t.cgOldSymbols,
        if (view.kindOf(unit) == CodeUnitKind.file &&
            symbolsOf == null &&
            _symbols?.has(view.pathOf(unit)) == true &&
            _symbolsOlderThan(view.pathOf(unit)))
          _t.cgGraphifyOld,
      ],
      actions: _actions,
      onClose: () => setState(_deselectNow),
    );
  }

  /// The pill of [unit] (F4 spec §5.1): how the last run that wrote a file
  /// went and when («⏻ fallita · ieri»), or for a folder how many of its
  /// files runs wrote («◯ 5 file · ultima ✓ 13 h fa»); a tap lists the
  /// runs. Null when no run wrote it, and until the files are read.
  GraphInfoPill? _pillOf(CodeGraphModel code, int unit) {
    // Nel time-lapse, le esecuzioni finite fino al passo.
    final runs = _stepShown?.runs ?? _markedWith;
    if (runs == null) return null;
    final view = code.view;
    final now = _now ?? DateTime.now();
    switch (view.kindOf(unit)) {
      case CodeUnitKind.file:
        final stats = runs.ofFile(view.filesOf(unit).first);
        if (stats == null) return null;
        final style = RunToneStyle.of(stats.last.tone);
        final name = code.titleOf(unit);
        return GraphInfoPill(
          key: const ValueKey('codeGraph.runPill'),
          icon: style.icon,
          colour: style.color,
          text:
              '${stats.last.word} · '
              '${formatRunAgo(stats.lastEndedAt, now: now)}',
          tooltip: runsTooltip(
            stats.last,
            stats.lastEndedAt,
            runs: stats.runs,
            what: _t.cgThisFile,
          ),
          onTap: () => _showRuns(_t.cgRunsThatWrote(name), stats),
        );
      case CodeUnitKind.folder:
        final files = view.filesOf(unit);
        final written = files.where((f) => runs.ofFile(f) != null).length;
        if (written == 0) return null;
        final stats = runs.ofFiles(files)!;
        final style = RunToneStyle.of(stats.last.tone);
        final name = code.titleOf(unit);
        return GraphInfoPill(
          key: const ValueKey('codeGraph.runPill'),
          icon: style.icon,
          colour: style.color,
          lead: _t.cgWrittenLast(written),
          text: formatRunAgo(stats.lastEndedAt, now: now),
          tooltip: runsTooltip(
            stats.last,
            stats.lastEndedAt,
            runs: stats.runs,
            what: _t.cgFilesOf(name, written),
          ),
          onTap: () => _showRuns(_t.cgRunsThatWroteIn(name), stats),
        );
      case CodeUnitKind.library:
      case CodeUnitKind.symbol:
        return null;
    }
  }

  /// The runs of [stats], the last to end first; a run's «Grafo» comes
  /// back here ([_focusFile]).
  void _showRuns(String title, FileRunStats stats) => unawaited(
    showRunsSheet(
      context,
      title: title,
      runIds: stats.runIds,
      onFocusFile: _focusFile,
    ),
  );

  /// «Grafo» on a file a run wrote: the sheets over the map close, and a
  /// file of this project is selected and centred here, its folder opened
  /// (leaving a Vicinato that does not show it); a file of another
  /// project of the dashboard opens that project's code graph on it.
  void _focusFile(String path) {
    if (!mounted) return;
    // I fogli sopra la mappa si chiudono; si seleziona dopo che se ne sono
    // andati: finché la coprono, la semantica della mappa non si aggiorna.
    TransitionRoute<dynamic>? covering;
    Navigator.of(context).popUntil((route) {
      if (route is! PopupRoute) return true;
      covering = route;
      return false;
    });
    final gone = covering?.completed;
    if (gone == null) {
      _revealFile(path);
    } else {
      unawaited(
        gone.then((_) {
          if (mounted) _revealFile(path);
        }),
      );
    }
  }

  void _revealFile(String path) {
    final name = p.posix.basename(path);
    final relative = _relative(path);
    if (relative == null) {
      unawaited(_openElsewhere(path, name));
      return;
    }
    final code = _code;
    final state = _state;
    final masks = _masks;
    final filters = _maskedBy;
    if (code == null || state == null || masks == null || filters == null) {
      return;
    }
    final source = code.view.source;
    final file = source.indexOf(relative);
    if (file == null) {
      _say(_t.cgNotInGraph(name));
      return;
    }
    if (masks.files[file] != 0) {
      _say(_t.cgNameHidden(name));
      return;
    }
    final key = 'file:$relative';
    final shown = code.view.indexOf(key) != null;
    CodeViewFit? fit;
    if (!shown) {
      final levels = _build(source, state, masks, filters);
      fit = _revealing(levels, state, folder: levels.folderOfFile(file));
    }
    setState(() {
      if (!shown && _localRoot != null) {
        _localRoot = null;
        _localExtra = 0;
        _localDepth = null;
        _impact = false;
      }
      if (fit != null) _state = fit.state;
      _selectedKey = key;
      _selectedBySearch = false;
    });
    if (fit != null) _sayFit(fit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _view.centreOnKey(key, minScale: _view.labelFadeEnd);
    });
  }

  /// A file outside this project: the code graph of the dashboard's
  /// project that holds it, on it (once the dashboard has its projects).
  Future<void> _openElsewhere(String path, String name) async {
    try {
      await ref.read(workspaceProjectsProvider.future);
    } catch (_) {
      // Senza l'elenco dei progetti il file resta «fuori»: lo si dice.
    }
    if (!mounted) return;
    final located = ref.read(projectLocatorProvider).locate(path);
    if (located == null) {
      _say(_t.cgOutsideProjects(name));
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<String>(
          builder: (_) => CodeGraphScreen(
            projectPath: located.root,
            projectName: p.posix.basename(located.root),
            focusPath: path,
          ),
        ),
      ),
    );
  }

  /// Below this width the header leads with the project's name, drops the
  /// counts and the symbols' badge and shortens the chip, so the name
  /// reads whole.
  static const _compactHeader = 700.0;

  Widget _header(
    CodeGraphModel? code,
    GraphViewSettings? settings, {
    required bool refreshing,
    required GraphTimeline? timeline,
    required bool playing,
  }) {
    final open = settings?.panelOpen ?? false;
    final active = settings == null ? 0 : activeFilterCount(settings.filters);
    final folders = code?.view.folderSizes.length ?? 0;
    final files = code?.view.visibleFileCount ?? 0;
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < _compactHeader;
            final growth = _growthButton(
              code,
              timeline,
              playing: playing,
              compact: compact,
            );
            // Il badge dei simboli sta con il titolo e cede il posto prima di
            // lui (i conteggi prima ancora): serve sapere quanto è largo.
            final badge = code == null || compact
                ? null
                : ref
                      .watch(codeGraphFreshnessProvider(widget.projectPath))
                      .valueOrNull
                      ?.label;
            return Row(
              children: [
                const PageNavCluster(),
                const SizedBox(width: 4),
                Expanded(
                  child: compact
                      ? _compactTitle(growth)
                      : _titleAndRuns(
                          code,
                          badge: badge,
                          counts: code == null
                              ? null
                              : '$folders ${folders == 1 ? 'CARTELLA' : context.l10n.cgFoldersCaps} · '
                                    '$files FILE',
                        ),
                ),
                if (refreshing) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _t.cgRefreshing,
                      key: const ValueKey('codeGraph.refreshing'),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
                if (active > 0) ...[
                  const SizedBox(width: 8),
                  GraphFiltersChip(
                    count: active,
                    onReset: _resetFilters,
                    compact: compact,
                  ),
                ],
                if (!compact) ...[const SizedBox(width: 4), growth],
                IconButton(
                  tooltip: _t.cgGraphSettings,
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
              ],
            );
          },
        ),
      ),
    );
  }

  /// 🌱 «Crescita» (F4 spec §6.3): the glyph and its name, never ▶; only
  /// the glyph in a [compact] header, the name kept for tooltips and
  /// screen readers. On until git has answered once, since only git says
  /// whether there is a history ([timeline] is null until then); after,
  /// off with what D10 asks and what there is while the project has too
  /// few moments. Selected while the time-lapse is open or git is being
  /// read, when a tap closes it.
  Widget _growthButton(
    CodeGraphModel? code,
    GraphTimeline? timeline, {
    required bool playing,
    required bool compact,
  }) {
    final busy = playing || _growthPending;
    final playable = timeline == null || _playable != false;
    final String tooltip;
    if (busy) {
      tooltip = _t.cgCloseGrowth;
    } else if (playable) {
      tooltip = _t.cgPlayGrowth;
    } else {
      tooltip = _notPlayable(_timelineWhole!);
    }
    final onPressed = code != null && (busy || playable)
        ? _toggleTimeline
        : null;
    final background = busy
        ? HudTheme.accent.withValues(alpha: 0.18)
        : Colors.transparent;
    const key = ValueKey('timeline.open');
    final Widget button = compact
        ? IconButton(
            key: key,
            onPressed: onPressed,
            isSelected: busy,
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
        selected: busy,
        label: context.l10n.cgGrowth,
        excludeSemantics: true,
        onTap: onPressed,
        child: button,
      ),
    );
  }

  /// The kinds on the map with their counts («CARTELLA 88»), then the
  /// groups that can paint; a tap on a group turns it off and on.
  Widget _legend(CodeGraphModel code, GraphViewSettings settings) {
    final counts = <CodeNodeKind, int>{};
    for (var u = 0; u < code.view.unitCount; u++) {
      final kind = code.kindOf(u);
      counts[kind] = (counts[kind] ?? 0) + 1;
    }
    return GraphLegend(
      types: [
        for (final kind in CodeNodeKind.values)
          GraphLegendType(
            style: GraphNodeStyle.code(kind),
            name: CodeGraphModel.kindNames[kind]!,
            count: counts[kind] ?? 0,
          ),
      ],
      groups: _groupsOf(settings),
      fields: QueryFields.code,
      onToggle: _toggleGroup,
      marks: settings.display.runs ? _legendMarks(code) : const [],
    );
  }

  /// The legend's row for the runs (F4 spec §5.1): the ring with the
  /// written files the map shows, then each tone whose badge is there; a
  /// tap highlights them.
  List<GraphLegendMark> _legendMarks(CodeGraphModel code) {
    if (code.runFiles == 0) return const [];
    final tones = code.runTones;
    int count(RunTone t) => tones[t] ?? 0;
    final failed = count(RunTone.failed);
    final external = count(RunTone.external);
    (IconData, Color) glyph(RunTone t) {
      final style = RunToneStyle.of(t);
      return (style.icon, style.color);
    }

    GraphLegendMark tone(
      RunTone t,
      String label,
      int n,
      String tooltip, {
      List<(IconData, Color)>? glyphs,
    }) {
      return GraphLegendMark(
        key: ValueKey('codeGraph.legend.${t.name}'),
        glyphs: glyphs ?? [glyph(t)],
        label: label,
        count: n,
        tooltip: '$tooltip\n${_t.cgTapToHighlight}',
        onTap: () => _highlight(CodeGraphModel.runQueryOf(t)),
      );
    }

    return [
      GraphLegendMark(
        key: const ValueKey('codeGraph.legend.runs'),
        glyphs: const [(AppIcons.runPresence, GraphNodeStyle.runRing)],
        label: _t.cgWrittenByAgent,
        count: code.runFiles,
        tooltip: '${_t.cgRingTip}\n${_t.cgTapToHighlight}',
        onTap: () => _highlight(CodeGraphModel.runQueryOf(null)),
      ),
      tone(RunTone.passed, _t.cgPassed, count(RunTone.passed), _t.cgPassedTip),
      tone(
        RunTone.attention,
        _t.cgAttention,
        count(RunTone.attention),
        _t.cgAttentionTip,
      ),
      tone(
        RunTone.failed,
        _t.cgFailed,
        failed + external,
        [
          if (failed > 0) _t.cgFailedTip,
          if (external > 0) _t.cgExternalTip,
        ].join('\n'),
        // ⏻ nel suo grigio: una causa esterna non è mai rossa.
        glyphs: [
          if (failed > 0) glyph(RunTone.failed),
          if (external > 0) glyph(RunTone.external),
        ],
      ),
      tone(
        RunTone.unknown,
        _t.cgNoVerdict,
        count(RunTone.unknown),
        _t.cgNoVerdictTip,
      ),
    ];
  }

  static const _titleStyle = TextStyle(
    color: Colors.white,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    letterSpacing: 3,
  );

  /// The symbols' badge is never wider than this.
  static const _badgeMaxWidth = 220.0;

  static const _countsStyle = TextStyle(
    color: HudTheme.accent,
    fontFamily: 'monospace',
    fontSize: 11,
    letterSpacing: 1,
  );

  static const _compactKindStyle = TextStyle(
    color: HudTheme.accent,
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.5,
  );

  static const _compactNameStyle = TextStyle(
    color: Colors.white,
    fontSize: 17,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.5,
  );

  /// How wide [span] is on one line, in this [context]'s text style and
  /// scale.
  static double _widthOf(BuildContext context, InlineSpan span) {
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: [span],
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// A narrow header: «CODICE  rete7», whole before anything else, then
  /// 🌱 ([growth]) when it fits beside it.
  Widget _compactTitle(Widget growth) {
    final span = TextSpan(
      children: [
        TextSpan(text: '${_t.cgCodeCaps}  ', style: _compactKindStyle),
        TextSpan(text: widget.projectName),
      ],
      style: _compactNameStyle,
    );
    final title = PageTitle(
      child: Text.rich(span, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Il glifo compatto di 🌱 e il suo spazio.
        const room = 4.0 + 48;
        if (_widthOf(context, span) + room > constraints.maxWidth) {
          return title;
        }
        return Row(
          children: [
            Flexible(child: title),
            const SizedBox(width: 4),
            growth,
          ],
        );
      },
    );
  }

  static const _runsHeaderStyle = TextStyle(
    color: Colors.white,
    fontFamily: 'monospace',
    fontSize: 11,
    letterSpacing: 1,
  );

  /// The title, whole, then «◯ 6 FILE SCRITTI DA AGENTI» in what is left:
  /// «◯ 6 DA AGENTI» or «◯ 6» when that is all that fits (the tooltip and
  /// the screen reader say it whole), nothing when not even that does: the
  /// title never gives way to it. Then, at the end of the room and when
  /// they still fit, graphify's [badge] (its label: [CodeGraphBadge]) and
  /// [counts] («2 CARTELLE · 6 FILE»), which give way first (the legend
  /// says them again). Below 700 px none of them shows.
  Widget _titleAndRuns(CodeGraphModel? code, {String? badge, String? counts}) {
    final title = _t.cgTitle(widget.projectName);
    final runs = code == null ? null : _markedWith;
    final n = runs?.touchedFiles ?? 0;
    if (n == 0 && counts == null && badge == null) {
      return PageTitle(
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _titleStyle,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        // Lo stile che il Text userà davvero: con quello del tema sotto.
        final base = DefaultTextStyle.of(context).style;
        double width(String text, TextStyle style) {
          final tp = TextPainter(
            text: TextSpan(text: text, style: base.merge(style)),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final w = tp.width;
          tp.dispose();
          return w;
        }

        const gap = 14.0;
        // Il glifo dell'anello e il suo spazio.
        const glyph = 12.0 + 5;
        final titleWidth = width(title, _titleStyle);
        var free = constraints.maxWidth - titleWidth;
        final label = n == 0
            ? null
            : ['$n FILE SCRITTI DA AGENTI', '$n DA AGENTI', '$n'].where((l) {
                return width(l, _runsHeaderStyle) <= free - gap - glyph - 2;
              }).firstOrNull;
        if (label != null) {
          free -= gap + glyph + width(label, _runsHeaderStyle) + 2;
        }
        // Il badge, poi i conteggi, che cedono per primi: la legenda li
        // ripete.
        const badgeGap = 8.0;
        final badgeWidth = badge == null
            ? 0.0
            : math.min(
                _badgeMaxWidth,
                width(badge, CodeGraphBadge.labelStyle) + CodeGraphBadge.chrome,
              );
        final showBadge = badge != null && badgeWidth + badgeGap + 2 <= free;
        if (showBadge) free -= badgeWidth + badgeGap;
        const countsGap = 10.0;
        final showCounts =
            counts != null &&
            width(counts, _countsStyle) + countsGap + 2 <= free;
        final name = PageTitle(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _titleStyle,
          ),
        );
        if (label == null && !showCounts && !showBadge) return name;
        final lead = label == null
            ? name
            : Row(
                children: [
                  Flexible(child: name),
                  const SizedBox(width: gap),
                  _runsHeader(runs!, label),
                ],
              );
        return Row(
          children: [
            Expanded(child: lead),
            if (showBadge) ...[
              const SizedBox(width: badgeGap),
              CodeGraphBadge(
                projectPath: widget.projectPath,
                maxWidth: _badgeMaxWidth,
              ),
            ],
            if (showCounts) ...[
              const SizedBox(width: countsGap),
              Text(counts, maxLines: 1, softWrap: false, style: _countsStyle),
            ],
          ],
        );
      },
    );
  }

  /// «◯ 6 FILE SCRITTI DA AGENTI» (F4 spec §5.1), when a run wrote a file
  /// of the project ([label]: that, or shorter); its tooltip says what the
  /// map does not show (tests the filters hide, writes made by commands,
  /// files no longer there), the energy of the writers' windows, as an
  /// upper bound, and which memory file the runs come from. A tap
  /// highlights them all.
  Widget _runsHeader(ProjectRunOverlay runs, String label) {
    final n = runs.touchedFiles;
    // Il suo Consumer: lo storico si legge solo finché l'intestazione c'è.
    return Consumer(
      builder: (context, ref, child) => Tooltip(
        message: _runsTooltip(runs, history: _projectHistory(ref)),
        child: child,
      ),
      // Un pulsante che agisce: prima Orca lo annunciava senza poterlo
      // attivare, e Tab non ci arrivava (F4-ADV-UXP-02).
      child: HudTapTarget(
        key: const ValueKey('codeGraph.runs'),
        label: _t.cgAgentFiles(n),
        hint: _t.cgHighlight,
        onTap: _highlightRuns,
        radius: 4,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              AppIcons.runPresence,
              size: 12,
              color: GraphNodeStyle.runRing,
            ),
            const SizedBox(width: 5),
            Text(label, maxLines: 1, softWrap: false, style: _runsHeaderStyle),
          ],
        ),
      ),
    );
  }

  /// What Prometheus counted on the project in 15 days (F4 spec §7.4),
  /// with the project labels on and the memory at its cap; null otherwise,
  /// and then nothing is asked ([projectHistoryLabelProvider]).
  String? _projectHistory(WidgetRef ref) {
    final label = ref.watch(projectHistoryLabelProvider(widget.projectPath));
    if (label == null) return null;
    return promProjectHistoryText(
      ref.watch(promHistoryFamily(label)),
      project: widget.projectName,
    );
  }

  // Il testo del tooltip di «◯ N FILE SCRITTI DA AGENTI»: costruito a
  // ogni build (ogni passo del time-lapse, ogni selezione) sommava tutte
  // le scritture del progetto e passava ogni file, per un tooltip che
  // nessuno guardava. Ora si rifà solo quando cambia ciò che dice
  // (F4-PERF-4).
  String? _runsTip;
  (ProjectRunOverlay, CodeFilterMasks?, SourceGraph?, String?, DateTime?)?
  _runsTipFor;

  String _runsTooltip(ProjectRunOverlay runs, {String? history}) {
    final source = _queryGraph?.source;
    final masks = _masks;
    final known = _runsTipFor;
    if (known != null &&
        identical(known.$1, runs) &&
        identical(known.$2, masks) &&
        identical(known.$3, source) &&
        known.$4 == history &&
        known.$5 == _now) {
      return _runsTip!;
    }
    _runsTipFor = (runs, masks, source, history, _now);
    return _runsTip = _runsTooltipText(
      runs,
      source: source,
      masks: masks,
      history: history,
    );
  }

  String _runsTooltipText(
    ProjectRunOverlay runs, {
    required SourceGraph? source,
    required CodeFilterMasks? masks,
    required String? history,
  }) {
    final n = runs.touchedFiles;
    final writers = runs.writingRuns;
    final all = runs.runsInProject;
    final name = widget.projectName;
    final who = all <= writers
        ? _t.cgRunsWroteAll(name, writers, n)
        : _t.cgRunsWroteSome(name, writers, all, n);
    final last = source == null
        ? null
        : runs.ofFiles([for (var f = 0; f < source.fileCount; f++) f]);
    final ago = last?.lastEndedAt == null
        ? ''
        : '; ${_t.cgLastAgo(formatRunAgo(last!.lastEndedAt, now: _now ?? DateTime.now()))}';
    var hiddenTests = 0;
    var hiddenOthers = 0;
    if (source != null && masks != null) {
      for (var f = 0; f < source.fileCount; f++) {
        if (masks.files[f] == 0 || runs.ofFile(f) == null) continue;
        if (source.kindOf(f) == SourceKind.test) {
          hiddenTests++;
        } else {
          hiddenOthers++;
        }
      }
    }
    final gone = runs.goneFiles;
    final energy = runs.energyWhAtMost;
    final memory = ref.read(knowledgeGraphProvider.notifier).persistPath;
    return [
      '$who$ago',
      if (hiddenTests > 0) _t.cgHiddenTests(hiddenTests),
      if (hiddenOthers > 0) _t.cgHiddenOthers(hiddenOthers),
      if (gone.isNotEmpty)
        _t.cgGoneWrites(
          '${gone.take(5).map(p.posix.basename).join(', ')}'
          '${gone.length > 5 ? '…' : ''}',
          gone.length,
        ),
      _t.cgCommandWrites,
      if (energy != null) _t.cgGpuEnergy(formatSetting(energy, decimals: 1)),
      if (memory != null)
        _t.cgMemory(memoryFileLabel(memory, home: userHomeDir())),
      ?history,
      _t.cgTapToHighlight,
    ].join('\n');
  }

  /// The search ([GraphSearchRow]) with «· K in cartelle chiuse», then
  /// «Cartelle | File». «File» is off for a project of more than
  /// [CodeGraphView.maxUnits] files.
  Widget _searchRow(CodeGraphModel code, CodeSearchResult? found) {
    final level = _state?.level ?? CodeLevel.folders;
    // I file che i filtri tengono, non quelli del Vicinato.
    final tooMany =
        (_masks?.files.where((out) => out == 0).length ?? 0) >
        CodeGraphView.maxUnits;
    return GraphSearchRow(
      controller: _search,
      fields: QueryFields.code,
      suggestions: CodeGraphQuery.suggestions,
      searching: _query.isNotEmpty,
      error: _searchError,
      count: found?.count ?? 0,
      closedCount: found?.inClosedFolders ?? 0,
      onChanged: _onQueryChanged,
      onWalk: _walk,
      onUseAsFilter: _useSearchAsFilter,
      mode: ({required compact}) => _LevelSelector(
        level: level,
        local: _localRoot != null,
        compact: compact,
        onFolders: () => _setLevel(CodeLevel.folders),
        onFiles: tooMany ? null : () => _setLevel(CodeLevel.files),
        filesTooltip: tooMany ? _t.cgTooManyFiles : _t.cgNodePerFile,
        // Il Vicinato parte dal nodo selezionato: senza, non c'è da dove.
        onLocal: _localRoot == null && _selectedUnit != null
            ? () => _enterLocal(_selectedUnit!)
            : null,
      ),
    );
  }

  /// «Aperte: …» at the Folders level, «Chiuse: …» at the Files level, then
  /// the files showing their symbols, each with ✕, and «Azzera»; nothing
  /// when there is nothing to list. In the Vicinato the levels are not on
  /// show: only the symbols are listed.
  Widget _openingsStrip(CodeGraphModel code) {
    final state = _state;
    if (state == null) return const SizedBox.shrink();
    final folders = state.level == CodeLevel.folders;
    // Le cartelle che la mappa mostra: un'apertura che i filtri nascondono
    // resta ricordata, ma non si elenca.
    final shown = code.view.folderSizes;
    final listed = _localRoot != null
        ? const <String>[]
        : [
            for (final f
                in folders
                    ? state.openFolders
                    : (state.closedFolders.toList()..sort()))
              if (shown.containsKey(f)) f,
          ];
    // I file che mostrano davvero i simboli (non quelli in una cartella
    // chiusa, che li mostreranno quando si apre).
    final symbols = [
      for (final f in state.symbolFiles)
        if (code.view.showsSymbolsOf(f)) f,
    ];
    if (listed.isEmpty && symbols.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('codeGraph.openings'),
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(
        children: [
          Text(
            listed.isEmpty
                ? _t.cgSymbolsCaps
                : folders
                ? _t.cgOpenCaps
                : _t.cgClosedCaps,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in listed)
                    _OpeningChip(
                      path: f,
                      tooltip: folders ? _t.cgReclose(f) : _t.cgReopen(f),
                      onRemove: () => _undoOpening(f),
                    ),
                  for (final f in symbols)
                    _OpeningChip(
                      path: p.posix.basename(f),
                      icon: AppIcons.braces,
                      colour: HudTheme.indigo,
                      tooltip: _t.cgHideSymbolsOf(f),
                      onRemove: () => _hideSymbolsOf(f),
                    ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: _resetOpenings,
            style: TextButton.styleFrom(
              foregroundColor: HudTheme.accent,
              visualDensity: VisualDensity.compact,
            ),
            child: Text(_t.cgReset, style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

/// A folder (or a file showing its symbols) in the openings strip, with ✕.
class _OpeningChip extends StatelessWidget {
  const _OpeningChip({
    required this.path,
    required this.tooltip,
    required this.onRemove,
    this.icon = AppIcons.folderOpen,
    this.colour = HudTheme.accentGlow,
  });

  final String path;
  final String tooltip;
  final VoidCallback onRemove;
  final IconData icon;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Container(
        height: 28,
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colour.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: colour),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontFamily: 'monospace',
                  fontSize: 11,
                ),
              ),
            ),
            IconButton(
              tooltip: tooltip,
              onPressed: onRemove,
              icon: const Icon(AppIcons.close, size: 13),
              color: Colors.white.withValues(alpha: 0.8),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            ),
          ],
        ),
      ),
    );
  }
}

/// A strip that says something about the whole map (truncated, no
/// imports), under the levels.
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: HudTheme.amber.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HudTheme.amber.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the map would be: reading, failed, nothing to show.
class _Placeholder extends StatelessWidget {
  const _Placeholder({
    super.key,
    required this.icon,
    required this.text,
    this.action,
    this.busy = false,
    this.tooltip,
  });

  final IconData icon;
  final String text;
  final Widget? action;
  final bool busy;

  /// More about [text], on hover (the system's own words for an error).
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.85),
        fontSize: 13,
        height: 1.4,
      ),
    );
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: HudTheme.accent,
                ),
              )
            else
              Icon(
                icon,
                size: 40,
                color: HudTheme.accent.withValues(alpha: 0.5),
              ),
            const SizedBox(height: 14),
            if (tooltip case final more?)
              Tooltip(message: more, child: label)
            else
              label,
            if (action != null) ...[const SizedBox(height: 10), action!],
          ],
        ),
      ),
    );
  }
}

/// «Cartelle | File | Vicinato»: the level of detail, or the nodes around
/// the selected one. «Vicinato» needs a selection: without one it is off,
/// and its tooltip says what to do. [compact] (a narrow search row) shows
/// the icons only; tooltips and screen readers keep the names.
class _LevelSelector extends StatelessWidget {
  const _LevelSelector({
    required this.level,
    required this.local,
    required this.onFolders,
    required this.onFiles,
    required this.onLocal,
    required this.filesTooltip,
    this.compact = false,
  });

  final CodeLevel level;

  /// Whether the map shows the Vicinato (then no level is chosen).
  final bool local;
  final VoidCallback onFolders;
  final VoidCallback? onFiles;
  final VoidCallback? onLocal;
  final String filesTooltip;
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
            key: const ValueKey('codeGraph.level.folders'),
            label: context.l10n.cgFolders,
            icon: AppIcons.folder,
            selected: !local && level == CodeLevel.folders,
            onTap: onFolders,
            tooltip: context.l10n.cgBubblePerFolder,
          ),
          _segment(
            key: const ValueKey('codeGraph.level.files'),
            label: context.l10n.cgFiles,
            icon: AppIcons.fileCode,
            selected: !local && level == CodeLevel.files,
            onTap: onFiles,
            tooltip: filesTooltip,
          ),
          _segment(
            key: const ValueKey('codeGraph.level.local'),
            label: context.l10n.cgLocal,
            icon: AppIcons.neighbourhood,
            selected: local,
            onTap: onLocal,
            tooltip: local || onLocal != null
                ? context.l10n.cgLocalHint
                : context.l10n.cgLocalPick,
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required Key key,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback? onTap,
    required String tooltip,
  }) {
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
                ? Icon(icon, size: 16, color: colour)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: colour),
                      const SizedBox(width: 5),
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

/// A step of the time-lapse as the map shows it: the model, the units a
/// reveal hides, and the runs that had ended by then.
class _Step {
  const _Step(this.code, this.hidden, this.runs);

  final CodeGraphModel code;
  final Uint8List? hidden;
  final ProjectRunOverlay? runs;
}
