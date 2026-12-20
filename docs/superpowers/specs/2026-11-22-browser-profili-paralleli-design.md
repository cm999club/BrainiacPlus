# Profili e più Chrome insieme — design

Data: 2026-11-22. Stato: **approvata dall'utente il 2026-11-22** («Approva tutto,
procedi», girata da DEV B+).

**Fermata dall'utente il 2026-11-24** («No, fermati qui», girata da DEV B+): il
piano si ferma qui, senza misura ripetibile, senza terzo motore e senza profili
paralleli, e il binario pinchtab non si esegue. Il codice già scritto per il piano (la
misura e il ponte col client PinchTab, da aee0d5ca a c5f1b106, più cd2bc4e8) resta
sul ramo `claude/pinchtab-eval-b65e39`, fuori da main. Le correzioni del browser nate
in questo lavoro sono in main (4336b8f8). Questa spec resta come registro di cosa
era stato deciso.

Origine: alla domanda su PinchTab l'utente ha scelto tutte e tre le strade («Fai tutto
aggiungi anche altri test, migliora benchmark, e implementa terzo motore», girata da
DEV B+). Questa spec è la terza: portare nell'app ciò che PinchTab fa bene, cioè **più
profili con l'accesso salvato e più Chrome insieme**, sopra i motori di oggi e senza il
suo demone. Le altre due: `2026-11-22-browser-misura-ripetibile-design.md` e
`2026-11-22-browser-motori-riserva-design.md`. Le scelte segnate *(scelta mia)* le ho
prese io su delega dell'utente e sono raccolte in §10.

## 1. Oggi

- Un profilo del Chrome di BrainiacPlus è una cartella `~/.brainiac/browser/<id>`
  (`BrainiacChrome`), con un Chrome suo (`DedicatedChrome`, porta scelta da Chrome e
  scritta in `DevToolsActivePort`). Gli accessi ai siti restano nella cartella.
- La card «Dove lavoro?» offre un profilo per ogni account Google del Chrome di tutti i
  giorni (`mario@gmail.com` → `mario-gmail-com`) e «nuovo profilo». «Nuovo profilo» però è
  sempre la stessa cartella, `profilo` (`kBrowserFallbackChoice`): la seconda volta non è
  nuovo.
- In Impostazioni → Strumenti → Browser c'è solo il campo «Profilo», il nome della
  cartella di default. Non c'è un elenco dei profili. Non si può crearne uno con un nome,
  aprirlo per accedere ai siti prima che serva all'agente, rinominarlo o eliminarlo.
- La scelta vale per progetto, o per la chat libera, in `~/.brainiac/browser.json`;
  l'azione `switch` la dimentica e la card ricompare.
- Il profilo `profilo` non è solo una cartella: una scelta salvata con quell'id vuol
  dire «il profilo di default delle impostazioni» (`connectBrowser` la manda al nome
  scelto in «Profilo»). È anche la riga «nuovo profilo» della card.
- Oggi una sola run usa il browser alla volta. La chat fa un compito per volta
  (`_refusedWhileBusy`), il telefono passa dalla stessa chat e viene rifiutato mentre
  lavora (`PhoneChatActions._requireIdle`), e le run in background non hanno il browser:
  lo passa solo la chat. Più Chrome restano aperti, uno per profilo usato, ma lavorano
  uno alla volta.
- La sessione del browser vive quanto il runner della chat e non si chiude a fine run;
  quando il runner si ricostruisce, la vecchia resta accesa (la spec dei motori, fase 1,
  la chiude).
- Se due run usassero lo stesso profilo, userebbero lo stesso Chrome con due server del
  motore. Playwright MCP, collegato via CDP, lavora nel contesto di default
  (`browser.contexts()[0]`) e nelle sue schede; Chrome DevTools MCP parte dalla prima
  scheda. Probabilmente guiderebbero la stessa scheda. Va verificato dal vivo (fase 0).

## 2. Obiettivi

- **Q1.** Profili con un nome scelto dalla persona, ognuno con i suoi accessi salvati, che
  lei vede, apre per accedere ai siti, rinomina ed elimina.
- **Q2.** La card «Dove lavoro?» offre i profili che esistono e un profilo davvero nuovo.
- **Q3.** Più Chrome insieme, al lavoro davvero: le run in background usano il browser
  (decisione già presa dall'utente nella spec del 18 novembre: «il browser sarà permesso
  anche in background»), ognuna nel profilo del suo progetto, mentre la chat lavora nel
  suo. Due run non lavorano mai insieme nello stesso profilo, e la seconda lo sa subito.
- **Q4.** La persona vede quali Chrome sono aperti e li chiude, per tenere a bada la RAM.
- **Q5.** I permessi dell'agente non cambiano: non sceglie, non crea e non elimina
  profili. `switch` chiede sempre alla persona.

## 3. Non obiettivi

