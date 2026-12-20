import 'dart:io';

import 'package:brainiac_plus/core/services/image_models_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void _write(String path, int bytes) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(bytes, 0));
}

/// Cambia i permessi con `chmod`: il test sa così fare cartelle illeggibili.
void _chmod(String mode, String path) {
  final result = Process.runSync('chmod', [mode, path]);
  if (result.exitCode != 0) {
    throw StateError('chmod $mode $path: ${result.stderr}');
  }
}

/// Un utente root legge anche le cartelle chmod 000: il test non avrebbe senso.
bool get _runningAsRoot {
  try {
    return Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
  } catch (_) {
    return false;
  }
}

void main() {
  late Directory tmp;
  late String root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('image_models_catalog_test_');
    root = '${tmp.path}/comfyui';
    Directory(root).createSync();
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  test('elenca i nomi, il tipo per cartella e la dimensione in byte', () async {
    _write('$root/checkpoints/b.ckpt', 50);
    _write('$root/checkpoints/sdxl/a.safetensors', 100);
    _write('$root/unet/c.gguf', 30);
    _write('$root/diffusion_models/d.safetensors', 10);

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.reason, isNull);
    expect(listing.truncated, isFalse);
    expect(
      [for (final f in listing.files) (f.kind, f.name, f.sizeBytes)],
      [
        (ImageModelKind.checkpoints, 'b.ckpt', 50),
        (ImageModelKind.checkpoints, 'sdxl/a.safetensors', 100),
        (ImageModelKind.unet, 'c.gguf', 30),
        (ImageModelKind.diffusion, 'd.safetensors', 10),
      ],
    );
  });

  test('ignora i file che non sono modelli (README, segnaposto)', () async {
    _write('$root/checkpoints/put_checkpoints_here', 0);
    _write('$root/checkpoints/README.md', 5);
    _write('$root/checkpoints/notes.TXT', 5);
    _write('$root/checkpoints/MODEL.SAFETENSORS', 9);

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files.map((f) => f.name), ['MODEL.SAFETENSORS']);
  });

  test('non segue i link simbolici, né ai file né alle cartelle', () async {
    final outside = Directory('${tmp.path}/outside')..createSync();
    _write('${outside.path}/secret.safetensors', 1);
    _write('${outside.path}/dir/x.safetensors', 1);
    _write('$root/checkpoints/real.safetensors', 2);
    Link(
      '$root/checkpoints/linked.safetensors',
    ).createSync('${outside.path}/secret.safetensors');
    Link('$root/checkpoints/linkdir').createSync('${outside.path}/dir');
    // La cartella stessa è un link: non si apre, neanche se è fuori.
    Link('$root/unet').createSync(outside.path);

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files.map((f) => f.name), ['real.safetensors']);
  });

  test('si ferma al tetto di voci e lo dice', () async {
    for (var i = 0; i < 205; i++) {
      _write('$root/checkpoints/m${i.toString().padLeft(3, '0')}.ckpt', 1);
    }

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files, hasLength(200));
    expect(listing.truncated, isTrue);
  });

  test('esattamente il tetto non è troncato', () async {
    for (var i = 0; i < 200; i++) {
      _write('$root/checkpoints/m${i.toString().padLeft(3, '0')}.ckpt', 1);
    }

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files, hasLength(200));
    expect(listing.truncated, isFalse);
  });

  test(
    'una radice che non esiste è vuota, col motivo, senza eccezioni',
    () async {
      final listing = await ImageModelsCatalog(
        root: '${tmp.path}/niente',
      ).list();

      expect(listing.files, isEmpty);
      expect(listing.reason, contains('Nessuna cartella di modelli'));
    },
  );

  test('cartelle presenti ma vuote non danno motivo di errore', () async {
    Directory('$root/checkpoints').createSync();

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files, isEmpty);
    expect(listing.reason, isNull);
  });

  test(
    'una sottocartella senza permesso di lettura si salta, le altre restano',
    () async {
      _write('$root/checkpoints/a.ckpt', 1);
      _write('$root/checkpoints/locked/b.ckpt', 1);
      _write('$root/unet/c.gguf', 2);
      final locked = '$root/checkpoints/locked';
      _chmod('000', locked);
      try {
        final listing = await ImageModelsCatalog(root: root).list();

        expect(listing.files.map((f) => f.name), ['a.ckpt', 'c.gguf']);
        expect(listing.reason, isNull);
      } finally {
        _chmod('755', locked);
      }
    },
    skip: _runningAsRoot ? 'come root chmod 000 non nega la lettura' : false,
  );

  test(
    'una cartella di primo livello illeggibile non ferma le altre',
    () async {
      _write('$root/checkpoints/a.ckpt', 1);
      _write('$root/unet/c.gguf', 2);
      final unet = '$root/unet';
      _chmod('000', unet);
      try {
        final listing = await ImageModelsCatalog(root: root).list();

        expect(listing.files.map((f) => f.name), ['a.ckpt']);
        expect(listing.reason, isNull);
      } finally {
        _chmod('755', unet);
      }
    },
    skip: _runningAsRoot ? 'come root chmod 000 non nega la lettura' : false,
  );

  group('index', () {
    test(
      'legge anche encoder e VAE, con il percorso a barre e i byte',
      () async {
        _write('$root/checkpoints/sdxl/a.safetensors', 100);
        _write('$root/text_encoders/clip_l.safetensors', 20);
        _write('$root/clip/old.gguf', 21);
        _write('$root/vae/ae.safetensors', 30);
        _write('$root/unet/wan22/HighNoise/w.gguf', 40);
        _write('$root/diffusion_models/z.safetensors', 50);
        _write('$root/loras/l.safetensors', 60);
        _write('$root/clip_vision/v.safetensors', 70);
        _write('$root/upscale_models/u.pth', 80);
        _write('$root/controlnet/c.safetensors', 90);
        _write('$root/vae/README.md', 5);
        _write('$root/custom_nodes/node.safetensors', 1);

        final index = await ImageModelsCatalog(root: root).index();

        expect(index.rootExists, isTrue);
        expect(
          {for (final f in index.files) '${f.folder}/${f.relPath}': f.bytes},
          {
            'checkpoints/sdxl/a.safetensors': 100,
            'text_encoders/clip_l.safetensors': 20,
            'clip/old.gguf': 21,
            'vae/ae.safetensors': 30,
            'unet/wan22/HighNoise/w.gguf': 40,
            'diffusion_models/z.safetensors': 50,
            'loras/l.safetensors': 60,
            'clip_vision/v.safetensors': 70,
            'upscale_models/u.pth': 80,
            'controlnet/c.safetensors': 90,
          },
        );
      },
    );

    test('non segue i link, né ai file né alle cartelle', () async {
      final outside = Directory('${tmp.path}/outside')..createSync();
      _write('${outside.path}/secret.safetensors', 1);
      _write('$root/vae/real.safetensors', 2);
      Link(
        '$root/vae/linked.safetensors',
      ).createSync('${outside.path}/secret.safetensors');
      Link('$root/text_encoders').createSync(outside.path);

      final index = await ImageModelsCatalog(root: root).index();

      expect(index.files.map((f) => f.relPath), ['real.safetensors']);
    });

    test('legge le cartelle di pesi nuove, mai custom_nodes', () async {
      _write('$root/upscale_models/x.safetensors', 3);
      _write('$root/latent_upscale_models/y.safetensors', 4);
      _write('$root/custom_nodes/evil.safetensors', 1);

      final index = await ImageModelsCatalog(root: root).index();

      expect(index.files.map((f) => '${f.folder}/${f.relPath}').toSet(), {
        'upscale_models/x.safetensors',
        'latent_upscale_models/y.safetensors',
      });
    });

    test('si ferma a tre livelli e a 400 file per cartella', () async {
      _write('$root/checkpoints/a/b/c/deep.safetensors', 1);
      _write('$root/checkpoints/a/b/c/d/deeper.safetensors', 1);
      for (var i = 0; i < 405; i++) {
        _write('$root/loras/l${i.toString().padLeft(3, '0')}.safetensors', 1);
      }

      final index = await ImageModelsCatalog(root: root).index();

      expect(index.files.where((f) => f.folder == 'loras'), hasLength(400));
      expect(
        index.files.map((f) => f.relPath),
        contains('a/b/c/deep.safetensors'),
      );
      expect(
        index.files.map((f) => f.relPath),
        isNot(contains('a/b/c/d/deeper.safetensors')),
      );
      expect(index.cutFolders, {'loras'});
    });

    // Ruling R61, the review's ORD-1: 401 LoRAs once hid every folder read
    // after loras.
    test('401 LoRA: ogni cartella ha il suo tetto, e quella letta in parte '
        'lo dice', () async {
      for (var i = 0; i < 401; i++) {
        _write('$root/loras/l${i.toString().padLeft(3, '0')}.safetensors', 1);
      }
      _write('$root/upscale_models/4x-UltraSharp.safetensors', 2);
      _write('$root/controlnet/c.safetensors', 3);
      _write('$root/clip_vision/v.safetensors', 4);

      final index = await ImageModelsCatalog(root: root).index();

      expect(index.files.where((f) => f.folder == 'loras'), hasLength(400));
      expect(
        {
          for (final f in index.files)
            if (f.folder != 'loras') '${f.folder}/${f.relPath}',
        },
        {
          'upscale_models/4x-UltraSharp.safetensors',
          'controlnet/c.safetensors',
          'clip_vision/v.safetensors',
        },
      );
      expect(index.cutFolders, {'loras'});
    });

    test('esattamente 400 file in una cartella: letta tutta', () async {
      for (var i = 0; i < 400; i++) {
        _write('$root/loras/l${i.toString().padLeft(3, '0')}.safetensors', 1);
      }
      final index = await ImageModelsCatalog(root: root).index();
      expect(index.files, hasLength(400));
      expect(index.cutFolders, isEmpty);
    });

    test('legge i .part in attesa nella cartella degli scaricamenti', () async {
      final parts = '${tmp.path}/downloads';
      final a = 'a' * 64;
      _write('$parts/$a.part', 7);
      _write('$parts/non-un-hash.part', 3);
      _write('$parts/${'b' * 64}.txt', 3);
      Link('$parts/${'c' * 64}.part').createSync('$parts/$a.part');

      final index = await ImageModelsCatalog(
        root: root,
        partsDir: parts,
      ).index();

      expect(index.partials, {a: 7});
    });

    test('senza cartella degli scaricamenti, nessun .part', () async {
      final index = await ImageModelsCatalog(
        root: root,
        partsDir: '${tmp.path}/nessuna',
      ).index();
      expect(index.partials, isEmpty);
    });

    test('una radice che manca, o che è un link, non c\'è', () async {
      final missing = await ImageModelsCatalog(
        root: '${tmp.path}/niente',
      ).index();
      expect(missing.rootExists, isFalse);
      expect(missing.rootIsLink, isFalse);
      expect(missing.files, isEmpty);

      final real = Directory('${tmp.path}/vera')..createSync();
      _write('${real.path}/vae/ae.safetensors', 3);
      Link('${tmp.path}/link').createSync(real.path);
      final linked = await ImageModelsCatalog(root: '${tmp.path}/link').index();
      expect(linked.rootExists, isFalse);
      // The row says why: a link, not a missing folder.
      expect(linked.rootIsLink, isTrue);
      expect(linked.files, isEmpty);
    });
  });

  test('una cartella di modelli che è un link dice che non si segue', () async {
    final outside = Directory('${tmp.path}/outside')..createSync();
    _write('${outside.path}/secret.safetensors', 1);
    Link('$root/checkpoints').createSync(outside.path);

    final listing = await ImageModelsCatalog(root: root).list();

    expect(listing.files, isEmpty);
    expect(listing.reason, contains('link simbolico'));
    expect(listing.reason, contains('non lo segue'));
    expect(listing.reason, contains('$root/checkpoints'));
    expect(listing.reason, isNot(contains('Nessuna cartella')));
  });
}
