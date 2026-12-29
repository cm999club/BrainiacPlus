// Il widget «Progetti» (spec 2026-10-26-dashboard-board §6.2): la barra
// (Griglia | Lista, Ordina, Compatta / Comoda, Cerca, Rileggi, Nuovo,
// Cartelle, Stacca), poi le schede in griglia o le righe in lista. Le scelte
// vanno a chi ospita la vista (`onConfig`); la ricerca resta qui.
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/platform/panel_windows.dart';
import '../../../../../core/project_recipes/project_outcome.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/outcomes/outcome_card.dart';
import '../../../controllers/projects_provider.dart';
import '../../../providers/last_project.dart';
import '../../../providers/project_creation_controller.dart';
import '../../../providers/project_git_facts_provider.dart';
import '../../../providers/project_size_provider.dart';
import '../../../services/project_words.dart';
import '../../../services/workspace_scanner.dart';
import '../../../widgets/detach_button.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../../../widgets/hud/project_roots_sheet.dart';
import '../../../widgets/hud/projects_panel.dart'
    show refreshProjects, rescanProjects;
import '../../../widgets/new_project/creation_ghost_row.dart';
import '../../../widgets/new_project/first_project_invite.dart';
import '../../../widgets/new_project/new_project_button.dart';
import '../../../widgets/new_project/new_project_wizard.dart';
import 'project_card.dart';
import 'projects_view_config.dart';

/// Corpo: 13, interlinea 1,45, bianco al 75 %.
final TextStyle _body = TextStyle(
  fontSize: 13,
  height: 1.45,
  color: Colors.white.withValues(alpha: 0.75),
);

/// Una domanda che apre una fila di scelte.
final TextStyle _heading = TextStyle(
  fontSize: 15,
  height: 1.35,
  fontWeight: FontWeight.w600,
  color: Colors.white.withValues(alpha: 0.92),
);

/// La lista dei progetti con la sua barra.
///
/// [config] sono le scelte (griglia o lista, ordine, densità); ogni
/// cambiamento va a [onConfig], e chi ospita decide se salvarlo. Dove non è
/// [detachable] (la finestra staccata, un altro processo) mancano le azioni
/// che scrivono impostazioni (crea, cartelle, stacca), e le schede non
/// dicono attività né verdetto. Con [scrollable] la vista riempie l'altezza
/// che riceve e scorre da sé; senza, è alta quanto il suo contenuto (in un
/// pannello che scorre già).
class ProjectsView extends ConsumerStatefulWidget {
  const ProjectsView({
    super.key,
    required this.config,
    required this.onConfig,
    this.detachable = true,
    this.scrollable = true,
    this.invite = true,
  });

  /// Sotto questa larghezza la barra tiene la ricerca e il conteggio, e il
  /// resto va in un menu ⋯.
  static const double narrowBelow = 400;

  final ProjectsViewConfig config;
  final ValueChanged<ProjectsViewConfig> onConfig;
  final bool detachable;
  final bool scrollable;

  /// Senza progetti, mostra l'invito a creare il primo. No dove lo fa già
  /// un altro widget accanto.
  final bool invite;

