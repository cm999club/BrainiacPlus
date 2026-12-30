// La griglia della plancia (spec 2026-10-26-dashboard-board §5): i widget
// della disposizione salvata, impaccati sulle corsie che entrano nella
// larghezza, in uno scroll verticale. In modifica ogni widget porta la sua
// cornice (board_edit.dart) e i posti liberi offrono «+ Aggiungi».
import 'dart:async';
import 'dart:math';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/bar/core_elsewhere.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../widgets/hud/hud_theme.dart';
import 'board_canvas.dart';
import 'board_controller.dart';
import 'board_edit.dart';
import 'board_gallery.dart';
import 'board_handles.dart';
import 'board_layout.dart';
import 'board_packing.dart';
import 'board_shown.dart';
import 'tile_frame.dart';
import 'tile_registry.dart';

/// I widget della plancia al loro posto.
///
/// Non disegna nulla finché la disposizione salvata non è letta: meglio un
/// istante vuoto che la predefinita che scivola in quella salvata. I widget
/// non si animano mai al caricamento né a un cambio di corsie: scivolano
/// solo in modifica e sotto un gesto, e mai a movimento ridotto o in
/// risparmio energia.
///
/// Con 4 corsie la plancia è larga: ogni widget sta dove la persona l'ha
/// messo (`BoardCanvas`), si sposta e si tira dai lati anche fuori dalla
/// modifica. Con meno corsie i widget si impaccano in ordine.
class BoardGrid extends ConsumerStatefulWidget {
  const BoardGrid({super.key});

  @override
  ConsumerState<BoardGrid> createState() => _BoardGridState();
}

/// Un gesto in corso su un widget della plancia larga.
class _Gesture {
  _Gesture({
    required this.id,
    required this.edges,
    required this.start,
    required this.grab,
    required this.pointer,
  }) : preview = start;

  final String id;

  /// I lati tirati; null per uno spostamento.
  final Set<BoardEdge>? edges;

  /// La plancia di quando è cominciato: ogni passo si calcola da qui.
  final BoardCanvas start;

  /// Il punto preso, nelle coordinate della plancia.
  final Offset grab;

  /// Il puntatore adesso, globale.
  Offset pointer;

  /// Come sarebbe la plancia rilasciando adesso.
  BoardCanvas preview;

  bool get moves => edges == null;
}

