---
paths:
  - "lib/features/companion/**"
  - "lib/features/ai_assistant/services/computer_tool.dart"
  - "linux/hands/**"
  - "linux/gnome-extension/**/{core,core_paint,core_sight,hands}.js"
  - "linux/gnome-extension/**/core-*.png"
---

# Core sullo schermo e mani

Il Core disegnato fuori dalla finestra e lo strumento con cui l'agente usa le
app del computer. Codice in `lib/features/companion/`, `linux/hands/` e
nell'estensione GNOME (`core.js`, `core_paint.js`, `core_sight.js`,
`hands.js`, `agent_marks.js`).

## Da non rompere

- `coreOnScreen` e `computerControl` sono **spenti di serie**: li accende la
  persona.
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
- **Uno solo alla volta** (scelta dell'utente, 2026-12-27): finché la finestra
  dell'app si vede, «lei» è lì dentro e il Core sullo schermo sfuma via; torna
  quando la finestra è minimizzata, nella tray, su un altro spazio di lavoro o
  coperta per più di due terzi. Lo decide `core_sight.js`, perché su Wayland
  un'app non sa di essere coperta; la finestra principale si riconosce perché è
  l'unica `GtkApplicationWindow` del runner. Chi è nascosto continua a leggere
  lo stato, così al ritorno è già quello giusto.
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

- Solo Linux con GNOME e la nostra estensione. Altrove non c'è.
- macOS, Windows e gli altri desktop Linux: resta sempre e solo quello dentro
  l'app, che non sa niente di questo e non si nasconde mai.
- Provato su GNOME Shell 46 senza schermo, anche con l'app vera. La 50 rifiuta
  `affectsInputRegion` di `addTopChrome`, e un errore lì spegne l'intera
  estensione, icona compresa: ogni parametro della shell va provato sulla 50.

## Prove

- `test/features/companion/`, `test/linux/runner_shell_panel_test.dart`.
- Tutti gli stati su un PNG, senza desktop:
  `gjs -m linux/gnome-extension/dev/core_sheet.js <file.png>`.
- L'estensione senza app: `gjs -m linux/gnome-extension/dev/fake_app.js
  <status.json> <core.json>`; riscrivere `core.json` cambia lo stato dal vivo.

## Perché

- `docs/superpowers/specs/2026-12-16-core-companion-design.md`; l'aspetto
  e la regola «uno solo»:
  `docs/superpowers/specs/2026-12-26-core-screen-look-design.md`.
