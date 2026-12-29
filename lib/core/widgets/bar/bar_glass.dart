import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'bar_metrics.dart';
import '../glass/glass_paint.dart';

/// A piece of the bar: the Kit's thick glass over a night of its own, so the
/// words on it read whatever is behind. It hugs its [child]; with nothing in
/// it (every chip of a row is hidden) it takes no room and draws nothing.
class BarGlass extends SingleChildRenderObjectWidget {
  const BarGlass({
    super.key,
    super.child,
    this.padding = EdgeInsets.zero,
    this.radius = BarMetrics.radius,
    this.depth = 6,
    this.tone = KitTone.plain,
    this.lit = false,
    this.bright = false,
    this.night = .62,
  });

  final EdgeInsets padding;
  final double radius;
  final double depth;

  /// The light inside, drawn at its foot when [lit].
  final Color tone;
  final bool lit;

  /// Under the pointer.
  final bool bright;

  /// How dark the night under the glass is: 1 hides what is behind.
  final double night;

  @override
  RenderBarGlass createRenderObject(BuildContext context) => RenderBarGlass(
    padding: padding,
    radius: radius,
    depth: depth,
    tone: tone,
    lit: lit,
    bright: bright,
    night: night,
  );

  @override
  void updateRenderObject(BuildContext context, RenderBarGlass renderObject) =>
      renderObject
        ..padding = padding
        ..look(radius, depth, tone, lit, bright, night);
}

class RenderBarGlass extends RenderShiftedBox {
  RenderBarGlass({
    required EdgeInsets padding,
    required double radius,
    required double depth,
    required Color tone,
    required bool lit,
    required bool bright,
    required double night,
  }) : _padding = padding,
       _radius = radius,
       _depth = depth,
       _tone = tone,
       _lit = lit,
       _bright = bright,
       _night = night,
       super(null);

  EdgeInsets _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) return;
    _padding = value;
    markNeedsLayout();
  }

  double _radius, _depth, _night;
  Color _tone;
  bool _lit, _bright;

  void look(
    double radius,
    double depth,
    Color tone,
    bool lit,
    bool bright,
    double night,
  ) {
    if (radius == _radius &&
        depth == _depth &&
        tone == _tone &&
        lit == _lit &&
        bright == _bright &&
        night == _night) {
      return;
    }
    _radius = radius;
    _depth = depth;
    _tone = tone;
    _lit = lit;
    _bright = bright;
    _night = night;
    markNeedsPaint();
  }

  Size _around(Size inner, BoxConstraints constraints) => inner.width <= 0
      ? constraints.smallest
      : constraints.constrain(_padding.inflateSize(inner));

  @override
  Size computeDryLayout(BoxConstraints constraints) => _around(
    child?.getDryLayout(constraints.deflate(_padding)) ?? Size.zero,
    constraints,
  );

  @override
  double computeMinIntrinsicWidth(double height) =>
      (child?.getMinIntrinsicWidth(height) ?? 0) + _padding.horizontal;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      (child?.getMaxIntrinsicWidth(height) ?? 0) + _padding.horizontal;

  @override
  double computeMinIntrinsicHeight(double width) =>
      (child?.getMinIntrinsicHeight(width) ?? 0) + _padding.vertical;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      (child?.getMaxIntrinsicHeight(width) ?? 0) + _padding.vertical;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.deflate(_padding), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = _padding.topLeft;
    size = _around(child.size, constraints);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if ((child?.size.width ?? 0) <= 0) return;
    final rect = offset & size;
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(1),
        Radius.circular(_radius.clamp(0, size.shortestSide / 2).toDouble()),
      ),
      Paint()..color = const Color(0xFF150C33).withValues(alpha: _night),
    );
    paintGlass(
      context.canvas,
      rect,
      radius: _radius,
      depth: _depth,
      tone: _tone,
      lit: _lit,
      bright: _bright,
    );
    super.paint(context, offset);
  }
}
