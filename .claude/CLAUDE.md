---
title: "BrainiacPlus — istruzioni di progetto"
version: 4.0.0
last_updated: 2026-08-24
language: italiano (termini tecnici, comandi e identificatori in inglese)
---

# BrainiacPlus

App Flutter multi-piattaforma (Linux primaria, Android secondaria)
+ gateway Go (`gateway/`, `127.0.0.1:9466`) al bordo, cuore Dart + AI
locale. È l'assistente personale
dell'utente: social automation (Facebook/Instagram Graph API), system
monitoring, terminal e file manager embedded, package management, task
scheduling, e un agente AI che **esegue** task. Vision:
[`.github/agents/AI_VISION.md`](../.github/agents/AI_VISION.md).

> **Reset v4.0.0 (2026-08-24)**: il contratto v3.x da 571 righe vive nella
> storia git di questo file. Qui resta solo ciò che il modello non può dedurre
> dal codice. Le sezioni hanno **nomi, non numeri**: chi linka questo file usa
> il nome della sezione, mai "§N".

## Fatti non deducibili dal codice

- **AI locale a preset** (`lib/core/services/local_ai_presets.dart`):
  `ollama` (`127.0.0.1:11434`; su questa macchina è il servizio di sistema
  `ollama.service`, `User=ollama`, `Restart=always`: l'app lo avvia, ferma
  e riavvia solo con `pkexec systemctl start|stop|restart ollama.service`,
  mai «ollama serve», che ne avvierebbe un secondo sulla stessa porta) |
  `ds4`, «DwarfStar (DS4)» (`127.0.0.1:8000`, server on-demand via
  `~/ai/scripts/ds4ctl`; `ds4ctl stop` esce con 1 se dopo 60 s DS4 scrive
  ancora la cache KV, e un secondo stop lo chiude senza salvarla; non solo
  DeepSeek: V4 Flash, i GLM, Qwen3.8 Flash Next. Il GGUF lo sceglie il menu
  del modello nella card del motore (pagina Motore), fra i file in
  `~/ai/ds4/gguf` e il catalogo `Ds4Model`
  (`ds4_model.dart`, ROCm per modello); salvato in `ds4Model`, arriva a
  ds4ctl come `DS4_MODEL=gguf/<file>`; senza scelta `deepseek-v4-flash`;
  `/v1/models` dice quale è caricato. Cosa carica la build installata lo
  dice il suo binario (`general.architecture`, `readDs4BuildArchs`): quella
  di luglio in `~/ai/ds4` solo DeepSeek V4) |
  `llamacpp` (`127.0.0.1:8081`, Qwen3.8-27B alias `qwen3.8-27b`, via
  `~/ai/scripts/qwenctl`; ~12× più veloce di ds4, non convivono sulla GPU;
  il GGUF lo sceglie il menu del modello nella card del motore (pagina
  Motore), `QwenModel`: `normale`
  unsloth UD-Q4_K_XL, `abliterated` Huihui UD-Q5_K_XL senza rifiuti, usato
  anche dall'Agente per scelta dell'utente, `turbo` DavidAU TURBO Q6_K
  (fusione con Heretic, pochi rifiuti; ~30,9 GB di VRAM, accanto nessun
  modello Ollama sulla GPU), `qwen4` Qwen4-35B-A3B unsloth UD-Q4_K_XL (MoE,
  la tabella engram da 11,5 GB in RAM con `-ot per_layer_token_embd=CPU`;
  il suo template rifiuta `reasoning_effort: medium` con un 500, quindi
  qwenctl lo avvia con `--reasoning-effort low`); arriva a qwenctl come
  `QWEN_MODEL`, e `/props` → `model_path` dice quale è caricato. Dal
  2026-12-08 qwenctl usa il llama.cpp ufficiale in `~/ai/llama.cpp/current`
  (link a `b13046`, release ROCm di ggml-org; per aggiornare si scarica la
  release nuova e si sposta il link), con la vecchia b11081 di
  `~/ai/rizzo-flow/runtimes` come riserva; Unsloth e Ollama tengono il loro) |
  `custom`. Riserva (failover) scelta in Impostazioni → Motore → «Instradamento»
  (`aiFallbackBackend`/`aiFallbackModel`, il modello solo fra quelli che
  Ollama elenca); senza scelta ds4⇄ollama, llamacpp→ollama.
  `ollamaEndpoint` è l'indirizzo di **Personalizzato**, non di Ollama. Il
  suo modello è `customModelName` (dal 2026-11-21; prima condivideva
  `ollamaModelName` con Ollama).
  Client unico `lib/core/services/ollama_service.dart`:
  parla **OpenAI `/v1`** (non l'API nativa Ollama), tool calling nativo con
  fallback al parser a blocchi.
- Gli endpoint AI sono **solo loopback per scelta di sicurezza deliberata**
  dell'utente — non è un bug da "sistemare" — salvo i motori cloud con
  chiave API accesi per singolo progetto (spec `2026-11-20-cloud-engine-keys`):
  chiave nel `.env` del progetto, scelta in `~/.brainiac/cloud_engines.json`,
  spesa in `~/.brainiac/cloud_spend.jsonl`.
- La **porta 8080** è del container Docker `llamacpp` della workstation
  (non più di un backend Go): per liberare GPU e porta,
  `sudo docker stop llamacpp`.
- La **porta 9466** è del gateway Go di BrainiacPlus (in «Mappa», **Gateway**),
  solo su `127.0.0.1`: se la tiene un altro programma il gateway non parte
  (uscita 4) e la card «Client collegati» dice «Porta 9466 occupata»; un
  gateway nostro rimasto orfano si chiude dalla card (`closeOrphanGateway`:
  SIGTERM solo se `/proc/<pid>/exe` finisce in `/brainiac-gateway`).
- **Knowledge graph**: `graphify-out/` (hook git + PreToolUse attivi). Per
  domande sul codebase: `graphify query|path|explain` prima di grep.
- **Motore decisioni** facoltativo: Rizzo Flow (`~/ai/rizzo-flow`,
  `127.0.0.1:8017`, client `lib/core/services/decision_service.dart`): può
  solo aggiungere cautela (chiedere conferma), mai sbloccare un blocco
  deterministico (CommandGuard, trust MCP).
- La GPU regge **una inferenza per volta**: gli agenti in background girano su
  una coda seriale, non parallelizzarli.
- **Ricerca web**: SearXNG è un container Docker (`~/ai/compose/search.yml`,
  `docker compose -f ~/ai/compose/search.yml up -d`) su `127.0.0.1:8888`,
  solo loopback per scelta; spento, la ricerca ripiega su DuckDuckGo.
  NotebookLM passa dalla CLI `nlm` (`~/.local/bin`): l'accesso scade e si
  rinnova con `nlm login` nel terminale, l'app non lo fa da sé.
- **Instagram/Meta in lettura** (dal 2026-11-23): server MCP Python `instagram`
  (`~/ai/instagram-mcp`, repository privato `cm999club/instagram-mcp`), token
  «Unified Login» dell'app Meta «BraniacPlus» in `~/.config/instagram-mcp/`
  (copre `account-personale` e `cm.999club`, parametro `account`). È registrato in
  Claude Code e, come **ponte**, fra i `mcpServers` dell'app (nome
  `instagram`): lo tolgono B5 e il modulo social del gateway (piano
  `2026-11-22-go-gateway-social.md`). Sito dell'app per privacy e
  reindirizzamento: `https://cm999club.vercel.app`.
