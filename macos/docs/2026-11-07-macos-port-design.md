# BrainiacPlus su macOS — design

Data: 2026-11-07. Stato: proposta, nessuna decisione dell'utente ancora presa.
Piano di implementazione: [`2026-11-07-macos-port-plan.md`](2026-11-07-macos-port-plan.md).

## Perché questa cartella

L'utente ha chiesto il piano «dentro /Macos». Su macOS il file system non
distingue maiuscole e minuscole: `Macos/` e `macos/` sono la stessa cartella,
e `macos/` è la cartella della piattaforma Flutter (creata sul branch
`feat/macos-title-bar`, da9b5027, non unito). L'utente ha scelto `macos/`:
i documenti stanno in `macos/docs/`, che non tocca nessun file del progetto
Xcode.

Attenzione: questo branch parte da `main`, dove `macos/` non esiste ancora.
Con solo `macos/docs/` su main, `flutter pub get` vede la cartella
`macos/` e ci scrive file generati non tracciati
(`macos/Flutter/GeneratedPluginRegistrant.swift`,
`macos/Flutter/ephemeral/`): verificato su Linux il 2026-11-07. Il branch
`feat/macos-title-bar` porta `macos/.gitignore` e il registrant già
committato. Ordine consigliato: unire prima `feat/macos-title-bar`, poi
questo branch.

## Obiettivo

Portare tutto l'ecosistema BrainiacPlus su un Mac, non solo la finestra:
app Flutter, voce, AI locale, pagine della macchina, pacchetti, app Craft,
device link, container, backend Go. Linux resta la piattaforma principale.
Ogni funzione che non ha un equivalente onesto su macOS lo dice nella UI
(«non disponibile su macOS») invece di fallire in silenzio.

## Vincoli che non cambiano

- **Solo loopback**: gli endpoint AI, il backend Go (`127.0.0.1:8080`),
  SearXNG (`127.0.0.1:8888`) e `/metrics` restano su `127.0.0.1`. L'unica
  porta di rete resta il device link `:9465`, solo TLS e solo con invito.
- Una inferenza per volta sulla GPU (vale anche per la memoria unificata di
  Apple Silicon).
- Le regole delle dipendenze di `.claude/CLAUDE.md`: un plugin nativo nuovo
  si chiede prima. Questo design non ne aggiunge nessuno.
- File locked (`lib/main.dart`, `go_backend/.env`,
  `android/app/build.gradle.kts`): nessun task li tocca senza ok esplicito.

## Cosa si verifica da dove

- **Da questo PC Linux**: tutto il codice Dart puro (scelta del sistema,
  percorsi, comandi, plist generati) con test che iniettano il sistema
  operativo; test statici sui file di `macos/` (plist, entitlements, Swift
  letto come testo), come `test/macos/runner_window_chrome_test.dart`
  del branch.
- **Solo su un Mac**: `flutter build macos` (serve Xcode e `xcodebuild`;
  Flutter non fa cross-compile da Linux), avvio dell'app, permessi TCC
  (microfono, accesso al disco), firma, notarizzazione, Metal, sensori.
- **xtool non aiuta qui**: xtool costruisce solo pacchetti SwiftPM (l'app
  iPhone compagna `mobile/brainiacplus_ios/`). Non costruisce un'app
  Flutter e non produce un `.app` per macOS.
- **Via di mezzo senza Mac**: un workflow GitHub Actions su runner
  `macos-14` (Apple Silicon) compila `flutter build macos --debug` e gira i
  test. Prova che compila, non che funziona. Serve un push: lo decide
  l'utente.

## Inventario: cosa dipende da Linux oggi

Ricavato con `graphify query` e ricerche mirate su `lib/` (2026-11-07).
Sforzo: S (ore), M (1-3 giorni), L (settimana o più). Rischio: cosa può
andare storto.

### 1. Finestra, runner, scorciatoie

- Oggi: runner GTK `linux/runner/` (`my_application.cc`,
  `FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD`), barra del titolo disegnata
  dall'app (`lib/core/window/`), finestre pannello con
  `desktop_multi_window` (`lib/core/platform/panel_windows.dart`, già
  accetta `Platform.isMacOS`).
