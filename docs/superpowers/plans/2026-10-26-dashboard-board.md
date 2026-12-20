# Plancia a widget — Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the dashboard into a packed widget board (up to 4 lanes) that the user adds to, removes from, moves and resizes. Do it without losing the user's layout, and ship the first new tiles: «Ultimo progetto», «Azioni rapide», and «Progetti» with grid or list, sorting, density and search.

**Architecture:** The model and the packing are pure Dart in `lib/features/dashboard/board/`. A `StateNotifier` stores the layout under the prefs key `dashboard_board_v2` and migrates once from `dashboard_sections_v1`. The grid draws nothing until the stored layout has been read, so tiles never slide in. A provider-backed tile registry is drawn by a Stack of positioned tiles inside the existing `JarvisDashboard`, so `DashboardScreen` keeps its shape. Per-project data (can it run, identity, size, git, recent activity) comes from lazy, cached family providers next to `workspaceProjectsProvider`. Every process those providers start goes through a serial queue with a timeout, and nothing new reads the disk inside `build`.

**Tech Stack:** Flutter 3.44 / Dart, flutter_riverpod 2.5 (riverpod 2.6.1: `StateNotifier`, `Provider`, `FutureProvider.family`), shared_preferences, lucide_icons_flutter through `AppIcons`, flutter_test.

**Spec:** `$SCRATCH/2026-10-26-dashboard-board-design.md` (Task 0 commits it as `docs/superpowers/specs/2026-10-26-dashboard-board-design.md`). Code map: `$SCRATCH/recon/map.md`. Here `$SCRATCH` is `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-stato-sviluppo-continuazione-14a691/9a8a7498-7893-4f19-8601-4cad70c71115/scratchpad`.

## Global Constraints

- **Where:** the session worktree, for the whole plan: `$WT` = `/home/utente/BrainiacPlus/.claude/worktrees/stato-sviluppo-continuazione-14a691` (its own branch is `claude/stato-sviluppo-continuazione-14a691`).
  - The orchestrator hands each task subagent these Global Constraints together with its task brief. Subagents write only inside `$WT`, on their task's branch, using absolute paths.
  - `graphify-out/` is rewritten by the graphify post-commit hook in every checkout. Never stage it (every `git add` in this plan names its paths) and leave it out of every status check.
  - Out of scope: never edit `lib/features/ai_assistant/controllers/ambient_listening_provider.dart`, `lib/features/devices/`, `lib/features/phone/` or `mobile/`.
- **Branch:** one per task, `feat/board-NN-<slug>`; each task brief names its own.
  - The orchestrator creates it before dispatching the task, from the latest local `main`: `git -C $WT switch -c feat/board-NN-<slug> main`.
  - Local `main` holds every earlier task, because the orchestrator fast-forwards it after each merge (see «Merge and push»).
  - Never branch from `origin/main`.
- **Gates, before every commit**, run in `$WT`:
  1. `dart format lib test` (it rewrites files, so stage after it);
  2. `flutter analyze`, expected `No issues found!`;
  3. the task's own test run, in the foreground;
  4. the full suite **in the background**: `cd $WT && flutter test > $SCRATCH/board-NN.log 2>&1; echo $? > $SCRATCH/board-NN.exit` with `run_in_background: true`. The suite has about 10k tests and foreground Bash stops at 10 minutes. Expected: the `.exit` file holds `0` and the log ends with `All tests passed!`. Never pipe into `tail`, because that hides the exit code.
  - Commit only when all four are green.
- **Merge and push:** the orchestrator only. Task subagents never merge and never push. Once the task's commits are on its branch with all four gates green:
  1. Catch the session branch up: `git -C $WT switch claude/stato-sviluppo-continuazione-14a691 && git -C $WT merge --ff-only main`. Afterwards `git -C $WT rev-list --count main..HEAD` must print `0`; otherwise stop and report.
  2. Merge the task: `git -C $WT merge --no-ff feat/board-NN-<slug>`.
  3. Fast-forward `main`, which is checked out at `/home/utente/BrainiacPlus` (so `git checkout main` fails in `$WT`). Precondition: `git -C /home/utente/BrainiacPlus status --porcelain -- . ':!graphify-out'` prints nothing and no other session is working there. Then run `git -C /home/utente/BrainiacPlus merge --ff-only claude/stato-sviluppo-continuazione-14a691`. If the precondition fails, stop and report, and do not start the next task.
  4. Push at green gates without asking per push (the user's standing automode): `git -C /home/utente/BrainiacPlus push origin main`. Never `--force`.
- **Commits:** semantic English (`feat:` `fix:` `test:` `refactor:` `style:` `docs:`), one responsibility each. The body says what and why. The last line is `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Locked:** `lib/main.dart`, `pubspec.yaml`, `android/app/`. No new dependencies.
- `WorkspaceScanner.scan` does not change. New project data comes from lazy providers next to it.
- **No blocking work:** no synchronous IO in `build`, no `du` on the UI path, no board rebuild on a mic level tick, no `print` or `debugPrint`. Every `du` or `git` that a card starts goes through a `SerialCommandQueue` with a `timeout`, and its path through `shellQuote`.
- **Palette:** `HudTheme` only. That is night #1E1B4B, glass #2A2550, coral #F4634E, ember #FB923C, indigo #6366F1, violet #7C3AED, violetSoft #A78BFA, amber #F59E0B, ok #4ADE80, danger #EF4444.
- **Text colours:** danger, indigo and violet are never text on glass. States use violetSoft, ember, amber or ok, or a filled chip with `onColor`. White text alpha is at least 0.55 (`text_contrast_guard_test.dart`).
- **Type scale:** widget title 14 / w600 / white 0.92, in sentence case, with **no spaced uppercase**; body 13 / w400 / height 1.45; secondary 12 / white 0.60; numbers in `monospace` 12 with `FontFeature.tabularFigures()`; the last project's name 28 / w600 / height 1.15.
- **Space and shape:** lanes are at least 260 px, the row unit is 64 px, and the gap is 16 px. Radii: widget 16, project card 12, button and chip 10, badge 6. No grey shadows.
- **Light:** a 1 px coral border plus an ember glow (`blurRadius: 24`, alpha 0.10). It shows **only** when a tile has new, real work.
- **Icons:** `AppIcons` (Lucide) in every new file. Material `Icons.` stays only in old `widgets/hud/` files that this plan does not convert.
- **Motion:** honour `MediaQuery.disableAnimationsOf` and `powerSaveEnabled`. Tiles never animate on load or on a lane change: `AnimatedPositioned` gets a non-zero duration only in edit mode.
- **Copy:** Italian, sentence case, the same verb everywhere («Avvia» / «Avviato»). Every empty or error state says what to do next.
- **Tests:**
  - Tests mirror `lib/`, and board tests live in `test/features/dashboard/board/`.
  - Shell-level tests use bounded pumps, never `pumpAndSettle` on the live shell. They drain timers in the test body: `pumpWidget(SizedBox())`, then `container.dispose()`, then `pump(Duration(minutes: 3))`.
  - After `pumpWidget` of anything containing `BoardGrid`, one `pump()` lets the layout load.
- **Test fakes:**
  - No test spawns `du`, `git` or `xdg-open`, and no test scans the real `$HOME`.
  - Every test that builds `JarvisDashboard`, `DashboardScreen` or a project tile puts `...projectOverrides()` **first** in its override list. `boardOverrides()` and `dashboardShellOverrides()` already include it. From Task 13, a test that keeps its own project list or the real page opener puts `...projectProcessOverrides()` first instead.
  - Riverpod 2.6.1 keeps the last override of a provider (`container.dart:124-138`), so a test's own override placed after the helpers wins.

## Review Focus

1. **Agent-run times are UTC.** Since F4, `GraphRecorder._metaProps` (`graph_recorder.dart`) writes `startedAt` with `toUtc()`. «oggi/ieri alle HH:MM» must use local time: a run at 00:30 local reads «oggi alle 00:30», not «ieri alle 23:30». The test goes in Task 9.
2. **A project folder that vanished.**
   - If it left the scanned list (deleted, renamed, or its root removed in Settings), the tile moves to the next project still on disk. The test goes in Task 9.
   - If it was deleted while the app is open, every `ProjectActions` button checks the folder first, rescans, and says so in a SnackBar. The test goes in Task 10.
3. **The app quits right after a layout change.** On Linux, the root `ProviderContainer` is never disposed on quit, so a dispose-time flush protects nothing.
   - Leaving edit mode («Fine», Esc, opening the chat) writes at once.
   - Every menu, dialog, sheet or catalogue action also writes at once.
   - Only header drags and corner resizes wait for the 400 ms debounce.
   - The tests go in Task 6.
4. **What reaches `du` and `git` from a card.**
   - A folder name with quotes, spaces or `$(…)` is quoted and never executed.
   - A timeout, permission errors, or output only on stderr reads «—». The result is cached, raises nothing, and reruns only on «Rileggi» (`refreshProjects`). A return to the window re-reads only the project list (`rescanProjects`).
   - One process runs at a time, and a repeated «Rileggi» never piles up duplicates.
   - The tests go in Tasks 12 and 13.
5. **The keyboard in edit mode.** Tab and Enter never reach a tile's own buttons, because `IgnorePointer` blocks only the pointer. The test goes in Task 6.

## Files (decomposition)

| File | Responsibility | Task |
|---|---|---|
| `test/features/dashboard/dashboard_fakes.dart` | Shared fakes: `projectOverrides`, `projectProcessOverrides`, `boardOverrides`, `registryOf`, `dashboardShellOverrides`, queue, clock | 1, 5, 7, 9, 10, 13 |
| `test/features/dashboard/dashboard_png.dart`, `dashboard_png_test.dart` | Opt-in PNGs (`DASHBOARD_PNG=<dir>`) | 1, 6, 13 |
| `test/features/dashboard/hud_palette_guard_test.dart` | The palette guard, extended to `board/` | 5 |
| `lib/features/dashboard/board/tiles/core_tile.dart` | The Core, and the only watcher of the mic level and presence | 2, 5 |
| `lib/features/dashboard/widgets/hud/jarvis_dashboard.dart` | The board's root: the health watch, then the edit bar and `BoardGrid` | 2, 5, 6 |
| `lib/features/dashboard/board/board_layout.dart` | `TileSpan`, `BoardTile`, `BoardLayout`, the designed default and the v1 mapping (pure) | 3 |
| `lib/features/dashboard/board/board_packing.dart` | `lanesFor`, `packBoard` and the geometry (pure) | 3 |
| `lib/features/dashboard/board/board_controller.dart` | Persistence, migration, replay, debounce, `boardReadyProvider`, `boardTileTypeIdsProvider`, `boardEditModeProvider` | 4, 5, 6 |
| `lib/features/dashboard/board/tile_registry.dart` | `TileType`, `TileRegistry`, `tileRegistryProvider` | 5, 10, 11 |
| `lib/features/dashboard/board/tile_frame.dart` | `TileFrame` (title, light) and `UnavailableTile` | 5 |
| `lib/features/dashboard/board/board_grid.dart` | Draws the packed tiles | 5, 6 |
| `lib/features/dashboard/board/board_edit.dart` | Edit bar, chrome, catalogue, size dialog, `snapSpan` | 6 |
| `lib/features/dashboard/board/tiles/{autonomy,recap,projects}_tile.dart` | The old sections as tiles | 5, 13 |
| `lib/features/dashboard/widgets/hud/{autonomy_dial,day_recap_strip,projects_panel}.dart` | Frame-less variants, `rescanProjects` / `refreshProjects`, and the extracted project pieces | 5, 7, 8, 10, 12, 13 |
| `lib/features/dashboard/widgets/hud/{ambient_ear,heard_strip,autonomy_dial,day_recap_strip}.dart` | Sentence case, allowed text colours and `AppIcons` for the widgets the tiles host | 5 |
| `lib/features/dashboard/widgets/hud/customize_dashboard_sheet.dart` | The list editor of the v2 layout («Elenco» from Task 6) | 5 |
| `lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart` | Esc's help text | 6 |
| `lib/features/dashboard/dashboard_screen.dart` | Edit mode against the chat and the shortcuts | 6 |
| `lib/core/widgets/app_sidebar.dart` | «Personalizza plancia» enters edit mode | 6 |
| `lib/core/theme/app_icons.dart` | New Lucide names | 5, 6, 13 |
| `lib/features/dashboard/providers/project_can_run_provider.dart` | Cached `canRun`, never computed in `build` | 7 |
| `lib/features/dashboard/providers/project_card_identity_provider.dart` | Cached identity for cards, never read in `build` | 8 |
| `lib/features/dashboard/providers/recent_projects.dart` | `recent_projects_v1` visits | 9 |
| `lib/features/dashboard/providers/last_project.dart` | Merged activity, `lastProjectProvider` and the left-off sentence (pure plus providers) | 9 |
| `lib/features/dashboard/screens/project_detail_screen.dart` | Stamp a visit on open; `initialFilePath` | 9, 10 |
| `lib/features/dashboard/board/tiles/project_actions.dart` | Open, run, chat, agent, folder and graph for one project | 10 |
| `lib/features/dashboard/board/tiles/last_project_tile.dart` | «Ultimo progetto» | 10 |
| `lib/features/dashboard/board/tiles/quick_actions.dart`, `quick_actions_tile.dart` | «Azioni rapide» catalogue and tile | 11 |
| `lib/features/dashboard/providers/serial_command_queue.dart` | One process at a time, de-duplicated | 12 |
| `lib/features/dashboard/providers/project_size_provider.dart` | Cached `du` probe | 12 |
| `lib/features/dashboard/providers/project_git_facts_provider.dart` | Changes and «ahead» for a card, in one `git status` | 13 |
| `lib/features/dashboard/board/tiles/projects/*.dart` | Projects view: config, sorting, card, row | 13 |

---

### Task 0: Land the spec and this plan

**Branch:** `feat/board-00-docs` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

- [ ] **Step 1: Copy** the spec to `$WT/docs/superpowers/specs/2026-10-26-dashboard-board-design.md` and this plan to `$WT/docs/superpowers/plans/2026-10-26-dashboard-board.md`.
- [ ] **Step 2: Gate for documents.** Open both files and check that the headings, tables and code blocks render. Run `git -C $WT status --short -- . ':!graphify-out'`. Expected: exactly the two new files.
- [ ] **Step 3: Commit.**

```bash
git -C $WT add docs/superpowers/specs/2026-10-26-dashboard-board-design.md docs/superpowers/plans/2026-10-26-dashboard-board.md
git -C $WT commit -m "docs: design and plan for the widget dashboard" -m "Spec §1-9 and the phase-1 plan, so every task branch argues from the same text." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 1: PNG harness and baseline PNGs (test only)

**Branch:** `feat/board-01-png` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `test/features/dashboard/dashboard_fakes.dart`, `test/features/dashboard/dashboard_png.dart`, `test/features/dashboard/dashboard_png_test.dart`
- Source to lift: `$SCRATCH/dashboard_png_test.dart` (verified prototype, lines 42-254)

**Interfaces (Produces):**
- In `dashboard_fakes.dart`:
  - `const List<WorkspaceProject> kFakeProjects`: rete7 at `/ws/rete7`, «Gioco 2D in Flutter», `kind: ProjectKind.flutter`; and verdeurbano at `/ws/verdeurbano`, «App musicale». Both pass `hasLib: true` (the constructor requires it).
  - `const JarvisPresence kIdlePresence = JarvisPresence(mood: JarvisMood.idle, line: 'In ascolto · Qwen online', queued: 0, running: 0);`
  - `final DateTime kBoardNow = DateTime(2026, 10, 26, 10);`
  - `class MemTaskStore implements BackgroundTaskStore { MemTaskStore([List<BackgroundTask> seed = const []]); }`
  - `BackgroundAgentQueue memAgentQueue({BackgroundRunFn? run, List<BackgroundTask> seed = const []})`.
    - By default its run completes at once. It calls `restore()`.
    - Its clock advances: it passes `now: () => kBoardNow.add(Duration(microseconds: n++))`, with `n` local to each queue. Task ids are `'bgtask:${now().microsecondsSinceEpoch}'` (`BackgroundAgentQueue.enqueue`), so with a frozen clock two tasks enqueued in one test would share an id and the second would overwrite the first.
    - A seeded completed task stays completed. A seeded queued or running task comes back `interrupted` (`sanitizeOnLoad`).
    - So a «running» fixture is a `run` that never completes, followed by `enqueue`.
  - `class FixedSettings extends ExtendedSettingsController`, built as `FixedSettings(ExtendedAppSettings initial)` with a null storage. Copy `_NullStorage` and `_FixedSettings` from `test/features/dashboard/system_health_provider_test.dart` (a verbatim copy, listed as debt).
  - `List<Override> dashboardShellOverrides({List<WorkspaceProject> projects = kFakeProjects, JarvisPresence presence = kIdlePresence})`. This is the prototype's override list (lines 132-186), and Task 5 rebuilds it on top of `boardOverrides`.
- In `dashboard_png.dart`:
  - `Future<void> loadDashboardPngFonts()` (the prototype's `_realFonts`);
  - `const dashboardPngSizes = [Size(1440, 900), Size(1280, 720), Size(1100, 760), Size(560, 900), Size(375, 812)]`;
  - `typedef PngScenario = ({String name, List<Override> overrides, Future<void> Function(WidgetTester tester, ProviderContainer container)? prepare})`;
  - `Future<void> drawDashboardPng(WidgetTester tester, {required PngScenario scenario, required Size size, required String dir})`. It covers the prototype's lines 127-246 and writes `dashboard-<scenario.name>-<w>x<h>.png`.

- [ ] **Step 1: Write the three files.** `dashboard_png_test.dart` has a single `group('PNG of the dashboard', …, skip: pngDir == null ? 'set DASHBOARD_PNG=<folder> to draw them' : null)`.
  - `setUpAll(loadDashboardPngFonts)` goes **inside** the group, so the gate keeps the box-glyph test font.
  - It loops over `scenarios × dashboardPngSizes` with `variant: TargetPlatformVariant.only(TargetPlatform.linux)`.
  - There is one scenario so far: `(name: 'predefinito', overrides: const [], prepare: null)`.
- [ ] **Step 2: Run it skipped.**
  Run: `flutter test test/features/dashboard/dashboard_png_test.dart`
  Expected: `All tests skipped.`
- [ ] **Step 3: Draw the baseline.**
  Run: `mkdir -p $SCRATCH/png-baseline && DASHBOARD_PNG=$SCRATCH/png-baseline flutter test test/features/dashboard/dashboard_png_test.dart`
  Expected: `+5: All tests passed!` and five files `dashboard-predefinito-*.png`. Open each one: real Ubuntu text, the brand mark, and a frozen Core.
- [ ] **Step 4: Gates (Protocol), then commit.**

```bash
git -C $WT add test/features/dashboard/dashboard_fakes.dart test/features/dashboard/dashboard_png.dart test/features/dashboard/dashboard_png_test.dart
git -C $WT commit -m "test: draw the dashboard to PNG on request" -m "DASHBOARD_PNG=<dir> renders the shell at 1440x900, 1280x720, 1100x760, 560x900 and 375x812 with real fonts; skipped in the gate. Shared fakes for the shell live in dashboard_fakes.dart." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: The Core becomes a tile that owns the mic level (no visual change)

**Branch:** `feat/board-02-core-tile` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/tiles/core_tile.dart`
- Modify: `lib/features/dashboard/widgets/hud/jarvis_dashboard.dart`:
  - in `JarvisDashboard.build`, drop the `presence`, `powerSave` and level watches, and the `hero`;
  - in the local `build0` switch, `core => const CoreTile()` and `ribbon => const _StatusRibbon()`;
  - delete `_CoreHero`;
  - `_StatusRibbon` becomes a `ConsumerWidget` that watches `jarvisPresenceProvider` itself.
- Test: `test/features/dashboard/board/core_tile_test.dart`

**Interfaces (Produces):**
- `class CoreTile extends ConsumerWidget { const CoreTile({super.key}); }`.
  - It watches `jarvisPresenceProvider`, `extendedSettingsProvider.select((s) => s.powerSaveEnabled)` and `ambientLevelProvider`. The level is `0.0` when power save is on.
  - Its body is `_CoreHero`'s visuals, unchanged.
  - A tap does `ref.read(chatOverlayRequestProvider.notifier).state++`.
- `JarvisDashboard.build` watches only `systemHealthWatchProvider` and `dashboardLayoutProvider`.

- [ ] **Step 1: Write the failing tests** in `core_tile_test.dart`. Pump `JarvisDashboard` at 1440×900 with `dashboardShellOverrides()` plus `ambientLevelProvider.overrideWith((ref) => levels.stream)`.

```dart
testWidgets('a level tick redraws the Core, not the board', (tester) async {
  final rebuilt = <Type>[];
  debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e.widget.runtimeType);
  try {
    levels.add(0.4); await tester.pump(); rebuilt.clear();
    levels.add(0.7); await tester.pump();
    expect(rebuilt, contains(CoreTile));
    expect(rebuilt, isNot(contains(JarvisDashboard)));
    expect(tester.widget<JarvisCore>(find.byType(JarvisCore)).level, 0.7);
  } finally {
    debugOnRebuildDirtyWidget = null; // reset inside the body: the binding checks debug vars
  }
});
testWidgets('with power save on the Core gets level 0 and stops', (tester) async {
  // extendedSettingsProvider -> FixedSettings(ExtendedAppSettings(powerSaveEnabled: true))
  levels.add(0.9); await tester.pump();
  final core = tester.widget<JarvisCore>(find.byType(JarvisCore));
  expect(core.level, 0.0);
  expect(core.reduceMotion, isTrue);
});
```

- [ ] **Step 2: Run them and see them fail.**
  Run: `flutter test test/features/dashboard/board/core_tile_test.dart`
  Expected: FAIL, a compile error that names `CoreTile`.
- [ ] **Step 3: Implement `CoreTile`** in `core_tile.dart`, and slim `JarvisDashboard` as described in Interfaces.
- [ ] **Step 4: Run the new test and the existing ones.**
  Run: `flutter test test/features/dashboard/board/core_tile_test.dart test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/power_save_test.dart`
  Expected: `All tests passed!`, with `jarvis_dashboard_test` unchanged.
- [ ] **Step 5: Check the PNGs.**
  Run: `mkdir -p $SCRATCH/png-t2 && DASHBOARD_PNG=$SCRATCH/png-t2 flutter test test/features/dashboard/dashboard_png_test.dart && for f in $SCRATCH/png-baseline/*.png; do cmp "$f" "$SCRATCH/png-t2/$(basename "$f")"; done`
  Expected: `cmp` prints nothing.
- [ ] **Step 6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board/tiles/core_tile.dart lib/features/dashboard/widgets/hud/jarvis_dashboard.dart test/features/dashboard/board/core_tile_test.dart
git -C $WT commit -m "refactor: the Core owns the mic level, not the whole board" -m "The level watch sat at the board root and every tick rebuilt it; tiles built from config would not absorb that like const children do." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Board model and packing (pure, not wired)

**Branch:** `feat/board-03-model` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/board_layout.dart`. It is pure Dart with no imports. Do not use `@immutable`: `package:meta` is not a direct dependency. Use const constructors and final fields.
- Create: `lib/features/dashboard/board/board_packing.dart`. It is pure and imports only `board_layout.dart` and `dart:math`.
- Test: `test/features/dashboard/board/board_layout_test.dart`, `test/features/dashboard/board/board_packing_test.dart`

**Interfaces (Produces):**

```dart
// board_layout.dart
const int kBoardMaxLanes = 4;
const int kBoardMaxRows = 10;
bool jsonValueEquals(Object? a, Object? b);       // recursive over Map, List and primitives; hand-written
class TileSpan { const TileSpan(this.w, this.h); final int w, h;
  TileSpan clampTo({required TileSpan min, required TileSpan max});
  Map<String, Object?> toJson();               // {'w': w, 'h': h}
  static TileSpan? tryFromJson(Object? json);  // ints, clamped w 1..4, h 1..10; else null
  @override String toString() => '$w×$h'; /* == and hashCode */ }
