# Gateway e filtri dei segreti: terzo giro di correzioni (2026-11-24) — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chiudere i due critici, i quattro importanti e i minori della revisione di DEV B+ su
main `2df9f90d`, più `merge-2` della revisione del giro delle chiavi API.

**Architecture:**
- Due filtri con due nomi, in `outgoing_scrub.dart`.
  - `scrubSecretValues` toglie solo i segreti veri. Sono le forme note (token del gateway,
    chiave age, `sk-…`, `AIza…`, PEM e le altre di `vault_privacy.dart`) e i valori del
    `.env` che sembrano chiavi vere. Lo usano:
    - il testo che la persona scrive;
    - le regole;
    - il prompt di sistema, righe `Project:` e `Location:` comprese;
    - il contesto del runner;
    - il prompt messo in coda.
  - `scrubOutgoing` è quello di oggi più le forme note: nasconde i valori del `.env` da 8
    caratteri in su e applica la regola delle righe `NOME=valore`. Lo usano i risultati
    degli strumenti, gli allegati, le risposte MCP e i registri.
- Il client unico dei modelli (`OllamaService`, sotto cui sta anche il ponte cloud) passa ogni
  messaggio da `scrubSecretValues` prima di mandarlo. Così una chiamata nuova non può più
  dimenticare il filtro.
- I lettori dei file del progetto rifiutano ogni percorso fisico dentro `~/.brainiac`.
- Le scritture di contabilità scrivono il file temporaneo con un descrittore solo, senza mai
  riaprirlo per percorso.

**Tech Stack:** Dart/Flutter 3.50, Go 1.27 (`GOTOOLCHAIN=local`). Nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (§6.7 e aggiunta del
2026-11-24).
**Revisioni** (in `.superpowers/review/` del worktree, gli id dei rilievi sono quelli dei file):
- `review-gateway-fixes-2-2df9f90d.txt`;
- `review-env-vault-fixes-7a8aa9c6.txt`, solo `merge-2`.

## Global Constraints

- Nessun token del gateway, token Meta, chiave age, chiave privata PEM o chiave cloud vera
  arriva a un modello, a un client MCP o a un esportatore.
- Il testo scritto dalla persona e il codice incollato arrivano al modello interi, salvo i
  segreti veri.
- Quando un valore del `.env` si nasconde per valore (decisione di DEV B+ del 2026-11-24):
  - nel testo della persona, nel prompt, nelle regole e nel contesto del progetto (righe
    `Project:` e `Location:` comprese), solo se `looksLikeCloudKey(value)` è vero. Il valore
    non deve avere spazi, e deve avere una di queste due forme:
    - prefisso `sk-` o `AIza` e almeno 30 caratteri;
    - almeno 32 caratteri, con almeno una lettera ASCII e una cifra.
  - Nei risultati degli strumenti e negli allegati vale la soglia di oggi: 8 caratteri
    (`CloudKeyScrubber.minValueLength`, che resta). Lì un `cat config.yaml` può mostrare la
    chiave corta di un proxy locale senza una riga `NOME=`.
- Si riusano i segnaposto che esistono già: `[valore nascosto: NOME]`, quello della chiave
  age, quello del gateway e, per le forme note, quello di `vault_privacy.dart`. Ogni forma
  ha una regola sola, mai una copia.
- Il filtro del testo della persona non nasconde mai le stringhe che sembrano solo casuali,
  come gli sha dei commit o gli hash: l'agente ne ha bisogno.
- I test usano HOME temporanee. Mai leggere i file veri sotto `~/.brainiac`.
- `cloud_key_scrubber.dart` lo tocca solo H1 (DEV B+ è avvisato). Non si toccano i file della
  sessione delle chiavi API: `env_vault.dart`, `gh_publisher.dart`, `project_env_store.dart`,
  i pannelli e dialoghi del `.env`, `command_guard.dart`.
