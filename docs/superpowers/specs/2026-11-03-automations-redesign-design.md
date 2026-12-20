# Automazioni — redesign

Data: 2026-11-03. Richieste dell'utente, in ordine: «COME SONO ANDATE LE
ATTIVITÀ PIANIFICATE? POSSIAMO TESTARE LE NUOVE FUNZIONI?», «vorrei creare
un'automazione da interfaccia», «Correggi il bug», poi «BETTER UX E UI
UPSCALE MORE AND MORE, LOCK IN».

Il test dal vivo (Marionette, 03:32) ha mostrato due cose: lo scheduler
funziona (il cron è scattato alle 03:35:00 esatte) e tutto il resto no. Il
prompt «Rispondi solo con: …» spariva alla rilettura (corretto in
`fix/automation-config-json`), e l'interfaccia intorno è quella di un
prodotto di integrazioni che non esiste.

Base: audit a sei voci + sintesi del 2026-11-03 (codice, design system, UX,
testi, accessibilità, verità del motore), in
`scratchpad/audit/BRIEF.md` della sessione; gli id tra parentesi (H1, C1, …)
rimandano lì. L'utente ha chiesto di non fermarsi a chiedere: le scelte
segnate **[scelta mia]** sono del progettista.

## 1. Perché

Il motore fa una cosa sola, e la fa: alle ore scelte consegna un'istruzione
all'agente in background. L'interfaccia invece chiede categoria, servizio
(13, di cui 12 non eseguono niente), modalità (API/Browser/App/Hybrid) e tipo
di trigger, in inglese, su quattro passi; il riepilogo mostra «Trigger:
manual» anche con un cron e non mostra l'istruzione (C1); nessuna scheda dice
quando partirà (H3); «Riuscita» vuol dire «messa in coda» (H2); con
l'autonomia su «Solo su richiesta» le schede continuano a dire «Scheduled»
(H5); la scelta «App» su Linux uccide un'istruzione valida (H4); la pausa ha
due significati (L1); dalla scheda non si esce con Esc (N1); dalla barra
laterale non ci si arriva (N2).

Il lavoro di questa pagina è uno: **dirti cosa farò da solo e quando, e
mostrarti com'è andata** — onestà prima di tutto, poi un gesto per ogni cosa.

## 2. Obiettivi, non obiettivi, anti-obiettivi

Obiettivi
- Una pagina sola, in italiano, coerente con le schermate migliori dell'app
  (pagine della macchina, wizard del nuovo progetto, Impostazioni, plancia).
- Ogni automazione dice in parole quando parte, quando partirà la prossima
  volta, com'è andata l'ultima e cosa la ferma, se qualcosa la ferma.
- Creare e modificare con lo stesso modulo: *cosa deve fare*, *quando*, *su
  quale progetto*. Il riepilogo accanto mostra esattamente cosa verrà
  eseguito.
- Lo storico mostra lo stato vero dell'esecuzione (in coda, in corso,
  completata, fallita) leggendolo dal compito in background, e porta lì.
- Tastiera completa, contrasto AA dove conta, movimento ridotto rispettato.

Non obiettivi
- Integrazioni di servizi (Instagram, Slack, …), trigger a evento o a
  condizione, esecuzioni ad app chiusa o recupero di quelle perse: non
  esistono e non si disegnano.
- La ricerca nella lista (con poche automazioni non serve) **[scelta mia]**.
- Riaccendere l'area dentro il redesign: `kAutomationsEnabled` è restato
  `false` in tutti i suoi commit, e l'ha acceso un commit a parte, su
  decisione dell'utente (§12).

Anti-obiettivi
- Offrire ciò che non funziona: niente servizi, modalità, «Connect X»,
  «LOCKED», «PREMIUM», «Ready to Use / Custom is connected».
- Inventare numeri: niente «0s» per una consegna, niente «Riuscita» per
  qualcosa che è solo in coda.
- Perdere quello che hai scritto per un Esc o un clic fuori.

## 3. Il modello onesto

Un'automazione è: **Cosa deve fare** (istruzione → `config['prompt']`) +
**Quando** (cron, o «Solo a mano») + **Su quale progetto** (facoltativo →
`config['projectPath']`; senza, l'agente lavora nella sandbox
`~/BrainiacPlus/agent_workspace`) + **Attiva / In pausa**. La esegue
l'assistente in background, una alla volta sulla GPU, solo mentre
BrainiacPlus è aperto.

Compatibilità: i campi del modello che l'interfaccia non mostra più restano
nel database e nel modello. Le automazioni nuove si salvano con
`service = custom`, `preferredMode = hybrid`, `category` del modello di
partenza o `custom`; `triggerType` e `status` li deriva `AutomationDraft`
come oggi. Nessuna colonna nuova, nessuna migrazione.

## 4. La pagina «Automazioni»

