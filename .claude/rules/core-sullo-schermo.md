---
paths:
  - "lib/features/companion/**"
  - "lib/features/ai_assistant/services/computer_tool.dart"
  - "linux/hands/**"
  - "linux/gnome-extension/**/{core,hands}.js"
---

# Core sullo schermo e mani

Il Core disegnato fuori dalla finestra e lo strumento con cui l'agente usa le
app del computer. Codice in `lib/features/companion/`, `linux/hands/` e
nell'estensione GNOME (`core.js`, `hands.js`).

## Da non rompere

- `coreOnScreen` e `computerControl` sono **spenti di serie**: li accende la
  persona.
- Lo strumento `computer` c'è solo nella chat del PC, mai in coda, nei thread o
  dal telefono.
- Gira **senza sandbox né conferma**, per scelta dell'utente (2026-12-14): non
  aggiungere conferme e non allargare dove è offerto.
- `hands.js` risponde solo al proprietario del nome dell'app sul bus.
- Super+Esc ferma tutto, sempre.
- I tasti del browser dei comandi istantanei partono solo con un browser
  davanti.

## Come funziona

- **Core**: l'app manda un fotogramma (`companion_frame.dart`, azione
  `core-state` del runner) e `core.js` lo disegna: sfera che reagisce alla
  voce, fumetto, menu col destro.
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
- Non ancora provato sul GNOME vero.

## Prove

- `test/features/companion/`.

## Perché

- `docs/superpowers/specs/2026-12-16-core-companion-design.md`.
