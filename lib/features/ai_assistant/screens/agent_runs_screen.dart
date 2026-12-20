import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/utils/relative_time.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/glass_chips.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../dashboard/widgets/hud/hud_background.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/controllers/run_overlay_providers.dart';
import '../knowledge/agent_runs_provider.dart';
import '../models/answer_stats.dart' show formatDurationMs;
import '../models/run_tone.dart';
import '../models/run_verdict.dart';
import '../services/agent_registry.dart';
import '../widgets/run_files_section.dart';
import '../observability/grafana_links.dart';
import '../observability/prom_history_line.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/knowledge_graph_controller.dart';
import '../knowledge/knowledge_graph_screen.dart';
import '../vault/vault_settings.dart';
import '../vault/widgets/obsidian_first_open_sheet.dart';
import '../vault/widgets/vault_notes.dart';
import '../../settings/settings_paths.dart';
import '../../settings/settings_tabs.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../routes/app_routes.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Run history screen: every agent run recorded in the knowledge graph —
/// inline and background, all outcomes — newest first, with per-run
/// drill-down. This is the observability face of the graph: the constellation
/// shows what was touched, this list shows how each run went.
///
/// Once the memory holds as many runs as it keeps (it prunes the oldest
/// past them), a line under the header says what Prometheus counted in 15
/// days, at least ([PromHistoryLine], F4 spec §7): the history beyond the
/// memory, while Prometheus answers.
class AgentRunsScreen extends ConsumerStatefulWidget {
  const AgentRunsScreen({super.key});

  @override
  ConsumerState<AgentRunsScreen> createState() => _AgentRunsScreenState();
}

/// Worth a second look: it broke, stopped short, or passed with a caveat.
bool runNeedsAttention(AgentRunInfo run) =>
    const {'failed', 'stopped', 'interrupted'}.contains(run.outcome) ||
    run.verdict == RunVerdict.failed ||
    run.verdict == RunVerdict.passedWithConditions;

class _AgentRunsScreenState extends ConsumerState<AgentRunsScreen> {
  /// Senza filtro, le run fallite si trovavano solo scorrendo tutta la
  /// storia a occhio.
  bool _onlyAttention = false;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(agentRunsProvider);
    final flagged = all.where(runNeedsAttention).length;
    final runs = _onlyAttention ? all.where(runNeedsAttention).toList() : all;
    // La memoria al tetto: più vecchie di così, le esecuzioni le conosce
    // solo Prometheus.
    final full =
        all.length >= ref.read(knowledgeGraphProvider.notifier).maxTaskNodes;

