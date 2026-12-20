# Variabili del `.env` su GitHub (parte A) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** from the «Variabili d'ambiente» panel, see which `.env` variables are on GitHub (Actions secrets and variables) and send the chosen ones, one by one or as one whole-file secret, through the user's `gh`.

**Architecture:** a pure-Dart core in `lib/core/services/github/` (`GhSecrets` runs `gh secret|variable` with the value on stdin; `GithubEnvSyncStore` keeps salted fingerprints of what left; `github_env_plan.dart` computes row states, refusals, the whole-file content and the confirmation sentence). The panel reaches it through an injectable `EnvGithubOps` (fake in tests, like `EnvGitOps`) and a small `EnvGithubController`; the section and the send dialog are their own widgets.

**Tech Stack:** Dart 3.14 / Flutter 3.50, Riverpod, `package:material_ui/material_ui.dart`, `crypto` (already a dependency), `url_launcher` (already a dependency), the system `gh` 2.46.

**Spec:** `docs/superpowers/specs/2026-11-23-env-github-design.md` (§6.1–§6.4, §6.8–§6.12).

## Global Constraints

- Branch `feat/env-github-secrets`, cut from local `main` `46aa400d` (rebased there after the gateway merge). No push, no merge.
- A value goes to `gh` **only on stdin**: never `--body`, never `-f`, never a temporary file, never in an argument, a log, an exception text or a test failure message.
- Always `-R owner/name` (validated with `isGithubRepoName`); never the current directory.
- Under `flutter test` the app's default runners spawn nothing (`gh`, `git`): they answer like `_appGh` in `gh_client.dart` (exit 127 «disabilitato nei test»).
- No new `pubspec` dependency.
- GitHub names: `^[A-Za-z_][A-Za-z0-9_]*$`, not starting with `GITHUB_` (any case), compared upper-case. Value limit 48 KB (`48 * 1024` bytes of UTF-8; for the whole file, of the base64 text). Changed-on-GitHub slack: 2 minutes. Default whole-file secret name: `ENV_FILE_B64`.
- Registry: `~/.brainiac/github_env_sync.json`, `{"schema": 1, "repos": {...}}`, mode 0600, temporary file then rename, unreadable or newer schema reads as empty.
- UI strings in Italian, in the panel's words; widgets from `package:material_ui/material_ui.dart`, icons from `AppIcons`, dialogs with `showRoomDialog`/`RoomDialog`.
- Commits: semantic, in English, what + why, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Gates before saying done: `dart format lib test && flutter analyze && flutter test` (the full suite runs in the background: it takes minutes).

## Review Focus

- A `.env` with a name written twice: the **last** line's value is the one compared and sent (Task 5 test `duplicate name uses its last line`).
- A value with an inner line break (`"a\nb"` written with the escape) is sendable; only a value **ending** in `\r` or `\n` is refused (Task 5 test `inner newline passes, trailing newline refused`).
- Two `.env` names equal once upper-cased (`apiKey`, `APIKEY`): the second is refused, the first goes (Task 5 test `case collision refuses the second`).
- `gh … --json` answering junk, a row without `updatedAt`, or a date with an offset: rows skipped or parsed, never a crash (Task 3 test `malformed rows are skipped`).
- Unsaved edits in the panel: «Manda a GitHub…» is off with «Salva prima le modifiche», and the badges read the saved file, not the draft (Task 9 test `draft disables send and badges read the saved file`).

---

### Task 1: `runGhProcess` hands `gh` a value on stdin

**Files:**
- Modify: `lib/core/services/github/gh_process.dart`
- Test: `test/core/services/github/gh_process_test.dart`

**Interfaces:**
- Produces: `Future<ProcessRunResult> runGhProcess(List<String> args, {String executable = 'gh', Duration timeout = const Duration(seconds: 20), String? workingDirectory, Map<String, String> environment = kGhEnvironment, String? stdinText})`.

- [ ] **Step 1: Write the failing tests** (real `cat` as the executable)

```dart
test('stdinText reaches the process, then stdin closes', () async {
  final r = await runGhProcess(const [], executable: 'cat', stdinText: 'v=1\nx');
  expect(r.exitCode, 0);
  expect(r.stdout, 'v=1\nx');
});

test('without stdinText stdin closes at once', () async {
  final r = await runGhProcess(const [], executable: 'cat');
  expect(r.exitCode, 0);
  expect(r.stdout, '');
});
```

