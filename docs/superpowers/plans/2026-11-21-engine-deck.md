# Engine deck Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Motore page's four engine tiles and in-use engine card with a deck: a big card for the engine you look at (who it is, its model, its actions) beside three small cards, on top of one controller that starts, stops and restarts every engine.

**Architecture:**
- A new app-lived `EngineController` (StateNotifier) is the only path for every start, stop and restart in the app. It wraps today's stateless doors: `EngineControl` for ds4ctl, qwenctl, Rizzo and Ollama unloads, and a new `OllamaServiceControl` for `pkexec systemctl … ollama.service`.
- It adds, per engine, an activity, a last outcome and a lock. A DS4/Qwen GPU lane also reads the processes (one `/proc` scan per check, in an isolate). After a stop it waits while the server process lives. Restart = stop → wait (process gone and port silent, ≤ 60 s) → start.
- `EngineDeck` takes the place of `EnginePicker`, `RuntimeHeroCard`, «Modelli», `PinnedModelNote` and the log row. Both card sizes read one state per engine: `enginesLiveProvider`, plus `customEngineLiveProvider` for a Personalizzato looked at but not in use.
- Personalizzato gets its own `customModelName` through `LocalAiPresets`.
- Addresses are compared by one rule, the chat client's (`engineUrlKey`).
- Finding and downloading Ollama models moves into «Modelli di Ollama».

**Tech Stack:** Flutter 3.50 / Dart 3.14, flutter_riverpod 2.6.1 (`StateNotifierProvider`, `FutureProvider.autoDispose`), `package:material_ui`, `flutter_test`; on Linux systemd 259, pkexec (polkit 127), journalctl.

**Spec:** docs/superpowers/specs/2026-11-21-engine-deck-design.md

## Global Constraints

- Widgets from `package:material_ui/material_ui.dart`, never `package:flutter/material.dart`.
- Icons from `AppIcons` (Lucide) only; no `Icons.` anywhere in `lib/features/settings`.
- Riverpod for state (`StateProvider`/`StateNotifierProvider` from `flutter_riverpod.dart`, async values read with `valueOrNull`); widgets are `ConsumerWidget` (`ConsumerStatefulWidget` where they hold state).
- No `print` / `debugPrint`.
- Italian copy, exactly as this plan writes it between «»; memory sizes are GiB written «GB».
- Ollama's unit sentences are `OllamaServiceControl.missingNote` and `OllamaServiceControl.maskedNote` (Task 3), never retyped. Copy that names Ollama's start button says «Avvia Ollama».
- No new pubspec dependency.
- Locked files untouched: `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`.
- `pkexec` only with a fixed argv (`/usr/bin/pkexec /usr/bin/systemctl start|stop|restart ollama.service`), never `runInShell`, never through `local_ai_installer.dart`.
- Gates: `dart format --output=none --set-exit-if-changed lib test tool`, `flutter analyze`, `flutter test`; never pipe a gate into `tail`/`head` (the pipe hides the exit code). Every Step 4 starts with `dart format lib test tool`, so no commit is unformatted.
- Coverage (`.claude/CLAUDE.md`): `ollama_service_control.dart` and `engine_controller.dart` ≥ 90 %, the other new lib files ≥ 80 %, measured in Task 22.
- Commits: semantic English (`feat:` `fix:` `refactor:` `test:` `docs:`), body = what + why, last line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- No push, no `git stash`. Stage the task's own paths. A directory add (`git add test/features/settings`) is followed by `git status --short`: nothing from `graphify-out/` or `handoff/` staged.
- Before grepping or reading source, `graphify query "<question>"` (a PreToolUse hook enforces it).
- No test runs `ds4ctl`, `qwenctl`, `systemctl`, `journalctl` or `pkexec`, or reads `/proc`:
  - a test that can press a start, a stop, a restart or a model pick uses `engineControlOverrides()` (Task 6);
  - from Task 12 on, when those sections read the unit of Ollama, every harness that can build the Motore tab or «Modelli di Ollama» spreads `engineMachineFakes()` (Task 6), itself or through `settingsScreenOverrides`;
  - a harness that already overrides `engineProbeProvider` or `engineControlProvider` hands them to `engineControlOverrides(probe:, control:)` and drops its own override. Riverpod asserts on a provider overridden twice.
- Guards stay green: `settings_icon_family_test`, `hud_palette_guard_test`, `text_contrast_guard_test` (white text alpha ≥ 0.55), `find_tooltip_guard_test` (tooltips found with `findTooltip`), `settings_paths_guard_test`.
- At most one `ActionWeight.primary` button visible on the Motore page at a time.
- Line anchors are those of main `f2db7b83`. A file that an earlier task of this plan edits is anchored by symbol name, not by line.

## Review Focus

1. The engine in use is switched while a background task runs, then the old engine is stopped. The task's call is still open there (scope `background`), so «Ferma» must ask and name that call, while the task itself counts on the new engine only. Test in Task 5.
2. A stop arrives while DS4 is still stopping or restarting. It may come from the GPU page's «Ferma DS4», the reserve's «Ferma», a small card's urgent action, or a second «Ferma» after `ds4ctl stop` gave up with DS4 still saving its cache. It is refused («DS4: c'è già un'azione in corso (…).»), and `ds4ctl stop` runs once. Tests in Tasks 6 and 9.
3. Settings files from other builds:
   - `customModelName` written as null is never copied again;
   - a non-String value does not break the load;
   - a file without the key, while another engine is in use, copies nothing, unless an agent override asks Personalizzato with no model of its own.
   Tests in Task 1.
4. The password dialog is left unanswered for two minutes. The outcome says «Nessuna risposta al dialogo di autenticazione entro 2 minuti…», not «annullato», and the default runner kills pkexec, so a late authentication cannot run systemctl. Test in Task 3.
5. Personalizzato points at a local engine's address, written another way, or a cloud project's call is open. Calls carry the address without `/v1`. With Personalizzato saved as `http://localhost:11434/v1`, a call to `http://127.0.0.1:11434` is work on Ollama and on Personalizzato; a call to `https://api.openai.com` is work on no engine here. Test in Task 5.

---

### Task 1: Personalizzato gets its own model field

**Files:**
- Modify: `lib/features/settings/models/extended_settings.dart`:
  - fields :17-33 and the doc at :84-86;
  - ctor :262-312, copyWith :353-478, fromJson :480-580, toJson :582-634;
  - a helper beside `_stringOr` :646.
- Test: `test/features/settings/extended_settings_json_test.dart`

**Interfaces:**
- Consumes: `LocalAiPresets.parse` (`lib/core/services/local_ai_presets.dart:147`), `AgentModelOverride.decodeMap` (:69).
- Produces: `ExtendedAppSettings.customModelName` (`String?`, default null): a ctor param, `copyWith({String? customModelName})` (null keeps), and a `'customModelName'` key in `toJson()`. Task 2 is the first reader.

- [ ] **Step 1: Write the failing test** (append to the file)

```dart
group('Personalizzato model', () {
  test('a file written before it, Personalizzato in use: the model it shared', () {
    final s = ExtendedAppSettings.fromJson(const {
      'aiBackendPreset': 'custom',
      'ollamaEndpoint': 'http://127.0.0.1:9000/v1',
      'ollamaModelName': 'qwen3:32b',
    });
    expect(s.customModelName, 'qwen3:32b');
    expect(s.ollamaModelName, 'qwen3:32b');
  });

  test('a file written before it, an agent on Personalizzato with no model of its own: the model it shared', () {
    final s = ExtendedAppSettings.fromJson(const {
      'aiBackendPreset': 'ds4',
      'ollamaModelName': 'qwen3:32b',
      'agentModelOverrides': {'coder': {'backendId': 'custom'}},
    });
    expect(s.customModelName, 'qwen3:32b');
  });

  // Review focus 3.
  test('another engine in use with no such agent, the key written as null, or not text: no copy', () {
    for (final preset in ['ollama', 'ds4', 'llamacpp', null]) {
      final s = ExtendedAppSettings.fromJson({
        'aiBackendPreset': preset,
        'ollamaModelName': 'qwen3:32b',
        'agentModelOverrides': {'coder': {'backendId': 'custom', 'model': 'gpt-oss:20b'}},
      });
      expect(s.customModelName, isNull, reason: '$preset');
    }
    expect(ExtendedAppSettings.fromJson(const {'aiBackendPreset': 'custom', 'ollamaModelName': 'qwen3:32b', 'customModelName': null}).customModelName, isNull);
    final odd = ExtendedAppSettings.fromJson(const {'aiBackendPreset': 'custom', 'ollamaModelName': 'qwen3:32b', 'customModelName': 42});
    expect(odd.customModelName, isNull);
    expect(odd.ollamaModelName, 'qwen3:32b');
  });

  test('toJson always writes the key; round-trip; copyWith keeps it', () {
    expect(const ExtendedAppSettings().toJson(), containsPair('customModelName', null));
    const s = ExtendedAppSettings(customModelName: 'gpt-oss:20b');
    final back = ExtendedAppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect(back.customModelName, 'gpt-oss:20b');
    expect(s.copyWith(ollamaModelName: 'qwen3:32b').customModelName, 'gpt-oss:20b');
    expect(s.copyWith(customModelName: 'llama3.3').customModelName, 'llama3.3');
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/extended_settings_json_test.dart --plain-name 'Personalizzato model'`
Expected: FAIL to compile, «The getter 'customModelName' isn't defined for the class 'ExtendedAppSettings'».

- [ ] **Step 3: Implement `customModelName` in `extended_settings.dart`**
  - The field goes after `ollamaModelName`, with this doc: «The model «Personalizzato» asks its server for, a name from its `/v1/models`. Its own since 2026-11-21: before, Personalizzato and Ollama shared [ollamaModelName], and choosing one moved the other (and, without [aiFallbackModel], the Ollama reserve).»
  - Fix two docs: `ollamaModelName` drops «also the «Personalizzato» model»; `aiBackendPreset` lists `'ollama' | 'ds4' | 'llamacpp' | 'custom'`.
  - fromJson, key present: read it with `_stringOrNull(json['customModelName'])`.
  - fromJson, key absent: `_stringOrNull(json['ollamaModelName'])` when Personalizzato used that field, otherwise null. It used it when:
    - `json['aiBackendPreset'] is String` and `LocalAiPresets.parse` reads it as `LocalAiBackend.custom`; or
    - a decoded `agentModelOverrides` entry reads as custom (`LocalAiPresets.parse(o.backendId)`) and has a null or blank model: `resolveForAgent` gave such an agent `ollamaModelName`.
  - Add `String? _stringOrNull(Object? raw) => raw is String ? raw : null;`.
  - Comment the copy the way the other migrations are commented («Chiave assente = …»).
  - toJson: always `'customModelName': customModelName`, null included. The key's presence is what ends the copy.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command, then `flutter test test/features/settings/extended_settings_json_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/models/extended_settings.dart test/features/settings/extended_settings_json_test.dart
git commit -m "feat(settings): give Personalizzato its own model field" -m "customModelName, copied once from ollamaModelName for a file written while Personalizzato used it (in use, or an agent on it with no model of its own); toJson always writes the key, so the copy never repeats. Personalizzato and Ollama shared one field: choosing one moved the other and, without aiFallbackModel, the Ollama reserve." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: Personalizzato's model in every resolution and reader

**Files:**
- Modify `lib/core/services/local_ai_presets.dart`: `isConfigured` :185, `describe` :206, `resolve` :300, `resolveForAgent` :363, `ollamaModelsInUse` :435.
- Modify `lib/features/settings/models/extended_settings.dart` (`aiTarget`, after Task 1).
- Modify every `customModel:` call site:
  - `lib/features/settings/providers/llm_client_provider.dart` (:31-55 select, :107, :195)
  - `lib/features/settings/providers/ds4_providers.dart:44`
  - `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart:236,484`
  - `lib/features/ai_assistant/widgets/chat/sidebar_destinations.dart:65`
  - `lib/features/ai_assistant/services/composition_dispatch.dart:20`
  - `lib/features/ai_assistant/observability/metrics_providers.dart:169`
  - `lib/features/ai_assistant/screens/ai_chat_screen.dart:34-46`
  - `lib/features/settings/widgets/ai/agent_models_section.dart:46-61`
  - `lib/features/settings/widgets/ai/model_picker_section.dart:136-177`
  - `lib/features/settings/widgets/ai/routing_section.dart:591`
  - `lib/features/settings/screens/tabs/ai_services_tab.dart` (:101-140, :727, :1131-1153, :1188-1223)
- Modify the readers of the Personalizzato model that do not resolve:
  - `lib/features/settings/services/reading_status.dart:178` (`chatModelLabel`)
  - `lib/features/settings/widgets/ai/model_params/model_params_section.dart:169-175` (`engineTargetOf`)
  - `lib/features/settings/widgets/ai/engine_picker.dart:514`
- Test:
  - `test/core/services/local_ai_presets_test.dart`, `test/core/services/local_ai_presets_agent_test.dart`
  - `test/features/settings/extended_settings_json_test.dart`, `test/features/settings/llm_client_provider_test.dart`, `test/features/settings/reading_status_test.dart`
  - the seeds listed in Step 3.

**Interfaces:**
- Consumes: `ExtendedAppSettings.customModelName` (Task 1).
- Produces in `LocalAiPresets`:
  - On `resolve`, `resolveForAgent`, `isConfigured`, `describe` and `ollamaModelsInUse`, the parameter `customModel` becomes `ollamaModel`: Ollama's model, and the default of an Ollama reserve and of an Ollama override.
  - A new `String? customModelName` on `resolve`, `resolveForAgent`, `isConfigured` and `describe`: Personalizzato's model, and the default of a custom override.
  - `settings.aiTarget` passes both. `chatModelLabel` and `engineTargetOf(s, LocalAiBackend.custom)` read `customModelName`.

- [ ] **Step 1: Write the failing tests**

```dart
// local_ai_presets_test.dart
group('Personalizzato has its own model', () {
  test('resolve: each engine its model; the Ollama reserve keeps Ollama\'s', () {
    expect(LocalAiPresets.resolve(presetId: 'custom', customEndpoint: 'http://127.0.0.1:9000/v1', ollamaModel: 'qwen3:32b', customModelName: 'gpt-oss:20b').model, 'gpt-oss:20b');
    expect(LocalAiPresets.resolve(presetId: 'ollama', ollamaModel: 'qwen3:32b', customModelName: 'gpt-oss:20b').model, 'qwen3:32b');
    expect(LocalAiPresets.resolve(presetId: 'ds4', ollamaModel: 'qwen3:32b', customModelName: 'gpt-oss:20b').fallbackModel, 'qwen3:32b');
  });
  test('isConfigured and describe read the model of the engine in use', () {
    expect(LocalAiPresets.isConfigured(presetId: 'custom', customEndpoint: 'http://127.0.0.1:9000/v1', ollamaModel: 'qwen3:32b'), isFalse);
    expect(LocalAiPresets.isConfigured(presetId: 'custom', customEndpoint: 'http://127.0.0.1:9000/v1', customModelName: 'gpt-oss:20b'), isTrue);
    expect(LocalAiPresets.isConfigured(presetId: 'ollama', customModelName: 'gpt-oss:20b'), isFalse);
    expect(LocalAiPresets.describe(presetId: 'custom', customEndpoint: 'http://127.0.0.1:9000/v1', ollamaModel: 'qwen3:32b', customModelName: 'gpt-oss:20b'), 'Personalizzato · gpt-oss:20b');
  });
});
// local_ai_presets_agent_test.dart
test('an override without a model takes its own engine\'s model', () {
  LocalAiTarget of(String id) => LocalAiPresets.resolveForAgent(agentId: id, overrides: const {'coder': AgentModelOverride(backendId: 'custom'), 'writer': AgentModelOverride(backendId: 'ollama')}, presetId: 'ds4', customEndpoint: 'http://127.0.0.1:9000/v1', ollamaModel: 'qwen3:32b', customModelName: 'gpt-oss:20b');
  expect(of('coder').model, 'gpt-oss:20b');
  expect(of('writer').model, 'qwen3:32b');
});
// extended_settings_json_test.dart
test('aiTarget: Personalizzato asks for its own model', () {
  const s = ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1', ollamaModelName: 'qwen3:32b', customModelName: 'gpt-oss:20b');
  expect(s.aiTarget.model, 'gpt-oss:20b');
});
// reading_status_test.dart
test('chatModelLabel: Personalizzato names its own model', () {
  expect(chatModelLabel(const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaModelName: 'qwen3:32b', customModelName: 'gpt-oss:20b')), 'gpt-oss:20b');
});
// llm_client_provider_test.dart, inside 'every field the client reads rebuilds it' (:410)
expect(await rebuiltBy((s) => s.copyWith(customModelName: 'gpt-oss:20b')), isTrue);
```

- [ ] **Step 2: Run them**

Run: `flutter test test/core/services/local_ai_presets_test.dart --plain-name 'Personalizzato has its own model'`
Expected: FAIL to compile, «No named parameter with the name 'ollamaModel'».

- [ ] **Step 3: Implement the split and visit every caller**
  - `resolve`:
    - the primary `ollama` takes `ollamaModel`;
    - the reserve model of an Ollama reserve is `fallbackModel`, else `ollamaModel`;
    - the primary `custom` takes `customModelName`.
  - `resolveForAgent` hands both models to `resolve` for its base, so an override without a model gets its own engine's model.
  - `isConfigured`: `ollama` needs `ollamaModel`; `custom` needs `customEndpoint` and `customModelName`.
  - `describe` and `aiTarget` pass both models.
  - Call sites that resolve only the primary of the saved settings use `settings.aiTarget` instead: its reserve fields do not change `baseUrl` or `model`. They are `ds4_providers.dart:44`, `ai_chat_panel.dart:484`, `sidebar_destinations.dart:65`, `metrics_providers.dart:169`, `ai_chat_screen.dart:41`, `agent_models_section.dart:57`, `model_picker_section.dart:136,169`, and `ai_services_tab.dart:113,727`.
  - Call sites of `isConfigured`, `describe` and `resolveForAgent` pass `ollamaModel: s.ollamaModelName, customModelName: s.customModelName`. `ollamaModelsInUse` passes `ollamaModel` only.
  - The select of `llmClientForAgentProvider` gains `s.customModelName`.
  - `ai_services_tab.dart`, until Task 19 replaces it:
    - the hidden `_modelController` loads `customModelName` for custom (in `didChangeDependencies` and `_selectBackendPreset`, whose `resolve` for the preset being chosen passes both models);
    - the `ref.listen` watches `(s.ollamaModelName, s.customModelName)` and copies the field of the preset;
    - `_saveLocalConfig` writes `ollamaModelName` for Ollama and `customModelName` for custom.
  - `model_picker_section.dart`'s `saved`/`inUseModel` read `customModelName` for custom.
  - The custom tile in `engine_picker.dart:514` shows `customModelName`.
  - `chatModelLabel` and `engineTargetOf` read `customModelName` for custom.
  - Test seeds:
    - A test that seeds Personalizzato's model through `ollamaModelName` now seeds `customModelName`: the preset is `custom`, or a `custom` override has no model of its own.
    - Ollama and reserve cases keep `ollamaModelName`.
    - A `customModel:` argument becomes `ollamaModel:` or `customModelName:` by the same rule.
  - The seeds, surveyed on 2026-11-21:
    - `local_ai_presets_test.dart` (custom at :43-62, 168-178, 221-233) and `local_ai_presets_agent_test.dart` (custom at :92-105, 164-176, 209-220)
    - `model_catalog_test.dart`, `llm_client_provider_test.dart:322-337`, `llm_client_reserve_test.dart:34-78`
    - `reading_status_test.dart:158-174,240-248`, `model_params_text_test.dart:449-500`
    - `model_params_section_test.dart` (`_customOn9000` :1540, :1970-1982, :3077)
    - `ai_services_tab_test.dart:1089-1114`, `routing_section_test.dart:338-349,612-680`
    - `agent_models_section_test.dart:119-135`, `backend_header_test.dart:104-115`, `new_chat_composer_regression_test.dart:241-280`
    - `ds4_providers_test.dart:72-100`, `settings_png_test.dart:360-368`
    - `runtime_hero_card_test.dart:1304-1395`, `engine_picker_test.dart:841-1066`, `model_picker_section_test.dart:560-720`

- [ ] **Step 4: Run the whole suite**

Run: `dart format lib test tool && flutter analyze && flutter test`
Expected: «No issues found!», then «All tests passed!».

- [ ] **Step 5: Commit**

```bash
git add lib test
git status --short   # only the files above staged; graphify-out/ and handoff/ stay out
git commit -m "feat(engines): Personalizzato answers with its own model everywhere" -m "LocalAiPresets takes ollamaModel and customModelName instead of one customModel with four roles; every resolver call and every reader of the Personalizzato model moves to the new field. The Ollama reserve and Ollama overrides keep ollamaModelName." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: Ollama as a system service

**Files:**
- Create: `lib/core/services/ollama_service_control.dart`
- Create: `lib/features/settings/providers/ollama_service_providers.dart`
- Test: `test/core/services/ollama_service_control_test.dart`

**Interfaces:**
- Consumes:
  - `ProcessRunner`, `ProcessRunResult` and `KillOnTimeoutProcessRunner` (`lib/core/services/process_runner.dart`);
  - `PackageActionResult` (`lib/core/platform/package_service.dart:63`).
- Produces:
  - `enum OllamaUnit { present, missing, masked }`
  - `class OllamaJournal { const OllamaJournal({required this.text, this.refusal}); final String text; final String? refusal; }`
  - `class OllamaServiceControl`:
    - ctor `OllamaServiceControl({ProcessRunner? runner, bool? isLinux, bool Function(String path)? pathExists, Duration dialogTimeout = const Duration(minutes: 2)})`;
    - `static const unit = 'ollama.service'`, `systemctlPath = '/usr/bin/systemctl'`, `pkexecPath = '/usr/bin/pkexec'`, `journalctlPath = '/usr/bin/journalctl'`, `journalCommand = 'sudo journalctl -u ollama.service --no-pager -n 2000'`;
    - `static const missingNote = 'Su questa macchina Ollama non è un servizio di sistema (ollama.service): l\'app non lo avvia né lo ferma.'`;
    - `static const maskedNote = 'Il servizio ollama.service è disattivato (masked): l\'app non lo avvia. Da un terminale: sudo systemctl unmask ollama.service'`;
    - `@visibleForTesting ProcessRunner get runner`;
    - `Future<OllamaUnit> unitState()`;
    - `Future<PackageActionResult> start()`, `stop()` and `restart()`;
    - `Future<OllamaJournal> journal()`.
  - `final ollamaServiceControlProvider = Provider<OllamaServiceControl>((ref) => OllamaServiceControl());`
  - `final ollamaUnitProvider = FutureProvider.autoDispose<OllamaUnit>((ref) => ref.watch(ollamaServiceControlProvider).unitState());`

- [ ] **Step 1: Write the failing test**

```dart
/// Records (exe, args, timeout) and answers through [answer], which may throw.
class _Runner implements ProcessRunner {
  _Runner(this.answer);
  final ProcessRunResult Function(String exe, List<String> args) answer;
  final calls = <({String exe, List<String> args, Duration? timeout})>[];
  @override
  Future<ProcessRunResult> run(String exe, List<String> args, {Duration? timeout, Map<String, String>? environment}) async {
    calls.add((exe: exe, args: args, timeout: timeout));
    return answer(exe, args);
  }
}

/// `systemctl show` says LoadState=[unit]; pkexec and journalctl answer [then], or throw [thrown].
_Runner on({String unit = 'loaded', ProcessRunResult then = const ProcessRunResult.ok(''), Object? thrown}) => _Runner((exe, args) {
  if (exe == OllamaServiceControl.systemctlPath) return ProcessRunResult.ok('LoadState=$unit\n');
  if (thrown != null) throw thrown;
  return then;
});

OllamaServiceControl control(_Runner r) => OllamaServiceControl(runner: r, isLinux: true, pathExists: (_) => true);

