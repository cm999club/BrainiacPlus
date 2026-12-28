# La pagina Brand, sul computer e sui telefoni

Data: 2026-12-28. Richiesta dell'utente: migliorare nettamente il brand di un
progetto, sul computer e sul telefono, «non solo a livello grafico ma anche a
livello di utilizzo», nello stile di vetro e pulsanti grandi della Lente.

## 1. Che cosa non andava

- Due schede, Identità e File, per una cosa sola: il logo si caricava in una e
  si sceglieva nell'altra, e sceglierlo di là non cambiava l'identità.
- Un pulsante «Salva» da ricordare, prima di un altro pulsante «Applica».
- Niente diceva cosa mancava né a cosa serviva il brand una volta fatto.
- Sul telefono si leggeva un elenco di codici di colore, senza le grafiche e
  senza poter cambiare niente.

## 2. Sul computer

| Sezione | Che cosa si fa |
|---|---|
| Panoramica | si vede il brand, e un pulsante grande porta al prossimo passo |
| Nome | nome e tagline; tre proposte dall'agente |
| Logo | caricarlo, vederlo su bianco, nero e sul colore, le varianti |
| Colori | palette per tema, contrasto misurato, colori presi dal logo |
| Caratteri | tre abbinamenti pronti, o la famiglia ruolo per ruolo |
| Grafiche | galleria con filtro per forma, trascinare per aggiungere |
| Usa | «Applica» con la revisione, archivio .zip, sito, richieste all'agente |

- **Si salva da sé** dopo una pausa breve; «Annulla» torna a prima dell'ultima
  modifica. «Applica» resta voluto, perché scrive nei file del progetto.
- Larga: l'indice a sinistra e l'anteprima viva a destra. Stretta: le sezioni
  in una barra in alto.
- Le richieste all'agente si scrivono nella chat e le manda la persona.
- L'archivio .zip porta loghi, grafiche, font, colori in CSS e JSON.

## 3. Sui telefoni

- Cinque schede: Brand, Colori, Caratteri, Logo, Grafiche. Su Android coi
  pezzi del computer, su iPhone e iPad con quelli di `Look.swift`.
- Nome, frase, colori, temi e caratteri **si cambiano**, da ogni telefono
  collegato: sono dati della persona, e l'agente non c'entra. Aggiungere file
  e «Applica» restano sul computer.
- `project.brand` dà identità, versione (`rev`) ed elenco dei file;
  `project.brand.image` un'immagine per volta, rimpicciolita, sotto il limite
  di un messaggio; `project.brand.set` solo i campi toccati.
- Se intanto il file è cambiato sul computer la risposta è `changed`: il
  telefono rilegge, rimette le sue modifiche sopra e lo dice. Nessuna delle
  due va persa.
- Un computer più vecchio non conosce questi metodi: la pagina si apre con
  `project.identity`, da guardare soltanto.

## 4. Che cosa resta aperto

- Aggiungere un logo o una grafica dal telefono: la strada dei file c'è
  (`upload`), manca lo smistamento nel brand.
- La pagina SwiftUI la compila e la fotografa solo `ios-build`.
