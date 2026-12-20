import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_codec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart'
    show kNameMax;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const ricerca = AgentRef(
  kind: AgentRefKind.project,
  projectPath: '/ws/rete7',
  agentId: 'ricerca',
);

/// Allunga [file] fino a [toBytes] con spazi in coda: resta JSON valido,
/// solo enorme, e non passa dalla memoria come lista di interi.
void padWithSpaces(File file, int toBytes) {
  final missing = toBytes - file.lengthSync();
  final raf = file.openSync(mode: FileMode.append);
  try {
    raf.writeFromSync(Uint8List(missing)..fillRange(0, missing, 0x20));
  } finally {
    raf.closeSync();
  }
}

void main() {
  late Directory home;
  late WorkspaceStore store;
  final clock = DateTime.utc(2026, 11, 11, 20);

  setUp(() {
    home = Directory.systemTemp.createTempSync('ws3d_store_');
    store = WorkspaceStore(home: home.path, now: () => clock);
  });
  tearDown(() => home.deleteSync(recursive: true));

  String root() => p.join(home.path, '.brainiac', 'workspace3d');

  final lamp = SceneEntity(
    id: 'lampada',
    components: const [
      Placement(pos: Vec3(2.5, 0.25, 2.5)),
      Shape(),
    ],
  );
  SceneLayer agent(String id) => SceneLayer(
    id: id,
    origin: const AgentOrigin(runId: 'r1', model: 'llamacpp · qwen'),
    reason: 'una lampada',
    ops: [AddEntity(lamp)],
  );

  test('nessuna cartella: la stanza base, e nessun file scritto', () async {
    final load = await store.load();
    expect(load.state.agentLayers, isEmpty);
    expect(load.state.user.ops, isEmpty);
    expect(load.notices, isEmpty);
    expect(load.readOnly, isFalse);
    expect(Directory(root()).existsSync(), isFalse);
  });

  test('salva e rilegge uguale, strati spenti compresi', () async {
    final state = WorkspaceState.empty
        .accept(agent('a1'))
        .accept(agent('a2'))
        .toggle('a2', false)
        .withUserOp(const SetComponent('lampada', Label3d('ciao')));
    await store.save(state);

    final load = await WorkspaceStore(home: home.path).load();
    expect(load.notices, isEmpty);
    expect(load.state.seq, state.seq);
    expect(load.state.agentLayers.map((l) => l.id), ['a1', 'a2']);
    expect(load.state.agentLayers[1].enabled, isFalse);
    expect(resolve(load.state).hash, resolve(state).hash);
    // Il file dello strato è immutabile: lo spegnimento sta nell'indice.
    final file = jsonDecode(
      File(p.join(root(), 'layers', 'a2.json')).readAsStringSync(),
    );
    expect((file as Map)['layer'], isNot(contains('enabled')));
  });

  test('un file rovinato si mette da parte, mai cancellato, e la stanza '
      'riparte da quello che resta', () async {
    await store.save(
      WorkspaceState.empty.accept(agent('a1')).withUserOp(AddEntity(lamp)),
    );
    final user = File(p.join(root(), 'user.json'));
    user.writeAsStringSync(
      '{"schemaVersion": 1, "layer": {"id": "user", "orig',
    );

    final load = await store.load();
    expect(load.readOnly, isFalse);
    expect(load.state.user.ops, isEmpty);
    expect(load.state.agentLayers.single.id, 'a1');
    final notice = load.notices.single;
    expect(notice, startsWith('Il file delle tue modifiche era rovinato'));
    expect(
      notice,
      endsWith(
        ': l\'ho messo da parte come '
        'user.json.bad-${clock.millisecondsSinceEpoch}. La stanza riparte '
        'senza quelle modifiche; il file vecchio resta lì.',
      ),
    );
    expect(user.existsSync(), isFalse);
    final bad = File('${user.path}.bad-${clock.millisecondsSinceEpoch}');
    expect(bad.readAsStringSync(), contains('"orig'));
  });

  group('il tetto ai file letti', () {
    test('un user.json e uno strato oltre il tetto: messi da parte come '
        'rovinati, con un avviso, gli altri restano', () async {
      await store.save(
        WorkspaceState.empty
            .accept(agent('a1'))
            .accept(agent('a2'))
            .withUserOp(AddEntity(lamp)),
      );
      final user = File(p.join(root(), 'user.json'));
      final layer = File(p.join(root(), 'layers', 'a1.json'));
      padWithSpaces(user, kMaxStoreJsonBytes + 1);
      padWithSpaces(layer, kMaxStoreJsonBytes + 1);

      final load = await store.load();
      expect(load.readOnly, isFalse);
      expect(load.state.user.ops, isEmpty);
      expect(load.state.agentLayers.map((l) => l.id), ['a2']);
      final ms = clock.millisecondsSinceEpoch;
      expect(load.notices, hasLength(2));
      expect(
        load.notices,
        contains(
          'Il file delle tue modifiche è troppo grande (più di 96 MB): '
          'l\'ho messo da parte come user.json.bad-$ms. La stanza riparte '
          'senza quelle modifiche; il file vecchio resta lì.',
        ),
      );
      expect(
        load.notices,
        contains(
          allOf(
            startsWith('Lo strato «a1» è troppo grande (più di 96 MB)'),
            contains('a1.json.bad-$ms'),
          ),
        ),
      );
      expect(user.existsSync(), isFalse);
      expect(layer.existsSync(), isFalse);
      expect(File('${user.path}.bad-$ms').lengthSync(), kMaxStoreJsonBytes + 1);
      expect(
        File('${layer.path}.bad-$ms').lengthSync(),
        kMaxStoreJsonBytes + 1,
      );
    });

    // Il caso peggiore che lo store stesso può scrivere: uno strato al
    // massimo delle modifiche (kMaxLayerOps, i figli dei lotti contati uno
    // per uno), ognuna la più grande che i controlli ammettono, salvata
    // con save() nel formato di sempre (JSON indentato). Deve stare sotto
    // il tetto, con margine: altrimenti la stanza della persona finirebbe
    // in `.bad-*` da sola.
    // Il carattere che costa di più nel file: un surrogato da solo, che
    // il JSON scrive come \udXXX, 6 byte per unità; i controlli dei
    // testi (nomi, scritte, etichette, percorsi) lo ammettono.
    const worst = '\uD800';
    String text(int units) => worst * units;
    // Numeri che si scrivono con 17 cifre significative.
    const n = 0.12345678901234566;
    const tiny = -1.2345678901234568e-300;
    final tile = 't' * 64;
    final asset = 'a' * 64;
    SceneEntity entity(int i) => SceneEntity(
      id: 'x${i.toRadixString(36).padLeft(39, '0')}',
      name: text(kNameMax),
      components: [
        const Placement(
          pos: Vec3(
            -3.1234567890123457,
            1.2345678901234567,
            2.9876543210987654,
          ),
          rotY: tiny,
          scale: 0.9876543210987654,
        ),
        const Shape(shape: ShapeKind.cylinder, size: Vec3(n, n, n)),
        const Finish(token: HudToken.violetSoft, emissive: n),
        MeshRef(asset),
        WallPanel(tile, wall: Wall.right, width: 1.2345678901234567),
        Label3d(text(80)),
        Furniture(
          size: const Vec3(
            0.8123456789012345,
            0.4123456789012345,
            0.4123456789012345,
          ),
          parts: [
            for (var k = 0; k < kFurnitureMaxParts; k++)
              FurniturePart(
                shape: ShapeKind.cylinder,
                size: const Vec3(0.09123456789012345, n, n),
                offset: Vec3(-0.35123456789012345 + k * 0.1, tiny, tiny),
                token: HudToken.violetSoft,
                emissive: n,
              ),
          ],
        ),
        Workstation(
          agent: AgentRef(
            kind: AgentRefKind.project,
            projectPath: '/${text(AgentRef.maxPathChars - 1)}',
            agentId: 'a' * AgentRef.maxIdChars,
          ),
          body: const BodySpec(
            archetype: BodyArchetype.humanoid,
            head: BodyHead.visor,
            primary: HudToken.violetSoft,
            secondary: HudToken.violetSoft,
            accent: HudToken.violetSoft,
            accessories: {BodyAccessory.headphones, BodyAccessory.glasses},
            stature: 0.8123456789012345,
          ),
          desk: DeskStyle.floating,
        ),
      ],
    );
    // Ogni modifica nel suo lotto: l'etichetta pesa in più.
    SceneOp op(int i) => GroupOp(text(kGroupLabelMax), [AddEntity(entity(i))]);

    Future<int> savedSize(int ops) async {
      await store.save(
        WorkspaceState(
          user: SceneLayer(
            id: 'user',
            origin: const UserOrigin(),
            ops: [for (var i = 0; i < ops; i++) op(i)],
          ),
        ),
      );
      return File(p.join(root(), 'user.json')).lengthSync();
    }

    // Senza scrivere 60 MB: ogni modifica pesa uguale (id della stessa
    // lunghezza), quindi il file cresce di un passo fisso a modifica e lo
    // strato pieno si ricava da 1, 2 e 3 modifiche. Il conto dà
    // 60 775 122 byte (58,0 MiB) per kMaxLayerOps modifiche.
    test(
      'lo strato più grande che si può salvare sta sotto il tetto',
      () async {
        expect(utf8.encode(jsonEncode(worst)).length - 2, 6);
        // La modifica è ammessa dai controlli della persona.
        expect(
          validateOps(
            WorkspaceState.empty,
            [op(0)],
            fromAgent: false,
            tileTypes: {tile},
            assets: {asset: const AssetShape(Vec3(n, n, n), 12)},
          ),
          isEmpty,
        );

        final s1 = await savedSize(1);
        final s2 = await savedSize(2);
        final s3 = await savedSize(3);
        expect(s3 - s2, s2 - s1);
        final full = s1 + (kMaxLayerOps - 1) * (s2 - s1);
        expect(full, 60775122);
        expect(full, lessThan(kMaxStoreJsonBytes * 2 ~/ 3));
        expect(kMaxStoreJsonBytes, 96 * 1024 * 1024);
      },
    );

    // Il giro intero, 60 MB scritti e riletti: secondi e mezzo giga di
    // memoria, quindi fuori dal gate (tag perf). Conferma il conto lineare.
    test('lo strato più grande, scritto e riletto davvero', () async {
      final size = await savedSize(kMaxLayerOps);
      expect(size, 60775122);
      final load = await store.load();
      expect(load.notices, isEmpty);
      expect(load.state.user.ops, hasLength(kMaxLayerOps));
    }, tags: ['perf']);

    test('un user.json esattamente al tetto si legge', () async {
      await store.save(WorkspaceState.empty.withUserOp(AddEntity(lamp)));
      final user = File(p.join(root(), 'user.json'));
      padWithSpaces(user, kMaxStoreJsonBytes);
      final load = await store.load();
      expect(load.notices, isEmpty);
      expect(load.state.user.ops, hasLength(1));
      expect(user.lengthSync(), kMaxStoreJsonBytes);
    });
  });

  test('uno strato con dati sbagliati si salta, gli altri restano', () async {
    await store.save(
      WorkspaceState.empty.accept(agent('a1')).accept(agent('a2')),
    );
    File(p.join(root(), 'layers', 'a1.json')).writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'layer': {
          'id': 'a1',
          'origin': {'type': 'agent'},
        },
      }),
    );
    final load = await store.load();
    expect(load.state.agentLayers.map((l) => l.id), ['a2']);
    expect(load.notices.single, contains('Lo strato «a1» era rovinato'));
    expect(
      load.notices.single,
      contains('l\'ho messo da parte come a1.json.bad-'),
    );
    expect(load.notices.single, endsWith('il file vecchio resta lì.'));
  });

  test(
    'un indice che nomina uno strato che manca, o con un nome pericoloso',
    () async {
      Directory(root()).createSync(recursive: true);
      File(p.join(root(), 'state.json')).writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'seq': 3,
          'layers': [
            {'id': 'manca'},
            {'id': '../../etc/passwd'},
          ],
        }),
      );
      final load = await store.load();
      expect(load.state.agentLayers, isEmpty);
      expect(load.state.seq, 3);
      expect(load.notices, [
        contains('«manca» manca'),
        contains('nome non valido'),
      ]);
    },
  );

  test('un file di una versione più nuova: sola lettura, file intatto, '
      'salvare è rifiutato', () async {
    Directory(root()).createSync(recursive: true);
    final index = File(p.join(root(), 'state.json'));
    const newer = '{"schemaVersion": 7, "seq": 1, "layers": []}';
    index.writeAsStringSync(newer);

    final load = await store.load();
    expect(load.readOnly, isTrue);
    expect(load.state.agentLayers, isEmpty);
    expect(load.notices.single, contains('versione più nuova (schema 7'));
    expect(index.readAsStringSync(), newer);
    await expectLater(store.save(WorkspaceState.empty), throwsStateError);
    expect(index.readAsStringSync(), newer);
  });

  test(
    'un collegamento simbolico al posto della cartella: rifiutato',
    () async {
      final elsewhere = Directory.systemTemp.createTempSync('ws3d_elsewhere_');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      Directory(p.join(home.path, '.brainiac')).createSync();
      Link(root()).createSync(elsewhere.path);

      final load = await store.load();
      expect(load.readOnly, isTrue);
      expect(load.notices.single, contains('collegamento simbolico'));
      await expectLater(store.save(WorkspaceState.empty), throwsStateError);
      expect(elsewhere.listSync(), isEmpty);
    },
  );

  test('un collegamento simbolico al posto di un file: ignorato, e non si '
      'scrive attraverso', () async {
    final target = File(p.join(home.path, 'segreto.json'))
      ..writeAsStringSync('{}');
    Directory(root()).createSync(recursive: true);
    Link(p.join(root(), 'user.json')).createSync(target.path);

    final load = await store.load();
    expect(load.readOnly, isTrue);
    expect(load.notices.single, contains('collegamento simbolico'));
    // Un altro store, senza lettura prima: la scrittura stessa lo rifiuta.
    await expectLater(
      WorkspaceStore(home: home.path).save(WorkspaceState.empty),
      throwsA(isA<FileSystemException>()),
    );
    expect(target.readAsStringSync(), '{}');
  });

  test('due salvataggi insieme arrivano in ordine', () async {
    final a = WorkspaceState.empty.withUserOp(AddEntity(lamp));
    final b = a.withUserOp(const SetComponent('lampada', Label3d('b')));
    await Future.wait([store.save(a), store.save(b)]);
    final load = await store.load();
    expect(load.state.seq, b.seq);
    expect(load.state.user.ops, hasLength(2));
  });

  test(
    'uno strato con un id da non usare come nome di file non si salva',
    () async {
      final state = WorkspaceState.empty.accept(
        SceneLayer(id: '../x', origin: const UserOrigin()),
      );
      await expectLater(store.save(state), throwsArgumentError);
    },
  );

  test('la cronologia aggiunge una riga JSON per evento', () async {
    await store.log(
      seq: 1,
      author: 'user',
      reason: 'prova',
      event: {'op': 'add'},
    );
    await store.log(
      seq: 2,
      author: 'agent:r1',
      reason: 'altra',
      event: {'op': 'remove'},
    );
    final lines = File(p.join(root(), 'oplog.jsonl')).readAsLinesSync();
    expect(lines, hasLength(2));
    final first = jsonDecode(lines.first) as Map;
    expect(first['seq'], 1);
    expect(first['author'], 'user');
    expect(first['at'], '2026-11-11T20:00:00.000Z');
    expect((jsonDecode(lines.last) as Map)['event'], {'op': 'remove'});
  });

  group('codec', () {
    test('migrate', () {
      expect(migrate({'schemaVersion': 1}), {'schemaVersion': 1});
      expect(() => migrate({}), throwsFormatException);
      expect(() => migrate({'schemaVersion': 0}), throwsFormatException);
      expect(
        () => migrate({'schemaVersion': 3}),
        throwsA(isA<NewerSchemaException>()),
      );
    });

    test('indice malformato', () {
      for (final bad in [
        {'schemaVersion': 1, 'seq': -1},
        {'schemaVersion': 1, 'layers': 'x'},
        {
          'schemaVersion': 1,
          'layers': [1],
        },
        {
          'schemaVersion': 1,
          'layers': [
            {'id': 'a', 'enabled': 'no'},
          ],
        },
      ]) {
        expect(() => decodeIndex(bad), throwsFormatException, reason: '$bad');
      }
      expect(() => decodeLayer({'schemaVersion': 1}), throwsFormatException);
    });

    test('nomi di strato sicuri', () {
      expect(isSafeLayerId('a1-run-20261111'), isTrue);
      expect(isSafeLayerId('user'), isFalse);
      expect(isSafeLayerId('../x'), isFalse);
      expect(isSafeLayerId('A'), isFalse);
    });

    test('la fixture v1 si legge', () {
      final fixture = File('test/features/workspace3d/fixtures/layer_v1.json');
      final layer = decodeLayer(jsonDecode(fixture.readAsStringSync()));
      expect(layer.id, 'a-lampada');
      expect(layer.ops, hasLength(2));
      expect((layer.origin as AgentOrigin).model, 'llamacpp · qwen3.8-27b');
    });
  });

  group('lettore tollerante', () {
    String fixture(String name) =>
        File('test/features/workspace3d/fixtures/$name').readAsStringSync();

    test(
      'un\'op futura: sola lettura, il file resta dov\'è, niente .bad',
      () async {
        Directory(root()).createSync(recursive: true);
        final user = File(p.join(root(), 'user.json'));
        final bytes = utf8.encode(fixture('user_future_op.json'));
        user.writeAsBytesSync(bytes);

        final load = await store.load();
        expect(load.readOnlyReason, ReadOnlyReason.newerOp);
        expect(load.state.user.ops, isEmpty);
        expect(
          load.notices.single,
          'Il file delle tue modifiche contiene una modifica che questa '
          'versione non conosce («teleport»): la stanza resta in sola lettura '
          'e il file resta dov\'è.',
        );
        expect(
          Directory(root()).listSync().map((f) => p.basename(f.path)),
          isNot(contains(contains('.bad-'))),
        );
        expect(user.readAsBytesSync(), bytes);

        await expectLater(
          store.save(WorkspaceState.empty.withUserOp(AddEntity(lamp))),
          throwsStateError,
        );
        expect(user.readAsBytesSync(), bytes);
      },
    );

    test('un\'op futura in uno strato dell\'agente: sola lettura', () async {
      await store.save(WorkspaceState.empty.accept(agent('a1')));
      final layer = File(p.join(root(), 'layers', 'a1.json'));
      final json = jsonDecode(layer.readAsStringSync()) as Map;
      ((json['layer'] as Map)['ops'] as List).add({'op': 'glow', 'id': 'x'});
      json['schemaVersion'] = 2;
      layer.writeAsStringSync(jsonEncode(json));
      final before = layer.readAsBytesSync();

      final load = await WorkspaceStore(home: home.path).load();
      expect(load.readOnlyReason, ReadOnlyReason.newerOp);
      expect(load.notices.single, contains('«glow»'));
      expect(load.notices.single, startsWith('Lo strato «a1» contiene'));
      expect(layer.readAsBytesSync(), before);
    });

    test('newerSchema vince su newerOp', () async {
      Directory(p.join(root(), 'layers')).createSync(recursive: true);
      File(
        p.join(root(), 'user.json'),
      ).writeAsStringSync(fixture('user_future_op.json'));
      File(p.join(root(), 'state.json')).writeAsStringSync(
        jsonEncode({'schemaVersion': 9, 'seq': 1, 'layers': []}),
      );
      final load = await store.load();
      expect(load.readOnlyReason, ReadOnlyReason.newerSchema);
      expect(load.notices, hasLength(2));
    });

    test('la fixture v2 con un rename si legge col nome nuovo', () async {
      Directory(root()).createSync(recursive: true);
      File(
        p.join(root(), 'user.json'),
      ).writeAsStringSync(fixture('user_v2_rename.json'));
      final load = await store.load();
      expect(load.readOnly, isFalse);
      expect(load.notices, isEmpty);
      expect(load.state.user.ops.last, isA<RenameEntity>());
      expect(resolve(load.state).entities['cubo']!.name, 'Faro');
    });

    test('un rename si salva con lo schema 2, il resto con la 1', () async {
      await store.save(
        WorkspaceState.empty
            .accept(agent('a1'))
            .withUserOp(const RenameEntity('lampada', 'Faro')),
      );
      Map<String, Object?> read(String rel) =>
          jsonDecode(File(p.join(root(), rel)).readAsStringSync())
              as Map<String, Object?>;
      expect(read('user.json')['schemaVersion'], 2);
      expect(read(p.join('layers', 'a1.json'))['schemaVersion'], 1);
      expect(read('state.json')['schemaVersion'], 1);
      // Una build di prima, che legge fino alla 1, lo vede «più nuovo».
      expect(
        () => migrate(read('user.json'), readsUpTo: 1),
        throwsA(isA<NewerSchemaException>()),
      );
      final back = await WorkspaceStore(home: home.path).load();
      expect(resolve(back.state).entities['lampada']!.name, 'Faro');
    });
  });

  test(
    'un byte non UTF-8 è un file rovinato, non una stanza bloccata',
    () async {
      await store.save(
        WorkspaceState.empty.accept(agent('a1')).withUserOp(AddEntity(lamp)),
      );
      File(p.join(root(), 'user.json')).writeAsBytesSync([0xFF]);
      final load = await store.load();
      expect(load.readOnly, isFalse);
      expect(load.state.agentLayers.single.id, 'a1');
      expect(load.notices.single, contains('rovinato'));
      expect(
        Directory(root()).listSync().map((f) => p.basename(f.path)),
        contains(startsWith('user.json.bad-')),
      );
    },
  );

  test('uno strato che dice di essere un altro, o che si dice della '
      'persona o della base, si mette da parte', () async {
    await store.save(
      WorkspaceState.empty.accept(agent('a1')).accept(agent('a2')),
    );
    File(
      p.join(root(), 'layers', 'a1.json'),
    ).writeAsStringSync(jsonEncode(encodeLayer(agent('a2'))));
    File(p.join(root(), 'layers', 'a2.json')).writeAsStringSync(
      jsonEncode(encodeLayer(SceneLayer(id: 'a2', origin: const BaseOrigin()))),
    );
    final load = await store.load();
    expect(load.state.agentLayers, isEmpty);
    expect(load.notices, [
      contains('dice di essere «a2»'),
      contains('non è uno strato dell\'agente'),
    ]);
    // E salvare di nuovo funziona.
    await store.save(load.state);
  });

  test('le modifiche della persona devono essere della persona', () async {
    Directory(root()).createSync(recursive: true);
    File(p.join(root(), 'user.json')).writeAsStringSync(
      jsonEncode(
        encodeLayer(
          SceneLayer(
            id: 'user',
            origin: const BaseOrigin(),
            ops: const [RemoveEntity('core')],
          ),
        ),
      ),
    );
    final load = await store.load();
    expect(load.state.user.ops, isEmpty);
    expect(load.notices.single, contains('non è lo strato della persona'));
  });

  test('uno strato due volte nell\'indice si carica una volta', () async {
    await store.save(WorkspaceState.empty.accept(agent('a1')));
    File(p.join(root(), 'state.json')).writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'layers': [
          {'id': 'a1'},
          {'id': 'a1'},
        ],
      }),
    );
    final load = await store.load();
    expect(load.state.agentLayers, hasLength(1));
    expect(load.notices.single, contains('due volte'));
    await expectLater(
      store.save(WorkspaceState(agentLayers: [agent('a1'), agent('a1')])),
      throwsArgumentError,
    );
  });

  test(
    'una cartella layers/ collegata altrove non si legge e non si sposta',
    () async {
      final elsewhere = Directory.systemTemp.createTempSync('ws3d_layers_');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      File(p.join(elsewhere.path, 'a1.json')).writeAsStringSync('rotto');
      Directory(root()).createSync(recursive: true);
      Link(p.join(root(), 'layers')).createSync(elsewhere.path);
      File(p.join(root(), 'state.json')).writeAsStringSync(
        jsonEncode({
          'schemaVersion': 1,
          'layers': [
            {'id': 'a1'},
          ],
        }),
      );
      final load = await store.load();
      expect(load.readOnly, isTrue);
      expect(load.notices.single, contains('collegamento simbolico'));
      expect(File(p.join(elsewhere.path, 'a1.json')).existsSync(), isTrue);
    },
  );

  group('la causa della sola lettura', () {
    test('una stanza normale: nessuna', () async {
      await store.save(WorkspaceState.empty.withUserOp(AddEntity(lamp)));
      final load = await WorkspaceStore(home: home.path).load();
      expect(load.readOnlyReason, isNull);
      expect(load.readOnly, isFalse);
    });

    test('le tue modifiche scritte da una versione più nuova', () async {
      await store.save(WorkspaceState.empty.withUserOp(AddEntity(lamp)));
      final user = File(p.join(root(), 'user.json'));
      final json = jsonDecode(user.readAsStringSync()) as Map;
      user.writeAsStringSync(jsonEncode({...json, 'schemaVersion': 3}));

      final load = await WorkspaceStore(home: home.path).load();
      expect(load.readOnlyReason, ReadOnlyReason.newerSchema);
      expect(load.readOnly, isTrue);
    });

    test('la cartella della stanza è un collegamento simbolico', () async {
      final elsewhere = Directory.systemTemp.createTempSync('ws3d_reason_');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      Directory(p.join(home.path, '.brainiac')).createSync();
      Link(root()).createSync(elsewhere.path);

      final load = await store.load();
      expect(load.readOnlyReason, ReadOnlyReason.symlink);
    });

    test('il collegamento vince su uno schema più nuovo', () async {
      final target = File(p.join(home.path, 'altro.json'))
        ..writeAsStringSync('{}');
      Directory(root()).createSync(recursive: true);
      File(
        p.join(root(), 'state.json'),
      ).writeAsStringSync('{"schemaVersion": 7, "seq": 1, "layers": []}');
      Link(p.join(root(), 'user.json')).createSync(target.path);

      final load = await store.load();
      expect(load.readOnlyReason, ReadOnlyReason.symlink);
    });
  });

  group('«Il mio catalogo»', () {
    String catalog() => p.join(root(), 'catalog.json');
    CatalogItem item(String id) =>
        templateOf(lamp, id: id, name: 'Lampada $id', now: clock)!;

    test('nessun file: vuoto, e niente scritto finché non si salva', () async {
      final load = await store.loadCatalog();
      expect(load.items, isEmpty);
      expect(load.notices, isEmpty);
      expect(load.readOnly, isFalse);
      expect(File(catalog()).existsSync(), isFalse);
    });

    test('salva e rilegge uguale', () async {
      await store.loadCatalog();
      await store.saveCatalog([item('a'), item('b')]);
      final load = await WorkspaceStore(home: home.path).loadCatalog();
      expect(load.items, [item('a'), item('b')]);
      expect(load.notices, isEmpty);
      final json = jsonDecode(File(catalog()).readAsStringSync()) as Map;
      expect(json['schemaVersion'], 1);
    });

    test(
      'rovinato: messo da parte come .bad-, riparte vuoto, un avviso',
      () async {
        Directory(root()).createSync(recursive: true);
        File(catalog()).writeAsStringSync('{"schemaVersion": 1, "ite');

        final load = await store.loadCatalog();
        expect(load.items, isEmpty);
        expect(load.readOnly, isFalse);
        final bad = 'catalog.json.bad-${clock.millisecondsSinceEpoch}';
        expect(File(p.join(root(), bad)).existsSync(), isTrue);
        expect(File(catalog()).existsSync(), isFalse);
        expect(
          load.notices.single,
          startsWith('«Il mio catalogo» era rovinato'),
        );
        expect(
          load.notices.single,
          endsWith(': l\'ho messo da parte come $bad. Riparte vuoto.'),
        );
        // Si salva di nuovo.
        await store.saveCatalog([item('a')]);
        expect(File(catalog()).existsSync(), isTrue);
      },
    );

    test(
      'oltre il tetto: messo da parte come rovinato, riparte vuoto',
      () async {
        await store.loadCatalog();
        await store.saveCatalog([item('a')]);
        final file = File(catalog());
        padWithSpaces(file, kMaxStoreJsonBytes + 1);

        final load = await store.loadCatalog();
        expect(load.items, isEmpty);
        expect(load.readOnly, isFalse);
        final bad = 'catalog.json.bad-${clock.millisecondsSinceEpoch}';
        expect(
          load.notices.single,
          '«Il mio catalogo» è troppo grande (più di 96 MB): l\'ho messo da '
          'parte come $bad. Riparte vuoto.',
        );
        expect(File(p.join(root(), bad)).lengthSync(), kMaxStoreJsonBytes + 1);
        expect(file.existsSync(), isFalse);
      },
    );

    test('una voce saltata non si perde: il primo salvataggio copia il '
        'file com\'era in .bad-, poi lo riscrive', () async {
      Directory(root()).createSync(recursive: true);
      final json = encodeCatalog([item('libri')]);
      // Una voce che questa app non sa leggere (una forma di una versione
      // futura, o un file scritto a mano).
      (json['items']! as List).add({
        ...item('cono').toJson(),
        'name': 'Cono',
        'entity': {'id': 'cono', 'components': 'x'},
      });
      final original = jsonEncode(json);
      File(catalog()).writeAsStringSync(original);

      final load = await store.loadCatalog();
      expect(load.items, [item('libri')]);
      expect(load.skipped, 1);
      expect(load.readOnly, isFalse);
      expect(load.notices.first, contains('«Cono»'));
      expect(load.notices.last, contains('copio da parte'));

      await store.saveCatalog([item('libri'), item('nuova')]);
      final bad = File(
        p.join(root(), 'catalog.json.bad-${clock.millisecondsSinceEpoch}'),
      );
      expect(bad.readAsStringSync(), original);
      final now = jsonDecode(File(catalog()).readAsStringSync()) as Map;
      expect((now['items'] as List).map((i) => (i as Map)['id']), [
        'libri',
        'nuova',
      ]);

      // Una volta sola: il file nuovo non ha più voci saltate.
      bad.deleteSync();
      await store.saveCatalog([item('libri')]);
      expect(bad.existsSync(), isFalse);
    });

    test('uno schema più nuovo: sola lettura, file intatto', () async {
      Directory(root()).createSync(recursive: true);
      const newer = '{"schemaVersion": 2, "items": []}';
      File(catalog()).writeAsStringSync(newer);

      final load = await store.loadCatalog();
      expect(load.readOnly, isTrue);
      expect(load.notices.single, contains('versione più nuova'));
      await expectLater(store.saveCatalog([item('a')]), throwsStateError);
      expect(File(catalog()).readAsStringSync(), newer);
    });

    test('catalog.json è un collegamento simbolico: sola lettura, e il '
        'bersaglio non cambia', () async {
      final target = File(p.join(home.path, 'segreto.json'))
        ..writeAsStringSync('{}');
      Directory(root()).createSync(recursive: true);
      Link(catalog()).createSync(target.path);

      final load = await store.loadCatalog();
      expect(load.readOnly, isTrue);
      expect(load.notices.single, contains('collegamento simbolico'));
      await expectLater(store.saveCatalog([item('a')]), throwsStateError);
      // Anche uno store che non l'ha letto non scrive attraverso.
      final other = WorkspaceStore(home: home.path);
      await expectLater(other.saveCatalog([item('a')]), throwsStateError);
      expect(target.readAsStringSync(), '{}');
    });

    test('non si salva una postazione, né oltre $kCatalogMax voci', () async {
      await store.loadCatalog();
      await expectLater(
        store.saveCatalog([for (var i = 0; i <= kCatalogMax; i++) item('c$i')]),
        throwsArgumentError,
      );
      final seat = CatalogItem(
        id: 'ricerca',
        name: 'Ricerca',
        savedAt: clock,
        entity: SceneEntity(
          id: 'ricerca',
          components: [
            Workstation(agent: ricerca, body: BodySpec.forAgent(ricerca)),
          ],
        ),
      );
      await expectLater(store.saveCatalog([seat]), throwsArgumentError);
      expect(File(catalog()).existsSync(), isFalse);
    });
  });
}
