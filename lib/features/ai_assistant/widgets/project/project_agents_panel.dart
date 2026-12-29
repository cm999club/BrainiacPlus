import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/services/model_brand.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../../core/widgets/logo_tile.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../controllers/agent_renames_provider.dart';
import '../../controllers/project_agents_provider.dart';
import '../../models/agent_tool_call.dart';
import '../../models/plus_assistants.dart';
import '../../models/project_agent.dart';
import '../../models/team_roles.dart';
import '../agents/team_strip.dart' show roleIconOf;
import '../../services/project_agents_service.dart';
import 'panel_chrome.dart';
import 'unsaved_edits.dart';

/// The project's own team (`.brainiac/agents/<id>.md`, spec 2026-10-20):
/// the list with Modifica/Elimina, and an inline editor with one field per
/// line of the header — name, role, folders, tools, model — and the prompt.
/// The team planner of background tasks shares the work among them. What a field cannot hold (a folder outside the project, a model
/// that is an address) keeps «Salva» off and says why. Frame-less: lives
/// inside a docked or floating panel. The only writer of those files: after
/// a save or a delete it invalidates [projectAgentsProvider], so the office
/// of Workspace V.3D seats its workstations on the team as it is now; after
/// a rename it records it in [agentRenamesProvider], so a workstation can
/// follow.
class ProjectAgentsPanel extends ConsumerStatefulWidget {
  final String projectPath;
  final ProjectAgentsService service;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  /// Dentro un dialogo della stanza (Workspace V.3D), che ha già il titolo:
  /// niente testata propria (il dialogo dice «Sottoagenti di «X»»), la
  /// spiegazione coi rientri e il bianco del guscio, le parole piccole
  /// leggibili sul pannello (≥ 4,5:1) e «Nuovo sottoagente» nella riga in
  /// fondo, sotto il filo, come le azioni dei dialoghi.
  final bool inRoom;

  const ProjectAgentsPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectAgentsService(),
    this.dirty,
    this.inRoom = false,
  });

  @override
  ConsumerState<ProjectAgentsPanel> createState() => _ProjectAgentsPanelState();
}

/// The tools the editor offers as chips: what a background project run can
/// use. `schedule`, `projects`, `package` and `apps` need someone in front
/// of the screen, which a background run never has; a file that names them
/// keeps them (see [_ProjectAgentsPanelState._hiddenTools]).
const _offeredTools = [
  ToolType.readFile,
  ToolType.listDir,
  ToolType.codeMap,
  ToolType.grep,
  ToolType.editFile,
  ToolType.writeFile,
  ToolType.run,
  ToolType.verify,
  ToolType.search,
  ToolType.fetch,
  ToolType.status,
  ToolType.remember,
  ToolType.proposeUpdate,
  ToolType.generate,
  ToolType.images,
  ToolType.mcp,
];

