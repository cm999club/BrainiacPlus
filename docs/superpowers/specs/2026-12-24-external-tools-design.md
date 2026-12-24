# Strumenti esterni: versioni e aggiornamenti

Data: 2026-12-24 · Richiesta dell'utente: capire se i pacchetti di terze parti
debbano avere un controllo degli aggiornamenti, essere gestiti da noi o
lasciati a chi usa l'app. Scelta: una via di mezzo. BrainiacPlus fissa e prova
una versione; la persona vede se ne esiste una più nuova e decide.

## Regole

- **Niente si aggiorna da solo.** Una versione cambia solo con un clic.
- **Il controllo** parte aprendo la pagina o con «Controlla ora», mai in
  sottofondo; vale un'ora, in memoria. Ai registri (npm, PyPI, crates.io,
  GitHub) arriva solo il nome del pacchetto.
- **Le versioni restano dove sono**, nel file di ogni servizio: il catalogo le
  legge, non le copia.
- **«Provata da noi»** vuol dire avviata davvero (`kTriedVersions`). Una
  versione fissata ma non avviata dice «scelta da noi, non ancora provata».

## Dove

Connessioni → «Strumenti esterni», accanto a «Servizi locali»; un pulsante ci
porta da Impostazioni → Sistema → AGGIORNAMENTI, dove si aggiorna l'app.

## Cosa si può fare, per tipo

| Tipo | Quali | Più nuova | Tornare alla nostra |
|---|---|---|---|
| Server MCP con versione fissata | fetch, git, time, memory, Google… | sì | sì |
| Avviati al momento (`npx`) | Unlighthouse | sì | sì |
| In un ambiente Python | Crawl4AI, Lophius | sì | sì |
| Servizi in Docker scritti dall'app | SearXNG, n8n, SerpBear, SEOnaut, Umami, Plausible | no | solo salire alla nostra |
| Cambiano con BrainiacPlus | motori del browser, Sculta, lychee, Heretic | si vede soltanto | non serve |
| Fuori dall'app | Ollama, blender-mcp-rs | comando o pagina | non serve |

**Perché Docker solo fino alla nostra**: quei servizi tengono dati, e una
versione nuova può cambiare il formato del database senza ritorno.

**Perché alcuni restano fissi**: l'app dipende da come funziona quella
versione (nomi degli strumenti del browser, ricetta 3D, impronta del binario,
file di configurazione).

## Sicurezza

Una versione letta da un registro diventa un argomento solo se supera
`isToolVersion`; comandi ad argomenti fissi, mai una shell. Un compose senza
l'intestazione dell'app, o che è un link, non si tocca; se Docker rifiuta, il
file di prima torna al suo posto. La fiducia data a un server MCP resta quando
la persona ne cambia la versione: è lei a premere.

## Verifica (2026-12-24)

- **Linux**: avviati davvero alla versione fissata, con l'elenco degli
  strumenti: i due motori del browser, files, git, fetch, memory, time, Sculta,
  workspace-mcp; Unlighthouse su una pagina locale; Crawl4AI portato alla più
  nuova e riportato indietro (installato, non usato). npm, PyPI e crates.io
  interrogati dal vivo.
- **macOS e Windows**: prove in `test/macos/external_tools_on_mac_test.dart` e
  `test/windows/external_tools_on_windows_test.dart`, che girano nei workflow.
- **Da provare**: GitHub e Docker dal vivo, freefall e blender-mcp-rs avviati,
  l'aggiornamento di un servizio Docker vero.
