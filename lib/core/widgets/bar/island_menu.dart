import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/activity/recent_activity_screen.dart';
import '../../../features/ai_assistant/usage/widgets/today_savings_chip.dart'
    show todaySavingsProvider;
import '../../../features/automation/controllers/automation_view_providers.dart';
import '../../../features/dashboard/board/board_controller.dart';
import '../../../features/dashboard/controllers/projects_provider.dart';
import '../../../features/dashboard/providers/last_project.dart';
import '../../../features/dashboard/services/project_words.dart';
import '../../../features/dashboard/services/workspace_scanner.dart';
import '../../../features/dashboard/widgets/detach_button.dart'
    show detachPanel;
import '../../../features/dashboard/widgets/hud/dashboard_shortcuts.dart'
    show showShortcutsHelp;
import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../../features/dashboard/widgets/hud/project_roots_sheet.dart';
import '../../../features/dashboard/widgets/hud/projects_panel.dart'
    show openProjectDetail;
import '../../../features/dashboard/widgets/project_face.dart';
import '../../../features/settings/providers/ai_health_provider.dart';
import '../../../features/settings/providers/extended_settings_provider.dart';
import '../../../features/settings/settings_tabs.dart';
import '../../../routes/app_routes.dart';
import '../../config/feature_flags.dart';
import '../../navigation/navigation_service.dart';
import '../../platform/panel_windows.dart';
import '../../services/local_ai_presets.dart';
import '../../theme/app_icons.dart';
import '../../window/window_chrome.dart';
import '../model_logo.dart';
import 'app_rail.dart' show BarInk;
import 'automations_readout.dart';
import 'bar_agents.dart';
import 'bar_metrics.dart';
import 'bar_panel.dart';
import 'bar_places.dart';
import 'island_bar.dart';

/// Opens the Isola: the page's own commands, then every section of the app
/// with its name written out. It took the place of the menu behind the
/// hamburger, with the same sections and the same names.
///
/// [bar] is the page's, alive: «Avvia» turns into «Ferma» in the open Isola
/// too. Null where no page has one.
Future<void> showIslandMenu(
  BuildContext context, {
  ValueListenable<IslandBar>? bar,
  WindowChrome? chrome,
}) async {
  // One at a time: a command from outside may ask for it twice.
  if (_menu?.isActive ?? false) return;
  final page = ModalRoute.of(context);
  final live =
      bar ?? ValueNotifier<IslandBar>(const IslandBar(title: 'BrainiacPlus'));
  await showBarPanel(
    context,
    label: context.l10n.sbCloseMenu,
    page: page,
    chrome: chrome,
    builder: (context, room) {
      _menu = ModalRoute.of(context);
      final space = room.right - room.left;
      final width = space < BarMetrics.openWidth ? space : BarMetrics.openWidth;
      return Positioned(
        left: room.left + (space - width) / 2,
        top: BarMetrics.margin,
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: room.bottom - BarMetrics.margin,
          ),
          child: ValueListenableBuilder<IslandBar>(
            valueListenable: live,
            builder: (context, bar, _) => IslandMenu(bar: bar, page: page),
          ),
        ),
      );
    },
  );
}

/// The open Isola's route.
ModalRoute<dynamic>? _menu;

/// One place of the menu.
class _Spot {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? leading;
  final Widget? trailing;
  final String? tooltip;
  final Key? key;

  /// Found by the search only: the machine's pages are in the Binario.
  final bool searchOnly;

  const _Spot(
    this.icon,
    this.label,
    this.onTap, {
    this.leading,
    this.trailing,
    this.tooltip,
    this.key,
    this.searchOnly = false,
  });
}

/// What the open Isola holds. Public because the tests mount it alone.
class IslandMenu extends ConsumerStatefulWidget {
  final IslandBar bar;
  final ModalRoute<dynamic>? page;

  /// Which tabs of the shell are on: [isTabEnabled]. The tests take both
  /// roads, whatever the flags say.
  final bool Function(int tab) tabEnabled;

  const IslandMenu({
    super.key,
    required this.bar,
    this.page,
    this.tabEnabled = isTabEnabled,
  });

  /// From here on there is room for four columns.
  static const double wide = 820;

  @override
  ConsumerState<IslandMenu> createState() => _IslandMenuState();
}

