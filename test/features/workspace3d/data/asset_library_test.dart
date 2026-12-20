import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/assets/asset_info.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../assets/glb_fixtures.dart';

void main() {
  late Directory home;
  late WorkspaceStore store;
  final clock = DateTime.utc(2026, 11, 12, 9);

  setUp(() {
    home = Directory.systemTemp.createTempSync('ws3d_assets_');
    store = WorkspaceStore(home: home.path, now: () => clock);
  });
  tearDown(() => home.deleteSync(recursive: true));

  String assets() => p.join(home.path, '.brainiac', 'workspace3d', 'assets');

  test(
    'import: file per impronta, voce nel manifest, una volta sola',
    () async {
      final bytes = cubeGlb(side: 2);
      final id = sha256.convert(bytes).toString();
      final first = await store.importAsset(bytes, '/home/x/Lampada_Blu.glb');
      expect(first.info.id, id);
      expect(first.info.name, 'Lampada Blu');
      expect(first.info.triangles, 12);
      expect(first.info.size, const Vec3(2, 2, 2));
      expect(first.model.triangles, 12);
      expect(File(p.join(assets(), '$id.glb')).readAsBytesSync(), bytes);

      final again = await store.importAsset(bytes, 'altro-nome.glb');
      expect(again.info.name, 'Lampada Blu');
      final lib = await store.loadAssets();
      expect(lib.assets.map((a) => a.id), [id]);
      expect(lib.notices, isEmpty);
    },
  );

  test('un file che non va non lascia niente sul disco', () async {
    await expectLater(
      store.importAsset(
        cubeGlb(extra: (j) => j['extensionsRequired'] = ['X']),
        'a.glb',
      ),
      throwsA(isA<AssetFormatException>()),
    );
    expect(Directory(assets()).existsSync(), isFalse);
  });

  test('readModel: rilegge e ricontrolla l\'impronta', () async {
    final bytes = cubeGlb();
    final id = (await store.importAsset(bytes, 'cubo.glb')).info.id;
    expect((await store.readModel(id)).triangles, 12);

    // Qualcuno cambia il file sul disco.
    final file = File(p.join(assets(), '$id.glb'));
    file.writeAsBytesSync(cubeGlb(side: 3));
    await expectLater(
      store.readModel(id),
      throwsA(
        isA<AssetFormatException>().having(
          (e) => e.message,
          'message',
          contains('cambiato sul disco'),
        ),
      ),
    );
    await expectLater(
      store.readModel('nope'),
      throwsA(isA<AssetFormatException>()),
    );
    await expectLater(
      store.readModel('a' * 64),
      throwsA(isA<AssetFormatException>()),
    );
  });

  test('readModelBytes: gli stessi byte, con gli stessi controlli di '
      'readModel', () async {
    final bytes = cubeGlb();
    final id = (await store.importAsset(bytes, 'cubo.glb')).info.id;
    expect(await store.readModelBytes(id), bytes);

    File(p.join(assets(), '$id.glb')).writeAsBytesSync(cubeGlb(side: 3));
    await expectLater(
      store.readModelBytes(id),
      throwsA(
        isA<AssetFormatException>().having(
          (e) => e.message,
          'message',
          contains('cambiato sul disco'),
        ),
      ),
    );
    await expectLater(
      store.readModelBytes('nope'),
      throwsA(isA<AssetFormatException>()),
    );
  });

  test('readShare: legge una creazione in un isolate, senza scrivere niente '
      'nella libreria', () async {
    final glb = cubeGlb(side: 0.5);
    final id = sha256.convert(glb).toString();
    final read = await store.readShare(
      encodeShare(
        name: 'Vaso',
        entities: [
          SceneEntity(id: 'vaso', name: 'Vaso', components: [MeshRef(id)]),
        ],
        models: {id: (name: 'Vaso', bytes: glb)},
      ),
    );
    expect(read.entities.single.id, 'vaso');
    expect(read.models[id]!.bytes, glb);
    expect(Directory(assets()).existsSync(), isFalse);

    await expectLater(
      store.readShare(Uint8List.fromList(utf8.encode('{}'))),
      throwsA(isA<FormatException>()),
    );
  });

  test(
    'manifest rovinato: messo da parte, libreria rifatta dai file',
    () async {
      final id = (await store.importAsset(cubeGlb(), 'cubo.glb')).info.id;
      File(p.join(assets(), 'manifest.json')).writeAsStringSync('{rotto');
      final lib = await store.loadAssets();
      expect(lib.assets.single.id, id);
      expect(lib.assets.single.name, startsWith('Modello '));
      expect(lib.notices.single, contains('rovinato'));
      expect(
        Directory(assets()).listSync().map((f) => p.basename(f.path)),
        contains(startsWith('manifest.json.bad-')),
      );
    },
  );

  test(
    'manifest oltre il tetto: messo da parte, libreria rifatta dai file',
    () async {
      final id = (await store.importAsset(cubeGlb(), 'cubo.glb')).info.id;
      final manifest = File(p.join(assets(), 'manifest.json'));
      // JSON valido, solo enorme: spazi in coda.
      final missing = kMaxStoreJsonBytes + 1 - manifest.lengthSync();
      final raf = manifest.openSync(mode: FileMode.append);
      try {
        raf.writeFromSync(Uint8List(missing)..fillRange(0, missing, 0x20));
      } finally {
        raf.closeSync();
      }
      final lib = await store.loadAssets();
      expect(lib.assets.single.id, id);
      expect(lib.assets.single.name, startsWith('Modello '));
      expect(lib.notices.single, contains('è troppo grande (più di 96 MB)'));
      expect(
        Directory(assets()).listSync().map((f) => p.basename(f.path)),
        contains(startsWith('manifest.json.bad-')),
      );
    },
  );

  test('voce senza file: tolta con un avviso; voce strana: saltata', () async {
    Directory(assets()).createSync(recursive: true);
    File(p.join(assets(), 'manifest.json')).writeAsStringSync(
      jsonEncode({
        'assets': [
          {'id': 'b' * 64, 'name': 'Sparito'},
          {'id': '../../evil', 'name': 'x'},
          'non un oggetto',
        ],
      }),
    );
    final lib = await store.loadAssets();
    expect(lib.assets, isEmpty);
    expect(lib.notices.single, contains('Sparito'));
  });

  test('libreria attraverso un collegamento simbolico: ignorata', () async {
    final elsewhere = Directory.systemTemp.createTempSync('ws3d_elsewhere_');
    addTearDown(() => elsewhere.deleteSync(recursive: true));
    Directory(p.dirname(assets())).createSync(recursive: true);
    Link(assets()).createSync(elsewhere.path);
    final lib = await store.loadAssets();
    expect(lib.assets, isEmpty);
    expect(lib.notices.single, contains('collegamento simbolico'));
    await expectLater(
      store.importAsset(cubeGlb(), 'cubo.glb'),
      throwsA(isA<FileSystemException>()),
    );
    expect(elsewhere.listSync(), isEmpty);
  });

  test('assetNameFrom: nome pulito', () {
    expect(assetNameFrom('C:\\x\\sedia_rossa.glb'), 'sedia rossa');
    expect(assetNameFrom('.glb'), '.glb'.isEmpty ? '' : '.glb');
    expect(assetNameFrom('a\u0007b.glb'), 'a b');
    expect(assetNameFrom('${'x' * 90}.glb').length, 60);
  });
}
