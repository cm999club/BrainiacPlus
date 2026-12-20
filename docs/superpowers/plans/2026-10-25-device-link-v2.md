# Device link v2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** più telefoni (Android e iPhone) collegati al desktop con inviti monouso e token per dispositivo, onboarding a tre passi, app iPhone BrainiacMic.

**Architecture:** un `DeviceLinkServer` possiede `:9465` e decide con una funzione pura (`decideLink`); `NetworkAudioSource` diventa un adattatore che attacca un sink al server. UI desktop nel nuovo dominio `lib/features/devices/`. iPhone: pacchetto SwiftPM con libreria `BrainiacLink` testabile su Linux + app SwiftUI per xtool.

**Tech Stack:** Flutter/Dart, Riverpod, dart:io WebSocket; Swift 6.4, SwiftUI, AVFoundation, xtool 1.23.0.

**Spec:** `docs/superpowers/specs/2026-10-25-device-link-v2-design.md`

## Global Constraints

- Porta `9465`; bind solo su `audioBindAddressesProvider`, mai `anyIPv4`.
- Formato audio invariato: 16000 Hz, 1 canale, `s16le`.
- Invito: 8 caratteri da `pairingAlphabet`, scadenza 10 minuti, monouso, solo in memoria.
- Token: 32 byte da `Random.secure()`, base64url senza padding (43 caratteri); confronto a tempo costante.
- Schema link `brainiacmic://pair`; v2 ha `v=2` e `invite=`; v1 ha `code=`.
- Non toccare `android/app/`, `lib/main.dart`, `pubspec.yaml` (nessuna dipendenza nuova serve).
- Testi UI in italiano, tono del repo (cosa + cosa fare). Niente `print`.
- Gate: `dart format lib test && flutter analyze && flutter test`; per Swift `swift build && swift test` in `mobile/brainiacplus_ios`.

## Review Focus

- Invito usato due volte (due telefoni inquadrano lo stesso QR): il secondo riceve `inviteInvalid`.
- Dispositivo scollegato mentre trasmette: il flusso si chiude subito, il telefono riceve `unknownDevice` al tentativo successivo.
- Ultimo dispositivo scollegato e nessun invito: la porta si chiude davvero (test sul server).
- Settings JSON con il vecchio `pairedDevice`: migra a un legacy che accetta ancora l'handshake v1 del telefono vecchio.
- Invito scaduto mentre il foglio è aperto: il QR si spegne e compare «Nuovo QR», mai un QR morto che sembra vivo.

---

### Task 1: Protocollo puro + fixture condivise

**Files:**
- Create: `lib/core/services/device_link/linked_device.dart`, `lib/core/services/device_link/device_link_protocol.dart`
- Modify: `lib/core/services/pairing_link.dart` (campo `invite`, `v=2`), `lib/core/services/audio_handshake.dart` (nuovi rifiuti)
- Create: `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/{pair_request,paired_reply,stream_request,v1_request,refusal,link_v2,link_v1}.json`
- Test: `test/core/services/device_link_protocol_test.dart`, `test/core/services/device_link_fixtures_test.dart`, `test/core/services/pairing_link_test.dart`

**Interfaces — Produces:**
- `enum DevicePlatform { android, ios, other }` con `static DevicePlatform byName(String?)`.
- `class LinkedDevice { String id, name, token; DevicePlatform platform; DateTime pairedAt; DateTime? lastSeenAt; bool legacy; toJson(); static LinkedDevice? fromJson(Map?); copyWith(...) }`; `static LinkedDevice fromLegacy(PairedDevice)`.
- `class PairingInvite { String code; DateTime expiresAt; bool isValidAt(DateTime now); static PairingInvite generate({DateTime? now, Random? random}) }` (TTL `pairingInviteTtl = Duration(minutes: 10)`).
- `String generateDeviceToken({Random? random})`, `String generateDeviceId({Random? random})` (8 hex).
- `sealed class LinkDecision` → `PairAccepted(String? reuseDeviceId, String name, DevicePlatform platform)`, `StreamAccepted(LinkedDevice device, String label)`, `LinkRefused(HandshakeRefusal refusal)`.
- `LinkDecision decideLink({required Object? payload, required List<LinkedDevice> devices, required PairingInvite? invite, required DateTime now, bool busy = false, bool listening = true})`.
- `HandshakeRefusal` + `inviteInvalid`, `unknownDevice`, `notListening` con i testi della spec.
- `PairingLink` + `String? invite` (null = v1 con `code`), `buildPairingLink` scrive `v=2&…&invite=` quando `invite != null`.