class _IslandMenuState extends ConsumerState<IslandMenu> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openProject(WorkspaceProject project) =>
      openProjectDetail(BarPlaces.leavePanel(context).context, ref, project);

  /// Editing happens on the board, so first we go there; and if a page wants
  /// to stay (`LeaveGuards`) everything stays as it was. The notifier is
  /// taken first, while this menu is still mounted.
  Future<void> _customize() async {
    final edit = ref.read(boardEditModeProvider.notifier);
    if (await NavigationService().goHome(context)) edit.state = true;
  }

  List<_Spot> _destinations(AppLocalizations t) => [
    if (widget.tabEnabled(NavigationService.tabAutomation))
      _Spot(
        AppIcons.scheduledWork,
        t.sbAutomations,
        () => NavigationService().navigateToTab(
          context,
          NavigationService.tabAutomation,
        ),
        key: const ValueKey('auto.sidebar.row'),
        trailing: const _Automations(),
      ),
    if (kWorkspace3dEnabled)
      _Spot(
        AppIcons.workspace3d,
        t.sbWorkspace3d,
        () => BarPlaces.push(context, AppRoutes.workspace3d),
        key: const ValueKey('workspace3d.sidebar.row'),
        tooltip: t.sbWorkspace3dTip,
      ),
    _Spot(
      AppIcons.network,
      t.sbKnowledgeGraph,
      () => BarPlaces.push(context, AppRoutes.knowledgeGraph),
    ),
    _Spot(
      AppIcons.history,
      t.sbRunHistory,
      () => BarPlaces.push(context, AppRoutes.agentRuns),
    ),
    _Spot(
      AppIcons.activity,
      t.sbActivityLog,
      // No named route: this is its only door in the whole app.
      () => BarPlaces.leavePanel(context).push(
        MaterialPageRoute<void>(
          builder: (context) => const RecentActivityScreen(),
        ),
      ),
    ),
    _Spot(
      AppIcons.packageSearch,
      t.sbPackages,
      () => BarPlaces.push(context, AppRoutes.packages),
    ),
    _Spot(
      AppIcons.plug,
      t.sbConnections,
      () => BarPlaces.push(context, AppRoutes.connections),
    ),
  ];

  List<_Spot> _settings(AppLocalizations t) => [
    _Spot(
      AppIcons.engine,
      t.settingsTabEngine,
      () => BarPlaces.settings(context, SettingsTab.engine),
      trailing: const _Engine(),
    ),
    _Spot(
      AppIcons.ai,
      t.settingsTabAgent,
      () => BarPlaces.settings(context, SettingsTab.agent),
    ),
    _Spot(
      AppIcons.slidersHorizontal,
      t.settingsTabTools,
      () => BarPlaces.settings(context, SettingsTab.tools),
    ),
    _Spot(
      AppIcons.speech,
      t.settingsTabVoice,
      () => BarPlaces.settings(context, SettingsTab.voice),
    ),
    _Spot(
      AppIcons.smartphone,
      t.settingsTabDevices,
      () => BarPlaces.settings(context, SettingsTab.devices),
    ),
    _Spot(
      AppIcons.settings,
      t.settingsTabSystem,
      () => BarPlaces.settings(context, SettingsTab.system),
    ),
  ];

  List<_Spot> _functions(AppLocalizations t) => [
    _Spot(AppIcons.dashboard, t.sbCustomizeBoard, _customize),
    _Spot(
      AppIcons.folderOpen,
      t.sbProjectFolders,
      () => ProjectRootsSheet.show(BarPlaces.leavePanel(context).context),
    ),
    _Spot(
      AppIcons.keyboard,
      t.sbShortcuts,
      () => showShortcutsHelp(BarPlaces.leavePanel(context).context),
    ),
    _Spot(
      AppIcons.savings,
      t.usChip,
      () => BarPlaces.push(context, AppRoutes.usage),
      trailing: const _Saved(),
    ),
    if (supportsPanelWindows)
      _Spot(
        AppIcons.appWindow,
        t.barDetachMachine,
        () => detachPanel(
          BarPlaces.leavePanel(context).context,
          DetachablePanel.monitor,
        ),
        tooltip: t.tbDetachVitals,
      ),
  ];

  List<_Spot> _machine(AppLocalizations t) => [
    for (final (icon, label, route) in [
      (AppIcons.cpu, t.sbCpu, AppRoutes.cpuDetail),
      (AppIcons.memory, t.sbMemory, AppRoutes.ramDetail),
      (AppIcons.gpu, t.sbGpu, AppRoutes.gpuDetail),
      (AppIcons.disk, t.sbDisk, AppRoutes.diskDetail),
    ])
      _Spot(
        icon,
        label,
        () => BarPlaces.push(context, route),
        searchOnly: true,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final question = ref.watch(barQuestionProvider);
    final last = ref.watch(lastProjectProvider);
    final recents = [
      if (last != null) ...[last.project, ...last.recents],
    ].take(4).toList();
    final destinations = _destinations(t);
    final settings = _settings(t);
    final functions = _functions(t);

    return BarSheet(
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= IslandMenu.wide;
          final gap = wide ? 14.0 : 10.0;
          final ask = question == null
              ? null
              : _Question(
                  question: question,
                  onTap: () =>
                      BarPlaces.answer(context, question, page: widget.page),
                );
          final field = BarField(
            controller: _search,
            hint: t.barSearch,
            icon: AppIcons.search,
            onChanged: (v) => setState(() => _query = v.trim()),
            onSubmitted: () => _results(t).firstOrNull?.onTap(),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Island(
                bar: widget.bar,
                open: true,
                onToggle: () => BarPlaces.leavePanel(context),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 16 : 10,
                    8,
                    wide ? 16 : 10,
                    wide ? 18 : 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.bar.commands.isNotEmpty) ...[
                        _Commands(
                          commands: widget.bar.commands,
                          columns: wide ? 4 : 3,
                        ),
                        SizedBox(height: gap),
                      ],
                      if (wide && ask != null)
                        Row(
                          children: [
                            Expanded(child: ask),
                            const SizedBox(width: 14),
                            Expanded(child: field),
                          ],
                        )
                      else ...[
                        if (ask != null) ...[ask, SizedBox(height: gap)],
                        field,
                      ],
                      SizedBox(height: gap),
                      if (_query.isNotEmpty)
                        _found(t)
                      else if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (recents.isNotEmpty) ...[
                              Expanded(flex: 112, child: _reopen(t, recents)),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              flex: 120,
                              child: _group(t.barDestinations, destinations),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 86,
                              child: _group(t.barSettings, settings),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 112,
                              child: _group(t.barFunctions, functions),
                            ),
                          ],
                        )
                      else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 11,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _group(t.barDestinations, destinations),
                                  const SizedBox(height: 10),
                                  _group(t.barFunctions, functions),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 10,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _group(t.barSettings, settings),
                                  if (recents.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    _reopen(t, recents),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _group(String title, List<_Spot> spots) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        child: BarLabel(title),
      ),
      for (final spot in spots) _SpotRow(spot),
    ],
  );

  Widget _reopen(AppLocalizations t, List<WorkspaceProject> projects) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: BarLabel(t.barReopen),
      ),
      for (final p in projects) _project(t, p),
    ],
  );

  Widget _project(AppLocalizations t, WorkspaceProject project) => _MenuTap(
    onTap: () => _openProject(project),
    child: Row(
      children: [
        ProjectFace(project: project, size: 36),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                project.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _SpotRow.words.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                project.whatIn(t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: BarInk.dim, fontSize: 12, height: 1.3),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  /// The places the words typed find, projects first.
  List<_Spot> _results(AppLocalizations t) {
    final words = _query.toLowerCase().split(RegExp(r'\s+'));
    bool matches(String text) {
      final low = text.toLowerCase();
      return words.every(low.contains);
    }

    final projects =
        ref.watch(workspaceProjectsProvider).valueOrNull ??
        const <WorkspaceProject>[];
    return [
      for (final p in projects)
        if (matches('${p.title} ${p.name} ${p.whatIn(t)}'))
          _Spot(
            AppIcons.folder,
            p.title,
            () => _openProject(p),
            leading: ProjectFace(project: p, size: 26),
          ),
    ].take(6).toList()..addAll([
      for (final s in [
        ..._destinations(t),
        ..._settings(t),
        ..._functions(t),
        ..._machine(t),
      ])
        if (matches(s.label)) s,
    ]);
  }

  Widget _found(AppLocalizations t) {
    final results = _results(t);
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 18),
        child: Text(
          t.barNothing,
          style: TextStyle(color: BarInk.dim, fontSize: 14),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final s in results) _SpotRow(s)],
    );
  }
}

