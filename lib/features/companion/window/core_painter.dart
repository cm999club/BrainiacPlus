import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../companion_frame.dart';
import 'core_window_layout.dart';

/// How the Core looks in its own window: the same strokes, colours and paces
/// as the GNOME extension (`core_paint.js`), so that she is one figure on
/// every desktop. A change there is made here too.

const _figureHeight = 250.0;
const _figureWidth = _figureHeight * 237 / 560;
const _figureTop = 50.0;
const _logo = kCoreClosedSize;

const _fire = Color(0xFFFA680A);
const _raspberry = Color(0xFFC23379);
const _orbit = Color(0xFFF7924A);
const _planet = Color(0xFFF0654F);
const _magenta = Color(0xFFEA1CF0);
const _amber = Color(0xFFFFB020);
const _red = Color(0xFFF5584A);
const _green = Color(0xFF3DDC97);
const _hands = Color(0xFF22D3EE);
const _night = Color(0xFF140E28);

enum CorePose { idle, greet, think, divine }

enum _Mark { ear, dots, voice, count, question, tick, bang }

class _Look {
  final Color halo;
  final Color rim;
  final Color orbit;
  final Color planet;
  final double glow;
  final double turns;
  final CorePose pose;
  final _Mark? mark;
  final bool trail;
  final bool pulse;

  const _Look({
    this.halo = _fire,
    this.rim = _raspberry,
    this.orbit = _orbit,
    this.planet = _planet,
    required this.glow,
    required this.turns,
    this.pose = CorePose.idle,
    this.mark,
    this.trail = false,
    this.pulse = false,
  });
}

_Look _lookOf(CompanionMood mood) => switch (mood) {
  CompanionMood.idle => const _Look(glow: 0.34, turns: 0.10),
  CompanionMood.listening => const _Look(
    glow: 0.42,
    turns: 0.12,
    mark: _Mark.ear,
  ),
  CompanionMood.thinking => const _Look(
    halo: _magenta,
    planet: _magenta,
    glow: 0.40,
    turns: 0.32,
    pose: CorePose.think,
    mark: _Mark.dots,
  ),
  CompanionMood.speaking => const _Look(
    halo: Color(0xFFFF5F8F),
    rim: _fire,
    glow: 0.50,
    turns: 0.16,
    mark: _Mark.voice,
  ),
  CompanionMood.working => const _Look(
    halo: _magenta,
    planet: _magenta,
    glow: 0.50,
    turns: 0.50,
    pose: CorePose.think,
    mark: _Mark.count,
    trail: true,
  ),
  CompanionMood.ask => const _Look(
    halo: _amber,
    rim: _fire,
    orbit: _amber,
    glow: 0.52,
    turns: 0.20,
    pose: CorePose.greet,
    mark: _Mark.question,
    pulse: true,
  ),
  CompanionMood.done => const _Look(
    halo: Color(0xFFFFD27A),
    rim: _fire,
    glow: 0.60,
    turns: 0.25,
    pose: CorePose.divine,
    mark: _Mark.tick,
  ),
  CompanionMood.failed => const _Look(
    halo: _red,
    orbit: _red,
    planet: _red,
    glow: 0.50,
    turns: 0.06,
    pose: CorePose.greet,
    mark: _Mark.bang,
    pulse: true,
  ),
};

/// The colour that stands for a mood outside the drawing.
Color coreAccentOf(CompanionMood mood) => switch (mood) {
  CompanionMood.ask => _amber,
  CompanionMood.failed => _red,
  CompanionMood.done => _green,
  _ => _lookOf(mood).halo,
};

/// Turns a second of the orbit in [mood].
double coreTurnsOf(CompanionMood mood) => _lookOf(mood).turns;

/// Her pictures.
class CoreSprites {
  final ui.Image? brain;
  final Map<CorePose, ui.Image> poses;
  const CoreSprites({this.brain, this.poses = const {}});

  static const _dir = 'assets/images/brainiac';
  static const _files = {
    CorePose.idle: '$_dir/idle_corti.webp',
    CorePose.greet: '$_dir/saluto_corti.webp',
    CorePose.think: '$_dir/pensiero_capelli.webp',
    CorePose.divine: '$_dir/divina_capelli.webp',
  };

  static Future<ui.Image?> _read(String file) async {
    try {
      final data = await rootBundle.load(file);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    } on Object {
      // A missing image leaves the halo, the orbit and the mark.
      return null;
    }
  }

  static Future<CoreSprites> load() async {
    final poses = <CorePose, ui.Image>{};
    for (final e in _files.entries) {
      final image = await _read(e.value);
      if (image != null) poses[e.key] = image;
    }
    return CoreSprites(brain: await _read('$_dir/cervello.png'), poses: poses);
  }
}