- Copiare accessi fra profili, o importare cookie dal Chrome di tutti i giorni.
- Stealth, CAPTCHA, proxy e le altre funzioni di PinchTab.
- Il Chrome di tutti i giorni (fase 1.5 della spec del 18 novembre).
- Più run nello stesso profilo, ognuna nella sua scheda: chiederebbe di legare ogni
  azione a una scheda, e oggi Playwright e Chrome DevTools scelgono le schede per indice.
  Si riparla dopo la spec dei motori, se PinchTab entra (ha l'id della scheda in ogni
  richiesta).

## 4. Anti-obiettivi (fallimento anche se «funziona»)

- Una run che legge o agisce nella scheda di un'altra run.
- Un profilo eliminato senza che la persona sappia che perde gli accessi salvati, o
  eliminato mentre il suo Chrome è aperto.
- Dati di un profilo dentro un progetto, o un agente che sceglie, crea o elimina profili.
- Un elenco dei profili che rallenta l'apertura delle impostazioni: la dimensione su disco
  si calcola dopo.
- Un nome di profilo che finisce in un percorso: il nome è solo da mostrare, la cartella
  usa l'id.

## 5. Vincoli

- Dart, nessun pacchetto nuovo. Il modello dei profili è Dart puro in `lib/core/browser/`.
- Gli id seguono `BrainiacChrome.isValidId`; le cartelle restano in
  `~/.brainiac/browser/`. I nomi da mostrare stanno in `~/.brainiac/browser/profiles.json`
  (`schema: 1`), mai nel progetto, scritto con un file temporaneo e poi rinominato, come
  `browser.json`.
- I file locked non si toccano. Le aree di DEV B+ (`device_link`, `features/devices`,
  `features/phone`, `features/automation`) non si toccano.
- DEV B+ va avvisata prima di toccare `browser_tool.dart` (fase 3).

## 6. Strade considerate

- **A. Profili gestiti dall'app, e un profilo per run alla volta.** *Scelta.* Riusa il
  Chrome per profilo di oggi; aggiunge l'elenco, la card e una prenotazione del profilo per
  la durata della run.
- **B. Un Chrome per run, con una copia del profilo.** Scartata: copiare un profilo con i
  cookie è pesante, gli accessi si separano, e Chrome blocca una cartella aperta due
  volte.
- **C. Il server di PinchTab con i suoi profili e le sue istanze.** Scartata: Chrome suoi
  e un demone, mentre la strada scelta dall'utente era «senza il suo demone».
- **D. Una scheda per run nello stesso profilo.** Rimandata (§3).

## 7. Il disegno

### 7.1 Il registro dei profili

`lib/core/browser/browser_profiles.dart`, Dart puro:

- `list()`: le cartelle di `~/.brainiac/browser/` con un id valido, unite ai nomi di
  `profiles.json`. Senza nome si mostra l'id; per gli id venuti da un account Google,
  l'email.
- `create(name)`: un id nuovo dal nome (`BrainiacChrome.idFrom`), con `-2`, `-3`… se
  esiste già; crea la cartella e scrive il nome.
- `rename(id, name)`: cambia solo il nome da mostrare; la cartella resta.
- `delete(id)`: rifiuta se il Chrome del profilo è aperto, o se una run lo sta usando
  (§7.4). Altrimenti cancella la cartella, toglie il nome e fa dimenticare le scelte di
  `browser.json` che puntano a quel profilo: dove servirà, la card ricomparirà.
- `usedBy(id)`: i progetti e la chat libera che l'hanno scelto, letti da `browser.json`.
- `isOpen(id)`: `DevToolsActivePort` più la prova dell'endpoint, come
  `DedicatedChrome.ensureRunning`.
- `close(id)`: chiude il Chrome del profilo con `Browser.close` via CDP (l'indirizzo
  `webSocketDebuggerUrl` di `/json/version`). Rifiuta se una run lo sta usando.

### 7.2 L'elenco nelle impostazioni

Impostazioni → Strumenti → Browser, sezione «Profili»:

- una riga per profilo: nome, «aperto» o «chiuso», dove si usa, dimensione su disco
  calcolata dopo l'apertura della sezione;
- **Nuovo profilo**: chiede il nome e crea la cartella;
- **Apri**: avvia il Chrome del profilo con la finestra, per accedere ai siti. Se è già
  aperto senza finestra, lo dice e offre «Chiudi» prima;
- **Chiudi**, **Rinomina**;
- **Elimina**, con conferma: «Eliminare il profilo X? Si perdono gli accessi salvati ai
  siti, e non si può annullare.» *(scelta mia)*
- il campo «Profilo» di oggi diventa «Profilo predefinito», un menu fra i profili
  dell'elenco; il valore salvato resta lo stesso id.

### 7.3 La card «Dove lavoro?» e il profilo predefinito

- Una scelta è **il predefinito** (segue il profilo scelto nelle impostazioni) oppure
  **un profilo preciso** (quella cartella, sempre). `browser.json` passa allo `schema: 2`
  con `{"mode": "brainiac-default"}` per il predefinito; una scelta dello schema 1 con
  `profile: "profilo"` diventa il predefinito, come si comportava; nello schema 2
  `profile` è sempre la cartella esatta. Una build vecchia che legge lo schema 2 vede
  «nessuna scelta» e mostra la card: la direzione sicura *(scelta mia)*.
