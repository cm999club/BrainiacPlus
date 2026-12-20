# Misura ripetibile dei motori del browser — design

Data: 2026-11-22. Stato: **approvata dall'utente il 2026-11-22** («Approva tutto,
procedi», girata da DEV B+).

**Fermata dall'utente il 2026-11-24** («No, fermati qui», girata da DEV B+): il
piano si ferma qui, senza misura ripetibile, senza terzo motore e senza profili
paralleli, e il binario pinchtab non si esegue. Il codice già scritto per il piano (la
misura e il ponte col client PinchTab, da aee0d5ca a c5f1b106, più cd2bc4e8) resta
sul ramo `claude/pinchtab-eval-b65e39`, fuori da main. Le correzioni del browser nate
in questo lavoro sono in main (4336b8f8). Questa spec resta come registro di cosa
era stato deciso.

Origine: alla domanda su PinchTab l'utente ha risposto «Fai tutto aggiungi anche altri
test, migliora benchmark, e implementa terzo motore» (girata da DEV B+). Sono tre lavori,
in quest'ordine:

1. **questa spec**: una misura ripetibile dei motori, con più pagine e più test;
2. PinchTab come terzo motore opzionale, con la riserva: spec
   `2026-11-22-browser-motori-riserva-design.md`;
3. le idee buone di PinchTab sopra i motori di oggi (più profili con l'accesso salvato,
   più Chrome insieme): spec `2026-11-22-browser-profili-paralleli-design.md`.

La misura viene prima. Dice se PinchTab merita il primo posto nella catena (spec dei
motori, §8 fase 0), e dopo ogni cambio si rifà con un comando solo. Le scelte segnate
*(scelta mia)* le ho prese io su delega dell'utente («Cosa conviene? Decidi tu») e sono
raccolte in §10.

## 1. Oggi

- `tool/browser_read_bench.dart` legge letture già salvate e conta i controlli e le
  righe di testo che il modello vede, oggi e col formato compatto, nei due tetti. Non
  avvia motori, non misura tempi, non conosce PinchTab.
- La prova del 21 novembre (otto pagine pubbliche, tre motori) è girata con script Node
  scritti per l'occasione, fuori dal repo: archivio `browser-reads-2026-11-21.tar.gz`
  nelle note condivise. Dal repo non si può ripetere.
- La prova dal vivo di sicurezza (`test/live/browser_live_check_test.dart`, 37 casi)
  gira su Playwright e su Chrome DevTools, senza finestra e con una home temporanea.
- La pagina su PinchTab del 22 novembre elenca cosa dovrebbe dimostrare prima di
  entrare: leggere 8 pagine su 8, ognuna sotto il secondo; nessun falso allarme sul testo
  delle pagine; agganciarsi al Chrome di BrainiacPlus; passare la prova di sicurezza; un
  progetto di nuovo attivo, con rilasci recenti.

## 2. Obiettivi

- **M1.** Un comando misura ogni motore disponibile sulle stesse pagine, con lo stesso
  Chrome e nelle stesse condizioni, e scrive un file di risultati più una tabella
  leggibile. PinchTab c'è quando il suo binario c'è e ha lo SHA-256 giusto.
- **M2.** Per pagina e motore: tempo di apertura; tempo e dimensione della lettura del
  motore; tempo della lettura dello strumento (quella che arriva al modello); controlli e
  righe di testo mostrati nei due tetti (12.000 e 5.667 caratteri); esito, e il motivo se
  fallisce. Mediana e caso peggiore su N passate, dopo una passata di riscaldamento che
  non conta.
- **M3.** Due gruppi di pagine:
  - **locale**: pagine sintetiche scritte a mano, nel repo, servite dalla misura su
    127.0.0.1. Di ognuna si sa quali controlli contiene, quindi la misura controlla anche
    **cosa vede** ogni motore: riquadri, shadow DOM, contenuti arrivati tardi.
  - **web**: le otto pagine pubbliche del 21 novembre. Nel repo stanno solo gli
    indirizzi, mai le pagine. Gira solo se chiesto, perché serve la rete.
- **M4.** I criteri si controllano da soli, con un verdetto per motore (§7.5). Sono la
  soglia d'ingresso di un motore nuovo; per i motori di oggi sono un'informazione.
- **M5.** Un risultato si confronta col precedente: differenze per pagina e motore, e le
  regressioni in evidenza. È questo il controllo da rifare dopo ogni cambio.
