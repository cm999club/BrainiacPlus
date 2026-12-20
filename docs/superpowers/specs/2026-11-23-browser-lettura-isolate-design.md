# Lettura del browser fuori dall'isolate dell'interfaccia (design)

Data: 2026-11-23. Stato: approvata da DEV B+ il 2026-11-23, con le aggiunte
del §11; costruita lo stesso giorno (piano
`docs/superpowers/plans/2026-11-23-browser-lettura-isolate.md`). Misure e
limiti nella §13 della spec madre.
Spec madre: `2026-11-21-browser-lettura-compatta-design.md`.

## 1. Perché

Ogni giro di revisione trova un modo nuovo per tenere ferma l'app con una
pagina:

- DOS-LABEL-NEST: 14,6 s per lettura;
- DOS-SCRUB-QUADRATIC: da 12 a 38 s;
- R16-DOS-SCRUB-NONASCII: 2,6 s;
- R16-DOS-TABS-MASK: da 6 a 8 s con 500 schede;
- CONSOLE-FLOOD: 2,6 s;
- R16-DOS-BIG-SNAPSHOT: circa 80 ms per MB di albero, quindi secondi per
  una pagina grande ma normale.

I primi cinque sono chiusi uno per uno. BIG-SNAPSHOT no: il costo è lineare,
e viene dalla quantità di lavoro, non da una regola sbagliata.

Tutto gira sull'isolate dell'interfaccia, quindi ogni regola nuova sul testo
della pagina è un'altra occasione di bloccare l'app. Spostare la lettura in
un isolate a parte, con un tetto di tempo, chiude l'intera famiglia. Un caso
come quelli sopra non diventa più «l'app è ferma per N secondi». Diventa «lo
strumento ci mette N secondi», e oltre il tetto «pagina troppo pesante».

## 2. Obiettivi

- Read, tabs e la lettura dell'esito di type e click non fanno sull'isolate
  dell'interfaccia lavoro che cresce con la pagina. Fa eccezione il
  trasporto MCP, che ha già il limite di 32 MB (circa 50 ms nel caso
  peggiore).
- Ogni lavoro ha un tetto di tempo. Oltre il tetto l'isolate si uccide, lo
  strumento risponde «la pagina è troppo pesante da leggere», la sessione
  resta e la mappa degli elementi si dimentica.
- Gli output sono uguali a quelli di oggi: la stessa mappa, gli stessi
  segreti coperti, lo stesso testo per il modello. Cambia dove gira il
  codice, non cosa fa.

## 3. Non obiettivi

- Le regole non cambiano: parser, copertura dei segreti, compattazione.
- Il trasporto MCP resta sull'isolate dell'interfaccia, col suo limite.
- Niente isolate persistenti né pool, per ora (vedi le strade).

## 4. Anti-obiettivi

- Una lettura finita dopo il tetto che scrive lo stesso nella sessione, per
  esempio una mappa nuova dopo il messaggio «troppo pesante».
- Un errore dell'isolate che fa tornare al testo grezzo del motore. Un
  segreto passerebbe proprio quando qualcosa va storto: un errore vale come
  «troppo pesante», mai come lettura senza copertura.
- Una latenza in più che si sente nelle letture normali. Avviare un isolate
  costa pochi millisecondi: va misurato sulle pagine piccole.

## 5. Vincoli

- Il codice che va nell'isolate è già Dart puro: `lib/core/browser/`
  (snapshot_nodes, compact_page). Lo stesso vale per le parti di
  browser_interaction che servono (elementsFromNodes, compactTabs),
  senza Flutter.
- Ciò che entra nell'isolate si copia sull'isolate dell'interfaccia.
  - Una `String` si copia in un memcpy: 17 MB costano circa 5 ms.
  - Una `Map` JSON già decodificata si copia oggetto per oggetto, ed è
    proprio il lavoro da togliere.
  - Quindi all'isolate passa la riga grezza della risposta, e la
    decodifica `jsonDecode` si fa dentro.
- Ciò che esce torna con `Isolate.exit`, senza copia: l'output, la mappa e
  le note sono comunque piccoli.
- `Isolate.run` non si può uccidere. Per il tetto serve `Isolate.spawn` con
  `kill` allo scadere.
- Avvisare DEV B+ prima di riordinare browser_tool.dart: questa spec tocca
  `_read`, la lettura delle schede, `_writeMark` e `_consoleMark`.

