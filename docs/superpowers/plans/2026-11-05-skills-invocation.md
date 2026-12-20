# Skills invocation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Skills work like Agent Skills: a short description is always in context, the model loads a skill's body itself with a `skill` tool, the person invokes one with `/` in the composer, and MCP prompts of connected servers (VectorCraft's `poster`, `icon-set`…) are skills too.

**Architecture:** Optional YAML-like frontmatter in `.brainiac/skills/<slug>.md` parsed by a small pure-Dart reader. A `SkillCatalog` merges project skills and MCP prompts into one list of `SkillEntry`. The index block uses descriptions; the `skill` tool returns a body (project file or `prompts/get`); the composer's `/` menu inserts a skill chip that serializes to the body, replacing today's raw «Usa» prefill and the hard-coded `curatedSkills` mention list.

**Tech Stack:** Flutter, Riverpod, MCP client (`lib/features/ai_assistant/mcp/`), composer (`chat_input_bar.dart`, `chat_composition.dart`, `mention_source.dart`).

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (D9). Independent of P1; the craft-prompt filter by project uses P2's link when merged (until then: all connected servers).

## Global Constraints

- Frontmatter: first line `---`, `key: value` lines, closing `---`. Keys: `description` (≤ 300 chars), `when` (≤ 200 chars), `apps` (comma list of craft ids), `user_only` (`true`/`false`). Unknown keys ignored. No frontmatter = today's behaviour (description = first non-empty line).
- Index block header (exact): `PROJECT SKILLS (load one with the skill tool when it fits; the user can type /name):` then `- <name>: <description>[ — quando: <when>]`. `user_only` skills are listed with ` (solo su richiesta)` and the tool refuses them. Cap stays `maxIndexChars = 1500`.
- MCP prompts appear as `<server>:<prompt>` (e.g. `vectorcraft:poster`), description from `prompts/list`; only servers that are connected, and — once P2 is merged — for Craft servers only apps linked to the active project.
- `skill` tool schema (exact description): `Carica le istruzioni di una skill del progetto (o di un'app, nome «app:prompt») prima di usarla.` Param `name` (required), `arguments` (object, MCP prompts only).
- `skill` output: the body without frontmatter, prefixed `SKILL <name>:\n`; capped at 6000 chars with `…[troncata]`.
- `/` menu: opens when `/` is typed at the start of the composer or after a space; filters by name prefix then substring; Enter inserts the chip `/<name>`; Esc closes. Max 8 rows.
- No new dependency (hand-rolled parser; `pubspec.yaml` untouched).
- Gates: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

