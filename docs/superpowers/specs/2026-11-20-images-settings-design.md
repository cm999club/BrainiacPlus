# Immagini: leggerle e crearle, nelle Impostazioni e in chat — design

Data: 2026-11-20. Stato: direzione approvata; l'utente ha chiesto di
costruire insieme le fasi 1, 2 e 3, su un ramo solo (`feat/images-models`,
da `main` `6ec91d62`). Piano, 25 commit con file e test:
`docs/superpowers/plans/2026-11-20-images-settings.md`.

## Perché

Il 2026-11-20 (automode) l'utente ha chiesto di migliorare come l'app tratta
le immagini: nelle Impostazioni mostrare i modelli scaricabili adatti a
questo sistema operativo e a questo hardware e software, tenere separati il
leggere le immagini (modelli che vedono) e il crearle (ricette di ComfyUI),
e far arrivare le immagini della chat a chi le vede davvero.

Oggi nessuna immagine allegata arriva a un modello: il campo «Modello per le
immagini» è vuoto, Ollama ha solo `qwen3:32b` (che non vede), il testo delle
Impostazioni suggerisce `qwen2.5vl:7b` a mano, e l'elenco di ComfyUI mescola
modelli 3D e video e nasconde FLUX.1 dev.

## Decisioni

**Domande ancora senza risposta: restano fuori.**

- Domanda 1 (scaricare il proiettore di Qwen3.8 27B, `mmproj-F16.gguf`, e
  far caricare `--mmproj` a `~/ai/scripts/qwenctl`): nessuna riga, nessuno
  scaricamento e nessun cenno del proiettore; `qwenctl` non si tocca, e non
  si toglie a Ollama lo spazio accanto a Qwen che il proiettore prenderebbe.
- Domanda 3 (la chat crea immagini con ComfyUI): niente generazione dalla
  chat o dall'agente, niente `/prompt`, `/history`, `/view` o `/free` di
  ComfyUI.
- Domanda 2 ha avuto risposta: dal commit `b264ac1` di `~/ai` ComfyUI è
  pubblicato solo su `127.0.0.1:8188`.

**Scelte del piano dove il design taceva.**

- La riga di stato con Ollama spento: «Le legge `<lettore>` in Ollama, che
  adesso è spento.» (ambra).
- La riga delle capacità del motore di chat con un segnale ignoto: «`<modello>`:
  non dice se legge le immagini, quindi solo testo». Ignoto vale solo testo.
- I motivi di un'immagine non letta hanno un'etichetta visibile ciascuno:
  «Immagine non letta: nessun lettore», «… il lettore legge solo testo»,
  «… formato HEIC», «… oltre le 3 per messaggio», «… file illeggibile»,
  «… troppo grande». Il messaggio salva i codici dei motivi, non le parole.
- L'interruttore «Leggi con il modello di chat» compare solo quando il motore
  di chat dichiara di vedere e un lettore è scelto; spento, le immagini
  vanno al lettore in Ollama.
- Togliere un modello da Ollama si chiama «Togli `<modello>` da Ollama», con
  l'icona di accensione (una freccia in giù si leggerebbe «Scarica» in una
  pagina che ora scarica).
- Un solo `GpuBlockNote` per card, sotto l'elenco che mostra una riga «Ci sta
  a motore fermo».
- «Mostra tutti (N)» conta ogni riga della card e non ripete le tre di
  sopra; i lettori superati (`qwen2.5vl`, `minicpm-v`) compaiono solo se
  installati.
- Una GPU sotto i 4 GiB conta come nessuna: un iGPU con 2 GiB riservati non
  è una scheda video per questi modelli.
- La memoria misurata di un lettore è la dimensione totale che Ollama dà in
  `/api/ps` (`size`); `size_vram` compare nel suggerimento quando è minore,
  così un modello finito in parte sulla CPU resta visibile.
- «Riprova» rimanda anche l'immagine (oggi ↻ manda solo il testo).
- Quando un'immagine va al lettore, il controllo prima dell'invio guarda il
  lettore al posto del motore principale: il turno va solo a Ollama.
- `CLAUDE.md` si aggiorna solo all'ultimo commit, quando ogni file che nomina
  esiste.

## 0. Scelte già fatte (automode)

- **Due lavori, due card, un verbo in ogni titolo.** «Leggere le immagini»
  e «Creare immagini». Una frase nella testata del gruppo dice che sono
  modelli diversi.
- **Prima i fatti, poi le scelte.**
  - In cima una striscia con la macchina.
  - Le parole sulle capacità vengono solo da segnali veri.
  - Ogni riga mostra il peso e come ci sta.
- **Il catalogo è curato e sta nel codice**, come `ModelSuggestionsService`.
  - Ogni voce ha i requisiti, la fonte e la data del controllo.
  - Come ci sta si calcola dal vivo, su questa macchina.
  - Nessun dato dell'hardware esce dalla macchina, e non c'è nessuna ricerca
    in un registro online.
- **Scaricamenti.**
  - Niente si scarica senza un clic su un pulsante che dice il peso.
  - Uno scaricamento alla volta, per tutta l'app.
  - Ogni scaricamento mostra l'avanzamento, offre «Annulla» e alla fine si
    verifica.
  - Un errore resta sulla sua riga.
- **Motori.** L'app non avvia né ferma un motore da sola. Liberare la GPU
  resta l'azione di `GpuBlock` che c'è già, col suo dialogo «Fermare DS4?».
- **Rete.**
  - L'inferenza resta sul loopback.
  - I modelli di Ollama arrivano dal demone locale, con `/api/pull`.
  - I file arrivano solo da huggingface.co, a una revisione fissa, con
    SHA-256, come `.safetensors` o `.gguf`.
  - Niente repository gated: l'app non ha token.
- **Unità.**
  - I pesi sono GiB scritti «GB», con la virgola decimale (la regola di
    memory-units-gib).
  - Il peso decimale della fonte (ollama.com, Hugging Face) va nel
    suggerimento della riga.
- **Esclusi di proposito.**
  - I tag cloud.
  - Le varianti MLX, nvfp4 e mxfp8 su questa macchina AMD.
  - Llama 3.2 Vision: la sua licenza non dà diritti multimodali a chi vive
    nell'UE.
  - `qwen2.5vl` e `minicpm-v` sono superati: riconosciuti se installati, mai
    suggeriti.

## 1. Disposizione

Il gruppo resta dov'è: nella colonna destra sotto MODELLI nel layout largo,
richiudibile e chiuso all'inizio in quello stretto. Su Android la scheda
mostra ancora solo «Dove gira l'AI».

- **Testata del gruppo** «IMMAGINI», con la descrizione «Leggere quelle che
  alleghi e crearne di nuove: sono due modelli diversi.»
