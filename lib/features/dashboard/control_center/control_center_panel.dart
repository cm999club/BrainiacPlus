import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/brand.dart';
import '../../../core/utils/relative_time.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../routes/app_routes.dart';
import '../machine/machine_part.dart';
import '../machine/machine_format.dart';
import '../widgets/hud/hud_theme.dart';
import '../widgets/machine/live_trace.dart';
import '../widgets/machine/machine_l10n.dart';
import '../widgets/machine/machine_page.dart';
import '../widgets/machine/machine_readouts.dart' show fillColor;
import 'control_center_wire.dart';

/// The «Centro di controllo»: the card the tray opens. The machine's
/// vitals, what the agents are doing and for which project, who is
/// connected, and the three things one does from a tray — open the app,
/// look at the agents, quit.
///
/// It owns nothing: it draws the [pulse] the app sent and turns every
/// button into a callback. Null [pulse]: the app has not said anything yet.
class ControlCenterPanel extends StatefulWidget {
  final ControlPulse? pulse;

  final VoidCallback onClose;
  final VoidCallback onOpenApp;
  final void Function(String route) onOpenRoute;
  final void Function(String path) onOpenProject;
  final void Function(String taskId) onCancelTask;
  final VoidCallback onQuit;

  /// The clock of «3 min fa»; tests fix it.
  final DateTime Function() now;

  const ControlCenterPanel({
    super.key,
    required this.pulse,
    required this.onClose,
    required this.onOpenApp,
    required this.onOpenRoute,
    required this.onOpenProject,
    required this.onCancelTask,
    required this.onQuit,
    this.now = DateTime.now,
  });

  @override
  State<ControlCenterPanel> createState() => _ControlCenterPanelState();
}

class _ControlCenterPanelState extends State<ControlCenterPanel> {
  /// «Esci» was pressed while something was running: the footer asks.
  bool _confirmQuit = false;

  void _quit() {
    final busy = widget.pulse?.busyCount ?? 0;
    if (busy > 0 && !_confirmQuit) {
      setState(() => _confirmQuit = true);
      return;
    }
    widget.onQuit();
  }

