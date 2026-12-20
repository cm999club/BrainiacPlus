# Workspace V.3D — design

Data: 2026-11-11 · Branch: `feat/workspace-v3d` (da `main`) · Stato: M0, M1, M4 costruiti; M2 in gran parte (2026-11-12); M3 costruito il 2026-12-09 (manca la prova dal vivo su Qwen); M5+ da fare

## Intento

Una plancia alternativa in 3D: una stanza con il Core al centro, raggiungibile
dal menu («Workspace V.3D») accanto alla plancia attuale, senza sostituirla.
La stanza **si costruisce nel tempo**: ogni utente la arreda secondo le sue
preferenze, e l'agente locale crea widget e asset da importarvi.

### Obiettivi
- La stanza e il Core vivo (stesso `JarvisCore`, stessa presenza della plancia).
- Una stanza personale che evolve senza mai rompersi: ogni aggiunta si può
  vedere, spegnere, togliere, annullare.
- L'agente locale (Qwen su llama.cpp) propone oggetti, pannelli e asset;
  l'utente approva riga per riga.
- Widget 3D che mostrano dati veri dell'app (CPU, GPU, agenti, progetti…).

### Non obiettivi (per ora)
- Sostituire la plancia 2D. Android (la cartella `android/` è locked).
- Multiutente o co-editing dal vivo (niente CRDT).
- Script eseguibili dentro la stanza.

### Anti-obiettivi
- L'agente che scrive **codice** di rendering o file della stanza direttamente.
- Una dipendenza nativa o un upgrade dell'SDK introdotti senza l'ok
  dell'utente.
- Una stanza che rallenta l'inferenza: la GPU regge un'inferenza per volta.

## Fatti che vincolano la scelta (verificati il 2026-11-11)

- Flutter **3.50.0** stable dal 2026-11-15 (il 2026-11-11 era 3.44.0, con
  Skia su GL); il runner Linux usa il default dell'engine, che dalla 3.47 è
  **Impeller su OpenGL ES** (non Vulkan: il runner GTK accetta solo `opengl`
  o `software`). `flutter test` disegna ancora con Skia software: le PNG di
  revisione non sono i pixel dell'app.
- `flutter_scene` (motore 3D vero su Flutter GPU/Impeller, glTF, PBR) chiede
  Flutter ≥ 3.47 (3.47.1 per una release Linux) e un flag nel runner
  (`fl_dart_project_set_enable_flutter_gpu`). Cambio di SDK = ok dell'utente.
- Esclusi su Linux oggi: thermion (manca la colla Linux), three_js (Linux solo
  con Flutter < 3.27), flame_3d, flutter_3d_controller, model_viewer_plus,
  ponti Godot/Bevy (nessun ponte texture verso Flutter maturo). WebView +
  three.js funziona solo con pacchetti beta o non verificati.
- Il menu è un `showGeneralDialog` con righe `_Row` (`lib/core/widgets/app_sidebar.dart`);
  le rotte passano da `AppRoutes.getRoutes()`: `lib/main.dart` non si tocca.
- Il Core è `JarvisCore` (pubblico), nutrito da `jarvisPresenceProvider`,
  `ambientLevelProvider`, risparmio energetico. `systemHealthProvider` si
  aggiorna solo se qualcuno guarda `systemHealthWatchProvider`.
- L'agente propone già dati che non può scrivere (`propose_update` →
  `.brainiac/proposals/`, revisione in `ProposalBanner`); il flusso «Applica»
  del Kit è il modello per la revisione riga per riga.

## Architettura scelta

**La stanza è dati, gli asset sono file, l'agente propone e non scrive mai
codice, il motore di disegno si può cambiare.**

```
  utente ──modifiche──┐                   ┌── R1 CanvasRoomRenderer (oggi, su Canvas)
                      ▼                   │
 agente ─propose─► Proposta ─revisione─► Strati ─resolve()─► ResolvedScene ─► WorkspaceRenderer
 (workspace3d)    (validata)  (righe)    base + agente + utente      │       └── R2 FlutterSceneRenderer
                                                                     │            (dopo ok SDK 3.47)
                                    BindingSource ──valori vivi──────┘
                                    (provider già esistenti)
```

### 1. Il documento della scena (Dart puro, `lib/features/workspace3d/scene/`)
- `WorkspaceDoc{schemaVersion, entities}`; `Entity{id stabile, name, parent?, components}`.
  `core` e `room.*` sono riservati e bloccati.
- Componenti come **classe sealed**, ognuno con schema, default e limiti:
  `Transform`, `Primitive` (box, cilindro, sfera, toro, piano), `Material`
  (solo token HudTheme + emissivo, niente hex), `Mesh{assetId sha256}`,
  `Panel{tileType}` (un widget della plancia appeso a una parete), `Label`,
  `Binding`, `Prefab`, e `OpaqueComponent` per i tipi sconosciuti (conservati,
  non disegnati: un downgrade non perde dati). Un tipo nuovo non compila
  finché ogni renderer non lo gestisce (test di contratto).
- **Strati**, dal più forte: modifiche dell'utente (sparse) → uno strato per
  ogni proposta accettata dell'agente (immutabile, si spegne o si toglie) →
  stanza base (costante nel codice: Core al centro, pareti, slot).
  `resolve(base, strati agente, strato utente)` è una funzione pura.
