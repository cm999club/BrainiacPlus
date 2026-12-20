# Piano: schede di progetto, dialog comuni, hub del brand

Spec: `docs/superpowers/specs/2026-11-15-project-tabs-brand-hub-design.md`.
Regola: test prima del codice, un compito per commit, gate verdi prima di dire
«fatto». Niente push, niente merge.

## Compiti

1. **Test: «Chiudi» su una scheda fluttuante.** Test di `FloatingPanel` con
   `onClose` (tasto «Chiudi» presente, chiama `onClose` dopo `canClose`).
   Poi `feat(dashboard): close a floating project panel`: la pagina passa
   `onClose` che toglie l'id da `_floating` e dal layout.
2. **Test: elenco «Schede aperte» nel menu «⋯».** Funzione pura
   `openPanelRows(floating, specs)` testata; widget della voce; commit
   `feat(dashboard): list open panels in the project menu`.
3. **Test: chiusura da menu con guardia.** Scheda con bozza → «Scartare le
   modifiche?» prima di chiudere. Commit `feat(dashboard): ask before closing
   a panel with unsaved edits`.
4. **Striscia nella sidebar.** Commit `feat(dashboard): open panels strip`.
   Dipende dalla risposta alla domanda 2 della spec (§ 6).
5. **Guscio dialog condiviso.** Spostare `RoomDialog` in
   `lib/core/widgets/dialogs/`, lasciare alias in `room_dialog.dart`. Guardia
   `shared_dialog_guard_test.dart`. Commit `refactor(ui): share the room dialog shell`.
6. **Migrazione dialog progetto** al guscio, uno per commit.
7. **Hub del brand, modello.** `identity.json` con `fonts`, varianti logo,
   grafiche. Test del modello Dart puro prima di qualsiasi UI.
8. **Hub del brand, UI** (pagina/pannello, `GlassCard`, `AppIcons`).
9. **Sito locale.** Ricetta in `lib/core/project_recipes/`, scelta contenuti
   dalla risposta alla domanda 3.
10. **Gate e foto.** `dart format lib test && flutter analyze && flutter test`;
    PNG a 1440×900 e 1000×700 con `DASHBOARD_PNG=<cartella> flutter test
    test/features/dashboard/dashboard_png_test.dart`, poi aprirle e verificarle.

## Stato

- Fatti: inventario, spec, piano; compito 1 (chiusura scheda, model + widget test) e compito 2 in parte (voce «Schede chiuse»).
- In attesa: font «altro» (spec § 6); ok per clonare NullMotion e installare le sue dipendenze npm (compito b). Compiti 4, 9 e 7–8 restano.
