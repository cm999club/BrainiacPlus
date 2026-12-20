// La plancia in modifica (spec 2026-10-26-dashboard-board §5): la barra in
// alto, la cornice di ogni widget (l'intestazione si trascina, l'angolo si
// tira, il menu ⋯ fa lo stesso dalla tastiera), i posti liberi, il catalogo
// e i dialoghi di dimensione e impostazioni.
//
// Le azioni di menu, dialoghi e catalogo scrivono subito; trascinamenti e
// angoli aspettano la scrittura in differita, che l'uscita dalla modifica
// anticipa (`boardControllerProvider`).
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/contrast.dart';
import '../widgets/hud/customize_dashboard_sheet.dart';
import '../widgets/hud/hud_theme.dart';
import 'board_controller.dart';
import 'board_layout.dart';
import 'board_packing.dart';
import 'tile_frame.dart';
import 'tile_registry.dart';

/// Bianco al 60 %: il testo secondario della plancia.
final Color _secondary = Colors.white.withValues(alpha: 0.60);

/// La dimensione in celle più vicina a [width] × [height] px, dentro i
/// limiti di [type] e le [lanes] corsie di adesso, per un widget salvato
/// [current]. Una larghezza scelta con meno di 4 corsie si salva ridotta
/// (spec §5); una che non cambia (l'angolo tirato solo in altezza) o che a
/// queste corsie non si può scegliere (meno del minimo del tipo) resta
/// quella salvata: non è mai una larghezza scelta.
TileSpan snapSpan({
  required double width,
  required double height,
  required double laneWidth,
  required TileType type,
  required int lanes,
  required TileSpan current,
}) {
  final saved = type.clamp(current);
  final w = ((width + kBoardGap) / (laneWidth + kBoardGap)).round();
  final h = ((height + kBoardGap) / (kRowUnit + kBoardGap)).round();
  final keepWidth = lanes < type.minSpan.w || w == math.min(saved.w, lanes);
  return TileSpan(
    keepWidth
        ? saved.w
        : w.clamp(type.minSpan.w, math.min(type.maxSpan.w, lanes)),
    h.clamp(type.minSpan.h, type.maxSpan.h),
  );
}

/// La barra della modifica: cosa si può fare e come uscirne.
class BoardEditBar extends ConsumerWidget {
  const BoardEditBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(boardControllerProvider);
    final controller = ref.read(boardControllerProvider.notifier);
    final isDefault = layout == BoardLayout.defaults(controller.available);

