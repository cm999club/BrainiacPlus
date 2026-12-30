---
paths:
  - "lib/core/{whatsapp,n8n,seo,local_services,google,echo,instagram}/**"
  - "lib/features/connections/{whatsapp,n8n,seo,local_services,google,echo,instagram}/**"
  - "lib/{core,features/connections}/external_tools/**"
  - "lib/features/connections/dependencies/**"
  - "lib/core/platform/{dependencies,dependency_probe,system_install,system_installer,tool_downloads,tool_download_installer}.dart"
  - "lib/features/connections/connections_screen.dart"
  - "lib/features/ai_assistant/services/{whatsapp,seo,instagram}_tool.dart"
  - "lib/core/services/instagram_cli_service.dart"
  - "lib/**/mcp_server_templates.dart"
  - "lib/core/platform/docker_locator.dart"
---

# Connessioni

Ciò che l'app collega dalla pagina «Connessioni»: servizi locali, WhatsApp,
n8n, SEO, Google, Echo, Instagram, 3D. Codice in `lib/core/<servizio>/` (Dart puro)
e `lib/features/connections/<servizio>/`. Git, GitHub, GitLab e i client del
gateway hanno le loro regole (`github.md`, `gateway.md`).

## Da non rompere

- Solo loopback, mai un rimando a un altro host. Due eccezioni, sotto: gli
  Echo, che stanno nella rete di casa, e Instagram, solo verso Meta.
- I servizi restano container, unità o script: mai processi figli dell'app.
- Le chiavi stanno in cartelle segrete di `~/.brainiac`
  (`segreti-in-uscita.md`), mai nelle impostazioni né in argv.
