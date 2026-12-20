// File di condivisione locali (piano 2026-11-12 del giro dei concorrenti,
// task 7): una creazione in un `.brainiac3d.json` coi suoi modelli dentro.
// Chi lo legge non si fida: ogni impronta si ricalcola, ogni modello
// ripassa dal lettore, le postazioni restano fuori, uno schema più nuovo si
// rifiuta col motivo.
import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_codec.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../assets/glb_fixtures.dart';

void main() {
  final good = cubeGlb(side: 0.5);
  final goodId = sha256.convert(good).toString();
  final other = cubeGlb(side: 0.4, color: const [0, 0, 1, 1]);
  final otherId = sha256.convert(other).toString();

  SceneEntity cube(String id, double x) => SceneEntity(
    id: id,
    name: 'Cubo $id',
    components: [
      Placement(pos: Vec3(x, 0.25, 2.5)),
      const Shape(),
      const Finish(token: HudToken.violet, emissive: 0.3),
      const Label3d('Libri'),
    ],
  );

  SceneEntity mesh(String id, String asset, {String name = 'Vaso'}) =>
      SceneEntity(
        id: id,
        name: name,
        components: [
          const Placement(pos: Vec3(1, 0.25, 2.5)),
          MeshRef(asset),
        ],
      );

  Map<String, Object?> jsonOf(Uint8List bytes) =>
      (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>();

  Uint8List bytesOf(Map<String, Object?> json) =>
      Uint8List.fromList(utf8.encode(jsonEncode(json)));

  test('encodeShare → decodeShare: le stesse entità e gli stessi byte dei '
      'modelli', () {
    final entities = [cube('a', -1), cube('b', 0), mesh('vaso', goodId)];
    final bytes = encodeShare(
      name: 'Scaffale',
      entities: entities,
      models: {goodId: (name: 'Vaso', bytes: good)},
    );
    final json = jsonOf(bytes);
    expect(json['format'], 'brainiac3d');
    expect(json['schemaVersion'], kShareSchemaVersion);

    final read = decodeShare(bytes);
    expect(read.name, 'Scaffale');
    expect(read.entities, entities);
    expect(read.dropped, isEmpty);
    expect(read.models.keys, [goodId]);
    expect(read.models[goodId]!.name, 'Vaso');
    expect(read.models[goodId]!.bytes, good);
    expect(read.models[goodId]!.model.triangles, 12);
  });

  test('una postazione non si esporta', () {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/p',
      agentId: 'x',
    );
    expect(
      () => encodeShare(
        name: 'X',
        entities: [
          SceneEntity(
            id: 'postazione',
            components: [Workstation(agent: ref, body: BodySpec.forAgent(ref))],
          ),
        ],
        models: const {},
      ),
      throwsArgumentError,
    );
  });

  test('schemaVersion 2 → NewerSchemaException, con le parole per la '
      'persona', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    )..['schemaVersion'] = 2;
    expect(
      () => decodeShare(bytesOf(json)),
      throwsA(
        isA<NewerSchemaException>().having((e) => e.version, 'version', 2),
      ),
    );
    expect(
      shareNewerWords(2),
      'Questa creazione è stata salvata da una versione più nuova di '
      'BrainiacPlus (schema 2): aggiorna l\'app per aprirla.',
    );
  });

  test('un altro formato, o non JSON, non è una creazione', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    )..['format'] = 'altro';
    for (final bytes in [
      bytesOf(json),
      Uint8List.fromList(utf8.encode('[1, 2]')),
      Uint8List.fromList([0xff, 0xfe, 0x00]),
    ]) {
      expect(
        () => decodeShare(bytes),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            'Non è una creazione di BrainiacPlus.',
          ),
        ),
      );
    }
  });

  test('un modello coi byte cambiati e la vecchia impronta → fuori, e con '
      'lui l\'entità che lo usa; le altre restano', () {
    final json = jsonOf(
      encodeShare(
        name: 'Scaffale',
        entities: [cube('a', -1), mesh('vaso', goodId)],
        models: {goodId: (name: 'Vaso', bytes: good)},
      ),
    );
    final models = (json['models'] as List).cast<Map<String, Object?>>();
    models.single['glb'] = base64Encode(other);
    final read = decodeShare(bytesOf(json));
    expect(read.entities.map((e) => e.id), ['a']);
    expect(read.models, isEmpty);
    // Una riga per oggetto, con la causa: mai una per il modello.
    expect(read.dropped, [
      '«Vaso» resta fuori: il suo modello è cambiato dopo l\'esportazione.',
    ]);
    expect(otherId, isNot(goodId));
  });

  test('base64 rotto → fuori', () {
    final json = jsonOf(
      encodeShare(
        name: 'Scaffale',
        entities: [mesh('vaso', goodId)],
        models: {goodId: (name: 'Vaso', bytes: good)},
      ),
    );
    (json['models'] as List).cast<Map<String, Object?>>().single['glb'] =
        '%%% non base64';
    final read = decodeShare(bytesOf(json));
    expect(read.entities, isEmpty);
    expect(read.dropped, ['«Vaso» resta fuori: il suo modello è rovinato.']);
  });

  test('un .glb che il lettore rifiuta → fuori col perché del lettore', () {
    final bad = cubeGlb(extra: (j) => j['accessors'] = 'x');
    final badId = sha256.convert(bad).toString();
    String? why;
    try {
      readGlb(bad);
    } on AssetFormatException catch (e) {
      why = e.message;
    }
    expect(why, isNotNull);
    final read = decodeShare(
      encodeShare(
        name: 'Scaffale',
        entities: [
          cube('a', 0),
          mesh('rotto', badId, name: 'Rotto'),
        ],
        models: {badId: (name: 'Rotto', bytes: bad)},
      ),
    );
    expect(read.entities.map((e) => e.id), ['a']);
    final reason = why!.endsWith('.') ? why.substring(0, why.length - 1) : why;
    expect(read.dropped, [
      '«Rotto» resta fuori: il suo modello non si legge ($reason).',
    ]);
  });

  test('un modello che manca nel file → l\'entità resta fuori', () {
    final read = decodeShare(
      encodeShare(
        name: 'Scaffale',
        entities: [cube('a', 0), mesh('vaso', goodId)],
        models: const {},
      ),
    );
    expect(read.entities.map((e) => e.id), ['a']);
    expect(read.dropped, [
      '«Vaso» resta fuori: il suo modello non è nel file.',
    ]);
  });

  test('una postazione nel file → fuori con la frase esatta', () {
    final json = jsonOf(
      encodeShare(name: 'Ufficio', entities: [cube('a', 0)], models: const {}),
    );
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/p',
      agentId: 'ricerca',
    );
    for (final id in ['postazione', 'postazione-2']) {
      (json['entities'] as List).add(
        SceneEntity(
          id: id,
          name: 'Ricerca',
          components: [
            const Placement(pos: Vec3(2, 0.9, 2)),
            Workstation(agent: ref, body: BodySpec.forAgent(ref)),
          ],
        ).toJson(),
      );
    }
    final read = decodeShare(bytesOf(json));
    expect(read.entities.map((e) => e.id), ['a']);
    expect(read.dropped, [
      'Le postazioni non viaggiano: legano gli agenti di questa macchina.',
    ]);
  });

  test('17 entità → FormatException', () {
    final json = jsonOf(
      encodeShare(
        name: 'Troppi',
        entities: [for (var i = 0; i < 16; i++) cube('c$i', 0)],
        models: const {},
      ),
    );
    expect(decodeShare(bytesOf(json)).entities, hasLength(16));
    (json['entities'] as List).add(cube('c16', 0).toJson());
    expect(
      () => decodeShare(bytesOf(json)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'La creazione ha 17 oggetti: al massimo $kShareMaxEntities.',
        ),
      ),
    );
  });

  test('un componente sconosciuto da un file resta fuori, detto; '
      'l\'oggetto resta', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    );
    final entity = (json['entities'] as List).single as Map;
    (entity['components'] as List).add({
      'kind': 'teleport',
      'blob': 'x' * 100000,
    });
    final read = decodeShare(bytesOf(json));
    final e = read.entities.single;
    expect(e.components.values.whereType<UnknownComponent>(), isEmpty);
    expect(e.get<Shape>(), isNotNull);
    expect(read.dropped, [
      'Di «Cubo a» resta fuori quello che questa versione non conosce '
          '(teleport).',
    ]);
  });

  test('un oggetto fatto solo di cose sconosciute resta fuori', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    );
    (json['entities'] as List).add({
      'id': 'b',
      'name': 'Strano',
      'components': [
        {'kind': 'teleport'},
      ],
    });
    final read = decodeShare(bytesOf(json));
    expect(read.entities.map((e) => e.id), ['a']);
    expect(read.dropped.single, contains('«Strano» è fatto solo di cose'));
  });

  test('una scritta perde il bidi, come i nomi', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    );
    final entity = (json['entities'] as List).single as Map;
    for (final c in entity['components'] as List) {
      if ((c as Map)['kind'] == 'label') c['text'] = '\u202Eevil\u2066x\u2069';
    }
    final read = decodeShare(bytesOf(json));
    expect(read.entities.single.get<Label3d>()!.text, 'evilx');
  });

  test('un oggetto rovinato resta fuori, gli altri no; nomi puliti', () {
    final json = jsonOf(
      encodeShare(name: 'X', entities: [cube('a', 0)], models: const {}),
    );
    json['name'] = '\u202EScaffale\u0007';
    (json['entities'] as List).add({'name': 'Rotto', 'components': 3});
    final read = decodeShare(bytesOf(json));
    expect(read.name, 'Scaffale');
    expect(read.entities.map((e) => e.id), ['a']);
    expect(read.dropped, hasLength(1));
    expect(read.dropped.single, startsWith('L\'oggetto «Rotto» è rovinato'));
    expect(read.dropped.single, endsWith(': resta fuori.'));
  });

  test('oltre kShareMaxBytes non si decodifica', () {
    expect(kShareMaxBytes, 48 * 1024 * 1024);
    expect(
      shareTooBigWords(50 * 1024 * 1024),
      'Il file è troppo grande (50,0 MB, al massimo 48).',
    );
    expect(
      () => decodeShare(Uint8List(kShareMaxBytes + 1)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'Il file è troppo grande (48,0 MB, al massimo 48).',
        ),
      ),
    );
  });

  test('la domanda dell\'anteprima e il nome del file', () {
    expect(
      shareQuestion('Sedia', 1),
      'Mettere «Sedia» nella stanza? (1 oggetto)',
    );
    expect(
      shareQuestion('Sedia', 3),
      'Mettere «Sedia» nella stanza? (3 oggetti)',
    );
    expect(shareFileName('Sedia d\'angolo!'), 'sedia-d-angolo.brainiac3d.json');
    expect(shareFileName('***'), 'creazione.brainiac3d.json');
  });

  test('due oggetti con lo stesso modello rovinato: due righe, una per '
      'oggetto, col nome di ciascuno', () {
    final json = jsonOf(
      encodeShare(
        name: 'Scaffale',
        entities: [
          mesh('vaso', goodId),
          mesh('anfora', goodId, name: 'Anfora'),
        ],
        models: {goodId: (name: 'Vaso', bytes: good)},
      ),
    );
    (json['models'] as List).cast<Map<String, Object?>>().single['glb'] =
        base64Encode(other);
    final read = decodeShare(bytesOf(json));
    expect(read.entities, isEmpty);
    expect(read.dropped, [
      '«Vaso» resta fuori: il suo modello è cambiato dopo l\'esportazione.',
      '«Anfora» resta fuori: il suo modello è cambiato dopo l\'esportazione.',
    ]);
  });
}