class _BoardGridState extends ConsumerState<BoardGrid>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  final _content = GlobalKey();

  _Gesture? _gesture;

  /// Di quanto il widget trascinato sta fuori dal suo posto. Un notifier: a
  /// ogni passo del puntatore si ridisegna solo lui, non la plancia.
  final _offset = ValueNotifier<Offset>(Offset.zero);

  /// Il widget che dopo il rilascio scivola al suo posto.
  late final AnimationController _landing;
  String? _landingId;
  Offset _landingFrom = Offset.zero;

  /// Scorre la plancia finché il puntatore sta vicino a un bordo.
  Timer? _autoScroll;

  /// Dopo un gesto i vicini finiscono di scivolare.
  Timer? _settling;

  /// L'ultimo widget portato in vista, e quante volte: gli si accende il
  /// bordo una volta sola.
  String? _revealed;
  int _reveals = 0;

  /// I rettangoli disegnati, e la larghezza della plancia.
  Map<String, Rect> _rects = const {};
  double _width = 0;
  BoardCanvas? _canvas;

  @override
  void initState() {
    super.initState();
    _landing =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 180),
        )..addListener(() {
          _offset.value =
              _landingFrom *
              (1 - Curves.easeOutCubic.transform(_landing.value));
        });
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _settling?.cancel();
    _landing.dispose();
    _offset.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _still =>
      MediaQuery.disableAnimationsOf(context) ||
      ref.read(extendedSettingsProvider).powerSaveEnabled;

  Offset _toContent(Offset global) {
    final box = _content.currentContext?.findRenderObject();
    return box is RenderBox ? box.globalToLocal(global) : global;
  }

  CellLimits _limitsOf(String id) {
    final registry = ref.read(tileRegistryProvider);
    final tile = ref.read(boardControllerProvider).byId(id);
    final type = tile == null ? null : registry.byId(tile.type);
    return type == null
        ? CellLimits.any
        : CellLimits.ofSpans(type.minSpan, type.maxSpan);
  }

  void _begin(String id, Offset at, Set<BoardEdge>? edges) {
    final canvas = _canvas;
    if (_gesture != null || canvas == null || !canvas.rects.containsKey(id)) {
      return;
    }
    _landing.stop();
    _landingId = null;
    _offset.value = Offset.zero;
    _settling?.cancel();
    setState(
      () => _gesture = _Gesture(
        id: id,
        edges: edges,
        start: canvas,
        grab: _toContent(at),
        pointer: at,
      ),
    );
  }

  void _update(Offset pointer) {
    final g = _gesture;
    if (g == null) return;
    g.pointer = pointer;
    _follow(g);
    _scrollNearEdges();
  }

  void _follow(_Gesture g) {
    final delta = _toContent(g.pointer) - g.grab;
    final dx = (delta.dx / cellColumnFor(_width)).round();
    final dy = (delta.dy / kCellRow).round();
    final from = g.start.rects[g.id]!;
    final edges = g.edges;
    final next = edges == null
        ? g.start.moved(g.id, from.x + dx, from.y + dy)
        : g.start.resized(g.id, edges, dx, dy, limitsOf: _limitsOf);
    if (g.moves) _offset.value = delta;
    if (next != g.preview) setState(() => g.preview = next);
  }

  /// Vicino al bordo alto o basso la plancia scorre, tanto più in fretta
  /// quanto più il puntatore è in fuori.
  void _scrollNearEdges() {
    final speed = _edgeSpeed();
    if (speed == 0) {
      _autoScroll?.cancel();
      _autoScroll = null;
      return;
    }
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final g = _gesture;
      final speed = _edgeSpeed();
      if (g == null || speed == 0 || !_scroll.hasClients) return;
      final position = _scroll.position;
      final to = (position.pixels + speed).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (to == position.pixels) return;
      _scroll.jumpTo(to);
      _follow(g);
    });
  }

  double _edgeSpeed() {
    const zone = 56.0;
    final box = context.findRenderObject();
    final g = _gesture;
    if (g == null || box is! RenderBox) return 0;
    final y = box.globalToLocal(g.pointer).dy;
    final over = y < zone
        ? y - zone
        : (y > box.size.height - zone ? y - box.size.height + zone : 0.0);
    return (over / zone).clamp(-1.0, 1.0) * 14;
  }

  void _end({required bool commit}) {
    final g = _gesture;
    if (g == null || !mounted) return;
    _autoScroll?.cancel();
    _autoScroll = null;
    final landed = commit ? g.preview : g.start;
    final from = _px(g.start.rects[g.id]!).topLeft + _offset.value;
    setState(() => _gesture = null);
    if (commit && g.preview != g.start) _commit(g.preview);
    if (g.moves) {
      _landingFrom = from - _px(landed.rects[g.id]!).topLeft;
      if (_still) {
        _offset.value = Offset.zero;
      } else {
        _landingId = g.id;
        _offset.value = _landingFrom;
        unawaited(_landing.forward(from: 0));
      }
    }
    _settle();
  }

  void _settle() {
    _settling?.cancel();
    _settling = Timer(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _landingId = null);
    });
  }

  void _nudge(String id, int dx, int dy, {required bool size}) {
    final canvas = _canvas;
    if (canvas == null) return;
    final next = size
        ? canvas.resized(
            id,
            {BoardEdge.right, BoardEdge.bottom},
            dx,
            dy,
            limitsOf: _limitsOf,
          )
        : canvas.nudged(id, dx, dy);
    if (next == canvas) return;
    _commit(next);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(id));
  }

  /// Scrive [canvas] sulla plancia.
  void _commit(BoardCanvas canvas) {
    final registry = ref.read(tileRegistryProvider);
    final controller = ref.read(boardControllerProvider.notifier);
    controller.apply((board) => arranged(board, canvas, registry));
    // In modifica scrive «Fine»; fuori non c'è un'uscita che lo faccia.
    if (!ref.read(boardEditModeProvider)) unawaited(controller.flush());
  }

  Rect _px(BoardRect r) {
    final px = canvasRectPx(r, _width);
    return Rect.fromLTWH(px.left, px.top, px.width, px.height);
  }

  void _reveal(String id) {
    ref.read(boardRevealProvider.notifier).state = null;
    if (!_rects.containsKey(id)) return;
    setState(() {
      _revealed = id;
      _reveals++;
    });
    _scrollTo(id);
  }

  /// Porta [id] in vista, se non c'è già.
  void _scrollTo(String id) {
    final rect = _rects[id];
    if (!mounted || rect == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    final view = position.viewportDimension;
    if (rect.top >= position.pixels &&
        rect.bottom <= position.pixels + view - 24) {
      return;
    }
    final to =
        (rect.height > view - 48 ? rect.top - 8 : rect.center.dy - view / 2)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (_still) {
      _scroll.jumpTo(to);
    } else {
      unawaited(
        _scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  Future<void> _menu(BoardTile tile, TileType? type, Rect under) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final menu = TileMenu(tile: tile, type: type, lanes: kBoardMaxLanes);
    final action = await showMenu<TileAction>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(
          overlay.globalToLocal(under.topLeft),
          overlay.globalToLocal(under.bottomRight),
        ),
        Offset.zero & overlay.size,
      ),
      items: menu.items(context, ref),
    );
    if (action != null && mounted) await menu.run(context, ref, action);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(boardReadyProvider).hasValue) return const SizedBox.shrink();
    final board = ref.watch(boardControllerProvider);
    final registry = ref.watch(tileRegistryProvider);
    final edit = ref.watch(boardEditModeProvider);
    final floats = coreElsewhere(context, ref) || ref.watch(coreFloatsProvider);
    // Il widget nuovo è sulla plancia solo dal prossimo fotogramma.
    if (ref.watch(boardRevealProvider) case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(boardRevealProvider) == id) _reveal(id);
      });
    }

    // In modifica la plancia vuota è il suo posto «+ Aggiungi».
    if (board.tiles.isEmpty && !edit) return const _EmptyBoard();

    final still =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));

    return LayoutBuilder(
      builder: (context, constraints) {
        // `lanesFor` vuole una larghezza finita: in uno spazio senza limiti
        // (o più stretto dei margini) la plancia è una corsia minima.
        final available = constraints.maxWidth - 2 * kBoardSidePadding;
        final width = available.isFinite && available > 0
            ? available
            : kLaneMinWidth;
        final lanes = lanesFor(width);
        final wide = lanes == kBoardMaxLanes;
        // With the Core in overlay its tile steps aside. On the narrow board
        // it comes back while editing: there order is what one edits, and
        // moves and removals stay true.
        final layout = floats && (wide || !edit)
            ? withoutCoreTile(
                board,
                maxLanesOf: (t) => registry.byId(t)?.maxSpan.w,
              )
            : board;
        if (layout.tiles.isEmpty && !edit) return const _EmptyBoard();

        final resized = _width != 0 && width != _width;
        _width = width;
        final view = wide
            ? _wide(layout, registry, edit: edit)
            : _narrow(layout, registry, width, lanes, edit: edit);
        _rects = {for (final p in view.tiles) p.tile.id: p.rect};

        final g = _gesture;
        final slides =
            !still &&
            !resized &&
            (edit || g != null || (_settling?.isActive ?? false));

        Widget cell(_Placed placed, int index) {
          final tile = placed.tile;
          final type = registry.byId(tile.type);
          final held = g?.id == tile.id;
          final lifted = held && g!.moves;
          return AnimatedPositioned(
            key: ValueKey('tile.${tile.id}'),
            // Chi segue il puntatore non scivola: ci sta sotto.
            duration: !slides || lifted || _landingId == tile.id
                ? Duration.zero
                : Duration(milliseconds: held ? 80 : 220),
            curve: Curves.easeOutCubic,
            left: placed.rect.left,
            top: placed.rect.top,
            width: placed.rect.width,
            height: placed.rect.height,
            child: FocusTraversalOrder(
              order: NumericFocusOrder(index.toDouble()),
              child: ValueListenableBuilder<Offset>(
                valueListenable: lifted || _landingId == tile.id
                    ? _offset
                    : _atRest,
                builder: (_, offset, child) =>
                    Transform.translate(offset: offset, child: child),
                child: _BoardCell(
                  tile: tile,
                  type: type,
                  lanes: lanes,
                  laneWidth: laneWidthFor(width, lanes),
                  edit: edit,
                  lifted: lifted,
                  size: held && !lifted ? placed.rect.size : null,
                  reveal: _revealed == tile.id ? _reveals : 0,
                  handles: wide
                      ? CanvasHandles(
                          begin: (at, edges) => _begin(tile.id, at, edges),
                          update: _update,
                          end: _end,
                          nudge: (dx, dy, {required size}) =>
                              _nudge(tile.id, dx, dy, size: size),
                        )
                      : null,
                  busy: held,
                  onMenu: (under) => unawaited(_menu(tile, type, under)),
                  // Un rilascio sposta in differita, come gli angoli.
                  onDrop: (dragged) => _drop(ref, dragged, tile.id),
                  child: RepaintBoundary(
                    child:
                        type?.builder(context, tile) ??
                        UnavailableTile(tile: tile),
                  ),
                ),
              ),
            ),
          );
        }

        final cells = [
          for (final (index, placed) in view.tiles.indexed)
            (id: placed.tile.id, child: cell(placed, index)),
        ];
        final landing = g != null && g.moves ? g.preview.rects[g.id] : null;
        return SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SizedBox(
            key: _content,
            width: width,
            height: view.height,
            // L'ordine di Tab è l'ordine a schermo; un buco viene dopo
            // l'ultimo widget della sua riga.
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (landing != null)
                    AnimatedPositioned.fromRect(
                      key: const ValueKey('board.landing'),
                      duration: still
                          ? Duration.zero
                          : const Duration(milliseconds: 120),
                      rect: _px(landing),
                      child: const _LandingSpot(),
                    ),
                  for (final c in cells)
                    if (c.id != g?.id) c.child,
                  for (final slot in view.slots)
                    Positioned.fromRect(
                      key: ValueKey('board.add.${slot.name}'),
                      rect: slot.rect,
                      child: FocusTraversalOrder(
                        order: NumericFocusOrder(slot.order),
                        child: slot.child,
                      ),
                    ),
                  // Quello preso sta sopra tutti.
                  for (final c in cells)
                    if (c.id == g?.id) c.child,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static final _atRest = ValueNotifier<Offset>(Offset.zero);

  /// La plancia larga: ognuno al suo posto, o dove lo porta il gesto.
  _BoardView _wide(
    BoardLayout layout,
    TileRegistry registry, {
    required bool edit,
  }) {
    final canvas = BoardCanvas.of(layout.tiles, spanOf: registry.spanOf);
    _canvas = canvas;
    var g = _gesture;
    // La plancia è cambiata sotto il gesto (un widget tolto altrove): il
    // gesto non vale più.
    if (g != null && g.start != canvas) g = _gesture = null;
    final shown = g?.preview ?? canvas;
    final tiles = [
      for (final id in shown.readingOrder)
        if (layout.byId(id) case final tile?)
          (
            tile: tile,
            // Chi è preso resta dov'era: a portarlo in giro è il puntatore.
            rect: _px(
              (g != null && g.moves && g.id == id ? g.start : shown).rects[id]!,
            ),
          ),
    ];
    final rows = shown.rows;
    final last = BoardRect(0, rows, kCanvasColumns, 6);
    final slots = [
      if (edit && g == null) ...[
        for (final hole in shown.holes())
          (
            name: '${hole.y}.${hole.x}',
            rect: _px(hole),
            order:
                tiles.lastIndexWhere((t) => t.rect.top <= _px(hole).top) + 0.5,
            child: AddTileSlot(at: hole),
          ),
        (
          name: '$rows.0',
          rect: _px(last),
          order: tiles.length.toDouble(),
          child: AddTileSlot(at: last),
        ),
      ],
    ];
    // Sotto un gesto c'è sempre spazio per portare un widget in fondo.
    final deep = g != null
        ? max(g.start.rows, rows) + 3 * kCellsPerRow
        : (edit ? last.bottom : rows);
    return (
      tiles: tiles,
      slots: slots,
      height: max(0.0, deep * kCellRow - kBoardGap),
    );
  }

  /// Con meno di 4 corsie: i widget impaccati in ordine.
  _BoardView _narrow(
    BoardLayout layout,
    TileRegistry registry,
    double width,
    int lanes, {
    required bool edit,
  }) {
    _canvas = null;
    _gesture = null;
    final laneWidth = laneWidthFor(width, lanes);
    final packing = packBoard(layout.tiles, lanes, spanOf: registry.spanOf);
    Rect at(int lane, int row, int w, int h) {
      final r = cellRect(lane, row, w, h, laneWidth);
      return Rect.fromLTWH(r.left, r.top, r.width, r.height);
    }

    return (
      tiles: [
        for (final p in packing.tiles)
          (tile: p.tile, rect: at(p.lane, p.row, p.w, p.h)),
      ],
      slots: [
        if (edit) ...[
          for (final hole in packing.holes)
            (
              name: '${hole.row}.${hole.lane}',
              rect: at(hole.lane, hole.row, hole.w, hole.h),
              order:
                  packing.tiles.lastIndexWhere((t) => t.row == hole.row) + 0.5,
              child: const AddTileSlot(),
            ),
          // Il posto dopo l'ultima riga prende anche un rilascio: è l'unico
          // modo di portare un widget in fondo.
          (
            name: '${packing.rows}.0',
            rect: at(0, packing.rows, 1, 1),
            order: packing.tiles.length.toDouble(),
            child: const _LastPlaceTarget(),
          ),
        ],
      ],
      // In modifica una riga in più: il posto dopo l'ultima riga sta dentro
      // lo Stack e prende i tocchi.
      height: boardHeightFor(edit ? packing.rows + 1 : packing.rows),
    );
  }
}

typedef _Placed = ({BoardTile tile, Rect rect});
typedef _BoardView = ({
  List<_Placed> tiles,
  List<({String name, Rect rect, double order, Widget child})> slots,
  double height,
});

/// Dove il widget trascinato arriva rilasciandolo adesso.
class _LandingSpot extends StatelessWidget {
  const _LandingSpot();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: HudTheme.accentGlow.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(TileFrame.radius),
      border: Border.all(
        color: HudTheme.accentGlow.withValues(alpha: 0.8),
        width: 1.5,
      ),
    ),
  );
}