class _ProjectAgentsPanelState extends ConsumerState<ProjectAgentsPanel>
    with ReportsUnsavedEdits<ProjectAgentsPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late List<ProjectAgent> _agents;

  /// Files in the folder that are not subagents (see
  /// [ProjectAgentsService.ignoredFiles]).
  late List<String> _ignored;

  /// Non-null while the editor is open: the id and name it opened (empty
  /// for «Nuovo sottoagente») and the fields as they were then.
  ({String id, String name, String signature})? _editing;

  final _name = TextEditingController();
  final _role = TextEditingController();
  final _folders = TextEditingController();
  final _model = TextEditingController();
  final _prompt = TextEditingController();

  /// Null: the run's tools. A set: only those (and `done`).
  Set<ToolType>? _tools;

  /// Tools the file names that the editor shows no chip for: kept as they
  /// are, so opening and saving never drops one.
  Set<ToolType> _hiddenTools = const {};

  late final Listenable _fields = Listenable.merge([
    _name,
    _role,
    _folders,
    _model,
    _prompt,
  ]);

  /// Why the name cannot be saved, when it cannot.
  String? _nameError;

  /// The file the last save could not write.
  String? _failedFile;

  bool _opening = false;

  /// True while the «Assistenti Plus» list is shown instead of the team.
  bool _plus = false;

  /// What is searched among the ready-made members.
  final _search = TextEditingController();

  /// The project's folders the editor offers with a click.
  List<String> _projectFolders = const [];

  /// The ids of the assistants the project's top folder suggests, read
  /// when the list opens.
  Set<String> _recommended = const {};

  @override
  void initState() {
    super.initState();
    _agents = widget.service.list(widget.projectPath);
    _ignored = widget.service.ignoredFiles(widget.projectPath);
    _fields.addListener(_reportEdit);
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _fields.removeListener(_reportEdit);
    for (final c in [_name, _role, _folders, _model, _prompt, _search]) {
      c.dispose();
    }
    super.dispose();
  }

  void _reportEdit() {
    if (!_opening) reportUnsavedEdits(hasUnsavedEdits);
  }

  /// The editor's fields in one string, to tell an edit from the opening.
  String _signature() => [
    _name.text,
    _role.text,
    _folders.text,
    _model.text,
    _prompt.text,
    _tools == null
        ? '*'
        : (_tools!.map(AgentToolCall.nameOf).toList()..sort()).join(','),
  ].join('\u0000');

  @override
  bool get hasUnsavedEdits {
    final opened = _editing;
    return opened != null && _signature() != opened.signature;
  }

  /// The subagent the fields describe, read back as the file would be: its
  /// problems are what the team would drop.
  ProjectAgent _draft() {
    final id = ProjectAgent.slugify(_name.text);
    final tools = _tools;
    final typed = ProjectAgent(
      id: id,
      name: _name.text.trim(),
      role: _role.text,
      folders: [
        for (final line in _folders.text.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ],
      tools: tools == null ? null : {...tools, ..._hiddenTools},
      model: _model.text.trim().isEmpty ? null : _model.text.trim(),
      prompt: _prompt.text,
    );
    return ProjectAgent.parse(id, typed.toMarkdown());
  }

  void _open([ProjectAgent? agent]) {
    _opening = true;
    _projectFolders = _topFolders();
    _name.text = agent?.name ?? '';
    _role.text = agent?.role ?? '';
    _folders.text = agent?.folders.join('\n') ?? '';
    _model.text = agent?.model ?? '';
    _prompt.text = agent?.prompt ?? '';
    final tools = agent?.tools;
    _tools = tools == null
        ? null
        : {
            for (final t in tools)
              if (_offeredTools.contains(t)) t,
          };
    _hiddenTools = tools == null
        ? const {}
        : {
            for (final t in tools)
              if (!_offeredTools.contains(t)) t,
          };
    _opening = false;
    setState(() {
      _editing = (
        id: agent?.id ?? '',
        name: agent?.name ?? '',
        signature: _signature(),
      );
      _nameError = null;
      _failedFile = null;
    });
  }

  void _close() => setState(() => _editing = null);

  /// The entries of the project's top folder, by name: what tells which
  /// assistants fit. Unreadable: none.
  Set<String> _topNames() {
    try {
      return {
        for (final e in Directory(
          widget.projectPath,
        ).listSync(followLinks: false))
          e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      };
    } catch (_) {
      return const {};
    }
  }

  /// The folders at the top of the project, without the hidden ones.
  List<String> _topFolders() {
    try {
      return [
        for (final e in Directory(
          widget.projectPath,
        ).listSync(followLinks: false))
          if (e is Directory)
            if (e.uri.pathSegments.lastWhere((s) => s.isNotEmpty)
                case final name when !name.startsWith('.'))
              name,
      ]..sort();
    } catch (_) {
      return const [];
    }
  }

  List<String> get _chosenFolders => [
    for (final line in _folders.text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  void _toggleFolder(String name, bool on) {
    final kept = [
      for (final f in _chosenFolders)
        if (f != name && f != '$name/') f,
      if (on) name,
    ];
    _folders.text = kept.join('\n');
  }

  void _openPlus() => setState(() {
    _plus = true;
    _search.clear();
    _failedFile = null;
    _recommended = {
      for (final a in widget.service.squadOf(widget.projectPath)) a.id,
      for (final a in recommendedPlusAssistants(_topNames())) a.id,
    };
  });

  /// Writes [assistant] as one of the project's subagents.
  void _addPlus(PlusAssistant assistant) =>
      _addReady(assistant.toProjectAgent());

  /// Writes a ready-made [agent] (a language assistant or a specialist).
  void _addReady(ProjectAgent agent) {
    final outcome = widget.service.save(widget.projectPath, agent);
    if (outcome != AgentSaveOutcome.saved) {
      setState(() => _failedFile = '.brainiac/agents/${agent.id}.md');
      return;
    }
    _failedFile = null;
    _written();
  }

  /// «Aggiungi la squadra»: every missing member of the project's squad in
  /// one go.
  void _addStarter() {
    final service = widget.service;
    final failed = service.addAll(
      widget.projectPath,
      service.missingSquad(widget.projectPath),
    );
    _failedFile = failed.firstOrNull;
    _written();
  }

  void _reload() => setState(() {
    _agents = widget.service.list(widget.projectPath);
    _ignored = widget.service.ignoredFiles(widget.projectPath);
  });

  /// After a write: the panel's list and what the office reads.
  void _written() {
    ref.invalidate(projectAgentsProvider(widget.projectPath));
    _reload();
  }

  void _save() {
    final opened = _editing;
    if (opened == null) return;
    final draft = _draft();
    if (draft.id.isEmpty) {
      setState(() => _nameError = context.l10n.agentsBadName);
      return;
    }
    if (draft.problems.isNotEmpty) return;
    // Another subagent's file: saving would overwrite it.
    if (draft.id != opened.id && _agents.any((a) => a.id == draft.id)) {
      setState(() => _nameError = context.l10n.agentsNameTaken(draft.id));
      return;
    }
    final outcome = widget.service.save(widget.projectPath, draft);
    if (outcome == AgentSaveOutcome.nameRefused) {
      setState(() => _nameError = context.l10n.agentsBadName);
      return;
    }
    if (outcome == AgentSaveOutcome.writeFailed) {
      setState(() => _failedFile = '.brainiac/agents/${draft.id}.md');
      return;
    }
    // A rename writes a new file: the old one must not linger as a second
    // subagent.
    if (opened.id.isNotEmpty && opened.id != draft.id) {
      final service = widget.service;
      final path = widget.projectPath;
      service.delete(path, opened.id);
      // Told to whoever follows renames (the office's workstations) only
      // when it was one: `delete` fails in silence, and two files are two
      // subagents, not a rename.
      if (service.read(path, opened.id) == null &&
          service.read(path, draft.id) != null) {
        ref
            .read(agentRenamesProvider.notifier)
            .record(
              AgentRename(
                path,
                opened.id,
                draft.id,
                draft.name,
                fromName: opened.name,
              ),
            );
      }
    }
    _editing = null;
    _written();
  }

  Future<void> _delete(ProjectAgent agent) async {
    final ok = await roomConfirm(
      context,
      title: context.l10n.agentsDeleteTitle(agent.name),
      body: context.l10n.agentsDeleteBody(agent.id),
      go: RoomAction(
        key: const ValueKey('agents.delete.confirm'),
        label: context.l10n.commonDelete,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (ok != true || !mounted) return;
    widget.service.delete(widget.projectPath, agent.id);
    // A rename to it is no longer one: nothing may follow it to a file
    // that is gone (only when the file really went).
    if (widget.service.read(widget.projectPath, agent.id) == null) {
      ref
          .read(agentRenamesProvider.notifier)
          .forget(widget.projectPath, agent.id);
    }
    _written();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _fields,
      builder: (context, child) {
        final unsaved = hasUnsavedEdits;
        reportUnsavedEdits(unsaved);
        return ProjectPanelSaveShortcut(
          enabled: unsaved && _draft().problems.isEmpty,
          onSave: _save,
          child: child!,
        );
      },
      child: GlassPane(
        child: _editing != null
            ? ListenableBuilder(
                listenable: _fields,
                builder: (context, _) => _editor(),
              )
            : _plus
            ? _plusList()
            : _list(),
      ),
    );
  }

  /// The top of every view: the panel's header, or the explanation alone
  /// inside the room's dialog, which has the title already.
  Widget _head() => widget.inRoom
      ? Padding(
          key: const ValueKey('agents.hint'),
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
          child: Text(
            context.l10n.agentsHint,
            style: TextStyle(color: GlassInk.soft, fontSize: 13, height: 1.35),
          ),
        )
      : ProjectPanelHeader(
          icon: AppIcons.agents,
          title: context.l10n.agentsTitle,
          hint: context.l10n.agentsHint,
        );

  /// One line of what a subagent may do: its folders, its tools, its model.
  static String _limits(ProjectAgent a, AppLocalizations t) {
    final tools = a.tools;
    return [
      a.folders.isEmpty
          ? t.agentsWholeProject
          : a.folders.map((f) => f == '.' ? './' : '$f/').join(', '),
      tools == null
          ? t.agentsRunTools
          : tools.isEmpty
          ? t.agentsNoTools
          : t.agentsTools(tools.length),
      if (a.model != null) a.model!,
    ].join(' · ');
  }

  /// [_limits] with the model's logo before the model, which ends the line.
  /// Orca reads the line as it was, without the logo.
  static Widget _limitsLine(
    ProjectAgent a,
    TextStyle style,
    AppLocalizations t,
  ) {
    final text = _limits(a, t);
    final model = a.model;
    final brand = modelBrandOf(model);
    if (model == null || brand == null) return Text(text, style: style);
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            TextSpan(text: text.substring(0, text.length - model.length)),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: ModelMark.brand(brand: brand, size: 14, gap: 4),
            ),
            TextSpan(text: model),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    final t = context.l10n;
    return ProjectPanelBody(
      key: const ValueKey('agents.view.team'),
      top: [
        _head(),
        if (_ignored.isNotEmpty)
          GlassNotice(text: t.agentsIgnored(_ignored.join(', '))),
      ],
      content: [
        if (_agents.isEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
            child: Text(
              t.agentsNone,
              key: const ValueKey('agents.empty'),
              textAlign: TextAlign.center,
              style: TextStyle(color: GlassInk.body, height: 1.5),
            ),
          ),
          _starterCard(),
        ],
        for (final a in _agents) _tile(a),
      ],
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.inRoom)
            const Divider(height: 1, thickness: 1, color: Color(0x14FFFFFF)),
          GlassBar(
            actions: [
              GlassButton(
                key: const ValueKey('agents.plus'),
                label: t.agentsPlus,
                icon: AppIcons.teamAdd,
                onPressed: _openPlus,
              ),
              GlassButton(
                key: const ValueKey('agents.new'),
                label: t.agentsNew,
                icon: AppIcons.add,
                primary: true,
                onPressed: _open,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// «Assistenti Plus»: the ready-made members, the ones that fit the
  /// project marked, each with «Aggiungi» until its file is there.
  Widget _plusList() {
    final t = context.l10n;
    final failed = _failedFile;
    final asked = _search.text.trim().toLowerCase();
    bool found(String name, String role) =>
        '$name $role'.toLowerCase().contains(asked);
    Widget? group(String title, Iterable<Widget> tiles) => tiles.isEmpty
        ? null
        : GlassSection(
            title: title,
            icon: AppIcons.agents,
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
            child: Column(children: tiles.toList()),
          );
    Iterable<Widget> roles(List<TeamRole> all) => [
      for (final r in all)
        if (found(r.name, r.role)) _roleTile(r),
    ];
    final contents = group(t.agentsContentSection, roles(kContentRoles));
    // A project of files finds its own crafts first.
    final content = _recommended.contains('controllo-finale');
    final groups = [
      if (content) ?contents,
      ?group(t.agentsRolesSection, roles([...kTeamRoles, ...kBuilderRoles])),
      ?group(t.agentsLanguagesSection, [
        for (final a in kPlusAssistants)
          if (found('${a.name} ${a.language}', a.role)) _plusTile(a),
      ]),
      if (!content) ?contents,
    ];
    return ProjectPanelBody(
      key: const ValueKey('agents.view.plus'),
      top: [
        _head(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            t.agentsPlusHint(ProjectAgentsService.maxTeam),
            key: const ValueKey('agents.plus.hint'),
            style: TextStyle(color: GlassInk.soft, fontSize: 13, height: 1.35),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: GlassSearch(
            controller: _search,
            hint: t.agentsSearch,
            clearLabel: t.panelClearSearch,
          ),
        ),
      ],
      content: [
        if (asked.isEmpty) _starterCard(),
        if (groups.isEmpty) Text(t.panelNoMatch),
        ...groups,
      ],
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (failed != null)
            GlassNotice(
              text: t.agentsPlusFailed(failed),
              color: GlassInk.danger,
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            ),
          GlassBar(
            actions: [
              GlassButton(
                key: const ValueKey('agents.plus.back'),
                label: t.commonBack,
                icon: AppIcons.arrowBack,
                onPressed: () => setState(() {
                  _plus = false;
                  _failedFile = null;
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The starter team in one click, or a line saying it is already here.
  Widget _starterCard() {
    final t = context.l10n;
    final missing = widget.service.missingSquad(widget.projectPath);
    return GlassSection(
      key: const ValueKey('agents.starter'),
      title: t.agentsStarter,
      icon: AppIcons.sparkles,
      tone: missing.isEmpty ? GlassInk.done : null,
      hint: missing.isEmpty ? t.agentsStarterDone : t.agentsStarterHint,
      child: missing.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  missing.map((a) => a.name).join(' · '),
                  key: const ValueKey('agents.starter.names'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                GlassButton(
                  key: const ValueKey('agents.starter.add'),
                  label: t.agentsAddStarter,
                  icon: AppIcons.add,
                  primary: true,
                  onPressed: _addStarter,
                ),
              ],
            ),
    );
  }

  Widget _roleTile(TeamRole r) => _readyTile(
    key: ValueKey('role-${r.id}'),
    addKey: ValueKey('role-add-${r.id}'),
    id: r.id,
    leading: Icon(roleIconOf(r.id), size: 22),
    name: r.name,
    role: r.role,
    onAdd: () => _addReady(r.toProjectAgent()),
  );

  Widget _plusTile(PlusAssistant a) => _readyTile(
    key: ValueKey('plus-${a.id}'),
    addKey: ValueKey('plus-add-${a.id}'),
    recommendedKey: ValueKey('plus-recommended-${a.id}'),
    id: a.id,
    leading: LogoTile(
      key: ValueKey('plus-logo-${a.id}'),
      asset: a.logo,
      label: a.language,
      size: 30,
    ),
    name: a.name,
    role: a.role,
    onAdd: () => _addPlus(a),
  );

  /// A ready-made member: who it is, what it does, and one big «Aggiungi».
  Widget _readyTile({
    required Key key,
    required Key addKey,
    Key? recommendedKey,
    required String id,
    required Widget leading,
    required String name,
    required String role,
    required VoidCallback onAdd,
  }) {
    final t = context.l10n;
    final added = _agents.any((x) => x.id == id);
    return GlassTile(
      key: key,
      leading: SizedBox(width: 32, child: Center(child: leading)),
      titleWidget: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          if (_recommended.contains(id))
            GlassPill(
              t.agentsPlusRecommended,
              key: recommendedKey,
              color: GlassInk.done,
            ),
        ],
      ),
      subtitle: role,
      body: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: added
            ? GlassPill(
                t.agentsPlusAdded,
                icon: AppIcons.check,
                color: GlassInk.done,
              )
            : GlassButton(
                key: addKey,
                label: t.agentsPlusAdd,
                icon: AppIcons.add,
                onPressed: onAdd,
              ),
      ),
    );
  }

  Widget _tile(ProjectAgent a) {
    final t = context.l10n;
    // An «Assistente Plus» keeps its language's logo while it is readable.
    final plus = a.readable ? plusAssistantFor(a.id) : null;
    return GlassTile(
      key: ValueKey('agent-${a.id}'),
      tone: a.readable && a.problems.isEmpty ? null : GlassInk.warn,
      onTap: () => _open(a),
      leading: plus != null
          ? LogoTile(
              key: ValueKey('agent-logo-${a.id}'),
              asset: plus.logo,
              label: plus.language,
              size: 32,
            )
          : null,
      icon: !a.readable
          ? AppIcons.warning
          : teamRoleFor(a.id) != null
          ? roleIconOf(a.id)
          : AppIcons.agents,
      title: a.name,
      subtitle: a.role.isEmpty ? null : a.role,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (a.readable)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _limitsLine(
                a,
                TextStyle(fontSize: 12, color: GlassInk.soft),
                t,
              ),
            ),
          for (final problem in a.problems)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                problem,
                style: const TextStyle(fontSize: 12, color: GlassInk.warn),
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('agent-edit-${a.id}'),
            icon: const Icon(AppIcons.edit, size: 17),
            tooltip: t.commonEdit,
            onPressed: () => _open(a),
          ),
          IconButton(
            key: ValueKey('agent-delete-${a.id}'),
            icon: const Icon(AppIcons.delete, size: 17),
            tooltip: t.commonDelete,
            onPressed: () => _delete(a),
          ),
        ],
      ),
    );
  }

  InputDecoration _decoration(String label, {String? hint, String? error}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        hintMaxLines: 3,
        errorText: error,
        errorMaxLines: 3,
      );

  Widget _editor() {
    final t = context.l10n;
    final draft = _draft();
    String? problem(String prefix) {
      final found = [
        for (final p in draft.problems)
          if (p.startsWith(prefix)) p,
      ];
      return found.isEmpty ? null : found.join('\n');
    }

    const gap = SizedBox(height: 12);
    final tools = _tools;
    final chosen = _chosenFolders;
    return ProjectPanelBody(
      key: const ValueKey('agents.view.editor'),
      top: [_head()],
      content: [
        GlassSection(
          title: t.agentsWho,
          icon: AppIcons.agents,
          child: Column(
            children: [
              TextField(
                key: const ValueKey('agent-name'),
                controller: _name,
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
                decoration: _decoration(
                  t.agentsName,
                  hint: t.agentsNameHint,
                  error: _nameError,
                ),
              ),
              gap,
              TextField(
                key: const ValueKey('agent-role'),
                controller: _role,
                decoration: _decoration(t.agentsRole, hint: t.agentsRoleHint),
              ),
              gap,
              TextField(
                key: const ValueKey('agent-prompt'),
                controller: _prompt,
                minLines: 5,
                maxLines: 14,
                style: const TextStyle(fontSize: 13.5, height: 1.45),
                decoration: _decoration(
                  t.agentsPrompt,
                  hint: t.agentsPromptHint,
                ),
              ),
            ],
          ),
        ),
        GlassSection(
          title: t.agentsWhere,
          icon: AppIcons.folder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_projectFolders.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final name in _projectFolders)
                      FilterChip(
                        key: ValueKey('agent-folder-$name'),
                        label: Text(name),
                        selected:
                            chosen.contains(name) || chosen.contains('$name/'),
                        onSelected: (on) => _toggleFolder(name, on),
                      ),
                  ],
                ),
                gap,
              ],
              TextField(
                key: const ValueKey('agent-folders'),
                controller: _folders,
                minLines: 2,
                maxLines: 4,
                decoration: _decoration(
                  t.agentsFolders,
                  hint: t.agentsFoldersHint,
                  error: problem('cartella'),
                ),
              ),
            ],
          ),
        ),
        GlassSection(
          title: t.agentsUses,
          icon: AppIcons.settings,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                key: const ValueKey('agent-all-tools'),
                contentPadding: EdgeInsets.zero,
                title: Text(t.agentsRunToolsTitle),
                subtitle: Text(t.agentsRunToolsHint),
                value: tools == null,
                onChanged: (all) =>
                    setState(() => _tools = all ? null : <ToolType>{}),
              ),
              if (tools != null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tool in _offeredTools) _toolChip(tool, tools),
                  ],
                ),
              if (tools != null && tools.contains(ToolType.run))
                GlassNotice(
                  text: t.agentsRunWarning,
                  margin: const EdgeInsets.only(top: 10),
                ),
              gap,
              TextField(
                key: const ValueKey('agent-model'),
                controller: _model,
                decoration: _decoration(
                  t.agentsModel,
                  hint: t.agentsModelHint,
                  error: problem('modello'),
                ),
              ),
            ],
          ),
        ),
      ],
      footer: ProjectPanelSaveBar(
        dirty: hasUnsavedEdits,
        canSave: hasUnsavedEdits && draft.problems.isEmpty,
        justSaved: false,
        failedFile: _failedFile,
        onSave: _save,
        leading: TextButton(onPressed: _close, child: Text(t.commonCancel)),
      ),
    );
  }

  /// What the tool does, in words; the file keeps [AgentToolCall.nameOf],
  /// which is the chip's tooltip.
  static String _toolWords(ToolType tool, AppLocalizations t) => switch (tool) {
    ToolType.readFile => t.agToolRead,
    ToolType.listDir => t.agToolList,
    ToolType.codeMap => t.agToolMap,
    ToolType.grep => t.agToolGrep,
    ToolType.editFile => t.agToolEdit,
    ToolType.writeFile => t.agToolWrite,
    ToolType.run => t.agToolRun,
    ToolType.verify => t.agToolVerify,
    ToolType.search => t.agToolSearch,
    ToolType.fetch => t.agToolFetch,
    ToolType.status => t.agToolStatus,
    ToolType.remember => t.agToolRemember,
    ToolType.proposeUpdate => t.agToolPropose,
    ToolType.generate => t.agToolGenerate,
    ToolType.images => t.agToolImages,
    ToolType.mcp => t.agToolMcp,
    _ => AgentToolCall.nameOf(tool),
  };

  Widget _toolChip(ToolType tool, Set<ToolType> selected) {
    final name = AgentToolCall.nameOf(tool);
    return FilterChip(
      key: ValueKey('agent-tool-$name'),
      label: Text(_toolWords(tool, context.l10n)),
      tooltip: name,
      selected: selected.contains(tool),
      // From the set as it is now, not as this chip was built with: two
      // taps before a rebuild must both count.
      onSelected: (on) => setState(() {
        final next = {...?_tools};
        on ? next.add(tool) : next.remove(tool);
        _tools = next;
      }),
    );
  }
}
