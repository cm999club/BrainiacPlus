# Obscura fra i server MCP pronti

Data: 2026-12-29 · Richiesta dell'utente: usare Obscura
(`github.com/h4ckf0r0day/obscura`), un browser senza finestra con un server
MCP suo.

## Cosa fa nell'app

Un modello pronto in più nella pagina MCP, facoltativo: l'agente legge pagine
pubbliche, anche quelle costruite da uno script, senza Chrome. Il modulo dice
se il programma manca e offre di installarlo; la riga c'è anche in
«Dipendenze» e in «Strumenti esterni».

Non è un posto in più in «Dove lavoro?»: lo strumento `browser` ha le
conferme, la protezione dei campi segreti e il passaggio del controllo, che
Obscura salterebbe. Non sta nella libreria MCP, che esclude gli strumenti per
aggirare i controlli anti-bot.

## Scelte

- **Modalità invisibile mai accesa**: niente `--stealth` e niente archivi
  `-stealth`. Anche senza, di suo si presenta come Chrome su Windows: per
  questo il modello gli dà un nome vero con `--user-agent`. Resta un limite:
  `navigator.webdriver` risponde `false` comunque.
- **Solo lettura all'inizio**: nove strumenti su 38. Clic, moduli, script e
  cookie si accendono dalla card. Il server parte non fidato e a richiesta.
- **Niente rete di casa**: rifiuta da sé gli indirizzi locali e `file://`;
  `--allow-private-network` non si passa.

## Installazione

| Sistema | Come |
|---|---|
| Linux | archivio ufficiale 0.3.0 con SHA-256 (`kToolDownloads`, `flat`: i file non stanno in una cartella) |
| macOS | Homebrew; su Mac Intel la formula si compila dai sorgenti |
| Windows | pagina delle release, zip in `%LOCALAPPDATA%\Programs\Obscura`: winget non ce l'ha |

## Provato

- Linux x64: installato dall'app e usato dal suo client MCP su una pagina di
  prova (`OBSCURA_LIVE=1 flutter test test/live/obscura_live_check_test.dart`).
- macOS, Windows e Linux ARM: mai avviato; controllate solo le impronte degli
  archivi. Il client MCP non è stato provato su un sito vero.

## Da sapere

Apache-2.0. L'autore usa uno pseudonimo, i file hanno le impronte ma non una
firma, e la 0.3.0 è del 2026-12-27. Alcuni siti complessi non si caricano.
