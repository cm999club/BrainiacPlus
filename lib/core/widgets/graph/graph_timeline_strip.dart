import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_timeline.dart';
import '../../theme/app_icons.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How a time-lapse shows a step (F4 spec §6.2).
enum GraphTimelineMode {
  /// The view is built again at each step with only the nodes born by
  /// then: keys only appear, and the layout goes on from where they were.
  growth,

  /// The whole view, laid out once and still, with the nodes not born yet
  /// hidden ([GraphTimeline.unbornMask]).
  reveal,
}

/// The clock of a graph's time-lapse (F4 spec §6.2): which step of a
/// [GraphTimeline] shows, whether it plays, and a [revision] that changes
/// with every new frame. The screen that opens the time-lapse owns it and
/// disposes it.
///
/// A run lasts [durationFor] the steps (100 ms each, between 4 and 20 s),
/// a tick every [tickFor] — never more than 10 a second —, and the last
/// step shows for a tick before it stops. With reduced motion it opens
/// paused on the first step, ▶ goes one step a second, and the steps are a
/// [GraphTimelineMode.reveal].
class GraphTimelinePlayback extends ChangeNotifier {
  /// Opens on the first step, playing unless [reducedMotion]. [units] is
  /// how many nodes the whole view has: up to [growthMaxUnits] it grows,
  /// above it is revealed (see [modeFor]).
  GraphTimelinePlayback(
    this.timeline, {
    required int units,
    this.reducedMotion = false,
  }) : mode = modeFor(units: units, reducedMotion: reducedMotion) {
    if (!reducedMotion) play();
  }

  /// The most units a time-lapse grows; above them it is a reveal.
  static const growthMaxUnits = 500;

  /// How long each step would last, before [minDuration] and
  /// [maxDuration] bound the whole run.
  static const perStep = Duration(milliseconds: 100);
  static const minDuration = Duration(seconds: 4);
  static const maxDuration = Duration(seconds: 20);

  /// The shortest tick: at most 10 frames a second.
  static const minTick = Duration(milliseconds: 100);

  /// With reduced motion, ▶ moves a step a second.
  static const reducedTick = Duration(seconds: 1);

  /// How long a run of [steps] lasts: [perStep] each, between
  /// [minDuration] and [maxDuration].
  static Duration durationFor(int steps) {
    final d = perStep * steps;
    if (d < minDuration) return minDuration;
    if (d > maxDuration) return maxDuration;
    return d;
  }

  /// How often a run of [steps] moves a step: the run's duration over its
  /// steps, never under [minTick].
  static Duration tickFor(int steps) {
    if (steps < 1) return minDuration;
    final tick = durationFor(steps) ~/ steps;
    return tick < minTick ? minTick : tick;
  }

  /// Growth up to [growthMaxUnits] units with motion; a reveal otherwise.
  static GraphTimelineMode modeFor({
    required int units,
    required bool reducedMotion,
  }) => !reducedMotion && units <= growthMaxUnits
      ? GraphTimelineMode.growth
      : GraphTimelineMode.reveal;

  /// The steps it plays.
  final GraphTimeline timeline;

  /// Whether the system asks for reduced motion: paused at the start, a
  /// step a second, a reveal.
  final bool reducedMotion;

  /// Growth or reveal, fixed for the whole time-lapse.
  final GraphTimelineMode mode;

  Timer? _timer;
  int _step = 0;
  bool _playing = false;
  int _revision = 0;

  /// The step shown, an index of [GraphTimeline.stepTimes].
  int get step => _step;

  /// How many steps there are.
  int get stepCount => timeline.stepCount;

  /// The last step: everything is born by then, and the view is the
  /// normal one.
  int get lastStep => stepCount - 1;

  /// Whether the last step shows.
  bool get atEnd => _step >= lastStep;

  /// Whether the clock runs.
  bool get playing => _playing;

  /// Changes with every new frame (a different step), never otherwise: the
  /// screen builds a step's view and mask once per revision.
  int get revision => _revision;

  /// The moment the step shows, in UTC.
  DateTime get moment => timeline.stepTimes[_step];

  /// How often the clock moves a step.
  Duration get tick => reducedMotion ? reducedTick : tickFor(stepCount);

