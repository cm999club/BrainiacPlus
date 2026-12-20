# Motore delle immagini: ComfyUI nella scheda Motore — design

Data: 2026-11-23. Ramo: `claude/image-engine-deck-a9647a` (da main
`3d58c909`). Lo integra la sessione DEV B+, dopo la sua revisione. Stato:
approvata dall'utente («ok procedi in automode», 2026-11-23); piano in
`docs/superpowers/plans/2026-11-23-image-engine-deck.md`.

Aggiornata il 2026-11-24 dopo la revisione post-unione e il controllo
leggero di main `8e1c008e`: §8.1, §8.3, §8.5, §9, §10.3, §11 e §14.2
seguono il codice; le decisioni di quei giri sono in §24.

Richiesta dell'utente (testuale): «Avvia una nuova sessione in cui migliori
gestisci tutto il flusso del motore delle immagini e di comfUI. Migliora la
configurazione e visualizzazione dell'interfaccia del motore in setting.
Quindi la parte a cui già abbiamo lavorato è riguardo il motore
dell'intelligenza artificiale, e poi dobbiamo gestire sotto una parte che è
dedicata al motore delle immagini, capire e visualizzare le funzioni,
gestirle tutte da quella sezione del motore delle immagini, migliorare la
gestione dei modelli suggeriti sia per il modello delle immagini e video che
per gli altri tipi di modelli, migliorare i suggerimenti prendendo dati da
Hugging Face e Hugging Bay. Lavora ora et labora abrait much free».

Risposte dell'utente, nella conversazione:
- **Fonti dei suggerimenti**: «huggin face, huggin bay, unsloth». Hugging
  Face (l'Hub), Hugging Bay (huggingbay.xyz, un indice di modelli aperti
  nato a luglio 2026, 92 % importato da Hugging Face) e unsloth (un editore
  su Hugging Face, che pubblica versioni GGUF compresse dei modelli nuovi).
- **Prova o solo preparare**: «completare e consegnare tutto». Tutto,
  compresa la «Prova» che genera un'immagine piccola per funzione; le altre
  scelte di costruzione le fa la sessione.

Tutto il resto, dove non è una frase dell'utente, è una scelta della
sessione: segnato «(scelta mia)» quando non discende dal codice o da regole
che ci sono già.

## 1. Intento e perché

Oggi il motore delle immagini è «Creare immagini», una sezione della colonna
destra (`ImageModelsSection`): l'interruttore Nessuno/ComfyUI, l'indirizzo,
una riga di stato, le ricette curate, gli altri file della cartella e un nome
a mano. Non avvia né ferma ComfyUI, non ne mostra il log, non sa cosa
ComfyUI sa fare, ignora video, upscaler, LoRA e ControlNet, e i suggerimenti
sono un catalogo fisso del 20 novembre.

L'utente vuole, sotto il motore dell'intelligenza artificiale (il mazzo dei
motori, spec `2026-11-21-engine-deck-design.md`), una parte dedicata al
motore delle immagini con la stessa qualità: vedere e comandare ComfyUI in
un posto solo, capire quali funzioni ha, gestirle tutte da lì, e avere
suggerimenti migliori per immagini, video e gli altri tipi di modelli, presi
dal vivo da Hugging Face, Hugging Bay e unsloth.

## 2. Obiettivi

1. Un gruppo **MOTORE DELLE IMMAGINI** nella scheda Motore, subito sotto il
   mazzo dei motori AI.
2. **Una card grande di ComfyUI** (§7): chi è, lo stato, le informazioni,
   la ricetta per la app, le azioni e i loro esiti.
3. **Tre card piccole** accanto alla grande, nella colonna che ne riempie
   l'altezza come nel mazzo: **Funzioni**, **Modelli**, **Consigliati**.
   Ognuna ha un riassunto e apre la sua pagina (§10, §11, §12).
4. **Un controllo unico** per avviare, fermare e riavviare ComfyUI, e per
   liberarne la VRAM (§8).
5. **Il log di ComfyUI** in una pagina, come gli altri motori (§9).
6. **Le funzioni**: quello che il ComfyUI installato sa fare, dai suoi
   workflow integrati più le ricette curate, con lo stato di ciascuna,
   «Apri in ComfyUI» e «Prova» (§10, §14).
7. **I modelli installati per tipo** (§11).
8. **Consigliati** per immagini, video e gli altri tipi, dalle fonti vive,
   con come ci stanno su questa macchina adesso (§12) e scaricamenti
   verificati (§13).
9. Le note della GPU sanno **liberare la VRAM di ComfyUI** (§15).

## 3. Non obiettivi

- La chat e l'agente che creano immagini (domanda 3 della spec del
  2026-11-20): restano fuori, lavoro a parte.
- «Leggere le immagini» (i lettori di Ollama) non cambia, salvo la frase
  del suo gruppo (§6).
- Nessun file fuori dal repository: `~/ai/compose/comfy.yml` e
  `~/ai/scripts/comfyui_entrypoint.sh` non si toccano (§5, §21).
- La app non crea il container, non scarica l'immagine Docker, non installa
  ComfyUI né nodi aggiunti. L'unica eccezione è la riparazione di
  ComfyUI-GGUF (§8.5).
- Niente cancellazione di modelli dal disco.
- Niente workflow qualunque: «Prova» esegue solo i grafi scritti nella app
  per le ricette curate (§14).
- Nessun suggerimento per i modelli di chat (Ollama, Qwen, DS4) con i dati
  di Hugging Face, Hugging Bay o unsloth in questo ramo. La domanda
  all'utente è rimasta senza risposta; in automode la sessione ha scelto il
  secondo passo: un ramo che parte da questo e riusa i suoi client di
  Hugging Face, Hugging Bay e unsloth, con una consegna sua.
- Nessuno scaricamento da Hugging Bay, Civitai, GitHub o altri host; nessun
  file `.pth`, `.ckpt`, `.bin` o `.pt`.
- Nessun nodo «partner» (`api_node` in `/object_info`): sono servizi cloud a
  pagamento.
