# BrainiacPlus su macOS — piano fasi 1-2

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rendere il codice Dart consapevole di macOS con cuciture provate da
Linux (fase 1), poi compilare e provare l'app su un Mac (fase 2).

**Architecture:** Un solo enum `HostOs` iniettabile decide il comportamento
per sistema; funzioni Dart pure traducono «cosa fare» in «quale comando»
(apertura file, ricerca eseguibili, scorciatoie, avvio al login). Una guardia
di test inventaria la superficie solo-Linux, così il codice nuovo non la
allarga senza dirlo. La fase 2 è manuale su un Mac, più un workflow CI macOS
che si può scrivere ora e lanciare quando l'utente decide il push.

**Tech Stack:** Flutter/Dart, Riverpod, `flutter_test`; Xcode +
`flutter build macos` solo sul Mac; GitHub Actions `macos-14`.

**Spec:** [`2026-11-07-macos-port-design.md`](2026-11-07-macos-port-design.md)

## Global Constraints

- Solo loopback: nessun task cambia un indirizzo `127.0.0.1`.
- Nessuna dipendenza nuova nel `pubspec.yaml`.
- Non toccare `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`.
- Linux resta il comportamento di default: ogni test Linux esistente resta verde senza modifiche alle attese.
- Testi della UI in italiano; commit semantici in inglese, cosa + perché.
- Gate: `dart format lib test && flutter analyze && flutter test`.
- Tasks 9-10 partono dal branch `feat/macos-title-bar` (unito prima, decisione dell'utente) e Task 9 dalla decisione D2 (App Sandbox spenta).
- xtool non costruisce Flutter: niente in questo piano usa xtool.

## Review Focus

- `HOME` assente nell'ambiente (avvio da launchd): `MacLoginItem` e `ToolLocator` non devono lanciare eccezioni, ma rispondere «non disponibile». Test in Task 5.
- Homebrew su Mac Intel sta in `/usr/local/bin`, su Apple Silicon in `/opt/homebrew/bin`: `ToolLocator` deve trovarli entrambi, prima Homebrew poi `/usr/bin`. Test in Task 2.
- Percorsi con spazi e apici (`~/Progetti/L'app`): `systemOpenCommand` passa l'argomento come elemento di lista, mai dentro una stringa shell. Test in Task 3.
- Scorciatoia con ⇧ su Mac: ⌘⇧P deve restare distinta da ⌘P. Test in Task 4.
- Su Mac lo strumento script MCP non è offerto (manca `bwrap`): mai eseguito senza scatola. Test in Task 7.

---

## Fase 1 — cuciture, verificabili da Linux

### Task 1: `HostOs`

**Files:**
- Create: `lib/core/platform/host_os.dart`
- Test: `test/core/platform/host_os_test.dart`

**Interfaces:**
- Produces: `enum HostOs { linux, macos, android, other }`;
  `HostOs hostOsFrom(String operatingSystem)`;
  `final hostOsProvider = Provider<HostOs>((ref) => hostOsFrom(Platform.operatingSystem));`
  Ogni task seguente riceve `HostOs` come parametro o legge `hostOsProvider`; i test lo sovrascrivono.

- [ ] **Step 1: Write the failing test**

```dart
test('maps Platform.operatingSystem values', () {
  expect(hostOsFrom('linux'), HostOs.linux);
  expect(hostOsFrom('macos'), HostOs.macos);
  expect(hostOsFrom('android'), HostOs.android);
  expect(hostOsFrom('windows'), HostOs.other);
});
```

- [ ] **Step 2:** Run `flutter test test/core/platform/host_os_test.dart`. Expected: FAIL (file assente).
- [ ] **Step 3:** Implement `hostOsFrom` e `hostOsProvider` in `lib/core/platform/host_os.dart`.
- [ ] **Step 4:** Run lo stesso test. Expected: PASS.
- [ ] **Step 5: Commit** `feat(platform): name the host OS once, so macOS paths can branch on it`

### Task 2: `ToolLocator`

**Files:**
- Create: `lib/core/platform/tool_locator.dart`
- Test: `test/core/platform/tool_locator_test.dart`

**Interfaces:**
- Consumes: `HostOs` (Task 1).
- Produces: `List<String> toolSearchDirs(HostOs os)`;
  `String? locateTool(String name, {required HostOs os, required bool Function(String path) exists})`.
  Valori: linux `['/usr/bin', '/usr/local/bin', '/bin']`; macos `['/opt/homebrew/bin', '/usr/local/bin', '/usr/bin', '/bin']`.

- [ ] **Step 1: Write the failing tests**

```dart
test('macOS prefers Homebrew on Apple Silicon', () {
  final found = locateTool('ffmpeg', os: HostOs.macos,
      exists: (p) => p == '/opt/homebrew/bin/ffmpeg' || p == '/usr/bin/ffmpeg');
  expect(found, '/opt/homebrew/bin/ffmpeg');
});
test('macOS finds Intel Homebrew', () {
  expect(locateTool('brew', os: HostOs.macos, exists: (p) => p == '/usr/local/bin/brew'),
      '/usr/local/bin/brew');
});
test('linux keeps /usr/bin first', () {
  expect(toolSearchDirs(HostOs.linux).first, '/usr/bin');
});
test('missing tool is null, never a guess', () {
  expect(locateTool('bwrap', os: HostOs.macos, exists: (_) => false), isNull);
});
test('a name with a slash is refused', () {
  expect(locateTool('../evil', os: HostOs.linux, exists: (_) => true), isNull);
});
```

- [ ] **Step 2:** Run `flutter test test/core/platform/tool_locator_test.dart`. Expected: FAIL.
- [ ] **Step 3:** Implement. Nessun uso di `PATH` dell'ambiente: elenco fisso, come i `/usr/bin/…` di oggi (un `PATH` manipolato non deve scegliere l'eseguibile).
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `feat(platform): locate tools in fixed per-OS dirs, Homebrew first on macOS`

