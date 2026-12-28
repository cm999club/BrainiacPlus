# Le dipendenze, sistema per sistema

Data: 2026-12-28. Richiesta dell'utente: mappare ogni dipendenza da installare
in base al sistema operativo, e aggiornare e migliorare tutto.

## 1. Cosa non andava

- Nessun posto diceva quali programmi servono all'app, a cosa e se ci sono:
  ognuno si scopriva quando qualcosa non partiva.
- Su Linux Node, uv, Bun, Go, Rust, Flutter e Blender erano solo una pagina da
  aprire. Quelli di apt sono troppo vecchi per i server MCP e per le ricette.
- Su Windows un programma installato ad app aperta restava invisibile: il PATH
  è quello letto all'avvio.

## 2. La mappa

`core/platform/dependencies.dart` è l'elenco (31 programmi, gruppo, a cosa
serve, dove serve, se è consigliato); come si installa resta in
`system_install.dart`. Da lì vengono la pagina e la tabella di
`docs/DIPENDENZE.md` (`dart run tool/dependency_map.dart --write`): un test
controlla che non si allontanino.

## 3. Gli scaricamenti su Linux

`tool_downloads.dart` e `tool_download_installer.dart`:

- archivio ufficiale a versione fissata, con l'SHA-256 per x64 e ARM; niente
  password, niente script presi dalla rete;
- in `~/.local/share/brainiacplus/tools/<programma>-<versione>`, coi comandi
  collegati in `~/.local/bin`; Flutter in `~/flutter`, dove lo cerca la gente;
- un comando della persona già in `~/.local/bin` non si sostituisce mai: si
  rifiuta e si dice quale;
- si scompatta accanto e si rinomina alla fine: un'interruzione non lascia un
  programma a metà.

## 4. La pagina

**Connessioni → Dipendenze**: cosa c'è (e dove), cosa manca, «Installa»
accanto, e un pulsante per i consigliati, che passa da più gestori con una
domanda sola. La conferma mostra comandi e indirizzi veri. Finito, si
ricontrolla il computer: non si crede alla parola dell'installatore.

Lo stesso installatore serve alla procedura di un progetto nuovo, alla scheda
SDK della console e a «Servizi locali».

## 5. Provato e non provato

- **Linux x64**: i sette archivi scaricati, controllati, installati e avviati
  davvero (`TOOL_DOWNLOADS_LIVE=node,uv,… flutter test
  test/live/tool_downloads_live_check_test.dart`). ARM: solo gli indirizzi e
  le impronte.
- **macOS e Windows**: comandi, percorsi e pagina provati nei test, con un
  gestore finto. `test/macos` e `test/windows` installano davvero un programma
  piccolo e controllano i nomi di winget: girano nei workflow della PR.
