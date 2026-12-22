---
paths:
  - "lib/core/heretic/**"
  - "lib/features/settings/**/heretic*"
  - "lib/features/settings/widgets/ai/heretic/**"
---

# Heretic

Toglie i rifiuti a un modello safetensors senza addestrarlo. Card nel gruppo
«OFFICINA DEI MODELLI» della scheda Motore. Codice in `lib/core/heretic/`,
Dart puro; controller
`features/settings/providers/heretic_controller.dart`.

## Da non rompere

- È **AGPL-3.0** e archiviato dall'autore (2026-11-28): mai il suo codice
  nell'app. Si lancia come programma, `heretic-llm==2.1.0` nel venv
  `~/ai/heretic/.venv`, con stdin chiuso.
- Con `checkpoint_action = "continue"` Heretic legge le impostazioni dal
  journal Optuna, **non** dal file di configurazione. Per scegliere la prova
  da salvare si aggiunge al journal l'attributo `settings` con `trial_index`
  (`hereticSettingsOp`), poi lo si rimette a null.

## Sistemi

- Solo Linux: la card sta nella pagina Motore di Linux, il venv nasce dal
  `python3` di sistema e il processo si riconosce da `/proc/<pid>/cmdline`.

## Prove

- `test/core/heretic/`. Dal vivo: `HERETIC_LIVE=1 flutter test
  test/live/heretic_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-12-05-heretic-design.md`. Una copia
  d'archivio del programma è nei file del progetto dell'utente
  (`heretic-archivio/`), non nel repository.