- [ ] **Step 2: Run them, expect the first to fail to compile** (`stdinText` unknown)

Run: `flutter test test/core/services/github/gh_process_test.dart`

- [ ] **Step 3: Implement** — when `stdinText` is non-null, `process.stdin.write(stdinText)` (UTF-8) then close; otherwise close at once as today. Errors writing stdin (the process died) are swallowed like the close. Update the doc comment: the value never goes in the arguments.

- [ ] **Step 4: Run the file, expect PASS**

- [ ] **Step 5: Commit** — `feat(github): runGhProcess can hand gh a value on stdin`

---

### Task 2: `ProjectEnvFile.linesFor` — the original lines of some names

**Files:**
- Modify: `lib/core/services/cloud/project_env_file.dart`
- Test: `test/core/services/cloud/project_env_file_test.dart`

**Interfaces:**
- Produces: `String linesFor(Iterable<String> names)` on `ProjectEnvFile`: for each name of [names] present in the file, its **last** line as written (with `export `, quotes, trailing comment), in file order, each followed by `\n`; no comment lines, no blank lines, no BOM. Names absent from the file are skipped. Empty string when none.

- [ ] **Step 1: Write the failing tests**

```dart
test('linesFor keeps the written lines of the chosen names', () {
  final env = ProjectEnvFile.parse(
    '﻿# c\nexport A="x \$y" # n\r\nB=1\nA=\'last\'\nC=3',
  );
  expect(env.linesFor({'C', 'A'}), "A='last'\nC=3\n");
  expect(env.linesFor({'Z'}), '');
});
```

- [ ] **Step 2: Run, expect FAIL** (`linesFor` undefined)

Run: `flutter test test/core/services/cloud/project_env_file_test.dart`

