# Chat menu dal file

_Conversazione d'esempio · modalità **Agente** · progetto Lumen Bistrò_

**Tu:** Il menù deve uscire da menu/settimana.md: se lo cambio, il sito si aggiorna.

> - `strumento` read_file menu/settimana.md
> - `strumento` write_file src/pages/menu.astro (legge il Markdown al build)
> - `strumento` run npm run build → 2 pagine
> - `artefatto` Anteprima HTML della pagina Menù, aperta nella finestra web di BrainiacPlus

**BrainiacPlus:** La pagina Menù legge il file al momento del build: cambi il Markdown, rilanci «Build» e il sito è aggiornato. Nell'artefatto vedi com'è ora.