- Ramo `fix/gateway-review-3` da `main`. Niente push.
- Commit semantici in inglese, che finiscono con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Gate: `dart format lib test && flutter analyze && flutter test` (con `rc=$?` letto subito,
  mai dopo un `| tail`); per i compiti Go anche `gateway/gate.sh`.

## Review Focus

- **Un compito messo in coda dal riquadro «Agente»** con token del gateway, chiave age e
  chiave cloud: né il pianificatore del team né la run li vedono, anche col ponte cloud.
  Test in H2.
- **`~/.brainiac` spostato e grep su una cartella padre** (`cfg`, `viahome`, la home aperta
  come progetto): nessuna riga del file della chiave age e nessun oracolo. Test in H3.
- **`OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")` nel messaggio** arriva intero. Con
  `OPENAI_API_KEY=lm-studio` nel `.env`, nel prompt la parola «lm-studio» resta nel nome del
  progetto, nel percorso e nelle regole. Nei risultati degli strumenti invece resta nascosta.
  Una chiave vera incollata dalla persona resta nascosta. Test in H1.
- **Un concorrente inotify scambia il file temporaneo di `remember` con un link** a una chiave
  finta: la chiave resta intatta e il salvataggio viene rifiutato. Test in H4.
- **«Imposta come logo principale» con `identity/logo.svg` collegato a un file fuori dal
  progetto**: rifiutato, e il file fuori resta com'è. Test in H4.

---

### Task H1 (Dart): due filtri, il testo della persona arriva intero

Rilievi: `regress-1` e `regress-2` (importanti), e la regola PEM di `links-3`.

**Files:**
- Modify: `lib/features/ai_assistant/services/cloud_key_scrubber.dart`
- Modify: `lib/features/ai_assistant/services/outgoing_scrub.dart`
- Modify: `lib/features/ai_assistant/vault/vault_privacy.dart` (esporta
  `hideKnownSecretForms`)