    final hint = Text(
      context.l10n.boardEditHint,
      style: TextStyle(fontSize: 12, height: 1.4, color: _secondary),
    );
    final actions = Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // Ogni modifica scrive subito: «Annulla» è la rete. Togliere un
        // widget o ripristinare la plancia non è più un passo senza ritorno.
        TextButton.icon(
          key: const ValueKey('board.undo'),
          onPressed: controller.canUndo ? controller.undo : null,
          icon: const Icon(AppIcons.undo, size: 16),
          label: Text(context.l10n.boardUndo),
        ),
        TextButton(
          onPressed: () => showTileCatalogue(context),
          child: Text(context.l10n.boardAddWidget),
        ),
        // Il foglio di prima: l'elenco riordinabile, accessibile.
        TextButton(
          onPressed: () => showCustomizeDashboardSheet(context),
          child: Text(context.l10n.boardList),
        ),
        TextButton(
          // reset() scrive subito da sé.
          onPressed: isDefault ? null : controller.reset,
          child: Text(context.l10n.boardReset),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: HudTheme.accent,
            foregroundColor: onColor(HudTheme.accent),
          ),
          onPressed: () =>
              ref.read(boardEditModeProvider.notifier).state = false,
          child: Text(context.l10n.boardDone),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: TileFrame.glassColor,
          borderRadius: BorderRadius.circular(TileFrame.radius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth >= 720
                ? Row(
                    children: [
                      Expanded(child: hint),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      hint,
                      const SizedBox(height: 4),
                      Align(alignment: Alignment.centerRight, child: actions),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Le azioni del menu ⋯ di un widget.
enum _TileAction { before, after, size, settings, remove }

/// La cornice di un widget in modifica, sopra il widget: l'intestazione da
/// trascinare (con il menu ⋯) e l'angolo da tirare.
class TileEditChrome extends ConsumerWidget {
  const TileEditChrome({
    super.key,
    required this.tile,
    required this.type,
    required this.lanes,
    required this.laneWidth,
  });

  static const double headerHeight = 40, cornerSize = 24;

  final BoardTile tile;

  /// Null: un tipo che questa versione non conosce (spec §5 lo conserva).
  /// Si sposta e si toglie, niente altro: dimensione e impostazioni vogliono
  /// il tipo.
  final TileType? type;

  final int lanes;
  final double laneWidth;

  String _label(BuildContext context) =>
      type?.labelIn(context) ?? context.l10n.boardTileUnavailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = this.type;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Il widget sotto resta leggibile ma passa in secondo piano.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: HudTheme.background.withValues(alpha: 0.30),
                  borderRadius: BorderRadius.circular(TileFrame.radius),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.20),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: headerHeight,
              child: _header(context, ref, size),
            ),
            if (type != null)
              Positioned(
                right: 0,
                bottom: 0,
                width: cornerSize,
                height: cornerSize,
                child: _ResizeCorner(
                  key: ValueKey('board.resize.${tile.id}'),
                  size: _savedSize(type),
                  snap: (s) => snapSpan(
                    width: s.width,
                    height: s.height,
                    laneWidth: laneWidth,
                    type: type,
                    lanes: lanes,
                    current: tile.span,
                  ),
                  // In differita, come i trascinamenti.
                  onResize: (span) => ref
                      .read(boardControllerProvider.notifier)
                      .resize(tile.id, span),
                ),
              ),
          ],
        );
      },
    );
  }

  /// La dimensione salvata, disegnata alle corsie di adesso. Non quella a
  /// schermo: con meno di 4 corsie l'ultimo widget di una riga chiusa si
  /// allarga a riempirla, e un angolo tirato solo in altezza salverebbe
  /// quella larghezza mai scelta.
  Size _savedSize(TileType type) {
    final span = type.clamp(tile.span);
    final rect = cellRect(0, 0, math.min(span.w, lanes), span.h, laneWidth);
    return Size(rect.width, rect.height);
  }

  Widget _header(BuildContext context, WidgetRef ref, Size size) {
    final handleWidth = math.max(0.0, size.width - headerHeight);
    final handle = _HeaderLabel(label: _label(context));
    return DecoratedBox(
      // Pieno: il titolo del widget, sotto, non deve trasparire.
      decoration: const BoxDecoration(
        color: HudTheme.panel,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(TileFrame.radius),
        ),
      ),
      child: Row(
        children: [
          // Il ⋯ sta fuori dal trascinabile: col mouse un trascinamento
          // parte dopo 1 px, e un clic appena mosso sul ⋯ diventerebbe uno
          // spostamento.
          Expanded(
            child: Draggable<String>(
              key: ValueKey('board.drag.${tile.id}'),
              data: tile.id,
              hitTestBehavior: HitTestBehavior.opaque,
              feedback: _DragFeedback(
                label: _label(context),
                width: handleWidth,
              ),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: handle,
              ),
            ),
          ),
          SizedBox(
            width: headerHeight,
            height: headerHeight,
            child: PopupMenuButton<_TileAction>(
              key: ValueKey('board.menu.${tile.id}'),
              tooltip: context.l10n.boardTileOptions,
              padding: EdgeInsets.zero,
              icon: Icon(
                AppIcons.moreHorizontal,
                size: 18,
                color: Colors.white.withValues(alpha: 0.75),
              ),
              onSelected: (action) => _run(context, ref, action),
              itemBuilder: (_) => _items(context, ref),
            ),
          ),
        ],
      ),
    );
  }

  List<PopupMenuEntry<_TileAction>> _items(
    BuildContext context,
    WidgetRef ref,
  ) {
    final layout = ref.read(boardControllerProvider);
    final index = layout.indexOf(tile.id);
    final type = this.type;
    return [
      PopupMenuItem(
        value: _TileAction.before,
        enabled: index > 0,
        child: Text(context.l10n.boardMoveBefore),
      ),
      PopupMenuItem(
        value: _TileAction.after,
        enabled: index >= 0 && index < layout.tiles.length - 1,
        child: Text(context.l10n.boardMoveAfter),
      ),
      if (type != null)
        PopupMenuItem(
          value: _TileAction.size,
          child: Text(context.l10n.boardSizeMenu),
        ),
      if (type?.settingsBuilder != null)
        PopupMenuItem(
          value: _TileAction.settings,
          child: Text(context.l10n.boardSettingsMenu),
        ),
      if (type?.removable ?? true)
        PopupMenuItem(
          value: _TileAction.remove,
          child: Text(context.l10n.boardRemove),
        ),
    ];
  }

  /// Ogni azione del menu scrive subito: l'app chiusa appena dopo non la
  /// perde.
  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    _TileAction action,
  ) async {
    final controller = ref.read(boardControllerProvider.notifier);
    switch (action) {
      case _TileAction.before:
        controller.moveBy(tile.id, -1);
      case _TileAction.after:
        controller.moveBy(tile.id, 1);
      case _TileAction.remove:
        controller.remove(tile.id);
        final label = type?.labelIn(context) ?? tile.type;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(context.l10n.boardRemoved(label)),
            action: SnackBarAction(
              label: context.l10n.boardUndo,
              onPressed: () {
                if (controller.mounted) controller.undo();
              },
            ),
          ),
        );
      case _TileAction.size:
        final span = await showTileSizeDialog(
          context,
          type: type!,
          current: tile.span,
          lanes: lanes,
        );
        if (span == null || !controller.mounted) return;
        controller.resize(tile.id, span);
      case _TileAction.settings:
        final config = await showDialog<Map<String, Object?>>(
          context: context,
          builder: (_) => _TileSettingsDialog(type: type!, tile: tile),
        );
        if (config == null || !controller.mounted) return;
        controller.setConfig(tile.id, config);
    }
    unawaited(controller.flush());
  }
}

