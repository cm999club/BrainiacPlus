# Image Engine Deck Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give ComfyUI its own group in Settings → Motore, built like the AI engine deck: a big ComfyUI card (state, Docker start/stop/restart, log, free VRAM, trial run) beside three small cards that open the Functions, Models and Suggested pages, with suggestions from live Hugging Face, Hugging Bay and unsloth data and downloads pinned at the click.

**Architecture:**
- Pure Dart in a new `lib/core/image_engine/`, with IO under `io/`:
  - parsing: ComfyUI templates, Hugging Face and Hugging Bay replies;
  - rules: function and model-type tables, the ComfyUI state rule, the suggestions merge and rank;
  - the trial graph builders;
  - the Docker door.
- `ComfyUiClient` grows the POST, bytes and WebSocket calls, still loopback-only.
- Two app-lived controllers: `ImageEngineController` (Docker and `/free`) and `ImageTrialController` (one trial at a time, through `InferenceGate`). `ModelDownloads` stays the one download slot.
- The UI reuses the engine deck's pieces: `EngineDeckWideLayout`, `SettingsCard`, `StatusPill`, `GpuBlockNote`, `CatalogRow`, `FitPill`, `SettingsSubpage`, `Ds4LogPanel`.

**Tech Stack:** Flutter 3.50 / Dart 3.14, flutter_riverpod 2.6.1 (`StateNotifierProvider`, `NotifierProvider`, `FutureProvider.autoDispose`), `package:material_ui`, `dart:io` (`HttpClient`, `WebSocket`, `Process` through `ProcessRunner`), `crypto`, `url_launcher` (already in pubspec), `flutter_test`. On this machine: Docker 29 with the user in group `docker`, ComfyUI 0.46.0 in container `comfyui`.

**Spec:** `docs/superpowers/specs/2026-11-23-image-engine-deck-design.md` (Italian; section numbers below are its own: §7 card, §8 control, §10 functions, §11 models, §12 suggestions, §13 downloads, §14 trial, §16 privacy).

## Global Constraints

- Widgets from `package:material_ui/material_ui.dart`, never `package:flutter/material.dart`.
- Icons from `AppIcons` only. A missing glyph is added to `lib/core/theme/app_icons.dart` from Lucide, the existing way.
- Riverpod for state; widgets are `ConsumerWidget`, or `ConsumerStatefulWidget` where they hold state.
- No `print` / `debugPrint`. No new pubspec dependency.
- Locked files untouched: `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`.
- Nothing written outside the repo except under `~/.brainiac/` (the cache, `~/.brainiac/downloads`), by the app at run time. `~/ai/**` is read, never written.
- Italian copy exactly as this plan writes it between «»; sizes are GiB written «GB» with a decimal comma (`sizeGb`, `vramGb` in `lib/core/model_catalog/figures.dart`). No position words («qui sopra», «più in basso»).
- ComfyUI is reached only on the loopback (`ComfyUiClient.refusalFor`), never following a redirect.
- Hugging Face is reached only at `https://huggingface.co`, following only same-host redirects (at most 3).
- Hugging Bay is reached only at `https://huggingbay.xyz/api/v1/search`.
- Every outward request carries `User-Agent: BrainiacPlus`, no cookie, no token, no machine data, and no data about which files are on the disk.
- Downloads only through `ModelDownloads`, one at a time app-wide; only `.safetensors` and `.gguf`; revision 40-hex and SHA-256 64-hex fixed before the first byte; the disk must hold the missing bytes plus 2 GiB.
- Docker only through `/usr/bin/docker` or `/usr/local/bin/docker`, with a fixed argv and never a shell. It drives only the container whose labels are `com.docker.compose.service=comfyui` and whose `com.docker.compose.project.config_files` contains `<home>/ai/compose/comfy.yml`.
- Gates before every commit:
  - `dart format lib test tool` (then `dart format --output=none --set-exit-if-changed lib test tool`);
  - `flutter analyze`;
  - the task's tests.
  Never pipe a gate into `tail`/`head` (it hides the exit code). The full `flutter test` runs at the phase ends named below.
- Tests never touch Docker, the network, ComfyUI, `~/.brainiac` or `~/ai`. Every provider that would is overridden in `test/features/settings/images_fakes.dart`, through the `imageFakes(...)` list spread into `settingsScreenOverrides`, `settings_png_test`'s `_overrides` and `ai_services_tab_test`'s `_tabOverrides`. Riverpod asserts on a provider overridden twice.
- Fixtures: real replies, trimmed, home paths replaced by `/home/tester`, in `test/fixtures/image_engine/`.
- Commits: semantic, English, «what + why», ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. No push, no merge into main.

## Review Focus

1. **ComfyUI restarted from outside while a trial runs**: the WebSocket closes and `/history` never shows the prompt. The trial must end with «ComfyUI non risponde più: la prova si è fermata.» within one poll after the port goes silent, leave the `InferenceGate`, and never hang until its 5-minute cap. Test owner: Task 20.
2. **Templates index from a newer ComfyUI** with unknown fields, nodes without `properties`, `models[]` entries without `url`, or a subgraph inside a subgraph. Parsing skips what it does not know and counts it, and never throws. Test owner: Task 7.
3. **Hugging Face renamed repos** (`Comfy-Org/z_image_turbo` → `Comfy-Org/Z-Image-Turbo`, a 307 with a relative `Location`). Pinning follows the same-host redirect and stores the canonical id. A redirect to any other host is refused. Test owner: Task 11.
4. **A file name declared by a template already on the disk at another size** (two `flux2-vae.safetensors` exist upstream). The row says «Esiste già un flux2-vae.safetensors diverso» and never downloads over it. Test owners: Task 7 (the state) and Task 16 (the row's words, no «Scarica»).
5. **Docker answering slowly or permission denied mid-session** (group removed, daemon restarted). The probe shows «Docker non risponde», the buttons give way to the commands to copy, and the 4-second probe never stacks processes: a probe still running skips the next tick. Test owner: Task 4.

---

## Phase A — core (Tasks 1–6)

### Task 1: Docker door for the ComfyUI container

**Files:**
- Create: `lib/core/image_engine/io/comfy_container.dart`
- Create: `test/core/image_engine/io/comfy_container_test.dart`
- Create: `test/fixtures/image_engine/docker_inspect_comfyui.json`. It is a trimmed `docker inspect --format '{{json .}}' comfyui` from this machine, with `State`, `Config.Labels`, `Config.Image`, `Config.Cmd` and `NetworkSettings.Ports`; home paths become `/home/tester`.

**Interfaces:**
- Consumes: `ProcessRunner`, `ProcessRunResult` (`lib/core/services/process_runner.dart`).
- Produces:
  - `enum ContainerVerdict { ours, notOurs, missing, dockerUnavailable }`
  - `class ComfyContainerInfo { bool running; String status; int? exitCode; DateTime? startedAt; String? service; List<String> configFiles; String? image; List<String> command; List<int> publishedPorts; }`
  - `class ContainerLookup { ContainerVerdict verdict; ComfyContainerInfo? info; String? reason; }`
  - `class ComfyContainerControl`, built as `ComfyContainerControl({required ProcessRunner runner, required String home, bool Function(String path)? exists})`, with:
    - `static const containerName = 'comfyui'`
    - `String? get dockerPath`
    - `Future<ContainerLookup> inspect()`
    - `Future<({bool ok, String message})> start()` and `stop()`
    - `Future<String> logs()`
    - `Future<({bool ok, String message})> repairGguf()`
    - `static ComfyContainerInfo? parseInspect(String json)`
    - `static bool isOurs(ComfyContainerInfo info, String home)`
    - `static String stripAnsi(String text)`

- [ ] **Step 1: Write the failing tests**, with a fake `ProcessRunner` that records `(executable, args)`:
  - `parseInspect` of the fixture: `running` true, `service` 'comfyui', `configFiles` contains '/home/tester/ai/compose/comfy.yml', `publishedPorts` == [8188], `command` contains 'bash' and '/opt/scripts/comfyui_entrypoint.sh'.
  - `parseInspect('not json')` is null; the fixture with `State.Running` false has `exitCode` set.
  - `isOurs`: true for the fixture; false when the service label is 'web'; false when the config file is '/home/tester/other/comfy.yml'.
  - `dockerPath`: '/usr/bin/docker' when `exists` says so; '/usr/local/bin/docker' when only that exists; null when neither does. A null `dockerPath` gives `ContainerVerdict.dockerUnavailable` with reason «Docker non è installato».
  - The argv, exactly:
    - inspect: `['inspect', '--format', '{{json .}}', 'comfyui']`
    - start: `['start', 'comfyui']`
    - stop: `['stop', '--time', '30', 'comfyui']`
    - logs: `['logs', '--tail', '2000', '--timestamps', 'comfyui']`
    - repair: `['exec', '--user', '1000:1000', 'comfyui', '/opt/venv/bin/pip', 'install', '-r', '/comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt']`
  - Docker's own refusals:
    - `inspect` with exit 1 and stderr 'Error: No such object: comfyui' gives `missing`;
    - stderr containing 'permission denied' gives `dockerUnavailable` with reason «Docker non risponde: permesso negato»;
    - any other non-zero exit gives `dockerUnavailable` with the first stderr line.
  - `logs()`:
    - joins stdout and stderr in that order;
    - strips `\x1B[32m` style sequences;
    - keeps only the last 512 KB, cut at a line start;
    - returns «Docker non risponde: <motivo>» on failure.
  - `start`/`stop`/`repairGguf` refuse without running anything when `inspect` is not `ours`, with the lookup's reason or «Il container comfyui non viene da ~/ai/compose/comfy.yml: la app non lo comanda.».

- [ ] **Step 2: Run `flutter test test/core/image_engine/io/comfy_container_test.dart`.** Expected: FAIL (the file does not exist).

- [ ] **Step 3: Implement `comfy_container.dart`.**
  - Runner timeouts: 20 s for inspect, start and logs; 60 s for stop; 10 minutes for repair.
  - `publishedPorts` are the `HostPort`s of `NetworkSettings.Ports` entries whose `HostIp` is `127.0.0.1`, `0.0.0.0`, `::` or empty, parsed as ints.

- [ ] **Step 4: Run the test.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): docker door for the ComfyUI container`.

### Task 2: ComfyUI state rule and purity guard

**Files:**
- Create: `lib/core/image_engine/comfy_state.dart`
- Create: `test/core/image_engine/comfy_state_test.dart`
- Create: `test/core/image_engine/purity_test.dart`, modelled on `test/core/model_catalog/purity_test.dart`: no file in `lib/core/image_engine/` outside `io/` imports `dart:io`, `package:flutter` or `package:material_ui`.

**Interfaces:**
- Consumes: `ContainerLookup`, `ContainerVerdict` (Task 1).
- Produces:
  - `enum ComfyActivity { starting('Avvio…'), stopping('Arresto…'), restarting('Riavvio…'), freeing('Libero la VRAM…'), repairing('Installo le dipendenze…'); final String label; }`
  - `enum ComfyState { checking, on, launching, off, notInstalled, dockerDown, starting, stopping, restarting }`
  - `ComfyState comfyStateOf({required bool? answers, ContainerLookup? container, ComfyActivity? activity})`
  - `String comfyStateLabel(ComfyState s)`: the pill words.
  - `String comfyStateWord(ComfyState s)`: the lowercase words for Orca.

- [ ] **Step 1: Write the failing table test** `comfyStateOf follows §8.4`. The rows, as (answers, verdict, running, activity) → state:
  - (any, any, any, starting / stopping / restarting) → the matching state;
  - (true, -, -, null) → on;
  - (true, -, -, freeing) → on;
  - (null, -, -, null) → checking;
  - (false, null lookup, -, null) → checking;
  - (false, dockerUnavailable, -, null) → dockerDown;
  - (false, missing, -, null) → notInstalled;
  - (false, ours, running true, null) → launching;
  - (false, ours, running false, null) → off;
  - (false, notOurs, running true, null) → launching.

  Labels, exactly: «Controllo…», «Acceso», «Si avvia», «Spento», «Non installato», «Docker non risponde», «Avvio…», «Arresto…», «Riavvio…». Words: «controllo in corso», «acceso», «si avvia», «spento», «non installato», «Docker non risponde», «in avvio», «in arresto», «in riavvio».

- [ ] **Step 2: Run** `flutter test test/core/image_engine/`. Expected: FAIL.

- [ ] **Step 3: Implement** `comfy_state.dart` (pure).

- [ ] **Step 4: Run the tests.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): one rule for ComfyUI's state`.

