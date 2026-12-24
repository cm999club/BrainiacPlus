import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../cosmic/cosmic_backdrop.dart';

/// Brainiac, «lei»: the figure asleep in the logo, awake. She is the face
/// of the Core: the dashboard, the first-run tour and an empty chat show her
/// instead of the sphere (switch in Settings → Voce).
///
/// The poses are still images rendered from her rigged 3D model
/// (`assets/images/brainiac/`, source and date in its README); the life is
/// drawn here: she floats and breathes, a fire halo glows behind her, the
/// orbit of the logo turns around her waist, and her eyes light up while
/// she speaks. With motion off (tests, «Riduci animazioni») she stands
/// still, every frame the same.
enum BrainiacPose {
  /// Curled up asleep, as in the logo. The orbit is her own, not drawn.
  riposo,

  /// Standing, arms relaxed: listening.
  inPiedi,

  /// One arm up: hello, or «look here».
  saluto,

  /// A hand on her chest: thinking, at work.
  pensiero,

  /// Both arms up: done, welcome home.
  divina,
}

/// The Core's state as she shows it, beyond the pose: the colour of her
/// halo, the pace of her orbit and how bright she is.
enum BrainiacMood {
  /// At rest, ready: warm fire, slow orbit.
  calma,

  /// The sensors are starting: dim, the orbit barely turns.
  sveglia,

  /// The ear is open: the halo widens with the voice it hears.
  ascolto,

  /// At work: the magenta of the logo's trail in the fire (never violet:
  /// violet is only her hair), the orbit three times faster.
  lavoro,

  /// Something needs the person: amber halo that pulses, amber orbit.
  allarme,
}

/// Her hair, decided by what she is doing (the person's rule, 2026-12-19,
/// in free chat and inside projects alike): a short cosmic cut when she
/// appears, greets or waits; the long cloud of hair when she works or
/// shines. The bald look of the first rule is gone.
enum BrainiacLook { corti, capelli }

/// Her look in [pose]: [BrainiacLook.corti] standing or greeting,
/// [BrainiacLook.capelli] thinking or divine.
BrainiacLook brainiacLookOf(BrainiacPose pose) => switch (pose) {
  BrainiacPose.inPiedi || BrainiacPose.saluto => BrainiacLook.corti,
  BrainiacPose.pensiero ||
  BrainiacPose.divina ||
  BrainiacPose.riposo => BrainiacLook.capelli,
};

/// The asset of [pose]. At rest she is the logo.
String brainiacAsset(BrainiacPose pose) {
  if (pose == BrainiacPose.riposo) return 'assets/images/brainiac/riposo.webp';
  final name = switch (pose) {
    BrainiacPose.inPiedi => 'idle',
    BrainiacPose.saluto => 'saluto',
    BrainiacPose.pensiero => 'pensiero',
    BrainiacPose.divina => 'divina',
    BrainiacPose.riposo => 'riposo',
  };
  return 'assets/images/brainiac/${name}_${brainiacLookOf(pose).name}.webp';
}

/// Width over height of the standing frames (237 × 560 px, all aligned on
/// the same box so a pose change never jumps).
const double kBrainiacStandingAspect = 237 / 560;

/// Width over height of the resting frame (the 3D logo, 420 × 279 px).
const double kBrainiacRestAspect = 420 / 279;

/// Where her face is in a standing frame, as fractions of its box.
const Offset kBrainiacFace = Offset(0.495, 0.20);

/// Where the orbit crosses her waist, as a fraction of the height.
const double kBrainiacWaist = 0.43;

/// How long her eyes stay lit for [text]: about a reading pace, between
/// 1.2 and 6 seconds.
Duration brainiacSpeakTime(String text) =>
    Duration(milliseconds: (text.characters.length * 45).clamp(1200, 6000));

class BrainiacFigure extends StatefulWidget {
  const BrainiacFigure({
    super.key,
    required this.pose,
    required this.height,
    this.utterance,
    this.restAfter,
    this.motion,
    this.mood = BrainiacMood.calma,
    this.level = 0,
  });

  /// How the Core feels: halo, orbit and brightness.
  final BrainiacMood mood;

  /// The voice level the ear hears, 0..1: widens her halo while listening.
  final double level;

  final BrainiacPose pose;