- [ ] Step 1: test `decideLink`: pair valido → `PairAccepted`; pair con invito scaduto/sbagliato/null → `inviteInvalid`; pair con `deviceId` noto → `reuseDeviceId` impostato; stream token giusto → `StreamAccepted` con label = `device` del payload o nome salvato; token sbagliato o id sconosciuto → `unknownDevice`; stream valido ma `listening:false` → `notListening`; formato sbagliato → `wrongFormat`; `busy` → `alreadyStreaming` (prima di tutto, come oggi); v1 `{code}` = token di un legacy → `StreamAccepted`; v1 con codice non legacy → `wrongCode`; nessun dispositivo e nessun invito → `notPaired`; payload non mappa → `malformed`.
- [ ] Step 2: test fixture: ogni file JSON in `Fixtures/` si decodifica e passa per `decideLink`/`parsePairingLink` con l'esito scritto nel campo `"expect"` della fixture.
- [ ] Step 3: run `flutter test test/core/services/device_link_protocol_test.dart test/core/services/device_link_fixtures_test.dart` → FAIL.
- [ ] Step 4: implementare; token confrontato con la stessa tecnica di `pairingCodesMatch` ma senza normalizzazione (base64url è case-sensitive).
- [ ] Step 5: run → PASS; commit `feat(device-link): v2 protocol with one-time invites and per-device tokens`.

### Task 2: Impostazioni — `linkedDevices` e migrazione

**Files:** Modify `lib/features/settings/models/extended_settings.dart`, `lib/core/services/device_pairing.dart` (`shouldUseNetworkMic`). Test: `test/features/settings/extended_settings_json_test.dart`, `test/features/settings/mic_source_test.dart`.

**Interfaces — Produces:** `ExtendedAppSettings.linkedDevices: List<LinkedDevice>` (default `const []`), `copyWith(linkedDevices: …)`; `pairedDevice` rimosso; `bool shouldUseNetworkMic(MicSource source, List<LinkedDevice> devices)`.

- [ ] Step 1: test: JSON con `pairedDevice` → un `LinkedDevice(legacy: true, token: code, platform: android)`; JSON con `linkedDevices` vince su `pairedDevice`; round trip `toJson/fromJson`; `shouldUseNetworkMic(phone, [])` false.
- [ ] Step 2: FAIL → implementare → aggiornare i chiamanti (compilazione) → PASS; commit `feat(settings): linked devices list, old paired phone migrates as legacy`.

### Task 3: `DeviceLinkServer` e `NetworkAudioSource` adattatore

**Files:** Create `lib/core/services/device_link/device_link_server.dart`; Modify `lib/core/services/network_audio_source.dart`. Test: `test/core/services/device_link_server_test.dart`, `test/core/services/network_audio_source_test.dart` (riscritto sopra il server).

**Interfaces — Produces:**
- `DeviceLinkServer({required List<InternetAddress> bindAddresses, required List<LinkedDevice> Function() devices, required PairingInvite? Function() invite, required Future<LinkedDevice> Function(PairAccepted, {required String token, required String id}) onPaired, required void Function(String deviceId, DateTime at) onSeen, int port = 9465, Duration keepAlive = 5s, DateTime Function() clock = DateTime.now})`
- `Future<bool> open()`, `Future<void> close()`, `bool get isOpen`, `int? get boundPort`, `List<String> get boundAddresses`, `Stream<String?> get clientChanges`, `String? get streamingDeviceId`, `String get label`, `void sendEvent(Map<String,Object?>)`, `void attachSink(StreamSink<List<int>>)`/`void detachSink()`, `Future<void> dropDevice(String id)` (chiude il flusso se è quel device), `Stream<LinkedDevice> get paired`.
- `NetworkAudioSource({required DeviceLinkServer server})`: `open()` = `server.open()` + `attachSink`; `close()` = `detachSink` + chiude flusso; il resto delega.

- [ ] Step 1: test server su loopback porta 0: pair completo (risposta `paired` con token 43 char, socket chiuso 1000, invito consumato, `onPaired` chiamato); secondo pair con stesso invito → `inviteInvalid`; stream senza sink → `notListening`; stream con sink → byte arrivano; `dropDevice` chiude il flusso; `sendEvent` arriva solo al dispositivo in flusso; ping libera il posto (test esistente portato). Tutti i test esistenti di `network_audio_source_test.dart` riscritti sul nuovo costruttore restano verdi.
- [ ] Step 2: FAIL → implementare → PASS; commit `refactor(voice): one link server owns the phone port, the ear attaches to it`.

### Task 4: Provider del collegamento

**Files:** Create `lib/features/devices/providers/device_link_providers.dart`; Modify `lib/features/ai_assistant/controllers/ambient_listening_provider.dart`. Test: `test/features/devices/device_link_providers_test.dart`.

**Interfaces — Produces:** `pairingInviteProvider` (`StateNotifierProvider<PairingInviteController, PairingInvite?>`: `create()`, `cancel()`, scade da solo col timer), `deviceLinkServerProvider` (`Provider<DeviceLinkServer>`), `deviceLinkPortSyncProvider` (`Provider<void>`: apre se invito o dispositivi, chiude altrimenti), `streamingDeviceProvider` (`StreamProvider<String?>` id), `lastPairedDeviceProvider` (`StreamProvider<LinkedDevice>`), `LinkedDevicesController` con `remove(String id)` e `rename` NO (YAGNI). `phoneClientProvider` legge dal server.

