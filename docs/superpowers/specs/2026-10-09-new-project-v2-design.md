<!-- Data: 2026-10-09 · Prodotto da un workflow: 3 lettori del codice + 1 ricerca esterna → 3 architetti indipendenti (recipe-first, agent-first, journey-first) → 2 giudici → sintesi. Approvato dall'utente («continua con lo sviluppo», 2026-10-09). -->

# Nuovo progetto v2: the merged design

## 1. Summary
- **Base design.** This builds on the journey-first design. From recipe-first it takes the parity-tested migration, killing the whole process group on cancel, and the stopgap verify fixes. From agent-first it takes the `alwaysForbidden` manifest, the `requiredQa` gate and the pin chips.
- **Two layers.** `ProjectKind` stays as it is: it detects the toolchain and is the fallback for every existing folder. A new compiled catalogue, **`AppType × Recipe`**, records what a project is and how it is created, run, previewed and verified. Each new project gets a snapshot of this in `.brainiac/project.json`.
- **Deterministic scaffold.** Scaffolding always runs argv lists from the catalogue: no shell, and the LLM never writes commands. The local model only picks `{type, recipe, name, description, features}` from the recipes **available on this machine**. Picking a tile in the gallery needs no model at all.
- **The wizard** has three named steps (**Idea · Piano · Creazione**) in a HUD dialog. A Riverpod controller owns the creation, so closing the dialog never loses a project. The agent brief the user reads is exactly the one that gets queued.
- **Catalogue and plan.** 15 app types and about 20 recipes are selectable with today's tools. Rust, Tauri, Java and asm are shown greyed out with a copyable install command, and are never installed automatically. The plan has 4 stopgap fixes first, then foundations, the wizard, and recipe families.

## 2. Architecture
**Concepts and where they live**
| Concept | Role | File |
|---|---|---|
| `ProjectKind` (unchanged) | Detects the toolchain from markers; `commandsForKind` is the fallback | `lib/core/services/project_kind.dart` |
| `AppType` | What the project is: Italian label, `AppIcons` icon, blurb, keywords for local matching, default recipe | `lib/core/project_recipes/app_type.dart` |
| `Recipe`, `planRecipe()` | One deterministic way to build one type with one stack; a pure dry-run | `lib/core/project_recipes/{recipe,catalogue,plan_recipe}.dart` |
| `ToolSpec` / `ToolReq` | Binaries, version check, install hint | `lib/core/project_recipes/tool_spec.dart` |
| `toolEnv()`, `ToolchainProbe` | GUI-safe PATH; tool inventory | `lib/core/services/{tool_env,toolchain_probe}.dart` |
| `ScaffoldRunner`, `PortAllocator` | argv execution; loopback ports | `lib/core/services/{scaffold_runner,port_allocator}.dart` |
| `ProjectManifest`, `resolveCommands()` | Per-project snapshot | `.brainiac/project.json`, `lib/core/services/project_manifest.dart` |
| `ProjectCreationController` | Owns the creation job (keepAlive) | `lib/features/dashboard/providers/project_creation_controller.dart` |

```dart
enum AppType { mobile, desktop, web, fullstack, site, api, cli, game, bot, extension, data, script, library, native, other }
enum RunShape { server, window, device, oneShot, none }
class ToolReq { final String tool; final String? min; }                 // ToolReq('node', min: '22.12')
class Step { final List<String> argv; final StepCwd cwd /*root|dir*/; final Duration timeout; final bool network; }
class Recipe {
  final String id; final AppType type; final ProjectKind kind;  // kind must equal detectProjectKind() after create
  final String label, blurb; final bool recommended, experimental, verified, hidden; // hidden = legacy.*
  final List<ToolReq> requires; final String? installHint;
  final List<Step> steps; final Map<String, String> files;      // {slug} {name} {port} {description|json|toml}
  final RecipeOptions options;                                  // v1: Flutter platforms only
  final RunShape shape; final bool needsPort; final String? openPath; final List<String> targets;
  final String? run, build, test, verify, clean;                // templates with {port}
  final String agentNotes; final List<String> suggestions; }
```
```json
{"schema":1,"type":"api","recipe":"api.fastapi","kind":"python","shape":"server","port":5101,"targets":[],
 "run":"uv run fastapi dev main.py --host 127.0.0.1 --port 5101","test":"uv run pytest",
 "verify":"uv run ruff check && uv run pytest","clean":null,"open":"http://127.0.0.1:5101/docs","onboarded":false}
```

