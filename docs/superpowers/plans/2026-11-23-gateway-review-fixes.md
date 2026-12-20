# Gateway Go, parte A: correzioni dalla revisione di DEV B+ — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chiudere le tre fughe critiche di token e i nove problemi importanti trovati
dalla revisione indipendente della parte A (main `46aa400d`), più i minori economici negli
stessi file.

**Architecture:** Claude Code smette di parlare HTTP con un token nella sua configurazione:
come Claude Desktop lancia il ponte stdio, che legge il token da un file 0600 e lo manda
solo su connessioni il cui lato server è del nostro uid, controllato **a ogni connessione**
in `/proc/net/tcp`. Il ponte tiene viva la sessione e la riapre dopo un riavvio del
gateway. Gli agenti non leggono né scrivono più i file dei token (guardia di `run` e
guardia dei percorsi che risolve i link). I file dei token si scrivono senza seguire link
piantati.

**Tech Stack:** come la parte A; nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (§6.3, §6.6, §6.7,
§6.8). Questo piano cambia §6.3 per Claude Code (ponte invece di HTTP): il Task F6 lo
scrive nella spec. **Revisione:** file di DEV B+ del 2026-11-23, copia in
`.superpowers/review/review-go-gateway-46aa400d.txt` del worktree; gli id dei rilievi sono
quelli del file.

## Global Constraints

- I vincoli della parte A (`docs/superpowers/plans/2026-11-22-go-gateway.md`), con il
  ramo `fix/gateway-review` da `main` `46aa400d`.
- Un token di client esce dal suo file 0600 solo su una connessione TCP verso
  `127.0.0.1:<porta>` il cui socket lato server (riga ESTABLISHED di `/proc/net/tcp`) è di
  `os.Getuid()`, controllato per **ogni** connessione nuova prima di scrivere un byte.
- Nessun token di client in argv, nella cronologia della shell o in un comando da copiare.
- File dei token: cartella `~/.brainiac/gateway` 0700 (lstat: cartella vera, nostra), file
  0600, scritti con un nome temporaneo unico creato in esclusiva (niente link seguiti) e
  rinominati al loro posto.
- Il gateway accetta solo `Host: 127.0.0.1:<porta>` (niente `localhost`).
- Build Linux di debug senza un Go usabile (assente o più vecchio della 1.27): avviso e
  app senza gateway; release: errore chiaro.
- Gli strumenti dell'agente (lettura, scrittura, elenco, ricerca e `run`) rifiutano
  `~/.brainiac/gateway` e `~/.brainiac/social`, anche attraverso un link simbolico.

## Review Focus

- **Il gateway si riavvia con una sessione di Claude Code aperta**: la chiamata dopo
  funziona con una sessione nuova, e nessun token va a un altro programma. Test in F1
  (`TestBridgeReconnectsAfterGatewayRestart`).
