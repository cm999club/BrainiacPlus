# Telemetria dal vivo — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One measure of the model's speed, taken where the tokens pass (the app's own client), shown by the header chip, the task card above the composer (with the reasoning in place) and the line under an answer — for llama-server, Ollama and ds4 alike. No reader may ever show «0 tok/s» while the model works.

**Architecture:** a process-wide `InferenceActivity` (`ChangeNotifier` + `ValueListenable<InferenceActivitySnapshot>`) fed by every `OllamaService` through a per-call handle (`InferenceCall`: `begin` → `servedBy` → `onEvent`/`onResponse` → `end`); calls are attributed to an `InferenceScope` (chat reply, task, background task, research) read from a zone value; a 4 Hz frame publishes snapshots only while a call is open and someone listens; leaves (`InferenceChip`, `RunCardLive`, `ReplyWaitIndicator`) listen with `ValueListenableBuilder`, the chat panel and the message list never rebuild on a tick. `/metrics` keeps only the average since server start and busy/queued; its per-scrape speed gauges go.

**Tech Stack:** Flutter/Dart, Riverpod (`Provider`, never `ChangeNotifierProvider` for the singleton), `package:flutter/foundation.dart` only in `lib/core/services/`; no new dependency; loopback only.

**Spec:** `docs/superpowers/specs/2026-10-20-live-telemetry-design.md` — decisions D1–D18, the «Modello dati» types, the `onEvent` table and the «Test» list are binding. Line numbers in the spec were read on `2133663b`; cite symbols, not lines.

## Global Constraints

- Branch `feat/live-inference-meter` from `main`, after `fix/research-thinking-budget` and `fix/overflow-not-refusal` are in (both rewrite the rejection blocks of `ollama_service.dart`). Order 1 → 2 → 3 → (4 ∥ 5) → 6; after task 3 nothing regresses and one can stop.
- Locked: `lib/main.dart`, `pubspec.yaml`. Never write into another worktree.
- No model call in tests: fake `HttpServer` on a random port as in `test/core/services/ollama_service_thinking_test.dart` (port 8081 may belong to the real llama-server). GPU only in task 6, free and one inference at a time.
- Italian copy, `AppIcons`, `HudTheme` colours (`hud_palette_guard_test`); the agent's `status` tool stays English.
- Invariants to keep by test: no reader text matches `\b0([.,]0)? tok/s`; no bare number that is not of the current call (prefix «ultima» / «media»); a card never shows another scope's call; ≤ 4 notifications per second; no timer without listeners; no pending timer after unmount.
- Gates before each commit: `dart format lib test`, `flutter analyze` zero issues, the task's tests; full `flutter test` (never piped) after tasks 2, 3, 5 and 6. Semantic English commits, single trailer `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`. `merge --no-ff`; push only with the user's standing OK.

## Review Focus

- **Zone attribution** (`InferenceScope.bind` over an `async*` stream): the `finally` of `chatStream` must run inside the scope when the listener leaves the `await for` on «Ferma» → `CallEnd.cancelled`, never `error`. Test in task 1 and 2.
- **Usage merge**: with `timings_per_token` a chunk of only `timings` after the usage chunk must keep `completion_tokens` (`Usage.mergedOver`). Test in task 2.
- **T6 keys** (`timings_per_token`, `return_progress`) only when the attempt url equals `liveTimingsBaseUrl`, never to the reserve. Test in task 2.
- **Rebuild budget**: 20 meter publications → zero rebuilds of `AiChatPanel`. Test in task 3.
- **Overflow**: the card at 320 × 800 with every datum. Test in task 4.

---

### Task 1: The meter — handle, snapshot, speed, stall, estimate, scopes, provider

**Files:**
- Create: `lib/core/services/inference_call.dart`, `lib/core/services/inference_activity.dart`, `lib/core/providers/inference_activity_provider.dart`
- Test: `test/core/services/inference_activity_test.dart`, `test/core/services/inference_activity_throttle_test.dart`

