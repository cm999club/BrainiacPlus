# Chat ask cards Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The agent can ask the person a structured question in chat (an `ask` tool), and every confirmation it needs (MCP trust gate, risky command, package) becomes an in-chat card instead of a modal dialog, answerable by click, keyboard, typed text or — for questions only — voice.

**Architecture:** A pure-Dart interaction model (`InteractionRequest` / answers) and a broker (`InteractionBroker`, one per app, Riverpod provider) that holds pending requests as futures. The executor reaches the person through injected callbacks, as today; the chat controller implements them with the broker; `AiChatPanel` renders pending requests as cards at the end of the message list and stores answered ones in the transcript (`AiMessage.interaction`). No chat panel on screen → the existing dialogs.

**Tech Stack:** Flutter, Riverpod, existing agent tool pipeline (`agent_tool_schemas.dart`, `agent_tool_call.dart`, `tool_call_parser.dart`, `agent_tool_executor.dart`, `execution_policy.dart`).

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (D1–D5).

## Global Constraints

- Question limits (AskUserQuestion): 1–4 questions per call; 2–4 options per question; `header` ≤ 12 chars; `label` ≤ 60 chars; `description` ≤ 160 chars. A free-text row «Altro…» is added by the UI when `allowText` is true (default true).
- Shorthand accepted for small models: `{"question": "...", "options": ["a", "b"]}` = one question, labels only.
- Unattended (background queue, team personas) output of `ask`, verbatim: `Nessuno a cui chiedere: decidi tu e scrivi l'ipotesi all'inizio del riepilogo.`
- Skipped card output: `La persona ha saltato la domanda: decidi tu e dichiara l'ipotesi.`
- Stopped run output: `Run fermata mentre aspettava una risposta.`
- Approval buttons, verbatim: «Consenti una volta», «Sempre per questo progetto» (MCP only), «Non consentire». Line under the title: «Non succede niente finché non rispondi.»
- «Sempre» only for MCP calls; risky commands and packages never offer it (spec D3).
- Voice may answer questions, never approvals (spec D5).
- The `ask` tool description must say: never ask for passwords, keys or tokens.
- Schema text short (ds4 prefill cost), Italian like the `apps` tool.
- No `print`/`debugPrint`; `ConsumerWidget`; theme tokens from `HudTheme`/`AppIcons`.
- Gates: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

- Model sends options as plain strings, or 1 option, or 7 options → shorthand accepted; out-of-range counts rejected with a message naming the limit, never a crash.
- The run is stopped (Stop button) while a card is pending → the future completes with the stopped output, the card disappears, nothing hangs.
- The person navigates away from the chat while the agent waits → card still there on return; a confirmation that arrives with no chat panel mounted uses the dialog.
- App restarted with a pending card in the saved transcript → shown as «senza risposta», not clickable.
- Two runs (chat + project chat) asking at once → each card answers its own request id.

---

### Task 1: Interaction model

**Files:**
- Create: `lib/features/ai_assistant/models/interaction.dart`
- Test: `test/features/ai_assistant/interaction_model_test.dart`

**Interfaces:**
- Produces:
  - `enum InteractionKind { question, approval }`
  - `class InteractionOption { final String label; final String? description; }`
  - `class InteractionQuestion { final String header; final String question; final List<InteractionOption> options; final bool multiSelect; final bool allowText; }`
  - `enum ApprovalScope { once, project, never }` (what the person chose)
  - `class InteractionRequest { final String id; final InteractionKind kind; final String title; final String? detail; final List<InteractionQuestion> questions; final bool offerAlways; final String? actionKind; final String? sessionId; }` — `questions` empty for approvals; `actionKind` like `mcp:gridcraft`.
  - `class InteractionAnswer { final Map<String, List<String>> choices; final Map<String, String> texts; final ApprovalScope? approval; final bool skipped; }` keyed by question text.
  - `String InteractionAnswer.toModelText(InteractionRequest r)` → lines `"<question>" → "<label>[, <label>]"` plus `(testo: …)` for free text; skipped → the skipped output from Global Constraints.
  - `toJson`/`fromJson` on request and answer (unknown kind → null, never throw).
  - `class InteractionRecord { final InteractionRequest request; final InteractionAnswer? answer; }` with JSON, for the transcript.