**How each part uses it**
- **Scaffold.** The controller runs these stages in order:
  1. Preflight: probe, slug, root, collision, port.
  2. `planRecipe()`, the same dry-run shown in Piano.
  3. `ScaffoldRunner` runs the steps and writes the files.
  4. `git init -q` plus a first commit (a failure does not block).
  5. Writes `rules.md`, `plan.md` (features as a checklist via `ProjectPlanService`) and `project.json`.
  6. Kind check, then verify, then the agent.
  - A red verify still counts as "created, with a warning".
- **Run, build, test, clean.** `resolveCommands(path)` reads the manifest first and falls back to `commandsForKind`. `ProjectRunner.commandFor` and the detail buttons use it. «Pulisci» only appears when `clean` is set. Today it runs `flutter clean` on every kind.
- **Verify.** `_verifyPolyglot` and the stale verify line at `agentic_runner.dart:246` ("flutter analyze + flutter test" for every kind) both read `resolveCommands`. The Flutter/Dart verify path does not change.
- **Preview by `RunShape`:**
  - **server:** start `run`, poll the port for up to 60 s, show «In ascolto su http://127.0.0.1:P», then «Apri nel browser» (`url_launcher`, already a dependency).
  - **window:** launch the app.
  - **device:** the existing `RunTarget` and emulator pane.
  - **oneShot:** run in the console.
  - **none:** hidden.
- **Devices.** `RunTarget`, fast launch and the emulator pane stay as they are. «Emulatore Android» only appears when `targets ∋ android`, or for a legacy Flutter project that has `android/`.
- **Agent:**
  - `ProjectArchitect.propose()` makes one call through `chat()` with a `CancelToken`. `generateCode` has no cancelToken parameter today; `chat()` does.
  - `composeBuildBrief(features, recipe.agentNotes, description)` is deterministic, so changing the stack rebuilds the brief with no new LLM call.
  - The build task gets `requiredQa` set to the manifest's verify commands. `ExecutionPolicy.requiredQa` and `checkDeliveryAgainst` already exist; `BackgroundTask` needs a new field to carry them.
  - The chat tool `projects create` gains `recipe=` and `root=`.
- **Derived from the catalogue** (replaces about 15 scattered lists): `kindFromWord`, the `agent_tool_schemas` text, the executor's error list, the gallery, and the hints. The scanner always lists a folder that has a manifest and reads its description from it. The panel shows the type icon next to the kind badge.

**Adding things**
- **A new stack:** one `Recipe`, plus one `ToolSpec` if the tool is new. The invariant test must pass, then `dart run tool/recipe_smoke.dart --only <id>` must go green; that sets `verified:true`. Until then the recipe shows the «Sperimentale» badge.
- **A new type:** one `AppType` value plus at least one recipe. The invariant test fails if a type has no default recipe.

**Missing toolchains**
- `ToolchainProbe` looks binaries up on PATH in Dart, without starting a process, using `toolEnv()`. `toolEnv()` covers:
  - the Flutter bin (moved out of `project_runner.dart:115`);
  - `~/.local/bin` (uv, bun, flutter);
  - `~/go/bin`;
  - `~/.bun/bin`;
  - the **nvm default bin**. Node is in `~/.nvm/versions/node/v24.15.0/bin`, so a launch from the GUI would miss it today.
- `--version` runs only when a `min` version is required, with a 3 s timeout. Each tool comes out `ok`, `missing` or `tooOld(found, need)`. Results are cached per session, with «Ricontrolla».
- A recipe whose tools are missing is greyed out: «Serve rustup (≈1 GB, senza sudo)», with «Copia comando». Nothing is ever installed.
- The JBR at `/snap/android-studio/current/jbr` only sets `JAVA_HOME` when running existing Gradle-wrapper projects. There are no Java recipes in v1.

