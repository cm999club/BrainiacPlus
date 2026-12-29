# Guida: `lib/features/workspace3d/` — Workspace V.3D

Una plancia alternativa: una stanza 3D col Core al centro, dove la persona
arreda, appende i widget della plancia alle pareti e mette i sottoagenti dei
progetti alle loro postazioni («Ufficio»). Si apre dalla riga «Workspace
V.3D» del menu (rotta `/workspace-3d`, `lib/routes/app_routes.dart`) solo se
`kWorkspace3dEnabled` è acceso.

Le regole che non si deducono dal codice (dove sta su disco, chi può scrivere
cosa, cosa aspetta l'utente) sono in
`.claude/rules/workspace3d.md`. Qui: come è fatto il codice e da dove si entra.

## L'idea in quattro righe

1. **La stanza è dati.** `scene/` è Dart puro: entità fatte di componenti,
   strati (base → agente → persona), un validatore unico. Niente Flutter.
2. **Una sola porta per scrivere.** Ogni modifica, della persona o
   dell'agente, è una `SceneOp` che passa da `WorkspaceSceneController`
   (`providers/workspace_scene_provider.dart`) → `validator.dart` →
   `WorkspaceStore` (`data/workspace_store.dart`), unico scrittore di
   `~/.brainiac/workspace3d/`.
3. **Il disegno è nostro.** Niente motore 3D: camera e proiezione in
   `render/room_camera.dart`, un fotogramma in una passata
   (`render/room_frame.dart`), pittori su `Canvas`. Senza z-buffer, quindi
   il validatore vieta gli oggetti che si compenetrano.
4. **L'ufficio è derivato.** Chi siede dove si salva (componente
   `Workstation`); cosa sta facendo un agente **no**: lo dice la coda dei
   compiti, letta da `office/presence.dart` a ogni cambio.

## Da dove entrare, secondo cosa devi fare

| Vuoi… | Comincia da |
|---|---|
| Aggiungere un tipo di oggetto o un componente | `scene/components.dart`, poi `scene/validator.dart` (budget e regole), `render/shape_mesh.dart` (triangoli), `scene/scene_codec.dart` (schema) |
| Cambiare cosa può fare la persona su un oggetto | `widgets/edit_bar.dart`, `scene/editing.dart`, op in `scene/scene_ops.dart` |
| Cambiare cosa può proporre l'agente | `agent/agent_ops.dart` (la lingua piatta dell'agente) e `providers/room_agent_provider.dart`; lo strumento della chat sta in `lib/features/ai_assistant/services/room_tool.dart` |
| Toccare l'aspetto (cielo, luce, temi) | `render/room_look.dart` (tabella `kRoomLooks`), `render/room_backdrop.dart` |
| Toccare i modelli `.glb` | `assets/glb_reader.dart` (confine di sicurezza), `assets/model_finish.dart`, `assets/texture_decode.dart` |
| Toccare l'Ufficio (postazioni, Scheda, presenza) | `office/`, `widgets/agent_card.dart`, `widgets/office_overlay.dart` |
| Capire perché la stanza è in sola lettura | `ReadOnlyReason` in `data/workspace_store.dart` |
| Misurare il disegno | `render/room_counters.dart`, `tool/workspace3d_bench.dart`, `tool/workspace3d_frames_bench.dart` |

## Mappa dei file

### `scene/` — la stanza come dati (Dart puro)
- `components.dart` — i pezzi di un oggetto: `Placement`, `Shape`, `Finish`, `Workstation`, `WallPanel`, `DataBinding`…
- `entity.dart` — `SceneEntity`: id stabile, nome, un componente per tipo.
- `base_room.dart` — la stanza di partenza: il Core al centro.
- `layers.dart` — gli strati base → agente → persona e la loro risoluzione.
- `scene_ops.dart` — le modifiche: aggiungi, cambia, togli, rinomina, lotto (`GroupOp`).
- `validator.dart` — l'unico controllo, per persona, agente e file letti dal disco (`fromAgent` più severo).
- `scene_codec.dart` — schema su disco, migrazioni, `NewerSchemaException`.
- `editing.dart` — griglia, rotazioni, posto libero, posti dell'ufficio, compattazione.
- `furniture.dart` — «Salva come arredo…»: forme che si toccano diventano un arredo.
- `wall_panels.dart` — misure e angoli dei pannelli alle pareti (`wallOfRot`, `hugWall`).

