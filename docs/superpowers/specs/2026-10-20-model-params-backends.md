# Parametri per richiesta: cosa accetta ciascun backend

Data: 2026-10-20. Lavoro di sola lettura: nessuna chiamata di inferenza, nessun
server avviato o fermato. Serve a progettare «Impostazioni → AI → parametri del
modello» (richiesta dell'utente: «nessun limite», tool avanzati attivi, ogni
parametro configurabile).

Tag di evidenza usati sotto:
- **[src]** letto nel sorgente della versione che gira davvero
- **[bin]** controllato con `strings` sul binario che gira
- **[doc]** documentazione ufficiale della stessa versione
- **[log]** log del server
- **[inf]** dedotto, non verificato dal vivo (va controllato a GPU libera)

---

## 0. Cosa gira davvero (versioni e flag)

| Backend | Binario / versione | Flag che contano | Fonte |
|---|---|---|---|
| **llamacpp** `:8081` | `~/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-rocm/llama-server`, **build 11081, commit `161755f29`** | `-c 65536 --jinja -fa on -ngl 99 --alias qwen3.8-27b --metrics --spec-type draft-mtp --spec-draft-n-max 3`. **Non impostati**: `-n` (= -1, infinito), `--reasoning-budget` (= -1), `--reasoning-format` (= auto), `--reasoning` (= auto, dal template), `--temp/--top-k/...`, `--cache-ram` (= 8192 MiB), `-np` (= auto → 4) | `~/ai/scripts/qwenctl`, `llama-server --version`, `ps` |
| | Il log all'avvio riporta `n_slots = 4, n_ctx_slot = 65536, kv_unified = 'true'` e «chat template supports preserving reasoning, it is enabled by default». I 4 slot condividono **un unico pool KV da 65 536 token**. | | [log] `~/ai/logs/qwen-server.log` |
| | Default di sampling scritti nel GGUF: `general.sampling.temp = 1.0`, `top_k = 20`, `top_p = 0.95` (llama.cpp li applica quando manca il flag CLI); `min_p` resta al default CLI 0.05 | | [src] metadati GGUF; [bin] chiavi `general.sampling.*` in libllama; il valore effettivo è [inf] → da confermare con `GET /props` |
| **ollama** `:11434` | **Ollama 0.40.3 nativo** (systemd `/usr/local/bin/ollama serve`), non il container Docker: `~/ai/compose/llm.yml` è vecchio (il container `ollama` è fermo da 4 mesi, v0.22.1) | Nessun `OLLAMA_CONTEXT_LENGTH` → contesto predefinito «4k/32k/256k secondo la VRAM» | `systemctl cat ollama`, `ollama --version`, [src] `envconfig/config.go` |
| **ds4** `:8000` | **Binario vivo `~/ai/ds4/ds4-server` del 13 luglio** = branch `local/rdna4-jul13`, commit `03967ef` (sopra upstream `80ebbc3`, 17 giugno). Il sorgente in HEAD (`d7f604c`, 15 settembre) **non è quello che gira**: il 15 settembre sono stati ricompilati i `.o` e `ds4-bench`, ma `ds4-server` non è stato ricollegato. Nel binario non compaiono le stringhe `chat_template_kwargs`, `enable_thinking`, `ignore_eos`. | `--rocm --ctx 100000 --ssd-streaming --ssd-streaming-cache-experts 22GB --kv-disk-dir ... --kv-disk-space-mb 16384`; `-n` non impostato → **default 393 216**; niente `--batched-session` (una sessione sola) | `~/ai/scripts/ds4-server.sh`, `git reflog`, `ls -la`, [bin] |
| **custom** | sconosciuto (un server compatibile OpenAI sul loopback) | — | — |

> **Attenzione a ds4.** Le sezioni ds4 qui sotto descrivono il **binario vivo
> (luglio)**. Dove HEAD si comporta diversamente lo segnalo come «HEAD:». Se
> qualcuno ricollega `ds4-server` da HEAD, quelle righe cambiano.

---

## 1. Tabella parametri × backend (`POST /v1/chat/completions`)

