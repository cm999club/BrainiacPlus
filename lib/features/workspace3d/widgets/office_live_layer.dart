import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../office/presence.dart';
import '../office/workstation_parts.dart' show kWorkstationSize;
import '../render/room_camera.dart';
import '../render/room_painter.dart' show RoomShell;
import '../render/room_quality.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import 'office_overlay.dart' show presenceColor;

/// One lively workstation as the overlay draws it: the ring on its floor,
/// the point the thread of light from the Core reaches, and why it is
/// lively.
typedef LiveMark = ({
  String entityId,
  Vec3 floor,
  double radius,
  Vec3 top,
  PresenceKind kind,
});

/// Whether [kind] moves in the room: only «al lavoro» and «serve te»
/// (spec, «Disegno»). Everything else is said by the tint and the words.
bool isLively(PresenceKind kind) =>
    kind == PresenceKind.working || kind == PresenceKind.needsYou;

/// The mark of the workstation [e] in state [kind]; null when [e] is not a
/// workstation or [kind] does not move.
LiveMark? liveMarkOf(SceneEntity? e, PresenceKind kind) {
  if (e == null || !isLively(kind) || e.get<Workstation>() == null) {
    return null;
  }
  final place = e.get<Placement>() ?? const Placement();
  final halfY = kWorkstationSize.y * place.scale / 2;
  return (
    entityId: e.id,
    floor: Vec3(place.pos.x, place.pos.y - halfY, place.pos.z),
    radius:
        math.max(kWorkstationSize.x, kWorkstationSize.z) * place.scale * 0.55,
    top: Vec3(place.pos.x, place.pos.y + halfY + 0.05, place.pos.z),
    kind: kind,
  );
}

/// How many dots run along a thread.
const kThreadDots = 3;

/// Threads run per second: a dot goes from the Core to the workstation in
/// `1 / kThreadSpeed` seconds.
const kThreadSpeed = 0.5;

/// Where the dots of a thread are at time [t] (seconds), as fractions of
/// the way from the Core (0) to the workstation (1).
List<double> threadDots(double t) => [
  for (var i = 0; i < kThreadDots; i++)
    (t * kThreadSpeed + i / kThreadDots) % 1,
];

/// The time between two frames of the overlay at [fps] frames per second
/// (`RoomTierSpec.liveFps`, never 0 here).
Duration liveFrameOf(int fps) => Duration(microseconds: 1000000 ~/ fps);

/// The time between two frames of the overlay at «Piena»: about 30 per
/// second.
final kLiveFrame = liveFrameOf(kFullDetail.liveFps);

/// The radius of the sphere inside the Core's square: the thread starts at
/// its edge, not inside the widget.
const double _coreRadius = RoomShell.coreDiameter / 4;

/// Draws, over the scene, a ring on the floor of every lively workstation
/// and, for the one at work, a thread of light from the Core with dots
/// running along it. It repaints on [clock] alone: the scene under it
/// never repaints for the animation.
class OfficeLivePainter extends CustomPainter {
  final OrbitCamera camera;
  final List<LiveMark> marks;
  final ValueListenable<double> clock;

