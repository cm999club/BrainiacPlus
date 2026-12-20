# Model call sites, budgets and the Settings → AI map

Date 2026-10-20. Read-only survey for «migliora impostazioni del modello»
(the user wants to configure every model parameter from Settings → AI, and
asks why some sections have small budgets and whether they can run with no
limit and with the advanced tools on).

Snapshot: branch `fix/research-thinking-budget` at `7e457d46`, plus the
**uncommitted diff another agent is writing right now** in
`lib/core/services/ollama_service.dart`. That diff adds `bool? thinking` to
`chat` and `_postStream` (so `chatStream` and `chatCollected` get it too).
`false` sends `chat_template_kwargs.enable_thinking=false` (llama-server)
plus `reasoning_effort:"none"` (Ollama `/v1`, measured live by that agent).
`true` sends `enable_thinking=true`. A refusal is remembered per
`(url, model)` in `_noThinkingSwitch`, and `_isToolRejection` becomes
`_isRejection`. Line numbers below are HEAD's. Inside `ollama_service.dart`
they move by about 40 lines with that diff, so methods are named instead.

---

## 1. The single transport: `OllamaService` (lib/core/services/ollama_service.dart)

| Entry | HTTP | Defaults today | Sends | Returns |
|---|---|---|---|---|
| `chat(messages, {temperature=0.7, maxTokens, cancelToken, modelOverride, baseUrlOverride})` | `POST /v1/chat/completions`, `stream:false` | temp 0.7, **no `max_tokens` unless passed** | model, messages, temperature, max_tokens? | `message.content` only. `reasoning_content` is dropped, but it still counts toward max_tokens. Sets `lastUsage`. |
| `generateCode(prompt, {temperature=0.7, maxTokens=2000})` | wraps `chat` | 2000 | same | same |
| `chatStream(messages, {temperature=0.7, maxTokens, cancelToken, modelOverride, baseUrlOverride})` | `stream:true`, `stream_options.include_usage` | temp 0.7, no cap unless passed | same | Yields text. `reasoning_content` / `reasoning` deltas are folded into `<think>…</think>`. Sets `lastFinishReason` (`stop` / `length`) and `lastUsage`. |
| `chatCollected(messages, {temperature=0.7, maxTokens, cancelToken, tools})` | `stream:true` + `tools` + `tool_choice:"auto"` | temp 0.7 | + tools | Text + `lastToolCalls`. **Reasoning deltas are ignored** (not collected). It cannot take a model or URL override. |
| `probeGeneration({timeout=120s, modelOverride})` | `/v1/chat/completions` | `max_tokens:1`, `temperature:0` | — | `GenerationProbe` (diagnostics) |
| `probe`, `isAvailable`, `isAnyBackendAvailable`, `listModels`, `listModelsDetailed` | `GET /v1/models` | — | — | reachability / names |

- Failover happens only when the connection is opened: primary first, then
  the reserve, if `aiFailoverEnabled`.
- `receiveTimeout` is 20 min between chunks. `connectTimeout` is 30 s.
- If a backend rejects `tools` with a 400 or 422, that `(url, model)` is
  remembered in a static set and asked again without them. The agent then
  falls back to the fenced-block parser.
- No request today sends `top_p`, `top_k`, `min_p`, `seed`, `stop`, any
  penalty, `num_ctx` or `response_format`. Temperature and max_tokens are
  the only sampling knobs, and each call site sets them itself.

What each backend accepts (verified from the backends' own source and
launch scripts, with no model calls):

- **ds4** (`~/ai/ds4/ds4_server.c`, `parse_chat_request` around l.4097).
  - Accepts `max_tokens` / `max_completion_tokens`, `temperature`, `top_p`,
    `min_p`, `top_k` and `seed`.
  - Also accepts `stop`, `stream_options` and `ignore_eos`.
  - For reasoning it reads `thinking`, `think`, `reasoning_effort` and
    `chat_template_kwargs` (`enable_thinking`, `reasoning_effort`), plus
    `tools` and `tool_choice`.
  - Without `max_tokens`, the default is 393216, capped at the context.
  - `ds4-server.sh` runs with `--ctx 100000`.
- **llama-server / Qwen** (`~/ai/scripts/qwenctl`): `-c 65536 --jinja -fa on
  -ngl 99 --metrics --spec-type draft-mtp --spec-draft-n-max 3`. It sets no
  `--reasoning-budget` and no `-np`. Sampling comes per request (standard
  llama-server OpenAI fields), and thinking through
  `chat_template_kwargs.enable_thinking`.