/// Il rilascio di [dragged] sul widget [targetId]: prende il suo posto, in
/// tutte e due le direzioni, come in una lista riordinabile. Il bersaglio
/// evidenziato è dove il widget arriva: avanti il bersaglio scala indietro
/// di uno (il widget gli va dopo), indietro scala avanti (gli va prima).
void _drop(WidgetRef ref, String dragged, String targetId) {
  final board = ref.read(boardControllerProvider);
  final from = board.indexOf(dragged);
  final to = board.indexOf(targetId);
  if (from < 0 || to < 0 || from == to) return;
  ref.read(boardControllerProvider.notifier).move(from, to);
}

/// Il posto «+ Aggiungi» dopo l'ultima riga, che è anche il bersaglio per
/// l'ultimo posto: un rilascio porta lì il widget trascinato, in differita
/// come gli altri. L'ultimo widget non ha dove andare: niente evidenza.
class _LastPlaceTarget extends ConsumerWidget {
  const _LastPlaceTarget();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    int? fromOf(String id) {
      final board = ref.read(boardControllerProvider);
      final from = board.indexOf(id);
      return from >= 0 && from < board.tiles.length - 1 ? from : null;
    }

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => fromOf(details.data) != null,
      onAcceptWithDetails: (details) {
        final from = fromOf(details.data);
        if (from == null) return;
        ref
            .read(boardControllerProvider.notifier)
            .move(from, ref.read(boardControllerProvider).tiles.length - 1);
      },
      builder: (context, candidates, _) => Stack(
        fit: StackFit.expand,
        children: [
          const AddTileSlot(),
          if (candidates.isNotEmpty) const _DropHighlight(),
        ],
      ),
    );
  }
}