group('OllamaServiceControl', () {
  test('Avvia, Ferma, Riavvia: pkexec with a fixed argv, 2 minutes', () async {
    final r = on();
    final c = control(r);
    expect((await c.start()).message, 'Ollama avviato.');
    expect((await c.stop()).message, 'Ollama fermato.');
    expect((await c.restart()).message, 'Ollama riavviato.');
    final asked = r.calls.where((x) => x.exe == '/usr/bin/pkexec').toList();
    expect([for (final x in asked) x.args], [
      ['/usr/bin/systemctl', 'start', 'ollama.service'],
      ['/usr/bin/systemctl', 'stop', 'ollama.service'],
      ['/usr/bin/systemctl', 'restart', 'ollama.service'],
    ]);
    expect(asked.every((x) => x.timeout == const Duration(minutes: 2)), isTrue);
  });
  test('exit 126 is «annullato», not a failure; another code says why', () async {
    final no = await control(on(then: const ProcessRunResult.failed('', exitCode: 126))).stop();
    expect((no.ok, no.cancelled, no.message), (false, true, 'Autenticazione annullata: non ho fatto niente.'));
    expect((await control(on(then: const ProcessRunResult.failed('Job for ollama.service failed.'))).restart()).message, 'Non sono riuscito a riavviare Ollama: Job for ollama.service failed.');
    expect((await control(on(then: const ProcessRunResult.failed(''))).start()).message, 'Non sono riuscito ad avviare Ollama (codice 1).');
  });
  // Review focus 4.
  test('a dialog nobody answers: said after 2 minutes, and pkexec is killed', () async {
    final unanswered = await control(on(thrown: TimeoutException('pkexec'))).start();
    expect(unanswered.cancelled, isFalse);
    expect(unanswered.message, 'Nessuna risposta al dialogo di autenticazione entro 2 minuti: ho annullato. Riprova quando sei davanti allo schermo.');
    expect(OllamaServiceControl().runner, isA<KillOnTimeoutProcessRunner>());
  });
  test('the unit, read without root', () async {
    for (final (answer, unit) in [('loaded', OllamaUnit.present), ('not-found', OllamaUnit.missing), ('masked', OllamaUnit.masked)]) {
      final r = on(unit: answer);
      expect(await control(r).unitState(), unit, reason: answer);
      expect((r.calls.single.exe, r.calls.single.args), ('/usr/bin/systemctl', ['show', '-p', 'LoadState', 'ollama.service']));
    }
    expect(await OllamaServiceControl(runner: on(), isLinux: false).unitState(), OllamaUnit.missing);
  });
  test('no unit, or a masked one: no password dialog, and the sentence that says why', () async {
    expect(OllamaServiceControl.missingNote, 'Su questa macchina Ollama non è un servizio di sistema (ollama.service): l\'app non lo avvia né lo ferma.');
    expect(OllamaServiceControl.maskedNote, 'Il servizio ollama.service è disattivato (masked): l\'app non lo avvia. Da un terminale: sudo systemctl unmask ollama.service');
    final missing = on(unit: 'not-found');
    final masked = on(unit: 'masked');
    expect((await control(missing).start()).message, OllamaServiceControl.missingNote);
    expect((await control(masked).restart()).message, OllamaServiceControl.maskedNote);
    expect([...missing.calls, ...masked.calls].where((x) => x.exe == '/usr/bin/pkexec'), isEmpty);
  });
  test('the journal, a refusal, and an empty journal', () async {
    final r = on(then: const ProcessRunResult.ok('nov 21 10:00 ollama[812]: msg="starting runner"\n'));
    final j = await control(r).journal();
    expect(r.calls.last.args, ['-u', 'ollama.service', '--no-pager', '-n', '2000']);
    expect((j.text, j.refusal), ('nov 21 10:00 ollama[812]: msg="starting runner"', null));
    final hint = on(then: const ProcessRunResult.ok('Hint: You are currently not seeing messages from other users and the system.\n      Users in groups \'adm\', \'systemd-journal\' can see all messages.\n-- No entries --\n'));
    expect((await control(hint).journal()).refusal, 'Il journal di Ollama non si legge da qui: serve il gruppo adm o systemd-journal.');
    final empty = await control(on(then: const ProcessRunResult.ok('-- No entries --\n'))).journal();
    expect((empty.text, empty.refusal), ('', null));
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/core/services/ollama_service_control_test.dart --plain-name 'OllamaServiceControl'`
Expected: FAIL to compile, «Undefined name 'OllamaServiceControl'».

- [ ] **Step 3: Implement `OllamaServiceControl` and its two providers**
  - `unitState()`:
    - not Linux, or no `/usr/bin/systemctl` → `missing`;
    - otherwise `run(systemctlPath, ['show', '-p', 'LoadState', unit], timeout: 5 s)`;
    - from its `LoadState=` line: `loaded` → `present`, `masked` → `masked`, anything else or an exception → `missing`.
  - `start` / `stop` / `restart` call `unitState()` first:
    - `missing` → `PackageActionResult(ok: false, message: missingNote)`;
    - `masked` → `PackageActionResult(ok: false, message: maskedNote)`;
    - no pkexec file → «pkexec non è installato: senza, l'app non può chiedere i permessi di amministratore. Installa policykit-1.»
  - Otherwise `runner.run(pkexecPath, [systemctlPath, verb, unit], timeout: dialogTimeout)`:
    - exit 0 → «Ollama avviato.» / «Ollama fermato.» / «Ollama riavviato.»;
    - exit 126 → `cancelled: true`, «Autenticazione annullata: non ho fatto niente.»;
    - another exit code → «Non sono riuscito ad avviare Ollama» / «Non sono riuscito a fermare Ollama» / «Non sono riuscito a riavviare Ollama», then «: <combined>», or « (codice N).» when the output is empty;
    - `TimeoutException` → «Nessuna risposta al dialogo di autenticazione entro 2 minuti: ho annullato. Riprova quando sei davanti allo schermo.» (the minutes come from `dialogTimeout`);
    - another exception → «<failed>: <e>».
  - The default runner is `const KillOnTimeoutProcessRunner()`: on its timeout it kills pkexec, so a late authentication cannot run systemctl.
  - `journal()` runs `run(journalctlPath, ['-u', unit, '--no-pager', '-n', '2000'], timeout: 15 s)`:
    - exit ≠ 0 → refusal «Il journal di Ollama non si legge da qui: <first non-empty line, or «codice N»>.»;
    - output containing `not seeing messages from other users` or `insufficient permissions` → refusal «Il journal di Ollama non si legge da qui: serve il gruppo adm o systemd-journal.»;
    - otherwise the text is the output without `-- No entries --` and without the lines that start with `Hint:` or are indented under one, trimmed.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/core/services/ollama_service_control.dart lib/features/settings/providers/ollama_service_providers.dart test/core/services/ollama_service_control_test.dart
git commit -m "feat(ollama): start, stop and restart ollama.service through pkexec" -m "Ollama here is a systemd unit (User=ollama, Restart=always): the user cannot stop it, and «ollama serve» would start a second one on the same port. Fixed argv, 2-minute dialog with pkexec killed on timeout, 126 = annullato; the unit is read without root, the sentences for a missing or masked unit are constants every page reuses, and the journal tells a refusal from an empty log." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: Engine processes, engine addresses and the port probe

**Files:**
- Modify: `lib/core/services/ds4_binary_info.dart:89`, where `_defaultRunningExePaths` becomes `static List<String> runningExeTargets()`
- Create: `lib/core/services/engine_processes.dart`
- Create: `lib/core/services/engine_url.dart`
- Modify: `lib/core/services/ollama_service.dart:257-269` (`_normalizeBaseUrl` calls `engineBaseUrl`)
- Modify: `lib/core/services/engine_live.dart:344-353` (`answers`, used by `read` for every engine and for the custom address)
- Modify: `lib/features/settings/providers/engines_live_provider.dart` (`engineProcessesProvider`, after :17)
- Test: `test/core/services/engine_processes_test.dart`, `test/core/services/engine_url_test.dart`, `test/core/services/engine_live_test.dart`

**Interfaces:**
- Produces:
  - `Ds4BinaryReader.runningExeTargets()` (public, same body; the reader's default stays the same);
  - in `engine_url.dart`:
    - `String engineBaseUrl(String raw)`, the chat client's rules: trimmed; empty stays empty; `http://` added when there is no scheme; trailing '/' removed; then a trailing '/v1', then a trailing '/api' removed;
    - `String engineUrlKey(String raw)`: `engineBaseUrl(raw)` with the host lowercased and `localhost` / `[::1]` read as `127.0.0.1`. It is for comparing two addresses, never for asking one;
  - `class EngineProcesses { EngineProcesses({Future<List<String>> Function()? exeTargets, String? home}); Future<Set<LocalAiBackend>> alive(); }`: one scan of the processes per call, for both engines;
  - `Future<bool> EngineProbe.answers(String baseUrl)`;
  - `final engineProcessesProvider = Provider<EngineProcesses>((ref) => EngineProcesses());`.

- [ ] **Step 1: Write the failing tests**

```dart
// engine_processes_test.dart
group('EngineProcesses', () {
  EngineProcesses of(List<String> targets) => EngineProcesses(home: '/home/t', exeTargets: () async => targets);
  test('DS4 is alive while a ds4-server runs, wherever its build lives, also when replaced on disk', () async {
    expect(await of(['/usr/bin/bash', '/home/t/ai/ds4/ds4-server (deleted)']).alive(), {LocalAiBackend.ds4});
    expect(await of(['/home/t/ai/ds4-next/ds4-server']).alive(), {LocalAiBackend.ds4});
  });
  test('Qwen is alive while a llama-server of a ROCm runtime of Rizzo Flow runs, whatever its version', () async {
    expect(await of(['/home/t/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-rocm/build/bin/llama-server']).alive(), {LocalAiBackend.llamacpp});
    expect(await of(['/home/t/ai/rizzo-flow/runtimes/llama-b11500-linux-x64-rocm/bin/llama-server']).alive(), {LocalAiBackend.llamacpp});
  });
  test('Rizzo Flow\'s own server, Ollama and Personalizzato are never ours', () async {
    expect(await of([
      '/home/t/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-vulkan/build/bin/llama-server',
      '/usr/local/bin/ollama',
    ]).alive(), isEmpty);
  });
});
// engine_url_test.dart
group('engine addresses', () {
  test('engineBaseUrl: the rules of the chat client', () {
    expect(engineBaseUrl(' 127.0.0.1:9000/v1/ '), 'http://127.0.0.1:9000');
    expect(engineBaseUrl('http://127.0.0.1:11434/api'), 'http://127.0.0.1:11434');
    expect(engineBaseUrl('https://example.com/llm/v1'), 'https://example.com/llm');
    expect(engineBaseUrl(''), '');
  });
  test('engineUrlKey: one server, however it is written', () {
    expect(engineUrlKey('http://localhost:11434/v1'), 'http://127.0.0.1:11434');
    expect(engineUrlKey('http://[::1]:8000/'), 'http://127.0.0.1:8000');
    expect(engineUrlKey('http://LocalHost:8081'), 'http://127.0.0.1:8081');
  });
});
// engine_live_test.dart
test('answers: a JSON map on <base>/v1/models, the base read as the chat client reads it', () async {
  final asked = <String>[];
  final probe = EngineProbe(getJson: (u) async {
    asked.add('$u');
    return u.port == 8000 || u.port == 9000 ? <String, Object?>{'data': []} : null;
  });
  expect(await probe.answers('http://127.0.0.1:8000/'), isTrue);
  expect(await probe.answers('http://127.0.0.1:8081'), isFalse);
  expect(await probe.answers('http://127.0.0.1:9000/v1'), isTrue);
  expect(asked, ['http://127.0.0.1:8000/v1/models', 'http://127.0.0.1:8081/v1/models', 'http://127.0.0.1:9000/v1/models']);
});
test('read: a Personalizzato saved with /v1 answers at <base>/v1/models', () async {
  final asked = <String>[];
  final probe = EngineProbe(
    getJson: (u) async {
      asked.add('$u');
      return u.port == 9000 ? <String, Object?>{'data': []} : null;
    },
    telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
  );
  final live = await probe.read(customUrl: 'http://127.0.0.1:9000/v1');
  expect(live.up[LocalAiBackend.custom], isTrue);
  expect(asked.where((u) => u.contains(':9000')), ['http://127.0.0.1:9000/v1/models']);
});
```

- [ ] **Step 2: Run them**

Run: `flutter test test/core/services/engine_processes_test.dart test/core/services/engine_url_test.dart`
Expected: FAIL to compile: `EngineProcesses` and `engineBaseUrl` are not defined yet («Type 'EngineProcesses' not found», «Method not found: 'engineBaseUrl'»).

- [ ] **Step 3: Implement `EngineProcesses`, the two address rules, `runningExeTargets` and `answers`**
  - `alive()` reads `await exeTargets()` once. Each target is first stripped of a trailing ' (deleted)', the way Linux names a binary replaced under its process. Then:
    - DS4 when a target's last path segment is `ds4-server`. `ds4-server.sh` runs `$DS4_DIR/ds4-server`, and `DS4_DIR` moves: `~/ai/ds4-next` is being tried.
    - Qwen when a target ends in `/llama-server` and lies under `'$home/ai/rizzo-flow/runtimes/'`, in a folder whose name ends with `-rocm`. Today that folder is qwenctl's RUNTIME, `llama-b11081-linux-x64-rocm`. Rizzo Flow's own server runs the vulkan or cpu runtime (`~/ai/scripts/rizzoctl`).
    - Ollama and Personalizzato never.
  - Doc on the Qwen rule: «qwenctl's stop says «fermato» within 10 s even while llama-server lives (2026-11-21), so the app watches the process itself.»
  - The default home is `Platform.environment['HOME'] ?? ''`. The default targets are `() => Isolate.run(Ds4BinaryReader.runningExeTargets)`: the `/proc` scan never runs on the UI isolate.
  - `engineBaseUrl` holds the rules that `OllamaService._normalizeBaseUrl` applies today. `_normalizeBaseUrl` keeps its default address for an empty value, and otherwise returns `engineBaseUrl(value)`.
  - `engineUrlKey` parses `engineBaseUrl(raw)` with `Uri.parse` and rebuilds it with the host lowercased and read as `127.0.0.1` when it is `localhost` or `::1`.
  - `answers(base)` returns `await _getJson(Uri.parse('${engineBaseUrl(base)}/v1/models')) is Map`. `read()` asks every engine and the custom address through it; its local `up` and the custom address's own trimming go.

- [ ] **Step 4: Run them**

Run: `dart format lib test tool`, then `flutter test test/core/services/engine_processes_test.dart test/core/services/engine_url_test.dart test/core/services/engine_live_test.dart test/core/services/ds4_binary_info_test.dart test/core/services/ollama_service_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/core/services/ds4_binary_info.dart lib/core/services/engine_processes.dart lib/core/services/engine_url.dart lib/core/services/ollama_service.dart lib/core/services/engine_live.dart lib/features/settings/providers/engines_live_provider.dart test/core/services/engine_processes_test.dart test/core/services/engine_url_test.dart test/core/services/engine_live_test.dart
git commit -m "feat(engines): see the DS4 and Qwen processes, and read every address one way" -m "A DS4 that loads or saves its KV cache, or a Qwen still alive after qwenctl stop, keeps the GPU with its port closed: the controller needs the process to keep them apart and to wait before a restart. The scan runs in an isolate and matches the build by name, not by path. The probe asked a Personalizzato saved with /v1 at /v1/v1/models and called it off: it now reads addresses with the chat client's rules." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: Running work per engine

**Files:**
- Create: `lib/features/settings/services/engine_running_work.dart`
- Modify: `lib/features/settings/providers/local_server_providers.dart` (two providers)
- Test: `test/features/settings/engine_running_work_test.dart`

**Interfaces:**
- Consumes:
  - `BackgroundTask` and `TaskStatus` (`lib/features/ai_assistant/models/background_task.dart`);
  - `InferenceCallSnapshot` (`lib/core/services/inference_call.dart:626`) and `ScopeKind`;
  - `RunningWorkItem` (`lib/core/services/close_reminder.dart:7`);
  - `LocalAiPresets.parse` and `resolveForAgent`, `CloudProviders.forUrl` (`lib/core/services/cloud/cloud_provider.dart:243`), `engineUrlKey` (Task 4);
  - `DownloadJob`, `DownloadKind` and `modelDownloadsProvider` (`lib/features/settings/providers/model_downloads_provider.dart`);
  - `collectRunningWork` (`lib/core/providers/linux_window_lifecycle_provider.dart:23`).
- Produces:
  - `Set<LocalAiBackend> enginesAtUrl(String url, ExtendedAppSettings settings)`;
  - `List<RunningWorkItem> runningWorkOn(LocalAiBackend engine, {required List<BackgroundTask> tasks, required List<InferenceCallSnapshot> openCalls, required ExtendedAppSettings settings, DownloadJob? download})`;
  - `final engineRunningWorkProvider = Provider<List<RunningWorkItem> Function(LocalAiBackend engine)>`;
  - `final allRunningWorkProvider = Provider<List<RunningWorkItem> Function()>` (= `collectRunningWork`).
  - `ds4RunningWorkProvider` and `qwenRunningWorkProvider` stay until Task 8.

- [ ] **Step 1: Write the failing test**

  Helpers:
  - `meterWith(calls)` begins each call on a real `InferenceActivity()` with `meter.begin(url:, model: 'm')` inside `InferenceScope(kind).run` (no scope for `null`), applies `call.servedBy(reserveUrl, 'm', reserve: true)` when a reserve URL is given, and returns the meter; `open(calls)` returns `(await meterWith(calls)).value.open`;
  - `task(status)` = `BackgroundTask(id: 'bgtask:1', prompt: 'Rifai i test del parser', projectPath: null, planMode: false, status: status, createdAt: DateTime(2026, 11, 21))`;
  - `runningQueue(prompt)` = a real `BackgroundAgentQueue` with one running task whose run waits on a Completer, built as `test/core/providers/linux_window_lifecycle_provider_test.dart`'s `_queue` does;
  - `said(items)` = `['${i.label} — ${i.state}', …]`.

```dart
group('runningWorkOn', () {
  test('an open chat answer is work on the engine of its address', () async {
    final calls = await open([(LocalAiPresets.ds4BaseUrl, ScopeKind.chat, null)]);
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
    expect(said(runningWorkOn(LocalAiBackend.ds4, tasks: const [], openCalls: calls, settings: s)), ['Risposta della chat — in corso']);
    expect(runningWorkOn(LocalAiBackend.llamacpp, tasks: const [], openCalls: calls, settings: s), isEmpty);
  });
  test('an active task is work on the engine in use, not on its reserve', () {
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
    final tasks = [task(TaskStatus.running)];
    expect(said(runningWorkOn(LocalAiBackend.ds4, tasks: tasks, openCalls: const [], settings: s)), ['Rifai i test del parser — in corso']);
    expect(runningWorkOn(LocalAiBackend.ollama, tasks: tasks, openCalls: const [], settings: s), isEmpty);
  });
  test('a queued task is work where an agent has its own model', () {
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4', agentModelOverrides: {'coordinator': AgentModelOverride(backendId: 'llamacpp')});
    expect(said(runningWorkOn(LocalAiBackend.llamacpp, tasks: [task(TaskStatus.queued)], openCalls: const [], settings: s)), ['Rifai i test del parser — in coda']);
  });
  test('a call the reserve is serving is work on the reserve', () async {
    final calls = await open([(LocalAiPresets.ds4BaseUrl, ScopeKind.chat, LocalAiPresets.ollamaBaseUrl)]);
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
    expect(said(runningWorkOn(LocalAiBackend.ollama, tasks: const [], openCalls: calls, settings: s)), ['Risposta della chat — in corso']);
    expect(runningWorkOn(LocalAiBackend.ds4, tasks: const [], openCalls: calls, settings: s), isEmpty);
  });
  // Review focus 1.
  test('a background call on an engine no longer in use is still work there, while its task counts on the new engine only', () async {
    final calls = await open([(LocalAiPresets.ds4BaseUrl, ScopeKind.background, null)]);
    const s = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
    final tasks = [task(TaskStatus.running)];
    expect(said(runningWorkOn(LocalAiBackend.ds4, tasks: tasks, openCalls: calls, settings: s)), ['Compito in background — in corso']);
    expect(said(runningWorkOn(LocalAiBackend.llamacpp, tasks: tasks, openCalls: calls, settings: s)), ['Rifai i test del parser — in corso']);
  });
  // Review focus 5.
  test('Personalizzato at Ollama\'s address, however written, shares its work; a cloud call is nobody\'s here', () async {
    final local = await open([('http://127.0.0.1:11434', ScopeKind.chat, null)]);
    for (final saved in ['http://127.0.0.1:11434/v1', 'http://localhost:11434/v1/']) {
      final s = ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaEndpoint: saved);
      expect(runningWorkOn(LocalAiBackend.ollama, tasks: const [], openCalls: local, settings: s), isNotEmpty, reason: saved);
      expect(runningWorkOn(LocalAiBackend.custom, tasks: const [], openCalls: local, settings: s), isNotEmpty, reason: saved);
    }
    const s = ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaEndpoint: 'http://127.0.0.1:11434/v1');
    final cloud = await open([('https://api.openai.com', ScopeKind.chat, null)]);
    for (final e in LocalAiBackend.values) {
      expect(runningWorkOn(e, tasks: const [], openCalls: cloud, settings: s), isEmpty, reason: '$e');
    }
  });
  test('an Ollama pull is work on Ollama, and only there', () {
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4');
    final pull = DownloadJob(key: 'ollama:qwen3:32b', kind: DownloadKind.ollama, label: 'qwen3:32b', startedAt: DateTime(2026, 11, 21));
    expect(said(runningWorkOn(LocalAiBackend.ollama, tasks: const [], openCalls: const [], settings: s, download: pull)), ['Scaricamento di qwen3:32b — in corso']);
    expect(runningWorkOn(LocalAiBackend.ds4, tasks: const [], openCalls: const [], settings: s, download: pull), isEmpty);
    final files = DownloadJob(key: 'files:flux', kind: DownloadKind.files, label: 'FLUX.1', startedAt: DateTime(2026, 11, 21));
    expect(runningWorkOn(LocalAiBackend.ollama, tasks: const [], openCalls: const [], settings: s, download: files), isEmpty);
  });
  test('the provider reads the queue, the meter, the downloads and the settings', () async {
    final meter = await meterWith([(LocalAiPresets.ds4BaseUrl, ScopeKind.chat, null)]);
    final pulls = FakeOllamaPullClient(answer: null);
    final container = ProviderContainer(overrides: [
      extendedSettingsProvider.overrideWith((ref) => SeededSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4'))),
      inferenceActivityProvider.overrideWithValue(meter),
      backgroundAgentQueueProvider.overrideWith((ref) => runningQueue('Rifai i test del parser')),
      ...imagesFakes(pullClient: pulls),
    ]);
    addTearDown(container.dispose);
    unawaited(container.read(modelDownloadsProvider.notifier).pullOllama('qwen3:32b'));
    await pumpEventQueue();
    final on = container.read(engineRunningWorkProvider);
    expect(said(on(LocalAiBackend.ds4)), ['Risposta della chat — in corso', 'Rifai i test del parser — in corso']);
    expect(said(on(LocalAiBackend.ollama)), ['Scaricamento di qwen3:32b — in corso']);
    pulls.pulls.single.finish(const PullCancelled());
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/engine_running_work_test.dart --plain-name 'runningWorkOn'`
Expected: FAIL to compile, «Method not found: 'runningWorkOn'».

- [ ] **Step 3: Implement `runningWorkOn`, `enginesAtUrl` and the two providers**
  - `enginesAtUrl(url, s)`:
    - a URL that `CloudProviders.forUrl` knows → `{}`;
    - otherwise, with `k = engineUrlKey(url)`, every preset engine whose base URL (`ollamaBaseUrl`, `ds4BaseUrl`, `llamacppBaseUrl`) has the key `k`;
    - plus `custom` when the saved `ollamaEndpoint` is not blank and `engineUrlKey(ollamaEndpoint) == k`.
    - Calls carry the address the chat client asks (`engineBaseUrl`: no '/v1'), and Personalizzato may be saved as `localhost`: only the keys are compared.
  - `runningWorkOn` items come in this order:
    1. Every open call whose `backendUrl` is at the engine, whatever its scope and whether `reserve` is set. One item per label, state 'in corso'. The labels by scope: chat «Risposta della chat», task «Compito della chat», research «Ricerca», background «Compito in background», news «Notizie», no scope «Una risposta del modello».
    2. If the engine is `LocalAiPresets.parse(settings.aiBackendPreset)`: every task with `isActive`, as `RunningWorkItem(label: RunningWorkItem.shorten(t.prompt), state: running ? 'in corso' : 'in coda')`.
    3. Otherwise, if an entry of `settings.agentModelOverrides` resolves (`resolveForAgent` with the settings' own fields) to a `baseUrl` at the engine: the same task items. When in doubt, the rule asks.
    4. Rule 1's «Compito in background» item is dropped when rule 2 or rule 3 listed a task for this engine: it is the same work.
    5. For Ollama, a running download of kind `DownloadKind.ollama`: `RunningWorkItem(label: 'Scaricamento di ${download.label}', state: 'in corso')`. Stopping or restarting the service cuts the pull in half, the conflict `OllamaJobs.install` already refuses. It covers every pull, the shop's and the image readers' (`pullOllama` has three callers).
    6. Being the reserve adds nothing.
  - `engineRunningWorkProvider` = `(engine) => runningWorkOn(engine, tasks: ref.read(backgroundAgentQueueProvider).tasks, openCalls: ref.read(inferenceActivityProvider).value.open, settings: ref.read(extendedSettingsProvider), download: ref.read(modelDownloadsProvider).running)`.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/services/engine_running_work.dart lib/features/settings/providers/local_server_providers.dart test/features/settings/engine_running_work_test.dart
git commit -m "feat(engines): say which work runs on each engine" -m "Open calls by their address, compared by the chat client's rule; active tasks on the engine in use or on an agent's own engine; an Ollama pull on Ollama, which a stop of the service would cut; the reserve counts only when it is serving. collectRunningWork stays the list of everything, for the close dialog and «Usa questo motore»." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: The engine controller

**Files:**
- Create: `lib/features/settings/providers/engine_controller.dart`
- Create: `test/support/engine_control_fakes.dart`
- Test: `test/features/settings/engine_controller_test.dart`

**Interfaces:**
- Consumes:
  - `EngineControl` and `engineControlProvider` (`engines_live_provider.dart`, after Task 4);
  - `OllamaServiceControl`, `ollamaServiceControlProvider`, `OllamaUnit` and `ollamaUnitProvider` (Task 3);
  - `EngineProcesses`, `engineProcessesProvider` and `EngineProbe.answers` (Task 4), `engineProbeProvider`;
  - `ollamaInventoryProvider` (`lib/features/settings/providers/ollama_inventory_provider.dart:20`);
  - `engineShortName` (`lib/features/settings/widgets/ai/model_params/model_params_text.dart:129`).
- Produces:
  - `enum EngineActivity { starting('Avvio…'), stopping('Arresto…'), restarting('Riavvio…'); final String label; }`
  - `class EngineOutcome { const EngineOutcome({required this.ok, required this.message, this.cancelled = false}); }`
  - `class EngineControlState { const EngineControlState({this.activity = const {}, this.last = const {}}); final Map<LocalAiBackend, EngineActivity> activity; final Map<LocalAiBackend, EngineOutcome> last; EngineActivity? activityOf(LocalAiBackend e); EngineOutcome? lastOf(LocalAiBackend e); }`
  - `class EngineController extends StateNotifier<EngineControlState>`:
    - ctor `EngineController({required EngineControl control, required OllamaServiceControl ollama, required EngineProcesses processes, required EngineProbe probe, VoidCallback? onEnginesChanged, Duration settleTimeout = const Duration(seconds: 60), Duration settlePoll = const Duration(milliseconds: 500)})`;
    - `bool canControl(LocalAiBackend engine)`;
    - `Future<EngineOutcome> start(LocalAiBackend engine)`, `stop(…)`, `restart(…)`;
    - `Future<EngineOutcome> free(GpuBlock block)`.
  - `final engineSettleTimingProvider = Provider<({Duration timeout, Duration poll})>(…)`: 60 s and 500 ms.
  - `final engineControllerProvider = StateNotifierProvider<EngineController, EngineControlState>(…)`. It is not autoDispose: a restart outlives the page.
  - In `test/support/engine_control_fakes.dart`:
    - `FakeEngineControl implements EngineControl`, other members through `noSuchMethod`:
      - `final calls = <String>[]` records 'start ds4', 'stop llamacpp', 'free stopRizzo' and 'free unloadOllama qwen3:32b';
      - `final answers = <String, ({bool ok, String message})>{}`, with `(ok: true, message: 'Fatto.')` as default;
      - `final holds = <String, Completer<({bool ok, String message})>>{}`, keyed like `calls`;
      - `bool controllable = true`, what `canControl` answers for DS4 and Qwen.
    - `FakeOllamaServiceControl implements OllamaServiceControl`, other members through `noSuchMethod`: `final verbs = <String>[]` ('start' | 'stop' | 'restart'), a mutable `PackageActionResult answer` (default `PackageActionResult(ok: true, message: 'Fatto.')`), a mutable `OllamaJournal journalAnswer` (default `OllamaJournal(text: '')`).
    - `FakeEngineProcesses implements EngineProcesses`: `FakeEngineProcesses({Set<LocalAiBackend> running = const {}, int goneAfterScans = 0})` and `int scans`. Each `alive()` counts one scan and answers `running` for the first `goneAfterScans` scans, or always when that is 0; after them, `{}`.
    - `List<Override> engineMachineFakes({FakeOllamaServiceControl? ollama, FakeEngineProcesses? processes, OllamaUnit? unit = OllamaUnit.present})`. It overrides what the controller and the Ollama sections would read from this machine: `ollamaServiceControlProvider`, `engineProcessesProvider`, `engineSettleTimingProvider` (200 ms, 5 ms) and `ollamaUnitProvider` (`unit`; null leaves the unit unanswered, a future that never completes). It keeps the harness's own `engineControlProvider`, built from its fake ds4ctl and qwenctl services.
    - `List<Override> engineControlOverrides({FakeEngineControl? control, EngineProbe? probe, FakeOllamaServiceControl? ollama, FakeEngineProcesses? processes, OllamaUnit? unit = OllamaUnit.present})` = `engineControlProvider` (`control ?? FakeEngineControl()`), `engineProbeProvider` (`probe ?? EngineProbe(getJson: (_) async => null)`), then `...engineMachineFakes(ollama:, processes:, unit:)`. A restart's settle wait asks the port through that probe.

- [ ] **Step 1: Write the failing test**

  Helper: `controller({control, ollama, processes, probe})` builds an `EngineController` from the fakes. Its probe is `EngineProbe(getJson: (_) async => null)` unless one is given, `settleTimeout` is 200 ms, `settlePoll` is 5 ms, and `onEnginesChanged` counts into `changed`.

```dart
group('EngineController', () {
  test('a start shows «Avvio…» until the script answers, then its outcome', () async {
    final control = FakeEngineControl()..holds['start ds4'] = Completer();
    final c = controller(control: control);
    final started = c.start(LocalAiBackend.ds4);
    await pumpEventQueue();
    expect(c.state.activityOf(LocalAiBackend.ds4), EngineActivity.starting);
    control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
    expect((await started).message, 'DS4 avviato.');
    expect(c.state.activityOf(LocalAiBackend.ds4), isNull);
    expect(c.state.lastOf(LocalAiBackend.ds4)?.message, 'DS4 avviato.');
    expect(changed, 1);
  });
  test('a second stop of DS4 while one runs never reaches ds4ctl', () async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    final c = controller(control: control);
    final first = c.stop(LocalAiBackend.ds4);
    final second = await c.stop(LocalAiBackend.ds4);
    expect((second.ok, second.message), (false, 'DS4: c\'è già un\'azione in corso (Arresto…).'));
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await first;
    expect(control.calls, ['stop ds4']);
  });
  // Review focus 2.
  test('a stop that leaves DS4 saving its cache keeps «Arresto…»: a second stop never reaches ds4ctl', () async {
    final control = FakeEngineControl()..answers['stop ds4'] = (ok: false, message: 'ds4-server: ancora in chiusura dopo 60 s (scrive la cache); un altro stop lo chiude subito');
    final c = controller(control: control, processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}));
    final first = c.stop(LocalAiBackend.ds4);
    await pumpEventQueue();
    expect(c.state.activityOf(LocalAiBackend.ds4), EngineActivity.stopping);
    expect((await c.stop(LocalAiBackend.ds4)).message, 'DS4: c\'è già un\'azione in corso (Arresto…).');
    final outcome = await first;
    expect((outcome.ok, outcome.message), (false, 'DS4 non si è ancora fermato dopo un minuto: sta salvando la cache. Aspetta che esca: un secondo arresto la perderebbe.'));
    expect(control.calls, ['stop ds4']);
  });
  test('a stop whose script gave up, with DS4 gone during the wait: stopped', () async {
    final control = FakeEngineControl()..answers['stop ds4'] = (ok: false, message: 'ds4-server: ancora in chiusura dopo 60 s (scrive la cache); un altro stop lo chiude subito');
    final outcome = await controller(control: control, processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}, goneAfterScans: 2)).stop(LocalAiBackend.ds4);
    expect((outcome.ok, outcome.message), (true, 'DS4 fermato.'));
  });
  test('a restart waits for the process to go and the port to fall silent', () async {
    final control = FakeEngineControl();
    final processes = FakeEngineProcesses(running: {LocalAiBackend.llamacpp}, goneAfterScans: 3);
    var portAsked = 0;
    final probe = EngineProbe(getJson: (u) async => u.port == 8081 && ++portAsked < 3 ? <String, Object?>{'data': []} : null);
    final c = controller(control: control, processes: processes, probe: probe);
    final restart = c.restart(LocalAiBackend.llamacpp);
    await pumpEventQueue();
    expect(c.state.activityOf(LocalAiBackend.llamacpp), EngineActivity.restarting);
    expect((await restart).ok, isTrue);
    expect(control.calls, ['stop llamacpp', 'start llamacpp']);
    expect(processes.scans, greaterThanOrEqualTo(4));
    expect(portAsked, greaterThanOrEqualTo(3));
  });
  test('a restart whose wait runs out says so and never starts', () async {
    final control = FakeEngineControl();
    final c = controller(control: control, processes: FakeEngineProcesses(running: {LocalAiBackend.llamacpp}));
    final outcome = await c.restart(LocalAiBackend.llamacpp);
    expect((outcome.ok, outcome.message), (false, 'Qwen non si è fermato entro un minuto: non lo riavvio. Guarda il log.'));
    expect(control.calls, ['stop llamacpp']);
  });
  test('a restart ends at a stop that failed', () async {
    final control = FakeEngineControl()..answers['stop ds4'] = (ok: false, message: 'ds4ctl stop è uscito con codice 1.');
    final outcome = await controller(control: control).restart(LocalAiBackend.ds4);
    expect(outcome.message, 'ds4ctl stop è uscito con codice 1.');
    expect(control.calls, ['stop ds4']);
  });
  test('a restart of Qwen while DS4 holds the GPU is refused before Qwen stops', () async {
    final control = FakeEngineControl();
    final outcome = await controller(control: control, processes: FakeEngineProcesses(running: {LocalAiBackend.ds4})).restart(LocalAiBackend.llamacpp);
    expect(outcome.message, 'Qwen non parte: DS4 tiene la GPU, anche mentre si avvia o si ferma. Prima fermalo.');
    expect(control.calls, isEmpty);
  });
  test('Qwen does not start while DS4 holds the GPU, even with its port closed', () async {
    final control = FakeEngineControl();
    final c = controller(control: control, processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}));
    expect((await c.start(LocalAiBackend.llamacpp)).message, 'Qwen non parte: DS4 tiene la GPU, anche mentre si avvia o si ferma. Prima fermalo.');
    expect(control.calls, isEmpty);
  });
  test('DS4 does not start while Qwen is starting', () async {
    final control = FakeEngineControl()..holds['start llamacpp'] = Completer();
    final c = controller(control: control);
    unawaited(c.start(LocalAiBackend.llamacpp));
    await pumpEventQueue();
    expect((await c.start(LocalAiBackend.ds4)).message, 'DS4 non parte: Qwen tiene la GPU, anche mentre si avvia o si ferma. Prima fermalo.');
    expect(control.calls, ['start llamacpp']);
  });
  test('Ollama goes to its service; a closed password dialog is not an error', () async {
    final ollama = FakeOllamaServiceControl()..answer = const PackageActionResult(ok: false, cancelled: true, message: 'Autenticazione annullata: non ho fatto niente.');
    final c = controller(ollama: ollama);
    expect((await c.stop(LocalAiBackend.ollama)).cancelled, isTrue);
    await c.restart(LocalAiBackend.ollama);
    expect(ollama.verbs, ['stop', 'restart']);
  });
  test('Personalizzato is never started or stopped', () async {
    final control = FakeEngineControl();
    expect((await controller(control: control).start(LocalAiBackend.custom)).message, 'Personalizzato è un server che l\'app non avvia né ferma.');
    expect(control.calls, isEmpty);
  });
  test('«Ferma Qwen» of a GPU note is a stop of Qwen; an unload goes to the door', () async {
    final control = FakeEngineControl();
    final c = controller(control: control);
    await c.free(const GpuBlock(message: '', action: GpuFreeAction.stopQwen, actionLabel: 'Ferma Qwen'));
    await c.free(const GpuBlock(message: '', action: GpuFreeAction.unloadOllama, actionLabel: '', ollamaModel: 'qwen3:32b'));
    expect(control.calls, ['stop llamacpp', 'free unloadOllama qwen3:32b']);
  });
  test('the provider is wired to the overridable doors', () async {
    final control = FakeEngineControl();
    final container = ProviderContainer(overrides: engineControlOverrides(control: control));
    addTearDown(container.dispose);
    await container.read(engineControllerProvider.notifier).start(LocalAiBackend.ds4);
    expect(control.calls, ['start ds4']);
  });
  test('an action reads the engines again at once: their state and Ollama\'s models', () async {
    var probes = 0, inventories = 0;
    final container = ProviderContainer(overrides: [
      ...engineControlOverrides(),
      enginesLiveProvider.overrideWith((ref) async {
        probes++;
        return const EngineLive(up: {LocalAiBackend.ollama: true});
      }),
      ollamaInventoryProvider.overrideWith((ref) async {
        inventories++;
        return const <OllamaInstalledModel>[];
      }),
    ]);
    addTearDown(container.dispose);
    container.listen(enginesLiveProvider, (_, _) {});
    container.listen(ollamaInventoryProvider, (_, _) {});
    await container.read(enginesLiveProvider.future);
    await container.read(ollamaInventoryProvider.future);
    await container.read(engineControllerProvider.notifier).start(LocalAiBackend.ollama);
    await container.read(enginesLiveProvider.future);
    await container.read(ollamaInventoryProvider.future);
    expect((probes, inventories), (2, 2));
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/engine_controller_test.dart --plain-name 'EngineController'`
Expected: FAIL to compile: the controller is not defined yet («Undefined name 'EngineActivity'», «Type 'EngineController' not found»).

- [ ] **Step 3: Implement `EngineController`, its providers and the fakes**
  - `canControl`: DS4 and Qwen → `control.canControl(e)`; Ollama → true (the UI checks `ollamaUnitProvider`); Personalizzato → false.
  - One action per engine. While `activityOf(e) != null`, every action on `e` returns `EngineOutcome(ok: false, message: '${engineShortName(e)}: c\'è già un\'azione in corso (${activity.label}).')` and reaches no door. That refusal is returned, not stored in `last`, where the running action's outcome will land. The activity is set before the first `await` of an action, so two calls in one frame cannot both pass.
  - The GPU lane, checked with one `await processes.alive()`:
    - a start of DS4, and a restart of DS4 before it touches anything, are refused while Qwen's process lives or Qwen has an activity;
    - the same for Qwen with DS4;
    - a restart checks again before its own start;
    - the messages are the ones in Step 1, and a lane refusal is the action's outcome, stored in `last` like any other.
  - `stop(e)` for DS4 or Qwen keeps `stopping` for the whole run:
    1. `control.stop(e)`.
    2. Then, whatever the script said, wait while `(await processes.alive()).contains(e)`, polling every `settlePoll`, for at most `settleTimeout`. `ds4ctl stop` gives up after 60 s while DS4 still writes its KV cache, and `qwenctl stop` says «fermato» while llama-server lives.
    3. The outcome:
       - the process alive after the script and gone within the wait → `EngineOutcome(ok: true, message: '<short> fermato.')`;
       - the process still alive at the bound → DS4: «DS4 non si è ancora fermato dopo un minuto: sta salvando la cache. Aspetta che esca: un secondo arresto la perderebbe.»; Qwen: «Qwen non si è ancora fermato dopo un minuto. Guarda il log.»;
       - otherwise the script's own `ok` and message.
  - `restart(e)` for DS4 or Qwen keeps `restarting` for the whole run:
    1. The lane check.
    2. `control.stop(e)`. If it is not ok and the process is not alive, its message is the outcome.
    3. Wait. Every `settlePoll`, settled = the process is gone and `!await probe.answers(<preset base URL of e>)`, for at most `settleTimeout`. Past it, the outcome is «<short> non si è fermato entro un minuto: non lo riavvio. Guarda il log.» and nothing starts.
    4. The lane check again, then `control.start(e)`. The model is read at the start, as `EngineControl` already does.
  - Ollama: `start`, `stop` and `restart` call `ollama.start()`, `ollama.stop()` and `ollama.restart()`. Carry `cancelled` into the outcome. No process wait: the service is systemd's.
  - Personalizzato gets the refusal in Step 1.
  - `free`:
    - `stopQwen` → `stop(llamacpp)`, `stopDs4` → `stop(ds4)`;
    - `stopRizzo` and `unloadOllama` → `control.free(block)`, with no activity and nothing in `last`.
  - Every `state =` write is guarded by `mounted`. `onEnginesChanged` runs after each action that reached a door.
  - The provider builds the controller with `ref.watch` on `engineControlProvider`, `ollamaServiceControlProvider`, `engineProcessesProvider`, `engineProbeProvider` and `engineSettleTimingProvider`. Its `onEnginesChanged` invalidates `enginesLiveProvider`, `backendLiveStatusProvider`, `qwenLoadedModelProvider`, `ds4LoadedModelProvider` and `ollamaInventoryProvider`. Without the last one, «Modelli di Ollama» and Ollama's menu would wait up to 10 s for their own round after «Avvia Ollama».

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/providers/engine_controller.dart test/support/engine_control_fakes.dart test/features/settings/engine_controller_test.dart
git commit -m "feat(engines): one controller for starting, stopping and restarting" -m "An activity and a last outcome per engine, one action at a time (a second ds4ctl stop closes DS4 without saving its cache), a stop that holds its lock while the server process lives, DS4 and Qwen kept apart also by their processes and checked before a restart touches anything, and a restart that waits for the old server to go (≤ 60 s) before starting the new model. Fakes keep every test off ds4ctl, qwenctl, pkexec, systemctl and /proc." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 7: Lifecycle buttons and confirmations

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_confirm.dart`
- Create: `lib/features/settings/widgets/ai/engine_lifecycle_actions.dart`
- Create: `test/features/settings/widgets/ai/engine_test_harness.dart`
- Test: `test/features/settings/widgets/ai/engine_lifecycle_actions_test.dart`

**Interfaces:**
- Consumes: `engineControllerProvider`, `EngineActivity`, `EngineOutcome`, `engineControlOverrides` and the fakes (Task 6); `engineRunningWorkProvider` and `allRunningWorkProvider` (Task 5); `ollamaUnitProvider` (Task 3); `enginesLiveProvider`; `engineShortName`; `imagesFakes` (`test/features/settings/images_fakes.dart:331`).
- Produces:
  - `Future<bool> confirmEngineAction(BuildContext context, {required String title, String? lead, List<RunningWorkItem> work = const [], required String confirmLabel, String? note})`. It shows an `AlertDialog`: the title, then a content of the lead, a line '• <label> — <state>' per item, and the note, each present one on its own line. The actions are «Annulla» and the confirm label; it returns true only on the confirm label.
  - `class EngineLifecycleActions extends ConsumerWidget { const EngineLifecycleActions({super.key, required this.engine, this.inUse = false}); }`, with keys `ValueKey('engine.<name>.start')`, `.stop`, `.restart` and `.busy`.
  - `class EngineOutcomeLine extends ConsumerWidget { const EngineOutcomeLine({super.key, required this.engine}); }`, key `ValueKey('engine.<name>.outcome')`.
  - Harness `Future<ProviderContainer> pumpEnginePart(WidgetTester t, Widget child, {…})`, for this task and Tasks 8 and 13-18. Its named parameters:
    - `ExtendedAppSettings settings = const ExtendedAppSettings()`
    - `EngineLive live = const EngineLive(up: {LocalAiBackend.ollama: false, LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: false})`, and `EngineLive Function()? liveNow`, read at each round instead of `live` when given (a test flips it, then invalidates `enginesLiveProvider`)
    - `FakeEngineControl? control`, `FakeOllamaServiceControl? ollama`, `FakeEngineProcesses? processes`, `EngineProbe? probe`
    - `OllamaUnit? unit = OllamaUnit.present` (null: never answered)
    - `Map<LocalAiBackend, List<RunningWorkItem>> work = const {}`, `List<RunningWorkItem> allWork = const []`
    - `List<OllamaInstalledModel>? ollamaModels = const []`
    - `List<Ds4DiskModel> ds4Disk = const []`, `({String id, String? name})? ds4Loaded`, `String? qwenLoaded`, `Ds4BinaryInfo? ds4Binary` (default: running, not replaced), `List<String> ds4Errors = const []`
    - `bool scripts = true`: false makes ds4ctl and qwenctl absent, in the services and in the default `FakeEngineControl` (`controllable` false)
    - `Future<List<OllamaModel>> Function(String url)? serverModels` (default: the server lists nothing)
    - `List<OllamaModelInfo> recommended = const []`, `List<OllamaModelInfo> allRated = const []`, `OllamaPullClient? pullClient`, `int diskFree = 1870 * gib`
    - `List<Override> extra = const []`, `Size size = const Size(1280, 1600)`, `bool dark = true`
  - What the harness overrides:
    - `extendedSettingsProvider` (`SeededSettings`), `enginesLiveProvider` (`liveNow?.call() ?? live`), `enginesLiveRefreshProvider` (null)
    - `...engineControlOverrides(control: control ?? (FakeEngineControl()..controllable = scripts), probe: probe, ollama: ollama, processes: processes, unit: unit)`
    - `engineRunningWorkProvider` (`(e) => work[e] ?? const []`), `allRunningWorkProvider` (`() => allWork`)
    - `ollamaAdminProvider` (`fakeOllamaAdmin(models: ollamaModels)`), `ollamaInventoryRefreshProvider` (null)
    - `ds4ControlServiceProvider` and `localServerControlProvider`: a no-process runner, home '/home/tester', `pathExists` true for `/ds4ctl` and `/qwenctl` when `scripts`
    - `ds4DiskModelsProvider`, `ds4LoadedModelProvider`, `qwenLoadedModelProvider`, `ds4BuildArchsProvider` (null)
    - `ds4BinaryInfoProvider` (`ds4Binary`), `ds4RecentErrorsProvider` (`ds4Errors`)
    - `ollamaAvailableModelsProvider` (`serverModels`), `recommendedModelsProvider` (`recommended`), `allRatedModelsProvider` (`allRated`)
    - `...imagesFakes(pullClient: pullClient, diskFree: diskFree)`: the pulls, the free disk and the machine that a download checks
  - The harness builds its own `ProviderContainer` (disposed by `addTearDown`) and pumps `UncontrolledProviderScope(container:)` > `MaterialApp` (the app's dark or light theme) > `Scaffold` > `SingleChildScrollView` > `Padding(24)` > child, then two `pump`s. It returns the container. A test may pump `UncontrolledProviderScope(container: c, child: …)` itself, to close the page and open it again in the same container.
  - Vary through the named parameters, never through `extra` for a provider the harness overrides: Riverpod asserts on a provider overridden twice. A provider it leaves alone (`ollamaInventoryProvider`, `ollamaServiceFactoryProvider`, `localAiInstallerProvider`) may come through `extra`.

- [ ] **Step 1: Write the failing test**

```dart
group('EngineLifecycleActions', () {
  testWidgets('DS4 up: «Ferma DS4» and «Riavvia DS4», neither primary; down: «Avvia DS4», primary only when in use', (t) async {
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}));
    expect(find.text('Ferma DS4'), findsOneWidget);
    expect(find.text('Riavvia DS4'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4, inUse: true));
    expect(find.widgetWithText(FilledButton, 'Avvia DS4'), findsOneWidget);
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4));
    expect(find.text('Avvia DS4'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });
  testWidgets('Ferma with work only on another engine stops DS4 at once', (t) async {
    final control = FakeEngineControl();
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control, work: {LocalAiBackend.llamacpp: const [RunningWorkItem(label: 'Ricerca', state: 'in corso')]});
    await t.tap(find.text('Ferma DS4'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(control.calls, ['stop ds4']);
  });
  testWidgets('work on DS4: «Fermare DS4?» with the list; Annulla stops nothing', (t) async {
    final control = FakeEngineControl();
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control, work: {LocalAiBackend.ds4: const [RunningWorkItem(label: 'Risposta della chat', state: 'in corso')]});
    await t.tap(find.text('Ferma DS4'));
    await t.pumpAndSettle();
    expect(find.text('Fermare DS4?'), findsOneWidget);
    expect(find.textContaining('Fermare DS4 interrompe il lavoro in corso:\n• Risposta della chat — in corso'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(control.calls, isEmpty);
  });
  testWidgets('Ollama always asks before Ferma and Riavvia, and says the password comes next', (t) async {
    final ollama = FakeOllamaServiceControl();
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ollama), live: const EngineLive(up: {LocalAiBackend.ollama: true}), ollama: ollama);
    await t.tap(find.text('Ferma Ollama'));
    await t.pumpAndSettle();
    expect(find.text('Fermare Ollama?'), findsOneWidget);
    expect(find.textContaining('Poi il sistema chiede la password di amministratore.'), findsOneWidget);
    await t.tap(find.text('Ferma'));
    await t.pumpAndSettle();
    await t.tap(find.text('Riavvia Ollama'));
    await t.pumpAndSettle();
    expect(find.text('Riavviare Ollama?'), findsOneWidget);
    expect(find.textContaining('Per qualche secondo Ollama non risponde.'), findsOneWidget);
    await t.tap(find.text('Riavvia'));
    await t.pumpAndSettle();
    expect(ollama.verbs, ['stop', 'restart']);
  });
  testWidgets('«Ferma Ollama» without work says what stopping costs it: in use, as the reserve, or neither', (t) async {
    const inUse = 'Fermare Ollama ferma la chat finché non lo riavvii.';
    const reserve = 'Ollama fa da riserva agli altri motori: fermo, se il motore in uso non risponde la chat resta senza risposta.';
    for (final (preset, failover, lead) in [('ollama', true, inUse), ('ds4', true, reserve), ('ds4', false, null)]) {
      await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ollama), settings: ExtendedAppSettings(aiBackendPreset: preset, aiFailoverEnabled: failover), live: const EngineLive(up: {LocalAiBackend.ollama: true}));
      await t.tap(find.text('Ferma Ollama'));
      await t.pumpAndSettle();
      for (final sentence in [inUse, reserve]) {
        expect(find.textContaining(sentence), sentence == lead ? findsOneWidget : findsNothing, reason: '$preset, failover $failover');
      }
      expect(find.textContaining('Poi il sistema chiede la password di amministratore.'), findsOneWidget);
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
    }
  });
  testWidgets('a pull of an Ollama model is work: «Fermare Ollama?» names it', (t) async {
    await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ollama), live: const EngineLive(up: {LocalAiBackend.ollama: true}), work: {LocalAiBackend.ollama: const [RunningWorkItem(label: 'Scaricamento di qwen3:32b', state: 'in corso')]});
    await t.tap(find.text('Ferma Ollama'));
    await t.pumpAndSettle();
    expect(find.textContaining('Fermare Ollama interrompe il lavoro in corso:\n• Scaricamento di qwen3:32b — in corso'), findsOneWidget);
  });
  testWidgets('while the controller works, one busy button: a DS4 already answering mid-start stays «Avvio…»', (t) async {
    final control = FakeEngineControl()..holds['start ds4'] = Completer();
    final c = await pumpEnginePart(t, const EngineLifecycleActions(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control);
    unawaited(c.read(engineControllerProvider.notifier).start(LocalAiBackend.ds4));
    await t.pump();
    expect(find.byKey(const ValueKey('engine.ds4.busy')), findsOneWidget);
    expect(find.text('Avvio…'), findsOneWidget);
    expect(find.text('Ferma DS4'), findsNothing);
    control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
    await t.pump();
  });
  testWidgets('no buttons for Ollama without its unit, or for Personalizzato', (t) async {
    await pumpEnginePart(t, const Column(children: [EngineLifecycleActions(engine: LocalAiBackend.ollama), EngineLifecycleActions(engine: LocalAiBackend.custom)]), unit: OllamaUnit.missing);
    expect(find.byType(SettingsAction), findsNothing);
  });
  testWidgets('the last outcome: grey when it worked or was cancelled, red when it failed', (t) async {
    final ollama = FakeOllamaServiceControl()..answer = const PackageActionResult(ok: false, cancelled: true, message: 'Autenticazione annullata: non ho fatto niente.');
    final c = await pumpEnginePart(t, const EngineOutcomeLine(engine: LocalAiBackend.ollama), ollama: ollama);
    final controller = c.read(engineControllerProvider.notifier);
    Color? ink() => t.widget<SelectableText>(find.byKey(const ValueKey('engine.ollama.outcome'))).style?.color;
    await controller.stop(LocalAiBackend.ollama);
    await t.pump();
    expect(ink(), Colors.white.withValues(alpha: 0.6));
    ollama.answer = const PackageActionResult(ok: false, message: 'Non sono riuscito a fermare Ollama (codice 1).');
    await controller.stop(LocalAiBackend.ollama);
    await t.pump();
    expect(ink(), SettingsText.errorColor);
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_lifecycle_actions_test.dart --plain-name 'EngineLifecycleActions'`
Expected: FAIL to compile: the harness file and `EngineLifecycleActions` do not exist yet.

- [ ] **Step 3: Implement the buttons, the outcome line, the confirmation and the harness**
  - The buttons show only when `controller.canControl(engine)` is true and, for Ollama, `ollamaUnitProvider` is `present`. Never for Personalizzato.
  - While `activityOf(engine) != null`: a single `SettingsAction(key: .busy, label: activity.label, busy: true)`.
  - Engine up (`enginesLive.isUp`): «Ferma <short>» (secondary, `AppIcons.stop`) and «Riavvia <short>» (secondary, `AppIcons.refresh`).
  - Engine down: «Avvia <short>» (`AppIcons.play`), primary when `inUse`, secondary otherwise.
  - DS4 and Qwen ask only when `engineRunningWorkProvider(engine)` is not empty:
    - title «Fermare <short>?» / «Riavviare <short>?»;
    - lead «Fermare <short> interrompe il lavoro in corso:» / «Riavviare <short> interrompe il lavoro in corso:», with the work;
    - confirm «Ferma» / «Riavvia».
  - Ollama always asks: title «Fermare Ollama?» / «Riavviare Ollama?», note «Poi il sistema chiede la password di amministratore.», and a lead chosen like this:
    - with work, the lead above, with the work;
    - Riavvia without work: «Per qualche secondo Ollama non risponde.»;
    - Ferma without work, Ollama in use (`LocalAiPresets.parse(aiBackendPreset) == ollama`): «Fermare Ollama ferma la chat finché non lo riavvii.»;
    - Ferma without work, Ollama the reserve (`aiFailoverEnabled` and `LocalAiPresets.backendForUrl(aiTarget.fallbackBaseUrl ?? '') == ollama`): «Ollama fa da riserva agli altri motori: fermo, se il motore in uso non risponde la chat resta senza risposta.»;
    - Ferma without work, neither: no lead, only the note.
  - Avvia never asks.
  - `EngineOutcomeLine` shows `lastOf(engine)` as a `SelectableText` (12 px, height 1.4): white at 60 % when it worked or was cancelled, `SettingsText.errorColor` when it failed; nothing when there is no outcome.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_confirm.dart lib/features/settings/widgets/ai/engine_lifecycle_actions.dart test/features/settings/widgets/ai/engine_test_harness.dart test/features/settings/widgets/ai/engine_lifecycle_actions_test.dart
git commit -m "feat(settings): start, stop and restart buttons on the engine controller" -m "One widget for every engine's Avvia / Ferma / Riavvia, asking first only when that engine has work; Ollama always asks, since the password dialog follows, and says what stopping it costs in its role (engine in use, reserve, or neither). The controller's activity and last outcome show beside them." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 8: Model menus and the engine card through the controller

**Files:**
- Modify: `lib/features/settings/widgets/ai/ds4_model_dropdown.dart` (ctor :38, `_pick` :161, `_toggle` :227, build :233)
- Modify: `lib/features/settings/widgets/ai/qwen_model_dropdown.dart` (ctor :33, `_pick` :111, `_restart` :158, `_toggle` :189, build :195)
- Modify: `lib/features/settings/providers/engines_live_provider.dart` (`qwenLoadedModelProvider`)
- Modify: `lib/features/settings/providers/local_server_providers.dart` (remove `qwenRunningWorkProvider`, `ds4RunningWorkProvider` and `qwenControlActivityProvider`)
- Modify: `lib/features/settings/widgets/ai/local_server_controls.dart` (remove the Qwen hold and `qwenModel`)
- Modify: `lib/features/settings/widgets/ai/runtime_hero_card.dart` (remove `_Lifecycle`, `_start`, `_stop`, `_restartDs4`, `_ds4Controls`)
- Test:
  - `test/features/settings/widgets/ai/ds4_model_dropdown_test.dart`, `qwen_model_dropdown_test.dart`
  - `local_server_controls_test.dart`, `runtime_hero_card_test.dart`
  - `test/features/settings/engines_live_provider_test.dart`
  - `test/features/settings/settings_light_theme_contrast_test.dart` (Qwen menu case :1315)

**Interfaces:**
- Consumes: Tasks 5-7, and `pumpEnginePart`.
- Produces:
  - `const Ds4ModelDropdown({super.key})` and `const QwenModelDropdown({super.key})`. Each reads its own engine's `enginesLiveProvider.isUp` for «online» and `engineControllerProvider` for its activity.
  - A pick is saved, then it restarts the engine through `controller.restart(engine)` only when that engine is up and holds another model; otherwise nothing restarts. Today's guard, kept:
    - DS4: up and `ds4LoadedModelProvider` answered, and the pick's `Ds4Model.serverId` differs from the loaded id, or the pick is a file outside the catalog (`ds4_model_dropdown.dart:165-168`);
    - Qwen: up, `qwenLoadedModelProvider` answered, and `QwenModel.fromModelPath(loaded)` differs from the pick (`qwen_model_dropdown.dart:112-114`).
  - `LocalServerControls({required server, required isOnline, required onChanged, device, startWeight})`, now used for Rizzo only.
  - `qwenLoadedModelProvider` waits on `enginesLiveProvider.select(isUp(llamacpp))`.

- [ ] **Step 1: Write the failing tests**

```dart
// ds4_model_dropdown_test.dart: its _pump gives way to pumpEnginePart; fixtures _flash and _glm as today
group('through the controller', () {
  final disk = [Ds4DiskModel(file: _flash, bytes: 87 * 1000000000), Ds4DiskModel(file: _glm, bytes: 87 * 1000000000)];
  // Picks _glm. A busy spinner never settles: two pumps, not pumpAndSettle, after the pick.
  Future<ProviderContainer> pickGlm(WidgetTester t, {required bool up, String holds = 'deepseek-v4-flash', required FakeEngineControl control, Map<LocalAiBackend, List<RunningWorkItem>> work = const {}}) async {
    final c = await pumpEnginePart(t, const Ds4ModelDropdown(), live: EngineLive(up: {LocalAiBackend.ds4: up}), control: control, ds4Disk: disk, ds4Loaded: up ? (id: holds, name: null) : null, work: work);
    await t.tap(find.byKey(const ValueKey('ds4-model.trigger')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ds4-model.item.disk.$_glm')));
    await t.pump();
    await t.pump();
    return c;
  }
  testWidgets('another GGUF picked with DS4 up: saved, then DS4 restarts through the controller', (t) async {
    final control = FakeEngineControl();
    final c = await pickGlm(t, up: true, control: control);
    expect(c.read(extendedSettingsProvider).ds4Model, _glm);
    expect(control.calls, ['stop ds4', 'start ds4']);
  });
  testWidgets('DS4 off: picking saves the choice, nothing restarts', (t) async {
    final control = FakeEngineControl();
    final c = await pickGlm(t, up: false, control: control);
    expect(c.read(extendedSettingsProvider).ds4Model, _glm);
    expect(control.calls, isEmpty);
  });
  testWidgets('picking the model DS4 already holds restarts nothing', (t) async {
    final control = FakeEngineControl();
    await pickGlm(t, up: true, holds: Ds4Model.fromFile(_glm)!.serverId, control: control);
    expect(control.calls, isEmpty);
  });
  testWidgets('it asks only when DS4 itself has work', (t) async {
    final control = FakeEngineControl();
    await pickGlm(t, up: true, control: control, work: {LocalAiBackend.llamacpp: const [RunningWorkItem(label: 'Ricerca', state: 'in corso')]});
    expect(find.byType(AlertDialog), findsNothing);
    expect(control.calls, ['stop ds4', 'start ds4']);
  });
  testWidgets('work on DS4: «Riavviare DS4?» names it, and Annulla changes nothing', (t) async {
    final control = FakeEngineControl();
    final c = await pickGlm(t, up: true, control: control, work: {LocalAiBackend.ds4: const [RunningWorkItem(label: 'Risposta della chat', state: 'in corso')]});
    expect(find.text('Riavviare DS4?'), findsOneWidget);
    expect(find.textContaining('Riavviare DS4 interrompe il lavoro in corso:\n• Risposta della chat — in corso'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(c.read(extendedSettingsProvider).ds4Model, '');
    expect(control.calls, isEmpty);
  });
  testWidgets('the menu stays shut while the controller holds DS4', (t) async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    final c = await pumpEnginePart(t, const Ds4ModelDropdown(), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control, ds4Disk: disk);
    unawaited(c.read(engineControllerProvider.notifier).stop(LocalAiBackend.ds4));
    await t.pump();
    expect(find.text('Arresto…'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ds4-model.trigger')));
    await t.pump();
    expect(find.byKey(const ValueKey('ds4-model.item.disk.$_glm')), findsNothing);
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await t.pump();
  });
});
// qwen_model_dropdown_test.dart: its _pump gives way to pumpEnginePart
group('through the controller', () {
  const normaleLoaded = '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf';
  Future<ProviderContainer> pick(WidgetTester t, String name, {required bool up, required FakeEngineControl control, Map<LocalAiBackend, List<RunningWorkItem>> work = const {}}) async {
    final c = await pumpEnginePart(t, const QwenModelDropdown(), live: EngineLive(up: {LocalAiBackend.llamacpp: up}), control: control, qwenLoaded: up ? normaleLoaded : null, work: work);
    await t.tap(find.byKey(const ValueKey('qwen-model.trigger')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('qwen-model.item.$name')));
    await t.pump();
    await t.pump();
    return c;
  }
  testWidgets('another GGUF picked with Qwen up: qwenModel is saved before qwenctl starts', (t) async {
    final control = FakeEngineControl()..holds['start llamacpp'] = Completer();
    final c = await pick(t, 'abliterated', up: true, control: control);
    expect(control.calls, ['stop llamacpp', 'start llamacpp']);
    expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
    control.holds['start llamacpp']!.complete((ok: true, message: 'Qwen avviato.'));
    await t.pump();
  });
  testWidgets('Qwen off: picking saves the choice and runs nothing', (t) async {
    final control = FakeEngineControl();
    final c = await pick(t, 'abliterated', up: false, control: control);
    expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
    expect(control.calls, isEmpty);
  });
  testWidgets('Qwen up with the same GGUF: picking does nothing', (t) async {
    final control = FakeEngineControl();
    await pick(t, 'normale', up: true, control: control);
    expect(control.calls, isEmpty);
  });
  testWidgets('it asks only when Qwen itself has work, and names it', (t) async {
    final control = FakeEngineControl();
    await pick(t, 'abliterated', up: true, control: control, work: {LocalAiBackend.ds4: const [RunningWorkItem(label: 'Ricerca', state: 'in corso')]});
    expect(find.byType(AlertDialog), findsNothing);
    await pick(t, 'abliterated', up: true, control: FakeEngineControl(), work: {LocalAiBackend.llamacpp: const [RunningWorkItem(label: 'Compito della chat', state: 'in corso')]});
    expect(find.text('Riavviare Qwen?'), findsOneWidget);
    expect(find.textContaining('• Compito della chat — in corso'), findsOneWidget);
  });
  testWidgets('the menu stays shut while the controller holds Qwen', (t) async {
    final control = FakeEngineControl()..holds['start llamacpp'] = Completer();
    final c = await pumpEnginePart(t, const QwenModelDropdown(), control: control);
    unawaited(c.read(engineControllerProvider.notifier).start(LocalAiBackend.llamacpp));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('qwen-model.trigger')));
    await t.pump();
    expect(find.byKey(const ValueKey('qwen-model.item.abliterated')), findsNothing);
    control.holds['start llamacpp']!.complete((ok: true, message: 'Qwen avviato.'));
    await t.pump();
  });
});
// engines_live_provider_test.dart
test('qwenLoadedModelProvider reads Qwen while Qwen is up, whatever engine is in use', () async {
  final container = ProviderContainer(overrides: [
    extendedSettingsProvider.overrideWith((ref) => SeededSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4'))),
    enginesLiveProvider.overrideWith((ref) async => const EngineLive(up: {LocalAiBackend.llamacpp: true})),
    engineProbeProvider.overrideWithValue(EngineProbe(getJson: (u) async => u.path == '/props' ? <String, Object?>{'model_path': '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf'} : null)),
  ]);
  addTearDown(container.dispose);
  container.listen(qwenLoadedModelProvider, (_, _) {});
  await container.read(enginesLiveProvider.future);
  expect(await container.read(qwenLoadedModelProvider.future), '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf');
});
```

- [ ] **Step 2: Run them**

Run: `flutter test test/features/settings/widgets/ai/ds4_model_dropdown_test.dart --plain-name 'through the controller'`
Expected: FAIL to compile, «Required named parameter 'isOnline' must be provided.» (the menus still take `isOnline`, `activity` and `onRestart`).

- [ ] **Step 3: Route the menus and the card through the controller**
  - Menus:
    - The guard of Interfaces decides whether a pick restarts. A restart is confirmed when `ref.read(engineRunningWorkProvider)(engine)` is not empty, through `confirmEngineAction(title: 'Riavviare DS4?', lead: 'Riavviare DS4 interrompe il lavoro in corso:', work: work, confirmLabel: 'Riavvia')` (Qwen likewise). «Annulla» saves nothing.
    - The «model answering» branch on `inferenceActivity.value.busy` goes: the rule already counts an open call on the engine.
    - Each menu is blocked while `activityOf(engine) != null`, and its trigger shows `activity.label`.
    - A menu keeps its in-progress line for its own restart. The copy stays as today: «Riavvio di DS4 con <titolo>… può volerci qualche minuto: legge il modello dal disco.» and «Riavvio di Qwen con <titolo>… può volerci un minuto.»
    - After a failed restart it says «La scelta resta salvata: DS4 la carica al prossimo avvio.» (or «… Qwen …»).
    - The outcome itself belongs to `EngineOutcomeLine`.
  - `qwenLoadedModelProvider`: `if (!isUp(llamacpp)) return null`, as `qwenHeldModelProvider` already does.
  - `RuntimeHeroCard` (an interim step until Task 19):
    - DS4 → `Ds4ModelDropdown()` + `EngineLifecycleActions(engine: LocalAiBackend.ds4, inUse: true)` + `EngineOutcomeLine`;
    - Qwen → `QwenModelDropdown()` + the same pair for llamacpp, or the text «Script qwenctl non trovato in ~/ai/scripts.» without qwenctl;
    - `_statusPill` shows the controller's activity first.
  - `LocalServerControls` loses `qwenModel` and the hold.
  - Tests:
    - The existing cases of `ds4_model_dropdown_test.dart` and `qwen_model_dropdown_test.dart` pump through `pumpEnginePart` (their `isOnline:` becomes `live:`, their loaded model `ds4Loaded:` / `qwenLoaded:`).
    - These existing cases become the ones in Step 1: the restart guards (DS4 :251 and :274, Qwen :282 and :346), the restarts (DS4 :260, Qwen :301), the work dialogs (DS4 :288, Qwen :478), and the shut menus (DS4 :365, Qwen :414).
    - The failed restarts (DS4 :316, Qwen :385) keep their sentence «La scelta resta salvata: … la carica al prossimo avvio.», with the failure set through `control.answers['start ds4']` / `['start llamacpp']`.
    - Qwen's «model answering» case (:354) goes: Task 5's rule counts an open call on the engine.
    - `local_server_controls_test.dart` moves to `LocalServer.rizzo` and drops «Avvia Qwen» carries the chosen GGUF, which `local_server_control_test.dart` covers.
    - In `runtime_hero_card_test.dart`, the hero's own lifecycle cases go; Tasks 7 and 8 own them now:
      - 'ds4 offline shows Start and the failover note' (its note: Task 17's table), 'ds4 online shows Stop instead of Start', 'DS4 spento: avviarlo è l\'azione principale' and 'DS4 acceso: «Ferma» c\'è ma non grida…' → Task 7's first test;
      - 'scelto un altro motore durante l\'avvio di DS4, lo stato dell\'avvio resta a DS4' and 'DS4 che risponde a metà avvio: il pulsante resta «Avvio…»…' → Task 7's busy test (the activity is per engine);
      - 'l\'avvio di DS4 fallito: il messaggio è rosso' and 'l\'avvio di DS4 riuscito: il messaggio resta chiaro' → Task 7's outcome test;
      - 'while the menu restarts Qwen, «Ferma Qwen» waits', 'while «Avvia Qwen» starts, the GGUF menu does not open' and 'another model picked with DS4 running: the card stops DS4 and starts it with the pick' → this task's menu tests.
    - `runtime_hero_card_test.dart`'s `_pumpCard` gains `...engineControlOverrides()` and overrides `engineRunningWorkProvider` instead of `qwenRunningWorkProvider`.
    - The contrast test's Qwen menu case pumps `QwenModelDropdown()` with `enginesLiveProvider` up for Qwen. It only opens the menu, so it needs no controller fakes.

- [ ] **Step 4: Run them**

Run: `dart format lib test tool`, then `flutter test test/features/settings/widgets/ai test/features/settings/engines_live_provider_test.dart test/features/settings/settings_light_theme_contrast_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/ds4_model_dropdown.dart lib/features/settings/widgets/ai/qwen_model_dropdown.dart lib/features/settings/providers/engines_live_provider.dart lib/features/settings/providers/local_server_providers.dart lib/features/settings/widgets/ai/local_server_controls.dart lib/features/settings/widgets/ai/runtime_hero_card.dart test/features/settings
git status --short   # only this task's files staged
git commit -m "feat(settings): model menus and the engine card restart through the controller" -m "A GGUF pick restarts DS4 or Qwen with the controller's wait and lock, only when that engine is up and holds another model, and asks only when that engine has work; qwenLoadedModelProvider follows Qwen's own state, not the engine in use. The card's private DS4 lifecycle and qwenControlActivityProvider are gone." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 9: GPU notes, the reserve, the GPU page and the welcome through the controller

**Files:**
- Modify: `lib/features/settings/widgets/ai/gpu_block_note.dart` (`_free` :97)
- Modify: `lib/features/settings/widgets/ai/routing_section.dart` (`_serverBusy` :59, the reserve's button :236-245, `_startStop` :495-512; Task 2 edited :591)
- Modify: `lib/features/dashboard/widgets/machine/machine_actions.dart:220-286` (`freeGpuActions`)
- Modify: `lib/features/onboarding/widgets/brain_step.dart:29-66`
- Test:
  - `test/features/settings/widgets/ai/gpu_block_note_test.dart`, `routing_section_test.dart`, `engine_picker_test.dart` (its `_FakeControl` cases move to `engineControlOverrides`)
  - `test/features/dashboard/machine/machine_actions_test.dart`, `test/features/dashboard/gpu_detail_screen_test.dart`
  - `test/features/onboarding/brain_step_test.dart`

**Interfaces:**
- Consumes: Tasks 5-7.
- Produces:
  - `GpuBlockNote.onResult` keeps its type, `ValueChanged<({bool ok, String message})>?`: `_free` hands on `(ok: outcome.ok, message: outcome.message)` from the controller's `EngineOutcome`. So `engine_picker.dart`, `recipe_rows.dart` (`_freed` :59, :397) and `reader_suggestions.dart` (`_freed` :75, :366) compile unchanged. A GPU note never meets the password dialog, so it has no `cancelled` to carry.
  - `engineControlProvider`'s `start`, `stop` and `free` are now reached only through `engineControllerProvider`.
  - The harnesses:
    - `gpu_block_note_test.dart`'s `_pump` gains `work` (→ `engineRunningWorkProvider`), spreads `engineControlOverrides(control:)` and returns the `FakeEngineControl`; `_FakeControl` goes; `onResult` is logged as before;
    - `routing_section_test.dart`'s `_pump` gains `FakeEngineControl? control` and `work`; its own `engineProbeProvider` override moves into `engineControlOverrides(control:, probe:)`;
    - `machine_actions_test.dart`'s `pump` spreads `engineControlOverrides(control: control)` with `control` a `FakeEngineControl`: `stopped` and `freed` become `calls`, and «Fermato.» becomes the fake's «Fatto.»;
    - `gpu_detail_screen_test.dart` spreads `...engineMachineFakes()`, so its page reaches no `/proc` and no pkexec; its own `engineProbeProvider` override stays, and so does its `engineControlProvider`, built from it;
    - `brain_step_test.dart`'s `pump` gains `FakeEngineControl? control` and spreads `engineControlOverrides(control:)`; its `ds4ControlServiceProvider` override stays (availability).

- [ ] **Step 1: Write the failing tests**

```dart
// gpu_block_note_test.dart
const _qwen = GpuBlock(message: 'Qwen tiene 24,2 GB della GPU: DS4 non ci starebbe.', action: GpuFreeAction.stopQwen, actionLabel: 'Ferma Qwen');
const _rizzo = GpuBlock(message: 'Rizzo Flow è sulla GPU: DS4 non ci starebbe.', action: GpuFreeAction.stopRizzo, actionLabel: 'Ferma Rizzo Flow');

testWidgets('«Ferma DS4» with no work on DS4 stops it at once and reports', (t) async {
  final events = <String>[];
  final control = await _pump(t, block: _ds4, events: events);
  await t.tap(find.text('Ferma DS4'));
  await t.pumpAndSettle();
  expect(find.byType(AlertDialog), findsNothing);
  expect(control.calls, ['stop ds4']);
  expect(events, ['start', 'result:true Fatto.']);
});
testWidgets('«Ferma Qwen» with work on Qwen asks first and names it; Annulla stops nothing', (t) async {
  final control = await _pump(t, block: _qwen, work: {LocalAiBackend.llamacpp: const [RunningWorkItem(label: 'Compito della chat', state: 'in corso')]});
  await t.tap(find.text('Ferma Qwen'));
  await t.pumpAndSettle();
  expect(find.text('Fermare Qwen?'), findsOneWidget);
  expect(find.textContaining('Fermare Qwen interrompe il lavoro in corso:\n• Compito della chat — in corso'), findsOneWidget);
  await t.tap(find.text('Annulla'));
  await t.pumpAndSettle();
  expect(control.calls, isEmpty);
});
testWidgets('«Ferma Rizzo Flow» always asks, as before', (t) async {
  final control = await _pump(t, block: _rizzo);
  await t.tap(find.text('Ferma Rizzo Flow'));
  await t.pumpAndSettle();
  expect(find.text('Fermare Rizzo Flow?'), findsOneWidget);
  expect(find.text('Le risposte e i compiti che stanno usando Rizzo Flow si interrompono.'), findsOneWidget);
  await t.tap(find.text('Ferma'));
  await t.pumpAndSettle();
  expect(control.calls, ['free stopRizzo']);
});
// 'Togli X da Ollama unloads without asking' keeps its name and expects control.calls == ['free unloadOllama gemma4:12b'].

// routing_section_test.dart
testWidgets('the reserve\'s «Avvia DS4» goes through the controller and shows «Avvio…»', (t) async {
  final control = FakeEngineControl()..holds['start ds4'] = Completer();
  await _pump(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', aiFallbackBackend: 'ds4'), live: const EngineLive(up: {LocalAiBackend.ollama: true, LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: false}), control: control);
  await t.tap(find.text('Avvia DS4'));
  await t.pump();
  expect(find.text('Avvio…'), findsOneWidget);
  control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
  await t.pumpAndSettle();
  expect(control.calls, ['start ds4']);
  expect(find.text('DS4 avviato.'), findsOneWidget);
});
testWidgets('the reserve\'s «Ferma DS4» with work on DS4 asks first', (t) async {
  final control = FakeEngineControl();
  await _pump(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', aiFallbackBackend: 'ds4'), live: const EngineLive(up: {LocalAiBackend.ollama: true, LocalAiBackend.ds4: true, LocalAiBackend.llamacpp: false}), control: control, work: {LocalAiBackend.ds4: const [RunningWorkItem(label: 'Ricerca', state: 'in corso')]});
  await t.tap(find.text('Ferma DS4'));
  await t.pumpAndSettle();
  expect(find.text('Fermare DS4?'), findsOneWidget);
  await t.tap(find.text('Annulla'));
  await t.pumpAndSettle();
  expect(control.calls, isEmpty);
});

// machine_actions_test.dart
group('through the controller', () {
  testWidgets('«Ferma Qwen» of the GPU page goes through the controller', (t) async {
    await pump(t, MachineActionsBar(part: MachinePart.gpu, extra: freeGpuActions(const EngineLive(up: {LocalAiBackend.llamacpp: true}), qwenModel: QwenModel.normale)));
    await t.tap(find.text('Ferma Qwen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ferma'));
    await t.pumpAndSettle();
    expect(control.calls, ['stop llamacpp']);
    expect(find.text('Fatto.'), findsOneWidget);
  });
  // Review focus 2.
  testWidgets('«Ferma DS4» on the GPU page while the card restarts DS4: refused, ds4ctl sees one stop', (t) async {
    control.holds['stop ds4'] = Completer();
    final container = await pump(t, MachineActionsBar(part: MachinePart.gpu, extra: freeGpuActions(const EngineLive(up: {LocalAiBackend.ds4: true}), qwenModel: QwenModel.normale)));
    unawaited(container.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4));
    await t.pump();
    await t.tap(find.text('Ferma DS4'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ferma'));
    await t.pumpAndSettle();
    expect(find.text('DS4: c\'è già un\'azione in corso (Riavvio…).'), findsOneWidget);
    expect(control.calls.where((c) => c == 'stop ds4'), hasLength(1));
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await t.pumpAndSettle();
  });
});

// brain_step_test.dart
testWidgets('«Avvia ds4» goes through the controller, and hides while DS4 starts', (t) async {
  final control = FakeEngineControl()..holds['start ds4'] = Completer();
  await pump(t, probe: (primary: false, fallback: null), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'), ds4Present: true, control: control);
  await t.tap(find.text('Avvia ds4'));
  await t.pump();
  expect(find.text('Avvia ds4'), findsNothing);
  control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
  await t.pumpAndSettle();
  expect(control.calls, ['start ds4']);
  expect(find.text('DS4 avviato.'), findsOneWidget);
});
```

- [ ] **Step 2: Run them**

Run: `flutter test test/features/dashboard/machine/machine_actions_test.dart --plain-name 'through the controller'`
Expected: FAIL: «Expected: exactly one matching candidate» for the refusal text, because the GPU page still calls `EngineControl.stop` directly.

- [ ] **Step 3: Route the four surfaces through the controller**
  - `GpuBlockNote`:
    - `stopQwen` and `stopDs4` ask per §5.2, with `engineRunningWorkProvider` of the engine they stop, through `confirmEngineAction(title: 'Fermare <short>?', lead: 'Fermare <short> interrompe il lavoro in corso:', work: work, confirmLabel: 'Ferma')`;
    - `stopRizzo` keeps today's dialog («Fermare Rizzo Flow?» / «Le risposte e i compiti che stanno usando Rizzo Flow si interrompono.»);
    - an unload asks nothing;
    - the button is busy while its own call runs or while the stopped engine has an activity;
    - it calls `controller.free(block)` and hands the outcome to `onResult` as the record of Interfaces; its own invalidations go.
  - Routing reserve:
    - the button's label is the controller's activity label while busy, else «Ferma <short>» / «Avvia <short>»;
    - «Ferma» asks per §5.2, as the note does;
    - the message under it is the outcome of the action started there, red when it failed;
    - `_serverBusy` goes.
  - `machine_actions.dart`:
    - `controller.stop(engine)`, and `controller.free(GpuBlock(…unloadOllama…))`;
    - its `MachineConfirm` stays, and the SnackBar shows `outcome.message`.
  - `brain_step.dart`:
    - `controller.start(LocalAiBackend.ds4)`;
    - «Avvia ds4» is hidden while `activityOf(ds4) != null`, replacing `_starting`;
    - the two invalidations after the start stay.
  - Each harness as Interfaces says. The old cases change with the rule: 'Ferma DS4 asks «Fermare DS4?» first, and Annulla stops nothing' and 'Ferma confirms and reports' become the first two tests of Step 1.

- [ ] **Step 4: Run them**

Run: `dart format lib test tool`, then `flutter test test/features/settings/widgets/ai test/features/settings/image_models_section_test.dart test/features/dashboard test/features/onboarding`
Expected: PASS. `image_models_section_test.dart` and `widgets/ai/reader_suggestions_test.dart` cover the two `_freed` closures, which compile unchanged.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/gpu_block_note.dart lib/features/settings/widgets/ai/routing_section.dart lib/features/dashboard/widgets/machine/machine_actions.dart lib/features/onboarding/widgets/brain_step.dart test/features/settings/widgets/ai test/features/dashboard test/features/onboarding
git status --short   # only this task's files staged
git commit -m "feat(engines): every other start and stop goes through the controller" -m "GPU notes, the reserve's Avvia/Ferma, the GPU page and the welcome's «Avvia ds4» share the controller's lock: a stop from the GPU page during the card's restart is refused instead of sending a second ds4ctl stop. The notes' onResult keeps its record type, so the image cards that listen to it do not change." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: State words, the «In uso» tag and Personalizzato's probe

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_state.dart`
- Modify: `lib/features/settings/providers/engines_live_provider.dart` (`customEngineLiveProvider`)
- Test: `test/features/settings/widgets/ai/engine_deck/engine_state_test.dart`, `test/features/settings/engines_live_provider_test.dart`

**Interfaces:**
- Consumes: `EngineActivity` (Task 6), `EngineProbe.answers` (Task 4), `StatusPill`/`StatusTone`, `inUseLabelColor` (`model_picker_section.dart:87`; it moves in Task 19).
- Produces:
  - `enum EngineState { checking, on, off, starting, stopping, restarting, unprobed }`
  - `EngineState engineStateOf(LocalAiBackend engine, {required bool? up, EngineActivity? activity, bool probed = true})`
  - `String engineStateWord(EngineState s)`: on 'acceso', off 'spento', starting 'in avvio', stopping 'in arresto', restarting 'in riavvio', checking 'controllo in corso', unprobed 'non controllato'.
  - `Widget engineStatePill(EngineState s)`: checking 'Controllo…' busy, on 'Acceso' ok, off 'Spento' idle, starting 'Avvio…' busy, stopping 'Arresto…' busy, restarting 'Riavvio…' busy; `SizedBox.shrink()` for unprobed.
  - `class EngineInUseTag extends StatelessWidget { const EngineInUseTag({super.key}); }`: «In uso», coral at 14 % behind ink `inUseLabelColor`, 10.5 px w600.
  - `final customEngineLiveProvider = FutureProvider.autoDispose<bool?>(…)`.

- [ ] **Step 1: Write the failing test**

```dart
group('engine state', () {
  test('the controller\'s activity comes first, then the probe', () {
    expect(engineStateOf(LocalAiBackend.ds4, up: true, activity: EngineActivity.restarting), EngineState.restarting);
    expect(engineStateOf(LocalAiBackend.ds4, up: true), EngineState.on);
    expect(engineStateOf(LocalAiBackend.ds4, up: false), EngineState.off);
    expect(engineStateOf(LocalAiBackend.ds4, up: null), EngineState.checking);
    expect(engineStateOf(LocalAiBackend.custom, up: null, probed: false), EngineState.unprobed);
  });
  testWidgets('the pills say the words of the engine cards', (t) async {
    const words = {EngineState.checking: 'Controllo…', EngineState.on: 'Acceso', EngineState.off: 'Spento', EngineState.starting: 'Avvio…', EngineState.stopping: 'Arresto…', EngineState.restarting: 'Riavvio…'};
    for (final MapEntry(:key, :value) in words.entries) {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: engineStatePill(key))));
      expect(find.text(value), findsOneWidget, reason: '$key');
    }
    await t.pumpWidget(MaterialApp(home: Scaffold(body: engineStatePill(EngineState.unprobed))));
    expect(find.byType(StatusPill), findsNothing);
  });
});
// engines_live_provider_test.dart
group('customEngineLiveProvider', () {
  ProviderContainer box(ExtendedAppSettings s, List<Uri> asked, {EngineLive? live}) => ProviderContainer(overrides: [
    extendedSettingsProvider.overrideWith((ref) => SeededSettings(s)),
    engineProbeProvider.overrideWithValue(EngineProbe(getJson: (u) async {
      asked.add(u);
      return u.port == 9000 ? <String, Object?>{'data': []} : null;
    })),
    enginesLiveRefreshProvider.overrideWithValue(null),
    if (live != null) enginesLiveProvider.overrideWith((ref) async => live),
  ]);
  test('Personalizzato not in use: its saved address is asked only while watched', () async {
    final asked = <Uri>[];
    final c = box(const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaEndpoint: 'http://127.0.0.1:9000/v1'), asked);
    addTearDown(c.dispose);
    final sub = c.listen(customEngineLiveProvider, (_, _) {});
    expect(await c.read(customEngineLiveProvider.future), isTrue);
    expect([for (final u in asked) if (u.port == 9000) '$u'], ['http://127.0.0.1:9000/v1/models']);
    sub.close();
    await pumpEventQueue();
    expect(asked.where((u) => u.port == 9000), hasLength(1));
  });
  test('Personalizzato in use: what the engines\' probe says, no request of its own', () async {
    final asked = <Uri>[];
    final c = box(const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1'), asked, live: const EngineLive(up: {LocalAiBackend.custom: false}));
    addTearDown(c.dispose);
    c.listen(customEngineLiveProvider, (_, _) {});
    expect(await c.read(customEngineLiveProvider.future), isFalse);
    expect(asked.where((u) => u.port == 9000), isEmpty);
  });
  test('no saved address: no state and no request', () async {
    final asked = <Uri>[];
    final c = box(const ExtendedAppSettings(aiBackendPreset: 'ollama'), asked);
    addTearDown(c.dispose);
    c.listen(customEngineLiveProvider, (_, _) {});
    expect(await c.read(customEngineLiveProvider.future), isNull);
    expect(asked, isEmpty);
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_state_test.dart --plain-name 'engine state'`
Expected: FAIL to compile, «Method not found: 'engineStateOf'».

- [ ] **Step 3: Implement the state words, the tag and `customEngineLiveProvider`**
  - `engineStateOf`: activity → its state; `!probed` → unprobed; `up == null` → checking; then on or off.
  - `customEngineLiveProvider` selects `(inUse: preset == custom, url: ollamaEndpoint trimmed)`:
    - empty url → null;
    - in use → the custom entry of `await ref.watch(enginesLiveProvider.future)`, with no request of its own. It awaits the round, so its first answer is the probe's, not a «checking» null;
    - otherwise `engineProbeProvider.answers(url)`, asked again `enginesLiveRefreshProvider` after each answer, as `enginesLiveProvider` does, and only while watched (autoDispose). `answers` reads the address with the chat client's rules (Task 4).
  - It is its own provider, not an input of `enginesLiveProvider`: that one outlives the Motore page (the GPU page watches it), and an address that may be off this machine must not be asked once the page is gone.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then `flutter test test/features/settings/widgets/ai/engine_deck/engine_state_test.dart test/features/settings/engines_live_provider_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_state.dart lib/features/settings/providers/engines_live_provider.dart test/features/settings/widgets/ai/engine_deck/engine_state_test.dart test/features/settings/engines_live_provider_test.dart
git commit -m "feat(settings): one set of state words for every engine card" -m "Big and small cards read the same words from the same probe, the controller's activity first; a Personalizzato looked at but not in use is asked at its saved address only while it is looked at." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 11: The log page of each engine

**Files:**
- Modify: `lib/features/settings/screens/pages/engine_log_page.dart`
- Modify: `lib/features/settings/widgets/ai/ds4_log_panel.dart` (ctor :97; badge :215, :277, :465)
- Modify: `lib/features/settings/widgets/ai/engine_log_link_row.dart` (`EngineLogPage.open(context, engine)`)
- Modify: `lib/features/settings/providers/ollama_service_providers.dart` (`ollamaJournalProvider`)
- Modify: `test/features/settings/settings_png_test.dart` (the case that draws `EngineLogPage()` draws `EngineLogPage(engine: LocalAiBackend.ds4)`)
- Test: `test/features/settings/screens/pages/engine_log_page_test.dart`, `test/features/settings/widgets/ai/engine_log_link_row_test.dart`, `test/features/settings/ds4_log_panel_test.dart`

**Interfaces:**
- Consumes: `OllamaServiceControl.journal`, `journalCommand` and `ollamaUnitProvider` (Task 3); `engineMachineFakes` (Task 6); `enginesLiveProvider`.
- Produces:
  - `const EngineLogPage({super.key, required LocalAiBackend engine})` and `static Future<void> open(BuildContext context, LocalAiBackend engine)`.
  - `LocalAiBackend? engineLogOf(WidgetRef ref)` replaces `enum EngineLog` with the same rule (the engine in use: DS4 with `ds4ControlAvailableProvider`, Qwen with its script), for Sistema's row.
  - `bool engineHasLog(WidgetRef ref, LocalAiBackend engine)`: DS4 → `ds4ControlAvailableProvider`; Qwen → `localServerControlProvider.isAvailable(LocalServer.qwen)`; Ollama → `ollamaUnitProvider.valueOrNull == OllamaUnit.present`; Personalizzato → false.
  - `Ds4LogPanel({…, LocalAiBackend engine = LocalAiBackend.ds4})`: its badge reads `enginesLiveProvider` (`isUp(engine)`: «Acceso» / «Spento», «Controllo…» before the first round).
  - `final ollamaJournalProvider = FutureProvider.autoDispose<OllamaJournal>(…)`.
  - `engine_log_page_test.dart`'s `_open` gains `LocalAiBackend engine` (handed to `EngineLogPage.open`), `FakeOllamaServiceControl? ollama` and `OllamaUnit? unit = OllamaUnit.present` (through `engineMachineFakes`), and `EngineLive Function()? liveNow` (default: every engine up) for `enginesLiveProvider`. That one replaces its `backendLiveStatusProvider` and `backendLiveProbeProvider` overrides.

- [ ] **Step 1: Write the failing test**

```dart
group('per engine', () {
  testWidgets('each engine\'s log, whatever engine is in use', (t) async {
    await _open(t, preset: 'ollama', engine: LocalAiBackend.ds4, ds4Script: true, qwenScript: true);
    expect(find.byKey(const ValueKey('engine.log.ds4')), findsOneWidget);
    await _open(t, preset: 'ollama', engine: LocalAiBackend.llamacpp, ds4Script: true, qwenScript: true);
    expect(find.byKey(const ValueKey('engine.log.qwen')), findsOneWidget);
  });
  testWidgets('Ollama: the journal of ollama.service', (t) async {
    await _open(t, preset: 'ds4', engine: LocalAiBackend.ollama, ollama: FakeOllamaServiceControl()..journalAnswer = const OllamaJournal(text: 'nov 21 10:00 ollama[812]: msg="starting runner"'));
    expect(find.byKey(const ValueKey('engine.log.ollama')), findsOneWidget);
    expect(find.textContaining('starting runner'), findsWidgets);
  });
  testWidgets('a journal that refuses: said, with the command to run', (t) async {
    await _open(t, preset: 'ds4', engine: LocalAiBackend.ollama, ollama: FakeOllamaServiceControl()..journalAnswer = const OllamaJournal(text: '', refusal: 'Il journal di Ollama non si legge da qui: serve il gruppo adm o systemd-journal.'));
    expect(find.byKey(const ValueKey('engine.log.ollama.refused')), findsOneWidget);
    expect(find.text('sudo journalctl -u ollama.service --no-pager -n 2000'), findsOneWidget);
  });
  testWidgets('Personalizzato: no log here, and why', (t) async {
    await _open(t, preset: 'custom', engine: LocalAiBackend.custom);
    expect(find.byKey(const ValueKey('engine.log.none')), findsOneWidget);
    expect(find.text('Personalizzato è un indirizzo: il suo server scrive il log dove gira, non su questa macchina.'), findsOneWidget);
  });
});
// ds4_log_panel_test.dart
testWidgets('the badge speaks of the engine of the panel, not the one in use', (t) async {
  await t.pumpWidget(ProviderScope(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => SeededSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4'))),
      backendLiveStatusProvider.overrideWith((ref) async => BackendLiveStatus.offline),
      enginesLiveProvider.overrideWith((ref) async => const EngineLive(up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true})),
    ],
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Ds4LogPanel(engine: LocalAiBackend.llamacpp, title: 'Log di Qwen (llama.cpp)', readLog: (_) async => 'ready on :8081', refreshEvery: const Duration(hours: 1))))),
  ));
  await t.pump();
  await t.pump();
  expect(find.text('Acceso'), findsOneWidget);
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/screens/pages/engine_log_page_test.dart --plain-name 'per engine'`
Expected: FAIL to compile, «No named parameter with the name 'engine'».

- [ ] **Step 3: Implement `EngineLogPage(engine:)` and the per-engine badge**
  - The page shows the engine it was given; it no longer follows the engine in use.
  - DS4: as today («Binario ds4» + `Ds4LogPanel(key: 'engine.log.ds4')`).
  - Qwen: `Ds4LogPanel(key: 'engine.log.qwen', engine: llamacpp, …)` as today.
  - Ollama, from `ollamaJournalProvider`:
    - while it loads, «Leggo il journal di Ollama…»;
    - a refusal → a card (key 'engine.log.ollama.refused') with the refusal, then «Da un terminale:» and `SelectableText(OllamaServiceControl.journalCommand)`;
    - otherwise `Ds4LogPanel(key: 'engine.log.ollama', engine: ollama, title: 'Log di Ollama (journal di sistema)', logFilePath: null, readLog: …)`. `readLog` reads `journal()` again: its text, or «Il journal di Ollama è vuoto.»; a refusal arriving later shows as text.
  - `_NoLog` takes its sentence (key 'engine.log.none'):
    - Personalizzato: «Personalizzato è un indirizzo: il suo server scrive il log dove gira, non su questa macchina.»
    - DS4 without ds4ctl: «Il log di DS4 c'è quando ds4ctl è in ~/ai/scripts.»
    - Qwen without qwenctl: «Il log di Qwen c'è quando qwenctl è in ~/ai/scripts.»
    - Ollama without a present unit: «Il log di Ollama è il journal di ollama.service: su questa macchina il servizio non c'è o è disattivato.»
  - Subtitles:
    - DS4 and Qwen as today;
    - Ollama «Cosa scrive il servizio di Ollama nel journal di sistema: avvii, caricamenti, errori.»;
    - Personalizzato «Il server personalizzato non ha un log su questa macchina.»
  - `EngineLogLinkRow` uses `engineLogOf(ref)!` for its summary and its `open`.
  - Tests that already exist:
    - `engine_log_page_test.dart`:
      - 'senza un registro da mostrare' keeps DS4 without ds4ctl and Qwen without qwenctl, each opened on its own engine, with the sentences above. Personalizzato's case is in Step 1, and Ollama now has its journal.
      - 'il perché si legge' reads Personalizzato's sentence.
      - 'la pagina segue il motore: da DS4 a Qwen…' goes: the page shows the engine it was given (Step 1's first test).
      - 'la pillola del log segue il motore anche senza la testata sotto' flips the engine through `liveNow` and `container.invalidate(enginesLiveProvider)`.
      - The `engineLogOf` group expects `LocalAiBackend.ds4` / `.llamacpp` in place of `EngineLog`.
    - `ds4_log_panel_test.dart`: every case that sets the badge through `backendLiveStatusProvider` sets `enginesLiveProvider` instead (offline → the panel's engine down, online → up).
    - `engine_log_link_row_test.dart`: `EngineLog.ds4` / `.qwen` become `LocalAiBackend.ds4` / `.llamacpp`.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then `flutter test test/features/settings/screens/pages/engine_log_page_test.dart test/features/settings/widgets/ai/engine_log_link_row_test.dart test/features/settings/ds4_log_panel_test.dart test/features/settings/system_tab_test.dart test/features/settings/settings_png_test.dart`
Expected: PASS (the PNG cases are skipped without `SETTINGS_PNG`, but the file compiles).

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/screens/pages/engine_log_page.dart lib/features/settings/widgets/ai/ds4_log_panel.dart lib/features/settings/widgets/ai/engine_log_link_row.dart lib/features/settings/providers/ollama_service_providers.dart test/features/settings
git status --short   # only this task's files staged
git commit -m "feat(settings): a log page per engine, Ollama's from the journal" -m "EngineLogPage takes the engine instead of following the one in use, and its badge speaks of that engine; Ollama's log is journalctl -u ollama.service, and a journal that refuses says so with the command to run." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 12: A stopped Ollama is not a missing Ollama

**Files:**
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart` (`_buildRuntimeActions`; the narrow layout's `_sectionRuntime(fullWidth: true).toSection(initiallyExpanded: …)`)
- Modify: `lib/features/settings/widgets/ai/ollama_models_section.dart:84-100`
- Modify: `lib/features/settings/providers/ollama_jobs_provider.dart:170` (`install` also invalidates `ollamaUnitProvider` and `enginesLiveProvider`)
- Modify every harness that can build the Motore tab or «Modelli di Ollama» (`grep -rlE "AIServicesTab|OllamaModelsSection|ModernSettingsScreen" test`). Each spreads `...engineMachineFakes(unit: unit)`, with a `unit` parameter whose default keeps that harness's world:
  - `test/features/settings/ai_services_tab_test.dart` `_tabOverrides` and `_pumpTab`: `OllamaUnit? unit = OllamaUnit.missing`, plus `EngineLive live = _allDown` and `EngineLive Function()? liveNow` → `enginesLiveProvider` (today the real provider over a silent probe, which gives the same all-down);
  - `test/features/settings/settings_screen_fakes.dart` `settingsScreenOverrides`: `unit = OllamaUnit.missing`. Through it, `settings_keyboard_test.dart`, `widgets/ai/machine_strip_test.dart` and `test/features/dashboard/dashboard_settings_door_test.dart` are covered;
  - `test/features/settings/settings_png_test.dart` `_overrides` and `draw`: `unit = OllamaUnit.present` (this machine), and `FakeOllamaServiceControl? ollama`, both handed to `engineMachineFakes` (Task 20's journal picture uses it);
  - `test/features/settings/settings_light_theme_contrast_test.dart` `_pumpPage`: `unit = OllamaUnit.missing`;
  - `test/features/settings/widgets/ai/ollama_models_section_test.dart` `_pump`: `unit = OllamaUnit.missing`;
  - `test/features/settings/settings_shell_test.dart` `pumpShell` (:155-171, the Motore cases at :454 and :481-540): `unit = OllamaUnit.missing`;
  - `test/features/dashboard/dashboard_agents_badge_test.dart`: the test that opens the Settings on their first tab, Motore (:178), spreads `...engineMachineFakes(unit: OllamaUnit.missing)`;
  - `test/features/settings/voice_tab_test.dart` is not one: it opens on Voce and moves to Telefoni, never to Motore.
- Test: `ai_services_tab_test.dart` (the group 'installare Ollama solo quando non risponde' :3393), `ollama_models_section_test.dart` (:403)

**Interfaces:**
- Consumes: `ollamaUnitProvider` and `OllamaServiceControl.maskedNote` (Task 3), `engineMachineFakes` (Task 6), `enginesLiveProvider`.
- Produces:
  - «Installazione di Ollama» reads `enginesLiveProvider.isUp(ollama)`, the engine cards' source, instead of `ollamaReachableProvider`.
  - «Modelli di Ollama» takes Ollama's up or down from `enginesLiveProvider.isUp(ollama)` and its list from `ollamaInventoryProvider`: a 10-second round of the inventory never contradicts the cards.

- [ ] **Step 1: Write the failing tests**

```dart
// ai_services_tab_test.dart
const _ollama = ExtendedAppSettings(aiBackendPreset: 'ollama');
const _allDown = EngineLive(up: {LocalAiBackend.ollama: false, LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: false});
const _ollamaUp = EngineLive(up: {LocalAiBackend.ollama: true, LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: false});

// Inside the group 'installare Ollama solo quando non risponde': its toInstallSection scrolls to the section.
group('Ollama stopped or missing', () {
  Finder inInstall(Finder f) => find.descendant(of: find.byKey(const ValueKey('Installazione di Ollama')), matching: f);
  _testWideDesktop('Ollama stopped, its service there: «Ollama è fermo», no install button', (t) async {
    await _pumpTab(t, settings: _ollama, live: _allDown, unit: OllamaUnit.present);
    await toInstallSection(t);
    expect(inInstall(find.text('Ollama è fermo: è installato come servizio di sistema e si avvia con «Avvia Ollama» nella card di Ollama.')), findsOneWidget);
    expect(find.text('Installa Ollama'), findsNothing);
    expect(find.text('Installa con snap'), findsNothing);
  });
  _testWideDesktop('no service and no answer: Installa and Installa con snap, as before', (t) async {
    await _pumpTab(t, settings: _ollama, live: _allDown, unit: OllamaUnit.missing);
    await toInstallSection(t);
    expect(find.text('Installa Ollama'), findsOneWidget);
    expect(find.text('Installa con snap'), findsOneWidget);
  });
  _testWideDesktop('a masked service: no install button, and how to unmask it', (t) async {
    await _pumpTab(t, settings: _ollama, live: _allDown, unit: OllamaUnit.masked);
    await toInstallSection(t);
    expect(inInstall(find.text(OllamaServiceControl.maskedNote)), findsOneWidget);
    expect(find.text('Installa Ollama'), findsNothing);
  });
  _testWideDesktop('the section follows the engines\' probe, up and down', (t) async {
    var up = false;
    await _pumpTab(t, settings: _ollama, liveNow: () => up ? _ollamaUp : _allDown, unit: OllamaUnit.missing);
    await toInstallSection(t);
    expect(find.text('Installa Ollama'), findsOneWidget);
    up = true;
    ProviderScope.containerOf(t.element(find.byType(AIServicesTab))).invalidate(enginesLiveProvider);
    await t.pump();
    await t.pump();
    expect(find.textContaining('già installato'), findsOneWidget);
    expect(find.text('Installa Ollama'), findsNothing);
  });
  _testWideDesktop('stretto, Ollama stopped with its service there: «Installazione di Ollama» stays closed', (t) async {
    await _pumpTab(t, settings: _ollama, live: _allDown, unit: OllamaUnit.present);
    expect(_isOpen(t, 'Installazione di Ollama'), isFalse);
  }, size: const Size(720, 9000));
});
// ollama_models_section_test.dart (replaces 'Ollama not answering: said, not an empty list')
const _down = EngineLive(up: {LocalAiBackend.ollama: false, LocalAiBackend.llamacpp: false});
testWidgets('«Modelli di Ollama», service stopped: said, and never «ollama serve»', (t) async {
  await _pump(t, models: null, live: _down, unit: OllamaUnit.present);
  expect(find.text('Ollama è fermo: i suoi modelli si vedono quando è acceso. Si avvia con «Avvia Ollama» nella card di Ollama.'), findsOneWidget);
  expect(find.textContaining('ollama serve'), findsNothing);
});
testWidgets('«Modelli di Ollama», no service and no answer: points to the installation', (t) async {
  await _pump(t, models: null, live: _down, unit: OllamaUnit.missing);
  expect(find.text('Ollama non risponde: non posso vedere i suoi modelli. Installalo da «Installazione di Ollama».'), findsOneWidget);
  expect(find.textContaining('ollama serve'), findsNothing);
});
testWidgets('«Modelli di Ollama», the service masked: how to unmask it', (t) async {
  await _pump(t, models: null, live: _down, unit: OllamaUnit.masked);
  expect(find.text(OllamaServiceControl.maskedNote), findsOneWidget);
});
testWidgets('«Modelli di Ollama», Ollama up and its list not read yet: it says it reads them', (t) async {
  await _pump(t, models: null);
  expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
});
```

`_isOpen(t, title)` is the file's existing check on a section's `AnimatedCrossFade` (:326).

- [ ] **Step 2: Run them**

Run: `flutter test test/features/settings/ai_services_tab_test.dart --plain-name 'Ollama stopped or missing'`
Expected: FAIL to compile, «No named parameter with the name 'unit'» (the harness has no `unit`, `live` or `liveNow` yet).

- [ ] **Step 3: Tell a stopped Ollama from a missing one in the two sections**
  - Installazione:
    - up → «Ollama è già installato e risponde.» + «Aggiorna Ollama» (as today);
    - down + present → «Ollama è fermo: è installato come servizio di sistema e si avvia con «Avvia Ollama» nella card di Ollama.», no button;
    - down + masked → `OllamaServiceControl.maskedNote`, no button;
    - down + missing → today's buttons and note;
    - while the probe or (down) the unit has not answered → «Controllo se Ollama risponde…».
  - Narrow layout: the section opens by itself when `jobs.log != null`, or when Ollama is down and the unit is `missing` (installing is the remedy only then).
  - «Modelli di Ollama» decides by Ollama's state from `enginesLiveProvider`, then lists the inventory:
    - down + present → «Ollama è fermo: i suoi modelli si vedono quando è acceso. Si avvia con «Avvia Ollama» nella card di Ollama.»;
    - down + masked → `OllamaServiceControl.maskedNote`;
    - down + missing → «Ollama non risponde: non posso vedere i suoi modelli. Installalo da «Installazione di Ollama».»;
    - the probe or (down) the unit not answered yet, or Ollama up with the inventory still null → «Leggo i modelli di Ollama…»;
    - otherwise the inventory, as today.
  - `OllamaJobs.install` invalidates `ollamaUnitProvider` and `enginesLiveProvider` as well: Installazione now reads the engines' probe.
  - Tests that already exist in `ai_services_tab_test.dart`:
    - every test that passes `ollamaProbe: () async => true` (or a probe that answers true) so that Installazione or its «Scarica» sees Ollama up passes `live: _ollamaUp` instead (`grep -n "ollamaProbe:"`; on main they sit in the groups 'l\'esito dell\'installazione sta con i suoi pulsanti', 'le colonne del layout largo', 'backend-aware download' and 'installare Ollama solo quando non risponde');
    - 'mentre controlla: nessun pulsante di installazione' passes `unit: null`;
    - 'Ollama avviato a scheda aperta: la sezione se ne accorge da sola' becomes 'the section follows the engines' probe, up and down' (Step 1);
    - 'dopo l'installazione la sonda si ripete' passes `liveNow: () => reads++ > 0 ? _ollamaUp : _allDown` with `unit: OllamaUnit.missing`. It still expects «già installato» after «Installa Ollama».

- [ ] **Step 4: Run them, and check every harness**

Run: `dart format lib test tool`, then `flutter test test/features/settings test/features/dashboard`, then `grep -rlE "AIServicesTab|OllamaModelsSection|ModernSettingsScreen" test | xargs grep -LE "engineMachineFakes|settingsScreenOverrides"`
Expected: PASS; the grep prints only `test/features/settings/voice_tab_test.dart`.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/screens/tabs/ai_services_tab.dart lib/features/settings/widgets/ai/ollama_models_section.dart lib/features/settings/providers/ollama_jobs_provider.dart test/features/settings test/features/dashboard/dashboard_agents_badge_test.dart
git status --short   # only this task's files staged
git commit -m "feat(settings): a stopped Ollama is not a missing Ollama" -m "With Ferma in the card, a stopped ollama.service is normal: «Installazione di Ollama» no longer offers to install it (a snap would fight the service for port 11434) and «Modelli di Ollama» no longer suggests «ollama serve». Both take Ollama's state from the engines' probe, like the cards; every harness that can build them fakes the unit, so no test runs systemctl." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 13: Finding and downloading in «Modelli di Ollama»

**Files:**
- Create: `lib/features/settings/widgets/ai/ollama_model_shop.dart`
- Modify: `lib/features/settings/widgets/ai/ollama_models_section.dart` (the shop below the rows, also when Ollama is down or has no model; the empty text)
- Modify: `lib/features/settings/providers/ollama_jobs_provider.dart` (`enum OllamaJob`, `OllamaJobsState.lastJob`)
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart`:
  - remove `_downloadAction`, `_catalogEntryFor`, `_downloadModel` and `_maxNameChars`;
  - the «Esito dell'installazione» panel shows only when `lastJob != OllamaJob.download`;
  - the `ModelPickerSection(…)` arguments.
- Modify: `lib/features/settings/widgets/ai/model_picker_section.dart`:
  - remove the recommended block inside `recommendedAsync.when`, the catalog under `allRatedAsync.when` with `_modelDropdown` and `_modelDetails`, `_freeText` and `_recommendedRow`;
  - remove the params `onDownload`, `downloadingModel` and `failedDownload`.
- Delete: `test/features/settings/model_picker_free_text_test.dart`; its Ollama case moves to the shop and its Personalizzato case to Task 16.
- Test:
  - Create: `test/features/settings/widgets/ai/ollama_model_shop_test.dart`.
  - Modify: `model_picker_section_test.dart` (its recommended, catalog and free-text cases move into the shop's test file).
  - Modify: `ai_services_tab_test.dart`: the groups 'backend-scoped model filtering' (its first case), 'detail chips render honest unknown size/VRAM' (its first three), 'backend-aware download' and 'uno scaricamento sopravvive alla scheda' move into the shop's test file; Installazione keeps Installa and Aggiorna.
  - Modify: `model_downloads_provider_test.dart:637` (`lastJob`).
  - Modify: `settings_light_theme_contrast_test.dart`: `_pumpModelPicker` becomes `_pumpModelShop`, and the case 'the chevron of the model menu shows' becomes 'the chevron of the catalog menu shows'. Without this move the file stops compiling, since `ModelPickerSection` loses `onDownload`.
  - Modify: `ollama_models_section_test.dart`'s `_pump`: `recommendedModelsProvider` and `allRatedModelsProvider` → `[]`, since the shop sits under the rows.

**Interfaces:**
- Consumes:
  - `ollamaJobsProvider.notifier.download(model, activate:, expectedBytes:)`;
  - `recommendedModelsProvider`, `allRatedModelsProvider`, `ollamaInventoryProvider` and `enginesLiveProvider`;
  - `ratingBadgeColors` (`model_picker_section.dart:74`), `ModelSuggestionsService.formatGb` and `gib`;
  - `pumpEnginePart`'s `recommended`, `allRated`, `pullClient` and `diskFree` (Task 7), `FakeOllamaPullClient` (`test/features/settings/images_fakes.dart:163`).
- Produces:
  - `class OllamaModelShop extends ConsumerStatefulWidget { const OllamaModelShop({super.key}); }`, with keys `ValueKey('ollama-shop.recommended.<name>')`, `'ollama-shop.catalog'`, `'ollama-shop.catalog.<name>'` (each item), `'ollama-shop.download'`, `'ollama-shop.free'` and `'ollama-shop.free.download'`;
  - `enum OllamaJob { install, download }` and `OllamaJobsState.lastJob` (`OllamaJob?`): `download` sets it, `install` sets it, `setLog` clears it.

- [ ] **Step 1: Write the failing test**

```dart
// ollama_model_shop_test.dart. _entry(name, {sizeGB, backends}) is ai_services_tab_test.dart's _catalogEntry, moved here.
const _ollamaUp = EngineLive(up: {LocalAiBackend.ollama: true});
Finder _row(String name) => find.byKey(ValueKey('ollama-shop.recommended.$name'));

group('OllamaModelShop', () {
  testWidgets('a recommended model not on disk: its size with the comma, and «Scarica» on its row downloads that one', (t) async {
    final pulls = FakeOllamaPullClient(answer: const PullDone());
    await pumpEnginePart(t, const OllamaModelShop(), live: _ollamaUp, recommended: [_entry('qwen3:8b', sizeGB: 5.5)], pullClient: pulls);
    expect(find.descendant(of: _row('qwen3:8b'), matching: find.text('Non ancora scaricato · 5,5 GB')), findsOneWidget);
    await t.tap(find.descendant(of: _row('qwen3:8b'), matching: find.text('Scarica')));
    await t.pumpAndSettle();
    expect(pulls.calls, ['qwen3:8b']);
  });
  testWidgets('it shows with no model installed and with Ollama down; down, «Scarica» waits and says why', (t) async {
    await pumpEnginePart(t, const OllamaModelShop(), ollamaModels: null, recommended: [_entry('qwen3:32b', sizeGB: 20)]);
    expect(_row('qwen3:32b'), findsOneWidget);
    expect(t.widget<SettingsAction>(find.descendant(of: _row('qwen3:32b'), matching: find.byType(SettingsAction))).onPressed, isNull);
    expect(findTooltip('Ollama non risponde'), findsOneWidget);
  });
  testWidgets('an installed model is «Installato», with no button, and not in the catalog', (t) async {
    await pumpEnginePart(t, const OllamaModelShop(), live: _ollamaUp, ollamaModels: const [OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30)], recommended: [_entry('qwen3:32b', sizeGB: 20)], allRated: [_entry('qwen3:32b', sizeGB: 20), _entry('qwen3:14b', sizeGB: 12)]);
    expect(find.descendant(of: _row('qwen3:32b'), matching: find.text('Installato')), findsOneWidget);
    expect(find.descendant(of: _row('qwen3:32b'), matching: find.byType(SettingsAction)), findsNothing);
    await t.tap(find.byKey(const ValueKey('ollama-shop.catalog')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ollama-shop.catalog.qwen3:32b')), findsNothing);
    expect(find.byKey(const ValueKey('ollama-shop.catalog.qwen3:14b')), findsWidgets);
  });
  testWidgets('a catalog pick downloads the row\'s name and leaves the chat model alone', (t) async {
    final pulls = FakeOllamaPullClient(answer: const PullDone());
    final c = await pumpEnginePart(t, const OllamaModelShop(), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaModelName: 'mistral'), live: _ollamaUp, allRated: [_entry('qwen3:14b', sizeGB: 12)], pullClient: pulls);
    await t.tap(find.byKey(const ValueKey('ollama-shop.catalog')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ollama-shop.catalog.qwen3:14b')).last);
    await t.pumpAndSettle();
    expect(find.text('Scarica qwen3:14b · 12 GB'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ollama-shop.download')));
    await t.pumpAndSettle();
    expect(pulls.calls, ['qwen3:14b']);
    expect(c.read(extendedSettingsProvider).ollamaModelName, 'mistral');
  });
  testWidgets('«Altro modello, per nome»: Enter downloads it', (t) async {
    final pulls = FakeOllamaPullClient(answer: const PullDone());
    await pumpEnginePart(t, const OllamaModelShop(), live: _ollamaUp, pullClient: pulls);
    await t.enterText(find.byKey(const ValueKey('ollama-shop.free')), 'gemma3:27b');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(pulls.calls, ['gemma3:27b']);
  });
  testWidgets('during a pull its row spins and nothing else starts', (t) async {
    final pulls = FakeOllamaPullClient(answer: null);
    await pumpEnginePart(t, const OllamaModelShop(), live: _ollamaUp, recommended: [_entry('qwen3:8b', sizeGB: 5.5), _entry('gemma3:12b', sizeGB: 8)], allRated: [_entry('qwen3:14b', sizeGB: 12)], pullClient: pulls);
    await t.tap(find.descendant(of: _row('qwen3:8b'), matching: find.text('Scarica')));
    await t.pump();
    expect(find.descendant(of: _row('qwen3:8b'), matching: find.text('Scaricamento…')), findsOneWidget);
    expect(t.widget<SettingsAction>(find.descendant(of: _row('gemma3:12b'), matching: find.byType(SettingsAction))).onPressed, isNull);
    pulls.pulls.single.finish(const PullCancelled());
    await t.pump();
  });
  testWidgets('a failed pull says so on its row and why under the shop, not under the installation', (t) async {
    await pumpEnginePart(t, const OllamaModelShop(), live: _ollamaUp, recommended: [_entry('qwen3:8b', sizeGB: 5.5)], pullClient: FakeOllamaPullClient(answer: const PullFailed('Ollama: pull model manifest: file does not exist')));
    await t.tap(find.descendant(of: _row('qwen3:8b'), matching: find.text('Scarica')));
    await t.pumpAndSettle();
    expect(find.descendant(of: _row('qwen3:8b'), matching: find.text('Scaricamento non riuscito: il motivo è qui sotto.')), findsOneWidget);
    expect(find.descendant(of: find.byType(OllamaModelShop), matching: find.textContaining('Scaricamento di qwen3:8b non riuscito')), findsOneWidget);
  });
});
// ai_services_tab_test.dart
_testWideDesktop('«Installazione di Ollama» keeps only Installa and Aggiorna', (t) async {
  await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaModelName: 'qwen3:32b'), live: _ollamaUp);
  final install = find.byKey(const ValueKey('Installazione di Ollama'));
  expect(find.descendant(of: install, matching: find.text('Aggiorna Ollama')), findsOneWidget);
  expect(find.descendant(of: install, matching: find.byWidgetPredicate((w) => w is SettingsAction && w.label.startsWith('Scarica'))), findsNothing);
});
// settings_light_theme_contrast_test.dart: _pumpModelPicker gives way to
Future<void> _pumpModelShop(WidgetTester t, {required bool dark}) => _pumpPage(
  t,
  dark: dark,
  size: const Size(1280, 1400),
  settle: false,
  settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaModelName: 'qwen3:32b'),
  child: _inCard(const OllamaModelShop()),
  overrides: [
    recommendedModelsProvider.overrideWith((ref) async => const []),
    allRatedModelsProvider.overrideWith((ref) async => [OllamaModelInfo(name: 'mistral:7b', displayName: 'Mistral 7B', description: 'un modello', tags: const ['test'], rating: ModelRecommendationRating.optimal, reason: 'ci sta')]),
    ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin(models: const [])),
    ollamaInventoryRefreshProvider.overrideWithValue(null),
    enginesLiveProvider.overrideWith((ref) async => const EngineLive(up: {LocalAiBackend.ollama: true})),
  ],
);
testWidgets('the chevron of the catalog menu shows — $theme theme', (t) async {
  await _pumpModelShop(t, dark: dark);
  await _expectChevronsShow(t, dark: dark, count: 1);
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/ollama_model_shop_test.dart --plain-name 'OllamaModelShop'`
Expected: FAIL to compile: `OllamaModelShop` does not exist yet.

- [ ] **Step 3: Implement the shop and move the download out of the other two sections**
  - Heading «Scarica un modello nuovo» (`SettingsText.fieldLabel`).
  - «Consigliati per il tuo sistema», its heading with `AppIcons.thumbsUp` in `HudTheme.ok` as today ('i consigliati col pollice…' keeps passing):
    - the first 3 of `recommendedModelsProvider` that are `availableFor(LocalAiBackend.ollama)`;
    - each row has `ModelMark` 24, the name, the rating badge, the reason, and «Non ancora scaricato · N GB» (`ModelSuggestionsService.formatGb`);
    - an installed model shows the tag «Installato» and no button;
    - otherwise «Scarica» (quiet, `AppIcons.download`, semantic label «Scarica <name>»), or «Scaricamento…» busy on its own pull;
    - «Scarica» is disabled with `Tooltip('Ollama non risponde')` while `enginesLiveProvider` says Ollama is down, and disabled while another pull runs;
    - it calls `download(name, activate: true, expectedBytes: (sizeGB * gib).round())`, as today;
    - after a failed pull of that row: «Scaricamento non riuscito: il motivo è qui sotto.»
  - Catalog:
    - `DropdownButtonFormField<String>` (key 'ollama-shop.catalog', hint «Scegli dal catalogo», `settingsInputDecoration`) over `allRatedModelsProvider`, `availableFor(ollama)` and not installed, each item keyed 'ollama-shop.catalog.<name>' with `ModelMark` 16;
    - under the pick, the picked model's card, moved from `_modelDetails` (logo 24, name, rating, «Dimensione ignota» / «Memoria ignota» / «Almeno N GB di memoria, più il contesto»);
    - then «Scarica <name> · N GB» (key 'ollama-shop.download'), or «Scarico <name>…» busy. A name over 28 characters is cut with «…», and a `Tooltip` gives it whole;
    - it calls `download(name, activate: false, expectedBytes)`. The pick no longer chooses the chat model: that happens in the card.
  - «Altro modello, per nome»:
    - a TextField (key 'ollama-shop.free', hint 'es. qwen3:32b', `settingsInputDecoration`);
    - Enter or «Scarica» (key 'ollama-shop.free.download') calls `download(name.trim(), activate: false)`; an empty name does nothing.
  - Outcome: the shop shows `jobs.log` under itself while `lastJob == OllamaJob.download`, red when `failedDownload != null`.
  - «Modelli di Ollama» with no model: «Ollama non ha modelli installati.»; the shop sits under the rows, or under the note, whatever the state.
  - The «ollama serve» sentences elsewhere are already gone (Task 12).
  - Ported cases, into `ollama_model_shop_test.dart`, each with its old arrange and asserts on the shop:
    - from `ai_services_tab_test.dart`:
      - 'ollama active: DS4-only entries are excluded from "Recommended"' → 'the shop offers only what Ollama runs, in the recommended and in the catalog';
      - the three of 'detail chips render honest unknown size/VRAM' (:553, :574, :594) → 'the picked model's card: unknown size and memory, only the size, both';
      - 'Ollama: «Scarica» nomina il modello e quanto pesa' → Step 1's catalog test;
      - 'il modello già installato non si riscarica' → Step 1's «Installato» test;
      - '«Scarica il modello» spento porta il perché nel suo nodo' → 'a «Scarica» that waits says why to Orca';
      - 'un nome lungo si accorcia, intero nel suggerimento' → 'a long name is cut in the button, whole in its tooltip';
      - 'un consigliato non installato diventa il modello attivo solo se il pull riesce' and 'un pull partito con Ollama e finito con un server personalizzato non fa attivo il modello' → 'a recommended pull makes it the chat model only when it ends well with Ollama in use';
      - 'un consigliato si scarica solo se il disco ne ha lo spazio, e lo dice' → the same, with `diskFree:`;
      - 'finito a scheda chiusa, attiva il modello e rilegge gli installati' and 'la scheda riaperta a pull in corso lo dice, non ne offre un altro…' → the same two, closing and reopening the shop in the container `pumpEnginePart` returns;
      - 'un pull fallito da un consigliato lo dice sulla sua riga' → Step 1's failed pull.
    - from `model_picker_section_test.dart`:
      - 'toccare un consigliato non installato lo scarica…' and 'il non installato dice che va scaricato, e quanto pesa' → Step 1's first test;
      - 'un consigliato da scaricare è una fermata sola, col nome del modello' → '«Scarica» is one stop for Orca, with the model's name';
      - 'Ollama spento: la riga da scaricare dice perché non si può' and 'Ollama spento: «Scarica» non parte, e dice perché' → Step 1's second test;
      - 'Ollama spento con l'elenco ancora in memoria: «Scarica» resta spento' → 'Ollama down with its list still read: «Scarica» waits';
      - 'Ollama acceso ma senza modelli: un elenco vuoto non vuol dire spento' → 'Ollama up with no model: «Scarica» is the first step';
      - 'durante uno scaricamento la sua riga gira…' and 'uno scaricamento fallito lo dice sulla sua riga' → Step 1;
      - 'il menu dei modelli veste come gli altri campi' and 'senza catalogo il campo del nome veste come gli altri' → 'the catalog menu and the name field dress like the other fields';
      - 'il peso di un consigliato ha la virgola…' → Step 1's first test;
      - 'il suggerimento non promette di scrivere…' → 'the catalog's hint is «Scegli dal catalogo»';
      - 'la memoria richiesta non si chiama «RAM»…' → 'the picked model's card says «memoria», with the comma';
      - 'Consigliati: the logo of each model…', 'the catalog field and the model's card show its logo' and 'a hand-typed model with no known maker keeps the brain' → 'the shop's logos: each recommended model, each catalog item, the picked model's card; the brain before a pick'.
    - from `model_picker_free_text_test.dart`: 'ollama: il nome a mano c'è, e Invio lo usa' → Step 1's «Altro modello» test.
  - Gone with this task:
    - 'DS4-only model saved under Ollama: «Scarica» does not offer it…' and 'da DS4 a Ollama: «Scarica» non offre il modello di DS4': the name to download comes from the row, never from the saved model;
    - 'Ollama spento: nessun «Scarica» accanto a «Installa Ollama»' and '$preset: nessun «Scarica» fra i pulsanti di installazione…': Step 1's tab test;
    - 'con un server personalizzato «Modelli» non offre di scaricare con Ollama…': the shop belongs to «Modelli di Ollama» and never to Personalizzato's card.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then `flutter test test/features/settings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/ollama_model_shop.dart lib/features/settings/widgets/ai/ollama_models_section.dart lib/features/settings/providers/ollama_jobs_provider.dart lib/features/settings/screens/tabs/ai_services_tab.dart lib/features/settings/widgets/ai/model_picker_section.dart test/features/settings
git status --short   # only this task's files staged, model_picker_free_text_test.dart deleted
git commit -m "feat(settings): find and download Ollama models in «Modelli di Ollama»" -m "The recommended models with their «Scarica», the catalog with the picked model's card and «Altro modello, per nome» join the list of what is installed, shown also with Ollama down or empty; the name to download comes from the row pressed, never from the page's model field. Installazione keeps Installa and Aggiorna." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 14: The small engine card

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_small_card.dart`
- Test: `test/features/settings/widgets/ai/engine_deck/engine_small_card_test.dart`

**Interfaces:**
- Consumes:
  - `engineStateOf`, `engineStatePill`, `engineStateWord` and `EngineInUseTag` (Task 10); `engineControllerProvider` (Task 6); `GpuBlockNote` (Task 9);
  - `EngineMark`, `ModelMark`, `gpuBlockFor`, `qwenSpecsModelProvider` and `ds4ShownModelProvider`;
  - `pumpEnginePart` (Task 7), `findServiceMark` and `findModelLogo` (`test/support/`).
- Produces: `class EngineSmallCard extends ConsumerStatefulWidget { const EngineSmallCard({super.key, required this.engine, required this.onWatch}); final LocalAiBackend engine; final VoidCallback onWatch; }`. Its tappable part has the key `ValueKey('engine-small-<name>')`.

- [ ] **Step 1: Write the failing test**

```dart
group('EngineSmallCard', () {
  testWidgets('logo, name, state, the model in one line, «In uso»', (t) async {
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'), live: const EngineLive(up: {LocalAiBackend.ds4: true}));
    expect(findServiceMark([ServiceLogo.dwarfStar], size: 20), findsOneWidget);
    expect(find.text('DwarfStar (DS4)'), findsOneWidget);
    expect(find.text('Acceso'), findsOneWidget);
    expect(find.text('In uso'), findsOneWidget);
    expect(find.text('deepseek-v4-flash'), findsOneWidget);
  });
  testWidgets('a tap asks to watch it, and leaves the engine in use alone', (t) async {
    var watched = 0;
    final c = await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.llamacpp, onWatch: () => watched++), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'));
    await t.tap(find.byKey(const ValueKey('engine-small-llamacpp')));
    expect(watched, 1);
    expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
  });
  testWidgets('Orca hears «<nome>, <stato>[, in uso]»', (t) async {
    final semantics = t.ensureSemantics();
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'), live: const EngineLive(up: {LocalAiBackend.ds4: true}));
    expect(find.bySemanticsLabel('DwarfStar (DS4), acceso, in uso'), findsOneWidget);
    semantics.dispose();
  });
  testWidgets('the urgent action only, outside the tappable part: «Ferma Qwen» on DS4\'s card while Qwen holds the GPU', (t) async {
    var watched = 0;
    final control = FakeEngineControl();
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () => watched++), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'), live: const EngineLive(up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true}), control: control);
    expect(find.byType(SettingsAction), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('engine-small-ds4')), matching: find.text('Ferma Qwen')), findsNothing);
    await t.tap(find.text('Ferma Qwen'));
    await t.pumpAndSettle();
    expect((control.calls, watched), (['stop llamacpp'], 0));
  });
  testWidgets('Ollama beside a running Qwen: no note unless Ollama is in use', (t) async {
    const live = EngineLive(up: {LocalAiBackend.ollama: true, LocalAiBackend.llamacpp: true});
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ollama, onWatch: () {}), settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'), live: live);
    expect(find.byType(GpuBlockNote), findsNothing);
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ollama, onWatch: () {}), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'), live: live);
    expect(find.byType(GpuBlockNote), findsOneWidget);
  });
  testWidgets('a restart by the controller reads «Riavvio…» here too', (t) async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    final c = await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.ds4, onWatch: () {}), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control);
    unawaited(c.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4));
    await t.pump();
    expect(find.text('Riavvio…'), findsOneWidget);
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await t.pump();
    await t.pump();
  });
  testWidgets('Personalizzato: its three logos, and no state while not probed', (t) async {
    final semantics = t.ensureSemantics();
    await pumpEnginePart(t, EngineSmallCard(engine: LocalAiBackend.custom, onWatch: () {}), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'));
    expect(findServiceMark([ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google], size: 20), findsOneWidget);
    expect(find.byType(StatusPill), findsNothing);
    expect(find.bySemanticsLabel('Personalizzato, non controllato'), findsOneWidget);
    semantics.dispose();
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_small_card_test.dart --plain-name 'EngineSmallCard'`
Expected: FAIL to compile, «Method not found: 'EngineSmallCard'».

- [ ] **Step 3: Implement `EngineSmallCard`**
  - It is a `SettingsCard` (no emphasis, padding zero, `Clip.antiAlias`).
  - The tappable part: `Semantics(button: true, label: '<label>, <engineStateWord>' + (inUse ? ', in uso' : ''), excludeSemantics: true)` > `InkWell(onTap: onWatch)` > `Padding(12)` > a column:
    - `Row[EngineMark(size: 20, gap: 8), Expanded(Text(label, maxLines 2, 13.5 w600))]`: the name wraps, never cut;
    - `Wrap(spacing 6)[engineStatePill, if inUse EngineInUseTag()]`, under the name, so the name never moves when a pill comes;
    - the model line: `ModelMark` 13 with `AppIcons.brain` as fallback, one line with an ellipsis, and a `Tooltip` with the whole name.
  - The model line by engine:
    - DS4 → `ds4ShownModelProvider`;
    - Qwen → `qwenSpecsModelProvider.label`;
    - Ollama → `ollamaModelName`, Personalizzato → `customModelName`, each else «nessun modello scelto».
  - Its state:
    - `up = live == null ? null : live.isUp(engine)`;
    - Personalizzato: `live?.up[custom]`, with `probed` = in use and a saved address;
    - `activity` from the controller.
  - Under the tappable part, never inside it: the `GpuBlockNote` of `gpuBlockFor(engine, live, qwenModel)` when the engine is not Ollama or is in use (`emphasised: inUse`), with its outcome below, kept in the card's state as the tile did.
  - Never `aiBackendPreset`.
  - Ported cases, from `engine_picker_test.dart`, each with its old arrange and asserts on the small card:
    - 'il nome del motore va a capo invece di troncarsi' and 'at 1,3 and 700 px every engine name stays whole' → 'a long engine name wraps, never cut' (text at 1,3, a 160 px card);
    - 'DS4 cannot start beside Qwen: it says so, and «Ferma Qwen»…' → Step 1's urgent action (whether it asks now follows §5.2: Task 9);
    - 'a tile\'s old message clears when a new free starts' → 'the urgent action\'s old message clears when a new free starts';
    - 'a big Ollama model blocks Qwen: one tap unloads it, no question asked' → 'on Qwen\'s card, «Togli <model> da Ollama» unloads it at once';
    - 'each tile shows its service\'s official logo; Qwen keeps Qwen\'s' → 'each small card shows its service\'s logo at 20; Qwen keeps Qwen\'s';
    - 'the DS4 tile shows the model chosen in its menu, with its maker\'s logo', 'DS4 up holding another model: its tile names that one, with its logo', 'a model with no known maker leaves its tile as it was' and 'the GGUF Qwen holds puts its badge, before the saved one' → the same four on the model line;
    - 'a long model id still fits a narrow tile' → 'a long model id is cut with «…», whole in its tooltip';
    - 'with twice the text, a mark that shows keeps its size, and nothing overflows' → the same at 2,0;
    - 'Personalizzato in use: its three logos beside a whole name' → Step 1's Personalizzato test;
    - 'Personalizzato in use: nothing in its header moves when the first probe answers' → 'Personalizzato in use: its name does not move when the first probe answers';
    - 'Personalizzato in use with no address keeps no room for a pill' → 'Personalizzato with no address: no pill, and no room kept for one'.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_small_card.dart test/features/settings/widgets/ai/engine_deck/engine_small_card_test.dart
git commit -m "feat(settings): the small engine card" -m "Logo, name, state, model and «In uso», one button for Orca that says them, and only the urgent GPU action; a tap brings it to the big card and never changes the engine in use." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 15: The big engine card: header and information

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart`
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_info.dart`
- Test: `test/features/settings/widgets/ai/engine_deck/engine_big_card_test.dart`

**Interfaces:**
- Consumes:
  - Task 10's state words; `EngineProfile` (`lib/core/services/engine_profiles.dart`: `of`, `gpuLine`, `speedLine`);
  - `CustomEndpointCheck.noteFor` (`lib/features/settings/services/custom_endpoint_check.dart:14`);
  - `ds4BinaryInfoProvider`, `customEngineLiveProvider`, `GpuBlockNote` and `pumpEnginePart`.
- Produces:
  - `class EngineBigCard extends ConsumerStatefulWidget { const EngineBigCard({super.key, required this.engine, this.headingFocus}); }`, with key `ValueKey('engine-big-<name>')` on its `SettingsCard`. Tasks 16-17 add parameters.
  - `class EngineInfo extends ConsumerWidget { const EngineInfo({super.key, required this.engine}); }`.
  - `class EngineFactRow extends StatelessWidget { const EngineFactRow({super.key, required this.icon, required this.label, required this.value, this.logoOf, this.trailing, this.mono = false, this.oneLine = false}); }`: the tile's `_row`, with a label column of 82 px scaled by the `TextScaler`.

- [ ] **Step 1: Write the failing test**

```dart
group('EngineBigCard', () {
  testWidgets('it says who the engine is: server, address, «Come funziona», five rows', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4));
    expect(find.text('DwarfStar (DS4)'), findsOneWidget);
    expect(find.text(EngineProfile.of(LocalAiBackend.ds4).server), findsOneWidget);
    expect(find.text('http://127.0.0.1:8000'), findsOneWidget);
    expect(find.textContaining('Come funziona DwarfStar (DS4). '), findsOneWidget);
    for (final row in ['Dove vive', 'Architettura', 'Velocità', 'Avvio', 'GPU']) {
      expect(find.text(row), findsOneWidget, reason: row);
    }
  });
  testWidgets('Ollama: one «In memoria» row per model it holds, with the model\'s logo', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ollama), live: const EngineLive(up: {LocalAiBackend.ollama: true}, ollamaLoaded: [OllamaLoadedModel('qwen3:32b', 20 << 30)]));
    final row = find.ancestor(of: find.text('qwen3:32b · 20 GB'), matching: find.byType(EngineFactRow));
    expect(find.descendant(of: row, matching: find.text('In memoria')), findsOneWidget);
    expect(find.descendant(of: row, matching: findModelLogo(ModelMaker.qwen)), findsOneWidget);
  });
  testWidgets('the state: the probe, and the controller\'s activity first', (t) async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    final c = await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}), control: control);
    expect(find.text('Acceso'), findsOneWidget);
    unawaited(c.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4));
    await t.pump();
    expect(find.text('Riavvio…'), findsWidgets);
    expect(find.text('Acceso'), findsNothing);
    control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
    await t.pump();
    await t.pump();
  });
  testWidgets('«In uso» and the reserve line only on the engine in use', (t) async {
    const s = ExtendedAppSettings(aiBackendPreset: 'ds4', aiFallbackModel: 'qwen3:32b');
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4), settings: s);
    expect(find.text('In uso'), findsOneWidget);
    expect(find.text('Riserva: Ollama · qwen3:32b: si cambia in «Instradamento».'), findsOneWidget);
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4), settings: s.copyWith(aiFailoverEnabled: false));
    expect(find.text('Nessuna riserva: si sceglie in «Instradamento».'), findsOneWidget);
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.llamacpp), settings: s);
    expect(find.text('In uso'), findsNothing);
    expect(find.textContaining('Riserva:'), findsNothing);
    expect(find.textContaining('Nessuna riserva'), findsNothing);
  });
  testWidgets('Personalizzato: its saved address, the address note and «Dimentica l\'indirizzo»', (t) async {
    final c = await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.custom), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaEndpoint: 'http://localhost:8080'));
    expect(find.text('http://localhost:8080'), findsOneWidget);
    expect(find.byType(SettingsWarning), findsOneWidget);
    await t.tap(find.text('Dimentica l\'indirizzo'));
    await t.pump();
    expect(c.read(extendedSettingsProvider).ollamaEndpoint, isNull);
  });
  testWidgets('DS4: a binary replaced under the running server is said', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: true}), ds4Binary: const Ds4BinaryInfo(path: '/home/tester/ai/ds4/ds4-server', exists: true, sizeBytes: 1, running: true, runningReplaced: true));
    expect(find.byKey(const ValueKey('engine-big.ds4.replaced')), findsOneWidget);
  });
  testWidgets('the GPU note of the engine looked at, with its button', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4), live: const EngineLive(up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true}));
    expect(find.text('Ferma Qwen'), findsOneWidget);
  });
  testWidgets('the service\'s logo at 40 px; Personalizzato\'s three', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.ds4));
    expect(findServiceMark([ServiceLogo.dwarfStar], size: 40), findsOneWidget);
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.custom));
    expect(findServiceMark([ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google], size: 40), findsOneWidget);
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_big_card_test.dart --plain-name 'EngineBigCard'`
Expected: FAIL to compile: `EngineBigCard` and `EngineFactRow` do not exist yet.

- [ ] **Step 3: Implement the header and `EngineInfo`**
  - The card is a `SettingsCard(emphasis: true)` > a column of the header, then `EngineInfo`.
  - Header:
    - `EngineMark(size: 40, gap: 12)`;
    - the name (18 px w700) inside `Focus(focusNode: headingFocus, skipTraversal: true)` and `Semantics(header: true)`;
    - the model line on a line of its own (`ModelMark` 14 + mono 12, `Tooltip`; DS4 shows `ds4ShownModelProvider`; «nessun modello scelto» when there is none);
    - on the right, `engineStatePill` and `EngineInUseTag` when in use.
    - Personalizzato's state comes from `customEngineLiveProvider`, with `probed` = an address is saved.
  - `EngineInfo`, in this order:
    1. `profile.server` (`SettingsText.detail`).
    2. The address, mono 11: the preset base URL, or Personalizzato's saved `ollamaEndpoint`, or «nessun indirizzo salvato».
    3. «Come funziona <label>. » in bold, then `profile.explanation`.
    4. The `EngineFactRow`s: Dove vive (`AppIcons.disk`), Architettura (`cpu`), Velocità (`zap`, with the «dal vivo» tag when live), Avvio (`power`) and GPU (`gpu`).
    5. Ollama: one «In memoria» row per loaded model, '<name> · <(vramBytes / (1 << 30)).toStringAsFixed(0)> GB' with its logo.
    6. Personalizzato: `CustomEndpointCheck.noteFor(saved)` → `SettingsWarning` + «Dimentica l'indirizzo» (quiet, `AppIcons.clear`, `copyWith(clearCustomEndpoint: true)`).
    7. DS4: `ds4BinaryInfoProvider.warning` → `SettingsWarning` (key 'engine-big.ds4.replaced'). The card's `initState` invalidates `ds4BinaryInfoProvider` for DS4, as `EngineLogLinkRow` does.
    8. The `GpuBlockNote` of the engine, with Task 14's rule.
    9. When in use, the reserve line, ported from `_reserveLine` without its position words, the reserve model's logo in its icon slot (the route icon without one): «Nessuna riserva: hai chiesto questo server.» (no reserve URL) / «Nessuna riserva: si sceglie in «Instradamento».» (failover off) / «Riserva: <label> · <model>: si cambia in «Instradamento».»
  - Ported cases, each with its old arrange and asserts on the big card:
    - from `engine_picker_test.dart`:
      - 'con il testo grande: la colonna delle etichette cresce col testo' → 'the label column grows with the text';
      - 'four engines, each saying where its model lives and how it computes' → Step 1's first test, for each engine;
      - 'Qwen\'s speed is live from its metrics, and says so' → the same (`live:` with `qwen:` metrics);
      - 'Qwen off: its GPU and speed rows are the saved GGUF\'s', 'Qwen up with nothing measured yet…' and 'Qwen up: its GPU row and the DS4 tile say what the GGUF it holds takes…' → the same three, the DS4 half through DS4's GPU note;
      - 'beside abliterated, a 5 GiB Ollama model keeps Qwen off' → 'the GPU note of the engine looked at: a 5 GiB Ollama model beside abliterated';
      - '«Personalizzato» on :8080 names the Go backend port and can forget it' → Step 1's Personalizzato test;
      - 'the tiles use the names of the rest of the tab, in Italian, without implementation words' → 'the card uses the names of the rest of the tab, in Italian, without implementation words';
      - 'at 2,0 and $width px the header does not overflow' → 'at 2,0 and 800 px the header does not overflow';
      - 'the logos add nothing a screen reader reads' → the same;
      - the three of '«Modello» e «In memoria»: il logo del modello accanto al nome' → 'the model line carries the model\'s logo in place of the brain', 'a model with no known maker keeps the brain', and Step 1's «In memoria» test.
    - from `runtime_hero_card_test.dart`:
      - 'the hero is the emphasised settings card, inset like the rest' → 'the big card is the emphasised settings card';
      - 'personalizzato: il titolo dice il nome della scheda, in italiano' → the names test;
      - 'la riserva è una riga che dice quale e dove cambiarla' and 'riserva spenta: lo dice' → Step 1's «In uso» test;
      - 'il modello e l\'indirizzo stanno su due righe loro' → the same;
      - 'nessun modello scelto, detto in italiano' → the same;
      - the logo group ('llamacpp: Qwen keeps Qwen\'s logo', 'ds4: DwarfStar\'s symbol', 'ollama: the llama, and the model\'s logo on the model line', 'custom: Claude, ChatGPT and Google…') → Step 1's logo test, for the four;
      - 'the model line starts in one place for every model', 'custom at 2,0 and 800 px: the header does not overflow', 'the «Riserva» line carries the reserve model\'s logo in its icon slot', 'without a reserve the line keeps its route icon', 'abliterated chosen: huihui-ai on the card\'s Qwen' and 'DS4 holding another model than the chosen one (started from a terminal): the header names it, with its logo' → the same six;
      - 'while the probe runs the pill says it is checking' → Task 10's tests (`up: null` → «Controllo…»).
    - from `ai_services_tab_test.dart`: '$layout: il binario di ds4 sostituito e gli errori nel suo log si vedono dalla scheda' → Step 1's binary test and Task 17's error badge.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart lib/features/settings/widgets/ai/engine_deck/engine_info.dart test/features/settings/widgets/ai/engine_deck/engine_big_card_test.dart
git commit -m "feat(settings): the big engine card says who the engine is" -m "Logo, name, state and «In uso», then the server and its address, «Come funziona», the five facts and Ollama's models in memory: what the four tiles and the in-use card said, for the engine looked at." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 16: The big engine card: the model

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_model_section.dart`
- Modify: `lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart` (the section, after `EngineInfo`)
- Test: `test/features/settings/widgets/ai/engine_deck/engine_model_section_test.dart`

