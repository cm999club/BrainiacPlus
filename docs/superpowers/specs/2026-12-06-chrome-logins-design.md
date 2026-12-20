# Importare gli accessi da Chrome nella finestra

Data: 2026-12-06 · Stato: implementata (ramo `claude/project-thread-43dkx5`)

## Richiesta

La persona (2026-12-06): importare cookie, `JSESSIONID` e ogni tipo di
accesso dal suo browser nella finestra di BrainiacPlus. Sulla card ha scelto
«Importa da Chrome, sito per sito»: sceglie i siti, i loro cookie passano dal
Chrome di tutti i giorni alla finestra e restano dopo un riavvio.

## Cosa fa

- **Menu del globo** (`chat_browser_button.dart`, freccia accanto alla
  pastiglia): «Importa gli accessi da Chrome» e, a finestra aperta, «Chiudi».
- **Dialogo** (`chrome_logins_dialog.dart`): profilo (chip se Chrome e
  Chromium ne hanno più d'uno), avviso che l'agente entrerà in quei siti come
  la persona, ricerca sopra gli 8 siti, una riga per sito (dominio
  registrabile, `chromeSiteOf`) col numero di cookie ancora validi. Nessun
  sito preselezionato. «Importa N siti» chiude e un avviso dice quanti cookie
  sono entrati (e quanti no).
- **Lettura** (`lib/core/webview/chrome_logins.dart`, Dart puro):
  `ChromeCookieReader` copia `Network/Cookies` (o `Cookies`) col suo `-wal`
  e `-journal` in una cartella temporanea 0700 e la apre in sola lettura
  (`sqflite_common_ffi`), così un Chrome aperto non blocca niente. Legge host,
  nome, percorso, scadenza, flag e il valore **cifrato**, più
  `meta.version`. Le righe scadute si saltano.
- **Scrittura** (runner, `linux/runner/browser_logins.cc`, canale
  `brainiac/browser_logins`, metodo `import`): riceve i blob cifrati, li
  decifra (`v10`: password `peanuts`; `v11`: password del portachiavi GNOME
  via libsecret, schema `chrome_libsecret_os_crypt_password_v2` poi `v1`,
  attributo `application` chrome|chromium; PBKDF2-SHA1 `saltysalt` 1 giro,
  AES-128-CBC con IV di spazi, libgcrypt; da `meta.version` 24 si toglie lo
  SHA-256 dell'host in testa) e li aggiunge al cookie manager del contesto
  WebKit predefinito, quello che usa il plugin. Risponde solo coi conteggi.
  **Il valore non passa mai da Dart.**
- **Cookie che restano**: prima di creare la vista il runner chiama
  `webkit_cookie_manager_set_persistent_storage` con
  `<dati dell'app>/cookies.sqlite` (SQLite). Dentro `run` quel file è coperto
  da `/dev/null` (`RunSandbox.webviewDataFiles`).

## Limiti

- Solo il portachiavi GNOME (libsecret): con KWallet i valori `v11` non si
  decifrano e il dialogo lo conta fra i falliti.
- I siti con sessioni legate al dispositivo (Google, alcune banche) possono
  rifiutare i cookie copiati.
- Firefox non c'è: la scelta della persona è stata Chrome.
- Compilare chiede `libsecret-1-dev` e `libgcrypt20-dev` oltre a WebKit.

## Prove

- `test/core/webview/chrome_logins_test.dart`: lettura di un database
  finto, siti, scadenze, canale.
- `test/features/ai_assistant/widgets/chat/chat_browser_button_test.dart`:
  menu, dialogo, avviso.
- Dal vivo sotto Xvfb: un profilo di Chromium vero (`v10`, meta 24) e un
  database `v11` con la chiave nel portachiavi GNOME; in `cookies.sqlite`
  sono comparsi solo i cookie del sito scelto, `JSESSIONID` compreso.