## 6. Strade considerate

- **A. Un isolate per lavoro** (raccomandata). `Isolate.spawn` per ogni
  read e tabs, e per la lettura dell'esito delle scritture su Chrome
  DevTools; `kill` al tetto. È semplice e senza stato. Il costo di avvio va
  misurato: è atteso di pochi ms.
- **B. Un isolate di lavoro per sessione**, con porte e messaggi. Avvio
  pagato una volta, ma più stato da tenere (vita, errori, coda). Un lavoro
  bloccato va ucciso insieme al worker, e il prossimo lavoro deve
  ripartirlo. Da tenere se A costa troppo all'avvio.
- **C. Lavoro a fette sull'isolate dell'interfaccia**, con un `await` ogni
  tanto. Niente isolate, ma ogni regola va riscritta a fette, e una RegExp
  che torna indietro su una stringa resta un blocco unico. Scartata.

## 7. Il disegno (A)

### 7.1 Il client MCP: la risposta grezza

- `McpClient.callToolRaw(name, args)` dà la riga JSON-RPC della risposta così
  com'è (`String`), senza decodificarla.
- Per instradare una risposta il client ne vuole l'id. Per una riga oltre
  1 MB lo legge dalla cornice, come fa già `mcpLines` per le righe
  scartate:
  - in fondo, `"jsonrpc":"2.0","id":N}`, l'ordine dell'SDK TypeScript;
  - in testa, `{"jsonrpc":"2.0","id":N,"result"`, l'ordine degli altri SDK.
- Se la richiesta è «grezza», la riga passa così com'è; altrimenti si
  decodifica come oggi. Una riga grezza senza id leggibile si decodifica:
  il caso raro paga, quello comune no.
- Le righe sotto 1 MB si decodificano come oggi, ed è la decodifica a dare
  l'id. Il resto dello strumento non cambia.

### 7.2 Il lavoro: `BrowserReadJob`

- **Dove sta:** un file nuovo, Dart puro, in `lib/core/browser/`.
- **Cosa entra:** la riga grezza (o testo e dati, sotto 1 MB), il motore, il
  numero della chiamata, `maxChars`, il sito e le opzioni della lettura.
- **Cosa esce:** l'output per il modello, la mappa degli elementi, il titolo
  e l'indirizzo della pagina, e l'eventuale dialogo aperto.
- **Gli errori:** un'eccezione dentro il lavoro torna come «non letto»,
  mai come testo grezzo.
- Il lavoro fa gli stessi passi di oggi, nello stesso ordine:
  - decodifica;
  - parse dei nodi;
  - verdetti dei campi segreti;
  - markPasswords;
  - elementsFromNodes;
  - compactNodes.
- I verdetti dei campi segreti vengono da una chiamata al motore che sta fra
  il parse e markPasswords. Quindi il lavoro si divide in due:
  - parte 1: parse e i ref dei campi da controllare;
  - chiamata al motore, sull'isolate dell'interfaccia: piccola;
  - parte 2: copertura, mappa e testo.
  I nodi della parte 1 restano nell'isolate. Per questo le due parti
  girano nello stesso isolate, tenuto vivo fra le due parti con una porta, e
  il tetto vale per il totale.

### 7.3 Schede e scritture

- Le schede (`tabs`, e la lista dentro le risposte di Playwright) passano
  dallo stesso lavoro.
- Su Chrome DevTools la lettura dell'esito di una scrittura (`_writeMark`
  sull'albero, `_consoleMark` sulla console) scorre testi grandi quanto la
  pagina, e va anche lei nell'isolate.

### 7.4 Il tetto e le risposte

- Tetto: 10 s per lavoro, in una costante col motivo scritto accanto. Oltre
  si uccide l'isolate (`kill(priority: Isolate.immediate)`) e la risposta è
  «La pagina è troppo pesante da leggere (oltre 10 s di lavoro)».
- La mappa degli elementi si dimentica.
- Dopo una scrittura con invio, il messaggio dice anche che l'invio può
  essere partito.

## 8. Test e misure

- **Interfaccia ferma:** come il caso dal vivo di CONSOLE-FLOOD, un
  misuratore della pausa più lunga durante read sulla pagina di
  BIG-SNAPSHOT (2.500 blocchi × 200 paragrafi, sotto i 32 MB). Oggi: da 1 a
  2 s. Atteso: sotto 100 ms. Lo stesso per tabs con le schede di TABS-MASK.
