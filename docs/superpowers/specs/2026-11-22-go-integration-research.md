# Go in BrainiacPlus — ricerca e proposta

Data: 2026-11-22. Stato: **bozza di ricerca, aspetta le scelte dell'utente.** Niente
codice di prodotto prima del suo ok; uno spike usa e getta solo con un sì esplicito.

Risposte dell'utente finora: **D1** (cosa si aspetta da Go) = «librerie dell'ecosistema»,
«prestazioni e leggerezza», «un backend vero»; non «servizi sempre accesi». La risposta ha
cambiato la raccomandazione: vedi «Raccomandazione» e l'opzione 6. **D2** (per chi è il
backend, per primo) = «Claude Code e agenti» e «social Facebook/Instagram»; poi, se
conviene, telefono e iPhone; e «procedi a creare un piano super dettagliato». Vale come
approvazione dell'opzione 6. Il design del gateway sta in
`2026-11-22-go-gateway-design.md`.

Origine: la richiesta dell'utente, passata da DEV B+ a questa sessione (worktree
`claude/ecstatic-bartik-41c1aa`, base `main` 8ef33970), testuale: «VORREI CHE
RICONSIDERASSI LO SVILUPPO E LINTEGRAZIONE FULL DI GO NELL'APPLICATIVO BRAINAICPLUS ; CHE
NE DICI ? AVVIA UNA SESSIONE DI RICERCA ESVILUPPO AL GIORNO D'OGGI E CON PROIEZIONE FUTURA
DI QUANTO POSSA ESSERE UTILE AVERLO INTEGRATO NELL'APPPLICAITVO».

Precedente: l'ADR-0001 (`docs/architecture/adr/0001-backend-consolidation-supabase.md`,
2026-07-08) ha scelto «nessun backend generale, Go ridotto al solo proxy Meta». Questa
ricerca la riapre con i fatti di novembre.

Le scelte segnate *(scelta mia)* le ho prese io; le decisioni che spettano all'utente
sono raccolte in «Decisioni per l'utente».

## 1. In breve

- **Oggi Go è un'isola.** `go_backend/` ha 466 righe di prodotto e 710 di test. Nessun
  codice vivo dell'app lo chiama, l'app non lo avvia e il bundle installato non lo
  contiene. Il dominio che serviva (Facebook) è passato altrove.
- **Il guadagno che di solito si attribuisce a Go viene dal processo separato, non dal
  linguaggio.** Servizi che restano accesi, supervisione dei processi, leggerezza: li dà
  anche un eseguibile Dart compilato. Misurato oggi su questa macchina: il backend Go sta
  a 13,5 MB di memoria a riposo, il server MCP di BrainiacPlus compilato con
  `dart compile exe` a 9,2 MB.
- **Il cuore dell'app è Dart.** La sola coda degli agenti si porta dietro 159 file e
  59.885 righe. Un processo separato in Go che facesse girare gli agenti vorrebbe dire
  riscriverli; uno in Dart li riusa, staccando 10 file da Flutter.
- **L'ecosistema Go entra già, e bene, come binari di terzi**: Ollama, Tailscale, presto
  PinchTab. Per usarli non serve Go nel repository.