/// A row that can be pressed: hover, focus, one node.
class _MenuTap extends StatelessWidget {
  final VoidCallback onTap;
  final Widget child;

  const _MenuTap({super.key, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(BarMetrics.rowRadius),
      hoverColor: Colors.white.withValues(alpha: 0.10),
      focusColor: Colors.white.withValues(alpha: 0.18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: child,
        ),
      ),
    ),
  );
}

class _SpotRow extends StatelessWidget {
  final _Spot spot;

  const _SpotRow(this.spot);

  static const words = TextStyle(
    color: Colors.white,
    fontSize: 14,
    height: 1.3,
    fontWeight: FontWeight.w600,
  );

  @override
  Widget build(BuildContext context) {
    final trailing = spot.trailing;
    final name = Text(
      spot.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: words,
    );
    final row = _MenuTap(
      key: spot.key,
      onTap: spot.onTap,
      child: Row(
        children: [
          spot.leading ?? Icon(spot.icon, size: 19, color: BarInk.lilac),
          const SizedBox(width: 11),
          if (trailing == null)
            Expanded(child: name)
          else ...[
            // The name whole, the reading in what is left.
            Flexible(flex: 0, child: name),
            const SizedBox(width: 10),
            Expanded(child: trailing),
          ],
        ],
      ),
    );
    final tip = spot.tooltip;
    return tip == null ? row : Tooltip(message: tip, child: row);
  }
}

