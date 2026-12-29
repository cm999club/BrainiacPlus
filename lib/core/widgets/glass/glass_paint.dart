/// The thick glass of the Kit, painted by hand: gradients, clips and shifted
/// copies of a picture drawn once. No live blur of what is behind and no
/// shader, so Linux, macOS and Windows draw the same thing and a still panel
/// costs nothing (design 2026-12-28).
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// The light inside a piece of glass.
abstract final class KitTone {
  static const plain = Color(0xFF9682FF);
  static const done = Color(0xFF4ADE96);
  static const going = Color(0xFFA78BFA);
  static const warn = Color(0xFFFFAA32);
  static const todo = Color(0xFFFFFFFF);
  static const action = Color(0xFFF4634E);
}

/// The night behind the glass: violet, four soft lights and thin curves,
/// which are what the bent rim shows.
void paintKitBackdrop(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  final all = Offset.zero & size;
  canvas.drawRect(
    all,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(w, h), const [
        Color(0xFF241D57),
        Color(0xFF17123F),
      ]),
  );
  for (final (x, y, r, color) in const [
    (.1, .95, .5, Color(0xFF7C3AED)),
    (.52, .1, .42, Color(0xFF465AFF)),
    (.95, .75, .46, Color(0xFFE046A0)),
    (.36, 1.05, .32, Color(0xFFF4634E)),
  ]) {
    canvas.drawRect(
      all,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(x * w, y * h),
          math.max(r * w, 120),
          [color.withValues(alpha: .4), color.withValues(alpha: 0)],
        ),
    );
  }
  for (var i = 0; i < 16; i++) {
    final y = h * (-.35 + i * .12);
    canvas.drawPath(
      Path()
        ..moveTo(-10, y + h * .25)
        ..cubicTo(w * .3, y - h * .25, w * .62, y + h * .75, w + 10, y),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Color.fromRGBO(205, 190, 255, .05 + .05 * (i % 3)),
    );
  }
}

/// Draws [shape], filled or as an outline [stroke] wide, in the colours that go
/// from [from] to [to].
///
/// The engine works a gradient out in the numbers of the canvas, and a GPU may
/// keep 16 bits for them: past 256 px the sums overflow and the colours break
/// in a hard line (seen on Linux, Flutter 3.50). So a long gradient is drawn
/// in larger units, with the canvas scaled up to match.
void drawShaded(
  Canvas canvas,
  RRect shape,
  Offset from,
  Offset to,
  List<Color> colors, {
  List<double>? stops,
  double? stroke,
  BlendMode blend = BlendMode.srcOver,
}) {
  final reach = math.max(
    (to - from).distance,
    math.max(shape.width, shape.height),
  );
  final k = reach > 160 ? reach / 40 : 1.0;
  final paint = Paint()
    ..blendMode = blend
    ..shader = ui.Gradient.linear(Offset.zero, (to - from) / k, colors, stops);
  if (stroke != null) {
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke / k;
  }
  canvas
    ..save()
    ..translate(from.dx, from.dy)
    ..scale(k)
    ..drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          (shape.left - from.dx) / k,
          (shape.top - from.dy) / k,
          shape.width / k,
          shape.height / k,
        ),
        shape.tlRadius / k,
      ),
      paint,
    )
    ..restore();
}

