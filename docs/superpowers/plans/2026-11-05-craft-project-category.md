# «Progetto creativo» category Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The new-project wizard (Ctrl+N) and the chat `projects create` can create a creative project built around the ArtCraft apps, and every other project type can start with Craft apps linked.

**Architecture:** A new `AppType.creative` with files-only recipes (no toolchain, `ProjectKind.generic`) that carry `Recipe.craftApps`. `CreationRequest.craftApps` (preset from the recipe, editable in the plan step for any type) is written to `.brainiac/craft.json` through P2's `ProjectCraftLinkStore`. The `projects create` tool gains an optional `apps` argument.

**Tech Stack:** Flutter, Riverpod, `lib/core/project_recipes/`, wizard `lib/features/dashboard/widgets/new_project/`.

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (D8). **Requires P2 merged** (`ProjectCraftLink`, `ProjectCraftLinkStore`, `projectCraftProvider`).

## Global Constraints

- `AppType.creative('Progetto creativo', 'Immagini, video, documenti e disegni fatti con le app ArtCraft.', [...])`, keywords exactly: `creativo`, `artcraft`, `logo`, `grafica`, `locandina`, `poster`, `volantino`, `identità visiva`, `brand`, `illustrazione`, `fotografia`, `foto`, `video`, `montaggio`, `presentazione`, `slide`, `impaginazione`, `disegno tecnico`, `cad`. Not `portfolio` (that is `site`).
- Recipes (id · label · apps, first is `recommended`):
  - `creative.brand` · «Identità visiva» · vectorcraft, photocraft, designcraft
  - `creative.video` · «Video» · filmcraft, soundcraft, effectcraft
  - `creative.photo` · «Fotografia» · lightcraft, photocraft
  - `creative.docs` · «Documenti e presentazioni» · wordcraft, deckcraft, pdfcraft, gridcraft
  - `creative.cad` · «Disegno tecnico» · cadcraft
  - `creative.custom` · «Scegli tu le app» · none preset
- Files written by every creative recipe: `README.md`, `brief.md` (the description, or `# Brief\n\nCosa deve venire fuori, per chi, entro quando.`), `assets/<appId>/.gitkeep` for each app, `exports/.gitkeep`, `.gitignore` (`*.tmp`, `.~lock*`), plus the usual `.brainiac/` files from the controller.
- Recipe fields: `kind: ProjectKind.generic`, `shape: RunShape.none`, `steps: []`, `requires: []`, `verified: true`, `run/build/test/verify: null`.
- `agentNotes` (exact): `Progetto creativo: i file sorgente stanno in assets/<app>/, i file finiti in exports/. Lavora con le app collegate (strumenti mcp__<app>__*), percorsi assoluti dentro il progetto.`
- `suggestions` (exact, in order): `Scrivi il brief con me`, `Apri le app del progetto`, `Prepara la prima bozza`.
- Craft apps in the wizard: chips of the 12 suite apps; not installed ones show «non installata» and stay selectable (the link is kept; the card later offers the install).
- Gates: `dart format lib test && flutter analyze && flutter test`; each new recipe through `dart run tool/recipe_smoke.dart --only <id>`.

## Review Focus

- Description «un logo e un sito per il mio bar» → `rankTypes` ranks both `creative` and `site`; the wizard must still show both offers, not hide `site`.
- `creative.custom` with no app chosen → project created, no `craft.json`, card shows its empty state.
- A non-creative recipe (e.g. `site.astro`) with VectorCraft ticked → its own files plus `.brainiac/craft.json`; no `assets/vectorcraft/` folder forced on it.
- `projects create` with `apps: "photocraft, nope"` → created with photocraft linked, output says `app sconosciuta ignorata: nope`.
- Folder name with spaces/accents → slug rules unchanged (`recipe_slug_test.dart` still green).

---

### Task 1: `AppType.creative` and its icon

**Files:**
- Modify: `lib/core/project_recipes/app_type.dart:8-102`
- Modify: `lib/features/dashboard/widgets/new_project/step_idea.dart:58-72` (icon `AppIcons.palette` or the Lucide palette glyph already in `AppIcons`; add it there if missing)
- Test: `test/core/project_recipes/catalogue_test.dart` (extend)

**Interfaces:**
- Produces: `AppType.creative`.

- [ ] **Step 1: Failing tests** — `matchAppType('un logo per il mio bar') == AppType.creative`; `matchAppType('un portfolio online') == AppType.site` (unchanged); the existing invariant «every listed type has a recipe» fails until Task 2 — mark the creative assertion in Task 2.
- [ ] **Step 2: Run** `flutter test test/core/project_recipes/catalogue_test.dart` — FAIL.
- [ ] **Step 3: Implement** the enum value with the keywords from Global Constraints.
- [ ] **Step 4: Run** — the keyword tests PASS (the recipe invariant passes after Task 2; commit both together if the invariant test blocks).
- [ ] **Step 5: Commit** together with Task 2.

### Task 2: `Recipe.craftApps` and the creative recipes

**Files:**
- Modify: `lib/core/project_recipes/recipe.dart` (field `final List<String> craftApps;` default `const []`, doc comment: ids of `craftSuite`, linked at creation)
- Create: `lib/core/project_recipes/creative_recipes.dart` (`List<Recipe> creativeRecipes` + private `_creativeFiles`)
- Modify: `lib/core/project_recipes/catalogue.dart:14` (spread `...creativeRecipes` before `other.blank`)
- Test: `test/core/project_recipes/creative_recipes_test.dart`