Legenda: **OK** = rispettato · **ignorato** = accettato senza errore e senza effetto ·
**400** = rifiutato · **solo nativo** = esiste solo su un altro endpoint ·
**clamp** = riportato nell'intervallo valido senza errore.

### 1a. Lunghezza

| Parametro | llamacpp (b11081) | Ollama /v1 (0.40.3) | ds4 (binario vivo) | custom |
|---|---|---|---|---|
| `max_tokens` | OK, alias di `n_predict` (ci sono anche gli alias `max_completion_tokens` e `n_predict`). Limite rigido **[-1, INT32_MAX]**: `-1` vuol dire infinito, `0` valuta solo il prompt, un valore minore di -1 dà **400**. `null` o assente → `-n` del server (-1). [src] `server-schema.cpp:44` | OK → `options.num_predict`. `-1` vuol dire infinito (default di `num_predict` = -1, salvo che lo imposti il Modelfile). [src] `openai.go`, `api/types.go DefaultOptions` | OK (anche `max_completion_tokens`). **Un valore ≤ 0 diventa 0 e genera ZERO token** (`json_int` porta i negativi a 0; il ciclo gira `while completion < max_tokens`). Assente → 393 216, ridotto allo spazio di contesto libero (100 000 − prompt). [src] | OK, nucleo OpenAI |
| `max_completion_tokens` | OK (alias) | **ignorato** (manca nella struct) | OK (alias) | OK con OpenAI; dipende dal server |
| contesto (`n_ctx`, `num_ctx`) | **lato server** (`-c`, per slot 65 536, pool condiviso). Non si cambia per richiesta. Con contesto pieno e context shift spento (default): stop, `truncated=true`, `finish_reason` = `length`. [src] `server-context.cpp:1886` | **solo nativo** (`/api/chat` `options.num_ctx`) oppure con un Modelfile `PARAMETER num_ctx`. [doc] «The OpenAI API does not have a way of setting the context size». Context shift **attivo** per default (`Shift == nil` → true): oltre `num_ctx` la cronologia scorre e la generazione continua. [src] `routes.go` | lato server (`--ctx 100000`). Un prompt ≥ ctx dà **400** «Prompt has N tokens…». [src] | lato server |
| `t_max_predict_ms` | OK (tempo massimo di generazione, controllato a ogni a capo; 0 = spento) | ignorato | ignorato | ignorato o 400 |

### 1b. Campionamento

