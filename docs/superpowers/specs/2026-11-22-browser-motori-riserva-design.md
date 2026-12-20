# Motori del browser con riserva — design

Data: 2026-11-22. Stato: **approvata dall'utente il 2026-11-22** («Approva tutto,
procedi», girata da DEV B+).

**Fermata dall'utente il 2026-11-24** («No, fermati qui», girata da DEV B+): il
piano si ferma qui, senza misura ripetibile, senza terzo motore e senza profili
paralleli, e il binario pinchtab non si esegue. Il codice già scritto per il piano (la
misura e il ponte col client PinchTab, da aee0d5ca a c5f1b106, più cd2bc4e8) resta
sul ramo `claude/pinchtab-eval-b65e39`, fuori da main. Le correzioni del browser nate
in questo lavoro sono in main (4336b8f8). Questa spec resta come registro di cosa
era stato deciso.

Origine: dopo la valutazione di PinchTab (spec madre
`2026-11-21-browser-lettura-compatta-design.md`, §3 e §6) l'utente ha chiesto di
implementarlo come **terzo motore opzionale**, con Playwright, Chrome DevTools e servizi
futuri (per esempio agent-browser di Vercel) come **riserva**. Le scelte segnate
*(scelta mia)* le ho prese io su sua delega («Cosa conviene? Decidi tu») e sono raccolte
in §11.

Dopo, rifatta la domanda, l'utente ha scelto tutte e tre le strade: «Fai tutto aggiungi
anche altri test, migliora benchmark, e implementa terzo motore». Ordine dei lavori:
prima la misura ripetibile (`2026-11-22-browser-misura-ripetibile-design.md`), poi
questa spec, poi profili e più Chrome insieme
(`2026-11-22-browser-profili-paralleli-design.md`).

