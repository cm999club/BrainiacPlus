# Project history (versions, branches, diff, local AI) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn a project's GIT card into a real history: branch-lane log,
time bar, IntelliJ-style diff, three safe ways back in time, local branches,
a save dialog with an AI-proposed message, fast-forward-only update from
GitHub, and read-only questions to the local model. The old «Sincronizza»
goes away.

**Architecture:** Pure Dart in `lib/core/git_history/` (log parser, lanes,
diff parser, side-by-side rows, word changes, time-travel state, AI
context). Git operations in small services that take the existing
`GitRunner` (argument lists, never a shell). UI in
`lib/features/dashboard/history/`: a compact card in the project page and a
full `ProjectHistoryScreen` opened with ⤢, like `CodeGraphScreen`. One guard
in `AgentToolExecutor._execute` refuses every writing tool while a project is
in a trial of an old version.

**Tech Stack:** Flutter, Riverpod (`StateNotifier`, `FutureProvider.family`),
git CLI, `OllamaService.chatStream` through `InferenceGate`.

**Spec:** `docs/superpowers/specs/2026-11-10-project-history-design.md`
(approved 2026-11-11). Mockups: `docs/superpowers/specs/assets/2026-11-10-project-history/`.

## Global Constraints

- git only as argument lists through a `GitRunner`
  (`lib/core/services/github/project_repo.dart`); never a shell string, never
  `--force`, never `reset` of a remote branch, never `stash pop`.
- Stash entries are found and dropped **by sha**, never by `stash@{0}`. Only
  entries whose message starts with `brainiac:` are shown or touched.
- Under `FLUTTER_TEST=true` the app's providers never start git (same as
  `projectRepoGitProvider`); tests that need git build temp repos and pass
  their own runner.
- Every model call enters `InferenceGate`; parameters from the new
  `ModelUse.historyExplainer` (profile `ModelProfileId.quick`); numbers only
  in `ModelProfiles.defaults` (`no_hardcoded_params_test.dart` guards it).
- The AI in this area only reads and explains. It never commits, switches or
  writes files.
- No new pubspec dependency.
- Visible text in Italian. Colours only from `HudTheme`. Icons from
  `AppIcons`. Every icon-only control has a tooltip, and the tooltip is its
  Orca label.
- Locked files are not touched: `lib/main.dart`, `go_backend/.env`,
  `android/app/build.gradle.kts`.
- Gates before each commit: `dart format lib test && flutter analyze &&
  flutter test <touched tests>`; full `flutter test` before the merge.
  Coverage ≥ 80 % on new code, ≥ 90 % on `lib/core/git_history/time_travel*.dart`.
- Commits: semantic English, end with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never stage
  `graphify-out/`. Branch `feat/project-history`, `merge --no-ff` into
  `main` at the end. No push without the user's OK.

## Review Focus

1. **A project that is not a git root** (no `.git`, or a folder inside
   another repo such as `agent_workspace/x`): the card shows «Inizializza
   git» as today, the screen never opens, the guard never refuses. Tests in
   Task 15 and Task 9 (`no state → null`).
2. **The app is killed in the middle of «Prova questa versione»** (stash made,
   state written, `switch --detach` not done, or done): on the next start the
   yellow banner is back and «Torna al presente» restores branch and changes.
   Tests in Task 6 (`resumes after a crash between stash and switch`).
3. **Detached HEAD that the app did not create, or an empty repo with no
   commit yet**: log shows «Nessuna versione salvata», the time bar hides,
   «Prova» and «Butta via» are off with a reason. Tests in Task 5 and Task 13.
4. **Names and messages with spaces, quotes, `-` at the start or non-ASCII**
   (file `a b.txt`, branch `-x`, commit message `fix: «ciao» $(rm)`): passed
   as single arguments; branch names starting with `-` or containing `..`,
   `~`, `^`, `:`, spaces are refused before git. Tests in Task 7 and Task 8.
5. **A huge or binary file in a commit** (lockfile of 20 000 lines, PNG):
   the diff shows the summary line, not the text, and the AI context skips
   it with a note. Tests in Task 3 and Task 10.

---

## File map

Create:
- `lib/core/git_history/git_dir.dart` — find the git dir, the `brainiac/` state dir.
- `lib/core/git_history/history_log.dart` — log format, `HistoryCommit`, parser, day groups, filters.
- `lib/core/git_history/lanes.dart` — branch lanes for the graph.
- `lib/core/git_history/diff_model.dart` — `FileStat`, `FileDiff`, `Hunk`, `DiffLine`, parsers.
- `lib/core/git_history/diff_rows.dart` — side-by-side/unified rows, word changes, folds, blocks.
- `lib/core/git_history/time_travel_state.dart` — `TimeTravelState`, sync reader.
- `lib/core/git_history/history_reader.dart` — read-only git calls.
- `lib/core/git_history/time_travel.dart` — enter/return/keep, app stashes.
- `lib/core/git_history/branch_ops.dart` — branches, start-from, throw away, backups.
- `lib/core/git_history/save_and_update.dart` — save version, update from GitHub.
- `lib/core/git_history/ai_context.dart` — AI context cut, risk parse, commit style hint.
- `lib/features/ai_assistant/services/time_travel_guard.dart` — refusal for writing tools.
- `lib/features/dashboard/history/history_providers.dart`
- `lib/features/dashboard/history/history_explainer.dart`
- `lib/features/dashboard/history/project_history_screen.dart`
- `lib/features/dashboard/history/widgets/` — `history_list.dart`, `lane_painter.dart`, `time_bar.dart`, `commit_detail.dart`, `diff_view.dart`, `diff_change_map.dart`, `ask_panel.dart`, `trial_banner.dart`, `go_back_actions.dart`, `branches_panel.dart`, `save_version_dialog.dart`, `update_dialog.dart`, `compact_git_card.dart`.

Modify:
- `lib/core/services/github/gh_publisher.dart` — gains `describeOutgoing`.
- `lib/features/ai_assistant/services/agent_tool_executor.dart` — uses `describeOutgoing`, calls the guard.
- `lib/core/model_params/model_profile.dart` — `ModelUse.historyExplainer` + defaults row.
- `lib/features/voice/voice_router.dart` — text sink step.
- `lib/features/dashboard/screens/project_detail_screen.dart` — compact card replaces `_GitSection` and «Sincronizza».
- `lib/features/dashboard/services/project_git_service.dart` — `sync` removed.
- `.claude/CLAUDE.md` — one map line.

