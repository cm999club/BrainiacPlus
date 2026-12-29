/// Where the Core's own window goes (spec 2026-12-29-one-core-design), on
/// the systems whose desktop we cannot draw in: macOS and Windows.
///
/// The window has one size for good and is transparent: what is drawn in it
/// changes, never its frame, so nothing flickers while she opens. All the
/// arithmetic is here, in logical pixels from the corner of the work area;
/// the runners only move a window where they are told.
library;

import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// The Core's drawing: same canvas as the GNOME extension (core_paint.js).
const kCoreCanvas = Size(260, 312);

/// The centre of the closed brain in the canvas.
const kCoreHead = Offset(130, 92);

const kCoreClosedSize = 112.0;

/// What answers the pointer when she is open.
const kCoreBody = Rect.fromLTWH(74, 40, 112, 262);

const kCoreBarHeight = 46.0;
const kCoreBarMax = 208.0;
const kCorePanelSize = Size(360, 440);
const kCorePopWidth = 300.0;

const kCoreWindowSize = Size(620, 460);

/// The part of the canvas that may stay outside the screen: only light.
const _overhang = 22.0;
const _foot = 60.0;

/// Which corner of the screen the Core is nearest to: her panel opens
/// towards the middle.
class CoreSide {
  final bool right;
  final bool bottom;
  const CoreSide({this.right = true, this.bottom = true});

  @override
  bool operator ==(Object other) =>
      other is CoreSide && other.right == right && other.bottom == bottom;

  @override
  int get hashCode => Object.hash(right, bottom);
}

/// Everything in the window, for one [CoreSide].
class CoreWindowLayout {
  final CoreSide side;
  const CoreWindowLayout(this.side);

  double get _canvasLeft =>
      side.right ? kCoreWindowSize.width - kCoreCanvas.width : 0;

  /// The canvas when she is open (1) and when only the brain is there (0).
  Offset canvasAt(double openness) {
    final open = side.bottom
        ? kCoreWindowSize.height - kCoreBarHeight - 4 - kCoreCanvas.height
        : 0.0;
    final closed = side.bottom
        ? kCoreWindowSize.height - _foot - kCoreHead.dy
        : 0.0;
    return Offset(_canvasLeft, closed + (open - closed) * openness);
  }

  /// The brain's centre when closed: the place the person chose.
  Offset get brain => canvasAt(0) + kCoreHead;

  Rect bar(double width) => Rect.fromLTWH(
    _canvasLeft + (kCoreCanvas.width - width) / 2,
    canvasAt(1).dy + kCoreCanvas.height,
    width,
    kCoreBarHeight,
  );

  Rect get panel => Rect.fromLTWH(
    side.right ? 0 : kCoreWindowSize.width - kCorePanelSize.width,
    side.bottom ? kCoreWindowSize.height - kCorePanelSize.height - 4 : 4,
    kCorePanelSize.width,
    kCorePanelSize.height,
  );

  /// Where a card beside the closed Core hangs from.
  Alignment get beside => Alignment(side.right ? 1 : -1, side.bottom ? 1 : -1);
}

/// A place on a screen: the side she is on, the window's corner and the
/// brain's centre, both from the corner of the work area.
class CorePlace {
  final CoreSide side;
  final Offset window;
  final Offset brain;
  const CorePlace(this.side, this.window, this.brain);
}

/// The place nearest to [brain] (null: the usual corner) where nothing of
/// her can end outside a work area of [area].
CorePlace corePlaceOf(Offset? brain, Size area) {
  final wish = brain != null && brain.isFinite
      ? brain
      : Offset(area.width - 88, area.height - 128);
  final side = CoreSide(
    right: wish.dx > area.width / 2,
    bottom: wish.dy > area.height / 2,
  );
  final at = CoreWindowLayout(side).brain;
  double within(double v, double from, double to) =>
      math.max(from, math.min(v, math.max(from, to)));
  final window = Offset(
    within(
      wish.dx - at.dx,
      side.right ? 0 : -_overhang,
      area.width - kCoreWindowSize.width + (side.right ? _overhang : 0),
    ),
    within(wish.dy - at.dy, 0, area.height - kCoreWindowSize.height),
  );
  return CorePlace(side, window, window + at);
}
