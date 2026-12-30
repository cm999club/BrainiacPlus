---
paths:
  - "lib/core/services/device_link/**"
  - "lib/core/services/{device_pairing,pairing_link,network_audio_source}.dart"
  - "lib/features/{devices,phone}/**"
  - "lib/core/widgets/cosmic/**"
  - "mobile/**"
  - "relay/**"
  - "gateway/**/p2p*/**"
---

# Telefoni

Il collegamento fra il computer e le app del telefono, in casa e fuori. Guida
del codice sul computer: `lib/features/devices/README.md`; per iPhone:
`mobile/brainiacplus_ios/README.md`; per il Worker: `relay/README.md`.

| Chi | Dove |
|---|---|
| Computer (server) | `lib/core/services/device_link/`, `lib/features/devices/` |
| Android, volto «telefono» della stessa app | `lib/features/phone/` |
| iPhone, SwiftUI | `mobile/brainiacplus_ios/` |
| Punto d'incontro fuori casa | `relay/` (Worker Cloudflare) |

## Da non rompere

- Le due app si chiamano **BrainiacPlus** con lo stesso id
  `com.cm999club.brainiacplus` (scelta dell'utente, 2026-12-16: mai
  «BrainiacMic»). Il desktop Linux e il `namespace` Kotlin restano
  `com.cm999club.brainiac_plus`.
- La porta 9465 è **solo TLS** con pinning dell'impronta (`fp=` nel QR). Senza
  certificato resta chiusa; si apre solo con un invito sullo schermo o un
  dispositivo collegato.
- Le fixture in `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/`
  **sono il protocollo**: le leggono i test Dart e Swift. Un campo cambia lì,
  in Dart e in Swift insieme.
- Un invio dal telefono (`ComposeOrigin.phone`) in Agente **conversa
  soltanto**, salvo `LinkedDevice.canRunAgent`, l'interruttore per dispositivo.
  Lo stesso vale per `threads.message`, `threads.resolve`, `automations.run`,
  `browser.view` e `browser.input`.
- Dal telefono non c'è nessuna via verso la plancia
  (`phone_shell_test.dart`).
- Il Worker vede solo byte TLS: non dargli mai il testo in chiaro.
- Un file ricevuto ha un nome sicuro, non va mai sopra un altro file e
  non entra in un'inbox che è un link (`PhoneInbox`, `phone_inbox.dart`).

## Collegamento

- Certificato autofirmato in `~/.brainiac/device_link/`, creato con openssl
  (`linkOpensslPath`: `/usr/bin/openssl`, su Windows quello di Git).
- Invito monouso di 10 minuti → token per dispositivo
  (`ExtendedAppSettings.linkedDevices`).
- **Sessioni dati** (handshake `session`): al massimo 2 per dispositivo e 6 in
  tutto. L'audio va all'orecchio (`NetworkAudioSource`).
- Vive dentro l'app desktop: nascosta nella tray resta su, «Esci» taglia fuori
  il telefono e il dialogo di chiusura lo dice (`linkedPhonesTitle`).
- Sul computer, in `features/devices/phone_api/`: `routePhoneRequest` instrada,
  `PhoneSessionApi` legge, `PhoneChatActions` scrive passando da
  `ChatScopeGate`, `PhoneEventBridge` spinge gli eventi.
- **Modelli** (`phone_models.dart`, dal 2026-12-22): `models.get` legge per
  ogni telefono; `models.*` ed `engine.*` agiscono solo con `canRunAgent`,
  passando dalle porte della scheda Motore. Un'azione risponde subito e
  l'esito sta in `last`, perché un motore ci mette più dei 15 s di una
  richiesta; se interrompe un lavoro il computer dice `working` e il telefono
  ripete con `force` solo dopo la conferma della persona. Ollama non si
  accende da lontano: su Linux chiede la password sul computer.
- **Permesso dell'agente** (`phone_agent_access.dart`, dal 2026-12-27):
  `agent.access` dice se da quel telefono l'agente lavora; `agent.access.ask`
  mette la domanda sullo schermo del computer e il sì si dà solo là;
  `agent.mode` porta ad Agente, solo con `canRunAgent`. Una domanda per volta,
  10 minuti, e dopo un no se ne aspetta uno. L'evento `agent.access` non porta
  dati: dice di rileggere. Su Android la card è `PhoneAgentAccess`, su iPhone
  `AgentAccessCard.swift`; le parole sono le stesse (`pac…`, `AccessCopy`).
- **Browser** (`phone_browser.dart`, dal 2026-12-27): `browser.view` dà la foto
  della pagina, `browser.input` un tocco, un testo, un tasto; solo mentre
  l'agente ha passato il controllo (`rules/browser.md`).
