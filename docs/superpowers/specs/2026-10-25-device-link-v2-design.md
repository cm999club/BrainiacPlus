# M1 — Device link v2: voce da Android e iPhone, onboarding del dispositivo

Data: 2026-10-25 · Stato: automode (scelte mie, marcate) · Roadmap:
[`2026-10-25-mobile-roadmap-design.md`](2026-10-25-mobile-roadmap-design.md)

## Intento

Collegare un telefono al PC deve essere: apro «Collega un telefono», scelgo
Android o iPhone, inquadro il QR, parlo. Oggi funziona solo per **un**
Android, con un codice che è insieme invito e password per sempre, e la
porta si apre solo se l'orecchio è già acceso con sorgente «telefono»:
altrimenti il telefono dice «non raggiungibile» e la causa vera resta
nascosta.

## Stato attuale (verificato sul codice)

- `NetworkAudioSource` (`lib/core/services/network_audio_source.dart`):
  server WebSocket su `:9465`, bind solo su indirizzi precisi (LAN, tailnet,
  loopback), esiste solo dentro `ambientListenerProvider` quando
  `micSource == phone` e c'è un `pairedDevice`; la porta si apre quando
  parte l'orecchio. Un flusso alla volta, ping ogni 5 s, eventi JSON di
  ritorno `state`/`heard`/`reply`.
- Handshake v1 (`audio_handshake.dart`): primo frame testo
  `{code, device, rate:16000, channels:1, format:"s16le"}`; risposta
  `{ok:true}` o `{ok:false, reason}`.
- Un solo `PairedDevice {name, code, pairedAt}` nelle impostazioni. Il
  codice (8 caratteri, ~40 bit) sta nel QR `brainiacmic://pair?host&port&code&alt…`
  ed è la credenziale permanente.
- UI: sezione «Il telefono come microfono» in Impostazioni → Voce
  (`voice_tab.dart`, ~250 righe dentro un file da 1529). Il wizard di
  primo avvio (identità, cervello, voce, postazione) non parla di telefoni.
- Telefono Android: `PhoneMicScreen` + `PhoneAudioSender` +
  `PhonePairingStore` (salva host, porta, codice, alternative).

## Obiettivi

1. **Più dispositivi**: Android e iPhone insieme, ognuno col suo nome,
   piattaforma, ultimo contatto, revocabile da solo.
2. **Invito ≠ credenziale**: il QR porta un invito monouso che scade; il
   dispositivo riceve in cambio un token suo (128 bit casuali). Una foto
   del QR vista ieri non apre niente oggi.
3. **Il motivo vero**: se il desktop non sta ascoltando dal telefono, il
   telefono lo dice con le parole giuste («l'orecchio del computer è
   spento») invece di «non raggiungibile».
4. **Onboarding in tre passi** sul desktop (scelta piattaforma → QR con
   conto alla rovescia → «Collegato: Pixel 8»), uguale nel wizard di primo
   avvio e nelle impostazioni.
5. **iPhone**: app compagna BrainiacMic (SwiftUI, xtool), stesso protocollo.
6. **Compatibilità**: un Android con la vecchia app e il vecchio codice
   continua a funzionare dopo l'aggiornamento del desktop.

**2026-11-22:** il 6 non vale più: il desktop rifiuta il codice v1 (vedi
«Protocollo v2»), e il telefono di prima si ricollega col QR.

Non-obiettivi: cifratura `wss://` (S1 della roadmap), chat/notifiche dal
telefono (M2/M3), modifiche native Android (`android/app/` è locked: il
deep link `brainiacmic://` esistente basta), Flutter su iOS.

Anti-obiettivi (fallimento anche se «funziona»): una porta aperta senza
nessun consenso dato; un telefono che dice «in ascolto» mentre il desktop
scarta l'audio; un QR che resta valido per sempre.

## Protocollo v2

Trasporto invariato: WebSocket in chiaro su `:9465`, stessi bind. Primo
frame testo = handshake. Fixture condivise in
`mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/*.json`, lette
sia dai test Swift sia da `test/core/services/device_link_fixtures_test.dart`.

**Link del QR** (scelta mia: stesso schema, così il deep link Android
esistente lo apre senza toccare `android/app`):

```
brainiacmic://pair?v=2&host=100.101.102.103&port=9465&invite=ABCD2345&alt=192.168.1.20:9465
```

Un link con `code=` e senza `invite=` è v1 e resta leggibile.

**Appaiamento** (telefono → desktop):

```json
{"v":2,"type":"pair","invite":"ABCD2345","device":"iPhone di Genna","platform":"ios","deviceId":null}
```

Risposta e chiusura normale del socket (1000):

```json
{"ok":true,"type":"paired","deviceId":"7f3a9c1e","token":"<43 caratteri base64url>","desktop":"workstation"}
```

`deviceId` presente e noto = ri-appaiamento dello stesso telefono: si
rinnova il token, non si crea un doppione.

**Trasmissione**:

