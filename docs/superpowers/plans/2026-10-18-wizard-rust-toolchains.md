# Wizard: Rust, installable toolchains, UX — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rust becomes a first-class stack in the «Nuovo progetto» wizard, a missing toolchain can be installed from the wizard through apt + polkit, and the wizard stops losing the user's edits and stops hiding why it is stuck.

**Architecture:** The recipe catalogue stays the single declaration of what a project needs (`requires`), how it is made (`steps`, `files`) and how it is checked (`verify`). `ToolSpec` gains the apt packages that provide each tool; the wizard turns «Manca X» into «Installa (apt)» through the existing `PackageService` (pkexec). Three Rust recipes and a Rust stack in `stack_detector` follow the existing Go/FastAPI patterns. Wizard fixes keep a `PlanDraft` in the wizard shell and the last `CreationRequest` in the creation state.

**Tech Stack:** Flutter/Dart, Riverpod, `dart:io` Process, Cargo/Rust 1.93 (apt), Axum 0.8 + Tokio 1, clap 4.

**Spec:** `docs/superpowers/specs/2026-10-18-wizard-rust-toolchains-design.md`

## Global Constraints

- Repo root: `/home/utente/BrainiacPlus/.claude/worktrees/agent-search-sources-improvement-e23a5c`, branch `feat/wizard-rust-toolchains`. Never write into another worktree.
- Locked: `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`, `android/app/`, `ios/`. No new dependency in `pubspec.yaml`.
- Nothing is installed without a click and the polkit dialog; no `curl | sh` anywhere in the app.
- Rust recipes: `requires: [ToolReq('cargo', min: '1.80')]`; pinned dependency versions in the written `Cargo.toml` (axum `0.8`, tokio `1` with features `macros`, `rt-multi-thread`, `net`; clap `4` with feature `derive`; tower `0.5` with feature `util` as dev-dependency for the API test); network steps marked `network: true`.
- Rust verify (recipes and detected stacks): `cargo fmt --check && cargo clippy --all-targets --quiet -- -D warnings && cargo test --quiet`.
- apt map: cargo → `cargo rustc rust-clippy rustfmt`; python3 → `python3`; cmake → `cmake ninja-build`; ninja → `ninja-build`; gcc → `build-essential`; git → `git`; curl → `curl`; unzip → `unzip`; java → `openjdk-21-jdk`; nasm → `nasm`; flutter, node, bun, uv, go, docker → none.
- UI strings Italian; follow the existing wizard widgets' style (`AppColors`, `HudTheme` where the file already uses it — `hud_palette_guard_test` forbids some colours).
- Gate before each commit: `dart format lib test`, `flutter analyze` zero issues, the task's tests. Full `flutter test` after Tasks 3, 6 and 9. Never pipe `flutter test` into tail/head. Never `pkill` shared processes.
- Commits semantic, English, what + why, single trailer `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`. No push.

## Review Focus

- **Polkit dialog cancelled or wrong password (pkexec exit 126/127)** → the stack row stays as it was, shows «Installazione annullata» (or the failure), and «Installa (apt)» can be pressed again. Test in Task 2.
- **Install succeeded but the tool is still not found** (PATH cache, package without the binary) → the probe cache is cleared and the row says «Installato, ma cargo non risulta ancora: Ricontrolla». Test in Task 2.
- **Offline during `cargo fetch`** → creation fails on that step with the tools' log, and «Cambia nome e riprova» / retry reopens the Plan with the user's draft intact. Tests in Tasks 3 and 5.
- **Crate names cargo refuses** (`test`, `core`, `std`, `self`, `crate`, names that are Rust keywords) → the Rust recipes pass a crate name that cargo accepts (prefix `app_` for reserved names) while the folder keeps the slug. Test in Task 3.
- **Wizard closed and reopened after a failure** → retry restores the last request's name, description, features, brief and options, not an empty «Altro» plan. Test in Task 5.

---

### Task 1: apt packages per tool, multi-package install

