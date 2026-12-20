import 'dart:convert';

import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

SceneComponent roundTrip(SceneComponent c) =>
    SceneComponent.fromJson(jsonDecode(jsonEncode(c.toJson())));

void main() {
  group('componenti', () {
    final samples = <SceneComponent>[
      const Placement(pos: Vec3(1, 0.5, -2), rotY: 0.3, scale: 1.5),
      const Shape(shape: ShapeKind.torus, size: Vec3(0.8, 0.2, 0.8)),
      const Finish(token: HudToken.accent, emissive: 0.6),
      const MeshRef('ab12'),
      const WallPanel('cpu', wall: Wall.left, width: 2),
      const Label3d('Ciao'),
      const DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.scaleY,
        min: 10,
        max: 90,
      ),
    ];

    for (final c in samples) {
      test('«${c.kind}» va e torna dal JSON uguale', () {
        expect(roundTrip(c), c);
      });
    }

    test('i valori di partenza non si scrivono', () {
      expect(const Placement().toJson(), {'kind': 'placement'});
      expect(const Shape().toJson(), {'kind': 'shape'});
      expect(const Finish().toJson(), {'kind': 'finish'});
      expect(const WallPanel('cpu').toJson(), {
        'kind': 'panel',
        'tileType': 'cpu',
      });
      expect(
        const DataBinding(
          source: BindingSource.gpu,
          target: BindingTarget.visible,
        ).toJson(),
        {'kind': 'binding', 'source': 'gpu', 'target': 'visible'},
      );
    });

    test('un tipo sconosciuto si conserva intero, e non si confonde', () {
      final raw = {
        'kind': 'hologram',
        'beam': [1, 2, 3],
        'nested': {'a': true},
      };
      final c = SceneComponent.fromJson(raw);
      expect(c, isA<UnknownComponent>());
      expect(jsonEncode(c.toJson()), jsonEncode(raw));
      expect(c, SceneComponent.fromJson(jsonDecode(jsonEncode(raw))));
      expect(
        c == const UnknownComponent('hologram', {'kind': 'hologram'}),
        isFalse,
      );
    });

    test('un campo del tipo sbagliato è un errore leggibile', () {
      expect(
        () => SceneComponent.fromJson({'kind': 'placement', 'scale': 'big'}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('«scale» deve essere un numero'),
          ),
        ),
      );
      expect(
        () => SceneComponent.fromJson({
          'kind': 'placement',
          'pos': [1, 2],
        }),
        throwsFormatException,
      );
      expect(
        () => SceneComponent.fromJson({'kind': 'shape', 'shape': 'cone'}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('box, cylinder, sphere, torus, plane'),
          ),
        ),
      );
      expect(
        () => SceneComponent.fromJson({'kind': 'binding', 'target': 'scaleY'}),
        throwsFormatException,
      );
      expect(
        () => SceneComponent.fromJson({'kind': 'mesh'}),
        throwsFormatException,
      );
      expect(() => SceneComponent.fromJson({}), throwsFormatException);
    });
  });

  group('oggetti', () {
    test('id', () {
      expect(isValidEntityId('lampada-1'), isTrue);
      expect(isValidEntityId('a' * 40), isTrue);
      expect(isValidEntityId('a' * 41), isFalse);
      expect(isValidEntityId('Lampada'), isFalse);
      expect(isValidEntityId('-lampada'), isFalse);
      expect(isValidEntityId('room.floor'), isFalse);
      expect(isLockedId('core'), isTrue);
      expect(isLockedId('room.floor'), isTrue);
      expect(isLockedId('lampada'), isFalse);
    });

    test('va e torna dal JSON, un componente per tipo', () {
      final e = SceneEntity(
        id: 'lampada',
        name: 'Lampada',
        components: const [
          Placement(pos: Vec3(1, 0.3, 1)),
          Shape(shape: ShapeKind.cylinder),
        ],
      );
      final back = SceneEntity.fromJson(jsonDecode(jsonEncode(e.toJson())));
      expect(back, e);
      expect(back.get<Shape>()!.shape, ShapeKind.cylinder);
      expect(back.get<Finish>(), isNull);

      final moved = e.withComponent(const Placement(pos: Vec3(2, 0.3, 1)));
      expect(moved.get<Placement>()!.pos.x, 2);
      expect(moved.components, hasLength(2));
      expect(moved.withoutComponent('shape').components, hasLength(1));
    });

    test('errori di forma', () {
      expect(() => SceneEntity.fromJson({}), throwsFormatException);
      expect(
        () => SceneEntity.fromJson({'id': 'a', 'name': 3}),
        throwsFormatException,
      );
      expect(
        () => SceneEntity.fromJson({'id': 'a', 'components': 'x'}),
        throwsFormatException,
      );
      expect(
        () => SceneEntity.fromJson({
          'id': 'a',
          'components': [1],
        }),
        throwsFormatException,
      );
      expect(
        () => SceneEntity.fromJson({
          'id': 'a',
          'components': [
            {'kind': 'shape'},
            {'kind': 'shape'},
          ],
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('due componenti «shape»'),
          ),
        ),
      );
    });
  });
}