class BoardTile { const BoardTile({required this.id, required this.type, required this.span, this.config = const {}});
  final String id, type; final TileSpan span; final Map<String, Object?> config;
  BoardTile copyWith({TileSpan? span, Map<String, Object?>? config});
  Map<String, Object?> toJson();               // {'id','type','span','config'}
  static BoardTile? tryFromJson(Object? json);
  /* == : id, type, span and jsonValueEquals(config); hashCode: Object.hash(id, type, span, config.length) */ }
class BoardLayout { static const int version = 2; const BoardLayout(this.tiles); final List<BoardTile> tiles;
  BoardTile? byId(String id); int indexOf(String id);
  BoardLayout move(int from, int to);              // ReorderableListView.onReorderItem semantics, like DashboardLayout.move
  BoardLayout moveBy(String id, int delta);        // ±1 from the keyboard menu; no-op at the edges
  BoardLayout moveBefore(String id, String targetId);
  BoardLayout resize(String id, TileSpan span);
  BoardLayout remove(String id);
  BoardLayout add(BoardTile tile);                 // appends; a duplicate id is a no-op
  BoardLayout setConfig(String id, Map<String, Object?> config);
  Map<String, Object?> toJson();                   // {'version': 2, 'tiles': [...]}
  static BoardLayout? tryFromJson(Object? json);   // null when not a map or 'tiles' is not a list
  factory BoardLayout.defaults(Set<String> available);
  factory BoardLayout.fromV1(List<String> visibleV1Ids, {required bool v1IsDefault, required Set<String> available});
  /* == and hashCode over tiles (element-wise BoardTile ==) */ }
const List<BoardTile> kDesignedBoard;  // spec §4.3, in order
TileSpan designedSpan(String type);   // the span in kDesignedBoard, else TileSpan(1, 3)
```

```dart
// board_packing.dart
const double kLaneMinWidth = 260, kBoardGap = 16, kRowUnit = 64, kBoardSidePadding = 20;
int lanesFor(double width);                   // width = board width inside the 20+20 padding
double laneWidthFor(double width, int lanes); // (width - 16*(lanes-1)) / lanes
class PackedTile { final BoardTile tile; final int lane, row, w, h; }
typedef BoardHole = ({int lane, int row, int w, int h});
class BoardPacking { final List<PackedTile> tiles; final int lanes; final int rows; final List<BoardHole> holes; }
BoardPacking packBoard(List<BoardTile> tiles, int lanes, {TileSpan Function(BoardTile tile)? spanOf});
({double left, double top, double width, double height}) cellRect(int lane, int row, int w, int h, double laneWidth);
double boardHeightFor(int rows);              // rows == 0 ? 0 : rows * 80 - 16
```

Packing algorithm (the signature does not decide it):

```
lanesFor(W) = clamp(floor((W + 16) / (260 + 16)), 1, 4)
cursor: rowTop = 0, used = 0, rowHeight = 0
for each tile (in list order; never move back):
  w = min(spanOf(tile).w, lanes); h = spanOf(tile).h
  if used + w > lanes:                     # does not fit: close the row
     if lanes < 4: widen the row's last tile by (lanes - used)       # stretch-to-fill
     else if used < lanes: holes += (lane: used, row: rowTop, w: lanes-used, h: rowHeight)
     rowTop += rowHeight; used = 0; rowHeight = 0
  place (lane: used, row: rowTop, w, h); used += w; rowHeight = max(rowHeight, h)
after the loop, close the last row the same way (below 4 lanes the last tile also widens)
rows = rowTop + rowHeight
```

`cellRect`: `left = lane*(laneWidth+16)`, `top = row*80`, `width = w*laneWidth + (w-1)*16`, `height = h*64 + (h-1)*16`.

`kDesignedBoard` (ids equal types): `lastProject` 2×3, `core` 1×3, `quickActions` 1×3, `projects` 4×5, `news` 2×4, `github` 2×4, `autonomy` 1×3, `recap` 2×2.

- `defaults(available)` keeps the entries of `kDesignedBoard` whose type is in `available`, in that order.
- `fromV1`:
  - when `v1IsDefault`, it returns `defaults(available)`;
  - otherwise it walks `visibleV1Ids` in order, skips `ribbon` (folded into the Core) and any id not in `available`, and maps each id to `BoardTile(id: id, type: id, span: designedSpan(id))`.
- `BoardTile.tryFromJson`:
  - returns null when there is no non-empty `type`;
  - a missing or empty id becomes the type;
  - a bad span becomes `TileSpan(1, 3)`;
  - a config that is not a map becomes `{}`;
  - unknown types are **kept**.
- `BoardLayout.tryFromJson` keeps the first of any duplicate ids.

- [ ] **Step 1: Write the failing tests.**

`board_layout_test.dart`:
- `'v2 JSON round-trips'`: the layout `kDesignedBoard` plus `BoardTile(id: 'quickActions-2', type: 'quickActions', span: TileSpan(1, 3), config: {'actions': ['newProject', 'shortcuts']})`. Expect `BoardLayout.tryFromJson(jsonDecode(jsonEncode(l.toJson()))) == l` and `l.toJson()['version'] == 2`.
- `'tiles compare by value, configs deeply'`:
  - two tiles with `config: {'actions': ['a', 'b']}`, built from different list instances, are `==` and have equal `hashCode`;
  - `['b', 'a']` is not equal;
  - `{'n': {'x': 1}}` equals `{'n': {'x': 1}}`.
- `'tolerant field by field'`: `{'tiles': [{'id':'', 'type':'core', 'span':'x', 'config': 3}, {'span': {'w':1,'h':1}}]}` gives one tile `BoardTile(id: 'core', type: 'core', span: TileSpan(1, 3))` with empty config.
- `'an unknown type is kept with its config'`: `{'type':'weather','id':'weather-1','config':{'city':'Roma'}}` survives the round-trip.
- `'duplicate ids keep the first'`: two tiles with id `core`, spans 1×3 then 3×5, give one tile with span 1×3.
- `'not a layout is null'`: `tryFromJson('x')`, `tryFromJson({'tiles': 3})` and `tryFromJson(null)` are all null.
- `'spans are clamped to 4 lanes and 10 rows'`: `{'w': 9, 'h': 0}` gives `TileSpan(4, 1)`, and `{'w': 2, 'h': 40}` gives `TileSpan(2, 10)`.
- `'the designed board'`: ids `[lastProject, core, quickActions, projects, news, github, autonomy, recap]`, with spans `[2×3, 1×3, 1×3, 4×5, 2×4, 2×4, 1×3, 2×2]`.
- `'defaults keep only available types'`: with `{'core','autonomy','recap','projects'}`, the ids are `[core, projects, autonomy, recap]`.
- `'default v1 becomes the designed default'`: `fromV1(['core','projects'], v1IsDefault: true, available: all)` equals `defaults(all)`.
- `'customised v1 keeps order, default spans, drops ribbon'`: `fromV1(['projects','recap','ribbon','core'], v1IsDefault: false, available: all)` gives `[projects 4×5, recap 2×2, core 1×3]`.
- `'edits'`: each step starts again from `defaults({'core','autonomy','recap','projects'})`, never from the previous step's result:
  - `moveBy('core', -1)` is a no-op;
  - `moveBy('core', 1)` gives `[projects, core, autonomy, recap]`;
  - `moveBefore('recap', 'core')` gives `[recap, core, projects, autonomy]`;
  - `resize('recap', TileSpan(3, 2))` sets that span;
  - `remove('core')` drops it;
  - `add(BoardTile(id: 'core', …))` on a board that has core is a no-op;
  - `setConfig('projects', {'view': 'list'})` sets the config.

`board_packing_test.dart`, with `p1 = [lastProject 2×3, core 1×3, quickActions 1×3, projects 4×5, autonomy 1×3, recap 2×2]`. Tiles are written `(lane, row, w, h)`:
- `'lanesFor'`: 280→1, 520→1, 535→1, 536→2, 728→2, 1039→3, 1060→3, 1240→4, 1400→4, 1880→4, 0→1.
- `'laneWidthFor'`: (1400, 4) = 338, (1880, 4) = 458, and (1060, 3) is closeTo 342.67.
- `'4 lanes: the designed layout, holes kept'`:
  - lastProject (0,0,2,3), core (2,0,1,3), quickActions (3,0,1,3), projects (0,3,4,5), autonomy (0,8,1,3), recap (1,8,2,2);
  - rows 11;
  - holes `[(lane: 3, row: 8, w: 1, h: 3)]`.
- `'3 lanes: the row closes by widening its last tile'`:
  - lastProject (0,0,2,3), core (2,0,1,3), quickActions (0,3,**3**,3), projects (0,6,3,5), autonomy (0,11,1,3), recap (1,11,2,2);
  - rows 14, holes empty.
- `'3 lanes, full designed board'` (the 1100×760 layout of spec §4.3): lastProject (0,0,2,3), core (2,0,1,3), quickActions (0,3,**3**,3), projects (0,6,3,5), news (0,11,**3**,4), github (0,15,2,4), autonomy (2,15,1,3), recap (0,19,**3**,2). Rows 21. News widens because GitHub does not fit beside it; GitHub and Autonomia share a row; Riepilogo closes the board alone and widens.
- `'2 lanes'`:
  - lastProject (0,0,2,3), core (0,3,1,3), quickActions (1,3,1,3), projects (0,6,2,5), autonomy (0,11,**2**,3), recap (0,14,2,2);
  - rows 16.
- `'1 lane: a stack in list order'`: rows 0, 3, 6, 9, 14, 17, all with w 1. Rows 19.
- `'never goes back'`: `[a 3×2, b 2×2, c 1×2]` at 4 lanes gives a (0,0,3,2), b (0,2,2,2) and c (2,2,1,2). Holes `[(lane: 3, row: 0, w: 1, h: 2), (lane: 3, row: 2, w: 1, h: 2)]`.
- `'a row is as tall as its tallest tile'`: `[a 1×5, b 1×2, c 4×1]` at 4 lanes gives c (0,5,4,1). Rows 6.
- `'spanOf narrows before packing'`: `spanOf: (_) => TileSpan(2, 2)` packs every tile as 2×2.
- `'cellRect and height'`: `cellRect(2,3,1,3,338)` is `(left: 708, top: 240, width: 338, height: 224)`; `boardHeightFor(11) == 864`; `boardHeightFor(0) == 0`.

- [ ] **Step 2: Run them and see them fail.**
  Run: `flutter test test/features/dashboard/board/board_layout_test.dart test/features/dashboard/board/board_packing_test.dart`
  Expected: FAIL, a compile error that names `board_layout.dart`.
- [ ] **Step 3: Implement both files** to the signatures above.
- [ ] **Step 4: Run them and see them pass.**
  Run: the same command.
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board/board_layout.dart lib/features/dashboard/board/board_packing.dart test/features/dashboard/board/board_layout_test.dart test/features/dashboard/board/board_packing_test.dart
git -C $WT commit -m "feat: board model and packing for the widget dashboard" -m "Versioned tolerant JSON that keeps unknown tiles and compares configs deeply, the designed default of spec 4.3, and a row flow that never goes back: up to 4 lanes, wider lanes beyond, last tile of a row widens below 4 lanes." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Board controller with the v1 migration (not wired)

**Branch:** `feat/board-04-controller` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/board_controller.dart`
- Test: `test/features/dashboard/board/board_controller_test.dart`

**Interfaces:**
- Consumes: `BoardLayout`, `BoardTile`, `TileSpan` and `designedSpan` (Task 3). Also `DashboardLayout.fromJson`, `.visible`, `.isDefault` and `DashboardLayoutController.storageKey` (`'dashboard_sections_v1'`).
- Produces:

```dart
final boardTileTypeIdsProvider = Provider<Set<String>>((ref) => const {'core', 'autonomy', 'recap', 'projects'}); // Task 5 derives it from the registry
class BoardController extends StateNotifier<BoardLayout> {
  static const storageKey = 'dashboard_board_v2';
  static const writeDelay = Duration(milliseconds: 400);
  BoardController({required Set<String> available, Duration delay = writeDelay, DateTime Function() now = DateTime.now});
  Set<String> get available;
  bool get loaded;          // true once the stored layout was read, or found absent or corrupt
  Future<void> get ready;   // completes when loaded turns true; never errors
  void move(int from, int to); void moveBy(String id, int delta); void moveBefore(String id, String targetId);
  void resize(String id, TileSpan span); void remove(String id);
  String add(String type, {TileSpan? span, bool multiInstance = false});
  void setConfig(String id, Map<String, Object?> config);
  void reset();            // BoardLayout.defaults(available), written at once (after ready, like flush)
  Future<void> flush();    // awaits ready, then cancels the timer and writes a pending change now
}
final boardControllerProvider = StateNotifierProvider<BoardController, BoardLayout>(
  (ref) => BoardController(available: ref.read(boardTileTypeIdsProvider)));
final boardReadyProvider = FutureProvider<void>((ref) => ref.watch(boardControllerProvider.notifier).ready);
```

- The state starts as `BoardLayout.defaults(available)`, and `_load()` runs in the constructor. The load order is:
  1. a v2 string that `tryFromJson` accepts;
  2. otherwise v1 through `DashboardLayout.fromJson`, then `fromV1(v1.visible.map((s) => s.id).toList(), v1IsDefault: v1.isDefault, available: available)`;
  3. otherwise the defaults.
  - Corrupt v2 counts as absent, and corrupt v1 means the defaults.
- **Loading never writes.** The v1 key is never written or removed.
- **Nothing is written before the stored layout has been read.**
  - Each mutator is an operation `BoardLayout Function(BoardLayout)`.
  - While `!loaded`, a mutator **only queues**: it appends the operation to a pending list, and changes neither `state` nor the timer.
  - Once `loaded`, a mutator applies the operation to `state` and (re)arms one `Timer(delay, _write)`.
  - `flush()` first awaits `ready`, then cancels the timer and writes when a change is pending. `reset()` writes the same way.
  - `dispose()` cancels the timer. After the load it writes a pending state at once (unawaited, in a try/catch); before the load it writes nothing, so a quit during the read never overwrites the saved v2. A read that ends after `dispose()` sets no state (`if (!mounted) return`), and `ready` still completes.
- **A change made before the load is replayed, not guarded** (spec §5 notes this deviation).
  - The load sets `state = pending.fold(loadedLayout, (l, op) => op(l))`. When the list was not empty, it arms the write.
  - The v1 controller's `_touched` guard would instead save «defaults minus the change» over the saved v2.
- `add` returns the id it used. Its span defaults to `designedSpan(type)`.
  - Single instance: the id is `type`. A type already on the board is a no-op that returns `type`.
  - Multi instance: the id is `'$type-${now().microsecondsSinceEpoch}'`. When that is taken, append `-2`, `-3`, … until the id is free.

- [ ] **Step 1: Write the failing tests.**
  - Use plain `test()` with `SharedPreferences.setMockInitialValues`. Build with `delay: const Duration(milliseconds: 20)` and wait with `await Future<void>.delayed(const Duration(milliseconds: 40))`.
  - `ids(c)` is `c.state.tiles.map((t) => t.id).toList()`, and `all = {'core','autonomy','recap','projects'}`.
