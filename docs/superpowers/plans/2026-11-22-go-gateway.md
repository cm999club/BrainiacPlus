# Gateway Go, parte A: fondamenta, spike, scheletro, MCP e ponte — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** un processo Go figlio dell'app, `brainiac-gateway`, su `127.0.0.1:9466`, che dà a
Claude Code (HTTP) e a Claude Desktop (ponte stdio con riserva) gli strumenti MCP di
BrainiacPlus calcolati dall'app viva, byte per byte uguali a quelli di `brainiac-mcp`.

**Architecture:** il gateway parla con il cuore Dart in JSON-RPC 2.0 sullo stdin/stdout
del processo figlio. Il cuore fa girare `BrainiacMcpServer` in memoria e risponde a
`mcp.tools.*` e `mcp.resources.*`; il gateway registra quegli strumenti nell'SDK MCP
ufficiale e li serve via Streamable HTTP con un token per client. La parte B
(`2026-11-22-go-gateway-social.md`) aggiunge il social sopra questo scheletro.

**Tech Stack:** Go 1.27.4, `github.com/modelcontextprotocol/go-sdk` v1.7.0; Flutter 3.50 /
Dart 3.14, Riverpod, `dart_mcp` 0.5.2 (già nel pubspec), CMake del runner Linux.

