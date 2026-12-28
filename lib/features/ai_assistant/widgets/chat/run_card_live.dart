import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/instagram/instagram_publication.dart'
    show InstagramStage;
import '../../../../core/providers/inference_activity_provider.dart';
import '../../../../core/services/context_window_service.dart'
    show ContextWindow;
import '../../../../core/services/gpu_metrics_service.dart' show GpuMetrics;
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../core/services/inference_activity.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../connections/instagram/instagram_publisher.dart'
    show instagramPublisherProvider;
import '../../../connections/instagram/instagram_words.dart'
    show instagramStageWords;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/generation_handover.dart';
import '../../../settings/providers/image_trial_controller.dart';
import '../../models/agent_activity.dart';
import 'chat_view_prefs.dart';
import 'reasoning_panel.dart';
import 'run_card_text.dart';

/// The tools' colour. The HUD has no cyan token: this is the card's own
/// hue for «esegue», as it was before the card read the meter.
const Color _toolsColor = Color(0xFF4FD1C5);

/// Row 1's tone as the HUD paints it: the spine, the icon and the label.
Color runCardToneColor(RunCardTone tone) => switch (tone) {
  RunCardTone.waiting => HudTheme.amber,
  RunCardTone.reading => HudTheme.indigo,
  RunCardTone.thinking => HudTheme.violetSoft,
  RunCardTone.writing => HudTheme.ok,
  RunCardTone.tools => _toolsColor,
  RunCardTone.verifying => HudTheme.amber,
  RunCardTone.done => HudTheme.ok,
};

IconData runCardGlyphIcon(RunCardGlyph glyph) => switch (glyph) {
  RunCardGlyph.hourglass => AppIcons.hourglass,
  RunCardGlyph.brain => AppIcons.brain,
  RunCardGlyph.edit => AppIcons.edit,
  RunCardGlyph.terminal => AppIcons.terminal,
  RunCardGlyph.shieldCheck => AppIcons.shieldCheck,
  RunCardGlyph.fileText => AppIcons.fileText,
  RunCardGlyph.activity => AppIcons.activity,
  RunCardGlyph.image => AppIcons.fileImage,
  RunCardGlyph.send => AppIcons.upload,
  RunCardGlyph.check => AppIcons.check,
};

/// What the graphics card is doing, in the task card's words. The chat's run
/// holds the inference gate, so a generation that waits for the chat is a
/// background one and not this run's.
final runCardGpuWorkProvider = Provider<RunCardGpuWork>((ref) {
  final making = ref.watch(imageGenerationProvider);
  final entry = catalogEntryById(making.recipeId ?? '');
  return RunCardGpuWork(
    stage: switch (making.phase) {
      TrialPhase.waitingTurn => RunGenerationStage.waitingTurn,
      TrialPhase.makingRoom => RunGenerationStage.makingRoom,
      TrialPhase.queued => RunGenerationStage.queued,
      TrialPhase.running => RunGenerationStage.running,
      TrialPhase.saving => RunGenerationStage.saving,
      TrialPhase.waitingChat ||
      TrialPhase.done ||
      TrialPhase.failed ||
      TrialPhase.stopped ||
      null => RunGenerationStage.idle,
    },
    video: entry?.purpose == ModelPurpose.textToVideo,
    at: making.step,
    of: making.maxStep,
    // While the model finishes its reply it is still there.
    text: switch (ref.watch(
      generationHandoverProvider.select((s) => s.phase),
    )) {
      HandoverPhase.paused => RunTextModel.paused,
      HandoverPhase.resuming => RunTextModel.resuming,
      HandoverPhase.idle || HandoverPhase.pausing => RunTextModel.on,
    },
  );
});

/// The headline of the card, as [ref] has it now. A post on its way to
/// Instagram is the news while it goes: a big file takes minutes. Only the
/// chat publishes, so a background run never shows it.
RunCardNow watchRunCardNow(
  WidgetRef ref,
  AgentActivity activity,
  InferenceCallSnapshot? call,
  AppLocalizations t,
) {
  if (activity.inferenceScope?.kind != ScopeKind.background) {
    final post = ref.watch(instagramPublisherProvider);
    if (post != null && post.running && post.fromChat) {
      final sent = post.stage == InstagramStage.sending ? post.sent : null;
      return RunCardNow(
        RunCardPhase(
          instagramStageWords(t, post.stage),
          RunCardGlyph.send,
          RunCardTone.tools,
        ),
        detail:
            '${t.igGoing(post.post.account.username)} · '
            '${post.post.video.name}',
        progress: sent,
        progressText: sent == null ? null : '${(sent * 100).floor()} %',
      );
    }
  }
  return runCardNow(activity, call, ref.watch(runCardGpuWorkProvider), t);
}