**Interfaces (Produces):**
```dart
enum InferencePhase { reading, thinking, writing, calling }
enum CallEnd { ok, cancelled, error }
enum ScopeKind { chat, task, research, background }
class PromptProgress { final int total, cached, processed; double get fraction; }
class RateMeter { /* S, T with τ = 2 s; speed held until the next piece; EWMA of gaps g ← 0.8g + 0.2Δ; stall over max(2 s, 4g) */ }
class TokenCalibration { /* k (0.5–16), c (1.5–8) per (url, model), learnt from calls with completion_tokens ≥ 32 */ }
class InferenceCall { void servedBy({required String url, required String model, bool reserve = false}); void onEvent(Map<String, Object?> json); void onResponse(Map<String, Object?> body); void end(CallEnd how); }
class InferenceCallSnapshot { /* id, scope, url, model, reserve, streaming, phase, elapsed, timeToFirstToken, outputTokens, outputExact, promptTokens, promptReread, promptProgress, tokensPerSecond, silentFor, finalTokensPerSecond, finalRateFromServer, thoughtTail, toolNames, finishReason, end */ }
class InferenceScope { InferenceScope(ScopeKind kind, {Object? owner}); Future<T> run<T>(Future<T> Function() body); Stream<T> bind<T>(Stream<T> s); }
class ScopeTotals { int promptTokens, promptReread, outputTokens; bool exact; Duration generation; int calls; }
class ThoughtSnapshot { String callId, text; bool live; Duration thinking; }
class InferenceActivity extends ChangeNotifier implements ValueListenable<InferenceActivitySnapshot> {
  static final instance = InferenceActivity();
  InferenceActivity({DateTime Function()? now, Duration frame = const Duration(milliseconds: 250)});
  InferenceCall begin({required String url, required String model, required bool streaming});
  InferenceCallSnapshot? callOf(InferenceScope s); ScopeTotals totalsOf(InferenceScope s); ThoughtSnapshot? thoughtOf(InferenceScope s); void closeScope(InferenceScope s);
}
class InferenceActivitySnapshot { List<InferenceCallSnapshot> open; InferenceCallSnapshot? current, lastCompleted; }
final inferenceActivityProvider = Provider<InferenceActivity>((_) => InferenceActivity.instance);
```

**Tests (red first, names as in the spec «Misuratore, puro»):** speed 50 ± 1 after 3 s; 50 → 20 within 37 % after 2 s and 5 % after 6 s; a 10-token burst at Δt = 0 never over 2×; null while warming up; under 0.5 hidden; value held in silence; stall at 2.5 s after 50 tok/s but not after a ds4-like stream; `k ≈ 1` with one token per piece; 3 tokens per delta with usage → next call within 5 %; a 3 000-char tool delta counted by chars and `k` not learnt; «~» without usage; estimate → exact without a speed jump; phases incl. `<think>` in content and the role-only chunk; tail ≤ 6 000 chars keeps the end; usage, `prompt_n + cache_n`, `promptReread`, `prompt_progress` both shapes; reset between calls, `lastCompleted` rules (error never, cancelled under 32 tokens never), `end` twice harmless; scopes: `run`/`bind` incl. an `async*` whose `finally` runs on `break`, two scopes at once, sticky `current`, `ownOpen`, totals, `thoughtOf` survives a call that does not think, `closeScope` prunes, cap 32. Throttle (`testWidgets`, fake time): 1 000 pieces in 2 s with a listener → ≤ 9 notifications; `begin` on a quiet meter publishes at once; no timer without listeners; removing the last listener stops it; nothing pending after unmount.