- **Stessi risultati:** l'intera suite del browser passa sia col lavoro
  nell'isolate sia con lo stesso lavoro chiamato in linea, che resta per i
  test. In più un test confronta gli output dei due modi su un insieme di
  letture vere salvate (`browser-reads-2026-11-21`).
- **Tetto:** un lavoro finto che non finisce viene ucciso. Il risultato è il
  messaggio, la mappa resta vuota e nessuna scrittura arriva dopo.
- **Latenza:** read su una pagina piccola, prima e dopo. Se l'avvio
  dell'isolate costa più di 10 ms in media, passare a B.

## 9. Lasciato al builder

- La soglia della riga grezza (1 MB proposto).
- Se le letture piccole passano anch'esse dall'isolate. È più coerente; il
  costo si misura.
- La forma esatta di `BrowserReadJob` e dei suoi messaggi.

## 10. Deciso con DEV B+ (2026-11-23)

- Il tetto di 10 s va bene, in una costante col motivo. Si misura il P95
  delle letture normali, per sapere quanto margine lascia.
- Via libera su `McpClient` (instradamento grezzo) e, in browser_tool.dart,
  su `_read`, le schede, `_writeMark` e `_consoleMark`. DEV B+ non tocca
  quei file.
- Ordine: il lotto del r16 è chiuso; questa spec parte dopo il
  diciassettesimo giro.

## 11. Le aggiunte di DEV B+

### 11.1 Uccidere davvero

`kill(priority: Isolate.immediate)` arriva all'isolate come un'interruzione,
che la VM guarda solo in certi punti. Prima del codice si prova su due
lavori:

- un ciclo stretto;
- una RegExp catastrofica, per vedere se la VM interrompe a metà di una
  RegExp.

La prova si fa in JIT (i test) e in AOT (l'app rilasciata).

**Esito, il 2026-11-23 con Dart 3.14.** Il kill ferma subito tutti e tre i
lavori, in JIT e in AOT:

- un ciclo stretto;
- `^(a+)+$` su 40 «a» e una «b»;
- `^(\p{L}+)+$` Unicode su 40 lettere e un «!».

Nei 2 s dopo il kill il processo usa da 0 a 10 ms di CPU: il thread si è
fermato davvero. Le prove stanno in `scratchpad/killprobe/`, fuori dal repo.
Il tetto quindi basta anche contro una RegExp che torna indietro. Le guardie
di linearità di `hostile_input_timing_test.dart` restano lo stesso: un
lavoro lento resta uno strumento lento.

### 11.2 Memoria

`Isolate.spawn` mette l'isolate nello stesso gruppo, con lo stesso heap
dell'app: una pagina che gonfia le stringhe intermedie può far finire la
memoria all'app intera. Il lavoro tiene quindi un tetto sulle sue
dimensioni intermedie:

- l'ingresso è già al più di 32 MB, il limite del trasporto;
- il numero di nodi;
- la lunghezza delle righe, già tagliate a 64 KB dal parser.

Un test passa 32 MB di ingresso e misura il picco di memoria del processo
(`ProcessInfo.maxRss`) prima e dopo. Il picco atteso e quello misurato
vanno nella §13.

### 11.3 Concorrenza

Un lavoro per sessione alla volta. Un read nuovo mentre uno gira uccide il
vecchio. Una lettura più nuova vale sempre più di una vecchia; aspettare
lascerebbe la persona davanti a una lettura che non serve più.

Ogni lavoro ha un numero di sessione crescente. Il risultato scrive la mappa
solo se il suo numero è ancora l'ultimo, e mai dopo uno più nuovo: un test
lo prova con un lavoro lento e uno veloce che si sorpassano.

### 11.4 Errore uguale a troppo pesante

Un'eccezione nel lavoro, un isolate che muore o un messaggio che non si
capisce danno la risposta «troppo pesante» e una mappa vuota, mai il testo
grezzo del motore. Vale anche per il ripiego di Chrome DevTools, quello che
oggi, se il parser fallisse, tornerebbe il testo del motore con la
cornice. Un test fa lanciare il lavoro e controlla l'output.

### 11.5 Latenza

Si misurano l'avvio dell'isolate e la copia della stringa su una pagina
piccola, sui due motori, e i numeri vanno nella §13 della spec madre.
