---
paths:
  - "lib/core/heretic/**"
  - "lib/features/settings/**/heretic*"
  - "lib/features/settings/widgets/ai/heretic/**"
---

# Heretic

- Dal 2026-12-05, `lib/core/heretic/` Dart puro, controller
  `features/settings/providers/heretic_controller.dart`, card nel gruppo
  «OFFICINA DEI MODELLI» della scheda Motore.
- Toglie i rifiuti a un modello safetensors senza addestrarlo.
- Archiviato dall'autore il 2026-11-28 e AGPL-3.0: mai il suo codice nell'app,
  solo `heretic-llm==2.1.0` in `~/ai/heretic/.venv` lanciato come programma,
  stdin chiuso.
- Copia d'archivio nei file del progetto (`heretic-archivio/`).
- Con `checkpoint_action = "continue"` Heretic prende le impostazioni dal
  journal Optuna, non dal file: la prova da salvare si sceglie aggiungendo al
  journal l'attributo `settings` con `trial_index` (`hereticSettingsOp`), poi
  lo si rimette a null.
- Dal vivo: `HERETIC_LIVE=1 flutter test
  test/live/heretic_live_check_test.dart`.
- Design: `docs/superpowers/specs/2026-12-05-heretic-design.md`.
