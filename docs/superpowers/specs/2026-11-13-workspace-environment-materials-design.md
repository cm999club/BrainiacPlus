# Ambiente, sfondo e materiali della stanza — design

Data: 2026-11-13 · Branch: `feat/workspace-office` · Stato: **un primo pezzo
costruito il 2026-12-08** (sotto), il resto solo piano. Piano: `docs/superpowers/plans/2026-11-13-workspace-environment-materials.md`.
Spec madre: `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`;
concorrenti e scelte precedenti: `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`.

## Primo pezzo costruito (2026-12-08)

Costruito, in forma ridotta rispetto a E1 e a E4.1:

- **Temi pronti** al posto del pannello «Stanza…»: `RoomLook`
  (`render/room_look.dart`) porta cielo, luce coi suoi colori, colori del
  guscio, foschia e ombre di contatto. Quattro temi: Plancia (la stanza di
  prima, stesso fotogramma al byte), Neon cosmico, Notte, Studio. Si
  scelgono dal menu con la tavolozza in testata.
- **Dove sta la scelta**: nelle preferenze (`workspace3d_look_v1`), come
  la qualità. **Non** nell'entità bloccata `room.environment` di questa
  spec: quindi niente Ctrl+Z sul tema e niente tema nei file condivisi.
  Portarla nella scena resta il passo E1 vero, con la palette e le misure.
- **Cielo** (`render/room_backdrop.dart`): sfumatura, nubi e 1100 stelle
  fisse all'infinito, che girano con la camera. Nessuno shader.
- **Ombre**: un'ellisse sfumata per oggetto sul pavimento, spente in
  «Essenziale» e sotto i fantasmi. **Foschia**: per triangolo, verso il
  colore del tema.
- **`.glb`** (E4.1): `alphaMode` (domanda 4: fatto, un modello «opaco» con
  alfa < 1 ora è pieno), `emissiveFactor`, `KHR_materials_unlit`,
  `COLOR_0` (media dei tre vertici per triangolo, niente Gouraud).

Non costruito: `MaterialSpec`, palette, misura della stanza, motivi e
immagini, metallo/ruvidità, texture.

## Intento

L'utente ha chiesto: «Aggiungi anche sfondo, aggiungi anche materiali, come
sono gestiti su Blender tipo, migliora, crea. Un piano, poi lo eseguiremo
quando avremo crediti». Prima aveva chiesto di personalizzare l'ambiente
(pavimento, pareti, luce, misura della stanza, temi) e aveva notato che
l'import dei `.glb` è difficile da trovare.

La stanza di oggi ha **un solo aspetto**: guscio fisso (8 × 8 m, pareti di
3,2 m di vetro scuro, griglia indaco), una luce fissa, il colore piatto della
`Scaffold` dietro a tutto, e oggetti colorati solo coi token del tema. Questo
giro dà alla persona **un ambiente suo** (sfondo, luce, pavimento e pareti,
misura, temi) e **materiali veri** alla maniera di Blender (colore,
ruvidità, metallo, luce propria, trasparenza, motivi, immagini, una
libreria), dentro i limiti onesti del disegno R1 su Canvas, con un formato
che R2 (`flutter_scene`) potrà leggere uno a uno.

### Obiettivi
- Uno **sfondo** scelto: tinta unita, sfumatura, cielo che segue la camera,
  stelle, un'immagine della persona.
- Una **luce** scelta: preset Giorno · Sera · Notte · Studio, più
  direzione, intensità, luce d'ambiente e «bande» (stile cartone).
- **Pavimento e pareti** scelti: materiale, opacità delle pareti (da vetro
  a pieno), griglia sì/no, poi motivi (parquet, piastrelle, intonaco,
  cemento) e immagini.
- **Misura della stanza** fra misure fisse (6 × 6, 8 × 8, 10 × 10; pareti
  2,8 o 3,2 m).
- **Temi**: un clic applica sfondo + luce + guscio insieme, un Ctrl+Z li
  toglie insieme.
- **Materiali** per oggetto e per parte (arredi, scrivanie delle
  postazioni), ispirati al Principled BSDF ma **chiusi e sicuri**, con una
  libreria di preset e i materiali di «Il mio catalogo».
- **Import dei `.glb` migliore**: trasparenza giusta, luce propria, metallo
  e ruvidità, colori dei vertici, normali lisce, texture del colore cotte.
- **«Importa…» raggiungibile da ogni scheda del Catalogo.**

### Non obiettivi (per ora)
- Un editor a nodi. La pila di Spline/lamina e i preset bastano per la
  sensazione «come Blender»; i nodi in R1 sarebbero cursori che non fanno
  niente.
- PBR per pixel, ombre, riflessi veri, normal map, HDRI che illumina,
  oggetti emissivi che illuminano la stanza: sono **R2** (sezione «Cosa
  aspetta R2»).
- Condividere un tema o un ambiente intero come file (la condivisione resta
  quella della creazione singola, `.brainiac3d.json`).
- L'agente che propone temi o materiali: arriva con M3 (strumento
  `workspace3d`), con la stessa revisione riga per riga.

### Anti-obiettivi
- **Una stanza vecchia che cambia aspetto da sola.** Senza scelte, tutto
  resta identico al byte nelle PNG di oggi.
- **Una build vecchia che perde la stanza** leggendo dati nuovi (vedi
  «Compatibilità»): mai un valore nuovo in un enum che c'è, mai un campo
  nuovo in `Finish`.
- **Un colore libero che imita uno stato dell'ufficio** (ambra «ti aspetta»,
  verde «finito», rosso «fermo»).
- **Un'immagine della persona che diventa una bomba** (decompressione,
  percorsi, collegamenti simbolici) o un percorso che sparisce.
- Una dipendenza nuova, un `shaders:` in `pubspec.yaml`, un upgrade di
  Flutter: nessuno senza l'ok dell'utente. **Questo piano non ne chiede.**
- Cursori che non cambiano niente sullo schermo (IOR, trasmissione,
  subsurface, coat, sheen in R1).

## Fatti che vincolano (verificati nel codice il 2026-11-13)

- **Luce, un posto solo.** `_light = Vec3(0.4, 1, 0.6).normalized()`
  (`render/room_frame.dart:61`); `_lambert` e `_lit`
  (`room_frame.dart:320-331`): `k = clamp(0.35 + 0.65·lambert + 0.5·emissive, 0, 1.2)`
  moltiplica r, g, b; l'alfa resta quella della base. Niente speculare,
  niente colore della luce, niente ombre.
- **Le cache cuociono la luce.** `_Mesh.of` salva `lightFront`/`lightBack`
  per triangolo dalla luce fissa (`room_frame.dart:453-455`); la mesh
  tipizzata vive in un `Expando _typed` per identità della lista dei
  triangoli (`:491-493`); i colori illuminati in **uno** slot per mesh,
  chiave `(base, emissive, fileColors)` (`:475-488`), senza la luce. Una
  luce che cambia deve entrare nella chiave.
