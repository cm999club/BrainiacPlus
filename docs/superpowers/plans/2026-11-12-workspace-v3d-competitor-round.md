# Workspace V.3D — il giro dei concorrenti, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** la stanza costa poco e lo dimostra con i numeri (l'ufficio
affollato da 13,4 ms a meno di 1,5 ms di CPU per fotogramma, nessuna
ricostruzione dello schermo per un livello audio o un passo di camera,
zero paint a stanza ferma, una qualità che scende da sola quando la GPU
lavora); il formato della stanza cresce senza perdere niente (un'op
sconosciuta mette in sola lettura invece di spostare il file in `.bad`;
`rename` e `group` con un solo Annulla per lotto); la persona costruisce
più in fretta («Duplica selezione», «Svuota», «Disponi l'ufficio»,
l'«Arredo» a più forme, file di condivisione locali); e l'ufficio non
nasconde mai chi aspetta la persona.

**Architecture:** il disegno diventa **una passata per fotogramma** in Dart
puro (`render/room_frame.dart`): base della camera calcolata una volta,
triangoli di ogni oggetto in buffer tipizzati in cache (centroide, normale
della faccia, colore illuminato), cull per entità, proiezione, ordine e
divisione alla profondità del Core una volta sola; i due `CustomPaint`
(lontano e vicino) leggono due viste dello stesso `RoomFrame` e disegnano
con `Vertices.raw`. La camera vive in un `ValueNotifier` che fa da
`repaint:` ai pittori, così un passo di camera non ricostruisce lo schermo.
La qualità è **una tabella sola** (`render/room_quality.dart`) letta dalla
tassellazione, dallo strato vivo e dal Core. Il formato cambia solo in modo
compatibile: prima il lettore tollerante, poi le op nuove, e un file della
persona che contiene op nuove si scrive con `schemaVersion: 2`, così una
build vecchia lo vede «più nuovo» (sola lettura) invece di «rovinato»
(`.bad`). Ogni posa di lotto ripassa da `validateOps` sullo **stato
finale** e da `freeSpot`; il catalogo e i file di condivisione non sono mai
un confine di sicurezza (lo restano `glb_reader`, l'impronta sha256 e il
validatore).

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1, Dart puro per disegno,
tabelle e formato; `dart compile exe` per il banco della CPU; `file_picker`
(già in pubspec) per «Esporta…»/«Importa…»; `shared_preferences` (già in
pubspec) per le comodità di chi guarda. **Nessuna dipendenza nuova.**

**Spec:** `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`
(sezione «4. Questo giro»; le scelte su delega nella sezione 3, ognuna
«Scelta di Claude su delega (2026-11-12)» col suo motivo),
`docs/superpowers/specs/2026-11-11-workspace-3d-design.md` e
`docs/superpowers/specs/2026-11-12-workspace-office-design.md` (le loro
scelte aperte sono già chiuse su delega e rimandano alla spec dei
concorrenti).

**Come i nove punti della spec diventano nove task.** Il punto 1 della
spec («Banco e contatori») non è un task a sé: ogni task di prestazioni
**comincia** con la sua misura ripetibile, come chiede la regola «prima si
misura». Il banco della CPU e i contatori nascono col pittore (task 1); i
test che contano ricostruzioni e paint e la guardia «stanza ferma» nascono
con le ricostruzioni mirate (task 2); il banco dei profili nasce col costo
adattivo (task 3). Così il task 9 può essere le foto.

## Global Constraints
- **Delega dell'utente (2026-11-12):** «procedi in automode ignorando le
  autorizzazioni». Le scelte aperte delle due spec sono prese nella spec dei
  concorrenti (sezione 3) e qui valgono come decise; una scelta nuova che
  nasce durante il lavoro si scrive nel commit come «Scelta di Claude su
  delega (2026-11-12)» col motivo. **Resta vietato** (irreversibile o fuori
  dal repo, non coperto dalla delega): push e merge, upgrade di Flutter/SDK
  (R2, M5, O8), scaricare modelli o far girare inferenza sulla GPU (niente
  prova dal vivo su Qwen), rete o condivisione in rete, pacchetti apt,
  qualunque comando distruttivo.
- Non si toccano: `lib/main.dart`, `pubspec.yaml`, `android/`, `ios/`,
  `.env*`, `.claude/CLAUDE.md`, `graphify-out/` (le sue modifiche estranee
  restano fuori da ogni commit: `git add` per percorso, mai `-A`).
- Dipendenze: nessuna. Se un task sembrasse averne bisogno, si ferma e lo
  scrive: solo pub.dev con publisher verificato, licenza permissiva,
  mantenuto, Dart puro (niente plugin nativi), una per commit con perché e
  licenza nel messaggio.
- **Prestazioni:** ogni task di prestazioni (1, 2, 3) comincia aggiungendo
  la misura (un banco sotto `tool/` o un test che conta il lavoro), la fa
  girare **prima** di cambiare il codice, e mette i numeri prima/dopo nel
  messaggio di commit. Un task che non raggiunge il suo bersaglio non si
  chiude: si scrive il numero vero e perché.
- **Formato:** i file vecchi restano leggibili (fixture
  `test/features/workspace3d/fixtures/layer_v1.json` verde a ogni task); un
  contenuto più nuovo e sconosciuto rende la stanza in **sola lettura**, mai
  `.bad`; il lettore tollerante (task 4) entra **prima** della prima op
  nuova. Un componente nuovo («Arredo») non cambia schema: le build vecchie
  lo leggono come `UnknownComponent` e lo conservano.
- Il validatore resta il confine: niente lotto, arredo o file importato
  entra nella stanza senza `validateOps`; i budget di R1 (64 entità, 40k
  triangoli di modelli, 12 postazioni) **non** si alzano; la tassellazione
  più bassa non cambia mai l'ingombro validato (`aabbOf`).
- Una postazione **non** entra in un lotto copiato, in un arredo, nel
  catalogo né in un file di condivisione: lega un agente di questa macchina.
- La GPU è una: al massimo un agente «al lavoro» (`derivePresence`), e
  nessun test o banco fa inferenza.
- Testi in italiano; ogni stato ha parole e glifo, mai solo il colore; un
  esito si annuncia una volta. Colori solo `HudToken`/`HudTheme`. Niente
  `print`/`debugPrint`: i contatori del profilo escono con
  `dart:developer` `log`, solo con `--dart-define=WORKSPACE3D_PROFILE=true`.
- Gate di ogni task: `dart format lib test tool && flutter analyze && flutter test`
  (14421 test prima di questo giro). Per i task 1-3 anche il banco, coi
  numeri nel commit; per i task che cambiano ciò che si vede le PNG di
  `WORKSPACE3D_PNG` rifatte e **aperte**.
- Commit semantici in inglese, uno per task (il task 8 ne ha due: la parola
  del Core tocca la plancia e va a parte, come dice la spec), con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Fotogramma (Dart puro)** — `lib/features/workspace3d/render/room_frame.dart`
  (niente `dart:ui`: lo compila `dart compile exe`):
  `enum CoreSide { far, near }` e `double coreDepthOf(OrbitCamera c, Vec3 core)`
  si spostano qui da `scene_painter.dart` (che li riesporta);
  `typedef FrameInput = ({OrbitCamera camera, double width, double height, Vec3 core, List<SceneEntity> entities, Map<String, GlbModel> models, Map<String, StatusTint> tints, Map<String, BindingLook> looks, Set<String> ghosts, RoomTier tier, bool lightNav})`;
  `typedef FrameStats = ({int entities, int culled, int entered, int backfaced, int clipped, int emitted, int micros})`;
  `class RoomFrame { final Float32List positions; final Int32List colors; final int triangles; final int farTriangles; final FrameStats stats; Float32List positionsOf(CoreSide s); Int32List colorsOf(CoreSide s); }`
  (6 float e 3 colori ARGB per triangolo, dal più lontano al più vicino; i
  primi `farTriangles` hanno profondità del centroide > `coreDepthOf`; le
  viste sono `Float32List.sublistView`, niente copie);
  `RoomFrame buildRoomFrame(FrameInput input, {required List<int> tokenArgb, FrameBuffers? reuse})`
  (`tokenArgb[HudToken.index]`, così il tema resta fuori dal Dart puro);
  `class FrameBuffers` (capacità che raddoppia, mai si restringe);
  `class RoomFrameCache { RoomFrame frameFor(FrameInput input); }` — memo
  sull'ultimo input: `camera ==`, misure uguali, `listEquals` sulle entità,
  `identical(models)`, `mapEquals` sulle tinte, gli aspetti vivi confrontati
  solo per effetto e livello (la regola di oggi di `shouldRepaint`),
  `setEquals` sui fantasmi, `tier` e `lightNav` uguali.
  Colori puri: `int shadeArgb(int base, Vec3 normal, double emissive)` e
  `({int argb, double emissive}) partLookArgb(WorkstationPart part, StatusTint? tint, List<int> tokenArgb)`
  (stesse formule di `ScenePainter.shade`/`partLook`, canali in double come
  `Color.lerp`/`Color.from`, poi arrotondati a 8 bit).
- **Pittore** — `ScenePainter({required RoomFrameCache frames, required FrameInput Function() input, required CoreSide side, required Listenable repaint})`:
  `paint` chiede `frames.frameFor(input())` (il primo dei due pittori la
  calcola, il secondo la riusa) e disegna la sua vista con
  `ui.Vertices.raw(VertexMode.triangles, …, colors: …)`; `shouldRepaint`
  confronta `frames`, `side` e `input` per identità (il repaint della camera
  arriva da `repaint`).
- **Contatori** — `lib/features/workspace3d/render/room_counters.dart`:
  `const kRoomProfile = bool.fromEnvironment('WORKSPACE3D_PROFILE')`;
  `abstract final class RoomCounters { static int screenBuilds, roomPaints, scenePaints, corePaints, tagBuilds, frameBuilds; static FrameStats? last; static void reset(); }`
  (incrementati dentro `assert`, quindi solo in debug e nei test); con
  `kRoomProfile`, ogni 120 fotogrammi `log('workspace3d', …)` di triangoli
  entrati/scartati/tagliati/emessi e µs medi per paint;
  `Timeline.timeSync('workspace3d.frame', …)` attorno a `buildRoomFrame`,
  `'workspace3d.paint.far'`/`'.near'` attorno ai due `drawVertices`.
- **Qualità (Dart puro)** — `lib/features/workspace3d/render/room_quality.dart`:
  `enum RoomTier { full, balanced, essential }`;
  `enum RoomQualityChoice { auto, full, balanced, essential }`;
  `typedef RoomTierSpec = ({int liveFps, int coreFps, int cylinder, int sphereLon, int sphereLat, int torusMajor, int torusMinor, double headMinPx, double itemMinPx})`;
  `const Map<RoomTier, RoomTierSpec> kRoomTiers` (l'**unica** tabella dei
  numeri: Piena 30/30, 24, 16×10, 20×10, 40 px, 2 px · Bilanciata 15/15,
  12, 12×8, 12×8, 40 px, 6 px · Essenziale 0/0, 8, 8×6, 8×6, 40 px, 10 px);
  `String roomTierWords(RoomTier t)` («Piena», «Bilanciata», «Essenziale»);
  `enum TierReason { choice, powerSave, gpu, slow, recovered }`;
  `class RoomQualityGovernor { RoomTier get tier; ({RoomTier tier, TierReason reason})? update({required RoomQualityChoice choice, required bool powerSave, required bool gpuBusy, required double p90Ms, required Duration now}); }`
  (restituisce qualcosa solo quando il gradino cambia: è quello che si
  annuncia, una volta); `const kFrameBudgetMs = 16.7`,
  `const kStepDownAfter = Duration(seconds: 2)`,
  `const kStepUpAfter = Duration(seconds: 10)`,
  `const kLightNavHold = Duration(milliseconds: 300)`.
  Mesh: `shapeTris(Shape s, Placement p, {RoomTierSpec detail = kFullDetail})`,
  `workstationTris(Workstation w, Placement p, {RoomTierSpec detail = kFullDetail, bool smallHead = false})`
  (`smallHead`: testa 8×6, niente `glasses`/`headphones`/`antenna`/`antennaTip`);
  `kFullDetail = kRoomTiers[RoomTier.full]!`.
  Scelta salvata: `roomQualityChoiceProvider`
  (`StateNotifierProvider<RoomQualityChoiceController, RoomQualityChoice>`,
  prefs `workspace3d_quality_v1`, valore sconosciuto → `auto`).
- **Formato** — in `scene/scene_ops.dart`:
  `class UnknownOpException implements Exception { final String op; }`
  (un `op` che è un nome ben fatto, `^[a-z][a-z0-9_]{0,31}$`, ma
  sconosciuto; un `op` mancante o non testo resta `FormatException`);
  `final class RenameEntity extends SceneOp { final String entityId; final String name; }`
  (`{'op':'rename','id':…,'name':…}`);
  `final class GroupOp extends SceneOp { final String label; final List<SceneOp> ops; }`
  (`{'op':'group','label':…,'ops':[…]}`, `entityId == ''`, figli mai
  `GroupOp`, al massimo `kMaxGroupOps = 128`);
  `Iterable<SceneOp> flatOps(Iterable<SceneOp> ops)` — **ogni** lettore di
  `entityId` passa da qui (`resolveLayers`, `validateOps`,
  `touchesWorkstation`, `compactOps` nella parte vecchia, il conteggio di
  `kMaxLayerOps`). In `scene/scene_codec.dart`:
  `const kSceneSchemaVersion = 2` (la più alta che questa app legge);
  `int layerSchemaVersion(SceneLayer l)` (2 se `flatOps` o il gruppo
  stesso contiene `RenameEntity`/`GroupOp`, altrimenti 1; l'indice resta 1);
  `Map<String, Object?> migrate(Map<String, Object?> json, {int readsUpTo = kSceneSchemaVersion})`
  (il parametro serve ai test per fingere una build vecchia).
  In `data/workspace_store.dart`:
  `enum ReadOnlyReason { symlink, newerSchema, newerOp, unmovable, unreadable }`
  (precedenza in quest'ordine). `SceneEntity.renamed(String name)`.
- **Lotti** — in `providers/workspace_scene_provider.dart`:
  `class SceneBatch { final String label; List<SceneOp> get ops; }`;
  `SceneBatch beginBatch(String label)` (fotografa `seq`);
  `List<SceneIssue> stage(SceneBatch b, SceneEntity e, {Vec3 delta = Vec3.zero})`
  (id libero, nome numerato, `freeSpot` sullo stato **più** le op già nel
  lotto);
  `void stageOp(SceneBatch b, SceneOp op)`;
  `List<SceneEntity> previewOf(SceneBatch b)` (le entità che il lotto
  aggiunge, già al loro posto);
  `Future<List<SceneIssue>> commitBatch(SceneBatch b, {String reason = ''})`
  (in coda; `seq` cambiato dall'inizio → «La stanza è cambiata mentre
  preparavo «‹label›»: riprova.»; un lotto vuoto non scrive niente; valida
  tutte le op insieme, cioè sullo stato finale; scrive **una** `GroupOp`).
  In `scene/editing.dart`:
  `Vec3? groupSpot(List<Placement> starts, bool Function(Vec3 delta) fits)`
  (lo stesso giro a cerchi di `freeSpot`, lo stesso spostamento per tutti);
  `List<Placement> officeSeats(int n)` (fino a 12 posti su due archi dietro
  e ai lati del Core, ognuno girato verso il Core, sulla griglia).
- **Selezione** — lo schermo tiene `Set<String> _picked` oltre al
  `_selected` di oggi: Maiusc+tocco aggiunge o toglie; con due o più scelti
  la barra è `MultiSelectionBar` (`workspace3d.multi`) con «Duplica (N)»
  (`workspace3d.multi.duplicate`), dal task 6 «Salva come arredo…»
  (`workspace3d.multi.save`), e «Fatto» (`workspace3d.multi.done`).
- **Arredo** — in `scene/components.dart`:
  `class FurniturePart { final ShapeKind shape; final Vec3 size; final Vec3 offset; final HudToken token; final double emissive; }` con `==`;
  `final class Furniture extends SceneComponent { static const kindName = 'furniture'; final Vec3 size; final List<FurniturePart> parts; }`;
  `const kFurnitureMaxParts = 8`. In `scene/furniture.dart` (puro):
  `({SceneEntity? entity, String? why}) furnitureFrom(List<SceneEntity> picked, {required String name})`;
  in `render/shape_mesh.dart`:
  `List<({FurniturePart part, List<Tri> tris})> furnitureTris(Furniture f, Placement p, {RoomTierSpec detail = kFullDetail})`.
  Precedenza ovunque: `Workstation` > `Furniture` > `Shape` > `MeshRef`.
- **Condivisione (Dart puro)** — `lib/features/workspace3d/data/share_file.dart`:
  `const kShareSchemaVersion = 1`, `const kShareMaxBytes = 48 * 1024 * 1024`,
  `const kShareMaxEntities = 16`;
  `Uint8List encodeShare({required String name, required List<SceneEntity> entities, required Map<String, ({String name, Uint8List bytes})> models})`;
  `typedef ShareRead = ({String name, List<SceneEntity> entities, Map<String, ({String name, Uint8List bytes, GlbModel model})> models, List<String> dropped})`;
  `ShareRead decodeShare(Uint8List bytes)` (`NewerSchemaException` per uno
  schema più nuovo; `FormatException` con il perché per tutto il resto).
  Store: `Future<Uint8List> readModelBytes(String id)` (stessi controlli di
  `readModel`), `Future<ShareRead> readShare(Uint8List bytes)` (in un
  isolate). Formato del file:
  `{"format":"brainiac3d","schemaVersion":1,"name":…,"entities":[…],"models":[{"sha256":…,"name":…,"glb":"<base64>"}]}`.
- **Ufficio** — `AgentPresence` prende
  `final int alsoNeedsYou` (altri compiti dello stesso agente in «Serve
  te») e `final String? waitingTaskId` (il più vecchio di quelli), in `==`
  e `hashCode`; `office/phase_dwell.dart`:
  `const kPhaseDwell = Duration(milliseconds: 300)`,
  `class PhaseDwell { ({String? shown, Duration? recheckIn}) offer(String? phase, Duration now); }`;
  `officeTasks(…, {Set<String> seen = const {}})`;
  `officeSeenProvider` (prefs `workspace3d_seen_failed_v1`, al più 200 id,
  i più vecchi escono); `BackgroundAgentQueue.letGo(String id)`.

---

### Task 1: il pittore a passata unica, misurato
**Files:** `tool/workspace3d_bench.dart` (nuovo, Dart puro),
`tool/workspace3d_legacy_frame.dart` (nuovo: il lavoro di
`ScenePainter.paint` com'è oggi, senza `dart:ui`, congelato come termine di
paragone), `tool/workspace3d_frames_bench.dart` (nuovo, Flutter
`--profile`), `render/room_frame.dart` (nuovo), `render/room_counters.dart`
(nuovo), `render/scene_painter.dart`, `render/shape_mesh.dart` (cache dei
dati per triangolo), `screens/workspace3d_screen.dart` (i due
`CustomPaint`), `test/features/workspace3d/render/room_frame_test.dart`
(nuovo), `render/scene_painter_test.dart`.
- [x] **Prima la misura.** `tool/workspace3d_legacy_frame.dart`: la stessa
  sequenza di `ScenePainter.paint` di oggi (per triangolo `toView` del
  centroide e dei tre vertici, `clipToNear`, record, `shade`, ordine,
  `projectView`), con colori ARGB al posto di `Color` e `(x, y)` al posto di
  `Offset`, per **un** lato del Core; il banco la chiama due volte (lontano
  e vicino), come lo schermo. `tool/workspace3d_bench.dart`: quattro scene
  — `vuota` (solo la stanza base), `affollato` (6 postazioni su un anello
  di 3 m + una forma per tipo, come la PNG «ufficio affollato»: 6 558
  triangoli), `dodici` (12 postazioni), `tetto` (12 postazioni + modelli
  sintetici fino a 40 000 triangoli) — e un giro di camera di 120 pose
  (yaw da −1 a 1, pitch e distanza che oscillano); 30 pose di
  riscaldamento, poi µs per fotogramma p50/p90 per variante
  (`legacy`, e da questo task `frame`). Una riga JSON:
  `{"bench":"workspace3d_cpu","scene":…,"tris":…,"legacy_us_p50":…,"legacy_us_p90":…,"frame_us_p50":…,"frame_us_p90":…}`.
  Si lancia con
  `dart compile exe tool/workspace3d_bench.dart -o build/workspace3d_bench && build/workspace3d_bench`.
  **Prima di cambiare il pittore** si fa girare e si annotano i numeri
  `legacy` (atteso, dalla spec: affollato ≈ 13,4 ms).
- [x] `tool/workspace3d_frames_bench.dart`: la stanza vera (fake store in
  memoria con la scena `SCENE`, predefinita `affollato`), 10 s di orbita
  scritta (una posa per vsync), `SchedulerBinding.addTimingsCallback`;
  stampa una riga JSON `{"bench":"workspace3d_frames","scene":…,"frames":…,"ui_p50":…,"ui_p90":…,"raster_p50":…,"raster_p90":…,"over_16ms":…}`
  e chiude. Si lancia con
  `flutter run --profile -d linux -t tool/workspace3d_frames_bench.dart [--dart-define=SCENE=dodici]`
  (non con l'app BrainiacPlus aperta: un'istanza release blocca il debug).
  Si fa girare prima e dopo questo task.
- [x] `room_frame.dart`: base della camera (`eye`, `forward`, `right`, `up`)
  calcolata **una volta** per fotogramma; per ogni entità, in un `Expando`
  per livello di dettaglio, un `EntityMesh` con `Float32List` dei vertici
  (9 per triangolo), centroidi, normali della faccia, normali della luce,
  `Uint8List` dei lati doppi, colori del file e la scatola dei vertici;
  accanto, per (base, luce propria, tinta), i colori illuminati davanti e
  dietro in `Int32List` (la luce è fissa nel mondo: si calcolano una volta).
  Cull per entità: la scatola tutta dietro il piano vicino o tutta fuori da
  un lato del tronco → nessun lavoro per triangolo (`stats.culled`). Poi
  retro, profondità, proiezione, ordine (indici per profondità decrescente,
  a parità per ordine d'ingresso: stabile), divisione col Core con una
  ricerca binaria; il taglio al piano vicino solo per i triangoli con un
  vertice sotto `OrbitCamera.near` (`stats.clipped`; un quadrilatero
  tagliato dà due triangoli). Postazioni con `partLookArgb` e la tinta;
  modelli coi colori del file; `DataBinding` come oggi (`entityDrawOf`
  resta la regola, le sue versioni abbassate in cache).
- [x] Pittori: lo schermo tiene un `RoomFrameCache` e passa ai due
  `CustomPaint` lo stesso `input`; ognuno disegna la sua vista con
  `Vertices.raw` e `dispose()` subito dopo. `RoomCounters.scenePaints` e
  `frameBuilds` contano; `Timeline.timeSync` attorno a costruzione e
  disegno; con `kRoomProfile` il registro ogni 120 fotogrammi.
- [x] I test di ordine e divisione di `scene_painter_test.dart` («un tappeto
  largo non copre la scatola», «un oggetto accanto al Core si divide»,
  postazioni, tinte, segnaposto) si riscrivono su `buildRoomFrame` con le
  stesse scene e le stesse attese; `shade`/`partLook` diventano
  `shadeArgb`/`partLookArgb` coi loro test.
- **Test** `room_frame_test.dart`:
  (a) **parità** con `legacy`: per le quattro scene del banco × 6 camere
  (Home, yaw ±1, pitch 0,08 e 0,7, distanza 4,5 e 11) i triangoli emessi da
  `buildRoomFrame` sono **lo stesso multinsieme** di quelli di `legacy`
  (vertici sullo schermo arrotondati a 1e-3 px, colore ARGB uguale) e nello
  stesso ordine salvo fra triangoli con profondità uguale entro 1e-9;
  (b) **divisione**: `far ∪ near` = tutti, disgiunti, ogni triangolo di
  `positionsOf(far)` ha profondità > `coreDepthOf`, ogni triangolo di
  `near` ≤;
  (c) **cache**: due `frameFor` con lo stesso input → `identical`; tinta di
  una postazione cambiata (stessa camera) → frame nuovo e colori del torso
  diversi; una lista di entità nuova ma uguale → `identical`;
  (d) **cull**: un cubo dietro la camera → `stats.culled == 1` e zero
  triangoli suoi; un cubo che attraversa il piano vicino →
  `stats.clipped > 0` e nessun vertice con profondità < `near`;
  (e) **niente allocazioni che crescono**: con `FrameBuffers` riusato, 100
  fotogrammi della scena `affollato` lasciano la capacità uguale a quella
  dopo il primo.
- **Bersaglio:** `affollato` da ≈ 13,4 ms (`legacy`) a **< 1,5 ms** p50
  (`frame`); `tetto` sotto 6 ms p50. Numeri veri nel commit (CPU e, dal
  banco `--profile`, UI/raster p90 e over_16ms prima/dopo).
- **Gate:** i tre comandi; il banco CPU; il banco `--profile` su
  `affollato`; `WORKSPACE3D_PNG=<prima>` dal commit di partenza e
  `WORKSPACE3D_PNG=<dopo>` da questo, ogni coppia di PNG aperta e guardata
  (differenze ammesse solo fra facce coincidenti).
- **Commit:** `perf: paint the 3D room in one pass from typed buffers`.
- **Esito (2026-11-12).** Banco CPU (AOT, 120 pose × 3 giri, 1600×900):
  affollato 20 201 → 215 µs p50 (p90 21 011 → 280), dodici 37 443 → 531,
  tetto 202 769 → 1 825 (51 520 triangoli). Il `legacy` qui misura 20 ms e
  non 13,4: il giro passa anche da vicino (distanza 4,5). Banco
  `--profile` su affollato (finestra 1280×720, `dbus-run-session` perché
  l'app era aperta): UI p50/p90 14,8/19,5 → 1,2/1,7 ms, raster
  1,0/1,3 → 0,8/1,0 ms, over_16ms 190/574 → 0/691. PNG prima/dopo identiche
  al pixel. Scelte di Claude su delega (2026-11-12): `FrameInput` senza
  `ghosts`/`tier`/`lightNav` finché non arrivano i task che li usano (5 e
  3); `repaint` facoltativo finché il task 2 non porta la camera in un
  `ValueNotifier`; `shouldRepaint` per valore (`sameFrameInput`), perché
  con una chiusura nuova a ogni build l'identità ridisegnerebbe a ogni
  ricostruzione fino al task 2; cache dei triangoli in `Float64List`
  (stessi conti, bit per bit, del pittore di prima); `RoomFrame.depths` in
  più per i test; i buffer d'uscita sono nuovi a ogni fotogramma (quello
  di prima resta valido), si riusano solo quelli di lavoro; il banco
  `--profile` non ha `tetto` (i modelli sintetici non passano dal negozio
  finto).

### Task 2: ricostruzioni mirate e stanza ferma
**Files:** `screens/workspace3d_screen.dart` (`_camera` →
`ValueNotifier`, `_move`, `_dragTo`, `_dragShown`, `invalidDrag`,
`_ProjectedLayer`, Core), `render/room_painter.dart` (griglia, `repaint`),
`render/selection_painter.dart` (`repaint`), `widgets/office_live_layer.dart`
(camera da `ValueListenable`), `widgets/office_overlay.dart`
(`OfficeTag` conta le build),
`lib/features/dashboard/widgets/hud/jarvis_core.dart` (`maxFps`),
`test/features/workspace3d/room_rebuilds_test.dart` (nuovo),
`test/features/workspace3d/render/room_painter_test.dart` (nuovo o
esteso).
- [x] **Prima la misura**, `room_rebuilds_test.dart` (tempo finto,
  `RoomCounters.reset()` dopo il primo fotogramma, scena `affollato` dal
  fake store, ascolto ambientale finto con un `StreamController` del
  livello): (1) un livello audio nuovo → `screenBuilds`; (2) un passo di
  camera (freccia →) → `screenBuilds`, `tagBuilds`, `scenePaints`,
  `roomPaints`; (3) 60 `pump(16 ms)` col Core visibile → `corePaints`;
  (4) un trascinamento di un cubo con 5 eventi nella stessa cella della
  griglia → chiamate a `shapeTris` (contatore in `RoomCounters`) e a
  `WorkspaceSceneController.check`; (5) **stanza ferma**: niente segni vivi,
  niente audio, 5 s di `pump(100 ms)` → `scenePaints + roomPaints`. Si
  scrivono i numeri di oggi nel test come commento e nel commit (attesi:
  (1) 1, (2) 1 / N targhette / 2 / 1, (3) 60, (4) 5 e 5, (5) 0).
- [x] La camera in un `ValueNotifier<OrbitCamera>`; `_move` mette la posa
  in attesa e la applica **una volta per fotogramma**
  (`SchedulerBinding.instance.scheduleFrameCallback`, più eventi nello
  stesso fotogramma = un solo cambio). `RoomPainter`, i due `ScenePainter`,
  `SelectionPainter` e `OfficeLiveLayer` ricevono il notifier come
  `repaint:`/`ValueListenable`; Core, targhette e scritte proiettate stanno
  in `_ProjectedLayer` (un `ValueListenableBuilder`) e i widget delle
  targhette sono in una mappa per `OfficeMember`: stesso membro → stessa
  istanza, l'elemento non si ricostruisce. Intestazione, striscia, footer,
  barra e Scheda stanno fuori.
- [x] Il livello audio in un `Consumer` attorno a `JarvisCore`, non in
  `build()`. `JarvisCore` prende `int? maxFps` (null = vsync, come sulla
  plancia): con un valore, il suo orologio è un `Timer.periodic` di
  `1000 ~/ maxFps` ms (stesso schema di `OfficeLiveLayer`), fermo con
  `reduceMotion`, animazioni di sistema spente o `TickerMode` spento. Nella
  stanza `maxFps: 30` (dal task 3 lo dà la tabella).
- [x] Trascinamento: la posizione in un `ValueNotifier<Placement?>`;
  l'entità mostrata in cache per `(id, Placement)` (stessa cella → stessa
  istanza → mesh già in cache); `invalidDrag` calcolato in
  `_onPanUpdate` **solo quando la cella cambia**, mai in `build()`.
- [x] Griglia: per ogni faccia un solo `Path` (`moveTo`/`lineTo` di tutti i
  segmenti, tagliati con `clipSegmentToNear`) e un `drawPath`.
- **Test** `room_rebuilds_test.dart`, dopo: (1) `screenBuilds == 0`, e il
  `Consumer` del Core si ricostruisce una volta; (2) `screenBuilds == 0`,
  `tagBuilds == 0`, `scenePaints == 2`, `roomPaints == 1`; (3)
  `corePaints <= 31`; (4) `shapeTris` 0 volte, `check` 1 volta; (5)
  `scenePaints + roomPaints == 0`. Con l'ascolto ambientale acceso per 3 s
  (50 livelli al secondo) `screenBuilds == 0`. Le targhette sono ancora
  nel posto giusto dopo il passo di camera (`tester.getCenter` del tag ==
  proiezione del punto sopra la testa, entro 0,5 px).
  `room_painter_test.dart`: con un `Canvas` che registra, la stanza dà 0
  `drawLine` e al più un `drawPath` di griglia per faccia visibile.
  `jarvis_core_test.dart`: `maxFps: 30` → 60 `pump(16 ms)` danno ≤ 31
  paint; senza `maxFps` restano 60 (la plancia non cambia).
- **Gate:** i tre comandi; il banco `--profile` su `affollato` con l'orbita
  (UI p90 prima/dopo nel commit); le PNG del test esistente uguali a quelle
  del task 1.
- **Commit:** `perf: rebuild only what the camera and the voice move in the 3D room`.
- **Esito (2026-11-12).** Contati coi test di `room_rebuilds_test.dart`
  (scena affollata + un cubo), prima → dopo: (1) un livello della voce 1 →
  0 ricostruzioni dello schermo (151 → 0 per 3 s di ascolto); (2) un passo
  di camera 1 → 0 ricostruzioni, 6 → 0 targhette, paint 2 oggetti e 1
  stanza (invariati, ed è il minimo); (3) Core 60 → 31 paint in 60
  fotogrammi da 16 ms; (4) nella cella del cubo 0 forme e 1 controllo
  (il controllo ora fuori da `build`), e un livello della voce durante il
  trascinamento non ricontrolla né rifà la forma; (5) stanza ferma 0 → 0.
  Banco `--profile` su affollato (1280×720, `dbus-run-session`): UI
  p50/p90 1,2/1,7 → 0,77/1,05 ms, raster 0,8/1,0 → 0,84/0,99 ms,
  over_16ms 0. PNG identiche al byte a quelle del task 1. Scelte di Claude
  su delega (2026-11-12): `RoomCounters.corePaints` tolto e sostituito da
  `JarvisCore.debugPaints` (il contatore della stanza è Dart puro, lo
  compila il banco della CPU, e non può importare la plancia);
  `RoomCounters.shapeTris` e `checks` in più; `kRoomCoreFps = 30` nello
  schermo finché il task 3 non lo porta nella tabella; lo «strato
  proiettato» è un `ListenableBuilder` su camera e trascinamento, coi
  pittori, il fondo, le targhette, le scritte e il Core come istanze già
  fatte (memo per membro, scritta e misura del Core).

### Task 3: costo adattivo
**Files:** `render/room_quality.dart` (nuovo), `render/shape_mesh.dart`
(dettaglio, `smallHead`), `render/room_frame.dart` (livello, testa piccola,
oggetti piccoli, navigazione leggera), `providers/room_quality_provider.dart`
(nuovo: scelta salvata, governatore, misura p90),
`screens/workspace3d_screen.dart` (menu «Qualità», annuncio, navigazione
leggera), `widgets/office_live_layer.dart` (`liveFps`), `guide/room_guide.dart`
(parole), `tool/workspace3d_bench.dart` (profili),
`test/features/workspace3d/render/room_quality_test.dart` (nuovo),
`test/features/workspace3d/render/room_quality_guard_test.dart` (nuovo).
- [x] **Prima la misura.** Il banco prende `--tier=full|balanced|essential|all`
  e `--light-nav`: per ogni scena triangoli emessi e µs p50/p90 per
  livello. Si fa girare con `all` prima di toccare la tassellazione (oggi
  tutti i livelli danno gli stessi numeri) e dopo.
- [x] `kRoomTiers` come nelle Interfaces; `shape_mesh.dart` legge spicchi
  e anelli **solo** da `detail`; la cache delle mesh è per livello. Testa e
  accessori ridotti quando l'altezza proiettata della testa è sotto
  `headMinPx`; un'entità la cui scatola proiettata ha la diagonale sotto
  `itemMinPx` non si disegna (mai una postazione: il corpo resta, ridotto).
- [x] `RoomQualityGovernor` per «Automatico» (predefinito): gradini =
  risparmio energetico (1) + GPU in uso (`InferenceActivity.value.busy`,
  1) + lentezza (0-2: +1 dopo `kStepDownAfter` con p90 sopra
  `kFrameBudgetMs`, −1 dopo `kStepUpAfter` sotto); livello = Piena +
  gradini, al massimo Essenziale. Una scelta fissa vince sul governatore. Il
  p90 viene da `addTimingsCallback` (finestra di 2 s, `totalSpan`), solo
  mentre la stanza è sullo schermo.
- [x] Ogni cambio di gradino si dice **una volta**: esito `info` e
  annuncio, parole da `room_guide.dart`:
  `String tierWords(RoomTier t, TierReason why)` → «Stanza in
  «Bilanciata»: la GPU sta lavorando.», «… : risparmio energetico acceso.»,
  «… : i fotogrammi erano lenti.», «Stanza di nuovo in «Piena».».
- [x] Lo strato vivo a `liveFps` (Essenziale: fermo, segni nello stato
  finale definito), il Core a `coreFps` (Essenziale: `reduceMotion`).
- [x] Navigazione leggera: durante orbita, zoom e frecce della camera il
  frame usa la tassellazione e `itemMinPx` di Essenziale; il pieno
  dettaglio torna `kLightNavHold` dopo l'ultimo movimento (un `Timer`
  solo, rimpiazzato a ogni movimento).
- [x] Menu «Qualità» nell'intestazione (`workspace3d.quality`, Tooltip
  «Qualità della stanza: Automatico (ora Bilanciata)»), voci
  `workspace3d.quality.auto|full|balanced|essential`.
- **Test** `room_quality_test.dart`: **parità** della tabella (i 27 numeri
  esatti di `kRoomTiers`, come `defaults_parity_test.dart`); per ogni
  forma × livello ogni vertice di `shapeTris` sta dentro `aabbOf` della
  stessa entità (proprietà su 200 forme casuali, seme fisso) e così le parti
  di 50 postazioni casuali con `smallHead`; triangoli della scena
  `affollato`: Bilanciata < 70 % e Essenziale < 45 % di Piena; governatore
  con orologio finto: GPU occupata → Bilanciata subito con `TierReason.gpu`;
  p90 22 ms per 1,9 s → nessun cambio, a 2,1 s → un gradino `slow`; poi p90
  10 ms per 9 s → niente, a 10,1 s → su con `recovered`; risparmio + GPU +
  lento → Essenziale e mai oltre; scelta `full` con GPU occupata → Piena;
  `update` senza cambi restituisce null (niente annunci doppi).
  `room_quality_guard_test.dart`: il sorgente di `render/shape_mesh.dart`
  non contiene `_cylinder(`, `_sphere(`, `_torus(` con un letterale numerico
  fra gli argomenti, e nessun file di `lib/features/workspace3d/` tranne
  `room_quality.dart` contiene `liveFps:`/`coreFps:` con un numero.
  In `workspace3d_screen_test.dart`: GPU occupata (meter finto con una
  chiamata aperta) → «Stanza in «Bilanciata»: la GPU sta lavorando.»
  annunciato una volta (due rebuild dopo, ancora una); orbita col mouse → `RoomCounters.last` con meno
  triangoli di prima; 300 ms dopo l'ultimo movimento → di nuovo quelli
  pieni. Prefs con `workspace3d_quality_v1 = 'boh'` → `auto`.
- **Gate:** i tre comandi; il banco con `--tier=all` e con `--light-nav`
  (numeri per livello nel commit); il banco `--profile` su `tetto`.
- **Commit:** `perf: step the 3D room's detail down on its own when the GPU or the frames are busy`.
- **Esito (2026-11-12).** Banco CPU (AOT, 120 pose × 3 giri, 1600×900),
  triangoli della scena / emessi p50 / µs p50 per livello; prima tutti i
  livelli davano gli stessi numeri (affollato 6 558 / 3 246 / 160 µs,
  dodici 11 520 / 5 714 / 289, tetto 51 520 / 25 325 / 1 431). Dopo:
  affollato Piena 6 558 / 3 246 / 161, Bilanciata 4 022 (61 %) / 1 968 /
  98, Essenziale 2 814 (43 %) / 1 399 / 71, navigazione leggera 85 µs;
  dodici 11 520 / 290 µs → 7 200 / 188 → 5 184 / 143 (leggera 141);
  tetto 1 419 → 1 290 → 1 249 µs (i 40 000 triangoli dei modelli non
  hanno spicchi). Banco `--profile` (1280×720, `dbus-run-session`, orbita
  in navigazione leggera): affollato UI p50/p90 0,75/1,13 ms, raster
  0,74/1,01, over_16ms 0; dodici UI 0,63/0,80, raster 0,72/0,89, 0 —
  come al task 2 entro il rumore (il fotogramma costava già ~0,2 ms);
  `tetto` non c'è nel banco `--profile` (vedi task 1). PNG: la stanza
  identica a Piena, l'intestazione col menu «Qualità»; Bilanciata ed
  Essenziale guardate a parte (foto temporanee, non tenute: le foto nuove
  sono il task 9). Scelte di Claude su delega (2026-11-12):
  **`headMinPx` 16 px e non 40**: misurato a 1440×900 dalla camera di
  partenza, le teste fanno 19-43 px, e a 40 quasi ogni corpo perdeva gli
  accessori scelti dalla persona già all'ingresso; a 16 si riducono solo
  le postazioni in fondo con la camera lontana (gli altri 26 numeri come
  sopra); `buildRoomFrame(…, lod: false)` per il confronto col pittore di
  prima (la parità del task 1 resta esatta); si annuncia solo un cambio
  mentre la stanza è sullo schermo (entrare non è un cambio, e una scelta
  dal menu la dice il menu); `roomQualityProvider` vive quanto l'app (il
  governatore ricorda i gradini fra una visita e l'altra; con
  `autoDispose` la sua chiusura lasciava un timer dopo lo smontaggio) e si
  rilegge ogni secondo solo mentre ha un conto in corso, così una stanza
  ferma risale da sola; box e piani hanno una forma sola per tutti i
  livelli; gli oggetti piccoli contano in `stats.culled` (`FrameStats`
  non cambia); in navigazione leggera la soglia degli oggetti è la più
  alta fra il livello e Essenziale; fermo, lo strato vivo torna allo stato
  finale definito (orologio a 0); `JarvisCore` ora rifà il suo timer
  quando cambia `maxFps` (prima restava al ritmo vecchio, e il Core non
  sarebbe sceso a 15).

