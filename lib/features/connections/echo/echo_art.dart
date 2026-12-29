/// The Echos, drawn by hand: one stylised body for each [EchoShape], in the
/// colour that tells a model from the others, with its light. No photo and
/// no logo of Amazon's.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/echo/echo_models.dart';

/// The light of an Echo: what its ring (or the band on a Show) says.
abstract final class EchoGlow {
  static const ready = Color(0xFF4FD8FF);
  static const listening = Color(0xFF3B8BFF);
  static const waiting = Color(0xFFFFB347);
  static const muted = Color(0xFFFF5A5A);
}

/// The picture of an Echo. [glow] null is an Echo switched off.
class EchoArt extends StatelessWidget {
  const EchoArt({
    super.key,
    required this.shape,
    this.codename = '',
    this.glow = EchoGlow.ready,
    this.faded = false,
    this.height = 120,
  });

  EchoArt.of(
    EchoModel model, {
    super.key,
    this.glow = EchoGlow.ready,
    this.height = 120,
  }) : shape = model.shape,
       codename = model.codename,
       faded = false;

  final EchoShape shape;

  /// Chooses the colour of the fabric.
  final String codename;
  final Color? glow;

  /// For a model that cannot be used.
  final bool faded;
  final double height;

  @override
  Widget build(BuildContext context) {
    final art = ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: height * _w / _h,
          height: height,
          child: CustomPaint(
            painter: _EchoPainter(
              shape,
              _finish(codename),
              faded ? null : glow,
            ),
          ),
        ),
      ),
    );
    return faded ? Opacity(opacity: .5, child: art) : art;
  }
}

/// Everything is drawn on a sheet of this size, standing on [_ground].
const _w = 200.0, _h = 150.0, _ground = 130.0;

typedef _Finish = ({Color light, Color dark});

_Finish _finish(String codename) => switch (codename) {
  'biscuit' => (light: const Color(0xFF4A4B5C), dark: const Color(0xFF14141D)),
  'cupcake' => (light: const Color(0xFFFFFFFF), dark: const Color(0xFFA9ABC4)),
  'donut' => (light: const Color(0xFF757789), dark: const Color(0xFF2A2B38)),
  'radar' => (light: const Color(0xFFE2D9CC), dark: const Color(0xFF857A70)),
  'brownie' => (light: const Color(0xFFF1F2F8), dark: const Color(0xFF8D90AC)),
  'cannoli' => (light: const Color(0xFF7FA6D6), dark: const Color(0xFF223A66)),
  'laser' => (light: const Color(0xFF6D7084), dark: const Color(0xFF20212D)),
  'cronos' => (light: const Color(0xFF6D8FC0), dark: const Color(0xFF263B66)),
  'athena' => (light: const Color(0xFF5D5F72), dark: const Color(0xFF1F202B)),
  'checkers' ||
  'crown' => (light: const Color(0xFFF0F0F6), dark: const Color(0xFF9395B0)),
  _ => (light: const Color(0xFF85879A), dark: const Color(0xFF383A49)),
};

class _EchoPainter extends CustomPainter {
  const _EchoPainter(this.shape, this.finish, this.glow);