  @override
  ConsumerState<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends ConsumerState<ProjectsView> {
  final _search = TextEditingController();
  String _query = '';

  static const double _gap = 12;
  static const double _minCard = 240;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ProjectsViewConfig get _config => widget.config;

  void _set(ProjectsViewConfig config) {
    if (config != _config) widget.onConfig(config);
  }

  /// [list] cercato e ordinato. Si guarda solo la misura che ordina: la
  /// dimensione o le modifiche di ogni progetto quando si ordina per quelle
  /// (le code restano una alla volta), l'attività quando si ordina per
  /// «Recenti» fuori dalla finestra staccata. Il resto lo leggono le schede
  /// che si vedono.
  List<WorkspaceProject> _arrange(List<WorkspaceProject> list) {
    final sort = _config.sort;
    return arrangeProjects(
      list,
      sort: sort,
      query: _query,
      what: (p) => p.whatIn(context.l10n),
      activity: sort == ProjectsSort.recent && widget.detachable
          ? {
              for (final e in ref.watch(projectActivityProvider).entries)
                e.key: e.value.at,
            }
          : const {},
      sizes: sort == ProjectsSort.size
          ? {
              for (final p in list)
                p.path: ref.watch(projectSizeProvider(p.path)).valueOrNull,
            }
          : const {},
      changes: sort == ProjectsSort.changes
          ? {
              for (final p in list)
                p.path: ref
                    .watch(projectGitFactsProvider(p.path))
                    .valueOrNull
                    ?.changes,
            }
          : const {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(workspaceProjectsProvider);
    final list = projects.valueOrNull;
    // Ogni `watch` sta qui, nella build: il LayoutBuilder sotto decide solo
    // la forma.
    final arranged = list == null ? null : _arrange(list);

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final Widget body;
          if (list != null) {
            body = _content(list, arranged!, width);
          } else if (projects.hasError) {
            body = _unreadable();
          } else {
            body = _message(context.l10n.projectsLoading);
          }
          return Column(
            mainAxisSize: widget.scrollable
                ? MainAxisSize.max
                : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Senza progetti non c'è niente da ordinare né da cercare.
              if (list == null || list.isNotEmpty) ...[
                if (width < ProjectsView.narrowBelow)
                  _narrowToolbar(list?.length)
                else
                  _toolbar(list?.length),
                const SizedBox(height: 10),
              ],
              const CreationGhostRow(),
              if (widget.scrollable) Expanded(child: body) else body,
            ],
          );
        },
      ),
    );
  }

  Widget _content(
    List<WorkspaceProject> list,
    List<WorkspaceProject> arranged,
    double width,
  ) {
    if (list.isEmpty) return _empty();
    if (arranged.isEmpty) {
      return _message(context.l10n.projectsNoMatch(_query.trim()));
    }
    return _config.layout == ProjectsLayout.grid
        ? _grid(arranged, width)
        : _list(arranged);
  }

  /// In una vista che scorre, quello che non è una lista scorre da sé.
  Widget _scrolling(Widget child) =>
      widget.scrollable ? SingleChildScrollView(child: child) : child;

  Widget _message(String text) => _scrolling(Text(text, style: _body));

  /// Le cartelle non si leggono: lo dice, e offre di riprovare.
  Widget _unreadable() => _scrolling(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.l10n.projectsReadError, style: _body),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => rescanProjects(ref),
          style: TextButton.styleFrom(foregroundColor: HudTheme.accent),
          child: Text(context.l10n.commonRetry),
        ),
      ],
    ),
  );

  /// Nessun progetto: l'invito a creare il primo, poi qualche cosa da cui
  /// partire. Nella finestra staccata, dove non si crea, solo le parole.
  Widget _empty() {
    final t = context.l10n;
    // Mentre il primo nasce lo dice già la riga qui sopra.
    final making = ref.watch(
      projectCreationProvider.select((s) => s.isRunning),
    );
    return _scrolling(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.detachable && widget.invite && !making) ...[
            const _InviteCard(),
            const SizedBox(height: 16),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.detachable
                      ? t.projectsStartWith
                      : t.projectsNoneYet.withKeys,
                  style: widget.detachable ? _heading : _body,
                ),
              ),
              _iconButton(
                AppIcons.refresh,
                t.projectsRescan,
                () => refreshProjects(ref),
              ),
              if (widget.detachable)
                _iconButton(
                  AppIcons.createFolder,
                  t.projectsRoots,
                  () => unawaited(ProjectRootsSheet.show(context)),
                ),
            ],
          ),
          if (widget.detachable) ...[
            const SizedBox(height: 8),
            const _StartWith(),
          ],
        ],
      ),
    );
  }

  ScrollPhysics? get _physics =>
      widget.scrollable ? null : const NeverScrollableScrollPhysics();

  /// Quante schede ci stanno, da 240 px l'una, fino a quattro; la griglia è
  /// pigra: si costruiscono (e leggono i loro dati) solo le schede vicine
  /// alla vista.
  Widget _grid(List<WorkspaceProject> projects, double width) {
    final columns = ((width + _gap) / (_minCard + _gap)).floor().clamp(1, 4);
    final density = _config.density;
    return GridView.builder(
      shrinkWrap: !widget.scrollable,
      physics: _physics,
      padding: EdgeInsets.zero,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: _gap,
        crossAxisSpacing: _gap,
        mainAxisExtent: density == ProjectsDensity.compact ? 88 : 148,
      ),
      itemCount: projects.length,
      itemBuilder: (context, i) => ProjectCard(
        key: ValueKey(projects[i].path),
        project: projects[i],
        density: density,
        detachable: widget.detachable,
      ),
    );
  }

  /// La testata che ordina, poi una riga per progetto, pigre come le schede.
  Widget _list(List<WorkspaceProject> projects) {
    final density = _config.density;
    final rows = ListView.builder(
      shrinkWrap: !widget.scrollable,
      physics: _physics,
      padding: EdgeInsets.zero,
      itemExtent: density == ProjectsDensity.compact ? 40 : 56,
      itemCount: projects.length,
      itemBuilder: (context, i) => ProjectRow(
        key: ValueKey(projects[i].path),
        project: projects[i],
        density: density,
        detachable: widget.detachable,
      ),
    );
    return Column(
      mainAxisSize: widget.scrollable ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectListHeader(
          sort: _config.sort,
          onSort: (sort) => _set(_config.copyWith(sort: sort)),
          detachable: widget.detachable,
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: Colors.white.withValues(alpha: 0.07),
        ),
        if (widget.scrollable) Expanded(child: rows) else rows,
      ],
    );
  }

  Widget _toolbar(int? count) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // The main action of the tile comes first, lit; the view choices
        // after it. Not in the detached window: it writes settings there.
        if (widget.detachable) const NewProjectButton(),
        _Segments<ProjectsLayout>(
          values: ProjectsLayout.values,
          selected: _config.layout,
          label: (layout) => layout.labelIn(context),
          icon: (layout) => switch (layout) {
            ProjectsLayout.grid => AppIcons.layoutGrid,
            ProjectsLayout.list => AppIcons.list,
          },
          onSelected: (layout) => _set(_config.copyWith(layout: layout)),
        ),
        _SortButton(
          sort: _config.sort,
          onSort: (sort) => _set(_config.copyWith(sort: sort)),
        ),
        _Segments<ProjectsDensity>(
          values: ProjectsDensity.values,
          selected: _config.density,
          label: (density) => density.labelIn(context),
          onSelected: (density) => _set(_config.copyWith(density: density)),
        ),
        SizedBox(width: 200, child: _searchField()),
        _iconButton(
          AppIcons.refresh,
          context.l10n.projectsRescan,
          () => refreshProjects(ref),
        ),
        // Crea, cartelle e stacca scrivono impostazioni: nella finestra
        // staccata (un altro processo) resterebbero invisibili alla plancia
        // fino al riavvio.
        if (widget.detachable) ...[
          _iconButton(
            AppIcons.createFolder,
            context.l10n.projectsRoots,
            () => unawaited(ProjectRootsSheet.show(context)),
          ),
          const DetachButton(panel: DetachablePanel.projects, iconOnly: true),
        ],
        if (count != null) _Count(count),
      ],
    );
  }

  /// Stretta: la ricerca, il conteggio, e il resto in un menu ⋯ le cui
  /// voci fanno quello che fanno i bottoni.
  Widget _narrowToolbar(int? count) {
    final config = _config;
    return Row(
      children: [
        Expanded(child: _searchField()),
        if (count != null) ...[const SizedBox(width: 8), _Count(count)],
        PopupMenuButton<VoidCallback>(
          tooltip: context.l10n.projectsMoreActions,
          icon: Icon(
            AppIcons.moreHorizontal,
            size: 18,
            color: Colors.white.withValues(alpha: 0.6),
          ),
          onSelected: (action) => action(),
          // Le voci usano il context della vista, non quello del menu:
          // quando una voce parte, la rotta del menu si sta già chiudendo.
          itemBuilder: (_) => [
            for (final layout in ProjectsLayout.values)
              CheckedPopupMenuItem(
                value: () => _set(config.copyWith(layout: layout)),
                checked: config.layout == layout,
                child: Text(layout.labelIn(context)),
              ),
            const PopupMenuDivider(),
            for (final sort in ProjectsSort.values)
              CheckedPopupMenuItem(
                value: () => _set(config.copyWith(sort: sort)),
                checked: config.sort == sort,
                child: Text(context.l10n.projectsSortBy(sort.labelIn(context))),
              ),
            const PopupMenuDivider(),
            for (final density in ProjectsDensity.values)
              CheckedPopupMenuItem(
                value: () => _set(config.copyWith(density: density)),
                checked: config.density == density,
                child: Text(density.labelIn(context)),
              ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: () => refreshProjects(ref),
              child: Text(context.l10n.projectsRescan),
            ),
            if (widget.detachable) ...[
              PopupMenuItem(
                value: () => unawaited(NewProjectWizard.show(context)),
                child: Text(context.l10n.projectNew),
              ),
              PopupMenuItem(
                value: () => unawaited(ProjectRootsSheet.show(context)),
                child: Text(context.l10n.projectsRoots),
              ),
              if (supportsPanelWindows)
                PopupMenuItem(
                  value: () =>
                      unawaited(detachPanel(context, DetachablePanel.projects)),
                  child: Text(context.l10n.projectsDetach),
                ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _searchField() {
    OutlineInputBorder outline(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(7),
      borderSide: BorderSide(color: color),
    );
    final border = outline(Colors.white.withValues(alpha: 0.07));
    return TextField(
      controller: _search,
      onChanged: (text) => setState(() => _query = text),
      style: _body.copyWith(color: Colors.white.withValues(alpha: 0.92)),
      cursorColor: HudTheme.accent,
      decoration: InputDecoration(
        isDense: true,
        hintText: context.l10n.commonSearch,
        hintStyle: _body.copyWith(color: Colors.white.withValues(alpha: 0.60)),
        prefixIcon: Icon(
          AppIcons.search,
          size: 16,
          color: Colors.white.withValues(alpha: 0.6),
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 32,
          minHeight: 32,
        ),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.04),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
        enabledBorder: border,
        border: border,
        focusedBorder: outline(HudTheme.accent.withValues(alpha: 0.6)),
      ),
    );
  }

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, size: 16),
        color: Colors.white.withValues(alpha: 0.75),
        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        padding: EdgeInsets.zero,
      );
}

/// «N progetti», in cifre tabulari.
class _Count extends StatelessWidget {
  const _Count(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    return Text(
      context.l10n.projectsCount(count),
      maxLines: 1,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 12,
        color: Colors.white.withValues(alpha: 0.60),
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// Due o più scelte, una accesa: «Griglia | Lista», «Compatta | Comoda».
class _Segments<T> extends StatelessWidget {
  const _Segments({
    required this.values,
    required this.selected,
    required this.label,
    this.icon,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final IconData Function(T value)? icon;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final value in values)
            _segment(value, on: value == selected, mark: icon?.call(value)),
        ],
      ),
    );
  }

  Widget _segment(T value, {required bool on, IconData? mark}) {
    final color = Colors.white.withValues(alpha: on ? 0.92 : 0.60);
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        onTap: () => onSelected(value),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: on
              ? BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mark != null) ...[
                Icon(mark, size: 14, color: color),
                const SizedBox(width: 6),
              ],
              Text(
                label(value),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Ordina: Recenti», e il menu degli ordini.
class _SortButton extends StatelessWidget {
  const _SortButton({required this.sort, required this.onSort});

  final ProjectsSort sort;
  final ValueChanged<ProjectsSort> onSort;

  @override
  Widget build(BuildContext context) {
    final color = Colors.white.withValues(alpha: 0.92);
    return PopupMenuButton<ProjectsSort>(
      tooltip: context.l10n.projectsSortTooltip,
      initialValue: sort,
      onSelected: onSort,
      itemBuilder: (_) => [
        for (final value in ProjectsSort.values)
          CheckedPopupMenuItem(
            value: value,
            checked: value == sort,
            child: Text(value.labelIn(context)),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.sort,
              size: 14,
              color: Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 6),
            Text(
              context.l10n.projectsSortBy(sort.labelIn(context)),
              style: TextStyle(fontSize: 12, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// I nomi delle scelte nella lingua dell'interfaccia: `projects_view_config`
/// resta Dart puro, e tiene i nomi italiani in `label`.
extension ProjectsLayoutLabel on ProjectsLayout {
  String labelIn(BuildContext context) =>
      context.l10n.projectsLayout(name, label);
}

extension ProjectsSortLabel on ProjectsSort {
  String labelIn(BuildContext context) =>
      context.l10n.projectsSort(name, label);
}

extension ProjectsDensityLabel on ProjectsDensity {
  String labelIn(BuildContext context) =>
      context.l10n.projectsDensity(name, label);
}

/// L'invito sul suo vetro, dove non c'è già la cornice di un widget.
class _InviteCard extends StatelessWidget {
  const _InviteCard();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      color: HudTheme.panel.withValues(alpha: 0.55),
      border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
    ),
    child: const FirstProjectInvite(),
  );
}

/// Qualche cosa da creare, una per scaffale: un tocco apre il percorso già
/// su quella. Il resto della galleria è dietro «Nuovo progetto».
class _StartWith extends StatelessWidget {
  const _StartWith();

  static const _ids = ['reel', 'post', 'logo', 'site', 'telegram-bot', 'free'];
  static const double _gap = 10;

  /// Tutte in fila, o a metà, o in coppia: mai una sola a capo.
  static int _columns(double width) => width >= 980
      ? 6
      : width >= 460
      ? 3
      : width >= 290
      ? 2
      : 1;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = _columns(box.maxWidth);
      // In una fila sola c'è posto anche per la riga che la spiega.
      final dense = columns < 6;
      final height = OutcomeCard.heightOf(context, dense: dense);
      final width = (box.maxWidth - _gap * (columns - 1)) / columns;
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [
          for (final id in _ids)
            if (outcomeById(id) case final outcome?)
              SizedBox(
                width: width.floorToDouble(),
                height: height,
                child: OutcomeCard(
                  key: ValueKey('projects.start.$id'),
                  outcome: outcome,
                  dense: dense,
                  onTap: () => unawaited(
                    NewProjectWizard.show(context, outcome: outcome),
                  ),
                ),
              ),
        ],
      );
    },
  );
}