- Modify: le chiamate a `scrubOutgoing` su testo diretto al modello in
  `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (a `2df9f90d` erano
  le righe 2146, 2664/2669, 4238, 4256/4262/4276) e in
  `lib/features/ai_assistant/services/agentic_runner.dart` (967, 1018).
- Test: `test/features/ai_assistant/outgoing_scrub_test.dart`,
  `test/features/ai_assistant/cloud_key_scrubber_test.dart`, più un test di cablaggio con
  `ChatHarness`.

**Interfaces (Produces):**
- `bool looksLikeCloudKey(String value)` in `cloud_key_scrubber.dart`.
- `CloudKeyScrubber` prende un parametro che sceglie la regola dei valori, per esempio
  `CloudKeyScrubber(root, realKeysOnly: true)`. Senza il parametro resta la soglia di oggi
  (`minValueLength`, 8): risultati degli strumenti e allegati non cambiano.
- `String hideCloudKeyValues(String text, {required String projectPath})` nasconde solo i
  valori del `.env` del progetto che passano `looksLikeCloudKey`. Non applica la regola delle
  righe.
- `String hideKnownSecretForms(String text)` è esportata da `vault_privacy.dart`. Applica le
  forme note (`_knownForms`) e nient'altro, col segnaposto del vault. Anche `scrubSecrets`
  del vault la usa, così la regola resta una sola. Non applica mai la parte «sembra casuale».
- `String scrubSecretValues(String text, {String? projectPath, Iterable<String>? known})` in
  `outgoing_scrub.dart`. Nasconde:
  - i token del gateway, per forma e per valori noti;
  - le chiavi age, col segnaposto di `hideAgeSecretKeys`;
  - le forme di `hideKnownSecretForms`: `sk-…`, `AIza…`, `ghp_…`, JWT, PEM e le altre;
  - con `projectPath`, i valori che nasconde `hideCloudKeyValues`.

  È idempotente.
- `scrubOutgoing` tiene la firma e il comportamento di oggi, e in più applica
  `hideKnownSecretForms`.

- [ ] **Passo 1: test che falliscono**
  - `looksLikeCloudKey`:
    - vero per una chiave finta `sk-ant-…` di 108 caratteri, una `sk-proj-…`, `AIza` più 35
      caratteri, e una stringa casuale di 40 caratteri con cifre;
    - falso per `lm-studio`, `changeme`, `ollama`, `your-openai-key-here`, `sk-xxxx`, e una
      stringa di 40 lettere senza cifre.
  - `scrubSecretValues` lascia intatte queste righe:
    - `OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")`;
    - `os.environ["OPENAI_API_KEY"]`;
    - `ANTHROPIC_API_KEY = ENV.fetch("ANTHROPIC_API_KEY")`;
    - `const k = process.env.OPENAI_API_KEY`;
    - la stessa riga Python indentata;
    - `OPENAI_API_KEY=your-openai-key-here`;
    - `OPENAI_API_KEY=<la tua chiave>`.

    Toglie invece:
    - un token `bpgw_`;
    - una chiave age;
    - un blocco `-----BEGIN OPENSSH PRIVATE KEY-----` … `-----END OPENSSH PRIVATE KEY-----`,
      e la forma `RSA`;
    - una chiave finta `sk-ant-…` che non sta nel `.env`;
    - il valore vero del `.env` del progetto.

    Uno sha di commit di 40 caratteri esadecimali e uno sha256 restano intatti.
  - `.env` con `OPENAI_API_KEY=lm-studio`, progetto nella cartella `lm-studio-app`, regola
    «Il backend locale è lm-studio sulla porta 1234.»:
    - `scrubSecretValues` lascia «lm-studio» nel percorso e nella regola;
    - seconda condizione di DEV B+: `CloudKeyScrubber.scrub` (risultato di uno strumento)
      sull'uscita di `cat config.yaml` con `api_key: lm-studio`, senza nessuna riga `NOME=`,
      la nasconde;
    - `CloudKeyScrubber.scrub` sull'uscita di `cat .env` dà ancora
      `OPENAI_API_KEY=[valore nascosto: OPENAI_API_KEY]`.
  - `scrubOutgoing` nasconde il blocco PEM.
  - Cablaggio con `ChatHarness` (`AiChatController` vero, `appHomeDir` su una HOME
    temporanea), sia in Agente sia in Chat:
    - la riga `os.getenv` arriva intera al motore finto;
    - con lo stesso `.env` `lm-studio`, le righe `Project:` e `Location:` del prompt di
      sistema arrivano intere;
    - prima condizione di DEV B+: una chiave vera incollata dalla persona non arriva. Vale
      per `sk-ant-…` assente dal `.env`, per `AGE-SECRET-KEY-1…` e per `bpgw_…`.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3: implementazione**
  - Le forme note vengono da `vault_privacy.dart` (`hideKnownSecretForms`): una regola sola.
  - Passano a `scrubSecretValues` il testo scritto dalla persona, il prompt di sistema, il
    contesto del progetto (regole, descrizione, memoria, piano), il contesto e la richiesta
    del runner, la nota di ripresa e la messa in coda della chat.
  - Risultati degli strumenti, allegati, MCP, registri delle run, ricerca e `nlm` restano
    su `scrubOutgoing` o su `CloudKeyScrubber`.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(scrub): typed text reaches the model whole; only real secrets are hidden`.

### Task H2 (Dart): l'ultimo filtro nel client dei modelli, la coda e il pianificatore

Rilievi: `scrub-1` (critico); `scrub-2`, `scrub-6`.

**Files:**
- Modify: `lib/core/services/ollama_service.dart`. In `chat` (il corpo con `'messages'`, ~394)
  e in `_postStream` (~595), ogni testo dei messaggi passa da `scrubSecretValues` senza
  progetto: il contenuto e le parti di testo, mai i dati delle immagini. Ogni altro
  `_dio.post` del file che porta messaggi fa lo stesso.
- Modify: ogni altra chiamata a `/v1/chat/completions` in `lib/` che non passa da
  `OllamaService` (cerca la stringa) passa da `scrubSecretValues`.
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart`. `enqueue` salva
  `scrubSecretValues(prompt, projectPath: projectPath)`.
