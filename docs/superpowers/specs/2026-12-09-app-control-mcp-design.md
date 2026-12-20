# Guidare BrainiacPlus da Claude via MCP — design

Data: 2026-12-09. Richiesta dell'utente: «miglioriamo in lungo e in largo la
gestione dei movimenti in app tramite MCP, o altre tecnologie più veloci;
possiamo scrivere l'MCP in Rust?».

## Stato di partenza

Il gateway Go (`127.0.0.1:9466`) serviva 11 strumenti del cuore Dart: lettura
di progetti, chat, memoria, mappa del codice, `remember`, `enqueue_agent` in
plan mode. Nessuno guidava l'app: niente pagine, chat, pulsanti. L'input
sintetico è bloccato su GNOME Wayland e Marionette esiste solo in debug.

## Opzioni

| | Dart nel cuore, via gateway | Server Rust (rmcp) a parte | API IPC/WebSocket diretta |
|---|---|---|---|
| Latenza | 1 salto locale (HTTP → gateway → riga JSON) | 2 salti: Rust deve comunque chiedere all'app | 1 salto, ma senza MCP |
| Accesso allo stato | diretto (Riverpod, navigator) | nessuno: serve comunque un canale verso Dart | diretto |
| Sicurezza | token per client, solo loopback, Host/Origin, filtri dei segreti già pronti | da rifare tutto | da rifare tutto |
| Client | Claude Code e Desktop già collegati | nuova registrazione | nessun client MCP lo parla |
| Manutenzione | una tabella di pagine + i comandi della voce | due linguaggi in più da tenere allineati | protocollo nostro da documentare |

Il costo vero di ogni azione è dentro l'app (rifare il layout, comprimere un
PNG), non nel trasporto: Rust non accorcerebbe niente e aggiungerebbe un
processo. **Scelta: strumenti in Dart nel server MCP del cuore**, serviti dal
gateway.

## Cosa c'è

`AppControl` (`lib/features/ai_assistant/mcp/app_control.dart`, Dart puro) è
iniettato in `BrainiacMcpServer` solo da `GatewayMcpBackend`; il wrapper stdio
non lo ha e non mostra gli strumenti. L'host è
`lib/features/connections/gateway/app_control_host.dart`.

| Strumento | Cosa fa | Conferma |
|---|---|---|
| `app_state` | rotta in cima, progetto, chat (sessione, modalità, occupata), coda | — |
| `app_screenshot` | PNG dell'app (`captureAppScreen`), 320–2560 px | — |
| `app_open_page` | ogni rotta dell'app, da `kAppControlRoutes` (`AppRoutes.navigateTo`); un test vuole ogni rotta nuova lì o fra le escluse | le pagine con modifiche chiedono da sé |
| `app_back` | chiude la pagina in cima (`maybePop`) | le pagine con modifiche chiedono da sé |
| `app_open_project` | `projectOpenRequestProvider`, solo progetti noti | — |
| `app_actions` / `app_run_action` | i comandi registrati per la voce (`voiceActionRegistryProvider`) | `needsClick` → clic della persona |
| `chat_send` | `sendComposed` come dal composer, progetto e chat nuova facoltativi | in Piano/Agente → clic della persona |
| `chat_stop` | ferma risposta o compito | — |

Il clic è `askByClick`: un dialogo sul PC, «Conferma» o «Annulla»; senza risposta in
2 minuti vale no e si chiude. Ogni testo esce da `scrubOutgoing`; il fronte Go
filtra di nuovo. Lo screenshot mostra tutto ciò che è a schermo (anche un file
aperto nell'editor): lo dice la descrizione dello strumento.

## Il fronte Go (2026-12-09, seconda passata)

- Lo screenshot attraversa il gateway uguale al byte (`ImageContent`, prova
  `TestScreenshotImageReachesTheClientIntact` con 3 MiB).
- Il filtro dei segreti salta i testi senza `_` né `-` (`secretMarks`): ogni
  forma che nasconde ne ha uno, il base64 standard no. Su 3 MiB di
  screenshot il filtro passa da ~230 ms a ~30 ms.
- Un guasto del cuore (app che si chiude, errore) arriva al client come
  risultato `isError` con una frase che il modello legge, non come errore di
  protocollo; il segreto nel messaggio resta nascosto.
- Tetto di 5 minuti per chiamata (`DefaultToolTimeout`, sopra i 2 minuti del
  clic): un cuore bloccato non lascia il client appeso. Il lavoro nel cuore
  non si annulla: manca ancora un «annulla» sul canale interno.
- Una riga per chiamata in `~/.brainiac/logs/gateway.log`: strumento, client,
  millisecondi, esito; mai argomenti né risultati.

## Dopo

1. Più comandi registrati per la voce = più comandi per Claude (chat:
   modalità, nuova chat; plancia; Workspace V.3D).
2. Un'azione «leggi la pagina» (albero della semantica di Flutter) per
   trovare testo e pulsanti senza screenshot.
3. Permessi per client (Claude Code sì, Desktop solo lettura) nella card
   «Client collegati»: il cuore riceve già `client` in `mcp.tools.call`, ma
   oggi non lo usa.
4. Annullare nel cuore la chiamata che il client abbandona (notifica sul
   canale interno + `dart_mcp`).
