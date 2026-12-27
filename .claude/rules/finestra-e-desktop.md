---
paths:
  - "lib/core/window/**"
  - "lib/core/services/{linux_window_lifecycle_service,close_reminder,linux_desktop_integration}.dart"
  - "lib/core/services/desktop/**"
  - "lib/features/dashboard/control_center/**"
  - "lib/features/settings/widgets/system/desktop_extensions_section.dart"
  - "linux/runner/**"
  - "linux/gnome-extension/**"
  - "macos/Runner/**"
  - "windows/runner/**"
---

# Finestra, centro di controllo, estensione GNOME

La cornice dell'app, cosa succede alla chiusura, la tray, il Centro di
controllo e l'icona nella barra di GNOME. Codice in `lib/core/window/`,
`lib/features/dashboard/control_center/`, `linux/runner/`,
`linux/gnome-extension/`.

## Da non rompere

- I nomi parlati fra Dart, runner ed estensione cambiano **insieme**: canali
  `brainiac/window_chrome` e `brainiac/control_center`, azioni `panel-status`,
  `panel-action`, `panel-show`, nome sul bus
  `com.cm999club.brainiac_plus.Panel`. Li fissano le guardie in `test/linux/`.
- La finestra minima è 800×600 (`kMinWindowWidth/Height`), ripetuta in
  `linux/runner/my_application.cc`, `macos/Runner/MainFlutterWindow.swift` e
  `windows/runner/win32_window.cpp`: si cambia in tutti e quattro i posti.
- Pannello ed estensione **disegnano soltanto**: parole, toni e pulsanti
  arrivano già decisi da `controlStatusOf` (`control_center_status.dart`).
- Una modifica alla forma dello stato alza `kControlStatusVersion` e aggiorna
  le due fixture in `linux/gnome-extension/fixtures/`, che sono il contratto.
- Prima di creare la vista del Centro il runner libera il contesto GL di GDK:
  senza, su X11 la finestra resta nera.
- L'estensione si installa solo nella cartella della persona, mai da root, mai
  attraverso un link; si tolgono solo i file di `kGnomeExtensionFiles`.
- `linux/runner/frame_watchdog.cc` resta: su X11 GTK non disegna più niente
  finché GNOME non conferma l'ultimo fotogramma, e GNOME può perdere la
  conferma (27/12/2026, GNOME 50.1: finestra ferma, app viva). Dopo circa due
  secondi il runner la manda da sé. I tempi del fotogramma non bastano a
  capirlo: arrivano anche senza la conferma.
- X11 è una scelta (`backendPrefix` in `linux_desktop_integration.dart`): su
  Wayland nessun agente può vedere né guidare la finestra.

## Barra del titolo

- La prima riga di ogni pagina è la barra del titolo (`app_title_bar.dart`;
  titolo e azioni su una o due righe in `title_with_actions.dart`);
  `window_corners.dart` arrotonda gli angoli, `window_chrome.dart` parla col
  runner.

## Chiusura

- La X passa prima da `LeaveGuards` (modifiche non salvate), poi dal dialogo
  «Chiudere BrainiacPlus?» (`close_app_dialog.dart`, elenco da
  `core/services/close_reminder.dart`,
  `core/services/linux_window_lifecycle_service.dart`): lavoro in corso,
  telefoni collegati, client del gateway visti negli ultimi 10 minuti e, se
  c'è, «Aggiorna e riavvia» (`aggiornamenti.md`).

## Centro di controllo

- La tray ha «Centro di controllo», tre righe vive (macchina · agenti ·
  motore), «Mostra finestra» ed «Esci». Su GNOME il clic normale apre sempre
  quel menu; il clic centrale apre il Centro.
- È una finestra del runner (`linux/runner/control_center.cc`) senza cornice,
  sempre sopra, che si chiude quando perde il fuoco. Ha un motore Flutter suo,
  avviato come pannello staccato (`DetachablePanel.control`, così
  `lib/main.dart` non cambia) e senza plugin.
- `control_center_host.dart` manda un `ControlPulse` al secondo solo a finestra
  aperta, e le righe della tray ogni 5 s solo se cambiano;
  `control_center_panel.dart` rimanda le azioni (`ControlAction`, pagine solo
  fra `controlCenterRoutes`). Il protocollo fra i due motori è
  `control_center_wire.dart`.
- Su Wayland la finestra non si può ancorare all'icona.

## Estensione GNOME (46-50)

- `linux/gnome-extension/brainiacplus@cm999club.com`: un'icona nostra che al
  clic apre il Centro disegnato dalla shell con Cairo, con l'aspetto del
  pannello dell'app (scelta dell'utente, 2026-12-04, che ha scartato lo stile
  RamBroom).
- Passa dal bus di sessione, sulle azioni del GtkApplication
  (`linux/runner/shell_panel.cc`). Finché l'estensione tiene il suo nome, l'app
  manda lo stato ogni 2 s solo se cambia e nasconde la sua icona della tray;
  tolta l'estensione, la tray torna.
- Senza app sul bus, o con uno stato di un'altra versione, non mostra niente.
- Si installa da Impostazioni → Sistema → «ESTENSIONI»
  (`desktop_extensions_section.dart`,
  `core/services/desktop/gnome_extension.dart`; il bundle la porta in
  `data/gnome-extension/<uuid>`) o con `tool/install_gnome_extension.sh`. Su
  Wayland compare al rientro in sessione. «Da aggiornare» è un confronto dei
  byte col bundle.
- Un'estensione nuova è una card in più in quella sezione.

## Sistemi

| | Linux | macOS | Windows |
|---|---|---|---|
| Barra del titolo | disegnata dall'app (− □ ×), GTK nascosta | trasparente, coi pulsanti di sistema: l'app lascia lo spazio (`nativeControlsInset`) | quella di sistema |
| Dialogo di chiusura, tray, Centro, estensione | sì | no | no |
| Provata su macchina vera | sì | aperta su un Mac M1; i ritocchi successivi solo sul runner | mai, solo sul runner |

- I workflow `macos-build` e `windows-build` costruiscono i runner e tengono lo
  zip.
- L'estensione è provata su GNOME Shell 46 senza schermo; sulla 50 del PC va
  provata a mano.

## Prove

- `test/linux/runner_{window_chrome,control_center,shell_panel}_test.dart`,
  `test/core/window/min_window_size_guard_test.dart`.
- PNG del Centro: `CONTROL_CENTER_PNG=<cartella> flutter test
  test/features/dashboard/control_center/control_center_png_test.dart`.
- Estensione senza app: `gjs -m linux/gnome-extension/dev/fake_app.js
  <fixture>`.

## Perché

- `docs/superpowers/specs/2026-11-06-app-title-bar-design.md`.
