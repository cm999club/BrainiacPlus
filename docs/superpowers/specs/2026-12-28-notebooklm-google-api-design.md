# NotebookLM con l'API di Google (2026-12-28)

Richiesta dell'utente: nelle «Fonti del progetto», NotebookLM «non più come
era fatto prima, ma con le tecnologie al giorno d'oggi», guardando se ci sono
MCP o altre automazioni collegabili direttamente da Google.

## Cosa c'è oggi

Letto il 2026-12-28 dalla documentazione e dai server.

| Strada | Di chi | Accesso | Esito |
|---|---|---|---|
| API REST `notebook.googleapis.com/v1` e server MCP `/mcp` | Google, anteprima pubblica | OAuth della persona, permesso `auth/notebook` | **scelta** |
| NotebookLM Enterprise API | Google Cloud | progetto e licenze aziendali | no: pensata per le aziende |
| CLI `nlm` e server MCP della comunità | terzi | cookie del browser, API interne | tolta: si rompe, e i cookie valgono tutto l'account |

NotebookLM si chiama ora «Gemini Notebook». Dal 2026-12-30, per scelta
dell'utente, anche l'app usa quel nome ovunque, con l'icona di Google: la
scheda «Fonti» del Kit è diventata «Gemini Notebook» e il suo pannello ha in
cima il notebook e sotto le «Fonti del progetto».

## Come funziona

- **Accesso**: il client OAuth che la persona ha già in «Connessioni →
  Google». Serve una volta «Abilita» sull'API nel suo progetto Google Cloud,
  poi «Accedi con Google» nel browser. Lo stesso accesso aggiunge il server
  MCP alla chat, non fidato: chiede conferma a ogni chiamata.
- **Client** (`notebooklm_client.dart`): notebook, fonti e file da REST; le
  domande da `ask_notebook`. Un tempo massimo per chiamata, annullabile;
  «troppe richieste» si riprova con attese crescenti.
- **Pannello**: collega (crea o sceglie un notebook), «Chiedi» con le fonti
  citate, «Invia le fonti», «Aggiungi file», rileggi, apri, scollega. Ogni
  guasto porta il suo rimedio: accedi di nuovo, abilita l'API, apri il sito.
- **Approfondisci** può chiedere al notebook collegato e, se la persona lo
  spunta, aggiungergli le pagine che la ricerca ha letto. Prende il posto
  della ricerca web di NotebookLM, che l'API non offre.
- **Chat**: riquadri per notebook, fonti e fonti citate.
- Il collegamento dei progetti (`.brainiac/research.json`) resta com'era.

## Cosa esce

Domande, indirizzi pubblici delle fonti e file scelti dalla persona. Mai il
codice; gli indirizzi di casa si saltano; il testo passa da `scrubOutgoing`.
Nessuna chiamata cancella qualcosa.

## Limiti di Google

- Solo account personali; quelli di Workspace sono rifiutati.
- Con la schermata di consenso in «Test» l'accesso scade dopo 7 giorni.
- Niente riepiloghi audio, fonti di Drive o ricerca web dall'API.
- 200 MB per file, 20 fonti aggiunte al minuto; le fonti per notebook
  dipendono dal piano.

## Esito

- Provato: i server di Google rispondono senza accesso (elenco degli
  strumenti, 401 sulle chiamate); tutto il resto con un account finto che
  risponde come la documentazione, su Linux anche con rete e file veri.
- Non provato: un account vero. Le risposte di `ask_notebook` e gli
  identificativi dei notebook già collegati si confermano al primo accesso.
- Mac e Windows: `test/macos/notebook_on_mac_test.dart` e
  `test/windows/notebook_on_windows_test.dart`, nei workflow. Android e
  iPhone non hanno il pannello.