/// What is drawn now. [before] fades into [mood] as [mix] goes 0 → 1;
/// [openness] 0 is the brain alone, 1 is she; [wake] 0 → 1 when it appears.
class CoreDrawing {
  CompanionMood mood = CompanionMood.idle;
  CompanionMood before = CompanionMood.idle;
  double mix = 1;
  double openness = 0;
  double wake = 0;
  double phase = 0;
  double spin = 0;
  double level = 0;
  int agents = 0;
  int unread = 0;
  bool hands = false;
  bool hover = false;
}

class _Ring {
  final double x;
  final double y;
  final double rx;
  final double ry;
  final double tilt;
  const _Ring(this.x, this.y, this.rx, this.ry, this.tilt);

  static _Ring lerp(_Ring a, _Ring b, double t, double dy) => _Ring(
    _mix(a.x, b.x, t),
    _mix(a.y, b.y, t) + dy,
    _mix(a.rx, b.rx, t),
    _mix(a.ry, b.ry, t),
    _mix(a.tilt, b.tilt, t),
  );

  Offset at(double a) {
    final px = rx * math.cos(a);
    final py = ry * math.sin(a);
    return Offset(
      x + px * math.cos(tilt) - py * math.sin(tilt),
      y + px * math.sin(tilt) + py * math.cos(tilt),
    );
  }
}

const _logoRing = _Ring(
  130 - 0.005 * _logo,
  92 - 0.043 * _logo,
  0.502 * _logo,
  0.182 * _logo,
  -0.3686,
);
const _waistRing = _Ring(
  130,
  _figureTop + _figureHeight * 0.43,
  _figureWidth * 0.62,
  _figureWidth * 0.13,
  0,
);

double _mix(double a, double b, double t) => a + (b - a) * t;

