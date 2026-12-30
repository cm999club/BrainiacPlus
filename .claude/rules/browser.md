---
paths:
  - "lib/core/{browser,webview}/**"
  - "lib/features/ai_assistant/services/{browser,webview}*.dart"
  - "lib/features/ai_assistant/widgets/**/*browser*"
  - "lib/features/ai_assistant/widgets/chat/chrome_link_guide.dart"
  - "lib/core/providers/chrome_link_provider.dart"
  - "lib/features/settings/widgets/ai/browser_section.dart"
  - "linux/runner/browser_logins*"
  - "lib/core/network/**"
  - "**/network_state.*"
  - "**/NetworkState.swift"
---

# Browser

L'agente della chat legge e usa pagine web nel **Chrome della persona**, nel
profilo che sceglie lei. Codice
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
- Fra le scelte solo i profili di Chrome della persona, mai un browser di
  BrainiacPlus (utente, 2026-12-30). Una scelta salvata che non vale più
  richiede, non dà errore.
- Il permesso di Chrome lo dà la persona, a ogni collegamento: non si aggira.
  Un «Annulla» (403) è un no e non si riprova.
- Scelte dell'utente: nessun sito bloccato, e in futuro il browser anche in
  background. Oggi è **solo nella chat**.

## Il Chrome della persona e la riserva

| Posto | Quando | Da sapere |
|---|---|---|
| Chrome della persona (`everyday_link.dart`, `everyday_chrome.dart`) | sempre, dal computer; card «Dove lavoro?» (`browser_choice_card.dart`) e globo (`browser_pick_dialog.dart`) | WebSocket di `DevToolsActivePort`, niente `/json/*`; il profilo dice dove nascono le schede, **non** restringe cosa si vede |
| Chrome di BrainiacPlus (`dedicated_chrome.dart`) | riserva nascosta: run dal telefono, o nessuna chat sullo schermo e nessuna scelta | CDP, porta scelta da Chrome; profilo in `~/.brainiac/browser/<profilo>` |

- «Collega il tuo Chrome» (`browser_connect.dart`, `chrome_link_guide.dart`):
  la persona accende una volta sola il debug da
  `chrome://inspect/#remote-debugging` (Chrome ≥ 144); quella pagina non si
  apre da fuori, l'indirizzo si copia. Resta acceso
  (`devtools.remote_debugging.user-enabled` in `Local State`).
- `waitChromePermission` fa una prima chiamata innocua per aspettare il
  permesso; intanto il globo lo dice (`chromePermissionProvider`).
- La finestra di BrainiacPlus come posto dell'agente (`webview_browser.dart`)
  e l'import degli accessi non si offrono più: il codice è fermo lì.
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
  solo con `canRunAgent`. Col Chrome della persona dal telefono si può
  soltanto restituire.
- Limiti: un menu `<select>` non si vede nella foto (si usa la tastiera), e un
  sito può rifiutare l'accesso in un Chrome guidato da una porta di debug.

## La finestra dell'app

- Cookie in `cookies.sqlite`, localStorage e IndexedDB nella cartella dati
  dell'app, cache in `~/.cache/<id dell'app>`. Dentro `run` sono tutti coperti,
  come `~/.config/google-chrome`, `~/.config/chromium` e
  `~/.brainiac/browser`: niente `DevToolsActivePort`, cookie né password.
- La aprono solo gli Artefatti HTML, con «Apri nella finestra», a metà schermo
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

- **Linux, macOS, Windows**: scelta, guida, globo e motori sono gli stessi;
  cambiano i percorsi di Chrome e dei suoi profili. Su macOS e Windows sono
  coperti dai test, mai provati su macchine vere.
- La finestra dell'app c'è solo su Linux (`appWebviewSupported`).

## Stato

- Il Chrome della persona è provato con un Chrome for Testing 159 vero su
  Linux, permesso compreso, coi due motori; quello della workstation no.
- PinchTab, profili paralleli e background: spec approvate (2026-11-22),
  niente codice.

## Prove

- `test/core/browser/`; `hostile_input_timing_test.dart` per l'input ostile.
- Dal vivo: `BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`. Con `--plain-name "passaggio di
  controllo"` solo il passaggio, coi due motori su un sito finto.
- PNG di scelta, guida, globo e impostazioni: `BROWSER_PNG=<cartella> flutter
  test test/features/ai_assistant/browser_own_chrome_png_test.dart`.
- PNG della card e della pagina sul telefono: `HANDOFF_PNG=<cartella> flutter
  test test/features/ai_assistant/browser_handoff_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-11-18-browser-integrato-design.md`,
  `2026-12-04-app-webview-design.md`,
  `2026-12-05-browser-beside-chat-design.md`,
  `2026-12-06-chrome-logins-design.md`,
  `2026-12-27-browser-handoff-design.md`,
  `2026-12-30-browser-own-chrome-design.md`.