/// One piece of glass: [rect] with corners of [radius] and a bevel [depth]
/// thick, lit from the top left.
void paintGlass(
  Canvas canvas,
  Rect rect, {
  required double radius,
  double depth = 7,
  Color tone = KitTone.plain,

  /// The tone shines through: in the glass, and on what is under it.
  bool lit = false,

  /// Filled with the action's red.
  bool solid = false,
  bool bright = false,

  /// What the rim bends: the picture behind, drawn over [behindSize].
  ui.Image? behind,
  Size behindSize = Size.zero,
}) {
  if (rect.isEmpty) return;
  final x = rect.left, y = rect.top, w = rect.width, h = rect.height;
  final r = math.min(radius, math.min(w, h) / 2);
  RRect inset(double i) => RRect.fromRectAndRadius(
    rect.deflate(i),
    Radius.circular(math.max(0, r - i)),
  );
  final shape = inset(0);

  // The shadow, only outside: under the glass it would dull it.
  canvas
    ..save()
    ..clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(60))
        ..addRRect(shape),
    )
    ..drawRRect(
      inset(3).shift(Offset(0, bright ? 9 : 7)),
      Paint()
        ..color = const Color(0x9E050219)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, bright ? 9 : 7),
    );
  if (lit) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x + w * .18, y + h * .5 + 8, w * .64, h * .42),
        Radius.circular(r * .6),
      ),
      Paint()
        ..color = tone.withValues(alpha: .55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
  }
  canvas.restore();

  // The body: each ring of the bevel shows the background a little more
  // bent than the next.
  if (behind != null) {
    final source = Rect.fromLTWH(
      0,
      0,
      behind.width.toDouble(),
      behind.height.toDouble(),
    );
    final paint = Paint()..filterQuality = FilterQuality.low;
    final steps = depth.round();
    for (var i = 0; i <= steps; i++) {
      final t = 1 - i / steps;
      final s = 26 * t * t - 7 * (1 - t);
      canvas
        ..save()
        ..clipRRect(inset(i.toDouble()))
        ..translate(rect.center.dx, rect.center.dy)
        ..scale(w / (w + 2 * s), h / (h + 2 * s))
        ..translate(-rect.center.dx, -rect.center.dy)
        ..drawImageRect(behind, source, Offset.zero & behindSize, paint)
        ..restore();
    }
  }

  canvas
    ..save()
    ..clipRRect(shape);
  final whole = RRect.fromRectAndRadius(rect, Radius.zero);
  drawShaded(
    canvas,
    whole,
    rect.topLeft,
    rect.bottomLeft,
    [
      Color.fromRGBO(255, 255, 255, bright ? .27 : .2),
      const Color.fromRGBO(24, 14, 66, .30),
      const Color.fromRGBO(20, 10, 60, .44),
    ],
    stops: const [0, .45, 1],
  );
  if (solid) {
    drawShaded(canvas, whole, rect.topLeft, rect.bottomLeft, const [
      Color.fromRGBO(214, 66, 60, .62),
      Color.fromRGBO(178, 34, 58, .86),
    ]);
  }
  // Light gathered at the bottom.
  final glow = lit ? tone : const Color(0xFFBEAFFF);
  canvas
    ..save()
    ..translate(x + w * .6, y + h)
    ..scale(w * .55, h * .55)
    ..drawRect(
      const Rect.fromLTRB(-2, -2, 2, 2),
      Paint()
        ..shader = ui.Gradient.radial(Offset.zero, 1, [
          glow.withValues(alpha: lit ? .75 : .34),
          glow.withValues(alpha: 0),
        ]),
    )
    ..restore();
  // The reflection at the top: as deep as the piece is tall, to a point. On a
  // tall one it would turn half of the glass grey.
  final shine = math.min(h * .24, 72.0);
  drawShaded(
    canvas,
    RRect.fromRectAndRadius(
      Rect.fromLTWH(
        x + depth * .75,
        y + depth * .6,
        math.max(0, w - depth * 1.5),
        shine * 1.5,
      ),
      Radius.circular(math.max(0, r - depth * .6)),
    ),
    Offset(x, y + depth * .5),
    Offset(x, y + depth + shine),
    [
      Color.fromRGBO(255, 255, 255, bright ? .44 : .34),
      const Color.fromRGBO(255, 255, 255, 0),
    ],
  );

  // The thickness: the bevel, its fringe of colour, the inner edge with the
  // light turned round, the outer one.
  void edge(
    double i,
    double width,
    List<Color> colors,
    List<double> stops, {
    BlendMode blend = BlendMode.srcOver,
  }) => drawShaded(
    canvas,
    inset(i),
    rect.topLeft,
    Offset(x + w * .55 + h * .2, y + h),
    colors,
    stops: stops,
    stroke: width,
    blend: blend,
  );
  edge(
    depth / 2,
    depth,
    [
      const Color.fromRGBO(255, 255, 255, .30),
      const Color.fromRGBO(255, 255, 255, .03),
      const Color.fromRGBO(10, 2, 40, .25),
      if (lit)
        tone.withValues(alpha: .5)
      else
        const Color.fromRGBO(200, 185, 255, .30),
    ],
    const [0, .35, .7, 1],
  );
  edge(
    1.9,
    1,
    const [
      Color.fromRGBO(90, 220, 255, .55),
      Color.fromRGBO(90, 220, 255, 0),
      Color.fromRGBO(255, 90, 200, .6),
    ],
    const [0, .5, 1],
    blend: BlendMode.screen,
  );
  edge(
    depth,
    1,
    const [
      Color.fromRGBO(10, 4, 40, .45),
      Color.fromRGBO(255, 255, 255, .05),
      Color.fromRGBO(255, 255, 255, .5),
    ],
    const [0, .45, 1],
  );
  edge(
    .6,
    1.3,
    const [
      Color.fromRGBO(255, 255, 255, .98),
      Color.fromRGBO(255, 255, 255, .22),
      Color.fromRGBO(255, 255, 255, .16),
      Color.fromRGBO(255, 255, 255, .75),
    ],
    const [0, .4, .7, 1],
  );
  canvas.restore();
}

/// A widget on a piece of glass of its own, as big as it: the Kit's buttons.
class KitGlass extends StatelessWidget {
  const KitGlass({
    super.key,
    required this.child,
    this.radius = 13,
    this.depth = 6,
    this.tone = KitTone.plain,
    this.lit = false,
    this.solid = false,
    this.bright = false,
  });

  final Widget child;
  final double radius;
  final double depth;
  final Color tone;
  final bool lit;
  final bool solid;
  final bool bright;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _GlassPainter(this), child: child);
}

class _GlassPainter extends CustomPainter {
  const _GlassPainter(this.g);

  final KitGlass g;

  @override
  void paint(Canvas canvas, Size size) => paintGlass(
    canvas,
    Offset.zero & size,
    radius: g.radius,
    depth: g.depth,
    tone: g.tone,
    lit: g.lit,
    solid: g.solid,
    bright: g.bright,
  );

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.g.radius != g.radius ||
      old.g.depth != g.depth ||
      old.g.tone != g.tone ||
      old.g.lit != g.lit ||
      old.g.solid != g.solid ||
      old.g.bright != g.bright;
}
