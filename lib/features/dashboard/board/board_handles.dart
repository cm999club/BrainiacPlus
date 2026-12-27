// Le maniglie della plancia larga, le stesse in modifica e passandoci sopra:
// la presa per spostare, i lati da tirare, i tasti Alt+frecce. Chi muove i
// widget è la griglia (`board_grid.dart`): qui c'è solo il gesto.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../layout/tiled_panel_area.dart' show PanelEdgePill;
import '../widgets/hud/hud_theme.dart';
import 'board_canvas.dart';

/// Cosa fa la griglia di un gesto su un widget. I punti sono globali.
class CanvasHandles {
  const CanvasHandles({
    required this.begin,
    required this.update,
    required this.end,
    required this.nudge,
  });

  /// Il gesto comincia in [at]: [edges] tirati, o null per spostare.
  final void Function(Offset at, Set<BoardEdge>? edges) begin;
  final ValueChanged<Offset> update;

  /// Finito; [commit] falso: interrotto, tutto torna com'era.
  final void Function({required bool commit}) end;

  /// Un passo da tastiera, in celle: sposta, o con [size] ridimensiona.
  final void Function(int dx, int dy, {required bool size}) nudge;
}

/// Un trascinamento che lo scroll della plancia non si prende mai. Il
/// riconoscitore impaziente vince alla pressione: un pan di
/// `GestureDetector` perderebbe col dito (36 px di soglia al tocco, contro i
/// 18 dello scroll). Un clic senza movimento non comincia niente.
class PointerHandle extends StatefulWidget {
  const PointerHandle({
    super.key,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.child,
  });

  final ValueChanged<Offset> onStart, onMove;
  final void Function({required bool commit}) onEnd;
  final Widget child;

  @override
  State<PointerHandle> createState() => _PointerHandleState();
}

class _PointerHandleState extends State<PointerHandle> {
  int? _pointer;
  Offset _down = Offset.zero;
  bool _moving = false;

  void _up(PointerEvent event, {required bool commit}) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (_moving) widget.onEnd(commit: commit);
    _moving = false;
  }

  @override
  void dispose() {
    // Tolto a metà gesto (la plancia si stringe): il gesto è interrotto, a
    // fine fotogramma perché qui l'albero si sta smontando.
    if (_moving) {
      final end = widget.onEnd;
      WidgetsBinding.instance.addPostFrameCallback((_) => end(commit: false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      EagerGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
    },
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        // Il tasto destro e quello centrale non trascinano.
        if (_pointer != null || event.buttons != kPrimaryButton) return;
        _pointer = event.pointer;
        _down = event.position;
      },
      onPointerMove: (event) {
        if (event.pointer != _pointer) return;
        if (!_moving) {
          _moving = true;
          widget.onStart(_down);
        }
        widget.onMove(event.position);
      },
      onPointerUp: (event) => _up(event, commit: true),
      onPointerCancel: (event) => _up(event, commit: false),
      child: widget.child,
    ),
  );
}

/// Un lato da tirare: il cursore su tutto il lato, la pillola solo mentre il
/// puntatore ci sta sopra o lo tira.
class CanvasEdge extends StatefulWidget {
  const CanvasEdge({
    super.key,
    required this.id,
    required this.edge,
    required this.handles,
  });

  final String id;
  final BoardEdge edge;
  final CanvasHandles handles;

  /// Quanto è larga la striscia, dentro il widget.
  static const double thickness = 10;

  @override
  State<CanvasEdge> createState() => _CanvasEdgeState();
}

