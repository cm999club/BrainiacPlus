// «Aggiungi widget» e «Crea pannello» della plancia: la stessa galleria con
// anteprime dal vivo e la stessa scheda di creazione di un progetto.
import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../companion/core_providers.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/projects_provider.dart';
import '../custom_panels/create_panel_dialog.dart';
import '../custom_panels/custom_panel_view.dart' show customPanelIcon;
import '../custom_panels/panel_gallery.dart';
import '../layout/custom_panels.dart';
import '../services/workspace_scanner.dart';
import '../widgets/hud/hud_theme.dart';
import 'board_canvas.dart';
import 'board_controller.dart';
import 'board_layout.dart';
import 'board_packing.dart';
import 'board_shown.dart';
import '../../../core/widgets/bar/rail_frame.dart';
import 'tile_registry.dart';
import 'tiles/custom_panel_tile.dart';

/// Il widget da portare in vista: appena aggiunto, o scelto nella galleria
/// quando sulla plancia c'è già. La griglia ci scorre e lo azzera.
final boardRevealProvider = StateProvider<String?>((ref) => null);

/// Il Core sta sopra la finestra, o fuori sul desktop: sulla plancia il suo
/// widget si fa da parte.
final coreFloatsProvider = Provider<bool>(
  (ref) =>
      ref.watch(coreOutsideProvider) ||
      ref.watch(
        extendedSettingsProvider.select(
          (s) => s.brainiacGuideEnabled && s.coreOverlayEnabled,
        ),
      ),
);

const double _previewLane = 300;

Size _sizeOf(TileSpan span) => Size(
  _previewLane * span.w + kBoardGap * (span.w - 1),
  boardHeightFor(span.h),
);

/// Apre la galleria. Quello che si sceglie va in [at] (un posto libero della
/// plancia larga), altrimenti dove c'è spazio.
Future<void> showTileCatalogue(BuildContext context, {BoardRect? at}) async {
  // Presi prima di aspettare: il posto libero da cui si parte sparisce.
  final container = ProviderScope.containerOf(context, listen: false);
  final page = Navigator.of(context, rootNavigator: true).context;
  final board = container.read(boardControllerProvider);
  final registry = container.read(tileRegistryProvider);
  final floats = BarHost.of(context) || container.read(coreFloatsProvider);
  final t = context.l10n;

  final own = {
    for (final tile in board.tiles)
      if (BoardPanel.of(tile) case final panel?) tile.id: (tile, panel),
  };
  final types = {
    for (final type in widgetTypesOf(registry.types))
      if (type.id != 'core' || !floats) type.id: type,
  };

  final id = await showPanelGallery(
    context,
    title: t.boardAddWidget,
    subtitle: t.boardGallerySubtitle,
    addLabel: t.boardGalleryAdd,
    entries: [
      for (final MapEntry(key: id, value: (_, panel)) in own.entries)
        PanelGalleryEntry(
          id: id,
          icon: customPanelIcon(panel.panel.kind),
          label: panel.panel.title,
          hint: panel.panel.path ?? panel.panel.url ?? p.basename(panel.root),
          color: Color(panel.panel.color),
          section: t.pgSectionYours,
          size: const Size(420, 360),
          open: true,
          // Una seconda pagina web viva sarebbe un secondo processo.
          livePreview:
              panel.panel.kind != CustomPanelKind.web &&
              panel.panel.kind != CustomPanelKind.html,
        ),
      for (final type in types.values)
        PanelGalleryEntry(
          id: type.id,
          icon: type.icon,
          label: type.labelIn(context),
          hint: t.boardTileAbout(type.id),
          color: HudTheme.violetSoft,
          section: t.boardSectionWidgets,
          size: _sizeOf(type.defaultSpan),
          open: board.tiles.any((tile) => tile.type == type.id),
        ),
    ],
    preview: (id) {
      final type = types[id];
      final tile =
          own[id]?.$1 ??
          (type == null
              ? null
              : BoardTile(id: 'preview-$id', type: id, span: type.defaultSpan));
      if (tile == null) return const SizedBox.shrink();
      return Builder(
        builder: (context) =>
            registry.byId(tile.type)?.builder(context, tile) ??
            const SizedBox.shrink(),
      );
    },
  );
  if (id == null) return;
  if (id == kGalleryCreatePanel) {
    if (page.mounted) await createBoardPanel(page, at: at);
    return;
  }
  final here = container.read(boardControllerProvider);
  final type = types[id];
  if (own.containsKey(id) ||
      type == null ||
      (!type.multiInstance && here.tiles.any((tile) => tile.type == id))) {
    // C'è già: portarlo in vista è quello che si cercava.
    container.read(boardRevealProvider.notifier).state = own.containsKey(id)
        ? id
        : here.tiles.where((tile) => tile.type == id).firstOrNull?.id;
    return;
  }
  _place(container, type, at: at, floats: floats);
}

