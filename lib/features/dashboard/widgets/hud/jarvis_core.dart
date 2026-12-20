import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'hud_theme.dart';
import 'jarvis_state.dart';

/// The signature instrument of the HUD: the dusk sphere from the brand — a
/// small sun at twilight, indigo dreams above, ember warmth below. Its light
/// is the AI's real state: indigo halo at rest, violet while agents work
/// (one orbiting satellite per agent), amber when something needs the user.
/// Every photon is state — nothing here is decoration.
class JarvisCore extends StatefulWidget {
  final JarvisPresence presence;
  final double size;

  /// Freezes the breath and drops the glows.
  ///
  /// The instrument stays fully readable without them: state is carried by
  /// colour and by the number of orbiting satellites, and those do not move.
  /// What is lost is the atmosphere; what is gained is a processor that is
  /// not redrawing blurs sixty times a second to say "idle".
  final bool reduceMotion;

  /// How loudly it is being spoken to right now, 0..1.
  ///
  /// This is the difference between an instrument that animates on a timer
  /// and an entity that answers: the ripple widens with your voice because
  /// it is your voice, measured, not a loop pretending to listen. Zero when
  /// the ear is closed — and then it must look closed.
  final double level;

  /// At most this many frames a second; null follows the screen (vsync), as
  /// on the board.
  ///
  /// With a value the clock is a periodic timer of `1000 ~/ maxFps` ms, not
  /// a Ticker: a running Ticker asks for a frame on every vsync (60–144 Hz)
  /// and every one of them runs the whole pipeline of the page around the
  /// sphere. The 3D room asks for 30.
  final int? maxFps;

  const JarvisCore({
    super.key,
    required this.presence,
    this.size = 210,
    this.reduceMotion = false,
    this.level = 0,
    this.maxFps,
  }) : assert(maxFps == null || maxFps > 0);

  /// The size the readout inside the sphere (BRAINIAC, the count, PRONTO or
  /// AGENTI) was drawn for: here it is the one of always, below it shrinks
  /// with the sphere so it stays inside the orb.
  static const double readoutFullSize = 240;

  /// Below this the readout leaves: shrunk any further, its 9 px label
  /// would read under 7 px. The halo colour and the satellites still say
  /// the state, and the tile's title says the mood.
  static const double readoutMinSize = 192;

  /// Quante volte la sfera si è dipinta: cresce dentro `assert`, quindi
  /// solo in debug e nei test (la stanza 3D conta così i suoi fotogrammi).
  static int debugPaints = 0;

  @override
  State<JarvisCore> createState() => _JarvisCoreState();
}