- [ ] **Step 1: Write failing tests** — `toModelText` single choice gives `'"Che stile?" → "Minimal"'`; multiSelect joins with `, `; free text appended as ` (testo: più scuro)`; skipped returns the skipped output; JSON round trip of request + answer equal by fields; `fromJson({'kind':'x'})` is null.
- [ ] **Step 2: Run** `flutter test test/features/ai_assistant/interaction_model_test.dart` — FAIL (file missing).
- [ ] **Step 3: Implement** the classes above, immutable, `const` constructors.
- [ ] **Step 4: Run** the test — PASS.
- [ ] **Step 5: Commit** `feat(chat): interaction model for questions and approvals`.

### Task 2: `ask` tool schema, type, parser, policy

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart` (add `ask` before `done`, ~l.343)
- Modify: `lib/features/ai_assistant/models/agent_tool_call.dart` (`ToolType.ask`, `typeFromName`, `nameOf`, new field `final String? askJson;`)
- Modify: `lib/features/ai_assistant/services/tool_call_parser.dart` (native + fenced paths fill `askJson` with the raw JSON of `questions`, or of `{question, options}`)
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`ToolType.ask => CapabilityClass.bookkeeping`)
- Create: `lib/features/ai_assistant/services/ask_tool.dart`
- Test: `test/features/ai_assistant/ask_tool_test.dart`

**Interfaces:**
- Consumes: Task 1 types.
- Produces: `({List<InteractionQuestion> questions, String? error}) parseAskQuestions(String askJson)` in `ask_tool.dart`.

Schema text (exact): name `ask`, description `Fai una domanda alla persona quando la scelta è sua (stile, priorità, quale file). 1-4 domande, 2-4 opzioni ciascuna; la consigliata per prima. Mai password, chiavi o token.` Parameters: `questions` (array of `{header, question, options:[{label, description}], multiSelect}`), plus the shorthand `question` (string) and `options` (array of strings); none required at schema level (the parser checks).

- [ ] **Step 1: Failing tests** — alignment: `AgentToolSchemas.names` contains `ask` and `AgentToolCall.typeFromName('ask') == ToolType.ask` and `nameOf(ToolType.ask) == 'ask'`; `capabilityOf(ToolType.ask) == CapabilityClass.bookkeeping`; `parseAskQuestions('{"question":"Colore?","options":["Blu","Rosso"]}')` gives 1 question with header `'Domanda'` and 2 labels; 5 questions → error containing `1-4`; 1 option → error containing `2-4`; header 20 chars → trimmed to 12; invalid JSON → error, no throw; native tool call with `questions` array fills `askJson`.
- [ ] **Step 2: Run** `flutter test test/features/ai_assistant/ask_tool_test.dart` — FAIL.
- [ ] **Step 3: Implement.** Add `ToolType.ask` to every exhaustive switch the analyzer flags (executor dispatch, `_updateGate` no-dirty group, graph recorder no-artifact group, `isChangingTool` → false, `_applyStep`, `_historyDigest`, `_verbs` → `'chiede'`), the way `apps` was added (craft spec «Agent tool `apps`»).
- [ ] **Step 4: Run** the test plus `flutter analyze` — PASS, no missing-case warnings.
- [ ] **Step 5: Commit** `feat(agent): ask tool schema and parser`.

### Task 3: Interaction broker

**Files:**
- Create: `lib/features/ai_assistant/services/interaction_broker.dart`
- Create: `lib/features/ai_assistant/providers/interaction_broker_provider.dart`
- Test: `test/features/ai_assistant/interaction_broker_test.dart`

**Interfaces:**
- Produces:
  - `class InteractionBroker { Future<InteractionAnswer?> request(InteractionRequest r); void answer(String id, InteractionAnswer a); void cancel(String id); void cancelSession(String sessionId); List<InteractionRequest> get pending; Stream<List<InteractionRequest>> get changes; int viewers; }` — `answer` on an unknown id is a no-op; `cancel` completes with null; `viewers` is incremented/decremented by mounted chat panels.
  - `final interactionBrokerProvider = Provider<InteractionBroker>(...)` (disposes by cancelling all).

- [ ] **Step 1: Failing tests** — request then answer completes the future with that answer and empties `pending`; two requests answered out of order each get their own answer; `cancelSession('s1')` completes only s1's requests with null; `answer` twice → second ignored; `changes` emits after each request/answer.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** with a `Map<String, Completer<InteractionAnswer?>>` and a broadcast `StreamController`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(chat): interaction broker`.