  /// ▶: plays from the step shown, or from the first when the last shows.
  void play() {
    if (stepCount == 0) return;
    if (atEnd && _step > 0) _go(0);
    _timer?.cancel();
    _timer = Timer.periodic(tick, (_) => _onTick());
    if (!_playing) {
      _playing = true;
      notifyListeners();
    }
  }

  /// ⏸: the step stays.
  void pause() {
    _timer?.cancel();
    _timer = null;
    if (_playing) {
      _playing = false;
      notifyListeners();
    }
  }

  /// ⏸ when playing, ▶ when paused.
  void toggle() => _playing ? pause() : play();

  /// The scrubber: pauses and shows [step], kept within the steps.
  void seek(int step) {
    _timer?.cancel();
    _timer = null;
    final was = _playing;
    _playing = false;
    final moved = stepCount > 0 && _go(step.clamp(0, lastStep));
    if (moved || was) notifyListeners();
  }

  /// ← →: one step back or ahead, paused.
  void stepBy(int delta) => seek(_step + delta);

  void _onTick() {
    if (atEnd) {
      pause();
      return;
    }
    _go(_step + 1);
    notifyListeners();
  }

  /// Shows [step]; whether it is a new frame.
  bool _go(int step) {
    if (step == _step) return false;
    _step = step;
    _revision++;
    return true;
  }

  List<String>? _maskKeys;
  int _maskRevision = -1;
  Uint8List? _mask;

