# Database del progetto: Supabase sul computer e nel cloud

Data: 2026-12-26. Richiesta dell'utente: gestire in automatico i database dei
progetti e vederne i dati, con Supabase locale e cloud.

## In breve

Ogni progetto può avere un suo Supabase: tabelle, accessi, file. Si lavora
sul computer, con dati di prova; il cloud arriva dopo, per l'app pubblicata,
e ogni passo che lo tocca si conferma.

| Tappa | Cosa dà | Stato |
|---|---|---|
| 1 | Pagina «Database»: accendi, spegni, tabelle e righe, pannello di Supabase, applica le modifiche, collega l'app | fatta |
| 2 | L'assistente legge i dati e propone le modifiche; quelle che cancellano si confermano | da fare |
| 3 | Cloud: accesso, scelta del progetto, anteprima delle modifiche, conferma, invio | fatta, mai provata con un account vero |
| 4 | «Con database» nella creazione di un progetto nuovo | da fare |

## Cosa si è provato (CLI 3.8.0, 2026-12-26)

- `supabase start` pubblica le porte su `0.0.0.0` con la password «postgres»:
  un altro computer della rete apre Studio. Verificato.
- La modalità «stack» con Docker rifiuta `127.0.0.1`; il suo motore nativo lo
  accetta, ma è in alpha, esclude Windows e nella prova non è partito.
- La strada stabile con `--network-id` su una rete creata con
  `com.docker.network.bridge.host_binding_ipv4=127.0.0.1` tiene tutte le porte
  sul computer. Verificato, anche con due progetti accesi insieme.
- Senza log, ritocco immagini e pooler usa circa 1,1 GB di memoria. Le
  immagini scaricate sono circa 2 GB.
- Il numero di righe stimato da PostgreSQL (`reltuples`) sbaglia: si conta.

## Tappa 1

- **Programma**: `npx -y supabase@3.8.0`, argomenti fissi, nessuna shell. Su
  Windows `node.exe` con `npx-cli.js` (`npx_locator.dart`, in comune con SEO).
- **Primo avvio**: `init`, poi nome e porte del progetto nella
  configurazione, rete Docker, `start`, controllo delle porte.
- **Stati della scheda**: manca Docker o Node, problema, spento, al lavoro,
  acceso. Il lavoro continua a scheda chiusa.
- **Modifiche**: file SQL in `supabase/migrations/`, scritti dall'assistente
  e applicati dalla persona con «Applica in locale».

## La pagina

La prima versione era una scheda in un angolo, e l'utente non l'ha voluta
(2026-12-26): si deve capire che è Supabase. La scheda ora è un riassunto e
apre una pagina intera.

- **Aspetto**: logo e verde `#3ECF8E` ufficiali
  (https://supabase.com/brand-assets), fondo scuro `#1C1C1C`. Il cloud ha
  l'ambra, perché non si confonda col computer.
- **Barra**: «Panoramica», «Tabelle», «SQL», «Utenti», «File», «Modifiche» e
  l'interruttore «Locale» · «Cloud». Quattro di queste sono il pannello vero
  di Supabase dentro l'app; su Mac e Windows si aprono nel browser.
- **Panoramica**: tre passi, lavora qui, prepara le modifiche, metti in
  produzione, ognuno col suo stato; poi le tabelle con le righe vere e
  l'avviso «Senza protezione» se mancano le regole di accesso (RLS).

## Tappa 2: l'assistente

Strumento `database` nella chat del PC: leggere tabelle e righe (sola
lettura) e applicare le modifiche. Una modifica che cancella o riscrive dati
passa da una card di conferma. Solo locale.

## Tappa 3: il cloud

- Accesso con una chiave che la persona crea sulla pagina di Supabase, aperta
  accanto. Va a `supabase login` nell'ambiente e la conserva il programma, mai
  il progetto né la chat.
- Si collega un progetto che c'è già; per crearne uno si apre la pagina di
  Supabase, dove piano, regione e costo li sceglie la persona.
- Invio: anteprima (`db push --dry-run`), riepilogo col nome del progetto e un
  avviso sulle modifiche che cancellano dati, conferma. Partono solo i file
  letti. Mai ripristini né dati di prova nel cloud.
- «Collega l'app» scrive indirizzo e chiave pubblicabile in
  `.env.production.local`, separato da quello del locale.
- Prezzi letti il 2026-12-26 (https://supabase.com/pricing): gratis due
  progetti attivi da 500 MB, in pausa dopo una settimana senza uso; Pro da 25
  dollari al mese. Per dati veri di clienti serve il piano con i backup.

## Sistemi

| | Linux | macOS | Windows |
|---|---|---|---|
| Programma e configurazione | provati | prova in `test/macos/` | prova in `test/windows/` |
| Database acceso, porte chiuse | provato con Docker Engine | da provare con Docker Desktop | da provare con Docker Desktop |
| Pannello di Supabase | dentro l'app, provato | nel browser | nel browser |
| Cloud | provato con un servizio finto | stesso codice, da provare | stesso codice, da provare |

Docker Desktop potrebbe trattare in modo diverso l'opzione della rete: per
questo la scheda guarda le porte dopo l'avvio e spegne se sono aperte.
Android e iPhone non sono toccati.
