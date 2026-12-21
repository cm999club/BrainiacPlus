# Una generazione per volta sulla scheda video (2026-12-21)

Richiesta: l'app si è chiusa mentre ComfyUI faceva un video da un'immagine.
Un passo creativo di un piano (x6) deve mettere in pausa il modello di testo,
avere la scheda per sé, e alla fine riaccenderlo per i passi dopo.

## Causa

Il modello di testo teneva 24,4 GB di una scheda da 32 GB quando ComfyUI ha
cominciato a caricare un modello video. La memoria si è riempita, il driver è
rimasto fermo per oltre due minuti e l'app se n'è andata col desktop. Il
lavoro partiva dalla pagina di ComfyUI, dove l'app non aveva modo di
accorgersene.

## Scelte

- **Un turno solo** (`GpuLease`). Le generazioni si mettono in fila. Durante
  una pausa le chiamate ai motori locali aspettano, e non falliscono; una
  chiamata interrotta dalla pausa riparte quando il motore torna. I motori
  cloud non aspettano.
- **Passaggio di mano** (`GenerationHandover`). Si mette in pausa solo se la
  generazione non ci sta accanto (picco della ricetta più un margine). Prima
  finisce la risposta in corso. Un motore che l'app non sa spegnere ferma la
  generazione con il motivo, mai la scheda. Due generazioni di fila: una
  pausa sola. La pausa è scritta su disco, e un'app chiusa a metà riaccende il
  motore al prossimo avvio, quando la coda di ComfyUI è vuota.
- **Lavori di altri** (`ComfyQueueWatcher`). Due sguardi di fila a `/queue`
  con un lavoro dentro, e il modello di testo lascia la scheda. Se la memoria
  sta per finire si ferma subito, anche a metà risposta. Torna quando la coda
  è vuota, dopo 20 secondi o appena qualcuno chiede il modello di testo.
- **Strumento `generate`**. Un passo del piano in chat, in coda o in un
  thread. Più prompt in una chiamata sono un flusso solo, dentro una pausa.
  La descrizione dice al modello quando usare altro: SVG, HTML, skill di
  design e app collegate per loghi, icone, grafici e testo.
- **Misura sulla macchina** (`generation_plan.dart`). Fra le ricette pronte
  su disco vince la più pesante che sta intera nella scheda a motore fermo
  («fast»: la più leggera). Un'immagine tiene i pixel della sua ricetta; un
  video cresce con la scheda:

| scheda | video | fotogrammi al massimo |
|---|---|---|
| 24 GB o più | 960×544 | 121 |
| 16 GB | 832×480 | 81 |
| meno, o non leggibile | 640×352 | 49 |

## Per sistema

| | Linux | macOS | Windows |
|---|---|---|---|
| Pausa di Qwen e DS4 | script `qwenctl`, `ds4ctl` | non ci sono | non ci sono |
| Pausa di Ollama | API (`keep_alive: 0`) | API | API |
| Memoria libera della scheda | AMD da sysfs, NVIDIA da `nvidia-smi` | non leggibile: pausa sempre | NVIDIA da `nvidia-smi`, altrimenti pausa sempre |
| Quanto è grande la scheda, per scegliere la ricetta | dall'app | da ComfyUI (`/system_stats`), due terzi della memoria condivisa | NVIDIA dall'app, le altre da ComfyUI |

## Limiti

- Il primo secondo o due di un lavoro lanciato dalla pagina di ComfyUI corre
  accanto al modello di testo.
- Un motore «Personalizzato» non si può spegnere: la generazione si rifiuta e
  lo dice.
- Un compito in coda conta nel suo tetto di tempo anche l'attesa della pausa.
