# Gateway Go di BrainiacPlus — design

Data: 2026-11-22. Stato: **decisioni dell'utente prese (D1, D2, T1–T5); aspetta il suo ok
sul documento e sul piano.** Niente codice di prodotto prima di quell'ok; lo spike della
tappa 1 è usa e getta.

Origine: la ricerca `2026-11-22-go-integration-research.md` (opzione 6, «gateway Go al
bordo, cuore Dart») e le risposte dell'utente del 2026-11-22, raccolte in «Decisioni».
Le scelte segnate *(scelta mia)* le ho prese io: sono elencate anche in fondo, perché
l'utente le controlli.

## 1. Perché

Oggi BrainiacPlus parla con gli altri client in tre modi diversi, nessuno pensato come
backend:

- **Claude Code e Claude Desktop** usano `brainiac-mcp`, un eseguibile Dart stdio che il
  client lancia come figlio. Legge i file dell'app e lascia le richieste in una coda di
  file (`mcp-spool`) che l'app svuota. Non vede l'app viva; il `.mcpb` di Claude Desktop
  è una fotografia da ricostruire a ogni cambio. `dart_mcp` 0.5.2, l'ultima versione,
  parla solo stdio.
- **Il telefono** usa `DeviceLinkServer` (porta 9465, TLS), nell'isolate dell'interfaccia.
- **Instagram e Facebook**: c'è un server MCP in Python fuori dal repository
  (`~/ai/instagram-mcp/server.py`), registrato in Claude Code e in sola lettura; la sua
  cartella dei token (`~/.config/instagram-mcp/`) oggi è vuota. Pubblicare non si può da
  nessuna parte; il vecchio `go_backend/` (Graph v18.0) non ha chiamanti.

L'utente vuole un backend vero, costruito con le librerie dell'ecosistema Go. Il gateway
è quel backend: un processo Go che fa da unica faccia di rete, mentre la logica resta nel
cuore Dart dell'app.

## 2. Obiettivi

- **O1.** Un processo Go, `brainiac-gateway`, figlio dell'app: parte e si spegne con lei,
  ascolta solo su `127.0.0.1`.
- **O2.** MCP via Streamable HTTP per Claude Code e gli altri agenti, con l'SDK ufficiale
  (`github.com/modelcontextprotocol/go-sdk`), verso l'app viva: gli stessi strumenti e le
  stesse risorse di `brainiac-mcp`, **byte per byte**, perché li calcola lo stesso codice
  Dart.
- **O3.** Claude Desktop sul gateway con un **ponte con riserva**: app aperta, il ponte
  inoltra al gateway; app chiusa, passa la mano all'eseguibile Dart di oggi.
- **O4.** Un modulo social: le letture di Instagram e Facebook (quelle del server Python)
  e quattro famiglie di scritture — reel e video Instagram, foto e caroselli Instagram,
  post e foto della Pagina Facebook, risposte ai commenti — ognuna confermata dalla
  persona al PC per il contenuto esatto. Graph API v27.0.
- **O5.** Un contratto solo fra gateway e cuore (JSON-RPC), con fixture JSON lette da
  Dart e da Go.
- **O6.** Il gateway arriva nel bundle di release e quindi con l'rsync; gate Go nel
  repository.
- **O7.** *(condizionale)* Il telefono nel gateway, solo se una delle condizioni di
  «Il telefono» si avvera.

## 3. Non obiettivi

- Riscrivere in Go il cuore: agente, coda, chat, impostazioni, regole.
- Lavorare ad app chiusa: in D1 l'utente non l'ha chiesto. Fa eccezione la sola lettura
  dei file di Claude Desktop, che c'è già oggi e resta.
- Ascoltare fuori da loopback prima della tappa del telefono; lì solo TLS e solo per i
  dispositivi collegati.
- Messaggi privati Instagram in scrittura; inserzioni e spese.
- Un'interfaccia web, altri PC: ognuno avrà la sua spec, su richiesta.

## 4. Anti-obiettivi (fallimento anche se «funziona»)

- Una pubblicazione (post, risposta) che parte senza un «sì» della persona al PC per
  **quel** contenuto esatto.
- Una pubblicazione in ritardo che nessuno ha confermato di nuovo.
- Un token (di Meta o di un client) in un messaggio al modello, in un log, in un errore o
  in un URL che finisce in un log.
- Il gateway raggiungibile fuori da loopback, o senza token.
- Il gateway che decide una regola di dominio (chi fa lavorare l'agente, cosa è una
  pubblicazione): decide il cuore, il gateway trasporta e autentica.
- Un crash del gateway che fa cadere l'app, o un gateway orfano dopo la chiusura.
- Un secondo runtime Go dentro il processo dell'app: niente FFI.
- Un client MCP di oggi rotto prima che il nuovo percorso copra tutti gli strumenti.

## 5. Vincoli

- **Solo loopback** per tutto ciò che non è il telefono (scelta dell'utente). Il gateway
  rifiuta di partire con un indirizzo diverso da `127.0.0.1`.
- **La GPU regge una inferenza per volta**: il gateway non chiama mai i motori AI.
- **Linux x64** per il gateway; Android e iOS non lo vedono prima della tappa del
  telefono.
- **Installazione:** build release, poi rsync in `~/.local/opt/brainiac_plus`. Il
  gateway deve stare dentro `build/linux/x64/release/bundle/`.
- **Toolchain:** Go **1.27.4**, installato il 2026-11-22 in `~/go` (vedi «Ambiente»).
  Script, gate e CMake usano `GOTOOLCHAIN=local`: nessun comando scarica toolchain.
- **Dipendenze Go:** la regola nuova della tappa 0, gemella di quella di pub.dev.
- **File bloccati:** `lib/main.dart` non si tocca (il gateway parte da un provider);
  `go_backend/.env` resta dov'è finché l'utente non decide.
- Convenzioni dell'app: Riverpod, `material_ui` (mai `flutter/material.dart`),
  `GlassCard` e `AppIcons`, testi in italiano, niente `print`.

## 6. Architettura

### 6.1 Processi e canali

```
Claude Code ──── HTTP + token ───┐
Claude Desktop ─ stdio ─ ponte ──┤
                                 ▼
                 brainiac-gateway (Go, 127.0.0.1:9466)
                   ├─ /mcp     MCP Streamable HTTP
                   ├─ /health  stato, senza dati
                   │
                   ├─ stdin/stdout ── JSON-RPC ──▶ BrainiacPlus (Dart): il cuore
                   │                                (strumenti MCP, chat, memoria, agente,
                   │                                 conferme, registro dei client)
                   └─ HTTPS ──▶ graph.facebook.com, graph.instagram.com,
                                rupload.facebook.com
```

- **Canale interno = stdin e stdout del figlio** *(scelta mia)*: JSON-RPC 2.0, un oggetto
  per riga, UTF-8. Niente socket da proteggere né da pulire. stderr porta i log del
  gateway, che l'app scrive in `~/.brainiac/logs/gateway.log`.
- **Porta fissa 9466** su `127.0.0.1` *(scelta mia)*: la configurazione dei client resta
  valida fra un avvio e l'altro. Occupata: il gateway non ne prende un'altra, esce con
  `portBusy` e l'app lo dice. La 9466 entra in `reservedPorts`.

### 6.2 Contratto interno

Messaggi JSON-RPC 2.0 in tutte e due le direzioni.

**Saluto.** Il gateway, appena parte, manda
`{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocol":1,"gateway":"<versione>"}}`.
Il cuore risponde `{"protocol":1,"core":"<versione dell'app>"}`. Protocolli diversi: il
gateway esce con codice 3 e l'app mostra «Il gateway non è della stessa versione
dell'app». Il numero cresce solo quando un messaggio cambia forma.

**Dal gateway al cuore:**
- `mcp.tools.list`, `mcp.tools.call {client, name, arguments}`, `mcp.resources.list`,
  `mcp.resources.templates`, `mcp.resources.read {client, uri}`. Il cuore li risponde con
  la stessa logica di `BrainiacMcpServer`
  (`lib/features/ai_assistant/mcp/brainiac_mcp_server.dart`): testi, schemi e limiti
  identici a quelli dell'eseguibile stdio *(scelta mia: parità byte per byte, i testi
  restano in Dart)*.
- `approval.request {client, action, params, preview}`: un client chiede una scrittura
  social (vedi 6.4).
- `client.seen {client, at}`: notifica, per «visto l'ultima volta».

**Dal cuore al gateway:**
- `clients.set {clients: [{id, name, kind, tokenSha256, permissions}]}`: il registro dei
  client. Il gateway non vede mai i token, solo le loro impronte.
- `social.call {action, params, approval?}`: letture e scritture social chieste
  dall'agente dell'app.
- `social.status`: quali token ci sono, di che tipo, quando scadono (mai il token).
- `gateway.status`, `shutdown`.

**Errori:** `{code, message}`. Codici: `badRequest`, `unknownMethod`, `unauthorized`,
`notApproved`, `approvalExpired`, `metaError`, `tokenMissing`, `rateLimited`, `busy`, `internal` («Errore interno del gateway.»), `tooLarge`
(«Messaggio troppo grande per il canale interno.»). Il testo grezzo di un errore interno va su
stderr, mai sul filo.
`message` è una frase per la persona, mai un dato grezzo di Meta.

**Fixture:** `gateway/contract/*.json`, una per messaggio, lette dai test Go e dai test
Dart, come quelle del telefono in `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/`.

### 6.3 Il modulo MCP

- **Endpoint** `/mcp` con `mcp.NewStreamableHTTPHandler`, avvolto da
  `auth.RequireBearerToken` con un verificatore che confronta lo SHA-256 del token
  presentato con le impronte del registro, a tempo costante.
- **Strumenti e risorse dinamici**: all'avvio, e quando il cuore lo segnala, il gateway
  chiede `mcp.tools.list` e registra ogni strumento con il suo schema JSON; ogni
  chiamata diventa un `mcp.tools.call`. Uno strumento nuovo in Dart arriva ai client
  senza toccare il Go.
