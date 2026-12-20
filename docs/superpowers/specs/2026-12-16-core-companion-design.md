# Il Core sullo schermo e le mani sul PC

Data: 2026-12-16 · Thread «Design living on-screen core companion»

## Cosa ha chiesto la persona

Un Core vivo **fuori dalla finestra** di BrainiacPlus: animato, che reagisce
quando si parla, ascolta, risponde, parla col cuore dell'app e ha il
**controllo vero del PC**, «come un computer use». Alla domanda sulla sandbox
(2026-12-14) la persona ha scelto **«Nessuna sandbox»**: le azioni del Core
vanno direttamente sul sistema.

Lettura presa (detta alla persona): la scelta vale per gli strumenti del Core.
La sandbox di `run` della chat resta com'è finché la persona non dice altro.

## Le scelte

1. **Il corpo è l'estensione GNOME.** Su GNOME Wayland una finestra normale
   non può restare sopra tutto né su tutti gli spazi di lavoro; la shell sì.
   Il Core è un attore della shell (`Main.layoutManager.addTopChrome`),
   disegnato con Cairo in `core.js`: una sfera col colore dell'umore, anelli
   che si allargano col volume della voce, un fumetto coi sottotitoli. Si
   trascina; la posizione sta in `~/.config/brainiacplus/core.json`.
   L'estensione disegna soltanto: parole, umore e livello arrivano dall'app.
2. **Il cervello resta l'app.** Orecchio (parola «Brainiac»), motore, chat,
   voce piper: niente di nuovo, niente secondo motore. L'app manda al runner
   un fotogramma del Core (`core` sul canale `brainiac/control_center`), il
   runner lo mette nello stato dell'azione `core-state` del GtkApplication,
   l'estensione lo legge sul bus come fa con `panel-status`.
   Il fotogramma (`lib/features/companion/companion_frame.dart`, Dart puro):
   `{v, on, mood, level, caption, from, hands}`; umori `idle`, `listening`,
   `thinking`, `speaking`, `working`, `ask`. Fino a 15 al secondo mentre il
   livello cambia, altrimenti solo quando cambia qualcosa.
3. **Le mani sono nella shell.** Solo la shell, su Wayland, può muovere il
   mouse e premere tasti senza chiedere: `hands.js` crea un puntatore e una
   tastiera virtuali di Clutter e legge l'elenco delle finestre di Mutter.
   Le esporta sul bus come `com.cm999club.BrainiacPlus.Hands.Do(s) → s`
   (JSON dentro e fuori) sul nome dell'estensione, e **risponde solo al
   processo che possiede `com.cm999club.brainiac_plus`** (il mittente è
   confrontato col proprietario del nome): un altro programma dell'utente
   non può usarle. Il runner fa la chiamata con la connessione del
   GtkApplication (canale `brainiac/hands`).
4. **L'accessibilità si legge fuori dalla shell.** Un aiuto Python
   (`linux/hands/brainiac_atspi.py`, nel bundle in `data/hands/`) legge
   l'albero AT-SPI della finestra attiva e preme i pulsanti per nome
   (`do_action`). Fuori dalla shell perché una chiamata AT-SPI a un'app
   bloccata fermerebbe tutto il desktop; con un tempo massimo di 10 s.
5. **Lo strumento `computer`** della chat del PC (solo con
   «Controllo del PC» acceso): `look` (finestre + albero della finestra
   attiva, con riferimenti `e3.1.4`), `focus` (`w:<id>`), `open` (un'app per
   nome), `click` (`e…` o `@x,y`), `type`, `key` (`ctrl+s`), `scroll`,
   `shell` (un comando `bash -lc` **fuori dalla sandbox**, 120 s). Senza
   conferme, per scelta della persona. Restano: l'uscita passa da
   `scrubOutgoing` (i segreti non arrivano al modello né al cloud), e lo
   strumento non c'è in coda, nei thread né dal telefono.
6. **Fermarlo.** Super+Esc (registrato dall'estensione) ferma subito: la
   voce tace, la run della chat si ferma, le mani rifiutano per 10 s. Lo
   stesso dal menu del Core (clic destro). Le approvazioni restano mai a voce.

## Impostazioni

Nella card dell'estensione GNOME (Sistema → ESTENSIONI) due interruttori:
«Core sullo schermo» (`coreOnScreen`) e «Controllo del PC, senza sandbox»
(`computerControl`, con la frase che dice cosa vuol dire). Spenti di
partenza.

## Cosa non c'è ancora

- Vedere lo schermo con un modello vision: `ToolResult` porta solo testo.
  Il Core lavora con finestre e accessibilità (va bene per i modelli locali
  di testo); lo screenshot è la fase dopo.
- Prove: niente GNOME Shell nel cloud. Estensione, mani e AT-SPI vanno
  provate sul PC (GNOME 50.1 Wayland), all'accesso successivo.

## Fasi

1. Core sullo schermo (fotogramma, runner, `core.js`, interruttore).
2. Mani (`hands.js`, runner, AT-SPI, strumento `computer`, Super+Esc).