/// The live rows of the task card: a leaf on the inference meter that reads
/// only `callOf(activity.inferenceScope)` — never a research's, the
/// queue's or another chat's call (acceptance 4). Where the run is and how
/// far, the thought (D15), what asks for attention, and the numbers behind
/// «Dettagli». It rebuilds at
/// most four times a second (D16); the card around it does not.
class RunCardLive extends ConsumerStatefulWidget {
  const RunCardLive({
    super.key,
    required this.activity,
    required this.elapsed,
    required this.compact,
    required this.tailChars,
    this.inStep,
    this.gpu,
    this.onOpenGrafana,
    this.stop,
  });

  final AgentActivity activity;

  /// The run's elapsed time, from the card's one-second clock.
  final Duration elapsed;

  /// How long the step being made has lasted; null before the first.
  final Duration? inStep;

  /// Under 300 px of content: the call's tokens leave row 2 for the
  /// speed's tooltip.
  final bool compact;

  /// How many characters of the thought's last line fit beside its label.
  final int tailChars;

  final GpuMetrics? gpu;

  /// Opens the Grafana GPU dashboard; null hides the affordance.
  final VoidCallback? onOpenGrafana;

  /// «Ferma il compito», at the end of the last row.
  final Widget? stop;

  @override
  ConsumerState<RunCardLive> createState() => _RunCardLiveState();
}

class _RunCardLiveState extends ConsumerState<RunCardLive> {
  /// Once opened the thought stays open for the whole run: the next call
  /// that thinks opens a new panel (new key), expanded. The header of the
  /// panel is the only way back to the one-line row.
  bool _thoughtOpen = false;