---

### Task 1: Git dir and log parser

**Files:**
- Create: `lib/core/git_history/git_dir.dart`, `lib/core/git_history/history_log.dart`
- Test: `test/core/git_history/git_dir_test.dart`, `test/core/git_history/history_log_test.dart`

**Interfaces:**
- Produces:
  - `String? findGitDir(String start)` — walks up from `start`; a `.git` directory is the answer; a `.git` file is read for its `gitdir: <path>` line (relative paths resolved against the file's folder). Null when none.
  - `String brainiacDir(String gitDir) => p.join(gitDir, 'brainiac')`.
  - `const String kLogFormat = '%H%x00%P%x00%an%x00%ae%x00%at%x00%s%x00%D%x1e';`
  - `List<String> logArgs(String root, {int skip = 0, int count = 200})` → `['-C', root, 'log', '--all', '--date-order', '--format=$kLogFormat', '--skip=$skip', '-n', '$count']`.
  - `List<String> fileSearchArgs(String root, String query)` → `['-C', root, 'log', '--all', '--format=%H', '-n', '500', '--', ':(glob,icase)**/*$query*']`.
  - `class HistoryCommit { String sha; List<String> parents; String authorName; String authorEmail; DateTime when; String subject; List<String> refs; bool get byAgent; bool get isMerge; String get short; bool get isHead; }` — `byAgent` is `authorEmail == kAgentCommitEmail`; `refs` from `%D` split on `, `, `HEAD -> main` kept as two entries `HEAD` and `main`.
  - `List<HistoryCommit> parseLog(String raw)`.
  - `enum DayBucket { today, yesterday, thisWeek, earlier }` with `String get label` = `Oggi`, `Ieri`, `Questa settimana`, `Prima`.
  - `DayBucket dayBucket(DateTime when, DateTime now)` — local dates; `thisWeek` = 2–6 days ago.
  - `enum AuthorFilter { all, mine, agent }` labels `Tutti`, `Miei`, `Dell'agente`.
  - `bool commitMatches(HistoryCommit c, {required AuthorFilter filter, required String query, required String myEmail, Set<String> fileHits = const {}})` — query matches subject, author name, short sha (case-insensitive), or `c.sha` in `fileHits`.

- [ ] **Step 1: Write failing tests**

```dart
test('parses two commits with parents, refs and agent author', () {
  const raw = 'a1\x00b2 c3\x00Genna\x00g@x.it\x001731300000\x00feat: x\x00HEAD -> main, origin/main, tag: v1\x1e\n'
      'b2\x00\x00BrainiacPlus (llamacpp · qwen3.8-27b)\x00brainiacplus@local\x001731200000\x00fix: y\x00\x1e';
  final c = parseLog(raw);
  expect(c, hasLength(2));
  expect(c[0].parents, ['b2', 'c3']);
  expect(c[0].isMerge, isTrue);
  expect(c[0].refs, ['HEAD', 'main', 'origin/main', 'tag: v1']);
  expect(c[0].isHead, isTrue);
  expect(c[1].parents, isEmpty);
  expect(c[1].byAgent, isTrue);
  expect(c[1].when, DateTime.fromMillisecondsSinceEpoch(1731200000 * 1000));
});
test('subject with NUL-free unicode and quotes survives', ...); // subject 'fix: «ciao» \$(rm)'
test('day buckets', () {
  final now = DateTime(2026, 11, 11, 10);
  expect(dayBucket(DateTime(2026, 11, 11, 0, 5), now), DayBucket.today);
  expect(dayBucket(DateTime(2026, 11, 10, 23), now), DayBucket.yesterday);
  expect(dayBucket(DateTime(2026, 11, 5), now), DayBucket.thisWeek);
  expect(dayBucket(DateTime(2026, 11, 4), now), DayBucket.earlier);
});
test('filters: mine, agent, query on subject/author/sha/file hits', ...);
test('findGitDir: dir, worktree file with relative gitdir, none', ...); // temp dirs
```

- [ ] **Step 2: Run** `flutter test test/core/git_history/` — FAIL (files missing).
- [ ] **Step 3: Implement both files.**
- [ ] **Step 4: Run** `flutter test test/core/git_history/` — PASS.
- [ ] **Step 5: Commit** `feat(history): parse git log for the project history`

### Task 2: Branch lanes

**Files:**
- Create: `lib/core/git_history/lanes.dart`
- Test: `test/core/git_history/lanes_test.dart`

**Interfaces:**
- Consumes: `HistoryCommit` (Task 1).
- Produces:
  - `class LaneEdge { final int from; final int to; final int color; }` — from lane in this row to lane in the next row.
  - `class LaneRow { final int lane; final int color; final List<LaneEdge> edges; final int width; }`
  - `List<LaneRow> computeLanes(List<HistoryCommit> commits)` — rows in the same order as `commits` (date order, newest first).

Approach: keep a list of lanes, each waiting for a sha. A commit takes the
first lane waiting for it (or a new free lane); its first parent continues
its lane, further parents take free lanes (or join a lane already waiting
for that parent). Lanes that wait for the same sha merge into the leftmost.
A lane keeps its colour while it lives; colour = `lane-birth counter % 6`.
A parent missing from the page (paging) keeps its lane open to the bottom.

- [ ] **Step 1: Failing tests**: `linear history stays in lane 0 width 1`; `branch and merge: merge commit lane 0, side commits lane 1, width 2, edge 1→0 at the fork`; `two tips on different branches start in lanes 0 and 1`; `parent outside the page keeps its lane open`; `colours stable along a lane`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/lanes_test.dart` — FAIL.
- [ ] **Step 3: Implement `computeLanes`.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): branch lanes for the history graph`

### Task 3: Diff parser

**Files:**
- Create: `lib/core/git_history/diff_model.dart`
- Test: `test/core/git_history/diff_model_test.dart`

**Interfaces:**
- Produces:
  - `enum LineKind { context, added, removed }`
  - `class DiffLine { final LineKind kind; final String text; final int? oldNo; final int? newNo; }`
  - `class Hunk { final int oldStart, oldCount, newStart, newCount; final String section; final List<DiffLine> lines; }`
  - `enum FileChange { added, deleted, modified, renamed }`
  - `class FileDiff { final String oldPath; final String newPath; final FileChange change; final bool binary; final bool tooBig; final List<Hunk> hunks; final bool oldNoNewline; final bool newNoNewline; String get path => newPath; }`
  - `class FileStat { final String path; final String? oldPath; final int? added; final int? removed; bool get binary => added == null; }`
  - `List<FileStat> parseNumstatZ(String raw)` — output of `git diff --numstat -z --find-renames`; renames are `a\tr\t\0old\0new\0`; binary is `-\t-\t`.
  - `List<FileDiff> parseUnifiedDiff(String raw)` — output of `git diff --no-color --find-renames -U<n>`; handles `new file mode`, `deleted file mode`, `rename from/to`, `Binary files … differ`, `\ No newline at end of file`, paths with spaces (`diff --git "a/x y" "b/x y"` quoted form with octal escapes).
  - `const int kMaxDiffBytes = 1024 * 1024; const int kMaxDiffLines = 5000;`
  - `bool isTooBig(FileStat s)` — `added + removed > kMaxDiffLines`.

- [ ] **Step 1: Failing tests** with real `git diff` text captured into string constants: `added, removed and context lines with numbers`; `new file`; `deleted file`; `rename with edits`; `binary`; `no newline at end on both sides`; `quoted path with space and accent`; `numstat -z with rename and binary`; `over 5000 changed lines is too big`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/diff_model_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): parse unified diffs and numstat`

### Task 4: Diff rows, word changes, folds, blocks

**Files:**
- Create: `lib/core/git_history/diff_rows.dart`
- Test: `test/core/git_history/diff_rows_test.dart`

**Interfaces:**
- Consumes: `Hunk`, `DiffLine` (Task 3).
- Produces:
  - `class WordRange { final int start; final int end; }`
  - `sealed class DiffRow {}`; `class LineRow extends DiffRow { final DiffLine? left; final DiffLine? right; final List<WordRange> leftWords; final List<WordRange> rightWords; final int block; }` (`block` = index of the change block, −1 for context); `class FoldRow extends DiffRow { final int hidden; final int firstOld; final int firstNew; }`.
  - `List<DiffRow> sideBySide(List<Hunk> hunks)` — a run of removed lines followed by added lines pairs one-to-one; leftovers have one side null; context lines fill both sides.
  - `List<DiffRow> unifiedRows(List<Hunk> hunks)` — one line per row: removed on `left`, added on `right`, context on both.
  - `({List<WordRange> left, List<WordRange> right}) wordChanges(String a, String b)` — tokens `RegExp(r'\w+|\s+|[^\w\s]')`, LCS over tokens; when `tokensA * tokensB > 40000` the whole line is one range.
  - `List<DiffRow> foldEqual(List<DiffRow> rows, {int context = 3, int minFold = 6})` — a run of ≥ `minFold` context rows keeps `context` rows on each side, the rest becomes one `FoldRow`.
  - `List<DiffRow> unfold(List<DiffRow> folded, FoldRow fold, List<DiffRow> full)`.
  - `List<int> blockStarts(List<DiffRow> rows)` — row index of each block's first row, for ▲ ▼ and the change map.

- [ ] **Step 1: Failing tests**: `pairs 2 removed + 3 added into 3 rows, last left null`; `word change marks only "rosso"→"blu"`; `long lines fall back to whole-line range`; `fold keeps 3+3 and hides 14 of 20 equal lines`; `5 equal lines are not folded`; `unfold restores the rows`; `blockStarts counts separate blocks`; `unified rows keep order removed-then-added`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/diff_rows_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): side-by-side rows with word highlights and folds`