**Security**
- **The LLM never writes argv or paths.** Placeholders are filled only by the runner, and each one fills a whole argv element.
- **Execution:**
  - Commands start as `Process.start('setsid', argv, runInShell:false)` with stdin closed. The pid should equal the process-group id; a real test has to prove this.
  - Cancel sends `kill -TERM -<pgid>`, then SIGKILL after 5 s. Timeouts are 5 min per step and 10 min for `flutter create` and installs.
- **Validation:**
  - `argv[0]` must map through a binary→tool table (`npm/npx→node`, `bunx→bun`, `dart→flutter`, `uv`, `go`, `cmake`, `git`) to a tool the recipe declares in `requires`.
  - Slugs must match `^[a-z][a-z0-9_]{0,63}$`.
  - File keys must be relative with no `..`; an invariant test checks this.
  - Each rendered step also goes through `CommandGuard` as defence in depth.
- **Environment, always set:** `DO_NOT_TRACK=1 NEXT_TELEMETRY_DISABLED=1 ASTRO_TELEMETRY_DISABLED=1 BUN_AGENT_RULE_DISABLED=1 GOTOOLCHAIN=local npm_config_fund=false`. Recipes also carry the opt-out flags `--no-agent-feedback`, `--no-ai` and `--no-git`/`--vcs none`; the wizard runs git itself.
- **Run time:**
  - `ProjectRunner` runs commands with "no CommandGuard in between" (its own comment, at `project_runner.dart:37`), so `resolveCommands` checks every manifest command with `CommandGuard`. A blocked command leaves its button disabled, with the reason shown.
  - `open` must be `http://127.0.0.1|localhost:<port>`.
  - `.brainiac/project.json` is added to `ExecutionPolicy.alwaysForbidden`, which already contains `.env`.
- **Network and ports:**
  - Only steps flagged `network` go online, and they are marked in Riepilogo.
  - Servers bind 127.0.0.1. Ports come from 5100–5199, skipping 5173, ports listed in other manifests and anything that fails a bind probe. That range avoids 8000, 8080, 8081, 8017, 11434, 9464, 4318, 3077, 5554 and 5555.
- **Never automatic:** secrets go only in `.env.example`. Nothing is deleted without a click («Sposta nel cestino» runs `gio trash`), and nothing is installed.

## 3. App type catalog for v1
| Type (UI label) | Default ★ / alternatives | Scaffold (argv, short) | Status here |
|---|---|---|---|
| App mobile | flutter ★ | `flutter create --org com.brainiac --project-name {slug} --platforms=android,linux --empty {dir}` | ✓ flutter 3.44 |
| App desktop | flutter ★ · tauri | same, with `--platforms=linux` | ✓ · Tauri ✕ (rustup + webkit2gtk-4.1) |
| Web app (SPA) | vite-react-ts ★ · vite-svelte-ts | `npm create vite@9.2.1 {dir} -- --template react-ts --no-interactive`; `npm install` | ✓ node 24.15 |
| Full-stack | next ★ | `npx create-next-app@<pin> {dir} --yes --ts --tailwind --eslint --app --use-npm --disable-git --no-agent-feedback` | ✓ (experimental until smoke-tested) |
| Sito / landing | astro ★ · static | `npm create astro@<pin> {dir} -- --template minimal --yes --install --no-git --no-ai --skip-houston` / hand-written files | ✓ (astro experimental) |
| API / backend | fastapi-uv ★ · go-stdlib · spring | `uv init --app --vcs none {dir}`; `uv add fastapi[standard]`; `uv add --dev pytest httpx ruff`; `main.py` with `/health` + test | ✓ uv 0.11, go 1.23.5 · Spring ✕ (Gradle) |
| CLI | go ★ · python-uv · dart · rust | `go mod init {slug}` + `main.go` (flag) + test / `uv init --package --vcs none {dir}` + typer / `dart create -t cli {dir}` | ✓ · Rust ✕ (rustup) |
| Gioco 2D | flutter-flame ★ | `flutter create … --platforms=linux,android,web`; `flutter pub add flame` | ✓ |
| Bot | telegram-grammy (bun) ★ | `bun init -y`; `bun add grammy`; `bot.ts`, `bot.test.ts`, `.env.example`, `.gitignore` | ✓ bun 1.3 |
| Estensione browser | wxt-react | `npx wxt@0.21.4 init {dir} -t react --pm npm`; `npm install` | ✓ (experimental) |
| Dati / notebook | marimo-uv ★ | `uv init --app --vcs none {dir}`; `uv add marimo polars`; `uv add --dev pytest` | ✓ |
| Script | uv-script ★ | `uv init --script job.py --python 3.13` (cwd = dir) | ✓ |
| Libreria | dart-package ★ · python-uv-lib | `dart create -t package {dir}` / `uv init --lib --vcs none {dir}` | ✓ |
| Nativo C/C++ | cmake ★ · asm | template `CMakeLists.txt` (with `enable_testing`) + `main.cpp` + `test.cpp`; verify with `-G Ninja` + ctest | ✓ cmake 4.2, ninja · asm ✕ (`sudo apt install nasm`) |
| Altro | blank | `README.md` | ✓ |

