---
paths:
  - "lib/features/companion/**"
  - "lib/features/ai_assistant/services/computer_tool.dart"
  - "linux/hands/**"
  - "linux/gnome-extension/**/{core,hands}.js"
---

# Core sullo schermo e mani

- Dal 2026-12-16, `features/companion/`, interruttori `coreOnScreen` e
  `computerControl` nella card, spenti di serie.
- L'estensione disegna il Core fuori dalla finestra (`core.js`, sfera che
  reagisce alla voce, fumetto, menu col destro, Super+Esc ferma tutto) da un
  fotogramma dell'app (`companion_frame.dart`, azione `core-state` del
  runner); le mani sono in `hands.js` (D-Bus
  `com.cm999club.BrainiacPlus.Hands.Do`, risponde solo al proprietario del
  nome dell'app; canale `brainiac/hands`).
- Lo strumento `computer` della chat (`computer_tool.dart`:
  look/focus/open/click/type/key/scroll/shell) gira **senza sandbox né
  conferma per scelta dell'utente del 2026-12-14**; legge le app con l'aiuto
  AT-SPI `linux/hands/brainiac_atspi.py` (bundle `data/hands/`).
- Solo nella chat del PC, mai in coda, thread o telefono.
- Parlato al Core (clic «Parla») con «Controllo del PC» acceso, prima passa
  dai **comandi istantanei** (`companion/hands/instant_commands.dart`, Dart
  puro: «scorri giù», «scheda successiva», «premi ctrl più s», «apri Firefox»,
  senza modello; i tasti del browser solo con un browser davanti; idea dal
  `instant.py` di Freefall, MIT).
- Freefall stesso è un modello pronto della pagina MCP (`uvx` dal commit di
  v0.3.0: il `freefall` di PyPI è un altro progetto), Ollama vision e
  decisioni offline di serie. Non ancora provato sul GNOME vero.
- Design: `docs/superpowers/specs/2026-12-16-core-companion-design.md`.