### Task 4: lettore tollerante e op `rename`
**Files:** `scene/scene_ops.dart` (`UnknownOpException`, `RenameEntity`),
`scene/scene_codec.dart` (`kSceneSchemaVersion = 2`, `layerSchemaVersion`,
`migrate(readsUpTo:)`), `scene/entity.dart` (`renamed`), `scene/layers.dart`
(`resolveLayers`), `scene/validator.dart` (`touchesWorkstation`, nome
valido), `scene/editing.dart` (`compactOps`), `data/workspace_store.dart`
(`ReadOnlyReason.newerOp`, `read()`), `guide/room_guide.dart`
(`readOnlyWords`, `undoWords`), `screens/workspace3d_screen.dart`
(`_rename`), `test/features/workspace3d/fixtures/user_v2_rename.json`
(nuova), `test/features/workspace3d/fixtures/user_future_op.json` (nuova).
- [x] `SceneOp.fromJson`: `rename` → `RenameEntity`; un `op` ben fatto ma
  sconosciuto → `UnknownOpException(op)`; il resto come oggi.
- [x] Store: `read()` prende `UnknownOpException` come
  `NewerSchemaException`: avviso «‹Il file delle tue modifiche› contiene una
  modifica che questa versione non conosce («‹op›»): la stanza resta in
  sola lettura e il file resta dov'è.», `block(ReadOnlyReason.newerOp)`;
  **nessun** `rename` in `.bad`. `readOnlyWords(newerOp)`: «La stanza
  contiene modifiche fatte da una versione più nuova di BrainiacPlus. Qui la
  mostro vuota e non salvo niente, così non si perde nulla: aggiorna l'app
  per rivederla.».
