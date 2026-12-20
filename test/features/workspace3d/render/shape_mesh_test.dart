import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const at = Placement(pos: Vec3(2, 1, -1));

  test('un box sono 12 triangoli', () {
    expect(shapeTris(const Shape(), at), hasLength(12));
  });

  for (final kind in ShapeKind.values) {
    test('«${kind.name}»: normali di lunghezza 1 e verso l\'esterno', () {
      final shape = Shape(shape: kind, size: const Vec3(0.8, 0.4, 0.8));
      final tris = shapeTris(shape, at);
      expect(tris, isNotEmpty);
      for (final t in tris) {
        expect(t.normal.length, closeTo(1, 1e-6));
        if (kind == ShapeKind.plane) {
          expect(t.twoSided, isTrue);
          continue;
        }
        // Il toro ha il suo esterno rispetto al tubo: lo prova il test
        // della scatola qui sotto, insieme alle altre forme.
        if (kind == ShapeKind.torus) continue;
        expect(
          t.normal.dot(t.centroid - at.pos),
          greaterThan(0),
          reason: '$kind',
        );
        // La faccia piatta guarda dallo stesso lato della superficie.
        expect(t.faceNormal.dot(t.normal), greaterThan(0), reason: '$kind');
      }
    });
  }

  test('ogni forma sta dentro la scatola che il validatore controlla, '
      'anche con misure strane', () {
    for (final kind in ShapeKind.values) {
      for (final size in const [
        Vec3(0.8, 0.4, 0.8),
        Vec3(0.2, 3.0, 0.2),
        Vec3(2, 0.1, 0.01),
        Vec3(1, 0.5, 3),
      ]) {
        final shape = Shape(shape: kind, size: size);
        const place = Placement(pos: Vec3(1, 1.5, -1), rotY: 0.7, scale: 1.3);
        final box = aabbOf(SceneEntity(id: 'x', components: [place, shape]))!;
        for (final t in shapeTris(shape, place)) {
          for (final v in [t.a, t.b, t.c]) {
            const e = 1e-9;
            expect(
              v.x >= box.min.x - e &&
                  v.x <= box.max.x + e &&
                  v.y >= box.min.y - e &&
                  v.y <= box.max.y + e &&
                  v.z >= box.min.z - e &&
                  v.z <= box.max.z + e,
              isTrue,
              reason: '$kind $size: $v fuori da ${box.min}..${box.max}',
            );
          }
        }
      }
    }
  });

  test('scala e rotazione spostano i vertici dove devono', () {
    final tris = shapeTris(
      const Shape(size: Vec3(1, 1, 1)),
      const Placement(pos: Vec3(1, 0, 0), scale: 2, rotY: math.pi / 2),
    );
    final xs = [
      for (final t in tris) ...[t.a.x, t.b.x, t.c.x],
    ];
    expect(xs.reduce(math.min), closeTo(0, 1e-9));
    expect(xs.reduce(math.max), closeTo(2, 1e-9));
    // Ruotando di 90° la normale +x diventa -z.
    expect(
      tris.any((t) => (t.normal - const Vec3(0, 0, -1)).length < 1e-9),
      isTrue,
    );
  });

  test('il disegno su Canvas decide cosa fare di ogni tipo di componente', () {
    const all = <SceneComponent>[
      Placement(),
      Shape(),
      Finish(),
      MeshRef('x'),
      WallPanel('cpu'),
      Label3d('x'),
      DataBinding(source: BindingSource.cpu, target: BindingTarget.scaleY),
      UnknownComponent('x', {}),
      Workstation(
        agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
        body: BodySpec(),
      ),
      Furniture(parts: [FurniturePart()]),
    ];
    expect(all.map(r1Support), [
      R1Support.drawn,
      R1Support.drawn,
      R1Support.drawn,
      R1Support.placeholder,
      // Un pannello è un widget steso sulla parete, sotto gli oggetti.
      R1Support.drawn,
      // La scritta è un widget proiettato sopra l'oggetto (task 6).
      R1Support.drawn,
      // I collegamenti vivi muovono altezza, bagliore e visibilità (O6b).
      R1Support.drawn,
      R1Support.ignored,
      R1Support.drawn,
      // Un arredo: ogni parte una forma (giro dei concorrenti, task 6).
      R1Support.drawn,
    ]);
  });

  test('forma da disegnare: la sua, un segnaposto, o niente', () {
    expect(
      drawableShapeOf(
        SceneEntity(
          id: 'a',
          components: const [Shape(shape: ShapeKind.sphere)],
        ),
      )!.shape,
      ShapeKind.sphere,
    );
    // Un pannello non ha un solido: lo disegna lo strato dei pannelli.
    expect(
      drawableShapeOf(
        SceneEntity(id: 'a', components: const [WallPanel('cpu')]),
      ),
      isNull,
    );
    expect(
      drawableShapeOf(
        SceneEntity(id: 'a', components: const [MeshRef('x')]),
      )!.size,
      const Vec3(0.5, 0.5, 0.5),
    );
    expect(
      drawableShapeOf(SceneEntity(id: 'a', components: const [Label3d('x')])),
      isNull,
    );
  });

  group('workstationTris', () {
    const agent = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/home/me/p',
      agentId: 'revisore',
    );

    test('una parte per parte, coi colori delle parti', () {
      const w = Workstation(
        agent: agent,
        body: BodySpec(accessories: {BodyAccessory.antenna}),
      );
      final parts = workstationParts(w.body, w.desk);
      final drawn = workstationTris(w, const Placement());
      expect(drawn, hasLength(parts.length));
      for (var i = 0; i < parts.length; i++) {
        expect(drawn[i].part, parts[i]);
        expect(drawn[i].tris, isNotEmpty);
      }
    });

    test('ogni triangolo sta nell\'ingombro che il validatore vede, '
        'anche ruotata e scalata', () {
      for (final desk in DeskStyle.values) {
        for (final archetype in BodyArchetype.values) {
          final w = Workstation(
            agent: agent,
            body: BodySpec(
              archetype: archetype,
              head: BodyHead.visor,
              accessories: const {
                BodyAccessory.antenna,
                BodyAccessory.headphones,
              },
            ),
            desk: desk,
          );
          for (final place in const [
            Placement(pos: Vec3(2.5, 0.9, 2.5)),
            Placement(pos: Vec3(-2, 0.6, 2), rotY: 0.7, scale: 0.7),
            Placement(pos: Vec3(1, 1.2, -2.5), rotY: -2.1, scale: 1.3),
          ]) {
            final box = aabbOf(SceneEntity(id: 'p', components: [place, w]))!;
            for (final (:part, :tris) in workstationTris(w, place)) {
              for (final t in tris) {
                for (final v in [t.a, t.b, t.c]) {
                  const e = 1e-9;
                  expect(
                    v.x >= box.min.x - e &&
                        v.x <= box.max.x + e &&
                        v.y >= box.min.y - e &&
                        v.y <= box.max.y + e &&
                        v.z >= box.min.z - e &&
                        v.z <= box.max.z + e,
                    isTrue,
                    reason: '$desk $archetype ${part.role}: $v fuori',
                  );
                }
              }
            }
          }
        }
      }
    });

    test('la rotazione gira anche gli offset: la scrivania resta davanti', () {
      const w = Workstation(agent: agent, body: BodySpec());
      double deskZ(Placement place) {
        final desk = workstationTris(
          w,
          place,
        ).firstWhere((d) => d.part.role == 'desk').tris;
        final zs = [
          for (final t in desk) ...[t.a.z, t.b.z, t.c.z],
        ];
        return zs.reduce((a, b) => a + b) / zs.length;
      }

      double deskX(Placement place) {
        final desk = workstationTris(
          w,
          place,
        ).firstWhere((d) => d.part.role == 'desk').tris;
        final xs = [
          for (final t in desk) ...[t.a.x, t.b.x, t.c.x],
        ];
        return xs.reduce((a, b) => a + b) / xs.length;
      }

      // Senza rotazione la scrivania sta verso +z.
      expect(deskZ(const Placement()), greaterThan(0));
      // Girata di 90° (+z → +x, come `Vec3.rotateY`), la scrivania va su x.
      const turned = Placement(rotY: math.pi / 2, scale: 2);
      final local = const Vec3(0, 0, 1).rotateY(math.pi / 2);
      expect(deskX(turned).sign, local.x.sign);
      expect(deskZ(turned).abs(), lessThan(1e-9));
    });
  });
}
