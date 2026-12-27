# Personalizza plancia: widget liberi e pannelli propri

Richiesta dell'utente (2026-12-27): «Personalizza plancia» molto più moderna,
come dentro un progetto; personalizzabile; con la possibilità di creare
pannelli propri. Continua `2026-10-26-dashboard-board-design.md` e riusa i
pannelli di `2026-12-16-project-layout-custom-panels-design.md`.

## Cosa cambia

1. **Plancia larga (4 corsie, da 1128 px di finestra)**: ogni widget sta dove
   la persona lo mette, su una griglia fine di 48 colonne e righe da 20 px. Si
   prende dall'intestazione, si tira da ogni lato o dall'angolo; i vicini
   fanno posto mentre si trascina e un riquadro dice dove arriva.
2. **Senza entrare in modifica**: col mouse su un widget compaiono la presa,
   il menu ⋯ e i lati, come nella pagina di un progetto.
3. **Galleria**: «Aggiungi widget» è la galleria dei progetti
   (`panel_gallery.dart`) con l'anteprima dal vivo. Un widget già presente si
   porta in vista. Da «Aggiungi qui» in uno spazio libero, lo riempie.
4. **Pannelli propri**: «Crea pannello» apre la scheda dei progetti
   (`create_panel_dialog.dart`) con in più «Da dove prende i file»: la plancia
   o un progetto. Nota, lista, pulsanti, documento, cartella, pagina HTML,
   pagina web, fatto dall'agente.
5. **Barra** di modifica: Aggiungi widget · Crea pannello · Annulla · Elenco ·
   Ripristina · Fine. Ctrl+Z annulla (nei campi di testo resta del campo).

## Scelte

- **La plancia già salvata non cambia.** Stessa chiave (`dashboard_board_v2`),
  un campo in più per widget (`rect`). Finché nessuno sposta niente i `rect`
  non ci sono e la plancia è quella di `packBoard`, al pixel; se dopo un gesto
  i posti tornano uguali a quelli dell'ordine, si tolgono di nuovo.
- **Non il motore dei progetti** (`TiledLayout`): lì la pagina è alta quanto la
  finestra e i pannelli si spartiscono lo spazio in frazioni; la plancia scorre
  in verticale e ha righe fisse. In comune restano maniglia, spazio tratteggiato,
  galleria, scheda di creazione e contenuto dei pannelli.
- **Il gesto si calcola da com'era all'inizio**, mai dal fotogramma prima:
  tornare indietro col puntatore rimette tutto com'era.
- **Un lato si ferma al minimo del vicino** e lo manda sotto solo dopo un tiro
  deciso (tre colonne oltre, circa 95 px).
- **Una pagina web sta sopra tutto ciò che disegna l'app** (è una vista del
  sistema): mentre è aperto un dialogo, un menu o un'altra pagina, lascia il
  posto a un segnaposto. Sulla plancia copre anche il Core, se si incrociano.
- **Sotto le 4 corsie** resta la lista ordinata di prima: `TileSpan` e ordine
  seguono i posti scelti, così la finestra stretta e le versioni vecchie
  vedono una plancia sensata.
- **Core sopra la finestra**: il suo widget non c'è né fuori né dentro la
  modifica della plancia larga, ma resta scritto (`board_shown.dart`).
- **Un pannello sta tutto nella `config` del suo widget** (`{panel, root}`):
  «Annulla» e la scrittura della plancia valgono anche per lui. I file dei
  pannelli della plancia stanno in `~/BrainiacPlus/plancia` (non in
  `~/.brainiac`, che i lettori rifiutano), con un `.gitignore` che li nasconde.
  Togliere un pannello non cancella il suo file.
- **Comandi**: «Avvia», «Compila» e «Test» ci sono solo per un pannello di un
  progetto e partono nella sua pagina, dov'è la console. Una frase va alla chat
  puntata su quel progetto; se la chat lavora altrove si dice, non si manda.
- **Fatto dall'agente**: parte nella coda in background, in quella cartella.

## Limiti

- Al dito, sulla plancia larga, si passa dalla modifica: le maniglie veloci
  hanno bisogno di un mouse.
- Un pannello «Pagina web» o HTML è una vista del sistema disegnata sopra
  l'app: i suoi 10 px di margine tengono raggiungibili i lati.
- Android e iPhone non mostrano la plancia: non cambia niente.