Resta la scheda 2 della shell (contratto di `NavigationService`), ma senza
sotto-schede **[scelta mia]**: una pagina che scorre, larghezza massima 1080.
Il Tab segue la pagina regione per regione — la barra in alto,
l'intestazione con «Nuova automazione», il banner, la lista, i modelli — e
dentro ogni regione l'ordine di lettura; porta in vista ogni fermo di
scatto, in tutte e due le direzioni. Anche il fuoco che entra nella pagina
da fuori con un tasto (dallo scope di Esc, da un toast, da una finestra che
si chiude) porta in vista il fermo dove arriva; dopo un clic la pagina non
salta. Esc tenuto premuto agisce una volta, ovunque sia il fuoco nella
pagina, anche sul nodo dello scope di Esc, dove lo mette la pagina appena
aperta: con qualcosa di aperto (l'editor, lo storico, il menu, la domanda)
lo chiude e si resta in «Automazioni», perché le ripetizioni non arrivano
alla plancia; con niente di aperto va alla plancia una volta.

Intestazione (come Impostazioni)
- Barra in alto `SettingsTopBar` (menu, marchio, «Torna alla plancia (Esc)»)
  dentro `DashboardEscapeScope`.
- Sopratitolo monospace corallo «AUTOMAZIONI», titolo «Quello che faccio da
  solo, e quando».
- Sottotitolo (tono .60): «Partono solo mentre BrainiacPlus è aperto, una
  alla volta sulla GPU.»
- A destra, centrato sul titolo, il primario unico «Nuova automazione»
  (Ctrl+Maiusc+N); sotto i 720 px va sotto.
- Riga riassunto in cifre tabellari: «2 attive · prossima oggi alle 20:00 ●
  1 da sistemare», il pallino rosso al posto del «·» davanti a quelle da
  sistemare; a voce, a virgole. Il glifo davanti dice lo stato: il
  calendario neutro mentre partono; quando un blocco globale le ferma, il
  power ambra di «Ferma», e la riga dice «2 ferme», come le righe e la
  barra laterale. Senza automazioni, o senza niente da dire (tutte a mano o
  in pausa), non compare; mentre il database risponde il suo posto resta.

Banner dei blocchi (H5), sopra la lista, solo quando serve
- La superficie delle righe col filo ambra: il tono sul bordo e sui glifi
  (il power di «Ferma»), le parole bianche. I due blocchi possono valere
  insieme: una riga ciascuno.
- Autonomia «Solo su richiesta»: «Le automazioni pianificate sono ferme:
  l'autonomia è «Solo su richiesta».», sotto «Da «Assistito» in su ripartono
  da sole. «Proattivo» apre anche il microfono.» (con le pianificazioni
  spente: «Da «Assistito» in su ripartono, ma prima riaccendi le
  pianificazioni qui sotto. …»), e le tre scelte dell'autonomia incorporate,
  così si sblocca in un gesto: quella di adesso segnata dal bordo corallo,
  l'orecchio davanti a «Proattivo». A voce sono radio, una spuntata, con la
  conseguenza nel nome («Proattivo, apre il microfono. Come sopra, …»).
  Toast: «Autonomia «Assistito»: le automazioni pianificate ripartono.»
  («…, e il microfono resta aperto.» per «Proattivo»; con le pianificazioni
  spente «Autonomia «Assistito». Le pianificazioni però sono spente.») +
  «Annulla».
- `automationEnabled` spento (non ha più un interruttore da nessuna parte):
  «Le pianificazioni sono spente.», sotto «Le automazioni pianificate non
  partono da sole; «Esegui ora» funziona lo stesso.», e «Riaccendile» che lo
  rimette a `true` **[scelta mia]**. Toast: «Pianificazioni riaccese: le
  automazioni pianificate ripartono.» (o «Pianificazioni riaccese. Restano
  ferme finché l'autonomia è «Solo su richiesta».») + «Annulla».
- Una scelta o «Riaccendile» dalla tastiera, che toglie la sua riga, passa il
  fuoco avanti: a quello che resta del banner, poi alla lista
  (`automationListFocusRequestProvider`), poi a «Nuova automazione».

Sezione «Le tue automazioni», raggruppata — gruppo vuoto = non disegnato
1. «Da sistemare (n)»: ultima esecuzione fallita o bloccata, pianificazione
   che non si capisce o data che non esiste, istruzione mancante.
2. «Attive»: pianificate e attive, ordinate per prossima esecuzione.
3. «Solo a mano»: attive senza pianificazione.
4. «In pausa»: la pausa vince su «da sistemare» (l'hai fermata tu).

Un'automazione senza istruzione non si pianifica nemmeno: allo scheduler
arrivano solo quelle con `config['prompt']`, così «non partirà» è vero, e
svuotare o riscrivere l'istruzione toglie o rimette la pianificazione. Lo
stesso per il cron: si pianifica solo quello che `ScheduleParser.isValidCron`
accetta (`scheduledAutomations` in `automation_scheduler.dart`), lo stesso
controllo con cui la riga distingue «non capisco la pianificazione». La riga
però segna da sistemare anche un cron valido senza prossima esecuzione (una
data che non esiste, «0 0 30 2 *»: «non partirà mai»): quello resta
pianificato, e non scatta mai. Allo scatto lo scheduler rilegge lo stato di
quel momento: se il cancello è chiuso o l'automazione non è più tra quelle
pianificate (in pausa, cron o istruzione tolti) non parte, anche prima che
il suo giro tolga il cron. Un'eliminata non partiva già prima
(`executeAutomation` non la trova). «Esegui ora» non passa di lì. Col
puntatore sulla lista l'ordine resta quello che vedi (una riga cambia solo
dentro di sé); si riordina quando il puntatore esce.

Riga di un'automazione (vetro piatto `AutomationInk.card`, raggio 12, niente
blur)
- A sinistra la piastrella dello stato, da 36 (cresce col testo fino a
  1,5×), dalla tabella dell'area (`automationStateLook`, la stessa del
  riepilogo dell'editor, del banner e dell'intestazione): pianificata il
  calendario-orologio corallo; ferma il power ambra; in pausa la pausa
  indaco; solo a mano ⏵ neutro; da sistemare il triangolo ambra per un
  difetto suo, e per un'ultima esecuzione andata male il segno che ha nello
  storico — il triangolo del controllo di sicurezza, la ✕ rossa, o la spina
  staccata neutra di una fallita per colpa di fuori (`LastRun.external`,
  deciso una volta in `lastRunOf`). Al lavoro vince su tutto: la clessidra
  viola tenue in coda, lo spinner viola tenue in corso (fermo col movimento
  ridotto o il risparmio energia: l'anello a tre quarti). Il colore non è
  mai da solo: accanto c'è sempre la parola.
- Nome (15/w600 .92) e un rigo dell'istruzione (.66, ellissi).
- Quando parte (.75, le ore in monospace tabellare): «Ogni giorno alle 08:00
  · prossima domani alle 08:00»; «Solo a mano» (tolto sotto il titolo «Solo
  a mano»); in pausa la pausa, poi quello che farebbe riattivarla: «In
  pausa · non parte da sola finché non la riattivi» (una pianificata con la
  sua istruzione), «In pausa · non parte da sola» (la stessa quando un
  blocco globale la terrebbe ferma anche riattivata: il blocco lo dice il
  banner), «In pausa · la avvii solo tu» (una a mano), «In pausa · non
  partirà: manca l'istruzione» (una rotta, col suo difetto); «Ogni
  giorno alle 08:00 · ferma: l'autonomia è «Solo su richiesta»»; «Ogni
  lunedì alle 09:00 · non partirà: manca l'istruzione»; «Non partirà: non
  capisco la pianificazione «quando mi va»»; «Non partirà mai: la data di
  «Quando» non esiste»; un cron valido che non si dice a parole, «Su misura
  · prossima …» (così anche nel nome che sente Orca e nella testata dello
  storico).
- Una cartella salvata che non c'è più: sotto, col triangolo ambra,
  «Lavora nella sandbox: la cartella «rete7» non c'è più» (anche nel nome
  della riga). Gruppo, piastrella ed «Esegui ora» restano: parte, ma nella
  sandbox.
- L'ultimo esito, con la parola dello storico in minuscolo (`runWord`):
  «Ultima: completata 2 h fa»; una andata male dice l'ora d'orologio,
  «Ultima: fallita alle 03:35» («ieri alle …», «il 01/11 alle …»); una
  ancora viva (in coda, in corso, ferma a chiedere finché la coda la sa
  riprendere) dice da quanto l'agente ce l'ha, «Ultima: in coda · affidata
  2 min fa»; una ferma a chiedere che la coda non tiene più, o non sa più
  riprendere dopo un riavvio, «Ultima: fermata a chiedere 2 g fa»: nessuno
  può più risponderle. Oltre la settimana «il 22/10 alle 03:00»
  (`formatRunAgo`, la regola dello storico). Senza il suo log: «Ultima: 2 h
  fa · esito —», «Eseguita 3 volte · esito —», «Mai eseguita».
- Ogni riga «Da sistemare» finisce col suo passo, corallo, dopo l'esito:
  «Scrivi cosa deve fare» (manca l'istruzione) e «Correggi «Quando»» (la
  pianificazione) aprono l'editor sul campo da correggere; «Vedi perché»
  (l'ultima è andata male, in qualunque gruppo) apre lo storico. Alto come
  il rigo (18 px): i 40 del bersaglio li dà una fascia invisibile sopra e
  sotto. Fuori dal giro del Tab; sotto il puntatore scurisce.
- A destra: la parola dello stato solo quando il titolo del gruppo non la
  dice (la riga che, col puntatore sulla lista, resta in un gruppo non più
  suo), mai «Ferma»; l'interruttore del tema (niente pollice verde su
  corallo) con tooltip «Metti in pausa «nome»» / «Riattiva «nome»», più
  «(Spazio)» sulla riga col fuoco e, ferma, «· per farla ripartire, sblocca
  dal riquadro qui sopra»; a voce «Attiva «nome»». «Esegui ora», il
  secondario (a voce «Esegui ora «nome»»): acceso anche in pausa e da
  ferma; spento senza istruzione («Manca l'istruzione: aprila e scrivi cosa
  deve fare.») e mentre il compito è in coda o in corso, con lo spinner
  dell'area al posto del glifo («È già al lavoro: il suo compito è in coda
  o in corso.»). Il ⋯ («Altre azioni», a voce «Altre azioni per «nome»»).
  Sotto i 720 px, che crescono col testo, i controlli vanno sotto il testo.
- Menu ⋯, «Azioni per «nome»»: «Esegui ora» Ctrl+Invio · «Metti in pausa» /
  «Riattiva» Spazio — «Modifica» Invio · «Storico» Ctrl+H · «Duplica» —
  «Elimina…» Canc, ogni tasto nel suo chip. «Riattiva» porta il glifo del
  suo modo di partire (il calendario di una pianificata, ⏵ di una a mano);
  «Elimina…» ha il cestino rosso, le parole bianche; una voce spenta scende
  al 60 %, come «Esegui ora». Aperto dalla tastiera (Maiusc+F10, il tasto
  Menu) il fuoco va sulla prima voce accesa e Linux annuncia il nome; dal
  puntatore nessuna voce lo prende. La voce col fuoco ha l'anello da solo.
- Clic sulla riga = Modifica, sul campo da correggere se ce n'è uno.
  Tastiera: la lista è un solo stop di Tab; Su/Giù tra le righe, Inizio e
  Fine la prima e l'ultima, Invio (anche del tastierino) modifica,
  Ctrl+Invio esegue (senza istruzione, un toast col motivo e «Modifica»),
  Spazio mette in pausa/riattiva (si sente col nome), Canc chiede di
  eliminare, Ctrl+H storico, Maiusc+F10 o il tasto Menu il ⋯. Tenuti
  premuti agiscono una volta; le frecce si ripetono. Un clic dà il fuoco
  alla riga senza accendere l'anello; dalla tastiera, se la riga col fuoco
  cambia posto, la vista la segue.