  /// Per key of [keys], 1 when it is not born yet at the step shown (see
  /// [GraphTimeline.unbornMask]). A new list for every new frame, never
  /// written again (D11); the same one, with no allocation, while the
  /// frame and the [keys] instance stay.
  Uint8List unbornMask(List<String> keys) {
    final mask = _mask;
    if (mask != null &&
        identical(keys, _maskKeys) &&
        _maskRevision == _revision) {
      return mask;
    }
    _maskKeys = keys;
    _maskRevision = _revision;
    return _mask = timeline.unbornMask(keys, _step);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// The time-lapse's strip (F4 spec §6.3), along the bottom of a graph,
/// above the info bar: 🌱 «CRESCITA» and where the steps come from
/// ([source], «7 esecuzioni», «git + 3 esecuzioni»), ⏸/▶, the scrubber
/// («Momento» to a screen reader), the moment and «N di M», ✕ to go back
/// to the whole graph.
///
/// It takes the focus when it opens, and gives it back to whoever had it
/// when it goes: Space is ⏸/▶, ← → a step, Esc [onClose]. The moment is announced only while paused, never at every
/// tick. One line of [height] from [wideWidth] up, two of [twoRowHeight]
/// below: the screen passes [heightFor] its width, plus margins, as the
/// canvas's bottom inset.
class GraphTimelineStrip extends StatefulWidget {
  const GraphTimelineStrip({
    super.key,
    required this.playback,
    required this.source,
    required this.onClose,
  });

  static const double height = 48;
  static const double twoRowHeight = 84;
  static const double wideWidth = 640;

  /// The strip's height at [width].
  static double heightFor(double width) =>
      width >= wideWidth ? height : twoRowHeight;

  /// «11/10/2026 17:24», in local time.
  static String momentText(DateTime at) {
    final t = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  final GraphTimelinePlayback playback;

  /// Where the steps come from, after «CRESCITA ·».
  final String source;

  /// ✕ and Esc: the time-lapse ends.
  final VoidCallback onClose;

  @override
  State<GraphTimelineStrip> createState() => _GraphTimelineStripState();
}

class _GraphTimelineStripState extends State<GraphTimelineStrip> {
  final _focus = FocusNode(debugLabel: 'GraphTimelineStrip');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    // Il fuoco viene qui anche quando la pagina lo tiene già (autofocus no):
    // Spazio e frecce vanno alla striscia appena si apre.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    // Chiusa con il fuoco: torna a chi lo aveva prima, così l'Esc
    // successivo arriva ancora alla pagina.
    if (_focus.hasFocus) {
      _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    }
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final p = widget.playback;
    if (key == LogicalKeyboardKey.arrowRight) {
      p.stepBy(1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      p.stepBy(-1);
    } else if (event is KeyRepeatEvent) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.space) {
      p.toggle();
    } else if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: ListenableBuilder(
        listenable: widget.playback,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) => _body(constraints.maxWidth),
        ),
      ),
    );
  }

  Widget _body(double width) {
    final wide = width >= GraphTimelineStrip.wideWidth;
    final p = widget.playback;
    final count = p.stepCount;
    final source = Text(
      '· ${widget.source}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.75),
        fontSize: 11,
      ),
    );
    final head = <Widget>[
      const Icon(AppIcons.sprout, size: 14, color: HudTheme.accent),
      const SizedBox(width: 8),
      Text(
        context.l10n.grGrowthCaps,
        style: TextStyle(
          color: HudTheme.accent,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      const SizedBox(width: 6),
      // Su una riga la fonte ha un tetto, e il resto va al cursore: un
      // Flexible lascerebbe vuota la metà che non usa.
      if (wide)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(240, width * 0.22)),
          child: source,
        )
      else
        Flexible(child: source),
    ];
    final play = IconButton(
      key: const ValueKey('timeline.play'),
      tooltip: p.playing ? context.l10n.grPause : context.l10n.grPlay,
      onPressed: count == 0 ? null : p.toggle,
      icon: Icon(p.playing ? AppIcons.pause : AppIcons.play, size: 16),
      color: HudTheme.accent,
      visualDensity: VisualDensity.compact,
    );
    final scrubber = Expanded(child: _scrubber(p));
    final moment = Semantics(
      key: const ValueKey('timeline.moment'),
      container: true,
      // In pausa (o dopo un passo a mano, che mette in pausa) e mai a ogni
      // tick: dieci annunci al secondo coprirebbero tutto il resto.
      liveRegion: !p.playing,
      child: Text(
        count == 0
            ? '—'
            : '${GraphTimelineStrip.momentText(p.moment)} · '
                  '${p.step + 1} di $count',
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.85),
          fontFamily: 'monospace',
          fontSize: 11,
        ),
      ),
    );
    final close = IconButton(
      tooltip: context.l10n.grCloseGrowth,
      onPressed: widget.onClose,
      icon: const Icon(AppIcons.close, size: 16),
      color: HudTheme.accent,
      visualDensity: VisualDensity.compact,
    );
    final body = wide
        ? Row(
            children: [
              ...head,
              const SizedBox(width: 8),
              play,
              scrubber,
              moment,
              const SizedBox(width: 4),
              close,
            ],
          )
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(child: Row(children: head)),
                  close,
                ],
              ),
              Row(children: [play, scrubber, moment, const SizedBox(width: 8)]),
            ],
          );
    return SizedBox(
      height: wide
          ? GraphTimelineStrip.height
          : GraphTimelineStrip.twoRowHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: HudTheme.panel.withValues(alpha: 0.96),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            // A fuoco il bordo si accende: Spazio e frecce vanno qui.
            side: BorderSide(
              color: HudTheme.accent.withValues(alpha: _focused ? 0.8 : 0.3),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            container: true,
            label: context.l10n.grGrowth,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  /// The steps as a slider: «Momento», whose value a screen reader hears
  /// as the moment and «N di M».
  Widget _scrubber(GraphTimelinePlayback p) {
    final last = p.lastStep;
    final usable = last >= 1;
    return MergeSemantics(
      child: Semantics(
        label: context.l10n.grMoment,
        child: SliderTheme(
          data: SliderThemeData(
            trackHeight: 3,
            activeTrackColor: HudTheme.accent,
            inactiveTrackColor: HudTheme.accent.withValues(alpha: 0.22),
            thumbColor: HudTheme.accent,
            overlayColor: HudTheme.accent.withValues(alpha: 0.14),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            showValueIndicator: ShowValueIndicator.never,
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: Slider(
            key: const ValueKey('timeline.scrubber'),
            value: usable ? p.step.toDouble() : 0,
            max: usable ? last.toDouble() : 1,
            divisions: usable ? last : null,
            onChanged: usable ? (v) => p.seek(v.round()) : null,
            semanticFormatterCallback: (v) {
              final i = v.round().clamp(0, last < 0 ? 0 : last);
              if (p.stepCount == 0) return '—';
              return '${GraphTimelineStrip.momentText(p.timeline.stepTimes[i])}'
                  ', ${i + 1} di ${p.stepCount}';
            },
          ),
        ),
      ),
    );
  }
}
