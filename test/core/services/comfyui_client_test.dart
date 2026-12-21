import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una GET finta: risponde per percorso, e ricorda cosa le si è chiesto.
/// Un percorso senza risposta è un server che non risponde.
class _FakeGet {
  _FakeGet(this.replies);

  final Map<String, ComfyHttpReply> replies;
  final List<Uri> asked = [];
  Duration? lastTimeout;

  Future<ComfyHttpReply> call(Uri url, Duration timeout) async {
    asked.add(url);
    lastTimeout = timeout;
    final reply = replies[url.path];
    if (reply == null) {
      throw const _Unreachable();
    }
    return reply;
  }
}

class _Unreachable implements Exception {
  const _Unreachable();
}

/// Una POST finta: ricorda indirizzi e corpi (letti come JSON), e risponde
/// per percorso. Un percorso senza risposta è un server che non risponde.
class _FakePost {
  _FakePost([this.replies = const {}]);

  final Map<String, ComfyHttpReply> replies;
  final List<Uri> asked = [];
  final List<Object?> bodies = [];

  Future<ComfyHttpReply> call(
    Uri url,
    String jsonBody,
    Duration timeout,
  ) async {
    asked.add(url);
    bodies.add(jsonDecode(jsonBody));
    final reply = replies[url.path];
    if (reply == null) {
      throw const _Unreachable();
    }
    return reply;
  }
}

/// Una lettura di byte finta: risponde per percorso, e ricorda indirizzo e
/// tetto di ogni domanda.
class _FakeBytes {
  _FakeBytes([this.replies = const {}]);

  final Map<String, List<int>> replies;
  final List<Uri> asked = [];
  int? lastMaxBytes;

  Future<List<int>?> call(Uri url, Duration timeout, int maxBytes) async {
    asked.add(url);
    lastMaxBytes = maxBytes;
    return replies[url.path];
  }
}

/// Un WebSocket finto: ricorda l'indirizzo, dà [lines] e poi, se c'è,
/// [error], come una connessione che cade.
class _FakeSocket {
  _FakeSocket(this.lines, {this.error});

  final List<String> lines;
  final Object? error;
  final List<Uri> asked = [];

  Stream<String> call(Uri url) {
    asked.add(url);
    return _messages();
  }

  Stream<String> _messages() async* {
    yield* Stream.fromIterable(lines);
    if (error != null) throw error!;
  }
}

/// Una risposta vera di ComfyUI 0.46.0, da `test/fixtures/image_engine/`.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

/// Gli id dei prompt delle fixture.
const _imageId = 'a3f1c2d4-5e6f-4a7b-8c9d-0e1f2a3b4c5d';
const _webpId = 'c7e2b9a0-1d3f-4e5a-9b6c-8d7e0f1a2b3c';
const _okId = '6f1d2c3b-4a5e-4f60-8b7a-9c0d1e2f3a4b';
const _errorId = 'd4b6e8f0-2a1c-4e3d-8f5a-7b9c1d3e5f70';
const _stoppedId = 'e5c7f9a1-3b2d-4f4e-9a6b-8c0d2e4f6a81';
const _clientId = 'brainiacplus-3e8f1a2b';

/// Il primo errore di `prompt_error.json`, in una riga.
const _samplerError =
    "KSampler: Value not in list: sampler_name: 'euler_fast' not in "
    '(list of length 45)';

/// Un grafo minimo, come quelli della app.
const Map<String, Object?> _graph = {
  '9': {
    'inputs': {
      'filename_prefix': 'brainiac/prova_sd15',
      'images': ['8', 0],
    },
    'class_type': 'SaveImage',
  },
};

/// Il corpo che ComfyUI dà per `/object_info/CheckpointLoaderSimple`.
String _objectInfo(List<Object?> ckptName) => jsonEncode({
  'CheckpointLoaderSimple': {
    'input': {
      'required': {'ckpt_name': ckptName},
    },
    'output': ['MODEL', 'CLIP', 'VAE'],
  },
});

/// Il corpo di `/object_info/<node>` con i campi [fields].
String _loaderInfo(String node, Map<String, Object?> fields) => jsonEncode({
  node: {
    'input': {'required': fields},
    'output': ['MODEL'],
  },
});

/// `/system_stats` di questa macchina il 2026-11-20: la R9700 è cuda:0 e
/// si chiama «AMD Radeon Graphics»; la iGPU è cuda:1, con 60,6 GB di
/// memoria condivisa.
final _systemStats = jsonEncode({
  'system': {
    'os': 'posix',
    'ram_total': 130144546816,
    'ram_free': 97710612480,
    'comfyui_version': '0.44.0',
    'python_version': '3.12.3 (main, Feb  4 2026) [GCC 13.3.0]',
    'pytorch_version': '2.10.0+rocm7.2.2',
    'embedded_python': false,
    'argv': ['main.py', '--listen', '0.0.0.0', '--port', '8188'],
  },
  'devices': [
    {
      'name': 'cuda:0 AMD Radeon Graphics : native',
      'type': 'cuda',
      'index': 0,
      'vram_total': 34208743424,
      'vram_free': 10200547328,
      'torch_vram_total': 0,
      'torch_vram_free': 0,
    },
    {
      'name': 'cuda:1 AMD Radeon Graphics : native',
      'type': 'cuda',
      'index': 1,
      'vram_total': 65068105728,
      'vram_free': 65068105728,
      'torch_vram_total': 0,
      'torch_vram_free': 0,
    },
  ],
});

const _wanHigh = 'wan22/HighNoise/Wan2.2-I2V-A14B-HighNoise-Q5_K_M.gguf';
const _wanLow = 'wan22/LowNoise/Wan2.2-I2V-A14B-LowNoise-Q5_K_M.gguf';