- **MachineStrip**, sotto la testata: una riga di testo che va a capo, più
  un link.
  - Testo: «Questa macchina: Ubuntu 26.04 · Radeon AI PRO R9700, 31,9 GB,
    ROCm 7.2 · libera adesso 8,9 GB (DS4 ne tiene 22,2) · RAM 121 GB · disco
    1,8 TB liberi».
  - Il link «Dettagli» apre Sistema → «Il tuo sistema» con
    `ModernSettingsScreen.showTab`.
  - Un valore che non si è potuto leggere dice «non letta», mai una stima.
  - Icone: `AppIcons.gpu`, `AppIcons.memory`, `AppIcons.disk`.
  - Senza scheda video, sotto la riga: «Nessuna scheda video: i lettori
    girano sulla CPU, lenti; per creare immagini serve una GPU.»
- **Sezione «Leggere le immagini»** al posto di «Modello per le immagini».
  È un `_AiSection` con icona `AppIcons.visibilityOn` (l'occhio di Lucide) e
  sottotitolo «Chi guarda le immagini che alleghi in chat».
- **Sezione «Creare immagini»** al posto di «Immagini». È un `_AiSection`
  con icona `AppIcons.palette` e sottotitolo «Con ComfyUI, sulla tua GPU».
  - Il nome della classe resta `ImageModelsSection`: il test del giro con
    la tastiera trova la colonna destra da lì.

## 2. «Leggere le immagini»

a) **Riga di stato «Adesso».** Una frase, da una regola sola
(`readingStatusProvider`). «Instradamento → Chi risponde → Immagini» usa la
stessa regola.

- Nessun lettore: «Adesso nessuno: un'immagine allegata arriva al modello
  solo come percorso.» (ambra)
- Lettore in Ollama: «Le legge gemma4:12b in Ollama. Con un'immagine
  allegata risponde lui, non DeepSeek V4 Flash.»
- Motore di chat (fase 3): «Le legge Qwen3.8 27B, il modello di chat:
  nessun secondo modello nella GPU.»
- Lettore salvato ma non installato: «gemma4:12b non c'è più in Ollama.», con
  «Scarica · 7,2 GB» e «Scegline un altro».
- Lettore salvato che legge solo testo: «qwen3:32b legge solo testo: le
  immagini non gli arrivano.»

b) **Riga delle capacità del motore di chat**, solo da segnali.

- Esempi: «DeepSeek V4 Flash: solo testo (lo dichiara DS4)»; «qwen3:32b:
  solo testo».
- Per Qwen in llama.cpp, finché la domanda 1 è aperta: «Qwen3.8 27B: solo
  testo, llama.cpp non ha caricato un proiettore delle immagini». La riga
  del design con il proiettore da scaricare («… se carica il proiettore
  (manca, 0,9 GB)») resta fuori.
- Le etichette «Legge immagini» / «Solo testo» sono come l'etichetta
  «immagini» di «Modelli di Ollama».

c) **Il selettore «Lettore in Ollama».**

- Un menu dei modelli installati le cui capacità in `/api/show` contengono
  `vision` (`ollamaInventoryProvider.seesImages`), più «Nessuno».
- Ogni voce si legge come «gemma4:12b · 7,2 GB · ci sta adesso».
- I modelli solo testo non sono mai offerti.
- «Scrivi un nome a mano» è un pannello secondario con il campo di prima.
  Salva con Invio o quando perde il fuoco, non più a ogni tasto.
- «Usa per… → Immagini» in «Modelli di Ollama» resta, e scrive la stessa
  impostazione.

d) **«Consigliati per questa macchina».**

- Tre righe dal catalogo, poi «Mostra tutti (N)», che elenca anche i «Non
  adatti» con il motivo di ciascuno.
- Una riga mostra:
  - il logo di `ModelMark` e il nome;
  - lo scopo («Uso generale», «Documenti e schermate»);
  - il livello («Leggero», «Equilibrato», «Massima qualità»);
  - il peso e la pillola di come ci sta;
  - un'etichetta della licenza, solo quando la licenza non è semplicemente
    libera;
  - un'azione.
- Azioni:
  - «Scarica e usa · 3,1 GB» quando nessun lettore è scelto;
  - «Scarica · 3,1 GB» altrimenti;
  - «Usa» quando il modello è installato;
  - «In uso».
- Un'icona secondaria «Copia comando» copia `ollama pull qwen3-vl:4b`.
- Sotto il pulsante: «Nell'archivio di Ollama · servono 3,1 GB, liberi
  1,8 TB».

e) **La riga del proiettore di Qwen.** Nel design viene prima di tutte
quando il preset llamacpp serve un GGUF di Qwen3.8 27B: «Proiettore di
Qwen3.8 27B · 0,9 GB — il modello di chat legge da sé, nessun secondo
modello nella GPU. Apache 2.0.», scaricato in
`~/ai/models/llamacpp/qwen3.8-27b/` con SHA-256, poi «Qwen lo carica al
prossimo avvio», con lo stato che segue `modalities.vision` di `/props`.
**Esclusa da questo lavoro**: aspetta il sì dell'utente alla domanda 1.

f) **I fatti in fondo.**

- Adesso: «Partono PNG, JPEG, WebP e GIF, fino a 3 per messaggio.»
- La fase 3 aggiunge: «Le foto oltre 4 MB si rimpiccioliscono prima di
  partire; oltre 40 milioni di pixel o 32 MB non partono.» (i limiti della
  chat, che oltre li dice «troppo grande»).
- Fino alla fase 4: «In modalità Agente e dal telefono le immagini non
  arrivano ancora a un modello.»

## 3. «Creare immagini»

a) **La prima riga**, onesta finché la generazione non c'è: «Ancora nessuna
funzione della app crea immagini: qui prepari motore e modello per quando ci
sarà.»

b) **Motore, indirizzo e stato.**

- L'interruttore Nessuno/ComfyUI, il campo dell'indirizzo e lo stato
  restano come sono.
- Lo stato guadagna i fatti di `/system_stats`: «ComfyUI 0.44 acceso · usa
  la R9700 (ROCm) · libera 9,5 GB». La scheda di ComfyUI si riconosce dalla
  VRAM totale e prende il nome della scheda del profilo: ComfyUI chiama la
  R9700 «AMD Radeon Graphics», e l'iGPU vi compare come `cuda:1` con 60,6 GiB.
- Controllo dell'esposizione: leggere `/proc/net/tcp` e `/proc/net/tcp6`,
  cercando la porta 8188 in ascolto su 0.0.0.0 o ::.
  - Se c'è: «ComfyUI risponde anche dalla rete (0.0.0.0:8188), senza
    password.», seguita dall'istruzione su `comfy.yml` che c'è già.
