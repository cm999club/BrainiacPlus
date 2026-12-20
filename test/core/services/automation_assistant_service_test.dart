import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/automation_assistant_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/providers/automation_assistant_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers every prompt with a canned reply, so the parsing is tested
/// without a model or a socket, and keeps what each was asked with.
class _CannedLlm extends OllamaService {
  _CannedLlm(this.reply) : super(baseUrl: 'http://127.0.0.1:1');

  final String reply;

  /// The parameters of every call, in order.
  final asked = <ModelParams>[];

  @override
  Future<String> generateCode(
    String prompt, {
    ModelParams params = ModelParams.serverDefaults,
  }) async {
    asked.add(params);
    return reply;
  }

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) {
    asked.add(params);
    return Stream.value(reply);
  }
}

/// The object the suggestion prompt asks for; [confidence] is the raw JSON
/// literal (null leaves the field out).
String _suggestionReply({String? confidence}) =>
    '''
{
  "category": "productivity",
  "service": "notion",
  "mode": "api",
  "trigger": "scheduled",
  "name": "Daily digest",
  "description": "Summarise yesterday's notes"${confidence == null ? '' : ',\n  "confidence": $confidence'}
}''';

final _automation = Automation(
  id: 'a1',
  name: 'Daily digest',
  description: 'Summarise yesterday\'s notes',
  category: AutomationCategory.productivity,
  service: ServiceProvider.notion,
  createdAt: DateTime(2026, 10, 22),
  updatedAt: DateTime(2026, 10, 22),
);

Future<AutomationSuggestion> _suggest(String reply) =>
    AutomationAssistantService(
      ollama: _CannedLlm(reply),
    ).suggestAutomation('riassumi le note ogni mattina');

void main() {
  group('AutomationAssistantService.suggestCronSchedule', () {
    test(
      'resolves common phrasings locally, without any LLM round-trip',
      () async {
        // No Ollama server runs in tests: a non-null result proves the local
        // parser answered before the network path.
        final service = AutomationAssistantService();

        expect(
          await service.suggestCronSchedule('ogni giorno alle 7:15'),
          '15 7 * * *',
        );
        expect(
          await service.suggestCronSchedule('every monday at 9am'),
          '0 9 * * 1',
        );
      },
    );
  });

  group('AutomationAssistantService.suggestAutomation confidence', () {
    test('reads the bare JSON number the prompt asks for', () async {
      final suggestion = await _suggest(_suggestionReply(confidence: '0.85'));

      expect(suggestion.confidence, 0.85);
      expect(suggestion.isHighConfidence, isTrue);
    });

    test('also accepts a quoted number', () async {
      final suggestion = await _suggest(_suggestionReply(confidence: '"0.9"'));

      expect(suggestion.confidence, 0.9);
    });

    test('a missing confidence falls back to 0.5', () async {
      final suggestion = await _suggest(_suggestionReply());

      expect(suggestion.confidence, 0.5);
      expect(suggestion.isHighConfidence, isFalse);
    });

    test('clamps an out-of-range value into [0, 1]', () async {
      expect(
        (await _suggest(_suggestionReply(confidence: '1.7'))).confidence,
        1.0,
      );
      expect(
        (await _suggest(_suggestionReply(confidence: '-0.2'))).confidence,
        0.0,
      );
    });

    test('a non-numeric confidence falls back to 0.5', () async {
      for (final garbage in ['"high"', '"85%"', 'null', 'true']) {
        final suggestion = await _suggest(
          _suggestionReply(confidence: garbage),
        );

        expect(suggestion.confidence, 0.5, reason: garbage);
      }
    });
  });

  // C3 of the spec: the automations used to ask for a flat 2 000 tokens with
  // no time limit, so a DS4 that reasons could keep the spinner for hours.
  // Now they are the «Automazioni» row of «Strumenti rapidi»: 1 024 to answer
  // and 2 048 to reason, and the profile's 90 s.
  group('the «Automazioni» row of the quick profile', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('automation assistant gets 3072 and 90 s', () async {
      final llm = _CannedLlm(_suggestionReply());

      await AutomationAssistantService(
        ollama: llm,
      ).suggestAutomation('riassumi le note ogni mattina');

      final p = llm.asked.single;
      expect(p.use, ModelUse.automationAssistant);
      expect(p.maxTokens, 3072);
      expect(p.timeLimit, const Duration(seconds: 90));
      expect(p.temperature, 0.3);
      expect(p.thinking, ThinkingMode.on);
    });

    test('every method of the service asks with that one row: the four '
        'that nobody calls used to carry a temperature of their own', () async {
      final llm = _CannedLlm('API');
      final service = AutomationAssistantService(ollama: llm);

      await service.suggestMode(ServiceProvider.facebook, 'posta ogni giorno');
      await service.suggestConfig(_automation);
      await service.chatAboutAutomation(const [], 'ciao').join();
      // Phrasing the local parser does not know goes to the model.
      await service.suggestCronSchedule(
        'il primo giorno bisestile di ogni era',
      );

      expect(llm.asked, hasLength(4));
      for (final p in llm.asked) {
        expect(p.use, ModelUse.automationAssistant);
        expect(p.maxTokens, 3072);
        expect(p.temperature, 0.3);
      }
    });

    test('the params are read at each call: the next suggestion asks with '
        'the profile as it is then', () async {
      var current = const ModelParams(
        use: ModelUse.automationAssistant,
        temperature: 0.3,
      );
      final llm = _CannedLlm(_suggestionReply());
      final service = AutomationAssistantService(
        ollama: llm,
        params: () => current,
      );

      await service.suggestAutomation('uno');
      current = const ModelParams(
        use: ModelUse.automationAssistant,
        temperature: 0.9,
      );
      await service.suggestAutomation('due');

      expect([for (final p in llm.asked) p.temperature], [0.3, 0.9]);
    });

    test('through the provider: the profile the user saved, at the moment '
        'of the call', () async {
      final llm = _CannedLlm(_suggestionReply());
      final c = ProviderContainer(
        overrides: [llmClientProvider.overrideWithValue(llm)],
      );
      addTearDown(c.dispose);
      final settings = c.read(extendedSettingsProvider.notifier);
      while (!settings.isLoaded) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final service = c.read(automationAssistantServiceProvider);

      await service.suggestAutomation('uno');
      await settings.setSettings(
        ExtendedAppSettings(
          modelProfiles: ModelProfiles.fromJson({
            'v': 1,
            'profiles': {
              'quick': {
                'timeLimitSec': 300,
                'calls': {
                  'automationAssistant': {'answerTokens': 500},
                },
              },
            },
          }),
        ),
      );
      await service.suggestAutomation('due');

      expect([for (final p in llm.asked) p.maxTokens], [3072, 500 + 2048]);
      expect(llm.asked.last.timeLimit, const Duration(minutes: 5));
      expect(
        c.read(automationAssistantServiceProvider),
        same(service),
        reason: 'a slider rebuilds nothing',
      );
    });
  });
}
