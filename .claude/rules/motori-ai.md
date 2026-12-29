---
paths:
  - "lib/core/services/{ollama,ds4,qwen,local_ai,local_server,engine,model,service_logo,inference,decision}*.dart"
  - "lib/core/services/{engine_live,context_window_service}.dart"
  - "lib/features/settings/providers/{ds4,engine,ollama,local_server,decision,llm_client,last_failover}*.dart"
  - "lib/features/settings/widgets/ai/*.dart"
  - "lib/features/settings/widgets/ai/engine_deck/**"
  - "lib/core/setup/**"
  - "lib/features/onboarding/**"
---

# Motori AI locali

I motori sul loopback, il loro avvio, la riserva, la velocità misurata e i
loghi. Codice in `lib/core/services/`, pagina Impostazioni → Motore.

## Da non rompere

- Solo loopback: un motore cloud passa da `motori-cloud.md`, mai da qui.
- Un client solo, `ollama_service.dart`: parla **OpenAI `/v1`**, non l'API
  nativa di Ollama; tool calling nativo, con riserva il parser a blocchi.
- Ollama su Linux è il servizio di sistema (`ollama.service`,
  `Restart=always`): l'app lo comanda solo con `pkexec systemctl
  start|stop|restart ollama.service`. Mai «ollama serve»: ne partirebbe un
  secondo sulla stessa porta.
- DS4 e Qwen non convivono sulla GPU; accanto a Qwen `turbo` non ci sta
  nessun modello Ollama.
- `ollamaEndpoint` è l'indirizzo di **Personalizzato**, non di Ollama. Il
  suo modello è `customModelName`, non `ollamaModelName`.
- Il motore decisioni (Rizzo Flow) può solo aggiungere cautela, cioè chiedere
  conferma: mai sbloccare un blocco deterministico (CommandGuard, trust MCP).
- Ogni modello mostrato ha il suo logo (scelta dell'utente): `ModelMark` per
  un modello, anche in «motore · modello»; `EngineMark` dove c'è solo il
  motore.

## La pagina Motore

- Prima il motore, poi il modello (scelta dell'utente, 2026-12-28): Ollama ·
  DwarfStar · Personalizzato, e **Qwen è un modello di Ollama**, mai un motore
  alla pari. Lo dice `EngineFamily` (`engine_family.dart`); i preset salvati
  restano quattro.
- Il nome di un motore a schermo è `EngineFamily.placeOf` («Ollama · Qwen»);
  col modello accanto basta la famiglia. «Qwen» da solo dove si accende lui.
- Qwen lo fa girare llama.cpp, non il servizio di Ollama: la pagina lo dice, e
  nessun testo deve far credere il contrario.
- Un clic su una riga di `ollama_family_models.dart` salva modello e motore
  insieme; un clic su un motore lo mostra soltanto.

## I preset (`local_ai_presets.dart`)

| Preset | Porta | Chi lo avvia | Quale modello è caricato |
|---|---|---|---|
| `ollama` | 11434 | `ollama.service` | quello della richiesta |
| `ds4` «DwarfStar (DS4)» | 8000 | `~/ai/scripts/ds4ctl` | `/v1/models` |
| `llamacpp` (Qwen, alias `qwen3.8-27b`) | 8081 | `~/ai/scripts/qwenctl` | `/props` → `model_path` |
| `custom` | a scelta | la persona | `customModelName` |

- Pagina Motore larga (≥ 1200 px, dal 2026-12-29): ogni sezione a tutta
  larghezza, stesso ordine del layout stretto; le due colonne stanno *dentro*
  le sezioni (principale → riserva, lettore | consigliati) e tornano una sotto
  l'altra quando manca spazio, contando anche la scala del testo.
- Riserva (failover): Impostazioni → Motore → «Instradamento»
  (`aiFallbackBackend`/`aiFallbackModel`, il modello solo fra quelli che
  Ollama elenca). Senza scelta la decide `defaultFallback`: ds4 → ollama,
  llamacpp → ollama, ollama → ds4 solo su Linux, `custom` nessuna.

### DS4

- Il GGUF si sceglie dal menu nella card del motore, fra i file di
  `~/ai/ds4/gguf` e il catalogo `Ds4Model` (`ds4_model.dart`); salvato in
  `ds4Model`, arriva a ds4ctl come `DS4_MODEL=gguf/<file>`. Senza scelta
  `deepseek-v4-flash`.
- Il catalogo ha V4 Flash, i GLM e Qwen3.8 Flash Next, ma cosa carica la
  build installata lo dice il suo binario (`general.architecture`,
  `readDs4BuildArchs`): quella di luglio in `~/ai/ds4` solo DeepSeek V4.
- `ds4ctl stop` esce con 1 se dopo 60 s DS4 scrive ancora la cache KV; un
  secondo stop lo chiude senza salvarla.

### Qwen (llama.cpp)

- Circa 12 volte più veloce di DS4. Il GGUF si sceglie dalla lista di
  Ollama e arriva a qwenctl come `QWEN_MODEL` (`QwenModel`, `qwen_model.dart`):

| Scelta | File | Da sapere |
|---|---|---|
| `normale` | unsloth UD-Q4_K_XL | |
| `abliterated` | Huihui UD-Q5_K_XL | senza rifiuti; lo usa anche l'Agente (scelta dell'utente) |
| `turbo` | DavidAU TURBO Q6_K | fusione con Heretic, pochi rifiuti; ~30,9 GB di VRAM |
| `qwen4` | Qwen4-35B-A3B UD-Q4_K_XL | MoE: 11,5 GB di tabella engram in RAM (`-ot per_layer_token_embd=CPU`) |

- Il template di `qwen4` risponde 500 a `reasoning_effort: medium`: qwenctl
  lo avvia con `--reasoning-effort low`.
- L'alias è lo stesso per ogni file: un nome a schermo, o scritto (resoconti,
  consumi, autore dei commit), viene da `engineModelNameProvider` o
  `modelNamerProvider` (`model_namer_provider.dart`), mai da
  `aiTarget.model` (l'utente leggeva `qwen3.8-27b` con Qwen4 caricato,
  2026-12-26).
- llama.cpp è la release ROCm ufficiale in `~/ai/llama.cpp/current` (link a
  `b13046`, dal 2026-12-08). Per aggiornarlo si scarica la release nuova e si
  sposta il link; riserva la b11081 di `~/ai/rizzo-flow/runtimes`. Unsloth e
  Ollama tengono il loro.

### Motore decisioni

- Facoltativo: Rizzo Flow in `~/ai/rizzo-flow`, porta 8017, client
  `decision_service.dart`.

## Velocità del modello

- Una misura sola, `InferenceActivity` (`inference_activity.dart`), presa
  dallo stream in `OllamaService` e attribuita a un `InferenceScope` (chat,
  compito, coda, ricerca). Chip in testata, card del compito e riga sotto la
  risposta leggono da lì: non aggiungere un secondo contatore.
- `timings_per_token` e `return_progress` (token esatti e «legge il contesto
  · N %») vanno solo nel corpo per l'url del preset llamacpp.
- Non mostrare `predicted_tokens_seconds` e `prompt_tokens_seconds` di
  `/metrics`: si svuotano a ogni lettura (misurato: 40,7 → 0 in 53 ms). Da
  `/metrics` vengono solo la media dall'avvio e occupato/in coda.

## Loghi

- Nome → autore: una regola sola, `modelBrandOf` (`model_brand.dart`), sul
  registro `ModelMaker` (`model_maker.dart`; avatar di Hugging Face in
  `assets/images/model_logos/`).
- Motore → servizio: `engineLogo()` e `ServiceLogo` (`service_logo.dart`; file
  in `assets/images/engine_logos/`). Qwen tiene il suo, col distintivo
  huihui-ai da 24 px; Personalizzato mostra Claude · ChatGPT · Google insieme
  (`ServiceMark`, solo illustrativo: l'app non manda chiavi).
- `claude`, `gemini` e `gpt-4o` non hanno logo: in Ollama sono modelli locali
  rinominati.
- Un logo nuovo porta fonte e data nel doc del registro.

## Installazione dal primo avvio (`lib/core/setup/`)

- La tappa «Servizi» del wizard installa Ollama, voce, ComfyUI, DS4, SearXNG e
  n8n senza terminale (richiesta dell'utente, 2026-12-28).
- Ogni scaricamento ha versione e SHA-256 in `setup_files.dart`; alzarne una
  vuol dire provarla. Solo il sorgente di DS4 è quello del giorno.
- Root solo con uno script fisso su stdin di un `pkexec /bin/sh -s`; un file
  senza la riga `GENERATED by BrainiacPlus` è della persona e resta com'è.
- Il motore scelto cambia solo se nessuno rispondeva.

## Sistemi

- **Linux**: tutta la pagina (`engine_deck/`), systemd e gli script.
- **macOS e Windows**: niente systemd né `qwenctl`; `ds4ctl` solo sul Mac,
  scritto dal primo avvio. Stessa pagina in due
  passi, con `mac_engine_section.dart` al posto dei pulsanti: Ollama e
  `llama-server` sulla 8080, installati con Homebrew o winget
  (`lib/core/platform/system_install.dart`); sul Mac conta la memoria
  unificata.
- **Android**: nessun motore locale, la pagina dice dove gira l'AI.

## Perché

- Spec in `docs/superpowers/specs/`: `2026-10-12-ai-engines-routing-design.md`,
  `2026-12-28-engines-two-steps-design.md`,
  `2026-12-28-first-run-services-design.md`,
  `2026-11-21-engine-deck-design.md`, `2026-11-20-ds4-model-choice-design.md`,
  `2026-11-20-qwen-gguf-choice-design.md`,
  `2026-11-20-model-logos-everywhere-design.md`,
  `2026-11-20-engine-service-logos-design.md`,
  `2026-10-20-live-telemetry-design.md`.