- A voce la riga è una frase sola, a virgole: «Controllo mattutino,
  pianificata, ogni giorno alle 08:00, prossima oggi alle 08:00, ultima:
  completata 2 h fa»; ferma, il perché al posto della parola, una volta:
  «Alfa, ferma: l'autonomia è «Solo su richiesta», ogni giorno alle 08:00,
  mai eseguita»; il «—» si dice «non disponibile». Il suggerimento è la
  frase dei tasti (`kRowKeys`): «Frecce per scegliere, Inizio e Fine per la
  prima e l'ultima, Invio modifica, Ctrl+Invio esegui ora, Spazio pausa o
  riattiva, Canc elimina (chiede prima), Ctrl+H storico, Maiusc+F10 altre
  azioni.» Su Linux il suggerimento non arriva a Orca: la lista dice la
  stessa frase una volta, la prima che una riga prende il fuoco dalla
  tastiera, «Le tue automazioni: frecce per scegliere, …».
- Sotto l'ultima riga la legenda dei tasti, solo mentre una riga ha il fuoco
  dalla tastiera: «↑↓ scegli · Invio modifica · Ctrl+Invio esegui ora ·
  Spazio pausa (riattiva, su una in pausa) · Canc elimina… · Ctrl+H storico
  · Maiusc+F10 altre azioni», i tasti nei chip. Inizio e Fine li dice solo
  il suggerimento: a 560 px non ci stanno. Il suo posto è sempre tenuto, e
  comparendo non sposta niente; fuori dalla semantica.

Eliminare
- «Eliminare «nome»?», la domanda dell'area nella cornice dell'editor
  (notte, bordo corallo, raggio 16), col cestino rosso davanti al titolo:
  «Sparisce anche il suo storico. Non si può annullare.»; col compito in
  coda o in corso, dal vivo: «… Il compito già affidato all'agente va
  avanti: lo annulli dal pannello degli agenti.» «Tienila» ha il fuoco;
  «Elimina» ha il bordo e il cestino rossi, le parole bianche. La domanda
  dà il nome alla rotta, e su Linux si annuncia una volta, aprendosi.
- Poi il toast «Automazione «nome» eliminata.», o, col compito ancora vivo,
  «Automazione «nome» eliminata. Il suo compito continua nel pannello degli
  agenti.» + «Segui». Il fuoco va alla riga che ha preso il suo posto, o a
  «Nuova automazione» della lista vuota.

Stati della lista
- Caricamento: «Leggo le automazioni…».
- Errore: ⊗ «Non riesco a leggere le automazioni: {motivo}.» + «Riprova»
  (resta dov'è, «Riprovo…», finché non sa com'è andata; riletto, il fuoco
  che aveva va a quello che la lista mostra) + «Dettagli tecnici» (su Linux
  «Dettagli tecnici, aperti» / «…, chiusi»).
- Vuota: «Nessuna automazione ancora: creane una, o parti da un modello.» +
  «Nuova automazione», il secondario (il corallo resta al primario) e,
  subito sotto, i modelli. Creata da qui con la tastiera, la riga nuova
  prende il fuoco.

Sezione «Parti da un modello»
- Solo i modelli eseguibili (oggi 4); quelli che descrivono integrazioni
  restano nel codice e spariscono dall'interfaccia (T1) **[scelta mia]**.
- Galleria al più di tre colonne (una sotto i 700 px, tre da 1040), e solo
  quante ne servono: i quattro modelli stanno in due righe da due. Ogni
  scheda: la piastrella delle righe col glifo del modello in corallo, il
  titolo e la descrizione interi, con l'ora e i limiti («Non cancella
  niente»), il chip con la pianificazione in parole (l'orologio, o ⏵ per
  «Solo a mano») e «Usa questo modello», che apre l'editor precompilato —
  l'editor mostra esattamente cosa farà, e si crea da lì (DS: mai armare
  qualcosa senza mostrarlo).
- Un modello che hai già (una tua automazione ne ha il nome o l'istruzione,
  a meno degli spazi attorno) ha accanto all'orario il chip «Già tra le
  tue», con la spunta; «Usa questo modello» resta.
- Tutta la scheda è il pulsante: un fermo di Tab, l'anello solo dalla
  tastiera, sotto il puntatore si schiarisce il bordo. A voce «Nome[, già
  tra le tue]. Descrizione», e il suggerimento «Usa questo modello: apre
  l'editor già compilato.»
- Sotto le schede: «Senza un progetto scelto, l'agente lavora in
  ~/BrainiacPlus/agent_workspace. Il risultato lo trovi negli agenti in
  background.»
- Niente filtro per categoria, niente foglio dei dettagli: l'editor è il
  dettaglio.

Toast dopo le azioni (testo e sfondo impostati insieme)
- Creata: «Creata · partirà domani alle 08:00.» (o lo stato che ha) +
  «Esegui ora»; modificata: «Modifiche salvate.»
- Pausa: la frase del suo nuovo stato, come la riga: «In pausa: non parte
  da sola finché non la riattivi.» («In pausa: non parte da sola.» sotto un
  blocco globale, che riattivata la terrebbe ferma), «In pausa: la avvii
  solo tu, con «Esegui ora».» (fra «Esegui» e «ora» uno spazio che non va a
  capo), «In pausa, e non partirà: manca l'istruzione.»; ripresa:
  «Riattivata · prossima domani alle 08:00.» («Riattivata.» per una a mano;
  «Riattivata. Ferma: l'autonomia è «Solo su richiesta».» quando qualcosa la
  tiene ferma) + «Annulla». Da Spazio e dal menu si sentono col nome
  davanti.
- Esegui ora: ««nome» affidata all'agente in background.» + «Segui»; già al
  lavoro: ««nome» è già al lavoro: il suo compito è in coda o in corso.» +
  «Segui»; se non parte, ««nome» non è partita: il backend non risponde.»
  (un motivo col suo rimedio resta una frase a parte) e, dalla riga,
  «Storico». Col nome tra «»: il toast arriva quando la riga può essere già
  scorsa via.
- Eliminata: in «Eliminare», qui sopra.
- Con un'azione il toast resta 6 s, senza 4. Con un lettore di schermo che
  naviga (TalkBack, VoiceOver) quello con un'azione resta finché non la usi:
  un elemento alla volta, in 6 s a «Annulla» non ci si arriva.
- L'azione è un pulsante dell'area, non la SnackBarAction: parole corallo,
  alto 40, raggio 10, l'anello viola tenue col fuoco; sotto il puntatore,
  col fuoco e premuta scurisce (la notte al 10, 18 e 24 %). La prima
  pressione chiude il toast e agisce.
- Col movimento ridotto o il risparmio energia compare e se ne va fermo;
  se no ha l'animazione di Flutter tale e quale (250 ms, e l'uscita senza
  una durata sua). Una diversa, anche solo nell'uscita, fa buttare via al
  messaggero il controller del toast in vista: quello di un'altra parte
  dell'app non finiva più di uscire, e ogni toast dopo aspettava dietro di
  lui. `showAutomationToast` è l'unico in lib a passare uno stile.
- Ogni toast si sente una volta: dove il sistema legge le regioni vive lo
  legge la SnackBar; su Linux, dove a Orca arriva solo un annuncio
  esplicito, lo annuncia il toast stesso, dopo il fuoco che lo stesso gesto
  sposta, e se ha un'azione finisce con «Nel messaggio c'è «Annulla».».

## 5. L'editor (creare, modificare, duplicare)

Un modale solo, al posto del wizard a quattro passi, del dialogo «AI
Assist» e del foglio di modifica **[scelta mia]**. Dialogo fino a 1040×760
da 600 px di larghezza (notte, bordo corallo, raggio 16), schermo intero
sotto; stile del wizard del nuovo progetto. Lo apre una strada sola,
`AutomationEditorOpener`, uno alla volta. Col movimento ridotto o il
risparmio energia compare fermo.

- Testata: sopratitolo «NUOVA AUTOMAZIONE» / «MODIFICA AUTOMAZIONE», titolo =
  il nome, o quello proposto, o «Senza nome»; la ✕ «Chiudi (Esc)», a voce
  «Chiudi l'editor» (il «Chiudi» dell'area, §10).
- Corpo in due colonne da 720 px: modulo (3, largo al più 640) +
  «Riepilogo» (2); sotto, una colonna, col riepilogo dopo il modulo.
- Il modulo dice che scorre: la barra sempre visibile, una sfumatura ferma
  di 24 px sul bordo che ha altro oltre, e il filo sopra il piede che si
  schiarisce finché sotto c'è altro da leggere. Il Tab porta il campo in
  vista con 24 px d'aria, fuori dalle sfumature.