- Modify: `lib/features/ai_assistant/services/team_orchestrator.dart`. Il pianificatore
  (`planner.plan`, ~518) riceve il prompt filtrato col progetto, per i compiti salvati prima di
  questa correzione.
- Modify: `agentic_runner.dart`. Alla ripresa, la conversazione salvata passa da
  `scrubSecretValues` col progetto (~946).
- Test: nuovo `test/core/services/ollama_service_scrub_test.dart`, e nuovo
  `test/features/ai_assistant/queue_scrub_test.dart`.

**Interfaces:** consuma `scrubSecretValues` (H1).

- [ ] **Passo 1: test che falliscono**
  - `OllamaService` con un adattatore Dio che registra il corpo: `chat`, `chatCollected` e lo
    stream mandano un messaggio con un token `bpgw_`, una chiave age e un blocco PEM. Il corpo
    registrato non ne contiene nessuno. Una parte immagine resta identica byte per byte.
  - Col ponte cloud finto (`CloudBridgeAdapter`, trasporto che registra), il corpo tradotto
    per Anthropic non contiene i tre segreti.
  - Come la sonda di `scrub-1`: `backgroundAgentQueueProvider` vero e un `OllamaService` che
    registra. `appHomeDir`, `CloudEngineStore(home)`, il checkpoint e lo store delle run
    sospese stanno in cartelle temporanee; plan mode acceso.

    Si chiama `queue.enqueue` con un prompt di due righe che contiene:
    - una chiave age finta;
    - `newGatewayToken()`;
    - `ANTHROPIC_API_KEY=sk-ant-…`, con lo stesso valore nel `.env`.

    Nessuna chiamata al motore contiene uno dei tre segreti: né quella del pianificatore né
    quella della run. Nemmeno il compito salvato li contiene.
  - `dispatchAutomationToAgent` con lo stesso prompt dà lo stesso risultato.
  - Si riprende una run salvata con un segreto nella conversazione: il segreto non viene
    rimandato.
  - `HistoryExplainer` con un token `bpgw_` in un diff: il motore finto non lo vede.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(scrub): every model request passes one last secret filter; queued prompts are stored scrubbed`.

### Task H3 (Dart): cartelle segrete per percorso fisico; i lettori non escono da `~/.brainiac`

Rilievi: `links-1` (critico), `links-3` (importante); `links-4`, `links-5`, `links-6`,
`regress-3`.

**Files:**
- Modify: `lib/features/ai_assistant/models/execution_policy.dart`. Con `resolveLinks: false`,
  `isEnvVaultPath` (~698) usa `p.absolute(path)` come percorso fisico e lo confronta con la
  cartella fisica di `env_vault`, come fa `isGatewaySecretPath`.
- Modify: `lib/features/ai_assistant/services/project_file_io.dart`. `readProjectFileText` e
  i lettori degli allegati e delle immagini della chat rifiutano ogni percorso il cui
  percorso fisico sta dentro `realpath(~/.brainiac)`, non solo le tre cartelle dei segreti.
- Modify: `lib/core/services/bookkeeping_io.dart` (~58) e `project_agents_service.dart`
  (~129). Il controllo dei segreti viene prima di creare una cartella mancante.
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (~3003). `walkedAs`
  si normalizza, così grep mostra `lib/sub/util.dart` qualunque sia la forma di `path`:
  nullo, `''`, `'.'`, `'./'`, `'lib/'`, o la radice assoluta seguita da una barra.
- Test: i test dei link esistenti (`gateway_context_links_test`, `env_vault_link_paths_test`,
  `bookkeeping_writers_test`) più quelli nuovi qui sotto.

- [ ] **Passo 1: test che falliscono**
  - HOME temporanea con `.brainiac` spostato in `data/brainiac` e ricollegato al suo posto,
    chiave age finta. Si fa grep su:
    - `cfg -> data/brainiac`;
    - `viahome -> ../../.brainiac`;
    - la home aperta come progetto.

    Con i pattern `^AGE-SECRET-KEY-1` e `public key`, nessuna riga del file della chiave
    compare. Due prefissi diversi della chiave danno la stessa risposta, quindi non c'è
    oracolo.
  - Un progetto con `AGENTS.md -> ~/.brainiac/device_link/key.pem` (PEM finto):
    `readProjectFileText` restituisce null, e un allegato dello stesso file è rifiutato.
  - Per ognuno dei sei lettori (regole, descrizione, memoria, piano, skill, craft), un link a
    un file segreto finto senza forma riconoscibile dà un risultato vuoto o nullo. Il test
    deve fallire se il lettore torna a `readAsStringSync` diretto.
  - Lo scrittore di `.brainiac/rules.md` del nuovo progetto (`project_creation_controller.dart`
    ~438) rifiuta quando `.brainiac` è un link alla cartella dei token.
  - Con `.brainiac -> ~/.brainiac/gateway`, `propose_update` e il salvataggio di un
    sottoagente vengono rifiutati, e nella cartella dei token non nasce nessuna cartella.
  - grep con le forme di `path` elencate sopra mostra percorsi che `read_file` apre.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(links): secret folders are matched by physical path; project readers stay out of ~/.brainiac`.

