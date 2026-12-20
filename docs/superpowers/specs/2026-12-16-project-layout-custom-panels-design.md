# Schermata del progetto su misura — design

Data: 2026-12-16 · Stato: proposta, da approvare · Prototipo cliccabile:
https://claude.ai/artifact/LVJXJWmymhjQx3VXUz8NM1

## Richiesta (parole dell'utente, riassunte)

- Ripensare tutta la pagina di un progetto, «personalizzabile al millimetro».
- Di default la chat al centro; se il progetto ha asset o documenti, una
  scheda stile «File» di iPadOS con miniature e anteprime.
- Ogni scheda si ridimensiona: col mouse su un lato compare una maniglia a
  metà di quel lato; tenendola premuta si allarga o restringe nello spazio
  intorno. Vale per **tutti** i pannelli, così si fissa nel layout quello
  che si vuole.
- **Priorità**: poter creare pannelli e schede proprie.
- Domanda: il browser (oggi una finestra a parte che parte da DuckDuckGo)
  va gestito dentro l'app? Lasciando la scelta di aprirlo fuori.

## Com'è oggi (letto nel codice)

- `project_detail_screen.dart` (3241 righe): chat (+ elenco conversazioni)
  | rail di contesto (Kit, App creative, Motore, Mappa del codice, Git) |
  colonna del codice; divisori `ResizableSplit`; console agganciata sotto.
  20 pannelli (`_panelTitles`) si sganciano in `FloatingPanel` (spostabili,
  ridimensionabili solo dall'angolo in basso a destra) o si chiudono.
- Disposizione salvata in `.brainiac/workspace.json`
  (`WorkspaceLayoutStore`: frazioni dei divisori, altezza console, rail,
  pannelli mobili, chiusi).
- Browser: il globo della chat apre la finestra WebKitGTK di
  `desktop_webview_window` (`app_webview.dart`), pagina iniziale
  `kWebviewStartPage = https://duckduckgo.com/`; è la finestra che lo
  strumento `browser` dell'agente guida (`agent_page_runtime.dart`, script
  messo prima di quelli della pagina). Dentro l'app esiste già una vista
  web vera: `EmbeddedWebView` su `webview_all` (servizi locali, WhatsApp),
  che esegue JavaScript (`callAsync`) ma senza script dell'agente.

## Proposta

### 1. Un solo modello: il layout è un insieme di pannelli in una griglia

- La pagina del progetto diventa un'area di lavoro sotto la barra del
  titolo. Ogni cosa è un **pannello** con un rettangolo (`x, y, w, h`) a
  passi di 8 px («al millimetro»), anche la chat e la console.
- **Fissati** (predefinito): non si sovrappongono mai. Spostare per la
  testata va solo in posti liberi; ridimensionare da un lato si ferma al
  vicino di quel lato (16 px di distacco) o al bordo: è lo «spazio
  circostante». **Mobili** (puntina): sopra gli altri, come gli attuali
  `FloatingPanel`.
- **Maniglie**: una striscia di 14 px su ogni lato; al passaggio del mouse
  compare una pillola arancio al centro di quel lato; durante il
  trascinamento la testata mostra `L×A · x,y`. Tastiera: con il pannello a
  fuoco, Alt+frecce sposta, Alt+Maiusc+frecce ridimensiona (8 px a colpo),
  per chi non usa il mouse.
- **Layout salvati**: «Predefinito» (chat al centro, scheda File se ci sono
  asset), «Studio», e quelli della persona, per progetto. Un pannello
  nuovo va nel primo spazio libero; se non c'è, entra mobile e lo dice.
- La finestra che cambia misura scala i rettangoli in proporzione
  (frazioni salvate, non pixel), con minimo 240×140 per pannello.

### 2. Pannelli tuoi (priorità)

«+ Crea pannello» apre un foglio con i tipi:

| Tipo | Cosa fa | Dati |
|---|---|---|
| Nota | testo libero, Markdown | file `.md` nel progetto, scelto dalla persona |
| Lista | cose da fare con spunte | nel file del layout |
| Cartella | una cartella del progetto in miniature | percorso relativo |
| Pagina web | un indirizzo fisso, dentro l'app | URL |
| Pulsanti | comandi (`run`/`test` del manifest), pagine dell'app, frasi all'agente | azioni già esistenti (`voiceActionRegistry`, manifest) |
| Widget | un widget della plancia (GPU, disco, git…) | `tileRegistry` |
| Pannello esistente | uno dei 20 di oggi, in copia | id |
| Fatto dall'agente | lo descrivi, l'agente scrive un piccolo HTML | proposta da accettare |