### Task 3: ComfyUiClient learns the queue, templates, prompts and events

**Files:**
- Modify: `lib/core/services/comfyui_client.dart`
- Modify: `test/core/services/comfyui_client_test.dart`
- Create fixtures in `test/fixtures/image_engine/`, all trimmed real replies:
  - `queue_busy.json`;
  - `system_stats_0.46.json` (with `installed_templates_version` and `required_frontend_version`);
  - `prompt_ok.json`, `prompt_error.json`;
  - `history_image.json`, `history_webp.json`;
  - `ws_messages.txt`, one message per line: `status`, `progress`, `executing`, `execution_success`, `execution_error`, `execution_interrupted`.

**Interfaces:**
- Consumes: today's `ComfyGet`, `ComfyHttpReply`, `refusalFor`, `_fetch`.
- Produces:
  - `typedef ComfyPost = Future<ComfyHttpReply> Function(Uri url, String jsonBody, Duration timeout);`
  - `typedef ComfyBytes = Future<List<int>?> Function(Uri url, Duration timeout, int maxBytes);`
  - `typedef ComfySocket = Stream<String> Function(Uri url);`
  - The constructor gains `ComfyPost? post`, `ComfyBytes? getBytes` and `ComfySocket? socket`.
  - `ComfySystemStats` gains `String? templatesVersion` and `String? frontendVersion`.
  - Reads:
    - `Future<({int running, int pending})?> queue()`
    - `Future<String?> bootId()`: `server_boot_id` of `/api/features`.
    - `Future<String?> templatesIndexRaw()`: `/templates/index.json`, at most 8 MB.
    - `Future<String?> templateRaw(String name)`: `/templates/<name>.json`, at most 2 MB.
    - `Future<List<int>?> templateThumbnail(String name)`: `/templates/<name>-1.webp`, at most 1 MB.
    - `Future<String?> objectInfoRaw()`: at most 8 MB.
    - `Future<List<String>?> userWorkflows()`: `/api/userdata?dir=workflows`.
  - Prompts and outputs:
    - `Future<ComfySubmit> submitPrompt(Map<String, Object?> graph, {required String promptId, required String clientId})`
    - `Future<bool> interrupt(String promptId)`
    - `Future<bool> deleteQueued(String promptId)`
    - `Future<bool> free()`: posts `{"unload_models": true, "free_memory": true}`.
    - `Future<Map<String, Object?>?> history(String promptId)`
    - `Future<List<int>?> view(ComfyOutputFile file)`: at most 64 MB.
  - Events: `Stream<ComfyEvent> events(String clientId)`, at `ws://<host>:<port>/ws?clientId=<id>`.
  - Pure parsers, static:
    - `parseQueue(String)`;
    - `parseSubmit(int status, String body) → ComfySubmit`;
    - `parseOutputs(Map history, String promptId) → List<ComfyOutputFile>`;
    - `parseEvent(String message) → ComfyEvent?`.
  - Value types:
    - `class ComfySubmit { bool ok; String? promptId; String? error; }`
    - `class ComfyOutputFile { String filename; String subfolder; String type; bool animated; }`
    - `sealed class ComfyEvent` with `ComfyProgress(promptId, value, max)`, `ComfyExecuting(promptId, node)`, `ComfyDone(promptId)`, `ComfyFailed(promptId, nodeType, message)` and `ComfyInterrupted(promptId)`.
  - `static final templateName = RegExp(r'^[A-Za-z0-9_.-]+$')`: the frontend's own rule.

- [ ] **Step 1: Write the failing tests**:
  - `parseQueue` of `queue_busy.json` gives (running 1, pending 2).
  - `parseSystemStats` reads `templatesVersion` '0.11.114' and `frontendVersion` '1.59.11'.
  - `parseSubmit(200, prompt_ok)` is ok with the id. `parseSubmit(400, prompt_error)` is not ok, and its error names the first node error in one line: «KSampler: Value not in list: …».
  - `parseOutputs` of `history_image.json` gives one PNG; of `history_webp.json`, one file with `animated` true.
  - `parseEvent` reads each line of `ws_messages.txt` into the right event; a binary preview message or unknown JSON gives null.
  - `templateRaw('../etc')` and `templateRaw('a/b')` return null without calling `get`.
  - `view` refuses a filename with `/` or `..`, a subfolder with `..`, and a type other than 'output' or 'temp', without calling `getBytes`.
  - `submitPrompt` posts to `/prompt` the JSON `{"prompt": …, "prompt_id": …, "client_id": …}`; `interrupt` posts `{"prompt_id": id}` to `/interrupt`; `deleteQueued` posts `{"delete": [id]}` to `/queue`; `free` posts the two flags to `/free`.
  - An address refused by `refusalFor` makes every new method return null or false (`submitPrompt`: not ok, «Indirizzo non usabile: …») without calling the transport.

- [ ] **Step 2: Run `flutter test test/core/services/comfyui_client_test.dart`.** Expected: FAIL.

- [ ] **Step 3: Implement.**
  - `_fetch` takes a `maxBytes` parameter; today's 1 MB stays the default.
  - POST and bytes go through `HttpClient` with the same rules: no redirects, `findProxy` DIRECT.
  - The WebSocket is `WebSocket.connect` on the same host and port, binary frames dropped.

- [ ] **Step 4: Run the test.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(comfyui): queue, templates, prompts, history, view and events`.

### Task 4: ImageEngineController and the live probe

**Files:**
- Create: `lib/features/settings/providers/image_engine_providers.dart`, holding the probe and the door providers.
- Create: `lib/features/settings/providers/image_engine_controller.dart`
- Create: `test/features/settings/image_engine_controller_test.dart`
- Create: `test/features/settings/image_engine_providers_test.dart`
- Modify: `test/features/settings/images_fakes.dart`: add `imageFakes({...})` overriding this task's providers; every later task that adds a provider touching Docker, the network, ComfyUI, the disk or the prefs extends it.

**Interfaces:**
- Consumes: Tasks 1–3; `extendedSettingsProvider` (`imageBackend`, `imageEndpoint`); `comfyStatsProvider` stays for the old callers until Task 18.
- Produces:
  - `final comfyContainerControlProvider = Provider<ComfyContainerControl>`
  - `class ComfyLive { bool? answers; ComfySystemStats? stats; ({int running, int pending})? queue; ContainerLookup? container; }`
  - `final comfyLiveProvider = StreamProvider.autoDispose<ComfyLive>`. Only with `imageBackend == comfyui` and an address `refusalFor` accepts; otherwise one `ComfyLive(answers: null)` and nothing asked. It reads `/system_stats` and `/queue` every `comfyProbeEvery` (4 s), and `inspect()` only on ticks where the port does not answer. A tick still running skips the next.
  - `final comfyProbeEvery = Provider<Duration>`: tests set a long period.
  - `class ImageEngineOutcome { bool ok; String message; }`
  - `class ImageEngineState { ComfyActivity? activity; DateTime? since; ImageEngineOutcome? last; }`
  - `class ImageEngineController extends StateNotifier<ImageEngineState>`, built as `ImageEngineController({required ComfyContainerControl docker, required Future<bool> Function() answers, required Future<bool> Function() freeVram, required bool Function() trialRunning, void Function()? onChanged, Duration startTimeout = const Duration(minutes: 10), Duration stopTimeout = const Duration(seconds: 60), Duration poll = const Duration(seconds: 2)})`, with:
    - `start()`, `stop()`, `restart()`, `freeVram()` and `repairGguf()`, each returning `Future<ImageEngineOutcome>`.
  - `final imageEngineControllerProvider = StateNotifierProvider<ImageEngineController, ImageEngineState>`: not autoDispose. `onChanged` invalidates `comfyLiveProvider`, `comfyLoadersProvider` and `gpuNowProvider` where they exist (the `ref.exists` pattern of `engineControllerProvider`).
  - `final imageTrialRunningProvider = Provider<bool Function()>((ref) => () => false)`: what the controller's `trialRunning` reads. Task 20 rewires its body to the trial controller.
  - `final imageEngineTimingProvider = Provider<({Duration start, Duration stop, Duration poll})>`

- [ ] **Step 1: Write the failing controller tests**, with a fake door and fake `answers`:
  - **One action at a time**: a second `stop()` during `start()` returns «ComfyUI: c'è già un'azione in corso (Avvio…).» and calls no door.
  - **Start**:
    - It waits until `answers` is true and ends «ComfyUI acceso.».
    - When the door's `inspect` says not running during the wait, it ends «ComfyUI si è fermato durante l'avvio (codice 1): guarda il log.».
    - At the cap it ends «ComfyUI non risponde dopo 10 minuti: guarda il log.».
  - **Stop**:
    - It waits until not running and `answers` false, and ends «ComfyUI fermato.».
    - At the cap it ends «ComfyUI non si è fermato entro un minuto: guarda il log.».
  - **Restart**: the door sees `stop` then `start`, never a `restart` verb, and no start comes while the stop has not settled.
  - **During a trial** (`trialRunning` true): `stop()` and `restart()` end «C'è una prova in corso: fermala prima.» and call no door.
  - **Free**: ok gives «VRAM liberata.»; a failed `freeVram` gives «ComfyUI non ha liberato la VRAM: non risponde.».
  - **Repair**: ok gives «Dipendenze di ComfyUI-GGUF installate: riavvia ComfyUI per caricarle.»; a failure gives the door's message.
  - `state.since` is set when an action starts and cleared with it.

- [ ] **Step 2: Write the failing probe tests** (`image_engine_providers_test.dart`):
  - With `imageBackend` 'none', `comfyLiveProvider` emits `answers: null` and no client or door call happens.
  - With ComfyUI answering, `inspect` is never called.
  - With ComfyUI silent, `inspect` is called once per tick.
  - A tick whose stats call has not completed makes the next tick skip: two ticks, one call.

- [ ] **Step 3: Run both test files.** Expected: FAIL.

- [ ] **Step 4: Implement.** Mirror `EngineController._act` (activity set before the first await, outcome kept as `last`) and `_settle` (by clock and by number of polls).

- [ ] **Step 5: Run the tests.** Expected: PASS.

- [ ] **Step 6: Commit** `feat(image-engine): one controller and one probe for ComfyUI`.

### Task 5: ComfyUI log page

**Files:**
- Modify: `lib/features/settings/widgets/ai/ds4_log_panel.dart`: an optional `Widget Function(WidgetRef ref)? statePill`. When set, the panel shows it instead of its engine's pill and never reads `engine`.
- Create: `lib/features/settings/screens/pages/comfy_log_page.dart`
- Create: `test/features/settings/screens/comfy_log_page_test.dart`

**Interfaces:**
- Consumes: `comfyContainerControlProvider.logs()`, `comfyLiveProvider`, `comfyStateOf`, `ComfyUiClient(...).raw` for `/internal/logs/raw`. Add `Future<String?> internalLogs()` to the client: it joins the `m` of each entry.
- Produces:
  - `class ComfyLogPage extends ConsumerWidget { static const title = 'Log di ComfyUI'; static Future<void> open(BuildContext context); }`
  - `int comfyLogErrors(String log)`: the lines with `Traceback` or `[ERROR]` after the last line that contains `Starting server` (the whole log when there is none). Pure, in `lib/core/image_engine/comfy_state.dart`.

- [ ] **Step 1: Write the failing tests**:
  - The page, with an `ours` container, shows the panel titled «Log di ComfyUI (container Docker)» with the fake log text, ANSI-free.
  - With `notOurs` and ComfyUI answering, it shows «Log di ComfyUI (dal server)» from `internalLogs`.
  - With neither, it shows the `_NoLog`-style card «ComfyUI non ha un log da leggere qui: il container comfyui non c'è e ComfyUI non risponde.».
  - The subtitle reads «Cosa scrive ComfyUI: aggiornamento all'avvio, nodi caricati, prompt, errori.».
  - `comfyLogErrors` counts 2 in a log with two tracebacks after 'Starting server', and 0 for the same tracebacks before it.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement**, as `EngineLogPage` does for Ollama's journal.

- [ ] **Step 4: Run the tests and `test/features/settings/ds4_log_panel_test.dart`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): ComfyUI's log page`.

