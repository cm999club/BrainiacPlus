import 'dart:async';
import 'dart:math' as math;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/services/service_logo.dart';
import '../../../core/widgets/service_mark.dart';
import '../../connections/git_github_info.dart';
import '../../craft_apps/craft_suite_provider.dart';
import '../../craft_apps/craft_voice_commands.dart';
import '../../voice/voice_action_sets.dart';
import '../../voice/voice_actions.dart';
import '../../craft_apps/providers/project_craft_provider.dart';
import '../../craft_apps/widgets/project_craft_card.dart';
import '../../craft_apps/widgets/project_craft_panel.dart';
import '../../craft_apps/widgets/craft_file_tile.dart' show CraftSelectionBar;
import '../../../core/model_params/model_profile.dart' show ModelProfileId;
import '../../../core/emulator/emulator_controller.dart';
import '../../../core/emulator/emulator_widgets.dart';
import '../../../core/emulator/emulator_screen.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart'
    show backgroundAgentQueueProvider;
import '../../ai_assistant/research/proposal_reload_token.dart';
import '../../ai_assistant/services/memory_tidy.dart';
import '../../ai_assistant/services/project_plan_service.dart';
import '../../ai_assistant/widgets/project_plan_panel.dart';
import '../board/tile_registry.dart';
import '../custom_panels/create_panel_dialog.dart';
import '../custom_panels/panel_gallery.dart';
import '../custom_panels/custom_panel_view.dart';
import '../layout/custom_panels.dart';
import '../layout/tiled_layout.dart';
import '../layout/tiled_panel_area.dart';
import '../models/workspace_layout.dart';
import '../widgets/brand/project_brand_panel.dart';
import '../../ai_assistant/controllers/chat_scope.dart';

import 'package:material_ui/material_ui.dart';

import '../../../core/navigation/leave_guards.dart';
import '../../../core/platform/panel_windows.dart';
import '../../../core/widgets/code_editor/code_editor.dart';
import '../../ai_assistant/artifacts/chat_file_row.dart' show ChatFileOpener;
import '../../ai_assistant/artifacts/chat_file_io.dart'
    show ChatFileText, loadChatFile, languageOfPath;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/graph_view_settings.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/platform/system_open.dart';
import '../../../core/widgets/graph/graph_view_settings_provider.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../ai_assistant/controllers/code_map_providers.dart'
    show codeGraphAccessProvider, codeMapFeaturesProvider;
import '../../ai_assistant/models/agent_mode.dart';
import '../../ai_assistant/services/type_api_notes.dart' show typeApiNotes;
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../../ai_assistant/knowledge/knowledge_graph_view.dart';
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart';
import '../../ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import '../../ai_assistant/widgets/chat/chat_sessions_rail.dart';
import '../../ai_assistant/widgets/agents/background_agents_panel.dart';
import '../../ai_assistant/widgets/agents/project_agent_run_panel.dart';
import '../../ai_assistant/widgets/agents/project_agents_section.dart';
import '../../ai_assistant/services/project_description_service.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../ai_assistant/widgets/project/project_engine_panel.dart';
import '../../ai_assistant/widgets/project/project_sandbox_panel.dart';
import '../database/project_database_panel.dart';
import '../database/project_database_screen.dart';
import '../../ai_assistant/widgets/project/project_env_panel.dart';
import '../../ai_assistant/widgets/project/project_description_panel.dart';
import '../../ai_assistant/widgets/project/kit_apply_flow.dart';
import '../../ai_assistant/widgets/project/project_memory_panel.dart';
import '../../ai_assistant/widgets/project/project_rules_panel.dart';
import '../../ai_assistant/widgets/project/project_settings_panel.dart';
import '../../ai_assistant/widgets/project/project_skills_panel.dart';
import '../../ai_assistant/widgets/project/project_agents_panel.dart';
import '../../ai_assistant/widgets/project/project_threads_panel.dart';
import '../../ai_assistant/widgets/project/project_sources_panel.dart';
import '../../ai_assistant/widgets/project/unsaved_edits.dart';
import '../controllers/project_detail_provider.dart';
import '../controllers/window_bus_provider.dart'
    show documentDockRequestProvider;
import '../controllers/project_run_controller.dart';
import '../widgets/project_brainiac.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/run_overlay_providers.dart';
import '../../../core/services/port_allocator.dart';
import '../controllers/projects_provider.dart';
import '../providers/project_identity_provider.dart';
import '../providers/project_kit_provider.dart';
import '../providers/recent_projects.dart';
import '../services/code_map_builder.dart';
import '../services/project_run_overlay.dart';
import '../../../core/project_recipes/app_type.dart';
import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../../../core/widgets/project_logo.dart';
import '../widgets/code_map_overlay.dart';
import '../widgets/impact_chip.dart';
import '../widgets/run_history_chip.dart';
import '../widgets/runs_sheet.dart';
import 'code_graph_screen.dart';
import '../widgets/first_steps_card.dart';
import '../widgets/project_files_panel.dart';
import '../widgets/rename_project_dialog.dart';
import '../widgets/project_kit_card.dart';
import '../widgets/adopt_stack_card.dart';
import '../services/project_runner.dart';
import '../services/workspace_scanner.dart';
import '../widgets/hud/hud_background.dart';
import '../widgets/hud/hud_panel.dart';
import '../history/history_providers.dart';
import '../history/widgets/compact_git_card.dart';
import '../widgets/hud/hud_theme.dart';
import '../widgets/panels/floating_panel.dart';
import '../widgets/panels/resizable_split.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import '../../../core/window/title_with_actions.dart';
import '../../../core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// One-page project workspace: the source-map constellation and git history
/// on top, with a collapsible run console docked at the bottom. A target
/// selector chooses whether to run on Linux, Web or Android.
class ProjectDetailScreen extends ConsumerStatefulWidget {
  final WorkspaceProject project;

  /// Called when the user chooses to work on this project in the assistant.
  final void Function(WorkspaceProject project)? onWorkInChat;

  /// When set, the project is launched on this target as soon as the screen
  /// opens (used by the dashboard's quick-run button).
  final RunTarget? autoRunTarget;

  /// When set, the page opens with this file in the code panel (the file
  /// «Grafo» came back with on the dashboard).
  final String? initialFilePath;

  const ProjectDetailScreen({
    super.key,
    required this.project,
    this.onWorkInChat,
    this.autoRunTarget,
    this.initialFilePath,
  });

  @override
  ConsumerState<ProjectDetailScreen> createState() =>
      _ProjectDetailScreenState();
}