/// Il bordo che dice «qui si rilascia».
class _DropHighlight extends StatelessWidget {
  const _DropHighlight();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(TileFrame.radius),
          border: Border.all(color: HudTheme.violetSoft, width: 2),
        ),
      ),
    );
  }
}

/// Un widget della plancia. La forma è la stessa dentro e fuori dalla
/// modifica, così entrarci e uscirne non smonta i widget né ne perde lo
/// stato (lo scroll dei Progetti, il respiro del Core): cambiano solo il
/// bersaglio del rilascio, i blocchi e la cornice.
class _BoardCell extends StatelessWidget {
  const _BoardCell({
    required this.tile,
    required this.type,
    required this.lanes,
    required this.laneWidth,
    required this.edit,
    required this.lifted,
    required this.size,
    required this.reveal,
    required this.handles,
    required this.busy,
    required this.onMenu,
    required this.onDrop,
    required this.child,
  });

  final BoardTile tile;
  final TileType? type;
  final int lanes;
  final double laneWidth;
  final bool edit;

  /// Preso e portato dal puntatore: sta sopra gli altri, con la sua ombra.
  final bool lifted;

  /// La misura da dire mentre si tira un lato; null altrimenti.
  final Size? size;

  /// Quante volte è stato portato in vista: a ogni volta il bordo si accende.
  final int reveal;