/// La maniglia dell'intestazione: il segno da afferrare e il nome del tipo.
class _HeaderLabel extends StatelessWidget {
  const _HeaderLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(width: 12),
        Icon(AppIcons.grip, size: 16, color: _secondary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: TileFrame.titleColor,
            ),
          ),
        ),
      ],
    );
  }
}

/// Quello che segue il puntatore mentre si trascina: l'intestazione al 90 %.
class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.label, required this.width});

  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 0.9,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: width,
          height: TileEditChrome.headerHeight,
          decoration: BoxDecoration(
            color: HudTheme.panel,
            borderRadius: BorderRadius.circular(TileFrame.radius),
            border: Border.all(color: HudTheme.violetSoft),
          ),
          child: _HeaderLabel(label: label),
        ),
      ),
    );
  }
}

/// L'angolo che ridimensiona. Il riconoscitore impaziente vince l'arena alla
/// pressione, così lo scroll della plancia non si prende mai un
/// ridimensionamento col dito: un pan di `GestureDetector` perderebbe (36 px
/// di soglia al tocco, contro i 18 dello scroll). Il `Listener` sotto segue
/// il puntatore e, al rilascio, consegna la dimensione a scatti di cella.
class _ResizeCorner extends StatefulWidget {
  const _ResizeCorner({
    super.key,
    required this.size,
    required this.snap,
    required this.onResize,
  });

  /// Da dove parte il puntatore, in px: la dimensione salvata del widget
  /// (`TileEditChrome._savedSize`).
  final Size size;

  final TileSpan Function(Size size) snap;
  final ValueChanged<TileSpan> onResize;

  @override
  State<_ResizeCorner> createState() => _ResizeCornerState();
}

class _ResizeCornerState extends State<_ResizeCorner> {
  /// Il puntatore che tira l'angolo; gli altri si ignorano.
  int? _pointer;

  /// La dimensione che il puntatore chiede; null finché non si muove, così
  /// un clic senza movimento non cambia nulla.
  Size? _size;

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final size = _size ?? widget.size;
    setState(
      () => _size = Size(
        size.width + event.localDelta.dx,
        size.height + event.localDelta.dy,
      ),
    );
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final size = _size;
    _end();
    if (size != null) widget.onResize(widget.snap(size));
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _end();
  }

  void _end() => setState(() {
    _pointer = null;
    _size = null;
  });

  @override
  Widget build(BuildContext context) {
    final size = _size;
    return RawGestureDetector(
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
        onPointerDown: (event) => _pointer ??= event.pointer,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _cancel,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeDownRight,
          child: Semantics(
            label: context.l10n.boardResizeHandle,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: HudTheme.panel.withValues(alpha: 0.94),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(8),
                        bottomRight: Radius.circular(TileFrame.radius),
                      ),
                    ),
                    child: Icon(
                      AppIcons.resize,
                      size: 14,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                ),
                // Mentre si tira, la dimensione che verrà salvata.
                if (size != null)
                  Positioned(
                    right: TileEditChrome.cornerSize + 6,
                    bottom: 2,
                    child: _SpanChip(span: widget.snap(size)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpanChip extends StatelessWidget {
  const _SpanChip({required this.span});

  final TileSpan span;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: HudTheme.background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
      ),
      child: Text(
        '$span',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: TileFrame.titleColor,
        ),
      ),
    );
  }
}