- `'nothing on disk → defaults; nothing written'`: after `await c.ready`, ids are `[core, projects, autonomy, recap]`. After 40 ms the v2 key is still null.
- `'the default v1 on disk → designed default; v1 untouched, v2 not written'`: the v1 key holds `jsonEncode(const DashboardLayout().toJson())`. After `ready` and 40 ms, the ids equal the defaults, the v1 string is byte-identical, and v2 is null.
- `'a customised v1 → same types and order, default spans; hidden off the board; ribbon folds into the core'`: v1 `{'order':['projects','ribbon','core','recap','autonomy'],'hidden':['autonomy']}` gives ids `[projects, core, recap]` with spans `4×5, 1×3, 2×2`.
- `'a saved v2 wins over v1'`: v1 `{'order':['projects','core','recap','autonomy','ribbon'],'hidden':[]}`, and v2 `{'version':2,'tiles':[{'id':'recap','type':'recap','span':{'w':2,'h':2}}]}`. The ids are `[recap]`.
- `'corrupt v2 → as if absent'`: v2 `'{not json'` with no v1 gives the defaults, and `loaded` is true.
- `'a change before the load is replayed on the saved layout'`:
  - v2 holds `[core, projects, autonomy]`, with no recap;
  - call `remove('core')` right after construction, before `ready`;
  - after `await c.ready`, ids are `[projects, autonomy]` (no core, and **still no recap**);
  - after 40 ms the v2 key decodes to the same two ids.
- `'loaded turns true when the read ends'`: `c.loaded` is false right after construction and true after `await c.ready`.
- `'a flush before ready waits for the load and leaves the saved v2 intact'`: v2 holds `[core, projects, autonomy]`; call `c.flush()` right after construction, with no change, and await it. `c.loaded` is true and the v2 string is byte-identical.
- `'dispose before the load writes nothing'`: v2 holds `[core, projects, autonomy]`; `remove('core')` and `c.dispose()` right after construction, then `await pumpEventQueue()`. The v2 string is byte-identical.
- The remaining tests start with `await c.ready`:
- `'writes are debounced'`: `moveBy('core', 1)` then `remove('recap')` within the delay leave the v2 key null. After 40 ms it holds `[projects, core, autonomy]`.
- `'flush writes now'`: `remove('recap')`, then `await c.flush()`. The v2 key lacks recap before the delay has passed.
- `'dispose flushes a pending write'`: `remove('recap')`, then `c.dispose()`, then `await pumpEventQueue()`. The v2 key lacks recap.
- `'writeDelay is 400 ms'`: `expect(BoardController.writeDelay, const Duration(milliseconds: 400))`. A documented limit: this only re-reads the constant; `'writes are debounced'` covers the behaviour.
- `'add: single instance once; multi instance gets new ids'`, with `now: () => DateTime.fromMicrosecondsSinceEpoch(42)`:
  - `add('core')` returns `'core'` and leaves the layout unchanged;
  - `add('news', multiInstance: true)` returns `'news-42'`;
  - a second call returns `'news-42-2'`;
  - both tiles are present, with span `2×4`.

- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/board_controller_test.dart`
  Expected: FAIL, a compile error that names `BoardController`.
- [ ] **Step 3: Implement `board_controller.dart`** to the Interfaces block, with the replay list and the id suffix rule above.
- [ ] **Step 4: Run and see PASS.**
  Run: the same command.
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board/board_controller.dart test/features/dashboard/board/board_controller_test.dart
git -C $WT commit -m "feat: persist the board layout and migrate from the v1 sections" -m "dashboard_board_v2 with corrupt-data fallback and a 400 ms write debounce; changes made before the load are replayed on the saved layout instead of overwriting it; v1 is read, never written, so going back stays safe." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Registry and grid replace the two columns

**Branch:** `feat/board-05-grid` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

Four commits: A fixes a contrast bug, B is a refactor with no visual change, C adds the grid, and D brings the old widgets the tiles host to the board's type, colours and icons.

**Files:**
- A. Modify: `lib/features/dashboard/widgets/hud/day_recap_strip.dart`, in `DayRecapStrip.build`: the reason-line `Text` uses `HudTheme.amber` when `failed > 0`; danger stays on the icon and the border (the local `accent`). Test: `test/features/dashboard/day_recap_strip_test.dart`.
- B. Modify:
  - `lib/features/dashboard/widgets/hud/autonomy_dial.dart`, `AutonomyDial`: add `final bool framed` (default `true`); when `false`, `build` has no container and no 'AUTONOMIA' label.
  - `lib/features/dashboard/widgets/hud/day_recap_strip.dart`, `DayRecapStrip`: the same `framed` parameter (no `Container` decoration when `false`).
  - `lib/features/dashboard/widgets/hud/projects_panel.dart`, `_ProjectsPanelState` (`_rescan` and `build`):
    - extract `ProjectsActions({required bool detachable, required bool compact})`, holding the count, «Nuovo progetto», «Cartelle dei progetti», «Rileggi» and «Stacca», with the existing `detachable` gating; `compact` folds all but the count into one ⋯ menu;
    - extract `ProjectsBody({required bool detachable})`, holding `CreationGhostRow` and the existing `when(...)`;
    - add two top-level functions:
      - `void rescanProjects(WidgetRef ref)` re-reads the project list only: it invalidates `workspaceProjectsProvider`. It runs on a return to the window (`AppLifecycleListener.onResume`) and when a folder vanished (Task 10). On Linux `onResume` fires on every return to the window, so it must never start `du` or `git`.
      - `void refreshProjects(WidgetRef ref)` is «Rileggi»: `rescanProjects(ref)`, then every per-card cache. It has none yet; Tasks 7, 8, 12 and 13 add `projectCanRunProvider`, `projectCardIdentityProvider`, `projectSizeProvider` and `projectGitFactsProvider` here, never to `rescanProjects`.
    - `ProjectsPanel` composes these pieces and keeps its behaviour: its lifecycle listener calls `rescanProjects`, and its «Rileggi» button calls `refreshProjects`.
  - Tests: `autonomy_dial_test.dart`, `day_recap_strip_test.dart`.
- C. Create: `lib/features/dashboard/board/tile_registry.dart`, `tile_frame.dart`, `board_grid.dart`, `tiles/autonomy_tile.dart`, `tiles/recap_tile.dart`, `tiles/projects_tile.dart`.
- C. Modify:
  - `tiles/core_tile.dart`: it moves into `TileFrame`, sizes the sphere from its constraints, and takes over the ribbon's mood and ear;
  - `board_controller.dart`: `boardTileTypeIdsProvider` becomes `Provider((ref) => ref.watch(tileRegistryProvider).ids)`;
  - `widgets/hud/jarvis_dashboard.dart`: `JarvisDashboard.build` becomes `ref.watch(systemHealthWatchProvider); return const BoardGrid();`, and `build0`, `column`, `_isLeading` and `_StatusRibbon` are deleted;
  - `widgets/hud/customize_dashboard_sheet.dart`, `CustomizeDashboardSheet`: it works on v2;
  - `test/features/dashboard/hud_palette_guard_test.dart`: add a recursive scan of `lib/features/dashboard/board` to the `files` list in `main()`, plus a sanity line that `files` contains `board_grid.dart`;
  - `test/features/dashboard/dashboard_fakes.dart`: see Interfaces;
  - `dashboard_agents_badge_test.dart` (all three tests) and `dashboard_mcp_startup_test.dart`: put `...projectOverrides()` first in each override list.
- C. Rewrite: every test in `test/features/dashboard/jarvis_dashboard_test.dart` (keep `_UnavailableAmbient` and `_StaticMetrics`), and `customize_dashboard_sheet_test.dart`.
- C. Create tests: `test/features/dashboard/board/tile_registry_test.dart`, `tile_matrix_test.dart`, `board_grid_test.dart`, `board_guards_test.dart`.
- D. Modify (spec §3, §4.5 and §9.6: the old panels lose spaced capitals and Material icons when they become widgets; no text in danger, indigo or violet):
  - `lib/features/dashboard/widgets/hud/ambient_ear.dart`, `AmbientEar.build`: sentence-case labels in an allowed text colour, `AppIcons` (table in Step D3);
  - `lib/features/dashboard/widgets/hud/heard_strip.dart`, `HeardStrip.build`: `Icons.forum_outlined` → `AppIcons.chat`, `Icons.send` → `AppIcons.send`;
  - `lib/features/dashboard/widgets/hud/day_recap_strip.dart`, `DayRecapStrip.build`: the reason line is `HudTheme.ok` when `allClear`, else `HudTheme.amber` (coral and danger leave the text); icons `AppIcons.checkCircle`, `AppIcons.history`, `AppIcons.chevronRight`;
  - `lib/features/dashboard/widgets/hud/autonomy_dial.dart`: `_PowerSaveRow`'s icons become `AppIcons.powerSave` and `AppIcons.glow`; `_Segment`'s unselected label goes from `Colors.white54` (0.54) to white 0.60;
  - `lib/core/theme/app_icons.dart`: add `chat = LucideIcons.messageSquare`, `micOff = LucideIcons.micOff`, `speech = LucideIcons.speech`, `powerSave = LucideIcons.leaf` and `glow = LucideIcons.sparkles`;
  - tests: `ambient_ear_test.dart` (the labels and `find.byIcon` targets), `heard_strip_test.dart` (`Icons.send` → `AppIcons.send`, `Icons.forum_outlined` → `AppIcons.chat`), `day_recap_strip_test.dart` (`Icons.check_circle_outline` → `AppIcons.checkCircle`).
  - Inner uppercase labels that the tile title now repeats go: 'AUTONOMIA' already left with `framed: false` (B), and «CORE ONLINE» left with `_StatusRibbon` (C).

**Interfaces:**
- Consumes: Tasks 2-4, that is `packBoard`, `lanesFor`, `laneWidthFor`, `cellRect`, `boardHeightFor`, `boardControllerProvider`, `boardReadyProvider` and `CoreTile`.
- Produces in `dashboard_fakes.dart`:
  - `List<Override> projectOverrides({List<WorkspaceProject> projects = kFakeProjects})`. It overrides `workspaceProjectsProvider` and `projectCommandRunnerProvider.overrideWithValue((_) async => '')`. Tasks 7 and 10 add their process and disk seams here; Task 13 moves those seams into `projectProcessOverrides()`.
  - `const Set<String> kBaseTileIds = {'core', 'projects', 'autonomy', 'recap'}` and `TileRegistry registryOf(Set<String> ids)`, which keeps the `builtInTileTypes` whose id is in `ids`, in registry order. Tests that pin the four-tile default use `boardOverrides(registry: registryOf(kBaseTileIds))`, so the tiles that Tasks 10 and 11 add to the registry never change them.
  - `List<Override> boardOverrides({List<WorkspaceProject> projects = kFakeProjects, JarvisPresence presence = kIdlePresence, Stream<double>? level, TileRegistry? registry})`. It is `...projectOverrides(projects: projects)` plus:
    - `jarvisPresenceProvider`;
    - `ambientLevelProvider`, default `Stream.value(0.0)`;
    - `ambientListeningProvider` → `FixedAmbient(ref, AmbientState.off)` (copied from heard_strip_test);
    - `dayRecapProvider` → `const DayRecap(total: 0, passed: 0, withConditions: 0, blocked: 0, failed: 0, unclassified: 0)`;
    - `agentRunsProvider.overrideWithValue(const [])`;
    - `backgroundAgentQueueProvider` → `memAgentQueue()`;
    - the optional `tileRegistryProvider`.
  - `dashboardShellOverrides` becomes `[...boardOverrides(projects: projects, presence: presence), ...]` followed by the prototype's shell-only entries.
- Produces in `lib/`:

```dart
typedef TileBuilder = Widget Function(BuildContext context, BoardTile tile);
typedef TileSettingsBuilder = Widget Function(BuildContext context, BoardTile tile, ValueChanged<Map<String, Object?>> onChanged);
@immutable class TileType { const TileType({required this.id, required this.label, required this.icon, required this.defaultSpan,
  required this.minSpan, required this.maxSpan, this.removable = true, this.multiInstance = false, required this.builder, this.settingsBuilder});
  TileSpan clamp(TileSpan span); }   // inside min..max and at most 4 lanes
class TileRegistry { const TileRegistry(this.types); final List<TileType> types; TileType? byId(String id); Set<String> get ids; }
final List<TileType> builtInTileTypes; // core, autonomy, recap, projects (Task 10 puts lastProject first, Task 11 adds quickActions after core)
final tileRegistryProvider = Provider<TileRegistry>((ref) => TileRegistry(builtInTileTypes));
class TileFrame extends StatelessWidget { const TileFrame({super.key, required this.title, this.icon, this.leading, this.trailing,
  this.lit = false, this.onTap, required this.child});
  static const titleKey = ValueKey('tile.title'); static final Color titleColor /* white 0.92 */; static final Color glassColor /* HudTheme.panel 0.55 */; }
class UnavailableTile extends StatelessWidget { const UnavailableTile({super.key, required this.tile}); }
class BoardGrid extends ConsumerWidget { const BoardGrid({super.key}); }
class AutonomyTile / RecapTile extends ConsumerWidget (const, no args); class ProjectsTile extends ConsumerStatefulWidget { const ProjectsTile({super.key, required this.tile}); }
void rescanProjects(WidgetRef ref);   // projects_panel.dart (commit B): the project list only; on resume and when a folder vanished
void refreshProjects(WidgetRef ref);  // projects_panel.dart (commit B): «Rileggi»; rescanProjects + every per-card cache (later tasks add theirs here)
```

Registry values (spec §6; the spans the spec leaves open are marked *):

| id | label | icon | default | min | max |
|---|---|---|---|---|---|
| `core` | Core | `AppIcons.radar` | 1×3 | 1×3 | 3×5 |
| `autonomy` | Autonomia | `AppIcons.slidersHorizontal` | 1×3 | 1×3* | 2×4* |
| `recap` | Riepilogo del giorno | `AppIcons.history` | 2×2 | 2×2 (spec §6.5) | 4×3* |
| `projects` | Progetti | `AppIcons.folder` | 4×5 | 2×4 | **4×10** (spec 6×10, capped at 4 lanes) |

All types are `removable: true`; the Core is removable by spec §5.

The values the tests pin (the rest is the implementer's choice inside Global Constraints):
- **`TileFrame`.**
  - Surface: radius 16; `glassColor` is `HudTheme.panel` at 0.55; at rest a white 0.07 border.
  - When `lit`: a 1 px `HudTheme.accent` border and `BoxShadow(color: HudTheme.accentGlow.withValues(alpha: 0.10), blurRadius: 24)`.
  - Title: `Text(key: titleKey, maxLines: 1, overflow: ellipsis)`, 14/w600 in `titleColor`, after `leading ?? Icon(icon)`.
  - The child takes the remaining height. `onTap` wraps the frame in an `InkWell` with radius 16.
- **`UnavailableTile`.** It is titled «Widget non disponibile», with the body «Lo tengo da parte: una versione più recente dell'app sa disegnarlo.»
- **`BoardGrid`.**
  - Until `boardReadyProvider` has a value, it returns `const SizedBox.shrink()`.
  - Inside a `LayoutBuilder`, W = `maxWidth - 40` and `lanes = lanesFor(W)`.
  - Spans: `spanOf: (t) => registry.byId(t.type)?.clamp(t.span) ?? t.span.clampTo(min: TileSpan(1,1), max: TileSpan(4,10))`.
  - The scroll padding is `EdgeInsets.fromLTRB(20, 8, 20, 24)` and the height is `boardHeightFor(rows)`.
  - Each tile is an `AnimatedPositioned(key: ValueKey('tile.<id>'), duration: Duration.zero)`; Task 6 gives edit mode a duration. Inside it: `FocusTraversalOrder(NumericFocusOrder(index))` inside one `FocusTraversalGroup(policy: OrderedTraversalPolicy())`, then a `RepaintBoundary`, then the builder (or `UnavailableTile`).
  - An empty layout shows «La plancia è vuota: aggiungi un widget.» with an `OutlinedButton` «Personalizza plancia» that calls `showCustomizeDashboardSheet`.
- **Core.**
  - A 9 px mood dot: idle indigo, thinking violet, alert amber. It is a dot, not text.
  - Titles: «Core online» / «Core al lavoro» / «Attenzione».
  - Trailing `AmbientEar(compact: width < 420)`, where `width` is the tile's own width: the ear drops its label before the title can be cut. A one-lane Core is 336 px wide at 1080 px (3 lanes) and 338 px at 1440 px, which is where it stands beside «Ultimo progetto» from Task 10.
  - Sphere `JarvisCore(size: min(maxWidth, maxHeight - 44).clamp(64, 240))`, keeping the Semantics button and the tap.
  - Presence line: maxLines 2. `HeardStrip` sits in a `Flexible` scroll.
- **Autonomy** is `AutonomyDial(framed: false)` in a scroll. **Recap** shows «Nessun lavoro degli agenti oggi» when empty, else `DayRecapStrip(framed: false)`.
- **Projects** is `TileFrame(title: 'Progetti', trailing: ProjectsActions(detachable: true, compact: width < 400), child: ProjectsBody(detachable: true) in a scroll)`, plus `AppLifecycleListener(onResume: () => rescanProjects(ref))`: a return to the window re-reads the list only. «Rileggi» inside `ProjectsActions` calls `refreshProjects`.
- **Sheet v2** («Personalizza plancia»).
  - «Ripristina» is enabled when `layout != BoardLayout.defaults(available)`.
  - Help text: «Trascina per riordinare, spegni per togliere un widget dalla plancia: resta qui sotto, da riaccendere. Ctrl+/ mostra le scorciatoie da tastiera.»
  - Rows: a `ReorderableListView` of `ListTile(key: ValueKey(id), leading: Icon(type.icon), title: type.label or «Widget non disponibile», subtitle: '${span}', trailing: Switch + drag handle)`.
  - Then «Non sulla plancia», with one row per single-instance registry type that is off the board.
  - Every switch, reorder and «Ripristina» calls `flush()` right after its mutator.

Known interim: until Tasks 10-11 land, row 0 at 4 lanes holds the Core alone.

- [ ] **Step A1: Write the failing test** in `day_recap_strip_test.dart`: `'a failed run's reason line is amber, not danger'`. Use the fixture of `'quando qualcosa è andato storto, dice anche perché'` and expect `tester.widget<Text>(find.text(recap.reasonLine)).style!.color == HudTheme.amber`.
- [ ] **Step A2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/day_recap_strip_test.dart`
  Expected: FAIL in that test, `Expected: Color(…f59e0b…)` against the danger colour.
- [ ] **Step A3: Implement:** the reason line's `color: HudTheme.amber` when `recap.failed > 0`, else `accent`.
- [ ] **Step A4: Run and see PASS.**
  Run: the same command.
  Expected: `All tests passed!`
- [ ] **Step A5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/widgets/hud/day_recap_strip.dart test/features/dashboard/day_recap_strip_test.dart
git -C $WT commit -m "fix: the recap's reason line is amber, not danger" -m "Danger as text on glass measures 3.77:1; the icon and the border keep it." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step B1: Write the failing tests.**
  - `autonomy_dial_test.dart`: `'framed: false drops the frame and the label'`. With `AutonomyDial(framed: false)`, `find.text('AUTONOMIA')` finds nothing.
  - `day_recap_strip_test.dart`: `'framed: false drops the frame'`. With the failed fixture, no `Container` has a `BoxDecoration` with a non-null `border`.
- [ ] **Step B2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/autonomy_dial_test.dart test/features/dashboard/day_recap_strip_test.dart`
  Expected: FAIL, a compile error `No named parameter with the name 'framed'`.