- **Un altro utente tiene la 9466 quando Claude Code parte**: il ponte usa la riserva (o
  esce col messaggio se non ce l'ha) e non manda mai il token. Test in F1.
- **La registrazione stdio vecchia c'è ancora**: la card dice come toglierla, il comando
  usa `--scope user`. Test in F4.
- **In `build/` c'è un `.mcpb` 1.0.0 vecchio**: la pagina chiede di ricostruirlo. Test in F4.
- **Un Go vecchio è il primo nel PATH, build di debug**: la build riesce senza gateway, con
  l'avviso. Test in F6.

---

### Task F1 (Go): il ponte controlla ogni connessione e sopravvive a pause e riavvii

Rilievi: `bridge-toctou-token-to-new-listener`, `edge-2` (critici);
`bridge-dies-after-gateway-idle-timeout`, `edge-3` (importanti).

**Files:**
- Modify: `gateway/internal/bridge/bridge.go` (un file nuovo `owned_dial.go` per il
  controllo della connessione, se tiene `bridge.go` leggibile), test `bridge_test.go`
- Modify: `gateway/cmd/brainiac-gateway/main.go` (opzioni del comando `bridge`)

**Interfaces:**
- Il client HTTP verso il gateway usa un `Transport` con `DialContext` = connessione
  controllata: dopo il connect a `127.0.0.1:<porta>` legge la porta locale da
  `conn.LocalAddr()`, cerca in `cfg.ProcNetTCP` la riga con locale `0100007F:<porta del
  gateway, esadecimale>`, remota `0100007F:<porta nostra, esadecimale>` e stato `01`, e
  vuole uid == `os.Getuid()`; altrimenti chiude e restituisce un errore che nomina l'uid.
  Vale anche per il `DELETE` di chiusura della sessione.
- Comando: `brainiac-gateway bridge [--token-file <percorso>] [--fallback <brainiac-mcp>]`.
  `--token-file` per difetto `~/.brainiac/gateway/desktop.token` (il `.mcpb` 1.1.0 resta
  valido). Senza `--fallback`, se il gateway non è usabile: su stderr «BrainiacPlus non è
  aperto: avvia l'app e riprova», uscita 1.
- `Config.KeepAlive time.Duration`, per difetto 5 minuti, passato alle `ClientOptions`
  dell'SDK: i ping verso il gateway azzerano i suoi 30 minuti di inattività.
- Su `ErrSessionMissing` (404 dopo la scadenza o dopo un riavvio del gateway) il ponte apre
  una sessione nuova (connect + initialize, sempre con la connessione controllata) e
  ripete la chiamata una volta. Con il gateway irraggiungibile la chiamata risponde con un
  errore («BrainiacPlus non risponde: è chiuso o si sta riavviando») e il ponte resta su.
  L'elenco degli strumenti resta quello letto all'avvio.

- [ ] **Step 1: test che falliscono** (`fakeGateway` e tabella `/proc` finta)
  - `TestBridgeNeverSendsTheTokenToANewListener` (la prova della revisione: dopo
    l'avvio il gateway chiude, un altro programma con uid diverso prende l'indirizzo; né
    la chiamata dopo né il `DELETE` di chiusura gli portano `Authorization`).
  - `TestBridgeKeepsTheSessionAliveWhileIdle` (scadenza del finto gateway accorciata,
    `KeepAlive` accorciato; una chiamata dopo tre scadenze riesce).
  - `TestBridgeReconnectsAfterGatewayRestart` (gestore nuovo sullo stesso indirizzo).
  - `TestBridgeWithoutFallbackExitsWithMessage`.
  - `TestBridgeReadsTheTokenFileGiven` (percorso personalizzato; i controlli di modo e
    di file regolare restano).
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; `gateway/gate.sh` verde.
- [ ] **Step 5: Commit** — `fix(bridge): check the listener of every connection, keep the session alive, reopen it after a restart`.

### Task F2 (Go): solo 127.0.0.1, tempi sulle connessioni, argomenti non validi, uscita svelta

Rilievi: `edge-5` (importante); `edge-6`, `edge-7`, `F2`, `edge-8`, `gate-gofmt-silent`,
`gitignore-gateway-binary` (minori).

**Files:**
- Modify: `gateway/internal/edge/edge.go`, test `edge_test.go`
- Modify: `gateway/internal/mcpfront/front.go`, test `front_test.go`
- Modify: `gateway/cmd/brainiac-gateway/main.go`, test `main_test.go`
- Modify: `gateway/gate.sh`, `.gitignore`

**Interfaces:**
- `Guard`: `Host` esattamente `127.0.0.1:<porta>`; `localhost:<porta>` → 421 con il testo
  «Usa http://127.0.0.1:<porta>: localhost può finire su un altro programma (IPv6).»
- `NewServer`: `ReadTimeout` 10 s e `IdleTimeout` 2 minuti; niente `WriteTimeout` (lo
  stream SSE resta aperto).
- `tools/call` con argomenti che non sono UTF-8 valido → errore JSON-RPC `-32602`
  «argomenti non validi: non sono UTF-8» al client; al cuore non arriva niente.
- Quando lo stdin si chiude (cuore sparito) o arriva `shutdown`: `Shutdown` con 1 s di
  tempo, poi `Close` (chiude anche gli stream SSE); il processo esce entro 1 s.
- `gate.sh` stampa i file che `gofmt -l` elenca prima di fallire; `.gitignore` ignora
  `gateway/brainiac-gateway`.

- [ ] **Step 1: test che falliscono**
  - `TestGuardRefusesLocalhost`, `TestServerHasReadAndIdleTimeouts`.
  - `TestInvalidUTF8ArgumentsAreAnswered` (nessuna chiamata al cuore finto).
  - `TestExitsWithinOneSecondWhenStdinCloses` (con uno stream SSE aperto).
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; `gateway/gate.sh` verde.
- [ ] **Step 5: Commit** — `fix(gateway): only 127.0.0.1, connection timeouts, bad arguments answered, quick exit`.

### Task F3 (Dart): gli agenti non toccano i file dei token, che si scrivono senza seguire link

Rilievi: `agent-can-read-and-write-gateway-token-files`,
`desktop-token-writer-follows-planted-tmp-symlink` (importanti);
`executor-sync-read-of-untrusted-token-file` (minore).

**Files:**
- Create: `lib/core/gateway/gateway_token_file.dart`, test `test/core/gateway/gateway_token_file_test.dart`
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`isGatewaySecretPath`)
- Modify: `lib/features/ai_assistant/services/credential_file_guard.dart` (guardia di `run`)
- Modify: `lib/features/ai_assistant/services/safety_agent.dart` (`_lockedPaths`)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`_gatewaySecrets()`,
  percorsi risolti prima dei controlli)