### Task H4 (Dart): scrittura su un descrittore solo; il kit del marchio non segue i link

Rilievi: `merge-2`, `links-2` (importanti); `links-7`, `regress-4`.

**Files:**
- Modify: `lib/core/services/bookkeeping_io.dart`, `_writeBookkeeping` (~75-79). Il
  temporaneo, con un nome casuale imprevedibile (`Random.secure`, come oggi), si apre una
  volta sola con `File.openSync(mode: FileMode.writeOnly)`, che lo crea. Poi si scrive, si
  fa flush e si chiude con lo stesso `RandomAccessFile`, mai riaprendolo per percorso.
  - Prima della rinomina: se il temporaneo non è più un file regolare, si toglie il link e
    si rifiuta.
  - Dopo la rinomina: se la destinazione è un link, si toglie il link e si rifiuta
    (`ProjectFileWriteRefused`), come fa `replaceFileSafely`.
  - Il modo del file sostituito passa al nuovo solo attraverso il descrittore aperto, per
    esempio `chmod` su `/proc/<pid>/fd/<n>`, con `n` trovato leggendo `/proc/self/fd`
    subito dopo l'apertura. Se il descrittore non si trova, resta il modo della umask.
  - **Mai un `chmod` per percorso del temporaneo**: attraverso un link scambiato cambierebbe
    il modo di un altro file.
  - Un gancio di test (`@visibleForTesting`) chiamato dopo la scrittura e prima della
    rinomina permette di scambiare il temporaneo con un link.
- Modify: `lib/core/brand_hub/brand_assets_editor.dart` (62-77). `makePrimary` e `import`
  rifiutano:
  - una destinazione che è un link;
  - una sorgente (la variante, o il file importato dentro il progetto) che è un link;
  - una sottocartella `identity/logos|graphics|fonts` che è un link;
  - una sorgente o una destinazione il cui percorso fisico sta fuori dal progetto. Il file
    che la persona sceglie con «Importa» è l'unica sorgente che può stare fuori.

  Scrivono con `writeBookkeepingBytes` invece di `copySync`.
- Modify: `lib/features/ai_assistant/services/project_identity_store.dart` (~154). Scrive con
  l'helper, senza più `identity.json.tmp` fisso: questo chiude anche il caso del link fisso.
- Modify: il test di guardia degli scrittori, che riconosce anche `copySync` verso
  `.brainiac`.

