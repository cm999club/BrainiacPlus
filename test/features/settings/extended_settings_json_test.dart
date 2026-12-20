import 'dart:convert';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Il campo «Cartella dei modelli» è stato tolto: la leggeva solo
  // `ollama pull`, e i modelli li salva il demone. Un file scritto prima
  // ha ancora la chiave, e deve caricarsi lo stesso; al primo salvataggio
  // la chiave sparisce invece di restare lì a non dire niente.
  test('an old settings file with ollamaModelsPath still loads, and the '
      'key is gone once it is written back', () {
    final settings = ExtendedAppSettings.fromJson({
      'ollamaModelsPath': '/data/ollama',
      'ollamaModelName': 'qwen3:32b',
    });

    expect(settings.ollamaModelName, 'qwen3:32b');
    expect(settings.toJson().containsKey('ollamaModelsPath'), isFalse);
  });

  group('research SearXNG endpoint', () {
    test('a file written before it: the loopback container', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(s.researchSearxngEndpoint, 'http://127.0.0.1:8888');
      expect(s.researchSearxngEndpoint, ExtendedAppSettings.defaultSearxng);
    });

    test('round-trips, and an empty string stays empty (= skip SearXNG)', () {
      final s = const ExtendedAppSettings().copyWith(
        researchSearxngEndpoint: '',
      );
      expect(s.toJson()['researchSearxngEndpoint'], '');
      final back = ExtendedAppSettings.fromJson(s.toJson());
      expect(back.researchSearxngEndpoint, '');
      expect(back.copyWith().researchSearxngEndpoint, '');
    });
  });

  group('research shared notebooks', () {
    test('a file written before them: none', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(s.researchSharedNotebooks, isEmpty);
      expect(const ExtendedAppSettings().researchSharedNotebooks, isEmpty);
    });

    test('round-trip, and copyWith keeps or replaces them', () {
      final s = const ExtendedAppSettings().copyWith(
        researchSharedNotebooks: ['nb-1', 'nb-2'],
      );
      expect(s.toJson()['researchSharedNotebooks'], ['nb-1', 'nb-2']);
      final back = ExtendedAppSettings.fromJson(s.toJson());
      expect(back.researchSharedNotebooks, ['nb-1', 'nb-2']);
      expect(back.copyWith().researchSharedNotebooks, ['nb-1', 'nb-2']);
      expect(
        back
            .copyWith(researchSharedNotebooks: const [])
            .researchSharedNotebooks,
        isEmpty,
      );
    });

    test('anything in the list that is not text is dropped', () {
      final s = ExtendedAppSettings.fromJson({
        'researchSharedNotebooks': ['nb-1', 7, null, '', 'nb-2'],
      });
      expect(s.researchSharedNotebooks, ['nb-1', 'nb-2']);
      expect(
        ExtendedAppSettings.fromJson({
          'researchSharedNotebooks': 'nb-1',
        }).researchSharedNotebooks,
        isEmpty,
      );
    });
  });

  group('browser engine and scripts', () {
    test('a file written before them: Playwright, scripts off', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(s.browserBackend, 'playwright');
      expect(s.browserAllowScripts, isFalse);
      expect(const ExtendedAppSettings().browserBackend, 'playwright');
      expect(const ExtendedAppSettings().browserAllowScripts, isFalse);
    });

    test('round-trip keeps Chrome DevTools and the scripts switch', () {
      final s = const ExtendedAppSettings().copyWith(
        browserBackend: 'chromeDevtools',
        browserAllowScripts: true,
      );
      final json = s.toJson();
      expect(json['browserBackend'], 'chromeDevtools');
      expect(json['browserAllowScripts'], isTrue);

      final back = ExtendedAppSettings.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(back.browserBackend, 'chromeDevtools');
      expect(back.browserAllowScripts, isTrue);
      expect(back.copyWith().browserBackend, 'chromeDevtools');
      expect(back.copyWith().browserAllowScripts, isTrue);
    });

    test('an unknown engine from another build reads as Playwright', () {
      final s = ExtendedAppSettings.fromJson({'browserBackend': 'lynx'});
      expect(s.browserBackend, 'playwright');
      expect(s.browserAllowScripts, isFalse);
    });

    test('Chrome di BrainiacPlus: file vecchi danno i default', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(s.browserExecutablePath, '');
      expect(s.browserHeadless, isFalse);
      expect(s.browserDebugPort, 0);
      expect(s.browserProfileName, 'profilo');
      expect(s.browserTelemetryOff, isTrue);
    });

    test('Chrome di BrainiacPlus: round-trip di tutte le scelte', () {
      final s = const ExtendedAppSettings().copyWith(
        browserExecutablePath: '/opt/chrome/chrome',
        browserHeadless: true,
        browserDebugPort: 9333,
        browserProfileName: 'mario-gmail-com',
        browserTelemetryOff: false,
      );
      final back = ExtendedAppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(back.browserExecutablePath, '/opt/chrome/chrome');
      expect(back.browserHeadless, isTrue);
      expect(back.browserDebugPort, 9333);
      expect(back.browserProfileName, 'mario-gmail-com');
      expect(back.browserTelemetryOff, isFalse);
    });

    test('Chrome di BrainiacPlus: valori sbagliati tornano al default', () {
      final s = ExtendedAppSettings.fromJson({
        'browserExecutablePath': '  /usr/bin/chromium  ',
        'browserDebugPort': 70000,
        'browserProfileName': 'Mario Rossi!',
      });
      expect(s.browserExecutablePath, '/usr/bin/chromium');
      expect(s.browserDebugPort, 0);
      expect(s.browserProfileName, 'profilo');
      expect(
        ExtendedAppSettings.fromJson({
          'browserDebugPort': 'x',
        }).browserDebugPort,
        0,
      );
    });
  });

  group('reserve engine and model', () {
    test('a file written before them: default pairing, Ollama model', () {
      final s = ExtendedAppSettings.fromJson(const {
        'aiBackendPreset': 'llamacpp',
        'ollamaModelName': 'qwen3:32b',
      });
      expect(s.aiFallbackBackend, isNull);
      expect(s.aiFallbackModel, isNull);
      expect(s.aiTarget.fallbackModel, 'qwen3:32b');
    });

    test('round-trip, and aiTarget reads them', () {
      final s = const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        ollamaModelName: 'stale',
      ).copyWith(aiFallbackBackend: 'ollama', aiFallbackModel: 'qwen3:32b');
      final back = ExtendedAppSettings.fromJson(s.toJson());
      expect(back.aiFallbackBackend, 'ollama');
      expect(back.aiFallbackModel, 'qwen3:32b');
      expect(back.aiTarget.fallbackModel, 'qwen3:32b');
    });

    test('the clear flags empty them: copyWith(null) means «keep»', () {
      final s = const ExtendedAppSettings(
        aiFallbackBackend: 'ds4',
        aiFallbackModel: 'qwen3:32b',
        ollamaEndpoint: 'http://localhost:8080',
      );
      final cleared = s.copyWith(
        clearFallbackBackend: true,
        clearFallbackModel: true,
        clearCustomEndpoint: true,
      );
      expect(cleared.aiFallbackBackend, isNull);
      expect(cleared.aiFallbackModel, isNull);
      expect(cleared.ollamaEndpoint, isNull);
      expect(s.copyWith().aiFallbackModel, 'qwen3:32b');
    });
  });

  group('decision engine threshold', () {
    test('absent, or out of (0, 1): the measured 0.85', () {
      expect(
        ExtendedAppSettings.fromJson(const {}).decisionEngineThreshold,
        0.85,
      );
      expect(
        ExtendedAppSettings.fromJson(const {
          'decisionEngineThreshold': 7,
        }).decisionEngineThreshold,
        0.85,
      );
    });

    test('round-trips', () {
      final s = const ExtendedAppSettings().copyWith(
        decisionEngineThreshold: 0.65,
      );
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).decisionEngineThreshold,
        0.65,
      );
    });
  });

  group('autopilot', () {
    test('a settings file written before it existed: on, 90 min, 8 '
        'segments, 300K tokens', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(s.autopilotEnabled, isTrue);
      expect(s.autopilotMaxMinutes, 90);
      expect(s.autopilotMaxSegments, 8);
      expect(s.autopilotMaxGeneratedK, 300);
    });

    test('round-trips through json', () {
      final s = const ExtendedAppSettings().copyWith(
        autopilotEnabled: false,
        autopilotMaxMinutes: 30,
        autopilotMaxSegments: 12,
        autopilotMaxGeneratedK: 600,
      );
      final back = ExtendedAppSettings.fromJson(s.toJson());
      expect(back.autopilotEnabled, isFalse);
      expect(back.autopilotMaxMinutes, 30);
      expect(back.autopilotMaxSegments, 12);
      expect(back.autopilotMaxGeneratedK, 600);
    });
  });

  group('model profiles', () {
    Object? wire(Object? x) => jsonDecode(jsonEncode(x));

    test('a file written before them: the defaults, today\'s numbers', () {
      final s = ExtendedAppSettings.fromJson(const {});
      expect(
        wire(s.modelProfiles.toJson()),
        wire(ModelProfiles.defaults.toJson()),
      );
      expect(
        wire(const ExtendedAppSettings().modelProfiles.toJson()),
        wire(ModelProfiles.defaults.toJson()),
      );
    });

    test('an unreadable value is the defaults, not an exception', () {
      for (final raw in <Object?>['x', 7, <Object?>[], null]) {
        final s = ExtendedAppSettings.fromJson({'modelProfiles': raw});
        expect(
          wire(s.modelProfiles.toJson()),
          wire(ModelProfiles.defaults.toJson()),
        );
      }
    });

    test('are written under their key', () {
      final json = const ExtendedAppSettings().toJson();
      expect(json['modelProfiles'], isA<Map>());
      expect((json['modelProfiles']! as Map)['v'], 1);
    });

    test('round-trip through the settings, and copyWith keeps or replaces '
        'them', () {
      final edited = ModelProfiles.fromJson({
        'profiles': {
          'research': {'thinking': 'on'},
        },
        'customDialect': 'ollama',
      });
      final s = const ExtendedAppSettings().copyWith(modelProfiles: edited);
      final back = ExtendedAppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(
        back.modelProfiles.profiles[ModelProfileId.research]!.thinking,
        ThinkingMode.on,
      );
      expect(back.modelProfiles.customDialect, CustomDialect.ollama);
      expect(
        back.copyWith(ollamaModelName: 'x').modelProfiles.customDialect,
        CustomDialect.ollama,
      );
      expect(
        back
            .copyWith(modelProfiles: ModelProfiles.defaults)
            .modelProfiles
            .customDialect,
        CustomDialect.openai,
      );
    });

    test('a field a newer build wrote survives this build\'s save', () {
      final s = ExtendedAppSettings.fromJson({
        'modelProfiles': {
          'v': 2,
          'futureThing': {'a': 1},
          'profiles': {
            'chat': {'futureKnob': 'x'},
          },
        },
      });
      final out = wire(s.toJson()) as Map;
      final profiles = out['modelProfiles'] as Map;
      expect(profiles['futureThing'], {'a': 1});
      expect(((profiles['profiles'] as Map)['chat'] as Map)['futureKnob'], 'x');
    });

    test('a length of «no limit» survives the disk', () {
      final p = ModelProfiles.fromJson({
        'profiles': {
          'chat': {
            'calls': {
              'chatReply': {'answerTokens': 'unlimited'},
            },
          },
        },
      });
      final s = const ExtendedAppSettings().copyWith(modelProfiles: p);
      final back = ExtendedAppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(
        back
            .modelProfiles
            .profiles[ModelProfileId.chat]!
            .calls[ModelUse.chatReply]!
            .answerTokens,
        TokenLimit.unlimited,
      );
    });
  });

  group('Personalizzato model', () {
    test(
      'a file written before it, Personalizzato in use: the model it shared',
      () {
        final s = ExtendedAppSettings.fromJson(const {
          'aiBackendPreset': 'custom',
          'ollamaEndpoint': 'http://127.0.0.1:9000/v1',
          'ollamaModelName': 'qwen3:32b',
        });
        expect(s.customModelName, 'qwen3:32b');
        expect(s.ollamaModelName, 'qwen3:32b');
      },
    );

    test('a file written before it, an agent on Personalizzato with no model '
        'of its own: the model it shared', () {
      final s = ExtendedAppSettings.fromJson(const {
        'aiBackendPreset': 'ds4',
        'ollamaModelName': 'qwen3:32b',
        'agentModelOverrides': {
          'coder': {'backendId': 'custom'},
        },
      });
      expect(s.customModelName, 'qwen3:32b');
    });

    // Review focus 3.
    test('another engine in use with no such agent, the key written as null, '
        'or not text: no copy', () {
      for (final preset in ['ollama', 'ds4', 'llamacpp', null]) {
        final s = ExtendedAppSettings.fromJson({
          'aiBackendPreset': preset,
          'ollamaModelName': 'qwen3:32b',
          'agentModelOverrides': {
            'coder': {'backendId': 'custom', 'model': 'gpt-oss:20b'},
          },
        });
        expect(s.customModelName, isNull, reason: '$preset');
      }
      expect(
        ExtendedAppSettings.fromJson(const {
          'aiBackendPreset': 'custom',
          'ollamaModelName': 'qwen3:32b',
          'customModelName': null,
        }).customModelName,
        isNull,
      );
      final odd = ExtendedAppSettings.fromJson(const {
        'aiBackendPreset': 'custom',
        'ollamaModelName': 'qwen3:32b',
        'customModelName': 42,
      });
      expect(odd.customModelName, isNull);
      expect(odd.ollamaModelName, 'qwen3:32b');
    });

    test('toJson always writes the key; round-trip; copyWith keeps it', () {
      expect(
        const ExtendedAppSettings().toJson(),
        containsPair('customModelName', null),
      );
      const s = ExtendedAppSettings(customModelName: 'gpt-oss:20b');
      final back = ExtendedAppSettings.fromJson(
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      );
      expect(back.customModelName, 'gpt-oss:20b');
      expect(
        s.copyWith(ollamaModelName: 'qwen3:32b').customModelName,
        'gpt-oss:20b',
      );
      expect(
        s.copyWith(customModelName: 'llama3.3').customModelName,
        'llama3.3',
      );
    });

    test('aiTarget: Personalizzato asks for its own model', () {
      const s = ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ollamaModelName: 'qwen3:32b',
        customModelName: 'gpt-oss:20b',
      );
      expect(s.aiTarget.model, 'gpt-oss:20b');
    });
  });
}
