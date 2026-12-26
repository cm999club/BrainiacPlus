# Agenti in background tra le conversazioni

Richiesta dell'utente, 2026-12-26: la sezione degli agenti in background va
nella colonna delle conversazioni, e aprendo un agente si deve vedere cosa sta
facendo, in una scheda del progetto.

## Cosa cambia

- **Colonna delle conversazioni**: sotto «Nuova chat», gli agenti di quel
  progetto con lo stato a parole. Colonna chiusa: un pulsante col numero.
  Pagina stretta: in cima al menu delle conversazioni. Il pulsante nella barra
  in alto non c'è più.
- **Scheda «Agente al lavoro»**: stato, azioni, modello che risponde, parti
  del lavoro, passi con comandi e risultati, richiesta intera. Si apre in
  primo piano a destra, e si può fissare nella pagina.
- **Chat vuota**: dice che un agente sta già lavorando, e ci porta.
- **Parti fallite**: il compito si ferma («Finito a metà: 2 parti su 4») e
  «Riprendi le parti mancanti» rifà solo quelle, con lo stesso testo di prima.
  «Ricomincia» rifà tutto.
- **Avviso della riserva**: «Rispondo da X: Y non risponde» comincia da ciò
  che funziona; prima sembrava un guasto mentre il lavoro andava avanti.

## Scelte

- I passi restano in memoria (150 per run, 12 run): scriverli sul disco
  farebbe una seconda copia della storia delle run, da filtrare a parte.
- Una parte affidata a un sottoagente del progetto che non c'è più fallisce:
  non passa a un agente con più permessi.
- La scheda è fluttuante di serie: divisa a metà con un'altra tessera, i passi
  non ci stavano.

## Fuori da questo lavoro

- Per una richiesta lunga il planner riscrive il testo in parti e chi le
  esegue non vede l'originale: una condizione («aspetta il mio ok») si può
  perdere. La scheda mostra la richiesta intera; correggere il planner è un
  lavoro a parte.
- Avvisare prima di spegnere un motore che un agente sta usando.