- [x] Codec: `encodeLayer` scrive `schemaVersion: layerSchemaVersion(l)`;
  `encodeIndex` resta a 1. Così una build di prima di questo task, che
  legge fino a 1, vede `user.json` con un `rename` come «più nuovo» (sola
  lettura) e non lo sposta in `.bad`.
- [x] `resolveLayers`: `RenameEntity` su un oggetto che c'è →
  `current.renamed(name)` (componenti identici, nessuna adozione); su uno
  che non c'è → saltata come le altre. `validateOps`: nome che non passa
  `cleanName` (vuoto, controlli, oltre 80) → «nome non valido»;
  `touchesWorkstation(RenameEntity)` → vero solo se l'oggetto è una
  postazione (l'agente non rinomina postazioni).
- [x] `compactOps`: un `RenameEntity` più vecchio di un altro sullo stesso
  oggetto nella parte vecchia sparisce, come un `SetComponent`.
- [x] «Rinomina…» (F2) scrive `RenameEntity`, non più un `AddEntity`;
  `undoWords(RenameEntity, …, was:)` → «Annullato il nome nuovo: si chiama
  di nuovo «‹was›».» (la frase che oggi esce da `AddEntity` con `was`).
- **Test** `scene/scene_ops_test.dart` (nuovo):
  round trip di `RenameEntity`; `{'op':'teleport','id':'a'}` →
  `UnknownOpException` con `op == 'teleport'`; `{'op': 3}` e `{}` →
  `FormatException`. `layers_test.dart`: uno strato dell'agente aggiunge
  `lampada`, la persona la rinomina «Faro», lo strato si spegne → la stanza
  **non** ha `lampada` e `skipped` contiene ««lampada» non c'è (strato
  user)»; riacceso → «Faro». Rinominare un cubo con `DataBinding`,
  `Finish` e `Label3d` → stessi componenti (`mapEquals`). `scene/scene_codec_test.dart` (nuovo):
  uno strato con un `rename` → `schemaVersion == 2`; senza → 1;
  `migrate(json_v2, readsUpTo: 1)` lancia `NewerSchemaException` (la build
  vecchia, simulata) e **non** `FormatException`; la fixture `layer_v1.json`
  si legge uguale. `data/workspace_store_test.dart` (cartella
  temporanea): `user_future_op.json` copiata come `user.json` →
  `readOnlyReason == newerOp`, avviso con «teleport», nessun file `.bad-`
  nella cartella, `user.json` byte per byte uguale, e `save` lancia senza
  scrivere; `user_v2_rename.json` → si legge, il nome è quello nuovo.
  `room_guide_test.dart`: `readOnlyWords` per ognuna delle cinque cause
  non vuota e diversa; `undoWords(RenameEntity('cubo','Faro'), 'Faro', was: 'Cubo')`
  → la frase esatta. In `workspace3d_screen_test.dart`: F2 → «Faro» → il
  registro del fake ha un `RenameEntity`, Ctrl+Z → «Cubo».