- [x] Step 1: write the two test files, run them red.
- [x] Step 2: `inference_call.dart` (RateMeter, TokenCalibration, PromptProgress, InferenceCall, snapshot).
- [x] Step 3: `inference_activity.dart` (scopes via `runZoned` + forwarding `StreamController`, frame timer born in the listener's zone, 32-scope cap) and the provider.
- [x] Step 4: gates; commit `feat(llm): an inference meter measures each call from the stream` then `feat(llm): inference scopes attribute a call to a chat, a task, a research or the queue`.

---

### Task 2: The client feeds the meter; llama-server counts tokens live

**Files:**
- Modify: `lib/core/services/ollama_service.dart` (ctor `InferenceActivity? activity`, `String? liveTimingsBaseUrl` default `LocalAiPresets.llamacppBaseUrl`; `begin` first line of `chat` (`streaming: false`), `chatStream`, `chatCollected`; `servedBy` inside `_postStream` through a new `InferenceCall? call` parameter with `reserve: i > 0`; `call.onEvent(json)` right after `jsonDecode(payload)` and before the empty-`choices` `continue`; `onResponse` in `chat`; one `try/finally` per method with `var how = CallEnd.cancelled` → `ok` on `[DONE]`/end of loop, `error` on non-cancel branches, `OllamaEmptyReplyException` → `error`; `Usage` gains `promptProcessed`, `promptCached`, `predicted`, `promptTokensPerSecond` and `Usage mergedOver(Usage? older)`; `_parseUsage` merges; `timings_per_token: true` + `return_progress: true` only when the attempt url equals `liveTimingsBaseUrl`), `lib/features/settings/providers/llm_client_provider.dart` (pass `ref.read(inferenceActivityProvider)`)
- Test: `test/core/services/ollama_service_activity_test.dart` (new); `ollama_service_stream_usage_test.dart`, `ollama_service_reasoning_test.dart`, `ollama_service_thinking_test.dart` unchanged and green

**Tests (spec «Servizio»):** `chatStream` phases/exact tokens/final rate from timings and identical emitted text; `chatCollected` thought to the tail not the text, tools → `calling` + names, `finish_reason` recorded; `chat` non-streaming with and without timings; `break` → `cancelled`, `CancelToken` → `cancelled`, 500 → `error` with `lastCompleted` unchanged, empty reply → `error`; reserve = one call with `reserve`; `scope.bind(chatStream)`, `scope.run(chatCollected)` and `buildOllamaChat` inside `scope.run` attribute; T6 keys only on `liveTimingsBaseUrl` and never to the reserve; `predicted_n` per piece → `outputExact` mid-stream; a `prompt_progress` chunk → `promptProgress`; a timings-only chunk after the usage chunk keeps `completion_tokens`.

- [x] Step 1: tests red (fake `HttpServer`, random port).
- [x] Step 2: the ≈ 60-line diff in `ollama_service.dart` (no behaviour change but the usage merge), the provider line.
- [x] Step 3: gates + full suite; commit `feat(llm): OllamaService feeds the inference meter from chat, chatStream and chatCollected` then `feat(llm): llama-server counts tokens live on the llamacpp url only`.

---

### Task 3: Scopes in the chat, the task, the queue and the research; the answer line and the task report

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (ctor `InferenceActivity? inferenceActivity`, provider passes it; reply: `InferenceScope(ScopeKind.chat, owner: this)` + `scope.bind(llm.chatStream(...))`, the non-streaming fallback and the pipeline `chat()` path in `scope.run`, `closeScope` in `finally` after the final stats; `_runAgent`: `ScopeKind.task` scope, `state.activity.copyWith(inferenceScope: scope)`, every `AgentActivity.start` in `_runAgent` carries it, `await scope.run(() => driver.drive(...))`, `closeScope` after the report; `runStats` from `totalsOf`: «~4,1k token · ~38 tok/s · 3 min 41 s» over generation time only), `lib/features/ai_assistant/models/agent_activity.dart` (`InferenceScope? inferenceScope`, `DateTime? lastStepAt` set by `_applyStep`, `copyWith`; `phaseLabel` leaves for `run_card_text.dart` in task 4 — keep it until then), `lib/features/ai_assistant/controllers/background_agents_provider.dart` (`run:` body in `InferenceScope(ScopeKind.background).run`, one per task), `lib/features/ai_assistant/research/research_controller.dart` (`InferenceScope(ScopeKind.research).run(() => pipeline.run(...))`), `lib/features/ai_assistant/models/answer_stats.dart` (`measuredTokensPerSecond`, JSON key, precedence reported → measured → computed, «~» with measured and no usage, `AnswerClock.snapshot(..., call)`), `lib/features/ai_assistant/widgets/chat/answer_meta.dart` (the source words in the tooltip)
- Test: `test/features/ai_assistant/ai_chat_controller_inference_test.dart` (new), `test/features/ai_assistant/models/answer_stats_test.dart`, `test/features/ai_assistant/answer_meta_test.dart`, `test/features/ai_assistant/models/agent_activity_test.dart`

**Tests:** a chat reply opens a `chat` scope of this controller and closes it; a task opens `task`, `activity.inferenceScope` set, the report has «~… token · ~… tok/s» from the totals; **20 meter publications → zero rebuilds of `AiChatPanel`** (`debugOnRebuildDirtyWidget`, with `chat_send_harness.dart`); `answer_stats`: precedence, «~», JSON round-trip and old history without the key, **agreement**: the chip's «ultima» number and the line's are the same double; `answer_meta`: the source words; `agent_activity`: `copyWith` of the two new fields.

- [x] Step 1: tests red.
- [x] Step 2: the scopes (no meter state in `AiChatState`), the answer line, the report.
- [x] Step 3: gates + full suite; commit `feat(chat): every reply, task, background task and research runs in its inference scope` then `feat(chat): the answer line and the task report take their numbers from the meter`.

---

### Task 4: The card — context window, live rows, reasoning in place, RepaintBoundary

**Files:**
- Create: `lib/core/services/context_window_service.dart` (`windowFor(url) → Future<ContextWindow?>` {tokens, source server|preset}; injectable fetcher like `MetricsFetcher`; `/slots` `[0].n_ctx` → `/props` `default_generation_settings.n_ctx` → `EngineProfile.serverContextTokens` (65 536 llamacpp, 100 000 ds4, null Ollama) → null; timeout 1 s; cache per url 10 min invalidated on the first error; loopback only; never throws), `contextWindowProvider` (`FutureProvider.autoDispose.family<ContextWindow?, String>`) in `inference_activity_provider.dart`, `lib/features/ai_assistant/widgets/chat/run_card_text.dart` (pure: phase labels in Italian, metric strings, plurals «1 comando / 3 comandi», `tailLine(text, maxChars)`, cache tooltip with and without `promptReread`), `lib/features/ai_assistant/widgets/chat/run_card_live.dart` (leaf on `callOf(activity.inferenceScope)`: row 1 phase + step n + tool/file + elapsed; row 2 live tok/s or «legge il contesto · 41 %» or «in silenzio da N s» (amber), token in/out of the call and of the run, context fill «12k / 65k» white < 80 %, amber ≥ 80 %, red ≥ 95 %, badges «riserva» / «al limite», GPU % · VRAM unchanged; row 3 files «2 scritti · 19 letti · mappa ×3 · 1 comando»; row 4 «🧠 sta ragionando · 14 s» + `tailLine`, tap → `ReasoningPanel(key: ValueKey(callId), initiallyExpanded: true, onExpandedChanged:)` in place, body ≤ 300 px)
- Modify: `lib/features/ai_assistant/widgets/chat/neural_dashboard.dart` (`LayoutBuilder` outside `IntrinsicHeight`, `compact`/`tailChars`, `RepaintBoundary` around the pulse, stops watching `inferenceTelemetryProvider`), `lib/features/ai_assistant/widgets/chat/reasoning_panel.dart` (`ValueChanged<bool>? onExpandedChanged`), `lib/core/theme/app_icons.dart` (the icons the card needs), `lib/features/ai_assistant/models/agent_activity.dart` (drop `phaseLabel`)
- Test: `test/core/services/context_window_service_test.dart`, `test/features/ai_assistant/run_card_text_test.dart`, `test/features/ai_assistant/neural_dashboard_test.dart` (rewritten, Italian, `ProviderScope` overriding `inferenceActivityProvider`), `test/features/ai_assistant/reasoning_panel_test.dart`

**Tests:** context window: `/slots`; `/slots` 404 → `/props`; both down → preset; Ollama url → null; malformed JSON → preset; timeout → preset; cache (one fetch, two reads); non-loopback → null without a fetch. Card: every phase label; «passo 3», «2 scritti», «19 letti», «3 comandi», «verifica in sospeso»; row 2 with and without speed, «in silenzio», «ultima»; context hidden on an Ollama url, coloured at 80/95 %; «riserva» and «al limite»; another scope's call invisible; the reasoning row only with a thought, tap → expanded `ReasoningPanel` with the tail, its header closes it; **320 × 800 with everything → no overflow**; the clock dies on unmount. `run_card_text`: labels, plurals, `tailLine`, cache tooltip. `reasoning_panel`: `onExpandedChanged` on the header tap.

- [x] Step 1: tests red.
- [x] Step 2: the service + provider; the pure text; the live leaf; the dashboard and panel changes.
- [x] Step 3: gates; commit `feat(llm): the context window of a server — /slots, then /props, then the preset` then `feat(chat): the task card shows its run's call — live rows, context window and the reasoning in place`.

---

### Task 5: The chip and the wait line; the speed gauges go

**Files:**
- Create: `lib/features/ai_assistant/widgets/chat/inference_chip.dart` (`inferenceView(snapshot, telemetry, owner)` pure → text/tooltip/origin: this chat's open call first, then others' current with «· in background», «· ricerca», «· altra chat», «· altro»; busy without a rate → «legge il contesto…» + elapsed; idle → «ultima ~47 tok/s» or «media 47 tok/s»; `InferenceChip` maxWidth 190 next to `JarvisVoiceLine`; `ReplyWaitIndicator` for the four cases before the first chunk)
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (chip in the header, `_buildTypingIndicator` → `ReplyWaitIndicator`, no panel-level `ref.watch(inferenceTelemetryProvider)`, the comment near the old `_buildTelemetryLine` updated), `lib/core/services/inference_telemetry_service.dart` (drop `predictedTokensPerSecond`/`promptTokensPerSecond`; `hasData` = `averagePredictedTps != null || requestsProcessing != null`; `read()` returns `t.hasData ? t : null`), `lib/features/settings/.../engine_profiles.dart` (`speedLine`: «media 47 tok/s · lettura 900 tok/s», no «ora X», signature unchanged), `lib/core/services/system_status_report.dart` (`inferenceStatusLine(InferenceActivitySnapshot, InferenceTelemetry?)` pure, English) and `_systemStatus` in `ai_chat_controller.dart`
- Test: `test/features/ai_assistant/inference_chip_test.dart` (new), `test/core/services/inference_telemetry_service_test.dart`, `test/features/settings/engine_profiles_test.dart`, `test/core/services/system_status_report_test.dart`

**Tests:** every row of the chip table, the origins, «ultima»/«media» prefixes, the invariants (`\b0([.,]0)? tok/s` never; no bare non-live number) over all states; `ReplyWaitIndicator` four cases; hidden without data; the timer dies on unmount; telemetry service without the gauges; `speedLine` says «media»; `inferenceStatusLine` three forms + «busy» suffixes.

- [x] Step 1: tests red.
- [x] Step 2: the chip and the removals.
- [x] Step 3: gates + full suite; commit `feat(chat): the header chip and the wait line read the meter` then `fix(telemetry): the /metrics speed gauges go — readers say «media» or «ultima»`.

---

### Task 6: Live check, the design in `docs/` with its Esito, one fact line in CLAUDE.md

**Files:**
- Create: `test/live/inference_activity_live_test.dart` (`@Tags(['live'])`, skipped unless `TELEMETRY_LIVE=1`, modelled on `test/live/research_live_check_test.dart`; steps 1–5 of the spec «Prova dal vivo»: `/slots` + `/props` `n_ctx`; call A ≈ 6 000-token prompt, `thinking: false`, `maxTokens: 200`, `chatStream` — asserts a live `tokensPerSecond > 0` before the end, `outputExact` mid-stream, a `promptProgress`, `promptTokens` after; two `/metrics` reads 50 ms apart printed not asserted; call B same prompt `maxTokens: 50` prints `prompt_tokens` vs `prompt_n` (cache proof); call C short prompt, thinking on, `chatCollected`, `maxTokens: 400` — asserts the `thinking` phase and a non-empty tail while the returned text has no thought)
- Modify: `docs/superpowers/specs/2026-10-20-live-telemetry-design.md` (section «Esito (<date>)» with the numbers and the `prompt_progress` shape seen; it restates D4 in the weighted form `S ← S·d + n·w`, `w = τ(1 − d)/Δt`, as `RateMeter.piece` ships it — the unweighted form reads 21 % high on a 0,8 s stream), `.claude/CLAUDE.md` («Fatti non deducibili dal codice»: the meter, the T6 keys, the gauges gone)

**Run:** GPU free (`pgrep -f project_agent_drive_test` empty, `/slots` idle), app not answering: `TELEMETRY_LIVE=1 flutter test test/live/inference_activity_live_test.dart` (≈ 25 s of GPU). If the last `prompt_progress` has `processed != total`, `PromptProgress.fraction` becomes `processed / (total − cache)` and its pure test follows.

- [x] Step 1: the live test; run it once; paste the numbers.
- [x] Step 2: the Esito and the CLAUDE.md line.
- [x] Step 3: gates + full suite; commit `test(llm): a live check of the inference meter on llama-server` then `docs(telemetry): the design's Esito has the live numbers; CLAUDE.md names the meter`.