**Interfaces:**
- Consumes:
  - `Ds4ModelDropdown()` and `QwenModelDropdown()` (Task 8), `customEngineLiveProvider` (Task 10), `engineControllerProvider` (Task 6);
  - `ollamaInventoryProvider`, `ollamaAvailableModelsProvider` and `EndpointValidator`;
  - `pumpEnginePart`'s `serverModels`, `liveNow` and `scripts` (Task 7).
- Produces:
  - `class EngineModelSection extends ConsumerWidget { const EngineModelSection({super.key, required this.engine, this.customAddress, this.addressError, this.onSaveAddress, this.onAddressEdited, this.onShowOllamaModels}); }`. The fields are `TextEditingController? customAddress`, `String? addressError`, and `VoidCallback?` for the three callbacks.
  - Keys: 'ollama-model.menu', 'ollama-model.item.<name>', 'engine.allModels', 'custom.address', 'custom.save', 'custom-model.menu' and 'custom-model.free'.
  - `EngineBigCard` gains the same five optional parameters and passes them on.

- [ ] **Step 1: Write the failing test**

```dart
const _ollamaUp = EngineLive(up: {LocalAiBackend.ollama: true});
OllamaModel _served(String name) => OllamaModel(name: name, modifiedAt: DateTime(2026, 11, 1));

group('EngineModelSection', () {
  testWidgets('DS4 and Qwen keep their GGUF menus, also when not in use; without their script, none', (t) async {
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.llamacpp), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'));
    expect(find.byType(QwenModelDropdown), findsOneWidget);
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ds4), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'));
    expect(find.byType(Ds4ModelDropdown), findsOneWidget);
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.llamacpp), scripts: false);
    expect(find.byType(QwenModelDropdown), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });
  testWidgets('Ollama: its chat models with their logos, also those Ollama said nothing of; a pick saves ollamaModelName alone', (t) async {
    final c = await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), settings: const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1', customModelName: 'gpt-oss:20b'), live: _ollamaUp, ollamaModels: const [
      OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30, capabilities: ['completion']),
      OllamaInstalledModel(name: 'llama3.3', sizeBytes: 40 << 30),
      OllamaInstalledModel(name: 'nomic-embed-text', sizeBytes: 1 << 28, capabilities: ['embedding']),
    ]);
    await t.tap(find.byKey(const ValueKey('ollama-model.menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ollama-model.item.llama3.3')), findsWidgets);
    expect(find.byKey(const ValueKey('ollama-model.item.nomic-embed-text')), findsNothing);
    expect(findModelLogo(ModelMaker.qwen, size: 16), findsWidgets);
    await t.tap(find.byKey(const ValueKey('ollama-model.item.qwen3:32b')).last);
    await t.pumpAndSettle();
    final s = c.read(extendedSettingsProvider);
    expect((s.ollamaModelName, s.customModelName), ('qwen3:32b', 'gpt-oss:20b'));
  });
  testWidgets('Ollama: a saved model it lacks is said; down, the menu waits and says why; up and still reading, it says so', (t) async {
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), settings: const ExtendedAppSettings(ollamaModelName: 'llama3.3'), live: _ollamaUp, ollamaModels: const [OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30, capabilities: ['completion'])]);
    expect(find.text('llama3.3 (non installato)'), findsOneWidget);
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), ollamaModels: null);
    expect(find.text('Ollama non risponde: i suoi modelli si vedono quando è acceso.'), findsOneWidget);
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), live: _ollamaUp, extra: [ollamaInventoryProvider.overrideWith((ref) => Completer<List<OllamaInstalledModel>?>().future)]);
    expect(find.text('Leggo i modelli di Ollama…'), findsOneWidget);
  });
  testWidgets('Ollama up with no chat model: where to get one', (t) async {
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), live: _ollamaUp);
    expect(find.text('Nessun modello di chat installato: scaricane uno in «Modelli di Ollama».'), findsOneWidget);
  });
  testWidgets('«Avvia Ollama»: the menu opens at once, without waiting for the inventory\'s round', (t) async {
    var up = false;
    final c = await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.ollama), liveNow: () => EngineLive(up: {LocalAiBackend.ollama: up}), extra: [
      ollamaInventoryProvider.overrideWith((ref) async => up ? const [OllamaInstalledModel(name: 'qwen3:32b', sizeBytes: 20 << 30, capabilities: ['completion'])] : null),
    ]);
    expect(find.text('Ollama non risponde: i suoi modelli si vedono quando è acceso.'), findsOneWidget);
    up = true;
    await c.read(engineControllerProvider.notifier).start(LocalAiBackend.ollama);
    await t.pump();
    await t.pump();
    expect(find.text('Ollama non risponde: i suoi modelli si vedono quando è acceso.'), findsNothing);
    await t.tap(find.byKey(const ValueKey('ollama-model.menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ollama-model.item.qwen3:32b')), findsWidgets);
  });
  testWidgets('«Tutti i modelli» asks the page to show «Modelli di Ollama»', (t) async {
    var shown = 0;
    await pumpEnginePart(t, EngineModelSection(engine: LocalAiBackend.ollama, onShowOllamaModels: () => shown++), live: _ollamaUp);
    await t.tap(find.byKey(const ValueKey('engine.allModels')));
    expect(shown, 1);
  });
  testWidgets('Personalizzato: «Modelli del server»; a pick saves customModelName alone', (t) async {
    final c = await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.custom), settings: const ExtendedAppSettings(aiBackendPreset: 'ollama', ollamaEndpoint: 'http://127.0.0.1:9000/v1', ollamaModelName: 'qwen3:32b'), serverModels: (url) async => [_served('gpt-oss:20b')]);
    expect(find.text('Modelli del server'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('custom-model.menu')));
    await t.pumpAndSettle();
    await t.tap(find.text('gpt-oss:20b').last);
    await t.pumpAndSettle();
    final s = c.read(extendedSettingsProvider);
    expect((s.customModelName, s.ollamaModelName), ('gpt-oss:20b', 'qwen3:32b'));
  });
  testWidgets('Personalizzato: a server that lists nothing, or does not answer, gets a field for the name', (t) async {
    const saved = ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1');
    final c = await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.custom), settings: saved, live: const EngineLive(up: {LocalAiBackend.custom: true}));
    expect(find.text('Il server non elenca modelli: scrivi il nome.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('custom-model.free')), 'gpt-oss:20b');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(c.read(extendedSettingsProvider).customModelName, 'gpt-oss:20b');
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.custom), settings: saved, live: const EngineLive(up: {LocalAiBackend.custom: false}));
    expect(find.text('Il server non risponde: non so quali modelli ha. Scrivi il nome.'), findsOneWidget);
    expect(find.byKey(const ValueKey('custom-model.free')), findsOneWidget);
  });
  testWidgets('Personalizzato: the saved model the server does not list is said, without sending to Ollama', (t) async {
    await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.custom), settings: const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1', customModelName: 'llama3.3'), serverModels: (url) async => [_served('gpt-oss:20b')]);
    expect(find.text('llama3.3 (non elencato dal server)'), findsOneWidget);
    expect(find.textContaining('Ollama'), findsNothing);
  });
  testWidgets('Personalizzato: a server that comes up is asked again for its models', (t) async {
    var up = false;
    var asks = 0;
    final c = await pumpEnginePart(t, const EngineModelSection(engine: LocalAiBackend.custom), settings: const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1'), liveNow: () => EngineLive(up: {LocalAiBackend.custom: up}), serverModels: (url) async {
      asks++;
      return up ? [_served('gpt-oss:20b')] : const [];
    });
    expect(asks, 1);
    up = true;
    c.invalidate(enginesLiveProvider);
    await t.pump();
    await t.pump();
    expect(asks, 2);
    expect(find.byKey(const ValueKey('custom-model.menu')), findsOneWidget);
  });
  testWidgets('Personalizzato: «Salva» shows only for a new address', (t) async {
    final address = TextEditingController(text: 'http://127.0.0.1:9000/v1');
    addTearDown(address.dispose);
    var saved = 0;
    await pumpEnginePart(t, EngineModelSection(engine: LocalAiBackend.custom, customAddress: address, onSaveAddress: () => saved++), settings: const ExtendedAppSettings(ollamaEndpoint: 'http://127.0.0.1:9000/v1'));
    expect(find.byKey(const ValueKey('custom.save')), findsNothing);
    await t.enterText(find.byKey(const ValueKey('custom.address')), 'http://127.0.0.1:9001/v1');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('custom.save')));
    expect(saved, 1);
  });
  testWidgets('Personalizzato: only the saved address is asked for its models', (t) async {
    final asked = <String>[];
    final address = TextEditingController(text: 'http://127.0.0.1:9000/v1');
    addTearDown(address.dispose);
    await pumpEnginePart(t, EngineModelSection(engine: LocalAiBackend.custom, customAddress: address), settings: const ExtendedAppSettings(ollamaEndpoint: 'http://127.0.0.1:9000/v1'), serverModels: (url) async {
      asked.add(url);
      return const [];
    });
    await t.enterText(find.byKey(const ValueKey('custom.address')), 'http://10.0.0.5:9');
    await t.pump(const Duration(seconds: 5));
    expect(asked, everyElement('http://127.0.0.1:9000/v1'));
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_model_section_test.dart --plain-name 'EngineModelSection'`
Expected: FAIL to compile: `EngineModelSection` does not exist yet.

