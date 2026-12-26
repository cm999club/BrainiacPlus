import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/graph/source_changes_provider.dart';
import '../../../../core/platform/panel_windows.dart';
import '../../../dashboard/widgets/detach_button.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/file_checkpoint.dart';

import '../../../../core/theme/colors.dart';
import '../../../../routes/app_routes.dart';
import '../../controllers/background_agents_provider.dart';
import '../../controllers/background_answers_provider.dart';
import '../../models/background_task.dart';
import '../../models/interaction.dart';
import '../../models/run_verdict.dart';
import '../../services/background_agent_queue.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../controllers/project_agents_provider.dart';
import '../../models/project_team.dart';
import '../project/project_agents_panel.dart';
import 'background_agents_layout.dart';
import 'project_agents_section.dart';
import 'team_strip.dart';

/// Apre il pannello degli agenti come foglio. Stava privata nella shell
/// (`_showAgentsPanel`): il corpo non prende nulla, solo l'apritore era
/// irraggiungibile, e la sidebar globale deve poterlo aprire da ogni
/// pagina. Stesso idioma di `ProjectRootsSheet.show`.
Future<void> showAgentsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => Container(
      height: MediaQuery.of(context).size.height * 0.6,
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0xF0101418)
            : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: const Material(
        type: MaterialType.transparency,
        child: BackgroundAgentsPanel(),
      ),
    ),
  );
}

/// A dockable panel listing background agent tasks — queued, running, and
/// finished — with per-task cancel / retry / dismiss actions. Reads the
/// [backgroundAgentQueueProvider] and updates live as the worker advances.
///
/// I compiti stanno sotto il loro progetto ([groupTasksByProject]), in righe
/// piene o in schede affiancate ([AgentsLayout], scelta ricordata). Aperto
/// da un progetto ([projectPath]), quel progetto viene primo e gli altri
/// partono chiusi.
class BackgroundAgentsPanel extends ConsumerStatefulWidget {
  /// Il progetto da cui si guarda, se c'è.
  final String? projectPath;
  const BackgroundAgentsPanel({super.key, this.projectPath});

  /// Sotto questa larghezza una scheda non ci sta in due: la griglia
  /// ripiega su una colonna sola.
  static const gridCellMinWidth = 240.0;

  @override
  ConsumerState<BackgroundAgentsPanel> createState() =>
      _BackgroundAgentsPanelState();

  static Widget _pill(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
}

/// Quali compiti mostra il pannello. «Da vedere»: quelli che aspettano
/// te, e i fermi o falliti, che aspettano una tua scelta (riprova, togli).
enum AgentsFilter { all, toReview, active, finished }

bool _passes(AgentsFilter f, BackgroundTask t) => switch (f) {
  AgentsFilter.all => true,
  AgentsFilter.toReview =>
    t.status == TaskStatus.needsInput ||
        t.status == TaskStatus.failed ||
        t.status == TaskStatus.interrupted ||
        (t.status == TaskStatus.completed && t.partsLeft > 0),
  AgentsFilter.active => t.isActive,
  AgentsFilter.finished =>
    (t.status == TaskStatus.completed && t.partsLeft == 0) ||
        t.status == TaskStatus.cancelled,
};

class _BackgroundAgentsPanelState extends ConsumerState<BackgroundAgentsPanel> {
  /// I gruppi chiusi o aperti a mano; gli altri seguono [_closedByDefault].
  final _toggled = <String, bool>{};

  AgentsFilter _filter = AgentsFilter.all;

  /// Per progetto, il membro della squadra di cui si vedono solo i compiti.
  final _member = <String, String>{};

  bool _closedByDefault(AgentTaskGroup g) {
    final focus = widget.projectPath?.trim() ?? '';
    if (focus.isEmpty) return false;
    return g.key != p.normalize(focus);
  }

  bool _isOpen(AgentTaskGroup g) => _toggled[g.key] ?? !_closedByDefault(g);