### Task 5: History reader (git, read-only)

**Files:**
- Create: `lib/core/git_history/history_reader.dart`
- Test: `test/core/git_history/history_reader_test.dart` (temp repos, real `git`)
- Test helper: `test/core/git_history/temp_repo.dart` — `Future<TempRepo> TempRepo.create()` with `commit(String msg, Map<String,String> files, {String? authorEmail})`, `git(List<String>)`, `dispose()`; sets `user.name`/`user.email` locally.

**Interfaces:**
- Consumes: Tasks 1, 3; `GitRunner`, `runGit`.
- Produces:
  - `class AheadBehind { final int ahead; final int behind; final String? upstream; }`
  - `class WorkingChange { final String path; final String code; final bool untracked; final bool secret; }` — `code` is the two-letter porcelain status; `secret` from `trackedSecrets([path]).isNotEmpty`.
  - `class HistoryReader { HistoryReader(this.git); final GitRunner git; ... }` with:
    - `Future<List<HistoryCommit>> page(String root, {int skip = 0, int count = 200})`
    - `Future<Set<String>> filesMatching(String root, String query)`
    - `Future<String?> headBranch(String root)` — null when detached.
    - `Future<String?> headSha(String root)` — null in an empty repo.
    - `Future<AheadBehind?> aheadBehind(String root)` — null with no upstream; `rev-list --left-right --count HEAD...@{upstream}`.
    - `Future<List<FileStat>> files(String root, String from, String to)` — `to` may be `kWorkingTree` (`const kWorkingTree = ''`): then `git diff --numstat -z --find-renames HEAD` plus untracked as added.
    - `Future<FileDiff?> fileDiff(String root, String from, String to, FileStat stat, {int context = 3})` — skips the text for binary or `isTooBig`; untracked file read from disk as all-added (cap `kMaxDiffBytes`).
    - `Future<String> commitBody(String root, String sha)` — `log -1 --format=%B`.
    - `Future<List<WorkingChange>> workingChanges(String root)` — `status --porcelain=v1 -z --untracked-files=all`.
    - `Future<List<String>> recentSubjects(String root, {int count = 10})`.
  - For a root commit, `from` is the empty tree `4b825dc642cb6eb9a060e54bf8d69288fbee4904`.

- [ ] **Step 1: Failing tests** on temp repos: `page returns newest first with parents`; `empty repo: page empty, headSha null`; `detached head: headBranch null`; `ahead/behind against a bare remote clone`; `files and fileDiff of a commit with a rename`; `working tree diff includes an untracked file`; `binary file has no hunks`; `path with space and accent`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/history_reader_test.dart` — FAIL.
- [ ] **Step 3: Implement.** Every call `['-C', root, ...]`; a failed call returns empty/null, never throws.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): read log, diffs and changes with argument lists`

### Task 6: Time travel (≥ 90 % coverage)

**Files:**
- Create: `lib/core/git_history/time_travel_state.dart`, `lib/core/git_history/time_travel.dart`
- Test: `test/core/git_history/time_travel_test.dart` (temp repos)