- Nessuna «Prova» da immagine a video (serve un'immagine di partenza): si
  apre in ComfyUI.

## 4. Anti obiettivi (fallimenti anche se «funziona»)

- Un file scaricato senza revisione fissa, peso e SHA-256 verificati.
- Un dato della macchina (GPU, VRAM, sistema, percorsi, quali file ci sono
  sul disco) mandato a Hugging Face o a Hugging Bay.
- Una «Prova» che parte mentre la chat usa il modello, o due prove insieme
  (§14.2 dice cosa succede se la chat parte durante una prova).
- Fermare o riavviare ComfyUI mentre lavora, senza chiedere.
- Comandare un container che non è il ComfyUI di `~/ai/compose/comfy.yml`.
- Due indicatori di ComfyUI che si contraddicono (card grande, card
  piccole, note della GPU).
- Parole di giudizio («il migliore», «ideale»): solo fatti (come ci sta,
  download, like, data).
- Un repository segnato `not-for-all-audiences` fra i suggerimenti.

## 5. La macchina e ComfyUI (2026-11-23)

- **ComfyUI 0.46.0** gira nel container Docker `comfyui`, da
  `~/ai/compose/comfy.yml`: immagine
  `rocm/pytorch:rocm7.2.2_ubuntu24.04_py3.12_pytorch_release_2.10.0`
  (40,1 GB), porta pubblicata solo su `127.0.0.1:8188`, `restart:
  unless-stopped`. Interfaccia 1.59.11, modelli dei workflow 0.11.114.
  Volumi: `~/ai/comfyui-app` → `/comfyui`, `~/ai/models/comfyui` →
  `/comfyui/models`, `~/ai/outputs` → `/comfyui/output`, `~/ai/workflows`
  → i workflow salvati dell'utente.
- **L'utente è nel gruppo `docker`**: `docker start|stop|logs|inspect`
  funzionano senza password.
- **A ogni avvio** lo script `comfyui_entrypoint.sh` fa `git pull` di
  ComfyUI, `pip install -r requirements.txt` e i requisiti di
  ComfyUI-Manager: avviare e riavviare aggiornano ComfyUI da Internet e
  durano minuti. I requisiti di ComfyUI-GGUF non ci sono.
- **ComfyUI-GGUF non si carica adesso**: il suo import fallisce con
  `ModuleNotFoundError: No module named 'gguf'` (log del container). Quindi
  oggi la ricetta curata «FLUX.1 dev (GGUF Q6_K)», i GGUF di Wan 2.2 sul
  disco e ogni GGUF di unsloth non girano.
- **API di ComfyUI usate** (tutte sul loopback):
  - `/system_stats`: versione e schede;
  - `/object_info`: 1081 nodi, 358 con `api_node: true`;
  - `/models` e `/models/<cartella>`: cosa vede ogni caricatore;
  - `/queue`;
  - `/templates/index.json`: 693 workflow in 12 categorie, 219 con
    `openSource: true`;
  - `/templates/<nome>.json`: ogni nodo caricatore dichiara in
    `properties.models[]` il file (`name`, `directory`, e l'`url` su
    huggingface.co alla revisione `main`);
  - le anteprime `/templates/<nome>-1.webp`;
  - `/internal/logs/raw`;
  - in scrittura `POST /prompt` (accetta un `prompt_id` UUID del client),
    `POST /interrupt {prompt_id}` (interrompe solo quel prompt),
    `POST /queue {delete:[…]}`, `POST /free`;
  - `/history/<id>`, `/view` e il WebSocket `/ws?clientId=`.
  L'interfaccia apre un workflow integrato da indirizzo:
  `http://127.0.0.1:8188/?template=<nome>`.
- **ComfyUI-Manager V3.40** elenca 569 modelli tipizzati
  (`/externalmodel/getlist?mode=cache`), 521 su huggingface.co. Non è una
  fonte di questo design (scelta mia: viene da un nodo di terze parti, e i
  workflow integrati coprono gli stessi tipi con i file esatti).
- **Sul disco** (`~/ai/models/comfyui`):
  - checkpoint 32 GB: SD 1.5, SDXL, LTX-Video, TRELLIS.2, Hunyuan3D,
    TripoSR;
  - `unet` 37 GB: FLUX.1 dev Q6_K e Wan 2.2 I2V A14B Q5_K_M alto e basso
    rumore;
  - `diffusion_models` 9,4 GB: Wan 2.2 TI2V 5B fp16;
  - encoder del testo 20 GB, VAE 1,9 GB;
  - LoRA, upscaler e ControlNet vuoti.
- **GPU**: R9700 31,9 GB, alle 14 ne erano usati 19,2 (ComfyUI vede 13,9 GB
  liberi). Il PyTorch di ComfyUI vede anche l'iGPU come `cuda:1` con
  60,6 GB condivisi (regola di `ComfySystemStats.deviceFor`, già nel
  codice).
- **Hugging Face**, senza account:
  - `GET /api/models?author=&pipeline_tag=&search=&sort=&limit=&expand[]=`
    elenca con download, like, `trendingScore`, `gated`, licenza (tag
    `license:`), `base_model` e `lastModified`;
  - `GET /api/models/<repo>/revision/<rev>` dà il commit di 40 hex e il nome
    canonico (i nomi vecchi rimandano: `Comfy-Org/z_image_turbo` →
    `Comfy-Org/Z-Image-Turbo`);
  - `GET /api/models/<repo>/tree/<rev>/<cartella>` e
    `POST /api/models/<repo>/paths-info/<rev>` danno peso e `lfs.oid`
    (SHA-256) di ogni file.
- **unsloth** su Hugging Face: GGUF di Qwen-Image 2.1 e 2512, Z-Image e
  Z-Image Turbo, Qwen-Image-Edit 2511, FLUX.2 klein 4B e 9B, LTX-2.x,
  Wan 2.2 TI2V 5B. Ogni scheda dichiara `base_model`
  (`Tongyi-MAI/Z-Image-Turbo`), lo stesso dei pacchetti di Comfy-Org: è la
  chiave per legare una versione GGUF alla sua pipeline (§12.3).
- **Hugging Bay** (`https://huggingbay.xyz`):
  - API pubblica senza chiave, 300 richieste al minuto per IP;
  - `GET /api/v1/search?task=&sort=downloads|stars&limit=` risponde un
    `ArtifactPage` con `rows[]` (`id`, `name`, `repo` = il nome su Hugging
    Face, `owner`, `task`, licenza, peso del repository, `downloadCount`,
    `stars`);
  - lo gestisce una persona sola, senza legami con Hugging Face; ha un suo
    mirror di file e una `/api/fit/batch`: nessuno dei due si usa (§16).

## 6. Disposizione

- **Largo** (Linux, scheda ≥ 1200 px, `isWideDesktop`). Il gruppo MOTORE
  finisce prima che cominci quello nuovo (scelta mia, dalla revisione: oggi
  «Instradamento» e «Progetti con motore cloud» stanno nella colonna
  sinistra della riga che ha MODELLI e IMMAGINI a destra, e sotto la testata
  nuova sembrerebbero parte del motore delle immagini):
  1. MOTORE: il mazzo (com'è), poi una riga con «Instradamento» (55) e
     «Progetti con motore cloud» (45);
  2. **MOTORE DELLE IMMAGINI**: testata del gruppo con la descrizione «Il
     programma che crea immagini e video sulla tua GPU, e cosa sa fare.»;
     poi `ImageEngineDeck`: la card grande di ComfyUI a circa due terzi e
     la colonna delle tre card piccole, che ne riempie l'altezza (lo stesso
     `EngineDeckWideLayout` del mazzo);
  3. una riga con MODELLI (Installazione di Ollama) a sinistra e IMMAGINI
     (la `MachineStrip` e «Leggere le immagini») a destra;
  4. «Modelli di Ollama» e COME RISPONDE, come oggi.
  Il Tab segue quest'ordine; ogni riga è un `SettingsTraversalGroup` con le
  sue due colonne, come oggi.
- **Stretto**: il mazzo, «Instradamento», «Progetti con motore cloud»; poi
  MOTORE DELLE IMMAGINI (la card grande a tutta larghezza, poi le tre
  piccole in fila, una per riga sotto i 520 px, come nel mazzo); poi
  MODELLI, IMMAGINI e COME RISPONDE come oggi.
- **Fuori da Linux**: il gruppo non c'è, come il mazzo.
- **Il gruppo IMMAGINI** cambia descrizione (scelta mia): «Chi legge le
  immagini che alleghi in chat. Per crearle c'è il motore delle immagini.»
  Nessun rimando di posizione («qui sopra»): le spec del mazzo li hanno
  tolti.
- **Con il motore delle immagini su «Nessuno»** (scelta mia, per tenere la
  promessa del 20 novembre: «finché non lo scegli, la app non parla con
  ComfyUI»): solo la card grande, compatta, con «Nessun motore delle
  immagini in uso: la app non chiama ComfyUI e non legge la sua cartella.»
  e il pulsante «Usa ComfyUI». Nessuna sonda, nessuna card piccola.

```
┌ MOTORE DELLE IMMAGINI ─────────────────────────────────────────────────┐
│ ┌ ComfyUI ───────────────────────── [Acceso] [In uso] ┐ ┌ Funzioni ──┐ │
│ │ (logo) ComfyUI · ricetta per la app: SDXL 1.0  ▾    │ │ 12 pronte  │ │
│ │ Dove vive   container Docker comfyui (comfy.yml)    │ │ di 219     │ │
│ │ Versione    0.46.0 · PyTorch 2.10.0+rocm7.2.2        │ ├ Modelli ───┤ │
│ │ Indirizzo   127.0.0.1:8188, solo su questa macchina  │ │ 100 GB     │ │
│ │ GPU         R9700 · libera 13,9 GB · tiene 0,4 GB    │ │ 25 file    │ │
│ │ Coda        libera                                   │ ├ Consigliati┤ │
│ │ Nodi        ComfyUI-Manager · ComfyUI-GGUF (non si   │ │ Z-Image T. │ │
│ │             carica)                                  │ │ GGUF Q6_K… │ │
│ │ Avvio       aggiorna ComfyUI da Internet: minuti     │ │            │ │
│ │ [Ferma] [Riavvia] [Libera la VRAM] [Log] [Apri]      │ │            │ │
│ └──────────────────────────────────────────────────────┘ └────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
```

## 7. La card grande di ComfyUI

Come `EngineBigCard`, dall'alto:

1. **Intestazione**:
   - il logo di ComfyUI (`ServiceLogo.comfyUi`, nuovo, l'avatar di
     Comfy-Org su Hugging Face, con fonte e data nel doc come gli altri);
   - il nome «ComfyUI», come titolo per Orca;
   - la riga della ricetta («Ricetta per la app: SDXL 1.0», con
     `ModelMark`; «nessuna ricetta scelta»);
   - la pillola dello stato (§8.4);
   - «In uso» quando `imageBackend` è `comfyui`.
2. **Informazioni**, righe come `EngineInfo`:
   - «Dove vive»: «Container Docker comfyui, da ~/ai/compose/comfy.yml»; o
     «Non in Docker» per un ComfyUI che risponde senza il container.
   - «Versione»: ComfyUI, PyTorch (e se è ROCm o CUDA), interfaccia.
   - «Indirizzo»: l'indirizzo, con «solo su questa macchina», e l'avviso
     dell'esposizione che c'è già (`comfyExposedProvider`, testi
     `_composeHint` / `_listenHint`).
   - «GPU»: la scheda che usa e quanta VRAM è libera (`/system_stats`), e
     quanta ne tiene ComfyUI (`gpuProcessesProvider`, regola
     `isComfyUiCommand`).
   - «Coda»: «libera», o «1 in corso, 2 in attesa» (`/queue`).
   - «Nodi aggiunti»: i pacchetti in `custom_nodes`, letti da
     `/object_info` (`python_module` che comincia con `custom_nodes.`) e
     dalla cartella `~/ai/comfyui-app/custom_nodes` (sola lettura). Un
     pacchetto presente sul disco ma senza nodi in `/object_info` «non si
     carica», con il motivo preso dal log quando c'è («manca il pacchetto
     Python gguf»).
   - «Uscite»: la cartella delle immagini fatte (`~/ai/outputs`, dal
     volume del compose), con «Apri la cartella».
   - «Avvio»: «A ogni avvio ComfyUI si aggiorna da Internet (git pull e
     dipendenze): ci vogliono alcuni minuti.» Solo quando il comando del
     compose è `comfyui_entrypoint.sh` e lo script contiene
     `git -C /comfyui pull` (letti, mai modificati).