- **Gate:** i tre comandi.
- **Commit:** `feat: read unknown room ops as read-only and rename with its own op`.
- **Esito (2026-11-12):** fatto. Un `op` ben fatto ma sconosciuto
  (`^[a-z][a-z0-9_]{0,31}$`) è `UnknownOpException`: lo store lo prende
  come una versione più nuova (`ReadOnlyReason.newerOp`, file intatto,
  nessun `.bad`), anche in uno strato dell'agente. Scelta di Claude su
  delega (2026-11-12): `validateOps` rifiuta un nome che `cleanName`
  cambierebbe (anche gli spazi ai lati), così da file o da proposta entra
  solo un nome che «Rinomina…» stesso avrebbe scritto; motivo: un filtro
  solo per tutte le strade. Il vecchio `AddEntity` con `was` resta
  descritto da Annulla come «nome nuovo»: i file salvati prima di questo
  task lo contengono ancora.

### Task 5: op `group`, lotti, e i loro primi usi
**Files:** `scene/scene_ops.dart` (`GroupOp`, `flatOps`), `scene/layers.dart`
(`resolveLayers`, conteggio di `kMaxLayerOps`), `scene/validator.dart`
(`validateOps`, `touchesWorkstation`, l'agente non manda gruppi),
`scene/editing.dart` (`compactOps`, `groupSpot`, `officeSeats`),
`providers/workspace_scene_provider.dart` (`SceneBatch`, `beginBatch`,
`stage`, `stageOp`, `previewOf`, `commitBatch`), `guide/room_guide.dart`
(`undoWords(GroupOp)`), `widgets/edit_bar.dart` (`MultiSelectionBar`),
`widgets/room_panels.dart` («Svuota la stanza…» nell'Elenco, scelta del
progetto), `widgets/room_welcome.dart` («Disponi l'ufficio…»),
`screens/workspace3d_screen.dart` (`_picked`, `_duplicatePicked`,
`_clearRoom`, `_arrangeOffice`, anteprima), `render/room_frame.dart`
(fantasmi, alfa 0,45).
- [x] `GroupOp`: `fromJson` rifiuta un gruppo dentro un gruppo, un gruppo
  vuoto e più di `kMaxGroupOps` figli (`FormatException`: è un'op che
  questa versione conosce, scritta male); i figli contano in
  `kMaxLayerOps`. `resolveLayers` applica i figli in ordine come se fossero
  in fila. `validateOps` lavora su `flatOps(ops)` (bloccati, postazioni,
  id) e valida lo **stato finale**; `fromAgent` con un `GroupOp` →
  «una proposta è già un lotto: niente gruppi dentro». `undoUser` toglie il
  gruppo intero (è un'op sola). `compactOps`: nella parte vecchia il gruppo
  si appiattisce prima delle regole; nella coda resta intero.
- [x] Lotti nel controller (Interfaces): `stage` calcola il posto contro lo
  stato più le op già nel lotto; `commitBatch` in coda, una `GroupOp` con
  `label`, un'unica riga di cronologia `{'op':'group', 'label', 'count'}`.
- [x] **Selezione multipla**: Maiusc+tocco su un oggetto (mai una
  postazione: «Le postazioni si spostano una per volta») lo aggiunge o lo
  toglie; Esc o «Fatto» la svuotano. «Duplica (N)» (anche Ctrl+D con due o
  più scelti): copie con gli stessi componenti e le stesse distanze fra
  loro, spostate tutte insieme da `groupSpot`; un lotto; le copie diventano
  la selezione; esito «Copiati N oggetti accanto: Ctrl+Z li toglie tutti.».
- [x] «Svuota la stanza…» in cima all'Elenco (`workspace3d.list.clear`,
  spento senza oggetti da togliere): conferma «Tolgo N oggetti dalla stanza;
  le postazioni restano. Ctrl+Z li rimette tutti.» con «Svuota»
  (`workspace3d.clear.confirm`) e «Non ora»; un lotto di `RemoveEntity` per
  ogni entità senza `Workstation` e non bloccata.
- [x] «Disponi l'ufficio…» (`workspace3d.welcome.arrange`, primo pulsante
  della card del primo ingresso, e voce del Catalogo sopra le Postazioni):
  si sceglie un progetto (stessa lista di `StationChooser`), se ne legge la
  squadra (`projectAgentsProvider`), si prendono il generalista e i
  sottoagenti con `canPlace` (al più 12 meno le postazioni che ci sono),
  e si mettono in un lotto partendo da `officeSeats(n)`. **Anteprima**: le
  entità di `previewOf` disegnate come fantasmi e una barra
  `workspace3d.arrange` «Metto N postazioni per «‹progetto›»: confermi?»
  con «Mettile» (`workspace3d.arrange.confirm`) e «Non ora»
  (`workspace3d.arrange.cancel`). Niente si scrive senza «Mettile»; chi è
  rimasto fuori (illeggibile, già seduto, oltre il tetto) è detto nella
  barra.
- [x] `undoWords(GroupOp)` → «Annullato in un passo: «‹label›» (N
  modifiche).»; il Tooltip di Annulla lo stesso.
- **Test** `scene/group_test.dart` (nuovo): round trip; gruppo annidato,
  vuoto, con 129 figli → `FormatException`; uno strato con 4 999 op
  normali + un gruppo da 2 → oltre `kMaxLayerOps`; un gruppo con
  `AddEntity(core)` dentro → `validateOps` dà «è bloccato» (nessun lock
  aggirato); una proposta dell'agente con un gruppo → rifiutata; un gruppo
  della persona che aggiunge A e poi toglie A → nessun problema (stato
  finale); due `AddEntity` del gruppo nello stesso posto → «si compenetra»;
  `compactOps` su 1 100 op con gruppi → stessa `hash` di `resolve`, e
  l'ultimo gruppo ancora un'op sola. `editing_test.dart`: `groupSpot` di
  due cubi che si toccano in una stanza piena a sinistra → stesso delta per
  tutti e due, multiplo di `kGridStep`; `officeSeats(12)` → 12 posti
  distinti, ognuno con `rotY` che guarda il Core entro 1e-9, nessuna coppia
  di ingombri `kWorkstationSize` che si compenetra. `workspace_scene_provider_test.dart`:
  `beginBatch` + 3 `stage` + `commitBatch` → `user.ops.length` +1, tre
  entità nuove, **un** `undo` le toglie tutte; una modifica in mezzo
  (`applyUser` fra begin e commit) → il messaggio esatto «La stanza è
  cambiata mentre preparavo …» e niente scritto. In
  `workspace3d_screen_test.dart`: Maiusc+tocco su due cubi →
  `workspace3d.multi` con «Duplica (2)»; Ctrl+D → 4 cubi, Ctrl+Z → 2;
  Svuota con 3 cubi e 2 postazioni → restano le 2 postazioni, Ctrl+Z → 5
  entità; «Disponi l'ufficio…» con un progetto finto di 3 sottoagenti →
  barra con «Metto 4 postazioni», la scena **senza** postazioni finché non
  si tocca «Mettile», poi 4 `Workstation`, Ctrl+Z → 0; «Non ora» → nessuna
  op nel registro.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: undo room batches in one step and use them to duplicate, clear and arrange the office`.
- **Esito (2026-11-12):** fatto. `GroupOp` (`label` al più 120 caratteri
  senza controlli, da 1 a `kMaxGroupOps` figli, mai annidato) si legge,
  si valida (anche fatto a mano) e si risolve aperto da `flatOps`; i figli
  contano nel tetto dello strato già prima di leggerli; uno strato con un
  gruppo si scrive con lo schema 2. Il controller ha `beginBatch`,
  `stage`, `stageOp`, `previewOf`, `commitBatch` e in più
  `checkStaged` (le copie di un gruppo provate tutte insieme, un
  controllo solo per ogni spostamento di `groupSpot`) e `checkAll`; la
  compattazione e il tetto `kMaxUserOps` contano i figli uno per uno.
  Scelte di Claude su delega (2026-11-12):
  (1) `officeSeats`: dodici posti fissi su due cerchi (2 m sugli assi,
  3,25 m; le diagonali a 2,25 m per asse), i primi otto dietro e ai lati;
  il nono e oltre chiudono il cerchio davanti. Motivo: con l'ingombro
  delle postazioni ruotate (il validatore le gonfia) dietro e ai lati ne
  stanno otto, e il tetto è dodici: meglio davanti che fuori.
  (2) La domanda di «Disponi l'ufficio…» sta nella barra e va a Orca, non
  anche sotto la stanza; «Fatto» ed Esc della scelta multipla si dicono
  solo a Orca, come «Fatto» della barra solita. Motivo: un esito una
  volta, e la riga d'esito sposta la striscia «Ufficio».
  (3) La card del primo ingresso è larga fino a 840 px (i quattro
  pulsanti su una riga) e si misura dopo il fotogramma: quando va a capo
  sale, ma i pulsanti restano sopra il fondo. Motivo: il quarto pulsante
  la allungava fin sotto il fondo della stanza a 1000 × 700.
  (4) Il primo Maiusc+tocco tiene l'oggetto già scelto (se non è una
  postazione); una scelta che scende a uno torna la barra solita.
  Foto nuove: `disponi-anteprima`, `disponi-messo`, `gruppo`,
  `elenco-svuota` (13 nel test del primo ingresso).

### Task 6: il componente «Arredo»
**Files:** `scene/components.dart` (`FurniturePart`, `Furniture`, codec),
`scene/furniture.dart` (nuovo, `furnitureFrom`), `scene/validator.dart`
(`baseSizeOf`, `aabbOf`, regole), `render/shape_mesh.dart`
(`r1Support(Furniture)`, `furnitureTris`), `render/room_frame.dart` (le
parti, cache per entità), `widgets/room_panels.dart` (`describeEntity` →
«arredo»), `widgets/edit_bar.dart` («Colore…» assente su un arredo,
«Salva come arredo…» nella barra multipla), `screens/workspace3d_screen.dart`
(`_saveFurniture`), `guide/room_guide.dart`.
- [x] `Furniture` (`kind: 'furniture'`): `size` (l'ingombro, stessi limiti
  di `Shape.size`) e da 1 a `kFurnitureMaxParts` parti; JSON solo dei campi
  diversi dal predefinito, come gli altri componenti.
- [x] Validatore: ogni parte con misure finite e positive, `emissive` in
  [0, 1], scatola della parte **dentro** l'ingombro (eps 1e-6), parti che
  si toccano soltanto (`Aabb.overlaps` falso fra ogni coppia); `aabbOf` =
  ingombro × scala, ruotato come oggi. Un `Furniture` con un `Shape` sulla
  stessa entità: vince `Furniture` (precedenza delle Interfaces).
- [x] `furnitureFrom`: da 2 a 8 entità con `Shape` (niente postazioni,
  modelli, pannelli: «Un arredo si fa solo con forme»), stessa `rotY`
  («Ruota le forme allo stesso modo prima di unirle»), il grafo dei
  contatti connesso («Le forme devono toccarsi»); parti nel riferimento
  della rotazione comune, la scala di ognuna dentro misura e offset, il
  colore dal suo `Finish`; l'ingombro è la scatola che le contiene;
  `Placement` al centro dell'ingombro.
- [x] Disegno: `furnitureTris` come `workstationTris` (ogni parte una
  forma, al suo offset scalato e ruotato), in cache per entità e livello;
  un `UnknownComponent` di tipo `furniture` (build vecchia simulata) resta
  intero nel JSON e non si disegna.
- [x] «Salva come arredo…» (barra multipla): nome proposto «Arredo»
  (`cleanName`), poi `personalCatalogProvider.add(entity, name)`; la stanza
  non cambia; esito «Salvato nel tuo catalogo come «‹nome›»: rimettilo dal
  Catalogo.». Rimesso dal Catalogo è **un** `AddEntity` (un oggetto, un
  Annulla) e passa da `freeSpot`.
- **Test** `scene/furniture_test.dart` (nuovo): round trip del componente;
  decodifica con un codec che non conosce `furniture` (fingere: leggere il
  JSON come `UnknownComponent`) e riscrittura → JSON identico; **proprietà**
  (500 casi, seme fisso): da 2 a 8 cubi/cilindri/sfere casuali che si
  toccano su una faccia, stessa `rotY` casuale → `furnitureFrom` dà un'entità
  che `validateScene` accetta, ogni vertice di `furnitureTris` dentro
  `aabbOf`, nessuna coppia di parti che si compenetra; i rifiuti con le
  frasi esatte (una postazione; due forme distanti 1 cm; `rotY` diverse; 9
  forme); validatore: una parte che esce dall'ingombro di 1 mm →
  «una parte esce dall'ingombro»; due parti che si compenetrano →
  «due parti si compenetrano». `render/shape_mesh_test.dart`:
  `r1Support(Furniture) == drawn`. In `room_my_catalog_test.dart`: tre
  cubi colorati che si toccano, Maiusc+tocco, «Salva come arredo…» → una
  voce del catalogo con un `Furniture` di 3 parti coi tre token; tolti i
  cubi, rimesso dal Catalogo → un'entità, un `AddEntity`, Ctrl+Z la toglie.
- **Gate:** i tre comandi; il banco (scena `affollato` + 4 arredi da 8
  parti: costo per fotogramma nel commit); PNG.
- **Commit:** `feat: add the «Arredo» component for creations of up to eight shapes`.
- **Esito (2026-11-12):** fatto. `Furniture` (`final class`, `parts`
  sempre scritte, il resto solo se diverso dal predefinito) si legge, si
  valida (`furnitureProblem`: misure, da 1 a 8 parti, parti dentro
  l'ingombro con eps 1e-6, luce fra 0 e 1, parti che si toccano soltanto)
  e si disegna parte per parte (`furnitureTris`, in cache per entità e
  livello in `furnitureTrisOf`); precedenza `Workstation` > `Furniture` >
  `Shape` > `MeshRef` in `baseSizeOf`, `meshShapeOf`, `modelOf`,
  `drawableShapeOf`, `entityLookOf`, `describeEntity` e nei conti dei
  triangoli. Banco (`arredi` = `affollato` + 4 arredi da 8 parti, 10 158
  triangoli; 5 giri da 120 pose): Piena p50 250 µs / p90 271 µs contro
  162 / 187 di `affollato` (6 558 triangoli) — Bilanciata 150 / 155,
  Essenziale 102 / 107.
  Scelte di Claude su delega (2026-11-12):
  (1) Una forma con una scritta, un valore vivo o un componente
  sconosciuto non entra in un arredo: «‹nome› ha una scritta o un valore
  vivo: un arredo tiene solo forma e colore.». Motivo: perderli in
  silenzio è peggio di una frase che dice cosa togliere.
  (2) Un valore vivo su un arredo (scritto a mano o da un file) vale per
  tutto l'arredo: lo nasconde, lo accende, o lo abbassa attorno alla base
  dell'ingombro, come un oggetto solo. Motivo: la stessa regola di ogni
  altro oggetto, e la scatola validata non si supera mai.
  (3) `furnitureFrom` tiene le altezze della stanza (la rotazione non le
  tocca): un arredo di forme appoggiate a terra resta esattamente a terra.
  Motivo: con le altezze relative l'arrotondamento lo metteva a −1e-17 e il
  validatore lo rifiutava («esce dalla stanza»), trovato dal test di
  proprietà.
  (4) «Si toccano» vale su una faccia, uno spigolo o un punto (scatole a
  meno di 1e-6); due forme che si compenetrano non si uniscono. Motivo: è
  la regola delle scatole che il validatore usa già.
  (5) Su un arredo «Colore…» non c'è e il tasto C dice «Un arredo tiene i
  colori delle sue forme.». Motivo: un `Finish` sull'arredo non cambierebbe
  niente di visibile.
  (6) La scena `arredi` del banco sta fuori da `benchScenes()`: il test di
  parità col pittore di prima (che gli arredi non li conosce) resta com'era.
  Nessuna foto nuova qui: `arredo` è del task 9.

### Task 7: file di condivisione locali
**Files:** `data/share_file.dart` (nuovo), `data/workspace_store.dart`
(`readModelBytes`, `readShare`), `providers/workspace_scene_provider.dart`
(`importShare`: modelli in libreria e posa come lotto),
`widgets/room_panels.dart` («Esporta…» nel menu di una voce di «Il mio
catalogo», «Importa una creazione…» nel Catalogo, pannello dei mancanti),
`screens/workspace3d_screen.dart` (`_exportSaved`, `_importShare`,
anteprima), `test/features/workspace3d/data/share_file_test.dart` (nuovo).
- [x] **Esporta…** (`workspace3d.catalog.mine.<id>.export`): una voce del
  catalogo in `<slug>.brainiac3d.json` scelto con
  `FilePicker.platform.saveFile`; dentro l'entità e i `.glb` dei suoi
  `MeshRef` letti con `readModelBytes` (impronta ricontrollata). Una voce
  con una postazione non si esporta (non ci può essere: guardia).
- [x] **Importa una creazione…** (`workspace3d.catalog.share`):
  `pickFiles(allowedExtensions: ['json'])`; prima della decodifica, file
  oltre `kShareMaxBytes` → «Il file è troppo grande (‹n› MB, al massimo
  48).». `decodeShare` in un isolate: `format` diverso → «Non è una
  creazione di BrainiacPlus.»; `schemaVersion` più nuovo → rifiutato con
  «Questa creazione è stata salvata da una versione più nuova di
  BrainiacPlus (schema ‹n›): aggiorna l'app per aprirla.»; più di
  `kShareMaxEntities` → rifiutato. Per ogni modello: base64 valido, sha256
  **ricalcolato** uguale a quello dichiarato, `readGlb` dice di sì,
  `kMaxGlbBytes` rispettato; uno che non passa va in `dropped` («Il modello
  «‹nome›» non passa il controllo: ‹perché›») e le entità che lo usano
  restano fuori («Senza il suo modello, «‹nome›» resta fuori»). Postazioni
  fuori («Le postazioni non viaggiano: legano gli agenti di questa
  macchina»). Ogni entità passa da `SceneEntity.fromJson` (componenti
  sconosciuti conservati) e poi dal validatore alla posa.
- [x] Anteprima fantasma con `groupSpot` e la barra
  `workspace3d.share` «Metto «‹nome›» (N oggetti): confermi?» con
  l'elenco di ciò che resta fuori (`workspace3d.share.dropped`, sempre
  leggibile da Orca); «Mettila» importa i modelli in libreria
  (`importAsset`, che rilegge di nuovo) e posa le entità in **un** lotto;
  «Non ora» non scrive niente, nemmeno in libreria. Niente rete.
- **Test** `share_file_test.dart`: `encodeShare` → `decodeShare` identico
  (entità `==`, byte dei modelli uguali); `schemaVersion: 2` →
  `NewerSchemaException`; un modello coi byte cambiati e la vecchia
  impronta → in `dropped`, l'entità che lo usa assente, le altre presenti;
  base64 rotto → in `dropped`; un `.glb` che `readGlb` rifiuta (fixture di
  `glb_fixtures.dart`) → in `dropped` col perché del lettore; una
  `Workstation` → fuori con la frase esatta; 17 entità → `FormatException`;
  un componente sconosciuto → conservato. In
  `workspace3d_screen_test.dart` (file finti dal picker): import di una
  creazione con due cubi e un modello buono → anteprima, nessuna op e
  nessun file nella libreria del fake finché non si conferma; «Mettila» →
  **una** `GroupOp` con 3 `AddEntity`, il modello in libreria, Ctrl+Z → le
  3 entità tolte (il modello resta in libreria); import con un modello
  rovinato → `workspace3d.share.dropped` con la frase esatta e 2 entità
  posate.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: export and import room creations as local .brainiac3d.json files`.

### Task 8: l'ufficio onesto
**Files:** `office/presence.dart` (`alsoNeedsYou`, `waitingTaskId`,
`presenceWords`, `presenceShort`, `officeUrgency`, `presenceAnnouncements`),
`office/phase_dwell.dart` (nuovo), `office/office_live.dart`
(`officeTasks(seen:)`), `providers/office_presence_provider.dart`
(`PhaseDwell` con un `Timer`, `officeSeenProvider`),
`lib/features/ai_assistant/services/background_agent_queue.dart`
(`letGo`), `widgets/agent_card.dart` (sezione «Aspetta te», «Lascia
stare», Ctrl+Invio, «visto»), `widgets/office_overlay.dart` (glifo),
`lib/core/theme/app_icons.dart` (`officeFree` → `LucideIcons.circle`),
`lib/features/dashboard/widgets/hud/jarvis_core.dart` (secondo commit).
- [x] **«Serve te» non sparisce sotto «Al lavoro».** In `derivePresence`,
  per ogni agente si contano i compiti `needsInput` (anche come figlio di
  squadra in corsa) che non sono la presenza mostrata: `alsoNeedsYou` e
  `waitingTaskId` (il più vecchio). `presenceWords`: «Al lavoro · passo 3 ·
  e 1 compito aspetta te» / «… · e 2 compiti aspettano te»;
  `presenceShort` → «Serve te · al lavoro»; glifo della targhetta la mano;
  `officeUrgency` → 0 come «Serve te»; la tinta del corpo resta quella del
  lavoro (è vero che lavora). `presenceAnnouncements`: `alsoNeedsYou` da 0
  a > 0 per lo stesso agente → ««‹nome›» ha un compito che aspetta te.»,
  una volta. La Scheda di quell'agente mostra il compito che aspetta (la
  domanda, «Rispondi e riprendi», «Lascia stare») sopra quello al lavoro.
