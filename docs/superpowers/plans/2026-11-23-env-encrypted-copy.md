# Copia cifrata del `.env` nel repo (parte B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a project keeps an age-encrypted copy of its `.env` (`.env.age`) that goes into the repo with the usual commits, opens only with the person's key, refreshes itself when the person saves the `.env`, and brings the `.env` back on a new PC.

**Architecture:** a pure-Dart core in `lib/core/services/env_vault/`: `AgeCli` drives the system `age`/`age-keygen` with bytes on stdin and stdout (never a secret in an argument), `EnvVaultKeyStore` holds the person's key in `~/.brainiac/env_vault/`, `EnvVault` reads, compares, writes `.env.age` and keeps git from ignoring it. The panels reach it through an injectable `EnvVaultOps` (fake in tests) and an `EnvVaultController`; section and dialogs are their own widgets. Guards: the key file name is refused in `run`, any `AGE-SECRET-KEY-1…` is hidden from the model, and a tracked `.env.age` passes the push check only if it really is an age file.

**Tech Stack:** Dart 3.14 / Flutter 3.50, Riverpod, `package:material_ui/material_ui.dart`, system `age` 1.2.1 (apt, installed by the person through `PackageService`).

**Spec:** `docs/superpowers/specs/2026-11-23-env-github-design.md` (§5.2, §6.5–§6.8, §6.11, §6.12).

## Global Constraints

- Branch `feat/env-encrypted-copy`, cut from the tip of `feat/env-github-secrets`. No push, no merge.
- The secret key never goes in a process argument, a log, an exception text, the project folder, or a test failure message; only on stdin to `age-keygen -y`, and as the `-i <path>` **file** for `age -d`.
- The plaintext `.env` goes to `age` on stdin; the ciphertext comes back on stdout; the app writes `.env.age` itself (never `age -o`).
- Under `flutter test` the app's default runners spawn nothing (`age`, `git`) and the default key store is never read before `age` answers.
- No new `pubspec` dependency.
- Key file: `<home>/.brainiac/env_vault/brainiac-env-key.txt`, mode 0600, folder 0700, temporary file then rename, never overwritten by «Crea» or «Ho già una chiave».
- Copy: `.env.age` at the project root, armored (`-----BEGIN AGE ENCRYPTED FILE-----`), mode 0644, at most 1 MB read; links refused.
- Secret key shape: `AGE-SECRET-KEY-1` + 58 characters of `QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L` (74 in all); recipient `age1` + 58 of `qpzry9x8gf2tvdw0s3jn54khce6mua7l`.
- `.gitignore` negation lines, appended only when git ignores `.env.age`: `# copia cifrata del .env (BrainiacPlus)` then `!.env.age`.
- UI strings in Italian; `package:material_ui/material_ui.dart`, `AppIcons`, `showRoomDialog`/`RoomDialog`.
- Commits: semantic, English, what + why, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Gates: `dart format lib test && flutter analyze && flutter test` (full suite in the background).

## Review Focus

- A `.env.age` that the person's key does not open (someone else's): never rewritten, not even after a save (Task 3 test `a foreign copy is never rewritten`).
- A `.env` saved with no change to its content: the copy is not rewritten (age output is random, a rewrite would make a diff each save) (Task 3 test `same content writes nothing`).
- A `.gitignore` with `.env*`: after the first copy, `git check-ignore .env.age` is false on a **real** repo (Task 3 test `a .env* rule gets a negation`, real `git` in a temp dir).
- Restoring into a project whose `.env` is tracked by git: refused, nothing written (Task 5 test `restore refuses a tracked .env`).
- A pasted key with spaces, a trailing newline or the whole three-line file: accepted (the key line is extracted); a recipient (`age1…`) or random text: refused with a reason (Task 2 test `pasted forms`).

---

### Task 1: `AgeCli` — `age` and `age-keygen` through stdin and stdout

**Files:**
- Create: `lib/core/services/env_vault/age_cli.dart`
- Test: `test/core/services/env_vault/age_cli_test.dart`