- **Chat** (dal 2026-12-27): `messageJson` dice la parte di ogni messaggio in
  una run (`run`: `step`, `note`, `report`, `question`, `added`) e quanto è
  durata (`ms`); mai il ragionamento né i percorsi. Android raggruppa con
  `groupChat` del computer (`phone_chat_bubbles.dart`), l'iPhone con
  `ChatTurns.swift` e `ChatMarkdown.swift`: cambiano insieme, il contratto è
  `turns` in `session_chat_read.json`. Senza `run` (computer di prima) un
  passo si riconosce dalle intestazioni di `toolResultMarkdown`.
- Il globo nella chat del telefono dice internet **del computer** (`internet`
  in `status.get`, evento `internet.changed`), dove lavora l'agente; la rete
  del telefono la dice il collegamento quando cade.
- `focus.get` dice `readsWhileWorking`: un messaggio mandato mentre l'agente
  lavora in quella chat entra nel compito.
- **Box e domande in chat** (utente, 2026-12-27: la chat del telefono allineata
  a quella del computer): Android disegna i box con gli stessi widget del
  computer e riceve solo gli argomenti che servono (`args`); l'iPhone riceve i
  box già letti (`boxes`, `phone_api/phone_boxes.dart`) e li mette in parole
  (`ChatBoxes.swift`, `ChatBoxView.swift`). Un box nuovo sul computer vuole il
  suo ramo in `phone_boxes.dart`, una scena in `test/support/box_answers.dart`
  e la fixture `session_chat_boxes.json` rifatta. Gli argomenti di uno
  strumento senza box non lasciano il computer.
- Una domanda dell'agente sta in fondo alla conversazione, un passo per volta
  (`InteractionQuestionsForm(touch: true)`; `QuestionCards.swift`); `skipped`
  lascia decidere l'agente, mai per un'approvazione. Di un'approvazione chiusa
  escono solo titolo ed esito (`interactionRecordJson`).

## Le strade, in ordine

1. **In casa**: IP del QR, poi `<nome>.local` via mDNS (`local_name.dart`,
   domanda QU, senza «multicast lock») se l'IP è cambiato.
2. **Diretta** (`direct.brainiac.invalid:1`): con una sessione già su, il
   telefono (`features/phone/direct/`) manda `p2p.offer` e il PC risponde con
   `brainiac-gateway p2p` (pion, solo STUN; `P2pHost`). Ogni canale dati va a
   `127.0.0.1:9465`, il canale «boot» no. Fallita, aspetta un minuto.
3. **Punto d'incontro** (`relay.brainiac.invalid:1`, risolto in
   `resolveLinkAddress`): un Durable Object per stanza. Il PC tiene un
   WebSocket di controllo e apre un flusso per telefono (`RelayHostBridge`,
   `RelayPhoneBridge`, in `device_link/relay/`). Stanza e chiave in
   `~/.brainiac/device_link/relay.json`, indirizzo in `relayUrl` (di serie
   `kDefaultRelayUrl`, il Worker dell'utente).

- «Usa il tuo Cloudflare» scrive i file del Worker in `~/brainiac-relay`
  (`relay_worker_kit.dart`); viaggiano come asset. Si pubblica con `npx
  wrangler deploy`.
- `flutter_webrtc` (scelta dell'utente, 2026-12-08) pesa ~15 MB nell'APK e +25
  MB nel bundle Linux, che non lo usa.

## File dal telefono

- Un socket per file, handshake `upload`: uno per telefono, 4 in tutto, 64 GiB
  al massimo, pezzi da 256 KiB con `ack` dei byte scritti (finestra 8 MiB).
- Il parziale aspetta 7 giorni in `~/.brainiac/uploads/` e riprende da dov'era;
  finito, passa in `<progetto>/inbox/` col suo `.gitignore`. Spazio richiesto:
  i byte mancanti più 2 GB (`diskVerdict`).
- Su Android il selettore copia i file nella cache dell'app, liberata quando
  tutti gli invii sono andati.

## App Android (`features/phone/`)

- Schede Home · Progetti · Macchina · Attività e lo schermo della voce, su
  `PhoneSessionClient`. Aspetto «Neon cosmico» (`lib/core/widgets/cosmic/`), lo
  stesso del wizard e di Ctrl+N; fermo nei test (`CosmicMotion.enabled`) e con
  «Rimuovi animazioni». Il benvenuto (`phone_welcome_screen.dart`) si vede una
  volta.
- **Creare**: la galleria del computer (`project.recipes`), uno per volta.
  `project.create` risponde subito e `project.creation` racconta i passi,
  perché un progetto di codice dura più di una richiesta; se il telefono si
  scollega il computer va avanti (`phone_project_creations.dart`).
- I progetti di file li crea ogni telefono collegato; quelli che eseguono
  comandi solo con `canRunAgent`: senza, la scheda ha un lucchetto e dice
  quale interruttore accendere.
- Un computer o un telefono di prima parla ancora con `recipe` e `template`:
  quella strada resta finché ci sono versioni vecchie.
- **Hub** (`phone_project_hub.dart`, uno per lato): `project.overview`,
  `project.files`, `project.file` in sola lettura. Percorsi relativi
  controllati pezzo per pezzo senza seguire link, niente nascosti né chiavi,
  testo filtrato da `scrubOutgoing`, immagini come miniatura PNG.
- **Brand** (`phone_brand.dart`, dal 2026-12-28): `project.brand` e
  `project.brand.image` in lettura; `project.brand.set` cambia nome, frase,
  colori, temi e caratteri da ogni telefono collegato (mai uno «legacy»),
  solo i campi toccati e solo sulla versione letta (`rev`, se no `changed`:
  il telefono rilegge e rimette le sue modifiche sopra). File, logo e
  «Applica» restano sul computer.
- «Affida un compito» è `chat.new` + `chat.send` con l'app nominata.
- **Thread** (`phone_project_threads.dart`, `phone_api/phone_threads.dart`):
  `threads.list` e `threads.get` per ogni telefono, evento `thread.changed`.

## Selettore PC/telefono (`features/devices/target/`)

- Dove lavora l'agente è **uno solo e condiviso** (`DeviceTarget`, evento
  `target.changed`): lo cambiano `DeviceTargetSelector` e
  `PhoneTargetSelector`.
- Col telefono bersaglio la chat, e solo lei, ha lo strumento `phone`: i file
  della cartella privata dell'app (`DeviceLinkServer.request` →
  `PhoneToolHost`; `AgentToolSchemas.forRun(phone: true)`).