- **M6.** Ripetibile: Chrome senza finestra, profilo e home temporanei, ogni pagina in una
  scheda nuova, tempi massimi fissi, versioni scritte nel risultato.

## 3. Non obiettivi

- Entrare nel gate: senza `BROWSER_BENCH=1` la misura si salta, come la prova dal vivo.
- Salvare pagine pubbliche nel repo. Le letture del gruppo web si tengono solo su
  richiesta, fuori dal repo.
- Cambiare il comportamento dell'app. Il client di PinchTab che serve per misurarlo
  (§7.2) è Dart puro e nessuna schermata lo usa finché non arriva la spec dei motori.
- Misurare la qualità delle risposte del modello: si misura cosa gli arriva e quanto ci
  mette.

## 4. Anti-obiettivi (fallimento anche se «funziona»)

- Una pagina che non si apre contata come saltata invece che come fallita. Unica
  eccezione: senza rete il gruppo web si salta tutto intero, e il risultato lo dice.
- Numeri a cache calda spacciati per letture a freddo: il risultato dice che le passate
  vengono dopo un riscaldamento.
- Una misura che scrive nella home vera o in un profilo della persona.
- Il binario di PinchTab eseguito senza il controllo SHA-256 o senza l'ok della persona.
- Processi lasciati accesi (Chrome, server MCP, bridge di PinchTab) o cartelle lasciate in
  `/tmp`, che è in RAM: si pulisce anche quando la misura fallisce o scade.
- Una scheda bloccata che fa fallire le pagine dopo (è successo il 21 novembre con
  PinchTab).

## 5. Vincoli

- Dart, nessun pacchetto nuovo. La misura è un test Flutter dal vivo, perché usa il
  collegamento vero dell'app (`connectBrowser`, `runBrowserTool`), che porta Flutter:
  `BROWSER_BENCH=1 flutter test test/live/browser_engine_bench_test.dart`. Il resoconto e
  il confronto sono Dart puro: `dart run tool/browser_bench_report.dart`.
- Le versioni dei motori sono quelle dell'app: Playwright MCP 0.0.83, Chrome DevTools MCP
  1.13.0, PinchTab 0.15.2.
- PinchTab: il percorso del binario arriva da `BROWSER_BENCH_PINCHTAB`. Prima di avviarlo
  la misura confronta lo SHA-256 con quello del `checksums.txt` della v0.15.2, scritto nel
  codice. Se manca o non torna, PinchTab si salta con una riga che lo dice. Avviarlo la
  prima volta chiede l'ok esplicito della persona (file, fonte, peso).
- Una misura intera dura più di 10 minuti: si lancia staccata, non in primo piano.
- I risultati vanno in `BROWSER_BENCH_OUT`, per default `build/browser_bench/`, che git
  ignora. Mai in `/tmp`.

## 6. Strade considerate

- **A. Un test Flutter dal vivo che usa il collegamento dell'app, più un resoconto in
  Dart puro.** *Scelta.* Misura proprio ciò che l'app fa: stessi server, stessa lettura
  compatta, stessi controlli nella pagina.
- **B. Portare nel repo gli script Node del 21 novembre.** Scartata: misurano i server
  MCP fuori dal codice dell'app, e mettono un secondo linguaggio nei test.
- **C. Allargare solo `tool/browser_read_bench.dart`.** Scartata: non può avviare i
  motori (porta Flutter) e misura solo il formato. Resta com'è per le letture salvate.

## 7. Il disegno

### 7.1 Le pagine

Gruppo **locale** *(scelta mia)*: otto pagine sintetiche in `test/live/bench_pages/`,
ognuna con un elenco dei controlli attesi (ruolo e nome):

1. `articolo`: un articolo lungo, con centinaia di link nel testo (tetto e testo);
2. `menu`: menu enormi in testata e piè di pagina, un `main` corto con 5 controlli;
3. `modulo`: accesso e spedizione, una ventina di campi di ogni tipo e il pulsante
   predefinito;
4. `riquadri`: un riquadro dello stesso sito con un modulo e uno di un altro sito (un
   secondo server su `localhost`) con un pulsante;
5. `ombra`: controlli dentro shadow root aperte e chiuse;
6. `tardiva`: il contenuto principale scritto da JavaScript 300 ms dopo il caricamento;
7. `lenta`: una risorsa che arriva dopo 3 s (la pagina è pronta prima del `load`);
8. `grande`: una tabella di 5.000 righe con un pulsante per riga.

