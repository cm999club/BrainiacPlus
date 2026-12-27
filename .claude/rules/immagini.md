---
paths:
  - "lib/core/model_catalog/**"
  - "lib/core/image_engine/**"
  - "lib/core/services/{gpu_lease,comfyui_client,image_models_catalog}*.dart"
  - "lib/features/settings/providers/{image,comfy,generation,model_downloads,reader,reading}*.dart"
  - "lib/features/settings/widgets/ai/image_engine/**"
  - "lib/features/settings/screens/pages/{image,comfy}*.dart"
  - "lib/features/ai_assistant/services/generation_tool.dart"
---

# Immagini

Leggere le immagini allegate, creare immagini e video con ComfyUI, scaricare
i modelli, dividere la scheda video. Codice in `lib/core/model_catalog/` e
`lib/core/image_engine/`, Dart puro (l'IO in `io/`).

## Da non rompere

- **La scheda video è di chi genera o del modello di testo, mai di tutti e
  due** (2026-12-21: insieme l'avevano riempita e il PC si era bloccato). Il
  turno lo dà `GpuLease`; una generazione nuova passa da lì.
- Memoria della scheda non leggibile = si mette sempre in pausa il testo.
- Nessun dato della macchina esce: Hugging Face anonimo (`User-Agent:
  BrainiacPlus`, rimandi solo sullo stesso host), Hugging Bay solo `GET
  /api/v1/search`, mai il suo mirror né `/api/fit`.
- Scaricamenti solo da `ModelDownloads`: uno per volta in tutta l'app, col
  controllo del disco (byte che mancano + 2 GB) e, per le immagini, solo su un
  clic che dice il peso. Dopo, niente si carica da solo nella GPU.
- File solo da `huggingface.co` e `*.hf.co`, a revisione fissa (40 hex) con
  SHA-256; mai modelli gated, mai un token.
- ComfyUI solo sul loopback (`ComfyUiClient.refusalFor`), mai un rimando.
- Docker solo dai percorsi fissi di `dockerCandidates`
  (`lib/core/platform/docker_locator.dart`), argomenti fissi, mai una shell, e
  solo il container con le etichette compose di `~/ai/compose/comfy.yml`: un
  altro `comfyui` non si comanda.
- Con «Nessuno» come motore l'app non chiama ComfyUI e non legge la sua
  cartella.
- Un file generato non finisce mai sopra uno esistente.

## Una generazione per volta

| Pezzo | File |
|---|---|
| Il turno, e l'attesa dei motori locali (il cloud passa) | `GpuLease`, `core/services/gpu_lease.dart` |
| Spegne il motore di testo e lo riaccende | `GenerationHandover`, `features/settings/providers/generation_handover.dart` |
| Lo stesso per i lavori lanciati dalla pagina di ComfyUI | `ComfyQueueWatcher`, `comfy_queue_watch.dart` |
| Strumento `generate` (chat, coda, thread) | `ai_assistant/services/generation_tool.dart` → `settings/providers/generation_desk.dart` |
| Ricetta e misure per la scheda che c'è | `core/image_engine/generation_plan.dart` |

- Se la ricetta non ci sta accanto, la risposta in corso finisce, il motore si
  spegne (Qwen e DS4 coi loro script, Ollama con la sua API) e alla fine torna
  lo stesso. Quello in pausa sta nelle prefs `gpu_paused_text_v1`, così lo
  riaccende anche un'app chiusa a metà.
- Più prompt separati da `---` sono una pausa sola.
- `generate` parte anche da un'immagine del progetto (`source`): modificare
  una foto vuole FLUX.2 klein 4B (`TrialKind.takesSource`). Se manca lo
  strumento lo dice e si ferma: mai un'immagine inventata al posto della foto.

## Leggere le immagini e catalogo

- Chi legge un'immagine allegata lo dice una regola sola,
  `core/model_catalog/image_route.dart` (ignoto = solo testo), per
  Impostazioni e chat.
- `fitOf` dice come un modello ci sta adesso e a motore fermo.
- `image_catalog.dart` si controlla a mano con `dart run
  tool/model_catalog_check.dart`: usa la rete, mai nel gate.
- Il `.part` aspetta in `~/.brainiac/downloads`, fuori dal contenitore di
  ComfyUI, fino alla rinomina finale, che non attraversa i dischi. I modelli di
  Ollama passano da `/api/pull`.

## Motore delle immagini (ComfyUI)

- Card e tre pagine (Funzioni · Modelli · Consigliati) in
  `features/settings/widgets/ai/image_engine/` e
  `features/settings/screens/pages/`.
- Provider in `features/settings/providers/`: sonda, porta, workflow e nodi in
  `image_engine_providers.dart`; Avvia · Ferma · Riavvia · Libera la VRAM ·
  riparazione in `image_engine_controller.dart` (un'azione alla volta);
  «Prova» in `image_trial_controller.dart`; consigliati in
  `image_suggestions_provider.dart`.
- Ogni avvio del container esegue `git pull` + `pip install`: «Avvia» e
  «Riavvia» durano minuti e usano la rete.
- Una prova sta dentro l'`InferenceGate`: aspetta la chat, la chat non aspetta
  mai lei. Alla fine libera la VRAM; quella misurata va in
  `image_recipe_vram_v1`.
- Cache in `~/.brainiac/image_engine/`: i workflow per versione e
  `suggestions.json` (al più 40 richieste a giro, rifatte dopo 24 ore o con
  «Aggiorna»).
- Se ComfyUI-GGUF non si carica (manca `gguf`), la card lo ripara con un `pip`
  fisso nel container: si perde se il container viene ricreato.

## Aspettano l'utente

- Il proiettore di Qwen con `qwenctl` (domanda 1) e i comandi per creare
  immagini direttamente dalla chat (domanda 3) della spec delle immagini;
  leggere le immagini in Agente, coda e telefono (fase 4). L'agente intanto
  crea con `generate`.

## Sistemi

- Le card di lettura e ComfyUI sono nella pagina Motore di **Linux**. Su macOS
  e Windows non ci sono: ComfyUI è una riga di «Servizi locali» con la pagina
  da cui scaricarlo, e si mette in pausa solo Ollama, unica via lì.
- RAM e porta esposta si leggono da `/proc`: altrove risultano «non lette».

## Prove

- `test/core/image_engine/`, `test/core/model_catalog/`; `purity_test.dart`
  tiene i due moduli senza Flutter.
- Dal vivo, a GPU libera: `IMAGE_ENGINE_LIVE=1 flutter test
  test/live/image_engine_live_check_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-12-21-generation-priority-design.md`,
  `2026-11-20-images-settings-design.md`,
  `2026-11-23-image-engine-deck-design.md`.