/// Mette un widget di [type] sulla plancia, grande quanto il posto [at] nei
/// limiti del tipo, lo scrive e lo porta in vista.
void _place(
  ProviderContainer container,
  TileType type, {
  required bool floats,
  BoardRect? at,
  Map<String, Object?> config = const {},
}) {
  final controller = container.read(boardControllerProvider.notifier);
  BoardRect? spot;
  if (at != null) {
    final limits = CellLimits.ofSpans(type.minSpan, type.maxSpan);
    // Il posto dopo l'ultima riga è largo quanto la plancia: lì il widget
    // prende la sua misura, in un buco riempie il buco.
    final size = at.w == kCanvasColumns
        ? BoardCanvas.cellsOf(type.defaultSpan)
        : (w: at.w, h: at.h);
    final w = size.w.clamp(limits.minW, limits.maxW);
    spot = BoardRect(
      at.x.clamp(0, kCanvasColumns - w),
      at.y,
      w,
      size.h.clamp(limits.minH, limits.maxH),
    );
  }
  final id = controller.add(
    type.id,
    span: type.defaultSpan,
    multiInstance: type.multiInstance,
    config: config,
    at: spot,
    from: spot == null
        ? null
        : (board) => asShown(
            board,
            container.read(tileRegistryProvider),
            coreFloats: floats,
          ),
  );
  unawaited(controller.flush());
  container.read(boardRevealProvider.notifier).state = id;
}

/// «Crea pannello»: la scheda, con la cartella da cui prendere i file, poi
/// il pannello sulla plancia. Quello «Fatto dall'agente» parte in
/// background, in quella cartella: la pagina compare appena è scritta.
Future<void> createBoardPanel(BuildContext context, {BoardRect? at}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final t = context.l10n;
  final type = container.read(tileRegistryProvider).byId(kCustomTileType);
  if (type == null) return;

  final floats = BarHost.of(context) || container.read(coreFloatsProvider);
  final home = boardPanelsFolder();
  final projects = await container
      .read(workspaceProjectsProvider.future)
      .catchError((_) => const <WorkspaceProject>[]);
  if (!context.mounted) return;
  final made = await showCreatePanelDialog(
    context,
    projectPath: home,
    // Va alla coda in background, non alla chat: la sua modalità non conta.
    agentCanWrite: true,
    sources: [
      PanelSource(path: home, name: t.cpSourceBoard, project: false),
      for (final project in projects)
        PanelSource(path: project.path, name: project.title),
    ],
  );
  if (made == null) return;

  final rel = made.panel.path;
  // La cartella della plancia nasce al primo pannello che ci scrive.
  if (rel != null &&
      p.equals(made.root, home) &&
      ensureBoardPanelsFolder() == null) {
    messenger?.showSnackBar(
      SnackBar(content: Text(t.boardFolderRefused(home))),
    );
    return;
  }
  final first = made.firstContent;
  if (first != null && rel != null) {
    writeFirstPanelContent(made.root, rel, first);
  }
  _place(
    floats: floats,
    container,
    type,
    at: at,
    config: BoardPanel(made.panel, made.root).toConfig(),
  );
  final ask = made.agentRequest;
  if (ask != null) {
    container
        .read(backgroundAgentQueueProvider.notifier)
        .enqueue(ask, projectPath: made.root);
    messenger?.showSnackBar(SnackBar(content: Text(t.boardAgentBuilds)));
  }
}