class _JarvisCoreState extends State<JarvisCore>
    with SingleTickerProviderStateMixin {
  /// How long one turn of the clock lasts: breath and orbits repeat on it.
  static const _period = Duration(seconds: 8);

  /// Where the clock stops when motion is off: a legible phase.
  static const _frozen = 0.35;

  late final AnimationController _clock;

  /// The clock with [JarvisCore.maxFps]: a timer moves it, no Ticker.
  final _slowClock = ValueNotifier<double>(0);
  Timer? _timer;

  /// The rate [_timer] runs at: a new [JarvisCore.maxFps] replaces it.
  int? _timerFps;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(vsync: this, duration: _period);
  }

  @override
  void didUpdateWidget(JarvisCore old) {
    super.didUpdateWidget(old);
    // Il risparmio si accende e si spegne a runtime, non solo all'avvio.
    if (old.reduceMotion != widget.reduceMotion ||
        old.maxFps != widget.maxFps) {
      _applyMotionSetting();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _applyMotionSetting();
  }

  void _applyMotionSetting() {
    // One clock drives breath and orbits. Reduced motion → frozen at a
    // legible phase, state still fully readable from color and satellites.
    final still =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    final fps = widget.maxFps;
    if (fps == null) {
      _stopTimer();
      if (still) {
        _clock.stop();
        _clock.value = _frozen;
      } else if (!_clock.isAnimating) {
        _clock.repeat();
      }
      return;
    }
    _clock.stop();
    // A muted route (TickerMode off) stops the timer as it would a Ticker.
    if (still || !TickerMode.valuesOf(context).enabled) {
      _stopTimer();
      if (still) _slowClock.value = _frozen;
      return;
    }
    if (_timer != null && _timerFps == fps) return;
    _stopTimer();
    _timerFps = fps;
    final every = Duration(milliseconds: 1000 ~/ fps);
    final step = every.inMicroseconds / _period.inMicroseconds;
    _timer = Timer.periodic(every, (_) {
      // The voice is read on the tick too: a new level alone never paints
      // (it arrives ~17 times a second while someone speaks).
      _tickLevel = widget.level;
      _slowClock.value = (_slowClock.value + step) % 1;
    });
  }

  /// The voice level as of the last tick of [_timer]: with
  /// [JarvisCore.maxFps] the sphere paints at that rate, voice included.
  double _tickLevel = 0;

  /// The level to paint: the one of the last tick while the timer runs,
  /// else the widget's (vsync, or a stopped clock).
  double get _level =>
      widget.maxFps != null && _timer != null ? _tickLevel : widget.level;

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _timerFps = null;
  }

  @override
  void dispose() {
    _stopTimer();
    _slowClock.dispose();
    _clock.dispose();
    super.dispose();
  }

  Color get _moodColor => switch (widget.presence.mood) {
    // Quiete = indaco, come da voce del brand: il corallo è il calore del
    // corpo della sfera, non uno stato.
    JarvisMood.idle => HudTheme.indigo,
    JarvisMood.thinking => HudTheme.violet,
    JarvisMood.alert => HudTheme.amber,
  };

  @override
  Widget build(BuildContext context) {
    final agents = widget.presence.running + widget.presence.queued;
    final k = math.min(1.0, widget.size / JarvisCore.readoutFullSize);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: widget.maxFps == null ? _clock : _slowClock,
        builder: (context, _) => CustomPaint(
          size: Size.square(widget.size),
          painter: _DuskSpherePainter(
            t: widget.maxFps == null ? _clock.value : _slowClock.value,
            mood: widget.presence.mood,
            moodColor: _moodColor,
            runningDots: widget.presence.running,
            queuedDots: widget.presence.queued,
            glow: !widget.reduceMotion,
            level: _level,
          ),
          child: SizedBox.square(
            dimension: widget.size,
            child: widget.size < JarvisCore.readoutMinSize
                ? null
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'BRAINIAC',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.9),
                            fontSize: 11 * k,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 4 * k,
                          ),
                        ),
                        SizedBox(height: 3 * k),
                        Text(
                          agents > 0 ? '$agents' : '—',
                          style: TextStyle(
                            color: Colors.white,
                            fontFamily: 'monospace',
                            fontSize: 26 * k,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                          ),
                        ),
                        Text(
                          agents > 0 ? 'AGENTI' : 'PRONTO',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75),
                            fontSize: 9 * k,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 2.5 * k,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// La sfera del crepuscolo: il corpo è SEMPRE il gradiente del brand
/// (indaco→viola→corallo→arancio); lo STATO parla attraverso l'alone, il
/// bordo e i satelliti — mai attraverso il corpo, che è identità.
class _DuskSpherePainter extends CustomPainter {
  final double t;
  final JarvisMood mood;
  final Color moodColor;
  final int runningDots;
  final int queuedDots;

  /// Blur passes are the expensive half of this painter.
  final bool glow;

  /// Live voice loudness, 0..1.
  final double level;

  _DuskSpherePainter({
    required this.t,
    required this.mood,
    required this.moodColor,
    required this.runningDots,
    required this.queuedDots,
    this.glow = true,
    this.level = 0,
  });

  static const _indigo = Color(0xFF6366F1);
  static const _violet = Color(0xFF7C3AED);
  static const _coral = Color(0xFFF4634E);
  static const _ember = Color(0xFFFB923C);