I chiamanti con `/usr/bin/…` fisso (voce, openssl, flatpak, pkexec) migrano nelle fasi 3-6, ognuno col suo test: qui non si toccano.

### Task 3: aprire file e URL con il comando del sistema

**Files:**
- Create: `lib/core/platform/system_open.dart`
- Modify: `lib/features/ai_assistant/vault/obsidian_app.dart:280`, `lib/features/dashboard/board/tiles/project_actions.dart:46`, `lib/features/dashboard/screens/project_detail_screen.dart:1897`, `lib/features/dashboard/services/project_runner.dart:333`
- Test: `test/core/platform/system_open_test.dart`

**Interfaces:**
- Consumes: `HostOs`.
- Produces: `(String, List<String>) systemOpenCommand(HostOs os, String target)` → linux `('xdg-open', [target])`, macos `('open', [target])`.

- [ ] **Step 1: Write the failing tests**

```dart
test('macOS uses open', () {
  expect(systemOpenCommand(HostOs.macos, '/tmp/x'), ('open', ['/tmp/x']));
});
test('linux uses xdg-open', () {
  expect(systemOpenCommand(HostOs.linux, 'http://localhost:3000'),
      ('xdg-open', ['http://localhost:3000']));
});
test('target with quote and space stays one argument', () {
  final (_, args) = systemOpenCommand(HostOs.macos, "/Users/g/L'app nuova");
  expect(args, ["/Users/g/L'app nuova"]);
});
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement; migra i quattro chiamanti. `project_actions.dart` e `project_detail_screen.dart` oggi passano da `ShellService().executeCommand('xdg-open …')`: passano a `Process.start(cmd, args, mode: ProcessStartMode.detached)`. `project_runner.dart:333` è dentro una riga shell: usa `shellQuote` sul comando scelto, l'URL resta com'è.
- [ ] **Step 4:** Run `flutter test test/core/platform/system_open_test.dart test/features/dashboard`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(platform): open files with open on macOS, xdg-open on Linux`

### Task 4: modificatore primario (Ctrl su Linux, ⌘ su Mac)