- [x] **Permanenza minima della fase**: `PhaseDwell.offer` tiene la parola
  mostrata almeno `kPhaseDwell`; una parola nuova prima del tempo aspetta
  (`recheckIn`), poi passa l'**ultima** arrivata; il passaggio da al lavoro
  a un altro stato non aspetta mai (solo la parola della fase). Derivata dal
  tempo, mai salvata.
- [x] **«Fermo» resta finché non è visto**: `officeTasks` non fa invecchiare
  un compito `failed`/`interrupted` il cui id non è in `seen`; aprire la
  Scheda di un agente fermo mette quel `taskId` in `officeSeenProvider`;
  da lì vale la regola dei 10 minuti dalla fine.
- [x] **«Lascia stare»** (`workspace3d.card.letgo`) per un compito in
  «Serve te»: `letGo(id)` → `cancelled`, `finishedAt` ora, il riassunto
  chiude con «Lasciato stare dalla persona.», la run sospesa dimenticata
  (`_forget`), persistito; nessun lavoro sulla GPU. Esito «Lasciato stare:
  «‹nome›» è di nuovo pronta.».
- [x] **Ctrl+Invio** nel campo del compito = «Affida» (solo se il pulsante
  è acceso) e nel campo della risposta = «Rispondi e riprendi»; la voce non
  li preme mai (`office_guards_test.dart` resta verde).
