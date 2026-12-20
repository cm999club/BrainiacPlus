# ArtCraft: the Launcher is the source of truth — plan

Date: 2026-11-15. Spec: `docs/superpowers/specs/2026-10-13-craft-suite-design.md`
(this plan adds the section «Launcher sync», appended there).

## Why

The ArtCraft page knew a fixed list of 12 apps and only Flatpaks. Measured on
the user's PC on 2026-11-15:

- the native launcher (AppImage, self-updated to v0.19.2) installs new apps
  as **AppImages** in `~/Applications` and records them in
  `~/.local/share/artcraft-launcher/installed.json` (AniCraft, FigCraft,
  MaterialCraft, SolidCraft, TextureCraft): BrainiacPlus showed none of them;
- the launcher's catalogue (19 apps, `kind` official | community, colour,
  tagline, flatpak id, repo) is cached in
  `~/.cache/artcraft-launcher/launcher-catalog.json` (signed TOML inside a
  JSON envelope);
- versions and SHA-256 of every app come from **one** call,
  `https://api.storyteller.ai/v1/craft_apps/release_info`, cached by the
  launcher in `~/.cache/artcraft-launcher/feed.json`; apps outside the feed
  are in `~/.cache/artcraft-launcher/releases.json` (keyed by repo);
- the update check in Pacchetti → Craft asked the GitHub API 13 times per
  click and hit the 60/hour unauthenticated limit.

## Decisions (user, 2026-11-15)

- **Updates are done by the Launcher.** BrainiacPlus shows what is new
  (launcher cache: zero network; «Controlla ora»: one call to the ArtCraft
  feed, never the GitHub API) and «Aggiorna» opens the Launcher. The in-app
  GitHub check and Flatpak installer for the apps are removed.
- **No Launcher → BrainiacPlus installs it**, on a click: AppImage from the
  feed, SHA-256 verified, into `~/Applications`, menu entry, then opened.

## Rules

- Curated knowledge stays curated: the MCP allowlists and file extensions
  of the 12 apps in `craftSuite` are unchanged. A discovered app has no MCP
  and opens no file by extension until someone writes its profile.
- Files the launcher writes are data, read defensively: a malformed file is
  «nothing known», never a crash; an AppImage path is used only when it is
  absolute, a regular file, and ends in `.AppImage`.
- Network: one HTTPS host (`api.storyteller.ai`) for the feed, downloads
  only from the feed's `download_url` (HTTPS, no downgrade redirect) and
  only with its SHA-256.
- Never kill or restart the Launcher.

## Tasks

1. **Model.** `CraftApp` gains `tagline`, `publisher`, `community`, `color`,
   an explicit flatpak id and `curated`; Italian labels for the known new
   apps. `CraftInstall` gains `kind` (flatpak | appImage) and `path`.
   `craftAppById` / `resolveCraftApp` take an optional catalogue.
2. **Launcher files (pure).** `parseLauncherCatalog`,
   `parseLauncherInstalled`, `parseLauncherFeed` (+ releases cache),
   `desktopExecPath`, `mergeCraftCatalogue`; `parseFlatpakList` accepts the
   merged catalogue.
3. **Discovery.** `CraftLauncherFiles` reads those files (home injectable),
   finds the Launcher (desktop entry → Flatpak → `~/Applications`) and the
   icons (`~/.local/share/icons`, Flatpak exports).
4. **Suite controller.** One refresh = discovery + `flatpak list`; state
   carries catalogue, installs of both kinds, latest versions, launcher,
   icons. `launch` runs an AppImage directly and the Launcher where it is.
5. **Feed client.** «Controlla ora»: one GET, at most once per 10 minutes.
6. **Launcher installer.** Download → SHA-256 → `~/Applications` (0755) →
   desktop entry if none → open.
7. **Watcher.** inotify on the launcher's data/cache dirs and the two
   `applications` dirs, debounced: the page follows the Launcher live.
8. **UI.** Apps page: Launcher hero (version, updates, Apri / Installa),
   «Installate», «Da scoprire nel Launcher»; real icons and colours,
   AppImage/Flatpak and Community chips, update badge → Launcher.
   Pacchetti → Craft shows the same Launcher panel. GitHub updater removed.
9. **Agent and voice.** `apps list|open` and the voice commands see the
   whole catalogue. Project linking (`craft.json`, the picker, `apps
   link|tools`) stays on the twelve curated apps until a discovered app
   has an MCP profile.
10. **Docs.** CLAUDE.md map line, spec section, memory.

Gates: `dart format lib test && flutter analyze && flutter test`.