  /// I gruppi da mostrare: quelli del filtro, più il progetto aperto anche
  /// senza compiti, così la sua squadra si vede sempre.
  List<AgentTaskGroup> _groups(BackgroundQueueState state) {
    final tasks = [
      for (final t in state.tasks)
        if (_passes(_filter, t)) t,
    ];
    final groups = groupTasksByProject(tasks, focusProject: widget.projectPath);
    final focus = widget.projectPath?.trim() ?? '';
    if (focus.isNotEmpty && !groups.any((g) => g.key == p.normalize(focus))) {
      groups.insert(
        0,
        AgentTaskGroup(
          key: p.normalize(focus),
          label: p.basename(focus),
          tasks: const [],
        ),
      );
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(backgroundAgentQueueProvider);
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final layout = ref.watch(agentsLayoutProvider);
    final groups = _groups(state);
    final hasFocus = (widget.projectPath?.trim() ?? '').isNotEmpty;

    Widget tile(
      BackgroundTask task,
      List<TeamMember> team, {
      bool compact = false,
    }) => _BackgroundTaskTile(
      key: ValueKey('bg-task-${task.id}'),
      task: task,
      queue: queue,
      team: team,
      compact: compact,
      waitingForChat: state.waitingForChat && task.status == TaskStatus.running,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context, state.activeCount, layout),
        if (state.tasks.isNotEmpty) _filterBar(context, state, queue),
        const Divider(height: 1),
        Expanded(
          child: state.tasks.isEmpty && !hasFocus
              ? _empty(context)
              : LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth - 16;
                    final columns = layout == AgentsLayout.grid
                        ? (width / BackgroundAgentsPanel.gridCellMinWidth)
                              .floor()
                              .clamp(1, 6)
                        : 1;
                    final cellWidth = (width - (columns - 1) * 8) / columns;
                    return ListView(
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final g in groups) ...[
                          _groupHeader(
                            context,
                            g,
                            showActive: groups.length > 1,
                          ),
                          if (_isOpen(g))
                            _GroupBody(
                              key: ValueKey('bg-group-body-${g.key}'),
                              group: g,
                              chatHasGpu: state.waitingForChat,
                              allTasks: state.tasks,
                              selected: _member[g.key],
                              onSelect: (id) => setState(() {
                                if (id == null) {
                                  _member.remove(g.key);
                                } else {
                                  _member[g.key] = id;
                                }
                              }),
                              onManage: g.isNoProject
                                  ? null
                                  : () => _manageTeam(context, g),
                              builder: (team, tasks) => [
                                if (tasks.isEmpty && g.tasks.isNotEmpty)
                                  _noMatch(context),
                                if (layout == AgentsLayout.grid)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final t in tasks)
                                        SizedBox(
                                          width: cellWidth,
                                          child: tile(t, team, compact: true),
                                        ),
                                    ],
                                  )
                                else
                                  for (final (i, t) in tasks.indexed) ...[
                                    if (i > 0) const SizedBox(height: 6),
                                    tile(t, team),
                                  ],
                              ],
                            ),
                          const SizedBox(height: 10),
                        ],
                        if (groups.isEmpty) _noMatch(context),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// «Gestisci la squadra»: il pannello Sottoagenti, l'unico che scrive i
  /// file degli agenti, nel guscio dei dialoghi della stanza.
  Future<void> _manageTeam(BuildContext context, AgentTaskGroup g) async {
    final dirty = ValueNotifier(false);
    await showRoomDialog<void>(
      context,
      builder: (context) => RoomDialog(
        title: '${context.l10n.baTeam} · ${g.label}',
        size: RoomDialogSize.wide,
        maxHeight: 620,
        tight: true,
        dirty: dirty,
        discardMessage: context.l10n.acSubagentsDiscard,
        closeKey: const ValueKey('bg-team-close'),
        body: const [],
        panel: ProjectAgentsPanel(
          projectPath: g.key,
          dirty: dirty,
          inRoom: true,
        ),
      ),
    );
    dirty.dispose();
  }

  Widget _noMatch(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      context.l10n.baNoMatch,
      textAlign: TextAlign.center,
      style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
    ),
  );

