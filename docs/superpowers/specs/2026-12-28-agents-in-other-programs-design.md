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
| Blender | cornice, etichetta, puntatore e riquadri sugli oggetti cambiati | script nell'addon BlenderMCP già in uso (`blender_overlay.dart`) |
| VectorCraft | come sopra, più puntatore e riquadri sopra la sua finestra (GNOME) | `ui_inspect` + estensione GNOME (`agent_marks.js`) |
| Altre app ArtCraft | il documento che cambia, la selezione | è l'app a lavorare nella sua finestra (§6) |
| Browser | il puntatore | c'era già (`rules/browser.md`) |
| Sculta e gli altri MCP | niente | non hanno una finestra da raggiungere |

- **Blender**: gli oggetti li dice il grafo delle dipendenze di Blender, non il
  testo del codice. Non tocca la scena né l'annulla, sparisce da solo, solo sul
  loopback, al massimo 700 ms di attesa.
- **ArtCraft**: nessuna delle 12 app ha un indicatore suo né lascia disegnare
  altri, quindi il puntatore sta sopra la finestra. L'agente lavora nella finestra solo se la persona accende «Let AI
  agents use this window» (o l'interruttore del Launcher), che noi non
  tocchiamo mai. VectorCraft partiva con `--headless`, cioè sempre di
  nascosto: tolto.
- In quella modalità i file stanno nelle cartelle degli agenti scelte
  nell'app: `agent_folders` le dice, ed è fra gli strumenti offerti.
- «Nella finestra aperta» si scrive solo se c'è un collegamento vero alla
  porta che l'app pubblica (`craft_window_link.dart`): PhotoCraft può tenere
  la sessione a parte con la finestra aperta. Nel dubbio la card tace.

### Il puntatore (richiesta del 28/12, 11:12)

- Prima e dopo una serie di modifiche l'app chiede al programma com'è fatto il
  documento (uno strumento di sola lettura) e confronta: gli oggetti nuovi o
  cambiati, al massimo otto, prendono un riquadro arrotondato col nome; il
  puntatore va sull'ultimo. Un salvataggio non sposta niente e lascia i segni.
- Hanno misure certe VectorCraft, PhotoCraft, DesignCraft e DeckCraft: per
  loro il puntatore è sull'immagine nella card. CadCraft, GridCraft,
  WordCraft, SoundCraft, FilmCraft, LightCraft, PdfCraft ed EffectCraft non
  dicono dove sta ciò che cambia: niente puntatore, non uno finto.
- Sopra la finestra serve anche sapere dove sta la tela: lo dice solo
  VectorCraft (`canvasRect` e `view`).
- Con «riduci movimento» il puntatore non scivola: compare al suo posto.

## 4. Server che non partivano

- **AppImage**: il Launcher nuovo installa così, e il nostro server partiva
  solo da Flatpak. Ogni AppImage contiene `<app>-cli`: la si estrae una volta
  per versione e la si chiude in bubblewrap (sistema in sola lettura, home
  vuota salvo progetti e cartelle dell'app).
- **WordCraft e DesignCraft** nuovi non partono senza `--automation-*-root`;
  PhotoCraft ed EffectCraft partono ma non toccano file. La radice data è `/`,
  cioè tutto ciò che il recinto lascia vedere: WordCraft rifiuta l'opzione
  ripetuta, e il confine resta il recinto.
- I server già accesi si rifanno da soli quando l'app legge cosa è installato.

## 5. Verificato

- Blender 5.3.1 vero su Linux: cornice, etichetta, puntatore, riquadri,
  scomparsa.
- VectorCraft 0.27.0 vero su Linux, GNOME Shell 46 senza schermo:
  puntatore e riquadri cadono sugli oggetti; il movimento non si è visto.
  GNOME 50 non provato.
- Le 12 righe di comando nel recinto rispondono e dicono i loro strumenti.
  WordCraft e VectorCraft anche dalla AppImage ufficiale, dal codice dell'app
  fino al file salvato.
- I modelli MCP pronti: i nove locali partono e dicono i loro strumenti;
  Context7 risponde, GitHub e Supabase chiedono l'accesso; blender-mcp-rs
  provato con Blender.
- PhotoCraft tiene la sessione dell'agente a parte anche con la finestra
  aperta: il lavoro si vede nella card.
- macOS e Windows: solo le prove automatiche. Le app ArtCraft e l'estensione
  sono solo Linux; la card e l'indicatore di Blender non usano niente di Linux.

## 6. Nella finestra aperta, app per app (2026-12-30)

La persona dà il permesso con l'occhio accanto a «Usa con l'agente» e con lo
stesso occhio lo toglie. Dove ogni app tiene il permesso è scritto in una
tabella sola, `craft_window_doors.dart`: un'app nuova = una riga, misurata
con una home finta.

| App | Permesso | Come entra l'agente |
|---|---|---|
| PhotoCraft, DesignCraft, VectorCraft, WordCraft, FigCraft, TextureCraft, MaterialCraft | nelle impostazioni dell'app, col suo interruttore | l'app pubblica porta e token; la riga di comando li trova se riceve le stesse cartelle (PhotoCraft vuole porta e token) |
| CADCraft, DeckCraft, EffectCraft, LightCraft | nelle impostazioni dell'app, più l'interruttore della suite nella copia privata del Flatpak | come sopra; solo da Flatpak, un'AppImage userebbe la copia del Launcher |
| FilmCraft, GridCraft, SoundCraft, SolidCraft, AniCraft | `~/.brainiac/craft_windows.json` | solo in una finestra aperta da BrainiacPlus con `--control` e un segreto nell'ambiente; se l'app è già aperta si lavora senza finestra |
| PdfCraft | nessuno | il suo server non ha modo di raggiungere la finestra |

- LightCraft, FilmCraft, GridCraft, SoundCraft e SolidCraft non tengono
  l'agente nella cartella scelta: il dialogo lo dice prima del permesso.
- FigCraft, TextureCraft, MaterialCraft, AniCraft e SolidCraft ora hanno un
  profilo MCP (`craftLauncherApps`): prima l'agente non poteva usarle. La
  riga di comando di SolidCraft non parte senza il programma accanto, quindi
  se ne estraggono due (circa 600 MB in `~/.brainiac/craft_cli`).
- Gli altri programmi con un server MCP lavorano dove decide il loro server.
  La card mostra l'immagine del lavoro se il server è fidato e ha uno
  strumento che la fa senza cambiare niente (`pictureCallOf`).
- Il puntatore sopra la finestra resta di VectorCraft e DesignCraft.

Verificato su Linux con le 16 app vere, ognuna su uno schermo nascosto e con
una home finta: permesso, apertura, collegamento alla finestra, risposta
(`test/live/craft_window_live_check_test.dart`). Non provato: lo schermo
GNOME vero, le AppImage delle app che qui sono Flatpak. Su macOS e Windows
solo le prove automatiche: lì queste app non si avviano da BrainiacPlus.