**Files:**
- Modify: `lib/core/services/toolchain_probe.dart` (`ToolSpec`, `ToolSpec.all`)
- Modify: `lib/core/platform/package_service.dart` (`installPackage` → add `installPackages`)
- Test: `test/core/services/toolchain_probe_test.dart` (create if absent), `test/core/platform/package_service_test.dart`

**Interfaces:**
- Produces: `ToolSpec.aptPackages` (`List<String>`, const default `[]`); `List<String>? aptPackagesFor(Iterable<String> missingToolIds)` (top-level in `toolchain_probe.dart`; null when any missing tool has no apt package; deduplicated, order kept); `Future<PackageActionResult> PackageService.installPackages(List<String> names)` (one `pkexec apt install -y n1 n2 …`, names validated against `^[a-z0-9][a-z0-9+.-]*$`, empty list → `ok: false`).

- [ ] **Step 1: Failing tests**
  - `aptPackagesFor(['cargo'])` == `['cargo', 'rustc', 'rust-clippy', 'rustfmt']`.
  - `aptPackagesFor(['cmake', 'ninja'])` == `['cmake', 'ninja-build']` (deduplicated).
  - `aptPackagesFor(['cargo', 'node'])` is null.
  - `ToolSpec.byId('cargo')!.installHint` == `'sudo apt install cargo rustc rust-clippy rustfmt'`; no `ToolSpec` hint contains `| sh`.
  - `installPackages(['cargo', 'rustc'])` runs argv `['pkexec', 'apt', 'install', '-y', 'cargo', 'rustc']` once (use the existing fake runner of `package_service_test.dart`); a name `'cargo; rm'` or `'-y'` → `ok: false`, nothing run; exit 126 → the existing «annullato» result.
- [ ] **Step 2: Run, see them fail** — `flutter test test/core/services/toolchain_probe_test.dart test/core/platform/package_service_test.dart`.
- [ ] **Step 3: Implement** the field, the map from Global Constraints, `aptPackagesFor`, `installPackages` (reuse `_privileged`; keep `installPackage` as is, delegating is fine).
- [ ] **Step 4: Run, see them pass.**
- [ ] **Step 5: Commit** `feat(projects): each tool names the apt packages that provide it`.

### Task 2: «Installa (apt)» in the wizard; packages named to the agent

**Files:**
- Modify: `lib/features/dashboard/widgets/new_project/step_plan.dart` (stack row for missing tools ~908-945)
- Modify: `lib/features/ai_assistant/services/projects_tool.dart` (missing-tool output)
- Test: `test/features/dashboard/step_plan_test.dart`, `test/features/ai_assistant/projects_tool_test.dart`

**Interfaces:**
- Consumes: `aptPackagesFor`, `PackageService.installPackages` (Task 1); the existing toolchain probe provider and its «Ricontrolla» cache clear.
- Produces: a provider seam `packageInstallerProvider` (`Provider<Future<PackageActionResult> Function(List<String>)>`, default `PackageService().installPackages`) so widget tests inject a fake.

- [ ] **Step 1: Failing widget tests** (fake probe reports `cargo` missing on a Rust recipe — use any recipe requiring a tool with apt packages if Task 3 is not in yet, e.g. `native.cmake`):
  - the row shows `Key('np.install-apt')` «Installa (apt)»; tapping opens a dialog listing the packages; «Installa» calls the fake installer with exactly those packages;
  - while installing: spinner, the button disabled;
  - fake returns ok and the next probe reports the tool → the row is selectable, no «Manca»;
  - fake returns ok but the probe still misses it → «Installato, ma <tool> non risulta ancora: Ricontrolla»;
  - fake returns cancelled (126) → «Installazione annullata», button enabled again;
  - a tool with no apt packages (node) → no install button, the copy-command hint as today.
- [ ] **Step 2: Failing tool test:** `projects create` with a missing `cargo` → output contains `apt: cargo rustc rust-clippy rustfmt` and suggests the `package` tool; with missing `node` → unchanged text.
- [ ] **Step 3: Run, see them fail.**
- [ ] **Step 4: Implement.** After a successful install clear the probe cache and re-probe; never install without the dialog's «Installa».
- [ ] **Step 5: Run the tests above + `new_project_wizard_test.dart`, see them pass.**
- [ ] **Step 6: Commit** `feat(projects): install a missing toolchain from the wizard through apt and polkit`.