### Task 4: Executor `_ask`

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (typedef next to `McpConfirmation` ~l.104; constructor field; dispatch ~l.461; `_ask` near `_apps`)
- Test: `test/features/ai_assistant/ask_tool_test.dart` (extend)

**Interfaces:**
- Consumes: `parseAskQuestions` (Task 2), `InteractionRequest`/`InteractionAnswer` (Task 1).
- Produces: `typedef AskPerson = Future<InteractionAnswer?> Function(InteractionRequest request);` and `AgentToolExecutor({..., AskPerson? askPerson})`.

Behaviour: parse error → `ToolResult(ok:false, output: error)`; `askPerson == null` → `ok:true`, unattended output; plan mode → asks normally (asking changes nothing); null answer → stopped output, `ok:false`; otherwise `ok:true`, `answer.toModelText(request)`. Non-terminal. Request `title` = first question text; `id` = `ask-<monotonic counter>-<ms>`.

- [ ] **Step 1: Failing tests** — fake asker returning a choice → output `'"Colore?" → "Blu"'`; null asker → unattended output exactly; asker returning null → stopped output, `ok == false`; plan mode with fake asker → asker called once.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(agent): ask reaches the person through an injected asker`.

### Task 5: Question and approval cards

**Files:**
- Create: `lib/features/ai_assistant/widgets/chat/interaction_card.dart`
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (~l.297–303: pending cards after the last `MessageBubble`; `viewers` ++/-- in init/dispose)
- Modify: `lib/features/ai_assistant/widgets/chat/chat_input_bar.dart` (hint «Rispondi o scegli sopra…» while a question of this session is pending; sending text answers it as free text of the first question)
- Test: `test/features/ai_assistant/interaction_card_test.dart`

**Interfaces:**
- Consumes: broker (Task 3), model (Task 1).
- Produces: `class InteractionCard extends ConsumerWidget { const InteractionCard({required InteractionRequest request}); }` — calls `broker.answer` / `broker.cancel`.

UI: question card = header chip, question text, one `OutlinedButton` per option (label + description below), checkboxes when `multiSelect`, «Altro…» field when `allowText`, «Invia» (disabled until a choice) and «Salta» (answers `skipped: true`). Keys: `1`–`4` pick, Enter sends, Esc skips. Approval card = title «Posso <title>?», collapsible detail, the line from Global Constraints, buttons per Global Constraints. Semantics label on the card = title + options; on appear `SemanticsService.announce('Domanda: <title>')` (Orca gets no live regions on Linux, see automations).

- [ ] **Step 1: Failing widget tests** — tapping «Blu» then «Invia» answers `choices['Colore?'] == ['Blu']`; key `2` selects the second option; Esc → `skipped`; multiSelect allows two; approval card for MCP shows three buttons, for risky command two (no «Sempre»); free text in «Altro…» lands in `texts`.
- [ ] **Step 2: Run** `flutter test test/features/ai_assistant/interaction_card_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(chat): question and approval cards in the conversation`.

### Task 6: Answers stay in the transcript; controller wiring

**Files:**
- Modify: `lib/features/ai_assistant/models/ai_message.dart` (field `final InteractionRecord? interaction;` + JSON)
- Modify: `lib/features/ai_assistant/widgets/chat/message_bubble.dart` (compact record: «Hai scelto: Blu» / «Consentito una volta» / «Senza risposta»)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (pass `askPerson` in the attended runner ~l.171; on Stop call `broker.cancelSession(sessionId)`; append an `AiMessage(role:'assistant', interaction: record)` when the answer arrives)
- Test: `test/features/ai_assistant/ai_chat_ask_flow_test.dart`

**Interfaces:**
- Consumes: Tasks 1, 3, 4.
- Produces: `AiMessage.interaction` (later plans render it).

- [ ] **Step 1: Failing tests** — a fake chat model that emits one `ask` then `done`: the broker gets one pending request, answering it lets the run finish and the transcript contains a message whose `interaction.answer` equals the answer; Stop while pending → run ends, transcript record has `answer == null`; saved JSON reloaded shows the record with `answer == null` as «Senza risposta» and no live card.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.** The background queue and team orchestrator pass no `askPerson` (spec D4) — assert it in the test.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(chat): ask answers kept in the transcript`.

