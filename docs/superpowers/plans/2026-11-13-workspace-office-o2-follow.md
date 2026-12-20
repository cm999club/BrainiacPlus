# Ufficio V.3D — domande come card, linea del tempo, viste della stanza: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** un agente dell'ufficio che ha bisogno di una decisione **si ferma e
chiede** invece di indovinare: lo strumento `ask` sospende il segmento, la
GPU si libera, il compito va in «Serve te» con le domande strutturate salvate
insieme al compito (e, per riprendere da lì, la run sospesa salvata accanto,
così sopravvive a un riavvio), la Scheda le mostra come scelte in stile
`InteractionCard`, e un clic (o Ctrl+Invio) riprende la run **dal punto della
domanda** con `answer.toModelText` come risposta. Chi segue un compito vede
**quando** è stato in coda, al lavoro o ad aspettare la persona (solo da orari
veri, mai stimati), le **proprie azioni** come eventi («Hai affidato», «Hai
risposto», «Hai ripreso», «Hai lasciato stare», «Hai annullato») e i **tetti
dell'autopilota** come misuratore dove i dati esistono. La stanza ha **viste
salvate** — Ingresso, Dall'alto, Core, ogni postazione — da un menu, coi
tasti 1-4 e a voce («vai alla postazione di …», «vista dall'alto»).

**Architecture:** tre fili indipendenti, costruiti in quest'ordine perché il
secondo e il primo condividono il formato del compito.

1. **Il formato del compito cresce in modo compatibile** (task 1): un
   `BackgroundTask` porta `events` (lista chiusa, con tetto), `pendingAsk`
   (la `InteractionRequest` in JSON, conservata **grezza**: un campo che
   questa build non conosce non si perde), `meter` (i numeri dell'autopilota)
   e le chiavi che non conosce (`extra`), riscritte tali e quali. Campo
   assente = comportamento di prima.
2. **Seguire una run** (task 2 e 7): la coda, e solo lei, scrive gli eventi a
   ogni passaggio (così pannello, finestra e Scheda li registrano una volta);
   la Scheda li legge con una funzione pura `taskTimeline` che conta le
   durate solo fra coppie di orari registrati.
3. **O2** (task 3-6): l'esecutore, se il compito è dell'ufficio
   (`suspendOnAsk`), tiene la richiesta invece di rispondere «decidi tu»; il
   runner chiude il segmento con `SegmentEndReason.asked` (le chiamate dopo
   l'`ask` nella stessa risposta risultano **non eseguite**), la `SuspendedRun`
   si costruisce come per `stepLimit`; l'autopilota la porta fuori come
   `AskMove(kind: question)` **prima** di ogni tetto; la coda salva le domande
   nel compito e la run sospesa in un file a parte; la ripresa passa
   dall'unica strada di oggi, `queue.resume(id, answer:)` → `takeResumeNote` →
   `execute(resumeNote:)` → `_runnerForAgent` (mandato riletto, mai
   allargato). Le domande dell'ufficio **non entrano mai**
   nell'`InteractionBroker`: hanno una bozza in un provider dell'area AI, la
   Scheda risponde, pannello e striscia riflettono.
4. **Viste della stanza** (task 8): una tabella pura di pose
   (`render/room_views.dart`), un volo breve guidato da `scheduleFrameCallback`
   attraverso `_move` (niente `setState`, niente Ticker), interrotto da ogni
   gesto della persona e sostituito da un salto con «riduci movimento».

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1, Dart puro per formato, eventi,
linea del tempo, codec della run sospesa e pose della camera;
`path_provider` e `dart:io` (già usati dallo store dei compiti) per il file
della run sospesa. **Nessuna dipendenza nuova.**

**Spec:** `docs/superpowers/specs/2026-11-12-workspace-office-design.md`
(riga O2, «Fatti», e la sezione nuova «Il giro O2 (2026-11-13)»),
`docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md` (3.2 punto 4:
«sì a O2, nel giro dopo»; 5 «Dopo»: «Seguire una run» e «Navigazione»),
`docs/superpowers/specs/2026-11-11-workspace-3d-design.md` (camera e stanza).

**Dalla spec ai task.** «Seguire una run» di «5. Dopo» qui è solo la linea del
tempo, gli eventi della persona e il misuratore: «Annulla le modifiche» per
ogni run dello storico, avanzamento da `plan.md` e righe «attenzione» dal log
restano fuori (vedi «Fuori da questo giro»). Di «Navigazione» entrano le viste
salvate e la voce; «Isometrica» e «Pianta» diventano **una** vista, «Dall'alto»
(quasi ortografica, vedi le scelte), e lo spostamento di precisione in pianta
resta fuori.

## Global Constraints
- **Delega dell'utente:** «Procedi continua in automode», dopo aver delegato le
  scelte aperte («ignorando le autorizzazioni»). Ogni scelta presa qui o
  durante il lavoro si scrive come «Scelta di Claude su delega (2026-11-13)»
  col motivo (nel commit, e quelle di questo piano anche nella spec
  dell'ufficio). **Resta vietato**: push e merge, upgrade di Flutter/SDK,
  scaricare modelli o far girare inferenza sulla GPU, rete, comandi
  distruttivi.
- Si lavora **solo** in
  `/home/utente/BrainiacPlus/.claude/worktrees/window-rounded-corners-linux-f4ac64`,
  con percorsi assoluti. Non si toccano: `lib/main.dart`, `pubspec.yaml`,
  `android/`, `ios/`, `.env*`, `.claude/CLAUDE.md`, `graphify-out/` (le sue
  modifiche estranee restano fuori da ogni commit: `git add` per percorso,
  mai `-A`). Nessuna dipendenza nuova.
- **La GPU è una**: la domanda in background **non** si aspetta dentro la
  chiamata dello strumento (terrebbe la coda seriale e l'`InferenceGate`
  finché la persona risponde); il segmento finisce, `_runOne` ritorna, la
  coda passa al compito dopo. Nessun test fa inferenza.
- **Le approvazioni mai a voce; riprendere è sempre un clic** (o Ctrl+Invio
  nel campo/nelle scelte della Scheda). Esc e Invio da soli non riprendono
  mai. La voce può solo **scegliere** un'opzione di una domanda singola
  (`spokenAnswerFor`), mai inviare. `office_guards_test.dart` e
  `office_voice_test.dart` restano verdi.
- **I compiti non dell'ufficio non cambiano** (`BackgroundTask.agent == null`):
  `ask` risponde «decidi tu» come oggi, niente `pendingAsk`, niente file della
  run sospesa. Gli eventi invece si registrano per tutti i compiti (sono
  dati, non comportamento), ma «Hai affidato» solo per l'ufficio.
- **Il mandato non si allarga mai in ripresa**: la ripresa con risposta passa
  da `TeamOrchestrator._runnerForAgent` come oggi; `AgentUnavailable` /
  `AgentWidened` fanno fallire il compito chiuso, e **mai** si ripiega su
  `buildRunner(null, null)` per un compito con `agent`.
- **Formato:** ogni campo nuovo è facoltativo; un compito scritto prima si
  legge com'era (`test/features/ai_assistant/fixtures/background_tasks_v1.json`,
  nuovo nel task 1, verde a ogni task); ciò che una build più nuova ha scritto
  e questa non capisce (chiavi del compito, eventi di tipo sconosciuto, campi
  della domanda, versione del file della run sospesa) **resta** su disco e si
  riscrive tale e quale.
- **Orari veri soltanto:** durate solo fra due eventi registrati dall'orologio
  iniettabile della coda (`_now()`); un intervallo con l'orologio che va
  indietro non si conta; un compito senza eventi dice «Linea del tempo non
  registrata». `startedAt` e `stepCount` non cambiano significato.
- Testi in italiano; ogni stato con parole e glifo, mai solo colore; colori
  solo `HudToken`/`HudTheme`; icone da `AppIcons`; un esito si annuncia una
  volta con `_say` (Orca su Linux non riceve le regioni vive). Niente
  `print`/`debugPrint`.
- Gate di ogni task: `dart format lib test tool && flutter analyze && flutter test`
  (14661 test prima di questo giro). Per i task che cambiano ciò che si vede,
  le PNG di `WORKSPACE3D_PNG` rifatte e **aperte**.
- Commit semantici in inglese, uno per task, messaggio = cosa + perché, con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Eventi** — `lib/features/ai_assistant/models/task_event.dart` (Dart puro):
  `enum TaskEventKind { given, retried, queued, started, asked, paused, answered, resumed, letGo, cancelled, ended }`;
  `class TaskEvent { final TaskEventKind? kind; final DateTime at; final String? text; final int? steps; final String? status; final Map<String, Object?>? raw; bool get byPerson; Map<String, Object?> toJson(); static TaskEvent? fromJson(Object? json); const TaskEvent(this.kind, this.at, {this.text, this.steps, this.status}); }`
  (`at` sempre UTC; `kind == null` ⇔ `raw != null`: un evento di tipo
  sconosciuto o con `at` illeggibile, riscritto con `raw` tale e quale;
  `fromJson` restituisce null solo per ciò che non è una mappa; `text` al
  massimo `kTaskEventTextMax = 160` caratteri, tagliato con «…»; `byPerson`
  vero per `given, retried, answered, resumed, letGo, cancelled`);
  `const kTaskEventsMax = 48`;
  `List<TaskEvent> appendTaskEvent(List<TaskEvent> events, TaskEvent e)`
  (oltre il tetto toglie i più vecchi **dopo** il primo `given`/`retried`,
  che resta sempre).
- **Misuratore** — `lib/features/ai_assistant/models/autopilot_meter.dart`
  (Dart puro): `class AutopilotMeter { final int segments; final int maxSegments; final int activeSeconds; final int maxMinutes; final int? generatedTokens; final int maxGeneratedTokens; final int segmentSteps; final int maxSegmentSteps; final DateTime at; AutopilotMeter withStep(); Map<String, Object?> toJson(); static AutopilotMeter? fromJson(Object? json); }`
  (`generatedTokens == null` = il motore non li riporta, **mai** 0;
  `withStep()` = `segmentSteps + 1`). In `services/autopilot_policy.dart`:
  `AutopilotMeter meterOf(AutopilotLedger ledger, AutopilotLimits limits, {required DateTime now, required int segmentSteps, required int maxSegmentSteps})`.
- **Compito** — `BackgroundTask` prende
  `final List<TaskEvent> events` (predefinito `const []`),
  `final Map<String, Object?>? pendingAskJson`,
  `final AutopilotMeter? meter`,
  `final Map<String, Object?> extra` (chiavi sconosciute lette dal file);
  `InteractionRequest? get pendingAsk` (letta da `pendingAskJson`, null se
  non si legge: allora la Scheda mostra `summary` come oggi);
  `copyWith(events:, pendingAskJson:, clearPendingAsk:, meter:, clearMeter:)`.
  JSON: `events`, `pendingAsk`, `meter` scritti solo se presenti; `extra`
  scritte **prima** delle chiavi note (una nota vince sempre).
- **Coda** — `BackgroundAgentQueue`:
  `bool resume(String id, {String? answer, String? askId})` (restituisce
  false e non cambia niente se il compito non è riprendibile **o** se
  `askId` non è l'id di `task.pendingAsk`: una risposta a una domanda
  vecchia non parte);
  `void noteAutopilot(String id, String line, {AutopilotMeter? meter})`;
  `void noteStep(String id)` (già esiste il conteggio dei passi per
  `onStep`: questo nome è quello che lo fa, aggiornando anche
  `meter.withStep()`);
  `ResumeLost? resumeLostOf(String id)` con
  `enum ResumeLost { notSaved, tooBig, newerFormat, unreadable }` (definito
  in `suspended_run_store.dart`, che la coda importa: mai il contrario);
  costruttore `SuspendedRunStore? suspendedStore` (null = come oggi, solo in
  memoria).
- **Esecutore e runner** — in `services/ask_tool.dart`:
  `const kAskSuspendedOutput = 'Domande consegnate alla persona: il compito resta fermo finché risponde. La risposta arriva qui sotto.'`,
  `const kAskNotRunOutput = 'Non eseguito: ti eri fermato a chiedere alla persona. Rifallo dopo la risposta, se serve ancora.'`,
  `const kAskNoAnswerNote = 'La persona ha ripreso senza rispondere: decidi tu e dillo nel riassunto.'`,
  `String askedLine(InteractionRequest r)` («⏸ Mi fermo a chiederti: ‹titolo›»,
  e « (+N domande)» se più d'una).
  `AgentToolExecutor({…, bool suspendOnAsk = false})`,
  `InteractionRequest? get pendingAsk`.
  `SegmentEndReason.asked`; `AgentRunResult.pendingAsk` (`InteractionRequest?`)
  e `AgentRunResult.meter` (`AutopilotMeter?`, messo solo dal driver);
  `buildAgenticRunner(…, bool suspendOnAsk = false)`.
  `const askRuleSuspended` accanto ad `askRule` in `agentic_runner.dart`.
- **Autopilota** — `AskKind.question`; `StopCode.question` con
  `label` «si è fermata a chiederti».
- **Run sospesa su disco** — `lib/features/ai_assistant/services/suspended_run_codec.dart`
  (Dart puro): `const kSuspendedRunFormat = 'brainiac.suspended-run'`,
  `const kSuspendedRunVersion = 1`, `const kSuspendedRunMaxBytes = 8 * 1024 * 1024`;
  `Map<String, Object?> encodeSuspendedRun(SuspendedRun r)`;
  `SuspendedRun decodeSuspendedRun(Object? json)` (lancia
  `NewerSuspendedRunException` per `version` > 1, `FormatException` per il
  resto). `lib/features/ai_assistant/services/suspended_run_store.dart`:
  `abstract class SuspendedRunStore { Future<bool> save(String taskId, SuspendedRun r); Future<({SuspendedRun? run, ResumeLost? lost})> load(String taskId); Future<void> delete(String taskId); Future<void> sweep(Set<String> keep); }`,
  `JsonFileSuspendedRunStore(Directory dir)` (file
  `<ApplicationSupport>/background_runs/<taskId>.json`, scrittura in
  `<taskId>.json.tmp` + `rename`, permessi `0600`; `save` false oltre
  `kSuspendedRunMaxBytes`; un `taskId` che non è `^[A-Za-z0-9._-]{1,80}$` non
  diventa mai un percorso), `MemorySuspendedRunStore` per i test.
- **Bozza della risposta** — `lib/features/ai_assistant/models/interaction_draft.dart`
  (Dart puro): `class InteractionDraft { final Map<String, List<String>> choices; final Map<String, String> texts; final bool byVoice; InteractionDraft pick(InteractionQuestion q, String label); InteractionDraft text(InteractionQuestion q, String t); bool complete(InteractionRequest r); InteractionAnswer toAnswer(); static InteractionDraft fromAnswer(InteractionAnswer a, {bool byVoice = false}); }`.
  `lib/features/ai_assistant/controllers/background_answers_provider.dart`:
  `backgroundAnswerDraftProvider` =
  `StateProvider.family<InteractionDraft, String /* request.id */>`;
  `pendingBackgroundAsksProvider` =
  `Provider<List<({BackgroundTask task, InteractionRequest request, bool canResume, ResumeLost? lost})>>`
  (dalla coda: `needsInput` con `pendingAsk` leggibile).
- **Modulo delle domande** — `lib/features/ai_assistant/widgets/chat/interaction_questions_form.dart`:
  `InteractionQuestionsForm({required InteractionRequest request, required InteractionDraft draft, required ValueChanged<InteractionDraft> onChanged, bool enabled = true, bool digitKeys = true})`
  — solo disegno e scelta, **niente** invio, niente Esc, niente
  `requestFocus` all'avvio; con `digitKeys` le cifre 1-4 scelgono
  un'opzione della domanda che ha il focus e sono **consumate** (non salgono
  mai alla stanza). `InteractionCard` lo usa dentro di sé (stesse chiavi,
  stesso comportamento: `interaction_card_test.dart` non cambia).
- **Voce** — `lib/features/voice/voice_choice_target.dart`:
  `class VoiceChoiceTarget { final InteractionRequest request; final void Function(InteractionAnswer) fill; }`,
  `final voiceChoiceTargetProvider = StateProvider<VoiceChoiceTarget?>((_) => null)`.
- **Linea del tempo** — `lib/features/workspace3d/office/task_timeline.dart`
  (Dart puro): `enum TimelineMark { person, queue, work, waitsYou, end }`;
  `typedef TimelineEntry = ({DateTime at, String words, TimelineMark mark})`;
  `class TaskTimeline { final bool recorded; final List<TimelineEntry> entries; final Duration queued; final Duration working; final Duration waitedYou; final bool clockJumped; final int rounds; }`;
  `TaskTimeline taskTimeline(BackgroundTask t, {required DateTime now})`;
  `String durationWords(Duration d)` («45 s», «3 min 10 s», «2 h 5 min»);
  `List<({String label, String value, double? fraction})> meterRows(AutopilotMeter m)`.
- **Viste** — `lib/features/workspace3d/render/room_views.dart` (Dart puro):
  `enum RoomView { entrance, overhead, core }`;
  `OrbitCamera viewCamera(RoomView v)`;
  `OrbitCamera stationCamera(Placement p)`;
  `OrbitCamera lerpCamera(OrbitCamera a, OrbitCamera b, double t)`;
  `String roomViewWords(RoomView v)` («Ingresso», «Dall'alto», «Core»);
  `const kViewFlight = Duration(milliseconds: 360)`. In `room_camera.dart`:
  `const OrbitCamera.preset({required double yaw, required double pitch, required double distance, required Vec3 target, required double fovY})`
  (assert `pitch < 1.46`, `distance <= 30`, `0.3 <= fovY <= 1.2`, niente
  clamp), `bool get beyondOrbit`, `OrbitCamera toOrbit()`; `orbit()` e
  `zoom()` partono da `toOrbit()` quando `beyondOrbit`.

---

### Task 1: il compito ricorda eventi, domande e tetti (formato)
**Files:** `lib/features/ai_assistant/models/task_event.dart` (nuovo),
`lib/features/ai_assistant/models/autopilot_meter.dart` (nuovo),
`lib/features/ai_assistant/models/background_task.dart`,
`test/features/ai_assistant/fixtures/background_tasks_v1.json` (nuovo: tre
compiti com'erano scritti prima di questo giro, presi da `toJson` di
`HEAD`: uno completato, uno `needsInput` con `agent`, uno `failed` con
`teamSubtasks`), `test/features/ai_assistant/task_event_test.dart` (nuovo),
`test/features/ai_assistant/background_task_test.dart`.
- [ ] `TaskEvent`, `appendTaskEvent`, `AutopilotMeter` come nelle Interfaces.
- [ ] `BackgroundTask`: i quattro campi, `pendingAsk` letta con
  `InteractionRequest.fromJson` dentro un `try` (null se lancia), `copyWith`
  coi due flag `clear…`, `fromJson` che mette in `extra` ogni chiave fuori
  dall'elenco noto (`id, prompt, projectPath, planMode, requiredQa, status, createdAt, startedAt, finishedAt, stepCount, iterations, completed, summary, error, teamSubtasks, outcome, autopilotLine, agent, agentMandate, events, pendingAsk, meter`).
  Un elemento di `events` che non è una mappa si salta; uno con `kind`
  sconosciuto o `at` illeggibile diventa `TaskEvent` con `raw`.
- **Test** `background_task_test.dart`:
  (a) la fixture v1 si legge, e ogni compito ha `events.isEmpty`,
  `pendingAsk == null`, `meter == null`, `extra.isEmpty`; `toJson` di quei
  compiti è **uguale** (mappa per mappa) a quello della fixture;
  (b) round-trip completo: un compito con 3 eventi, `pendingAskJson` di una
  richiesta con 2 domande, `meter` con `generatedTokens: null` →
  `fromJson(toJson())` uguale campo per campo, `meter.generatedTokens`
  ancora null (non 0);
  (c) **dati più nuovi conservati**: `{…, "mood": {"x": 1}, "events": [{"kind": "teleported", "at": "2026-11-13T10:00:00Z", "who": "z"}, 7], "pendingAsk": {…, "future": true}}`
  → `extra == {'mood': {'x': 1}}`, un evento con `kind == null` e `raw`
  uguale alla mappa d'ingresso, il `7` sparito; `toJson()` riscrive `mood`,
  l'evento sconosciuto **identico** e `pendingAsk.future == true`;
  (d) una chiave di `extra` che si chiama come una nota (`'status'`) non
  vince mai: `fromJson` non la mette in `extra`.
  `task_event_test.dart`: `appendTaskEvent` su 48 eventi che cominciano con
  `given` → 48, il primo è ancora `given`, il secondo vecchio è uscito;
  `text` di 300 caratteri → 160 che finiscono con «…»; `at` sempre UTC anche
  se costruito locale; `byPerson` vero solo per i sei tipi.
- **Gate:** i tre comandi.
- **Commit:** `feat: let background tasks keep events, pending questions and autopilot meters`.

### Task 2: la coda scrive gli eventi e il misuratore
**Files:** `lib/features/ai_assistant/services/background_agent_queue.dart`,
`lib/features/ai_assistant/controllers/background_agents_provider.dart`
(`noteAutopilot(…, meter:)` dall'`AutopilotEvent`, `noteStep` in `onStep`),
`lib/features/ai_assistant/services/autopilot_policy.dart` (`meterOf`),
`lib/features/ai_assistant/services/autopilot_driver.dart` (`finish()` mette
`meter` nel risultato), `lib/features/ai_assistant/services/agentic_runner.dart`
(`AgentRunResult.meter`), `test/features/ai_assistant/background_agent_queue_test.dart`,
`test/features/ai_assistant/autopilot_driver_test.dart`.
- [ ] Un solo helper `_note(String id, TaskEvent e)` che fa `appendTaskEvent`
  sul compito; **nessun** evento nasce fuori dalla coda.
- [ ] Passaggi: `_add` → `given` se `agent != null`, altrimenti `queued`
  (e un compito rifiutato dal guardiano ha solo quell'evento più `ended`
  con `status: failed`); `retry` → il compito nuovo nasce con `retried`
  (`text`: l'id del vecchio) invece di `given`; `_runOne` all'inizio →
  `started`; alla fine → `asked` (se `pendingAsk`, task 4), `paused`
  (`needsInput` senza domande, `text` = prima riga di `askText`) oppure
  `ended` (`status` = nome dello stato finale), sempre con `steps` = passi
  di quel giro (`result.steps.length`); `resume` → `answered` (`text` =
  risposta tagliata) se la risposta non è vuota, altrimenti `resumed`;
  `letGo` → `letGo`; `cancel` → `cancelled` **al clic**, anche per un
  compito `running` (lo stato cambia dopo, in `_runOne`), ma non due volte
  di fila nello stesso giro.
- [ ] Misuratore: `meterOf` dalla `AutopilotLedger` (`activeAt(now)` in
  secondi, segmenti, token — null se null) e dai limiti; il provider lo
  passa con `noteAutopilot`; `noteStep` aggiunge un passo al segmento;
  `finish()` del driver lo calcola una volta alla fine (con i passi
  dell'ultimo segmento e `maxSegmentSteps` = il tetto di passi del
  segmento che il driver ha usato) e la coda tiene `result.meter ?? task.meter`.
  Senza autopilota il misuratore resta null. *Scelta di Claude su delega
  (2026-11-13):* il libro mastro riparte a ogni ripresa come oggi (nessun
  `continuing` in background): il misuratore è **del giro**, e la Scheda lo
  dice. Motivo: cambiare i tetti in ripresa è un'altra responsabilità.
- [ ] Le scritture restano quelle di `_persist` di oggi: niente scrittura per
  passo né per riga dell'autopilota; il misuratore finale si salva con la
  transizione di fine giro.
- **Test** `background_agent_queue_test.dart` (orologio finto che avanza a
  mano): compito dell'ufficio affidato a t0, partito a t0+5 s, `needsInput`
  a t0+65 s, ripreso con risposta a t0+3600 s, partito a t0+3602 s, finito
  a t0+3700 s → eventi esattamente
  `[given@0, started@5, paused@65 (steps 4), answered@3600 («Postgres»), started@3602, ended@3700 (completed, steps 2)]`;
  un compito senza agente → primo evento `queued`, mai `given`; `cancel` su
  `running` → `cancelled` subito, stato ancora `running`, poi `ended`
  `cancelled`; due `cancel` di fila → un solo `cancelled`; `cancel` su
  `queued` → `cancelled` + `ended`; `letGo` → `letGo` + stato `cancelled`;
  `retry` → nuovo compito con primo evento `retried` e `text` = vecchio id,
  il vecchio invariato; 60 transizioni → 48 eventi, il primo `given`;
  `startedAt` dopo la ripresa è quello della ripresa (significato
  invariato) e `createdAt` mai toccato; il misuratore: dopo un
  `noteAutopilot(meter: m)` e 3 `noteStep`, `meter.segmentSteps == m.segmentSteps + 3`;
  nessun `_persist` in più per i passi (store finto che conta le scritture).
  `autopilot_driver_test.dart`: un drive di 2 segmenti → `result.meter`
  con `segments == 2`, `maxSegments == limits.maxSegments`,
  `generatedTokens == null` se il motore non ha riportato l'uso.
- **Gate:** i tre comandi.
- **Commit:** `feat: record each background task's transitions and the person's actions as events`.

### Task 3: `ask` sospende il segmento (esecutore e runner)
**Files:** `lib/features/ai_assistant/services/ask_tool.dart`,
`lib/features/ai_assistant/services/agent_tool_executor.dart`,
`lib/features/ai_assistant/services/agentic_runner.dart`,
`lib/features/ai_assistant/controllers/ai_chat_controller.dart`
(`buildAgenticRunner(suspendOnAsk:)` fino all'esecutore),
`test/features/ai_assistant/agentic_runner_test.dart`,
`test/features/ai_assistant/agent_tool_executor_test.dart`.
- [ ] Esecutore: con `askPerson == null && suspendOnAsk && _pendingAsk == null`,
  `_ask` costruisce la `InteractionRequest` come oggi
  (`id: 'ask-N-<ms>'`, `kind: question`, titolo = prima domanda), la tiene in
  `pendingAsk` e risponde `ToolResult(ok: true, output: kAskSuspendedOutput)`.
  Un errore di parsing resta l'errore di oggi. Senza `suspendOnAsk` niente
  cambia (`kAskUnattendedOutput`).
- [ ] Runner, nel ciclo delle chiamate (`agentic_runner.dart` ~:1398-1467):
  dopo `executor.execute(call)` di un `ask` che ha lasciato `pendingAsk`,
  le chiamate **rimaste** di quella risposta non si eseguono e ricevono
  `[ERROR] … kAskNotRunOutput` nello stesso giro di risultati (così il
  modello non crede che siano girate; un secondo `ask` è fra queste e non
  sovrascrive il primo; un `done` dopo l'`ask` non chiude la run). Il turno
  dei risultati si aggiunge come sempre (~:1529), poi si esce dal ciclo.
  Un `ask` **dopo** `done` resta ignorato come oggi (l'uscita terminale
  viene prima).
- [ ] `SegmentEndReason.asked` nella catena delle ragioni (~:1533-1555)
  **dopo** `cancelled` e `interrupted`, **prima** di `completed`,
  `ceiling`, `stepLimit`; la `SuspendedRun` si costruisce da sola (~:1573).
  Il risultato porta `pendingAsk` e `askText: askedLine(request)`.
- [ ] Nota di ripresa: nello switch (~:921-928) `asked => kAskNoAnswerNote`
  quando non c'è una nota della persona (la nota della persona vince come
  oggi); arriva in coda al turno `user` dei risultati con `_withTailNote`.
- [ ] Prompt: `askRuleSuspended` («Se ti manca una decisione che solo la
  persona può prendere, usa `ask` (1-4 domande, 2-4 opzioni): il compito si
  ferma finché risponde. Non chiedere ciò che puoi leggere o verificare da
  solo. Dopo `ask` non aggiungere altre chiamate nella stessa risposta.»)
  si aggiunge alle run **nuove** con `executor.suspendOnAsk`; `askRule`
  resta per `askPerson != null`; nessuna delle due altrimenti (come oggi).
- **Test** `agentic_runner_test.dart` (chat finta a script):
  (a) **trascrizione valida dopo la ripresa**: risposta 1 = `read` + `ask` +
  `write`; il segmento finisce `asked`, `steps` contiene `read` e `ask`, **non**
  `write`; il file non esiste; nell'ultimo turno `user` c'è `[OK]` per
  `read`, `kAskSuspendedOutput` per `ask` e `kAskNotRunOutput` per `write`;
  `run(resume:, note: 'Risposta della persona: "DB?" → "Postgres"')` →
  la conversazione mandata al modello non ha **mai** due turni `user` di
  fila né due `assistant` di fila, il turno dopo l'assistente con il blocco
  `ask` è `user` e contiene sia `kAskSuspendedOutput` sia «Postgres», il
  prompt di sistema è lo stesso di prima (non ricostruito);
  (b) ripresa senza nota → il turno finisce con `kAskNoAnswerNote`;
  (c) `ask` + `done` nella stessa risposta → `completed == false`,
  `endReason == asked`; `done` + `ask` → `completed` come oggi;
  (d) due `ask` nella stessa risposta → `pendingAsk.questions` sono quelle
  del primo, il secondo ha `kAskNotRunOutput`;
  (e) cancellazione durante il segmento con un `ask` → `cancelled` vince;
  (f) senza `suspendOnAsk` (background di oggi) → `ask` risponde
  `kAskUnattendedOutput`, la run continua, `pendingAsk == null`;
  (g) il prompt di sistema di una run nuova con `suspendOnAsk` contiene
  `askRuleSuspended` e non `askRule`; senza, nessuna delle due.
  `agent_tool_executor_test.dart`: `suspendOnAsk` + parsing sbagliato →
  `ok: false` come oggi e `pendingAsk == null`.
- **Gate:** i tre comandi.
- **Commit:** `feat: suspend a background segment at the ask tool instead of answering for the person`.

### Task 4: la domanda arriva alla coda (autopilota, orchestratore, coda)
**Files:** `lib/features/ai_assistant/services/autopilot_policy.dart`
(`AskKind.question`, regola 0, `stopCodeForAsk`),
`lib/features/ai_assistant/services/autopilot_driver.dart` (`finish()`),
`lib/features/ai_assistant/models/run_verdict.dart` (`StopCode.question`),
`lib/features/ai_assistant/vault/vault_run_note.dart` (se il suo switch lo
chiede), `lib/features/ai_assistant/services/background_agent_queue.dart`
(`pendingAsk`, `resume(askId:)`),
`lib/features/ai_assistant/controllers/background_agents_provider.dart`
(`suspendOnAsk: task.agent != null` nel `worker`),
`test/features/ai_assistant/autopilot_policy_test.dart`,
`test/features/ai_assistant/background_autopilot_test.dart`,
`test/features/ai_assistant/team_orchestrator_test.dart`,
`test/features/ai_assistant/background_agent_queue_test.dart`.
- [ ] `decide()`: **prima** della regola 1 e dei tetti, `facts.end == asked`
  → `AskMove(kind: AskKind.question)`. `stopCodeForAsk(question)` →
  `StopCode.question`. `finish()` copia `pendingAsk` dal risultato del
  segmento e, per `AskKind.question`, `askText` del runner (non la riga
  dell'autopilota).
- [ ] Senza autopilota (`team_orchestrator.dart` ~:534-542) il risultato del
  runner porta già `askText`, `pendingAsk` e `resume`: la coda lo tratta come
  un «Serve te» (`asking` vero), **mai** come completato.
- [ ] Coda, fine giro: con `result.pendingAsk != null`, `needsInput`,
  `pendingAskJson = request.toJson()`, `summary = askText`, evento `asked`
  (`text` = titolo); un giro che finisce senza domanda pulisce
  `pendingAskJson`. `resume(id, answer:, askId:)`: con `pendingAsk` e un
  `askId` diverso → false, niente cambia; `pendingAskJson` **resta** sul
  compito finché il giro ripreso non finisce (se la ripresa fallisce, la
  domanda e l'evento `answered` restano visibili). `letGo` pulisce
  `pendingAskJson`; `retry` non la copia.
- [ ] `worker()`: `suspendOnAsk: task.agent != null`. Niente altro cambia
  per i compiti senza agente.
- **Test:** `autopilot_policy_test.dart`: `asked` con il tetto dei segmenti
  raggiunto nello stesso segmento → `AskMove(kind: question)`, non
  `ceiling`; con `limits.enabled == false` → ancora `AskMove(question)`.
  `background_autopilot_test.dart`: compito dell'ufficio (orchestratore
  finto che fa girare un runner vero con chat a script) che chiede →
  `needsInput`, `pendingAsk.questions.length == 2`, `outcome.stopCode == StopCode.question`,
  `canResume` vero, la coda passa al compito dopo (un secondo compito in
  coda parte senza aspettare); `resume(answer: answer.toModelText(req), askId: req.id)`
  → la chat finta riceve, nell'ultimo turno `user`, «Risposta della
  persona:» seguito dalla riga `"…" → "…"`; stesso scenario con autopilota
  spento → stesso esito. **Compiti non dell'ufficio invariati**: lo stesso
  script su un compito senza `agent` → `ask` riceve «decidi tu», il compito
  `completed`, `pendingAskJson == null`, `toJson()` senza la chiave
  `pendingAsk`. **Domanda vecchia**: `resume(askId: 'altro')` → false,
  stato `needsInput`, nessun evento nuovo.
  `team_orchestrator_test.dart`, **file dell'agente cambiato prima della
  risposta**: compito in `needsInput` con mandato fissato; il sottoagente
  ora chiede una cartella in più; `resume(answer:, askId:)` → il compito
  finisce `failed` con l'errore di `AgentWidened` («…nessun lavoro fatto»),
  `buildRunner(null, null)` mai chiamato (contatore nel finto),
  `pendingAskJson` ancora presente, l'ultimo evento `answered` col testo
  della risposta, poi `ended` `failed`; stesso esito con il file cancellato
  (`AgentUnavailable`).
- **Gate:** i tre comandi.
- **Commit:** `feat: carry an office agent's question from the run to the queue and back`.

### Task 5: la run sospesa sopravvive a un riavvio
**Files:** `lib/features/ai_assistant/services/suspended_run_codec.dart`
(nuovo), `lib/features/ai_assistant/services/suspended_run_store.dart`
(nuovo), `lib/features/ai_assistant/services/background_agent_queue.dart`
(salva, carica in `restore`, cancella), `lib/features/ai_assistant/controllers/background_agents_provider.dart`
(`JsonFileSuspendedRunStore` accanto al file dei compiti; `onRemoved` lo
pulisce), `test/features/ai_assistant/suspended_run_codec_test.dart` (nuovo),
`test/features/ai_assistant/suspended_run_store_test.dart` (nuovo, cartella
temporanea), `test/features/ai_assistant/agent_task_survives_restart_test.dart`.
- [ ] *Scelta di Claude su delega (2026-11-13):* **la run sospesa si salva**,
  in un file per compito e solo per i compiti dell'ufficio fermi a una
  domanda. Motivo: la persona risponde spesso ore dopo e l'app si riavvia
  spesso; senza il file, dopo un riavvio la risposta potrebbe solo
  «ricominciare» da zero, e O2 perderebbe il suo senso (l'agente riprende
  dal punto della domanda). Il file contiene ciò che la chat salva già per
  le sue conversazioni (contenuti letti, comandi): stessa cartella dei dati
  dell'app, permessi `0600`, mai nel progetto, cancellato appena consumato.
- [ ] Codec: `{format, version, conversation: [{role, content}], request, dirty: [...], gateRefusals, resumes, endReason: <nome>, verifyErrors, verifyRed, fixPending, reasoningOff}`;
  `endReason` sconosciuto → `FormatException`; `role` fuori da
  `system|user|assistant` → `FormatException`; `request` fuori dalla lista →
  `FormatException`.
- [ ] Store: `save` scrive solo se `utf8` ≤ `kSuspendedRunMaxBytes`
  (altrimenti false); `load` → `notSaved` (manca), `newerFormat` (versione
  più nuova: **il file resta**), `unreadable` (rotto: il file resta, la
  Scheda lo dice); `sweep(keep)` cancella i file degli id fuori da `keep`
  **solo** se di versione ≤ 1; un nome di file non valido non si tocca.
- [ ] Coda: fine giro con `pendingAsk` e `agent != null` → `save` (al meglio,
  mai `await` sul percorso della GPU; `false` → `_lost[id] = tooBig`);
  `restore()` → per ogni `needsInput` con `pendingAsk`, `load` e
  `_suspended[id] = run` oppure `_lost[id]`; poi `sweep` con gli id dei
  compiti; `takeResume` → `delete`; `letGo`, `dismiss`, tetto dei finiti →
  `delete`. `canResume` resta `needsInput && _suspended.containsKey(id)`.
- **Test** `suspended_run_codec_test.dart`: round-trip di una run con 7 turni,
  `dirty` di 2 percorsi, `endReason: asked`, `reasoningOff: true` → uguale
  campo per campo; `version: 2` → `NewerSuspendedRunException`; `role: tool`
  → `FormatException`. `suspended_run_store_test.dart`: `save` + `load`
  uguale; il file ha permessi `0600`; nessun `.tmp` rimasto; una run di 9 MB
  → `save` false e nessun file; `load` di un file con `version: 2` →
  `newerFormat` e il file è ancora lì byte per byte dopo `sweep({})`;
  `taskId` `'../x'` → nessun file fuori dalla cartella.
  `agent_task_survives_restart_test.dart`, **riavvio mentre aspetta una
  risposta**: coda 1 con store dei compiti e store delle run su disco
  temporaneo; il compito dell'ufficio chiede; si butta la coda; coda 2 sugli
  stessi file → `restore()`; il compito è `needsInput`, `pendingAsk` uguale,
  `canResume` vero; `resume(answer:, askId:)` → la chat finta riceve la
  conversazione **di prima** (stesso prompt di sistema, stessi turni) più
  la risposta; dopo `takeResume` il file non c'è più. Stesso scenario con
  il file cancellato a mano prima del riavvio → `canResume` falso,
  `resumeLostOf == notSaved`, la domanda ancora leggibile.
- **Gate:** i tre comandi.
- **Commit:** `feat: keep an office agent's suspended run on disk so a question survives a restart`.

### Task 6: le domande come card nella Scheda
**Files:** `lib/features/ai_assistant/models/interaction_draft.dart` (nuovo),
`lib/features/ai_assistant/controllers/background_answers_provider.dart`
(nuovo), `lib/features/ai_assistant/widgets/chat/interaction_questions_form.dart`
(nuovo), `lib/features/ai_assistant/widgets/chat/interaction_card.dart` (usa
il modulo), `lib/features/voice/voice_choice_target.dart` (nuovo),
`lib/features/voice/voice_router.dart`,
`lib/features/workspace3d/widgets/agent_card.dart`,
`lib/features/workspace3d/office/office_live.dart` (la striscia: «Serve te ·
N domande»), `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart`,
`test/features/ai_assistant/interaction_draft_test.dart` (nuovo),
`test/features/workspace3d/agent_card_test.dart`,
`test/features/voice/voice_router_test.dart`,
`test/features/ai_assistant/interaction_card_test.dart` (invariato: deve
restare verde così com'è).
- [ ] *Scelta di Claude su delega (2026-11-13):* le domande dell'ufficio
  **non passano dall'`InteractionBroker`** (con `sessionId` null
  comparirebbero in ogni chat e la voce le chiuderebbe subito). Una bozza
  per `request.id` in `backgroundAnswerDraftProvider`: la Scheda risponde;
  la striscia e il pannello dei compiti della chat **riflettono** (stessa
  bozza, nessun invio). Una domanda nuova ha un id nuovo, quindi una bozza
  vecchia non si applica mai a una domanda nuova.
- [ ] Scheda, compito `needsInput` con `pendingAsk`: al posto del campo libero,
  `InteractionQuestionsForm` (`workspace3d.card.questions`), poi
  «Rispondi e riprendi» (`workspace3d.card.resume`, acceso solo se la bozza è
  completa **e** `canResume`), «Decidi tu» (`workspace3d.card.decide`:
  riprende con `InteractionAnswer(skipped: true).toModelText(req)`, un clic) e
  «Lascia stare» come oggi. Il clic chiama
  `queue.resume(id, answer: draft.toAnswer().toModelText(req), askId: req.id)`;
  se restituisce false → «La domanda è cambiata: rileggi prima di
  rispondere.» Ctrl+Invio dentro il modulo = «Rispondi e riprendi» (solo se
  acceso); Invio e Esc da soli **non** riprendono (Esc chiude la Scheda come
  oggi). Le cifre 1-4 col focus nel modulo scelgono e si fermano lì.
  La riga «parte solo col tuo clic» resta.
- [ ] Dopo un riavvio senza run salvata (`!canResume`): il modulo in sola
  lettura (`enabled: false`), la riga di `resumeLostOf` («La conversazione
  non era salvata: puoi solo ricominciare.» / «…era troppo grande…» /
  «…l'ha scritta una versione più nuova…» / «…non si legge…») e
  «Ricomincia» come oggi. Dopo una ripresa fallita (task 4): le domande e
  «La tua risposta non è partita: ‹errore›.» con «Modifica nei Sottoagenti».
- [ ] Voce: la Scheda, mentre mostra una domanda **singola** ed è in cima,
  imposta `voiceChoiceTargetProvider` (e lo toglie in `dispose` o quando la
  domanda cambia); `voice_router.dart`, **dopo** la card della chat in
  attesa e **prima** dei comandi, prova `spokenAnswerFor(target.request, frase)`:
  se c'è, `target.fill(answer)` (la bozza prende `byVoice: true`) e la
  risposta parlata è «Ho scelto «‹opzione›». Per riprendere, clicca
  Rispondi e riprendi.»; **mai** `resume`. L'orecchio ambientale non tocca le
  domande dell'ufficio. *Scelta di Claude su delega (2026-11-13):* la voce
  sceglie solo da Ctrl+M, perché l'orecchio resta conversazione.
- [ ] Pannello dei compiti della chat: per un `needsInput` con `pendingAsk`
  mostra i titoli delle domande e le scelte della bozza («Scelto: …») e il
  suo «Riprendi» diventa «Riprendi senza rispondere» (riprende con la
  risposta «decidi tu», un clic, evento `answered` con quel testo).
  Striscia: il chip dell'agente dice «Serve te · 2 domande».
- **Test** `interaction_draft_test.dart`: `pick` su domanda a scelta singola
  sostituisce, su `multiSelect` aggiunge/toglie; `complete` falso finché
  una domanda senza `allowText` non ha scelta; `toAnswer().toModelText(req)`
  uguale a quello di un `InteractionAnswer` costruito a mano con le stesse
  scelte. `agent_card_test.dart`: due domande, scelta della prima col tasto
  2 e della seconda col clic → «Rispondi e riprendi» acceso; Invio → nessuna
  `resume`; Esc → nessuna `resume`; Ctrl+Invio → `resume` una volta con
  `askId == req.id` e `answer` che contiene `"…" → "…"` per tutte e due;
  il tasto 2 col focus nel modulo **non** cambia la camera (`OrbitCamera`
  della stanza uguale a prima); «Decidi tu» → `answer` uguale a
  `kAskSkippedOutput`; dopo un riavvio senza run (`canResume` falso) i
  pulsanti delle opzioni sono disabilitati e c'è «Ricomincia»; un compito
  non dell'ufficio in `needsInput` (senza `pendingAsk`) mostra il campo
  libero di oggi. `voice_router_test.dart`: target con una domanda e
  opzioni «Postgres»/«SQLite», frase «postgres» → `fill` con «Postgres»,
  coda finta senza nessuna `resume`; frase «non postgres» → niente;
  richiesta di tipo approvazione nel target → niente.
- **Gate:** i tre comandi; PNG (scatto del task 9 anticipato e guardato).
- **Commit:** `feat: answer an office agent's questions from the Scheda with a click`.

### Task 7: linea del tempo e misuratore nella Scheda
**Files:** `lib/features/workspace3d/office/task_timeline.dart` (nuovo),
`lib/features/workspace3d/widgets/agent_card.dart` (sezione «Linea del
tempo» e «Tetti dell'autopilota»), `lib/core/theme/app_icons.dart` (se
serve un glifo per segno), `test/features/workspace3d/office/task_timeline_test.dart`
(nuovo), `test/features/workspace3d/agent_card_test.dart`.
- [ ] Parole (una tabella sola): `given` «Hai affidato», `retried` «Hai
  riprovato», `queued` «In coda», `started` «Al lavoro» (dal secondo giro
  «Di nuovo al lavoro»), `asked` «Si è fermato a chiederti: ‹testo›»,
  `paused` «Si è fermato: ‹testo›», `answered` «Hai risposto: ‹testo›»,
  `resumed` «Hai ripreso», `letGo` «Hai lasciato stare», `cancelled` «Hai
  annullato», `ended` «Finito» / «Fermo» / «Annullato» / «Interrotto»
  secondo `status`; un evento sconosciuto non si mostra. Ogni riga ha l'ora
  locale «hh:mm» e il segno (`TimelineMark`).
- [ ] Durate: in coda = da `given|retried|queued|answered|resumed` al
  `started` seguente; al lavoro = da `started` al primo
  `asked|paused|ended` seguente; ti ha aspettato = da `asked|paused` a
  `answered|resumed|letGo` seguente. Un intervallo ancora aperto si chiude
  con `now` **solo** se lo stato del compito è quello giusto (`queued`,
  `running`, `needsInput`); altrimenti non si conta. Un intervallo con fine
  prima dell'inizio non si conta e accende `clockJumped`. Un compito senza
  eventi → `recorded: false`. *Scelta di Claude su delega (2026-11-13):*
  niente ricostruzioni da `createdAt`/`startedAt`/`finishedAt` per i compiti
  di prima: con una ripresa in mezzo mentirebbero.
- [ ] Scheda, sotto «Segui»: riga dei totali («In coda 5 s · al lavoro
  1 min 40 s · ti ha aspettato 59 min»), le ultime 6 righe e «Mostra tutto»
  (`workspace3d.card.timeline.all`); con `clockJumped` «L'orologio del
  computer è cambiato: un tratto non è contato.»; senza eventi «Linea del
  tempo non registrata per questo compito.» Si aggiorna col
  `runClockProvider` solo mentre un intervallo è aperto. Tutto con
  `Semantics` leggibile da Orca (una riga = una frase).
- [ ] «Tetti dell'autopilota · questo giro» quando `meter != null`: righe da
  `meterRows` con barra (`LinearProgressIndicator`, `HudToken`) e parole
  («Segmenti 3 di 8», «Tempo 12 di 90 min», «Token 41K di 300K» oppure
  «Token: il motore non li riporta» senza barra, «Passi del segmento 7 di
  12»); una barra piena ha anche la parola «al tetto». Senza misuratore
  (autopilota spento, squadra) solo «Passi: N» come oggi.
- **Test** `task_timeline_test.dart`, **orologio che cambia e orari
  mancanti**: (a) la sequenza del task 2 → `queued == 5 s + 2 s`,
  `working == 60 s + 98 s`, `waitedYou == 3535 s`, `rounds == 2`, parole
  esatte nell'ordine; (b) `started` a 10:00 e `ended` a 09:58 (orologio
  indietro) → quel tratto non contato, `working` resta quello degli altri,
  `clockJumped` vero, nessuna durata negativa da nessuna parte;
  (c) compito senza eventi (fixture v1) → `recorded == false`, `entries`
  vuota, tutte le durate zero; (d) compito `queued` dopo `answered` alle
  10:00, `now` 10:03 → `queued` comprende 3 min; lo stesso compito
  `failed` senza `started` dopo → quei 3 min **non** contati; (e) evento
  sconosciuto in mezzo → ignorato, gli intervalli intorno uguali;
  (f) `meterRows` con `generatedTokens == null` → la riga dei token senza
  `fraction`, mai «0K». `agent_card_test.dart`: totali e parole visibili
  per un compito finito; «Mostra tutto» apre le righe nascoste; misuratore
  presente solo con `meter`.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: show each office task's timeline and the autopilot's ceilings in the Scheda`.

### Task 8: viste salvate della stanza
**Files:** `lib/features/workspace3d/render/room_views.dart` (nuovo),
`lib/features/workspace3d/render/room_camera.dart` (`preset`,
`beyondOrbit`, `toOrbit`), `lib/features/workspace3d/screens/workspace3d_screen.dart`
(volo, tasti, menu «Vista», annunci, etichetta della stanza e suggerimento
in fondo), `lib/features/workspace3d/office/office_voice.dart`,
`lib/features/workspace3d/guide/room_guide.dart` (i tasti),
`test/features/workspace3d/render/room_views_test.dart` (nuovo),
`test/features/workspace3d/room_camera_test.dart`,
`test/features/workspace3d/workspace3d_screen_test.dart`,
`test/features/workspace3d/room_rebuilds_test.dart`,
`test/features/workspace3d/office/office_voice_test.dart`.
- [ ] *Scelte di Claude su delega (2026-11-13):*
  **Ingresso = Home** (`OrbitCamera.home`, un alias: due viste quasi uguali
  confondono). **Dall'alto** = `preset(yaw: 0, pitch: 1.40, distance: 20,
  target: (0, 0, 0), fovY: 0.5)`: quasi ortografica (prospettiva debole),
  fuori dai limiti dell'orbita; il primo gesto della persona riparte da
  `toOrbit()` allo stesso yaw (pitch 0,7, distanza 11, `fovY` di Home: la
  mezza altezza visibile passa da ~4,6 a ~5,3 m, quindi niente salto di zoom,
  solo l'inclinazione). «Isometrica» e «Pianta» della spec diventano questa
  vista sola. **Core** = `OrbitCamera(yaw: 0, pitch: 0.2, distance: 4.5,
  target: kCorePosition)`. **Postazione** = `stationCamera(p)`: target al
  centro dell'ingombro alzato di 0,3 m, distanza 4,5, il primo candidato
  (yaw = `clamp(atan2(p.pos.x, 6), -1, 1)` e poi ±0,25; pitch 0,45 → 0,7 a
  passi di 0,05) il cui segmento occhio→target passa a più di 1,3 m dal
  centro del Core; se nessuno, pitch 0,7. Tasti **1 Ingresso, 2 Dall'alto,
  3 Core, 4 postazione successiva** (in ordine di posto, ricomincia dopo
  l'ultima): le postazioni sono fino a 12, le cifre non bastano, e il menu e
  la voce le raggiungono tutte. In «Dall'alto» lo sprite del Core si ferma a
  96 px, così le postazioni vicine non spariscono sotto.
- [ ] `lerpCamera`: yaw, pitch, distanza, `fovY` lineari e `target.lerp`,
  con il costruttore `preset` (niente clamp a metà strada).
- [ ] Volo: `_flyTo(OrbitCamera to)`; con
  `MediaQuery.disableAnimationsOf(context) || powerSave || tier == RoomTier.essential`
  → `_move(to)` e basta; altrimenti una catena di
  `SchedulerBinding.scheduleFrameCallback` per `kViewFlight` con
  `Curves.easeInOutCubic`, ogni passo con `_move` (navigazione leggera come
  il trascinamento), **mai** `setState`; un contatore `_flight` che ogni
  input di camera della persona (frecce, +/-, Home, trascinamento, rotella,
  «Centra») incrementa, così il volo in corso si ferma. Home e «Centra»
  restano istantanei.
- [ ] Tasti in `_onKey`: `digit1..4` e `numpad1..4`, solo senza
  Ctrl/Alt/Meta/Maiusc, ignorati se il focus è in un campo di testo **o
  dentro la Scheda** (un `FocusNode` attorno ad `AgentCard`: `hasFocus`).
  Menu «Vista» (`workspace3d.views`, come `_QualityMenu`) accanto a
  «Centra»: «Ingresso (1)», «Dall'alto (2)», «Core (3)», divisore, una voce
  per postazione («Postazione di ‹nome›», con il progetto per gli omonimi),
  «Postazione successiva (4)». Ogni vista si annuncia una volta con `_say`:
  «Vista: dall'alto.», «Vista: postazione di Gameplay.», «Nessuna postazione
  nella stanza.» per il 4 a stanza vuota. Etichetta `Semantics` della stanza,
  suggerimento in fondo e guida dicono i tasti.
- [ ] Voce, classe «leggi/apri» (nessun `needsClick`, `blocked: covered`):
  «vista dall alto», «guarda dall alto», «vista ingresso», «torna all
  ingresso», «guarda il core», «vai alla postazione di ‹nome›», «mostrami
  la postazione di ‹nome›»; gli omonimi come oggi (dice i progetti, non
  muove niente); la risposta parlata è `''` e la stanza annuncia. Nessuna
  frase contiene le parole vietate dalla guardia
  (`affida|riprendi|rispondi|riprova|annulla|ferma|approva|conferma`).
- **Test** `room_views_test.dart`: `viewCamera(overhead)`: i quattro angoli
  del pavimento (±4, 0, ±4) proiettati in 1440×900 **e** in 1000×700 stanno
  dentro con almeno 16 px di margine; `pitch < pi / 2`, `beyondOrbit` vero;
  `stationCamera` per ognuno di `officeSeats(12)` e per 200 posizioni a caso
  nella stanza (seme fisso): `beyondOrbit` falso (i gesti non saltano), il
  segmento occhio→target a più di 1,3 m dal Core **oppure** pitch 0,7, e il
  Core davanti al piano vicino (`_coreAt` non nullo: profondità > `near`);
  `lerpCamera(a, b, 0) == a`, `(…, 1) == b`, a 0,5 nessun valore fuori
  dall'intervallo fra a e b. `room_camera_test.dart`: da `overhead`,
  `orbit(0.08, 0)` → `pitch == maxPitch`, `distance == maxDistance`,
  `fovY == home.fovY`, `yaw == 0.08`; `zoom(0.9)` da `overhead` → parte da
  `toOrbit()`. `workspace3d_screen_test.dart`: tasto 2 con
  `disableAnimations` → un `pump()` e la camera è `viewCamera(overhead)`;
  senza, dopo `pump(400 ms)` è lì; freccia a metà volo → dopo altri 400 ms
  la camera **non** è `overhead`; Maiusc+2 e Ctrl+2 → niente; 2 col focus
  nella Scheda → niente; 4 con due postazioni → la prima, 4 di nuovo → la
  seconda, ancora → la prima; Home resta istantaneo dopo un `pump()`
  (il test di oggi, :180-192, invariato); il menu «Vista» elenca le
  postazioni per nome; l'annuncio «Vista: dall'alto.» una volta.
  `room_rebuilds_test.dart`: durante un volo `RoomCounters.screenBuilds == 0`;
  finito il volo, la stanza ferma non si ridipinge (la guardia di :321).
  `office_voice_test.dart`: «vai alla postazione di gameplay» → `showStation`
  con l'id giusto; omonimi → nessuno spostamento e i progetti detti;
  «vista dall'alto» con la stanza coperta → `officeCoveredWords`; le due
  guardie (parole vietate, `needsClick`) verdi.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: add saved views to the 3D room: entrance, overhead, Core and each workstation`.

### Task 9: le foto di questo giro
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`.
- [ ] Nuovo `testWidgets('PNG delle domande, della linea del tempo e delle viste')`,
  solo con `WORKSPACE3D_PNG`, stesso schema di `shot` e stesse misure
  (1440 × 900 salvo dove scritto). Scatti:
  `domande-scheda` (Scheda con due domande, la prima scelta, «Rispondi e
  riprendi» acceso, «Decidi tu», «Lascia stare»);
  `domande-dopo-riavvio` (stesse domande in sola lettura, la riga «non era
  salvata», «Ricomincia»);
  `domande-voce` (opzione scelta a voce, la riga «Per riprendere, clicca…»);
  `linea-del-tempo` (compito ripreso una volta: totali, righe dalla
  `given` alla `ended`, misuratore con «Token: il motore non li riporta»);
  `linea-del-tempo-orologio` (con `clockJumped`);
  `viste-menu` (menu «Vista» aperto con tre postazioni);
  `vista-dall-alto` (ufficio affollato, 6 postazioni, Core ridotto);
  `vista-postazione` (una postazione dietro il Core, Core visibile e non
  davanti alla postazione);
  `vista-dall-alto-1000` (1000 × 700).
- [ ] I test esistenti restano com'erano (i loro nomi di file non cambiano).
- **Test:** senza la variabile il test passa senza fare niente; con la
  variabile i nove file esistono e pesano più di 10 KB.
- **Gate:** i tre comandi, poi
  `WORKSPACE3D_PNG=<cartella> flutter test test/features/workspace3d/workspace3d_png_test.dart`
  e aprire **ogni** PNG nuova (e ricontrollare quelle dell'ufficio: la
  Scheda è cambiata).
- **Commit:** `test: photograph the office's question cards, run timeline and room views`.

## Fuori da questo giro
- O3 («Parla con lui»), O5 (personas come reparti), O8 / R2 (Flutter ≥
  3.47.1): come da richiesta.
- Da «Seguire una run»: «Annulla le modifiche» per ogni run dello storico,
  avanzamento N/M dalle spunte di `plan.md`, righe «attenzione» dal log,
  «Rivedi».
- Da «Navigazione»: la «Pianta» per spostare con precisione (aggancio e
  metri scritti), viste salvate dalla persona con un nome.
- Nati qui e rinviati: domande dell'ufficio a più chat insieme (oggi solo la
  Scheda risponde); tetti dell'autopilota che continuano attraverso le
  riprese (`continuing` in background); i compiti di squadra che chiedono (oggi solo i compiti con
  `agent`, che non vanno mai in squadra).
- **Resta all'utente:** push e merge di `feat/workspace-office`; la prova dal
  vivo su Qwen di un compito dell'ufficio che chiede (usa la GPU):
  `tool/project_agent_drive_test.dart` con un prompt che obbliga a una
  scelta.

## Giro di correzioni dopo la review (2026-11-13)
Le scelte di questo giro, tutte *Scelta di Claude su delega (2026-11-13)*:
- **Un giro ripreso che non arriva al modello torna alla domanda.** Se
  nessun segmento parte (motore giù per tutta l'attesa, o la run che
  fallisce prima di prendere la sua ripresa con l'autopilota spento) il
  compito torna `needsInput` con la stessa domanda, la run in memoria e su
  disco, e un evento `paused` col motivo. Prima finiva `failed` senza run, o
  ripartiva dicendo al modello «ha ripreso senza rispondere». La risposta
  non si porta da sola al giro dopo: la bozza della Scheda (per
  `request.id`) la tiene già scelta, e un clic la rimanda.
- **«Ricomincia» su un compito che aspetta la sua domanda** prima lo lascia
  stare (`letGo`): mai due run della stessa richiesta per lo stesso agente.
- **Un compito risposto e mai partito, al riavvio,** torna ad aspettare la
  domanda (non «interrotto»), così la run su disco resta; la risposta si
  ridà con un clic.
- **«Annulla» su un compito risposto ancora in coda** lascia andare run,
  risposta e file.
- **Linea del tempo:** «in corso» al posto di «al lavoro» nei totali (il
  tratto contiene le attese del motore e della chat, che nessun evento
  registra; un evento per attesa consumerebbe il tetto di 48); la data
  («14 nov 09:05») dove il giorno cambia; «tagliata» solo quando un evento è
  uscito davvero (`TaskEvent.cut`), non a 48 esatti.
- **Misuratore a giro in corso:** conta il segmento annunciato, come la riga
  dell'autopilota sopra; «Tempo» dice quando è stato letto («· alle 14:05»).
- **Scheda:** «Rispondi e riprendi» e «Decidi tu» fuori dallo scorrimento,
  barra di scorrimento sempre in vista; con più domande la voce sceglie
  l'opzione detta nella domanda in vista (anche dove c'è «Altro…»), le altre
  parole vanno in «Altro…»; i tasti 1-4 muovono la vista anche con la
  Scheda aperta (il modulo delle domande ferma le sue cifre); la presenza
  toglie il «⏸» della chat davanti a «Mi fermo a chiederti».

## Review Focus
1. **Riavvio mentre il compito aspetta una risposta** — la domanda resta ma la
  run no (o il contrario), una risposta che riparte da zero fingendo di
  riprendere, o un file della run sospesa più nuovo cancellato: test del
  task 5 (`agent_task_survives_restart_test.dart`: stessa conversazione dopo
  `restore`, file sparito dopo `takeResume`, `notSaved` col file tolto;
  `newerFormat` col file ancora lì dopo `sweep`).
2. **Risposta a una domanda vecchia dopo che il file dell'agente è cambiato**
  — una risposta che riparte col perimetro intero, o che sparisce senza
  traccia, o che si applica a una domanda nuova: test del task 4
  (`AgentWidened`/`AgentUnavailable` → `failed`, `buildRunner(null, null)`
  mai chiamato, `pendingAsk` e `answered` rimasti; `askId` diverso →
  `resume` false) e del task 6 (bozza per `request.id`; «La domanda è
  cambiata»).
3. **I compiti non dell'ufficio cambiano senza volerlo** — un `ask` di
  un'automazione o della chat in background che sospende, o un
  `pendingAsk` nel loro JSON: test del task 4 («decidi tu», `completed`,
  nessuna chiave `pendingAsk`) e del task 3 (f).
4. **Trascrizione non valida dopo la ripresa** — due turni `user` di fila,
  un `write` creduto eseguito, un secondo `ask` che sovrascrive il primo, un
  `done` che chiude una run ferma a chiedere: test (a)-(d) del task 3.
5. **Linea del tempo con l'orologio cambiato o orari mancanti** — durate
  negative, intervalli aperti contati per sempre, compiti vecchi con tempi
  inventati: test (b)-(e) del task 7 e la sequenza esatta degli eventi del
  task 2 (orologio finto, `startedAt`/`createdAt` invariati di significato).
