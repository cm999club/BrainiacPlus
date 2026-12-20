import 'dart:io';

import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/ds4_model.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _flashOld =
    'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix.gguf';

Ds4ControlService _service({Future<Object?> Function()? modelsJson}) =>
    Ds4ControlService(
      home: '/h',
      isLinux: true,
      pathExists: (_) => true,
      probeModels: () async => null,
      gpuHolder: () async => null,
      modelsJson: modelsJson ?? () async => null,
    );

void main() {
  group('the GGUFs on disk', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ds4_gguf'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('lists the models, with their bytes, and leaves out encoders, '
        'drafts and other files', () async {
      File('${dir.path}/$_flashOld').writeAsBytesSync(List.filled(12, 0));
      File('${dir.path}/foo.gguf').writeAsBytesSync(List.filled(3, 0));
      File(
        '${dir.path}/GLM-5.3-Flash-Vision-Encoder.gguf',
      ).writeAsBytesSync(const [0]);
      File('${dir.path}/notes.txt').writeAsStringSync('x');
      final found = await listDs4DiskModels(dir.path);
      expect([for (final m in found) m.file], [_flashOld, 'foo.gguf']);
      expect(found.first.bytes, 12);
      expect(found.first.model, Ds4Model.flashQ2);
      expect(found.last.model, isNull);
    });

    test('a folder that is not there is an empty list', () async {
      expect(await listDs4DiskModels('${dir.path}/nope'), isEmpty);
    });
  });

  test('the provider reads DS4\'s own gguf/ folder', () async {
    String? asked;
    final container = ProviderContainer(
      overrides: [
        ds4ControlServiceProvider.overrideWithValue(_service()),
        ds4DiskListerProvider.overrideWithValue((d) async {
          asked = d;
          return const [Ds4DiskModel(file: 'foo.gguf', bytes: 1)];
        }),
      ],
    );
    addTearDown(container.dispose);
    final models = await container.read(ds4DiskModelsProvider.future);
    expect(asked, '/h/ai/ds4/gguf');
    expect(models.single.file, 'foo.gguf');
  });

  group('the installed build', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ds4_build'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('its binary says which families it loads', () async {
      final file = File('${dir.path}/ds4-server')
        ..writeAsBytesSync([
          0x7f,
          ...'deepseek4.block_count'.codeUnits,
          0,
          ...'glm-dsa'.codeUnits,
          0,
        ]);
      expect(await readDs4BuildArchs(file.path), {'deepseek4', 'glm-dsa'});
    });

    test('no binary: unknown', () async {
      expect(await readDs4BuildArchs('${dir.path}/missing'), isNull);
    });

    test('the provider reads DS4\'s own binary', () async {
      String? asked;
      final container = ProviderContainer(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_service()),
          ds4BuildReaderProvider.overrideWithValue((path) async {
            asked = path;
            return const {'deepseek4'};
          }),
        ],
      );
      addTearDown(container.dispose);
      expect(await container.read(ds4BuildArchsProvider.future), {'deepseek4'});
      expect(asked, '/h/ai/ds4/ds4-server');
    });
  });

  group('the model DS4 holds', () {
    test('/v1/models gives its id and name', () async {
      final s = _service(
        modelsJson: () async => {
          'object': 'list',
          'data': [
            {'id': 'glm-5.3-flash', 'name': 'GLM 5.3 Flash'},
          ],
        },
      );
      final m = await s.loadedModel();
      expect(m?.id, 'glm-5.3-flash');
      expect(m?.name, 'GLM 5.3 Flash');
    });

    test('nothing on the port, or another server there: none', () async {
      expect(await _service().loadedModel(), isNull);
      final other = _service(
        modelsJson: () async => {
          'data': [
            {'id': 'qwen3:32b'},
          ],
        },
      );
      expect(await other.loadedModel(), isNull);
    });

    test('the provider asks only while DS4 answers', () async {
      var up = false;
      final container = ProviderContainer(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(
            _service(
              modelsJson: () async => {
                'data': [
                  {'id': 'deepseek-v4-flash', 'name': 'DeepSeek V4 Flash'},
                ],
              },
            ),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => EngineLive(up: {LocalAiBackend.ds4: up}),
          ),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(ds4LoadedModelProvider, (_, _) {});
      addTearDown(sub.close);
      expect(await container.read(ds4LoadedModelProvider.future), isNull);

      up = true;
      container.invalidate(enginesLiveProvider);
      await container.read(enginesLiveProvider.future);
      expect(
        (await container.read(ds4LoadedModelProvider.future))?.id,
        'deepseek-v4-flash',
      );
    });
  });
}