- Quando ComfyUI non risponde e `~/ai/compose/comfy.yml` manca: «ComfyUI non
  risponde su 127.0.0.1:8188.» L'app non lo installa mai.

c) **Le «Ricette»** prendono il posto dell'elenco piatto di file. Ogni riga
è una pipeline, con i suoi componenti chiusi sotto.

- Lo stato viene da due posti:
  - il disco: nome e peso;
  - `/object_info` di ComfyUI per `CheckpointLoaderSimple`, `UnetLoaderGGUF`,
    `UNETLoader`, `CLIPLoader`, `DualCLIPLoader`, `VAELoader` e
    `LoraLoaderModelOnly` (`unet` e `diffusion_models` sono una cartella
    sola per ComfyUI, come `text_encoders` e `clip`).
- Una riga mostra il nome, lo scopo («Da testo a immagine», «Modifica e
  riferimenti»), «Pronta» o «Mancano 2 file · 19 GB», la pillola di come ci
  sta e l'etichetta della licenza.
- Azioni: «Usa» / «Scarica i mancanti · 19 GB» (dopo un'interruzione,
  «Riprova · 19 GB»).
- Cosa dicono oggi le righe:
  - «SDXL 1.0 — pronta · 6,5 GB»
  - «FLUX.1 dev (GGUF Q6_K) — pronta · 19 GB · non commerciale»
  - «SD 1.5 — pronta · 2,0 GB»
  - «Z-Image Turbo — mancano 2 file · 19 GB (il VAE c'è già)»
  - «FLUX.2 klein 4B — 7,5 GB in più dopo Z-Image Turbo»
  - «Qwen-Image 2512 — 30 GB · solo a motore fermo»

d) **«Altri file nella cartella dei modelli».**

- Chiuso e in sola lettura.
- Raggruppato per tipo: «Video (Wan 2.2)», «3D (TRELLIS.2, Hunyuan3D,
  TripoSR)», «Encoder e VAE».
- Nessuno di questi è mai offerto come modello.

e) **«Nome a mano (avanzato)»**: il campo libero di prima.

- `imageModel` continua a funzionare:
  - Un vecchio nome di file porta alla ricetta di un checkpoint solo, così il
    salvato `sd15/v1-5-pruned-emaonly-fp16.safetensors` diventa «SD 1.5».
  - Le ricette del catalogo si salvano come `recipe:<id>`.

f) **Encoder che vedono.** Sotto le ricette il cui encoder è un modello che
vede (Qwen-Image, Krea 2), una riga: «Il suo encoder è un modello che vede
(Qwen-VL): in ComfyUI può scrivere un prompt da una foto. Per la chat usa il
lettore qui sopra.»

## 4. Modello dei dati (Dart puro, nuova cartella `lib/core/model_catalog/`)

- **`ModelCatalogEntry`**:
  - id; titolo; autore (per `ModelMark`).
  - lavoro: `readImages` | `makeImages` | `both`.
  - motore: `ollama` | `llamacppProjector` | `comfyui`.
  - livello; scopo; `ollamaTag` (facoltativo).
  - file: una `List<ModelFile>` con:
    - cartella e percorso;
    - url = `https://huggingface.co/<repo>/resolve/<revisione di 40 hex>/<percorso>`;
    - byte e sha256;
    - `sharedKey`, per i file che più ricette usano, come `qwen_3_4b` e
      `ae`.
  - `downloadBytes`; `weightsBytes`.
  - `peakVramBytes`, come stima:
    - lettori: pesi + proiettore + KV a 8K + 0,5 GiB;
    - ricette: il gruppo residente più grosso, con l'encoder del testo
      scaricato dalla GPU, + 1,5 GiB a 1024².
  - `cpuViable`.
  - acceleratori: rocm, cuda, metal, vulkan, cpu.
  - regole sulle varianti:
    - mlx, nvfp4 e mxfp8 nascosti su AMD;
    - nvfp4 solo con CUDA e compute capability ≥ 10.
  - `minOllama` (facoltativo; 0.12.7 per qwen3-vl).
  - `minComfy` e `comfyNodes` (`UnetLoaderGGUF` per i GGUF).
  - licenza: nome; uso (libera | con condizioni | non commerciale);
    `euExcluded`; `gated`.
  - `sameWeightsAs`: `qwen3.8:27b` ↔ il Qwen di llama.cpp, così non si
    tengono due copie.
  - fonte; `checkedOn` ('2026-11-20').
- **`MachineProfile`**: fatti statici, letti una volta per processo.
  - Sistema operativo (`PRETTY_NAME`, oppure `NAME` + `VERSION_ID`) e
    architettura.
  - La GPU discreta: produttore, nome, target gfx e VRAM totale. Si usa la
    scheda con `mem_info_vram_total` più grande. Mai la GTT, mai l'iGPU.
  - Acceleratore e versione: `/opt/rocm/.info/version`; `driver_version` e
    `compute_cap` di `nvidia-smi`.
  - RAM totale.
  - Disco libero per filesystem di destinazione: `df -B1 --output=avail` su
    `~/ai/models/comfyui` e sull'archivio di Ollama, con ripiego su `/`.
  - `/api/version` di Ollama.
  - `/system_stats` di ComfyUI: versione, build di torch (`+rocm` o `+cu`),
    dispositivi.
- **`GpuNow`**: fatti dal vivo, riletti ogni 3 s mentre la scheda è
  visibile.
  - VRAM usata e totale da sysfs (`nvidia-smi` su NVIDIA).
  - Chi la tiene, da `enginesLiveProvider` più `gpuProcessesProvider`
    (ComfyUI compreso).
  - La quota di DS4 è la VRAM più alta vista da quando DS4 è partito, perché
    la sua cache degli esperti cresce.
- **`HardwareInfo`** smette di perdere `GpuInfo.vendor` e `gfxVersion` in
  `SystemMetricsService._getHardwareInfo`.
- **Impostazioni.**
  - Restano `ollamaVisionModel`, `imageBackend`, `imageEndpoint` e
    `imageModel`.
  - La fase 3 aggiunge `visionUseChatEngine` (bool, vero di base).
  - La memoria misurata di ogni lettore (`size` di `/api/ps` dopo il primo
    uso, con `size_vram`) va nella chiave delle preferenze
    `image_reader_vram_v1`. Prende il posto della stima, mostrata come
    «misurato su questa R9700».

## 5. La regola di adattamento: la funzione pura `fitOf(entry, profile, now)`

