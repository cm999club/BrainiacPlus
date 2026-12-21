---
paths:
  - "lib/core/services/{ollama,ds4,qwen,local_ai,local_server,engine,model,service_logo,inference,decision}*.dart"
  - "lib/core/services/{engine_live,context_window_service}.dart"
  - "lib/features/settings/providers/{ds4,engine,ollama,local_server,decision,llm_client,last_failover}*.dart"
  - "lib/features/settings/widgets/ai/*.dart"
  - "lib/features/settings/widgets/ai/engine_deck/**"
---

# Motori AI locali: preset e modelli

- `lib/core/services/local_ai_presets.dart`.
- `ollama` (`127.0.0.1:11434`; su questa macchina è il servizio di sistema
  `ollama.service`, `User=ollama`, `Restart=always`: l'app lo avvia, ferma e
  riavvia solo con `pkexec systemctl start|stop|restart ollama.service`, mai
  «ollama serve», che ne avvierebbe un secondo sulla stessa porta) | `ds4`,
  «DwarfStar (DS4)» (`127.0.0.1:8000`, server on-demand via
  `~/ai/scripts/ds4ctl`; `ds4ctl stop` esce con 1 se dopo 60 s DS4 scrive
  ancora la cache KV, e un secondo stop lo chiude senza salvarla; non solo
  DeepSeek: V4 Flash, i GLM, Qwen3.8 Flash Next. Il GGUF lo sceglie il menu
  del modello nella card del motore (pagina Motore), fra i file in
  `~/ai/ds4/gguf` e il catalogo `Ds4Model` (`ds4_model.dart`, ROCm per
  modello); salvato in `ds4Model`, arriva a ds4ctl come
  `DS4_MODEL=gguf/<file>`; senza scelta `deepseek-v4-flash`; `/v1/models` dice
  quale è caricato. Cosa carica la build installata lo dice il suo binario
  (`general.architecture`, `readDs4BuildArchs`): quella di luglio in
  `~/ai/ds4` solo DeepSeek V4) | `llamacpp` (`127.0.0.1:8081`, Qwen3.8-27B
  alias `qwen3.8-27b`, via `~/ai/scripts/qwenctl`; ~12× più veloce di ds4, non
  convivono sulla GPU; il GGUF lo sceglie il menu del modello nella card del
  motore (pagina Motore), `QwenModel`: `normale` unsloth UD-Q4_K_XL,
  `abliterated` Huihui UD-Q5_K_XL senza rifiuti, usato anche dall'Agente per
  scelta dell'utente, `turbo` DavidAU TURBO Q6_K (fusione con Heretic, pochi
  rifiuti; ~30,9 GB di VRAM, accanto nessun modello Ollama sulla GPU), `qwen4`
  Qwen4-35B-A3B unsloth UD-Q4_K_XL (MoE, la tabella engram da 11,5 GB in RAM
  con `-ot per_layer_token_embd=CPU`; il suo template rifiuta
  `reasoning_effort: medium` con un 500, quindi qwenctl lo avvia con
  `--reasoning-effort low`); arriva a qwenctl come `QWEN_MODEL`, e `/props` →
  `model_path` dice quale è caricato. Dal 2026-12-08 qwenctl usa il llama.cpp
  ufficiale in `~/ai/llama.cpp/current` (link a `b13046`, release ROCm di
  ggml-org; per aggiornare si scarica la release nuova e si sposta il link),
  con la vecchia b11081 di `~/ai/rizzo-flow/runtimes` come riserva; Unsloth e
  Ollama tengono il loro) | `custom`.
- Riserva (failover) scelta in Impostazioni → Motore → «Instradamento»
  (`aiFallbackBackend`/`aiFallbackModel`, il modello solo fra quelli che
  Ollama elenca); senza scelta ds4⇄ollama, llamacpp→ollama.
- `ollamaEndpoint` è l'indirizzo di **Personalizzato**, non di Ollama.
- Il suo modello è `customModelName` (dal 2026-11-21; prima condivideva
  `ollamaModelName` con Ollama).
- Client unico `lib/core/services/ollama_service.dart`: parla **OpenAI `/v1`**
  (non l'API nativa Ollama), tool calling nativo con fallback al parser a
  blocchi.

## Motore decisioni

- Facoltativo: Rizzo Flow (`~/ai/rizzo-flow`, `127.0.0.1:8017`, client
  `lib/core/services/decision_service.dart`): può solo aggiungere cautela
  (chiedere conferma), mai sbloccare un blocco deterministico (CommandGuard,
  trust MCP).

## Velocità del modello

- Una misura sola, `InferenceActivity`
  (`lib/core/services/inference_activity.dart`), presa dallo stream in
  `OllamaService` e attribuita a un `InferenceScope` (chat, compito, coda,
  ricerca); il chip in testata, la card del compito e la riga sotto la
  risposta leggono da lì.
- Solo all'url del preset llamacpp il corpo porta `timings_per_token` e
  `return_progress` (token esatti e «legge il contesto · N %» dal vivo).
- I gauge `predicted_tokens_seconds` e `prompt_tokens_seconds` di `/metrics`
  sono un secchio che si svuota a ogni lettura (misurato: 40,7 → 0 in 53 ms):
  nessun lettore li mostra più; da `/metrics` restano la media dall'avvio
  («media») e occupato/in coda.

## Loghi dei modelli

- L'utente li vuole ovunque compare un modello.
- Registro `ModelMaker` (`lib/core/services/model_maker.dart`, avatar Hugging
  Face in `assets/images/model_logos/`, fonte e data nel doc), una regola sola
  nome → autore, `modelBrandOf` (`model_brand.dart`).
- I nomi del cloud (`claude`, `gemini`, `gpt-4o`) non hanno logo: in Ollama
  sono modelli locali rinominati.
- Per un modello, anche in «motore · modello», `ModelMark`.
- Dove c'è solo il motore, il logo ufficiale del suo servizio (scelta
  dell'utente, 2026-11-20 pomeriggio), widget `EngineMark`: il lama di Ollama,
  il simbolo di DwarfStar, Qwen tiene il suo (distintivo huihui-ai da 24 px),
  Personalizzato Claude · ChatGPT · Google in un segno solo (`ServiceMark`,
  illustrativo: l'app non manda chiavi).
- Registro `ServiceLogo` + regola `engineLogo()` in
  `lib/core/services/service_logo.dart`, file in `assets/images/engine_logos/`
  (fonte e data nel doc).
