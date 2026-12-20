import 'dart:convert';

import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rename: andata e ritorno uguali', () {
    const op = RenameEntity('cubo', 'Faro');
    expect(op.toJson(), {'op': 'rename', 'id': 'cubo', 'name': 'Faro'});
    final back = SceneOp.fromJson(
      (jsonDecode(jsonEncode(op.toJson())) as Map).cast<String, Object?>(),
    );
    expect(back, isA<RenameEntity>());
    back as RenameEntity;
    expect(back.entityId, 'cubo');
    expect(back.name, 'Faro');
  });

  test('rename senza id o senza nome testuale è un file rovinato', () {
    expect(
      () => SceneOp.fromJson({'op': 'rename', 'name': 'Faro'}),
      throwsFormatException,
    );
    expect(
      () => SceneOp.fromJson({'op': 'rename', 'id': 'cubo', 'name': 3}),
      throwsFormatException,
    );
    expect(
      () => SceneOp.fromJson({'op': 'rename', 'id': 'cubo'}),
      throwsFormatException,
    );
  });

  test('un\'op ben fatta ma sconosciuta è di una versione più nuova', () {
    expect(
      () => SceneOp.fromJson({'op': 'teleport', 'id': 'a'}),
      throwsA(isA<UnknownOpException>().having((e) => e.op, 'op', 'teleport')),
    );
    // Non è un file rovinato: non deve finire nel ramo dei `.bad`.
    expect(
      () => SceneOp.fromJson({'op': 'teleport', 'id': 'a'}),
      isNot(throwsFormatException),
    );
  });

  test('un op mancante, non testo o malformato resta un file rovinato', () {
    expect(() => SceneOp.fromJson({'op': 3}), throwsFormatException);
    expect(() => SceneOp.fromJson({}), throwsFormatException);
    for (final bad in ['', 'Teleport', '9go', 'tele port', 'a' * 33]) {
      expect(
        () => SceneOp.fromJson({'op': bad}),
        throwsFormatException,
        reason: bad,
      );
    }
  });
}
