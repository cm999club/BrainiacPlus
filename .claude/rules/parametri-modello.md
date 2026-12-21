---
paths:
  - "lib/core/model_params/**"
  - "lib/features/settings/widgets/ai/model_params/**"
  - "lib/features/settings/providers/*param*.dart"
---

# Parametri del modello

- `lib/core/model_params/`, Dart puro; UI in
  `features/settings/widgets/ai/model_params/`.
- Cinque profili per uso (Chat · Agente · Sfondo e team · Ricerca · Strumenti
  rapidi) in `ExtendedAppSettings.modelProfiles`.
- `ModelProfiles.defaults` (`model_profile.dart`) è l'**unica** tabella dei
  numeri: lo fissano `defaults_parity_test.dart` e la guardia
  `no_hardcoded_params_test.dart` (niente `temperature:`/`maxTokens:` numerici
  altrove).
- Ogni chiamata legge i suoi parametri **a ogni chiamata**
  (`ModelParamsSource`, mai dentro il client: uno slider non ricostruisce un
  runner); strumenti e mappa del codice si leggono alla costruzione del
  runner.
- Il corpo per motore viene da una tabella (`backend_caps.dart`, una riga per
  parametro × quattro dialetti) applicata **per tentativo** da
  `request_mapper.dart`; un 400 si legge prima di dare la colpa
  (`rejection.dart`: un overflow di contesto non è un parametro rifiutato).
- Motore nuovo = una colonna + il suo test; parametro nuovo = una riga.
- Mappa nel contesto e `code_map` sono **accesi** in Agente e Sfondo per
  scelta dell'utente (2026-10-20), contro la misura di F7 §15.9: i numeri
  stanno accanto agli interruttori.
- «Prova sul motore» (`param_probe.dart`) rilegge i parametri da `/slots` di
  Qwen.
- Controllo dal vivo, a GPU libera: `MODEL_PARAMS_LIVE=1 flutter test
  test/live/model_params_live_check_test.dart`.
- Design e «Esito» (cosa fa davvero ogni motore, DS4 ancora da verificare):
  `docs/superpowers/specs/2026-10-20-model-params-design.md`.