- **Registro delle operazioni** (append-only) `addEntity`, `setComponent`,
  `removeComponent`, `removeEntity`, `addAsset`, `acceptLayer`, `toggleLayer`,
  `dropLayer`, ognuna con autore (utente | agente{run, motore·modello}),
  data e motivo. Annulla = toglie l'ultima modifica della persona (scritta
  nel registro). Niente istantanee: i file degli strati e l'indice SONO lo
  stato; il registro (`oplog.jsonl`) è la cronologia, mai riscritto
  (deciso in M1).
- **Validatore** unico e deterministico, al caricamento, a ogni modifica e su
  ogni proposta: tipi chiusi, numeri finiti, riferimenti risolti, dentro la
  stanza, sfera di rispetto di 1,2 m intorno al Core, budget (entità,
  pannelli vivi, triangoli, operazioni per proposta), sorgenti dei binding
  in lista. Sovrapposizioni rifiutate finché il renderer non ha uno z-buffer.
  Errori in italiano, che il modello può correggere.

### 2. Widget 3D = oggetto + binding a dati veri
Un «widget» è un'entità con una forma (primitiva o asset) e un `Binding`:
una sorgente da una tabella chiusa di provider già esistenti
(`systemMetrics`, `gpuMetrics`, `systemHealth`, `backgroundAgentQueue`,
`inferenceActivity`, `jarvisPresence`, `dayRecap`, `workspaceProjects`,
`backendStatus`) mappata su un bersaglio (`scale.y`, emissivo, colore a
soglie, testo, visibilità). Nessuno scrive indietro, niente rete. Oppure un
`Panel`: un `TileType` della plancia vero, appeso a una parete.

### 3. Dove vive (per utente, fuori da ogni progetto)
`~/.brainiac/workspace3d/`: `user.json`, `layers/<id>.json`, `oplog.jsonl`,
`snapshots/`, `proposals/<id>.json`, `assets/<sha256>.glb` +
`assets/manifest.json` (provenienza, licenza, triangoli, stato), `staging/`.
Un solo scrittore (`WorkspaceStore`), file temporaneo + rename, niente
symlink né `..`. `write_file` dell'agente rifiuta quel percorso e indica
`workspace3d propose`; la ri-validazione a ogni caricamento è la vera difesa
(lo strumento `run` non è confinato). Un file invalido si legge come stanza
base, con un avviso, e si conserva come `*.bad-<data>`.

### 4. Lo strumento dell'agente `workspace3d`
- `describe`: la scena risolta in breve, i cataloghi chiusi (componenti,
  tile, sorgenti, asset, slot liberi, budget rimasti).
- `propose{ops[], rationale}`: classe bookkeeping come `propose_update`,
  ammessa anche in plan mode e in background, inerte finché non accettata.
  Al massimo 5 proposte in attesa, 24 operazioni l'una; JSON vincolato da
  schema su llama.cpp dove il motore lo supporta, il validatore resta il
  confine.
- Le chiamate al modello passano da `InferenceGate` e dalla coda seriale.

### 5. Revisione
Card in chat (`InteractionBroker`) + banner «Proposte» nella stanza con
anteprima fantasma; dialog alla Kit, una riga per operazione (nuovo /
modifico / rimuovo / orfano) con la sua spunta. «Accetta» scrive le righe
spuntate come un nuovo strato. Una proposta superata dalle modifiche nel
frattempo si mostra «Superata», mai ribasata in silenzio. La voce non
approva mai. Pannello «Contributi dell'agente»: spegni o togli uno strato.