- [ ] **Passo 1: test che falliscono**
  - Col gancio di test, dopo la scrittura il temporaneo di `ProjectMemoryService.append`
    viene sostituito da un link a una chiave finta (modo 600) in una HOME temporanea. Il
    `memory.md` di partenza ha modo 644.
    - La chiave resta intatta, contenuto e modo.
    - Il salvataggio viene rifiutato.
    - `memory.md` non resta un link.
  - `memory.md` con modo 600, dopo `remember`, ha ancora modo 600.
  - `makePrimary('identity/logos/brand.svg')` con `identity/logo.svg` collegato a un finto
    `~/.bashrc` viene rifiutato, e il finto `.bashrc` resta com'è. Lo stesso vale per
    `import` con `identity/logos` collegato fuori dal progetto.
  - `identity.json.tmp` creato prima come link fisso a un token finto: dopo
    `ProjectIdentityStore.save` il token è intatto.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(bookkeeping): one descriptor per temporary file, mode kept; the brand kit writes through the helper`.

### Task H5 (Go): il secondo filtro copre elenco ed errori; tempo massimo su ogni risposta senza token

Rilievi (minori): `resources-list-and-errors-bypass-both-scrub-layers`,
`write-deadline-only-on-wellformed-health`, `test-gap-resource-read-redaction` e `scrub-8`,
`test-gap-health-deadline-wiring`, `flaky-main-serves-mcp-behind-bearer`; per il Go, la
lettura del token di `old-desktop-extension-fallback-still-serves-secrets` e M-8.

**Files:**
- Modify: `gateway/internal/mcpfront/front.go`. `redact` si applica anche:
  - all'elenco delle risorse copiato dal cuore al Sync (~105-110), sia ai nomi sia alle
    descrizioni;
  - alle istruzioni di initialize;
  - ai messaggi d'errore del cuore.

  `redact` riconosce anche i blocchi di chiave privata PEM.
- Modify: `gateway/cmd/brainiac-gateway/main.go` e `gateway/internal/edge`. Ogni risposta che
  un client senza token può ottenere si scrive con un tempo massimo: 421, 403, 401, 404, 405
  e `/health`.
- Modify: la lettura del token del ponte (`readToken`). Si prende la prima riga, senza spazi
  attorno, e la si rifiuta se dentro ha spazi o NUL. Non si controlla la forma `bpgw_`:
  la stessa regola vale per i token Meta del piano B.
  Così una riga aggiunta in fondo al file non rompe il ponte.
- Modify: `gateway/cmd/brainiac-gateway/main_test.go` (~293), `TestMainServesMCPBehindBearer`.
  Crea una richiesta nuova per ogni `Do`.

- [ ] **Passo 1: test che falliscono**
  - Una risorsa letta con `resources/read` che contiene `bpgw_…` arriva oscurata.
  - Lo stesso per un titolo di risorsa con un token in `resources/list`, per un errore del
    cuore che contiene un token, e per un blocco PEM.
  - Un test che fallisce se `main.go` non avvolge `/health` e le risposte d'errore con il
    tempo massimo.
  - `readToken`:
    - un file `token\n- [data] fatto` dà il token;
    - un file con `bpgw_ab cd` o con un NUL viene rifiutato.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS. `gateway/gate.sh` verde; gate Flutter verdi se hai toccato Dart.
- [ ] **Passo 5:** commit `fix(gateway): redact the resource list, instructions and errors; deadline on every token-less answer`.

### Task H7 (Dart + Go): la regola PEM regge spazi, rientri e chiavi su una riga, in tempo lineare

Aggiunta al piano (ruling R3-13, dopo la revisione di H5). Rilievi della re-revisione di H5:
- (A) uno spazio in fondo a una riga base64 ferma il riconoscimento, in Go e in Dart: restano visibili 25
  righe su 26 di una chiave PKCS#8. Una chiave rientrata (YAML, tabulazioni) o scritta su una riga sola
  non viene riconosciuta affatto. La coda di una chiave contiene p, q e d: è quasi la chiave intera.
- (B) la regola PEM di Dart (H1) è quadratica su una catena di intestazioni: 32 KiB in 317 ms, circa 5
  minuti per 1 MiB. Gira in `hideKnownSecretForms` e in `scrubSecrets`, cioè su ogni testo in uscita.

**Files:**
- Modify: `lib/features/ai_assistant/vault/vault_privacy.dart`. La voce PEM di `_knownForms` diventa uno
  scanner scritto a mano, lineare; resta una regola sola per il vault e per i due filtri.
- Modify: `gateway/internal/mcpfront/front.go` (lo scanner PEM di H5).
- Create: `gateway/contract/pem_cases.json`: i casi condivisi, letti da un test Dart e da un test Go, così
  i due strati non possono divergere.
- Test: un test Dart sotto `test/features/ai_assistant/vault/` e uno Go in `front_test.go` che leggono
  la fixture; più i test di tempo.

**Interfaces:** nessuna firma pubblica cambia (`hideKnownSecretForms`, `scrubSecrets`, `redact`).

Regola, uguale nei due linguaggi:
- Separatori di riga: a capo veri (`\n`, `\r\n`) o scritti (`\\n`, `\\r\\n`). Ogni riga può avere spazi e
  tabulazioni all'inizio e alla fine.
- Intestazione: `-----BEGIN <etichetta>-----` con `PRIVATE KEY` nell'etichetta. PUBLIC KEY e
  CERTIFICATE non si toccano.
- **Blocco completo:** se la `-----END <stessa etichetta>-----` arriva prima della BEGIN successiva ed
  entro 64 KiB, e fra le due c'è solo materiale di chiave, si nasconde tutto da BEGIN a END con un
  segnaposto. Materiale di chiave vuol dire: caratteri base64, spazi, tabulazioni, separatori e righe
  di intestazione RFC 1421. Così si coprono i casi rientrati, con spazi in fondo e su una riga sola. I
  letterali `HEADER = "-----BEGIN PRIVATE KEY-----"` / `FOOTER = "-----END PRIVATE KEY-----"` restano,
  perché fra i due c'è codice.
- **Chiave troncata**, senza END valida: valgono l'intestazione più le righe base64 che seguono (spazi
  ammessi attorno, almeno 12 caratteri per riga, intestazioni RFC 1421 al massimo 8 × 256 byte, niente
  `-----` dentro un valore), come oggi.
- **Tempo lineare:** la ricerca della END per una BEGIN si ferma alla BEGIN successiva, quindi gli
  intervalli non si sovrappongono.

- [ ] **Passo 1: test che falliscono** (gli stessi casi da `pem_cases.json`, in Dart e in Go)
  - Nascosti per intero, col testo dopo intatto:
    - una chiave PKCS#8 di 26 righe con uno spazio in fondo alla prima riga;
    - spazi in fondo a ogni riga;
    - due spazi di a capo Markdown;
    - CRLF più tabulazione;
    - una chiave rientrata come in YAML (4 spazi);
    - una chiave rientrata con tabulazioni;
    - una chiave su una riga sola separata da spazi;
    - la chiave JSON con `\n` scritti.
  - Tenuti:
    - i letterali HEADER/FOOTER;
    - una chiave pubblica;
    - un certificato;
    - una frase che cita l'intestazione;
    - la regola con l'intestazione citata e la riga dopo.
  - Nessuna riga della chiave resta visibile: nessuna sottostringa base64 di 20 o più caratteri della
    chiave appare nell'uscita.
  - Tempo: 1 MiB di catena di intestazioni, 1 MiB di BEGIN senza END, 1 MiB di END sparse e 1 MiB di
    base64 senza intestazione, ciascuno sotto 1 s in Dart e sotto 1 s in Go con `-race`. Lascia un
    margine ampio, mai a filo.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione nei due linguaggi.
- [ ] **Passo 4:** PASS. Gate verdi: Flutter (format, analyze, test) e `gateway/gate.sh`.
- [ ] **Passo 5:** commit `fix(scrub): one linear PEM rule in Dart and Go that survives spaces, indentation and one-line keys`.

### Task H6 (Dart): titoli, ricerca, vault, timbro del binario, test dei cinque strati, documenti

Rilievi (minori): `scrub-3`, `scrub-4`, `scrub-5`, `scrub-7`, `mcp-binary-stamp-not-bound-to-binary`,
`regress-6`, `test-gap-mcp-version-flag`, `regress-5`; per il Dart,
`old-desktop-extension-fallback-still-serves-secrets`.

**Files:**
- Modify: `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart` (~628). Il `name` delle
  risorse delle chat (`'Chat: ${s.title}'`) passa da `scrubOutgoing`.
- Modify: `lib/features/ai_assistant/research/research_pipeline.dart` (~365, ~383). La query
  di riserva passa da `scrubSecretValues` col progetto prima della ricerca web.
- Modify: `lib/features/ai_assistant/vault/` (l'export Obsidian, `vault_run_note.dart` ~285 e
  ogni scrittura di testo). Passa anche da `scrubOutgoing`, oltre a `vault_privacy.scrubSecrets`.
- Modify: `lib/features/connections/mcp_binary_stamp.dart`.
  - `mcpBinaryIsCurrent` chiede al binario `--version` (che risponde `brainiac-mcp scrub=N`)
    con un tempo massimo di 2 s e confronta `N` con `kMcpScrubLevel`. Il file accanto non
    decide più niente.
  - Un binario che la pagina dice vecchio non va nel `--fallback` di Claude Code né nei
    comandi di Codex e Cursor: la pagina chiede prima di ricostruirlo.
  - `docs/mcp-server.md` e il commento di `tool/brainiac_mcp_server.dart` mostrano il comando
    giusto.
- Modify: la lettura Dart dei file dei token (`readGatewayTokenFile`). Prende la prima riga,
  con la stessa regola del Go in H5. Così `_revokeLegacyClients` non revoca un client valido
  quando una riga è stata aggiunta in fondo al file.
- Modify: documenti.
  - `.claude/CLAUDE.md`, sezione Gateway, frase «Ogni testo che esce dal cuore…»: descrive i
    due filtri e l'ultimo filtro in `OllamaService`.
  - Lo spec del gateway (§6.7) dice lo stesso.
  - «Limiti noti» dice che una scrittura rifiutata per un link vale anche per i link che
    restano dentro il progetto (`regress-5`).
  - Dice che un'estensione di Claude Desktop 1.0–1.2 rimasta installata usa il suo vecchio
    `brainiac-mcp`, che l'app non può correggere: va reinstallata la 1.3.0.
- Test: per `scrub-7`, un test per ognuno dei cinque strati di G5 (`authoredContextFor`, il
  prompt di sistema della chat, la messa in coda, il registro delle run, le risposte MCP).
  Ognuno deve fallire se si toglie il suo filtro.

- [ ] **Passo 1: test che falliscono**
  - `resources/list` con una chat il cui titolo contiene un token: il titolo arriva oscurato.
  - La query web di riserva con una chiave age nel fuoco della ricerca: il segreto non arriva
    al finto `WebSearch`.
  - Una nota di run esportata con un token `bpgw_`: oscurato nel file del vault.
  - Il timbro del binario:
    - un `brainiac-mcp` finto (script) che risponde `brainiac-mcp scrub=<livello attuale>` è
      corrente anche senza il file accanto;
    - uno che non conosce `--version` è vecchio, anche se il file accanto dice il contrario;
    - un test fissa la risposta di `tool/brainiac_mcp_server.dart --version`.
  - `readGatewayTokenFile` con una riga aggiunta in fondo dà il token. La migrazione
    all'avvio non revoca il client.
  - I cinque test di `scrub-7`.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(scrub): resource titles, research fallback and vault export filtered; mcp binary judged by its own --version`.