- **Contro il DNS rebinding**, come chiede la specifica MCP per i server locali: `Host`
  deve essere `127.0.0.1:9466` o `localhost:9466`; una richiesta con un header `Origin`
  si rifiuta *(scelta mia: i client MCP da terminale non lo mandano, i browser sì)*.
  Niente CORS.
- **Registro dei client** *(scelta mia)*: una card «Client collegati» in Connessioni.
  - «Aggiungi Claude Code» crea un token (prefisso `bpgw_` più 32 byte casuali in
    base64url) e lo mostra **una volta**, dentro il comando da copiare:

    ```bash
    claude mcp add --transport http brainiacplus http://127.0.0.1:9466/mcp --header "Authorization: Bearer bpgw_…"
    ```

  - «Aggiungi Claude Desktop» crea il token e lo scrive in
    `~/.brainiac/gateway/desktop.token` (cartella 0700, file 0600), dove lo legge il ponte.
  - Il cuore salva solo l'impronta (`ExtendedAppSettings.gatewayClients`: id, nome,
    tipo, impronta, creato, visto, permessi).
  - Permessi, spenti per difetto: «Può chiedere pubblicazioni social»; più avanti «Può
    far lavorare l'agente» (per `chat_send`, tappa 5c).
  - «Revoca» toglie la riga (e il file di Desktop); il gateway lo sa subito con
    `clients.set`.
- **Il ponte di Claude Desktop** *(decisione T4)*: `brainiac-gateway bridge`, lo stesso
  binario in un altro modo. All'avvio prova `GET http://127.0.0.1:9466/health`:
  - risponde: inoltra i messaggi MCP fra stdio e HTTP, col token di `desktop.token`;
  - non risponde: `exec` di `brainiac-mcp` (Dart) che sta accanto nel `.mcpb`, con lo
    stesso stdio. È il comportamento di oggi: letture dai file, coda `mcp-spool`.

  La scelta si fa una volta per sessione di Claude Desktop: chi apre l'app dopo deve
  riavviare la sessione per vederla viva *(scelta mia, per semplicità)*.
- **Claude Code** da terminale usa solo l'HTTP; il ponte è per Desktop.
- `brainiac-mcp` resta: è la riserva del ponte. Non si registra più da solo in Claude
  Code, così nessun client vede due copie degli stessi strumenti.

> **Revisione del 2026-11-23 (parte A).** Il testo sopra resta com'era alla stesura.
> - **Claude Code passa dal ponte**, non più dall'HTTP con il token in argv (lo leggerebbe
>   ogni utente del computer): «Aggiungi Claude Code» scrive
>   `~/.brainiac/gateway/claude-code.token` (0600) e mostra
>   `claude mcp add --scope user brainiacplus -- '<gateway>' bridge --token-file '<file>'
>   [--fallback '<brainiac-mcp>']`, senza token.
> - **Il ponte** (`bridge [--token-file <file>] [--fallback <brainiac-mcp>]`) tiene viva la
>   sessione MCP (keepalive di 5 minuti) e la riapre dopo un 404 o un riavvio del gateway.
>   Senza `--fallback`, se il gateway non è usabile, scrive «BrainiacPlus non è aperto: avvia
>   l'app e riprova» ed esce con 1. Claude Desktop vuole il `.mcpb` 1.2.0 (`build.sh` scrive
>   `build/brainiacplus.mcpb.json` con la versione), poi «Aggiungi Claude Desktop» e il
>   riavvio di Claude Desktop.
> - **`Host`**: solo `127.0.0.1:<porta>`; `localhost` riceve 421 (in contrasto con l'elenco
>   sopra). Argomenti non UTF-8 → `-32602`.
> - **Revisione finale**: all'avvio, prima di accendere il gateway, i client Claude Code la cui
>   impronta non è quella di `claude-code.token` (le registrazioni HTTP della parte A) si
>   revocano e la card lo dice una volta (`gatewayLegacyRevoked`). Senza `--fallback` il ponte
>   dice il motivo vero (file del token mancante o non 0600, porta di un altro uid, gateway
>   spento); con la riserva lo scrive su stderr prima dell'`exec`. `.mcpb` 1.2.0, gateway 0.2.0.

### 6.4 Il modulo social

**Host e versione.** Solo `graph.facebook.com`, `graph.instagram.com` e
`rupload.facebook.com`, in una lista nel codice. Versione Graph `v27.0`, cambiabile con
un'opzione della riga di comando.

