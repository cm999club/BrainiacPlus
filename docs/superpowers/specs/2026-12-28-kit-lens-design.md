# Il Kit con la Lente

Data: 2026-12-28. Richiesta dell'utente: pulsanti del Kit molto migliori, di
vetro liquido spesso, con almeno due categorie in più. Fra tre concetti
(Lastre, Lente, Gocce) ha scelto la **Lente**, e poi: via la riga col nome del
progetto, che ripete la testata; schede al centro; ogni scheda si stacca;
categorie scelte in base ai servizi in uso.

## 1. Le sezioni

| Gruppo | Schede |
|---|---|
| Progetto | Brand · Descrizione · Piano · Avvio |
| Agente | Regole · Skill · Memoria · Squadra · Fonti |
| Servizi | Database · Variabili · App creative · Motore AI, solo se in uso, e «Aggiungi» |

- «Avvio» manca nei progetti fatti di file: non c'è niente da avviare.
- Un servizio è in uso quando il progetto ne porta il segno: la cartella
  `supabase/` o un collegamento al cloud, un `.env` con delle variabili, un'app
  ArtCraft collegata, un motore cloud scelto. Gli altri stanno in «Aggiungi».
- Il Kit si apre dove serve: prima ciò che va sistemato (brand da riapplicare,
  file illeggibile), poi descrizione o piano mancanti, poi il piano.
- Gli stati vengono dai file, letti una volta sola (`kitStatusProvider`). Del
  `.env` solo i nomi delle variabili.

## 2. Il gesto

- Un clic sceglie la scheda: la lente ci scorre sopra e sotto compare cosa
  contiene, con un pulsante solo. Un secondo clic la apre. Frecce e Invio
  fanno lo stesso.
- «Stacca» la mette in una scheda sua nella pagina (la stanza la danno mappa e
  git, non il Kit); trascinata fuori dalla barra diventa una finestra dove la
  si lascia. Staccata, il Kit dice dov'è e offre «Riaggancia».
- In un pannello basso resta la barra: lì un clic apre subito, e accanto ai
  gruppi c'è l'icona per staccare o per riapplicare il brand.
- Una pagina nuova dà al Kit l'altezza per mostrarsi intero già in una finestra
  di 1400×900; le pagine che la persona ha già disposto restano come sono.

## 3. Il vetro

Un `CustomPainter`: bordo spesso, riflessi, ombra e, dentro la lente, la stessa
scena ingrandita. Lo sfondo si disegna una volta e si riusa come immagine.
Nessuna sfocatura dal vivo e nessuno shader: costa poco ed è lo stesso disegno
su Linux, macOS e Windows. Con «riduci movimento» la lente salta senza
scorrere.

## 4. Limiti

- Su Mac e Windows lo provano i workflow, non una persona su una macchina vera.
- I telefoni non hanno il Kit: niente cambia lì.