  @override
  Widget build(BuildContext context) {
    final meter = ref.watch(inferenceActivityProvider);
    return ValueListenableBuilder<InferenceActivitySnapshot>(
      valueListenable: meter,
      builder: (context, snapshot, _) {
        final a = widget.activity;
        final call = snapshot.callOf(a.inferenceScope);
        final totals = snapshot.totalsOf(a.inferenceScope);
        final thought = snapshot.thoughtOf(a.inferenceScope);
        // Its own `Consumer`: `ref.watch` belongs to a widget's own build,
        // and the window's url is only known here, from the snapshot.
        return Consumer(
          builder: (context, ref, _) {
            final open = ref.watch(runDetailsOpenProvider);
            final engine = open ? _engineRow(ref, call, totals) : null;
            final work = open ? _workRow(a, totals) : null;
            final glance = open ? null : _glanceRow(ref, a, call, totals);
            final now = watchRunCardNow(ref, a, call, context.l10n);
            final thoughtRow = _thoughtRow(a, call, thought);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _headline(a, call, now),
                const SizedBox(height: 8),
                _progress(now),
                // Everything open on a narrow card is taller than what it can
                // take from the messages: this part scrolls, the headline
                // and «Ferma» stay.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.35,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (thoughtRow != null) ...[
                          const SizedBox(height: 6),
                          thoughtRow,
                        ],
                        if (glance != null) ...[
                          const SizedBox(height: 6),
                          glance,
                        ],
                        if (engine != null) ...[
                          const SizedBox(height: 8),
                          _detail(context.l10n.runDetailEngine, engine),
                        ],
                        if (work != null) ...[
                          const SizedBox(height: 8),
                          _detail(context.l10n.runDetailWork, work),
                        ],
                        // Quanto margine resta all'autopilota: una riga quieta,
                        // perché il compito può durare un'ora e mezza.
                        if (open && a.autopilotLine != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            a.autopilotLine!,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 11.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                _footer(open),
              ],
            );
          },
        );
      },
    );
  }

  // ---- where the run is, and how far --------------------------------------

  Widget _headline(
    AgentActivity a,
    InferenceCallSnapshot? call,
    RunCardNow now,
  ) {
    final color = runCardToneColor(now.phase.tone);
    final quiet = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final step = Text(
      stepLabel(a, context.l10n, widget.inStep),
      key: const ValueKey('runCard.step'),
      style: quiet,
    );
    final detail = now.detail;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.16),
            shape: BoxShape.circle,
          ),
          child: Icon(
            runCardGlyphIcon(now.phase.glyph),
            size: 17,
            color: color,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Badges wrap when the card is narrow (a long tool name at
              // 320 px); the label alone takes the ellipsis.
              Wrap(
                spacing: 8,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    sentenceCase(now.phase.label),
                    key: const ValueKey('runCard.phase'),
                    maxLines: widget.compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (widget.compact) step,
                  if (call?.reserve ?? false)
                    _badge(context.l10n.runBadgeReserve),
                  if (call?.finishReason == 'length')
                    _badge(
                      context.l10n.runBadgeLimit,
                      tooltip: context.l10n.runLimitTooltip,
                    ),
                ],
              ),
              if (detail != null) ...[
                const SizedBox(height: 2),
                now.isPath ? _filePath(detail) : Text(detail, style: quiet),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Tooltip(
              message: context.l10n.runElapsedTooltip,
              child: Text(
                clockText(widget.elapsed),
                key: const ValueKey('runCard.elapsed'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (!widget.compact) ...[const SizedBox(height: 2), step],
          ],
        ),
      ],
    );
  }

  /// The bar is always there, so the card keeps its height; it fills only
  /// when somebody counts (the steps of a generation, the context read).
  Widget _progress(RunCardNow now) {
    final color = runCardToneColor(now.phase.tone);
    final text = now.progressText;
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        key: const ValueKey('runCard.progress'),
        value: now.progress ?? 0,
        // A hairline until somebody counts: a full track at zero reads as
        // «stuck at 0 %».
        minHeight: text == null ? 2 : 5,
        color: color,
        backgroundColor: Colors.white.withValues(alpha: 0.1),
      ),
    );
    // An empty bar is only a rule: Orca must not read «0 %» on it.
    if (text == null) {
      return SizedBox(
        height: 14,
        child: ExcludeSemantics(child: Center(child: bar)),
      );
    }
    return SizedBox(
      height: 14,
      child: Row(
        children: [
          Expanded(child: bar),
          const SizedBox(width: 10),
          Text(
            text,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 12,
              height: 1,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  /// One row of the details: its name, then its numbers.
  Widget _detail(String name, Widget child) {
    final label = Text(
      name,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontSize: 11.5,
      ),
    );
    return widget.compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, const SizedBox(height: 2), child],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 58, child: label),
              Expanded(child: child),
            ],
          );
  }

  Widget _footer(bool open) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          expanded: open,
          child: TextButton.icon(
            key: const ValueKey('runCard.details'),
            onPressed: () =>
                ref.read(runDetailsOpenProvider.notifier).set(!open),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white.withValues(alpha: 0.7),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(
              open ? AppIcons.chevronUp : AppIcons.chevronDown,
              size: 14,
            ),
            label: Text(
              context.l10n.runDetailsShow,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
        ?widget.stop,
      ],
    ),
  );

  /// With the details closed: the speed, the work done, and what asks for
  /// attention. Nothing the headline already says.
  Widget? _glanceRow(
    WidgetRef ref,
    AgentActivity a,
    InferenceCallSnapshot? call,
    ScopeTotals? totals,
  ) {
    final l10n = context.l10n;
    final parts = <Widget>[];
    final speed = speedMetric(call, compact: true, l10n: l10n);
    if (speed != null && !speed.waiting && (call?.open ?? false)) {
      parts.add(
        _metricChip(
          AppIcons.zap,
          speed.text,
          tooltip: speed.tooltip,
          color: speed.warn ? HudTheme.amber : null,
        ),
      );
    }
    final used = call?.contextTokens ?? totals?.lastContextTokens;
    if (call != null && used != null) {
      final window = ref
          .watch(contextWindowProvider(call.backendUrl))
          .valueOrNull;
      final fill = window == null
          ? ContextFill.normal
          : contextFill(used, window.tokens);
      if (fill != ContextFill.normal) {
        parts.add(
          _metricChip(
            AppIcons.contextWindow,
            l10n.runFilledContext((used / window!.tokens * 100).round()),
            color: fill == ContextFill.critical
                ? HudTheme.danger
                : HudTheme.amber,
          ),
        );
      }
    }
    if (a.filesWritten.isNotEmpty) {
      parts.add(
        _metricChip(
          AppIcons.filePlus,
          filesWrittenLabel(a.filesWritten.length, l10n),
        ),
      );
    }
    if (a.verifyPending) {
      parts.add(_metricChip(AppIcons.shieldAlert, l10n.runVerifyPending));
    }
    if (parts.isEmpty) return null;
    return Wrap(spacing: 14, runSpacing: 4, children: parts);
  }

  Widget _badge(String text, {String? tooltip}) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.5)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: HudTheme.amber,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }

  /// The folder gives way, never the file's name.
  Widget _filePath(String path) {
    final cut = path.lastIndexOf('/') + 1;
    final style = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12,
    );
    return Semantics(
      label: path,
      excludeSemantics: true,
      child: Tooltip(
        message: path,
        child: Text.rich(
          key: const ValueKey('runCard.file'),
          TextSpan(
            children: [
              TextSpan(
                text: path.substring(cut),
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
              ),
              if (cut > 0) TextSpan(text: '  ${path.substring(0, cut - 1)}'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }

  // ---- row 2: the engine, now ---------------------------------------------

  /// The chips of row 2, decided here: a chip either exists or does not,
  /// because a `Wrap` spaces every child, an empty one included, and a
  /// hidden window would leave a 12 px hole between its neighbours.
  Widget? _engineRow(
    WidgetRef ref,
    InferenceCallSnapshot? call,
    ScopeTotals? totals,
  ) {
    final parts = <Widget>[];
    final speed = speedMetric(
      call,
      compact: widget.compact,
      l10n: context.l10n,
    );
    if (speed != null) {
      parts.add(
        _metricChip(
          speed.waiting ? AppIcons.hourglass : AppIcons.zap,
          speed.text,
          tooltip: speed.tooltip,
          color: speed.warn ? HudTheme.amber : null,
        ),
      );
    }
    // Compact moves the call's tokens into the speed's tooltip; without a
    // speed chip there is no tooltip, so the tokens keep their own chip.
    if (!widget.compact || speed == null) {
      final tokens = callTokensMetric(call, context.l10n);
      if (tokens != null) {
        parts.add(_metricChip(null, tokens.text, tooltip: tokens.tooltip));
      }
    }
    if (call != null) {
      final fromCall = call.contextTokens;
      final used = fromCall ?? totals?.lastContextTokens;
      if (used != null) {
        final window = ref
            .watch(contextWindowProvider(call.backendUrl))
            .valueOrNull;
        if (window != null) {
          parts.add(
            _contextChip(
              l10n: context.l10n,
              used: used,
              window: window,
              lastCall: fromCall == null || !call.open,
            ),
          );
        }
      }
    }
    final gpu = widget.gpu;
    if (gpu?.busyPercent != null) {
      final vram = _vram(gpu!);
      parts.add(
        _grafanaMetric('${gpu.busyPercent}%${vram != null ? ' · $vram' : ''}'),
      );
    }
    if (parts.isEmpty) return null;
    return Wrap(spacing: 12, runSpacing: 4, children: parts);
  }

  String? _vram(GpuMetrics g) {
    if (g.vramUsedMB == null || g.vramTotalMB == null) return null;
    final used = (g.vramUsedMB! / 1024).toStringAsFixed(0);
    final total = (g.vramTotalMB! / 1024).toStringAsFixed(0);
    return '${used}G/${total}G';
  }

  /// GPU/VRAM metric doubles as the door to Grafana's history.
  Widget _grafanaMetric(String label) {
    final chip = _metricChip(AppIcons.cpu, label);
    if (widget.onOpenGrafana == null) return chip;
    return InkWell(
      onTap: widget.onOpenGrafana,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: chip),
            const SizedBox(width: 3),
            Icon(
              AppIcons.externalLink,
              size: 10,
              color: Colors.white.withValues(alpha: 0.35),
            ),
          ],
        ),
      ),
    );
  }

  // ---- row 3: the run's work ----------------------------------------------

  Widget? _workRow(AgentActivity a, ScopeTotals? totals) {
    final parts = <Widget>[];
    if (a.filesWritten.isNotEmpty) {
      parts.add(
        _metricChip(
          AppIcons.filePlus,
          filesWrittenLabel(a.filesWritten.length, context.l10n),
        ),
      );
    }
    if (a.filesRead.isNotEmpty) {
      parts.add(
        _metricChip(
          AppIcons.bookOpen,
          filesReadLabel(a.filesRead.length, context.l10n),
        ),
      );
    }
    // Gli sguardi alla mappa del codice (F7 spec §7), accanto alle letture.
    if (a.mapLookups > 0) {
      parts.add(
        KeyedSubtree(
          key: const ValueKey('activity.mapLookups'),
          child: _metricChip(
            AppIcons.codeMap,
            mapLookupsLabel(a.mapLookups, context.l10n),
          ),
        ),
      );
    }
    if (a.commandsRun > 0) {
      parts.add(
        _metricChip(
          AppIcons.terminal,
          commandsLabel(a.commandsRun, context.l10n),
        ),
      );
    }
    if (a.verifyPending) {
      parts.add(
        _metricChip(AppIcons.shieldAlert, context.l10n.runVerifyPending),
      );
    }
    final tokens = runTokensLabel(totals, context.l10n);
    if (tokens != null) {
      parts.add(
        _metricChip(
          AppIcons.contextWindow,
          tokens,
          tooltip: runTokensTooltip(totals!, context.l10n),
        ),
      );
    }
    if (parts.isEmpty) return null;
    return Wrap(spacing: 14, runSpacing: 6, children: parts);
  }

  // ---- row 4: the thought, in place ---------------------------------------

  /// The run's call's reasoning while it thinks, the scope's last thought
  /// after; the `<think>` of the last step when the meter has none.
  Widget? _thoughtRow(
    AgentActivity a,
    InferenceCallSnapshot? call,
    ThoughtSnapshot? thought,
  ) {
    final text = thought?.text ?? a.reasoning ?? '';
    if (text.trim().isEmpty) return null;
    final live = thought?.live ?? false;
    final thinking = thought?.thinking;
    if (_thoughtOpen) {
      return ReasoningPanel(
        key: ValueKey('thought.${thought?.callId ?? 'step'}'),
        reasoning: text,
        live: live,
        initiallyExpanded: true,
        thinkingMs: thinking?.inMilliseconds,
        onExpandedChanged: (open) {
          if (!open && mounted) setState(() => _thoughtOpen = false);
        },
      );
    }
    final accent = HudTheme.violetSoft.withValues(alpha: live ? 1 : 0.85);
    final label = thoughtLabel(
      live: live,
      thinking: thinking,
      l10n: context.l10n,
    );
    // The label never needs this much; it only bounds a font far wider than
    // the real one. The tail's budget is what the label leaves of the row.
    final labelMaxWidth = widget.compact ? 150.0 : 240.0;
    final tailChars = (widget.tailChars - label.length - 2).clamp(8, 1 << 20);
    return InkWell(
      onTap: () => setState(() => _thoughtOpen = true),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(AppIcons.brain, size: 13, color: accent),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: labelMaxWidth),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tailLine(text, tailChars),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: live ? 0.7 : 0.55),
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            Icon(
              AppIcons.chevronRight,
              size: 12,
              color: Colors.white.withValues(alpha: 0.4),
            ),
          ],
        ),
      ),
    );
  }
}