  OfficeLivePainter({
    required this.camera,
    required this.marks,
    required this.clock,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0 || marks.isEmpty) return;
    final t = clock.value;
    // Un respiro lento, uguale per tutti: l'anello pulsa, non gira.
    final breath = 0.5 + 0.5 * math.sin(t * 2 * math.pi * 0.6);
    Offset? at(Vec3 v) {
      final p = camera.project(v, w, h);
      return p == null ? null : Offset(p.x, p.y);
    }

    for (final m in marks) {
      final color = presenceColor(m.kind);
      // L'anello: un cerchio sul pavimento, spezzato dove non si proietta.
      final ring = Path();
      var open = false;
      const steps = 40;
      final r = m.radius * (1 + 0.06 * breath);
      for (var i = 0; i <= steps; i++) {
        final a = i / steps * 2 * math.pi;
        final p = at(m.floor + Vec3(math.cos(a) * r, 0.01, math.sin(a) * r));
        if (p == null) {
          open = false;
          continue;
        }
        if (open) {
          ring.lineTo(p.dx, p.dy);
        } else {
          ring.moveTo(p.dx, p.dy);
          open = true;
        }
      }
      canvas.drawPath(
        ring,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.45 + 0.4 * breath),
      );
      if (m.kind != PresenceKind.working) continue;

      // Il filo di luce dal Core: la GPU è sua, il lavoro arriva da lì.
      final core = RoomShell.core;
      final from = core + (m.top - core).normalized() * _coreRadius;
      final a = at(from), b = at(m.top);
      if (a == null || b == null) continue;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: 0.35),
      );
      final dot = Paint()..color = color.withValues(alpha: 0.9);
      for (final f in threadDots(t)) {
        final p = at(from.lerp(m.top, f));
        if (p != null) canvas.drawCircle(p, 2.5, dot);
      }
    }
  }

  @override
  bool shouldRepaint(OfficeLivePainter old) =>
      old.camera != camera ||
      !identical(old.clock, clock) ||
      !listEquals(old.marks, marks);
}

/// The animated layer of the office: [OfficeLivePainter] driven by a
/// clock that runs **only** while a mark is lively, [animate] is true
/// (power saving off), [liveFps] is not 0 («Essenziale») and the system
/// has not turned animations off; a muted route ([TickerMode]) stops it
/// too. Stopped, the signs stay, still, in a defined final state (the
/// clock at 0), never frozen mid-pulse. In its own [RepaintBoundary], so
/// its frames never repaint the room.
///
/// The clock is a periodic timer of `liveFrameOf(liveFps)`, not a Ticker:
/// a running
/// Ticker asks for a frame on every vsync (60–144 Hz) even when it skips
/// the paint, and every one of those frames runs the app's whole pipeline.
/// The timer asks for one only when the signs move, about 30 a second.
///
/// The camera comes from a [ValueListenable]: a camera step repaints the
/// signs where they are now without rebuilding the screen around them.
class OfficeLiveLayer extends StatefulWidget {
  final ValueListenable<OrbitCamera> camera;
  final List<LiveMark> marks;

  /// False with power saving on.
  final bool animate;

  /// Frames per second of the room's quality tier (`RoomTierSpec.liveFps`);
  /// 0 keeps the signs still.
  final int liveFps;

  const OfficeLiveLayer({
    super.key,
    required this.camera,
    required this.marks,
    required this.animate,
    required this.liveFps,
  });

  @override
  State<OfficeLiveLayer> createState() => _OfficeLiveLayerState();
}

class _OfficeLiveLayerState extends State<OfficeLiveLayer> {
  Timer? _timer;

  /// The rate [_timer] runs at.
  int _fps = 0;
  final _clock = ValueNotifier<double>(0);

  void _sync() {
    final fps = widget.liveFps;
    final run =
        widget.animate &&
        fps > 0 &&
        widget.marks.isNotEmpty &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (_timer != null && (!run || fps != _fps)) {
      _timer!.cancel();
      _timer = null;
    }
    if (run && _timer == null) {
      final frame = liveFrameOf(fps);
      final step = frame.inMicroseconds / 1e6;
      _fps = fps;
      _timer = Timer.periodic(frame, (_) => _clock.value += step);
    } else if (!run) {
      // Fermo: lo stato finale definito, non un fotogramma a metà respiro.
      _clock.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(OfficeLiveLayer old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.marks.isEmpty) return const SizedBox.expand();
    return RepaintBoundary(
      child: ValueListenableBuilder<OrbitCamera>(
        valueListenable: widget.camera,
        builder: (context, camera, _) => CustomPaint(
          size: Size.infinite,
          painter: OfficeLivePainter(
            camera: camera,
            marks: widget.marks,
            clock: _clock,
          ),
        ),
      ),
    );
  }
}