  final EchoShape shape;
  final _Finish finish;
  final Color? glow;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / _w, size.height / _h);
    switch (shape) {
      case EchoShape.flat:
        _drum(canvas, rx: 60, ry: 17, h: 11, fabric: false, single: true);
      case EchoShape.puck:
        _drum(canvas, rx: 58, ry: 17, h: 31, fabric: false);
      case EchoShape.fabricPuck:
        _drum(canvas, rx: 64, ry: 19, h: 40, fabric: true);
      case EchoShape.tower:
        _drum(canvas, rx: 35, ry: 10.5, h: 92, fabric: true);
      case EchoShape.ball:
        _ball(canvas, 48);
      case EchoShape.bigBall:
        _ball(canvas, 57);
      case EchoShape.screen5:
        _screen(canvas, 124, 70);
      case EchoShape.screen8:
        _screen(canvas, 164, 98);
    }
    canvas.restore();
  }

  void _shadow(Canvas canvas, double rx) {
    final at = Rect.fromCenter(
      center: const Offset(100, _ground + 2),
      width: rx * 2.3,
      height: 17,
    );
    canvas.drawOval(
      at,
      Paint()
        ..color = const Color.fromRGBO(6, 3, 24, .55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    if (glow case final glow?) {
      canvas.drawOval(
        at,
        Paint()
          ..color = glow.withValues(alpha: .22)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
      );
    }
  }

  /// Lit from the upper left, with a thin light coming back on the right.
  Paint _body(Rect r) => Paint()
    ..shader = ui.Gradient.linear(
      r.centerLeft,
      r.centerRight,
      [
        Color.lerp(finish.light, finish.dark, .55)!,
        finish.light,
        Color.lerp(finish.light, finish.dark, .5)!,
        finish.dark,
        Color.lerp(finish.light, finish.dark, .6)!,
      ],
      const [0, .26, .55, .92, 1],
    );

  /// The weave: rows of points, closer to the sides as on a round body.
  void _weave(Canvas canvas, Path body, Rect r) {
    canvas
      ..save()
      ..clipPath(body);
    final points = <Offset>[];
    final rx = r.width / 2;
    for (var y = r.top + 2, row = 0; y < r.bottom; y += 3.4, row++) {
      for (var a = -88.0 + (row.isOdd ? 2.4 : 0); a < 88; a += 4.8) {
        points.add(Offset(r.center.dx + rx * math.sin(a * math.pi / 180), y));
      }
    }
    canvas
      ..drawPoints(
        ui.PointMode.points,
        points,
        Paint()
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round
          ..color = const Color.fromRGBO(8, 6, 24, .34),
      )
      ..restore();
  }

  void _ring(Canvas canvas, Rect oval, {double width = 3.4}) {
    final glow = this.glow;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    if (glow == null) {
      canvas.drawOval(
        oval,
        line..color = const Color.fromRGBO(12, 10, 30, .55),
      );
      return;
    }
    canvas
      ..drawOval(
        oval,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * 2.6
          ..color = glow.withValues(alpha: .55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawOval(oval, line..color = glow)
      ..drawOval(
        oval,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * .35
          ..color = Colors.white.withValues(alpha: .85),
      );
  }

  /// Dot 2, Dot 3, Input and Echo 2: a round body with a flat top.
  void _drum(
    Canvas canvas, {
    required double rx,
    required double ry,
    required double h,
    required bool fabric,
    bool single = false,
  }) {
    _shadow(canvas, rx);
    final base = _ground - ry * .62;
    final top = Rect.fromCenter(
      center: Offset(100, base - h),
      width: rx * 2,
      height: ry * 2,
    );
    final bottom = top.shift(Offset(0, h));
    final all = Rect.fromLTRB(top.left, top.top, top.right, bottom.bottom);
    // The low Echos are softer at the foot than a plain cylinder.
    final soft = math.min(h * .45, 14.0);
    final body = Path()
      ..moveTo(top.left, top.center.dy)
      ..lineTo(top.left, bottom.center.dy - soft)
      ..cubicTo(
        top.left,
        bottom.bottom - ry * .25,
        100 - rx * .55,
        bottom.bottom,
        100,
        bottom.bottom,
      )
      ..cubicTo(
        100 + rx * .55,
        bottom.bottom,
        top.right,
        bottom.bottom - ry * .25,
        top.right,
        bottom.center.dy - soft,
      )
      ..lineTo(top.right, top.center.dy)
      ..close();
    canvas.drawPath(body, _body(all));
    if (fabric) _weave(canvas, body, all);
    canvas
      ..drawOval(
        top,
        Paint()
          ..shader = ui.Gradient.linear(top.topLeft, top.bottomRight, [
            Color.lerp(finish.light, Colors.white, .18)!,
            Color.lerp(finish.light, finish.dark, .72)!,
          ]),
      )
      ..drawOval(
        top.deflate(.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = Colors.white.withValues(alpha: .4),
      );
    if (single) {
      // The Input has one small light, not a ring.
      _buttons(canvas, top.center, rx * .3, ry * .3, 2);
      final glow = this.glow;
      if (glow != null) {
        final at = top.center + Offset(0, ry * .62);
        canvas
          ..drawCircle(
            at,
            6,
            Paint()
              ..color = glow.withValues(alpha: .7)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
          )
          ..drawCircle(at, 2.2, Paint()..color = glow);
      }
      return;
    }
    _ring(
      canvas,
      Rect.fromCenter(
        center: top.center,
        width: top.width - 9,
        height: top.height - 5,
      ),
      width: rx < 40 ? 2.6 : 3.4,
    );
    _buttons(canvas, top.center, rx * .42, ry * .42, 4);
  }

  /// The keys on the top, laid on the same slope: [n] of them, around.
  void _buttons(Canvas canvas, Offset at, double dx, double dy, int n) {
    final ink = Color.lerp(finish.light, finish.dark, .5)!;
    final bright = ink.computeLuminance() > .35;
    final paint = Paint()
      ..color = bright
          ? const Color.fromRGBO(30, 26, 60, .5)
          : Colors.white.withValues(alpha: .62);
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      canvas.drawOval(
        Rect.fromCenter(
          center: at + Offset(math.cos(a) * dx, math.sin(a) * dy),
          width: 5.4,
          height: 2.6,
        ),
        paint,
      );
    }
  }

  /// Dot 4, Dot 5 and Echo 4: a ball cut at the foot, the ring under it.
  void _ball(Canvas canvas, double r) {
    _shadow(canvas, r * .92);
    final c = Offset(100, _ground - r * .86);
    final foot = Rect.fromCenter(
      center: Offset(100, _ground - 4),
      width: r * 1.22,
      height: r * .3,
    );
    _ring(canvas, foot, width: 5);
    final ball = Rect.fromCircle(center: c, radius: r);
    final body = Path()
      ..addArc(ball, math.pi - .98, math.pi + 1.96)
      ..quadraticBezierTo(100, _ground + 1, c.dx - r * .557, c.dy + r * .83)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = ui.Gradient.radial(
          c + Offset(-r * .38, -r * .42),
          r * 1.7,
          [
            Color.lerp(finish.light, Colors.white, .25)!,
            finish.light,
            Color.lerp(finish.light, finish.dark, .7)!,
            finish.dark,
          ],
          const [0, .25, .68, 1],
        ),
    );
    _weave(canvas, body, ball);
    canvas.drawArc(
      ball.deflate(.8),
      math.pi * 1.08,
      math.pi * .55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: .45),
    );
    _buttons(canvas, c - Offset(0, r * .8), r * .27, r * .075, 4);
  }

  /// The Shows: a screen leaning back on its speaker.
  void _screen(Canvas canvas, double w, double h) {
    _shadow(canvas, w * .5);
    final foot = _ground + 1;
    final face = RRect.fromRectAndRadius(
      Rect.fromLTWH(100 - w / 2, foot - h - 4, w, h),
      const Radius.circular(6),
    );
    // The speaker behind shows under the face and at its right.
    final back = Path()
      ..moveTo(face.left + 13, face.bottom - 12)
      ..lineTo(face.right - 4, face.top + 9)
      ..quadraticBezierTo(
        face.right + 9,
        face.top + h * .4,
        face.right + 8,
        foot,
      )
      ..quadraticBezierTo(100, foot + 5, face.left + 11, foot)
      ..close();
    final all = back.getBounds();
    canvas.drawPath(back, _body(all));
    _weave(canvas, back, all);
    canvas
      ..drawRRect(
        face,
        Paint()
          ..shader = ui.Gradient.linear(
            face.outerRect.topLeft,
            face.outerRect.bottomRight,
            [
              Color.lerp(finish.light, Colors.white, .2)!,
              Color.lerp(finish.light, finish.dark, .6)!,
            ],
          ),
      )
      ..drawRRect(face.deflate(1.6), Paint()..color = const Color(0xFF0B0A1C));
    final glass = face.deflate(6);
    canvas
      ..save()
      ..clipRRect(glass);
    final g = glass.outerRect;
    final on = glow != null;
    canvas.drawRect(
      g,
      Paint()
        ..shader = ui.Gradient.linear(
          g.topLeft,
          g.bottomRight,
          on
              ? const [Color(0xFF3B2E8F), Color(0xFF7C3AED), Color(0xFFE0629F)]
              : const [Color(0xFF1B1933), Color(0xFF14122A), Color(0xFF100E20)],
          const [0, .6, 1],
        ),
    );
    if (on) {
      // Hills at dusk, so that it reads as a screen and not as a window.
      canvas
        ..drawPath(
          Path()
            ..moveTo(g.left, g.bottom)
            ..lineTo(g.left, g.bottom - h * .26)
            ..quadraticBezierTo(
              g.left + g.width * .3,
              g.bottom - h * .5,
              g.left + g.width * .58,
              g.bottom - h * .2,
            )
            ..quadraticBezierTo(
              g.left + g.width * .8,
              g.bottom - h * .38,
              g.right,
              g.bottom - h * .22,
            )
            ..lineTo(g.right, g.bottom)
            ..close(),
          Paint()..color = const Color.fromRGBO(28, 16, 78, .72),
        )
        ..drawCircle(
          Offset(g.right - g.width * .24, g.top + g.height * .34),
          h * .085,
          Paint()..color = const Color(0xFFFFE3B8),
        );
      // Two lines of words.
      final words = Paint()..color = Colors.white.withValues(alpha: .92);
      for (final (y, width, tall) in [(.2, .3, h * .1), (.4, .2, h * .045)]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              g.left + g.width * .08,
              g.top + g.height * y,
              g.width * width,
              tall,
            ),
            Radius.circular(tall / 2),
          ),
          words,
        );
      }
      final band = Rect.fromLTRB(g.left, g.bottom - 3.4, g.right, g.bottom);
      canvas
        ..drawRect(
          band.inflate(3),
          Paint()
            ..color = glow!.withValues(alpha: .7)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        )
        ..drawRect(band, Paint()..color = glow!);
    }
    // One slanted gleam on the glass.
    canvas
      ..drawPath(
        Path()
          ..moveTo(g.left + g.width * .52, g.top)
          ..lineTo(g.left + g.width * .7, g.top)
          ..lineTo(g.left + g.width * .42, g.bottom)
          ..lineTo(g.left + g.width * .24, g.bottom)
          ..close(),
        Paint()..color = Colors.white.withValues(alpha: .07),
      )
      ..restore()
      ..drawCircle(
        Offset(face.right - 12, face.top + 4),
        1.5,
        Paint()..color = const Color(0xFF6C7BFF),
      );
  }

  @override
  bool shouldRepaint(_EchoPainter old) =>
      old.shape != shape || old.finish != finish || old.glow != glow;
}