- Una riga «Profilo predefinito (nome)» e una riga per ogni altro profilo che esiste.
- Le righe degli account Google che non hanno ancora un profilo, come oggi.
- **Nuovo profilo** crea davvero un profilo nuovo, con un nome «Profilo N» che la persona
  cambia dopo nelle impostazioni *(scelta mia)*.
- Se la card non la vede nessuno, la run usa il predefinito senza salvarlo, come oggi.

### 7.4 Un profilo, una run alla volta

- `ProfileLeases`, una per l'app (come `SubmitMemory.shared`): una run prende il profilo
  al primo uso del browser e lo rende **a fine run** (`AgentToolExecutor.endRun`), anche
  se finisce per errore o viene fermata. La prenotazione non dipende dalla sessione, che
  può restare accesa fra una run e l'altra *(scelta mia)*.
- Se il profilo è già preso, l'apertura non avvia niente e risponde all'agente:
  «Il Chrome del profilo «X» sta lavorando per un'altra chat. Aspetta che finisca, o fai
  scegliere un altro profilo alla persona con `switch`.» *(scelta mia: si rifiuta subito,
  niente attese dentro la run)*
- Profili diversi lavorano insieme senza limiti fissi; la persona vede e chiude i Chrome
  aperti dall'elenco (§7.2) *(scelta mia: nessun tetto al numero di Chrome)*.
- La chat del telefono passa dallo stesso controllore della chat, quindi dalla stessa
  regola.

### 7.5 Il browser nelle run in background

- La coda in background passa anche lei una `BrowserSession` alle sue run *(scelta mia,
  sulla decisione dell'utente del 18 novembre)*:
  - il profilo è la scelta salvata del progetto, o il predefinito; mai una card, perché
    non c'è nessuno a guardare;
  - nessuno conferma: `confirmClick` e `confirmType` sono nulli, quindi tutto ciò che
    chiede una card si rifiuta con la frase di oggi («nessuno può darla»). Restano le
    letture e le azioni senza card: su Playwright i link liberi e i campi semplici, su
    Chrome DevTools solo le letture (lì ogni azione chiede);
  - `switch` si rifiuta: cambiare profilo lo decide la persona;
  - la prenotazione (§7.4): se la chat sta usando quel profilo, la run in background lo
    sa subito e va avanti senza browser.
- Il piano di una run in background (plan mode della coda) resta com'è: il browser vi
  entra solo con le letture.

## 8. Fasi

0. **Prova dal vivo** (senza finestra, home temporanea): due sessioni sullo stesso
   profilo con Playwright e con Chrome DevTools, per vedere se guidano davvero la stessa
   scheda; e `Browser.close` che chiude il Chrome di un profilo.
1. Registro dei profili e sezione «Profili» nelle impostazioni.
2. La card con i profili che esistono, il predefinito, il profilo davvero nuovo, e
   `browser.json` allo schema 2.
3. La prenotazione del profilo (`ProfileLeases`), dopo il riordino della spec dei motori
   (fase 1). DEV B+ va avvisata prima.
4. Il browser nelle run in background (§7.5).
5. Revisione avversaria a giri, finché non restano critici o importanti.

## 9. Test

- Unitari del registro, su una home temporanea: elenco con e senza `profiles.json`, id
  unici, nome che non entra nel percorso, rinomina, eliminazione rifiutata con Chrome
  aperto o profilo in uso, scelte dimenticate dopo l'eliminazione, file rovinato letto
  come «nessun nome».
- Unitari della prenotazione: prendere e rendere, secondo richiedente rifiutato, resa
  a fine run anche su errore o stop.
- Unitari di `browser.json`: lo schema 1 con `profilo` diventa il predefinito, lo schema 2
  tiene la cartella esatta, un file rovinato vale «nessuna scelta».
- Unitari della coda in background: la sessione senza card, le azioni che chiedono
  rifiutate, `switch` rifiutato, profilo occupato dalla chat.
- Widget: la sezione «Profili» (righe, conferma dell'eliminazione, menu del predefinito)
  e la card con i profili.
- Dal vivo: due sessioni sullo stesso profilo, la seconda rifiutata; due profili diversi,
  due Chrome che leggono insieme; «Chiudi» che chiude un Chrome; una run in background che
  legge mentre la chat lavora in un altro profilo.

## 10. Scelte mie (su delega dell'utente)

- Un profilo per run alla volta, invece di una scheda per run.
- Una seconda run sullo stesso profilo è rifiutata subito, con una frase che dice cosa
  fare.
- Nessun tetto al numero di Chrome: la persona li vede e li chiude dall'elenco.
- «Nuovo profilo» nella card crea un profilo «Profilo N»; il nome si cambia dopo.
- La conferma dell'eliminazione dice che si perdono gli accessi e che non si annulla.
- I nomi dei profili in `~/.brainiac/browser/profiles.json`, mai nel progetto.
- La prenotazione dura una run; la sessione può durare di più.
- «Il predefinito» diventa una scelta a sé (`browser.json` schema 2); la vecchia scelta
  `profilo` si migra in quella.
- Il browser nelle run in background, senza card: solo letture e azioni che non chiedono.
