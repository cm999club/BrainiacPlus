---
paths:
  - "lib/features/workspace3d/**"
  - "lib/features/ai_assistant/services/room_tool.dart"
---

# Workspace V.3D

- `lib/features/workspace3d/`, flag `kWorkspace3dEnabled`, riga «Workspace
  V.3D» nel menu.
- Plancia alternativa, una stanza 3D col Core al centro.
- La stanza è **dati**: `scene/` Dart puro (componenti sealed, strati base →
  agente → persona, `resolve`, un validatore unico, codec con
  `schemaVersion`), `data/workspace_store.dart` unico scrittore di
  `~/.brainiac/workspace3d/` (temp + rename, file rovinati in `*.bad-<ms>`,
  schema più nuovo o symlink = sola lettura); `ExecutionPolicy` vieta ogni
  scrittura in `.brainiac/workspace3d`.
- Disegno R1 su Canvas (`render/`: camera e proiezione proprie,
  `drawVertices`, oggetti divisi sotto/sopra il Core per profondità, niente
  z-buffer → il validatore vieta le compenetrazioni).
- Modifica a mano: `scene/editing.dart` (griglia, posto libero,
  compattazione), `render/picking.dart` (raggio), barra e pannelli in
  `widgets/`; ogni modifica passa da `WorkspaceSceneController`.