**Interfaces:**
- Consumes: Task 1 (`findGitDir`, `brainiacDir`), Task 5 (`HistoryReader`).
- Produces:
  - `class TimeTravelState { final String branch; final String headSha; final String trialSha; final String? stashSha; final DateTime at; Map<String,dynamic> toJson(); factory fromJson(Map); }` — file `<gitDir>/brainiac/time_travel.json`.
  - `TimeTravelState? readTimeTravelSync(String projectPath)` — sync, any error → null.
  - `const String kAppStashPrefix = 'brainiac:';`
  - `class AppStash { final String sha; final String message; final DateTime at; }`
  - `sealed class TravelOutcome`; `TravelOk`, `TravelRefused(String reason)`, `TravelConflict(String stashSha, String reason)`, `TravelDirty(int files)`.
  - `class TimeTravel { TimeTravel(this.git, {DateTime Function()? now}); ... }` with:
    - `Future<TravelOutcome> enter(String root, String sha)` — refuses when already in a trial, when detached (`Sei già su una versione staccata: torna a un ramo prima.`) or with an empty repo. If `status --porcelain` is not empty: `stash push --include-untracked -m "brainiac:time-travel:<ISO ts>"`, find the new entry's sha in `stash list --format=%H%x00%gs` by that exact message; write the state **before** `switch --detach <sha>`. If the stash fails, nothing moves (`TravelRefused`).
    - `Future<TravelOutcome> returnToPresent(String root, {String? saveDirtyAs})` — if the tree is dirty and `saveDirtyAs == null` → `TravelDirty(n)`; with a name: `switch -c <name>`, `add -A`, `commit -m "chore: changes made while trying <short sha>"` (author the person), then continue. Then `switch <branch>`; then, if `stashSha`, `stash apply <stashSha>`; on success drop it by sha; on failure leave it and return `TravelConflict`. Delete the state file last.
    - `Future<TravelOutcome> keepAsBranch(String root, String name)` — `switch -c <name>` at the trial point, then apply the stash as above; state removed.
    - `Future<TravelOutcome> resume(String root)` — after a crash: if the state exists but HEAD is still on `branch` at `headSha` (switch never ran), apply/drop the stash and remove the state; otherwise no-op.
    - `Future<List<AppStash>> appStashes(String root)` — only `brainiac:` entries.
    - `Future<TravelOutcome> reapply(String root, String stashSha)`; `Future<String> showStash(String root, String stashSha)` (`stash show -p --include-untracked`).
    - `Future<bool> dropBySha(String root, String sha)` — re-reads the list, finds the current index of `sha`, `stash drop stash@{n}`, re-checks.
  - `String trialBranchName(DateTime at)` → `prova/2026-11-11-1042`.