/// The context fill «38,4k/65,5k», coloured by how full the window is.
Widget _contextChip({
  required AppLocalizations l10n,
  required int used,
  required ContextWindow window,
  required bool lastCall,
}) {
  final color = switch (contextFill(used, window.tokens)) {
    ContextFill.normal => null,
    ContextFill.high => HudTheme.amber,
    ContextFill.critical => HudTheme.danger,
  };
  return KeyedSubtree(
    key: const ValueKey('runCard.context'),
    child: _metricChip(
      AppIcons.contextWindow,
      contextText(used, window.tokens),
      tooltip: contextTooltip(
        l10n: l10n,
        used: used,
        window: window.tokens,
        fromServer: window.fromServer,
        lastCall: lastCall,
      ),
      color: color,
    ),
  );
}

Widget _metricChip(
  IconData? icon,
  String text, {
  String? tooltip,
  Color? color,
}) {
  final row = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (icon != null) ...[
        Icon(
          icon,
          size: 12,
          color: color ?? Colors.white.withValues(alpha: 0.5),
        ),
        const SizedBox(width: 4),
      ],
      // Loose: the chip is as wide as its text, and a text wider than the
      // card («legge il contesto 3 s · 41 %» at 320 px) ends in an ellipsis
      // instead of overflowing the Wrap.
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color ?? Colors.white.withValues(alpha: 0.7),
            fontSize: 11.5,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );
  return tooltip == null ? row : Tooltip(message: tooltip, child: row);
}
