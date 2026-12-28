---
paths:
  - "gateway/**"
  - "lib/core/gateway/**"
  - "lib/features/connections/gateway/**"
  - "lib/features/ai_assistant/mcp/**"
  - "tool/mcpb/**"
---

# Gateway

Il programma Go al bordo dell'app: espone gli strumenti di BrainiacPlus ai
client MCP sul loopback e fa da ponte per Claude. Codice in `gateway/` (guida:
`gateway/README.md`) e `lib/core/gateway/`; client in
`lib/features/connections/gateway/`.

## Da non rompere

- Ascolta **solo** `127.0.0.1:9466`. `Host` solo `127.0.0.1:<porta>`
  (`localhost` = 421), Origin anomali rifiutati (`Guard` in `internal/edge`),
  protezione DNS-rebinding dell'SDK accesa.
- Strumenti e risorse **restano del cuore Dart**: il gateway li copia una volta
  all'avvio (`GatewayMcpBackend` sul `BrainiacMcpServer`,
  `gateway_core_router.dart`). Nessuna logica dell'app in Go.
- `gateway/contract/*.json` **è il contratto** fra Go e Dart: lo leggono i test
  di entrambi, si cambia insieme.
- Il token di un client in chiaro sta solo nel suo file; l'app salva lo
  SHA-256. Mai un token in argv.
- Un comando `needsClick` e un `chat_send` in Piano o Agente aspettano il clic
  della persona (`askByClick`; senza risposta, dopo 2 minuti è no).
- Go ≥ 1.27, sempre `GOTOOLCHAIN=local`. Le dipendenze seguono la regola di
  `.claude/CLAUDE.md`.

## Processo

- Un binario, `brainiac-gateway` (`cmd/`), figlio dell'app. Comandi: servizio,
  `bridge`, `p2p` (`telefoni.md`), `landlock-exec` e `landlock-abi`
  (`run-sandbox.md`).
- Col cuore parla JSON-RPC 2.0 su stdin/stdout, un oggetto per riga, 16 MiB al
  massimo (`internal/core` ↔ `gateway_rpc_channel.dart`). Verso fuori:
  `/health` e `/mcp`, MCP Streamable HTTP con l'SDK ufficiale
  (`internal/mcpfront`).
- Ciclo di vita in `gateway_process.dart`: parte quando c'è almeno un client
  (`gatewaySyncProvider`, tenuto vivo dalla dashboard); acceso solo dopo
  `hello`; riavvii dopo 1·2·4·8·16 s, al sesto crash in 10 minuti si arrende.
  Stdin chiuso o `shutdown` = esce entro 1 s (l'app aspetta 7 s). Stderr in
  `~/.brainiac/logs/gateway.log`.
- Uscite: 3 = protocollo diverso, 4 = porta occupata (la card dice «Porta 9466
  occupata»). Un gateway nostro rimasto orfano si chiude dalla card
  (`closeOrphanGateway`: SIGTERM solo se `/proc/<pid>/exe` finisce in
  `/brainiac-gateway`).
- Build: `linux/CMakeLists.txt` lo mette in `libexec/`. Go assente o vecchio
  (`go env GOVERSION`) ferma la build in release; in debug e profile avvisa, e
  l'app gira senza. Un `go build` fallito stampa una riga `error:`.

## Guida dell'app aperta (dal 2026-12-09)

- Solo nel gateway, mai nel wrapper stdio: `app_state`, `app_screenshot`,
  `app_open_page`, `app_open_project`, `app_back`, `app_actions`,
  `app_run_action` (i comandi della voce, `voiceActionRegistryProvider`),
  `chat_send`, `chat_stop`.
- `AppControl` (`ai_assistant/mcp/app_control.dart`) è Dart puro, l'host
  Flutter è `app_control_host.dart`.
- **Una rotta nuova dell'app** va in `kAppControlRoutes` o fra le escluse: lo
  vuole un test.

## Client e ponte

- Token `bpgw_` + 32 byte; impronte in `ExtendedAppSettings.gatewayClients`, al
  gateway con `clients.set`. File in `~/.brainiac/gateway/`
  (`claude-desktop.token`, `claude-code.token`; cartella 0700, file 0600,
  scritti da `writeGatewayTokenFile`).
- Claude passa da `brainiac-gateway bridge [--token-file <file>] [--fallback
  <brainiac-mcp>]`: Claude Code col comando della card, Desktop dal `.mcpb`
  (`tool/mcpb/build.sh`, versione 1.5.0, scrive anche `.mcpb.json`; poi si
  riavvia Desktop).
- Il ponte controlla a ogni connessione che la porta sia dello stesso utente
  (uid in `/proc/net/tcp`) e riapre la sessione dopo un 404. Col gateway spento
  fa `exec` del `--fallback`, scelta che vale per tutta la sessione di Desktop;
  senza, dice il motivo vero ed esce 1.
- All'avvio l'app revoca i client della parte A e cancella `desktop.token` (dei
  ponti vecchi); la card lo dice una volta. Una registrazione `local` di Claude
  Code va tolta in ogni cartella dove era stata aggiunta.

## Sistemi

- **Linux**: completo.
- **macOS e Windows**: il bundle **non porta il binario**, quindi niente
  gateway, ponte, strada diretta dei telefoni né Landlock. Il controllo dell'uid
  e la chiusura dell'orfano usano `/proc`: portarlo lì chiede un'alternativa.

## Prove

- `gateway/gate.sh` (gofmt, vet, test -race, govulncheck);
  `test/core/gateway/`, `test/features/connections/`.
- Dal vivo: `GATEWAY_LIVE=1` (`internal/mcpfront/live_test.go`).

## Stato

- `internal/meta` tiene gli aiuti Graph per la parte B (social), bloccata: vedi
  «Limiti noti» in `run-sandbox.md`. Reel e storie escono dal modulo Dart
  `core/instagram/` (`connessioni.md`), che è in ogni pacchetto.

## Perché

- In `docs/superpowers/`: `specs/2026-11-22-go-gateway-design.md`,
  `specs/2026-12-09-app-control-mcp-design.md` (perché Dart e non un server
  Rust), `plans/2026-11-22-go-gateway.md` (parte A),
  `plans/2026-11-22-go-gateway-social.md` (parte B).
