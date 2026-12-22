---
paths:
  - "lib/core/lophius/**"
  - "lib/features/settings/**/lophius*"
  - "lib/features/settings/widgets/ai/lophius/**"
---

# Lophius

Guarda dentro un modello safetensors: struttura, vocabolario, attivazioni,
chat. È una libreria Python che disegna in un quaderno Jupyter: l'app avvia
un JupyterLab tutto suo su `127.0.0.1:8899` e apre il quaderno. Card nel
gruppo «OFFICINA DEI MODELLI» della scheda Motore. Codice in
`lib/core/lophius/`, Dart puro (l'IO in `io/`); controller
`features/settings/providers/lophius_controller.dart`.

## Da non rompere

- È **AGPL-3.0**: mai il suo codice nell'app. Si installa a versione fissata
  (`kLophiusPackages`) nel venv `~/ai/lophius/.venv`; JupyterLab resta alla
  4.6.x finché Lophius accetta Python 3.10.
- Anche Panel, panel-material-ui e Bokeh sono fissati: Lophius 1.0.0 accetta
  versioni nuove, ma con Panel 1.12 il pannello di ciò che il modello ha
  calcolato resta vuoto (visto il 2026-12-22). Prima di alzarle, guardare
  tutte le celle in un browser: il kernel non dà errori.
- **La scheda video è sua finché è aperto**: passa da
  `GenerationHandover.run(workbench: true)`, che ferma il modello di testo e
  lo riaccende alla chiusura. Una generazione chiesta intanto si rifiuta col
  motivo, non si accoda: aspetterebbe chissà quanto.
- Lophius cerca la dimensione del lotto riempiendo la memoria: il file
  d'avvio dei kernel (`lophiusStartupScript`) gli toglie l'ultimo decimo,
  perché una scheda piena ha bloccato tutto il PC (2026-12-21).
- **Il token non si scrive da nessuna parte**: arriva al server in una riga
  JSON su stdin, mai in argomenti, ambiente, file o log. Chi ha il token
  esegue codice Python fuori dalla sandbox di `run`.
- Le chiavi dei kernel stanno in `$XDG_RUNTIME_DIR/brainiacplus-lophius` su
  Linux, perché `run` non vede `/run/user/<uid>`.
- **stdin aperto = server vivo**: chiuderlo spegne server e kernel su ogni
  sistema, anche se l'app muore. Non staccare il processo.
  Letto l'ordine, lo script sposta quel capo su un descrittore suo: su
  Windows NumPy e altre librerie si bloccano al caricamento finché un thread
  legge stdin (visto il 2026-12-22: due minuti fermo, poi l'app rinunciava).
- Un quaderno che esiste non si riscrive mai: è della persona.

## Sistemi

- Linux: la pagina si apre dentro l'app (`openLocalPage`). macOS e Windows:
  nel browser, perché lì la vista web non c'è.
- PyTorch lo sceglie `lophiusTorchFor`: ROCm solo su Linux, CUDA su Windows
  dal suo indice, Metal sul Mac, niente sui Mac Intel.

## Prove

- `test/core/lophius/`, controller e card in `test/features/settings/`;
  installazione e avvio veri in `test/macos/` e `test/windows/`. Dal vivo:
  `LOPHIUS_LIVE=1 flutter test test/live/lophius_live_check_test.dart`.
  PNG della card: `LOPHIUS_PNG=<cartella>`.

## Perché

- `docs/superpowers/specs/2026-12-22-lophius-design.md`.
