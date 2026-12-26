// La scheda e la riga di un progetto nel widget «Progetti» (spec
// 2026-10-26-dashboard-board §6.2): logo, nome, tipo, descrizione, ultima
// attività, stato git, dimensione e verdetto dell'ultima esecuzione
// dell'agente; «Avvia» solo dove si avvia, e un menu ⋯. Ogni dato si legge
// pigro, solo per le schede che si vedono.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/theme/contrast.dart';
import '../../../../ai_assistant/knowledge/agent_runs_provider.dart';
import '../../../../ai_assistant/models/run_verdict.dart';
import '../../../controllers/run_overlay_providers.dart';
import '../../../providers/last_project.dart';
import '../../../providers/project_can_run_provider.dart';
import '../../../providers/project_git_facts_provider.dart';
import '../../../providers/project_size_provider.dart';
import '../../../services/project_words.dart';
import '../../../services/workspace_scanner.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../../../widgets/hud/projects_panel.dart'
    show remoteProjectOpenerProvider;
import '../../../widgets/project_face.dart';
import '../../../widgets/rename_project_dialog.dart';
import '../project_actions.dart';
import 'projects_view_config.dart';

/// Nome: 13, w600, bianco al 92 %.
final TextStyle _name = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w600,
  color: Colors.white.withValues(alpha: 0.92),
);

/// Corpo: 13, interlinea 1,45, bianco al 75 %.
final TextStyle _body = TextStyle(
  fontSize: 13,
  height: 1.45,
  color: Colors.white.withValues(alpha: 0.75),
);

/// Secondario: 12, bianco al 60 %, cifre tabulari.
final TextStyle _secondary = TextStyle(
  fontSize: 12,
  color: Colors.white.withValues(alpha: 0.60),
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// Apre [p]: nella finestra staccata lo chiede alla plancia, altrove apre la
/// sua pagina (dopo aver guardato che la cartella ci sia ancora).
void _open(BuildContext context, WidgetRef ref, WorkspaceProject p) {
  final remote = ref.read(remoteProjectOpenerProvider);
  if (remote != null) {
    remote(p);
  } else {
    unawaited(ProjectActions.open(context, ref, p));
  }
}

/// «Avvia»: la pagina del progetto lo avvia su Linux. Mai nella finestra
/// staccata ([_RunSlot]).
void _run(BuildContext context, WidgetRef ref, WorkspaceProject p) =>
    unawaited(ProjectActions.run(context, ref, p));

/// L'ultima attività del progetto a [path], breve («aperto ieri»); null se
/// non ne ha. Solo dove la lista non è staccata.
String? _activityOf(WidgetRef ref, String path) {
  final activity = ref.watch(projectActivityProvider.select((m) => m[path]));
  if (activity == null) return null;
  final now = ref.watch(runClockProvider).valueOrNull ?? DateTime.now();
  return activityLabel(activity, now: now);
}

/// Il verdetto dell'ultima esecuzione dell'agente sul progetto a [path].
/// Solo dove la lista non è staccata.
RunVerdict? _verdictOf(WidgetRef ref, String path) => ref.watch(
  agentRunsProvider.select((runs) => lastRunIn(runs, path)?.verdict),
);

/// «2 modifiche», «1 modifica».
String _changesLabel(BuildContext context, int changes) =>
    context.l10n.projectChanges(changes);

/// Una scheda o una riga che si tocca: l'inchiostro sopra il vetro.
class _Tappable extends StatelessWidget {
  const _Tappable({
    required this.radius,
    required this.onTap,
    required this.child,
  });

  final double radius;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: child,
      ),
    );
  }
}

/// La scheda di un progetto nella griglia. Comoda: logo 34, descrizione su
/// due righe e i fatti su due righe sotto ([_Facts]); compatta: logo 24,
/// niente descrizione e i fatti su una riga sola. Dove non è
/// [detachable] (la finestra staccata, un altro processo) non dice
/// l'attività né il verdetto: leggerli costruirebbe là una seconda coda
/// dell'agente e un secondo grafo della conoscenza.
class ProjectCard extends ConsumerWidget {
  const ProjectCard({
    super.key,
    required this.project,
    required this.density,
    this.detachable = true,
  });