Nome e colore sono della persona. I pannelli creati stanno in una
**libreria personale** (`~/.brainiac/panels/`, mai nel progetto: lì
scrivono gli agenti) e si riusano in ogni progetto; il layout del progetto
li nomina per id.

**Fatto dall'agente**: l'agente non scrive mai il layout. Propone un
pannello (HTML+JS in un file fermo, come le proposte della stanza 3D);
solo la persona lo accetta. Gira in `EmbeddedWebView` senza rete
(`loopbackPageAllows` più stretto: nessuna navigazione), e legge dati solo
dai canali che la persona spunta (file del progetto in sola lettura, un
servizio locale), filtrati da `scrubOutgoing`.

### 3. Scheda File stile iPadOS

- Compare da sola nel layout Predefinito quando il progetto ha file in
  `assets/`, `inbox/`, `exports/` o allegati della chat.
- Griglia di miniature che si adatta alla larghezza (allargando la scheda
  crescono le colonne), filtri Tutti · Media · Documenti, ordinamento.
- Clic = anteprima nella scheda (immagine grande, prima pagina del PDF,
  testo del Markdown, fotogramma del video) con «Apri nell'editor»,
  «Allega alla chat», «Mostra nella cartella». Trascinare una miniatura in
  chat la allega.
- Miniature in cache in `~/.brainiac/thumbs/` (impronta del file), mai nel
  progetto. Percorsi controllati come l'Hub del telefono (niente link,
  niente nascosti né chiavi).

### 4. Browser: risposta onesta e proposta

Sì, conviene averlo **dentro l'app come pannello**, con la scelta per
link: «Nella app» · «Finestra» · «Browser esterno».

- Pro: sta nel layout accanto alla chat, si ridimensiona come il resto,
  niente gestione di finestre (su Wayland la finestra accanto non si può
  neanche posizionare); è la direzione già presa per WhatsApp e i servizi
  locali (2026-12-14/15).
- Contro, da verificare prima di promettere: lo strumento `browser`
  dell'agente oggi conta su uno script messo **prima** di quelli della
  pagina (`agent_page_runtime.dart`); in `webview_all` serve un
  equivalente (user script a inizio documento). Se manca, l'agente guida
  il pannello solo dopo il caricamento (più debole) e la finestra resta la
  via per l'agente. Cookie e accessi importati da Chrome vanno portati
  nello stesso archivio.
- Pagina iniziale: non DuckDuckGo ma una pagina nostra con l'indirizzo
  del progetto che gira (`localhost:…`), gli artefatti HTML della chat, i
  servizi locali e la ricerca (SearXNG se acceso, poi DuckDuckGo).

### Esito della fase 2 (2026-12-16)

Cosa c'è davvero, diverso da sopra dove indicato:

