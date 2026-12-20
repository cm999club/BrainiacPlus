import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pure readers of the machine probe: os-release, ROCm's version file,
/// nvidia-smi, df, and who holds the GPU.
void main() {
  group('osLabelFrom', () {
    test('NAME and VERSION_ID', () {
      const osRelease = '''
PRETTY_NAME="Ubuntu 26.04.1 LTS"
NAME="Ubuntu"
VERSION_ID="26.04"
VERSION="26.04.1 LTS (Resolute Raccoon)"
ID=ubuntu
''';
      expect(osLabelFrom(osRelease), 'Ubuntu 26.04');
    });

    test('only PRETTY_NAME', () {
      expect(
        osLabelFrom('PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n'),
        'Debian GNU/Linux 13 (trixie)',
      );
    });

    test('nothing readable: null', () {
      expect(osLabelFrom(''), isNull);
      expect(osLabelFrom('# a comment\n'), isNull);
    });
  });

  group('rocmLabel', () {
    test('major and minor', () {
      expect(rocmLabel('7.2.2'), 'ROCm 7.2');
      expect(rocmLabel('7.2.2-56\n'), 'ROCm 7.2');
    });

    test('not a version: null', () {
      expect(rocmLabel(''), isNull);
      expect(rocmLabel('rocm'), isNull);
    });
  });

  group('parseNvidiaSmi', () {
    test('driver, compute capability, memory', () {
      final r = parseNvidiaSmi('550.54.15, 8.9, 8188')!;
      expect(r.driver, '550.54.15');
      expect(r.compute, 8.9);
      expect(r.vramMiB, 8188);
    });

    test('an error message is no NVIDIA', () {
      expect(
        parseNvidiaSmi(
          'NVIDIA-SMI has failed because it could not communicate with the '
          'NVIDIA driver.',
        ),
        isNull,
      );
      expect(parseNvidiaSmi(''), isNull);
    });
  });

  test('parseDfAvail', () {
    expect(parseDfAvail('     Avail\n2007897923584\n'), 2007897923584);
    expect(parseDfAvail('     Avail\n'), isNull);
    expect(parseDfAvail(''), isNull);
  });

  group('gpuNowFrom', () {
    test('DS4 holds the GPU, with room for its growth', () {
      final now = gpuNowFrom(
        usedBytes: 24652441190,
        totalBytes: 34208743424,
        ds4Up: true,
        qwenUp: false,
        ollamaLoaded: const [],
        processes: const [
          (
            name: 'ds4-server',
            command: '/home/u/ai/ds4/ds4-server --rocm',
            vramBytes: 23837068493,
          ),
        ],
        ds4PeakBytes: 25769803776,
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.kind, HolderKind.ds4);
      expect(now.holder!.label, 'DS4');
      expect(now.holder!.bytes, 23837068493);
      expect(now.holder!.peakBytes, 25769803776);
      expect(
        now.roomBytes,
        34208743424 - 24652441190 - 2147483648 - (25769803776 - 23837068493),
      );
    });

    test('DS4 above its old peak: the peak follows it', () {
      final now = gpuNowFrom(
        usedBytes: 24652441190,
        totalBytes: 34208743424,
        ds4Up: true,
        qwenUp: false,
        ollamaLoaded: const [],
        processes: const [
          (name: 'ds4-server', command: 'ds4-server', vramBytes: 23837068493),
        ],
        ds4PeakBytes: 20 * gib,
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.peakBytes, 23837068493);
      expect(now.growthBytes, 0);
    });

    test('Qwen with its llama-server on 8081', () {
      final now = gpuNowFrom(
        usedBytes: 28000000000,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: true,
        ollamaLoaded: const [],
        processes: const [
          (
            name: 'llama-server',
            command: 'llama-server -m q.gguf --port 8081',
            vramBytes: 27477815296,
          ),
          (
            name: 'llama-server',
            command: 'llama-server -m other.gguf --port 9000',
            vramBytes: 1000000000,
          ),
        ],
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.kind, HolderKind.qwen);
      expect(now.holder!.label, 'Qwen');
      expect(now.holder!.bytes, 27477815296);
    });

    test('Qwen up but its process unreadable: the GGUF\'s figure', () {
      final now = gpuNowFrom(
        usedBytes: 26628797235,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: true,
        ollamaLoaded: const [],
        processes: const [],
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.kind, HolderKind.qwen);
      expect(now.holder!.bytes, 26000000000);
    });

    test('Ollama holding a model', () {
      final now = gpuNowFrom(
        usedBytes: 10300000000,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: false,
        ollamaLoaded: const [('gemma4:12b', 9663676416)],
        processes: const [],
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.kind, HolderKind.ollama);
      expect(now.holder!.label, 'gemma4:12b');
      expect(now.holder!.ollamaModel, 'gemma4:12b');
      expect(now.holder!.bytes, 9663676416);
      expect(now.ollamaLoaded, {'gemma4:12b': 9663676416});
    });

    test('ComfyUI holding more than an Ollama model', () {
      // What ComfyUI's container runs, read from /proc on this machine:
      // `cd /comfyui` first, so no «comfyui» in the command line.
      final now = gpuNowFrom(
        usedBytes: 29000000000,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: false,
        ollamaLoaded: [('qwen3-vl:4b', 8 * gib)],
        processes: [
          (
            name: 'python',
            command: 'python main.py --listen 0.0.0.0 --port 8188',
            vramBytes: 19 * gib,
          ),
        ],
        qwenFallbackBytes: 26000000000,
        comfyPort: 8188,
      )!;
      expect(now.holder!.kind, HolderKind.comfyui);
      expect(now.holder!.label, 'ComfyUI');
      expect(now.holder!.bytes, 19 * gib);
      expect(now.ollamaLoaded, {'qwen3-vl:4b': 8 * gib});
    });

    test('ComfyUI is its main.py on its port, however the port is written', () {
      for (final command in [
        'python main.py --listen 0.0.0.0 --port 8188',
        'python3 ./main.py --port=8188',
        '/opt/venv/bin/python /comfyui/main.py --listen',
      ]) {
        final now = gpuNowFrom(
          usedBytes: 29000000000,
          totalBytes: 34208743424,
          ds4Up: false,
          qwenUp: false,
          ollamaLoaded: [('gemma4:12b', 9663676416)],
          processes: [(name: 'python', command: command, vramBytes: 20 * gib)],
          qwenFallbackBytes: 26000000000,
          comfyPort: 8188,
        )!;
        expect(now.holder!.label, 'ComfyUI', reason: command);
      }
    });

    test('a main.py on another port, or with no port, is not ComfyUI', () {
      for (final command in [
        'python main.py --listen 0.0.0.0 --port 9000',
        'python main.py --listen 0.0.0.0',
        'python app.py --port 8188',
      ]) {
        final now = gpuNowFrom(
          usedBytes: 29000000000,
          totalBytes: 34208743424,
          ds4Up: false,
          qwenUp: false,
          ollamaLoaded: [('gemma4:12b', 9663676416)],
          processes: [(name: 'python', command: command, vramBytes: 20 * gib)],
          qwenFallbackBytes: 26000000000,
          comfyPort: 8188,
        )!;
        expect(now.holder!.label, 'gemma4:12b', reason: command);
      }
    });

    test('the Ollama model holding more than ComfyUI', () {
      final now = gpuNowFrom(
        usedBytes: 12000000000,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: false,
        ollamaLoaded: [('gemma4:12b', 10 * gib)],
        processes: [
          (
            name: 'python',
            command: '/opt/venv/bin/python /comfyui/main.py',
            vramBytes: 155975680,
          ),
        ],
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder!.kind, HolderKind.ollama);
    });

    test('nobody holds it', () {
      final now = gpuNowFrom(
        usedBytes: 644245094,
        totalBytes: 34208743424,
        ds4Up: false,
        qwenUp: false,
        ollamaLoaded: const [],
        processes: const [],
        qwenFallbackBytes: 26000000000,
      )!;
      expect(now.holder, isNull);
      expect(now.rawFreeBytes, 34208743424 - 644245094);
    });

    test('used or total unknown: no reading', () {
      for (final (used, total) in [(null, 34208743424), (1, null)]) {
        expect(
          gpuNowFrom(
            usedBytes: used,
            totalBytes: total,
            ds4Up: true,
            qwenUp: false,
            ollamaLoaded: const [],
            processes: const [],
            qwenFallbackBytes: 26000000000,
          ),
          isNull,
        );
      }
    });
  });
}