- [ ] **Step 3: Implement `EngineModelSection` and add it to the big card**
  - First the label «Modello» (`SettingsText.fieldLabel`), then by engine.
  - DS4: `Ds4ModelDropdown()` when `ds4ControlAvailableProvider`.
  - Qwen: `QwenModelDropdown()` when `localServerControlProvider.isAvailable(LocalServer.qwen)`.
  - Ollama, up or down from `enginesLiveProvider.isUp(ollama)`, the list from `ollamaInventoryProvider`:
    - a `DropdownButtonFormField<String>` (key 'ollama-model.menu', `settingsInputDecoration`) over the installed models that may chat: every model except one whose `capabilities` is not empty and lacks 'completion' (an embedding model). Empty `capabilities` means Ollama said nothing (an older Ollama, a failed `/api/show`), and such a model stays;
    - each item has the key `ollama-model.item.<name>` and shows `ModelMark(model: name, size: 16, gap: 8)` + the name;
    - the value is `ollamaModelName`, found the way `ModelCatalog.isInstalled` finds it (a saved «qwen3» is the installed «qwen3:latest»); a saved name Ollama lacks is an extra item «<name> (non installato)»;
    - a pick writes `ollamaModelName` only;
    - Ollama down → the menu is disabled and the text says «Ollama non risponde: i suoi modelli si vedono quando è acceso.»;
    - Ollama up with the inventory still null → disabled, «Leggo i modelli di Ollama…»;
    - no chat model → «Nessun modello di chat installato: scaricane uno in «Modelli di Ollama».»;
    - then «Tutti i modelli» (key 'engine.allModels', quiet, `AppIcons.library`) → `onShowOllamaModels`.
  - Personalizzato:
    - «Indirizzo»: a TextField (key 'custom.address', `customAddress`, hint 'http://127.0.0.1:8000', `errorText: addressError`, `onChanged` → `onAddressEdited`), inside `MergeSemantics` as today.
    - «Salva» (key 'custom.save', primary, `AppIcons.check`) shows only when the typed address, normalized by `EndpointValidator`, differs from the saved one, and calls `onSaveAddress`. A `ValueListenableBuilder` on `customAddress` rebuilds it as the user types.
    - Then the models the server lists at the SAVED address (`ollamaAvailableModelsProvider(saved)`), under the label «Modelli del server». Nothing is asked without a saved address.
    - Some listed → a menu (key 'custom-model.menu') that writes `customModelName`; a saved name the server does not list is an extra item «<name> (non elencato dal server)».
    - None, the server answering → «Il server non elenca modelli: scrivi il nome.»; none, the server not answering (`customEngineLiveProvider` false) → «Il server non risponde: non so quali modelli ha. Scrivi il nome.». Either way a TextField follows (key 'custom-model.free', hint 'es. gpt-oss:20b'); Enter writes `customModelName`.
    - When `customEngineLiveProvider` turns true while the cached list is empty, the list is read again: `ref.listen` invalidates that family entry, outside build. The family is not autoDispose and never asks again by itself.
  - Ported cases, each with its old arrange and asserts on the model section:
    - from `runtime_hero_card_test.dart`:
      - 'personalizzato: l\'indirizzo veste come gli altri campi, con l\'etichetta sopra' → 'Personalizzato: the address dresses like the other fields, its label above';
      - 'personalizzato: il campo dell\'indirizzo si annuncia «Indirizzo»' → 'the address field announces itself «Indirizzo»';
      - 'se Ollama non ce l\'ha, la testata lo dice…' → Step 1's «(non installato)»;
      - 'installato: nessun avviso' → 'an installed saved model: no «(non installato)»';
      - 'with ds4ctl the card has the menu, without it none', 'without qwenctl there is no menu' and 'another engine has no GGUF menu' → Step 1's first test.
    - from `model_picker_section_test.dart`:
      - 'quella in uso è selezionata, le altre sono pulsanti «Usa»' and 'installed rows: the logo of each model after its radio' → Step 1's Ollama pick test;
      - 'acceso senza modelli: rimanda ai consigliati' → 'Ollama up with no chat model: where to get one';
      - 'spento: dice che Ollama non risponde', 'mentre legge: lo dice' and 'con modelli: l\'elenco, senza avvisi' → Step 1's Ollama states test;
      - 'acceso mentre la scheda è aperta' and 'acceso a scheda chiusa, spia già verde quando la sezione compare' → '«Avvia Ollama»: the menu opens at once…' (the inventory also reads itself every 10 s);
      - 'gli installati sono «Modelli del server»' → Step 1's Personalizzato pick;
      - 'spento con l\'elenco vuoto: il server non risponde' and 'acceso con l\'elenco vuoto: il server non elenca niente' → Step 1's field test;
      - 'il modello salvato che il server non elenca: lo dice, senza rimandare a Ollama' → Step 1;
      - 'l\'indirizzo scritto e non salvato non si interroga' → Step 1's last test.
    - from `ai_services_tab_test.dart`: 'the installed model in use is marked, the others are choices' → Step 1's pick test; '«qwen3» salvato è «qwen3:latest» installato…' → 'a saved «qwen3» is the installed «qwen3:latest»: chosen, not «(non installato)»'; 'il modello salvato che Ollama non ha: in cima ai modelli installati, segnato…' → Step 1.
    - from `model_picker_free_text_test.dart` (deleted in Task 13): 'custom: il nome a mano c\'è, e Invio lo usa' → Step 1's field test; 'llamacpp' and 'ds4: il modello è fissato…, niente nome a mano' → Step 1's first test.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command, then `flutter test test/features/settings/widgets/ai/engine_deck`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_model_section.dart lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart test/features/settings/widgets/ai/engine_deck/engine_model_section_test.dart