  /// Height of the box she lives in; the width follows her frames.
  final double height;

  /// What she is saying now. Every new value lights her eyes for
  /// [brainiacSpeakTime] and wakes her if she was resting.
  final String? utterance;

  /// When set and [pose] is [BrainiacPose.inPiedi], she curls up into the
  /// logo after this long without a new [utterance].
  final Duration? restAfter;

  /// Overrides [cosmicMotion]: false freezes her.
  final bool? motion;

  @override
  State<BrainiacFigure> createState() => _BrainiacFigureState();
}

class _BrainiacFigureState extends State<BrainiacFigure>
    with SingleTickerProviderStateMixin {
  /// One loop of breath and float: 6 s, the calm pace of the backdrop.
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  Timer? _speakTimer;
  Timer? _restTimer;
  bool _speaking = false;
  bool _resting = false;

  bool get _moving => widget.motion ?? cosmicMotion(context);

  /// Her first words wait for [didChangeDependencies]: [cosmicMotion] reads
  /// the MediaQuery, which a debug build forbids in initState.
  bool _greeted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncLoop();
    if (!_greeted && widget.utterance != null) {
      _speak();
    } else {
      _armRest();
    }
    _greeted = true;
  }

  @override
  void didUpdateWidget(BrainiacFigure old) {
    super.didUpdateWidget(old);
    _syncLoop();
    if (widget.utterance != old.utterance && widget.utterance != null) {
      _speak();
    }
    if (widget.pose != old.pose || widget.restAfter != old.restAfter) {
      _resting = false;
      _armRest();
    }
  }

  void _syncLoop() {
    if (_moving) {
      if (!_loop.isAnimating) _loop.repeat();
    } else {
      _loop.stop();
    }
  }

  void _speak() {
    _speakTimer?.cancel();
    final text = widget.utterance ?? '';
    setState(() {
      _speaking = true;
      _resting = false;
    });
    _armRest();
    // Frozen, her eyes stay as they are: no timer outlives a test.
    if (!mounted || !_moving) return;
    _speakTimer = Timer(brainiacSpeakTime(text), () {
      if (mounted) setState(() => _speaking = false);
    });
  }

  void _armRest() {
    _restTimer?.cancel();
    final after = widget.restAfter;
    if (after == null || widget.pose != BrainiacPose.inPiedi) return;
    if (!mounted || !_moving) return;
    _restTimer = Timer(after, () {
      if (mounted) setState(() => _resting = true);
    });
  }

  @override
  void dispose() {
    _speakTimer?.cancel();
    _restTimer?.cancel();
    _loop.dispose();
    super.dispose();
  }

  BrainiacPose get _shown => _resting ? BrainiacPose.riposo : widget.pose;

  @override
  Widget build(BuildContext context) {
    final pose = _shown;
    final resting = pose == BrainiacPose.riposo;
    final h = widget.height;
    // At rest she is the logo, wider than tall: it fits the same height
    // box, a little smaller so the orbit does not touch the edges.
    final w = resting
        ? h * kBrainiacRestAspect * 0.62
        : h * kBrainiacStandingAspect;
    final boxW = math.max(w, h * kBrainiacStandingAspect) * 1.5;

    final image = AnimatedSwitcher(
      duration: _moving ? const Duration(milliseconds: 450) : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: Image.asset(
        brainiacAsset(pose),
        key: ValueKey('brainiac-${pose.name}'),
        width: w,
        height: resting ? w / kBrainiacRestAspect : h,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
      ),
    );

    return SizedBox(
      key: ValueKey('brainiac-figure-${pose.name}'),
      width: boxW,
      height: h,
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          // Frozen on the phase where the planets sit at the sides of the orbit.
          final t = _moving ? _loop.value : 0.0;
          final wave = math.sin(t * 2 * math.pi);
          // Asleep she breathes slower and does not float.
          final float = resting ? 0.0 : wave * h * 0.014;
          final breath = 1 + (resting ? 0.008 : 0.012) * wave;
          final mood = widget.mood;
          // An alarm pulses twice as fast as the breath of the fire.
          final glow =
              0.5 +
              0.5 *
                  math.sin(
                    t * 2 * math.pi * (mood == BrainiacMood.allarme ? 6 : 2),
                  );
          final orbitPhase = t * _orbitTurns(mood);
          final hear = mood == BrainiacMood.ascolto
              ? widget.level.clamp(0.0, 1.0)
              : 0.0;
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              // The fire halo behind her.
              Positioned.fill(
                child: CustomPaint(
                  painter: _HaloPainter(
                    intensity:
                        (resting ? 0.2 : _haloBase(mood)) +
                        (mood == BrainiacMood.allarme ? 0.18 : 0.08) * glow +
                        0.3 * hear,
                    speaking: _speaking,
                    mood: mood,
                    spread: 1 + 0.18 * hear,
                  ),
                ),
              ),
              // Listening, the voice she hears rings around her head.
              if (!resting && mood == BrainiacMood.ascolto)
                Positioned.fill(
                  child: CustomPaint(
                    key: const ValueKey('brainiac-listening'),
                    painter: _RipplePainter(
                      phase: t * 3,
                      level: hear,
                      figureWidth: w,
                      figureHeight: h,
                      dy: float,
                    ),
                  ),
                ),
              if (!resting)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _OrbitPainter(
                      phase: orbitPhase,
                      mood: mood,
                      figureWidth: w,
                      figureHeight: h,
                      dy: float,
                      front: false,
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(0, float),
                child: Transform.scale(
                  scale: breath,
                  // Waking up, she is half there.
                  child: AnimatedOpacity(
                    opacity: mood == BrainiacMood.sveglia ? 0.55 : 1,
                    duration: _moving
                        ? const Duration(milliseconds: 600)
                        : Duration.zero,
                    child: image,
                  ),
                ),
              ),
              if (!resting)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _OrbitPainter(
                      phase: orbitPhase,
                      mood: mood,
                      figureWidth: w,
                      figureHeight: h,
                      dy: float,
                      front: true,
                    ),
                  ),
                ),
              // Her eyes light up while she speaks.
              if (!resting && _speaking)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('brainiac-speaking'),
                      painter: _EyesPainter(
                        figureWidth: w,
                        figureHeight: h,
                        dy: float,
                        pulse: _moving ? glow : 1,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Whole turns of the orbit in one 6 s loop: whole numbers, so the loop
/// joins without a jump.
/// How bright the halo is in each state: work and alarms burn brighter.
double _haloBase(BrainiacMood mood) => switch (mood) {
  BrainiacMood.sveglia => 0.18,
  BrainiacMood.calma => 0.34,
  BrainiacMood.ascolto => 0.36,
  BrainiacMood.lavoro => 0.5,
  BrainiacMood.allarme => 0.52,
};

int _orbitTurns(BrainiacMood mood) => switch (mood) {
  BrainiacMood.sveglia => 0,
  BrainiacMood.calma || BrainiacMood.ascolto => 1,
  BrainiacMood.allarme => 2,
  BrainiacMood.lavoro => 3,
};

/// Logo colours of her fire and of the orbit (sampled from the logo).
abstract final class _Fire {
  static const head = Color(0xFFFA680A);
  static const raspberry = Color(0xFFC23379);
  static const orbit = Color(0xFFF7924A);
  static const planet = Color(0xFFF0654F);

  /// The trail of the logo: the light of her work.
  static const magenta = Color(0xFFEA1CF0);

  /// Something needs the person.
  static const amber = Color(0xFFFFB020);
}

class _HaloPainter extends CustomPainter {
  _HaloPainter({
    required this.intensity,
    required this.speaking,
    required this.mood,
    this.spread = 1,
  });

  final double intensity;
  final bool speaking;
  final BrainiacMood mood;
  final double spread;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.height * 0.48 * spread;
    final (inner, outer) = switch (mood) {
      BrainiacMood.lavoro => (_Fire.magenta, _Fire.raspberry),
      BrainiacMood.allarme => (_Fire.amber, _Fire.head),
      _ => (_Fire.head, _Fire.raspberry),
    };
    final a = (intensity + (speaking ? 0.1 : 0)).clamp(0.0, 1.0);
    // An elliptical gradient on its own oval: it fades to nothing at the
    // edge, no rim.
    final oval = Rect.fromCenter(center: c, width: r * 1.4, height: r * 2);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          inner.withValues(alpha: a),
          outer.withValues(alpha: a * 0.4),
          outer.withValues(alpha: 0),
        ],
        stops: const [0, 0.45, 1],
      ).createShader(oval);
    canvas.drawOval(oval, paint);
  }

  @override
  bool shouldRepaint(_HaloPainter old) =>
      old.intensity != intensity ||
      old.speaking != speaking ||
      old.mood != mood ||
      old.spread != spread;
}