**Token** *(scelta mia)*: il gateway ha i suoi, in `~/.brainiac/social/` (cartella 0700,
file 0600): `ig_token` e `fb_token`. Li scrive il pannello «Collega Instagram e
Facebook» in Connessioni, con un pulsante **«Incolla dagli appunti»** che legge il token
direttamente dagli appunti, lo controlla (prefisso `EAA`/`IG`, caratteri ammessi) e non
lo mostra mai; dopo il salvataggio la card dice solo il tipo di login e gli account che il
token copre (da `social.status`). Niente campo da riempire a mano: il 2026-11-23,
collegando l'account vero, incollare a mano token, chiavi e codici in campi che non si
vedono è stato il punto più fragile *(aggiornamento 2026-11-23)*. Accanto, una guida passo
passo presa dal README del server Python (app Meta Business, configurazione «Unified
Login», tester con l'invito accettato su instagram.com, generazione del token). Non si usano i file del server Python:
sono vuoti, e il server Python li riscrive quando rinnova un token «Instagram Login».
- Token Instagram: «Unified Login» (`EAA…`, su graph.facebook.com, non scade) o
  «Instagram Login» (`IG…`, su graph.instagram.com, 60 giorni). Il gateway li riconosce;
  rinnova da sé l'«Instagram Login» quando ha più di 7 giorni, scrivendo il proprio file.
- Token Facebook: per la Pagina, 60 giorni, non si rinnova da solo; la card avvisa 7
  giorni prima. I token di pagina il gateway li ricava con `me/accounts` e li tiene in
  memoria.
- Permessi da chiedere a Meta quando l'utente crea i token: per Instagram quelli di
  pubblicazione, commenti e insight (con «Unified Login» si danno tutti quelli offerti);
  per la Pagina `pages_show_list`, `pages_read_engagement`, `pages_manage_posts`,
  `pages_manage_engagement`, `read_insights`, più `ads_read` e `business_management` se
  si vogliono le letture pubblicitarie. Il pannello elenca quelli che mancano: per il
  token Facebook leggendoli da `debug_token`; per un token «Unified Login» no, perché
  Meta rifiuta `debug_token` fatto con il token stesso («(#100) You must provide an app
  access token…», provato il 2026-11-23). Per quello il gateway fa una lettura minima per
  famiglia (profilo, insight, commenti, conversazioni, account pubblicitari) e segna
  mancante il permesso la cui lettura risponde con codice 10 o 200 *(scelta mia,
  aggiornamento 2026-11-23)*.
- Pagine: il «Unified Login» condivide account Instagram e account pubblicitari, **non le
  Pagine**. `fb_pages`, `fb_page_posts` e tutte le scritture sulla Pagina (comprese le foto
  d'appoggio della decisione T3) vogliono il token Facebook; `fb_ad_accounts` e
  `fb_ad_insights` usano il token Facebook o, senza, quello «Unified Login»
  *(aggiornamento 2026-11-23)*.

**Letture (tappa 4):** le stesse del server Python, con gli stessi limiti — sedici dal
2026-11-23: `ig_accounts`, `ig_profile`, `ig_media`, `ig_media_insights`,
`ig_account_insights`, `ig_comments`, `ig_stories`, `ig_conversations`, `ig_messages`,
`ig_get`, `fb_pages`, `fb_page_posts`, `fb_ad_accounts`, `fb_ad_insights`, `fb_get`,
`meta_status`.
- Un token «Unified Login» può coprire più account (oggi due: `account-personale` e
  `cm.999club`). Gli strumenti dell'account (`ig_profile`, `ig_media`,
  `ig_account_insights`, `ig_stories`, `ig_conversations`, `ig_get`) accettano `account`
  (nome utente, `@nome` o id); senza, il primo di `me/assigned_instagram_accounts`.
  `ig_accounts` elenca quelli coperti; un nome sconosciuto risponde con l'elenco;
  `account` con un token «Instagram Login» è un errore (copre un account solo). Con
  «Unified Login» un `me` iniziale nei percorsi di `ig_get` diventa l'id dell'account,
  perché su graph.facebook.com `me` è l'utente di sistema.
- `ig_get` e `fb_get` fanno solo GET: rifiutano il parametro `method` (in Graph trasforma
  una GET in scrittura) e i percorsi con `oauth`, `access_token`, `debug_token`.
- Dalle risposte escono i campi `access_token` e gli URL di paginazione, che contengono
  il token; il testo si filtra (`redact`, preso dal vecchio `go_backend`).
- Didascalie, commenti e messaggi sono testo di altre persone: il cuore li presenta al
  modello come **dati**, con la cornice che usa già per il browser.
- Questi strumenti sono del gateway, non di `BrainiacMcpServer`: il gateway li registra
  accanto a quelli dinamici. Quando hanno tutti la loro prova, il server Python si ritira
  (decisione T5).

**Scritture (tappa 5).** Le quattro famiglie scelte dall'utente (decisione T2):
- **Reel e video Instagram**: contenitore con `media_type=REELS` e
  `upload_type=resumable`, byte del file locale su `rupload.facebook.com`, attesa di
  `status_code=FINISHED`, `media_publish`.
- **Foto e caroselli Instagram**: Instagram scarica le foto da un URL pubblico. Decisione
  T3: **appoggio sulla Pagina Facebook**. Il gateway carica la foto sulla Pagina come
  **non pubblicata** (`POST /{page-id}/photos`, `published=false`, `temporary=true`),
  legge l'indirizzo dell'immagine (`images`), lo passa come `image_url` al contenitore
  Instagram, pubblica, poi cancella la foto dalla Pagina. Per un carosello: un
  contenitore per foto, poi il contenitore `CAROUSEL`. **Da provare per primo**
  (tappa 1): se Meta rifiuta l'indirizzo, le foto Instagram si fermano e la domanda
  torna all'utente.
- **Post e foto della Pagina Facebook**: `POST /{page-id}/feed` (testo, link),
  `POST /{page-id}/photos` (foto caricata direttamente).
- **Risposte ai commenti**: Instagram `POST /{comment-id}/replies`, Facebook
  `POST /{comment-id}/comments`.
- Contenuto generato da BrainiacPlus (testo o immagini dei suoi strumenti): il gateway
  imposta `is_ai_generated` sui contenitori Instagram *(scelta mia)*.
- Prima di pubblicare su Instagram il gateway legge `content_publishing_limit`: oltre il
  tetto risponde `rateLimited` e non prova.

**Come si conferma** *(scelta mia)*:
1. Chi chiede (l'agente dell'app con lo strumento `social`, o un client MCP col permesso)
   manda l'azione e i parametri.
2. Il cuore prepara un'anteprima (testo, immagini, account e luogo di destinazione) e
   chiede alla persona con l'`InteractionBroker`: card nella chat se la richiesta viene
   da una chat sullo schermo, dialogo al PC altrimenti. Mai dal telefono e mai a voce: è
   un'approvazione.
3. Con il «sì» il cuore emette un'approvazione: id, impronta, SHA-256 di ogni file
   nominato, scadenza di 10 minuti, un uso solo. L'impronta è lo SHA-256 di
   `azione + "\n" + paramsJson`, dove `paramsJson` è la **stringa esatta** che il gateway
   eseguirà *(scelta mia: niente forma canonica da far coincidere fra Dart e Go)*.
4. Il gateway pubblica solo se l'impronta di quello che riceve è quella approvata, e se
   ogni file ha ancora lo SHA-256 approvato. Cambia una virgola o un byte:
   `notApproved`.
5. Ogni scrittura va nel registro `~/.brainiac/social/ledger.jsonl`: quando, chi, cosa,
   dove, impronta, esito, id del post. Il registro non contiene token.

Per l'agente dell'app lo strumento nuovo è `social` (`ToolType.social`), classificato per
azione: le letture `network`, le scritture `publication`. Presidiata chiede conferma, non
presidiata si rifiuta, come già per GitHub.

**File da pubblicare** *(scelta mia)*: li indica il cuore dentro l'approvazione. Il cuore
accetta solo file regolari (niente link simbolici) dentro la cartella del progetto, con la
regola di contenimento che `ExecutionPolicy` usa già, e sotto i tetti di Meta (dimensione
e formato, controllati prima di caricare). Il gateway legge solo quel percorso, e
ricontrolla l'impronta del contenuto prima di caricarlo.

**Pubblicazioni programmate (tappa 6)** *(scelta mia)*. Un'automazione «Pubblica» porta
il contenuto approvato **quando la si crea**: un'approvazione di tipo «programmata»,
legata all'impronta e a una finestra di 15 minuti dall'ora prevista, conservata con
l'automazione. Una pubblicazione programmata scatta una volta sola, a una data e ora:
niente cron ripetuti, perché lo stesso contenuto approvato non si ripubblica. All'ora
prevista, con l'app aperta, il gateway pubblica esattamente quel contenuto, senza agente
e senza modello; se il file o il testo sono cambiati, non pubblica e lo dice. Se all'ora
prevista l'app era chiusa, **non pubblica in ritardo da sola**: alla riapertura la card
dell'automazione chiede di nuovo, perché un post in ritardo può essere sbagliato («stasera
alle 21»).

### 6.5 Il telefono (tappa 7, condizionale)

Il telefono resta su `DeviceLinkServer` finché una di queste non si avvera:
- serve audio dal vivo a bassa latenza col telefono (WebRTC con pion);
- il gateway gira da almeno 4 settimane senza incidenti, e tenere due bordi di rete costa
  lavoro vero (per esempio una correzione di sicurezza da fare due volte);
- una funzione del telefono chiede una libreria Go.

In quel momento si scrive una spec a parte. Le fixture del protocollo del telefono
restano il contratto; Android e iPhone devono passare i loro test contro il gateway prima
che `DeviceLinkServer` si ritiri.

### 6.6 Ciclo di vita

- **Quando parte** *(scelta mia)*: solo se c'è un motivo, come la porta del telefono che
  si apre solo con un invito o un dispositivo collegato. Cioè se il registro ha almeno un
  client, o se esiste un token social. Lo avvia un provider (`gatewayProcessProvider`),
  mai `lib/main.dart`.
- **Dove sta il binario**: nel bundle `libexec/brainiac-gateway`; in sviluppo
  `build/gateway/brainiac-gateway`. Il provider cerca il primo, poi il secondo.
- **Crash**: riavvio dopo 1, 2, 4, 8, 16 s; dopo 5 crash in 10 minuti si ferma e la card
  lo dice in rosso, col motivo letto da stderr *(scelta mia)*.
- **Chiusura dal dialogo** «Chiudere BrainiacPlus?» (che elenca anche i client
  collegati): il cuore manda `shutdown`; il gateway chiude l'HTTP (al massimo 5 s) ed
  esce; dopo 7 s l'app lo uccide.
- **«Esci» della tray** chiama `g_application_quit` dal codice C
  (`linux/runner/my_application.cc`) senza passare da Dart: lì, come in un crash
  dell'app, vale la regola che segue.
- **Se l'app non c'è più**: lo stdin del gateway si chiude e il gateway esce entro 1 s;
  in più controlla ogni 2 s se il padre è cambiato (`getppid`). Niente
  `PR_SET_PDEATHSIG`: scatta quando muore il **thread** che ha creato il figlio, non il
  processo, e nella VM Dart quel thread può finire prima dell'app.

### 6.7 Sicurezza

- Ascolto solo su `127.0.0.1:9466`; un'opzione diversa fa uscire il gateway con errore.
- Token dei client: `bpgw_` più 32 byte da `Random.secure` in base64url; salvata solo
  l'impronta, tranne il file di Desktop; confronto a tempo costante.
- I file dei token (`~/.brainiac/gateway/`, `~/.brainiac/social/`) entrano fra i file
  protetti che gli strumenti dell'agente non leggono né scrivono (come `go_backend/.env`
  in `safety_agent.dart` e `agent_tool_executor.dart`) e fra le cartelle che
  `ExecutionPolicy` vieta. Il filtro delle chiavi (`cloud_key_scrubber.dart`) impara il
  prefisso `bpgw_` e i token Meta (`EAA…`, `IG…`).
- Limiti HTTP: corpo fino a 1 MiB; `ReadHeaderTimeout` 5 s; tempi lunghi solo sullo
  stream SSE di MCP.
- Fuzzing (`go test -fuzz`) sul lettore JSON-RPC, sul verificatore del token, sui
  controlli dei percorsi di `ig_get` e `fb_get` e sul filtro dei segreti.
- `govulncheck` nel gate Go.

