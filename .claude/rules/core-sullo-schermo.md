---
paths:
  - "lib/features/companion/**"
  - "lib/features/ai_assistant/services/computer_tool.dart"
  - "linux/hands/**"
  - "linux/gnome-extension/**/{core,core_paint,core_panel,hands}.js"
  - "linux/gnome-extension/**/core-*.png"
  - "macos/Runner/CoreWindow.swift"
  - "windows/runner/core_*"
  - "lib/core/widgets/bar/core_elsewhere.dart"
---

# Core sullo schermo e mani

Il Core disegnato fuori dalla finestra e lo strumento con cui l'agente usa le
app del computer. Codice in `lib/features/companion/`, `linux/hands/`,
nell'estensione GNOME (`core.js`, `core_paint.js`, `core_panel.js`,
`hands.js`, `agent_marks.js`) e, per macOS e Windows, in
`lib/features/companion/window/` coi due runner.

## Da non rompere

- **Un Core solo** (scelta dell'utente, 2026-12-29): vive sul desktop e nessuna
  pagina ne disegna un altro. Una pagina che lo disegnerebbe chiede prima a
  `coreElsewhere` (`lib/core/widgets/bar/core_elsewhere.dart`); mai due, mai
  nessuno.
- `coreOnScreen` è acceso di serie (dal 2026-12-29); `computerControl` è
  **spento di serie**: lo accende la persona.
- **Dal Core si approvano solo un messaggio WhatsApp e una chiamata MCP**
  (scelta dell'utente, 2026-12-30: il box deve apparire lì anche ad app
  nascosta), e solo se il testo si vede intero (`approvalHere`). Tutto il
  resto, comandi, pacchetti, browser, Instagram, pubblicazioni, apre la card
  nell'app. Una domanda si risponde lì se è una sola (`answerableHere`).
- Su Linux il sì **non viaggia mai come azione sul bus**: `coreVerdict` dice
  solo che un pulsante è stato premuto, l'app chiede quale alla shell di GNOME
  (`shell_panel_call_shell`) e confronta titolo e testo (`companionDecide`).
  Un clic fatto dalle mani dell'agente non conta (`hands.js`, `record`).
- Lo strumento `computer` c'è solo nella chat del PC, mai in coda, nei thread o
  dal telefono.
- Gira **senza sandbox né conferma**, per scelta dell'utente (2026-12-14): non
  aggiungere conferme e non allargare dove è offerto.
- `hands.js` risponde solo al proprietario del nome dell'app sul bus.
- `agent_marks.js` (operazione `mark` di `hands.js`) disegna il puntatore
  dell'agente dentro la finestra di un'app: si muove con lei, non prende i clic
  e non disegna niente se la misura della finestra non torna.
- Super+Esc ferma tutto, sempre.
- I tasti del browser dei comandi istantanei partono solo con un browser
  davanti.

## Come funziona

- **Core**: l'app manda un fotogramma (`companion_frame.dart`, azione
  `core-state` del runner) e `core.js` lo mostra. **Chiuso** è il cervello del
  logo con l'orbita, **aperto** è «lei» con lo stato in parole e i pulsanti
  (scelta dell'utente, 2026-12-26: lo stesso Core dell'app, mai più la sfera).
- **Uno solo**: il Core del desktop dice «sono qui e sono l'unico»
  (`coreHello` → `coreAliveProvider`), e da lì nel Binario resta solo la voce
  «Core» che lo chiama (`callCore`). Se non c'è o è spento, il Core è la sfera
  del Binario col suo pannello. Un'estensione vecchia non saluta, e l'app
  tiene il suo.
- **Dice tutto lui**: `core_notices.dart` mette in fila domande, lavori finiti
  o falliti e aggiornamenti, prima quelli che aspettano la persona. Col Core
  fuori gli avvisi dell'app e del sistema tacciono (`coreTells` in
  `NotificationService`); il registro delle attività li tiene lo stesso.
- **Ci si parla**, a voce o scrivendo: `coreSay` fa la strada della voce
  (`voiceTranscriptHandlerProvider`), quindi comandi della schermata, poi chat.
