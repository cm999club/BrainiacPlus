import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('metricsExporterEnabled', () {
    test('defaults to true, also from a pre-existing settings file', () {
      expect(const ExtendedAppSettings().metricsExporterEnabled, isTrue);
      // Absent key = settings written before the exporter existed.
      expect(
        ExtendedAppSettings.fromJson(const {}).metricsExporterEnabled,
        isTrue,
      );
    });

    test('false survives a toJson/fromJson roundtrip', () {
      const s = ExtendedAppSettings(metricsExporterEnabled: false);
      final back = ExtendedAppSettings.fromJson(s.toJson());
      expect(back.metricsExporterEnabled, isFalse);
    });

    test('copyWith flips only this field', () {
      const s = ExtendedAppSettings(aiFailoverEnabled: false);
      final flipped = s.copyWith(metricsExporterEnabled: false);
      expect(flipped.metricsExporterEnabled, isFalse);
      expect(flipped.aiFailoverEnabled, isFalse);
      expect(s.metricsExporterEnabled, isTrue);
    });
  });

  group('otlpExportEnabled', () {
    test('defaults to true, roundtrips false', () {
      expect(const ExtendedAppSettings().otlpExportEnabled, isTrue);
      expect(ExtendedAppSettings.fromJson(const {}).otlpExportEnabled, isTrue);
      const s = ExtendedAppSettings(otlpExportEnabled: false);
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).otlpExportEnabled,
        isFalse,
      );
      expect(s.copyWith(otlpExportEnabled: true).otlpExportEnabled, isTrue);
    });
  });

  group('voiceRepliesEnabled', () {
    test('default OFF (outgoing audio is opt-in), roundtrips true', () {
      expect(const ExtendedAppSettings().voiceRepliesEnabled, isFalse);
      expect(
        ExtendedAppSettings.fromJson(const {}).voiceRepliesEnabled,
        isFalse,
      );
      const s = ExtendedAppSettings(voiceRepliesEnabled: true);
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).voiceRepliesEnabled,
        isTrue,
      );
    });
  });

  group('decisionEngineDevice', () {
    test('defaults to auto, also for old settings files', () {
      expect(const ExtendedAppSettings().decisionEngineDevice, 'auto');
      expect(
        ExtendedAppSettings.fromJson(const {}).decisionEngineDevice,
        'auto',
      );
    });

    test('round-trips through JSON', () {
      final s = const ExtendedAppSettings().copyWith(
        decisionEngineDevice: 'cpu',
      );
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).decisionEngineDevice,
        'cpu',
      );
    });
  });

  group('qwenModel', () {
    test('defaults to the normal GGUF, also for old settings files', () {
      expect(const ExtendedAppSettings().qwenModel, 'normale');
      expect(ExtendedAppSettings.fromJson(const {}).qwenModel, 'normale');
    });

    test('round-trips through JSON', () {
      final s = const ExtendedAppSettings().copyWith(qwenModel: 'abliterated');
      expect(s.toJson()['qwenModel'], 'abliterated');
      expect(ExtendedAppSettings.fromJson(s.toJson()).qwenModel, 'abliterated');
    });

    test("another build's name is kept, and reads as the normal GGUF", () {
      final s = ExtendedAppSettings.fromJson(const {'qwenModel': 'altro'});
      expect(s.qwenModel, 'altro');
      expect(QwenModel.parse(s.qwenModel), QwenModel.normale);
    });
  });

  group('ds4Model', () {
    test('defaults to none: ds4flash.gguf, as before', () {
      expect(const ExtendedAppSettings().ds4Model, '');
      expect(ExtendedAppSettings.fromJson(const {}).ds4Model, '');
      expect(const ExtendedAppSettings().ds4ModelId, LocalAiPresets.ds4Model);
    });

    test('survives the settings file', () {
      final s = const ExtendedAppSettings().copyWith(
        ds4Model: 'GLM-5.3-Flash-Q2.gguf',
      );
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).ds4Model,
        'GLM-5.3-Flash-Q2.gguf',
      );
    });

    test('a known file asks DS4 for its id; an unknown one for the '
        'default', () {
      expect(
        const ExtendedAppSettings(ds4Model: 'GLM-5.3-Flash-Q2.gguf').ds4ModelId,
        'glm-5.3-flash',
      );
      expect(
        const ExtendedAppSettings(ds4Model: 'foo.gguf').ds4ModelId,
        LocalAiPresets.ds4Model,
      );
    });

    test('the target of DS4 asks for the chosen model', () {
      expect(
        const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ds4Model: 'GLM-5.3-Flash-Q2.gguf',
        ).aiTarget.model,
        'glm-5.3-flash',
      );
    });
  });
}
