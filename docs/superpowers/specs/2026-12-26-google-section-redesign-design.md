# La sezione Google e i box dei risultati (2026-12-26)

Richieste dell'utente: migliorare molto UX e UI della sezione Google, «come se
fosse un servizio Google gestito proprio come un partner ufficiale», e creare
box dedicati per ogni integrazione Google, così la risposta in chat si legge
meglio.

«Partner ufficiale» è preso come livello di cura, non come affermazione:
BrainiacPlus è indipendente, e la pagina lo scrive in fondo.

## La pagina

Tre stati, letti dai file senza rete (`GoogleStep`):

| stato | cosa si vede |
|---|---|
| `noClient` | tre passi coi link alle pagine giuste di Google Cloud e il caricamento del file; un file sbagliato dice cosa non va (`GoogleClientFileProblem`) |
| `signIn` | «Accedi con Google» e la scelta dei servizi, prima dei permessi |
| `ready` | account, stato, servizi, menu coi cambi di client e account |

Da pronta la pagina chiede a Google cosa funziona davvero
(`google_health.dart`): rinnova l'accesso in memoria e fa la lettura più
piccola per ogni servizio. Distingue accesso scaduto, client rifiutato, API
spenta (col link per accenderla) e permesso mancante. Il token rinnovato non si
salva: lo scrive solo `workspace-mcp`.

La scheda ha un fondo scuro suo, così si legge anche col tema chiaro.

## I box

`GoogleToolPresenter` è l'unico punto di contatto con la chat: dà il titolo del
passaggio («Gmail · ricerca «fattura»»), l'icona e il box.

1. Un lettore trasforma la risposta in un `GoogleResult` (Dart puro).
2. `GoogleResultBox` lo disegna nella forma di quel servizio.

| servizio | box |
|---|---|
| Calendar | giorno, ora del calendario, luogo, invitati, «Entra in Meet»; disponibilità |
| Gmail | mittente, oggetto, anteprima, da leggere, allegati; mail aperta e conversazione |
| Drive, Cloud Storage | file con tipo, data, peso |
| Docs | titolo e inizio del testo |
| Sheets, BigQuery | tabella, numeri a destra |
| Slides | diapositive in miniatura coi titoli |
| Forms | domande numerate; risposte in tabella |
| Tasks | cose da fare, scadenza, ritardo |
| Contacts | persone con email e telefoni |
| Analytics | barre con una dimensione, cifre con una riga sola |
| Maps | luoghi, percorsi, meteo |
| Colab | uscita del codice ed errore; macchine |
| Cloud Run, documentazione | elenchi |
| ogni scrittura | cosa è stato confermato, col link |

Regole:

- Il box disegna solo ciò che è arrivato: niente rete.
- Una risposta tagliata o con altre pagine lo dice («Non è tutto»).
- Chiamate preparatorie, fallite o non capite: nessun box, resta il passaggio.
- Il testo di una mail o di un invito l'ha scritto qualcun altro: un evento
  finto in una descrizione non diventa un evento, e si aprono solo indirizzi
  https di Google (mai `google.com/url`, che rimanda ovunque).
- `connectionInfo` delle macchine di Colab contiene una chiave: non si legge.
- L'ora di un impegno è quella del suo calendario; il fuso si scrive solo se
  gli impegni non hanno lo stesso.

## Cosa è verificato

- Suite: le funzioni vere di `workspace-mcp` 2.10.2 su un account inventato
  (`tool/google_results_fixtures.py`), risposte salvate e lette dai test.
- Server online: i campi del loro `tools/list` pubblico e una ricerca vera
  nella documentazione. Le altre risposte dei test sono costruite da quei
  campi, non registrate da un account.

## Aperto

- Icone ufficiali e G nuova: scelte dall'utente il 2026-12-26, prese dai
  server di Google (`google_product.dart`). La pagina di Google sulla
  compatibilità ammette le icone dei prodotti nell'interfaccia quando servono
  («only when necessary»); la pagina generale chiede però di domandare il
  permesso col modulo del Partner Marketing Hub. La richiesta la fa il
  titolare: finché non c'è risposta, resta aperto.
