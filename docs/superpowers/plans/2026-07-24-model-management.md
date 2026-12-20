# Model Management v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the backend layer honest and DS4-viable: show which backend really served each reply, per-backend status dots, a failover on/off setting, streaming agent-loop calls (per-chunk timeout), and no blind retry after a timeout.

**Architecture:** `OllamaService` grows a served-backend callback, a per-URL `probe`, a streaming-accumulating `chatCollected`, and a typed `OllamaTimeoutException`. Riverpod providers in `llm_client_provider.dart` expose active-backend and per-backend status; the failover setting gates the fallback URL at client-construction time. The agent transport (`buildOllamaChat`) switches to `chatCollected` and translates timeout → neutral `AgentChatTimeout`, which `_chatSafe` refuses to retry.

**Tech Stack:** Flutter/Dart, Riverpod 2.x, Dio 5.x streaming (SSE). No new dependencies. No locked files.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-24-model-management-design.md` — read first.
- DS4 stays the default preset; today's failover behavior stays the default (`aiFailoverEnabled: true`).
- Plain-chat streaming paths (`sendMessageStream`) untouched.
- Every task: failing test → verify → implement → pass → `flutter analyze` clean → commit with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>` trailer. Adapt test helpers to each existing test file's conventions (read before writing).

---

### Task 1: `OllamaService` — `OllamaTimeoutException`, `probe`, `onServed`

**Files:**
- Modify: `lib/core/services/ollama_service.dart`
- Test: `test/core/services/ollama_service_backend_test.dart` (new; local `HttpServer` pattern from `ollama_service_failover_test.dart`)

**Interfaces (produced):**
- `class OllamaTimeoutException extends OllamaException { OllamaTimeoutException(super.message); }` — thrown by `_mapDioError` for `DioExceptionType.receiveTimeout` (same message text as today).
- `final void Function(String baseUrl)? onServed;` (constructor param) — called right after every assignment of `_lastBackendUrl` from a successful request (`chat`, `chatStream`, `isAnyBackendAvailable` EXCLUDED — only real request paths `chat`/`chatStream`, and later `chatCollected`). Wrap the callback in try/catch (fire-and-forget contract).
- `Future<bool> probe(String baseUrl)` — `GET <normalized(baseUrl)>/v1/models`, 5s receive cap via per-request `Options`, returns `statusCode == 200`, never throws.

**Test behavior:** receive-timeout (server that accepts then stalls, service built with a short `receiveTimeout: Duration(seconds: 1)`) → `throwsA(isA<OllamaTimeoutException>())`; `onServed` fires with the serving URL on success and with the FALLBACK url when the primary is down; `probe` true on a 200 server, false on a closed port.

- [x] Step 1: failing tests → Step 2: implement → PASS, `flutter test test/core/services/` all green, analyze clean
- [x] Step 3: commit `feat(ollama): typed timeout, per-URL probe, served-backend callback`

---

### Task 2: `chatCollected` — streaming accumulation with usage + cancel

**Files:**
- Modify: `lib/core/services/ollama_service.dart`
- Test: extend `test/core/services/ollama_service_backend_test.dart`

**Interfaces (produced):**
- `chatStream(..., {CancelToken? cancelToken})` — pass to `_dio.post`; a `DioExceptionType.cancel` anywhere maps to `OllamaCancelledException`.
- `Future<String> chatCollected(List<ChatMessage> messages, {double temperature = 0.7, int? maxTokens, CancelToken? cancelToken})`:
  - request body identical to `chatStream` plus `'stream_options': {'include_usage': true}`;
  - connection-time failover identical to `chatStream` (reuse/factor its attempt loop — prefer extracting a private `Future<Response<dynamic>> _postStream(...)` helper used by both rather than duplicating);
  - consumes the SSE stream like `chatStream`'s parser, appending deltas to a buffer; additionally, when a payload's JSON has a `usage` map, parse it into `lastUsage` (else, at the end, `lastUsage = null` — reset per call, matching `chat()`'s semantics);
  - `[DONE]` or stream end → if buffer is empty throw `OllamaException('Invalid response format …')`, else `onServed`, return the text;
  - Dio applies `receiveTimeout` BETWEEN chunk reads on stream responses — that is the point of this method; a stalled stream still maps to `OllamaTimeoutException`.

**Test behavior:** SSE server emitting 3 delta chunks + usage chunk + `[DONE]` → returns concatenated text, `lastUsage` parsed; without usage chunk → `lastUsage == null`; chunks spaced slower than total-but-faster-than-per-chunk timeout → succeeds (server with `receiveTimeout: 2s`, 3 chunks 1s apart → total 3s > 2s but per-chunk 1s < 2s); cancel mid-stream → `OllamaCancelledException`; stall after first chunk → `OllamaTimeoutException`; empty stream → `OllamaException`.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(ollama): chatCollected — streamed generation with per-chunk timeout, usage, cancel`

---

### Task 3: Agent transport on streaming + honest retry

**Files:**
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart` (`class AgentChatTimeout implements Exception { const AgentChatTimeout(); }`; `_chatSafe` gains `on AgentChatTimeout { rethrow; }` before the generic catch)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`buildOllamaChat`: `ollama.chat(...)` → `ollama.chatCollected(...)`; add `on OllamaTimeoutException { throw const AgentChatTimeout(); }` beside the cancelled translation)
- Test: extend `test/features/ai_assistant/agentic_runner_test.dart`