**Files:**
- Create: `lib/core/platform/primary_shortcut.dart`
- Modify: le 20 `SingleActivator(…, control: true)` in `panel_chrome.dart`, `ai_chat_panel.dart`, `automation_main_screen.dart`, `automation_row.dart`, `automation_editor.dart`, `step_idea.dart`, `step_plan.dart`, `dashboard_shortcuts.dart`, `project_detail_screen.dart` (elenco: `grep -rn "control: true" lib`)
- Test: `test/core/platform/primary_shortcut_test.dart`

**Interfaces:**
- Consumes: `HostOs`.
- Produces: `SingleActivator primaryActivator(LogicalKeyboardKey key, {bool shift = false, required HostOs os})` → `control: true` su linux/android/other, `meta: true` su macos.

- [ ] **Step 1: Write the failing tests**

```dart
test('macOS maps to meta', () {
  final a = primaryActivator(LogicalKeyboardKey.keyN, os: HostOs.macos);
  expect((a.meta, a.control), (true, false));
});
test('linux maps to control', () {
  final a = primaryActivator(LogicalKeyboardKey.keyN, os: HostOs.linux);
  expect((a.meta, a.control), (false, true));
});
test('shift stays distinct', () {
  final p = primaryActivator(LogicalKeyboardKey.keyP, os: HostOs.macos);
  final sp = primaryActivator(LogicalKeyboardKey.keyP, shift: true, os: HostOs.macos);
  expect(p == sp, isFalse);
  expect(sp.shift, isTrue);
});
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement; migra i 20 punti leggendo `hostOsProvider` (le mappe `const` diventano getter o si costruiscono in `build`). Le etichette visibili «Ctrl+N» passano da una funzione `primaryLabel(HostOs os)` → `'Ctrl'` / `'⌘'` nello stesso file.
- [ ] **Step 4:** Run `flutter test`. Expected: PASS, nessun test esistente cambia attese (Linux = Ctrl).
- [ ] **Step 5: Commit** `feat(shortcuts): use Cmd as the primary modifier on macOS`

### Task 5: avvio al login su Mac (LaunchAgent)

**Files:**
- Create: `lib/core/services/macos_login_item.dart`
- Modify: `lib/core/providers/linux_desktop_integration_provider.dart` (o il provider che la UI legge: trovalo con `graphify query "linuxDesktopIntegrationProvider autostart toggle"`)
- Test: `test/core/services/macos_login_item_test.dart`

**Interfaces:**
- Consumes: `LinuxAutostartResult`, `LinuxAutostartOutcome` (riusati così come sono: stessi tre esiti).
- Produces: `class MacLoginItem { MacLoginItem({required Directory? Function() launchAgentsDir, required String Function() executablePath}); bool isEnabled(); LinuxAutostartResult enable(); LinuxAutostartResult disable(); LinuxAutostartResult sync(bool desired); }`;
  `String launchAgentPlist(String executablePath)`; label `com.cm999club.brainiacplus`, file `com.cm999club.brainiacplus.plist`.

- [ ] **Step 1: Write the failing tests** (cartella temporanea)

```dart
test('enable writes a plist that reads back with RunAtLoad', () {
  final r = item.enable();
  expect(r.outcome, LinuxAutostartOutcome.enabledVerified);
  final text = File('${dir.path}/com.cm999club.brainiacplus.plist').readAsStringSync();
  expect(text, contains('<key>RunAtLoad</key>'));
  expect(text, contains('<string>/Applications/BrainiacPlus.app/Contents/MacOS/BrainiacPlus</string>'));
});
test('a plist pointing at an old binary is not enabled', () { /* scrivi plist con altro path */ expect(item.isEnabled(), isFalse); });
test('disable removes the file and verifies', () { item.enable(); expect(item.disable().outcome, LinuxAutostartOutcome.disabledVerified); });
test('no HOME means failed, not a throw', () {
  final noHome = MacLoginItem(launchAgentsDir: () => null, executablePath: () => '/x');
  expect(noHome.enable().failed, isTrue);
});
test('executable path with & is XML-escaped', () {
  expect(launchAgentPlist('/Apps/A&B.app/x'), contains('A&amp;B'));
});
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Niente `launchctl load`: il file in `~/Library/LaunchAgents` basta al prossimo login. Il provider sceglie `MacLoginItem` quando `hostOsProvider == HostOs.macos`.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `feat(macos): start at login through a verified LaunchAgent plist`

