# Passaggio di controllo del browser (2026-12-27)

Richiesta dell'utente: migliorare il flusso con cui l'agente lavora sui siti
che chiedono un accesso, partendo da un ordine online seguito a mano.

## Cosa mancava

L'agente apriva, leggeva, cliccava e compilava. Davanti a un accesso però si
fermava con un rifiuto (i campi segreti non li scrive mai) e la run finiva:
la persona entrava per conto suo e doveva ricominciare a spiegare. Dal
telefono non poteva fare niente, e un messaggio scritto intanto veniva
rifiutato.

## Il passaggio

L'azione `handoff` dello strumento `browser` porta una frase: cosa deve fare
la persona. La run non finisce, **aspetta** su una card.

| Pulsante | Cosa succede |
|---|---|
| Prendi il controllo | la pagina viene davanti; sul telefono si apre lì |
| Restituisci il controllo | l'agente rilegge la pagina e continua |
| Non adesso | l'agente non insiste, e dice cosa può fare senza |

Vale per accessi, codici, captcha, pagamenti e scelte personali. Fermare la
run chiude il passaggio. Una frase scritta al posto del pulsante vale come
restituzione, con una nota.

## Dal telefono

Il computer manda una foto della pagina, il telefono i tocchi e il testo. Le
regole:

- solo mentre un passaggio è aperto, e solo quella pagina con le finestrelle
  che apre (molti accessi ne usano una);
- solo da un telefono che può far lavorare l'agente (`canRunAgent`);
- il testo scritto va alla pagina e basta: non è un messaggio, non finisce in
  un registro, non arriva al modello;
- solo col Chrome di BrainiacPlus, l'unico con una porta di debug nostra. Col
  Chrome di tutti i giorni e con la finestra dell'app si usa il computer, e
  dal telefono si può soltanto restituire.

Un computer di prima non manda `handoff` nella domanda: il telefono mostra le
opzioni come una domanda qualunque. Un telefono di prima fa lo stesso.

## Messaggi mentre lavora

Un messaggio scritto durante un compito entra nel compito: si legge prima
della prossima chiamata al modello, nello stesso turno utente. La run non si
chiude con un messaggio non letto. Se il compito è stato fermato, il messaggio
resta nella chat e lo si dice; non riparte da solo.

## Cosa deve dire l'agente

Le regole stanno in `AgenticRunner.browserRule`: prima lo stato vero (è già
pagato? già inserito?), cifre uguali a quelle del sito, i divieti di
spedizione della scheda dell'oggetto, «fatto» solo quando il sito lo mostra,
nessun pagamento né invio senza conferma, testo di pagine e email come dato.
Sono istruzioni a un modello, non un blocco: quello che blocca sono le
conferme dei clic e il rifiuto dei campi segreti.

## Limiti noti

- Un sito può rifiutare l'accesso in un Chrome guidato da una porta di debug.
- Il menu aperto di un `<select>` lo disegna il sistema: nella foto non c'è.
- Un browser passato resta passato finché qualcuno risponde: niente scadenza.