- **Nascosti** (elencati in «Non adatti» con il motivo):
  - nessun acceleratore in comune: «Solo per Mac (MLX)», «Solo per schede
    NVIDIA recenti»;
  - un tag cloud: mai elencato;
  - `euExcluded`: «La licenza non vale per chi vive nell'UE»;
  - `gated`: «Serve un account Hugging Face: la app non ne usa»;
  - `sameWeightsAs` con un motore di chat che non è Ollama: «È lo stesso
    Qwen di llama.cpp: due copie degli stessi pesi non servono»;
  - Android: il catalogo non si mostra («Su Android i modelli non girano in
    locale»).
- **Controlli del software:**
  - Ollama mancante o spento: la riga è disattivata, con il motivo e un
    rimando a «Installazione di Ollama».
  - Versione sotto `minOllama`: «Serve Ollama 0.12.7 o più nuovo (hai
    0.11.4)», con «Aggiorna Ollama».
  - ComfyUI spento: gli scaricamenti si possono fare, «Usa» è disattivato
    («ComfyUI è spento»).
  - Nodo mancante: «Serve il nodo ComfyUI-GGUF».
  - Torch senza `+rocm` su AMD: «ComfyUI non usa la GPU AMD».
- **Come ci sta, a riposo**, con V = la VRAM della GPU discreta:
  - fabbisogno ≤ 0,90·V: ci sta nella GPU;
  - fabbisogno ≤ 0,90·V + 0,5·RAM: «Lento: in parte sulla CPU»;
  - altrimenti: «Troppo grande».
  - Senza GPU (o con una sotto i 4 GiB): i lettori con pesi ≤ 0,7·RAM hanno
    «Gira sulla CPU, lento»; le ricette hanno «Serve una scheda video».
- **Come ci sta adesso**: libera = totale − usata − margine. Il margine è
  1 GiB, o 2 GiB mentre DS4 tiene la GPU, più quanto DS4 può ancora crescere
  fino al suo massimo visto.
  - fabbisogno ≤ libera: «Ci sta adesso», o «… accanto a DS4» quando
    qualcuno tiene la GPU. Un modello che Ollama tiene già conta i suoi
    byte come spazio, e non è mai «accanto a» se stesso.
  - Altrimenti, un lettore di Ollama con `cpuViable`: «Adesso lento: in parte
    sulla CPU».
  - Altrimenti: «Ci sta a motore fermo», più un `GpuBlockNote` («Ferma DS4»,
    «Ferma Qwen», «Togli X da Ollama»; nessun pulsante quando la tiene
    ComfyUI o un altro programma).
- **Disco**: `missingBytes` + 2 GiB devono stare nello spazio libero del
  filesystem di destinazione. Se no, il pulsante è disattivato: «Non c'è
  spazio: servono 19 GB, sul disco ne restano 12.» Lo spazio libero si
  arrotonda per difetto; quando i byte da soli ci starebbero, il margine si
  nomina: «Non c'è spazio: servono 3,1 GB più 2 di margine, sul disco ne
  restano 4,5.»
- **Ordine dei 3 consigli per card:**
  - «Ci sta adesso» > «Adesso lento» > «a motore fermo» > «Lento» > «Gira
    sulla CPU»;
  - al massimo una voce per famiglia, prima quelle installate;
  - quando la GPU è tenuta, vince il livello più leggero; quando è libera,
    vince il modello più grande che ci sta.
  - Il design metteva prima il proiettore del motore di chat: escluso con la
    domanda 1.
- **Parole**: solo come ci sta, mai «Ideale» o «il migliore». I colori
  vengono da `ratingBadgeColors`, così il testo resta almeno a 4,5:1.

## 6. Scaricamenti

**Ollama** (al posto di `ollama pull` lanciato con `Process` in
`OllamaJobs`: niente shell, avanzamento vero, sempre un lavoro alla volta):

- `POST 127.0.0.1:11434/api/pull {model, stream: true}` con `HttpClient`,
  solo verso un indirizzo di loopback.
- Leggere le righe NDJSON `{status, digest, total, completed}`, sommate per
  digest, e mostrare «2,1 di 5,8 GB · 36 % · circa 1 min».
- «Annulla» chiude la connessione. Che Ollama riprenda dai blob parziali non
  è documentato: i testi di Ollama non promettono mai di riprendere.
- Alla fine, rileggere `/api/tags` e `/api/show`.
  - Senza la capacità `vision`: «Scaricato, ma Ollama lo dichiara solo
    testo: non lo uso per le immagini».
  - «Scarica e usa» scrive `ollamaVisionModel` solo se Ollama dichiara
    `vision` e se nel frattempo nessun lettore è stato scelto.
- Funziona qualunque sia il motore di chat.

**File** (le ricette):

- `GET` con `HttpClient` dell'url `resolve` alla revisione fissa.
- I rimandi si seguono a mano: al massimo 5, solo https sulla porta 443,
  senza credenziali nell'indirizzo, verso huggingface.co o un nome che
  finisce in `.hf.co` (non `*.huggingface.co`, non `hf.co`).
- `Accept-Encoding: identity` e nessuna decompressione: lo SHA-256 e gli
  scostamenti di `Range` contano i byte veri.
- Si scrive in `~/.brainiac/downloads/<sha256>.part`, la cartella della
  app, riprendendo con `Range`; il totale deve essere quello del catalogo
  prima di scrivere un byte, e la scrittura si ferma appena lo supera. Non
  nella cartella dei modelli: il contenitore di ComfyUI la monta e ci
  esegue codice (i nodi aggiunti) con lo stesso utente, e un link messo lì
  mentre la richiesta è in corso farebbe scrivere i byte in un file
  qualunque dell'utente (verificato in revisione, 2026-11-20).
- Lo SHA-256 si calcola mentre si scrive. Se non torna, il file si cancella
  e lo scaricamento fallisce.
- Alla fine si ricontrolla la strada e si rinomina nella cartella dei
  modelli: una rinomina sostituisce un nome e non scrive mai attraverso un
  link. Le due cartelle devono stare sullo stesso disco; se no la rinomina
  fallisce e lo dice, e il file verificato resta in `~/.brainiac/downloads`.
- La destinazione è `radice/cartella/percorso`, normalizzata:
  - deve restare sotto la radice, che deve già esistere (l'app non crea mai
    `~/ai/models/comfyui`);
  - nessun link simbolico per la strada (`lstat` di ogni componente sotto
    la home);
  - l'estensione dev'essere `.safetensors` o `.gguf`.
- Un file con lo stesso nome e un altro hash non si sovrascrive mai:
  «Esiste già un flux2-vae.safetensors diverso».
- I file comuni a più ricette si scaricano una volta.

**Comune a tutti e due:**