- macOS: branch `feat/macos-title-bar` (semafori nativi, barra trasparente
  in `MainFlutterWindow.swift`). Il policy del thread UI è solo GTK: su
  macOS non serve.
- Scorciatoie: 20 `SingleActivator(control: true)` in 9 file (Ctrl+N,
  Ctrl+M, Ctrl+S, Ctrl+Shift+P…). Su Mac l'utente si aspetta ⌘. Serve un
  modificatore primario unico per sistema.
- Sforzo M. Rischio: menu `MainMenu.xib` di default intercetta ⌘Q/⌘W prima
  di Flutter; da provare su Mac.

### 2. Percorsi, apertura file, avvio al login

- `~/.brainiac/` è portabile: resta uguale su Mac (scelta consigliata, una
  sola regola per i due sistemi).
- `~/.local/share` in 8 file (MCP server, checkpoint, vault Obsidian,
  agenti in background, `instagram_cli_service`). Su Mac:
  `~/Library/Application Support/<app>` per i dati di app terze
  (es. Obsidian), oppure lasciare i dati nostri sotto `~/.brainiac/`.
- `xdg-open` in 4 file (`obsidian_app.dart`, `project_actions.dart`,
  `project_runner.dart`, `project_detail_screen.dart`): su Mac `open`.
- Avvio al login: `LinuxDesktopIntegration` scrive
  `~/.config/autostart/*.desktop`. Su Mac: LaunchAgent
  `~/Library/LaunchAgents/com.cm999club.brainiacplus.plist` (`RunAtLoad`),
  stessa regola «scrivi e rileggi». `SMAppService` è l'alternativa nativa
  ma vuole codice Swift e firma: non per la prima versione.
- Sforzo S-M. Rischio basso.

### 3. Shell e terminale

- `ShellService` e `LinuxPlatform` lanciano `bash -c`. macOS ha
  `/bin/bash` 3.2 (2007): funziona, ma niente `${x,,}`, `mapfile`, array
  associativi. La shell dell'utente su Mac è `zsh`. Il terminale embedded
  (`xterm`) dovrebbe usare `$SHELL`.
- `CommandGuard` conosce `sudo`, `rm`, `pkexec`. Su Mac servono anche i
  comandi pericolosi locali: `diskutil erase*`, `csrutil`, `tmutil delete`,
  `spctl --master-disable`, `nvram`.
- Sforzo S-M. Rischio: comandi scritti dall'agente con sintassi GNU
  (`sed -i ''` vs `sed -i`, `stat -c`, `date -d`) falliscono su BSD.
  Mitigazione: nel contesto dell'agente una riga «sistema: macOS, BSD
  userland»; Homebrew `coreutils` come opzione.

### 4. Pacchetti (apt + polkit)

- `lib/core/platform/package_service.dart` (`/usr/bin/pkexec`, apt),
  `packages_screen.dart`, intenti dell'agente (`package_intent.dart`,
  `action_agent.dart`, `agent_tool_executor.dart`), «Installa (apt)» del
  wizard (`ToolSpec.aptPackages`).
- Mac: Homebrew (`/opt/homebrew/bin/brew`), senza root: niente polkit.
  `ToolSpec` guadagna `brewFormulae` accanto ad `aptPackages`.
  `PackageService` diventa due backend dietro la stessa interfaccia.
- Sforzo M. Rischio: Homebrew assente; la UI deve dirlo e mostrare il
  comando d'installazione, mai eseguirlo da sola (scarica ed esegue uno
  script da internet: decide l'utente).

### 5. Voce

- Ingresso: `pw-record`, `parecord`, `arecord`, `pactl`
  (`voice_input_service.dart`, `audio_source.dart`,
  `ambient_listening.dart`, `voice_tab.dart`). Uscita: `pw-play`,
  `paplay`, `aplay` (`voice_output_service.dart`).
- Mac: uscita con `afplay` (di sistema, niente da installare). Ingresso:
  nessun registratore di sistema da riga di comando. Opzioni:
  a) `ffmpeg -f avfoundation -i ":0"` o `sox`/`rec` da Homebrew — zero
  codice nativo, consigliato per partire;
  b) un piccolo helper Swift con `AVAudioEngine` che scrive PCM su stdout
  (costruibile con SwiftPM, quindi anche con xtool per la parte di test).