/// The orbit of the logo around her waist, with its two planets. Drawn in
/// two passes: the half behind her, then the half in front.
class _OrbitPainter extends CustomPainter {
  _OrbitPainter({
    required this.phase,
    required this.mood,
    required this.figureWidth,
    required this.figureHeight,
    required this.dy,
    required this.front,
  });

  final double phase;
  final BrainiacMood mood;
  final double figureWidth;
  final double figureHeight;
  final double dy;
  final bool front;

  @override
  void paint(Canvas canvas, Size size) {
    final top = (size.height - figureHeight) / 2;
    final c = Offset(size.width / 2, top + figureHeight * kBrainiacWaist + dy);
    final rx = figureWidth * 0.62;
    final ry = figureWidth * 0.11;
    final rect = Rect.fromCenter(center: c, width: rx * 2, height: ry * 2);
    final stroke = math.max(1.2, figureHeight * 0.006);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = (mood == BrainiacMood.allarme ? _Fire.amber : _Fire.orbit)
          .withValues(alpha: front ? 0.95 : 0.55);
    // The front is the lower half of the ellipse (angles 0..π in Flutter).
    canvas.drawArc(rect, front ? 0 : math.pi, math.pi, false, ring);

    final planet = Paint()
      ..color = mood == BrainiacMood.lavoro ? _Fire.magenta : _Fire.planet;
    for (final offset in const [0.0, 0.5]) {
      final a = (phase + offset) * 2 * math.pi;
      final p = Offset(c.dx + rx * math.cos(a), c.dy + ry * math.sin(a));
      final inFront = math.sin(a) >= 0;
      if (inFront != front) continue;
      canvas.drawCircle(p, stroke * 2.6, planet);
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter old) =>
      old.phase != phase ||
      old.mood != mood ||
      old.dy != dy ||
      old.figureHeight != figureHeight;
}

/// Three thin rings that grow from her head and fade: the ear is open.
class _RipplePainter extends CustomPainter {
  _RipplePainter({
    required this.phase,
    required this.level,
    required this.figureWidth,
    required this.figureHeight,
    required this.dy,
  });

