import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_codec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cube = SceneEntity(
    id: 'cubo',
    name: 'Cubo',
    components: const [
      Placement(pos: Vec3(2.5, 0.25, 2.5)),
      Shape(),
    ],
  );
  SceneLayer user(List<SceneOp> ops) =>
      SceneLayer(id: 'user', origin: const UserOrigin(), ops: ops);

  test('questa app legge fino alla 2', () {
    expect(kSceneSchemaVersion, 2);
  });

  test('uno strato con un rename si scrive con la 2, senza con la 1', () {
    final plain = user([AddEntity(cube)]);
    final renamed = user([AddEntity(cube), const RenameEntity('cubo', 'Faro')]);
    expect(layerSchemaVersion(plain), 1);
    expect(layerSchemaVersion(renamed), 2);
    expect(encodeLayer(plain)['schemaVersion'], 1);
    expect(encodeLayer(renamed)['schemaVersion'], 2);
    // L'indice non ha op: resta alla 1.
    final state = WorkspaceState(user: renamed);
    expect(encodeIndex(state)['schemaVersion'], 1);
  });

  test('una build vecchia vede la 2 come più nuova, non come rovinata', () {
    final json =
        jsonDecode(
              jsonEncode(
                encodeLayer(user([const RenameEntity('cubo', 'Faro')])),
              ),
            )
            as Map<String, Object?>;
    expect(
      () => migrate(json, readsUpTo: 1),
      throwsA(
        isA<NewerSchemaException>().having((e) => e.version, 'version', 2),
      ),
    );
    expect(() => migrate(json, readsUpTo: 1), isNot(throwsFormatException));
    // Questa app la legge.
    final back = decodeLayer(json);
    expect(back.ops.single, isA<RenameEntity>());
  });

  test('migrate: la 1 e la 2 passano, la 3 è più nuova', () {
    expect(migrate({'schemaVersion': 1}), {'schemaVersion': 1});
    expect(migrate({'schemaVersion': 2}), {'schemaVersion': 2});
    expect(
      () => migrate({'schemaVersion': 3}),
      throwsA(isA<NewerSchemaException>()),
    );
  });

  test('la fixture layer_v1.json si legge uguale', () {
    final json =
        jsonDecode(
              File(
                'test/features/workspace3d/fixtures/layer_v1.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final layer = decodeLayer(json);
    expect(layer.id, 'a-lampada');
    expect(layer.ops, hasLength(2));
    expect(layerSchemaVersion(layer), 1);
    expect(encodeLayer(layer)['schemaVersion'], 1);
    // Riscritta e riletta, è la stessa stanza.
    final again = decodeLayer(
      jsonDecode(jsonEncode(encodeLayer(layer))) as Map<String, Object?>,
    );
    expect(resolveLayers([again]).hash, resolveLayers([layer]).hash);
  });
}
