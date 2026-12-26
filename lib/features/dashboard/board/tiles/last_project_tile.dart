// «Ultimo progetto», la finestra accesa (spec 2026-10-26-dashboard-board §4.1,
// §4.4 e §6.1): il progetto su cui eri, col suo logo e il suo nome in grande,
// dove eri rimasto e un gesto per tornarci. La luce si accende solo quando un
// agente lavora lì, o ha finito dopo l'ultima occhiata.
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/contrast.dart';
import '../../../../core/widgets/project_logo.dart';
import '../../../ai_assistant/models/background_task.dart';
import '../../../ai_assistant/services/project_identity_service.dart';
import '../../controllers/projects_provider.dart';
import '../../controllers/run_overlay_providers.dart';
import '../../providers/last_project.dart';
import '../../providers/project_can_run_provider.dart';
import '../../providers/project_card_identity_provider.dart';
import '../../providers/recent_projects.dart';
import '../../services/project_words.dart';
import '../../services/workspace_scanner.dart';
import '../../widgets/hud/hud_theme.dart';
import '../../widgets/hud/projects_panel.dart' show rescanProjects;
import '../../widgets/new_project/new_project_button.dart';
import '../../widgets/project_face.dart';
import '../tile_frame.dart';
import 'project_actions.dart';

/// Il widget «Ultimo progetto»: il progetto di [lastProjectProvider], o lo
/// stato che dice cosa fare quando non ce n'è uno.
class LastProjectTile extends ConsumerStatefulWidget {
  const LastProjectTile({super.key});

  /// Il campo breve di «Agente».
  static const agentFieldKey = ValueKey('lastProject.agentField');

  /// Sotto questa larghezza del contenuto i bottoni secondari tengono la
  /// sola icona: alla dimensione minima (536 px) le etichette chiederebbero
  /// due righe.
  static const double labelsMinWidth = 600;

  @override
  ConsumerState<LastProjectTile> createState() => _LastProjectTileState();
}

String _title(BuildContext context) =>
    context.l10n.boardTileLabel('lastProject', 'Ultimo progetto');

/// Un compito dell'agente in coda, al lavoro o in attesa nel progetto:
/// «Apri» porta anche lì (spec §4.4.2).
bool _agentAtWork(ProjectActivity? activity) =>
    activity?.kind == ActivityKind.agentTask &&
    const {
      TaskStatus.queued,
      TaskStatus.running,
      TaskStatus.needsInput,
    }.contains(activity!.taskStatus);

/// Corpo: 13, interlinea 1,45, bianco al 75 %.
final TextStyle _body = TextStyle(
  fontSize: 13,
  height: 1.45,
  color: Colors.white.withValues(alpha: 0.75),
);

/// Secondario: 12, bianco al 60 %.
final TextStyle _secondary = TextStyle(
  fontSize: 12,
  height: 1.45,
  color: Colors.white.withValues(alpha: 0.60),
);

class _LastProjectTileState extends ConsumerState<LastProjectTile> {
  /// Il progetto per cui il campo «Agente» è aperto al posto dei bottoni;
  /// un altro progetto sul widget riporta i bottoni.
  String? _askingFor;
  final _prompt = TextEditingController();

  /// Il progetto mostrato all'ultima costruzione: quando cambia, il campo
  /// «Agente» si chiude e il suo testo si perde, così un compito scritto
  /// per un progetto non finisce mai in coda sotto un altro.
  String? _shownPath;

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  /// [project] sul widget, timbrato `picked`: è anche l'occhiata che spegne
  /// la luce.
  void _pick(WorkspaceProject project) => unawaited(
    ref
        .read(recentProjectsProvider.notifier)
        .stamp(project.path, why: RecentWhy.picked),
  );

  /// Il campo «Agente» per [project], sempre vuoto quando si apre.
  void _openField(WorkspaceProject project) {
    _prompt.clear();
    setState(() => _askingFor = project.path);
  }

  void _closeField() {
    _prompt.clear();
    setState(() => _askingFor = null);
  }