```json
{"v":2,"type":"stream","deviceId":"7f3a9c1e","token":"…","device":"iPhone di Genna","rate":16000,"channels":1,"format":"s16le"}
```

Risposta `{"ok":true}` poi frame binari PCM come in v1; eventi di ritorno
invariati (`state`, `heard`, `reply`).

**v1** (`{code, device, rate, channels, format}` senza `v`) è accettato
solo se `code` coincide col token di un dispositivo `legacy` (migrato dal
vecchio `pairedDevice`).

**2026-11-22:** non più. Il desktop rifiuta ogni v1 (né `v` né `type`) con
`wrongCode`, anche col codice giusto di un legacy: viaggiava senza
l'impronta del computer ed era insieme invito e password, e dal 1c676133
le app dei telefoni non lo mandano.

**Rifiuti** (vocabolario chiuso, testo italiano per chi tiene il
telefono): `notPaired`, `wrongCode`, `wrongFormat`, `malformed`,
`alreadyStreaming` (esistenti) + `inviteInvalid` («invito scaduto o già
usato: genera un nuovo QR sul computer»), `unknownDevice` («questo
telefono è stato scollegato dal computer: collegalo di nuovo»),
`notListening` («il computer non sta ascoltando dal telefono: in
Impostazioni → Voce accendi l'orecchio e scegli "telefono"»). Confronti dei
segreti a tempo costante (`pairingCodesMatch` per l'invito, equivalente
per il token).

## Architettura desktop

- **`LinkedDevice`** (`lib/core/services/device_link/linked_device.dart`,
  Dart puro): `id`, `name`, `platform` (`android|ios|other`), `token`,
  `pairedAt`, `lastSeenAt?`, `legacy`. In `ExtendedAppSettings` diventa
  `linkedDevices: List<LinkedDevice>`; il JSON vecchio `pairedDevice` si
  migra in un `LinkedDevice(legacy: true, token: code, platform: android)`.
- **`PairingInvite`**: codice 8 caratteri (alfabeto esistente), scadenza
  10 minuti, monouso, **solo in memoria** (un riavvio lo annulla).
- **`decideLink`** (`device_link_protocol.dart`, puro): prende payload,
  dispositivi, invito, `busy`, `listening` → `LinkDecision` (accetta pair /
  accetta stream / rifiuta col motivo). Tutto il «no» è enumerabile in un
  test, come oggi `decideHandshake`.
- **`DeviceLinkServer`** (`device_link_server.dart`): possiede la porta.
  Aperto **se e solo se** c'è un invito pendente **oppure** almeno un
  dispositivo collegato (scelta mia: il consenso è il collegamento, non
  l'orecchio acceso — è ciò che permette di dire `notListening` invece di
  un connection refused, ed è la base di M2). Gestisce pair (salva il
  dispositivo via callback, consuma l'invito) e stream (accettato solo con
  un *sink* audio attaccato). Espone `clientChanges`, `sendEvent`,
  `streamingDeviceId`.
- **`NetworkAudioSource`** diventa un adattatore sottile: `open()` attacca
  il sink al server, `close()` lo stacca e chiude il flusso in corso.
  L'orecchio continua a vederlo come un `AudioSource` qualunque.
- Provider in `lib/features/devices/providers/device_link_providers.dart`:
  `pairingInviteProvider` (StateNotifier: crea/annulla/consuma, timer di
  scadenza), `deviceLinkServerProvider` (apre/chiude la porta secondo la
  regola sopra, rilegge i bind da `audioBindAddressesProvider`),
  `linkedDevicesProvider`, `streamingDeviceProvider`.
  `ambientListenerProvider` usa il server condiviso.
  `shouldUseNetworkMic(source, devices)` = `phone` e almeno un dispositivo.

**2026-11-22:** una riga legacy resta in `linkedDevices` finché la persona
non la scollega, ma non conta: coi soli legacy e nessun invito la porta
resta chiusa e un handshake ha `notPaired`, e `shouldUseNetworkMic` vuole
un dispositivo che si colleghi (`linkable` di `LinkableDevices`, in
`linked_device.dart`).

## UI desktop (nuovo dominio `lib/features/devices/`)

- **`LinkedDevicesPanel`**: elenco dei dispositivi (icona piattaforma,
  nome, «trasmette ora» con puntino vivo, «visto 5 min fa», «vecchio
  collegamento» per i legacy), azione «Scollega» con conferma per riga, e
  «Collega un telefono» come azione principale. Vuoto: una riga che dice
  cosa si ottiene («parlargli da un'altra stanza»), più il pulsante.
- **`LinkDeviceSheet`** (dialog a tre passi, larghezza umana ≤ 560 px):
  1. **Che telefono?** — due schede Android / iPhone. Ognuna dice come
     avere l'app: Android «Installa BrainiacPlus sul telefono (APK)»;
     iPhone «BrainiacMic, installata da questo computer con xtool via
     cavo» con il comando copiabile e lo stato di xtool (installato o no,
     SDK presente o no) letto davvero.
  2. **Inquadra il QR** — QR grande, conto alla rovescia «valido ancora
     9:41», chip di portata (Tailscale ovunque / solo rete di casa),
     codice e indirizzo per l'inserimento a mano, «Nuovo QR» quando scade.
     Avviso se l'orecchio non ascolta dal telefono, con l'azione che lo
     sistema («Ascolta dal telefono»: sorgente → telefono e orecchio
     acceso) — esplicita, mai automatica.
  3. **Collegato** — compare da solo quando arriva il `pair`: «Collegato:
     iPhone di Genna», poi «Prova: di' "Brainiac, che ore sono?"» e il
     puntino che si accende al primo flusso.
- **Impostazioni → Voce**: la sezione del telefono usa
  `LinkedDevicesPanel` + la scelta della sorgente (radio esistente).
- **Wizard di primo avvio**: tappa nuova «Il telefono» tra voce e
  postazione (5 tappe), con il pannello e «Più tardi».

## Telefono Android (Flutter, `lib/features/phone/`)

- `parsePairingLink` legge v2 (`invite`) e v1 (`code`).
- `PhoneAudioSender.pair(...)` → `{deviceId, token}`; `start(...)` manda
  lo stream v2 se ha un token, v1 se ha solo un codice vecchio.
- `SavedPairing` ricorda anche `deviceId` e `token`; QR scansionato =
  pair poi stream, in un tocco come oggi.
- Il campo manuale «Codice» accetta l'invito (pair) quando non c'è token.

**2026-11-22:** niente più v1: senza token e impronta il telefono non
trasmette e chiede di ricollegarlo col QR (1c676133).

## iPhone — BrainiacMic (`mobile/brainiacplus_ios/`)

- Pacchetto SwiftPM (`swift-tools-version: 6.0`, iOS 17) con:
  - **`BrainiacLink`** — Foundation pura, compila e si testa su Linux:
    parser del link, messaggi Codable, decisione di risposta, conversione
    PCM Float32 → Int16 16 kHz mono (decimazione con media), backoff di
    riconnessione, registro della conversazione.
  - **`BrainiacMic`** — app SwiftUI (prodotto in `xtool.yml`): scanner QR
    (AVFoundation, metadata `qr`), deep link `brainiacmic://` (`onOpenURL`),
    microfono (`AVAudioEngine` + `AVAudioConverter` a 16 kHz), socket
    `URLSessionWebSocketTask`, voce delle risposte (`AVSpeechSynthesizer`,
    it-IT) con microfono zittito mentre parla, schermo sempre acceso
    durante la trasmissione, Keychain per il token.
  - `Info.plist`: `NSMicrophoneUsageDescription`, `NSCameraUsageDescription`,
    `NSLocalNetworkUsageDescription`, `NSAppTransportSecurity →
    NSAllowsLocalNetworking`, `CFBundleURLTypes` per `brainiacmic`.
- Verifica: `swift build` + `swift test` del modulo `BrainiacLink` su
  Linux (incluse le fixture condivise). Il target app usa framework Apple
  e si compila solo con l'SDK iOS: **non verificabile qui finché l'utente
  non fa `xtool setup`**; da dichiarare, non da nascondere.

## Lasciato al builder

Testi esatti dei messaggi (tono del repo: dire il cosa e il cosa-fare),
layout fine del foglio, nomi dei file di test. Le fixture JSON sono la
fonte di verità del protocollo: se un test Dart e uno Swift divergono, ha
ragione la fixture.

## Esito (2026-10-25)

Costruito come sopra sul branch `claude/mobile-dev-plan-onboarding-f03858`;
gate verdi (Flutter 10556 test, analyze pulito; `swift test` 44 casi). Cosa
è cambiato rispetto alla spec, dopo la revisione indipendente del branch:

- **Link da fuori non partono da soli.** Un `brainiacmic://` può arrivare
  da una pagina web: su Android compila i campi e aspetta «Trasmetti»
  (lo scanner dentro l'app collega ancora in un tocco); su iPhone chiede
  «Collegare questo iPhone?». Il token Android è legato agli indirizzi del
  computer che l'ha dato (`tokenHosts`) e non va mai altrove.
- **iPhone rifiuta i QR v1**: non li ha mai parlati, e seguirli
  sostituiva il token nel Portachiavi.
- **Il server chiude anche i socket già aperti**, scarta chi tace 5 s e
  risponde «occupato» solo dopo una credenziale valida.
- **Invito speso prima del salvataggio, ritirato dopo** (ritirarlo prima
  chiudeva la porta a metà appaiamento).

Aperti:

- App iPhone **mai compilata**: serve `xtool setup` (Apple ID dell'utente,
  Xcode.xip scaricato a mano), poi `xtool dev` col cavo.
- Il token Android sta nelle SharedPreferences, incluse nell'Auto Backup:
  escluderlo vuol dire toccare `android/app` (locked), chiedere prima.
- `ws://` in chiaro sulla sola Wi-Fi di casa: S1 della roadmap.
- Nessuna prova dal vivo telefono ↔ desktop in questa sessione (niente
  telefono collegato): i test girano su loopback con socket veri.
