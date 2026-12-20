# Crafting Apps suite in BrainiacPlus — design

Date: 2026-10-13. Status: approved in automode (the user said "procedi in
automode, decidi tu"; every decision below was taken by the assistant and is
open to override).

## Goal

The ArtCraft "Crafting Apps" suite (12 native Rust apps plus the ArtCraft
Launcher, <https://getartcraft.com/apps>) is installed on the workstation as
user Flatpaks. BrainiacPlus must be able to:

1. **Launch** them: a page with the 12 apps, and an agent tool that opens an
   app, optionally with a file ("apri foto.png in PhotoCraft").
2. **Manage** them: installed vs latest version, install a missing app,
   update an outdated one, from the app (the user picked the Packages screen).
3. **Work with them**: the agent drives the apps through their own MCP
   servers (`<app>-cli mcp`), reusing BrainiacPlus's MCP client and its
   per-server trust gate.

Order: **A (catalogue + launch) → C (MCP) → B (management)**. A gives the
shared catalogue the other two need; C has the most value per line of code;
B matters least because the ArtCraft Launcher already updates the apps.
Three branches, three `merge --no-ff` into `main`.

## Measured facts this design rests on

All measured on 2026-10-13 on this machine (flatpak 1.16.6).

- The 13 Flatpaks are installed with `--user` from `.flatpak` **bundles**.
  Their origin remotes (`<app>-origin`) have no URL and are
  `disabled,no-enumerate,no-gpg-verify`, so `flatpak update` never sees a
  new version. Updating = download the next bundle, verify SHA-256, then
  `flatpak install --user -y --noninteractive <bundle>`, which upgrades in
  place (verified: launcher 0.2.1 → 0.3.2, no `--reinstall` needed).
- Release assets on GitHub (`storytold/<app>`, launcher
  `storytold/craft-launcher`): `<app>-<ver>-linux-x86_64.flatpak` plus
  `SHA256SUMS.txt` (`<hex>  <name>`); the API asset also carries
  `digest: "sha256:<hex>"`. Both agreed on every file checked.
- Each Flatpak ships `<app>` (GUI) and `<app>-cli`. `<app>-cli mcp` is a
  stdio MCP server (protocol `2025-06-18`), headless, ready in ~0.1 s,
  5–12 MB idle.
- **Tool catalogue size**: 703 tools / 465 KB of schemas for the whole
  suite (lightcraft 326 tools / 168 KB, pdfcraft 161 / 151 KB). Every app
  also exposes a small generic pair that reaches all its commands
  (`command_list` + `command_run`, or `list_commands` + `execute` /
  `run_command` / `execute_command`), 0.5–4 KB per app.
- **Sandbox**: each app sees only a few XDG folders (gridcraft: Documents,
  Download; lightcraft: Pictures; …). A save to a path the sandbox does not
  share but that exists inside it (`$HOME/x.xlsx`, `/tmp`) **reports success
  and the file never reaches the host** (verified with gridcraft). Paths must
  be granted with `flatpak run --filesystem=<dir>` (per launch) or forwarded
  with `--file-forwarding <id> @@ <file> @@` (document portal, persistent
  per-file grant — what the exported `.desktop` files do).
- Killing `flatpak run` with SIGTERM leaves the sandboxed server alive until
  its stdin closes; `--die-with-parent` fixes it (verified).
- Confinement flags exist only on some CLIs: photocraft, vectorcraft,
  effectcraft, wordcraft accept `--automation-read-root/--automation-write-root
  <dir>` (enforced, verified on wordcraft); pdfcraft has `--root <dir>`;
  vectorcraft needs `--headless` or it first probes a GUI on 127.0.0.1:7979.
  **soundcraft silently accepts unknown flags**, so never pass flags it does
  not document.
- **Those confinement flags take one folder only** (probe 2026-10-13, after
  the first draft of this spec): vectorcraft and wordcraft exit with «given
  twice»; photocraft accepts the flag twice but silently keeps only the
  last one (a file in the first root is rejected). BrainiacPlus has two
  roots by default, so the app-level flags would break one of them. The
  confinement is the Flatpak sandbox itself (`--filesystem=<root>` per root,
  enforced by bwrap); no app-level root flag is passed.
- With exactly those preset argv (`--die-with-parent`, two `--filesystem`,
  vectorcraft `--headless`), every allowlisted tool name exists on all 12
  servers, and the allowlisted schemas weigh 1.5–4.7 KB per app.
- GUI `--help`: only filmcraft and lightcraft print help; the other 11 open a
  window. Never probe GUIs with `--help`.

BrainiacPlus today (worktree at `18f3d92b`):

- `McpRegistry.toolSchemas` sends **every** tool of **every** connected
  server on **every** agent call (`ai_chat_controller.dart:427`), outside
  every context budget (`contextBudgetChars` 24 000 chars on ds4/Ollama).
  A 400 from llama.cpp with tools attached permanently marks the model as
  "no native tools" for the session (`ollama_service.dart:428-434`), after
  which MCP tools are unreachable (the fenced/XML parsers ignore `mcp__`).
- MCP servers connect only when Settings → AI → «Server MCP» is built: no
  app-level watcher of `mcpConnectionProvider`. The chat runner snapshots
  `toolSchemas` when built (`ai_chat_controller.dart:278`).
- Any edit of the server list (even a trust toggle) kills and respawns
  **all** servers (`mcp_registry.dart:58`), losing their state.
- `StdioMcpTransport.dispose` kills without closing stdin.
- One fixed 30 s timeout per MCP request.
- No flatpak support anywhere (`PackageService` is apt/snap; the `package`
  agent tool refuses `flatpak`, and two tests assert it). No download code,
  no SHA-256 code, no GitHub client.
- `GlassmorphismDecoration` named in CLAUDE.md does not exist; current UI
  uses `HudTheme` tokens, `HudPanel`, `SettingsCard`, Material `Icons.*`
  and `AppIcons`.

## Shared catalogue — `lib/features/craft_apps/craft_suite.dart` (pure Dart)

```dart
enum CraftAppKind { app, launcher }

class CraftApp {
  final String id;          // 'photocraft' — also the MCP server name/slug
  final String name;        // 'PhotoCraft'
  final String labelIt;     // 'Fotoritocco' — one-line Italian purpose
  final String flatpakId;   // 'ai.storyteller.photocraft'
  final String repo;        // 'storytold/photocraft'
  final CraftAppKind kind;
  final Set<String> extensions; // lowercase, no dot: {'psd','png',...}
  final CraftMcpProfile? mcp;   // null for the launcher
}
```

- `craftSuite` (12 apps) and `craftLauncher` constants. Extensions come from
  each `.desktop` `MimeType` plus the app's own project formats (`pcraft`,
  `scraft`, `deckcraft`, `vectorcraft`, `fcproj`, `ecproj`). The
  extension sets are disjoint (a test enforces it), so a file's extension
  names exactly one app and routing is unambiguous (png → PhotoCraft, raw
  formats → LightCraft, pdf → PdfCraft, svg → VectorCraft).