void main() {
  group('systemStats', () {
    test('legge versione, PyTorch e schede di questa macchina', () {
      final stats = ComfyUiClient.parseSystemStats(_systemStats)!;

      expect(stats.version, '0.44.0');
      expect(stats.pytorch, '2.10.0+rocm7.2.2');
      expect(stats.torchRocm, isTrue);
      expect(stats.torchCuda, isFalse);
      expect(stats.devices, hasLength(2));
      final r9700 = stats.devices.first;
      expect(r9700.name, 'AMD Radeon Graphics');
      expect(r9700.type, 'cuda');
      expect(r9700.index, 0);
      expect(r9700.vramTotal, 34208743424);
      expect(r9700.vramFree, 10200547328);
    });

    test('la scheda è quella con la VRAM della discreta, mai la più '
        'grande', () {
      final stats = ComfyUiClient.parseSystemStats(_systemStats)!;

      // cuda:1 (la iGPU, 60,6 GB condivisi) è più grande: non conta.
      expect(stats.deviceFor(34208743424)!.index, 0);
      // Senza una scheda discreta: la prima cuda di indice 0.
      expect(stats.deviceFor(null)!.index, 0);
      // Nessuna scheda entro il 5 %: nessuna.
      expect(stats.deviceFor(8 * 1024 * 1024 * 1024), isNull);
    });

    test('PyTorch per CUDA si riconosce, e la CPU non è una scheda', () {
      final stats = ComfyUiClient.parseSystemStats(
        jsonEncode({
          'system': {
            'comfyui_version': '0.41.2',
            'pytorch_version': '2.9.1+cu130',
          },
          'devices': [
            {
              'name': 'cpu',
              'type': 'cpu',
              'index': null,
              'vram_total': 34208743424,
              'vram_free': 30000000000,
            },
          ],
        }),
      )!;

      expect(stats.torchCuda, isTrue);
      expect(stats.torchRocm, isFalse);
      expect(stats.devices.single.index, -1);
      expect(stats.deviceFor(34208743424), isNull);
      expect(stats.deviceFor(null), isNull);
    });

    test('dice null per un corpo che non è un oggetto JSON', () {
      expect(ComfyUiClient.parseSystemStats('non json'), isNull);
      expect(ComfyUiClient.parseSystemStats('[]'), isNull);
      // Un oggetto vuoto è ComfyUI che risponde senza dire nulla.
      final empty = ComfyUiClient.parseSystemStats('{}')!;
      expect(empty.version, isNull);
      expect(empty.devices, isEmpty);
    });

    test('la GET va a /system_stats, solo sul loopback', () async {
      final fake = _FakeGet({
        '/system_stats': ComfyHttpReply(200, _systemStats),
      });
      final stats = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: fake.call,
      ).systemStats();
      expect(stats!.version, '0.44.0');
      expect(fake.asked.single.path, '/system_stats');

      final lan = _FakeGet({
        '/system_stats': ComfyHttpReply(200, _systemStats),
      });
      expect(
        await ComfyUiClient(
          'http://192.168.1.6:8188',
          get: lan.call,
        ).systemStats(),
        isNull,
      );
      expect(lan.asked, isEmpty);
    });

    test('spento o con un codice di errore: null, senza eccezioni', () async {
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({}).call,
        ).systemStats(),
        isNull,
      );
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({'/system_stats': const ComfyHttpReply(503, '')}).call,
        ).systemStats(),
        isNull,
      );
    });
  });

  group('parseLoaderNames', () {
    test('la forma a lista: i nomi di input.required.<campo>[0]', () {
      final names = ComfyUiClient.parseLoaderNames(
        'UnetLoaderGGUF',
        _loaderInfo('UnetLoaderGGUF', {
          'unet_name': [
            ['flux/flux1-dev-Q6_K.gguf', _wanHigh, _wanLow],
          ],
        }),
      );
      expect(names, {'flux/flux1-dev-Q6_K.gguf', _wanHigh, _wanLow});
    });

    test('la forma COMBO dà gli stessi nomi', () {
      final names = ComfyUiClient.parseLoaderNames(
        'UnetLoaderGGUF',
        _loaderInfo('UnetLoaderGGUF', {
          'unet_name': [
            'COMBO',
            {
              'options': ['flux/flux1-dev-Q6_K.gguf', _wanHigh, _wanLow],
              'tooltip': 'The GGUF model',
            },
          ],
        }),
      );
      expect(names, {'flux/flux1-dev-Q6_K.gguf', _wanHigh, _wanLow});
    });

    test('DualCLIPLoader unisce i due campi', () {
      final names = ComfyUiClient.parseLoaderNames(
        'DualCLIPLoader',
        _loaderInfo('DualCLIPLoader', {
          'clip_name1': [
            ['clip_l.safetensors', 't5xxl_fp16.safetensors'],
          ],
          'clip_name2': [
            ['t5xxl_fp16.safetensors', 'umt5-xxl-encoder-Q5_K_M.gguf'],
          ],
          'type': [
            ['flux', 'sd3'],
          ],
        }),
      );
      expect(names, {
        'clip_l.safetensors',
        't5xxl_fp16.safetensors',
        'umt5-xxl-encoder-Q5_K_M.gguf',
      });
    });

    test('un nodo senza file è presente, con zero nomi', () {
      final names = ComfyUiClient.parseLoaderNames(
        'LoraLoaderModelOnly',
        _loaderInfo('LoraLoaderModelOnly', {
          'model': ['MODEL'],
          'lora_name': [<String>[]],
          'strength_model': [
            'FLOAT',
            {'default': 1.0},
          ],
        }),
      );
      expect(names, isNotNull);
      expect(names, isEmpty);
    });

    test('un oggetto vuoto, un nodo che manca o un corpo rotto: assente', () {
      expect(ComfyUiClient.parseLoaderNames('UnetLoaderGGUF', '{}'), isNull);
      expect(
        ComfyUiClient.parseLoaderNames(
          'UnetLoaderGGUF',
          _loaderInfo('UNETLoader', {
            'unet_name': [
              ['a.safetensors'],
            ],
          }),
        ),
        isNull,
      );
      expect(ComfyUiClient.parseLoaderNames('VAELoader', 'non json'), isNull);
      expect(
        ComfyUiClient.parseLoaderNames('CheckpointLoaderSimple', '[]'),
        isNull,
      );
    });
  });

  group('loaders', () {
    Map<String, ComfyHttpReply> allLoaders() => {
      '/object_info/CheckpointLoaderSimple': ComfyHttpReply(
        200,
        _objectInfo([
          ['sd15/v1-5-pruned-emaonly-fp16.safetensors'],
        ]),
      ),
      '/object_info/UnetLoaderGGUF': ComfyHttpReply(
        200,
        _loaderInfo('UnetLoaderGGUF', {
          'unet_name': [
            ['flux/flux1-dev-Q6_K.gguf'],
          ],
        }),
      ),
      '/object_info/UNETLoader': ComfyHttpReply(
        200,
        _loaderInfo('UNETLoader', {
          'unet_name': [
            ['wan22/wan2.2_ti2v_5B_fp16.safetensors'],
          ],
          'weight_dtype': [
            ['default', 'fp8_e4m3fn'],
          ],
        }),
      ),
      '/object_info/CLIPLoader': ComfyHttpReply(
        200,
        _loaderInfo('CLIPLoader', {
          'clip_name': [
            ['clip_l.safetensors'],
          ],
        }),
      ),
      '/object_info/DualCLIPLoader': ComfyHttpReply(
        200,
        _loaderInfo('DualCLIPLoader', {
          'clip_name1': [
            ['clip_l.safetensors'],
          ],
          'clip_name2': [
            ['t5xxl_fp16.safetensors'],
          ],
        }),
      ),
      '/object_info/VAELoader': ComfyHttpReply(
        200,
        _loaderInfo('VAELoader', {
          'vae_name': [
            ['ae.safetensors'],
          ],
        }),
      ),
      '/object_info/LoraLoaderModelOnly': ComfyHttpReply(
        200,
        _loaderInfo('LoraLoaderModelOnly', {
          'lora_name': [<String>[]],
        }),
      ),
    };

    test('chiede i sette caricatori e li legge', () async {
      final fake = _FakeGet(allLoaders());
      final loaders = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: fake.call,
      ).loaders();

      expect(loaders!.nodes, {
        'CheckpointLoaderSimple',
        'UnetLoaderGGUF',
        'UNETLoader',
        'CLIPLoader',
        'DualCLIPLoader',
        'VAELoader',
        'LoraLoaderModelOnly',
      });
      expect(loaders.names['UnetLoaderGGUF'], {'flux/flux1-dev-Q6_K.gguf'});
      expect(loaders.names['DualCLIPLoader'], {
        'clip_l.safetensors',
        't5xxl_fp16.safetensors',
      });
      expect(loaders.names['LoraLoaderModelOnly'], isEmpty);
      expect(fake.asked, hasLength(7));
      expect(fake.lastTimeout, const Duration(seconds: 2));
    });

    test('un nodo che risponde {} non c\'è', () async {
      final replies = allLoaders()
        ..['/object_info/UnetLoaderGGUF'] = const ComfyHttpReply(200, '{}');
      final loaders = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet(replies).call,
      ).loaders();

      expect(loaders!.nodes, isNot(contains('UnetLoaderGGUF')));
      expect(loaders.names, isNot(contains('UnetLoaderGGUF')));
      expect(loaders.nodes, contains('UNETLoader'));
    });

    test('un nodo che risponde 404 non c\'è, gli altri sì', () async {
      final replies = allLoaders()
        ..['/object_info/LoraLoaderModelOnly'] = const ComfyHttpReply(404, '');
      final loaders = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet(replies).call,
      ).loaders();

      expect(loaders!.nodes, isNot(contains('LoraLoaderModelOnly')));
      expect(loaders.nodes, hasLength(6));
    });

    test('nessuno risponde: null', () async {
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({}).call,
        ).loaders(),
        isNull,
      );
    });

    test('un indirizzo non loopback: null, senza chiedere', () async {
      final fake = _FakeGet(allLoaders());
      expect(
        await ComfyUiClient('http://0.0.0.0:8188', get: fake.call).loaders(),
        isNull,
      );
      expect(fake.asked, isEmpty);
    });
  });

  group('isUp', () {
    test('è vero quando /system_stats risponde 200, entro 2 s', () async {
      final fake = _FakeGet({'/system_stats': const ComfyHttpReply(200, '{}')});
      final client = ComfyUiClient('http://127.0.0.1:8188', get: fake.call);

      expect(await client.isUp(), isTrue);
      expect(
        fake.asked.single.toString(),
        'http://127.0.0.1:8188/system_stats',
      );
      expect(fake.lastTimeout, const Duration(seconds: 2));
    });

    test('è falso con un codice di errore', () async {
      final client = ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet({
          '/system_stats': const ComfyHttpReply(503, 'busy'),
        }).call,
      );

      expect(await client.isUp(), isFalse);
    });

    test('è falso quando il server non risponde, senza eccezioni', () async {
      final client = ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet({}).call,
      );

      expect(await client.isUp(), isFalse);
    });

    test('è falso senza nemmeno chiedere un indirizzo non loopback', () async {
      final fake = _FakeGet({'/system_stats': const ComfyHttpReply(200, '{}')});
      final client = ComfyUiClient('http://192.168.1.20:8188', get: fake.call);

      expect(await client.isUp(), isFalse);
      expect(fake.asked, isEmpty);
    });

    test('accetta localhost e il loopback IPv6', () async {
      for (final base in ['http://localhost:8188', 'http://[::1]:8188']) {
        final client = ComfyUiClient(
          base,
          get: _FakeGet({
            '/system_stats': const ComfyHttpReply(200, '{}'),
          }).call,
        );
        expect(await client.isUp(), isTrue, reason: base);
      }
    });
  });

  group('refusalFor', () {
    test('accetta solo http verso il loopback', () {
      for (final ok in [
        'http://127.0.0.1:8188',
        'http://localhost:8188',
        'http://[::1]:8188',
        'http://127.0.0.1:8188/',
        '127.0.0.1:8188',
      ]) {
        expect(ComfyUiClient.refusalFor(ok), isNull, reason: ok);
      }
    });

    test('rifiuta la LAN, i nomi pubblici, https e le credenziali', () {
      for (final bad in [
        'http://192.168.1.20:8188',
        'http://0.0.0.0:8188',
        'http://example.com:8188',
        'https://127.0.0.1:8188',
        'http://user:secret@127.0.0.1:8188',
      ]) {
        expect(ComfyUiClient.refusalFor(bad), isNotNull, reason: bad);
      }
    });

    test('dice perché un indirizzo vuoto o rotto non va', () {
      expect(ComfyUiClient.refusalFor(''), 'Scrivi l\'indirizzo di ComfyUI');
      expect(ComfyUiClient.refusalFor('http://'), isNotNull);
    });

    test('rifiuta domanda, frammento e percorso, con il motivo', () {
      for (final bad in [
        'http://127.0.0.1:8188/?x=1',
        'http://127.0.0.1:8188?',
        'http://127.0.0.1:8188/#top',
        'http://127.0.0.1:8188/system_stats',
        'http://127.0.0.1:8188/api/',
      ]) {
        expect(ComfyUiClient.refusalFor(bad), isNotNull, reason: bad);
      }
      expect(
        ComfyUiClient.refusalFor('http://127.0.0.1:8188/?x=1'),
        contains('frammento'),
      );
      expect(
        ComfyUiClient.refusalFor('http://127.0.0.1:8188/system_stats'),
        contains('radice'),
      );
    });
  });

  group('system_stats di ComfyUI 0.46', () {
    test('legge la versione dei workflow integrati e dell\'interfaccia', () {
      final stats = ComfyUiClient.parseSystemStats(
        _fixture('system_stats_0.46.json'),
      )!;

      expect(stats.version, '0.46.0');
      expect(stats.templatesVersion, '0.11.114');
      expect(stats.frontendVersion, '1.59.11');
      expect(stats.torchRocm, isTrue);
      expect(stats.deviceFor(34208743424)!.index, 0);
    });

    test('un ComfyUI più vecchio non le dice: null', () {
      final stats = ComfyUiClient.parseSystemStats(_systemStats)!;

      expect(stats.templatesVersion, isNull);
      expect(stats.frontendVersion, isNull);
    });

    // Ruling R59: what ComfyUI's torch holds says whether the models of
    // its last job are still loaded.
    test('quanto tiene PyTorch per ComfyUI: le schede, mai la CPU', () {
      final idle = ComfyUiClient.parseSystemStats(
        _fixture('system_stats_0.46.json'),
      )!;
      expect([for (final d in idle.devices) d.torchVramTotal], [2097152, 0]);
      expect(idle.torchHeldBytes, 2097152);

      final loaded = ComfyUiClient.parseSystemStats(
        jsonEncode({
          'devices': [
            {
              'name': 'cuda:0 AMD Radeon Graphics : native',
              'type': 'cuda',
              'index': 0,
              'vram_total': 34208743424,
              'vram_free': 25000000000,
              'torch_vram_total': 7516192768,
              'torch_vram_free': 0,
            },
            {
              'name': 'cpu',
              'type': 'cpu',
              'index': null,
              'vram_total': 130144526336,
              'vram_free': 108973137920,
              'torch_vram_total': 130144526336,
              'torch_vram_free': 108973137920,
            },
          ],
        }),
      )!;
      expect(loaded.torchHeldBytes, 7516192768);

      // A ComfyUI that does not say it.
      final silent = ComfyUiClient.parseSystemStats(
        jsonEncode({
          'devices': [
            {
              'name': 'cuda:0 AMD Radeon Graphics : native',
              'type': 'cuda',
              'index': 0,
              'vram_total': 34208743424,
              'vram_free': 25000000000,
            },
          ],
        }),
      )!;
      expect(silent.devices.single.torchVramTotal, isNull);
      expect(silent.torchHeldBytes, isNull);
    });
  });

  group('queue', () {
    test('parseQueue conta i lavori in corso e quelli in attesa', () {
      final queue = ComfyUiClient.parseQueue(_fixture('queue_busy.json'))!;

      expect(queue.running, 1);
      expect(queue.pending, 2);
      expect(
        ComfyUiClient.parseQueue('{"queue_running": [], "queue_pending": []}'),
        (running: 0, pending: 0),
      );
    });

    test('un corpo che non è la coda di ComfyUI: null', () {
      expect(ComfyUiClient.parseQueue('non json'), isNull);
      expect(ComfyUiClient.parseQueue('[]'), isNull);
      expect(ComfyUiClient.parseQueue('{}'), isNull);
      expect(ComfyUiClient.parseQueue('{"queue_running": []}'), isNull);
    });

    test('queue() chiede /queue', () async {
      final fake = _FakeGet({
        '/queue': ComfyHttpReply(200, _fixture('queue_busy.json')),
      });
      final queue = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: fake.call,
      ).queue();

      expect(queue, (running: 1, pending: 2));
      expect(fake.asked.single.toString(), 'http://127.0.0.1:8188/queue');
    });

    test('internalLogs() unisce le righe m di ogni voce', () async {
      final fake = _FakeGet({
        '/internal/logs/raw': const ComfyHttpReply(
          200,
          '{"entries": [{"t": "1", "m": "a\\n"}, {"t": "2", "m": "b\\n"}]}',
        ),
      });
      final text = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: fake.call,
      ).internalLogs();
      expect(text, 'a\nb\n');
    });

    test('internalLogs(): senza risposta o senza entries è null', () async {
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({}).call,
        ).internalLogs(),
        isNull,
      );
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({
            '/internal/logs/raw': const ComfyHttpReply(200, '{}'),
          }).call,
        ).internalLogs(),
        isNull,
      );
    });

    test('spento o con un codice di errore: null', () async {
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({}).call,
        ).queue(),
        isNull,
      );
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({'/queue': const ComfyHttpReply(500, '')}).call,
        ).queue(),
        isNull,
      );
    });
  });

  group('bootId', () {
    test('è server_boot_id di /api/features', () async {
      final fake = _FakeGet({
        '/api/features': const ComfyHttpReply(
          200,
          '{"show_signin_button": false, "max_upload_size": 104857600, '
          '"server_boot_id": "013a9b82dd0944e1be224fcab21fd3a0", '
          '"deploy_to_cloud": false}',
        ),
      });

      expect(
        await ComfyUiClient('http://127.0.0.1:8188', get: fake.call).bootId(),
        '013a9b82dd0944e1be224fcab21fd3a0',
      );
      expect(fake.asked.single.path, '/api/features');
    });

    test('senza la chiave, o senza risposta: null', () async {
      for (final reply in [
        const ComfyHttpReply(200, '{"assets": false}'),
        const ComfyHttpReply(200, '{"server_boot_id": ""}'),
        const ComfyHttpReply(200, 'non json'),
        const ComfyHttpReply(404, ''),
      ]) {
        expect(
          await ComfyUiClient(
            'http://127.0.0.1:8188',
            get: _FakeGet({'/api/features': reply}).call,
          ).bootId(),
          isNull,
          reason: reply.body,
        );
      }
    });
  });

  group('workflow integrati', () {
    test('templateName è la regola dell\'interfaccia di ComfyUI', () {
      for (final ok in [
        'image_qwen_image_2_1_image_edit',
        'video_wan2_2_5B_ti2v',
        'templates-subject_product_swap.app',
      ]) {
        expect(ComfyUiClient.templateName.hasMatch(ok), isTrue, reason: ok);
      }
      for (final bad in ['', '../etc', 'a/b', 'a b', 'a?b', 'a#b', 'a%2Fb']) {
        expect(ComfyUiClient.templateName.hasMatch(bad), isFalse, reason: bad);
      }
    });

    test('l\'indice, un workflow e /object_info si leggono com\'è', () async {
      final fake = _FakeGet({
        '/templates/index.json': const ComfyHttpReply(200, '[{"a": 1}]'),
        '/templates/video_wan2_2_5B_ti2v.json': const ComfyHttpReply(
          200,
          '{"nodes": []}',
        ),
        '/object_info': const ComfyHttpReply(200, '{"KSampler": {}}'),
      });
      final client = ComfyUiClient('http://127.0.0.1:8188', get: fake.call);

      expect(await client.templatesIndexRaw(), '[{"a": 1}]');
      expect(await client.templateRaw('video_wan2_2_5B_ti2v'), '{"nodes": []}');
      expect(await client.objectInfoRaw(), '{"KSampler": {}}');
      expect(fake.asked.map((u) => u.path), [
        '/templates/index.json',
        '/templates/video_wan2_2_5B_ti2v.json',
        '/object_info',
      ]);
    });

    test('un nome fuori regola non arriva a get', () async {
      final fake = _FakeGet({
        '/templates/index.json': const ComfyHttpReply(200, '[]'),
      });
      final client = ComfyUiClient('http://127.0.0.1:8188', get: fake.call);

      expect(await client.templateRaw('../etc'), isNull);
      expect(await client.templateRaw('a/b'), isNull);
      expect(await client.templateRaw(''), isNull);
      expect(fake.asked, isEmpty);
    });

    test('l\'anteprima è <nome>-1.webp, a byte, al più 4 MB', () async {
      final fake = _FakeBytes({
        '/templates/video_wan2_2_5B_ti2v-1.webp': const [0x52, 0x49, 0x46],
      });
      final client = ComfyUiClient(
        'http://127.0.0.1:8188',
        getBytes: fake.call,
      );

      expect(await client.templateThumbnail('video_wan2_2_5B_ti2v'), [
        0x52,
        0x49,
        0x46,
      ]);
      expect(fake.lastMaxBytes, 4 * 1024 * 1024);
      expect(await client.templateThumbnail('../x'), isNull);
      expect(fake.asked, hasLength(1));
    });

    test('senza un 200: null', () async {
      final client = ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet({
          '/templates/index.json': const ComfyHttpReply(404, ''),
        }).call,
      );

      expect(await client.templatesIndexRaw(), isNull);
      expect(await client.templateRaw('image_flux2'), isNull);
      expect(await client.objectInfoRaw(), isNull);
    });
  });

  group('userWorkflows', () {
    test('elenca i workflow salvati in /api/userdata?dir=workflows', () async {
      final fake = _FakeGet({
        '/api/userdata': const ComfyHttpReply(
          200,
          '["ritratti.json", "notes.txt", "Mela.JSON", 3]',
        ),
      });

      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: fake.call,
        ).userWorkflows(),
        ['ritratti.json', 'Mela.JSON'],
      );
      expect(fake.asked.single.queryParameters, {'dir': 'workflows'});
    });

    test('vuoto è una lista vuota; senza risposta, null', () async {
      expect(
        await ComfyUiClient(
          'http://127.0.0.1:8188',
          get: _FakeGet({
            '/api/userdata': const ComfyHttpReply(200, '[]'),
          }).call,
        ).userWorkflows(),
        isEmpty,
      );
      for (final reply in [
        const ComfyHttpReply(404, 'Directory not found'),
        const ComfyHttpReply(200, '{}'),
      ]) {
        expect(
          await ComfyUiClient(
            'http://127.0.0.1:8188',
            get: _FakeGet({'/api/userdata': reply}).call,
          ).userWorkflows(),
          isNull,
          reason: reply.body,
        );
      }
    });
  });

  group('parseSubmit', () {
    test('un 200 è accettato, con l\'id', () {
      final submit = ComfyUiClient.parseSubmit(200, _fixture('prompt_ok.json'));

      expect(submit.ok, isTrue);
      expect(submit.promptId, _okId);
      expect(submit.error, isNull);
    });

    test('un 400 nomina il primo errore di un nodo, in una riga', () {
      final submit = ComfyUiClient.parseSubmit(
        400,
        _fixture('prompt_error.json'),
      );

      expect(submit.ok, isFalse);
      expect(submit.promptId, isNull);
      expect(submit.error, _samplerError);
    });

    test('senza errori dei nodi, il messaggio generale', () {
      final submit = ComfyUiClient.parseSubmit(
        400,
        jsonEncode({
          'error': {
            'type': 'missing_node_type',
            'message':
                "Node 'UnetLoaderGGUF' not found. The custom node may not be "
                'installed.',
            'details': "Node ID '#3'",
            'extra_info': {},
          },
          'node_errors': {},
        }),
      );

      expect(submit.ok, isFalse);
      expect(
        submit.error,
        "Node 'UnetLoaderGGUF' not found. The custom node may not be "
        'installed.',
      );
    });

    test('un errore su più righe diventa una riga', () {
      final submit = ComfyUiClient.parseSubmit(
        400,
        jsonEncode({
          'error': {'message': 'Prompt outputs failed validation'},
          'node_errors': {
            '4': {
              'errors': [
                {
                  'type': 'exception_during_validation',
                  'message': 'Exception when validating node',
                  'details': 'first line\n  second line\n',
                },
              ],
              'class_type': 'CheckpointLoaderSimple',
            },
          },
        }),
      );

      expect(
        submit.error,
        'CheckpointLoaderSimple: Exception when validating node: first line '
        'second line',
      );
    });

    test('una risposta che non si legge dice il codice', () {
      expect(
        ComfyUiClient.parseSubmit(500, 'Internal Server Error').error,
        'ComfyUI ha risposto 500',
      );
      final noId = ComfyUiClient.parseSubmit(200, '{"number": 3}');
      expect(noId.ok, isFalse);
      expect(noId.error, 'ComfyUI ha risposto senza prompt_id');
    });
  });

  group('prompt, interruzione, coda e memoria', () {
    test('submitPrompt manda a /prompt grafo, prompt_id e client_id', () async {
      final fake = _FakePost({
        '/prompt': ComfyHttpReply(200, _fixture('prompt_ok.json')),
      });
      final submit = await ComfyUiClient(
        'http://127.0.0.1:8188',
        post: fake.call,
      ).submitPrompt(_graph, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isTrue);
      expect(submit.promptId, _okId);
      expect(fake.asked.single.toString(), 'http://127.0.0.1:8188/prompt');
      expect(fake.bodies.single, {
        'prompt': _graph,
        'prompt_id': _okId,
        'client_id': _clientId,
      });
    });

    test('submitPrompt rifiutato: l\'errore del nodo', () async {
      final submit = await ComfyUiClient(
        'http://127.0.0.1:8188',
        post: _FakePost({
          '/prompt': ComfyHttpReply(400, _fixture('prompt_error.json')),
        }).call,
      ).submitPrompt(_graph, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isFalse);
      expect(submit.error, _samplerError);
    });

    test('submitPrompt senza risposta: non parte, senza eccezioni', () async {
      final submit = await ComfyUiClient(
        'http://127.0.0.1:8188',
        post: _FakePost().call,
      ).submitPrompt(_graph, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isFalse);
      expect(submit.error, 'ComfyUI non risponde');
    });

    test('un grafo che non è JSON non parte', () async {
      final fake = _FakePost({
        '/prompt': ComfyHttpReply(200, _fixture('prompt_ok.json')),
      });
      final submit = await ComfyUiClient(
        'http://127.0.0.1:8188',
        post: fake.call,
      ).submitPrompt({'1': Object()}, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isFalse);
      expect(submit.error, isNotNull);
      expect(fake.asked, isEmpty);
    });

    test('interrupt, deleteQueued e free mandano i loro corpi', () async {
      final fake = _FakePost({
        '/interrupt': const ComfyHttpReply(200, ''),
        '/queue': const ComfyHttpReply(200, ''),
        '/free': const ComfyHttpReply(200, ''),
      });
      final client = ComfyUiClient('http://127.0.0.1:8188', post: fake.call);

      expect(await client.interrupt(_okId), isTrue);
      expect(await client.deleteQueued(_okId), isTrue);
      expect(await client.free(), isTrue);
      expect(fake.asked.map((u) => u.path), ['/interrupt', '/queue', '/free']);
      expect(fake.bodies, [
        {'prompt_id': _okId},
        {
          'delete': [_okId],
        },
        {'unload_models': true, 'free_memory': true},
      ]);
    });

    test('con un codice di errore o senza risposta: falso', () async {
      final refusing = ComfyUiClient(
        'http://127.0.0.1:8188',
        post: _FakePost({
          '/interrupt': const ComfyHttpReply(500, ''),
          '/queue': const ComfyHttpReply(403, ''),
          '/free': const ComfyHttpReply(302, ''),
        }).call,
      );
      expect(await refusing.interrupt(_okId), isFalse);
      expect(await refusing.deleteQueued(_okId), isFalse);
      expect(await refusing.free(), isFalse);

      final silent = ComfyUiClient(
        'http://127.0.0.1:8188',
        post: _FakePost().call,
      );
      expect(await silent.interrupt(_okId), isFalse);
      expect(await silent.free(), isFalse);
    });

    test('un id che non è un UUID non parte: vuoto, ComfyUI fermerebbe '
        'qualunque lavoro', () async {
      final fake = _FakePost({
        '/interrupt': const ComfyHttpReply(200, ''),
        '/queue': const ComfyHttpReply(200, ''),
      });
      final client = ComfyUiClient('http://127.0.0.1:8188', post: fake.call);

      expect(await client.interrupt(''), isFalse);
      expect(await client.interrupt('../free'), isFalse);
      expect(await client.deleteQueued(''), isFalse);
      expect(fake.asked, isEmpty);
    });
  });

  group('history e uscite', () {
    test('history chiede /history/<id> e dà la mappa', () async {
      final fake = _FakeGet({
        '/history/$_imageId': ComfyHttpReply(
          200,
          _fixture('history_image.json'),
        ),
      });
      final history = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: fake.call,
      ).history(_imageId);

      expect(history!.keys, [_imageId]);
      expect(fake.asked.single.path, '/history/$_imageId');
    });

    test('un prompt non ancora finito è una mappa vuota', () async {
      final history = await ComfyUiClient(
        'http://127.0.0.1:8188',
        get: _FakeGet({
          '/history/$_imageId': const ComfyHttpReply(200, '{}'),
        }).call,
      ).history(_imageId);

      expect(history, isEmpty);
    });

    test('un id che non è un UUID non va nell\'indirizzo', () async {
      final fake = _FakeGet({'/queue': const ComfyHttpReply(200, '{}')});
      final client = ComfyUiClient('http://127.0.0.1:8188', get: fake.call);

      expect(await client.history('../queue'), isNull);
      expect(await client.history(''), isNull);
      expect(fake.asked, isEmpty);
    });

    test('parseOutputs: una prova di immagine dà un PNG', () {
      final history =
          jsonDecode(_fixture('history_image.json')) as Map<String, Object?>;
      final files = ComfyUiClient.parseOutputs(history, _imageId);

      expect(files, hasLength(1));
      expect(files.single.filename, 'prova_sd15_00001_.png');
      expect(files.single.subfolder, 'brainiac');
      expect(files.single.type, 'output');
      expect(files.single.animated, isFalse);
    });

    test('parseOutputs: una prova di video dà un WebP animato', () {
      final history =
          jsonDecode(_fixture('history_webp.json')) as Map<String, Object?>;
      final files = ComfyUiClient.parseOutputs(history, _webpId);

      expect(files, hasLength(1));
      expect(files.single.filename, 'prova_wan22-ti2v-5b_00001_.webp');
      expect(files.single.subfolder, 'brainiac');
      expect(files.single.animated, isTrue);
    });

    test('parseOutputs di un altro prompt, o di niente: nessun file', () {
      final history =
          jsonDecode(_fixture('history_image.json')) as Map<String, Object?>;

      expect(ComfyUiClient.parseOutputs(history, _webpId), isEmpty);
      expect(ComfyUiClient.parseOutputs(const {}, _imageId), isEmpty);
    });
  });

  group('view', () {
    test('chiede /view con nome, sottocartella e tipo, al più 64 MB', () async {
      final fake = _FakeBytes({
        '/view': const [0x89, 0x50, 0x4e, 0x47],
      });
      final bytes =
          await ComfyUiClient(
            'http://127.0.0.1:8188',
            getBytes: fake.call,
          ).view(
            const ComfyOutputFile(
              filename: 'prova_sd15_00001_.png',
              subfolder: 'brainiac',
              type: 'output',
            ),
          );

      expect(bytes, [0x89, 0x50, 0x4e, 0x47]);
      expect(fake.asked.single.queryParameters, {
        'filename': 'prova_sd15_00001_.png',
        'subfolder': 'brainiac',
        'type': 'output',
      });
      expect(fake.lastMaxBytes, 64 * 1024 * 1024);
    });

    test('rifiuta cartelle nel nome, .., e i tipi che non sono uscite', () async {
      final fake = _FakeBytes({
        '/view': const [1],
      });
      final client = ComfyUiClient(
        'http://127.0.0.1:8188',
        getBytes: fake.call,
      );

      for (final file in const [
        ComfyOutputFile(filename: 'a/b.png', subfolder: 'brainiac'),
        ComfyOutputFile(filename: '../b.png'),
        ComfyOutputFile(filename: '..'),
        ComfyOutputFile(filename: ''),
        ComfyOutputFile(filename: 'b.png', subfolder: '../input'),
        ComfyOutputFile(filename: 'b.png', subfolder: 'brainiac/..'),
        ComfyOutputFile(filename: 'b.png', subfolder: '/etc'),
        ComfyOutputFile(filename: 'b.png', type: 'input'),
        ComfyOutputFile(filename: 'b.png', type: 'models'),
        // ComfyUI legge «nome [input]» dalla cartella input, qualunque tipo.
        ComfyOutputFile(filename: 'b.png [input]'),
        // Un hash di asset si risolve nel suo database, fuori da type e
        // subfolder.
        ComfyOutputFile(
          filename:
              'blake3:9f2c1e7a5b3d8f6e4a2c0b1d3e5f7a9c8b6d4e2f0a1c3e5b7d9f1a3c5e7b9d1f',
        ),
      ]) {
        expect(await client.view(file), isNull, reason: '$file');
      }
      expect(fake.asked, isEmpty);

      expect(
        await client.view(
          const ComfyOutputFile(filename: 'b.png', type: 'temp'),
        ),
        [1],
      );
    });
  });

  group('eventi', () {
    test('parseEvent legge ogni riga di ws_messages.txt', () {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      final events = lines.map(ComfyUiClient.parseEvent).toList();

      expect(events, hasLength(6));
      // `status` non è un evento della prova: la coda si legge da /queue.
      expect(events[0], isNull);
      expect(
        events[1],
        isA<ComfyProgress>()
            .having((e) => e.promptId, 'promptId', _imageId)
            .having((e) => e.value, 'value', 3)
            .having((e) => e.max, 'max', 8),
      );
      expect(
        events[2],
        isA<ComfyExecuting>()
            .having((e) => e.promptId, 'promptId', _imageId)
            .having((e) => e.node, 'node', '3'),
      );
      expect(
        events[3],
        isA<ComfyDone>().having((e) => e.promptId, 'promptId', _imageId),
      );
      expect(
        events[4],
        isA<ComfyFailed>()
            .having((e) => e.promptId, 'promptId', _errorId)
            .having((e) => e.nodeType, 'nodeType', 'KSampler')
            .having(
              (e) => e.message.split('\n').first,
              'prima riga',
              startsWith('HIP out of memory. Tried to allocate 1.25 GiB.'),
            ),
      );
      expect(
        events[5],
        isA<ComfyInterrupted>().having(
          (e) => e.promptId,
          'promptId',
          _stoppedId,
        ),
      );
    });

    test('la fine di un prompt è executing con il nodo null', () {
      final event = ComfyUiClient.parseEvent(
        '{"type": "executing", "data": {"node": null, "prompt_id": '
        '"$_imageId"}}',
      );

      expect(
        event,
        isA<ComfyExecuting>()
            .having((e) => e.promptId, 'promptId', _imageId)
            .having((e) => e.node, 'node', isNull),
      );
    });

    test('un\'anteprima binaria o un JSON sconosciuto: null', () {
      // Tipo 1 (PREVIEW_IMAGE), formato 2 (PNG), poi l'immagine.
      const png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
      final preview = String.fromCharCodes([0, 0, 0, 1, 0, 0, 0, 2, ...png]);
      for (final message in [
        preview,
        'non json',
        '[]',
        '{}',
        '{"type": "executed", "data": {"node": "9", "output": {}, '
            '"prompt_id": "$_imageId"}}',
        '{"type": "execution_start", "data": {"prompt_id": "$_imageId"}}',
        '{"type": "feature_flags", "data": {"supports_preview_metadata": '
            'true}}',
        '{"type": "progress", "data": {"value": 1, "max": 8}}',
        '{"type": "progress", "data": {"value": "1", "max": 8, '
            '"prompt_id": "$_imageId"}}',
        '{"type": "execution_success", "data": "$_imageId"}',
      ]) {
        expect(ComfyUiClient.parseEvent(message), isNull, reason: message);
      }
    });

    test('events apre /ws con il clientId e dà solo gli eventi', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      final socket = _FakeSocket(['non json', ...lines]);
      final events = await ComfyUiClient(
        'http://127.0.0.1:8188',
        socket: socket.call,
      ).events(_clientId).toList();

      expect(
        socket.asked.single.toString(),
        'ws://127.0.0.1:8188/ws?clientId=$_clientId',
      );
      expect(events.map((e) => e.runtimeType), [
        ComfyProgress,
        ComfyExecuting,
        ComfyDone,
        ComfyFailed,
        ComfyInterrupted,
      ]);
    });

    test('il WebSocket va sullo stesso host e porta, anche IPv6', () async {
      final socket = _FakeSocket(const []);
      await ComfyUiClient(
        'http://[::1]:8190/',
        socket: socket.call,
      ).events('abc').toList();

      expect(socket.asked.single.toString(), 'ws://[::1]:8190/ws?clientId=abc');
    });

    test('una connessione che cade chiude lo stream, senza errori', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      final socket = _FakeSocket([
        lines[1],
      ], error: const SocketException('Connection reset by peer'));
      final events = await ComfyUiClient(
        'http://127.0.0.1:8188',
        socket: socket.call,
      ).events(_clientId).toList();

      expect(events.single, isA<ComfyProgress>());
    });
  });

  group('un indirizzo rifiutato', () {
    test('ogni metodo nuovo dice null, falso o «Indirizzo non usabile», '
        'senza toccare il trasporto', () async {
      final get = _FakeGet({
        '/queue': ComfyHttpReply(200, _fixture('queue_busy.json')),
      });
      final post = _FakePost({
        '/prompt': ComfyHttpReply(200, _fixture('prompt_ok.json')),
      });
      final bytes = _FakeBytes({
        '/view': const [1],
      });
      final socket = _FakeSocket([_fixture('ws_messages.txt')]);
      final client = ComfyUiClient(
        'http://192.168.1.20:8188',
        get: get.call,
        post: post.call,
        getBytes: bytes.call,
        socket: socket.call,
      );

      expect(await client.queue(), isNull);
      expect(await client.bootId(), isNull);
      expect(await client.templatesIndexRaw(), isNull);
      expect(await client.templateRaw('image_flux2'), isNull);
      expect(await client.templateThumbnail('image_flux2'), isNull);
      expect(await client.objectInfoRaw(), isNull);
      expect(await client.userWorkflows(), isNull);
      final submit = await client.submitPrompt(
        _graph,
        promptId: _okId,
        clientId: _clientId,
      );
      expect(submit.ok, isFalse);
      expect(
        submit.error,
        'Indirizzo non usabile: '
        'Solo indirizzi locali (127.0.0.1, localhost, ::1)',
      );
      expect(await client.interrupt(_okId), isFalse);
      expect(await client.deleteQueued(_okId), isFalse);
      expect(await client.free(), isFalse);
      expect(await client.history(_okId), isNull);
      expect(
        await client.view(const ComfyOutputFile(filename: 'a.png')),
        isNull,
      );
      expect(await client.events(_clientId).toList(), isEmpty);

      expect(get.asked, isEmpty);
      expect(post.asked, isEmpty);
      expect(bytes.asked, isEmpty);
      expect(socket.asked, isEmpty);
    });
  });

  group('contro un server vero sul loopback', () {
    late HttpServer server;
    HttpOverrides? savedOverrides;

    setUp(() async {
      // flutter_test risponde 400 a ogni richiesta HTTP: qui serve la rete vera.
      savedOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = savedOverrides;
    });

    String base() => 'http://127.0.0.1:${server.port}';

    test('una risposta vera si legge: 200 e /system_stats', () async {
      server.listen((request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(_systemStats);
        await request.response.close();
      });
      final client = ComfyUiClient(base());

      final stats = await client.systemStats();

      expect(stats!.version, '0.44.0');
      expect(stats.deviceFor(34208743424)!.vramFree, 10200547328);
    });

    test('un 302 verso un altro server non si segue', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var otherHits = 0;
      other.listen((request) async {
        otherHits++;
        request.response.write('{}');
        await request.response.close();
      });
      server.listen((request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${other.port}/system_stats',
        );
        await request.response.close();
      });
      final client = ComfyUiClient(base());

      expect(await client.isUp(), isFalse);
      expect(await client.systemStats(), isNull);
      expect(otherHits, 0);
    });

    test('un indirizzo con domanda non viene nemmeno interrogato', () async {
      var hits = 0;
      server.listen((request) async {
        hits++;
        request.response.write('{}');
        await request.response.close();
      });
      final client = ComfyUiClient('${base()}/?x=1');

      expect(await client.isUp(), isFalse);
      expect(hits, 0);
    });

    test('un corpo oltre 1 MB non è «su»', () async {
      server.listen((request) async {
        try {
          request.response.statusCode = HttpStatus.ok;
          request.response.add(
            List<int>.filled(ComfyUiClient.maxBodyBytes + 1, 0x20),
          );
          await request.response.close();
        } catch (_) {
          // Il client ha smesso di leggere al tetto: niente da fare qui.
        }
      });
      final client = ComfyUiClient(base());

      expect(await client.isUp(), isFalse);
      expect(await client.systemStats(), isNull);
      expect(await client.loaders(), isNull);
    });

    test('un server più lento di 2 s non è «su» entro circa 2,5 s', () async {
      final release = Completer<void>();
      server.listen((request) async {
        await release.future;
        try {
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
        } catch (_) {
          // Il client se n'è andato allo scadere: niente da fare.
        }
      });
      final client = ComfyUiClient(base());
      final watch = Stopwatch()..start();

      final up = await client.isUp();
      watch.stop();
      release.complete();

      expect(up, isFalse);
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 2500)));
    });

    /// Il server risponde 200 con il corpo di [bodies] per percorso, 404
    /// altrove.
    void serve(Map<String, List<int>> bodies) {
      server.listen((request) async {
        try {
          final body = bodies[request.uri.path];
          if (body == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            request.response.add(body);
          }
          await request.response.close();
        } catch (_) {
          // Il client ha smesso di leggere al tetto: niente da fare qui.
        }
      });
    }

    /// [n] byte di testo.
    Uint8List text(int n) => Uint8List(n)..fillRange(0, n, 0x78);

    test('ogni lettura ha il suo tetto, non più 1 MB per tutte', () async {
      const mb = 1024 * 1024;
      final longQueue = utf8.encode(
        jsonEncode({
          'queue_running': ['x' * (mb + mb ~/ 2)],
          'queue_pending': ['a', 'b'],
        }),
      );
      serve({
        '/queue': longQueue,
        '/templates/index.json': text(mb + mb ~/ 2),
        '/templates/big.json': text(mb + mb ~/ 2),
        '/templates/huge.json': text(2 * mb + 1),
        '/object_info': text(8 * mb + 1),
      });
      final client = ComfyUiClient(base());

      // Ogni lavoro in coda porta il suo grafo e il workflow del browser.
      expect(await client.queue(), (running: 1, pending: 2));
      expect(await client.templatesIndexRaw(), hasLength(mb + mb ~/ 2));
      expect(await client.templateRaw('big'), hasLength(mb + mb ~/ 2));
      expect(await client.templateRaw('huge'), isNull);
      expect(await client.objectInfoRaw(), isNull);
    });

    test('/object_info intero passa 1 MB', () async {
      serve({'/object_info': text(2 * 1024 * 1024)});

      expect(
        await ComfyUiClient(base()).objectInfoRaw(),
        hasLength(2 * 1024 * 1024),
      );
    });

    test('i byte di un\'anteprima si leggono, oltre 4 MB no', () async {
      const mb = 1024 * 1024;
      final small = Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0x00]);
      serve({
        '/templates/small-1.webp': small,
        // Come video_ltx2_3_i2v-1.webp, la più grande vista: 1,9 MB.
        '/templates/video-1.webp': Uint8List(1912388),
        '/templates/huge-1.webp': Uint8List(4 * mb + 1),
      });
      final client = ComfyUiClient(base());

      expect(await client.templateThumbnail('small'), small);
      expect(await client.templateThumbnail('video'), hasLength(1912388));
      expect(await client.templateThumbnail('huge'), isNull);
      expect(await client.templateThumbnail('missing'), isNull);
    });

    test('la POST manda JSON a /prompt e legge la risposta', () async {
      String? method;
      String? path;
      String? type;
      Object? body;
      server.listen((request) async {
        method = request.method;
        path = request.uri.path;
        type = request.headers.contentType?.mimeType;
        body = jsonDecode(await utf8.decoder.bind(request).join());
        request.response.write(_fixture('prompt_ok.json'));
        await request.response.close();
      });

      final submit = await ComfyUiClient(
        base(),
      ).submitPrompt(_graph, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isTrue);
      expect(submit.promptId, _okId);
      expect(method, 'POST');
      expect(path, '/prompt');
      expect(type, 'application/json');
      expect(body, {
        'prompt': _graph,
        'prompt_id': _okId,
        'client_id': _clientId,
      });
    });

    test('il corpo di un 400 si legge: dice perché', () async {
      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.badRequest;
        request.response.write(_fixture('prompt_error.json'));
        await request.response.close();
      });

      final submit = await ComfyUiClient(
        base(),
      ).submitPrompt(_graph, promptId: _okId, clientId: _clientId);

      expect(submit.ok, isFalse);
      expect(submit.error, _samplerError);
    });

    test('una POST che riceve un 302 non lo segue', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var otherHits = 0;
      other.listen((request) async {
        otherHits++;
        await request.response.close();
      });
      server.listen((request) async {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${other.port}/interrupt',
        );
        await request.response.close();
      });

      expect(await ComfyUiClient(base()).interrupt(_okId), isFalse);
      expect(otherHits, 0);
    });

    test('il WebSocket porta il clientId e scarta le anteprime', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      String? path;
      String? clientId;
      server.listen((request) async {
        path = request.uri.path;
        clientId = request.uri.queryParameters['clientId'];
        final ws = await WebSocketTransformer.upgrade(request);
        ws.add(lines[0]);
        // Un'anteprima: tipo 1, formato 2 (PNG), poi i byte.
        ws.add(Uint8List.fromList([0, 0, 0, 1, 0, 0, 0, 2, 0x89, 0x50]));
        ws.add(lines[1]);
        ws.add(lines[3]);
        await ws.close();
      });

      final events = await ComfyUiClient(base()).events(_clientId).toList();

      expect(path, '/ws');
      expect(clientId, _clientId);
      expect(events.map((e) => e.runtimeType), [ComfyProgress, ComfyDone]);
    });

    test('un server che non apre il WebSocket: stream vuoto', () async {
      server.listen((request) async {
        request.response.write('{}');
        await request.response.close();
      });

      expect(await ComfyUiClient(base()).events(_clientId).toList(), isEmpty);
    });

    test('una stretta di mano senza risposta finisce entro il tempo', () async {
      final release = Completer<void>();
      server.listen((request) async {
        await release.future;
        try {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          await request.response.close();
        } catch (_) {
          // Il client se n'è andato allo scadere: niente da fare.
        }
      });
      final client = ComfyUiClient(
        base(),
        timeout: const Duration(milliseconds: 300),
      );
      final watch = Stopwatch()..start();

      final events = await client.events(_clientId).toList();
      watch.stop();
      release.complete();

      expect(events, isEmpty);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('un 302 sulla stretta di mano non si segue', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var otherHits = 0;
      other.listen((request) async {
        otherHits++;
        try {
          final ws = await WebSocketTransformer.upgrade(request);
          ws.done.ignore();
          ws.add(lines[1]);
          await ws.close();
        } catch (_) {
          // Non è una stretta di mano: niente da fare.
        }
      });
      server.listen((request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${other.port}/ws?clientId=$_clientId',
        );
        await request.response.close();
      });

      final events = await ComfyUiClient(
        base(),
      ).events(_clientId).toList().timeout(const Duration(seconds: 3));

      expect(events, isEmpty);
      expect(otherHits, 0);
    });

    test('un frame oltre 8 MB chiude lo stream, senza eventi', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      const cap = 8 * 1024 * 1024;
      // Un `progress` vero, gonfiato a un byte oltre il tetto: senza tetto
      // sarebbe un evento.
      final head =
          '{"type": "progress", "data": {"value": 1, "max": 8, '
          '"prompt_id": "$_imageId", "node": "3", "pad": "';
      const tail = '"}}';
      final big = '$head${'x' * (cap + 1 - head.length - tail.length)}$tail';
      server.listen((request) async {
        try {
          final ws = await WebSocketTransformer.upgrade(request);
          ws.done.ignore();
          ws.listen((_) {}, onError: (Object _) {}, cancelOnError: true);
          ws.add(big);
          ws.add(lines[1]);
          await ws.close();
        } catch (_) {
          // Il client ha chiuso per primo: niente da fare.
        }
      });

      final events = await ComfyUiClient(
        base(),
      ).events(_clientId).toList().timeout(const Duration(seconds: 5));

      expect(utf8.encode(big), hasLength(cap + 1));
      expect(events, isEmpty);
    });

    test('cancellare mentre ComfyUI tace chiude subito il WebSocket', () async {
      final lines = _fixture('ws_messages.txt').trim().split('\n');
      final serverSawClose = Completer<void>();
      server.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(request);
        ws.done.ignore();
        ws.listen(
          (_) {},
          onError: (Object _) {},
          onDone: () {
            if (!serverSawClose.isCompleted) serverSawClose.complete();
          },
        );
        ws.add(lines[1]);
        // Poi silenzio, come ComfyUI mentre carica un modello.
      });
      final first = Completer<void>();
      final subscription = ComfyUiClient(base()).events(_clientId).listen((_) {
        if (!first.isCompleted) first.complete();
      });
      await first.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final watch = Stopwatch()..start();
      await subscription.cancel().timeout(const Duration(seconds: 1));
      watch.stop();

      expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
      await serverSawClose.future.timeout(const Duration(seconds: 1));
    });
  });

  group('uploadImage', () {
    Uri? to;
    List<int>? sent;
    ComfyUiClient client(ComfyHttpReply reply) => ComfyUiClient(
      ComfyUiClient.defaultBaseUrl,
      upload: (url, body, type, _) async {
        to = url;
        sent = body;
        return reply;
      },
    );
    setUp(() => to = sent = null);

    test('into our own folder, by the name asked', () async {
      final name = await client(
        const ComfyHttpReply(
          200,
          '{"name":"a.png","subfolder":"brainiac","type":"input"}',
        ),
      ).uploadImage([1, 2, 3], 'a.png');
      expect(name, 'brainiac/a.png');
      expect(to!.path, '/upload/image');
      expect(latin1.decode(sent!), contains('filename="a.png"'));
    });

    test('a refusal or an odd name is null', () async {
      final c = client(const ComfyHttpReply(500, ''));
      expect(await c.uploadImage([1], 'a.png'), isNull);
      sent = null;
      expect(await c.uploadImage([1], '../a.png'), isNull);
      expect(await c.uploadImage([1], 'a".png'), isNull);
      expect(sent, isNull);
    });
  });
}
