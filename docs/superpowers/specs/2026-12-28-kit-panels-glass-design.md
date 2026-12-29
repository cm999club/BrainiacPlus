# Le schede del Kit in vetro

Data: 2026-12-28. Richiesta dell'utente: migliorare tutte le schede, non solo
nella grafica ma anche in quello che ci si fa; riorganizzarle; avvicinarle al
vetro coi bottoni grandi della Lente (`2026-12-28-kit-lens-design.md`). Il
brand (scheda, hub, telefono) è un lavoro a parte.

## 1. I pezzi comuni

`lib/core/widgets/glass/`: `glass_paint.dart` dipinge, `glass_kit.dart` dà i
pezzi. `GlassPane` mette i controlli Material che contiene nello stesso vetro,
così un campo o un interruttore non si riscrive. Niente `BackdropFilter` né
shader, come nella Lente.

## 2. Cosa vale per ogni scheda

- In cima una frase dice a cosa serve la scheda.
- Vuota, offre il primo passo invece di dire che è vuota.
- Un pulsante rosso solo: la cosa che si fa più spesso.
- Ciò che si toglie torna con «Annulla».
- Il file resta la fonte: la vista guidata lo legge e lo riscrive, e quello
  che non riconosce resta com'era.
- Regge 240 px di larghezza e il testo ingrandito a 1,5.

## 3. Scheda per scheda

| Scheda | Cosa cambia nell'uso |
|---|---|
| Descrizione | domande guidate, una sezione ciascuna, sopra lo stesso `description.md` |
| Piano | «Adesso» col passo da fare e il suo avvio; obiettivo e passi si scrivono e si inseriscono lì |
| Avvio | i comandi si provano con «Prova» prima di salvarli |
| Regole | gruppi in vetro, aggiunta in cima, «Annulla» |
| Skill | nome, descrizione e quando usarla in campi, non più solo testo |
| Memoria | una riga per ricordo, e quanto ne arriva davvero all'agente |
| Squadra | ruoli e cartelle a tessere |
| Fonti | aggiunta in cima, una fonte tolta si rimette |
| Variabili | si incolla un `.env` intero, con l'elenco di ciò che cambia; i nomi che mancano rispetto al file d'esempio (solo i nomi) |
| Motore AI | due tessere, locale o cloud; prezzi sulle tessere dei modelli; tetto di spesa a scelte pronte; «Torna indietro» |
| Database | locale e cloud a tessere, «Apri Supabase» grande |
| App creative | un elenco solo (prima erano due), app consigliate, «Annulla» quando se ne stacca una |
| Sandbox, Thread | stesso vetro, stessi stati vuoti |

La scheda «Motore AI» sceglie solo fra il motore dell'app e il cloud: quale
motore locale risponda si decide in Impostazioni → Motore.

## 4. Sistemi

Le schede sono Flutter puro e uguali su Linux, macOS e Windows; i test dei
gesti girano anche in `test/macos/` e `test/windows/`. I telefoni non hanno il
Kit.