- **Il colore di un triangolo si decide in tre strade** di `buildRoomFrame`:
  parti delle postazioni (`_partLook`, `:350-363`, la tinta di stato solo
  sui ruoli del corpo `kBodyRoles`), parti degli arredi (`tokenArgb[part.token.index]`),
  forme e modelli (`entityLookOf`, `Finish` sopra i colori del file).
- **Uscita del fotogramma**: posizioni `Float32List` (6 per triangolo, in
  pixel) e colori `Int32List` (3 ARGB per triangolo, oggi uguali), una
  `ui.Vertices.raw` e una `drawVertices(…, BlendMode.srcOver, Paint())` per
  lato (`render/scene_painter.dart:125-130`). Niente `textureCoordinates`,
  niente shader. **Solo l'uscita** ha tre colori per triangolo: `lit()`
  cuoce **un** colore per triangolo (davanti/dietro), il buffer di lavoro
  `FrameBuffers._color` ne tiene uno per candidato e il taglio al piano
  vicino (Sutherland–Hodgman, `room_frame.dart:970-1013`) crea vertici
  nuovi senza colore. Gouraud vuole quindi: tre colori in `lit()` e nel
  buffer di lavoro, e il colore interpolato nel taglio (E4.2).
- **Le mesh sono per istanza di entità** (`Expando` su `SceneEntity`, in
  spazio stanza, `room_frame.dart:68-175`): un'entità copiata (una
  modifica, o un'anteprima fatta copiando l'oggetto) rifà le sue mesh; un
  `.glb` da 20 000 triangoli le rifà a ogni copia.
- **`SceneComponent` è `sealed`** (`components.dart:49`): ogni sottoclasse
  sta in `components.dart` e ogni `switch` esaustivo (es. `r1Support` in
  `shape_mesh.dart:66`, il validatore) guadagna il caso.
- **La stanza base ha un solo oggetto, `core`**, e il codice lo tratta per
  nome: `validator.dart:271` e `:673` (`objectsIn = entities.length - 1`),
  `workspace3d_screen.dart:2933` e `:3458` (la card della stanza vuota).
- **`Finish` non si disegna su arredi e postazioni** (`entityLookOf`
  restituisce null, le parti hanno i loro token) e «Colore…»/C li
  rifiuta (`workspace3d_screen.dart:1062-1069`).
- **La trasparenza funziona già** per triangolo: ordine dal fondo stabile e
  `srcOver` (segnaposto a 0,6, fantasmi a 0,45). Ne eredita gli errori del
  pittore (ordine per centroide, nessuno z-buffer).
- **Il guscio non è scena**: `RoomPainter` (`render/room_painter.dart:140-175`)
  riempie ogni faccia con `HudTheme.panel` (pavimento 0,85, pareti 0,55),
  griglia indaco 0,18, bordi violetSoft 0,35; `shouldRepaint` guarda solo la
  camera e l'umore (`:256-258`). L'alone del Core usa già un
  `ui.Gradient.radial` con una matrice sul piano del pavimento, ma
  **affine** (senza parte prospettica). Le facce si scartano se non
  guardano la camera: da fuori le pareti non si disegnano.
- **Viste fisse tarate sull'8 × 8**: «Dall'alto» a 22 m con `fovY 0.5`
  (`render/room_views.dart:34-40`, «tutto il pavimento nello schermo»),
  `OrbitCamera.home` a 7,5 m.
- **Lo «sfondo» di oggi** è `Scaffold(backgroundColor: HudTheme.background)`
  (`screens/workspace3d_screen.dart:2866`, opaco perché la finestra è
  trasparente): si vede sopra le pareti, dal lato aperto e attraverso le
  pareti di vetro.
- **Misura costante**: `kRoomHalf = 4.0`, `kRoomHeight = 3.2`
  (`scene/base_room.dart`), usate da editing, validatore, guscio; la camera
  ha `minDistance 4.5`, `maxDistance 11` (`render/room_camera.dart:55-56`).
- **Colori**: `HudToken {accent, indigo, violet, violetSoft, amber, ok, danger, panel}`
  (`scene/components.dart:26`, «mai un esadecimale»); i valori arrivano al
  disegno come `kHudTokenArgb` iniettato in `RoomFrameCache`
  (`render/scene_painter.dart:33`, `workspace3d_screen.dart:248`). La
  guardia della palette non vede gli esadecimali in `workspace3d`: la regola
  è di disegno, non un test.
- **Formato, cosa è sicuro**: un `kind` sconosciuto diventa
  `UnknownComponent`, conservato e riscritto intero
  (`components.dart:60-77, 492-509`; precedente: `Furniture`, nessun salto
  di schema). Un id bloccato (`core`, `room.*`, `scene/entity.dart:14`) in
  uno strato che non è la base si **salta con un avviso**
  (`scene/layers.dart:244`), non rompe niente. Un file nuovo dello store
  con la sua `schemaVersion` (precedente: `catalog.json`) è ignorato dalle
  build vecchie.
- **Formato, cosa NON è sicuro**: un valore nuovo in un enum che c'è
  (`enumFromJson` lancia, lo store rinomina lo strato in `.bad-<ms>` e la
  stanza riparte senza: `data/workspace_store.dart:188-200`); un campo nuovo
  in `Finish` (`Finish._fromJson` legge solo `token` ed `emissive`: una build
  vecchia lo **perde** al primo salvataggio); un'op nuova (sola lettura); una
  `schemaVersion` sopra 2 (sola lettura).
- **Il lettore `.glb`** tiene solo `baseColorFactor` (un ARGB per primitiva,
  alfa compresa) e `doubleSided` (`assets/glb_reader.dart:399-418`);
  ignora `alphaMode` (un OPACO con alfa < 1 oggi si disegna trasparente:
  **bug in attesa**), luce propria, metallo/ruvidità, texture e UV,
  `COLOR_0`, `NORMAL` (le normali si rifanno dal verso, sempre piatte).
  Limiti: 32 MB, 20 000 triangoli, 1024 primitive; immagini con `uri`
  rifiutate, quelle incorporate passano e si ignorano; **qualunque**
  `extensionsRequired` si rifiuta (`glb_reader.dart:190-199`, nessun
  elenco di ammesse).
- **Una creazione condivisa** arriva fino a 48 MB (`kShareMaxBytes`,
  `data/share_file.dart:38`) e in testa ha `"format": "brainiac3d"`
  (`kShareFormat`).
- **Qualità**: una tabella sola `kRoomTiers` (`render/room_quality.dart:80-84`),
  `RoomTierSpec` con fps e spicchi; «navigazione leggera» usa le forme
  essenziali mentre la camera si muove. Ogni manopola di costo nuova è una
  colonna lì.
- **Il fotogramma si rifà a ogni passo di camera** (`sameFrameInput`
  comprende la camera): un termine che dipende dalla vista costa solo il
  giro interno, senza invalidare cache.
