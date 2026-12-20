# Lettura del browser fuori dall'isolate dell'interfaccia — piano di implementazione

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `read`, `tabs` e la lettura dell'esito delle scritture su Chrome DevTools fanno il
lavoro che cresce con la pagina in un isolate a parte, con un tetto di 10 s di lavoro.
Oltre il tetto, o con un errore, la risposta è «la pagina è troppo pesante da leggere» e
la mappa degli elementi si dimentica.

**Architecture:** `McpClient.callToolRaw` dà la riga JSON-RPC della risposta; oltre 1 MB
non la decodifica, e l'id lo legge dalla cornice. Un runner generico in Dart puro
(`lib/core/browser/browser_job.dart`) avvia un isolate per lavoro. Il runner porta le
domande del lavoro all'isolate dell'interfaccia (i verdetti dei campi segreti chiedono
il motore), conta il tempo di lavoro e uccide l'isolate al tetto. I lavori del browser
(`lib/features/ai_assistant/services/browser_jobs.dart`, Dart puro) fanno gli stessi
passi di oggi e danno fatti, non testo con la cornice. `browser_tool.dart` chiama il
motore in grezzo, passa la risposta al lavoro e scrive i messaggi. La sessione tiene un
lavoro alla volta e un numero di lettura.

**Tech Stack:** Dart 3.14 / Flutter 3.50, `dart:isolate`, `flutter_test`. Nessun
pacchetto nuovo.

**Spec:** `docs/superpowers/specs/2026-11-23-browser-lettura-isolate-design.md`
(approvata da DEV B+ il 2026-11-23, con le aggiunte del §11).

Base: `claude/browser-hardening` f3564237.

## Global Constraints

- Le regole non cambiano: stessi output, stessa mappa, stessi segreti coperti (spec §2–3).
- I file dei lavori e del runner sono Dart puro: niente `package:flutter`, niente
  `dart:ui`.
- Tetto `kBrowserJobCap` = 10 s di lavoro, in una costante col motivo accanto (spec
  §7.4, §10). L'attesa del motore durante una domanda non conta (decisione del piano).
- Soglia della riga grezza `kMcpRawLineBytes` = 1 MB (spec §7.1, §9).
- Errore uguale a troppo pesante: mai il testo grezzo del motore (spec §4, §11.4).
- Un lavoro per sessione alla volta; un risultato vecchio non scrive mai la mappa (spec
  §11.3).
- Messaggi per il modello in italiano, con la cornice di sempre (`framedError`).
- Non toccare `lib/core/services/device_link/**`, `lib/features/devices/**`,
  `lib/features/phone/**`, `lib/features/automation/**`.
- Test prima, un commit per tema. Gate: `dart format lib test && flutter analyze &&
  flutter test`, poi la suite dal vivo headless con una home temporanea. Niente push.

## Review Focus

1. Una risposta grezza oltre 1 MB che è un errore JSON-RPC, nei due ordini (`{"jsonrpc",
   "id","error"…}` e `{"error":…,"jsonrpc","id"}`): si decodifica e dà `McpException`
   come oggi, mai una riga passata al lavoro (test in Task 1).
2. Un lavoro annullato mentre aspetta la risposta del motore: la risposta arriva dopo e
   non scrive niente, e il lavoro dopo parte lo stesso (test in Task 2 e Task 4).
3. Un lavoro che finisce dopo `forgetElements` (un clic nel frattempo) o dopo una lettura
   più nuova: non scrive la mappa, e il modello non vede ref che la mappa non ha (test in
   Task 4).
4. Un isolate che muore senza messaggio (ucciso da fuori, un errore non catturato): il
   lavoro finisce come fallito, nessuna attesa senza fine (test in Task 2).
5. Una domanda lenta non fa scattare il tetto: 250 ms di lavoro, una risposta che arriva
   dopo 600 ms, 100 ms di lavoro, con un tetto di 400 ms, finisce bene (test in Task 2).

---

### Task 1: `McpClient.callToolRaw` e `mcpToolResult`

**Files:**
- Modify: `lib/features/ai_assistant/mcp/mcp_client.dart`
- Test: `test/features/ai_assistant/mcp_client_test.dart`

**Interfaces:**
- Produces:
  - `const kMcpRawLineBytes = 1 << 20;`
  - `({String text, bool isError, Map<String, dynamic>? structured}) mcpToolResult(Map<String, dynamic> result)`:
    la regola di oggi di `callToolData` (`_flattenContent`, `isError`,
    `structuredContent`), usata da `callToolData` e dai lavori.
  - `Future<String> McpClient.callToolRaw(String name, Map<String, dynamic> arguments)`:
    la riga intera di una risposta `result`. Errore JSON-RPC: `McpException` come
    `callToolData`. Risposta oltre il limite del trasporto e tempo scaduto: come oggi.

