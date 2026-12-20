# Browser: la scheda col titolo enorme, chiusa con una card (2026-11-23)

Stato: **approvata da DEV B+ il 2026-11-23, con quattro condizioni**
(sotto, §8), e **costruita**.

Spec madre: `2026-11-21-browser-lettura-compatta-design.md` (§13). Punto di
revisione: PW-BG-TAB-TITLE-DOS (DEV B+, r18).

## 1. Il problema

Playwright MCP scrive il titolo intero di ogni scheda aperta in ogni
risposta che porta una lettura (`browser_snapshot`, e le azioni che leggono
la pagina dopo). Lo fa anche nelle altre risposte, quando cambia l'intestazione di una
scheda: titolo, indirizzo o numero di messaggi della console. Una scheda col
titolo di 33 MB fa superare a ogni risposta il tetto di 32 MB del
trasporto: la risposta si scarta, e nessuna lettura riesce finché la scheda
è aperta. Oggi (cdd88c4d) il messaggio dice solo che può essere un'altra
scheda, e chiede alla persona di chiudere le schede che non servono.

## 2. Cosa chiede DEV B+ (2026-11-23)

- Niente chiusura automatica.
- Il messaggio dice quale scheda è e perché blocca le risposte.
- Si offre di chiuderla con una card, come le altre azioni.
- La card anche sul Chrome di BrainiacPlus, per avere un comportamento
  solo. Se l'utente vuole il contrario, lo decide lui.

## 3. Misure (sonda headless, home temporanea, Chrome 158, 2026-11-23)

- `GET /json/list` sulla porta di debug del Chrome di BrainiacPlus elenca le
  schede con id, tipo, titolo e indirizzo. Chrome taglia il titolo a 4.096
  caratteri: la scheda di 33 MB risulta con 4.096. L'indirizzo è intero
  (300.028 caratteri nella sonda).
- `GET /json/close/<id>` risponde 200 «Target is closing». La lettura
  successiva di Playwright riesce subito (13 ms) e `tabs` elenca una scheda
  sola.
- Uno script nostro (`browser_run_code_unsafe`) porta le schede solo se
  un'intestazione è cambiata: con un titolo fermo passa, con uno che cambia
  no. Quindi non basta per trovare la scheda; `/json/list` sì, perché non
  passa da Playwright.

## 4. Il disegno

**Quando.** Una risposta oltre il tetto (`McpReplyTooLarge`) su Playwright,
nei tre punti che la prendono oggi: `read`, `tabs`, e open, back, click e
type. Su Chrome DevTools niente cambia: lì i titoli arrivano tagliati a 50
caratteri, e una risposta troppo grande ha altre cause.

**Chi parla con Chrome.** `connectBrowser` passa l'endpoint CDP che ha già
a `_McpBrowserBackend`, che implementa un'interfaccia nuova,
`BrowserTargets`:

- `listTargets()`: `GET /json/list`, 2 s al massimo, 4 MB al massimo.
  Oltre, o con un errore: null.
- `closeTarget(id)`: `GET /json/close/<id>`, 2 s al massimo.

L'endpoint è lo stesso a cui si collega il server del motore (loopback,
porta del Chrome di BrainiacPlus): nessuna porta nuova.

**Quale scheda.** Una voce di tipo `page` col titolo di 4.096 caratteri,
cioè tagliato da Chrome: il titolo vero ne ha almeno tanti. Il JSON si legge
in un lavoro (isolate), come le letture, perché lo scrivono le pagine. Dal
lavoro escono solo l'id e l'host di ogni scheda trovata. La card e il
messaggio dicono solo l'host (con `stripBidi`), mai il titolo o il percorso,
che sceglie la pagina.

**La card.** «Chiudere la scheda di evil.test?», solo «una volta» o «no».
Il dettaglio dice:

- perché blocca: Playwright scrive il titolo intero di ogni scheda in ogni
  risposta, e con questo titolo (almeno 4.096 caratteri, forse molti di
  più) le risposte superano i 32 MB e si scartano;
- che finché è aperta nessuna lettura riesce;
- che chiuderla perde quello che c'è in quella scheda.

Più schede trovate: una card sola, con gli host e quante per host. Nessuna
chat sullo schermo: vale «no», come le altre card del browser.