- **Dove Go è davvero avanti è il bordo di rete.** L'SDK MCP ufficiale per Dart
  (`dart_mcp` 0.5.2, l'ultima) parla solo stdio e protocolli fino al 2025-11; quello per
  Go (v1.7.0) ha HTTP, OAuth e il protocollo 2026-07-28. Lo stesso vale per WebRTC
  (pion) e per i server HTTP e TLS esposti alla rete.
- **Raccomandazione, dopo la risposta a D1:** niente integrazione piena, ma un **gateway
  Go al bordo con il cuore in Dart** (opzione 6). È un processo figlio dell'app, l'unica
  faccia di rete verso Claude Code, gli altri agenti e, più avanti, il telefono e il web;
  la logica resta in Dart. Si fa a tappe, e la prima è uno spike che decide se andare
  avanti. Il vecchio codice Facebook si ritira. La leggerezza non è un motivo per Go: lo
  dicono le misure.

## 2. Oggi: cosa c'è di Go

### 2.1 `go_backend/`

| file | righe | cosa fa |
|---|---|---|
| `main.go` | 66 | Gin: `/health` e le rotte Facebook. Ascolta su `HOST:PORT` (default `127.0.0.1:8080`) e carica `.env` con godotenv. |
| `routes/facebook.go` | 125 | `POST /api/facebook/auth`, `GET /api/facebook/pages` (token nell'header `X-Facebook-Token`), `POST /api/facebook/post`. |
| `services/facebook.go` | 227 | Graph API v18.0: verifica del token con `debug_token`, utente, pagine, pubblicazione. Timeout di 15 s, segreti tolti dai messaggi d'errore. |
| `models/facebook.go` | 48 | Tipi JSON. |
| `*_test.go` (3 file) | 710 | 33 test. |

Dipendenze: `gin-gonic/gin` v1.10.0 e `joho/godotenv` v1.5.1, più 27 indirette (fra cui
`golang.org/x/net` v0.25.0 e `golang.org/x/crypto` v0.23.0). `go.mod` dichiara `go 1.21`.

Gate, eseguito oggi offline (`GOTOOLCHAIN=local GOPROXY=off`, nessun download):
`gofmt -l .` non trova niente, `go vet ./...` è pulito, `go test ./...` è verde.
Copertura: `routes` 92,9 %, `services` 91,9 %, pacchetto `main` 27,8 % (non copre
`main()`), `models` senza test.

Non fatto: il JWT di sessione (resta un TODO commentato), lo spostamento sulla 8090 e
l'URL del backend come impostazione, previsti dall'ADR-0001.

### 2.2 Chi lo chiama dall'app

Il grafo (`graphify explain`) e la ricerca testuale dicono la stessa cosa: nessuno.

- `lib/core/network/api_client.dart` (`ApiClient`, `FacebookAuthService`, base
  `http://localhost:8080`) lo importa solo `lib/features/settings/controllers/auth_service.dart`,
  che nessuno importa. Codice morto, già elencato in «Debito noto».
- `lib/features/automation/screens/facebook_automation_test_screen.dart` (URL
  `http://localhost:8080`): la rotta `/automation/facebook-test` è registrata in
  `lib/routes/app_routes.dart`, ma nessun codice ci naviga. È fra i file «legacy» di
  `test/features/automation/automation_guards_test.dart`.
- `lib/features/automation/services/facebook_automation_simulator.dart`: non lo importa
  nessuno.
- Gli altri riferimenti alla 8080 sono avvisi, non chiamate: `custom_endpoint_check.dart`
  avvisa che la 8080 è del backend e del container, `port_allocator.dart` la tiene
  riservata, `nullmotion_setup.dart` e `dedicated_chrome.dart` la citano nei commenti.
  `safety_agent.dart` e `agent_tool_executor.dart` proteggono `go_backend/.env`.
- Fuori dall'app lo avviano a mano tre script: `scripts/start-with-gpu.sh`,
  `scripts/brainiac-dashboard.py` e `scripts/test_facebook_interactive.sh` (quest'ultimo
  con un percorso assoluto di un'altra macchina).

### 2.3 Impacchettamento e porta

- Il bundle installato (`~/.local/opt/brainiac_plus`, 48 MB) contiene `brainiac_plus`,
  `data/` e `lib/`: `libapp.so`, i plugin e `libsqlite3.so`, che arriva da un build hook.
  **Nessun binario Go.**
- La porta 8080 è contesa col container Docker `llamacpp` (CLAUDE.md, «Fatti non
  deducibili dal codice») e con `graphify-mcp` in HTTP. Anche llama-swap, se mai
  arrivasse, parte sulla 8080. In questo momento è libera: né il container né il backend
  sono accesi.

### 2.4 Il dominio Facebook e Instagram oggi

- I «Servizi collegati» sono stati tolti il 2026-10-01. Da allora il client Dart del
  backend è morto.
- L'accesso a Instagram e Facebook che si usa davvero è un server MCP in Python fuori dal
  repository (`~/ai/instagram-mcp/server.py`, sola lettura), collegato a Claude Code e non
  all'app.
- Fino al 2026-08-24 i segreti dell'app Meta stavano in `go_backend/.env.example`: sono
  nella storia git e vanno ruotati (lo dice già il file). Nel checkout principale esiste
  ancora `go_backend/.env`, gitignorato e protetto: non l'ho letto.

### 2.5 Toolchain

- Sulla workstation c'è Go **1.23.5**, installato in `~/go`, che fa anche da `GOPATH`
  (ogni comando avvisa «GOPATH set to GOROOT has no effect»). Go 1.27 è uscito il
  2026-08-19. Ogni rilascio è supportato finché non escono i due successivi: oggi sono
  supportati solo la 1.26 e la 1.27. La 1.23 non riceve correzioni di sicurezza da agosto
  2025.
- Il default è `GOTOOLCHAIN=auto`: un `go.mod` che chiede una versione più nuova fa
  scaricare la toolchain da `proxy.golang.org`. È già successo il 2026-11-21 col sorgente
  di PinchTab: Go 1.26.0 in `~/go/pkg/mod` (240 MB più uno zip di 71,5 MB). Si toglie solo
  con l'ok dell'utente.

### 2.6 Go che gira già sulla macchina, senza Go nel repository

- **Ollama**, servizio di sistema `ollama.service`, scritto in Go.
- **Tailscale** (`tailscaled`, attivo). La porta 9465 del telefono ascolta già anche
  sull'indirizzo della tailnet, oltre a LAN e loopback: il telefono fuori casa raggiunge il
  PC grazie al sistema, non all'app.
- **PinchTab** (spec `2026-11-22-browser-motori-riserva-design.md`): binario Go fissato
  alla v0.15.2 con SHA-256, processo figlio della sessione, HTTP su loopback con token.

## 3. Il lato Dart, per confronto

- `lib/`: 1.041 file, 317.578 righe. `test/`: 1.122 file, 415.877 righe. Il Go di
  prodotto è circa lo 0,15 % di `lib/`.
- Un processo separato in Dart puro esiste già: il server MCP di BrainiacPlus
  (`tool/brainiac_mcp_server.dart`, 73 file e 23.679 righe con le dipendenze), compilato
  con `dart compile exe` da `tool/mcpb/build.sh`. Una guardia,
  `test/tool/pure_dart_closure_test.dart`, impedisce che la sua catena di import arrivi a
  Flutter.
- I build hook, stabili da Dart 3.10 (novembre 2025), sono già in uso: `libsqlite3.so` del
  pacchetto `sqlite3` arriva così nel bundle. È anche la strada per una libreria nativa
  scritta in Go.
- `dart compile exe` produce un binario unico e compila anche per Linux arm64 da un'altra
  macchina (il sistema di destinazione è solo Linux).

### 3.1 Misure di oggi

Stessa macchina, processi a riposo.

| processo | binario | memoria (RSS) | thread |
|---|---|---|---|
| backend Go (Gin), `go build` | 12,9 MB (8,9 MB con `-s -w`) | 13,5 MB; 15,4 MB dopo 200 richieste | 9 |
| server MCP di BrainiacPlus, `dart compile exe` | 8,5 MB | 9,2 MB | 3 |
| app BrainiacPlus (Flutter, con la GUI) | `libapp.so` 23 MB + motore 17 MB | 433 MB | — |
| PinchTab, bridge e adattatore MCP (Go), in lavoro | 28,7 MB | 102 + 31 MB | — |
| Playwright MCP e Chrome DevTools MCP (Node), in lavoro | — | 233 e 338 MB | — |

Le righe di PinchTab e dei server Node vengono dalla nota di valutazione del 21 novembre.
A questa scala la memoria la fanno la GUI e Node, non la scelta fra Dart e Go.

### 3.2 Quanto codice si porta dietro ogni componente

Chiusura degli import, misurata con uno script in sola lettura: i file Dart che un
componente raggiunge, e quanti di questi importano Flutter.

| componente | file | righe | file che toccano Flutter |
|---|---|---|---|
| coda degli agenti (`background_agent_queue.dart`) | 159 | 59.885 | 10 |
| sessioni dati del telefono (`phone_session_api.dart`) | 77 | 24.656 | 2 (`dart:ui`) |
| `DeviceLinkServer` | 6 | 2.609 | 0 |
| client MCP (`mcp_client.dart`) | 4 | 818 | 0 |
| scheduler (`task_scheduler_service.dart`) | 3 | 711 | 1 (riverpod) |

I 10 file della coda: `flutter_riverpod` in `background_agent_queue.dart`,
`gh_client.dart`, `project_repo.dart`, `toolchain_probe.dart`; `flutter/foundation.dart`
in `atomic_file.dart`, `inference_activity.dart`, `ollama_service.dart`,
`mcp_registry.dart`; `dart:ui` in `logo_raster.dart` e `project_identity_service.dart`.

Vuol dire: un processo separato **in Dart** può portarsi dietro il cuore dell'app con un
lavoro piccolo e misurabile. Uno **in Go** dovrebbe riscriverlo.

## 4. Vincoli

- **Solo loopback** per gli endpoint AI e per i servizi, per scelta dell'utente.
  L'eccezione voluta è la 9465 del telefono, solo TLS, su LAN e tailnet. Ogni processo
  nuovo ascolta su `127.0.0.1` o su un socket Unix con permessi 0600, e chiede un token.
- **La GPU regge una inferenza per volta.** Un linguaggio più veloce non aumenta il
  lavoro fatto: il collo di bottiglia è la GPU.
- **Linux è la piattaforma primaria, Android la secondaria.** Il telefono è un'estensione
  del desktop: «il cervello e i file restano sul PC» (roadmap mobile, 2026-10-25).
- **Installazione:** build release più rsync in `~/.local/opt/brainiac_plus`. Un secondo
  binario va costruito, copiato, avviato e aggiornato insieme all'app.
- **Dipendenze:** le regole di `.claude/CLAUDE.md` parlano di pub.dev. Per Go non esiste
  un «publisher verificato»: servirebbe una regola gemella per `go.mod` (licenza,
  manutenzione, `govulncheck`).
- **File bloccati:** `go_backend/.env`, `lib/main.dart`, `android/app/`. gomobile e i
  plugin nativi Android toccano `android/`: si chiede prima. Avviare un processo
  all'avvio dell'app può farlo un provider, senza toccare `lib/main.dart`, ma va
  verificato prima di contarci.

## 5. La domanda vera: processo separato o linguaggio

Le strade possibili stanno su due assi:

| | dentro l'app | processo separato |
|---|---|---|
| **Dart** | oggi | eseguibile Dart compilato (come `brainiac-mcp`) |
| **Go** | libreria Go via `dart:ffi` | processo Go nostro, oppure binario Go di terzi |

Guadagni che vengono dal **processo separato**, in qualunque linguaggio:

- sopravvive a un crash o a un riavvio della GUI;
- può partire con la sessione (`systemd --user`) e fare il lavoro pianificato ad app
  chiusa;
- può essere l'unico proprietario della GPU e delle porte, anche per client che non sono
  l'app (Claude Code, script, il telefono).

Guadagni che vengono da **Go**:

- librerie che Dart non ha o ha più acerbe: pion/webrtc, tsnet di Tailscale, go-landlock,
  chromedp, l'SDK MCP ufficiale (v1.7.0, protocollo 2026-07-28), le API Go di Ollama;
- controllo fine dei processi figli con `SysProcAttr`: gruppo di processi, `Pdeathsig`,
  credenziali, namespace. `dart:io` non lo offre; oggi l'app usa
  `bwrap --die-with-parent` per gli script MCP (`mcp_script_sandbox.dart`);
- binari statici e cross-compilazione semplice;
- una toolchain con race detector, fuzzing e `govulncheck`.

Costi del **processo separato**: un protocollo fra app e processo, versionato; il ciclo di
vita (chi avvia chi, chi spegne, aggiornamenti allineati); un'altra superficie da
proteggere.

Costi di **Go**: due linguaggi da mantenere, descritti in «Proiezione a 6–24 mesi».

## 6. I candidati, uno per uno

### 6.1 Un processo separato per i servizi a lunga vita

**a) Supervisione dei motori AI.** Oggi `LocalServerControl` lancia `qwenctl` e
`rizzoctl`, `Ds4ControlService` lancia `ds4ctl`, Ollama passa da
`pkexec systemctl`. Le regole («un modello grande per GPU») stanno negli script bash. I
motori sono già processi a sé, con i loro log: l'app li comanda e basta. llama-swap (Go,
un binario e un file YAML) fa da router OpenAI che accende e spegne i modelli per nome, ma
la regola della GPU e la riserva le tiene già l'app, e parte sulla 8080. **Verdetto: no.**

**b) Collegamento col telefono (9465).** `DeviceLinkServer` è Dart puro: TLS, pinning,
invito monouso, 2.609 righe con le dipendenze. Le sessioni dati però chiamano
`PhoneSessionApi`, che si porta dietro chat, progetti, skill e automazioni (77 file,
24.656 righe). Un server separato terrebbe il telefono collegato ad app chiusa, ma per
rispondere servirebbe comunque la logica che vive nell'app. Oggi «Esci» taglia fuori il
telefono e il dialogo di chiusura lo dice: è una scelta progettata. In Go sarebbe un terzo
linguaggio sullo stesso protocollo, oggi condiviso fra Dart e Swift con fixture JSON.
Nota: `DeviceLinkServer` nasce in un provider (`device_link_providers.dart`) e non apre
isolate propri, quindi gira nell'isolate principale dell'app, lo stesso dell'interfaccia.
**Verdetto: da solo, no. Dentro un gateway (opzione 6) solo in una tappa tarda, dopo che
le prime hanno mostrato il guadagno.**