### Task 6: ComfyUI as a GPU holder that the app can free

**Files:**
- Modify: `lib/core/model_catalog/machine_profile.dart`: add `HolderKind.comfyui`, and `gpuNowFrom` uses it for ComfyUI.
- Modify: `lib/core/services/engine_live.dart`: add `GpuFreeAction.freeComfy`, and `freeingBlockFor` gives it for ComfyUI.
- Modify: `lib/features/settings/widgets/ai/gpu_block_note.dart`: `freeComfy` goes to `imageEngineControllerProvider.notifier.freeVram()` without a dialog, its icon is `AppIcons.power`, and its weight is `ActionWeight.quiet`.
- Modify: `lib/features/settings/providers/engine_controller.dart`: `free()` with `freeComfy` returns `EngineOutcome(ok: false, message: 'La VRAM di ComfyUI si libera dal motore delle immagini.')`, which nothing should reach.
- Modify: every other exhaustive switch on `HolderKind` or `GpuFreeAction` that `flutter analyze` reports.
- Test: `test/core/model_catalog/machine_parsing_test.dart`, `test/core/services/engine_live_test.dart`, `test/features/settings/widgets/ai/gpu_block_note_test.dart` (create it if absent).

**Interfaces:**
- Consumes: Task 4's `freeVram()`.
- Produces: `freeingBlockFor(GpuHolder(kind: HolderKind.comfyui, label: 'ComfyUI', bytes: b))` returns a `GpuBlock` with:
  - `action`: `GpuFreeAction.freeComfy`;
  - `actionLabel`: «Libera la VRAM di ComfyUI»;
  - `message`: today's sentence, «Ci sta, ma non adesso: ComfyUI tiene 12,0 GB della GPU.».

- [ ] **Step 1: Write the failing tests**:
  - `gpuNowFrom` with a ComfyUI process of 12 GiB names a `HolderKind.comfyui` holder.
  - `freeingBlockFor` gives the block above. `HolderKind.other` still gives null.
  - `GpuBlockNote` with `freeComfy` calls the fake controller's `freeVram` once, shows no dialog, and passes its message to `onResult`.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run the three files, then the phase gate: the full `flutter test`.** Expected: PASS. Then delete `build/` and `.dart_tool/` of any scratch export: `/tmp` is a RAM tmpfs.

- [ ] **Step 5: Commit** `feat(image-engine): the GPU notes free ComfyUI's VRAM`.

## Phase B — functions and models (Tasks 7–10)

### Task 7: ComfyUI templates, functions and their state (pure)

**Files:**
- Create: `lib/core/image_engine/comfy_templates.dart`
- Create: `lib/core/image_engine/image_functions.dart`
- Create: `test/core/image_engine/comfy_templates_test.dart`
- Create: `test/core/image_engine/image_functions_test.dart`
- Create fixtures:
  - `templates_index_min.json`: the 12 categories, 2–3 templates each, among them `image_z_image_turbo`, `video_wan2_2_5B_ti2v`, an `openSource: false` partner one, one with `minComfyUIVersion` "0.99.0" and one tagged «Int8»;
  - `template_z_image_turbo.json` and `template_wan22_5b.json`: real, trimmed, keeping `definitions.subgraphs`;
  - `object_info_min.json`: the loaders and samplers used, one `api_node`, and `UnetLoaderGGUF` absent.

**Interfaces:**
- Consumes: `ModelFolderIndex`, `IndexedFile` (`recipe_state.dart`), `ModelPurpose` (`model_catalog_entry.dart`).
- Produces:
  - `class TemplateFile { String name; String directory; String? url; String? repo; String? revision; String? repoPath; bool get downloadable; }`. `downloadable` means: the url is `https://huggingface.co/<owner>/<repo>/resolve/<rev>/<path>`, the extension is `.safetensors` or `.gguf`, and `name` has no `/` or `..`.
  - `class ComfyTemplate { String name; String title; String description; String category; List<String> tags; List<String> models; String mediaType; DateTime? date; int usage; int? sizeBytes; bool? openSource; String? minComfy; List<TemplateFile> files; Set<String> nodeTypes; }`
  - `ComfyTemplate copyWithWorkflow({required List<TemplateFile> files, required Set<String> nodeTypes})`
  - `({List<ComfyTemplate> templates, int skipped}) parseTemplatesIndex(String body)`
  - `({List<TemplateFile> files, Set<String> nodeTypes})? parseTemplateWorkflow(String body)`
  - `class NodeFacts { Set<String> nodes; Set<String> apiNodes; Set<String> customPacks; }` and `NodeFacts? parseObjectInfo(String body)`. `customPacks` are the `python_module` segments after `custom_nodes.`.
  - `enum TemplateReadiness { ready, missingFiles, missingNode, tooOld }`
  - `class TemplateState { ComfyTemplate template; TemplateReadiness readiness; List<TemplateFile> missing; List<TemplateFile> conflicts; String? missingNode; bool int8; }`
  - `bool isLocalTemplate(ComfyTemplate t, NodeFacts? facts)`
  - `TemplateState templateStateOf(ComfyTemplate t, ModelFolderIndex index, {required NodeFacts? facts, required String? comfyVersion})`
  - `enum ImageFunction`, with these labels:
    - `textToImage` «Da testo a immagine», `editImage` «Modificare immagini», `upscaleImage` «Ingrandire immagini», `imageTools` «Strumenti per immagini»;
    - `textToVideo` «Video da testo», `imageToVideo` «Video da immagine», `videoTools` «Strumenti per video»;
    - `audio` «Audio e musica», `threeD` «3D», `other` «Altro».
  - `ImageFunction functionOf(String category, List<String> tags)`: the table of spec §10.2, first match wins.
  - `ImageFunction functionOfPurpose(ModelPurpose p)`
  - `ModelPurpose` gains `textToVideo('Da testo a video')`.

- [ ] **Step 1: Write the failing tests**:
  - **Index**: `parseTemplatesIndex` reads every template of the fixture with category, tags, `sizeBytes`, `usage`, `date`. It skips and counts a template without `name`, and never throws on unknown fields or on a `templates` that is not a list.
  - **Workflow**:
    - `parseTemplateWorkflow(template_z_image_turbo)` gives the three files (`qwen_3_4b.safetensors` in `text_encoders`, `ae.safetensors` in `vae`, `z_image_turbo_bf16.safetensors` in `diffusion_models`) with `repo` 'Comfy-Org/z_image_turbo', `revision` 'main', `downloadable` true.
    - `nodeTypes` holds the real node types. It excludes UUID-shaped types (subgraph instances) and `Note`, `MarkdownNote`, `Reroute`, `PrimitiveNode`.
    - A subgraph nested in a subgraph is read.
    - A `models[]` entry without `url` gives a file with `downloadable` false.
    - An url on `github.com`, or with a `.pth`, gives `downloadable` false.
  - **Object info**: `parseObjectInfo(object_info_min)` puts the api node in `apiNodes`, and `customPacks` is {'websocket_image_save'}.
  - **Local**: `isLocalTemplate` is false for `openSource: false`, false when a node is in `apiNodes`, and true otherwise.
  - **State** (`templateStateOf`):
    - ready when all files are in the index (a basename in any subfolder of the folder pair: `unet` = `diffusion_models`, `clip` = `text_encoders`);
    - `missingFiles` lists exactly the missing ones;
    - `missingNode` names the first missing node;
    - `tooOld` with `minComfy` '0.99.0' against '0.46.0';
    - `int8` true for the Int8 tag;
    - a file whose name is in the folder at another path is not a conflict;
    - a downloadable file whose exact `directory/name` exists with another size is a conflict.
  - **Functions**: `functionOf` maps
    - ('Image', ['Text to Image']) → textToImage;
    - ('Image', ['Image Edit']) → editImage;
    - ('Image Tools', ['Image Upscale']) → upscaleImage;
    - ('Image Tools', ['Remove Background']) → imageTools;
    - ('Video', ['Image to Video']) → imageToVideo;
    - ('Video', ['FLF2V']) → imageToVideo;
    - ('Video', ['Text to Video']) → textToVideo;
    - ('Video', ['Lip Sync']) → videoTools;
    - ('Audio', []) → audio;
    - ('3D Model', []) → threeD;
    - ('LLM', []) → other;
    - ('Product & Ads', ['Image Edit']) → other.

- [ ] **Step 2: Run** `flutter test test/core/image_engine/`. Expected: FAIL.

- [ ] **Step 3: Implement** both files (pure). The UUID test is `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`.

- [ ] **Step 4: Run the tests.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): what ComfyUI's templates can do, and their state here`.

### Task 8: Templates snapshot, cached on disk

**Files:**
- Create: `lib/core/image_engine/io/image_engine_cache.dart`
- Modify: `lib/features/settings/providers/image_engine_providers.dart`
- Create: `test/core/image_engine/io/image_engine_cache_test.dart`
- Modify: `test/features/settings/image_engine_providers_test.dart`