- [ ] **Step 1: test che falliscono.** Con il `_FakeTransport` del file:
  - riga di 2 MB nell'ordine TypeScript (`{"result":{…},"jsonrpc":"2.0","id":N}`) con nel
    mezzo un pezzo che non è JSON valido: `callToolRaw` dà la riga così com'è (prova che
    non si decodifica);
  - lo stesso con l'ordine `{"jsonrpc":"2.0","id":N,"result":…}`;
  - riga di 2 MB `error` nei due ordini: `throwsA(isA<McpException>())`;
  - riga piccola: `callToolRaw` dà la riga, `callToolData` sulla stessa forma dà testo e
    dati come oggi;
  - riga di 2 MB senza cornice leggibile (spazi in testa oltre i 64 byte): si decodifica,
    e la richiesta grezza riceve la riga;
  - `callToolData` con una riga di 2 MB: decodificata come oggi.
- [ ] **Step 2:** `flutter test test/features/ai_assistant/mcp_client_test.dart`. Atteso:
  errore di compilazione su `callToolRaw` e `mcpToolResult`.
- [ ] **Step 3:** implementazione. Le richieste grezze in un insieme di id. In `_onLine`:
  se la riga supera `kMcpRawLineBytes` e ci sono richieste grezze, testa e coda (64
  caratteri) dicono id e `result`/`error` con le regex di `_droppedLine`. Per un `result`
  di una richiesta grezza la riga va al completer senza `jsonDecode`. Il resto si
  decodifica come oggi; se l'id è di una richiesta grezza, il completer riceve la riga.
- [ ] **Step 4:** stesso comando, atteso: tutto verde.
- [ ] **Step 5:** commit `feat(mcp): raw tool replies, undecoded above 1 MB`.

### Task 2: il runner dei lavori

**Files:**
- Create: `lib/core/browser/browser_job.dart`
- Test: `test/core/browser/browser_job_test.dart`

