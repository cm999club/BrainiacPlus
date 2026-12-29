---
paths:
  - "lib/core/{browser,webview}/**"
  - "lib/features/ai_assistant/services/{browser,webview}*.dart"
  - "lib/features/ai_assistant/widgets/**/*browser*"
  - "lib/features/settings/widgets/ai/browser_section.dart"
  - "linux/runner/browser_logins*"
  - "lib/core/network/**"
  - "**/network_state.*"
  - "**/NetworkState.swift"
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
- Le credenziali non si chiedono **mai** in chat. Accesso, codice, captcha e
  pagamento li fa la persona nel browser, col passaggio di controllo; quello
  che scrive dal telefono va solo alla pagina, mai nella conversazione, nel
  registro o al modello (`remote_browser.dart`).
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
  (`kBrowserWriteActions`), `handoff`.
- Lettura: `compact_page.dart`, tetto in `browser_job.dart`.

## Passaggio di controllo (`handoff`, dal 2026-12-27)

- L'agente dice perché, la run si ferma su una card «Tocca a te» e riparte da
  sola con «Restituisci il controllo», sul computer o sul telefono: rilegge la
  pagina e non rifà i passi già fatti (`browser_handoff.dart`,
  `handoff_card_body.dart`).
- «Prendi il controllo» porta la pagina davanti. Dal telefono la pagina si usa
  solo col **Chrome di BrainiacPlus**, che ha una porta nostra: `browser.view` e
  `browser.input` (`phone_browser.dart`), solo finché il passaggio è aperto e
  solo con `canRunAgent`. Con gli altri due posti dal telefono si può soltanto
  restituire.
- Limiti: un menu `<select>` non si vede nella foto (si usa la tastiera), e un
  sito può rifiutare l'accesso in un Chrome guidato da una porta di debug.

## La finestra dell'app

- Cookie in `cookies.sqlite`, localStorage e IndexedDB nella cartella dati
  dell'app, cache in `~/.cache/<id dell'app>`. Dentro `run` sono tutti coperti,
  come `~/.config/google-chrome`, `~/.config/chromium` e
  `~/.brainiac/browser`: niente `DevToolsActivePort`, cookie né password.
- La aprono anche gli Artefatti HTML, con «Apri nella finestra».
- Il globo in testata (`chat_browser_button.dart`) la apre a metà schermo
  accanto all'app (`tileWithBrowser` nel runner, solo su finestre di questo
  processo; su Wayland solo le misure).
- Sul globo un pallino dice se internet funziona (utente, 2026-12-27): verde
  o rosso, e «Senza rete» per 2,5 s quando cade. Lo stato lo dice il sistema
  dal runner (`brainiac/network_state`, `core/network/internet_status.dart`):
  l'app non contatta nessun server. Su Linux il runner chiede ogni 20 s a
  NetworkManager di rifare il **suo** controllo, a finestra visibile, o un
  router senza linea si scoprirebbe dopo 5 minuti. macOS sa solo se c'è una
  rete: «Collegato alla rete», mai «Internet funziona».
- «Importa gli accessi da Chrome» (`chrome_logins.dart` +
  `linux/runner/browser_logins.cc`): solo i siti scelti, da una copia privata
  del database (valori `v10`/`v11`); chiave dal portachiavi GNOME via
  libsecret, KWallet no.
- Per compilare: `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`,
  `libsecret-1-dev`, `libgcrypt20-dev`.

## Sistemi

- **Linux**: tutti e tre. La finestra dell'app è la prima riga della card.
- **macOS e Windows**: niente finestra dell'app (`appWebviewSupported`) né
  import degli accessi; in testata il globo col pallino, che non si preme. Il passaggio di controllo c'è, coi Chrome. I percorsi dei Chrome ci sono, mai provati su macchine
  vere.

## Stato

- Il Chrome di tutti i giorni è provato con un Chromium finto: il permesso
  vero di Chrome si prova sulla workstation.
- PinchTab, profili paralleli e background: spec approvate (2026-11-22),
  niente codice.

## Prove

- `test/core/browser/`; `hostile_input_timing_test.dart` per l'input ostile.
- Dal vivo: `BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`. Con `--plain-name "passaggio di
  controllo"` solo il passaggio, coi due motori su un sito finto.
- PNG della card e della pagina sul telefono: `HANDOFF_PNG=<cartella> flutter
  test test/features/ai_assistant/browser_handoff_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-11-18-browser-integrato-design.md`,
  `2026-12-04-app-webview-design.md`,
  `2026-12-05-browser-beside-chat-design.md`,
  `2026-12-06-chrome-logins-design.md`,
  `2026-12-27-browser-handoff-design.md`.