class _ProjectDetailScreenState extends ConsumerState<ProjectDetailScreen> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  /// What the user picked (or the default, linux). The target in force is
  /// [_target]: this one, unless the manifest no longer offers it.
  RunTarget _wantedTarget = RunTarget.linux;

  /// The targets the manifest names, read once (the bar rebuilds per chunk
  /// of console output); dropped when the manifest may have changed.
  List<RunTarget>? _offeredCache;

  /// The run targets the bar offers: the manifest's `targets` for a Flutter
  /// project, else all three.
  List<RunTarget> get _offeredTargets =>
      _offeredCache ??= _kind == ProjectKind.flutter
      ? offeredRunTargets(
          ProjectManifest.load(project.path)?.targets ?? const [],
        )
      : RunTarget.values;

  RunTarget get _target => pickRunTarget(_wantedTarget, _offeredTargets);
  set _target(RunTarget t) => _wantedTarget = t;

  bool _consoleOpen = false;

  /// How the user left this project's page last time — split positions,
  /// console height, rail, floating panels — and where it is saved.
  late final WorkspaceLayoutStore _layoutStore = WorkspaceLayoutStore(
    widget.project.path,
  );
  late WorkspaceLayout _layout = _layoutStore.load();

  void _remember(WorkspaceLayout next) {
    _layout = next;
    _layoutStore.save(next);
  }

  late double _consoleHeight = _layout.consoleHeight ?? 300;

  /// Desktop: whether the context rail (source map + git) is shown inline.
  late bool _railOpen = _layout.railOpen ?? true;

  /// Narrow screens: whether the context overlay drawer is open.
  bool _drawerOpen = false;

  /// The file node currently open in the code panel, if any.
  GraphNode? _selectedFile;

  /// Ids of panels the user has popped out into floating windows, restored
  /// from the saved layout.
  late final Set<String> _floating = {..._layout.floating.keys};

  /// The conversations beside the project's chat: shown (true), hidden
  /// (false), or as the room decides (null, until the person chooses).
  /// Remembered in the page's layout.
  /// Saved as a fraction (the layout keeps only values between 0 and 1):
  /// above a half shown, below hidden.
  late bool? _chatsOpen = switch (_layout.fraction(_kChatsOpen, -1)) {
    < 0 => null,
    final v => v > 0.5,
  };
  static const _kChatsOpen = 'chats-sidebar-open';

  void _setChatsOpen(bool open) => setState(() {
    _chatsOpen = open;
    _remember(_layout.withFraction(_kChatsOpen, open ? 0.75 : 0.25));
  });

  /// Ids of panels the user closed: off the page and off the rail until the
  /// menu reopens them (see [WorkspaceLayout.closed]).
  late final Set<String> _closed = {..._layout.closed};

  /// Titles the menu uses to reopen a closed panel, as its window shows them.
  static const _panelTitles = {
    _pFiles: 'I TUOI FILE',
    _pSourceMap: 'MAPPA DEL CODICE',
    _pGit: 'GIT',
    _pAgents: 'AGENTI',
    _pAgentRun: 'AGENTE AL LAVORO',
    _pCraft: 'APP CREATIVE',
    _pKit: 'KIT',
    _pDescription: 'DESCRIZIONE',
    _pIdentity: 'BRAND',
    _pSettings: 'IMPOSTAZIONI',
    _pRules: 'REGOLE',
    _pMemory: 'MEMORIA',
    _pSkills: 'SKILL',
    _pSubagents: 'SOTTOAGENTI',
    _pThreads: 'THREAD',
    _pSources: 'FONTI',
    _pEmulator: 'EMULATORE',
    _pPlan: 'PIANO',
    _pDatabase: 'DATABASE',
    _pEnv: 'VARIABILI D\'AMBIENTE',
    _pEngine: 'MOTORE AI',
    _pSandbox: 'SANDBOX DEI COMANDI',
    _pChats: 'CONVERSAZIONI',
  };

  /// What panel [id] is called in its window and in the menu.
  String _title(String id) => _t.pdPanel(id);

  /// True when panel [id] is off the rail: floating, or closed.
  bool _away(String id) => _floating.contains(id) || _closed.contains(id);

  /// What is finished, what is being worked on, what the person brought.
  static const _pFiles = 'files';
  static const _pSourceMap = 'sourcemap';
  static const _pGit = 'git';
  static const _pAgents = 'agents';

  /// One of those runs, seen from inside: what that agent is doing.
  static const _pAgentRun = 'agentrun';
  static const _pDescription = 'description';
  static const _pRules = 'rules';
  static const _pMemory = 'memory';
  static const _pSkills = 'skills';

  /// The project's own subagents (`.brainiac/agents/`). Not [_pAgents],
  /// which is the background runs of the app's queue.
  static const _pSubagents = 'subagents';

  /// The threads the project's coordinator opened (spec 2026-12-02).
  static const _pThreads = 'threads';
  static const _pPlan = 'plan';
  static const _pSources = 'sources';
  static const _pEmulator = 'emulator';
  static const _pIdentity = 'identity';
  static const _pSettings = 'settings';
  static const _pKit = 'kit';
  static const _pCraft = 'craft';

  /// The old «Hub del brand»: now the «File» tab of [_pIdentity] (Brand),
  /// kept as a name the menu and old layouts may still use.
  static const _pBrand = 'brand';

  /// The project's own Supabase (spec 2026-12-26-project-database-design).
  static const _pDatabase = 'database';

  /// The project's `.env` (spec 2026-11-20-cloud-engine-keys, §6.3).
  static const _pEnv = 'env';

  /// The project's AI engine: the app's, or a cloud one (spec
  /// 2026-11-20-cloud-engine-keys, §6.10).
  static const _pEngine = 'engine';

  /// The sandbox of the agent's `run` commands: Docker per project.
  static const _pSandbox = 'sandbox';

  /// The project's conversations, a tile of their own on the wide page.
  static const _pChats = 'chats';

  /// Panels with a place in the rail: «Riaggancia» puts them back there.
  /// Every other panel's floating window has a pin that, on a wide page,
  /// makes it a tile of its own (spec 2026-12-16-project-layout-custom-panels,
  /// §1).
  Set<String> get _railPanels => {
    if (_madeOfFiles) _pFiles else ...[_pSourceMap, _pGit],
    _pKit,
    _pCraft,
    _pEngine,
  };

  /// The tile that is always on the wide page, and the code column.
  static const _tChat = 'chat', _tCode = 'code';

  /// The old context column (spec 2026-12-16, until PR 96): a saved layout
  /// that still has it gets its panels as tiles of their own instead.
  static const _tOldContext = 'context';

  /// What stands beside the assistant on a page nobody has arranged yet,
  /// top to bottom: a project made of files opens on those files, one made
  /// of code on its map.
  List<String> get _contextTiles =>
      _madeOfFiles ? const [_pFiles, _pKit] : const [_pKit, _pSourceMap, _pGit];

  /// What the project is, from its manifest: the thing the person chose to
  /// make, or the only one its recipe makes. Read again when the manifest is
  /// written ([_manifestEpoch]).
  ProjectOutcome? get _outcome {
    if (_outcomeEpoch != _manifestEpoch) {
      _outcomeEpoch = _manifestEpoch;
      final m = ProjectManifest.load(project.path);
      _madeOfFilesCache = m?.type == AppType.creative.name;
      _titleCache = m?.title;
      _outcomeCache = m == null
          ? null
          : outcomeOfProject(outcome: m.outcome, recipe: m.recipe);
    }
    return _outcomeCache;
  }

  int? _outcomeEpoch;
  ProjectOutcome? _outcomeCache;
  bool _madeOfFilesCache = false;
  String? _titleCache;

  /// The name the page shows: the person's own, else the folder's.
  String get _projectTitle {
    _outcome;
    return _titleCache ?? project.name;
  }

  /// «Cambia nome», from ⋯.
  Future<void> _rename() async {
    if (await renameProject(context, ref, project.path)) _settingsChanged();
  }

  /// True for a project of files only — a video, a logo, a document.
  bool get _madeOfFiles {
    _outcome;
    return _madeOfFilesCache;
  }

  /// The size a layout is planned in before the page has measured itself:
  /// tiles are saved as fractions, so it is scaled to the real area.
  static const _plan = Size(1400, 800);

  /// The person's own panels for this project (spec 2026-12-16, §2), kept
  /// in `~/.brainiac/custom_panels.json`.
  static const _customStore = CustomPanelStore();
  late List<CustomPanel> _custom = _customStore.load(project.path);

  CustomPanel? _customPanel(String id) {
    for (final c in _custom) {
      if (c.id == id) return c;
    }
    return null;
  }

  void _saveCustom(List<CustomPanel> next) {
    _custom = next;
    unawaited(_customStore.save(project.path, next));
  }

  /// «Crea un pannello…»: the sheet, then the panel into the page (a tile
  /// on the wide page, else a floating window); one the agent builds also
  /// sends its request to the chat.
  Future<void> _createPanel({PanelRect? at, Size? area}) async {
    final mode = ref.read(agentModeProvider);
    final made = await showCreatePanelDialog(
      context,
      projectPath: project.path,
      agentCanWrite: mode == AgentMode.agent,
      // The Core is the board's own heart: not a panel of a project.
      tileTypes: [
        for (final type in ref.read(tileRegistryProvider).types)
          if (type.id != 'core') type,
      ],
    );
    if (made == null || !mounted) return;
    // What the person already wrote in the sheet (a note, the first
    // to-dos) goes in the file before the panel opens on it, never over
    // a file that is already there.
    final first = made.firstContent;
    final rel = made.panel.path;
    if (first != null && rel != null) {
      writeFirstPanelContent(project.path, rel, first);
    }
    setState(() => _saveCustom([..._custom, made.panel]));
    if (at == null || area == null || !_placeAt(made.panel.id, at, area)) {
      _showPanel(made.panel.id, const Size(420, 360));
    }
    final ask = made.agentRequest;
    if (ask != null) {
      unawaited(ref.read(aiChatControllerProvider.notifier).sendComposed(ask));
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(_t.cpAskedAgent)));
    }
  }

  /// A panel of the person's taken away for good: off the page and out of
  /// the list. The file it showed stays where it is.
  void _deleteCustom(String id) => setState(() {
    if (_tiles.contains(id)) _saveTiles(_tiles.removedAndFilled(id));
    _floating.remove(id);
    _remember(_layout.withoutFloating(id).withoutClosed(id));
    _saveCustom([
      for (final c in _custom)
        if (c.id != id) c,
    ]);
  });

  /// [id] onto the page: a tile on the wide page (see [_placeTile]), else a
  /// floating window.
  void _showPanel(String id, Size size) {
    if (_isWide && _railOpen && _placeTile(id, size)) return;
    _float(id);
  }

  /// [id] into the empty spot [at] of the page drawn at [area] (the
  /// «+ Aggiungi scheda» there). False when it no longer fits.
  bool _placeAt(String id, PanelRect at, Size area) {
    if (!(_isWide && _railOpen)) return false;
    final next = _shownTiles.scaledTo(area).placed(id, at);
    if (!next.contains(id)) return false;
    setState(() {
      _floating.remove(id);
      _closed.remove(id);
      _remember(_layout.withoutFloating(id).withoutClosed(id));
      _saveTiles(next);
    });
    return true;
  }

  /// The background task the agent's panel shows; null = the first to look
  /// at.
  String? _agentTask;

  /// Opens the panel of what the agent of [taskId] is doing.
  void _watchAgent(String taskId) {
    setState(() => _agentTask = taskId);
    _openBeside(_pAgentRun);
  }

  /// Floating, not squeezed into half a tile: a timeline needs its height.
  /// Pinned on the page by the person, it stays where it is.
  void _openBeside(String id) {
    if (_floating.contains(id) || _tiles.contains(id)) return;
    _float(id);
  }

  static const _agentRunSize = Size(480, 620);

  /// Every panel the page can show, as the gallery lists it: the person's
  /// own first, then the project's, the Kit, the agent and safety.
  List<PanelGalleryEntry> _galleryEntries() {
    final specs = _panelSpecs();
    bool open(String id) => _tiles.contains(id) || _floating.contains(id);
    PanelGalleryEntry entry(
      String id,
      IconData icon,
      String label,
      String hint,
      Color color,
      String section, {
      bool live = true,
    }) => PanelGalleryEntry(
      id: id,
      icon: icon,
      label: label,
      hint: hint,
      color: color,
      section: section,
      size: specs[id]?.$3 ?? const Size(420, 360),
      open: open(id),
      livePreview: live,
    );
    final yours = _t.pgSectionYours;
    final proj = _t.pgSectionProject;
    final kit = _t.pdKitCaps;
    final agent = _t.pdAgentCaps;
    final safety = _t.pdSafetyCaps;
    const a = HudTheme.accent;
    const v = HudTheme.violetSoft;
    const m = HudTheme.amber;
    return [
      for (final c in _custom)
        entry(
          c.id,
          _customIcon(c.kind),
          c.title,
          c.path ?? c.url ?? '',
          Color(c.color),
          yours,
        ),
      entry(
        _tChat,
        Icons.auto_awesome,
        _t.pgAssistant,
        _t.pgAssistantHint,
        HudTheme.accentGlow,
        proj,
        live: false,
      ),
      entry(
        _pChats,
        Icons.forum_outlined,
        _t.pgChats,
        _t.pgChatsHint,
        HudTheme.accentGlow,
        proj,
      ),
      entry(
        _pFiles,
        AppIcons.fileImage,
        _t.pgFiles,
        _t.pgFilesHint,
        HudTheme.accentGlow,
        proj,
      ),
      entry(
        _pSourceMap,
        Icons.hub_outlined,
        _t.pgSourceMap,
        _t.pgSourceMapHint,
        HudTheme.accentGlow,
        proj,
      ),
      entry(
        _pGit,
        Icons.commit,
        _t.pgGit,
        _t.pgGitHint,
        HudTheme.accentGlow,
        proj,
      ),
      entry(
        _pAgents,
        Icons.smart_toy_outlined,
        _t.pgAgents,
        _t.pgAgentsHint,
        HudTheme.accentGlow,
        proj,
      ),
      if (!_madeOfFiles)
        entry(
          _pDatabase,
          AppIcons.database,
          _t.pdDatabase,
          _t.pdDatabaseHint,
          HudTheme.accentGlow,
          proj,
          live: false,
        ),
      entry(
        _pAgentRun,
        Icons.visibility_outlined,
        _t.pgAgentRun,
        _t.pgAgentRunHint,
        HudTheme.accentGlow,
        proj,
      ),
      entry(
        _pEmulator,
        AppIcons.smartphone,
        _t.pdEmulator,
        _t.pdEmulatorHint,
        _kMenuActionColor,
        proj,
        live: false,
      ),
      // The Kit: its overview first, then what it is made of.
      entry(_pKit, AppIcons.palette, _t.pgKit, _t.pgKitHint, a, kit),
      entry(
        _pIdentity,
        AppIcons.identity,
        _t.pdIdentity,
        _t.pdIdentityHint,
        a,
        kit,
      ),
      entry(
        _pDescription,
        AppIcons.fileText,
        _t.pdDescription,
        _t.pdDescriptionHint,
        a,
        kit,
      ),
      entry(_pRules, AppIcons.rules, _t.pdRules, _t.pdRulesHint, a, kit),
      entry(_pPlan, AppIcons.plan, _t.pdPlan, _t.pdPlanHint, a, kit),
      entry(_pCraft, AppIcons.craftApps, _t.pdCraft, _t.pdCraftHint, a, kit),
      entry(_pEngine, AppIcons.engine, _t.pdEngine, _t.pdEngineHint, v, agent),
      entry(_pMemory, AppIcons.brain, _t.pdMemory, _t.pdMemoryHint, v, agent),
      entry(
        _pSkills,
        AppIcons.automation,
        _t.pdSkills,
        _t.pdSkillsHint,
        v,
        agent,
      ),
      entry(
        _pSubagents,
        AppIcons.agents,
        _t.pdSubagents,
        _t.pdSubagentsHint,
        v,
        agent,
      ),
      entry(
        _pThreads,
        AppIcons.threads,
        _t.pdThreads,
        _t.pdThreadsHint,
        v,
        agent,
      ),
      entry(
        _pSources,
        AppIcons.sources,
        _t.pdSources,
        _t.pdSourcesHint,
        v,
        agent,
      ),
      entry(
        _pSettings,
        AppIcons.settings,
        _t.pdSettings,
        _t.pdSettingsHint,
        m,
        safety,
      ),
      entry(
        _pSandbox,
        AppIcons.shieldCheck,
        _t.pdSandbox,
        _t.pdSandboxHint,
        m,
        safety,
        live: false,
      ),
      entry(_pEnv, AppIcons.key, _t.pdEnv, _t.pdEnvHint, m, safety),
    ];
  }

  /// «Aggiungi una scheda»: the gallery, then the chosen panel into the
  /// empty spot [at] when there is one, else where [_showPanel] puts it.
  Future<void> _openGallery({PanelRect? at, Size? area}) async {
    final specs = _panelSpecs();
    final id = await showPanelGallery(
      context,
      entries: _galleryEntries(),
      // A fresh copy of the panel, not the page's own (no [_keyFor]): the
      // preview must not steal the state of a panel already open.
      preview: (id) => specs[id]?.$4() ?? const SizedBox.shrink(),
    );
    if (id == null || !mounted) return;
    if (id == kGalleryCreatePanel) {
      await _createPanel(at: at, area: area);
      return;
    }
    if (at != null && area != null && _placeAt(id, at, area)) return;
    // The assistant is a tile, never a window of the other kind.
    if (id == _tChat) {
      _placeTile(_tChat, const Size(640, 600));
      return;
    }
    // From the menu: a window of its own, over the page as it is (its pin
    // makes it a tile), not a tile that would halve the assistant.
    _float(id);
  }

  /// The wide page as tiles, as last saved (the code column comes and goes
  /// with the open file, see [_shownTiles]).
  late TiledLayout _tiles = _initialTiles();

  /// One key per panel, so a panel keeps its state — an edit not yet saved —
  /// when it moves between a tile and a floating window.
  final Map<String, GlobalKey> _panelKeys = {};
  GlobalKey _keyFor(String id) =>
      _panelKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'panel-$id'));

  TiledLayout _initialTiles() {
    var t = TiledLayout.tryFromJson(_layout.tiles, _plan);
    if (t != null && t.contains(_tOldContext)) t = _withoutOldContext(t);
    // A tile of a panel that became part of another is that one's, where
    // it was (the old «Hub del brand» is the Brand panel's files).
    for (final MapEntry(key: old, value: now)
        in WorkspaceLayout.renamedPanels.entries) {
      final tile = t?.panel(old);
      if (t == null || tile == null) continue;
      t = t.contains(now) || _floating.contains(now)
          ? t.removedAndFilled(old)
          : t.removed(old).placed(now, tile.rect);
      if (now == _pIdentity && t.contains(now)) {
        _brandTab.value = BrandTab.files;
      }
    }
    // The assistant comes back on its own unless the person closed it.
    if (t == null || (!t.contains(_tChat) && !_closed.contains(_tChat))) {
      t = _defaultTiles();
    }
    // A panel that floats or was closed since, or that the page no longer
    // offers, gives its space back.
    for (final p in [...t.panels]) {
      if (p.id == _tChat || p.id == _tCode) continue;
      if (_floating.contains(p.id) ||
          _closed.contains(p.id) ||
          (!_panelTitles.containsKey(p.id) && _customPanel(p.id) == null)) {
        t = t!.removedAndFilled(p.id);
      }
    }
    return t!;
  }

  /// A new page: the assistant (its conversations beside it), and on the
  /// right the Kit, the code map and git as three tiles, at the split the user left.
  /// Nothing is fixed: each one moves, resizes, floats and closes like any
  /// other panel.
  TiledLayout _defaultTiles() {
    const g = TiledLayout.gap;
    final w = TiledLayout.snap(
      _plan.width * _layout.fraction('chat|context', 0.62),
    );
    return _withoutOldContext(
      TiledLayout(_plan, [
        TiledPanel(_tChat, PanelRect(0, 0, w, _plan.height)),
        TiledPanel(
          _tOldContext,
          PanelRect(w + g, 0, _plan.width - w - g, _plan.height),
        ),
      ]),
    );
  }

  /// [t] with the old context column turned into its panels as tiles.
  /// Panels the person floated or closed stay where they are.
  TiledLayout _withoutOldContext(TiledLayout t) =>
      t.replacedByStack(_tOldContext, [
        for (final id in _contextTiles)
          if (!_away(id)) id,
      ], first: _madeOfFiles && !_away(_pFiles) ? 0.66 : null);

  /// [_tiles] with the code column when a file is open: split off the
  /// widest column that has room for two (as it took half of the old
  /// context column), else off the assistant, else floating; gone again, and its space given back, when no file is.
  TiledLayout get _shownTiles {
    final t = _tiles;
    if (_selectedFile == null) {
      return t.contains(_tCode) ? t.removedAndFilled(_tCode) : t;
    }
    if (t.contains(_tCode)) return t;
    // The assistant gives its room last: it is the page's main panel.
    final wide = [
      for (final p in t.panels)
        if (p.pinned && p.id != _pChats && p.id != _tChat) p,
    ]..sort((a, b) => b.rect.w.compareTo(a.rect.w));
    for (final p in wide) {
      final next = t.splitColumnOff(p.id, _tCode, keep: 0.45);
      if (next.contains(_tCode)) return next;
    }
    final next = t.splitOff(_tChat, _tCode, keep: 0.55);
    if (next.contains(_tCode)) return next;
    return t.added(_tCode, const Size(560, 600));
  }

  void _saveTiles(TiledLayout next) {
    _tiles = next;
    _remember(_layout.withTiles(next.toJson()));
  }

  /// A tile popped out into a floating window: its space goes back to its
  /// neighbours.
  void _floatTile(String id) => setState(() {
    _saveTiles(_tiles.removedAndFilled(id));
    _floating.add(id);
    _closed.remove(id);
    _remember(_layout.withFloating(id));
  });

  /// A tile closed the way a floating window's «Chiudi» does.
  Future<void> _closeTile(String id) async {
    if (_guarded.contains(id) && !await _canClose(id)) return;
    if (!mounted || !_tiles.contains(id)) return;
    setState(() => _saveTiles(_tiles.removedAndFilled(id)));
    _close(id);
  }

  /// The panels with an editor, and what the question before one of them goes
  /// calls it. They have no docked place: «Riaggancia» closes them, and with
  /// them whatever was typed and not saved. Only `onDock` removes them from
  /// the screen, and it clears their notifier (below) when it does: the page's
  /// `PopScope` reads those notifiers, and a stale `true` would ask about a
  /// panel that is gone.
  static const _guarded = {
    _pIdentity,
    _pDescription,
    _pRules,
    _pMemory,
    _pSkills,
    _pSubagents,
    _pSettings,
    _pPlan,
    _pEnv,
    _pEngine,
  };

  /// What each of those panels says about its unsaved edits (their `dirty`).
  late final Map<String, ValueNotifier<bool>> _unsaved = {
    for (final id in _guarded) id: ValueNotifier(false),
  };

  /// Whether guarded panel [id] holds unsaved edits right now.
  bool _isDirty(String id) => _unsaved[id]?.value ?? false;

  /// The question before panel [id] closes: a panel with nothing unsaved goes
  /// at once; one with edits asks «Scartare le modifiche?», and stays unless
  /// the user says «Scarta».
  Future<bool> _canClose(String id) => _mayDiscard({id});

  /// The same question before the page goes, naming every panel with edits.
  /// Nothing unsaved: yes, at once.
  Future<bool> _canLeave() => _mayDiscard(_guarded);

  /// The «Scartare le modifiche?» open on this page right now, if any, and
  /// the panels it names.
  ({Set<String> panels, Future<bool> answer})? _open;

  /// True when the edits of the guarded panels [ids] may go: the ones with
  /// nothing unsaved at once, the others once the user says «Scarta».
  ///
  /// One question at a time. Esc, «Indietro» and «Riaggancia» ask here, and
  /// so does every jump through the leave guards (a voice command, the phone
  /// link, «Esci davvero»): one that comes while a question is open waits for
  /// its answer instead of stacking a second dialog on it. «Annulla» there
  /// keeps a panel this caller would discard too, so it stays as well;
  /// «Scarta» lets those panels go, and only the others with edits are asked
  /// about next, in a dialog of their own.
  Future<bool> _mayDiscard(Iterable<String> ids) async {
    var asked = ids.where(_isDirty).toSet();
    while (asked.isNotEmpty) {
      final open = _open;
      if (open == null) return _ask(asked);
      final covered = asked.intersection(open.panels);
      final discard = await open.answer;
      if ((covered.isNotEmpty && !discard) || !mounted) return false;
      asked = asked.difference(covered).where(_isDirty).toSet();
    }
    return true;
  }

  /// Opens the question about [panels], named in the menu's order. Whoever
  /// waits on it hears the answer once it is closed: by then [_open] no
  /// longer names it.
  Future<bool> _ask(Set<String> panels) {
    late final Future<bool> answer;
    answer =
        confirmDiscardEdits(
          context,
          panels: [
            for (final id in _guarded)
              if (panels.contains(id)) _t.pdPanelName(id),
          ],
        ).then((discard) => discard && mounted).whenComplete(() {
          if (identical(_open?.answer, answer)) _open = null;
        });
    _open = (panels: panels, answer: answer);
    return answer;
  }

  /// «Indietro» and Esc: the page's `PopScope` refuses every pop and lands
  /// here, where the answer is decided — nothing unsaved pops at once, edits
  /// ask first. Not `canPop: !dirty`, which a `PopScope` reads from its last
  /// build, a frame behind the notifiers: a back that came before that frame
  /// (a key event, a script) would leave with the edit. A direct `pop` is not
  /// asked again.
  Future<void> _onPopRefused(bool didPop, Object? result) async {
    if (didPop) return;
    if (await _canLeave() && mounted) Navigator.of(context).pop(result);
  }

  /// The plan step being run by the agent, and whether finishing it well
  /// should start the next open one («Esegui i prossimi»).
  int? _runningStep;
  bool _chainSteps = false;

  void _runPlanStep(int index, {bool chain = false}) {
    final plan = ref.read(projectPlanProvider(project.path));
    if (plan == null || index >= plan.steps.length) return;
    // The chat is busy with another task: the step would not start, and
    // the end of that other task would be read as this step's outcome.
    // The next step of a chain starts once the previous one has ended,
    // when the chat is no longer loading.
    if (ref.read(aiChatControllerProvider).isLoading) return;
    setState(() {
      _runningStep = index;
      _chainSteps = chain;
    });
    ref.read(agentModeProvider.notifier).state = AgentMode.agent;
    ref
        .read(aiChatControllerProvider.notifier)
        .sendAgentTask(
          'Esegui il passo ${index + 1} del piano del progetto '
          '(.brainiac/plan.md): ${plan.steps[index].text}\n'
          'Fai solo questo passo, verifica che funzioni, poi chiudi.',
        );
  }

  void _runNextPlanSteps() {
    final next = ref.read(projectPlanProvider(project.path))?.nextOpen;
    if (next != null) _runPlanStep(next, chain: true);
  }

  /// A run just ended: refresh the plan (a Plan-mode run may have written
  /// a new one), tick the step that ran if it ended with «✅ Fatto», and
  /// go on to the next one when chaining.
  void _onRunEnded(AiChatState state) {
    final plans = ref.read(projectPlanProvider(project.path).notifier);
    final step = _runningStep;
    // A run may have written the description, the rules or the plan, so the
    // Kit card reads them again — after the plan below is up to date on disk.
    if (step == null) {
      plans.reload();
      _kitChanged();
      return;
    }
    final last = state.messages.isEmpty ? null : state.messages.last;
    final outcome = afterPlanStep(
      ref.read(projectPlanProvider(project.path)),
      step,
      ok: planStepSucceeded(last?.content, isError: last?.isError ?? false),
      chain: _chainSteps,
    );
    if (outcome.plan != null) plans.update(outcome.plan!);
    _kitChanged();
    setState(() {
      _runningStep = null;
      _chainSteps = false;
    });
    final next = outcome.next;
    if (next != null) _runPlanStep(next, chain: true);
  }

  WorkspaceProject get project => widget.project;

  /// Below this width the context rail moves to an overlay drawer so the chat
  /// keeps the full width — it's the primary surface here.
  static const _wideBreakpoint = 980.0;

  bool get _isWide => MediaQuery.of(context).size.width >= _wideBreakpoint;

  /// Toggles the project context — inline rail on desktop, overlay drawer on
  /// narrow screens — so the assistant can go full-width for focused work.
  void _toggleContext() {
    setState(() {
      if (_isWide) {
        _railOpen = !_railOpen;
        _remember(_layout.withRailOpen(_railOpen));
      } else {
        _drawerOpen = !_drawerOpen;
      }
    });
  }

  /// Rilegge il progetto quando torniamo alla finestra: nel frattempo si può
  /// aver committato da un terminale o modificato in un altro editor, e la
  /// schermata continuava a mostrare lo stato di quando era stata aperta.
  AppLifecycleListener? _lifecycle;

  /// Removes [_canLeave] from the app's leave guards (see [initState]).
  VoidCallback? _unregisterLeave;

  @override
  void initState() {
    super.initState();
    // Every jump through NavigationService (the sidebar, the brands, the
    // chat's «Impostazioni del motore», the agent's chips) takes the page away with
    // every route above the shell, which the PopScope does not hear: it asks
    // here first.
    _unregisterLeave = ref.read(leaveGuardsProvider).register(_canLeave);
    _lifecycle = AppLifecycleListener(onResume: _refreshProject);
    final file = widget.initialFilePath;
    if (file != null) {
      _selectedFile = CodeMapBuilder.fileNode(project.path, file);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(recentProjectsProvider.notifier).stamp(project.path);
      // Scope the always-present assistant to this project: its file/command
      // tools and briefing now target this folder.
      // Borrowed, not taken: leaving the page gives the chat back the
      // scope it had before (see ProjectScopeLease).
      _scopeLease = ProjectScopeLease.enter(
        ChatScopeGate.read(ref.read),
        project.path,
      );
      // The page's commands by voice (P5 v2): over the sections while the
      // page is on screen.
      final voice = ref.read(voiceActionRegistryProvider.notifier);
      _voiceRegistry = voice;
      voice.register(this, _voiceActions());
      if (widget.autoRunTarget != null) {
        _target = widget.autoRunTarget!;
        _run();
      }
    });
  }

  VoiceActionRegistry? _voiceRegistry;

  List<VoiceAction> _voiceActions() => [
    ..._projectVoiceActions(),
    // The project's Craft files by name (P5 v2, Task 4).
    ...craftFileVoiceActions(
      craftFilesOf(project.path),
      launch: (app, {file}) async {
        final r = await ref
            .read(craftSuiteProvider.notifier)
            .launch(app, file: file);
        return r.ok ? '' : r.message;
      },
    ),
  ];

  List<VoiceAction> _projectVoiceActions() => projectVoiceActions(
    name: _projectTitle,
    // Read when spoken, like the buttons hide and show (review P5, I5).
    isRunning: () =>
        mounted && ref.read(projectRunProvider(project.path)).running,
    canRun: () => ProjectRunner.canRun(project.path),
    run: _run,
    buildCommand: ProjectRunner.buildCommandFor(project.path),
    build: () => _startCmd(ProjectRunner.buildCommandFor(project.path)),
    testCommand: ProjectRunner.testCommandFor(project.path),
    test: () => _startCmd(ProjectRunner.testCommandFor(project.path)),
    stop: _stop,
    openPanel: (panel) => _float(switch (panel) {
      ProjectPanel.rules => _pRules,
      ProjectPanel.memory => _pMemory,
      ProjectPanel.skills => _pSkills,
      ProjectPanel.plan => _pPlan,
      ProjectPanel.identity => _pIdentity,
      ProjectPanel.description => _pDescription,
      ProjectPanel.settings => _pSettings,
      ProjectPanel.craft => _pCraft,
      ProjectPanel.git => _pGit,
      ProjectPanel.sourceMap => _pSourceMap,
      ProjectPanel.kit => _pKit,
    }),
  );

  @override
  void dispose() {
    final voice = _voiceRegistry;
    if (voice != null) Future.microtask(() => voice.unregister(this));
    _unregisterLeave?.call();
    _layoutStore.flush();
    _lifecycle?.dispose();
    for (final n in _unsaved.values) {
      n.dispose();
    }
    _brandTab.dispose();
    // After the frame: a provider must not change while the tree is being
    // torn down.
    final lease = _scopeLease;
    if (lease != null) Future.microtask(lease.leave);
    super.dispose();
  }

  ProjectScopeLease? _scopeLease;

  ProjectKind? _kindCache;

  /// The saved description, read once: `_subtitle` runs on every rebuild
  /// (the console's output rebuilds the screen per chunk), the file changes
  /// only when the panel saves or the project is refreshed.
  String? _descriptionCache;

  /// The project's toolchain — drives which run controls make sense.
  ProjectKind get _kind => _kindCache ??= detectProjectKind(project.path);

  /// Under the name: the tagline of the project's identity, else the
  /// description (its first line — the editable `.brainiac/description.md`,
  /// else the manifest's), else what the project is — its type and stack
  /// when a recipe made it, else its toolchain. It said «Progetto Flutter»
  /// for every project without a description.
  String _subtitle(ProjectIdentity? identity) {
    final tagline = identity?.tagline.trim() ?? '';
    if (tagline.isNotEmpty) return tagline;
    final d = _descriptionCache ??= const ProjectDescriptionService()
        .read(project.path)
        .trim();
    if (d.isNotEmpty) return d.split('\n').first;
    final manifest = ProjectManifest.load(project.path);
    final recipe = recipeById(manifest?.recipe ?? '');
    final made = _outcome?.labelIn(_t);
    // A project of files is what it makes («Reel o storia»); the recipe
    // («Video») would only say it again.
    if (made != null && _madeOfFiles) return made;
    if (recipe != null) {
      return '${made ?? recipe.type.label} · ${recipe.label}';
    }
    // Senza ricetta (un progetto adottato, o senza manifest) lo dice lo
    // stack riconosciuto: «Full-stack · Next.js · pnpm», non «Progetto NODE».
    final stack = ProjectRunner.stackOf(project.path);
    if (stack != null) return '${stack.type.label} · ${stack.title}';
    return _kind == ProjectKind.unknown
        ? _t.pdProject
        : _t.pdProjectKind(_kind.label);
  }

  /// Starts [command] in the project console (no-op on null).
  void _startCmd(String? command) {
    if (command == null) return;
    ref.read(projectRunProvider(project.path).notifier).start(command);
    setState(() => _consoleOpen = true);
  }

  /// The Android device picked in the action bar (an adb serial), if any.
  String? _androidDevice;

  String? get _device => _target == RunTarget.android
      ? effectiveAndroidDevice(
          _androidDevice,
          ref.read(androidDevicesProvider).valueOrNull ?? const [],
          ref.read(emulatorProvider),
        )
      : null;

  /// The smallest workspace the chat fits in, composer included.
  /// 304 px: at 1400×760 with the console open the chat panel got 273 and
  /// overflowed by 29 px, so it needs 302. Measured in the widget test: the
  /// panel gets 305 with this floor (the 4 + 8 px padding is already paid).
  static const _minWorkspace = 304.0;

  /// The open console's resize handle and title bar.
  static const _consoleChrome = 64.0;

  void _run() => _startCmd(
    ProjectRunner.commandFor(project.path, target: _target, device: _device),
  );

  /// Launches the already-built artifact for the selected target, no rebuild.
  void _fastLaunch() {
    final command = ProjectRunner.fastLaunchCommand(
      project.path,
      _target,
      device: _device,
    );
    if (command == null) return;
    ref.read(projectRunProvider(project.path).notifier).start(command);
    setState(() => _consoleOpen = true);
  }

  void _stop() => ref.read(projectRunProvider(project.path).notifier).stop();

  /// Sends the console log to the assistant to diagnose and fix the error.
  /// Forces Agent mode (so the fix is actually applied) and hands the task to
  /// the project-scoped chat.
  ///
  /// Con l'interruttore `api` (F7 spec §4.4 c) il prompt porta l'API dei
  /// tipi che il log nomina, letta dal progetto: l'agente non spende un
  /// turno a leggere il file del tipo. Spento, il prompt è quello di prima
  /// e parte al tocco, senza attese.
  Future<void> _resolveWithAi() async {
    final run = ref.read(projectRunProvider(project.path));
    if (run.output.trim().isEmpty) return;
    String? typeApi;
    if (ref.read(codeMapFeaturesProvider(ModelProfileId.agent)).api) {
      typeApi = await _typeApiOf(run.output);
      if (!mounted) return;
    }
    final prompt = buildConsoleResolvePrompt(
      run.output,
      exitCode: run.exitCode,
      typeApi: typeApi,
    );
    ref.read(agentModeProvider.notifier).state = AgentMode.agent;
    // Il compito dura minuti e racconta in chat com'è andato: qui lo si
    // avvia soltanto, la console si apre subito.
    unawaited(
      ref.read(aiChatControllerProvider.notifier).sendAgentTask(prompt),
    );
    setState(() => _consoleOpen = true);
  }

  /// The API notes on [log]'s errors; null when there are none, or when
  /// reading them fails: the button sends the log anyway.
  Future<String?> _typeApiOf(String log) async {
    try {
      return await typeApiNotes(
        log,
        root: project.path,
        access: ref.read(codeGraphAccessProvider),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AiChatState>(aiChatControllerProvider, (prev, next) {
      if (prev?.isLoading == true && !next.isLoading) _onRunEnded(next);
    });
    // A detached document of this project asked to come back: reopen it in
    // the code panel (its window has already been hidden by the bus).
    ref.listen(documentDockRequestProvider, (_, request) {
      if (request == null || request.project != project.path) return;
      ref.read(documentDockRequestProvider.notifier).state = null;
      // Prima il nodo si cercava solo nella scansione di lib/: un file
      // aperto dalla mappa di graphify (un test, o oltre i primi 40) non
      // c'era, e il documento, la cui finestra il bus ha già nascosto,
      // spariva. Ora, se la scansione non lo conosce, il nodo si ricava dal
      // path, con lo stesso id che gli dà la mappa.
      final graph = ref.read(projectGraphProvider(project.path));
      final node =
          graph.nodes
              .where((n) => n.props['path'] == request.path)
              .firstOrNull ??
          CodeMapBuilder.fileNode(project.path, request.path);
      setState(() => _selectedFile = node);
    });
    // Un comando che finisce ha quasi sempre toccato dei file: build, test,
    // clean, o l'agente che applica una correzione.
    ref.listen(projectRunProvider(project.path), (prev, next) {
      if (prev?.running == true && !next.running) _refreshProject();
    });

    // L'identità (tagline in testata) cambia: la descrizione, letta una volta
    // sola, si rilegge se la tagline è sparita e il sottotitolo ci torna.
    ref.listen(
      projectIdentityProvider(project.path),
      (_, _) => _descriptionCache = null,
    );

    final run = ref.watch(projectRunProvider(project.path));
    final wide = _isWide;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _onPopRefused,
      child: PageEscapeScope(
        child: Scaffold(
          body: HudBackground(
            child: ProjectAgentsScope(
              projectPath: project.path,
              openTask: _watchAgent,
              openAll: () => _openBeside(_pAgents),
              child: SafeArea(
                child: Stack(
                  children: [
                    Column(
                      children: [
                        _titleBar(wide, run.running),
                        FirstStepsCard(
                          key: ValueKey('firstSteps.$_manifestEpoch'),
                          projectPath: project.path,
                          onRun: _run,
                          onOpenPanel: _float,
                        ),
                        AdoptStackCard(
                          key: ValueKey('adoptStack.$_manifestEpoch'),
                          projectPath: project.path,
                          onAdopted: _settingsChanged,
                        ),
                        // The assistant is the primary surface; project context sits
                        // in a collapsible rail beside it, the console docks below.
                        // Workspace and console share what's left; the console
                        // never takes the workspace's last [_minWorkspace] (on
                        // a 720 px window it squeezed the chat to overflowing).
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) => Column(
                              children: [
                                Expanded(child: _workspace(wide)),
                                _ConsoleDock(
                                  open: _consoleOpen,
                                  running: run.running,
                                  hasOutput: run.output.isNotEmpty,
                                  exitCode: run.exitCode,
                                  outcome: run.outcome,
                                  height: _consoleHeight.clamp(
                                    120.0,
                                    math.max(
                                      120.0,
                                      box.maxHeight -
                                          _minWorkspace -
                                          _consoleChrome,
                                    ),
                                  ),
                                  onResize: (dy) => setState(() {
                                    _consoleHeight = (_consoleHeight - dy)
                                        .clamp(120.0, 620.0);
                                    _remember(
                                      _layout.withConsoleHeight(_consoleHeight),
                                    );
                                  }),
                                  onToggle: () => setState(
                                    () => _consoleOpen = !_consoleOpen,
                                  ),
                                  onStop: _stop,
                                  onClear: () => ref
                                      .read(
                                        projectRunProvider(
                                          project.path,
                                        ).notifier,
                                      )
                                      .clear(),
                                  // Con un compito già in corso, «Risolvi»
                                  // cambiava modalità sotto di lui e lo
                                  // staccava: aspetta che finisca.
                                  onResolve:
                                      run.output.isEmpty ||
                                          ref.watch(chatTaskRunningProvider)
                                      ? null
                                      : _resolveWithAi,
                                  child: _ConsoleLog(path: project.path),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    // Brainiac, free over the project
                    // page: the voice of this project's work.
                    if (_brainiacFloats)
                      Positioned.fill(
                        child: ProjectBrainiac(
                          projectPath: project.path,
                          projectName: _projectTitle,
                          onFix: _resolveWithAi,
                        ),
                      ),
                    // Narrow screens: context as a right-side overlay drawer.
                    if (!wide && _drawerOpen)
                      Positioned.fill(
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () =>
                                    setState(() => _drawerOpen = false),
                                child: Container(color: Colors.black54),
                              ),
                            ),
                            SizedBox(
                              width: 340,
                              child: Container(
                                color: HudTheme.background,
                                padding: const EdgeInsets.all(12),
                                child: _dockedContext(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    // Panels the user popped out into floating windows.
                    ..._floatingPanels(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _brainiacFloats => ref.watch(
    extendedSettingsProvider.select(
      (s) => s.brainiacGuideEnabled && s.coreOverlayEnabled,
    ),
  );

  /// The working area. On a wide screen: the assistant (primary), a context
  /// rail (source map + git), and — when a file is open — the code editor as
  /// its own third column on the right. Each divider is draggable.
  Widget _workspace(bool wide) {
    final tiled = wide && _railOpen;
    final chat = Padding(
      padding: tiled
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(16, 4, 16, 8),
      // The project's conversations beside the chat, shown and hidden from
      // their own icon on the left (or a swipe on that strip); with no room
      // beside the chat they open over it.
      child: LayoutBuilder(
        builder: (context, c) {
          // The conversations can also be a tile of their own (the button
          // on top of the column): then the assistant has no column.
          final ownTile = tiled && _tiles.contains(_pChats);
          if (!tiled) {
            // Narrow, or focus mode: the list beside the chat only when
            // there is room, else in the header menu.
            final withSidebar = c.maxWidth >= ChatSessionsSidebar.width + 560;
            final panel = AiChatPanel(
              lockScope: true,
              showSessionsMenu: !withSidebar,
            );
            if (!withSidebar) return panel;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ChatSessionsSidebar(lockScope: true),
                Expanded(child: panel),
              ],
            );
          }
          const sideW = ChatSessionsSidebar.roomyWidth;
          final room = c.maxWidth - ChatSessionsRail.width >= sideW + 560;
          final open = !ownTile && (_chatsOpen ?? room);
          final panel = AiChatPanel(lockScope: true, showSessionsMenu: !open);
          if (ownTile) return panel;
          final side = GestureDetector(
            // A swipe to the left on the list puts it away too.
            onHorizontalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -300) _setChatsOpen(false);
            },
            child: ChatSessionsSidebar(
              lockScope: true,
              roomy: true,
              panelWidth: sideW,
              onDetach: () => _showPanel(_pChats, const Size(300, 520)),
            ),
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ChatSessionsRail(open: open, onChanged: _setChatsOpen),
              if (open && room) side,
              Expanded(
                child: open && !room
                    ? Stack(
                        children: [
                          Positioned.fill(child: panel),
                          Positioned.fill(
                            child: GestureDetector(
                              onTap: () => _setChatsOpen(false),
                              child: const ColoredBox(color: Colors.black45),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: HudTheme.background.withValues(
                                  alpha: 0.97,
                                ),
                                border: Border(
                                  right: BorderSide(
                                    color: HudTheme.accentGlow.withValues(
                                      alpha: 0.3,
                                    ),
                                  ),
                                ),
                              ),
                              child: side,
                            ),
                          ),
                        ],
                      )
                    : panel,
              ),
            ],
          );
        },
      ),
    );
    // Un file del progetto nominato in chat si apre nella colonna del
    // codice a destra, lo stesso editor dell'albero dei file; fuori dal
    // progetto, o senza colonna, il pannello della chat.
    final chatWithOpener = ChatFileOpener(
      open: (path) {
        if (!wide || !_railOpen) return false;
        if (!p.isWithin(project.path, path)) return false;
        if (!File(path).existsSync()) return false;
        setState(
          () => _selectedFile = CodeMapBuilder.fileNode(project.path, path),
        );
        return true;
      },
      child: chat,
    );

    if (!wide || !_railOpen) {
      // Narrow, or focus mode: the assistant takes the whole width.
      return chatWithOpener;
    }

    // Wide: the page is tiles. Every tile has a grab handle at the middle
    // of each side and a move grip on top (spec 2026-12-16).
    final specs = _panelSpecs();
    final tiles = _shownTiles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TiledPanelArea(
        layout: tiles,
        labels: TiledPanelLabels(
          move: _t.pdTileMove,
          resize: _t.pdTileResize,
          lift: _t.pdTileLift,
          dock: _t.pdTileDock,
        ),
        onNoRoom: () => ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(_t.pdTileLiftNoRoom))),
        onChanged: (next) => setState(() => _saveTiles(next)),
        onAdd: (at, area) => _openGallery(at: at, area: area),
        addLabel: _t.pgAddTile,
        addHint: _t.pgAddTileHint,
        specs: {
          // The assistant keeps its own header (no bar of ours: its height
          // is the chat's); by the move grip it has the foreground and the X.
          _tChat: TiledPanelSpec(
            builder: (_) => chatWithOpener,
            onClose: () => _closeTile(_tChat),
            closeLabel: _t.pdClose,
          ),
          if (_selectedFile != null)
            _tCode: TiledPanelSpec(builder: (_) => _codeCard()),
          for (final p in tiles.panels)
            if (specs[p.id] case (
              final title,
              final icon,
              final size,
              final build,
            ))
              p.id: TiledPanelSpec(
                title: title,
                icon: icon,
                iconColor: switch (_customPanel(p.id)) {
                  final c? => Color(c.color),
                  null => null,
                },
                builder: (_) => _TileRoom(
                  // The map pans and zooms, the files scroll: they fit any
                  // height themselves.
                  height: p.id == _pSourceMap || p.id == _pFiles
                      ? 0
                      : size.height,
                  child: KeyedSubtree(key: _keyFor(p.id), child: build()),
                ),
                actions: [
                  if (CustomPanel.isCustomId(p.id))
                    _iconAction(
                      Icons.delete_outline,
                      _t.cpDelete,
                      Colors.white60,
                      () => _deleteCustom(p.id),
                    ),
                  _iconAction(
                    Icons.open_in_new,
                    _t.pdFloat,
                    HudTheme.accentGlow,
                    () => _floatTile(p.id),
                  ),
                  _iconAction(
                    Icons.close,
                    _t.pdClose,
                    Colors.white70,
                    () => _closeTile(p.id),
                  ),
                ],
              ),
        },
      ),
    );
  }

  /// The context rail: source map over git history, with draggable dividers.
  /// [includeCode] stacks the code editor here too (used on narrow screens,
  /// where there's no room for a third column); on wide screens the code is its
  /// own column, so pass false. Popped-out panels drop out and float.
  Widget _dockedContext({bool includeCode = true}) {
    final side = <Widget>[];
    if (_madeOfFiles) {
      if (!_away(_pFiles)) side.add(_filesCard());
    } else {
      if (!_away(_pSourceMap)) side.add(_sourceMapCard());
      if (!_away(_pGit)) side.add(_gitCard());
    }
    Widget? body = side.isEmpty ? null : _verticalStack(side);
    // Le app ArtCraft del progetto (spec 2026-11-05, D6), sotto il Kit, solo
    // quando il progetto ne ha collegate: un progetto che non le usa non
    // perde spazio nel rail (le aggiunge dal ⋯, «App creative»). Nel rail è
    // una riga sola ([kCraftCompactHeight]), che il Kit sa di avere sotto:
    // la mappa e git tengono il loro spazio (revisione P2, I6).
    final craftShown =
        !_away(_pCraft) &&
        !ref.watch(projectCraftProvider(project.path)).isEmpty;
    // The project's cloud engine, one row under the Kit, only while it is
    // on (spec 2026-11-20-cloud-engine-keys, §6.10).
    final engineShown =
        !_away(_pEngine) &&
        ref.watch(projectCloudEngineProvider(project.path)) != null;
    if (engineShown) {
      final below = body;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectEngineRailCard(
            projectPath: project.path,
            onOpen: () => _float(_pEngine),
          ),
          if (below != null) ...[
            const SizedBox(height: KitCardLayout.gap),
            Expanded(child: below),
          ],
        ],
      );
    }
    if (craftShown) {
      final below = body;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectCraftCard(
            projectPath: project.path,
            compact: true,
            onPopOut: () => _float(_pCraft),
          ),
          if (below != null) ...[
            const SizedBox(height: KitCardLayout.gap),
            Expanded(child: below),
          ],
        ],
      );
    }

    if (includeCode && _selectedFile != null) {
      body = body == null
          ? _codeCard()
          : ResizableSplit(
              axis: Axis.vertical,
              initialFraction: _layout.fraction('code/context', 0.5),
              onChanged: (f) =>
                  _remember(_layout.withFraction('code/context', f)),
              minFraction: 0.25,
              maxFraction: 0.75,
              first: _codeCard(),
              second: body,
            );
    }

    // The Kit card tops the rail unless the user floated it.
    if (_away(_pKit)) {
      return body ??
          Center(
            child: Text(
              _floating.contains(_pKit) ? _t.pdAllFloating : _t.pdNoPanels,
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
          );
    }
    // The card is as tall as its content, never scrolls and never hides its
    // actions: when the rail cannot give the full card its room — the map
    // and git below it keep 120 px each — it is the compact one; on a rail
    // too short even for that, its title row alone (the stale dot, the
    // pop-out).
    return LayoutBuilder(
      builder: (context, box) {
        // The Craft row below is fixed: the Kit's maths runs on what is left.
        final kitRail =
            box.maxHeight -
            (craftShown ? kCraftCompactHeight + KitCardLayout.gap : 0) -
            (engineShown
                ? ProjectEngineRailCard.height + KitCardLayout.gap
                : 0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _kitCard(
              maxHeight: KitCardLayout.fullRoom(
                kitRail,
                panelsBelow: body != null,
              ),
              collapsed: KitCardLayout.collapses(
                kitRail,
                panelsBelow: body != null,
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: KitCardLayout.gap),
              Expanded(child: body),
            ],
          ],
        );
      },
    );
  }

  /// The Kit at a glance. «Riapplica» opens the same review as the Identità
  /// panel's «Applica al progetto».
  Widget _kitCard({double? maxHeight, bool collapsed = false}) =>
      ProjectKitCard(
        projectPath: project.path,
        onOpen: _float,
        onPopOut: () => _float(_pKit),
        onReapply: _applyKit,
        maxHeight: maxHeight,
        collapsed: collapsed,
      );

  /// «Applica al progetto» / «Riapplica»: plans the Kit's files, opens the
  /// review and, once applied, says what was written. The Kit applies the
  /// saved identity: while the Identità panel holds edits it has not saved
  /// (the panel's own button is off then), the card's «Riapplica» asks to
  /// save them first. Afterwards everything the screen says about the
  /// project is read again — the ledger on the Kit card, the identity, and
  /// the files the Kit wrote in the Git card.
  Future<void> _applyKit() async {
    if (_unsaved[_pIdentity]!.value) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(_t.pdSaveIdentityFirst)));
      return;
    }
    await applyKitToProject(
      context,
      projectPath: project.path,
      onApplied: _refreshProject,
    );
  }

  /// Something the Kit card summarises changed on disk: it reads its files
  /// again. Called when a panel saves, when a run ends and on every refresh.
  void _kitChanged() {
    if (!mounted) return;
    ref.invalidate(kitStatusProvider(project.path));
  }

  /// Bumps when `.brainiac/project.json` was written by the Impostazioni
  /// panel or by «Usa questi comandi»: the cards that read the manifest
  /// once, in their state, start again from the file.
  int _manifestEpoch = 0;

  /// The Impostazioni panel, or «Usa questi comandi» in the rail, wrote
  /// `project.json`. The runner reads the
  /// manifest on every call, so «Avvia», «Compila» and «Test» already use
  /// the new commands; what is left is what the screen kept: the toolchain
  /// it detected, the «Primi passi» and «Usa questi comandi» cards (they
  /// read the manifest once), the Kit card, the Git card's changes
  /// (`.brainiac/project.json` is a file of the repo: `git status` moves
  /// with it) and the rebuild that shows the action bar with them.
  /// Commits and «is it a repo» stay as they are: saving a manifest neither
  /// commits nor runs `git init`.
  void _settingsChanged() {
    if (!mounted) return;
    ref.invalidate(workingChangesProvider(project.path));
    setState(() {
      _kindCache = null;
      _offeredCache = null;
      _manifestEpoch++;
    });
    _kitChanged();
  }

  Widget _gitCard() => HudPanel(
    title: _title(_pGit),
    icon: Icons.commit,
    leading: const ServiceMark(logos: [ServiceLogo.git], size: 16),
    expandChild: true,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const GitInfoButton(GitInfoTopic.git, size: 14),
        _openHistoryButton(),
        _popOutButton(_pGit),
      ],
    ),
    child: SingleChildScrollView(child: _compactGit()),
  );

  /// The history's compact card: «Sincronizza» is gone (spec 2026-11-10
  /// §6.7), saving, publishing and updating are separate steps there.
  Widget _compactGit() => CompactGitCard(
    projectPath: project.path,
    projectName: project.name,
    isRepo: ref.watch(projectIsGitRepoProvider(project.path)).valueOrNull,
    onInit: _initGit,
  );

  /// ⤢: the history at full size, like the code graph.
  Widget _openHistoryButton() {
    final isRepo = ref.watch(projectIsGitRepoProvider(project.path));
    if (isRepo.valueOrNull != true) return const SizedBox(width: 28);
    return _iconAction(
      Icons.open_in_full,
      _t.pdOpenHistory,
      HudTheme.accentGlow,
      () => openProjectHistory(
        context,
        projectPath: project.path,
        projectName: project.name,
      ),
    );
  }

  /// Rilegge tutto ciò che la schermata afferma sul progetto.
  ///
  /// Prima veniva chiamata solo dopo «init» e «sync»: un build, un test o
  /// l'agente che scrive file lasciavano commit e modifiche fermi a quando
  /// la schermata era stata aperta.
  void _refreshProject() {
    if (!mounted) return;
    // The GIT card is the history's: its log, changes, branch and trial.
    refreshHistory(ref, project.path);
    ref.invalidate(projectIsGitRepoProvider(project.path));
    // Il grafo di graphify può essere stato riscritto (dall'hook dopo un
    // commit) e HEAD può essersi mosso: mappa e badge si rileggono.
    ref.invalidate(projectCodeGraphProvider(project.path));
    ref.invalidate(codeGraphFreshnessProvider(project.path));
    ref.invalidate(projectSourceGraphProvider(project.path));
    // Un progetto può guadagnare un pubspec o un Cargo.toml mentre lo
    // guardiamo: il toolchain è una lettura del disco, non una costante.
    _kindCache = null;
    _offeredCache = null;
    // E la descrizione può essere stata riscritta da fuori (un editor).
    _descriptionCache = null;
    // Come l'identità (`.brainiac/identity.json`): logo e tagline in testata.
    ref.invalidate(projectIdentityProvider(project.path));
    // E la card del Kit, che riassume descrizione, regole, piano e comandi.
    _kitChanged();
  }

  Future<void> _initGit() async {
    final out = await ref.read(projectGitServiceProvider(project.path)).init();
    if (!mounted) return;
    _refreshProject();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(out.isEmpty ? _t.pdGitInit : out)));
  }

  /// Stacks panels vertically with a draggable divider between each pair.
  Widget _verticalStack(List<Widget> panels) {
    if (panels.length == 1) return panels.first;
    final key = 'stack/${panels.length}';
    return ResizableSplit(
      axis: Axis.vertical,
      initialFraction: _layout.fraction(key, 1 / panels.length),
      onChanged: (f) => _remember(_layout.withFraction(key, f)),
      minFraction: 0.15,
      maxFraction: 0.85,
      first: panels.first,
      second: _verticalStack(panels.sublist(1)),
    );
  }

  Widget _filesCard() => HudPanel(
    title: _title(_pFiles),
    icon: AppIcons.fileImage,
    expandChild: true,
    trailing: _popOutButton(_pFiles),
    child: _filesPanel(),
  );

  Widget _filesPanel() => ProjectFilesPanel(
    projectPath: project.path,
    outcome: _outcome,
    onOpenText: _openInCode,
  );

  Widget _sourceMapCard() => HudPanel(
    title: _title(_pSourceMap),
    icon: Icons.hub_outlined,
    expandChild: true,
    trailing: _popOutButton(_pSourceMap),
    child: _constellation(),
  );

  Widget _codeCard() => HudPanel(
    title: _selectedFile?.label ?? _t.pdCode,
    icon: Icons.description_outlined,
    expandChild: true,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Documents detach into a real, free OS window on the Linux desktop.
        _iconAction(
          Icons.open_in_new,
          _t.pdOpenWindow,
          HudTheme.accent.withValues(alpha: 0.8),
          () => _openDocumentWindow(_selectedFile!),
        ),
        _iconAction(
          Icons.close,
          _t.pdClose,
          Colors.white54,
          () => setState(() => _selectedFile = null),
        ),
      ],
    ),
    child: _codeEditor(),
  );

  /// Detaches the open document into a free OS window (its own process) that
  /// the user can move anywhere on the desktop. The window edits and saves the
  /// file itself, so no app state has to cross the process boundary.
  Future<void> _openDocumentWindow(GraphNode node) async {
    final path = node.props['path'];
    if (path == null) return;
    try {
      await openPanelWindow(
        PanelWindowArgs(
          DetachablePanel.document,
          extras: {'path': path, 'title': node.label, 'project': project.path},
        ),
      );
      if (mounted) setState(() => _selectedFile = null);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_t.pdDocWindowFailed('$e'))));
      }
    }
  }

  /// The code map's last build and what it was built from: the screen
  /// rebuilds at every line of the console, the map only when its source,
  /// the open file, the depth or the last run's files change.
  CodeMap? _codeMap;
  (String, String?, int, String)? _codeMapKey;

  // Le unioni con le esecuzioni, fuori dalla cache della mappa giravano a
  // ogni riga della console: due aggregazioni su tutto il progetto, un
  // giro su ogni file, una chiave ordinata, i segni. Ora si rifanno solo
  // quando cambiano la scansione, le esecuzioni, l'orologio o la mappa
  // (F4-PERF-3).
  (Set<int>, String) _prefer = (const <int>{}, '');
  (SourceGraph, ProjectRunOverlay, DateTime)? _preferFor;
  (Map<String, int>?, CodeMapRuns?) _marks = (null, null);
  (KnowledgeGraph, ProjectRunOverlay, SourceGraph)? _marksFor;

  /// The files of the last run (see [CodeMapBuilder.lastRunFiles]) and
  /// their key for the map's cache, the same while [source], [runs] and
  /// [now] are.
  (Set<int>, String) _lastRunFilesOf(
    SourceGraph source,
    ProjectRunOverlay runs,
    DateTime now,
  ) {
    final known = _preferFor;
    if (known != null &&
        identical(known.$1, source) &&
        identical(known.$2, runs) &&
        known.$3 == now) {
      return _prefer;
    }
    final files = CodeMapBuilder.lastRunFiles(source, runs, now: now);
    _preferFor = (source, runs, now);
    return _prefer = (files, (files.toList()..sort()).join(','));
  }

  /// La mappa del codice: il vicinato d'import del file aperto, letto dai
  /// sorgenti del progetto ([projectSourceGraphProvider]) a profondità 1 o
  /// 2, o, senza file aperto, i file più collegati; sopra, a destra, la
  /// profondità, il «+N» dei file lasciati fuori e ⤢, il grafo del codice a
  /// tutto schermo, che anche «+N» apre (spec F3 §2.4). Senza archi
  /// d'import (un progetto non Dart) o senza sorgenti leggibili resta la
  /// scansione di `lib/`, con il solo ⤢. Il badge di graphify non sta più
  /// qui: la mappa non lo usa.
  ///
  /// I file che gli agenti hanno scritto portano l'anello e il badge, come
  /// nel grafo del codice, se «Esecuzioni sui file» è acceso; sopra, «◯
  /// scritto da un agente» elenca le esecuzioni del progetto. Senza file
  /// aperto, i file dell'ultima esecuzione, se è finita nelle ultime 24
  /// ore, entrano per primi nella panoramica (F4 spec §5.2).
  Widget _constellation() {
    final scan = ref.watch(projectSourceGraphProvider(project.path));
    final scope = GraphSettingsScope.code(project.path);
    final settings = ref.watch(graphViewSettingsProvider(scope));
    final source = scan.valueOrNull;
    // Prima lettura in corso: un riquadro vuoto per un attimo, invece della
    // mappa vecchia che cambia sotto gli occhi appena i sorgenti arrivano.
    // Le impostazioni prima del layout: la profondità salvata è la prima.
    if ((source == null && scan.isLoading) || !settings.hasValue) {
      return const SizedBox.expand();
    }
    void onNodeTap(GraphNode node) {
      if (node.type == NodeType.file && node.props['path'] != null) {
        setState(() => _selectedFile = node);
      }
    }

    // Le esecuzioni sui file: null finché la scansione non c'è; spente
    // con l'interruttore del grafo del codice. L'orologio delle 24 ore solo
    // dove qualcuno ha scritto.
    final overlay = source == null || !settings.requireValue.display.runs
        ? null
        : ref.watch(projectRunOverlayProvider(project.path));
    final runs = overlay == null || overlay.touchedFiles == 0 ? null : overlay;
    final now = runs == null
        ? null
        : ref.watch(runClockProvider).valueOrNull ?? DateTime.now();

    /// The marks of [graph]'s files and the row over the map that says
    /// what they mean; nothing without a written file on the map.
    (Map<String, int>?, CodeMapRuns?) marksOn(KnowledgeGraph graph) {
      if (runs == null || source == null) return (null, null);
      final known = _marksFor;
      if (known != null &&
          identical(known.$1, graph) &&
          identical(known.$2, runs) &&
          identical(known.$3, source)) {
        return _marks;
      }
      _marksFor = (graph, runs, source);
      final marks = CodeMapBuilder.marksOf(graph, source, runs);
      if (marks.isEmpty) return _marks = (null, null);
      return _marks = (
        marks,
        CodeMapRuns(
          files: marks.length,
          tones: {for (final m in marks.values) RunTone.values[m - 1]},
          // Le esecuzioni del progetto, contate solo al tocco: un file
          // segnato ne ha almeno una.
          onTap: () {
            final ids = runs.ofFiles([
              for (var f = 0; f < source.fileCount; f++) f,
            ])?.runIds;
            if (ids == null) return;
            showRunsSheet(
              context,
              title: 'ESECUZIONI CHE HANNO SCRITTO IN ${project.name}',
              runIds: ids,
            );
          },
        ),
      );
    }

    if (source == null || source.arcCount == 0) {
      final graph = ref.watch(projectGraphProvider(project.path));
      final (marks, marked) = marksOn(graph);
      return Stack(
        children: [
          Positioned.fill(
            child: GraphConstellation(
              graph: graph,
              selectedNodeId: _selectedFile?.id,
              onNodeTap: onNodeTap,
              viewInsets: const EdgeInsets.only(top: CodeMapOverlay.inset),
              marks: marks,
            ),
          ),
          Positioned(
            top: CodeMapOverlay.margin,
            left: CodeMapOverlay.margin,
            right: CodeMapOverlay.margin,
            child: CodeMapOverlay(
              depth: null,
              hidden: 0,
              onExpand: _openCodeGraph,
              runs: marked,
            ),
          ),
        ],
      );
    }
    final depth = settings.requireValue.codeMapDepth;
    final selectedPath = _selectedFile?.props['path'];
    final (
      prefer,
      preferKey,
    ) = selectedPath == null && runs != null && now != null
        ? _lastRunFilesOf(source, runs, now)
        : (const <int>{}, '');
    final key = (source.fingerprint, selectedPath, depth, preferKey);
    final map = key == _codeMapKey && _codeMap != null
        ? _codeMap!
        : CodeMapBuilder.build(
            source,
            projectPath: project.path,
            name: project.name,
            selectedPath: selectedPath,
            depth: depth,
            prefer: prefer,
          );
    _codeMap = map;
    _codeMapKey = key;
    final (marks, marked) = marksOn(map.graph);
    return Stack(
      children: [
        Positioned.fill(
          child: GraphConstellation(
            graph: map.graph,
            selectedNodeId: _selectedFile?.id,
            onNodeTap: onNodeTap,
            viewInsets: const EdgeInsets.only(top: CodeMapOverlay.inset),
            marks: marks,
          ),
        ),
        Positioned(
          top: CodeMapOverlay.margin,
          left: CodeMapOverlay.margin,
          right: CodeMapOverlay.margin,
          child: CodeMapOverlay(
            runs: marked,
            depth: depth,
            hidden: map.hidden,
            onDepth: map.focused
                ? (d) {
                    // Le impostazioni di adesso, non quelle della build: un
                    // altro pannello può averle cambiate nel frattempo.
                    final settings = ref.read(graphViewSettingsProvider(scope));
                    final latest = settings.valueOrNull;
                    if (latest == null) return;
                    ref
                        .read(graphViewSettingsProvider(scope).notifier)
                        .change(latest.copyWith(codeMapDepth: d));
                  }
                : null,
            onExpand: _openCodeGraph,
          ),
        ),
      ],
    );
  }

  /// ⤢ (and «+N»): the project's code graph, full screen, on the open file
  /// if there is one: its Vicinato, at the depth of the map's «1|2». «Apri
  /// nell'editor» there comes back here with the file it chose, open in
  /// the code panel.
  Future<void> _openCodeGraph({bool impact = false}) async {
    final depth = ref
        .read(graphViewSettingsProvider(GraphSettingsScope.code(project.path)))
        .valueOrNull
        ?.codeMapDepth;
    final path = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CodeGraphScreen(
          projectPath: project.path,
          projectName: project.name,
          focusPath: _selectedFile?.props['path'],
          depth: depth,
          impact: impact,
        ),
      ),
    );
    if (path == null || !mounted) return;
    setState(() => _selectedFile = CodeMapBuilder.fileNode(project.path, path));
  }

  Widget _codeEditor() {
    final node = _selectedFile;
    if (node == null) return const SizedBox.shrink();
    // I chip dell'intestazione (F4 §5.3): chi l'ha scritto, chi lo usa.
    final root = project.path;
    final path = node.props['path'] ?? '';
    final relative = path.startsWith('$root/')
        ? path.substring(root.length + 1)
        : null;
    return _CodeEditor(
      key: ValueKey(node.id),
      node: node,
      shownPath: relative,
      chips: relative == null
          ? null
          : (dirty) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                RunHistoryChip(projectPath: root, relativePath: relative),
                ImpactChip(
                  projectPath: root,
                  relativePath: relative,
                  dirty: dirty,
                  onOpen: () => _openCodeGraph(impact: true),
                ),
              ],
            ),
      onEditWithAi: () => setState(() => _selectedFile = null),
      // La mappa e il grafo del codice rileggono i sorgenti dopo una pausa:
      // prima restavano a quelli di prima fino al ritorno alla finestra.
      onSaved: (path) => ref.read(sourceChangesProvider).wroteFile(path),
    );
  }

  /// The floating windows for any popped-out panels, each where the user
  /// last left it (or cascaded, the first time).
  /// Every panel that can float or be pinned as a tile: its title, icon,
  /// first size and content.
  Map<String, (String, IconData, Size, Widget Function())>
  _panelSpecs() => <String, (String, IconData, Size, Widget Function())>{
    for (final c in _custom)
      c.id: (
        c.title,
        _customIcon(c.kind),
        const Size(420, 360),
        () => CustomPanelView(
          panel: c,
          projectPath: project.path,
          onOpenFile: _openInCode,
          onButton: _panelButton,
          available: _panelActions,
        ),
      ),
    _pChats: (
      _title(_pChats),
      Icons.forum_outlined,
      const Size(280, 520),
      () => const ChatSessionsSidebar(
        lockScope: true,
        panelWidth: double.infinity,
      ),
    ),
    _pFiles: (
      _title(_pFiles),
      AppIcons.fileImage,
      const Size(460, 480),
      _filesPanel,
    ),
    _pSourceMap: (
      _title(_pSourceMap),
      Icons.hub_outlined,
      const Size(460, 380),
      _constellation,
    ),
    _pGit: (
      _title(_pGit),
      Icons.commit,
      const Size(420, 420),
      () => SingleChildScrollView(child: _compactGit()),
    ),
    _pAgents: (
      _title(_pAgents),
      Icons.smart_toy_outlined,
      const Size(420, 460),
      () => BackgroundAgentsPanel(projectPath: project.path),
    ),
    _pAgentRun: (
      _title(_pAgentRun),
      Icons.visibility_outlined,
      _agentRunSize,
      () => ProjectAgentRunPanel(
        projectPath: project.path,
        taskId: _agentTask,
        onSelect: (id) => setState(() => _agentTask = id),
      ),
    ),
    _pCraft: (
      _title(_pCraft),
      AppIcons.craftApps,
      const Size(440, 480),
      // La barra della selezione è il piede della finestra: resta a vista
      // mentre la lista scorre, e sale solo con almeno un file spuntato.
      () => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Il pannello qui sotto ha già spunte e barra: la card no.
                  ProjectCraftCard(
                    projectPath: project.path,
                    selectable: false,
                  ),
                  const SizedBox(height: 12),
                  ProjectCraftPanel(
                    projectPath: project.path,
                    showSelectionBar: false,
                  ),
                ],
              ),
            ),
          ),
          CraftSelectionBar(projectPath: project.path, docked: true),
        ],
      ),
    ),
    _pKit: (
      _title(_pKit),
      AppIcons.palette,
      const Size(420, 260),
      () => Padding(
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: ProjectKitContent(
            projectPath: project.path,
            onOpen: _float,
            onReapply: _applyKit,
          ),
        ),
      ),
    ),
    _pDescription: (
      _title(_pDescription),
      AppIcons.fileText,
      const Size(460, 360),
      () => ProjectDescriptionPanel(
        projectPath: project.path,
        dirty: _unsaved[_pDescription],
        // The subtitle under the name reads the same description, and so
        // does the Kit card.
        // A save may finish after the panel and the page have gone (a logo
        // import does, and still calls this): a disposed screen has
        // nothing to forget.
        onSaved: () {
          if (!mounted) return;
          setState(() => _descriptionCache = null);
          _kitChanged();
        },
      ),
    ),
    _pIdentity: (
      _title(_pIdentity),
      AppIcons.identity,
      const Size(500, 660),
      // The header and the Kit card watch the same provider, so a save
      // shows at once; the subtitle's cache is the only thing left to
      // forget.
      () => ProjectBrandPanel(
        projectPath: project.path,
        tab: _brandTab,
        dirty: _unsaved[_pIdentity],
        onApply: _applyKit,
        // A save may finish after the panel and the page have gone (a logo
        // import does, and still calls this): a disposed screen has
        // nothing to forget.
        onSaved: () {
          if (!mounted) return;
          setState(() => _descriptionCache = null);
          _kitChanged();
        },
      ),
    ),
    _pSettings: (
      _title(_pSettings),
      AppIcons.settings,
      const Size(460, 560),
      () => ProjectSettingsPanel(
        projectPath: project.path,
        dirty: _unsaved[_pSettings],
        onSaved: _settingsChanged,
        // Read from the manifests on disk each time the panel is built, so
        // a port saved a moment ago (here or in another project) counts.
        claimedPorts: portsClaimedByOthers(
          projectDirs: [
            for (final p
                in ref.read(workspaceProjectsProvider).valueOrNull ??
                    const <WorkspaceProject>[])
              p.path,
          ],
          ownDir: project.path,
        ),
      ),
    ),
    _pRules: (
      _title(_pRules),
      AppIcons.rules,
      const Size(460, 480),
      () => ProjectRulesPanel(
        projectPath: project.path,
        dirty: _unsaved[_pRules],
        onSaved: _kitChanged,
      ),
    ),
    _pEngine: (
      _title(_pEngine),
      AppIcons.engine,
      const Size(480, 640),
      () => ProjectEnginePanel(
        projectPath: project.path,
        dirty: _unsaved[_pEngine],
        onOpenEnv: () => _float(_pEnv),
      ),
    ),
    _pSandbox: (
      _title(_pSandbox),
      AppIcons.shieldCheck,
      const Size(460, 340),
      () => ProjectSandboxPanel(projectPath: project.path),
    ),
    _pDatabase: (
      _title(_pDatabase),
      AppIcons.database,
      const Size(520, 600),
      () => ProjectDatabasePanel(projectPath: project.path),
    ),
    _pEnv: (
      _title(_pEnv),
      AppIcons.key,
      const Size(460, 520),
      () => ProjectEnvPanel(projectPath: project.path, dirty: _unsaved[_pEnv]),
    ),
    _pMemory: (
      _title(_pMemory),
      AppIcons.brain,
      const Size(460, 480),
      () => Consumer(
        builder: (context, ref, _) => ProjectMemoryPanel(
          projectPath: project.path,
          dirty: _unsaved[_pMemory],
          proposalsToken: ref.watch(proposalReloadTokenProvider(project.path)),
          onTidy: () async {
            ref
                .read(backgroundAgentQueueProvider.notifier)
                .enqueue(
                  memoryTidyPrompt,
                  projectPath: project.path,
                  planMode: true,
                );
          },
        ),
      ),
    ),
    _pSkills: (
      _title(_pSkills),
      AppIcons.automation,
      const Size(460, 480),
      () => ProjectSkillsPanel(
        projectPath: project.path,
        dirty: _unsaved[_pSkills],
        onSaved: _kitChanged,
      ),
    ),
    _pSubagents: (
      _title(_pSubagents),
      AppIcons.agents,
      const Size(480, 620),
      () => ProjectAgentsPanel(
        projectPath: project.path,
        dirty: _unsaved[_pSubagents],
      ),
    ),
    _pThreads: (
      _title(_pThreads),
      AppIcons.threads,
      const Size(480, 620),
      () => ProjectThreadsPanel(projectPath: project.path),
    ),
    _pSources: (
      _title(_pSources),
      AppIcons.sources,
      const Size(480, 520),
      () => ProjectSourcesPanel(projectPath: project.path),
    ),
    _pEmulator: (
      _title(_pEmulator),
      AppIcons.smartphone,
      const Size(420, 760),
      () => const Padding(padding: EdgeInsets.all(8), child: EmulatorScreen()),
    ),
    _pPlan: (
      _title(_pPlan),
      AppIcons.plan,
      const Size(480, 540),
      () => Padding(
        padding: const EdgeInsets.all(8),
        child: ProjectPlanPanel(
          projectPath: project.path,
          runningStep: _runningStep,
          // _runPlanStep starts nothing while the chat is busy: say it
          // with the buttons, not with a click that does nothing.
          chatBusy: ref.watch(
            aiChatControllerProvider.select((s) => s.isLoading),
          ),
          onRunStep: _runPlanStep,
          onRunNext: _runNextPlanSteps,
          onSaved: _kitChanged,
          dirty: _unsaved[_pPlan],
        ),
      ),
    ),
  };

  static IconData _customIcon(CustomPanelKind k) => switch (k) {
    CustomPanelKind.note => Icons.sticky_note_2_outlined,
    CustomPanelKind.document => Icons.description_outlined,
    CustomPanelKind.folder => Icons.folder_outlined,
    CustomPanelKind.html => Icons.dashboard_customize_outlined,
    CustomPanelKind.web => Icons.public,
    CustomPanelKind.list => Icons.checklist,
    CustomPanelKind.buttons => Icons.smart_button_outlined,
    CustomPanelKind.widget => Icons.widgets_outlined,
  };

  /// The project commands a buttons panel can use here.
  Set<PanelButtonAction> get _panelActions => {
    PanelButtonAction.ask,
    if (ProjectRunner.canRun(project.path)) PanelButtonAction.run,
    if (ProjectRunner.buildCommandFor(project.path) != null)
      PanelButtonAction.build,
    if (ProjectRunner.testCommandFor(project.path) != null)
      PanelButtonAction.test,
  };

  /// A button of a person's panel: the command as the title bar's, or the
  /// phrase to the chat, in the chat's mode.
  void _panelButton(PanelButton b) {
    switch (b.action) {
      case PanelButtonAction.run:
        _run();
      case PanelButtonAction.build:
        _startCmd(ProjectRunner.buildCommandFor(project.path));
      case PanelButtonAction.test:
        _startCmd(ProjectRunner.testCommandFor(project.path));
      case PanelButtonAction.ask:
        unawaited(
          ref.read(aiChatControllerProvider.notifier).sendComposed(b.text),
        );
    }
  }

  /// A file picked in a panel: in the code column on the wide page, else in
  /// the system's app.
  void _openInCode(String path) {
    if (_isWide && _railOpen && p.isWithin(project.path, path)) {
      setState(
        () => _selectedFile = CodeMapBuilder.fileNode(project.path, path),
      );
      return;
    }
    openWithSystem(path);
  }

  List<Widget> _floatingPanels() {
    final specs = _panelSpecs();
    final bounds = MediaQuery.sizeOf(context);
    final panels = <Widget>[];
    var i = 0;
    for (final id in _floating) {
      final spec = specs[id];
      if (spec == null) continue;
      final (title, icon, defaultSize, build) = spec;
      final saved = _layout.floating[id];
      final size = saved?.size ?? defaultSize;
      final offset = saved == null
          // An agent opens on the right: beside the conversations it was
          // picked from, not over them.
          ? (id == _pAgentRun || id == _pAgents
                ? clampToBounds(
                    Offset(bounds.width - size.width - 24, 90),
                    size,
                    bounds,
                  )
                : Offset(120.0 + i * 36, 90.0 + i * 36))
          : clampToBounds(saved.offset, size, bounds);
      i++;
      panels.add(
        FloatingPanel(
          key: ValueKey('floating-$id'),
          title: title,
          icon: icon,
          initialOffset: offset,
          initialSize: size,
          onGeometryChanged: (o, s) =>
              _remember(_layout.withFloating(id, PanelGeometry(o, s))),
          // A panel with an editor asks first (see [_canClose]); the others
          // go at once.
          canClose: _guarded.contains(id) ? () => _canClose(id) : null,
          // On the wide page a panel without a place in the rail can be
          // pinned as a tile, content and all: nothing to ask first.
          onPin: _pinsAsTile(id) ? () => _pin(id, size) : null,
          pinTooltip: _t.pdTilePin,
          // On the tiled page there is no rail: a rail panel goes back
          // into the page as a tile.
          onDock: _railPanels.contains(id) && _pinsAsTile(id)
              ? () => _pin(id, size)
              : () => setState(() {
                  _floating.remove(id);
                  _unsaved[id]?.value = false;
                  _remember(_layout.withoutFloating(id));
                }),
          onClose: () => _close(id),
          child: KeyedSubtree(key: _keyFor(id), child: build()),
        ),
      );
    }
    return panels;
  }

  Widget _popOutButton(String id) => _iconAction(
    Icons.open_in_new,
    _t.pdFloat,
    HudTheme.accent.withValues(alpha: 0.8),
    () => _float(id),
  );

  /// True when the floating window of [id] offers the pin.
  bool _pinsAsTile(String id) => _isWide && _railOpen;

  /// The pin on a floating window: the panel goes into the first free spot
  /// of the page as a tile, else into the right half of the biggest tile;
  /// with no room even for that it keeps floating, and the page says so.
  void _pin(String id, Size size) => _placeTile(id, size);

  /// [id] pinned into the page as a tile: the first free spot, else the
  /// right half of the biggest tile. False, and the page says so, when there
  /// is no room even for that; it stays where it was.
  bool _placeTile(String id, Size size) {
    if (_tiles.contains(id)) return true;
    var next = _tiles.added(id, size);
    if (next.panel(id)?.pinned != true) {
      // A full page: the panel takes half of the biggest tile; the
      // assistant gives its room last, it is the page's main panel.
      int area(TiledPanel p) => (p.rect.w * p.rect.h).round();
      final biggest = [..._tiles.panels.where((p) => p.pinned)]
        ..sort(
          (a, b) => (a.id == _tChat) != (b.id == _tChat)
              ? (a.id == _tChat ? 1 : -1)
              : area(b).compareTo(area(a)),
        );
      // Along its longer side: a tall tile gives its bottom half, a wide
      // one its right half, so neither becomes a sliver.
      for (final p in biggest) {
        next = p.id != _tChat && p.rect.h > p.rect.w
            ? _tiles.splitDown(p.id, id)
            : _tiles.splitOff(p.id, id);
        if (!next.contains(id)) next = _tiles.splitOff(p.id, id);
        if (next.contains(id)) break;
      }
    }
    if (next.panel(id)?.pinned != true) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(_t.pdTileNoRoom)));
      return false;
    }
    setState(() {
      _floating.remove(id);
      _closed.remove(id);
      _remember(_layout.withoutFloating(id).withoutClosed(id));
      _saveTiles(next);
    });
    return true;
  }

  /// Which face the Brand panel shows: the page turns it when it opens the
  /// panel for one of them (the old «Hub del brand» is its files).
  final ValueNotifier<BrandTab> _brandTab = ValueNotifier(BrandTab.identity);

  /// The Brand panel, on [tab].
  void _openBrand(BrandTab tab) {
    _brandTab.value = tab;
    _float(_pIdentity);
  }

  /// Pops a panel out and remembers it floats. Also reopens a closed one.
  /// A panel pinned as a tile is already on the page: nothing to do.
  void _float(String id) => id == _pBrand
      ? _openBrand(BrandTab.files)
      : setState(() {
          if (_tiles.contains(id)) return;
          _floating.add(id);
          _closed.remove(id);
          _remember(_layout.withFloating(id));
        });

  /// Closes panel [id] the way its «Chiudi» does: a panel with unsaved edits
  /// is asked first, and stays if the user keeps it.
  Future<void> _closeGuarded(String id) async {
    if (_guarded.contains(id) && !await _canClose(id)) return;
    if (!mounted || !_floating.contains(id)) return;
    _close(id);
  }

  /// Closes panel [id]: off the page and off the rail until the menu reopens
  /// it. Its unsaved edits, if any, were answered by [FloatingPanel.canClose].
  void _close(String id) => setState(() {
    _floating.remove(id);
    _closed.add(id);
    _unsaved[id]?.value = false;
    _remember(_layout.withClosed(id));
    if (_panelTitles.containsKey(id)) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        _t.pdTabClosed(_title(id)),
        TextDirection.ltr,
      );
    }
  });

  Widget _iconAction(
    IconData icon,
    String tooltip,
    Color color,
    VoidCallback onTap,
  ) {
    return IconButton(
      icon: Icon(icon, size: 15),
      tooltip: tooltip,
      color: color,
      onPressed: onTap,
      splashRadius: 14,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
    );
  }

  /// The first row of the page, which is also the window's title bar
  /// (spec 2026-11-06-app-title-bar-design.md): ☰ ← · the project · Vite,
  /// Avvia, Compila, Test, ⋯ · − □ ×, with the drag. Where the actions would
  /// squeeze the name, they go on a second line of the same bar.
  Widget _titleBar(bool wide, bool running) =>
      AppTitleBar(child: _header(wide, running));

  Widget _header(bool wide, bool running) {
    final contextShown = wide ? _railOpen : _drawerOpen;
    final identity = ref.watch(projectIdentityProvider(project.path));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      // Level with the first line: when the actions go to a second line of
      // the bar, ☰ ← and the icons on the right stay beside the name.
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The way home pops every route at once, which a PopScope does
          // not see: it asks through this.
          // The brand goes home through goToDashboard, which asks the
          // leave guards: _canLeave is among them (initState).
          const PageNavCluster(),
          SizedBox(
            height: 48,
            child: Center(
              child: ProjectLogo(
                projectPath: project.path,
                title: _projectTitle,
                identity: identity,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TitleWithActions(
              title: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageTitle(
                    child: Text(
                      _projectTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  Text(
                    _subtitle(identity),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              actions: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: _actionChildren(running),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // The app-wide emulator, visible from every project.
          const SizedBox(height: 48, child: Center(child: EmulatorChip())),
          // Toggle the project context so the assistant can fill the width.
          IconButton(
            tooltip: contextShown ? _t.pdHideContext : _t.pdShowContext,
            onPressed: _toggleContext,
            icon: Icon(
              contextShown
                  ? Icons.vertical_split
                  : Icons.vertical_split_outlined,
              color: contextShown
                  ? HudTheme.accentGlow
                  : Colors.white.withValues(alpha: 0.55),
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  /// The ⋯ icon, with a count of the panels open in their own windows: they
  /// are no longer invisible once they float. A badge, not a row, so the
  /// title bar and the rail keep their height.
  Widget _overflowIcon(int open) => Stack(
    clipBehavior: Clip.none,
    children: [
      const Icon(Icons.more_horiz, color: Colors.white70),
      if (open > 0)
        Positioned(
          right: -7,
          top: -5,
          child: Container(
            key: const ValueKey('openPanels.count'),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: HudTheme.accent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$open',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
    ],
  );

  /// Target, Avvia/Ferma, Compila, Test, ⚡ and ⋯, in the title bar.
  List<Widget> _actionChildren(bool running) {
    return [
      // Run target selector — a Flutter concept. Other toolchains show
      // their badge instead: one project, one honest identity.
      // A project of files says it once, under the name.
      if (_madeOfFiles && _kind == ProjectKind.generic)
        const SizedBox.shrink()
      else if (_kind != ProjectKind.flutter)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: HudTheme.accent.withValues(alpha: 0.4)),
          ),
          child: Text(
            // Lo stack quando è riconosciuto («Spring Boot (Maven)»), il
            // linguaggio altrimenti.
            ProjectRunner.stackOf(project.path)?.label ?? _kind.label,
            style: TextStyle(
              color: HudTheme.accent,
              fontFamily: 'monospace',
              fontSize: 11,
              letterSpacing: 1.2,
            ),
          ),
        )
      else
        SegmentedButton<RunTarget>(
          segments: [
            for (final t in _offeredTargets)
              ButtonSegment(
                value: t,
                icon: Icon(t.icon, size: 15),
                label: Text(t.label, style: const TextStyle(fontSize: 12)),
              ),
          ],
          selected: {_target},
          onSelectionChanged: running
              ? null
              : (s) => setState(() => _target = s.first),
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? HudTheme.background
                  : Colors.white70,
            ),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? HudTheme.accent
                  : Colors.transparent,
            ),
          ),
        ),
      if (_kind == ProjectKind.flutter && _target == RunTarget.android)
        AndroidDevicePicker(
          picked: _androidDevice,
          onPicked: (serial) => setState(() => _androidDevice = serial),
        ),
      if (running)
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: HudTheme.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: _stop,
          icon: const Icon(Icons.stop_rounded, size: 18),
          label: Text(context.l10n.pdStop),
        ),
      if (running)
        OpenServerButton(projectPath: project.path)
      else ...[
        if (_madeOfFiles && ProjectRunner.canRun(project.path))
          // Files are made in the chat and in the apps: what a video
          // project can run is one step of it, not its way in.
          OutlinedButton.icon(
            key: const ValueKey('project.render'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white70,
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _run,
            icon: const Icon(AppIcons.fileVideo, size: 15),
            label: Text(_t.pdRenderVideo, style: const TextStyle(fontSize: 12)),
          )
        else if (ProjectRunner.canRun(project.path))
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: HudTheme.ok,
              foregroundColor: HudTheme.background,
            ),
            onPressed: _run,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(_t.pdRun),
          ),
        // Toolchain actions in plain sight — the ⋯ menu keeps them too,
        // but Build/Test are daily drivers, not settings.
        if (!_madeOfFiles &&
            ProjectRunner.buildCommandFor(project.path) != null)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white70,
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () =>
                _startCmd(ProjectRunner.buildCommandFor(project.path)),
            icon: const Icon(Icons.construction_outlined, size: 15),
            label: Text(_t.pdBuild, style: TextStyle(fontSize: 12)),
          ),
        if (ProjectRunner.testCommandFor(project.path) != null)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white70,
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () =>
                _startCmd(ProjectRunner.testCommandFor(project.path)),
            icon: const Icon(Icons.fact_check_outlined, size: 15),
            label: Text(_t.pdTest, style: TextStyle(fontSize: 12)),
          ),
        // Fast launch: opens the already-built artifact (no rebuild). The
        // icon reflects the selected target so it's clear where it opens.
        if (_kind == ProjectKind.flutter)
          _FastLaunchButton(
            target: _target,
            available: ProjectRunner.canFastLaunch(project.path, _target),
            onPressed: _fastLaunch,
          ),
      ],
      // The menu is ≈840 px tall at 44 px rows: a shorter window scrolls,
      // and a desktop scrollbar shows only on a hover or a scroll. Kept
      // visible here (the menu takes the button's themes with it), it
      // says there is more; a menu that fits paints none. The menu is
      // always the dark [HudTheme.panel] while the app follows the
      // system's theme, so the thumb is not the theme's onSurface (black
      // at 10 % under the light one, ≈1.06:1): white at 50 %, ≈4.7:1.
      ScrollbarTheme(
        data: ScrollbarTheme.of(context).copyWith(
          thumbVisibility: const WidgetStatePropertyAll(true),
          thumbColor: WidgetStateProperty.resolveWith(
            (states) => Colors.white.withValues(
              alpha: states.contains(WidgetState.dragged)
                  ? 0.75
                  : states.contains(WidgetState.hovered)
                  ? 0.65
                  : 0.5,
            ),
          ),
        ),
        child: PopupMenuButton<String>(
          tooltip: _t.pdMore,
          color: HudTheme.panel,
          // Wider than the default 280 px cap: «Emulatore Android» and
          // «Compila il progetto» were cut. Each row also carries a line
          // of description under its label, so the menu gets a little wider.
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
          icon: _overflowIcon(_floating.where(_panelTitles.containsKey).length),
          onSelected: (value) {
            if (value.startsWith('reopen:')) {
              _float(value.substring('reopen:'.length));
              return;
            }
            if (value.startsWith('close:')) {
              _closeGuarded(value.substring('close:'.length));
              return;
            }
            if (value == 'createPanel') {
              _createPanel();
              return;
            }
            if (value == 'addPanel') {
              _openGallery();
              return;
            }
            if (CustomPanel.isCustomId(value)) {
              _showPanel(value, const Size(420, 360));
              return;
            }
            switch (value) {
              case 'folder':
                openWithSystem(project.path);
              case 'rename':
                unawaited(_rename());
              case 'clean':
                ref
                    .read(projectRunProvider(project.path).notifier)
                    .start(ProjectRunner.cleanCommand(project.path));
                setState(() => _consoleOpen = true);
              case 'build':
                _startCmd(ProjectRunner.buildCommandFor(project.path));
              case 'test':
                _startCmd(ProjectRunner.testCommandFor(project.path));
              case 'identity':
                _openBrand(BrandTab.identity);
              case 'description':
                _float(_pDescription);
              case 'rules':
                _float(_pRules);
              case 'plan':
                _float(_pPlan);
              case 'settings':
                _float(_pSettings);
              case 'env':
                _float(_pEnv);
              case 'engine':
                _float(_pEngine);
              case 'sandbox':
                _float(_pSandbox);
              case 'memory':
                _float(_pMemory);
              case 'skills':
                _float(_pSkills);
              case 'database':
                unawaited(openProjectDatabase(context, project.path));
              case 'subagents':
                _float(_pSubagents);
              case 'threads':
                _float(_pThreads);
              case 'sources':
                _float(_pSources);
              case 'emulator':
                _float(_pEmulator);
              case 'craft':
                _float(_pCraft);
              case 'brand':
                _openBrand(BrandTab.files);
            }
          },
          itemBuilder: (context) {
            return [
              // Le azioni sulla cartella e sugli strumenti del progetto.
              _menuItem(
                'folder',
                Icons.folder_open,
                _t.pdOpenFolder,
                _t.pdOpenFolderHint,
                _kMenuActionColor,
              ),
              if (canRenameProject(project.path))
                _menuItem(
                  'rename',
                  AppIcons.edit,
                  _t.prnTitle,
                  _t.prnHint,
                  _kMenuActionColor,
                ),
              // `flutter clean` is a Flutter command: offered elsewhere it
              // failed, or (dart) did something the user didn't ask for.
              if (ProjectRunner.canClean(project.path, _kind))
                _menuItem(
                  'clean',
                  Icons.cleaning_services,
                  _t.pdClean,
                  _t.pdCleanHint,
                  _kMenuActionColor,
                ),
              // Toolchain actions — shown only when the project's kind
              // actually has the command (asm has no tests, etc.).
              // For a project of files the render does it all.
              if (!_madeOfFiles &&
                  ProjectRunner.buildCommandFor(project.path) != null)
                _menuItem(
                  'build',
                  Icons.construction_outlined,
                  _t.pdBuildProject,
                  _t.pdBuildHint,
                  _kMenuActionColor,
                ),
              if (ProjectRunner.testCommandFor(project.path) != null)
                _menuItem(
                  'test',
                  Icons.fact_check_outlined,
                  _t.pdRunTests,
                  _t.pdRunTestsHint,
                  _kMenuActionColor,
                ),
              if (!_madeOfFiles)
                _menuItem(
                  'database',
                  AppIcons.database,
                  _t.pdDatabase,
                  _t.pdDatabaseHint,
                  _kMenuActionColor,
                ),
              const PopupMenuDivider(),
              // Every panel of the page, with a preview: the gallery
              // (spec 2026-12-16, «Esito della fase 3»).
              _menuItem(
                'addPanel',
                Icons.add_box_outlined,
                _t.pdAddPanel,
                _t.pdAddPanelHint,
                HudTheme.accentGlow,
              ),
              _menuItem(
                'createPanel',
                Icons.dashboard_customize_outlined,
                _t.pdCreatePanel,
                _t.pdCreatePanelHint,
                HudTheme.accentGlow,
              ),
              // The panels open in their own window, each closable from here.
              if (_floating.any(_panelTitles.containsKey)) ...[
                _menuTitle(_t.pdOpenTabsCaps, _t.pdOpenTabsHint, HudTheme.ok),
                for (final id in _floating.where(_panelTitles.containsKey))
                  _menuItem(
                    'close:$id',
                    Icons.close,
                    _t.pdCloseTab(_title(id)),
                    _t.pdCloseTabHint,
                    HudTheme.ok,
                  ),
              ],
              // The panels the user closed: each comes back from here.
              if (_closed.any(_panelTitles.containsKey)) ...[
                _menuTitle(
                  _t.pdClosedTabsCaps,
                  _t.pdClosedTabsHint,
                  HudTheme.indigo,
                ),
                for (final id in _closed.where(_panelTitles.containsKey))
                  _menuItem(
                    'reopen:$id',
                    Icons.undo,
                    _t.pdReopenTab(_title(id)),
                    _t.pdReopenHint,
                    HudTheme.indigo,
                  ),
              ],
            ];
          },
        ),
      ),
    ];
  }
}

/// The code panel's body: previews a file, allows manual editing + save, and
/// can hand the file to the assistant. Frame-less — it lives inside a docked
/// [HudPanel] or a [FloatingPanel], which supply the title bar and close.
class _CodeEditor extends StatefulWidget {
  final GraphNode node;
  final VoidCallback onEditWithAi;

  /// After a save, with the file's absolute path.
  final ValueChanged<String> onSaved;

  /// The header's chips beside the path, built for the editor's dirty
  /// state (F4 spec §5.3); null shows none.
  final Widget Function(bool dirty)? chips;

  /// The path the header shows (relative to the project, as the chips
  /// speak of it); null shows the file's own.
  final String? shownPath;

  const _CodeEditor({
    super.key,
    required this.node,
    required this.onEditWithAi,
    required this.onSaved,
    this.chips,
    this.shownPath,
  });

  @override
  State<_CodeEditor> createState() => _CodeEditorState();
}

class _CodeEditorState extends State<_CodeEditor> {
  final _controller = CodeEditorController();
  String? _error;
  bool _dirty = false;

  String get _path => widget.node.props['path'] ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_CodeEditor old) {
    super.didUpdateWidget(old);
    if (old.node.id != widget.node.id) {
      _dirty = false;
      _load();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _load() {
    // Lo stesso lettore del pannello dei file della chat: un binario o un
    // file enorme dicono «non si apre» invece di riempire l'editor di
    // caratteri illeggibili.
    _controller.language = languageOfPath(_path);
    switch (loadChatFile(_path)) {
      case ChatFileText(:final text):
        _controller.load(text);
        _error = null;
      case _:
        _controller.load('');
        _error = context.l10n.pdCannotOpen;
    }
    if (mounted) setState(() {});
  }

  void _save() {
    try {
      final file = File(_path);
      file.writeAsStringSync(_controller.text);
      widget.onSaved(file.absolute.path);
      setState(() => _dirty = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.pdSaved(widget.node.label))),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.pdSaveFailed('$e'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        // Ctrl+S: the reflex every editor hand has — saving must not require
        // hunting for a button.
        primaryActivator(LogicalKeyboardKey.keyS): () {
          if (_dirty) _save();
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Una riga sola (F4 §5.3): prima i chip, poi il contatore, il
          // percorso con quello che resta.
          _HeaderRow(
            height: widget.chips == null ? 14 : 20,
            path: Text(
              widget.shownPath ?? _path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: HudTheme.accent,
                fontFamily: 'monospace',
                fontSize: 10,
              ),
            ),
            chips: switch (widget.chips) {
              final chips? => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: chips(_dirty),
                ),
              ),
              null => null,
            },
            tail: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Live instrument readout: lines · chars, mono like the rest
                // of the HUD. ValueListenableBuilder so typing repaints only
                // this.
                Flexible(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (context, value, _) => Text(
                      '${'\n'.allMatches(value.text).length + 1} righe · '
                      '${value.text.length} car',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontFamily: 'monospace',
                        fontSize: 9,
                      ),
                    ),
                  ),
                ),
                if (_dirty)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: HudTheme.amber,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _error != null
                ? Center(
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  )
                : Container(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: HudTheme.accent.withValues(alpha: 0.14),
                      ),
                    ),
                    // L'editor da IDE condiviso: numeri di riga, colori,
                    // Ctrl+F, rientri, barra di stato.
                    child: CodeEditor(
                      controller: _controller,
                      fontSize: 12.5,
                      onChanged: (_) {
                        if (!_dirty) setState(() => _dirty = true);
                      },
                      onSave: () {
                        if (_dirty) _save();
                      },
                    ),
                  ),
          ),
          // Actions — a Wrap so they never overflow when the code column is
          // dragged narrow; they flow onto a second line instead.
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _dirty ? HudTheme.accent : Colors.white24,
                    foregroundColor: HudTheme.background,
                  ),
                  onPressed: (_dirty && _error == null) ? _save : null,
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: Text(context.l10n.pdSave),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: HudTheme.accentGlow,
                    side: BorderSide(
                      color: HudTheme.accent.withValues(alpha: 0.5),
                    ),
                  ),
                  onPressed: widget.onEditWithAi,
                  icon: const Icon(Icons.auto_awesome, size: 16),
                  label: Text(context.l10n.pdEditWithAi),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The code panel's header (F4 spec §5.3): the file's path, then the