  /// Tutti · Da vedere · Attivi · Finiti, coi conti; e «Togli i finiti».
  Widget _filterBar(
    BuildContext context,
    BackgroundQueueState state,
    BackgroundAgentQueue queue,
  ) {
    final t = context.l10n;
    int count(AgentsFilter f) => state.tasks.where((x) => _passes(f, x)).length;
    final finished = count(AgentsFilter.finished);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in AgentsFilter.values) ...[
                    _FilterChip(
                      key: ValueKey('bg-filter-${f.name}'),
                      label: t.baFilter(f.name),
                      count: count(f),
                      selected: _filter == f,
                      alert: f == AgentsFilter.toReview && count(f) > 0,
                      onTap: () => setState(() => _filter = f),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          if (finished > 0)
            IconButton(
              key: const ValueKey('bg-clear-finished'),
              icon: const Icon(AppIcons.clearFinished, size: 16),
              tooltip: t.baClearFinished,
              visualDensity: VisualDensity.compact,
              color: AppColors.textTertiary,
              onPressed: () {
                for (final x in [...state.tasks]) {
                  if (_passes(AgentsFilter.finished, x)) queue.dismiss(x.id);
                }
              },
            ),
        ],
      ),
    );
  }

  /// [showActive]: con un gruppo solo il conto degli attivi è già in testata.
  Widget _groupHeader(
    BuildContext context,
    AgentTaskGroup g, {
    required bool showActive,
  }) {
    final open = _isOpen(g);
    final l10n = context.l10n;
    final name = g.isNoProject ? l10n.baNoProject : g.label;
    return Tooltip(
      message: g.isNoProject ? name : g.key,
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        key: ValueKey('bg-group-${g.key}'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _toggled[g.key] = !open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              Icon(
                open ? Icons.expand_more : Icons.chevron_right,
                size: 18,
                color: AppColors.textTertiary,
                semanticLabel: open ? l10n.baCollapse : l10n.baExpand,
              ),
              const SizedBox(width: 2),
              Icon(
                g.isNoProject
                    ? Icons.chat_bubble_outline
                    : Icons.folder_outlined,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${g.tasks.length}',
                style: const TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 11.5,
                ),
              ),
              const Spacer(),
              if (g.waitingCount > 0) ...[
                Icon(
                  Icons.front_hand_outlined,
                  size: 13,
                  color: AppColors.systemOrange,
                  semanticLabel: l10n.baNeedsYou,
                ),
                const SizedBox(width: 6),
              ],
              if (showActive && g.activeCount > 0)
                BackgroundAgentsPanel._pill(
                  l10n.baActive(g.activeCount),
                  AppColors.systemPurple,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int active, AgentsLayout layout) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            const Icon(Icons.smart_toy_outlined, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                context.l10n.baTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const Spacer(),
            if (active > 0)
              BackgroundAgentsPanel._pill(
                context.l10n.baActive(active),
                AppColors.systemPurple,
              )
            else
              BackgroundAgentsPanel._pill(
                context.l10n.baStopped,
                AppColors.systemGray,
              ),
            const SizedBox(width: 4),
            _layoutButton(
              context,
              AgentsLayout.list,
              Icons.view_agenda_outlined,
              context.l10n.baListView,
              layout,
            ),
            _layoutButton(
              context,
              AgentsLayout.grid,
              Icons.grid_view,
              context.l10n.baGridView,
              layout,
            ),
            const DetachButton(panel: DetachablePanel.agents, iconOnly: true),
            IconButton(
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              tooltip: context.l10n.baHistory,
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.agentRuns),
            ),
          ],
        ),
      );

  Widget _layoutButton(
    BuildContext context,
    AgentsLayout value,
    IconData icon,
    String tip,
    AgentsLayout current,
  ) {
    final selected = value == current;
    return IconButton(
      key: ValueKey('bg-layout-${value.name}'),
      icon: Icon(
        icon,
        size: 17,
        color: selected ? AppColors.systemPurple : AppColors.textTertiary,
      ),
      tooltip: tip,
      isSelected: selected,
      visualDensity: VisualDensity.compact,
      onPressed: selected
          ? null
          : () => ref.read(agentsLayoutProvider.notifier).set(value),
    );
  }

  Widget _empty(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        context.l10n.baEmpty,
        textAlign: TextAlign.center,
        style: const TextStyle(color: AppColors.textTertiary, height: 1.4),
      ),
    ),
  );
}