- `CraftApp? craftAppById(String)` (exact, case-insensitive),
  `CraftApp? craftAppForFile(String path)`, and `resolveCraftApp(String
  query)` mirroring `resolveProject` (exact id → case-insensitive name →
  prefix; ambiguity is an error naming the candidates).
- `CraftMcpProfile { List<String> extraArgs; List<String> allowedTools; }`
  holds the per-app MCP facts listed in C (no root flag: see the probe in
  «Measured facts»).
- `CraftInstall { String version; String installation /*user|system*/ }`
  and `parseFlatpakList(String stdout) → Map<String, CraftInstall>` for
  `flatpak list --app --columns=application,version,installation`, keeping
  only `ai.storyteller.*`.

### `CraftSuiteService` — `lib/features/craft_apps/craft_suite_service.dart`

Constructor injects a `ProcessRunner` (list/info), a `StartDetached`
function (default `Process.start(..., mode: ProcessStartMode.detached)`),
`flatpakPath` (default `/usr/bin/flatpak`, absolute: the exports `bin/` is
not on PATH), `isLinux`, `fileExists`. `unavailableReason` (not Linux, no
flatpak binary) in the `Ds4ControlService` style.

- `Future<Map<String, CraftInstall>> installed()` — one `flatpak list` call.
- `Future<CraftLaunchResult> launch(CraftApp app, {String? file})`:
  `flatpak run <flatpakId>` or, with a file,
  `flatpak run --file-forwarding <flatpakId> @@ <abs file> @@` (same as the
  `.desktop` files; pdfcraft also takes it this way). Argv, never a shell
  string. Refuses: app not installed, file missing or not a regular file.
  Detached: the app outlives BrainiacPlus and never blocks a tool.

## A — Launch

### Page `CraftAppsScreen` (`/craft-apps`)

