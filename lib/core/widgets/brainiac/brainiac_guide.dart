import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../cosmic/cosmic_backdrop.dart';
import 'brainiac_figure.dart';

/// Brainiac with a speech bubble: she says [line], letter by letter, while
/// her eyes are lit. Frozen (tests, «Riduci animazioni») the whole line is
/// there at once.
class BrainiacGuide extends StatelessWidget {
  const BrainiacGuide({
    super.key,
    required this.pose,
    required this.line,
    this.figureHeight = 220,
    this.bubbleWidth = 260,
    this.vertical = true,
  });

  final BrainiacPose pose;
  final String line;
  final double figureHeight;
  final double bubbleWidth;

  /// Bubble above her (true) or beside her.
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final bubble = BrainiacBubble(
      text: line,
      maxWidth: bubbleWidth,
      tail: vertical ? AxisDirection.down : AxisDirection.left,
    );
    final figure = BrainiacFigure(
      pose: pose,
      height: figureHeight,
      utterance: line,
    );
    return vertical
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [bubble, const SizedBox(height: 6), figure],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              figure,
              const SizedBox(width: 4),
              Flexible(child: bubble),
            ],
          );
  }
}

/// A glass speech bubble with a warm edge, the text typed in at a reading
/// pace.
class BrainiacBubble extends StatefulWidget {
  const BrainiacBubble({
    super.key,
    required this.text,
    this.maxWidth = 260,
    this.tail = AxisDirection.down,
  });

  final String text;
  final double maxWidth;
  final AxisDirection tail;

  @override
  State<BrainiacBubble> createState() => _BrainiacBubbleState();
}

class _BrainiacBubbleState extends State<BrainiacBubble> {
  Timer? _typing;
  int _shown = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_typing == null && _shown == 0) _start();
  }

  @override
  void didUpdateWidget(BrainiacBubble old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _start();
  }

  void _start() {
    _typing?.cancel();
    final total = widget.text.characters.length;
    if (!cosmicMotion(context)) {
      _shown = total;
      return;
    }
    _shown = 0;
    _typing = Timer.periodic(const Duration(milliseconds: 28), (t) {
      if (!mounted) return t.cancel();
      setState(() => _shown++);
      if (_shown >= total) t.cancel();
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chars = widget.text.characters;
    final visible = chars.take(_shown.clamp(0, chars.length)).toString();
    final hidden = chars.skip(_shown.clamp(0, chars.length)).toString();
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: Semantics(
        liveRegion: true,
        label: widget.text,
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Neon.deep.withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Neon.orange.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: Neon.orange.withValues(alpha: 0.18),
                blurRadius: 18,
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
            // The hidden part keeps its room: the bubble does not grow
            // while she types.
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: visible),
                  TextSpan(
                    text: hidden,
                    style: const TextStyle(color: Colors.transparent),
                  ),
                ],
              ),
              key: const ValueKey('brainiac-bubble-text'),
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