### `data/` — il disco
- `workspace_store.dart` — unico scrittore di `~/.brainiac/workspace3d/`: temp + rename, file rovinati in `*.bad-<ms>`, motivi di sola lettura.
- `rooms_index.dart` — `rooms.json`: le stanze, quella principale (`main`) e le altre in `rooms/<id>/`.
- `personal_catalog.dart` — «Il mio catalogo» (`catalog.json`, schema suo).
- `share_file.dart` — i file `.brainiac3d.json` da passare a mano a un'altra macchina; chi legge ricontrolla tutto.
- `capped_read.dart` — lettura con un tetto ai byte, per i file che altri possono scrivere.

### `assets/` — i modelli `.glb`
- `glb_reader.dart` — lettore glTF 2.0 binario in Dart puro; i file dell'utente non sono fidati.
- `model_finish.dart` — colore delle texture sui vertici e semplificazione fino a 20 000 triangoli.
- `texture_decode.dart` — decodifica delle immagini con `dart:ui`, l'unico pezzo non puro; lo passa allo store il provider.
- `asset_info.dart` — una voce della libreria: `assets/<sha256>.glb`.

### `render/` — il disegno
- `room_camera.dart` — vettori, camera orbitale, proiezione (Dart puro, provata coi numeri).
- `room_frame.dart` — il fotogramma in una passata, compilabile da `dart compile exe` per il banco.
- `room_painter.dart` — il guscio: pavimento e tre pareti.
- `scene_painter.dart` — gli oggetti; l'unico posto dove la scena incontra i colori del tema.
- `selection_painter.dart` — il contorno dell'oggetto scelto.
- `shape_mesh.dart` — le forme semplici, le postazioni e gli arredi in triangoli.
- `room_look.dart` — i quattro temi (Plancia, Neon cosmico, Notte, Studio) come dati.
- `room_backdrop.dart` — il cielo: sfumatura, nubi, stelle a seme fisso.
- `room_quality.dart` — la tabella dei tre livelli e il governatore di «Automatico».
- `room_views.dart` — le viste salvate (Ingresso, Dall'alto, Core, ogni postazione).
- `picking.dart` — cosa c'è sotto il dito.
- `room_counters.dart` — contatori in debug e registro con `WORKSPACE3D_PROFILE`.

### `math/`
- `vec3.dart` — vettori in metri.

### `agent/` — le proposte dell'agente (Dart puro)
- `agent_ops.dart` — le righe piatte che l'agente scrive («add», «panel», «move»…) tradotte in `SceneOp`.
- `room_proposal.dart` — una proposta ferma in `proposals/<id>.json`, che non cambia niente finché la persona non accetta.

### `office/` — l'ufficio degli agenti (Dart puro salvo dove detto)
- `presence.dart` — cosa fa ogni agente, derivato dalla coda (`derivePresence`, al più un `working`).
- `roster.dart` — chi siede a quale postazione, unendo stanza e squadre dei progetti.
- `body_spec.dart` — il corpo di un agente: solo scelte chiuse, mai un esadecimale; `avatar` per un `.glb`.
- `body_words.dart` — le stesse scelte a parole (ARB `bw*`).
- `workstation_parts.dart` — scrivania, sedia e corpo come un componente solo.
- `station_offers.dart` — cosa si può far sedere, e perché un'offerta è grigia.
- `rename_offers.dart` — dopo una rinomina, «Sposta la postazione» (op della persona).
- `office_live.dart` — lo strato vivo: compiti, fase del modello, cosa dire a voce.
- `office_voice.dart` — comandi vocali che leggono e aprono soltanto.
- `phase_dwell.dart` — quanto resta a schermo una parola di fase.
- `status_tint.dart` — la tinta di stato sul corpo, sempre con le sue parole.
- `task_timeline.dart` — la storia di un compito, contata solo fra tempi registrati.
- `curriculum.dart` — cosa dicono le run registrate di un agente, «su N».
- `failure_words.dart` — perché un agente si è fermato, in parole utili.

### `live/`
- `live_readings.dart` — i valori vivi dei mobili collegati, a secchi del 5 %, mai salvati.

### `guide/`
- `room_guide.dart` — le parole dello stato della stanza in una tabella.

### `providers/` — Riverpod
- `workspace_scene_provider.dart` — `WorkspaceSceneController`: la stanza a schermo e l'unica via per cambiarla.
- `rooms_provider.dart` — le stanze, quella corrente e il suo store.
- `room_agent_provider.dart` — le proposte in attesa e `roomDeskSyncProvider` per lo strumento della chat.
- `room_look_provider.dart` — il tema scelto, nelle preferenze.
- `room_quality_provider.dart` — qualità scelta, GPU al lavoro, p90 dei fotogrammi.
- `personal_catalog_provider.dart` — «Il mio catalogo» a schermo.
- `office_presence_provider.dart`, `office_roster_provider.dart`, `office_headline_provider.dart` — l'ufficio a schermo e dalla testata della dashboard.
- `live_bindings_provider.dart` — quali sorgenti vive servono e le loro letture.

### `screens/`
- `workspace3d_screen.dart` — lo schermo: gesti, camera, barra, menu, dialoghi (il file più grande dell'area).

### `widgets/`
- `room_panels.dart` — il Catalogo (forme, pannelli, import, modelli, postazioni).
- `edit_bar.dart` — le barre dell'oggetto scelto, della scelta multipla e di «Disponi».
- `agent_card.dart` — la Scheda di un agente: affidare un compito, rispondere.
- `body_editor.dart` — l'editor «Corpo…».
- `office_overlay.dart`, `office_live_layer.dart` — targhette, striscia, anelli e fili di luce.
- `office_presence_chip.dart` — il chip dell'ufficio nella testata della dashboard.
- `room_proposals.dart` — «Proposte»: accettare o rifiutare, spegnere o togliere i contributi.
- `rooms_overview.dart` — «Tutte le stanze».
- `room_welcome.dart` — la card del primo ingresso.
- `wall_panels_layer.dart` — i widget appesi alle pareti, in prospettiva.
- `button_tip.dart` — suggerimento di un pulsante che arriva anche a Orca.
- `room_dialog.dart` — alias verso `lib/core/widgets/dialogs/room_dialog.dart` per i vecchi import.

### Fuori da questa cartella
- L'ingresso è la rotta `/workspace-3d`: la voce è nell'Isola aperta
  (`lib/core/widgets/bar/island_menu.dart`); il chip dell'ufficio sta
  nell'Isola della plancia
  (`lib/features/dashboard/widgets/hud/dashboard_island.dart`).

## Test e misure

- Test in `test/features/workspace3d/` (stessa struttura: `scene/`, `render/`, `office/`…); guardia degli import dell'ufficio in `test/features/workspace3d/office_guards_test.dart`.
- PNG di revisione: `WORKSPACE3D_PNG=<cartella> flutter test test/features/workspace3d/workspace3d_png_test.dart` (Skia software, non i pixel dell'app).
- Banco della CPU: `dart run tool/workspace3d_bench.dart`; fotogrammi veri: `flutter run --profile -d linux -t tool/workspace3d_frames_bench.dart`.

## Per approfondire

- `docs/superpowers/specs/2026-11-11-workspace-3d-design.md` — la stanza
- `docs/superpowers/specs/2026-11-12-workspace-office-design.md` — l'ufficio
- `docs/superpowers/specs/2026-11-13-workspace-environment-materials-design.md` — ambiente e materiali
