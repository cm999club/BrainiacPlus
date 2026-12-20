import 'dart:developer' show Timeline;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../assets/glb_reader.dart';
import '../live/live_readings.dart';
import '../office/status_tint.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import 'room_camera.dart';
import 'room_counters.dart';
import 'room_frame.dart';
import 'room_look.dart';
import 'shape_mesh.dart';

export 'room_frame.dart';

/// Il colore di un token: l'unico posto dove la scena incontra il tema.
Color hudTokenColor(HudToken t) => switch (t) {
  HudToken.accent => HudTheme.accent,
  HudToken.indigo => HudTheme.indigo,
  HudToken.violet => HudTheme.violet,
  HudToken.violetSoft => HudTheme.violetSoft,
  HudToken.amber => HudTheme.amber,
  HudToken.ok => HudTheme.ok,
  HudToken.danger => HudTheme.danger,
  HudToken.panel => HudTheme.panel,
};

/// Il colore di ogni `HudToken` in ARGB, per indice: quello che il
/// fotogramma in Dart puro ([buildRoomFrame]) riceve al posto del tema.
final List<int> kHudTokenArgb = List.unmodifiable([
  for (final t in HudToken.values) hudTokenColor(t).toARGB32(),
]);

/// Cosa il pittore dipinge di un oggetto che non è una postazione: i
/// triangoli, il colore, la luce propria e se i colori vengono dal file.
typedef EntityDraw = ({
  List<Tri> tris,
  Color base,
  double emissive,
  bool fileColors,
});

/// [entityLookOf] col colore del tema: `violetSoft` velato per un
/// segnaposto, il token del `Finish` altrimenti.
EntityDraw? entityDrawOf(
  SceneEntity e, {
  Map<String, GlbModel> models = const {},
  BindingLook? look,
}) {
  final l = entityLookOf(e, models: models, look: look);
  if (l == null) return null;
  final color = hudTokenColor(l.token);
  return (
    tris: l.tris,
    base: l.placeholder ? color.withValues(alpha: kPlaceholderAlpha) : color,
    emissive: l.emissive,
    fileColors: l.fileColors,
  );
}

/// Disegna su Canvas (R1) i triangoli che stanno dal lato [side] del Core:
/// forme a facce piatte, una luce, niente z-buffer.
///
/// Il lavoro sta in [RoomFrame] (Dart puro, una passata per i due lati):
/// i due pittori dello schermo (lontano e vicino) chiedono lo stesso
/// fotogramma a [frames], il primo lo costruisce e il secondo lo riusa;
/// ognuno disegna la sua vista con `ui.Vertices.raw`. Ordine e divisione col
/// Core sono per triangolo: un tappeto largo non copre la scatola sopra,
/// un oggetto accanto al Core ha la parte dietro sotto di lui e quella
/// davanti sopra.
class ScenePainter extends CustomPainter {
  /// La cache del fotogramma, condivisa dai due pittori dello schermo.
  final RoomFrameCache frames;

  /// L'ingresso del fotogramma, letto al momento del paint. Le misure sono
  /// quelle del paint.
  final FrameInput Function() input;

  final CoreSide side;

  /// Il tema: luce, foschia e ombre degli oggetti.
  final RoomLook look;

  ScenePainter({
    required this.frames,
    required this.input,
    required this.side,
    this.look = kPlanciaLook,
    super.repaint,
  });

  /// La camera che dipinge.
  OrbitCamera get camera => input().camera;

  /// Gli oggetti che dipinge.
  List<SceneEntity> get entities => input().entities;

  /// I modelli della libreria già letti, per impronta.
  Map<String, GlbModel> get models => input().models;

  /// La tinta di stato di ogni postazione, per id ([statusTints]).
  Map<String, StatusTint> get tints => input().tints;

  /// L'aspetto vivo di ogni mobile collegato, per id
  /// (`bindingLooksProvider`): conta solo per effetto e livello.
  Map<String, BindingLook> get looks => input().looks;

  @override
  void paint(Canvas canvas, Size size) {
    assert(() {
      RoomCounters.scenePaints++;
      return true;
    }());
    if (size.width <= 0 || size.height <= 0) return;
    final sw = kRoomProfile ? (Stopwatch()..start()) : null;
    final frame = frames.frameFor(
      sizedFrameInput(input(), size.width, size.height),
      look: look,
    );
    // Le ombre stanno sul pavimento: sotto ogni oggetto, quindi prima dei
    // triangoli del lato lontano.
    if (side == CoreSide.far) _shadows(canvas, frame.shadows);
    final positions = frame.positionsOf(side);
    if (positions.isNotEmpty) {
      Timeline.timeSync(
        side == CoreSide.far
            ? 'workspace3d.paint.far'
            : 'workspace3d.paint.near',
        () {
          final vertices = ui.Vertices.raw(
            ui.VertexMode.triangles,
            positions,
            colors: frame.colorsOf(side),
          );
          canvas.drawVertices(vertices, BlendMode.srcOver, Paint());
          vertices.dispose();
        },
      );
    }
    if (sw != null) {
      RoomCounters.profilePaint(frame.stats, sw.elapsedMicroseconds);
    }
  }

  /// Le ombre di contatto: per ognuna un cerchio sfumato steso sul
  /// pavimento (il cerchio unitario va sull'ellisse proiettata, come
  /// l'alone del Core).
  void _shadows(Canvas canvas, Float32List s) {
    if (s.isEmpty) return;
    final paint = Paint();
    for (var i = 0; i + 6 < s.length; i += 7) {
      final ox = s[i], oy = s[i + 1];
      final floor = Float64List.fromList([
        s[i + 2] - ox, s[i + 3] - oy, 0, 0, //
        s[i + 4] - ox, s[i + 5] - oy, 0, 0, //
        0, 0, 1, 0, //
        ox, oy, 0, 1,
      ]);
      final dark = s[i + 6];
      paint.shader = ui.Gradient.radial(
        Offset.zero,
        1,
        [
          Color.fromRGBO(0, 0, 0, dark),
          Color.fromRGBO(0, 0, 0, dark * 0.6),
          const Color(0x00000000),
        ],
        const [0, 0.5, 1],
      );
      canvas
        ..save()
        ..transform(floor)
        ..drawCircle(Offset.zero, 1, paint)
        ..restore();
    }
  }

  /// Ridisegna se cambia la cache, il lato, il tema o l'ingresso ([sameFrameInput]):
  /// una lista nuova ma uguale, o parole nuove su un livello uguale, no.
  @override
  bool shouldRepaint(ScenePainter old) =>
      !identical(old.frames, frames) ||
      old.side != side ||
      !identical(old.look, look) ||
      !sameFrameInput(old.input(), input());
}