/// Un progetto aperto nel pannello: la sua squadra in cima, poi i compiti
/// (solo quelli del membro scelto, se ce n'è uno). «Senza progetto» non ha
/// squadra: solo i compiti.
class _GroupBody extends ConsumerWidget {
  final AgentTaskGroup group;

  /// Tutti i compiti della coda: la squadra dice cosa fa ognuno anche
  /// quando il filtro ne nasconde qualcuno.
  final List<BackgroundTask> allTasks;
  final bool chatHasGpu;
  final String? selected;
  final ValueChanged<String?> onSelect;
  final VoidCallback? onManage;
  final List<Widget> Function(List<TeamMember> team, List<BackgroundTask> tasks)
  builder;

  const _GroupBody({
    super.key,
    required this.group,
    required this.allTasks,
    required this.chatHasGpu,
    required this.selected,
    required this.onSelect,
    required this.onManage,
    required this.builder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (group.isNoProject) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: builder(const [], group.tasks),
        ),
      );
    }
    final listing = ref.watch(projectAgentsProvider(group.key)).valueOrNull;
    final t = context.l10n;
    final team = buildProjectTeam(
      projectPath: group.key,
      agents: listing?.agents ?? const [],
      tasks: allTasks,
      chatHasGpu: chatHasGpu,
      generalistName: t.baGeneralist,
    );
    final chosen = team.any((m) => m.recordId == selected) ? selected : null;
    final tasks = chosen == null
        ? group.tasks
        : [
            for (final x in group.tasks)
              if (taskInvolves(x, chosen)) x,
          ];
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 10),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppColors.brandIndigo.withValues(alpha: 0.10),
                  AppColors.brandViolet.withValues(alpha: 0.04),
                ],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
            ),
            child: TeamStrip(
              team: team,
              selected: chosen,
              onSelect: onSelect,
              onManage: onManage,
            ),
          ),
          ...builder(team, tasks),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;

  /// Un compito aspetta te: il conto si accende d'arancio.
  final bool alert;
  final VoidCallback onTap;
  const _FilterChip({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.alert = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = alert ? AppColors.systemOrange : AppColors.brandViolet;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, $count',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.75)
                  : Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: alert
                      ? AppColors.systemOrange
                      : AppColors.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «adesso», «3 min fa», «2 h fa», o il giorno: dall'ultima cosa che il
/// compito ha fatto (finito, partito, dato).
String agentTaskAgo(BuildContext context, DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 60) return context.l10n.baAgo(d.inMinutes.clamp(0, 59));
  if (d.inHours < 24) return context.l10n.baHoursAgo(d.inHours);
  return '${at.day}/${at.month}';
}

class _BackgroundTaskTile extends StatelessWidget {
  final BackgroundTask task;
  final BackgroundAgentQueue queue;

  /// Aspetta che la chat lasci il modello: lo dice, invece di una rotella
  /// che sembra bloccata.
  final bool waitingForChat;

  /// Scheda della griglia: meno righe, e la squadra in una riga sola.
  final bool compact;

  /// La squadra del progetto: dà nome e segno a chi lavora al compito.
  /// Vuota per i compiti senza progetto.
  final List<TeamMember> team;
  const _BackgroundTaskTile({
    super.key,
    required this.task,
    required this.queue,
    this.waitingForChat = false,
    this.compact = false,
    this.team = const [],
  });

  /// Chi lavora al compito (non di squadra): il suo agente o il generalista.
  TeamMember? get _assignee {
    if (team.isEmpty || task.teamSubtasks != null) return null;
    for (final m in team) {
      if (taskInvolves(task, m.recordId)) return m;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final meta = _StatusMeta.of(task, context.l10n);
    final assignee = _assignee;
    final when = task.finishedAt ?? task.startedAt ?? task.createdAt;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: meta.color.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      // Il filo a sinistra dice lo stato anche a colpo d'occhio, in una
      // lista lunga.
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3, color: meta.color.withValues(alpha: 0.85)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: _content(context, meta, assignee, when),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    _StatusMeta meta,
    TeamMember? assignee,
    DateTime when,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (task.status == TaskStatus.running)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(meta.icon, size: 14, color: meta.color),
            const SizedBox(width: 6),
            Text(
              meta.label,
              style: TextStyle(
                color: meta.color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            BackgroundTaskActions(task: task, queue: queue),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          task.prompt,
          maxLines: compact ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13),
        ),
        // Nella pagina del progetto: la scheda con quello che sta facendo.
        if (ProjectAgentsScope.maybeOf(context) case final scope?
            when scope.owns(task))
          TextButton.icon(
            key: ValueKey('bg-task-watch-${task.id}'),
            onPressed: () => scope.openTask(task.id),
            icon: const Icon(Icons.visibility_outlined, size: 15),
            label: Text(context.l10n.bvWatch),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              visualDensity: VisualDensity.compact,
              textStyle: _buttonText(context),
            ),
          ),
        const SizedBox(height: 5),
        Row(
          children: [
            if (assignee != null) ...[
              TeamMemberMark(member: assignee, size: 16),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  assignee.name,
                  key: ValueKey('bg-task-assignee-${task.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondaryDark,
                  ),
                ),
              ),
              const Text(
                '  ·  ',
                style: TextStyle(fontSize: 11, color: AppColors.textTertiary),
              ),
            ],
            Text(
              agentTaskAgo(context, when),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textTertiary,
              ),
            ),
          ],
        ),
        if (task.status == TaskStatus.running &&
            task.autopilotLine != null) ...[
          const SizedBox(height: 4),
          Text(
            task.autopilotLine!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textTertiary,
              fontSize: 10.5,
              fontFamily: 'monospace',
            ),
          ),
        ],
        if (waitingForChat) ...[
          const SizedBox(height: 4),
          Text(
            context.l10n.baWaitingChat,
            style: TextStyle(color: AppColors.systemOrange, fontSize: 11),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          _subtitle(),
          // Il riassunto o l'errore di un agente può essere lungo pagine:
          // senza limite una sola riga del pannello riempiva lo schermo.
          maxLines: compact ? 2 : 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.textTertiary, fontSize: 11),
        ),
        // Le domande di un agente dell'ufficio (O2): si rispondono nella
        // sua Scheda; qui si vedono, con quello che è già scelto.
        if (task.status == TaskStatus.needsInput &&
            task.pendingAsk != null) ...[
          const SizedBox(height: 4),
          _PendingAskLines(request: task.pendingAsk!),
        ],
        // Il verdetto, quando c'è: dice se il risultato è affidabile, cosa
        // che lo stato da solo non dice mai.
        if (task.outcome != null) ...[
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _verdictIcon(task.outcome!.verdict),
                size: 12,
                color: _verdictColor(task.outcome!.verdict),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${task.outcome!.stopCode.label} — '
                  '${task.outcome!.rationale}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.3,
                    color: _verdictColor(task.outcome!.verdict),
                  ),
                ),
              ),
            ],
          ),
        ],
        // Team runs get a live checklist: one compact row per subtask.
        // Single runs (teamSubtasks == null) keep the tile exactly as-is.
        if (task.teamSubtasks case final subs?) ...[
          const SizedBox(height: 6),
          if (compact)
            Text(
              context.l10n.baTeamProgress(
                subs.where((s) => s.status == TeamSubtaskStatus.done).length,
                subs.length,
              ),
              style: const TextStyle(fontSize: 11),
            )
          else
            for (final sub in subs) TeamPartRow(part: sub, team: team),
        ],
      ],
    );
  }

  String _subtitle() {
    final parts = <String>[
      if (task.planMode) 'piano',
      '${task.stepCount} ${task.stepCount == 1 ? 'passo' : 'passi'}',
      // Il progetto è il titolo del gruppo: qui sarebbe ripetuto.
    ];
    final tail = task.summary ?? task.error;
    final base = parts.join(' · ');
    return tail == null ? base : '$base — $tail';
  }
}