**Interfaces:**
- Produces:
  - `class AgeResult { const AgeResult({required int exitCode, required List<int> stdout, required String stderr}); bool get ok; }`
  - `typedef AgeRunner = Future<AgeResult> Function(String executable, List<String> args, {List<int>? input});`
  - `Future<AgeResult> runAgeProcess(String executable, List<String> args, {List<int>? input, Duration timeout = const Duration(seconds: 30)})` — no shell; writes [input] then closes stdin (closes at once without); stdout collected as bytes, stderr decoded leniently; killed at [timeout] → exit 124; missing executable → exit 127.
  - `Future<AgeResult> appAge(String executable, List<String> args, {List<int>? input})` — `runAgeProcess`, but exit 127 `age disabilitato nei test` under `FLUTTER_TEST=true`.
  - `bool isAgeSecretKey(String line)`, `bool isAgeRecipient(String s)`, `String? secretKeyLineIn(String text)` (first trimmed line that `isAgeSecretKey`, case-sensitive upper), `bool looksLikeAgeFile(List<int> head)` (starts with `age-encryption.org/v1\n` or `-----BEGIN AGE ENCRYPTED FILE-----`).
  - `class AgeIdentity { const AgeIdentity({required String fileText, required String secretKey, required String recipient}); }`
  - exceptions: `class AgeMissing implements Exception`, `class AgeNoMatch implements Exception`, `class AgeFailed implements Exception { final String line; }`.
  - `class AgeCli { AgeCli(AgeRunner run); Future<bool> installed(); Future<AgeIdentity> keygen(); Future<String> recipientOf(String identityText); Future<String> encrypt(String recipient, List<int> plaintext); Future<List<int>> decrypt(String identityPath, List<int> ciphertext); }`

Exact invocations (tests pin them):

| Method | Executable, arguments | stdin |
|---|---|---|
| `installed` | `age --version` (true when exit 0) | — |
| `keygen` | `age-keygen` (no arguments) | — |
| `recipientOf` | `age-keygen -y` | identity text |
| `encrypt` | `age -e -a -r <recipient>` | plaintext bytes |
| `decrypt` | `age -d -i <identityPath>` | ciphertext bytes |

Errors: exit 127 → `AgeMissing`; stderr containing `no identity matched` → `AgeNoMatch`; any other non-zero → `AgeFailed(<first non-empty stderr line>)`. `keygen` reads `secretKey` with `secretKeyLineIn(stdout)` and `recipient` from the `# public key: ` line (falls back to `recipientOf`); `recipientOf` returns the first line that `isAgeRecipient`, else `AgeFailed('chiave non valida')`. `encrypt` refuses a recipient that is not `isAgeRecipient` with `ArgumentError` before running.

- [ ] **Step 1: Write the failing tests** with a recorder runner:
  - `invocations` — the table, exactly; the identity text and the plaintext appear only in the recorded `input`, never in `args`.
  - `keygen parses age-keygen` — stdout `# created: 2026-11-23T22:00:00+01:00\n# public key: age1<58>\nAGE-SECRET-KEY-1<58>\n` → fields; `fileText` is the stdout.
  - `errors` — 127 → `AgeMissing`; stderr `age: error: no identity matched any of the recipients\nage: report…` → `AgeNoMatch`; stderr `age: error: bad header` → `AgeFailed('age: error: bad header')`.
  - `shapes` — `isAgeSecretKey` true for a valid 74-character key, false for a lowercase one, a 73-character one, one with `B`/`I`/`O`/`1` in the data part; `secretKeyLineIn('  AGE-SECRET-KEY-1…  \n')` returns the trimmed key; `looksLikeAgeFile` for both headers and false for `KEY=value`.
  - `runAgeProcess with a real program` — `runAgeProcess('cat', [], input: [1,2,3])` stdout `[1,2,3]`; `runAgeProcess('no-such-age', [])` exit 127; `appAge` exit 127 under flutter test.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/env_vault/age_cli_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): AgeCli drives age through stdin and stdout, never a secret in an argument`

---

### Task 2: `EnvVaultKeyStore` — the person's key

**Files:**
- Create: `lib/core/services/env_vault/env_vault_key_store.dart`
- Test: `test/core/services/env_vault/env_vault_key_store_test.dart`

**Interfaces:**
- Consumes: `secretKeyLineIn`, `isAgeSecretKey` (Task 1).
- Produces:
  - `const String kEnvVaultKeyFileName = 'brainiac-env-key.txt';`
  - `class KeyAlreadyThere implements Exception`
  - `class EnvVaultKeyStore { const EnvVaultKeyStore({String? home}); File get file; bool get exists; String? readText(); void write(String identityText); }` — `write` throws `KeyAlreadyThere` when the file (or a link) exists; creates the folder and sets it 0700, writes a temporary file set 0600 before the text, renames.
  - `String? pastedKeyProblem(String pasted)` — null when `secretKeyLineIn(pasted)` finds a key; otherwise `'Questa è la parte pubblica (age1…): serve la chiave segreta, AGE-SECRET-KEY-1…'` when the text holds only a recipient, else `'Non è una chiave di age: deve cominciare con AGE-SECRET-KEY-1'`.
  - `String identityFileFor(String secretKeyLine)` — the text written for a pasted key: `# chiave della copia cifrata del .env (BrainiacPlus)\n<key>\n`.