- Piede fisso: la riga del motivo (alta 22, non salta; l'unica regione viva
  dell'editor), «Annulla» e il primario «Crea automazione» / «Salva», col
  raggio 10. Davanti al motivo il segno del suo tono: ⊗ rossa per un
  errore, il triangolo ambra per un avviso. Sotto i 720 px, quando il
  motivo tace, il piede dice l'esito col glifo del suo stato («Partirà oggi
  alle 20:00.»); sotto i 680 un motivo va sopra i pulsanti. Su Linux, dove
  la regione viva non arriva a Orca, il motivo si dice quando cambia e poi
  nessuno tocca il modulo per 700 ms (quello dell'apertura no): scrivendo in
  «Altro…» non si sente un errore a metà parola. Se dopo un difetto di
  «Quando» detto il piede si svuota perché la frase torna a capirsi, dopo
  gli stessi 700 ms si sente una volta la riga sotto il campo, «Capito: ogni
  giorno alle 22:00.».
- Ctrl+Invio (anche del tastierino) e Ctrl+S salvano; col primario spento
  portano il fuoco dove si rimedia (l'istruzione, l'ora o il testo di
  «Altro…», il nome) e dicono il motivo, dopo il fuoco. Esc e Ctrl+Invio
  tenuti premuti agiscono una volta.
- Su Linux, appena il fuoco è sul primo campo, l'editor dice cos'è: «Nuova
  automazione.», «Nuova automazione: «X».», «Nuova automazione, copia di
  «X».», «Modifica «X».». Altrove lo dice il nome della finestra.

Modulo, in quest'ordine
1. Solo creando, se aperto vuoto: «Parti da un modello», i modelli
   eseguibili come pulsanti quieti (il glifo della galleria, niente bordo),
   separati dal modulo da un filo; il suggerimento è la descrizione, a voce
   «Nome. Descrizione». Uno che hai già ha la spunta della galleria e «· già
   tra le tue» (al 75 %, più tenue del nome), a voce «Nome, già tra le tue.
   Descrizione»; il suggerimento è «Ce l'hai già: una seconda copia
   partirebbe alla stessa ora.» quando una tua attiva che lo riconosce ha
   anche la sua istruzione e il suo cron (senza istruzione non si pianifica
   nemmeno), se no «Ce l'hai già tra le tue.». Sceglierne uno
   riempie istruzione, quando e nome (le note no), porta il fuoco su «Cosa
   deve fare» e lo dice: «Compilata dal modello «…». Partirà oggi alle
   08:00.». Se avevi scritto qualcosa chiede prima «Sostituire quello che
   hai scritto?» — «Il modello «X» riscrive «Cosa deve fare», «Quando» e
   «Nome».» — «Tieni il mio» (col fuoco) / «Sostituisci»; la domanda dà il
   nome alla rotta e su Linux si annuncia (`auto.editor.replace`, `.keep`,
   `.confirm`).
2. **Cosa deve fare** — multilinea, autofocus, il suggerimento «Per esempio:
   ogni mattina guarda i miei progetti e dimmi quali hanno test rossi».
   Aiuto: «La eseguirà l'assistente in background, come se glielo chiedessi
   tu.» Creando è obbligatoria (motivo: «Scrivi cosa deve fare»);
   modificando si può svuotare, con l'avviso «Senza istruzione non parte
   più.» (il triangolo ambra, le parole bianche).
3. **Quando** — chip (GlassChipTheme; a voce radio, uno spuntato): «Solo a
   mano» (⏵), «Ogni ora», «Ogni mattina», «Ogni sera», «Ogni lunedì»,
   «Altro…». Mattina/sera/lunedì hanno «alle [08:00]» accanto (08:00 /
   20:00 / 09:00 di base; «8» diventa «08:00» uscendo). «Ogni mattina» vuole
   un'ora prima delle 12:00 e «Ogni sera» una dalle 12:00 in poi: un errore
   sul campo («Per «Ogni sera» scegli un'ora dalle 12:00 in poi»), mai +12
   in silenzio. «Altro…» apre il campo libero (frase o cron) con
   l'interpretazione in parole, mai il cron nudo: «Capito: ogni giorno alle
   09:00.» con la spunta verde, o «La capisco, ma non so dirla in parole:
   guarda le date qui sotto.». Sotto la scelta: per «Solo a mano» «Parte
   solo quando la avvii tu, con «Esegui ora».»; per le altre le date,
   «Prossima[, <motivo>]: oggi alle 08:00» (una sola col riepilogo accanto;
   senza, tre: «Prossime: oggi alle 08:00 · domani alle 08:00 · gio alle
   08:00», a voce a virgole) e «Parte solo mentre BrainiacPlus è aperto.».
   Il motivo è quello che la farebbe partire: «appena scrivi l'istruzione»,
   «quando la riattivi», «quando l'autonomia è da «Assistito» in su»,
   «quando riaccendi le pianificazioni»; più d'uno, in quest'ordine, dopo
   un «quando» solo: «quando scrivi l'istruzione, la riattivi e l'autonomia
   è da «Assistito» in su». Se non capisce: errore sul campo «Non
   capisco «…».» e, dopo «Prova con», tre frasi accettate da toccare («ogni
   mattina alle 8», «ogni lunedì alle 9:30», «ogni 2 ore»); una data che
   non esiste: «Non parte mai: «…» cade in una data che non esiste.». Il
   primario resta bloccato con il motivo: «Correggi «Quando»: scegli
   un'opzione o riscrivi la frase» / «Correggi «Quando»: quella data non
   esiste». Modificando, un cron che corrisponde a un chip seleziona quel
   chip, con la sua ora; altrimenti «Altro…» con il testo salvato.
4. **Su quale progetto** — un pulsante vestito da campo (alto 48; a voce
   «Su quale progetto» e la scelta) che apre sotto di sé un menu largo
   quanto lui, alto al più 360: prima «Nessuno: lavora nella sandbox», poi i
   progetti che la plancia conosce col nome e la cartella, una cartella
   salvata che non è fra loro e, se la lista è corta, il perché («Leggo i
   progetti…», «Non riesco a leggere le cartelle dei progetti.», «Non trovo
   progetti nelle cartelle dei progetti.»). Come il ⋯: si chiama «Su quale
   progetto», compare fermo col movimento ridotto o il risparmio energia;
   aperto con Invio o Spazio il fuoco va sulla scelta di adesso e Linux
   annuncia il nome, e tenuti premuti lo aprono una volta; aperto col
   puntatore nessuna voce lo prende. La scelta di adesso ha una fascia
   bianca all'8 %, la voce col fuoco l'anello da solo; la freccia del campo
   cresce col testo. Aiuto: «Senza progetto l'agente lavora in
   ~/BrainiacPlus/agent_workspace.» / «L'agente lavora nella cartella del
   progetto.»; una cartella che non c'è più ha il triangolo ambra e «Questa
   cartella non c'è più: finché non la ritrova, l'agente lavora in
   ~/BrainiacPlus/agent_workspace.»
5. **Nome** — se vuoto lo propone dall'istruzione (le prime parole: una
   proposizione intera entro 40 caratteri, mai una parola appesa in fondo;
   «più» e «meno» dopo un «non» o un «di», e «loro» da pronome, chiudono la
   frase: «Dimmi se il backup non parte più», «Manda il riepilogo a loro».
   Dove il taglio dei 40 caratteri cade subito dopo, «più» o «meno» dopo un
   «non» restano solo se lì la frase finiva («… non parte più da quando
   …»); davanti a un «di», a un articolo o a una parola piena il resto è
   andato via, e vanno via col verbo e il «non»: «Dimmi se i test di rete7
   non sono più rossi dopo il merge» diventa «Dimmi se i test di rete7»)
   nel suggerimento, con «Se lo lasci vuoto, la chiamo così.», e alla
   creazione usa quello; senza istruzione il suggerimento è «Per esempio:
   Controllo mattutino». Invio passa alle note.
6. **Note (facoltative)** — «A cosa serve, per ricordartelo fra un mese».
7. Solo modificando: **Attiva** (`SettingsSwitchRow`): «Segue la sua
   pianificazione.», «Pronta: la avvii tu, con «Esegui ora».», «Attiva, ma
   senza istruzione non parte.»; in pausa «In pausa: non parte da sola;
   «Esegui ora» funziona lo stesso.», «In pausa: la avvii solo tu, con
   «Esegui ora».» per una a mano (le parole dell'esito e della riga) e «In
   pausa, e senza istruzione non parte.»

I campi hanno il fuoco dell'area, l'anello viola tenue di 2 px; un campo che
non va ha il bordo rosso (1,5 px, 2 col fuoco) e l'errore sotto, con la ⊗,
e a voce nella sua etichetta («Quando, a parole o con un cron, errore: Non
capisco «quando mi va».»).

La bozza (`AutomationDraft`): `resolvedCron` legge il cron scritto o la
frase col parser severo, `ScheduleParser.tryParse(strict: true)` — tolto
quello che ha letto non deve restare né una lettera né una cifra: «ogni
giorno alle 9 per favore» non è «Capito» — come «Altro…» e il «when» dello
strumento della chat; ActionAgent, che passa la frase intera della chat,
resta indulgente. Il parser legge solo le forme che i suoi rami tengono:
un'ora che non esiste («alle 24»), la notte di un giorno e un'ora dopo la
mezzanotte della sua sera («ogni lunedì notte», «ogni domenica a
mezzanotte», «ogni lunedì sera alle 12»: quale giorno è?) danno null. Il
modo severo rifiuta ovunque un elenco o un intervallo di giorni o di ore, i
giorni lavorativi, il fine settimana o una seconda ora; quello indulgente
solo dove toccano il quando, con in mezzo al più spazi, punteggiatura e
legami («ogni mattina alle 8 nel weekend» è null, «ogni venerdì alle 18 mi
prepara un riepilogo per il weekend» parte il venerdì alle 18), e legge la
prima ora: un'altra lontana dal quando è dell'istruzione. `validate()`
rifiuta anche una data che non arriva mai («Quella data non esiste: «…»
non partirebbe mai. …»).

Riepilogo (dal vivo, la stessa funzione di stato delle righe)
- In testa l'esito: la piastrella della riga, stesso glifo e stesso tono, e
  la sua frase: «Partirà domani alle 08:00.», «Solo a mano: la avvii tu.»,
  «Ferma: l'autonomia è «Solo su richiesta».», «Non partirà: manca
  l'istruzione.», «Non partirà mai: la data di «Quando» non esiste.», «Non
  partirà: la pianificazione non si capisce.», «Non partirà: l'ora non si
  legge.»; in pausa prima la pausa, come la riga, con la pausa indaco
  anche quando «Quando» ha un difetto: «In pausa: non parte da sola finché
  non la riattivi.» («In pausa: non parte da sola.» sotto un blocco
  globale, che la riga sotto «Quando» nomina), «In pausa: la avvii solo
  tu, con «Esegui ora».» (fra «Esegui» e «ora» uno spazio che non va a
  capo: la colonna è stretta), «In pausa, e non partirà: manca
  l'istruzione.», «In pausa, e non partirà: la pianificazione non si
  capisce.» (la frase che non capisce la mostra il campo: l'esito non la
  cita), «In pausa, e non partirà: l'ora non si legge.» (o «manca quando
  deve partire», con «Altro…» vuoto). Creando senza istruzione è una
  bozza, non un difetto: la penna neutra e «Manca l'istruzione.».
- «Cosa farà»: l'istruzione tra virgolette basse, intera; senza, un «—»
  quieto.
- «Quando»: in parole («Su misura» per un cron valido che non si dice a
  parole; «—» quando «Quando» non va; «Solo a mano» con «La avvii tu, con
  «Esegui ora».»), e le prossime tre, una per riga, solo se partirà.
- «Dove»: «Nel progetto «nome»» con la cartella, o «Nella sandbox» con
  ~/BrainiacPlus/agent_workspace; una cartella sparita dice la sandbox, con
  «La cartella «x» non c'è più.».
- Limiti in piccolo: «Solo con BrainiacPlus aperto · una alla volta sulla
  GPU · il risultato lo trovi negli agenti in background.», a voce a
  virgole.

Sicurezza delle modifiche: con il modulo sporco, Esc, «Annulla», la ✕, un
clic fuori o un salto dalla barra laterale (`LeaveGuards`) chiedono
«Scartare le modifiche?», la domanda dell'editor (`auto.editor.discard`,
`.keep`, `.confirm`): «L'automazione ha modifiche non salvate.»,
«Continua a modificare» col fuoco, «Scarta» col bordo rosso; un clic fuori o
Esc tengono. Dà il nome alla rotta e su Linux si annuncia. A metà
salvataggio l'editor non si chiude. Dopo il salvataggio: il dialogo si
chiude, la riga si illumina una volta (ferma col movimento ridotto) e arriva
il toast. «Duplica» apre una copia, «nome (copia)», attiva, senza storico.

