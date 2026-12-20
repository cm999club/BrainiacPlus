import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A page's title and its actions, in the title bar: on one line when the
/// actions leave the title at least [minTitleWidth], the actions at the
/// right end; else the actions on a line of their own under the title.
///
/// A fixed breakpoint could not say it: the actions of a Flutter project
/// (a target per platform, the device picker, ⚡) are twice as wide as a
/// Vite project's badge, and at 1400 px the first overflowed by 30 px. Here
/// the actions are measured first, every layout.
class TitleWithActions extends MultiChildRenderObjectWidget {
  TitleWithActions({
    super.key,
    required Widget title,
    required Widget actions,
    this.minTitleWidth = 240,
    this.gap = 12,
    this.lineHeight = 48,
  }) : super(children: [title, actions]);

  /// The height of the first line, where the title sits centred: the row's
  /// buttons beside it are this tall, and stay level with the title when
  /// the actions go to a second line.
  final double lineHeight;

  /// The title is never squeezed below this beside the actions.
  final double minTitleWidth;

  /// Between the title and the actions, on one line or two.
  final double gap;

  @override
  RenderTitleWithActions createRenderObject(BuildContext context) =>
      RenderTitleWithActions(
        minTitleWidth: minTitleWidth,
        gap: gap,
        lineHeight: lineHeight,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTitleWithActions renderObject,
  ) {
    renderObject
      ..minTitleWidth = minTitleWidth
      ..gap = gap
      ..lineHeight = lineHeight;
  }
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class RenderTitleWithActions extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderTitleWithActions({
    required double minTitleWidth,
    required double gap,
    required double lineHeight,
  }) : _minTitleWidth = minTitleWidth,
       _gap = gap,
       _lineHeight = lineHeight;

  double _lineHeight;
  set lineHeight(double value) {
    if (value == _lineHeight) return;
    _lineHeight = value;
    markNeedsLayout();
  }

  double _minTitleWidth;
  set minTitleWidth(double value) {
    if (value == _minTitleWidth) return;
    _minTitleWidth = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  /// True after a layout that put the actions beside the title.
  bool get oneLine => _oneLine;
  bool _oneLine = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    final title = firstChild!;
    final actions = childAfter(title)!;
    final width = constraints.maxWidth;
    actions.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    final room = width - actions.size.width - _gap;
    _oneLine = room >= _minTitleWidth;
    final titleSlot = title.parentData! as _Slot;
    final actionsSlot = actions.parentData! as _Slot;
    if (_oneLine) {
      title.layout(BoxConstraints(maxWidth: room), parentUsesSize: true);
      final height = math.max(
        _lineHeight,
        math.max(title.size.height, actions.size.height),
      );
      titleSlot.offset = Offset(0, (height - title.size.height) / 2);
      actionsSlot.offset = Offset(
        width - actions.size.width,
        (height - actions.size.height) / 2,
      );
      size = constraints.constrain(Size(width, height));
    } else {
      title.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
      final line = math.max(_lineHeight, title.size.height);
      titleSlot.offset = Offset(0, (line - title.size.height) / 2);
      actionsSlot.offset = Offset(0, line + _gap / 2);
      size = constraints.constrain(
        Size(width, line + _gap / 2 + actions.size.height),
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