- **Banchi**: `tool/workspace3d_bench.dart` (CPU, Dart puro, scene
  `vuota|affollato|dodici|tetto|arredi`, `--tier`, `--light-nav`) e
  `tool/workspace3d_frames_bench.dart` (`--profile`, UI/raster p50/p90,
  `over_16ms`). Ultime misure (2026-11-12): `affollato` 215 µs p50,
  `dodici` 531 µs; orbita UI/raster p50 0,8/1,0 ms, `over_16ms` 0.
- **Import oggi**: «Importa un modello .glb…» solo nella scheda «Modelli»
  (`widgets/room_panels.dart:510`), «Importa una creazione…» solo in «Il mio
  catalogo» (`:578`). Le schede sono `CatalogTab {stations, shapes, mine, models}`
  (`:306-310`).

## Cosa la persona può cambiare, e come si vede

### Il pannello «Stanza…»
Un pulsante **«Stanza…»** nella testata della stanza (accanto a «Catalogo»
ed «Elenco»; sotto i 640 px solo il segno, il nome nel suggerimento), che
apre un `RoomDialog` largo (`RoomDialogSize.wide`) con la riga di schede in
`top`: **Tema · Sfondo · Luce · Pavimento e pareti · Misura**.

- **Anteprima dal vivo**: ogni scelta si vede subito nella stanza dietro al
  dialogo (il dialogo non ha blur, la stanza resta visibile). È un
  **ambiente di passaggio** tenuto dallo schermo, non scritto: «Annulla», Esc
  o ✕ (con «Scartare le modifiche?» se la bozza è cambiata) lo tolgono e la
  stanza torna com'era al byte. *Scelta di Claude su delega (2026-11-13)*:
  l'ambiente è un oggetto solo, quindi un «colore di passaggio» qui costa
  poco (a differenza del Colore di un oggetto, rimandato nel giro dei
  dialoghi).
- **«Applica»** (primaria, con icona) scrive **una** op
  (`SetComponent(room.environment, RoomEnvironment)`); un Ctrl+Z la toglie
  tutta; l'esito dice «Stanza: tema «Loft». Ctrl+Z la riporta com'era.».
  Un'applicazione che non cambia niente non scrive op e non dice niente.
- A sinistra nella riga delle azioni: **«Com'era all'inizio»** (rimette
  l'ambiente di serie, che è quello di oggi) — una rimozione secondaria,
  testo bianco col segno rosso.
- **Tema**: tessere con un'anteprima piccola (disegnata da R1 offscreen su
  una stanza minima, come l'anteprima del Corpo) e il nome. Scegliere un tema
  riempie le altre schede; cambiarne una dopo dice «Tema: personalizzato».
- **Sfondo**: chip del tipo (Plancia · Tinta unita · Sfumatura · Cielo ·
  Stelle · Immagine), poi i controlli del tipo: colori dalla palette, verso
  della sfumatura, densità e «si muove con la camera» delle stelle,
  «Scegli un'immagine…» e «Adatta / Panorama».
- **Luce**: preset (Giorno · Sera · Notte · Studio · Plancia), poi
  «Da dove» (due cursori: giro intorno e altezza, in gradi, con le parole
  «da destra, alta»), «Intensità», «Luce d'ambiente» (quanto e di che
  tinta), «Bande» (Morbida · 2 · 3 · 4).
- **Pavimento e pareti**: un materiale per il pavimento e uno per le pareti
  (le tessere della libreria, sezione «Materiali»), «Pareti» (Vetro ·
  Velate · Piene, cioè opacità 0,35 · 0,55 · 1), «Griglia» sì/no, «Bordi»
  sì/no.
- **Misura**: chip «6 × 6 m · 8 × 8 m · 10 × 10 m» e «Pareti 2,8 m · 3,2 m».
  Una misura in cui qualcosa non entra è **spenta col perché** e l'elenco
  degli oggetti che resterebbero fuori («Scaffale esce dalla stanza di
  0,4 m»), con «Mostrali» che li seleziona. Niente spostamenti automatici
  (*Scelta di Claude su delega (2026-11-13)*: la camera e gli oggetti non si
  muovono da soli sotto le mani della persona).

### Il materiale di un oggetto
- **«Materiale…»** nel menu «Altro» della barra di modifica e nel menu
  dell'oggetto (scorciatoia **M** se libera nella stanza: il task controlla).
  «Colore…» e il ciclo del tasto C restano com'erano: sono la via breve.