git commit -m "feat(settings): the model of each engine in its card" -m "DS4 and Qwen keep their GGUF menus; Ollama gets a menu of its installed chat models, its state from the engines' probe, and a way to «Tutti i modelli»; Personalizzato its address and the models its server lists, saved in customModelName." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 17: The big engine card: actions and outcomes

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_card_actions.dart`
- Create: `lib/features/settings/providers/engine_checks_provider.dart`
- Modify: `lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart` (the actions and outcomes, after the model)
- Create: `test/support/fake_ollama_service.dart`: `FakeOllamaService`, `ai_services_tab_test.dart`'s `_FakeOllama` moved as it is (`reachable`, `.later`, `generation`, `probedModels`). `ai_services_tab_test.dart` imports it in place of its own; Task 18 uses it too.
- Test: `test/features/settings/widgets/ai/engine_deck/engine_card_actions_test.dart`, `test/features/settings/ai_services_tab_test.dart` (the import).

**Interfaces:**
- Consumes:
  - `EngineLifecycleActions`, `EngineOutcomeLine` and `confirmEngineAction` (Task 7); `allRunningWorkProvider` (Task 5);
  - `engineHasLog` and `EngineLogPage.open` (Task 11); `ds4RecentErrorsProvider`;
  - `ollamaServiceFactoryProvider` (`lib/core/providers/ai_settings_providers.dart:34`), `ollamaUnitProvider`, `OllamaServiceControl.missingNote` and `maskedNote` (Task 3);
  - `ModelCatalog.fallbackMissing`;
  - `pumpEnginePart`'s `ds4Errors`, `scripts`, `unit` and `serverModels` (Task 7).
- Produces:
  - `class EngineCheck { const EngineCheck({this.busy = false, this.result, this.failed = false}); }`;
  - `class EngineChecks extends StateNotifier<Map<LocalAiBackend, EngineCheck>>` with `Future<void> run(LocalAiBackend engine, {required String url, String? model})` and `void forget(LocalAiBackend engine)`;
  - `final engineChecksProvider = StateNotifierProvider.autoDispose<EngineChecks, Map<LocalAiBackend, EngineCheck>>(…)`;
  - `({String url, String? model}) engineCheckTarget(ExtendedAppSettings s, LocalAiBackend engine, {String? typedAddress})`;
  - `class EngineCardActions extends ConsumerWidget { const EngineCardActions({super.key, required this.engine, this.customAddress}); }`, with keys 'engine.use', 'engine.log', 'engine.log.badge', 'engine.check', 'engine.check.result' and 'engine.note'.

- [ ] **Step 1: Write the failing test**

```dart
group('EngineCardActions', () {
  testWidgets('«Usa questo motore» only on an engine not in use; it changes the engine in use, starts nothing, and touches no model', (t) async {
    final control = FakeEngineControl();
    final c = await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.llamacpp), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4', ollamaModelName: 'qwen3:32b', customModelName: 'gpt-oss:20b', ds4Model: 'GLM-5.3-Flash-Q2.gguf'), control: control);
    await t.tap(find.byKey(const ValueKey('engine.use')));
    await t.pumpAndSettle();
    final s = c.read(extendedSettingsProvider);
    expect(s.aiBackendPreset, 'llamacpp');
    expect((s.ollamaModelName, s.customModelName, s.ds4Model), ('qwen3:32b', 'gpt-oss:20b', 'GLM-5.3-Flash-Q2.gguf'));
    expect(control.calls, isEmpty);
    expect(find.byKey(const ValueKey('engine.use')), findsNothing);
  });
  testWidgets('«Usa questo motore» with work in progress asks first; Annulla keeps the engine', (t) async {
    final c = await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.llamacpp), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'), allWork: const [RunningWorkItem(label: 'Risposta della chat', state: 'in corso')]);
    await t.tap(find.byKey(const ValueKey('engine.use')));
    await t.pumpAndSettle();
    expect(find.text('Usare Qwen (llama.cpp)?'), findsOneWidget);
    expect(find.textContaining('C\'è lavoro in corso: dalla prossima richiesta passa a Qwen (llama.cpp).\n• Risposta della chat — in corso'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
  });
  testWidgets('«Usa questo motore» on Personalizzato waits for a saved address', (t) async {
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.custom), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'));
    expect(t.widget<SettingsAction>(find.byKey(const ValueKey('engine.use'))).onPressed, isNull);
    expect(findTooltip('Prima salva l\'indirizzo del server.'), findsOneWidget);
  });
  testWidgets('Log for DS4, Qwen and Ollama with its service; never for Personalizzato', (t) async {
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.llamacpp));
    await t.tap(find.byKey(const ValueKey('engine.log')));
    await t.pumpAndSettle();
    expect(t.widget<EngineLogPage>(find.byType(EngineLogPage)).engine, LocalAiBackend.llamacpp);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama));
    expect(find.byKey(const ValueKey('engine.log')), findsOneWidget);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama), unit: OllamaUnit.missing);
    expect(find.byKey(const ValueKey('engine.log')), findsNothing);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.custom));
    expect(find.byKey(const ValueKey('engine.log')), findsNothing);
  });
  testWidgets('DS4\'s log errors: their count on «Log», said to Orca', (t) async {
    final semantics = t.ensureSemantics();
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ds4), ds4Errors: const ['ERROR x', 'ERROR y']);
    expect(find.descendant(of: find.byKey(const ValueKey('engine.log.badge')), matching: find.text('2')), findsOneWidget);
    expect(t.getSemantics(find.byKey(const ValueKey('engine.log'))), containsSemantics(value: '2 errori nel log'));
    semantics.dispose();
  });
  testWidgets('«Prova la connessione» tests the engine looked at, with its model; each engine keeps its own result', (t) async {
    final urls = <String>[];
    final client = FakeOllamaService(reachable: true);
    await pumpEnginePart(t, const Column(children: [EngineCardActions(key: ValueKey('ds4'), engine: LocalAiBackend.ds4), EngineCardActions(key: ValueKey('qwen'), engine: LocalAiBackend.llamacpp)]), extra: [
      ollamaServiceFactoryProvider.overrideWithValue((url) {
        urls.add(url);
        return client;
      }),
    ]);
    Finder inCard(String key, Finder f) => find.descendant(of: find.byKey(ValueKey(key)), matching: f);
    await t.tap(inCard('qwen', find.byKey(const ValueKey('engine.check'))));
    await t.pumpAndSettle();
    expect((urls, client.probedModels), (['http://127.0.0.1:8081'], ['qwen3.8-27b']));
    expect(inCard('qwen', find.byKey(const ValueKey('engine.check.result'))), findsOneWidget);
    expect(inCard('ds4', find.byKey(const ValueKey('engine.check.result'))), findsNothing);
  });
  testWidgets('the check result: under the buttons, red when it failed, clear when it worked; gone when what it tested changes', (t) async {
    final c = await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama), settings: const ExtendedAppSettings(ollamaModelName: 'qwen3:32b'), extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => FakeOllamaService(reachable: false))]);
    await t.tap(find.byKey(const ValueKey('engine.check')));
    await t.pumpAndSettle();
    final failed = t.widget<Text>(find.byKey(const ValueKey('engine.check.result')));
    expect((failed.data, failed.style?.color), ('Non raggiungibile su http://127.0.0.1:11434.', SettingsText.errorColor));
    await c.read(extendedSettingsProvider.notifier).setSettings(c.read(extendedSettingsProvider).copyWith(ollamaModelName: 'llama3.3'));
    await t.pump();
    expect(find.byKey(const ValueKey('engine.check.result')), findsNothing);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama), extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => FakeOllamaService(reachable: true))]);
    await t.tap(find.byKey(const ValueKey('engine.check')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const ValueKey('engine.check.result'))).style?.color, isNot(SettingsText.errorColor));
  });
  testWidgets('DS4: after a pick in its menu, «Prova» asks for the model picked', (t) async {
    final client = FakeOllamaService(reachable: true);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ds4), settings: const ExtendedAppSettings(ds4Model: 'GLM-5.3-Flash-Q2.gguf'), extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => client)]);
    await t.tap(find.byKey(const ValueKey('engine.check')));
    await t.pumpAndSettle();
    expect(client.probedModels, [Ds4Model.fromFile('GLM-5.3-Flash-Q2.gguf')!.serverId]);
  });
  testWidgets('the engine in use, down: where the next message goes, grey or red', (t) async {
    Future<List<OllamaModel>> installed(String _) async => [OllamaModel(name: 'qwen3:32b', modifiedAt: DateTime(2026, 11, 1))];
    const ollamaUp = {LocalAiBackend.ollama: true};
    const nothingUp = <LocalAiBackend, bool>{};
    for (final (engine, settings, up, scripts, unit, text, red) in [
      (LocalAiBackend.ds4, const ExtendedAppSettings(aiBackendPreset: 'ds4', ollamaModelName: 'qwen3:32b'), ollamaUp, true, OllamaUnit.present, 'DS4 è spento: i messaggi passano a Ollama finché non lo avvii.', false),
      (LocalAiBackend.ds4, const ExtendedAppSettings(aiBackendPreset: 'ds4', ollamaModelName: 'qwen3:32b', aiFailoverEnabled: false), ollamaUp, true, OllamaUnit.present, 'DS4 è spento e il passaggio a Ollama è disattivato: la chat non risponde finché non lo avvii.', true),
      (LocalAiBackend.ds4, const ExtendedAppSettings(aiBackendPreset: 'ds4', ollamaModelName: 'qwen3:32b'), nothingUp, true, OllamaUnit.present, 'DS4 è spento e nemmeno Ollama risponde: la chat non risponde finché non avvii uno dei due.', true),
      (LocalAiBackend.ds4, const ExtendedAppSettings(aiBackendPreset: 'ds4'), ollamaUp, true, OllamaUnit.present, 'DS4 è spento: i messaggi passerebbero a Ollama, ma non c\'è un modello di riserva. Sceglilo in «Instradamento».', true),
      (LocalAiBackend.ds4, const ExtendedAppSettings(aiBackendPreset: 'ds4', aiFallbackModel: 'llama3.3'), ollamaUp, true, OllamaUnit.present, 'DS4 è spento: i messaggi passerebbero a Ollama, ma il modello di riserva (llama3.3) non è installato. Scegline uno installato in «Instradamento».', true),
      (LocalAiBackend.llamacpp, const ExtendedAppSettings(aiBackendPreset: 'llamacpp', ollamaModelName: 'qwen3:32b'), ollamaUp, true, OllamaUnit.present, 'Qwen è spento: i messaggi passano a Ollama. La GPU regge un modello grande per volta: se DS4 è acceso, fermalo prima di avviare Qwen.', false),
      (LocalAiBackend.llamacpp, const ExtendedAppSettings(aiBackendPreset: 'llamacpp', ollamaModelName: 'qwen3:32b'), ollamaUp, false, OllamaUnit.present, 'Qwen è spento: i messaggi passano a Ollama.', false),
      (LocalAiBackend.llamacpp, const ExtendedAppSettings(aiBackendPreset: 'llamacpp', ollamaModelName: 'qwen3:32b', aiFailoverEnabled: false), ollamaUp, true, OllamaUnit.present, 'Qwen è spento e il passaggio a Ollama è disattivato: la chat non risponde finché non lo avvii.', true),
      (LocalAiBackend.llamacpp, const ExtendedAppSettings(aiBackendPreset: 'llamacpp', ollamaModelName: 'qwen3:32b'), nothingUp, true, OllamaUnit.present, 'Qwen è spento e nemmeno Ollama risponde: la chat non risponde finché non avvii uno dei due.', true),
      (LocalAiBackend.llamacpp, const ExtendedAppSettings(aiBackendPreset: 'llamacpp', aiFallbackModel: 'llama3.3'), ollamaUp, true, OllamaUnit.present, 'Qwen è spento: i messaggi passerebbero a Ollama, ma il modello di riserva (llama3.3) non è installato. Scegline uno installato in «Instradamento».', true),
      (LocalAiBackend.ollama, const ExtendedAppSettings(aiBackendPreset: 'ollama'), nothingUp, true, OllamaUnit.present, 'Ollama è fermo: la chat non risponde finché non lo avvii con «Avvia Ollama».', true),
      (LocalAiBackend.ollama, const ExtendedAppSettings(aiBackendPreset: 'ollama'), nothingUp, true, OllamaUnit.missing, 'Ollama non risponde: la chat non risponde finché non lo avvii.', true),
      (LocalAiBackend.custom, const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1'), const {LocalAiBackend.custom: false}, true, OllamaUnit.present, 'Questo indirizzo non risponde.', true),
    ]) {
      await pumpEnginePart(t, EngineCardActions(engine: engine), settings: settings, live: EngineLive(up: up), scripts: scripts, unit: unit, serverModels: installed);
      final note = t.widget<Text>(find.byKey(const ValueKey('engine.note')));
      expect((note.data, note.style?.color == SettingsText.errorColor), (text, red), reason: text);
    }
  });
  testWidgets('Ollama with no service here, or masked: no Avvia, and the sentence that says why', (t) async {
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama), unit: OllamaUnit.missing);
    expect(find.text('${OllamaServiceControl.missingNote} Avvialo come l\'hai installato.'), findsOneWidget);
    expect(find.text('Avvia Ollama'), findsNothing);
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.ollama), unit: OllamaUnit.masked);
    expect(find.text(OllamaServiceControl.maskedNote), findsOneWidget);
  });
  testWidgets('without ds4ctl or qwenctl: no buttons, and why', (t) async {
    await pumpEnginePart(t, const EngineCardActions(engine: LocalAiBackend.llamacpp), scripts: false);
    expect(find.text('Script qwenctl non trovato in ~/ai/scripts: Qwen va avviato da terminale.'), findsOneWidget);
    expect(find.text('Avvia Qwen'), findsNothing);
  });
  testWidgets('the model sits above the actions', (t) async {
    await pumpEnginePart(t, const EngineBigCard(engine: LocalAiBackend.llamacpp), settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'));
    expect(t.getTopLeft(find.byType(QwenModelDropdown)).dy, lessThan(t.getTopLeft(find.text('Avvia Qwen')).dy));
  });
  testWidgets('one primary button at most: with a new address, «Salva» is it and «Usa questo motore» steps back', (t) async {
    final address = TextEditingController(text: 'http://127.0.0.1:9001/v1');
    addTearDown(address.dispose);
    await pumpEnginePart(t, EngineBigCard(engine: LocalAiBackend.custom, customAddress: address), settings: const ExtendedAppSettings(aiBackendPreset: 'ds4', ollamaEndpoint: 'http://127.0.0.1:9000/v1'));
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Salva'), findsOneWidget);
    for (final engine in [LocalAiBackend.ds4, LocalAiBackend.llamacpp, LocalAiBackend.ollama]) {
      for (final preset in ['ds4', 'ollama']) {
        await pumpEnginePart(t, EngineBigCard(engine: engine), settings: ExtendedAppSettings(aiBackendPreset: preset));
        expect(find.byType(FilledButton).evaluate().length, lessThanOrEqualTo(1), reason: '$engine, $preset in use');
      }
    }
  });
  test('a check still running when the page closes ends without touching its state', () async {
    final reachable = Completer<bool>();
    final container = ProviderContainer(overrides: [ollamaServiceFactoryProvider.overrideWithValue((_) => FakeOllamaService.later(reachable.future))]);
    final sub = container.listen(engineChecksProvider, (_, _) {});
    final run = container.read(engineChecksProvider.notifier).run(LocalAiBackend.ds4, url: LocalAiPresets.ds4BaseUrl, model: 'deepseek-v4-flash');
    sub.close();
    container.dispose();
    reachable.complete(false);
    await expectLater(run, completes);
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_card_actions_test.dart --plain-name 'EngineCardActions'`
Expected: FAIL to compile: `EngineCardActions`, `engineChecksProvider` and `test/support/fake_ollama_service.dart` do not exist yet.

- [ ] **Step 3: Implement the actions, the checks and the outcome area**

  The actions sit in a `Wrap(spacing 12, runSpacing 8)`, under the model section:
  1. «Usa questo motore» (key 'engine.use', `AppIcons.radioOn`) shows only when the engine is not in use.
     - It is primary, unless Personalizzato's «Salva» shows (then secondary): the typed `customAddress`, normalized by `EndpointValidator`, differs from the saved one, Task 16's rule. `EngineBigCard` hands its `customAddress` to `EngineCardActions` too.
     - On Personalizzato without a saved address it is disabled, with `Tooltip('Prima salva l\'indirizzo del server.')`.
     - On tap: `work = ref.read(allRunningWorkProvider)()`. If there is work, `confirmEngineAction(title: 'Usare <label>?', lead: 'C\'è lavoro in corso: dalla prossima richiesta passa a <label>.', work: work, confirmLabel: 'Usa')`.
     - Then `setSettings(copyWith(aiBackendPreset: engine.name))`. It starts nothing and touches no model field.
  2. `EngineLifecycleActions(engine: engine, inUse: inUse)`.
  3. «Log» (key 'engine.log', quiet, `AppIcons.terminal`) when `engineHasLog`, calling `EngineLogPage.open(context, engine)`.
     - For DS4 with n = `ds4RecentErrorsProvider` > 0, a `Badge(key 'engine.log.badge', label: Text('$n'))` wraps the button, and `MergeSemantics` + `Semantics(value: '$n errori nel log')` give it to Orca («1 errore nel log» for one).
  4. «Prova la connessione» (key 'engine.check', secondary, `AppIcons.network`; «Provo…» busy) → `engineChecks.run`.

  `engineCheckTarget`:
  - DS4 → (`ds4BaseUrl`, `ds4ModelId`);
  - Qwen → (`llamacppBaseUrl`, `llamacppModel`);
  - Ollama → (`ollamaBaseUrl`, `ollamaModelName`);
  - Personalizzato → (the typed address, `customModelName`).

  `EngineChecks.run`:
  - ports today's `_testOllama` (`ai_services_tab.dart`, `_testOllama`) with its staleness counter, per engine;
  - keeps the same copy: «Serve un indirizzo.», «Provo a raggiungere <url>…», «Non raggiungibile su <url>.», «Raggiungibile. Chiedo un token per vedere se genera davvero…», the probe's message, «Prova non riuscita: <e>»;
  - guards every `state =` with `mounted`: a check outlives a page closed meanwhile;
  - the card listens to the engine's saved (url, model) and forgets that engine's check when they change.

  Notes in place of the buttons, when the engine cannot be controlled:
  - DS4: `ds4ControlServiceProvider.unavailableReason`.
  - Qwen: «Script qwenctl non trovato in ~/ai/scripts: Qwen va avviato da terminale.»
  - Ollama, missing unit: `'${OllamaServiceControl.missingNote} Avvialo come l\'hai installato.'`
  - Ollama, masked unit: `OllamaServiceControl.maskedNote`.

  Under the actions:
  - `EngineOutcomeLine(engine)`;
  - the check result, a `Text` (key 'engine.check.result'), red when it failed;
  - for the engine in use while it is down, the note, a `Text` (key 'engine.note'), ported from `_statusNote`.

  The note's inputs:
  - the reserve is up = `enginesLive.isUp(backendForUrl(target.fallbackBaseUrl))`;
  - the reserve model is missing = `ModelCatalog.fallbackMissing(target, ollamaAvailableModelsProvider(ollamaBaseUrl))`;
  - red when the chat does not answer, grey otherwise.

  Texts for DS4:
  - failover off: «DS4 è spento e il passaggio a Ollama è disattivato: la chat non risponde finché non lo avvii.»
  - reserve down: «DS4 è spento e nemmeno Ollama risponde: la chat non risponde finché non avvii uno dei due.»
  - no reserve model: «DS4 è spento: i messaggi passerebbero a Ollama, ma non c'è un modello di riserva. Sceglilo in «Instradamento».»
  - reserve model not installed: «DS4 è spento: i messaggi passerebbero a Ollama, ma il modello di riserva (<model>) non è installato. Scegline uno installato in «Instradamento».»
  - otherwise (grey): «DS4 è spento: i messaggi passano a Ollama finché non lo avvii.»

  Texts for Qwen:
  - failover off: «Qwen è spento e il passaggio a Ollama è disattivato: la chat non risponde finché non lo avvii.»
  - reserve down: «Qwen è spento e nemmeno Ollama risponde: la chat non risponde finché non avvii uno dei due.»
  - reserve model missing: «Qwen è spento: » followed by the same two «i messaggi passerebbero a Ollama…» endings as DS4.
  - otherwise (grey): «Qwen è spento: i messaggi passano a Ollama.», then, only with qwenctl there, « La GPU regge un modello grande per volta: se DS4 è acceso, fermalo prima di avviare Qwen.»

  Texts for the other two:
  - Ollama with its unit: «Ollama è fermo: la chat non risponde finché non lo avvii con «Avvia Ollama».»
  - Ollama without its unit: «Ollama non risponde: la chat non risponde finché non lo avvii.»
  - Personalizzato: «Questo indirizzo non risponde.»

  Ported cases, each with its old arrange and asserts on the actions:
  - from `runtime_hero_card_test.dart`:
    - 'online shows Online pill and the connection actions' → Task 15's state test and Step 1's check tests;
    - 'ollama offline explains what offline means', 'ds4 offline shows Start and the failover note', 'Qwen preset: its own offline note…', the group 'la nota da spento dice dove vanno i messaggi' and the notes of 'i guasti del motore si leggono in rosso' → Step 1's notes table;
    - 'ds4 controls hidden when script unavailable' → 'without ds4ctl or qwenctl: no buttons, and why' (its DS4 half: `ds4ControlServiceProvider.unavailableReason`);
    - the group 'il peso dei pulsanti' → 'one primary button at most' and Task 16's «Salva» test;
    - the group 'l\'esito della prova' → Step 1's check result test;
    - 'Qwen in use: the GGUF menu sits above «Avvia Qwen»…' → 'the model sits above the actions'.
  - from `ai_services_tab_test.dart`:
    - the groups '«Prova la connessione» risponde accanto al pulsante' and 'l\'esito scade quando cambia ciò che ha provato' (but 'riscrivere l\'indirizzo del server personalizzato', Task 18) → Step 1's three check tests;
    - 'ds4: after a pick in its menu the test token asks for the model picked' → Step 1;
    - the group 'cambiare motore non porta con sé il modello fisso di DS4' → Step 1's first test and the check tests (each engine's own model);
    - 'DS4: la riga apre la pagina col binario e il log…', 'Qwen col suo script: la riga dice com\'è Qwen, e apre il log di qwenctl' and '$what: nessuna riga, e nessun buco al suo posto' → Step 1's Log test.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command, then `flutter test test/features/settings/widgets/ai/engine_deck test/features/settings/ai_services_tab_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_card_actions.dart lib/features/settings/providers/engine_checks_provider.dart lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart test/features/settings/widgets/ai/engine_deck/engine_card_actions_test.dart test/support/fake_ollama_service.dart test/features/settings/ai_services_tab_test.dart
git commit -m "feat(settings): the actions of the engine looked at" -m "«Usa questo motore» (asks when work is running, starts nothing), Avvia/Ferma/Riavvia, Log with DS4's error count, and «Prova la connessione» with a result per engine that a closed page never writes to; under them the outcomes and, for the engine in use while down, where the next message goes." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 18: The engine deck

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_deck/engine_deck.dart`
- Test: `test/features/settings/widgets/ai/engine_deck/engine_deck_test.dart`

**Interfaces:**
- Consumes: `EngineBigCard` (Tasks 15-17), `EngineSmallCard` (Task 14), `engineChecksProvider` (Task 17), `FakeOllamaService` (Task 17), `EndpointValidator`, `SettingsTraversalGroup`.
- Produces: `class EngineDeck extends ConsumerStatefulWidget { const EngineDeck({super.key, required this.wide, this.onShowOllamaModels}); final bool wide; final VoidCallback? onShowOllamaModels; }`.

- [ ] **Step 1: Write the failing test**

  Helpers: `inside(element, key)` is true when an ancestor of the element has that key; `hearing(t)` is `automation_editor_test.dart`'s `_hearing` (:482), copied: the list of what `SystemChannels.accessibility` announced.

```dart
const _llamacpp = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
Widget _scaled(double s, Widget child) => Builder(builder: (context) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(s)), child: child));

group('EngineDeck', () {
  testWidgets('it opens on the engine in use', (t) async {
    await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsOneWidget);
    for (final e in ['ollama', 'ds4', 'custom']) {
      expect(find.byKey(ValueKey('engine-small-$e')), findsOneWidget);
    }
  });
  testWidgets('a small card comes up big; the engine in use stays', (t) async {
    final c = await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
    expect(find.byKey(const ValueKey('engine-small-llamacpp')), findsOneWidget);
    expect(c.read(extendedSettingsProvider).aiBackendPreset, 'llamacpp');
  });
  testWidgets('away from the page and back: the engine in use again', (t) async {
    final c = await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
    await t.pumpAndSettle();
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: SizedBox())));
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: EngineDeck(wide: true))))));
    await t.pump();
    expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsOneWidget);
  });
  testWidgets('Orca hears «Ora guardi DwarfStar (DS4)» once the focus is on its card', (t) async {
    final heard = hearing(t);
    await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
    await t.pumpAndSettle();
    expect(heard, contains('Ora guardi DwarfStar (DS4)'));
    expect(inside(FocusManager.instance.primaryFocus!.context!, const ValueKey('engine-big-ds4')), isTrue);
  });
  testWidgets('wide: the big card about two thirds, the column of three about one', (t) async {
    await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    final big = t.getSize(find.byKey(const ValueKey('engine-big-llamacpp'))).width;
    final small = t.getSize(find.byKey(const ValueKey('engine-small-ds4'))).width;
    expect(big / (big + small), closeTo(2 / 3, 0.03));
  });
  testWidgets('narrow: the big card across, then three in a row; one per row under 520 px', (t) async {
    double top(String e) => t.getTopLeft(find.byKey(ValueKey('engine-small-$e'))).dy;
    await pumpEnginePart(t, const EngineDeck(wide: false), settings: _llamacpp, size: const Size(808, 2400));
    expect({top('ollama'), top('ds4'), top('custom')}, hasLength(1));
    expect(top('ds4'), greaterThan(t.getBottomLeft(find.byKey(const ValueKey('engine-big-llamacpp'))).dy));
    await pumpEnginePart(t, const EngineDeck(wide: false), settings: _llamacpp, size: const Size(567, 2400));
    expect({top('ollama'), top('ds4'), top('custom')}, hasLength(3));
  });
  testWidgets('reduced motion: the new card at once', (t) async {
    await pumpEnginePart(t, Builder(builder: (context) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: const EngineDeck(wide: true))), settings: _llamacpp);
    await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
    await t.pump();
    await t.pump(Duration.zero);
    expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
    expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsNothing);
  });
  testWidgets('Tab: the big card\'s controls first, then the small cards', (t) async {
    await pumpEnginePart(t, const EngineDeck(wide: true), settings: _llamacpp);
    final where = StringBuffer();
    for (var i = 0; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final e = FocusManager.instance.primaryFocus?.context;
      if (e == null) continue;
      where.write(inside(e, const ValueKey('engine-big-llamacpp')) ? 'B' : ['ollama', 'ds4', 'custom'].any((n) => inside(e, ValueKey('engine-small-$n'))) ? 'S' : '-');
    }
    expect(where.toString(), matches(RegExp(r'^B+S{3}')));
  });
  testWidgets('no overflow at 519 and 520 px, with text at 1,3', (t) async {
    for (final width in [519.0, 520.0]) {
      await pumpEnginePart(t, _scaled(1.3, const EngineDeck(wide: false)), settings: _llamacpp, size: Size(width + 48, 2400));
      expect(t.takeException(), isNull, reason: '$width');
    }
  });
  testWidgets('Personalizzato\'s address: «Salva» validates it and saves it normalized, and saves nothing else', (t) async {
    final c = await pumpEnginePart(t, const EngineDeck(wide: true), settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp', customModelName: 'gpt-oss:20b'));
    await t.tap(find.byKey(const ValueKey('engine-small-custom')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('custom.address')), 'ftp://x');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('custom.save')));
    await t.pump();
    expect(find.textContaining('Indirizzo non valido: '), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('custom.address')), '127.0.0.1:9000/v1');
    await t.pump();
    expect(find.textContaining('Indirizzo non valido: '), findsNothing);
    await t.tap(find.byKey(const ValueKey('custom.save')));
    await t.pump();
    final s = c.read(extendedSettingsProvider);
    expect((s.ollamaEndpoint, s.customModelName), ('http://127.0.0.1:9000/v1', 'gpt-oss:20b'));
    expect(t.widget<TextField>(find.byKey(const ValueKey('custom.address'))).controller!.text, 'http://127.0.0.1:9000/v1');
  });
  testWidgets('rewriting Personalizzato\'s address forgets its check', (t) async {
    await pumpEnginePart(t, const EngineDeck(wide: true), settings: const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1'), extra: [ollamaServiceFactoryProvider.overrideWithValue((_) => FakeOllamaService(reachable: false))]);
    await t.tap(find.byKey(const ValueKey('engine.check')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('engine.check.result')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('custom.address')), 'http://127.0.0.1:9001/v1');
    await t.pump();
    expect(find.byKey(const ValueKey('engine.check.result')), findsNothing);
  });
  testWidgets('the intro names three servers here and one at the address you write', (t) async {
    await pumpEnginePart(t, const EngineDeck(wide: true));
    expect(find.text('Quattro motori: tre server su questa macchina e uno all\'indirizzo che scrivi. Il motore decide dove vive il modello e quanto va veloce; la GPU ne regge uno grande per volta.'), findsOneWidget);
  });
});
```

- [ ] **Step 2: Run it**

Run: `flutter test test/features/settings/widgets/ai/engine_deck/engine_deck_test.dart --plain-name 'EngineDeck'`
Expected: FAIL to compile: `EngineDeck` does not exist yet.

- [ ] **Step 3: Implement `EngineDeck`**
  - State:
    - `LocalAiBackend? _watched`: null means the engine in use, and it lives only in this State;
    - `_customAddress`, a TextEditingController initialized from the saved `ollamaEndpoint`; a `ref.listen` on `ollamaEndpoint` rewrites it when the change comes from elsewhere («Dimentica l'indirizzo»);
    - `String? _addressError` and `FocusNode _heading`.
  - Above everything, today's intro: «Quattro motori: tre server su questa macchina e uno all'indirizzo che scrivi. Il motore decide dove vive il modello e quanto va veloce; la GPU ne regge uno grande per volta.» (color `SettingsGroupHeader.descriptionColorOf`), then 12 px.
  - Wide: `SettingsTraversalGroup(Row(start)[Expanded(flex 2, big), SizedBox(16), Expanded(flex 1, Column[three small, gap 12])])`.
  - Narrow: `Column[big, SizedBox(12), LayoutBuilder]`. At 520 px or more, `IntrinsicHeight(Row(stretch)[three Expanded small, gap 12])`; below, a column of three.
  - The small cards are `LocalAiBackend.values` without the watched engine, in enum order.
  - The big card sits in `AnimatedSwitcher(duration: reduced ? Duration.zero : const Duration(milliseconds: 180))` with `key: ValueKey(watched)`, where reduced = `MediaQuery.disableAnimationsOf(context) || settings.powerSaveEnabled`. It gets `customAddress`, `addressError`, `onSaveAddress`, `onAddressEdited`, `onShowOllamaModels` and `headingFocus: _heading`.
  - A small card's `onWatch`:
    1. `setState(_watched = e)`;
    2. after the frame, `_heading.requestFocus()`;
    3. two frames later, `SemanticsService.sendAnnouncement(view, 'Ora guardi <label>', TextDirection.ltr)`, modeled on `announceAfterFocus` (`lib/features/automation/widgets/automation_feedback.dart:340`) but private here, so no feature imports another.
  - `onSaveAddress`:
    - `EndpointValidator().validate(text)`;
    - invalid → `_addressError = 'Indirizzo non valido: ${validation.error}'`;
    - valid → write the normalized address into the field, `setSettings(copyWith(ollamaEndpoint: normalized))` and nothing else, clear the error, and `forget(custom)`.
  - `onAddressEdited` clears the error and forgets the custom check.
  - Ported cases:
    - from `engine_picker_test.dart`: 'the intro names three servers here and one at the address you write' → Step 1's last test; 'narrow: one tile per row, nothing overflows' → Step 1's narrow and overflow tests.
    - from `ai_services_tab_test.dart`: 'Salva con un indirizzo non valido: errore sul campo, che sparisce quando si riscrive' and 'verso Personalizzato: «Salva» non scrive il modello di DS4' → Step 1's address test; 'riscrivere l\'indirizzo del server personalizzato' → 'rewriting Personalizzato\'s address forgets its check'.

- [ ] **Step 4: Run it**

Run: `dart format lib test tool`, then the Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/widgets/ai/engine_deck/engine_deck.dart test/features/settings/widgets/ai/engine_deck/engine_deck_test.dart
git commit -m "feat(settings): the engine deck" -m "A big card for the engine looked at and three small ones beside (two thirds and one third wide, stacked below 1200 px, one per row under 520 px); it opens on the engine in use, keeps the one looked at only while the page is open, moves the focus to the new card and tells Orca «Ora guardi …»." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 19: The Motore tab uses the deck

**Files:**
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart`
- Create: `lib/features/settings/widgets/ai/model_rating_colors.dart`, holding `ratingBadgeColors` and `inUseLabelColor` moved from `model_picker_section.dart` (they sit at :65-87 on main). Update its importers: `fit_pill.dart:6`, `reader_suggestions.dart:28`, `recipe_rows.dart:25`, `ollama_model_shop.dart` and `engine_deck/engine_state.dart`.
- Delete:
  - `lib/features/settings/widgets/ai/engine_picker.dart`, `runtime_hero_card.dart`, `model_picker_section.dart` and `pinned_model_note.dart`;
  - `test/features/settings/widgets/ai/engine_picker_test.dart`, `runtime_hero_card_test.dart`, `model_picker_section_test.dart` and `pinned_model_note_test.dart`.
