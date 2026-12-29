import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/gpu_metrics_service.dart';
import '../../controllers/gpu_metrics_provider.dart';
import '../../controllers/machine_history_provider.dart';
import '../../controllers/system_metrics_provider.dart';
import '../../machine/machine_format.dart';
import '../../machine/machine_part.dart';
import '../hud/hud_theme.dart';
import 'live_trace.dart';
import 'machine_page.dart';
import 'machine_readouts.dart';
import '../../../../core/l10n/l10n.dart';
import 'machine_l10n.dart';

/// What a part reads at a glance, from the app's live state: shared by the
/// top bar's card and the detached window, so they never disagree.
class PartReading {
  final double? percent;

  /// A part that fills up (memory, disk) rather than works.
  final bool fills;
  final List<double> series;
  final List<String> facts;

  /// The language of [word]; without it, Italian.
  final AppLocalizations? l10n;

  const PartReading({
    required this.percent,
    required this.fills,
    required this.series,
    required this.facts,
    this.l10n,
  });

  Color get tone {
    final p = percent;
    if (p == null) return MachineText.faint;
    return fills ? fillColor(p) : HudTheme.statusColor(p);
  }

  String? get word {
    final p = percent;
    if (p == null) return null;
    final t = l10n ?? italianL10n;
    return fills ? fillWordIn(t, p) : loadWordIn(t, p);
  }
}

PartReading readPart(
  MachinePart part,
  SystemMetrics m,
  MachineHistory history,
  GpuMetrics? gpu, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  switch (part) {
    case MachinePart.cpu:
      final cores = m.perCoreUsage;
      final busiest = cores.isEmpty
          ? null
          : cores.indexed.reduce((a, b) => b.$2 > a.$2 ? b : a);
      return PartReading(
        l10n: t,
        percent: m.hasReading ? m.cpuUsage : null,
        fills: false,
        series: history.cpu,
        facts: [
          if (m.cpuTempC != null)
            t.machineFactTemperature('${m.cpuTempC!.round()}'),
          if (busiest != null)
            t.machineFactBusiest('${busiest.$1}', itPercent(busiest.$2)),
        ],
      );
    case MachinePart.memory:
      return PartReading(
        l10n: t,
        percent: m.hasReading ? m.memoryUsage : null,
        fills: true,
        series: history.ram,
        facts: [
          if (m.hasReading)
            t.machineOf(
              itBytesFromMB(m.usedMemoryMB),
              itBytesFromMB(m.totalMemoryMB),
            ),
          if (m.swapTotalMB > 0)
            t.machineFactSwap(
              itBytesFromMB(m.swapUsedMB),
              itBytesFromMB(m.swapTotalMB),
            ),
        ],
      );
    case MachinePart.gpu:
      final used = gpu?.vramUsedMB;
      final total = gpu?.vramTotalMB;
      return PartReading(
        l10n: t,
        percent: gpu?.busyPercent?.toDouble(),
        fills: false,
        series: history.gpuBusy,
        facts: [
          if (used != null && total != null)
            t.machineFactVram(
              itBytesFromMB(used),
              itBytesFromMB(total),
              itBytesFromMB(total - used),
            ),
          if (gpu?.temperatureC != null)
            [
              '${gpu!.temperatureC!.round()} °C',
              if (gpu.powerWatts != null) '${gpu.powerWatts!.round()} W',
            ].join(' · '),
        ],
      );
    case MachinePart.disk:
      return PartReading(
        l10n: t,
        percent: m.hasReading ? m.diskUsage : null,
        fills: true,
        series: const [],
        facts: [
          if (m.totalDiskGB > 0)
            t.machineFactDiskFree(
              itBytesFromMB(m.freeDiskGB * 1024),
              itBytesFromMB(m.totalDiskGB * 1024),
            ),
        ],
      );
  }
}

