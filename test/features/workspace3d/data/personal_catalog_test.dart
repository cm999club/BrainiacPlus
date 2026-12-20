// «Il mio catalogo» (piano 2026-11-12, task 7): le creazioni della persona
// in un file a parte, con la sua versione. Una postazione non entra mai.
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 11, 12, 18, 30);

  const ref = AgentRef(
    kind: AgentRefKind.project,
    projectPath: '/ws/rete7',
    agentId: 'ricerca',
  );

  final cube = SceneEntity(
    id: 'cubo-2',
    name: 'Cubo 2',
    components: const [
      Placement(pos: Vec3(2, 0.25, -1), rotY: 0.5, scale: 1.2),
      Shape(),
      Finish(token: HudToken.violet, emissive: 0.5),
      Label3d('Libri'),
      DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.emissive,
        min: 0,
        max: 100,
      ),
    ],
  );

  final station = SceneEntity(
    id: 'postazione',
    name: 'Ricerca',
    components: [
      const Placement(pos: Vec3(0, 0.9, 2.5)),
      Workstation(agent: ref, body: BodySpec.forAgent(ref)),
    ],
  );

  group('templateOf', () {
    test('una postazione non si salva', () {
      expect(
        templateOf(station, id: 'ricerca', name: 'Ricerca', now: now),
        isNull,
      );
    });

    test('un cubo: posizione davanti al Core, altezza, rotazione e scala '
        'restano, gli altri pezzi uguali', () {
      final item = templateOf(
        cube,
        id: 'libreria',
        name: 'Libreria',
        now: now,
      )!;
      expect(item.id, 'libreria');
      expect(item.name, 'Libreria');
      expect(item.savedAt, now);
      expect(
        item.entity.get<Placement>(),
        const Placement(pos: Vec3(0, 0.25, 2.5), rotY: 0.5, scale: 1.2),
      );
      for (final kind in cube.components.keys) {
        if (kind == Placement.kindName) continue;
        expect(
          item.entity.components[kind],
          cube.components[kind],
          reason: kind,
        );
      }
      expect(item.entity.components.length, cube.components.length);
    });

    test('senza posizione resta senza (la mette la stanza)', () {
      final bare = SceneEntity(id: 'sfera', components: const [Shape()]);
      final item = templateOf(bare, id: 'sfera', name: 'Sfera', now: now)!;
      expect(item.entity.get<Placement>(), isNull);
    });
  });

  group('encode/decode', () {
    test('andata e ritorno identici', () {
      final items = [
        templateOf(cube, id: 'libreria', name: 'Libreria', now: now)!,
        templateOf(
          SceneEntity(
            id: 'tappeto',
            components: const [Shape(shape: ShapeKind.plane)],
          ),
          id: 'tappeto',
          name: 'Tappeto rosso',
          now: now.add(const Duration(minutes: 3)),
        )!,
      ];
      final json = encodeCatalog(items);
      expect(json['schemaVersion'], kCatalogSchemaVersion);
      final back = decodeCatalog(json);
      expect(back.notices, isEmpty);
      expect(back.items, items);
    });

    test('uno schema più nuovo non si legge', () {
      expect(
        () => decodeCatalog({'schemaVersion': 2, 'items': []}),
        throwsA(isA<NewerSchemaException>()),
      );
    });

    test('senza «items» o senza versione è un file rovinato', () {
      expect(
        () => decodeCatalog({'schemaVersion': 1}),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => decodeCatalog({'items': []}),
        throwsA(isA<FormatException>()),
      );
    });

    test('una voce con una postazione scritta a mano si salta, con un '
        'avviso; le altre restano', () {
      final good = templateOf(
        cube,
        id: 'libreria',
        name: 'Libreria',
        now: now,
      )!;
      final json = encodeCatalog([good]);
      (json['items']! as List).add({
        'id': 'ricerca',
        'name': 'Ricerca',
        'savedAt': now.toIso8601String(),
        'entity': station.toJson(),
      });
      final back = decodeCatalog(json);
      expect(back.items, [good]);
      expect(back.notices.single, contains('«Ricerca»'));
      expect(back.notices.single, contains('postazion'));
    });

    test('voci rotte, doppie o in più si saltano con un avviso', () {
      final good = templateOf(
        cube,
        id: 'libreria',
        name: 'Libreria',
        now: now,
      )!;
      final json = <String, Object?>{
        'schemaVersion': 1,
        'items': <Object?>[
          ...(encodeCatalog([good, good])['items']! as List),
        ],
      };
      (json['items']! as List<Object?>).addAll([
        'non è un oggetto',
        {
          'id': 'Maiuscole!',
          'name': 'X',
          'savedAt': now.toIso8601String(),
          'entity': cube.toJson(),
        },
        {'id': 'senza-data', 'name': 'X', 'entity': cube.toJson()},
        {
          'id': 'senza-nome',
          'name': '  ',
          'savedAt': now.toIso8601String(),
          'entity': cube.toJson(),
        },
      ]);
      final back = decodeCatalog(json);
      expect(back.items, [good]);
      expect(back.notices, hasLength(5));
    });

    test('l\'avviso di una voce rotta non riporta il nome grezzo: pulito, '
        'corto, senza a capo né bidi', () {
      final json = <String, Object?>{
        'schemaVersion': 1,
        'items': <Object?>[
          {
            'id': 'rotta',
            'name': '\u202Eriga\nnuova ${'x' * 200000}',
            'savedAt': now.toIso8601String(),
            'entity': {'id': 'rotta', 'components': 'x'},
          },
          {'id': 'senza-nome', 'name': ' \n ', 'entity': 'x'},
        ],
      };
      final back = decodeCatalog(json);
      expect(back.items, isEmpty);
      expect(back.skipped, 2);
      final first = back.notices.first;
      expect(first.length, lessThan(300));
      expect(first, isNot(contains('\n')));
      expect(first, isNot(contains('\u202E')));
      expect(first, contains('«riganuova xx'));
      expect(back.notices[1], contains('n° 2'));
    });

    test('oltre $kCatalogMax voci, quelle in più restano fuori', () {
      final items = [
        for (var i = 0; i < kCatalogMax + 2; i++)
          templateOf(cube, id: 'c$i', name: 'C $i', now: now)!,
      ];
      final back = decodeCatalog(encodeCatalog(items));
      expect(back.items, hasLength(kCatalogMax));
      expect(back.notices.single, contains('$kCatalogMax'));
    });
  });
}
