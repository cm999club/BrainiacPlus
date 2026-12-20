# Chat libera o di progetto — design

Data: 2026-10-09 · Blocco 4 della roadmap UX.

## Cosa non va oggi (verificato nel codice)

1. **Il perimetro della chat è implicito.** Un solo `activeProjectProvider`
   decide tutto: progetto di lavoro degli strumenti, lista delle
   conversazioni e conversazione visibile. Aprire un progetto lo imposta,
   ma uscirne **non** lo ripristina. Tornati alla plancia si è ancora «in»
   quel progetto, senza averlo scelto.
2. **La ✕ del banner «Lavoro in: rete7» fa tre cose senza dirlo.** Sposta
   gli strumenti nella sandbox, cambia la lista delle conversazioni e
   **cambia la conversazione visibile**. Sembra che la chat sia sparita.
3. **Una conversazione non si può spostare** dalla chat libera a un
   progetto o viceversa. Se nasce nel posto sbagliato, ci resta.
4. **I risultati degli strumenti sono letti come Markdown.** Un
   `pubspec.yaml` letto dall'agente diventa una pagina di titoli, perché i
   commenti `#` sono intestazioni. I file lunghi riempiono lo schermo.
5. **La chat di progetto non ha la barra delle conversazioni** che ha la
   plancia: si vedono solo dal menu nell'header.

## Design

### Perimetro esplicito

- Nell'header della chat, al posto del banner, compare un **selettore di
  perimetro**: «Chat libera» oppure il nome del progetto, con una tendina
  che elenca «Chat libera» e i progetti.
- Cambiare perimetro dal selettore dice cosa succede in una riga sotto
  («Strumenti e conversazioni di rete7»). Niente più ✕ silenziosa.
- **Nella pagina di un progetto** il perimetro è quel progetto e il
  selettore è bloccato: si lavora lì. Per portare una conversazione fuori
  si usa «Sposta in…» (sotto).
- **Uscendo dalla pagina progetto** si torna al perimetro che c'era prima
  di entrarci. Uno stack, non un valore che resta appeso.
- La plancia parte in «Chat libera». L'ultimo perimetro scelto lì è
  ricordato tra un avvio e l'altro.

### Spostare una conversazione

- Il menu di ogni conversazione (sidebar e header) ottiene **«Sposta
  in…»**, con «Chat libera» e i progetti.
- Lo spostamento muove il file della storia e la voce nell'indice. Se il
  file di destinazione esiste già, si genera un nuovo id: niente
  sovrascritture.
- Dopo lo spostamento la conversazione resta aperta nel nuovo perimetro, e
  una riga in cima lo dice («Spostata da rete7»).

### Risultati degli strumenti leggibili

- Ogni risultato diventa un **blocco a sé**, chiuso di default: «✓ legge
  pubspec.yaml · 64 righe», «✓ esegue `flutter test` · exit 0».
- Aperto, mostra l'output come **codice**: monospace, linguaggio dedotto
  dall'estensione, niente Markdown. Oltre 30 righe ha un'altezza massima e
  «Mostra tutto».
- La prosa del modello resta Markdown com'è. Cambia solo il contenuto degli
  strumenti.
- Tecnicamente lo step serializza gli output come blocchi recintati
  (```` ```yaml ````) dentro il messaggio. Il renderer Markdown ha già i
  blocchi di codice: gli si aggiungono comprimibilità e altezza massima.
  Non serve un nuovo tipo di messaggio, e la storia salvata resta
  compatibile.

### Barra delle conversazioni anche nel progetto

- Il pannello chat della pagina progetto mostra la stessa
  `ChatSessionsSidebar` della plancia, comprimibile, quando c'è spazio
  (larghezza del pannello ≥ 700px).

## Fuori da questo blocco

- Due chat contemporanee (libera e di progetto affiancate): oggi c'è un
  solo controller globale. Lo si valuta dopo, se serve davvero.

## Test

- Perimetro: entrare e uscire da un progetto ripristina il perimetro di
  prima; il selettore cambia lista e strumenti; nel progetto è bloccato.
- Spostamento: storia e indice migrano, nessuna sovrascrittura su un id già
  esistente, la sessione di default si ricrea se la sorgente resta vuota.
- Risultati: un `pubspec.yaml` con `#` non produce titoli; oltre 30 righe
  compare «Mostra tutto»; un messaggio salvato prima del cambio si apre
  uguale.
- Dal vivo con Marionette: aprire rete7, chiedere un `read`, vedere il
  blocco chiuso, aprirlo, uscire e trovare la plancia in «Chat libera».