/// What a part looks like at a glance: the card that opens when the
/// pointer rests on its number in the top bar. The value, its state in
/// words, the last minutes, two facts — the detail page stays one click
/// away, on the number itself.
class MachinePreviewCard extends ConsumerWidget {
  final MachinePart part;

  const MachinePreviewCard({super.key, required this.part});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(systemMetricsProvider);
    final history = ref.watch(machineHistoryProvider);
    final gpu = ref.watch(gpuMetricsProvider);

    final r = readPart(part, m, history, gpu, l10n: context.l10n);
    final percent = r.percent;
    final fills = r.fills;
    final series = r.series;
    final facts = r.facts;

    final p = percent;
    final tone = r.tone;
    final recent = series.length > 45
        ? series.sublist(series.length - 45)
        : series;

    return Container(
      width: 280,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: HudTheme.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  part.titleIn(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: MachineText.muted, fontSize: 12.5),
                ),
              ),
              const SizedBox(width: 8),
              if (p != null)
                Text(
                  fills
                      ? fillWordIn(context.l10n, p)
                      : loadWordIn(context.l10n, p),
                  style: TextStyle(
                    color: tone,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            p == null ? '—' : '${p.round()} %',
            style: TextStyle(
              color: MachineText.primary,
              fontSize: 34,
              fontWeight: FontWeight.w300,
              letterSpacing: -1,
              fontFeatures: MachineText.tabular,
            ),
          ),
          if (recent.length >= 2) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 44,
              child: LiveTrace(
                values: recent,
                capacity: 45,
                showScale: false,
                color: tone,
                bands: fills
                    ? const [fillAttention, fillAlarm]
                    : const [50, 85],
                semanticsLabel: context.l10n.machinePreviewTrace(
                  part.titleIn(context),
                ),
              ),
            ),
          ],
          for (final f in facts) ...[
            const SizedBox(height: 6),
            Text(
              f,
              style: TextStyle(
                color: MachineText.primary,
                fontSize: 12.5,
                fontFeatures: MachineText.tabular,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            context.l10n.machinePreviewHint,
            style: TextStyle(color: MachineText.faint, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

/// Shows [MachinePreviewCard] under [child] while the pointer rests on it, or
/// [beside] it: the Binario keeps its numbers at the foot of the window,
/// where under them there is no room.
///
/// After a short wait, so a pointer crossing the bar does not flash four
/// cards; gone as soon as it leaves. Hover only: on touch the number
/// opens the page directly, as it always did.
class MachineHoverPreview extends StatefulWidget {
  final MachinePart part;
  final Widget child;
  final Duration delay;

  /// At the right of [child], their feet on the same line.
  final bool beside;

  const MachineHoverPreview({
    super.key,
    required this.part,
    required this.child,
    this.beside = false,
    this.delay = const Duration(milliseconds: 350),
  });

  @override
  State<MachineHoverPreview> createState() => _MachineHoverPreviewState();
}

class _MachineHoverPreviewState extends State<MachineHoverPreview> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  Timer? _timer;

  void _enter() {
    _timer?.cancel();
    _timer = Timer(widget.delay, () {
      if (mounted && !_portal.isShowing) _portal.show();
    });
  }

  void _exit() {
    _timer?.cancel();
    if (_portal.isShowing) _portal.hide();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            targetAnchor: widget.beside
                ? Alignment.bottomRight
                : Alignment.bottomLeft,
            followerAnchor: widget.beside
                ? Alignment.bottomLeft
                : Alignment.topLeft,
            offset: widget.beside ? const Offset(20, 0) : const Offset(-8, 6),
            child: IgnorePointer(
              child: _FadeIn(child: MachinePreviewCard(part: widget.part)),
            ),
          ),
        ),
        child: MouseRegion(
          onEnter: (_) => _enter(),
          onExit: (_) => _exit(),
          child: widget.child,
        ),
      ),
    );
  }
}

class _FadeIn extends StatelessWidget {
  final Widget child;

  const _FadeIn({required this.child});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * -4),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