**Interfaces:**
- Consumes: `craftAppById` (`lib/features/craft_apps/craft_suite.dart`). If importing a feature from `core/` breaks the layering test, keep the ids as strings here and check them in the test only.
- Produces: `creativeRecipes`, `Recipe.craftApps`.

- [ ] **Step 1: Failing tests** — six ids exactly as in Global Constraints; every `craftApps` id resolves with `craftAppById`; `files(ctx)` of `creative.brand` contains `assets/vectorcraft/.gitkeep`, `assets/photocraft/.gitkeep`, `assets/designcraft/.gitkeep`, `exports/.gitkeep`, `brief.md`; `brief.md` equals the description when one is given; `recipesFor(AppType.creative).first.id == 'creative.brand'`; no creative recipe has `steps` or `requires`.
- [ ] **Step 2: Run** `flutter test test/core/project_recipes/` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; `dart run tool/recipe_smoke.dart --only creative.brand` (and each of the other five) prints success.
- [ ] **Step 5: Commit** `feat(projects): Progetto creativo type with ArtCraft recipes`.

### Task 3: Creation writes the link

**Files:**
- Modify: `lib/features/dashboard/providers/project_creation_controller.dart:26-50` (`final List<String> craftApps;` default `const []`) and the `.brainiac` writing block ~l.398–440
- Test: `test/features/dashboard/project_creation_controller_test.dart` (extend)

**Interfaces:**
- Consumes: P2 `ProjectCraftLinkStore().write(path, ProjectCraftLink(apps: ...))`.
- Produces: `CreationRequest.craftApps`.

- [ ] **Step 1: Failing tests** — request with `craftApps: ['photocraft']` on `other.blank` → `.brainiac/craft.json` has `["photocraft"]` and no `assets/photocraft/`; empty list → no `craft.json`; ids not in the suite dropped before writing.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** (write after the scaffold succeeded, never on a failed creation).
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(projects): new projects can start with Craft apps linked`.

### Task 4: Apps picker in the plan step

**Files:**
- Create: `lib/features/dashboard/widgets/new_project/craft_apps_picker.dart`
- Modify: `lib/features/dashboard/widgets/new_project/step_plan.dart` (~l.571 where the request is built; picker under the features list; preset = `recipe.craftApps`, reset when the recipe changes)
- Test: `test/features/dashboard/step_plan_test.dart` (extend)

**Interfaces:**
- Consumes: `craftSuiteProvider` (installed map), `craftSuite`.
- Produces: `class CraftAppsPicker extends ConsumerWidget { const CraftAppsPicker({required List<String> selected, required ValueChanged<List<String>> onChanged}); }`

Copy: section title «App ArtCraft» with the line «Collega le app che userai: la chat e l'agente le conosceranno.»; for creative recipes the title is «App del progetto».

- [ ] **Step 1: Failing widget tests** — `creative.video` preselects FilmCraft, SoundCraft, EffectCraft; unticking SoundCraft and creating sends `craftApps == ['filmcraft','effectcraft']`; a not-installed app shows «non installata» and is still selectable; changing recipe resets the preset.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/step_plan_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; `flutter test test/features/dashboard/new_project_wizard_test.dart` still PASS.
- [ ] **Step 5: Commit** `feat(wizard): choose ArtCraft apps for any new project`.

### Task 5: `projects create` takes `apps`

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart:270-308` (param `apps`: `create: app creative da collegare, id separati da virgola («vectorcraft, photocraft»).`)
- Modify: `lib/features/ai_assistant/services/tool_call_parser.dart` (read `apps` into a new `AgentToolCall.apps` string field)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart:242-280` (`createProject` passes `craftApps`; unknown ids reported)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`ProjectCreator` typedef gains `List<String> craftApps`)
- Test: `test/features/ai_assistant/projects_tool_test.dart` (extend)

**Interfaces:**
- Consumes: Task 3.
- Produces: `ProjectCreator` = `Future<ScaffoldResult> Function({required String name, required Recipe recipe, String? root, List<String> craftApps})`.

- [ ] **Step 1: Failing tests** — `projects create name=bar recipe=creative.brand` links the recipe's three apps; `apps="photocraft, nope"` links photocraft and the output contains `app sconosciuta ignorata: nope`; schema lists the six creative recipe ids among the recipe ids.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.** Without `apps`, a creative recipe links its own `craftApps`; with `apps`, the argument wins.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(agent): projects create links Craft apps`.

### Task 6: Live check and docs

**Files:**
- Modify: `.claude/CLAUDE.md` («Mappa», «Nuovo progetto» bullet: the creative type and `Recipe.craftApps`)

- [ ] **Step 1: Gates** green.
- [ ] **Step 2: Real app** — Ctrl+N, «un logo per il mio bar», pick «Identità visiva», create; the project page shows the «App creative» card with VectorCraft, PhotoCraft, DesignCraft; «Apri» on VectorCraft opens it. Screenshot through the ui-commands spool + `xwd`.
- [ ] **Step 3: Commit** `docs: creative projects in the map`.
