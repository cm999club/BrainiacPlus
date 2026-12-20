import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/command_risk_assessor.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/decision_log_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// P(destructive) = [p] for every command.
class _Engine extends DecisionService {
  _Engine(this.p);
  final double p;
  @override
  Future<Map<String, DecisionAnswer>?> decide({
    required Object state,
    required Map<String, DecisionQuestion> questions,
  }) async => {
    'destructive': DecisionAnswer(
      status: DecisionStatus.ok,
      probabilities: {'true': p, 'false': 1 - p},
      topProbability: p,
      value: p > 0.5,
    ),
  };
}

DecisionJudgement _j(int minute, {String command = 'ls'}) => DecisionJudgement(
  at: DateTime(2026, 10, 12, 15, minute),
  command: command,
  probability: 0.1,
  threshold: 0.85,
  elapsed: const Duration(milliseconds: 40),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'judgements are kept across restarts, newest first, the last 50',
    () async {
      final first = ProviderContainer();
      final log = first.read(decisionLogProvider.notifier);
      for (var i = 0; i < 55; i++) {
        log.record(_j(i % 60, command: 'c$i'));
      }
      await log.saved;
      expect(first.read(decisionLogProvider), hasLength(50));
      expect(first.read(decisionLogProvider).first.command, 'c54');
      first.dispose();

      final second = ProviderContainer();
      addTearDown(second.dispose);
      await second.read(decisionLogProvider.notifier).loaded;
      expect(second.read(decisionLogProvider), hasLength(50));
      expect(second.read(decisionLogProvider).first.command, 'c54');
    },
  );

  test('the check reads the threshold from the settings and records each '
      'answer, chat and background told apart', () async {
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) =>
              _Seed(const ExtendedAppSettings(decisionEngineThreshold: 0.65)),
        ),
        decisionServiceProvider.overrideWithValue(_Engine(0.67)),
      ],
    );
    addTearDown(c.dispose);

    // 0.67: under the measured 0.85, over the cautious 0.65.
    final chat = await c.read(riskCheckProvider(false))('git checkout -- .');
    expect(chat, isNotNull);
    await c.read(riskCheckProvider(true))('git checkout -- .');

    final log = c.read(decisionLogProvider);
    expect(log, hasLength(2));
    expect(log.first.unattended, isTrue);
    expect(log.last.unattended, isFalse);
    expect(log.every((j) => j.flagged && j.threshold == 0.65), isTrue);
  });

  // Watching the threshold would rebuild the chat controller, and detach a
  // running task, every time the setting moved.
  test('changing the threshold does not rebuild the check, and applies to '
      'the next command', () async {
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(const ExtendedAppSettings()),
        ),
        decisionServiceProvider.overrideWithValue(_Engine(0.9)),
      ],
    );
    addTearDown(c.dispose);
    final before = c.read(riskCheckProvider(false));
    expect(await before('rm file'), isNotNull);
    final s = c.read(extendedSettingsProvider);
    c.read(extendedSettingsProvider.notifier).state = s.copyWith(
      decisionEngineThreshold: 0.95,
    );
    expect(identical(c.read(riskCheckProvider(false)), before), isTrue);
    expect(await before('rm file'), isNull);
  });
}