  /// I gesti della plancia larga; null con meno di 4 corsie.
  final CanvasHandles? handles;
  final bool busy;
  final ValueChanged<Rect> onMenu;
  final ValueChanged<String> onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => edit && details.data != tile.id,
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidates, _) => DecoratedBox(
        decoration: BoxDecoration(
          // In mano è pieno: sotto passano le parole degli altri.
          color: lifted ? HudTheme.panel : null,
          borderRadius: BorderRadius.circular(TileFrame.radius),
          boxShadow: [
            if (lifted)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 30,
                offset: const Offset(0, 14),
              ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          // La luce di un widget esce dal suo bordo: niente ritaglio.
          clipBehavior: Clip.none,
          children: [
            // In modifica il widget non prende né il puntatore né la
            // tastiera: IgnorePointer ferma solo il primo, e Tab e Invio
            // arriverebbero ai suoi bottoni.
            ExcludeFocus(
              excluding: edit,
              child: IgnorePointer(ignoring: edit, child: child),
            ),
            if (edit)
              TileEditChrome(
                tile: tile,
                type: type,
                lanes: lanes,
                laneWidth: laneWidth,
                handles: handles,
              )
            else if (handles case final handles?)
              HoverHandles(
                id: tile.id,
                handles: handles,
                resizable: type != null,
                busy: busy,
                onMenu: onMenu,
              ),
            if (candidates.isNotEmpty || busy) const _DropHighlight(),
            if (size case final size?) _SizeChip(size),
            if (reveal > 0) _RevealGlow(key: ValueKey(reveal)),
          ],
        ),
      ),
    );
  }
}

/// La misura mentre si tira un lato.
class _SizeChip extends StatelessWidget {
  const _SizeChip(this.size);

  final Size size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HudTheme.accentGlow.withValues(alpha: 0.6)),
        ),
        child: Text(
          '${size.width.round()} × ${size.height.round()}',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
    ),
  );
}

/// Il bordo che si accende e si spegne una volta: «è qui».
class _RevealGlow extends StatelessWidget {
  const _RevealGlow({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 1400),
      curve: Curves.easeInQuad,
      builder: (_, t, _) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(TileFrame.radius),
          border: Border.all(
            color: HudTheme.accentGlow.withValues(alpha: t),
            width: 2,
          ),
        ),
      ),
    ),
  );
}

/// Una plancia senza widget dice come rimetterne: il bottone apre la
/// modifica e il catalogo.
class _EmptyBoard extends ConsumerWidget {
  const _EmptyBoard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.l10n.boardEmpty,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () {
                ref.read(boardEditModeProvider.notifier).state = true;
                // Subito, prima che la plancia in modifica prenda il posto
                // di questo invito: il catalogo si apre da questo context.
                showTileCatalogue(context);
              },
              child: Text(context.l10n.boardCustomize),
            ),
          ],
        ),
      ),
    );
  }
}