| Parametro | llamacpp | Ollama /v1 | ds4 (vivo) | custom |
|---|---|---|---|---|
| `temperature` | OK, clamp [0, ∞). Assente → default del server (GGUF 1.0 [inf]) | OK. **Assente → 1.0 forzato**, che **scavalca** il Modelfile. [src] `openai.go` `else { options["temperature"] = 1.0 }` | OK **solo a pensiero spento**. **A pensiero acceso, temperature, top_p, top_k e min_p vengono sovrascritti** con 1.0 / 1.0 / 0 / 0.05 (ciclo di decodifica del binario di luglio). HEAD rispetta i valori espliciti anche col pensiero. [src] | OK |
| `top_p` | OK, clamp [0, 1] | OK. **Assente → 1.0 forzato** | come `temperature` (default 1.0) | OK |
| `top_k` | OK, clamp ≥ 0 (0 = spento). Default GGUF 20 [inf] | **ignorato** su /v1 · **solo nativo** `options.top_k` | OK a pensiero spento (default 0 = spento) | spesso ignorato o 400; vLLM lo accetta [inf] |
| `min_p` | OK, clamp [0, 1], default 0.05 | **solo nativo** `options.min_p` | OK a pensiero spento, default 0.05 | come sopra |
| `typical_p` | OK (1.0 = spento) | solo nativo (deprecato) | ignorato | — |
| `top_n_sigma`, `xtc_probability`, `xtc_threshold`, `dynatemp_range`, `dynatemp_exponent`, `adaptive_target`, `adaptive_decay` | OK (estensioni llama.cpp; `xtc_*` clamp [0, 1]; `adaptive_decay` rigido [0, 0.99] → altrimenti 400) | ignorato | ignorato | — |
| `repeat_penalty` | OK (1.0 = spento; default CLI 1.0) | **solo nativo** `options.repeat_penalty` | ignorato | — |
| `repeat_last_n` | OK, **rigido [0, INT32_MAX]**: in questa build `-1` dà 400 (i vecchi README dicevano «-1 = ctx») | solo nativo | ignorato | — |
| `presence_penalty` / `frequency_penalty` | OK (0 = spento) | OK | **ignorato** (saltati dal parser) | OK |
| `dry_multiplier`, `dry_base` (< 1 torna al default 1.75), `dry_allowed_length`, `dry_penalty_last_n` (rigido ≥ 0), `dry_sequence_breakers` | OK (DRY spento: multiplier 0) | ignorato | ignorato | — |
| `mirostat`, `mirostat_tau`, `mirostat_eta` | OK (`mirostat` clamp [0, 2]) | ignorato (Ollama recente non li ha più nelle Options) | ignorato | — |
| `seed` | OK (-1 = casuale) | OK | OK se > 0; 0 o negativo → casuale | OK |
| `logit_bias` | OK (array `[tok, bias]` o mappa; `false` bandisce il token) | ignorato ([doc] non supportato) | ignorato | OK con OpenAI |
| `n` | alias di `n_cmpl`, **rigido [1, n_parallel = 4]**: oltre dà 400 | ignorato ([doc]) | ignorato | OK con OpenAI |
| `logprobs` / `top_logprobs` | OK → `n_probs` (default 20). Errore se `logprobs` è usato con tools + stream; `top_logprobs` senza `logprobs` dà errore | `logprobs` OK (bool), `top_logprobs` OK; [doc] li segna ancora come non supportati | ignorato | OK |
| `samplers` (ordine) | OK. Default `penalties;dry;top_n_sigma;top_k;typ_p;top_p;min_p;xtc;temperature` | ignorato | ignorato | — |
| `ignore_eos` | OK | ignorato | ignorato (HEAD: OK, ma solo con `temperature: 0`, altrimenti 400) | — |
| `min_keep` | OK (rigido ≥ 0) | ignorato | ignorato | — |

### 1c. Pensiero (reasoning)

| Parametro | llamacpp + Qwen3.8 | Ollama /v1 | ds4 (vivo) | custom |
|---|---|---|---|---|
| **Default** | pensiero **ACCESO** (template: `enable_thinking is undefined` → `<think>`), effort `xhigh` | modello con capacità di pensiero e nessun valore → `think = true` | pensiero **ACCESO**, effort high | dipende |
| `chat_template_kwargs.enable_thinking` | OK, ma **deve essere un booleano JSON**: la stringa `"false"` dà **400** «invalid type for "enable_thinking"». [src] `server-common.cpp:1336` | **ignorato** | **ignorato nel binario vivo** (il campo viene saltato); HEAD: OK | dipende (vLLM sì [inf]) |
| `reasoning_effort` | `"none"` → pensiero spento. Altri valori passano al template Qwen: `low`, `medium`, `high` (= xhigh), `xhigh`. **`minimal` e `max` fanno scattare `raise_exception` nel template** → errore (lo stato HTTP probabilmente è 500, [inf]). [src] template GGUF righe 58-70 | `"none"` → `think: false`; `minimal` → low; `xhigh`/`ultra` → max; nomi definiti dal modello passano così come sono. Valore sconosciuto → **400** «invalid reasoning value». **Su un modello senza pensiero, ogni valore diverso da `none` dà 400** «does not support thinking». [src] | `"none"` → spento. `low`/`medium`/`minimal`/`high`/`xhigh` → tutti HIGH; `max` → MAX solo con ctx ≥ 393 216 (qui 100 000 → HIGH). Valore sconosciuto → **400** «invalid JSON request». [src] | OpenAI: solo modelli di ragionamento; su altri 400 |
| `reasoning: {effort}` | ignorato | OK (come `reasoning_effort`) | ignorato | OpenAI Responses |
| `think` (bool) | ignorato | **solo nativo** `/api/chat` `think: true/false/"low"/"medium"/"high"/"max"` | **OK** (`think: false`) | — |
| `thinking: {type: "disabled"}` o `false` | ignorato | ignorato | **OK** | — |
| modello alias `deepseek-chat` / `deepseek-reasoner` | — | — | OK: pensiero spento / acceso | — |
| **budget di pensiero** | **OK per richiesta**: `reasoning_budget_tokens` (alias `thinking_budget_tokens`), **-1 = illimitato** (default), 0 = chiude subito, N = dopo N token forza `</think>`. Facoltativo `reasoning_budget_message` (testo inserito prima della chiusura). Vale solo se il template ha i tag di fine pensiero (Qwen sì). [src] `server-common.cpp:1388`, `server-schema.cpp:387` | **non esiste** | **non esiste** | — |
| `reasoning_format` | OK: `none` (pensiero dentro `content`), `deepseek` (in `reasoning_content`), `deepseek-legacy`; default `auto` → `reasoning_content` | — (il pensiero arriva in `reasoning`) | — (lo restituisce separato) | — |
| `reasoning_control` | OK: il pensiero si può chiudere a richiesta via `POST /v1/chat/completions/control` | — | — | — |