Mirrors `ConnectionsScreen`: `PageEscapeScope` → `Scaffold` →
`AppTheme.backgroundGradient` → `PageNavCluster` header «APP CREATIVE» →
intro line → a responsive `Wrap` of 12 cards (min 240 px) + one launcher
card. Each card: icon, name, Italian label, installed version or «non
installata», and **Apri** (disabled with the reason when not installed or
the service is unavailable). A failed launch shows a SnackBar with the
reason. State: `craftSuiteProvider` (`StateNotifier<CraftSuiteState>`) with
the installed map, loaded on open and on `AppLifecycleListener.onResume`.
C and B add their controls to the same card and the same state.

Entry points: a sidebar row «App creative» in DESTINAZIONI after
«Connessioni» (`Icons.palette_outlined`); the chat chip action
`open_craft_apps`; `UiAction.openCraftApps` in the ui-commands spool (so
the page can be driven on Wayland). **Sidebar budget**: the test at 722 px
requires no scroll. If the extra row overflows, the fallback is to drop the
sidebar row and reach the page from the Pacchetti header instead (plus the
chip and the spool). Measured while planning: the row fits at text scale
1.0 (66 px slack) but not at 1.15 (18 px slack, the row needs 40), so the
fallback lands.

### Agent tool `apps`

