---
paths:
  - "lib/core/{browser,webview}/**"
  - "lib/features/ai_assistant/services/{browser,webview}*.dart"
  - "lib/features/ai_assistant/widgets/**/*browser*"
  - "lib/features/settings/widgets/ai/browser_section.dart"
  - "linux/runner/browser_logins*"
---

# Browser

L'agente della chat legge e usa pagine web in tre posti: la finestra di
BrainiacPlus, il Chrome di tutti i giorni, il Chrome di BrainiacPlus. Codice
in `lib/core/{browser,webview}/`, strumento in
`features/ai_assistant/services/browser_tool.dart`.

## Da non rompere

- La scelta del posto sta in `~/.brainiac/browser.json`, mai nel progetto.
- `click` e `type` mostrano il puntatore; i controlli e un Invio che invia
  chiedono conferma in card; mai scrivere nei campi segreti
  (`browser_interaction.dart`).
- Una run di soli `click`/`type` **ha cambiato qualcosa** (`isChangingCall`).
- La finestra dell'app naviga da sola solo su http/https.
- I valori dei cookie importati da Chrome non passano mai da Dart: li decifra
  il runner.
- La pagina si legge compatta in un isolate col tetto di 10 s: input ostile,
  niente letture sul thread della UI.
- Scelte dell'utente: nessun sito bloccato, e in futuro il browser anche in
  background. Oggi è **solo nella chat**.

## I tre posti (card «Dove lavoro?», `browser_choice_card.dart`)

| Posto | Come si guida | Da sapere |
|---|---|---|
| Finestra di BrainiacPlus (scelta dell'utente, 2026-12-04) | WebKitGTK di `desktop_webview_window`, motore `webview` (`webview_browser.dart`), senza MCP | uno script entra in ogni documento prima di quelli della pagina (`agent_page_runtime.dart`) |
| Chrome di tutti i giorni (`everyday_chrome.dart`) | WebSocket di `DevToolsActivePort` (`--cdp-endpoint`, `--wsEndpoint`), niente `/json/*` | la persona accende il debug da `chrome://inspect/#remote-debugging` (Chrome ≥ 144) e Chrome chiede il permesso ogni volta; il profilo **non** restringe, è tutto il Chrome aperto |
| Chrome di BrainiacPlus (`dedicated_chrome.dart`) | CDP, porta scelta da Chrome | profilo in `~/.brainiac/browser/<profilo>` |

- Motore dei due Chrome a scelta in Impostazioni
  (`widgets/ai/browser_section.dart`): `@playwright/mcp` o Chrome DevTools MCP.
- Dei profili di Chrome si leggono solo nome, email, immagine e colore, da
  `Local State`. Le tessere della card sono i gruppi di `InteractionQuestion`
  (`interaction_option_grid.dart`).
- Azioni: `open|read|back|tabs` (`kBrowserReadActions`), `click|type`
  (`kBrowserWriteActions`).
- Lettura: `compact_page.dart`, tetto in `browser_job.dart`.

## La finestra dell'app

- Cookie in `cookies.sqlite`, localStorage e IndexedDB nella cartella dati
  dell'app, cache in `~/.cache/<id dell'app>`. Dentro `run` sono tutti coperti,
  come `~/.config/google-chrome`, `~/.config/chromium` e
  `~/.brainiac/browser`: niente `DevToolsActivePort`, cookie né password.
- La aprono anche gli Artefatti HTML, con «Apri nella finestra».
- Il globo in testata (`chat_browser_button.dart`) la apre a metà schermo
  accanto all'app (`tileWithBrowser` nel runner, solo su finestre di questo
  processo; su Wayland solo le misure).
- «Importa gli accessi da Chrome» (`chrome_logins.dart` +
  `linux/runner/browser_logins.cc`): solo i siti scelti, da una copia privata
  del database (valori `v10`/`v11`); chiave dal portachiavi GNOME via
  libsecret, KWallet no.
- Per compilare: `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`,
  `libsecret-1-dev`, `libgcrypt20-dev`.

## Sistemi

- **Linux**: tutti e tre. La finestra dell'app è la prima riga della card.
- **macOS e Windows**: niente finestra dell'app (`appWebviewSupported`) né
  import degli accessi. I percorsi dei Chrome ci sono, mai provati su macchine
  vere.

## Stato

- Il Chrome di tutti i giorni è provato con un Chromium finto: il permesso
  vero di Chrome si prova sulla workstation.
- PinchTab, profili paralleli e background: spec approvate (2026-11-22),
  niente codice.

## Prove

- `test/core/browser/`; `hostile_input_timing_test.dart` per l'input ostile.
- Dal vivo: `BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-11-18-browser-integrato-design.md`,
  `2026-12-04-app-webview-design.md`,
  `2026-12-05-browser-beside-chat-design.md`,
  `2026-12-06-chrome-logins-design.md`.