## 6. Lo storico

Foglio flottante (margine 12, raggio 20, larghezza massima 560, alto al più
l'80 % della finestra, `HudTheme.background` a .97); si chiude con la ✕, con
Esc o con un clic fuori, e col movimento ridotto o il risparmio energia
compare senza scorrere. Testata: il glifo dello storico, corallo; il titolo
«Storico · «nome»» (a voce «Storico, «nome»»), che dà il nome al foglio
solo su iOS e macOS: su Android il nome della finestra lo dà Material
(«Dialog»), e su Linux, dove non arriva a Orca, lo storico si presenta
aprendosi (`_introduce`, qui sotto); sotto, quando parte, con la riga della
lista (a voce a virgole); la ✕ «Chiudi (Esc)», a voce «Chiudi lo storico»
(il «Chiudi» dell'area, §10).

- Dal vivo: le esecuzioni dal controller; per ognuna consegnata all'agente,
  lo stato del compito in background letto da `agentTaskId`: «In coda», «In
  corso», «Completata», «Fallita», «Serve te», «Interrotta», «Annullata»,
  «Bloccata dal controllo di sicurezza». Uscito il compito dalla coda (ne
  tiene gli ultimi 50 finiti), l'esito lo dice la memoria degli agenti, e un
  «Serve te» diventa «Fermata a chiedere»: le stesse parole della riga.
  Senza nessuno dei due resta «Affidata all'agente».
- Per giorno: un'intestazione «Oggi», «Ieri», «lunedì 2 novembre» (l'anno
  solo quando non è questo), e ogni riga dice solo l'ora: oggi «20 min fa ·
  06:40», gli altri giorni «14:00», nel carattere della pagina a cifre
  tabellari. A voce l'ora resta intera («2 h fa, 03/11 03:35»). Le ultime
  20; con di più, in fondo «Mostro le ultime 20 esecuzioni.».
- Ogni riga: glifo e bordo nel tono dell'esito (il bordo pieno, .45, a
  quelle che chiedono te; .35 al lavoro; .16 alle chiuse; .28 a quelle
  fermate da fuori), la parola bianca, la frase che spiega, la durata col ⏱
  solo se reale, e l'inizio della risposta dell'agente, citato (tre righe;
  a voce i suoi «·» sono virgole). Sotto il puntatore il bordo si accende
  un poco.
- Un glifo per esito: ✓ verde completata; ✕ rossa fallita; la spina
  staccata neutra fallita da fuori («Il motore AI locale non rispondeva:
  avvialo e riprova.») e interrotta («L'app si è chiusa prima che
  finisse.»); ⚠ ambra «Bloccata dal controllo di sicurezza» («Motivo: tocca
  un file protetto («.env»).»); ✋ ambra «Serve te» («Si è fermata a
  chiedere: decidi tu dal pannello degli agenti.»), con «Rispondi» che apre
  il pannello degli agenti, finché la coda la tiene e la sa riprendere;
  dopo, la stessa mano neutra, col bordo delle chiuse e senza «Rispondi»:
  «Fermata a chiedere» («Il compito non è più tra gli agenti in background:
  «Esegui ora» la rifà da capo.», o dopo un riavvio «Si è fermata a
  chiedere, ma non si può più riprendere: «Esegui ora» la rifà da capo.»);
  la clessidra viola tenue in coda («Aspetta il suo turno: una cosa alla
  volta sulla GPU.»), lo spinner in corso («L'agente ci sta lavorando: 4
  passi finora.», fermo a tre quarti col movimento ridotto); il
  cerchio-stop neutro annullata («Fermata da te prima della fine.», «Tolta
  dalla coda prima di partire.»); l'aeroplanino neutro «Affidata
  all'agente», che senza un posto dove guardare dice «Com'è finita non lo
  so più: il compito non è più tra gli agenti in background.», una volta
  per fila nello stesso giorno.