  Future<void> _submit(WorkspaceProject project, String text) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    final id = await ProjectActions.enqueueAgent(context, ref, project, text);
    if (id == null) return;
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.lastProjectQueued(project.title))),
    );
    if (mounted) _closeField();
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(workspaceProjectsProvider);
    final last = ref.watch(lastProjectProvider);

    // Un altro progetto sul widget (o nessuno): il campo «Agente» e il suo
    // testo erano del precedente. Il campo ancora montato è un discendente,
    // quindi svuotarlo qui non sporca nessun altro widget.
    final shownPath = last?.project.path;
    if (shownPath != _shownPath) {
      _shownPath = shownPath;
      _askingFor = null;
      if (_prompt.text.isNotEmpty) _prompt.clear();
    }

    if (!projects.hasValue) {
      return _calm(
        projects.hasError
            ? _Unreadable(onRetry: () => rescanProjects(ref))
            : Text(context.l10n.projectsLoading, style: _body),
      );
    }
    if (projects.requireValue.isEmpty) return _calm(const _NoProjects());
    if (last == null) {
      return _calm(
        _NothingYet(
          modified:
              ref.watch(recentlyModifiedProjectsProvider).valueOrNull ??
              const [],
          all: projects.requireValue,
          onPick: _pick,
        ),
      );
    }

    final project = last.project;
    final identity = ref
        .watch(projectCardIdentityProvider(project.path))
        .valueOrNull;
    // Un progetto di file si apre: niente da avviare, niente grafo.
    final files = project.madeOfFiles;
    final canRunCheck = files
        ? const AsyncData(false)
        : ref.watch(projectCanRunProvider(project.path));
    final canRun = canRunCheck.valueOrNull == true;
    // Finché il controllo non risponde il posto di «Avvia» resta tenuto:
    // gli altri bottoni non si spostano quando la risposta arriva.
    final canRunPending = canRunCheck.isLoading && !canRunCheck.hasValue;
    final now = ref.watch(runClockProvider).valueOrNull ?? DateTime.now();
    final activity = last.activity;

    final kind = project.whatInFullIn(context.l10n);
    final when = activity == null
        ? kind
        : '$kind · ${formatLeftOffWhen(activity.at, now: now)}';
    final description = project.description?.trim() ?? '';

    return TileFrame(
      title: _title(context),
      lit: last.lit,
      onTap: () => _pick(project),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LogoWash(project: project, identity: identity),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          project.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                            color: TileFrame.titleColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          when,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _secondary.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: _body,
                          ),
                        ],
                        if (activity != null) ...[
                          const SizedBox(height: 4),
                          // Dove eri rimasto: la frase che conta. Viola
                          // tenue finché un agente lavora (mai viola come
                          // testo sul vetro).
                          Text(
                            leftOffLine(activity, now: now),
                            style: _body.copyWith(
                              color: last.working
                                  ? HudTheme.violetSoft
                                  : TileFrame.titleColor,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_askingFor == project.path)
                _agentField(project)
              else
                _buttons(
                  last,
                  canRun: canRun,
                  canRunPending: canRunPending,
                  labels: box.maxWidth >= LastProjectTile.labelsMinWidth,
                ),
              if (last.recents.isNotEmpty) ...[
                const SizedBox(height: 14),
                _ProjectChips(
                  label: context.l10n.lastProjectRecent,
                  projects: last.recents,
                  onPick: _pick,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Il widget senza progetto da mostrare: niente luce, niente tocco.
  Widget _calm(Widget body) => TileFrame(
    title: _title(context),
    child: SingleChildScrollView(child: body),
  );

  /// «Apri», l'unico pulsante pieno; gli altri restano quieti, con
  /// l'etichetta se c'è posto e altrimenti la sola icona. Con
  /// [canRunPending] il posto di «Avvia» è tenuto da un suo doppio
  /// invisibile.
  Widget _buttons(
    LastProject last, {
    required bool canRun,
    required bool canRunPending,
    required bool labels,
  }) {
    final project = last.project;
    final quiet = Colors.white.withValues(alpha: 0.75);

    /// Un bottone secondario; senza [onPressed] è spento e senza tooltip.
    Widget secondaryButton(
      IconData icon,
      String label,
      VoidCallback? onPressed,
    ) => labels
        ? TextButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 16),
            label: Text(label),
            style: TextButton.styleFrom(
              foregroundColor: quiet,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          )
        : IconButton(
            onPressed: onPressed,
            tooltip: onPressed == null ? null : label,
            icon: Icon(icon, size: 18),
            color: quiet,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          );

    final secondary = <(IconData, String, VoidCallback)>[
      if (canRun)
        (
          AppIcons.play,
          context.l10n.projectStart,
          () => ProjectActions.run(context, ref, project),
        ),
      (
        AppIcons.chat,
        context.l10n.lastProjectChat,
        () => ProjectActions.chat(context, ref, project),
      ),
      (AppIcons.ai, context.l10n.lastProjectAgent, () => _openField(project)),
      (
        AppIcons.folderOpen,
        context.l10n.lastProjectFolder,
        () => ProjectActions.openFolder(context, ref, project),
      ),
      if (!project.madeOfFiles)
        (
          AppIcons.network,
          context.l10n.lastProjectGraph,
          () => ProjectActions.openGraph(context, ref, project),
        ),
    ];
    return Wrap(
      spacing: labels ? 4 : 0,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilledButton(
            onPressed: () => ProjectActions.open(
              context,
              ref,
              project,
              agentInProgress: _agentAtWork(last.activity),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: HudTheme.accent,
              foregroundColor: onColor(HudTheme.accent),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(context.l10n.commonOpen),
          ),
        ),
        // Il posto di «Avvia» mentre il controllo gira: stessa misura, ma
        // spento, invisibile, fuori dal fuoco e dalla semantica, intoccabile.
        if (canRunPending)
          Visibility(
            visible: false,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: secondaryButton(
              AppIcons.play,
              context.l10n.projectStart,
              null,
            ),
          ),
        for (final (icon, label, onPressed) in secondary)
          secondaryButton(icon, label, onPressed),
      ],
    );
  }

  /// «Agente»: una riga per il compito; Invio lo accoda, Esc chiude.
  Widget _agentField(WorkspaceProject project) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _closeField},
    child: TextField(
      key: LastProjectTile.agentFieldKey,
      controller: _prompt,
      autofocus: true,
      textInputAction: TextInputAction.send,
      // Invio su un campo vuoto non fa niente e lascia il fuoco dov'è.
      onEditingComplete: () {},
      onSubmitted: (text) => _submit(project, text),
      style: _body.copyWith(color: TileFrame.titleColor),
      cursorColor: HudTheme.accent,
      decoration: InputDecoration(
        isDense: true,
        hintText: context.l10n.lastProjectAskHint(project.title),
        hintStyle: _secondary,
        prefixIcon: Icon(
          AppIcons.ai,
          size: 16,
          color: Colors.white.withValues(alpha: 0.6),
        ),
        suffixIcon: IconButton(
          onPressed: _closeField,
          tooltip: context.l10n.commonClose,
          icon: Icon(
            AppIcons.close,
            size: 16,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.04),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HudTheme.accent.withValues(alpha: 0.6)),
        ),
      ),
    ),
  );
}