  final WorkspaceProject project;
  final ProjectsDensity density;
  final bool detachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compact = density == ProjectsDensity.compact;
    final description = project.description?.trim() ?? '';
    final radius = BorderRadius.circular(12);
    return _Tappable(
      radius: 12,
      onTap: () => _open(context, ref, project),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: radius,
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ProjectFace(project: project, size: compact ? 24 : 34),
                const SizedBox(width: 10),
                Expanded(
                  child: _NameAndKind(project: project, stacked: !compact),
                ),
                _RunSlot(project: project, keepWidth: false),
                _ProjectMenu(project: project, detachable: detachable),
              ],
            ),
            if (compact) ...[
              const Spacer(),
              _Facts(project: project, compact: true, detachable: detachable),
            ] else ...[
              const SizedBox(height: 6),
              // Due righe da 13 × 1,45 (37,7 px) nei 40 che restano dei 122
              // interni, sotto la riga del nome (34) e sopra i fatti (38).
              Expanded(
                child: Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _body,
                ),
              ),
              const SizedBox(height: 4),
              _Facts(project: project, compact: false, detachable: detachable),
            ],
          ],
        ),
      ),
    );
  }
}

/// Il nome e il distintivo del tipo: il distintivo resta sempre (al più
/// largo 96), il nome si accorcia coi puntini prima di lui.
class _NameAndKind extends StatelessWidget {
  const _NameAndKind({required this.project, required this.stacked});

  final WorkspaceProject project;

  /// Dove c'è l'altezza (la scheda comoda), cosa fa il progetto sta sotto il
  /// nome: «Reel o storia» accanto lo ridurrebbe a tre lettere.
  final bool stacked;

  static const double _gap = 6;
  static const double _badgeMax = 96;

  @override
  Widget build(BuildContext context) {
    if (stacked && (project.madeOfFiles || project.makes != null)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            project.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _name.copyWith(height: 1.15),
          ),
          Text(
            project.whatInFullIn(context.l10n),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _secondary.copyWith(height: 1.15),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Flexible(
            child: Text(
              project.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _name,
            ),
          ),
          const SizedBox(width: _gap),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(0, math.min(_badgeMax, box.maxWidth - _gap)),
            ),
            child: _KindBadge(what: project.whatIn(context.l10n)),
          ),
        ],
      ),
    );
  }
}

class _KindBadge extends StatelessWidget {
  const _KindBadge({required this.what});

  /// Cosa fa il progetto, o la sua tecnologia ([WorkspaceProjectWords]).
  final String what;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Text(
        what,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

/// «Avvia», solo dove c'è qualcosa da avviare. Finché la risposta non
/// arriva il suo posto resta tenuto da un doppio spento e invisibile, fuori
/// dal fuoco e dalla semantica: il nome non si riaccorcia quando arriva.
/// Con [keepWidth] (la riga della lista, a colonne) il posto resta anche
/// dove non si avvia.
///
/// Nella finestra staccata non c'è: lì non c'è runner, e la plancia
/// aprirebbe soltanto la pagina, che è già quello che fa «Apri». Un
/// pulsante che dice «Avvia» e non avvia non si mostra.
class _RunSlot extends ConsumerWidget {
  const _RunSlot({required this.project, required this.keepWidth});

  final WorkspaceProject project;
  final bool keepWidth;

  static const double size = 32;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final empty = keepWidth
        ? const SizedBox(width: size)
        : const SizedBox.shrink();
    if (ref.watch(remoteProjectOpenerProvider) != null) return empty;
    // Un progetto di file si apre: quello che sa eseguire è un passo del
    // lavoro, e sta nella sua pagina.
    if (project.madeOfFiles) return empty;
    final check = ref.watch(projectCanRunProvider(project.path));
    Widget button({required bool enabled}) => IconButton(
      onPressed: enabled ? () => _run(context, ref, project) : null,
      tooltip: enabled ? context.l10n.projectStart : null,
      icon: const Icon(AppIcons.play, size: 18),
      color: HudTheme.ok,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: size, height: size),
      // 32 px on every platform: a padded 48 px target would not fit the
      // compact card (88 px).
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    );
    if (check.valueOrNull == true) return button(enabled: true);
    if (check.isLoading && !check.hasValue) {
      return Visibility(
        visible: false,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: button(enabled: false),
      );
    }
    return empty;
  }
}