3. **La ricetta per la app**: un menu delle ricette pronte (curate, con
   tutti i file sul disco e visti dai caricatori), che salva `imageModel`
   come `recipe:<id>` (com'è). È la ricetta che prova il pulsante «Prova»
   della card grande, e quella che userà la chat quando creerà immagini
   (domanda 3, fuori da qui). Sotto, chiuso, «Nome a mano (avanzato)», il
   campo di oggi: un nome scritto a mano non ha «Prova» («La prova gira solo
   con le ricette della app»), perché la app non saprebbe con quale grafo
   caricarlo. Poi il campo dell'indirizzo con «Salva indirizzo» (oggi in
   `ImageModelsSection`, stesse regole di `ComfyUiClient.refusalFor`).
4. **Azioni**:
   - «Usa ComfyUI», quando il motore delle immagini è «Nessuno»;
   - «Avvia» o «Ferma», e «Riavvia» (§8);
   - «Prova», con ComfyUI acceso e una ricetta per la app scelta (§14);
   - «Libera la VRAM», con ComfyUI acceso;
   - «Log» (§9);
   - «Apri ComfyUI», nel browser;
   - «Controlla di nuovo».
   Con ComfyUI in uso, un'azione discreta «Non usare» lo rimette su
   «Nessuno». Le azioni seguono i pesi del mazzo (`SettingsAction`,
   `ActionWeight`).
5. **Esiti**, sotto le azioni:
   - l'ultimo esito del controllo;
   - durante un avvio, il tempo passato («Avvio… 1:32: ComfyUI si aggiorna
     e installa le dipendenze»);
   - l'ultima prova, da qualunque pulsante «Prova» sia partita: l'avanzamento
     mentre gira, poi l'immagine (al più 240 px di lato, un clic la apre
     grande) con la sua riga di §14.1;
   - il comando da copiare quando il container non c'è (oggi
     `comfyUiStartCommand`);
   - l'avviso e il pulsante di ComfyUI-GGUF (§8.5).

## 8. Il controllo di ComfyUI

### 8.1 La porta di Docker

`ComfyContainerControl` (core, con l'esecutore dei processi iniettato,
provato senza Docker):
- Il binario di Docker è il primo che esiste fra `/usr/bin/docker` e
  `/usr/local/bin/docker`, mai cercato nel `PATH`, mai con una shell.
- Gli argomenti sono fissi: `inspect --type container --format {{json .}}
  comfyui`,
  `start comfyui`, `stop --time 30 comfyui`,
  `logs --tail 2000 --timestamps comfyui`. Più `exec --user 1000:1000` per
  la riparazione di §8.5: lo script d'avvio dà `/opt/venv` all'utente 1000,
  e un `pip` da root vi lascerebbe file di root.
- I pulsanti di Docker valgono per l'indirizzo salvato solo se la sua porta
  è quella che il container pubblica (da `inspect`,
  `NetworkSettings.Ports`); se no, la card lo dice («L'indirizzo di ComfyUI
  non è quello del container: avvio e arresto non compaiono») e sonda solo
  l'indirizzo.
- **È il nostro solo se** le etichette del container dicono
  `com.docker.compose.service = comfyui` e
  `com.docker.compose.project.config_files` contiene
  `<home>/ai/compose/comfy.yml`. Se no, nessun pulsante: «Il container
  comfyui non viene da ~/ai/compose/comfy.yml: la app non lo comanda.»
- Docker che non risponde (demone spento, permesso negato) dà un motivo
  («Docker non risponde: permesso negato»), e la card mostra i comandi da
  copiare al posto dei pulsanti.

### 8.2 Il controllo

`ImageEngineController` (`StateNotifier`, vive quanto la app, non
autoDispose, come `EngineController`):
- tiene l'attività in corso (Avvio…, Arresto…, Riavvio…, Libero la VRAM…)
  e l'ultimo esito;
- fa un'azione alla volta, e rifiuta le altre prima di toccare Docker;
- **Avvia**: `docker start`, poi attende che `/system_stats` risponda
  (massimo 10 minuti, una domanda ogni 2 s). Se il container esce
  nell'attesa, l'esito dice il codice d'uscita e «Guarda il log».
- **Ferma**: `docker stop --time 30`, poi attende che il container sia
  fermo e la porta muta (massimo 60 s).
- **Riavvia**: Ferma, attesa, Avvia. Non `docker restart`, così ogni
  attesa si controlla.
- **Libera la VRAM**: `POST /free {"unload_models": true,
  "free_memory": true}`, poi rilegge la GPU. Esito: «VRAM liberata: ComfyUI
  ora tiene 0,4 GB.»
- Ferma e Riavvia sono rifiutati durante una «Prova» («C'è una prova in
  corso: fermala prima»).
- Dopo ogni azione rilegge lo stato di ComfyUI, i caricatori e la GPU.

### 8.3 Conferme

Una regola sola per i due pulsanti (`comfyWorkNote`):
- **La coda non è vuota** (un lavoro avviato dal browser): Ferma e Riavvia
  chiedono conferma, con il numero dei lavori: «ComfyUI sta lavorando (1 in
  corso, 2 in attesa): fermarlo li interrompe.»
- **La coda non si conosce** (R63): `/queue` che non si legge (oltre il
  tetto, o più lenta dell'attesa del client) mentre ComfyUI risponde, o
  ComfyUI che tace mentre il nostro container gira («Si avvia»). ComfyUI
  può lavorare lo stesso, e i due chiedono anche qui: «La app non vede cosa
  sta facendo ComfyUI: fermarlo può interrompere un lavoro in corso.»
- **La coda letta e vuota**: Ferma non chiede niente.
- Riavvia chiede sempre, e ricorda sempre che aggiorna ComfyUI da Internet
  (scelta mia: è un riavvio che cambia il programma).

### 8.4 Lo stato

Una regola sola (`comfyStateOf`) per la card grande, le piccole e le note
della GPU:

| Stato | Quando |
| --- | --- |
| Avvio… / Arresto… / Riavvio… | il controllo sta agendo |
| Acceso | `/system_stats` risponde 200 |
| Si avvia | il container gira e la porta tace (avviato da fuori, o pip in corso) |
| Spento | il container c'è ed è fermo |
| Non installato | nessun container e nessuna risposta |
| Docker non risponde | Docker rifiuta, e nessuna risposta |

La sonda (`comfyLiveProvider`): `/system_stats` e `/queue` ogni 4 s mentre
la scheda Motore è aperta, `docker inspect` solo quando la porta non
risponde (scelta mia: un processo ogni 4 s solo quando serve a distinguere
gli stati). Gli `autoDispose` delle sonde di oggi restano.

### 8.5 ComfyUI-GGUF che non si carica

Quando `custom_nodes/ComfyUI-GGUF` è sul disco ma `UnetLoaderGGUF` non è in
`/object_info`:
- La card dice: «ComfyUI-GGUF non si carica: manca il pacchetto Python
  gguf. Le ricette GGUF (FLUX.1 dev, i GGUF di unsloth) non girano.» Il
  motivo viene dal log, quando c'è.
- Il pulsante «Installa le dipendenze di ComfyUI-GGUF», con conferma, lancia
  `docker exec comfyui /opt/venv/bin/pip install -r
  /comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt`: argomenti fissi,
  file fisso, scaricato da PyPI come fa già lo script d'avvio. Poi offre
  «Riavvia». La conferma dice la riga esatta: «Esegue nel container
  comfyui: /opt/venv/bin/pip install -r
  /comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt».
- Accanto, la nota (scelta mia) mostra quella stessa riga come testo
  selezionabile («Il pulsante esegue, nel container:»), da copiare nello
  script d'avvio, e poi: «I pacchetti installati così si perdono se il
  container viene ricreato: per tenerli, aggiungi la stessa riga a
  ~/ai/scripts/comfyui_entrypoint.sh (lo modifichi tu, la app no).»
- Non vale per gli altri nodi aggiunti: il pulsante esiste solo per questo
  pacchetto e solo per questo file.

## 9. Il log

La pagina dei log (`EngineLogPage`, `SettingsSubpage`) impara un soggetto in
più, ComfyUI, con il pannello che c'è già (`Ds4LogPanel` con un `readLog`
suo):
- `docker logs --tail 2000 --timestamps comfyui` solo dove la app comanda
  il container (`comfyControl(...).drives`: il nostro, all'indirizzo di una
  porta che pubblica); c'è anche a container fermo (l'ultima corsa); i due
  flussi, stdout e stderr, uniti in ordine di tempo; colori ANSI tolti, al
  più 512 KB;