Hidden `legacy.*` recipes cover today's 11 kinds:
- They exist for the parity test and for the chat tool's `toolchain=`.
- `legacy.node` and `legacy.python` are fixed so they pass their own verify.
- `legacy.rust`, `legacy.java` and `legacy.asm` are refused, with the install hint.

Every verified recipe passes its own verify on a fresh scaffold. `<pin>` means the version is fixed with `npm view` in that recipe's PR.

## 4. Wizard UX
**Container**
- A centred `Dialog`, at most 920×700, built from `HudPanel` and `GlassCard`. There is **no `GlassmorphismDecoration`** class; the real widget is `GlassCard` in `lib/core/theme/glassmorphism.dart`.
- Colours come only from `HudTheme` tokens. The new files join the explicit list in `hud_palette_guard_test.dart` **in the same PR that creates them**.
- The header uses the monospace eyebrow and title of the onboarding `WizardStepScaffold`: «1 Idea · 2 Piano · 3 Creazione», with a progress bar.
- The footer is sticky. A disabled primary button shows its reason next to it («Manca un nome»).
- Text is at least 13 px and secondary text at least white70.
- Width breakpoints:
  - **Below 600 px**, including the 480 px detached window: a full-screen route, header «Passo 2 di 3 · Piano», a 2-column gallery and Piano in one column.
  - **From 720 px**, Piano has two columns.
  - **From 900 px**, the gallery has 4 columns.

**1 · Idea: «Cosa costruiamo?»**
- The field has autofocus. Hint: «Raccontalo in una frase: "un bot Telegram che mi ricorda le bollette"».
- Below it, «Oppure scegli un tipo»: 15 cards, each with an icon, the label, a blurb, the default stack badge and «Consigliato».
- While the user types, a **local** keyword match outlines the best card in coral: «Sembra: Bot».
- Clicking a card adds a pin chip «Tipo: Bot ×». It never overwrites the text.
- Primary button:
  - With text: «Proponi un piano» (Ctrl+Enter). Any pinned type is sent as a constraint.
  - With a card only: «Continua», which goes straight to Piano with **no LLM**.
  - Secondary link «Salta l'assistente».
- A chip offers «Come l'ultima volta: API · FastAPI in ~/sviluppo» (stored in SharedPreferences).
- **Loading** is inline, and the gallery stays usable: «Penso al piano con qwen3.8-27b (llama.cpp)… 0:12» with «Annulla». While the queue is running: «L'agente in background sta usando il modello: aspetto il mio turno».
- **Errors** name the real preset:
  - No answer: «L'assistente locale non ha risposto (llama.cpp · 127.0.0.1:8081). Scegli un tipo qui sotto: il piano lo compili tu.»
  - Unreadable answer: «Ho ricevuto una risposta che non so leggere. Riprova, o scegli un tipo.»
  - A recipe id outside the available list falls back to the type's default: «Ho scelto io lo stack consigliato».

