import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../dashboard/board/board_layout.dart';
import '../../dashboard/board/board_packing.dart' show kBoardGap, kRowUnit;
import '../../dashboard/board/tile_registry.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../render/room_camera.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import '../scene/wall_panels.dart';

/// La faccia di un pannello in punti logici, prima della prospettiva: la
/// stessa per ogni pannello, la parete la rimpicciolisce.
const Size kPanelFace = Size(480, 480 * kPanelAspect);

/// Quanto è larga una corsia della plancia dentro un pannello.
const double _kLane = 300;

/// La matrice che porta il rettangolo `0,0 – size` sui quattro punti
/// [quad] dello schermo (in alto a sinistra, in alto a destra, in basso a
/// destra, in basso a sinistra): una prospettiva vera, così un pannello su
/// una parete di lato si stringe verso il fondo. Null se i punti non fanno
/// un quadrilatero che si può disegnare.
Matrix4? quadTransform(Size size, List<Offset> quad) {
  if (quad.length != 4 || size.isEmpty) return null;
  final x0 = quad[0].dx, y0 = quad[0].dy;
  final x1 = quad[1].dx, y1 = quad[1].dy;
  final x2 = quad[2].dx, y2 = quad[2].dy;
  final x3 = quad[3].dx, y3 = quad[3].dy;
  final dx1 = x1 - x2, dx2 = x3 - x2, sx = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, sy = y0 - y1 + y2 - y3;
  final den = dx1 * dy2 - dx2 * dy1;
  if (!den.isFinite || den.abs() < 1e-9) return null;
  final g = (sx * dy2 - dx2 * sy) / den;
  final h = (dx1 * sy - sx * dy1) / den;
  final a = x1 - x0 + g * x1, b = x3 - x0 + h * x3;
  final d = y1 - y0 + g * y1, e = y3 - y0 + h * y3;
  final w = size.width, t = size.height;
  final m = Matrix4(
    a / w,
    d / w,
    0,
    g / w, //
    b / t,
    e / t,
    0,
    h / t, //
    0,
    0,
    1,
    0, //
    x0,
    y0,
    0,
    1,
  );
  for (final v in m.storage) {
    if (!v.isFinite) return null;
  }
  // Un angolo dietro chi guarda rovescia il rettangolo: non si disegna.
  if (1 + g <= 1e-3 || 1 + h <= 1e-3 || 1 + g + h <= 1e-3) return null;
  return m;
}

/// I pannelli della stanza, ognuno steso sulla sua parete con la
/// prospettiva della camera. Sta sotto gli oggetti: tutto ciò che è nella
/// stanza passa davanti a una parete. Si guarda soltanto: toccare un
/// pannello lo sceglie, come ogni oggetto, non preme i suoi pulsanti.
class WallPanelsLayer extends StatelessWidget {
  final ValueListenable<OrbitCamera> camera;

  /// Quando ridisegnare: la camera e il trascinamento.
  final Listenable moves;

  /// Gli oggetti di adesso (quello trascinato dov'è il dito); contano solo
  /// quelli con un `WallPanel`.
  final List<SceneEntity> Function() entities;

  const WallPanelsLayer({
    super.key,
    required this.camera,
    required this.moves,
    required this.entities,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => AnimatedBuilder(
      animation: moves,
      builder: (context, _) {
        final cam = camera.value;
        final w = box.maxWidth, h = box.maxHeight;
        final children = <Widget>[];
        for (final e in entities()) {
          final panel = e.get<WallPanel>();
          if (panel == null) continue;
          final place = e.get<Placement>() ?? const Placement();
          final quad = <Offset>[];
          for (final corner in panelCorners(place, panel)) {
            final at = cam.project(corner, w, h);
            if (at == null) break;
            quad.add(Offset(at.x, at.y));
          }
          final m = quad.length == 4 ? quadTransform(kPanelFace, quad) : null;
          if (m == null) continue;
          children.add(
            Positioned(
              key: ValueKey('workspace3d.panel.${e.id}'),
              left: 0,
              top: 0,
              width: kPanelFace.width,
              height: kPanelFace.height,
              child: Transform(
                transform: m,
                child: PanelFace(
                  key: ValueKey('workspace3d.panel.face.${e.id}'),
                  entityId: e.id,
                  tileType: panel.tileType,
                ),
              ),
            ),
          );
        }
        return IgnorePointer(
          child: Stack(clipBehavior: Clip.hardEdge, children: children),
        );
      },
    ),
  );
}

/// La faccia di un pannello: la cornice, il nome del widget e il widget
/// vero della plancia, vivo, grande quanto ci sta.
class PanelFace extends ConsumerWidget {
  final String entityId;
  final String tileType;

  const PanelFace({super.key, required this.entityId, required this.tileType});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = ref.watch(tileRegistryProvider).byId(tileType);
    final label = type?.labelIn(context) ?? tileType;
    final Widget body;
    if (type == null) {
      body = Center(
        child: Text(
          context.l10n.w3PanelUnknown,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: 16,
          ),
        ),
      );
    } else {
      // La misura più piccola che il widget regge: sul pannello si legge
      // più grande.
      final span = type.minSpan;
      body = FittedBox(
        child: SizedBox(
          width: _kLane * span.w + kBoardGap * (span.w - 1),
          height: kRowUnit * span.h + kBoardGap * (span.h - 1),
          child: type.builder(
            context,
            BoardTile(id: 'workspace3d-$entityId', type: type.id, span: span),
          ),
        ),
      );
    }
    return Semantics(
      container: true,
      label: context.l10n.w3PanelSemantics(label),
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: HudTheme.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HudTheme.violetSoft, width: 3),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (type != null) ...[
                          Icon(type.icon, size: 18, color: HudTheme.violetSoft),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: body),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
