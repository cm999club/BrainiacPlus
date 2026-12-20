import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Persistence of the per-agent model assignments.
///
/// The requirement that matters is backward compatibility: every settings
/// file already on disk was written without this key, and must read back as
/// "no assignments", never as a crash or a half-populated map.
void main() {
  group('agentModelOverrides persistence', () {
    test('defaults to empty', () {
      expect(const ExtendedAppSettings().agentModelOverrides, isEmpty);
    });

    test('round-trips through toJson/fromJson', () {
      const settings = ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        ollamaModelName: 'mistral-24b',
        agentModelOverrides: {
          'coordinator': AgentModelOverride(backendId: 'ds4', model: 'glm-5.2'),
          'terminal': AgentModelOverride(backendId: 'ollama'),
        },
      );

      final back = ExtendedAppSettings.fromJson(settings.toJson());

      expect(
        back.agentModelOverrides.keys,
        unorderedEquals(<String>['coordinator', 'terminal']),
      );
      expect(back.agentModelOverrides['coordinator']!.backendId, 'ds4');
      expect(back.agentModelOverrides['coordinator']!.model, 'glm-5.2');
      expect(back.agentModelOverrides['terminal']!.backendId, 'ollama');
      expect(back.agentModelOverrides['terminal']!.model, isNull);
    });

    test('a settings file written before this feature reads back empty', () {
      final legacy = <String, dynamic>{
        'aiBackendPreset': 'ds4',
        'aiFailoverEnabled': false,
        'ollamaModelName': 'mistral-24b',
      };
      final settings = ExtendedAppSettings.fromJson(legacy);
      expect(settings.agentModelOverrides, isEmpty);
      // The rest of the file still loads normally.
      expect(settings.aiBackendPreset, 'ds4');
      expect(settings.aiFailoverEnabled, isFalse);
    });

    test('a corrupt entry does not take the others down with it', () {
      final json = <String, dynamic>{
        'agentModelOverrides': <String, dynamic>{
          'core': <String, dynamic>{'backendId': 'ollama', 'model': 'qwen3:8b'},
          'wrecked': 42,
        },
      };
      final settings = ExtendedAppSettings.fromJson(json);
      expect(settings.agentModelOverrides.keys, ['core']);
    });

    test('copyWith replaces the whole map', () {
      const before = ExtendedAppSettings(
        agentModelOverrides: {'core': AgentModelOverride(backendId: 'ds4')},
      );
      final after = before.copyWith(agentModelOverrides: const {});
      expect(after.agentModelOverrides, isEmpty);
    });

    test('copyWith leaves the map alone when not passed', () {
      const before = ExtendedAppSettings(
        agentModelOverrides: {'core': AgentModelOverride(backendId: 'ds4')},
      );
      final after = before.copyWith(aiFailoverEnabled: false);
      expect(after.agentModelOverrides.keys, ['core']);
    });
  });
}