**2 · Piano.** The left column holds the form, the right column the Riepilogo.
- **Stack:** radio rows, each with the label, the blurb, the badges «Consigliato», «Sperimentale» and «Scarica da npm», and tool chips (`node 24.15 ✓`). Missing stacks are greyed out, with «Copia comando» and «Ricontrolla».
- **Nome:** a live check with a 200 ms debounce.
  - The path is always visible: «Cartella: ~/sviluppo/bollette_bot».
  - Name collision: «Esiste già» with «Usa bollette_bot_2».
  - No usable slug: «Serve almeno una lettera».
  - Enter triggers «Crea».
- **Dove:** chips with `~` paths and a tooltip showing the absolute path. A missing folder shows «Questa cartella non c'è» with «Creala».
- **Descrizione:** one field, prefilled from the intent. A dirty flag per field stops the AI overwriting anything the user edited.
- **Opzioni:** Flutter platforms as chips, and the port with «5101 · libera».
- **Cosa farà:** up to 6 features. On the gallery path this starts collapsed as «+ Aggiungi funzioni (facoltativo)».
- **Costruzione:**
  - Switch «Fai costruire queste funzioni all'agente».
  - While it is on, «Istruzioni per l'agente» is always visible and editable: it is exactly what gets queued.
  - If the user edited the brief and then changes the stack, the wizard asks «Ricompongo le istruzioni?».
  - Note: «Parte dopo la creazione, in coda: una cosa alla volta sulla GPU.»
- **Riepilogo:**
  - «Eseguirò»: the argv in monospace, a 🌐 icon on network steps, «Copia comandi».
  - «Scriverò»: the files.
  - Chips: «Telemetria spenta», «Porta 5101 · solo 127.0.0.1», «Git».
- **Footer:** «Indietro» · «Crea progetto» (Ctrl+Enter).

**3 · Creazione**
- **Stages,** each with an icon (○ / spinner / ✓ / ✕ / skipped) and a duration: «Controllo l'ambiente», «Preparo la cartella», «Genero con create-vite», «Installo le dipendenze», «Git e primo commit», «Scrivo .brainiac», «Verifico (npm run build)», «Agente in coda».
- **Log:** the last 6 lines, with «Log completo» to expand, and an elapsed-time counter.
- **«Interrompi»:** kills the process group, then asks «La cartella parziale è in ~/sviluppo/x» with «Sposta nel cestino» / «Tienila».
- **Failure:** a card at the top: «Mi sono fermato a: Installo le dipendenze (exit 1)», the last 20 log lines, and the actions «Sposta nel cestino e riprova», «Cambia nome e riprova», «Apri comunque», «Copia log». Offline: «Serve la rete per scaricare da npm».
- **Closing the dialog** is allowed and shows «Chiudi, continuo in background». Projects shows a ghost row «bollette_bot · creazione 3/7», and a toast appears at the end: «bollette_bot è pronto · Apri».
- **Red verify:** «Creato, ma la verifica iniziale non passa».

**After creation**
- The project opens through `openProjectDetail`, description included, after 800 ms (instantly with reduced motion).
- A `FirstStepsCard` sits at the top. Dismissing it sets `onboarded:true`. It shows:
  - ✓ «Creato con FastAPI · 18 s»
  - ✓ or ⚠ Verifica
  - ▶ «Avvialo», which depends on the shape
  - for bots, «Metti BOT_TOKEN in .env» until the token is set
  - the agent line from the **real task status**: «In coda» or «Non partito: <motivo>»
  - «L'agente costruisce: 2/6» (from `plan.md`), with «Segui» opening `/agent-runs`
  - «Apri la chat del progetto», with the recipe's suggestions

