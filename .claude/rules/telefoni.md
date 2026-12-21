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

- Device link v2.
- Il computer è l'app desktop (Linux; anche macOS e Windows, dove il
  collegamento non è ancora provato su macchine vere); Android è il volto
  «telefono» della stessa app (`features/phone/`), l'iPhone ha l'app SwiftUI
  `mobile/brainiacplus_ios/`.
- Le due app del telefono si chiamano **BrainiacPlus** e hanno lo stesso id,
  `com.cm999club.brainiacplus` (scelta dell'utente del 2026-12-16: mai
  «BrainiacMic»); il desktop Linux resta `com.cm999club.brainiac_plus`, e il
  `namespace` Kotlin pure. xtool costruisce solo SwiftPM, non Flutter: `xtool
  dev` col cavo, dopo `xtool setup` con l'Apple ID dell'utente; `swift test`
  lì prova il protocollo su Linux.
- Porta `:9465` di `DeviceLinkServer` (`core/services/device_link/`), **solo
  TLS** (certificato autofirmato in `~/.brainiac/device_link/`, creato con
  `/usr/bin/openssl`, su Windows quello di Git, `linkOpensslPath`; impronta
  SHA-256 nel QR come `fp=`, il telefono fa pinning; senza certificato la
  porta resta chiusa), aperta solo con un invito sullo schermo o un
  dispositivo collegato; l'orecchio vi si attacca (`NetworkAudioSource`).
- Invito monouso 10 min → token per dispositivo
  (`ExtendedAppSettings.linkedDevices`).
- Il collegamento vive dentro l'app desktop: nascosta nella tray resta su,
  «Esci» taglia fuori il telefono, e il dialogo di chiusura lo dice
  (`linkedPhonesNotice` in `linux_window_lifecycle_service.dart`).
- Le fixture JSON in
  `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/` sono il
  protocollo: le leggono i test Dart e Swift.

## Fuori casa senza Tailscale (dal 2026-12-08)

- Il punto d'incontro è un Worker Cloudflare con un Durable Object per stanza
  (`relay/`, TS, `npx wrangler deploy`), che vede solo byte TLS: il pinning
  resta da capo a capo.
