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

- `lib/core/model_catalog/`, Dart puro; l'IO in `io/`.
- `image_catalog.dart` si controlla a mano con `dart run
  tool/model_catalog_check.dart` (usa la rete, mai nel gate); `fitOf` dice
  come un modello ci sta adesso e a motore fermo, e nessun dato della macchina
  esce.
- Gli scaricamenti passano da `ModelDownloads`
  (`features/settings/providers/model_downloads_provider.dart`): uno alla
  volta per tutta l'app, ognuno col controllo del disco (i byte che mancano
  più 2 GB di margine); nelle schede delle immagini solo su un clic che dice
  il peso.
- Ollama via `/api/pull`; i file solo da `huggingface.co` e `*.hf.co` a
  revisione fissa con SHA-256, niente gated né token, e il `.part` aspetta in
  `~/.brainiac/downloads` (fuori dal contenitore di ComfyUI) fino alla
  rinomina finale, che non attraversa i dischi; dopo uno scaricamento non si
  carica niente nella GPU.
- Chi legge un'immagine allegata lo dice una regola sola,
  `core/model_catalog/image_route.dart` (ignoto = solo testo): Impostazioni e
  chat la leggono uguale.
- Nel gruppo IMMAGINI resta «Leggere le immagini»: «Creare immagini» (le
  ricette di ComfyUI) vive ora nel mazzo del Motore delle immagini.
- Esclusi: Agente, coda e telefono (fase 4); il proiettore di Qwen e `qwenctl`
  (domanda 1) e la creazione di immagini dalla chat (domanda 3) aspettano
  l'utente; l'agente invece crea immagini e video con lo strumento `generate`
  (vedi **Una generazione per volta**).
- Design: `docs/superpowers/specs/2026-11-20-images-settings-design.md`.

## Una generazione per volta (dal 2026-12-21)

- La scheda video è di chi genera o del modello di testo, mai di tutti e due
  (insieme l'avevano riempita e il PC si era bloccato).
- `GpuLease` (`core/services/gpu_lease.dart`) dà il turno alle generazioni in
  fila e fa aspettare in `OllamaService` le chiamate ai motori sul loopback
  (il cloud passa).
- `GenerationHandover`
  (`features/settings/providers/generation_handover.dart`): se la ricetta non
  ci sta accanto, la risposta in corso finisce, il motore si spegne (Qwen e
  DS4 con i loro script, i modelli di Ollama con la sua API, unica via su
  macOS e Windows), e alla fine torna lo stesso; quello in pausa sta nelle
  prefs `gpu_paused_text_v1`, così lo riaccende anche un'app chiusa a metà.
- Memoria della scheda non leggibile = si mette sempre in pausa.
- `ComfyQueueWatcher` (`comfy_queue_watch.dart`, tenuto vivo dalla dashboard)
  fa lo stesso per i lavori lanciati dalla pagina di ComfyUI: guarda `/queue`
  ogni secondo, solo con ComfyUI come motore.
- Strumento `generate` (`ai_assistant/services/generation_tool.dart` →
  `settings/providers/generation_desk.dart`): chat, coda e thread, solo con
  ComfyUI; più prompt separati da `---` sono una pausa sola; ricetta e misure
  le sceglie `core/image_engine/generation_plan.dart` per la scheda che c'è; i
  file vanno nel progetto, mai sopra uno esistente.
- Design: `docs/superpowers/specs/2026-12-21-generation-priority-design.md`.

## Motore delle immagini

- `lib/core/image_engine/`, Dart puro; l'IO in `io/`.
- ComfyUI nella scheda Motore, sotto il mazzo dei motori AI.
- La card grande e le tre piccole (Funzioni · Modelli · Consigliati) stanno in
  `features/settings/widgets/ai/image_engine/`, le loro pagine e il log in
  `features/settings/screens/pages/`
  (`image_{functions,models,suggestions}_page.dart`, `comfy_log_page.dart`).
- In `features/settings/providers/`: sonda, porta di Docker, workflow e nodi
  in `image_engine_providers.dart`; Avvia · Ferma · Riavvia · Libera la VRAM ·
  riparazione in `image_engine_controller.dart` (un'azione alla volta, anche
  per le note della GPU); «Prova» in `image_trial_controller.dart`; i
  consigliati in `image_suggestions_provider.dart`.
- Con «Nessuno» la app non chiama ComfyUI e non legge la sua cartella.
- ComfyUI solo sul loopback (`ComfyUiClient.refusalFor`, mai un rimando).
- Docker solo da `/usr/bin/docker` o `/usr/local/bin/docker`, argv fissi, mai
  una shell, e solo per il container con le etichette compose di
  `~/ai/compose/comfy.yml` (servizio `comfyui`): un altro `comfyui` la app non
  lo comanda.
- Ogni avvio del container esegue l'entrypoint di ComfyUI (`git pull` + `pip
  install`): «Avvia» e «Riavvia» durano minuti e usano la rete.
- Scaricamenti solo da `ModelDownloads`, fissati al clic (revisione di 40 hex
  e SHA-256 da `paths-info`), mai gated.
- Hugging Face anonimo (`User-Agent: BrainiacPlus`, rimandi solo sullo stesso
  host); Hugging Bay solo la ricerca, `GET /api/v1/search`, mai il suo mirror
  né `/api/fit`; nessun dato della macchina esce.
- La cache sta in `~/.brainiac/image_engine/`: i workflow di ComfyUI per
  versione, e in `suggestions.json` quello che dicono Hugging Face e Hugging
  Bay (al più 40 richieste a giro, rifatte dopo 24 ore o con «Aggiorna»).
- Una prova alla volta, dentro l'`InferenceGate`: aspetta la chat, la chat non
  aspetta mai lei; alla fine libera la VRAM, e la VRAM misurata va in
  `image_recipe_vram_v1`.
- ComfyUI-GGUF che non si carica (manca il pacchetto `gguf`): la card lo
  ripara con un `pip` fisso nel container (utente 1000), che si perde se il
  container viene ricreato.
- Dal vivo, a GPU libera: `IMAGE_ENGINE_LIVE=1 flutter test
  test/live/image_engine_live_check_test.dart`.
- Design: `docs/superpowers/specs/2026-11-23-image-engine-deck-design.md`.