**Spec:** `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (decisioni D1, D2,
T1–T5). Ricerca: `docs/superpowers/specs/2026-11-22-go-integration-research.md`.

## Global Constraints

- Il gateway ascolta solo su `127.0.0.1`; un indirizzo diverso lo fa uscire con errore.
- Porta fissa **9466**; occupata = uscita con codice 4 (`portBusy`), mai un'altra porta.
- Go **1.27** (`go 1.27` nel `go.mod`); `GOTOOLCHAIN=local` in ogni script, gate e CMake.
- Gate Flutter: `dart format lib test && flutter analyze && flutter test`.
- Gate Go, da `gateway/`: `gateway/gate.sh` = `gofmt -l .` vuoto, `go vet ./...`,
  `go test -race ./...`, `go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...`.
- Token dei client: `bpgw_` + 32 byte casuali in base64url senza `=`; il cuore salva solo
  lo SHA-256 esadecimale; eccezione: `~/.brainiac/gateway/desktop.token` (cartella 0700,
  file 0600).
- Niente FFI, niente Go dentro il processo dell'app.
- `lib/main.dart` e `go_backend/.env` non si toccano.
- Widget da `package:material_ui/material_ui.dart`, mai `package:flutter/material.dart`;
  `GlassCard`/`AppIcons`; testi dell'interfaccia in italiano; niente `print`/`debugPrint`.
- Dipendenze Go: senza chiedere solo `golang.org/x/*` e l'SDK MCP ufficiale con le sue
  dipendenze (go-cmp, jsonschema-go, segmentio/encoding, uritemplate, golang-jwt);
  ogni altra si chiede. Una dipendenza per commit, con perché e licenza.
- Commit semantici in inglese; ramo `feat/go-gateway` da `main`; niente push.
- Prima di una build da installare: alza il numero di build (`version: X.Y.Z+N` nel
  pubspec e `kAppBuildNumberFallback` in `lib/core/config/app_version.dart`), commit
  `chore: bump build number to X.Y.Z+N` (regola dell'utente del 2026-11-22).
- Lo spike vive su `spike/go-gateway` e non si unisce mai.

## Review Focus

- **Messaggi grandi sul canale interno:** `read_chat` di una chat lunga o `code_map` da
  120.000 caratteri superano i 64 KiB di un `bufio.Scanner`. Atteso: passano fino a
  16 MiB. Test in Task 7 (`TestConnCarriesFiveMiBMessage`) e Task 8
  (`carries a 5 MiB message`).
- **Testo con NUL, emoji, a capo e caratteri di controllo** nelle chat (il menu delle
  sessioni ha già avuto NUL): atteso identico byte per byte dopo il giro Dart → Go → HTTP.
  Test in Task 15 e Task 16 (`TestParityKeepsControlCharacters`).
- **Gateway riavviato con Claude Code ancora collegato:** la sessione vecchia non esiste
  più. Atteso: 404 sulla sessione vecchia, un `initialize` nuovo funziona. Test in
  Task 16 (`TestRestartedGatewayRejectsOldSessionAndAcceptsNew`).
- **Porta 9466 occupata da un gateway orfano** di un'app caduta: atteso un messaggio
  chiaro e, se `/health` dice che è un gateway nostro, l'offerta «Chiudi il vecchio
  gateway». Test in Task 11 (`closeOrphanGateway only kills our binary`) e Task 14
  (`state lines`).
- **Due client che chiamano insieme:** atteso nessuna risposta scambiata fra richieste.
  Test in Task 7 (`TestConcurrentCallsKeepTheirIDs`) e Task 16
  (`TestTwoClientsCallInParallel`).

---

## Tappa 0 — Fondamenta

### Task 1: Via il codice Dart morto del vecchio backend

Decisione T5 dell'utente. Nessun codice vivo lo importa (verificato con graphify e grep il
2026-11-22).

**Files:**
- Delete: `lib/core/network/api_client.dart`, `lib/features/settings/controllers/auth_service.dart`,
  `lib/features/automation/screens/facebook_automation_test_screen.dart`,
  `lib/features/automation/services/facebook_automation_simulator.dart`
- Modify: `lib/routes/app_routes.dart` (import alla riga 23, costante `facebookAutomationTest`
  alle righe 134–135, voce della mappa alla riga 252)
- Modify: `test/features/automation/automation_guards_test.dart` (la voce della schermata
  in `_legacy`)
- Create: `test/core/no_legacy_backend_test.dart`
- Modify: `.claude/CLAUDE.md`, sezione «Debito noto» (le righe su `api_client.dart`,
  `auth_service.dart` e sui file morti dell'area automazioni)

**Interfaces:** nessuna nuova.

- [ ] **Step 1: Scrivi la guardia che fallisce**

```dart
test('no Dart code talks to the old Go backend on :8080', () {
  final hits = <String>[];
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    final s = f.readAsStringSync();
    if (s.contains("'http://localhost:8080'") ||
        s.contains('/api/facebook/')) {
      hits.add(f.path);
    }
  }
  expect(hits, isEmpty);
});
```

- [ ] **Step 2:** `flutter test test/core/no_legacy_backend_test.dart` → FAIL, elenca i 3
  file con `localhost:8080`/`/api/facebook/`.
- [ ] **Step 3:** cancella i 4 file, togli rotta e import da `app_routes.dart`, togli la
  voce da `_legacy`, aggiorna «Debito noto».
- [ ] **Step 4:** `flutter test test/core/no_legacy_backend_test.dart test/features/automation/automation_guards_test.dart`
  → PASS; `flutter analyze` → «No issues found!».
- [ ] **Step 5: Commit** — `chore: remove the dead Dart client of the old Go backend`
  (nel corpo: decisione T5 del 2026-11-22).

### Task 2: `go_backend/` diventa `gateway/`

**Files:**
- Tag: `archive/go-backend` sul commit prima della rimozione.
- Move (`git mv`): `go_backend/services/facebook.go` → `gateway/internal/meta/graph.go`;
  `go_backend/services/facebook_test.go` → `gateway/internal/meta/graph_test.go`
- Delete: `go_backend/main.go`, `go_backend/main_test.go`, `go_backend/routes/`,
  `go_backend/models/`, `go_backend/go.mod`, `go_backend/go.sum`, `go_backend/.env.example`
  (non `go_backend/.env`: è gitignorato e resta nel checkout principale)
- Create: `gateway/go.mod`, `gateway/gate.sh`
- Modify: `.claude/CLAUDE.md` (paragrafo di testa, «Fatti non deducibili dal codice» riga
  della 8080, «Gate di qualità», «Comandi», «Mappa»; regola delle dipendenze Go in
  «Sicurezza e file locked»)

**Interfaces:**
- Produces: pacchetto `brainiacplus/gateway/internal/meta` con
  `func Redact(msg string, secrets ...string) string`,
  `func TransportError(what string, err error) error`,
  `func GraphError(what string, body map[string]any, secrets ...string) error`,
  `const DefaultTimeout = 15 * time.Second`,
  `func NewHTTPClient() *http.Client` (timeout `DefaultTimeout`).

- [ ] **Step 1:** `git tag archive/go-backend HEAD` (nel messaggio del commit si cita).
- [ ] **Step 2:** `git mv` dei due file; nel `.go` tieni solo `redact`, `transportError`,
  `graphError`, il client con timeout, rinominati esportati come sopra; togli
  `FacebookService` e i metodi Graph v18.0 (la parte B li riscrive sulla v27.0).
- [ ] **Step 3:** nel test tieni `TestTransportErrorDoesNotLeakSecrets`,
  `TestGraphErrorWithoutMessageIsNil`, `TestGraphErrorIgnoresEmptySecrets`,
  `TestGraphErrorRedactsQueryEscapedSecrets`, `TestGraphCallsHaveATimeout` (quest'ultimo
  su `NewHTTPClient`), adattati ai nomi esportati.
- [ ] **Step 4:** `gateway/go.mod` = `module brainiacplus/gateway` + `go 1.27`;
  `gateway/gate.sh` con `set -euo pipefail`, `cd "$(dirname "$0")"`,
  `export GOTOOLCHAIN=local` e i quattro comandi di «Global Constraints»
  (`test -z "$(gofmt -l .)"`). `chmod +x`.
- [ ] **Step 5:** `gateway/gate.sh` → `ok brainiacplus/gateway/internal/meta` e
  `No vulnerabilities found.`
- [ ] **Step 6:** CLAUDE.md: il paragrafo di testa dice «gateway Go (`gateway/`,
  `127.0.0.1:9466`) al bordo, cuore Dart»; la riga della 8080 parla solo del container
  `llamacpp`; «Gate di qualità» ha `gateway/gate.sh`; «Comandi» perde `go run .` e
  `curl localhost:8080/health`; «Mappa» ha `gateway/` al posto di `go_backend/`; la regola
  delle dipendenze Go è quella di «Global Constraints». `go_backend/.env` resta fra i
  file bloccati finché esiste.
- [ ] **Step 7: Commit** — `refactor(gateway): go_backend becomes gateway, Graph helpers kept`.

### Task 3: Chi nomina ancora il vecchio backend

**Files:**
- Modify: `lib/features/settings/services/custom_endpoint_check.dart:20-22` e il suo test
  (la 8080 è «la porta del container Docker llamacpp»)
- Modify: commenti in `lib/core/services/port_allocator.dart:7-10,91`,
  `lib/core/services/nullmotion/nullmotion_setup.dart:10`,
  `lib/core/browser/dedicated_chrome.dart:58`
- Modify: `scripts/start-with-gpu.sh` (via l'opzione «Run backend only»),
  `scripts/brainiac-dashboard.py:332-363` (via l'avvio del backend e il suo log)
- Delete: `scripts/test_facebook_interactive.sh`
- Modify: `.github/agents/backend.agent.md` (dominio `gateway/`), `.github/agents/README.md:58,109`
- Delete: `docs/architecture/GO_BACKEND_GUIDE.md`, `docs/setup/QUICK_START_FACEBOOK.md`
- Modify: `docs/architecture/adr/0001-backend-consolidation-supabase.md` (in testa: «Superata
  il 2026-11-22 da `docs/superpowers/specs/2026-11-22-go-gateway-design.md`»)

- [ ] **Step 1:** nel test di `custom_endpoint_check` cambia l'attesa sulla 8080 in
  `contains('container Docker llamacpp')` e `isNot(contains('backend Go'))`; esegui → FAIL.
- [ ] **Step 2:** aggiorna il messaggio; esegui → PASS.
- [ ] **Step 3:** commenti, script, documenti come elencato; `grep -rn "go_backend" lib scripts .github docs/setup`
  → solo `safety_agent.dart` e `agent_tool_executor.dart` (la protezione di `.env`).
- [ ] **Step 4:** gate Flutter verde.
- [ ] **Step 5: Commit** — `docs: the old Go backend is gone; 8080 belongs to llamacpp`.

### Task 4 (facoltativo, solo con l'ok dell'utente): GOPATH separato da GOROOT

`~/go` è insieme l'installazione di Go e la cartella dei moduli: ogni comando avvisa
«both GOPATH and GOROOT are the same directory».

- [ ] **Step 1:** chiedi l'ok all'utente con `AskUserQuestion` (cambia `~/.profile`).
- [ ] **Step 2:** `mkdir -p ~/.local/share/go/pkg && mv ~/go/pkg/mod ~/go/pkg/sumdb ~/.local/share/go/pkg/`
  (stesso disco: immediato); in `~/.profile` `export GOPATH="$HOME/.local/share/go"`.
- [ ] **Step 3:** nuova shell: `go env GOPATH GOMODCACHE` → i percorsi nuovi, nessun avviso;
  `gateway/gate.sh` verde senza scaricare moduli già presenti.

---

## Tappa 1 — Spike usa e getta

Su `spike/go-gateway`, mai unito. Niente TDD: solo le misure. L'esito si scrive nella spec,
sezione nuova «Esito dello spike», e decide se si va avanti.

### Task 5: Spike — Claude Code sull'app viva via HTTP

- [ ] **Step 1:** in `spike/gateway/main.go` (fuori da `gateway/`): SDK MCP, un solo
  strumento `list_projects` che chiama il cuore con una riga JSON-RPC su stdout e legge la
  risposta da stdin; `RequireBearerToken` con un token fisso dello spike; ascolto
  `127.0.0.1:9466`.
- [ ] **Step 2:** in `spike/core_stub.dart` (eseguito con `dart run`): avvia il gateway
  come figlio, costruisce `BrainiacMcpServer` in memoria (come `tool/brainiac_mcp_server.dart`)
  e risponde a `list_projects` passando dal client `dart_mcp`.
- [ ] **Step 3:** `claude mcp add --transport http brainiac-spike http://127.0.0.1:9466/mcp --header "Authorization: Bearer <token dello spike>"`
  e in una sessione nuova chiedi `list_projects`. Confronta il testo con quello di
  `build/brainiac-mcp` sugli stessi file: deve essere identico.
- [ ] **Step 4:** misura e scrivi: RSS del gateway a riposo e dopo 100 chiamate
  (`/proc/<pid>/status`), tempo dall'avvio alla prima risposta a `/health`, tempo di una
  chiamata.
- [ ] **Step 5:** uccidi il gateway (`kill -9`): lo stub resta vivo. Uccidi lo stub: il
  gateway esce entro 1 s (stdin chiuso).
- [ ] **Step 6:** `claude mcp remove brainiac-spike`; scrivi l'esito nella spec con le
  condizioni della ricerca («Raccomandazione», «Condizioni dello spike»). Se una non
  passa: fermati e chiedi all'utente se passare all'opzione 7.

### Task 6: Spike — foto Instagram con appoggio sulla Pagina, senza pubblicare

Serve un token Facebook di Pagina con `pages_manage_posts` e un token Instagram con i
permessi di pubblicazione (vedi la guida della parte B, Task B1). Scrive sulla Pagina una
foto **non pubblicata** e la cancella: chiedi l'ok all'utente prima di farlo.

- [ ] **Step 1:** `POST /v27.0/{page-id}/photos` con `published=false`, `temporary=true`
  e una foto di prova del progetto → id della foto.
- [ ] **Step 2:** `GET /v27.0/{photo-id}?fields=images` → l'URL dell'immagine più grande.
- [ ] **Step 3:** `POST /v27.0/{ig-user-id}/media` con `image_url` = quell'URL e una
  didascalia di prova → id del contenitore. **Non** chiamare `media_publish`.
- [ ] **Step 4:** `GET /v27.0/{container-id}?fields=status_code` fino a `FINISHED` o
  `ERROR` (ogni 5 s, al massimo 2 minuti).
- [ ] **Step 5:** `DELETE /v27.0/{photo-id}`. Scrivi l'esito nella spec. `FINISHED`:
  la strada T3 regge. `ERROR`: le foto Instagram si fermano e la domanda torna
  all'utente.

---

## Tappa 2 — Scheletro

### Task 7 (Go): il canale JSON-RPC verso il cuore

**Files:**
- Create: `gateway/internal/core/rpc.go`, `gateway/internal/core/hello.go`
- Test: `gateway/internal/core/rpc_test.go`, `gateway/internal/core/rpc_fuzz_test.go`
- Create: `gateway/contract/hello.request.json`, `gateway/contract/hello.response.json`,
  `gateway/contract/error.unknown_method.json`

**Interfaces:**
- Produces:
  - `const ProtocolVersion = 1`, `const MaxMessageBytes = 16 << 20`
  - `type Conn struct`; `func NewConn(r io.Reader, w io.Writer) *Conn`
  - `func (c *Conn) Call(ctx context.Context, method string, params, result any) error`
  - `func (c *Conn) Notify(method string, params any) error`
  - `type Handler func(ctx context.Context, params json.RawMessage) (any, error)`
  - `func (c *Conn) Handle(method string, h Handler)` (prima di `Run`)
  - `func (c *Conn) Run(ctx context.Context) error` — torna `ErrCoreGone` a stdin chiuso
  - `type Error struct{ Code string; Message string }` (implementa `error`); sul filo
    `{"code":-32000,"message":<Message>,"data":{"code":<Code>}}`; metodo sconosciuto =
    `-32601` con `data.code` `"unknownMethod"`
  - `type CoreInfo struct{ Protocol int `json:"protocol"`; Core string `json:"core"` }`
  - `func Hello(ctx context.Context, c *Conn, gatewayVersion string) (CoreInfo, error)` —
    `ErrProtocolMismatch` se `Protocol != ProtocolVersion`

- [ ] **Step 1: test che falliscono**
  - `TestHelloMatchesContractFixtures`: legge `contract/hello.request.json`, controlla che
    `Hello` scriva esattamente quell'oggetto (a parte `id`) e accetti
    `contract/hello.response.json`.
  - `TestHelloRejectsOtherProtocol`: risposta con `"protocol":2` → `errors.Is(err, ErrProtocolMismatch)`.
  - `TestConnCarriesFiveMiBMessage`: un risultato di 5 MiB arriva intero.
  - `TestConnRejectsMessageOverLimit`: una riga di `MaxMessageBytes+1` → errore, il `Conn`
    resta usabile per la riga dopo.
  - `TestConcurrentCallsKeepTheirIDs`: 50 `Call` in parallelo con risposte in ordine
    inverso → ognuno riceve la sua.
  - `TestRunReturnsErrCoreGoneOnEOF`.
  - `TestUnknownMethodAnswersMinus32601`: confronta con `contract/error.unknown_method.json`.
  - `FuzzReadMessage`: nessun panico su byte arbitrari.
- [ ] **Step 2:** `cd gateway && GOTOOLCHAIN=local go test ./internal/core/` → FAIL (non
  compila).
- [ ] **Step 3:** implementa; lettura con `bufio.Reader` e un tetto proprio (non
  `bufio.Scanner`), scrittura serializzata da un mutex, una riga per messaggio.
- [ ] **Step 4:** `go test -race ./internal/core/` → PASS;
  `go test -run=^$ -fuzz=FuzzReadMessage -fuzztime=30s ./internal/core/` → nessun crash.
- [ ] **Step 5: Commit** — `feat(gateway): JSON-RPC channel to the Dart core`.

### Task 8 (Dart): lo stesso canale dal lato del cuore

**Files:**
- Create: `lib/core/gateway/gateway_rpc_channel.dart`
- Test: `test/core/gateway/gateway_rpc_channel_test.dart`

**Interfaces:**
- Consumes: le fixture di `gateway/contract/` (Task 7).
- Produces:
  - `const kGatewayProtocol = 1;` `const kGatewayMaxMessageBytes = 16 << 20;`
  - `class GatewayRpcError implements Exception { final String code; final String message; }`
  - `class GatewayRpcChannel { GatewayRpcChannel(Stream<List<int>> input, StreamSink<List<int>> output); Future<Object?> call(String method, [Object? params]); void notify(String method, [Object? params]); void handle(String method, Future<Object?> Function(Map<String, Object?> params) handler); Future<void> get done; Future<void> close(); }`

- [ ] **Step 1: test che falliscono**
  - `answers hello as in the contract fixtures`: legge i due file da `gateway/contract/`
    (percorso dalla radice del repository, come i test del telefono leggono le fixture
    Swift) e controlla la risposta `{"protocol":1,"core":<versione>}`.
  - `carries a 5 MiB message` in tutte e due le direzioni.
  - `maps a handler exception to -32000 with data.code`.
  - `unknown method answers -32601 like error.unknown_method.json`.
  - `done completes when input closes`.
- [ ] **Step 2:** `flutter test test/core/gateway/gateway_rpc_channel_test.dart` → FAIL.
- [ ] **Step 3:** implementa (`LineSplitter` sopra `utf8.decoder`, con il tetto contato in
  byte prima della decodifica).
- [ ] **Step 4:** → PASS.
- [ ] **Step 5: Commit** — `feat(gateway): core side of the JSON-RPC channel`.

### Task 9: il registro dei client (Go e Dart)

**Files:**
- Create: `gateway/internal/clients/registry.go`, test `registry_test.go`
- Create: `lib/core/gateway/gateway_client.dart`, test `test/core/gateway/gateway_client_test.dart`
- Modify: `lib/features/settings/models/extended_settings.dart` (campo `gatewayClients`
  accanto a `linkedDevices`, righe 157, 297, 395, 462, 550, 628, 700)
- Create: `gateway/contract/clients.set.json`

**Interfaces:**
- Produces (Go):
  - `type Permissions struct{ SocialPublish bool `json:"socialPublish"`; RunAgent bool `json:"runAgent"` }`
  - `type Client struct{ ID, Name, Kind, TokenSHA256 string; Permissions Permissions }`
    (json `id`, `name`, `kind`, `tokenSha256`, `permissions`)
  - `type Registry struct`; `func NewRegistry() *Registry`;
    `func (r *Registry) Set(cs []Client) error` (impronta = 64 cifre esadecimali minuscole,
    altrimenti errore e registro invariato);
    `func (r *Registry) Verify(token string) (Client, bool)` (confronto a tempo costante
    con `crypto/subtle` su tutte le voci);
    `func (r *Registry) HandleSet(ctx context.Context, params json.RawMessage) (any, error)`
    per `clients.set`.
- Produces (Dart):
  - `enum GatewayClientKind { claudeCode, claudeDesktop, other }`
  - `class GatewayPermissions { final bool socialPublish; final bool runAgent; }` (tutti
    `false` per difetto)
  - `class GatewayClient { id, name, kind, tokenSha256, createdAt, lastSeenAt, permissions; toJson(); fromJson(); copyWith() }`
  - `String newGatewayToken({Random? random})` → `'bpgw_' + base64Url(32 byte)` senza `=`
    (43 caratteri dopo il prefisso)
  - `String gatewayTokenSha256(String token)` → esadecimale minuscolo
  - `List<GatewayClient> ExtendedAppSettings.gatewayClients` (json `gatewayClients`)

- [ ] **Step 1: test che falliscono**
  - Go `TestVerifyAcceptsOnlyTheRegisteredToken`, `TestSetRejectsBadHashAndKeepsOld`,
    `TestHandleSetReadsContractFixture` (`contract/clients.set.json`).
  - Dart `newGatewayToken has prefix, 48 chars, no padding`,
    `sha256 matches the Go side` (stesso token di prova, stessa impronta scritta nel
    test Go), `ExtendedAppSettings round-trips gatewayClients`,
    `old settings without gatewayClients read as empty`.
- [ ] **Step 2:** i due comandi di test → FAIL.
- [ ] **Step 3:** implementa.
- [ ] **Step 4:** `go test -race ./internal/clients/` e
  `flutter test test/core/gateway/gateway_client_test.dart test/features/settings/` → PASS.
- [ ] **Step 5: Commit** — `feat(gateway): client registry with token hashes`.

### Task 10 (Go): il bordo HTTP e il comando `brainiac-gateway`

**Files:**
- Create: `gateway/internal/edge/edge.go`, test `edge_test.go`
- Create: `gateway/cmd/brainiac-gateway/main.go`, test `main_test.go`

**Interfaces:**
- Consumes: `core.Conn`, `core.Hello`, `clients.Registry` (Task 7, 9).
- Produces:
  - `var ErrPortBusy = errors.New("port busy")`
  - `func ListenLoopback(port int) (net.Listener, error)` — sempre `127.0.0.1:<port>`;
    `EADDRINUSE` → `ErrPortBusy`
  - `func Guard(port int, next http.Handler) http.Handler` — `Host` fuori da
    `127.0.0.1:<port>`/`localhost:<port>` → 421; header `Origin` presente → 403
  - `func NewServer(h http.Handler) *http.Server` — `ReadHeaderTimeout` 5 s,
    `MaxHeaderBytes` 16 KiB, corpo con `http.MaxBytesHandler(h, 1<<20)`
  - `/health` → `{"ok":true,"gateway":"<versione>","protocol":1}`, senza token
  - Codici d'uscita del comando: 0 normale (anche a stdin chiuso), 2 uso sbagliato,
    3 protocollo diverso, 4 porta occupata
  - Flag: `--port` (9466), `--version` (stampa `const Version = "0.1.0"` di `main.go`)
  - `func watchParent(ctx context.Context, every time.Duration, ppid func() int, gone func())`
    — chiama `gone` quando `ppid()` cambia; `every` = 2 s

- [ ] **Step 1: test che falliscono**
  - `TestListenLoopbackRefusesBusyPort` → `ErrPortBusy`.
  - `TestGuardRejectsForeignHost` (`Host: evil.example:9466` → 421) e
    `TestGuardRejectsOrigin` (`Origin: http://evil.example` → 403).
  - `TestHealthNeedsNoToken`.
  - `TestBodyOverOneMiBIs413`.
  - `TestMainExitsZeroWhenStdinCloses`: esegue il binario compilato nel test con lo stdin
    in una pipe, chiude la pipe dopo il saluto → esce entro 1 s con 0.
  - `TestMainExits4OnBusyPort`, `TestMainExits3OnProtocolMismatch`.
  - `TestWatchParentCallsGoneWhenParentChanges`.
- [ ] **Step 2:** `go test ./internal/edge/ ./cmd/brainiac-gateway/` → FAIL.
- [ ] **Step 3:** implementa; `main` fa, in ordine: flag → `ListenLoopback` → `Hello` →
  registra `clients.set` e `shutdown` → serve HTTP → aspetta `Run` o `shutdown`
  (`srv.Shutdown` con 5 s).
- [ ] **Step 4:** → PASS con `-race`.
- [ ] **Step 5: Commit** — `feat(gateway): loopback HTTP edge and the gateway command`.

### Task 11 (Dart): il processo del gateway, con il suo ciclo di vita

**Files:**
- Create: `lib/core/gateway/gateway_process.dart`, test `test/core/gateway/gateway_process_test.dart`
- Create: `lib/features/connections/gateway/gateway_providers.dart`
- Modify: `lib/core/services/port_allocator.dart` (`9466` in `reservedPorts`)
- Modify: `lib/core/services/linux_window_lifecycle_service.dart` (accanto a
  `linkedPhonesNotice`, riga 255: `connectedClientsNotice`)
- Modify: `lib/features/dashboard/dashboard_screen.dart` (tiene vivo
  `gatewayProcessProvider`, accanto a chi tiene vivo lo scheduler)

**Interfaces:**
- Consumes: `GatewayRpcChannel` (Task 8), `GatewayClient` (Task 9).
- Produces:
  - `const kGatewayPort = 9466;`
  - `typedef GatewayStarter = Future<Process> Function(String exe, List<String> args);`
  - `sealed class GatewayState` con `GatewayStopped`, `GatewayStarting`,
    `GatewayRunning`, `GatewayCrashed(String reason, int attempt)`,
    `GatewayGivenUp(String reason)`, `GatewayMissing(String path)`,
    `GatewayPortBusy(bool ours)`
  - `String gatewayBinaryPath({required String resolvedExecutable, Map<String, String> env = const {}})`
    → `env['BRAINIAC_GATEWAY_BIN']` se c'è, altrimenti `<cartella dell'eseguibile>/libexec/brainiac-gateway`
  - `class GatewayProcess { GatewayProcess({required GatewayStarter start, required String binaryPath, required void Function(GatewayRpcChannel) attach, required File log, DateTime Function()? clock, Future<bool> Function()? healthIsOurs}); Stream<GatewayState> get states; GatewayState get state; Future<void> ensureRunning(); Future<void> stop(); }`
  - Attese fra i riavvii: 1, 2, 4, 8, 16 s; dopo 5 crash in 10 minuti `GatewayGivenUp`.
  - `stop()`: `call('shutdown')` con 5 s, poi 2 s per uscire, poi `kill(ProcessSignal.sigkill)`.
  - `Future<bool> closeOrphanGateway({String procRoot = '/proc'})`: trova il processo in
    ascolto su `127.0.0.1:9466` (da `<procRoot>/net/tcp` all'inode, poi
    `<procRoot>/<pid>/fd`), lo chiude con `SIGTERM` solo se `<procRoot>/<pid>/exe` finisce
    in `/brainiac-gateway`, aspetta 2 s; vero se la porta è libera.
  - `String? connectedClientsNotice(List<String> names)` — null se vuoto; per una:
    «Claude Code è collegato a BrainiacPlus: chiudendo, si scollega.»
  - `final gatewayProcessProvider = Provider<GatewayProcess>(...)` (keepAlive; parte solo
    se `gatewayClients` non è vuoto); `final gatewayStateProvider = StreamProvider<GatewayState>(...)`.

- [ ] **Step 1: test che falliscono** (processo finto da `GatewayStarter`, orologio finto)
  - `does not start without clients`.
  - `starts, says hello, then sends clients.set with hashes only`: il json mandato non
    contiene il prefisso `bpgw_`.
  - `restarts after 1, 2, 4, 8, 16 s and gives up after 5 crashes in 10 minutes`.
  - `stop sends shutdown and kills after 7 s`.
  - `missing binary is GatewayMissing with the path`.
  - `exit code 4 with our gateway on /health is GatewayPortBusy(ours: true)` e l'azione
    «Chiudi il vecchio gateway» la offre la card (Task 14).
  - `closeOrphanGateway only kills our binary`: con un `/proc` finto, un processo il cui
    `exe` è `/usr/bin/python3` non riceve segnali e il risultato è falso.
  - `stderr lines go to the log file, never to stdout of the app`.
  - `reservedPorts contains 9466`; `connectedClientsNotice` per 0, 1 e 2 nomi.
- [ ] **Step 2:** `flutter test test/core/gateway/gateway_process_test.dart test/core/services/` → FAIL.
- [ ] **Step 3:** implementa; `Process.start` normale (non `detached`), così lo stdin si
  chiude quando l'app finisce.
- [ ] **Step 4:** → PASS; gate Flutter verde.
- [ ] **Step 5: Commit** — `feat(gateway): gateway child process with restart policy`.

### Task 12: il gateway nel bundle di release

**Files:**
- Modify: `linux/CMakeLists.txt` (dopo le `install` delle librerie, righe 113–124)
- Test: `test/linux/runner_gateway_build_test.dart` (guardia sul testo del CMake, come
  `test/linux/runner_window_chrome_test.dart`)

- [ ] **Step 1:** guardia che fallisce: il CMake contiene `GOTOOLCHAIN=local`,
  `-trimpath`, `DESTINATION "${CMAKE_INSTALL_PREFIX}/libexec"` e un `FATAL_ERROR` solo
  per `Release`.
- [ ] **Step 2:** aggiungi a `linux/CMakeLists.txt`: `find_program(GO_EXECUTABLE go)`;
  con Go, `add_custom_target(brainiac_gateway ALL ...)` che lancia
  `env GOTOOLCHAIN=local go build -trimpath -ldflags "-s -w" -o ${CMAKE_BINARY_DIR}/gateway/brainiac-gateway ./cmd/brainiac-gateway`
  in `${CMAKE_CURRENT_SOURCE_DIR}/../gateway`, e
  `install(PROGRAMS ... DESTINATION "${CMAKE_INSTALL_PREFIX}/libexec" COMPONENT Runtime)`;
  senza Go: `FATAL_ERROR` in `Release`, `WARNING` altrimenti.
- [ ] **Step 3:** `flutter build linux --release` → `ls -l build/linux/x64/release/bundle/libexec/brainiac-gateway`
  esiste ed è eseguibile; `build/linux/x64/release/bundle/libexec/brainiac-gateway --version`
  stampa la versione.
- [ ] **Step 4:** la guardia → PASS.
- [ ] **Step 5: Commit** — `build(linux): bundle the Go gateway in libexec`.

### Task 13: i segreti del gateway fuori dalla portata dell'agente

**Files:**
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (accanto a
  `isWorkspace3dPath`, righe 463–472 e 537–544)
- Create: `lib/features/ai_assistant/services/gateway_secret_scrubber.dart`
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart:600` (dove passa
  `_cloudKeys.scrub`)
- Test: `test/features/ai_assistant/gateway_secret_scrubber_test.dart`,
  `test/features/ai_assistant/execution_policy_test.dart`

**Interfaces:**
- Produces:
  - `bool isGatewaySecretPath(String resolved)` — vero dentro `.brainiac/gateway` o
    `.brainiac/social`
  - `String scrubGatewaySecrets(String text, {Iterable<String> known = const []})` —
    sostituisce `bpgw_[A-Za-z0-9_-]{43}` e ogni valore di `known` con
    `[valore nascosto: token]`

- [ ] **Step 1: test che falliscono**
  - `write into ~/.brainiac/gateway is denied` e `read of ~/.brainiac/social/ig_token is denied`
    con il messaggio «I token del gateway li legge e li scrive solo l'app.».
  - `scrubs a bpgw_ token inside a command output`, `scrubs a known Meta token`,
    `leaves text without tokens untouched`.
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3:** implementa; nell'executor
  `final clean = scrubGatewaySecrets(_cloudKeys.scrub(r.output), known: _gatewaySecrets());`
  dove `_gatewaySecrets()` legge `desktop.token` (la parte B aggiunge i token social).
  Il divieto di lettura va in `_readFile` (riga 2845), `_grep` (2759) e `_listDir`
  (2722) di `agent_tool_executor.dart`, sul percorso già risolto; quello di scrittura in
  `ExecutionPolicy.check`, accanto a `isWorkspace3dPath`.
- [ ] **Step 4:** → PASS.
- [ ] **Step 5: Commit** — `feat(security): gateway tokens never reach the agent`.

### Task 14: la card «Client collegati»

**Files:**
- Create: `lib/features/connections/gateway/gateway_clients_card.dart`
- Modify: `lib/features/connections/connections_screen.dart` (la card dopo quella di GitHub)
- Test: `test/features/connections/gateway_clients_card_test.dart`

**Interfaces:**
- Consumes: `gatewayStateProvider`, `GatewayClient`, `newGatewayToken`,
  `gatewayTokenSha256` (Task 9, 11).
- Produces: `class GatewayClientsCard extends ConsumerWidget` con chiavi
  `gateway.addClaudeCode`, `gateway.addClaudeDesktop`, `gateway.revoke.<id>`,
  `gateway.permission.socialPublish.<id>`, `gateway.closeOrphan`.

- [ ] **Step 1: test che falliscono**
  - `adding Claude Code shows the command once`: dopo il tocco si vede
    `claude mcp add --transport http brainiacplus http://127.0.0.1:9466/mcp --header "Authorization: Bearer bpgw_…"`;
    dopo «Fatto» il token non si vede più e le impostazioni hanno solo l'impronta.
  - `adding Claude Desktop writes desktop.token 0600 in a 0700 folder` (cartella
    temporanea iniettata).
  - `revoke removes the row and the Desktop file`.
  - `permission switches start off`.
  - `state lines`: «Acceso», «Spento», «Si è fermato: <motivo>», «Porta 9466 occupata»,
    «Gateway non trovato nel bundle».
  - `findTooltip` per le icone (mai `find.byTooltip`).
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3:** implementa con `GlassCard` e `AppIcons`; il file di Desktop si scrive
  con `umask` esplicito (cartella creata 0700, file scritto 0600 e poi rinominato).
- [ ] **Step 4:** → PASS; gate Flutter verde.
- [ ] **Step 5: Commit** — `feat(connections): Client collegati card for the gateway`.

---

## Tappa 3 — MCP alla pari e ponte di Claude Desktop

### Task 15 (Dart): `BrainiacMcpServer` dentro l'app

**Files:**
- Create: `lib/features/ai_assistant/mcp/brainiac_mcp_factory.dart` (estratto da
  `tool/brainiac_mcp_server.dart:45-140`)
- Modify: `tool/brainiac_mcp_server.dart` (usa la fabbrica)
- Create: `lib/core/gateway/gateway_mcp_backend.dart`
- Create: `lib/core/gateway/gateway_core_router.dart`
- Modify: `test/tool/pure_dart_closure_test.dart` (la fabbrica e il backend in `_pureRoots`)
- Test: `test/core/gateway/gateway_mcp_backend_test.dart`

**Interfaces:**
- Produces:
  - `class McpServerPaths { final Directory appSupportDir; final List<String> projectRoots; final String sandboxRoot; final Directory spoolDir; final List<String> runMemory; factory McpServerPaths.fromEnvironment(Map<String, String> env); }`
  - `BrainiacMcpServer buildBrainiacMcpServer({required Stream<List<int>> input, required StreamSink<List<int>> output, required McpServerPaths paths, bool Function()? appRunning})`
    — usa `stdioChannel`, il probe e il controllo di `/proc` che oggi stanno nel tool
  - `class GatewayMcpBackend { static Future<GatewayMcpBackend> start(McpServerPaths paths); Future<Map<String, Object?>> listTools(); Future<Map<String, Object?>> callTool(String name, Map<String, Object?>? arguments); Future<Map<String, Object?>> listResources(); Future<Map<String, Object?>> listResourceTemplates(); Future<Map<String, Object?>> readResource(String uri); Future<void> close(); }`
    — server e `MCPClient` di `dart_mcp` collegati da due `StreamController<List<int>>`,
    `initialize` + `notifyInitialized` in `start`; i risultati sono le mappe JSON di
    `dart_mcp`, senza riformattarle
  - `class GatewayCoreRouter { GatewayCoreRouter({required GatewayMcpBackend mcp, required void Function(String clientId, DateTime at) seen, required String coreVersion}); void attach(GatewayRpcChannel channel); }`
    — metodi `hello`, `mcp.tools.list`, `mcp.tools.call`, `mcp.resources.list`,
    `mcp.resources.templates`, `mcp.resources.read`, notifica `client.seen`

- [ ] **Step 1: test che falliscono**
  - `parity: every tool answers exactly like the stdio server` — stessi file di prova
    (le fixture di `brainiac_mcp_server_test.dart`), per ognuno degli 11 strumenti:
    `jsonEncode(await backend.callTool(name, args))` uguale alla risposta del server
    guidato via `stdioChannel` come nel test esistente.
  - `parity for the 4 resources and the templates`.
  - `TestParityKeepsControlCharacters` (nome uguale al Go, per ritrovarlo): una chat con
    `\u0000`, emoji e `\r\n` esce identica.
  - `router answers hello with kGatewayProtocol`.
  - `pure Dart closure still holds` (guardia esistente con le radici nuove).
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3:** estrai la fabbrica (il tool resta un cablaggio di 20 righe), poi il
  backend e il router; collega il router in `gatewayProcessProvider` (`attach`).
- [ ] **Step 4:** → PASS; `dart compile exe tool/brainiac_mcp_server.dart -o build/brainiac-mcp`
  compila ancora.
- [ ] **Step 5: Commit** — `feat(gateway): the core serves the MCP tools in process`.

### Task 16 (Go): gli strumenti dinamici sull'HTTP

**Files:**
- Create: `gateway/internal/mcpfront/front.go`, test `front_test.go`
- Modify: `gateway/go.mod`, `gateway/go.sum` (`github.com/modelcontextprotocol/go-sdk v1.7.0`)
- Modify: `gateway/cmd/brainiac-gateway/main.go` (monta `/mcp`)
- Create: `gateway/contract/mcp.tools.list.response.json`, `gateway/contract/mcp.tools.call.json`

**Interfaces:**
- Consumes: `core.Conn` (come `CoreCaller`), `clients.Registry`, `edge.Guard`.
- Produces:
  - `type CoreCaller interface{ Call(ctx context.Context, method string, params, result any) error }`
  - `func New(core CoreCaller, version string) *Front`
  - `func (f *Front) Sync(ctx context.Context) error` — chiama `mcp.tools.list`,
    `mcp.resources.list`, `mcp.resources.templates` e registra tutto su un `*mcp.Server`
    (`Server.AddTool` con `InputSchema` = lo schema grezzo ricevuto; `AddResource`,
    `AddResourceTemplate`)
  - `func (f *Front) Handler(reg *clients.Registry) http.Handler` —
    `auth.RequireBearerToken(verifier, &auth.RequireBearerTokenOptions{AllowMissingExpiration: true})`
    attorno a `mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return f.server }, &mcp.StreamableHTTPOptions{SessionTimeout: 30 * time.Minute})`;
    il verificatore mette `UserID` = id del client
  - ogni chiamata manda `mcp.tools.call {client: req.Extra.TokenInfo.UserID, name, arguments}`
    e restituisce il `CallToolResult` così come arriva
  - la protezione DNS-rebinding dell'SDK resta accesa (`DisableLocalhostProtection` falso)

- [ ] **Step 1: test che falliscono** (cuore finto che risponde con le fixture)
  - `TestToolsListedAsTheCoreSays`: un client dell'SDK (`StreamableClientTransport` con un
    `RoundTripper` che aggiunge `Authorization`) vede gli stessi nomi e schemi.
  - `TestCallForwardsClientID`: il cuore finto riceve l'id giusto, mai il token.
  - `TestNoTokenIs401`, `TestRevokedTokenIs401` (dopo `clients.set` senza quel client).
  - `TestRestartedGatewayRejectsOldSessionAndAcceptsNew`.
  - `TestTwoClientsCallInParallel`: due token, 20 chiamate ciascuno, risposte giuste.
  - `TestParityKeepsControlCharacters`: un testo con `\u0000` ed emoji arriva identico.
- [ ] **Step 2:** `GOTOOLCHAIN=local go get github.com/modelcontextprotocol/go-sdk@v1.7.0`,
  commit a sé: `build(gateway): add the official MCP Go SDK v1.7.0` (nel corpo: perché =
  MCP via Streamable HTTP con OAuth e protocollo 2026-07-28, che `dart_mcp` 0.5.2 non ha;
  licenza Apache-2.0, con parti ancora MIT, come dice la sua `LICENSE`). Poi
  `go test ./internal/mcpfront/` → FAIL.
- [ ] **Step 3:** implementa.
- [ ] **Step 4:** `gateway/gate.sh` verde.
- [ ] **Step 5: Commit** — `feat(gateway): MCP over Streamable HTTP with per-client tokens`.

### Task 17: prova dal vivo con un client vero

**Files:**
- Create: `gateway/internal/mcpfront/live_test.go` (salta senza `GATEWAY_LIVE=1`)

- [ ] **Step 1:** il test legge `GATEWAY_LIVE_TOKEN`, si collega a
  `http://127.0.0.1:9466/mcp`, elenca gli strumenti, chiama `list_projects` e
  `backend_status`, e confronta il testo di `list_projects` con quello di
  `build/brainiac-mcp` lanciato via stdio sugli stessi file.
- [ ] **Step 2:** con l'app di sviluppo aperta e un client «Claude Code» aggiunto:
  `GATEWAY_LIVE=1 GATEWAY_LIVE_TOKEN=… go test -run Live ./internal/mcpfront/` → PASS.
- [ ] **Step 3:** in Claude Code, `claude mcp add` col comando della card; una sessione
  nuova vede gli strumenti `brainiacplus`.
- [ ] **Step 4: Commit** — `test(gateway): live check with a real MCP client`.

### Task 18 (Go): il ponte di Claude Desktop

**Files:**
- Create: `gateway/internal/bridge/bridge.go`, test `bridge_test.go`
- Modify: `gateway/cmd/brainiac-gateway/main.go` (sottocomando `bridge`)

**Interfaces:**
- Produces:
  - `type Config struct{ GatewayURL, TokenFile, Fallback string; Stdin io.Reader; Stdout io.Writer; Exec func(path string, argv, env []string) error; ProbeTimeout time.Duration }`
    (`Exec` = `syscall.Exec` in produzione; `ProbeTimeout` = 300 ms)
  - `func Run(ctx context.Context, cfg Config) error`
  - comando: `brainiac-gateway bridge --fallback <percorso di brainiac-mcp>`; URL fisso
    `http://127.0.0.1:9466`, token da `~/.brainiac/gateway/desktop.token`
  - con `/health` che risponde e il token leggibile: server MCP dell'SDK su
    `&mcp.StdioTransport{}` che rispecchia strumenti, risorse e modelli del gateway
    (client dell'SDK su `StreamableClientTransport`) e inoltra ogni chiamata
  - altrimenti: `Exec(Fallback, [Fallback], os.Environ())`

- [ ] **Step 1: test che falliscono**
  - `TestBridgeForwardsWhenGatewayIsUp` (gateway finto con `httptest`).
  - `TestBridgeExecsFallbackWhenGatewayIsDown` (`Exec` finto registra il percorso).
  - `TestBridgeExecsFallbackWhenTokenFileMissing`.
  - `TestBridgeRefusesTokenFileReadableByOthers`: file 0644 → fallback, e una riga su
    stderr che lo dice.
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3:** implementa.
- [ ] **Step 4:** → PASS con `-race`.
- [ ] **Step 5: Commit** — `feat(gateway): stdio bridge for Claude Desktop with Dart fallback`.

### Task 19: il `.mcpb` col ponte, e le ricette dei client

**Files:**
- Modify: `tool/mcpb/build.sh` (compila anche il gateway con `GOTOOLCHAIN=local` in
  `$stage/server/brainiac-gateway`)
- Modify: `tool/mcpb/manifest.json` (`entry_point` `server/brainiac-gateway`;
  `mcp_config.command` `${__dirname}/server/brainiac-gateway`; `args`
  `["bridge", "--fallback", "${__dirname}/server/brainiac-mcp"]`; versione `1.1.0`)
- Modify: `lib/features/connections/mcp_client_recipe.dart` e
  `lib/features/connections/connections_screen.dart:42` (Claude Code: il comando HTTP
  della card, non più `dart compile exe`)
- Test: `test/features/connections/connections_screen_test.dart`,
  `test/tool/mcpb_manifest_test.dart` (nuovo: il manifest lancia il ponte con la riserva)

- [ ] **Step 1:** test che falliscono (manifest e ricetta).
- [ ] **Step 2:** modifica; `tool/mcpb/build.sh` → `✓ …/build/brainiacplus.mcpb`, con
  `npx @anthropic-ai/mcpb validate` verde.
- [ ] **Step 3:** test → PASS; gate Flutter verde.
- [ ] **Step 4:** prova a mano, dopo l'ok dell'utente a reinstallare l'estensione: app
  aperta → in Claude Desktop `backend_status` risponde dal vivo; app chiusa e sessione
  nuova → risponde dai file come oggi.
- [ ] **Step 5: Commit** — `feat(mcpb): Claude Desktop goes through the gateway bridge`.

### Task 20: chiusura della parte A

- [ ] **Step 1:** CLAUDE.md, «Mappa»: una voce **Gateway** (cartelle, porta, canale
  interno, registro dei client, ponte, gate, spec e piani); «Fatti»: la 9466 è del
  gateway.
- [ ] **Step 2:** gate Flutter e `gateway/gate.sh` verdi; `flutter build linux --release`
  con il gateway in `libexec/`.
- [ ] **Step 3:** revisione dell'intero ramo con un revisore nuovo (`superpowers:requesting-code-review`).
- [ ] **Step 4:** avvisa DEV B+ (`local_43fc17a2-7f2f-4c7a-bbb7-76403855303d`) col nome
  del ramo. Niente push.

La tappa 7 (telefono nel gateway) non ha compiti qui: parte solo alle condizioni della
spec («Il telefono»), con una spec sua.
