---
paths:
  - "lib/features/workspace3d/**"
  - "lib/features/ai_assistant/services/room_tool.dart"
---

# Workspace V.3D

Una plancia alternativa: stanze 3D col Core al centro, l'ufficio dei
sottoagenti, i widget appesi alle pareti. Com'è fatto il codice, file per
file: `lib/features/workspace3d/README.md`. Acceso da `kWorkspace3dEnabled`.

## Da non rompere

- **La stanza è dati** (`scene/`, Dart puro): componenti sealed, strati
  base → agente → persona, un validatore unico, codec con `schemaVersion`.
- **Uno scrittore solo**: `data/workspace_store.dart` per
  `~/.brainiac/workspace3d/` (temporaneo + rinomina; file rovinati in
  `*.bad-<ms>`; schema più nuovo o symlink = sola lettura). `ExecutionPolicy`
  vieta agli agenti ogni scrittura in `.brainiac/workspace3d`.
- Ogni modifica passa da `WorkspaceSceneController`.
- **L'agente propone, la persona accetta.** Non tocca mai gli oggetti della
  persona né una postazione.
- Il disegno non ha z-buffer: gli oggetti si dividono sotto e sopra il Core
  per profondità, quindi il validatore **vieta le compenetrazioni**.
- `glb_reader.dart` è un confine di sicurezza: legge file non fidati.
- Il tema «Plancia» resta uguale al byte alla stanza di prima.
- L'area AI non importa la stanza: vede solo `RoomDesk`
  (`ai_assistant/services/room_tool.dart`), riempito da
  `roomDeskSyncProvider`, che la dashboard tiene vivo.

## Stanza e modifica

- Disegno su Canvas in `render/`: camera e proiezione proprie, `drawVertices`;
  raggio in `picking.dart`. Griglia, posto libero e compattazione in
  `scene/editing.dart`; barra e pannelli in `widgets/`.
- Valori vivi sui mobili: `live/live_readings.dart`, a secchi del 5 %, si
  ridisegna solo al cambio di livello.
- «Il mio catalogo» è `catalog.json` dello store (schema suo; le voci scartate
  si copiano in `.bad-<ms>` prima di riscriverlo). Le parole dello stato della
  stanza stanno in una tabella sola, `guide/room_guide.dart`.

## Ufficio (`office/`, componente `Workstation`)

- Il corpo di un sottoagente (`BodySpec`) lo sceglie la persona. `avatar` mette
  al suo posto un `.glb`, in piedi dietro la scrivania (`avatarTris`); un
  modello senza colori prende quello del corpo.
- La presenza è **derivata** dalla coda (`derivePresence`): mai salvata, al
  massimo un `working`.
- La Scheda affida un compito con `AgentRef`
  (`ai_assistant/models/agent_ref.dart`). `TeamOrchestrator` rilegge
  l'agente a ogni avvio, ripresa e segmento dell'autopilota e **fallisce
  chiuso** (`AgentUnavailable`, `AgentWidened` se il mandato si è allargato
  rispetto a `BackgroundTask.agentMandate`), mai col perimetro intero.
- Rinomina: `agentRenamesProvider` (solo memoria) fa offrire «Sposta la
  postazione».
- La voce (`office_voice.dart`) legge e apre soltanto; la dettatura riempie i
  campi, inviare resta un clic.

## Stanze e aspetto

- Al massimo 24 stanze (`data/rooms_index.dart`,
  `providers/rooms_provider.dart`, `rooms.json`). La principale
  (`main`) tiene i file di prima, le altre stanno in `rooms/<id>/`
  (`WorkspaceStore.forRoom`); modelli, sfondi e catalogo sono in comune.
  Togliere una stanza la toglie dall'elenco: i file restano.
- Temi in `render/room_look.dart` (`kRoomLooks`: Plancia, Neon cosmico, Notte,
  Studio), cielo in `room_backdrop.dart`. Ogni stanza ha il suo tema e uno
  sfondo PNG, JPEG o WebP in `backgrounds/<sha256>.<est>`; la preferenza
  `workspace3d_look_v1` vale solo per la principale mai toccata.
- «Stanza di un progetto…» le dà il nome del progetto e apre l'anteprima di
  «Disponi l'ufficio».
- «Tutte le stanze» (`widgets/rooms_overview.dart`) disegna coi pittori veri
  (`RoomMiniView`); le stanze non aperte si leggono soltanto
  (`roomPreviewProvider`).

## Modelli `.glb` (libreria `assets/<sha256>.glb`)

- `readGlbRaw` legge geometria, `alphaMode`, luce propria, «unlit», `COLOR_0`
  e la texture del colore base. Le immagini le decodifica
  `lib/features/workspace3d/assets/texture_decode.dart` con `dart:ui`, dato
  allo store dal provider: lo store resta Dart puro.
- `finishModel` (`lib/features/workspace3d/assets/model_finish.dart`) stende
  il colore sui vertici e porta un file fino a 300 000 triangoli ai 20 000 che
  la stanza disegna.

## Pannelli alle pareti (`scene/wall_panels.dart`)

- Disegnati da `widgets/wall_panels_layer.dart`. Un `WallPanel` è un widget
  della plancia (`tileRegistryProvider`, tutti salvo
  il Core), vivo e solo da guardare. La parete la dice la rotazione
  (`wallOfRot`), `hugWall` lo tiene lì, `quadTransform` lo stende fra il guscio
  e gli oggetti.
- Entra dalla scheda Forme del Catalogo: frecce lungo la parete e su/giù,
  «Ruota» passa alla parete accanto.

## Strumento dell'agente (`agent/`, `ToolType.room`)

- `workspace3d` (`providers/room_agent_provider.dart`) ha `describe` e
  `propose`. Una proposta è un file fermo in
  `proposals/<id>.json`: al più 5 in attesa, 24 modifiche l'una, stesso
  validatore con `fromAgent`.
- Accettata dal pulsante «Proposte» (`widgets/room_proposals.dart`), diventa
  uno strato dell'agente sotto quello della persona, che si spegne o si toglie
  da «Contributi dell'agente».

## Sistemi

- Dart e Canvas, senza rami per sistema. Le PNG di revisione vengono da Skia,
  non sono i pixel dell'app (`flutter-ui.md`).

## Stato

- Da provare dal vivo con Qwen: lo strumento dell'agente.
- `flutter_scene` (R2) ora è possibile (chiede Flutter ≥ 3.47.1), ma è una
  dipendenza nuova con un flag del runner: decide l'utente.

## Prove

- `test/features/workspace3d/` (`office_guards_test.dart` per gli import).
  PNG: `WORKSPACE3D_PNG=<cartella> flutter test
  test/features/workspace3d/workspace3d_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-11-11-workspace-3d-design.md`,
  `2026-11-12-workspace-office-design.md`.
