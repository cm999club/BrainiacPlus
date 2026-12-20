import 'dart:ui';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

/// I collegamenti vivi nel disegno su Canvas (O6b): altezza che solo
/// restringe, bagliore, visibile o no; il livello arriva dalla mappa
/// immutabile `looks`, e il pittore si ridisegna solo se cambia.

/// Una colonna alta 2 m che poggia sul pavimento: base 0, cima 2.
SceneEntity column(String id, {Finish? finish}) => SceneEntity(
  id: id,
  components: [
    const Placement(pos: Vec3(1.5, 1, 2)),
    const Shape(shape: ShapeKind.cylinder, size: Vec3(0.6, 2, 0.6)),
    ?finish,
  ],
);

BindingLook look(BindingTarget target, int? level) =>
    BindingLook(target: target, level: level, words: 'CPU 40 %');

double maxY(List<Tri> tris) =>
    tris.expand((t) => [t.a.y, t.b.y, t.c.y]).reduce((a, b) => a > b ? a : b);

double minY(List<Tri> tris) =>
    tris.expand((t) => [t.a.y, t.b.y, t.c.y]).reduce((a, b) => a < b ? a : b);

final _frames = RoomFrameCache(tokenArgb: kHudTokenArgb);

ScenePainter painterWith(
  List<SceneEntity> entities,
  Map<String, BindingLook> looks,
) {
  const cam = OrbitCamera.home;
  final FrameInput input = (
    camera: cam,
    width: 0,
    height: 0,
    // Il Core dietro la camera: tutto sta dal lato lontano.
    core: cam.eye + (cam.eye - cam.target).normalized(),
    entities: entities,
    models: const {},
    tints: const {},
    looks: looks,
    tier: RoomTier.full,
    lightNav: false,
    ghosts: const {},
  );
  return ScenePainter(frames: _frames, input: () => input, side: CoreSide.far);
}