**c) Gateway MCP.** Il client MCP è Dart (`dart_mcp` `^0.5.2` più 818 righe nostre), con
la fiducia per server e il filtro delle app Craft a ogni chiamata. Il server MCP di
BrainiacPlus è un eseguibile stdio che il client (Claude) lancia come figlio: legge i
file dell'app e lascia le richieste in una coda di file (`mcp-spool`) che l'app svuota.
Non vede l'app viva, e il `.mcpb` è una fotografia da ricostruire a ogni cambio.

Le librerie:
- `dart_mcp` 0.5.2 (labs.dart.dev) è l'ultima versione: solo stdio, protocolli fino al
  2025-11;
- in Dart, pacchetti della comunità come `mcp_server` e `mcp_client` 3.x (publisher
  verificato makemind.dev, MIT) arrivano a Streamable HTTP, OAuth 2.1 e al protocollo
  2026-07-28, ma sono poco usati (meno di 5.000 download);
- in Go l'SDK ufficiale è stabile dalla v1.0 ed è alla v1.7.0, con HTTP, OAuth e il
  protocollo 2026-07-28.

**Verdetto: qui Go dà un guadagno vero, se si vuole un backend per gli agenti. Vedi
l'opzione 6.**

**d) Indicizzazione dei file.** `source_graph` gira in un isolate, graphify (Python) dà i
simboli, `du` e `git status` passano in coda per la plancia. Un indice sempre aggiornato
ad app chiusa (inotify) è possibile; fsnotify, bleve e zoekt in Go sono ottimi. Ma
l'indice lo interroga l'agente, che è Dart, e le misure delle fasi F3–F7 del grafo non
indicano il linguaggio come collo di bottiglia. **Verdetto: no.**