- whisper.cpp si compila con Metal su Mac (`cmake -DGGML_METAL=ON`); piper
  ha build macOS arm64. Restano in `~/ai`, come su Linux.
- Permesso microfono: `NSMicrophoneUsageDescription` in `Info.plist`; il
  prompt TCC va all'app che apre il microfono. Con un processo figlio
  (`ffmpeg`) il permesso lo eredita l'app genitore se non è in sandbox.
- `NetworkAudioSource` (orecchio dal telefono) è già portabile.
- Sforzo M. Rischio: TCC attribuisce il permesso in modo diverso con app
  non firmata; da provare su Mac.

### 6. AI locale

- Oggi: ROCm su R9700, `llama.cpp` (Qwen 27B, `127.0.0.1:8081`),
  `ds4` (`127.0.0.1:8000`, patch RDNA4 nostra), Ollama
  (`127.0.0.1:11434`); script `~/ai/scripts/qwenctl` e `ds4ctl`.
- Mac (Apple Silicon): niente ROCm, niente ds4 (patch solo gfx1201: **resta
  solo Linux**). Tre motori che parlano già OpenAI `/v1`, quindi il client
  unico `OllamaService` non cambia:
  - **llama.cpp con Metal** (`brew install llama.cpp`, `llama-server`
    su `127.0.0.1:8081`): stesso preset `llamacpp`, stessi
    `timings_per_token` e `/metrics`. Consigliato: zero codice nuovo.
  - **Ollama** per Mac: stesso preset `ollama`.
  - **MLX** (`mlx_lm.server`, OpenAI-compatibile): più veloce su Apple
    Silicon, ma un dialetto in più in `backend_caps.dart` (una colonna + il
    suo test) e niente `/metrics` llama.cpp. Seconda fase, se misurato
    meglio.
- `qwenctl` su Mac: stesso contratto (`start|stop|status`), avvio del
  processo senza Docker; da scrivere in `~/ai` (fuori dal repo).
- Memoria: Qwen 27B Q4 vuole ~17 GB di pesi più il contesto. Sotto 32 GB di
  memoria unificata serve un modello più piccolo. La scelta del modello è
  dell'utente.
- `gpu_detection_service.dart`, `ds4_binary_info.dart`, il pannello log
  ds4 e la nota del modello fisso vanno nascosti su Mac.
- Sforzo M (llama.cpp) / L (MLX). Rischio: velocità diversa, profili in
  `ModelProfiles.defaults` tarati su Qwen ROCm.

### 7. Pagine della macchina e monitor di sistema

- Oggi: `/proc` (12 file: `machine_probes_provider.dart`,
  `disk_io_probe.dart`, `swap_probe.dart`, `process_risk.dart`, …),
  `/sys` e hwmon (`system_metrics_service.dart`,
  `gpu_metrics_service.dart`), `rocm-smi`/`amdgpu`
  (`gpu_process_probe.dart`, `gpu_detail_screen.dart`), `du`, `lsblk`.
- Mac: `sysctl` (CPU, `hw.memsize`), `vm_stat` (RAM, swap), `top -l 1`,
  `ps -axo`, `iostat` (disco), `df`, `diskutil info -plist`. GPU: memoria
  unificata, niente VRAM separata; utilizzo e temperatura solo con
  `powermetrics` (root) — **senza root niente sensori**, come oggi niente
  SMART su Linux.
- L'asse `MachinePart` resta: per ogni parte una sonda per sistema
  (`MachineProbes` con implementazione Linux e Mac), la UI non cambia.
- Sforzo L (quattro pagine). Rischio: numeri che significano cose diverse
  (la «memoria compressa» di macOS non ha equivalente Linux). Prima
  versione: CPU, RAM, disco; GPU con dicitura «memoria unificata».

### 8. App ArtCraft e Obsidian (Flatpak)

- Oggi: `craft_suite_service.dart` (`/usr/bin/flatpak`), `craft_mcp.dart`,
  `craft_updater.dart` (pkexec), `obsidian_app.dart` (Flatpak),
  `agent_registry.dart`.