Il client dell'app riunisce già `reasoning_content` e `reasoning` in `<think>`
(`ollama_service.dart:498`).

> **L'unico interruttore portabile è `reasoning_effort: "none"`.** Spegne il
> pensiero su llamacpp, su Ollama (anche sui modelli senza pensiero, perché
> manda `think:false`) e sul ds4 vivo. Invece `chat_template_kwargs.enable_thinking:
> false` **non ha effetto sul ds4 vivo** né su Ollama /v1. Il fix in corso sulla
> ricerca deve usare `reasoning_effort: "none"`, o in più `think: false` per ds4.

### 1d. Formato, stop, strumenti

| Parametro | llamacpp | Ollama /v1 | ds4 (vivo) | custom |
|---|---|---|---|---|
| `stop` (stringa o array) | OK (si aggiungono gli stop del template) | OK | OK | OK (OpenAI: massimo 4) |
| `response_format: json_object` | OK (con `schema` facoltativo) | OK → `format: "json"` | **ignorato** | OK |
| `response_format: json_schema` | OK (schema convertito in grammatica) | OK → `format: <schema>` | **ignorato** | OK |
| altro `response_format.type` | **400** (accetta solo text, json_object, json_schema) | ignorato | ignorato | 400 |
| `grammar` / `json_schema` (grezzi) | OK; insieme danno errore; `grammar` insieme a `tools` dà **400** | ignorato | ignorato | — |
| `tools` | OK (richiede `--jinja`, attivo) | OK | OK (DSML) | OK |
| `tool_choice` | stringa `auto`/`none`/`required` [inf: valori dal parser comune]; un oggetto non stringa ricade su `auto` (`json_value`) | **ignorato** ([doc]) | solo `"none"` ha effetto (spegne gli strumenti); il resto viene saltato e vale come auto | OK |
| `parallel_tool_calls` | OK; default = capacità del template | ignorato | ignorato | OK |
| strumenti del server (`--tools`, `--agent`) | flag del **server**, sperimentali, «do not enable in untrusted environments» — **non da usare**: l'app ha già i suoi strumenti col suo CommandGuard | — | — | — |

### 1e. Cache, slot, streaming

| Parametro | llamacpp | Ollama /v1 | ds4 (vivo) | custom |
|---|---|---|---|---|
| `stream`, `stream_options.include_usage` | OK | OK | OK | OK |
| `cache_prompt` | OK (default true) | — | — (la cache KV su disco è lato server) | — |
| `n_cache_reuse`, `n_keep`, `id_slot` | OK (`id_slot` -1 = qualunque) | — | — | — |
| `keep_alive` | — | **OK su /v1** (estensione di Ollama 0.40.3) | — | — |
| `timings_per_token`, `return_progress` | OK (velocità e avanzamento del prompt in streaming) | — | — | — |
| campi sconosciuti | **ignorati** (copiati nei parametri e poi lasciati cadere) | **ignorati** (gin `ShouldBindJSON`, nessun DisallowUnknownFields) | **ignorati** (`json_skip_value`) | **OpenAI vero: 400 «Unrecognized request argument»**; i server locali di solito li ignorano |
| `null` | = «usa il default del server» (`has_value`) | campo puntatore → assente | errore di parse → 400 per i numeri [inf] | dipende |