/// What can be done with a task now: stop, go on, start again, undo,
/// remove. Icons on the tile of the list, words ([labelled]) in the panel
/// of one agent.
class BackgroundTaskActions extends StatelessWidget {
  final BackgroundTask task;
  final BackgroundAgentQueue queue;
  final bool labelled;

  const BackgroundTaskActions({
    super.key,
    required this.task,
    required this.queue,
    this.labelled = false,
  });

  @override
  Widget build(BuildContext context) => labelled
      ? Wrap(spacing: 8, runSpacing: 8, children: _actions(context))
      : Row(mainAxisSize: MainAxisSize.min, children: _actions(context));

  /// Fermare un agente al lavoro butta via quello che ha fatto finora, e il
  /// bottone stava accanto a «Togli»: chiede conferma. In coda no — non ha
  /// ancora fatto niente da perdere.
  Future<void> _confirmCancel(BuildContext context) async {
    if (task.status != TaskStatus.running) {
      queue.cancel(task.id);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.baStopQ),
        content: Text(context.l10n.baStopBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.baKeep),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.baStop),
          ),
        ],
      ),
    );
    if (ok == true) queue.cancel(task.id);
  }

  List<Widget> _actions(BuildContext context) {
    // Una squadra finita a metà: si rifanno solo le parti che mancano.
    final parts = [
      if (task.partsLeft > 0)
        _btn(
          key: const ValueKey('agent.resumeParts'),
          context,
          Icons.play_arrow_rounded,
          context.l10n.bvResumeParts,
          () => queue.resumeParts(task.id),
          AppColors.systemGreen,
          primary: true,
        ),
    ];
    switch (task.status) {
      case TaskStatus.queued:
      case TaskStatus.running:
        return [
          _btn(
            context,
            Icons.stop_circle_outlined,
            context.l10n.baStop,
            () => _confirmCancel(context),
            AppColors.systemRed,
          ),
        ];
      case TaskStatus.failed:
      case TaskStatus.cancelled:
      case TaskStatus.interrupted:
        return [
          ...parts,
          _UndoButton(taskId: task.id, labelled: labelled),
          _btn(
            context,
            Icons.refresh,
            context.l10n.baRetry,
            () => queue.retry(task.id),
            AppColors.systemBlue,
          ),
          _btn(
            context,
            Icons.close,
            context.l10n.baRemove,
            () => queue.dismiss(task.id),
            AppColors.systemGray,
          ),
        ];
      case TaskStatus.needsInput:
        return [
          ...parts,
          _UndoButton(taskId: task.id, labelled: labelled),
          // Solo finché l'app ha in memoria dove si era fermato: dopo un
          // riavvio resta «Ricomincia».
          if (queue.canResume(task.id))
            if (task.pendingAsk case final request?)
              // Le risposte si danno nella Scheda: da qui si riprende solo
              // lasciando decidere l'agente, e lo si dice.
              _btn(
                context,
                Icons.play_arrow_rounded,
                context.l10n.baResumeNoAnswer,
                () => queue.resume(
                  task.id,
                  answer: const InteractionAnswer(
                    skipped: true,
                  ).toModelText(request),
                  askId: request.id,
                ),
                AppColors.systemGreen,
              )
            else
              _btn(
                context,
                Icons.play_arrow_rounded,
                context.l10n.baResume,
                () => queue.resume(task.id, askId: task.pendingAsk?.id),
                AppColors.systemGreen,
              ),
          _btn(
            context,
            Icons.refresh,
            context.l10n.baRestart,
            () => queue.retry(task.id),
            AppColors.systemBlue,
          ),
          _btn(
            context,
            Icons.close,
            context.l10n.baRemove,
            () => queue.dismiss(task.id),
            AppColors.systemGray,
          ),
        ];
      case TaskStatus.completed:
        return [
          ...parts,
          _UndoButton(taskId: task.id, labelled: labelled),
          _btn(
            context,
            Icons.refresh,
            context.l10n.baRestart,
            () => queue.retry(task.id),
            AppColors.systemBlue,
          ),
          _btn(
            context,
            Icons.close,
            context.l10n.baRemove,
            () => queue.dismiss(task.id),
            AppColors.systemGray,
          ),
        ];
    }
  }

  Widget _btn(
    BuildContext context,
    IconData icon,
    String tip,
    VoidCallback onTap,
    Color color, {
    Key? key,
    bool primary = false,
  }) => labelled
      ? OutlinedButton.icon(
          key: key,
          onPressed: onTap,
          icon: Icon(icon, size: 16, color: color),
          label: Text(tip),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: primary ? color.withValues(alpha: 0.18) : null,
            side: BorderSide(color: color.withValues(alpha: 0.45)),
            textStyle: _buttonText(context),
          ),
        )
      : IconButton(
          key: key,
          icon: Icon(icon, size: 16, color: color),
          tooltip: tip,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          padding: EdgeInsets.zero,
          onPressed: onTap,
        );
}