- altrimenti, con ComfyUI acceso, `/internal/logs/raw` (ora anche per il
  nostro container su un'altra porta);
- altrimenti una frase che dice perché non c'è un log (`noLogLine`, una per
  esito di Docker), come `_NoLog`;
- un segno sul pulsante «Log» conta gli errori (righe con `Traceback` o
  `[ERROR]`) dall'ultimo avvio del container (`State.StartedAt` di
  `inspect`, `comfyLogErrors`), non nel log intero, e solo dove si legge
  `docker logs`; il pulsante «Log» c'è dove la app comanda il container o
  ComfyUI risponde. Anche la riga di un container che Docker riavvia
  rimanda al log («guarda il log») solo dove il pulsante c'è.

## 10. Le funzioni

### 10.1 Da dove vengono

- **I workflow integrati di ComfyUI**: `/templates/index.json`, più
  `/templates/<nome>.json` di ciascuno (fino a 2 MB, 4 alla volta), letti
  quando ComfyUI è acceso e la pagina Funzioni o la card piccola li
  chiedono. Restano in `~/.brainiac/image_engine/templates/<versione>/`,
  dove `<versione>` è `installed_templates_version` di `/system_stats`:
  così Funzioni si legge anche a ComfyUI spento, con «dall'ultima volta che
  era acceso, il 23 novembre».
- **Le ricette curate** di `image_catalog.dart`. Una ricetta e un workflow
  integrato con gli stessi file (per nome e cartella) sono una funzione
  sola, con «Prova» della ricetta e «Apri in ComfyUI» del workflow.
- **Un workflow è locale** quando:
  - `openSource` non è `false`;
  - nessun suo nodo è `api_node`;
  - nessun suo nodo manca in `/object_info`.
  I nodi dell'interfaccia (`Note`, `MarkdownNote`, `Reroute`,
  `PrimitiveNode`) e quelli dei sottografi (i tipi a UUID, definiti in
  `definitions.subgraphs`) non contano come mancanti. Un workflow con un
  nodo mancante si mostra con «Serve il nodo X». Uno con `api_node` non si
  mostra mai.

### 10.2 Le funzioni, in italiano

Dalla categoria del workflow e dai suoi tag. La prima regola che vale:

| Funzione | Categoria e tag |
| --- | --- |
| Da testo a immagine | Image + «Text to Image» |
| Modificare immagini | Image + «Image Edit», «Inpainting», «Outpainting», «Style Reference», «Style Transfer», «Relight», «ControlNet», «Layout», «Depth» |
| Ingrandire immagini | Image Tools + «Image Upscale» |
| Strumenti per immagini | il resto di Image Tools (sfondo, segmentazione, pose, profondità) |
| Video da testo | Video + «Text to Video» |
| Video da immagine | Video + «Image to Video», «FLF2V», «Reference to Video» |
| Strumenti per video | Video Tools, e il resto di Video |
| Audio e musica | Audio |
| 3D | 3D Model |
| Altro | Vector, LLM, Node Basics e le categorie «Applied» |

Una ricetta curata va nella funzione del suo scopo (`ModelPurpose`).

### 10.3 Lo stato di un workflow

- **Pronta**: ogni file dichiarato è dove ComfyUI lo trova (`fileSpotOf`,
  R58), come fa il suo `folder_paths.get_full_path`: solo
  `<cartella>/<name>`, col nome nudo che il workflow chiede, nelle cartelle
  della coppia nell'ordine di ComfyUI (`unet` prima di `diffusion_models`,
  `text_encoders` prima di `clip`: `comfyReadOrder`); vince la prima che lo
  tiene. Il peso conta quando Hugging Face l'ha detto; prima basta il nome.
- **Un altro file con quel nome**, di un altro peso, dove ComfyUI lo trova
  per primo (nella cartella dove lo scaricamento scriverebbe, o in una che
  ComfyUI legge prima) è d'intralcio: niente «Scarica» (la app non scrive
  mai sopra un file, e lo scaricato non sarebbe quello che ComfyUI
  carica), e la riga dice in quale cartella:
  «Esiste già un z_image_turbo_bf16.safetensors diverso in unet: spostalo o
  rinominalo, poi controlla di nuovo.» Uno in una cartella letta dopo non
  conta: lo scaricamento arriva prima di lui.
- **Il file c'è in una sottocartella**: una copia del suo peso solo in
  `<cartella>/<sotto>/<name>`, che ComfyUI elenca come `<sotto>/<name>` e
  mai col nome nudo che il workflow chiede. La riga dice dove e come
  usarla: «Il file c'è in diffusion_models/wan22/: in ComfyUI sceglilo nel
  caricatore». Niente scaricamento, e il workflow non è pronto.
- **Le ricette della app** (R71) cercano i file allo stesso modo, ma il loro
  grafo nomina il percorso che trova (`recipeStateOf`): una copia col nome e
  il peso del file, a un percorso R della coppia, è il file quando ComfyUI
  risolve R proprio a lei (la prima cartella, nel suo ordine, che tiene un
  file a R ha quello del peso giusto). Si provano, in quest'ordine: il
  percorso del catalogo (dove scrive lo scaricamento), il nome nudo (dove lo
  mettono lo scaricamento di ComfyUI e «Scarica i mancanti» di un workflow),
  poi le altre sottocartelle che hanno quel nome, ordinate per percorso;
  vince il primo che va bene, e la «Prova» nomina quello. Senza una copia
  buona, un altro file al percorso del catalogo, nella sua cartella o in una
  che ComfyUI legge prima, è d'intralcio come sopra; se no il file manca.
- Un file in una cartella letta solo in parte è «non letto» (§11).
- **Mancano N file**, con il peso quando si conosce (§12.5): «Mancano 2
  file · 19 GB». Prima che Hugging Face risponda: «Mancano 2 file · fino a
  19,4 GB» (il `size` del workflow).
- **Serve il nodo X** / **Serve ComfyUI 0.47 o più nuovo**
  (`minComfyUIVersion`).
- **File fuori da Hugging Face**: un file il cui `url` non è un `resolve` di
  huggingface.co con estensione `.safetensors` o `.gguf`. Il workflow si
  mostra, ma senza «Scarica»: «Questo file la app non lo scarica: aprilo in
  ComfyUI.»
- I tag «Int8» portano «Int8: da provare su ROCm» (i kernel int8 non sono
  provati su HIP).

### 10.4 La pagina Funzioni

- **In cima**: i chip delle funzioni con i numeri («Da testo a immagine 4 /
  31»), «Solo pronte», «Ci stanno adesso» e un campo di ricerca.
