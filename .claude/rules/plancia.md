---
paths:
  - "lib/features/dashboard/{board,machine}/**"
  - "lib/features/dashboard/widgets/machine/**"
  - "lib/features/dashboard/screens/*_detail_screen.dart"
  - "lib/features/dashboard/dashboard_screen.dart"
---

# Plancia a widget

- `features/dashboard/board/`.
- Modello e impaccamento puri (`board_layout.dart`, `board_packing.dart`: una
  sola disposizione pensata per 4 corsie, sotto le 4 l'ultimo widget della
  riga riempie il buco), `BoardController` (prefs `dashboard_board_v2`, migra
  da `dashboard_sections_v1` senza cancellarla), registro dei tipi
  (`tile_registry.dart`: un widget nuovo = un `TileType` + il suo posto in
  `kDesignedBoard`, che arriva da solo anche sulle plance già salvate grazie a
  `known`), griglia e modifica (`board_grid.dart`, `board_edit.dart`,
  Ctrl+Shift+P), widget in `board/tiles/`.
- Dati delle schede pigri, in cache e in coda uno per volta
  (`projectSizeProvider` con `du`, `projectGitFactsProvider` con un `git
  status`): «Rileggi» li ripulisce, la ripresa rilegge solo l'elenco.
- PNG su richiesta: `DASHBOARD_PNG=<cartella> flutter test
  test/features/dashboard/dashboard_png_test.dart`.
- Design: `docs/superpowers/specs/2026-10-26-dashboard-board-design.md`.

## Pagine della macchina

- Processore · Memoria · Scheda grafica · Disco,
  `features/dashboard/screens/*_detail_screen.dart`.
- Sonde in sola lettura e istantanee in `features/dashboard/machine/` (Dart
  puro, `MachinePart` è l'asse: una funzione nuova è uno switch in più, non
  una quinta copia), widget in `widgets/machine/`.
- L'esperto di sicurezza per parte è `ModelUse.machineExpert` (Strumenti
  rapidi) e passa dall'`InferenceGate`; «Fai indagare un agente» va alla coda
  in plan mode.
- Senza root: VRAM solo dei processi dell'utente, niente SMART.
- Design: `docs/superpowers/specs/2026-10-22-machine-pages-design.md`.