- [ ] **Step 1: Write the failing tests** (temporary `home`):
  - `write then read`, folder mode `0700`, file mode `0600`, `exists` true.
  - `never overwrites` — a second `write` throws `KeyAlreadyThere`, the first text stays; a link at the key path also throws.
  - `pasted forms` — `'  AGE-SECRET-KEY-1…\n'`, the three-line `age-keygen` output → null; `'age1…'` → the public-key text; `'ciao'` → the shape text.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/env_vault/env_vault_key_store_test.dart`

- [ ] **Step 3: Implement** (mirror `CloudEngineStore`'s write: parent created, temporary file, `chmod 600`, rename; then `chmod 700` on the folder).

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): EnvVaultKeyStore keeps the person's age key, private and never overwritten`

---

### Task 3: `EnvVault` — status, refresh and open of `.env.age`

**Files:**
- Create: `lib/core/services/env_vault/vault_git_ops.dart`
- Create: `lib/core/services/env_vault/env_vault.dart`
- Test: `test/core/services/env_vault/env_vault_test.dart`
- Test: `test/core/services/env_vault/vault_git_ops_test.dart`

**Interfaces:**
- Consumes: Tasks 1–2; `ProjectEnvFile` (`project_env_file.dart`).
- Produces:
  - `abstract class VaultGitOps { Future<bool> isRepo(String dir); Future<bool> isIgnored(String dir, String name); Future<bool> hasChanges(String dir, String name); Future<void> appendGitignore(String dir, List<String> lines); }`
  - `class ProcessVaultGitOps implements VaultGitOps { const ProcessVaultGitOps(); }` — `git -C <dir> rev-parse --is-inside-work-tree`, `check-ignore -q -- <name>`, `status --porcelain -- <name>` (non-empty → true); `appendGitignore` adds a leading `\n` when the file does not end with one; under `FLUTTER_TEST` `isRepo` is false and nothing runs.
  - `const String kEnvCopyName = '.env.age'; const int kEnvCopyMaxBytes = 1024 * 1024; const List<String> kEnvCopyUnignoreLines = ['# copia cifrata del .env (BrainiacPlus)', '!.env.age'];`
  - `class EnvNameDiff { const EnvNameDiff({this.back = const [], this.changed = const [], this.gone = const []}); final List<String> back, changed, gone; bool get isEmpty; }` and `EnvNameDiff diffNames(ProjectEnvFile current, ProjectEnvFile copy)` — distinct names, file order of `copy` for `back`/`changed`, of `current` for `gone`; values compared with `valueOf`.
  - `enum VaultState { ageMissing, noKey, noCopy, noEnv, same, differs, foreignKey, invalidCopy, failed }`
  - `class VaultStatus { const VaultStatus(this.state, {this.diff, this.needsCommit = false, this.copyExists = false, this.envExists = false, this.error}); }` — `copyExists`/`envExists` are set in every state after `ageMissing` (the section words `noKey` and `foreignKey` differently with them).
  - `enum VaultRefresh { written, unchanged, ageMissing, noKey, noEnv, foreignKey, invalidCopy, stillIgnored, failed }`
  - `class VaultOpened { const VaultOpened({required List<int> plaintext, required EnvNameDiff diff, required bool envExists}); }`
  - `class EnvVault { EnvVault({required AgeCli age, required EnvVaultKeyStore keys, required VaultGitOps git}); Future<VaultStatus> inspect(String projectPath); Future<VaultRefresh> refresh(String projectPath, {bool replaceForeign = false}); Future<VaultOpened> open(String projectPath); }` — `replaceForeign: true` writes over a copy the key does not open (`AgeNoMatch`), never over an `invalidCopy`. — `open` throws `AgeMissing`/`AgeNoMatch`/`AgeFailed`, or `StateError('nessuna copia')`.

