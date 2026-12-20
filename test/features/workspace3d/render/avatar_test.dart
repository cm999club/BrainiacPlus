import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart'
    show kHudTokenArgb;
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../assets/glb_fixtures.dart';

const _agent = AgentRef(
  kind: AgentRefKind.project,
  projectPath: '/ws/progetto',
  agentId: 'grafico',
);

SceneEntity _station(BodySpec body) => SceneEntity(
  id: 'postazione',
  components: [
    const Placement(pos: Vec3(2, 0.9, 2)),
    Workstation(agent: _agent, body: body),
  ],
);

FrameInput _input(SceneEntity e, Map<String, GlbModel> models) => (
  camera: OrbitCamera.home,
  width: 1440.0,
  height: 900.0,
  core: kCorePosition,
  entities: [e],
  models: models,
  tints: const {},
  looks: const {},
  tier: RoomTier.full,
  lightNav: false,
  ghosts: const <String>{},
);

void main() {
  // Una «persona» alta e stretta: 0,5 × 1,8 × 0,3, rossa.
  final bytes = cubeGlb(
    extra: (json) {
      final nodes = json['nodes'] as List?;
      if (nodes != null && nodes.isNotEmpty) {
        (nodes.first as Map)['scale'] = [0.5, 1.8, 0.3];
      }
    },
  );
  final model = readGlb(bytes);
  final id = sha256.convert(bytes).toString();

  test('il corpo porta l\'avatar nel JSON e lo ritrova; senza, il JSON è '
      'quello di prima', () {
    const plain = BodySpec();
    expect(plain.toJson().containsKey('avatar'), isFalse);
    final body = plain.withAvatar(id);
    expect(body.isValid, isTrue);
    expect(BodySpec.fromJson(jsonDecode(jsonEncode(body.toJson()))), body);
    expect(body == plain, isFalse);
    expect(body.withAvatar(null), plain);
    expect(plain.withAvatar('../../etc/passwd').isValid, isFalse);
  });

  test('l\'avatar sta in piedi dietro la scrivania, coi piedi a terra, '
      'dentro l\'ingombro della postazione', () {
    const place = Placement(pos: Vec3(2, 0.9, 2));
    final tris = avatarTris(model, place, 1.0);
    expect(tris, isNotEmpty);
    var lo = const Vec3(1e9, 1e9, 1e9), hi = const Vec3(-1e9, -1e9, -1e9);
    for (final t in tris) {
      for (final v in [t.a, t.b, t.c]) {
        lo = Vec3(
          v.x < lo.x ? v.x : lo.x,
          v.y < lo.y ? v.y : lo.y,
          v.z < lo.z ? v.z : lo.z,
        );
        hi = Vec3(
          v.x > hi.x ? v.x : hi.x,
          v.y > hi.y ? v.y : hi.y,
          v.z > hi.z ? v.z : hi.z,
        );
      }
    }
    final half = kWorkstationSize * 0.5;
    // I piedi sul pavimento della postazione.
    expect(lo.y, closeTo(place.pos.y + kAvatarFeet.y, 1e-6));
    // Dentro l'ingombro, da ogni lato.
    expect(lo.x, greaterThanOrEqualTo(place.pos.x - half.x));
    expect(hi.x, lessThanOrEqualTo(place.pos.x + half.x));
    expect(hi.y, lessThanOrEqualTo(place.pos.y + half.y));
    expect(lo.z, greaterThanOrEqualTo(place.pos.z - half.z));
    // Dietro la scrivania (che comincia a z = +0,05).
    expect(hi.z, lessThan(place.pos.z + 0.05));
    // Senza deformarsi: le proporzioni del modello.
    expect(
      (hi.y - lo.y) / (hi.x - lo.x),
      closeTo(model.size.y / model.size.x, 1e-6),
    );
    // Un corpo più basso, un avatar più basso.
    final small = avatarTris(model, place, 0.8);
    final top = small
        .expand((t) => [t.a.y, t.b.y, t.c.y])
        .reduce((a, b) => a > b ? a : b);
    expect(top, lessThan(hi.y));
  });

  test('nel fotogramma l\'avatar prende il posto del corpo e della sedia; '
      'se il modello non è letto resta il corpo disegnato', () {
    final drawn = buildRoomFrame(
      _input(_station(const BodySpec()), const {}),
      tokenArgb: kHudTokenArgb,
    );
    final missing = buildRoomFrame(
      _input(_station(const BodySpec().withAvatar(id)), const {}),
      tokenArgb: kHudTokenArgb,
    );
    expect(missing.positions.length, drawn.positions.length);

    final station = _station(const BodySpec().withAvatar(id));
    expect(avatarOf(station, {id: model}), same(model));
    final withAvatar = buildRoomFrame(
      _input(station, {id: model}),
      tokenArgb: kHudTokenArgb,
    );
    final parts = workstationParts(const BodySpec(), DeskStyle.classic);
    final kept = parts.where(
      (q) => !kBodyRoles.contains(q.role) && !kChairRoles.contains(q.role),
    );
    expect(kept.length, lessThan(parts.length));
    expect(withAvatar.positions.length, isNot(drawn.positions.length));
    expect(withAvatar.positions, isNotEmpty);
  });
}
