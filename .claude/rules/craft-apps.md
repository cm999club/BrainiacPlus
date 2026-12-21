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
- «Controlla ora» chiede una volta
  `api.storyteller.ai/v1/craft_apps/release_info`; «Installa il Launcher» lo
  scarica dal feed e controlla lo SHA-256.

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