- Un lavoro alla volta per tutta l'app, tenuto in un Notifier
  `ModelDownloads` che non è autoDispose, così sopravvive al cambio di
  scheda; un'installazione di Ollama e uno scaricamento si rifiutano a
  vicenda, e lo dicono.
- Un controllo del disco prima di cominciare.
- Nessuno scaricamento quando si sceglie o si scrive.
- Dopo uno scaricamento non si carica niente nella GPU.
- User-Agent generico (`BrainiacPlus`), niente cookie, niente token, niente
  dati della macchina; gli url firmati delle CDN non si mostrano e non si
  registrano.

## 7. Testi per vuoti ed errori

- Ollama spento: «Ollama è spento: non so quali modelli ha. Lo accendi da
  Installazione di Ollama.»
- Nessun lettore installato: «Nessun modello di Ollama legge le immagini.
  Qui sotto quelli adatti a questa macchina.»
- GPU occupata: «Ci sta, ma non adesso: DS4 tiene 22,2 GB della GPU.»
- Disco pieno: «Non c'è spazio: servono 19 GB, sul disco ne restano 12.»
- Scaricamento fallito: «Scaricamento interrotto: <motivo>. Riprova riparte
  da dove si era fermato.» (solo per i file di Hugging Face) o «Il file non
  corrisponde (SHA-256 diverso): l'ho cancellato.»
- ComfyUI spento: il testo e il comando che ci sono già.
- Nessuna GPU: «Nessuna scheda video: i lettori girano sulla CPU, lenti; per
  creare immagini serve una GPU.»
- Data del catalogo, in fondo a «Mostra tutti»: «Elenco controllato il 20
  novembre 2026».
- Uno strumento manuale, `tool/model_catalog_check.dart`, rilegge pesi e hash
  da Hugging Face e dal registro di Ollama e stampa le differenze. Usa la
  rete e non gira mai nei gate.

## 8. Fasi

Regole per ogni fase:

- una responsabilità per commit;
- tre gate verdi;
- una revisione con le PNG;
- niente push senza l'ok dell'utente.

Fase 1 — leggere, nelle Impostazioni:

- il nucleo `model_catalog` e i suoi test;
- la sonda della macchina, e `HardwareInfo` che tiene produttore e gfx;
- `/api/pull` con avanzamento e annullamento;
- `GpuBlockNote` estratto da `_blockNote` di `engine_picker`;
- la striscia della macchina;
- «Leggere le immagini»: stato, il selettore dei soli modelli che vedono,
  consigli, scaricamenti;
- titoli e testi del gruppo;
- via il testo fisso su `qwen2.5vl`.

Fase 2 — creare, nelle Impostazioni:

- le ricette, con lo stato dal disco e da `object_info`;
- il raggruppamento di «Altri file»;
- lo scaricatore di file da Hugging Face;
- la prima riga onesta.

Fase 3 — chat:

- Le immagini vanno al motore di chat quando dichiara di vederle. I segnali
  sono le capacità di Ollama, `modalities.vision` di `/props` di llama.cpp e
  `architecture.input_modalities` di `/v1/models`; ignoto vale solo testo.
- Altrimenti vanno al lettore. Senza lettore, la chat mostra un'etichetta
  visibile «Immagine non letta: nessun lettore» oltre alla nota al modello.
- Il controllo prima dell'invio copre anche il lettore, non solo il motore
  principale, con il suo errore: «Il lettore gemma4:12b non risponde».
- Le foto oltre 4 MB si rimpiccioliscono con `LogoRaster.decode` invece di
  essere saltate: PNG, lato lungo 1536, poi 1024.
- HEIC e TIFF sono segnati sull'etichetta come non leggibili.
- I turni del lettore chiedono `keep_alive` 2m quando il motore di chat non
  è Ollama.
- Fuori finché la domanda 1 è aperta: lo spazio di Ollama accanto a Qwen
  che si riduce del proiettore, e la riga del proiettore.

Fase 4 — design a parte:

- uno strumento `look`, così la modalità Agente e la coda in background
  leggono le immagini attraverso il lettore;
- gli allegati dal telefono;
- la generazione dalla chat con `/prompt`, `/history`, `/view` e `/free` di
  ComfyUI, passando da `InferenceGate`, solo dopo la domanda 3.

Test:

- **`fitOf`**, a tabella, con questi casi:
  - R9700 con DS4 a 22,2 e a 29,8 GiB;
  - R9700 con Qwen a 24,2 GiB;
  - una scheda NVIDIA da 8 GB;
  - nessuna GPU;
  - macOS: solo MLX;
  - Android: vuoto.
- **Controlli del catalogo**:
  - una fonte https e `checkedOn` su ogni voce;
  - una licenza;
  - una revisione di 40 hex e uno SHA-256 di 64 hex;
  - byte > 0;
  - solo safetensors o gguf;
  - nessuno scaricamento gated.
- **Il lettore NDJSON di pull.**
- **Lo scaricatore**, con un `HttpClient` finto:
  - un rimando verso un host estraneo è rifiutato;
  - un hash diverso fallisce;
  - la ripresa con `Range` funziona;
  - un percorso che risale è rifiutato;
  - un link simbolico è rifiutato.
- **Test dei widget**:
  - righe di stato;
  - il selettore dei soli modelli che vedono;
  - le etichette dei pulsanti con i pesi;
  - GiB con la virgola.
- **Guardie e controlli che ci sono già**:
  - la guardia di `settings_paths` e quella della famiglia di icone;
  - il contrasto nel tema chiaro;
  - il giro con la tastiera: i nuovi elementi stanno nella colonna destra, e
    il giro finisce ancora su «Parametri del modello»;
  - finti in `settingsScreenOverrides` per ogni provider nuovo.
- **Casi PNG**:
  - nessun lettore;
  - lettore in uso;
  - scaricamento in corso;
  - ComfyUI spento;
  - DS4 che tiene la GPU.

## 9. Fuori dallo scopo

- Generare dalla chat o dall'agente (domanda 3).
- Leggere le immagini in modalità Agente, nella coda in background e dal
  telefono (fase 4).
- Cambiare `~/ai/scripts/qwenctl` o `~/ai/compose/comfy.yml` (domande 1 e
  2), e qualunque altro file fuori dal repository.
