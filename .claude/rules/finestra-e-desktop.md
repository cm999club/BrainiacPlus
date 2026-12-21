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

# Finestra

- `lib/core/window/`.
- Su Linux la barra GTK è nascosta e la prima riga di ogni pagina è la barra
  del titolo (`app_title_bar.dart`, − □ ×, trascinamento; titolo e azioni su
  una o due righe in `title_with_actions.dart`); `window_corners.dart`
  arrotonda gli angoli, `window_chrome.dart` parla col runner
  (`brainiac/window_chrome`; guardia del runner in
  `test/linux/runner_window_chrome_test.dart`).
- La X passa dal dialogo «Chiudere BrainiacPlus?» che elenca il lavoro in
  corso (`lib/core/services/close_reminder.dart`,
  `lib/core/services/linux_window_lifecycle_service.dart`, solo Linux).
- Finestra minima 800×600 in `kMinWindowWidth/Height`, ripetuta in
  `linux/runner/my_application.cc`, `macos/Runner/MainFlutterWindow.swift` e
  `windows/runner/win32_window.cpp` (runner macOS e Windows mai provati su una
  macchina vera; li costruiscono i workflow `macos-build` e `windows-build`,
  che tengono lo zip); guardia
  `test/core/window/min_window_size_guard_test.dart`.
- Design: `docs/superpowers/specs/2026-11-06-app-title-bar-design.md`.

## Centro di controllo

- Dal 2026-12-02, `features/dashboard/control_center/`, solo Linux.
- La tray ha in cima «Centro di controllo», tre righe vive (macchina · agenti
  · motore) e poi «Mostra finestra» ed «Esci»; il clic centrale sull'icona lo
  apre subito (su GNOME il clic normale apre sempre il menu: è l'estensione a
  disegnarlo, lì non entra altro che testo).
- Il Centro è una finestra del runner senza cornice, sempre sopra, che si
  chiude quando perde il fuoco (`linux/runner/control_center.cc`), con un
  motore Flutter suo avviato con gli argomenti di un pannello staccato
  (`DetachablePanel.control`, quindi `lib/main.dart` non cambia) e nessun
  plugin.
- I due motori parlano su `brainiac/control_center`
  (`control_center_wire.dart`): l'app manda un `ControlPulse` al secondo solo
  a finestra aperta e le righe della tray ogni 5 s solo se cambiano
  (`control_center_host.dart`); il pannello (`control_center_panel.dart`)
  disegna soltanto e rimanda le azioni (`ControlAction`: ferma un compito,
  apri una pagina fra `controlCenterRoutes`, apri un progetto, esci).
- Su Wayland la finestra non si può ancorare all'icona.
- Prima di creare la vista il runner libera il contesto GL di GDK (su X11,
  senza, la finestra resta nera).
- Guardia del runner `test/linux/runner_control_center_test.dart`; PNG:
  `CONTROL_CENTER_PNG=<cartella> flutter test
  test/features/dashboard/control_center/control_center_png_test.dart`.

### Estensione GNOME

- Dal 2026-12-03, `linux/gnome-extension/brainiacplus@cm999club.com`, GNOME
  46-50; si installa con `tool/install_gnome_extension.sh`, su Wayland compare
  al rientro in sessione.
- Un'icona nostra nella barra che al clic sinistro apre il Centro sotto
  l'icona, disegnato dalla shell con l'aspetto del pannello dell'app (scelta
  dell'utente del 2026-12-04, che ha scartato lo stile RamBroom): notte con le
  stelle, tre quadranti ad anello con la traccia, riga del disco, card di
  vetro, pulsanti; anelli, tracce e sfondo sono dipinti con Cairo.
- L'estensione disegna soltanto: parole, toni e pulsanti arrivano già decisi
  da `control_center_status.dart` (`controlStatusOf`, versione
  `kControlStatusVersion`; le due fixture in `linux/gnome-extension/fixtures/`
  sono il contratto).
- Passa tutto dal bus di sessione, sulle azioni del GtkApplication
  (`linux/runner/shell_panel.cc`): `panel-status` (lo stato come JSON nello
  stato dell'azione), `panel-action`, `panel-show`.
- L'estensione tiene il nome `com.cm999club.brainiac_plus.Panel`: finché c'è,
  l'app manda lo stato ogni 2 s solo se cambia e, dal primo stato, la sua
  icona della tray si nasconde (una sola icona); tolta l'estensione la tray
  torna.
- Senza app sul bus, o con uno stato di un'altra versione, l'estensione non
  mostra niente.
- Guardia dei nomi `test/linux/runner_shell_panel_test.dart`; prova senza app:
  `gjs -m linux/gnome-extension/dev/fake_app.js <fixture>`.
- Provata su GNOME Shell 46 senza schermo; sulla 50 del PC va provata a mano.
- Dal 2026-12-07 la installa anche l'app: Impostazioni → Sistema →
  «ESTENSIONI»
  (`features/settings/widgets/system/desktop_extensions_section.dart`,
  servizio `lib/core/services/desktop/gnome_extension.dart`): il bundle la
  porta in `data/gnome-extension/<uuid>` (`linux/CMakeLists.txt`), l'app copia
  i file di `kGnomeExtensionFiles` solo nella cartella della persona (mai da
  root, mai attraverso un link), la accende con `gnome-extensions` o scrivendo
  la lista di gsettings, e toglie solo quei file.
- «Da aggiornare» è un confronto dei byte col bundle.
- Un'estensione nuova è una card in più in quella sezione.
