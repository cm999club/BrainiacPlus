# Scelta del modello di DS4 — design

Stato: costruito (2026-11-20). Ramo `feat/ds4-model-choice`, da `main`
`14739a2c` (con i loghi dei modelli già uniti).

## Perché

DS4 (DwarfStar di antirez, `~/ai/ds4`) non fa girare solo DeepSeek. Upstream
(`docs/MODELS.md`, letto il 2026-11-20 dopo `git fetch`): DeepSeek V4 Flash,
V4.1 Flash e V4 PRO; GLM 5.2, 5.3 e 5.3 Flash; Qwen3.8 Flash Next. Il modello
si sceglie con `-m FILE`; senza, `ds4flash.gguf`, il link che
`download_model.sh` aggiorna. L'app oggi tratta DS4 come DeepSeek fisso
(`LocalAiPresets.ds4Model = deepseek-v4-flash`, logo DeepSeek).

## Decisioni dell'utente (2026-11-20)

- Nel motore DS4 un menu dei modelli come quello del GGUF di Qwen, coi loghi
  ufficiali e le specifiche.
- Elenca i modelli **su disco**, che si scelgono, e il **catalogo** di DS4:
  gli altri in grigio, con dimensione, memoria, se girano su ROCm e il
  comando per scaricarli.
- `ds4ctl` e `ds4-server.sh` passano il modello: **fatto** il 2026-11-20
  (variabili `DS4_MODEL` e `DS4_DIR`; senza, come prima; copie
  `.bak-20261120`).
- La build aggiornata in un ramo a parte: **fatta** in `~/ai/ds4-next` (ramo
  `local/rdna4-nov20`, upstream `b3f5018` + patch RDNA4). Sulla R9700 non è
  ancora usabile (vedi «Fuori»), quindi DS4 resta sulla build di luglio.

## Il design

- **Catalogo** (Dart puro, `lib/core/services/ds4_model.dart`): una voce per
  target di `download_model.sh` che conta per una macchina personale, con id
  del server (`/v1/models`), nome, file GGUF, dimensione, memoria, piattaforme
  (Metal, CUDA, ROCm), autore (`ModelMaker`) e comando:

  | Voce | id del server | Disco | ROCm |
  |---|---|---|---|
  | DeepSeek V4 Flash Q2 (`ds4f-q2`) | `deepseek-v4-flash` | 81 GiB | sì |
  | DeepSeek V4.1 Flash Q2 (`ds41f-q2`) | `deepseek-v4.1-flash` | 341 GiB | solo testo, SSD streaming |
  | DeepSeek V4 PRO Q2 (`pro-q2-imatrix`) | `deepseek-v4-pro` | grande | SSD streaming |
  | GLM 5.3 Flash Q2 (`glm53-q2`) | `glm-5.3-flash` | 90 GiB | sì |
  | GLM 5.2 Q2 (`glm-antirez-q2`) | `glm-5.2` | molto grande | sì |
  | Qwen3.8 Flash Next Q2 (`qwen38-q2`) | `qwen3.8-flash-next` | 137 GiB | **no** (Metal, CUDA) |

  I numeri esatti si copiano da `docs/MODELS.md` di upstream, con la data.
- **Su disco**: i `*.gguf` in `<DS4_DIR>/gguf/`, letti dall'app (sola
  lettura). Un file riconosciuto prende la sua voce; uno sconosciuto si mostra
  col nome del file e il logo da `modelBrandOf`.
- **Scelta**: `ExtendedAppSettings.ds4Model` (il file, relativo alla cartella
  di DS4; vuoto = `ds4flash.gguf`). Ogni avvio dall'app passa `DS4_MODEL` a
  `ds4ctl start`, come `QWEN_MODEL` per `qwenctl`.
- **Cosa è caricato**: `/v1/models` di `ds4-server` dice `id` e `name` del
  modello caricato; la nota del modello e il logo del motore lo seguono (il
  logo di DS4 diventa quello del modello che fa girare: DeepSeek, Z.ai,
  Qwen).
  - Superato il 2026-11-20 (pomeriggio) nella scheda Motore: vedi
    `2026-11-20-engine-service-logos-design.md`. Il motore DS4 mostra il
    simbolo di DwarfStar; il modello caricato ha il suo logo nella riga
    «Modello» della tessera e nella riga del modello della card. I pallini
    della chat seguono ancora il modello.
- **Cambiare a server acceso**: come il menu di Qwen — ferma e riavvia,
  chiedendo prima se c'è lavoro in corso. `ds4ctl stop` aspetta che
  ds4-server esca (scrive la cache KV, poi lascia la GPU) e `start` non ne
  lancia un secondo mentre uno carica (revisione finale).
- **Cosa carica la build installata** (aggiunto dalla revisione finale):
  DS4 riconosce un GGUF dal suo `general.architecture`, e una build che non
  ne porta il nome non lo carica: quella di luglio in `~/ai/ds4` conosce
  solo DeepSeek V4, la nuova anche V4.1, i GLM e Qwen. L'app lo legge dal
  binario (`readDs4BuildArchs`): nel menu un modello che la build non carica
  si vede ma non si sceglie, il catalogo lo dice prima di un download, la
  nota nomina solo ciò che la build carica. «ROCm» resta quello che dice
  upstream.
- **Testi**: le schede di DS4 (`engine_profiles.dart`, nota del modello)
  parlano di «DwarfStar» e dei modelli che fa girare, non solo di DeepSeek
  V4 Flash.

## Fuori

- Installare DS4 e scaricare i modelli dall'app (clone, `make`, download da
  81 a 483 GiB): lavoro a sé.
- Mac (Metal) e Windows: il controllo di DS4 resta Linux; DS4 non ha una
  build Windows.
- Passare alla build nuova: sulla R9700 tiene ~10 GiB di pesi sulla GPU (la
  vecchia 2,8), con la cache degli esperti a 22 GB l'allocazione fallisce e a
  12 GB il primo messaggio non arriva in 5 minuti. Va messa a punto a GPU
  libera.
