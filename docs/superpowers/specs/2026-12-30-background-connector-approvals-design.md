# I lavori in background e le loro autorizzazioni

Data: 2026-12-30

## Cosa ha chiesto la persona

Dal Core ha dato un lavoro in background che doveva scrivere su WhatsApp: non è
partito niente e non è arrivata nessuna richiesta. Vuole il box
dell'autorizzazione sul Core sempre visibile, anche con l'app in secondo piano,
e che un'operazione già autorizzata parta da sola.

## Perché falliva in silenzio

- Lo strumento `whatsapp`, come Instagram, SEO e le conferme MCP, era dato solo
  alla chat: in background il modello non l'aveva.
- La squadra divideva il compito e lo diceva «completato» senza un invio.
- Dal background non c'era una strada verso le card, e il Core non poteva
  approvare.
- I gruppi erano rifiutati, e un nome scritto male non trovava nessuno.
- L'esito non tornava nella chat che aveva dato il lavoro.

## Le scelte

1. **L'ordine vale come conferma.** `SendOrder` legge le parole scritte dalla
   persona, mai quelle del modello. Se chiedono un invio, e il destinatario
   scelto dal modello è una chat che quelle parole nominano per intero, il
   messaggio parte. Un interruttore nella pagina WhatsApp lo spegne.
2. **Nel dubbio, il box.** Nome simile ma non uguale, più chat possibili, più
   messaggi di quelli ordinati, testo con un segreto, ordine vecchio: card,
   col motivo. Un errore di battitura non manda mai da solo.
3. **Nessuna risposta automatica.** Automazioni, client MCP e messaggi ricevuti
   non sono ordini. Voce, telefono, testo scritto al Core e «Riprova» passano
   dalla card.
4. **I connettori anche in background** per i lavori della persona: WhatsApp,
   Instagram, SEO, server MCP, GitHub. Restano fuori browser e controllo del
   PC, che lavorano sullo schermo che la persona sta usando.
5. **La card di un lavoro** dice quale lavoro chiede, si vede in ogni chat e
   sul Core, e porta una notifica se il Core non c'è. Quella di WhatsApp tiene
   ferma la coda due minuti, poi il lavoro va avanti e la card resta: un sì
   dato dopo manda comunque. Le altre scadono dopo cinque minuti.
6. **L'esito vero.** L'app conta i messaggi partiti. Un lavoro che doveva
   mandarne uno e non l'ha fatto è «non riuscito». La riga torna nella chat che
   l'ha dato.
7. **Sul Core si approvano** solo messaggi WhatsApp e chiamate MCP, col testo
   intero. Il box resta finché non si risponde; «Più tardi» lo mette nel
   pannello. I pulsanti rispondono dopo 0,8 secondi, contro il clic destinato
   ad altro.

## La risposta sul bus

Su Linux il Core sta dentro GNOME e parla con l'app sul bus di sessione, dove
ogni programma della persona può scrivere. Il clic resta quindi nella shell:
l'azione `coreVerdict` porta solo il nome della richiesta, l'app chiede quale
pulsante è stato premuto al processo che possiede **sia** il nome
dell'estensione **sia** `org.gnome.Shell`, e accetta il sì solo se titolo e
testo sono quelli che aspettano. Un clic arrivato entro 1,5 secondi da un
movimento delle mani dell'agente non vale. Su macOS e Windows la finestra del
Core è dell'app e il canale è interno.

## Limiti

- Un'estensione vecchia non conosce il box: mostra «Vedi nell'app».
- Il testo del messaggio lo scrive il modello: con un ordine chiaro parte senza
  essere riletto. Una pagina web letta prima di scriverlo può influenzarlo.
- Un programma che finge i clic a livello di sistema (X11) può premere anche
  questi pulsanti, come quelli dell'app.
- Fuori da GNOME su Linux il Core è dentro l'app: lì c'è la card, e una
  notifica.
