---
paths:
  - "lib/features/craft_apps/**"
  - "lib/features/ai_assistant/services/apps_tool.dart"
---

# App ArtCraft di un progetto

Quali app creative usa un progetto, i loro strumenti MCP e l'ArtCraft
Launcher. Codice in `lib/features/craft_apps/`.

## Da non rompere

- Le app di un progetto stanno in `.brainiac/craft.json`
  (`project_craft_link.dart`). Lo scrivono solo la card o il pannello «App
  creative» e `apps link|unlink`, sempre con qualcuno davanti.
- Una run porta gli strumenti MCP delle **sole app collegate**
  (`craft_tool_scope.dart`, filtro a ogni chiamata in `buildOllamaChat`).
  Un'altra app accesa entra solo con `apps tools`, per quella run.
- flatpak si legge solo quando serve: costa.
- Mai `--headless` nel server MCP di un'app: con quello la persona non vede
  l'agente lavorare nella finestra aperta (utente, 2026-12-28). Chi lascia
  entrare gli agenti è lei, nell'app, nel Launcher o con l'occhio accanto a
  «Usa con l'agente» (che toglie anche il permesso): noi non tocchiamo
  quell'interruttore senza il suo clic.
- Come si entra nella finestra di ogni app sta solo in
  `craft_window_doors.dart`: una riga per app, misurata con una home finta
  (`CRAFT_WINDOW_LIVE=<id> flutter test
  test/live/craft_window_live_check_test.dart`, su un Xvfb). Il segreto di
  una finestra aperta da noi va nell'ambiente, mai negli argomenti.
- Un'app installata come **AppImage** si collega con la riga di comando che ha
  dentro (`craft_appimage_cli.dart`: una copia per versione in
  `~/.brainiac/craft_cli/<id>/`), chiusa in bubblewrap con le stesse cartelle
  del Flatpak. Senza bubblewrap non parte: mai senza recinto.
- `--automation-*-root` solo dalla versione che lo conosce
  (`CraftMcpProfile.rootsSince`): senza, WordCraft e DesignCraft non partono; a
  un'app vecchia un argomento ignoto la ferma.
- Quando le app installate cambiano, `craftMcpRootsSyncProvider` rifà i server
  accesi: un preset corretto arriva da solo a chi li aveva già.
- Gli **aggiornamenti li fa il Launcher** (scelta dell'utente): niente API di
  GitHub (60 chiamate l'ora).

## Il Launcher è la fonte (dal 2026-11-15)

- Installa le app nuove come AppImage in `~/Applications` e scrive cosa c'è in
  `~/.local/share/artcraft-launcher/installed.json` e
  `~/.cache/artcraft-launcher/` (catalogo firmato, `feed.json`). Li legge
  `craft_launcher_discovery.dart`; un inotify sulle cartelle aggiorna la
  pagina.
- Catalogo: le 12 app curate (con profilo MCP ed estensioni) più quelle del
  Launcher (senza MCP).
- «Controlla ora» chiede una volta `getartcraft.com/launcher-catalog.toml`,
  lo stesso indirizzo del Launcher (il vecchio `api.storyteller.ai/…` risponde
  404, visto il 26/12/2026); «Installa il Launcher» lo scarica dal feed e controlla
  lo SHA-256.
- `feed.json` è quel catalogo in una busta JSON; `releases.json` può essere
  vecchio di settimane: da solo non basta per dire «tutte aggiornate».

## Nel contesto e nella pagina

- Il blocco del progetto è `craft_context_block.dart`, con lo stato di
  `craftContextSnapshotSyncProvider`.
- La card sta nel rail solo se il progetto ha app; dal menu ⋯ sempre.

## Sistemi

- Solo Linux: altrove `craft_suite_service.dart` risponde «Le app creative
  funzionano solo su Linux» e la pagina lo mostra.

## Prove

- `test/features/craft_apps/`.

## Perché

- `docs/superpowers/specs/2026-10-13-craft-suite-design.md` e
  `2026-11-05-craft-projects-chat-design.md`.