- A skill file that starts with `---` but never closes it → whole file is the body, description = first non-empty line after `---`; no crash.
- MCP server disconnects between listing and `skill vectorcraft:poster` → refusal `Il server vectorcraft non è collegato.`, not a hang (30 s → the server's timeout).
- A prompt with required arguments called without them → output lists the required argument names so the model can retry.
- Two skills whose names differ only by case/accent → slug rules decide (existing `slugify`), the menu shows both slugs.
- Composer with text before `/` (e.g. a path `src/app`) → the menu does not open inside a word.

---

### Task 1: Frontmatter and descriptions

**Files:**
- Create: `lib/features/ai_assistant/services/skill_frontmatter.dart`
- Modify: `lib/features/ai_assistant/services/project_skills_service.dart` (`ProjectSkill` gains `final SkillMeta meta;` and `String get body`; `skillsIndexBlock` uses the meta, header from Global Constraints)
- Test: `test/features/ai_assistant/skill_frontmatter_test.dart`, `test/features/ai_assistant/project_skills_service_test.dart` (extend)

**Interfaces:**
- Produces:
  - `class SkillMeta { final String? description; final String? when; final List<String> apps; final bool userOnly; static const none; }`
  - `({SkillMeta meta, String body}) parseSkillFile(String text)`

- [ ] **Step 1: Failing tests** — full frontmatter parsed; `apps: vectorcraft, photocraft` → two ids; `user_only: true`; unclosed `---` → `SkillMeta.none` and body == text; no frontmatter → body == text; index line `- poster-bar: Locandina A3 per eventi — quando: serata o concerto`; `user_only` line ends with ` (solo su richiesta)`.
- [ ] **Step 2: Run** `flutter test test/features/ai_assistant/skill_frontmatter_test.dart test/features/ai_assistant/project_skills_service_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(skills): frontmatter with description, when, apps, user_only`.

### Task 2: MCP prompts in the client and registry

**Files:**
- Modify: `lib/features/ai_assistant/mcp/mcp_client.dart` (~l.166 `connect` records `capabilities.prompts`; new methods next to `callTool` ~l.202)
- Modify: `lib/features/ai_assistant/mcp/mcp_registry.dart` (prompt listing per live server, cached after connect)
- Test: `test/features/ai_assistant/mcp_client_test.dart`, `test/features/ai_assistant/mcp_registry_test.dart` (extend; `fake_mcp_transport.dart` answers `prompts/list` / `prompts/get`)

**Interfaces:**
- Produces:
  - `class McpPrompt { final String name; final String? description; final List<({String name, bool required, String? description})> arguments; }`
  - `Future<List<McpPrompt>> McpClient.listPrompts()` — `[]` when the server did not declare `prompts` or answers «method not found» (cadcraft, pdfcraft… measured).
  - `Future<String> McpClient.getPrompt(String name, Map<String, String> arguments)` — joins the text contents of `messages` with blank lines.
  - `List<({String server, McpPrompt prompt})> McpRegistry.prompts` and `Future<String> McpRegistry.getPrompt(String server, String name, Map<String,String> args)` — throws `McpException` for an unknown/disconnected server.

- [ ] **Step 1: Failing tests** — fake server with two prompts → two `McpPrompt`s with arguments; server without the capability → `[]` and no request sent; `-32601` → `[]`; `getPrompt` joins two text messages; image content skipped.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(mcp): read prompts from MCP servers`.

### Task 3: Skill catalog

**Files:**
- Create: `lib/features/ai_assistant/services/skill_catalog.dart`
- Create: `lib/features/ai_assistant/providers/skill_catalog_provider.dart`
- Test: `test/features/ai_assistant/skill_catalog_test.dart`

**Interfaces:**
- Consumes: Tasks 1–2; P2 `ProjectCraftLinkStore` when present (behind a `Set<String>? Function(String projectPath) linkedCraftApps` parameter, null = all).
- Produces:
  - `enum SkillOrigin { project, mcpPrompt }`
  - `class SkillEntry { final String name; final String description; final String? when; final SkillOrigin origin; final bool userOnly; final String? server; final McpPrompt? prompt; }`
  - `List<SkillEntry> buildSkillCatalog({required List<ProjectSkill> project, required List<({String server, McpPrompt prompt})> prompts, Set<String>? linkedCraftApps})` — project skills first (sorted), then prompts (sorted by name); Craft servers filtered by `linkedCraftApps` when non-null; other servers always kept.
  - `final skillCatalogProvider = Provider<List<SkillEntry>>` (active project + registry).
  - `String skillCatalogIndexBlock(List<SkillEntry> entries)` replaces the project-only index in `projectAssistantContext` (`project_context.dart:34`).

- [ ] **Step 1: Failing tests** — project skill + `vectorcraft:poster` → two entries in that order; `linkedCraftApps {}` drops vectorcraft but keeps a non-Craft server's prompt; index under 1500 chars with 40 entries ends with `…[more skills omitted]`.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(skills): one catalog of project skills and MCP prompts`.

### Task 4: `skill` tool

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart` (schema per Global Constraints, before `done`)
- Modify: `lib/features/ai_assistant/models/agent_tool_call.dart` (`ToolType.skill`, name `skill`; `AgentToolCall.skillName`, `skillArgsJson`)
- Modify: `lib/features/ai_assistant/services/tool_call_parser.dart`
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`ToolType.skill => CapabilityClass.retrieval`; a `server:prompt` call is still retrieval — prompts/get runs no tool)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`_skill`; collaborator `typedef SkillLoader = Future<String> Function(SkillEntry entry, Map<String,String> args);` + `List<SkillEntry> Function()? skills`)
- Test: `test/features/ai_assistant/skill_tool_test.dart`

**Interfaces:**
- Consumes: Task 3.
- Produces: `ToolType.skill`.

Behaviour: unknown name → `Skill sconosciuta: <name>. Disponibili: <up to 10 names>.`; `userOnly` → `Refused: <name> si usa solo su richiesta della persona.`; missing required prompt args → `Mancano gli argomenti: <a>, <b>.`; success → Global Constraints output. Works in plan mode and unattended runs (retrieval). Every exhaustive switch updated as for `ask`/`apps`; `_verbs` → `'legge la skill'`.

- [ ] **Step 1: Failing tests** — alignment (schema ↔ enum ↔ capability); project skill body returned without frontmatter and prefixed; 7000-char body truncated; prompt entry calls the loader with args; userOnly refusal text exact.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(agent): skill tool loads a skill on demand`.

### Task 5: `/` menu and skill chips in the composer

**Files:**
- Create: `lib/features/ai_assistant/widgets/chat/slash_menu.dart`
- Modify: `lib/features/ai_assistant/widgets/chat/chat_input_bar.dart` (~l.266 next to the `@` trigger)
- Modify: `lib/features/ai_assistant/models/chat_composition.dart:134` (skill part serializes to `Usa la skill <name>:\n<body>`; MCP prompt parts fetch the body at send time)
- Modify: `lib/features/ai_assistant/services/mention_source.dart:57-72,175-179` (replace `curatedSkills` with `skillCatalogProvider` entries)
- Modify: `lib/features/ai_assistant/widgets/project/project_skills_panel.dart:198` («Usa» inserts the chip instead of prefilling the raw body)
- Test: `test/features/ai_assistant/slash_menu_test.dart`, `test/features/ai_assistant/chat_input_bar_test.dart` (extend)

**Interfaces:**
- Consumes: Task 3, existing composition chips.
- Produces: `class SlashMenu extends StatelessWidget { const SlashMenu({required List<SkillEntry> entries, required String query, required ValueChanged<SkillEntry> onPick}); }`

- [ ] **Step 1: Failing widget tests** — typing `/po` lists `poster-bar` and `vectorcraft:poster` (≤ 8 rows); Enter inserts a chip; Esc closes; `src/app` typed does not open the menu; sending a chip with project skill sends `Usa la skill poster-bar:\n<body>`; «Usa» in the panel puts a chip in the composer.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; `flutter test test/features/ai_assistant/new_chat_composer_regression_test.dart test/features/ai_assistant/project_skills_panel_test.dart` still PASS (update expectations of «Usa» only).
- [ ] **Step 5: Commit** `feat(chat): / menu and skill chips`.

### Task 6: Live check and docs

**Files:**
- Modify: `.claude/CLAUDE.md` («Mappa», AI assistant bullet: skill frontmatter, `skill` tool, MCP prompts as skills)

- [ ] **Step 1: Gates** green.
- [ ] **Step 2: Live** — VectorCraft linked and enabled; in Agent mode ask «Fai una locandina per sabato sera» and check the run calls `skill vectorcraft:poster` before the VectorCraft tools (record yes/no and the model's steps in the spec «Esito»).
- [ ] **Step 3: Commit** `docs: skills invocation in the map`.