### Task 3: Rust recipes `api.axum`, `cli.rust`, `library.rust`

**Files:**
- Modify: `lib/core/project_recipes/catalogue.dart` (three `Recipe`s + their file builders, in the api / cli / library groups)
- Possibly modify: `lib/core/project_recipes/recipe.dart` (only if a helper for the crate name belongs there)
- Test: `test/core/project_recipes/catalogue_test.dart`, `test/core/project_recipes/rust_recipes_test.dart` (new)

**Interfaces:**
- Consumes: `Recipe`, `RecipeStep`, `ToolReq`, `RecipeContext` (`slug`, `name`, `port`, …), `planRecipe`.
- Produces: recipes with ids exactly `api.axum` (type api, shape server, `needsPort: true`, `openPath: '/health'`, run `cargo run --quiet` with the port from env `PORT` bound to `127.0.0.1`), `cli.rust` (type cli, oneShot), `library.rust` (type library, oneShot); `String rustCrateName(String slug)` (top-level in `catalogue.dart` or `recipe.dart`): slug unless it is reserved (`test`, `core`, `std`, `alloc`, `proc_macro`, or a Rust keyword such as `self`, `crate`, `super`, `async`, `fn`, `type`, `struct`, `mod`, `match`, `loop`) → `app_<slug>`.

- [ ] **Step 1: Failing tests** (`rust_recipes_test.dart`):
  - each recipe: `requires` == `[ToolReq('cargo', min: '1.80')]`, verify == the Global Constraints verify, `kind == ProjectKind.rust`, not hidden, `agentNotes` non-empty, ≥2 Italian suggestions;
  - `planRecipe(api.axum, ctx(slug: 'notes', port: 5123))` writes `Cargo.toml` with `name = "notes"`, `axum = "0.8"`, `tokio` with the three features, dev-dependency `tower` with `util`; `src/main.rs` reads `PORT` and binds `127.0.0.1`; a `/health` route; a test module using `tower::ServiceExt::oneshot`;
  - `cli.rust` writes clap `4` with `derive`, logic in `src/lib.rs` with `#[cfg(test)]` tests;
  - `library.rust` creates a lib crate (`cargo new --lib` step or written `src/lib.rs`) with a unit test and a doc-test;
  - `rustCrateName('test') == 'app_test'`, `rustCrateName('self') == 'app_self'`, `rustCrateName('notes') == 'notes'`, and the Cargo.toml `name` uses it while the folder uses the slug;
  - every step's argv[0] is in `stepBinaries`; the `cargo fetch` step has `network: true`.
  - `catalogue_test.dart` invariants still hold (ids unique, every type has a recommended recipe — `api.fastapi`, `cli.python`, `library.dart` stay recommended).
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement** following `api.go` (catalogue.dart ~182) for structure; `agentNotes` in English like the others (dependencies via `cargo add`, no `unwrap()` outside tests, clippy clean, the server is started by the app on 127.0.0.1 — never run it, the verify line is the check).
- [ ] **Step 4: Run, see them pass.**
- [ ] **Step 5: Live smoke** (needs crates.io): `dart run tool/recipe_smoke.dart --only api.axum`, then `--only cli.rust`, `--only library.rust` → each ends with verify OK. If offline, record it in the report and keep the commit.
- [ ] **Step 6: Full gate** `dart format lib test && flutter analyze && flutter test`.
- [ ] **Step 7: Commit** `feat(projects): Rust in the wizard — Axum API, clap CLI and a library`.

### Task 4: Rust in adopted projects

**Files:**
- Modify: `lib/core/services/stack_detector.dart`
- Modify: `lib/core/services/project_kind.dart` (Rust verify)
- Test: `test/core/services/stack_detector_test.dart`, `test/core/services/project_kind_test.dart`