Order inside `inspect`: `age.installed()` false → `ageMissing`; no key → `noKey`; copy missing → `noEnv` if `.env` missing too? (no: `noCopy`; `noEnv` only when the copy exists and `.env` does not); copy a link, over 1 MB or not `looksLikeAgeFile` → `invalidCopy`; decrypt → `AgeNoMatch` → `foreignKey`, other failure → `failed` with the line; plaintext equals the `.env` bytes → `same`, else `differs` with `diffNames`; `needsCommit` = repo and `git.hasChanges(dir, '.env.age')`.

`refresh` follows spec §6.6 steps 1–5: the `.env` read as bytes (a link or a missing `.env` → `noEnv`); an existing copy must open with the key (`foreignKey` / `invalidCopy` otherwise) and equal content → `unchanged` without writing; `encrypt` with `recipientOf(keys.readText())`; write `.env.age` through a private helper `_writeCopy` that mirrors `writeProjectEnv`'s temporary-file safety (`.env.age.tmp`: link deleted, folder → throw, exclusive create, `chmod 644`, write, rename); then, in a repo, `isIgnored(dir, '.env.age')` → `appendGitignore(dir, kEnvCopyUnignoreLines)` → still ignored → `stillIgnored`; else `written`.

- [ ] **Step 1: Write the failing tests** with a fake `AgeRunner` that "encrypts" by prefixing `-----BEGIN AGE ENCRYPTED FILE-----\n` and base64 of the plaintext, "decrypts" the reverse, and answers `no identity matched` for a marked foreign file; temporary project and `home`; a fake `VaultGitOps`:
  - every `VaultState` of `inspect`, with exact diffs (`back`, `changed`, `gone`).
  - `same content writes nothing` — `refresh` twice: second `unchanged`, file bytes and mtime unchanged.
  - `a foreign copy is never rewritten` — `refresh` → `foreignKey`, file untouched; `refresh(replaceForeign: true)` → `written`, and the new copy opens with the key; `replaceForeign` on an `invalidCopy` still writes nothing.
  - `links are refused` — `.env.age` a link → `invalidCopy`; `.env.age.tmp` planted as a link to a file outside → that file untouched after `refresh`.
  - `the copy is 0644 and armored`.
  - `vault_git_ops_test.dart` with **real git** in a temp repo: `a .env* rule gets a negation` — `.gitignore` `.env*`, `isIgnored('.env.age')` true, `appendGitignore(kEnvCopyUnignoreLines)` → false, `.env` still ignored; `hasChanges` true for an untracked `.env.age`, false after commit.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/env_vault/`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): EnvVault keeps .env.age in step with the .env, only when the key opens it`

---

### Task 4: Guards — push check, run guard, file tools, scrubber, chat prompt, sinks