- [ ] Step 1: test con `ProviderContainer` e settings in memoria: `create()` apre la porta; scadenza (clock finto) → stato null e porta chiusa senza dispositivi; pair → dispositivo salvato in settings con `platform` giusta; `remove` dell'ultimo → porta chiusa.
- [ ] Step 2: FAIL → implementare → PASS; commit `feat(devices): link providers keep the port open only with an invite or a linked device`.

### Task 5: UI desktop — pannello e foglio

**Files:** Create `lib/features/devices/widgets/linked_devices_panel.dart`, `lib/features/devices/widgets/link_device_sheet.dart`, `lib/features/devices/widgets/ios_companion_status.dart` (legge `which xtool` e `swift sdk list` via `Process.run` iniettabile); Modify `lib/features/settings/screens/tabs/voice_tab.dart` (sezione telefono → pannello). Test: `test/features/devices/linked_devices_panel_test.dart`, `test/features/devices/link_device_sheet_test.dart`, `test/features/settings/voice_tab_test.dart`.

- [ ] Step 1: widget test: vuoto → testo + «Collega un telefono»; due dispositivi → due righe con icona per piattaforma, «trasmette ora» sul device in flusso, «Scollega» chiede conferma; foglio: passo 1 due schede, scelta iPhone mostra stato xtool finto; passo 2 QR con `invite=` e conto alla rovescia, invito scaduto → «Nuovo QR»; arrivo `lastPairedDevice` → passo 3 «Collegato: <nome>»; avviso «non ascolta dal telefono» con azione «Ascolta dal telefono».
- [ ] Step 2: FAIL → implementare → PASS; aggiornare `voice_tab_test` alle nuove stringhe; commit `feat(devices): link a phone in three steps, every linked device in one panel`.

### Task 6: Tappa «Il telefono» nel wizard

**Files:** Create `lib/features/onboarding/widgets/phone_step.dart`; Modify `setup_wizard_controller.dart` (`totalSteps: 5`), `setup_wizard_screen.dart`. Test: `test/features/onboarding/…` esistenti + `phone_step_test.dart`.

- [ ] Step 1: test: wizard mostra «1 / 5»; la tappa 4 ha `LinkedDevicesPanel` e «Più tardi» avanza.
- [ ] Step 2: FAIL → implementare → PASS; commit `feat(onboarding): a phone step between voice and station`.

### Task 7: Telefono Android — pair poi stream

**Files:** Modify `lib/features/phone/phone_audio_sender.dart` (`Future<PairResult?> pair({host, port, invite, deviceName, platform, deviceId})`, `start(...)` con `token`/`deviceId` opzionali), `phone_pairing_store.dart` (`deviceId`, `token`), `phone_mic_screen.dart`. Test: `test/features/phone/*`.

- [ ] Step 1: test sender contro un `DeviceLinkServer` vero su loopback: pair → token → start v2 accettato; start con solo codice legacy → v1 accettato; schermata: link v2 dal deep link → pair+stream in un passo, token salvato; refusal `unknownDevice` mostrato.
- [ ] Step 2: FAIL → implementare → PASS; commit `feat(phone): pair with the invite, stream with the device's own token`.

### Task 8: iPhone — BrainiacMic (parallelizzabile dopo Task 1)

**Files:** `mobile/brainiacplus_ios/{Package.swift,xtool.yml,README.md,Resources/Info.plist}`, `Sources/BrainiacLink/*.swift`, `Sources/BrainiacMic/*.swift`, `Tests/BrainiacLinkTests/*.swift`.

- [ ] Step 1: test Swift (XCTest) su Linux: parser link v1/v2, codifica messaggi pair/stream identica alle fixture, decodifica `paired`/rifiuti, `PCMConverter` 48 kHz Float32 → 16 kHz Int16 (lunghezza 1/3, clipping a ±32767), backoff 1,2,4…30 s.
- [ ] Step 2: `swift test` FAIL → implementare `BrainiacLink` → PASS.
- [ ] Step 3: app SwiftUI (`#if canImport(UIKit)` intorno a tutto il target app così `swift build` su Linux compila solo la libreria); README con `xtool setup` / `xtool dev`.
- [ ] Step 4: commit `feat(ios): BrainiacMic companion app, link library tested on Linux`.

### Task 9: Documentazione e gate finali

- [ ] `.claude/CLAUDE.md` → Mappa: dominio `devices`, riga su `mobile/brainiacplus_ios` e xtool; `docs/README.md` indice.
- [ ] Gate Flutter completi + Swift; commit `docs: device link v2 and the mobile roadmap in the map`.