**Interfaces:**
- Produces: `detectStack` returns for a folder with `Cargo.toml`: id `rust.axum` when `[dependencies]` has `axum` (shape server, needsPort, openPath `/health`), `rust.actix` when it has `actix-web` (server), `rust.lib` when `src/lib.rs` exists and no `src/main.rs`, else `rust.bin`; `kind == ProjectKind.rust`; verify = the Global Constraints verify; notes mention cargo add, clippy, fmt. `verifyDescriptionForKind(ProjectKind.rust)` / the kind's verify command become the Global Constraints verify when `cargo clippy --version` and `cargo fmt --version` both succeed in the tool env, else `cargo test`.

- [ ] **Step 1: Failing tests** for the four detections (temp dirs with minimal `Cargo.toml` files), the `Cargo.toml` that still blocks `web.static`, and the two verify variants (inject the tool probe the way existing kind tests do).
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run, see them pass** (+ `test/features/ai_assistant/project_context_injection_test.dart`, which renders the stack block).
- [ ] **Step 5: Commit** `feat(projects): adopted Rust projects get their stack, notes and a real check`.

### Task 5: The Plan never loses the user's edits

**Files:**
- Create: `lib/features/dashboard/widgets/new_project/plan_draft.dart`
- Modify: `step_plan.dart`, `new_project_wizard.dart`, `lib/features/dashboard/providers/project_creation_controller.dart` (`CreationState.request`)
- Test: `test/features/dashboard/new_project_wizard_test.dart`, `step_plan_test.dart`, `project_creation_controller_test.dart`

**Interfaces:**
- Produces: `class PlanDraft { final AppType type; final String recipeId; final String name; final String root; final String description; final List<String> features; final String brief; final bool? build; final bool postgres; }` with `factory PlanDraft.fromRequest(CreationRequest r, {required AppType type, String brief = ''})`; `StepPlan` gains `PlanDraft? draft` and `ValueChanged<PlanDraft>? onDraftChanged`; `CreationState.request` (`CreationRequest?`, set by `start`, kept by `reset`).

- [ ] **Step 1: Failing tests:**
  - Plan → edit name/description/a feature/brief → «Indietro» → Idea → «Continua» → the edits are there;
  - creation fails → «Cambia nome e riprova» → Plan shows the same description/features/brief, the name field focused;
  - wizard closed after a failure and reopened → retry restores the last request (type and recipe included), not type «Altro»;
  - a new Idea (different intent and «Proponi un piano») replaces the draft.
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement** (the wizard shell owns `_draft`; `StepPlan` initialises from `draft` when present, else from `idea`).
- [ ] **Step 4: Run, see them pass.**
- [ ] **Step 5: Commit** `fix(projects): the wizard's plan keeps the user's edits across back, retry and reopen`.

### Task 6: Say why «Crea progetto» is off; never auto-pick an unusable stack; visible probe state

**Files:**
- Modify: `step_plan.dart`
- Test: `step_plan_test.dart`

**Interfaces:**
- Produces: `String? createBlockedReason(...)` (pure, top-level in `step_plan.dart` or a small `plan_checks.dart`) returning the first failing condition in this order with these texts: plan not built → «Sto preparando il piano…»; tools missing → «Manca <tool>: installalo o scegli un altro stack»; root missing → «La cartella <root> non esiste»; name check pending → «Controllo il nome…»; folder exists → «Esiste già una cartella <name>»; port needed and none → «Serve una porta libera»; else null.

- [ ] **Step 1: Failing tests:** each reason in order (pure function), shown under the disabled button (`Key('np.create-blocked')`); changing type with the recommended recipe's tools missing and another recipe available → the available one is selected; with none available → the recommended one is selected and «Installa (apt)» (or the hint) is shown; while the probe runs the rows show `Key('np.stack-probing')` spinners and are not tappable; a probe error shows «Non riesco a controllare gli strumenti» with «Ricontrolla».
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run, see them pass; full gate** `dart format lib test && flutter analyze && flutter test`.
- [ ] **Step 5: Commit** `fix(projects): the wizard says why it cannot create yet and never picks a stack it cannot build`.

### Task 7: Creation clock, «Creala» errors, kind mismatch stage

**Files:**
- Modify: `project_creation_controller.dart` (`CreationState.startedAt`, kind stage), `step_creation.dart`, `step_plan.dart` («Creala»)
- Test: `step_creation_test.dart`, `project_creation_controller_test.dart`, `step_plan_test.dart`