/// Un posto libero della plancia in modifica: apre il catalogo.
class AddTileSlot extends StatelessWidget {
  const AddTileSlot({super.key});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(TileFrame.radius);
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: radius,
        onTap: () => showTileCatalogue(context),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: Center(
            child: Text(
              context.l10n.boardAddShort,
              style: TextStyle(fontSize: 13, color: _secondary),
            ),
          ),
        ),
      ),
    );
  }
}

/// Apre il catalogo «Aggiungi widget».
Future<void> showTileCatalogue(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _TileCatalogue(),
  );
}

/// I tipi che non sono sulla plancia, più quelli a istanze multiple: un
/// tocco ne aggiunge uno in fondo, lo scrive e chiude.
class _TileCatalogue extends ConsumerWidget {
  const _TileCatalogue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(boardControllerProvider);
    final registry = ref.watch(tileRegistryProvider);
    final controller = ref.read(boardControllerProvider.notifier);
    final types = [
      for (final type in registry.types)
        if (type.multiInstance || !layout.tiles.any((t) => t.type == type.id))
          type,
    ];

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          maxWidth: 560,
        ),
        decoration: BoxDecoration(
          color: HudTheme.background.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Row(
                  children: [
                    const Icon(AppIcons.add, color: HudTheme.accent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.l10n.boardAddWidget,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.commonClose,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(AppIcons.close, color: _secondary),
                    ),
                  ],
                ),
              ),
              if (types.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Text(
                    context.l10n.boardAllPlaced,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    children: [
                      for (final type in types)
                        ListTile(
                          key: ValueKey('board.catalogue.${type.id}'),
                          leading: Icon(
                            type.icon,
                            color: Colors.white.withValues(alpha: 0.75),
                          ),
                          title: Text(
                            type.labelIn(context),
                            style: TextStyle(
                              fontSize: 14,
                              color: TileFrame.titleColor,
                            ),
                          ),
                          // Cosa fa, prima di metterlo sulla plancia: il
                          // nome da solo («Core», «Autonomia») non lo dice.
                          subtitle: Text(
                            context.l10n.boardTileAbout(type.id),
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: _secondary,
                            ),
                          ),
                          trailing: Text(
                            '${type.defaultSpan}',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: _secondary,
                            ),
                          ),
                          onTap: () {
                            controller.add(
                              type.id,
                              span: type.defaultSpan,
                              multiInstance: type.multiInstance,
                            );
                            unawaited(controller.flush());
                            Navigator.of(context).pop();
                          },
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chiede la dimensione di un widget di [type], partendo da [current]. Le
/// corsie stanno fra i limiti del tipo e le [lanes] di adesso; con meno
/// corsie di quante il tipo ne voglia, la larghezza non si cambia. Una
/// larghezza che non si cambia (o che si riporta dov'era) resta quella di
/// [current]: solo una scelta si salva ridotta alle corsie (spec §5). Null
/// se si annulla.
Future<TileSpan?> showTileSizeDialog(
  BuildContext context, {
  required TileType type,
  required TileSpan current,
  required int lanes,
}) {
  return showDialog<TileSpan>(
    context: context,
    builder: (_) => _TileSizeDialog(type: type, current: current, lanes: lanes),
  );
}

class _TileSizeDialog extends StatefulWidget {
  const _TileSizeDialog({
    required this.type,
    required this.current,
    required this.lanes,
  });

  final TileType type;
  final TileSpan current;
  final int lanes;

  @override
  State<_TileSizeDialog> createState() => _TileSizeDialogState();
}

class _TileSizeDialogState extends State<_TileSizeDialog> {
  late final int _wMin = math.min(widget.type.minSpan.w, widget.lanes);
  late final int _wMax = math.min(widget.type.maxSpan.w, widget.lanes);
  late final int _hMin = widget.type.minSpan.h;
  late final int _hMax = widget.type.maxSpan.h;

  /// La larghezza che il dialogo mostra all'apertura: [_w] uguale a questa
  /// non è una scelta.
  late final int _wShown = widget.current.w.clamp(_wMin, _wMax);
  late int _w = _wShown;
  late int _h = widget.current.h.clamp(_hMin, _hMax);

  @override
  Widget build(BuildContext context) {
    return _NightDialog(
      title: context.l10n.boardSizeTitle(widget.type.labelIn(context)),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SpanStepper(
              id: 'board.size.w',
              label: 'Larghezza: $_w ${_w == 1 ? 'corsia' : 'corsie'}',
              value: _w,
              min: _wMin,
              max: _wMax,
              enabled: widget.lanes >= widget.type.minSpan.w,
              less: context.l10n.boardFewerLanes,
              more: context.l10n.boardMoreLanes,
              onChanged: (w) => setState(() => _w = w),
            ),
            const SizedBox(height: 8),
            _SpanStepper(
              id: 'board.size.h',
              label: 'Altezza: $_h ${_h == 1 ? 'riga' : 'righe'}',
              value: _h,
              min: _hMin,
              max: _hMax,
              enabled: true,
              less: context.l10n.boardFewerRows,
              more: context.l10n.boardMoreRows,
              onChanged: (h) => setState(() => _h = h),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(
            context,
          ).pop(TileSpan(_w == _wShown ? widget.current.w : _w, _h)),
          child: Text(context.l10n.commonApply),
        ),
      ],
    );
  }
}

/// Il dialogo della plancia: superficie notte con il tema scuro, qualunque
/// sia quello del sistema. Con il tema chiaro i controlli Material (− e +,
/// le caselle delle impostazioni di un widget) prenderebbero l'inchiostro
/// scuro del chiaro sulla notte: 1,46:1 il segno, 1,31:1 il bordo.
class _NightDialog extends StatelessWidget {
  const _NightDialog({
    required this.title,
    required this.content,
    required this.actions,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.darkTheme,
      child: AlertDialog(
        backgroundColor: HudTheme.background,
        title: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: content,
        actions: actions,
      ),
    );
  }
}

/// Un numero di celle: l'etichetta, − e +.
class _SpanStepper extends StatelessWidget {
  const _SpanStepper({
    required this.id,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.less,
    required this.more,
    required this.onChanged,
  });

  final String id, label, less, more;
  final int value, min, max;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: enabled ? TileFrame.titleColor : _secondary,
            ),
          ),
        ),
        IconButton.outlined(
          key: ValueKey('$id.dec'),
          tooltip: less,
          visualDensity: VisualDensity.compact,
          onPressed: enabled && value > min ? () => onChanged(value - 1) : null,
          icon: const Text('−', style: TextStyle(fontSize: 16)),
        ),
        const SizedBox(width: 6),
        IconButton.outlined(
          key: ValueKey('$id.inc'),
          tooltip: more,
          visualDensity: VisualDensity.compact,
          onPressed: enabled && value < max ? () => onChanged(value + 1) : null,
          icon: const Text('+', style: TextStyle(fontSize: 16)),
        ),
      ],
    );
  }
}

/// Le impostazioni di un widget su una bozza: il widget le vede solo con
/// «Applica», che restituisce la config nuova.
class _TileSettingsDialog extends StatefulWidget {
  const _TileSettingsDialog({required this.type, required this.tile});

  final TileType type;
  final BoardTile tile;

  @override
  State<_TileSettingsDialog> createState() => _TileSettingsDialogState();
}

class _TileSettingsDialogState extends State<_TileSettingsDialog> {
  late Map<String, Object?> _config = widget.tile.config;

  @override
  Widget build(BuildContext context) {
    return _NightDialog(
      title: context.l10n.boardSettingsTitle(widget.type.labelIn(context)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: widget.type.settingsBuilder!(
            context,
            widget.tile.copyWith(config: _config),
            (config) => setState(() => _config = config),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          // Una mappa nuova: la config salvata è immutabile.
          onPressed: () => Navigator.of(context).pop({..._config}),
          child: Text(context.l10n.commonApply),
        ),
      ],
    );
  }
}
