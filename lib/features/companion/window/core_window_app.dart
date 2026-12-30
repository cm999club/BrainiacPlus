import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../dashboard/control_center/control_center_wire.dart';
import '../companion_frame.dart';
import 'core_painter.dart';
import 'core_window_frame.dart';
import 'core_window_layout.dart';
import 'core_window_panel.dart';

/// A new notice stays this long beside her; under the pointer, as long as
/// it takes to read.
const kCorePopLife = Duration(seconds: 9);

/// Opened by a voice, she closes this long after the words are gone.
const kCoreLinger = Duration(seconds: 4);

/// The Core on macOS and Windows: its own transparent window, always on
/// top, with an engine of its own (spec 2026-12-29-one-core-design). It
/// draws the frame the app sends and hands back what is asked, exactly as
/// the GNOME extension does; no word and no rule lives here.
class CoreWindowApp extends StatefulWidget {
  final MethodChannel channel;

  const CoreWindowApp({
    super.key,
    this.channel = const MethodChannel(ControlCenterWire.channel),
  });

  @override
  State<CoreWindowApp> createState() => _CoreWindowAppState();
}

class _CoreWindowAppState extends State<CoreWindowApp> {
  final _look = CoreDrawing();
  final _repaint = ValueNotifier(0);
  final _field = FocusNode();
  final _panelKey = GlobalKey();
  final _cardKey = GlobalKey();
  final _barKey = GlobalKey();

  CoreSprites _sprites = const CoreSprites();
  CoreFrame? _frame;
  Size? _area;
  Offset? _home;
  CoreSide _side = const CoreSide();

  bool _open = false;
  bool _quiet = false;
  bool _byVoice = false;
  bool _menu = false;
  bool _placed = false;
  CorePanelView _view = CorePanelView.notices;
  Set<String>? _told;
  String? _pop;
  bool _popHover = false;

  /// Approvals the person put aside: in the panel, not beside her.
  final _later = <String>{};

  Timer? _tick;
  Duration _pace = Duration.zero;
  Timer? _popTimer;
  Timer? _linger;
  final _clock = Stopwatch()..start();
  Duration _last = Duration.zero;
  List<double> _hit = const [];
  bool _dragging = false;

  bool get _isOpen => _open || _byVoice;

  @override
  void initState() {
    super.initState();
    widget.channel.setMethodCallHandler(_handle);
    CoreSprites.load().then((s) {
      if (mounted) setState(() => _sprites = s);
    });
    _invoke(ControlCenterWire.panelReady);
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    _tick?.cancel();
    _popTimer?.cancel();
    _linger?.cancel();
    _field.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _invoke(String method, [Object? arguments]) {
    // Nobody to tell when the runner is gone: the window goes with it.
    widget.channel.invokeMethod<void>(method, arguments).catchError((_) {});
  }

  void _send(String name, [Map<String, Object?> args = const {}]) => _invoke(
    ControlCenterWire.panelAction,
    jsonEncode({'name': name, ...args}),
  );

  Future<void> _handle(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case ControlCenterWire.core:
        _setFrame(CoreFrame.parse(call.arguments));
      case ControlCenterWire.coreScreen:
        _setScreen(call.arguments);
    }
  }

  // ── what it shows ──────────────────────────────────────────────────────