**Interfaces:**
- Produces: `CreationState.startedAt` (`DateTime?`, set at `start`); a stage labelled «Tipo di progetto» for the kind check, its failure message using the kind's readable label (`ProjectKind.rust` → «Rust»; add a `displayName` getter on `ProjectKind` if none exists: Flutter, Dart, Node, Python, Go, Rust, Java, C/C++, Assembly).

- [ ] **Step 1: Failing tests:** reopening the creation step 30 s after start shows ≥ 0:30 (inject a clock); a kind mismatch fails the «Tipo di progetto» stage, not «.brainiac», with «Mi aspettavo un progetto Rust, ho trovato …»; «Creala» on a root that cannot be created (permission denied — inject a creator that throws `FileSystemException`) shows «Non riesco a creare <root>: <reason>» and no exception escapes.
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run, see them pass.**
- [ ] **Step 5: Commit** `fix(projects): creation clock survives reopening; folder and kind errors are named`.

### Task 8: Gallery filter, «Altra cartella…», honest tags

**Files:**
- Modify: `step_idea.dart` (gallery), `step_plan.dart` (roots, summary tags), `lib/core/project_recipes/recipe.dart` (`telemetryOff`), `catalogue.dart` (set it where a recipe really disables telemetry)
- Test: `new_project_wizard_test.dart`, `step_plan_test.dart`, `catalogue_test.dart`

**Interfaces:**
- Produces: `Recipe.telemetryOff` (`bool`, default false); `List<AppType> rankTypes(String intent)` (pure: types ordered by `matchAppType` score, ties in catalogue order); a root picker seam `rootPickerProvider` (`Provider<Future<String?> Function()>`, default `FilePicker.platform.getDirectoryPath`).

- [ ] **Step 1: Failing tests:** typing «api in rust» dims every card except the matching types (opacity < 1 on the others, all still tappable); empty text → no dimming; «Altra cartella…» with the fake picker returning `/tmp/x` adds and selects that root, remembered as the last root (the existing «ultima» mechanism); cancelling the picker changes nothing; the «Telemetria spenta» tag appears only for recipes with `telemetryOff`; grep the catalogue for the env/flags that disable telemetry (e.g. `NEXT_TELEMETRY_DISABLED`, `ASTRO_TELEMETRY_DISABLED`, `--disable-telemetry`) and set `telemetryOff` exactly on those recipes, with a catalogue test listing them.
- [ ] **Step 2: Run, see them fail.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run, see them pass.**
- [ ] **Step 5: Commit** `feat(projects): gallery follows what you type, any folder can be the root, tags tell the truth`.

### Task 9: `.brainiac/description.md` at creation; spec outcome and map

**Files:**
- Modify: `project_creation_controller.dart` (the .brainiac stage)
- Modify: `docs/superpowers/specs/2026-10-18-wizard-rust-toolchains-design.md` («Esito»), `.claude/CLAUDE.md` («Mappa» line on recipes: Rust recipes + apt toolchain install)
- Test: `project_creation_controller_test.dart`

**Interfaces:**
- Consumes: `ProjectDescriptionService.save(projectPath, content) → bool` (`lib/features/ai_assistant/services/project_description_service.dart`).

- [ ] **Step 1: Failing test:** a creation with description «Gestionale per palestre» writes `.brainiac/description.md` with that text; an empty description writes no file.
- [ ] **Step 2: Run, see it fail. Step 3: Implement. Step 4: Run, see it pass.**
- [ ] **Step 5: Docs:** «Esito (data)» in the spec — what shipped, the live smoke results of the three Rust recipes (times, verify), what was not verified; one line in `.claude/CLAUDE.md` «Mappa» for the recipes: Rust (`api.axum`, `cli.rust`, `library.rust`) and «Installa (apt)» from `ToolSpec.aptPackages`.
- [ ] **Step 6: Full gate** `dart format lib test && flutter analyze && flutter test`.
- [ ] **Step 7: Commit** `feat(projects): a new project's description becomes .brainiac/description.md` and `docs: wizard, Rust and toolchains — outcome and map`.