Codici d'errore di llamacpp: `std::invalid_argument` diventa **400**
`invalid_request_error`; `std::runtime_error` (per esempio «tools param requires
--jinja», «Cannot use both json_schema and grammar», `raise_exception` del
template) diventa **500**. [src] `server.cpp` `ex_wrapper`. I valori fuori da un
limite rigido danno 400 «Field 'x': Value must be between …»; quelli fuori da un
limite morbido vengono riportati nell'intervallo senza errore.

---

## 2. «Nessun limite»: cosa vuol dire su ciascun backend

Il client manda già `'max_tokens': ?maxTokens` (`ollama_service.dart:240, 340`):
con `maxTokens == null` la chiave **non viene inviata**. Questo è il modo giusto e
portabile per chiedere «nessun limite».

| Backend | Come chiedere «nessun limite» | Tetto reale | Trappola |
|---|---|---|---|
| llamacpp | ometti `max_tokens` (oppure `-1` o `null`) → `n_predict = -1` | il contesto dello slot: 65 536 − prompt, con un pool **condiviso** fra i 4 slot. A contesto pieno lo stop dà `finish_reason: length` | `-2` o meno dà 400. Il pensiero ha un tetto proprio: `reasoning_budget_tokens` (-1 = illimitato) |
| Ollama | ometti `max_tokens` (oppure `-1`) → `num_predict = -1` | **nessuno**: il context shift è attivo, quindi un modello che va in loop può generare all'infinito | serve un tetto di sicurezza (tempo o token) lato app. `num_ctx` non si regola da /v1 |
| ds4 | **ometti `max_tokens`** → 393 216, ridotto a 100 000 − prompt | il contesto (100 000) | **`max_tokens: -1` o `0` dà ZERO token**: `finish_reason: length` con risposta vuota. A ~2-4 tok/s il tetto reale è il tempo, non i token |
| custom | ometti `max_tokens` | dipende dal server | alcuni server mettono un default basso (16 o 256) se lo ometti [inf] |

> Regola per le impostazioni: «Nessun limite» deve essere **null o assente nella
> richiesta**, mai `-1`. Con `-1` ds4 risponde vuoto.

---

## 3. Cosa fa oggi l'app (limiti trovati, per il lavoro successivo)

| Dove | Valore | Nota |
|---|---|---|
| `research_pipeline.dart:238, 277, 349` | temperature 0.2 / 0.1 / 0.3, max_tokens **600 / 400 / 3000** | su Qwen il pensiero (xhigh) consuma il budget e la risposta arriva vuota (fix in corso) |
| `ai_chat_controller.dart:468, 473` | `kAgentReplyMaxTokens = kChatReplyMaxTokens = 16384` | [log] una generazione su `:8081` si è fermata esattamente a **16 384 token** dopo 348 s (`eval time = 347888 ms / 16384 tokens`): è questo tetto |
| `project_architect.dart:302` | 0.2 / 4096 | |
| `automation_assistant_service.dart` | 0.1–0.5, `generateCode` → 2000 token | |
| `ollama_service.dart` | default `temperature = 0.7`, **sempre inviata** | su ds4 a pensiero acceso non conta nulla; su Ollama, se la omettessimo, diventerebbe 1.0 e non il valore del Modelfile |
| `local_ai_presets.dart:225` `contextBudgetChars` | 120 000 caratteri (llamacpp) / 24 000 (gli altri) | è il budget di **input**, non quello di output |

---

## 4. Indicazioni per «Impostazioni → AI → Parametri del modello»

1. **Profilo per motore.** Un profilo per motore (llamacpp, ollama, ds4,
   custom), più eventuali override per sezione (chat, agente, ricerca, …), dove
   ogni campo ha «Predefinito del server» (valore `null`, la chiave non si
   invia) oppure un valore. Il client manda **solo** le chiavi che il motore
   supporta, secondo la tabella del §1 trasformata in una mappa delle capacità
   in codice: Dart puro, testabile, una riga per parametro.
