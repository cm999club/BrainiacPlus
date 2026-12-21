---
paths:
  - "lib/core/services/cloud/**"
  - "lib/features/settings/providers/{cloud_engine_providers,project_llm_client_provider}.dart"
  - "lib/features/settings/widgets/ai/cloud_projects_section.dart"
  - "lib/features/**/project_{engine,env}_panel.dart"
  - "lib/features/ai_assistant/services/cloud_key_scrubber.dart"
---

# Motori cloud

- La chiave sta nel `.env` del progetto, la scelta in
  `~/.brainiac/cloud_engines.json`, la spesa in
  `~/.brainiac/cloud_spend.jsonl`.
- `lib/core/services/cloud/`, Dart puro.
- Un progetto può rispondere con un servizio cloud e la chiave API del suo
  `.env` (Anthropic, OpenAI, Gemini, OpenRouter, Meta Muse).
- `CloudBridgeAdapter` sta sotto `OllamaService`: per Anthropic traduce
  `/v1/chat/completions` nella Messages API (cache automatica, ragionamento
  adattivo riassunto, ripiego lato server sui rifiuti); per gli altri quattro
  passa il corpo col Bearer sul percorso del servizio (`openai_cloud.dart`,
  togliendo le chiavi che il servizio rifiuta, `refusedKeys`) e legge la spesa
  dall'`usage` (OpenRouter: il `cost` che dice lui).
- Meta Muse (dal 2026-12-12) solo nei modelli Standard: i `-contributor`
  (sconto pagato coi contenuti, che addestrano Meta) il ponte non li manda mai
  (`refusesModel`); chiave in `META_MODEL_API_KEY`, non nel generico
  `MODEL_API_KEY` dei documenti.
- Listino in `cloud_prices.dart` (fonti e date nel codice; Gemini ha prezzi di
  lancio con scadenza), registro della spesa in `cloud_spend_ledger.dart`.
- La scelta sta in `~/.brainiac`, mai in `.brainiac/` (lì scrivono gli
  agenti).
- Il client lo sceglie `projectLlmClientProvider`: va al cloud solo il lavoro
  della persona, automazioni e MCP restano locali (`TaskOrigin`); un guasto
  passa al motore locale e avvisa, mai il contrario; al tetto mensile la
  chiamata non parte e la chat chiede (card del tetto; avviso all'80 % una
  volta al mese).
- Pannelli del progetto «Motore AI» (`project_engine_panel.dart`, «Ho capito»
  obbligatorio; la chiave si incolla anche lì e «Salva» la scrive nel `.env`,
  mai in un `.env` tracciato da git) e «Variabili d'ambiente»
  (`project_env_panel.dart`).
- Gli agenti leggono e scrivono i `.env` (scelta dell'utente, 2026-11-21), ma
  le cinque chiavi cloud arrivano al modello oscurate
  (`cloud_key_scrubber.dart`).
- Prova dal vivo, solo con l'ok della persona (spende credito): `CLOUD_LIVE=1
  CLOUD_LIVE_PROJECT=<progetto> [CLOUD_LIVE_SERVICE=openai|gemini|openrouter]
  flutter test test/live/cloud_engine_live_check_test.dart`.
- Design: `docs/superpowers/specs/2026-11-20-cloud-engine-keys-design.md`.