/// The theme's button text, a size smaller: its own font stays.
TextStyle? _buttonText(BuildContext context) =>
    Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12.5);

/// One part of a team's work: its state, its title, who does it. With
/// [why] a part that failed also says the reason.
class TeamPartRow extends StatelessWidget {
  final TeamSubtaskState part;
  final List<TeamMember> team;
  final bool why;
  const TeamPartRow({
    super.key,
    required this.part,
    this.team = const [],
    this.why = false,
  });

  @override
  Widget build(BuildContext context) {
    final note = part.note;
    final size = why ? 13.0 : 11.0;
    return Padding(
      padding: EdgeInsets.only(top: why ? 7 : 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 14, child: Center(child: _glyph(part.status))),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  // Girato ma non chiuso: lo dice, invece di passare per
                  // fatto.
                  part.status == TeamSubtaskStatus.stopped
                      ? '${part.title} · fermato'
                      : part.title,
                  maxLines: why ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: size),
                ),
              ),
              const SizedBox(width: 6),
              BackgroundAgentsPanel._pill(
                memberName(team, part.agentId),
                AppColors.systemBlue,
              ),
            ],
          ),
          if (why &&
              note != null &&
              (part.status == TeamSubtaskStatus.failed ||
                  part.status == TeamSubtaskStatus.stopped))
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 2),
              child: Text(
                note,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondaryDark,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Widget _glyph(TeamSubtaskStatus status) => switch (status) {
    TeamSubtaskStatus.pending => const Icon(
      Icons.radio_button_unchecked,
      size: 12,
      color: AppColors.systemGray,
    ),
    TeamSubtaskStatus.running => const SizedBox(
      width: 10,
      height: 10,
      child: CircularProgressIndicator(strokeWidth: 1.5),
    ),
    TeamSubtaskStatus.done => const Icon(
      Icons.check_circle,
      size: 12,
      color: AppColors.systemGreen,
    ),
    TeamSubtaskStatus.failed => const Icon(
      Icons.cancel,
      size: 12,
      color: AppColors.systemRed,
    ),
    TeamSubtaskStatus.stopped => const Icon(
      Icons.pause_circle_outline,
      size: 12,
      color: AppColors.systemOrange,
    ),
  };
}