**e) Scheduler.** `task_scheduler_service.dart` (cron) vive dentro l'app, tenuto vivo da
`dashboard_screen.dart`: ad app chiusa le automazioni pianificate non partono. Il bisogno
è reale se l'utente lo vuole. Però un'automazione esegue un agente, e l'agente è Dart.
Esiste anche una strada senza processo fisso: un timer `systemd --user` che lancia un
eseguibile Dart «esegui l'automazione X». **Verdetto: nessun vantaggio da Go; la
risposta, se serve, è Dart.**

**f) Un cancello unico per la GPU** *(idea mia, da misurare)*. `InferenceGate` e
`InferenceActivity` vedono solo il traffico dell'app: uno script o un altro client possono
parlare ai motori nello stesso momento. Un proxy loopback unico davanti ai motori darebbe
una coda sola e una misura dei token al secondo per tutti. Andrebbe d'accordo con la
riserva e i parametri per tentativo che l'app applica (`request_mapper.dart`) solo se lo
si progetta con loro. **Verdetto: prima contare quante volte succede; il linguaggio è
indifferente.**

### 6.2 Go dentro l'app via `dart:ffi`

Come funziona: `go build -buildmode=c-shared` produce una `.so`; un build hook
(`hook/build.dart`) lancia `go build` e dichiara la libreria; Dart la chiama con `@Native`.
I precedenti sono client VPN in Flutter come FlClash, Hiddify e Singcast, il cui prodotto
è una libreria Go (mihomo, sing-box): la usano via FFI o come processo separato, secondo
la piattaforma (Singcast, per esempio, sul desktop la tiene in un processo a parte). Ci
sono anche pacchetti come `tsnet_flutter` e `tailscale`, che portano tsnet nell'app.

Pro:
- nessun protocollo fra processi; un solo artefatto installato, come `libsqlite3.so`
  oggi.

Contro:
- **un solo runtime Go per processo** è supportato: due pacchetti che portano ognuno il
  suo Go (domani, per esempio, `tsnet_flutter` e una libreria nostra) non lo sono;
- il runtime Go installa i suoi gestori dei segnali nel processo della GUI;
- la libreria non si scarica (`dlclose` non è possibile): un errore fatale in Go fa
  cadere l'app intera;
- ogni build chiede la toolchain Go, anche sul runner macOS di
  `.github/workflows/macos-build.yml`;
- l'interfaccia C va scritta a mano: stringhe, memoria, chiamate fra thread;
- per Android serve la cross-compilazione CGO con l'NDK.

**Verdetto: no.** Oggi nessun caso d'uso. Resta la strada giusta solo se un giorno serve
una libreria Go **dentro** il processo e un processo separato non va bene.

### 6.3 gomobile per il telefono Android

`gomobile bind` produce un AAR. Il guadagno sarebbe condividere un nucleo Go fra PC e
telefono, ma il telefono è un client sottile per scelta: non c'è un nucleo da condividere.

Contro:
- `golang.org/x/mobile` è ancora un progetto `x/`, sperimentale;
- l'allineamento alle pagine da 16 KB di Android chiede flag del linker a mano
  (`-Wl,-z,max-page-size=16384`), secondo una guida di terzi;
- tocca `android/`: file bloccati e plugin nativo, si chiede prima;
- per iOS servirebbe un xcframework dentro la build SwiftPM di xtool, che oggi è semplice.

**Verdetto: no.**

### 6.4 Lasciarlo com'è

Pro: zero lavoro; il codice Facebook, già irrobustito, resta pronto.

Contro:
- la documentazione descrive un backend che non lavora: il paragrafo di testa di
  `.claude/CLAUDE.md`, il paper tecnico (sezione «Backend Go»), `GO_BACKEND_GUIDE.md`
  (cita `ollama.go` e `auth.go`, che non esistono più);
- un gate Go da tenere verde su codice che nessuno usa;
- una toolchain da aggiornare per niente;
- la 8080 presentata all'utente come «porta del backend Go»;
- un file protetto, `go_backend/.env`, con segreti vecchi.

**Verdetto:** è quello che succede se non si decide, e chiede un po' di attenzione ogni
mese.

### 6.5 Toglierlo

Cosa: rimuovere il codice di `go_backend/`, che resta nella storia git; il codice morto
Dart che lo chiamava; le voci degli script e la documentazione che lo descrive. La
riserva della 8080 resta, perché la porta è anche del container `llamacpp`.

Pro: un linguaggio, un gate; la documentazione torna a dire il vero.

Contro:
- chiede l'ok dell'utente (regola delle rimozioni e «Debito noto»);
- se domani servisse un proxy Meta, andrebbe recuperato dalla storia git o riscritto (la
  lettura oggi la copre il server MCP in Python).

### 6.6 Go come binari di terzi