## Sistemi

| | Stato |
|---|---|
| Linux | riferimento |
| macOS, Windows | il collegamento c'è, non provato su macchine vere; senza gateway nel bundle manca la strada diretta |
| Android | app completa; «Modelli» si apre dalla Home (`phone/models/`), con le stesse azioni dell'iPhone |
| iPhone, iPad | le stesse sezioni del computer (`Router.swift`): Plancia, Progetti, Chat, Agenti, Automazioni, Modelli, Macchina, Voce, nuovo progetto, fuori casa. Mancano invio dei file e strada diretta. `ios-build` la compila e fotografa le schermate nel Simulatore; su un dispositivo vero l'ha aperta solo l'utente (iPad M4, 2026-12-26, versione di prima) |

- **App creative dentro l'iPad** (`CraftWeb.swift`, `Craft*.swift`): solo la
  versione per il web di chi le fa, a versione e SHA-256 fissati, servita
  dall'app su `127.0.0.1:9470`. iPadOS non lascia avviare altri programmi:
  niente Docker, npm né terminale.
- **Progetti dentro l'iPad** (`Tablet{Workspace,Command,Work,Projects}.swift`):
  il modello locale ci lavora coi comandi dell'app, solo nella cartella del
  progetto; ogni riscrittura passa da `TabletWorkspace.write`, che tiene la
  versione di prima.
- **Aspetto di iPhone e iPad** (scelta dell'utente del 2026-12-26): l'identità
  di BrainiacPlus si sente sempre (notte, vetro, «lei», copertine), un po' di
  stile Apple resta in navigazione, tastiera e gesti; mai schermate bianche di
  sistema. Una pagina nuova parte da `Page` e dai pezzi di `Look.swift`.
- **Modello dentro l'iPad** (scelta dell'utente del 2026-12-23, in prova):
  «Questo iPad» in Chat e Modelli, Qwen3 con MLX di Apple. MLX sta solo in
  `project.yml` (in `Package.swift` romperebbe Linux e xtool: il codice è
  dietro `#if canImport(MLXLLM)`), a versioni fisse; l'elenco dei modelli è
  chiuso, con revisione e SHA-256 (`TabletModels.swift`); fuori dal primo
  piano ci si ferma, perché iOS vieta la GPU. Conversa e basta: niente
  strumenti. Il permesso «Increased Memory Limit» va acceso sull'App ID.
- Per iPhone senza Mac: `swift test` prova il protocollo su Linux; `xtool dev`
  col cavo, dopo `xtool setup` con l'Apple ID dell'utente (solo SwiftPM, non
  Flutter).

## Prove

- `test/core/services/device_link/`, `test/features/{devices,phone}/`, `swift
  test` in `mobile/brainiacplus_ios/`.

## Perché

- In `docs/superpowers/specs/`:
  `2026-12-08-device-relay-cloudflare-design.md`,
  `2026-11-05-device-target-design.md`,
  `2026-10-25-mobile-roadmap-design.md`.
