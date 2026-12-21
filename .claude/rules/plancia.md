---
paths:
  - "lib/features/dashboard/{board,machine}/**"
  - "lib/features/dashboard/widgets/machine/**"
  - "lib/features/dashboard/screens/*_detail_screen.dart"
  - "lib/features/dashboard/dashboard_screen.dart"
---

# Plancia a widget e pagine della macchina

La dashboard fatta di widget spostabili (`features/dashboard/board/`) e le
quattro pagine Processore · Memoria · Scheda grafica · Disco
(`features/dashboard/machine/`, `screens/*_detail_screen.dart`).

## Da non rompere

- **Una disposizione sola**, pensata per 4 corsie; sotto le 4 l'ultimo widget
  della riga riempie il buco. Non aggiungere disposizioni per larghezza.
- La plancia salvata è della persona: `BoardController` (prefs
  `dashboard_board_v2`) migra da `dashboard_sections_v1` senza cancellarla.
- I dati delle schede sono pigri, in cache e **in coda uno per volta**
  (`projectSizeProvider` con `du`, `projectGitFactsProvider` con un `git
  status`). «Rileggi» li ripulisce, la ripresa rilegge solo l'elenco.
- Le sonde della macchina leggono soltanto, senza root: VRAM solo dei processi
  dell'utente, niente SMART. Un dato che manca si dice, non si inventa.

## Per aggiungere

| Cosa | Passi |
|---|---|
| Un widget | un `TileType` in `tile_registry.dart`, il suo file in `board/tiles/`, il suo posto in `kDesignedBoard`: sulle plance già salvate arriva da solo grazie a `known` |
| Una funzione alle pagine della macchina | un caso in più negli switch su `MachinePart`, non una quinta copia di pagina |

## Dove

- Modello e impaccamento puri: `board_layout.dart`, `board_packing.dart`.
  Griglia e modifica (Ctrl+Shift+P): `board_grid.dart`, `board_edit.dart`.
- Pagine della macchina: sonde e istantanee in `machine/` (Dart puro), widget
  in `widgets/machine/`.
- L'esperto di sicurezza per parte è `ModelUse.machineExpert` (Strumenti
  rapidi) e passa dall'`InferenceGate`; «Fai indagare un agente» va alla coda
  in plan mode.

## Sistemi

- **Linux**: tutto, da `/proc` e `/sys`.
- **macOS**: letture di `macos_metrics.dart`, provate dopo i riscontri di un
  Mac M1.
- **Windows**: `windows_metrics.dart`, senza scheda grafica.
- Su macOS e Windows le sonde dei processi e del kernel restano «non letto».
  La pagina Disco ha i suoi comandi per sistema in `storage_controller.dart`.

## Prove

- `test/features/dashboard/`. PNG: `DASHBOARD_PNG=<cartella> flutter test
  test/features/dashboard/dashboard_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-10-26-dashboard-board-design.md`,
  `2026-10-22-machine-pages-design.md`.