Succede già con Ollama, Tailscale e PinchTab. Altri candidati visti: llama-swap (router
dei modelli), landrun (sandbox con Landlock; ma bwrap c'è già e si usa), server MCP in Go
della comunità.

**Verdetto: sì.** È la forma in cui Go conviene oggi. Serve una regola scritta, presa
dalla spec di PinchTab (vedi «Piano a tappe»).

## 7. Le opzioni

| | cosa | lavoro iniziale | costo ricorrente | cosa abilita |
|---|---|---|---|---|
| **1. Com'è** | niente | nullo | toolchain, gate, documenti da tenere allineati | niente |
| **2. Ritiro + binari di terzi** | togliere `go_backend/` e il codice morto; regola per i binari Go | una PR piccola | nessuno | chiarezza; Go dell'ecosistema via binari |
| **3. Opzione 2 + processo di servizio in Dart** | un eseguibile Dart compilato, avviato con la sessione, che tiene scheduler, coda e telefono | spike di un giorno, poi alcune settimane | un secondo artefatto e un protocollo, ma un linguaggio solo | automazioni e telefono ad app chiusa; GUI riavviabile senza perdere il lavoro |
| **4. Go pieno** | un processo Go che prende supervisione, telefono, scheduler, gateway MCP e cancello GPU; l'app diventa la sua interfaccia | mesi | due linguaggi per sempre | librerie Go subito; nucleo distribuibile come binario statico |
| **5. Go nei processi** | FFI sul PC, gomobile sul telefono | settimane di infrastruttura | due linguaggi, rischio di crash nella GUI | niente, oggi |
| **6. Gateway Go al bordo, cuore Dart** | un processo Go figlio dell'app, unica faccia di rete verso agenti, telefono, web; la logica resta in Dart | spike di 1–2 giorni, poi settimane per tappa | due linguaggi, ma Go confinato al bordo; un protocollo interno | MCP via HTTP con l'SDK ufficiale; un contratto solo per tutti i client; più avanti WebRTC |
| **7. Backend in Dart dentro l'app** | lo stesso contratto dell'opzione 6, servito dall'app stessa | settimane | un linguaggio; un pacchetto MCP della comunità | un backend vero senza secondo linguaggio, con librerie più acerbe |

### Opzione 1 — Com'è

Vedi 6.4.

### Opzione 2 — Ritiro di `go_backend/`, Go solo come binari di terzi

- **Pro:** un linguaggio, un gate, documentazione che dice il vero; il conflitto sulla
  8080 resta solo fra il container e chi lo nomina; Go dell'ecosistema usabile senza
  toolchain nel repository.
- **Contro:** la rimozione chiede l'ok; il proxy Meta, se servisse, va recuperato dalla
  storia.
- **Rischio:** basso; un tag sul commit prima della rimozione lo rende reversibile con un
  comando *(scelta mia)*.

### Opzione 3 — Opzione 2 più un processo di servizio in Dart

- **Pro:** riusa il cuore dell'app (vedi 3.2: 10 file da staccare da Flutter per la coda,
  2 per il telefono); un linguaggio solo; i test esistenti restano validi; il modello c'è
  già (`brainiac-mcp` e la sua guardia).
- **Contro:** un protocollo fra app e processo da progettare e versionare; il ciclo di
  vita (unità `systemd --user`, aggiornamenti allineati, cosa succede con due versioni
  diverse); cambia il significato di «Esci», oggi progettato per tagliare fuori il
  telefono; un'altra superficie in ascolto (socket Unix 0600 con token).
- **Rischio:** medio. Va fatto solo se l'utente vuole davvero servizi ad app chiusa.

### Opzione 4 — Integrazione piena in Go

- **Pro:** librerie Go subito (SDK MCP, pion, tsnet, chromedp); un nucleo senza GUI
  distribuibile come binario statico; supervisione dei processi più fine.
- **Contro:**
  - il primo servizio Go con un guadagno visibile **non esiste senza riscrivere
    l'agente**: ad app chiusa lo scheduler Go potrebbe solo avviare l'app, e il telefono
    otterrebbe solo un «il PC c'è»;
  - riscrivere la coda degli agenti vuol dire circa 60.000 righe Dart più i loro test, e
    la logica delle sessioni del telefono altre 25.000;
  - ogni funzione che attraversa interfaccia e nucleo cambia in due linguaggi più un
    protocollo; servono test di contratto fra Dart e Go;
  - due artefatti da costruire, installare e aggiornare allineati;
  - toolchain e regola delle dipendenze in più (vedi «Proiezione a 6–24 mesi»).
- **Rischio:** alto, per un guadagno che oggi non si vede.

### Opzione 5 — Go dentro i processi

Vedi 6.2 e 6.3. Nessun caso d'uso oggi, e il prezzo è un rischio in più per la GUI.

### Opzione 6 — Gateway Go al bordo, cuore Dart

Aggiunta dopo la risposta a D1 («librerie dell'ecosistema», «un backend vero»).

**Cosa.** Un processo Go, `brainiac-gateway` (nome provvisorio). L'app lo avvia come
processo figlio e lo spegne con sé, come farà con PinchTab; se l'app cade, il gateway se
ne accorge da solo (il suo stdin si chiude) ed esce. È l'unica faccia di rete di
BrainiacPlus verso gli altri client:
- Claude Code e gli altri agenti, con MCP via Streamable HTTP (SDK ufficiale);
- il telefono, in una tappa tarda;
- un'interfaccia web o altri PC, se e quando serviranno.

La logica resta in Dart. Il gateway inoltra le richieste al cuore dell'app su un solo
canale interno (socket Unix 0600, JSON-RPC), con gli stessi metodi del protocollo del
telefono (`chats.list`, `chat.read`, `skills.get`…) e le stesse barriere
(`ChatScopeGate`, `ComposeOrigin`, `canRunAgent`). Fuori dalla macchina il gateway
ascolta solo dove ascolta oggi il telefono (LAN e tailnet, solo TLS); tutto il resto
solo su loopback, con un token per client.

**Pro:**
- le librerie Go dove contano: l'SDK MCP ufficiale (HTTP, OAuth 2.1, protocollo
  2026-07-28); più avanti pion/webrtc, se serve audio dal vivo col telefono;
- `net/http` e `crypto/tls` maturi per una porta esposta alla LAN e alla tailnet, e il
  fuzzing (`go test -fuzz`) sul codice che legge i messaggi da fuori;
- un «backend vero»: un contratto solo per tutti i client, oggi divisi fra la 9465 del
  telefono e un eseguibile stdio con una coda di file;
- Claude e gli altri agenti parlano con l'app viva, non con una fotografia;
- la rete non aspetta l'interfaccia: oggi `DeviceLinkServer` gira nello stesso isolate
  della GUI;
- Go fa il lavoro che sa fare meglio; il cuore non si riscrive.

**Contro:**
- due linguaggi, anche se Go sta solo al bordo: toolchain, gate, regola delle dipendenze
  per `go.mod`, aggiornamenti due volte l'anno;
- un protocollo interno da versionare, con fixture condivise fra Dart, Go e Swift;
- impacchettamento: la release deve compilare il gateway e metterlo nel bundle, quindi la
  toolchain Go serve a ogni build di release;
- un processo in più (circa 15 MB) e, finché il telefono resta su `DeviceLinkServer`, due
  bordi di rete da proteggere;
