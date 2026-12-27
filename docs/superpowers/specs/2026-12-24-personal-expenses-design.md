# Le mie spese — design

Richiesta dell'utente (2026-12-24): caricare le bollette, gestire le proprie
spese (bollette, abbonamenti, altro) nella sezione Consumi e risparmio, e
collegare servizi come Google per vedere i propri abbonamenti.

## Scelte

- **Seconda metà di `/usage`**, non una pagina nuova: «Consumi AI» e «Le mie
  spese». La bolletta è il punto in comune: dà il prezzo della corrente.
- **Il PDF si legge qui**, senza AI e senza rete. `dart_pdf_reader` (Apache
  2.0, Dart puro, editore verificato) apre il file; `lib/core/pdf` ne ricava
  le parole con la posizione. Scartato pdfium: libreria nativa scaricata alla
  build, che entrerebbe anche in Android.
- **Etichetta e valore si uniscono a occhio**: il valore è sulla stessa riga,
  a destra, o subito sotto nella stessa colonna. L'ordine del testo nel file
  non dice niente.
- **La persona conferma sempre**: il modulo si apre coi dati trovati; quello
  che manca resta vuoto. Scansioni e PDF protetti si scrivono a mano, e la
  copia resta con la spesa.
- **Prezzo marginale**: lo «scontrino dell'energia» (in vigore da luglio 2025)
  dà la quota per consumi in €/kWh; con accise e IVA è quanto costa un kWh in
  più. Si usa per i consumi dell'AI solo con una spunta.
- **Google**: la Data Portability API è l'unica via per i propri abbonamenti
  di Google Play. Client OAuth della persona (quello della card Google),
  accesso a parte, un solo permesso, condiviso una volta. Chi non vuole un
  progetto Google Cloud carica il file di Takeout: lo legge lo stesso lettore.
- **Niente Gmail**, all'inizio: chiede di leggere le mail. L'utente l'ha
  chiesto il 2026-12-26: vedi «Dalle ricevute di Gmail».

## Dalle ricevute di Gmail

Terza richiesta (2026-12-26): ora che Google è collegato, aggiornare da qui
gli abbonamenti di Google.

- **È la strada principale**: niente secondo accesso, niente account di
  fatturazione, niente attesa. File di Takeout e Data Portability API restano
  sotto «Altri modi».
- **L'app parla con Gmail da sé**, col permesso di lettura che la suite ha già.
  Scartato lo strumento MCP: il testo delle mail passerebbe dalla chat e dal
  modello, e la pagina promette il contrario.
- **Solo un mittente**, ultimi 400 giorni (un abbonamento annuale ha così la sua
  ultima ricevuta), al più 400 messaggi.
- **Cosa si cerca**: numero d'ordine `GPA.`, «nome (app)», prezzo con periodo.
  Sono le parti che non cambiano con la lingua. Il resto si conta come «non
  capito» e si dice.
- **Rinnovo** = ultima ricevuta + periodo. Oltre cinque giorni senza ricevuta,
  o con una disdetta, l'abbonamento è finito.
- **Rileggere non sposta il passato**: la data della spesa resta la prima che
  porta al prossimo rinnovo, così i mesi pagati restano nei totali.
- **Niente disdetta dall'app**: Google non ha un'API per chi paga; c'è il link.
- **Niente promemoria nel calendario**: i rinnovi sono già in «In scadenza», e
  scrivere nel calendario della persona va chiesto.

## Le entrate

Seconda richiesta dello stesso giorno: una sezione per lo stipendio e le altre
entrate (contratti, gestione, altro).

- **Terza parte della pagina**, «Le mie entrate», con gli stessi pannelli:
  un'entrata si ripete, scade e si segna come una spesa.
- **Importo netto**, scritto a mano. Le tredicesime sono un'entrata a parte
  che si ripete ogni anno; un contratto ha un ultimo giorno.
- **Un'entrata attesa una volta e non arrivata è «in ritardo»**, finché non si
  segna come ricevuta: serve per le fatture dei clienti.
- **«Cosa resta»**, entrate meno spese del mese e dell'anno, in tutte e due le
  parti della pagina.

## Limiti

- Cambiare l'importo di qualcosa che si ripete cambia anche i mesi passati: il
  modulo dell'entrata lo dice e consiglia di chiuderla e aprirne una nuova.

- Le ricevute arrivano all'account che paga: se non è quello collegato, non si
  trovano. L'impaginazione viene da esempi pubblici in inglese; nelle altre
  lingue è dedotta.
- Google elenca solo ciò che si paga con Google Play; un abbonamento preso sul
  sito di un servizio non c'è.
- La forma esatta dell'esportazione viene dalla documentazione di Google, non
  da un file vero: il lettore è tollerante sui nomi dei campi.
- L'API vuole un account di fatturazione nel progetto Google Cloud, e la
  preparazione dura da minuti a ore.
- Non esiste un'API per la propria bolletta aperta a un privato (ARERA apre il
  Portale Consumi solo a soggetti accreditati).
- Le spese in altre valute si tengono ma non entrano nei totali: nessun cambio
  si chiede alla rete.
