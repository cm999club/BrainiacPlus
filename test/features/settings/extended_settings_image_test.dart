import 'dart:convert';

import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('impostazioni delle immagini', () {
    test('di default: nessun motore, indirizzo di ComfyUI, nessun modello', () {
      const settings = ExtendedAppSettings();

      expect(settings.imageBackend, 'none');
      expect(settings.imageEndpoint, 'http://127.0.0.1:8188');
      expect(settings.imageEndpoint, ComfyUiClient.defaultBaseUrl);
      expect(settings.imageModel, '');
    });

    test('sopravvivono al giro JSON insieme alle altre', () {
      const settings = ExtendedAppSettings(
        ollamaModelName: 'qwen3:32b',
        imageBackend: 'comfyui',
        imageEndpoint: 'http://localhost:8190',
        imageModel: 'sdxl/juggernaut.safetensors',
      );

      final json =
          jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>;
      final back = ExtendedAppSettings.fromJson(json);

      expect(json['imageBackend'], 'comfyui');
      expect(json['imageEndpoint'], 'http://localhost:8190');
      expect(json['imageModel'], 'sdxl/juggernaut.safetensors');
      expect(back.imageBackend, 'comfyui');
      expect(back.imageEndpoint, 'http://localhost:8190');
      expect(back.imageModel, 'sdxl/juggernaut.safetensors');
      expect(back.ollamaModelName, 'qwen3:32b');
    });

    test('un file di prima delle immagini legge i valori di default', () {
      final old = ExtendedAppSettings.fromJson({
        'ollamaModelName': 'qwen3:32b',
        'aiBackendPreset': 'ollama',
      });

      expect(old.imageBackend, 'none');
      expect(old.imageEndpoint, ComfyUiClient.defaultBaseUrl);
      expect(old.imageModel, '');
      expect(old.ollamaModelName, 'qwen3:32b');
    });

    test('un motore che questa build non conosce diventa nessuno', () {
      final odd = ExtendedAppSettings.fromJson({'imageBackend': 'replicate'});
      final notText = ExtendedAppSettings.fromJson({
        'imageBackend': 42,
        'imageEndpoint': ['x'],
        'imageModel': null,
      });

      expect(odd.imageBackend, 'none');
      expect(notText.imageBackend, 'none');
      expect(notText.imageEndpoint, ComfyUiClient.defaultBaseUrl);
      expect(notText.imageModel, '');
    });

    test('copyWith cambia solo i campi indicati', () {
      const base = ExtendedAppSettings(imageBackend: 'comfyui');

      final next = base.copyWith(imageModel: 'a.safetensors');

      expect(next.imageBackend, 'comfyui');
      expect(next.imageModel, 'a.safetensors');
      expect(next.imageEndpoint, ComfyUiClient.defaultBaseUrl);
    });
  });

  // Il modello di chat che dichiara di leggere le immagini le legge lui
  // (spec 2026-11-20-images-settings, fase 3), finché la persona non le
  // manda al lettore in Ollama.
  group('chi legge le immagini quando il modello di chat sa leggerle', () {
    test('di default il modello di chat', () {
      expect(const ExtendedAppSettings().visionUseChatEngine, isTrue);
    });

    test('un file di prima della scelta legge il modello di chat', () {
      final old = ExtendedAppSettings.fromJson({
        'ollamaVisionModel': 'gemma4:12b',
      });
      expect(old.visionUseChatEngine, isTrue);
      expect(old.ollamaVisionModel, 'gemma4:12b');
    });

    test('spento sopravvive al giro JSON', () {
      const settings = ExtendedAppSettings(
        ollamaVisionModel: 'gemma4:12b',
        visionUseChatEngine: false,
      );
      final json =
          jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>;
      expect(json['visionUseChatEngine'], isFalse);
      final back = ExtendedAppSettings.fromJson(json);
      expect(back.visionUseChatEngine, isFalse);
      expect(back.ollamaVisionModel, 'gemma4:12b');
    });

    test('copyWith lo cambia e lo tiene', () {
      const base = ExtendedAppSettings();
      final off = base.copyWith(visionUseChatEngine: false);
      expect(off.visionUseChatEngine, isFalse);
      expect(off.copyWith(imageModel: 'x').visionUseChatEngine, isFalse);
    });
  });
}
