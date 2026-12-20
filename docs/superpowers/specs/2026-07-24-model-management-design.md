# Model Management v1 — Design

> **Date**: 2026-07-24
> **Status**: Approved by user ("Procedi")
> **Branch**: `feat/model-management`

## Problem

DS4 is the user's default backend, but the model plumbing hides what actually
happens:

1. **Invisible failover** — the DS4 preset silently falls back to Ollama on
   connection failure; nothing in the UI says which backend served a reply.
2. **Ambiguous "Online"** — the availability badge is true when EITHER backend
   answers, so "DeepSeek (DS4) · Online" can mean "Ollama is up".
3. **No user control over failover** — it cannot be disabled.
4. **DS4 is killed by its own slowness** — non-streaming `chat()` with a
   20-minute `receiveTimeout` aborts long generations (write_file steps), and
   `AgenticRunner._chatSafe` blindly retries the same 20-minute call
   (evidence: the 40:00-exact failure of 2026-07-23 19:24). DS4 as default is
   unusable for agent tasks without this fix.

## Goals (v1)

1. The chat header shows the backend that ACTUALLY served the last reply,
   with an explicit "failover" marker when it wasn't the primary.
2. Per-backend status dots (primary / fallback) replace the merged badge.
3. Settings toggle **"Failover automatico"** (default ON = today's behavior).
4. Agent-loop model calls stream (timeout applies between chunks, not to the
   whole generation) and timeouts are never blindly retried.

## Non-goals (v2+)

- Per-agent model assignment; parallel backends; latency/tok-s telemetry for
  DS4 (it exposes no /metrics); changing the DS4 default.

## Design

### 1. Which backend really answered (reactive)

- `OllamaService` gains `final void Function(String baseUrl)? onServed;`
  invoked wherever `_lastBackendUrl` is set after a successful request.
- `llm_client_provider.dart` gains
  `final activeBackendUrlProvider = StateProvider<String?>((_) => null);`
  and wires `onServed` in `llmClientProvider` to update it
  (`ref.read(activeBackendUrlProvider.notifier).state = url`).
- **Chip in the chat header** (`ai_chat_panel._buildHeader`): after the first
  reply, shows `LocalAiPresets.labelForUrl(active)` — purple pill when
  `active == service.baseUrl`, orange pill with text suffix `· failover` when
  it differs. Hidden while null (no request yet).

### 2. Per-backend status dots

- New `backendStatusProvider` (in `llm_client_provider.dart`):
  `FutureProvider<({bool primary, bool? fallback})>` — probes
  `GET <baseUrl>/v1/models` for the primary and, when configured, the
  fallback (fallback null = not configured). `OllamaService` gains
  `Future<bool> probe(String baseUrl)` (public, per-URL, 5s cap) used by both
  this provider and the existing availability checks.
- Header subtitle (`ai_chat_panel`): replaces the single Online/Offline badge
  with two dots + labels, e.g. `● DS4  ● Ollama` (green/red; fallback dot
  hidden when no fallback configured). The existing
  `llmAvailabilityProvider` keeps gating the composer (unchanged semantics:
  can send if ANY enabled backend answers).

### 3. Failover toggle

- `ExtendedAppSettings` gains `aiFailoverEnabled` (bool, default `true`),
  persisted exactly like its sibling settings; exposed in the Settings AI tab
  as a switch ("Failover automatico su backend secondario") near the backend
  preset selector.
- `llmClientProvider`: when `aiFailoverEnabled == false`, builds
  `OllamaService` with `fallbackBaseUrl: null` — no fallback attempts, and
  `isAnyBackendAvailable()` then reflects the primary only (existing code
  already behaves this way when no fallback is set). §2's status dots still
  show the fallback dot (grayed/struck label "off") so the user sees it's
  disabled, not down — implement as: fallback dot rendered gray with tooltip
  "failover disattivato" when the setting is off.

### 4. Streaming agent calls + honest retry

- `OllamaService`:
  - `chatStream` gains `CancelToken? cancelToken` (pass to Dio).
  - New `Future<String> chatCollected(List<ChatMessage> messages, {temperature,
    maxTokens, CancelToken? cancelToken})` — issues the STREAMING request
    (connection-time failover identical to `chatStream`), accumulates deltas
    into the full text, returns it. Dio applies `receiveTimeout` between
    chunks for stream responses, so a slow-but-alive generation survives.
    Sets `lastUsage` from a trailing `usage` object when the backend sends one
    (request includes `"stream_options": {"include_usage": true}`; tolerate
    backends that ignore it → `lastUsage = null`). Cancellation maps to
    `OllamaCancelledException` as in `chat()`.
  - Receive-timeouts (both `chat` and `chatCollected`) map to a new
    `class OllamaTimeoutException extends OllamaException` (message text
    unchanged from today's `_mapDioError` wording).
- `agentic_runner.dart`: new neutral `class AgentChatTimeout implements
  Exception` (transport-agnostic, like `AgentRunCancelled`).
  `_chatSafe` rethrows it without the aggressive-trim retry (the retry stays
  for every other error — it exists for 400 context-overflow).
- `buildOllamaChat` (`ai_chat_controller.dart`): switches from `ollama.chat`
  to `ollama.chatCollected`, and translates `OllamaTimeoutException` →
  `AgentChatTimeout` (alongside the existing cancelled translation).
- Plain chat UI paths (`sendMessageStream`) are untouched — they already
  stream.

## Error handling

- `onServed` / provider updates are fire-and-forget; a disposed ref must not
  throw (guard with try/catch as other fire-and-forget wiring does).
- `chatCollected` with zero received deltas and a closed stream → treated as
  an invalid-response `OllamaException` (not a silent empty string).
- Probes never throw; they return false.

## Testing

- Service: `chatCollected` accumulates SSE deltas (local HttpServer);
  mid-stream slowness under per-chunk timeout survives; cancel aborts with
  `OllamaCancelledException`; trailing usage parsed, absent → null; receive
  timeout → `OllamaTimeoutException`; failover disabled (no fallbackBaseUrl)
  → fallback server never hit.
- Runner: `_chatSafe` does NOT retry on `AgentChatTimeout` (one chat call),
  still retries on generic errors.
- Providers: `activeBackendUrlProvider` updated via `onServed`;
  `llmClientProvider` builds without fallback when the toggle is off;
  `backendStatusProvider` probes both URLs.
- Widgets: header chip shows primary vs `· failover`; two status dots render
  per state; settings switch persists the value.
- Gate: `flutter analyze` clean, full `flutter test`, linux debug build.

## Files touched (expected)

| File | Change |
|---|---|
| `lib/core/services/ollama_service.dart` | `onServed`, `probe`, `chatCollected`, `OllamaTimeoutException`, cancelToken on `chatStream` |
| `lib/features/settings/providers/llm_client_provider.dart` | `activeBackendUrlProvider`, `backendStatusProvider`, failover toggle wiring |
| `lib/features/settings/providers/extended_settings_provider.dart` | `aiFailoverEnabled` persisted |
| `lib/features/settings/widgets/ai/…` | failover switch in the AI tab |
| `lib/features/ai_assistant/services/agentic_runner.dart` | `AgentChatTimeout`, `_chatSafe` no-retry-on-timeout |
| `lib/features/ai_assistant/controllers/ai_chat_controller.dart` | `buildOllamaChat` → `chatCollected` + timeout translation |
| `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` | active-backend chip + per-backend dots |
| `test/…` | new/extended tests |