- spostare il telefono nel gateway vuol dire riscrivere in Go l'appaiamento, il TLS con
  pinning e l'audio (oggi 2.609 righe Dart provate): è la tappa più rischiosa.

**Costo:** uno spike di 1–2 giorni; poi settimane per l'MCP via HTTP; il telefono dopo,
solo se le tappe prima convincono. **Rischio:** medio, contenuto dalle tappe: ognuna si
ferma se non mostra il guadagno.

### Opzione 7 — Lo stesso backend, in Dart dentro l'app

**Cosa.** Il contratto dell'opzione 6, servito dall'app: `DeviceLinkServer` diventa il
server di tutti i client, l'MCP via HTTP arriva con un pacchetto della comunità
(`mcp_server` 3.x) o scritto a mano.

**Pro:** un linguaggio solo; nessun processo né passo di release in più; niente
protocollo interno.

**Contro:** le librerie sono più acerbe (il pacchetto MCP con HTTP è poco usato, e per
WebRTC c'è solo un plugin nativo); il lavoro di rete resta nel processo della GUI, a meno
di spostarlo in un isolate, che però non condivide lo stato con il resto dell'app.

**Costo:** settimane, come l'opzione 6, meno lo spike e l'impacchettamento.
**Rischio:** basso-medio.

## 8. Raccomandazione

### Prima della risposta a D1

Opzione 2 subito; opzione 3 solo per servizi vivi ad app chiusa; opzione 4 no. Le
ragioni contro l'integrazione piena restano valide:

1. Go oggi non ha chiamanti né ruolo: il suo dominio è passato altrove.
2. Il cuore dell'app è Dart; un processo separato in Go non lo può usare.
3. A questa scala Go non risparmia memoria (misure in 3.1), e la GPU, non la CPU, decide
   la velocità.
4. Molto dell'ecosistema Go si usa già come binari di terzi.
5. Due linguaggi costano per sempre.

Avevo scritto anche i segnali che avrebbero cambiato la raccomandazione. Il primo era
«serve una libreria Go senza equivalente Dart e senza un binario pronto», con l'SDK MCP
fra gli esempi.

### Dopo la risposta a D1

**Opzione 6, a tappe, con uno spike che decide. L'opzione 4 resta un no. Il dominio
Facebook rinasce nel gateway (D2, D3).**

Obiettivo per obiettivo:

- **Librerie dell'ecosistema.** I binari (Ollama, Tailscale, PinchTab) si usano già
  senza Go nel repository. Le librerie vere servono al bordo di rete: l'SDK MCP con HTTP
  e OAuth, pion per l'audio dal vivo. Con l'obiettivo del backend il primo segnale
  scatta.
- **Un backend vero.** Un contratto solo per tutti i client. Il cuore resta Dart:
  riscriverlo non dà niente all'utente (opzione 4). Il bordo in Go prende le librerie
  mature e separa la rete dalla GUI.
- **Prestazioni e leggerezza.** Go non le dà. Misurato: un processo Go a riposo pesa più
  di uno Dart compilato (13,5 contro 9,2 MB), e la velocità la decide la GPU. I 433 MB
  dell'app sono la GUI. Se l'obiettivo conta, la strada è profilare l'app Flutter
  (memoria della GUI, lavoro nell'isolate principale): è un lavoro a parte, fuori da
  questa spec.
- **Perché non l'opzione 7.** Costa meno, ma prende l'MCP via HTTP da un pacchetto poco
  usato, su una porta che parla con altri processi, e lascia la rete nel processo della
  GUI. Resta la riserva se lo spike dell'opzione 6 non convince.

**Condizioni dello spike (tappa 2).** L'opzione 6 va avanti solo se lo spike mostra:
- Claude Code collegato via HTTP all'app viva, con un token, e uno strumento in sola
  lettura che risponde come quello di oggi;
- un crash del gateway che non tocca l'app, e un crash dell'app che spegne il gateway;
- un costo di memoria e di avvio piccolo (ordine di grandezza: decine di MB, meno di un
  secondo);
- la release che costruisce e installa il gateway senza passi a mano.

**Segnali per allargare Go oltre il bordo** (restano validi):
- BrainiacPlus deve girare senza schermo su un'altra macchina e le sue parti senza GUI
  non sono più Dart;
- un componente Dart, misurato, è il collo di bottiglia di CPU o memoria (non della GPU),
  e Go lo risolve con un margine misurato.

In ogni caso Go resta in processi separati, mai via FFI dentro la GUI *(scelta mia)*.

## 9. Proiezione a 6–24 mesi

### Più facile, con Go integrato (opzione 4)

- usare subito le librerie Go e i server dell'ecosistema AI locale;
- distribuire un nucleo senza GUI come binario statico;
- supervisionare processi figli con le primitive di Linux.

### Più difficile, con Go integrato

- ogni funzione che attraversa interfaccia e nucleo cambia in due linguaggi più un
  protocollo;
- test di contratto fra Dart e Go con fixture JSON (il progetto lo fa già fra Dart e Swift
  per il telefono: funziona, ma è lavoro per ogni messaggio nuovo);
- impacchettare, avviare e aggiornare due artefatti allineati, e accorgersi quando non lo
  sono;
- la toolchain: Go esce due volte l'anno (la 1.28 è attesa a febbraio 2027, la 1.29 ad
  agosto 2027) e ogni rilascio è supportato solo fino all'uscita del secondo successivo.
  Vuol dire almeno un aggiornamento l'anno, spesso due. I moduli `golang.org/x/*` hanno
  CVE periodiche: `govulncheck` entra nel gate;
- una regola delle dipendenze in più, senza publisher verificati a cui appoggiarsi;
- l'agente locale e le sessioni Claude devono tenere in contesto due linguaggi; la mappa
  del codice dell'app (`code_map`, `source_graph`) legge gli import solo del Dart;
- `GOTOOLCHAIN=auto` scarica toolchain da solo: va fissato in ogni script.

### Con il solo gateway al bordo (opzione 6)

Più facile:
- un client nuovo (web, un altro PC, un altro agente) si aggancia al gateway senza
  toccare il cuore, se usa metodi che esistono già;
- WebRTC, MCP nuovi e altri protocolli arrivano dalle librerie Go;
- il bordo si prova e si fuzza da solo, senza la GUI.

Più difficile:
- un metodo nuovo passa da tre posti: il cuore Dart, il protocollo interno, il gateway;
- finché il telefono resta su `DeviceLinkServer` i bordi di rete sono due;
- la release dipende anche dalla toolchain Go.

### Tre scenari

- **A. «App da scrivania con altri client»**, quello che l'utente ha descritto in D1:
  opzione 6, con l'opzione 7 come riserva.
- **B. «Centrale di casa sempre accesa»**: telefono, iPhone e automazioni anche ad app
  chiusa, agenti in coda di notte. Il gateway Go resta davanti; dietro, il cuore passa in
  un processo di servizio Dart (opzione 3). Le due cose si sommano senza riscritture.
- **C. «Nucleo su un'altra macchina senza schermo»** (mini-PC, server di casa): lo
  stesso di B, perché un eseguibile Dart gira senza GUI e si compila per Linux x64 e
  arm64, e il gateway Go anche. Il nucleo passa a Go solo se nel frattempo è diventato
  una somma di librerie Go.

### Il costo di due linguaggi, in una riga

Il Go di prodotto oggi è lo 0,15 % del codice, ma vale per intero una toolchain, un gate,
un file protetto, una porta contesa e tre documenti da tenere veri.

## 10. Piano a tappe (opzione 6)

Ogni tappa parte solo dopo la decisione che la riguarda e si chiude con i suoi gate
verdi.

**Tappa 0 — Decisioni.** Vedi «Decisioni per l'utente».

**Tappa 1 — Fondamenta, senza codice di prodotto.**
- Toolchain: Go 1.27.x da go.dev con SHA-256, al posto della 1.23.5 fuori supporto;
  `toolchain go1.27.x` nel `go.mod`; `GOTOOLCHAIN=local` negli script e nel gate, così
  nessun comando scarica toolchain da solo. È un cambio di sistema fuori dal
  repository: chiede l'ok (D4).
- Regola delle dipendenze per `go.mod` in `.claude/CLAUDE.md`, gemella di quella di
  pub.dev: prima la libreria standard; senza chiedere i moduli `golang.org/x/*` e l'SDK
  MCP ufficiale; per il resto si chiede (licenza permissiva, manutenzione negli ultimi
  12 mesi, `govulncheck` pulito). Una dipendenza per PR, con perché e licenza nel
  commit *(scelta mia)*.
- Gate Go: `gofmt -l . && go vet ./... && go test ./... && govulncheck ./...`.
- Passaggio da `go_backend/` a `gateway/` (D3), in una PR `chore:`:
  - tag `archive/go-backend` sul commit prima della rimozione *(scelta mia)*;
  - il gateway nasce in una cartella nuova, `gateway/`, col nome di quello che fa
    *(scelta mia)*; di `go_backend/` resta solo `.env`, gitignorato e protetto, finché
    l'utente non decide (prima vanno ruotati i segreti Meta);
  - il codice morto Dart che chiamava il backend (`api_client.dart`,
    `auth_service.dart`, la schermata e la rotta `/automation/facebook-test`, il
    simulatore) si toglie con l'ok, come chiede «Debito noto»; la guardia delle
    automazioni perde la voce in `_legacy`;
  - si aggiorna chi ne parla: `.claude/CLAUDE.md`, `custom_endpoint_check.dart` (la 8080
    resta del container), il commento di `port_allocator.dart`, gli script in
    `scripts/`, `.github/agents/backend.agent.md`, `docs/architecture/GO_BACKEND_GUIDE.md`,
    `docs/setup/QUICK_START_FACEBOOK.md`, una nota «superata» nell'ADR-0001;
  - `go_backend/.env` resta nell'elenco dei file protetti di `safety_agent.dart` e
    `agent_tool_executor.dart` finché il file esiste *(scelta mia)*.

**Tappa 2 — Spike usa e getta, con l'ok dell'utente.** Su un ramo `spike/*`, mai unito:
- il gateway avviato dall'app come processo figlio, che esce da solo quando il suo stdin
  si chiude; un socket Unix 0600 verso il cuore; un metodo inoltrato (`chats.list`);
- MCP via Streamable HTTP su `127.0.0.1`, con un token e un solo strumento in sola
  lettura (`list_chats`), servito con l'SDK ufficiale;
- Claude Code collegato a quell'indirizzo;
- misure: memoria, avvio, tempo di una chiamata, cosa succede quando muore uno dei due;
- se l'utente vuole il paragone, lo stesso strumento servito dall'app con `mcp_server`
  (opzione 7).

L'esito si scrive in questo documento e si confronta con le condizioni di
«Raccomandazione». Tenere lo spike è una richiesta nuova.

**Tappa 3 — Spec del gateway**, se lo spike convince: un documento a parte con
- il protocollo interno: i metodi del telefono, generalizzati, con fixture JSON condivise
  da Dart, Go e Swift; la versione nel saluto iniziale e un rifiuto chiaro se le versioni
  non combaciano;
- il ciclo di vita: chi avvia, chi spegne, cosa vede la persona (una riga in
  Impostazioni; il dialogo «Chiudere BrainiacPlus?» che lo cita);
- la sicurezza: loopback per difetto; LAN e tailnet solo TLS e solo per i dispositivi
  collegati; un token per client; le barriere di oggi (`ChatScopeGate`, `canRunAgent`,
  conferme come card) restano nel cuore. Il gateway non decide niente di dominio
  *(scelta mia)*;
- l'impacchettamento: un passo della release compila il gateway e lo copia nel bundle,
  e l'rsync lo porta in `~/.local/opt/brainiac_plus`. Se debba farlo `flutter build` da
  sé, con un build hook, lo decide la spec.

**Tappa 4 — MCP via HTTP all'app viva.** Gli strumenti di `brainiac-mcp` passano al
gateway uno alla volta, ognuno col suo test di contratto. L'eseguibile stdio e il
`.mcpb` restano finché non sono passati tutti *(scelta mia)*; poi si ritirano con l'ok
dell'utente.

**Tappa 5 — Il telefono nel gateway**, solo se la tappa 4 regge da qualche settimana
d'uso: appaiamento, TLS con pinning, sessioni dati, audio. Le fixture del protocollo
restano il contratto; `DeviceLinkServer` si ritira solo quando Android e iPhone passano
i loro test contro il gateway.

**Tappa 6 — Client nuovi, su richiesta**: un'interfaccia web, altri PC, audio dal vivo
con WebRTC (pion). Ognuno con la sua spec.

**Fuori da questo piano:** lavorare ad app chiusa (opzione 3). L'utente in D1 non l'ha
chiesto; se lo chiederà, il gateway resta davanti e cambia solo dove vive il cuore.

### Se l'utente sceglie l'opzione 7

Le tappe 3–6 restano, senza Go: `DeviceLinkServer` diventa il server di tutti i client e
l'MCP via HTTP arriva con `mcp_server` o scritto a mano. `mcp_server` ha un publisher
verificato ed è MIT, ma è poco usato: per la regola delle dipendenze si chiede prima. La
tappa 1 si riduce al ritiro del vecchio codice Facebook.

### Se l'utente sceglie l'opzione 4

Sconsigliata. Le tappe 1–3 restano; dopo, ogni servizio del cuore (scheduler, coda,
sessioni del telefono) va riscritto in Go con i suoi test, sapendo che senza riscrivere
l'agente nessuno dà un guadagno visibile.

## 11. Decisioni per l'utente

In ordine d'importanza; si chiedono una per volta.

- **D1. Cosa ti aspetti da Go?** *Risposta (2026-11-22):* «librerie dell'ecosistema»,
  «prestazioni e leggerezza», «un backend vero». Non «servizi sempre accesi»: per ora
  niente lavoro ad app chiusa (opzione 3 fuori dal piano).
- **D2. Per chi è il backend, per primo?** *Risposta (2026-11-22):* Claude Code e gli
  agenti, e il social Facebook/Instagram; telefono e iPhone dopo, se conviene. Il social
  serve: il dominio Facebook rinasce nel gateway, sulla Graph API attuale (v27.0) e con
  i token che l'utente usa già.
- **D3. Il vecchio codice.** Il Go di `go_backend/` non si ritira più: il suo dominio
  rinasce nel gateway, e la cartella lascia il posto a `gateway/`. Resta da decidere il
  codice Dart morto che lo chiamava: si chiede nella spec del gateway.
- **D4. Toolchain Go sulla workstation.** La 1.23.5 di sistema è fuori supporto; la 1.26
  scaricata per errore occupa 311 MB. Aggiornare alla 1.27, togliere o lasciare.
- **D5. Approvazione.** *Risposta (2026-11-22):* opzione 6, con la risposta a D2 e
  «procedi a creare un piano super dettagliato».

Fuori dalle decisioni ma da ricordare: i segreti Meta finiti nella storia git vanno
ruotati su developers.facebook.com.

## 12. Scoperte a margine

- ADR-0001: le azioni «porta 8090 e URL come impostazione» e «finire il flusso Meta» non
  sono mai state fatte; il dominio è passato a un server MCP Python fuori dal repository.
- `docs/architecture/GO_BACKEND_GUIDE.md` descrive file che non esistono più
  (`ollama.go`, `auth.go`); il paper tecnico presenta il backend come parte attiva
  dell'architettura.
- `scripts/test_facebook_interactive.sh` contiene un percorso assoluto di un'altra
  macchina.
- La toolchain Go usa `~/go` sia come `GOROOT` sia come `GOPATH`: ogni comando lo segnala.

## 13. Fonti

Nel repository e sulla macchina (letti il 2026-11-22):
`go_backend/` (tutti i file), `lib/core/network/api_client.dart`,
`lib/features/settings/controllers/auth_service.dart`, `lib/routes/app_routes.dart`,
`lib/features/automation/`, `lib/core/services/local_server_control.dart`,
`lib/core/services/device_link/`, `lib/features/ai_assistant/mcp/mcp_script_sandbox.dart`,
`tool/mcpb/build.sh`, `test/tool/pure_dart_closure_test.dart`, `pubspec.yaml`,
`docs/architecture/adr/0001-backend-consolidation-supabase.md`,
`docs/superpowers/specs/2026-11-22-browser-motori-riserva-design.md`,
`docs/superpowers/specs/2026-10-25-mobile-roadmap-design.md`, la nota condivisa
`pinchtab-evaluation-2026-11-21.md`, `graphify explain` su `api_client.dart` e
`auth_service.dart`, `~/.local/opt/brainiac_plus/`, `ss -ltnp`, `/proc/<pid>/status`.

Sul web (consultati il 2026-11-22):

- Go 1.27: [note di rilascio](https://go.dev/doc/go1.27) e
  [annuncio](https://go.googlesource.com/website/+/refs/heads/master/_content/blog/go1.27.md).
- Build hook di Dart: [dart.dev/tools/hooks](https://dart.dev/tools/hooks);
  [annuncio di Flutter 3.38 e Dart 3.10](https://flutter.dev/blog/announcing-flutter-3-38-dart-3-10-building-the-future-of-apps).
- Cross-compilazione di Dart: [dart.dev/tools/dart-compile](https://dart.dev/tools/dart-compile).
- Librerie c-shared e runtime Go multipli:
  [golang-nuts](https://groups.google.com/g/golang-nuts/c/omI57CgJj20),
  [issue 22192](https://golang.org/issue/22192).
- Go in Flutter: [Flutter with Native Go Libraries](https://openprivacy.ca/discreet-log/09-flutter-with-native-go-libraries/),
  [hiddify-core](https://deepwiki.com/hiddify/hiddify-core),
  [FlClash](https://deepwiki.com/chen08209/FlClash),
  [tsnet_flutter](https://pub.dev/packages/tsnet_flutter),
  [tailscale.dart](https://pub.dev/packages/tailscale).
- gomobile e pagine da 16 KB:
  [guida di terzi](https://danballard.com/2025/09/28/generating-android-16kb-page-size-libraries-from-go/),
  [Android](https://developer.android.com/guide/practices/page-sizes).
- SDK MCP Go: [repository](https://github.com/modelcontextprotocol/go-sdk),
  [rilasci](https://github.com/modelcontextprotocol/go-sdk/releases).
- MCP in Dart: [dart_mcp](https://pub.dev/packages/dart_mcp) (0.5.2, labs.dart.dev; il
  sorgente letto dalla cache di pub), [mcp_server](https://pub.dev/packages/mcp_server) e
  [mcp_client](https://pub.dev/packages/mcp_client) (3.x, makemind.dev).
- llama-swap: [README](https://raw.githubusercontent.com/mostlygeek/llama-swap/main/README.md).
- landrun: [repository](https://github.com/Zouuup/landrun).