**Interfaces:**
- Consumes: Task 3 (`templatesIndexRaw`, `templateRaw`, `objectInfoRaw`, `bootId`, `systemStats().templatesVersion`), Task 7 parsers.
- Produces:
  - `class ImageEngineCache`, built as `ImageEngineCache({String? root})` (default `~/.brainiac/image_engine`), with:
    - `Future<String?> read(String rel)`
    - `Future<void> write(String rel, String text)`: temp file plus rename. `rel` is relative, without `..`; no path component may be a link; the cache creates its folder (mode 0700).
    - `Future<List<String>> versions()`: the folder names under `templates/`.
  - `class TemplatesSnapshot { String version; DateTime readAt; bool fromCache; List<ComfyTemplate> templates; int skipped; }`
  - `final imageEngineCacheProvider = Provider<ImageEngineCache>`
  - `final comfyNodeFactsProvider = FutureProvider.autoDispose<NodeFacts?>`: read once per `bootId`, kept in memory, and dropped when the boot id changes.
  - `final comfyTemplatesProvider = FutureProvider.autoDispose<TemplatesSnapshot?>`. With ComfyUI answering, it reads the index and the workflows of the local candidates, cached at `templates/<version>/index.json` and `templates/<version>/<name>.json`. A workflow is fetched only when not cached; 4 run at a time. With ComfyUI silent, it uses the newest cached version (`fromCache` true), or null.

- [ ] **Step 1: Write the failing tests**:
  - **Cache**: a write then a read round-trips. `write('../x', …)` and `write('/abs', …)` throw `ArgumentError`. A link at `templates` makes `write` throw a `FileSystemException`, and nothing is written through it (temp dir root in the test).
  - **Provider with ComfyUI answering**: the fake client is asked for the index once and for each candidate workflow once. A second read with the cache filled asks for none. Workflows of `openSource: false` templates are never asked.
  - **Provider with ComfyUI silent**: the snapshot comes from the cache with `fromCache` true; with no cache, null.
  - `comfyNodeFactsProvider` asks `objectInfoRaw` once for two reads with the same boot id, and again after the boot id changes.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run the tests.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): templates snapshot with an on-disk cache`.

### Task 9: Installed models by type (pure plus index)

**Files:**
- Create: `lib/core/image_engine/model_types.dart`
- Modify: `lib/core/services/image_models_catalog.dart`: `indexFolders` becomes `weightFolders` from `model_types.dart`.
- Create: `test/core/image_engine/model_types_test.dart`
- Modify: `test/core/services/image_models_catalog_test.dart`

**Interfaces:**
- Consumes: `ModelFolderIndex`, `IndexedFile`, and today's family marks in `otherFilesGroups` (`recipe_state.dart`). The marks stay in `recipe_state.dart`, made public there (`videoFamilyMarks`, `threeDFamilyMarks`), and `model_types.dart` imports them: `lib/core/model_catalog/` never imports `lib/core/image_engine/`.
- Produces:
  - `enum ModelType { checkpoint('Modelli completi'), diffusion('Modelli di diffusione'), textEncoder('Encoder del testo'), vae('VAE'), lora('LoRA'), upscaler('Upscaler'), control('ControlNet e guide'), vision('Visione'), audio('Audio'), other('Altro'); final String label; }`
  - `const weightFolders`: in the order of spec §11, `checkpoints, diffusion_models, unet, text_encoders, clip, vae, vae_approx, loras, upscale_models, latent_upscale_models, controlnet, model_patches, style_models, clip_vision, audio_encoders, detection, background_removal, frame_interpolation, optical_flow, geometry_estimation, embeddings`
  - `ModelType? modelTypeOfFolder(String folder)`
  - `String? familyOf(IndexedFile f)`: «Wan 2.2», «TRELLIS.2», «Hunyuan3D», «TripoSR», «LTX-Video»…
  - `class InstalledModel { IndexedFile file; ModelType type; String? family; List<String> usedBy; }`
  - `class ModelTypeGroup { ModelType type; int bytes; List<InstalledModel> files; }`
  - `List<ModelTypeGroup> installedByType(ModelFolderIndex index, {required Map<String, List<String>> usedBy})`. The key is `'<folder pair head>/<fileName>'`, with `unet` read as `diffusion_models` and `clip` as `text_encoders`. Every type is present, empty or not, in enum order.

- [ ] **Step 1: Write the failing tests**:
  - `modelTypeOfFolder`: 'unet' → diffusion; 'clip' → textEncoder; 'latent_upscale_models' → upscaler; 'custom_nodes' → null; 'configs' → null.
  - `installedByType` over an index of this machine's shape (SD 1.5, SDXL, the three Wan files, flux GGUF, t5, umt5, ae, a 3D checkpoint) gives:
    - checkpoint bytes equal to the sum of the checkpoint files;
    - LoRA present with 0 bytes and no files;
    - the 3D checkpoint with family «TRELLIS.2»;
    - `usedBy` filled from the map, with «Nessuna funzione nota lo usa» left to the UI (an empty list here).
  - `ImageModelsCatalog.index()` over a temp tree with `upscale_models/x.safetensors` and `custom_nodes/evil.safetensors` lists the first and never the second.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them, plus `test/core/model_catalog/recipe_state_test.dart`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): installed models grouped by type`.

### Task 10: Models page

**Files:**
- Create: `lib/features/settings/screens/pages/image_models_page.dart`
- Create: `test/features/settings/screens/image_models_page_test.dart`

**Interfaces:**
- Consumes:
  - Task 9;
  - `modelFolderIndexProvider`, `diskFreeProvider(ImageModelsCatalog.defaultRoot())`;
  - `comfyTemplatesProvider` and `recipeEntries`, for `usedBy`;
  - `hfFileDownloaderProvider.deletePart` (the «Elimina» of today's `RecipeRows`).
- Produces: `class ImageModelsPage extends ConsumerWidget { static const title = 'Modelli delle immagini'; static Future<void> open(BuildContext context); }`, with the subtitle «Cosa c'è nella cartella dei modelli di ComfyUI, per tipo, e chi lo usa.». Also `final imageModelsUsageProvider = Provider.autoDispose<Map<String, List<String>>>`: the titles of the recipes and templates that declare each file.

- [ ] **Step 1: Write the failing widget tests** (fake index, fake templates snapshot):
  - **The card of a type**: one card per type with files, a header «Modelli completi · 3 file · 15,3 GB», and the empty types under one line «Vuote: LoRA, Upscaler, ControlNet e guide…».
  - **The row of a file**: the folder-relative path, its GB, and «Usato da: Z-Image-Turbo: Text to Image, Z-Image Turbo»; a file nobody declares reads «Nessuna funzione nota lo usa».
  - **The foot**:
    - a `.part` leftover row with «Elimina», disabled while a download runs;
    - the line «Cartella: ~/ai/models/comfyui · liberi 1,8 TB» and «Apri la cartella»;
    - «Apri la cartella» calls the injected launcher with `file:///home/tester/ai/models/comfyui`.

- [ ] **Step 2: Run it.** Expected: FAIL.

- [ ] **Step 3: Implement.** The launcher goes through `imageEngineLauncherProvider` (`Provider<Future<bool> Function(Uri)>`, in `image_engine_providers.dart`, the one door of every «Apri …» of this plan), defaulting to `launchUrl(uri, mode: LaunchMode.externalApplication)`, and overridden in `imageFakes`.

- [ ] **Step 4: Run it.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): the models page`.

## Phase C — suggestions and downloads (Tasks 11–16)

### Task 11: Hugging Face client (pure parsing plus transport)

**Files:**
- Create: `lib/core/image_engine/hf_hub.dart`
- Create: `lib/core/image_engine/io/hf_transport.dart`, the `dart:io` transport.
- Create: `test/core/image_engine/hf_hub_test.dart`
- Create fixtures, trimmed real replies:
  - `hf_list_comfy_org.json`, `hf_list_unsloth_t2i.json`;
  - `hf_repo_z_image_turbo.json`;
  - `hf_revision_main.json`;
  - `hf_paths_info.json`;
  - `hf_tree_unsloth_z_image_gguf.json`.

**Interfaces:**
- Produces:
  - `typedef HubReply = ({int status, String body, String? location});`
  - `typedef HubGet = Future<HubReply> Function(Uri url, Duration timeout);`
  - `typedef HubPostForm = Future<HubReply> Function(Uri url, List<(String, String)> form, Duration timeout);`
  - `class HfRepoSummary { String id; int downloads; int likes; double trendingScore; bool gated; bool private; String? license; List<String> baseModels; String? pipelineTag; DateTime? lastModified; Set<String> tags; }`
  - `class HfFileInfo { String path; int bytes; String? sha256; }`
  - `sealed class HfPin` with:
    - `HfPinned(String repo, String revision, HfFileInfo file)`;
    - `HfPinRefused(String reason)`.
  - `class HfHubClient`, built as `HfHubClient({required HubGet get, required HubPostForm post, Duration timeout = const Duration(seconds: 10)})` (the transport is always given: this file stays pure, and the providers wire `io/hf_transport.dart`), with:
    - `Future<List<HfRepoSummary>?> list({String? author, String? pipelineTag, String? search, String sort = 'downloads', int limit = 50})`
    - `Future<HfRepoSummary?> repo(String id)`
    - `Future<List<HfFileInfo>?> tree(String id, String revision, {String? folder})`
    - `Future<Map<String, HfFileInfo>?> pathsInfo(String id, String revision, List<String> paths)`
    - `Future<HfPin> pin(String repo, String revision, String path)`
    - `static const maxBodyBytes = 4 * 1024 * 1024`
    - pure static parsers `parseList`, `parseRepo`, `parseRevision`, `parseTree`, `parsePathsInfo`.
  - The expand set for `list` and `repo`: `downloads, likes, trendingScore, gated, private, lastModified, tags, pipeline_tag`. `license` and `baseModels` come from the `license:` and `base_model:` tags; `base_model:quantized:`, `base_model:finetune:` and similar prefixes are stripped to the repo id.

- [ ] **Step 1: Write the failing tests** (fake `get`/`post`):
  - **List and repo**: `parseList` of `hf_list_unsloth_t2i` has 'unsloth/Z-Image-Turbo-GGUF' with `baseModels` ['Tongyi-MAI/Z-Image-Turbo'] and `license` 'apache-2.0'.
  - **The pin**:
    - `pin('Comfy-Org/z_image_turbo', 'main', 'split_files/vae/ae.safetensors')` follows a 307 with `Location: /api/models/Comfy-Org/Z-Image-Turbo/revision/main`.
    - It gives `HfPinned` with repo 'Comfy-Org/Z-Image-Turbo', the 40-hex revision of the fixture, bytes 335304388 and sha256 'afc8e282…'.
    - Its `paths-info` POST goes to the pinned revision, not `main`.
  - **Refused pins**:
    - a redirect to `https://evil.example/…`: `HfPinRefused` «Hugging Face rimanda a un altro sito: non lo seguo»;
    - a `gated` repo: «Serve un account Hugging Face: la app non ne usa»;
    - `private`: «Il repository non è pubblico»;
    - a file without `lfs`: «Il file non ha un hash SHA-256 su Hugging Face»;
    - over 100 GiB: «Il file è più grande di 100 GB: non lo scarico»;
    - a revision that is not 40-hex: «Hugging Face non ha dato una revisione fissa».
  - **Limits and words**:
    - a body over 4 MB gives null;
    - every request has `User-Agent: BrainiacPlus`, no cookie and identity encoding: the transport functions of `io/hf_transport.dart` (`hfGet`, `hfPostForm`) are tested directly against a local `HttpServer` on 127.0.0.1. The transport judges no host; the huggingface.co-only rule is `HfHubClient`'s, tested with fakes;
    - no request carries a path or a query from this machine: the test builds the client with a fake index and asserts the URLs are only those of the calls made.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.** The transport mirrors `HfFileDownloader`'s `HttpClient` settings: no auto-redirects, identity encoding, the 4 MB cap. Same-host redirects are followed in `HfHubClient`, at most 3.

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): anonymous Hugging Face client that pins files`.

### Task 12: Hugging Bay client

**Files:**
- Create: `lib/core/image_engine/hugging_bay.dart`
- Create: `test/core/image_engine/hugging_bay_test.dart`
- Create: `test/fixtures/image_engine/hb_search_t2i.json`, a trimmed real reply of `https://huggingbay.xyz/api/v1/search?q=text-to-image&task=text-to-image&sort=downloads&limit=20`.

