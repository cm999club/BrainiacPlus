# Barra del titolo dell'app

> La riga in alto è cambiata il 2026-12-29: vale
> `2026-12-29-barra-unica-design.md`. Qui resta il perché del runner Linux.

Data: 2026-11-06. Richiesta dell'utente, guardando la pagina del progetto
«prova_fotografo»: portare le azioni rapide (Vite, Avvia, Compila, Test, ⋯)
nella riga di ☰ ← titolo, e recuperare spazio con menu e azioni nella
finestra stessa, «più premium». Scelta dell'utente: **barra del titolo
dell'app** (stile VS Code, Discord, Spotify). Linux è la piattaforma
principale; Windows non è un obiettivo adesso.

## 1. Perché

Oggi la finestra ha tre fasce sopra il lavoro: la barra GTK con «brainiac_plus»
(un `GtkHeaderBar` del runner), la riga Flutter con ☰ ← logo titolo, e la
riga delle azioni. Circa 140 px di altezza per tre cose che stanno in una
riga sola su uno schermo largo.

## 2. Cosa cambia

- **Runner** (`linux/runner/my_application.cc`): niente più `GtkHeaderBar`
  visibile. La finestra riceve un titlebar vuoto e mai mostrato: GTK resta in
  modalità decorazioni lato client (CSD), quindi ombra e bordi di
  ridimensionamento restano, ma la fascia sparisce. Il titolo della finestra
  (Alt+Tab, barra delle applicazioni) diventa «BrainiacPlus».
  Un canale nuovo, `brainiac/window_chrome`, separato da `brainiac/window`
  (chiusura e tray): `state` (barra disegnata? ingrandita?), `startDrag`,
  `minimize`, `toggleMaximize`, `close`; verso Dart `maximizedChanged`.
  - `startDrag` usa l'ultimo «button-press» visto dalla finestra (un emission
    hook ne tiene una copia): coordinate e tempo veri, non la posizione del
    puntatore al momento della chiamata. Prima di consegnare il puntatore al
    window manager manda a Flutter il rilascio di quel tasto: il rilascio vero
    va al window manager, e Flutter resterebbe col tasto «premuto».
  - `close` è `gtk_window_close`: passa dallo stesso `delete-event` della X di
    sempre, quindi dal dialogo «Chiudere BrainiacPlus?» o, senza tray, dalla
    chiusura normale. Una strada sola.
- **Dart, `lib/core/window/`**:
  - `window_chrome.dart`: stato (`WindowChromeState`: attiva, ingrandita) e
    controller Riverpod sul canale. Senza canale (test, Android, finestre
    staccate) la barra è spenta e nessun pulsante compare.
  - `app_title_bar.dart`: `AppTitleBar`, l'intestazione di una pagina che è
    anche la barra della finestra. Avvolge la riga della pagina e aggiunge in
    fondo `WindowControls` (− □ ×). Trascinare un punto **non interattivo**
    della riga sposta la finestra; il doppio clic la ingrandisce o la
    ripristina. «Non interattivo» = nessun widget sotto il puntatore chiede un
    cursore diverso da quello normale (pulsanti, menu, campi di testo lo
    chiedono): così titolo e descrizione trascinano, i pulsanti no, e le
    pagine non devono marcare niente.
- **Pagina del progetto**: intestazione e azioni sono una riga sola: ☰ ←
  marchio · logo · nome e descrizione · target · Avvia · Compila · Test · ⚡ ·
  ⋯ · emulatore · contesto · agenti · − □ ×. Una soglia fissa non regge (le
  azioni di un progetto Flutter, un target per piattaforma, sono il doppio
  del badge di un progetto Vite: a 1400 px traboccavano di 30 px): le misura
  `TitleWithActions` (`lib/core/window/title_with_actions.dart`) a ogni
  layout. Se lasciano al nome almeno 240 px stanno sulla sua riga, in fondo a
  destra; se no vanno su una seconda riga della stessa barra, e ☰ ← e le icone
  a destra restano allineati alla prima (alta 48 px).