- **Righe raggruppate per funzione**, ognuna con:
  - l'anteprima del workflow (64 px, da ComfyUI, in cache);
  - il titolo di ComfyUI (in inglese, com'è);
  - il logo dell'autore (`ModelMark`, §17);
  - lo stato e la pillola di come ci sta (`FitPill`, §15);
  - la licenza, come chip (`ModelLicence.chip`);
  - le azioni: «Scarica i mancanti · 19 GB», «Apri in ComfyUI», «Prova»
    (solo dove c'è una ricetta, §14).
- I workflow salvati dall'utente (`/api/userdata?dir=workflows`, oggi
  vuoto) compaiono in una sezione «I tuoi workflow» con solo «Apri in
  ComfyUI» (scelta mia).

**Card piccola «Funzioni»**:
- il numero grande «12 pronte», e «su 219 in ComfyUI»;
- tre righe: le funzioni con più workflow pronti;
- l'azione urgente quando c'è (ComfyUI-GGUF che non si carica).

## 11. I modelli installati

- **La pagina Modelli** legge l'indice del disco (`ImageModelsCatalog.index`)
  esteso a tutte le cartelle dei pesi (§13.3), senza seguire link, fino a
  400 file per cartella: ognuna ha il suo tetto (R61), così una cartella
  piena non nasconde le altre. Li raggruppa per tipo:

| Tipo | Cartelle |
| --- | --- |
| Modelli completi | `checkpoints` |
| Modelli di diffusione | `diffusion_models`, `unet` |
| Encoder del testo | `text_encoders`, `clip` |
| VAE | `vae`, `vae_approx` |
| LoRA | `loras` |
| Upscaler | `upscale_models`, `latent_upscale_models` |
| ControlNet e guide | `controlnet`, `model_patches`, `style_models` |
| Visione | `clip_vision` |
| Audio | `audio_encoders` |
| Altro | `detection`, `background_removal`, `frame_interpolation`, `optical_flow`, `geometry_estimation`, `embeddings` |

- Le famiglie note dentro un tipo hanno il loro nome, come fa oggi
  `otherFilesGroups`: «Video (Wan 2.2)», «3D (TRELLIS.2, Hunyuan3D,
  TripoSR)».
- **Ogni file** ha una riga con il nome, la sottocartella, il peso, e «Usato
  da» (i workflow e le ricette che lo dichiarano). Un file che nessuno usa
  dice «Nessuna funzione nota lo usa».
- **Ogni tipo** con dei file ha in testa il totale («LoRA · 3 file · 1,2
  GB»); i tipi senza file stanno in una riga sola, «Vuote: Visione, Audio».
- **Una cartella letta in parte** (arrivata al tetto: l'indice la segna in
  `cutFolders`) ha almeno 400 file, quindi non è mai fra le «Vuote». La
  pagina lo dice: «La cartella loras ha più di 400 file, la app ne legge
  400.» Un file dichiarato che non vi si trova è «non letto», mai «manca»:
  nessuno lo scarica, e la riga del workflow o della ricetta dice «1 file non
  letto: la cartella loras ha più di 400 file, la app ne legge 400».
- **In fondo**:
  - i `.part` rimasti, con «Elimina» com'è oggi;
  - la cartella dei modelli con «Apri la cartella».
- **Card piccola «Modelli»**: «100 GB sul disco · 25 file», i tre tipi più
  pesanti, e «Liberi 1,8 TB». Con una cartella letta in parte i numeri sono
  il minimo: «oltre 100 GB sul disco · oltre 25 file».

## 12. Consigliati

### 12.1 Le fonti

| Fonte | Cosa dà | Si scarica da lì? |
| --- | --- | --- |
| Catalogo della app | ricette curate, licenze lette, file fissati (oggi `image_catalog.dart`, più quelle di §14.3) | sì, da huggingface.co |
| ComfyUI | i workflow integrati e i loro file, con `usage` e `date` | sì, da huggingface.co, fissati al clic |
| Hugging Face | download, like, tendenza, licenza, gated, `base_model`, i file con peso e SHA-256 | sì |
| unsloth | versioni GGUF delle pipeline (§12.3) | sì, da huggingface.co |
| Hugging Bay | ricerca per lavoro, download e stelle del suo indice | **no**: si scarica sempre dall'originale su Hugging Face |

### 12.2 Cosa si può scaricare

- Solo i file che la app o ComfyUI sanno usare: i file delle ricette curate,
  quelli dichiarati dai workflow integrati, e le versioni GGUF di unsloth di
  una pipeline nota.
- Tutto il resto (le tendenze di Hugging Face, i risultati di Hugging Bay)
  è **da guardare**: una riga con i fatti e «Apri su Hugging Face». La app
  non saprebbe in quale cartella metterlo né con quale nodo caricarlo
  (scelta mia).

### 12.3 Le versioni GGUF di unsloth

- **Come si trova**: per ogni pipeline il cui modello di diffusione ha un
  repository GGUF di unsloth. Il legame è il `base_model` delle schede di
  Hugging Face: quello del repository di unsloth deve stare nei
  `base_model` del repository del file originale. Poi il nome della base,
  normalizzato (minuscole, solo lettere e cifre, `wan22ti2v5b`), deve stare
  nel nome normalizzato del file (`wan22ti2v5bfp16`). Senza tutte e due le
  prove, nessuna versione.
- **Quale quantizzazione**: dall'elenco dei `.gguf` del repository, la più
  grande fra Q8_0, Q6_K, Q5_K_M e Q4_K_M che ci sta adesso; altrimenti la
  più grande che ci sta a motore fermo. Un menu mostra le altre, ciascuna
  con il suo peso e la sua pillola.
- **Dove va**: in `unet/<nome del repository>/`, con gli encoder e il VAE
  della pipeline originale.
- **Cosa serve**: si carica con «Unet Loader (GGUF)», quindi va sempre
  ComfyUI-GGUF (§8.5). In «Apri in ComfyUI» il workflow integrato resta
  quello originale, e la riga lo dice: «In ComfyUI cambia il caricatore in
  Unet Loader (GGUF)». «Prova» la usa da sé (§14).
- **Come si legge la riga**: «Versione GGUF di unsloth · Q6_K · 6,9 GB
  invece di 11,5 · ci sta adesso».

### 12.4 Ordine e parole

- **Per ogni funzione** (e nella card piccola, per tutte):
  1. come ci sta: Ci sta adesso > Adesso lento > a motore fermo > Lento
     (l'ordine di `suggestionsFor`). I «Non adatti» stanno sotto, con il
     motivo.
  2. a parità, la popolarità (scelta mia): `log10(1 + download HF)
     + 0,5·log10(1 + like HF) + 0,5·log10(1 + stelle Hugging Bay)
     + 0,3·log10(1 + usage del workflow)`.
  3. poi il peso da scaricare più piccolo.
- Una voce per famiglia, come oggi; quelle già pronte vanno nelle Funzioni,
  non nei Consigliati.
- **Le parole** sono solo fatti: «1,0 M download · 1050 like su Hugging
  Face», «340 stelle su Hugging Bay», «Nuovo: 23 ottobre» (meno di 60
  giorni), la licenza, il peso, come ci sta. Mai «il migliore».
- I repository `gated` vanno fra i «Non adatti»: «Serve un account Hugging
  Face: la app non ne usa». Quelli con il tag `not-for-all-audiences` non
  si mostrano mai.

### 12.5 Freschezza e domande

- **Quando si chiede**: alla prima apertura della pagina Consigliati o
  della card piccola, se i dati hanno più di 24 ore; e con «Aggiorna».
  Restano in `~/.brainiac/image_engine/suggestions.json` (scrittura su un
  file temporaneo, poi rinomina).
- **Le domande sono generiche**, al più 40 per aggiornamento, e non
  dipendono da cosa c'è sul disco (scelta mia, dalla revisione: chiedere il
  peso dei soli file mancanti direbbe a Hugging Face quali file hai):
  - `api/models?author=Comfy-Org|unsloth&pipeline_tag=<lavoro>&sort=downloads&limit=50`;
  - l'info dei repository delle pipeline;
  - `tree` dei repository GGUF scelti;
  - `paths-info` di tutti i file dichiarati dalle pipeline mostrate, uno per
    repository;
  - per Hugging Bay `search?task=<lavoro>&sort=downloads` e `…&sort=stars`;
  - i lavori sono text-to-image, image-to-image, text-to-video,
    image-to-video, text-to-audio e image-to-3d.
- **Sotto l'elenco**, una riga per fonte: «Hugging Face: aggiornato alle
  10:32 · Hugging Bay: non risponde (restano i dati di ieri) · ComfyUI:
  0.11.114». Una fonte che fallisce non ferma le altre.

**Card piccola «Consigliati»**:
- i due o tre primi, ciascuno con logo, nome, peso e pillola;
- la riga delle fonti, accorciata.

## 13. Scaricamenti

### 13.1 Fissati al clic

- **Che cosa**: per un file di un workflow integrato o di unsloth, che nel
  codice non ha revisione né hash.
- **Come**, al clic su «Scarica»:
  1. l'url diventa `repo`, `rev` (`main`) e percorso;
  2. `GET api/models/<repo>/revision/<rev>` dà il commit di 40 hex e il nome
     canonico;
  3. `paths-info` a quel commit dà il peso e l'SHA-256 (`lfs.oid`);
  4. nasce un `ModelFile` uguale a quelli del catalogo, e lo scaricatore di
     oggi (`HfFileDownloader`) fa il resto, con le stesse regole: rimandi a
     mano solo verso huggingface.co e `*.hf.co`, `.part` in
     `~/.brainiac/downloads`, SHA-256 mentre scrive, rinomina finale, mai
     una sovrascrittura.
- **Si rifiuta**, prima di un byte:
  - un repository `gated` o `private`;
  - un file senza `lfs`;
  - un peso oltre 100 GB;
  - un nome con `/` o `..`;
  - un'estensione che non sia `.safetensors` o `.gguf`;
  - una cartella fuori da §13.3.

### 13.2 Il posto unico

- `ModelDownloads` resta il solo posto per tutta la app, uno scaricamento
  alla volta. `fetchRecipe` diventa `fetchFiles(key, label, files, root)`, e
  la ricetta la usa.
- Una funzione e una ricetta con lo stesso file lo scaricano una volta (per
  `sharedKey` o per cartella e nome).
- Disco: i byte mancanti più 2 GB, com'è.
- Dopo uno scaricamento niente si carica nella GPU; si rileggono indice,
  caricatori e disco.

### 13.3 Le cartelle

- **Ammesse** (`allowedModelFolders`): `checkpoints`, `diffusion_models`,
  `unet`, `text_encoders`, `clip`, `vae`, `loras`. Si aggiungono:
  - `upscale_models`, `latent_upscale_models`;
  - `controlnet`, `model_patches`, `style_models`;
  - `clip_vision`, `audio_encoders`;
  - `vae_approx`, `embeddings`;
  - `background_removal`, `frame_interpolation`, `detection`,
    `optical_flow`, `geometry_estimation`.
- **Mai**: `custom_nodes` (codice), `configs`, `diffusers` (cartelle intere)
  e `huggingface`.
- Le estensioni restano `.safetensors` e `.gguf`.

## 14. Prova

### 14.1 Cosa fa

- Un clic su «Prova» genera un'immagine piccola, o un video corto, con la
  ricetta di quella riga e un grafo scritto nella app.
- Il prompt è fisso, in inglese, mostrato sotto il pulsante: «a red apple
  on a wooden table, soft morning light». Il seme è fisso.
- Quando finisce, la card mostra l'immagine e cosa è servito: «1024×1024 ·
  8 passi · 6,2 s · VRAM misurata 14,1 GB». Mostra anche dove è salvata:
  «~/ai/outputs/brainiac/prova_z-image-turbo_00001_.png», con «Apri la
  cartella».
- Il video si salva come WebP animato (`SaveAnimatedWEBP`), che Flutter sa
  già mostrare (scelta mia: nessuna dipendenza per un lettore video).

### 14.2 Le regole

- **Quando si può**:
  - una prova alla volta per tutta la app;
  - ComfyUI acceso, la ricetta pronta e i suoi nodi presenti;
  - la pillola non dice «a motore fermo» o «Troppo grande»; se lo dice,
    «Prova» è disattivata e c'è la `GpuBlockNote` (§15).
- **Il modello di chat**: se la chat lo sta usando (`InferenceGate.busy`),
  «Prova» dice «La chat sta usando il modello: la prova parte quando ha
  finito» e aspetta. Durante la prova la app entra nell'`InferenceGate`,
  così i compiti in background aspettano.
- **La chat che parte durante una prova** (scelta mia, dalla revisione): la
  chat non aspetta mai (regola di `InferenceGate`), e la prova non si
  ferma; la prova è corta e ci stava accanto al motore di chat quando è
  partita. La card lo dice finché durano insieme: «La chat usa la GPU
  insieme alla prova: tutte e due vanno più piano.» Fermare la prova da sé
  quando la chat entra avrebbe cambiato il codice della chat, fuori da qui.
- **Con la coda di ComfyUI occupata** (dal browser), la prova va in coda e
  lo dice: «ComfyUI ha 1 lavoro prima di questo».
- **Come va**:
  1. `POST /prompt` con un `prompt_id` UUID della app;
  2. l'avanzamento dal WebSocket (`progress`: «Passo 3 di 8»), con
     `/history` come riserva;
  3. l'immagine da `/view` (solo il nome che ha dato la storia di quel
     prompt, `type=output`, al più 64 MB);
  4. «Ferma la prova» manda `POST /interrupt {prompt_id}` e `POST /queue
     {delete:[id]}`.