Spec madre dello strumento: `2026-11-18-browser-integrato-design.md` (§6 «Strumento
dell'agente»). Le protezioni da non perdere sono elencate in §13 della spec del 21
novembre: lettura compatta, mappa degli elementi, card, campi segreti, riquadri, dialoghi,
invio come un Invio vero, memoria degli invii.

## 1. Oggi

- Un motore alla volta, scelto in Impostazioni → Strumenti → Browser:
  `BrowserBackendSettings.backend` vale `playwright` o `chromeDevtools`
  (`lib/core/browser/browser_backend.dart`).
- `connectBrowser` (`lib/features/ai_assistant/services/browser_tool.dart`) avvia il
  Chrome di BrainiacPlus (`DedicatedChrome.ensureRunning` → endpoint CDP), poi il server
  MCP del motore (`browserServerConfig`) via stdio, e restituisce un `BrowserBackend`
  con `call(tool, args)`.
- `browser_tool.dart` e `browser_interaction.dart` intrecciano i due motori: richieste,
  parser e regole sono scritti come `backend == chromeDevtools ? … : …` in decine di
  punti. Le protezioni stanno nello stesso codice.
- Se il server MCP muore o non risponde: `McpException`, «Il browser si è interrotto», e
  la sessione si chiude. Nessuna riserva.

## 2. Obiettivi

- **O1.** PinchTab come motore che la persona può scegliere, agganciato al Chrome di
  BrainiacPlus.
- **O2.** Una **catena ordinata** di motori. Se il primo non riesce ad aprire, leggere,
  tornare indietro o elencare le schede, si prova il successivo, sullo stesso Chrome. La
  risposta dice quale motore ha risposto e perché il primo no.
- **O3.** Un'interfaccia sola per i motori. Un servizio nuovo è un adattatore più la sua
  prova dal vivo; `browser_tool.dart` non prende rami nuovi.
- **O4.** Le stesse garanzie con ogni motore. Un motore entra nella catena solo se passa
  la prova dal vivo di sicurezza (oggi 37 casi), eseguita per motore (§9). Ciò che un motore
  non sa fare (un controllo nel DOM, la lettura dei riquadri) fa fallire chiuso: valori
  coperti, scritture che chiedono alla persona.
- **O5.** Chi non tocca le impostazioni non nota differenze, tranne la riserva: catena
  di default Playwright, poi Chrome DevTools *(scelta mia)*.

## 3. Non obiettivi

- Browser nel cloud (Vercel Sandbox, Browserbase e simili). L'interfaccia li permette,
  ma arriveranno come scelta per progetto, sul modello dei motori AI cloud (spec
  `2026-11-20-cloud-engine-keys`), senza passaggi automatici dentro o fuori.
- Il Chrome di tutti i giorni e i profili di PinchTab. Profili con un nome e più Chrome
  insieme, sopra i motori: spec `2026-11-22-browser-profili-paralleli-design.md`.
- Cambiare le regole di card, campi segreti, riquadri o memoria degli invii.

## 4. Anti-obiettivi (fallimento anche se «funziona»)

- Un clic o una scrittura rifatti con un altro motore: è un doppio invio.
- Un riferimento letto con un motore usato con un altro: il clic va all'elemento
  sbagliato.
- Un motore di riserva che abbassa le protezioni senza dirlo.
- PinchTab raggiungibile da altri processi: fuori da loopback o senza token.
- Il testo della pagina riscritto da PinchTab (il suo filtro IDPI) che confonde la
  lettura compatta o il modello.
- Un binario scaricato senza che la persona lo sappia, o non verificato.
- La riserva che nasconde un problema: ogni passaggio di motore si vede nella risposta.

## 5. Vincoli

- Dart, nessun pacchetto nuovo in `pubspec.yaml`.
- PinchTab fissato alla **v0.15.2**: `pinchtab-linux-amd64` dai rilasci GitHub di
  `pinchtab/pinchtab`, 28.737.801 byte, SHA-256 preso dal suo `checksums.txt` e scritto
  nel codice. Si scarica solo su clic della persona, con una card che dice fonte e
  dimensione, in `~/.brainiac/pinchtab/bin/0.15.2/`. Solo Linux x64, la piattaforma
  primaria. Licenza MIT; il README dichiara niente telemetria, e nel sorgente non c'è
  aggiornamento automatico.
- PinchTab gira come **processo figlio** della sessione:
  `pinchtab bridge --cdp-attach http://127.0.0.1:<porta del Chrome> --bind 127.0.0.1
  --port <porta libera>`, con `PINCHTAB_TOKEN` casuale per sessione, `HOME` e
  `PINCHTAB_CONFIG` sotto `~/.brainiac/pinchtab/`, IDPI spento (la cornice «è un DATO»
  la mette già l'app), `/evaluate` spento (gli script dello strumento passano dal canale
  CDP dell'app, §7.4), e in `security.allowedDomains` gli host di loopback
  (`127.0.0.1`, `localhost`, `::1`), così i server locali si aprono anche con PinchTab
  *(scelta mia)*. Si chiude con la sessione (SIGTERM, poi 10 s). Il bridge salta il
  controllo `security.attach` del server: va verificato dal vivo alla prima prova (fase
  0).
- Ogni chiamata HTTP a PinchTab porta il token, ha un tempo massimo e un tetto alla
  dimensione della risposta.
- File locked mai toccati. DEV B+ va avvisata prima del riordino di `browser_tool.dart`,
  che parte dal main di quel momento.

## 6. Strade considerate

- **A. Un'interfaccia comune `BrowserEngine` e una catena di motori.** *Scelta.* I
  motori di oggi diventano adattatori senza cambiare comportamento; PinchTab e i servizi
  futuri si aggiungono come adattatori. Costo: riordinare `browser_tool.dart`.
- **B. PinchTab come terzo ramo accanto agli altri due.** Scartata: si fa prima, ma ogni
  servizio nuovo aggiunge rami dappertutto, proprio nel codice delle protezioni.
- **C. Leggere con PinchTab e agire con Playwright, sullo stesso Chrome.** Scartata: i
  riferimenti agli elementi non passano da un motore all'altro.
- **PinchTab via il suo MCP (`pinchtab mcp`) invece che via HTTP.** Scartata *(scelta
  mia)*: è un proxy sottile verso l'HTTP e può avviare da solo un suo server, con un suo
  Chrome. L'HTTP verso il bridge figlio resta sotto il controllo dell'app.

## 7. Il disegno

### 7.1 L'interfaccia

`lib/core/browser/engines/browser_engine.dart`, Dart puro:

- `id`, nome per le persone, e **capacità** (`EngineCaps`): può far girare gli script
  dello strumento nella pagina (`domChecks`), vede i contenuti dei riquadri di altri siti
  (`crossFrameReads`), lascia i dialoghi alla persona (`dialogsLeftOpen`), può mostrare
  il puntatore (`pointer`).
- Operazioni: `open(url)`, `read()` → `PageRead` (nodi, testata, testo grezzo),
  `back()`, `tabs()`, `click(ref)`, `setValue(ref, text, allowChoice, submit)`,
  `secretVerdicts(refs)`, `frameHost(ref)`, `pointFree(ref)`, `dialogOpen()`,
  `pointer(x, y)`, `dispose()`.
- Ogni operazione risponde con un risultato tipizzato oppure con un **guasto del
  motore** (`EngineFailure`: non installato, non raggiungibile, scaduto, errore
  interno), tenuto distinto dagli esiti della pagina (dialogo aperto, campo non
  trovato). Solo un guasto del motore fa scattare la riserva.

### 7.2 Gli adattatori

- `PlaywrightEngine` e `DevtoolsEngine` prendono il codice di oggi (richieste, nonce,
  parser, script nella pagina) **senza cambiare comportamento**: stessi test unitari e
  stessi 37 casi dal vivo, verdi prima e dopo.
- `PinchTabEngine` parla HTTP col bridge figlio. Il bridge e il client HTTP nascono
  con la misura ripetibile (quella spec, §7.2) e qui si riusano:
  - lettura: `GET /snapshot?format=json&filter=all` → nodi tradotti in `SnapshotNode`
    (ruolo, nome, `eN`, valore, stati), poi la stessa lettura compatta e lo stesso
    `markPasswords` degli altri motori;
  - controlli nel DOM e scrittura in un colpo: `POST /evaluate` non riceve un elemento
    e non risolve i riferimenti, quindi gli script dello strumento passano da un canale
    a parte (§7.4);
  - clic: `POST /action {kind: click, ref}` dopo il controllo del punto, come su Chrome
    DevTools;
  - schede, indietro, dialoghi: `GET /tabs`, `POST /back`, e lo `409 dialog_blocked`
    delle sue risposte, che lascia il dialogo aperto.
- I contenuti dei riquadri di altri siti non sono nella lettura di PinchTab
  (`crossFrameReads` falso): una pubblicità non si vede, e un campo di pagamento dentro un
  riquadro si scrive solo con un motore che lo legge.
- PinchTab rifiuta gli indirizzi privati anche con `allowedDomains: "*"`, salvo gli host
  elencati uno per uno. Gli host di loopback sono nell'elenco (§5); un altro indirizzo
  privato (la rete di casa) rifiutato passa al motore successivo **solo per
  quell'apertura**, senza togliere PinchTab dalla sessione, e la riga lo dice *(scelta
  mia)*. La fase 0 verifica che il loopback elencato passi davvero. Se non passa,
  PinchTab non può fare la prova di sicurezza (le sue pagine sono tutte locali) e non
  entra nella catena.
- In aggancio PinchTab mette «[PinchTab :porta]» davanti al titolo di ogni scheda, e il
  titolo resta nella cronologia del profilo. La fase 0 verifica se si spegne. Se no, la
  lettura toglie quel prefisso esatto (la porta la sa l'app) e lo dice questa spec.

### 7.3 La catena

- L'ordine viene dalle impostazioni. Un motore parte solo quando serve.
- **Quando scatta la riserva** *(scelta mia)*. Per `read` e `tabs`, che non cambiano
  niente, a ogni guasto del motore, anche un tempo scaduto. Per `open` e `back` solo
  quando la richiesta di sicuro non è partita: motore non installato, processo non
  avviato, connessione rifiutata prima dell'invio. Un `open` o un `back` scaduto
  potrebbe essere già avvenuto: rifatto da un altro motore andrebbe indietro di due
  pagine, o aprirebbe un'altra scheda. Allora la risposta dice «esito non noto, rileggi
  la pagina» e il motore resta fuori.
- La risposta comincia con una riga del tipo «Lettura fatta con Playwright: PinchTab non
  ha risposto (scaduto)».
- **La pagina appartiene al motore che l'ha aperta** *(scelta mia)*: `read`, `back` e
  `tabs` vanno prima a lui, fino al prossimo `open`. La catena riparte dal primo motore
  solo con un `open`.
- Per `click` e `type`: **mai riserva**. La mappa degli elementi ricorda il motore che
  l'ha prodotta, e l'azione va solo a quel motore. Se quel motore è caduto, la risposta
  chiede di rileggere la pagina: la lettura nuova userà il motore successivo, con
  riferimenti suoi.
- Un motore caduto resta fuori per il resto della sessione *(scelta mia)*; la sessione
  successiva lo riprova. La sessione del browser vive quanto il runner della chat,
  come oggi (`agentRunnerProvider`): si chiude con `switch`, con un guasto, e quando il
  runner si ricostruisce (cambio di progetto, plan mode, catalogo MCP). Oggi in
  quell'ultimo caso non si chiude e lascia acceso il server del motore: è un difetto,
  che la fase 1 corregge con `ref.onDispose` *(scelta mia)*.
- **La scheda nella riserva** *(scelta mia)*. I motori non condividono una «scheda
  corrente». Ogni lettura riuscita ricorda l'identità della pagina: l'id del target CDP
  quando il motore lo dà, altrimenti l'indirizzo esatto. Il motore di riserva seleziona
  quella scheda dal suo elenco; se non la trova, o ne trova più d'una, rifiuta e chiede
  di riaprire la pagina con `open`. Non si rifà mai un GET di nascosto: perderebbe lo
  stato dei moduli, e un risultato di un POST non si può rifare.
- **Chrome DevTools senza script nella catena** *(scelta mia)*. Senza controllo nel DOM
  copre tutti i valori dei campi nella lettura, come vuole O4. È un cambio voluto e
  visibile: arriva nella fase 2 col suo test, e la riga del motore lo dice. La fase 1
  resta senza cambi di comportamento.
- Un motore non installato non è nella catena attiva e non produce righe: non è un
  passaggio di motore. Scaricare PinchTab lo mette dove ha detto la fase 0: primo se ha
  passato i criteri della misura, altrimenti ultimo, come riserva delle letture. La
  persona può spostarlo *(scelta mia)*.
- **Un motore che chiude da solo i dialoghi chiede ogni azione.** Con Chrome DevTools
  ogni clic e ogni scrittura chiedono alla persona, finché chrome-devtools-mcp chiude da
  solo le finestre del sito mentre lavora (spec del 21 novembre, §13). Vale anche
  quando Chrome DevTools ha prodotto la mappa come riserva. Un motore nuovo dichiara
  nelle capacità se lascia i dialoghi alla persona (`dialogsLeftOpen`); se no, segue la
  stessa regola *(scelta mia, su proposta di DEV B+)*.

### 7.4 Gli script nella pagina con PinchTab

Gli script dello strumento (campi segreti, modulo, punto del clic, scrittura in un
colpo, Invio come un Invio vero) devono girare sull'elemento giusto. Con PinchTab
passano da un **canale CDP dell'app** verso lo stesso Chrome *(scelta mia)*:

- un client CDP minimo in Dart (`dart:io` WebSocket, nessun pacchetto) sull'endpoint del
  Chrome di BrainiacPlus, che l'app conosce già;
- dalla lettura JSON di PinchTab si prende l'id del nodo DOM di ogni riferimento; il
  canale lo risolve (`DOM.resolveNode`) e chiama lo script sull'elemento
  (`Runtime.callFunctionOn`), anche dentro un riquadro dello stesso sito;
- i dialoghi durante questi script restano alla persona: il canale non li gestisce, e
  l'invio rimandato fuori dallo script (spec del 21 novembre, decimo giro) vale anche
  qui.

Se la fase 0 mostra che la lettura JSON di PinchTab non dà l'id del nodo, PinchTab
gira **prudente**: valori dei campi coperti, ogni clic e ogni scrittura chiedono,
`submit` rifiutato. Lo dice la card, e la spec si aggiorna prima della fase 3.

### 7.5 Le impostazioni

Impostazioni → Strumenti → Browser: «Motori, in ordine», una riga per motore con
acceso/spento e su/giù. PinchTab non installato mostra «Scarica PinchTab 0.15.2 (27,4
MB, da GitHub)», con il controllo SHA-256. `BrowserBackendSettings.backend` diventa
`engines`, una lista; il valore vecchio si migra in [quello scelto, l'altro] *(scelta
mia)*.

## 8. Fasi

- **0. Rimisura di PinchTab** con la misura ripetibile (quella spec, fasi 2 e 3), con
  l'ok dell'utente ad avviare il binario: agganciato al Chrome della misura, IDPI spento,
  lettura JSON, gruppi locale e web, apertura e lettura misurate a parte. Decide l'ordine
  predefinito: PinchTab va primo solo se passa i criteri C1–C4 e legge più in fretta di
  Playwright sulla maggior parte delle pagine. Verifica anche: l'aggancio col bridge
  senza il controllo del server, l'id del nodo DOM nella lettura JSON (§7.4), la guardia
  degli indirizzi privati, e due client CDP sullo stesso Chrome.
- **1. Interfaccia e adattatori di oggi**, a comportamento invariato, più la chiusura
  della sessione quando il runner si ricostruisce. Si parte solo dopo l'ok di DEV B+
  (la sessione che unisce i rami sul main), che intanto non unisce altro su
  `browser_tool.dart` e `browser_interaction.dart`, e dal main di quel momento.
- **2. Catena e riserva** per le letture (Playwright e Chrome DevTools), con la riga che
  dice il motore.
- **3. PinchTab**: scaricamento con SHA-256, processo figlio, adattatore HTTP, prova
  dal vivo eseguita anche con PinchTab.
- **4. Impostazioni**: la lista ordinata.
- **5. Revisione avversaria** a giri, finché non restano critici o importanti.

## 9. Test e misure

- Unitari: la politica della catena (riserva solo per le letture, mai per le azioni,
  mappa legata al motore), la traduzione del JSON di PinchTab in `SnapshotNode` (fixture
  scritte a mano nel suo formato), gli argomenti del processo figlio (token, bind,
  IDPI), il controllo SHA-256.
- Dal vivo: la prova di sicurezza eseguita per ogni motore, con la catena fatta di
  quel motore solo (niente riserva, così si prova davvero lui). I casi che valgono per
  ogni motore entrano con una riga nell'elenco dei motori; per PinchTab si aggiungono i
  casi delle classi di attacco del suo percorso: righe finte nel suo JSON, riferimenti
  `eN` rinumerati a ogni lettura, il `409 dialog_blocked`, i dialoghi durante gli
  script del canale CDP (restano alla persona), il numero (nonce) nei risultati di
  quegli script. I casi di PinchTab si saltano se il binario manca. Headless e home
  temporanea, come oggi.
- Misura: la misura ripetibile. Quando PinchTab è collegato allo strumento, misura anche
  la sua lettura dello strumento, come per gli altri due motori.

## 10. Lasciato al builder

- I nomi dei file e dei tipi oltre a quelli scritti qui.
- Come si sceglie la porta libera del bridge e come si aspetta che sia pronto.
- I tempi massimi per motore, entro quelli di oggi.

## 11. Scelte mie (su delega dell'utente)

- Tutti i motori locali si agganciano allo stesso Chrome di BrainiacPlus.
- La riserva vale solo per aprire, leggere, tornare indietro e le schede.
- Catena di default: Playwright, poi Chrome DevTools.
- PinchTab via HTTP verso il bridge figlio, non via il suo MCP.
- Un motore caduto resta fuori fino alla sessione successiva.
- La migrazione del valore vecchio in [quello scelto, l'altro].
- Gli script dello strumento con PinchTab passano da un canale CDP dell'app; senza l'id
  del nodo, PinchTab gira prudente.
- Nella riserva la scheda si ritrova per id del target o indirizzo esatto, mai con un GET
  rifatto.
- Chrome DevTools senza script, nella catena, copre tutti i valori dei campi.
- Gli host di loopback elencati in `allowedDomains`; un altro indirizzo privato
  rifiutato da PinchTab passa al motore successivo solo per quell'apertura.
- Un motore non installato non è nella catena; scaricare PinchTab lo mette dove ha
  detto la fase 0 (primo o ultimo).
- La riserva per `open` e `back` solo se la richiesta non è partita; la pagina resta del
  motore che l'ha aperta fino al prossimo `open`.
- La sessione si chiude anche quando il runner si ricostruisce.
- `/evaluate` di PinchTab spento.
- Un motore che chiude da solo i dialoghi (oggi Chrome DevTools) chiede ogni clic e
  ogni scrittura.

## 12. Confermato dall'utente

- Lo scaricamento di PinchTab dentro l'app, su clic, con fonte e dimensione nella card
  («Approva tutto, procedi», 2026-11-22).
- L'ordine predefinito lo decide la fase 0 con i criteri della misura (§7.3).
- Avviare il binario v0.15.2 (SHA-256 `0bb4f97a…8202d`) nelle prove: sì esplicito
  dell'utente il 2026-11-22.