**Interfaces:**
- Consumes: `HubGet` (Task 11).
- Produces:
  - `class HbArtifact { String repo; String? task; String? license; int downloads; int stars; bool gated; int? repoBytes; }`. `gated` means `upstreamAccess == 'gated'`; a missing `stars` is 0.
  - `class HuggingBayClient`, built as `HuggingBayClient({required HubGet get})` (pure, like `HfHubClient`), with:
    - `static final base = Uri.https('huggingbay.xyz', '/api/v1/search')`
    - `Future<List<HbArtifact>?> search({required String task, int limit = 20})`: always `q=<task>&task=<task>&sort=downloads&limit=<limit>`.
    - `static List<HbArtifact> parseSearch(String body)`
  - `const hbTasks = ['text-to-image', 'image-to-image', 'text-to-video', 'image-to-video', 'text-to-audio', 'image-to-3d']`

- [ ] **Step 1: Write the failing tests**:
  - `parseSearch(fixture)` gives 'Tongyi-MAI/Z-Image-Turbo' with downloads 887412 and license 'apache-2.0'.
  - A row without `repo`, or whose `repo` is not `owner/name`, is skipped.
  - `search` asks exactly the URL above. Redirects are never followed: a 302 gives null.
  - A non-JSON body, or a body over 4 MB, gives null.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): Hugging Bay search, read-only`.

### Task 13: Suggestions engine (pure)

**Files:**
- Create: `lib/core/image_engine/image_suggestions.dart`
- Create: `test/core/image_engine/image_suggestions_test.dart`

**Interfaces:**
- Consumes:
  - `ComfyTemplate`, `TemplateFile`, `TemplateState`, `ImageFunction` (Task 7);
  - `HfRepoSummary`, `HfFileInfo` (Task 11);
  - `HbArtifact` (Task 12);
  - `ModelCatalogEntry`, `ModelLicence`, `fitOf`, `FitVerdict`, `MachineProfile`, `GpuNow`, `SoftwareFacts`.
- Produces:
  - `enum SuggestionSource { catalog('Catalogo della app'), comfy('ComfyUI'), huggingFace('Hugging Face'), unsloth('unsloth'), huggingBay('Hugging Bay'); final String label; }`
  - `enum SuggestionKind { pipeline, variant, lookOnly }`
  - `class GgufVariant { String repo; String path; String quant; int bytes; String baseModel; }`
  - `class ImageSuggestion`, with these fields:
    - `String id; SuggestionKind kind; ImageFunction function; String title; String? maker; Set<SuggestionSource> sources;`
    - `ComfyTemplate? template; ModelCatalogEntry? recipe; GgufVariant? variant; List<GgufVariant> otherQuants;`
    - `HfRepoSummary? hf; HbArtifact? hb;`
    - `int? downloadBytes; int peakVramBytes; bool estimate; ModelLicence licence; DateTime? date; bool isNew;`
  - `int templatePeakVram(List<({String folder, int bytes})> files, {required bool video})`: `max(biggest text encoder, sum of diffusion + checkpoint + vae + lora + upscale + controlnet) + 1.5 GiB`, plus 3 GiB more for video.
  - `String normalizedName(String s)`: lowercase, letters and digits only.
  - `List<GgufVariant> ggufVariantsFor({required String fileName, required List<String> fileRepoBaseModels, required List<HfRepoSummary> unslothRepos, required Map<String, List<HfFileInfo>> ggufFiles})`: the two proofs of spec §12.3.
  - `const quantOrder = ['Q8_0', 'Q6_K', 'Q5_K_M', 'Q4_K_M']`
  - `GgufVariant? pickQuant(List<GgufVariant> options, {required int Function(GgufVariant) needOf, required int roomNow, required int vram})`
  - `double popularity({int hfDownloads = 0, int hfLikes = 0, int hbStars = 0, int templateUsage = 0})`: the formula of spec §12.4.
  - `ModelLicence licenceOf(String? hfLicense)`, with these rules:
    - apache-2.0, mit, bsd and openrail* are free;
    - `cc-by-nc*` is non-commercial;
    - other, unknown and null are conditional.
  - `ModelCatalogEntry entryOf(ImageSuggestion s)`: a synthetic comfyui entry (id `s.id`, `peakVramBytes` from the suggestion, `files` empty, licence, `minComfy` from the template; `purpose` textToImage, editing or textToVideo by function, else general; `tier` balanced), so `fitOf`, `FitPill` and `CatalogRow` rate it.
  - `List<(ImageSuggestion, FitVerdict)> rankSuggestions(List<(ImageSuggestion, FitVerdict)> rated, {required Set<String> readyIds})`. The order is fit class (the `_rank` of `fit.dart`, exposed as `fitRank(Fit)`), then popularity, then download size. It keeps one per family (`template.models.first`, else the recipe's family), drops the ready ones, and keeps the unsuitable ones last.
  - `bool isNewSince(DateTime? date, DateTime now)`: fewer than 60 days.
  - `bool lookWorthy(HfRepoSummary r)`: likes at least 20, not private, and no `not-for-all-audiences` tag.

- [ ] **Step 1: Write the failing tests**:
  - **VRAM estimate**:
    - Z-Image (diffusion 11,5 GiB, encoder 7,5 GiB, vae 0,3 GiB, image) needs 11,8 + 1,5 = 13,3 GiB;
    - Wan 5B (diffusion 9,3, encoder 10,6, vae 1,3, video) needs max(10,6, 10,6) + 1,5 + 3 = 15,1 GiB.
  - **GGUF variants**:
    - `ggufVariantsFor` of 'z_image_turbo_bf16.safetensors' with base ['Tongyi-MAI/Z-Image-Turbo'] and unsloth 'Z-Image-Turbo-GGUF' (base 'Tongyi-MAI/Z-Image-Turbo') gives its four quants;
    - with the base missing from the file's repo, none;
    - with the base present but the name not matching ('qwen_image_2512.safetensors'), none.
  - **Quant choice**: `pickQuant` takes Q6_K when Q8_0 does not fit now and Q6_K does; when none fits now, the biggest that fits at rest; null when none fits the GPU.
  - **Popularity**: (10 M downloads, 1050 likes, 0, 0) ranks above (1 M, 2476, 0, 0) and below (10 M, 1050, 340, 0).
  - **Licence**: 'apache-2.0' has no chip; 'other' reads «licenza con condizioni»; 'cc-by-nc-4.0' reads «non commerciale».
  - **Ranking**:
    - a «Ci sta adesso» with low popularity comes before a «Ci sta a motore fermo» with high popularity;
    - two of the same family keep the first;
    - ready ids are dropped;
    - unsuitable ones go last.
  - **Look-only filter**: `lookWorthy` is false for 19 likes and for the `not-for-all-audiences` tag.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement** (pure). Expose `fitRank` from `fit.dart` instead of copying `_rank`.

- [ ] **Step 4: Run them, plus `test/core/model_catalog/`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): merge, link and rank the suggestions`.

### Task 14: Pinned downloads and the wider folder list

**Files:**
- Modify: `lib/core/model_catalog/model_catalog_entry.dart`: `allowedModelFolders` becomes the spec §13.3 list.
- Modify: `lib/features/settings/providers/model_downloads_provider.dart`
- Modify: `test/features/settings/model_downloads_provider_test.dart`, `test/core/model_catalog/io/hf_file_download_test.dart`

**Interfaces:**
- Consumes: `HfHubClient.pin` (Task 11).
- Produces:
  - `final hfHubClientProvider = Provider<HfHubClient>`, overridden in `imageFakes`.
  - `class PinRequest { String folder; String destPath; String repo; String revision; String repoPath; }`
  - `static String filesKey(String id)` → `'files:$id'`, used for templates and variants. `recipeKey` stays.
  - `Future<DownloadOutcome> fetchFiles(String key, String label, List<ModelFile> files, {required String root})`: today's `fetchRecipe` body, which `fetchRecipe` now calls.
  - `Future<DownloadOutcome> fetchPinned(String key, String label, List<PinRequest> files, {required String root})`. It takes the slot, then pins every file, then fetches them all through `fetchFiles` without freeing the slot between the two. The first `HfPinRefused` ends with its reason on the row. The status shows «Fisso le revisioni su Hugging Face…» while pinning.

- [ ] **Step 1: Write the failing tests**:
  - **The pinned fetch**: `fetchPinned` with two requests calls `pin` twice, then the fake downloader with `ModelFile`s carrying the pinned revision, sha256 and bytes, and the folders and paths of the requests.
  - **A refused pin**: the row's failure is «Serve un account Hugging Face: la app non ne usa» and no download starts.
  - **The busy slot**: a second `fetchPinned` while the first pins is refused with «Un altro scaricamento è in corso: …» before any `pin`.
  - **Folders**: `unsafeDestination` accepts `upscale_models` and `controlnet`, and refuses `custom_nodes`, `configs`, `diffusers` and `huggingface`.
  - **Today's tests**: `fetchRecipe` keeps passing unchanged.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): downloads pinned at the click, wider model folders`.

### Task 15: Suggestions provider (fetch, cache, merge)

**Files:**
- Create: `lib/features/settings/providers/image_suggestions_provider.dart`
- Create: `test/features/settings/image_suggestions_provider_test.dart`

**Interfaces:**
- Consumes:
  - Tasks 7–14;
  - `ImageEngineCache` (Task 8): the file `suggestions.json`;
  - `machineProfileProvider`, `gpuNowProvider`, `comfyFactsProvider`;
  - `recipeStatesProvider`, `modelFolderIndexProvider`;
  - `hfHubClientProvider`, `huggingBayClientProvider` (create the latter here).
- Produces:
  - `class SourceStatus { SuggestionSource source; DateTime? readAt; bool failed; bool fromCache; }`
  - `class SuggestionsSnapshot { List<(ImageSuggestion, FitVerdict)> ranked; List<ImageSuggestion> lookOnly; List<SourceStatus> sources; }`
  - `final imageSuggestionsProvider = FutureProvider.autoDispose<SuggestionsSnapshot>`
  - `final imageSuggestionsRefresh = StateProvider<int>`: a bump forces fresh data.
  - `final suggestionsClockProvider = Provider<DateTime Function()>`
  - The request budget is at most 40 per refresh:
    - `list(author: 'Comfy-Org', pipelineTag: t)` and `list(author: 'unsloth', pipelineTag: t)` for the 4 HF tags text-to-image, image-to-image, text-to-video, image-to-video;
    - `repo(id)` for each pipeline's repo;
    - `tree` of each linked unsloth repo;
    - `pathsInfo` of all files of the shown pipelines, one call per repo;
    - HB `search` for each of `hbTasks`.
  - Cached data younger than 24 h is used as is, unless `imageSuggestionsRefresh` changed.

