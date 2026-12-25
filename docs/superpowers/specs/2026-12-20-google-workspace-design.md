# Google nell'app (2026-12-20)

Richiesta: «implementa anche la gestione di tutta la suite Google».

## Scelta

Un server MCP esistente invece di client nativi: `workspace-mcp`
(taylorwilsdon/google_workspace_mcp, MIT, senza telemetria, 12 servizi e
oltre 120 strumenti), già nella Libreria MCP. Scriverne uno in Dart vorrebbe
dire rifare a mano Gmail, Calendar, Drive, Docs, Sheets, Slides, Forms, Tasks
e Contatti; il server fa già lettura, scrittura, modifiche fini dei documenti
e solo lettura su richiesta.

Versione fissata: `workspace-mcp==2.10.2` (PyPI, 2026-12-13), lanciata con
`uvx` come gli altri server Python della libreria.

## Come gira

- Trasporto stdio, `--single-user`: un account solo, quello della persona.
- `--tool-tier core|extended|complete` (di serie `complete`), `--tools` coi
  servizi scelti, `--read-only` a scelta.
- Server `google`, a richiesta (`onDemand`: oltre cento strumenti, il modello
  li trova con `mcp_search`) e **non fidato** di serie: ogni chiamata
  dell'agente chiede conferma finché la persona non cambia la fiducia nella
  pagina MCP.
- Ricerca (`search`) esclusa: Google chiude la Custom Search JSON API il
  1° gennaio 2027.

## OAuth

Il client OAuth è della persona: un «ID client OAuth» di tipo *Applicazione
desktop* del suo progetto Google Cloud, con le API abilitate e il suo account
fra gli utenti di prova (app in modalità «Test»). L'app non porta un client
suo e non ha un server.

File in `~/.brainiac/google`, cartella segreta (tmpfs dentro `run`,
rifiutata agli strumenti dei file, valori fra quelli noti degli scrubber):

| file | chi lo scrive | variabile |
|---|---|---|
| `client_secret.json` | la card | `GOOGLE_CLIENT_SECRET_PATH` |
| `account` | la card | `USER_GOOGLE_EMAIL` |
| `credentials/<account>.json` | il server | `WORKSPACE_MCP_CREDENTIALS_DIR` |

Il segreto non va mai nelle impostazioni né negli argomenti.

Callback: workspace-mcp in stdio apre un piccolo server per il ritorno da
Google su `WORKSPACE_MCP_HOST` (di serie `0.0.0.0`) e `WORKSPACE_MCP_PORT`
(di serie 8000, la porta di DS4). L'app fissa `127.0.0.1:9467`, con
`WORKSPACE_MCP_BASE_URI=http://127.0.0.1` e
`GOOGLE_OAUTH_REDIRECT_URI=http://127.0.0.1:9467/oauth2callback`; un client
desktop accetta ogni porta del loopback.

## La card «Google» (Connessioni)

1. Il client: link alla console (abilita le API scelte in un colpo,
   schermata di consenso, credenziali), campo per il JSON scaricato (o ID +
   segreto) e l'account.
2. Servizi, quantità di strumenti, solo lettura.
3. «Aggiungi all'agente» salva il server; «Accedi con Google» chiama
   `start_google_auth`, che apre il browser; la card guarda la cartella dei
   token e dice «collegato». «Esci dall'account» toglie i token.

## Da provare sulla macchina vera

Nel cloud non c'è un account Google: accesso, scopi chiesti e chiamate
reali sono da provare sul PC con il client della persona.

## Gli altri servizi di Google (2026-12-25)

Richiesta: collegare all'app «tutti i servizi collegabili» di Google, Colab
con la sua GPU per primo.

Google ora tiene online i suoi server MCP
(<https://docs.cloud.google.com/mcp/supported-products>): Streamable HTTP, un
permesso OAuth per servizio, niente da installare. L'app li collega dalla
stessa card, col client del passo 1.

| Servizio | Indirizzo | Permesso |
|---|---|---|
| Colab | `colaboratory.googleapis.com/mcp` | `colaboratory` |
| Maps | `mapstools.googleapis.com/mcp` | `maps-platform.mapstools` |
| Analytics | `analyticsdata.googleapis.com/mcp/v1` | `analytics.readonly` |
| BigQuery | `bigquery.googleapis.com/mcp` | `bigquery` |
| Cloud Run | `run.googleapis.com/mcp` | `run` |
| Cloud Storage | `storage.googleapis.com/storage/mcp` | `devstorage.read_write` |
| Documentazione | `developerknowledge.googleapis.com/mcp` | nessuno |

- **Colab**: scelto il server ospitato
  (<https://developers.google.com/colab/api/reference/mcp>) e non
  `googlecolab/colab-mcp`, che guida un notebook aperto nel browser e mostra
  gli strumenti solo dopo, con `tools/list_changed`. La voce della Libreria
  MCP punta allo stesso server. Il pacchetto PyPI `colab-mcp` è di un altro
  progetto: non usarlo.
- **Accesso**: Google non offre la registrazione automatica dei client, quindi
  si usa quello della persona; indirizzi di accesso scritti nell'app, client
  mandato solo a quelli. `access_type=offline` e `prompt=consent` danno il
  token di rinnovo. Con la schermata di consenso in «Test» scade dopo 7 giorni.
- **Fuori**: Firestore e Stitch (chiedono `cloud-platform`), Search Console (il
  server risponde ma Google non lo elenca), le versioni ospitate di Gmail,
  Drive e Calendar (le copre già `workspace-mcp`).
- **Da provare con un account**: accesso, creazione di una macchina con GPU,
  chiamate reali. Senza account è provato che i sette server rispondono e che
  Colab chiede l'accesso.
