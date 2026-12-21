---
paths:
  - "lib/core/{browser,webview}/**"
  - "lib/features/ai_assistant/services/{browser,webview}*.dart"
  - "lib/features/ai_assistant/widgets/**/*browser*"
  - "lib/features/settings/widgets/ai/browser_section.dart"
  - "linux/runner/browser_logins*"
---

# Browser

- `lib/core/browser/` Dart puro, strumento in
  `features/ai_assistant/services/browser_tool.dart`.
- L'agente guida un Chrome vero oppure, dal 2026-12-04 (scelta dell'utente),
  **la finestra di BrainiacPlus**: una finestra WebKitGTK a parte del plugin
  `desktop_webview_window` (`lib/core/webview/`, motore `webview` in
  `webview_browser.dart`, senza MCP), guidata da uno script messo in ogni
  documento prima di quelli della pagina (`agent_page_runtime.dart`: prende le
  funzioni del DOM all'inizio, si appende a `window` non sostituibile); da
  sola naviga solo su http/https; i cookie in `cookies.sqlite` della cartella
  dei dati dell'app (coperto da `/dev/null` dentro `run`), localStorage e
  IndexedDB nella cartella dei dati dell'app (tmpfs dentro `run`), cache in
  `~/.cache/<id dell'app>` (idem).
- Su Linux è la prima riga della card e gli Artefatti HTML hanno «Apri nella
  finestra»; il globo nella testata della chat (`chat_browser_button.dart`) la
  apre, e ogni finestra web nuova si mette a metà schermo accanto all'app
  (runner `tileWithBrowser`, solo un `GtkWindow*` di questo processo; su
  Wayland solo le misure; spec `2026-12-05-browser-beside-chat-design.md`).
- Dal menu del globo «Importa gli accessi da Chrome» copia nella finestra i
  cookie dei siti scelti dalla persona (`chrome_logins.dart` legge il database
  dei cookie di Chrome in una copia privata; i valori cifrati `v10`/`v11` li
  decifra il runner, `browser_logins.cc`, con la chiave del portachiavi GNOME
  via libsecret: il valore non passa mai da Dart; KWallet no; spec
  `2026-12-06-chrome-logins-design.md`); compilare chiede
  `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`, `libsecret-1-dev` e
  `libgcrypt20-dev`.
- Design: `docs/superpowers/specs/2026-12-04-app-webview-design.md`.
- La card «Dove lavoro?» (`browser_choice_card.dart`, tessere per tipo con
  colore e avatar: i gruppi di `InteractionQuestion` disegnati da
  `interaction_option_grid.dart`) sceglie fra la finestra, il Chrome di tutti
  i giorni (un profilo letto da `Local State`, solo nome/email, immagine
  dell'account e colore) e il Chrome di BrainiacPlus
  (`~/.brainiac/browser/<profilo>`, porta di debug scelta da Chrome in
  `DevToolsActivePort`); la scelta sta in `~/.brainiac/browser.json`, mai nel
  progetto.
- Nessun sito bloccato e, per scelta dell'utente, il browser sarà permesso
  anche in background.
- Solo nella chat; motore a scelta in Impostazioni
  (`widgets/ai/browser_section.dart`): `@playwright/mcp` o Chrome DevTools
  MCP, entrambi via CDP.
- Azioni `open|read|back|tabs` (`kBrowserReadActions`) e `click|type`
  (`kBrowserWriteActions`, `browser_interaction.dart`: puntatore visibile,
  conferma in card per i controlli e per un Invio che invia, mai nei campi
  segreti); una run di soli `click`/`type` ha cambiato qualcosa
  (`isChangingCall`).
- La pagina si legge compatta (`compact_page.dart`) in un isolate col tetto di
  10 s (`browser_job.dart`).
- Il Chrome di tutti i giorni (F1.5, `everyday_chrome.dart`,
  `kEverydayChromeReady`): la persona accende il debug remoto da
  `chrome://inspect/#remote-debugging` (Chrome ≥ 144), Chrome scrive porta e
  WebSocket in `DevToolsActivePort` della sua cartella e chiede il permesso a
  ogni collegamento; i due motori ci vanno col WebSocket (`--cdp-endpoint`,
  `--wsEndpoint`), niente `/json/*`.
- Il profilo della card non restringe: è tutto il Chrome aperto.
- Provato nel cloud con un Chromium finto; il permesso di Chrome si prova
  sulla workstation.
- Dentro `run` le cartelle dei Chrome (`~/.config/google-chrome`,
  `~/.config/chromium`, `~/.brainiac/browser`) sono tmpfs: niente
  `DevToolsActivePort`, cookie né password salvate.
- PinchTab, profili paralleli e background hanno spec approvate (2026-11-22) e
  niente codice.
- Dal vivo: `BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`.
- Design: `docs/superpowers/specs/2026-11-18-browser-integrato-design.md`.