### 6. Asset, in ordine di rischio
1. Primitive e prefab di soli dati (l'agente compone, nessuno strumento).
2. `.glb` scelto dall'utente con `file_picker` (già in pubspec) → validatore
   GLB in Dart puro (≤ 32 MB, buffer incorporati, niente URI, estensioni in
   lista, triangoli e immagini limitati) → nome sha256 → riga «asset nuovo».
3. OpenSCAD (ok dell'utente per apt), poi Blender headless
   (`--background --factory-startup --disable-autoexec`), solo con qualcuno
   davanti, confermati come un comando rischioso.
4. Facoltativo: modelli immagine→3D locali on demand (SF3D, TRELLIS.2) come
   motori loopback alla `qwenctl`, soli sulla GPU. Mai Hunyuan3D (licenza
   esclude l'UE).

### 7. Motore di disegno
- Interfaccia `WorkspaceRenderer` con `caps` (z-buffer, glb, pbr, widget su
  superfici).
- **R1 `CanvasRoomRenderer`** (oggi, Dart puro, su `Canvas`: nell'app lo
  rasterizza Impeller, sotto `flutter test` Skia software): camera orbitale e
  proiezione prospettica proprie, taglio al piano vicino, facce girate
  scartate, `drawVertices` per le primitive, pannelli come `Transform`,
  `JarvisCore` come billboard. Ridisegna solo quando qualcosa cambia.
- **R2 `FlutterSceneRenderer`** solo dopo l'ok dell'utente per Flutter
  3.44 → 3.47.1+, il flag nel runner e `flutter_scene` (bdero.dev, MIT,
  versione fissata). Prima uno spike su un branch usa e getta: stabilità su
  Mesa 26 / gfx1201, finestra trasparente, VRAM accanto a Qwen, e un nuovo
  banco di **tutte** le schermate 2D (Impeller cambia tutta l'app). Se
  regge: impostazione «Motore 3D» con ripiego automatico su R1.

## Tappe

| Tappa | Contenuto | Dipendenze nuove |
|---|---|---|
| **M0** ✅ | flag `kWorkspace3dEnabled`, rotta `/workspace-3d`, riga nel menu, stanza (pavimento + 3 pareti, griglia di 1 m) in prospettiva vera, camera orbitale (trascina, rotella, frecce, +/−, Home, «Centra»), Core vivo al centro; toccarlo torna alla plancia e apre la chat | nessuna |
| **M1** ✅ | documento della scena, strati, registro, validatore, store, migrazioni, divieto di `write_file`; R1 legge `ResolvedScene` e disegna le forme (box, piano, cilindro, sfera, toro) a facce piatte, divise sotto/sopra il Core per profondità | nessuna (`Vec3` proprio, niente `vector_math`) |
| M2 (in gran parte) | ✅ selezione col raggio della camera e contorno, trascinamento sul pavimento (anteprima, rosso dove non può stare), griglia 0,25 m, ruota 15°, alza/abbassa, scala, colore, togli, Ctrl+Z (rifiutato se farebbe nascere un problema), «Catalogo» con le cinque forme, «Elenco» per Orca, compattazione dello strato della persona. **Da fare:** pannelli dei TileType nel Catalogo (prima il disegno su una parete), nascondi, editor dei binding, «Strati», «Cronologia» | nessuna |
| M3 | strumento `workspace3d`, proposte, revisione, strati dell'agente, prova dal vivo su Qwen | nessuna |
| M4 ✅ (senza prefab) | lettore `.glb` in Dart puro (`assets/glb_reader.dart`: 32 MB, 20 000 triangoli, niente `uri`, niente estensioni richieste, ogni offset controllato), libreria per impronta in `assets/<sha256>.glb` + `manifest.json` (l'impronta si ricontrolla a ogni lettura), import dal Catalogo adattato a 1,5 m, R1 disegna i modelli coi colori del file (un `Finish` li copre), tetto di 40 000 triangoli di modelli nella stanza. Prefab: da fare | nessuna |
| M5 | spike `flutter_scene` e decisione | SDK + runner + pacchetto: **ok utente** |
| M6 | generatori procedurali (OpenSCAD, poi Blender) | apt: **ok utente** |
| M7 | immagine→3D locale, facoltativo | modelli: **ok utente** |

## UX e UGC (2026-11-12)

L'utente ha chiesto «Migliora ux e ui, ugc e continua lo sviluppo». Cinque
letture (primo ingresso, aspetto, interazione, creazioni della persona,
robustezza) hanno guardato il codice e le PNG; il piano è
`docs/superpowers/plans/2026-11-12-workspace-ux-ugc.md`. Questo giro
**non cambia lo schema della scena, non aggiunge tipi di op né
componenti**, e non aggiunge dipendenze.

Copre:
- **Guida ed esito**: un suggerimento per stato da una tabella sola
  (vuota, con postazioni, oggetto scelto, Scheda aperta, sola lettura,
  caricamento); esiti con tono (informazione, fatto, problema) che
  spariscono dopo 6 s salvo i problemi; Annulla che dice cosa ha annullato.
- **Sola lettura e avvisi**: la causa (collegamento simbolico, schema più
  nuovo, file che non si sposta) scritta in un banner, «N avvisi» come
  pulsante raggiungibile da tastiera, avvisi senza doppioni.
- **Primo ingresso**: una card «Il tuo ufficio» nella stanza vuota, la
  postazione appena messa che apre la sua Scheda, il Catalogo con le
  Postazioni in alto e i limiti della stanza in vista, l'Elenco che porta
  al Catalogo.
- **Ufficio**: lo stato sulle targhette mai tagliato, la striscia in ordine
  di urgenza, i nomi uguali distinti dal progetto, gli errori del motore in
  parole («Il motore non risponde…»), le bozze della Scheda che non si
  perdono e «Affida» sempre in vista.
- **Creazioni della persona** (tutte con le op che ci sono già): nomi
  numerati, «Rinomina…» (un `AddEntity` sullo stesso id), «Duplica»,
  «Colore…» con luce propria, «Scritta…» (`Label3d`, finalmente disegnata),
  e **«Il mio catalogo»**: un file nuovo dello store,
  `~/.brainiac/workspace3d/catalog.json` con la sua `schemaVersion: 1`, che
  le build vecchie ignorano; ogni posa ripassa dal validatore. Le
  postazioni non si duplicano né si salvano.

### Scelte lasciate all'utente
> **Decise il 2026-11-12 su delega dell'utente** («procedi in automode»):
> ognuna è una «Scelta di Claude su delega (2026-11-12)» col suo motivo in
> `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`,
> sezione «3. Scelte su delega». In breve: 1 sì (prima il lettore
> tollerante, poi `group`), 2 sì (`rename`), 3 no per ora, 4 sì per la
> creazione singola come file locale (istantanee dopo), 5 sì, 6 «Pronto» /
> «Pronto per un compito» e «PRONTO» nel Core, 7 «Fermo» resta finché
> visto, «Serve te» resta già, sì a «Lascia stare», 8 sì, 9 no in R1, 11
> già corretta (`85c6dd31`). Restano all'utente M5, M6, M7, O8, push e
> merge. Il testo qui sotto è la domanda com'era.

1. **Annullare a lotti** (un tipo di op nuovo `group`/`batch`): serve per la
   «stanza di partenza» con una postazione per progetto, il prefab
   «Disponi l'ufficio», importare una stanza intera, «Duplica selezione».
   Prima andrebbe il lettore tollerante (un'op sconosciuta → stanza in sola
   lettura invece di `user.json.bad-<ms>`), che da solo non cambia lo schema.
2. **Rinomina dedicata** (op `rename`) invece di `AddEntity` sullo stesso
   id: con gli strati dell'agente (M3) un `AddEntity` della persona
   «adotta» l'oggetto dell'agente, e spegnere lo strato non lo toglierebbe
   più.
3. **Un tono per i mobili** in `HudToken`: è un cambio del formato di
   `Finish` (le build vecchie non leggerebbero il valore nuovo). Per ora le
   scrivanie si schiariscono mescolando i colori esistenti.
4. **Condividere creazioni**: esportare/importare una creazione come file
   locale (`.brainiac3d.json` con i modelli dentro, sempre ripassati dal
   lettore `.glb` e dal validatore) e, per la stanza intera, istantanee in
   `snapshots/` con «Torna a…» (il ripristino perde la cronologia di
   Annulla). Niente rete in ogni caso.
5. **Un componente «Arredo»** (fino a 8 forme dentro un solo ingombro, come
   la postazione): un tipo nuovo, che le build vecchie conservano come
   sconosciuto.
6. **Parole e segni dell'ufficio**: «Libera» col segno della lampada spenta
   (tabella della spec dell'ufficio) si legge come «spenta»; proposta
   «Pronto per un compito» / «Pronto» con un segno calmo. E «IDLE» nel
   Core (`JarvisCore`, condiviso con la plancia): «A RIPOSO»?
7. **«Serve te» e «Fermo» che restano** finché la persona non li guarda,
   invece di tornare «Libera» dopo qualche minuto; e un «Lascia stare» per
   un compito fermo in «Serve te» (tocca la coda dell'area AI: oggi
   «Ricomincia» lascia il vecchio compito in «Serve te»).
8. **Ctrl+Invio** per «Affida» e «Rispondi e riprendi»: conta come «un
   clic»?
9. **Corpi**: un `.glb` della libreria come corpo, colori fuori dalla
   palette (domanda 5 della spec dell'ufficio).
10. Restano aperte O2, O3, O5, O8 e le «Domande per l'utente» della spec
    dell'ufficio; M5 (Flutter ≥ 3.47.1), M6 (apt), M7 (modelli) come
    prima.
11. In `.claude/CLAUDE.md` la convenzione cita `GlassmorphismDecoration`,
    che non esiste più: gli helper veri sono `GlassCard`/`BlurContainer`
    in `lib/core/theme/glassmorphism.dart`. Da correggere lì, dall'utente.

## I dialoghi della stanza (2026-11-13)

L'utente ha chiesto «Migliora ux e ui dei dialog, e continua», con le scelte
di disegno delegate. Piano:
`docs/superpowers/plans/2026-11-13-workspace-dialogs.md`. Ogni scelta qui
sotto è una **«Scelta di Claude su delega (2026-11-13)»**, col suo motivo.

### Il guscio
- **Un file solo apre qualcosa sopra la stanza**:
  `lib/features/workspace3d/widgets/room_dialog.dart` (`RoomDialog`,
  `showRoomDialog`, `roomConfirm`, `RoomAction`, `RoomMenuButton`, e gli aiuti
  `roomName`, `roomNote`, `roomChoiceChip`, `roomColorDot`). Motivo: tre
  famiglie di dialoghi (il pannello, le sue copie a mano nel Corpo e nella
  Scheda, gli `AlertDialog` nudi del tema) davano tre bordi, tre ordini dei
  pulsanti e tre comportamenti di Esc.
- **La guardia** `test/features/workspace3d/room_dialogs_guard_test.dart`
  legge i sorgenti della feature (senza commenti) e fallisce per ogni modo
  di aprire qualcosa (`showDialog` e i suoi parenti adattivi e Cupertino,
  anche passati per nome; `showMenu`, i fogli, i selettori di data; le rotte
  `DialogRoute`/`RawDialogRoute`/`PopupRoute`; `PopupMenu…`, `MenuAnchor`,
  `DropdownMenu`, `AlertDialog`, `SimpleDialog`, `Dialog`), `showRunDetailSheet(`
  e `FilePicker.platform` fuori dal guscio che non sia
  in un elenco di eccezioni **col motivo e il conto esatto**. Un sito in più
  dentro un'eccezione, o un'eccezione che non trova più niente, fa fallire:
  l'elenco si accorcia a ogni task che migra. Alla fine restano solo i
  selettori di file (GTK, non si vestono) e il foglio dei dettagli di una
  run (condiviso con l'app). Il conto esatto è una scelta mia: senza, un
  `showDialog<bool>` nuovo in `agent_card.dart` passerebbe sotto la voce
  delle conferme che ci sono già.
- **Forma**: larghezza `min(400 | 440 | 560, finestra − 32)`, altezza
  `min(maxHeight, finestra − 80)`; `HudTheme.panel`, raggio 16, bordo
  violetSoft a 0,25 (come i menu); testata col titolo (17 px, al massimo due
  righe con «…») e ✕ da 36 px (tooltip «Chiudi (Esc)»); un filo fra testata
  e corpo e fra corpo e azioni; il corpo scorre con la barra **in vista**
  quando scorre; rientro dei testi 4 px; la riga delle azioni è sempre in
  vista. `aside` (l'anteprima del Corpo) a sinistra da 540 px in su, sopra il
  corpo sotto. Niente blur sopra la stanza.
- **Animazioni**: senza dissolvenza con «riduci movimento» o col risparmio
  energetico, come `confirmDiscardEdits`.

### Le regole dei pulsanti
- **Ordine fisso**, nei dialoghi, nelle barre di anteprima e nei banner: a
  sinistra le azioni extra («Casuale», «Com'era», «Copia gli avvisi») e le
  rimozioni secondarie di un editor («Scollega», «Togli la scritta»); a
  destra «Annulla» poi la primaria (piena, **con icona**). Motivo: la mano
  trova la primaria sempre nello stesso angolo, e una rimozione non sta mai
  accanto alla cosa che si vuole fare.
- **Rosso** solo sul pulsante che toglie o fa perdere: «Svuota», «Ferma»,
  «Rimetti i file», «Lascia stare», «Scarta». Il rosso sta **sul bordo e sul
  segno, le parole bianche**: pieno di rosso, il bianco sopra stava a
  3,76:1, e il rosso come testo sul pannello a 3,77:1, sotto i 4,5:1 del
  testo (la regola delle automazioni, *Scelta di Claude su delega,
  2026-11-13*). Una rimozione secondaria («Scollega», «Togli la scritta»,
  «Svuota la stanza…», la voce «Togli da «Il mio catalogo»») è testo bianco
  col segno rosso, a sinistra. La primaria che **fa** è piena col corallo
  del tema.
- **La rinuncia e le azioni extra sono testo bianco** (0,85), non corallo:
  scelta mia guardando le PNG, dove un «Annulla» corallo accanto a una
  primaria corallo si contendeva l'occhio e un «Casuale» corallo si leggeva
  quasi come il rosso di una rimozione.
- **Viola** (`HudTheme.violet` pieno, testo bianco, la spunta Lucide **al
  posto** del segno) vuol dire «scelto», ovunque; verde, ambra e rosso
  restano agli stati dell'ufficio (anche nel menu Qualità).
- **Si chiede conferma** solo per ciò che non si annulla con un Ctrl+Z, o per
  una rimozione di massa («Svuota»: fino a 64 oggetti, e il Ctrl+Z vale solo
  per la storia di questa sessione). Le modifiche a un oggetto solo non
  chiedono mai, e il loro esito finisce con la frase del Ctrl+Z.

### Le regole delle parole
Scritte una volta in `guide/room_guide.dart` (`kRoomCancel`, `kMyCatalog`,
`undoHint`, `dialogOpenWords`, `chosenWords`).
- **«Annulla»** vuol dire solo «chiudi senza fare niente»: è la rinuncia di
  ogni dialogo, conferma e barra (via «Non ora», «No», «Lascia così»,
  «Lascialo lavorare», «Tienilo», «Continua a modificare»). Il ripristino dei
  file di un compito diventa «Rimetti i file»; il Ctrl+Z tiene «Annulla: …
  (Ctrl+Z)» solo come tooltip della sua icona.
- **Titoli**: un pannello è un nome o un'azione con l'oggetto («Colore di
  «Cubo»», «Rinomina «Cubo»», «Nuova postazione», «Disponi l'ufficio»), mai
  una frase sospesa con «…»; una conferma è una domanda all'infinito
  («Svuotare la stanza?», «Fermare «Revisore»?»); i «…» solo su voci di menu
  e pulsanti che aprono qualcosa. Un nome dentro «» si accorcia a 40
  caratteri con «…» (`roomName`).
- **Un concetto, una parola**: luce propria (via «Bagliore»); «Il mio
  catalogo» come nome proprio, sempre fra «»; **Metti** per mettere nella
  stanza, **Aggiungi** solo per la scelta multipla; **Ingresso** per la
  camera di partenza; **Valore vivo** come nome, **Collega/Scollega** come
  verbi; **animazioni** al posto di «segni vivi»; niente «run» né «esiti»
  nelle parole per la persona.

### Tastiera e Orca
- Esc, il clic fuori e ✕ chiedono `maybePop`: con una bozza cambiata
  (`dirty`) passano da «Scartare le modifiche?», e «Scarta» chiude **una**
  volta. «Annulla» e la primaria chiamano `pop` e non chiedono mai. *Scelta
  di Claude su delega (2026-11-13)*: la domanda è una conferma della stanza
  (`roomConfirmDiscard`: ✕, «Annulla» bianco col focus, «Scarta» col bordo
  rosso, l'annuncio a Orca), non più `confirmDiscardEdits`, che resta ai
  pannelli del Kit; le chiavi `discard-cancel`/`discard-confirm` sono le
  stesse. Un salto che toglie tutte le pagine (la voce, il telefono, la
  barra laterale: `popUntil`, che il `PopScope` non sente) chiede lo stesso
  tramite `LeaveGuards`, finché il dialogo ha modifiche. Mentre un dialogo
  aspetta un lavoro (il nome che si salva) è bloccato (`locked`): Esc, ✕ e il
  clic fuori non chiudono, e chiuso lui chiude il suo dialogo
  (`roomClose`), non quello in cima.
- Invio in un campo di una riga = primaria se accesa; **Ctrl+Invio** (anche
  del tastierino) = primaria se accesa, in ogni dialogo con una primaria,
  **tranne** le conferme (il focus sulla rinuncia vale anche per lui) e una
  primaria rossa (*Scelta di Claude su delega, 2026-11-13*: lo stesso
  riflesso che applica un Colore svuoterebbe la stanza); Invio su un chip o
  una riga li attiva e basta.
- All'apertura il focus va sul primo controllo del corpo (o su quello
  indicato: nelle conferme sulla rinuncia, così Invio non conferma per
  sbaglio); Tab va corpo → azioni → ✕.
- Orca su Linux non legge il nome dei dialoghi né lo stato dei chip: il
  guscio annuncia «‹titolo›. Esc chiude.» una volta dopo il primo frame, il
  chip scelto dice «‹parole›, scelta», ogni scelta dice «Scelto: …» (nel
  Corpo col gruppo: «Scelto: Accento: lavanda.», perché i tre gruppi di
  colori hanno gli stessi nomi), ogni menu dice l'esito, ogni esito di una
  modifica finisce con la frase del Ctrl+Z; un'applicazione che non cambia
  niente non dice niente e non scrive op.
- I menu (`RoomMenuButton`) si aprono **sopra** il pulsante quando stanno in
  una barra in basso, così non la coprono; righe da 40 px con la scorciatoia
  a destra (solo da vedere), la spunta violetSoft sulla scelta di oggi
  («‹voce›, scelta» per Orca), oltre il 60 % dell'altezza scorrono con la
  barra in vista e l'ultima riga tagliata a metà (una lista a filo col
  bordo sembra finita); niente ombra (sulla notte era un anello nero), il
  bordo violetSoft a 0,45.

### Le altre scelte del giro
- **Svuota chiede ancora**: il Ctrl+Z la rimette in un colpo, ma toglie fino
  a 64 oggetti e la storia vale solo finché la stanza è aperta.
- **«Annullare le modifiche?» diventa «Rimettere i file com'erano?»** col
  pulsante rosso «Rimetti i file»: «Annulla» non vuol dire più due cose.
  **«Lascia stare» resta**, rosso, con la rinuncia «Annulla».
- **Valore vivo parte con «Si illumina» già scelto** (l'effetto che sorprende
  meno); Valore ed Effetto sono due gruppi di chip; gli effetti sono verbi
  brevi («Si abbassa», «Si illumina», «Appare e sparisce», «Mostra il
  valore»).
- **Corpo**: «Forma» diventa «Figura» (nel Catalogo «Forme» sono cubo e
  sfera); «Casuale» non tocca la scrivania; dopo un «Casuale» c'è «Com'era».
  L'anteprima guarda dal davanti, dall'alto sopra lo schermo, con
  l'obiettivo stretto: la figura la riempie e niente la copre (da più in
  basso lo schermo copriva la figura).
  **Colore resta un dialogo** (l'anteprima dal vivo chiede un colore di
  passaggio nel disegno: fuori da questo giro).
- **Il Catalogo è a schede** «Postazioni · Forme · Il mio catalogo ·
  Modelli», le forme sono tessere, «Tutta la squadra» è la prima riga di ogni
  progetto; **la scelta multipla dell'Elenco resta aperta** e cambia in
  diretta; «Svuota la stanza…» scende in fondo a sinistra.
- **Testi e scelte semplici** (task 4): un nome che non va (catalogo pieno,
  sola lettura, un salvataggio che non riesce) si prova **dentro** il
  dialogo, e il perché resta sotto il campo col testo scritto: anche
  «Rinomina» in «Il mio catalogo», che così non deve riaprirsi. Il nome di
  adesso non si «rinomina» e la scritta di adesso non si «scrive» (primaria
  spenta col perché); salvare in «Il mio catalogo» col nome proposto sì.
  «Salva come arredo» propone il nome della prima forma se la persona l'ha
  chiamata (non «Cubo», «Cubo 2»…), se no «Arredo di N forme». Un errore si
  dice con una frase e il rimedio; il testo tecnico resta solo nella
  `Semantics` dei pannelli, mai nella riga sotto la stanza (che è una frase
  sola). Il selettore dei progetti legge i sottoagenti di ogni progetto
  prima della scelta, così uno illeggibile è spento col perché e «Riprova»
  (la stanza li rileggeva comunque subito dopo). Gli Avvisi partono col
  focus su «Copia gli avvisi»; aperto, un gruppo di postazioni non disegna
  i fili bianchi del tema.
- **«Centra» diventa «Ingresso»**; «Duplica» resta in «Altro»; le barre di
  anteprima restano barre, con la regola dei dialoghi.
- **Menu e barre** (task 6): «Altro» si apre sopra la barra di modifica
  intera, anche quando va a capo (non ne copre la riga di sopra). Le barre
  d'anteprima chiedono all'infinito («Mettere 4 postazioni per «rete7»?»,
  «Mettere «Scaffale» nella stanza? (2 oggetti)») e dicono il verbo con la
  cosa («Metti le postazioni», «Metti nella stanza»); le note (chi resta
  fuori) stanno sotto, larghe quanto la barra, una riga per oggetto con la
  causa. Se un fantasma, visto dalla camera di quando l'anteprima compare,
  cadrebbe sotto la barra, **si sposta la barra in cima**, non la camera
  (la camera non si muove da sola sotto le mani della persona). Col focus
  su una barra o su un banner dei rinomina le cifre, le lettere e le frecce
  non muovono la stanza (le frecce passano da un pulsante all'altro).
  Il banner del nome cambiato, quando spostare non si può, mostra il
  perché **al posto** dell'avvertenza su cosa non seguirebbe: riguarda uno
  spostamento che adesso non c'è, e due banner devono lasciare posto alla
  Scheda a 1000 × 700. Sotto i 1180 px la testata dice solo il livello
  della qualità e il numero degli avvisi (col loro segno; le parole intere
  nel suggerimento e per Orca); sotto i 1000 px il banner mette i pulsanti
  sotto le parole.
- **Il giro di correzioni** (*Scelte di Claude su delega, 2026-11-13*):
  «Valore vivo» spiega «Appare e sparisce» con gli estremi del valore
  scelto (la frase sotto e la nota non si contraddicono più), e «Collega» è
  spento col perché quando il collegamento è già quello. Sulla barra, il
  pulsante di un oggetto collegato dice la frase una volta sola a Orca (il
  suggerimento è solo da vedere). La Scheda dice «Ultimi lavori» e «Tutti i
  lavori». Un agente senza postazione: «mettila dal Catalogo, scheda
  «Postazioni»». Un nome solo, «Il mio catalogo», anche negli avvisi del
  file. I «Sottoagenti» nel guscio: niente seconda testata, la spiegazione
  coi rientri del guscio, le parole piccole bianche e «Nuovo sottoagente»
  sotto il filo. Sotto i 640 px la testata della stanza tiene «Catalogo» ed
  «Elenco» col solo segno (il nome nel suggerimento) e il titolo cede coi
  «…». Una casella dell'Elenco che chiude la Scheda non porta il focus
  fuori dal dialogo.
- **«E continua»**: la presenza dell'ufficio fuori dalla stanza (un chip
  nella testata della plancia che cambia solo sui passaggi), perché usa dati
  che ci sono già e chiude il buco più evidente dell'ufficio; «Rivedi»
  aspetta un registratore dei passi, «Sala macchine» e «Pianta» sono più
  grandi di un task.

## Scelte fatte da me (da controllare)
- Nome del branch `feat/workspace-v3d`: git non accetta spazi.
- Riga del menu in DESTINAZIONI, in cima, icona Lucide `cuboid`.
- Stanza 8 × 8 m, pareti di 3,2 m, aperta davanti; Core di 1,7 m a 1,3 m da
  terra. Camera limitata (niente sotto il pavimento, niente dentro il Core).
- Toccare il Core torna alla plancia e apre lì la chat: l'overlay della chat
  appartiene alla shell sotto la pagina.

- (2026-11-12) M4 prima di M3: l'utente ha chiesto di importare asset; i
  pannelli restano fuori dal Catalogo finché R1 li disegna come cubi
  segnaposto. Tetto dei triangoli dei modelli 40 000 (non 60 000) per non
  rallentare la camera su Canvas.

## Deciso dall'utente
- Guardia del menu (`test/core/widgets/app_sidebar_test.dart`, finestra
  1000 × 722 a caratteri 1,15, niente scorrimento): con la riga nuova
  debordava di 34 px. Scelta (2026-11-11): **righe più compatte**, respiro
  verticale delle righe dell'elenco da 8 a 6 px; nessuna voce tolta.

## Stanze, sfondi e avatar (2026-12-08)

Chiesto dall'utente: più stanze, una stanza come immagine di un progetto,
ognuna personalizzabile per conto suo, sfondi scelti da lui, agenti che si
vedono.

- **Stanze**: `rooms.json` (schema 1) in `~/.brainiac/workspace3d/` elenca
  id, nome, progetto, aspetto e sfondo; la principale (`main`) non cambia
  posto, le altre in `rooms/<id>/` con gli stessi file. Al massimo 24. Una
  stanza tolta esce dall'elenco e resta sul disco (niente si cancella); il
  suo id non si riusa finché la cartella c'è.
- **Stanza di un progetto**: nome e percorso del progetto; appena creata
  mostra l'anteprima di «Disponi l'ufficio», che la persona conferma.
- **Sfondi**: PNG, JPEG, WebP fino a 16 MB, riconosciuti dai primi byte,
  salvati per impronta; dipinti al posto del cielo, a riempire, con un
  leggero scorrimento con la camera e un velo scuro in basso.
- **Avatar**: `BodySpec.avatar` (impronta di un `.glb` della libreria),
  scelto solo dalla persona. Sta in piedi dietro la scrivania, entro
  `kAvatarBox`; il corpo disegnato e la sedia non si disegnano. Modello non
  letto: torna il corpo disegnato.

Prova del 2026-12-08 con sette modelli liberi scaricati (three.js e
Khronos glTF-Sample-Assets; mai nel repository): letti RobotExpressive,
CesiumMan, RiggedFigure, Soldier; rifiutati BrainStem, Michelle e Xbot
(più di 20 000 triangoli). Limiti visti: le texture non si leggono (un
modello che ha i colori solo lì esce in tinta unita, col colore del
corpo), e la posa è quella del file (a T).

### Texture, modelli pesanti e «Tutte le stanze» (2026-12-08, sera)

- **Texture**: il lettore porta fuori `TEXCOORD_n` e l'immagine (PNG o
  JPEG, dentro il file; al massimo 16, 16 MB l'una) di `baseColorTexture`.
  Lo store la decodifica con `dart:ui` a 256 px di lato e `finishModel`
  mette su ogni vertice il colore della texture per il colore base. Il
  disegno ha facce piatte: ogni triangolo prende la media dei suoi tre
  vertici. L'alfa della texture non si legge; un'immagine che non si
  decodifica lascia il colore base.
- **Modelli pesanti**: il file può avere fino a 300 000 triangoli; sopra i
  20 000 il modello si semplifica fondendo i vertici della stessa cella di
  una griglia sulla sua scatola (la più fitta che sta nel tetto, cercata
  per bisezione). `GlbModel.sourceTriangles` dice quanti erano.
- **In piedi**: un avatar con la scatola più alta in z che in y si gira di
  un quarto attorno a x (i personaggi esportati con z in alto).
- **Tutte le stanze**: sopra la stanza, una card per stanza col suo
  disegno fermo dalla vista di Home (guscio, oggetti, agenti, aspetto e
  sfondo suoi), nome, progetto, quanti agenti e oggetti; quella in cui si
  è ha il bordo pieno e «Sei qui». Un clic entra, Esc o «Chiudi» torna.
  Le card sono le più grandi che fanno stare tutte le stanze sullo
  schermo; oltre, si scorre.

Riprova coi sette modelli: tutti letti. BrainStem (61 666 → 19 883
triangoli), Michelle (28 106 → 19 965, con la sua texture) e Xbot
(49 112 → 19 763) semplificati; CesiumMan e Soldier coi colori della
texture. Resta la posa del file (a T): le animazioni non si leggono.

### Pannelli vivi alle pareti (2026-12-09)

- **Cosa sono**: un `WallPanel` mostra un widget della plancia (lo stesso
  `TileType.builder`, alla sua misura minima, rimpicciolito a stare nel
  pannello) su una delle tre pareti. Il Core no: è già al centro.
- **Dove stanno**: la parete la dice `Placement.rotY` (fondo 0, sinistra
  +π/2, destra −π/2); `hugWall` tiene il pannello appoggiato, dentro gli
  spigoli, sopra i 40 cm dal pavimento. Misure: largo `width` × scala,
  alto 0,6 volte, spesso 6 cm; il validatore usa queste per le
  compenetrazioni, quindi due pannelli non si sovrappongono.
- **Disegno**: non un solido ma un widget, steso sui quattro angoli
  proiettati con una trasformazione prospettica (`quadTransform`), fra il
  guscio della stanza e gli oggetti lontani: gli oggetti gli passano
  davanti. Solo da guardare (niente tocchi né focus dentro); per Orca è
  «Pannello: <nome>».
- **Modifica**: dal Catalogo, scheda Forme, una riga per widget; nasce
  sulla parete di fondo nel primo posto libero (`wallSpot`). Frecce e
  trascinamento lo fanno scorrere sulla parete (`hitWall`), «Ruota» lo
  porta in mezzo alla parete accanto, più grande/più piccolo come gli
  altri oggetti.
- **Limiti**: otto pannelli disegnati per stanza (il tetto di prima); in
  «Tutte le stanze» le card non li mostrano ancora.

### Lo strumento dell'agente, come è costruito (2026-12-09, M3)

- **Strumento** `workspace3d` (`ToolType.room`), offerto alla chat quando
  la stanza è accesa. `describe` rende la stanza in parole (oggetti con
  id, posto, misure; quelli della persona segnati con `*`; widget
  disponibili per i pannelli; proposte in attesa). `propose` prende un
  elenco JSON di modifiche piatte (`add`, `panel`, `move`, `color`,
  `rename`, `remove`) e una frase di motivo.
- **Niente scritture**: la proposta è un file in `proposals/<id>.json`
  della stanza aperta. Al più 5 in attesa, 24 modifiche l'una, 16 000
  caratteri; il validatore unico la prova con `fromAgent` (niente
  postazioni, niente oggetti bloccati, niente compenetrazioni) e l'errore
  torna al modello in chiaro, così si corregge.
- **Di chi è cosa**: l'agente tocca solo gli oggetti nati dai suoi
  strati; uno della persona risponde «belongs to the user».
- **Revisione**: pulsante «Proposte» in testata (col numero, visibile
  solo se c'è qualcosa). Ogni proposta è una card con motivo, motore e
  modello, e una riga per modifica; «Accetta» la rivalida sulla stanza
  di adesso (se la stanza è cambiata lo dice e non applica) e ne fa uno
  strato dell'agente sotto quello della persona; «Rifiuta» toglie il
  file. Sotto, «Contributi dell'agente»: un interruttore e «Togli» per
  strato. Ctrl+Z non annulla un «Accetta»: si toglie il contributo da lì.
- **Confine fra le aree**: l'area AI conosce solo l'interfaccia
  `RoomDesk`; la stanza la riempie (`roomDeskSyncProvider`). Stanza in
  sola lettura = lo strumento rifiuta.
- **Da fare**: prova dal vivo con Qwen sul PC; lo stesso strumento dal
  gateway MCP; modelli `.glb` della libreria nelle proposte.