enum _CardAction { open, chat, rename, folder, graph }

/// ⋯: «Apri», «Chat nel progetto», «Cambia nome», «Apri la cartella»,
/// «Grafo del codice».
/// Nella finestra staccata restano «Apri» (lo chiede alla plancia) e «Apri
/// la cartella»: chat e grafo vivono nella finestra principale.
class _ProjectMenu extends ConsumerWidget {
  const _ProjectMenu({required this.project, required this.detachable});

  final WorkspaceProject project;
  final bool detachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<_CardAction>(
      tooltip: context.l10n.projectActions,
      onSelected: (action) => switch (action) {
        _CardAction.open => _open(context, ref, project),
        _CardAction.chat => unawaited(
          ProjectActions.chat(context, ref, project),
        ),
        _CardAction.rename => unawaited(
          renameProject(context, ref, project.path),
        ),
        _CardAction.folder => unawaited(
          ProjectActions.openFolder(context, ref, project),
        ),
        _CardAction.graph => unawaited(
          ProjectActions.openGraph(context, ref, project),
        ),
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _CardAction.open,
          child: Text(context.l10n.commonOpen),
        ),
        if (detachable)
          PopupMenuItem(
            value: _CardAction.chat,
            child: Text(context.l10n.projectChatIn),
          ),
        if (detachable && canRenameProject(project.path))
          PopupMenuItem(
            value: _CardAction.rename,
            child: Text(context.l10n.prnTitle),
          ),
        PopupMenuItem(
          value: _CardAction.folder,
          child: Text(context.l10n.projectOpenFolder),
        ),
        if (detachable && !project.madeOfFiles)
          PopupMenuItem(
            value: _CardAction.graph,
            child: Text(context.l10n.projectCodeGraph),
          ),
      ],
      child: SizedBox.square(
        dimension: _RunSlot.size,
        child: Icon(
          AppIcons.moreHorizontal,
          size: 18,
          color: Colors.white.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

/// I fatti sotto la descrizione. Comoda: due righe, la prima con l'ultima
/// attività · le modifiche · i commit da spingere (che cadono da destra solo
/// se nemmeno lei ci sta), la seconda con la dimensione a sinistra e il
/// verdetto dell'ultima esecuzione a destra. Compatta: una riga sola, tenuta
/// per priorità: verdetto, dimensione, modifiche, commit da spingere,
/// attività. Un fatto che non ci sta non si costruisce affatto: quello che
/// si trova è quello che si vede, e la dimensione che una scheda non può
/// mostrare non si misura (niente `du`).
class _Facts extends ConsumerWidget {
  const _Facts({
    required this.project,
    required this.compact,
    required this.detachable,
  });

  final WorkspaceProject project;
  final bool compact;
  final bool detachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = project.path;
    final activity = detachable ? _activityOf(ref, path) : null;
    // Le modifiche da salvare parlano a chi scrive codice.
    final git = project.madeOfFiles
        ? null
        : ref.watch(projectGitFactsProvider(path)).valueOrNull;
    final changes = git?.changes;
    final ahead = git?.ahead;
    final verdict = detachable ? _verdictOf(ref, path) : null;

    final activityFact = activity == null ? null : _Fact.text(activity);
    final changesFact = changes == null
        ? null
        : _Fact.text(_changesLabel(context, changes));
    final aheadFact = ahead == null || ahead <= 0
        ? null
        : _Fact.text(
            '↑ $ahead',
            style: _secondary.copyWith(
              fontFamily: 'monospace',
              color: HudTheme.accentGlow,
            ),
          );
    // Il suo posto è quello della dimensione più larga che può dire: la riga
    // non si muove quando arriva la misura.
    final size = _Fact(
      sample: _sizeSample,
      style: _sizeMeasure,
      child: DefaultTextStyle.merge(
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        child: ProjectSizeText(path: path),
      ),
    );
    final chip = verdict == null
        ? null
        : _Fact(
            sample: verdict.label,
            style: _chipMeasure,
            extra: _VerdictChip.chrome,
            maxWidth: _VerdictChip.maxWidth,
            child: _VerdictChip(verdict: verdict),
          );

    if (compact) {
      return _FitLine(
        height: 20,
        trailing: chip,
        facts: [
          if (activityFact != null) (rank: 4, fact: activityFact),
          if (changesFact != null) (rank: 2, fact: changesFact),
          if (aheadFact != null) (rank: 3, fact: aheadFact),
          (rank: 1, fact: size),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FitLine(
          height: 18,
          firstShrinks: true,
          facts: [
            if (activityFact != null) (rank: 0, fact: activityFact),
            if (changesFact != null) (rank: 1, fact: changesFact),
            if (aheadFact != null) (rank: 2, fact: aheadFact),
          ],
        ),
        const SizedBox(height: 2),
        _FitLine(height: 18, trailing: chip, facts: [(rank: 0, fact: size)]),
      ],
    );
  }
}

/// La dimensione più larga che [ProjectSizeText] dice («1023.9 MB»), e il
/// suo stile, per misurarla.
const String _sizeSample = '1023.9 MB';
const TextStyle _sizeMeasure = TextStyle(
  fontFamily: 'monospace',
  fontSize: 12,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Lo stile del testo di [_VerdictChip], per misurarlo.
const TextStyle _chipMeasure = TextStyle(fontSize: 11);

/// « · », fra due fatti di una riga.
const String _dot = ' · ';

/// Quanto è largo [text] in [style] qui: sotto lo stile di default e la
/// scala del testo di questo contesto, come lo disegnerebbe un [Text].
double _textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Un fatto di una riga: il widget che lo dice e quanto posto prende
/// ([sample] in [style], più [extra] per margine e bordo, al più
/// [maxWidth]).
class _Fact {
  const _Fact({
    required this.child,
    required this.sample,
    required this.style,
    this.extra = 0,
    this.maxWidth = double.infinity,
  });

  /// [text] in [style] (il secondario se manca), su una riga.
  factory _Fact.text(String text, {TextStyle? style}) {
    final s = style ?? _secondary;
    return _Fact(
      sample: text,
      style: s,
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: s),
    );
  }

  final Widget child;
  final String sample;
  final TextStyle style;
  final double extra;
  final double maxWidth;

  double widthIn(BuildContext context) =>
      math.min(maxWidth, _textWidth(context, sample, style) + extra);
}

/// Una riga di fatti alta [height]: [facts] da sinistra a destra, separati
/// da « · », e [trailing] in fondo a destra. [trailing] resta sempre; poi i
/// fatti restano per rango (0 per primo) finché ciascuno ci sta, e il primo
/// che non ci sta chiude la riga: lui e quelli di rango dopo di lui restano
/// fuori dall'albero, non tagliati né nascosti. Con [firstShrinks] il primo
/// per rango resta anche se da solo è troppo largo, accorciato coi puntini.
class _FitLine extends StatelessWidget {
  const _FitLine({
    required this.height,
    required this.facts,
    this.trailing,
    this.firstShrinks = false,
  }) : assert(!firstShrinks || trailing == null);

  final double height;
  final List<({int rank, _Fact fact})> facts;
  final _Fact? trailing;
  final bool firstShrinks;

  /// Fra l'ultimo fatto e [trailing].
  static const double _gap = 8;

  /// Posto lasciato libero: una misura sbagliata di un pelo non trabocca.
  static const double _slack = 0.5;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final room = box.maxWidth;
          final end = trailing;
          final endWidth = end == null
              ? 0.0
              : math.min(end.widthIn(context), room);
          final dot = _textWidth(context, _dot, _secondary);
          final byRank = [...facts]..sort((a, b) => a.rank - b.rank);
          final kept = <_Fact>{};
          var used = 0.0;
          var shrink = false;
          for (final (rank: _, :fact) in byRank) {
            final next =
                used + (kept.isEmpty ? 0 : dot) + fact.widthIn(context);
            final total = next + (end == null ? 0 : _gap + endWidth);
            if (total <= room - _slack) {
              kept.add(fact);
              used = next;
              continue;
            }
            if (kept.isEmpty && firstShrinks) {
              kept.add(fact);
              shrink = true;
            }
            break;
          }
          final shown = [
            for (final (rank: _, :fact) in facts)
              if (kept.contains(fact)) fact,
          ];
          return Row(
            children: [
              for (final (i, fact) in shown.indexed) ...[
                if (i > 0) Text(_dot, style: _secondary),
                if (shrink) Flexible(child: fact.child) else fact.child,
              ],
              if (end != null) ...[
                const Spacer(),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.min(end.maxWidth, room),
                  ),
                  child: end.child,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Il verdetto dell'ultima esecuzione dell'agente: «passata» in verde,
/// «passata con riserva» e «bloccata» in ambra, «fallita» piena, col testo
/// nel colore che il pieno chiede.
class _VerdictChip extends StatelessWidget {
  const _VerdictChip({required this.verdict});

  final RunVerdict verdict;

  /// Il margine (6 per lato) e il bordo (1 per lato) attorno al testo.
  static const double chrome = 14;
  static const double maxWidth = 132;

  @override
  Widget build(BuildContext context) {
    final hue = switch (verdict) {
      RunVerdict.passed => HudTheme.ok,
      RunVerdict.passedWithConditions || RunVerdict.blocked => HudTheme.amber,
      RunVerdict.failed => HudTheme.danger,
    };
    final filled = verdict == RunVerdict.failed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: filled ? hue : hue.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: hue.withValues(alpha: filled ? 1 : 0.4)),
      ),
      child: Text(
        verdict.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: filled ? onColor(HudTheme.danger) : hue,
        ),
      ),
    );
  }
}

/// Le colonne della lista che ci stanno in [width]: il nome e la dimensione
/// sempre, le altre da una larghezza in su; attività e verdetto mai nella
/// finestra staccata.
({bool kind, bool activity, bool changes, bool verdict}) _columnsFor(
  double width, {
  required bool detachable,
}) => (
  kind: width >= 732,
  activity: detachable && width >= 520,
  changes: width >= 400,
  verdict: detachable && width >= 852,
);

/// «Estensione del browser» intero, e un po' d'aria prima dell'attività.
const double _kindWidth = 168;
const double _activityWidth = 112;
const double _changesWidth = 84;
const double _sizeWidth = 80;
const double _verdictWidth = 120;

/// Il margine orizzontale di una riga e della sua testata.
const EdgeInsets _rowPadding = EdgeInsets.symmetric(horizontal: 8);

/// La riga di un progetto nella lista: le stesse informazioni della scheda,
/// in colonne allineate alla testata ([ProjectListHeader]).
class ProjectRow extends ConsumerWidget {
  const ProjectRow({
    super.key,
    required this.project,
    required this.density,
    this.detachable = true,
  });

  final WorkspaceProject project;
  final ProjectsDensity density;
  final bool detachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compact = density == ProjectsDensity.compact;
    final description = project.description?.trim() ?? '';
    return LayoutBuilder(
      builder: (context, box) {
        final columns = _columnsFor(box.maxWidth, detachable: detachable);
        return _Tappable(
          radius: 10,
          onTap: () => _open(context, ref, project),
          child: Padding(
            padding: _rowPadding,
            child: Row(
              children: [
                ProjectFace(project: project, size: compact ? 20 : 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        project.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _name,
                      ),
                      if (!compact && description.isNotEmpty)
                        Text(
                          description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _secondary,
                        ),
                    ],
                  ),
                ),
                if (columns.kind)
                  SizedBox(
                    width: _kindWidth,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _KindBadge(what: project.whatIn(context.l10n)),
                      ),
                    ),
                  ),
                if (columns.activity)
                  SizedBox(
                    width: _activityWidth,
                    child: _ActivityCell(path: project.path),
                  ),
                if (columns.changes)
                  SizedBox(
                    width: _changesWidth,
                    child: project.madeOfFiles
                        ? null
                        : _ChangesCell(path: project.path),
                  ),
                SizedBox(
                  width: _sizeWidth,
                  child: ProjectSizeText(path: project.path),
                ),
                if (columns.verdict)
                  SizedBox(
                    width: _verdictWidth,
                    child: _VerdictCell(path: project.path),
                  ),
                _RunSlot(project: project, keepWidth: true),
                _ProjectMenu(project: project, detachable: detachable),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ActivityCell extends ConsumerWidget {
  const _ActivityCell({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Text(
    _activityOf(ref, path) ?? '—',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _secondary,
  );
}

/// Le modifiche, e i commit da spingere quando ce ne sono: «2  ↑ 2».
class _ChangesCell extends ConsumerWidget {
  const _ChangesCell({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final git = ref.watch(projectGitFactsProvider(path)).valueOrNull;
    final ahead = git?.ahead ?? 0;
    return Row(
      children: [
        Icon(
          AppIcons.gitBranch,
          size: 12,
          color: Colors.white.withValues(alpha: 0.6),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${git?.changes ?? '—'}'),
                if (ahead > 0)
                  TextSpan(
                    text: '  ↑ $ahead',
                    style: TextStyle(color: HudTheme.accentGlow),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _secondary.copyWith(fontFamily: 'monospace'),
          ),
        ),
      ],
    );
  }
}

class _VerdictCell extends ConsumerWidget {
  const _VerdictCell({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verdict = _verdictOf(ref, path);
    return Align(
      alignment: Alignment.centerLeft,
      child: verdict == null ? null : _VerdictChip(verdict: verdict),
    );
  }
}

/// La testata della lista: «Nome», «Tipo», «Attività», «Modifiche» e
/// «Dimensione», allineate alle colonne di [ProjectRow]; un tocco ordina per
/// quella colonna.
class ProjectListHeader extends StatelessWidget {
  const ProjectListHeader({
    super.key,
    required this.sort,
    required this.onSort,
    this.detachable = true,
  });

  final ProjectsSort sort;
  final ValueChanged<ProjectsSort> onSort;
  final bool detachable;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = _columnsFor(box.maxWidth, detachable: detachable);
        Widget cell(String label, ProjectsSort by) => _HeaderCell(
          label: label,
          sorted: sort == by,
          onTap: () => onSort(by),
        );
        return Padding(
          padding: _rowPadding,
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: cell(context.l10n.projectsColName, ProjectsSort.name),
                ),
              ),
              if (columns.kind)
                SizedBox(
                  width: _kindWidth,
                  child: cell(context.l10n.projectsColKind, ProjectsSort.kind),
                ),
              if (columns.activity)
                SizedBox(
                  width: _activityWidth,
                  child: cell(
                    context.l10n.projectsColActivity,
                    ProjectsSort.recent,
                  ),
                ),
              if (columns.changes)
                SizedBox(
                  width: _changesWidth,
                  child: cell(
                    context.l10n.projectsColChanges,
                    ProjectsSort.changes,
                  ),
                ),
              SizedBox(
                width: _sizeWidth,
                child: cell(context.l10n.projectsColSize, ProjectsSort.size),
              ),
              if (columns.verdict) const SizedBox(width: _verdictWidth),
              // «Avvia» e ⋯.
              const SizedBox(width: _RunSlot.size * 2),
            ],
          ),
        );
      },
    );
  }
}

class _HeaderCell extends StatelessWidget {
  const _HeaderCell({
    required this.label,
    required this.sorted,
    required this.onTap,
  });

  final String label;
  final bool sorted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Colors.white.withValues(alpha: sorted ? 0.92 : 0.60);
    return Semantics(
      selected: sorted,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: sorted ? FontWeight.w600 : FontWeight.w400,
                    color: color,
                  ),
                ),
              ),
              if (sorted) ...[
                const SizedBox(width: 2),
                Icon(AppIcons.chevronDown, size: 12, color: color),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
