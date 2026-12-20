import 'package:brainiac_plus/core/model_params/rejection.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart'
    show ParamGroup;
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/params_rejected_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

ParamRejection _rejection(int n) => ParamRejection(
  at: DateTime(2026, 10, 22, 14, n % 60),
  url: LocalAiPresets.llamacppBaseUrl,
  model: 'qwen',
  groups: const {ParamGroup.extensions},
  keys: {'key$n'},
  remembered: true,
);

/// A 400 that said nothing: this request only, nothing remembered.
ParamRejection _mute(int n) => ParamRejection(
  at: DateTime(2026, 10, 22, 14, n % 60),
  url: LocalAiPresets.llamacppBaseUrl,
  model: 'other',
  groups: const {ParamGroup.extensions},
  keys: {'mute$n'},
  remembered: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) =>
              _Seed(const ExtendedAppSettings(aiBackendPreset: 'llamacpp')),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('starts empty and keeps the last twenty mute ones, newest last', () {
    final c = container();
    expect(c.read(paramsRejectedProvider), isEmpty);

    for (var i = 0; i < 25; i++) {
      c.read(paramsRejectedProvider.notifier).record(_mute(i));
    }

    final kept = c.read(paramsRejectedProvider);
    expect(kept, hasLength(20));
    expect(kept.first.keys, {'mute5'});
    expect(kept.last.keys, {'mute24'});
  });

  test('a storm of mute 400s never evicts a remembered refusal: the '
      'transport still leaves it out, so the list has to say so', () {
    final c = container();
    final n = c.read(paramsRejectedProvider.notifier);
    n.record(_rejection(1));
    for (var i = 0; i < 25; i++) {
      n.record(_mute(i));
    }

    final kept = c.read(paramsRejectedProvider);
    expect(kept.where((r) => r.remembered).map((r) => r.keys.single), ['key1']);
    expect(kept.where((r) => !r.remembered), hasLength(20));
    expect(kept.first.keys, {'key1'}, reason: 'chronological order kept');
    expect(kept.last.keys, {'mute24'});
  });

  test('remembered refusals are not capped: each is a standing omission', () {
    final c = container();
    final n = c.read(paramsRejectedProvider.notifier);
    for (var i = 0; i < 25; i++) {
      n.record(_rejection(i));
    }
    expect(c.read(paramsRejectedProvider), hasLength(25));
  });

  test('the same refusal reported twice is one entry', () {
    final c = container();
    final n = c.read(paramsRejectedProvider.notifier);
    n.record(_rejection(1));
    n.record(_rejection(1));
    expect(c.read(paramsRejectedProvider), hasLength(1));
  });

  test('clear forgets them', () {
    final c = container();
    c.read(paramsRejectedProvider.notifier).record(_rejection(1));
    c.read(paramsRejectedProvider.notifier).clear();
    expect(c.read(paramsRejectedProvider), isEmpty);
  });

  test('clearFor forgets one engine\'s refusals and keeps the others\'', () {
    final c = container();
    ParamRejection on(String url, String key) => ParamRejection(
      at: DateTime(2026, 10, 22, 14, 3),
      url: url,
      model: 'm',
      groups: const {ParamGroup.extensions},
      keys: {key},
      remembered: true,
    );
    final n = c.read(paramsRejectedProvider.notifier);
    n.record(on(LocalAiPresets.llamacppBaseUrl, 'top_k'));
    n.record(on(LocalAiPresets.ollamaBaseUrl, 'min_p'));
    n.record(on('http://127.0.0.1:9000', 'dry_base'));
    n.record(on(LocalAiPresets.llamacppBaseUrl, 'typical_p'));

    final qwen = c.read(paramsRejectedForProvider(LocalAiBackend.llamacpp));
    expect(qwen.map((r) => r.keys.single), ['top_k', 'typical_p']);
    expect(
      c.read(paramsRejectedForProvider(LocalAiBackend.custom)).single.keys,
      {'dry_base'},
    );
    expect(c.read(paramsRejectedForProvider(LocalAiBackend.ds4)), isEmpty);

    n.clearFor(LocalAiBackend.llamacpp);

    expect(c.read(paramsRejectedProvider).map((r) => r.keys.single), [
      'min_p',
      'dry_base',
    ]);
  });

  test('a refusal reported by any client lands in the list', () {
    final c = container();

    c.read(llmClientProvider).onParamsRejected!(_rejection(1));
    c.read(llmClientForAgentProvider('coder')).onParamsRejected!(_rejection(2));

    expect(c.read(paramsRejectedProvider).map((r) => r.keys).toList(), [
      {'key1'},
      {'key2'},
    ]);
  });
}