/// chips, then the lines · chars readout, on one row whatever its width.
/// The chips keep their size (scrolling only past the row), the readout
/// keeps its own while there is room and is cut short after, and the path
/// takes what is left, cut short.
class _HeaderRow extends StatelessWidget {
  const _HeaderRow({
    required this.height,
    required this.path,
    required this.tail,
    this.chips,
  });

  final double height;
  final Widget path;
  final Widget? chips;
  final Widget tail;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: CustomMultiChildLayout(
      delegate: _HeaderLayout(),
      children: [
        LayoutId(id: _HeaderSlot.path, child: path),
        if (chips case final chips?)
          LayoutId(id: _HeaderSlot.chips, child: chips),
        LayoutId(id: _HeaderSlot.tail, child: tail),
      ],
    ),
  );
}

enum _HeaderSlot { path, chips, tail }

class _HeaderLayout extends MultiChildLayoutDelegate {
  /// Room the path keeps whatever the rest wants.
  static const _minPath = 40.0;

  /// Room the readout keeps: the dirty dot and its margin.
  static const _minTail = 14.0;

  @override
  void performLayout(Size size) {
    // Prima i chip (scorrono solo oltre la riga), poi il contatore (in
    // ellissi se non c'è posto), il percorso con quello che resta.
    var chips = Size.zero;
    if (hasChild(_HeaderSlot.chips)) {
      chips = layoutChild(
        _HeaderSlot.chips,
        BoxConstraints(
          maxWidth: math.max(0.0, size.width - _minPath),
          maxHeight: size.height,
        ),
      );
    }
    final tail = layoutChild(
      _HeaderSlot.tail,
      BoxConstraints(
        // Il pallino di «non salvato» resta sempre.
        maxWidth: math.max(_minTail, size.width - chips.width - _minPath),
        maxHeight: size.height,
      ),
    );
    final pathWidth = math.max(0.0, size.width - tail.width - chips.width);
    final path = layoutChild(
      _HeaderSlot.path,
      BoxConstraints(maxWidth: pathWidth, maxHeight: size.height),
    );
    positionChild(_HeaderSlot.path, Offset(0, (size.height - path.height) / 2));
    if (hasChild(_HeaderSlot.chips)) {
      positionChild(
        _HeaderSlot.chips,
        Offset(pathWidth, (size.height - chips.height) / 2),
      );
    }
    positionChild(
      _HeaderSlot.tail,
      Offset(size.width - tail.width, (size.height - tail.height) / 2),
    );
  }