    return PageEscapeScope(
      child: Scaffold(
        body: HudBackground(
          child: SafeArea(
            child: Column(
              children: [
                _header(context, all.length),
                if (full) PromHistoryLine(memoryRuns: all.length),
                if (all.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    // Sul vetro anche nel tema chiaro: lì il chip era una
                    // pillola bianca, e quello scelto nero sul viola, 3,7:1.
                    child: GlassChipTheme(
                      child: Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text(context.l10n.runsAll),
                            selected: !_onlyAttention,
                            onSelected: (_) =>
                                setState(() => _onlyAttention = false),
                          ),
                          ChoiceChip(
                            label: Text(context.l10n.runsFlagged('$flagged')),
                            selected: _onlyAttention,
                            onSelected: (_) =>
                                setState(() => _onlyAttention = true),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: all.isEmpty
                      ? _EmptyState(
                          memoryPath: ref
                              .read(knowledgeGraphProvider.notifier)
                              .persistPath,
                        )
                      : runs.isEmpty
                      ? Center(
                          child: Text(
                            context.l10n.runsNoneFlagged,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          itemCount: runs.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => _RunRow(
                            run: runs[i],
                            onTap: () => showRunDetailSheet(
                              context,
                              ref,
                              runs[i].nodeId,
                              // Il Vicinato della run vive nel grafo della
                              // conoscenza: ci si va, già aperto su di lei.
                              onLocal: (id) => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      KnowledgeGraphScreen(localRoot: id),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int count) {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            const PageNavCluster(),
            const SizedBox(width: 4),
            // Il titolo cede lo spazio, non il resto della riga: a larghezza
            // fissa, su un telefono spingeva fuori schermo il conteggio e il
            // pulsante del dashboard.
            Expanded(
              child: PageTitle(
                child: Text(
                  context.l10n.runsTitle,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),
            Text(
              '$count',
              style: TextStyle(
                color: HudTheme.accent,
                fontFamily: 'monospace',
                fontSize: 11,
                letterSpacing: 1,
              ),
            ),
            const SizedBox(width: 4),
            // La storia oltre questa lista vive nel dashboard agenti di
            // Grafana: prima nessuna schermata lo apriva, l'unico link era
            // quello GPU dal chip della chat.
            IconButton(
              tooltip: context.l10n.runsGrafana,
              icon: const Icon(AppIcons.activity, size: 18),
              color: Colors.white70,
              onPressed: () =>
                  ref.read(grafanaLauncherProvider)(grafanaAgentsDashboard),
            ),
            if (ref.watch(vaultSupportedProvider)) _vaultButton(context),
          ],
        ),
      ),
    );
  }

  /// Le esecuzioni come vista del vault Obsidian (F6 spec §9.4): con il
  /// vault spento, o senza Obsidian, l'icona porta dove si accende — la
  /// scheda Strumenti, dove il vault sta accanto agli altri strumenti.
  Widget _vaultButton(BuildContext context) {
    final runs = ref.watch(vaultNotesProvider).valueOrNull?.runs;
    return IconButton(
      key: const ValueKey('agentRuns.vault'),
      tooltip: runs != null
          ? context.l10n.runsOpenObsidian
          : context.l10n.runsVaultWhere(kSettingsTools),
      icon: const Icon(AppIcons.vault, size: 18),
      color: Colors.white70,
      onPressed: () => runs != null
          ? openInObsidian(context, ref, runs)
          : AppRoutes.navigateTo<void>(
              context,
              AppRoutes.settings,
              arguments: SettingsTab.tools,
            ),
    );
  }
}

/// One run in the history list: its tone's glyph, prompt, its one word
/// (F4 spec §3.4), a compact stats line and a relative timestamp. Every
/// stat renders "—" when the node predates the metadata props.
class _RunRow extends StatelessWidget {
  final AgentRunInfo run;
  final VoidCallback onTap;
  const _RunRow({required this.run, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tone = runToneOfInfo(run);
    final meta = _ToneLook.of(run, tone);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: meta.color.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(meta.icon, size: 18, color: meta.color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    run.prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  // La parola dell'esecuzione, la stessa del dettaglio e
                  // della memoria: in bianco, il tono sta su glifo e bordo.
                  Text(
                    tone.text,
                    key: ValueKey('agentRuns.tone.${run.nodeId}'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _subtitle(context.l10n),
                    style: const TextStyle(
                      color: AppColors.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _startedAgo(run.startedAt),
              style: TextStyle(
                color: HudTheme.accent,
                fontFamily: 'monospace',
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _subtitle(AppLocalizations t) {
    final steps = run.steps == null
        ? '—'
        : '${t.runsSteps(run.steps!)}'
              '${(run.failedSteps ?? 0) > 0 ? t.runsFailedParen('${run.failedSteps}') : ''}';
    final project = run.project?.split('/').last ?? '—';
    return '${formatDuration(run.durationMs)} • $steps • $project • '
        '${run.source ?? '—'}';
  }
}

/// Opens the run-detail bottom sheet for [taskNodeId]. Shared by the runs
/// list and the knowledge-graph screen's «Apri», so both drill into the
/// same view of a run. With [onLocal] the sheet offers «Vicinato»: it
/// closes, then hands the run's id to [onLocal]. With [onFocusFile] each
/// file the run wrote offers «Grafo»: the sheet closes, then hands the
/// file's absolute path to [onFocusFile] (F4-UX-15: opened from a code
/// graph, the file is selected there, in place).
///
/// [background] and [showClose] dress the sheet for where it opens (the
/// Workspace V.3D room: its panels' ground and a ✕); left out, the sheet
/// is the one the rest of the app has always shown.
void showRunDetailSheet(
  BuildContext context,
  WidgetRef ref,
  String taskNodeId, {
  void Function(String taskNodeId)? onLocal,
  void Function(String absolutePath)? onFocusFile,
  Color? background,
  bool showClose = false,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => Container(
      key: const ValueKey('runs.detail.sheet'),
      height: MediaQuery.of(context).size.height * 0.6,
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background ?? const Color(0xF0101418),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: _RunDetailSheet(
          taskNodeId: taskNodeId,
          onLocal: onLocal,
          onFocusFile: onFocusFile,
          showClose: showClose,
        ),
      ),
    ),
  );
}

/// Body of the run-detail sheet: outcome, timing, tokens and the artifacts
/// (files written, commands run) pulled live from the graph's edges.
class _RunDetailSheet extends ConsumerWidget {
  final String taskNodeId;
  final void Function(String taskNodeId)? onLocal;
  final void Function(String absolutePath)? onFocusFile;

  /// A ✕ in the header that closes the sheet (`runs.detail.close`).
  final bool showClose;
  const _RunDetailSheet({
    required this.taskNodeId,
    this.onLocal,
    this.onFocusFile,
    this.showClose = false,
  });

  Widget _close(BuildContext context) => IconButton(
    key: const ValueKey('runs.detail.close'),
    tooltip: context.l10n.runsCloseEsc,
    icon: const Icon(AppIcons.close, size: 18),
    color: Colors.white.withValues(alpha: 0.75),
    onPressed: () => Navigator.of(context).pop(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final graph = ref.watch(knowledgeGraphProvider);
    final node = graph.nodeById(taskNodeId);
    if (node == null) {
      final gone = Center(
        child: Text(
          context.l10n.runsGone,
          style: TextStyle(color: AppColors.textTertiary),
        ),
      );
      if (!showClose) return gone;
      return Stack(
        children: [
          Positioned.fill(child: gone),
          Positioned(top: 8, right: 8, child: _close(context)),
        ],
      );
    }
    final run = AgentRunInfo.fromNode(node);
    final tone = runToneOfInfo(run);
    final meta = _ToneLook.of(run, tone);
    // Ogni file come RunTouches lo vede (F4 spec §3.3): un'esecuzione di
    // Piano non scrive niente (D3), le sue scritture sono proposte anche se
    // registrate prima come `wrote`; per un contenitore, i file dei figli
    // (D15).
    final touches = ref.watch(runTouchesProvider);
    final files = touches.ofRun(taskNodeId);
    final proposed = touches.proposedOf(taskNodeId);
    final commands = _artifacts(graph, EdgeRelation.ran);
    final focus = onFocusFile;
    final hasTokens = run.promptTokens != null || run.completionTokens != null;
    // La nota dell'esecuzione nel vault (F6 spec §9.4), se c'è.
    final note = ref.watch(vaultNotesProvider).valueOrNull?.ofRun(taskNodeId);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Icon(
              meta.icon,
              key: const ValueKey('runDetail.toneIcon'),
              size: 18,
              color: meta.color,
            ),
            const SizedBox(width: 8),
            // La stessa parola della riga (F4 spec §3.4), non più l'esito.
            Expanded(
              child: Text(
                tone.text.toUpperCase(),
                key: const ValueKey('runDetail.tone'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
            ),
            if (onLocal != null)
              TextButton.icon(
                onPressed: () =>
                    _closeThen(context, () => onLocal!(taskNodeId)),
                icon: const Icon(AppIcons.neighbourhood, size: 15),
                label: Text(context.l10n.runsNeighbourhood),
                style: TextButton.styleFrom(
                  foregroundColor: HudTheme.accent,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            if (note != null)
              Tooltip(
                message: context.l10n.runsOpenNote,
                child: TextButton.icon(
                  key: const ValueKey('runDetail.vault'),
                  onPressed: () => openInObsidian(context, ref, note),
                  icon: const Icon(AppIcons.vault, size: 15),
                  label: const Text('Obsidian'),
                  style: TextButton.styleFrom(
                    foregroundColor: HudTheme.accent,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            if (showClose) _close(context),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          run.prompt,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _detailRow(
          context.l10n.runsStarted,
          run.startedAt == null
              ? '—'
              : '${run.startedAt!.toLocal()}'.split('.').first,
        ),
        _detailRow(context.l10n.runsDuration, formatDuration(run.durationMs)),
        _detailRow(
          context.l10n.runsIterations,
          run.iterations?.toString() ?? '—',
        ),
        _detailRow(
          context.l10n.runsStepsLabel,
          run.steps == null
              ? '—'
              : context.l10n.runsStepsFailed(
                  '${run.steps}',
                  '${run.failedSteps ?? 0}',
                ),
        ),
        // Come ha trovato la strada e quanto modello è costata (F7 spec §7):
        // solo per le esecuzioni che l'hanno registrata.
        if (run.orientation case final o?)
          _detailRow(
            context.l10n.runsOrientation,
            orientationLine(o, context.l10n),
            key: const ValueKey('runSheet.orientation'),
          ),
        // Il verdetto dice se il risultato è affidabile, cosa che lo stato
        // da solo non dice: il pannello lo mostrava, la storia no. Parola e
        // motivo sono quelli dell'intestazione e della riga; la frase del
        // registro resta sotto, quando dice di più.
        if (run.verdict != null)
          _detailRow(context.l10n.runsVerdict, tone.word),
        if (tone.reason != null)
          _detailRow(context.l10n.runsReason, tone.reason!),
        if (_saysMore(run.rationale, tone))
          _detailRow(context.l10n.runsRationale, run.rationale!.trim()),
        _detailRow(context.l10n.runsSource, run.source ?? '—'),
        _detailRow(context.l10n.runsProject, run.project ?? '—'),
        if (hasTokens)
          _detailRow(
            context.l10n.runsTokensLabel,
            context.l10n.runsTokensInOut(
              '${run.promptTokens ?? '—'}',
              '${run.completionTokens ?? '—'}',
            ),
          ),
        // La GPU intera nella finestra dell'esecuzione (D9): un massimo, mai
        // per un contenitore.
        if (run.energyWh case final wh? when !run.isContainer)
          _detailRow(
            context.l10n.runsEnergy,
            context.l10n.runsEnergyValue(formatWh(wh, context.l10n)),
          ),
        if (run.agent case final agent?)
          _detailRow(context.l10n.runsAgent, AgentRegistry.displayName(agent)),
        if (run.isContainer)
          _detailRow(
            context.l10n.runsSubtasks,
            context.l10n.runsSubtasksValue('${run.subtasks}'),
          ),
        if (files.isNotEmpty)
          RunFilesSection(
            title: context.l10n.runsFilesWritten,
            touches: files,
            onFocusFile: focus == null
                ? null
                : (path) => _closeThen(context, () => focus(path)),
          ),
        if (proposed.isNotEmpty)
          RunFilesSection(
            title: context.l10n.runsFilesProposed,
            touches: proposed,
            keyPrefix: 'runSheet.proposed',
            onFocusFile: focus == null
                ? null
                : (path) => _closeThen(context, () => focus(path)),
          ),
        if (commands.isNotEmpty)
          _artifactSection(context.l10n.runsCommandsRun, commands),
        if (run.summary != null) ...[
          const SizedBox(height: 12),
          Text(
            run.summary!,
            style: const TextStyle(
              color: AppColors.textTertiary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }

  /// Closes the sheet, then runs [then]: after it has gone, since while it
  /// covers the page the semantics of the map under it do not update.
  static void _closeThen(BuildContext context, VoidCallback then) {
    final route = ModalRoute.of(context);
    Navigator.of(context).pop();
    final gone = route?.completed ?? Future<void>.value();
    unawaited(gone.then((_) => then()));
  }

  /// Whether the recorded [rationale] says more than the tone's word and
  /// reason (often it is the reason itself, «errore di comunicazione»).
  static bool _saysMore(String? rationale, RunToneInfo tone) {
    String plain(String s) {
      final t = s.trim().toLowerCase();
      return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
    }

    if (rationale == null || rationale.trim().isEmpty) return false;
    final r = plain(rationale);
    return r != plain(tone.word) &&
        (tone.reason == null || r != plain(tone.reason!));
  }

  List<GraphNode> _artifacts(KnowledgeGraph graph, EdgeRelation relation) => [
    for (final e in graph.edges)
      if (e.from == taskNodeId && e.relation == relation) ?graph.nodeById(e.to),
  ];

  Widget _detailRow(String label, String value, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ),
      ],
    ),
  );

  /// [title] and one line per node.
  Widget _artifactSection(String title, List<GraphNode> nodes) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Text(
        title,
        style: TextStyle(
          color: HudTheme.accent,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      const SizedBox(height: 4),
      for (final node in nodes)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            node.label,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 12,
            ),
          ),
        ),
    ],
  );
}

/// The glyph and colour of a run's row and detail: its tone's
/// ([RunToneStyle]) when it has a verdict, its outcome's ([_OutcomeMeta])
/// when it was recorded before verdicts (F4 spec §3.4: the tone replaces
/// the outcome for the runs that have one).
class _ToneLook {
  final IconData icon;
  final Color color;
  const _ToneLook(this.icon, this.color);

  static _ToneLook of(AgentRunInfo run, RunToneInfo tone) {
    if (tone.tone == RunTone.unknown) {
      final legacy = _OutcomeMeta.of(run.outcome);
      return _ToneLook(legacy.icon, legacy.color);
    }
    final style = RunToneStyle.of(tone.tone);
    return _ToneLook(style.icon, style.color);
  }
}

/// Outcome → glyph/color, mirroring the status colors of the background
/// agents panel, for the runs recorded before verdicts. Null is a neutral
/// dash.
class _OutcomeMeta {
  final IconData icon;
  final Color color;
  const _OutcomeMeta(this.icon, this.color);

  static _OutcomeMeta of(String? outcome) => switch (outcome) {
    'completed' => const _OutcomeMeta(
      Icons.check_circle,
      AppColors.systemGreen,
    ),
    'stopped' => const _OutcomeMeta(
      Icons.pause_circle_outline,
      AppColors.systemOrange,
    ),
    'failed' => const _OutcomeMeta(Icons.error_outline, AppColors.systemRed),
    'cancelled' => const _OutcomeMeta(Icons.block, AppColors.systemGray),
    'interrupted' => const _OutcomeMeta(
      Icons.pause_circle_outline,
      AppColors.systemOrange,
    ),
    _ => const _OutcomeMeta(Icons.remove, AppColors.systemGray),
  };
}

/// «88,9 Wh»: a GPU-window energy as the run detail says it, one decimal
/// with the Italian comma; «meno di 0,1 Wh» below that.
String formatWh(double wh, [AppLocalizations? l10n]) => wh < 0.05
    ? (l10n ?? italianL10n).runsWhLess
    : '${wh.toStringAsFixed(1).replaceAll('.', ',')} Wh';

/// A run's «Ricognizione» (F7 spec §7): the map lookups, the reads with
/// their characters, the searches and the folders listed, then the
/// model's replies with their time — «mappa ×2 · 5 letture (14 mila
/// caratteri) · 3 ricerche · 6 risposte del modello (1 min 40 s)». A
/// count at zero is left out, the model's replies never. Never «run» nor
/// «passi» (F4 spec §5.8): the rows around it already say them. What is in
/// parentheses is held together (no-break spaces): the line wraps between
/// the parts, never inside «(1 min 40 s)».
String orientationLine(RunOrientation o, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  String held(String s) => '(${s.replaceAll(' ', '\u00A0')})';
  return [
    if (o.mapCalls > 0) t.orientMap(o.mapCalls),
    if (o.readCalls > 0)
      t.orientReads(o.readCalls) +
          (o.readChars > 0 ? ' ${held(formatChars(o.readChars, t))}' : ''),
    if (o.searchCalls > 0) t.orientSearches(o.searchCalls),
    if (o.listDirCalls > 0) t.orientListDirs(o.listDirCalls),
    '${t.orientModelTurns(o.modelTurns)} '
        '${held(formatDurationMs(o.modelMs))}',
  ].join(' · ');
}

/// Characters as they are said: «850 caratteri», «mille caratteri», «3,8
/// mila caratteri», «14 mila caratteri», «2,4 milioni di caratteri».
String formatChars(int n, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  String decimal(double x) =>
      x < 10 ? x.toStringAsFixed(1).replaceAll('.', ',') : '${x.round()}';
  String plain(String s) => s.endsWith(',0') ? s.substring(0, s.length - 2) : s;
  if (n < 1000) return t.charsCount(n);
  final thousands = plain(decimal(n / 1000));
  if (thousands == '1') return t.charsOneThousand;
  if (n < 999500) return t.charsThousands(thousands);
  final millions = plain(decimal(n / 1000000));
  return millions == '1' ? t.charsOneMillion : t.charsMillions(millions);
}

/// "4.2s" / "1m 05s" style duration, "—" when unknown.
String formatDuration(int? ms) {
  if (ms == null) return '—';
  if (ms < 1000) return '${ms}ms';
  final seconds = ms / 1000;
  if (seconds < 60) return '${seconds.toStringAsFixed(1)}s';
  final m = ms ~/ 60000;
  final s = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
  return '${m}m ${s}s';
}

/// Quanto tempo fa è partita la run, «—» se non ha data. In ora locale:
/// le run nuove sono in UTC, e oltre la settimana si legge il giorno.
String _startedAgo(DateTime? time) =>
    time == null ? '—' : formatRelativeTime(time.toLocal());

/// [path] as the user reads it: under [home], from «~». Agent Runs names
/// the memory it reads (F4 spec §5.9): the installed app and `flutter run`
/// keep two, by working folder, and an empty list could be the other one.
String memoryFileLabel(String path, {required String? home}) {
  if (home == null || home.isEmpty) return path;
  final base = home.endsWith('/') ? home.substring(0, home.length - 1) : home;
  return path.startsWith('$base/') ? '~${path.substring(base.length)}' : path;
}

class _EmptyState extends StatelessWidget {
  /// The memory file this screen reads; null when none is kept.
  final String? memoryPath;
  const _EmptyState({this.memoryPath});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 56,
            color: HudTheme.accent.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.runsNoneYet,
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.runsNoneYetBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
              height: 1.5,
            ),
          ),
          if (memoryPath != null) ...[
            const SizedBox(height: 12),
            Text(
              context.l10n.runsMemory(
                memoryFileLabel(memoryPath!, home: userHomeDir()),
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontFamily: 'monospace',
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
