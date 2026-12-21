---
paths:
  - "lib/features/craft_apps/**"
  - "lib/features/ai_assistant/services/apps_tool.dart"
---

# App ArtCraft di un progetto

- `lib/features/craft_apps/`.
- Quali app usa un progetto sta in `.brainiac/craft.json`
  (`project_craft_link.dart`), scritto solo dalla card/pannello «App creative»
  (nel rail solo se il progetto ne ha, sempre da ⋯) e da `apps link|unlink`
  con qualcuno davanti.
- Il contesto del progetto ne ha un blocco (`craft_context_block.dart`, stato
  da `craftContextSnapshotSyncProvider`).
- Una run porta gli strumenti MCP delle sole app collegate
  (`craft_tool_scope.dart`, filtro a ogni chiamata in `buildOllamaChat`);
  un'altra app accesa entra solo con `apps tools` per quella run. flatpak si
  legge solo quando serve.

## L'ArtCraft Launcher è la fonte (dal 2026-11-15)

- Il Launcher nativo installa le app nuove come **AppImage** in
  `~/Applications` e tiene in
  `~/.local/share/artcraft-launcher/installed.json` e
  `~/.cache/artcraft-launcher/` (catalogo firmato, `feed.json`) cosa c'è e le
  versioni; `craft_launcher_discovery.dart` li legge, il catalogo è le 12
  curate (profilo MCP, estensioni) + quelle del Launcher (senza MCP), e un
  inotify sulle sue cartelle aggiorna la pagina da solo.
- Gli **aggiornamenti li fa il Launcher** (scelta dell'utente): niente API di
  GitHub (60 l'ora), «Controlla ora» chiede una volta il feed
  `api.storyteller.ai/v1/craft_apps/release_info`; senza Launcher, «Installa
  il Launcher» lo scarica dal feed con lo SHA-256.
