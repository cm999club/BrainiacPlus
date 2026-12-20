import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/inference_activity_provider.dart';
import '../../../../core/services/context_window_service.dart'
    show ContextWindow;
import '../../../../core/services/gpu_metrics_service.dart' show GpuMetrics;
import '../../../../core/services/inference_activity.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/agent_activity.dart';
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
  RunCardGlyph.check => AppIcons.check,
};

/// The live rows of the task card: a leaf on the inference meter that reads
/// only `callOf(activity.inferenceScope)` — never a research's, the
/// queue's or another chat's call (acceptance 4). Four rows: where the run
/// is, the engine now, the run's work, the thought (D15). It rebuilds at
/// most four times a second (D16); the card around it does not.
class RunCardLive extends ConsumerStatefulWidget {
  const RunCardLive({
    super.key,
    required this.activity,
    required this.elapsed,
    required this.compact,
    required this.tailChars,
    this.gpu,
    this.onOpenGrafana,
  });

  final AgentActivity activity;

  /// The run's elapsed time, from the card's one-second clock.
  final Duration elapsed;

  /// Under 300 px of content: the call's tokens leave row 2 for the
  /// speed's tooltip.
  final bool compact;

  /// How many characters of the thought's last line fit beside its label.
  final int tailChars;

  final GpuMetrics? gpu;

  /// Opens the Grafana GPU dashboard; null hides the affordance.
  final VoidCallback? onOpenGrafana;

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
            final engine = _engineRow(ref, call, totals);
            final work = _workRow(a, totals);
            final thoughtRow = _thoughtRow(a, call, thought);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _phaseRow(a, call),
                if (a.currentFile != null) ...[
                  const SizedBox(height: 8),
                  _currentFileRow(a.currentFile!),
                ],
                if (engine != null) ...[const SizedBox(height: 8), engine],
                if (work != null) ...[const SizedBox(height: 8), work],
                if (thoughtRow != null) ...[
                  const SizedBox(height: 6),
                  thoughtRow,
                ],
              ],
            );
          },
        );
      },
    );
  }

  // ---- row 1: where the run is --------------------------------------------

  Widget _phaseRow(AgentActivity a, InferenceCallSnapshot? call) {
    final phase = runCardPhase(a, call, context.l10n);
    final color = runCardToneColor(phase.tone);
    // Label, step and badges wrap when the card is narrow (a long tool name
    // at 320 px); the label alone takes the ellipsis, the time stays at the
    // right of the first line.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(runCardGlyphIcon(phase.glyph), size: 15, color: color),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                phase.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
              Text(
                stepLabel(a, context.l10n),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (call?.reserve ?? false) _badge(context.l10n.runBadgeReserve),
              if (call?.finishReason == 'length')
                _badge(
                  context.l10n.runBadgeLimit,
                  tooltip: context.l10n.runLimitTooltip,
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          _fmt(widget.elapsed),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: 12,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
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

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return m > 0 ? '$m:${s.toString().padLeft(2, '0')}' : '${s}s';
  }

  Widget _currentFileRow(String path) {
    return Row(
      children: [
        Icon(
          AppIcons.fileCode,
          size: 13,
          color: Colors.white.withValues(alpha: 0.45),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 12.5,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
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
    final accent = HudTheme.violetSoft.withValues(alpha: live ? 1 : 0.7);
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
                  color: Colors.white.withValues(alpha: live ? 0.55 : 0.4),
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
