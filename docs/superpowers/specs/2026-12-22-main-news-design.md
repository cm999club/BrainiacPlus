# Novità del main nel dialogo di chiusura

Data: 2026-12-22. Richiesta dell'utente: nel dialogo «Chiudere BrainiacPlus?»
non compariva l'aggiornamento anche se una pull request era stata unita; l'app
deve controllare lo stato di git.

## Cosa non andava

La 2.2.0 chiedeva a GitHub 20 secondi dopo l'avvio e poi ogni 6 ore. La 2.2.1 è
uscita fra due controlli: il dialogo, aperto quattro ore e mezza dopo, non la
sapeva ancora. In più una pull request unita non è una release, e niente lo
diceva.

## Cosa fa adesso

- **Il dialogo controlla quando si apre**, se la risposta ha più di 3 minuti;
  il controllo periodico guarda l'orologio e passa a un'ora.
- **Il dialogo dice com'è andata** anche senza niente da offrire: controllo in
  corso, già aggiornata, GitHub che non risponde.
- **Le novità del main**: quante pull request sono unite e non ancora nella
  versione offerta (o in quella che gira), con i titoli delle ultime tre.

| Dove si è | Cosa dice la card | Cosa si può fare |
|---|---|---|
| Stabile | ci sono, arrivano con la prossima versione | «Passa alla Beta» |
| Beta | il pacchetto si sta preparando | aspettare; il controllo dopo lo offre |

## Perché non aggiornarsi direttamente dal main

Vale quanto deciso per il canale beta: servirebbero Flutter, Go e i compilatori
su ogni computer. Il pacchetto lo fa GitHub.

## Per sistema

- **Linux**: dialogo e Impostazioni.
- **macOS e Windows**: solo Impostazioni → Sistema, quando si preme «Controlla
  ora»; il dialogo di chiusura lì non c'è.

## Limiti

- Una build a mano non sa il suo commit: si conta dal tag della sua versione e
  può dire nuova una novità che ha già.
- Il confronto passa dall'API anonima di GitHub, 60 richieste l'ora per rete.