- **Quanto può durare**: 5 minuti un'immagine, 15 un video, poi si ferma da
  sola.
- **La VRAM**:
  - si misura durante la prova, guardando la GPU ogni secondo mentre gira
    il suo prompt (dal suo primo evento alla fine): il picco meno quello
    che era usato prima;
  - si registra solo se ComfyUI non teneva modelli all'inizio (R59):
    `torch_vram_total` di `/system_stats`, letto prima del `POST`, sotto i
    256 MiB; non detto, nessuna misura. ComfyUI tiene caricati i modelli
    dell'ultimo lavoro, e i pesi già lì resterebbero fuori dal conto;
  - si prende sul processo di ComfyUI quando la lista dei processi della
    GPU lo riconosce (R60); se no sul totale della scheda, e la misura cade
    quando un altro processo è cresciuto di oltre 256 MiB durante la prova,
    o quando i processi non si leggevano;
  - nessuna misura neanche quando la prova non aveva per sé la GPU e
    ComfyUI (la chat accanto, un altro lavoro in coda prima o dopo, una
    `/queue` che non si legge), né quando la sua fine l'ha detta solo
    `/history`;
  - si salva come `image_recipe_vram_v1` (accanto a
    `image_reader_vram_v1`) e prende il posto della stima: «misurato su
    questa R9700». Ogni ricetta tiene l'ultima misura accettata, che prende
    il posto della precedente (R60): una cifra sbagliata guarisce alla prova
    dopo;
  - alla fine si libera (`/free`, scelta mia: la GPU regge un modello
    grande per volta), ma solo se il prompt della prova ha girato: un suo
    evento l'ha detto, o la sua `/history` c'è (una domanda sola, alla
    pulizia). Un prompt mai partito (rifiutato, fermato o scaduto in coda)
    non ha caricato niente, e un `/free` scaricherebbe i modelli dei lavori
    della persona. Lo dice: «VRAM liberata».
- **Una `/queue` che non si legge** mentre ComfyUI risponde a
  `/system_stats` non è silenzio: la prova va avanti, senza misura e senza
  dire quanti lavori ha davanti. Finisce con «ComfyUI non risponde più: la
  prova si è fermata.» solo col WebSocket chiuso e `/queue` muta, con
  ComfyUI tornato su un altro avvio, o con `/queue` e `/system_stats` muti
  per 20 s a WebSocket aperto.
- **Un errore** di ComfyUI (`execution_error`) mostra il nodo e la prima
  riga dell'eccezione, con «Apri il log».
- **Orca** sente l'inizio e la fine («Prova finita: immagine pronta»), come
  annunci espliciti.

### 14.3 I grafi della app

- **Un costruttore per tipo di pipeline**, Dart puro, provato a tabella:
  - checkpoint (SD 1.5, SDXL);
  - FLUX.1 dev in GGUF;
  - Z-Image Turbo;
  - FLUX.2 klein 4B;
  - Qwen-Image 2512 con la LoRA Lightning;
  - **una ricetta nuova, Wan 2.2 TI2V 5B** (da testo a video, 640×352,
    25 fotogrammi, già sul disco); i suoi file entrano nel catalogo, fissati
    e con SHA-256.
- **I numeri vengono dai workflow integrati** di quella pipeline: passi,
  CFG, campionatore, scheduler, shift, tipo del caricatore CLIP. Una prova
  usa la dimensione più piccola sensata: 512 per SD 1.5, 1024 per gli
  altri.
- **Il caricatore**: con un file `.gguf` di diffusione il costruttore usa
  `UnetLoaderGGUF`, se no `UNETLoader` o `CheckpointLoaderSimple`.
- **Prima di mandare**:
  - ogni nodo deve esistere in `/object_info`;
  - ogni nome di file dev'essere fra quelli che il suo caricatore offre;
  - se no, «Prova» non parte e dice perché.
