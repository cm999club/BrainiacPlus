# Cinematic scroll nei siti e nelle app web

Data: 2026-12-30. Stato: fatto.

## Cosa chiede l'utente

Che BrainiacPlus, quando crea siti e applicazioni web, abbia la skill
«cinematic scroll» vista in un reel: la pagina che si anima mentre si scorre.

## La fonte

«Cinematic Scroll Websites» di MotionSites, licenza MIT,
https://github.com/Motionsites-AI/cinematic-scroll, commit `31a0f83`. Letta
tutta, nessuno script eseguito. Così com'è non va bene qui:

- i suoi dieci prompt sono da 7 a 37 KB: un modello locale ne perde metà, e lo
  strumento `skill` restituisce al massimo 6000 caratteri;
- scarica librerie e caratteri da altri siti (unpkg, Google Fonts): i progetti
  creati devono funzionare senza rete;
- conta su filmati fatti con generatori esterni.

## Scelte

1. **Il metodo è adattato, il motore è nostro.** Restano le dieci mosse, una
   per riga, e le regole di scena, col credito. `scroll.js` è scritto da zero:
   nessuna dipendenza, si usa con attributi HTML (`data-move`, `data-show`,
   `data-frames`), quindi il modello scrive numeri e non codice di animazione.
2. **Il motore viaggia con la skill**: `.brainiac/skills/cinematic-scroll.js`
   accanto al `.md` (solo i `.md` sono letti come skill). L'agente lo copia
   dov'è la pagina, non lo riscrive.
3. **In ogni progetto fatto di pagine** (`AppType.site`, `web`, `fullstack`),
   scritta dal controller prima del primo commit. Una scrittura rifiutata è un
   avviso, non un errore: il progetto va bene lo stesso.
4. **Una scheda sua nella galleria**, «Sito animato» (`scroll-site`, ricetta
   `site.scroll`): si parte da un paesaggio che passa dal giorno alla notte,
   già funzionante e tutto in SVG. «Sito» resta la scelta di serie.
5. **Nella libreria delle skill, in cima**, per i progetti che ci sono già. È
   fuori dalla classifica delle 25, che è di skills.sh, e si installa senza
   rete.

## Movimento e telefoni

- «Riduci movimento»: un fermo immagine per scena, il testo c'è tutto.
- Si anima solo con `transform` e `opacity`; a pagina ferma il motore non
  ridisegna niente.
- Attributi `-phone` per gli schermi stretti; altezze in `svh`.

## Sistemi

Skill, motore e pagina sono testo dentro l'app: uguali su Linux, macOS e
Windows. Le ricette statiche usano `python3` per il server e i controlli, come
`site.static`. Su Android e iPhone la scheda arriva dall'elenco del computer;
l'iPhone ha il suo disegno (`outcome-scroll-site.webp`).

## Prove

`test/core/project_recipes/cinematic_scroll_test.dart`, il gruppo «cinematic
scroll» di `project_creation_controller_test.dart`,
`skill_library_dialog_test.dart`, `dart run tool/recipe_smoke.dart --only
site.scroll`. Da provare: un sito scritto da Qwen con questa skill.
