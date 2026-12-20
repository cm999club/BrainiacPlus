# Workspace V.3D — ambiente, sfondo e materiali della stanza: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (o
> superpowers:subagent-driven-development). Steps use `- [ ]`.
> **Stato: solo piano** (2026-11-13). Si esegue «quando avremo crediti»: vedi
> «Come eseguirlo» in fondo.

**Goal:** la persona sceglie l'**ambiente** della stanza (sfondo, luce,
pavimento e pareti, misura, temi) e dà agli oggetti **materiali** alla
maniera di Blender (colore da una palette naturale, ruvidità, metallo,
luce propria, trasparenza, motivi, immagini, una libreria con «Il mio
catalogo»), con anteprima dal vivo, Ctrl+Z e salvataggio nella stanza; i
`.glb` portano con sé trasparenza, luce propria, metallo/ruvidità, colori dei
vertici, normali lisce e texture del colore cotte; «Importa…» si trova da
ogni scheda del Catalogo. Tutto in R1 (Canvas, Dart puro), senza dipendenze
nuove, senza salti di schema, con le stanze di oggi identiche al byte.

**Architecture:** cinque tappe, ognuna utile da sola, in quest'ordine.

1. **E0 — «Importa…» ovunque** (1 task): un pulsante nella riga delle schede
   del Catalogo, file riconosciuto dall'intestazione.