- Create: `test/features/settings/widgets/ai/model_rating_colors_test.dart` (the contrast groups 'i giudizi si leggono' and '«IN USO» e il peso si leggono' of `model_picker_section_test.dart`).
- Modify:
  - `test/features/settings/ai_services_tab_test.dart` (the groups listed in Step 3);
  - `test/features/settings/settings_keyboard_test.dart` (the case 'Motore largo a 1280×800…');
  - `test/features/settings/settings_light_theme_contrast_test.dart` (`_pumpEngines` and the case 'the engine tiles read on the page');
  - `test/features/settings/settings_shell_test.dart` (its Motore cases: the `(SettingsTab.engine, AIServicesTab)` row and the case that pumps the engine tab 9000 px high);
  - `test/features/settings/settings_icon_family_test.dart:29` and `test/features/dashboard/hud_palette_guard_test.dart:140`, where `model_picker_section.dart` becomes `lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart`;
  - `test/features/settings/settings_png_test.dart` (the tab cases).

**Interfaces:**
- Consumes: `EngineDeck` (Task 18), `OllamaModelShop` (Task 13), the «Installazione di Ollama» of Task 12, `_pumpTab`'s `live` (Task 12).
- Produces: the Motore tab per §10. `_AIServicesTabState` holds `GlobalKey _ollamaModelsKey` around «Modelli di Ollama» and `void _showOllamaModels()`.

