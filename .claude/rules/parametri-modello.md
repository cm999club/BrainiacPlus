---
paths:
  - "lib/core/model_params/**"
  - "lib/features/settings/widgets/ai/model_params/**"
  - "lib/features/settings/providers/*param*.dart"
---

# Parametri del modello

Temperatura, token e gli altri parametri, in cinque profili per uso: Chat ·
Agente · Sfondo e team · Ricerca · Strumenti rapidi
(`ExtendedAppSettings.modelProfiles`). Codice in `lib/core/model_params/`,
Dart puro; UI in `features/settings/widgets/ai/model_params/`.

## Da non rompere

- `ModelProfiles.defaults` (`model_profile.dart`) è l'**unica** tabella dei
  numeri: niente `temperature:` o `maxTokens:` numerici altrove. Lo guardano
  `defaults_parity_test.dart` e `no_hardcoded_params_test.dart`.
- I parametri si leggono **a ogni chiamata** (`ModelParamsSource`), mai dentro
  il client: muovere uno slider non deve ricostruire un runner. Strumenti e
  mappa del codice, invece, si leggono quando il runner si costruisce.
- Un 400 si legge prima di dare la colpa a un parametro (`rejection.dart`): un
  contesto troppo lungo non è un parametro rifiutato.
- Mappa nel contesto e `code_map` sono **accesi** in Agente e Sfondo per
  scelta dell'utente (2026-10-20), contro la misura di F7 §15.9. I numeri
  stanno accanto agli interruttori: non spegnerli «perché la misura dice».

## Per aggiungere

| Cosa | Passi |
|---|---|
| Un motore | una colonna in `backend_caps.dart` + il suo test |
| Un parametro | una riga in `backend_caps.dart` (quattro dialetti) |
| Un uso | un valore di `ModelUse` legato a un profilo |

- La tabella si applica **per tentativo** in `request_mapper.dart`: anche la
  riserva riceve il corpo del suo dialetto.

## Prove

- «Prova sul motore» (`param_probe.dart`) rilegge i parametri da `/slots` di
  Qwen.
- Dal vivo, a GPU libera: `MODEL_PARAMS_LIVE=1 flutter test
  test/live/model_params_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-10-20-model-params-design.md`: l'«Esito» dice
  cosa fa davvero ogni motore (DS4 ancora da verificare).
