import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The heights of the small cards in a column [room] tall (the big card's
/// height, less the space between the cards), given each card's own height
/// in [natural]: as equal as they can be, none below its own. A card taller
/// than the equal share keeps its height and the others share the rest.
/// Null when the cards do not fit at their own heights: they keep them, and
/// the column goes on below the big card.
List<double>? fillHeights(List<double> natural, double room) {
  if (natural.isEmpty) return const [];
  final total = natural.fold(0.0, (sum, h) => sum + h);
  if (total > room + precisionErrorTolerance) return null;
  final tallest = [...natural]..sort((a, b) => b.compareTo(a));
  var rest = room;
  var level = 0.0;
  for (var k = 0; k < tallest.length; k++) {
    level = rest / (tallest.length - k);
    if (level >= tallest[k]) break;
    rest -= tallest[k];
  }
  return [for (final h in natural) math.max(h, level)];
}

/// The wide engine deck (spec 2026-11-21-engine-deck, §10): [big] about two
/// thirds wide, the [small] cards in a column one third wide beside it,
/// [gap] apart.
///
/// The column fills the big card's height (the user's request of
/// 2026-11-22: «la colonna dei motori non attivi deve essere di riempimento
/// al contenuto del motore selezionato»): the small cards share it as
/// equally as their own heights allow ([fillHeights]), [spacing] apart, the
/// first level with the big card's top and the last on its base. Both are
/// laid out in the same frame, so the column follows the big card when it
/// changes height (another engine looked at, a part of it opening) with no
/// frame of lag. When the cards do not fit (large text, a short big card)
/// they keep their own heights and the column goes on below the big card:
/// the deck is as tall as its longer side, and the page scrolls.
///
/// A small card's own height is its intrinsic height
/// ([RenderBox.getMaxIntrinsicHeight]), not a trial layout. A card filling
/// the column is laid out at a tight height, which makes it a relayout
/// boundary: when it grows by itself (the GPU note arriving with the
/// engines' probe, the message after «Ferma Qwen») its own layout would stop
/// there, at the old height, and its content overflow (review of
/// 2026-11-22). Asking its intrinsic height makes the deck depend on it: a
/// box whose intrinsics were asked marks its parent too when it changes,
/// boundary or not, so the deck lays the column out again.
///
/// A widget of its own because no stock one does it: an `IntrinsicHeight`
/// around a Row would ask the big card for its intrinsic height, and the
/// model menus of DS4 and Qwen use a LayoutBuilder, which has none. The big
/// card is only laid out, never asked.
class EngineDeckWideLayout extends MultiChildRenderObjectWidget {
  EngineDeckWideLayout({
    super.key,
    required Widget big,
    required List<Widget> small,
    this.gap = 16,
    this.spacing = 12,
  }) : super(children: [big, ...small]);

  /// Between the big card and the column.
  final double gap;

  /// Between two small cards.
  final double spacing;

  @override
  RenderEngineDeckWideLayout createRenderObject(BuildContext context) =>
      RenderEngineDeckWideLayout(
        gap: gap,
        spacing: spacing,
        textDirection: Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderEngineDeckWideLayout renderObject,
  ) {
    renderObject
      ..gap = gap
      ..spacing = spacing
      ..textDirection = Directionality.of(context);
  }
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

/// The render object of [EngineDeckWideLayout]: its first child is the big
/// card, the others the small cards, top to bottom.
class RenderEngineDeckWideLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderEngineDeckWideLayout({
    required double gap,
    required double spacing,
    required TextDirection textDirection,
  }) : _gap = gap,
       _spacing = spacing,
       _textDirection = textDirection;

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  double _spacing;
  set spacing(double value) {
    if (value == _spacing) return;
    _spacing = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    // The old Row's Expanded flex 2 and flex 1.
    final columnWidth = math.max(0.0, (width - _gap) / 3);
    final bigWidth = math.max(0.0, width - _gap - columnWidth);
    final ltr = _textDirection == TextDirection.ltr;

    final big = firstChild!;
    big.layout(BoxConstraints.tightFor(width: bigWidth), parentUsesSize: true);
    final bigHeight = big.size.height;
    (big.parentData! as _Slot).offset = Offset(ltr ? 0 : width - bigWidth, 0);

    final cards = <RenderBox>[
      for (var c = childAfter(big); c != null; c = childAfter(c)) c,
    ];
    final filled = fillHeights([
      for (final card in cards) card.getMaxIntrinsicHeight(columnWidth),
    ], bigHeight - _spacing * math.max(0, cards.length - 1));
    final columnX = ltr ? width - columnWidth : 0.0;
    var y = 0.0;
    for (final (i, card) in cards.indexed) {
      card.layout(
        filled == null
            // No room to fill: each card as tall as it likes.
            ? BoxConstraints.tightFor(width: columnWidth)
            : BoxConstraints.tightFor(width: columnWidth, height: filled[i]),
        parentUsesSize: true,
      );
      if (i > 0) y += _spacing;
      (card.parentData! as _Slot).offset = Offset(columnX, y);
      y += card.size.height;
    }
    size = constraints.constrain(Size(width, math.max(bigHeight, y)));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