**Keyboard and ways in**
- **Ctrl+N** opens the wizard (it is free in `dashboard_shortcuts.dart`; also added to the Ctrl+/ help). The «+» shows in the collapsed header, the detached Projects window and the empty state.
- Ctrl+Enter is the primary action; Alt+← goes back.
- Esc goes back a step, or closes the wizard on step 1. **It never cancels a running creation.**
- The gallery is a `FocusTraversalGroup` (arrows, Enter or Space) and a `Semantics` radio group. Focus moves to the step title on every step change.
- The chat tool in attended mode posts a confirmation card that opens Piano already filled in. Unattended runs are still refused.
- Marionette keys: `np.idea.field`, `np.type.<type>`, `np.stack.<id>`, `np.plan.name`, `np.create`, `np.stage.<n>`, `np.firststeps.run`.

## 5. Delivery plan
**Gates:**
- Every PR: `dart format lib test && flutter analyze && flutter test`.
- PRs marked ★ also get a live check:
  1. Close any running release instance (the GApplication is unique).
  2. Start `flutter run -d linux` in debug.
  3. In Marionette: `connect`, tap the `np.*` keys, `take_screenshots`, and `set_device_config` at 1400×900 and 400×800.

**A. Stopgap on today's sheet**
1. **`fix(wizard): creation survives closing`.**
   - Changes: `isDismissible`/`enableDrag` false, the X disabled and a `PopScope` while creating.
   - Test: tap the barrier during a pending create; the project is still listed and opened. ★
2. **`fix(wizard): honest queue message, visible brief`.**
   - Changes: read the task back by the id `enqueue` returns, and show `buildBrief` read-only above the checkbox.
   - Tests: a guard-blocked enqueue, and the brief rendered. ★
3. **`fix(scaffold): fresh node/python pass their own verify`.**
   - Changes: Node gets `"test":"node --test"` plus `test/smoke.test.js`; Python gets `tests/test_smoke.py`.
   - Tests: on disk, running verify; skipped if the tool is missing.
4. **`fix(projects): honest buttons and verify line`.**
   - Changes: «Avvia» only when there is a run command, «Pulisci» only for Flutter, and a per-kind verify line at `agentic_runner.dart:246`.
   - Tests: a widget test per kind and a prompt unit test. ★

**B. Foundations (no visible change)**

5. **`feat(core): toolEnv() + ToolchainProbe`.** Tests use fake PATH directories and a fake version runner: found, missing, too old, JBR.
6. **`fix(run): ProjectRunner uses toolEnv() for every kind; old sheet greys rust/java/asm`.** ★ The live check here must start the app from its `.desktop` entry.
7. **`feat(core): AppType + Recipe + catalogue + planRecipe()`.**
   - Catalogue contents: the `legacy.*` recipes, `api.fastapi` and `web.vite-react`.
   - Invariant tests: unique ids, argv[0] in the binary→tool table, relative file keys, a verify for every recipe except the blank one, a default for every type, whole-element placeholders.
   - **Parity test:** `legacy.*` must equal `scaffoldPlanFor` for all 11 kinds.
8. **`feat(core): ScaffoldRunner`** (setsid, stdin closed, environment, timeouts, cancel). Fake-starter tests, plus one real test that cancels `sleep` and asserts no orphan process is left.
9. **`tool: recipe_smoke.dart`.** Scaffolds and verifies into the scratch directory, which is how a recipe earns `verified`. Run manually or nightly; never inside `flutter test`.
10. **`feat(project): manifest + resolveCommands`.**
    - Changes: CommandGuard on manifest commands, loopback-only `open`, `project.json` in `alwaysForbidden`; runner, detail, verify and the prompt line read the manifest.
    - Tests: round-trip, a corrupt file falling back, a blocked button, a rejected URL, an agent write refused.
11. **`feat(project): ProjectCreationController + PortAllocator`.**
    - Covers the stages, cancel, failure data, a red verify not failing the creation, task status read back, and `requiredQa` on `BackgroundTask`.
    - Check first whether the commands the `verify` tool runs are recorded in `executed` for `checkDeliveryAgainst`.
