# Workspace V.3D — UX e creazioni personali, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** chi entra la prima volta nella stanza capisce cosa può fare
(postazioni, forme, modelli, il Core); la stanza dice sempre la verità su
cosa succede (suggerimento per stato, esiti che non restano appesi, avvisi
leggibili da tastiera, sola lettura spiegata); l'ufficio si legge anche con
dodici agenti e nomi uguali; e la persona **crea** davvero: nomina, duplica,
colora con luce propria, scrive sugli oggetti e salva le sue creazioni in
«Il mio catalogo» per rimetterle quando vuole.

**Architecture:** niente cambia nel documento della scena. Tutto ciò che la
persona crea passa dalle op che ci sono già (`AddEntity`, `SetComponent`,
`RemoveComponent`) e dal validatore; rinominare è un `AddEntity` sullo
stesso id (lo rimpiazza, `scene_ops.dart:44`, `layers.dart:241`), una op,
Ctrl+Z la annulla. «Il mio catalogo» è un **file nuovo dello store**
(`~/.brainiac/workspace3d/catalog.json`, schemaVersion 1 suo), scritto solo
da `WorkspaceStore` (`_serial` + `_writeAtomic` + controllo dei symlink), e
ogni posa ripassa da `addEntity` → `freeSpot` → `validateOps`: il catalogo
non è mai un confine di sicurezza. Le parole della stanza (suggerimento,
esito, sola lettura) vengono da **una tabella pura**, come
`automation_run_state.dart`.

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1, Dart puro per le tabelle.
Nessuna dipendenza nuova (le icone nuove sono di `lucide_icons_flutter`,
già in pubspec, via `AppIcons`).

