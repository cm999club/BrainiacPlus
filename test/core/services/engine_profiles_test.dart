import 'package:brainiac_plus/core/services/engine_profiles.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The questions the user asked on 2026-10-12, answered by the profiles
  // the picker shows. If a fact changes, these change with it.
  group('the facts the user asked about', () {
    test('every engine has a profile', () {
      for (final b in LocalAiBackend.values) {
        final p = EngineProfile.of(b);
        expect(p.backend, b);
        expect(p.home, isNotEmpty);
        expect(p.architecture, isNotEmpty);
        expect(p.explanation, isNotEmpty);
      }
    });

    test('DS4 is the one that streams experts from the SSD', () {
      final ds4 = EngineProfile.of(LocalAiBackend.ds4);
      expect(ds4.home, contains('SSD'));
      expect(ds4.architecture, contains('Mixture-of-Experts'));
    });

    test('Qwen is dense, all in VRAM, and does not touch the SSD', () {
      final qwen = EngineProfile.of(LocalAiBackend.llamacpp);
      expect(qwen.architecture.toLowerCase(), contains('dens'));
      expect(qwen.home, contains('VRAM'));
      expect(qwen.explanation, contains('non legge esperti dall\'SSD'));
    });

    test('Ollama and Qwen run on the same engine family', () {
      final ollama = EngineProfile.of(LocalAiBackend.ollama);
      expect(ollama.architecture, contains('llama.cpp'));
      expect(ollama.explanation, contains('stesso motore'));
    });

    test('only DS4 and Qwen are started from the app', () {
      expect(
        [
          for (final b in LocalAiBackend.values)
            if (EngineProfile.of(b).startable) b,
        ],
        [LocalAiBackend.ds4, LocalAiBackend.llamacpp],
      );
    });
  });

  group('speedLine', () {
    test('Qwen live: average generation and prompt reading', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:prompt_tokens_total 43796\n'
        'llamacpp:prompt_seconds_total 48.07\n'
        'llamacpp:tokens_predicted_total 90321\n'
        'llamacpp:tokens_predicted_seconds_total 1888.43\n',
      );
      // Whatever the GGUF: the average is of the one the server holds.
      for (final q in QwenModel.values) {
        final line = EngineProfile.speedLine(
          LocalAiBackend.llamacpp,
          t,
          qwenModel: q,
        );
        // The source is in the text (D8): a number that is not of a live
        // call says where it comes from.
        expect(line.text, 'media 48 tok/s · lettura 911 tok/s', reason: q.name);
        expect(line.live, isTrue);
      }
    });

    test('while it generates the line still says «media»: the per-scrape '
        'gauge is gone (D10, D17)', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:predicted_tokens_seconds 52.4\n'
        'llamacpp:tokens_predicted_total 100\n'
        'llamacpp:tokens_predicted_seconds_total 2\n'
        'llamacpp:requests_processing 1\n',
      );
      final line = EngineProfile.speedLine(
        LocalAiBackend.llamacpp,
        t,
        qwenModel: QwenModel.normale,
      );
      expect(line.text, 'media 50 tok/s');
      expect(line.text, isNot(contains('ora ')));
      expect(line.live, isTrue);
    });

    test('without metrics: the measured reference, said as such', () {
      final ds4 = EngineProfile.speedLine(
        LocalAiBackend.ds4,
        null,
        qwenModel: QwenModel.abliterated,
      );
      expect(ds4.text, contains('2,4 tok/s'));
      expect(ds4.live, isFalse);
    });

    // Qwen's reference is its GGUF's measurement, the one the GGUF menu
    // shows: «45–56 tok/s (misurato il 12/10)» was the normal one's,
    // whatever ran.
    test("without metrics, Qwen's reference is its GGUF's", () {
      final normale = EngineProfile.speedLine(
        LocalAiBackend.llamacpp,
        null,
        qwenModel: QwenModel.normale,
      );
      expect(normale.text, '52–67 tok/s (misurato a ottobre–novembre)');
      expect(normale.live, isFalse);
      final abliterated = EngineProfile.speedLine(
        LocalAiBackend.llamacpp,
        null,
        qwenModel: QwenModel.abliterated,
      );
      expect(abliterated.text, '47–59 tok/s (misurato il 20 novembre)');
      expect(abliterated.live, isFalse);
      final turbo = EngineProfile.speedLine(
        LocalAiBackend.llamacpp,
        null,
        qwenModel: QwenModel.turbo,
      );
      expect(turbo.text, '34–44 tok/s (misurato il 20 novembre)');
      expect(turbo.live, isFalse);
    });
  });

  // How much of the GPU each engine takes, in its tile. Qwen's figure is
  // the GGUF's (~24,2 GB normal, ~26,8 GB abliterated, ~30,9 GB Turbo, with
  // the 64k context of qwenctl): «~24,5 GB su 32» was the normal one's,
  // whatever ran.
  group('gpuLine', () {
    test("Qwen's line is the GGUF's VRAM with qwenctl's 64k context", () {
      expect(
        EngineProfile.gpuLine(LocalAiBackend.llamacpp, QwenModel.normale),
        '~24,2 GB con 64k di contesto',
      );
      expect(
        EngineProfile.gpuLine(LocalAiBackend.llamacpp, QwenModel.abliterated),
        '~26,8 GB con 64k di contesto',
      );
      expect(
        EngineProfile.gpuLine(LocalAiBackend.llamacpp, QwenModel.turbo),
        '~30,9 GB con 64k di contesto',
      );
    });

    test("the other engines keep their own line, whatever Qwen's GGUF", () {
      const fixed = {
        LocalAiBackend.ollama: 'Quanto il modello (un 32B: ~20 GB)',
        LocalAiBackend.ds4: 'Quasi tutta: non convive con Qwen',
        LocalAiBackend.custom: 'Dipende dal server',
      };
      for (final MapEntry(key: b, value: line) in fixed.entries) {
        for (final q in QwenModel.values) {
          expect(
            EngineProfile.gpuLine(b, q),
            line,
            reason: '${b.name} ${q.name}',
          );
        }
      }
    });
  });

  group('tokPerSec, the number behind the GPU-time estimate', () {
    test("the measured reference, as a number: DS4 2,4, Qwen its GGUF's, "
        'the others none', () {
      expect(
        EngineProfile.of(LocalAiBackend.llamacpp).referenceTokPerSec,
        isNull,
      );
      expect(EngineProfile.of(LocalAiBackend.ds4).referenceTokPerSec, 2.4);
      expect(
        EngineProfile.of(LocalAiBackend.ollama).referenceTokPerSec,
        isNull,
      );
      expect(
        EngineProfile.of(LocalAiBackend.custom).referenceTokPerSec,
        isNull,
      );
    });

    test('Qwen live reads the average since the server started, never the '
        'per-scrape gauge that is gone (R10)', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:predicted_tokens_seconds 99.9\n'
        'llamacpp:tokens_predicted_total 9032\n'
        'llamacpp:tokens_predicted_seconds_total 188.1\n',
      );
      for (final q in QwenModel.values) {
        expect(
          EngineProfile.tokPerSec(LocalAiBackend.llamacpp, t, qwenModel: q),
          closeTo(9032 / 188.1, 1e-9),
          reason: q.name,
        );
      }
    });

    // Qwen's is its GGUF's, the middle of the measured range: 59,5 for the
    // normal one (52–67), 53 for abliterated (47–59), 39 for Turbo (34–44).
    test('without live numbers it is the reference; no reference is null', () {
      double? qwen(QwenModel q, [InferenceTelemetry? t]) =>
          EngineProfile.tokPerSec(LocalAiBackend.llamacpp, t, qwenModel: q);
      expect(qwen(QwenModel.normale), 59.5);
      expect(qwen(QwenModel.abliterated), 53);
      expect(qwen(QwenModel.turbo), 39);
      expect(
        qwen(
          QwenModel.abliterated,
          InferenceTelemetryService.parse('llamacpp:requests_processing 1\n'),
        ),
        53,
      );
      for (final q in QwenModel.values) {
        expect(
          EngineProfile.tokPerSec(LocalAiBackend.ds4, null, qwenModel: q),
          2.4,
        );
        expect(
          EngineProfile.tokPerSec(LocalAiBackend.ollama, null, qwenModel: q),
          isNull,
        );
        expect(
          EngineProfile.tokPerSec(LocalAiBackend.custom, null, qwenModel: q),
          isNull,
        );
      }
    });

    test('the Qwen telemetry is not Ollama\'s or DS4\'s speed', () {
      final t = InferenceTelemetryService.parse(
        'llamacpp:tokens_predicted_total 9032\n'
        'llamacpp:tokens_predicted_seconds_total 188.1\n',
      );
      expect(
        EngineProfile.tokPerSec(
          LocalAiBackend.ds4,
          t,
          qwenModel: QwenModel.normale,
        ),
        2.4,
      );
      expect(
        EngineProfile.tokPerSec(
          LocalAiBackend.ollama,
          t,
          qwenModel: QwenModel.normale,
        ),
        isNull,
      );
    });
  });

  test('tokPerSecond: whole numbers from 10, one Italian decimal below', () {
    expect(EngineProfile.formatRate(47.83), '48');
    expect(EngineProfile.formatRate(2.4), '2,4');
    // A whole number under 10 keeps no «,0»: «1,0 tok/s» would match the
    // readers' «never 0 tok/s» invariant on a slow but real speed.
    expect(EngineProfile.formatRate(1.0), '1');
    expect(EngineProfile.formatRate(0.96), '1');
  });

  test('DS4 names the models DwarfStar runs, not only DeepSeek', () {
    final text = EngineProfile.of(LocalAiBackend.ds4).explanation;
    for (final name in ['DwarfStar', 'DeepSeek', 'GLM', 'Qwen']) {
      expect(text, contains(name), reason: name);
    }
  });

  // The July build loads only DeepSeek V4 (review, 2026-11-20).
  test('DS4 says the GLMs need a recent build, and Qwen Metal or CUDA', () {
    final text = EngineProfile.of(LocalAiBackend.ds4).explanation;
    expect(text, contains('build'));
    expect(text, contains('Metal'));
  });
}