double _smooth(double from, double to, double v) {
  final t = ((v - from) / (to - from)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

class CorePainter extends CustomPainter {
  final CoreDrawing state;
  final CoreSprites sprites;

  CorePainter(this.state, this.sprites, {super.repaint});

  @override
  bool shouldRepaint(CorePainter old) =>
      old.state != state || old.sprites != sprites;

  @override
  void paint(Canvas canvas, Size size) {
    final look = _lookOf(state.mood);
    final old = _lookOf(state.before);
    final o = _smooth(0, 1, state.openness);
    final mix = state.mix;
    final wake = 0.25 + 0.75 * state.wake;
    final breath = math.sin(state.phase * 1.05);
    final pulse = 0.5 + 0.5 * math.sin(state.phase * (look.pulse ? 6 : 2.1));
    final hear = state.mood == CompanionMood.listening ? state.level : 0.0;
    const head = kCoreHead;

    final centre = Offset(
      head.dx,
      _mix(head.dy, _figureTop + _figureHeight * 0.46, o),
    );
    final rx = _mix(72, _figureHeight * 0.36, o) * (1 + 0.16 * hear);
    final ry = _mix(66, _figureHeight * 0.52, o) * (1 + 0.16 * hear);
    final strength =
        look.glow +
        (look.pulse ? 0.22 : 0.08) * pulse +
        0.25 * hear +
        (state.hover ? 0.12 : 0);
    if (mix < 1) {
      _halo(
        canvas,
        centre,
        rx,
        ry,
        old.halo,
        old.rim, //
        old.glow * (1 - mix) * wake,
      );
    }
    _halo(canvas, centre, rx, ry, look.halo, look.rim, strength * mix * wake);

    if (state.mood == CompanionMood.listening) {
      final start = _mix(46, 30, o);
      for (var i = 0; i < 3; i++) {
        final t = (state.phase * 0.55 + i / 3) % 1;
        canvas.drawCircle(
          head - Offset(0, 4 * o),
          start + t * (18 + 22 * state.level),
          _stroke(_orbit, (1 - t) * 0.7 * mix * wake, 1.8),
        );
      }
    }

    final floating = breath * _mix(1.2, 3, o);
    final ring = _Ring.lerp(
      _logoRing,
      _waistRing,
      _smooth(0.1, 0.95, o),
      floating,
    );
    _orbitHalf(canvas, ring, look, false, wake, o);

    final brainAlpha = 1 - _smooth(0.3, 0.75, o);
    final brainSize =
        _logo *
        _mix(1, 0.55, _smooth(0, 0.8, o)) *
        (1 + 0.018 * breath + (state.hover ? 0.05 : 0));
    _sprite(
      canvas,
      sprites.brain,
      Rect.fromCenter(
        center: head + Offset(0, floating),
        width: brainSize,
        height: brainSize,
      ),
      brainAlpha * wake,
    );

    final herAlpha = _smooth(0.25, 0.8, o) * wake;
    if (herAlpha > 0.004) {
      final grow = _mix(0.45, 1, _smooth(0.15, 1, o)) * (1 + 0.006 * breath);
      final box = Rect.fromLTWH(
        head.dx - _figureWidth / 2 * grow,
        _mix(head.dy, _figureTop, grow) + floating,
        _figureWidth * grow,
        _figureHeight * grow,
      );
      final same = old.pose == look.pose;
      if (!same && mix < 1) {
        _sprite(
          canvas,
          sprites.poses[old.pose],
          box,
          herAlpha * (1 - _smooth(0.4, 1, mix)),
        );
      }
      _sprite(
        canvas,
        sprites.poses[look.pose],
        box,
        herAlpha * (same ? 1 : _smooth(0, 0.6, mix)),
      );
      if (state.mood == CompanionMood.speaking) {
        const white = Color(0xFFFFFFFF);
        _halo(
          canvas,
          Offset(
            head.dx - _figureWidth * 0.005,
            _figureTop + _figureHeight * 0.2 + floating,
          ),
          13,
          9,
          white,
          white, //
          (0.2 + 0.16 * pulse) * herAlpha * mix,
        );
      }
    }

    _orbitHalf(canvas, ring, look, true, wake, o);
    if (mix < 1) _mark(canvas, state.before, (1 - mix) * wake, o);
    _mark(canvas, state.mood, mix * wake, o);
    _unread(canvas, state.unread, brainAlpha * wake);
  }

  Paint _stroke(Color c, double alpha, double width) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.butt
    ..strokeWidth = width
    ..color = c.withValues(alpha: alpha.clamp(0.0, 1.0));

  void _halo(
    Canvas canvas,
    Offset at,
    double rx,
    double ry,
    Color inner,
    Color outer,
    double alpha,
  ) {
    if (alpha <= 0.004) return;
    final a = alpha.clamp(0.0, 1.0);
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(rx, ry)
      ..drawCircle(
        Offset.zero,
        1,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [
              inner.withValues(alpha: a),
              outer.withValues(alpha: a * 0.4),
              outer.withValues(alpha: 0),
            ],
            const [0, 0.45, 1],
          ),
      )
      ..restore();
  }

  void _sprite(Canvas canvas, ui.Image? image, Rect to, double alpha) {
    if (image == null || alpha <= 0.004) return;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      to,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, alpha.clamp(0.0, 1.0)),
    );
  }

  void _arc(Canvas canvas, _Ring ring, double from, double sweep, Paint p) {
    canvas
      ..save()
      ..translate(ring.x, ring.y)
      ..rotate(ring.tilt)
      ..drawArc(
        Rect.fromCenter(
          center: Offset.zero,
          width: ring.rx * 2,
          height: ring.ry * 2,
        ),
        from,
        sweep,
        false,
        p,
      )
      ..restore();
  }

  /// The far half goes behind her, the near one in front.
  void _orbitHalf(
    Canvas canvas,
    _Ring ring,
    _Look look,
    bool near,
    double alpha,
    double o,
  ) {
    const turn = 2 * math.pi;
    final width = _mix(2.6, 1.9, o);
    _arc(
      canvas,
      ring,
      near ? 0 : math.pi,
      math.pi,
      _stroke(look.orbit, (near ? 0.95 : 0.55) * alpha, width),
    );
    if (state.hands) {
      final beads = _stroke(_hands, (near ? 1 : 0.6) * alpha, width);
      for (var i = 0; i < 10; i++) {
        final a = (state.spin * 0.6 + i / 10) * turn % turn;
        if ((a < math.pi) == near) _arc(canvas, ring, a, 0.13, beads);
      }
    }
    final size = _mix(6.4, 4.6, o);
    for (final offset in const [0.0, 0.5]) {
      final a = (state.spin + offset) % 1 * turn;
      if (look.trail) {
        for (var i = 1; i <= 9; i++) {
          final t = (a - i * 0.12) % turn;
          if ((t < math.pi) != near) continue;
          _arc(
            canvas,
            ring,
            t,
            0.125,
            _stroke(
              look.planet,
              (1 - i / 10) * 0.9 * alpha,
              width + 2.4 * (1 - i / 10),
            ),
          );
        }
      }
      if ((a < math.pi) != near) continue;
      final at = ring.at(a);
      final p = look.planet;
      canvas.drawCircle(
        at,
        size,
        Paint()
          ..shader = ui.Gradient.radial(
            at,
            size,
            [
              const Color(0xFFFFEDE0).withValues(alpha: alpha),
              p.withValues(alpha: alpha),
              Color.from(
                alpha: alpha,
                red: p.r * 0.72,
                green: p.g * 0.6,
                blue: p.b * 0.72,
              ),
            ],
            const [0, 0.4, 1],
            TileMode.clamp,
            null,
            at - Offset(size * 0.35, size * 0.4),
          ),
      );
    }
  }

  void _words(Canvas canvas, String words, double size, Offset at, Color c) {
    final text = TextPainter(
      text: TextSpan(
        text: words,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: size,
          height: 1,
          fontWeight: FontWeight.w700,
          color: c,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
    text.dispose();
  }

  /// A small pill beside the head with a sign that reads without its colour.
  void _mark(Canvas canvas, CompanionMood mood, double alpha, double o) {
    final mark = _lookOf(mood).mark;
    if (mark == null || alpha <= 0.004) return;
    if (mark == _Mark.count && state.agents <= 0) return;
    final accent = coreAccentOf(mood).withValues(alpha: alpha);
    final solid = const {_Mark.question, _Mark.bang, _Mark.tick}.contains(mark);
    final wide = const {_Mark.dots, _Mark.voice, _Mark.ear}.contains(mark);
    const h = 24.0;
    final w = wide ? 34.0 : h;
    final box = Rect.fromLTWH(
      kCoreHead.dx + _mix(46, 48, o) - h / 2,
      kCoreHead.dy - _mix(52, 50, o) - h / 2 + 6,
      w,
      h,
    );
    final pill = RRect.fromRectAndRadius(box, const Radius.circular(h / 2));
    canvas
      ..drawRRect(
        pill,
        Paint()
          ..color = solid ? accent : _night.withValues(alpha: 0.92 * alpha),
      )
      ..drawRRect(
        pill,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = solid
              ? Color.fromRGBO(255, 255, 255, 0.85 * alpha)
              : accent,
      );
    final ink = solid
        ? _night.withValues(alpha: alpha)
        : Color.fromRGBO(255, 255, 255, 0.95 * alpha);
    Paint line(double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..color = ink;
    final dot = Paint()..color = ink;
    final c = box.center;
    switch (mark) {
      case _Mark.tick:
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - 5, c.dy + 0.5)
            ..lineTo(c.dx - 1.5, c.dy + 4)
            ..lineTo(c.dx + 5.5, c.dy - 4),
          line(2.8),
        );
      case _Mark.bang:
        canvas
          ..drawLine(c - const Offset(0, 6), c + const Offset(0, 1), line(3))
          ..drawCircle(c + const Offset(0, 6), 1.9, dot);
      case _Mark.question:
        canvas
          ..drawPath(
            Path()
              ..addArc(
                Rect.fromCircle(center: c - const Offset(0, 2.6), radius: 3.9),
                math.pi * 1.02,
                math.pi * 1.28,
              )
              ..cubicTo(
                c.dx + 1,
                c.dy + 1.3,
                c.dx,
                c.dy + 1.2,
                c.dx,
                c.dy + 2.8, //
              ),
            line(2.7),
          )
          ..drawCircle(c + const Offset(0, 7), 1.8, dot);
      case _Mark.count:
        final many = state.agents > 9;
        _words(canvas, many ? '9+' : '${state.agents}', many ? 11 : 14, c, ink);
      case _Mark.dots:
        for (var i = 0; i < 3; i++) {
          final up = math.max(0.0, math.sin(state.phase * 5 - i * 0.9));
          canvas.drawCircle(
            c + Offset((i - 1) * 7.5, -2.6 * up),
            2.3 + 0.5 * up,
            dot,
          );
        }
      case _Mark.ear || _Mark.voice:
        for (var i = 0; i < 5; i++) {
          final wave = 0.5 + 0.5 * math.sin(state.phase * 9 + i * 1.7);
          final force = mark == _Mark.voice
              ? 0.35 + 0.65 * wave
              : 0.12 + state.level * (0.55 + 0.45 * wave);
          final half = 1 + 6 * force.clamp(0.0, 1.0);
          final x = c.dx + (i - 2) * 5;
          canvas.drawLine(
            Offset(x, c.dy - half),
            Offset(x, c.dy + half),
            line(2.8),
          );
        }
    }
  }

  void _unread(Canvas canvas, int count, double alpha) {
    if (count < 1 || alpha < 0.02) return;
    final at = kCoreHead - const Offset(36, 34);
    canvas
      ..drawCircle(
        at,
        12,
        Paint()..color = const Color(0xFFC8461A).withValues(alpha: alpha),
      )
      ..drawCircle(at, 12, _stroke(const Color(0xFFFFFFFF), 0.9 * alpha, 1.5));
    _words(
      canvas,
      count > 9 ? '9+' : '$count',
      13,
      at,
      Color.fromRGBO(255, 255, 255, alpha),
    );
  }
}