**Test behavior:** a chat fake throwing `AgentChatTimeout` → exactly ONE chat call (no trim-retry) and the error propagates out of `run()` as it would today for other exceptions (i.e. `run` rethrows — verify against current `_chatSafe`/`run` behavior: generic errors propagate to the caller after the retry; timeout must propagate after ZERO retries); a fake throwing a generic `Exception` twice → two calls (retry preserved).

- [x] Step 1: failing tests → Step 2: implement → PASS (`test/features/ai_assistant/` full) + analyze clean
- [x] Step 3: commit `feat(agent): stream agent generations; never blind-retry a timeout`

---

### Task 4: Failover setting + client/provider wiring

**Files:**
- Modify: `lib/features/settings/providers/extended_settings_provider.dart` (`aiFailoverEnabled`, default true — follow EXACTLY how sibling bool settings are declared/persisted/copied there; read the file first)
- Modify: `lib/features/settings/providers/llm_client_provider.dart`
- Test: `test/features/settings/llm_client_provider_test.dart` (new or extend existing settings tests — check `test/features/settings/` conventions)

**Interfaces (produced) in `llm_client_provider.dart`:**

```dart
/// Base URL of the backend that served the most recent reply (null before
/// the first one). Drives the header's active-backend chip.
final activeBackendUrlProvider = StateProvider<String?>((ref) => null);

/// Per-backend reachability: primary always probed; fallback null when the
/// preset has none OR failover is disabled (the UI renders it gray).
final backendStatusProvider =
    FutureProvider<({bool primary, bool? fallback})>((ref) async { ... });
```

`llmClientProvider`: builds the service with `fallbackBaseUrl: settings.aiFailoverEnabled ? target.fallbackBaseUrl : null` (same for fallbackModel) and `onServed: (url) { try { ref.read(activeBackendUrlProvider.notifier).state = url; } catch (_) {} }`.
`backendStatusProvider` probes `service.probe(service.baseUrl)` and, when a fallback URL is configured on the resolved TARGET (regardless of toggle, so the dot can show "off"): if the toggle is off return `fallback: null`; else probe it. (Consequence: `(primary:…, fallback:null)` covers both "none configured" and "disabled" — the UI distinguishes via the settings value, which it watches anyway.)

**Test behavior:** with a `ProviderContainer` overriding `extendedSettingsProvider`: toggle off → `llmClientProvider` has `fallbackBaseUrl == null`; toggle on (ds4 preset) → non-null; `onServed` wiring updates `activeBackendUrlProvider`.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(settings): failover toggle + active-backend and per-backend status providers`

---

### Task 5: UI — header chip, status dots, settings switch

**Files:**
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (`_buildHeader`)
- Modify: the Settings AI tab widget (find it: `graphify query "AI settings tab backend preset selector widget"` or `ls lib/features/settings/widgets/ai/`) — add the failover `SwitchListTile`-style row styled like its neighbors
- Test: `test/features/ai_assistant/backend_header_test.dart` (new) + extend the AI-settings-tab test if one exists

**Header behavior:**
- Active-backend chip: watch `activeBackendUrlProvider` + the service from `ollamaServiceProvider`; null → nothing; equal to `service.baseUrl` → purple pill `LocalAiPresets.labelForUrl(url)`; different → orange pill `'${LocalAiPresets.labelForUrl(url)} · failover'`. Reuse the `_pill`-style container pattern from `background_agents_panel.dart` (or the header's existing badge style — match what's there).
- Status dots: watch `backendStatusProvider`; render `● <primaryLabel>` green/red and, when the resolved target HAS a fallback, `● <fallbackLabel>` green/red — gray with tooltip `'failover disattivato'` when `aiFailoverEnabled` is false. This REPLACES the current single Online/Offline badge in the header; the composer gating (`llmAvailabilityProvider`) stays as is.

**Test behavior:** widget test with overridden providers: (a) active = primary → purple chip text without `failover`; (b) active = fallback URL → chip text contains `failover`; (c) statuses render two dot labels; settings switch toggles and persists via the overridden settings notifier.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(ui): honest backend header — active chip, per-backend dots, failover switch`

---

### Task 6: Full verification (orchestrator's — skip)

- [ ] `flutter analyze` clean; full `flutter test`; `flutter build linux --debug`.