2. **E1 — ambiente** (9 task): il formato (`MaterialSpec`, palette,
   `RoomEnvironment` sull'entità bloccata `room.environment`), la luce
   configurabile nella pipeline dei colori, il guscio e lo sfondo che leggono
   l'ambiente, il pannello «Stanza…» con anteprima dal vivo, i temi con la
   guardia del contrasto, la misura della stanza come parametro e la sua UI,
   le foto.
3. **E2 — materiali** (7 task): il componente `SceneMaterial` con gli slot,
   il disegno di colore/opacità/luce propria, il lucido finto per livello, il
   dialogo «Materiale…» stile Material Properties, la libreria e la scheda
   «Materiali», `styles.json` con «Il mio catalogo» e «Prendi da…», le foto.
4. **E3 — motivi e immagini** (6 task): le immagini della persona dietro un
   decodificatore con tetti, i motivi procedurali per quadratino, le texture del
   guscio con `ImageShader` prospettico, lo sfondo immagine, la «Stampa»
   cotta sugli oggetti, la condivisione con le immagini.
5. **E4 — materiali dei `.glb`** (4 task): il lettore (alphaMode, luce
   propria, unlit, metallo/ruvidità), colori dei vertici e normali lisce
   (l'unico Gouraud del giro), la
   texture del colore cotta, gli slot dei materiali del file.

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1, `dart:ui` (`Vertices.raw`,
`ImageShader`, `ui.Gradient`, `PictureRecorder`, `ImageDescriptor`,
`instantiateCodec`), Dart puro per scena, palette, motivi, lettori
d'intestazione e `.glb`; `file_picker` già in pubspec; `AppIcons` (Lucide),
`HudTheme`. **Nessuna dipendenza nuova, nessun `shaders:`, nessun upgrade.**

**Spec:** `docs/superpowers/specs/2026-11-13-workspace-environment-materials-design.md`
(questo giro: modello dei dati, UI, disegno, budget, sicurezza, scelte su
delega, domande); `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`
(la stanza, i dialoghi: le regole dei pulsanti, delle parole, di tastiera e
Orca valgono qui senza ripeterle); `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`
(3.1 punto 3: il «no» al tono in `HudToken` resta; il preset di luce era la
leva indicata).

## Global Constraints
- **Delega dell'utente:** «Aggiungi anche sfondo, aggiungi anche materiali,
  come sono gestiti su Blender tipo, migliora, crea». Le scelte di disegno
  della spec sono «Scelta di Claude su delega (2026-11-13)»; quelle prese
  durante il lavoro si scrivono nel commit e nella spec della tappa. **Le
  domande della spec** («Domande per l'utente») si chiedono **prima** della
  tappa che toccano (1, 2 e 3 prima di E1, 4 prima di E4, 5 prima di E3); senza
  risposta vale la scelta della spec. **Resta vietato**: push e merge,
  upgrade di Flutter/SDK, `pubspec.yaml` (anche `shaders:`), scaricare
  modelli, inferenza sulla GPU, rete, comandi distruttivi.
- Si lavora **solo** nel worktree della sessione, con percorsi assoluti. Non
  si toccano: `lib/main.dart`, `pubspec.yaml`, `android/`, `ios/`, `.env*`,
  `.claude/CLAUDE.md`, `graphify-out/` (`git add` per percorso, mai `-A`).
- **Formato** (la regola che non si piega): mai un valore nuovo in un enum
  che c'è (`HudToken`, `ShapeKind`, …), mai un campo nuovo in `Finish`, mai
  un'op nuova, mai `kSceneSchemaVersion` sopra 2. Le cose nuove sono **kind
  nuovi** (`material`, `environment`) o **file nuovi** dello store
  (`styles.json`) con lettura tollerante; dentro di loro i valori
  enum-simili sono **stringhe** con elenco chiuso nel codice (sconosciuto →
  predefinito + avviso + riscritto com'era).
- **Le stanze di oggi non cambiano**: senza ambiente e senza materiali le
  PNG di `WORKSPACE3D_PNG` sono **identiche al byte** a quelle di prima del
  task (confronto `cmp` nel task, scritto nel commit), salvo dove il task
  dice il contrario (E4 task 1, `alphaMode`).
- **Colori**: nel formato solo nomi (`HudToken` o voci della palette); i
  valori ARGB solo in `kHudTokenArgb` e `kPaletteArgb` (e le tabelle dei
  motivi del guscio), iniettati in `RoomFrameCache`. Ogni stato dell'ufficio
  resta con parole e glifo, mai solo colore.
- **Disegno**: Dart puro dove lo è oggi (`room_frame.dart` si compila col
  banco CPU); `dart:ui` solo in painter, decodificatore, generatore di
  texture. Ogni costo nuovo è una colonna di `RoomTierSpec` (Essenziale e
  navigazione leggera la spengono).
- **Prestazioni** (budget della spec, sezione «Budget di prestazioni»): i
  task che toccano il disegno misurano **prima e dopo** con
  `dart compile exe tool/workspace3d_bench.dart -o build/workspace3d_bench && build/workspace3d_bench --tier=all`
  (e `--light-nav`), e quelli che toccano painter o sfondo anche con
  `dbus-run-session -- flutter run --profile -d linux -t tool/workspace3d_frames_bench.dart`;
  i numeri nel commit. Tetti: Piena ≤ 1,25 × il «prima» e ≤ 1 000 µs p50;
  Essenziale e navigazione leggera entro ±10 %; `over_16ms` 0.
- **Dialoghi**: tutto passa dal guscio (`widgets/room_dialog.dart`); la
  guardia `room_dialogs_guard_test.dart` aggiorna il **conto esatto** delle
  eccezioni (`FilePicker.platform`) nel task che le cambia.
- **Parole**: le regole della spec madre («Annulla» = chiudi senza fare,
  «Metti», «luce propria», «Il mio catalogo» fra «», titoli = nome o azione
  con l'oggetto, conferme all'infinito); parole nuove una volta in
  `guide/room_guide.dart`: «Stanza…», «Materiale…», «Applica», «Com'era
  all'inizio», «Prendi da…», «Ruvidità», «Metallo», «Trasparenza», «Forza».
- Gate di ogni task: `dart format lib test tool && flutter analyze && flutter test`
  (14980 test prima di questo giro; il numero cresce, mai un test
  cancellato: uno che cerca una parola cambiata si aggiorna nello stesso
  task). Per i task che cambiano ciò che si vede, le PNG rifatte e
  **aperte**.
- Commit semantici in inglese, uno per task, messaggio = cosa + perché, con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Palette** — `lib/features/workspace3d/scene/palette.dart` (Dart puro):
  ```dart
  /// Una voce della palette: un token del tema o un colore naturale, per nome.
  final class PaletteRef {
    const PaletteRef(this.name);          // 'indigo', 'rovere', …
    final String name;
    bool get isKnown;                     // in kPaletteNames
    HudToken? get token;                  // non null per gli otto token
  }
  const List<String> kNaturalPalette;     // ~24 nomi, ordine di presentazione
  const List<String> kPaletteNames;       // HudToken.values.map(name) + kNaturalPalette
  String paletteWords(PaletteRef r);      // «Rovere», «Ambra (come «ti aspetta»)»
  HudToken nearestToken(PaletteRef r, List<int> paletteArgb); // OKLab, mai amber/ok/danger: per il Finish accanto
  ```
  Valori: `lib/features/workspace3d/render/palette_argb.dart`
  `final List<int> kPaletteArgb` (indice = posizione in `kPaletteNames`; i
  primi otto **uguali** a `kHudTokenArgb`). `RoomFrameCache({required tokenArgb, List<int>? paletteArgb})`.
- **Materiale** — `lib/features/workspace3d/scene/material.dart` (Dart puro):
  ```dart
  final class MaterialSpec {
    const MaterialSpec({this.color = const PaletteRef('indigo'),
      this.roughness = 1, this.metallic = 0, this.opacity = 1,
      this.emission, this.emissionStrength = 0, this.pattern, this.image,
      this.from, this.extra = const {}});
    final PaletteRef color; final double roughness, metallic, opacity;
    final PaletteRef? emission; final double emissionStrength;
    final PatternSpec? pattern;   // E3; in JSON sotto 'r1'
    final String? image;          // E3: sha256 della libreria; in JSON sotto 'r1'
    final String? from;           // id del preset d'origine, solo per dirlo
    final Map<String, Object?> extra; // campi sconosciuti, riscritti com'erano
    Map<String, Object?> toJson();    // solo i campi diversi dal predefinito
    static MaterialSpec fromJson(Map<String, Object?> j, List<String> notices);
    bool get shiny => roughness < 1 || metallic > 0;
  }
  final class PatternSpec { const PatternSpec({required this.kind,
      required this.second, this.scale = 1}); final String kind; // 'checker'|'stripes'|'bricks'|'gradient'|'grain'|'granite'
      final PaletteRef second; final double scale; } // scale 0.25..4
  ```
  Limiti (validatore): `roughness`, `metallic`, `emissionStrength` in 0..1,
  `opacity` in 0,1..1, `scale` in 0,25..4, numeri finiti, `image` =
  64 cifre esadecimali presenti nella libreria.
- **Componente** — in `scene/components.dart` (la gerarchia è `sealed`:
  `SceneMaterial` e `RoomEnvironment` **devono** stare qui; i valori che
  portano stanno in `material.dart`/`environment.dart`):
  ```dart
  final class SceneMaterial extends SceneComponent {
    static const kindName = 'material';
    const SceneMaterial({this.base, this.slots = const {}});
    final MaterialSpec? base;
    final Map<String, MaterialSpec> slots; // '1'..'8' (= parts[0..7]), 'desk','seat','monitor','keyboard', 'f0'..'f31'
  }
  const kMaterialMaxSlots = 32;
  const Map<String, Set<String>> kStationSlotRoles; // spec, «Il componente SceneMaterial»
  MaterialSpec? materialFor(SceneEntity e, String? slot); // slot → base → null
  ```
  `SceneComponent.fromJson` aggiunge i casi `material` ed `environment`;
  ogni `switch` esaustivo su `SceneComponent` (`r1Support` in
  `render/shape_mesh.dart`, il validatore, gli altri che `flutter analyze`
  indica) guadagna i casi: `material` disegnato, `environment` ignorato
  dal disegno degli oggetti. Nient'altro in `components.dart` cambia.
- **Ambiente** — `lib/features/workspace3d/scene/environment.dart` (Dart puro):
  ```dart
  const kEnvironmentId = 'room.environment';
  final class Background { const Background({this.kind = 'plancia',
      this.colors = const [], this.direction = 'vertical', this.density = 0.5,
      this.parallax = true, this.image, this.fit = 'cover'});
    final String kind;          // 'plancia'|'solid'|'gradient'|'sky'|'stars'|'image'
    final List<PaletteRef> colors; final String direction; // 'vertical'|'radial'
    final double density; final bool parallax;
    final String? image; final String fit; }   // 'cover'|'panorama'
  final class LightSpec { const LightSpec({this.preset = 'plancia',
      this.azimuth, this.elevation, this.intensity = 1,
      this.ambient = 0.35, this.ambientColor, this.bands = 0});
    final String preset; final double? azimuth, elevation; // gradi; null = (0.4,1,0.6) esatto
    final double intensity, ambient; final PaletteRef? ambientColor;
    final int bands; }                                    // 0 = morbida, 2..4
  final class RoomSize { const RoomSize({this.plan = 's8', this.height = 3.2});
    final String plan; final double height;              // 's6'|'s8'|'s10'; 2.8|3.2
    RoomDims get dims; }
  final class RoomDims { const RoomDims(this.half, this.height);
    final double half, height; static const standard = RoomDims(kRoomHalf, kRoomHeight); }
  // in components.dart (sealed), coi valori sopra:
  final class RoomEnvironment extends SceneComponent {
    static const kindName = 'environment';
    static const plancia = RoomEnvironment();
    const RoomEnvironment({this.background = const Background(),
      this.light = const LightSpec(), this.floor, this.walls,
      this.wallOpacity = 0.55, this.grid = true, this.edges = true,
      this.size = const RoomSize(), this.theme});
    final MaterialSpec? floor, walls; // null = com'è oggi (panel 0,85 / 0,55)
    …
  }
  RoomEnvironment environmentOf(ResolvedScene s); // plancia se manca
  ```
  `LightSpec()` predefinita = la luce di oggi: `azimuth`/`elevation` null
  danno `(0.4, 1, 0.6).normalized()` **esatto** (numeri tondi in gradi non
  darebbero lo stesso bit), `ambient 0.35`, diffusa `0.65·intensity`.
  `bool isRoomFixture(String id)` (in `scene/entity.dart`: `core` e
  `room.*`) prende il posto di ogni `id == 'core'` che vuol dire «la
  stanza, non un oggetto».
- **Luce nel disegno** — in `room_frame.dart`:
  ```dart
  typedef RoomLight = ({double x, double y, double z,      // direzione normalizzata
      double ambient, double diffuse, int tintArgb, int ambientArgb, int bands,
      int skyArgb, int groundArgb});                     // per il «riflesso» dei metalli (E2.3)
  RoomLight roomLightOf(LightSpec l, List<int> paletteArgb, {Background? backdrop});
  final RoomLight kPlanciaLight; // == roomLightOf(const LightSpec(), …) al bit
  ```
  `FrameInput` guadagna `RoomLight light` (E1.2) e
  `Map<String, SceneMaterial> previewMaterials` (E2.4); `sameFrameInput`
  e `sizedFrameInput` li portano, e ogni posto che costruisce un
  `FrameInput` (schermo, `body_editor.dart`, banchi, test) li passa.
  `buildRoomFrame` **non** riceve la misura della stanza: disegna solo
  oggetti (il guscio è `RoomPainter`).
- **Qualità** — `RoomTierSpec` guadagna `bool specular`, `bool smooth`,
  `int patternGrid` (Piena true/true/8, Bilanciata true/true/4,
  Essenziale false/false/0); in navigazione leggera `specular` e `smooth`
  sono spenti e `patternGrid` è 0. La guardia `room_quality_guard_test`
  elenca le colonne nuove.
- **Store** — `WorkspaceStore`: `Future<StylesFile> readStyles()`,
  `Future<void> writeStyles(StylesFile)`, `Future<ImageAsset> addImage(Uint8List bytes, {required String provenance})`,
  `Future<Uint8List?> readImage(String sha)`; `styles.json` con
  `kStylesSchemaVersion = 1`, `materials` ≤ 64, `themes` ≤ 16, tolleranti
  come `catalog.json`.
- **Immagini** — `lib/features/workspace3d/assets/image_header.dart` (Dart
  puro): `({String mime, int width, int height})? readImageHeader(Uint8List b)`
  (i marcatori della spec, «Sicurezza delle immagini»; null = non
  riconosciuto); `Future<Uint8List> readCapped(String path, int max)` (solo
  file regolari, al più `max + 1` byte); `lib/features/workspace3d/assets/image_decoder.dart`
  (`dart:ui`): `Future<DecodedImage> decodeRoomImage(Uint8List b, {required ImageUse use, @visibleForTesting DescriptorOpener? open})`
  con `enum ImageUse { background, print, texture }` → tetti
  4096²/2048²/2048² e `targetWidth` 2048/256/256; errori come
  `ImageRefused(String words)` in italiano.
- **Parole** — in `guide/room_guide.dart`: `kRoomPanelWords = 'Stanza…'`,
  `kMaterialWords = 'Materiale…'`, `kApply = 'Applica'`,
  `kBackToStart = 'Com\'era all\'inizio'`, `kPickFrom = 'Prendi da…'`,
  `String percentWords(String what, double v, String low, String high)`
  («Ruvidità: 40 %, quasi lucida»).

## E0 — «Importa…» da ogni scheda

### Task E0.1: un «Importa…» in testa al Catalogo
**Files:** `lib/features/workspace3d/widgets/room_panels.dart` (riga delle
schede nel `top` del Catalogo), `lib/features/workspace3d/screens/workspace3d_screen.dart`
(un solo `_pickImport` che apre il selettore e smista),
`lib/features/workspace3d/assets/import_kind.dart` (nuovo, Dart puro),
`lib/features/workspace3d/widgets/room_welcome.dart` e l'Elenco vuoto (le
parole), `test/features/workspace3d/room_catalog_test.dart`,
`test/features/workspace3d/assets/import_kind_test.dart` (nuovo),
`test/features/workspace3d/room_dialogs_guard_test.dart` (conto).
- [ ] `enum ImportKind { glb, creation, unknown }` e
  `ImportKind importKindOf(Uint8List head)`: `glTF` + versione 2 nei primi
  12 byte → `glb`; dopo spazi (e un BOM) un `{` e, nei primi 4 KB,
  `"format"` con valore `kShareFormat` (`'brainiac3d'`) → `creation`;
  altro → `unknown`.
- [ ] Pulsante `ValueKey('workspace3d.catalog.import')` «Importa…» con
  `AppIcons` di import, a destra delle schede, in vista in **ogni** scheda;
  tooltip «Importa un modello .glb o una creazione .brainiac3d.json».
  Il selettore (`FileType.custom`, `allowedExtensions: ['glb', 'json']`)
  legge, da un file regolare, al massimo `kShareMaxBytes` (48 MB) + 1 byte
  (oltre: «Il file supera i 48 MB.»; il flusso del `.glb` applica poi i suoi
  32 MB con le parole di oggi) e passa
  ai flussi che ci sono (`Importa un modello .glb…`, `Importa una
  creazione…`); `unknown` → «Questo file non è un modello .glb né una
  creazione della stanza.» nella riga sotto la stanza.
- [ ] Se libera (grep di `LogicalKeyboardKey.keyI` nella feature e nelle
  scorciatoie della stanza), **Ctrl+I** apre lo stesso selettore; se non lo
  è, niente scorciatoia (scritto nel commit).
- **Test** `import_kind_test.dart`: un `.glb` della fixture → `glb`; un
  `.brainiac3d.json` scritto da `encodeShare` (`data/share_file.dart`) → `creation`; un PNG, un
  file vuoto, `{"a":1}` → `unknown`; 11 byte → `unknown` senza eccezione.
  `room_catalog_test.dart`: per **ciascuna** delle quattro schede
  `find.byKey(ValueKey('workspace3d.catalog.import'))` trova un widget
  visibile (`tester.getRect` dentro il riquadro del guscio) a 1000 × 700;
  con un selettore finto che rende un `.glb` parte il flusso del modello
  (compare la sua barra d'anteprima), con una creazione quello della
  creazione; un file sconosciuto lascia la frase detta sopra e nessuna op;
  una creazione di 40 MB passa al suo flusso (non è fermata dal tetto del
  `.glb`); un `.glb` di 33 MB dà le parole di oggi del tetto dei modelli.
  La guardia: il conto di `FilePicker.platform` in `workspace3d_screen.dart`
  aggiornato a quello vero, e verde.
- **Gate:** i tre comandi; PNG del Catalogo nelle quattro schede.
- **Commit:** `feat: reach «Importa…» from every catalogue tab and route the file by its header`.

## E1 — ambiente, sfondo, luce, misure, temi

### Task E1.1: il formato — palette, `MaterialSpec`, `RoomEnvironment`
**Files:** `lib/features/workspace3d/scene/{palette,material,environment}.dart`
(nuovi), `lib/features/workspace3d/render/palette_argb.dart` (nuovo),
`scene/components.dart` (la classe `RoomEnvironment` e il caso in
`fromJson`), `render/shape_mesh.dart` e gli altri `switch` esaustivi,
`scene/base_room.dart` (`AddEntity(room.environment)` senza componenti),
`scene/entity.dart` (`isRoomFixture`), `scene/layers.dart` +
`scene/validator.dart` (l'eccezione scritta; `:271` e `objectsIn` a `:673`
con `isRoomFixture`), `screens/workspace3d_screen.dart` (`:2933`, `:3458`
con `isRoomFixture`),
`test/features/workspace3d/scene/environment_test.dart`,
`test/features/workspace3d/scene/palette_guard_test.dart`,
`test/features/workspace3d/fixtures/environment_user_layer.json` (nuovi).
- [ ] **Prima di toccare il codice**: scrivere la fixture (uno strato della
  persona con `SetComponent(room.environment, {kind: environment, …})` e un
  cubo), farla leggere dal codice **di oggi** con un test temporaneo
  (`resolveLayers` + caricamento dello store finto) e annotare nel commit
  cosa succede: atteso «saltata con un avviso ««room.environment» è
  bloccato»», il cubo c'è, nessuna eccezione, nessun `.bad-`. Se non è così,
  **fermarsi** e scriverlo nella spec (la scelta 1 va rivista).
- [ ] Le classi delle Interfaces, `toJson` sparso, `fromJson` tollerante
  (sconosciuto → predefinito, avviso in `notices`, valore originale in
  `extra`/riscritto com'era).
- [ ] `resolveLayers`: un'op su `room.environment` da uno strato che non è la
  base passa **solo** se è `SetComponent`/`RemoveComponent` di kind
  `environment` e lo strato è della persona (`UserOrigin`); il validatore
  rifiuta lo stesso da un'origine agente con «l'ambiente lo sceglie la
  persona.». Ogni altro id bloccato come prima.
- [ ] `kPaletteArgb`: i primi otto = `kHudTokenArgb`; ~24 naturali con i nomi
  della spec.
- **Test** `environment_test.dart`: (a) `RoomEnvironment.plancia.toJson()` è
  `{'kind': 'environment'}`; andata e ritorno di un ambiente pieno uguale;
  (b) `background.kind: 'aurora'` → `kind == 'plancia'`, un avviso con
  «aurora», e `toJson()` riscrive `'aurora'`; un campo `foo: 1` sopravvive;
  (c) `LightSpec()` → direzione di `roomLightOf` uguale a
  `(0.4,1,0.6).normalized()` entro 1e-9; (d) strato della persona con
  `SetComponent(room.environment, environment)` → risolto, zero avvisi; con
  `SetComponent(room.environment, Finish())` → saltato con avviso; con
  `RemoveEntity(room.environment)` → saltato; da un'origine agente → issue
  del validatore; (e) la fixture si risolve e la stanza ha il suo ambiente;
  (f) con la sola stanza base la card della stanza vuota si vede ancora, il
  tetto degli oggetti conta come prima (un oggetto in più del tetto è
  rifiutato allo stesso numero di oggi) e il validatore non dà issue su
  `room.environment`.
  `palette_guard_test.dart`: per ogni nome in `kNaturalPalette`, distanza
  OKLab da `amber`, `ok`, `danger` ≥ 0,08;
  `kPaletteArgb.length == kPaletteNames.length`; nessun nome doppio; il
  conto per file dei letterali di colore nella feature uguale all'elenco
  della spec (sezione «La palette»; maschere e numeri magici esclusi).
- **Gate:** i tre comandi; PNG di oggi **identiche al byte** (`cmp`).
- **Commit:** `feat: give the room an environment record and a natural palette that old builds skip safely`.

### Task E1.2: la luce configurabile nella pipeline dei colori
**Files:** `render/room_frame.dart`, `render/room_quality.dart` (nessuna
colonna ancora), `tool/workspace3d_bench.dart` (`--light=plancia|sera`),
`test/features/workspace3d/render/room_light_test.dart` (nuovo).
- [ ] `_Mesh` tiene le normali lisce per triangolo (`Float64List n`, 3 per
  triangolo, la precisione di oggi) al posto di `lightFront`/`lightBack`
  (il retro è `−n`, come oggi); `lit(base, emissive, fileColors, RoomLight
  light)` calcola lambert e `_lit` con `ambient`, `diffuse`, tinta della
  luce e dell'ambiente, `bands` (`n` gradini:
  `min(floor(l·n), n−1)/(n−1)` sul solo termine lambertiano), nello stesso
  ordine dei conti di oggi.
- [ ] La cache dei colori: **quattro** slot per mesh (LRU), chiave
  `(base, emissive, fileColors, light)`; `RoomLight` è un record di
  primitivi (uguaglianza per valore).
- [ ] `FrameInput.light` (Interfaces), `sameFrameInput`/`sizedFrameInput`
  e ogni costruttore di `FrameInput`; lo schermo passa
  `roomLightOf(environmentOf(scene).light, kPaletteArgb)`.
- [ ] Due contatori nuovi in `render/room_counters.dart` (solo in debug,
  come gli altri): `litBuilds` (giri di `lit()` che calcolano) e
  `meshBuilds` (`_Mesh.of`).
- **Test** `room_light_test.dart`: (a) con `kPlanciaLight` i colori di
  `affollato` (scena del banco) sono **uguali al bit** a quelli di prima (un
  `Int32List` d'oro scritto dal codice di prima, nella fixture); (b) da
  `plancia` a `sera` e ritorno: `RoomCounters.litBuilds` cresce di una per
  mesh all'andata, di **zero** al ritorno (slot ancora in cache), e
  `meshBuilds` non cresce; (c) due tinte di stato alternate sulla stessa
  postazione per 10 fotogrammi → 2 calcoli in tutto, non 10; (d) `bands: 3` →
  ogni colore di una sfera è uno di 3 livelli di luminosità; (e) `intensity:
  0` → ogni triangolo ha la luminosità dell'ambiente.
- **Perf:** banco CPU prima/dopo, `--light=plancia` e `--light=sera`, Piena ed
  Essenziale: entro i tetti; numeri nel commit.
- **Gate:** i tre comandi; PNG identiche al byte.
- **Commit:** `perf: key the lit colour cache by a configurable room light instead of a baked one`.

### Task E1.3: guscio dall'ambiente
**Files:** `render/room_painter.dart` (`RoomPainter(environment:, paletteArgb:)`,
`shouldRepaint` con l'ambiente), `scene/base_room.dart` (niente),
`test/features/workspace3d/render/room_painter_test.dart`.
- [ ] Pavimento e pareti: colore da `floor`/`walls` (`MaterialSpec.color`,
  opacità × `wallOpacity` per le pareti, illuminati con la stessa
  `RoomLight` per normale di faccia); `null` = `HudTheme.panel` 0,85/0,55
  come oggi; `grid` e `edges` spengono griglia e bordi; l'alone del Core
  resta.
- **Test:** con `RoomEnvironment.plancia` un `PictureRecorder` registra gli
  stessi comandi di prima (conteggio di `drawPath` e colori, con un canvas
  che registra); `grid: false` → nessun tratto con il colore della griglia;
  `wallOpacity: 1` → alfa delle pareti 255; `shouldRepaint` vero se cambia
  solo l'ambiente, falso con lo stesso ambiente ricostruito (uguaglianza per
  valore).
- **Gate:** i tre comandi; PNG di oggi identiche; PNG nuove «Loft» e «pareti
  piene» aperte.
- **Commit:** `feat: paint the floor and walls from the room environment`.

### Task E1.4: lo sfondo
**Files:** `render/backdrop_painter.dart` (nuovo), `screens/workspace3d_screen.dart`
(strato in fondo allo `Stack`), `tool/workspace3d_frames_bench.dart`
(`--dart-define=THEME=<id>`: l'ambiente scritto come op della persona nel
negozio finto; qui i tipi di sfondo, i temi da E1.6),
`test/features/workspace3d/render/backdrop_painter_test.dart` (nuovo).
- [ ] `BackdropPainter(background, camera, paletteArgb, light)`: `plancia` =
  `HudTheme.background`; `solid`; `gradient` verticale/radiale con 2-3
  colori; `sky` con l'orizzonte proiettato dalla camera (riga dove la
  direzione di vista ha y = 0); `stars` con seme fisso, ≤ 600 punti,
  `drawRawPoints`, parallasse col yaw, `Picture` in cache per dimensione e
  densità. `image` arriva in E3 (qui `plancia` con un avviso se manca).
- [ ] Repaint: con la camera **solo** per `sky` e `stars` con parallasse;
  gli altri solo quando cambia lo sfondo o la misura della finestra.
  Contatore nuovo `RoomCounters.backdropPaints`.
- **Test:** `plancia` riempie col colore di oggi (pixel al centro di un
  `toImage` 64 × 64); `sky` con pitch 0,08 e 0,7 → la riga dell'orizzonte
  scende al salire del pitch; `stars` con lo stesso seme → stesse
  coordinate, e con yaw +0,5 spostate a sinistra; `backdropPaints` non cresce
  col painter `solid` girando la camera; le stelle sono ≤ 600 per
  densità 1.
- **Perf:** banco dei fotogrammi con `stars` e `sky`: `over_16ms` 0, UI/raster
  p90 ≤ 2 ms.
- **Gate:** i tre comandi; PNG dei cinque sfondi aperte.
- **Commit:** `feat: draw a chosen backdrop behind the room, from flat colour to a sky that follows the camera`.

### Task E1.5: il pannello «Stanza…» con anteprima dal vivo
**Files:** `widgets/room_environment_panel.dart` (nuovo),
`screens/workspace3d_screen.dart` (pulsante in testata, ambiente di
passaggio, op all'«Applica»), `guide/room_guide.dart`,
`test/features/workspace3d/room_environment_panel_test.dart` (nuovo).
- [ ] Pulsante `ValueKey('workspace3d.room')` «Stanza…» nella testata (sotto
  i 640 px solo il segno). Dialogo `RoomDialogSize.wide`, schede in `top`:
  Tema · Sfondo · Luce · Pavimento e pareti · Misura (Tema e Misura arrivano
  vuote/spente con il perché fino ai task E1.6 ed E1.8).
- [ ] **Ambiente di passaggio**: un `ValueNotifier<RoomEnvironment?>` dello
  schermo, letto da painter e frame **al posto** di quello della scena
  finché il dialogo è aperto; non scrive mai nello store; si azzera in ogni
  uscita (`pop` con qualunque valore, `dispose`, `LeaveGuards`).
- [ ] «Applica» = una `SetComponent(room.environment, …)` se diverso da
  quello di oggi, esito con `undoHint`; «Com'era all'inizio» =
  `RemoveComponent` (o niente se già lì); `dirty` vero quando la bozza è
  diversa da quello di oggi.
- [ ] Cursori «Da dove» (giro, altezza), «Intensità», «Luce d'ambiente» con
  `Semantics(value:)` in parole e frecce a passi del 5 % (Maiusc 1 %);
  chip «Bande».
- **Test:** (a) scegliere «Stelle» → lo sfondo della stanza **dietro** al
  dialogo è `stars` (painter dello schermo letto dal test), lo store non ha
  op nuove; (b) «Annulla» → ambiente di prima, zero op; Esc con bozza → «Scartare
  le modifiche?» → «Scarta» → ambiente di prima e la stanza ancora aperta
  (una sola `pop`); (c) «Applica» → **una** op, Ctrl+Z → ambiente di prima,
  l'esito finisce con «Ctrl+Z la riporta com'era.»; (d) «Applica» senza
  cambi → zero op, nessun esito; (e) Orca: «Scelto: Sfondo: stelle.» e il
  cursore annuncia «Intensità: 60 %»; (f) con la stanza in sola lettura
  «Applica» è spento col perché; (g) a 1000 × 700 la riga delle azioni è in
  vista con ogni scheda.
- **Gate:** i tre comandi; PNG del pannello a 1440 × 900 e 1000 × 700.
- **Commit:** `feat: let the person choose the room's backdrop, light, floor and walls with a live preview and one undo`.

### Task E1.6: i temi e la guardia del contrasto
**Files:** `scene/room_themes.dart` (nuovo, Dart puro: i sette temi della
spec), `widgets/room_environment_panel.dart` (scheda Tema, anteprime),
`test/features/workspace3d/scene/room_themes_test.dart`,
`test/features/workspace3d/room_theme_contrast_test.dart` (nuovi).
- [ ] Tessere con anteprima disegnata da `buildRoomFrame` + `RoomPainter` +
  `BackdropPainter` offscreen su una stanza minima (Core e due cubi), in
  cache per tema; nome e descrizione per Orca.
- [ ] Scegliere un tema riempie le altre schede; toccare una scheda dopo →
  `theme: null` e la scheda Tema dice «Personalizzato».
- **Test** `room_themes_test.dart`: sette temi, nomi unici, ognuno valido
  per il validatore; «Plancia» == `RoomEnvironment.plancia` tranne il nome.
  `room_theme_contrast_test.dart`: per ogni tema, **dai colori** (non dai
  pixel: Ahem e bordi sfumati): il colore del testo delle targhette sulla
  loro piastra composta (alfa) sopra lo sfondo e sopra il pavimento
  illuminato del tema ≥ 4,5:1; il colore del contorno della selezione sul
  pavimento illuminato ≥ 3:1. La PNG resta per gli occhi.
  Un tema che non passa **non entra** (si toglie dalla tabella con il
  motivo nel commit, non si abbassa la soglia).
- **Gate:** i tre comandi; PNG di ogni tema aperte.
- **Commit:** `feat: offer seven room themes, each proven readable for labels and selection`.

### Task E1.7: la misura della stanza come parametro
**Files:** `scene/validator.dart`, `scene/editing.dart`, `render/room_painter.dart`
(`RoomShell.faces(dims)`, `gridOf`), `render/room_camera.dart` (limiti e
`home` per `dims`), `render/room_views.dart` («Dall'alto»),
`screens/workspace3d_screen.dart`, i test di ciascuno; **nessuna UI**.
- [ ] Ogni uso di `kRoomHalf`/`kRoomHeight`/`RoomShell.half|height|faces`
  in `lib/` passa da un `RoomDims` (oggi: `validator.dart` 11,
  `editing.dart` 2, `room_painter.dart` 3; grep: zero usi rimasti fuori da
  `base_room.dart` e `environment.dart`); poi un grep dei numeri scritti a
  mano legati alla misura (`room_views.dart`, `office/`); validatore ed
  editing ricevono `dims`; la camera `minDistance = 4.5·half/4`,
  `maxDistance = 11·half/4`; «Dall'alto» a `22·half/4` e `home` a
  `7.5·half/4` (8 × 8: identici a oggi).
- [ ] `List<SceneIssue> fitIssues(ResolvedScene s, RoomDims to)`: gli oggetti
  che uscirebbero, col perché del validatore e i metri.
- **Test:** con `RoomDims.standard` ogni test esistente passa senza toccarlo;
  `s10`: un cubo a x = 4,6 è valido, in `s8` no; `fitIssues` da `s10` a `s6`
  su una stanza con un cubo a x = 3,5 → un issue col nome e «esce dalla
  stanza»; camera in `s10`: `maxDistance == 13.75`; `freeSpot` in `s6` non
  propone posti oltre ±(3 − `kGridStep`); il pavimento di `s10` ha 9 righe
  interne per verso (oggi 7); «Dall'alto» in `s10` a 1000 × 700 ha i
  quattro angoli del pavimento dentro lo schermo; la fixture di E1.1 con
  `size: s10` letta dal codice di prima → avviso
  per il cubo oltre 4 m, nessuna eccezione (annotato).
- **Perf:** banco CPU invariato entro ±5 % (solo parametri).
- **Gate:** i tre comandi; PNG di oggi identiche.
- **Commit:** `refactor: make the room's size a runtime parameter of validator, editing, shell and camera`.

### Task E1.8: la scheda «Misura»
**Files:** `widgets/room_environment_panel.dart`, `screens/workspace3d_screen.dart`,
`test/features/workspace3d/room_environment_panel_test.dart`.
- [ ] Chip delle tre piante e delle due altezze; una misura con `fitIssues`
  non vuoti è spenta col perché e l'elenco (al massimo 6 righe, poi «e altri
  N»), «Mostrali» seleziona quegli oggetti e chiude il dialogo **senza**
  applicare; la nota sulle build vecchie quando si sceglie `s10`.
- **Test:** da `s8` a `s10` e «Applica» → una op, la camera si allontana al
  nuovo massimo solo se era al vecchio; da `s10` con un oggetto a x = 4,6 a
  `s8` → chip spento, `why` contiene il nome; «Mostrali» → quell'oggetto
  scelto, zero op; Ctrl+Z dopo `s10` → `s8` e nessun oggetto fuori.
- **Gate:** i tre comandi; PNG di `s6`, `s10`, pareti 2,8.
- **Commit:** `feat: let the person pick the room's size, refusing a size that would leave objects outside`.

### Task E1.9: le foto di E1 e la spec
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`,
`docs/superpowers/specs/2026-11-13-workspace-environment-materials-design.md`
(«Esito E1»: numeri dei banchi, temi entrati, scelte prese nel lavoro),
`.claude/CLAUDE.md` **no** (riga della Mappa da proporre all'utente nel
messaggio finale).
- [ ] Scatti: ogni tema, ogni sfondo, il pannello in ogni scheda, `s6`/`s10`,
  a 1440 × 900 e 1000 × 700; aprirli tutti.
- **Commit:** `test: photograph the room's themes, backdrops and environment panel`.

## E2 — materiali

### Task E2.1: il componente `SceneMaterial`
**Files:** `scene/components.dart`, `scene/validator.dart`, `scene/scene_ops.dart`
(niente op nuova: aiuto `applyMaterialOps(e, spec, slot)` → `GroupOp` di
`SetComponent(material)` + `SetComponent(Finish vicino)`),
`data/share_file.dart` (il kind passa), `test/features/workspace3d/scene/material_test.dart`,
`test/features/workspace3d/fixtures/material_entity.json` (nuovi).
- [ ] Come per E1.1, **prima**: la fixture letta dal codice di oggi → il
  `material` è `UnknownComponent`, conservato al byte nel riscritto; il
  `Finish` accanto dà il colore. Annotato nel commit.
- [ ] `materialFor`, i limiti, gli slot validi per tipo di oggetto (uno
  slot che l'oggetto non ha: conservato, avviso «la parte 9 non c'è»).
- **Test:** andata e ritorno; un `MaterialSpec` con `opacity: 0.05` → issue
  «trasparenza fra 10 % e 100 %»; `NaN` → issue; 33 slot → issue;
  `applyMaterialOps` su una forma dà un `GroupOp` di due figli (su arredo o
  postazione un `SetComponent(material)` solo: lì il `Finish` non si
  disegna), e il `Finish` accanto
  ha il token più vicino **fra quelli che non sono di stato** (`nearestToken`
  esclude `amber`, `ok`, `danger`: un legno non diventa mai «ti aspetta»);
  il test fissa il token di «rovere», «ardesia» e «neon» calcolato una volta
  e controlla che nessun nome naturale dia un token di stato; `.brainiac3d.json` con un materiale →
  andata e ritorno uguale.
- **Gate:** i tre comandi; PNG identiche.
- **Commit:** `feat: add a material component with per-part slots and a nearest-colour fallback for old builds`.

### Task E2.2: colore, opacità e luce propria nel disegno
**Files:** `render/room_frame.dart` (`entityLookOf`, le tre strade:
`_partLook` per `desk|seat|monitor|keyboard`, parti d'arredo per indice,
forme e modelli), `render/scene_painter.dart`, `screens/workspace3d_screen.dart`
(`paletteArgb`), `test/features/workspace3d/render/material_render_test.dart`.
- [ ] Ordine: slot → base → `Finish` → colori del file → predefinito; la
  tinta di stato resta sopra solo sui `kBodyRoles`; nelle postazioni i
  materiali solo sui ruoli di `kStationSlotRoles`; la luce propria del
  materiale è il mix `lit·(1−s) + emission·s` verso il **suo** colore
  (`emission ?? color`), mentre `Finish.emissive` resta la formula di oggi;
  l'opacità è l'alfa.
- **Test:** un cubo con `Finish(amber)` e `SceneMaterial(base: rovere)` →
  colore da rovere; uno slot `desk` cambia `desk` e `deskLeg` e nient'altro;
  `base` su una postazione non tocca torso, testa né `headphones`/`visor`;
  il torso della stessa postazione con tinta «al lavoro» resta
  tinto; `opacity 0.5` → alfa 128 ± 1 su ogni triangolo dell'oggetto e
  l'ordine dal fondo invariato; `emissionStrength 1` → colore pieno
  indipendente dalla luce (stesso valore con `plancia` e `notte`); una scena
  senza materiali → colori al bit come prima.
- **Perf:** banco CPU `affollato`/`arredi` prima/dopo entro i tetti.
- **Gate:** i tre comandi; PNG identiche senza materiali; PNG nuove aperte.
- **Commit:** `feat: draw materials' colour, opacity and own light on shapes, furniture parts, desks and models`.

### Task E2.3: il lucido finto (ruvidità, metallo)
**Files:** `render/room_frame.dart` (giro interno), `render/room_quality.dart`
(colonne `specular`, `smooth`, `patternGrid`), `tool/workspace3d_bench.dart`
(scena `materiali` dentro `benchScenes()`, così la vede anche il banco dei
fotogrammi), `test/features/workspace3d/render/specular_test.dart`,
`test/features/workspace3d/render/room_quality_guard_test.dart`.
- [ ] Solo per i triangoli di oggetti con `shiny`: un flag per pezzo, così
  gli altri non pagano niente; Blinn-Phong per triangolo col mezzo vettore
  luce/vista (camera → centroide), esponente `8 + 120·(1−roughness)²`, forza
  `(1−roughness)²·intensity`; `metallic` tinge il lucido col colore e
  scurisce il diffuso; il «riflesso» dello sfondo per i metallici (fra
  `RoomLight.groundArgb` e `skyArgb` secondo la y della normale riflessa,
  20 %·metallic). I pezzi lucidi portano base e normali nel `_Chunk` e
  calcolano il colore nel giro interno; gli altri restano sul colore cotto.
- [ ] Spento con `specular: false` (Essenziale) e in navigazione leggera.
- **Test:** una sfera `roughness 0.2` ha il triangolo più chiaro dove il mezzo
  vettore incontra la normale, e girando la camera di 0,5 rad quel
  triangolo cambia; `roughness 1, metallic 0` → colori uguali al bit a E2.2;
  in Essenziale e con `lightNav: true` → uguali al bit a E2.2; la guardia dei
  livelli elenca le tre colonne nuove coi valori delle Interfaces.
- **Perf:** banco CPU scena `materiali`, Piena ≤ 1,25 × `affollato` di prima e
  ≤ 1 000 µs p50; `--light-nav` entro ±10 % del «prima»; banco dei
  fotogrammi `over_16ms` 0.
- **Gate:** i tre comandi.
- **Commit:** `feat: approximate roughness and metal with a per-face highlight, gated by quality tier`.

### Task E2.4: il dialogo «Materiale…»
**Files:** `widgets/material_editor.dart` (nuovo), `widgets/edit_bar.dart`
(voce in «Altro»), `screens/workspace3d_screen.dart` (materiale di passaggio
dell'oggetto scelto, scorciatoia M se libera), `guide/room_guide.dart`,
`test/features/workspace3d/material_editor_test.dart` (nuovo).
- [ ] Il dialogo della spec: `aside` con la sfera d'anteprima
  (`RoomFrameCache` come `body_editor.dart`, luce della stanza), Slot,
  Preset (vuoto fino a E2.5, con la nota), Colore («Naturali», «Del tema»,
  quelli di stato dopo e detti), Superficie (tre cursori), Luce propria
  (colore, «Forza»); «Prendi da…» arriva in E2.6.
- [ ] **Materiale di passaggio** sul solo oggetto scelto (come l'ambiente di
  passaggio di E1.5) via `FrameInput.previewMaterials`, **mai** copiando
  l'entità (le mesh sono per istanza), tolto in ogni uscita; «Applica» =
  `applyMaterialOps`; «Togli il materiale» = `RemoveComponent(material)`
  (il `Finish` resta).
- [ ] «Colore…» e il tasto C su un oggetto con materiale: `GroupOp` di
  `base.color` + `Finish` (spec, «Il componente `SceneMaterial`»).
- **Test:** aprire, scegliere «rovere» → la sfera e l'oggetto nella stanza
  cambiano, zero op; «Annulla» → l'oggetto com'era, zero op; «Applica» → un
  `GroupOp`, Ctrl+Z → com'era; slot «Parte 2» di un arredo → solo quella
  parte; per una postazione le chip sono Scrivania · Sedia · Schermo ·
  Tastiera e **nessuna** per il corpo; cursore Ruvidità con le frecce: 5 %
  per passo, annuncio «Ruvidità: 40 %, quasi lucida»; un `Workstation` e una
  forma insieme nella scelta multipla → «Materiale…» spento col perché
  («una cosa per volta»); 20 passi di cursore su un modello della scena
  `tetto` → `meshBuilds` non cresce; il tasto C su un cubo con materiale
  rovere → il colore cambia sullo schermo, una op, Ctrl+Z → rovere.
- **Gate:** i tre comandi; PNG del dialogo per forma, arredo, postazione.
- **Commit:** `feat: edit an object's material in a Blender-like panel with a preview sphere and live preview`.

### Task E2.5: i preset e la scheda «Materiali»
**Files:** `scene/material_presets.dart` (nuovo), `widgets/room_panels.dart`
(`CatalogTab.materials`, tessere), `widgets/material_thumbnails.dart` (nuovo:
sfere disegnate offscreen da R1, in cache per spec e luce),
`widgets/material_editor.dart` (sezione Preset),
`test/features/workspace3d/room_materials_tab_test.dart` (nuovo).
- [ ] I preset della spec; ognuno valido; `from` = l'id del preset.
- [ ] Toccare una tessera con un oggetto scelto → `applyMaterialOps` (una op,
  esito col Ctrl+Z); senza → «Scegli prima un oggetto.» e niente op; con una
  postazione scelta → si applica allo slot `desk`, detto nell'esito.
- **Test:** la scheda c'è dopo «Modelli» e ha `Importa…` (E0); ogni tessera ha
  `Semantics` col nome e la descrizione; le miniature si disegnano una volta
  (contatore della cache) anche rifacendo la scheda; i preset passano il
  validatore e la guardia della palette.
- **Gate:** i tre comandi; PNG della scheda.
- **Commit:** `feat: add a material library with preview spheres as a catalogue tab`.

### Task E2.6: «Il mio catalogo» dei materiali e dei temi, e «Prendi da…»
**Files:** `data/styles_file.dart` (nuovo, Dart puro), `data/workspace_store.dart`
(`readStyles`/`writeStyles`), `providers/styles_provider.dart` (nuovo),
`widgets/material_editor.dart`, `widgets/room_environment_panel.dart`,
`screens/workspace3d_screen.dart` (modo contagocce),
`test/features/workspace3d/data/styles_file_test.dart`,
`test/features/workspace3d/room_styles_test.dart` (nuovi).
- [ ] `styles.json` come nelle Interfaces e nella spec (voci rotte saltate
  con avviso, file messo da parte prima di riscriverlo se ne ha saltate,
  symlink = sola lettura, schema più nuovo = sola lettura).
- [ ] «Salva in «Il mio catalogo»…» nel dialogo del materiale e nel pannello
  «Stanza…» (per il tema); rinomina e togli dal menu delle tessere.
- [ ] «Prendi da…»: il dialogo si chiude, la riga sotto la stanza dice
  «Tocca l'oggetto da cui prendere il materiale. Esc annulla.»; il clic
  copia materiale **e** slot compatibili sull'oggetto scelto (una op).
- **Test:** andata e ritorno di `styles.json`; una voce senza `spec` →
  saltata con avviso, file copiato in `styles.json.bad-<ms>` prima della
  riscrittura; 65 materiali → 64 e l'avviso; `catalog.json` **non cambia** al
  salvataggio di un materiale (byte uguali); «Prendi da…» da un arredo a una
  forma → copia `base`, non gli slot, e lo dice; Esc nel modo contagocce →
  niente op.
- **Gate:** i tre comandi.
- **Commit:** `feat: save materials and themes in «Il mio catalogo» and copy a material from another object`.

### Task E2.7: le foto di E2 e la spec
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`, la spec
(«Esito E2»).
- [ ] Scatti: un ufficio con legno, metallo, vetro e neon in Piena e in
  Essenziale, il dialogo, la scheda; aprirli.
- **Commit:** `test: photograph materials, the material panel and the library tab`.

## E3 — motivi e immagini

### Task E3.1: le immagini della persona, dietro i tetti
**Files:** `assets/image_header.dart`, `assets/image_decoder.dart` (nuovi),
`data/workspace_store.dart` (`addImage`, `readImage`, manifest kind
`image`), `test/features/workspace3d/assets/image_header_test.dart`,
`test/features/workspace3d/assets/image_decoder_test.dart`,
`test/features/workspace3d/data/image_assets_test.dart` (nuovi).
- [ ] Le Interfaces; tetti della spec; tipo dai byte magici; dimensioni
  dall'intestazione **e** da `ImageDescriptor` (devono coincidere, se no
  rifiuto); `instantiateCodec(targetWidth:)`; copia per impronta, manifest
  con provenienza, impronta ricontrollata a ogni lettura; 32 immagini e
  128 MB in tutto.
- **Test:** un PNG costruito a mano con IHDR 50 000 × 50 000 e 200 byte di
  dati → `ImageRefused` **senza** chiamare `ImageDescriptor` (un decoder
  finto che fallisce il test se chiamato); JPEG con un segmento di lunghezza
  oltre la fine → null; GIF, WebP, SVG → rifiutati con le parole; un file di
  16 MB + 1 → rifiutato prima di leggerlo tutto; un collegamento simbolico
  nella cartella degli asset → sola lettura; impronta cambiata sul disco →
  `readImage` null e avviso; la stessa immagine due volte → un file solo;
  una FIFO scelta come immagine → rifiutata senza bloccare (`readCapped`);
  un JPEG con marcatori `FF D0` e byte di riempimento prima del SOF → le
  dimensioni giuste; IHDR e `ImageDescriptor` che non coincidono → rifiuto.
- **Gate:** i tre comandi.
- **Commit:** `feat: accept the person's images through a header check, size caps and a hashed library`.

### Task E3.2: i motivi procedurali
**Files:** `render/patterns.dart` (nuovo, Dart puro), `render/shape_mesh.dart`
(suddivisione di cubi e piani per `patternGrid`), `render/room_frame.dart`
(colore per triangolo dal motivo), `widgets/material_editor.dart` (sezione Motivo),
`tool/workspace3d_bench.dart` (scena `materiali` con motivi),
`test/features/workspace3d/render/patterns_test.dart` (nuovo).
- [ ] `int patternArgb(PatternSpec p, Vec3 objectPos, int a, int b)` per i
  sei motivi, valutato **una volta per quadratino** (al centro, in spazio
  oggetto) alla costruzione della mesh e scritto come colore del triangolo
  (`Tri.argb`, la strada dei colori del file: niente Gouraud); in cache per
  (triangoli, motivo, griglia); tetto di 12 000 triangoli in più nella
  stanza (motivi e stampe), oltre il quale la griglia della stanza scende a
  4 e poi a 0, detto nella riga dell'uso.
- **Test:** «Scacchi» su un piano 1 × 1 con scala 1 e griglia 8 → i due
  triangoli di un quadratino hanno lo stesso colore e quadratini vicini
  colori alterni; «Sfumatura» monotona lungo y; stesso input →
  stesso output (niente casuale non seminato); Essenziale → colore di base
  e 12 triangoli per un cubo; la stanza con 40 cubi a motivo in Piena →
  triangoli in più ≤ 12 000 e la riga dell'uso lo dice; girare la camera non
  rifà le mesh (`meshBuilds`).
- **Perf:** banco CPU `materiali` con motivi entro i tetti.
- **Gate:** i tre comandi; PNG dei sei motivi.
- **Commit:** `feat: add six procedural patterns evaluated per vertex once per mesh and quality tier`.

### Task E3.3: le texture del guscio
**Files:** `render/shell_textures.dart` (nuovo: parquet, piastrelle,
intonaco, cemento generati con `PictureRecorder` → `toImage` 256 × 256),
`render/room_painter.dart` (`ImageShader` con matrice prospettica o il
ripiego), `test/features/workspace3d/render/shell_texture_test.dart`.
- [ ] **Spike prima** (nel test, non nel codice di produzione): un piano
  proiettato con `ImageShader` + `Matrix4` con la parte prospettica; si
  campionano i pixel di una scacchiera ai quattro angoli e al centro e si
  confrontano coi punti proiettati (errore ≤ 2 px). Se la prospettiva non
  arriva a Skia, si usa il **ripiego**: la faccia in 8 × 8 quadrati con
  `drawVertices(textureCoordinates:)` (errore affine ≤ 2 px misurato allo
  stesso modo). La via scelta si scrive nel commit e nella spec.
- [ ] `MaterialSpec.pattern` o `image` sul pavimento e sulle pareti usa la
  texture ripetuta (scala in metri); le immagini della persona via
  `readImage` + `decodeRoomImage(use: texture)`.
- **Test:** il test dello spike; le quattro texture di serie sono
  deterministiche (stessi byte a ogni chiamata) e hanno 256 × 256; con
  «Plancia» nessun `ImageShader` (comandi come prima).
- **Perf:** banco dei fotogrammi con «Loft»: `over_16ms` 0, raster p90 ≤ 2 ms.
- **Gate:** i tre comandi; PNG di parquet, piastrelle, intonaco, cemento e
  di un'immagine della persona sul pavimento.
- **Commit:** `feat: tile floor and wall textures in true perspective, generated without asset files`.

### Task E3.4: lo sfondo immagine
**Files:** `render/backdrop_painter.dart`, `widgets/room_environment_panel.dart`
(«Scegli un'immagine…», «Adatta / Panorama»), `screens/workspace3d_screen.dart`
(il selettore, conto della guardia),
`test/features/workspace3d/render/backdrop_image_test.dart`.
- [ ] `cover` = l'immagine coperta e centrata; `panorama` = ripetuta in
  orizzontale, spostata col yaw (un giro intero di yaw = una larghezza),
  verticale col pitch al 30 %. Un'immagine mancante → «Plancia» con
  l'avviso «L'immagine dello sfondo non c'è più.».
- **Test:** `cover` su 1000 × 700 e 1440 × 900 senza bande vuote; `panorama`
  con yaw −1 e +1 → spostamento uguale a `2/(2π)` della larghezza; immagine
  tolta dalla libreria → avviso e `plancia`; la guardia dei dialoghi col
  conto nuovo.
- **Gate:** i tre comandi; PNG aperte.
- **Commit:** `feat: use the person's image as the room's backdrop, fitted or as a panorama`.

### Task E3.5: «Stampa» un'immagine su un oggetto
**Files:** `render/print_bake.dart` (nuovo: campiona l'immagine ridotta al
centro di ogni quadratino delle facce suddivise, un colore per quadratino
come i motivi), `render/shape_mesh.dart`, `widgets/material_editor.dart`,
`test/features/workspace3d/render/print_bake_test.dart`.
- [ ] Solo cubi e piani, faccia davanti (o tutte, scelta nel pannello),
  griglia al massimo 16 × 16 in Piena, 8 in Bilanciata, niente in
  Essenziale (colore medio dell'immagine); il pannello dice «La stampa si
  vede a bassa risoluzione.».
- **Test:** un'immagine 2 × 1 rossa/blu su un piano → metà quadratini
  rossi, metà blu; in Essenziale un colore solo, la media; le mesh cotte in cache
  per (sha, livello), girare la camera non le rifà (`meshBuilds`).
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: print an image on boxes and planes, baked into vertex colours`.

### Task E3.6: condividere con le immagini, foto di E3
**Files:** `data/share_file.dart` (campo `images` in base64), la spec
(«Esito E3»), `workspace3d_png_test.dart`,
`test/features/workspace3d/data/share_file_test.dart`.
- [ ] Le immagini usate dagli oggetti condivisi vanno dentro, rilette coi
  controlli di E3.1 all'import; una che non passa resta fuori con l'avviso e
  il suo oggetto prende il colore di base.
- **Test:** andata e ritorno con un'immagine; il PNG bomba di E3.1 dentro un
  `.brainiac3d.json` → rifiutato, l'oggetto entra col colore di base e
  l'avviso; una build che non conosce `images` (simulata togliendo il
  campo) importa gli oggetti.
- **Commit:** `feat: carry printed images inside shared creations, re-checked on import`.

## E4 — materiali dei `.glb`

### Task E4.1: il lettore legge i materiali
**Files:** `assets/glb_reader.dart` (`MeshPart` con `emissiveArgb`,
`emissiveStrength`, `metallic`, `roughness`, `alphaMode`, `alphaCutoff`,
`unlit`, `materialIndex`), `assets/asset_info.dart` (cosa è tenuto/lasciato),
`render/room_frame.dart` (usa i campi), `widgets/room_panels.dart` (card del
modello: «Tenuto: … · Lasciato: …»), `test/features/workspace3d/assets/glb_reader_test.dart`.
- [ ] `alphaMode`: OPAQUE → alfa 255; MASK → la primitiva c'è se
  `alpha ≥ alphaCutoff` (0,5 predefinito), se no non si disegna; BLEND →
  alfa del file. `emissiveFactor` × `KHR_materials_emissive_strength`
  (forza tagliata a 1); `KHR_materials_unlit` → forza 1; metallo e
  ruvidità. Oggi **ogni** `extensionsRequired` si rifiuta: nasce
  `kReadGlbExtensions` (le tre della spec, `KHR_texture_transform` letta in
  E4.3) e solo quelle passano se richieste; le altre usate e non richieste
  restano «lasciate».
- [ ] **Chiedere prima** la domanda 4 della spec: la correzione cambia
  l'aspetto di modelli già importati (OPACO con alfa < 1).
- **Test:** un `.glb` costruito nel test (come le fixture di oggi) con tre
  materiali OPAQUE/α 0,5, MASK/α 0,3/cutoff 0,5, BLEND/α 0,5 → alfa 255,
  primitiva assente, 128; emissivo `[1,0.5,0]` con strength 3 → forza 1;
  unlit → forza 1; `extensionsRequired: [KHR_materials_unlit]` → letto,
  `[KHR_draco_mesh_compression]` → rifiutato come oggi; un valore non
  finito → `GlbException` in italiano; la
  card dice «Tenuto: colore, trasparenza, luce propria, metallo, ruvidità ·
  Lasciato: normal map».
- **Gate:** i tre comandi; PNG: le scene senza modelli identiche, quelle coi
  modelli rifatte e guardate (il cambio è voluto e scritto nel commit).
- **Commit:** `fix: honour glTF alpha modes and read emissive, unlit, metal and roughness from imported models`.

### Task E4.2: colori dei vertici e normali lisce
**Files:** `assets/glb_reader.dart` (`COLOR_0` normalizzato o float, `NORMAL`),
`render/shape_mesh.dart` / `render/room_frame.dart` (colori e luce per
vertice quando `smooth`), `test/features/workspace3d/render/smooth_shading_test.dart`.
- [ ] `COLOR_0` (VEC3/VEC4, float o unsigned normalizzato, ogni offset
  controllato) moltiplica il colore di base per vertice; `NORMAL` dà la luce
  per vertice. Il tubo dei colori diventa a tre per triangolo **solo** per
  le mesh che li hanno: `lit()` ne dà tre, `FrameBuffers._color` ne tiene
  tre per candidato, il taglio al piano vicino interpola il colore (per
  canale, con la `t` delle posizioni) nei vertici che crea, il fantasma si
  applica a ognuno, l'uscita copia i tre. Senza `smooth` (Essenziale,
  navigazione leggera) il colore medio del triangolo, e le mesh senza dati
  per vertice restano sul percorso di oggi (al bit).
- **Test:** un triangolo con `COLOR_0` rosso/verde/blu → tre colori diversi
  nel buffer in Piena, uguali in Essenziale; lo stesso triangolo tagliato a
  metà dal piano vicino → nel vertice nuovo il colore a metà fra i due
  (± 1 per canale); `affollato` senza modelli → colori al bit come prima;
  una sfera di `.glb` con `NORMAL`
  → colori vicini continui (differenza fra vertici condivisi ≤ 1 per
  canale); un accessor `COLOR_0` che esce dal buffer → `GlbException`.
- **Perf:** banco CPU scena `tetto` prima/dopo entro i tetti.
- **Commit:** `feat: shade imported models with their vertex colours and smooth normals`.

### Task E4.3: la texture del colore, cotta
**Files:** `assets/glb_reader.dart` (immagini incorporate: byte e tipo,
`TEXCOORD_0`, `KHR_texture_transform`), `assets/texture_baker.dart` (nuovo,
`dart:ui`: `decodeRoomImage(use: texture)` e campionamento),
`providers/` del modello (cottura al caricamento, in memoria per sha),
`test/features/workspace3d/assets/texture_baker_test.dart`.
- [ ] Al massimo 4 immagini per modello, i tetti di E3.1; colore campionato
  al centroide UV di ogni triangolo (ai vertici se `smooth`), × `baseColorFactor`;
  `KHR_texture_transform` (offset, scala, rotazione) applicato alle UV;
  `wrap` ripetuto. Un'immagine rifiutata → il modello entra col solo colore
  di base e la card lo dice.
- **Test:** un `.glb` con una texture 2 × 2 a quattro colori e UV ai quattro
  quadranti → i triangoli prendono i quattro colori; con
  `KHR_texture_transform.offset [0.5, 0]` → colori scambiati; l'immagine
  bomba di E3.1 dentro un `.glb` → rifiutata, modello col colore di base;
  il lettore resta Dart puro (il banco CPU compila).
- **Commit:** `feat: bake imported models' base colour textures into their triangles, behind image caps`.

### Task E4.4: gli slot dei materiali del file, foto di E4
**Files:** `render/room_frame.dart` (slot `f<n>` da `materialIndex`),
`widgets/material_editor.dart` (chip «Dal file: <nome del materiale>»),
`workspace3d_png_test.dart`, la spec («Esito E4»).
- [ ] Ogni materiale del file è uno slot coperto da un `MaterialSpec` della
  persona; il nome del materiale del file (pulito come i nomi della stanza)
  nella chip; al massimo 32 slot di file (`kMaterialMaxSlots` è 32 per
  questo); oltre il 32° materiale del file niente chip, detto nella card.
- **Test:** un modello a due materiali, slot `f1` coperto da «Ottone» → solo
  le primitive col materiale 1 cambiano; il materiale tolto → tornano i
  colori del file.
- **Commit:** `feat: let the person override each material of an imported model`.

## Fuori da questo giro
- Skybox o panorama sferico vero (fragment shader = `shaders:` nel pubspec,
  da chiedere; o R2). Fresnel/bordo luminoso e matcap (dipendono dalla
  vista: valutare dopo E2.3 coi numeri).
- Materiali **collegati** (datablock con conto degli utenti, «Rendi unico»).
- Condividere un tema come file; l'agente che propone temi e materiali (M3).
- Luci emissive che illuminano i vicini, ombre, PBR per pixel, normal map,
  texture vere sugli oggetti: R2 (M5, Flutter ≥ 3.47.1, ok dell'utente).
- Misure libere o oltre 10 × 10.
- La riga della Mappa in `.claude/CLAUDE.md` per l'ambiente e i materiali: la
  scrive l'utente (o la approva) alla fine.

## Review Focus
1. **Una build vecchia che perde la stanza o i dati nuovi** — un valore enum
   nuovo scivolato in un campo vecchio, un campo nuovo in `Finish`, un'op
   nuova al posto del `GroupOp`, `room.environment` che una build vecchia
   tratta come errore invece di saltarlo, `room.environment` contato come
   oggetto (`isRoomFixture`), materiali finiti in `catalog.json`: le fixture lette dal codice di prima di E1.1 ed E2.1, il
   test (b) di E1.1, il test «`catalog.json` non cambia» di E2.6.
2. **La luce vecchia che resta nei colori** — `_Mesh` o l'`Expando` che
   tengono il lambert di prima, la chiave della cache senza la luce, due
   materiali sulla stessa forma che si rubano lo slot, la tinta di stato
   persa sotto un materiale: test (a)-(c) di E1.2, il test della postazione
   di E2.2.
3. **L'anteprima dal vivo che resta o scrive** — l'ambiente o il materiale
   di passaggio ancora applicati dopo Esc/«Annulla»/un salto via
   `LeaveGuards`, un'op scritta senza «Applica», due `pop` dopo «Scarta»,
   un «Applica» senza cambi che scrive, un'anteprima fatta copiando
   l'entità (mesh rifatte a ogni cursore): test (a)-(d) di E1.5 e quelli di
   E2.4.
4. **Un'immagine che passa i tetti** — una bomba di decompressione decodificata
   prima del controllo, le dimensioni dell'intestazione diverse da quelle di
   `ImageDescriptor`, un percorso o un collegamento simbolico nella
   libreria, un'immagine dentro un `.glb` o un `.brainiac3d.json` che salta
   i controlli: E3.1 (decoder finto che fallisce se chiamato), E3.6, E4.3.
5. **Il costo che arriva sull'orbita** — lucido, Gouraud o motivi accesi in
   Essenziale o in navigazione leggera, motivi o miniature rifatti a ogni
   passo di camera, lo sfondo che si ridipinge con la camera quando non
   serve, oltre i tetti dei banchi: E2.3 (uguale al bit in Essenziale e
   `lightNav`), E3.2 (contatore delle mesh), E1.4 (contatore dei repaint), i
   numeri prima/dopo nei commit.

## Come eseguirlo
Lo stesso schema di questa sessione (giro dei dialoghi e dell'ufficio):
1. **Prima di una tappa**, chiedere all'utente le domande della spec che la
   toccano (vedi Global Constraints); senza risposta vale la scelta della
   spec.
2. **Task per task**, in ordine, un sottoagente (o la sessione) costruisce
   **un** task: legge la spec e questo piano, scrive prima i test del task,
   poi il codice, passa i tre gate, misura dove il task lo chiede, apre le
   PNG, fa **un** commit. Mai due task in un commit; mai saltare il passo
   «fixture letta dal codice di prima» di E1.1 ed E2.1.
3. **Alla fine di una tappa**, tre revisori in parallelo sul diff della
   tappa: (a) **correttezza e formato** (Review Focus 1-2, compatibilità,
   validatore), (b) **UX, parole e Orca** (le regole della spec madre, PNG
   alle due misure, focus e tasti), (c) **prestazioni e sicurezza** (Review
   Focus 4-5, i banchi rifatti, i tetti delle immagini). Poi un giro di
   correzioni (un commit per gruppo di finding) e i gate verdi.
4. Niente push, niente merge: li decide l'utente.

**Taglia per tappa** (in task; ogni tappa ha senso da sola, e si può
fermare dopo qualunque task con i gate verdi):
| Tappa | Task | Cosa dà da sola | Dipende da |
|---|---|---|---|
| E0 | 1 | «Importa…» trovabile | — |
| E1 | 9 (minimo utile: E1.1-E1.5 = 5; temi +1; misure +2; foto +1) | sfondo, luce, pavimento e pareti, temi, misure | — |
| E2 | 7 (minimo utile: E2.1, E2.2, E2.4 = 3) | materiali per oggetto e parte, libreria, «Il mio catalogo» | E1.1-E1.2 |
| E3 | 6 (minimo utile: E3.1 + E3.3 = 2 per pavimenti veri) | motivi, texture del guscio, sfondo immagine, stampe | E1, E2.1-E2.2 |
| E4 | 4 (E4.1 da solo corregge `alphaMode`) | `.glb` con i loro materiali | E2.1-E2.2; E4.3 anche E3.1 |
| **Totale** | **27** + 3 revisioni di tappa | | |

Con pochi crediti: **E0 + E1.1-E1.5** (6 task + una revisione) danno già
sfondo, luce e guscio scelti con anteprima e Ctrl+Z; poi E2 minimo (3 task)
dà i materiali; il resto si aggiunge tappa per tappa.
