# Emulatore Android integrato — design

Data: 2026-10-09 · Blocco 6 della roadmap UX. Decisione presa con
l'utente: incorporato via gRPC.

## Fatti verificati

- Emulatore installato: **37.2.12.0** in `~/DEV/emulator`. AVD `Pixel_8`
  e `Pixel_8b` (immagine android-37, schermo 1080×2400).
- Il proto è nell'SDK: `~/DEV/emulator/lib/emulator_controller.proto`
  (`package android.emulation.control`). Le chiamate che servono:
  - `streamScreenshot(ImageFormat) returns (stream Image)`: i frame
    arrivano solo quando lo schermo cambia;
  - `sendTouch(TouchEvent)`, `sendMouse(MouseEvent)`,
    `sendKey(KeyboardEvent)`;
  - `getStatus(Empty) returns (EmulatorStatus)` con `booted`;
  - `setPhysicalModel` per la rotazione.
- `-grpc <porta>` ascolta **solo su 127.0.0.1**. Con `-grpc-use-token`
  ogni chiamata richiede `authorization: Bearer <token>`, letto dal file di
  scoperta `pid_<pid>.ini` in `$XDG_RUNTIME_DIR/avd/running` (lo stesso
  meccanismo di Android Studio). Questo resta coerente con la regola
  «solo loopback» del progetto.
- Dart: `grpc` 5.1.0 (dart.dev, Apache-2.0) e `protobuf` 6.1.0
  (google.dev, BSD-3). Entrambi rientrano nella regola delle dipendenze:
  una per PR.
- **`protoc` non è installato.** Serve una volta sola per generare gli stub
  Dart dal proto. Gli stub generati si committano nel repo, quindi dopo
  non serve più.
- Riferimento: la finestra «Running Devices» di Android Studio
  (`EmulatorView.kt`) fa la stessa cosa con `streamScreenshot` in RGB888
  dimensionato sulla vista e l'input via gRPC.

## Design

### Servizio globale

- `EmulatorService` a livello di app, non di progetto: uno solo per tutta
  BrainiacPlus. Il suo stato (`spento`, `avvio`, `acceso` con avd, porta
  gRPC e seriale adb, oppure `errore`) è un provider globale. Entrando in
  un altro progetto si trova l'emulatore già acceso.
- **Avvio**:
  `emulator -avd <avd> -no-window -no-audio -no-boot-anim
  -no-snapshot-save -gpu <modo> -grpc <porta libera> -grpc-use-token`.
  Si attende `getStatus().booted`, con `adb shell getprop
  sys.boot_completed` come riserva.
- **Aggancio**: se un emulatore è già in esecuzione (file di scoperta
  presente), BrainiacPlus si aggancia invece di avviarne un altro.
- **Chiusura**: spegnere dall'interfaccia ferma l'emulatore. Chiudendo
  BrainiacPlus si chiede se lasciarlo acceso. In ogni caso
  `-idle-grpc-timeout` lo spegne da solo se nessuno lo guarda più.
- **GPU**: il modo è un'impostazione, default `swiftshader`.

### Schermo e input

- `streamScreenshot` in **RGBA8888** alla larghezza del pannello (tetto
  720px), decodificato con `decodeImageFromPixels` direttamente in un
  `RawImage`. Niente PNG: costa CPU per niente.
- I frame sono «bottom-up» secondo il proto: si verifica con un frame
  reale e, se serve, si capovolgono.
- Puntatore: down, move e up diventano `sendTouch`, con coordinate scalate
  dal widget allo schermo del dispositivo. Rotella: scroll. Tastiera,
  quando il pannello ha il focus: `sendKey` con codici evdev.
- Barra del pannello: indietro, home, recenti, ruota, volume ±,
  screenshot salvato nel progetto, spegni. In più la scelta dell'AVD
  quando è spento.

### Dove si vede

- **Pannello «Emulatore»** nella pagina progetto, con i tre stati del
  blocco 5a (fissato, fluttuante, finestra). È lo stesso emulatore in ogni
  progetto.
- **Chip nella barra in alto** della plancia e dei progetti: «Pixel_8 ●
  acceso». Un tocco apre il pannello.
- **Selettore dispositivo** (blocco 5c): l'emulatore integrato compare tra
  i target Android. «Avvia» con Android usa `-d emulator-<porta>`.

### Dipendenze e generazione

1. PR: `protobuf` (google.dev, BSD-3).
2. PR: `grpc` (dart.dev, Apache-2.0).
3. Stub generati da `emulator_controller.proto` e `empty.proto` in
   `lib/core/emulator/gen/`, committati, rigenerabili con uno script in
   `tool/`.

## Decisioni dell'utente (2026-10-09)

1. **`protoc`**: lo installa l'utente con `sudo apt install
   protobuf-compiler`. Gli stub si generano una volta e si committano.
2. **GPU dell'emulatore**: è un'impostazione, con default **`swiftshader`**
   (CPU). La R9700 resta ai modelli; `host` si sceglie da Impostazioni
   quando non si stanno usando.

## Test

- Parsing del file di scoperta e scelta di una porta libera.
- Macchina a stati del servizio: avvio, boot completato, aggancio a uno
  già acceso, errore se l'eseguibile manca.
- Conversione delle coordinate dal widget allo schermo, con rotazione.
- Decodifica di un frame RGBA finto, compreso l'eventuale capovolgimento.
- Il widget con un client gRPC finto: frame mostrato, tap tradotto in
  `sendTouch`.
- Dal vivo: avviare Pixel_8 da rete7, vedere la home, toccare un'icona,
  entrare in un altro progetto e trovarlo acceso; «Avvia» Android ci
  installa l'app.

## Cambio in corsa (2026-10-09)

**Niente `protoc` e niente codice generato.** I messaggi usati sono cinque:
`ImageFormat`, `Image`, `TouchEvent`, `KeyboardEvent` ed `Empty`. Sono
codificati a mano in `lib/core/emulator/emulator_wire.dart`, con i numeri di
campo presi dal proto dell'SDK e fissati da test byte per byte. L'unica
dipendenza nuova è `grpc` (dart.dev, Apache-2.0); la 4.1.0, perché la 5.x
chiede vincoli che il progetto non ha ancora. L'`apt install
protobuf-compiler` non serve più.

Verificato sull'emulatore vero:
- lo scaling vale solo se si passano larghezza **e** altezza;
- i pixel arrivano dall'alto in basso, nonostante il commento del proto;
- un tocco nel pannello ha aperto Chrome, e Home è tornato al launcher.