- Schema (before `done`): `apps(action: 'list'|'open', name?, path?)`.
  Description short (ds4 prefill cost): «Elenca o apri le app creative
  (PhotoCraft, GridCraft…). open: name = app; path = file da aprire
  (facoltativo; senza name sceglie l'app dal tipo di file).»
- `ToolType.apps` added to the enum, `typeFromName`, `capabilityOf` →
  `appStateMutation` (attended only; an unattended run must never pop GUI
  windows), `capabilityOfCall` refines `list` → `retrieval`. Every
  exhaustive switch updated (executor dispatch, `_updateGate` no-dirty
  group, graph recorder no-artifact group, `isChangingTool` true (like
  `projects`: otherwise a run that really opens a window gets the no-op
  verdict; a lone `list` also counts, accepted),
  `_applyStep`, `_historyDigest`); `_verbs` gets `apps: 'apre'`.
- Executor `_apps` modelled on `_projects`: action lower-cased; null
  collaborators → `Refused: … only available in an interactive
  conversation, not in an unattended run.`; plan mode → `PLAN: would open
  …`; `path` validated by the executor (absolute or relative to the
  workspace root, must exist and be a regular file); unknown action lists
  `list, open`. `list` returns a compact table (id · name · label ·
  version or «non installata»), never the full catalogue. Non-terminal.
- Collaborators `CraftAppLister` and `CraftAppLauncher` wired only in
  `agentRunnerProvider`; the background queue passes none.

## C — MCP

### Registry and config changes (generic, used by the suite)

1. `McpServerConfig.allowedTools: List<String>?` (absent = all, backward
   compatible JSON), `timeoutSeconds: int?` (absent = 30) and `hint:
   String?` (appended to each tool description). The registry
   applies the allowlist in `toolSchemas`, `toolCountByServer` and
   **refuses** non-listed names in `call` (today any name is forwarded).
   `toolCountByServer` also reports the server's full count so Settings can
   show «4 di 161 strumenti»; an allowlist that matches nothing is shown as
   a warning, not silently as zero.
2. `McpServerConfig` gains `copyWith`, `==`/`hashCode` and a
   `sameProcess(other)` predicate (command, args, env equal).
   `McpRegistry.connectAll` becomes a reconcile: keep running clients whose
   `sameProcess` holds (updating trust/allowlist/timeout in place), dispose
   removed or changed ones, connect new ones. Toggling one server no longer
   restarts the others.
3. `StdioMcpTransport.dispose` closes stdin before `kill()`.
4. Connect at startup: the dashboard's eager-watch block also watches
   `mcpConnectionProvider`; `agentRunnerProvider` watches it too, so the
   tools snapshot refreshes once servers are up.

Each of 1–4 is its own commit with its own tests.

### Suite presets

`craftMcpServer(CraftApp app, List<String> roots) → McpServerConfig`:

- `name: app.id` (slug ≤ 11 chars, so `mcp__<slug>__<tool>` ≤ 64 chars),
  `command: '/usr/bin/flatpak'`, `trusted: false`, `timeoutSeconds: 120`.
- `args: ['run', '--die-with-parent', for each root '--filesystem=<root>',
  '--command=<app>-cli', <flatpakId>, 'mcp', ...profile.extraArgs]`, where
  `roots = effectiveProjectRoots(...)` (the dashboard scan roots, which
  include `~/BrainiacPlus/agent_workspace`). Only vectorcraft has
  `extraArgs: ['--headless']`. No app-level root flags (see the probe in
  «Measured facts»): the catalogue drops `CraftRootFlag`/`rootFlag`.
- `hint`: a new optional `McpServerConfig.hint` appended to every tool
  description of that server. Suite servers get «File: percorsi assoluti
  dentro <root1>, <root2>; altrove il salvataggio si perde.» — the model
  otherwise saves to `/tmp` and the sandbox swallows the file.
- `allowedTools` per app (list + run + inspect + open + save; ~2–5 KB):

| app | allowedTools |
|---|---|
| photocraft | command_list, command_run, doc_inspect, doc_open, doc_save |
| vectorcraft | command_list, command_run, doc_inspect, open_file, save_file |
| filmcraft | command_list, command_run, doc_inspect, project_inspect |
| lightcraft | command_list, command_run, doc_inspect, query_photos |
| pdfcraft | doc_open, doc_info, text_extract, doc_save, command_list, command_run |
| effectcraft | command_list, command_run, doc_inspect, open_project, save_project |
| designcraft | list_commands, execute, inspect_document, open_document, save_document |
| wordcraft | list_commands, execute, inspect_document, open_document, save_document |
| soundcraft | list_commands, execute, inspect_session, open_session, save_session |
| deckcraft | list_commands, run_command, inspect_document, open_presentation, save_presentation |
| cadcraft | list_commands, execute, inspect_drawing, open, save |
| gridcraft | list_commands, execute_command, inspect_workbook, open_workbook, save_workbook |

- `withCraftServers(List<McpServerConfig> current, Set<String> enabledIds,
  List<String> roots) → List<McpServerConfig>` (pure): adds/updates the
  suite entries for `enabledIds`, removes suite entries no longer enabled,
  rewrites args when roots changed, keeps the user's `trusted` choice and
  never touches non-suite servers. A suite entry is recognised by
  `name ∈ craftSuite ids && args contains its flatpakId`; a user-made server
  that merely shares a name is left alone and the toggle reports the clash.
- UI: each card on `CraftAppsScreen` gets a switch «Usa con l'agente»
  (off by default; only installed apps) that saves through
  `withCraftServer(current, app, enabled, roots)`: it adds/enables or
  removes that one app's suite server and leaves every other server —
  suite servers switched off in Settings included, with their trust —
  exactly as it was (`withCraftServers` is the same rule applied to the
  whole suite). A note under the grid: enabled apps add their tools to
  every agent request; enable only the ones in use. Trust stays in
  Settings → «Server MCP» (untrusted = asks in chat, refused in background).
- Roots follow the settings: the startup bootstrap listens to
  `projectRoots` and applies `rebuildCraftServers(current, roots)`, which
  rewrites args and hint of every suite server and keeps its enabled and
  trusted state: the sync never adds, removes, enables or disables one
  (it ignores the load from disk, which changes the list's identity only).

## B — Management

- `CraftReleaseClient` (injected `HttpText`): `latest(app)` → `GET
  https://api.github.com/repos/<repo>/releases/latest`, picks
  `<id>-<ver>-linux-x86_64.flatpak` (launcher: `artcraft-launcher-…`),
  records its `digest`, and the `SHA256SUMS.txt` asset URL;
  `expectedSha256(release)` reads the sums file and must agree with the
  digest when both exist. Unauthenticated (60 req/h): only on an explicit
  «Controlla aggiornamenti» or an install click, results kept in the
  session state.
- `CraftUpdater` (injected `Downloader`, `FileSha256`, temp dir, runner):
  `installOrUpdate(app, release)`: expected SHA-256 first → fresh temp dir
  → stream download with progress (redirects followed, 60 s timeout on
  headers and on a stalled body) → SHA-256 (`package:crypto`, dart.dev
  publisher, BSD-3; already transitive, added as a direct dependency in its
  own commit) must equal the expected sum → `flatpak install --user -y
  --noninteractive <bundle>` → re-read `installed()` and verify the new
  version → delete the temp dir. Any mismatch aborts before install;
  flatpak never runs on a mismatch. Never through pkexec.
- Timeout: the install runner is `KillOnTimeoutProcessRunner`. When
  `flatpak install` times out (10 min) it sends SIGKILL to flatpak, so
  nothing reads the bundle any more and the temp dir is deleted like in
  every other case. The failure message says the install was interrupted
  and can be retried. There is no «may still run» state: the result
  carries no extra flag and the controller does not keep the row busy.
- `CraftUpdatesController.installOrUpdate(app)`: one per app at a time;
  the row stays busy until the suite is re-read (no second «Aggiorna» in
  between); successes AND failures go to the activity log
  (`ActivityType.packages`), like `PackageController`.
- Version compare with `compareVersions` (`toolchain_probe.dart`).
- UI: `CraftSuiteUpdates` widget (rows: app, installed, latest, Installa /
  Aggiorna / Aggiornata, per-row progress and error). Shown as a 4th filter
  «Craft» in `PackagesScreen` (body replaced by the widget, the global
  spinner untouched), and its per-app button also appears on the
  `CraftAppsScreen` cards. The launcher is included (it self-updates too,
  this is just visibility).
- The `package` agent tool keeps refusing flatpak (no agent installs).

## Security

- No new network endpoint is called without a user click (B only, GitHub
  API + release downloads over HTTPS). AI endpoints stay loopback.
- Integrity: bundles are not GPG-signed; SHA-256 against the published sums
  is the only guarantee, so B checks two sources when available and aborts
  on any mismatch.
- The `apps` tool cannot run unattended (policy + null collaborators).
- MCP servers: untrusted by default; filesystem grants limited to the
  project roots (bwrap); a per-tool path hint;
  `--die-with-parent`; allowlist enforced in `call`, not only in the
  schema list.
- Launcher permissions noted, not changed: it has `org.freedesktop.Flatpak`
  talk (can run host commands) and network.

## Testing

TDD per unit; fakes mirror the existing ones (`FakeRunner`,
`_FakeTransport`, `FakePackageService`). Required coverage:

- catalogue: ids/slug length, extension routing, resolve (exact, ci,
  prefix, ambiguous), `parseFlatpakList`.
- service: launch argv with and without file, refusals, unavailable reason.
- `apps` tool: alignment (schema ↔ enum ↔ capability), list/open, plan,
  unattended refusal, bad path, unknown action.
- MCP: allowlist filtering + refusal in `call`, JSON round trip of new
  fields (old JSON still parses), reconcile keeps unchanged clients alive,
  dispose closes stdin, `withCraftServers` (add, remove, roots change, user
  trust kept, clash), preset argv per app.
- B: release asset selection, checksum parsing, mismatch aborts before
  install, version verify after install, progress, temp cleanup.
- Widgets: `CraftAppsScreen` (cards, disabled reasons, switch saves),
  `CraftSuiteUpdates`, sidebar/route/chip/spool tests extended.
- Gates: `dart format lib test && flutter analyze && flutter test`;
  coverage ≥ 80 % on new files. Real-app check through the ui-commands
  spool + `xwd` screenshot.

## Out of scope — flagged, not fixed here

- Plan mode does not stop MCP calls (`_mcpCall` ignores `readOnly`).
- A 400 with tools attached disables native tools for the whole session.
- MCP image results are flattened to `[image]`; `structuredContent`
  ignored.
- `PackagesScreen` English strings and missing `PageEscapeScope`.
- CLAUDE.md names a non-existent `GlassmorphismDecoration`; its «Mappa»
  misses `connections` (this work adds `craft_apps`).

## Launcher sync (2026-11-15)

Supersedes «B — Management» for the apps. Measured on the user's PC: the
native Launcher (AppImage, self-updated to v0.19.2) installs new apps as
AppImages in `~/Applications` and records them in
`~/.local/share/artcraft-launcher/installed.json`; its 19-app catalogue
(signed TOML in a JSON envelope) is in
`~/.cache/artcraft-launcher/launcher-catalog.json`, and every app's latest
version with SHA-256 comes in one answer from
`https://api.storyteller.ai/v1/craft_apps/release_info` (cached as
`feed.json`). The GitHub check cost 13 API calls per click and hit the
60/hour limit.

Decisions (user): the Launcher does updates; BrainiacPlus shows what is
new and opens the Launcher. With no Launcher, BrainiacPlus installs it on
a click (AppImage from the feed, SHA-256, `~/Applications`, menu entry).
The 12 curated apps keep their MCP allowlists and extensions; the others
open and list, but have no MCP and are not linkable to a project until a
profile is written. Plan:
`docs/superpowers/plans/2026-11-15-artcraft-launcher-sync.md`.