- **3D** (dal 2026-12-07, modelli pronti della pagina MCP,
  `mcp_server_templates.dart`): `blender` è `blender-mcp-rs` 1.9.0 (MIT,
  `cargo install`, addon BlenderMCP in Blender su `127.0.0.1:9876`; parte coi
  4 strumenti locali, quelli degli asset vanno in rete), `sculta` è
  `sculta-3d` 0.4.6 via `npx` (ex Forma, **GPL-3.0**: solo programma esterno,
  mai il suo codice nell'app). Design:
  `docs/superpowers/specs/2026-12-07-blender-sculta-mcp-design.md`.
- **Velocità del modello**: una misura sola, `InferenceActivity`
  (`lib/core/services/inference_activity.dart`), presa dallo stream in
  `OllamaService` e attribuita a un `InferenceScope` (chat, compito, coda,
  ricerca); il chip in testata, la card del compito e la riga sotto la
  risposta leggono da lì. Solo all'url del preset llamacpp il corpo porta
  `timings_per_token` e `return_progress` (token esatti e «legge il
  contesto · N %» dal vivo). I gauge `predicted_tokens_seconds` e
  `prompt_tokens_seconds` di `/metrics` sono un secchio che si svuota a
  ogni lettura (misurato: 40,7 → 0 in 53 ms): nessun lettore li mostra più;
  da `/metrics` restano la media dall'avvio («media») e occupato/in coda.
- **Loghi dei modelli** (l'utente li vuole ovunque compare un modello):
  registro `ModelMaker` (`lib/core/services/model_maker.dart`, avatar
  Hugging Face in `assets/images/model_logos/`, fonte e data nel doc), una
  regola sola nome → autore, `modelBrandOf` (`model_brand.dart`). I nomi del
  cloud (`claude`, `gemini`, `gpt-4o`) non hanno logo: in Ollama sono
  modelli locali rinominati. Per un modello, anche in «motore · modello»,
  `ModelMark`. Dove c'è solo il motore, il logo ufficiale del suo servizio
  (scelta dell'utente, 2026-11-20 pomeriggio), widget `EngineMark`: il lama
  di Ollama, il simbolo di DwarfStar, Qwen tiene il suo (distintivo huihui-ai
  da 24 px), Personalizzato Claude · ChatGPT · Google in un segno solo
  (`ServiceMark`, illustrativo: l'app non manda chiavi). Registro
  `ServiceLogo` + regola `engineLogo()` in `lib/core/services/service_logo.dart`,
  file in `assets/images/engine_logos/` (fonte e data nel doc).

## Sicurezza e file locked

Modifica **solo su richiesta esplicita dell'utente**: `lib/main.dart`,
`go_backend/.env`, `android/app/build.gradle.kts`.

`pubspec.yaml` — dipendenze (deciso dall'utente il 2026-09-30):
- **Si possono aggiungere senza chiedere** pacchetti con publisher verificato
  `dart.dev` / `flutter.dev` / `google.dev`, oppure molto usati e mantenuti
  (pub.dev: publisher verificato, aggiornato negli ultimi 12 mesi, licenza
  permissiva BSD/MIT/Apache). Una dipendenza per PR, nel messaggio di commit
  il **perché** e la **licenza**, gate verdi.
- **Chiedi prima** per tutto il resto: pacchetti senza publisher verificato,
  plugin nativi che toccano permessi o `android/`, licenze copyleft, cambi di
  versione di Flutter/SDK, upgrade maggiori, e qualunque rimozione.
- Motivo: l'app esegue comandi, legge file e apre il microfono — ogni
  pacchetto è codice di terzi dentro quel perimetro.

Dipendenze Go (`gateway/go.mod`): senza chiedere solo `golang.org/x/*` e
l'SDK MCP ufficiale con le sue dipendenze (go-cmp, jsonschema-go,
segmentio/encoding, uritemplate, golang-jwt); ogni altra si chiede. Una
dipendenza per commit, nel messaggio il **perché** e la **licenza**.

Mai toccare senza chiedere: segreti e credenziali (`.env*`, `*.key`, `*.pem`,
`key.properties`), artefatti di build, config di firma/store (`android/app/`,
`ios/`), file di sistema fuori dal repo. Niente comandi distruttivi (`rm -rf`,
`git push --force`, drop di DB) senza approvazione.

## Gate di qualità

Prima di dire "fatto", tre gate verdi:

```bash
dart format lib test && flutter analyze && flutter test    # Flutter
gateway/gate.sh                                            # Go: gofmt, vet, test -race, govulncheck
```

Coverage: codice critico (auth, JWT, OAuth social, pagamenti) **≥ 90%**, resto
≥ 80%, prototipi esenti ma dichiarati tali. Per output non-codice il gate è
aprire e verificare il file prodotto. Mai marcare un task completato con test
rossi o lavoro parziale.

## Comandi

```bash
flutter run -d linux        # dev loop (hot reload)
flutter run -d linux --flavor dev   # come sopra, in build/linux/x64/dev/: non tocca il bundle né l'icona del dock
```

## Convenzioni

- **Commit semantici in inglese** (`feat:` `fix:` `docs:` `chore:` `style:`
  `test:` `perf:`), messaggio = cosa + perché. Branch per feature,
  `merge --no-ff` su `main`. **Niente push senza ok esplicito.**
- Spec e piani in `docs/superpowers/{specs,plans}/AAAA-MM-GG-<topic>[-design].md`.
- **Riverpod** per lo stato (`provider` è legacy in rimozione, vedi Debito
  noto). UI col design system: `GlassCard`/`BlurContainer` (`glassmorphism.dart`) + `AppIcons` (Lucide)
  da `lib/core/theme/`, `ConsumerWidget`.
- **Micro-change**: una responsabilità per PR, niente refactor opportunistici.
  Lavoro extra scoperto in corsa → segnalalo, non farlo di nascosto.
- Ambiguità che cambia il lavoro, file locked, trade-off rilevanti, o
  un'istruzione di questo file che contraddice la richiesta → **chiedi prima**
  (`AskUserQuestion`).
- Niente `print`/`debugPrint` in produzione; niente segreti hardcoded; nuove
  dipendenze motivate esplicitamente.

## Debito noto

Chiedi prima di sistemare. **Sweep completato il 2026-08-25** (autorizzato
inline): scheduler consolidati su `task_scheduler_service.dart` (unico
superstite; il callback è cablato dal 2026-08-27:
`features/automation/controllers/automation_scheduler.dart` chiama
`executeAutomation`), Instagram ridotto al solo `instagram_cli_service`
(gli altri due erano dead code, uno su API Meta dismessa), `provider` rimosso
dal pubspec (l'isola legacy era irraggiungibile), tabs settings appiattite in
`screens/tabs/`, barrel `routes.dart` eliminato.

Aperti (dalla rimozione dei «Servizi collegati», 2026-10-01):
- `pubspec.yaml`: `fl_chart`, `font_awesome_flutter` e `flutter_secure_storage`
  non hanno più importatori in lib/test/tool — toglierli chiede l'ok
  dell'utente (regola delle dipendenze). `flutter_secure_storage` è un
  plugin nativo, ancora linkato nel runner Linux.
- `lib/core/services/instagram_cli_service.dart` è raggiungibile solo da
  `tool/instagram_cli_runner.dart`. Il client Dart del vecchio backend Go
  (`auth_service.dart`, `api_client.dart`) è stato tolto il 2026-11-22.
- Token vecchi fuori dal file delle impostazioni: eventuali voci nel
  portachiavi di sistema scritte prima di maggio dal vecchio
  SettingsController, e copie nell'Auto Backup di Android
  (`android/app` è locked).
- Automazioni: riaccese il 2026-11-03, dopo il redesign. La pagina nuova
  non offre più «Connect X» (`isServiceConfigured` vero solo per `custom`):
  resta solo nel codice morto dell'area (`available_templates_widget.dart`,
  `features/automation/automation_screen.dart`,
  `automation_template_selection_provider.dart`). Toglierlo chiede l'ok
  dell'utente.
- **Flutter 3.50.0 / Dart 3.14** dal 2026-11-15 (lock e formattazione sono
  di questa versione). Su Linux ogni bundle ricostruito con la 3.50 disegna
  con **Impeller su OpenGL ES** (default dalla 3.47; non Skia, non Vulkan:
  il runner GTK accetta solo `opengl` o `software`). `flutter test` disegna
  ancora con Skia software: le PNG di revisione (`WORKSPACE3D_PNG`,
  `DASHBOARD_PNG`, `HISTORY_PNG`, `AUTOMATIONS_PNG`) non sono i pixel
  dell'app. I widget Material vengono da
  `package:material_ui/material_ui.dart`, **mai** da
  `package:flutter/material.dart` (deprecato: sono classi diverse, un
  widget dell'una non vede `Theme`/`Material` dell'altra). Nei test un
  suggerimento si cerca con `findTooltip` (`test/support/find_tooltip.dart`):
  `find.byTooltip` conosce solo il Tooltip vecchio (guardia accanto).
  Un pacchetto che porta widget di `flutter/material.dart` nell'albero
  chiede `MaterialUiCompatibilityBridge` attorno al suo sottoalbero; oggi
  nessuno. Marionette (solo debug) riconosce i tipi vecchi: può non vedere
  un pulsante senza chiave. `xterm`, `flutter_speed_dial`,
  `glassmorphism_ui` e `supabase_flutter` non hanno importatori in lib:
  toglierli chiede l'ok dell'utente. AGP 9.1.1 in `android/app` resta
  escluso (file locked).

## Mappa

- `lib/features/<dominio>/` — activity, ai_assistant, automation,
  companion, connections, craft_apps, dashboard, devices, file_manager, onboarding,
  packages, phone, settings, terminal, voice, workspace3d (se aggiungi un dominio,
  aggiorna questa riga). `lib/core/` condiviso: servizi, tema, db,
  network, providers. I progetti del workspace sono **poliglotti**: detection
  per marker e comandi per toolchain in `lib/core/services/project_kind.dart`
  (un linguaggio nuovo = 1 riga in `kindMarkers` + i suoi comandi).
- **Telefoni** (device link v2): il desktop gira solo su Linux; Android è
  il volto «telefono» della stessa app (`features/phone/`), l'iPhone ha
  l'app SwiftUI `mobile/brainiacplus_ios/`. Le due app del telefono si
  chiamano **BrainiacPlus** e hanno lo stesso id,
  `com.cm999club.brainiacplus` (scelta dell'utente del 2026-12-16: mai
  «BrainiacMic»); il desktop Linux resta `com.cm999club.brainiac_plus`,
  e il `namespace` Kotlin pure. xtool costruisce solo SwiftPM, non
  Flutter: `xtool dev` col cavo, dopo `xtool setup` con l'Apple ID
  dell'utente; `swift test` lì prova il protocollo su Linux.
  Porta `:9465` di `DeviceLinkServer` (`core/services/device_link/`),
  **solo TLS** (certificato autofirmato in `~/.brainiac/device_link/`,
  creato con `/usr/bin/openssl`; impronta SHA-256 nel QR come `fp=`, il
  telefono fa pinning; senza certificato la porta resta chiusa), aperta
  solo con un invito sullo schermo o un dispositivo collegato;
  l'orecchio vi si attacca (`NetworkAudioSource`). Invito monouso 10 min →
  token per dispositivo (`ExtendedAppSettings.linkedDevices`). Il
  collegamento vive dentro l'app desktop: nascosta nella tray resta su,
  «Esci» taglia fuori il telefono, e il dialogo di chiusura lo dice
  (`linkedPhonesNotice` in `linux_window_lifecycle_service.dart`). Le fixture
  JSON in `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/` sono
  il protocollo: le leggono i test Dart e Swift.
  **Fuori casa senza Tailscale** (dal 2026-12-08): il punto d'incontro è
  un Worker Cloudflare con un Durable Object per stanza (`relay/`, TS,
  `npx wrangler deploy`), che vede solo byte TLS: il pinning resta da capo
  a capo. Il PC ci tiene un WebSocket di controllo e apre un flusso per
  telefono verso `127.0.0.1:9465` (`device_link/relay/`, ponti
  `RelayHostBridge`/`RelayPhoneBridge`); stanza e chiave in
  `~/.brainiac/device_link/relay.json`, indirizzo in `relayUrl` (scheda
  Telefoni, «Fuori casa»; di serie il Worker dell'utente, `kDefaultRelayUrl`).
  Ognuno può pubblicare il suo: «Usa il tuo Cloudflare» nella scheda
  scrive i file del Worker, che viaggiano come asset, in `~/brainiac-relay`
  (`relay_worker_kit.dart`), guida in `relay/README.md`. Sul telefono il QR mette fra gli indirizzi il
  segnaposto `relay.brainiac.invalid:1`, risolto in `resolveLinkAddress`.
  In casa il QR porta anche `<nome>.local` (annunciato da Avahi, se c'è):
  il telefono lo chiede con mDNS, domanda QU, quindi senza «multicast
  lock» (`device_link/local_name.dart`), quando l'IP del QR è cambiato.
  Strada diretta (tappa 3): il QR mette `direct.brainiac.invalid:1`
  prima del punto d'incontro; con una sessione già su il telefono
  (`features/phone/direct/`, `flutter_webrtc`) manda `p2p.offer` dentro
  di lei, il PC risponde con `brainiac-gateway p2p` (pion, solo STUN;
  `P2pHost`) e porta ogni canale dati a `127.0.0.1:9465` (il canale «boot»
  no). Un tentativo fallito aspetta un minuto. `flutter_webrtc` (scelta
  dell'utente, 2026-12-08) scarica libwebrtc nella build Linux (+25 MB nel
  bundle, che non la usa) e pesa ~15 MB nell'APK.
  Design: `docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md`. UI in `features/devices/`
  (pannello, foglio «Collega un telefono», tappa 4 del wizard). Oltre
  all'audio, **sessioni dati** (handshake `session`, max 2 per dispositivo
  e 6 in tutto): richieste JSON ed eventi spinti per la chat del PC (M2).
  Lato desktop `features/devices/phone_api/` (`PhoneSessionApi` legge,
  `PhoneChatActions` scrive passando da `ChatScopeGate`, `PhoneEventBridge`
  spinge gli eventi; li instrada `routePhoneRequest`); un invio dal telefono
  è `ComposeOrigin.phone`, che in Agente **conversa soltanto** salvo
  `LinkedDevice.canRunAgent` (interruttore per dispositivo nel pannello).
  Lato Android `features/phone/`: `PhoneSessionClient` e le schede Voce ·
  Progetti (`projects/`); dal telefono non c'è nessuna via verso la plancia
  (guardia in `test/features/phone/phone_shell_test.dart`).
  **File dal telefono** (dal 2026-11-30): un socket per file, handshake
  `upload` (uno per telefono, 4 in tutto, 64 GiB al massimo), byte binari a
  pezzi da 256 KiB con `ack` dei byte scritti (finestra 8 MiB). Il parziale
  aspetta in `~/.brainiac/uploads/` (sola lettura dentro `run`; buttato dopo
  7 giorni) e riprende dallo stesso punto; finito, passa in
  `<progetto>/inbox/` (`PhoneInbox`, `core/services/device_link/phone_inbox.dart`:
  nome sicuro, mai sopra un file, inbox che è un link rifiutata) col suo
  `.gitignore` che tiene i file fuori da git. Spazio: i byte mancanti più
  2 GB (`diskVerdict`). Dal telefono si creano solo progetti creativi
  (`project.recipes`, `project.create` → `createProjectUnattended`, la
  stessa creazione dello strumento `projects create`), una creazione per
  volta, con un modello d'esempio (`phone_project_templates.dart`: diventa
  `brief.md`) e le app ArtCraft scelte. Il telefono le mostra nel mondo
  «Neon cosmico» (`lib/core/widgets/cosmic/`: sfondo con le stelle, vetro,
  pulsanti, orbita e poteri con le scene dal vivo; fermi nei test,
  `CosmicMotion.enabled`, e con «Rimuovi animazioni»), lo stesso del
  wizard di primo avvio e di Ctrl+N sul computer; il benvenuto
  (`phone_welcome_screen.dart`) si vede una volta, prima del primo
  progetto. Su Android il selettore copia i file nella cache dell'app (si
  libera quando tutti gli invii sono andati). L'iPhone non li manda ancora.
  **Hub del progetto** (dal 2026-12-02, `phone_project_hub.dart` sul
  telefono, `phone_api/phone_project_hub.dart` sul PC): `project.overview`
  (app ArtCraft collegate, cartelle `inbox`/`assets`/`exports`, file recenti,
  skill, git delle card), `project.files` e `project.file` in sola lettura,
  percorsi relativi controllati pezzo per pezzo senza seguire link, niente
  nascosti né chiavi, testo filtrato da `scrubOutgoing`, immagini come
  miniatura PNG. «Affida un compito» è `chat.new` + `chat.send` con l'app
  nominata: lavora solo con `canRunAgent`. Sezione «Thread» dell'Hub
  (`phone_project_threads.dart`; sul PC `phone_api/phone_threads.dart`):
  `threads.list`/`threads.get` per ogni telefono, `threads.message` e
  `threads.resolve` solo con `canRunAgent`, evento `thread.changed`.
  **Selettore PC/telefono** (`features/devices/target/`): il bersaglio —
  dove lavora l'agente — è uno solo e condiviso (`DeviceTarget`, evento
  `target.changed`); lo cambiano `DeviceTargetSelector` (testata della
  dashboard e chat del PC) e `PhoneTargetSelector` (telefono). Col telefono
  bersaglio l'agente ha lo strumento `phone` (file della cartella privata
  dell'app, via `DeviceLinkServer.request` → `PhoneToolHost`); offerto solo
  alla chat (`AgentToolSchemas.forRun(phone: true)`). Design:
  `docs/superpowers/specs/2026-11-05-device-target-design.md`. Roadmap:
  `docs/superpowers/specs/2026-10-25-mobile-roadmap-design.md`.
- **Nuovo progetto**: tipi × ricette in `lib/core/project_recipes/`
  (`catalogue.dart`: uno stack nuovo = una `Recipe`, verificata con
  `dart run tool/recipe_smoke.dart --only <id>`); creazione unica in
  `features/dashboard/providers/project_creation_controller.dart` (wizard
  `widgets/new_project/` con Ctrl+N, e il tool chat `projects create`);
  ogni progetto creato ha `.brainiac/project.json` (run/build/test/verify).
  Rust: `api.axum`, `cli.rust`, `library.rust`; un tool mancante si installa
  dal wizard con «Installa (apt)» (`ToolSpec.aptPackages`, via
  `PackageService` e polkit).
  «Progetto creativo» (`AppType.creative`, `creative_recipes.dart`): solo
  file (`brief.md`, `assets/<app>/`, `exports/`), le app in
  `Recipe.craftApps`. Ogni tipo può partire con app ArtCraft collegate:
  `CreationRequest.craftApps` (chip nel passo del piano; per i tipi non
  creativi dietro un pulsante, così flatpak si legge solo se serve, e
  l'argomento `apps` di `projects create`) finisce in `.brainiac/craft.json`.
- **AI assistant** (`lib/features/ai_assistant/`): loop agentico
  (`services/agentic_runner.dart`), coda background + team orchestration
  (`background_agent_queue.dart`, `team_orchestrator.dart`), client MCP
  (`mcp/`, trust gate per-server), modelli per-agente
  (`../settings/providers/llm_client_provider.dart`), run registrate nel
  knowledge graph + schermata `/agent-runs`, vault Obsidian (`vault/`,
  proiezione della memoria, manifest con impronte e journal). Sottoagenti
  del progetto in `.brainiac/agents/<id>.md` (pannello «Sottoagenti»,
  `models/project_agent.dart`; «Assistenti Plus», dieci pronti, uno per
  linguaggio, in `models/plus_assistants.dart`, spec
  `2026-12-17-plus-assistants-design`; sei specialisti di ruolo con solo
  gli strumenti del loro mestiere in `models/team_roles.dart`; la squadra
  come la vedono pannello degli agenti in background e, poi, la stanza 3D:
  `models/project_team.dart`, spec `2026-12-17-background-team-design`): il planner usa il team del progetto e il
  mandato di una run restringe cartelle e strumenti, mai li allarga. Driver
  headless dell'agente vero su un progetto: `tool/project_agent_drive_test.dart`
  (in una Bash in primo piano muore al tetto dei 10 minuti: catene staccate).
  Domande e conferme sono **card in chat** (`models/interaction.dart`,
  `services/interaction_broker.dart`): lo strumento `ask` (1-4 domande,
  2-4 opzioni) e le conferme MCP/comando rischioso/pacchetto passano dal
  broker, com'è finita resta nella conversazione; senza chat sullo schermo
  il dialogo di prima; in background `ask` risponde «decidi tu». «Sempre
  per questo progetto» solo per un server MCP, in `~/.brainiac/approvals.json`
  (mai nel progetto: lì l'agente o un repo potrebbero scriverlo).
  **Thread del progetto** (dal 2026-12-02, `threads/`): la chat di un
  progetto è il suo coordinatore e apre thread con lo strumento `threads`
  (solo lì, mai in coda); ogni giro di un thread è un `BackgroundTask` della
  coda seriale, lo stato lo dice solo `threadStateOf`, i file stanno in
  `project_threads/` della cartella dati dell'app, mai in `.brainiac/`.
  Un thread di un progetto con git lavora sul ramo `thread/<titolo>-<id>`
  nella sua copia, un worktree in `~/BrainiacPlus/thread/<progetto>/<thread>`
  (fuori da `~/.brainiac`, che dentro `run` è in sola lettura; scelta
  dell'utente del 2026-12-03): i giri hanno quella cartella come progetto, la
  cartella della persona non cambia. «Rivedi e unisci» nel pannello
  (`threads/thread_branch.dart`): riepilogo, diff della cronologia, e solo
  dopo «Unisci» `merge --no-ff` nel ramo di partenza (progetto su quel ramo e
  senza modifiche non salvate; un conflitto si annulla), poi copia e ramo si
  tolgono. Niente push: una PR solo dallo strumento `github`.
  Design: `docs/superpowers/specs/2026-12-02-project-threads-design.md`.
  **Cartelle allegate** (dal 2026-12-03, `services/attached_roots.dart`,
  `widgets/chat/attached_folders_bar.dart`): una conversazione allega altri
  progetti e cartelle del PC (`ChatSessionMeta.attachedFolders`), che
  l'agente legge con `@nome/…`; scrive solo in quelle con la matita accesa
  dalla persona (`writableFolders`, con conferma), solo con `@nome/…`, mai
  in `.git` né nella loro `.brainiac`; `run` resta nel progetto. Design:
  `docs/superpowers/specs/2026-12-03-chat-attached-folders-design.md`.
  **Artefatti** (dal 2026-12-03, `artifacts/`, nome scelto dall'utente):
  il modello scrive `<artifact title type>…</artifact>` nella risposta
  (regole in `answer_style.dart`, una copia per chat e Agente; in Agente
  in una risposta senza strumenti), `splitArtifacts` lo legge, la chat
  mostra una card e il pannello a destra (`ChatWorkspace`, a pagina intera
  se stretta). Vivono nel testo dei messaggi: nessun archivio a parte.
  HTML con un clic nella finestra web di BrainiacPlus (Linux) o nel browser.
  **File in chat** (dal 2026-12-05): artefatti, allegati e file scritti da
  una run sono una riga (`artifacts/chat_file_row.dart`) che apre il
  pannello (`doc_panel.dart`): agganciato a destra o staccato e trascinabile,
  si modifica e si salva sul disco (`chat_file_io.dart`, mai in
  `~/.brainiac`); la chat sta su `CosmicBackdrop`. Design:
  `docs/superpowers/specs/2026-12-05-chat-neon-glass-file-panel-design.md`.
  **Editor dei file** (dal 2026-12-05, `lib/core/widgets/code_editor/`): uno
  solo, da IDE (numeri di riga, colori, Ctrl+F/H/G, rientri, stato), per la
  colonna del codice del progetto, la finestra staccata e il pannello della
  chat; nel progetto le righe dei file della chat aprono la colonna
  (`ChatFileOpener`). Viste compatta · normale · ragionamento, ricerca
  (Ctrl+F) e disposizione salvata in `widgets/chat/chat_view_prefs.dart`.
  Design: `docs/superpowers/specs/2026-12-05-ide-editor-chat-views-design.md`.
  La voce risponde alle domande, mai alle approvazioni
  (`services/spoken_choice.dart`). **Skill**: `.brainiac/skills/<slug>.md` con frontmatter
  facoltativo (`description`, `when`, `apps`, `user_only`,
  `services/skill_frontmatter.dart`); un catalogo solo
  (`services/skill_catalog.dart`) unisce le skill del progetto e i prompt
  MCP dei server collegati (`<server>:<prompt>`, Craft solo per le app
  collegate): l'indice nel contesto, lo strumento `skill` (lettura, carica
  il corpo o `prompts/get`) e il menu `/` del composer (chip `/nome`, anche
  da «Usa») leggono da lì. Design:
  `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md`.
- **App ArtCraft di un progetto** (`lib/features/craft_apps/`): quali app
  usa un progetto sta in `.brainiac/craft.json` (`project_craft_link.dart`),
  scritto solo dalla card/pannello «App creative» (nel rail solo se il
  progetto ne ha, sempre da ⋯) e da `apps link|unlink` con qualcuno
  davanti. Il contesto del progetto ne ha un blocco (`craft_context_block.dart`,
  stato da `craftContextSnapshotSyncProvider`). Una run porta gli strumenti
  MCP delle sole app collegate (`craft_tool_scope.dart`, filtro a ogni
  chiamata in `buildOllamaChat`); un'altra app accesa entra solo con
  `apps tools` per quella run. flatpak si legge solo quando serve.
  **L'ArtCraft Launcher è la fonte** (dal 2026-11-15): il Launcher nativo
  installa le app nuove come **AppImage** in `~/Applications` e tiene in
  `~/.local/share/artcraft-launcher/installed.json` e
  `~/.cache/artcraft-launcher/` (catalogo firmato, `feed.json`) cosa c'è e
  le versioni; `craft_launcher_discovery.dart` li legge, il catalogo è le 12
  curate (profilo MCP, estensioni) + quelle del Launcher (senza MCP), e un
  inotify sulle sue cartelle aggiorna la pagina da solo. Gli
  **aggiornamenti li fa il Launcher** (scelta dell'utente): niente API di
  GitHub (60 l'ora), «Controlla ora» chiede una volta il feed
  `api.storyteller.ai/v1/craft_apps/release_info`; senza Launcher,
  «Installa il Launcher» lo scarica dal feed con lo SHA-256.
- **Voce ovunque** (`lib/features/voice/`, spec D11): Ctrl+M ascolta in
  ogni sezione (`voice_key.dart`, un handler della tastiera per tutta l'app,
  ospitato sopra la dashboard); Handy (`/usr/bin/handy -f <wav> --json`,
  ~0,5 s a frase) trascrive in `VoiceInputService`, whisper.cpp è la
  riserva. Il router (`voice_router.dart`): card con domanda in attesa →
  comandi della schermata in cima e della shell (`voice_actions.dart`,
  registrati da chi li possiede; frasi in `voice_action_sets.dart` e
  `craft_apps/craft_voice_commands.dart`) → chat di dove sei, come testo
  scritto (`allowAgent`: in Agente l'agente lavora). Le approvazioni mai a
  voce; i comandi distruttivi chiedono un clic. L'orecchio ambientale resta
  solo conversazione.
- **Approfondisci** (`lib/features/ai_assistant/research/`): pipeline
  (`research_pipeline.dart`), proposte (`context_proposal.dart`), registro
  fonti (`project_sources_service.dart`) e client NotebookLM
  (`notebooklm_client.dart`); una ricerca per volta, ogni chiamata al modello
  passa da `InferenceGate`. In `.brainiac/`: `description.md`, `sources.json`,
  `proposals/`, `research.json` — gli agenti non li scrivono (solo
  `propose_update`), salvo le spunte dei passi di `plan.md`. Design:
  `docs/superpowers/specs/2026-10-13-research-sources-design.md`.
- **Parametri del modello** (`lib/core/model_params/`, Dart puro; UI in
  `features/settings/widgets/ai/model_params/`): cinque profili per uso (Chat ·
  Agente · Sfondo e team · Ricerca · Strumenti rapidi) in
  `ExtendedAppSettings.modelProfiles`. `ModelProfiles.defaults`
  (`model_profile.dart`) è l'**unica** tabella dei numeri: lo fissano
  `defaults_parity_test.dart` e la guardia `no_hardcoded_params_test.dart`
  (niente `temperature:`/`maxTokens:` numerici altrove). Ogni chiamata legge i
  suoi parametri **a ogni chiamata** (`ModelParamsSource`, mai dentro il
  client: uno slider non ricostruisce un runner); strumenti e mappa del codice
  si leggono alla costruzione del runner. Il corpo per motore viene da una
  tabella (`backend_caps.dart`, una riga per parametro × quattro dialetti)
  applicata **per tentativo** da `request_mapper.dart`; un 400 si legge prima
  di dare la colpa (`rejection.dart`: un overflow di contesto non è un
  parametro rifiutato). Motore nuovo = una colonna + il suo test; parametro
  nuovo = una riga. Mappa nel contesto e `code_map` sono **accesi** in
  Agente e Sfondo per scelta dell'utente (2026-10-20), contro la misura di
  F7 §15.9: i numeri stanno accanto agli interruttori. «Prova sul motore»
  (`param_probe.dart`) rilegge i parametri da `/slots` di Qwen. Controllo dal
  vivo, a GPU libera: `MODEL_PARAMS_LIVE=1 flutter test
  test/live/model_params_live_check_test.dart`. Design e «Esito» (cosa fa
  davvero ogni motore, DS4 ancora da verificare):
  `docs/superpowers/specs/2026-10-20-model-params-design.md`.
- **Motori cloud** (`lib/core/services/cloud/`, Dart puro): un progetto può
  rispondere con un servizio cloud e la chiave API del suo `.env`
  (Anthropic, OpenAI, Gemini, OpenRouter, Meta Muse). `CloudBridgeAdapter` sta sotto
  `OllamaService`: per Anthropic traduce `/v1/chat/completions` nella
  Messages API (cache automatica, ragionamento adattivo riassunto, ripiego
  lato server sui rifiuti); per gli altri quattro passa il corpo col Bearer
  sul percorso del servizio (`openai_cloud.dart`, togliendo le chiavi che il
  servizio rifiuta, `refusedKeys`) e legge la spesa dall'`usage`
  (OpenRouter: il `cost` che dice lui). Meta Muse (dal 2026-12-12) solo nei
  modelli Standard: i `-contributor` (sconto pagato coi contenuti, che
  addestrano Meta) il ponte non li manda mai (`refusesModel`); chiave in
  `META_MODEL_API_KEY`, non nel generico `MODEL_API_KEY` dei documenti. Listino in
  `cloud_prices.dart` (fonti e date nel codice; Gemini ha prezzi di lancio
  con scadenza), registro della spesa in `cloud_spend_ledger.dart`. La
  scelta sta in `~/.brainiac`, mai in `.brainiac/` (lì scrivono gli
  agenti). Il client lo sceglie
  `projectLlmClientProvider`: va al cloud solo il lavoro della persona,
  automazioni e MCP restano locali (`TaskOrigin`); un guasto passa al
  motore locale e avvisa, mai il contrario; al tetto mensile la chiamata non
  parte e la chat chiede (card del tetto; avviso all'80 % una volta al
  mese). Pannelli del progetto «Motore AI» (`project_engine_panel.dart`,
  «Ho capito» obbligatorio; la chiave si incolla anche lì e «Salva» la
  scrive nel `.env`, mai in un `.env` tracciato da git) e «Variabili
  d'ambiente» (`project_env_panel.dart`). Gli agenti leggono e scrivono i `.env`
  (scelta dell'utente, 2026-11-21), ma le cinque chiavi cloud arrivano al
  modello oscurate (`cloud_key_scrubber.dart`). Prova dal vivo, solo con
  l'ok della persona (spende credito): `CLOUD_LIVE=1
  CLOUD_LIVE_PROJECT=<progetto> [CLOUD_LIVE_SERVICE=openai|gemini|openrouter]
  flutter test test/live/cloud_engine_live_check_test.dart`. Design:
  `docs/superpowers/specs/2026-11-20-cloud-engine-keys-design.md`.
- **Immagini** (`lib/core/model_catalog/`, Dart puro; l'IO in `io/`):
  `image_catalog.dart` si controlla a mano con `dart run
  tool/model_catalog_check.dart` (usa la rete, mai nel gate); `fitOf` dice
  come un modello ci sta adesso e a motore fermo, e nessun dato della
  macchina esce. Gli scaricamenti passano da `ModelDownloads`
  (`features/settings/providers/model_downloads_provider.dart`): uno alla
  volta per tutta l'app, ognuno col controllo del disco (i byte che mancano
  più 2 GB di margine); nelle schede delle immagini solo su un clic che dice
  il peso. Ollama via `/api/pull`; i file solo da `huggingface.co` e
  `*.hf.co` a revisione fissa con SHA-256, niente gated né token, e il
  `.part` aspetta in `~/.brainiac/downloads` (fuori dal contenitore di
  ComfyUI) fino alla rinomina finale, che non attraversa i dischi; dopo uno
  scaricamento non si carica niente nella GPU. Chi legge un'immagine allegata
  lo dice una regola sola, `core/model_catalog/image_route.dart` (ignoto =
  solo testo): Impostazioni e chat la leggono uguale. Nel gruppo IMMAGINI
  resta «Leggere le immagini»: «Creare immagini» (le ricette di ComfyUI)
  vive ora nel mazzo del Motore delle immagini. Esclusi: Agente, coda
  e telefono (fase 4); il proiettore di Qwen e `qwenctl` (domanda 1) e la
  creazione di immagini dalla chat (domanda 3) aspettano l'utente; l'agente
  invece crea immagini e video con lo strumento `generate` (vedi **Una
  generazione per volta**). Design:
  `docs/superpowers/specs/2026-11-20-images-settings-design.md`.
- **Una generazione per volta** (dal 2026-12-21): la scheda video è di chi
  genera o del modello di testo, mai di tutti e due (insieme l'avevano
  riempita e il PC si era bloccato). `GpuLease` (`core/services/gpu_lease.dart`)
  dà il turno alle generazioni in fila e fa aspettare in `OllamaService` le
  chiamate ai motori sul loopback (il cloud passa). `GenerationHandover`
  (`features/settings/providers/generation_handover.dart`): se la ricetta non
  ci sta accanto, la risposta in corso finisce, il motore si spegne (Qwen e
  DS4 con i loro script, i modelli di Ollama con la sua API, unica via su
  macOS e Windows), e alla fine torna lo stesso; quello in pausa sta nelle
  prefs `gpu_paused_text_v1`, così lo riaccende anche un'app chiusa a metà.
  Memoria della scheda non leggibile = si mette sempre in pausa.
  `ComfyQueueWatcher` (`comfy_queue_watch.dart`, tenuto vivo dalla dashboard)
  fa lo stesso per i lavori lanciati dalla pagina di ComfyUI: guarda `/queue`
  ogni secondo, solo con ComfyUI come motore. Strumento `generate`
  (`ai_assistant/services/generation_tool.dart` →
  `settings/providers/generation_desk.dart`): chat, coda e thread, solo con
  ComfyUI; più prompt separati da `---` sono una pausa sola; ricetta e misure
  le sceglie `core/image_engine/generation_plan.dart` per la scheda che c'è;
  i file vanno nel progetto, mai sopra uno esistente. Design:
  `docs/superpowers/specs/2026-12-21-generation-priority-design.md`.
- **Heretic** (dal 2026-12-05, `lib/core/heretic/` Dart puro, controller
  `features/settings/providers/heretic_controller.dart`, card nel gruppo
  «OFFICINA DEI MODELLI» della scheda Motore): toglie i rifiuti a un modello
  safetensors senza addestrarlo. Archiviato dall'autore il 2026-11-28 e
  AGPL-3.0: mai il suo codice nell'app, solo `heretic-llm==2.1.0` in
  `~/ai/heretic/.venv` lanciato come programma, stdin chiuso. Copia
  d'archivio nei file del progetto (`heretic-archivio/`). Con
  `checkpoint_action = "continue"` Heretic prende le impostazioni dal
  journal Optuna, non dal file: la prova da salvare si sceglie aggiungendo
  al journal l'attributo `settings` con `trial_index` (`hereticSettingsOp`),
  poi lo si rimette a null. Dal vivo: `HERETIC_LIVE=1 flutter test
  test/live/heretic_live_check_test.dart`. Design:
  `docs/superpowers/specs/2026-12-05-heretic-design.md`.
- **Motore delle immagini** (`lib/core/image_engine/`, Dart puro; l'IO in
  `io/`): ComfyUI nella scheda Motore, sotto il mazzo dei motori AI. La card
  grande e le tre piccole (Funzioni · Modelli · Consigliati) stanno in
  `features/settings/widgets/ai/image_engine/`, le loro pagine e il log in
  `features/settings/screens/pages/`
  (`image_{functions,models,suggestions}_page.dart`, `comfy_log_page.dart`).
  In `features/settings/providers/`: sonda, porta di Docker, workflow e
  nodi in `image_engine_providers.dart`; Avvia · Ferma · Riavvia · Libera la
  VRAM · riparazione in `image_engine_controller.dart` (un'azione alla
  volta, anche per le note della GPU); «Prova» in
  `image_trial_controller.dart`; i consigliati in
  `image_suggestions_provider.dart`. Con «Nessuno» la app non chiama ComfyUI
  e non legge la sua cartella. ComfyUI solo sul loopback
  (`ComfyUiClient.refusalFor`, mai un rimando). Docker solo da
  `/usr/bin/docker` o `/usr/local/bin/docker`, argv fissi, mai una shell, e
  solo per il container con le etichette compose di `~/ai/compose/comfy.yml`
  (servizio `comfyui`): un altro `comfyui` la app non lo comanda. Ogni avvio
  del container esegue l'entrypoint di ComfyUI (`git pull` + `pip
  install`): «Avvia» e «Riavvia» durano minuti e usano la rete. Scaricamenti
  solo da `ModelDownloads`, fissati al clic (revisione di 40 hex e SHA-256
  da `paths-info`), mai gated. Hugging Face anonimo (`User-Agent:
  BrainiacPlus`, rimandi solo sullo stesso host); Hugging Bay solo la
  ricerca, `GET /api/v1/search`, mai il suo mirror né `/api/fit`; nessun dato
  della macchina esce. La cache sta in `~/.brainiac/image_engine/`: i
  workflow di ComfyUI per versione, e in `suggestions.json` quello che
  dicono Hugging Face e Hugging Bay (al più 40 richieste a giro, rifatte
  dopo 24 ore o con «Aggiorna»). Una prova alla volta, dentro
  l'`InferenceGate`: aspetta la chat, la chat non aspetta mai lei; alla fine
  libera la VRAM, e la VRAM misurata va in `image_recipe_vram_v1`.
  ComfyUI-GGUF che non si carica (manca il pacchetto `gguf`): la card lo
  ripara con un `pip` fisso nel container (utente 1000), che si perde se il
  container viene ricreato. Dal vivo, a GPU libera: `IMAGE_ENGINE_LIVE=1
  flutter test test/live/image_engine_live_check_test.dart`. Design:
  `docs/superpowers/specs/2026-11-23-image-engine-deck-design.md`.
- **Kit del progetto**: l'identità vive in `.brainiac/identity.json` +
  `.brainiac/identity/logo.{png,svg}` (convivono), scritta solo dal pannello
  Identità: l'agente la **propone** (`propose_update field=identity`). Modello e
  store sono Dart puro (`ai_assistant/services/project_identity_{model,store}.dart`;
  `project_identity_service.dart` è la faccia con `dart:ui`), così
  `projectAssistantContext` e il server MCP compongono lo stesso blocco
  `PROJECT IDENTITY` (il `.mcpb` si ricostruisce con `tool/mcpb/build.sh`).
  **Applica** (`widgets/project/kit_apply_flow.dart` +
  `dashboard/providers/brand_apply_provider.dart`: piano → revisione per riga →
  scrittura → registro `applied`) usa un generatore per stack in
  `lib/core/services/brand_apply/`: uno stack nuovo = un `BrandGenerator` in
  `allBrandGenerators` + una voce in `identityFieldsByGenerator` /
  `identityTokenFiles`. Scrive solo file con l'intestazione
  `GENERATED by BrainiacPlus Kit` o la regione marker del README, mai codice
  dell'utente (quello è un brief per l'agente). Pannelli su
  `widgets/project/panel_chrome.dart` (bozza non salvata → «Scartare le
  modifiche?»), card nel rail `dashboard/widgets/project_kit_card.dart`. Prova
  dal vivo: `KIT_LIVE=1 flutter test test/live/kit_live_check_test.dart`.
  Design: `docs/superpowers/specs/2026-10-18-project-kit-design.md`.
- **Grafi** (`lib/core/graph/`, Dart puro): `source_graph` (file e import
  Dart di ogni progetto, letti in app in un isolate: il grafo del codice non
  dipende da graphify), `code_graph_view` (livelli Cartelle · File, librerie,
  simboli di graphify a richiesta), `graph_topology` + `local_graph` (il
  Vicinato), `graph_query` (lingua di query di filtri, gruppi e ricerca),
  `graph_view_settings` (memoria nelle prefs, codice in
  `.brainiac/graph.json`); `force_layout.dart` (d3-force con Barnes-Hut,
  seed deterministico; `dart run tool/graph_layout_bench.dart`) guidato da
  `layout_runner.dart` (isolate sopra 500 nodi, inline sotto 400). Il
  disegno è `lib/core/widgets/graph/` (`GraphCanvas`, `KeyedGraphCanvas`
  per chiave, pannello Filtri · Gruppi · Display · Forze); le schermate sono
  `CodeGraphScreen` (`features/dashboard/screens/`, ⤢ dalla mappa del
  codice) e il grafo della conoscenza (`features/ai_assistant/knowledge/`).
  Misure: `tool/graph_canvas_bench.dart` in `--profile` (`MODE=lod` per il
  codice) e `dart run tool/graph_lod_stats.dart`. Design:
  `docs/superpowers/specs/2026-10-11-graph-f3-obsidian-design.md`.
- **Pagine della macchina** (Processore · Memoria · Scheda grafica · Disco,
  `features/dashboard/screens/*_detail_screen.dart`): sonde in sola lettura e
  istantanee in `features/dashboard/machine/` (Dart puro, `MachinePart` è
  l'asse: una funzione nuova è uno switch in più, non una quinta copia),
  widget in `widgets/machine/`. L'esperto di sicurezza per parte è
  `ModelUse.machineExpert` (Strumenti rapidi) e passa dall'`InferenceGate`;
  «Fai indagare un agente» va alla coda in plan mode. Senza root: VRAM solo
  dei processi dell'utente, niente SMART. Design:
  `docs/superpowers/specs/2026-10-22-machine-pages-design.md`.
- **Plancia a widget** (`features/dashboard/board/`): modello e
  impaccamento puri (`board_layout.dart`, `board_packing.dart`: una sola
  disposizione pensata per 4 corsie, sotto le 4 l'ultimo widget della riga
  riempie il buco), `BoardController` (prefs `dashboard_board_v2`, migra da
  `dashboard_sections_v1` senza cancellarla), registro dei tipi
  (`tile_registry.dart`: un widget nuovo = un `TileType` + il suo posto in
  `kDesignedBoard`, che arriva da solo anche sulle plance già salvate grazie
  a `known`), griglia e modifica (`board_grid.dart`, `board_edit.dart`,
  Ctrl+Shift+P), widget in `board/tiles/`. Dati delle schede pigri, in cache e
  in coda uno per volta (`projectSizeProvider` con `du`,
  `projectGitFactsProvider` con un `git status`): «Rileggi» li ripulisce, la
  ripresa rilegge solo l'elenco. PNG su richiesta:
  `DASHBOARD_PNG=<cartella> flutter test test/features/dashboard/dashboard_png_test.dart`.
  Design: `docs/superpowers/specs/2026-10-26-dashboard-board-design.md`.
- **Automazioni** (`features/automation/`, accese da `kAutomationsEnabled`
  in `lib/core/config/feature_flags.dart`): pagina
  `screens/automation_main_screen.dart` (lista, editor, storico, modelli).
  Le parole e il glifo di ogni stato vengono da una regola sola,
  `services/automation_run_state.dart` + `widgets/automation_ink.dart`:
  riga, editor e toast non ne tengono copie. Cosa lascia partire le
  pianificate lo dice `services/automation_gate.dart` (`AutomationGate`:
  area accesa × autonomia × `automationEnabled`; lo spiega il banner
  `widgets/automation_gate_banner.dart`); `controllers/automation_scheduler.dart`
  collega i cron a `core/services/task_scheduler_service.dart` (tenuto vivo da
  `dashboard_screen.dart`); la «prossima volta» la calcola
  `services/cron_schedule.dart`. «Quando» lo legge
  `services/schedule_parser.dart`, severo nel campo «Altro…» e indulgente
  sulla frase intera della chat (ActionAgent). Su Linux a Orca non
  arrivano regioni vive né nomi dei dialoghi: solo etichette e annunci
  espliciti (`automationLiveRegionsSpoken` in
  `widgets/automation_feedback.dart`). Le guardie dell'area (colori, glifi,
  chiavi `auto.`, import, nomi per Orca) stanno in
  `test/features/automation/automation_guards_test.dart`; PNG su richiesta:
  `AUTOMATIONS_PNG=<cartella> flutter test test/features/automation/png/`.
  Design: `docs/superpowers/specs/2026-11-03-automations-redesign-design.md`.
- **Browser** (`lib/core/browser/` Dart puro, strumento in
  `features/ai_assistant/services/browser_tool.dart`): l'agente guida un
  Chrome vero oppure, dal 2026-12-04 (scelta dell'utente), **la finestra di
  BrainiacPlus**: una finestra WebKitGTK a parte del plugin
  `desktop_webview_window` (`lib/core/webview/`, motore `webview` in
  `webview_browser.dart`, senza MCP), guidata da uno script messo in ogni
  documento prima di quelli della pagina (`agent_page_runtime.dart`: prende
  le funzioni del DOM all'inizio, si appende a `window` non sostituibile); da
  sola naviga solo su http/https; i cookie in `cookies.sqlite`
  della cartella dei dati dell'app (coperto da `/dev/null` dentro `run`),
  localStorage e
  IndexedDB nella cartella dei dati dell'app (tmpfs dentro `run`), cache in
  `~/.cache/<id dell'app>` (idem). Su Linux è la prima riga della card e gli
  Artefatti HTML hanno «Apri nella finestra»; il globo nella testata della
  chat (`chat_browser_button.dart`) la apre, e ogni finestra web nuova si
  mette a metà schermo accanto all'app (runner `tileWithBrowser`, solo un
  `GtkWindow*` di questo processo; su Wayland solo le misure; spec
  `2026-12-05-browser-beside-chat-design.md`). Dal menu del globo «Importa
  gli accessi da Chrome» copia nella finestra i cookie dei siti scelti dalla
  persona (`chrome_logins.dart` legge il database dei cookie di Chrome in una
  copia privata; i valori cifrati `v10`/`v11` li decifra il runner,
  `browser_logins.cc`, con la chiave del portachiavi GNOME via libsecret:
  il valore non passa mai da Dart; KWallet no; spec
  `2026-12-06-chrome-logins-design.md`); compilare chiede
  `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`, `libsecret-1-dev` e
  `libgcrypt20-dev`. Design:
  `docs/superpowers/specs/2026-12-04-app-webview-design.md`. La card «Dove lavoro?»
  (`browser_choice_card.dart`, tessere per tipo con colore e avatar: i
  gruppi di `InteractionQuestion` disegnati da `interaction_option_grid.dart`)
  sceglie fra la finestra, il Chrome di tutti i giorni (un profilo letto da
  `Local State`, solo nome/email, immagine dell'account e colore) e il Chrome di
  BrainiacPlus (`~/.brainiac/browser/<profilo>`, porta di debug scelta da
  Chrome in `DevToolsActivePort`); la scelta sta in `~/.brainiac/browser.json`,
  mai nel progetto. Nessun sito bloccato e, per scelta dell'utente, il
  browser sarà permesso anche in background. Solo nella chat; motore a
  scelta in Impostazioni (`widgets/ai/browser_section.dart`):
  `@playwright/mcp` o Chrome DevTools MCP, entrambi via CDP. Azioni
  `open|read|back|tabs` (`kBrowserReadActions`) e `click|type`
  (`kBrowserWriteActions`, `browser_interaction.dart`: puntatore visibile,
  conferma in card per i controlli e per un Invio che invia, mai nei campi
  segreti); una run di soli `click`/`type` ha cambiato qualcosa
  (`isChangingCall`). La pagina si legge compatta (`compact_page.dart`)
  in un isolate col tetto di 10 s (`browser_job.dart`). Il Chrome di tutti
  i giorni (F1.5, `everyday_chrome.dart`, `kEverydayChromeReady`): la
  persona accende il debug remoto da `chrome://inspect/#remote-debugging`
  (Chrome ≥ 144), Chrome scrive porta e WebSocket in `DevToolsActivePort`
  della sua cartella e chiede il permesso a ogni collegamento; i due motori
  ci vanno col WebSocket (`--cdp-endpoint`, `--wsEndpoint`), niente `/json/*`.
  Il profilo della card non restringe: è tutto il Chrome aperto. Provato nel
  cloud con un Chromium finto; il permesso di Chrome si prova sulla
  workstation. Dentro `run` le cartelle dei Chrome (`~/.config/google-chrome`,
  `~/.config/chromium`, `~/.brainiac/browser`) sono tmpfs: niente
  `DevToolsActivePort`, cookie né password salvate. PinchTab,
  profili paralleli e background hanno spec approvate (2026-11-22) e
  niente codice. Dal vivo: `BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`. Design:
  `docs/superpowers/specs/2026-11-18-browser-integrato-design.md`.
- **GitHub** (`lib/core/services/github/`): si delega a `gh`. Accanto al
  suo login c'è la GitHub App «BrainiacPlus» (device flow, solo il Client ID
  in `github_app.dart`, nessun secret): token in
  `~/.brainiac/github/app_token.json`, `runGhProcess` lo passa a `gh` come
  `GH_TOKEN`, anche al `git push` di SafeGit (il suo unico credential helper
  è `gh auth git-credential`) (spec `2026-11-24-github-app-design`). È un
  segreto pieno: `github` sta fra le cartelle dei token (tmpfs in `run`,
  rifiutata dagli strumenti dei file), il valore è fra quelli noti degli
  scrubber e le forme `ghu_`/`ghr_`/`gho_`/`ghp_`/`ghs_`/`github_pat_` si
  nascondono anche in Go. `GhClient` legge,
  `GhPublisher` scrive (`gh repo create`, `git push`, mai `--force`);
  l'agente della chat ha lo strumento `github` e il blocco GITHUB nel
  prompt. Pubblicare è `CapabilityClass.publication` (`publishesOutward`
  in `command_guard.dart`): presidiata chiede conferma, non presidiata si
  rifiuta. I commit dell'agente hanno autore
  `BrainiacPlus (<motore> · <modello>) <brainiacplus@local>` messo
  dall'ambiente di ogni `run`; il committer è l'utente. Scheda in
  «Connessioni»: `lib/features/connections/github_connection_card.dart`
  (stato di `gh auth`, mai il token). Design:
  `docs/superpowers/specs/2026-11-05-github-link-design.md`.
  I comandi `run` dell'agente girano senza le credenziali di `gh` e `git`
  (sandbox, scelta dell'utente del 2026-11-24): l'agente pubblica solo dallo
  strumento `github` o dalla card.
  **Ogni git che l'app lancia passa da SafeGit**
  (`lib/core/services/git/safe_git.dart`, `runSafeGit`/`SafeGit.plan`; la
  guardia `test/core/services/git/safe_git_guard_test.dart` rifiuta ogni
  altro `Process.run('git', …)`, runner o riga di shell in `lib/`): git di
  sistema, repository fissato (`GIT_DIR`, `GIT_WORK_TREE`), la
  configurazione letta **una volta** (un descrittore; un `config` che è un
  link è rifiutato) e copiata in una cartella comune privata
  (`~/.brainiac/safe_git/`, in sola lettura dentro `run`: `config` copiato,
  il resto link alla vera, come `git-new-workdir`; `GIT_COMMON_DIR` lì), così
  git legge esattamente ciò che SafeGit ha elencato anche se un `run` riscrive
  il `.git/config` intanto; quello che git riscrive lì (`config`,
  `packed-refs`, `shallow`, l'`HEAD` del worktree principale) torna nel
  repository con un `.lock` a fine chiamata, attraverso il descrittore della
  cartella comune tenuto dall'inizio della chiamata (`openat`/`renameat`):
  se intanto `.git` è stato spostato o sostituito da un link, non si scrive
  niente e la chiamata fallisce. Il verbo `worktree` passa solo per le copie
  dei thread (`add -b thread/…`, `remove`, `prune`, `list --porcelain`, con la
  cartella dentro `~/BrainiacPlus/thread`, nessun link sulla via; dopo `add` il
  file `.git` della copia si ripunta sulla cartella git vera). Ogni chiave che avvia un
  programma è ricoperta dalla riga di comando (anche `gpg.*program` e
  `merge.verifySignatures`), niente config globale né di
  sistema (identità e poche chiavi passate una a una), `include`/`includeIf`
  e un `commondir` piantato rifiutati, `extensions.worktreeConfig`
  rifiutato (`config.worktree` non si copia), `add`/`stash` rifiutati coi
  sottomoduli, il push di un repository Git LFS rifiutato (dal terminale),
  un link nella cartella comune rifiutato (le sue voci salvo `hooks`, i
  figli di `objects/`, tutto `objects/info`, `refs` e `logs`: un `run` li
  pianta e il git dell'app li seguirebbe). I push e i fetch hanno solo https e ssh e un solo
  credential helper, il `gh` di sistema; `http.*`/`url.*` nel repository li
  rifiutano. Gli hook del progetto non girano mai dall'app (nemmeno il
  pre-push di Git LFS).
- **WhatsApp personale** (dal 2026-12-12, fase F0; `lib/core/whatsapp/`
  Dart puro, card in «Connessioni» `features/connections/whatsapp/`): un
  OpenWA tutto nostro, container `openwa-personale` di
  `~/ai/compose/whatsapp.yml` su `127.0.0.1:2790` (quello di un altro progetto,
  `openwa-api` su 2785, non si tocca mai). `OpenWaClient` solo
  `http://127.0.0.1:<porta>`, mai un rimando; `OpenWaContainerControl` come
  quello di ComfyUI. Chiavi admin · lettura · invio in `~/.brainiac/whatsapp`
  (cartella segreta come `gateway`: tmpfs in `run`, rifiutata ai file, valori
  fra quelli noti degli scrubber). Nessuna risposta automatica (scelta
  dell'utente del 2026-12-10): un messaggio parte solo se la persona lo chiede
  e conferma. Lo strumento `whatsapp` della chat (`whatsapp_tool.dart`:
  `chats`, `unread`, `read`, `send`, `draft`) c'è solo nella chat del PC, solo
  collegato e solo con un motore locale (`whatsappToolFor`); `send` passa
  dalla card `whatsapp:send` (`whatsappSendConfirmationVia`), solo a una
  persona già fra le chat, mai a un gruppo. Invii programmati, bozze e
  registro in `~/.brainiac/whatsapp` (`WhatsappOutbox`); gli invii all'ora li
  manda `whatsappSchedulerProvider` (tenuto vivo dalla dashboard). Pagina
  `whatsapp_page.dart`, aperta dalla card quando è collegato. La card
  `whatsapp:send` (`kWhatsappSendAction`) è l'unica approvazione che il
  telefono con `canRunAgent` può decidere (testo visibile, «Invia»/«Non
  inviare»); le altre restano sul computer. **n8n** (F5): container `n8n` di
  `~/ai/compose/n8n.yml` su `127.0.0.1:5678`, nella rete compose di
  OpenWA; client `lib/core/n8n/n8n_client.dart` (solo loopback, chiave in
  `~/.brainiac/n8n/api.key`, cartella segreta), sezione «Workflow n8n» in
  fondo alla pagina Automazioni (`features/connections/n8n/n8n_section.dart`:
  elenco, acceso/spento col clic, ultima esecuzione); l'agente lo usa col MCP
  di istanza di n8n, importato a mano con «Incolla configurazione». Design: `docs/superpowers/specs/2026-12-10-whatsapp-personale-design.md`.
- **Strumenti SEO** (dal 2026-12-14, `lib/core/seo/` Dart puro, IO in
  `io/seo_machine.dart`; sezione «SEO» di Connessioni,
  `features/connections/seo/`): sette strumenti a versione fissata, fonti
  e licenze nella spec. Sul computer lychee 0.24.2 (binario ufficiale con
  SHA-256 in `~/.brainiac/seo/bin`), Unlighthouse 0.20.0 (via `npx`),
  Crawl4AI 0.9.6 (venv in `~/ai/crawl4ai`, frase d'attribuzione sulla
  card); la chat del PC li usa con lo strumento `seo` (`links`, `speed`,
  `page`, solo letture, uno alla volta, offerto solo se uno è installato).
  In Docker SerpBear, SEOnaut, Umami, Plausible CE: l'app scrive
  `~/ai/compose/seo/<id>/compose.yml` (intestazione `GENERATED by
  BrainiacPlus`, senza non lo tocca) e `.env` 0600 coi segreti generati,
  porte solo `127.0.0.1` (3010 · 9010 · 3011 · 8010), progetto compose
  `brainiac-seo-<id>`; «Apri» li mostra nell'app (`SeoWebScreen`, solo il
  loro indirizzo). Nessuno script di statistiche va nel sito della persona
  senza che lo chieda. Design:
  `docs/superpowers/specs/2026-12-14-seo-tools-design.md`.
- **Servizi locali** (dal 2026-12-15, `lib/core/local_services/` Dart puro,
  sezione «Servizi locali» di Connessioni,
  `features/connections/local_services/`): un catalogo solo
  (`kLocalServices`) di tutto ciò che l'app usa sul loopback; una pagina con
  pagina web si apre **dentro l'app** in `LocalWebScreen` (vista comune
  `core/webview/embedded_web_view.dart`, regola `loopbackPageAllows`: http,
  host di loopback, porta esatta; «Apri nel browser» nella barra). I servizi
  restano container, unità e script: mai processi figli dell'app.
  Un'integrazione nuova sul loopback = una riga in `kLocalServices`. Design:
  `docs/superpowers/specs/2026-12-15-local-services-hub-design.md`.
- **Google** (dal 2026-12-20, `lib/core/google/google_workspace.dart` Dart
  puro, card in «Connessioni» `features/connections/google/google_card.dart`):
  la suite (Gmail, Calendar, Drive, Docs, Sheets, Slides, Forms, Tasks,
  Contatti; Chat e Apps Script a scelta, spenti di serie) per la persona e per
  l'agente come server MCP `google` = `workspace-mcp==2.10.2` (MIT, via
  `uvx`, stdio, `--single-user`, a richiesta, non fidato di serie). Nessun
  client Google nell'app e nessun client OAuth nostro: la persona crea un «ID
  client OAuth» di tipo *Applicazione desktop* nel suo progetto Google Cloud.
  Tutto in `~/.brainiac/google` (cartella segreta come `whatsapp`):
  `client_secret.json` (letto da `GOOGLE_CLIENT_SECRET_PATH`, mai nelle
  impostazioni né in argv), `account`, `credentials/` (i token del server). Il
  callback OAuth è fissato a `http://127.0.0.1:9467/oauth2callback`
  (`WORKSPACE_MCP_HOST`/`BASE_URI`/`PORT`): i valori di serie di workspace-mcp
  sono `0.0.0.0:8000`, aperti alla rete e sulla porta di DS4. «Accedi con
  Google» chiama `start_google_auth`. Design:
  `docs/superpowers/specs/2026-12-20-google-workspace-design.md`.
- **Variabili su GitHub** (sezione GITHUB di «Variabili d'ambiente»):
  manda le variabili scelte del `.env` ai segreti o alle variabili delle
  Actions, al repository o a un ambiente, o il file intero in un segreto
  (`ENV_FILE_B64`, righe come sono scritte, base64). `GhSecrets`
  (`lib/core/services/github/gh_secrets.dart`): il valore va a `gh` **solo
  su stdin**, mai negli argomenti; stati e conferma in `github_env_plan.dart`.
  I segreti non si rileggono: «da aggiornare» viene dalle impronte salate di
  `~/.brainiac/github_env_sync.json` (mai il valore; una `run` che lo nomina
  è rifiutata). Pubblica solo un clic della persona sul riepilogo. Sotto,
  la **copia cifrata** `.env.age` (`lib/core/services/env_vault/`, `age` da
  apt): cifrata per la chiave della persona, una per persona, in
  `~/.brainiac/env_vault/brainiac-env-key.txt` (mai nel progetto, mai
  sostituita dall'app; la «password» è quella riga, generata, non scelta);
  si aggiorna a ogni salvataggio solo se esiste già, mai sopra una copia di
  un'altra chiave senza conferma. Agli agenti la cartella è vietata e ogni
  `AGE-SECRET-KEY-1…` è nascosto al modello, anche nel prompt della chat.
  Design: `docs/superpowers/specs/2026-11-23-env-github-design.md`.
- **Cronologia del progetto** (`lib/core/git_history/` Dart puro, UI in
  `features/dashboard/history/`): card GIT compatta e `ProjectHistoryScreen`
  (⤢), log coi rami, diff affiancato/unico, rami e riserve (`riserva/*`,
  `prova/*`). «Prova questa versione» scrive lo stato in
  `.git/brainiac/time_travel.json` e finché c'è nessun agente scrive nel
  progetto (`time_travel_guard.dart`, dentro `AgentToolExecutor`); gli
  stash dell'app hanno messaggio `brainiac:` e si toccano solo per sha.
  «Sincronizza» non c'è più: salva, pubblica (conferma come lo strumento
  GitHub) e aggiorna solo fast-forward. AI in sola lettura
  (`ModelUse.historyExplainer`). PNG: `HISTORY_PNG=<cartella> flutter test
  test/features/dashboard/history/history_png_test.dart`. Design:
  `docs/superpowers/specs/2026-11-10-project-history-design.md`.
- **Workspace V.3D** (`lib/features/workspace3d/`, flag `kWorkspace3dEnabled`,
  riga «Workspace V.3D» nel menu): plancia alternativa, una stanza 3D col
  Core al centro. La stanza è **dati**: `scene/` Dart puro (componenti
  sealed, strati base → agente → persona, `resolve`, un validatore unico,
  codec con `schemaVersion`), `data/workspace_store.dart` unico scrittore di
  `~/.brainiac/workspace3d/` (temp + rename, file rovinati in `*.bad-<ms>`,
  schema più nuovo o symlink = sola lettura); `ExecutionPolicy` vieta ogni
  scrittura in `.brainiac/workspace3d`. Disegno R1 su Canvas
  (`render/`: camera e proiezione proprie, `drawVertices`, oggetti divisi
  sotto/sopra il Core per profondità, niente z-buffer → il validatore vieta
  le compenetrazioni). Modifica a mano: `scene/editing.dart` (griglia,
  posto libero, compattazione), `render/picking.dart` (raggio), barra e
  pannelli in `widgets/`; ogni modifica passa da
  `WorkspaceSceneController`. Modelli `.glb`: lettore in Dart puro
  `assets/glb_reader.dart` (confine di sicurezza: file dell'utente non
  fidati), libreria `~/.brainiac/workspace3d/assets/<sha256>.glb`.
  **Ufficio** (`office/`, componente `Workstation`): i sottoagenti siedono
  in stanza col corpo scelto dalla persona (`BodySpec`, solo op della
  persona: l'agente non tocca mai una postazione); la presenza è
  **derivata** dalla coda (`derivePresence`, mai salvata, al massimo un
  `working`). La Scheda affida un compito con `AgentRef`
  (`ai_assistant/models/agent_ref.dart`): `TeamOrchestrator` rilegge
  l'agente a ogni avvio, ripresa e segmento dell'autopilota e **fallisce
  chiuso** (`AgentUnavailable`, `AgentWidened` se il mandato si è
  allargato rispetto a `BackgroundTask.agentMandate`), mai col perimetro
  intero. Guardia import: `test/features/workspace3d/office_guards_test.dart`.
  Rinomina: `agentRenamesProvider` (area AI, solo memoria) → la stanza
  offre «Sposta la postazione» (op della persona). Valori vivi sui mobili:
  `live/live_readings.dart` (a secchi del 5 %, si ridisegna solo al cambio
  di livello). Voce: `office/office_voice.dart` legge e apre soltanto;
  la dettatura riempie i campi della Scheda, inviare resta un clic.
  Creazioni della persona: «Il mio catalogo» è `catalog.json` dello store
  (schema suo, voci scartate → copia `.bad-<ms>` prima di riscriverlo);
  parole dello stato della stanza in `guide/room_guide.dart` (una tabella).
  Design: `docs/superpowers/specs/2026-11-12-workspace-office-design.md`.
  **Aspetto** (dal 2026-12-08, `render/room_look.dart` Dart puro, menu con
  la tavolozza in testata): quattro temi (`kRoomLooks`: Plancia = la
  stanza di prima, uguale al byte; Neon cosmico, Notte, Studio) con cielo
  (`room_backdrop.dart`), luce, foschia e ombre di contatto; la scelta sta
  nelle preferenze (`workspace3d_look_v1`), non nel file della stanza. Il
  lettore `.glb` legge `alphaMode`, luce propria, «unlit» e `COLOR_0`.
  **Stanze** (dal 2026-12-08, `data/rooms_index.dart`,
  `providers/rooms_provider.dart`, menu con la casa in testata): la persona
  ne ha più d'una, al massimo 24; l'elenco è `rooms.json`, la principale
  (`main`) tiene i file di prima e le altre stanno in `rooms/<id>/`
  (`WorkspaceStore.forRoom`), con modelli, sfondi e «Il mio catalogo» in
  comune. Ognuna ha il suo aspetto (quello di prima in
  `workspace3d_look_v1` vale solo per la principale mai toccata) e il suo
  sfondo, un'immagine PNG, JPEG o WebP in `backgrounds/<sha256>.<est>`.
  «Stanza di un progetto…» le dà il nome del progetto e apre l'anteprima
  di «Disponi l'ufficio». Togliere una stanza la toglie dall'elenco: i
  file restano. **Avatar** (`BodySpec.avatar`, «Avatar 3D…» nella barra
  della postazione): un `.glb` della libreria al posto del corpo, in piedi
  dietro la scrivania (`avatarTris`, che raddrizza un modello esportato
  con z in alto); un modello senza colori suoi prende il colore del corpo.
  **Modelli** (dal 2026-12-08 sera): il lettore porta fuori coordinate e
  immagini della texture del colore base (`readGlbRaw`), lo store le
  decodifica con `dart:ui` (`assets/texture_decode.dart`, dato allo store
  dal provider: lo store resta Dart puro) e `finishModel`
  (`assets/model_finish.dart`) stende il colore sui vertici; un file fino
  a 300 000 triangoli si legge e si semplifica da solo ai 20 000 che la
  stanza disegna (fusione dei vertici vicini). **Tutte le stanze**
  (`widgets/rooms_overview.dart`, voce in cima ai comandi del menu con la
  casa): una card per stanza disegnata coi pittori veri (`RoomMiniView`),
  un clic ci entra, Esc chiude; le stanze non aperte si leggono soltanto
  (`roomPreviewProvider`).
  **Pannelli alle pareti** (dal 2026-12-09, `scene/wall_panels.dart` Dart
  puro, `widgets/wall_panels_layer.dart`): un `WallPanel` è un widget
  della plancia (`tileRegistryProvider`, tutti salvo il Core) appeso a una
  parete; quale lo dice la rotazione (`wallOfRot`), `hugWall` lo tiene lì.
  Non ha un solido: lo strato dei pannelli lo stende come widget fra il
  guscio e gli oggetti (`quadTransform`), vivo e solo da guardare. Entra
  dalla scheda Forme del Catalogo; frecce = lungo la parete e su/giù,
  «Ruota» = parete accanto.
  **Strumento dell'agente** (dal 2026-12-09, M3; `agent/` Dart puro,
  `providers/room_agent_provider.dart`, `widgets/room_proposals.dart`):
  la chat ha lo strumento `workspace3d` (`ToolType.room`; azioni
  `describe` e `propose`). L'agente non scrive mai la stanza: una
  proposta è un file fermo in `proposals/<id>.json` della stanza (al più
  5 in attesa, 24 modifiche l'una, passate dallo stesso validatore con
  `fromAgent`), e solo la persona la accetta dal pulsante «Proposte» in
  testata. Accettata, diventa uno strato dell'agente sotto quello della
  persona, che si spegne o si toglie da «Contributi dell'agente».
  L'agente cambia solo gli oggetti dei suoi strati, mai quelli della
  persona né le postazioni. L'area AI non importa la stanza: vede solo
  `RoomDesk` (`ai_assistant/services/room_tool.dart`), che
  `roomDeskSyncProvider` (tenuto vivo dalla dashboard) riempie. Da
  provare dal vivo con Qwen.
  `flutter_scene` (R2) chiede Flutter ≥ 3.47.1 (c'è, dalla 3.50) e resta
  da decidere con l'utente: dipendenza nuova e flag del runner. PNG: `WORKSPACE3D_PNG=<cartella> flutter test
  test/features/workspace3d/workspace3d_png_test.dart`. Design:
  `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`.
- **Finestra** (`lib/core/window/`): su Linux la barra GTK è nascosta e la
  prima riga di ogni pagina è la barra del titolo (`app_title_bar.dart`,
  − □ ×, trascinamento; titolo e azioni su una o due righe in
  `title_with_actions.dart`); `window_corners.dart` arrotonda gli angoli,
  `window_chrome.dart` parla col runner (`brainiac/window_chrome`; guardia
  del runner in `test/linux/runner_window_chrome_test.dart`). La X
  passa dal dialogo «Chiudere BrainiacPlus?» che elenca il lavoro in corso
  (`lib/core/services/close_reminder.dart`,
  `lib/core/services/linux_window_lifecycle_service.dart`, solo Linux). Finestra minima 800×600 in
  `kMinWindowWidth/Height`, ripetuta in `linux/runner/my_application.cc`,
  `macos/Runner/MainFlutterWindow.swift` e `windows/runner/win32_window.cpp`
  (runner macOS e Windows mai provati su una macchina vera; li costruiscono
  i workflow `macos-build` e `windows-build`, che tengono lo zip); guardia
  `test/core/window/min_window_size_guard_test.dart`. Design:
  `docs/superpowers/specs/2026-11-06-app-title-bar-design.md`.
- **Centro di controllo** (dal 2026-12-02, `features/dashboard/control_center/`,
  solo Linux): la tray ha in cima «Centro di controllo», tre righe vive
  (macchina · agenti · motore) e poi «Mostra finestra» ed «Esci»; il clic
  centrale sull'icona lo apre subito (su GNOME il clic normale apre sempre
  il menu: è l'estensione a disegnarlo, lì non entra altro che testo). Il
  Centro è una finestra del runner senza cornice, sempre sopra, che si
  chiude quando perde il fuoco (`linux/runner/control_center.cc`), con un
  motore Flutter suo avviato con gli argomenti di un pannello staccato
  (`DetachablePanel.control`, quindi `lib/main.dart` non cambia) e nessun
  plugin. I due motori parlano su `brainiac/control_center`
  (`control_center_wire.dart`): l'app manda un `ControlPulse` al secondo
  solo a finestra aperta e le righe della tray ogni 5 s solo se cambiano
  (`control_center_host.dart`); il pannello (`control_center_panel.dart`)
  disegna soltanto e rimanda le azioni (`ControlAction`: ferma un compito,
  apri una pagina fra `controlCenterRoutes`, apri un progetto, esci). Su
  Wayland la finestra non si può ancorare all'icona. Prima di creare la
  vista il runner libera il contesto GL di GDK (su X11, senza, la finestra
  resta nera). Guardia del runner `test/linux/runner_control_center_test.dart`;
  PNG: `CONTROL_CENTER_PNG=<cartella> flutter test
  test/features/dashboard/control_center/control_center_png_test.dart`.
  **Estensione GNOME** (dal 2026-12-03, `linux/gnome-extension/brainiacplus@cm999club.com`,
  GNOME 46-50; si installa con `tool/install_gnome_extension.sh`, su Wayland
  compare al rientro in sessione): un'icona nostra nella barra che al clic
  sinistro apre il Centro sotto l'icona, disegnato dalla shell con
  l'aspetto del pannello dell'app (scelta dell'utente del 2026-12-04, che
  ha scartato lo stile RamBroom): notte con le stelle, tre quadranti ad
  anello con la traccia, riga del disco, card di vetro, pulsanti;
  anelli, tracce e sfondo sono dipinti con Cairo. L'estensione
  disegna soltanto: parole, toni e pulsanti arrivano già decisi da
  `control_center_status.dart` (`controlStatusOf`, versione
  `kControlStatusVersion`; le due fixture in `linux/gnome-extension/fixtures/`
  sono il contratto). Passa tutto dal bus di sessione, sulle azioni del
  GtkApplication (`linux/runner/shell_panel.cc`): `panel-status` (lo stato
  come JSON nello stato dell'azione), `panel-action`, `panel-show`.
  L'estensione tiene il nome `com.cm999club.brainiac_plus.Panel`: finché
  c'è, l'app manda lo stato ogni 2 s solo se cambia e, dal primo stato, la
  sua icona della tray si nasconde (una sola icona); tolta l'estensione la
  tray torna. Senza app sul bus, o con uno stato di un'altra versione,
  l'estensione non mostra niente. Guardia dei nomi
  `test/linux/runner_shell_panel_test.dart`; prova senza app:
  `gjs -m linux/gnome-extension/dev/fake_app.js <fixture>`. Provata su
  GNOME Shell 46 senza schermo; sulla 50 del PC va provata a mano.
  Dal 2026-12-07 la installa anche l'app: Impostazioni → Sistema →
  «ESTENSIONI» (`features/settings/widgets/system/desktop_extensions_section.dart`,
  servizio `lib/core/services/desktop/gnome_extension.dart`): il bundle la
  porta in `data/gnome-extension/<uuid>` (`linux/CMakeLists.txt`), l'app
  copia i file di `kGnomeExtensionFiles` solo nella cartella della
  persona (mai da root, mai attraverso un link), la accende con
  `gnome-extensions` o scrivendo la lista di gsettings, e toglie solo quei
  file. «Da aggiornare» è un confronto dei byte col bundle. Un'estensione
  nuova è una card in più in quella sezione.
  **Core sullo schermo e mani** (dal 2026-12-16, `features/companion/`,
  interruttori `coreOnScreen` e `computerControl` nella card, spenti di
  serie): l'estensione disegna il Core fuori dalla finestra (`core.js`,
  sfera che reagisce alla voce, fumetto, menu col destro, Super+Esc ferma
  tutto) da un fotogramma dell'app (`companion_frame.dart`, azione
  `core-state` del runner); le mani sono in `hands.js` (D-Bus
  `com.cm999club.BrainiacPlus.Hands.Do`, risponde solo al proprietario del
  nome dell'app; canale `brainiac/hands`). Lo strumento `computer` della
  chat (`computer_tool.dart`: look/focus/open/click/type/key/scroll/shell)
  gira **senza sandbox né conferma per scelta dell'utente del
  2026-12-14**; legge le app con l'aiuto AT-SPI `linux/hands/brainiac_atspi.py`
  (bundle `data/hands/`). Solo nella chat del PC, mai in coda, thread o
  telefono. Parlato al Core (clic «Parla») con «Controllo del PC» acceso,
  prima passa dai **comandi istantanei** (`companion/hands/instant_commands.dart`,
  Dart puro: «scorri giù», «scheda successiva», «premi ctrl più s», «apri
  Firefox», senza modello; i tasti del browser solo con un browser davanti;
  idea dal `instant.py` di Freefall, MIT). Freefall stesso è un modello
  pronto della pagina MCP (`uvx` dal commit di v0.3.0: il `freefall` di
  PyPI è un altro progetto), Ollama vision e decisioni offline di serie.
  Non ancora provato sul GNOME vero. Design:
  `docs/superpowers/specs/2026-12-16-core-companion-design.md`.
- **Gateway** (`gateway/`, Go ≥ 1.27, sempre `GOTOOLCHAIN=local`): un binario
  solo, `brainiac-gateway` (`cmd/`), processo figlio dell'app, installato in
  `libexec/` del bundle da `linux/CMakeLists.txt` (butta `GO_EXECUTABLE` dalla
  cache e legge `go env GOVERSION`: Go assente o < 1.27 = in release la build
  si ferma, in debug e profile avvisa e l'app gira senza gateway; un `go build`
  fallito stampa una riga `error:`). Ascolta solo `127.0.0.1:9466`
  (`internal/edge`): `/health` e `/mcp`, MCP Streamable HTTP con l'SDK
  ufficiale (`internal/mcpfront`); `Host` solo `127.0.0.1:<porta>` (`localhost`
  = 421), Origin anomali rifiutati da `internal/edge` (`Guard`), protezione
  DNS-rebinding dell'SDK accesa; porta occupata = uscita 4, protocollo
  diverso = 3. Col cuore Dart parla JSON-RPC 2.0 su stdin/stdout, un oggetto
  per riga, 16 MiB al massimo (`internal/core` ↔
  `lib/core/gateway/gateway_rpc_channel.dart`); le fixture
  `gateway/contract/*.json` sono il contratto e le leggono i test Go e Dart.
  Strumenti e risorse restano del cuore (`GatewayMcpBackend` sul
  `BrainiacMcpServer` in processo, `gateway_core_router.dart`): il gateway li
  copia una volta all'avvio. **Guida dell'app aperta** (dal 2026-12-09):
  solo nel gateway, dove il server ha un `AppControl`
  (`ai_assistant/mcp/app_control.dart`, Dart puro; host Flutter
  `features/connections/gateway/app_control_host.dart`), ci sono anche
  `app_state`, `app_screenshot`, `app_open_page` (ogni rotta: una nuova va
  in `kAppControlRoutes` o fra le escluse, lo vuole un test),
  `app_open_project`, `app_back`, `app_actions`/`app_run_action` (i comandi della voce,
  `voiceActionRegistryProvider`) e `chat_send`/`chat_stop`; il wrapper stdio
  non li ha. Un comando `needsClick` e un `chat_send` in Piano o Agente
  aspettano il clic della persona (`askByClick`, no dopo 2 minuti); scelta
  di Dart nel gateway invece di un server Rust: spec
  `2026-12-09-app-control-mcp-design.md`. Ciclo di vita in
  `lib/core/gateway/gateway_process.dart`: acceso solo dopo `hello`, riavvii
  dopo 1·2·4·8·16 s, al sesto crash in 10 minuti si arrende; stdin chiuso o
  `shutdown` = esce entro 1 s (l'app aspetta 7 s); stderr in
  `~/.brainiac/logs/gateway.log`. Parte quando il registro ha almeno un client
  (`gatewaySyncProvider`, tenuto vivo dalla dashboard).
  **Client** (card «Client collegati» in Connessioni,
  `features/connections/gateway/`): token `bpgw_` + 32 byte, l'app salva solo
  lo SHA-256 (`ExtendedAppSettings.gatewayClients`, al gateway con
  `clients.set`); le uniche copie in chiaro sono i file in
  `~/.brainiac/gateway/` (`claude-desktop.token`, `claude-code.token`; cartella 0700,
  file 0600, scritti da `writeGatewayTokenFile`: temporaneo esclusivo, rename).
  Gli strumenti dei file rifiutano le cartelle segrete (`gateway`, `social`,
  `github`, `env_vault`, `device_link`, `google`) anche attraverso i link, con
  `appSecretRefusal` come ingresso (`isGatewaySecretPath` per gateway, social
  e github, `isEnvVaultPath` e
  `isDeviceLinkPath` ognuna col suo rifiuto; percorso fisico, col realpath delle
  cartelle: vale anche con un `~/.brainiac` spostato); non scrivono mai nel
  `~/.brainiac` fisico. I lettori del progetto e gli allegati (regole,
  descrizione, memoria, piano, skill, immagini della chat, `project_context` e
  `read_memory` del server MCP) rifiutano **qualunque** percorso fisico dentro
  `~/.brainiac` (`isOffLimitsToReaders` in `bookkeeping_io.dart`), e le
  scritture di servizio rifiutano lo stesso insieme. **Ogni testo che esce dal
  cuore** passa da uno dei due filtri di `outgoing_scrub.dart`, e `OllamaService`
  ne esegue uno ultimo su ogni messaggio prima dell'invio, ponte cloud compreso.
  `scrubSecretValues` nasconde solo i segreti veri (token del gateway, chiave
  age, forme note `sk-…`/`AIza…`/`ghp_…`/JWT/chiave privata PEM e, con un
  progetto, i valori del suo `.env` che sembrano una chiave): testo della persona,
  prompt di sistema, regole e contesto del progetto, contesto della run, nota di
  ripresa, coda. `scrubOutgoing` è quello più la regola delle
  righe `NOME=valore` e i valori del `.env` da 8 caratteri: risultati degli
  strumenti, allegati, risposte e risorse MCP (titoli delle chat compresi), ciò
  che una run registra o esporta, ricerca (la query di riserva compresa, col
  progetto), nlm, export Obsidian. Questo gira in un isolate che
  parte con `$HOME` di default: `exportVault` gli passa la home dell'app di chi
  chiama (`appHomeDir`, impostata per prima cosa), quindi le letture di file del
  progetto e dei token e il controllo dei percorsi vietati usano quella; il
  `.env` del progetto della nota si legge dal suo percorso (`<progetto>/.env`),
  senza la home. Gli estratti nascondono i token portati dalla richiesta
  (`VaultInput.knownSecrets`, letti una volta da chi chiama) e non rileggono i
  file dei token. Le forme note e la loro sostituzione girano in tempo lineare
  (JWT solo dove comincia una sequenza base64url; test su 1 MiB per forma in
  `known_forms_linear_test.dart`).
  Un'uscita nuova ne chiama uno. Il fronte Go oscura `bpgw_`, i token di GitHub, `AGE-SECRET-KEY` e
  le chiavi PEM in ogni risultato, nelle risorse e negli errori. Le scritture in
  `<progetto>/.brainiac/` passano da `writeBookkeepingFile`
  (`core/services/bookkeeping_io.dart`: mai attraverso un link, né il file né
  la sua cartella né quelle sopra fino a `.brainiac` compreso, come `agents/`,
  `skills/`, `proposals/`, rifiutati prima di creare cartelle; poi il realpath
  della cartella dev'essere quello del progetto seguito da `.brainiac/…`; un
  descrittore solo per file, `posix_fd.dart`; fuori da Linux e Android un
  temporaneo semplice) oppure
  hanno un controllo dei link proprio (identità, kit del brand); un test euristico
  segnala i file nuovi che scrivono e nominano `.brainiac`, con una lista di
  eccezioni. `build/brainiac-mcp` è una fotografia: lo giudica lui stesso, con
  il marcatore `brainiac-mcp scrub=N` nei suoi byte (`mcp_scrub_level.dart`, che
  `--version` stampa solo per le persone): la pagina Connessioni lo cerca nel file
  senza eseguirlo, e se manca o è più basso chiede di ricostruirlo e non lo mette
  in nessun comando (né `--fallback` né Codex e Cursor).
  Un grep attraverso un link mostra il
  percorso del link, che `read_file` e `edit_file` aprono. `run`
  gira in **bubblewrap** (`run_sandbox.dart`) con `--unshare-user
  --disable-userns` (niente namespace annidati: il kernel mainline non ha la
  restrizione AppArmor di Ubuntu) e, se il kernel ha Landlock e il bundle il
  gateway, dentro `brainiac-gateway landlock-exec` (dal 2026-12-09): scritture
  solo nel progetto, in `/tmp`, fuori dalla home, nelle voci senza punto della
  home e nelle cache dei toolchain (`landlockHomeTools`); socket astratti e
  segnali chiusi (ABI 6), socket per percorso esterni solo sotto `/run`,
  `/var/run`, X11, `/dev` e il progetto (ABI 9); regole non applicate =
  rifiuto 126. I comandi della coda in background partono dietro `ionice -c2
  -n7` e `nice -n 10`. `setsid`, `bwrap`, `true`,
  `bash`, `chmod` e `id` partono dal loro percorso nelle cartelle di sistema
  di root (`trustedTool`), mai per nome, e le prove con `PATH=/usr/bin:/bin`;
  il comando dell'agente, dentro, tiene il PATH della persona; `bwrap` si cerca
  a ogni prova, e uno che c'è ma non risulta di root rifiuta `run`. Dentro c'è
  un namespace dei processi suo (`--unshare-pid`, `/proc` suo): i processi
  dell'app non si vedono, e un processo lasciato in background da un `run`
  (un server) finisce con quel `run`, al seguente non c'è più; `verify` ha il tempo massimo nel runner. Le cartelle dei
  token (`gateway`, `social`, `github`, `env_vault`, `device_link`) sono sempre tmpfs
  vuoti, senza eccezioni, quindi glob, `cd` a pezzi e apici non le leggono; il
  timeout chiude l'albero (`setsid` + SIGKILL al gruppo).
  Dentro sono nascosti anche `/run/user/<uid>` (bus di sessione, `systemd-run
  --user`, portali; restano solo Wayland, PipeWire e Pulse), i socket
  di Docker e LXD, e tmux/screen. Docker si accende per progetto («Sandbox dei
  comandi», `~/.brainiac/agent_sandbox.json`, `AgentSandboxStore`): con Docker
  l'agente legge ogni file, token compresi. Niente credenziali di `gh` e `git` dentro
  (`~/.ssh`, `~/.config/gh`, `~/.git-credentials`, `~/.netrc`, le cache di git,
  i portachiavi `~/.local/share/keyrings` e `$XDG_DATA_HOME/keyrings`, KWallet
  `kwalletd` e `~/.kde*/share/apps/kwallet`,
  `GH_TOKEN`/`GITHUB_TOKEN`/`SSH_AUTH_SOCK`; coperti anche gli agenti SSH
  nominati da `IdentityAgent` nel `~/.ssh/config` della persona, 1Password
  `~/.1password/agent.sock` e Bitwarden, e il bus di sessione in un
  `unix:path=` fuori da `/run/user`; un bus `unix:abstract=` rifiuta `run`,
  con la rete condivisa non si copre). Un `/dev` suo (`--dev /dev`, devpts
  nuovo: i terminali della persona non si aprono da dentro) con solo
  `/dev/dri`, `/dev/kfd`, `/dev/kvm`, `/dev/snd` e `/dev/nvidia*` se ci sono.
  Ogni maschera sta sul percorso vero; un bersaglio di credenziale che è `/`,
  la home o sopra, `/tmp` stessa, o (fuori dalla home) sotto `/usr` `/bin`
  `/sbin` `/lib*` `/etc` `/proc` `/sys` `/dev` `/boot` `/run` `/var` `/opt`
  `/snap` `/srv` rifiuta `run` col motivo (un deposito piantato come link
  verso `/dev/shm` o `/var/tmp` non resta mai scoperto); per le cartelle
  `ssh-*` degli agenti valgono solo `/` e la home, e si saltano. Un link al
  posto di tmux, screen o di `SSH_AUTH_SOCK` si salta; un link di Docker o
  LXD (li mette root) e uno di un agente nominato si seguono fino a un
  socket. Se il progetto (risolto) è
  una cartella coperta o ci sta dentro, `run` è rifiutato (exit 126) col
  motivo, mai scoperto. I bersagli visti (anche i socket nella home) restano
  in memoria per la sessione dell'app (mai su disco). In sola lettura dentro:
  la cartella dell'app se sta nella home (quella dell'eseguibile, con
  `libexec/brainiac-gateway`) e i file e le cartelle d'avvio (`~/.bashrc`,
  `~/.profile`, `~/.bash_profile`, `~/.bash_login`, `~/.zshrc`, `~/.zprofile`,
  `~/.config/autostart`, `~/.config/systemd/user`,
  `~/.local/share/applications`), se esistono, sul percorso vero, e la cartella
  dei dati dell'app (`~/.local/share/com.cm999club.brainiac_plus`, dove
  `shared_preferences.json*` sono coperti da `/dev/null`: server MCP e token
  dei telefoni non si leggono; la coda dei compiti sta in
  `background_tasks/`, un tmpfs vuoto dentro, perché l'app la salva con
  temporaneo + rinomina; la cartella si crea subito). Anche il repository
  **del progetto del `run`** (il più vicino salendo dalla cartella; gli altri
  progetti della home restano scrivibili, ed è SafeGit con la sua copia a
  proteggere il git dell'app): `config`, `config.worktree`, `commondir`,
  `hooks/` e `info/` della cartella git e di quella comune, e il file `.git`
  di un worktree, le stesse voci delle cartelle git dei sottomoduli
  (`modules/`) e `commondir`/`gitdir`/`config.worktree` dei worktree
  collegati, sul percorso vero (`RunSandbox.gitControlPaths`; uno in
  una cartella protetta si salta): l'agente fa commit, rami e stage, non
  cambia configurazione né hook, e `.git` non si rinomina. Per questo dentro
  `run` falliscono `git remote add`/`set-url`, `push -u`,
  `branch --set-upstream-to`, `submodule add`, `git lfs install`,
  l'installazione di husky e pre-commit, `sparse-checkout` e le modifiche a
  `info/exclude`. Sono tmpfs anche `~/.gnupg` (o `GNUPGHOME`) e
  `~/.password-store` (o `PASSWORD_STORE_DIR`); ogni socket unix in ascolto
  della persona sotto la home o `/tmp` (da `/proc/net/unix`: ControlMaster
  di ssh, agenti) è coperto, salvo quelli del progetto e di X11; un bus di
  sessione su `tcp:` rifiuta `run`. Dentro si vedono `/dev/bus/usb`,
  `/dev/fuse`, `/dev/video*` e `/dev/hidraw*` se ci sono; mai `/dev/input`:
  per scelta le run dell'agente non leggono tastiere, mouse né gamepad. Un bersaglio in
  sola lettura che è `/`, la home o sopra, nel sistema, o il progetto o una
  cartella che lo contiene si salta (il progetto resta scrivibile; il bundle di
  debug da cui gira l'app è in sola lettura dentro `run`). La home e
  le cartelle sopra ogni bersaglio e ogni bind in sola lettura sono montate su
  se stesse (EBUSY). `~/.brainiac` è in sola lettura
  dentro (l'agente non riscrive `agent_sandbox.json`, `approvals.json`,
  `cloud_engines.json`; l'app scrive con `writeGatewayTokenFile`). `sudo` e `pkexec` dentro non
  funzionano (no_new_privs), e nemmeno i programmi col loro sandbox: Chrome e
  Chromium (Puppeteer, Karma, Lighthouse, `flutter run -d chrome`) partono
  solo con `--no-sandbox`, flatpak e bwrap annidati non partono; quando un
  `run` fallisce così il modello riceve `RunSandbox.ownSandboxHint`. `~/.brainiac` deve essere una cartella
  vera: se è un link, spezzato o no, o un file, ogni `run` è rifiutato (exit
  126); se manca si crea (0700). Così anche se le cartelle non si preparano o un
  montaggio fallisce, mai un ripiego. Solo se bwrap **manca** o dice che la
  macchina **rifiuta i namespace utente** (`RunSandbox.namespaceRefusals`, e
  l'ENOSPC di bwrap quando `/proc/sys/user/max_user_namespaces` è 0; un
  no si riprova dopo 60 s) `run` va senza, con la guardia lessicale
  (`credential_file_guard.dart`: rifiuta solo il comando che *nomina* quei
  percorsi) e lo scrubber (oscura solo il token intero) come riserva, e il log
  lo dice una volta; ogni altro errore della prova (tempo scaduto, ENOSPC,
  EAGAIN, un'altra uscita) rifiuta `run` (exit 126) e si riprova alla chiamata
  seguente. Il pannello «Sandbox dei comandi» chiede
  `RunSandbox.ready(cwd:)` per il suo progetto ogni volta che si apre (non
  disponibile · rifiuta col motivo · pronta; non scrive la memoria). Copre `run` e
  `verify`, non gli altri processi dell'app. Limiti noti: X11
  (`/tmp/.X11-unix`), un secondo bind della home montato altrove, i percorsi
  di credenziali scelti a mano (`credential.helper store --file X`,
  `GIT_CONFIG_GLOBAL`, `~/.authinfo`), il link di una credenziale tolto prima
  di un riavvio dell'app (il bersaglio torna scoperto), un link di
  credenziale verso una cartella fuori elenco messo dall'agente (la nasconde,
  o fa rifiutare `run` se contiene il progetto: si toglie il link, e si
  riavvia l'app se la sessione l'aveva già visto), un link di un file di
  credenziali verso un file di uno strumento (lo copre con `/dev/null`),
  decine di migliaia di cartelle `ssh-*` (superano ARG_MAX: `run` fallisce),
  un file o una cartella d'avvio che è un link (si può ripuntare) o che non
  esiste ancora (si può creare), e, per scelta dell'utente (2026-11-24), le
  cartelle della home prima di `/usr/bin` nel PATH (`~/.local/bin`,
  `~/.local/share/swiftly/bin`) che restano scrivibili: un programma messo lì
  gira fuori dalla sandbox quando un programma avviato dall'app lo chiama per
  nome. Il git lanciato dall'app fuori dalla sandbox (scheda GIT, cronologia,
  schede dei progetti, pubblicazione, pannelli del `.env`, creazione) passa
  da SafeGit e legge una copia privata della configurazione: la corsa fra la
  lettura e il comando è chiusa quando bubblewrap c'è (senza, un `run` scrive
  anche `~/.brainiac` e legge i token direttamente). Restano: Git LFS nella
  sua forma standard gira come filtro col `git-lfs` di sistema e legge il
  `.lfsconfig` del progetto (che git-lfs stesso limita); il git che
  `gh repo create --push` avvia da sé si cerca nel PATH (con l'ambiente di
  SafeGit); una cartella nuova che git crea nella cartella comune durante una
  chiamata dell'app (il primo `logs/`) resta nella copia e si perde; gli
  strumenti che l'app avvia per i progetti fuori da SafeGit (la verifica di
  un progetto nuovo via `ShellService`, `go build` che timbra la versione
  con `git status`, i comandi di «Avvia») avviano git a modo loro; gli hook
  non girano mai dall'app. **La parte B (token Meta in `~/.brainiac/social`)
  resta bloccata finché DEV B+ non accetta questi limiti.**
  Aperto: la porta di debug del Chrome di BrainiacPlus si raggiunge da `run`
  (rete condivisa: chi trova la porta legge il WebSocket da `/json/version`;
  `DevToolsActivePort` invece è coperto). La
  sandbox protegge i segreti durante un `run`; non ferma la persistenza
  attraverso la home scrivibile (`~/.gitconfig`, `~/.config/git/config`,
  `~/.config/environment.d`, `~/.local/share/systemd/user`,
  `~/.local/share/dbus-1/services`, `~/.xprofile`, il Cestino e le copie
  `*.bak-*`).
  **Claude Code e Claude Desktop passano dal ponte** `brainiac-gateway bridge
  [--token-file <file>] [--fallback <brainiac-mcp>]`: Claude Code col comando
  della card (`--token-file`, nessun token in argv), Desktop dal `.mcpb`
  (`tool/mcpb/build.sh`, versione 1.5.0, scrive anche `.mcpb.json`; token in
  `claude-desktop.token`, `desktop.token` è dei ponti vecchi; poi riavviare
  Desktop). Il ponte controlla a ogni connessione che la porta sia
  dello stesso utente (colonna uid di `/proc/net/tcp`), tiene viva la sessione
  MCP e la riapre dopo un 404; col gateway spento fa `exec` del `--fallback`
  (la scelta vale per tutta la sessione di Desktop) o, senza, dice il motivo
  vero (token mancante, non 0600, porta d'altri, app chiusa) ed esce 1.
  All'avvio l'app revoca i client Claude Code e Desktop della parte A (impronta
  diversa dal file nuovo), cancella `desktop.token` e la card lo dice una volta;
  una registrazione `local` di Claude Code va tolta in ogni cartella dove era
  stata aggiunta. Gate `gateway/gate.sh`; test Go accanto al codice;
  prova dal vivo `GATEWAY_LIVE=1` (`internal/mcpfront/live_test.go`).
  `internal/meta` tiene gli aiuti Graph sicuri per la parte B (social). Design:
  `docs/superpowers/specs/2026-11-22-go-gateway-design.md`; piani
  `docs/superpowers/plans/2026-11-22-go-gateway.md` (parte A) e
  `2026-11-22-go-gateway-social.md` (parte B).
- **Lingue** (dal 2026-11-30): gen-l10n (`l10n.yaml`), ARB in `lib/l10n/`
  con l'italiano sorgente (`app_it.arb`) + `en`, `es`, `pt` (Brasile), `zh`
  (semplificato); i `.dart` generati sono committati (`flutter gen-l10n`).
  Nei widget `context.l10n.<chiave>` (`core/l10n/l10n.dart`: senza delegati
  nell'albero risponde l'italiano, così i test che montano un widget da solo
  restano uguali). Scelta in Impostazioni → Sistema → «LINGUA»
  (`appLanguageProvider`, prefs `app_language`); predefinita la lingua del
  **sistema** (`kDefaultAppLanguage`, dal 2026-12-01). Restano solo in
  italiano, per scelta: i messaggi composti dal cuore e dai servizi Dart puri
  (raggiungibili da `tool/`), le frasi che vanno al modello e le frasi dei
  comandi vocali (lavoro a parte). Nei test la lingua del sistema è
  l'italiano (`readSystemLocales` in `test/flutter_test_config.dart`).
  `arb_parity_test.dart` vuole ogni chiave e ogni segnaposto in tutte le
  lingue.
- `test/` specchia solo `lib/`; `tool/`, `scripts/`, `docs/` (indice:
  `docs/README.md`).
- Domain agent e org-chart dei "reparti": `.github/agents/`
  (`README.md`, `DEPARTMENTS.md`).
