# Tool calling nativo — piano di implementazione

Design: [`../specs/2026-08-19-native-tool-calling-design.md`](../specs/2026-08-19-native-tool-calling-design.md)

Un commit per step. `flutter analyze` dopo ogni step; gate QA completo all'ultimo.

---

## Step 1 — `NativeToolCall` + accumulo SSE

**File**: `lib/core/services/ollama_service.dart`.

- `NativeToolCall { id, name, arguments }` (arguments = stringa JSON grezza).
- `chatCollected` accetta `tools`; li mette in body con `tool_choice: 'auto'`.
- Accumulo dei delta `tool_calls` su mappa per `index`.
- `lastToolCalls` getter, azzerato per chiamata come `lastUsage`.
- **Fix della trappola**: testo vuoto è un errore solo se anche i tool call sono
  vuoti.

**Test**: `test/core/services/ollama_service_tools_test.dart` — soli tool call,
argomenti frammentati, testo+tool insieme, nessun tool.

## Step 2 — Degrado per backend senza supporto

**File**: stesso.

- 400/422 con `tools` presenti → una ritentata senza, e memoizza
  `(baseUrl, model)` come "no native tools".
- Nessun ulteriore tentativo con tool per quella coppia.

**Test**: prima chiamata 400 → ritenta e riesce; seconda chiamata non manda
`tools`.

## Step 3 — Schemi dei tool

**File**: `lib/features/ai_assistant/services/agent_tool_schemas.dart` (nuovo).

Schema OpenAI per gli 8 tool di `ToolType`: `write_file`, `read_file`, `run`,
`fetch`, `search`, `status`, `verify`, `done`. Descrizioni prescrittive sul
*quando* chiamarli, non solo su cosa fanno.

**Test**: ogni `ToolType` eseguibile ha uno schema; nomi allineati a
`AgentToolCall.typeFromName`.

## Step 4 — Bridge nativo → `AgentToolCall`

**File**: `lib/features/ai_assistant/services/tool_call_parser.dart`.

`parseNative(List<NativeToolCall>)` che riusa la passata di recupero indulgente
sugli `arguments`.

**Test**: argomenti validi, malformati, tool sconosciuto.

## Step 5 — Wiring del runner

**File**: `agentic_runner.dart`, `ai_chat_controller.dart`.

- `AgentChatReply` porta i tool call nativi.
- `buildOllamaChat` passa gli schemi e li rilegge.
- Il runner preferisce i nativi; se assenti, parser a blocchi come oggi.

**Test**: nativi presenti → usati; assenti → fallback ai blocchi, invariato.

## Step 6 — Gate QA

`dart format` → `flutter analyze` (0 errori) → `flutter test` → build linux.
Commit, push del branch. **Nessun merge su `main`** senza ok utente.