- **WhatsApp non risponde mai da solo** (scelta dell'utente, 2026-12-10): un
  messaggio parte solo se la persona lo ordina. L'ordine scritto da lei con un
  destinatario certo vale come conferma (scelta dell'utente, 2026-12-30);
  in ogni altro caso c'è la card.
- **Niente esce su Instagram senza il sì della persona** a quel contenuto
  esatto, col video davanti agli occhi.
- Nessuno script di statistiche va nel sito della persona senza che lo chieda.
- Un file compose senza l'intestazione dell'app è della persona: non si tocca.
- `sculta` è **GPL-3.0**: solo programma esterno, mai il suo codice nell'app.

## Servizi locali (`core/local_services/`)

- Un catalogo solo, `kLocalServices`: un'integrazione nuova sul loopback è una
  riga lì, con i suoi sistemi (`onlyOn`) e come si installa (`installId`).
- Le pagine web si aprono **dentro l'app** in `LocalWebScreen` (vista comune
  `core/webview/embedded_web_view.dart`): `loopbackPageAllows` vuole http, host
  di loopback e porta esatta.
- Il kit (`service_kit.dart`) scrive i compose di SearXNG e n8n solo se
  mancano: immagini fissate, porte su `127.0.0.1`, segreti 0600.

## Dipendenze (`core/platform/dependencies.dart`)

- Un elenco solo dei programmi che servono all'app, sistema per sistema: un
  programma nuovo è una riga lì, più la ricetta in `system_install.dart`. Poi
  `dart run tool/dependency_map.dart --write` per `docs/DIPENDENZE.md`.
- Su Linux ciò che apt ha troppo vecchio si scarica dal sito ufficiale a
  versione fissata, con SHA-256 (`tool_downloads.dart`), senza password. Un
  comando della persona in `~/.local/bin` non si sostituisce mai.
- Design: `docs/superpowers/specs/2026-12-28-dependencies-design.md`.

## Strumenti esterni (`core/external_tools/`)

- Una pagina con ogni programma di terze parti a versione fissata: la nostra,
  la più nuova, il passaggio con un clic e il ritorno. **Niente si aggiorna da
  solo** e nessun controllo in sottofondo (scelta dell'utente, 2026-12-24).
- La versione resta nel file del suo servizio: il catalogo
  (`external_tools_providers.dart`) la legge, non la copia. Uno strumento nuovo
  a versione fissata = una voce lì.
- Alzare una versione fissata vuol dire avviarla davvero e aggiornare
  `kTriedVersions`; senza, la pagina dice «non ancora provata».
- I servizi Docker salgono solo alla nostra versione: tengono dati e non si
  torna indietro.
- Blood tiene più versioni insieme (`ToolChange.toolchain`): si aggiunge la
  nuova e i progetti restano su quella scritta nel loro `package.blood`. Su
  Windows il suo comando non sa farlo: la riga dà quello da copiare.
- La versione scelta dalla persona vince su quella dell'app: chi riscrive una
  configurazione (come Google) la conserva.

## WhatsApp personale (`core/whatsapp/`)

- Lo installa la card con «Installa» (28/12/2026): immagine fissata in
  `service_kit.dart`, chiave admin creata dall'app in `~/.brainiac/whatsapp`
  (`openwa.env` per il container, `admin.key` per la card), mai in `~/ai`. Un
  `whatsapp.yml` senza la nostra intestazione è della persona e resta suo.
- Un OpenWA tutto nostro: container `openwa-personale` di
  `~/ai/compose/whatsapp.yml`, porta 2790. Quello di un altro progetto,
  `openwa-api` su 2785, non si tocca mai.
- Client `OpenWaClient`, container `OpenWaContainerControl` (stesse cautele di
  ComfyUI, `immagini.md`). Chiavi admin · lettura · invio in
  `~/.brainiac/whatsapp`, con invii programmati, bozze e registro
  (`WhatsappOutbox`).
- Lo strumento `whatsapp` (`whatsapp_tool.dart`: `chats`, `unread`, `read`,
  `send`, `draft`) c'è nella chat del PC e nei suoi lavori in background,
  collegato e con un motore **locale** (`whatsappToolFor`). Un'automazione ce
  l'ha solo per le chat che la persona le ha scelto, e ogni messaggio chiede
  (`automazioni.md`).
- `send` va a una persona o a un gruppo già fra le chat, mai a un canale.
  Parte da solo solo se `SendOrder` (`send_order.dart`) legge nelle parole
  scritte dalla persona l'ordine e quel destinatario, senza errori di
  battitura; l'interruttore è nella pagina WhatsApp (`sendsOnOrder`). Voce,
  telefono, Core e «Riprova» passano sempre dalla card.
- La card è `whatsapp:send` (`kWhatsappSendAction`): si decide in chat, sul
  Core e dal telefono. È l'unica approvazione che un
  telefono con `canRunAgent` può dare, col testo visibile («Invia» o «Non
  inviare»).
- Gli invii all'ora li manda `whatsappSchedulerProvider`, tenuto vivo dalla
  dashboard: ad app chiusa non partono.

## n8n

- Container di `~/ai/compose/n8n.yml`, porta 5678, nella rete compose di
  OpenWA; client `lib/core/n8n/n8n_client.dart`, chiave in
  `~/.brainiac/n8n/api.key`.
- La sezione «Workflow n8n» sta in fondo alla pagina Automazioni
  (`features/connections/n8n/n8n_section.dart`). L'agente lo usa col MCP di
  istanza di n8n, importato a mano con «Incolla configurazione».

## Strumenti SEO (`core/seo/`)

| Dove | Strumenti |
|---|---|
| Sul computer | lychee 0.24.2 (`~/.brainiac/seo/bin`, con SHA-256), Unlighthouse 0.20.0 (`npx`), Crawl4AI 0.9.7 (venv `~/ai/crawl4ai`, frase d'attribuzione sulla card) |
| In Docker | SerpBear 3010 · SEOnaut 9010 · Umami 3011 · Plausible CE 8010 |

- Versioni fissate; fonti e licenze nella spec. IO in `io/seo_machine.dart`.
- Lo strumento `seo` della chat (`links`, `speed`, `page`) legge soltanto, uno
  alla volta, ed è offerto solo se almeno uno è installato.
- Compose e `.env` (0600, segreti generati) in `~/ai/compose/seo/<id>/`,
  intestazione `GENERATED by BrainiacPlus`, progetto `brainiac-seo-<id>`;
  pagina in `SeoWebScreen`.

## Google (`core/google/google_workspace.dart`)

- Server MCP `google` = `workspace-mcp==2.10.2` (MIT, `uvx`, stdio,
  `--single-user`, a richiesta, non fidato di serie): Gmail, Calendar, Drive,
  Docs, Sheets, Slides, Forms, Tasks, Contatti; Chat e Apps Script spenti di
  serie.
- Nessun client OAuth nostro: la persona crea un «ID client OAuth» di tipo
  *Applicazione desktop* nel suo progetto Google Cloud.
- Tutto in `~/.brainiac/google`: `client_secret.json` (letto da
  `GOOGLE_CLIENT_SECRET_PATH`), `account`, `credentials/`, e `portability.json`,
  il permesso a parte per gli abbonamenti di Google Play (`consumi.md`).
- Il callback è fissato a `http://127.0.0.1:9467/oauth2callback`
  (`WORKSPACE_MCP_HOST`, `WORKSPACE_MCP_BASE_URI`, `WORKSPACE_MCP_PORT`). Non
  tornare ai valori di serie: `0.0.0.0:8000` è aperto alla rete e sulla porta
  di DS4.
- «Accedi con Google» chiama `start_google_auth`.
- Lo stesso accesso serve alle spese per le ricevute di Google Play in Gmail
  (`gmail_receipts.dart`, regole in `consumi.md`). Il token d'accesso si chiede
  con `refreshGoogleAccess`, mai un secondo modo.
- La pagina (rifatta il 2026-12-26) ha tre stati, `GoogleStep`: file da
  caricare, da accedere, pronta. Da pronta chiede a Google una volta per
  apertura cosa funziona (`google_health.dart`): sola lettura, il corpo delle
  risposte non si tiene.
- È un progetto indipendente: la riga sui marchi in fondo alla pagina resta, e
  nessun testo dice «partner» o «ufficiale».
- Icone dei prodotti Google: quelle ufficiali (scelta dell'utente,
  2026-12-26), da `GoogleProduct` e `GoogleArt`: file originali, mai
  ridisegnati, tinti o attenuati, sempre accanto al nome del prodotto. I
  colori di Google restano dentro le icone: Google chiede di non usarli nel
  resto dell'interfaccia.
- **Box in chat** (`features/connections/google/results/`): ogni risposta di
  Google ha il suo box (`GoogleToolPresenter`). Il testo di `workspace-mcp` si
  legge in `suite_results.dart`, il JSON dei server online in
  `hosted_results.dart`; se non si capisce si torna null, mai un box a metà
  senza dirlo (`more`). Un box apre solo indirizzi che passano da `googleLink`.
- Alzando la versione di `workspace-mcp` si rifanno le risposte di prova con
  `tool/google_results_fixtures.py`: se una forma cambia, i test lo dicono.
- **Altri servizi** (`google_remote_mcp.dart`, sezione in fondo alla card):
  Gemini Notebook, Colab con GPU, Maps, Analytics, BigQuery, Cloud Run, Cloud Storage e la
  documentazione, dai server MCP che Google tiene online. Un server nuovo = una
  voce in `GoogleRemoteService`, col permesso più stretto che accetta; mai
  `cloud-platform`, che apre tutto il Google Cloud della persona.
- Google non registra app da sé: l'accesso usa il client della persona, che va
  solo agli indirizzi esatti di `GoogleRemoteService` (`McpLogins.login`). Quei
  server elencano gli strumenti anche senza accesso: «collegato» si legge dal
  token salvato, non dalla connessione.
- Colab è il server ospitato, non `googlecolab/colab-mcp` (vuole un notebook
  aperto e `tools/list_changed`, che il client MCP dell'app non segue).

## Echo (`core/echo/`)

- Vecchi Echo sbloccati con `Gamer92000/echo-dot-assist` (MIT): l'app parla il
  suo protocollo (API nativa ESPHome, TCP 26053, Noise NNpsk0) al posto di Home
  Assistant. Un Echo serve un assistente per volta.
- **Lo sblocco non parte mai dall'app**: può rendere l'Echo inutilizzabile. La
  pagina mostra i comandi da copiare e apre le pagine del progetto.
- Un modello nuovo è una riga di `kEchoModels` (`echo_models.dart`): griglia,
  codice sotto l'Echo, passi della guida e disegno vengono da lì. I fatti (piazzole,
  discussione, stato) si rileggono dalla sua pagina in `devices/`, mai a memoria:
  una piazzola sbagliata rovina un Echo.
- I disegni sono nostri (`echo_art.dart`): niente foto né logo di Amazon.
- Si esce solo verso IPv4 privati o nomi `.local` (`isEchoHost`), e senza Echo
  collegati non si apre niente.
- La porta 9468 (`EchoReplyServer`) esiste solo mentre una risposta aspetta,
  solo sull'indirizzo del collegamento, solo per quell'Echo. Mai `anyIPv4`.
- Una frase dall'Echo passa da `answerFromRoom`: solo conversazione, mai
  un'approvazione.
- `echo_crypto.dart` non è a tempo costante: va bene per questo collegamento,
  non riusarlo altrove.
- L'Echo rinuncia dopo 30 s: a 20 s la risposta diventa un annuncio.

## Instagram (`core/instagram/`, dal 2026-12-28)

- Reel e storie **video** da un file del computer ai profili della persona, con
  l'API ufficiale di Meta (Graph v27.0) e la sua chiave. Dart puro: il gateway
  Go non è nei pacchetti macOS e Windows.
- Una porta sola, `InstagramPublisher.go`: una pubblicazione per volta, dalla
  pagina o dalla chat. Il sì vale per profilo, testo, collaboratori, etichetta
  AI, copertina e impronta SHA-256 del file: se i byte mandati hanno
  un'altra impronta non si pubblica.
- **«Non è uscito» lo dice solo un rifiuto di Meta**
  (`InstagramException.refused`). Dopo una risposta persa o illeggibile, o un
  guasto suo, si chiede a Instagram com'è finita, e se non si sa lo si dice
  (`InstagramProblem.unclear`). Due post uguali sono peggio di un errore.
- Una volta fuori, ciò che segue (link, registro) non può più farlo sembrare
  un errore.
- La chiave viaggia solo nell'intestazione, solo verso `graph.facebook.com` e
  `rupload.facebook.com`, senza seguire rimandi. Sta con profili e registro in
  `~/.brainiac/social` (`InstagramStore`).
- Serve una chiave «Unified Login» (`EAA…`): con una «Instagram Login» (`IG…`)
  Meta non accetta un file. Le foto vogliono un indirizzo pubblico: per ora no.
- Strumento `instagram` (`accounts`, `recent`, `check`, `publish`): solo nella
  chat del computer, mai in coda, dal telefono o a voce. I testi che arrivano
  da Instagram vanno al modello come dati. Vale anche con un motore cloud: sono
  i post pubblici della persona, e la chiave non passa mai dal modello.
- Il logo è il file del Brand Resource Center di Meta, mai ridisegnato;
  l'anteprima non imita Instagram, e la riga sui marchi in fondo resta.
- L'MCP ufficiale di Meta (`https://mcp.facebook.com/instagram`) il 2026-12-28
  non accettava un client sconosciuto: ricontrollarlo prima di aggiungere
  commenti o statistiche qui.
- Per **leggere** i commenti c'è ancora un ponte fra i `mcpServers`: il server
  Python `instagram` in `~/ai/instagram-mcp` (repository privato
  `cm999club/instagram-mcp`), col token dell'app Meta «BraniacPlus» in
  `~/.config/instagram-mcp/`; copre `account-personale` e `cm.999club`
  (parametro `account`). È registrato anche in Claude Code. La pagina offre
  quella chiave, non la prende da sola.
- Sito per privacy e reindirizzamento: `https://cm999club.vercel.app`.

## 3D

- Finestra «Aggiungi server MCP» (`mcp_server_dialog.dart`): un segnaposto di
  un modello (`/percorso/…`, `<…>`) diventa da solo un campo da riempire
  (`mcp_form_slots.dart`); un modello nuovo vuole anche gruppo e frase breve
  (`group`, `shortOf`). Spec `2026-12-29-mcp-add-dialog-design`.
- Modelli pronti in `mcp_server_templates.dart`: `blender` (`blender-mcp-rs`
  1.9.0, MIT, addon BlenderMCP su `127.0.0.1:9876`; di serie i 4 strumenti
  locali, quelli degli asset vanno in rete) e `sculta` (via `npx`; la
  versione sta solo in `scultaPackage`, `sculta3d_files.dart`).
- `obscura` (Apache-2.0, 0.3.0, dal 2026-12-29) legge pagine pubbliche senza
  Chrome: mai `--stealth`, sempre un `--user-agent` col suo nome, di serie i soli
  strumenti di lettura; per i siti con accesso resta lo strumento `browser`.
  Design: `2026-12-29-obscura-mcp-design.md`.
- Sculta è GPL-3.0-or-later: solo programma esterno, mai il suo codice qui.

## Sistemi

- **Linux**: tutto; le pagine web dei servizi si aprono nell'app.
- **macOS e Windows**: quelle pagine si aprono nel browser. Docker dai percorsi
  di `docker_locator.dart`; kit e voce di sistema provati sui runner
  (`test/macos/`, `test/windows/`). lychee non si installa dall'app: Homebrew
  su macOS, la pagina delle release su Windows, dove `npx` parte da `node.exe`
  e i file non hanno `chmod`.
- Echo: su Windows niente domande (manca l'ascolto, `voce.md`), restano volume,
  microfono e annunci; su macOS serve whisper.cpp e il permesso «rete locale»
  (`NSLocalNetworkUsageDescription`). Mai provato su un Echo vero.
- Docker si installa dall'app ovunque: Homebrew, winget, e su Linux con apt
  (`InstallVia.aptDocker`, una password; il gruppo `docker` vale dal prossimo
  accesso). Senza apt si apre la pagina di Docker.
- Instagram: uguale ovunque. Solo Linux con bubblewrap chiude i comandi
  dell'agente fuori da `~/.brainiac/social`: altrove la pagina lo dice prima di
  prendere la chiave (`instagramCommandsClosedProvider`). Senza FFmpeg manca
  solo il fotogramma dell'anteprima.

## Prove

- `test/core/{whatsapp,n8n,seo,google,local_services,echo,instagram}/`,
  `test/features/connections/`.
- Instagram gira su un finto Meta (`test/support/fake_instagram.dart`), anche
  sui Mac e Windows di GitHub. PNG della pagina: `INSTAGRAM_PNG=<cartella>
  [INSTAGRAM_STILL=<foto 9:16>] flutter test
  test/features/connections/instagram/instagram_png_test.dart`.
- PNG della pagina degli Echo: `ECHO_PNG=<cartella> flutter test
  test/features/connections/echo/echo_png_test.dart`.
- Col programma vero degli Echo, su Linux: `ECHO_LIVE=<copia di
  echo-dot-assist> flutter test test/live/echo_live_check_test.dart`.
- Registri veri e un vero passaggio di versione: `EXTERNAL_TOOLS_LIVE=1
  [EXTERNAL_TOOLS_VENV=<ambiente con crawl4ai>] flutter test
  test/live/external_tools_live_check_test.dart`.
- I server di Google, senza account: `GOOGLE_REMOTE_LIVE=1 flutter test
  test/live/google_remote_live_check_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-12-15-local-services-hub-design.md`,
  `2026-12-10-whatsapp-personale-design.md`,
  `2026-12-14-seo-tools-design.md`, `2026-12-20-google-workspace-design.md`,
  `2026-12-07-blender-sculta-mcp-design.md`, `2026-12-22-echo-dot-design.md`,
  `2026-12-24-external-tools-design.md`,
  `2026-12-26-google-section-redesign-design.md`,
  `2026-12-28-instagram-publishing-design.md`.