- [ ] **Step 3: Implement** with the existing `_lines` (pick the last index of each wanted name, keep file order, write `text` + `\n`).

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(cloud): ProjectEnvFile.linesFor keeps the written lines of some names`

---

### Task 3: `GhSecrets` — list and set secrets and variables through `gh`

**Files:**
- Create: `lib/core/services/github/gh_secrets.dart`
- Test: `test/core/services/github/gh_secrets_test.dart`

**Interfaces:**
- Consumes: `runGhProcess(..., stdinText:)` (Task 1); `GhCallFailed`, `isGithubRepoName` (`gh_client.dart`); `ProcessRunResult`.
- Produces:
  - `typedef GhInputRunner = Future<ProcessRunResult> Function(List<String> args, {String? input});`
  - `Future<ProcessRunResult> appGhInput(List<String> args, {String? input})` — `runGhProcess(args, stdinText: input)`; under `FLUTTER_TEST=true` returns `ProcessRunResult.failed('gh disabilitato nei test', exitCode: 127)`.
  - `bool isGithubSecretName(String name)`.
  - `class GhEnvLevel` — `const GhEnvLevel.repository()`, `const GhEnvLevel.environment(String name)`, `String? get environment`, `String get key` (`'repo'` or `'env:<name>'`), `static GhEnvLevel fromKey(String key)` (unknown → repository), `List<String> get flags` (`[]` or `['--env', name]`), value equality, `String get label` (`'repository'` / `'ambiente <name>'`).
  - `class GhSecretRow { final String name; final DateTime updatedAt; }` (name upper-cased).
  - `class GhVariableRow { final String name; final String value; final DateTime updatedAt; }` (name upper-cased).
  - `class GhSecrets { GhSecrets(GhInputRunner run); Future<List<GhSecretRow>> listSecrets(String repo, GhEnvLevel level); Future<List<GhVariableRow>> listVariables(String repo, GhEnvLevel level); Future<List<String>> listEnvironments(String repo); Future<bool?> isPublic(String repo); Future<ProcessRunResult> setSecret(String repo, GhEnvLevel level, String name, String value); Future<ProcessRunResult> setVariable(String repo, GhEnvLevel level, String name, String value); }` — `isPublic`: `repo view <repo> --json visibility`, `PUBLIC` → true, `PRIVATE`/`INTERNAL` → false, a failure or anything else → null (added after the builder check: the encrypted copy warns in a public repo).
  - `String withoutValue(String text, String value)` — [text] with every occurrence of [value] (when ≥ 4 characters) replaced by `[valore nascosto]`.

Exact argument lists (the tests pin them):

| Call | Arguments |
|---|---|
| `listSecrets` | `secret list -R <repo> [--env <e>] --json name,updatedAt` |
| `listVariables` | `variable list -R <repo> [--env <e>] --json name,value,updatedAt` |
| `listEnvironments` | `api repos/<repo>/environments?per_page=100` |
| `isPublic` | `repo view <repo> --json visibility` |
| `setSecret` | `secret set <NAME> -R <repo> [--env <e>]`, input = value |
| `setVariable` | `variable set <NAME> -R <repo> [--env <e>]`, input = value |

Lists throw `GhCallFailed.from(result)` when not ok; `listEnvironments` returns `[]` on a 404 (`stderr` contains `HTTP 404`). `set*` throw `ArgumentError` for a bad repo, name or environment (empty, starting with `-`, containing a line break) **before** running anything, and return the `ProcessRunResult` otherwise.

- [ ] **Step 1: Write the failing tests** with a recorder `(args, {input}) async { calls.add((args, input)); return reply; }`:
  - `listSecrets reads names and dates` — reply `[{"name":"api_key","updatedAt":"2026-11-20T10:00:00Z"}]` → one row `API_KEY`, `DateTime.utc(2026,11,20,10)`; args as the table, with and without `GhEnvLevel.environment('production')`.
  - `listVariables reads values` — `[{"name":"URL","value":"https://x","updatedAt":"2026-11-20T10:00:00+01:00"}]` → value `https://x`, date `DateTime.utc(2026,11,20,9)`.
  - `malformed rows are skipped` — reply `[{"name":1},{"updatedAt":"x"},{"name":"OK","updatedAt":"2026-11-20T10:00:00Z"},"junk"]` → only `OK`; reply `not json` → `GhCallFailed`.
  - `the value goes on stdin only` — `setSecret('o/r', repo, 'API_KEY', 'sk-test-0001')`: recorded input `sk-test-0001`, and no argument contains `sk-test-0001`; args exactly `['secret','set','API_KEY','-R','o/r']`; `setVariable` with environment adds `['--env','production']`.
  - `bad inputs never reach gh` — repo `o/r;x`, name `1A`, name `GITHUB_TOKEN`, environment `-x` → `ArgumentError`, recorder empty.
  - `environments list and 404` — reply `{"total_count":1,"environments":[{"name":"production"}]}` → `['production']`; failed reply with stderr `HTTP 404: Not Found` → `[]`.
  - `isGithubSecretName` — true: `A`, `_x`, `ENV_FILE_B64`; false: ``, `1A`, `A-B`, `A.B`, `github_x`, `GITHUB_X`.
  - `withoutValue hides the value` — `withoutValue('error sk-test-0001 x', 'sk-test-0001')` → `'error [valore nascosto] x'`; a value of 3 characters is left alone.
  - `appGhInput spawns nothing under flutter test` — exit 127.

- [ ] **Step 2: Run, expect FAIL** (file missing)

Run: `flutter test test/core/services/github/gh_secrets_test.dart`

