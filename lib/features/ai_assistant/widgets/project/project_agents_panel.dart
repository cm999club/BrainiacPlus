import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/services/model_brand.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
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

  /// The ids of the assistants the project's top folder suggests, read
  /// when the list opens.
  Set<String> _recommended = const {};

  @override
  void initState() {
    super.initState();
    _agents = widget.service.list(widget.projectPath);
    _ignored = widget.service.ignoredFiles(widget.projectPath);
    _fields.addListener(_reportEdit);
  }

  @override
  void dispose() {
    _fields.removeListener(_reportEdit);
    for (final c in [_name, _role, _folders, _model, _prompt]) {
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

  void _openPlus() => setState(() {
    _plus = true;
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.inRoom)
            Padding(
              key: const ValueKey('agents.hint'),
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 6),
              child: Text(
                context.l10n.agentsHint,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            )
          else
            ProjectPanelHeader(
              icon: AppIcons.agents,
              title: context.l10n.agentsTitle,
              hint: context.l10n.agentsHint,
            ),
          Expanded(
            child: _editing != null
                ? _editor()
                : _plus
                ? _plusList()
                : _list(),
          ),
        ],
      ),
    );
  }

  /// The small grey words: [AppColors.textTertiary] on the app's black, and
  /// white at 0.6 on the room's panel, where the grey made 4,36:1.
  Color get _muted => widget.inRoom
      ? Colors.white.withValues(alpha: 0.6)
      : AppColors.textTertiary;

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _agents.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            context.l10n.agentsNone,
                            key: const ValueKey('agents.empty'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: widget.inRoom
                                  ? Colors.white.withValues(alpha: 0.72)
                                  : AppColors.textTertiary,
                            ),
                          ),
                        ),
                        _starterCard(
                          TextStyle(fontSize: 12, color: _muted),
                          context.l10n,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: _agents.length,
                  itemBuilder: (context, i) => _tile(_agents[i]),
                ),
        ),
        if (_ignored.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              context.l10n.agentsIgnored(_ignored.join(', ')),
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.systemOrange,
              ),
            ),
          ),
        if (widget.inRoom)
          const Divider(height: 1, thickness: 1, color: Color(0x14FFFFFF)),
        Padding(
          padding: widget.inRoom
              ? const EdgeInsets.fromLTRB(16, 8, 12, 12)
              : const EdgeInsets.all(12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('agents.plus'),
                onPressed: _openPlus,
                icon: const Icon(AppIcons.agents, size: 16),
                label: Text(context.l10n.agentsPlus),
              ),
              FilledButton.icon(
                key: const ValueKey('agents.new'),
                onPressed: () => _open(),
                icon: const Icon(Icons.add, size: 16),
                label: Text(context.l10n.agentsNew),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// «Assistenti Plus»: the ready-made members, the ones that fit the
  /// project marked, each with «Aggiungi» until its file is there.
  Widget _plusList() {
    final t = context.l10n;
    final muted = TextStyle(fontSize: 12, color: _muted);
    final failed = _failedFile;
    // A project of files finds its own crafts first.
    final content = _recommended.contains('controllo-finale');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            t.agentsPlusHint(ProjectAgentsService.maxTeam),
            key: const ValueKey('agents.plus.hint'),
            style: muted.copyWith(fontSize: 13, height: 1.35),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              _starterCard(muted, t),
              if (content) ..._contentRoles(muted, t),
              _section(t.agentsRolesSection),
              for (final r in [...kTeamRoles, ...kBuilderRoles])
                _roleTile(r, muted, t),
              _section(t.agentsLanguagesSection),
              for (final a in kPlusAssistants) _plusTile(a, muted, t),
              if (!content) ..._contentRoles(muted, t),
            ],
          ),
        ),
        if (failed != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              t.agentsPlusFailed(failed),
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.systemOrange,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('agents.plus.back'),
              onPressed: () => setState(() {
                _plus = false;
                _failedFile = null;
              }),
              child: Text(t.commonBack),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _contentRoles(TextStyle muted, AppLocalizations t) => [
    _section(t.agentsContentSection),
    for (final r in kContentRoles) _roleTile(r, muted, t),
  ];

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 2),
    child: Text(
      title.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        letterSpacing: 1.1,
        fontWeight: FontWeight.w700,
        color: _muted,
      ),
    ),
  );

  /// The starter team in one click, or a line saying it is already here.
  Widget _starterCard(TextStyle muted, AppLocalizations t) {
    final missing = widget.service.missingSquad(widget.projectPath);
    return Container(
      key: const ValueKey('agents.starter'),
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.brandIndigo.withValues(alpha: 0.16),
            AppColors.brandViolet.withValues(alpha: 0.06),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          const Icon(AppIcons.agents, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.agentsStarter,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  missing.isEmpty ? t.agentsStarterDone : t.agentsStarterHint,
                  style: muted,
                ),
                if (missing.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      missing.map((a) => a.name).join(' · '),
                      key: const ValueKey('agents.starter.names'),
                      style: muted.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ),
          if (missing.isNotEmpty) ...[
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('agents.starter.add'),
              onPressed: _addStarter,
              child: Text(t.agentsAddStarter),
            ),
          ],
        ],
      ),
    );
  }

  Widget _roleTile(TeamRole r, TextStyle muted, AppLocalizations t) {
    final added = _agents.any((x) => x.id == r.id);
    return ListTile(
      key: ValueKey('role-${r.id}'),
      dense: true,
      leading: SizedBox(
        width: 28,
        child: Center(child: Icon(roleIconOf(r.id), size: 20)),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (_recommended.contains(r.id)) ...[
            const SizedBox(width: 8),
            Text(
              t.agentsPlusRecommended,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.systemGreen,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        r.role,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: muted,
      ),
      trailing: added
          ? Text(t.agentsPlusAdded, style: muted)
          : TextButton(
              key: ValueKey('role-add-${r.id}'),
              onPressed: () => _addReady(r.toProjectAgent()),
              child: Text(t.agentsPlusAdd),
            ),
    );
  }

  Widget _plusTile(PlusAssistant a, TextStyle muted, AppLocalizations t) {
    final added = _agents.any((x) => x.id == a.id);
    final recommended = _recommended.contains(a.id);
    return ListTile(
      key: ValueKey('plus-${a.id}'),
      dense: true,
      leading: LogoTile(
        key: ValueKey('plus-logo-${a.id}'),
        asset: a.logo,
        label: a.language,
        size: 28,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (recommended) ...[
            const SizedBox(width: 8),
            Text(
              t.agentsPlusRecommended,
              key: ValueKey('plus-recommended-${a.id}'),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.systemGreen,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        a.role,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: muted,
      ),
      trailing: added
          ? Text(t.agentsPlusAdded, style: muted)
          : TextButton(
              key: ValueKey('plus-add-${a.id}'),
              onPressed: () => _addPlus(a),
              child: Text(t.agentsPlusAdd),
            ),
    );
  }

  Widget _tile(ProjectAgent a) {
    final muted = TextStyle(fontSize: 12, color: _muted);
    // An «Assistente Plus» keeps its language's logo while it is readable.
    final plus = a.readable ? plusAssistantFor(a.id) : null;
    return ListTile(
      dense: true,
      leading: plus != null
          ? LogoTile(
              key: ValueKey('agent-logo-${a.id}'),
              asset: plus.logo,
              label: plus.language,
              size: 28,
            )
          : Icon(
              !a.readable
                  ? AppIcons.warning
                  : teamRoleFor(a.id) != null
                  ? roleIconOf(a.id)
                  : AppIcons.agents,
              size: 18,
              color: a.readable ? null : AppColors.systemOrange,
            ),
      title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (a.role.isNotEmpty)
            Text(a.role, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (a.readable) _limitsLine(a, muted, context.l10n),
          for (final problem in a.problems)
            Text(
              problem,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.systemOrange,
              ),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('agent-edit-${a.id}'),
            icon: const Icon(Icons.edit_outlined, size: 16),
            tooltip: context.l10n.commonEdit,
            onPressed: () => _open(a),
          ),
          IconButton(
            key: ValueKey('agent-delete-${a.id}'),
            icon: const Icon(Icons.delete_outline, size: 16),
            tooltip: context.l10n.commonDelete,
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
        errorText: error,
        errorMaxLines: 3,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      );

  Widget _editor() {
    return ListenableBuilder(
      listenable: _fields,
      builder: (context, _) {
        final draft = _draft();
        String? problem(String prefix) {
          final found = [
            for (final p in draft.problems)
              if (p.startsWith(prefix)) p,
          ];
          return found.isEmpty ? null : found.join('\n');
        }

        final tools = _tools;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  TextField(
                    key: const ValueKey('agent-name'),
                    controller: _name,
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                    decoration: _decoration(
                      context.l10n.agentsName,
                      hint: context.l10n.agentsNameHint,
                      error: _nameError,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('agent-role'),
                    controller: _role,
                    decoration: _decoration(
                      context.l10n.agentsRole,
                      hint: context.l10n.agentsRoleHint,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('agent-folders'),
                    controller: _folders,
                    minLines: 2,
                    maxLines: 4,
                    decoration: _decoration(
                      context.l10n.agentsFolders,
                      hint: context.l10n.agentsFoldersHint,
                      error: problem('cartella'),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // Its own Material: the floating panel paints a coloured
                  // box between the tile and the page's, which would hide
                  // the tile's ink.
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      key: const ValueKey('agent-all-tools'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(context.l10n.agentsRunToolsTitle),
                      subtitle: Text(context.l10n.agentsRunToolsHint),
                      value: tools == null,
                      onChanged: (all) =>
                          setState(() => _tools = all ? null : <ToolType>{}),
                    ),
                  ),
                  if (tools != null)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final t in _offeredTools) _toolChip(t, tools),
                      ],
                    ),
                  if (tools != null && tools.contains(ToolType.run))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        context.l10n.agentsRunWarning,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.systemOrange,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('agent-model'),
                    controller: _model,
                    decoration: _decoration(
                      context.l10n.agentsModel,
                      hint: context.l10n.agentsModelHint,
                      error: problem('modello'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const ValueKey('agent-prompt'),
                    controller: _prompt,
                    minLines: 6,
                    maxLines: 14,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                    decoration: _decoration(
                      context.l10n.agentsPrompt,
                      hint: context.l10n.agentsPromptHint,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
            ProjectPanelSaveBar(
              dirty: hasUnsavedEdits,
              canSave: hasUnsavedEdits && draft.problems.isEmpty,
              justSaved: false,
              failedFile: _failedFile,
              onSave: _save,
              leading: TextButton(
                onPressed: _close,
                child: Text(context.l10n.commonCancel),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _toolChip(ToolType t, Set<ToolType> selected) {
    final name = AgentToolCall.nameOf(t);
    return FilterChip(
      key: ValueKey('agent-tool-$name'),
      label: Text(name, style: const TextStyle(fontSize: 12)),
      selected: selected.contains(t),
      // From the set as it is now, not as this chip was built with: two
      // taps before a rebuild must both count.
      onSelected: (on) => setState(() {
        final next = {...?_tools};
        on ? next.add(t) : next.remove(t);
        _tools = next;
      }),
    );
  }
}