- [ ] **Step 1: Write the failing tests** (fake clients counting calls, fixed clock, temp cache):
  - **Budget**: one refresh makes at most 40 calls.
  - **Cache**: a second read within 24 h makes none; one after 25 h refreshes; bumping `imageSuggestionsRefresh` refreshes.
  - **Independent of the disk**: the calls are the same set with an empty index and with a full one.
  - **A failing source**: Hugging Bay failing leaves the other sources' suggestions and a `SourceStatus` with `failed` true, `fromCache` true and yesterday's data.
  - **The variant**: Z-Image's pipeline comes with the unsloth variant Q6_K when the fake GPU has 8 GiB of room.
  - **Look-only**: a repo with 5 likes is not among `lookOnly`.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): live suggestions from ComfyUI, Hugging Face, Hugging Bay and unsloth`.

### Task 16: Functions page and Suggestions page

**Files:**
- Create: `lib/features/settings/screens/pages/image_functions_page.dart`
- Create: `lib/features/settings/screens/pages/image_suggestions_page.dart`
- Create: `lib/features/settings/widgets/ai/image_engine/template_row.dart`
- Create: `lib/features/settings/widgets/ai/image_engine/suggestion_row.dart`
- Create: `test/features/settings/screens/image_functions_page_test.dart`, `test/features/settings/screens/image_suggestions_page_test.dart`

**Interfaces:**
- Consumes:
  - `comfyTemplatesProvider`, `comfyNodeFactsProvider`, `templateStateOf`, `functionOf`;
  - `RecipeRows` (today's widget, unchanged here; Task 21 adds «Prova»);
  - `imageSuggestionsProvider`;
  - `modelDownloadsProvider.fetchPinned`, `CatalogRow`, `FitPill`, `imageEngineLauncherProvider`.
- Produces:
  - `class ImageFunctionsPage { static const title = 'Funzioni di ComfyUI'; static Future<void> open(BuildContext context, {ImageFunction? only}); }`, subtitle «Cosa sa fare il ComfyUI di questa macchina, cosa è pronto e cosa manca.».
  - `class ImageSuggestionsPage { static const title = 'Modelli consigliati'; static Future<void> open(BuildContext context); }`, subtitle «Per immagini, video e gli altri tipi: come ci stanno su questa macchina adesso, con i dati di Hugging Face, Hugging Bay e unsloth.».
  - `Uri comfyTemplateUrl(String endpoint, String name)` → `http://127.0.0.1:8188/?template=<name>`, built only for names `ComfyUiClient.templateName` accepts.
  - `final comfyTemplateThumbnailProvider = FutureProvider.autoDispose.family<List<int>?, String>`: the 64-px preview, from `templateThumbnail`, cached in memory.
  - `final comfyUserWorkflowsProvider = FutureProvider.autoDispose<List<String>>`: `userWorkflows()`, empty when ComfyUI is off.
  - `class FunctionsSummary { int ready; int total; List<(ImageFunction, int ready, int total)> top; }` and `FunctionsSummary functionsSummaryOf(List<TemplateState> states, List<RecipeState> recipes)`: pure, in `image_functions.dart`.

- [ ] **Step 1: Write the failing widget tests**:
  - **Functions page, top**:
    - chips «Da testo a immagine 1 / 2»…;
    - «Solo pronte» hides the not-ready rows;
    - a search for «wan» keeps only Wan rows;
    - `open(only: ImageFunction.textToVideo)` opens with that chip selected.
  - **Functions page, rows** (thumbnail from the fake client, title, maker logo, state, pill, licence chip):
    - a ready template reads «Pronta»;
    - a missing one reads «Mancano 2 file · 19,4 GB» from `paths-info`, or «Mancano 2 file · fino a 19,4 GB» before it;
    - «Serve il nodo UnetLoaderGGUF»;
    - «Serve ComfyUI 0.99.0 o più nuovo (hai 0.46.0)»;
    - a file not downloadable reads «Questo file la app non lo scarica: aprilo in ComfyUI.» and has no «Scarica»;
    - a conflict reads «Esiste già un flux2-vae.safetensors diverso» and has no «Scarica» (Review Focus 4);
    - Int8 adds «Int8: da provare su ROCm».
  - **Functions page, «I tuoi workflow»**: with the fake list ['ritratto.json'], a section lists «ritratto» with «Apri ComfyUI» only (the base address: ComfyUI opens a user workflow by no URL); the section is absent when the list is empty.
  - **Functions page, actions**:
    - «Scarica i mancanti · 19,4 GB» calls `fetchPinned` with the missing files' folders and names;
    - «Apri in ComfyUI» calls the launcher with `http://127.0.0.1:8188/?template=image_z_image_turbo`;
    - with ComfyUI off and a cached snapshot, the head says «Dall'ultima volta che ComfyUI era acceso, il 23 novembre.».
  - **Suggestions page**:
    - one section per function;
    - the rows ranked;
    - each row names its sources («ComfyUI · Hugging Face · unsloth»), and its facts read «1,0 M download · 1050 like su Hugging Face», «Nuovo: 23 ottobre», the licence chip, the size and the pill;
    - a variant row reads «Versione GGUF di unsloth · Q6_K · 6,9 GB invece di 11,5» with a quant menu;
    - «Non adatti» lists gated ones with «Serve un account Hugging Face: la app non ne usa»;
    - «Da guardare» rows have only «Apri su Hugging Face» (launcher with `https://huggingface.co/<repo>`);
    - the sources line reads «Hugging Face: aggiornato alle 10:32 · Hugging Bay: non risponde (restano i dati di ieri)»;
    - «Aggiorna» bumps `imageSuggestionsRefresh`.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.** The rows build on `CatalogRow` (`entry: entryOf(s)`), as `RecipeRows` does.