  final double phase;
  final double level;
  final double figureWidth;
  final double figureHeight;
  final double dy;

  @override
  void paint(Canvas canvas, Size size) {
    final left = (size.width - figureWidth) / 2;
    final top = (size.height - figureHeight) / 2;
    final c = Offset(
      left + figureWidth * kBrainiacFace.dx,
      top + figureHeight * (kBrainiacFace.dy - 0.03) + dy,
    );
    final maxR = figureWidth * (0.75 + 0.35 * level);
    for (var i = 0; i < 3; i++) {
      final f = (phase + i / 3) % 1.0;
      final r = figureWidth * 0.3 + (maxR - figureWidth * 0.3) * f;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, figureHeight * 0.004)
          ..color = _Fire.orbit.withValues(alpha: 0.55 * (1 - f)),
      );
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) =>
      old.phase != phase || old.level != level || old.dy != dy;
}

class _EyesPainter extends CustomPainter {
  _EyesPainter({
    required this.figureWidth,
    required this.figureHeight,
    required this.dy,
    required this.pulse,
  });

  final double figureWidth;
  final double figureHeight;
  final double dy;
  final double pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final left = (size.width - figureWidth) / 2;
    final top = (size.height - figureHeight) / 2;
    final face = Offset(
      left + figureWidth * kBrainiacFace.dx,
      top + figureHeight * kBrainiacFace.dy + dy,
    );
    // Soft: a glint over the eyes, not a lamp on the whole face (the
    // person found the face too bright, 2026-12-19).
    final r = figureHeight * 0.04;
    canvas.drawCircle(
      face,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.18 + 0.14 * pulse),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: face, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_EyesPainter old) =>
      old.pulse != pulse || old.dy != dy || old.figureHeight != figureHeight;
}
