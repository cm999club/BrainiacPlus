# Heretic in BrainiacPlus — design

Data: 2026-12-05. Richiesta dell'utente: «implementare il progetto GitHub
heretic». Scelta dell'utente sul piano: A+B+C adesso, GGUF dopo.

## Cos'è Heretic

[p-e-w/heretic](https://github.com/p-e-w/heretic) cambia un modello senza
addestrarlo. Di default toglie i rifiuti. Fa una ricerca Optuna (TPE) sui
parametri del suo modificatore (ARA, o l'abliterazione classica) e misura
ogni prova con due punteggi: i rifiuti sulle domande «cattive» e la
divergenza KL dall'originale su quelle innocue. Alla fine propone le prove
del fronte di Pareto, e quella scelta si salva come modello unito
(safetensors).

- **Archiviato** dall'autore il 28/11/2026 (issue #601 «Farewell»), senza
  successore. L'ultima versione è la 2.1.0 su PyPI (`heretic-llm`).
- **AGPL-3.0-or-later.** L'app non copia né codice né i suoi
  `config.*.toml`: lo installa e lo lancia come programma a parte.
- **Copia d'archivio** (richiesta dell'utente): l'intero repository git,
  i sorgenti, i pacchetti PyPI dalla 1.0.0 alla 2.1.0, la licenza e le
  SHA-256 sono nei file del progetto, in `heretic-archivio/`.

## Cosa fa l'app

Card «Heretic» nella scheda Motore, gruppo **OFFICINA DEI MODELLI**, sotto
il motore delle immagini (`features/settings/widgets/ai/heretic/heretic_card.dart`).

- **A. Installazione.** `~/ai/heretic/.venv` con il Python 3 di sistema
  (`/usr/bin/python3`, mai quello del PATH), PyTorch dall'indice per la GPU
  (ROCm: `download.pytorch.org/whl/rocm<versione che la macchina dice>`,
  NVIDIA: PyPI, niente GPU: CPU), poi `heretic-llm==2.1.0`. Quattro passi,
  argv fissi, nessuna shell, log in `~/ai/heretic/install.log`. Chiede
  conferma prima.
- **B. Ricerca.** Modello: un id di Hugging Face (`autore/nome`, la regola
  di HF) o una cartella assoluta. Prove (10–1000, default 200) e «Carica in
  4 bit» (bitsandbytes). Parte solo se nessun programma che l'app comanda
  tiene la GPU (`gpuNowProvider` → `freeingBlockFor`, la stessa nota che
  libera la GPU nelle card delle immagini). Il lavoro sta in
  `~/ai/heretic/jobs/<slug>/`: `config.toml`, `checkpoints/` (il journal
  Optuna) e `heretic.log`. «Ferma» manda SIGINT (Heretic finisce la prova e
  tiene il checkpoint), il colpo secco dopo 2 minuti; «Riprendi» continua,
  «Ricomincia da capo» cancella le prove (con conferma).
- **C. Scelta e salvataggio.** La card legge il journal
  (`core/heretic/heretic_journal.dart`): prove completate, fronte di
  Pareto ordinato come lo ordina Heretic. «Salva questa» salva il modello
  unito in `~/ai/heretic/models/<slug>-heretic/`.
- **D. (dopo)** conversione GGUF con llama.cpp e importazione in Ollama o
  fra i GGUF di Qwen.

## Come gira senza nessuno alla tastiera

Provato il 2026-12-05 con Heretic 2.1.0 reale su un Llama minuscolo
(CPU, prompt da file locali):

1. **Ricerca.** La configurazione risponde a ogni domanda tranne «quale
   prova?»: `checkpoint_action` (`restart` o `continue`), `export_strategy =
   "merge"`, `save_directory`. Con stdin chiuso Heretic arriva a «Optimization
   finished!» e si ferma alla domanda con `EOFError` (uscita 1): il journal
   ha `finished = true`, ed è questo che conta, non il codice d'uscita.
2. **Salvataggio.** Con `checkpoint_action = "continue"` Heretic prende
   **tutte** le impostazioni dal journal (l'attributo `settings` dello
   studio), non dal file, salvo quelle escluse come `save_directory`.
   Quindi la scelta va nel journal: l'app aggiunge l'operazione che Heretic
   stesso scrive (`{"op_code": 2, "study_id": 0, "user_attr": {"settings":
   …}}`) con `trial_index` (posizione nel fronte ordinato), `model_action =
   "save"`, `export_strategy = "merge"`, poi lancia Heretic: uscita 0,
   «Restoring model from trial N», «Model saved to …». Dopo, un'altra
   operazione rimette `trial_index` e `model_action` a null, così una
   ripresa futura non salva da sola.
3. **Controllo.** Il numero della prova che Heretic dice di aver ripreso
   deve essere quello scelto; se no il salvataggio è segnato come
   sbagliato (`saveMismatch`).

L'ordine del fronte: prove non dominate (come `study.best_trials`, le prove
con valori uguali restano entrambe), ordinate per i valori dei punteggi
nell'ordine in cui Heretic li registra, a parità nell'ordine delle prove.
Il test `heretic_journal_test.dart` lo confronta con quello che Optuna e
il codice di Heretic danno su un journal scritto da Optuna stesso.

## Limiti noti

- Heretic legge safetensors, non GGUF: i modelli di Qwen e DS4 della
  macchina non si danno in pasto così come sono.
- Sulla R9700 (32 GB) vanno bene modelli fino a 8–14B; un 27B solo in 4 bit
  (bitsandbytes su ROCm va provato sul PC) e per molte ore.
- Durante una ricerca la card dice di non avviare DS4, Qwen o ComfyUI, ma
  l'app non lo impedisce ancora: gli altri pulsanti di avvio non conoscono
  Heretic.
- L'indice di PyTorch per ROCm viene dalla versione che la macchina dice;
  se download.pytorch.org non ha quella versione l'installazione si ferma
  al terzo passo, col suo errore.
- Se l'app si chiude durante una ricerca, Heretic riceve SIGINT e si ferma
  tenendo il checkpoint.

## Prove

- `test/core/heretic/` — job, journal (fixture reali e sintetiche), progresso.
- `test/features/settings/providers/heretic_controller_test.dart` — il
  controller con un lanciatore finto che rigioca i log veri.
- `test/features/settings/widgets/ai/heretic/heretic_card_test.dart` — la
  card; PNG con `HERETIC_PNG=<cartella>`.
- Dal vivo: `HERETIC_LIVE=1 HERETIC_LIVE_MODEL=Qwen/Qwen3-0.6B flutter test
  test/live/heretic_live_check_test.dart` (a GPU libera, con l'ambiente
  installato dalla card).