- [ ] **Step 3: Implement** `gh_secrets.dart`. Dates with `DateTime.tryParse(...)?.toUtc()`; a row without a valid name or date is skipped.

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(github): GhSecrets lists and sets Actions secrets and variables, value on stdin`

---

### Task 4: `GithubEnvSyncStore` — what left, as salted fingerprints

**Files:**
- Create: `lib/core/services/github/github_env_sync_store.dart`
- Test: `test/core/services/github/github_env_sync_store_test.dart`

**Interfaces:**
- Consumes: `GhEnvLevel` (Task 3).
- Produces:
  - `enum SentKind { secret, variable, file }`
  - `class SentRecord { const SentRecord({required SentKind kind, required String salt, required String sha256, required DateTime sentAt, List<String> names = const []}); bool matches(String value); Map<String, Object?> toJson(); static SentRecord? fromJson(Object? json); }`
  - `SentRecord fingerprintOf(String value, {required SentKind kind, required DateTime at, List<String> names = const [], Random? random})` — salt = 16 random bytes (`Random.secure()` by default) as hex; `sha256` = hex of `sha256(saltBytes + utf8(value))` (`package:crypto`).
  - `class RepoSync { const RepoSync({GhEnvLevel level = const GhEnvLevel.repository(), String? fileSecret, Map<String, SentRecord> sent = const {}}); }` — `sent` keyed `'<level.key>|<NAME>'`.
  - `class GithubEnvSyncStore { const GithubEnvSyncStore({String? home}); File get file; Map<String, RepoSync> load(); void save(Map<String, RepoSync> repos); void recordSent(String repo, GhEnvLevel level, String name, SentRecord record); void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}); }` — path `<home or $HOME>/.brainiac/github_env_sync.json`; write like `CloudEngineStore` (parent created, temporary file, `chmod 600`, rename).

- [ ] **Step 1: Write the failing tests** (temporary `home`):
  - `round trip` — `recordSent` then `load` gives the record; `matches('v1')` true, `matches('v2')` false.
  - `the file holds no value` — after `recordSent(…, fingerprintOf('sk-test-0001', …))` the file text does not contain `sk-test-0001`; its mode is `0600`.
  - `a new salt every time` — two `fingerprintOf('same', …)` differ in `salt` and `sha256`.
  - `unreadable or newer schema reads as empty` — file `{` → `{}`; `{"schema": 2, "repos": {...}}` → `{}`.
  - `rememberChoice keeps the sent records` — level `environment('production')` and `fileSecret: 'ENV_FILE_B64'` survive a reload, old records untouched.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/github/github_env_sync_store_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(github): GithubEnvSyncStore remembers salted fingerprints of what was sent`

---

### Task 5: `github_env_plan.dart` — states, refusals, whole file, confirmation

**Files:**
- Create: `lib/core/services/github/github_env_plan.dart`
- Test: `test/core/services/github/github_env_plan_test.dart`

**Interfaces:**
- Consumes: Tasks 2–4.
- Produces:
  - `const int kGithubValueMaxBytes = 48 * 1024;` `const Duration kGithubChangeSlack = Duration(minutes: 2);` `const String kDefaultFileSecret = 'ENV_FILE_B64';`
  - `enum GithubRowState { absent, variableSame, variableDiffers, secretCurrent, secretStale, secretChangedOnGithub, secretUnknown }`
  - `Map<String, GithubRowState> githubStatesFor({required ProjectEnvFile env, required List<GhSecretRow> secrets, required List<GhVariableRow> variables, required RepoSync? sync, required GhEnvLevel level})` — keyed by the `.env` name as written; value of a name = `env.valueOf(name)` (last line).
  - `String githubBadge(GithubRowState s)` — exact: `absent` → `''`; `variableSame` → `'GitHub: variabile, uguale'`; `variableDiffers` → `'GitHub: variabile, diversa'`; `secretCurrent` → `'GitHub: segreto, aggiornato'`; `secretStale` → `'GitHub: segreto, da aggiornare'`; `secretChangedOnGithub` → `'GitHub: segreto, cambiato su GitHub'`; `secretUnknown` → `'GitHub: segreto, valore sconosciuto'`.
  - `List<String> onlyOnGithub({required ProjectEnvFile env, required List<GhSecretRow> secrets, required List<GhVariableRow> variables})` — GitHub names (upper) with no `.env` name equal once upper-cased, sorted, without the names of whole-file secrets recorded in `sync` (caller passes them via `exclude`). Signature: add `{Set<String> exclude = const {}}`.
  - `class FileSecretState { final String name; final int count; final GithubRowState state; }` and `List<FileSecretState> fileSecretsOf({required ProjectEnvFile env, required List<GhSecretRow> secrets, required RepoSync? sync, required GhEnvLevel level})` — for every `SentKind.file` record of this level: content recomposed with `env.linesFor(record.names)`; state `secretCurrent` / `secretStale` / `secretChangedOnGithub` (same rules as a secret); a record whose secret is gone from GitHub is left out.
  - `String? sendRefusal(String name, String? value, {required Set<String> takenUpper})` — null when sendable, otherwise exactly one of: `'nome non valido per GitHub (lettere, cifre e _; non GITHUB_)'`, `'stesso nome di un\'altra variabile, per GitHub'`, `'valore vuoto'`, `'finisce con un a capo: gh lo toglierebbe'`, `'più di 48 KB'`. Checked in that order.
  - `String fileSecretContent(ProjectEnvFile env, Iterable<String> names) => env.linesFor(names);` and `String fileSecretValue(String content)` — `base64Encode(utf8.encode(content))`, one line.
  - `enum SendMode { perName, wholeFile }` and `class SendChoice { const SendChoice(this.name, this.kind); final String name; final SentKind kind; }`
  - `String describeSend({required String? login, required String repo, required GhEnvLevel level, required SendMode mode, required List<SendChoice> choices, String? fileSecret, DateTime? fileSecretUpdatedAt})`.

State rules for a secret named `N` (upper) at `level`: record `r = sync.sent['${level.key}|$N']`; no record → `secretUnknown`; GitHub `updatedAt` after `r.sentAt + kGithubChangeSlack` → `secretChangedOnGithub`; `r.matches(value)` → `secretCurrent`; else `secretStale`. A name that is both a secret and a variable on GitHub reads as the secret.

Exact sentences of `describeSend` (one per mode; `login` null drops « come <login>»; lists are the names joined with `, `; singular/plural `1 segreto`/`2 segreti`, `1 variabile`/`2 variabili`; a zero part is left out):
- per name: `Manda a GitHub come cm999club: 2 segreti (A, B) e 1 variabile (C) → cm999club/verdeurbano, repository.`
- whole file, secret exists: `Manda a GitHub come cm999club: il segreto ENV_FILE_B64 con un file di 9 variabili → cm999club/verdeurbano, ambiente production. Sostituisce quello che c'è (aggiornato il 18/07/2026).`
- whole file, new: same first sentence, then `Il segreto è nuovo.`

- [ ] **Step 1: Write the failing tests:**
  - every `GithubRowState` from a hand-built `RepoSync` (use `fingerprintOf` with a fixed `Random(1)`), including `changed on GitHub after 2 minutes` (updatedAt = sentAt + 3 min → changed; + 1 min → current).
  - `duplicate name uses its last line` — `.env` `A=old\nA=new`, record of `new` → `secretCurrent`.
  - `inner newline passes, trailing newline refused` — `sendRefusal('A', 'a\nb', …)` null; `'ab\n'` and `'ab\r'` refused with the exact text.
  - `case collision refuses the second` — names in order `apiKey`, `APIKEY`: the caller passes `takenUpper` built from earlier names; second → `'stesso nome di un\'altra variabile, per GitHub'`.
  - `49 152 bytes pass, one more is refused`.
  - `onlyOnGithub` — `.env` `api_key`, GitHub `API_KEY`, `SUPABASE_ACCESS_TOKEN` → `['SUPABASE_ACCESS_TOKEN']`; with `exclude: {'ENV_FILE_B64'}` the file secret is not listed.
  - `fileSecretValue` decodes back to `fileSecretContent`; content of `{'B','A'}` keeps file order.
  - the three `describeSend` sentences, verbatim.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/github/github_env_plan_test.dart`

- [ ] **Step 3: Implement** (pure Dart, no IO).

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(github): plan what a .env sends to GitHub, its states and the confirmation`

---

### Task 6: `EnvGithubOps` and `EnvGithubController`

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_github_ops.dart`
- Test: `test/features/ai_assistant/widgets/env_github_ops_test.dart`

**Interfaces:**
- Consumes: Tasks 3–5; `GhClient`, `GhAuth` (`gh_client.dart`); `readProjectRepo`, `runGit` (`project_repo.dart`); `PackageService().installPackages(['gh'])`; `launchUrl` (`url_launcher`).
- Produces:
  - `enum GithubReach { ghMissing, notLoggedIn, noRepo, failed, ready }`
  - `class EnvGithubSnapshot { const EnvGithubSnapshot({required GithubReach reach, String? login, String? repo, bool? isPublic, GhEnvLevel level = const GhEnvLevel.repository(), List<GhSecretRow> secrets = const [], List<GhVariableRow> variables = const [], RepoSync? sync, String? error}); }` — `isPublic` from `GhSecrets.isPublic` when the repo is known (null when unknown; never fails the snapshot).
  - `class SendOutcome { const SendOutcome(this.name, {this.error}); final String name; final String? error; bool get ok => error == null; }`
  - `abstract class EnvGithubOps { Future<EnvGithubSnapshot> read(String projectPath, {GhEnvLevel? level}); Future<List<String>> environments(String repo); Future<SendOutcome> send(String repo, GhEnvLevel level, String name, SentKind kind, String value, {List<String> names = const []}); void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}); Future<void> openSettings(String repo); Future<bool> installGh(); }`
  - `class ProcessEnvGithubOps implements EnvGithubOps { ProcessEnvGithubOps({GhInputRunner? gh, GitRunner? git, GithubEnvSyncStore store = const GithubEnvSyncStore(), Future<void> Function(Uri)? openUrl}); }` — defaults: `appGhInput`; git = `runGit`, or under `FLUTTER_TEST` a runner answering «not a repository» (as `projectRepoGitProvider`).
  - `class EnvGithubController extends ChangeNotifier { EnvGithubController(this.ops, this.projectPath); EnvGithubSnapshot? get snapshot; bool get loading; Future<void> reload({GhEnvLevel? level}); }`

`read` order: `GhClient(...).auth()` (127 → `ghMissing`; not logged in → `notLoggedIn`; `GhCallFailed` → `failed` with its line); `readProjectRepo` (no GitHub repo → `noRepo`); level = given, else `store.load()[repo]?.level`, else repository; then `listSecrets` + `listVariables` (a `GhCallFailed` → `failed`). `send` = `setSecret`/`setVariable` (`file` kind sends a secret); on success `store.recordSent(..., fingerprintOf(value, kind: kind, at: DateTime.now().toUtc(), names: names))`; on failure `SendOutcome(name, error: withoutValue(<first non-empty stderr line, or 'gh: exit N'>, value))`. `openSettings` opens `https://github.com/<repo>/settings/secrets/actions`.

