import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/inference_activity_provider.dart';
import '../../../dashboard/controllers/gpu_metrics_provider.dart';
import '../../models/agent_activity.dart';
import 'run_card_live.dart';
import 'run_card_text.dart';

/// The live cockpit that replaces the "Neural response…" spinner while the
/// local agent works.
///
/// Design: one signature element — a pulsing spine on the left whose colour is
/// the run's phase (indigo reading, violet thinking, green writing, cyan
/// tools, amber waiting or verifying). At a glance it is the model's EKG.
/// Everything else is quiet telemetry that only speaks when it has something
/// to say: the file being touched, the elapsed timer, the live tok/s of the
/// run's own call, the context fill, GPU/VRAM with a tap-through to Grafana,
/// and the thought as the model writes it.
///
/// This outer card rebuilds on the activity and on its one-second clock, as
/// before; the rows that follow the meter are [RunCardLive], a leaf that
/// listens on its own (D16), so a tick of the meter never reaches the chat
/// panel. The breathing spine paints inside its own [RepaintBoundary].
class NeuralDashboard extends ConsumerStatefulWidget {
  final AgentActivity activity;

  /// Opens the Grafana GPU dashboard (localhost:3001) for history. Null hides
  /// the affordance (e.g. Grafana not configured).
  final VoidCallback? onOpenGrafana;

  const NeuralDashboard({
    super.key,
    required this.activity,
    this.onOpenGrafana,
  });

  /// Content narrower than this is compact: the call's tokens go into the
  /// speed's tooltip and the rest wraps (the card at 320 px has 268 px).
  static const double compactContentWidth = 300;

  @override
  ConsumerState<NeuralDashboard> createState() => _NeuralDashboardState();
}

class _NeuralDashboardState extends ConsumerState<NeuralDashboard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  // Ticks the elapsed clock once a second, independent of state updates.
  Timer? _clock;
  Duration _elapsed = Duration.zero;

  static const double _marginH = 12;
  static const double _spineWidth = 4;
  static const double _paddingH = 12;

  @override
  void initState() {
    super.initState();
    _tick();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    if (!mounted) return;
    setState(() => _elapsed = widget.activity.elapsed(DateTime.now()));
  }

  @override
  void dispose() {
    _pulse.dispose();
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.activity;
    final meter = ref.watch(inferenceActivityProvider);
    final gpu = ref.watch(gpuMetricsProvider);
    // Fresh and unthrottled: the spine and the border follow the run's call
    // at this card's own cadence (the clock, the steps).
    final phase = runCardPhase(a, meter.callOf(a.inferenceScope), context.l10n);
    final color = runCardToneColor(phase.tone);

    // The LayoutBuilder stays outside the IntrinsicHeight: inside it throws.
    return LayoutBuilder(
      builder: (context, constraints) {
        final content = constraints.hasBoundedWidth
            ? constraints.maxWidth - 2 * _marginH - _spineWidth - 2 * _paddingH
            : double.infinity;
        final compact = content < NeuralDashboard.compactContentWidth;
        final tailChars = content.isFinite
            ? math.max(8, ((content - 40) / 6.2).floor())
            : 120;
        return Container(
          margin: const EdgeInsets.fromLTRB(_marginH, 4, _marginH, 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.32),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.25)),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RepaintBoundary(
                  key: const ValueKey('runCard.spine'),
                  child: _spine(color),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      _paddingH,
                      10,
                      _paddingH,
                      10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RunCardLive(
                          activity: a,
                          elapsed: _elapsed,
                          compact: compact,
                          tailChars: tailChars,
                          gpu: gpu,
                          onOpenGrafana: widget.onOpenGrafana,
                        ),
                        // Quanto margine resta all'autopilota: una riga sola,
                        // quieta, perché il compito può durare un'ora e mezza.
                        if (a.autopilotLine != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            a.autopilotLine!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 10.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The signature: a soft bar that breathes with the phase colour.
  Widget _spine(Color color) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final t = 0.35 + _pulse.value * 0.65;
        return Container(
          width: _spineWidth,
          margin: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: t),
            borderRadius: BorderRadius.circular(4),
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: t * 0.5), blurRadius: 8),
            ],
          ),
        );
      },
    );
  }
}
