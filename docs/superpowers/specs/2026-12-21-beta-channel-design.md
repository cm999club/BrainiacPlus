# Canale beta degli aggiornamenti

Data: 2026-12-21. Richiesta dell'utente: «CANALE /BETA», dopo la domanda se
l'app potesse aggiornarsi dal main di GitHub.

## Perché non direttamente dal main

Il main è codice, non un programma: per aggiornarsi da lì ogni computer
dovrebbe avere Flutter, Go e i compilatori. Costruisce GitHub, una volta per
tutti, e l'app scarica un pacchetto finito con la sua impronta. Chi vuole le
novità subito sceglie «Beta»; gli altri non cambiano niente.

## Come funziona

| | Stabile (di serie) | Beta |
|---|---|---|
| Fonte | rimando di `releases/latest` | elenco delle release (API anonima) |
| Quando esce | pubblicata a mano | a ogni merge sul main |
| Tag | `v2.2.0` | `v2.2.1-beta.57`, pre-release |

- Ordine: 2.2.0 < 2.2.1-beta.9 < 2.2.1-beta.57 < 2.2.1. Una stabile più nuova
  dell'ultima beta vince: chi sta su Beta riceve anche le stabili.
- Tornare a Stabile non torna indietro di versione: si resta sulla beta finché
  non esce una stabile più nuova, e la riga di stato lo dice. Una versione più
  vecchia potrebbe non leggere le impostazioni salvate da quella nuova.
- GitHub che non risponde, o il limite di 60 richieste l'ora, si dice com'è:
  mai un ripiego silenzioso sull'altro canale.
- Una beta senza il file per quel pacchetto non viene offerta.

## Il workflow `beta-release`

Versione → Linux, macOS e Windows in parallelo → pubblicazione. Linux passa
analisi, test dell'aggiornamento, installazione del `.deb` e avvio; se è rosso
la beta non esce. Un Mac o un Windows rosso non la ferma: manca solo quello
zip. Scrive sul repository solo l'ultimo lavoro, con le azioni di GitHub e
`gh`; gli altri leggono soltanto. Restano le ultime cinque beta.

Avviato a mano da un altro ramo o repository costruisce tutto e non pubblica niente. Nel
repository privato c'è solo l'avvio a mano (lì i minuti si pagano).

## Per sistema

- **Linux**: `.deb` e `.tar.gz` si aggiornano dall'app, con «Aggiorna e
  riavvia».
- **macOS e Windows**: la scelta e «Controlla ora» ci sono; la versione nuova
  si scarica dalla pagina della release, perché i pacchetti non sono firmati.
- **Telefoni**: niente; passano da Google Play e TestFlight.

## Limiti

- Chi ha la 2.2.0 non ha ancora la scelta: arriva con la prossima stabile, o
  installando a mano una beta.
- Nessun workflow esegue la suite intera: una beta è provata meno di una
  stabile.
