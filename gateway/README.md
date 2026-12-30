# Guida: `gateway/` (Go)

Il gateway è **un binario solo**, `brainiac-gateway`, che l'app Dart lancia
come processo figlio. Fa da bordo verso fuori (Claude Code, Claude Desktop) e
da aiutante per tre lavori che in Dart non si fanno bene: la strada diretta
WebRTC verso i telefoni, le regole Landlock dei comandi `run` e il ponte stdio
di Claude Desktop. Gli strumenti MCP **non vivono qui**: nome, schema ed esiti
arrivano dal cuore Dart, il gateway li copia all'avvio e inoltra le chiamate.

Regole e numeri (porte, uscite, limiti, scelte dell'utente) stanno in
`.claude/rules/gateway.md`. Questa guida dice dove
sta cosa nel codice e come ci si muove.

## Come si avvia, e cosa fa ogni comando

| Comando | Chi lo lancia | Cosa fa |
|---|---|---|
| `brainiac-gateway [--port 9466]` | `lib/core/gateway/gateway_process.dart` | Ascolta su `127.0.0.1:9466` (`/health`, `/mcp`), parla JSON-RPC col cuore su stdin/stdout |
| `brainiac-gateway bridge [--token-file F] [--fallback B]` | Claude Code (comando della card, `lib/features/connections/gateway/gateway_bridge_command.dart`) e Claude Desktop (`.mcpb`, `tool/mcpb/build.sh`) | Server MCP su stdio che rispecchia il gateway; senza gateway fa `exec` della riserva |
| `brainiac-gateway p2p [--port 9465]` | `lib/core/services/device_link/p2p/p2p_host.dart` | Risponde alle offerte WebRTC dei telefoni e porta ogni canale dati a `127.0.0.1:9465` |
| `brainiac-gateway landlock-abi` | `lib/features/ai_assistant/services/run_sandbox.dart` | Stampa l'ABI Landlock del kernel (0 = niente Landlock) |
| `brainiac-gateway landlock-exec --write D … -- cmd` | `run_sandbox.dart`, dentro bubblewrap | Applica le regole Landlock e poi esegue il comando; regole non applicate = uscita 126 |
| `brainiac-gateway --version` | la card «Client collegati» e i test | Stampa `Version` (`cmd/brainiac-gateway/main.go`) |

Uscite del comando principale: 0 ok, 1 errore, 2 uso sbagliato, 3 protocollo
diverso dal cuore, 4 porta occupata.

## Il percorso di una chiamata

```
Claude Code ──stdio──► bridge ──HTTP + Bearer bpgw_…──► edge.Guard ──► mcpfront ──JSON-RPC──► cuore Dart
                       (owned_dial: la porta è        (Host, Origin,    (token → client,     (gateway_core_router.dart
                        dello stesso utente?)          limiti di byte)   oscura i segreti)     → GatewayMcpBackend)
```

1. All'avvio `main.go` apre la porta (`edge.ListenLoopback`), apre il canale
   col cuore (`core.NewConn`) e chiede `hello` (`core.Hello`): protocollo
   diverso = uscita 3.
2. `mcpfront.Front.Sync` chiede al cuore `mcp.server.info`, `mcp.tools.list`
   e le risorse, e li tiene.
3. Il cuore manda i client con `clients.set` (solo impronte SHA-256 dei token,
   `internal/clients`); da lì una richiesta su `/mcp` col token giusto passa.
4. Ogni `tools/call` diventa `mcp.tools.call` verso il cuore; il risultato
   torna oscurato (`bpgw_`, token GitHub, `AGE-SECRET-KEY`, PEM) e il gateway
   notifica `client.seen` al più una volta al minuto per client.
5. `shutdown` dal cuore, o stdin chiuso, o il padre che cambia
   (`watchParent`): il server si chiude entro un secondo.

## Mappa dei file

### `cmd/brainiac-gateway/`
- `main.go` — il comando: smistamento dei sottocomandi, avvio del server,
  `hello`, `clients.set`, `shutdown`, `/health`, i codici d'uscita.
- `landlock_exec.go` — i sottocomandi `landlock-abi` e `landlock-exec`
  (flag `--write`, `--unix`, `--scope`, `--min-abi`).
- `main_test.go` — prove del processo intero (uscite, porta occupata,
  `shutdown`, MCP dietro il token).
- `rcvbuf_unix_test.go`, `rcvbuf_windows_test.go` — il buffer di lettura piccolo
  del client di prova, messo prima del connect.

### `internal/core/` — il canale col cuore Dart
- `rpc.go` — JSON-RPC 2.0, una riga per messaggio, 16 MiB al massimo,
  richieste nei due sensi (`Handle`, `HandleConcurrent`, `Call`, `Notify`).
- `hello.go` — la stretta di mano `hello` e il controllo del protocollo.
- `rpc_test.go`, `rpc_fuzz_test.go` — contratto, limiti, ordine dei messaggi,
  fuzz del lettore.

### `internal/edge/` — il bordo HTTP
- `edge.go` — solo loopback, `Guard` (Host `127.0.0.1:<porta>`, `localhost` =
  421, Origin anomali rifiutati), limiti di corpo e intestazioni, tempi di
  scrittura.
- `edge_test.go`.

### `internal/clients/` — chi può entrare
- `registry.go` — registro dei client e verifica del token presentato contro
  l'impronta mandata dal cuore.
- `registry_test.go` — legge anche la fixture `contract/clients.set.json`.

### `internal/mcpfront/` — il server MCP
- `front.go` — Streamable HTTP con l'SDK ufficiale; strumenti e risorse
  copiati dal cuore, inoltro delle chiamate, oscuramento dei segreti, log
  delle chiamate senza argomenti né risultati.
- `front_test.go`, `call_test.go` — prove col cuore finto.
- `live_test.go` — prova dal vivo con un client vero (`GATEWAY_LIVE=1`).

### `internal/bridge/` — il ponte di Claude Desktop e Claude Code
- `bridge.go` — server MCP su stdio: rispecchia il gateway o fa `exec` della
  riserva; la scelta si prende una volta, all'avvio.
- `owned_dial.go` — ogni connessione nuova verso la porta controlla, in
  `/proc/net/tcp`, che dall'altra parte ci sia lo stesso utente.
- `token_open_unix.go` — apre il file del token senza seguire link.
- `token_open_other.go` — fuori da unix (Windows) rifiuta il token: il
  controllo delle ACL non è ancora scritto.
- `bridge_test.go`, `token_open_unix_test.go`, `token_open_other_test.go`.

### `internal/p2p/` — la strada diretta coi telefoni
- `p2p.go` — `Answerer`: risponde alle offerte WebRTC (pion, solo STUN) e
  collega ogni canale dati alla porta dei telefoni; il canale «boot» no.
- `run.go` — il protocollo a righe JSON su stdin/stdout del sottocomando.
- `p2p_test.go`.

### `internal/landlock/` — il secondo muro dei comandi `run`
- `landlock.go` — `Policy` e il piano delle regole secondo l'ABI del kernel.
- `landlock_linux.go` — le chiamate di sistema; `landlock_other.go` — fuori
  da Linux non c'è, e chi chiama non esegue il comando.
- `landlock_test.go`, `landlock_linux_test.go`.

### `internal/meta/` — aiuti per la Graph API di Meta (parte B, ancora ferma)
- `graph.go` — client con timeout ed errori che non contengono segreti.
- `graph_test.go`.

### `contract/` — il contratto col cuore
Fixture JSON lette **sia dai test Go sia da quelli Dart**: `hello.request.json`,
`hello.response.json`, `clients.set.json`, `mcp.server.info.json`,
`mcp.tools.list.response.json`, `mcp.tools.call.json`,
`error.unknown_method.json`, `pem_cases.json`. Un messaggio nuovo fra i due
lati = una fixture nuova, letta da entrambi.

## Il lato Dart, per orientarsi

| File | Ruolo |
|---|---|
| `lib/core/gateway/gateway_process.dart` | Avvia, riavvia (1·2·4·8·16 s) e ferma il processo |
| `lib/core/gateway/gateway_rpc_channel.dart` | L'altro capo di `internal/core` |
| `lib/core/gateway/gateway_core_router.dart` | Le richieste del gateway al cuore (`mcp.*`, `client.seen`) |
| `lib/core/gateway/gateway_mcp_backend.dart` | Strumenti e risorse del cuore, come li vede il gateway |
| `lib/core/gateway/gateway_client.dart`, `gateway_token_file.dart` | Client, token `bpgw_`, file in `~/.brainiac/gateway` |
| `lib/features/connections/gateway/` | La card «Client collegati» e la guida dell'app aperta (`app_control_host.dart`) |

## Lavorarci

```bash
gateway/gate.sh                    # gofmt, vet, test -race, govulncheck
cd gateway && GOTOOLCHAIN=local go test ./internal/bridge/ -run Fallback
GATEWAY_LIVE=1 go test ./internal/mcpfront/ -run Live   # dal vivo
```

- Sempre `GOTOOLCHAIN=local`, Go ≥ 1.27.
- Dipendenze: senza chiedere solo `golang.org/x/*` e l'SDK MCP ufficiale con
  le sue; ogni altra si chiede (`.claude/CLAUDE.md`, «Sicurezza e file locked»).
- stdout del comando principale e del ponte è un canale di protocollo: i log
  vanno **solo** su stderr, e un token non ci finisce mai.

## Per approfondire

- Design: `docs/superpowers/specs/2026-11-22-go-gateway-design.md`
- Piani: `docs/superpowers/plans/2026-11-22-go-gateway.md` (parte A),
  `docs/superpowers/plans/2026-11-22-go-gateway-social.md` (parte B)
- Collegare Claude Code e Desktop: `docs/mcp-server.md`
- Strada diretta coi telefoni: `docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md`