2. **Campi comuni** (tutti e quattro): max_tokens (Nessun limite = null),
   temperature, top_p, seed, stop, tools on/off, pensiero (spento =
   `reasoning_effort:"none"`).
3. **Solo llamacpp**: top_k, min_p, typical_p, repeat_penalty/last_n,
   presence/frequency, DRY, XTC, top_n_sigma, mirostat, samplers, **budget di
   pensiero** (con messaggio), reasoning_format, effort
   low/medium/high/xhigh, response_format/json_schema, parallel_tool_calls,
   cache_prompt, `t_max_predict_ms` (un tetto di tempo, utile per «nessun limite
   ma non all'infinito»).
4. **Solo Ollama**: presence/frequency, response_format, keep_alive su /v1. Per
   top_k, min_p, repeat_penalty, num_ctx e think servirebbe passare
   all'endpoint nativo `/api/chat` (`options{}`): è un cambio al client, da
   decidere a parte. In alternativa si usa un Modelfile.
5. **Solo ds4**: temperature/top_p/top_k/min_p hanno effetto **solo a pensiero
   spento** (va scritto nella UI). Effort: di fatto solo acceso o spento (con ctx
   100 000 tutti i livelli valgono HIGH). Niente penalità, niente JSON mode.
6. **Custom**: solo il nucleo OpenAI, più un campo «JSON extra (avanzato)» per le
   estensioni, perché un server OpenAI rigido rifiuta con 400 le chiavi che non
   conosce.
7. **Tetto di sicurezza** quando c'è «nessun limite»: un tempo massimo per
   chiamata (llamacpp: `t_max_predict_ms`; per gli altri un timeout lato app),
   visto che Ollama col context shift e un modello in loop non si fermano mai.
8. Da verificare a GPU libera prima di implementare: `GET :8081/props`
   (`default_generation_settings`, cioè i veri default di temp/top_k/top_p);
   `POST :11434/api/show` sui modelli Ollama installati (`capabilities` e valori
   di thinking); lo stato HTTP di un `reasoning_effort:"max"` su Qwen; e la
   decisione dell'utente su ds4 (ricollegare da HEAD cambia la gestione del
   pensiero e del campionamento).

---

## 5. Fonti

- `~/ai/scripts/qwenctl`, `~/ai/scripts/ds4ctl`, `~/ai/scripts/ds4-server.sh`, `~/ai/compose/{llm,llamacpp}.yml`
- `~/ai/logs/qwen-server.log` (avvio: slot e ctx; la generazione da 16 384 token), `~/ai/logs/ds4-server.log`
- `llama-server --help` (build 11081), salvato in scratchpad; `strings` su `libllama-server-impl.so`, `libllama*.so`
- Sorgente llama.cpp al commit `161755f29`: `tools/server/server-schema.cpp` (campi, limiti, alias), `server-common.cpp` (`oaicompat_chat_params_parse`), `server-context.cpp` (n_predict, contesto pieno), `server.cpp` (400 o 500), `README.md` — https://github.com/ggml-org/llama.cpp/tree/161755f29/tools/server
- Template chat Qwen3.8 estratto dal GGUF (`tokenizer.chat_template`, righe 58-70 e 178-182); metadati `general.sampling.*`
- Ollama v0.40.3: `openai/openai.go` (`ChatCompletionRequest`, `FromChatRequest`, `ThinkingFromReasoningEffort`), `api/types.go` (`Options`, `DefaultOptions`, `ValidateLegacyThinking`), `server/routes.go` (thinking 400, Shift), `docs/api/openai-compatibility.mdx` — https://github.com/ollama/ollama/tree/v0.40.3
- ds4: `git show 03967ef:ds4_server.c` (`parse_chat_request`, `json_int`, `parse_reasoning_effort_name`, ciclo di decodifica con override del campionamento), `ds4.h` (default 1.0/1.0/0.05), `ds4.c` (`DS4_THINK_MAX_MIN_CONTEXT 393216`), `docs/SERVER.md`, `ds4-server --help thinking`; HEAD `d7f604c` per le differenze
- App (solo lettura): `lib/core/services/ollama_service.dart`, `local_ai_presets.dart`, `research_pipeline.dart`, `ai_chat_controller.dart`