/// The page's own commands, wide and with their names.
class _Commands extends StatelessWidget {
  final List<IslandCommand> commands;
  final int columns;

  const _Commands({required this.commands, required this.columns});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 10.0;
      final n = commands.length < columns ? commands.length : columns;
      final width = (box.maxWidth - gap * (n - 1)) / n;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final c in commands)
            SizedBox(
              width: width,
              child: Semantics(
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(BarMetrics.cardRadius),
                    onTap: () {
                      // First the menu goes: what the command opens must not
                      // end up under it.
                      BarPlaces.leavePanel(context);
                      c.onTap();
                    },
                    child: Ink(
                      height: 50,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          BarMetrics.cardRadius,
                        ),
                        gradient: c.primary
                            ? const LinearGradient(
                                colors: [Color(0xFFB8420C), Color(0xFF9A2F63)],
                              )
                            : null,
                        color: c.primary
                            ? null
                            : Colors.white.withValues(alpha: 0.10),
                        border: Border.all(
                          color: c.primary
                              ? BarInk.peach
                              : Colors.white.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(c.icon, size: 18, color: Colors.white),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              c.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _SpotRow.words.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// «Una domanda per te», with the question and the way to the answer.
class _Question extends StatelessWidget {
  final BarQuestion question;
  final VoidCallback onTap;

  const _Question({required this.question, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(BarMetrics.cardRadius),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(14, 9, 12, 9),
          decoration: BoxDecoration(
            color: const Color(0x33FF7A1A),
            borderRadius: BorderRadius.circular(BarMetrics.cardRadius),
            border: Border.all(color: BarInk.orange.withValues(alpha: 0.8)),
          ),
          child: Row(
            children: [
              const Icon(AppIcons.hand, size: 20, color: BarInk.peach),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.barQuestion,
                      style: _SpotRow.words.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      question.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: BarInk.quiet, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                t.barAnswer,
                style: _SpotRow.words.copyWith(
                  color: BarInk.peach,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(AppIcons.chevronRight, size: 16, color: BarInk.peach),
            ],
          ),
        ),
      ),
    );
  }
}

class _Automations extends ConsumerWidget {
  const _Automations();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final readout = sidebarAutomationsReadout(
      ref.watch(automationsSummaryProvider),
      ref.watch(automationClockProvider),
      l10n: context.l10n,
    );
    return readout == null
        ? const SizedBox.shrink()
        : AutomationsReadout(readout: readout);
  }
}

/// The engine chosen, with the logo of its model and whether it answers.
class _Engine extends ConsumerWidget {
  const _Engine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(
      extendedSettingsProvider.select((s) => s.aiTarget),
    );
    final ai = ref.watch(aiHealthProvider);
    final t = context.l10n;
    // The same health as the engine's page. Grey while the probe is out.
    final tone = switch (ai.health) {
      AiHealth.ok => HudTheme.ok,
      AiHealth.warning => HudTheme.amber,
      AiHealth.down => HudTheme.danger,
      AiHealth.unknown => Colors.white.withValues(alpha: 0.3),
    };
    final name = LocalAiPresets.labelForUrl(target.baseUrl);
    final word = switch (ai.health) {
      AiHealth.ok => t.sidebarHealthOk,
      AiHealth.warning => ai.reason ?? t.sidebarHealthWarning,
      AiHealth.down => t.sidebarHealthDown,
      AiHealth.unknown => t.sidebarHealthUnknown,
    };
    return Tooltip(
      message: '$name: $word',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          ModelMark(
            model: target.model,
            size: 15,
            fallback: const SizedBox.shrink(),
          ),
          const SizedBox(width: 7),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: tone),
          ),
        ],
      ),
    );
  }
}

class _Saved extends ConsumerWidget {
  const _Saved();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(todaySavingsProvider);
    final amount = saved.amount;
    if (amount == null && !saved.alert) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (saved.alert) ...[
          Tooltip(
            message: context.l10n.usChipAlert,
            child: const Icon(
              AppIcons.warning,
              size: 14,
              color: HudTheme.amber,
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (amount != null)
          Flexible(
            child: Text(
              context.l10n.usChipToday(amount),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: BarInk.dim, fontSize: 12),
            ),
          ),
      ],
    );
  }
}