- Il PC ci tiene un WebSocket di controllo e apre un flusso per telefono verso
  `127.0.0.1:9465` (`device_link/relay/`, ponti
  `RelayHostBridge`/`RelayPhoneBridge`); stanza e chiave in
  `~/.brainiac/device_link/relay.json`, indirizzo in `relayUrl` (scheda
  Telefoni, «Fuori casa»; di serie il Worker dell'utente, `kDefaultRelayUrl`).
- Ognuno può pubblicare il suo: «Usa il tuo Cloudflare» nella scheda scrive i
  file del Worker, che viaggiano come asset, in `~/brainiac-relay`
  (`relay_worker_kit.dart`), guida in `relay/README.md`.
- Sul telefono il QR mette fra gli indirizzi il segnaposto
  `relay.brainiac.invalid:1`, risolto in `resolveLinkAddress`.
- In casa il QR porta anche `<nome>.local` (annunciato da Avahi, se c'è): il
  telefono lo chiede con mDNS, domanda QU, quindi senza «multicast lock»
  (`device_link/local_name.dart`), quando l'IP del QR è cambiato.
- Strada diretta (tappa 3): il QR mette `direct.brainiac.invalid:1` prima del
  punto d'incontro; con una sessione già su il telefono
  (`features/phone/direct/`, `flutter_webrtc`) manda `p2p.offer` dentro di
  lei, il PC risponde con `brainiac-gateway p2p` (pion, solo STUN; `P2pHost`)
  e porta ogni canale dati a `127.0.0.1:9465` (il canale «boot» no). Un
  tentativo fallito aspetta un minuto.
- `flutter_webrtc` (scelta dell'utente, 2026-12-08) scarica libwebrtc nella
  build Linux (+25 MB nel bundle, che non la usa) e pesa ~15 MB nell'APK.
- Design:
  `docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md`.
- UI in `features/devices/` (pannello, foglio «Collega un telefono», tappa 4
  del wizard).
- Oltre all'audio, **sessioni dati** (handshake `session`, max 2 per
  dispositivo e 6 in tutto): richieste JSON ed eventi spinti per la chat del
  PC (M2).
- Lato desktop `features/devices/phone_api/` (`PhoneSessionApi` legge,
  `PhoneChatActions` scrive passando da `ChatScopeGate`, `PhoneEventBridge`
  spinge gli eventi; li instrada `routePhoneRequest`); un invio dal telefono è
  `ComposeOrigin.phone`, che in Agente **conversa soltanto** salvo
  `LinkedDevice.canRunAgent` (interruttore per dispositivo nel pannello).
- Lato Android `features/phone/`: `PhoneSessionClient` e le schede Voce ·
  Progetti (`projects/`); dal telefono non c'è nessuna via verso la plancia
  (guardia in `test/features/phone/phone_shell_test.dart`).

## File dal telefono (dal 2026-11-30)

- Un socket per file, handshake `upload` (uno per telefono, 4 in tutto, 64 GiB
  al massimo), byte binari a pezzi da 256 KiB con `ack` dei byte scritti
  (finestra 8 MiB).
- Il parziale aspetta in `~/.brainiac/uploads/` (sola lettura dentro `run`;
  buttato dopo 7 giorni) e riprende dallo stesso punto; finito, passa in
  `<progetto>/inbox/` (`PhoneInbox`,
  `core/services/device_link/phone_inbox.dart`: nome sicuro, mai sopra un
  file, inbox che è un link rifiutata) col suo `.gitignore` che tiene i file
  fuori da git.
- Spazio: i byte mancanti più 2 GB (`diskVerdict`).
- Dal telefono si creano solo progetti creativi (`project.recipes`,
  `project.create` → `createProjectUnattended`, la stessa creazione dello
  strumento `projects create`), una creazione per volta, con un modello
  d'esempio (`phone_project_templates.dart`: diventa `brief.md`) e le app
  ArtCraft scelte.
- Il telefono le mostra nel mondo «Neon cosmico» (`lib/core/widgets/cosmic/`:
  sfondo con le stelle, vetro, pulsanti, orbita e poteri con le scene dal
  vivo; fermi nei test, `CosmicMotion.enabled`, e con «Rimuovi animazioni»),
  lo stesso del wizard di primo avvio e di Ctrl+N sul computer; il benvenuto
  (`phone_welcome_screen.dart`) si vede una volta, prima del primo progetto.
- Su Android il selettore copia i file nella cache dell'app (si libera quando
  tutti gli invii sono andati). L'iPhone non li manda ancora.

## Hub del progetto

- Dal 2026-12-02, `phone_project_hub.dart` sul telefono,
  `phone_api/phone_project_hub.dart` sul PC.
- `project.overview` (app ArtCraft collegate, cartelle
  `inbox`/`assets`/`exports`, file recenti, skill, git delle card),
  `project.files` e `project.file` in sola lettura, percorsi relativi
  controllati pezzo per pezzo senza seguire link, niente nascosti né chiavi,
  testo filtrato da `scrubOutgoing`, immagini come miniatura PNG.
- «Affida un compito» è `chat.new` + `chat.send` con l'app nominata: lavora
  solo con `canRunAgent`.
- Sezione «Thread» dell'Hub (`phone_project_threads.dart`; sul PC
  `phone_api/phone_threads.dart`): `threads.list`/`threads.get` per ogni
  telefono, `threads.message` e `threads.resolve` solo con `canRunAgent`,
  evento `thread.changed`.

## Selettore PC/telefono (`features/devices/target/`)

- Il bersaglio — dove lavora l'agente — è uno solo e condiviso
  (`DeviceTarget`, evento `target.changed`); lo cambiano
  `DeviceTargetSelector` (testata della dashboard e chat del PC) e
  `PhoneTargetSelector` (telefono).
- Col telefono bersaglio l'agente ha lo strumento `phone` (file della cartella
  privata dell'app, via `DeviceLinkServer.request` → `PhoneToolHost`); offerto
  solo alla chat (`AgentToolSchemas.forRun(phone: true)`).
- Design: `docs/superpowers/specs/2026-11-05-device-target-design.md`.
- Roadmap: `docs/superpowers/specs/2026-10-25-mobile-roadmap-design.md`.