class _CanvasEdgeState extends State<CanvasEdge> {
  bool _hover = false, _active = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.edge;
    final vertical = e == BoardEdge.left || e == BoardEdge.right;
    return Positioned(
      left: e == BoardEdge.left ? 0 : (vertical ? null : 28),
      right: e == BoardEdge.right ? 0 : (vertical ? null : 28),
      top: e == BoardEdge.top ? 0 : (vertical ? 28 : null),
      bottom: e == BoardEdge.bottom ? 0 : (vertical ? 28 : null),
      width: vertical ? CanvasEdge.thickness : null,
      height: vertical ? null : CanvasEdge.thickness,
      child: MouseRegion(
        cursor: vertical
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: PointerHandle(
          key: ValueKey('board.edge.${widget.id}.${e.name}'),
          onStart: (at) {
            setState(() => _active = true);
            widget.handles.begin(at, {e});
          },
          onMove: widget.handles.update,
          onEnd: ({required commit}) {
            if (mounted) setState(() => _active = false);
            widget.handles.end(commit: commit);
          },
          child: Center(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: _hover || _active ? 1 : 0,
              child: PanelEdgePill(vertical: vertical),
            ),
          ),
        ),
      ),
    );
  }
}

/// La presa con i tasti: Alt+frecce sposta, Alt+Maiusc+frecce ridimensiona.
class CanvasGrip extends StatefulWidget {
  const CanvasGrip({super.key, required this.handles, required this.child});

  final CanvasHandles handles;
  final Widget child;

  @override
  State<CanvasGrip> createState() => _CanvasGripState();
}

class _CanvasGripState extends State<CanvasGrip> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is KeyUpEvent || !keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;
    widget.handles.nudge(step.$1, step.$2, size: keys.isShiftPressed);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: _onKey,
    onFocusChange: (on) => setState(() => _focused = on),
    child: Semantics(
      label: context.l10n.boardMoveHandle,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _focused ? HudTheme.accentGlow : Colors.transparent,
            width: 2,
          ),
        ),
        child: widget.child,
      ),
    ),
  );
}

/// Fuori dalla modifica: la presa, il menu e i lati, solo mentre il
/// puntatore è sul widget. Non si ferma il Tab e chi legge lo schermo non li
/// trova: per loro c'è la modifica.
class HoverHandles extends StatefulWidget {
  const HoverHandles({
    super.key,
    required this.id,
    required this.handles,
    required this.resizable,
    required this.busy,
    required this.onMenu,
  });

  final String id;
  final CanvasHandles handles;
  final bool resizable;

  /// Questo widget è sotto un gesto: le maniglie restano anche se il
  /// puntatore è uscito.
  final bool busy;

  /// Apre il menu ⋯ sotto il rettangolo dato (globale).
  final ValueChanged<Rect> onMenu;

  @override
  State<HoverHandles> createState() => _HoverHandlesState();
}

class _HoverHandlesState extends State<HoverHandles> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final shown = _hover || widget.busy;
    return MouseRegion(
      // I pulsanti del widget sotto restano suoi.
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: !shown
          ? const SizedBox.expand()
          : ExcludeSemantics(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (widget.resizable)
                    for (final edge in BoardEdge.values)
                      CanvasEdge(
                        id: widget.id,
                        edge: edge,
                        handles: widget.handles,
                      ),
                  Positioned(
                    top: 3,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PointerHandle(
                            key: ValueKey('board.grip.${widget.id}'),
                            onStart: (at) => widget.handles.begin(at, null),
                            onMove: widget.handles.update,
                            onEnd: widget.handles.end,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: _Pill(
                                lit: widget.busy,
                                child: const SizedBox(
                                  width: 24,
                                  height: 4,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: HudTheme.accentGlow,
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Builder(
                            builder: (context) => GestureDetector(
                              key: ValueKey('board.more.${widget.id}'),
                              onTap: () {
                                final box =
                                    context.findRenderObject()! as RenderBox;
                                widget.onMenu(
                                  box.localToGlobal(Offset.zero) & box.size,
                                );
                              },
                              child: const MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: _Pill(
                                  child: Icon(
                                    AppIcons.moreHorizontal,
                                    size: 13,
                                    color: HudTheme.accentGlow,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child, this.lit = false});

  final Widget child;
  final bool lit;

  @override
  Widget build(BuildContext context) => Container(
    height: 18,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: lit
          ? Color.alphaBlend(
              HudTheme.accentGlow.withValues(alpha: 0.25),
              HudTheme.panel,
            )
          : HudTheme.panel.withValues(alpha: 0.95),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: HudTheme.accentGlow.withValues(alpha: 0.6)),
    ),
    child: child,
  );
}