  @override
  bool shouldRelayout(_HeaderLayout oldDelegate) => false;
}

/// Height of every row of the ⋯ menu, section titles included: one label
/// and one line of description each, on the same rhythm.
const double _kMenuRowHeight = 44;

/// The colour of the top toolchain actions (open, clean, build, test).
const Color _kMenuActionColor = HudTheme.ok;

/// A row of the ⋯ menu: an icon in a tinted tile, the label, and one line
/// of what the entry does.
PopupMenuItem<String> _menuItem(
  String value,
  IconData icon,
  String label,
  String description,
  Color accent, {
  bool open = false,
}) => PopupMenuItem<String>(
  value: value,
  height: _kMenuRowHeight,
  child: _MenuRow(icon, label, description, accent, open: open),
);

/// A section title in the ⋯ menu: a group's name with its one-line
/// description under it, not a choice (the item is disabled).
PopupMenuItem<String> _menuTitle(
  String title,
  String description,
  Color accent,
) => PopupMenuItem<String>(
  enabled: false,
  height: _kMenuRowHeight,
  child: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          // A dot, not a bar with rounded corners: the menu's paint tests
          // read a rounded rect as the scrollbar's thumb.
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Text(
            title,
            style: TextStyle(
              color: accent,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
          ),
        ],
      ),
      const SizedBox(height: 2),
      Text(
        description,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 11,
        ),
      ),
    ],
  ),
);

