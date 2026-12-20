# Mobile — piano di sviluppo per le altre configurazioni dell'app

Data: 2026-10-25 · Stato: richiesto in chat in automode («continua in
automode»: niente domande, le scelte sotto sono mie e marcate come tali).
Prima tappa eseguita subito: **M1 — collegamento voce Android + iPhone e
onboarding del dispositivo**, dettagliata in
[`2026-10-25-device-link-v2-design.md`](2026-10-25-device-link-v2-design.md).

## Dove gira BrainiacPlus oggi (verificato sul repo, 2026-10-25)

| Configurazione | Stato | Cosa c'è |
|---|---|---|
| **Linux desktop** | primaria, completa | `linux/` — la plancia, l'agente, voce (whisper/piper in `~/ai`), terminale, pacchetti (apt + polkit) |
| **Android** | volto «telefono» | `android/` — `HomeFace.phone` (`lib/routes/home_for_platform.dart`): il telefono fa da microfono e altoparlante del desktop, niente plancia |
| **Windows 11** | non supportato | nessuna cartella `windows/`. WSL2 non conta: è Linux |
| **macOS** | non supportato | nessuna cartella `macos/` |
| **iPhone / iPad** | non supportato | nessuna cartella `ios/`; e `flutter build ios` richiede Xcode su un Mac |

Perché Windows e macOS non sono «una cartella da generare»: il desktop
dipende da strumenti Linux in molti punti — `pw-record` (PipeWire) per il
microfono, whisper.cpp e piper sotto `~/ai`, `apt`/`pkexec` per i
pacchetti, `bash` per terminale e ricette, `/proc` e `/sys` per le metriche
macchina, il runner GTK. Un port è un filone suo (vedi D1 sotto), non un
effetto collaterale del mobile.

## iPhone: perché un'app compagna nativa e non l'app Flutter

**xtool** (`xtool-org/xtool`, MIT, v1.23.0 del 2026-10-22, installato in
`~/.local/bin/xtool`) costruisce, firma e installa app iOS da Linux, ma
solo **pacchetti SwiftPM**. Non sa costruire un'app Flutter: il motore
Flutter per iOS si compila e si impacchetta con `xcodebuild`, che esiste
solo su macOS. Quindi, mia scelta:

- l'app Flutter resta per Linux (plancia) e Android (volto telefono);
- l'iPhone ha **BrainiacMic**, un'app compagna SwiftUI piccola, in
  `mobile/brainiacplus_ios/`, costruita con `xtool dev` e installata via
  USB. Parla **lo stesso protocollo** del telefono Android (device link v2),
  verificato da fixture JSON condivise tra test Dart e test Swift.

Requisiti una tantum che solo l'utente può soddisfare (credenziali Apple):

1. scaricare `Xcode.xip` (Xcode 27.1) da developer.apple.com col proprio
   Apple ID, nel browser;
2. `xtool setup`: login (Apple ID gratuito = certificato di 7 giorni, poi
   si reinstalla; account a pagamento = chiave API, un anno) e percorso
   dell'`.xip` — xtool ne estrae l'SDK iOS (`swift sdk list` → `darwin`).

Toolchain locale: Swift 6.4 via `swiftly` in `~/.local/share/swiftly`
(serve a xtool; i test della libreria di protocollo girano anche su Linux).

## Le tappe

Ogni tappa è un filone con la sua spec quando parte. Ordine = valore per
l'utente diviso il rischio; le tappe M dopo M1 riusano il canale del
device link, quindi M1 ne è la fondazione.

### M1 — Voce da telefono, Android e iPhone (fatto, 2026-10-25)

Device link v2: inviti monouso nel QR, un token per dispositivo, più
dispositivi collegati, il motivo vero quando il desktop non ascolta.
Onboarding del dispositivo ridisegnato (desktop: pannello «Dispositivi» e
foglio «Collega un telefono» a tre passi, tappa nuova nel wizard di primo
avvio). App iPhone BrainiacMic. Dettaglio nella spec dedicata.

### M2 — Il telefono come telecomando della chat (Android fatto, iPhone a metà — 2026-11-04)

Spec: [`2026-10-26-phone-projects-chats-design.md`](2026-10-26-phone-projects-chats-design.md) · piano a task per il dev-loop: [`../plans/2026-10-26-phone-projects-chats.md`](../plans/2026-10-26-phone-projects-chats.md).

Dal telefono si scrive al Core (non solo si parla) e si leggono le
risposte, con la conversazione vocale della sessione corrente. Stesso
socket del device link: messaggi `chat` dopo l'handshake, sempre solo verso
il dispositivo autenticato. Android nella `PhoneMicScreen` (diventa una
scheda), iPhone in BrainiacMic.

**Stato (2026-11-04):** *Android fatto*: sessione dati sul desktop e client
pinnato sul telefono, schede Voce · Progetti, elenco progetti e chat, chat in
diretta, «Nuova chat» sul PC, «Segui il PC»; dalla `PhoneMicScreen` è
sparito il pulsante verso la plancia (su un telefono non mostra niente di
utile). *iPhone*: solo il protocollo (`SessionMessages.swift`, 74 test
`swift test`); le schede SwiftUI (task 10) non si possono costruire né
verificare da qui e restano da fare dopo `xtool setup`. Dettagli e
«Esito» nella spec M2.

### M3 — Notifiche e approvazioni

Quando una run dell'agente finisce, fallisce o chiede conferma
(CommandGuard, trust MCP), il telefono collegato lo sa. Le approvazioni dal
telefono restano **sotto** le regole deterministiche: il telefono può dire
sì solo a ciò che il desktop avrebbe chiesto all'utente seduto davanti, mai
sbloccare un blocco. Push vero (FCM/APNs) escluso per scelta: tutto passa
dal socket diretto, quindi solo con l'app aperta o in background breve;
in mancanza, nessun servizio cloud in mezzo.

### M4 — Uno sguardo alla macchina

Lo stato della postazione in una schermata: CPU/RAM/GPU, coda agenti,
modello caricato, velocità (`InferenceActivity`). Sola lettura.

### M5 — Condividere verso il desktop

Dal foglio di condivisione del telefono (foto, testo, link, file) verso un
progetto o la chat del Core. Richiede il target «share» su Android
(`android/app` è locked: si chiede prima) e un'estensione di condivisione
su iOS (`xtool.yml` → `extensions`).

### S1 — Canale cifrato anche sulla rete di casa (fatto, 2026-10-25)

Spec: [`2026-10-25-device-link-tls-design.md`](2026-10-25-device-link-tls-design.md).

Oggi l'audio viaggia in `ws://`: sulla tailnet è cifrato da WireGuard, sulla
sola Wi-Fi di casa no. S1: certificato autofirmato del desktop, impronta
SHA-256 dentro il QR, `wss://` con pinning sul telefono. Va fatto prima di
M3 (le approvazioni non devono viaggiare in chiaro).

### D1 — Desktop su Windows 11 (filone a parte, non mobile)

Inventario dei punti Linux-only (sopra), uno strato `Platform*` per
microfono/voce/pacchetti/metriche, poi `flutter create --platforms=windows`.
Stima: grande. Da decidere con l'utente se serve davvero o se basta WSL2.

## Cosa NON fa questo piano

- Non porta la plancia completa sul telefono: il telefono è un'estensione
  del desktop, il cervello e i file restano sul PC.
- Nessun servizio cloud intermedio (relay, push, account): il telefono
  parla direttamente col PC, sulla LAN o sulla tailnet.
- Nessuna pubblicazione su App Store / Play Store in queste tappe.
