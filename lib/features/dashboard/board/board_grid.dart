// La griglia della plancia (spec 2026-10-26-dashboard-board §5): i widget
// della disposizione salvata, impaccati sulle corsie che entrano nella
// larghezza, in uno scroll verticale. In modifica ogni widget porta la sua
// cornice (board_edit.dart) e i posti liberi offrono «+ Aggiungi».
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../widgets/hud/hud_theme.dart';
import 'board_controller.dart';
import 'board_edit.dart';
import 'board_layout.dart';
import 'board_packing.dart';
import 'tile_frame.dart';
import 'tile_registry.dart';

/// I widget della plancia al loro posto.
///
/// Non disegna nulla finché la disposizione salvata non è letta: meglio un
/// istante vuoto che la predefinita che scivola in quella salvata. I widget
/// non si animano mai al caricamento né a un cambio di corsie: scivolano
/// solo in modifica, e mai a movimento ridotto o in risparmio energia.
class BoardGrid extends ConsumerWidget {
  const BoardGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(boardReadyProvider).hasValue) return const SizedBox.shrink();
    final board = ref.watch(boardControllerProvider);
    final registry = ref.watch(tileRegistryProvider);
    final edit = ref.watch(boardEditModeProvider);
    // With the Core in overlay its tile steps aside, except while editing:
    // there every tile keeps its place, so moves and removals stay true.
    final floating = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.brainiacGuideEnabled && s.coreOverlayEnabled,
      ),
    );
    final layout = floating && !edit
        ? withoutCoreTile(board, maxLanesOf: (t) => registry.byId(t)?.maxSpan.w)
        : board;

    // In modifica la plancia vuota è il suo posto «+ Aggiungi».
    if (layout.tiles.isEmpty && !edit) return const _EmptyBoard();

    final reduce =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));
    final duration = edit && !reduce
        ? const Duration(milliseconds: 220)
        : Duration.zero;

    return LayoutBuilder(
      builder: (context, constraints) {
        // `lanesFor` vuole una larghezza finita: in uno spazio senza limiti
        // (o più stretto dei margini) la plancia è una corsia minima.
        final available = constraints.maxWidth - 2 * kBoardSidePadding;
        final width = available.isFinite && available > 0
            ? available
            : kLaneMinWidth;
        final lanes = lanesFor(width);
        final laneWidth = laneWidthFor(width, lanes);
        final packing = packBoard(
          layout.tiles,
          lanes,
          spanOf: (t) =>
              registry.byId(t.type)?.clamp(t.span) ??
              t.span.clampTo(
                min: const TileSpan(1, 1),
                max: const TileSpan(kBoardMaxLanes, kBoardMaxRows),
              ),
        );

        Widget cell(PackedTile placed, int index) {
          final tile = placed.tile;
          final type = registry.byId(tile.type);
          final rect = cellRect(
            placed.lane,
            placed.row,
            placed.w,
            placed.h,
            laneWidth,
          );
          return AnimatedPositioned(
            key: ValueKey('tile.${tile.id}'),
            duration: duration,
            curve: Curves.easeOutCubic,
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: FocusTraversalOrder(
              order: NumericFocusOrder(index.toDouble()),
              child: _BoardCell(
                tile: tile,
                type: type,
                lanes: lanes,
                laneWidth: laneWidth,
                edit: edit,
                // Un rilascio sposta in differita, come gli angoli.
                onDrop: (dragged) => _drop(ref, dragged, tile.id),
                child: RepaintBoundary(
                  child:
                      type?.builder(context, tile) ??
                      UnavailableTile(tile: tile),
                ),
              ),
            ),
          );
        }

        Widget slot(
          BoardHole hole,
          double order, {
          Widget child = const AddTileSlot(),
        }) {
          final rect = cellRect(hole.lane, hole.row, hole.w, hole.h, laneWidth);
          return Positioned(
            key: ValueKey('board.add.${hole.row}.${hole.lane}'),
            left: rect.left,
            top: rect.top,
            width: rect.width,
            height: rect.height,
            child: FocusTraversalOrder(
              order: NumericFocusOrder(order),
              child: child,
            ),
          );
        }

        final tiles = packing.tiles;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SizedBox(
            width: width,
            // In modifica una riga in più: il posto dopo l'ultima riga sta
            // dentro lo Stack e prende i tocchi.
            height: boardHeightFor(edit ? packing.rows + 1 : packing.rows),
            // L'ordine di Tab è l'ordine della lista, come quello a
            // schermo; un buco viene dopo l'ultimo widget della sua riga.
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Stack(
                children: [
                  for (final (index, placed) in tiles.indexed)
                    cell(placed, index),
                  if (edit) ...[
                    for (final hole in packing.holes)
                      slot(
                        hole,
                        tiles.lastIndexWhere((t) => t.row == hole.row) + 0.5,
                      ),
                    // Il posto dopo l'ultima riga prende anche un rilascio:
                    // è l'unico modo di portare un widget in fondo.
                    slot(
                      (lane: 0, row: packing.rows, w: 1, h: 1),
                      tiles.length.toDouble(),
                      child: const _LastPlaceTarget(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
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
    required this.onDrop,
    required this.child,
  });

  final BoardTile tile;
  final TileType? type;
  final int lanes;
  final double laneWidth;
  final bool edit;
  final ValueChanged<String> onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => edit && details.data != tile.id,
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidates, _) => Stack(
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
            ),
          if (candidates.isNotEmpty) const _DropHighlight(),
        ],
      ),
    );
  }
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

/// The board without the Core tile, for when the Core floats over the
/// window: its lanes go to the tile before it (or after it, if it comes
/// first), up to that tile's widest span, so the row keeps no hole.
BoardLayout withoutCoreTile(
  BoardLayout board, {
  required int? Function(String type) maxLanesOf,
}) {
  final tiles = [...board.tiles];
  final i = tiles.indexWhere((t) => t.type == 'core');
  if (i < 0) return board;
  final core = tiles.removeAt(i);
  final j = i > 0 ? i - 1 : (tiles.isEmpty ? -1 : 0);
  if (j >= 0) {
    final t = tiles[j];
    final max = maxLanesOf(t.type) ?? t.span.w;
    final w = (t.span.w + core.span.w).clamp(t.span.w, max);
    tiles[j] = t.copyWith(span: TileSpan(w, t.span.h));
  }
  return BoardLayout(tiles);
}