- Mac: nessun Flatpak. Le app esistenti per Mac sono bundle `.app`
  (cask Homebrew): si trovano con
  `mdfind "kMDItemCFBundleIdentifier == '<id>'"` o in `/Applications`.
  Serve una tabella id Flatpak → bundle id Mac, app per app; quelle senza
  versione Mac **restano solo Linux**. Aggiornamenti: `brew upgrade --cask`.
- I server MCP delle app vanno riletti uno per uno (percorsi dentro il
  bundle).
- Sforzo L. Rischio: copertura parziale della suite.

### 9. Sandbox degli script MCP (bwrap)

- `mcp_script_sandbox.dart` usa `/usr/bin/bwrap`. Su Mac non c'è.
  `sandbox-exec` esiste ma Apple lo dichiara deprecato.
- Scelta sicura per la prima versione: su Mac uno script MCP non fidato
  **non parte** (stesso comportamento di oggi quando `bwrap` manca). Mai
  eseguire senza scatola. `sandbox-exec` con profilo minimo è una fase
  successiva, con il suo design.
- Sforzo S (rifiuto) / M (`sandbox-exec`). Rischio: nessuno col rifiuto.

### 10. Device link (TLS, openssl)

- `link_identity.dart` chiama `/usr/bin/openssl`. Su Mac `/usr/bin/openssl`
  è LibreSSL: i flag usati (`req -x509 -newkey … -addext`) vanno provati;
  in alternativa `openssl@3` da Homebrew (`/opt/homebrew/opt/openssl@3/bin`).
- `DeviceLinkServer` su `:9465`: il Firewall applicativo di macOS chiede
  all'utente se accettare connessioni in entrata. Atteso, da spiegare nel
  foglio «Collega un telefono».
- L'app iPhone compagna parla col Mac come col PC Linux.
- Sforzo S. Rischio: differenze LibreSSL; lo coprono i test di fixture.

### 11. Container Docker

- `~/ai/compose/`: `search.yml` (SearXNG), `monitoring.yml` (Prometheus,
  Grafana con `network_mode: host`), `llm.yml`, `llamacpp.yml`,
  `comfy.yml`.
- Mac: Docker Desktop, OrbStack o colima. `network_mode: host` su Mac non
  vale come su Linux: si passa a porte esplicite legate a `127.0.0.1`
  (`"127.0.0.1:9090:9090"`). I container GPU (llama.cpp ROCm, ComfyUI)
  **restano solo Linux**: su Mac la GPU non entra nei container; llama.cpp
  gira nativo.
- Sforzo S-M (fuori dal repo, in `~/ai`). Rischio: Prometheus che legge
  `/metrics` dell'app dall'host (`host.docker.internal`).

### 12. Notifiche, tray, automazione GUI

- `notification_service.dart` inizializza solo `LinuxInitializationSettings`.
  Su Mac serve `macOS: DarwinInitializationSettings(...)` e la richiesta del
  permesso. Sforzo S.
- Tray/AppIndicator: nel codice non c'è. Niente da portare.
- `ui_command_spool.dart` e `xdotool`/`wmctrl` sono strumenti di sviluppo
  Linux: su Mac si usa Marionette (già in debug). Restano solo Linux.

### 13. Plugin del `pubspec.yaml`

Controllati uno per uno (supporto macOS dei plugin con codice nativo):

- Con supporto macOS, nessuna azione: `sqflite`, `path_provider`,
  `shared_preferences`, `url_launcher`, `device_info_plus`, `file_picker`,
  `desktop_drop`, `desktop_multi_window`, `supabase_flutter`,
  `flutter_local_notifications` (vedi punto 12).
- `sqflite_common_ffi`: usa la `libsqlite3` di sistema, presente su Mac.
- `flutter_secure_storage`: su Mac usa il Portachiavi e vuole
  l'entitlement `keychain-access-groups`. Oggi non ha importatori (debito
  noto): meglio toglierlo prima del porting, con l'ok dell'utente.
- Dart puri, nessun problema: `dio`, `http`, `xterm`, `process_run`,
  `cron`, `grpc`, `dart_mcp`, `marionette_flutter`, `googleapis*`, il resto.