- [ ] **Step 1: Write the failing tests** with a scripted `GhInputRunner` (answers by first two args) and a scripted `GitRunner`, temp `home` for the store:
  - `gh missing` (127) → `ghMissing`; `auth status` output without a login → `notLoggedIn`; git answering no origin → `noRepo`.
  - `ready snapshot` — repo `o/r`, one secret and one variable read back, level from the store's `rememberChoice` (`environment('production')` → the list args carry `--env production`).
  - `send records only on success` — success: `store.load()['o/r']!.sent['repo|API_KEY']` matches the value; failure with stderr `HTTP 403: sk-test-0001 forbidden` → `SendOutcome.error` `'HTTP 403: [valore nascosto] forbidden'` and no record.
  - `the default runners spawn nothing under flutter test` — `ProcessEnvGithubOps().read(tmp)` → `ghMissing`.
  - `controller notifies around reload` — `loading` true during, snapshot set after.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_github_ops_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(env): EnvGithubOps reads and sends a project's variables through gh`

---

### Task 7: The «GITHUB» section of the panel

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_github_section.dart`
- Test: `test/features/ai_assistant/widgets/env_github_section_test.dart`

**Interfaces:**
- Consumes: Tasks 5–6.
- Produces: `class EnvGithubSection extends StatelessWidget { const EnvGithubSection({super.key, required EnvGithubSnapshot? snapshot, required bool loading, required ProjectEnvFile saved, required bool dirty, required VoidCallback onSend, required VoidCallback onRecheck, required VoidCallback onOpen, required VoidCallback onInstall}); }`

What it shows (keys in brackets):
- title row `GITHUB · <repo> · <level.label> · come <login>` (`env-gh-title`); while `snapshot == null` or `loading` a small progress line `Leggo GitHub…`;
- `ghMissing`: `gh non è installato.` + button `Installa (apt)` (`env-gh-install`);
- `notLoggedIn`: `GitHub non è collegato: nel terminale` + selectable `gh auth login`;
- `noRepo`: `Il progetto non è su GitHub: pubblicalo dalla card GIT.`;
- `failed`: the error line;
- `ready`: summary `N segreti e M variabili dal .env · K da aggiornare` (only the parts > 0; `Nessuna variabile del .env su GitHub` when none), `Solo su GitHub: A, B e altri 3` (first 2 names then the count; `env-gh-only`), one line per `fileSecretsOf` entry `ENV_FILE_B64 · file intero, 12 variabili · da aggiornare` (`env-gh-file-<name>`); buttons `Manda a GitHub…` (`env-gh-send`, disabled with tooltip `Salva prima le modifiche` while `dirty`), `Ricontrolla` (`env-gh-recheck`), `Apri su GitHub` (`env-gh-open`).

- [ ] **Step 1: Write the failing widget tests** — one per reach state with the exact texts above; `ready` with 2 secrets (one stale), 1 variable, 5 names only on GitHub, one file secret: summary `2 segreti e 1 variabile dal .env · 1 da aggiornare`, `Solo su GitHub: A_ONLY, B_ONLY e altri 3`; `dirty: true` → `env-gh-send` disabled; taps call the callbacks.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_github_section_test.dart`