/// Il logo del progetto, 48 px, sopra un velo del suo colore primario: la
/// finestra illuminata dall'identità del Kit. Il velo è solo decorazione,
/// mai sotto un testo.
class _LogoWash extends StatelessWidget {
  const _LogoWash({required this.project, required this.identity});

  final WorkspaceProject project;
  final ProjectIdentity? identity;

  @override
  Widget build(BuildContext context) {
    final wash =
        identity?.primary.color.withValues(alpha: 0.16) ??
        Colors.white.withValues(alpha: 0.05);
    return Container(
      width: 64,
      height: 64,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: wash,
        borderRadius: BorderRadius.circular(16),
      ),
      child: ProjectFace(project: project, size: 48),
    );
  }
}

/// Fino a 4 progetti come chip: un tocco mette quel progetto sul widget.
class _ProjectChips extends StatelessWidget {
  const _ProjectChips({
    required this.label,
    required this.projects,
    required this.onPick,
  });

  final String label;
  final List<WorkspaceProject> projects;
  final ValueChanged<WorkspaceProject> onPick;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(label, style: _secondary),
        for (final project in projects.take(4))
          _ProjectChip(project: project, onTap: () => onPick(project)),
      ],
    );
  }
}

class _ProjectChip extends ConsumerWidget {
  const _ProjectChip({required this.project, required this.onTap});

  final WorkspaceProject project;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radius = BorderRadius.circular(10);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: radius,
            border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ProjectLogo(
                projectPath: project.path,
                title: project.title,
                identity: ref
                    .watch(projectCardIdentityProvider(project.path))
                    .valueOrNull,
                size: 16,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  project.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body.copyWith(fontSize: 12, height: 1.2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Nessun progetto ancora visto: una domanda in grande, cosa fare, e i
/// progetti da cui ripartire. Prima era una riga sola in un widget alto
/// quattro: il primo sguardo sulla plancia cadeva su un vuoto. Senza
/// progetti toccati di recente sul disco i chip propongono i primi della
/// cartella: un tocco, e il widget ha il suo progetto.
class _NothingYet extends StatelessWidget {
  const _NothingYet({
    required this.modified,
    required this.all,
    required this.onPick,
  });

  final List<WorkspaceProject> modified;
  final List<WorkspaceProject> all;
  final ValueChanged<WorkspaceProject> onPick;

  @override
  Widget build(BuildContext context) {
    final picks = modified.isNotEmpty ? modified : all;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.l10n.lastProjectWelcome,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            height: 1.2,
            color: TileFrame.titleColor,
          ),
        ),
        const SizedBox(height: 6),
        Text(context.l10n.lastProjectEmpty, style: _body),
        if (picks.isNotEmpty) ...[
          const SizedBox(height: 16),
          _ProjectChips(
            label: modified.isNotEmpty
                ? context.l10n.lastProjectRecentlyChanged
                : context.l10n.lastProjectYourProjects,
            projects: picks,
            onPick: onPick,
          ),
        ],
      ],
    );
  }
}

/// Nessun progetto nelle cartelle: la porta è crearne uno.
class _NoProjects extends StatelessWidget {
  const _NoProjects();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.l10n.projectsNoneYet.withKeys, style: _body),
        const SizedBox(height: 12),
        const NewProjectButton(large: true),
      ],
    );
  }
}

/// Le cartelle dei progetti non si leggono: lo dice, e offre di riprovare.
class _Unreadable extends StatelessWidget {
  const _Unreadable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.l10n.projectsReadError, style: _body),
        const SizedBox(height: 8),
        TextButton(
          onPressed: onRetry,
          style: TextButton.styleFrom(foregroundColor: HudTheme.accent),
          child: Text(context.l10n.commonRetry),
        ),
      ],
    );
  }
}