- **Aprire e chiudere** lo decide la persona (clic, menu, freccia della barra)
  e resta in `~/.config/brainiacplus/core.json`; una frase nuova nel fumetto
  la apre da sola e, finita, la richiude.
- **Stati**: `CompanionMood`, otto, ognuno con una riga in `MOODS` di
  `core_paint.js` (alone, orbita, posa) e, salvo la calma, un segno accanto
  alla testa: uno stato non si riconosce mai dal solo colore. Le parole vengono
  dall'app (`companionLabelOf`), nell'estensione non ce ne sono.
- **Immagini** `core-*.png`: le pose di `assets/images/brainiac/` e il logo 3D
  v3 senza orbita. Un file nuovo va in `kGnomeExtensionFiles`, in
  `linux/CMakeLists.txt` e in `tool/install_gnome_extension.sh`.
- **Mani**: canale `brainiac/hands` → D-Bus
  `com.cm999club.BrainiacPlus.Hands.Do`. Azioni di `computer_tool.dart`:
  look/focus/open/click/type/key/scroll/shell. Legge le app con l'aiuto AT-SPI
  `linux/hands/brainiac_atspi.py` (nel bundle `data/hands/`).
- **Comandi istantanei**: dopo «Parla», con «Controllo del PC» acceso, la frase
  passa prima da `companion/hands/instant_commands.dart` («scorri giù», «premi
  ctrl più s», «apri Firefox»), Dart puro e senza modello. Idea dal
  `instant.py` di Freefall (MIT).
- **Freefall** è anche un modello pronto della pagina MCP: `uvx` dal commit di
  v0.3.0, perché il `freefall` di PyPI è **un altro progetto**.

## Sistemi

- **Linux con GNOME**: lo disegna l'estensione, coi fotogrammi dell'app.
- **macOS e Windows**: una finestra trasparente sempre sopra, fatta dal runner
  (`CoreWindow.swift`, `core_window.cpp`) con un motore Flutter suo
  (`CoreWindowApp`). Stessi fotogrammi e stesse azioni; i nomi in più sono in
  `ControlCenterWire`. Il posto lo ricorda l'app (`corePlaced`): il secondo
  motore non scrive nelle preferenze. Clic che passano e tastiera sono da
  provare su macchine vere; su un Mac non è mai stata aperta.
- **Su Windows il Core è un processo suo** (`core_process.cpp`, lo stesso
  `.exe` con `--brainiac-core`): due motori Flutter nello stesso processo
  usano un solo renderer di ANGLE da due thread, e su un PC vero l'app si
  chiudeva pochi secondi dopo la plancia (2026-12-30). Se cade lui, l'app lo
  riapre fino a due volte e poi mostra la sua sfera. macOS disegna con Metal e
  Linux con un contesto per finestra: lì non succede.
- **Altri desktop Linux, telefoni, iPad**: il Core resta nell'app, uno.
- Provato su GNOME Shell 46 senza schermo, anche con l'app vera. La 50 rifiuta
  `affectsInputRegion` di `addTopChrome`, e un errore lì spegne l'intera
  estensione, icona compresa: ogni parametro della shell va provato sulla 50.

## Prove

- `test/features/companion/`, `test/linux/runner_shell_panel_test.dart`.
- Tutti gli stati su un PNG, senza desktop:
  `gjs -m linux/gnome-extension/dev/core_sheet.js <file.png>`.
- L'estensione senza app: `gjs -m linux/gnome-extension/dev/fake_app.js
  <status.json> <core.json>`; riscrivere `core.json` cambia lo stato dal vivo.

- La finestra di macOS e Windows, disegnata: `CORE_WINDOW_PNG=<cartella>
  flutter test test/features/companion/window`. Il C++ si compila anche qui
  con mingw e gli header di `flutter precache --windows`.

## Perché

- `docs/superpowers/specs/2026-12-16-core-companion-design.md`; l'aspetto:
  `docs/superpowers/specs/2026-12-26-core-screen-look-design.md`; il Core
  unico: `docs/superpowers/specs/2026-12-29-one-core-design.md`.