- Tipi fatti: **Fatto dall'agente**, **Pagina HTML**, **Nota**,
  **Documento**, **Cartella**, **Pagina web** (`CustomPanelKind`,
  `features/dashboard/layout/custom_panels.dart`), poi **Lista** (le righe
  `- [ ]` di un file `.md` del progetto: spunte e righe nuove scritte
  subito, il file riletto quando cambia, così anche l'agente spunta),
  **Pulsanti** (Avvia · Compila · Test del progetto, spenti se il progetto
  non li ha, e frasi che vanno alla chat nella sua modalità) e **Widget**
  (un tipo del `tileRegistry` salvo il Core, dal vivo, alla misura minima
  e scalato come i pannelli della stanza 3D). Pannello esistente resta da
  fare.
- Niente libreria comune: i pannelli stanno **per progetto** in
  `~/.brainiac/custom_panels.json` (`CustomPanelStore`, chiave
  `CloudEngineStore.keyFor`, scritto con `writeGatewayTokenFile`), mai nel
  `.brainiac/` del progetto. Il file mostrato resta nel progetto.
- «Fatto dall'agente» anticipa una parte della fase 5: il foglio crea il
  pannello su `pannelli/<nome>.html` e manda alla chat la richiesta
  (`agentPanelRequest`: un file HTML autonomo, dati letti ora e scritti
  dentro con la data, niente rete). Il pannello aspetta il file, poi lo
  ridisegna quando cambia (controllo ogni 2 s). Nessuna proposta da
  accettare: la pagina è un file del progetto come un altro, e gira isolata.
- Isolamento: `loadHtmlString` con una Content-Security-Policy messa prima
  di tutto (`kPanelCsp`: niente connessioni, solo contenuto interno) e
  navigazione solo `about:blank`/`data:`. Da provare su WebKitGTK vero che
  il meta CSP valga con `loadHtmlString`.
- Canali di dati vivi (file in sola lettura, servizi locali) restano per la
  fase 5.

### Tutto a schede (2026-12-16, sera)

Richiesta: «con le schede personalizzabili il contesto del progetto non ha
più senso: Git e la mappa del codice si comportano come le altre schede;
niente pannello laterale fisso. Migliora le conversazioni nella barra
laterale. Le sezioni del menu ⋯ meglio come anteprima del widget, con un
"+ aggiungi scheda" nelle parti vuote».

- **Niente colonna del contesto** sulla pagina larga: Kit, mappa del
  codice e Git sono tre schede (`kit`, `sourcemap`, `git`) impilate a
  destra della chat, e si spostano, ridimensionano, staccano e chiudono
  come le altre. Un layout salvato con la vecchia scheda `context` si
  migra da solo (`TiledLayout.replacedByStack`). Il cassetto della pagina
  stretta resta com'era.
- La colonna del codice, quando si apre un file, prende la destra della
  colonna più larga che non è la chat (`splitColumnOff`), poi la chat.
  Una scheda nuova senza posto libero divide la scheda più grande lungo il
  lato lungo (`splitDown` per quelle alte), la chat per ultima. Una
  scheda più bassa dell'altezza con cui si apre scorre invece di
  schiacciarsi (`_TileRoom`, non la mappa).
- **Conversazioni**: «Fissa in alto» (gruppo «Fissate» in cima,
  `ChatSessionMeta.pinned`), il numero nell'intestazione, e «Staccale in
  una scheda» (scheda `chats`; finché c'è, la chat non mostra la sua
  barra). Di base restano dentro la chat: una scheda in più toglieva
  spazio alla chat a 1200 px.
- **Galleria «Aggiungi una scheda»** (`custom_panels/panel_gallery.dart`):
  sostituisce le righe dei pannelli nel menu ⋯ (restano le azioni, «Crea
  un pannello…», le schede aperte e chiuse). Card per sezione (Le tue ·
  Progetto · Kit · Assistente · Sicurezza), ricerca, pallino se già nella
  pagina, e a destra l'anteprima **dal vivo** del pannello vero, disegnato
  alla sua misura e rimpicciolito, senza tocchi né fuoco (non per
  Emulatore e Sandbox, che sondano la macchina: lì l'icona). Dal menu il
  pannello si apre in una finestra sua (la puntina lo fissa).
- **«+ Aggiungi scheda»**: la pagina disegna un riquadro tratteggiato nel
  più grande spazio vuoto (`TiledLayout.largestFree`, almeno 240×140); la
  galleria aperta da lì mette il pannello scelto proprio in quello spazio
  (`placed`). Una scheda chiusa ridà il suo posto ai vicini, quindi lo
  spazio vuoto nasce da un ridimensionamento.

## Fasi (una PR ciascuna)

1. **Motore del layout**: `PanelFrame` con le quattro maniglie, griglia a
   8 px con collisioni, puntina, layout salvati; `workspace.json` v2 che
   migra quello di oggi (rail e divisori → rettangoli); console come
   pannello. Dart puro per geometria e collisioni, testato a parte.
2. **Pannelli tuoi**: foglio «Crea pannello», libreria personale, tipi
   Nota · Lista · Cartella · Pulsanti · Widget · Pannello esistente.
3. **Scheda File** stile iPadOS con miniature e anteprima.
4. **Browser nel layout** con la scelta per link e la pagina iniziale nuova.
5. **Pannelli fatti dall'agente** (proposte, vista isolata, canali spuntati).

Le fasi 1 e 2 sono il cuore della richiesta e vanno insieme alla persona
prima della 3.

## Fuori

- Telefono: la pagina del progetto sul telefono resta com'è.
- Plancia della dashboard: ha già il suo sistema a widget
  (`features/dashboard/board/`); qui si riusano i suoi widget, non la sua
  griglia a corsie.