- [ ] **Step B3: Implement** the two `framed` parameters, and extract `ProjectsActions`, `ProjectsBody`, `rescanProjects` and `refreshProjects` as listed in Files B.
- [ ] **Step B4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/autonomy_dial_test.dart test/features/dashboard/day_recap_strip_test.dart test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/projects_window_test.dart`
  Expected: `All tests passed!`
- [ ] **Step B5: Check the PNGs.** Run the Task 2 Step 5 command with `png-t5b`. Expected: `cmp` prints nothing.
- [ ] **Step B6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/widgets/hud test/features/dashboard/autonomy_dial_test.dart test/features/dashboard/day_recap_strip_test.dart
git -C $WT commit -m "refactor: let the old panels live without their frame" -m "AutonomyDial and DayRecapStrip gain framed:false, ProjectsPanel splits into ProjectsActions and ProjectsBody, so tiles can host them; rescanProjects (the list, on resume) and refreshProjects («Rileggi», list plus per-card caches) are shared; no visual change." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step C1: Write the failing tests.**

`tile_registry_test.dart`:
- `'built-in types: ids, labels, spans'`:
  - a table `const expected = {'core': ('Core', '1×3', '1×3', '3×5'), 'autonomy': (…), 'recap': (…), 'projects': ('Progetti', '4×5', '2×4', '4×10')}`, with the values from the registry table above;
  - expect `builtInTileTypes.map((t) => t.id)` to equal `expected.keys` in order, and each label and span `toString()` to match.
  - Tasks 10 and 11 add their rows.
- `'default spans equal the designed board'`: for every `t` in `builtInTileTypes`, `t.defaultSpan == designedSpan(t.id)`.
- `'clamp: inside min and max, at most 4 lanes'`: core `TileSpan(4, 9)` becomes `3×5`, and projects `TileSpan(6, 10)` becomes `4×10`.
- `'every built-in is removable'`.
- `'the controller sees the registry ids'`: `container.read(boardTileTypeIdsProvider)` equals `builtInTileTypes.map((t) => t.id).toSet()`.

`tile_matrix_test.dart`:
- Loop: for every `type` in `builtInTileTypes`, every `w` in `minSpan.w..min(maxSpan.w, 4)` and every `h` in `minSpan.h..maxSpan.h`, at lane widths `[260, 460]`. Add a forced `w = 1` at lane width 280 (the one-lane board of a 320 px window) when `minSpan.w > 1`: the packing gives every tile one lane there, whatever its minimum.
- Each case pumps `ProviderScope(overrides: boardOverrides(), child: MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: w*lw+(w-1)*16, height: h*64+(h-1)*16, child: type.builder(ctx, BoardTile(id: type.id, type: type.id, span: TileSpan(w, h))))))))`.
- Every case expects `tester.takeException()` to be null.
- The allowed spans (spec §7) also expect `tester.renderObject<RenderParagraph>(find.byKey(TileFrame.titleKey)).didExceedMaxLines` to be false. The forced `w = 1` cases check exceptions only: in the box-glyph test font every glyph is 1 em, so «Riepilogo del giorno» alone is 20 × 14 = 280 px, wider than any frame can give it at 280 (with the real font it is about half that).
- Name each case `'${type.id} ${w}×$h at ${lw}px'`.
- Plus `core` at 1×3 and 260 px with a long presence line and a `HeardEntry`, as in heard_strip_test.

`board_grid_test.dart` (pump `JarvisDashboard` with `boardOverrides()` and `SharedPreferences.setMockInitialValues({})`, then one `pump()`):
- `'the board fits at 320, 560, 768, 1079, 1100, 1280×720 and 1440×900'`: use a height of 900 when only the width is given. No exceptions.
- `'tiles stand where the packing puts them at 1440×900'`:
  - `getTopLeft(tile.core) == Offset(20, 8)`, `tile.projects == Offset(20, 248)`, `tile.autonomy == Offset(20, 648)` and `tile.recap == Offset(374, 648)`;
  - `getSize(tile.core) == Size(338, 224)`.
- `'nothing is drawn before the layout is read, then the saved layout at once'`:
  - v2 holds `[projects 4×5, core 1×3]`;
  - right after `pumpWidget`, `find.byKey(ValueKey('tile.core'))` finds nothing;
  - after one `pump()`, `getTopLeft(tile.projects) == Offset(20, 8)` and `getTopLeft(tile.core) == Offset(20, 408)`.
- `'a lane change does not animate'`: at 1440 wide and again after resizing to 1100, every `AnimatedPositioned.duration == Duration.zero`.
- `'a level tick rebuilds only the Core'`:
  - the registry has counting fakes for autonomy, recap and projects (each builder increments a counter and returns a `SizedBox`) plus the real core;
  - push 0.3, then 0.8 through `level`;
  - the counters are unchanged after the first frame, and `JarvisCore.level == 0.8`.
- `'removing the Core keeps the health watch'`: prefs v2 holds `[projects, recap]`, and `systemHealthWatchProvider.overrideWith((ref) { watched++; })`. Expect `watched == 1`, and `find.byType(JarvisCore)` to find nothing.
- `'an unknown type shows «Widget non disponibile» and stays in the layout'`: v2 with `type: 'weather'`.
- `'keyboard order is list order'`: the `NumericFocusOrder.order` values, read in tile order, are `0, 1, …, n-1`. Keep it generic, so later tiles need no update.
- `'an empty board says what to do'`: v2 `{'version':2,'tiles':[]}` shows «La plancia è vuota: aggiungi un widget.».

`board_guards_test.dart` (scans `lib/features/dashboard/board` recursively):
- `'board files use AppIcons (Lucide)'`: no `\bIcons\.` (copy the `material` RegExp and the per-file test loop of `test/features/settings/settings_icon_family_test.dart`).
- `'board text is never danger, indigo or violet'`:
  - look inside `TextStyle(` and `.copyWith(` bodies, found with the bracket walk of `test/core/theme/text_contrast_guard_test.dart` (the `depth` counter that runs from each `styleCall` match to its closing parenthesis);
  - there is no match for `(?<!onColor\()HudTheme\.(danger|indigo|violet)\b`.
- `'tile titles read at AA on the glass'`: `contrastRatio(Color.alphaBlend(TileFrame.titleColor, Color.alphaBlend(TileFrame.glassColor, HudTheme.background)), Color.alphaBlend(TileFrame.glassColor, HudTheme.background)) >= wcagAaRatio`.

`jarvis_dashboard_test.dart` rewrite (keep `_UnavailableAmbient`). Every test starts its overrides with `...boardOverrides()`:
- test 1 expects `'Core online'`;
- test 2 is unchanged (the Core is a Semantics button);
- test 3 at 560×900: no exception, and the presence line found once;
- test 4 at 1080×900, mood thinking, with `_UnavailableAmbient` (the longest ear label) and prefs v2 `{'version':2,'tiles':[{'id':'core','type':'core','span':{'w':1,'h':3}},{'id':'recap','type':'recap','span':{'w':2,'h':2}}]}`. At 3 lanes the row is full, so nothing widens and the Core is one lane, 336 px: the width it has beside «Ultimo progetto» from Task 10. Expect the `TileFrame.titleKey` paragraph «Core al lavoro» not truncated, and `tester.widget<AmbientEar>(find.byType(AmbientEar)).compact` true. So the test exercises the one-lane Core from the start, and it keeps passing when Tasks 10 and 11 change the default board.

`customize_dashboard_sheet_test.dart` rewrite, as one test `'a switch takes a tile off the board; it waits under «Non sulla plancia»; Ripristina brings the default back; the Core can be removed too'`. It uses `boardOverrides(registry: registryOf(kBaseTileIds))`, so Tasks 10 and 11 never need to edit it:
1. Empty prefs; open the sheet over `JarvisDashboard`. The rows read `Core, Progetti, Autonomia, Riepilogo del giorno`, and «Ripristina» is disabled.
2. Switch off «Riepilogo del giorno»:
   - `container.read(boardControllerProvider).byId('recap')` is null;
   - after one `pump()` the v2 key already lacks recap;
   - «Riepilogo del giorno» is listed under «Non sulla plancia»;
   - «Ripristina» is enabled.
3. Switch off «Core»: `byId('core')` is null.
4. Tap «Ripristina»: the ids are `[core, projects, autonomy, recap]`.

- [ ] **Step C2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart`
  Expected: FAIL, a compile error that names `TileRegistry`.
- [ ] **Step C3: Implement** the Files C list to the Interfaces and the pinned values. Delete `_StatusRibbon` and the 380 px rail.
- [ ] **Step C4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart test/features/dashboard/hud_palette_guard_test.dart test/features/dashboard/dashboard_layout_test.dart test/features/dashboard/autonomy_dial_test.dart test/features/dashboard/day_recap_strip_test.dart test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart`
  Expected: `All tests passed!`
- [ ] **Step C5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t5 && DASHBOARD_PNG=$SCRATCH/png-t5 flutter test test/features/dashboard/dashboard_png_test.dart`. Open the 1440×900 and 375×812 images and check for: a Core tile with its mood title, no 380 px rail, and the projects tile spanning 4 lanes.
- [ ] **Step C6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board lib/features/dashboard/widgets/hud/jarvis_dashboard.dart lib/features/dashboard/widgets/hud/customize_dashboard_sheet.dart test/features/dashboard
git -C $WT commit -m "feat: the dashboard becomes a packed grid of widgets" -m "Tile registry, common frame and a lane grid replace the hard-coded two columns; the grid waits for the saved layout instead of sliding tiles in, the status ribbon folds into the Core, the Core can be removed, the customise sheet edits the v2 layout, and the palette/icon/text-colour guards now cover board/." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step D1: Write the failing tests.**
  - `ambient_ear_test.dart`:
    - every `find.text` on a label switches to its sentence-case text from the table in Step D3, and `find.byIcon(Icons.mic)` / `find.byIcon(Icons.mic_off)` become `AppIcons.mic` / `AppIcons.micOff`;
    - add `'labels are sentence case in an allowed text colour'`: in the off, unavailable and answering states the label `Text` is «Orecchio spento» in white 0.60, «Nessun microfono» in `HudTheme.amber`, and «Rispondo» in `HudTheme.violetSoft`, with `letterSpacing` null.
  - `heard_strip_test.dart`: `Icons.send` → `AppIcons.send` and `Icons.forum_outlined` → `AppIcons.chat` in every finder.
  - `day_recap_strip_test.dart`: `Icons.check_circle_outline` → `AppIcons.checkCircle`.
- [ ] **Step D2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/ambient_ear_test.dart test/features/dashboard/heard_strip_test.dart test/features/dashboard/day_recap_strip_test.dart`
  Expected: FAIL, a compile error that names `AppIcons.micOff` (or `AppIcons.chat`).
- [ ] **Step D3: Implement** the Files D list. The ear's label is 12 / w600 with no letter spacing; the icon keeps its state colour (icons are not text), and the label takes its text colour from this table:

| State | Label | Text colour | Icon |
|---|---|---|---|
| listening, phone source, no phone yet | «In attesa del telefono» | `HudTheme.violetSoft` | `AppIcons.smartphone` |
| listening | «Ascolto dal telefono» / «In ascolto» | `HudTheme.accentGlow` (ember) | `AppIcons.smartphone` / `AppIcons.mic` |
| answering | «Rispondo» | `HudTheme.violetSoft` | `AppIcons.audio` |
| engaged | «Parla pure» | `HudTheme.accentGlow` (ember) | `AppIcons.speech` |
| unavailable | «Telefono non collegato» / «Nessun microfono» | `HudTheme.amber` | `AppIcons.micOff` |
| off | «Orecchio spento» | white 0.60 | `AppIcons.micOff` |

- [ ] **Step D4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/ambient_ear_test.dart test/features/dashboard/heard_strip_test.dart test/features/dashboard/day_recap_strip_test.dart test/features/dashboard/autonomy_dial_test.dart test/features/dashboard/power_save_test.dart test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/board/ test/core/theme/text_contrast_guard_test.dart test/features/dashboard/hud_palette_guard_test.dart`
  Expected: `All tests passed!`
- [ ] **Step D5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t5d && DASHBOARD_PNG=$SCRATCH/png-t5d flutter test test/features/dashboard/dashboard_png_test.dart`. Open the 1440×900 image: the ear reads «Orecchio spento» in sentence case, and the Core, Autonomia and Riepilogo tiles show Lucide glyphs only.
- [ ] **Step D6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/widgets/hud/ambient_ear.dart lib/features/dashboard/widgets/hud/heard_strip.dart lib/features/dashboard/widgets/hud/day_recap_strip.dart lib/features/dashboard/widgets/hud/autonomy_dial.dart lib/core/theme/app_icons.dart test/features/dashboard/ambient_ear_test.dart test/features/dashboard/heard_strip_test.dart test/features/dashboard/day_recap_strip_test.dart
git -C $WT commit -m "style: the widgets inside the tiles speak in sentence case with Lucide icons" -m "Spec 3, 4.5 and 9.6: the ear's labels lose the spaced capitals and the indigo and violet text, the recap's reason line leaves coral and danger, and the hosted icons move to AppIcons, now that these old panels live inside board tiles." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Edit mode

**Branch:** `feat/board-06-edit` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/board_edit.dart`
- Modify: `lib/features/dashboard/board/board_controller.dart`. Add `boardEditModeProvider`. In `boardControllerProvider`, add `ref.listen<bool>(boardEditModeProvider, (was, on) { if (was == true && !on) controller.flush(); })`. This one place covers «Fine», Esc and opening the chat.
- Modify: `lib/features/dashboard/board/board_grid.dart`:
  - in edit mode each tile becomes `DragTarget<String>` → `Stack[ExcludeFocus(child: IgnorePointer(child: tile)), TileEditChrome]`;
  - `AnimatedPositioned.duration` is `edit && !reduce ? 220 ms (Curves.easeOutCubic) : Duration.zero`, where `reduce = MediaQuery.disableAnimationsOf(context) || powerSaveEnabled`;
  - `AddTileSlot` fills every `packing.holes` entry, plus one 1×1 slot after the last row;
  - in edit mode the grid height is `boardHeightFor(rows + 1)`, so that trailing slot lies inside the `Stack` and takes taps (below 4 lanes there are no holes, and it is the only slot); outside edit mode it stays `boardHeightFor(rows)`;
  - an unknown type gets `TileEditChrome(type: null)` over its `UnavailableTile`;
  - the empty state's `OutlinedButton` turns edit mode on and opens the catalogue (`showTileCatalogue`).
- Modify: `lib/features/dashboard/widgets/hud/jarvis_dashboard.dart`. Build `Column[if (edit) const BoardEditBar(), const Expanded(child: BoardGrid())]`.
- Modify: `lib/features/dashboard/dashboard_screen.dart`, in `_DashboardScreenState`:
  - in `build`, next to `ref.listen(chatOverlayRequestProvider, …)`, add `ref.listen(boardEditModeProvider, (_, on) { if (on) setState(() { _currentIndex = NavigationService.tabDashboard; _chatOpen = false; }); })`;
  - the `closeChat:` binding of `dashboardShortcuts(...)` first exits edit mode and returns;
  - the `customize:` binding sets edit mode instead of calling `showCustomizeDashboardSheet`;
  - `_openChat` sets edit mode to false.
- Modify: `lib/core/widgets/app_sidebar.dart`, the `_Row` labelled «Personalizza plancia» in `AppSidebar` (a `ConsumerWidget`). It runs `_close(context); ref.read(boardEditModeProvider.notifier).state = true;`. Drop the sheet import.
- Modify: `lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart`, the `Esc` entry of `dashboardShortcutList`. Its action becomes `'Esci dalla modifica della plancia o dalla conversazione'`.
- Modify: `lib/core/theme/app_icons.dart`. Add `grip = LucideIcons.gripHorizontal` and `resize = LucideIcons.moveDiagonal2`.
- Modify: `test/features/dashboard/dashboard_png_test.dart`. Add the scenario `modifica`, whose `prepare` sets `boardEditModeProvider` to true.
- Test: `test/features/dashboard/board/board_edit_test.dart`, `test/features/dashboard/dashboard_edit_shortcuts_test.dart`

**Interfaces:**
- Consumes: `boardControllerProvider` (`moveBefore`, `moveBy`, `resize`, `remove`, `add`, `setConfig`, `reset`, `flush`), `TileType.settingsBuilder` and `clamp`, the `packBoard` holes, and `showCustomizeDashboardSheet`.
- Produces:

```dart
// board_controller.dart
final boardEditModeProvider = StateProvider<bool>((ref) => false);
// board_edit.dart
class BoardEditBar extends ConsumerWidget { const BoardEditBar({super.key}); }  // «Aggiungi widget» · «Elenco» · «Ripristina» · «Fine»
class TileEditChrome extends ConsumerWidget { const TileEditChrome({super.key, required this.tile, required this.type, required this.lanes, required this.laneWidth});
  final BoardTile tile; final TileType? type; /* null: a type this build does not know */ final int lanes; final double laneWidth; }
class AddTileSlot extends StatelessWidget { const AddTileSlot({super.key}); } // «+ Aggiungi»
Future<void> showTileCatalogue(BuildContext context);
Future<TileSpan?> showTileSizeDialog(BuildContext context, {required TileType type, required TileSpan current, required int lanes});
TileSpan snapSpan({required double width, required double height, required double laneWidth, required TileType type, required int lanes});
```

- **`snapSpan`.**
  - `w = ((width + 16) / (laneWidth + 16)).round()` and `h = ((height + 16) / 80).round()`.
  - Then `w` is clamped to `[min(type.minSpan.w, lanes), min(type.maxSpan.w, lanes)]`, and `h` to `[type.minSpan.h, type.maxSpan.h]`.
  - At fewer than 4 lanes, the reduced width is what gets saved (spec §5).
- **`TileEditChrome`.**
  - **Unknown type** (`type == null`, spec §5 keeps such tiles): the header reads «Widget non disponibile» and can be dragged; the ⋯ menu offers only «Sposta prima», «Sposta dopo» and «Rimuovi»; there is no corner, no «Dimensione…» and no «Impostazioni…» (`snapSpan` and the size dialog need a `TileType`).
  - **Header:** a 40 px strip (`AppIcons.grip`, the type label, ⋯) wrapped in `Draggable<String>(data: tile.id)`, keyed `ValueKey('board.drag.<id>')`. Its feedback is a 0.9-opacity frame with the label. A drop on another tile calls `moveBefore(dragged, target)`.
  - **Corner:** a 24 px handle at the bottom right (`AppIcons.resize`, key `ValueKey('board.resize.<id>')`).
    - It is a `RawGestureDetector` with an `EagerGestureRecognizer`, around a `Listener` (`onPointerMove` grows a local size; `onPointerUp` calls `resize(id, snapSpan(...))`; `onPointerCancel` drops it).
    - The eager recognizer wins the arena on pointer down, so the board's vertical scroll never takes a touch resize. A `GestureDetector` pan would lose: its touch slop is 36 px, against the scroll view's 18 px.
  - **Menu:** a ⋯ `PopupMenuButton` (key `ValueKey('board.menu.<id>')`, tooltip «Opzioni del widget») offers:
    - «Sposta prima» and «Sposta dopo»;
    - «Dimensione…»;
    - «Impostazioni…», only when `settingsBuilder != null`; it opens a dialog that writes through `setConfig`;
    - «Rimuovi», when `removable`.
    - Every menu, dialog and catalogue action calls `flush()` right after its mutator. Drags and corner resizes stay debounced.
- **Size dialog.** Two steppers, «Larghezza: N corsie» and «Altezza: N righe», bounded as in `snapSpan`. The width stepper is disabled when `lanes < type.minSpan.w`. Buttons: «Annulla» and «Applica».
- **Edit bar.**
  - Hint: «Trascina l'intestazione per spostare, l'angolo per ridimensionare.» (12, white 0.60).
  - «Elenco» opens `showCustomizeDashboardSheet`, «Ripristina» calls `reset()`, and «Fine» turns edit mode off.
- **Catalogue sheet.**
  - Title: «Aggiungi widget».
  - It lists the registry types not on the board, plus every `multiInstance` type, each as icon, label and «${defaultSpan}».
  - A tap calls `add(type.id, span: type.defaultSpan, multiInstance: type.multiInstance)`, then `flush()`, and closes the sheet.
- **The board's empty state:** its `OutlinedButton` now turns edit mode on and opens the catalogue.

- [ ] **Step 1: Write the failing tests.**

`board_edit_test.dart` (`JarvisDashboard` with `boardOverrides(registry: registryOf(kBaseTileIds))`, edit mode on, 1440×900; the tiles are core, projects, autonomy and recap, whatever Tasks 10 and 11 later add to the registry, so those tasks need no edit here):
- `'snapSpan snaps to cells'`. At laneWidth 338:
  - width 692 gives w 2, 860 gives 2, and 880 gives 3;
  - height 224 gives h 3, and 300 gives 4;
  - core at width 1400 is clamped to 3;
  - projects at lanes 3 with w 4 gives 3.
- `'the bar offers Aggiungi widget, Elenco, Ripristina, Fine; Fine leaves'`.
- `'dragging a header onto another tile moves it there'`: `tester.drag(find.byKey(ValueKey('board.drag.autonomy')), …)` to the centre of `tile.core`. The ids become `[autonomy, core, projects, recap]`.
- `'dragging the corner resizes in cell steps'`: `board.resize.projects` by `Offset(-708, 0)` gives the span `2×5`.
- `'a vertical corner drag resizes; the board does not take it'`: `tester.drag` (touch, the default) on `board.resize.projects` by `Offset(0, 160)` gives the span `4×7`.
- `'at 3 lanes a resize saves the reduced width'` (1100×760): projects resized to w 3 is saved as `3×5`.
- `'the ⋯ menu moves, resizes and removes from the keyboard'`:
  - «Sposta prima» on recap gives `[core, projects, recap, autonomy]`;
  - «Dimensione…», then + width, then «Applica» gives recap `3×2`;
  - «Rimuovi» takes recap off the board.
- `'menu actions and leaving edit mode write at once; drags wait'`:
  - «Rimuovi» on recap: after one `pump()`, the v2 key lacks recap;
  - then resize projects to `2×5` by the corner: after `pump(Duration(milliseconds: 100))`, the v2 key still says `4×5`;
  - tap «Fine»: after one `pump()`, the v2 key says `2×5`.
- `'Impostazioni… appears only for types with settings'`: use a fake registry type with a `settingsBuilder`.
- `'a hole offers «+ Aggiungi», which lists what is not on the board'`: remove autonomy, tap the first «+ Aggiungi», and the sheet lists «Autonomia». A tap adds it at the end.
- `'in edit mode a tile's own buttons fire neither by pointer nor by keyboard'` (Review Focus 5):
  - a fake tile type whose builder is `KeyedSubtree(key: ValueKey('fake.tile'), child: TextButton(onPressed: () => presses++, …))`;
  - tap it: `presses == 0`;
  - press Tab 40 times; after each, `FocusManager.instance.primaryFocus?.context` is not inside `find.byKey(ValueKey('fake.tile'))`;
  - press Enter: still `presses == 0`.
- `'tiles animate only in edit mode, never with reduced motion'`:
  - with edit off, every `AnimatedPositioned.duration` is zero;
  - with edit on, it is 220 ms;
  - with edit on under `MediaQuery(data: MediaQueryData(disableAnimations: true))`, it is zero.
- `'at 1100×760 the slot after the last row is reachable'` (3 lanes, so no holes): remove autonomy through its ⋯ menu, `ensureVisible` the «+ Aggiungi» slot, and tap it. The catalogue opens and lists «Autonomia». Without the extra edit-mode row the slot would sit below the `Stack` and the tap would miss.
- `'an unknown tile can be moved and removed, nothing else'`: prefs v2 holds `core` and `{'id':'weather-1','type':'weather'}`. `board.drag.weather-1` exists and `board.resize.weather-1` does not; its ⋯ menu lists «Sposta prima», «Sposta dopo» and «Rimuovi», and neither «Dimensione…» nor «Impostazioni…»; «Rimuovi» takes it off the board.
- `'the empty board opens edit mode and the catalogue'`: edit mode off, prefs v2 `{'version':2,'tiles':[]}`. Tap the empty state's `OutlinedButton`: `container.read(boardEditModeProvider)` is true and the sheet «Aggiungi widget» is shown.

`dashboard_edit_shortcuts_test.dart` (`DashboardScreen` with `dashboardShellOverrides()`, bounded pumps):
- `'Ctrl+Shift+P closes the chat and opens edit mode; Esc leaves edit mode before anything else'`:
  - Ctrl+L opens the chat;
  - Ctrl+Shift+P shows `find.text('Fine')`, and there is no `ChatWorkspace`;
  - Esc makes `find.text('Fine')` find nothing, while the board is still shown.
- `'opening the chat leaves edit mode'`: with edit on, bump `chatOverlayRequestProvider`. `container.read(boardEditModeProvider)` is false.
- `'the sidebar «Personalizza plancia» enters edit mode'`: Ctrl+B, then tap «Personalizza plancia». «Fine» is visible.

- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/board_edit_test.dart test/features/dashboard/dashboard_edit_shortcuts_test.dart`
  Expected: FAIL, a compile error that names `boardEditModeProvider`.
- [ ] **Step 3: Implement** `board_edit.dart` and the listed modifications, to the Interfaces.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/dashboard_edit_shortcuts_test.dart test/features/dashboard/dashboard_shortcuts_test.dart test/features/dashboard/shell_layout_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/core/widgets/app_sidebar_test.dart`
  Expected: `All tests passed!`
- [ ] **Step 5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t6 && DASHBOARD_PNG=$SCRATCH/png-t6 flutter test test/features/dashboard/dashboard_png_test.dart`. Open `dashboard-modifica-1440x900.png`: the grips, corners and ⋯ are visible, and there is a «+ Aggiungi» slot in the row-0 hole.
- [ ] **Step 6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board lib/features/dashboard/widgets/hud/jarvis_dashboard.dart lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart lib/features/dashboard/dashboard_screen.dart lib/core/widgets/app_sidebar.dart lib/core/theme/app_icons.dart test/features/dashboard
git -C $WT commit -m "feat: edit the dashboard in place" -m "Ctrl+Shift+P and «Personalizza plancia» open an edit mode: drag headers to move, corners to resize in cell steps (touch too), a keyboard menu per widget, a catalogue to add; tiles stay out of focus while editing, menu actions and leaving edit mode save at once, Esc first leaves edit mode; the old sheet stays as «Elenco»." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: «Avvia» on a card only when the project can run

**Branch:** `feat/board-07-can-run` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/providers/project_can_run_provider.dart`
- Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart`, the «Avvia» `IconButton` (tooltip `'Avvia'`) in `_ProjectCard.build`. Show it only when `ref.watch(projectCanRunProvider(project.path)).valueOrNull == true`. `refreshProjects` («Rileggi») also does `ref.invalidate(projectCanRunProvider)`; `rescanProjects` (the resume path) does not.
- Modify: `test/features/dashboard/dashboard_fakes.dart`. `projectOverrides` gains `projectCanRunCheckProvider.overrideWithValue((_) => true)`.
- Test: `test/features/dashboard/project_can_run_provider_test.dart`

**Interfaces (Produces):**

```dart
final projectCanRunCheckProvider = Provider<bool Function(String path)>((ref) => ProjectRunner.canRun);
/// Cached per path (not autoDispose); the sync reads run in a Timer event via Future(() => …), never inside a build.
final projectCanRunProvider = FutureProvider.family<bool, String>(
  (ref, path) => Future(() => ref.read(projectCanRunCheckProvider)(path)));
```

- [ ] **Step 1: Write the failing tests.**
- `'the check never runs inside the read'`: with a counting check, `container.read(projectCanRunProvider('/p'))` leaves `calls == 0`. Then `await container.read(projectCanRunProvider('/p').future)` gives `calls == 1`.
- `'cached: two reads, one check'`: two `await …future` give `calls == 1`.
- `'Rileggi clears it'`: `container.invalidate(projectCanRunProvider)` (what `refreshProjects` does), then a read, gives `calls == 2`.
- `'a card offers Avvia only when the project can run'`:
  - use `ProjectsPanel` with projects `/ws/runs` (check true) and `/ws/static` (check false), expand it and pump. Its overrides start with `...boardOverrides(projects: …)`, then the check; so the Task 13 cards later find their activity, clock and queue fakes and this test changes only by finder;
  - `find.byTooltip('Avvia')` finds one widget, a descendant of the card that contains `'runs'`.
- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/project_can_run_provider_test.dart`
  Expected: FAIL, a compile error that names `projectCanRunProvider`.
- [ ] **Step 3: Implement** the two providers as written above, and gate the button.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/project_can_run_provider_test.dart test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/projects_window_test.dart test/features/dashboard/board/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart test/features/dashboard/dashboard_edit_shortcuts_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart`
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/providers/project_can_run_provider.dart lib/features/dashboard/widgets/hud/projects_panel.dart test/features/dashboard
git -C $WT commit -m "fix: show «Avvia» on a project card only when it can run" -m "The card auto-ran an echo for projects without a run command; canRun reads the disk, so it is cached per path and computed outside build." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: Project logos on cards

**Branch:** `feat/board-08-logos` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/providers/project_card_identity_provider.dart`
- Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart`, the 34 px `Icons.flutter_dash` box in `_ProjectCard.build`. Replace it with `ProjectLogo(projectPath: project.path, identity: ref.watch(projectCardIdentityProvider(project.path)).valueOrNull, size: 34)`.
- Modify: the same file, `openProjectDetail`. Capture `ProviderScope.containerOf(context, listen: false)` before the push, and when the route pops, `container.invalidate(projectCardIdentityProvider(project.path))`. `refreshProjects` («Rileggi») invalidates the whole family; `rescanProjects` does not.
- Test: `test/features/dashboard/project_card_identity_provider_test.dart`

**Interfaces (Produces):**

```dart
/// Cards' identity: read once per path off the build (projectIdentityProvider reads identity.json inside build).
final projectCardIdentityProvider = FutureProvider.family<ProjectIdentity?, String>(
  (ref, path) => Future(() => ref.read(projectIdentityServiceProvider).load(path)));
```

- [ ] **Step 1: Write the failing tests.** Use `_CountingIdentity extends ProjectIdentityService`, which overrides `load`.
- `'reads off the build: no load during the read, one after'`: `loads == 0` after `container.read(...)`, and `loads == 1` after `await …future`.
- `'cached per path'`: two awaits on `/a` and one on `/b` give `loads == 2`.
- `'every card shows a ProjectLogo, none shows flutter_dash'`: pump `ProjectsPanel` (expanded) with `...boardOverrides()` first, then the `_CountingIdentity` override, as in Task 7. `find.byType(ProjectLogo)` finds 2 widgets, and `find.byIcon(Icons.flutter_dash)` finds nothing.
- `'a project identity reaches its card'`: the fake returns `ProjectIdentity.defaults(name: 'rete7', primary: BrandColor('#F4634E'))` for `/ws/rete7`, so `tester.widget<ProjectLogo>(...).identity?.name == 'rete7'`.
- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/project_card_identity_provider_test.dart`
  Expected: FAIL, a compile error that names `projectCardIdentityProvider`.
- [ ] **Step 3: Implement** the provider as written above, the logo in the card, and the invalidation on pop.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/project_card_identity_provider_test.dart test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/projects_window_test.dart test/features/dashboard/board/`
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/providers/project_card_identity_provider.dart lib/features/dashboard/widgets/hud/projects_panel.dart test/features/dashboard/project_card_identity_provider_test.dart
git -C $WT commit -m "feat: project cards show the project's logo" -m "Every card had the same flutter_dash glyph; the Kit identity is read once per path off the build and refreshed on rescan or when the project page closes." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: Recent projects and `lastProjectProvider`

**Branch:** `feat/board-09-recent` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/providers/recent_projects.dart`, `lib/features/dashboard/providers/last_project.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart`, the `addPostFrameCallback` in `_ProjectDetailScreenState.initState`. As its first line, call `ref.read(recentProjectsProvider.notifier).stamp(project.path)`.
- Modify: `test/features/dashboard/dashboard_fakes.dart`. `boardOverrides` gains:
  - `runClockProvider.overrideWith((ref) => Stream.value(kBoardNow))`;
  - `usageLedgerProvider.overrideWithValue(MemUsageLedger(const []))`, where `class MemUsageLedger implements UsageLedger` is added to the fakes;
  - `recentProjectsProvider.overrideWith((ref) => RecentProjectsController(now: () => kBoardNow))`.
- Test: `test/features/dashboard/recent_projects_test.dart` and `test/features/dashboard/last_project_test.dart`, plus one test in `test/features/dashboard/project_detail_screen_test.dart`.

**Interfaces (Produces):**

```dart
// recent_projects.dart
enum RecentWhy { opened, picked }     // json 'opened' | 'picked'; unknown → opened
class RecentProject { const RecentProject({required this.path, required this.at, required this.why});
  final String path; final DateTime at; final RecentWhy why; }
class RecentProjectsController extends StateNotifier<List<RecentProject>> {   // newest first, one entry per path
  static const storageKey = 'recent_projects_v1'; static const maxEntries = 20;
  RecentProjectsController({DateTime Function() now = DateTime.now});
  Future<void> get ready;
  Future<void> stamp(String path, {RecentWhy why = RecentWhy.opened}); }       // moves path to the front, caps at 20, writes at once; prefs errors swallowed
final recentProjectsProvider = StateNotifierProvider<RecentProjectsController, List<RecentProject>>((ref) => RecentProjectsController());

// last_project.dart
enum ActivityKind { opened, chat, agentTask, agentRun }
class ProjectActivity { const ProjectActivity({required this.path, required this.at, required this.kind, this.title,
  this.working = false, this.taskStatus, this.verdict});
  final String path; final DateTime at; final ActivityKind kind; final String? title; final bool working;
  final TaskStatus? taskStatus; final RunVerdict? verdict; /* == and hashCode over every field */ }
Map<String, ProjectActivity> latestActivity({required List<WorkspaceProject> projects, required List<RecentProject> visits,
  required List<UsageRecord> usage, required List<BackgroundTask> tasks, required List<AgentRunInfo> runs});
class LastProject { const LastProject({required this.project, this.activity, required this.working, required this.lit, required this.recents});
  final WorkspaceProject project; final ProjectActivity? activity; // null when the project was only picked
  final bool working; final bool lit; final List<WorkspaceProject> recents; }   // recents: up to 4, newest first, without project
LastProject? pickLastProject({required List<WorkspaceProject> projects, required List<RecentProject> visits,
  required List<UsageRecord> usage, required List<BackgroundTask> tasks, required List<AgentRunInfo> runs, required DateTime now});
String leftOffLine(ProjectActivity a, {required DateTime now});
String formatLeftOffWhen(DateTime at, {required DateTime now});
String activityLabel(ProjectActivity a, {required DateTime now});
AgentRunInfo? lastRunIn(List<AgentRunInfo> runs, String projectPath);   // non-container runs within the path; the one with the latest endedAt
final projectActivityProvider = Provider<Map<String, ProjectActivity>>(...);    // watches workspaceProjectsProvider.valueOrNull ?? [], recents, usageRecordsProvider, backgroundAgentQueueProvider.tasks, agentRunsProvider
final lastProjectProvider = Provider<LastProject?>(...);                        // also watches runClockProvider for now
```

Recent projects:
- Storage: `jsonEncode([{'path', 'at': local ISO 8601, 'why'}])`. An entry without a path is dropped.
- **The load merges, it never skips.** Saved entries plus stamps made before the load are kept, one per path (the newer `at` wins), newest first, capped at 20. The result is written when there were early stamps.

Activity rules:
- Only paths in `projects` count. Per path, the latest event wins, and a working task always wins.
- Sources:
  - an `opened` visit gives `opened`;
  - a `UsageRecord` with `project == path` and `source` of `chat` or `inline` gives `chat`. `background` usage belongs to the task, which is counted below;
  - a `BackgroundTask` with `projectPath == path` gives `agentTask`:
    - `at = finishedAt ?? startedAt ?? createdAt`;
    - `working = queued || running`;
    - `title` is the prompt's first line, cut to 48 characters with `…`;
    - `verdict = outcome?.verdict`;
  - an `AgentRunInfo` that is not a container, whose `root` or `project` is the path or inside it (`p.posix.isWithin`), gives `agentRun` at `endedAt`. The getter already falls back to `startedAt`.
- **A `picked` visit is not an activity.** It only orders projects and turns the light off. So a pick never makes the line say «Aperto».
- **Last project:** a working project comes first. Then projects are ordered by the later of `activity.at` and their latest visit (opened or picked).
- **Light:** `lit = working || a task of the path is needsInput || a task finished or a run ended after the latest visit of that path`. When no visit is recorded, only an end within 24 h of `now` counts. Spec §6.1 names only «working» and «finished since you looked»; a task waiting for the user is work too («L'agente aspetta te»), so it lights the tile as well.
- **Times:** `formatLeftOffWhen` and `formatRunAgo` read `at.toLocal()` (Review Focus 1).
- Cards rebuild only for their own path: `ref.watch(projectActivityProvider.select((m) => m[path]))`. That is why `ProjectActivity` has `==`.

Copy (exact):
- `leftOffLine`, for an `agentTask` by status (T is the title):
  - running: `L'agente sta lavorando a «T»`;
  - queued: `«T» è in coda per l'agente`;
  - needsInput: `L'agente aspetta te su «T»`;
  - completed: `L'agente ha finito «T»`, plus `' · esecuzione ' + verdict.label` when there is a verdict;
  - failed or cancelled: `L'agente si è fermato su «T»`;
  - interrupted: `«T» si è interrotto quando l'app si è chiusa`.
- `leftOffLine` for the other kinds:
  - `agentRun`: `Ultima esecuzione dell'agente: ${verdict.label}`, or `Ultima esecuzione dell'agente ${formatRunAgo}`;
  - `chat`: `Ultimo messaggio in chat ${formatRunAgo}`;
  - `opened`: `Aperto ${formatRunAgo}`.
- `formatLeftOffWhen` (on local time): under 60 min it is `formatRelativeTime`; earlier the same day, `oggi alle HH:MM`; the day before, `ieri alle HH:MM`; anything older, `formatRunAgo`.
- `activityLabel`: `aperto ${formatRunAgo}`, `in chat ${…}`, or `agente ${…}`.

- [ ] **Step 1: Write the failing tests.**

`recent_projects_test.dart` (mock prefs; `now` reads from a scripted list):
- `'stamp moves a path to the front, once'`: stamp `/a` at 09:00, `/b` at 09:10, and `/a` again at 09:20. The paths are `['/a','/b']`, and `first.at` is 09:20.
- `'keeps at most 20'`: stamping `/p0` … `/p20` leaves 20 entries, with `/p20` first and `/p1` last.
- `'round-trips through prefs'`: stamp `/a` with `why: picked` at `DateTime(2026, 10, 26, 9, 30)`. A second controller over the same prefs, after `ready`, holds exactly `('/a', 2026-10-26 09:30, picked)`.
- `'a corrupt value starts empty'`: the stored value `'[{'` gives `[]` and nothing throws.
- `'a stamp before the load is merged with what was saved'`:
  - prefs hold `[{'path':'/b','at':'2026-10-25T09:00:00.000','why':'opened'}]`;
  - stamp `/a` right after construction;
  - after `ready`, the paths are `['/a','/b']`, and the stored JSON lists both.
- `'unknown why reads as opened; an entry without a path is dropped'`.

`last_project_test.dart` (projects A `/ws/a`, B `/ws/b`, C `/ws/c`; `now = DateTime(2026, 10, 26, 10)`):
- `'the latest real event wins'`:
  - visits: A opened at `2026-10-25 23:40`, and `/ws/gone` opened at `2026-10-26 09:00` (not in projects);
  - usage: B, `source: 'chat'`, at `2026-10-25 20:00`;
  - tasks: C completed, `finishedAt 2026-10-26 08:00`, prompt `'M9 gamepad'`;
  - result: `last.project.path == '/ws/c'`, `leftOffLine(last.activity!) == 'L'agente ha finito «M9 gamepad»'`, `recents` paths `['/ws/a', '/ws/b']`, and `lit == true` (no visit to C, and it ended 2 h ago).
- `'a visited project no longer on disk is skipped'` (Review Focus 2): with only the `/ws/gone` visit and A's chat, the result is A.
- `'an agent working wins and lights the tile'`: add an A task with status running and `startedAt 09:30`. The result is A, with `working == true`, `lit == true`, and a line that starts with `L'agente sta lavorando a`.
- `'needsInput lights and says the agent waits'`: only a B task, needsInput, prompt `'Rivedi il piano'`, `startedAt 09:00`, plus a B pick at 09:50. The line is `'L'agente aspetta te su «Rivedi il piano»'` and `lit == true`.
- `'interrupted and failed say so'`: an interrupted C task gives `'«M9 gamepad» si è interrotto quando l'app si è chiusa'`; a failed one gives `'L'agente si è fermato su «M9 gamepad»'`.
- `'a visit after the task ends turns the light off'`: the first fixture plus a C visit opened at 09:00 gives `lit == false`.
- `'a pick reorders and turns the light off but never says «Aperto»'`:
  - A usage with `source: 'inline'` at 08:00, B opened at 09:00, and an A pick at 09:30;
  - the result is A, and the line is `'Ultimo messaggio in chat 2 h fa'`.
- `'background usage is not a chat'`: a B usage with `source: 'background'` at 09:55 alone. `latestActivity(...)` has no entry for `/ws/b`.
- `'with no visit, only an end in the last 24 h lights'`: a C task alone, completed at `2026-10-24 08:00`, gives `lit == false`.
- `'runs match by root inside the project'`: a run with root `/ws/c/lib` counts for C.
- `'the last run is the one that ended last'`:
  - run X: `startedAt 07:00`, `durationMs` 2 h, passed;
  - run Y: `startedAt 08:00`, `durationMs` 10 min, failed;
  - a container run that started at 09:00;
  - all three rooted at `/ws/c`: `lastRunIn(runs, '/ws/c')` is X.
- `'formatLeftOffWhen'`: `2026-10-25 23:40` gives `'ieri alle 23:40'`; `2026-10-26 09:12` gives `'48 min fa'`; `2026-10-26 08:05` gives `'oggi alle 08:05'`; `2026-10-20 10:00` gives `'6 g fa'`.
- `'UTC instants read as local time'` (Review Focus 1): `formatLeftOffWhen(DateTime(2026, 10, 26, 0, 30).toUtc(), now: now) == 'oggi alle 00:30'`. A documented limit: under `TZ=UTC` this test cannot fail; it guards `toLocal()` only on a machine with another zone (the user's is Europe/Rome).
- `'activityLabel'`: an opened visit at `DateTime(2026, 10, 25, 9)` gives `'aperto ieri'` (`formatRunAgo` says «ieri» only for 24–48 h). A chat at 09:12 gives `'in chat 48 min fa'`.
- `'ProjectActivity compares by value'`: two instances with equal fields are `==` and have the same `hashCode`.
- `'no activity at all → null'`.

`project_detail_screen_test.dart`: `'opening a project page stamps it as recent'`. Use the existing `_fakeGit` and `SharedPreferences.setMockInitialValues({})`, read through `UncontrolledProviderScope`, and expect `container.read(recentProjectsProvider).first.path == proj.path` after `pump()`.

- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/recent_projects_test.dart test/features/dashboard/last_project_test.dart test/features/dashboard/project_detail_screen_test.dart`
  Expected: FAIL, a compile error that names `RecentProjectsController`.
- [ ] **Step 3: Implement** both files to the Interfaces and the rules above, and add the stamp in `ProjectDetailScreen`.
- [ ] **Step 4: Run and see PASS.**
  Run: the same command plus `test/features/dashboard/board/`, `test/features/dashboard/dashboard_panels_test.dart` and `test/features/dashboard/code_map_runs_test.dart` (both open a project page, which now stamps a visit).
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/providers/recent_projects.dart lib/features/dashboard/providers/last_project.dart lib/features/dashboard/screens/project_detail_screen.dart test/features/dashboard
git -C $WT commit -m "feat: remember recent projects and derive the last one" -m "Nothing recorded project visits; recent_projects_v1 is stamped when a project page opens and merged with chat usage, background tasks and agent runs into lastProjectProvider, in local time, skipping folders no longer on disk; a pick reorders without pretending the project was opened." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: The «Ultimo progetto» tile

**Branch:** `feat/board-10-last-project` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/tiles/project_actions.dart`, `lib/features/dashboard/board/tiles/last_project_tile.dart`
- Modify: `lib/features/dashboard/board/tile_registry.dart`. Add `lastProject` as the **first** entry of `builtInTileTypes`.
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart`: add `final String? initialFilePath;` to `ProjectDetailScreen` and its constructor. In `_ProjectDetailScreenState.initState`, when it is set, `_selectedFile = CodeMapBuilder.fileNode(project.path, initialFilePath!)`.
- Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart`, `openProjectDetail`: its signature becomes `openProjectDetail(context, ref, project, {RunTarget? autoRun, String? openFile})`, and it passes `initialFilePath: openFile`.
- No icon change: `AppIcons.chat` already exists (Task 5 D).
- Modify: `test/features/dashboard/dashboard_fakes.dart`.
  - `projectOverrides` gains: `projectFolderOpenerProvider.overrideWithValue((_) {})`, `projectDirExistsProvider.overrideWithValue((_) async => true)`, `projectPageOpenerProvider.overrideWithValue(` a no-op `)`, and `recentlyModifiedProjectsProvider.overrideWith((ref) async => modified)`, with the parameter `List<WorkspaceProject> modified = const []`.
  - `boardOverrides` gains `LastProject? last`. It overrides `lastProjectProvider` only when `last` is given; otherwise the real provider runs on the fakes.
- Modify: `test/features/dashboard/board/tile_registry_test.dart`. Add the row `'lastProject': ('Ultimo progetto', '2×3', '2×3', '4×4')` first.
- Modify: `test/features/dashboard/board/board_grid_test.dart`. The 1440×900 placements become lastProject (20, 8), core (728, 8), projects (20, 248), autonomy (20, 648) and recap (374, 648).
- Test: `test/features/dashboard/board/last_project_tile_test.dart`, plus one test in `project_detail_screen_test.dart`.
- No edit to `customize_dashboard_sheet_test.dart`, `board_edit_test.dart` or `jarvis_dashboard_test.dart`: the first two pin the four-tile registry (`registryOf(kBaseTileIds)`), and test 4 of the third seeds its own one-lane Core layout (Task 5).

**Interfaces:**
- Consumes:
  - from Task 9: `lastProjectProvider`, `LastProject` (its `const` constructor builds the test fixture), `ActivityKind`, `leftOffLine`, `formatLeftOffWhen`, and `recentProjectsProvider.notifier.stamp(path, why: RecentWhy.picked)`;
  - `projectCanRunProvider` (Task 7) and `projectCardIdentityProvider` (Task 8);
  - `openProjectDetail` (above), `rescanProjects` (Task 5: the list only), `requestChatScope(ref.read, path)` and `chatOverlayRequestProvider`;
  - `backgroundAgentQueueProvider.notifier.enqueue(prompt, projectPath:)` and `showAgentsSheet(context)`;
  - `CodeGraphScreen(projectPath:, projectName:)` (it pops with a file path or null), `runClockProvider` and `NewProjectWizard.show(context)`.
- Produces:

```dart
typedef ProjectPageOpener = void Function(BuildContext context, WidgetRef ref, WorkspaceProject project, {RunTarget? autoRun, String? openFile});
final projectPageOpenerProvider = Provider<ProjectPageOpener>((ref) => openProjectDetail);
final projectFolderOpenerProvider = Provider<void Function(String path)>(
  (ref) => (path) => ShellService().executeCommand('xdg-open ${shellQuote(path)}'));
final projectDirExistsProvider = Provider<Future<bool> Function(String path)>((ref) => (path) => Directory(path).exists());
final recentlyModifiedProjectsProvider = FutureProvider<List<WorkspaceProject>>(...);
  // top 3 by the latest of `await FileStat.stat` on the folder, '<path>/.git/index' and '<path>/.git/logs/HEAD' (missing ones skipped)
abstract final class ProjectActions {
  static Future<bool> ensureExists(BuildContext context, WidgetRef ref, WorkspaceProject p);
    // false → rescanProjects(ref) (the list, not the per-card caches) + SnackBar «La cartella di «${p.name}» non c'è più: ho riletto i progetti.»
  static Future<void> open(BuildContext context, WidgetRef ref, WorkspaceProject p, {bool agentInProgress = false}); // page, then showAgentsSheet when agentInProgress
  static Future<void> run(BuildContext context, WidgetRef ref, WorkspaceProject p);      // page with autoRun: RunTarget.linux: the tile never owns a process
  static Future<void> chat(BuildContext context, WidgetRef ref, WorkspaceProject p);     // requestChatScope + chatOverlayRequestProvider++
  static Future<String?> enqueueAgent(BuildContext context, WidgetRef ref, WorkspaceProject p, String prompt); // trimmed empty → null, no enqueue
  static Future<void> openFolder(BuildContext context, WidgetRef ref, WorkspaceProject p);
  static Future<void> openGraph(BuildContext context, WidgetRef ref, WorkspaceProject p); // a file it returns → the page with openFile
}
class LastProjectTile extends ConsumerStatefulWidget { const LastProjectTile({super.key}); }
```

- Every `ProjectActions` method awaits `ensureExists` first (Review Focus 2).
- Spec §4.4.2 says «Apri» opens the project «sul compito dell'agente, se ce n'è uno in corso lì». The tile passes `agentInProgress` when `activity?.kind == ActivityKind.agentTask` and `taskStatus` is queued, running or needsInput.
- The registry row is `TileType(id: 'lastProject', label: 'Ultimo progetto', icon: AppIcons.folderOpen, defaultSpan: TileSpan(2,3), minSpan: TileSpan(2,3), maxSpan: TileSpan(4,4))`.

Content of the tile:
- **Frame.** `TileFrame(title: 'Ultimo progetto', lit: last.lit, onTap: stamp picked for last.project)`. Below the title the body is one `SingleChildScrollView`, so the minimum span (2×3 at 260 px lanes: 536 × 224) and the one-lane board never overflow.
- **Header.** `ProjectLogo` 48 sits over a wash of `identity.primary.color` at alpha 0.16 (decoration only, never text). Next to it is the name (28/w600/1.15, maxLines 1).
- **Lines below the name:**
  - `'${kind.displayName} · ${formatLeftOffWhen(activity.at, now)}'` (only the kind when `activity` is null);
  - the description, in 2 lines;
  - the left-off line, which is absent when `activity` is null and violetSoft while `working`.
- **Buttons.**
  - The one `FilledButton` is «Apri», with background `HudTheme.accent` and foreground `onColor(HudTheme.accent)`.
  - The `TextButton.icon`s are «Avvia» (only when canRun), «Chat», «Agente», «Cartella» and «Grafo».
  - When the body's `maxWidth < 600`, the secondary buttons become `IconButton`s with tooltips («Avvia», «Chat», «Agente», «Cartella», «Grafo»; 40 px targets), so at 536 px the row never needs the ~700 px its labels take in the test font.
- **Agente.** It swaps the button row for `TextField(key: ValueKey('lastProject.agentField'), hintText: "Cosa deve fare l'agente in ${name}?")`. Enter calls `enqueueAgent` and shows the SnackBar «Accodato per l'agente: ${name}». Esc closes the field.
- **Recents.** Up to 4 chips (radius 10, a 16 px logo and the name). A tap stamps `picked`.
- **States:**
  - while projects load: «Leggo i progetti…»;
  - no last project: «Apri un progetto e lo ritrovi qui», plus chips from `recentlyModifiedProjectsProvider`;
  - no projects at all: «Nessun progetto ancora: creane uno (Ctrl+N)» and «Nuovo progetto».

- [ ] **Step 1: Write the failing tests.**
  - The fixture `last` is: `project` rete7 `/ws/rete7`; `activity` an `agentTask`, `completed`, at `2026-10-25 23:40`, title `'M9 gamepad'`; `recents` verdeurbano.
  - Page and folder openers are recorders.
  - Unless a test says otherwise, the tile sits in a 692 × 304 box (2×4 at 1440 px: at least 600 wide, so the secondary buttons are text buttons), and a test calls `ensureVisible` before tapping inside the scrolling body.
- `'below 600 px the secondary buttons are icons'`: in a 536 × 224 box (the minimum span), `find.byTooltip('Chat')` finds one widget, `find.text('Chat')` finds nothing, «Apri» is still the one `FilledButton`, and no exception is thrown.
- `'name big, kind and when, where you left off'`: `find.text('rete7')` has fontSize 28. `find.text('Flutter · ieri alle 23:40')` and `find.text('L'agente ha finito «M9 gamepad»')` are found.
- `'Apri is the one filled button; Avvia only when the project can run'`: there is one `FilledButton`, with the text «Apri». With the check false, `find.text('Avvia')` finds nothing.
- `'Apri opens the page; with the agent at work there, the agents sheet too'`:
  - the recorder gets `/ws/rete7` with `autoRun == null`, and `find.byType(BackgroundAgentsPanel)` finds nothing;
  - with an activity whose `taskStatus` is running, after one `pump()` it finds one.
- `'Avvia opens the page with autoRun linux'`: the recorder gets `autoRun == RunTarget.linux`.
- `'a folder deleted meanwhile: no page, a rescan, a SnackBar'`:
  - `projectDirExistsProvider` returns false;
  - after a tap on «Apri», the recorder is empty;
  - the SnackBar reads «La cartella di «rete7» non c'è più: ho riletto i progetti.»;
  - the `workspaceProjectsProvider` override has been called twice.
- `'Chat scopes the chat to the project and opens it'`: `container.read(activeProjectProvider) == '/ws/rete7'`, and `chatOverlayRequestProvider` has gone up by 1.
- `'Agente queues a background task for the project; an empty prompt does nothing'`:
  - the queue's single task has `projectPath == '/ws/rete7'` and `prompt == 'aggiungi i test'`;
  - submitting `'   '` adds no task, and `ProjectActions.enqueueAgent` returns null.
- `'Cartella opens the folder through the opener'`: the opener is called with `'/ws/rete7'`.
- `'a recent chip makes that project the shown one'`: `recentProjectsProvider.first.path == '/ws/verdeurbano'`, with `why == RecentWhy.picked`.
- `'lit after the agent finishes there; a tap turns it off'`:
  - use the real `lastProjectProvider`, `memAgentQueue(seed: [a completed task for /ws/rete7, finishedAt 2026-10-26 09:00])`, and prefs holding a rete7 visit opened at 08:00;
  - `TileFrame.lit` is true;
  - after a tap on the name, it is false, and `recentProjectsProvider.first.why == RecentWhy.picked`.
- `'a running task stays lit after a tap'`:
  - `memAgentQueue(run: (task, {required onStep, required shouldContinue, required signal, required onTeamProgress}) => Completer<AgentRunResult>().future)`, then `enqueue('M9 gamepad', projectPath: '/ws/rete7')`;
  - lit is true, and the line starts with `L'agente sta lavorando a`;
  - after a tap on the name, it is still lit.
- `'empty: says what to do and offers recently modified projects'`: with `modified: [verdeurbano]`, «Apri un progetto e lo ritrovi qui» and a chip «verdeurbano» are shown.
- `'no projects: points to Ctrl+N'`: with `projects: []`, «Nessun progetto ancora: creane uno (Ctrl+N)» is shown.
- In `project_detail_screen_test.dart`: `'initialFilePath opens the page on that file'`. With `initialFilePath: '${proj.path}/lib/main.dart'`, `find.textContaining('lib/main.dart')` finds widgets after `pump()`. Control: the same page without `initialFilePath`, after the same pumps, finds nothing. If something else on the page already prints that path, narrow both finders to the editor's path header until the control finds nothing.
- The matrix (`tile_matrix_test`) now covers `lastProject`, through `boardOverrides(last: fixture)` as its default: 2×3 to 4×4 at 260 and 460 px, plus the forced one-lane case at 280 px (no exception).

- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/last_project_tile_test.dart test/features/dashboard/project_detail_screen_test.dart`
  Expected: FAIL, a compile error that names `LastProjectTile`.
- [ ] **Step 3: Implement** the two files and the modifications, to the Interfaces.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/project_detail_screen_test.dart test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart`
  Expected: `All tests passed!`
- [ ] **Step 5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t10 && DASHBOARD_PNG=$SCRATCH/png-t10 flutter test test/features/dashboard/dashboard_png_test.dart`. Open `dashboard-predefinito-1440x900.png`, where the empty state shows with the fake data, and `1100x760`.
- [ ] **Step 6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board lib/features/dashboard/screens/project_detail_screen.dart lib/features/dashboard/widgets/hud/projects_panel.dart test/features/dashboard
git -C $WT commit -m "feat: the «Ultimo progetto» widget" -m "The project you were on, where you left off and one gesture back to it (Apri, on the agent's task when one is at work there), with Avvia, Chat, Agente, Cartella, Grafo and the other recent projects; every button checks the folder still exists, and the light means an agent works there or finished since you last looked." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 11: The «Azioni rapide» tile

**Branch:** `feat/board-11-quick-actions` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/board/tiles/quick_actions.dart` (catalogue, availability and shortcut lookup), `lib/features/dashboard/board/tiles/quick_actions_tile.dart` (tile and settings)
- Modify: `lib/features/dashboard/board/tile_registry.dart`. Add `quickActions` after `core`.
- Modify: `test/features/dashboard/board/tile_registry_test.dart`. Add the row `'quickActions': ('Azioni rapide', '1×3', '1×2', '2×4')` after core.
- Modify: `test/features/dashboard/board/board_grid_test.dart`. Add quickActions at (1082, 8).
- Test: `test/features/dashboard/board/quick_actions_test.dart`
- No edit to `customize_dashboard_sheet_test.dart` or `board_edit_test.dart`: both pin the four-tile registry (`registryOf(kBaseTileIds)`, Task 5).

**Interfaces:**
- Consumes: `boardEditModeProvider` (Task 6), `dashboardShortcutList`, `isTabEnabled`, and the entry points in the table below.
- Produces:

```dart
@immutable class QuickAction { const QuickAction({required this.id, required this.label, required this.icon, this.helpAction, this.tab});
  final String id, label; final IconData icon; final String? helpAction; /* the dashboardShortcutList action text */ final int? tab; }
const List<QuickAction> kQuickActions;
const List<String> kDefaultQuickActionIds = ['newProject', 'askCore', 'agents', 'customize', 'shortcuts'];
List<QuickAction> availableQuickActions();                 // drops entries whose tab is not isTabEnabled(tab)
String? shortcutFor(String? helpAction);                    // keys from dashboardShortcutList, or null
void runQuickAction(BuildContext context, WidgetRef ref, QuickAction action);
class QuickActionsTile extends ConsumerWidget { const QuickActionsTile({super.key, required this.tile}); } // config {'actions': [ids]}
```

| id | label | icon | helpAction → keys | does |
|---|---|---|---|---|
| `newProject` | Nuovo progetto | `AppIcons.add` | 'Nuovo progetto' → Ctrl+N | `NewProjectWizard.show(context)` |
| `askCore` | Chiedi al Core | `AppIcons.ai` | 'Scrivi al Core' → Ctrl+K | `ref.read(dockedComposerFocusProvider).requestFocus()` |
| `agents` | Agenti in corso | `AppIcons.agents` | 'Agenti in background' → Ctrl+Shift+A | `showAgentsSheet(context)`; count chip from `activeCount` |
| `projectRoots` | Cartelle dei progetti | `AppIcons.createFolder` | — | `ProjectRootsSheet.show(context)` |
| `customize` | Personalizza plancia | `AppIcons.dashboard` | 'Personalizza plancia' → Ctrl+Shift+P | `boardEditModeProvider` set to true |
| `shortcuts` | Scorciatoie | `AppIcons.keyboard` | 'Queste scorciatoie' → Ctrl+/ | `showShortcutsHelp(context)` |
| `systemMonitor` | Monitor di sistema | `AppIcons.activity` | — | `supportsPanelWindows ? openPanelWindow(PanelWindowArgs(DetachablePanel.monitor))` (on failure the SnackBar «Non ho potuto aprire la finestra: $e») `: pushNamed(AppRoutes.cpuDetail)` |
| `agentRuns` | Esecuzioni degli agenti | `AppIcons.history` | — | `pushNamed(AppRoutes.agentRuns)` |
| `terminal` | Terminale | `AppIcons.terminal` | — (tab 1) | `NavigationService().navigateToTab(context, NavigationService.tabTerminal)` |
| `files` | File | `AppIcons.folder` | — (tab 3) | the same, with `tabFiles` |
| `automations` | Automazioni | `AppIcons.automation` | — (tab 2) | the same, with `tabAutomation` |

- The registry row is `TileType(id: 'quickActions', label: 'Azioni rapide', icon: AppIcons.zap, defaultSpan: TileSpan(1,3), minSpan: TileSpan(1,2), maxSpan: TileSpan(2,4), settingsBuilder: …)`.
- Layout: when `maxWidth < 400`, a `Column` of rows (icon, label, `Spacer`, and a key chip in monospace 12 with radius 6). Otherwise a `Wrap` of buttons. It scrolls when the list does not fit.
- The settings show one `CheckboxListTile` per available action, with the label and the key. Unknown ids in the config are ignored.

- [ ] **Step 1: Write the failing tests.**
- `'every key shown comes from the help sheet'`:
  - for each action with a `helpAction`, `dashboardShortcutList.any((e) => e.action == helpAction)` holds;
  - `shortcutFor` gives `newProject` 'Ctrl+N', `askCore` 'Ctrl+K', `agents` 'Ctrl+Shift+A', `customize` 'Ctrl+Shift+P' and `shortcuts` 'Ctrl+/'.
- `'shelved tabs are not offered'`: with today's flags, `availableQuickActions()` contains none of `terminal`, `files` or `automations`.
- `'the defaults are Nuovo progetto, Chiedi al Core, Agenti in corso, Personalizza plancia, Scorciatoie'`: with an empty config, the tile shows those five labels in that order (by `getTopLeft.dy` at width 260).
- `'narrow in a column, wide in a row'`: at width 260 the labels sit inside a `Column`; at 692, inside a `Wrap`.
- `'Chiedi al Core puts the cursor in the docked composer'`: override `dockedComposerFocusProvider` with a node attached to a test `TextField`, and expect `hasFocus` to be true.
- `'Personalizza plancia enters edit mode'`: `container.read(boardEditModeProvider)` is true.
- `'Agenti in corso shows how many run'`: with a queue whose run never completes and 2 enqueued tasks, the chip text is `'2'`. `memAgentQueue`'s clock advances 1 µs per call (Task 1), so the two tasks get distinct ids; also expect `container.read(backgroundAgentQueueProvider).tasks.map((t) => t.id).toSet().length == 2`.
- `'the settings choose what shows'`: ticking «Monitor di sistema» makes `onChanged` receive `{'actions': ['newProject', 'askCore', 'agents', 'customize', 'shortcuts', 'systemMonitor']}`.
- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/quick_actions_test.dart`
  Expected: FAIL, a compile error that names `kQuickActions`.
- [ ] **Step 3: Implement** both files and the registry row, to the Interfaces and the table.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/dashboard_shortcuts_test.dart test/features/dashboard/customize_dashboard_sheet_test.dart test/features/dashboard/jarvis_dashboard_test.dart`
  Expected: `All tests passed!`
- [ ] **Step 5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t11 && DASHBOARD_PNG=$SCRATCH/png-t11 flutter test test/features/dashboard/dashboard_png_test.dart`. Row 0 at 1440×900 is filled: Ultimo progetto 2×3, Core 1×3, Azioni 1×3.
- [ ] **Step 6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board test/features/dashboard/board
git -C $WT commit -m "feat: the «Azioni rapide» widget" -m "The frequent actions the user picks, each calling its existing entry point and showing the key from the help sheet, so the widget and the sheet cannot disagree; shelved tabs are never offered." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 12: The project size probe

**Branch:** `feat/board-12-size` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

**Files:**
- Create: `lib/features/dashboard/providers/serial_command_queue.dart`, `lib/features/dashboard/providers/project_size_provider.dart`
- Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart`. `refreshProjects` («Rileggi») also does `ref.invalidate(projectSizeProvider)`. `rescanProjects` does not: it runs on every return to the window, and must never rerun `du`.
- Test: `test/features/dashboard/serial_command_queue_test.dart`, `test/features/dashboard/project_size_provider_test.dart`

**Interfaces:**
- Consumes:
  - `projectCommandRunnerProvider` (`lib/features/dashboard/controllers/project_detail_provider.dart`), which is `ShellService().readOutput`: stdout plus stderr;
  - its type `CommandRunner = Future<String> Function(String command)`: import it from `lib/features/dashboard/services/project_git_service.dart`, never the `CommandRunner` of `lib/features/ai_assistant/services/agent_tool_executor.dart` (that one returns `Future<ProcessRunResult>`);
  - `shellQuote` (`lib/core/services/project_kind.dart`) and `formatBytes` (`lib/features/dashboard/controllers/system_metrics_provider.dart`; not the static `SystemMetricsService.formatBytes`).
- Produces:

```dart
// serial_command_queue.dart
class SerialCommandQueue { SerialCommandQueue(CommandRunner run); Future<String> run(String command); }
  // one at a time, in order; a failure does not block the next;
  // a command already waiting or running returns that pending future instead of queueing again
// project_size_provider.dart
String projectSizeCommand(String path) => 'timeout -k 2 20 nice -n 19 ionice -c3 du -sb -- ${shellQuote(path)}';
int? parseDuBytes(String output);   // first line matching ^(\d+)\t (multiLine); else null
final projectSizeQueueProvider = Provider<SerialCommandQueue>((ref) => SerialCommandQueue(ref.watch(projectCommandRunnerProvider)));
final projectSizeProvider = FutureProvider.family<int?, String>((ref, path) async {
  try { return parseDuBytes(await ref.read(projectSizeQueueProvider).run(projectSizeCommand(path))); } catch (_) { return null; } });
class ProjectSizeText extends ConsumerWidget { const ProjectSizeText({super.key, required this.path}); } // «…» loading, «—» null, formatBytes; monospace 12 tabular, white 0.75
```

- [ ] **Step 1: Write the failing tests.**

`serial_command_queue_test.dart` (the runner returns `Completer` futures and records commands):
- `'one at a time, in order'`: run `a`, `b` and `c`; `calls == ['a']`. Completing `a` and `await pumpEventQueue()` gives `['a', 'b']`.
- `'a failing command does not block the next'`: `a` completes with an error and its future throws; `b` still runs and returns its output.
- `'a command already waiting or running runs once'`: `run('a')`, `run('b')` and `run('b')` return the same future for both `b` calls. After everything completes, `calls == ['a', 'b']`. A `run('a')` while `a` is running also returns the running future.

`project_size_provider_test.dart`:
- `'the command is niced, ioniced, time-limited, and quotes the path'` (Review Focus 4): `projectSizeCommand("/ws/a'b \$(x)") == "timeout -k 2 20 nice -n 19 ionice -c3 du -sb -- '/ws/a'\\''b \$(x)'"`.
- `'parses the byte count'`:
  - `parseDuBytes('123456\t/ws/a\n') == 123456`;
  - `parseDuBytes('du: cannot read directory /ws/a/x: Permission denied\n98765\t/ws/a') == 98765`;
  - `parseDuBytes('') == null`;
  - `parseDuBytes('timeout: sending signal TERM') == null`.
- `'cached until Rileggi'`: two reads cause one call. `container.invalidate(projectSizeProvider)` (what `refreshProjects` does) and a read cause a second call.
- `'repeated «Rileggi» while du runs starts no second du'`: read `/x`; while its `du` is pending, invalidate and read twice more. Calls stay at 1. After completing, the value is parsed.
- `'no probe starts inside a read'`: `calls == 0` right after `container.read(...)`.
- `'the text says «…», then the size, or «—»'`: `'1048576\t/x'` gives `'1.0 MB'`, and `''` gives `'—'`.
- [ ] **Step 2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/serial_command_queue_test.dart test/features/dashboard/project_size_provider_test.dart`
  Expected: FAIL, a compile error that names `SerialCommandQueue`.
- [ ] **Step 3: Implement** both files. The queue keeps a `Map<String, Future<String>>` of pending commands, removed when each completes, and chains each new command after the previous future, ignoring its error.
- [ ] **Step 4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/serial_command_queue_test.dart test/features/dashboard/project_size_provider_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/board/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart`
  Expected: `All tests passed!`
- [ ] **Step 5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/providers/serial_command_queue.dart lib/features/dashboard/providers/project_size_provider.dart lib/features/dashboard/widgets/hud/projects_panel.dart test/features/dashboard/serial_command_queue_test.dart test/features/dashboard/project_size_provider_test.dart
git -C $WT commit -m "feat: measure project sizes off the UI, one at a time" -m "du runs niced, ioniced and under a 20 s timeout with the path quoted, through a serial queue that never queues the same command twice, cached until «Rileggi»; a failure reads as «—»." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 13: The «Progetti» tile: grid and list, sorting, density, search

**Branch:** `feat/board-13-projects` in `$WT`, created by the orchestrator from local `main`. Commit on it; never merge or push.

Two commits: first the card's git state (A), then the view (B).

**Files:**
- A. Create: `lib/features/dashboard/providers/project_git_facts_provider.dart`. Test: `test/features/dashboard/project_git_facts_provider_test.dart`.
- B. Create: `lib/features/dashboard/board/tiles/projects/projects_view_config.dart` (pure), `projects_view.dart`, `project_card.dart` (`ProjectCard`, `ProjectRow`).
- B. Modify: `lib/features/dashboard/board/tiles/projects_tile.dart`. `ProjectsTile` stays a `ConsumerStatefulWidget` and keeps its `AppLifecycleListener(onResume: () => rescanProjects(ref))` (the list only). Its `build` becomes `TileFrame(title: 'Progetti', child: ProjectsView(config: ProjectsViewConfig.fromConfig(tile.config), onConfig: (c) { controller.setConfig(tile.id, c.toConfig()); controller.flush(); }))`.
- B. Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart`.
  - `ProjectsPanel` keeps the `HudPanel('PROGETTI')`, the collapse and its lifecycle listener (`rescanProjects`). It renders `ProjectsView(config: _config, onConfig: (c) => setState(() => _config = c), detachable: widget.detachable, scrollable: false)` with `_config = ProjectsViewConfig.defaults`, so the window uses the defaults and saves nothing.
  - Delete `_ProjectCard`, `ProjectsBody` and `ProjectsActions`. Their behaviour moves into `ProjectCard` and the view's toolbar.
  - `refreshProjects` («Rileggi») also invalidates `projectGitFactsProvider`; with Tasks 7, 8 and 12 it now clears `projectCanRunProvider`, `projectCardIdentityProvider`, `projectSizeProvider` and `projectGitFactsProvider`. `rescanProjects` still invalidates `workspaceProjectsProvider` only.
- B. Modify: `lib/core/theme/app_icons.dart`. Add `layoutGrid = LucideIcons.layoutGrid`, `list = LucideIcons.list`, `sort = LucideIcons.arrowUpDown` and `gitBranch = LucideIcons.gitBranch`.
- B. Modify: `test/features/dashboard/dashboard_fakes.dart`. Add `List<Override> projectProcessOverrides({List<WorkspaceProject> modified = const []})`: `projectCommandRunnerProvider` (`(_) async => ''`), `projectCanRunCheckProvider` (`(_) => true`), `projectDirExistsProvider` (`(_) async => true`), `projectFolderOpenerProvider` (no-op) and `recentlyModifiedProjectsProvider` (`modified`). It overrides neither `workspaceProjectsProvider` nor `projectPageOpenerProvider`. `projectOverrides({projects, modified})` becomes `[workspaceProjectsProvider…, ...projectProcessOverrides(modified: modified), projectPageOpenerProvider no-op]`, with the same behaviour as before.
- B. Modify: `test/features/dashboard/dashboard_png_test.dart`. Add the scenarios `progetti-griglia`, `progetti-lista`, `progetti-tanti` (40 generated projects) and `progetti-nessuno` (empty list).
- B. Modify three existing tests, exactly as follows; apart from the empty-state copy, their assertions stay:
  - `test/features/dashboard/dashboard_panels_test.dart`, both tests: put `...projectProcessOverrides(), projectActivityProvider.overrideWithValue(const {}), agentRunsProvider.overrideWithValue(const [])` first in `overrides`, before their own. The two activity overrides keep the view and its cards from building the real background queue, usage ledger and knowledge graph.
    - `'ProjectsPanel lists built apps and opens a detail sheet'`: `projectDirExistsProvider` now answers true, so the card tap passes `ProjectActions.ensureExists` (a real `Directory('/ws/rainbow_arc').exists()` never completes in FakeAsync, and the folder does not exist) and reaches the real `openProjectDetail`, which shows «MAPPA DEL CODICE». No other change.
    - `'ProjectsPanel shows an empty state with no apps'`: `find.textContaining('Ancora nessun progetto')` becomes `find.textContaining('Nessun progetto ancora')`. The 40 px tooltip targets and the `OutlinedButton` «Nuovo progetto» stay.
  - `test/features/dashboard/projects_panel_rescan_test.dart`: put `...projectProcessOverrides(), projectActivityProvider.overrideWithValue(const {}), agentRunsProvider.overrideWithValue(const [])` before its `workspaceScannerProvider` override (it keeps counting scans, because nothing overrides `workspaceProjectsProvider`), and replace `find.byIcon(Icons.refresh)` with `find.byTooltip('Rileggi la cartella dei progetti')`: the toolbar now lives in `board/` and uses `AppIcons.refresh`.
  - `test/features/dashboard/projects_window_test.dart`: put `...projectProcessOverrides()` first in its `overrides`, so its card spawns no real `du` or `git` on `/tmp/alpha`. Nothing else: the detached window reads no activity (see «The detached window» below).
- B. Test: `test/features/dashboard/board/projects_view_config_test.dart`, `test/features/dashboard/board/projects_view_test.dart`

**Interfaces:**
- Consumes:
  - from Task 4: `boardControllerProvider` (`setConfig`, `flush`);
  - from Task 7: `projectCanRunProvider`;
  - from Task 8: `projectCardIdentityProvider` and `ProjectLogo`;
  - from Task 9: `projectActivityProvider` (read per card with `select((m) => m[path])`), `activityLabel` and `lastRunIn`, only when `detachable`;
  - from Task 10: `ProjectActions`;
  - `remoteProjectOpenerProvider`, which already exists in `projects_panel.dart` (the detached window overrides it): a card tap goes to the remote opener when it is set, else to `ProjectActions.open`;
  - `runClockProvider` (`lib/features/dashboard/controllers/run_overlay_providers.dart`) for the card's `now`, as `lastProjectProvider` does;
  - from Task 12: `ProjectSizeText`, `projectSizeProvider` and `SerialCommandQueue`;
  - from 13A: `projectGitFactsProvider`;
  - `NewProjectWizard.show`, `ProjectRootsSheet.show`, `DetachButton` and `CreationGhostRow`.
- Produces (A):

```dart
typedef ProjectGitFacts = ({int? changes, int? ahead});
String projectGitFactsCommand(String path) =>
  'GIT_OPTIONAL_LOCKS=0 timeout -k 1 5 git -C ${shellQuote(path)} status --porcelain --branch 2>/dev/null';
ProjectGitFacts parseGitFacts(String output);
  // no line starting '## ' → (null, null); changes = the other non-empty lines;
  // ahead = N from '[ahead N' when the header has '...', 0 when it has '...' without it, null without '...'
final projectGitQueueProvider = Provider<SerialCommandQueue>((ref) => SerialCommandQueue(ref.watch(projectCommandRunnerProvider)));
final projectGitFactsProvider = FutureProvider.family<ProjectGitFacts, String>(...); // through the queue; any error → (changes: null, ahead: null)
```

- Produces (B):

```dart
enum ProjectsLayout { grid, list }                       // ids 'grid' | 'list'; labels «Griglia» «Lista»
enum ProjectsSort { recent, name, kind, size, changes }  // «Recenti» «Nome» «Tipo» «Dimensione» «Modifiche»
enum ProjectsDensity { compact, comfortable }            // «Compatta» «Comoda»
class ProjectsViewConfig { const ProjectsViewConfig({this.layout = ProjectsLayout.grid, this.sort = ProjectsSort.recent, this.density = ProjectsDensity.comfortable});
  static const defaults = ProjectsViewConfig();
  factory ProjectsViewConfig.fromConfig(Map<String, Object?> config);   // unknown values → defaults, field by field
  Map<String, Object?> toConfig();                                       // {'view','sort','density'}
  ProjectsViewConfig copyWith({ProjectsLayout? layout, ProjectsSort? sort, ProjectsDensity? density}); }
bool matchesQuery(WorkspaceProject p, String query);   // case-insensitive in name, description, kind.displayName; blank matches all
List<WorkspaceProject> arrangeProjects(List<WorkspaceProject> projects, {required ProjectsSort sort, required String query,
  required Map<String, DateTime> activity, required Map<String, int?> sizes, required Map<String, int?> changes});
class ProjectsView extends ConsumerStatefulWidget { const ProjectsView({super.key, required this.config, required this.onConfig,
  this.detachable = true, this.scrollable = true}); }   // search text is local state, never saved
class ProjectCard extends ConsumerWidget { const ProjectCard({super.key, required this.project, required this.density, this.detachable = true}); }
class ProjectRow extends ConsumerWidget { const ProjectRow({super.key, required this.project, required this.density, this.detachable = true}); }
  // detachable false = the detached window: no activity, no verdict (see «The detached window»)
```

Sort rules:
- `recent`: activity time descending, then projects without activity by name.
- `name`: case-insensitive A to Z.
- `kind`: `kind.displayName`, then name.
- `size` and `changes`: descending, with unknown values last, by name.
- Sorting by `size` or `changes` watches that metric for **every** project; both queues stay serial. Every other field is read only by the cards and rows that are visible.

**The detached window** (`detachable: false`) is a separate engine and process. There the view, the cards and the rows never watch `projectActivityProvider`, `agentRunsProvider` or `runClockProvider`, so that process builds no second `BackgroundAgentQueue` (with its `restore()` and inference gate), loads no knowledge graph, and reads neither the usage ledger nor the recents prefs. Cards show no activity and no verdict chip, and «Recenti» sorts by name (`activity: const {}`). Git state, size and canRun stay: they go through the runner and the serial queues.

The view, top to bottom:
- **Toolbar** (a `Wrap`; below 400 px of view width, see «Narrow toolbar»):
  - the toggles «Griglia» | «Lista»;
  - a `PopupMenuButton` labelled «Ordina: ${sort.label}»;
  - the toggle «Compatta» / «Comoda»;
  - a dense `TextField` with hint «Cerca»;
  - «Rileggi la cartella dei progetti» (`AppIcons.refresh`);
  - and **only when `detachable`**: «Nuovo progetto» (`AppIcons.add`), «Cartelle dei progetti» (`AppIcons.createFolder`) and `DetachButton(panel: DetachablePanel.projects, iconOnly: true)`. In the detached window they would write settings from another process.
  - Icon buttons keep `BoxConstraints(minWidth: 40, minHeight: 40)`.
  - The count «N progetti» (monospace 12). Below the toolbar sits `CreationGhostRow`.
- **Narrow toolbar** (view `maxWidth < 400`, as in a one-lane tile or the matrix's forced `w = 1`): one row with the search field (`Expanded`), the count, and a ⋯ `PopupMenuButton` (tooltip «Altre azioni sui progetti») that holds everything else as menu items: «Griglia», «Lista», one «Ordina: …» item per sort, «Compatta» / «Comoda», «Rileggi la cartella dei progetti», and when `detachable` «Nuovo progetto», «Cartelle dei progetti» and «Stacca in una finestra». Each item does what its button does.
- **Grid:** `GridView.builder` with `SliverGridDelegateWithFixedCrossAxisCount`.
  - Columns: `((W + 12) / (240 + 12)).floor().clamp(1, 4)`.
  - Spacing 12, and `mainAxisExtent` 148 (comfortable) or 88 (compact).
  - With `scrollable: false`, it uses `shrinkWrap: true` and `NeverScrollableScrollPhysics`.
- **List:** a header row with the sortable labels «Nome», «Tipo», «Attività», «Modifiche» and «Dimensione» (a tap sets the sort). Below it, a `ListView.builder` with `itemExtent` 56 or 40.
- **Card** (radius 12, a white 0.04 fill and a white 0.07 border).
  - Row one: `ProjectLogo` (34, or 24 when compact), the name (13/w600), the kind badge (radius 6, monospace), «Avvia» when canRun, and a ⋯ menu with «Apri», «Chat nel progetto», «Apri la cartella» and «Grafo del codice» (through `ProjectActions`).
  - When comfortable: the description in 2 lines.
  - A facts line: `activityLabel` · «N modifiche» · «↑ N» (only when > 0) · `ProjectSizeText` · the last run's verdict chip. `activityLabel`'s `now` is `ref.watch(runClockProvider).valueOrNull ?? DateTime.now()`, the clock `lastProjectProvider` reads; `boardOverrides` pins it to `kBoardNow`.
  - Verdict colours: `passed` is ok; `passedWithConditions` and `blocked` are amber; `failed` is a filled danger chip with `onColor(HudTheme.danger)` text.
- **Empty states:**
  - no projects: «Nessun progetto ancora: creane uno (Ctrl+N)», plus the `OutlinedButton` «Nuovo progetto» when `detachable`;
  - no match: «Nessun progetto per «$query»».

- [ ] **Step A1: Write the failing tests** in `project_git_facts_provider_test.dart`.
- `'the command reads without locks, under a timeout, with the path quoted'`: `projectGitFactsCommand("/ws/a'b") == "GIT_OPTIONAL_LOCKS=0 timeout -k 1 5 git -C '/ws/a'\\''b' status --porcelain --branch 2>/dev/null"`.
- `'parses changes and ahead'`:
  - `'## main...origin/main [ahead 2]\n M a\n?? b\n'` gives `(changes: 2, ahead: 2)`;
  - `'## main...origin/main\n'` gives `(changes: 0, ahead: 0)`;
  - `'## main\n M a\n'` gives `(changes: 1, ahead: null)`;
  - `'## main...origin/main [ahead 3, behind 1]\n'` gives `(changes: 0, ahead: 3)`;
  - `''` gives `(changes: null, ahead: null)`.
- `'one git at a time across cards'`: with a `Completer` runner, reading three paths gives one call. Completing it and `await pumpEventQueue()` gives two calls.
- `'a failing git reads as unknown'`: the runner throws, and the value is `(changes: null, ahead: null)`.
- [ ] **Step A2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/project_git_facts_provider_test.dart`
  Expected: FAIL, a compile error that names `projectGitFactsCommand`.
- [ ] **Step A3: Implement** the file to the Interfaces (A).
- [ ] **Step A4: Run and see PASS.**
  Run: the same command.
  Expected: `All tests passed!`
- [ ] **Step A5: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/providers/project_git_facts_provider.dart test/features/dashboard/project_git_facts_provider_test.dart
git -C $WT commit -m "feat: read a project's git state for its card, one at a time" -m "One git status --porcelain --branch per card gives the changed files and the commits to push; it runs without optional locks, under a 5 s timeout, through a serial queue, so forty cards never start forty gits." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step B1: Write the failing tests.**

`projects_view_config_test.dart`. The fixture is `beta` (`/ws/beta`, Flutter, «Gioco 2D»), `Alpha` (`/ws/alpha`, Python), `gamma` (`/ws/gamma`, Flutter) and `delta` (`/ws/delta`, Node).
- `'config round-trips; unknown values fall back field by field'`: `{'view':'list','sort':'bogus'}` gives `(list, recent, comfortable)`, and `toConfig()` of that gives `{'view':'list','sort':'recent','density':'comfortable'}`.
- `'name sorts A→Z ignoring case'`: `[Alpha, beta, delta, gamma]`.
- `'kind then name'`: `[beta, gamma, delta, Alpha]` (Flutter, Flutter, Node, Python).
- `'size: biggest first, unknown last by name'`: sizes `{beta: 300, Alpha: null, gamma: 900}` (delta absent) give `[gamma, beta, Alpha, delta]`.
- `'changes: most first, unknown last'`: `{beta: 2, gamma: 0, Alpha: 5, delta: null}` gives `[Alpha, beta, gamma, delta]`.
- `'recent: activity first, then name'`: activity `{beta: 2026-10-26 09:00, delta: 2026-10-26 08:00}` gives `[beta, delta, Alpha, gamma]`.
- `'search matches name, description and kind, ignoring case'`: `'GIOCO'` gives `[beta]`, `'python'` gives `[Alpha]`, `'  '` gives all four, and `'zzz'` gives none.

`projects_view_test.dart`:
- Setup:
  - the tile sits in a 1400×560 box with `boardOverrides()`;
  - the runner answers by command: for `du`, rete7 gets `'5242880\t/ws/rete7'` and verdeurbano gets `'1048576\t/ws/verdeurbano'`; for `status --porcelain --branch`, rete7 gets `'## main...origin/main [ahead 2]\n M a\n?? b'` and everything else gets `''`;
  - prefs hold a rete7 visit opened at `DateTime(2026, 10, 25, 9)`;
  - `agentRunsProvider` holds a `passed` run rooted at `/ws/rete7`.
  - "X before Y" means `getTopLeft(find.text(X)).dx` is smaller in the grid, or `.dy` is smaller in the list.
- `'Griglia | Lista switch, and the choice lands in the tile config'`: after a tap on «Lista», `container.read(boardControllerProvider).byId('projects')!.config['view'] == 'list'`, and the prefs key already holds it after one `pump()`.
- `'a card says logo, name, kind, description, activity, changes, ahead, size and verdict'`: the rete7 card shows `'aperto ieri'`, `'2 modifiche'`, `'↑ 2'`, `'5.0 MB'` and `'passata'`.
- `'Ordina: Nome and Dimensione reorder the cards'`: by default («Recenti») rete7 is before verdeurbano; «Nome» puts verdeurbano before rete7; «Dimensione» puts rete7 before verdeurbano.
- `'Compatta makes cards shorter'`: the card height is 88, against 148.
- `'Cerca filters as you type; no match says so'`: `'GIOCO'` leaves only rete7, and `'zzz'` shows «Nessun progetto per «zzz»».
- `'only visible cards ask for their size'`: with 40 projects `/ws/p00` … `/ws/p39`, sorted by `recent`, the number of `du` calls is above 0 and below 40.
- `'the list header sorts by the tapped column'`: in «Lista», tapping «Dimensione» puts rete7 before verdeurbano and sets `config['sort'] == 'size'`; then tapping «Nome» puts verdeurbano first and sets `'name'`.
- `'Rileggi clears sizes, git state and canRun'`: the `du` count and the `status` count both go up after the tap.
- `'a return to the window re-reads the list, never du or git'` (Review Focus 4): count calls to the `workspaceProjectsProvider` override, then `tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive)`, `…(AppLifecycleState.resumed)` and `pump()`. The list count goes up by one; the `du` and `status` counts do not move.
- `'below 400 px the toolbar keeps search and the count; the rest is under ⋯'`: the tile in a 360 px wide box. The «Cerca» field and «2 progetti» are shown, `find.byTooltip('Rileggi la cartella dei progetti')` finds nothing, and no exception is thrown. Tap `find.byTooltip('Altre azioni sui progetti')`, then «Lista»: `config['view'] == 'list'`.
- `'the detached window: defaults, saves nothing, no create or folder buttons, no activity'`: with `ProjectsPanel(detachable: false)`, and after `boardOverrides()` a counting `backgroundAgentQueueProvider.overrideWith((ref) { queueBuilt++; return memAgentQueue(); })`:
  - `find.byTooltip('Nuovo progetto')` and `find.byTooltip('Cartelle dei progetti')` find nothing;
  - `'aperto ieri'` and `'passata'` find nothing, while `'5.0 MB'` and `'2 modifiche'` are shown;
  - `queueBuilt == 0`;
  - after a tap on «Lista», the prefs key `dashboard_board_v2` is still null.

- [ ] **Step B2: Run and see FAIL.**
  Run: `flutter test test/features/dashboard/board/projects_view_config_test.dart test/features/dashboard/board/projects_view_test.dart`
  Expected: FAIL, a compile error that names `ProjectsViewConfig`.
- [ ] **Step B3: Implement** the three files and the modifications, to the Interfaces (B), the sort rules and the view description.
- [ ] **Step B4: Run and see PASS.**
  Run: `flutter test test/features/dashboard/board/ test/features/dashboard/dashboard_panels_test.dart test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/projects_window_test.dart test/features/dashboard/project_can_run_provider_test.dart test/features/dashboard/project_card_identity_provider_test.dart test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/dashboard_edit_shortcuts_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart`
  Expected: `All tests passed!`
  - `dashboard_panels_test`, `projects_panel_rescan_test` and `projects_window_test` change exactly as listed in Files B.
  - The card tests of Tasks 7 and 8 (`project_can_run_provider_test`, `project_card_identity_provider_test`) already pump on `boardOverrides`; retarget them only by finder (tooltip «Avvia» and `ProjectLogo`). Their assertions stay.
- [ ] **Step B5: Check the PNGs.** Run `mkdir -p $SCRATCH/png-t13 && DASHBOARD_PNG=$SCRATCH/png-t13 flutter test test/features/dashboard/dashboard_png_test.dart`. Open the `progetti-griglia`, `-lista`, `-tanti` and `-nessuno` PNGs at 1440×900, 1100×760 and 375×812. At 375 the grid has one column.
- [ ] **Step B6: Gates (Protocol), then commit.**

```bash
git -C $WT add lib/features/dashboard/board lib/features/dashboard/widgets/hud/projects_panel.dart lib/core/theme/app_icons.dart test/features/dashboard
git -C $WT commit -m "feat: the «Progetti» widget with grid, list, sorting, density and search" -m "Each card says logo, type, description, last activity, git state, size and the last agent verdict, loaded only for what is on screen; the choices live in the widget config, and the detached window starts from the defaults without the actions that write settings." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step B7: Visual check at the end of phase 1.** Never close, restart or drive the user's running BrainiacPlus, and send nothing to the user yourself.
  - Render every PNG harness state at every listed size into the folder the orchestrator names in the brief (`$PNG_FINAL`): `mkdir -p $PNG_FINAL && DASHBOARD_PNG=$PNG_FINAL flutter test test/features/dashboard/dashboard_png_test.dart`.
  - Expected: `All tests passed!`, with 6 scenarios (`predefinito`, `modifica`, `progetti-griglia`, `progetti-lista`, `progetti-tanti`, `progetti-nessuno`) × 5 sizes (1440×900, 1280×720, 1100×760, 560×900, 375×812) = 30 files `dashboard-<scenario>-<w>x<h>.png`.
  - Report the folder and the file list. The orchestrator shows them to the user; spec §7's live `flutter run -d linux` stays with the user.

---

## Debt left by phase 1 (not fixed here; ask before fixing)

- From Task 5, `DashboardLayoutController` and `dashboardLayoutProvider` have no reader. The migration still needs `DashboardLayout`, `fromJson` and `storageKey`.
- `ProjectLogo` (`lib/core/widgets/project_logo.dart`) reads its PNG synchronously in `initState` and `didUpdateWidget`, cached per digest. This is existing behaviour, but cards multiply it.
- `recentlyModifiedProjectsProvider` approximates «modified» with the folder, `.git/index` and `.git/logs/HEAD`. A project without git that changes only in its subfolders is missed.
- Spec §6.2 lists «stato del Kit» among the lazy card data. No card field in §6.2 shows it, so phase 1 does not read it.
- Spec §6.2 names `projectChangesProvider` for the cards; they read `projectGitFactsProvider` instead (one queued `git status --porcelain --branch` with a timeout). `projectChangesProvider` stays for the project page, still without a queue or a timeout.
- Shared test guards and fakes: the plan copies verbatim `_NullStorage` / `_FixedSettings` (`system_health_provider_test.dart`) into `FixedSettings`, the fixed ambient controller of `heard_strip_test.dart`, the Lucide guard of `settings_icon_family_test.dart` and the bracket walk of `text_contrast_guard_test.dart`. One shared home for them (for example `test/support/`) is follow-up work, not a refactor inside this plan.

## Phases 2 and 3 (spec §8 steps 14-25; each gets its own plan after the previous phase is merged)

Phase 2 covers scheduler job groups, SearXNG news with dates, `ModelUse.newsDigest` with `ScopeKind.news` (landed alone), the gated digest service, the «Notizie» tile, `GhClient`, the project-to-repo mapping and the read-only «GitHub» tile; `kDesignedBoard` already places `news` and `github`. Phase 3 covers the validated custom widget specification (tier-A sources only), the `custom` tile and its editor, the interactive-only `propose_widget` tool, and the docs PR for the «Mappa» lines and the `GlassmorphismDecoration` drift.

## Review notes (2026-10-26)

Every point was checked against main a55c37f7. None was wrong.

Accepted as written: 1, 2, 3, 5, 7, 8, 9 and 13.

Accepted with a different shape:
- **4.** `dashboardShellOverrides` includes `boardOverrides()`. The three shell tests get only `projectOverrides()`: projects, the runner, and the process and disk seams from Tasks 7 and 10. Those tests exercise the real presence, queue and badge, which `boardOverrides()` would replace. Riverpod 2.6.1 keeps the last override of a provider (`container.dart:124-138`), so the helpers go first.
- **6.** Consumes lists `projectGitFactsProvider` instead of `projectChangesProvider` and `projectAheadProvider` (see 15).
- **10.** The corner uses an `EagerGestureRecognizer` with a `Listener` instead of locking the scroll. A `GestureDetector` pan needs 36 px of touch slop against the scroll view's 18 px. A physics change would land only on the next frame, after the gesture arena may already have decided.
- **11.** «Apri» opens the page, then the agents sheet when a task there is queued, running or waiting for the user. «Stato del Kit» is dropped and listed as debt. The plan follows the §5 algorithm at 1100×760, and says so in the test.
- **12.** Review Focus stays at five lines, as the writing-plans format asks. The two `du` lines merge into one. UTC and edit-mode focus are added. «The Core removed keeps the health watch» stays as an ordinary Task 5 test.
- **14.** Task 5 is three commits (`fix:`, `refactor:`, `feat:`), and its visuals keep only the values the tests pin. Phases 2 and 3 remain separate plans by design (spec §8 and the skill's scope check), so a plan that covers phase 1 only is not a gap.
- **15.**
  - Card git state is one `git status --porcelain --branch` per card. Its header carries «ahead N», so it replaces `aheadOfUpstream` and `rev-list`. It runs with `GIT_OPTIONAL_LOCKS=0` under `timeout`, through its own serial queue, so a slow `du` never delays it.
  - The queue de-duplicates a command that is already waiting or running.
  - «Grafo» hands its file to the page through a new `initialFilePath`.
  - `recentlyModified…` also stats `.git/index` and `.git/logs/HEAD`.
  - `ProjectLogo`'s synchronous read and the dead v1 controller are listed as debt.

Two related fixes:
- A completed task's verdict comes from `BackgroundTask.outcome`, not from a matched run.
- With no visit recorded, only an end in the last 24 h lights the tile. Without that rule, a week-old run would light it on the first launch.

## Pre-flight rulings (2026-10-26)

Rulings on the 26 findings of the pre-flight scan, applied to the task briefs above.

1. Work in the session worktree `$WT`, one `feat/board-NN-<slug>` branch per task, created by the orchestrator from the latest local `main`; no separate worktree.
2. Subagents never merge or push; the orchestrator merges `--no-ff` into the session branch, fast-forwards `main` when `status --porcelain -- . ':!graphify-out'` is clean, and pushes at green gates without asking per push (automode).
3. Recap `minSpan` is 2×2 (spec §6.5); the matrix's forced one-lane case checks exceptions only, because the test font makes «Riepilogo del giorno» 280 px.
4. `jarvis_dashboard_test` test 4 seeds a v2 layout with a one-lane Core (336 px), and the Core's ear is compact below 420 px of tile width (Task 5).
5. `customize_dashboard_sheet_test` and `board_edit_test` use `boardOverrides(registry: registryOf(kBaseTileIds))`, so Tasks 10 and 11 need no edit there.
6. `rescanProjects` re-reads the list only and runs on resume; `refreshProjects` («Rileggi») also clears canRun, identity, size and git facts; the tile keeps its resume listener (Tasks 5, 7, 8, 12, 13).
7. Task 13 adds `projectProcessOverrides()` (runner, canRun, dirExists, folder opener, recentlyModified) and lists the exact edits to `dashboard_panels_test` test 1, `projects_panel_rescan_test` and `projects_window_test`.
8. With `detachable: false` the view and cards skip activity and verdict, so the detached window builds no second queue, graph or ledger (Task 13).
9. Below 400 px the projects toolbar keeps search and the count and folds the rest into ⋯ (Task 13).
10. «Ultimo progetto»: secondary buttons become icons below 600 px, and the body scrolls (Task 10).
11. `BoardController`: mutators before the load only queue, `flush` awaits `ready`, `dispose` before the load writes nothing; tests for both (Task 4).
12. `memAgentQueue` uses a clock that advances 1 µs per call, so ids never collide (Task 1, checked in Task 11).
13. `TileEditChrome.type` is `TileType?`; an unknown tile can only be moved and removed, with a test (Task 6).
14. In edit mode the grid is `boardHeightFor(rows + 1)` tall, so the trailing «+ Aggiungi» is reachable; tested at 1100×760 (Task 6).
15. Task 5 commit D brings the hosted widgets to sentence case, allowed text colours and `AppIcons`; inner labels the tile title repeats go.
16. The §5 packing wins at 1100×760; spec §4.3 now states its result (Task 3 tests it).
17. Replay replaces the `_touched` guard; spec §5 notes the deviation (Task 4).
18. Accepted: `projects` max 4×10 under the 4-lane cap.
19. Accepted: the Kit state leaves the cards (debt), and `projectGitFactsProvider` replaces `projectChangesProvider` on cards (debt).
20. Accepted: the light also covers a task in `needsInput` (Task 9).
21. Cards take `now` from `runClockProvider` (Task 13).
22. `LastProject` has `const LastProject({required this.project, this.activity, required this.working, required this.lit, required this.recents})` (Task 9).
23. Added the `findsNothing` control to Task 10's `initialFilePath` test and Task 6's empty-state test; Task 9's UTC test and Task 4's constant test stay as documented limits.
24. The verbatim test-helper copies stay; «shared test guards and fakes» is listed as debt.
25. Housekeeping: symbol references instead of line numbers, a complete Files table, `remoteProjectOpenerProvider` attributed to the existing code, the `CommandRunner` of `project_git_service.dart`, and complete run lists for Tasks 6, 7 and 8.
26. Task 13's final check renders the PNG harness states into a folder the orchestrator names, never closes the user's app, and sends nothing itself.