- [ ] **Step 4: Run them, then the phase gate: the full `flutter test`.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): the functions and suggestions pages`.

## Phase D — the deck in the Motore tab (Tasks 17–18)

### Task 17: The big ComfyUI card

**Files:**
- Create: `lib/features/settings/widgets/ai/image_engine/comfy_big_card.dart`
- Create: `lib/features/settings/widgets/ai/image_engine/comfy_info.dart`, the info rows.
- Create: `lib/features/settings/widgets/ai/image_engine/comfy_card_actions.dart`
- Create: `lib/core/image_engine/io/comfy_setup_reader.dart`. It reads, never writes:
  - `~/ai/compose/comfy.yml`, to get the volumes (outputs path) and whether `command` names `comfyui_entrypoint.sh`;
  - `~/ai/scripts/comfyui_entrypoint.sh`, to see whether it contains `git -C /comfyui pull`;
  - `~/ai/comfyui-app/custom_nodes/*`, the folder names.
- Create: `test/features/settings/widgets/ai/image_engine/comfy_big_card_test.dart`, `test/core/image_engine/io/comfy_setup_reader_test.dart`
- Add: `assets/images/engine_logos/comfyui.png`, Comfy-Org's Hugging Face avatar. Download it once with `curl` into a new empty scratch folder, check it is a real PNG (`file`), and copy it in. The folder is already declared in `pubspec.yaml`.
- Modify: `lib/core/services/service_logo.dart`: add `comfyUi('ComfyUI', 'assets/images/engine_logos/comfyui.png')`; the doc gets the source URL and the date 2026-11-23, like the other logos.

**Interfaces:**
- Consumes:
  - Tasks 1–6;
  - `comfyExposedProvider`, `comfyComposePublishesProvider`, `comfyComposeExistsProvider` (today's `image_models_providers.dart`);
  - `ServiceMark(logos: [ServiceLogo.comfyUi])` for the header's 40-px logo.
- Produces:
  - `class ComfyBigCard extends ConsumerStatefulWidget { const ComfyBigCard({super.key, this.headingFocus}); }`
  - `class ComfySetup { bool updatesOnStart; String? outputsPath; List<String> customNodeFolders; }`
  - `Future<ComfySetup> readComfySetup({required String home})`
  - `final comfySetupProvider = FutureProvider<ComfySetup>`

  The card holds everything `ImageModelsSection` holds today: the address field with «Salva indirizzo» (keys `image.endpoint`, `image.endpoint.save`), the exposure warning and hints, «Nome a mano (avanzato)» (`image.model.free`), and the compose command. Keep these keys and copy. Move `comfyUiStartCommand` into `comfy_card_actions.dart` and the two hints (as public `comfyComposeHint`, `comfyListenHint`) into `comfy_info.dart`; `ImageModelsSection` imports them from there until Task 18 deletes it, so no text exists twice.

- [ ] **Step 1: Write the failing tests**:
  - **Header**:
    - the ComfyUI logo and the name as a header node;
    - «Ricetta per la app: SD 1.5» from `imageModel` 'sd15/v1-5-pruned-emaonly-fp16.safetensors';
    - the pill for each `ComfyState`;
    - «In uso» with `imageBackend` comfyui.
  - **Info rows**:
    - «Dove vive» «Container Docker comfyui, da ~/ai/compose/comfy.yml», or «Non in Docker» for `notOurs` answering;
    - «Versione» «ComfyUI 0.46.0 · PyTorch 2.10.0+rocm7.2.2 (ROCm) · interfaccia 1.59.11»;
    - «Indirizzo» «127.0.0.1:8188, solo su questa macchina», plus the exposure warning when the fake says exposed;
    - «GPU» «Usa la R9700 · libera 13,9 GB · ComfyUI ne tiene 0,4 GB»;
    - «Coda» «libera», or «1 in corso, 2 in attesa»;
    - «Nodi aggiunti» «ComfyUI-Manager · ComfyUI-GGUF (non si carica)» when the folder is there and `UnetLoaderGGUF` is not in the node facts;
    - «Uscite» «~/ai/outputs» with «Apri la cartella»;
    - «Avvio» «A ogni avvio ComfyUI si aggiorna da Internet (git pull e dipendenze): ci vogliono alcuni minuti.» only when `updatesOnStart`.
  - **Actions**:
    - «Avvia» when off, «Ferma» when on, «Riavvia», «Libera la VRAM» only when on, «Log» (opens `ComfyLogPage`), «Apri ComfyUI» (launcher with the endpoint), «Controlla di nuovo»;
    - with a `dockerDown` or `notInstalled` lookup, no Avvia/Ferma/Riavvia, and the commands to copy instead: `docker compose -f ~/ai/compose/comfy.yml up -d` (today's `comfyUiStartCommand`) and «Docker non risponde: permesso negato»;
    - an address whose port is not a published port of the container: no Avvia/Ferma/Riavvia, and «L'indirizzo di ComfyUI non è quello del container: avvio e arresto non compaiono»;
    - with `imageBackend` 'none': only the compact card with «Nessun motore delle immagini in uso: la app non chiama ComfyUI e non legge la sua cartella.» and «Usa ComfyUI».
  - **Confirmations**: Ferma with the fake queue (1, 2) opens the dialog «Fermare ComfyUI?», whose lead reads «ComfyUI sta lavorando (1 in corso, 2 in attesa): fermarlo li interrompe.»; Riavvia always opens «Riavviare ComfyUI?», whose lead reads «Riavviare aggiorna ComfyUI da Internet e ci mette alcuni minuti.».
  - **Outcomes**: during `starting` the line reads «Avvio… 1:32: ComfyUI si aggiorna e installa le dipendenze» from `since` and the fake clock, and the controller's last outcome shows under the actions.
  - **Setup reader**: the comfy.yml of this machine (fixture) gives `outputsPath` '/home/tester/ai/outputs'; `updatesOnStart` is true when the script has the pull line and false without it; a missing file gives the defaults; nothing is ever written (the temp dir is unchanged).

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.** Confirmations use `confirmEngineAction` (`engine_confirm.dart`) with its `title`, `lead` and `confirmLabel` («Ferma», «Riavvia»).

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): the big ComfyUI card`.

### Task 18: Image engine deck in the Motore tab, and the old section goes

**Files:**
- Create: `lib/features/settings/widgets/ai/image_engine/image_engine_deck.dart`
- Create: `lib/features/settings/widgets/ai/image_engine/image_engine_small_card.dart`
- Create: `lib/features/settings/widgets/ai/image_engine/icon_watermark.dart`. It draws an `AppIcons` glyph as ink, with `EngineWatermark`'s rule (`inkOf`, strength 0,6 dark / 0,45 light); move `inkOf` to a shared spot if it is private.
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart`: the layout of spec §6 (wide and narrow), the new group header, and the IMMAGINI description «Chi legge le immagini che alleghi in chat. Per crearle c'è il motore delle immagini.».
- Delete: `lib/features/settings/widgets/ai/image_models_section.dart` (its constants already moved in Task 17).
- Modify tests:
  - `test/features/settings/settings_keyboard_test.dart`;
  - `test/features/settings/ai_services_tab_test.dart`;
  - `test/features/settings/settings_light_theme_contrast_test.dart`;
  - `test/features/settings/settings_png_test.dart`;
  - `test/features/settings/image_models_section_test.dart`: move its cases to `comfy_big_card_test.dart` and the pages' tests, then delete it.
- Create: `test/features/settings/widgets/ai/image_engine/image_engine_deck_test.dart`

**Interfaces:**
- Consumes: Tasks 10, 16, 17; `EngineDeckWideLayout`; `functionsSummaryOf`; `installedByType`; `imageSuggestionsProvider`.
- Produces:
  - `class ImageEngineDeck extends ConsumerWidget { const ImageEngineDeck({super.key, required this.wide}); }`
  - `enum ImageDeckDoor { functions, models, suggestions }`
  - `class ImageEngineSmallCard extends ConsumerWidget { const ImageEngineSmallCard({super.key, required this.door}); }`
  - The group header: `SettingsGroupHeader('MOTORE DELLE IMMAGINI', key: ValueKey('engine.group.imageEngine'), description: 'Il programma che crea immagini e video sulla tua GPU, e cosa sa fare.')`

  The small cards:
  - **Funzioni**:
    - big «12 pronte», then «su 219 in ComfyUI»;
    - three lines «Da testo a immagine 4 / 31»;
    - the urgent line «ComfyUI-GGUF non si carica» when so;
    - Orca label «Funzioni, 12 pronte su 219».
  - **Modelli**:
    - «100,0 GB sul disco · 25 file»;
    - the three heaviest types;
    - «Liberi 1,8 TB»;
    - Orca label «Modelli, 100,0 GB sul disco».
  - **Consigliati**:
    - the first three, each with logo, name, size and pill;
    - the short sources line «Hugging Face e Hugging Bay: alle 10:32»;
    - Orca label «Consigliati, 3 per questa macchina».
  - The watermarks are `AppIcons.sparkles`, `AppIcons.library` and `AppIcons.star`; add a glyph from Lucide if one is missing.
  - A tap opens the page; the small cards are buttons, like `EngineSmallCard`.

- [ ] **Step 1: Write the failing tests**:
  - **Wide deck**: the big card and the three small cards in `EngineDeckWideLayout`. A tap on each small card pushes its page.
  - **Narrow**: three in a row at 600 px, one per row at 500 px.
  - **Order, wide** (`ai_services_tab_test`): the tops follow MOTORE deck < Instradamento = Progetti cloud row < MOTORE DELLE IMMAGINI < MODELLI = IMMAGINI row < Modelli di Ollama < COME RISPONDE. «Creare immagini» is gone; «Leggere le immagini» stays under IMMAGINI with the new description.
  - **Order, narrow**: the same order, stacked.
  - **Keyboard** (`settings_keyboard_test`): the wide pass reads `^-+L+-+R+-+$`, where L is the routing row and R the MODELLI/IMMAGINI row. It walks through the image deck between them and still ends on «Parametri del modello».
  - **Contrast**: the light theme keeps every new text at 4,5:1 or more (the existing contrast harness over the new widgets).
  - **PNG cases** (`settings_png_test`), with the folder given by `SETTINGS_PNG`:
    - `settings_image_engine_on_1280`, `settings_image_engine_off_1280`;
    - `settings_image_engine_launching_1280`, `settings_image_engine_gguf_broken_1280`;
    - `settings_image_engine_none_1280`, `settings_image_engine_on_1280_light`.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement**, and move the deleted section's tests.

- [ ] **Step 4: Run the phase gate: the full `flutter test`.** Expected: PASS. Then make the PNGs (`mkdir -p` a scratchpad folder, `SETTINGS_PNG=<it> flutter test test/features/settings/settings_png_test.dart`) and look at every one.

- [ ] **Step 5: Commit** `feat(image-engine): the image engine deck in the Motore tab`.

## Phase E — trial run (Tasks 19–21)

### Task 19: Trial graphs and the Wan 2.2 TI2V 5B recipe

**Files:**
- Create: `lib/core/image_engine/comfy_graphs.dart`
- Modify: `lib/core/model_catalog/image_catalog.dart`: add `wan22-ti2v-5b`, with `ModelPurpose.textToVideo` and `ImageJob.makeImages`. Its files are those on this machine's disk: `diffusion_models/wan22/wan2.2_ti2v_5B_fp16.safetensors`, the umt5 encoder actually present in `text_encoders`, and `vae/wan2.2_vae.safetensors`. Each is pinned to a Hugging Face revision with the bytes and sha256 confirmed by `sha256sum` of the local file and by `paths-info`. Its sources and `checkedOn` are '2026-11-23'.
- Modify: `test/core/model_catalog/image_catalog_lint_test.dart` (it must pass for the new entry unchanged).
- Create: `test/core/image_engine/comfy_graphs_test.dart`

**Interfaces:**
- Consumes: `ModelCatalogEntry`, `loaderFor` (`recipe_state.dart`), `NodeFacts` (Task 7), `ComfyLoaders.names`.
- Produces:
  - `const kTrialPrompt = 'a red apple on a wooden table, soft morning light'`
  - `const kTrialSeed = 42`
  - `enum TrialKind { checkpoint, fluxGguf, zImage, flux2Klein, qwenImage, wanTi2v }`
  - `class TrialSpec { TrialKind kind; int width; int height; int steps; double cfg; String sampler; String scheduler; double? shift; double? guidance; String? clipType; int? frames; int? fps; }`
  - `const Map<String, TrialSpec> trialSpecs`, keyed by recipe id, for sd15, sdxl-base-1.0, flux1-dev-q6k-gguf, z-image-turbo, flux2-klein-4b, qwen-image-2512 and wan22-ti2v-5b. The numbers come from the matching official template of the running ComfyUI (`/templates/<name>.json`: steps, cfg, sampler, scheduler, shift, the `CLIPLoader` type), at the smallest sensible size: SD 1.5 at 512×512; the others at 1024×1024; Wan at 640×352 with 25 frames and 16 fps. The template each spec came from goes in a comment on its line.
  - `class TrialGraph { Map<String, Object?> prompt; String outputNode; bool video; }`
  - `TrialGraph buildTrialGraph(ModelCatalogEntry recipe, TrialSpec spec, {required Map<String, String> listed, required String prefix, int seed = kTrialSeed, String prompt = kTrialPrompt})`. `listed` maps each recipe file's `folder/path` to the name its loader lists. A `.gguf` diffusion file uses `UnetLoaderGGUF`. Images end in `SaveImage`; video ends in `SaveAnimatedWEBP` (fps, `lossless` false, quality 80, method 'default').
  - `String? trialRefusal(TrialGraph g, {required NodeFacts facts, required Map<String, Set<String>> loaderNames})`. Returns «Questo ComfyUI non ha il nodo X», «ComfyUI non vede il file Y», or null.
  - `String trialPrefix(String recipeId)` → `'brainiac/prova_<id>'`.

- [ ] **Step 1: Write the failing tests**:
  - **Graph shape, one table row per recipe**: for each recipe, the node types in the graph and their key inputs: `ckpt_name` / `unet_name` / `clip_name` / `vae_name` from `listed`, `steps`, `cfg`, `sampler_name`, `scheduler`, `width`, `height`, the `batch_size` of 1, `seed` 42, `filename_prefix` 'brainiac/prova_<id>'.
  - **Links**: every link (`['<node>', <output>]`) points to a node in the graph.
  - **Loaders**: the flux GGUF graph uses `UnetLoaderGGUF`; the Wan graph uses `Wan22ImageToVideoLatent` with `length` 25, and `SaveAnimatedWEBP` with fps 16; Qwen-Image uses `LoraLoaderModelOnly` with the Lightning file.
  - **Refusals**: `trialRefusal` names a node missing from the facts («Questo ComfyUI non ha il nodo UnetLoaderGGUF») and a file not in `loaderNames` («ComfyUI non vede il file z_image_turbo_bf16.safetensors»).
  - **Catalog lint**: the lint test passes with the Wan entry.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.** Read each template's widget values with `curl -s http://127.0.0.1:8188/templates/<name>.json` (read-only; ComfyUI is up on this machine), and hash the Wan files with `sha256sum` (minutes for 20 GB: run it in the background).

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): trial graphs for the curated recipes, and Wan 2.2 TI2V 5B`.

### Task 20: ImageTrialController

**Files:**
- Create: `lib/features/settings/providers/image_trial_controller.dart`
- Create: `test/features/settings/image_trial_controller_test.dart`

**Interfaces:**
- Consumes:
  - Task 3 (`submitPrompt`, `events`, `history`, `view`, `interrupt`, `deleteQueued`, `free`, `queue`);
  - Task 19;
  - `inferenceGateProvider` (`whenIdle`, `enter`, `leave`, `busy`);
  - `machineProbeProvider.gpuVram(GpuMaker)`;
  - the prefs, as `reader_vram_provider.dart` keeps `image_reader_vram_v1`.
- Produces:
  - `enum TrialPhase { waitingChat, queued, running, saving, done, failed, stopped }`
  - `class TrialResult { List<int> bytes; bool video; int width; int height; int steps; Duration elapsed; int? measuredVramBytes; String savedAs; }`
  - `class TrialState { String? recipeId; TrialPhase? phase; int? ahead; int? step; int? maxStep; DateTime? startedAt; bool chatBusy; TrialResult? result; String? error; }`
  - `class ImageTrialController extends StateNotifier<TrialState>`, with:
    - `Future<void> run(ModelCatalogEntry recipe)`
    - `Future<void> stop()`
    - `bool get running`
  - `final imageTrialProvider = StateNotifierProvider<ImageTrialController, TrialState>`: not autoDispose. Rewire Task 4's `imageTrialRunningProvider` to `() => ref.read(imageTrialProvider.notifier).running`.
  - `final recipeVramProvider = NotifierProvider<RecipeVram, Map<String, int>>`: prefs key `image_recipe_vram_v1`, recipe id → peak bytes.
  - `final imageTrialTimingProvider = Provider<({Duration image, Duration video, Duration poll, Duration sample})>`: (5 min, 15 min, 1 s, 1 s) by default.
  - The copy:
    - «La chat sta usando il modello: la prova parte quando ha finito»;
    - «ComfyUI ha 1 lavoro prima di questo»;
    - «Passo 3 di 8»;
    - «La prima volta ComfyUI compila i kernel: può metterci di più»;
    - «Prova finita: immagine pronta» and «Prova finita: video pronto»;
    - «VRAM liberata»;
    - «La prova ha superato 5 minuti: l'ho fermata.»;
    - «ComfyUI non risponde più: la prova si è fermata.»;
    - «La chat usa la GPU insieme alla prova: tutte e due vanno più piano.» (`chatBusy` while running).

- [ ] **Step 1: Write the failing tests** (fake client, a fake gate with `busy` toggles, fake GPU sampler, a fake clock):
  - **Waiting for the chat**: with the gate busy, the phase is `waitingChat` and nothing is posted; it posts once the gate is idle. During the run the gate is entered (busy for background), and it is left on every end: done, failed, stopped, timeout, or ComfyUI gone.
  - **One at a time**: a second `run` while running is refused with `error` «C'è già una prova in corso.».
  - **Progress**: events `progress` 3/8 give `step` 3 and `maxStep` 8; `execution_success` reads `history`, then `view`, and gives a `TrialResult`. `savedAs` reads '~/ai/outputs/brainiac/prova_sd15_00001_.png' from the outputs path.
  - **The measure**: the sampled VRAM peak minus the value before the start becomes `measuredVramBytes` and is saved under `image_recipe_vram_v1`.
  - **After**: `free()` is called once at the end of a successful run, and once after a failure.
  - **Stop**: `stop()` posts `interrupt(promptId)` and `deleteQueued(promptId)`, and ends `stopped`.
  - **Failure**: `execution_error` ends `failed` with «KSampler: <prima riga>».
  - **The cap**: the fake clock past 5 minutes ends with «La prova ha superato 5 minuti: l'ho fermata.» and an interrupt.
  - **ComfyUI gone** (Review Focus 1): the WebSocket stream closes and `queue()` returns null, and the run ends within one poll with «ComfyUI non risponde più: la prova si è fermata.», with the gate left.
  - **The chat during a trial**: the gate's `busy` turning true during the run sets `chatBusy` and does not stop the trial.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): one trial at a time, measured and freed`.

### Task 21: «Prova» in the big card and in the recipe rows

**Files:**
- Create: `lib/features/settings/widgets/ai/image_engine/trial_panel.dart`: progress, result and errors.
- Modify: `comfy_card_actions.dart` (Task 17): the «Prova» action, with a recipe for the app.
- Modify: `lib/features/settings/widgets/ai/recipe_rows.dart`: a «Prova» action on ready rows, and `measuredVramBytes` from `recipeVramProvider` passed to `fitOf`.
- Test: extend `comfy_big_card_test.dart`, and create `test/features/settings/widgets/ai/image_engine/trial_panel_test.dart`.

**Interfaces:**
- Consumes: Task 20, `trialSpecs`, `trialRefusal`, `fitOf`, `GpuBlockNote`.
- Produces: `class TrialPanel extends ConsumerWidget { const TrialPanel({super.key}); }`. It is shown in the big card's outcomes, whatever button started the trial.

- [ ] **Step 1: Write the failing tests**:
  - **Disabled «Prova»**:
    - with ComfyUI off: «ComfyUI è spento»;
    - with a hand-typed `imageModel`: «La prova gira solo con le ricette della app»;
    - for a recipe that fits only «a motore fermo»: disabled, with the `GpuBlockNote` under it;
    - for a recipe with a `trialRefusal`: disabled, with the refusal's words.
  - **During a run**, the panel shows:
    - «Passo 3 di 8» with a progress bar, and «Ferma la prova»;
    - the waiting line when `waitingChat`;
    - «ComfyUI ha 1 lavoro prima di questo» when `ahead` is 1;
    - the `chatBusy` line.
  - **After a run**:
    - the image at most 240 px, opening a full-size dialog on tap;
    - the line «1024×1024 · 8 passi · 6,2 s · VRAM misurata 14,1 GB»;
    - the saved path with «Apri la cartella»;
    - Orca hears «Prova finita: immagine pronta» (announcement captured with `tester.binding` semantics, as `engine_deck_test` does).
  - **Recipe row**: «Prova» on a ready recipe row runs that recipe.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): «Prova» in the card and in the recipe rows`.

## Phase F — repair, logos, docs, verification (Tasks 22–24)

### Task 22: ComfyUI-GGUF repair

**Files:**
- Create: `lib/features/settings/widgets/ai/image_engine/gguf_repair_note.dart`
- Modify: `comfy_big_card.dart`: the note under the actions. The Funzioni small card's urgent line is Task 18's.
- Test: `test/features/settings/widgets/ai/image_engine/gguf_repair_note_test.dart`

**Interfaces:**
- Consumes: `comfySetupProvider.customNodeFolders` (Task 17), `comfyNodeFactsProvider`, `ImageEngineController.repairGguf`, and `comfyContainerControlProvider.logs()` for the reason.
- Produces:
  - `bool ggufBroken({required List<String> folders, required NodeFacts? facts})`: pure, in `comfy_state.dart`. True when 'ComfyUI-GGUF' is in the folders and `UnetLoaderGGUF` is not in the facts.
  - `String? ggufReason(String log)`: «manca il pacchetto Python gguf» when the log has `No module named 'gguf'`.

- [ ] **Step 1: Write the failing tests**:
  - The note reads «ComfyUI-GGUF non si carica: manca il pacchetto Python gguf. Le ricette GGUF (FLUX.1 dev, i GGUF di unsloth) non girano.».
  - The button reads «Installa le dipendenze di ComfyUI-GGUF»; its dialog «Installare le dipendenze?» has the lead «Scarica da PyPI i pacchetti di ComfyUI-GGUF dentro il container, come fa lo script d'avvio.» and calls `repairGguf` once; after an ok it offers «Riavvia».
  - The note «Si perde se il container viene ricreato: per tenerla, aggiungi la stessa riga a ~/ai/scripts/comfyui_entrypoint.sh (lo modifichi tu, la app no).».
  - The note is absent when GGUF loads, and absent when the folder is not there.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(image-engine): say when ComfyUI-GGUF does not load, and repair it`.

### Task 23: Logos of the image and video makers

**Files:**
- Add images, each the organisation's Hugging Face avatar, downloaded once with `curl` into a new empty scratch folder, checked as a real PNG or WebP (`file`), then copied into `assets/images/model_logos/`: `blackforestlabs.webp`, `stabilityai.webp`, `tongyi.webp` (Tongyi-MAI), `wanai.webp` (Wan-AI), `lightricks.webp`, `tencent.webp`, `minimax.webp`, `krea.webp`. The folder is already declared in `pubspec.yaml`, so no pubspec change.
- Modify: `lib/core/services/model_maker.dart` (the doc gets each source URL and the date 2026-11-23), `lib/core/services/model_brand.dart` (the families).
- Test: the existing logo guards (`test/core/services/model_brand_test.dart`, the asset-exists guard).

**Interfaces:**
- Produces:
  - `ModelMaker` entries `blackForestLabs('Black Forest Labs')`, `stabilityAi('Stability AI')`, `tongyi('Tongyi-MAI')`, `wan('Wan-AI')`, `lightricks('Lightricks')`, `tencent('Tencent')`, `minimax('MiniMax')`, `krea('Krea')`.
  - The `modelBrandOf` families, matched on whole words:
    - 'flux' → blackForestLabs;
    - 'sd', 'sdxl', 'stable' with 'diffusion' → stabilityAi;
    - 'zimage' (from 'Z-Image'), and 'z' followed by 'image' → tongyi;
    - 'wan' → wan;
    - 'ltx', 'ltxv' → lightricks;
    - 'hunyuan' → tencent;
    - 'minimax' → minimax;
    - 'krea' → krea.
    'qwen' stays Qwen, so Qwen-Image is Qwen's.

- [ ] **Step 1: Write the failing tests**:
  - `modelBrandOf` gives Black Forest Labs for 'FLUX.2 klein 4B' and 'flux1-dev-Q6_K.gguf'; Tongyi-MAI for 'Z-Image Turbo'; Wan-AI for 'wan2.2_ti2v_5B_fp16.safetensors'; Lightricks for 'LTX-2.3'; Qwen for 'Qwen-Image 2512'; null for 'SeedVR2'.
  - Every new asset path exists and decodes.

- [ ] **Step 2: Run them.** Expected: FAIL.

- [ ] **Step 3: Download, check and add the images; implement the entries and the families.**

- [ ] **Step 4: Run them.** Expected: PASS.

- [ ] **Step 5: Commit** `feat(logos): ComfyUI and the makers of image and video models`.

### Task 24: Map, live check, PNGs and final gates

**Files:**
- Modify: `.claude/CLAUDE.md`. In «Mappa»:
  - a «Motore delle immagini» entry (files of this plan, rules: loopback, Docker labels, pinned downloads, Hugging Bay read-only, one trial through `InferenceGate`, the live check command);
  - the «Immagini» entry: «Creare immagini» now lives in the image engine deck.
- Create: `test/live/image_engine_live_check_test.dart`. It is skipped unless `IMAGE_ENGINE_LIVE=1`, never in the gates. It reads:
  - the container lookup, `/system_stats`, `/queue`, the templates snapshot and the node facts;
  - one Hugging Face `list` and one Hugging Bay `search`;
  - then runs one SD 1.5 trial at 512² and prints its line.
- Modify: `test/features/settings/settings_png_test.dart`: the three pages' PNG cases `settings_image_functions_1280`, `settings_image_models_1280` and `settings_image_suggestions_1280`.

- [ ] **Step 1: Write the live check and the PNG cases.**

- [ ] **Step 2: Run the three gates.** Expected:
  - `dart format --output=none --set-exit-if-changed lib test tool`: exit 0;
  - `flutter analyze`: «No issues found!»;
  - `flutter test`: all passed, exit 0.

- [ ] **Step 3: Make the PNGs and look at each.** Run `SETTINGS_PNG=<scratchpad>/png flutter test test/features/settings/settings_png_test.dart`.

- [ ] **Step 4: Run the live check, only with the GPU free.** First check `cat /sys/class/drm/card1/device/mem_info_vram_used` (under 4 GiB) and that no agent run is in flight. Then run `IMAGE_ENGINE_LIVE=1 flutter test test/live/image_engine_live_check_test.dart`. Expected: PASS and one trial line.

- [ ] **Step 5: Commit** `docs: map the image engine; live check and PNG cases`.

---

## Self-review notes

- **Spec coverage** (spec § → task):
  - §6 layout → Task 18; §7 card → Task 17; §8.1–8.4 → Tasks 1, 2, 4; §8.5 → Task 22.
  - §9 → Task 5.
  - §10 → Tasks 7, 8, 16; §11 → Tasks 9, 10; §12 → Tasks 11–13, 15, 16; §13 → Task 14.
  - §14 → Tasks 19–21; §15 → Tasks 6, 13.
  - §16 → constraints, plus Tasks 1, 3, 11, 12; §17 → Task 23; §19 → every task, plus Tasks 18 and 24.
- The order keeps the app working at every commit: the pages exist (Tasks 10, 16) before the deck replaces «Creare immagini» (Task 18).
- Names checked across tasks:
  - `comfyLiveProvider`, `imageEngineControllerProvider`, `imageTrialProvider`;
  - `comfyTemplatesProvider`, `comfyNodeFactsProvider`, `imageSuggestionsProvider`;
  - `hfHubClientProvider`, `huggingBayClientProvider`, `imageEngineLauncherProvider`;
  - `imageFakes` in `images_fakes.dart`, which every task extends.