**Files:**
- Modify: `lib/core/services/github/gh_publisher.dart`
- Modify: `lib/features/ai_assistant/services/credential_file_guard.dart`
- Modify: `lib/features/ai_assistant/services/cloud_key_scrubber.dart`
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`isGatewaySecretPath` call site → `appSecretRefusal`)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (the five `isGatewaySecretPath` sites, `_hideGatewaySecrets`)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (the prompt built from the person's message)
- Test: `test/core/services/github/gh_publisher_test.dart`, `test/features/ai_assistant/credential_file_guard_test.dart`, `test/features/ai_assistant/cloud_key_scrubber_test.dart`, `test/core/services/cloud/cloud_key_sinks_guard_test.dart`, the existing tests of the gateway paths in the policy and the executor (extend them for `.brainiac/env_vault`), the chat controller test that covers attachments (F3)

**Interfaces:**
- Consumes: `looksLikeAgeFile` (Task 1), `kEnvVaultKeyFileName` (Task 2).
- Produces:
  - `List<String> trackedSecrets(Iterable<String> trackedPaths, {bool Function(String path)? isAgeFile})` — `.env.age` (basename) is a secret unless `isAgeFile?.call(path) == true`. `GhPublisher.publishRefusal` passes `isAgeFile` reading the first 64 bytes of `p.join(root, path)` (missing or unreadable → false).
  - `kAppStateFileNames` gains `kEnvVaultKeyFileName`.
  - `String hideAgeKeys(String text)` in `cloud_key_scrubber.dart` — every case-insensitive match of `AGE-SECRET-KEY-1[QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L]{58}` becomes `[valore nascosto: chiave age]`; `CloudKeyScrubber.scrub` and `hideCloudKeys` apply it last; `AgentToolExecutor._hideGatewaySecrets` applies it to every result (refusals and crashes too); the chat controller builds the prompt from `hideAgeKeys(content)` (the stored message keeps the text as typed).
  - `String? appSecretRefusal(String resolved)` in `execution_policy.dart` — `gatewaySecretRefusal` for `.brainiac/gateway|social` (as today), `envVaultRefusal` (`"La chiave della copia cifrata la legge solo l'app."`) for `.brainiac/env_vault`, null otherwise. `isGatewaySecretPath` stays (other callers); the policy and the five executor sites ask `appSecretRefusal` and answer with its text.

- [ ] **Step 1: Write the failing tests:**
  - publisher: tracked `.env.age` with an age header passes `publishRefusal`; a tracked `.env.age` holding `A=1` is refused and named; `.env.example` still passes.
  - credential guard: `credentialFileRefusal('cat ~/.brainiac/env_vault/brainiac-env-key.txt')` not null; `age -d -i ~/.brainiac/env_vault/brainiac-env-key.txt .env.age` not null.
  - scrubber: a key inside a `run` output and inside an attachment is replaced; the lowercase form too; a recipient `age1…` stays.
  - executor: a tool that crashes with the key in its message and a refusal carrying it both come back with `[valore nascosto: chiave age]`; `read_file`, `list_files`, `search` and a write under `<home>/.brainiac/env_vault/` are refused with `envVaultRefusal` (mirror the existing gateway path tests).
  - chat: a message `ecco AGE-SECRET-KEY-1…` sent in a project builds a prompt without the key; the message in the chat state keeps it.
  - sinks guard: `_keyFiles()` also lists `lib/core/services/env_vault/*.dart` and the `env_vault_*.dart` widgets of Tasks 5–8 (add the widget paths in Task 8's commit if they do not exist yet).

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/core/services/github/gh_publisher_test.dart test/features/ai_assistant/credential_file_guard_test.dart test/features/ai_assistant/cloud_key_scrubber_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `fix(vault): .env.age passes the push check only as an age file; the age key never reaches a run or the model`

---

### Task 5: `EnvVaultOps` and `EnvVaultController`

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_vault_ops.dart`
- Test: `test/features/ai_assistant/widgets/env_vault_ops_test.dart`

**Interfaces:**
- Consumes: Tasks 1–3; `EnvGitOps`/`ProcessEnvGitOps` (`env_git_ops.dart`); `writeProjectEnv`, `ProjectEnvIsLink` (`project_env_store.dart`); `PackageService().installPackages(['age'])`.
- Produces:
  - `abstract class EnvVaultOps { Future<VaultStatus> status(String projectPath); Future<VaultRefresh> refresh(String projectPath, {bool replaceForeign = false}); Future<VaultOpened> open(String projectPath); Future<String?> restore(String projectPath, List<int> plaintext); Future<AgeIdentity> createKey(); Future<String?> importKey(String pasted); String? keyLine(); Future<bool> installAge(); }`
  - `class ProcessEnvVaultOps implements EnvVaultOps { ProcessEnvVaultOps({AgeRunner? age, EnvVaultKeyStore keys = const EnvVaultKeyStore(), VaultGitOps git = const ProcessVaultGitOps(), EnvGitOps envGit = const ProcessEnvGitOps()}); }` — default runner `appAge`.
  - `class EnvVaultController extends ChangeNotifier { EnvVaultController(this.ops, this.projectPath); VaultStatus? get status; bool get loading; String? get notice; Future<void> reload(); Future<void> refresh({bool replaceForeign = false}); }` — `refresh` sets `notice` for `stillIgnored` (`.env.age resta ignorato da git: controlla il .gitignore.`) and `failed` (`La copia cifrata non si è aggiornata: <line>`), then reloads.

`restore` returns a refusal text or null: `.env` tracked (`envGit.isRepo && envGit.isTracked`) → `'Il .env è nel repository: smetti di tracciarlo prima di ripristinare.'`; in a repo whose `.env` is not ignored → `envGit.ignore(dir)` first (failure → `'Il .gitignore non si aggiorna: il .env non è ripristinato.'`); `ProjectEnvIsLink` → `'Il .env è un link a <target>: cambia il file a cui punta.'`; then `writeProjectEnv(projectPath, ProjectEnvFile.parse(utf8.decode(plaintext, allowMalformed: false)))` (malformed UTF-8 → `'La copia non è testo: non la ripristino.'`). `createKey` = `keygen` then `keys.write(identity.fileText)`. `importKey` = `pastedKeyProblem` → `recipientOf(identityFileFor(line))` (age refuses → `'age non la riconosce come chiave.'`) → `keys.write(identityFileFor(line))` (`KeyAlreadyThere` → `'Su questo PC c\'è già una chiave.'`). `keyLine` = `secretKeyLineIn(keys.readText() ?? '')`.

- [ ] **Step 1: Write the failing tests** (fake runner as Task 3, fake `EnvGitOps`, temp project and home):
  - `restore refuses a tracked .env` — nothing written.
  - `restore creates a missing .env 0600 and ignores it first` — fake `ignore` called before the file exists.
  - `restore over a link is refused` with the target in the text.
  - `createKey writes once`; `importKey` accepts the pasted forms of Task 2 and refuses a second key.
  - `controller notice` for `stillIgnored` and `failed`.
  - `the default ops spawn nothing under flutter test` — `ProcessEnvVaultOps(keys: EnvVaultKeyStore(home: tmp)).status(tmp)` → `ageMissing`.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_vault_ops_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): EnvVaultOps creates the key, refreshes and restores the copy`

---

### Task 6: The «COPIA CIFRATA NEL REPO» section

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_vault_section.dart`
- Test: `test/features/ai_assistant/widgets/env_vault_section_test.dart`

**Interfaces:**
- Consumes: Tasks 3, 5.
- Produces: `class EnvVaultSection extends StatelessWidget { const EnvVaultSection({super.key, required VaultStatus? status, required bool loading, String? notice, bool? isPublic, required VoidCallback onInstall, required VoidCallback onCreateKey, required VoidCallback onImportKey, required VoidCallback onShowKey, required VoidCallback onRefresh, required VoidCallback onRestore, required VoidCallback onReplace}); }`

Exact texts and keys per state:
- title `COPIA CIFRATA NEL REPO · .env.age`; loading → `Leggo la copia cifrata…`;
- `ageMissing`: `age non è installato: serve per la copia cifrata.` + `Installa age (apt)` (`env-vault-install`);
- `noKey`, no copy: `Questo PC non ha la tua chiave.` + `Crea la tua chiave` (`env-vault-create-key`) + `Ho già una chiave` (`env-vault-import-key`);
- `noKey`, a copy present: `C'è già una copia cifrata: incolla la chiave con cui l'hai creata.` + `Ho già una chiave` (primary) + `Crea una chiave nuova` (`env-vault-create-key`, plain);
- `noCopy`: `Nessuna copia cifrata nel repo.` + `Crea la copia cifrata` (`env-vault-refresh`);
- `same`: `Uguale al .env · si apre con la tua chiave` + ` · da fare il commit` when `needsCommit`;
- `differs`: `Diversa dal .env: N nomi` (N = back + changed + gone; `1 nome`) + `Aggiorna` (`env-vault-refresh`) + `Ripristina il .env…` (`env-vault-restore`);
- `noEnv`: `Il .env non c'è.` + `Ripristina il .env…`;
- `foreignKey`: `.env.age è cifrato con un'altra chiave: non lo aggiorno.` + `Sostituisci con la tua chiave…` (`env-vault-replace`) only when `envExists`;
- `isPublic == true`, every state: `Il repo è pubblico: chiunque scarica la copia cifrata, per sempre.` (`env-vault-public`, amber);
- `invalidCopy`: `.env.age non è una copia valida: non lo tocco.`;
- `failed`: the error line;
- `La tua chiave…` (`env-vault-key`) in every state after `noKey`; `notice` under the line, amber.

- [ ] **Step 1: Write the failing widget tests** — each state's exact text and buttons; taps call the callbacks.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_vault_section_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): encrypted copy section of «Variabili d'ambiente»`

---

### Task 7: The key dialog — create, paste, show

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_vault_key_dialog.dart`
- Test: `test/features/ai_assistant/widgets/env_vault_key_dialog_test.dart`

**Interfaces:**
- Consumes: Task 5.
- Produces: `enum VaultKeyMode { create, paste, show }` and `Future<bool> showEnvVaultKeyDialog(BuildContext context, {required EnvVaultOps ops, required VaultKeyMode mode, bool copyExists = false})` — true when a key was created or saved. With `create` and `copyExists`, a first step says `La copia che c'è non si aprirà con la nuova chiave. Se l'hai creata tu su un altro PC, incolla quella chiave.` with `Crea comunque` (`env-vault-create-anyway`) and `Annulla`; only then `createKey`.

Behaviour:
- `create`: calls `ops.createKey()`; shows `secretKey` in monospace `SelectableText` (`env-vault-key-text`), `Copia` (`env-vault-copy`, `Clipboard.setData`), the text `È la password della copia cifrata. Senza, la copia non si apre più: conservala fuori da questo PC (gestore di password, o su carta). Chi la ha, e vede il repo, legge il .env.`, checkbox `L'ho conservata` (`env-vault-kept`); `Fatto` (`env-vault-done`) off until checked; `barrierDismissible: false`, no cancel.
- `paste`: obscured field (`env-vault-paste`), `Salva` (`env-vault-save`) → `ops.importKey`; a refusal shows under the field and keeps the dialog.
- `show`: the key masked `AGE-SECRET-KEY-1••••••••`, `Mostra` toggles the full line, `Copia`; no key → `Su questo PC non c'è una chiave.`

- [ ] **Step 1: Write the failing widget tests** — `Fatto` disabled before the check and enabled after; `Copia` puts the key on the (mocked) clipboard; paste refusal text stays in the dialog; `show` masks then reveals.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_vault_key_dialog_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): create, paste and show the copy's key`

---

### Task 8: The restore dialog

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/env_vault_restore_dialog.dart`
- Test: `test/features/ai_assistant/widgets/env_vault_restore_dialog_test.dart`

**Interfaces:**
- Consumes: Task 5.
- Produces: `Future<bool> showEnvVaultRestoreDialog(BuildContext context, {required EnvVaultOps ops, required String projectPath})` — true when the `.env` was written.

Behaviour: `ops.open(projectPath)`; title `Ripristinare il .env dalla copia cifrata?`; lines `Tornano: A, B` / `Cambiano: C` / `Spariscono: D (i loro valori si perdono)` (only the non-empty ones), or `Il .env non c'è: lo crea con N variabili.` when `envExists` is false; open errors shown instead (`AgeNoMatch` → `La tua chiave non apre questa copia.`); `Ripristina` (`env-vault-restore-go`, tone danger when something disappears) → `ops.restore`; a refusal shows in the dialog.

- [ ] **Step 1: Write the failing widget tests** — the three lines from a fake diff; the no-`.env` line; a refusal stays visible; success returns true.

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/env_vault_restore_dialog_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

- [ ] **Step 5: Commit** — `feat(vault): restore the .env from the encrypted copy, names first`

---

### Task 9: Wire it into both panels

**Files:**
- Modify: `lib/features/ai_assistant/widgets/project/project_env_panel.dart`
- Modify: `lib/features/ai_assistant/widgets/project/project_engine_panel.dart`
- Test: `test/features/ai_assistant/widgets/project_env_panel_test.dart`, `test/features/ai_assistant/widgets/project_engine_panel_test.dart`

**Interfaces:**
- Consumes: Tasks 5–8.
- Produces: `ProjectEnvPanel({..., EnvVaultOps? vaultOps})`, `ProjectEnginePanel({..., EnvVaultOps? vaultOps})` — null means `ProcessEnvVaultOps()`.

Changes: an `EnvVaultController` in the env panel, the section after the GitHub section, `isPublic` from the GitHub controller's snapshot; after a successful «Salva» in either panel, `vaultOps.refresh(projectPath)` (the env panel through its controller, which reloads; the engine panel ignores the result); after restore the env panel reloads its file (`_reload`) and both controllers. Two confirmations in the env panel (`RoomDialog`): «Sostituisci con la tua chiave…» with the spec's §6.6 text → `refresh(replaceForeign: true)`; «Crea la copia cifrata» when `isPublic == true` → `Il repo è pubblico: chiunque scarica la copia cifrata, per sempre. Crearla lo stesso?`.

- [ ] **Step 1: Write the failing widget tests** — env panel: a save calls the fake's `refresh` once; a restore reloads the rows from disk; replace asks, then calls `refresh(replaceForeign: true)`; in a public repo «Crea la copia cifrata» asks first; engine panel: saving a key calls `refresh` once; old tests pass with a default fake (`ageMissing`).

- [ ] **Step 2: Run, expect FAIL**

Run: `flutter test test/features/ai_assistant/widgets/project_env_panel_test.dart test/features/ai_assistant/widgets/project_engine_panel_test.dart`

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run, expect PASS**

Run: `flutter test test/features/ai_assistant/widgets/`

- [ ] **Step 5: Commit** — `feat(vault): both panels keep the encrypted copy in step when the person saves`

---

### Task 10: Live check, map, spec outcome, gates

**Files:**
- Create: `test/live/env_vault_live_check_test.dart`
- Modify: `.claude/CLAUDE.md` (the «Variabili su GitHub» bullet: one sentence on `.env.age`, the key path, `brainiac-env-key.txt` refused in `run`, `AGE-SECRET-KEY` hidden)
- Modify: `docs/superpowers/specs/2026-11-23-env-github-design.md` (Esito, part B)

- [ ] **Step 1: Write the live check**, skipped unless `ENV_VAULT_LIVE=1`: real `age` and `git`, temporary `home` and project (`git init`), fake `.env` values; create a key, `refresh` → armored `.env.age`; `inspect` → `same`; change `.env` → `differs` → `refresh` → `same`; a `.gitignore` with `.env*` → after `refresh` `.env.age` not ignored; a second home with another key → `foreignKey`; delete `.env`, `open` + `restore` → same bytes as before.

- [ ] **Step 2: Verify it is skipped normally**

Run: `flutter test test/live/env_vault_live_check_test.dart`
Expected: `All tests skipped.`

- [ ] **Step 3: Update CLAUDE.md and the spec's Esito.**

- [ ] **Step 4: Full gates** (background)

Run: `dart format lib test && flutter analyze && flutter test`
Expected: no format changes, `No issues found!`, exit 0.

- [ ] **Step 5: Commit** — `docs(vault): map entry and outcome of the encrypted .env copy`