- Il proiettore di Qwen3.8 27B (domanda 1).
- Migrare o cancellare il vecchio archivio Docker di Ollama.
- Aggiornare Ollama (resta il pulsante che c'è già).
- La ricerca di modelli online.
- I modelli cloud.
- Le pipeline video e 3D.
- I modelli unificati (BAGEL, OmniGen2, Janus-Pro) come strada.
- I modelli locali su macOS e Android.

## La macchina (2026-11-20)

- **Sistema**: Ubuntu 26.04.1 LTS, kernel 7.0.0-43, x86_64.
- **CPU**: AMD Ryzen 9 9950X3D, 16 core / 32 thread, AVX-512 con BF16/VNNI.
- **RAM**: 121 GiB (91 GiB disponibili alle 17:25). Lo swap è di 8 GiB e
  quasi pieno.
- **GPU**: AMD Radeon AI PRO R9700 (Navi 48, gfx1201, RDNA4) con
  34 208 743 424 B = 31,9 GiB di VRAM. L'iGPU del Ryzen (gfx1036, 2 GiB) è
  ignorata da Ollama, ma il PyTorch di ComfyUI la elenca come `cuda:1` con
  60,6 GiB di memoria condivisa.
- **Driver e strumenti**: ROCm 7.2.2 in `/opt/rocm`, installato accanto alle
  librerie ROCm 7.1 di Ubuntu. Ci sono `rocm-smi` e `rocminfo`; mancano
  `amd-smi`, `vulkaninfo` e `nvidia-smi`. Nessuna strada CUDA.
- **Disco**: un filesystem solo tiene `/`, `~/ai/models` e l'archivio di
  Ollama, con 1870 GiB liberi.
- **Uso della GPU alle 17:25**:
  - `ds4-server` tiene 22,2 GiB e 8,9 GiB sono liberi (sysfs). Un'altra
    sessione prova `ds4-next` con una cache degli esperti di 10 GB.
  - Prima, lo stesso giorno, DS4 con una cache di 16 GB teneva 29,8 GiB,
    lasciandone liberi 1,5.
  - Prima ancora, Qwen abliterated teneva 25,6 GiB, lasciandone liberi
    circa 5,2.
  - Lo spazio accanto al motore di chat va quindi da circa 1,5 a 9 GiB, e va
    letto dal vivo.
- **Motori**:
  - **DS4** su 127.0.0.1:8000 serve `deepseek-v4-flash` e
    `deepseek-v4-pro`. Il suo `/v1/models` dichiara `input_modalities`
    `[text]`.
  - **Qwen3.8-27B** gira con llama.cpp b11081 (ROCm) su :8081 ed è spento in
    questo momento. Il modello è multimodale di nascita (Hugging Face lo dà
    come image-text-to-text, Apache-2.0); non c'è un mmproj sul disco, e
    `qwenctl` non passa `--mmproj`. Il UD-Q4_K_XL locale
    (17 559 178 144 B) è un caricamento precedente a quello di oggi
    (17 659 407 264 B).
  - **Ollama** 0.40.15 gira come servizio systemd nativo sul loopback, con
    `HSA_OVERRIDE_GFX_VERSION=12.0.0`. L'ultima versione è la 0.40.16. È
    installato solo `qwen3:32b` (completion, tools, thinking; niente vision),
    e niente è caricato.
  - **ComfyUI** 0.44.0 gira in Docker (PyTorch 2.10.0+rocm7.2.2) da 3
    giorni. Nodi personalizzati: ComfyUI-GGUF e ComfyUI-Manager. Il suo nodo
    Generate Text (`TextGenerateV2`) accetta immagini, ma non c'è un encoder
    che vede. Al momento della ricerca ascoltava su 0.0.0.0:8188 e
    [::]:8188, senza autenticazione e con UFW spento; dal commit `b264ac1`
    di `~/ai` è pubblicato solo su 127.0.0.1:8188.
- **Modelli sul disco**:
  - **ComfyUI** (100 GiB): SD 1.5 (2,0 GiB), SDXL base (6,5 GiB), FLUX.1-dev
    Q6_K GGUF con `t5xxl_fp16`, `clip_l` e `ae` (18,8 GiB), Wan 2.2 video, e
    modelli 3D (TRELLIS.2, Hunyuan3D 2.1, TripoSR). `ae.safetensors` ha lo
    stesso SHA-256 del VAE di Z-Image Turbo.
  - **llama.cpp**: i GGUF di Qwen3.8-27B normale e abliterated.
  - **Vecchio archivio Docker di Ollama**: `~/ai/models/ollama`, 228 GiB,
    container uscito 5 mesi fa. Tiene `gemma3:27b` (che vede) e altri 8
    modelli, che il servizio nativo non vede.
- **Stato dell'app**: `imageBackend=comfyui`,
  `imageModel=sd15/v1-5-pruned-emaonly-fp16.safetensors`,
  `ollamaVisionModel` vuoto. Oggi nessuna immagine allegata arriva a un
  modello, e niente nell'app legge le impostazioni della generazione.

## Catalogo curato (controllato il 2026-11-20)

I numeri esatti (revisioni di 40 hex, SHA-256, byte, e le somme dei layer
del registro di Ollama) stanno in `lib/core/model_catalog/image_catalog.dart`,
letti con `dart run tool/model_catalog_check.dart`. Qui sotto le voci come le
ha scelte la ricerca, con le fonti.

**Lettori (Ollama)**

- **qwen3-vl:4b** — Ollama ≥ 0.12.7. 3,3 GB su ollama.com = 3,1 GiB. VRAM
  ~4,5 GiB a 8K di contesto (pesi 3,1 + KV ~1,1 + calcolo); ~8 GiB se Ollama
  sceglie 32K (stima). Apache-2.0. Leggero, uso generale più testo nelle
  immagini; il lettore di base quando il motore di chat legge solo testo. Ci
  sta accanto a DS4 quando sono liberi circa 6,5 GiB o più; altrimenti gira
  in parte sulla CPU. Fonti: https://ollama.com/library/qwen3-vl ;
  https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct
- **qwen3-vl:8b** — Ollama ≥ 0.12.7. 6,2 GB = 5,8 GiB. VRAM ~7,5 GiB a 8K;
  ~11 GiB a 32K (stima). Apache-2.0. Equilibrato. Di solito solo a motore di
  chat fermo accanto a DS4 o Qwen; lo spazio di Ollama accanto a Qwen
  normale è 6 GiB. Fonte: https://ollama.com/library/qwen3-vl
- **gemma4:12b** — 7,7-8,0 GB = 7,2-7,5 GiB. VRAM ~9-10 GiB (stima).
  Apache-2.0. Lettore equilibrato alternativo, 256K di contesto. I tag MLX,
  nvfp4, mxfp8 e `gemma4:cloud` sono nascosti su questa macchina. Fonti:
  https://ollama.com/library/gemma4 ;
  https://huggingface.co/google/gemma-4-26B-A4B-it (licenza della famiglia)
- **gemma4:26b** — 16-19 GB = 15-17,7 GiB. VRAM ~18-21 GiB (stima).
  Apache-2.0. La massima qualità in Ollama (MoE). Solo a motore di chat
  fermo, o quando Ollama è il motore di chat. Fonte:
  https://ollama.com/library/gemma4
- **glm-ocr:q8_0** — 1,8 GB = 1,7 GiB (bf16/latest: 2,7 GB = 2,5 GiB). VRAM
  ~2-3 GiB (stima). MIT. Uno specialista da 0,9B per documenti, schermate e
  testo nelle immagini; ci sta accanto a tutto. Si usa il tag esplicito
  `q8_0`, perché `latest` è bf16. Non pensato per le foto. Fonti:
  https://ollama.com/library/glm-ocr ; https://huggingface.co/zai-org/GLM-OCR
- **qwen3.8:27b** — 18 GB = 16,8 GiB. VRAM ~20-24 GiB con il contesto
  (stima). Apache-2.0. Lo stesso modello del Qwen di llama.cpp
  (`sameWeightsAs`): offerto solo quando Ollama è il motore di chat, mai due
  copie. I tag -mlx, -nvfp4 e -mxfp8 sono nascosti. Fonte:
  https://ollama.com/library/qwen3.8
- **llama3.2-vision:11b** — 7,8 GB = 7,3 GiB. VRAM ~9 GiB (stima). Llama 3.2
  Community License (nessun diritto multimodale per chi vive nell'UE).
  Escluso per questo utente (Italia): riconosciuto se già installato, mai
  suggerito. Fonti: https://ollama.com/library/llama3.2-vision ;
  https://www.llama.com/faq/
- **qwen2.5vl:7b**, **minicpm-v:8b** — superati: riconosciuti se installati,
  mai suggeriti. Fonti: https://ollama.com/library/qwen2.5vl ;
  https://ollama.com/library/minicpm-v

**Ricette (ComfyUI)**

- **SD 1.5** — `CheckpointLoaderSimple`. Installato: 2 132 696 762 B =
  2,0 GiB. VRAM ~3-4 GiB (stima). CreativeML OpenRAIL-M. Pronta; è
  l'`imageModel` salvato oggi. Fonte:
  https://huggingface.co/Comfy-Org/stable-diffusion-v1-5-archive
- **SDXL 1.0** — `CheckpointLoaderSimple`. Installato: 6 938 078 334 B =
  6,5 GiB. VRAM ~8-9 GiB a 1024×1024 (stima); AMD ha misurato circa 5,2 s
  per immagine 1024×1024 a 20 passi su una R9700. CreativeML Open RAIL++-M.
  Pronta; ci sta accanto a DS4 solo con circa 11 GiB o più liberi. Fonti:
  https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0 ;
  https://rocm.blogs.amd.com/artificial-intelligence/comfyui-radeon-9000/README.html
- **FLUX.1 dev (GGUF Q6_K)** — `UnetLoaderGGUF` (ComfyUI-GGUF, presente) +
  `DualCLIPLoader` + `VAELoader`. Installato: 9,18 + 9,12 + 0,23 + 0,31 =
  18,8 GiB. VRAM ~12-13 GiB con T5 fuori dalla GPU, ~20 GiB con tutto
  residente (stima). FLUX.1 [dev] Non-Commercial License. Pronta, ma assente
  dall'elenco di oggi perché solo `UnetLoaderGGUF` la elenca. Accanto a DS4
  gira solo a motore di chat fermo. Fonti:
  https://huggingface.co/city96/FLUX.1-dev-gguf ;
  https://huggingface.co/comfyanonymous/flux_text_encoders ;
  https://huggingface.co/black-forest-labs/FLUX.1-schnell (ae)
- **Z-Image Turbo** — ComfyUI 0.44 (`UNETLoader` + `CLIPLoader` `qwen_3_4b` +
  `VAELoader` `ae`). Da scaricare: 20 354 848 448 B = 19,0 GiB
  (`z_image_turbo_bf16` 12 309 866 400 + `qwen_3_4b` 8 044 982 048);
  `ae.safetensors` è già sul disco con lo stesso SHA-256 (afc8e282…). VRAM
  ~13-14 GiB con l'encoder fuori dalla GPU (Tongyi: ci sta in schede da 16
  GB). Apache-2.0. Il prossimo scaricamento consigliato (8 passi). La
  variante int8 (6 201 001 296 + encoder fp8_mixed 5 631 994 051 = 11,0 GiB)
  è segnata «da provare su ROCm»; il file nvfp4 è nascosto su AMD. Fonti:
  https://huggingface.co/Comfy-Org/z_image_turbo ;
  https://huggingface.co/Tongyi-MAI/Z-Image-Turbo
- **FLUX.2 klein 4B** — ComfyUI (da testo a immagine, modifica, più
  riferimenti). 7 751 105 712 + `flux2-vae` 336 211 292 = 7,5 GiB in più
  quando `qwen_3_4b` c'è già (altrimenti +7,5 GiB per l'encoder). VRAM
  ~8,4 GB secondo la documentazione di ComfyUI; ~9-10 GiB (stima).
  Apache-2.0. Condivide `qwen_3_4b` con Z-Image (stesso SHA-256, 6c671498…).
  Esistono due `flux2-vae.safetensors` diversi (Comfy-Org/flux2-klein e
  flux2-dev): si controlla l'hash. Fonti:
  https://huggingface.co/Comfy-Org/flux2-klein ;
  https://huggingface.co/black-forest-labs/FLUX.2-klein-4B
