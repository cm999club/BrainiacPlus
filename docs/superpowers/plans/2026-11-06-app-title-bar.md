# Piano — barra del titolo dell'app

Spec: `docs/superpowers/specs/2026-11-06-app-title-bar-design.md`.
Branch: `feat/app-title-bar`, da main locale.

1. **Runner**. In `my_application.cc`: titlebar vuoto mai mostrato al posto
   del `GtkHeaderBar`, titolo «BrainiacPlus»; canale `brainiac/window_chrome`
   (`state`, `startDrag`, `minimize`, `toggleMaximize`, `close`); emission
   hook su `button-press-event` per l'ultima pressione; `window-state-event`
   → `maximizedChanged`. Guardia `test/linux/runner_window_chrome_test.dart`.
2. **Stato Dart**. `lib/core/window/window_chrome.dart`: `WindowChromeState`,
   `WindowChromeChannel` (iniettabile), `windowChromeProvider`.
3. **Barra**. `lib/core/window/app_title_bar.dart`: `AppTitleBar`,
   `WindowControls`. Widget test in `test/core/window/app_title_bar_test.dart`.
4. **Pagina del progetto**. `_header` e `_actionBar` diventano una riga sopra
   i 1100 px; sotto, due righe come prima.
5. **Altre pagine**. `AppTitleBar` attorno all'intestazione di: plancia
   (`DashboardTopBar`), impostazioni, pagine con `PageNavCluster`, pagine
   generiche di `route_generator.dart`, primo avvio, automazioni. Guardia
   `test/core/window/app_title_bar_guard_test.dart`.
6. **Gate**: `dart format lib test && flutter analyze && flutter test`;
   `flutter build linux --debug`; screenshot dell'app vera con `xwd`
   (la barra vive nel runner: un PNG da widget test non mostrerebbe che GTK
   ha davvero tolto la sua fascia).
7. Commit sul branch. Niente merge, niente push.