- **Il nome dell'uscita** è `brainiac/prova_<id>`, così le prove stanno in
  una sottocartella loro.

## 15. GPU e VRAM

- **La pillola** «ci sta» delle funzioni e dei consigliati usa `fitOf` con
  la `GpuNow` di oggi, e per i workflow una stima (scelta mia):
  - immagini: max(encoder più grande, modello di diffusione + VAE + LoRA)
    + 1,5 GB;
  - video: + 3 GB;
  - è scritta «stima» finché una prova non la misura.
- **La `GpuBlockNote`**: quando chi tiene la GPU è ComfyUI, offre «Libera la
  VRAM di ComfyUI», un `GpuFreeAction` nuovo che passa da
  `ImageEngineController`. Oggi ComfyUI è un `HolderKind.other` e
  `freeingBlockFor` dà null: diventa un `HolderKind.comfyui` suo.
- **I motori di chat** (DS4, Qwen): avviarli non controlla ComfyUI. Le note
  della GPU che ci sono già bastano (seguito possibile, segnalato a parte).

## 16. Privacy, rete e sicurezza

- **ComfyUI**: solo il loopback, come oggi (`refusalFor`). I metodi nuovi
  (POST e WebSocket) hanno gli stessi controlli:
  - nessun rimando seguito;
  - tetti ai corpi: 8 MB l'indice dei workflow, 8 MB l'`/object_info`
    intero (oggi 2,3 MB; letto una volta per avvio di ComfyUI, con la
    chiave `server_boot_id` di `/api/features`), 2 MB un workflow, 64 MB
    un'immagine o un video da `/view`.
- **Hugging Face**:
  - solo `https://huggingface.co`, e rimandi solo verso lo stesso host;
  - User-Agent `BrainiacPlus`, nessun cookie, nessun token, nessun dato
    della macchina;
  - tempo massimo 10 s, corpi al più 4 MB.
- **Hugging Bay**:
  - solo `https://huggingbay.xyz`, solo `GET /api/v1/search`, stesse
    regole;
  - mai il suo mirror (`/api/downloads`, `hf.huggingbay.xyz`);
  - mai `/api/fit/batch`: vorrebbe la VRAM della macchina;
  - mai una chiave.
  - Il nome del repository che dà vale solo se Hugging Face lo conferma
    (esiste, non è gated, ha i file).
- **Docker**: argomenti fissi, il nostro container verificato dalle
  etichette (§8.1), nessuna shell.
- **Nessun grafo dall'esterno**: «Prova» manda solo i grafi della app, e
  l'agente non ha strumenti nuovi.
- **I dati di Hugging Face e Hugging Bay** sono testo da mostrare, mai
  istruzioni. Un nome strano si mostra com'è, accorciato.

## 17. Loghi

- **ComfyUI**: `ServiceLogo.comfyUi`, l'avatar di Comfy-Org su Hugging
  Face, in `assets/images/engine_logos/`.
- **Gli autori dei modelli di immagini e video** entrano in `ModelMaker`
  con l'avatar della loro organizzazione su Hugging Face, fonte e data nel
  doc:
  - Black Forest Labs (FLUX), Stability AI (SD), Tongyi-MAI (Z-Image);
  - Wan-AI (Wan), Lightricks (LTX), Tencent (Hunyuan);
  - MiniMax, Krea.
  - Qwen e unsloth ci sono già.
- **`modelBrandOf`** impara i loro nomi.
- **Le card piccole** hanno per filigrana un'icona di `AppIcons` a
  inchiostro, con la regola di `EngineWatermark` (scelta mia):
  - Funzioni: un'icona di bacchetta o di scintille;
  - Modelli: la libreria;
  - Consigliati: la stella.

## 18. Modello dei dati e file

- **`lib/core/image_engine/`** (Dart puro, l'IO in `io/`):
  - `comfy_templates.dart`: l'indice e i workflow, i file dichiarati e i
    nodi usati;
  - `image_functions.dart`: la tabella di §10.2;
  - `model_types.dart`: la tabella di §11;
  - `comfy_state.dart`: la regola di §8.4;
  - `hf_hub.dart` e `hugging_bay.dart`: i client, con il trasporto
    iniettato;
  - `image_suggestions.dart`: unione, legami di unsloth, ordine;
  - `comfy_graphs.dart`: i costruttori di §14.3;
  - `io/comfy_container.dart`: la porta di Docker;
  - `io/image_engine_cache.dart`: i file in `~/.brainiac/image_engine/`.
- **`ComfyUiClient`** impara `queue`, `templatesIndex`, `template`,
  `prompt`, `interrupt`, `deleteQueued`, `free`, `history`, `view`,
  `userWorkflows` e il WebSocket. Resta: niente rimandi, solo il loopback,
  mai eccezioni verso la UI.
- **I provider** in `features/settings/providers/image_engine_providers.dart`:
  - `imageEngineControllerProvider`, `imageTrialProvider` (non
    autoDispose);
  - le sonde in autoDispose.
- **La UI** in `features/settings/widgets/ai/image_engine/`:
  - `image_engine_deck.dart`, `comfy_big_card.dart`,
    `image_engine_small_card.dart`;
  - le righe e le pagine in `features/settings/screens/pages/`:
    `image_functions_page.dart`, `image_models_page.dart` e
    `image_suggestions_page.dart`.
- **`ImageModelsSection`** sparisce, i suoi pezzi vanno dove dicono §7, §10
  e §11. Il giro con la tastiera la usava per trovare la colonna destra: il
  test cambia con la disposizione.
- **`.claude/CLAUDE.md`**: una riga nella Mappa per il motore delle
  immagini, all'ultimo commit, quando ogni file che nomina esiste.

## 19. Test

- **Dart puro, a tabella**:
  - le funzioni dai tag;
  - lo stato di un workflow (pronto, mancante, nodo, versione, file fuori da
    Hugging Face, `api_node`, sottografi);
  - i tipi dei modelli;
  - lo stato di ComfyUI;
  - i legami di unsloth: due prove, nessuna se manca il `base_model`, la
    quantizzazione che ci sta;
  - l'ordine dei consigliati;
  - la stima della VRAM;
  - il parsing delle risposte di Hugging Face e Hugging Bay (fixture JSON
    vere, accorciate);
  - i grafi della prova: nodi e ingressi per ogni pipeline, il caricatore
    GGUF, il rifiuto di un nodo mancante.
- **Le porte, con finti**:
  - Docker: argomenti fissi, etichette che non tornano, permesso negato,
    nessun binario;
  - il controllo: un'azione alla volta, l'attesa dell'avvio fino al tetto, un
    container che esce, la conferma con la coda piena, Ferma rifiutato
    durante una prova;
  - lo scaricamento fissato al clic: gated rifiutato, un rimando verso un
    altro host rifiutato, peso e SHA-256 dal `paths-info`, un nome con `..`
    rifiutato;
  - la prova: il cancello della chat, l'interruzione, il tempo massimo,
    `/view` oltre il tetto, il `/free` alla fine.
- **Widget**:
  - la card grande negli stati di §8.4;
  - le card piccole che portano alle pagine;
  - «Nessuno», che non sonda;
  - l'avviso di ComfyUI-GGUF;
  - le pagine con i filtri;
  - «Prova» disattivata con la nota della GPU;
  - GB con la virgola.
- **Guardie che ci sono già**:
  - import di `material_ui`, icone `AppIcons`, `findTooltip`;
  - `settings_paths_guard`;
  - il contrasto nel tema chiaro;
  - il giro con la tastiera, rifatto per la disposizione nuova;
  - i finti in `settingsScreenOverrides` per ogni provider nuovo;
  - `linux_only_surface_test`.
- **PNG** in `settings_png_test.dart`, `settings_image_engine_*`:
  - acceso;
  - spento;
  - si avvia;
  - GGUF che non si carica;
  - Nessuno;
  - le tre pagine.
- **Controllo dal vivo**, solo a GPU libera e mai nei gate:
  `IMAGE_ENGINE_LIVE=1 flutter test
  test/live/image_engine_live_check_test.dart`. Legge stato, workflow,
  Hugging Face e Hugging Bay, e fa una prova SD 1.5 512².

## 20. Fasi, sullo stesso ramo

Ogni passo è un commit con i suoi test e i tre gate verdi; nessun push.

1. Il nucleo: la porta di Docker, il controllo, la regola dello stato, i
   metodi nuovi di `ComfyUiClient`.
2. Il mazzo delle immagini:
   - card grande, card piccole con i riassunti;
   - la disposizione nuova e il log;
   - la nota della GPU che libera ComfyUI;
   - via `ImageModelsSection`.
3. Funzioni: i workflow integrati, la cache, la pagina, «Apri in ComfyUI».
4. Modelli: l'indice per tipo, «Usato da», la pagina.
5. Consigliati:
   - i client di Hugging Face e Hugging Bay, la cache;
   - unsloth, l'ordine, la pagina;
   - lo scaricamento fissato al clic e le cartelle nuove.
6. Prova: i grafi, la ricetta Wan 2.2 TI2V 5B, il controllo della prova, la
   misura della VRAM.
7. Il resto e la revisione:
   - la riparazione di ComfyUI-GGUF;
   - i loghi, `CLAUDE.md`, le PNG;
   - la revisione avversaria e le sue correzioni.

## 21. Rischi

- **I workflow integrati cambiano spesso**: la versione 0.11.114 ne ha 693,
  il formato dei sottografi è recente. Il parsing è difensivo: un campo
  ignoto si ignora, un workflow illeggibile si salta e si conta.
- **Avviare è aggiornare**: lo script d'avvio porta l'ultimo ComfyUI a ogni
  avvio, e può rompere un nodo aggiunto (è successo a ComfyUI-GGUF). La
  card lo dice; la soluzione vera sta in `~/ai` ed è dell'utente.
- **Hugging Bay**: lo gestisce una persona sola ed è nato a luglio 2026.
  Può sparire o cambiare: i suoi dati sono un ordine in più, mai una
  condizione. I nomi che dà valgono solo confermati da Hugging Face, e da
  lì non si scarica niente.
- **La GPU è contesa**: una prova accanto a DS4 o Qwen può finire in parte
  sulla CPU. Rimedi: la pillola dal vivo, la prova vietata a motore fermo,
  il `/free` alla fine, il cancello della chat.
- **ROCm**:
  - i pesi fp8 passano dalla dequantizzazione;
  - i kernel int8 non sono provati;
  - MIOpen compila al primo avvio, quindi la prima prova è più lenta e lo
    dice («La prima volta ComfyUI compila i kernel: può metterci di più»).
- **Hugging Face cambia API o nomi** (i rimandi dei repository rinominati):
  le domande seguono i rimandi sullo stesso host, e un errore lascia i dati
  di ieri.
- **Docker equivale a root**: la app usa solo argomenti fissi e il nostro
  container. Il pulsante di ComfyUI-GGUF è l'unico `exec`, con un file
  fisso.
- **Il disco**: oggi 1,8 TB liberi; ogni pipeline prende 7-60 GB, e la
  regola dei 2 GB di margine resta.
- **Le licenze**: «other» su Hugging Face vale «licenza con condizioni»;
  `cc-by-nc` vale «non commerciale». La app non giudica l'uso.

## 22. Approcci

1. **Mazzo delle immagini** (scelto): una card grande di ComfyUI e tre card
   piccole che portano a tre pagine, con lo stesso layout del mazzo dei
   motori. Stesso linguaggio visivo, scheda corta, elenchi completi nelle
   pagine, come i log e i parametri.
2. **Tutto aperto nella scheda**: zero clic, ma la scheda Motore
   diventerebbe lunga 4-5 schermate, e i log e i parametri sono andati in
   una pagina proprio per questo. Scartato.
3. **ComfyUI come quinto motore del mazzo**: il mazzo è «chi risponde alla
   chat», con un solo motore in uso, e «Usa questo motore» per ComfyUI vuol
   dire un'altra cosa. Scartato.

L'utente ha lasciato la scelta alla sessione («completare e consegnare
tutto»).