- Il dialogo «Materiale di «Cubo»» (`RoomDialogSize.wide`), costruito come le
  **Material Properties** di Blender: in `aside` una **sfera di anteprima**
  disegnata da R1 con la luce della stanza (come l'anteprima del Corpo); nel
  corpo:
  1. **Slot** (solo per arredi e postazioni): chip «Tutto · Parte 1 … 8» per
     un arredo, «Scrivania · Sedia · Schermo · Tastiera» per una postazione.
     Il corpo dell'agente **non** ha materiali: porta la tinta di stato.
  2. **Preset**: le tessere della libreria («Materiali» e «Il mio
     catalogo»), naturali prima, poi i colori del tema.
  3. **Colore**: la palette naturale e i token del tema, in due gruppi detti
     («Naturali», «Del tema»).
  4. **Superficie**: «Ruvidità» (Lucida ↔ Opaca), «Metallo» (No ↔ Sì),
     «Trasparenza» (0 ↔ 90 %).
  5. **Luce propria**: colore e «Forza» (0 ↔ 1; 1 = senza ombra, come
     l'Emission Strength 1 di Blender).
  6. **Motivo** (E3): Nessuno · Scacchi · Righe · Mattoni · Sfumatura ·
     Venature · Granito, col secondo colore e la scala.
  7. **Immagine** (E3): «Stampa un'immagine…» su cubi e piani.
- Riga delle azioni: a sinistra «Prendi da…» (contagocce: il prossimo clic
  su un oggetto copia il suo materiale) e «Togli il materiale»; a destra
  «Annulla» e «Applica». Anteprima dal vivo sulla sfera **e** sull'oggetto
  (colore di passaggio del solo oggetto scelto, tolto con Annulla/Esc).
- **Scheda «Materiali»** nel Catalogo (dopo «Modelli»): le tessere a sfera
  dei preset e dei materiali della persona; toccarne una con un oggetto
  scelto lo applica (op sola, Ctrl+Z), senza oggetto dice «Scegli prima un
  oggetto.». «Salva in «Il mio catalogo»…» dal dialogo del materiale.

### «Importa…» da ogni scheda
*Scelta di Claude su delega (2026-11-13)*: un pulsante **«Importa…»** nella
riga delle schede del Catalogo (`top` del guscio, sempre in vista in ogni
scheda) apre **un** selettore di file che accetta `.glb` e `.brainiac3d.json`
(e, da E3, immagini per lo sfondo e le stampe: quelle si scelgono dal loro
pannello, non da qui). Il file si riconosce dall'intestazione (`glTF` in
testa per un `.glb`, un oggetto JSON con `"format": "brainiac3d"` per una
creazione), non solo dal nome, e va al flusso che c'è già, che applica il
suo tetto (32 MB il `.glb`, 48 MB la creazione): il selettore legge al più
48 MB + 1 byte, e solo da un file regolare (non FIFO né dispositivo). I due
pulsanti di oggi restano nelle loro schede. La card della stanza vuota e
l'Elenco vuoto dicono «Importa…» col nome del pulsante. Motivo: l'utente non
lo trovava; un punto fisso in testa vale più di due pulsanti in fondo a due
liste.

## Il modello dei dati

### `MaterialSpec` (Dart puro, `scene/material.dart`)
Un valore, non un componente: lo usano il componente `SceneMaterial`, l'ambiente
(pavimento, pareti) e la libreria. Ispirato al Principled BSDF e ai campi
core di glTF PBR, **chiuso**:

| Campo | Tipo e limiti | Predefinito | glTF / Blender | R1 |
|---|---|---|---|---|
| `color` | `PaletteRef` (nome di una voce della palette, vedi sotto) | `indigo` del tema | baseColorFactor / Base Color | colore di base |
| `roughness` | 0..1 | 1 | roughnessFactor / Roughness | larghezza e forza del lucido finto |
| `metallic` | 0..1 | 0 | metallicFactor / Metallic | tinge il lucido col colore, scurisce il diffuso |
| `opacity` | 0,1..1 | 1 | alpha (`BLEND` sotto 1) / Alpha | alfa del triangolo |
| `emission` | `PaletteRef?` | nessuno = il colore | emissiveFactor / Emission Color | verso cui la luce propria spinge |
| `emissionStrength` | 0..1 | 0 | KHR_materials_emissive_strength / Emission Strength | `out = lit·(1−s) + emission·s`: a 1 senza ombra, uguale con ogni luce (non l'`emissive` additivo del `Finish`, che resta com'è al bit) |
| `r1` | blocco facoltativo: `pattern` (E3), `image` (E3) | assente | — (stilizzazione R1) | motivo e stampa |

- JSON: solo i campi diversi dal predefinito; **un campo sconosciuto si
  conserva** (`extra`, riscritto intero) e **un nome di palette sconosciuto
  si legge come il predefinito con un avviso ma si riscrive com'era**: così
  una palette più lunga domani non rompe nessuno (*Scelta di Claude su
  delega (2026-11-13)*: niente enum nel formato dei materiali, nomi in
  stringa con un elenco chiuso nel codice).
- `r1` sta in un blocco a parte perché R2 lo ignorerà o lo tradurrà: i
  campi core restano quelli di glTF, così R2 legge lo stesso JSON.
- IOR, trasmissione, subsurface, coat, sheen, anisotropia **non ci sono**:
  in R1 non si vedrebbero. Dal `.glb` si leggono solo per dire «lasciato»
  nella card del modello.

### La palette (`scene/palette.dart` + valori nel tema)
*Scelta di Claude su delega (2026-11-13)*: **niente RGB libero**, una
**palette chiusa più larga**: gli otto `HudToken` (col loro nome) più ~24
voci naturali con nomi italiani (legno chiaro, noce, rovere, pietra,
ardesia, cemento, sabbia, terracotta, carta, lino, lana grigia, salvia,
bosco, petrolio, notte, ottone, rame, acciaio, ferro, vetro fumé, latte,
carbone, crema, bordeaux). I valori ARGB vivono **lato tema** in una tabella
(`kPaletteArgb`, accanto a `kHudTokenArgb`) iniettata in `RoomFrameCache`
come oggi: nel formato c'è solo il nome. Motivo: la regola «mai un
esadecimale» (`components.dart:25`, spec madre) resta vera per la scena; i
colori naturali possono cambiare tono domani senza migrare niente.
- **Guardia degli stati** (`palette_guard_test.dart`): ogni voce naturale
  dista in OKLab almeno ΔE 0,08 da `amber`, `ok` e `danger` del tema (i
  soli token che `StatusTint` usa), così nessun materiale si legge come «ti aspetta»,
  «finito» o «fermo». I tre token di stato restano scegliibili ma **dopo e
  detti** («Ambra (come «ti aspetta»)»), come in «Colore…» oggi.
- La guardia della palette dell'app non vede gli esadecimali in
  `workspace3d`: la nuova guardia conta, file per file, i letterali di
  colore (`Color(0x…)` e `0x` + 8 cifre che non sono maschere né numeri
  magici) contro un elenco esatto: oggi `room_dialog.dart` 2,
  `glb_reader.dart` 1 (il grigio di serie); poi `palette_argb.dart` e le
  tabelle delle texture del guscio. Le maschere (`0xffffffff`) e i
  numeri magici (`glTF`, FNV) non contano.

### Il componente `SceneMaterial` (kind `material`, `scene/components.dart`)
Il nome della classe non è `Material` per non scontrarsi col widget di
Flutter nei file che importano entrambi.
```
SceneMaterial { base: MaterialSpec?, slots: Map<String, MaterialSpec> }
```
- `base` vale per tutto l'oggetto; `slots` per le parti: `"1".."8"` per un
  arredo (`"1"` = `Furniture.parts[0]`), `desk`, `seat`, `monitor`,
  `keyboard` per una postazione, `"f0".."f31"` per i materiali del file di
  un modello (E4, `materialIndex` da 0). Al massimo 32 slot. Uno slot che
  l'oggetto non ha si conserva e si ignora.
- **Ruoli di una postazione** (`kStationSlotRoles`): `desk` = `desk`,
  `deskLeg`; `seat` = `seat`, `chairBack`, `chairColumn`, `chairFoot`;
  `monitor` = `monitor`, `monitorStand`; `keyboard` = `keyboard`. Ogni
  altro ruolo (il corpo `kBodyRoles` **e** gli accessori `antenna`,
  `antennaTip`, `emitter`, `glasses`, `headphones`, `visor`) non prende mai
  un materiale, nemmeno da `base` («Tutto» = i quattro slot).
- **Ordine** nel disegno: slot di `SceneMaterial` → `SceneMaterial.base` → `Finish` →
  colori del file → predefinito. La tinta di stato del corpo resta sopra a
  tutto e solo sul corpo.
- **Accanto, un `Finish` col token più vicino** (OKLab, esclusi `amber`,
  `ok` e `danger`: un legno non diventa mai «ti aspetta») e la luce propria,
  **solo su forme e modelli** (su arredi e postazioni un `Finish` non si
  disegna: una build vecchia mostra i colori delle parti di prima):
  scritto nella stessa op (un `GroupOp` di due `SetComponent`), così una
  build vecchia, che vede `material` come sconosciuto, mostra un colore
  sensato invece dell'indaco. *Scelta di Claude su delega (2026-11-13)*.
- **«Colore…» e il tasto C su un oggetto con materiale** cambiano
  `base.color` **e** il `Finish` accanto nello stesso `GroupOp` (se no il
  materiale coprirebbe il cambio e il tasto sembrerebbe rotto). Su arredi
  e postazioni restano rifiutati come oggi: lì il colore passa da
  «Materiale…» (o «Corpo…» per il corpo).
- **Inline, non collegato.** *Scelta di Claude su delega (2026-11-13)*: un
  materiale applicato è una **copia** (come l'Asset Browser di Blender in
  «Append»), non un riferimento a un datablock condiviso. Motivo: con i
  riferimenti servono il conto degli utenti, «Rendi unico», gli orfani nella
  condivisione e nello strato dell'agente: tanto lavoro per un guadagno
  (cambiare dieci sedie in un colpo) che «Prendi da…» e la scelta multipla
  dell'Elenco danno lo stesso. Il nome del preset si ricorda
  (`MaterialSpec.from`, solo per dire «da «Rovere»» nel pannello).
- Validatore: numeri finiti nei limiti, al massimo 16 slot, nomi di slot
  `^[a-z0-9]{1,12}$`, un `image` che punta a un'impronta della libreria.
- Condivisione: `.brainiac3d.json` porta il componente così com'è; le
  immagini (E3) dentro, in base64, coi limiti delle immagini.

### L'ambiente (kind `environment`, entità `room.environment`)
```
RoomEnvironment {
  background: Background,      // plancia | solid | gradient | sky | stars | image
  light: LightSpec,            // preset, azimuth, elevation, intensity,
                               //   ambient, ambientColor, bands
  floor: MaterialSpec, walls: MaterialSpec,
  wallOpacity: double,         // 0,35 · 0,55 · 1
  grid: bool, edges: bool,
  size: RoomSize,              // s6 | s8 | s10 come stringa, height 2.8 | 3.2
  theme: String?,              // il nome del tema, solo per dirlo
}
```
- **Dove**: un'entità bloccata **`room.environment`** messa dalla stanza base
  (`kBaseRoom`) senza posto né forma; la persona la cambia con
  `SetComponent`/`RemoveComponent` del solo kind `environment`. Una sola
  eccezione scritta alla regola degli id bloccati, in `resolveLayers` e nel
  validatore: «lo strato della persona può scrivere `environment` su
  `room.environment`; gli strati dell'agente no (fino a M3)».
  *Scelta di Claude su delega (2026-11-13)*, contro le due alternative:
  - un `environment.json` a parte sarebbe fuori dal Ctrl+Z e dalla storia;
  - un'entità non bloccata comparirebbe nell'Elenco di una build vecchia
    come un oggetto senza nome, cancellabile.
  Con l'id bloccato, una **build vecchia** salta l'op con un avviso
  (««room.environment» è bloccato») e mostra la stanza di oggi: niente
  sola lettura, niente `.bad-<ms>`, l'op resta nel file e torna quando si
  riapre con la build nuova. Il piano lo prova con una fixture letta dal
  codice di **prima** della modifica (E1, task 1). Due prezzi accettati e
  detti: la build vecchia mostra a ogni apertura «Modifica saltata:
  «room.environment» è bloccato»; e il suo Ctrl+Z, se l'ultima op è
  quella dell'ambiente, la toglie senza che niente cambi sullo schermo.
- **`room.environment` non è un oggetto**: senza posto né forma, ma
  conterebbe per i tetti (`objectsIn`), spegnerebbe la card della stanza
  vuota e passerebbe dai controlli del validatore. Ogni posto che oggi
  dice `id == 'core'` per «la stanza, non un oggetto» passa a un aiuto
  solo, `isRoomFixture(id)` (`core` e `room.*`).
- **Dove vivono le classi**: i valori (`Background`, `LightSpec`,
  `RoomSize`, `MaterialSpec`) in `scene/environment.dart` e
  `scene/material.dart`; i due componenti `RoomEnvironment` e
  `SceneMaterial` in `components.dart` (la gerarchia è `sealed`).
- **Senza componente = l'ambiente di oggi** (`RoomEnvironment.plancia`), al
  byte: le PNG di oggi non cambiano.
- Tutti i campi enum-simili sono **stringhe con elenco chiuso** e lettura
  tollerante (valore sconosciuto → predefinito + avviso + riscritto com'era),
  per la stessa ragione della palette.
- **Nessun salto di `schemaVersion`**: kind nuovo, nessuna op nuova (il
  `GroupOp` c'è dalla 2).

### La libreria e «Il mio catalogo»
- **Preset di serie** (codice, `scene/material_presets.dart`): Rovere, Noce,
  Legno chiaro, Metallo spazzolato, Ottone, Rame, Vetro, Vetro fumé,
  Plastica opaca, Plastica lucida, Tessuto, Lana, Pietra, Ardesia, Cemento,
  Carta, Neon (luce propria 1), Ologramma (accento, trasparenza 50 %, luce
  propria 0,6), più uno per ogni token del tema.
- **Materiali e temi della persona**: un file nuovo dello store,
  `~/.brainiac/workspace3d/styles.json` con `schemaVersion: 1`,
  `materials: [{id, name, savedAt, spec}]` e `themes: [{id, name, savedAt, environment}]`,
  scritto solo da `WorkspaceStore` (temporaneo + rename, `.bad-<ms>`,
  symlink = sola lettura), letto voce per voce come `catalog.json` (una voce
  rotta si salta con un avviso e il file si mette da parte prima di
  riscriverlo). Tetto: 64 materiali, 16 temi. *Scelta di Claude su delega
  (2026-11-13)*: un file a parte e non voci nuove in `catalog.json`, perché
  una build vecchia riscriverebbe il catalogo con i soli `items` e
  **perderebbe** i materiali.
- Nel Catalogo, la scheda «Materiali» e la sezione «Temi» del pannello
  «Stanza…» mostrano prima quelli di serie, poi quelli della persona (con
  «Rinomina…» e «Togli da «Il mio catalogo»» dal loro menu).

## Lo sfondo
| Tipo | Come si disegna in R1 | Costo |
|---|---|---|
| **Plancia** (di serie) | `HudTheme.background` pieno, com'è oggi | zero |
| **Tinta unita** | una voce della palette, `drawRect` | zero |
| **Sfumatura** | 2-3 colori, verticale o radiale, `ui.Gradient` su `drawRect` | zero |
| **Cielo** | sfumatura con l'orizzonte che **segue il pitch** della camera (riga dell'orizzonte proiettata), colori dal preset di luce | O(1) |
| **Stelle** | punti con seme fisso (≤ 600), `drawRawPoints`, spostati col yaw per la parallasse, in una `Picture` rifatta solo a ridimensionamento | ~0,05 ms |
| **Immagine** | file della persona (sezione «Sicurezza»), «Adatta» (cover) o «Panorama» (un rettangolo `ImageShader` spostato col yaw, ripetuto in orizzontale); niente correzione sferica in R1 | 1 `drawRect` |

- Uno strato nuovo **in fondo allo `Stack`** della stanza, prima di
  `roomLayer` (`workspace3d_screen.dart:3651-3700`); la `Scaffold` resta opaca
  con lo stesso colore (la finestra è trasparente).
- **Lo sfondo tinge la luce d'ambiente** (come il World di Blender): con
  «Cielo» o un preset, `ambientColor` viene dallo sfondo se la persona non
  l'ha scelto.
- Le pareti mostrano lo sfondo attraverso il loro vetro; con «Piene» no.
- Uno skybox equirettangolare vero o un cubo di cielo chiedono un fragment
  shader (`shaders:` nel pubspec: **chiedere**) o R2. Non in questo piano.

## La luce
- `LightSpec {preset, azimuth, elevation, intensity, ambient, ambientColor, bands}`;
  `Plancia` è esattamente quella di oggi (direzione `(0.4, 1, 0.6)`,
  ambiente 0,35, diffusa 0,65, bianca, morbida): con lei i colori escono
  identici al bit. Per questo `azimuth`/`elevation` sono **null** di serie
  = il vettore di oggi esatto (in gradi sarebbero ≈ 33,69° e ≈ 54,20°,
  numeri tondi che non darebbero lo stesso bit; il pannello li mostra
  tondi), e `_lit` tiene lo stesso ordine dei conti
  (`ambient + diffuse·l + 0,5·emissive`, poi × tinta 1,0).
- Preset (*Scelta di Claude su delega (2026-11-13)*, numeri da tarare con
  le PNG nel task):
  | Preset | Da dove | Intensità | Ambiente | Tinta | Sfondo che suggerisce |
  |---|---|---|---|---|---|
  | Giorno | alta, da destra | 1,0 | 0,40 | bianco caldo | Cielo chiaro |
  | Sera | bassa, da sinistra | 0,85 | 0,30 | ambra tenue | Cielo al tramonto |
  | Notte | alta, fredda | 0,55 | 0,25 | blu notte | Stelle |
  | Studio | davanti, alta | 0,9 | 0,45 | neutro | Tinta unita grigia |
  | Plancia | com'è oggi | — | 0,35 | — | Plancia |
- **Bande** (MeshToon di three.js): il termine lambertiano passa da una
  scala di `n` = 2-4 gradini, `min(floor(l·n), n−1)/(n−1)`; costo zero.
- **Una sola luce** che non fa ombre. Le luci emissive non illuminano i
  vicini (R2).

## Misura della stanza
- `RoomSize` fra misure fisse: `s6` (6 × 6), `s8` (8 × 8, di serie), `s10`
  (10 × 10); pareti 2,8 o 3,2 m. *Scelta di Claude su delega (2026-11-13)*:
  misure fisse invece di un cursore, perché ogni misura ha i suoi limiti
  della camera provati, le sue PNG e il suo banco; e il Core resta al centro.
- `RoomDims {half, height}` diventa un parametro di **validatore** (limiti,
  forma massima, stanza), **editing** (trascinamento, posto libero,
  compattazione dei posti), **guscio** (`RoomShell.faces`, griglia),
  **camera** (distanza 4,5·half/4 … 11·half/4, stessi angoli), **viste**
  («Dall'alto» e `home` scalate di half/4). Le costanti
  `kRoomHalf`/`kRoomHeight` restano come valori della misura di serie.
- **Rimpicciolire** è rifiutato finché qualcosa resterebbe fuori (l'elenco
  col perché del validatore, «esce dalla stanza»). Gli strati dell'agente si
  validano con la misura di adesso.
- Una build vecchia legge sempre 8 × 8 (salta l'ambiente): un oggetto messo
  oltre i 4 m in una stanza da 10 le dà un avviso «esce dalla stanza». È
  accettato e scritto nel pannello («Con una versione vecchia dell'app gli
  oggetti oltre gli 8 m danno un avviso»); il piano lo prova con la fixture.

## Temi
- Un tema è un `RoomEnvironment` con un nome: un clic = una op, un Ctrl+Z.
- Di serie (*Scelta di Claude su delega (2026-11-13)*): **Plancia** (oggi),
  **Studio scuro**, **Loft** (cemento, rovere, luce Giorno), **Serra**
  (pareti di vetro, salvia, Cielo), **Notte stellata** (Stelle, luce Notte),
  **Tramonto** (Cielo al tramonto, luce Sera), **Carta** (chiaro, luce
  Studio).
- **Leggibilità**: ogni tema ha la sua PNG con targhette, `Label3d`,
  contorno della selezione e Core; una guardia **calcola dai colori** (non
  dai pixel: nei test il font è Ahem e i bordi sono sfumati) il contrasto
  del testo delle targhette sulla loro piastra composta sopra lo sfondo e
  il pavimento del tema (≥ 4,5:1), e del contorno della selezione sul
  pavimento illuminato (≥ 3:1). Un tema che non ci sta non entra; i temi
  chiari tengono la piastra scura delle targhette. Il Core (`JarvisCore`,
  condiviso con la plancia) non si cambia.

## I `.glb`: cosa si legge (E4)
| Dal file | Oggi | Dopo |
|---|---|---|
| `baseColorFactor` | sì | sì |
| `alphaMode` / `alphaCutoff` | no (OPACO con alfa < 1 esce trasparente) | OPAQUE → alfa 255; MASK → la primitiva c'è o no secondo `alphaCutoff`; BLEND → alfa del file |
| `emissiveFactor` × `KHR_materials_emissive_strength` | no | colore e forza della luce propria (forza fino a 1) |
| `KHR_materials_unlit` | no | forza 1 (senza ombra) |
| `metallicFactor`, `roughnessFactor` | no | metallo e ruvidità |
| `COLOR_0` | no | colori per vertice (Gouraud) × colore di base |
| `NORMAL` | no (una normale per triangolo, rifatta) | luce per vertice liscia, se il livello lo permette |
| `extensionsRequired` | qualunque → rifiuto | ammesse solo `KHR_materials_emissive_strength`, `KHR_materials_unlit`, `KHR_texture_transform` (`kReadGlbExtensions`); le altre → rifiuto come oggi |
| `baseColorTexture` + `TEXCOORD_0` (+ `KHR_texture_transform`) | immagine ignorata | **cotta**: il colore campionato al centro di ogni triangolo (ai vertici con `smooth`, dopo E4.2) |
| normal, occlusion, metallicRoughness texture, clearcoat, transmission, ior, sheen, specular, volume | no | no: detti «lasciati» nella card del modello |

- Ogni materiale del file diventa uno **slot `f<n>`** che la persona può
  coprire con un materiale suo, come gli slot di Blender dopo un export.
- Budget: al massimo 4 immagini per modello, ognuna ≤ 2048 × 2048, PNG o
  JPEG; si decodifica ridotta a 256 × 256 per cuocere (basta per un colore a
  triangolo); 20 000 triangoli e 32 MB come oggi.
- Il lettore resta **Dart puro e confine di sicurezza**: estrae byte, tipo e
  UV con ogni offset controllato; la decodifica (dart:ui) sta fuori, in
  `assets/texture_baker.dart`, dietro i controlli delle immagini.
- **La correzione di `alphaMode` cambia l'aspetto** dei modelli già
  importati che dicono OPACO ma hanno alfa < 1: diventano pieni, come vuole
  glTF (domanda all'utente, sotto).

## Come R1 disegna ciascuna cosa
- **Luce configurabile**: `_Mesh` tiene le **normali** (`Float64List`, 3
  per triangolo, la precisione di oggi: con Float32 il bit cambierebbe)
  invece del lambert cotto; la luce entra in `FrameInput` (campo `light`,
  confrontato da `sameFrameInput`) e nella chiave di `lit()`; la cache dei
  colori passa da uno slot a **quattro** per mesh (la luce di passaggio
  del pannello e quella salvata, le tinte di stato che cambiano, non si
  rubano il posto). Cambiare luce = un giro di `lit()` per mesh, una
  volta, non per fotogramma.
- **Anteprima del materiale** (dialogo «Materiale…»): un campo
  `previewMaterials` in `FrameInput` (id → `SceneMaterial`, per valore),
  **mai** un'entità copiata: le mesh sono per istanza e un modello grande
  si rifarebbe a ogni passo di cursore.
- **Colore, opacità, luce propria**: come oggi (`_lit` con colore della luce,
  ambiente con tinta, emissione col suo colore); l'opacità è l'alfa del
  triangolo, già ordinata dal pittore.
- **Lucido finto (ruvidità, metallo)**: per i soli triangoli con
  `roughness < 1` o `metallic > 0`, un termine Blinn-Phong per triangolo
  nel giro interno: mezzo vettore fra luce e vista (camera → centroide),
  esponente da `roughness` (8…128), forza `(1 − roughness)²`; con `metallic`
  il lucido prende il colore della base e il diffuso scende di
  `(1 − 0,7·metallic)`. Un «riflesso» finto: i triangoli metallici prendono
  un poco del colore dello sfondo secondo la `y` della normale riflessa,
  fra due colori dello sfondo calcolati una volta (`RoomLight.skyArgb`
  e `groundArgb`: estremi della sfumatura o del cielo, media delle metà
  dell'immagine, `HudTheme.background` per Plancia). Questi triangoli
  calcolano il colore nel giro interno (base e normale accanto al pezzo);
  gli altri restano sul colore cotto.
  Colonna nuova `specular` in `RoomTierSpec`: Piena sì, Bilanciata sì ma
  spento in navigazione leggera, Essenziale no.
- **Gouraud** (solo per i `.glb` con `NORMAL`/`COLOR_0`, E4.2): tre colori
  per triangolo in `lit()` e nel buffer di lavoro, colore interpolato nei
  vertici nati dal taglio al piano vicino, la stessa `t` delle posizioni;
  colonna `smooth` nei livelli (Essenziale no: il colore medio). Le forme
  di serie restano a facce.
- **Motivi procedurali** (E3): valutati **un colore per quadratino** (al
  centro, in spazio oggetto, con la scala) alla costruzione della mesh, mai
  per fotogramma: niente Gouraud, e uno scacco resta netto invece di
  sfumare fra vertici. Cubi e piani si suddividono per faccia secondo il
  livello (Piena 8 × 8, Bilanciata 4 × 4, Essenziale niente motivo, colore
  di base); sfere, cilindri, tori e modelli un colore per triangolo, al
  centroide. Tetto: 12 000 triangoli in più nella stanza (motivi e stampe
  insieme), oltre il quale la suddivisione scende da sola per tutta la
  stanza (detto nella riga dell'uso del Catalogo); la mesh col motivo è in
  cache per (triangoli, motivo, griglia).
- **Immagini sugli oggetti** (E3, «Stampa»): **cotte un colore per
  quadratino** su facce suddivise (al massimo 16 × 16 per faccia), dentro lo
  stesso `drawVertices`. *Scelta di Claude su delega (2026-11-13)*: niente
  `ImageShader` sugli oggetti in R1. Motivo: uno shader per
  `drawVertices` romperebbe la passata unica ordinata (servirebbe un atlante
  unico senza ripetizione), e le UV in spazio schermo si deformano sui
  triangoli vicini (l'effetto PS1). Si vede «a bassa risoluzione» ed è
  onesto: lo dice il pannello.
- **Immagini e motivi del guscio** (E3): pavimento e pareti sono 4 facce
  piane sempre dietro: qui **sì** `ImageShader` con ripetizione e una
  matrice di **prospettiva** (omografia dal quadrato della texture al
  quadrilatero proiettato), estendendo il trucco dell'alone (che oggi è
  solo affine). Prima uno spike prova che la matrice 4×4 arriva al motore
  (Skia o Impeller, quello che gira su Linux) con la parte prospettica; se
  no, ripiego: la faccia divisa in 8 × 8 quadrati disegnati con
  `textureCoordinates` (errore affine piccolo). Le texture di serie
  (parquet, piastrelle, intonaco, cemento) si **generano** con
  `PictureRecorder` → `toImage` (256 × 256): niente file, niente pubspec.
- **Trasparenza**: niente pipeline nuova; i materiali trasparenti rendono
  visibili gli errori del pittore che quelli pieni nascondevano (lastre
  lunghe accanto ad altri oggetti). Il validatore già vieta le
  compenetrazioni; il pannello avvisa «Il vetro accanto ad altri oggetti può
  sfarfallare» quando un oggetto trasparente ne tocca un altro. Le facce
  di spalle restano scartate (come «Show Backface» spento in Blender): un
  cubo di vetro mostra solo le facce davanti; un `.glb` `doubleSided` le
  tiene tutte.

## Budget di prestazioni
Misurati coi banchi che ci sono, **prima e dopo** ogni task che tocca il
disegno, con i numeri nel commit:
- `tool/workspace3d_bench.dart --tier=all` (e `--light-nav`): `frame_us_p50`
  di `affollato` e `dodici` in Piena **≤ 1,25 ×** quello misurato all'inizio
  del task e mai oltre 1 000 µs; Essenziale e navigazione leggera **entro ±10 %**
  (lì le cose nuove sono spente).
- Una scena nuova del banco, `materiali` (`affollato` con metà degli oggetti
  metallici o lucidi, 4 trasparenti, 4 con motivo): stessi tetti.
- `tool/workspace3d_frames_bench.dart` in `--profile`: `over_16ms` **0**
  sull'orbita, UI e raster p90 ≤ 2 ms, con tema «Notte stellata» e
  «Loft» (sfondo e texture del guscio). Il banco oggi sceglie solo la
  scena (`--dart-define=SCENE=`, solo le scene di `benchScenes()` senza
  modelli): E1.4 aggiunge `--dart-define=THEME=<id>`, e la scena
  `materiali` sta in `benchScenes()` perché lui la veda.
- I contatori di `RoomCounters` provano nei test che cambiare luce rifà i
  colori una volta per mesh e che girare la camera non rifà le mesh.

## Tastiera e Orca
- Ogni scheda, chip e cursore ha un nome per Orca e le parole del valore
  («Ruvidità: 40 %, quasi lucida»); ogni scelta dice «Scelto: Sfondo:
  stelle.», con il gruppo come nel Corpo («Scelto: Luce: sera.»); l'esito
  dell'«Applica» finisce con la frase del Ctrl+Z; i cursori si muovono con
  le frecce a passi del 5 % (Maiusc 1 %).
- Le tessere (temi, materiali) hanno nome e descrizione breve («Rovere:
  legno, opaco»), mai solo l'immagine.
- Le scorciatoie della stanza non passano dal dialogo (regola del guscio).

## Compatibilità
- **Stanze vecchie**: identiche al byte (PNG di oggi come guardia).
- **Dati nuovi in una build vecchia**: `material` → sconosciuto, conservato,
  il `Finish` accanto dà un colore vicino; `environment` su un id bloccato →
  saltato con un avviso, stanza di oggi; `styles.json` → ignorato. Nessun
  `.bad-<ms>`, nessuna sola lettura. Provato con fixture lette dal codice di
  prima (E1 task 1, E2 task 1).
- **Dati più nuovi in questa build** (un nome di palette, un tipo di sfondo
  o un motivo che non conosce): predefinito + avviso, riscritto com'era.
- **Nessun salto di `schemaVersion`** della scena; `styles.json` nasce alla 1.
- `.brainiac3d.json` resta alla 1: porta `material` (che una build vecchia
  lascia fuori con l'avviso che c'è già); le immagini incorporate sono un
  campo nuovo `images` che una build vecchia ignora.

## Sicurezza delle immagini della persona
- Si scelgono solo con il selettore di file (dentro il guscio dei dialoghi,
  conto delle eccezioni della guardia aggiornato).
- **Prima di decodificare**: solo un file regolare (non FIFO, dispositivo
  o collegamento a uno di questi), letto al più fino a 16 MB + 1 byte
  (oltre: rifiuto senza leggerlo tutto); tipo dai byte magici (PNG, JPEG;
  niente GIF, WebP, SVG, HEIC); dimensioni lette da un lettore
  d'intestazione in **Dart puro** (`assets/image_header.dart`: IHDR come
  primo chunk del PNG; nel JPEG i marcatori SOF `C0-CF` tranne `C4` DHT,
  `C8` JPG e `CC` DAC, saltando quelli senza lunghezza (`D0-D9`, `01`) e i
  byte di riempimento `FF`, ogni lunghezza controllata) e rilette da
  `ImageDescriptor.encoded` (devono coincidere); tetto 4096 × 4096 per lo
  sfondo, 2048 × 2048 per stampe e texture, 4096² = 16 777 216 pixel in
  tutto; poi `instantiateCodec` con `targetWidth` (sfondo ≤ 2048, stampe
  256). Una bomba di decompressione si ferma all'intestazione.
- **Mai un percorso nella stanza**: l'immagine si copia per impronta in
  `~/.brainiac/workspace3d/assets/<sha256>.png|jpg`, il manifest dice tipo,
  dimensioni, provenienza («dal tuo file», «dal modello X», «da una
  creazione importata»); l'impronta si ricontrolla a ogni lettura; niente
  collegamenti simbolici, niente `..` (le regole dello store). Al massimo 32
  immagini nella libreria, 128 MB in tutto; «Togli» quando nessuno le usa,
  dove «usa» conta ogni op dello strato della persona (anche quelle che
  Ctrl+Z può riportare), gli strati dell'agente e `styles.json`, non solo
  la stanza risolta.
- Nella condivisione: incorporate in base64 coi limiti sopra (lunghezza
  della stringa controllata **prima** di decodificare, ≤ 16 MB · 4/3),
  rilette dagli stessi controlli; una che non passa resta fuori con
  l'avviso.
- La decodifica usa `dart:ui`: vive fuori dal lettore `.glb` e dal banco
  (Dart puro); il confine resta chiaro.

## Cosa aspetta R2 (`flutter_scene`, Flutter ≥ 3.47.1, ok dell'utente)
PBR per pixel col BRDF vero, HDRI che illumina e si riflette, skybox,
normal e occlusion map, texture vere sugli oggetti (prospettiche, ripetute,
mip), ombre, luci emissive che illuminano i vicini, trasmissione e IOR,
coat e sheen. Il `MaterialSpec` è glTF nei campi core: R2 lo legge senza
convertitore; il blocco `r1` (motivi, stampe cotte, bande) R2 lo potrà
tradurre in texture.

## Scelte di Claude su delega (2026-11-13), in breve
1. Ambiente in un'entità bloccata `room.environment` con un'eccezione
   scritta, nel registro della persona (Ctrl+Z, storia), non in un file a
   parte.
2. Materiali come componente nuovo `material` + `Finish` vicino accanto;
   mai campi nuovi in `Finish`, mai valori nuovi in `HudToken`.
3. Palette chiusa e larga, per nome, valori nel tema, guardia ΔE dagli
   stati; niente RGB libero.
4. Materiali **inline** (copia, come «Append»), non collegati.
5. Immagini e motivi sugli oggetti cotti un colore per quadratino (niente
   Gouraud fuori dai `.glb`); `ImageShader` solo per guscio e sfondo.
6. Misure fisse, Core al centro, rimpicciolire rifiutato con l'elenco.
7. Anteprima dal vivo nel pannello «Stanza…» e nel «Materiale…», una op
   all'«Applica».
8. «Importa…» in testa al Catalogo, file riconosciuto dall'intestazione.
9. Materiali e temi della persona in `styles.json`, non in `catalog.json`.
10. Nessuna dipendenza, nessun `shaders:`, nessun upgrade.

## Domande per l'utente
1. **Colori liberi?** Oggi scelgo la palette chiusa (~32 voci). Vuoi anche
   un selettore RGB libero, con il rifiuto dei colori troppo vicini ad
   ambra/verde/rosso degli stati?
2. **Misure**: vanno bene 6 × 6, 8 × 8, 10 × 10 e pareti 2,8 / 3,2 m? Più
   grande di 10 × 10 chiede di ritarare camera e budget.
3. **Temi chiari** («Carta», «Serra») accanto al Core e al look HUD: li vuoi,
   o solo temi scuri e medi?
4. **`alphaMode` dei `.glb`**: correggerlo rende pieni i modelli già
   importati che dicono «opaco» ma hanno alfa < 1. Procedo?
5. **Immagini della persona** copiate in `~/.brainiac/workspace3d/assets/`
   (fino a 128 MB): va bene il tetto?
6. **Skybox vero** (panorama sferico): chiede un fragment shader, cioè una
   riga `shaders:` nel `pubspec.yaml` (file da chiedere) oppure R2. Lo
   vuoi, e per quale via?
7. **R2 / M5** (Flutter ≥ 3.47.1, `flutter_scene`): resta in attesa del tuo
   ok; sblocca PBR vero, HDRI, texture e ombre.
8. **L'agente** potrà proporre temi e materiali (con M3, riga per riga)?
9. **Quanto eseguire per volta**: E0 (1 task) ed E1 (9) valgono da soli;
   E2 (7), E3 (6), E4 (4) si possono rimandare uno a uno.