- [ ] **Step 1: Write the failing tests** (in `ai_services_tab_test.dart`)

```dart
group('Motore with the deck', () {
  _testWideDesktop('the deck across the top; Instradamento and cloud projects left; installation and images right', (t) async {
    await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'));
    expect(_columnOf(t, find.byType(EngineDeck)), isNull);
    expect(_columnOf(t, find.byType(RoutingSection)), 55);
    expect(_columnOf(t, find.text('Progetti con motore cloud')), 55);
    for (final title in ['Installazione di Ollama', 'Leggere le immagini', 'Creare immagini']) {
      expect(_columnOf(t, find.text(title)), 45, reason: title);
    }
    expect(_columnOf(t, find.byKey(const ValueKey('engine.group.models'))), 45);
    expect(t.getTopLeft(find.byKey(const ValueKey('engine.group.models'))).dy, moreOrLessEquals(t.getTopLeft(find.byKey(const ValueKey('Instradamento'))).dy, epsilon: 1));
    expect(find.text('Modelli'), findsNothing);
    expect(find.byKey(const ValueKey('engine.logLink')), findsNothing);
    expect(t.getTopLeft(find.byKey(const ValueKey('Modelli di Ollama'))).dy, greaterThan(t.getBottomLeft(find.byType(RoutingSection)).dy));
  });
  _testWideDesktop('narrow: the deck, then the order of before without what the card took', (t) async {
    await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'));
    double top(Finder f) => t.getTopLeft(f).dy;
    final tops = [
      top(find.byType(EngineDeck)),
      top(find.byKey(const ValueKey('Instradamento'))),
      top(find.text('Progetti con motore cloud')),
      top(find.byKey(const ValueKey('engine.group.models'))),
      top(find.byKey(const ValueKey('Modelli di Ollama'))),
      top(find.byKey(const ValueKey('Installazione di Ollama'))),
      top(find.byKey(const ValueKey('engine.group.images'))),
      top(find.byKey(const ValueKey('engine.group.response'))),
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(_isOpen(t, 'Modelli di Ollama'), isTrue);
  }, size: const Size(800, 9000));
  _testWideDesktop('«Tutti i modelli» brings «Modelli di Ollama» into view', (t) async {
    await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'), live: _ollamaUp);
    await t.tap(find.byKey(const ValueKey('engine.allModels')));
    await t.pumpAndSettle();
    expect(t.getRect(find.byType(Scrollable).first).contains(t.getTopLeft(find.byKey(const ValueKey('Modelli di Ollama')))), isTrue);
  });
  for (final (width, wide) in [(1200.0, true), (1199.0, false)]) {
    _testWideDesktop('${width.toInt()} px: ${wide ? 'two columns' : 'one column'}, nothing overflows', (t) async {
      await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'));
      expect(_wideColumns, wide ? findsWidgets : findsNothing);
      expect(t.takeException(), isNull);
    }, size: Size(width, 9000));
  }
  _testWideDesktop('Personalizzato remote: the amber note between the deck and Instradamento', (t) async {
    await _pumpTab(t, settings: const ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://10.0.0.5:8000/v1', customModelName: 'gpt-oss:20b'));
    final note = t.getTopLeft(find.byKey(const ValueKey('engine.remoteNote'))).dy;
    expect(note, greaterThan(t.getBottomLeft(find.byType(EngineDeck)).dy));
    expect(note, lessThan(t.getTopLeft(find.byKey(const ValueKey('Instradamento'))).dy));
  });
});
```

