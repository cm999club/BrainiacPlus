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

- **Una disposizione sola**, pensata per 4 corsie: lì ogni widget sta dove la
  persona lo mette (`BoardTile.rect`, 48 colonne × righe da 20 px); sotto le 4
  gli stessi widget in ordine, e l'ultimo della riga riempie il buco. Non
  aggiungere disposizioni per larghezza.
- La plancia salvata è della persona: `BoardController` (prefs
  `dashboard_board_v2`) migra da `dashboard_sections_v1` senza cancellarla.
  Senza `rect` è quella di `packBoard`, al pixel: un gesto li scrive, mai
  l'apertura.
- Un gesto si calcola dalla plancia di quando è cominciato (`BoardCanvas`), e
  si scrive con `arranged`, che tiene il widget del Core quando vola sopra la
  finestra.
- **I pannelli propri sono quelli dei progetti** (`custom_panels/`): sulla
  plancia un widget `custom` con `{panel, root}` nella config. Niente secondo
  sistema. Chi offre i *tipi* di widget usa `widgetTypesOf`, senza `custom`.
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

- Modello puro: `board_layout.dart`, `board_packing.dart`, `board_canvas.dart`
  (posti liberi), `board_shown.dart` (col Core sopra la finestra). Griglia e
  gesti: `board_grid.dart`, `board_handles.dart`; modifica (Ctrl+Shift+P):
  `board_edit.dart`; galleria e «Crea pannello»: `board_gallery.dart`.
- Pagine della macchina: sonde e istantanee in `machine/` (Dart puro), widget
  in `widgets/machine/`.
- L'esperto di sicurezza per parte è `ModelUse.machineExpert` (Strumenti
  rapidi) e passa dall'`InferenceGate`; «Fai indagare un agente» va alla coda
  in plan mode.

## Sistemi

- **Linux**: tutto, da `/proc` e `/sys`.
- **macOS**: letture di `macos_metrics.dart`, provate dopo i riscontri di un
  Mac M1.
- Plancia, gesti e pannelli sono solo Flutter, uguali ovunque; la cartella dei
  pannelli è `~/BrainiacPlus/plancia` (`appHomeDir`, prova in `test/windows/`).
- **Windows**: `windows_metrics.dart`, senza scheda grafica.
- Su macOS e Windows le sonde dei processi e del kernel restano «non letto».
  La pagina Disco ha i suoi comandi per sistema in `storage_controller.dart`.

## Prove

- `test/features/dashboard/`. PNG: `DASHBOARD_PNG=<cartella> flutter test
  test/features/dashboard/dashboard_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-12-27-dashboard-canvas-design.md`,
  `2026-10-26-dashboard-board-design.md`,
  `2026-10-22-machine-pages-design.md`.