- Modelli `.glb`: lettore in Dart puro
  `lib/features/workspace3d/assets/glb_reader.dart` (confine di sicurezza:
  file dell'utente non fidati), libreria
  `~/.brainiac/workspace3d/assets/<sha256>.glb`.

## Ufficio

- `office/`, componente `Workstation`.
- I sottoagenti siedono in stanza col corpo scelto dalla persona (`BodySpec`,
  solo op della persona: l'agente non tocca mai una postazione); la presenza è
  **derivata** dalla coda (`derivePresence`, mai salvata, al massimo un
  `working`).
- La Scheda affida un compito con `AgentRef`
  (`ai_assistant/models/agent_ref.dart`): `TeamOrchestrator` rilegge l'agente
  a ogni avvio, ripresa e segmento dell'autopilota e **fallisce chiuso**
  (`AgentUnavailable`, `AgentWidened` se il mandato si è allargato rispetto a
  `BackgroundTask.agentMandate`), mai col perimetro intero.
- Guardia import: `test/features/workspace3d/office_guards_test.dart`.
- Rinomina: `agentRenamesProvider` (area AI, solo memoria) → la stanza offre
  «Sposta la postazione» (op della persona).
- Valori vivi sui mobili: `live/live_readings.dart` (a secchi del 5 %, si
  ridisegna solo al cambio di livello).
- Voce: `office/office_voice.dart` legge e apre soltanto; la dettatura riempie
  i campi della Scheda, inviare resta un clic.
- Creazioni della persona: «Il mio catalogo» è `catalog.json` dello store
  (schema suo, voci scartate → copia `.bad-<ms>` prima di riscriverlo); parole
  dello stato della stanza in `guide/room_guide.dart` (una tabella).
- Design: `docs/superpowers/specs/2026-11-12-workspace-office-design.md`.

## Aspetto

- Dal 2026-12-08, `render/room_look.dart` Dart puro, menu con la tavolozza in
  testata.
- Quattro temi (`kRoomLooks`: Plancia = la stanza di prima, uguale al byte;
  Neon cosmico, Notte, Studio) con cielo (`room_backdrop.dart`), luce, foschia
  e ombre di contatto; la scelta sta nelle preferenze (`workspace3d_look_v1`),
  non nel file della stanza.
- Il lettore `.glb` legge `alphaMode`, luce propria, «unlit» e `COLOR_0`.

## Stanze

- Dal 2026-12-08, `data/rooms_index.dart`, `providers/rooms_provider.dart`,
  menu con la casa in testata.
- La persona ne ha più d'una, al massimo 24; l'elenco è `rooms.json`, la
  principale (`main`) tiene i file di prima e le altre stanno in `rooms/<id>/`
  (`WorkspaceStore.forRoom`), con modelli, sfondi e «Il mio catalogo» in
  comune.
- Ognuna ha il suo aspetto (quello di prima in `workspace3d_look_v1` vale solo
  per la principale mai toccata) e il suo sfondo, un'immagine PNG, JPEG o WebP
  in `backgrounds/<sha256>.<est>`.
- «Stanza di un progetto…» le dà il nome del progetto e apre l'anteprima di
  «Disponi l'ufficio».
- Togliere una stanza la toglie dall'elenco: i file restano.

## Avatar

- `BodySpec.avatar`, «Avatar 3D…» nella barra della postazione.
- Un `.glb` della libreria al posto del corpo, in piedi dietro la scrivania
  (`avatarTris`, che raddrizza un modello esportato con z in alto); un modello
  senza colori suoi prende il colore del corpo.

## Modelli (dal 2026-12-08 sera)

- Il lettore porta fuori coordinate e immagini della texture del colore base
  (`readGlbRaw`), lo store le decodifica con `dart:ui`
  (`lib/features/workspace3d/assets/texture_decode.dart`, dato allo store dal
  provider: lo store resta Dart puro) e `finishModel`
  (`lib/features/workspace3d/assets/model_finish.dart`) stende il colore sui
  vertici; un file fino a 300 000 triangoli si legge e si semplifica da solo
  ai 20 000 che la stanza disegna (fusione dei vertici vicini).

## Tutte le stanze

- `widgets/rooms_overview.dart`, voce in cima ai comandi del menu con la casa.
- Una card per stanza disegnata coi pittori veri (`RoomMiniView`), un clic ci
  entra, Esc chiude; le stanze non aperte si leggono soltanto
  (`roomPreviewProvider`).

## Pannelli alle pareti

- Dal 2026-12-09, `scene/wall_panels.dart` Dart puro,
  `widgets/wall_panels_layer.dart`.
- Un `WallPanel` è un widget della plancia (`tileRegistryProvider`, tutti
  salvo il Core) appeso a una parete; quale lo dice la rotazione
  (`wallOfRot`), `hugWall` lo tiene lì.
- Non ha un solido: lo strato dei pannelli lo stende come widget fra il guscio
  e gli oggetti (`quadTransform`), vivo e solo da guardare.
- Entra dalla scheda Forme del Catalogo; frecce = lungo la parete e su/giù,
  «Ruota» = parete accanto.

## Strumento dell'agente

- Dal 2026-12-09, M3; `agent/` Dart puro,
  `providers/room_agent_provider.dart`, `widgets/room_proposals.dart`.
- La chat ha lo strumento `workspace3d` (`ToolType.room`; azioni `describe` e
  `propose`).
- L'agente non scrive mai la stanza: una proposta è un file fermo in
  `proposals/<id>.json` della stanza (al più 5 in attesa, 24 modifiche l'una,
  passate dallo stesso validatore con `fromAgent`), e solo la persona la
  accetta dal pulsante «Proposte» in testata.
- Accettata, diventa uno strato dell'agente sotto quello della persona, che si
  spegne o si toglie da «Contributi dell'agente».
- L'agente cambia solo gli oggetti dei suoi strati, mai quelli della persona
  né le postazioni.
- L'area AI non importa la stanza: vede solo `RoomDesk`
  (`ai_assistant/services/room_tool.dart`), che `roomDeskSyncProvider` (tenuto
  vivo dalla dashboard) riempie. Da provare dal vivo con Qwen.
- `flutter_scene` (R2) chiede Flutter ≥ 3.47.1 (c'è, dalla 3.50) e resta da
  decidere con l'utente: dipendenza nuova e flag del runner.
- PNG: `WORKSPACE3D_PNG=<cartella> flutter test
  test/features/workspace3d/workspace3d_png_test.dart`.
- Design: `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`.