  @override
  void paint(Canvas canvas, Size size) {
    assert(() {
      JarvisCore.debugPaints++;
      return true;
    }());
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2;

    // Breath: a 4s sine on an 8s clock — the sphere swells 0.97–1.03 come
    // da trattamento del brand. Alert flickers faster and shallower:
    // urgency reads through rhythm before the eye parses color.
    final cycles = mood == JarvisMood.alert ? 6 : 2;
    final wave = math.sin(t * 2 * math.pi * cycles);
    final breath = 0.5 + 0.5 * wave;
    final swell = 1.0 + (mood == JarvisMood.alert ? 0.012 : 0.03) * wave;

    final sphereR = r * 0.44 * swell;
    final voice = level.clamp(0.0, 1.0);

    // Warm halo behind the sphere — the lamp lit in the room.
    if (glow) {
      canvas.drawCircle(
        center,
        sphereR * (1.55 + 0.10 * breath + 0.35 * voice),
        Paint()
          ..color = _ember.withValues(alpha: 0.10 + 0.06 * breath)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 30),
      );
      canvas.drawCircle(
        center,
        sphereR * (1.18 + 0.06 * breath),
        Paint()
          ..color = _coral.withValues(alpha: 0.14 + 0.08 * breath)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
      );
    }

    // The sphere itself: dusk gradient, dreams above, warmth below.
    final sphereRect = Rect.fromCircle(center: center, radius: sphereR);
    canvas.drawCircle(
      center,
      sphereR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.25, -0.45),
          radius: 1.25,
          colors: const [_indigo, _violet, _coral, _ember],
          // Il crepuscolo della board: il caldo prende la metà bassa della
          // sfera, non solo l'orlo.
          stops: const [0.0, 0.34, 0.66, 0.95],
        ).createShader(sphereRect),
    );

    // Rim in the mood color: the state wraps the identity, non la sostituisce.
    canvas.drawCircle(
      center,
      sphereR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = moodColor.withValues(alpha: 0.45 + 0.25 * breath),
    );

    // Voice ripple: exists ONLY while someone is actually speaking, so
    // silence and speech are never the same picture.
    if (voice > 0.04) {
      canvas.drawCircle(
        center,
        sphereR * (1.12 + 0.55 * voice),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 + 1.8 * voice
          ..color = _coral.withValues(alpha: (0.30 + 0.45 * voice).clamp(0, 1)),
      );
      canvas.drawCircle(
        center,
        sphereR * (1.30 + 0.85 * voice),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..color = _indigo.withValues(alpha: 0.35 * voice),
      );
    }

    // Satellite orbit: one dot per agent — la citazione dei tre puntini.
    // Running bright and fast, queued dim on a slower inner orbit.
    if (runningDots + queuedDots > 0) {
      canvas.drawCircle(
        center,
        r * 0.72,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = moodColor.withValues(alpha: 0.20),
      );
    }
    void satellites(int count, double radius, double speed, double alpha) {
      final n = math.min(count, 8);
      for (var i = 0; i < n; i++) {
        final a = t * 2 * math.pi * speed + i * 2 * math.pi / n;
        final p = center + Offset(math.cos(a), math.sin(a)) * radius;
        canvas.drawCircle(
          p,
          3,
          Paint()..color = _ember.withValues(alpha: alpha),
        );
        if (glow) {
          canvas.drawCircle(
            p,
            6,
            Paint()
              ..color = _ember.withValues(alpha: alpha * 0.35)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
          );
        }
      }
    }

    satellites(runningDots, r * 0.72, 3, 0.95);
    satellites(queuedDots, r * 0.58, 1, 0.45);
  }

  @override
  bool shouldRepaint(_DuskSpherePainter old) =>
      old.t != t ||
      old.mood != mood ||
      old.runningDots != runningDots ||
      old.queuedDots != queuedDots ||
      old.glow != glow ||
      old.level != level;
}