- Modify: `lib/features/connections/gateway/gateway_clients_card.dart` (`_writeDesktopToken`
  usa lo scrittore nuovo)
- Test: i test esistenti delle guardie in `test/features/ai_assistant/`

**Interfaces:**
- `Future<void> writeGatewayTokenFile(String name, String token, {Directory? root})` —
  `root` per difetto `~/.brainiac/gateway`; crea la cartella 0700 se manca; con lstat vuole
  una cartella vera (non un link), altrimenti `GatewayTokenFileException` con un messaggio
  in italiano; scrive in `<name>.<casuale>.tmp` creato con `createSync(exclusive: true)`,
  lo porta a 0600, ci scrive, lo rinomina su `<name>` (la rinomina sostituisce un link al
  posto di destinazione senza seguirlo). Come `writeProjectEnv` in
  `lib/core/services/cloud/project_env_store.dart`.
- `String? readGatewayTokenFile(String path)` — con lstat: file regolare, non un link, al
  massimo 4 KiB; altrimenti `null`. `_gatewaySecrets()` lo usa e tiene in memoria il
  risultato per (percorso, mtime, dimensione).
- `isGatewaySecretPath` copre `~/.brainiac/gateway` e `~/.brainiac/social` con tutto quello
  che contengono, e guarda il percorso com'è scritto e risolto (link risolti fino
  all'antenato più profondo che esiste).
- Lettura, scrittura, elenco e ricerca dell'agente risolvono i link prima del controllo
  (il caso `assets -> ../../../.brainiac/gateway` della revisione).
- `credentialFileRefusal(command)` rifiuta anche un comando che nomina `.brainiac/gateway`,
  `.brainiac/social` o i file `desktop.token`, `claude-code.token`, `ig_token`, `fb_token`,
  `app_secret` (lessicale, come i nomi che conosce già).
- `_lockedPaths` di `safety_agent.dart` aggiunge `~/.brainiac/gateway` e `~/.brainiac/social`
  (spec §6.7).

- [ ] **Step 1: test che falliscono** (dalle prove della revisione)
  - `run` rifiutati: `cut -c6- ~/.brainiac/gateway/desktop.token | fold -w20`,
    `printf agent > ~/.brainiac/gateway/desktop.token`,
    `ln -s ~/Documents/x ~/.brainiac/gateway/desktop.token.tmp`, `cat ~/.brainiac/social/ig_token`.
  - `write_file` e `list_dir` attraverso `assets -> ../../../.brainiac/gateway`: rifiutati.
  - Lo scrittore con un `desktop.token.tmp` piantato come link: il file puntato resta
    com'era. Cartella che è un link: rifiutata. Due scritture di fila: un file 0600 solo.
  - `readGatewayTokenFile`: `null` per una FIFO, un file di 1 MiB, un link.
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; gate Flutter verde.
- [ ] **Step 5: Commit** — `fix(agent): token files are off limits to agents and are written without following links`.