### Task 7: Confirmations as approval cards

**Files:**
- Create: `lib/features/ai_assistant/services/project_approvals.dart` (`.brainiac/approvals.json`)
- Create: `lib/features/ai_assistant/services/chat_confirmations.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (~l.171–180: replace `confirmMcpCallDialog`, `confirmPackageActionDialog`, `confirmRiskyCommandDialog` with the functions below)
- Test: `test/features/ai_assistant/chat_confirmations_test.dart`

**Interfaces:**
- Consumes: broker, model.
- Produces:
  - `class ProjectApprovals { Set<String> read(String projectPath); void allow(String projectPath, String actionKind); }` JSON `{ "schema": 1, "always": ["mcp:gridcraft"] }`; unreadable file → empty set.
  - `McpConfirmation mcpConfirmationVia(InteractionBroker b, {required String? Function() projectPath, required McpConfirmation fallbackDialog, ProjectApprovals approvals})`
  - `ConfirmRiskyCommand riskyConfirmationVia(InteractionBroker b, {required ConfirmRiskyCommand fallbackDialog})`
  - `ConfirmPackageAction packageConfirmationVia(InteractionBroker b, {required ConfirmPackageAction fallbackDialog})`

Rule: `b.viewers == 0` → fallback dialog. MCP: `actionKind = 'mcp:<server>'`; already in `approvals.read(project)` → true without a card; answer `project` → `allow(...)` then true. Detail of the MCP card = the raw arguments (the MCP spec wants inputs visible). Package card detail = `intent.describe`, never the model's words.

- [ ] **Step 1: Failing tests** — viewers 0 → fallback called, broker untouched; MCP answered `project` → second call returns true with no new pending request; risky card has `offerAlways == false`; `approvals.json` with garbage → empty set; no active project → «Sempre» not offered.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; then `flutter test test/features/ai_assistant/mcp_trust_gate_test.dart test/features/ai_assistant/risky_command_check_test.dart` still PASS.
- [ ] **Step 5: Commit** `feat(chat): confirmations become approval cards`.

### Task 8: Voice answers a pending question

**Files:**
- Create: `lib/features/ai_assistant/services/spoken_choice.dart`
- Modify: `lib/features/ai_assistant/controllers/ambient_listening_provider.dart` (~l.420, before `matchCommand`)
- Test: `test/features/ai_assistant/spoken_choice_test.dart`

**Interfaces:**
- Consumes: `normalizeForWake` (`core/services/ambient_listening.dart`), broker.
- Produces: `int? matchSpokenChoice(String transcript, List<String> labels)` — exact label (normalized), label with ≤ 2 filler words around it, or ordinal (`prima|primo|uno|1` … `quarta|quattro|4`); ambiguous → null.

Ambient hook: if the broker has a pending **question** of the visible session and `matchSpokenChoice` hits, answer it (single-select: that option; multiSelect: that option alone) and speak «Ok, <label>.»; approvals are never matched. No hit → current behaviour.

- [ ] **Step 1: Failing tests** — `('la seconda', ['Blu','Rosso']) → 1`; `('blu grazie', …) → 0`; `('mi piace il blu ma anche il rosso', …) → null`; `('sì', ['Consenti una volta', …])` is never asked because approvals are skipped (provider test with a pending approval: transcript «sì» goes to chat, approval still pending).
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(voice): answer the agent's question by voice`.

### Task 9: Live check and docs

**Files:**
- Modify: `.claude/CLAUDE.md` («Mappa», AI assistant bullet: one line on `ask`, the broker and `.brainiac/approvals.json`)

- [ ] **Step 1: Gates** — `dart format lib test && flutter analyze && flutter test` all green.
- [ ] **Step 2: Live** (GPU free, llamacpp preset): in Agent mode ask «Prepara la struttura di un sito per un fotografo» — expect one `ask` card (style/sections); answer; run continues and the transcript shows «Hai scelto: …». Record the result (pass/fail, model text) in the spec under a new «Esito» section.
- [ ] **Step 3: Commit** `docs: ask cards in the map`.