### Task 6: notifiche su macOS

**Files:**
- Modify: `lib/core/services/notification_service.dart:40,56-60`
- Test: `test/core/services/notification_service_test.dart` (crealo se manca)

**Interfaces:**
- Produces: `InitializationSettings notificationInitSettings()` (estratta da `init()`), con `macOS: DarwinInitializationSettings(requestAlertPermission: true, requestBadgePermission: false, requestSoundPermission: false)`; `_supported` include `Platform.isMacOS`.

- [ ] **Step 1: Write the failing test**

```dart
test('macOS settings are present', () {
  final s = notificationInitSettings();
  expect(s.macOS, isNotNull);
  expect(s.linux, isNotNull);
});
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `feat(notifications): initialise the macOS backend`

### Task 7: guardia della superficie solo-Linux

**Files:**
- Create: `test/macos/linux_only_surface_test.dart`

**Interfaces:**
- Produces: `const linuxOnlySurface = <String, Set<String>>{ '/usr/bin/': {...}, '/proc/': {...}, '/sys/': {...}, 'pkexec': {...}, 'flatpak': {...}, 'xdg-open': {...}, 'pw-record': {...}, 'rocm-smi': {...} };` — per ogni marcatore, i file di `lib/` che oggi lo contengono (inventario della spec). Le fasi 3-6 tolgono voci da qui man mano.

- [ ] **Step 1: Write the test**

```dart
test('no new Linux-only code without saying so', () {
  for (final MapEntry(key: marker, value: allowed) in linuxOnlySurface.entries) {
    final found = filesUnder('lib').where((f) => f.readAsStringSync().contains(marker))
        .map((f) => f.path).toSet();
    expect(found.difference(allowed), isEmpty,
        reason: '«$marker» in un file nuovo: aggiungi il ramo macOS o la voce qui');
  }
});
test('the MCP script sandbox is not offered without bwrap', () {
  expect(McpScriptSandbox.availableAt(bwrap: '/nonexistent/bwrap'), isFalse);
});
```

- [ ] **Step 2:** Run `flutter test test/macos/linux_only_surface_test.dart`. Prima con l'elenco vuoto (FAIL, stampa i file), poi riempi l'elenco con quei file. Expected: PASS. `xdg-open` dopo Task 3 resta solo in `system_open.dart`.
- [ ] **Step 3: Commit** `test(macos): pin the Linux-only surface so ports shrink it on purpose`

### Task 8: backend Go per darwin

**Files:**
- Nessuna modifica attesa.

- [ ] **Step 1:** Run `cd go_backend && GOOS=darwin GOARCH=arm64 go build -o /dev/null . && GOOS=darwin GOARCH=arm64 go vet ./...`. Expected: exit 0. Se fallisce, il motivo è un task nuovo (tag di build), non una correzione nascosta.

### Task 9: entitlements e Info.plist (dopo D2, su `feat/macos-title-bar`)

**Files:**
- Modify: `macos/Runner/DebugProfile.entitlements`, `macos/Runner/Release.entitlements`, `macos/Runner/Info.plist`
- Test: `test/macos/entitlements_test.dart`

**Interfaces:**
- Produces: sandbox spenta in entrambi i file; `com.apple.security.cs.allow-jit` solo in Debug; `NSMicrophoneUsageDescription` = `«BrainiacPlus ascolta solo quando premi il microfono o accendi l'ascolto.»`.

- [ ] **Step 1: Write the failing test** (legge i plist come testo, come `runner_window_chrome_test.dart`)