void main() {
  final e = column('colonna');
  final box = aabbOf(e)!;

  group('shouldRepaint', () {
    test('falso con mappe uguali, anche se nuove', () {
      final a = painterWith([e], {'colonna': look(BindingTarget.scaleY, 4)});
      final b = painterWith([e], {'colonna': look(BindingTarget.scaleY, 4)});
      expect(b.shouldRepaint(a), isFalse);
    });

    test('vero con un livello diverso', () {
      final a = painterWith([e], {'colonna': look(BindingTarget.scaleY, 4)});
      final b = painterWith([e], {'colonna': look(BindingTarget.scaleY, 5)});
      expect(b.shouldRepaint(a), isTrue);
      expect(painterWith([e], const {}).shouldRepaint(a), isTrue);
    });

    test('falso quando cambiano solo le parole: il pittore non le disegna '
        '(la CPU fra 6 e 8 % resta al livello 1, «CPU 5 %» ↔ «CPU 10 %»)', () {
      for (final target in [
        BindingTarget.emissive,
        BindingTarget.scaleY,
        BindingTarget.visible,
        BindingTarget.labelText,
      ]) {
        final a = painterWith(
          [e],
          {'colonna': BindingLook(target: target, level: 1, words: 'CPU 5 %')},
        );
        final b = painterWith(
          [e],
          {'colonna': BindingLook(target: target, level: 1, words: 'CPU 10 %')},
        );
        expect(b.shouldRepaint(a), isFalse, reason: '$target');
      }
    });
  });

  group('altezza: solo più bassa', () {
    test('livello 5: la cima a metà dell\'altezza validata, la base ferma', () {
      final d = entityDrawOf(e, look: look(BindingTarget.scaleY, 5))!;
      final height = box.max.y - box.min.y;
      expect(minY(d.tris), closeTo(box.min.y, 1e-6));
      expect(maxY(d.tris), closeTo(box.min.y + height / 2, 1e-6));
    });

    test('livello 10: l\'altezza validata, mai di più', () {
      final d = entityDrawOf(e, look: look(BindingTarget.scaleY, 10))!;
      expect(maxY(d.tris), closeTo(box.max.y, 1e-6));
      for (var level = 0; level <= 10; level++) {
        final tris = entityDrawOf(
          e,
          look: look(BindingTarget.scaleY, level),
        )!.tris;
        expect(maxY(tris), lessThanOrEqualTo(box.max.y + 1e-9));
        expect(minY(tris), closeTo(box.min.y, 1e-6));
      }
    });

    test('livello 0: resta un filo (metà del primo livello), non sparisce', () {
      final d = entityDrawOf(e, look: look(BindingTarget.scaleY, 0))!;
      expect(maxY(d.tris), closeTo(box.min.y + 0.1, 1e-6));
    });

    test('non si legge: l\'aspetto salvato, invariato', () {
      final saved = entityDrawOf(e)!;
      final unread = entityDrawOf(e, look: look(BindingTarget.scaleY, null))!;
      expect(identical(saved.tris, unread.tris), isTrue);
    });

    test('una volta sola per oggetto e livello', () {
      final a = entityDrawOf(e, look: look(BindingTarget.scaleY, 3))!.tris;
      final b = entityDrawOf(e, look: look(BindingTarget.scaleY, 3))!.tris;
      final c = entityDrawOf(e, look: look(BindingTarget.scaleY, 4))!.tris;
      expect(identical(a, b), isTrue);
      expect(identical(a, c), isFalse);
    });

    test('le normali restano lunghe 1', () {
      final tris = entityDrawOf(e, look: look(BindingTarget.scaleY, 3))!.tris;
      for (final t in tris) {
        expect(t.normal.length, closeTo(1, 1e-9));
      }
    });
  });

  group('visibile', () {
    test('livello 0: nessun triangolo dell\'oggetto', () {
      expect(entityDrawOf(e, look: look(BindingTarget.visible, 0)), isNull);
    });

    test('livello sopra 0 o non letto: si vede com\'è', () {
      for (final level in [1, 10, null]) {
        final d = entityDrawOf(e, look: look(BindingTarget.visible, level))!;
        expect(maxY(d.tris), closeTo(box.max.y, 1e-6));
      }
    });

    test('nascosto, il pittore non lo dipinge', () async {
      final recorder = PictureRecorder();
      painterWith(
        [e],
        {'colonna': look(BindingTarget.visible, 0)},
      ).paint(Canvas(recorder), const Size(200, 120));
      final image = await recorder.endRecording().toImage(200, 120);
      final data = (await image.toByteData())!;
      image.dispose();
      var ink = 0;
      for (var i = 3; i < data.lengthInBytes; i += 4) {
        if (data.getUint8(i) != 0) ink++;
      }
      expect(ink, 0);
    });
  });

  group('bagliore', () {
    test('il livello al posto della luce salvata', () {
      final lit = column(
        'colonna',
        finish: const Finish(token: HudToken.amber, emissive: 0.2),
      );
      expect(entityDrawOf(lit)!.emissive, 0.2);
      expect(
        entityDrawOf(lit, look: look(BindingTarget.emissive, 7))!.emissive,
        closeTo(0.7, 1e-9),
      );
      expect(
        entityDrawOf(lit, look: look(BindingTarget.emissive, null))!.emissive,
        0.2,
      );
    });
  });

  test('la scritta non tocca il disegno', () {
    final d = entityDrawOf(e, look: look(BindingTarget.labelText, 3))!;
    expect(identical(d.tris, entityDrawOf(e)!.tris), isTrue);
    expect(d.emissive, 0);
  });

  test('una postazione non è un mobile collegato', () {
    const agent = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
    final station = SceneEntity(
      id: 'postazione',
      components: const [
        Placement(pos: Vec3(0, 0.9, 2.5)),
        Workstation(agent: agent, body: BodySpec()),
      ],
    );
    expect(entityDrawOf(station), isNull);
  });

  test('il disegno su Canvas ora valuta i collegamenti', () {
    expect(
      r1Support(
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.scaleY,
        ),
      ),
      R1Support.drawn,
    );
  });
}