> **Revisione del 2026-11-23 (parte A).** Aggiunte alla lista sopra:
> - **Uid a ogni connessione**: il ponte controlla che chi ascolta la porta sia il suo stesso
>   utente (colonna uid di `/proc/net/tcp`), per le richieste e per il `DELETE` di chiusura,
>   prima di mandare il token. Il gateway ascolta solo su `127.0.0.1`.
> - **Timeout**: `ReadTimeout` 10 s, `IdleTimeout` 2 minuti; esce entro 1 s (500 ms di grazia
>   più `Close`) quando stdin si chiude o dopo `shutdown`; l'app attende 7 s dalla risposta a
>   `shutdown`.
> - **File dei token**: gli strumenti dei file dell'agente rifiutano `~/.brainiac/gateway` e
>   `~/.brainiac/social` anche attraverso i link (risolti fisicamente; grep cammina l'albero
>   fisico). I file li scrive `writeGatewayTokenFile`: file temporaneo esclusivo, 0600,
>   rename, cartella controllata con lstat e 0700. **Limite noto**: `run` non ha la stessa
>   barriera. La sua guardia (`credential_file_guard.dart`) è lessicale e rifiuta solo i
>   comandi che *nominano* le cartelle o i file; passano glob (`cut -c6- ~/.brainiac/gate?ay/desk*`),
>   `cd` a pezzi (`cd ~/.brainiac; cd gateway; cat *`) e apici (`cat ~/.brainiac/gate''way/desktop.tok''en`).
>   Lo scrubber dei valori oscura solo il token intero, non uno spezzone (`cut | fold`). Una
>   barriera vera per `run` resta da fare ed è **precondizione** prima che la parte B metta i
>   token Meta in `~/.brainiac/social`.
>   **Chiuso dal Task B1c (2026-11-24)**: i comandi `run` e `verify` girano in bubblewrap
>   (`run_sandbox.dart`; la riga di comando di oggi la descrivono le regole qui sotto), per la
>   chat e per le run in coda. Dentro, le cartelle dei token sono vuote: nessun glob, `cd` o apice
>   le legge. `run` va come prima con la guardia lessicale e lo scrubber solo nei due casi detti
>   in «Chiuso a chiave» qui sotto, e il log lo dice una volta.
>   **Uscite chiuse (revisione di B1c)**: `/run/user/<uid>` è un tmpfs dentro la sandbox, quindi
>   niente bus di sessione, `systemd-run --user`, portali (restano Wayland, PipeWire e Pulse,
>   non l'agente SSH); i socket di Docker e LXD sono coperti da `/dev/null`; tmux e screen sono
>   vuoti. Docker si accende per progetto («L'agente può usare Docker», spento per difetto,
>   `~/.brainiac/agent_sandbox.json`): con Docker l'agente legge ogni file del computer,
>   token compresi. `~/.brainiac` è montata in sola lettura dentro `run`, con le
>   cartelle dei token ancora vuote sopra: l'agente non può accendere Docker da solo. Dentro `run`, `sudo` e `pkexec` non funzionano (no_new_privs). Limiti
>   noti: X11 (`/tmp/.X11-unix`) e un secondo bind della home montato altrove.
>   **Niente credenziali di gh e git (scelta dell'utente, 2026-11-24)**: dentro `run` sono tmpfs
>   `~/.ssh`, `~/.config/gh`, `~/.git-credential-cache`, `~/.cache/git/credential` e `~/.gcm`
>   (e le loro varianti `XDG_*`, e la cartella di `GH_CONFIG_DIR` dell'app), e ogni cartella
>   `ssh-*` degli agenti SSH sotto `/tmp` e `$TMPDIR`; sono coperti da `/dev/null`
>   `~/.git-credentials`, `~/.config/git/credentials` e `~/.netrc`. Si maschera solo ciò che
>   esiste. Sono tolte `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN`,
>   `GITHUB_ENTERPRISE_TOKEN`, `GH_CONFIG_DIR`, `GIT_ASKPASS`, `SSH_ASKPASS`, `SSH_AUTH_SOCK` e
>   `DBUS_SESSION_BUS_ADDRESS`; un socket dell'agente SSH fuori da `/run/user/<uid>` è coperto se
>   è un socket vero (un `SSH_AUTH_SOCK` che è un link si salta, vedi sotto).
>   Git non chiede nulla né a un terminale né a un programma (`GIT_TERMINAL_PROMPT=0`,
>   `SSH_ASKPASS_REQUIRE=never`, `credential.helper` e `core.askPass` vuoti). L'agente pubblica
>   solo dallo strumento `github` o dalla card, fuori dalla sandbox.
>   **Regole delle maschere (revisioni S-7 e S-8)**. Il comando può scrivere ovunque nella home
>   tranne `~/.brainiac` e ciò che qui sotto è in sola lettura, e fra un comando e l'altro può
>   mettere link, rinominare cartelle e fare della cartella del progetto un link; l'app costruisce
>   ogni sandbox dallo stato del disco di quel momento, così:
>   - Solo programmi fidati: l'app avvia `setsid`, `bwrap`, `true`, `bash`, `chmod` e `id` dal loro
>     percorso nelle cartelle di sistema che solo root scrive (`trustedTool`), mai per nome; le
>     prove di bubblewrap e gli strumenti dell'app girano con `PATH=/usr/bin:/bin`. Il comando
>     dell'agente, dentro, tiene il PATH della persona. `bwrap` si cerca di nuovo a ogni prova; un
>     `bwrap` che c'è in quelle cartelle ma non risulta di root (o `stat` che adesso non parte, e
>     che `trustedTool` non ricorda) rifiuta il comando, mai un ripiego.
>   - Processi a parte: `--unshare-pid` e un `/proc` suo; dentro non si vedono i processi
>     dell'app né il loro `/proc/<pid>/root`. `--die-with-parent` e la chiusura del gruppo allo
>     scadere restano; anche `verify` ha il suo tempo massimo dentro il runner, che allo scadere
>     chiude l'albero. Un processo lasciato in background da un `run` (un server, un watcher)
>     finisce con quel `run`: al `run` seguente non c'è più e va riavviato lì.
>   - `~/.brainiac` deve essere una cartella vera: se è un link, anche valido, o spezzato, o un
>     file, ogni `run` è rifiutato (exit 126, nessun ripiego) e il messaggio dice di rimetterla
>     come cartella vera; se manca si crea (0700). Dentro è in sola lettura e non si scambia.
>   - Le cartelle dei token `gateway`, `social`, `env_vault` e `device_link` sono sempre tmpfs
>     vuoti, sul percorso vero (se una è un link, sul bersaglio), senza eccezioni; se mancano si
>     creano (0700), e una che non porta a una cartella rifiuta il comando.
>   - Ogni maschera sta sul percorso interamente risolto (bubblewrap non monta su un link); un
>     link senza bersaglio si salta. Un bersaglio di credenziale che è `/`, la home o una
>     cartella sopra la home, o `/tmp` stessa, o che sta (fuori dalla home) sotto `/usr`, `/bin`,
>     `/sbin`, `/lib`, `/lib32`, `/lib64`, `/libx32`, `/etc`, `/proc`, `/sys`, `/dev`, `/boot`,
>     `/run`, `/var`, `/opt`, `/snap` o `/srv`, non si copre: `run` è rifiutato col motivo (review
>     di 6476c16e, planted-link-system-skip: un deposito che non esiste ancora si creava come link
>     verso `/dev/shm` o `/var/tmp`, si saltava, e un helper della persona ci scriveva). Per le
>     cartelle `ssh-*` degli agenti valgono solo `/` e la home, e si saltano col log.
>   - Portachiavi (review di 6476c16e, keyring-files-readable): tmpfs su `~/.local/share/keyrings`,
>     `$XDG_DATA_HOME/keyrings`, `~/.local/share/kwalletd`, `$XDG_DATA_HOME/kwalletd`,
>     `~/.kde/share/apps/kwallet` e `~/.kde4/share/apps/kwallet`, con le regole di sopra.
>   - Terminali (pty-input-readable): un `/dev` suo, `--dev /dev` subito dopo la radice, con un
>     devpts nuovo; tornano solo `/dev/dri`, `/dev/kfd`, `/dev/kvm`, `/dev/snd` e `/dev/nvidia*`
>     se ci sono (`RunSandbox.hostDevices`). I terminali della persona non si aprono da dentro.
>   - Socket senza nome (unnamed-agent-and-bus-sockets): coperti con `/dev/null` gli agenti SSH
>     delle righe `IdentityAgent` del `~/.ssh/config` della persona (letto dall'app, fuori; gli
>     `Include` non si seguono), `~/.1password/agent.sock`, `~/.bitwarden-ssh-agent.sock` (anche
>     Flatpak) e il bus di un `DBUS_SESSION_BUS_ADDRESS=unix:path=` fuori da `/run/user/<uid>`; un
>     link si segue fino a un socket. Un bus `unix:abstract=` (o `tmpdir=`) rifiuta `run`: con la
>     rete condivisa non si copre.
>     Anche tmux, screen e i socket coperti stanno sul percorso vero. Un percorso di Docker o LXD
>     che è un link (sta dove scrive solo root) si segue, e si copre il bersaglio se è un socket;
>     un link al posto di tmux, screen o di `SSH_AUTH_SOCK` si salta. Ogni salto il log lo dice
>     una volta.
>   - Il progetto non si scopre mai: se la sua cartella (risolta) è una cartella coperta, dei
>     token o delle credenziali, o ci sta dentro, `run` è rifiutato (exit 126) con un motivo che
>     nomina la cartella o il link (per esempio «`~/.gcm` punta a `~/progetti`, una cartella che
>     contiene il progetto: toglilo, o rimetti il progetto in una cartella sua»).
>   - Memoria della sessione: i bersagli risolti da ogni `run` (anche i socket coperti che stanno
>     nella home) restano in memoria (mai su disco)
>     finché l'app è aperta; ogni `run` copre quelli di adesso più quelli ricordati che esistono
>     ancora come percorso vero, con le stesse regole: uno ricordato che contiene il progetto
>     rifiuta il comando come uno di adesso (il motivo dice di togliere il link e riavviare l'app).
>   - Sola lettura: la cartella dell'app (quella del suo eseguibile, con `lib/libapp.so` e
>     `libexec/brainiac-gateway`), se sta nella home, e i file e le cartelle d'avvio `~/.bashrc`,
>     `~/.profile`, `~/.bash_profile`, `~/.bash_login`, `~/.zshrc`, `~/.zprofile`,
>     `~/.config/autostart`, `~/.config/systemd/user` (anche sotto `XDG_CONFIG_HOME`) e
>     `~/.local/share/applications` sono montati in sola lettura sul percorso vero (uno che è un
>     link, sul suo bersaglio), se esistono. Anche la cartella dei dati dell'app
>     (`$XDG_DATA_HOME/com.cm999club.brainiac_plus`, come la sceglie `path_provider`) è in sola
>     lettura, `shared_preferences.json*` (server MCP, token dei telefoni) sono coperti da
>     `/dev/null` e la coda dei compiti sta in `background_tasks/`, un tmpfs vuoto dentro (una
>     maschera sul file si perdeva al primo salvataggio dell'app, temporaneo + rinomina; un file
>     vecchio e le sue copie `.bad-*` ci si spostano all'avvio).
>   - Il repository del progetto (il più vicino salendo dalla cartella, come git): `config`,
>     `config.worktree`, `commondir`, `hooks/` e `info/` (con `attributes`) della cartella git e
>     di quella comune, e il file `.git` di un worktree, in sola lettura sul percorso vero
>     (`RunSandbox.gitControlPaths`), con le regole di sopra (un bersaglio avvelenato o nel
>     sistema si salta, uno dentro le cartelle dei token, delle credenziali o `~/.brainiac` si
>     salta col log; le cartelle sopra montate su se stesse, `.git` compresa, che non si
>     rinomina; prima delle maschere). L'agente fa `add`, `commit`, rami (oggetti, ref e indice
>     restano scrivibili); `git config` e la scrittura di un hook falliscono. Un bersaglio in sola lettura che è `/`,
>     la home o sopra, nel sistema, o il progetto o una cartella che lo contiene, si salta e il log
>     lo dice una volta: il progetto resta scrivibile. Quando l'app gira da una cartella di build
>     nella home (il bundle di debug di questo repository), quella cartella è in sola lettura
>     dentro `run`.
>   - Niente rinomine: la home e ogni cartella sopra un bersaglio coperto o in sola lettura (sotto
>     la home fino alla home esclusa; fuori dalla home fino al secondo livello) sono montate su se
>     stesse subito dopo la radice, qualunque sia il progetto; poi vengono il bind di
>     `~/.brainiac`, quelli in sola lettura e infine le maschere: dentro non si rinominano (EBUSY).
>   - Chiuso a chiave: `run` ripiega sulla guardia lessicale solo se bwrap manca o dice che la
>     macchina rifiuta i namespace utente (`RunSandbox.namespaceRefusals`, testi esatti: «No
>     permissions to create a new namespace», «setting up uid map: Permission denied», «Creating
>     new namespace failed, likely because the kernel does not support user namespaces»,
>     «Creating new namespace failed: Operation not permitted», e l'ENOSPC «Creating new namespace
>     failed: nesting depth or /proc/sys/user/max_*_namespaces exceeded» solo quando
>     `/proc/sys/user/max_user_namespaces` è 0); quel no si riprova dopo 60 s, un
>     sì vale per la sessione. Ogni altro errore della prova (tempo scaduto, ENOSPC, EAGAIN,
>     un'altra uscita) rifiuta il comando (exit 126, col motivo) e si riprova alla chiamata
>     seguente; così anche un comando che la sandbox non può coprire non parte (rifiuto o errore
>     di bubblewrap). `RunSandbox.ready(cwd:)` prova il progetto dato con la riga intera di `run` e
>     `true`, legge la memoria senza scriverla, e dice non disponibile, rifiuta (col motivo) o
>     pronta; il pannello «Sandbox dei comandi» lo chiede per il suo progetto ogni volta che si
>     apre, e dice il primo con la frase della guardia lessicale e il secondo con «I comandi `run`
>     sono rifiutati: <motivo>».
>   **Programmi col loro sandbox** (own-sandbox-tools-break): dentro `run` c'è no_new_privs e
>   nessun namespace annidato, quindi Chrome e Chromium (Puppeteer, Karma ChromeHeadless,
>   chrome-launcher, Lighthouse, `flutter run -d chrome`) partono solo con `--no-sandbox`, e
>   flatpak e bwrap annidati non partono; prima funzionavano. Quando un `run` fallisce con quei
>   messaggi lo stderr riceve `RunSandbox.ownSandboxHint`.
>   **Limiti**: un token dentro l'URL del remoto in `.git/config` del progetto resta visibile;
>   con Docker acceso per il progetto, o senza bubblewrap, le maschere non ci sono; restano aperte
>   le credenziali di `~/.npmrc`, `~/.pypirc`, `~/.cargo/credentials.toml` e `~/.docker/config.json`
>   (e di altri strumenti, per esempio `~/.aws`) e i percorsi scelti a mano
>   (`credential.helper store --file X`, `GIT_CONFIG_GLOBAL`, `~/.authinfo`); la memoria vale una
>   sessione: se un comando toglie il link di una credenziale e l'app si riavvia, il bersaglio non
>   si copre più finché il link non torna; un comando che collega una credenziale a una cartella
>   fuori elenco la nasconde ai comandi seguenti, o li fa rifiutare se contiene il progetto: si
>   vede (un rifiuto o un comando che fallisce) e si risolve togliendo il link, più un riavvio
>   dell'app se la sessione l'aveva già visto; un link di un file di credenziali verso un file di
>   uno strumento lo copre con `/dev/null`; decine di migliaia di cartelle `ssh-*` possono
>   superare ARG_MAX, e il comando fallisce; un file o una cartella d'avvio che è un link si può
>   ripuntare, e uno che non esiste ancora si può creare; per scelta dell'utente (2026-11-24) le
>   cartelle della home che vengono prima di `/usr/bin` nel PATH (`~/.local/bin`,
>   `~/.local/share/swiftly/bin`) restano scrivibili: un programma messo lì gira fuori dalla
>   sandbox quando un programma avviato dall'app lo chiama per nome. Se bwrap manca o la
>   macchina rifiuta i namespace utente, il pannello «Sandbox dei comandi» lo dice. Il git
>   lanciato dall'app fuori dalla sandbox passa tutto da SafeGit (`lib/core/services/git/safe_git.dart`:
>   git di sistema, repository fissato con `GIT_DIR`/`GIT_WORK_TREE`, ogni chiave che avvia un
>   programma ricoperta da `GIT_CONFIG_COUNT`, config globale e di sistema mai caricate, `include`
>   rifiutati, solo https/ssh e il `gh` di sistema come credential helper per la rete). La
>   configurazione del repository si legge **una volta** (un descrittore; un link è rifiutato) e
>   git la legge da una cartella comune privata in `~/.brainiac/safe_git/` (`GIT_COMMON_DIR`:
>   `config` copiato, il resto link alla vera, come `git-new-workdir`; quello che git riscrive lì
>   torna nel repository con un `.lock`, con `openat`/`renameat` relativi al descrittore della
>   cartella comune tenuto dall'inizio della chiamata e solo finché quel descrittore porta ancora
>   lì: un `.git` spostato o sostituito da un link non riceve niente, e la chiamata fallisce;
>   il verbo `worktree` è rifiutato). La revisione aveva mostrato la corsa: un `run` nel
>   progetto A riscrive per rinomina il `.git/config` del progetto B (la sola lettura dentro `run`
>   copre solo il progetto del `run`), e git leggeva una configurazione diversa da quella elencata;
>   un bind di bwrap sul file non basta (la rinomina da un altro namespace stacca il mount,
>   provato). Con la copia la corsa è chiusa quando bubblewrap c'è (200 chiamate col ciclo della
>   revisione, nessun marcatore); senza bubblewrap un `run` scrive anche `~/.brainiac`. Rifiutati:
>   `extensions.worktreeConfig` (`config.worktree` non si copia), `add`/`stash` coi sottomoduli,
>   il push di un repository Git LFS. Restano: Git LFS standard come filtro col `git-lfs` di
>   sistema (legge il `.lfsconfig`, che git-lfs limita); il git che `gh repo create --push` avvia
>   da sé, dal PATH (con l'ambiente di SafeGit); una cartella nuova creata da git nella cartella
>   comune durante una chiamata si perde; gli strumenti che l'app avvia per i progetti fuori da
>   SafeGit (verifica di un progetto nuovo via `ShellService`, `go build` che chiama
>   `git status`) avviano git a modo loro; gli hook del progetto non girano mai dall'app. **La
>   parte B (token Meta in `~/.brainiac/social`) resta bloccata finché DEV B+ non accetta questi
>   limiti.** Dentro `run`, per la configurazione in sola lettura del suo progetto, falliscono
>   `git remote add`/`set-url`, `push -u`, `branch --set-upstream-to`, `submodule add`,
>   `git lfs install`, l'installazione di husky e pre-commit, `sparse-checkout` e le modifiche
>   a `info/exclude`. Sono tmpfs anche `~/.gnupg` (o `GNUPGHOME`) e `~/.password-store` (o
>   `PASSWORD_STORE_DIR`); ogni socket unix in ascolto sotto la home o `/tmp` (da
>   `/proc/net/unix`) è coperto, salvo quelli del progetto e `/tmp/.X11-unix`; un bus su `tcp:`
>   rifiuta `run`. Visibili dentro, se ci sono: `/dev/bus/usb`, `/dev/fuse`, `/dev/video*`,
>   `/dev/hidraw*` (oltre a GPU, audio e kvm). Mai `/dev/input`: per scelta le run dell'agente
>   non leggono tastiere, mouse né gamepad (niente `event*`, niente `js*`). La porta di debug del Chrome di BrainiacPlus si raggiunge da `run`: la rete è
>   condivisa e `DevToolsActivePort` si legge. La sandbox protegge i segreti durante un `run`; non
>   ferma la persistenza attraverso la home scrivibile (`~/.gitconfig`, `~/.config/git/config`,
>   `~/.config/environment.d`, `~/.local/share/systemd/user`, `~/.local/share/dbus-1/services`,
>   `~/.xprofile`, il Cestino e le copie `*.bak-*`).
> - **Canale col cuore**: un solo `Uint8List` per messaggio.
> - **Build**: `linux/CMakeLists.txt` butta la voce `GO_EXECUTABLE` dalla cache e legge
>   `go env GOVERSION`: sotto la 1.27, avviso in debug e profile (app senza gateway), errore
>   in release. Un `go build` fallito stampa una riga con `error:`.

> **Revisione del 2026-11-24.**
> - **Link verso i token (corregge la nota RF4 della revisione precedente)**: i link fuori
>   dal progetto riguardavano anche i token, attraverso i lettori del contesto. Regole,
>   descrizione, memoria, piano, skill, allegati e le risposte MCP `project_context` e
>   `read_memory` rifiutano i percorsi fisici nelle cartelle dei token e di `env_vault`
>   (confronto col realpath delle cartelle, quindi anche con un `~/.brainiac` spostato);
>   le scritture di servizio in `<progetto>/.brainiac/` passano da
>   `writeBookkeepingFile` (core, mai attraverso un link: né il file né le cartelle fino a
>   `.brainiac` compreso; vedi il terzo giro) oppure hanno un controllo dei link
>   proprio (identità, kit del brand: `brand_font_roles`, `brand_assets_editor`); un test
>   euristico segnala i file nuovi che contengono una scrittura e la stringa `.brainiac`
>   (con una lista di eccezioni), non prova che nessun'altra via esista; ogni testo
>   che esce dal cuore passa da `scrubOutgoing` (token, chiave age, chiavi cloud; anche la
>   nota di ripresa, gli allegati immagine e l'export Obsidian) e un'uscita nuova la
>   chiama; gli strumenti dei file non scrivono mai nel `~/.brainiac` fisico. Il fronte Go
>   oscura i `bpgw_` e le `AGE-SECRET-KEY` nei risultati. Il binario stdio `brainiac-mcp`
>   è una fotografia: porta un timbro (`build/brainiac-mcp.json`) e la pagina Connessioni
>   chiede di ricostruirlo se è vecchio.
> - **Desktop**: file `claude-desktop.token` (default del ponte), estensione 1.3.0, gateway
>   0.3.0 (il clientInfo del ponte porta la versione). All'avvio i client Desktop della parte
>   A sono revocati e `desktop.token` cancellato, con un avviso una volta.
> - **grep**: la camminata resta fisica, ma i risultati si mostrano col percorso del link
>   (relativo al progetto), l'unico che `read_file` e `edit_file` aprono.
> - **Gateway**: scadenza di scrittura su `/health`, 401 onesto nel ponte, il minimo di Go
>   letto da `go.mod` (CMake avvisa con `warning:` e il motivo in debug).
> - **Claude Code**: la registrazione `local` (senza `--scope`) sta nella cartella dove era
>   stata aggiunta; il passo di rimozione lo dice.

> **Revisione del 2026-11-24 (terzo giro; corregge le due precedenti dove dice
> diversamente).**
> - **Due filtri e un ultimo filtro** (`outgoing_scrub.dart`). `scrubSecretValues` nasconde
>   solo i segreti veri: token del gateway (per forma e per valore noto), chiave age, forme
>   note (`sk-…`, `AIza…`, `ghp_…`, JWT, chiave privata PEM; `hideKnownSecretForms`) e, con
>   un progetto, i valori del suo `.env` che sembrano una chiave (`looksLikeCloudKey`). Lo
>   usano il testo della persona, il prompt di sistema, le regole e il contesto del progetto,
>   il contesto della run, la nota di ripresa e la coda. `scrubOutgoing` è
>   quello più la regola delle righe `NOME=valore` e i valori del `.env` da 8 caratteri: lo
>   usano i risultati degli strumenti, gli allegati, le risposte e le risorse MCP (i titoli
>   delle chat compresi), ciò che una run registra o esporta, la ricerca (la query di riserva
>   compresa, col percorso del progetto), nlm e l'export Obsidian. Quest'ultimo passa prima dal
>   filtro del vault (che da solo lascia passare circa un token su 77), poi da `scrubOutgoing`
>   coi valori dei token letti **una volta** da chi chiama (`VaultInput.knownSecrets`: gli
>   estratti non rileggono i file dei token) e col `.env` del progetto della nota (la cartella
>   della run o del progetto), che l'isolate legge. L'isolate dell'export parte con `$HOME` di
>   default: `exportVault` gli passa la home dell'app di chi chiama (`VaultRequest.appHome`,
>   `appHomeDir`) e la imposta per prima cosa, così le letture di file del progetto, dei
>   token e il controllo dei percorsi vietati ai lettori usano quella home.
>   `OllamaService` esegue `scrubSecretValues` su ogni messaggio prima dell'invio, ponte cloud
>   compreso: l'ultimo filtro. La regola della chiave PEM è una sola, scritta uguale in Dart
>   (`vault_privacy.dart`) e in Go (`front.go`), fissata da `gateway/contract/pem_cases.json`.
>   Le forme note e la loro sostituzione girano su ogni richiesta, quindi in tempo lineare:
>   un JWT comincia solo dove comincia una sequenza base64url (un `eyJ` dentro `_eyJ_eyJ…`
>   no), e i tratti nascosti crescono fino alla parola intera una volta sola per parola;
>   ogni forma ha i suoi testi ostili da 1 MiB in `known_forms_linear_test.dart`. In Go le
>   sole espressioni regolari (`bpgw_`, `AGE-SECRET-KEY`) sono RE2, lineari.
> - **Cartelle segrete e lettori.** `gateway`, `social`, `env_vault` e `device_link` sono
>   cartelle segrete per gli strumenti dell'agente, confrontate per percorso fisico anche con
>   un `~/.brainiac` spostato. L'ingresso per tutte e quattro è `appSecretRefusal`
>   (`execution_policy.dart`): `isGatewaySecretPath` copre `gateway` e `social`,
>   `isEnvVaultPath` ha il suo `envVaultRefusal`, `isDeviceLinkPath` il suo. I lettori del progetto e gli
>   allegati rifiutano **qualunque** percorso fisico dentro `~/.brainiac`
>   (`isOffLimitsToReaders`), e le scritture di servizio rifiutano lo stesso insieme.
> - **Scritture di servizio a un descrittore.** Prima di creare qualunque cartella,
>   `writeBookkeepingFile` rifiuta un link nel file, nella sua cartella e in ogni cartella
>   sopra fino a `.brainiac` compreso (`agents/`, `skills/`, `proposals/`, `.brainiac`
>   stesso): una cartella vera dentro un `.brainiac` collegato altrove è altrove. Un link
>   sopra `.brainiac`, sulla strada del progetto, resta della persona. Poi fissa il realpath
>   della cartella, che dev'essere il realpath del progetto seguito da `.brainiac/…` (un link
>   messo nel frattempo è rifiutato). Su Linux e Android apre quella cartella come descrittore
>   (`O_PATH`, il cui percorso in `/proc` dev'essere ancora quello fissato) e da lì in poi
>   risolve ogni nome dentro di essa: la cartella privata `.bk-` 0700 (`mkdirat`, poi un suo
>   descrittore), il temporaneo con `openat(O_CREAT|O_EXCL)` (dart:ffi, `posix_fd.dart`), il
>   percorso del descrittore controllato in `/proc` prima di scrivere, poi `fsync` su quello
>   (e `fchmod` al vecchio permesso, solo quando si sostituisce un file che c'era già), e la
>   rinomina finale con `renameat` dal descrittore di `.bk-` a quello della cartella fissata:
>   il file non può finire fuori dalla cartella fissata, qualunque cosa venga spostata o
>   collegata lungo il percorso. Se la cartella fissata non è più al suo percorso (un
>   `.brainiac` scambiato con un link dopo la scrittura) il salvataggio è rifiutato prima della
>   rinomina, e dopo se lo scambio cade in mezzo (il file resta nella cartella fissata,
>   ovunque sia stata spostata); un bersaglio diventato link si toglie e si rifiuta. La
>   pulizia (`unlinkat`, `rmdir`) non scende mai nelle cartelle. Fuori da Linux e Android la
>   rinomina resta per percorso (limite noto). Il kit del brand e il logo dell'identità scrivono così; il kit legge
>   le sue sorgenti da un descrittore controllato.
> - **File dei token.** Ponte Go (`readToken`) e Dart (`readGatewayTokenFile`) leggono la
>   prima riga, senza spazi attorno, leggendo al massimo 4 KiB e decodificando solo quella; una
>   prima riga vuota, o con spazi, NUL o byte non UTF-8 dentro, non è un token, e la forma non
>   si controlla (la stessa regola vale per i token Meta). Una coda dopo la prima riga, anche
>   oltre 4 KiB o non UTF-8, come la lascia il `remember` di un `brainiac-mcp` vecchio, non
>   revoca più un client valido all'avvio. Un file senza a capo e più grande di 4 KiB, in Dart,
>   non è un token (il ponte Go prenderebbe i primi 4 KiB: qui è più severo).
> - **Il binario stdio si giudica dai suoi byte.** Corregge il timbro `build/brainiac-mcp.json`
>   del giro precedente, che non decide più niente, e il controllo con `--version` di una
>   prima versione di questo giro. Il binario porta nei byte il marcatore
>   `brainiac-mcp scrub=N` (`mcpScrubMarker`; `--version` stampa la stessa riga, per le
>   persone); la pagina Connessioni lo cerca nel file, su un isolate, **senza eseguirlo**: un
>   file di `build/` può averlo messo un agente, e aprire la pagina lo farebbe girare fuori
>   dal recinto di `run`. Confronta `N` con `kMcpScrubLevel` (oggi 5). Un binario senza
>   marcatore, o con un livello più basso, è vecchio: la pagina chiede di ricostruirlo e non
>   lo mette né nel `--fallback` di Claude Code né nei comandi di Codex e Cursor. Non è
>   un'autenticazione: dice quanto è vecchia la compilazione, non chi l'ha fatta. Il comando
>   di compilazione è quello semplice, senza file accanto. L'estensione sale a 1.4.0 insieme
>   al livello: una 1.3.0 porta un `brainiac-mcp` di livello 2 o 3, e la pagina la dà per
>   vecchia. Il giro dello scrubber del 2026-11-24 (righe di grep, `NOME: valore`) porta il
>   livello a 5 e l'estensione a 1.4.1.
> - **Fronte Go.** `redact` scorre ogni stringa decodificata: elenco delle risorse, modelli,
>   istruzioni di `initialize` ed errori del cuore compresi; ogni risposta senza token ha una
>   scadenza di scrittura e `OPTIONS *` è presidiato.
>
> **Limiti noti.**
> - Una scrittura rifiutata attraverso un link vale anche per i link che restano dentro il
>   progetto (`.brainiac/rules.md -> ../AGENTS.md`, `memory.md -> ../docs/memory.md`,
>   `.brainiac` stesso un link, o una sua cartella come `skills -> ../skills`): l'app non ci
>   salva più niente, nemmeno nelle sottocartelle (`agents/`, `skills/`, `proposals/`,
>   `identity/`). `remember` dice quale file è un
>   link; i pannelli Regole e Descrizione e gli archivi di ricerca, craft e grafo rispondono
>   solo con un errore generico.
>   Le letture funzionano. Rifiutare i link che escono dal progetto è voluto; quelli che
>   restano dentro si potrebbero scrivere, e restano da decidere.
> - Un'estensione di Claude Desktop 1.0–1.2 rimasta installata esegue il suo vecchio
>   `brainiac-mcp`, che non filtra e che l'app non può correggere: va reinstallata la 1.4.1.
>   L'app non rileva l'estensione installata; la pagina guarda solo `build/brainiacplus.mcpb`.
> - Fuori da Linux e Android le scritture di servizio usano un temporaneo con nome casuale,
>   senza il descrittore controllato (`posix_fd.dart`: `posixFdSupported` è vero su Linux e
>   Android).
> - Una chiave PEM scritta in un'altra forma non si nasconde per forma: con prefissi di riga
>   (`#`, `;`, `>`, il `-` di un diff), spezzata in più stringhe concatenate, dentro un JSON
>   dentro un JSON, o con tutto il PEM in base64. Restano i filtri per valore noto e la riga
>   `NOME=valore`.

### 6.8 Impacchettamento

- Codice in `gateway/` *(scelta mia)*: modulo `brainiacplus/gateway`, `go 1.27`. Il
  vecchio `go_backend/` lascia il posto: le parti buone (`redact`, `transportError`, il
  client con timeout e i loro test) si spostano con `git mv` in `gateway/internal/meta/`;
  Gin, rotte e modelli si tolgono. Prima, un tag `archive/go-backend`.
- `linux/CMakeLists.txt` compila il gateway (`go build -trimpath -ldflags "-s -w"`, con
  `GOTOOLCHAIN=local`) e lo installa in `libexec/` del bundle. In release la mancanza di
  Go è un errore; in debug un avviso, e l'app gira senza gateway *(scelta mia)*.
- `tool/mcpb/build.sh` mette nel `.mcpb` il ponte (`brainiac-gateway`) e `brainiac-mcp`;
  il manifest lancia `brainiac-gateway bridge`.
- La release e l'rsync di oggi lo portano in `~/.local/opt/brainiac_plus` senza passi a
  mano.

### 6.9 Prove

- **Go:** test per pacchetto con `-race`; `httptest` per l'HTTP; un cuore finto sui tubi;
  un Graph finto (`httptest.Server`) con risposte registrate; i bersagli di fuzzing.
- **Dart:** il router del contratto con le fixture; il provider del ciclo di vita con un
  processo finto; le card in Connessioni; le guardie (nessun token nei log, nessuna
  scrittura social senza approvazione, la 9466 riservata, i file dei token protetti).
- **Parità MCP:** per ogni strumento e risorsa, la risposta via gateway uguale byte per
  byte a quella di `brainiac-mcp` sugli stessi file.
- **Contratto:** le stesse fixture in `gateway/contract/` per tutte e due le suite.
- **Dal vivo, solo a richiesta:** `GATEWAY_LIVE=1` (un client MCP vero via HTTP) e
  `SOCIAL_LIVE=1` (solo letture). Le scritture dal vivo solo con l'ok della persona ogni
  volta, perché pubblicano davvero.
- **Gate:** i tre di Flutter, più in `gateway/`:
  `gofmt -l . && go vet ./... && go test -race ./... && govulncheck ./...`.

## 7. Approcci considerati

Dalla ricerca, opzioni 4, 6 e 7:
- **4, Go pieno** (riscrivere il cuore): scartata, mesi di lavoro senza un guadagno
  visibile senza riscrivere l'agente.
- **6, gateway Go al bordo, cuore Dart**: **scelta dall'utente** (D2, «procedi»).
- **7, lo stesso backend in Dart dentro l'app**: costa meno, ma con un pacchetto MCP poco
  usato e la rete nell'isolate dell'interfaccia. Resta la riserva se lo spike non
  convince.

## 8. Tappe

Due piani le scompongono in compiti: `docs/superpowers/plans/2026-11-22-go-gateway.md`
(parte A, tappe 0–3) e `docs/superpowers/plans/2026-11-22-go-gateway-social.md`
(parte B, tappe 4–6).

0. **Fondamenta**: regola delle dipendenze Go, `go_backend/` → `gateway/`, codice Dart
   morto via, documenti.
1. **Spike** usa e getta: Claude Code sull'app viva via HTTP, la foto Instagram con
   appoggio sulla Pagina; misure; si va avanti solo se passa le condizioni della
   ricerca.
2. **Scheletro**: gateway, contratto, ciclo di vita, registro dei client,
   impacchettamento.
3. **MCP alla pari** con `brainiac-mcp`, e il ponte di Claude Desktop.
4. **Social, letture**, e ritiro del server Python.
5. **Social, scritture** con approvazione; poi `chat_send`.
6. **Pubblicazioni programmate.**
7. **Telefono**, solo alle condizioni di «Il telefono».

## 9. Decisioni

Prese dall'utente il 2026-11-22:
- **D1** cosa si aspetta da Go: librerie dell'ecosistema, prestazioni e leggerezza, un
  backend vero. Non servizi sempre accesi.
- **D2** per chi è il backend: Claude Code e agenti, e social Facebook/Instagram; poi, se
  conviene, telefono e iPhone; «procedi a creare un piano super dettagliato».
- **T1** toolchain: aggiornare il Go di sistema alla 1.27 (fatto: vedi «Ambiente»).
- **T2** scritture social: reel e video Instagram, foto e caroselli Instagram, post e foto
  della Pagina Facebook, risposte ai commenti.
- **T3** foto Instagram: appoggio sulla Pagina Facebook, da provare per primo.
- **T4** Claude Desktop: ponte con riserva.
- **T5** codice Dart morto del vecchio backend: toglierlo tutto. Server Python
  `instagram-mcp`: ritirarlo dopo la parità delle letture (la registrazione in Claude
  Code; la cartella resta all'utente).

## 10. Ambiente

- 2026-11-22: Go **1.27.4** (`go1.27.4.linux-amd64.tar.gz`, 70.680.823 byte, SHA-256
  verificato con quello pubblicato da go.dev) al posto della 1.23.5 in `~/go`. Cache dei
  moduli (`~/go/pkg/mod`, `~/go/pkg/sumdb`) intatta, compresa la 1.26.0 scaricata per
  errore il 21 novembre. La vecchia distribuzione è in `~/go-1.23.5-backup` (269 MB),
  per l'utente da cancellare. Gate di `go_backend/` verde con la 1.27.4.
- Resta il vecchio avviso «both GOPATH and GOROOT are the same directory»: `~/go` è
  insieme l'installazione di Go e la cartella dei moduli. Si toglie spostando `GOPATH`
  altrove (compito facoltativo della tappa 0, con l'ok dell'utente).
- 2026-11-23, Meta: l'app è **«BraniacPlus»** (id `2102048307277114`, del portfolio
  Cotton Mouth 999 Club), caso d'uso Instagram con la configurazione «API Instagram
  (accesso unificato)» (id `1841646910191902`, token dell'utente di sistema che non
  scade, otto permessi: `ads_management`, `ads_read`, `instagram_basic`,
  `instagram_manage_messages`, `instagram_manage_comments`, `instagram_content_publish`,
  `instagram_manage_insights`, `instagram_manage_events`). Tester di Instagram:
  `account-personale`, `cm.999club`, `altro-account-1`, `altro-account-2`; il token copre i primi
  due (gli altri due sembrano account personali). Il token vive oggi in
  `~/.config/instagram-mcp/ig_token` (server Python), non in `~/.brainiac/social/`.
- Sito dell'app: `https://cm999club.vercel.app` (account Vercel `cm999club`, repository
  locale `~/sviluppo/cm999club-site`): privacy, condizioni e cancellazione dati sono
  nelle impostazioni dell'app; `https://cm999club.vercel.app/instagram/callback` è
  l'URL di reindirizzamento della configurazione (mostra il codice da copiare e lo
  toglie dalla barra degli indirizzi). Meta rifiuta `localhost` come reindirizzamento.
- Server Python: repository privato `cm999club/instagram-mcp` (storia della sola
  cartella, `main` = `2387ad4`); in `~/ai` non c'è un remote. Lo script
  `exchange-code --clipboard` scambia il codice del login unificato con la chiave
  dell'app, tutto dagli appunti.
- Ponte fino a B5: dal 2026-11-23 BrainiacPlus ha il server Python fra i suoi
  `mcpServers` (nome `instagram`, `trusted`, con un `hint` che presenta didascalie,
  commenti e messaggi come dati), così l'agente dell'app legge Instagram prima del
  gateway. B5 lo toglie.

## 11. Cosa resta al costruttore

I nomi dei pacchetti e dei file Go oltre a quelli scritti qui; la forma dei messaggi oltre
al saluto e ai campi elencati (con le fixture come verità); le frasi dell'interfaccia
oltre a quelle citate; la rotazione del log; il disegno delle card, con `GlassCard` e
`AppIcons`.

## 12. Le mie scelte, da controllare

Porta fissa 9466; canale interno sullo stdio del figlio; parità MCP byte per byte
calcolata dal codice Dart di oggi; strumenti registrati dinamicamente; token con prefisso
`bpgw_`, solo impronte salvate (tranne il file di Desktop); ponte di Desktop deciso una
volta per sessione; token social propri del gateway in `~/.brainiac/social/`, non quelli
del server Python; `is_ai_generated` sui contenuti generati; conferma con impronta
sulla stringa esatta dei parametri, 10 minuti, un uso; registro delle pubblicazioni;
pubblicazioni programmate una volta sola e mai in ritardo da sole; token social dagli
appunti con un pulsante, mai da un campo; permessi del «Unified Login» provati con una
lettura per famiglia invece di `debug_token`; ponte MCP del server Python in
BrainiacPlus fino a B5; partenza solo con un
motivo; riavvii con attesa crescente; niente
`PR_SET_PDEATHSIG`; cartella `gateway/` con `git mv` del codice buono e tag
`archive/go-backend`; Go obbligatorio solo nella build di release; `chat_send` dopo, col
permesso «Può far lavorare l'agente».

## 13. Fonti

- Ricerca: `docs/superpowers/specs/2026-11-22-go-integration-research.md`.
- Codice letto: `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart`,
  `tool/brainiac_mcp_server.dart`, `tool/mcpb/`, `lib/features/devices/phone_api/`,
  `lib/features/devices/providers/device_link_providers.dart`,
  `lib/features/ai_assistant/services/interaction_broker.dart`,
  `lib/features/ai_assistant/models/execution_policy.dart`,
  `lib/core/services/port_allocator.dart`, `lib/features/connections/`,
  `linux/runner/my_application.cc`, `go_backend/`, `~/ai/instagram-mcp/` (README,
  `server.py`, `set-token`).
- Revisione indipendente del 2026-11-22 (un costruttore senza contesto): sei domande e
  due affermazioni smentite dal codice, tutte risolte qui sopra.
- SDK MCP Go: [repository](https://github.com/modelcontextprotocol/go-sdk),
  [v1.7.0](https://pkg.go.dev/github.com/modelcontextprotocol/go-sdk@v1.7.0).
- Pubblicare su Instagram:
  [content publishing](https://developers.facebook.com/docs/instagram-platform/content-publishing/),
  [resumable uploads](https://developers.facebook.com/documentation/instagram-platform/content-publishing/resumable-uploads),
  [changelog](https://developers.facebook.com/documentation/instagram-platform/changelog).

## 14. Esito dello spike

Spike della tappa 1 (Task 5 del piano), 2026-11-23. Codice sul ramo `spike/go-gateway`
(`7fc94dd2`, da `d4cc469b`, mai unito): `spike/gateway/` (modulo Go a parte, SDK MCP
v1.7.0, Go 1.27.4 con `GOTOOLCHAIN=local`) e `spike/core_stub.dart` (`dart run`, JIT).

**Cosa gira.** Lo stub costruisce `BrainiacMcpServer` in memoria con gli argomenti di
`tool/brainiac_mcp_server.dart`, gli parla con un `MCPClient` di `dart_mcp` e avvia il
gateway come figlio. Il gateway chiede al cuore `hello` e `mcp.tools.list`, registra il
solo `list_projects` con nome, descrizione e schema venuti dal Dart, e inoltra ogni
chiamata come `mcp.tools.call`, una riga JSON per messaggio sul proprio stdin e stdout.
Token fisso dello spike, confrontato via SHA-256 a tempo costante; `Host` ammessi
`127.0.0.1:9466` e `localhost:9466`; ogni `Origin` rifiutato. Il cuore è un processo Dart,
non ancora l'app Flutter: il cuore dentro l'app arriva con la tappa 3 (Task 15).

**Misure** (stessa macchina; binari in `/tmp`, che qui è tmpfs):

| misura | valore |
|---|---|
| binario, `-trimpath -ldflags "-s -w"` | 8,8 MB (8.802.567 byte), collegato a libc |
| dal lancio alla prima risposta 200 a `/health` (cronometro dello stub da prima di `Process.start`, sonda ogni ms) | 4,5–6,3 ms nei 5 avvii dopo il primo; 10,0 ms al riavvio dopo un `kill -9`; 29,6 e 32,9 ms al primo avvio di uno stub appena partito (JIT freddo) |
| di cui nel gateway, da `main` all'ascolto, saluto e `mcp.tools.list` compresi | 0,9–1,7 ms (11–12 ms col cuore freddo) |
| RSS a riposo (`VmRSS`, 6 thread) | 11,3 MB: 2,2 anonimi, 1,9 di file, 7,2 di pagine del binario su tmpfs (contate come shmem) |
| RSS dopo 101 chiamate a `list_projects` (18 thread) | 17,0 MB (7,3 anonimi); 17,1 MB dopo anche le due sessioni di Claude Code (`VmHWM` 17,1) |
| una chiamata via HTTP, sessione calda, 100 chiamate | mediana 6,05 ms, media 6,40, p95 8,43 |
| la stessa nel cuore da solo, in memoria | mediana 5,47 ms: la scansione di 39 progetti |
| il giro gateway → cuore → gateway | mediana 5,60 ms |
| la stessa su `brainiac-mcp` stdio di oggi (AOT), per confronto | mediana 4,60 ms |

Il gateway aggiunge circa 0,6 ms a chiamata, a confronto delle mediane (0,45 HTTP e SDK,
client compreso; 0,13 i tubi); il resto è la scansione, più lenta nello stub JIT che
nell'eseguibile AOT. La ricerca misurava 13,5 MB a riposo per il vecchio backend Gin.

**Parità.** Un client Go (l'SDK ufficiale) chiama `list_projects` su `brainiac-mcp`
compilato da questo albero e sul gateway, sugli stessi file: testo identico byte per byte
(5.864 byte, SHA-256 `7e27ef68…9987669c`, confermato da `cmp`); identici anche il
risultato intero e la definizione dello strumento, ricodificati dallo stesso encoder (6.062
e 220 byte). Lo stesso testo, byte per byte, arriva al client dell'SDK MCP TypeScript
(1.29.0), la famiglia di client che Claude Code incorpora.

**Claude Code** 2.1.281, `claude -p --strict-mcp-config --mcp-config <file temporaneo>`
(niente `claude mcp add`; file cancellato dopo). Due esecuzioni. In tutte e due Claude
Code si collega via HTTP col token (`brainiac-spike: connected`), elenca
`mcp__brainiac-spike__list_projects` e non manda `Origin`. La prima richiesta porta
`Mcp-Protocol-Version: 2026-07-28` e l'header `Mcp-Method`; la seconda nessuna versione
(l'`initialize`), e da lì la sessione resta su `2025-11-25`. Il modello però non è
partito, per l'autenticazione della CLI annidata e non per il gateway: la prima volta il
token della sessione ospite (il desktop) è stato rifiutato (401); la seconda, senza le
variabili della sessione ospite, la CLI ha usato le sue impostazioni
(`ANTHROPIC_BASE_URL` in `~/.claude/settings.json`) e il gateway AI lì configurato ha
risposto 403, chiedendo una carta di credito. Quindi **Claude Code non ha chiamato lo
strumento**: il `tools/call` è provato coi due SDK, non da dentro Claude Code. Lo chiude
una sessione di Claude Code col modello funzionante: la prova dal vivo del Task 17.

**Uccisioni e chiusure.**
- `kill -9` del gateway: lo stub se ne accorge dopo 1,4 ms e resta vivo; il suo cuore
  risponde ancora a `list_projects` in memoria (6,8 ms). La porta si libera e un gateway
  nuovo la riprende subito (prima risposta a `/health` in 10,0 ms).
- `kill -9` dello stub: il gateway legge la fine dello stdin e scrive `exit: stdin closed`
  11,8 ms dopo; dopo 12,7 ms il processo non c'è più. Il controllo di `getppid` ogni 2 s
  non è servito.
- Chiusura pulita (lo stub chiude lo stdin del gateway): uscita 0 in 0,1–1,2 ms.

**Token e bordo** (curl): senza token 401, token sbagliato 401, con `Origin` 403, `Host`
estraneo 403, token giusto 200; nessun ascolto su `::1` né sull'indirizzo della LAN.

**Le condizioni della ricerca** («Raccomandazione», «Condizioni dello spike»):
1. *Claude Code collegato via HTTP all'app viva, con un token, e uno strumento in sola
   lettura che risponde come quello di oggi*: **passa in parte.** Collegamento e token di
   Claude Code provati fino a `tools/list`; risposta identica byte per byte provata coi
   client Go e TypeScript. Manca la chiamata fatta da Claude Code stesso, fermata
   dall'autenticazione del suo modello in questo ambiente. L'«app viva» qui è lo stub
   Dart.
2. *Un crash del gateway che non tocca l'app, e un crash dell'app che spegne il gateway*:
   **passa**: lo stub resta su e se ne accorge in 1,4 ms; il gateway esce 12,7 ms dopo la
   morte dello stub, contro l'1 s di «Ciclo di vita».
3. *Un costo di memoria e di avvio piccolo (decine di MB, meno di un secondo)*: **passa**:
   11–17 MB di RSS, 5–10 ms alla prima risposta (33 ms al massimo, a freddo).
4. *La release che costruisce e installa il gateway senza passi a mano*: **non provata
   qui**; la verifica il Task 12 (CMake). Lo spike mostra solo che `go build` con
   `GOTOOLCHAIN=local` funziona, dopo aver scaricato una volta da proxy.golang.org le 11
   dipendenze dell'SDK che mancavano nella cache: una build senza rete ha bisogno della
   cache dei moduli, o di `vendor/`.

**Verdetto:** nessuna condizione fallisce, quindi nessun motivo per passare all'opzione 7.
Due restano aperte: la 1, finché Claude Code non chiama lo strumento (Task 17), e la 4
(Task 12).

**Da portare nel codice vero:**
- `signal.Ignore(SIGPIPE)`, come nello spike: per la documentazione di `os/signal`, senza,
  una scrittura su stdout o stderr dopo la morte dell'app ucciderebbe il gateway col
  segnale invece di farlo uscire pulito (non provato senza). Con l'app morta anche stderr
  è perso: lo spike scrive anche in un file (`SPIKE_GATEWAY_LOG`).
- `auth.RequireBearerToken` rifiuta un `TokenInfo` senza scadenza; i token dei client non
  scadono, quindi `AllowMissingExpiration: true`.
- L'SDK Go, dal suo codice, rifiuta già da sé un `Host` non di loopback sugli indirizzi
  di loopback; il controllo della spec (`Host` esatto, niente `Origin`) gli sta sopra e
  lascia passare tutti i client provati: Claude Code, i due SDK, curl.
- Claude Code apre con una richiesta `2026-07-28` e poi passa a `2025-11-25`: con l'SDK
  v1.7.0 funziona così com'è, ma il Task 16 la tenga in una prova. `dart_mcp` 0.5.2
  arriva solo alla `2025-11-25`, e il cuore non vede la versione del client.
- Nello spike `serverInfo` e `instructions` sono del gateway
  (`brainiacplus-gateway-spike`): per la parità piena vanno presi dal cuore come gli
  strumenti (Task 15–16). La definizione di `list_projects` passata da `mcp.Tool`
  dell'SDK è arrivata intatta; per gli altri strumenti va controllato campo per campo,
  perché un campo che `mcp.Tool` non conosce si perderebbe.
- Il binario è collegato a libc (il resolver cgo di `net`); `CGO_ENABLED=0` lo farebbe
  statico: da decidere nel Task 12.
