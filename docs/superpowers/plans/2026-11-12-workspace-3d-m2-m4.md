# Workspace V.3D — M2 (modifica a mano) + M4 (import .glb) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** la persona arreda la stanza a mano (seleziona, sposta, ruota, scala,
colora, toglie, annulla, aggiunge dal Catalogo) e importa modelli `.glb` che
R1 disegna davvero.

**Architecture:** tutto passa dalle operazioni della scena già esistenti
(`SceneOp` → `validateOps` → `WorkspaceStore`): la UI non scrive mai lo stato
a mano. Il raggio di selezione e la geometria di modifica sono Dart puro. Un
`.glb` diventa un `GlbModel` (triangoli + colori) letto da un lettore in Dart
puro con limiti stretti; il file si salva per impronta sha256 nella libreria
`~/.brainiac/workspace3d/assets/` dall'unico scrittore.

**Tech Stack:** Flutter 3.44, Riverpod, `file_picker` (già in pubspec),
`crypto` (già in pubspec). Nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`
(Tappe M2, M4; «Asset, in ordine di rischio» punto 2).

## Global Constraints
- Nessuna dipendenza nuova, nessun file locked toccato.
- Griglia 0,25 m; rotazione a passi di 15°; scala 0,05–4 (validatore).
- `.glb` ≤ 32 MB, ≤ 20 000 triangoli per modello, ≤ 60 000 in tutta la
  stanza, niente `uri` (buffer e immagini), `extensionsRequired` vuoto, solo
  triangoli (mode 4), niente accessor sparse.
- Ogni messaggio in italiano; nessun colore da solo (testo accanto).
- Il bersaglio dei colori resta il token HudTheme (`Finish`); un modello senza
  `Finish` usa i colori del file.

## Review Focus
1. Un `.glb` ostile (offset fuori dal buffer, stride assurdi, indici oltre i
   vertici, nodi ciclici, numeri non finiti) → errore in italiano, mai crash
   né lettura fuori dai limiti.
2. Un file della libreria cambiato sul disco (impronta diversa dal nome) →
   rifiutato al caricamento, avviso.
3. Molti piccoli spostamenti → lo strato della persona non arriva mai al
   tetto di `kMaxLayerOps` (compattazione), e Annulla resta coerente.
4. Trascinare un oggetto dove non può stare → torna dov'era, con il perché.
5. Selezione e modifica da tastiera sole (Orca): l'«Elenco» raggiunge ogni
   oggetto senza mouse.

---

### Task 1: geometria di modifica (Dart puro)
**Files:** Create `lib/features/workspace3d/scene/editing.dart`, test
`test/features/workspace3d/scene/editing_test.dart`.
- `kGridStep = 0.25`, `kRotStep = pi/12`; `double snap(double v)`.
- `Placement movedBy(Placement p, {double dx=0, dy=0, dz=0, dRot=0, double scaleBy=1})`
  — posizione sulla griglia, rotazione sul passo, scala arrotondata a 0,05.
- `String freshId(String base, Iterable<String> taken)` → `cubo`, `cubo-2`…
- `Placement? freeSpot(WorkspaceState s, SceneEntity e, {tileTypes, assets})`
  — prova la griglia a spirale dal davanti della stanza e restituisce la
  prima posizione dove `validateOps` non ha problemi.
- `List<SceneOp> compactOps(List<SceneOp> ops, {int keepTail = 200})` — nella
  parte vecchia toglie un `SetComponent` quando un altro dello stesso id e
  tipo arriva dopo; la coda resta intatta per Annulla.
Tests: snap; movedBy arrotonda; freshId salta i presi; freeSpot non si
compenetra e resta fuori dal Core; compactOps dà la stessa `resolve()` e
accorcia.

### Task 2: raggio e selezione (Dart puro)
**Files:** Modify `render/room_camera.dart` (+ `Ray rayAt(x, y, w, h)`),
create `render/picking.dart`, test `render/picking_test.dart`.
- `typedef Ray = ({Vec3 origin, Vec3 dir})`; `rayAt` inverso esatto di
  `project`.
- `double? hitAabb(Ray, Aabb)` (slab), `String? pickEntity(Ray, Iterable<SceneEntity>, Aabb? Function(SceneEntity))`
  — il più vicino; `Vec3? hitPlaneY(Ray, double y)`.
Tests: il centro proiettato di un oggetto lo seleziona; il più vicino vince;
il vuoto dà null; rayAt∘project ≈ identità.

### Task 3: controller — Annulla, compattazione, eventi
**Files:** Modify `providers/workspace_scene_provider.dart`, test.
- `Future<List<SceneIssue>> undo()`; compattazione quando lo strato supera
  1000 operazioni; `canUndo` nella view.
Tests: undo dopo add rimuove; undo vuoto non scrive; compattazione oltre
soglia.

### Task 4: modifica nella stanza (UI)
**Files:** Modify `screens/workspace3d_screen.dart`; create
`widgets/edit_bar.dart`, `widgets/catalog_sheet.dart`,
`widgets/entity_list_panel.dart`, `render/selection_painter.dart`.
- Tocco = selezione (raggio); contorno della scatola in accento.
- Barra: ← → avanti indietro su giù, ruota ±15°, scala ±, colore (ciclo dei
  token), elimina, Annulla; tasti: Maiusc+frecce, PagSu/PagGiù, R/Maiusc+R,
  Canc, Ctrl+Z, Esc toglie la selezione.
- Trascinare l'oggetto scelto lo sposta sul pavimento (anteprima, una sola
  modifica al rilascio; rifiutata = torna, con il perché annunciato).
- «Catalogo»: le cinque forme, i pannelli dei widget, «Importa modello».
- «Elenco»: ogni oggetto, con nome e tipo; scegliere = selezionare.
Tests: widget test per selezione da Elenco, spostamento da tastiera, Annulla,
Catalogo aggiunge un cubo.

### Task 5: lettore `.glb` (Dart puro)
**Files:** Create `lib/features/workspace3d/assets/glb_reader.dart`, test con
`.glb` costruiti nel test.
- `GlbModel readGlb(Uint8List bytes)`; `GlbModel{List<MeshPart> parts, Vec3 min, Vec3 max, int triangles}`;
  `MeshPart{Float32List positions, Uint32List indices, Color4 color}`.
- Errori `AssetFormatException` in italiano per ogni limite del Global
  Constraints e per ogni accesso fuori dal buffer.
Tests: cubo valido (24 vertici, 12 triangoli, bounds); ogni rifiuto.

### Task 6: libreria degli asset (store + manifest)
**Files:** Create `assets/asset_library.dart` (`AssetInfo` + codec), modify
`data/workspace_store.dart` (`importAsset`, `loadAssets`, `readModel`).
- File `assets/<sha>.glb`, `assets/manifest.json`; impronta ricontrollata a
  ogni lettura; symlink rifiutati come il resto.
Tests: import scrive una volta sola; impronta sbagliata rifiutata; manifest
rovinato → `.bad` e avviso.

### Task 7: validatore e disegno dei modelli
**Files:** Modify `scene/validator.dart` (`assets:`; `kCanvasCaps.meshes =
true`; budget triangoli), `render/shape_mesh.dart` (`meshTris`),
`render/scene_painter.dart` (modelli), controller (carica i modelli usati,
`importModel(bytes, name)` che aggiunge l'oggetto adattato a 2 m).
Tests: aabb del modello dai bounds; asset ignoto rifiutato; budget triangoli;
pixel test di un modello colorato; import end-to-end con store finto.

### Task 8: gate, review, documenti
`dart format lib test && flutter analyze && flutter test`; review
indipendente; spec (M2 parziale/M4 ✅), `.claude/CLAUDE.md`, memoria.
