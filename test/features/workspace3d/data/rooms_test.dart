import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/data/rooms_index.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_look.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Il più piccolo PNG: basta l'intestazione perché lo store lo riconosca.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, //
]);

void main() {
  group('l\'elenco delle stanze', () {
    test('la principale c\'è sempre, per prima; niente doppioni; una '
        'corrente che non c\'è torna la principale', () {
      final index = RoomsIndex(const [
        RoomInfo(id: 'a', name: 'A'),
        RoomInfo(id: 'a', name: 'doppia'),
        RoomInfo(id: 'b', name: 'B'),
      ], current: 'zzz');
      expect([for (final r in index.rooms) r.id], [kMainRoomId, 'a', 'b']);
      expect(index.byId('a')!.name, 'A');
      expect(index.current, kMainRoomId);
      expect(index.withCurrent('b').currentRoom.name, 'B');
    });

    test('al massimo $kMaxRooms stanze', () {
      final index = RoomsIndex([
        for (var i = 0; i < 2 * kMaxRooms; i++) RoomInfo(id: 's$i', name: '$i'),
      ]);
      expect(index.rooms, hasLength(kMaxRooms));
      expect(index.isFull, isTrue);
    });

    test('togliere la corrente riporta alla principale, che non si toglie', () {
      final index = RoomsIndex(const [
        RoomInfo(id: 'a', name: 'A'),
      ], current: 'a');
      final gone = index.without('a');
      expect(gone.current, kMainRoomId);
      expect(gone.rooms, hasLength(1));
      expect(gone.without(kMainRoomId).rooms, hasLength(1));
    });

    test('il JSON torna uguale; una stanza scritta male si salta, un '
        'aspetto o uno sfondo sconosciuti cadono', () {
      final background = '${'a' * 64}.png';
      final index = RoomsIndex([
        const RoomInfo(id: kMainRoomId, look: RoomLookId.notte),
        RoomInfo(
          id: 'sito',
          name: 'Sito',
          projectPath: '/home/u/sito',
          look: RoomLookId.neon,
          background: background,
        ),
      ], current: 'sito');
      final back = RoomsIndex.fromJson(jsonDecode(jsonEncode(index.toJson())));
      expect(back, index);

      final odd = RoomsIndex.fromJson({
        'schemaVersion': 1,
        'current': 'ok',
        'rooms': [
          {'id': '../fuori', 'name': 'x'},
          {'id': 'ok', 'look': 'aurora', 'background': '../../etc/passwd'},
          42,
        ],
      });
      expect([for (final r in odd.rooms) r.id], [kMainRoomId, 'ok']);
      expect(odd.byId('ok')!.look, isNull);
      expect(odd.byId('ok')!.background, isNull);
      expect(odd.current, 'ok');
    });

    test('uno schema più nuovo si rifiuta', () {
      expect(
        () => RoomsIndex.fromJson({'schemaVersion': 99, 'rooms': []}),
        throwsA(isA<RoomsNewerSchema>()),
      );
    });

    test('un id nuovo: dal nome, mai «main», con un numero se è preso', () {
      expect(newRoomId('Sito Vetrina!', {}), 'sito-vetrina');
      expect(newRoomId('Sito Vetrina', {'sito-vetrina'}), 'sito-vetrina-2');
      expect(newRoomId('main', {}), 'stanza');
      expect(newRoomId('日本', {'stanza'}), 'stanza-2');
      expect(isRoomId(newRoomId('x' * 200, {})), isTrue);
    });
  });

  group('lo store', () {
    late Directory home;
    late WorkspaceStore store;
    setUp(() {
      home = Directory.systemTemp.createTempSync('rooms_test');
      store = WorkspaceStore(home: home.path);
    });
    tearDown(() => home.deleteSync(recursive: true));

    WorkspaceState withCube(String id) => WorkspaceState.empty.withUserOp(
      AddEntity(
        SceneEntity(
          id: id,
          components: const [
            Placement(pos: Vec3(2, 0.5, 2)),
            Shape(size: Vec3(1, 1, 1)),
          ],
        ),
      ),
    );

    test('ogni stanza ha i suoi file: la principale dov\'era, le altre in '
        'rooms/<id>/', () async {
      await store.load();
      await store.save(withCube('nella-principale'));
      final room = store.forRoom('sito');
      expect(store.forRoom('sito'), same(room));
      expect(store.forRoom(kMainRoomId), same(store));
      expect((await room.load()).state.user.ops, isEmpty);
      await room.save(withCube('nel-sito'));

      final root = p.join(home.path, '.brainiac', 'workspace3d');
      expect(
        File(p.join(root, 'user.json')).readAsStringSync(),
        contains('nella-principale'),
      );
      expect(
        File(p.join(root, 'rooms', 'sito', 'user.json')).readAsStringSync(),
        allOf(contains('nel-sito'), isNot(contains('nella-principale'))),
      );
      expect(await store.roomFolders(), {'sito'});
      expect(() => store.forRoom('../fuori'), throwsArgumentError);
    });

    test(
      'l\'elenco si salva e si rilegge; rovinato si mette da parte',
      () async {
        expect((await store.loadRooms()).index, RoomsIndex.initial);
        final index = RoomsIndex(const [
          RoomInfo(id: 'a', name: 'A', look: RoomLookId.studio),
        ], current: 'a');
        await store.saveRooms(index);
        final load = await WorkspaceStore(home: home.path).loadRooms();
        expect(load.index, index);
        expect(load.exists, isTrue);

        final file = File(
          p.join(home.path, '.brainiac', 'workspace3d', 'rooms.json'),
        );
        file.writeAsStringSync('{ rotto');
        final spoiled = await store.loadRooms();
        expect(spoiled.index, RoomsIndex.initial);
        expect(spoiled.notices.single, contains('messo da parte'));
        expect(file.existsSync(), isFalse);
        expect(
          file.parent.listSync().map((e) => p.basename(e.path)),
          contains(startsWith('rooms.json.bad-')),
        );
      },
    );

    test('uno sfondo: solo immagini vere, salvato con la sua impronta, '
        'riletto solo col suo nome', () async {
      final name = await store.importBackground(_png);
      expect(isBackgroundName(name), isTrue);
      expect(await store.readBackground(name), _png);
      expect(await store.importBackground(_png), name);
      expect(await store.readBackground('../rooms.json'), isNull);
      expect(await store.readBackground('${'0' * 64}.png'), isNull);
      await expectLater(
        store.importBackground(Uint8List.fromList(utf8.encode('#!/bin/sh'))),
        throwsFormatException,
      );
      expect(
        backgroundKindOf(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
        'jpg',
      );
    });

    test('un elenco che è un collegamento simbolico non si legge né si '
        'scrive', () async {
      final root = Directory(p.join(home.path, '.brainiac', 'workspace3d'))
        ..createSync(recursive: true);
      final target = File(p.join(home.path, 'altrove.json'))
        ..writeAsStringSync('{}');
      Link(p.join(root.path, 'rooms.json')).createSync(target.path);
      final load = await store.loadRooms();
      expect(load.readOnly, isTrue);
      await expectLater(store.saveRooms(RoomsIndex.initial), throwsStateError);
      expect(target.readAsStringSync(), '{}');
    });
  });
}