/// The questions an office agent stopped on, and what the person has
/// chosen so far in its Scheda (the same draft): read only, never sent from
/// here.
class _PendingAskLines extends ConsumerWidget {
  final InteractionRequest request;
  const _PendingAskLines({required this.request});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(backgroundAnswerDraftProvider(request.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final q in request.questions) ...[
          Text(
            q.question,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          if (_picked(draft.choices[q.question], draft.texts[q.question])
              case final picked?)
            Text(
              context.l10n.baPicked(picked),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textTertiary,
                fontSize: 11,
              ),
            ),
        ],
      ],
    );
  }

  static String? _picked(List<String>? choices, String? text) {
    final t = text?.trim() ?? '';
    final parts = [...?choices, if (t.isNotEmpty) '«$t»'];
    return parts.isEmpty ? null : parts.join(', ');
  }
}

/// «Annulla le modifiche» for a finished background run: shown only when the
/// run left a record of changed files. Puts every file back as it was before
/// the task (all attempts, all team workers) and deletes what it created.
class _UndoButton extends ConsumerWidget {
  final String taskId;
  final bool labelled;
  const _UndoButton({required this.taskId, this.labelled = false});

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    FileCheckpoint checkpoint,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.baUndoQ),
        content: Text(context.l10n.baUndoBody(checkpoint.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.baLeave),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.baUndo),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // Letto prima dell'attesa: la mappa del codice rilegge il progetto
    // anche se il pannello si chiude mentre i file tornano.
    final changes = ref.read(sourceChangesProvider);
    final touched = await checkpoint.restore();
    touched.forEach(changes.wroteFile);
    ref.invalidate(backgroundUndoProvider(taskId));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.baUndone(touched.length))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checkpoint = ref.watch(backgroundUndoProvider(taskId)).valueOrNull;
    if (checkpoint == null) return const SizedBox.shrink();
    if (labelled) {
      return OutlinedButton.icon(
        onPressed: () => _undo(context, ref, checkpoint),
        icon: const Icon(Icons.undo, size: 16, color: AppColors.systemOrange),
        label: Text(context.l10n.baUndo),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: BorderSide(
            color: AppColors.systemOrange.withValues(alpha: 0.45),
          ),
          textStyle: _buttonText(context),
        ),
      );
    }
    return IconButton(
      icon: const Icon(Icons.undo, size: 16, color: AppColors.systemOrange),
      tooltip: context.l10n.baUndo,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      padding: EdgeInsets.zero,
      onPressed: () => _undo(context, ref, checkpoint),
    );
  }
}

