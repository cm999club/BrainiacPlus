---
paths:
  - "lib/core/services/cloud/**"
  - "lib/features/settings/providers/{cloud_engine_providers,project_llm_client_provider}.dart"
  - "lib/features/settings/widgets/ai/cloud_projects_section.dart"
  - "lib/features/**/project_{engine,env}_panel.dart"
  - "lib/features/ai_assistant/services/cloud_key_scrubber.dart"
---

# Motori cloud

Un progetto può rispondere con un servizio cloud (Anthropic, OpenAI, Gemini,
OpenRouter, Meta Muse) e la chiave API del suo `.env`. È l'unica eccezione al
loopback. Codice in `lib/core/services/cloud/`, Dart puro.

## Da non rompere

- Si accende per singolo progetto, mai per tutta l'app.
- Al cloud va solo il lavoro della persona: automazioni e MCP restano locali
  (`TaskOrigin`). Un guasto del cloud passa al motore locale e avvisa, mai il
  contrario.
- La scelta sta in `~/.brainiac/cloud_engines.json`, mai in `.brainiac/` del
  progetto: lì scrivono gli agenti.
- La chiave sta nel `.env` del progetto, mai in un `.env` tracciato da git.
  Gli agenti leggono e scrivono i `.env` (scelta dell'utente, 2026-11-21), ma
  le cinque chiavi cloud arrivano al modello oscurate
  (`cloud_key_scrubber.dart`).
- Al tetto mensile la chiamata non parte e la chat chiede con una card;
  all'80 % un avviso, una volta al mese.
- Meta Muse solo nei modelli Standard: i `-contributor` costano meno perché i
  contenuti addestrano Meta, e il ponte non li manda mai (`refusesModel`). La
  chiave è `META_MODEL_API_KEY`, non il generico `MODEL_API_KEY`.

## Dove sta cosa

| Pezzo | File |
|---|---|
| Chi sceglie il client | `projectLlmClientProvider` (`project_llm_client_provider.dart`) |
| Ponte sotto `OllamaService` | `CloudBridgeAdapter` (`cloud_bridge_adapter.dart`) |
| Anthropic: `/v1/chat/completions` → Messages API | `anthropic_request.dart`, `anthropic_stream.dart` |
| Gli altri quattro: corpo col Bearer, senza le `refusedKeys` | `openai_cloud.dart` |
| Servizi e modelli | `cloud_provider.dart` |
| Listino, con fonti e date | `cloud_prices.dart` |
| Spesa, in `~/.brainiac/cloud_spend.jsonl` | `cloud_spend_ledger.dart` |
| Lettura e scrittura del `.env` | `project_env_store.dart` |
| Pannello «Motore AI» («Ho capito» obbligatorio) | `project_engine_panel.dart` |
| Pannello «Variabili d'ambiente» | `project_env_panel.dart` |

- Anthropic: cache automatica, ragionamento adattivo riassunto, ripiego lato
  server sui rifiuti.
- La spesa si legge dall'`usage`; per OpenRouter dal `cost` che dice lui.
- I prezzi di lancio di Gemini scadono: rileggi le date prima di fidarti.

## Sistemi

- Il `.env` si scrive senza seguire i link: su Linux con `dd` GNU, su macOS
  coi descrittori (`posix_fd.dart`), su Windows con `dart:io`
  (`project_env_plain_windows.dart`, solo dietro `Platform.isWindows`).
- Provati sui runner: `test/macos/env_writers_no_follow_test.dart` e
  `test/windows/env_writers_plain_test.dart`.

## Prove

- `test/core/services/cloud/`; `cloud_key_leak_test.dart` e
  `cloud_key_sinks_guard_test.dart` cercano chiavi che escono.
- Dal vivo **spende credito**, solo con l'ok della persona: `CLOUD_LIVE=1
  CLOUD_LIVE_PROJECT=<progetto> [CLOUD_LIVE_SERVICE=openai|gemini|openrouter]
  flutter test test/live/cloud_engine_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-11-20-cloud-engine-keys-design.md`, e per la
  chiave nel pannello `2026-11-23-engine-panel-api-key-design.md`.