- Errori in italiano con il rimedio: istruzione mancante → «Non aveva
  un'istruzione: scrivi cosa deve fare.» + «Correggi» (il primario del
  foglio: chiude lo storico e apre l'editor su «Cosa deve fare»), sulla più
  recente e solo finché manca (dopo, «Non aveva un'istruzione.»); una
  bloccata offre «Correggi» finché l'istruzione è quella bloccata. Un testo
  riconosciuto come inglese (§9) non arriva alla frase («Non è riuscita per
  un motivo che non so tradurre.»); il testo grezzo resta sotto «Dettagli
  tecnici» (su Linux «Dettagli tecnici, aperti» / «…, chiusi»).
- «Esegui ora» sulla più recente, quando l'ha fermata qualcosa di fuori
  (fallita da fuori, interrotta) o si è fermata a chiedere e non si può più
  riprendere, l'automazione ha un'istruzione e non è già al lavoro. A una
  ferma a chiedere «Ricomincia» del pannello degli agenti darebbe un
  compito che l'automazione non vede, fuori dal suo storico e dalla guardia
  di chi è già al lavoro; «Esegui ora» la rifà da capo qui, e può darsi che
  chieda di nuovo. Dallo storico non c'è toast, che finirebbe sotto il
  foglio: la nuova esecuzione compare in cima dal vivo e la dicono le
  novità; già al lavoro, o sparita, una frase sola, su ogni piattaforma. Se
  il pulsante aveva il fuoco, il fuoco va sulla riga nuova (o su «Chiudi»).
- Una riga che porta da qualche parte è il pulsante, come quelle della
  lista: un fermo di Tab, Invio o un clic, la freccia a destra; dove porta
  sta nel nome che si sente: «Apri il dettaglio dell'esecuzione» (finita e
  registrata nella memoria degli agenti) o «Apri il pannello degli agenti in
  background» (in coda, in corso, ferma a chiedere, o finita ma non
  registrata). Le altre non sono fermi di Tab.