- **Ollama** 0.40.3 (`systemctl cat ollama`): no `OLLAMA_CONTEXT_LENGTH` is
  set, so the runtime context is Ollama's default, and `/v1` cannot set
  `num_ctx` per request. The app only knows the model's *maximum* context
  (`/api/show` → `OllamaModel.contextLength`) and its capabilities
  (`thinks`, `usesTools`, `seesImages`, in `ollama_admin.dart` l.58-60).
  - **To verify:** what the runtime context really is on this box.

---

## 2. Every model call site

Here "gate" means `InferenceGate` (§5). "Global" means
`llmClientProvider` = `llmClientForAgentProvider(null)`.

| # | file:line | Purpose | Call | temperature | max_tokens | tools | thinking today | Answer shape | User-facing / background | Gate | Client |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `features/ai_assistant/controllers/ai_chat_controller.dart:3024` (in `_streamReply`, via `sendComposed`) | **Chat reply** (Chat mode, and the conversation branch of every send). With images: the vision model (`ollamaVisionModel`), sent to Ollama :11434 through `modelOverride` + `baseUrlOverride`. | `chatStream` | 0.7 (default, never set) | `kChatReplyMaxTokens` = 16384 (l.473) | none | backend default; reasoning streamed to the reasoning panel | long prose / code / Markdown | **streamed to the user**. Repaints every 50 ms. On `finish_reason == length` it appends «Risposta troncata… Scrivi «continua»». | holds it (enter/leave l.2849-2853) | global, re-read on every send (`llm: () => ref.read(...)`) |
| 2 | `ai_chat_controller.dart:3102` | Fallback when the stream fails before its first chunk | `chat` (non-streaming) | 0.7 | **none: uncapped** (inconsistent with #1) | none | reasoning dropped | same as #1 | user-facing, not streamed | inside #1's hold | global |
| 3 | `ai_chat_controller.dart:2790` (`sendMessage`, `@visibleForTesting`) | Legacy non-streaming chat, reached only from tests | `chat` | 0.7 | none | none | — | prose | tests only | none | global |
| 4 | `ai_chat_controller.dart:528` (`buildOllamaChat`, l.507). Called through `agentic_runner.dart:992` → `_chatSafe` l.1392 → `chat(...)` l.1404. | **Agent step**: foreground Agent mode and Plan mode, resume/«continua», background single runs and team workers. | `chatCollected` | 0.7 (default, never set) | `kAgentReplyMaxTokens` = 16384 (l.468). `truncated` if completion ≥ cap, then the runner nudges it back to acting, twice at most. | **native**: `AgentToolSchemas.forRun(features, sandbox)` + MCP `toolSchemas`. Fenced-block fallback. | backend default; reasoning deltas discarded but they burn the cap | a tool call, a whole-file write, or `done` (structured) | Foreground: steps are shown, text is not streamed. Background: queue. | Foreground holds it for the whole task (l.1699, l.1823). Background is `gateChat`-wrapped per call (`background_agents_provider.dart:92`). | Foreground: global (`agentRunnerProvider` l.131). Background: per persona (`llmClientForAgentProvider(agentId)`, l.232); a single run uses `buildRunner(null, null)` = global. |
| 4b | `agentic_runner.dart:1416`, `:1420` | Same step retried after a rejection (usually a context overflow) | same | same | same | same | same | same | same | same | same |
| 5 | `features/ai_assistant/services/team_orchestrator.dart:92` (`TeamPlanner.plan`) | **Team planner** (background only, when `worthPlanning`). With `plannerMap` ON it carries the project map (≤1100 chars). | `buildOllamaChat(withTools:false)` → `chatCollected` | 0.7 | 16384 | none (by design: ~2K tokens of prefill saved) | default | **strict JSON** `{"mode":"single"}` or team, ≤4 subtasks | background | gated | `llmClientForAgentProvider('coordinator')` (`background_agents_provider.dart:199-206`) |
| 6 | `team_orchestrator.dart:596` (`_synthesize`) | **Team synthesis**: the parent run's summary | same | 0.7 | 16384 | none | default; `splitReasoning`, then falls back to the outcome lines | one short paragraph of prose | background (the user reads it later) | gated | coordinator |
| 7 | `features/ai_assistant/research/research_controller.dart:106` (`gatedResearchLlm`), called from `research_pipeline.dart:238-239` (`_ask`, l.416) | **Research: questions** | `chatStream`, one user message | 0.2 | **600** | none | default. **The live bug**: Qwen's reasoning fills 600 and `content` comes back empty. In flight: `thinking:false` + one retry with double the budget on `length`. | **JSON** `{questions ≤3, queries ≤4}` | user-started, progress UI, no text stream | waits `whenIdle`, then **holds**. Idle timeout 120 s. Whole research ≤ 15 min (`totalCeiling`). | global |
| 8 | `research_pipeline.dart:277-278` | **Research: one note per page** (≤ 6 pages × 6000 chars each) | same | 0.1 | **400** | none | same | a few bullets, or `IRRILEVANTE` (≤ 800 chars kept) | same | same | global |
| 9 | `research_pipeline.dart:349-350` | **Research: compose** the new field content from the notes | same | 0.3 | **3000** | none | same | fenced ```` ```content ```` block + `MOTIVAZIONE:` bullets (a JSON object for the identity field) | same | same | global |
| 10 | `features/dashboard/services/project_architect.dart:296` (from `widgets/new_project/step_idea.dart:154`) | **«Proponi un piano»** in the New-project wizard (Ctrl+N) | `chat` (non-streaming) | 0.2 | 4096 | none | default; `reasoning_content` dropped but it counts toward 4096 | **JSON** proposal: type, recipe, name, description, ≤ 6 features | user waits on a spinner with a seconds counter; 90 s timeout = «no answer» | **not gated** | global |
| 11 | `core/services/automation_assistant_service.dart:21` (`suggestAutomation`, from `automation/screens/create_automation_tab.dart:1201`) | **Automation assistant**: fills the create form | `generateCode` → `chat` | 0.3 | 2000 (`generateCode` default) | none | default | **JSON** | user waits | **not gated** | global (`automation_assistant_provider.dart:12`) |
| 12 | `automation_assistant_service.dart:33` / `:68` / `:95` / `:129` | `suggestConfig` (0.5, 2000), `chatAboutAutomation` (`chatStream`, 0.7, no cap), `suggestCronSchedule` (0.1, 2000; the local parser runs first), `suggestMode` (0.2, 2000) | — | — | — | — | — | JSON / one word / cron | **no callers in lib/ (dead)** | — | — |
| 13 | `ollama_service.dart` `probeGeneration`, from `settings/widgets/ai/routing_section.dart:459` («Prova» on a hop) and `settings/screens/tabs/ai_services_tab.dart:1059` (test the connection) | Diagnostics: one real token | raw POST | 0 | 1 | — | — | — | settings | none | the hop's own URL |
| 14 | `settings/providers/llm_client_provider.dart` (`backendStatusProvider`, `llmAvailabilityProvider` every 8 s), `core/providers/ai_settings_providers.dart:37,51`, `settings/providers/ds4_providers.dart:61` | Reachability: `GET /v1/models` | — | — | — | — | — | — | background polling | none | — |
| 15 | `core/services/ollama_admin.dart:111,119`, `core/services/engine_live.dart:194` | Ollama load and unload (`/api/generate` with `keep_alive`) | native API | — | — | — | — | — | settings | none | Ollama |

These are **not** model calls through `OllamaService`:

- Chat titles: `chat_sessions_controller.dart:177` `maybeAutoTitle` uses the
  first line of the first message.
- Voice: whisper.cpp in, piper out.
- The Rizzo Flow decision engine: its own HTTP server on :8017 with its own
  model, called only through `decisionEngineRiskCheck`.
- NotebookLM: the `nlm` CLI.
- Web search and fetch.
- `brainiac_mcp_server.dart`: it exports the code map and calls no model.

---

## 3. Every hard-coded budget and limit, and why it exists

| Limit | Where | Value | Why (commit / comment) | Configurable today? |
|---|---|---|---|---|
| Agent reply cap | `ai_chat_controller.dart:468` `kAgentReplyMaxTokens` | 16384 tokens, thinking included | `f82363df` (2026-10-01). Agent calls had no cap; Qwen looped its reasoning past 33K tokens and would have filled the 64K context. On ds4 at 2.4 tok/s that is hours. | no |
| Chat reply cap | `ai_chat_controller.dart:473` `kChatReplyMaxTokens` = the agent cap | 16384 | `808783ed`. Qwen looped to 43K or 65K tokens, a quarter of an hour of GPU with the serial queue blocked behind it. A `length` stop is now said to the user. | no |
| Copy of the cap | `core/services/server_log_digest.dart:36` `ServerLogDigest.replyCap` | 16384 | The log digest flags an answer exactly this long as cut. **Coupled**: if the cap becomes a setting, this must follow. | no |
| Context budget per agent call | `core/services/local_ai_presets.dart:225` `contextBudgetChars(baseUrl)` | 120 000 chars on :8081 (Qwen), else 24 000 (≈ 6K tokens) | `d77af979`. 24K was tuned for ds4, where prefill dominates (but ds4 runs `--ctx 100000`). Qwen reads ≈ 1100 tok/s with a 64K window. It is chosen **by URL**, so Ollama and custom get 24K whatever their real context. | no |
| Per-turn cap (the «6K per turn») | `agentic_runner.dart:1658` `turnCap(budget) = max(6000, budget ~/ 4)` | 6000 on ds4 / Ollama, 30 000 on Qwen | `defcc291` (2026-10-10). A fixed 6000 made the agent re-read files and stop at 12 steps («Fermo dopo 12 passi»). Now it scales, and every result gets a fair share. | no |
| Overflow retry budget | `agentic_runner.dart:1416,1420` | `call(6000)` | Last-resort trim after a 400 | no |
| Steps per segment | `agentic_runner.dart:527` `maxIterations` | 12 | the original loop. The autopilot chains segments. | no (the autopilot can chain more) |
| Autopilot ceilings | `ExtendedAppSettings.autopilotMax*`, `autopilot_card.dart:20-22` | minutes {30, 60, **90**, 120, 180}, segments {4, **8**, 12}, generated tokens {100, **300**, 600}K | 2026-10-11 autopilot spec | **yes** (chips; there is no «nessun limite») |
| Tool output per read / fetch | `agent_tool_executor.dart:303` `_maxFetchChars` | 8000 chars per call (whole lines, says what was cut) | context hygiene | no |
| grep / list | `agent_tool_executor.dart:1577-1578` | 120 matches / 300 entries | same | no |
| Command / verify timeouts | `agent_tool_executor.dart:275-276` | 120 s / 5 min | so a command that never ends cannot freeze the loop | no |
| Chat history window | `ai_chat_controller.dart:3220` `_buildChatHistory` | last 10 messages | — | no |
| Research budgets | `research_pipeline.dart:239`, `:278`, `:350` | 600 / 400 / 3000 tokens; temp 0.2 / 0.1 / 0.3 | `c6f27094` (2026-10-13): «short, single-purpose calls». Sized for a non-thinking answer; on thinking Qwen the reasoning ate them. The fix is in flight. | no |
| Research shape | `research_prompts.dart:12-19`, `research_pipeline.dart:144-154` | 3 questions, 4 queries, 6 sources, 6000 chars per page, 800 per note, 15 min total, 120 s idle per call | — | no |
| Architect | `project_architect.dart:286,303` | 4096 tokens, 90 s | `7fd68513`. Measured 19/20 on Qwen at ≈ 11 s. ds4 is too slow for a wizard step. | no |
| Receive timeout | `OllamaService.receiveTimeout` | 20 min between chunks | ds4 prefill takes minutes | no |
| Code-map «advanced tools» | `ai_assistant/services/code_map_features.dart:32` `CodeMapFeatures.shipped`, `controllers/code_map_providers.dart:31` | only `plannerMap` ON; `brief`, `tool` (`code_map` calls) and `api` OFF | F7 measure on the GPU (spec 2026-10-13 §15.7, re-measured n=5). brief and tool did not beat the run without them on the 27B, and api *slowed* T1 (187 s vs 57 s). | **no**: a constant provider with no UI |

So the «small budgets» the user saw are real constants. Two kinds exist:

- **Safety ceilings** (16384, the time and segment ceilings). They exist
  because a thinking model in a reasoning loop holds the only GPU for
  minutes or hours.
- **Short-answer budgets** (research 600/400/3000, architect 4096,
  automation 2000). They were sized before thinking models were the
  default and are now too small when reasoning is on.

«Nessun limite» is only literally possible for max_tokens: omit the field
and the server caps at its context, 64K on Qwen or 100K on ds4. That brings
back the documented failure, a loop that blocks the serial GPU queue.

---

## 4. What Settings → AI shows today

Tab: `lib/features/settings/screens/tabs/ai_services_tab.dart`. The
sections are defined once as `_AiSection`s and laid out twice: a
two-column layout for a wide Linux window, and a stacked list otherwise.

| Group | Section (title) | File | What it configures | ExtendedAppSettings fields written |
|---|---|---|---|---|
| MOTORE | engine tiles | `widgets/ai/engine_picker.dart` | picks the preset: ollama, ds4, llamacpp or custom (`_selectBackendPreset`, l.1095) | `aiBackendPreset`, `clearCustomEndpoint` |
| MOTORE | runtime card | `widgets/ai/runtime_hero_card.dart` (+ `local_server_controls.dart`) | live status; start / stop ds4 and Qwen; custom endpoint field; «Prova» | `ollamaEndpoint` (only for custom) and `ollamaModelName`, via `_saveLocalConfig` l.1127 |
| MOTORE | «Instradamento» | `widgets/ai/routing_section.dart` | primary → reserve hops with health and «Prova» (`probeGeneration`); reserve engine and model (the model only from what Ollama lists); last failover; who answers chat, agents, background and images | `aiFailoverEnabled`, `aiFallbackBackend`, `aiFallbackModel` |
| MOTORE | «Binario ds4» + log panels | `widgets/ai/ds4_binary_card.dart`, `ds4_log_panel.dart` | read-only: which ds4 binary; server log digest (ds4 / Qwen) | — |
| MOTORE | «Motore decisioni» | `widgets/ai/decision_engine_card.dart` | Rizzo Flow device and threshold (0.65 / 0.85 / 0.95) | `decisionEngineDevice`, `decisionEngineThreshold` |
| MODELLI | «Il tuo sistema» | `widgets/ai/hardware_diagnostics_section.dart` | read-only hardware (GPU, VRAM, CPU threads) | — |
| MODELLI | «Modelli» | `widgets/ai/model_picker_section.dart` (+ `pinned_model_note.dart` for ds4 and Qwen, whose model is fixed by the server) | the model name; installed and suggested models; download with Ollama | `ollamaModelName` (via `onSaveConfig`) |
| MODELLI | «Modelli di Ollama» | `widgets/ai/ollama_models_section.dart` | disk and memory list, with chips for context, tools, «ragionamento» and vision; load, unload, delete; «use for chat» / «use for images» | `ollamaModelName`, `ollamaVisionModel` |
| MODELLI | «Modello per le immagini» | `widgets/ai/vision_model_field.dart` | vision model on Ollama | `ollamaVisionModel` |
| AGENTI | «Autopilota (modalità Agente)» | `widgets/ai/autopilot_card.dart` | on/off + 3 ceilings (chips) | `autopilotEnabled`, `autopilotMaxMinutes`, `autopilotMaxSegments`, `autopilotMaxGeneratedK` |
| AGENTI | «Modelli per agente» | `widgets/ai/agent_models_section.dart` | one picker per persona: «Globale» or a `(backend, model)` pair from `assignableModels` | `agentModelOverrides` |
| AGENTI | «Server MCP» | `widgets/ai/mcp_servers_section.dart` | MCP server list, enable and trust | `mcpServers` |
| AGENTI | «Ricerca» | `widgets/ai/research_section.dart` | SearXNG address and health; `nlm` status; shared NotebookLM notebooks | `researchSearxngEndpoint`, `researchSharedNotebooks` |
| MANUTENZIONE | «Osservabilità» | `widgets/ai/observability_section.dart` | Prometheus :9464 and OTLP → openlit switches | `metricsExporterEnabled`, `otlpExportEnabled` |
| MANUTENZIONE | «Servizi cloud» / «Installazione di Ollama» | in the tab | read-only notes; install help | — |

**Nothing in the tab sets temperature, max_tokens, thinking, top_p and the
like, the context budget, or the code-map switches.** Nothing sets
parameters per purpose either (chat vs agent vs planner vs research). The
model is the only per-purpose choice, and only per persona.

### Persistence

- `ExtendedAppSettings` (`settings/models/extended_settings.dart`) is
  immutable. It has a hand-written `copyWith`, `fromJson` and `toJson`.
- `ExtendedSettingsController.setSettings` (`providers/extended_settings_provider.dart`)
  sets the state, then calls `ExtendedSettingsStorage.save`
  (`services/extended_settings_storage.dart`). That writes one JSON string
  to SharedPreferences under the key `extended_app_settings`.
- The convention: an **absent key means the old behaviour**, and an
  out-of-range value falls back to the default (see
  `decisionEngineThreshold`).
- `toJson` writes only the model's fields. Any key the model does not know
  is **dropped at the next save**, so a new field needs a `copyWith`
  parameter, a `fromJson` default and a `toJson` entry all together.
- Readers must `select` only the fields they use. `llmClientForAgentProvider`
  (`llm_client_provider.dart:28-45`) and `autopilotLimitsProvider` already
  do. Rebuilding the client rebuilds `agentRunnerProvider`, which is why
  the chat reads its client per send and a running task keeps the runner
  it started with. Parameters belong in **per-call reads**, never baked
  into the client, or every slider tick rebuilds the runner.

### The per-agent model picker

- An `AgentModelOverride{backendId, model?}` per persona id
  (`local_ai_presets.dart:33`), resolved by `LocalAiPresets.resolveForAgent`.
- Personas come from `agent_registry.dart`: dashboard, terminal, packages,
  automation, file_manager, ai_assistant, core, code_review, test, safety,
  action and coordinator.
- **Who honours an override:** background team workers (by the subtask's
  `agentId`) and the coordinator (planner and synthesis).
- **Who ignores it** and uses the global client: the chat (even though the
  orchestrator routes it to a persona's system prompt), the foreground
  Agent mode, background *single* runs, research, the architect and the
  automation assistant.
- `followsGlobal` decides whether a persona client may report the
  «active backend» chip.

---

## 5. Constraints a parameters panel must respect

- **One inference at a time.** `InferenceGate` (`ai_assistant/services/inference_gate.dart`)
  is a counter of foreground holders.
  - The chat and foreground agent tasks `enter`/`leave` it: they never
    wait, and at most they let the background call already in flight
    finish.
  - Background calls (`gateChat`) wait `whenIdle` before *every* call. The
    wait is metered by `ChatWaitMeter` so the autopilot time ceiling does
    not count it.
  - Research waits `whenIdle`, then *holds* the gate.
  - The architect, the automation assistant and probes are **not gated**.
  - The background queue (`background_agent_queue.dart`, wired in
    `background_agents_provider.dart`) is a single serial worker. It is
    built once and reads every dependency when it uses it. **Do not
    parallelise.**
- **Cost of a token.** ds4 runs at ≈ 2.4 tok/s, Qwen at 45–67 tok/s.
  16384 tokens is ≈ 2 h on ds4 and ≈ 5 min on Qwen. A per-purpose
  max_tokens is a GPU-time decision, so the UI should say it in time per
  engine.
- **Thinking.** Short literal answers break when reasoning eats the budget:
  JSON (planner, research questions, architect, automation), bullets
  (notes) and the fenced compose block. That is calls #5, #7–#11. Long
  answers (chat #1, agent #4) want reasoning, but it counts toward the cap.
  - `chatCollected` drops reasoning, so an agent step that "thinks" 16K
    tokens returns `truncated` with nothing in it.
  - The in-flight `thinking` parameter is the hook a per-purpose «Ragiona»
    switch would drive. The switch is known to work on llama-server and
    ds4; for Ollama it means `reasoning_effort: none`.
- **The context budget is tied to the server's `-c`** (65536 in `qwenctl`,
  100000 in ds4) and today it is chosen by URL. A user-set budget above the
  server's context brings back the 400-then-6000 retry path. Ollama's
  runtime context is not set on this box.
- **Code-map tools.** The measure says brief, tool and api did not help the
  27B, and api hurt. Turning them on is a user choice with an honest note,
  not a new default. Today it is not a setting at all (`codeMapFeaturesProvider`
  returns a constant).
- **Calls that must stay exempt:** probes (`max_tokens:1`, `temperature:0`).
  The vision override must keep its own URL.
- **Locked and out of scope:** `lib/main.dart`; the endpoints stay
  loopback-only; `~/ai/scripts/*` (server-side flags) live outside the
  repo, so a setting for server context, MTP or `-np` would mean editing
  the start scripts.

---

## 6. Open questions for the user (they change the design)

1. «Nessun limite»: should it really omit `max_tokens` (the server caps at
   64K on Qwen and 100K on ds4, with the known loop risk)? Or should it be
   a very high per-purpose ceiling with a «stop if it loops» guard?
2. Should parameters be set per purpose (Chat / Agente / Pianificatore /
   Ricerca / Architetto / Automazioni), per engine, or both? Should they
   follow the per-persona model choice?
3. Code-map «tool avanzati»: should they be exposed as switches with the
   measured trade-off shown, defaulting to OFF? Or should they be forced ON
   against the measure?
4. Should server-side knobs (Qwen `-c`, MTP draft, ds4 `--ctx`) be
   editable from the app? That means writing to `~/ai/scripts` or passing
   `QWEN_EXTRA`.