```dart
test('App Sandbox is off in both builds', () {
  for (final f in ['DebugProfile', 'Release']) {
    final t = File('macos/Runner/$f.entitlements').readAsStringSync();
    expect(RegExp(r'app-sandbox</key>\s*<false/>').hasMatch(t), isTrue, reason: f);
  }
});
test('JIT only in debug', () {
  expect(File('macos/Runner/Release.entitlements').readAsStringSync(), isNot(contains('allow-jit')));
});
test('microphone purpose string exists', () {
  expect(File('macos/Runner/Info.plist').readAsStringSync(), contains('NSMicrophoneUsageDescription'));
});
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Modifica i tre file.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `feat(macos): turn off App Sandbox, the agent needs the shell and the home`

### Task 10: workflow CI macOS (scritto ora, lanciato dopo D6)

**Files:**
- Create: `.github/workflows/macos-build.yml`

**Interfaces:**
- Produces: job `build-macos` su `runs-on: macos-14`, `subosito/flutter-action` con la versione di `.metadata`/`pubspec.lock`, passi `flutter pub get`, `flutter test test/macos test/core/platform`, `flutter build macos --debug`; trigger `workflow_dispatch` soltanto (non parte da solo a ogni push).

- [ ] **Step 1:** Scrivi il file. Verifica da Linux: `python3 -c "import yaml,sys; yaml.safe_load(open('.github/workflows/macos-build.yml'))"`. Expected: nessun errore.
- [ ] **Step 2: Commit** `ci(macos): manual workflow that builds the macOS app on Apple Silicon`
- [ ] **Step 3 (dopo il push deciso dall'utente):** `gh workflow run macos-build.yml --ref <branch>`; Expected: job verde. Rosso = il log è l'input della fase 2.

---

## Fase 2 — primo build su un Mac (solo Mac)

### Task 11: build e giro di prova

Prerequisiti sul Mac: Xcode, `xcode-select --install`, Flutter della stessa
versione del PC, Homebrew, `brew install llama.cpp`, un modello GGUF scelto
con D3.

- [ ] **Step 1:** `flutter build macos --debug`. Expected: `✓ Built build/macos/Build/Products/Debug/BrainiacPlus.app`.
- [ ] **Step 2:** `open build/macos/Build/Products/Debug/BrainiacPlus.app`. Expected: finestra con semafori nativi, nessun − □ ×.
- [ ] **Step 3:** `llama-server -m <modello>.gguf --host 127.0.0.1 --port 8081 --alias qwen3.8-27b`; in app preset `llamacpp`, un messaggio in chat. Expected: risposta in streaming, chip velocità acceso.
- [ ] **Step 4:** Terminale embedded: `echo $SHELL; uname -s`. Expected: `/bin/zsh`, `Darwin`.
- [ ] **Step 5:** Ctrl+N → ⌘N apre il wizard; «Apri cartella» apre il Finder.
- [ ] **Step 6:** Impostazioni → avvio al login acceso: `cat ~/Library/LaunchAgents/com.cm999club.brainiacplus.plist`. Expected: `RunAtLoad` e il percorso dell'app.
- [ ] **Step 7:** `lsof -nP -iTCP -sTCP:LISTEN | grep -i brainiac`. Expected: solo `127.0.0.1` (più `:9465` solo con un invito aperto).
- [ ] **Step 8:** Scrivi l'esito in `macos/docs/2026-11-07-macos-port-design.md`, sezione nuova «Esito fase 2»: cosa funziona, cosa no, con le righe d'errore. Commit `docs(macos): first build on a Mac, what works`.

## Fasi 3-8

Ognuna avrà il suo piano in `macos/docs/` quando la fase 2 è verde
(dipendono da cosa mostra un Mac vero): 3 voce (`afplay`, registratore D5,
whisper.cpp Metal), 4 Homebrew in `PackageService` e `ToolSpec.brewFormulae`,
5 sonde Mac per `MachinePart`, 6 app Craft e Obsidian come bundle `.app`,
7 `~/ai` per Mac (`qwenctl`, compose con porte su `127.0.0.1`),
8 distribuzione secondo D1. Più un piano corto per la shell (spec punto 3):
terminale su `$SHELL`, `CommandGuard` con i comandi pericolosi di macOS,
riga «macOS, BSD userland» nel contesto dell'agente.