12. **`feat(ai): propose() + composeBuildBrief`.**
    - Fake-LLM tests: valid, fenced, a `<think>` preamble, an unknown id falling back to the default, timeout, cancel.
    - **Beforehand:** run 20 real prompts on qwen3.8 and on ds4, and record the hit rate in the PR.

**C. Wizard** (`lib/features/dashboard/widgets/new_project/`)

13. **`feat(wizard): shell + Idea`** (`new_project_wizard.dart`, `step_idea.dart`; reachable only through Ctrl+N). The new files join the palette guard. Tests at 400×800, 900×700 and 1400×900, plus the keyboard. ★
14. **`feat(wizard): Piano`** (`step_plan.dart`): live name and root checks, the probed stack list, the brief editor, the dry-run Riepilogo. ★
15. **`feat(wizard): Creazione + entry points switched`** (`step_creation.dart`, the ghost row, the toast). Live check: gallery → FastAPI → `/health` returns 200. ★
16. **`feat(project): Primi passi + RunShape launch`** (`first_steps_card.dart`, `DevServerSession`). ★
17. **`chore(wizard): remove new_project_sheet.dart`** and re-point its tests.
18. **`chore(scaffold): remove scaffoldPlanFor, _architectureHints and the two-call plan()`.** Also updates the Mappa line in `.claude/CLAUDE.md`.

**D. Catalogue and agent**

19. **`feat(agent): projects create recipe= root=`** through the controller, with a confirmation card. The schema, `kindFromWord` and the error text come from the catalogue.
20. **`feat(recipes)`:** one family per PR, each with the smoke output in its commit message. Order: api.go → cli → site/fullstack → bot → data/script → game → extension → library → native.

**Riskiest unknowns:**
- GUI PATH with nvm.
- Whether pid equals the process-group id under setsid.
- Scaffolders turning interactive, or their flags drifting (wxt, astro).
- How reliably qwen3.8 and ds4 pick a valid recipe id.
- How slow `npm install` is for Next.

## 6. Open decisions for the user
1. **The agent after creation.** Recommended: **on only when there is at least one feature and an AI backend is up**, with the brief always visible. The alternative is always off.
2. **Scaffolders that download from npm, PyPI or pub** (versions pinned and marked). Recommended: **allow them**. Offline-only would rule out Vite, Next, Astro and WXT.
3. **Default «Dove».** Recommended: **`~/sviluppo` first, then the last folder used**, with «Creala» if it is missing. The alternative is `agent_workspace` (roots.first, today's default). The chat tool gets an explicit `root=` either way.
4. **Docker/compose add-on for API recipes.** Recommended: **after the v1 families**, as its own PR (`docker init` is not available here, so we would maintain our own templates). The alternative is to include it in v1.

## 7. Explicitly out of scope
- User-defined or remote recipes, a marketplace, Git or template URLs.
- Importing or cloning an existing folder.
- Monorepos, «aggiungi componente», compose services such as Postgres.
- Tauri, Rust, Java/Kotlin, Expo, Electron, Godot and PlatformIO recipes beyond the install hints.
- Installing toolchains automatically.
- LLM-generated argv, automatic repair or re-plan calls, a `response_format` dependency.
- A webview preview inside the app.
- «Pianificalo» for scripts: the scheduler only dispatches agent prompts.
- Voice input in Idea, attaching screenshots.
- Migrating existing projects (the `commandsForKind` fallback covers them), and a graph builder for other languages.
## Decisioni applicate (2026-10-09)

L'utente ha detto «continua con lo sviluppo» senza rispondere alle domande
aperte. Valgono quindi le opzioni raccomandate, ciascuna modificabile in
seguito:
1. l'agente parte dopo la creazione solo se c'è almeno una funzione e un
   backend AI risponde;
2. gli scaffolder che scaricano da npm, PyPI o pub sono ammessi, con le
   versioni fissate e i passi in rete segnati con 🌐;
3. «Dove» propone prima `~/sviluppo`, poi l'ultima cartella usata;
4. l'add-on Docker/compose arriva dopo le famiglie v1.