**Spec:** `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`
(sezione «UX e UGC (2026-11-12)») e
`docs/superpowers/specs/2026-11-12-workspace-office-design.md` (le sue
«Domande per l'utente» restano aperte, valgono le proposte).

## Global Constraints
- Nessuna dipendenza nuova; `lib/main.dart`, `pubspec.yaml`, `android/`,
  `ios/`, `.env*`, `graphify-out/` non si toccano.
- **Niente schema nuovo, niente tipo di op nuovo, niente componente nuovo.**
  `HudToken` non cresce (un valore nuovo romperebbe `Finish` nelle build
  vecchie). Il catalogo personale è un file a parte con la sua versione.
- Guardie verdi: `office_guards_test.dart` (import, voce che non tocca la
  coda), `app_sidebar_test.dart` (menu senza scorrimento a 1000 × 722).
- Una postazione **non** si duplica, **non** si salva nel catalogo, **non**
  prende «Scritta…» né «Rinomina…»: il suo nome è quello dell'agente.
- Testi in italiano; ogni stato ha parole e un glifo, mai solo il colore;
  un esito si annuncia **una volta** (`SemanticsService.sendAnnouncement`),
  anche quando sparisce dallo schermo.
- Colori solo `HudToken`/`HudTheme`; ambra solo dove il sistema chiede
  attenzione (regola di `hud_theme.dart`).
- Gate: `dart format lib test && flutter analyze && flutter test`
  (14256 test prima di questo giro).
- Commit semantici in inglese, uno per task, con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Guida (Dart puro)** — `lib/features/workspace3d/guide/room_guide.dart`:
  `enum RoomTone { info, done, problem }`;
  `typedef RoomMoment = ({bool loading, ReadOnlyReason? readOnly, int objects, int stations, String? selected, bool selectedIsStation, String? card})`;
  `({String short, String full}) roomHint(RoomMoment m)`;
  `String readOnlyWords(ReadOnlyReason why)`;
  `String undoWords(SceneOp undone, String name)`;
  `String withNames(String text, Map<String, String> names)` (ogni `«id»`
  diventa `«nome»`);
  `const kStatusFade = Duration(seconds: 6)`; un esito `problem` non svanisce.
- **Sola lettura** — in `data/workspace_store.dart`:
  `enum ReadOnlyReason { symlink, newerSchema, unmovable, unreadable }`
  (in quest'ordine di precedenza), `WorkspaceLoad.readOnlyReason`,
  `WorkspaceSceneView.readOnlyReason` (`readOnly` resta, `== reason != null`).
- **Esiti dello schermo** — `typedef RoomSay = void Function(String text, {RoomTone tone})`;
  `_say` ha questa forma; `AgentCard.onSay` diventa `RoomSay`.
- **Budget** — in `scene/validator.dart`:
  `typedef RoomUsage = ({int objects, int stations, int triangles})`;
  `RoomUsage usageOf(ResolvedScene s, Map<String, AssetShape> assets)`
  (oggetti = entità tranne `core`); `String usageLine(RoomUsage u, [SceneBudgets b = const SceneBudgets()])`.
- **Elenco** — `enum ListAction { select, card, catalog }`;
  `typedef ListPick = ({String id, ListAction action})` (id `''` per
  `catalog`); `showEntityList(context, entities:, readOnly:)`.
- **Ufficio** — `typedef OfficeMember = ({String entityId, String name, String label, AgentPresence presence})`
  (`label` = `name`, o «‹name› · ‹progetto›» se `name` si ripete fra i
  disegnati; la voce continua a usare `name` + progetto, invariata);
  `Map<String, String> officeLabels(List<({String entityId, String name, String project})>)`
  in `office/station_offers.dart`; `String presenceShort(AgentPresence p)`
  e `int officeUrgency(AgentPresence p)` in `office/presence.dart` (stessa
  tabella di `presenceWords`); `String failureWords(String error)` in
  `office/failure_words.dart` (puro).
- **Bozze della Scheda** — `typedef CardDraft = ({String prompt, String answer})`;
  `AgentCard({CardDraft draft = (prompt: '', answer: ''), ValueChanged<CardDraft>? onDraft})`;
  lo schermo tiene `Map<String, CardDraft>` per entità, solo in memoria.
- **Modifica (Dart puro)** — in `scene/editing.dart`:
  `({double dx, double dz}) floorStep({int right = 0, int forward = 0, required double yaw})`
  (yaw portato al quarto di giro più vicino, passo `kGridStep`);
  `String nameForId(String name, String baseId, String id)` («Cubo»,
  `cubo`, `cubo-3` → «Cubo 3»; id uguale → nome uguale);
  `String copyBaseOf(String id)` (`cubo-3` → `cubo`);
  `String copyNameOf(SceneEntity e)` (toglie « n» finale solo se l'id
  finisce con `-n` uguale); `String? cleanName(String raw)` (trim, niente
  caratteri di controllo, ≤ 80, vuoto → null).
- **Catalogo personale** — `lib/features/workspace3d/data/personal_catalog.dart` (puro):
  `class CatalogItem { final String id; final String name; final DateTime savedAt; final SceneEntity entity; }`
  con `==`; `const kCatalogMax = 64`; `Map<String, Object?> encodeCatalog(List<CatalogItem> items)`;
  `({List<CatalogItem> items, List<String> notices}) decodeCatalog(Map<String, Object?> json)`
  (schema > 1 → `NewerSchemaException`; voce rotta o con `Workstation` →
  saltata con un avviso); `CatalogItem? templateOf(SceneEntity e, {required String id, required String name, required DateTime now})`
  (null con `Workstation`; `Placement.pos` → `(0, y, 2,5)`, rotY e scala
  restano). Store: `Future<CatalogLoad> loadCatalog()`,
  `Future<void> saveCatalog(List<CatalogItem> items)`
  (`CatalogLoad{items, notices, readOnly}`). Provider:
  `personalCatalogProvider` (`StateNotifierProvider<PersonalCatalog, PersonalCatalogView>`,
  `PersonalCatalogView{items, notices, loading, readOnly}`) con
  `Future<String?> add(SceneEntity e, String name)`, `remove(String id)`,
  `rename(String id, String name)` (null = fatto, altrimenti il perché).
  Catalogo: `class PickSaved extends CatalogChoice { final CatalogItem item; }`.

---

### Task 1: la stanza dice cosa succede (guida, esito, Annulla)
**Files:** `guide/room_guide.dart` (nuovo), `data/workspace_store.dart` e
`providers/workspace_scene_provider.dart` (solo `ReadOnlyReason`),
`screens/workspace3d_screen.dart` (`_Heading`, `_Footer`, `_say`,
`_report`, `_closeCard`, `_onEscape`, `_undo`, `_onKey`),
`widgets/agent_card.dart` (`onSay: RoomSay`).
- [ ] Lo store dà la causa della sola lettura: symlink, schema più nuovo,
  file che non si sposta, file che non si legge; il controller, se
  `store.load()` lancia, `unreadable`. La vista la porta.
- [ ] `roomHint`, una riga per stato (corta nell'intestazione, intera nel
  Tooltip e in Semantics): caricamento «Carico la stanza…»; sola lettura
  `readOnlyWords`; vuota «Stanza vuota: metti una postazione o un oggetto
  dal Catalogo»; con postazioni «Tocca un agente per la sua Scheda · tocca
  un oggetto per spostarlo»; scelto ««X» scelto: trascinalo, o Maiusc e le
  frecce · Fatto per lasciarlo»; Scheda aperta «Scheda di «X» aperta · Esc
  la chiude». Senza postazioni né scelta: «Tocca un oggetto per sceglierlo,
  trascinalo per spostarlo».
- [ ] Esito con tono: `info` bianco 0,85, `done` `HudTheme.ok` con glifo
  ✓ (`AppIcons.check`), `problem` ambra con `AppIcons.warning`; `info` e
  `done` spariscono dopo `kStatusFade` (un `Timer` per messaggio: un
  messaggio nuovo annulla il vecchio timer), `problem` resta fino alla
  prossima azione. Testo intero in un Tooltip (oltre 2 righe). `_closeCard`
  e `_onEscape` tolgono l'esito «Scheda … aperta». Annuncio sempre subito.
- [ ] Annulla: prima di `undo()` si legge `lastUserOp` e il nome
  dell'oggetto; l'esito è `undoWords` («Annullato lo spostamento di
  «Cubo 2».», «… l'aggiunta di …», «Annullato: «X» è di nuovo nella
  stanza.» per un `RemoveEntity`…); l'oggetto, se c'è ancora, si sceglie.
  Il Tooltip di Annulla dice la stessa frase («Annulla: spostamento di
  «Cubo 2» (Ctrl+Z)»). **Ctrl+Maiusc+Z non annulla** (era preso per
  Ctrl+Z).
- [ ] `_report`: i problemi passano da `withNames` (ids → nomi, postazioni
  col nome dell'agente) prima di andare sullo schermo.
- [ ] Footer: `CrossAxisAlignment.center`, «Centra» compatto con Tooltip
  «Torna al punto di partenza (Home)»; frase «Trascina per girare · rotella
  per avvicinarti · tocca il Core per parlare».
- **Test** `test/features/workspace3d/guide/room_guide_test.dart`: ogni
  combinazione di `RoomMoment` (loading × readOnly × 0/1 oggetti × 0/1
  postazioni × scelto × Scheda) dà `short` e `full` non vuoti, `short` ≤ 70
  caratteri; le frasi esatte sopra; `withNames('«cubo-2»: si compenetra con «postazione»', {...})`
  → `'«Cubo 2»: si compenetra con «Revisore»'`; `undoWords` per ognuno dei
  quattro tipi di op. `data/workspace_store_test.dart`: `user.json` con
  `schemaVersion: 2` → `readOnlyReason == newerSchema`; symlink su
  `workspace3d` → `symlink`; stanza normale → null. In
  `workspace3d_screen_test.dart` (tempo finto):
  «Spostato.» c'è a 5 s e non c'è a 7 s; un problema c'è ancora a 30 s;
  esito A a t=0, B a t=4 s → B c'è ancora a t=8 s (il timer di A non lo
  toglie); Scheda aperta poi Esc → nessun `workspace3d.status`;
  Ctrl+Maiusc+Z → `saved` del fake invariato.
- **Gate:** i tre comandi Flutter.

### Task 2: sola lettura e avvisi che si leggono
**Files:** `data/workspace_store.dart` (frase del file rovinato),
`providers/workspace_scene_provider.dart` (`_blocked`, `_runtimeNotices`),
`widgets/room_panels.dart` (`showRoomNotices`, Elenco),
`screens/workspace3d_screen.dart` (banner, chip avvisi).
- [ ] Banner ambra sotto l'intestazione (`workspace3d.readonly`), parole di
  `readOnlyWords`: schema più nuovo «La stanza è stata salvata da una
  versione più nuova di BrainiacPlus. Qui la mostro vuota e non salvo
  niente, così non si perde nulla: aggiorna l'app per rivederla.»; symlink
  «~/.brainiac/workspace3d passa da un collegamento simbolico: per
  sicurezza non lo leggo né ci scrivo. Sostituiscilo con una cartella vera e
  riapri la pagina.»; file che non si sposta «Un file della stanza è
  rovinato e non riesco a metterlo da parte: la mostro vuota e non salvo,
  per non perderlo.»; illeggibile «Non riesco a leggere la stanza: la
  mostro vuota e non salvo niente.».
- [ ] «N avvisi» diventa un `TextButton` (`workspace3d.notice`, focalizzabile)
  che apre il pannello «Avvisi» (una riga per avviso, icona + testo intero).
  Catalogo spento ha il Tooltip «La stanza è in sola lettura: vedi gli
  avvisi» (o «Carico la stanza…» mentre carica).
- [ ] `_runtimeNotices` senza doppioni: lo stesso testo una volta, con
  «(N volte)» dopo la seconda. Un avviso nuovo si annuncia una volta
  (`_say` con `problem`).
- [ ] `_blocked`: in caricamento «La stanza si sta ancora caricando: un
  attimo.»; in sola lettura la parola della causa.
- [ ] File rovinato: `what` diventa «Il file delle tue modifiche» e la frase
  finisce «…: l'ho messo da parte come ‹nome›.bad-‹ms›. La stanza riparte
  senza quelle modifiche; il file vecchio resta lì.» (aggiorna i due test
  che citano «Le tue modifiche era rovinato»).
- [ ] Elenco in sola lettura: «Non riesco a leggere la stanza: vedi gli
  avvisi in alto. Niente è stato cancellato.», niente invito al Catalogo.
- **Test** `data/workspace_store_test.dart`: la frase del file rovinato
  contiene «Il file delle tue modifiche era rovinato» e il nome `.bad-`.
  `providers/workspace_scene_provider_test.dart`: tre salvataggi del
  registro falliti → un solo avviso «La cronologia non si scrive: … (3
  volte)»; `applyUser` durante il caricamento → «La stanza si sta ancora
  caricando: un attimo.». In `workspace3d_screen_test.dart`: sola lettura
  per schema → `find.byKey(workspace3d.readonly)` col testo esatto; Tab
  raggiunge `workspace3d.notice`, Invio apre «Avvisi».
- **Gate:** i tre comandi Flutter.

### Task 3: il primo ingresso e il Catalogo
**Files:** `widgets/room_welcome.dart` (nuovo), `widgets/room_panels.dart`
(`showCatalog`, `showEntityList`, `_AgentRows`, `CatalogShape`),
`widgets/edit_bar.dart` (`onCard`), `screens/workspace3d_screen.dart`
(`_openCatalog`, `_openList`, `_editBar`), `core/theme/app_icons.dart`
(icone delle forme), `core/widgets/app_sidebar.dart` (Tooltip della riga).
- [ ] Stanza vuota (nessuna entità tranne il Core, non in caricamento né
  in sola lettura): card `workspace3d.welcome` sotto il Core, derivata e mai
  salvata (torna se la stanza si svuota). Titolo «Il tuo ufficio», testo
  «Qui siedono gli agenti dei tuoi progetti: metti una postazione,
  toccala e affidale un compito. Puoi anche arredare la stanza.», tre
  pulsanti: «Metti una postazione…» (`…welcome.station`, `showStationPicker`
  col titolo «Metti una postazione per…»), «Aggiungi una forma»
  (`…welcome.shape`, il Catalogo), «Importa un modello .glb»
  (`…welcome.import`); sotto, «Tocca il Core per parlare con
  BrainiacPlus». I gesti della stanza la saltano (stesso schema di
  `_overStrip`); Orca la legge prima della stanza.
- [ ] Una postazione appena messa **apre la sua Scheda** (non la barra):
  esito «Postazione di «X» messa: affidale un compito qui, o «Sposta» per
  metterla altrove.». La barra di una postazione seduta ha «Scheda»
  (`workspace3d.edit.card`).
- [ ] Catalogo: ordine Postazioni → Forme → Modelli (il task 7 aggiunge
  «Il mio catalogo» dopo Postazioni). In cima `usageLine`: «Postazioni 3
  di 12 · oggetti 9 di 64 · triangoli 12 000 di 40 000». Note sotto le
  sezioni: Postazioni «Una scrivania per un agente del progetto: toccala
  per la sua Scheda e affidargli compiti.»; Forme «Ogni forma si può
  collegare a un valore vivo dell'app». Righe di progetto col sottotitolo
  «Apri per scegliere un agente». Un'icona per forma (box, cylinder,
  circle, torus, rectangleHorizontal → `AppIcons.shape*`). Un modello che
  non ci sta è spento: «Ha 9 000 triangoli, ne restano 8 000». Altezza
  massima `min(altezza schermo − 80, 720)`; sottotitolo spento a 0,6.
- [ ] Elenco: titolo «Elenco: agenti e oggetti»; vuoto «Ancora niente qui.
  Metti una postazione per un agente, o un oggetto, dal Catalogo.» +
  `FilledButton` «Apri il Catalogo» (`workspace3d.list.catalog`,
  `ListAction.catalog`). Riga di un agente seduto: il tocco apre la Scheda,
  il pulsante in coda diventa «Sposta» (`AppIcons.officeMove`, Tooltip
  «Sposta la postazione di X»); orfane e illeggibili si scelgono per la
  barra (lì c'è «Ricollega a…»). Il Semantics della stanza lo dice.
- [ ] Menu: Tooltip «La stanza 3D e l'ufficio degli agenti» sulla riga
  «Workspace V.3D» (l'altezza non cambia).
- **Test** `test/features/workspace3d/room_first_run_test.dart`: stanza
  vuota → `workspace3d.welcome` c'è; tap su `…welcome.station`, scelta di un
  agente → la scena ha una `Workstation`, `workspace3d.card.<id>` aperta,
  `workspace3d.editbar` assente, `workspace3d.welcome` sparita; Ctrl+Z → la
  card torna. Tap fra i pulsanti della card → nessun cambio di camera né
  selezione. In `room_panels_test` (o nuovo): `usageLine` con 3/9/12000 →
  la frase esatta; modello da 9000 con 32000 usati → riga
  `workspace3d.catalog.asset.<id>` con `onTap == null` e il sottotitolo
  esatto; Elenco vuoto → tap «Apri il Catalogo» → il Catalogo è aperto;
  riga agente seduto → apre la Scheda. `app_sidebar_test.dart` verde.
- **Gate:** i tre comandi Flutter.

### Task 4: l'ufficio si legge, la Scheda non perde niente
**Files:** `office/presence.dart` (`presenceShort`, `officeUrgency`),
`office/failure_words.dart` (nuovo), `office/station_offers.dart`
(`officeLabels`), `widgets/office_overlay.dart` (tag, striscia),
`widgets/agent_card.dart` (bozze, blocco «Affida» fisso),
`screens/workspace3d_screen.dart` (`_membersOf`, `_drafts`).
- [ ] Targhette e gettoni: due `Text` nella riga, nome `Flexible` (≤ 120
  px) e stato `presenceShort` **mai tagliato** («Serve te», «Fermo», «Al
  lavoro · passo 12», «In coda · n° 3», «Aspetta», «Finito», «Libera»,
  «Non trovato», «Non si legge»). Frase intera nel Tooltip; il Semantics
  resta quello di oggi (completo).
- [ ] Striscia in ordine di `officeUrgency`: Serve te, Fermo, Al lavoro,
  Aspetta, In coda (per numero), non trovato/illeggibile, Finito, Libera;
  a parità per `label`. Tab segue l'ordine visto.
- [ ] `label` da `officeLabels` in `_membersOf`: tag, striscia, annunci e
  titolo della Scheda dicono «Generalista · rete7» quando ci sono due
  «Generalista»; la voce resta su `name` + progetto (i suoi test non
  cambiano).
- [ ] `failureWords`: connessione rifiutata o chiusa verso 127.0.0.1:8081 →
  «Il motore non risponde (Qwen su :8081 è spento?): accendilo e premi
  Riprova»; :8000 → «… (DS4 su :8000 …)»; :11434 → «… (Ollama su :11434
  …)»; timeout → «Il motore non ha risposto in tempo»; overflow di contesto
  (stessa regola di `rejection.dart`) → «Il compito era troppo lungo per il
  modello»; `errno = 28`/«No space left» → «Disco pieno»; altrimenti la
  prima riga, ≤ 80 caratteri. `presenceWords` lo usa per «Fermo: …»; la
  Scheda tiene l'errore grezzo dietro «Dettagli» (`workspace3d.card.details`).
- [ ] Bozze: la Scheda parte da `draft` e chiama `onDraft` a ogni cambio;
  lo schermo le tiene per entità (chiusura con tocco, Esc, ✕, cambio di
  agente: la bozza resta). «Affida» riuscito e «Rispondi e riprendi»
  riuscito la svuotano.
- [ ] Scheda: blocco «Cosa deve fare?» (campo, modalità, «Affida») **fisso
  in fondo**, il resto scorre sopra con `Scrollbar`; «Il compito» prima di
  «Chi è». Opaca, bordo 1 px violetSoft 0,25, padding 16 simmetrico.
  Suggerimento del campo «Es.: rileggi lib/ e proponi tre correzioni»;
  «Affida» spento ha il Tooltip «Scrivi il compito per affidarlo»;
  curriculum vuoto «Ancora nessun compito: affidagliene uno qui sopra.»;
  la riga della dettatura diventa «Ctrl+M detta · l'invio è sempre un tuo
  clic» (la frase lunga resta nel `hint` semantico del campo).
- **Test** `office/failure_words_test.dart`: le frasi esatte con stringhe
  vere (`ClientException with SocketException: Connection refused (OS
  Error: Connection refused, errno = 111), address = 127.0.0.1, port =
  52314, uri=http://127.0.0.1:8081/v1/chat/completions` → la frase di
  Qwen); una riga di 200 caratteri → 80. `office/presence_test.dart`:
  `presenceShort` per ogni `PresenceKind`; `officeUrgency` ordina
  [libera, serve te, in coda 2, in coda 1, fermo] in [serve te, fermo, in
  coda 1, in coda 2, libera]. `station_offers_test.dart`: due generalisti
  → `label` con progetto, uno solo → `label == name`. In
  `agent_card_test.dart` / `workspace3d_screen_test.dart`: scrivo nel
  campo di A, tocco la stanza vuota, riapro A → il testo c'è; apro B → il
  campo di B è vuoto; «Affida» → riaprendo A il campo è vuoto. A 1000 × 700
  `workspace3d.card.give` è dentro lo schermo (`tester.getRect` dentro
  `tester.view`). Nome di 60 caratteri → il testo «Al lavoro · passo 12»
  si trova intero (`find.text`).
- **Gate:** i tre comandi Flutter.

### Task 5: modificare — frecce giuste, nomi, copie
**Files:** `scene/editing.dart`, `providers/workspace_scene_provider.dart`
(`_add`), `widgets/edit_bar.dart` (gruppi, menu «Altro»),
`widgets/room_panels.dart` (`showRenameDialog`), `screens/workspace3d_screen.dart`
(`_edit`, `_rename`, `_duplicate`, `_onKey`, `_openList`).
- [ ] Frecce secondo la camera: `_edit` usa `floorStep(..., yaw: _camera.yaw)`
  per sinistra/destra/indietro/avanti (pulsanti e Maiusc+frecce). *Fatto
  verificato:* la camera gira solo fra −1 e 1 rad (`OrbitCamera.minYaw/maxYaw`,
  57°), quindi «a sinistra» non va mai a destra; oltre i 45° però l'asse
  più vicino allo schermo è l'altro, e lì il passo cambia asse. Piccolo,
  ma le parole dei pulsanti restano vere a ogni angolo.
- [ ] Barra a gruppi con un divisore da 1 px: Sposta (4 frecce) · Altezza
  (Alza, Abbassa) · Ruota · Misura · Aspetto («Colore…» o «Corpo…»,
  «Valore vivo…») · «Altro» (`workspace3d.edit.more`, `PopupMenuButton`:
  «Rinomina… (F2)» `workspace3d.edit.rename`, «Duplica (Ctrl+D)»
  `workspace3d.edit.duplicate`; il task 6 e il 7 aggiungono le loro voci) ·
  Togli (in fondo, danger) · Fatto. Su una postazione «Altro» non c'è.
- [ ] Nomi numerati: `_add` usa `nameForId` quando `freshId` cambia l'id
  (secondo cubo «Cubo 2», seconda «Lampada» «Lampada 2»), **salvo** le
  entità con `Workstation` (il nome viene dall'agente).
- [ ] «Rinomina…» (F2): campo con `maxLength: 80`, `cleanName`, poi
  `editEntity(id, (cur) => AddEntity(SceneEntity(id: cur.id, name: n, components: cur.components.values)))`;
  una op, Ctrl+Z la annulla. Esito «Ora si chiama «X».».
- [ ] «Duplica» (Ctrl+D): `addEntity(SceneEntity(id: copyBaseOf(id), name: copyNameOf(e), components: e.components.values))`
  (parte dalla `Placement` dell'originale, `freeSpot` la mette accanto),
  poi `_selectNewest`; esito «Copia di «X» messa accanto: «X 2».». I
  limiti li dice il validatore come per ogni aggiunta.
- [ ] Elenco ordinato per nome mostrato (non per id).
- **Test** `scene/editing_test.dart`: `floorStep(right: 1, yaw: y)` per
  y ∈ {0, 0,5, −0,5, 0,9, −0,9, 1,0}: con `OrbitCamera(yaw: y)` la proiezione
  di `(0,0,0) + passo` ha x **maggiore** di quella dell'origine; `forward:
  1` → profondità della camera **minore**; risultato sempre un multiplo di
  `kGridStep` su un solo asse. `nameForId('Cubo','cubo','cubo-3') == 'Cubo 3'`;
  `copyBaseOf('cubo-3') == 'cubo'`; `copyNameOf` di «Cubo 2»/`cubo-2` →
  «Cubo», di «Libreria»/`cubo` → «Libreria», di «Fila 2»/`fila` → «Fila 2»;
  `cleanName('  a\tb ') == 'ab'` (controlli tolti), `cleanName('   ')`
  → null, 90 caratteri → 80. In `workspace3d_screen_test.dart`: rinomina di un
  cubo con `DataBinding`, `Finish` e `Label3d` → stessi componenti
  (`mapEquals`), nome nuovo, Ctrl+Z → nome vecchio; Ctrl+D su un cubo →
  `cubo-2` «Cubo 2» accanto, scelto; Ctrl+D su una postazione → nessuna
  entità nuova e `workspace3d.edit.more` assente; seconda postazione dello
  stesso nome → nome invariato; camera a yaw 0,9, Maiusc+→ → x sullo
  schermo dell'oggetto cresce.
- **Gate:** i tre comandi Flutter.

### Task 6: aspetto — colore con luce propria, scritte sugli oggetti
**Files:** `widgets/room_panels.dart` (`showColorChooser`,
`showLabelEditor`, `listSubtitle`), `render/shape_mesh.dart` (`r1Support`),
`screens/workspace3d_screen.dart` (`_recolor`, `_label`, scritte
proiettate), `widgets/edit_bar.dart` (voce «Scritta…»).
- [ ] «Colore…» (`workspace3d.edit.color` apre il pannello): prima i colori
  naturali (`BodySpec.naturalTokens` + `panel`), poi «Dicono anche uno stato
  dell'ufficio» con ambra, ok, danger; «Luce propria» 0 · 0,25 · 0,5 · 1
  (`workspace3d.color.glow.<n>`). Un `SetComponent(Finish)`; ogni scelta
  si annuncia («Scelto: viola»). Il tasto C resta il giro veloce, ma solo
  sui colori naturali + panel.
- [ ] «Scritta…» nel menu «Altro» (`workspace3d.edit.label`), non su una
  postazione: campo ≤ 80 caratteri (stessa pulizia del nome, senza a capo)
  → `SetComponent(Label3d)`; «Togli la scritta» → `RemoveComponent`. Si
  disegna come `LiveLabel` proiettata col punto di `_liveLabelAt`
  (`workspace3d.label.<id>`), letta da Orca; con anche un `labelText` vivo
  le due stanno una sopra l'altra (vivo sopra). `r1Support(Label3d)` →
  `drawn`; `drawableShapeOf` di un'entità con sola `Label3d` resta null.
- [ ] Elenco: sottotitolo «cubo · «Libri»» (e dopo il valore vivo se c'è).
- **Test** in `room_panels_test` / `room_appearance_test.dart` (nuovo):
  scegliere viola + luce 0,5 → l'entità ha `Finish(token: violet,
  emissive: 0.5)`, **una** op nel registro, Ctrl+Z → `Finish` di prima;
  C su un cubo indigo per 5 volte non passa mai da amber/ok/danger;
  scritta «Libri» → `Label3d('Libri')` e `find.bySemanticsLabel('Libri')`;
  «Togli la scritta» → nessun `Label3d`; su una postazione
  `workspace3d.edit.label` assente. `render/shape_mesh_test.dart`: aggiorna
  l'attesa di `Label3d` a `drawn`, la riga «solo Label3d → null» resta.
- **Gate:** i tre comandi Flutter.

### Task 7: «Il mio catalogo»
**Files:** `data/personal_catalog.dart` (nuovo), `data/workspace_store.dart`
(`loadCatalog`, `saveCatalog`), `providers/personal_catalog_provider.dart`
(nuovo), `widgets/room_panels.dart` (sezione, `PickSaved`, nome),
`widgets/edit_bar.dart` (voce «Salva nel mio catalogo»),
`screens/workspace3d_screen.dart` (`_saveToCatalog`, `PickSaved`),
`test/features/workspace3d/fake_workspace_store.dart` (catalogo in memoria).
- [ ] File `catalog.json` `{schemaVersion: 1, items: [{id, name, savedAt, entity}]}`;
  scrittura solo `_serial` + `_writeAtomic`; rovinato → `catalog.json.bad-<ms>`
  + avviso «Il tuo catalogo era rovinato (…): l'ho messo da parte come
  ‹nome›. Riparte vuoto.»; symlink o schema più nuovo → `readOnly` (non si
  salva: `saveCatalog` lancia `StateError`). Gli avvisi del catalogo si
  sommano a `view.notices` nel chip e nel pannello «Avvisi» del task 2; il
  catalogo si legge alla prima apertura del Catalogo, non all'avvio.
- [ ] «Salva nel mio catalogo…» (`workspace3d.edit.save`, menu «Altro», non
  su una postazione): nome proposto = nome dell'oggetto, `cleanName`; id
  `freshId(slugFor(nome, fallback: 'creazione'), ids del catalogo)`;
  oltre 64 → «Il tuo catalogo è pieno (64): togline uno.». Esito «Salvato
  nel tuo catalogo come «X».».
- [ ] Catalogo: sezione «Il mio catalogo» dopo Postazioni (vuota: «Salva
  qui un oggetto dalla barra: «Altro» → «Salva nel mio catalogo».»). Righe
  `workspace3d.catalog.mine.<id>` con sottotitolo da `listSubtitle`
  (cosa è, valore vivo, scritta) e un menu «Rinomina…»/«Togli dal
  catalogo». Un elemento con `MeshRef` di un modello che non è nella
  libreria è spento: «Il modello non è più nella libreria». Scegliere →
  `PickSaved` → `addEntity(SceneEntity(id: slugFor(nome), name: nome,
  components: item.entity.components.values))` → `_selectNewest`; i nomi
  si numerano come nel task 5.
- **Test** `data/personal_catalog_test.dart`: `templateOf` di una
  `Workstation` → null; di un cubo a (2, 0,25, −1) ruotato 0,5 scala 1,2 →
  `Placement(pos: (0, 0,25, 2,5), rotY: 0,5, scale: 1,2)`, gli altri
  componenti uguali; encode → decode identico (`==`); `schemaVersion: 2` →
  `NewerSchemaException`; voce con `Workstation` scritta a mano → saltata
  con un avviso. `data/workspace_store_test.dart` (cartella temporanea):
  catalogo rovinato → file `.bad-` presente, lista vuota, avviso;
  `catalog.json` symlink → `readOnly` e `saveCatalog` lancia senza
  scrivere il bersaglio; 65ª voce rifiutata dal provider. In
  `workspace3d_screen_test.dart`: salvo un cubo viola con scritta, lo tolgo
  dalla stanza, lo rimetto dal Catalogo → entità con `Finish` viola e
  `Label3d` uguali, una sola `AddEntity` nel registro, Ctrl+Z la toglie;
  menu «Altro» di una postazione assente.
- **Gate:** i tre comandi Flutter.

### Task 8: le foto della stanza nuova
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`.
- [ ] Nuovo `testWidgets('PNG del primo ingresso e delle creazioni')`, solo
  con `WORKSPACE3D_PNG`, stesso schema di `shot`. Scatti:
  `primo-1440` e `primo-1000` (stanza vuota con la card, 1440 × 900 e
  1000 × 700); `catalogo-nuovo` (Postazioni in alto, riga dei limiti,
  «Il mio catalogo» con due elementi); `altro` (barra a gruppi col menu
  «Altro» aperto su un cubo); `colore` (pannello «Colore…»); `scritta`
  (un cubo con «Libri» sopra, una lampada col valore vivo);
  `scheda-1000` (Scheda a 1000 × 700 con «Affida» in vista e una bozza);
  `sola-lettura` (banner e pannello «Avvisi» aperto); `ufficio-affollato`
  (6 postazioni, due «Generalista», una ferma col motore spento, striscia
  in ordine di urgenza).
- [ ] Il test esistente resta com'è (i suoi nomi di file non cambiano).
- **Test:** senza la variabile il test passa senza fare niente; con la
  variabile i nove file esistono e pesano più di 10 KB.
- **Gate:** i tre comandi Flutter, poi
  `WORKSPACE3D_PNG=<cartella> flutter test test/features/workspace3d/workspace3d_png_test.dart`
  e aprire ogni PNG.

## Fuori da questo giro
- Da costruire dopo (nessuna scelta dell'utente serve): miniature R1 nel
  Catalogo e nel catalogo personale; «Misure…» per `Shape.size`; redo
  (Ctrl+Maiusc+Z) con una pila solo in memoria; ripetizione dei tasti
  raccolta in una op; trascinare un oggetto non ancora scelto; inquadrare la
  selezione (F); spostare la camera quando la Scheda o la barra coprono
  l'oggetto; luce e ombre di contatto in R1; tono dei mobili nelle
  postazioni (mescolato in `partLook`); targhette ancorate alla testa e
  senza sovrapposizioni; pannello «?» costruito dai tasti e dalle
  `VoiceAction`; gestione della libreria (rinomina, cestino) e
  `«origine»`/`«licenza»` nel manifest; esportare una creazione in un file.
- Le scelte dell'utente: vedi la spec, «UX e UGC (2026-11-12)».

## Review Focus
1. **Rinominare perde un pezzo** — un `AddEntity` costruito a mano che
  dimentica `DataBinding` o `Label3d`: test del task 5 «stessi componenti
  (`mapEquals`)».
2. **Una postazione che si moltiplica** — Duplica, «Il mio catalogo» o un
  file scritto a mano che rimette una `Workstation` (due postazioni per lo
  stesso agente, o un agente portato da un'altra macchina): test del task 5
  (Ctrl+D su postazione) e del task 7 (`templateOf` null, voce scritta a
  mano saltata).
3. **Il timer dell'esito che cancella quello sbagliato** — il timer di A
  che toglie B, o un problema che svanisce: test del task 1 (A a 0 s, B a
  4 s, B c'è a 8 s; problema c'è a 30 s).
4. **La bozza di un agente nella Scheda di un altro** — la Scheda è
  ricreata per entità, le bozze stanno nello schermo: una chiave sbagliata
  (o `onDraft` chiamato dalla Scheda vecchia in `dispose`) porta il testo di
  A in B: test del task 4 «apro B → il campo di B è vuoto».
5. **Il catalogo scritto attraverso un symlink o sopra uno schema più
  nuovo** — test dello store del task 7 (`saveCatalog` lancia, il
  bersaglio del collegamento non cambia).
