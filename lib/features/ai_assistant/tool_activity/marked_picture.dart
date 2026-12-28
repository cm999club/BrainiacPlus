import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/cosmic/cosmic_backdrop.dart'
    show Neon, cosmicMotion;
import 'document_marks.dart';

const _violet = Color(0xFFA854FF);

/// One stop of the pointer: the way there, then the press.
const _travel = 0.55;
const _stop = 0.9;

/// The picture a program gave of its document, with what the agent touched
/// in it: rounded boxes, and a pointer that visits them in order. The same
/// signs as inside Blender and over the windows on GNOME.
class MarkedPicture extends StatefulWidget {
  const MarkedPicture(this.bytes, {super.key, required this.marks});

  final Uint8List bytes;
  final List<WorkMark> marks;

  @override
  State<MarkedPicture> createState() => _MarkedPictureState();
}

class _MarkedPictureState extends State<MarkedPicture>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_clock.duration == null) _visit();
  }

  @override
  void didUpdateWidget(MarkedPicture old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.marks, widget.marks) ||
        !identical(old.bytes, widget.bytes)) {
      _visit();
    }
  }

  void _visit() {
    final seconds = widget.marks.length * _stop + 0.4;
    _clock.duration = Duration(milliseconds: (seconds * 1000).round());
    if (widget.marks.isEmpty || !cosmicMotion(context)) {
      _clock.value = 1;
    } else {
      _clock.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = pngSize(widget.bytes);
    final picture = Image.memory(
      widget.bytes,
      // The card never needs more than its own pixels.
      cacheHeight: (190 * MediaQuery.devicePixelRatioOf(context)).round(),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (widget.marks.isEmpty || size == null || size.isEmpty) return picture;
    return Center(
      child: AspectRatio(
        aspectRatio: size.width / size.height,
        child: CustomPaint(
          foregroundPainter: _MarksPainter(
            widget.marks,
            _clock,
            DefaultTextStyle.of(context).style,
          ),
          child: SizedBox.expand(child: picture),
        ),
      ),
    );
  }
}

double _ease(double t) => 1 - math.pow(1 - t.clamp(0.0, 1.0), 3).toDouble();

class _MarksPainter extends CustomPainter {
  _MarksPainter(this.marks, this.clock, this.font) : super(repaint: clock);

  final List<WorkMark> marks;
  final AnimationController clock;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * (clock.duration!.inMilliseconds / 1000);
    final now = (t / _stop).floor().clamp(0, marks.length - 1);
    final boxes = [
      for (final m in marks)
        Rect.fromLTRB(
          m.at.left * size.width,
          m.at.top * size.height,
          m.at.right * size.width,
          m.at.bottom * size.height,
        ).inflate(3),
    ];

    for (final (i, box) in boxes.indexed) {
      final shown = _ease((t - i * _stop - _travel * 0.7) / 0.25);
      if (shown <= 0) continue;
      final here = i == now;
      final shape = RRect.fromRectAndRadius(box, const Radius.circular(7));
      if (here) {
        canvas
          ..drawRRect(
            shape,
            Paint()..color = _violet.withValues(alpha: 0.12 * shown),
          )
          ..drawRRect(
            shape,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 6
              ..color = _violet.withValues(alpha: 0.2 * shown),
          );
      }
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = _violet.withValues(alpha: (here ? 1 : 0.6) * shown),
      );
      // Only where the pointer is: on a small picture the names would hide
      // the work.
      if (here && marks[i].name.isNotEmpty) {
        _pill(canvas, size, box, marks[i].name, shown);
      }
    }

    final goal = boxes[now].center;
    final from = now > 0
        ? boxes[now - 1].center
        : Offset(size.width / 2, size.height - 10);
    final at = Offset.lerp(from, goal, _ease((t - now * _stop) / _travel))!;
    final after = t - now * _stop - _travel;
    if (after > 0 && after < 0.6) {
      canvas.drawCircle(
        goal,
        4 + 18 * _ease(after / 0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Neon.magenta.withValues(alpha: 1 - after / 0.6),
      );
    }
    final press = math.sin((after / (_stop - _travel)).clamp(0, 1) * math.pi);
    _arrow(canvas, at, 0.95 * (1 - 0.12 * press));
  }

  void _pill(Canvas canvas, Size size, Rect box, String name, double shown) {
    final text = TextPainter(
      text: TextSpan(
        text: name,
        style: font.copyWith(
          color: Colors.white.withValues(alpha: shown),
          fontSize: 10,
          height: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: math.max(20, size.width - 20));
    final w = text.width + 14, h = text.height + 5;
    final above = box.top - h - 4;
    final place =
        Offset(
          box.left.clamp(0.0, math.max(0.0, size.width - w)),
          above < 0 ? box.top + 3 : above,
        ) &
        Size(w, h);
    canvas.drawRRect(
      RRect.fromRectAndRadius(place, const Radius.circular(7)),
      Paint()..color = _violet.withValues(alpha: 0.95 * shown),
    );
    text
      ..paint(canvas, place.topLeft + const Offset(7, 2.5))
      ..dispose();
  }

  /// A mouse arrow with soft corners, its tip in [tip].
  void _arrow(Canvas canvas, Offset tip, double scale) {
    final shape = Path()
      ..moveTo(1.5, 1.5)
      ..lineTo(6, 20.4)
      ..lineTo(10, 12.6)
      ..lineTo(18.6, 10)
      ..close();
    Paint edge(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..color = color;
    canvas
      ..save()
      ..translate(tip.dx, tip.dy)
      ..scale(scale)
      ..drawPath(
        shape.shift(const Offset(0, 2)),
        edge(Colors.black.withValues(alpha: 0.35), 7)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      )
      ..drawPath(shape, edge(Colors.white, 6.4))
      ..drawPath(shape, Paint()..color = _violet)
      ..drawPath(shape, edge(_violet, 2.4))
      ..restore();
  }

  @override
  bool shouldRepaint(_MarksPainter old) =>
      !listEquals(old.marks, marks) || old.clock != clock || old.font != font;
}