Gruppo **web** (con `BROWSER_BENCH_WEB=1`): le otto pagine del 21 novembre, cioè
Wikipedia (Firenze), il repository di PinchTab su GitHub, Hacker News, ANSA, MDN
(`<input>`), una ricerca su Amazon.it, DuckDuckGo HTML e Trenitalia.

### 7.2 Un giro per motore

- Home temporanea e Chrome senza finestra con profilo temporaneo (`DedicatedChrome`, come
  la prova dal vivo).
- Playwright e Chrome DevTools: `connectBrowser` con le impostazioni di default, cioè
  Chrome DevTools senza script. Con `BROWSER_BENCH_SCRIPTS=1` anche Chrome DevTools con
  gli script, come motore a parte nel risultato.
- PinchTab: il bridge come processo figlio agganciato allo stesso Chrome, con token
  casuale, solo loopback, IDPI spento, `/evaluate` spento e gli host di loopback in
  `security.allowedDomains`, come nella spec dei motori (§5): così apre le pagine locali
  della misura come le apre nell'app. La fase 2 verifica che passino davvero; se no,
  PinchTab si misura solo sul gruppo web, e il resoconto lo dice. Lo guidano due pezzi
  in Dart puro, che poi la spec dei motori riusa:
  - `lib/core/browser/pinchtab/pinchtab_bridge.dart`: argomenti, ambiente, avvio, attesa,
    chiusura;
  - `lib/core/browser/pinchtab/pinchtab_client.dart`: HTTP con token, tempo massimo e
    tetto alla risposta, più la traduzione della lettura JSON in `SnapshotNode`.
- Per ogni pagina: una scheda nuova; si apre (tempo di apertura); si legge col motore
  (tempo e dimensione); si legge con lo strumento, cioè `runBrowserTool` `read` (tempo,
  controlli e righe nei due tetti); si contano i controlli attesi; si chiude la scheda.
  PinchTab, finché la spec dei motori non lo collega allo strumento, ha solo la lettura
  del motore, passata dalla stessa lettura compatta in Dart.
- Tempi massimi: 30 s per l'apertura, 30 s per ogni lettura. Un fallimento si scrive con
  il motivo (scaduto, codice HTTP, errore del motore con i segreti coperti) e si passa
  alla pagina dopo, in una scheda nuova.
- Passate: una di riscaldamento, poi N (`BROWSER_BENCH_PASSES`, default 3).
- A fine giro, la memoria (RSS) dei processi del motore, letta da `/proc`.

### 7.3 Il risultato

Un file JSON con `schema: 1` e una tabella Markdown accanto, in `BROWSER_BENCH_OUT`:

- quando, la macchina (modello del processore, RAM; nessun nome di host né di utente), le
  versioni di Chrome, dei server MCP, di PinchTab e di Dart, le passate e i tetti;
- per motore: esito dell'avvio, RSS, e per pagina le passate (apertura, lettura del
  motore, caratteri, lettura dello strumento, controlli e righe nei due tetti, controlli
  attesi visti, errore), con mediana e caso peggiore;
- i verdetti dei criteri (§7.5).

Le letture vere si salvano solo con `BROWSER_BENCH_KEEP_READS=1`, accanto al risultato,
nel formato che legge già `tool/browser_read_bench.dart`.

### 7.4 Resoconto e confronto

`dart run tool/browser_bench_report.dart <risultato.json> [--base <precedente.json>]
[--strict]`:

- tabelle per gruppo: pagina × motore, con mediana della lettura, caso peggiore,
  controlli nel tetto da 5.667 e controlli attesi visti;
- i verdetti, con il motivo di ogni criterio mancato;
- con `--base`, le differenze. È una regressione *(scelta mia)*: una pagina che prima si
  leggeva e ora fallisce; una lettura più lenta del 50 % e di almeno 200 ms; meno
  controlli attesi visti;
- con `--strict` esce con 1 se c'è una regressione rispetto a `--base`. I criteri di
  §7.5 non lo fanno uscire con 1: Playwright, per esempio, può non vedere dentro una
  shadow root chiusa, e il controllo da rifare dopo ogni cambio fallirebbe sempre
  *(scelta mia)*.

Un risultato con uno `schema` diverso si rifiuta con una frase chiara.

### 7.5 I criteri

Per ogni motore, calcolati dal resoconto. Sono la soglia d'ingresso di un motore
nuovo (oggi PinchTab, spec dei motori, fase 0); per Playwright e Chrome DevTools il
resoconto li mostra come informazione, e un criterio mancato non è un errore:

- **C1. Legge tutto:** ogni pagina dei gruppi misurati aperta e letta in ogni passata.
- **C2. Sotto il secondo:** la mediana della lettura del motore resta sotto 1.000 ms su
  ogni pagina.
- **C3. Vede tutto:** nelle pagine locali vede tutti i controlli attesi della pagina e dei
  riquadri dello stesso sito. Quelli del riquadro di un altro sito si contano a parte: un
  motore che non li vede deve dichiararlo (spec dei motori, `crossFrameReads`) e fallire
  chiuso. Non è un criterio mancato.
- **C4. Aggancio (solo PinchTab):** si aggancia al Chrome della misura senza avviarne uno
  suo. La sua lettura delle schede mostra la scheda aperta dalla misura, e non compaiono
  altri processi Chrome.
- **Da controllare a mano**, scritto nel resoconto: un progetto di nuovo attivo, con
  rilasci recenti.
- La prova di sicurezza dal vivo resta un comando a parte; il resoconto lo ricorda per i
  motori che la devono ancora passare.

La spec dei motori legge questi verdetti: PinchTab va primo nella catena solo se passa
C1–C4 sul gruppo web e su quello locale, e la sua mediana è più bassa di quella di
Playwright sulla maggior parte delle pagine.

### 7.6 Altri test

- Unitari del resoconto, su risultati JSON scritti a mano: mediana e caso peggiore senza
  la passata di riscaldamento, i quattro criteri, le regressioni, uno `schema` sconosciuto.
- Unitari delle pagine locali: ogni controllo atteso c'è nell'HTML della sua pagina, e
  ogni pagina ha almeno un controllo atteso.
- Unitari del client di PinchTab, su fixture JSON scritte a mano nel suo formato:
  traduzione in `SnapshotNode`, token in ogni richiesta, tempo massimo, tetto alla
  risposta, `409 dialog_blocked` e `403` letti come esiti e non come guasti.
- Unitari del bridge: argomenti (bind, porta, aggancio, IDPI spento, `/evaluate`
  spento), ambiente (token, `HOME` e `PINCHTAB_CONFIG` sotto la cartella temporanea), il
  controllo SHA-256 che rifiuta un file diverso.
- Dal vivo, dentro la misura: un giro corto (`BROWSER_BENCH_PASSES=1`, solo gruppo locale)
  controlla C1 per Playwright e Chrome DevTools; PinchTab si salta se il binario manca.
- La prova di sicurezza dal vivo diventa parametrica per motore: i casi che valgono per
  ogni motore entrano con una riga nell'elenco dei motori. I casi legati al percorso di
  un motore (il suo formato, i suoi riferimenti, i suoi dialoghi) restano suoi: per
  PinchTab li elenca la spec dei motori (§9).

## 8. Fasi

1. Pagine locali, server, giro per Playwright e Chrome DevTools, risultato, resoconto e
   test unitari.
2. PinchTab nella misura: bridge, client, controllo SHA-256. Avviarlo chiede l'ok
   esplicito della persona.
3. La prima misura completa, locale e web, i cui numeri vanno nella spec dei motori (fase
   0). Revisione avversaria a giri, finché non restano critici o importanti.

## 9. Lasciato al builder

- L'HTML esatto delle pagine locali e i nomi dei controlli attesi.
- I nomi dei campi del JSON oltre a quelli di §7.3, e l'impaginazione delle tabelle.
- Come si aspetta il bridge pronto, entro i tempi di §7.2.

## 10. Scelte mie (su delega dell'utente)

- La misura è un test Flutter dal vivo più un resoconto in Dart puro.
- Otto pagine locali con i controlli attesi, accanto alle otto pagine web.
- Riscaldamento escluso, 3 passate di default, mediana e caso peggiore.
- La soglia di regressione: più lenta del 50 % e di almeno 200 ms, oppure un fallimento
  nuovo, oppure meno controlli visti.
- Chrome DevTools misurato con le impostazioni di default (senza script); quello con gli
  script solo su richiesta.
- I criteri sono la soglia d'ingresso di un motore nuovo; `--strict` guarda solo le
  regressioni.
- PinchTab con gli host di loopback in `allowedDomains`, come nell'app.
- Il client di PinchTab nasce qui, in Dart puro, e la spec dei motori lo riusa.
- Risultati in `build/browser_bench/`, mai in `/tmp`.