### Task F4 (Dart): Claude Code passa dal ponte; card e ricette dicono il vero

Rilievi: `claude-code-token-in-argv`, `edge-4`, `edge-1`, `UI-1` (critici); `UI-2`, `UI-3`
(importanti); `UI-5`, `UI-6`, `UI-7`, `UI-8`, `UI-9`, `UI-10`, `mcp-help-stale-registration`
(minori).

**Files:**
- Modify: `lib/features/connections/gateway/gateway_clients_card.dart`, test
  `test/features/connections/gateway_clients_card_test.dart`
- Modify: `lib/features/connections/mcp_client_recipe.dart`, `lib/features/connections/connections_screen.dart`,
  test dei rispettivi file in `test/features/connections/`
- Modify: `lib/core/gateway/gateway_process.dart` (di chi è la porta), test
  `test/core/gateway/gateway_process_test.dart`
- Modify: `tool/mcpb/build.sh` (file accanto al pacchetto), `tool/brainiac_mcp_server.dart`
  (testo di `--help` e dell'intestazione)

**Interfaces:**
- «Aggiungi Claude Code»: crea il client «Claude Code» (sostituisce un «Claude Code»
  precedente, come fa Desktop), scrive `~/.brainiac/gateway/claude-code.token` con
  `writeGatewayTokenFile` (Task F3) e mostra il comando, **senza token**:
  `claude mcp add --scope user brainiacplus -- '<binario del gateway>' bridge --token-file '<home>/.brainiac/gateway/claude-code.token'`,
  più `--fallback '<brainiac-mcp>'` solo se quel binario esiste; virgolette singole per i
  percorsi. Sopra: «Prima togli la registrazione vecchia, se c'è: `claude mcp remove
  brainiacplus` (se Claude Code chiede quale, ripeti con `-s local` e con `-s user`).»
  Sotto: «Poi riavvia Claude Code.»
- La ricetta di Claude Code in `mcp_client_recipe.dart` diventa quella del ponte, con lo
  stesso comando.
- Claude Desktop: il pacchetto è pronto solo se `build/brainiacplus.mcpb.json` (scritto da
  `tool/mcpb/build.sh` accanto al `.mcpb`) dice `"version": "1.1.0"` o più; altrimenti
  «Ricostruisci l'estensione (versione 1.1.0)» col comando. La ricetta elenca i tre passi:
  installa il `.mcpb`, premi «Aggiungi Claude Desktop», riavvia Claude Desktop. Dopo
  «Aggiungi Claude Desktop» la card dice «Riavvia Claude Desktop per usarlo.»
- `Future<int?> loopbackListenerUid(int port, {String procNetTcp = '/proc/net/tcp'})` in
  `gateway_process.dart`. «Nostro» vuole la forma di `/health` **e** l'uid di chi ascolta
  uguale al nostro (letto da `/proc/self/status`). Porta di un altro uid: la card dice «La
  porta 9466 è di un altro utente del computer (uid N): il gateway non parte. I client
  collegati non mandano il loro token a una porta non nostra.», senza «Chiudi il vecchio
  gateway».
- «Chiudi il vecchio gateway» dice se non ci è riuscito (`UI-10`). Niente `ref` dopo lo
  smontaggio nel `finally` (`UI-6`). Nomi per Orca: l'interruttore «Può pubblicare sui
  social: <client>», il pulsante «Revoca <client>» (`UI-7`). La resa definitiva in rosso,
  niente «Riprova» per un protocollo diverso, errori grezzi solo nel log (`UI-8`). Il
  testo della card del binario senza contraddizioni (`UI-9`). Il comando in sospeso si
  cancella lasciando la pagina e revocando (`UI-5`).
- `brainiac-mcp --help` e l'intestazione del file: Claude Code e Claude Desktop passano dal
  ponte del gateway (Connessioni → Client collegati); il binario resta per Codex CLI,
  Cursor e come riserva.

- [ ] **Step 1: test che falliscono**
  - `the Claude Code command never contains the token` (e il file è 0600).
  - `adding Claude Code twice keeps one client`.
  - `the old registration and the restart are explained`.
  - `a missing or 1.0.0 mcpb sidecar asks to rebuild`.
  - `a listener of another uid shows the warning and no orphan button`.
  - `the health shape alone is not ours`.
  - `the switch and the revoke button name their client`.
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; gate Flutter verde.
- [ ] **Step 5: Commit** — `fix(connections): Claude Code through the bridge with a token file; honest port and Desktop states`.

### Task F5 (Dart): il canale scrive un messaggio in un buffer solo; lo stop aspetta come dice la spec

Rilievi: `F1` (importante); `F3` (minore).

**Files:**
- Modify: `lib/core/gateway/gateway_rpc_channel.dart` (riga 260), test
  `test/core/gateway/gateway_rpc_channel_test.dart`
- Modify: `lib/core/gateway/gateway_process.dart` (`stop`), test `gateway_process_test.dart`

**Interfaces:**
- Ogni messaggio verso il gateway è un `Uint8List` pieno: i byte più `0x0A`.
- `stop()`: dopo la risposta a `shutdown` aspetta l'uscita fino a 7 s (spec §6.6), poi
  SIGKILL; col Task F2 il gateway esce entro 1 s.

- [ ] **Step 1: test che falliscono**
  - `each message reaches the sink as one Uint8List ending in a newline`.
  - `stop waits up to 7 s before killing` (processo finto, orologio finto).
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; gate Flutter verde.
- [ ] **Step 5: Commit** — `perf(gateway): one buffer per message on the core channel; stop waits as the spec says`.

### Task F6: build, documenti, spec

Rilievi: `build-old-go-breaks-debug` (importante); `build-go-errors-hidden`,
`docs-go-prerequisite-missing`, `contributing-old-backend`, `docs-arch-stale`,
`docs-gateway-facebook-only`, `preexisting-app-secret-in-doc` (minori).

**Files:**
- Modify: `linux/CMakeLists.txt` e il suo test di guardia in `test/linux/`
- Modify: `README.md`, `INSTALLATION_GUIDE.md`, `QUICK_START.md`, `CONTRIBUTING.md`,
  `docs/architecture/SYSTEM_ARCHITECTURE.md`, `.github/agents/backend.agent.md`,
  `.github/agents/README.md`, `docs/setup/FACEBOOK_TOKEN_GUIDE.md`, `docs/mcp-server.md`
- Modify: `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (§6.3 e §6.7, con la
  data), `.claude/CLAUDE.md` (voce **Gateway** in «Mappa»)

**Interfaces:**
- CMake: `find_program(GO_EXECUTABLE go NO_CACHE)`; la versione da `go env GOVERSION`;
  sotto la 1.27, in debug `WARNING` «Go <versione> è più vecchio della 1.27: build senza
  brainiac-gateway», in release `FATAL_ERROR` con lo stesso testo. Un `go build` fallito
  stampa una riga con `error:` (Flutter mostra solo quelle).
- Documenti: Go 1.27 fra i prerequisiti della release; niente più vecchio backend REST;
  il gateway è il bordo MCP (non «solo Facebook»); Claude Code e Claude Desktop passano dal
  ponte. In `FACEBOOK_TOKEN_GUIDE.md` la chiave dell'app diventa `<APP_SECRET>`, con la nota
  che è stata in chiaro fino al 2026-11-23 e va rigenerata in Meta.
- Spec §6.3: Claude Code passa dal ponte con un file del token, per la revisione del
  2026-11-23; §6.7: controllo dell'uid a ogni connessione, solo `127.0.0.1`.

- [ ] **Step 1:** test di guardia di CMake (`NO_CACHE`, controllo della versione); prova a
  mano: un Go 1.23 primo nel PATH, `flutter build linux --debug` riesce con l'avviso.
- [ ] **Step 2:** documenti e spec.
- [ ] **Step 3:** gate Flutter e `gateway/gate.sh` verdi.
- [ ] **Step 4: Commit** — `fix(build): an old Go no longer breaks debug builds` e
  `docs: the gateway after the part A review`.

---

Restano fuori, scritti nel registro: `build-not-offline` (cache dei moduli vuota senza
rete), `F4` (lavoro sincrono degli strumenti sull'isolate dell'interfaccia), `F5` (percorso
di riserva del binario in sviluppo), `UI-4` (righe dei client senza data, revoca senza
conferma).
</content>
</invoke>
