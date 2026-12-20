# Craft project link Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Any project can link one or more ArtCraft Crafting Apps; the link shows on the project page (open the app, open the project's files in the right app, agent tools on/off), tells the agent which apps the project uses, and decides which Craft MCP tools a run carries.

**Architecture:** A pure-Dart link file `.brainiac/craft.json` (`ProjectCraftLink` + store). A context block joins `projectAssistantContext`. A rail card + floating panel on `ProjectDetailScreen`. The `apps` tool gains `link`, `unlink`, `tools`. A per-run `CraftToolScope` filters the Craft servers' schemas: linked apps upfront, other enabled apps only after `apps tools`; non-Craft MCP servers unchanged.

**Tech Stack:** Flutter, Riverpod, existing Craft feature (`lib/features/craft_apps/`), MCP registry.

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (D6, D7).

## Status (2026-11-07, evening)

Branch `feat/craft-project-link`: Tasks 1-5 done, final review done and its
6 Important findings fixed (`5c336259`), gates green (13 316 tests). Left:
Task 6 Step 2 (live check on Qwen: needs the GPU and the user's go) and the
`.mcpb` rebuild (`tool/mcpb/build.sh`, since `projectAssistantContext`
changed). Deferred minors and rulings: local ledger
`.superpowers/sdd/2026-11-05-craft-project-link/progress.md`.

## Global Constraints

- File: `<project>/.brainiac/craft.json`, JSON `{ "schema": 1, "apps": ["photocraft", "vectorcraft"] }`, ids from `craftSuite` only, order kept, duplicates dropped. Unknown ids are kept on disk, ignored in use, shown as «app sconosciuta» on the card.
- Written only by the project card and by attended `apps link|unlink`; never by background runs (null collaborators → `Refused: … only available in an interactive conversation, not in an unattended run.`, as `apps open`).
- Context block ≤ 600 chars, header `CRAFT APPS (linked to this project):`, one line per app: `- <id> (<name>, <labelIt>): <installata <ver> | non installata>; strumenti: <attivi | da caricare con apps tools | spenti>`, then `Files: save inside <project>/assets/ or exports/.`
- Tool selection (spec D7): Craft suite server tools of linked apps are sent upfront; enabled unlinked apps only after `apps tools name=<id>` in the same run; no active project → no Craft schemas upfront. Non-suite MCP servers: unchanged.
- `apps tools` output: `Caricati <n> strumenti di <Name>: <comma-separated names>. Usali dal prossimo passo.`
- Linking an app whose suite server is absent or off calls `setCraftAgentEnabled(read, id, true)`; unlinking never turns a server off (other projects may use it).
- UI copy: card title «App creative»; buttons «Apri», «Aggiungi app», «Togli dal progetto»; switch «Strumenti all'agente»; empty state «Nessuna app collegata. Le app ArtCraft aprono e modificano i file di questo progetto.»
- Gates: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

- `craft.json` hand-edited to invalid JSON or `apps: "photocraft"` → treated as no link, card offers «Aggiungi app», nothing crashes; saving rewrites a valid file.
- Linked app not installed → card shows «non installata» with a link to Pacchetti → Craft; `apps open` refuses with the install hint; its tools are not sent.
- Project path outside every `--filesystem` root (custom folder) → card warns «le app non vedono questa cartella» and the context block says so; no silent lost saves.
- `apps tools` for an app whose server is off → refusal naming the switch, not an empty load.
- Switching the active project mid-chat → the next run uses the new project's linked set; a loaded set never leaks into the next run.

---

### Task 1: Link model and store

**Files:**
- Create: `lib/features/craft_apps/project_craft_link.dart`
- Test: `test/features/craft_apps/project_craft_link_test.dart`

**Interfaces:**
- Produces:
  - `class ProjectCraftLink { final List<String> apps; final List<String> unknown; const ProjectCraftLink(...); static const empty; List<CraftApp> get craftApps; ProjectCraftLink withApp(String id); ProjectCraftLink withoutApp(String id); Map<String,dynamic> toJson(); static ProjectCraftLink fromJson(Object? json); }`
  - `class ProjectCraftLinkStore { const ProjectCraftLinkStore(); File fileFor(String projectPath); ProjectCraftLink read(String projectPath); bool write(String projectPath, ProjectCraftLink link); }` — atomic write (temp + rename), creates `.brainiac/`.

- [x] **Step 1: Failing tests** — round trip; `fromJson({'schema':1,'apps':['photocraft','photocraft','nope']})` → `apps == ['photocraft']`, `unknown == ['nope']`; `fromJson('x')` → empty; `read` of a missing file → empty; `write` then `read` equal; `withApp` on a launcher id throws `ArgumentError`.
- [x] **Step 2: Run** `flutter test test/features/craft_apps/project_craft_link_test.dart` — FAIL.
- [x] **Step 3: Implement** (pure Dart + `dart:io`, like `ProjectSkillsService`).
- [x] **Step 4: Run** — PASS.
- [x] **Step 5: Commit** `feat(craft): per-project link file .brainiac/craft.json`.

### Task 2: Context block

**Files:**
- Create: `lib/features/craft_apps/craft_context_block.dart`
- Modify: `lib/features/ai_assistant/services/project_context.dart:29-37` (add the block after the skills index)
- Test: `test/features/craft_apps/craft_context_block_test.dart`

**Interfaces:**
- Consumes: Task 1.
- Produces: `String craftContextBlock(String projectPath, {required ProjectCraftLink link, required Map<String, CraftInstall> installed, required Set<String> agentServers, required List<String> roots})` (pure; empty string when no linked app) and a sync wrapper used by `projectAssistantContext` that reads the link and the last known `craftSuiteProvider` state through a top-level `CraftContextSnapshot` (set by the provider on refresh; empty until the first refresh).

- [x] **Step 1: Failing tests** — two linked apps, one installed with server on → two lines with the exact wording from Global Constraints; no link → `''`; project outside roots → line `Attenzione: le app non vedono questa cartella.`; 12 linked apps → length ≤ 600 with `…[altre app omesse]`.
- [x] **Step 2: Run** — FAIL.
- [x] **Step 3: Implement.**
- [x] **Step 4: Run** — PASS; `flutter test test/features/ai_assistant/project_context_test.dart` (if present) still PASS.
- [x] **Step 5: Commit** `feat(craft): the agent knows the project's Craft apps`.

### Task 3: Project card and panel

**Files:**
- Create: `lib/features/craft_apps/providers/project_craft_provider.dart`
- Create: `lib/features/craft_apps/widgets/project_craft_card.dart`
- Create: `lib/features/craft_apps/widgets/project_craft_panel.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart` (panel id `static const _pCraft = 'craft';` next to `_pKit` ~l.178; card in `_dockedContext` ~l.757 under the Kit card; panel registered where the other `_p*` panels are built)
- Test: `test/features/craft_apps/project_craft_card_test.dart`

**Interfaces:**
- Consumes: Task 1, `craftSuiteProvider`, `launchCraftAppForAgent`-style launch via `craftSuiteProvider.notifier.launch(app, file:)`, `setCraftAgentEnabled`, `craftAppForFile`.
- Produces:
  - `final projectCraftProvider = StateNotifierProvider.family<ProjectCraftController, ProjectCraftLink, String>` (key = project path) with `Future<void> link(String id)`, `Future<void> unlink(String id)`.
  - `List<({String path, CraftApp app})> craftFilesOf(String projectPath, {int limit = 50})` — files under `assets/` and `exports/` (then the project root, depth 2) whose extension routes to a Craft app, newest first.

Card: chips per linked app (icon, name, version / «non installata»), «Apri» per chip, «Aggiungi app» (menu of installed suite apps not linked, then not installed ones greyed with «Installa da Pacchetti»), up to 5 recent files with «Apri in <App>». Panel: full list of files grouped by app, per-app switch «Strumenti all'agente» (reads/writes the suite server via `setCraftAgentEnabled`), «Togli dal progetto».

- [x] **Step 1: Failing widget tests** (fake suite state, temp project dir) — empty state text exact; «Aggiungi app» → «PhotoCraft» writes `craft.json` with `photocraft` and calls the enable function once; a `logo.svg` under `assets/` shows «Apri in VectorCraft»; non-installed linked app shows «non installata» and its «Apri» is disabled with the reason.
- [x] **Step 2: Run** — FAIL.
- [x] **Step 3: Implement** with `HudPanel`/`HudTheme` tokens and `AppIcons`, mirroring `project_kit_card.dart`.
- [x] **Step 4: Run** — PASS; `flutter test test/features/dashboard/` still PASS (layout tests of the rail).
- [x] **Step 5: Commit** `feat(craft): App creative card and panel on the project page`.

### Task 4: Per-run Craft tool scope

**Files:**
- Create: `lib/features/craft_apps/craft_tool_scope.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart:617-640` (`buildOllamaChat`: new param `List<Map<String, dynamic>> Function()? extraToolsOf`, resolved per call; keep `extraTools` for the background queue) and `:396-422` (attended runner passes `extraToolsOf: () => scope.filter(mcpRegistry.toolSchemas)`)
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart` (call an optional `void Function()? onRunStart` at the start of each run, used for `scope.reset()`)
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart:239-251` (background runs: same filter with `loaded` always empty, linked set of the run's project)
- Test: `test/features/craft_apps/craft_tool_scope_test.dart`

**Interfaces:**
- Consumes: Task 1, `craftSuite`, `craftAppById`.
- Produces: `class CraftToolScope { CraftToolScope({required Set<String> Function() linked}); final Set<String> loaded; void load(String appId); void reset(); bool includesServer(String server); List<Map<String, dynamic>> filter(List<Map<String, dynamic>> schemas); }` — a schema belongs to a Craft server when its function name starts with `mcp__<id>__` for an `id` in `craftSuite`; included when `id ∈ linked() ∪ loaded`; every other schema passes.

- [x] **Step 1: Failing tests** — schemas from `photocraft`, `gridcraft`, `myserver`; linked `{photocraft}` → photocraft + myserver kept, gridcraft dropped; `load('gridcraft')` → all kept; `reset()` → gridcraft dropped again; linked empty → only myserver.
- [x] **Step 2: Run** — FAIL.
- [x] **Step 3: Implement** the scope; wire it. Add a runner test: a fake chat that records the `tools` of each call sees gridcraft only after `scope.load('gridcraft')` between two turns (the `apps tools` action arrives in Task 5).
- [x] **Step 4: Run** `flutter test test/features/craft_apps/craft_tool_scope_test.dart test/features/ai_assistant/mcp_runner_catalogue_test.dart` — PASS.
- [x] **Step 5: Commit** `feat(craft): runs carry only the project's Craft tools`.

### Task 5: `apps link | unlink | tools`

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart:325-342` (enum `['list','open','link','unlink','tools']`; description stays one sentence: `Elenca, apri o collega al progetto le app creative (PhotoCraft…). tools: carica gli strumenti di un'app per questa run.`)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`_apps` ~l.760–920; new collaborators)
- Modify: `lib/features/ai_assistant/models/execution_policy.dart:60-68` (`tools` → `retrieval` like `list`)
- Modify: `lib/features/ai_assistant/services/apps_tool.dart` (`formatCraftAppList` marks linked apps with `· collegata`)
- Test: `test/features/ai_assistant/apps_tool_test.dart` (extend)

**Interfaces:**
- Consumes: Task 1, Task 4's `CraftToolScope`.
- Produces: typedefs `typedef CraftLinker = Future<String> Function(CraftApp app, {required bool link});` and executor params `CraftLinker? linkCraftApp`, `CraftToolScope? craftTools`.

Behaviour: `link`/`unlink` need an active project (`Refused: nessun progetto attivo.`); plan mode → `PLAN: would link …`; `tools` with server off → `Refused: <Name> non è acceso per l'agente: attivalo dalla card App creative o da App creative → «Usa con l'agente».`; `tools` success output per Global Constraints; `open` without `name` and `path` but with exactly one linked app opens that app.

- [x] **Step 1: Failing tests** — enum ↔ schema alignment; `link photocraft` with fake linker → linker called with `link: true`; null linker → unattended refusal text; `tools gridcraft` with scope → `scope.loaded` contains `gridcraft` and output lists its allowlisted names; capability of `tools` is `retrieval`.
- [x] **Step 2: Run** `flutter test test/features/ai_assistant/apps_tool_test.dart` — FAIL.
- [x] **Step 3: Implement.**
- [x] **Step 4: Run** — PASS.
- [x] **Step 5: Commit** `feat(agent): apps link, unlink and tools`.

### Task 6: Live check and docs

**Files:**
- Modify: `.claude/CLAUDE.md` («Mappa»: one line on `.brainiac/craft.json`, the card, `apps tools`)
- Modify: `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` («Esito» section)

- [ ] **Step 1: Gates** green.
- [ ] **Step 2: Live** — link VectorCraft to a test project in `agent_workspace`, enable its tools, ask in Agent mode «Crea un'icona a forma di stella in assets/star.svg con VectorCraft». Capture the request body size with VectorCraft linked vs all 12 enabled and unlinked (expect only VectorCraft's schemas upfront); record both numbers and whether `assets/star.svg` exists afterwards.
- [ ] **Step 3: Commit** `docs: Craft project link in the map, live numbers`.
