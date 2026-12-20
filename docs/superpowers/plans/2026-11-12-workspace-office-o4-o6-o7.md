# Ufficio V.3D — O4 · O6 · O7 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** l'ufficio di O1 si lascia guidare a voce («chi sta lavorando»,
«apri l'elenco», dettatura nella Scheda: mandare resta un clic), i mobili
mostrano davvero i valori vivi a cui sono collegati (`DataBinding`), ogni
agente ha un «curriculum» onesto letto dal registro delle run, e una
postazione segue il suo sottoagente quando lo si rinomina.

**Architecture:** come O1: salvato = solo la persona (op dello strato
utente, annullabili); vivo = derivato e mai salvato (letture quantizzate,
mappa immutabile nel pittore come le tinte, ridisegno solo al cambio di
secchio, niente Ticker); la stanza importa l'area AI e la voce, mai il
contrario (il rinomina passa da un provider neutro dell'area AI che la
stanza ascolta). La voce non tocca mai la coda: comandi di sola lettura o
di apertura, dettatura solo nei campi.

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1 (`Provider` notifica solo se
`previous != next`), Dart puro. Nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-12-workspace-office-design.md`
(Tappe O4, O6, O7 e «Scelte fatte da me»); O1:
`docs/superpowers/plans/2026-11-12-workspace-office-o1.md`.

## Global Constraints
- Nessuna dipendenza nuova; `lib/main.dart`, `pubspec.yaml`, `android/`,
  `ios/`, `.env*`, `graphify-out/` non si toccano.
- Guardie di O1 restano verdi (`test/features/workspace3d/office_guards_test.dart`):
  niente sotto `lib/features/ai_assistant/` importa `workspace3d/`; niente
  sotto `lib/features/workspace3d/` importa `agentic_runner.dart`,
  `execution_policy.dart` o chiama `ProjectAgentsService.save/delete`.
- **La voce non affida, non riprende, non riprova, non annulla, non
  approva.** Nessuna `VoiceAction` dell'ufficio chiama `enqueue`, `resume`,
  `retry`, `cancel` o legge `backgroundAgentQueueProvider.notifier`; il
  sink scrive solo `TextEditingController.text`.
- Vivo mai salvato: nessuna lettura (cpu, coda…) entra nella scena, nel
  registro o in `user.json`.
- Testi in italiano; ogni stato vivo ha parole (Semantics/Elenco), mai solo
  colore o altezza; annunci solo su passaggi che contano, mai a ogni lettura.
- Colori solo `HudToken`/`HudTheme`.
- Gate: `dart format lib test && flutter analyze && flutter test`
  (14128 test prima di questo giro).
- Commit semantici in inglese, uno per task, con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Rinomina (area AI, nessun import della stanza)** —
  `lib/features/ai_assistant/controllers/agent_renames_provider.dart`:
  `class AgentRename { final String projectPath; final String fromId; final String toId; final String toName; }`
  con `==`/`hashCode`;
  `class AgentRenames extends StateNotifier<List<AgentRename>>` con
  `void record(AgentRename r)` (le catene si compattano: un `X→B` in
  sospeso diventa `X→C` quando arriva `B→C`; un `B→A` che riporta al nome
  di partenza toglie la voce; al massimo 16 voci, cadono le più vecchie) e
  `void dismiss(AgentRename r)`;
  `final agentRenamesProvider = StateNotifierProvider<AgentRenames, List<AgentRename>>`.
  Solo in memoria: si perde al riavvio, e resta «Ricollega a…».
- **Offerte della stanza** — `lib/features/workspace3d/office/rename_offers.dart` (puro):
  `class RenameOffer { final String entityId; final AgentRename rename; final String? blockedBy; }`
  (`blockedBy` = id dell'altra postazione già sul nuovo id);
  `List<RenameOffer> renameOffers(Iterable<SceneEntity> entities, List<AgentRename> renames)`:
  una per ogni `Workstation` con `agent == AgentRef(project, r.projectPath, r.fromId)`,
  **indipendente dallo stato del seggio** (il roster può ancora mostrare la
  lista vecchia).
- **Letture vive** — `lib/features/workspace3d/live/live_readings.dart` (puro):
  `class LiveReadings { final double? cpu, memory, disk, gpu; final int agentsRunning, agentsQueued; final bool waitingForChat, generating; }`
  con `==` (null = non si legge, mai 0);
  `const Map<BindingSource, ({double min, double max})> kBindingDefaults`
  (cpu/memory/disk/gpu 0–100, agentsRunning 0–1, agentsQueued 0–5,
  generating 0–1);
  `int boundSourcesMask(Iterable<SceneEntity> entities)` (bit = `BindingSource.index`);
  `class BindingLook { final BindingTarget target; final int? level; final String words; }`
  con `==` (`level` 0..10, null = non si legge);
  `BindingLook bindingLook(DataBinding b, LiveReadings r)`;
  `String bindingWords(BindingSource s, LiveReadings r)`;
  `class BindingLooks { final Map<String, BindingLook> byEntity; }` con
  `==` via `mapEquals`;
  `BindingLooks bindingLooks(Iterable<SceneEntity> entities, LiveReadings r)`
  (salta le entità con `Workstation`).
- **Provider vivi** — `lib/features/workspace3d/providers/live_bindings_provider.dart`:
  `boundSourcesProvider` (`Provider<int>`), `liveGeneratingProvider`
  (`Provider<bool>`, ascolta `InferenceActivity` e cambia solo quando
  cambia `busy`, come `officePhaseProvider`), `liveReadingsProvider`
  (`Provider<LiveReadings>`: guarda **solo** le sorgenti nella maschera, con
  `.select`; `gpuMetricsProvider` solo se la gpu è collegata),
  `bindingLooksProvider` (`Provider<BindingLooks>`).
- **Validatore** — `SceneBudgets.bindings = 16` e `SceneBudget.bindings`;
  `DataBinding` su un'entità con `Workstation` → problema «una postazione
  mostra già lo stato del suo agente: niente collegamenti.».
- **Curriculum** — `lib/features/workspace3d/office/curriculum.dart` (puro):
  `bool runIsOf(AgentRunInfo r, AgentRef a)` (la regola di
  `officeAgentRunsProvider`, ora condivisa; esclude `isContainer`);
  `class AgentCurriculum { final int runs; final int completed, stopped, failed, cancelled, interrupted, unknown; final int? medianWallMs; final int wallSamples; final int? medianModelMs; final int modelSamples; final DateTime? since; final bool windowFull; }`;
  `AgentCurriculum curriculumOf(List<AgentRunInfo> all, AgentRef a, {required int cap})`;
  `List<String> curriculumLines(AgentCurriculum c)`;
  `officeAgentCurriculumProvider` (`Provider.family<AgentCurriculum, AgentRef>`
  in `providers/office_presence_provider.dart`).
- **Voce** — `lib/features/workspace3d/office/office_voice.dart`:
  `String officeRollCall(List<({String name, AgentPresence presence})> members)`;
  `List<VoiceAction> officeVoiceActions({required List<({String entityId, String name, String project})> seats, required String Function() rollCall, required void Function() openList, required void Function() openCatalog, required bool Function() canEdit, required void Function(String entityId) openCard, required bool Function() cardOpen, required void Function() closeCard})`.
  Id: `office.who`, `office.list`, `office.catalog`, `office.card.close`,
  `office.card.<entityId>`, `office.card.same.<nome normalizzato>`.
- **Dettatura** — `AgentCard` tiene `voiceTextSinkProvider` per tutta la
  sua vita (schema di `AskPanel`: `late final` del callback, posa in
  postFrame, tolto in microtask solo se è ancora il suo).

---

### Task O7: la postazione segue il rinomina
**Files:** `ai_assistant/controllers/agent_renames_provider.dart` (nuovo),
`ai_assistant/widgets/project/project_agents_panel.dart` (`_save`),
`workspace3d/office/rename_offers.dart` (nuovo),
`workspace3d/screens/workspace3d_screen.dart` (banner + `_followRename`),
`workspace3d/widgets/office_overlay.dart` (`OfficeRenameBanner`).
- [x] Nel pannello, dopo `service.delete` di un rinomina: `record` **solo
  se** `service.read(path, opened.id) == null && service.read(path, draft.id) != null`
  (il `delete` tace gli errori: con due file non c'è rinomina).
- [x] La stanza guarda `agentRenamesProvider` + scena → `renameOffers`;
  sopra la striscia «Ufficio» un banner per offerta, key
  `workspace3d.rename.<entityId>`: «Il sottoagente «‹vecchio›» ora si
  chiama «‹nuovo›». Sposto anche la postazione?» + «Sposta la postazione»
  (`workspace3d.rename.move.<entityId>`) / «No» (`…rename.no.<entityId>`,
  `dismiss`), e la riga onesta «I compiti in coda per «‹vecchio›» non lo
  seguono: si fermano senza lavorare. Le run di prima restano col vecchio
  nome.» Con `blockedBy` il pulsante è spento e dice «C'è già una
  postazione per «‹nuovo›»: togli prima quella». All'arrivo di un'offerta,
  un annuncio con `_say`.
- [x] `_followRename(offer)`: `editEntity(id, SetComponent(Workstation(agent: AgentRef(project, path, toId), body: now.body, desk: now.desk)), reason: 'segue il rinomina')`
  (una op, Ctrl+Z la annulla); a esito vuoto `dismiss`, altrimenti `_report(issues)`
  e il banner resta.
- **Test** `test/features/ai_assistant/controllers/agent_renames_provider_test.dart`:
  `a→b` poi `b→c` dà una voce `a→c`; `a→b` poi `b→a` dà lista vuota; la
  17ª voce fa cadere la prima.
  `test/features/ai_assistant/widgets/project_agents_panel_rename_test.dart`:
  rinomina «Ricerca»→«Analisi» registra `AgentRename(path, 'ricerca', 'analisi', 'Analisi')`;
  con un `delete` che lascia il file (fake del servizio) **non** registra
  niente.
  `test/features/workspace3d/office/rename_offers_test.dart`: postazione su
  `ricerca` → un'offerta; altra postazione già su `analisi` → `blockedBy`
  = il suo id; progetto diverso → nessuna offerta.
  In `office_furnishing_test.dart`: tap su `workspace3d.rename.move.postazione`
  → la `Workstation` ha `agentId == 'analisi'`, corpo uguale, il banner
  sparisce; Ctrl+Z → torna `ricerca`.
- **Gate:** i tre comandi Flutter; la guardia «l'area AI non importa la stanza» verde.

### Task O6a: letture vive, regole e provider (niente UI)
**Files:** `workspace3d/live/live_readings.dart`,
`workspace3d/providers/live_bindings_provider.dart`,
`workspace3d/scene/validator.dart`.
- [x] `bindingLook`: `level = (((v − min)/(max − min)).clamp(0,1) × 10).round()`;
  sorgente illeggibile (gpu null) → `level: null`, parole «GPU: non si legge».
- [x] `bindingWords` (unica tabella): «CPU 40 %» (percentuali **arrotondate
  a 5**, così le parole cambiano col secchio), «Memoria 65 %», «Disco 80 %»,
  «GPU 15 %»; agentsRunning «Agenti al lavoro: 1» e, con `waitingForChat`,
  «Agenti al lavoro: 1 (aspetta la chat)»; «In coda: 2»; generating «Il
  modello genera (anche per la chat)» / «Il modello è fermo».
- [x] Validatore: regola `Workstation` + budget `bindings`.
- **Test** `test/features/workspace3d/live/live_readings_test.dart`:
  cpu 42 su 0–100 → `level 4`, parole «CPU 40 %»; cpu 43 → «CPU 45 %»;
  gpu null → `level == null`; agentsQueued 3 con `kBindingDefaults` →
  `level 6`; entità con `Workstation` + `DataBinding` assente da
  `bindingLooks`; due `LiveReadings` che danno gli stessi secchi → `BindingLooks` uguali (`==`).
  `test/features/workspace3d/providers/live_bindings_provider_test.dart`:
  scena senza collegamenti → `gpuMetricsProvider` mai letto (override che
  conta le letture = 0); cpu da 41 a 44 (stesso secchio) → listener di
  `bindingLooksProvider` chiamato 0 volte; da 44 a 47 → 1 volta;
  `InferenceActivity` che notifica 10 frame con `busy` invariato →
  `liveGeneratingProvider` cambia 0 volte.
  In `scene/validator_test.dart`: binding su postazione → 1 problema col
  testo esatto; 17 binding → `SceneBudget.bindings`.
  *Fatto:* con le parole arrotondate a 5 «41→44» non è lo stesso secchio
  (40 % → 45 %): il test usa 38→42 (0 volte) e 42→47 (1 volta). Il tetto
  dei 16 vale anche nel disegno (`_publish` tiene i primi per id).
- **Gate:** i tre comandi Flutter.

### Task O6b: i collegamenti si vedono (R1 + parole)
**Files:** `render/scene_painter.dart`, `render/shape_mesh.dart`
(`r1Support`: `DataBinding` non più `ignored`),
`screens/workspace3d_screen.dart`, `widgets/room_panels.dart` (Elenco),
`widgets/office_overlay.dart` (`LiveLabel`).
- [x] `ScenePainter(looks: Map<String, BindingLook>)`, `mapEquals` in
  `shouldRepaint`. `emissive` → `level/10` al posto di `Finish.emissive`;
  `visible` → `level == 0` non si disegna; `scaleY` → **solo
  restringe**: `f = max(level, 0.5)/10`, y scalata attorno alla base
  dell'AABB (mai oltre la misura validata), cache per `(entità, level)` in
  un `Expando<Map<int, …>>`; `level == null` → aspetto salvato, invariato.
- [x] `labelText`: `LiveLabel` proiettata col pattern di `_tagAt`
  (ancoraggio = centro alto dell'AABB), `Semantics(label: words)`.
- [x] Elenco: le righe delle entità collegate aggiungono «— ‹words›»; una
  nascosta dice «nascosto ora».
- [x] La stanza guarda `bindingLooksProvider` (non le metriche grezze).
- **Test** `test/features/workspace3d/render/scene_painter_bindings_test.dart`:
  `shouldRepaint` falso con mappe uguali, vero con un livello diverso;
  `scaleY` livello 5 → altezza massima dei triangoli = base + metà
  dell'altezza validata (±1e-6), livello 10 = altezza validata; `visible`
  livello 0 → nessun triangolo dell'entità. In `workspace3d_screen_test.dart`:
  lampada con `labelText` cpu → `find.bySemanticsLabel('CPU 40 %')`;
  cpu 41→44 → il numero di build della stanza (contatore nel test) non sale.
  `living_room_test.dart`: a riposo con un binding cpu il conteggio dei
  ridisegni resta 0 finché il secchio non cambia.
  *Fatto:* come per O6a, «41→44» cambia secchio (40 % → 45 %): i test
  usano 38→42 (la stanza non si ricostruisce né ridisegna) e 42→47 / →63.
  La base dell'altezza è la più bassa dei triangoli dell'oggetto (per le
  forme coincide con l'AABB validato); le normali seguono la scala.
- **Gate:** i tre comandi Flutter; PNG su richiesta `WORKSPACE3D_PNG`.

### Task O6c: collegare un mobile, dalla barra di modifica
**Files:** `widgets/edit_bar.dart`, `widgets/room_panels.dart`
(`showBindingChooser`), `screens/workspace3d_screen.dart` (`_bind`).
- [x] «Valore vivo…» (`workspace3d.edit.bind`), assente su una postazione:
  scelte chiuse sorgente (7, parole di `bindingWords`) × effetto
  («Altezza (solo più bassa)», «Bagliore», «Si vede solo se c'è», «Scritta»),
  min/max da `kBindingDefaults`, e «Scollega» se c'è già.
- [x] Applica con `editEntity` → `SetComponent(DataBinding)` o
  `RemoveComponent` (una op, Ctrl+Z); `validateOps(fromAgent:)` invariato.
- **Test** in `office_furnishing_test.dart` (o `room_binding_test.dart`):
  scegliere «In coda» + «Bagliore» → l'entità ha
  `DataBinding(source: agentsQueued, target: emissive, min: 0, max: 5)`;
  «Scollega» → nessun `DataBinding`; Ctrl+Z lo riporta; su una postazione
  `find.byKey(workspace3d.edit.bind)` è vuoto.
  *Fatto:* test in `room_binding_test.dart`. Se la sorgente resta quella
  del collegamento, restano anche i suoi estremi (cambiare solo l'effetto
  non li riporta ai valori di partenza). Nomi delle sorgenti e degli
  effetti in `live_readings.dart` (`bindingSourceName`,
  `bindingTargetName`, `bindingSummary`), accanto a `bindingWords`.
- **Gate:** i tre comandi Flutter.

### Task O6d: il curriculum nella Scheda
**Files:** `workspace3d/office/curriculum.dart`,
`providers/office_presence_provider.dart`, `widgets/agent_card.dart`.
- [x] `curriculumOf`: solo `runIsOf`; mediane su chi ha il dato (`durationMs`
  = orologio, attese comprese; `orientation.modelMs` = il modello);
  `windowFull = all.length >= cap` (`cap` =
  `knowledgeGraphProvider.notifier.maxTaskNodes`); `since` = la run più
  vecchia contata.
- [x] `curriculumLines`: «12 run: 8 completate · 3 fermate · 1 fallita»
  (parole di `_outcomeWord` via `runToneOf`, zeri omessi); «Tempo
  (orologio, attese comprese): mediana 4 min su 12»; «Tempo del modello:
  mediana 2 min su 9»; «Dal 3 nov.»; con `windowFull`: «Contate solo le run
  ancora in memoria: le ultime 200 di tutta l'app.»; zero run: «Nessuna
  run registrata per questo agente.». Mai numeri senza «su N».
- [x] Scheda: sezione «Curriculum» sopra «Ultime run»; le righe delle run
  usano `runToneOfInfo(r).text` invece dell'esito inglese e si aprono con
  `showRunDetailSheet(context, ref, r.nodeId)`.
- **Test** `test/features/workspace3d/office/curriculum_test.dart`:
  fixture di 5 run (3 `completed`, 1 `stopped`, 1 `failed` senza
  `durationMs`) + 1 contenitore di squadra + 1 run di `project:altro` →
  `runs 5`, `completed 3`, `wallSamples 4`; run con progetto diverso
  esclusa; `all.length == 200` con cap 200 → `windowFull` e la riga
  esatta; mediana di [1000, 3000, 9000] = 3000. In `agent_card_test.dart`:
  la Scheda mostra «5 run: 3 completate · 1 fermata · 1 fallita» e nessuna
  stringa `completed`.
  *Fatto:* `AgentCurriculum` porta anche `cap` (la riga della finestra
  dice il numero vero); con un numero pari di campioni la mediana è la
  media dei due di mezzo; senza campioni la riga dice «non registrato per
  queste run.»; «Dal …» aggiunge l'anno quando non è quello di oggi. Senza
  run la riga del curriculum basta e «Ultime run» non c'è. Ogni riga di
  run è un bottone per Orca (parole del verdetto + glifo di
  `RunToneStyle`, mai il solo colore).
- **Gate:** i tre comandi Flutter.

### Task O4a: comandi a voce nell'ufficio
**Files:** `workspace3d/office/office_voice.dart`,
`screens/workspace3d_screen.dart` (registrazione).
- [x] `officeRollCall`: vuoto → «Nell'ufficio non c'è nessuna postazione.»;
  tutte libere (n) → «Nessuno al lavoro: 3 postazioni libere.» («1
  postazione libera»); altrimenti le non libere in ordine al lavoro → serve
  te → aspetta la chat → in coda (per numero) → fermo → finito →
  illeggibile → non trovato, «‹nome›: ‹presenceWords con " · " → ", "›»
  unite da «. », poi « Libere: N.» se ce ne sono. Esempio esatto:
  «Ricerca: Al lavoro, passo 3, legge. Test: In coda, n° 1. Libere: 1.»
- [x] Frasi: `office.who` «chi sta lavorando», «chi lavora», «chi e al
  lavoro», «cosa fanno gli agenti» → restituisce il riassunto (lo dice
  l'host: la stanza **non** chiama `_say`, niente doppio annuncio);
  `office.list` «apri l elenco», «mostra l elenco»; `office.catalog` «apri
  il catalogo», «mostra il catalogo», `blocked` se `!canEdit` → «L'ufficio
  è in sola lettura: il catalogo non si apre.»; per seggio «apri la scheda
  di ‹nome›», «scheda di ‹nome›»; per il generalista anche «apri la scheda
  del generalista di ‹cartella del progetto›»; nomi uguali (normalizzati
  con `normalizeForWake`) → un'azione sola `office.card.same.<nome>` che
  non apre niente e dice «Ci sono 2 postazioni «Generalista»: alfa, beta.
  Aprila dall'Elenco.»; `office.card.close` «chiudi la scheda», `blocked`
  senza Scheda → «Nessuna scheda aperta.». Le aperture sono `unawaited`
  e restituiscono `''`.
- [x] Registrazione: postFrame in `initState` +
  `ref.listenManual(officeRosterProvider, …)` che ri-registra in un
  postFrame; `run`/`blocked` controllano `mounted` e leggono lo stato
  fresco; `dispose` → `Future.microtask(() => voice.unregister(this))`.
- **Test** `test/features/workspace3d/office/office_voice_test.dart`:
  le stringhe esatte sopra; `matchVoiceAction("apri l'elenco", actions)`
  → `office.list`; «chi non sta lavorando» → null; due «Generalista» →
  un solo id `office.card.same.generalista`; **guardia**: nessun id o frase
  contiene `affida|riprendi|rispondi|riprova|annulla|ferma|approva|conferma`,
  e il sorgente di `office_voice.dart` non contiene `enqueue(`, `resume(`,
  `retry(`, `cancel(` né `backgroundAgentQueueProvider`. In
  `workspace3d_screen_test.dart`: dopo il primo frame
  `voiceActionRegistryProvider.notifier.all` contiene `office.who`;
  `routeVoice('chi sta lavorando', …)` dà `VoiceRoute.command` con il
  riassunto; `routeVoice('apri la scheda di Ricerca', …)` apre
  `workspace3d.card.postazione`; uscita dalla pagina → nessuna azione
  `office.*` registrata.
  *Fatto:* la stanza ri-registra solo quando cambiano le postazioni
  (entità, nome, cartella), non a ogni lettura del roster: così non torna
  in cima al registro senza motivo. Le postazioni sono quelle disegnate,
  come la striscia. Un generalista unico si apre anche con «apri la scheda
  del generalista»; due progetti con la stessa cartella non si
  distinguono, e «… del generalista di ‹cartella›» va all'azione che
  rimanda all'Elenco. I test della stanza stanno nel gruppo «voce
  dell'ufficio» di `workspace3d_screen_test.dart` (anche: una postazione
  posata dopo l'apertura entra nei comandi; «chiudi la scheda» senza Scheda
  dice «Nessuna scheda aperta.»).
- **Gate:** i tre comandi Flutter.

### Task O4b: dettatura nella Scheda (mandare resta un clic)
**Files:** `widgets/agent_card.dart`.
- [x] Sink posato in postFrame, tolto in microtask solo se ancora suo
  (try/catch), callback `late final` (una Scheda ricreata per un altro
  agente non toglie il sink della nuova: key `workspace3d.card.$card`).
- [x] Bersaglio scelto **all'arrivo** delle parole: `_answer` se visibile
  (`needsInput && canResume`), altrimenti `_prompt` se il seggio è
  `seated`, altrimenti nessuno → `onSay('Questa postazione non prende
  compiti: non ho scritto niente.')`. Le parole **si aggiungono** (uno
  spazio se il campo non è vuoto), il campo prende il fuoco, `onSay('Scritto
  in «Cosa deve fare?». Per mandarlo premi Affida.')` (o «… premi Rispondi
  e riprendi.»).
- [x] Riga sotto i campi: «Ctrl+M: detta qui. I comandi dell'ufficio
  vincono sulla dettatura; mandare resta un clic.»
- **Test** in `agent_card_test.dart`: `sink('scrivi i test')` →
  `_prompt.text == 'scrivi i test'`, coda del fake senza compiti nuovi;
  secondo `sink('e la doc')` → `'scrivi i test e la doc'`; compito in
  `needsInput` con `canResume` → il testo va in `workspace3d.card.answer` e
  `resume` del fake mai chiamato; Scheda chiusa →
  `voiceTextSinkProvider` torna null; Scheda A sostituita da B → il sink è
  quello di B. In `voice_router_test.dart` già c'è «i comandi vincono sul
  sink»: un caso con `office.list` registrato e sink posato →
  `VoiceRoute.command`.
  *Fatto:* la riga sta sotto il campo che la dettatura riempie adesso:
  sotto «Affida» (sotto il campo spingeva il pulsante fuori dalla parte
  visibile della Scheda), oppure sotto «La tua risposta» quando c'è una risposta da
  dare (lì vanno le parole). La risposta dice «Scritto in «La tua
  risposta». Per mandarla premi Rispondi e riprendi.». Parole vuote non
  fanno niente; una postazione illeggibile o orfana lo dice. Il caso del
  router usa le vere `officeVoiceActions` (le frasi di O4a), e la stessa
  frase non di comando va al sink. Un mutante che toglie il sink senza
  guardare di chi è fa fallire «A sostituita da B».
- **Gate:** i tre comandi Flutter, poi l'intera suite.

## Fuori da questo giro
- **Prefab «Disponi l'ufficio» (O6): saltato.** Non entra pulito: lo
  strato utente annulla una op per volta (`undoUser`), quindi un lotto
  vorrebbe o un tipo di op nuovo (schema da alzare, sennò le build vecchie
  spostano `user.json` in `*.bad-<ms>`) o gruppi di annullamento solo in
  memoria nel controller (che cambiano significato dopo un riavvio), più un
  pianificatore di posti nuovo (oggi `freeSpot` costa una validazione
  intera per candidato: ~3000 per 12 postazioni sul thread della UI). Da
  decidere con l'utente insieme a M2.
- O2, O3, O5, O8 (scelte dell'utente). Comandi a voce che modificano la
  stanza (sposta, ruota, togli). Chiedere prima di chiudere una Scheda con
  testo dettato.

## Review Focus
1. **La voce che arriva alla coda** — un'azione o il sink che chiama
  `enqueue/resume/retry/cancel`: guardia di O4a (frasi + sorgente) e test
  O4b «`resume` del fake mai chiamato».
2. **Sink di un'altra Scheda tolto** — la `dispose` della Scheda A che
  azzera il sink appena posato dalla B: test O4b «A sostituita da B».
3. **Tempesta di ricostruzioni** — la stanza che si ricostruisce a ogni
  lettura da 2 s o a ogni frame del misuratore: test O6a (listener 0 volte
  nello stesso secchio, `gpuMetricsProvider` mai letto senza binding) e
  O6b (build della stanza non sale fra 41 e 44).
4. **Rinomina fantasma** — un `delete` fallito in silenzio che produce
  un'offerta e sposta la postazione su un agente mentre il vecchio file è
  ancora lì: test O7 col fake che lascia il file.
5. **`scaleY` che cresce oltre il validato** — compenetrazioni senza
  z-buffer: test O6b «livello 10 = altezza validata», mai di più.
