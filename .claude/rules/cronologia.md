---
paths:
  - "lib/core/git_history/**"
  - "lib/features/dashboard/history/**"
  - "lib/features/ai_assistant/services/time_travel_guard.dart"
---

# Cronologia del progetto

- `lib/core/git_history/` Dart puro, UI in `features/dashboard/history/`.
- Card GIT compatta e `ProjectHistoryScreen` (⤢), log coi rami, diff
  affiancato/unico, rami e riserve (`riserva/*`, `prova/*`).
- «Prova questa versione» scrive lo stato in `.git/brainiac/time_travel.json`
  e finché c'è nessun agente scrive nel progetto (`time_travel_guard.dart`,
  dentro `AgentToolExecutor`); gli stash dell'app hanno messaggio `brainiac:`
  e si toccano solo per sha.
- «Sincronizza» non c'è più: salva, pubblica (conferma come lo strumento
  GitHub) e aggiorna solo fast-forward.
- AI in sola lettura (`ModelUse.historyExplainer`).
- PNG: `HISTORY_PNG=<cartella> flutter test
  test/features/dashboard/history/history_png_test.dart`.
- Design: `docs/superpowers/specs/2026-11-10-project-history-design.md`.