/// A menu row: the icon in a tinted tile, the label, and a line under it
/// telling what the entry does. The tile wears the section's colour.
class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  final Color accent;

  /// Il pannello della riga è già aperto in una sua finestra.
  final bool open;
  const _MenuRow(
    this.icon,
    this.label,
    this.description,
    this.accent, {
    this.open = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // A round tile, not a rounded square: the menu's paint tests read
        // a rounded rect as the scrollbar's thumb.
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.18),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 15, color: accent),
        ),
        const SizedBox(width: 10),
        // Flexible: a menu caps its width, and a long label overflowed it.
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                description,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        if (open) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: context.l10n.pdPanelOpen,
            child: Container(
              key: const ValueKey('menu.row.open'),
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: HudTheme.ok,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: HudTheme.ok.withValues(alpha: 0.6),
                    blurRadius: 6,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// IDE-style console dock: a slim toggle bar that expands/collapses the live
/// run log with a click. Auto-opens when a run starts.
class _ConsoleDock extends StatelessWidget {
  final bool open;
  final bool running;
  final bool hasOutput;
  final double height;

  /// Exit code of the last finished run (null while running / never run).
  final int? exitCode;

  /// L'esito misurato dell'ultima esecuzione: guida l'etichetta, invece di
  /// dedurla dal codice (che manca sia quando è andata bene sia quando il
  /// processo non è mai partito).
  final RunOutcome outcome;

  final VoidCallback onToggle;
  final VoidCallback onStop;
  final VoidCallback onClear;

  /// Called with the vertical drag delta while resizing (up = negative dy);
  /// the parent turns it into a new [height].
  final ValueChanged<double>? onResize;

  /// Sends the console log to the assistant to diagnose + fix the error.
  final VoidCallback? onResolve;
  final Widget child;

  const _ConsoleDock({
    required this.open,
    required this.running,
    required this.hasOutput,
    required this.height,
    required this.onToggle,
    required this.onStop,
    required this.onClear,
    required this.child,
    this.exitCode,
    this.outcome = RunOutcome.none,
    this.onResize,
    this.onResolve,
  });

  Color get _statusColor => switch (outcome) {
    RunOutcome.running => HudTheme.accent,
    RunOutcome.none => Colors.white24,
    RunOutcome.succeeded => HudTheme.ok,
    RunOutcome.failed || RunOutcome.unstartable => HudTheme.danger,
    // Fermare è una scelta, non un guasto: ambra, non rosso.
    RunOutcome.stopped => HudTheme.amber,
  };

  String get _statusLabel => switch (outcome) {
    RunOutcome.running => 'running',
    RunOutcome.none => 'idle',
    RunOutcome.succeeded => 'success',
    RunOutcome.failed => 'exit $exitCode',
    RunOutcome.stopped => 'stopped',
    RunOutcome.unstartable => 'not started',
  };

  bool get _wentWrong =>
      outcome == RunOutcome.failed || outcome == RunOutcome.unstartable;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: HudTheme.accent.withValues(alpha: 0.18)),
        ),
        color: HudTheme.panel.withValues(alpha: 0.55),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag the top edge to resize the console (only while it's open).
          if (open && onResize != null)
            MouseRegion(
              cursor: SystemMouseCursors.resizeRow,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) => onResize!(d.delta.dy),
                child: Container(
                  height: 10,
                  alignment: Alignment.center,
                  child: Container(
                    width: 40,
                    height: 3,
                    decoration: BoxDecoration(
                      color: HudTheme.accent.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    Icons.terminal,
                    size: 15,
                    color: HudTheme.accent.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    context.l10n.pdConsole,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _statusColor,
                      boxShadow: running
                          ? [
                              BoxShadow(
                                color: HudTheme.accent.withValues(alpha: 0.7),
                                blurRadius: 8,
                              ),
                            ]
                          : null,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _statusLabel,
                    style: TextStyle(
                      color: _statusColor.withValues(alpha: 0.9),
                      fontSize: 10,
                      fontWeight: _wentWrong
                          ? FontWeight.w700
                          : FontWeight.normal,
                    ),
                  ),
                  const Spacer(),
                  if (running)
                    _barAction(
                      Icons.stop_rounded,
                      context.l10n.pdStop,
                      HudTheme.danger,
                      onStop,
                    )
                  else if (hasOutput) ...[
                    if (onResolve != null)
                      _barAction(
                        Icons.auto_fix_high,
                        _wentWrong
                            ? context.l10n.pdFixWithAi
                            : context.l10n.pdAnalyzeWithAi,
                        _wentWrong ? HudTheme.danger : HudTheme.accentGlow,
                        onResolve!,
                      ),
                    _barAction(
                      Icons.clear_all,
                      context.l10n.pdClear,
                      Colors.white54,
                      onClear,
                    ),
                  ],
                  const SizedBox(width: 4),
                  Icon(
                    open ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
                    color: Colors.white54,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: open
                ? SizedBox(height: height, child: child)
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _barAction(
    IconData icon,
    String tooltip,
    Color color,
    VoidCallback onTap,
  ) {
    return IconButton(
      icon: Icon(icon, size: 18, color: color),
      tooltip: tooltip,
      onPressed: onTap,
      splashRadius: 16,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }
}

/// Fast-launch control: opens the already-built app for [target] with no
/// rebuild. Its icon identifies the environment; disabled (with a hint) when
/// nothing is built for that target yet.
class _FastLaunchButton extends StatelessWidget {
  final RunTarget target;
  final bool available;
  final VoidCallback onPressed;

  const _FastLaunchButton({
    required this.target,
    required this.available,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: available ? HudTheme.accentGlow : Colors.white38,
        side: BorderSide(
          color: (available ? HudTheme.accent : Colors.white24).withValues(
            alpha: 0.5,
          ),
        ),
      ),
      onPressed: available ? onPressed : null,
      icon: Icon(target.icon, size: 16),
      label: Text(context.l10n.pdFastLaunch),
    );
    return Tooltip(
      message: available
          ? context.l10n.pdFastLaunchTip(target.label)
          : context.l10n.pdNoBuildYet(target.label),
      child: button,
    );
  }
}

/// Live run log for a project. Streams the process output and auto-scrolls.
/// The header/controls live in the [_ConsoleDock] bar; this is just the log.
class _ConsoleLog extends ConsumerStatefulWidget {
  final String path;
  const _ConsoleLog({required this.path});

  @override
  ConsumerState<_ConsoleLog> createState() => _ConsoleLogState();
}

class _ConsoleLogState extends ConsumerState<_ConsoleLog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(projectRunProvider(widget.path));

    // Auto-scroll to the newest output.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.12)),
      ),
      child: run.output.isEmpty
          ? Center(
              child: Text(
                run.running ? context.l10n.pdStarting : context.l10n.pdPressRun,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
            )
          : SingleChildScrollView(
              controller: _scroll,
              child: SelectableText.rich(
                TextSpan(children: _colorize(run.output)),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
    );
  }

  /// Splits the console output into per-line spans coloured by severity:
  /// errors red, warnings amber, everything else the calm terminal green — so
  /// a failed build's error jumps out instead of hiding in a wall of text.
  static List<TextSpan> _colorize(String output) {
    const ok = Color(0xFFB6F0C4);
    const err = Color(0xFFFB7185);
    const warn = Color(0xFFFBBF24);
    final spans = <TextSpan>[];
    for (final line in output.split('\n')) {
      final l = line.toLowerCase();
      final color =
          l.contains('error') ||
              l.contains('exception') ||
              l.contains('exited with code') ||
              l.contains('failed') ||
              l.contains('fatal')
          ? err
          : (l.contains('warning') || l.contains('you should'))
          ? warn
          : ok;
      spans.add(
        TextSpan(
          text: '$line\n',
          style: TextStyle(color: color),
        ),
      );
    }
    return spans;
  }
}

/// A panel in a tile shorter than the height it opens at ([height]): the
/// panel keeps that height and the tile scrolls, instead of squeezing its
/// fields until they overflow. Taller tiles give it their own height.
class _TileRoom extends StatelessWidget {
  final double height;
  final Widget child;
  const _TileRoom({required this.height, required this.child});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxHeight >= height
        ? child
        : SingleChildScrollView(
            child: SizedBox(height: height, child: child),
          ),
  );
}