## 23. Lasciato al costruttore

- I nomi esatti di file e classi entro §18, e come dividere il controllo
  della prova da quello del motore.
- Le larghezze, e l'animazione del passaggio fra pagine.
- I numeri esatti dei grafi, letti dai workflow integrati di ComfyUI.
- La forma esatta dei testi, entro le regole di §16 e §17 e quelle della
  scheda (italiano semplice, GB per i GiB, nessun rimando di posizione).
- L'ordine dei commit dentro ogni fase.

## 24. Decisioni dopo la revisione post-unione (2026-11-24)

Le decisioni prese durante la revisione di main `afab95a0` e il controllo
leggero di main `8e1c008e`, com'erano alla fine di quei giri. Il codice le
cita col loro numero.

- **R58**: i file di un workflow si cercano come li cerca ComfyUI: il nome
  nudo solo in `<cartella>/<name>`, le cartelle della coppia nel suo
  ordine, vince la prima che lo tiene; un altro file lì è d'intralcio; una
  copia del peso giusto solo in una sottocartella fa dire alla riga dov'è e
  come sceglierla nel caricatore, senza scaricamento e senza «Pronta»
  (§10.3).
- **R59**: la misura di una prova si registra solo se ComfyUI non teneva
  modelli all'inizio (`torch_vram_total` letto prima del `POST`; non
  detto, nessuna misura); il `/free` della fine lascia la prova dopo
  libera di misurare (§14.2).
- **R60**: si misura il processo di ComfyUI quando la lista dei processi
  della GPU lo riconosce, se no il totale della scheda, scartato quando un
  altro processo è cresciuto; ogni ricetta tiene l'ultima misura accettata,
  non la più grande, così una cifra sbagliata guarisce (§14.2).
- **R61**: ogni cartella dei pesi si legge col suo tetto e un segno di
  taglio; una cartella tagliata non è mai «vuota», i file che non vi si
  trovano sono «non letti» e nessuno li scarica, e la pagina Modelli lo dice
  (§11).
- **R62**: con i nodi di ComfyUI letti, una ricetta senza il nodo che carica
  un suo file non è pronta da nessuna parte (il menu «(non pronta)», «N
  pronte», «Usa»); con i nodi non letti non cambia niente.
- **R63**: una coda che non si conosce (`/queue` illeggibile, o «Si avvia»
  col nostro container acceso e la porta muta) fa chiedere conferma a Ferma
  e Riavvia, dicendo che la app non vede cosa fa ComfyUI (§8.3).
- **R64**: quel giro corregge tutti i rilievi importanti e minori, tranne
  il costo del parsing di `/queue` (prestazioni, rimandato) e l'elenco dei
  `.part` orfani (rimandato; la chiave che ignorava la quantizzazione è
  corretta).
- **R65**: cinque correzioni in più: le righe di «Consigliati» con una
  cartella tagliata non dicono «I file ci sono tutti» e non scaricano file
  non letti; la frase del conflitto nomina la cartella dell'altro file;
  alla pulizia, una prova che non ha visto girare il suo prompt chiede
  `/history` una volta, e libera la VRAM se ha girato; una `/queue`
  illeggibile con `/system_stats` che risponde non è silenzio; i file delle
  ricette si cercano come li cerca ComfyUI (poi rivisto da R71).
- **R66**: rimandati: con ComfyUI non riconosciuto fra i processi della GPU
  (avviato a mano o su un'altra porta) il ripiego sulla scheda scarta ogni
  misura, senza danni; e la pagina Modelli costruisce fino a 21×400 righe
  quando molte cartelle passano il tetto.
- **R67**: senza il programma di Docker la card non propone il comando
  `docker compose`: dire di usare un Docker che non c'è contraddirebbe la
  pillola.
- **R68**: il segno sul «Log» conta gli errori dall'ultimo avvio del
  container (`State.StartedAt`); un ComfyUI riavviato dentro lo stesso
  container (da ComfyUI-Manager) conta ancora quelli della corsa prima.
- **R69**: un ultimo giro piccolo: la riga dei riavvii rimanda al log solo
  dove la card offre «Log», e la spec segue §8.1, §8.5 e §9.
- **R70**: rimandati: «Si riavvia da solo» resta su ogni silenzio dopo un
  vecchio crash fino al prossimo avvio a mano (serve una regola che
  ricordi il conteggio dei riavvii), e la metà «Rileggi adesso» di un test
  del pannello del log, che non fissa la rilettura in corso.
- **R71**: un file di una ricetta c'è quando una copia col suo nome e il
  suo peso sta a un percorso R della coppia e ComfyUI risolve R proprio a
  lei; si provano il percorso del catalogo, il nome nudo, poi le altre
  sottocartelle, e la «Prova» nomina R. L'intralcio solo senza copie buone,
  con un altro file al percorso del catalogo nella sua cartella o in una
  letta prima. Sostituisce la regola più stretta di R65 (solo il percorso
  del catalogo), che non vedeva i file messi dallo scaricamento di ComfyUI
  e da «Scarica i mancanti» di un workflow (§10.3).