  @override
  Widget build(BuildContext context) {
    final pulse = widget.pulse;
    const radius = BorderRadius.all(Radius.circular(_Look.cardRadius));
    return Padding(
      padding: const EdgeInsets.all(kControlCenterMargin),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Neon.violet.withValues(alpha: 0.38),
              blurRadius: 22,
              spreadRadius: -6,
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: CosmicBackdrop(
              focus: const Alignment(-0.2, -0.9),
              seed: 11,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Header(pulse: pulse, onClose: widget.onClose),
                    Expanded(
                      child: pulse == null
                          ? const _Connecting()
                          : _Body(
                              pulse: pulse,
                              now: widget.now(),
                              onOpenRoute: widget.onOpenRoute,
                              onOpenProject: widget.onOpenProject,
                              onCancelTask: widget.onCancelTask,
                            ),
                    ),
                    _Footer(
                      busy: pulse?.busyCount ?? 0,
                      confirmQuit: _confirmQuit,
                      onOpenApp: widget.onOpenApp,
                      onAgents: () => widget.onOpenRoute(AppRoutes.agentRuns),
                      onQuit: _quit,
                      onCancelQuit: () => setState(() => _confirmQuit = false),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The numbers of the look, in one place.
abstract final class _Look {
  static const cardRadius = 24.0;
  static const gutter = 16.0;

  static final glass = Colors.white.withValues(alpha: 0.065);
  static final glassStrong = Colors.white.withValues(alpha: 0.10);
  static final edge = Colors.white.withValues(alpha: 0.11);

  static const amber = HudTheme.amber;
  static const ok = HudTheme.ok;

  /// The two ends of a gauge's arc for a tone of the machine: calm is the
  /// cosmic violet, attention warms up, alarm is coral to red.
  static List<Color> arc(Color tone) {
    if (tone == HudTheme.danger) return const [Neon.coral, HudTheme.danger];
    if (tone == HudTheme.amber) return const [Neon.orange, HudTheme.amber];
    return const [Neon.periwinkle, Neon.violet];
  }
}

Color _toneOf(ControlVital v) {
  final p = v.percent;
  if (p == null) return MachineText.faint;
  return v.fills ? fillColor(p) : HudTheme.statusColor(p);
}

String? _wordOf(ControlVital v, AppLocalizations t) {
  final p = v.percent;
  if (p == null) return null;
  return v.fills ? fillWordIn(t, p) : loadWordIn(t, p);
}

class _Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? tint;

  const _Glass({
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.radius = 16,
    this.onTap,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: _Look.edge),
    );
    return Material(
      color: tint ?? _Look.glass,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: Colors.white.withValues(alpha: 0.05),
        splashColor: Neon.violet.withValues(alpha: 0.18),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  final ControlPulse? pulse;
  final VoidCallback onClose;

  const _Header({required this.pulse, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = pulse;
    final engine = [
      if (p != null && p.engine.isNotEmpty) p.engine,
      if (p != null && p.model.isNotEmpty) p.model,
    ].join(' · ');
    final speed = p?.speed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_Look.gutter, 14, 8, 10),
      child: Row(
        children: [
          const BrandMark(size: 38),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        t.ccTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: MachineText.primary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (p != null) _StatePill(pulse: p),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (p != null) ModelMark(model: p.model, size: 14, gap: 6),
                    Flexible(
                      child: Text(
                        engine.isEmpty ? 'BrainiacPlus' : engine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: MachineText.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    if (speed != null) ...[
                      const SizedBox(width: 8),
                      Icon(AppIcons.zap, size: 11, color: Neon.peach),
                      const SizedBox(width: 2),
                      Text(
                        t.ccSpeed(speed.round().toString()),
                        style: const TextStyle(
                          color: Neon.peach,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: MachineText.tabular,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: t.ccClose,
            onPressed: onClose,
            color: MachineText.muted,
            icon: const Icon(AppIcons.close, size: 18),
          ),
        ],
      ),
    );
  }
}

/// What the app is doing, in two words: someone is waiting for you, it is
/// working, or all is quiet.
class _StatePill extends StatelessWidget {
  final ControlPulse pulse;

  const _StatePill({required this.pulse});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final waiting = pulse.tasks.any((x) => x.needsInput);
    final working = pulse.busyCount > 0;
    final (Color color, String word) = waiting
        ? (_Look.amber, t.ccStateNeedsYou)
        : working
        ? (Neon.coral, t.ccStateWorking)
        : (_Look.ok, t.ccStateIdle);
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.42)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Beacon(color: color, live: waiting || working, size: 7),
          const SizedBox(width: 6),
          Text(
            word,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// A dot; [live], it breathes (never in a test, never with «Rimuovi
/// animazioni»).
class _Beacon extends StatefulWidget {
  final Color color;
  final bool live;
  final double size;

  const _Beacon({required this.color, required this.live, this.size = 8});

  @override
  State<_Beacon> createState() => _BeaconState();
}

class _BeaconState extends State<_Beacon> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final moving = widget.live && cosmicMotion(context);
    if (moving && !_breath.isAnimating) {
      _breath.repeat(reverse: true);
    } else if (!moving && _breath.isAnimating) {
      _breath.stop();
    }
    return AnimatedBuilder(
      animation: _breath,
      builder: (context, _) {
        final glow = moving ? 0.35 + 0.55 * _breath.value : 0.0;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color,
            boxShadow: [
              if (widget.live)
                BoxShadow(
                  color: widget.color.withValues(alpha: moving ? glow : 0.5),
                  blurRadius: widget.size,
                  spreadRadius: moving ? widget.size * 0.25 * glow : 0,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: Neon.lilac),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.ccWaiting,
          style: TextStyle(color: MachineText.muted, fontSize: 13),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Body
// ---------------------------------------------------------------------------

class _Body extends StatelessWidget {
  final ControlPulse pulse;
  final DateTime now;
  final void Function(String route) onOpenRoute;
  final void Function(String path) onOpenProject;
  final void Function(String taskId) onCancelTask;

  const _Body({
    required this.pulse,
    required this.now,
    required this.onOpenRoute,
    required this.onOpenProject,
    required this.onCancelTask,
  });

  static String _routeOf(MachinePart part) => switch (part) {
    MachinePart.cpu => AppRoutes.cpuDetail,
    MachinePart.memory => AppRoutes.ramDetail,
    MachinePart.gpu => AppRoutes.gpuDetail,
    MachinePart.disk => AppRoutes.diskDetail,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final open = pulse.openTasks.toList();
    final recent = pulse.tasks.where((x) => !x.open).toList();
    final projects = controlProjectsOf(pulse.tasks);
    final disk = pulse.vital(MachinePart.disk.name);
    final nothing = open.isEmpty && pulse.work.isEmpty;
    final workCount = open.length + pulse.work.length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(_Look.gutter, 2, _Look.gutter, 14),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, part) in const [
              MachinePart.cpu,
              MachinePart.memory,
              MachinePart.gpu,
            ].indexed) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: _VitalTile(
                  part: part,
                  vital:
                      pulse.vital(part.name) ??
                      ControlVital(
                        part: part.name,
                        percent: null,
                        fills: part == MachinePart.memory,
                      ),
                  onOpen: () => onOpenRoute(_routeOf(part)),
                ),
              ),
            ],
          ],
        ),
        if (disk != null && disk.percent != null) ...[
          const SizedBox(height: 10),
          _DiskBar(
            vital: disk,
            onOpen: () => onOpenRoute(_routeOf(MachinePart.disk)),
          ),
        ],
        _SectionTitle(
          t.ccSectionWork,
          trailing: workCount == 0 ? null : '$workCount',
        ),
        if (nothing)
          const _NoWork()
        else ...[
          for (final task in open)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _TaskRow(
                task: task,
                now: now,
                onOpen: () => onOpenRoute(AppRoutes.agentRuns),
                onCancel: task.needsInput ? null : () => onCancelTask(task.id),
              ),
            ),
          for (final w in pulse.work)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _WorkRow(work: w),
            ),
        ],
        if (projects.isNotEmpty) ...[
          _SectionTitle(t.ccSectionProjects),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in projects)
                _ProjectChip(project: p, onOpen: () => onOpenProject(p.path)),
            ],
          ),
        ],
        if (recent.isNotEmpty) ...[
          _SectionTitle(t.ccSectionRecent),
          for (final task in recent)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _TaskRow(
                task: task,
                now: now,
                onOpen: () => onOpenRoute(AppRoutes.agentRuns),
                onCancel: null,
              ),
            ),
        ],
        if (pulse.phones.isNotEmpty || pulse.clients.isNotEmpty) ...[
          _SectionTitle(t.ccSectionLinked),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final name in pulse.phones)
                _LinkChip(icon: AppIcons.smartphone, name: name),
              for (final name in pulse.clients)
                _LinkChip(icon: AppIcons.plug, name: name),
            ],
          ),
        ],
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final String? trailing;

  const _SectionTitle(this.text, {this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 9),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: TextStyle(
                color: MachineText.faint,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 2.2,
              ),
            ),
          ),
        ),
        if (trailing != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
              color: _Look.glassStrong,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              trailing!,
              style: TextStyle(
                color: MachineText.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                fontFeatures: MachineText.tabular,
              ),
            ),
          ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Machine