- **Qwen-Image 2512** — ComfyUI. Dal modello di ComfyUI: 31 782 757 990 B =
  29,6 GiB (DiT fp8, `qwen_2.5_vl_7b_fp8_scaled`, VAE, LoRA Lightning). VRAM
  ~20-24 GiB (stima); su RDNA4 l'fp8 passa dalla dequantizzazione.
  Apache-2.0. Il migliore per il testo dentro le immagini. Solo a motore di
  chat fermo. Il suo encoder, Qwen2.5-VL-7B, legge le immagini solo dentro
  ComfyUI. Fonti: https://huggingface.co/Comfy-Org/Qwen-Image_ComfyUI ;
  https://huggingface.co/Qwen/Qwen-Image-2512
- **FLUX 3 Image Klein** — ComfyUI ≥ 0.41. Dal modello di ComfyUI ~21,5 GB =
  20 GiB (DiT int8 + Qwen3-VL-4B int8 + prompt upsampler Qwen3.5-9B w4a8).
  VRAM ignota su ROCm. FLUX Kommunity License; repository gated. In «Non
  adatti», perché il repository gated chiede un account Hugging Face che
  l'app non usa. I kernel int8_convrot e w4a8 non sono provati su HIP;
  nvfp4 è nascosto. Fonte:
  https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy

**Fuori dal catalogo**

- **Proiettore di Qwen3.8 27B** (`mmproj-F16.gguf`, 927 607 488 B = 0,9 GiB,
  Apache-2.0): la prima scelta della ricerca, perché il modello di chat
  leggerebbe da sé senza un secondo modello nella GPU. Aspetta la domanda 1.
  Fonti: https://huggingface.co/unsloth/Qwen3.8-27B-GGUF ;
  https://huggingface.co/Qwen/Qwen3.8-27B
- **`qwen3vl_4b_fp8_scaled` di ComfyUI (Generate Text)**: legge le immagini
  dentro ComfyUI per scrivere un prompt da una foto; non è il lettore della
  chat (fase 4 al più presto). Fonte: https://huggingface.co/Comfy-Org/Qwen3-VL
- **BAGEL-7B-MoT** e **OmniGen2**: modelli unificati, solo come riferimento;
  i modelli unificati leggono peggio dei loro VLM di base (UniG2U-Bench).
  Fonti: https://huggingface.co/ByteDance-Seed/BAGEL-7B-MoT ;
  https://huggingface.co/OmniGen2/OmniGen2 ; https://arxiv.org/abs/2603.03241

## Rischi

- **La GPU è contesa**: la scheda tiene un modello grande per volta. Oggi
  DS4 ne teneva fra 22,2 e 29,8 GiB, secondo la cache degli esperti che
  un'altra sessione sta provando, quindi «ci sta adesso» è solo una
  fotografia. Un lettore accanto a DS4 può finire sulla CPU o stringere la
  cache SSD-streaming di DS4, e senza `--ssd-streaming` DS4 blocca il PC.
  Rimedio: controllo dal vivo con 2 GiB di margine e il massimo visto di
  DS4, lettori tolti dopo l'uso, niente caricato da solo.
- **Il contesto di Ollama**: Ollama dimensiona il contesto di base dalla
  VRAM (32K per `qwen3:32b` nel suo registro), quindi la cache KV di un
  lettore può raddoppiarne l'ingombro: `qwen3-vl:4b` vuole ~4,5 GiB a 8K ma
  ~8 GiB a 32K. L'API `/v1` non imposta `num_ctx`. Le stime si scrivono
  «stima» e lasciano il posto alla misura di `/api/ps`.
- **Qwen con mmproj non è provato qui** (fuori finché la domanda 1 è
  aperta): llama.cpp b11081 ROCm con `--spec-type draft-mtp` (la issue
  #22867 andava in loop fino all'OOM a maggio); la VRAM a `-c 65536`
  (+1,5-2,5 GiB stimati); il GGUF locale più vecchio del caricamento di oggi;
  il finetune abliterated che potrebbe non combaciare.
- **L'override di Ollama**: la unit di systemd forza
  `HSA_OVERRIDE_GFX_VERSION=12.0.0` su una scheda gfx1201. Che i modelli che
  vedono girino davvero sulla GPU non è provato. Mostrare la `size_vram`
  misurata accanto al peso, così un ripiego sulla CPU non passa in silenzio.
- **Cambia chi risponde** (fase 3): l'instradamento per capacità cambia chi
  risponde ai turni con un'immagine (Qwen stesso invece del lettore). Oggi,
  con DS4, il lettore piccolo risponde all'intero turno al posto di DS4. La
  riga di stato deve dirlo finché non c'è un ponte «descrivi, poi
  rispondi».
- **Scaricamenti**: i nomi delle CDN di Hugging Face cambiano, quindi
  l'elenco dei rimandi permessi può rompersi (lo strumento di controllo
  registra il primo rimando di ogni file). I repository gated (FLUX 3 Klein,
  FLUX.1-dev) chiedono token che l'app non ha. File con lo stesso nome
  possono essere diversi: ci sono due `flux2-vae.safetensors` con hash
  diversi. Annullare e riprendere `/api/pull` non è documentato
  (https://docs.ollama.com/api/pull). Rimedio: revisioni fisse, controlli di
  SHA-256 e peso, e uno strumento manuale di controllo del catalogo.
- **Il catalogo invecchia** in poche settimane: Ollama e Hugging Face
  cambiano ogni mese. Pesi e licenze sono controllati il 2026-11-20.
  Mostrare la data, e non dichiarare mai la qualità.
- **Licenze**: il FLUX.1-dev installato è non commerciale; FLUX Kommunity e
  Krea 2 hanno condizioni; Llama 3.2 Vision non dà diritti multimodali a chi
  vive nell'UE. Le etichette devono essere giuste, e l'app non giudica come
  l'utente usa un modello.
- **Sicurezza**: al momento della ricerca ComfyUI ascoltava su 0.0.0.0:8188
  e [::]:8188 senza autenticazione, con UFW spento: chiunque nella LAN o
  nella tailnet poteva lanciare workflow e, con ComfyUI-Manager, installare
  nodi, cioè eseguire codice. L'entrypoint fa anche `git pull` e
  `pip install` a ogni avvio. Il commit `b264ac1` di `~/ai` ha portato la
  porta su 127.0.0.1; l'app avvisa se la ritrova aperta.
- **Specificità AMD**: i pesi fp8 passano dalla dequantizzazione, più lenta;
  la velocità di int8_convrot e w4a8 su RDNA4 è ignota; nvfp4 e mxfp8 non
  funzionano; MIOpen compila i kernel al primo avvio; AMD segnala colori
  anomali per Wan 2.2 TI2V 5B sulla R9700. Il PyTorch di ComfyUI vede l'iGPU
  come `cuda:1` con 60,6 GiB, quindi ogni regola «il dispositivo più grande»
  sceglie la GPU sbagliata.
- **Unità**: i GiB dell'app scritti «GB» sono diversi dai pesi decimali di
  ollama.com e Hugging Face (3,3 GB là sono 3,1 GB qui). Il peso della fonte
  va in un suggerimento. Secondo le note di memoria, l'unità dei pesi dei
  file GGUF è ancora da decidere.
- **Processo**: un'altra sessione prova build di DS4: non riavviare motori, e
  prima di riavviare l'app controllare che non ci sia un'esecuzione
  dell'agente in corso.
- **Disco**: ogni ricetta prende 7-30 GiB; oggi sono liberi 1,8 TB. I
  candidati alla pulizia sono il vecchio archivio Docker di Ollama
  (228 GiB), un'immagine PyTorch rocm10 non usata (51,7 GB), uno
  scaricamento parziale vecchio di 2,4 GiB e un SDXL doppio nella cache di
  Hugging Face. Toglierli è una decisione dell'utente, mai automatica.