/// Small badge showing the count of active (queued+running) background agents;
/// hidden when there are none. Mount it near the console/git panel badges.
/// [onTap], when set, makes the badge a button (the shell uses it to open the
/// agents panel overlay).
class BackgroundAgentsBadge extends ConsumerWidget {
  final VoidCallback? onTap;
  const BackgroundAgentsBadge({super.key, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      backgroundAgentQueueProvider.select((s) => s.activeCount),
    );
    if (count == 0) return const SizedBox.shrink();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.systemPurple,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.smart_toy_outlined, size: 12, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusMeta {
  final String label;
  final IconData icon;
  final Color color;
  const _StatusMeta(this.label, this.icon, this.color);

  static _StatusMeta of(BackgroundTask task, AppLocalizations t) =>
      switch (task.status) {
        // Salvato «completato» prima che l'app contasse le parti non riuscite.
        TaskStatus.completed when task.partsLeft > 0 => _StatusMeta(
          t.baPartial,
          Icons.incomplete_circle,
          AppColors.systemOrange,
        ),
        TaskStatus.queued => _StatusMeta(
          t.baQueued,
          Icons.schedule,
          AppColors.systemGray,
        ),
        TaskStatus.running => _StatusMeta(
          t.baRunning,
          Icons.bolt,
          AppColors.systemPurple,
        ),
        TaskStatus.completed => _StatusMeta(
          t.baDone,
          Icons.check_circle,
          AppColors.systemGreen,
        ),
        TaskStatus.failed => _StatusMeta(
          t.baFailed,
          Icons.error_outline,
          AppColors.systemRed,
        ),
        TaskStatus.cancelled => _StatusMeta(
          t.baCancelled,
          Icons.block,
          AppColors.systemGray,
        ),
        TaskStatus.interrupted => _StatusMeta(
          t.baInterrupted,
          Icons.pause_circle_outline,
          AppColors.systemOrange,
        ),
        // Non finito né fallito: si è fermato a chiederti qualcosa.
        TaskStatus.needsInput => _StatusMeta(
          t.baNeedsYou,
          Icons.front_hand_outlined,
          AppColors.systemOrange,
        ),
      };
}

Color _verdictColor(RunVerdict verdict) => switch (verdict) {
  RunVerdict.passed => AppColors.systemGreen,
  RunVerdict.passedWithConditions => AppColors.systemOrange,
  RunVerdict.blocked => AppColors.systemGray,
  RunVerdict.failed => AppColors.systemRed,
};

IconData _verdictIcon(RunVerdict verdict) => switch (verdict) {
  RunVerdict.passed => Icons.check_circle_outline,
  RunVerdict.passedWithConditions => Icons.error_outline,
  RunVerdict.blocked => Icons.block,
  RunVerdict.failed => Icons.cancel_outlined,
};
