import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../data/rooms_index.dart';
import '../providers/room_look_provider.dart';
import '../providers/rooms_provider.dart';
import '../providers/workspace_scene_provider.dart';
import '../render/room_camera.dart';
import '../render/room_look.dart';
import '../render/room_painter.dart';
import '../render/room_quality.dart';
import '../render/scene_painter.dart';
import '../scene/components.dart' show Workstation;
import '../scene/entity.dart';

/// «Tutte le stanze»: ogni stanza della persona in una card, disegnata
/// com'è adesso (arredi, agenti, aspetto e sfondo suoi), tutte insieme.
/// Un clic su una card ci entra. Sta sopra la stanza e ne ferma i gesti
/// finché è aperta (Esc la chiude: lo sente lo schermo).
class RoomsOverview extends ConsumerWidget {
  /// Entrare nella stanza con questo id (anche quella in cui si è già:
  /// chiude e basta).
  final ValueChanged<String> onOpen;
  final VoidCallback onClose;

  const RoomsOverview({super.key, required this.onOpen, required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rooms = ref.watch(roomsProvider);
    final list = rooms.index.rooms;
    return FocusTraversalGroup(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        scopesRoute: true,
        label: l10n.w3RoomsAll,
        child: ColoredBox(
          key: const ValueKey('workspace3d.overview'),
          color: HudTheme.panel.withValues(alpha: 0.98),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        AppIcons.home,
                        size: 18,
                        color: HudTheme.violetSoft,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            l10n.w3RoomsAllCount(list.length),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: const ValueKey('workspace3d.overview.close'),
                        onPressed: onClose,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(AppIcons.close, size: 16),
                        label: Text(l10n.w3RoomsAllClose),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final columns = overviewColumns(
                          list.length,
                          box.maxWidth,
                          box.maxHeight,
                        );
                        return GridView.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisSpacing: _kCardGap,
                                crossAxisSpacing: _kCardGap,
                                childAspectRatio: _kCardAspect,
                              ),
                          itemCount: list.length,
                          itemBuilder: (context, i) => _RoomCard(
                            room: list[i],
                            current: list[i].id == rooms.current.id,
                            onOpen: () => onOpen(list[i].id),
                          ),
                        );
                      },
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

const double _kCardAspect = 1.42;
const double _kCardGap = 14;

/// Quante card per riga: più grandi che si può con tutte le stanze sullo
/// schermo; se non ci stanno (card sotto i 240 px), quante ne entrano in
/// larghezza, e si scorre.
@visibleForTesting
int overviewColumns(int rooms, double width, double height) {
  if (rooms <= 0 || width <= 0) return 1;
  double side(int columns) => (width - _kCardGap * (columns - 1)) / columns;
  for (var columns = 1; columns <= 6; columns++) {
    final w = side(columns);
    if (w < 240) break;
    final rows = (rooms / columns).ceil();
    final tall = rows * w / _kCardAspect + _kCardGap * (rows - 1);
    if (tall <= height) return columns;
  }
  return (width / 280).floor().clamp(1, 6);
}

class _RoomCard extends ConsumerWidget {
  final RoomInfo room;
  final bool current;
  final VoidCallback onOpen;

  const _RoomCard({
    required this.room,
    required this.current,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Quella in cui si è la disegna la stanza viva, modifiche non ancora
    // salvate comprese; le altre si leggono dal disco.
    final view = current
        ? ref.watch(workspaceSceneProvider)
        : ref.watch(roomPreviewProvider(room.id));
    final look =
        kRoomLooks[room.look ?? ref.watch(legacyRoomLookProvider)] ??
        kPlanciaLook;
    final picture = switch (room.background) {
      final name? => ref.watch(roomPictureProvider(name)).value,
      null => null,
    };
    final name = room.name.isEmpty ? l10n.w3RoomMain : room.name;
    final agents = view.drawable
        .where((e) => e.get<Workstation>() != null)
        .length;
    final objects = view.drawable.length - agents;
    final facts = [
      if (room.projectPath case final path?)
        l10n.w3RoomProjectOf(p.basename(path)),
      l10n.w3RoomsAllAgents(agents),
      l10n.w3RoomsAllObjects(objects),
    ].join(' · ');
    final edge = current
        ? HudTheme.violetSoft
        : HudTheme.violetSoft.withValues(alpha: 0.3);
    return Semantics(
      button: true,
      selected: current,
      label: current
          ? l10n.w3RoomsAllCardHere(name, facts)
          : l10n.w3RoomsAllCard(name, facts),
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('workspace3d.overview.${room.id}'),
          onTap: onOpen,
          borderRadius: BorderRadius.circular(14),
          child: Ink(
            decoration: BoxDecoration(
              color: HudTheme.background,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: edge, width: current ? 2 : 1),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: view.loading
                        ? ColoredBox(color: Color(look.fogArgb | 0xFF000000))
                        : RoomMiniView(
                            entities: view.drawable,
                            view: view,
                            look: look,
                            background: picture,
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                    child: Row(
                      children: [
                        Icon(
                          room.projectPath == null
                              ? AppIcons.home
                              : AppIcons.folder,
                          size: 15,
                          color: HudTheme.violetSoft,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                facts,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (current) ...[
                          const SizedBox(width: 8),
                          Text(
                            l10n.w3RoomsAllHere,
                            style: const TextStyle(
                              color: HudTheme.violetSoft,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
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

/// Una stanza disegnata in piccolo, ferma, dalla vista di «Home»: guscio,
/// oggetti e agenti coi pittori della stanza vera, e il Core al centro.
class RoomMiniView extends StatefulWidget {
  final List<SceneEntity> entities;
  final WorkspaceSceneView view;
  final RoomLook look;
  final ui.Image? background;

  const RoomMiniView({
    super.key,
    required this.entities,
    required this.view,
    required this.look,
    this.background,
  });

  @override
  State<RoomMiniView> createState() => _RoomMiniViewState();
}

class _RoomMiniViewState extends State<RoomMiniView> {
  final _camera = ValueNotifier<OrbitCamera>(OrbitCamera.home);
  final _frames = RoomFrameCache(tokenArgb: kHudTokenArgb);

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  FrameInput _input() => (
    camera: _camera.value,
    width: 0,
    height: 0,
    core: RoomShell.core,
    entities: widget.entities,
    models: widget.view.models,
    tints: const {},
    looks: const {},
    tier: RoomTier.balanced,
    lightNav: false,
    ghosts: const {},
  );

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: RoomPainter(
                  camera: _camera,
                  glow: HudTheme.violet,
                  look: look,
                  background: widget.background,
                ),
              ),
              CustomPaint(
                painter: ScenePainter(
                  frames: _frames,
                  input: _input,
                  side: CoreSide.far,
                  look: look,
                ),
              ),
              CustomPaint(painter: _MiniCorePainter(_camera.value)),
              CustomPaint(
                painter: ScenePainter(
                  frames: _frames,
                  input: _input,
                  side: CoreSide.near,
                  look: look,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il Core in piccolo: una sfera di luce al suo posto.
class _MiniCorePainter extends CustomPainter {
  final OrbitCamera camera;

  const _MiniCorePainter(this.camera);

  @override
  void paint(Canvas canvas, Size size) {
    final at = camera.project(RoomShell.core, size.width, size.height);
    if (at == null) return;
    // Più piccolo del vero: in una card non deve coprire chi gli sta
    // dietro.
    final r =
        0.3 * RoomShell.coreDiameter * camera.focal(size.height) / at.depth;
    final centre = Offset(at.x, at.y);
    canvas.drawCircle(
      centre,
      r * 1.5,
      Paint()
        ..color = HudTheme.violet.withValues(alpha: 0.35)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.6),
    );
    canvas.drawCircle(
      centre,
      r,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [HudTheme.violet, HudTheme.accent],
        ).createShader(Rect.fromCircle(center: centre, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_MiniCorePainter old) => old.camera != camera;
}