- Aperto dalla tastiera (Ctrl+H, Invio sul menu o sull'azione di un toast)
  il fuoco va sulla più recente che si apre, o su «Chiudi»; aperto con un
  clic, nessun fuoco e nessun anello. Lo storico agisce sulla pressione:
  le ripetizioni di Invio e Spazio tenuti premuti si fermano nel foglio,
  così il tasto che lo apre non apre anche la riga col fuoco (né rifà
  «Esegui ora», né apre e chiude «Dettagli tecnici»). Su Linux lo storico
  dice cos'è, una volta, dopo il fuoco: «Storico di «nome»: 3 esecuzioni,
  la più recente completata, 2 h fa.» (una sola: «… 1 esecuzione,
  completata, 2 h fa.»; oltre il limite «le ultime 20 esecuzioni»; oltre la
  settimana «il 22/10 alle 03:00»), «Storico di «nome»: non è mai stata
  eseguita.», «Storico di «nome»: non riesco a leggerlo.»; senza istruzione
  segue il rimedio e dove sta, che la testata a Orca non lo dice: «… Manca
  l'istruzione: «Scrivi cosa deve fare» è in cima.» con le esecuzioni, «…
  è qui sotto.» mai eseguita. Quello che cambia mentre è aperto si dice una
  volta, su ogni piattaforma: «Esecuzione delle 06:40: completata.».
- La lista sfuma, ferma, per 24 px sul bordo che continua; il Tab,
  nell'ordine di lettura, porta ogni riga in vista con 24 px d'aria, e
  l'anello non finisce mai nella sfumatura.
- Vuoto: «Non è mai stata eseguita.» + «Esegui ora» (al lavoro, lo spinner
  dell'area al posto del glifo); senza istruzione «Non è mai stata eseguita:
  manca l'istruzione.» + «Scrivi cosa deve fare». Con delle esecuzioni e
  l'istruzione svuotata dopo, lo stesso «Scrivi cosa deve fare» sta in
  cima, prima del primo giorno, senza una frase in più a vista (la testata
  dice già «non partirà: manca l'istruzione»; su Linux lo dice l'apertura),
  e mai insieme a un «Correggi», che apre lo stesso editor. Dalla tastiera
  il fuoco va lo stesso sulla più recente: il rimedio è un Maiusc+Tab più
  su. Caricamento: «Leggo lo storico…». Errore di
  lettura: ⊗ «Non riesco a leggere lo storico: {motivo}.» + «Riprova», che
  resta dov'è come «Riprovo…»; riletto, lo storico si ripresenta, e se
  «Riprova» aveva il fuoco il fuoco va al contenuto. Eliminata mentre è
  aperto: «È stata eliminata, con il suo storico.».

## 7. Ingressi

- Barra laterale, DESTINAZIONI: «Automazioni» con la lettura «2 attive ·
  prossima 08:00» e un punto rosso (con etichetta) se una è da sistemare.
  Solo se `isTabEnabled(tabAutomation)`.
- Scorciatoia globale **Ctrl+J** «Automazioni» in `dashboardShortcutList`,
  solo con l'area accesa; l'azione rapida mostra il suo chip **[scelta mia]**.
- Nella pagina: **Ctrl+Maiusc+N** «Nuova automazione».
- Chat: «Nuova automazione» porta istruzione, quando e nome nell'editor
  precompilato (`AutomationCreateArgs` li accetta); le azioni
  `open_instagram`/`open_facebook` non portano più qui; le etichette dei chip
  in italiano. Un editor alla volta: con uno già aperto la richiesta non ne
  apre un secondo, e un toast lo dice («C'è già un editor aperto: chiudilo,
  poi «Apri» apre la nuova automazione.»); «Apri» la apre, compilata,
  quando l'editor è chiuso.
- Rotte: `/automation` apre la scheda; `/automation/create` apre la scheda e
  l'editor. L'indice di sotto-scheda (0/1/2) diventa un'intenzione: lista /
  modelli / nuova.
- Testata: niente più glifo Facebook (il banco di prova resta registrato
  come rotta, §12) né lente che non cerca.

## 8. Comportamento da correggere (ognuno un commit con il suo test)

- E1 Modalità «App» su Linux: il controllo della modalità passa dopo quello
  dell'istruzione (H4).
- E2 Una sola verità per la pausa: `isActive == false` ⇔ `paused`, anche
  dall'interruttore della riga (L1).
- E3 «Esegui ora» e il cron non partono due volte: guardia per
  automazione finché il suo ultimo compito è in coda o in corso (L3).
- E4 Un'esecuzione non sovrascrive le modifiche fatte nel frattempo: i
  contatori si sommano sull'automazione attuale, non sull'istantanea (L3).
- E5 Uno stato «running» rimasto da un crash torna allo stato derivato al
  caricamento (L3).
- E6 Ogni errore catturato lascia una riga «fallita» con il motivo, e
  `lastRun` (A11Y-09).
- E7 Eliminare un'automazione elimina il suo storico, come il dialogo
  promette (H8).
- E8 Testi del motore in italiano, senza il nome della classe d'eccezione e
  senza ripetere l'errore come passo (R1).
- E9 Un compito bloccato dal controllo di sicurezza al momento della
  consegna risulta fallito, non riuscito (H2) — se il cambio di firma del
  dispatcher resta piccolo; altrimenti si segnala.
- E10 Ogni esecuzione entra nel Registro attività come «Automazioni», con il
  nome (N3).

«Riuscita» per una consegna diventa «Affidata all'agente»: il conteggio dei
successi resta quello del motore (consegne), ma l'interfaccia non lo chiama
più «riuscite» e mostra l'esito vero dal compito (H2) **[scelta mia]**.

## 9. Linguaggio

Glossario (CP): automazione · modello (mai «template») · «Cosa deve fare»
(mai «prompt»; nelle frasi «l'istruzione») · «Quando» · pianificata · «Solo
a mano» · «Su misura» (un cron valido che non si dice a parole) · esecuzione
/ storico · partire / eseguire · «Esegui ora» · «Prossima: …» · completata,
fallita, in corso, in coda, interrotta, annullata · «Affidata all'agente» ·
«Serve te» (le si può ancora rispondere) / «Fermata a chiedere» (non più) ·
«Bloccata dal controllo di sicurezza» · attiva · in pausa (mai sospesa: «non
parte da sola», perché «Esegui ora» la fa partire lo stesso, e solo di una
pianificata con la sua istruzione; una a mano «la avvii solo tu», una rotta
dice il difetto, «In pausa, e non partirà: …») · ferma/ferme = bloccata da
un blocco globale · da sistemare · categoria «Altro» · «Note
(facoltative)».

Voce: prima persona, tu; titoli-domanda con l'oggetto tra «» («Eliminare
«Controllo mattutino»?»); il pulsante che tiene dice cosa tiene («Tienila»,
«Tieni il mio», «Continua a modificare»); i campi, nelle frasi, col loro
nome tra «» («Correggi «Quando»», «riscrive «Cosa deve fare», «Quando» e
«Nome»»); il motivo davanti alle date è una proposizione («Prossima, quando
la riattivi: …»); conferme brevi col punto; caricamenti con «…»; il motivo
in coda dopo i due punti; «—» per l'ignoto; niente emoji.

A voce il «·» è sempre una virgola: toast, riassunto, nome della riga;
titolo, riga di quando e risposta dell'agente nello storico; «Prossime» e i
limiti dell'editor. Nel nome della riga il «—» si dice «non disponibile».
Su Linux un toast con un'azione finisce con «Nel messaggio c'è
«Annulla».». Un errore riconosciuto come inglese (dalle parole che
l'italiano non ha, da un elenco) non arriva alla frase che si vede: si dice
«Non è riuscita per un motivo che non so tradurre.», e il testo com'è
arrivato resta sotto «Dettagli tecnici». Si riconosce solo dalle parole
dell'elenco: «Stack Overflow» o «Socket timeout», fatte di prestiti che
anche i messaggi italiani usano, passano come sono («Non è riuscita: stack
Overflow.»).

Le etichette inglesi degli enum restano nel modello (le leggono test e
strumenti); l'interfaccia usa una tabella italiana sua.

## 10. Aspetto

- Solo `HudTheme` (niente iOS system*, niente gradienti viola-blu, niente
  colori scritti a mano), solo `AppIcons` (Lucide; si aggiungono clock,
  calendarClock, repeat, timer, circlePause, circlePlay, squarePen).
- Superfici piatte; un solo primario per superficie, bianco su corallo via
  `onColor`.
- Testo bianco ≥ .55; errori in `SettingsText.errorColor`; stati con glifo e
  parola, mai solo colore; tono sul glifo e sul bordo, mai sulle parole.
- Larghezze: pagina 1080, modulo 640 dentro l'editor, fogli e toast 560,
  domande 420.
- Raggi: 20 il foglio dello storico; 16 i dialoghi (l'editor, le sue
  domande, «Eliminare «nome»?»); 12 pannelli e righe (righe, schede, banner,
  riepilogo, campi, menu, toast, esecuzioni); 10 pulsanti, chip, piastrelle
  e scelte dell'autonomia; 6 i chip dei tasti e le etichette delle schede.
- Un glifo, un significato. Gli stati vengono da una tabella sola
  (`automationStateLook`, nell'inchiostro):
  - calendario-orologio corallo «Pianificata»; ⏵ cerchio-play neutro «Solo
    a mano» (la piastrella, il chip di «Quando», i modelli senza
    pianificazione, «Riattiva» di una a mano); ▷ «Esegui ora»; cerchio-pausa
    indaco «In pausa»; power ambra «Ferma» (la piastrella, il riassunto, le
    righe del banner, «Riaccendile»);
  - la clessidra viola tenue «In coda», lo spinner viola tenue «In corso»
    (fermo, l'anello a tre quarti); lo spinner dell'area
    (`AutomationWorkingGlyph`) è uno solo per la piastrella in corso e per
    «Esegui ora» al lavoro, nella riga e nello storico vuoto;
  - il triangolo ambra è un difetto o un avviso, e «Bloccata dal controllo
    di sicurezza»; ⊗ la croce cerchiata rossa un errore (sotto un campo, nel
    piede, e la lista o lo storico che non si leggono); ✕ rossa una
    fallita; la spina staccata neutra una fallita da fuori, o interrotta;
    il cerchio-stop neutro «Annullata»; l'aeroplanino neutro «Affidata
    all'agente»; la spunta verde «Completata» e «Capito»;
  - solo nello storico: ✋ «Serve te» (neutra, «Fermata a chiedere») e ⏱
    una durata.
  La guardia `_glyphHomes` ne tiene la tabella: undici glifi di stato (✋,
  ⏱, ⏵, il power, la pausa, il cerchio-stop, il triangolo, ⊗, la ✕, la
  spina staccata, la clessidra), ognuno solo nei file della sua cosa,
  riconosciuto per valore (anche sotto un altro nome di `AppIcons` o da
  `RunToneStyle.of`); altrove la ✕ può dire solo «Chiudi», e l'icona lo
  dice nella sua etichetta.
- Il testo ingrandito: ogni glifo cresce con le parole accanto; la
  piastrella fino a 1,5× (54 per una da 36); il ⋯ è un quadrato da 40 che a
  2× ne misura 58; la soglia sotto cui i controlli della riga vanno sotto il
  testo cresce con lui. Il menu ⋯ si allarga col testo (i 280 px di
  Material per la scala del testo, al più la finestra meno 16 px), così a
  1,5× e 2× ogni voce sta su un rigo e il menu resta nella finestra; la
  freccia di «Su quale progetto» cresce anche lei (36 a 2×, nel campo alto
  58).
- Fuoco sempre visibile: un anello di 2 px viola tenue (`violetSoft`), su
  tutto. Sui pulsanti contornati, di testo e a icona e sui chip gli si
  aggiunge un velo bianco al 20 %, come nelle Impostazioni: quello di
  Material, al 10-12 %, sulla notte quasi non si vede. La riga «Attiva»
  dell'editor è quella delle Impostazioni: il velo al 20 %, senza anello. I
  campi hanno l'anello viola nel bordo, non il corallo delle Impostazioni,
  che sembrava il rosso di un errore; un campo che non va ha il bordo
  rosso, 1,5 px e 2 col fuoco.
- Sulle superfici di vetro con parole o glifi colorati dentro — le righe
  della lista, le schede dei modelli, le esecuzioni dello storico — e sui
  pulsanti pieni, invece, niente velo bianco al 20 %, per un contrasto
  misurato: portava il corallo di «Vedi perché» da 4,8:1 a 2,5:1, il glifo
  corallo delle schede a 2,3:1 sulla sua piastrella, e la scritta bianca
  sul corallo pieno da 3,1:1 a 2,5:1. Righe e schede hanno l'anello da
  solo, e sotto il puntatore schiariscono il bordo, non il fondo. I
  pulsanti pieni della pagina e dell'editor tengono il velo leggero di
  Material (bianco al 10 %: i due primari si accendono uguali); quelli
  dello storico («Correggi», «Scrivi cosa deve fare») scuriscono invece di
  schiarire, notte al 18 %, e col fuoco la scritta sale a 4,1:1. Nei menu
  (⋯ e «Su quale progetto») la voce col fuoco ha l'anello da solo, l'unico
  segno del fuoco: col velo bianco al 20 % il cestino rosso di «Elimina…»
  scendeva a 2,0:1 e l'anello a 2,8:1. La scelta di adesso di «Su quale
  progetto» tiene una fascia bianca all'8 %, come il lampo della pressione
  dei due menu: al 25 % di Material l'anello della voce col fuoco, che
  aperta dalla tastiera è proprio lei, scendeva a 2,8:1 e la cartella al
  60 % a 4:1; così l'anello resta sopra 3:1 e la cartella sopra 4,5:1,
  anche sotto il puntatore. Le parole corallo (il passo della riga, l'azione
  dei toast) scuriscono sotto il puntatore, la notte al 10 % (24 premute),
  mai un velo chiaro.
- L'anello di righe, schede, esecuzioni e scelte dell'autonomia si accende
  solo dalla tastiera, come `:focus-visible`: un clic non lo accende (alla
  riga dà il fuoco, perché i tasti agiscano su di lei).
- Bersagli ≥ 40×40, anche sul tema compatto di Linux, che stringe i
  pulsanti di Material a 32. I pulsanti dell'area dicono
  `VisualDensity.standard`, e il fuoco dei pulsanti di testo, pieni e a
  icona è `AutomationInk.focusRing` (l'anello, e il velo dove non toglie
  contrasto). Le domande hanno due ricette: chi rinuncia
  (`AutomationInk.dismiss`, le parole al 75 %: «Tienila», «Tieni il mio»,
  «Continua a modificare», e «Annulla» dell'editor) e chi fa quello che non
  si disfa (`AutomationInk.destructive`, contornato di rosso, il glifo rosso
  quando c'è e le parole bianche: «Elimina», «Sostituisci», «Scarta»). Il
  «Chiudi» dell'area, la ✕ dell'editor e dello storico: 40×40, raggio 10,
  8 px d'aria, il glifo da 18 nel corpo dell'area cresciuto col testo (52
  col testo al doppio), i veli bianchi all'8, 14 e 20 % e l'anello.
- Non ancora allineati: i toast e i menu (⋯, «Su quale progetto») tengono
  l'ombra di Material, un alone scuro e morbido sulla notte (piatti o no,
  lo decide l'utente; il bordo nero pesante delle prime PNG era il filo con
  cui il banco dei test disegna l'elevazione, non l'app); una riga dello
  storico accende il suo anello anche quando il fuoco è su un suo
  pulsante, che ha il proprio.
- Movimento: ogni animazione guarda `disableAnimations` e il «Risparmio
  energia». Con l'uno o l'altro i dialoghi (l'editor, anche a schermo
  intero, le sue domande, «Eliminare «nome»?») e i menu compaiono fermi,
  lo storico non scorre, i toast entrano ed escono fermi, i chip non
  sfumano, la pagina salta a «Parti da un modello» invece di scorrere, e gli
  spinner si fermano sull'anello a tre quarti. Niente entrate animate; la
  riga nuova si illumina, non si muove (col movimento ridotto la luce resta
  accesa, ferma, per lo stesso tempo). Le sfumature di chi scorre sono
  ferme: ci sono o non ci sono.
- Tema chiaro di sistema: superfici notte forzate come `_NightDialog`.

## 11. Test e guardie

- Funzioni pure con test: descrizione del cron e prossime esecuzioni (stessa
  semantica dello scheduler: ora locale, minuto, giorno-mese E giorno-
  settimana, 0 e 7 = domenica, date impossibili = mai), tempo futuro in
  italiano, stato di un'automazione con il primo motivo che la blocca,
  riassunto e gruppi, traduzione degli errori (l'inglese che riconosce non
  passa). E ancora: il parser nei due modi, severo e indulgente (una
  tabella di frasi col loro cron, o null, e le frasi intere della chat, di
  cui l'indulgente legge il quando e che il severo rifiuta), l'esito di
  un'esecuzione (`lastRunOf`: dalla coda, dalla memoria, da fuori, se si
  riprende), il nome proposto, `validate`, `formatRunAgo`, i giorni dello
  storico (`historyDayLabel`) e l'orologio delle righe, che batte al minuto
  dell'epoca anche al cambio dell'ora legale.
- Widget e provider: pagina (stati, gruppi, banner, giro del Tab e il suo
  ordine regione per regione, l'arrivo da fuori che porta in vista e il
  clic che non fa saltare, Esc tenuto premuto anche a pagina appena
  aperta, il fuoco dopo un gesto del banner), riga e lista (azioni, tastiera anche coi tasti tenuti, legenda,
  semantica, menu anche col testo a 1,5× e 2×, eliminazione, la stessa
  parola e lo stesso glifo dello storico vero), editor (crea, modifica,
  modelli, presets, errori, scarto, piede, quello che sente Orca e le sue
  due guardie — un annuncio più nuovo vince, un fuoco già spostato fa
  tacere quello che lo aspettava —, le regole del piede su Linux, Ctrl+Invio
  anche del tastierino e Invio, anche del tastierino, o Spazio su «Su quale
  progetto» tenuti premuti), storico (stati dal
  compito, giorni, rimedio, «Esegui ora», tastiera e voce, Invio e Spazio
  tenuti premuti, un glifo e un bordo per ogni esito), toast (una volta,
  fermi, il pulsante dell'area, quello di un'altra parte dell'app che se ne
  va lo stesso), inchiostro, galleria, scheduler (senza istruzione o con un
  cron che la riga non capisce non pianifica; allo scatto ricontrolla
  pausa, eliminazione e cancello). Il risparmio energia è provato dov'è il movimento: lo
  scorrimento della pagina, la luce della riga, «Riprovo…», l'editor, lo
  storico, i toast.
- Il banco: `AutomationTestBench` (automation_test_harness.dart), con un
  database in memoria, una coda finta, l'orologio fermo (martedì 3 novembre
  2026, 07:00), il cancello aperto e niente disco (le cartelle sotto
  `kMissingFolderRoot`, «/non/esiste», mancano; la memoria degli agenti è
  `FakeAgentMemory`, `bench.memory.remember`). La coda finta non sa
  riprendere niente: i test di un «Serve te» dal vivo sostituiscono
  `automationTaskResumableProvider` con vero.
- I test che inchiodano la vecchia interfaccia si riscrivono di proposito,
  non si cancellano: `template_prefill_test` diventa «Usa questo modello»
  apre l'editor precompilato; il sito «Crea automazione» di
  `glass_chips_test` passa ai chip di «Quando»; `automation_edit_sheet_test`
  diventa il test dell'editor (stesse etichette Nome / Cosa deve fare /
  Quando, FilledButton «Salva»); `automation_runs_sheet_test` segue le nuove
  parole.
- Guardie: l'area in `hud_palette_guard_test` e `text_contrast_guard_test`;
  `automation_guards_test`, sullo stile di `board_guards_test`: solo
  `AppIcons`; colori da `HudTheme` o bianco, mai scritti a mano (anche un
  `Color` da un numero decimale o da un nome) né presi dal tema o dallo
  schema dei colori di Material; niente print; le parole mai nei toni di
  stato né in un bianco sotto .55, col colore e la sua opacità seguiti fino
  a dove nascono (un numero, un nome, i due rami di un ternario; vale
  l'ultima data), e un'opacità che non si vede — un conto, `Color.lerp` o
  `alphaBlend` verso un trasparente, un bianco spento o la notte — non
  passa; le chiavi che cominciano con `auto.`, anche `ObjectKey` e
  `GlobalObjectKey`; fra i widget solo gli import del disegno (`_imports`),
  e nessun giro in tutta l'area, nemmeno attraverso un file che ne
  riesporta un altro; un glifo un significato (`_glyphHomes`, la tabella
  del §10); su Linux ogni bersaglio con un nome che Orca sente
  (`linuxNamedTargetGuideline`: un'etichetta, mai il solo suggerimento),
  provato su ogni schermata dell'area coi suoi stati, i menu e le domande
  aperti. Un'eccezione si sa (`_topBarUnnamed`, a11y-12): i due pulsanti a
  icona della barra in alto, fuori dall'area, «Apri il menu» e «Torna alla
  plancia (Esc)», col nome solo nel suggerimento; quando avranno un nome la
  prova della pagina fallirà finché non la si toglie. E ogni regola è
  provata su violazioni piantate (`AUTOMATION_GUARDS_ROOT`). La stessa
  guardia prova che il banco delle PNG disegna come Linux anche dentro le
  superfici dell'area, che si rimettono intorno `AppTheme.darkTheme`, e con
  le ombre vere.
- PNG: `AUTOMATIONS_PNG=<cartella> flutter test --no-pub
  test/features/automation/png` scrive `automation-<caso>-<w>x<h>.png`, coi
  font della plancia, come su Linux e con le ombre vere di Material
  (`drawAutomationPng` le accende: il banco dei test le disegna come un
  filo nero); di solito a 1440×900, 1100×760 e 560×900, alcuni casi a una
  misura sola. Casi: page-list, -empty, -autonomy, -both-blocks, -models,
  -textscale, -focus-primary, -focus-autonomy, sidebar-active, -needs-fix;
  list, -empty, -error, -error-details, -steps, -sandbox, -highlight,
  -hover-paused, -paused-kinds, -focus, -end, -menu, -menu-off,
  -menu-paused, -menu-paused-x15, -menu-keys, -menu-keys-x2, -delete,
  -text2x; gallery, -hover, -focus, -in-use, -narrow, -text2x;
  editor-empty, -evening, -edit-warning, -edit-custom, -schedule-error,
  -replace, -discard, -in-use, -in-use-focus, -paused-empty,
  -paused-manual, -project-menu-keys, -text2x, -text2x-project; history,
  -other, -other-restart, -retry, -long, -long-focus, -empty, -empty-busy,
  -empty-write, -no-instruction, -error, -error-details, -error-retrying,
  -text2x; toast, toast-focus.

## 12. Fuori da qui, per l'utente

- `kAutomationsEnabled`: acceso il 2026-11-03, su decisione dell'utente,
  in un commit suo dopo quelli del redesign. Rispegnere l'area è la stessa
  riga, `false`.
- Banco di prova Facebook (`/automation/facebook-test`): scollegato dalla
  testata, il file e la rotta restano. Eliminarlo o spostarlo è una
  rimozione: chiede il tuo ok.
- Codice morto trovato (automation_screen.dart, available_templates_widget,
  facebook_automation_simulator, i modelli di servizio, il servizio «AI
  Assist» che nessuna interfaccia chiama più): resta, elencato nel resoconto.
- Notifica che nomina l'automazione al termine del compito: da fare dopo,
  tocca il pannello agenti.
- Testi inglesi fuori area trovati per strada: project_detail_screen.dart
  1057, 2005, 2009; document_window.dart 129, 133.
