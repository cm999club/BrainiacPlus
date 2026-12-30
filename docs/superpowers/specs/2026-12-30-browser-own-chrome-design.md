# Il browser è il Chrome della persona (2026-12-30)

Richiesta dell'utente: togliere le opzioni «browser di BrainiacPlus»,
lasciare i profili del suo Google Chrome, e rifare aspetto e flusso di tutta
la gestione del browser, dialoghi e popup compresi.

## Cosa si sceglie

«Dove lavoro?» (card dell'agente) e «Quale Chrome apro?» (globo della chat)
mostrano solo i profili di Chrome e di Chromium della persona. Non ci sono più
la finestra di BrainiacPlus, i Chrome di BrainiacPlus e «Nuovo profilo».

- Una scelta salvata prima che non c'è più (o un profilo cancellato) non è un
  errore: si richiede, e la scelta nuova la sostituisce.
- Chrome installato e mai aperto: una riga che lo apre. Senza Chrome: dice
  come averlo, con «Scarica Chrome».
- Saltare la card non apre niente. Prima ripiegava sul Chrome di BrainiacPlus.

## Collegarlo

Chrome lascia entrare un programma solo se la persona accende «Allow remote
debugging for this browser instance» in `chrome://inspect/#remote-debugging`
(Chrome ≥ 144), e poi chiede il permesso a ogni collegamento. Non si aggira:
si accompagna.

- **«Collega il tuo Chrome»**: una guida sola (`chrome_link_guide.dart`) nella
  card della run, nel dialogo dal globo, dalla scelta e dalle impostazioni. La
  pagina non si può aprire da fuori, quindi l'app copia l'indirizzo e apre
  Chrome. Lo stato si guarda ogni 2 s: acceso l'interruttore, la run riparte.
- L'interruttore resta acceso fra un avvio e l'altro
  (`devtools.remote_debugging.user-enabled` in `Local State`): dopo, l'agente
  apre Chrome da sé.
- Le schede nuove nascono nell'ultimo profilo usato: se non è quello scelto,
  prima si apre una sua finestra.
- Mentre Chrome aspetta il permesso il globo dice «Premi «Consenti» in
  Chrome». Un «Annulla» (403) è un no, e l'agente non riprova.

## La riserva

Il Chrome di BrainiacPlus resta, fuori dalle scelte, dove il permesso non lo
darebbe nessuno: una run chiesta dal telefono, e una run senza chat sullo
schermo e senza una scelta. Tornata al computer, la chat torna al Chrome
scelto. Le sue impostazioni stanno in «Chrome di riserva», chiuse.

## Cosa si perde

- La finestra accanto alla chat e «Importa gli accessi da Chrome» non si
  aprono più dal globo. Il codice c'è ancora; gli Artefatti tengono «Apri
  nella finestra».
- Dal telefono non si usa il Chrome della persona.
- Il profilo scelto dice dove nascono le schede, non cosa vede l'agente: vede
  tutte le schede aperte. La guida lo scrive.

## Verificato

Con un Chrome for Testing 159 vero su Linux, coi due motori: chiuso → aperto
nel profilo scelto → permesso → pagina letta; «Annulla» → rifiuto. Su macOS e
Windows solo i percorsi, coi test; il Chrome della persona da provare.