- [ ] **Step 1: Failing tests**:
  - `enter then return restores tracked edits and untracked files byte for byte` (compare file bytes and `status --porcelain`).
  - `enter with a clean tree makes no stash`.
  - `a foreign stash already present is untouched` (push `-m other` before; after the round trip `stash list` still has it, same sha).
  - `return with edits made in the past and no name → TravelDirty(n)`; `with name → branch prova/… has a commit with those edits, original branch intact`.
  - `stash apply conflict leaves the entry and returns TravelConflict`.
  - `resumes after a crash between stash and switch` (write state + stash by hand, call `resume`).
  - `state survives: readTimeTravelSync reads it in a fresh object`.
  - `enter refused when detached`, `enter refused in an empty repo`, `enter refused when already in a trial`.
  - `keepAsBranch creates the branch at the trial sha and reapplies`.
  - `dropBySha drops the right entry when another stash was pushed after ours`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/time_travel_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test --coverage test/core/git_history/time_travel_test.dart` — PASS; `lcov` line coverage of the two files ≥ 90 %.
- [ ] **Step 5: Commit** `feat(history): try an old version and come back without losing work`

### Task 7: Branch operations, start-from, throw away, backups

**Files:**
- Create: `lib/core/git_history/branch_ops.dart`
- Test: `test/core/git_history/branch_ops_test.dart` (temp repos)

**Interfaces:**
- Consumes: Tasks 5, 6 (`TimeTravel` for «Mettile al sicuro e cambia», `TravelOutcome`).
- Produces:
  - `String? branchNameProblem(String name)` — null if fine; refuses empty, leading `-`, spaces, `..`, `~`, `^`, `:`, `?`, `*`, `[`, `\`, trailing `/` or `.lock`. Italian reason.
  - `class BranchInfo { final String name; final bool current; final bool remote; final bool merged; final String sha; final DateTime when; bool get isBackup; bool get isTrial; }` — `isBackup` = `riserva/`, `isTrial` = `prova/`.
  - `class BranchOps { BranchOps(this.git, this.travel, {DateTime Function()? now}); ... }`:
    - `Future<List<BranchInfo>> list(String root)` — `for-each-ref --format=… refs/heads refs/remotes`; `merged` from `branch --merged <current>`.
    - `Future<TravelOutcome> switchTo(String root, String name, {bool stashFirst = false})` — plain `switch`; when git refuses for local changes return `TravelRefused('dirty')`; with `stashFirst` stash by sha like Task 6 (message `brainiac:switch:<ts>`), and the stash appears in «Modifiche messe da parte».
    - `Future<TravelOutcome> create(String root, String name, {String? from})` — `switch -c name [from]`.
    - `Future<TravelOutcome> rename(String root, String from, String to)` — `branch -m`.
    - `Future<TravelOutcome> deleteMerged(String root, String name)` — `branch -d`; refuses the current branch and `main`/`master`.
    - `Future<TravelOutcome> deleteBackup(String root, String name)` — `branch -D`, only for `riserva/*` and `prova/*`.
    - `Future<ThrowAwayPreview> previewThrowAway(String root, String sha)` — `ThrowAwayPreview { int commits; int files; List<String> published; }`; `published` = shas in `sha..HEAD` that are in `--remotes=origin`.
    - `Future<String?> throwAwayAfter(String root, String sha)` — creates `riserva/<AAAA-MM-GG-hhmm>` at HEAD (suffix `-2`, `-3` if taken), then `reset --keep <sha>` (keeps uncommitted work, fails rather than overwrite it). Returns the backup name, null on failure (backup removed again if the reset failed).
    - `Future<TravelOutcome> restoreBackup(String root, String backup)` — current branch back to the backup with `reset --keep <backup>`, backup branch kept until the person deletes it.
  - `String backupBranchName(DateTime at)` → `riserva/2026-11-11-1042`.

- [ ] **Step 1: Failing tests**: `branchNameProblem refuses "-x", "a b", "a..b", "x.lock"`; `list marks current, merged, backup`; `switch with conflicting local edits → TravelRefused, then stashFirst switches and the stash is listed by appStashes`; `throwAwayAfter makes the backup at the old HEAD and the branch at sha`; `throwAwayAfter keeps an uncommitted edit`; `restoreBackup brings the commits back`; `previewThrowAway lists commits already on origin`; `deleteMerged refuses main and an unmerged branch`; `deleteBackup refuses a normal branch`; `create from a commit with a message-like name "fix: x" is refused`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/branch_ops_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): local branches, start from a commit, throw away with a backup`

### Task 8: Save version and update from GitHub

**Files:**
- Create: `lib/core/git_history/save_and_update.dart`
- Modify: `lib/core/services/github/gh_publisher.dart` (add `describeOutgoing`), `lib/features/ai_assistant/services/agent_tool_executor.dart` (use it)
- Test: `test/core/git_history/save_and_update_test.dart` (temp repos + bare remote), `test/core/services/github/gh_publisher_test.dart` (add cases)

**Interfaces:**
- Consumes: Task 5 (`WorkingChange`), Task 7 (backup names), `GhPublisher`, `OutgoingFacts`.
- Produces:
  - In `gh_publisher.dart`: `String describeOutgoing(OutgoingFacts f, {required bool first, String? login, String? newName, bool public = false})` — the exact `what` + notes text the executor builds today (moved, not changed). The executor's `_github` calls it; its existing tests stay green unchanged.
  - `class SaveAndUpdate { SaveAndUpdate(this.git, {required GitRunner network}); ... }` (`network` = runner with the 2-minute timeout, for `fetch`):
    - `Future<TravelOutcome> save(String root, List<String> paths, String message)` — refuses an empty message, no paths, or any path with `trackedSecrets([p]).isNotEmpty`; `add -A -- <paths>` then `commit -m <message> -- <paths>` (author and committer: the person's git config, no agent env).
    - `Future<UpdatePreview> previewUpdate(String root)` — `fetch` of the branch's remote via `network`; then `UpdatePreview { bool noUpstream; bool upToDate; bool diverged; List<HistoryCommit> incoming; List<String> thrownAway; String? error; }`: incoming = `log HEAD..@{upstream}`; `diverged` = ahead > 0 and behind > 0; `thrownAway` = incoming shas that are in `rev-list --branches=riserva/* ^HEAD`.
    - `Future<TravelOutcome> fastForward(String root)` — `merge --ff-only @{upstream}` only.
  - Copy pinned by the spec (§6.7):
    - diverged: `Qui e su GitHub ci sono commit diversi: unirli è un'operazione che questa pagina non fa.`
    - thrown away: `Tornano i commit che hai buttato via il <d MMM, HH:mm>.`
    - push refused (non-fast-forward in stderr): `GitHub ha commit che qui non ci sono: prima «Aggiorna da GitHub».` Never offers `--force`.

- [ ] **Step 1: Failing tests**: `save commits only the chosen paths, others stay modified`; `save refuses .env and an empty message`; `save keeps the message 'fix: «ciao» $(rm)' verbatim and the file "a b.txt"`; `save with a deleted file`; `previewUpdate: up to date / behind 2 / diverged / no upstream`; `previewUpdate flags commits that a backup branch holds`; `fastForward refuses when diverged and moves when behind`; `describeOutgoing produces the same text as before` (string from the current executor test).
- [ ] **Step 2: Run** `flutter test test/core/git_history/save_and_update_test.dart test/core/services/github/` — FAIL.
- [ ] **Step 3: Implement; move the text into `describeOutgoing`.**
- [ ] **Step 4: Run** the two folders plus `flutter test test/features/ai_assistant/agent_tool_executor_github_test.dart` (or the file holding the github tool tests: `grep -rl "Push su GitHub" test`) — PASS.
- [ ] **Step 5: Commit** `feat(history): save chosen files and fast-forward from GitHub`

### Task 9: One guard for every writer during a trial

**Files:**
- Create: `lib/features/ai_assistant/services/time_travel_guard.dart`
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`_execute`, right after the policy check)
- Modify: `lib/features/dashboard/history/history_providers.dart` (create with `projectAgentBusyProvider`)
- Test: `test/features/ai_assistant/time_travel_guard_test.dart`, `test/features/dashboard/history/agent_busy_test.dart`

**Interfaces:**
- Consumes: `readTimeTravelSync` (Task 6), `capabilityOfCall`, `CapabilityClass`.
- Produces:
  - `String? timeTravelRefusal(String workspaceRoot, AgentToolCall call, {TimeTravelState? Function(String)? read})` — `read` defaults to `readTimeTravelSync`. Refuses when the capability is `fileMutation` (not `ToolType.phone`), `shellExecution`, `externalTool`, `publication` or `privilegedAction`. Text: `Il progetto è in prova della versione del <d MMM, HH:mm>: torna al presente prima di scrivere.`
  - In `_execute`: if refused → `policyRefusals.add(reason)`, observe as refused, return `ToolResult(ok: false, output: reason)`. This one place covers chat (desktop and phone origin), background queue, automations (they enqueue), and ArtCraft MCP tools.
  - `final projectAgentBusyProvider = Provider.family<bool, String>` — true when `chatTaskRunningProvider` and `activeProjectProvider == path`, or a background task with `status == TaskStatus.running` and `projectPath == path`.

- [ ] **Step 1: Failing tests**: `write_file refused during a trial`; `run of a read-only command allowed (capability retrieval)`; `run of a writing command refused`; `mcp refused`; `phone tool allowed`; `no state → null`; executor-level: `_execute returns the refusal and records it` with a temp dir holding `.git/brainiac/time_travel.json`; `projectAgentBusyProvider true for a running queue task on the path, false for another path`.
- [ ] **Step 2: Run** `flutter test test/features/ai_assistant/time_travel_guard_test.dart test/features/dashboard/history/agent_busy_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** those plus `flutter test test/features/ai_assistant/` — PASS.
- [ ] **Step 5: Commit** `feat(history): agents do not write while a project is in a trial`

### Task 10: Local AI for the history

**Files:**
- Create: `lib/core/git_history/ai_context.dart`, `lib/features/dashboard/history/history_explainer.dart`
- Modify: `lib/core/model_params/model_profile.dart` (enum + defaults row)
- Test: `test/core/git_history/ai_context_test.dart`, `test/features/dashboard/history/history_explainer_test.dart`; `defaults_parity_test.dart` updated if it lists every use.

**Interfaces:**
- Consumes: Tasks 3–5; `OllamaService.chatStream`, `InferenceGate`, `InferenceScope(ScopeKind.task, owner:)`, `ModelParamsSource`, `composerPrefillProvider`.
- Produces:
  - `ModelUse.historyExplainer(ModelProfileId.quick)`; defaults row `CallSettings(answerTokens: TokenLimit.limited(1024), temperature: 0.2)` with a one-line comment like its neighbours.
  - `const int kAiContextChars = 12000;`
  - `({String text, int cutFiles, int cutHunks}) buildDiffContext({required String subject, String body = '', required List<FileStat> stats, required List<FileDiff> diffs, Set<(String, int)> prefer = const {}, int limit = kAiContextChars})` — subject, body, numstat list always; then hunks, preferred `(path, hunkIndex)` first; binary/too-big files listed as `(<path>: binario o troppo grande, non letto)`; ends with `[Tagliato: N file, M blocchi non inclusi]` when cut.
  - `enum Risk { low, medium, high, unknown }`; `Risk parseRisk(String text)` — first line matching `Rischio: basso|medio|alto`.
  - `String commitStyleHint(List<String> recentSubjects)` — ≥ half matching `^(feat|fix|docs|chore|style|test|perf|refactor)(\(.+\))?!?: ` → semantic; language Italian when ≥ half contain one of ` il `, ` la `, ` di `, ` per `, ` che `; no subjects → semantic English.
  - `class HistoryNotes` — `Future<Map<String, ({String summary, Risk risk})>> read(String gitDir)`, `Future<void> put(String gitDir, String sha, String summary, Risk risk)`; file `<gitDir>/brainiac/history_notes.json`.
  - `class HistoryExplainer { llm, params, gate; }`:
    - `Stream<String> summarize(String context)` — system prompt asks for two lines plus `Rischio: basso|medio|alto`.
    - `Stream<String> explainBlock(String context, String block)`.
    - `Stream<String> answer(String context, String question)`.
    - `Stream<String> commitMessage(String context, {required String style, bool shorter = false, bool italian = false})`.
    Each: `gate.enter()` / `finally gate.leave()`, wrapped in `InferenceScope(ScopeKind.task, owner: this)`.
  - `class ExplainState { status (idle|thinking|done|stopped|failed), text, error }` + `ExplainNotifier` with `run(Stream<String> Function(CancelToken))` and `stop()`, same shape as `MachineExpertNotifier`.
  - `bool canAutoSummarize(InferenceGate g) => !g.busy;`
  - `String chatPrefill({required String question, required String sha7, String? path})` → `<question>\n\n(commit <sha7>, file <path>)`.
  - Chips copy: `Spiegami questa modifica`, `Può rompere qualcosa?`, `Cosa perdo se torno indietro?`, `Scrivi un test per questo`.

- [ ] **Step 1: Failing tests**: `context under the limit has no cut note`; `context over the limit keeps preferred hunks and ends with the cut note`; `binary files are named, not read`; `parseRisk reads "Rischio: medio"`; `style hint: semantic English, Italian free text, empty`; `explainer enters and leaves the gate even when the stream fails` (fake `OllamaService`); `stop keeps the text and marks stopped`; `notes round-trip`; `historyExplainer is in the quick profile`.
- [ ] **Step 2: Run** `flutter test test/core/git_history/ai_context_test.dart test/features/dashboard/history/ test/core/model_params/` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS, including `no_hardcoded_params_test.dart`.
- [ ] **Step 5: Commit** `feat(history): local model summaries, explanations and commit messages`

### Task 11: History screen: list, lanes, time bar, detail

**Files:**
- Modify: `lib/features/dashboard/history/history_providers.dart`
- Create: `lib/features/dashboard/history/project_history_screen.dart`, `widgets/history_list.dart`, `widgets/lane_painter.dart`, `widgets/time_bar.dart`, `widgets/commit_detail.dart`
- Test: `test/features/dashboard/history/project_history_screen_test.dart`

**Interfaces:**
- Consumes: Tasks 1, 2, 5, 10.
- Produces (providers, all keyed by project path):
  - `final historyGitProvider = Provider<GitRunner>` — under `FLUTTER_TEST` a runner that fails with `git disabilitato nei test`; else `KillOnTimeoutProcessRunner().run('git', args, timeout: 15 s)`.
  - `final historyNetworkGitProvider = Provider<GitRunner>` — same with 2 minutes.
  - `historyReaderProvider`, `timeTravelProvider`, `branchOpsProvider`, `saveAndUpdateProvider` (Providers building the Task 5–8 services).
  - `final historyPageProvider = StateNotifierProvider.family<HistoryPageNotifier, HistoryPageState, String>` — `HistoryPageState { List<HistoryCommit> commits; List<LaneRow> lanes; bool hasMore; bool loading; String? error; }`, `loadMore()`, `reload()`.
  - `final historySelectionProvider = StateProvider.family<String?, String>` (selected sha; `kWorkingTree` for «adesso»).
  - `final historyFilterProvider = StateProvider.family<({AuthorFilter filter, String query}), String>`.
  - `final timeTravelStateProvider = Provider.family<TimeTravelState?, String>` — `readTimeTravelSync`, invalidated after every action.
  - `final aheadBehindProvider = FutureProvider.family<AheadBehind?, String>`.
  - `class ProjectHistoryScreen extends ConsumerStatefulWidget { const ProjectHistoryScreen({required String projectPath, required String projectName, String? focusSha}); }`
- Layout per mockup `history2.png`: list left (groups `Oggi · Ieri · Questa settimana · Prima`, lane painter, ✦ for agent, initial for a person, ref chips, `HEAD`), detail right (subject, body, author, «In breve» card, file list with +/− bars), toolbar on top with search, filter chips, ↑N ↓N, «Carica altri» at the bottom.
- Time bar (`TimeBar`): ◀ ▶ walk the first-parent chain of the current branch; marks «sei qui» and «adesso (non salvato)» when there are working changes. Keys: `hist.timebar.prev`, `hist.timebar.next`.
- «In breve»: starts by itself only if `canAutoSummarize(gate)`; otherwise a «Riassumi» button. Cached through `HistoryNotes`. Risk shown as a coloured dot (`ok`, `amber`, `danger`).
- Empty repo: `Nessuna versione salvata` with «Salva la prima versione».
- Keys: `hist.list`, `hist.row.<sha7>`, `hist.search`, `hist.filter.<all|mine|agent>`, `hist.more`, `hist.summary`, `hist.summarize`.

- [ ] **Step 1: Failing widget tests** with fake services (no git): `groups by day with headers`; `agent commit shows ✦ and its tooltip "Scritto dall'agente"`; `filter Dell'agente hides person commits`; `search by subject`; `search by file name uses filesMatching`; `selecting a row shows its files`; `time bar ◀ selects the parent`; `In breve does not start when the gate is busy and shows Riassumi`; `empty repo shows Nessuna versione salvata`; `Carica altri appends a page`.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/history/project_history_screen_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): history screen with branch lanes, time bar and summaries`

### Task 12: Diff view and questions to the AI

**Files:**
- Create: `widgets/diff_view.dart`, `widgets/diff_change_map.dart`, `widgets/ask_panel.dart`
- Modify: `project_history_screen.dart` (open the diff for a file), `lib/features/voice/voice_router.dart`
- Test: `test/features/dashboard/history/diff_view_test.dart`, `test/features/voice/voice_router_test.dart` (add case)

**Interfaces:**
- Consumes: Tasks 4, 10, 11.
- Produces:
  - `class DiffView extends ConsumerStatefulWidget { const DiffView({required String projectPath, required String from, required String to, required List<FileStat> files, required int initialFile}); }` per mockup `diff2.png`: file tabs with +/− bars, toggle `Affiancato · Unico` (key `hist.diff.mode`), word highlights, `⋯ N righe uguali — mostra` (key `hist.diff.fold.<i>`), change map on the right (tap jumps), ▲ ▼ (`hist.diff.prev`, `hist.diff.next`), «confrontato con ▾» picker of another commit, `✦ Spiega` on each block (`hist.diff.explain.<block>`) streaming under the block with «Ferma».
  - Keyboard: ↑/↓ previous/next block, ←/→ previous/next file, `A` focuses the ask panel, `Esc` closes the diff.
  - `AskPanel`: text field (`hist.ask.field`), the four chips, «Chiedi», streamed answer with «Ferma», «Porta in chat» (`hist.ask.tochat`) → `composerPrefillProvider` set to `chatPrefill(...)`, `activeProjectProvider` set to the project, then navigate to the chat the way the project page's chat button does.
  - In `voice_router.dart`: `final voiceTextSinkProvider = StateProvider<void Function(String)?>((ref) => null);` checked after screen commands and before the chat; when set, `sink(text)` and `VoiceOutcome(VoiceRoute.chat, '')`. `AskPanel` sets it in `initState`, clears it in `dispose` (only if it is still its own).
  - Binary or too big: `File binario, <n> KB → <m> KB` / `File troppo grande da mostrare: <n> righe cambiate`.

- [ ] **Step 1: Failing tests**: `side by side shows removed left and added right with word highlight`; `unified toggles`; `fold opens on tap`; `▼ and ↓ move to the next block`; `→ opens the next file`; `Esc pops`; `Spiega streams under its block and Ferma stops`; `chip fills the field`; `Porta in chat sets the composer prefill with commit and file`; `binary file shows the size line`; voice router: `with a sink, text goes to the sink not the chat`.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/history/diff_view_test.dart test/features/voice/` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): side-by-side diff with change map and questions to the local model`

### Task 13: Going back, branches, set-aside changes

**Files:**
- Create: `widgets/trial_banner.dart`, `widgets/go_back_actions.dart`, `widgets/branches_panel.dart`
- Modify: `project_history_screen.dart`
- Test: `test/features/dashboard/history/go_back_test.dart`

**Interfaces:**
- Consumes: Tasks 6, 7, 9, 11.
- Produces, per mockup `restore.png`:
  - On a selected commit, three actions in safety order: «Prova questa versione» (marked `consigliata`, key `hist.try`), «Riparti da qui in un ramo nuovo» (`hist.branchFrom`), «Butta via i commit dopo» (`hist.throwAway`).
  - «Prova»: off with `Un agente sta lavorando qui: aspetta che finisca o fermalo.` when `projectAgentBusyProvider(path)`; otherwise `TimeTravel.enter`.
  - `TrialBanner` (amber, key `hist.trial.banner`): `Stai provando la versione del <d MMM, HH:mm>. L'agente non scrive finché non torni.` with «Torna al presente» (`hist.trial.return`) and «Tienila (nuovo ramo)» (`hist.trial.keep`). On `TravelDirty(n)` a dialog `Hai cambiato <n> file nella versione del <quando>` → «Salvale in un ramo nuovo» (default, uses `trialBranchName`) / «Annulla». On `TravelConflict` the banner says `Le tue modifiche non si riapplicano da sole: sono al sicuro in «Modifiche messe da parte».` with «Apri nel terminale».
  - «Butta via»: dialog with `previewThrowAway` counts; when `published` is not empty: `Già pubblicati: sul sito restano; qui li togli solo in locale.`; after success a SnackBar `Fatto. Copia di riserva: <name>` with action «Annulla» → confirm → `restoreBackup`.
  - `BranchesPanel` (key `hist.branches`): local, remote, group «Riserve» (`riserva/*`, `prova/*`) with «Ripristina» and «Elimina» (confirm); actions «Cambia», «Nuovo ramo», «Rinomina», «Elimina» (only merged; disabled with tooltip otherwise). A refused switch offers «Mettile al sicuro e cambia» / «Annulla».
  - «Modifiche messe da parte» list (`hist.stashes`), only `appStashes`, each with «Riapplica» and «Vedi» (opens the stash patch in `DiffView` read-only); visible while one exists.
  - None of these confirms by voice: no `VoiceAction` is registered for them.
  - On opening the screen or the card with a trial state present, call
    `TimeTravel.resume` once (crash recovery), then show the banner.
  - «Apri nel terminale» opens the embedded terminal in the project folder
    the same way the project page's terminal action does.

- [ ] **Step 1: Failing widget tests** with fake services: `Prova disabled while an agent works on the project`; `Prova shows the banner and the time bar marks the trial`; `Torna al presente with edits asks and saves to prova/…`; `conflict message and set-aside list`; `Butta via warns about published commits`; `Butta via SnackBar Annulla restores`; `branch delete disabled when not merged`; `refused switch offers to set changes aside`; `banner shows on open when the state file exists`.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/history/go_back_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): try, branch from or throw away, with branches and backups`

### Task 14: Save version, save and publish, update from GitHub

**Files:**
- Create: `widgets/save_version_dialog.dart`, `widgets/update_dialog.dart`
- Test: `test/features/dashboard/history/save_update_test.dart`

**Interfaces:**
- Consumes: Tasks 8, 10, 11; `ghAuthProvider`, `GhPublisher.system()` through a `historyPublisherProvider` seam (Provider<GhPublisher>, fake in tests).
- Produces:
  - `SaveVersionDialog` (key `hist.save`): file list with checkboxes (all on by default, secrets off, disabled, tooltip `Segreto: non si salva`), message field pre-filled by `HistoryExplainer.commitMessage` with `commitStyleHint(recentSubjects)`; buttons «Riscrivi», «Più breve», «In italiano»; actions «Salva versione» and «Salva e pubblica ↑».
  - «Salva e pubblica ↑»: `save`, then `inspect(first: false)`, `pushRefusal`, a confirm dialog whose body is `describeOutgoing(facts, first: false, login: auth.activeLogin)`, then `push`. A push refused for non-fast-forward shows the Task 8 copy.
  - `UpdateDialog` (key `hist.update`): «Aggiorna da GitHub ↓» runs `previewUpdate`; shows incoming commits; `thrownAway` → warning text and a required «Sì, riportali»; `diverged` → the Task 8 copy and «Apri nel terminale»; then `fastForward`.

- [ ] **Step 1: Failing widget tests**: `secret file is unchecked and disabled`; `message is proposed from the diff`; `In italiano rewrites`; `Salva versione calls save with the checked paths`; `Salva e pubblica asks with the GitHub text and pushes on yes, not on no`; `update shows incoming and fast-forwards`; `update warns before bringing back thrown-away commits`; `diverged shows the message and no update button`.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/history/save_update_test.dart` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(history): save version, save and publish, update from GitHub`

### Task 15: Compact card replaces «Sincronizza»

**Files:**
- Create: `widgets/compact_git_card.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart` (`_gitCard`, `_gitSyncButton`, `_syncGit`, floating `_pGit`; delete `_GitSection`, `_CommitRow`, `_ChangeRow`, `_CommitMessageDialog`), `lib/features/dashboard/services/project_git_service.dart` (delete `sync`), `.claude/CLAUDE.md`
- Modify tests: `test/features/dashboard/project_detail_screen_test.dart`, `test/features/dashboard/project_git_service_test.dart`
- Create: `test/features/dashboard/history/compact_card_test.dart`, `test/features/dashboard/history/history_png_test.dart`

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `class CompactGitCard extends ConsumerWidget { const CompactGitCard({required String projectPath, required String projectName}); }` per the compact mockup: trial banner if any, time bar, last 5 commits (✦ / initial), working changes count with «Salva…», «Aggiorna da GitHub ↓» when there is an upstream, ↑N ↓N, «Modifiche messe da parte» when any. Not a git root → «Inizializza git» as today (`ProjectGitService.init`).
  - `_gitCard()` trailing becomes ⤢ (`hist.open`, tooltip `Apri la cronologia`) + `_popOutButton(_pGit)`; ⤢ pushes `ProjectHistoryScreen` like `_openCodeGraph`. The floating `_pGit` shows `CompactGitCard` too.
  - Delete what only «Sincronizza» used; keep `projectCommitsProvider` etc. only where something still reads them (`grep` before deleting).
  - `.claude/CLAUDE.md` «Mappa»: one line — `**Cronologia** (`lib/core/git_history/` Dart puro + `features/dashboard/history/`): log coi rami, diff affiancato, prova nel tempo (`.git/brainiac/time_travel.json`, l'agente non scrive finché dura: `time_travel_guard.dart`), rami e riserve, salva/pubblica/aggiorna solo fast-forward; «Sincronizza» non c'è più. Design: `docs/superpowers/specs/2026-11-10-project-history-design.md`.`
  - `HISTORY_PNG=<folder> flutter test test/features/dashboard/history/history_png_test.dart` writes `card.png`, `history.png`, `diff.png`, `trial.png` using `loadDashboardPngFonts`/`drawDashboardPng` from `test/features/dashboard/dashboard_png.dart`; skipped without the variable.

- [ ] **Step 1: Failing tests**: `card shows last commits and opens the history with ⤢`; `card in a non-git folder shows Inizializza git`; `card shows the banner when a trial state exists`; `no Sync tooltip anywhere on the project page`; `popped-out git panel shows the compact card`.
- [ ] **Step 2: Run** `flutter test test/features/dashboard/history/compact_card_test.dart test/features/dashboard/project_detail_screen_test.dart` — FAIL.
- [ ] **Step 3: Implement, delete the old code, update the two existing tests, add the map line.**
- [ ] **Step 4: Run** `dart format lib test && flutter analyze && flutter test` — all green.
- [ ] **Step 5: Render PNGs** `HISTORY_PNG=/tmp/claude-1000/…/scratchpad/hist flutter test test/features/dashboard/history/history_png_test.dart` and open each PNG; compare with the three mockups.
- [ ] **Step 6: Commit** `feat(history): compact git card replaces Sincronizza`

### Task 16: Live check and wrap-up

**Files:**
- Create: `test/live/history_live_check_test.dart`
- Modify: spec «Esito» section

**Interfaces:**
- Consumes: Tasks 5, 6, 10; client built the way `test/live/kit_live_check_test.dart` builds it; `test/live/live_guards.dart`.

- [ ] **Step 1: Write** the live test, skipped unless `HISTORY_LIVE=1`: on a temp clone of this repo, `summarize` and `explainBlock` on HEAD return non-empty text and a `Rischio:` line; `enter`/`returnToPresent` round trip on the clone with a dirty file.
- [ ] **Step 2: Run** with the GPU free: `HISTORY_LIVE=1 flutter test test/live/history_live_check_test.dart` — PASS (if the GPU is busy, say so and leave it to the user).
- [ ] **Step 3: Write** `## Esito` at the end of the spec: what was built, deviations, live result.
- [ ] **Step 4: Full gates** `dart format lib test && flutter analyze && flutter test`.
- [ ] **Step 5: Commit** `test(history): live check of summaries and time travel`; then `git switch main && git merge --no-ff feat/project-history`. No push.