- **Le altre pagine**: ogni intestazione che ha l'hamburger (plancia,
  impostazioni, le pagine spinte con `PageNavCluster`, le due pagine generiche
  di `route_generator.dart`) passa da `AppTitleBar`, con le sue azioni o senza.
  Anche l'intestazione del primo avvio e la pagina delle automazioni, che non
  hanno l'hamburger.

## 3. Accessibilità

I tre pulsanti hanno un'etichetta esplicita per Orca («Riduci a icona»,
«Ingrandisci» / «Ripristina», «Chiudi la finestra»), in `Semantics` e nel
tooltip. Il pulsante centrale cambia nome con lo stato.

## 4. Guardie

- `test/linux/runner_window_chrome_test.dart`: il runner non mostra un
  `GtkHeaderBar` e non toglie le decorazioni (`gtk_window_set_decorated` con
  FALSE perderebbe i bordi di ridimensionamento); il canale ha i suoi metodi;
  il drag manda il rilascio prima di `gtk_window_begin_move_drag`.
- `test/core/window/app_title_bar_guard_test.dart`: ogni file che costruisce
  `SidebarButton(` o `PageNavCluster(` costruisce anche `AppTitleBar(` — una
  pagina nuova con l'hamburger non resta senza − □ ×.
- Widget test di `AppTitleBar`: pulsanti visibili solo con la barra attiva,
  etichette, clic → metodi del canale, trascinamento e doppio clic sul
  titolo sì, su un pulsante no.

## 5. macOS (2026-11-07, scritto su Linux, mai compilato né provato)

- `flutter create --platforms=macos --org com.cm999club .` ha creato
  `macos/` (bundle id generato `com.cm999club.brainiacPlus`, firma e
  entitlements come li scrive `flutter create`). Ha anche aggiornato
  `pubspec.lock` e scritto `test/widget_test.dart` (il contatore): tolti
  entrambi, il lock resta quello di main.
- `macos/Runner/MainFlutterWindow.swift`: `titlebarAppearsTransparent`,
  `titleVisibility = .hidden`, `.fullSizeContentView`. Flutter disegna sotto
  la barra, i semafori nativi restano in alto a sinistra.
- Lo stesso canale `brainiac/window_chrome` in Swift, non un Dart che tace su
  macOS: il trascinamento serve comunque, perché la vista Flutter sotto la
  barra trasparente prende il mouse-down e macOS non sposta più la finestra
  da solo (`performDrag(with:)`); gli altri metodi sono una riga ciascuno
  (`miniaturize`, `zoom`, `performClose`) e il contratto Dart resta uno.
  `maximizedChanged` parte da `windowDidResize` quando `isZoomed` cambia.
- Dart: `WindowChrome(platform:)` (di default `defaultTargetPlatform`). Su
  macOS `AppTitleBar` non disegna − □ × e lascia 72 px a sinistra per i
  semafori; trascinamento e doppio clic come su Linux. Su Linux non cambia
  niente.
- Da verificare su un Mac: `performDrag` con l'evento corrente quando la
  chiamata arriva dal canale (asincrona), l'altezza dei semafori rispetto a
  una barra alta 48-64 px (macOS li mette in una barra di 28 px), il buco di
  72 px a schermo intero (i semafori spariscono, il buco no).
- Trovato, non corretto: `flutter create` accende l'App Sandbox
  (`DebugProfile.entitlements`, `Release.entitlements`) senza
  `com.apple.security.network.client`. Un'app che esegue comandi, legge
  `~/` e parla con Ollama su `127.0.0.1` lì dentro non funziona. Sono
  impostazioni di firma: decide l'utente.

## 6. Fuori

- Windows: niente codice nativo; la barra resta spenta.
- `lib/main.dart` (locked) non cambia: ogni pagina porta la sua barra.
- Menu della finestra col tasto destro (`gdk_window_show_window_menu`),
  aspetto diverso a finestra non a fuoco: possibili dopo.
- Window manager senza compositing: GTK non disegna i bordi di
  ridimensionamento lato client; resta Alt+F8 del window manager.