- `ffi`: verificare chi lo usa (`DynamicLibrary.open` di librerie `.so`).

### 14. Backend Go e strumenti

- `go_backend/` è portabile: `GOOS=darwin GOARCH=arm64 go build` si prova
  già da Linux. La contesa della porta 8080 col container llama.cpp è solo
  Linux.
- Il server MCP `.mcpb` (`tool/mcpb/build.sh`) va riletto per i percorsi.
- Emulatore Android embedded: su Mac l'SDK sta in `~/Library/Android/sdk`;
  l'emulatore arm64 c'è.

### 15. Sandbox dell'app, firma, distribuzione

- `macos/Runner/*.entitlements` del branch hanno
  `com.apple.security.app-sandbox = true` e niente `network.client`.
  **L'App Sandbox è incompatibile con BrainiacPlus**: l'app lancia comandi,
  un terminale, legge progetti in tutta la home, avvia `brew`, `git`,
  `llama-server`. I processi figli ereditano la sandbox e non vedono
  `/opt/homebrew` né la home.
- Proposta: sandbox **spenta**, Hardened Runtime acceso, distribuzione
  diretta (non Mac App Store, che richiede la sandbox).
- Firma, tre livelli:
  1. **Firma ad-hoc** (`codesign -s -`, quella di `flutter build macos`):
     basta per l'app costruita e usata sullo stesso Mac. Nessun Apple ID.
  2. **Developer ID + notarizzazione** (`xcrun notarytool`): serve
     l'Apple Developer Program (99 $/anno). Solo se l'app va su altri Mac.
  3. Mac App Store: escluso dalla sandbox.

## Decisioni dell'utente

- **D1 Distribuzione**: solo il proprio Mac (firma ad-hoc, consigliato
  ora) / Developer ID + notarizzazione / App Store (escluso: vuole la
  sandbox).
- **D2 App Sandbox**: spenta (consigliato, unica via con terminale e
  agente) / accesa con funzioni ridotte.
- **D3 Motore AI su Apple Silicon**: llama.cpp Metal (consigliato, stesso
  preset) / Ollama / MLX. E quale modello, secondo la memoria del Mac.
- **D4 Solo loopback**: resta identica (consigliato). Il Firewall di macOS
  chiederà solo per `:9465`.
- **D5 Registratore della voce**: `ffmpeg`/`sox` da Homebrew (consigliato
  per partire) / helper Swift nativo.
- **D6 Quale Mac e come si prova**: un Mac dell'utente con Xcode, e/o un
  workflow GitHub Actions macOS (serve push).
- **D7** Togliere `flutter_secure_storage` prima del porting (regola delle
  dipendenze: rimozione = ok dell'utente).

## Cosa resta solo Linux

ds4 (patch ROCm gfx1201), container GPU (llama.cpp ROCm, ComfyUI), Flatpak
e le app Craft senza versione Mac, polkit/apt, `bwrap` (finché non c'è un
design `sandbox-exec`), sensori senza root, `ui_command_spool`/`xdotool`,
il runner GTK e il suo policy del thread UI.

## Fasi

0. Decisioni D1-D7.
1. **Cuciture verificabili da Linux** (TDD): sistema operativo iniettabile,
   ricerca degli eseguibili, apertura file, modificatore primario,
   LaunchAgent, notifiche, guardia sui percorsi Linux, entitlements.
2. **Primo build su Mac**: unire `feat/macos-title-bar`, `flutter build
   macos`, giro di prova manuale (chat su llama.cpp Metal, terminale, file
   manager, progetti).
3. **Voce** su Mac.
4. **Pacchetti** con Homebrew e wizard.
5. **Pagine della macchina** con sonde Mac.
6. **App Craft e Obsidian** con bundle `.app`.
7. **Ecosistema fuori dal repo** (`~/ai`: `qwenctl` Mac, compose senza
   host network, whisper.cpp/piper con Metal).
8. **Distribuzione** secondo D1.

Le fasi 1-2 hanno il piano dettagliato. Le fasi 3-8 hanno ciascuna il suo
piano quando la 2 è verde, perché dipendono da cosa il primo build mostra
su un Mac vero.