// ---------------------------------------------------------------------------

/// The short name on a gauge: the three every panel of this kind uses.
String _shortName(MachinePart part) => switch (part) {
  MachinePart.cpu => 'CPU',
  MachinePart.memory => 'RAM',
  MachinePart.gpu => 'GPU',
  MachinePart.disk => 'SSD',
};

/// One part as an instrument: the arc and its number, the state in a
/// word, the last minutes, one fact. A tap opens its page in the app.
class _VitalTile extends StatelessWidget {
  final MachinePart part;
  final ControlVital vital;
  final VoidCallback onOpen;

  const _VitalTile({
    required this.part,
    required this.vital,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = vital.percent;
    final tone = _toneOf(vital);
    final word = _wordOf(vital, t);
    final title = part.titleIn(context);
    return Semantics(
      button: true,
      label: [
        title,
        if (p != null) '${p.round()} %',
        ?word,
        ...vital.facts,
        for (final p in vital.pools) '${p.label} ${p.usedOf}',
      ].join(', '),
      excludeSemantics: true,
      child: Tooltip(
        message: t.machineOpenInBoard(title),
        child: _Glass(
          onTap: onOpen,
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
          child: Column(
            children: [
              SizedBox(
                width: 84,
                height: 76,
                child: CustomPaint(
                  painter: _GaugePainter(
                    percent: p,
                    colors: _Look.arc(tone),
                    track: Colors.white.withValues(alpha: 0.09),
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text.rich(
                        TextSpan(
                          text: p == null ? '—' : '${p.round()}',
                          children: [
                            if (p != null)
                              TextSpan(
                                text: '%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: MachineText.muted,
                                ),
                              ),
                          ],
                        ),
                        style: TextStyle(
                          color: MachineText.primary,
                          fontSize: 24,
                          fontWeight: FontWeight.w300,
                          letterSpacing: -0.8,
                          fontFeatures: MachineText.tabular,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                _shortName(part),
                style: TextStyle(
                  color: MachineText.primary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                word ?? '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p == null
                      ? MachineText.faint
                      : tone.withValues(alpha: 1).lighten(),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 18,
                child: LayoutBuilder(
                  builder: (context, box) => Sparkline(
                    values: vital.series,
                    color: _Look.arc(tone).first,
                    width: box.maxWidth,
                    height: 18,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              // Two lines for every gauge, so the three stay level.
              SizedBox(
                height: 28,
                child: vital.pools.isNotEmpty
                    ? _PoolBars(pools: vital.pools)
                    : Center(
                        child: Text(
                          vital.note ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: MachineText.muted,
                            fontSize: 10.5,
                            height: 1.25,
                            fontFeatures: MachineText.tabular,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The GPU's memory under its gauge: one mini bar per pool, the card's
/// VRAM and the RAM it borrows, the slow one in amber.
class _PoolBars extends StatelessWidget {
  final List<ControlPool> pools;

  const _PoolBars({required this.pools});

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('cc.gpu.pools'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final (i, p) in pools.take(2).indexed) ...[
          if (i > 0) const SizedBox(height: 3),
          SizedBox(
            height: 12,
            child: Row(
              children: [
                SizedBox(
                  width: 54,
                  child: Text(
                    p.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: MachineText.muted,
                      fontSize: 9.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 4,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ColoredBox(
                              color: Colors.white.withValues(alpha: 0.09),
                            ),
                          ),
                          FractionallySizedBox(
                            widthFactor: (p.percent / 100).clamp(0.0, 1.0),
                            heightFactor: 1,
                            child: ColoredBox(
                              color: p.slow
                                  ? HudTheme.amber
                                  : p.percent >= fillAlarm
                                  ? HudTheme.danger
                                  : HudTheme.ok,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 26,
                  child: Text(
                    '${p.percent.round()}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: MachineText.muted,
                      fontSize: 9.5,
                      height: 1.2,
                      fontFeatures: MachineText.tabular,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

extension on Color {
  /// The state colours were chosen for marks; as small text on the night
  /// they need more light (indigo alone makes under 4.5:1).
  Color lighten() => Color.lerp(this, Colors.white, 0.38)!;
}

/// A 270° arc, open at the bottom: the track, then the value in a gradient
/// with a bright cap where it ends.
class _GaugePainter extends CustomPainter {
  final double? percent;
  final List<Color> colors;
  final Color track;

  _GaugePainter({
    required this.percent,
    required this.colors,
    required this.track,
  });

  static const _start = math.pi * 0.75;
  static const _sweep = math.pi * 1.5;
  static const _stroke = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height * 1.12) / 2 - _stroke / 2;
    final center = Offset(size.width / 2, radius + _stroke / 2);
    final rect = Rect.fromCircle(center: center, radius: radius);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, _start, _sweep, false, base..color = track);

    final p = percent;
    if (p == null) return;
    final value = (p.clamp(0, 100) / 100) * _sweep;
    if (value <= 0.01) return;
    final shader = SweepGradient(
      startAngle: 0,
      endAngle: _sweep,
      colors: colors,
      transform: const GradientRotation(_start - 0.12),
    ).createShader(rect);
    canvas.drawArc(
      rect,
      _start,
      value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.round
        ..color = colors.last.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawArc(
      rect,
      _start,
      value,
      false,
      base
        ..color = Colors.white
        ..shader = shader,
    );
    final end = _start + value;
    canvas.drawCircle(
      center + Offset(math.cos(end), math.sin(end)) * radius,
      _stroke * 0.26,
      Paint()..color = Colors.white.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.percent != percent || old.colors != colors || old.track != track;
}

/// The disk fills slowly: a line, not an instrument.
class _DiskBar extends StatelessWidget {
  final ControlVital vital;
  final VoidCallback onOpen;

  const _DiskBar({required this.vital, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = vital.percent ?? 0;
    final tone = _toneOf(vital);
    final title = MachinePart.disk.titleIn(context);
    return Semantics(
      button: true,
      label: [title, '${p.round()} %', ...vital.facts].join(', '),
      excludeSemantics: true,
      child: Tooltip(
        message: t.machineOpenInBoard(title),
        child: _Glass(
          onTap: onOpen,
          radius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(AppIcons.disk, size: 15, color: MachineText.muted),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  color: MachineText.primary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: SizedBox(
                    height: 5,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Colors.white.withValues(alpha: 0.09)),
                        FractionallySizedBox(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: (p / 100).clamp(0.0, 1.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: _Look.arc(tone)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                flex: 5,
                child: Text(
                  vital.note ?? '${p.round()} %',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MachineText.muted,
                    fontSize: 11.5,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Work
// ---------------------------------------------------------------------------

class _NoWork extends StatelessWidget {
  const _NoWork();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return _Glass(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Neon.violet.withValues(alpha: 0.22),
            ),
            child: const Icon(AppIcons.sparkles, size: 16, color: Neon.lilac),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.ccNoWork,
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  t.ccNoWorkHint,
                  style: TextStyle(
                    color: MachineText.muted,
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One task of the queue: what it is, for which project, how far, and a
/// way to stop it. A tap opens the runs in the app.
class _TaskRow extends StatelessWidget {
  final ControlTask task;
  final DateTime now;
  final VoidCallback onOpen;

  /// Null: nothing to stop (it ended, or it waits for an answer).
  final VoidCallback? onCancel;

  const _TaskRow({
    required this.task,
    required this.now,
    required this.onOpen,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final when = task.open ? task.startedAt : task.finishedAt;
    final project = task.projectPath;
    final facts = [
      if (project != null && project.isNotEmpty) projectNameOf(project),
      t.ccTaskState(task.status),
      if (task.steps > 0 && task.open) t.ccTaskSteps(task.steps),
      if (when != null && !task.queued)
        formatRelativeTime(when, now: now, words: relativeWordsOf(t)),
    ].join(' · ');
    final detail = task.detail;
    return _Glass(
      onTap: onOpen,
      radius: 14,
      tint: task.needsInput ? _Look.amber.withValues(alpha: 0.10) : null,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Center(child: _TaskGlyph(task: task)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  facts,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MachineText.muted,
                    fontSize: 11.5,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
                if (detail != null && task.running) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Neon.lilac, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          if (onCancel != null)
            IconButton(
              tooltip: t.ccStopTask(task.title),
              onPressed: onCancel,
              visualDensity: VisualDensity.compact,
              color: MachineText.muted,
              icon: const Icon(AppIcons.stop, size: 14),
            )
          else
            const SizedBox(width: 6),
        ],
      ),
    );
  }
}

/// The task's state as a mark: colour and shape together, never colour
/// alone.
class _TaskGlyph extends StatelessWidget {
  final ControlTask task;

  const _TaskGlyph({required this.task});

  @override
  Widget build(BuildContext context) {
    if (task.running) {
      return const _Beacon(color: Neon.coral, live: true, size: 9);
    }
    if (task.queued) {
      return Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Neon.periwinkle, width: 1.6),
        ),
      );
    }
    if (task.needsInput) {
      return const Icon(AppIcons.hand, size: 15, color: _Look.amber);
    }
    if (task.status == 'completed') {
      return const Icon(AppIcons.check, size: 15, color: _Look.ok);
    }
    return const Icon(AppIcons.warning, size: 14, color: _Look.amber);
  }
}

class _WorkRow extends StatelessWidget {
  final ControlWork work;

  const _WorkRow({required this.work});

  @override
  Widget build(BuildContext context) => _Glass(
    radius: 14,
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    child: Row(
      children: [
        const SizedBox(
          width: 18,
          child: Center(
            child: _Beacon(color: Neon.magenta, live: true, size: 9),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            work.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: MachineText.primary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          work.state,
          style: TextStyle(color: MachineText.muted, fontSize: 11.5),
        ),
      ],
    ),
  );
}

class _ProjectChip extends StatelessWidget {
  final ControlProject project;
  final VoidCallback onOpen;

  const _ProjectChip({required this.project, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final live = project.running > 0;
    return Semantics(
      button: true,
      label:
          '${t.ccProjectOpen(project.name)}, '
          '${t.ccProjectCount(project.total)}',
      excludeSemantics: true,
      child: Tooltip(
        message: t.ccProjectOpen(project.name),
        child: _Glass(
          onTap: onOpen,
          radius: 99,
          padding: const EdgeInsets.fromLTRB(10, 6, 7, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.folder,
                size: 13,
                color: live ? Neon.peach : MachineText.muted,
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 190),
                child: Text(
                  project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Container(
                constraints: const BoxConstraints(minWidth: 18),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  gradient: live ? Neon.warmGradient : null,
                  color: live ? null : _Look.glassStrong,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${project.total}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: live ? Neon.night : MachineText.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkChip extends StatelessWidget {
  final IconData icon;
  final String name;

  const _LinkChip({required this.icon, required this.name});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(9, 5, 11, 5),
    decoration: BoxDecoration(
      color: _Look.glass,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: _Look.edge),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: _Look.ok),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: MachineText.primary, fontSize: 11.5),
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Footer
// ---------------------------------------------------------------------------

class _Footer extends StatelessWidget {
  final int busy;
  final bool confirmQuit;
  final VoidCallback onOpenApp;
  final VoidCallback onAgents;
  final VoidCallback onQuit;
  final VoidCallback onCancelQuit;

  const _Footer({
    required this.busy,
    required this.confirmQuit,
    required this.onOpenApp,
    required this.onAgents,
    required this.onQuit,
    required this.onCancelQuit,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Neon.night.withValues(alpha: 0.42),
        border: Border(top: BorderSide(color: _Look.edge)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(_Look.gutter, 12, _Look.gutter, 14),
        child: confirmQuit && busy > 0
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      t.ccQuitWarn(busy),
                      style: TextStyle(
                        color: MachineText.primary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _GhostButton(
                          label: t.commonCancel,
                          onPressed: onCancelQuit,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _GhostButton(
                          icon: AppIcons.power,
                          label: t.clQuitStop,
                          danger: true,
                          onPressed: onQuit,
                        ),
                      ),
                    ],
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: _PrimaryButton(
                      label: t.ccOpenApp,
                      onPressed: onOpenApp,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _GhostButton(
                    icon: AppIcons.agents,
                    label: t.ccAgents,
                    onPressed: onAgents,
                  ),
                  const SizedBox(width: 8),
                  _GhostButton(
                    icon: AppIcons.power,
                    label: t.ccQuit,
                    danger: true,
                    onPressed: onQuit,
                  ),
                ],
              ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const _PrimaryButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: Neon.buttonGradient,
      borderRadius: BorderRadius.circular(13),
      boxShadow: [
        BoxShadow(
          color: Neon.magenta.withValues(alpha: 0.28),
          blurRadius: 16,
          spreadRadius: -4,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(13),
        child: SizedBox(
          height: 42,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(AppIcons.open, size: 15, color: Colors.white),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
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

class _GhostButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool danger;
  final VoidCallback onPressed;

  const _GhostButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFFF9B8F) : MachineText.primary;
    return Material(
      color: danger ? Neon.coral.withValues(alpha: 0.12) : _Look.glassStrong,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(
          color: danger ? Neon.coral.withValues(alpha: 0.40) : _Look.edge,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