- [x] **Parole**: `PresenceKind.free` → «Pronta» (`presenceShort`) e
  «Pronta per un compito» (`presenceWords`: Scheda, Tooltip, Orca); il
  glifo è il cerchio vuoto (`AppIcons.officeFree`); i test che dicono
  «Libera» si aggiornano (`presence_test.dart`, `agent_card_test.dart`,
  `office_voice_test.dart`), «Libera» della RAM non si tocca.
- [x] **Secondo commit**, la plancia: nel Core `'IDLE'` → `'PRONTO'`
  (`jarvis_core.dart`), il commento dello schermo che cita «IDLE»,
  `jarvis_core_test.dart`.
- **Test** `office/presence_test.dart`: **proprietà** (1 000 code casuali,
  seme fisso: compiti di 1-4 agenti, stati a caso, squadre con figli a
  caso, un `activeId` a caso): per ogni agente con almeno un compito
  `needsInput` (diretto o figlio `running` di una squadra in `needsInput`)
  la presenza è `needsYou` **oppure** ha `alsoNeedsYou > 0`, e
  `officeUrgency == 0`; al massimo una presenza `working` (l'invariante di
  oggi resta); il caso del difetto (A al lavoro su T1, T2 di A in
  `needsInput`) → `working`, `alsoNeedsYou == 1`, `waitingTaskId == 'T2'`,
  parole esatte; annuncio una volta su due derivazioni uguali.
  `office/phase_dwell_test.dart`: «legge» a 0 ms, «pensa» a 100 → mostra
  «legge» e `recheckIn == 200 ms`; a 300 → «pensa»; «scrive» a 310 e
  «usa run» a 400 → a 610 «usa run» (l'ultima), «scrive» mai vista; null a
  700 → resta «usa run» fino a 910. `office/office_live_test.dart`: un
  compito fallito 2 h fa, non visto → c'è; visto → sparito; un `needsInput`
  di 3 giorni → c'è. `test/features/ai_assistant/background_agent_queue_test.dart`: `letGo` su
  `needsInput` → `cancelled`, `finishedAt` presente, riassunto che finisce
  con «Lasciato stare dalla persona.», `canResume` falso; su un compito
  `running` o `queued` → niente cambia. `agent_card_test.dart`: Ctrl+Invio
  nel campo con testo → `onGive` una volta; con campo vuoto → mai;
  Ctrl+Invio nella risposta → `resume(answer:)` una volta; «Lascia stare»
  c'è solo in «Serve te»; la Scheda di un fermo aperta → l'id finisce in
  `officeSeenProvider`. Targhetta libera → `find.text('Pronta')` e
  Semantics «Gameplay, Pronta per un compito».
- **Gate:** i tre comandi; PNG.
- **Commit 1:** `fix: keep «Serve te» visible, hold phases, keep «Fermo» until seen, add «Lascia stare» and Ctrl+Enter`.
- **Commit 2:** `fix: say PRONTO instead of IDLE in the Core`.

### Task 9: le foto della stanza nuova
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`.
- [x] Nuovo `testWidgets('PNG del giro dei concorrenti')`, solo con
  `WORKSPACE3D_PNG`, stesso schema di `shot` e stesse misure (1440 × 900,
  salvo dove scritto). Scatti:
  `qualita-menu` (menu «Qualità» aperto, «Automatico (ora Bilanciata)»);
  `qualita-essenziale` (ufficio affollato in Essenziale);
  `navigazione-leggera` (a metà di un'orbita, dettaglio leggero);
  `sola-lettura-op` (stanza con un'op futura: banner e pannello «Avvisi»
  con «teleport»);
  `selezione-multipla` (tre cubi scelti, barra «Duplica (3)» e «Salva come
  arredo…»);
  `disponi-anteprima-4` (fantasmi di 4 postazioni e la barra «Mettile»;
  scelta di Claude su delega (2026-11-12): `disponi-anteprima` è già la
  foto del test del primo ingresso, con 5 postazioni, e resta sua);
  `svuota-conferma` (il dialogo con il numero di oggetti);
  `arredo` (un arredo di 3 parti nella stanza e la sua riga in «Il mio
  catalogo»);
  `importa-anteprima` (anteprima di una creazione con un modello lasciato
  fuori e l'elenco);
  `ufficio-serve-te` (un agente al lavoro con «Serve te · al lavoro», la
  striscia in ordine, la Scheda con «Lascia stare»);
  `pronta-1000` (1000 × 700: targhette «Pronta» e il Core con «PRONTO»).
- [x] I test esistenti restano com'erano (i loro nomi di file non cambiano).
- **Test:** senza la variabile il test passa senza fare niente; con la
  variabile gli undici file esistono e pesano più di 10 KB.
- **Gate:** i tre comandi, poi
  `WORKSPACE3D_PNG=<cartella> flutter test test/features/workspace3d/workspace3d_png_test.dart`
  e aprire **ogni** PNG (anche quelle dei test esistenti: il pittore nuovo
  le ridisegna tutte).
- **Commit:** `test: photograph the competitor round of the 3D room`.

## Fuori da questo giro
- Dalla spec dei concorrenti, «5. Dopo»: O2 (domande del background come
  card), linea del tempo di una run, «Rivedi», «Sala macchine», chip della
  presenza fuori dalla stanza, viste salvate e «Pianta», aggancio unico,
  «Allinea», «Riponi», preferiti, istantanee della stanza, «Vitali della
  stanza», «Non disturbare», seconda stanza oltre 12 postazioni, impostori,
  isolate per la proiezione, BSP.
- Nati qui e rinviati: «Togli (N)» e lo spostamento di una selezione
  multipla; «Unisci in un arredo» nella stanza (oggi l'arredo va solo nel
  catalogo); esportare la stanza intera; `toImageSync` dello strato fisso
  (solo se il banco del task 2 mostra il raster sopra budget a camera
  ferma).
- **Resta all'utente:** push e merge di `feat/workspace-office`; M5/R2/O8
  (Flutter ≥ 3.47.1, poi rifare i due banchi: Impeller cambia
  `drawVertices`); M6 (apt); M7 (modelli); la prova dal vivo di M3 su Qwen.

## Review Focus
1. **I due pittori non si dividono bene i triangoli** — un triangolo
  disegnato due volte (sopra e sotto il Core) o da nessuno dopo la ricerca
  binaria, o le due viste da due fotogrammi diversi: test (a) e (b) del
  task 1 (parità col multinsieme di `legacy`, `far ∪ near` disgiunti e
  completi) e `identical` dei due `frameFor` nel test (c).
2. **La cache del fotogramma o dei colori non si svuota** — una tinta di
  stato o un livello vivo che cambia con la camera ferma e la stanza che
  resta del colore vecchio (la cache dei colori per entità vive più a lungo
  di `shouldRepaint` di oggi): test (c) del task 1 (tinta cambiata → frame
  nuovo, torso diverso) e il test delle tinte riscritto su `buildRoomFrame`.
3. **Un `GroupOp` aggira un controllo che legge `entityId`** — un gruppo
  col Core dentro, una postazione infilata dall'agente in un gruppo, un
  conteggio di `kMaxLayerOps` che vede un gruppo come un'op: test del task
  5 (`AddEntity(core)` nel gruppo → «è bloccato», proposta con gruppo
  rifiutata, 4 999 + 2 oltre il tetto).
4. **Una build vecchia sposta in `.bad` il file con le op nuove** — oggi
  un'op sconosciuta è una `FormatException`; senza lo `schemaVersion: 2`
  nel file di chi usa `rename`/`group`, l'app di `main` metterebbe da parte
  le modifiche della persona: test del task 4 (`migrate(…, readsUpTo: 1)`
  lancia `NewerSchemaException`; `user_future_op.json` resta byte per byte
  e nessun `.bad-`).
5. **Un file di condivisione porta dentro un modello non controllato** —
  l'impronta dichiarata creduta invece che ricalcolata, o un modello
  importato in libreria prima della conferma: test del task 7 (byte
  cambiati con la vecchia impronta → in `dropped`; nessun file in libreria
  prima di «Mettila»).

## Esito della revisione (2026-11-12)
Quindici rilievi, tutti confermati leggendo il codice (o con un test rosso
prima della correzione) e chiusi in un commit:
`fix: close the review findings on the competitor round`.
- File di condivisione: `groupSpot` rifiuta un centro non finito o oltre
  `kMaxGroupCentre` (prima `ceil()` di infinito lanciava fuori da ogni
  `try`); `decodeShare` lascia fuori i componenti sconosciuti (detto in
  `dropped`) e toglie il bidi dalle scritte. *Scelta di Claude su delega:*
  da un file di fuori niente di non controllabile entra nello strato della
  persona; la compatibilità in avanti dei file vale meno.
- `compactOps` tiene la coda anche per numero piatto (`keepTailFlat` 1000):
  una coda di lotti grandi si accorcia e il tetto `kMaxUserOps` non blocca
  più ogni modifica.
- Il Core legge la voce al ritmo del suo timer (`maxFps`); la stanza
  coperta da un'altra pagina non nutre il governatore né annuncia il
  livello.
- Arredo: le facce a contatto fra cubi non si disegnano (rettangoli
  sottratti), un triangolo tutto dentro un cubo vicino nemmeno.
- Scelta multipla da tastiera: «Aggiungi alla scelta» nell'Elenco; il
  suggerimento intero e Orca dicono Maiusc+clic; con un gruppo
  l'intestazione non promette il trascinamento.
- «Disponi l'ufficio…»: prima i lati, i due posti dritti dietro il Core per
  ultimi (*Scelta di Claude su delega*: il generalista non sparisce più
  dietro la sfera).
- Scheda: la risposta in fondo dice per quale compito è, lo stato del
  compito al lavoro non ripete l'altro; «Lascia stare» chiede prima;
  un «Fermo» con la Scheda già aperta è visto. «Mettila» con una
  postazione sola; «Pronto» al maschile; le targhette non coprono mai le
  parole del Core (e la foto `pronta-1000` lo verifica).