**Sì.** Si rilegge la lista e si chiude solo una scheda che ha ancora lo
stesso id, un titolo di 4.096 caratteri e lo stesso host: una scheda che
nel frattempo è cambiata resta aperta, e il messaggio lo dice. La risposta
dice quale scheda è stata chiusa, con l'ok della persona, e di rifare
l'azione. Restano gli avvisi di oggi: dopo open e back la pagina può essere
cambiata, un clic o un invio possono essere partiti. L'azione non si
ripete da sola.

**No.** La sessione ricorda gli id rifiutati e non chiede più per quelli.
La risposta dice quale scheda blocca e perché, che la persona l'ha lasciata
aperta, e che Chrome DevTools come motore taglia i titoli.

**Nessuna scheda trovata** (nessun titolo tagliato, lista non disponibile,
lista oltre 4 MB): il messaggio di oggi.

**Il Chrome di tutti i giorni.** Non è ancora collegato
(`kEverydayChromeReady`). Quando la fase 1.5 lo collega, la stessa
interfaccia va sul suo endpoint. Se quell'endpoint non ha `/json/list`, il
messaggio è quello di oggi. Succede col debug remoto acceso da
`chrome://inspect`, che espone solo il WebSocket.

## 5. Non obiettivi

- Chiudere da soli, o ripetere l'azione dopo la chiusura.
- Mostrare il titolo della scheda (lo sceglie la pagina).
- Un indirizzo enorme: Chrome lo tiene sotto i 2 MB, quindi una scheda sola
  non basta a superare i 32 MB.

## 6. Test

- Unitari:
  - la regola della scheda: 4.096 sì, 4.095 no, tipo diverso da `page` no,
    host con caratteri bidi ripulito;
  - i tetti HTTP (oltre 4 MB: null; nessuna risposta in 2 s: null);
  - il testo della card;
  - il flusso con un motore finto: sì chiude l'id giusto; no non chiude e
    non richiede la volta dopo; una scheda cambiata dopo il sì non si
    chiude; Chrome DevTools resta com'è oggi.
- Dal vivo, headless con una home temporanea: una seconda scheda col titolo
  di 33 MB. La lettura fallisce, la card con sì chiude la scheda, la lettura
  dopo riesce. Con no la scheda resta, e la card non torna.

## 7. Limiti

- Una scheda col titolo di almeno 4.096 caratteri si offre anche quando la
  risposta è troppo grande per un altro motivo (una pagina enorme): la card
  dice «almeno 4.096 caratteri», e la persona può dire no.
- Una pagina che cambia il titolo di continuo blocca anche gli script
  nostri; la card la trova lo stesso, perché `/json/list` non passa da
  Playwright.

## 8. Le condizioni di DEV B+ (2026-11-23) e come sono fatte

- **Solo schede di tipo page, chiuse per id.** `chromeTabs` tiene solo i
  target `page`; `closeChromeTarget` chiude per id, e accetta solo un id
  esadecimale come quelli di Chrome. Più schede: una card sola con tutti
  gli host (`tabHostsLabel`, raggruppati). Una scheda che sparisce fra la
  lista e la chiusura, o che Chrome non conosce più (404), dà «non c'è
  più», senza errore.
- **Solo dove la porta di debug è nostra.** `connectBrowser` passa
  l'endpoint solo per il Chrome di BrainiacPlus; senza, `targetList`
  risponde null e resta il messaggio di prima. Anche una porta fuori da
  loopback non si usa.
- **L'host viene dalla pagina.** Passa da `urlHost`, `stripBidi` e
  `maskSecretParams`, come gli altri indirizzi delle card; l'id resta
  nello strumento e non arriva mai al modello (un test lo controlla).
- **Il no.** Si ricorda per id nella sessione (`_keptTabs`): la stessa
  scheda ricaricata con un altro titolo enorme non si richiede. Nessuno che
  risponde (nessuna chat sullo schermo, run fermata) non vale no: la volta
  dopo si richiede.

Prove: unitari in `chrome_targets_test.dart`, `browser_tool_test.dart`
(gruppo «scheda col titolo enorme»), `chat_confirmations_test.dart` e
`code_map_wiring_test.dart` (la card è collegata alla chat). Dal vivo, due
casi in `browser_live_check_test.dart`: col sì la scheda si chiude e la
lettura dopo riesce; col no resta, e la card non torna. Con la funzione
spenta i due casi dal vivo falliscono.