  void _setFrame(CoreFrame? frame) {
    final before = _frame;
    if (frame == null) {
      setState(() {
        _frame = null;
        _byVoice = false;
        _menu = false;
        _told = null;
        _dropPop();
      });
      _linger?.cancel();
      _linger = null;
      _stopTick();
      return;
    }
    setState(() {
      _frame = frame;
      if (before == null) {
        _look
          ..wake = 0
          ..mood = frame.mood
          ..before = frame.mood;
        _send(ControlAction.coreHello);
      }
      final place = frame.place;
      if (!_placed && place != null) {
        _placed = true;
        final x = place.x;
        final y = place.y;
        _home = x != null && y != null ? Offset(x, y) : null;
        _open = place.open;
        _quiet = place.quiet;
        _keyboard();
        _settle();
      }
      _look
        ..agents = frame.agents
        ..hands = frame.hands
        ..unread = frame.notices.length;
      if (frame.mood != _look.mood) {
        _look
          ..before = _look.mood
          ..mood = frame.mood
          ..mix = 0;
      }
      _tell(frame);
      if (before != null && frame.calls != before.calls) {
        _setOpen(true);
        _keyboard(now: true);
        _field.requestFocus();
      }
      final caption = frame.caption;
      if (caption != null) {
        _linger?.cancel();
        _linger = null;
        // Only new words open her: closed while she speaks, she stays so.
        if (!_isOpen && caption != before?.caption) _byVoice = true;
      } else if (_byVoice && _linger == null) {
        _linger = Timer(kCoreLinger, () {
          _linger = null;
          if (!mounted) return;
          setState(() => _byVoice = false);
          _startTick();
        });
      }
    });
    _startTick();
  }

  /// What was there when she came is only counted; something new shows
  /// beside her while her panel is closed. Quiet or not, what waits for the
  /// person is shown.
  void _tell(CoreFrame frame) {
    final ids = {for (final n in frame.notices) n.id};
    final told = _told;
    _told = ids;
    if (_pop != null && !ids.contains(_pop)) _dropPop();
    _later.retainAll(ids);
    // One that must be answered stays beside her until it is, whenever it
    // came: a job is waiting for it.
    final must = frame.notices
        .where((n) => n.approve != null && !_later.contains(n.id))
        .firstOrNull;
    if (must != null) {
      if (_open) {
        if (told?.contains(must.id) != true) _view = CorePanelView.notices;
      } else if (_pop != must.id) {
        _dropPop();
        _pop = must.id;
      }
      return;
    }
    if (told == null || _open) return;
    final fresh = frame.notices.where((n) => !told.contains(n.id)).toList();
    final next =
        fresh.where((n) => n.waits).firstOrNull ??
        (_quiet ? null : fresh.firstOrNull);
    if (next == null || _later.contains(next.id)) return;
    _dropPop();
    _pop = next.id;
    _popTimer = Timer.periodic(kCorePopLife, (_) {
      if (!mounted || _popHover) return;
      setState(_dropPop);
    });
  }

  void _dropPop() {
    _popTimer?.cancel();
    _popTimer = null;
    _pop = null;
    _popHover = false;
  }

  /// The person's choice: it is remembered, and it ends a voice's.
  void _setOpen(bool open) {
    _open = open;
    _byVoice = false;
    _menu = false;
    _linger?.cancel();
    _linger = null;
    if (open) {
      _dropPop();
    } else {
      _field.unfocus();
      final frame = _frame;
      if (frame != null) _tell(frame);
    }
    _keyboard();
    _save();
    _startTick();
  }

  /// Closed, the window never takes the keyboard from the app in use.
  void _keyboard({bool now = false}) =>
      _invoke(ControlCenterWire.coreKeyboard, {'on': _open, 'now': now});

  void _save() => _send(ControlAction.corePlaced, {
    'x': _home?.dx,
    'y': _home?.dy,
    'open': _open,
    'quiet': _quiet,
  });

  // ── where it is ────────────────────────────────────────────────────────

  void _setScreen(Object? raw) {
    if (raw is! Map) return;
    double? n(String k) => raw[k] is num ? (raw[k] as num).toDouble() : null;
    final x = n('x');
    final y = n('y');
    final w = n('width');
    final h = n('height');
    if (x == null || y == null || w == null || h == null) return;
    if (w <= 0 || h <= 0) return;
    setState(() {
      _area = Size(w, h);
      if (_dragging) {
        _dragging = false;
        _home = Offset(x, y) + CoreWindowLayout(_side).brain;
        _settle();
        _save();
      } else {
        _settle();
      }
    });
  }

  void _settle() {
    final area = _area;
    if (area == null) return;
    final place = corePlaceOf(_home, area);
    _side = place.side;
    if (_home != null) _home = place.brain;
    _invoke(ControlCenterWire.coreMove, {
      'x': place.window.dx,
      'y': place.window.dy,
    });
  }