**Interfaces:**
- Produces:
  - `typedef BrowserJobAsk = Future<Object?> Function(Object? question);`
  - `typedef BrowserJobBody<I, R> = Future<R> Function(I input, BrowserJobAsk ask);`
    Il corpo è una funzione top-level o statica (va all'isolate).
  - `sealed class BrowserJobEnd<R>`: `BrowserJobDone<R>(R value, Duration work)`,
    `BrowserJobOverCap<R>`, `BrowserJobFailed<R>`, `BrowserJobCancelled<R>`.
  - `class BrowserJobRun<R> { Future<BrowserJobEnd<R>> get end; void cancel(); }`
  - `abstract interface class BrowserJobs { BrowserJobRun<R> start<I, R>(BrowserJobBody<I, R> body, I input, {Future<Object?> Function(Object? question)? answer}); }`
  - `const kBrowserJobCap = Duration(seconds: 10);`, col motivo nel doc.
  - `class IsolateBrowserJobs implements BrowserJobs { const IsolateBrowserJobs({Duration cap = kBrowserJobCap}); }`
  - `class InlineBrowserJobs implements BrowserJobs { const InlineBrowserJobs(); }`:
    stesso corpo in linea, senza tetto; un'eccezione è `BrowserJobFailed`.

- [ ] **Step 1: test che falliscono**, ognuno sui due runner dove ha senso:
  - un corpo che risponde: `BrowserJobDone` col valore;
  - una domanda e la sua risposta: il valore usa la risposta;
  - un corpo che lancia: `BrowserJobFailed`;
  - un ciclo stretto con tetto 300 ms: `BrowserJobOverCap` entro 2 s;
  - `^(a+)+$` su 40 «a» e una «b», tetto 300 ms: `BrowserJobOverCap` entro 2 s;
  - Review Focus 5: tetto 400 ms, 250 ms di lavoro, una risposta dopo 600 ms, 100 ms di
    lavoro: `BrowserJobDone`;
  - `cancel()` durante una domanda: `BrowserJobCancelled`; la risposta che arriva dopo
    non dà errori, e un lavoro nuovo dopo finisce bene;
  - Review Focus 4: un corpo che uccide il proprio isolate: `BrowserJobFailed`.
- [ ] **Step 2:** `flutter test test/core/browser/browser_job_test.dart`. Atteso: errore
  di compilazione.
- [ ] **Step 3:** implementazione. Una sola `ReceivePort` riceve il saluto
  dell'isolate (la sua porta delle risposte), le domande, il risultato
  (`Isolate.exit`, senza copia), gli errori (`onError`) e l'uscita (`onExit`). Il
  tempo di lavoro va con uno `Stopwatch`, fermo durante una domanda; un `Timer` sul
  resto del tetto uccide con `kill(priority: Isolate.immediate)`. Un'uscita prima del
  risultato, un errore o un messaggio che non si capisce danno `BrowserJobFailed`.
- [ ] **Step 4:** stesso comando, atteso: tutto verde.
- [ ] **Step 5:** commit `feat(browser): off-UI jobs with a work cap`.

### Task 3: i lavori del browser

**Files:**
- Create: `lib/features/ai_assistant/services/browser_jobs.dart`
- Test: `test/features/ai_assistant/browser_jobs_test.dart`

**Interfaces:**
- Consumes: `mcpToolResult` (Task 1), `BrowserJobAsk` (Task 2).
- Produces:
  - `sealed class BrowserReply`: `RawBrowserReply(String line)`,
    `DecodedBrowserReply(String text, bool isError, Map<String, dynamic>? data)`;
    `({String text, bool isError, Map<String, dynamic>? data}) openBrowserReply(BrowserReply reply)`.
  - Lettura: `ReadJobInput(BrowserReply reply, String backend, int room, bool secretCheck)`;
    domande `PlaywrightVerdictsAsk(List<String> refs)` e
    `DevtoolsVerdictsAsk(List<List<String>> groups)`, risposta
    `({Map<String, bool>? verdicts, bool dialog})`; esiti `ReadEngineError(bool dialog, String masked)`,
    `ReadDialogOpen()`, `ReadPage(String body, Map<String, BrowserElement> elements, String url)`;
    `Future<ReadJobResult> readJob(ReadJobInput input, BrowserJobAsk ask)`.
  - Schede: `TabsJobInput(BrowserReply reply, String backend, String? nonce, int maxChars)`;
    esiti `TabsEngineError(bool dialog, String masked)`, `TabsList(String text)`;
    `Future<TabsJobResult> tabsJob(TabsJobInput input, BrowserJobAsk ask)`.
  - Chrome DevTools: `FactsJobInput(BrowserReply reply, {String? markKey, String? fieldRef})`;
    `Future<BrowserFacts> devtoolsFactsJob(FactsJobInput input, BrowserJobAsk ask)` con
    `BrowserFacts(bool isError, bool dialog, Set<String> marks, String? url, String? fieldValue, bool fieldFound)`.
  - `const kBrowserJobMaxNodes`: il valore viene dalla misura dello Step 4, col motivo.

- [ ] **Step 1: test che falliscono.**
  - Parità: per ogni lettura sintetica già nei test (Playwright testo, DevTools albero e
    testo, con password, con dialogo, con errore del motore) `readJob` con
    `InlineBrowserJobs` dà gli stessi fatti della pipeline di oggi (`_read` dei test di
    `browser_tool_test.dart` presi come atteso), e con `IsolateBrowserJobs` gli stessi
    di `InlineBrowserJobs`.
  - La domanda dei verdetti: Playwright chiede i soli campi di `kSecretFieldRoles`, e
    con risposta `dialog: true` l'esito è `ReadDialogOpen`; Chrome DevTools raggruppa
    per riquadro dello stesso host, come `_devtoolsSecretVerdicts`.
  - Una lettura senza campi non fa domande.
  - Oltre `kBrowserJobMaxNodes` nodi: il lavoro lancia.
  - `devtoolsFactsJob`: dialogo, segni nel testo e nell'albero, indirizzo, valore del
    campo, come `_writeMark`, `_dialogShown` e `_fieldHolds` di oggi.
- [ ] **Step 2:** `flutter test test/features/ai_assistant/browser_jobs_test.dart`.
  Atteso: errore di compilazione.
- [ ] **Step 3:** implementazione: i passi di `_read`, della lista delle schede e delle
  letture dell'esito, spostati senza cambiarli, con i fatti al posto dei testi con la
  cornice.
- [ ] **Step 4: memoria (spec §11.2).** Un test, fuori dal gate (`perf`), passa a
  `readJob` 32 MB di lettura sintetica e misura `ProcessInfo.maxRss` prima e dopo.
  Il tetto dei nodi si sceglie sopra la pagina più grande che si legge oggi (60.000
  voci con link) e sotto un picco che l'app regge. Picco atteso e misurato vanno nella
  §13.
- [ ] **Step 5:** stesso comando dello Step 2, atteso: tutto verde.
- [ ] **Step 6:** commit `feat(browser): read, tabs and write-outcome jobs, pure Dart`.

### Task 4: lo strumento usa i lavori

**Files:**
- Modify: `lib/features/ai_assistant/services/browser_tool.dart` (`BrowserSession`,
  `_McpBrowserBackend`, `callDevtoolsData`, `_read`, schede, `_writeMark`,
  `_consoleMark`, `_dialogShown`, `_dialogBeforeLeaving`, `_fieldHolds`)
- Test: `test/features/ai_assistant/browser_tool_test.dart`

**Interfaces:**
- Consumes: Task 1–3.
- Produces:
  - `abstract interface class RawBrowserCalls { Future<String> callRaw(String tool, Map<String, dynamic> arguments); }`,
    implementata da `_McpBrowserBackend`;
  - `Future<BrowserReply> browserCallRaw(BrowserBackend backend, String tool, Map<String, dynamic> args)`:
    grezza se il motore lo sa fare, altrimenti `callWithData` (i finti dei test);
    su Chrome DevTools col `pageId` della scheda selezionata, come `callDevtoolsData`;
  - `BrowserSession({…, BrowserJobs? jobs})`, default `IsolateBrowserJobs()`;
    `@visibleForTesting static BrowserJobs defaultJobs`;
  - testi `kBrowserTooHeavy` e `kBrowserTooHeavyCap`.

- [ ] **Step 1: test che falliscono.**
  - Chrome DevTools con un albero strutturato che non si interpreta
    (`{'snapshot': {'children': 'x'}}`): oggi esce il testo del motore con la cornice;
    atteso «troppo pesante», nessuna mappa, e nessuna riga del testo del motore.
  - Un runner finto che dà `BrowserJobFailed`, poi `BrowserJobOverCap`: read e tabs
    rispondono «troppo pesante», la mappa si dimentica; una scrittura con invio su
    Chrome DevTools dice che l'invio può essere partito.
  - Spec §11.3: con un runner finto a mano, una lettura lenta e una veloce che si
    sorpassano: la mappa è della più nuova, la vecchia risponde «sostituita» senza
    righe né ref; un lavoro che finisce dopo `forgetElements` non scrive la mappa.
  - Con `IsolateBrowserJobs`, una lettura nuova annulla quella che gira.
- [ ] **Step 2:** `flutter test test/features/ai_assistant/browser_tool_test.dart`.
  Atteso: i test nuovi rossi per la ragione detta.
- [ ] **Step 3:** cablaggio. `_read` prende il numero di lettura, chiama il motore in
  grezzo, avvia `readJob` e risponde alle domande con `_passwordVerdicts` e
  `_devtoolsSecretVerdicts` (che prendono i ref, non i nodi). Scrive la mappa solo se
  il numero è ancora l'ultimo. Le schede usano `tabsJob`. `_writeMark`, `_consoleMark`,
  `_dialogShown`, `_dialogBeforeLeaving` e `_fieldHolds` usano `devtoolsFactsJob`. Un
  lavoro fallito dà `unknown` dove oggi un errore dà `unknown`.
- [ ] **Step 4:** stesso comando, atteso: verde. Poi i tre file del browser
  (`browser_tool_test`, `browser_interaction_test`, `agentic_runner_test`) anche con
  `BROWSER_JOBS=inline` (spec §8: la suite passa nei due modi).
- [ ] **Step 5:** commit `feat(browser): read, tabs and write outcomes run off the UI isolate`.

### Task 5: misure dal vivo e documenti

**Files:**
- Modify: `test/live/browser_live_check_test.dart`,
  `docs/superpowers/specs/2026-11-21-browser-lettura-compatta-design.md` (§13),
  `docs/superpowers/specs/2026-11-23-browser-lettura-isolate-design.md` (stato)

- [ ] **Step 1: test dal vivo che falliscono sulla testa di prima** (si scrivono e si
  provano rossi prima del Task 4, sui due motori):
  - read sulla pagina di BIG-SNAPSHOT (2.500 blocchi × 200 paragrafi, sotto 32 MB):
    la pausa più lunga dell'isolate dell'interfaccia, misurata con un timer ogni 5 ms,
    resta sotto 100 ms;
  - tabs con le schede di TABS-MASK: lo stesso.
- [ ] **Step 2: latenza (spec §8, §11.5).** Su una pagina piccola, 20 letture in linea e
  20 nell'isolate, alternate, sui due motori: media e P95. Se l'isolate costa più di
  10 ms in media, si passa alla strada B (spec §6) e si scrive qui come.
- [ ] **Step 3: margine del tetto (spec §10).** Il P95 del tempo di lavoro
  (`BrowserJobDone.work`) delle letture della suite dal vivo e delle letture salvate
  (`browser-reads-2026-11-21`, fuori dal repo) va nella §13.
- [ ] **Step 4:** §13 della spec madre: il lotto, le misure, cosa resta sull'isolate
  dell'interfaccia (il trasporto, le risposte delle azioni, `list_pages`).
- [ ] **Step 5:** gate completi e suite dal vivo; commit `docs(browser): off-UI reads,
  measures and limits`.
