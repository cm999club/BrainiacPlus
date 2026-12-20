# Parametri del modello — piano

Spec: `../specs/2026-10-20-model-params-design.md` (le sezioni si citano per nome). Otto task, una responsabilità ciascuno; dentro un task, un commit per passo quando il task ne ha più d'uno.

**Regole per ogni task**

- Test prima: si scrivono i test elencati, si guardano fallire (`flutter test <file>`, rosso per la ragione giusta), poi il codice.
- Gate prima di dire fatto: `dart format lib test && flutter analyze && flutter test`. Mai `flutter test | tail` (nasconde il codice d'uscita).
- Branch: task 1 su `fix/overflow-not-refusal`, task 2–8 su `feat/model-params`, entrambi da `main`; `merge --no-ff`; **nessun push senza ok esplicito**.
- Ogni messaggio di commit (inglese, semantico, cosa + perché) finisce con `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`.
- File da non toccare: `lib/main.dart`, `pubspec.yaml` (nessuna dipendenza nuova serve), `~/ai/scripts/*`.
- Nessuna chiamata a un modello nei test: Dio con adattatore finto (come `test/core/services/ollama_service_thinking_test.dart`). La GPU si usa solo al task 8, a GPU libera.
- **Precondizione dei task 1, 3, 5**: il lavoro dell'agente parallelo su `lib/core/services/ollama_service.dart` (1, 3) e sulla ricerca (5) è entrato in `main` e `git status` non mostra modifiche altrui su quei file (`git log main -- <file>` e `git diff --stat`). Altrimenti si va avanti con i task che non li toccano.

---

## Task 1 — Un overflow di contesto non è un parametro rifiutato

**Perché**: oggi un 400 di overflow (llama-server `exceed_context_size_error`, DS4 «Prompt has N tokens…») spegne per tutta la sessione le chiamate native agli strumenti e gli interruttori del pensiero di quel `(url, model)`, prima che il runner ritagli a 6 000 (spec, «Il difetto trasversale»).

**File**
- nuovo `lib/core/model_params/rejection.dart`
- `lib/core/services/ollama_service.dart` (`chat` r. ~299–309, `_postStream` r. ~403–421, nuova `OllamaContextOverflowException` accanto alle altre a r. ~1097)
- nuovi test `test/core/model_params/rejection_test.dart`, `test/core/services/ollama_service_rejection_test.dart`, `test/features/ai_assistant/agentic_runner_overflow_test.dart`

**Interfacce**

```dart
// rejection.dart
enum ParamGroup { extra, thinking, extensions, tools }   // ordine delle rinunce
sealed class Rejection {}
final class ContextOverflow extends Rejection { final int? promptTokens, contextTokens; }
final class NamedParams extends Rejection { final Set<ParamGroup> groups; final Set<String> keys; }
final class Anonymous extends Rejection {}
Rejection? classifyRejection({
  required int? status, required String body,
  required Map<ParamGroup, Set<String>> sent,
});

// ollama_service.dart
class OllamaContextOverflowException extends OllamaException { // statusCode 400
  final int? promptTokens, contextTokens;
}
static Future<String> _errorBody(DioException e); // ≤ 4 KB, ≤ 2 s; legge anche un ResponseBody
```

Oggi i gruppi inviati sono solo `thinking` (`chat_template_kwargs`, `reasoning_effort`) e `tools` (`tools`, `tool_choice`); `extra` ed `extensions` arrivano col task 3.

**Test che falliscono prima**
1. `rejection_test.dart`
   - `classifies llama-server b11081 exceed_context_size_error as overflow` (fixture JSON con `"type":"exceed_context_size_error"` e «request (70112 tokens) exceeds the available context size (65536 tokens), try increasing it»; legge 70112 e 65536)
   - `classifies DS4 «Prompt has … configured context size …» as overflow`, `… «prompt exceeds context»`, `… OpenAI context_length_exceeded`, `… vLLM maximum context length`
   - `names thinking for «invalid type for "enable_thinking"» and «does not support thinking»`
   - `names tools for «does not support tools»`
   - `a key that was not sent does not count` (corpo che nomina `top_k`, mai inviato → `Anonymous`)
   - `empty or generic 400 is anonymous`; `500, 404, 503 are not rejections` (null)
2. `ollama_service_rejection_test.dart`
   - `an overflow with thinking switches and tools throws OllamaContextOverflowException and remembers nothing` — la richiesta dopo porta ancora `tools` e `chat_template_kwargs`
   - `an overflow in a streamed request reads the error body` (ResponseBody in streaming)
   - `«does not support tools» remembers tools as today`
   - `an anonymous 400 drops thinking then tools for this request only` — la chiamata dopo li rimanda
   - `the non-streaming chat classifies the same way`
3. `agentic_runner_overflow_test.dart`: `OllamaContextOverflowException maps to TransportKind.rejected and the runner retries at 6000 chars` (con `agentTransportErrorFor` e un `AgentChat` finto)

**Passi**: (a) `rejection.dart` puro + test 1 — si può fare subito, anche prima della precondizione; (b) dopo la precondizione, il cablaggio: in `_postStream` e in `chat`, su `_isRejection(e)` si legge il corpo, si classifica; `ContextOverflow` → `throw OllamaContextOverflowException`; `NamedParams` → toglie quei gruppi e ricorda (`_noThinkingSwitch` / `_noNativeTools`), `i--`; `Anonymous` → toglie il primo gruppo presente in ordine con un `Set<ParamGroup> droppedNow` locale alla chiamata, senza memoria, `i--`; finiti i gruppi → l'errore originale.

**Commit**
- `feat(llm): classify a 400 before blaming a parameter` — «A 400/422 is read first: a context overflow names no parameter, a body that names a sent key blames its group, anything else is anonymous. Pure Dart, fixtures from the live llama-server b11081 and DS4 binaries.»
- `fix(llm): a context overflow no longer turns native tools off for the session` — «An agent step over the slot context got a 400 that _postStream read as a refusal: it remembered the thinking switches and then tools for the (url, model) before the runner's 6000-char retry. Overflow now throws OllamaContextOverflowException and remembers nothing; an anonymous 400 drops groups for that request only.»

---

## Task 2 — Il nucleo puro

**Perché**: tutti i tipi, i numeri e la tabella delle capacità in Dart puro, testati al 100 %, prima di toccare un chiamante (spec, «Modello dati», «Risoluzione dei parametri», «Mappatura per backend»). Nessun cambio di comportamento: niente li legge ancora.

**File**
- nuovi in `lib/core/model_params/`: `token_limit.dart`, `model_profile.dart` (enum, `CallSettings`, `ModelProfile`, `AgentTools`, `EngineTuning`, `ModelProfiles` + `defaults` con i commit d'origine in commento, JSON con `unknown` a ogni livello), `model_params.dart`, `model_params_resolver.dart`, `backend_caps.dart`, `request_mapper.dart`, `repetition_guard.dart`, `gpu_time_estimate.dart`
- `lib/features/settings/models/extended_settings.dart` (`modelProfiles` in `copyWith`, `fromJson`, `toJson`)
- `lib/core/services/local_ai_presets.dart` (`backendForUrl`)
- `lib/core/services/engine_profiles.dart` (`referenceTokPerSec`: Qwen 50, DS4 2,4, Ollama null; `serverContextTokens`: 65 536 / 100 000 / null)
- test in `test/core/model_params/`: `model_profiles_json_test.dart`, `defaults_parity_test.dart`, `model_params_resolver_test.dart`, `backend_caps_test.dart`, `request_mapper_test.dart`, `repetition_guard_test.dart`, `gpu_time_estimate_test.dart`; `test/features/settings/extended_settings_json_test.dart` (esteso)

**Interfacce** (firme complete nella spec)

```dart
ModelParams resolveModelParams(ModelProfiles profiles, ModelUse use, {int? backstopTokens});
enum Dialect { llamacpp, ollama, ds4, openai }
Dialect dialectFor(LocalAiBackend engine, CustomDialect custom);
MappedRequest mapRequest(ModelParams p, Dialect d); // body, groups, dropped, inert, appTimeLimit, without()
class RepetitionGuard { bool add(String chunk); }    // true = scatta
Duration? estimateGpuTime({required int? tokens, required double? tokPerSec, Duration? cap, int? serverContext});
static LocalAiBackend LocalAiPresets.backendForUrl(String url);
```

`ParamGroup` è quello del task 1 (si sposta in `request_mapper.dart` e `rejection.dart` lo importa).

**Test che falliscono prima** (elenco completo nella spec, «Test → Puri»; i nomi chiave)
- JSON: `round-trips with unknown keys at every level`, `null, missing or wrong type is the default, never unlimited`, `"unlimited" "none" "server" markers`, `codeMapTool without brief is false`, `one corrupt profile keeps the others`, `absent modelProfiles is defaults`
- parità: `defaults resolve to today's numbers except C1–C4` (C6 resta spento qui: `brief`/`tool` falsi fino al task 8)
- resolver: `row thinking beats profile`, `D2 arithmetic`, `engineDefault carries the Qwen budget`, `doubled keeps null`, `serverDefaults sends nothing`
- mapper: `every caps row × four dialects`, `I1–I9 as properties over generated params`, `JSON extra cannot set reserved keys`, `t_max_predict_ms only on llamacpp`, `DS4 never gets an effort`, `custom follows customDialect`, `each key in exactly one group`, `without() drops exactly the groups`
- caps: `every UI field has a row and an Italian note for every dialect that drops or ignores it`
- guardia: `512 × 3 trips`, `× 2 does not`, `whitespace-heavy stretch does not count`, `reasoning and answer add up`, `100 000 varied chars never trip`
- stima: `min of tokens/speed and cap`, `unlimited uses server context`, `no speed → null`

**Passi**: (a) `token_limit` + `model_profile` + JSON + `ExtendedAppSettings`; (b) `model_params` + resolver + parità; (c) `backend_caps` + mapper + `backendForUrl` + `engine_profiles`; (d) guardia + stima.

**Commit**
- `feat(model-params): profiles by use with a lenient JSON that keeps unknown keys` — «Five profiles (chat, agent, background, research, quick) and per-engine tuning, defaults equal to today's hard-coded numbers. A null is never «no limit»: only the written marker is. Unknown keys round-trip so a newer build's fields survive an older save.»
- `feat(model-params): one resolver and a parity test against today's numbers`
- `feat(model-params): one capability table maps params to each engine's body` — «llama.cpp, Ollama /v1, DS4 (binary 03967ef) and a strict OpenAI dialect from the same rows the UI reads, so the screen and the wire cannot disagree. Lists what is not sent and what is sent without effect.»
- `feat(model-params): an exact-repetition guard and a GPU-time estimate`

---

## Task 3 — Il trasporto prende `ModelParams`

**Precondizione**: task 1 e 2; il lavoro parallelo su `ollama_service.dart` è in `main`.

**File**
- `lib/core/services/ollama_service.dart`
- nuovo `lib/features/settings/providers/params_rejected_provider.dart` (`Notifier<List<ParamRejection>>`, ultime 20)
- `lib/features/settings/providers/llm_client_provider.dart` (collega `onParamsRejected`, come `onFailover`)
- nuovo test `test/core/services/ollama_service_params_test.dart`; `ollama_service_thinking_test.dart` invariato e verde

**Interfacce**

```dart
Future<String> chat(List<ChatMessage> m, {ModelParams params = ModelParams.serverDefaults,
  CancelToken? cancelToken, String? modelOverride, String? baseUrlOverride,
  @Deprecated('use params') double? temperature, @Deprecated('use params') int? maxTokens,
  @Deprecated('use params') bool? thinking});
// chatStream, chatCollected, _postStream: lo stesso
final void Function(ParamRejection r)? onParamsRejected;
void forgetRefusals(String url, String model);
class OllamaReplyTimeLimitException extends OllamaException {} // «Tempo massimo per risposta raggiunto»
// lastFinishReason: 'stop' | 'length' | 'time_limit' | 'repetition' | null
```

Gli argomenti vecchi si traducono in `ModelParams` (temperatura sempre inviata se passata, come oggi): nessun chiamante cambia comportamento.

**Test che falliscono prima**
- `maps the body per attempt: Qwen primary fails to connect, Ollama reserve gets the Ollama body`
- `vision baseUrlOverride is mapped as Ollama`
- `refusals drop extra, then thinking, then extensions, then tools`
- `a named refusal is remembered and reported; forgetRefusals clears it`
- `time limit ends the stream with the partial text and time_limit, no exception`
- `the caller's cancel still wins over the time limit`
- `Qwen length after the deadline becomes time_limit` e `t_max_predict_ms is sent on llamacpp only`
- `non-streaming chat throws OllamaReplyTimeLimitException`
- `repetition guard stops the stream, keeps the text, sees reasoning in chatCollected`
- `chatCollected sets lastFinishReason`
- `Ollama backstop stops at backstopTokens with no max_tokens and no time limit`
- `legacy temperature/maxTokens/thinking produce today's body` (golden)

**Passi**: (a) `params` + mappatura per tentativo + `_refused` per gruppi sul classificatore del task 1 + `onParamsRejected`; (b) tempo massimo (CancelToken interno legato, timer dall'invio, motivo nel `CancelToken`), `OllamaReplyTimeLimitException`; (c) guardia in `chatStream` e `chatCollected` (anche sui delta del ragionamento), `finish_reason` in `chatCollected`, tetto di riserva Ollama.

**Commit**
- `feat(llm): the transport maps ModelParams per attempt and reports every refusal` — «Failover can turn a Qwen call into an Ollama one, so the body is built per attempt from the capability table. Refused groups are dropped in order extra → thinking → extensions → tools and surfaced, never silent.»
- `feat(llm): a reply time limit that keeps what arrived` — ««No limit» needs a guard that is not a token cap; on Qwen the same limit also frees the slot server-side (t_max_predict_ms).»
- `feat(llm): stop a reply that repeats itself, and an Ollama backstop` — «Ollama's context shift never ends a loop; exact loops are caught early, reasoning included.»

---

## Task 4 — Le chiamate fuori dalla ricerca

**Precondizione**: task 3.

**File**
- nuovo `lib/features/settings/providers/model_params_provider.dart` (`modelProfilesProvider`, `modelParamsSourceProvider`, `ModelParamsSource`; `backstopTokens` dalla cache dei modelli di Ollama)
- `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (chat #1–#3, `buildOllamaChat(params:)`, `buildAgenticRunner(use:)`, `truncated` dal fine, `historyMessages`, testi dei quattro fini; via `kChatReplyMaxTokens`, `kAgentReplyMaxTokens`)
- `lib/features/ai_assistant/controllers/background_agents_provider.dart` (pianificatore e sintesi separati)
- `lib/features/ai_assistant/controllers/code_map_providers.dart` (`codeMapFeaturesProvider` da `tools.toFeatures()`)
- `lib/features/dashboard/services/project_architect.dart`, `lib/features/dashboard/widgets/new_project/step_idea.dart`
- `lib/core/services/automation_assistant_service.dart`, `lib/features/automation/providers/automation_assistant_provider.dart`
- `lib/core/services/server_log_digest.dart` (`caps` da fuori), `lib/core/services/local_ai_presets.dart` (via `contextBudgetChars`)
- `lib/core/services/ollama_service.dart` (via gli argomenti deprecati, via `generateCode maxTokens = 2000`)
- test: `test/features/ai_assistant/ai_chat_controller_test.dart`, `code_map_wiring_test.dart`, `test/core/services/server_log_digest_test.dart`, `test/features/dashboard/project_architect_test.dart`, `test/core/services/automation_assistant_service_test.dart`, nuovo `test/core/model_params/no_hardcoded_params_test.dart`, nuovo `test/features/settings/model_params_provider_test.dart`; i ≈ 15 finti client (`grep -rln "Future<String> chatCollected\|Stream<String> chatStream\|Future<String> chat(" test/`)

**Interfacce**

```dart
AgentChat buildOllamaChat(OllamaService o, {required ModelParams Function() params,
  List<Map<String, dynamic>>? extraTools, bool withTools = true, List<Map<String, dynamic>>? tools});
AgenticRunner buildAgenticRunner(…, {required ModelUse use, …});
ProjectArchitect({OllamaService? ollama, required ModelParams Function() params});
static bool ServerLogDigest.hitCap(int generated, Set<int> caps);
```

**Test che falliscono prima**
- `chat reply uses the resolved total` (al posto di 16 384 letterale) e `the fallback chat is capped like the stream` (C1)
- `agent truncated comes from finish reason: length, time_limit, repetition`
- `a slider change applies to the next agent step without rebuilding the runner` (R8: il `select` del client esclude `modelProfiles`)
- `planner and synthesis read teamPlanner and teamSynthesis`
- `maxContextChars follows the engine tuning, not the URL`
- `codeMapFeaturesProvider reads the profile; defaults equal CodeMapFeatures.shipped`
- `architect time limit comes from the profile; no limit means no timer`
- `automation assistant gets 3072 and 90 s` (C3)
- `log digest flags a reply that hit any profile total`
- `chat copy for length (limited / unlimited), time_limit, repetition`
- `no hard-coded temperature or maxTokens literal outside the allowlist`

**Passi**: (a) provider + chat + agente + sfondo + parità verde; (b) architetto, automazioni, log digest, contesto per motore, cronologia; (c) via gli argomenti vecchi, finti client, test di guardia.

**Commit**
- `feat(chat): chat and agent read their profile per call` — «The 16384 constants become the Chat and Agente profiles (same totals), read from the container per call so a slider never rebuilds the runner. Truncation now follows the finish reason, which can be time_limit or repetition.»
- `feat(model-params): architect, automations and team calls read their profile` — «Automations gain the 90 s limit they never had and 3072 tokens with room to reason (C3).»
- `refactor(llm): drop the legacy temperature/maxTokens arguments` — «Removes the 0.7 hidden in three signatures; a guard test keeps new literals out of lib/.»

---

## Task 5 — La ricerca

**Precondizione**: task 4; il lavoro parallelo sulla ricerca è in `main`.

**File**
- `lib/features/ai_assistant/research/research_pipeline.dart` (`ResearchLlm`, `_ask(run, prompt, use)`, `totalCeiling` → `researchCeiling`)
- `lib/features/ai_assistant/research/research_controller.dart` (`gatedResearchLlm` manda `params`)
- `lib/features/settings/widgets/ai/research_section.dart` (interruttore «Lascia ragionare il modello durante la ricerca» + collegamento)
- test: `test/features/ai_assistant/research_pipeline_test.dart`, `research_controller_test.dart`, `research_section_test.dart`

**Interfacce**

```dart
typedef ResearchLlm = Future<String> Function(String prompt,
    {required ModelParams params, CancellationSignal? signal});
ResearchPipeline({…, required ModelParams Function(ModelUse) paramsFor, Duration? ceiling});
```

**Test che falliscono prima**
- `research calls send the profile's thinking; defaults are off` (corpo identico a oggi: parità)
- `a row override turns reasoning on for compose only`
- `out of tokens retries once with doubled params`
- `with no limit an empty length answer warns without retrying`
- `the whole-research ceiling comes from the profile`
- `the Ricerca section switch and the editor write the same field` e `the switch says when a row differs`

**Commit**
- `feat(research): the research reads its profile instead of literals` — «Thinking off stays the default (the 20/10 measurement), but it is now the Ricerca profile's choice, per call, with the doubled retry kept for servers that ignore the switch.»
- `feat(settings): let the model reason during research from the Ricerca section`

---

## Task 6 — UI 1: riepilogo, editor del profilo, strumenti

**Precondizione**: task 2 (in parallelo a 3–5, su un ramo suo poi unito in `feat/model-params`: scrive impostazioni che solo 4–5 leggono).

**File**
- nuovi in `lib/features/settings/widgets/ai/model_params/`: `model_params_section.dart`, `param_controls.dart` (`TokenStepper`, `ParamSlider`, `NullableChoice`, `EngineSupportDots`, `DurationChips`, `DimmedWhenIgnored`), `profile_summary.dart`, `profile_editor.dart`, `agent_tools_block.dart`
- `lib/features/settings/screens/tabs/ai_services_tab.dart` (gruppo «PARAMETRI DEL MODELLO» fra MODELLI e AGENTI, in entrambe le disposizioni)
- test: nuovo `test/features/settings/model_params_section_test.dart`, `test/features/settings/ai_services_tab_test.dart`

**Interfacce**

```dart
class TokenStepper extends StatelessWidget { TokenLimit value; int min; ValueChanged<TokenLimit> onChanged; }
class EngineSupportDots extends ConsumerWidget { String field; }      // Q·O·D·P da backend_caps
class DimmedWhenIgnored extends ConsumerWidget { String field; Widget child; } // 0,55, resta modificabile
```

**Test che falliscono prima**
- `summary shows five rows with engine, reasoning, total and duration` (`enginesLiveProvider` finto)
- `Ricerca off shows the measurement; on reveals reasoning space; W1 on DS4`
- `no limit writes TokenLimit.unlimited; W2 with Ollama reserve; W3 without guard`
- `Senza limiti proposes the profile's time; Ripristina with Annulla`
- `Preciso and Creativo fill the fields once`
- `dots per field; a field the active engine ignores is dimmed and still editable`
- `code_map switch is disabled without the map`; `tools copy quotes §15.9 only` (le stringhe 6/8, 8/5, 57/40, 1,0/0,6, 156/118, 1,0/0,5, 187/57; nessuna cifra di §15.7)
- `ranges: stepper floor 64, at most 4 stops`
- `changes persist through extendedSettingsProvider and survive a reload`
- `both layouts contain the group`; resa a 1280×720 e 760 (`test/zz_render` locale)

**Commit**
- `feat(settings): Parametri del modello — summary and profile editor` — «Every use's reasoning, length, time and protections, with what they cost in minutes on the engine that answers and which engines ignore each field.»
- `feat(settings): agent tools switches with the measured trade-off` — «Native tool calls and the code-map features become visible switches (reverses F7 D11 on the user's request); defaults unchanged until task 8.»

---

## Task 7 — UI 2: Avanzato, Anteprima, Prova

**Precondizione**: task 3 e 6.

**File**
- nuovi in `lib/features/settings/widgets/ai/model_params/`: `engine_advanced.dart` (quattro motori, dialetto di Personalizzato, JSON extra, keep-alive, contesto Ollama in sola lettura, rifiuti recenti + «Riprova i parametri rifiutati»), `request_preview.dart`, `param_probe_panel.dart`
- nuovo `lib/core/model_params/param_probe.dart` (puro, Dio iniettato; `kSlotsReadBackVerified = false`)
- `lib/core/services/engine_live.dart` (letture `GET :8081/props`, `GET :8081/slots`, `GET :11434/api/ps`)
- test: `test/features/settings/model_params_section_test.dart` (esteso), nuovo `test/core/model_params/param_probe_test.dart`

**Interfacce**

```dart
class ParamProbe {
  Future<ProbeReport> run(ModelParams p, Dialect d, {required String url, required String model,
    required InferenceGate gate, CancellationSignal? signal});
}
class ProbeReport { Verdict length, reasoning; List<FieldVerdict>? params; String? context; List<ParamRejection> refusals; Map<String, Object> sent; }
```

**Test che falliscono prima**
- `probe waits on a busy gate and holds it` (finto `InferenceGate`)
- `probe sends max_tokens 16, no tools, Conta da 1 a 40; Qwen with reasoning gets budget 8`
- `length verdict: 16 + length is honoured, 37 is ignored, missing is not reported`
- `reasoning verdict: off as asked / engine ignores the switch / closed after 8`
- `slots rows are hidden while kSlotsReadBackVerified is false`; con il flag vero su una fixture: `top_k sent 20, server 40 is ✗`
- `DS4 and strict OpenAI say non verificabile`
- `preview lists Non inviato and Senza effetto; no max_tokens with no limit`
- `JSON extra refuses model and non-objects; dialect switch shows that engine's fields`
- `recent refusals listed; Riprova clears them`

**Commit**
- `feat(settings): per-engine advanced tuning and a strict/llama.cpp/Ollama dialect for custom`
- `feat(settings): request preview with what is not sent and what has no effect`
- `feat(settings): Prova sul motore reads back what the engine did` — «16 tokens on a prompt that needs more, so an honoured cap must end with length; Qwen's /slots comparison stays hidden until verified on a free GPU.»

---

## Task 8 — Strumenti avanzati accesi, documenti, verifica a GPU libera

**Precondizione**: task 4–7; GPU libera (nessun agente in un controllo dal vivo), istanza separata.

**File**
- `lib/core/model_params/model_profile.dart` (`brief` e `tool` veri in Agente e Sfondo) e `test/core/model_params/defaults_parity_test.dart` (C6)
- `lib/core/model_params/param_probe.dart` (`kSlotsReadBackVerified = true` solo se la forma è confermata) + fixture `test/fixtures/llamacpp_slots_b11081.json`
- `lib/core/model_params/rejection.dart` / `backend_caps.dart` (solo se la verifica smentisce una riga, con il suo test)
- `docs/superpowers/specs/2026-10-20-model-params-design.md` (con un «Esito»), `docs/superpowers/specs/2026-10-13-graph-f7-agent-uses-graph-design.md` (nota sotto D11), `.claude/CLAUDE.md` (Mappa: `lib/core/model_params/`), `docs/README.md` (indice)
- nuovo `test/live/model_params_live_check_test.dart` (saltato senza `MODEL_PARAMS_LIVE=1`)

**Test che falliscono prima**
- parità: `agent and background default to brief and tool on, api off, plannerMap on`
- `slots fixture parses into field verdicts`
- live (solo con la variabile): le voci di spec «Da verificare a GPU libera», una per test, ciascuna che registra il risultato

**Passi**: (a) commit dei default; (b) controllo dal vivo, risultati scritti nell'«Esito» della spec (anche quelli negativi: R9 DS4 alla chiusura del client, il campo di `/api/ps`, il corpo vero degli overflow); (c) documenti.

**Commit**
- `feat(agent): advanced code-map tools on by default` — «The user asked for the advanced tools on (2026-10-20). F7 §15.9, n=5: the code_map tool raises the T2 checklist 1.0 vs 0.6 at 156 s vs 118 s; the map alone takes T2 from 8 turns to 6 but T3 from 5 to 8, and T1 with both runs 57 s vs 40 s. API notes stay off (T1 187 s vs 57 s).»
- `test(model-params): live check of parameters on each engine`
- `docs(model-params): the design, its live results, and the F7 D11 note`