- [ ] **Step 2: Run them**

Run: `flutter test test/features/settings/ai_services_tab_test.dart --plain-name 'Motore with the deck'`
Expected: FAIL at the first line that looks for `EngineDeck` in the tab (a «Bad state: No element» or a failed expectation): the tab still builds the tiles and the in-use card.

- [ ] **Step 3: Lay out the tab with the deck and delete what it replaces**
  - Wide, in order:
    1. `_groupEngine`, `EngineDeck(wide: true, onShowOllamaModels: _showOllamaModels)`, then `?_remoteNote(settings)` and `_inGroup`.
    2. `SettingsTraversalGroup(Row[…])` with two columns, each a `SettingsTraversalGroup(Column[…])`:
       - `Expanded(55)`: Routing (collapsible false), `_inGroup`, CloudProjects (collapsible false);
       - `SizedBox(20)`;
       - `Expanded(45)`: `_groupModels`, Installazione (`fullWidth: false`, collapsible false), `_betweenGroups`, `_groupImages`, `MachineStrip`, Vision, `_inGroup`, Images.
    3. `_inGroup`, then `KeyedSubtree(key: _ollamaModelsKey, child: «Modelli di Ollama», collapsible false)`.
    4. `_betweenGroups`, `_groupResponse`, ParamsSummary, `_inGroup`, `_paramsLink()`.
  - Narrow, in order:
    - `_groupEngine`, `EngineDeck(wide: false, …)`, the remote note, `_inGroup`, Routing, `_inGroup`, CloudProjects;
    - `_betweenGroups`, `_groupModels`, keyed «Modelli di Ollama» (`initiallyExpanded: true`), `_inGroup`, Installazione (Task 12's rule);
    - `_betweenGroups`, `_groupImages`, MachineStrip, Vision, `_inGroup`, Images;
    - `_betweenGroups`, `_groupResponse`, ParamsSummary, `_inGroup`, `_paramsLink()`.
  - Remove from the tab:
    - `_modelController`, `_endpointController`, `_isTesting`, `_testResult`, `_testFailed`, `_testRun` and `_endpointError`;
    - `didChangeDependencies` and both `ref.listen`s;
    - `_sectionModels`, `_buildModelsSection`, `_testOllama`, `_selectBackendPreset`, `_forgetTest`, `_clearEndpointError` and `_saveLocalConfig`;
    - the `EngineLogLinkRow` uses.
  - `_showOllamaModels` = `Scrollable.ensureVisible(_ollamaModelsKey.currentContext!, duration: reduced ? Duration.zero : const Duration(milliseconds: 250))`.
  - Copy:
    - `_groupModels` description: «Installare Ollama, scaricare modelli, vedere cosa c'è sul disco.»
    - «Modelli di Ollama» subtitle: «Cosa c'è sul disco, cosa è in memoria, cosa scaricare»
    - «Installazione di Ollama» subtitle: «Da fare una volta: installare o aggiornare Ollama»
    - The class doc describes the deck.
  - `ai_services_tab_test.dart`, group by group:
    - 'la scheda Motore raggruppa le sezioni come dice la spec': `groups` gets MODELLI's new description; `EnginePicker` becomes `EngineDeck` and `RuntimeHeroCard` becomes `RoutingSection` (column 55); MODELLI holds «Modelli di Ollama» and «Installazione di Ollama», no «Modelli».
    - 'le colonne del layout largo': 'Tab finisce la colonna sinistra e passa alla destra…' keeps its walk, the deck first; '$preset: il motore a sinistra, modelli e immagini a destra…' gives way to Step 1's first test; '$preset: i modelli sul disco di Ollama non allungano la colonna destra' stays; 'a ${width} px, Ollama …' gives way to Step 1's width cases.
    - 'l\'esito dell\'installazione sta con i suoi pulsanti': the two 'largo: Tab …' cases keep their walks, the deck first and the left column ending with the cloud projects ('registro compreso' goes); the others stay.
    - 'il registro del motore ha la sua pagina': the cases of the row go (it leaves the tab; Task 17's «Log» owns them); 'largo: i progetti cloud chiudono la colonna del motore' stays; 'stretto: i progetti cloud dopo la riga del registro, prima dei modelli' gives way to Step 1's narrow order; the two 'stretto: … «Leggere le immagini» …' cases keep their asserts, switching the engine with «Usa questo motore» in the deck.
    - 'stretto: «Modelli» aperta subito sotto il motore' gives way to Step 1's narrow order («Modelli di Ollama» open).
    - 'dove gira l\'AI': '$layout, personalizzato remoto: la nota ambra sotto la testata del motore…' gives way to Step 1's last test; the others stay.
    - What is left of 'backend-scoped model filtering' and 'detail chips render honest unknown size/VRAM' after Task 13:
      - 'ds4: after a pick in its menu the test token asks for the model picked' (ported in Task 17) goes;
      - 'ds4 active: no dropdown that changes nothing…' and 'qwen active: the qwenctl model is named…' go with `PinnedModelNote`;
      - 'the installed model in use is marked…', '«qwen3» salvato è…' and 'il modello salvato che Ollama non ha…' (ported in Task 16) go;
      - 'the model groups are neutral insets with quiet headings' goes with «Modelli»;
      - 'nessuna «Cartella dei modelli»…' and 'Personalizzato verso un altro server: nessuna nota su OLLAMA_MODELS' stay.
    - '«Prova la connessione» risponde accanto al pulsante', 'l\'esito scade quando cambia ciò che ha provato', 'cambiare motore non porta con sé il modello fisso di DS4' and 'l\'indirizzo sbagliato si dice sotto il campo' go: Tasks 17 and 18 ported them.
  - `settings_keyboard_test.dart`'s 'Motore largo a 1280×800…': `left = columnOf(RoutingSection)`; the pattern `^-+L+R+-+$` and the last stop 'Parametri del modello' stay.
  - Contrast test:
    - `_pumpEngines` pumps `EngineDeck(wide: true)` with its overrides, plus what the deck reads beyond the tiles: `ds4ControlServiceProvider` and `localServerControlProvider` (the same fakes its `EngineControl` holds), `ollamaAdminProvider` (`fakeOllamaAdmin(models: const [])`) and `ollamaInventoryRefreshProvider` (null);
    - 'the engine tiles read on the page' becomes 'the engine deck reads on the page', checking 'Quattro motori', 'Dove vive', 'Come funziona', 'dal vivo', «In uso» and the small cards' names 'Ollama', 'DwarfStar (DS4)' and 'Personalizzato'.
  - `settings_shell_test.dart`: `find.byType(EngineDeck)` findsOneWidget, `find.text('Modelli')` findsNothing.
  - PNG: the tab cases with DS4 in use add `enginesLiveProvider` (DS4 up, the rest down) through `extra`.
  - Delete the four test files once this checklist holds. Every case of theirs is in a «Ported cases» list of Tasks 8 and 13-18, or below as gone, with why:
    - `engine_picker_test.dart`:
      - 'tapping a tile picks that engine': a small card never changes the engine in use (Task 14's tap test says the opposite, by choice B);
      - 'wide: the four side by side, to compare' and 'the engine in use is explained under the tiles': the deck and the big card's «Come funziona» (Tasks 18, 15);
      - 'Personalizzato in use on a crowded four-column row: no trio rather than a cut name', "Personalizzato's header is as tall as one with a pill" and 'at 1,3 and $width px no logo sits beside a cut name, and nothing overflows': `_logoFitsInHeader` goes, since the small card wraps the name and puts the pill under it; Task 18 checks overflow at 1,3.
    - `runtime_hero_card_test.dart`:
      - the lifecycle cases removed in Task 8 (Task 7 owns them);
      - 'Qwen preset: … four segments fit a narrow settings column': the segments go, its note is in Task 17's table.
    - `model_picker_section_test.dart`:
      - '«Usa» su un consigliato già installato lo rende attivo', 'quella in uso è selezionata, le altre sono pulsanti «Usa»' and the two 'le righe degli installati' cases: no list of installed rows in the card. The chat model is the card's menu (Task 16); sizes are in «Modelli di Ollama»'s own tests;
      - 'la riga consigliata è un pulsante: focus, ruolo, tocco': the row is not a button, its «Scarica» is (Task 13);
      - 'niente consigliati da scaricare con Ollama' and 'Personalizzato verso l\'Ollama di questa macchina resta Ollama': Personalizzato's card never downloads, and the shop is Ollama's;
      - the contrast groups → `model_rating_colors_test.dart` (this task).
    - `pinned_model_note_test.dart`: `PinnedModelNote` goes (§6.5). What it said, the loaded file, «avviato da terminale» and what the DS4 build loads, the GGUF menus say, in their own tests.

- [ ] **Step 4: Run the whole suite**

Run: `dart format lib test tool && flutter analyze && flutter test`
Expected: «No issues found!», then «All tests passed!».

- [ ] **Step 5: Commit**

```bash
git add -A lib/features/settings test/features/settings test/features/dashboard/hud_palette_guard_test.dart
git status --short   # nothing from graphify-out/ or handoff/ staged
git commit -m "feat(settings): the Motore page is the engine deck" -m "The deck takes the place of the four tiles, the in-use engine card, «Modelli» and the log row; the two columns keep Instradamento and cloud projects on the left, Ollama's installation and the images on the right, with «Modelli di Ollama» across. EnginePicker, RuntimeHeroCard, ModelPickerSection and PinnedModelNote are deleted; their two colour helpers move to model_rating_colors.dart." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 20: Copy that points to the Motore page, and review pictures

**Files:**
- Modify: `lib/features/settings/settings_paths.dart:60-62` (`kSettingsModels`, plus a new `kSettingsOllamaModels`)
- Modify: `lib/features/settings/widgets/ai/agent_models_section.dart` (the `SettingsWarning` «Il modello globale non è installato in Ollama…»), `lib/features/settings/widgets/ai/routing_section.dart` (the sentence «Ollama non ha modelli installati: scaricane uno in «Installazione di Ollama».»), `lib/features/settings/widgets/ai/reader_picker.dart:114-115`
- Modify: `test/features/settings/model_params_section_test.dart` (the `kSettingsModels` expectation), `test/features/settings/agent_models_section_test.dart` (the warning's expectation), `test/features/settings/widgets/ai/routing_section_test.dart`, `test/features/settings/widgets/ai/reading_images_section_test.dart` (its `_pump` gains `OllamaUnit? unit = OllamaUnit.present` through `engineMachineFakes`; the case 'Ollama off: the picker says why' :241)
- Modify: `test/features/settings/settings_png_test.dart` (three cases)

**Interfaces:**
- Consumes: `ollamaUnitProvider` and `OllamaServiceControl.maskedNote` (Task 3); `engineMachineFakes`, `FakeEngineControl` and `FakeOllamaServiceControl` (Task 6); the PNG harness's `unit` and `ollama` (Task 12).
- Produces:
  - `const String kSettingsModels = '$kSettingsEngine → card del motore';`, documented «La card del motore, dove si sceglie il modello con cui risponde.»
  - `const String kSettingsOllamaModels = '$kSettingsEngine → Modelli di Ollama';`, documented «Dove si trovano e si scaricano i modelli di Ollama.»
  - `ReaderPicker` reads `ollamaUnitProvider` for its Ollama-off sentence.

- [ ] **Step 1: Write the failing tests**

```dart
// model_params_section_test.dart :3261
expect(kSettingsModels, 'Impostazioni → Motore → card del motore');
expect(kSettingsOllamaModels, 'Impostazioni → Motore → Modelli di Ollama');
// agent_models_section_test.dart :154
expect(find.text('Il modello globale non è installato in Ollama: gli agenti senza un modello proprio falliscono. Sceglilo in Impostazioni → Motore → card del motore, o scaricalo in Impostazioni → Motore → Modelli di Ollama.'), findsOneWidget);
// routing_section_test.dart
testWidgets('Ollama up with no model: where to get one', (t) async {
  await _pump(t, installed: const []);
  expect(find.text('Ollama non ha modelli installati: scaricane uno in «Modelli di Ollama».'), findsOneWidget);
});
// reading_images_section_test.dart: 'Ollama off: the picker says why' becomes
testWidgets('Ollama off: the picker says why, and how it starts on this machine', (t) async {
  for (final (unit, text) in [
    (OllamaUnit.present, 'Ollama è spento: non so quali modelli ha. Lo avvii con «Avvia Ollama» nella card di Ollama.'),
    (OllamaUnit.masked, 'Ollama è spento: non so quali modelli ha. ${OllamaServiceControl.maskedNote}'),
    (OllamaUnit.missing, 'Ollama non risponde: non so quali modelli ha. Avvialo come l\'hai installato, o installalo da «Installazione di Ollama».'),
  ]) {
    await _pump(t, models: null, unit: unit);
    expect(find.text(text), findsOneWidget, reason: '$unit');
    expect(t.widget<PopupMenuButton<String>>(_picker()).enabled, isFalse);
  }
});
```

- [ ] **Step 2: Run them**

Run: `flutter test test/features/settings/model_params_section_test.dart test/features/settings/agent_models_section_test.dart test/features/settings/widgets/ai/routing_section_test.dart test/features/settings/widgets/ai/reading_images_section_test.dart`
Expected: FAIL to compile, «Undefined name 'kSettingsOllamaModels'» and «No named parameter with the name 'unit'».

- [ ] **Step 3: Update the copy and add the review pictures**
  - The constants as above.
  - `agent_models_section.dart` gets the sentence of Step 1, built from `$kSettingsModels` and `$kSettingsOllamaModels`; `routing_section.dart` gets its own.
  - `reader_picker.dart`, Ollama off, by `ollamaUnitProvider`: the three sentences of Step 1 (present, masked, missing). While the unit has not answered, the present one.
  - New PNG cases in `settings_png_test.dart`, each through `draw`'s parameters (never an override `_overrides` already holds):
    1. `settings_engine_ollama_stopped_1280`: DS4 in use and up, Ollama down, `unit: OllamaUnit.present`; `prepare` taps `engine-small-ollama`.
    2. `settings_engine_restarting_1280`: DS4 in use and up, `extra: [engineControlProvider.overrideWithValue(FakeEngineControl()..holds['stop ds4'] = Completer())]`; `prepare` calls `restart(LocalAiBackend.ds4)` on `ProviderScope.containerOf(t.element(find.byType(EngineDeck))).read(engineControllerProvider.notifier)` without awaiting it.
    3. `page_engine_log_ollama`: `const EngineLogPage(engine: LocalAiBackend.ollama)` with `ollama: FakeOllamaServiceControl()..journalAnswer = const OllamaJournal(text: 'nov 21 10:00 ollama[812]: msg="starting runner"')`.

- [ ] **Step 4: Run them**

Run: `dart format lib test tool`, then the Step 2 command, then `flutter test test/features/settings`
Expected: PASS. The PNG cases are skipped without `SETTINGS_PNG`.

- [ ] **Step 5: Commit**

```bash
git add lib/features/settings/settings_paths.dart lib/features/settings/widgets/ai/agent_models_section.dart lib/features/settings/widgets/ai/routing_section.dart lib/features/settings/widgets/ai/reader_picker.dart test/features/settings
git status --short   # only this task's files staged
git commit -m "fix(settings): point to the engine card and «Modelli di Ollama»" -m "«Modelli» and «Installazione di Ollama» no longer hold the model or the downloads: kSettingsModels names the engine card, a new kSettingsOllamaModels the list of Ollama's models, and the reader picker says how Ollama starts on this machine; three review pictures for the deck (Ollama stopped, a restart, Ollama's journal)." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 21: `.claude/CLAUDE.md` says what the code cannot

**Files:**
- Modify: `.claude/CLAUDE.md` (section «Fatti non deducibili dal codice», bullet «AI locale a preset», lines :25-47 in this worktree)

**Interfaces:**
- Consumes: the facts of Tasks 1, 3 and 6. Produces nothing for code. The file keeps only what the code cannot tell, so no code path goes in.

- [ ] **Step 1: Find the lines that are now false or incomplete**

Run: `grep -n "card del\|127.0.0.1:11434\|ollamaEndpoint\|scripts/ds4ctl" .claude/CLAUDE.md`
Expected: the lines of `ollama` (`127.0.0.1:11434`), of `~/ai/scripts/ds4ctl`, the two «menu della card del Motore» (DS4 and Qwen), and `ollamaEndpoint`. Line numbers can shift if main moved: work from the text.

- [ ] **Step 2: Change only these lines, in Italian like the rest of the file**
  - `ollama` (`127.0.0.1:11434`) → «`ollama` (`127.0.0.1:11434`; su questa macchina è il servizio di sistema `ollama.service`, `User=ollama`, `Restart=always`: l'app lo avvia, ferma e riavvia solo con `pkexec systemctl start|stop|restart ollama.service`, mai «ollama serve», che ne avvierebbe un secondo sulla stessa porta)».
  - After «server on-demand via `~/ai/scripts/ds4ctl`» → «; `ds4ctl stop` esce con 1 se dopo 60 s DS4 scrive ancora la cache KV, e un secondo stop lo chiude senza salvarla».
  - The two «il menu della card del Motore» → «il menu del modello nella card del motore (pagina Motore)».
  - Append to «`ollamaEndpoint` è l'indirizzo di **Personalizzato**, non di Ollama.» → « Il suo modello è `customModelName` (dal 2026-11-21; prima condivideva `ollamaModelName` con Ollama).»
  - No other line changes.

- [ ] **Step 3: Check the file reads right**

Run: `sed -n '20,60p' .claude/CLAUDE.md`
Expected: the bullet still reads as one sentence per engine; nothing else moved.

- [ ] **Step 4: Check what changed**

Run: `grep -n "customModelName\|ollama.service\|ds4ctl stop" .claude/CLAUDE.md && git diff --stat .claude/CLAUDE.md`
Expected: the three facts each found once, in the bullet «AI locale a preset»; `git diff --stat` shows `.claude/CLAUDE.md` alone, a handful of lines.

- [ ] **Step 5: Commit**

```bash
git add .claude/CLAUDE.md
git commit -m "docs: CLAUDE.md says how Ollama and DS4 are stopped here" -m "Ollama is ollama.service, controlled through pkexec systemctl and never «ollama serve»; ds4ctl stop gives up after 60 s while DS4 still saves its cache, and a second stop loses it; the GGUF menus live in the engine card; Personalizzato has its own customModelName. Only facts the code cannot tell, as the file asks." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 22: Gates, coverage and the review render

**Files:**
- None, unless a gate asks for a fix (then a `fix:` or `test:` commit for that file alone).

**Interfaces:**
- Consumes: every task above.

- [ ] **Step 1: Format**

Run: `dart format --output=none --set-exit-if-changed lib test tool`
Expected: exit 0, «Formatted … files (0 changed)».

- [ ] **Step 2: Analyze**

Run: `flutter analyze`
Expected: «No issues found!»

- [ ] **Step 3: The whole suite, with coverage**

Run: `flutter test --coverage`, then:

```bash
awk '/^SF:/ { f = substr($0, 4) } /^LF:/ { lf[f] = substr($0, 4) } /^LH:/ { lh[f] = substr($0, 4) }
  END { for (k in lf) if (k ~ /(ollama_service_control|engine_controller|engine_processes|engine_url|engine_running_work|ollama_service_providers|engine_confirm|engine_lifecycle_actions|ollama_model_shop|engine_checks_provider|model_rating_colors|engine_deck\/[a-z_]+)\.dart$/) printf "%5.1f%% %s\n", 100 * lh[k] / lf[k], k }' coverage/lcov.info | sort -n
```

Expected: «All tests passed!»; then `ollama_service_control.dart` and `engine_controller.dart` at 90.0 % or more (the first asks for the administrator password, the second guards DS4's cache), and every other line at 80.0 % or more. A file under its floor gets the missing tests in a `test:` commit. `coverage/` is ignored by git.

- [ ] **Step 4: Render the review pictures**

Run: `mkdir -p <scratchpad>/settings_png && SETTINGS_PNG=<scratchpad>/settings_png flutter test test/features/settings/settings_png_test.dart`, where `<scratchpad>` is this session's scratchpad directory, written out in full.
Expected: PASS. Then open and look at each of these, with Read:
- `settings_engine_1280.png` and `settings_engine_1280_light.png`: the deck across the top, the big card about two thirds wide with header → info → model → actions, three small cards beside it, DS4 «Acceso» and «In uso» in both cards that show it;
- `settings_engine_800.png`: the big card across, then three small cards in a row, then Instradamento;
- `settings_engine_custom_1280.png`: Personalizzato's three logos, its address and its own model;
- `settings_engine_ollama_stopped_1280.png`: «Avvia Ollama», no «ollama serve», and «Ollama è fermo…» in «Installazione di Ollama» and «Modelli di Ollama»;
- `settings_engine_restarting_1280.png`: «Riavvio…» on the big card and in its pill;
- `page_engine_log_ollama.png`: the journal line.
In none of them: an overflow stripe, or two indicators that disagree for one engine.

- [ ] **Step 5: Last checks**

Run: `grep -rn "ollama serve" lib/features/settings ; grep -n "runInShell" lib/core/services/ollama_service_control.dart ; git status --short`
Expected:
- no string literal with `ollama serve` in `lib/features/settings` (a comment saying why it is gone is fine): it stays only outside the Motore page, in `ai_chat_panel.dart` and `jarvis_presence_provider.dart`, as the spec says;
- no `runInShell`;
- `git status` shows only `graphify-out/` and `handoff/`.