/// The foot of an Echo turned over: where its code is printed. [code] is the
/// one to look for.
class EchoCodeArt extends StatelessWidget {
  const EchoCodeArt({super.key, this.code = 'RS03QR', this.size = 104});

  final String code;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _FootPainter(code)),
      ),
    ),
  );
}

class _FootPainter extends CustomPainter {
  const _FootPainter(this.code);

  final String code;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 100);
    const c = Offset(50, 50);
    canvas
      ..drawCircle(
        c + const Offset(0, 3),
        44,
        Paint()
          ..color = const Color.fromRGBO(6, 3, 24, .5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawCircle(
        c,
        45,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(15, 10),
            const Offset(85, 92),
            const [Color(0xFF6A6C80), Color(0xFF23242F)],
          ),
      )
      ..drawCircle(c, 38, Paint()..color = const Color(0xFF1A1A26));
    // The small print nobody reads, and the line to look for.
    final print = Paint()..color = Colors.white.withValues(alpha: .24);
    for (final (y, w) in const [
      (26.0, 30.0),
      (32.0, 42.0),
      (68.0, 44.0),
      (74.0, 28.0),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(50, y), width: w, height: 2.4),
          const Radius.circular(1.2),
        ),
        print,
      );
    }
    final label = RRect.fromRectAndRadius(
      Rect.fromCenter(center: c, width: 62, height: 19),
      const Radius.circular(6),
    );
    canvas
      ..drawRRect(
        label,
        Paint()
          ..color = EchoGlow.ready.withValues(alpha: .5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      )
      ..drawRRect(label, Paint()..color = const Color(0xFF123247))
      ..drawRRect(
        label,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = EchoGlow.ready,
      );
    final words = TextPainter(
      text: TextSpan(
        text: code,
        style: const TextStyle(
          fontFamily: 'Inter',
          color: Colors.white,
          fontSize: 11.5,
          letterSpacing: .8,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    words.paint(canvas, c - Offset(words.width / 2, words.height / 2));
    words.dispose();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FootPainter old) => old.code != code;
}
