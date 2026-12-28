# Vedere cosa fanno gli agenti negli altri programmi

Data: 2026-12-28. Richiesta dell'utente: quando un agente usa un'app ArtCraft
o un altro server MCP, una card mostra cosa sta facendo e con quali
operazioni; dove si può, lo si vede anche dentro il programma, con degli
indicatori.

## 1. La card in chat

- Una per programma, mentre la run va avanti: operazione in corso, sequenza,
  esito e durata di ognuna, immagine del documento. A run finita si chiude in
  una riga nella voce della risposta e si riapre con un clic.
- La stessa card serve chat, agenti in background e thread: la run è lo
  `InferenceScope` della zona, e `ToolActivity` tiene le operazioni per run.
- Le parole vengono dalla chiamata (`describeOperation`): il comando del
  programma e ciò su cui lavora. Niente frasi inventate, niente percentuali
  che il server non dice (`notifications/progress`), niente segreti.
- I programmi che hanno già un box loro (Google, WhatsApp…) non prendono anche
  la card finita.
- Tutto in memoria: un'immagine del documento della persona non finisce su
  disco per colpa di una card. Una chat riaperta mostra operazioni ed esiti,
  senza tempi né immagine.

## 2. L'immagine

- È quella che dà il programma. Se la risposta ne porta una si usa quella;
  altrimenti, solo per ArtCraft e Blender, dopo una modifica e 500 ms di
  quiete l'app chiama uno strumento che il server dichiara di sola lettura
  (`pictureCallOf`). Non passa dal modello. Un altro server non riceve mai
  chiamate che l'agente non ha fatto.

## 3. Dentro i programmi

| Programma | Cosa si vede | Come |
|---|---|---|
| Blender | cornice, etichetta, riquadro sugli oggetti cambiati | script nell'addon BlenderMCP già in uso (`blender_overlay.dart`) |
| App ArtCraft | il documento che cambia, la selezione | è l'app a lavorare nella sua finestra |
| Browser | il puntatore | c'era già (`rules/browser.md`) |
| Sculta e gli altri MCP | niente | non hanno una finestra da raggiungere |

- **Blender**: gli oggetti li dice il grafo delle dipendenze di Blender, non il
  testo del codice. Non tocca la scena né l'annulla, sparisce da solo, solo sul
  loopback, al massimo 700 ms di attesa.
- **ArtCraft**: nessuna delle 12 app ha un indicatore suo né lascia disegnare
  altri. L'agente lavora nella finestra solo se la persona accende «Let AI
  agents use this window» (o l'interruttore del Launcher), che noi non
  tocchiamo mai. VectorCraft partiva con `--headless`, cioè sempre di
  nascosto: tolto.
- In quella modalità i file stanno nelle cartelle degli agenti scelte
  nell'app: `agent_folders` le dice, ed è fra gli strumenti offerti.
- «Nella finestra aperta» si scrive solo se c'è un collegamento vero alla
  porta che l'app pubblica (`craft_window_link.dart`): PhotoCraft può tenere
  la sessione a parte con la finestra aperta. Nel dubbio la card tace.

## 4. Verificato

- Blender 5.3.1 vero su Linux: cornice, etichetta, riquadri, scomparsa.
- VectorCraft 0.27.0 vero su Linux: disegno dal vivo nella finestra, immagine,
  collegamento rilevato. PhotoCraft e DesignCraft: finestra che si apre agli
  agenti, sessione dell'agente non provata lì dentro. Le altre nove: solo la
  documentazione.
- macOS e Windows: solo le prove automatiche. Le app ArtCraft
  dall'app sono solo Linux; l'indicatore di Blender non usa niente di Linux.

## 5. Fuori da qui

- Le app ArtCraft installate come **AppImage** (il Launcher nuovo) non sono
  collegabili agli agenti: il server parte solo da Flatpak. Solo PhotoCraft e
  VectorCraft hanno la riga di comando dentro l'AppImage (`--cli mcp`).
- Le versioni nuove di WordCraft e DesignCraft vogliono le cartelle
  (`--automation-*-root`) per partire.