- [ ] **Step 3: Implement** (`GlassCard`-free: a plain padded column like the panel's warning rows; `AppIcons` for the buttons).

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(env): GitHub section of «Variabili d'ambiente»`

---

### Task 8: The «Manda a GitHub…» dialog

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_github_send_dialog.dart`
- Test: `test/features/ai_assistant/widgets/env_github_send_dialog_test.dart`

**Interfaces:**
- Consumes: Tasks 3–6.
- Produces: `Future<bool> showEnvGithubSendDialog(BuildContext context, {required EnvGithubOps ops, required String projectPath, required EnvGithubSnapshot snapshot, required ProjectEnvFile saved})` — true when something was sent (the caller reloads).

Behaviour (keys in brackets):
- «Dove»: `Repository` / `Ambiente` with a dropdown of `ops.environments(repo)` (`env-gh-level`); choosing a level calls `ops.read(projectPath, level:)` and recomputes states.
- «Come»: `Una variabile per volta` / `Il file intero in un segreto` (`env-gh-mode`), with a name field (`env-gh-file-name`, default `snapshot.sync?.fileSecret ?? kDefaultFileSecret`, validated with `isGithubSecretName`).
- one row per distinct `.env` name (`env-gh-row-<name>`): checkbox, name, kind dropdown `segreto`/`variabile` (per-name mode only; default `variabile` when the state is `variableSame`/`variableDiffers`, else `segreto`), state text from `githubBadge` (or `non su GitHub`), or the `sendRefusal` reason with the checkbox disabled. Preselected: states `secretStale` and `variableDiffers`.
- footer lines: `I segreti non si rileggono: li usano solo i workflow.` always; `Le variabili si leggono in chiaro da chi vede il repo.` when a chosen row is a variable; then the `describeSend` sentence (`env-gh-summary`).
- whole-file mode: refused when the base64 value exceeds `kGithubValueMaxBytes` (`'più di 48 KB'` under the summary, button off).
- primary `Manda N` (`env-gh-go`), off with zero choices; while sending, one line per name `✓ NAME` / `✗ NAME — <error>` (`env-gh-result-<name>`), sends in order, a failure does not stop the rest; then the primary becomes `Chiudi`.
- after a send, `ops.rememberChoice(repo, level:, fileSecret:)` (file name only in whole-file mode).

- [ ] **Step 1: Write the failing widget tests** with a fake `EnvGithubOps` that records `send` calls:
  - preselection: a stale secret and a differing variable start checked, others not; a name `my.key` shows the refusal and cannot be checked.
  - per-name send: choose `API_KEY` (segreto) and `URL` (variabile) → summary text exact; `Manda 2` sends both, in `.env` order, values from `saved` (never the draft), kinds as chosen; results lines `✓ API_KEY`, `✓ URL`.
  - whole file: switch mode, choose 3 names → one `send(..., 'ENV_FILE_B64', SentKind.file, fileSecretValue(fileSecretContent(saved, names)), names: [...])`; summary says `Sostituisce quello che c'è (aggiornato il …)` when the secret exists.
  - failure keeps going: first send fails → `✗ API_KEY — HTTP 403: …`, second still sent.
  - environment: picking `production` calls `ops.read(projectPath, level: GhEnvLevel.environment('production'))` and the sends carry that level.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_github_send_dialog_test.dart`

- [ ] **Step 3: Implement** with `showRoomDialog` + `RoomDialog(size: RoomDialogSize.wide)`.

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(env): «Manda a GitHub…» sends chosen variables or the whole file`

---

### Task 9: Wire it into «Variabili d'ambiente»

**Files:**
- Modify: `lib/features/ai_assistant/widgets/project/project_env_panel.dart`
- Test: `test/features/ai_assistant/widgets/project_env_panel_test.dart`

**Interfaces:**
- Consumes: Tasks 5–8.
- Produces: `ProjectEnvPanel({..., EnvGithubOps? githubOps})` — null means `ProcessEnvGithubOps()`.

Changes: an `EnvGithubController` created in `initState` (disposed), loaded once; the section after «Aggiungi variabile» inside the `ListView`; per-row badge text (`env-gh-badge-<name>`, small, before the action buttons) from `githubStatesFor` on the **saved** file (`ProjectEnvFile.parse(_onDisk)`); `onSend` opens the dialog then reloads when it returns true; reload after a successful «Salva» and after «Ricarica».

- [ ] **Step 1: Write the failing widget tests** (existing `pump` gets a `githubOps` parameter, default a fake answering `noRepo` so the old tests keep passing):
  - `badges read GitHub` — fake ready snapshot with `ANTHROPIC_API_KEY` stale → `GitHub: segreto, da aggiornare` beside that row.
  - `draft disables send and badges read the saved file` — edit `PORT` without saving: `env-gh-send` disabled (tooltip `Salva prima le modifiche`); the badge of `PORT` still reflects the saved value.
  - `send dialog opens and reloads` — tap `env-gh-send`, send, close → the fake's `read` was called again.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/project_env_panel_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run the panel and engine panel tests, expect PASS**

Run: `flutter test test/features/ai_assistant/widgets/`

- [ ] **Step 5: Commit** — `feat(env): «Variabili d'ambiente» shows and sends its variables to GitHub`

---

### Task 10: Guards

**Files:**
- Modify: `lib/features/ai_assistant/services/credential_file_guard.dart`
- Modify: `test/features/ai_assistant/credential_file_guard_test.dart`
- Modify: `test/features/terminal/publishes_outward_test.dart`
- Modify: `test/core/services/cloud/cloud_key_sinks_guard_test.dart`

**Interfaces:**
- Produces: `kAppStateFileNames` gains `'github_env_sync.json'`.

- [ ] **Step 1: Write the failing tests:**
  - credential guard: `credentialFileRefusal('cat ~/.brainiac/github_env_sync.json')` is not null.
  - publishes outward: `gh secret set API_KEY -R o/r`, `gh variable set URL --env production`, `gh secret delete API_KEY`, `gh secret set -f .env` → true; `gh secret list`, `gh variable list --json name` → false. (These pass already: they pin today's behaviour.)
  - sinks guard: `_keyFiles()` also lists `lib/core/services/github/gh_secrets.dart`, `github_env_sync_store.dart`, `github_env_plan.dart` and the three `env_github_*.dart` widgets; the sink pattern's `stdout`/`stderr` alternative becomes `(?<![.\w])(?:stdout|stderr)\s*\.` (the process's own streams, not a result's fields).

- [ ] **Step 2: Run, expect the credential guard test to FAIL**

Run: `flutter test test/features/ai_assistant/credential_file_guard_test.dart test/features/terminal/publishes_outward_test.dart test/core/services/cloud/cloud_key_sinks_guard_test.dart`

- [ ] **Step 3: Implement** the one-line set change.

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `test(env): guards for GitHub secrets — publication, registry name, no log sinks`

---

### Task 11: Live check, map, spec outcome

**Files:**
- Create: `test/live/env_github_live_check_test.dart`
- Modify: `.claude/CLAUDE.md` (Mappa: new bullet «Variabili su GitHub»)
- Modify: `docs/superpowers/specs/2026-11-23-env-github-design.md` (append `## 10. Esito` for part A)

- [ ] **Step 1: Write the live check**, skipped unless `ENV_GITHUB_LIVE=1` and `ENV_GITHUB_LIVE_REPO=<owner/name>`: with the real `gh`, `setSecret` and `setVariable` named `BRAINIAC_LIVE_CHECK_SECRET` / `BRAINIAC_LIVE_CHECK_VAR` with fake values (`fake-<timestamp>`), list both back (secret by name, variable by value), then `gh secret delete` / `gh variable delete` them (cleanup in `addTearDown`). Header comment: run only with the person's ok; it writes to GitHub.

- [ ] **Step 2: Verify it is skipped in the normal run**

Run: `flutter test test/live/env_github_live_check_test.dart`
Expected: `All tests skipped.`

- [ ] **Step 3: Add the CLAUDE.md bullet** (a few lines: `lib/core/services/github/gh_secrets.dart`, value only on stdin, `~/.brainiac/github_env_sync.json`, the section in «Variabili d'ambiente», the design path) and the spec's «Esito» for part A (what was built, deviations).

- [ ] **Step 4: Full gates** (background; minutes)

Run: `dart format lib test && flutter analyze && flutter test`
Expected: format changes nothing, `No issues found!`, all tests pass (exit 0).

- [ ] **Step 5: Commit** — `docs(env): map entry and outcome of GitHub secrets from the .env`
