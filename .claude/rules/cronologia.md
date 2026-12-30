---
paths:
  - "lib/core/git_history/**"
  - "lib/features/dashboard/history/**"
  - "lib/features/ai_assistant/services/time_travel_guard.dart"
---

# Cronologia del progetto

La card GIT e la pagina ⤢ (`ProjectHistoryScreen`): log coi rami, diff, rami,
riserve, «Prova questa versione». Codice in `lib/core/git_history/`, Dart
puro; UI in `features/dashboard/history/`.

## Da non rompere

- Con «Prova questa versione» attiva **nessun agente scrive** nel progetto:
  lo stato è in `.git/brainiac/time_travel.json` e il blocco in
  `time_travel_guard.dart`, dentro `AgentToolExecutor`.
- Gli stash dell'app hanno messaggio `brainiac:` e si toccano solo per sha,
  mai per posizione: quelli della persona non si confondono.
- Aggiornare è solo fast-forward; pubblicare, su GitHub, GitLab o un altro
  server, chiede la stessa conferma dello strumento dell'agente. Un «Sincronizza» unico è stato tolto apposta.
- «Salva versione» salva sempre prima sul computer; pubblicare è un secondo
  passo che mostra che cosa parte, dove e chi lo vede, e chiede ogni volta.
- Un file che `.gitignore` copre resta fuori anche se git lo segue (utente,
  2026-12-27); esce da git solo se la persona lo chiede, perché altrove
  l'aggiornamento lo cancella. I segreti non si spuntano e non si mostrano.
- L'AI qui è in sola lettura (`ModelUse.historyExplainer`).
- Ogni git passa da SafeGit (`github.md`).

## Da sapere

- I rami di riserva dell'app sono `riserva/*` e `prova/*`.
- Diff affiancato o unico: `diff_model.dart`, `diff_rows.dart`; rami del log
  in `lanes.dart`.
- Scelta dei file in `save_selection.dart` (Dart puro), finestra in
  `history/widgets/save_version/`.

## Sistemi

- Vale ciò che vale per SafeGit: protezioni piene su Linux e macOS, modalità
  semplice su Windows.

## Prove

- `test/core/git_history/` e `test/features/dashboard/history/`. PNG:
  `HISTORY_PNG=<cartella> flutter test
  test/features/dashboard/history/` (`history_png`, `save_version_png`).
- Dal vivo: `test/live/history_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-11-10-project-history-design.md`.
- `docs/superpowers/specs/2026-12-27-save-version-design.md`.