  // ── time ───────────────────────────────────────────────────────────────

  bool get _settling =>
      _look.openness != (_isOpen ? 1 : 0) || _look.mix < 1 || _look.wake < 1;

  /// A quiet Core moves slowly: it is always on the screen, and must cost
  /// next to nothing. With the system's animations off it does not move.
  void _startTick() {
    if (_frame == null) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _stopTick();
      setState(() {
        _look
          ..openness = _isOpen ? 1 : 0
          ..mix = 1
          ..wake = 1
          ..level = _frame!.level;
      });
      _repaint.value++;
      return;
    }
    final pace = Duration(
      milliseconds: _settling
          ? 16
          : _look.mood == CompanionMood.idle
          ? 66
          : 33,
    );
    if (_tick != null && _pace == pace) return;
    _stopTick();
    _pace = pace;
    _last = _clock.elapsed;
    _tick = Timer.periodic(pace, (_) {
      final settling = _settling;
      _advance();
      _repaint.value++;
      if (settling) setState(() {});
      if (_settling != settling) _startTick();
    });
  }

  void _stopTick() {
    _tick?.cancel();
    _tick = null;
  }

  void _advance() {
    final now = _clock.elapsed;
    // A machine busy for a second does not make her jump.
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = now;
    final step = dt / 0.45;
    _look
      ..phase += dt
      ..spin = (_look.spin + dt * coreTurnsOf(_look.mood)) % 1000
      ..wake = (_look.wake + dt / 1.2).clamp(0.0, 1.0)
      ..mix = (_look.mix + dt / 0.4).clamp(0.0, 1.0)
      ..openness = (_look.openness + (_isOpen ? step : -step)).clamp(0.0, 1.0)
      ..level += ((_frame?.level ?? 0) - _look.level) * (dt * 10).clamp(0, 1);
  }

  /// Tells the runner what answers the pointer, when it changed.
  void _reportHit() {
    if (!mounted) return;
    final layout = CoreWindowLayout(_side);
    final body = _frame == null
        ? Rect.zero
        : _isOpen
        ? kCoreBody.shift(layout.canvasAt(1))
        : Rect.fromCenter(
            center: layout.brain,
            width: kCoreClosedSize,
            height: kCoreClosedSize,
          );
    final rects = [
      if (!body.isEmpty) body,
      for (final key in [_panelKey, _cardKey, _barKey])
        if (key.currentContext?.findRenderObject() case final RenderBox box
            when box.hasSize && box.attached)
          box.localToGlobal(Offset.zero) & box.size,
    ];
    final hit = [
      for (final r in rects) ...[
        r.left.roundToDouble(),
        r.top.roundToDouble(),
        r.right.roundToDouble(),
        r.bottom.roundToDouble(),
      ],
    ];
    if (hit.length == _hit.length &&
        Iterable<int>.generate(hit.length).every((i) => hit[i] == _hit[i])) {
      return;
    }
    _hit = hit;
    _invoke(ControlCenterWire.coreHit, hit);
  }

  // ── the person ─────────────────────────────────────────────────────────

  void _do(String name, [Map<String, Object?> args = const {}]) {
    _send(name, args);
    if (name == ControlAction.openRoute) _invoke(ControlCenterWire.showMain);
  }

  void _toggleQuiet() {
    setState(() => _quiet = !_quiet);
    _save();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportHit());
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'BrainiacPlus',
      color: Colors.transparent,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: AppTheme.fontFamily,
        scaffoldBackgroundColor: Colors.transparent,
      ),
      home: Material(
        type: MaterialType.transparency,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: kCoreWindowSize,
            child: _frame == null ? null : _stage(_frame!),
          ),
        ),
      ),
    );
  }

  Widget _stage(CoreFrame frame) {
    final layout = CoreWindowLayout(_side);
    final o = _look.openness;
    final ease = o * o * (3 - 2 * o);
    final shown = ((ease - 0.5) * 2).clamp(0.0, 1.0);
    final canvas = layout.canvasAt(ease);
    final body = _isOpen
        ? kCoreBody
        : Rect.fromCenter(
            center: kCoreHead,
            width: kCoreClosedSize,
            height: kCoreClosedSize,
          );
    final unread = frame.word('unread');
    final pop = frame.notices.where((n) => n.id == _pop).firstOrNull;
    final caption = frame.caption;
    final Widget? card = _menu
        ? CoreMenuCard(items: _menuItems(frame))
        : _open
        ? null
        : pop != null
        ? CoreNoticeCard(
            notice: pop,
            words: frame.word,
            onAct: _do,
            onLater: pop.approve == null
                ? null
                : () => setState(() {
                    _later.add(pop.id);
                    _dropPop();
                    _tell(frame);
                  }),
          )
        : caption != null
        ? CoreCaption(
            text: caption,
            accent: frame.captionFromYou
                ? Colors.white54
                : coreAccentOf(frame.mood),
          )
        : null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            setState(() => _menu ? _menu = false : _setOpen(false)),
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fromRect(
            rect: canvas & kCoreCanvas,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: CorePainter(_look, _sprites, repaint: _repaint),
                ),
              ),
            ),
          ),
          Positioned.fromRect(
            rect: body.shift(canvas),
            child: Semantics(
              button: true,
              label: unread.isEmpty ? frame.label : '${frame.label}. $unread',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => _look.hover = true,
                onExit: (_) => _look.hover = false,
                child: GestureDetector(
                  key: const ValueKey('core.window.body'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _setOpen(!_open)),
                  onSecondaryTap: () => setState(() => _menu = !_menu),
                  onPanStart: (_) {
                    _dragging = true;
                    _invoke(ControlCenterWire.coreDrag, 'start');
                  },
                  onPanUpdate: (_) =>
                      _invoke(ControlCenterWire.coreDrag, 'move'),
                  onPanEnd: (_) => _invoke(ControlCenterWire.coreDrag, 'end'),
                  onPanCancel: () {
                    if (_dragging) _invoke(ControlCenterWire.coreDrag, 'end');
                  },
                ),
              ),
            ),
          ),
          if (shown > 0)
            Positioned.fromRect(
              rect: layout.bar(kCoreBarMax),
              child: Center(
                child: Opacity(
                  opacity: shown,
                  child: CoreBar(
                    key: _barKey,
                    frame: frame,
                    panelOpen: _open,
                    onAct: _do,
                    onClose: () => setState(() => _setOpen(false)),
                  ),
                ),
              ),
            ),
          if (_open && shown > 0)
            Positioned.fromRect(
              rect: layout.panel,
              child: Opacity(
                opacity: shown,
                child: CoreWindowPanel(
                  key: _panelKey,
                  frame: frame,
                  view: _view,
                  quiet: _quiet,
                  field: _field,
                  onView: (v) => setState(() => _view = v),
                  onQuiet: _toggleQuiet,
                  onAct: _do,
                ),
              ),
            ),
          if (card != null)
            Positioned.fromRect(
              rect: layout.panel,
              child: Align(
                // What she says hangs by her head, a card by the brain.
                alignment: _menu || pop != null
                    ? layout.beside
                    : Alignment(layout.beside.x, _side.bottom ? -0.2 : -0.6),
                child: MouseRegion(
                  key: _cardKey,
                  onEnter: (_) => _popHover = true,
                  onExit: (_) => _popHover = false,
                  child: card,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<(String, VoidCallback)> _menuItems(CoreFrame frame) {
    VoidCallback then(VoidCallback run) => () {
      setState(() => _menu = false);
      run();
    };
    return [
      (frame.word('talk'), then(() => _do(ControlAction.coreTalk))),
      (frame.word('chat'), then(() => _do(ControlAction.coreOpenChat))),
      (
        frame.word(frame.ear ? 'earOff' : 'ear'),
        then(() => _do(ControlAction.coreEar, {'on': !frame.ear})),
      ),
      (
        frame.word(_isOpen ? 'close' : 'open'),
        then(() => setState(() => _setOpen(!_isOpen))),
      ),
      (frame.word('stop'), then(() => _do(ControlAction.coreStop))),
    ].where((i) => i.$1.isNotEmpty).toList();
  }
}
