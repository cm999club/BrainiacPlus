---
paths:
  - "gateway/**"
  - "lib/core/gateway/**"
  - "lib/features/connections/gateway/**"
  - "lib/features/ai_assistant/mcp/**"
  - "tool/mcpb/**"
---

# Gateway

- `gateway/`, Go ≥ 1.27, sempre `GOTOOLCHAIN=local`.
- Un binario solo, `brainiac-gateway` (`cmd/`), processo figlio dell'app,
  installato in `libexec/` del bundle da `linux/CMakeLists.txt` (butta
  `GO_EXECUTABLE` dalla cache e legge `go env GOVERSION`: Go assente o < 1.27
  = in release la build si ferma, in debug e profile avvisa e l'app gira senza
  gateway; un `go build` fallito stampa una riga `error:`).
- Ascolta solo `127.0.0.1:9466` (`internal/edge`): `/health` e `/mcp`, MCP
  Streamable HTTP con l'SDK ufficiale (`internal/mcpfront`); `Host` solo
  `127.0.0.1:<porta>` (`localhost` = 421), Origin anomali rifiutati da
  `internal/edge` (`Guard`), protezione DNS-rebinding dell'SDK accesa; porta
  occupata = uscita 4, protocollo diverso = 3.
- Col cuore Dart parla JSON-RPC 2.0 su stdin/stdout, un oggetto per riga, 16
  MiB al massimo (`internal/core` ↔
  `lib/core/gateway/gateway_rpc_channel.dart`); le fixture
  `gateway/contract/*.json` sono il contratto e le leggono i test Go e Dart.
- Strumenti e risorse restano del cuore (`GatewayMcpBackend` sul
  `BrainiacMcpServer` in processo, `gateway_core_router.dart`): il gateway li
  copia una volta all'avvio.

## Guida dell'app aperta (dal 2026-12-09)

- Solo nel gateway, dove il server ha un `AppControl`
  (`ai_assistant/mcp/app_control.dart`, Dart puro; host Flutter
  `features/connections/gateway/app_control_host.dart`), ci sono anche
  `app_state`, `app_screenshot`, `app_open_page` (ogni rotta: una nuova va in
  `kAppControlRoutes` o fra le escluse, lo vuole un test), `app_open_project`,
  `app_back`, `app_actions`/`app_run_action` (i comandi della voce,
  `voiceActionRegistryProvider`) e `chat_send`/`chat_stop`; il wrapper stdio
  non li ha.
- Un comando `needsClick` e un `chat_send` in Piano o Agente aspettano il clic
  della persona (`askByClick`, no dopo 2 minuti); scelta di Dart nel gateway
  invece di un server Rust: spec `2026-12-09-app-control-mcp-design.md`.
- Ciclo di vita in `lib/core/gateway/gateway_process.dart`: acceso solo dopo
  `hello`, riavvii dopo 1·2·4·8·16 s, al sesto crash in 10 minuti si arrende;
  stdin chiuso o `shutdown` = esce entro 1 s (l'app aspetta 7 s); stderr in
  `~/.brainiac/logs/gateway.log`.
- Parte quando il registro ha almeno un client (`gatewaySyncProvider`, tenuto
  vivo dalla dashboard).

## Client

- Card «Client collegati» in Connessioni, `features/connections/gateway/`.
- Token `bpgw_` + 32 byte, l'app salva solo lo SHA-256
  (`ExtendedAppSettings.gatewayClients`, al gateway con `clients.set`); le
  uniche copie in chiaro sono i file in `~/.brainiac/gateway/`
  (`claude-desktop.token`, `claude-code.token`; cartella 0700, file 0600,
  scritti da `writeGatewayTokenFile`: temporaneo esclusivo, rename).

## Claude Code e Claude Desktop passano dal ponte

- `brainiac-gateway bridge [--token-file <file>] [--fallback <brainiac-mcp>]`:
  Claude Code col comando della card (`--token-file`, nessun token in argv),
  Desktop dal `.mcpb` (`tool/mcpb/build.sh`, versione 1.5.0, scrive anche
  `.mcpb.json`; token in `claude-desktop.token`, `desktop.token` è dei ponti
  vecchi; poi riavviare Desktop).
- Il ponte controlla a ogni connessione che la porta sia dello stesso utente
  (colonna uid di `/proc/net/tcp`), tiene viva la sessione MCP e la riapre
  dopo un 404; col gateway spento fa `exec` del `--fallback` (la scelta vale
  per tutta la sessione di Desktop) o, senza, dice il motivo vero (token
  mancante, non 0600, porta d'altri, app chiusa) ed esce 1.
- All'avvio l'app revoca i client Claude Code e Desktop della parte A
  (impronta diversa dal file nuovo), cancella `desktop.token` e la card lo
  dice una volta; una registrazione `local` di Claude Code va tolta in ogni
  cartella dove era stata aggiunta.
- Gate `gateway/gate.sh`; test Go accanto al codice; prova dal vivo
  `GATEWAY_LIVE=1` (`internal/mcpfront/live_test.go`).
- `internal/meta` tiene gli aiuti Graph sicuri per la parte B (social).
- Design: `docs/superpowers/specs/2026-11-22-go-gateway-design.md`; piani
  `docs/superpowers/plans/2026-11-22-go-gateway.md` (parte A) e
  `2026-11-22-go-gateway-social.md` (parte B).

## Porta 9466

- La **porta 9466** è del gateway Go di BrainiacPlus (in «Mappa»,
  **Gateway**), solo su `127.0.0.1`: se la tiene un altro programma il gateway
  non parte (uscita 4) e la card «Client collegati» dice «Porta 9466
  occupata»; un gateway nostro rimasto orfano si chiude dalla card
  (`closeOrphanGateway`: SIGTERM solo se `/proc/<pid>/exe` finisce in
  `/brainiac-gateway`).
