# La finestra web di BrainiacPlus (webview dell'agente)

Data: 2026-12-04 · Stato: implementata (ramo `claude/project-thread-43dkx5`)

## Richiesta

La persona (2026-12-03): «non possiamo aggiungere una webview integrata in
app, che è controllata dall'agente?», poi «Okkk». La webview serve anche a
mostrare le pagine HTML degli **Artefatti** (spec 2026-12-03). Fra le tre
opzioni proposte la persona ha scelto **`desktop_webview_window`** (2026-12-04),
contro `webview_cef` (Chromium incorporato, pesante, publisher non verificato)
e `flutter_inappwebview_linux` (beta).

Cambia la regola di prima («l'agente guida un Chrome vero, mai una webview»):
la finestra web **si affianca** ai due Chrome, non li sostituisce. Il Chrome
vero resta la via per i login e le sessioni della persona.

## Il plugin

`desktop_webview_window` 0.4.3 (mixin.dev, verificato, Apache-2.0). Su Linux
una finestra **a parte** con WebKitGTK 4.1, barra GTK con indietro/avanti/
ricarica e host; niente modifiche al runner né a `lib/main.dart`. Serve
`libwebkit2gtk-4.1-dev` e `libsoup-3.0-dev` per compilare, `libwebkit2gtk-4.1-0`
per girare. Le API usate: `create`, `launch`, `back`, `navigationState`,
`onLoadError`, `evaluateJavaScript`, `addScriptToExecuteOnDocumentCreated`,
`setOnUrlRequestCallback`, `close`/`onClose`.

## Forma

- `lib/core/webview/app_webview.dart`: `WebviewPage` (interfaccia, i test
  usano una finta), `PluginWebviewPage`, `AppWebviewWindows` (una finestra per
  uso: `agent` e `artifact`; si riusa quella aperta, se la persona la chiude
  alla prossima se ne apre una nuova). Regola delle navigazioni che la
  finestra fa da sola: solo `http`/`https` e `about:blank`
  (`webviewAllowsNavigation`); `file:`, `data:`, `javascript:` e gli schemi
  delle app no. Solo Linux (`appWebviewSupported`).
- `lib/core/webview/agent_page_runtime.dart`: lo script messo in ogni
  documento della finestra dell'agente prima degli script della pagina.
- `lib/features/ai_assistant/services/webview_browser.dart`:
  `WebviewBrowserBackend` (motore `webview`, senza server MCP) e
  `runWebviewAction`. `runBrowserTool` passa lì quando la sessione è collegata
  alla finestra.
- Scelta: `AppWebviewChoice` (`{"mode":"webview"}` in `~/.brainiac/browser.json`),
  prima riga della card «Dove lavoro?» su Linux: «La finestra di BrainiacPlus».
- Artefatti: «Apri nella finestra» accanto ad «Apri nel browser» per HTML e
  SVG (Linux). Il file sta in una cartella temporanea nuova e lo apre l'app
  saltando la regola delle navigazioni; i link della pagina vanno solo verso
  il web.

## Lo script della pagina

La pagina non è fidata e lo script gira nel suo mondo (il plugin non ha mondi
isolati). Quindi:

- prende **all'inizio** le funzioni che usa (getter del DOM, `click`, il
  setter di `value`, `requestSubmit`, `JSON.stringify`, `Map`, `WeakRef`):
  una pagina che le sostituisce dopo non cambia ciò che fa lo script;
- si appende a `window.__brainiacAgent` non scrivibile né configurabile;
- tiene i riferimenti (`e1`, `e2`…) in una mappa chiusa, rifatta a ogni
  lettura, mai negli attributi del DOM;
- risponde stringhe JSON.

Il ruolo (link, button, textbox, password, combobox, checkbox, radio) lo
decide lo script dal tag e dal tipo, non da ciò che la pagina dichiara di sé
salvo `role`/`contenteditable` (che diventano `button`/`textbox`: il clic su
un `button` chiede sempre). Resta che la pagina decide il proprio contenuto:
il testo è un dato, con la cornice `kBrowserFrame`.

Provato su WebKitGTK 2.52 (cloud): una pagina che riscrive
`HTMLElement.prototype.click`, `JSON.stringify` e `window.__brainiacAgent`
prima del caricamento non cambia lettura, clic né risposte; il valore di un
campo password non esce mai.

## Le azioni

Come con i Chrome, con le stesse regole delle conferme (`browser_interaction.dart`):

- `open` (solo `http`/`https`, `isBrowsableUrl`), `back`, `tabs` (una scheda),
  `read` (righe compatte entro lo spazio del turno, `[pagina troncata]`);
- `click`: un link fuori da un modulo va senza chiedere, ogni altro controllo
  chiede alla persona (`clickNeedsConfirmation`); senza nessuno che conferma,
  non parte;
- `type`: scrivere in un campo non chiede; inviare (`submit`) e scegliere da
  un menu chiedono; **mai** in un campo password (lo dice anche lo script,
  `status: password`). Il testo arriva allo script come stringa JSON.
- Ogni chiamata allo script ha un tetto di 10 s: un `alert()` del sito ferma la
  pagina, e lo strumento chiede alla persona di chiuderlo.
- Dopo un clic o un invio i riferimenti non valgono più; si aspetta la
  navigazione (al più 30 s).

## Dati dei siti e sandbox

WebKitGTK scrive i dati dei siti della finestra nella cartella dei dati
dell'app (`~/.local/share/com.cm999club.brainiac_plus/`: `localstorage/`,
`storage/`, `databases/indexeddb`, `mediakeys/`, `hsts-storage.sqlite`) e la
cache in `~/.cache/com.cm999club.brainiac_plus/` (`WebKitCache`,
`CacheStorage`). I cookie restano in memoria (il plugin non dà un archivio
persistente): i login durano finché l'app è aperta. Misurato con
WebKitGTK 2.52 e `prgname` dell'app.

Dentro `run` (`RunSandbox`): le quattro cartelle sono tmpfs vuoti (create
subito, 0700, come `background_tasks/`), `cookies.sqlite` e
`hsts-storage.sqlite` coperti da `/dev/null`, le due cartelle della cache
tmpfs. Senza, la cartella dei dati è in sola lettura ma leggibile, e i token
dei siti in localStorage si leggerebbero da un comando.

## Limiti

- Una finestra a parte, non un riquadro dentro l'app (scelta della persona).
- Solo il documento principale: i riquadri (iframe) non si leggono.
- Niente puntatore disegnato: la persona vede la finestra stessa.
- Gli scaricamenti chiedono dove salvare con il dialogo di sistema.
- Su Wayland la finestra la posiziona il compositore.

## Prove

- `test/features/ai_assistant/webview_browser_test.dart` (finestra finta),
  `browser_choice_card_test.dart`, `run_sandbox_test.dart` (dati dei siti),
  `artifacts/artifact_card_test.dart`.
- Dal vivo nel cloud, fuori dal gate: un'app Flutter di prova col plugin vero
  sotto Xvfb, un server sul loopback: open → read → type su password
  (rifiutato) → type con invio (conferma, `?q=gatti`) → back → click sul link
  → open di un host inesistente («indirizzo sconosciuto»).
