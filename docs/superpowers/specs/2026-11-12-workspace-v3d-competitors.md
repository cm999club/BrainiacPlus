# Workspace V.3D: i concorrenti, come ottimizzano, e le scelte su delega

Data: 2026-11-12 · Branch: `feat/workspace-office` · Stato: ricerca chiusa,
scelte prese su delega, giro di lavoro definito (sezione 4), niente codice
cambiato in questo documento.

L'utente ha detto: «Fermiamoci un attimo, fai una ricerca per competitor e
vedi come hanno ottimizzato loro, e come possiamo migliorare la v3d, e
procedi in automode ignorando le autorizzazioni». Le decisioni che le due
spec lasciavano all'utente (`2026-11-11-workspace-3d-design.md`, sezione
«UX e UGC (2026-11-12)» → «Scelte lasciate all'utente»;
`2026-11-12-workspace-office-design.md` → «Domande per l'utente») sono
quindi **delegate** e prese qui, ognuna come «Scelta di Claude su delega
(2026-11-12)» con il motivo.

La delega **non** copre ciò che è irreversibile o esce dal repo, che
**resta all'utente**: push e merge, upgrade di Flutter/SDK (quindi R2, M5,
O8), scaricare modelli o far girare inferenza sulla GPU (M7, e nessuna
prova dal vivo su Qwen), rete o condivisione in rete, pacchetti apt (M6),
modifiche a `lib/main.dart`, `android/`, `ios/`, `.env*`, e a
`.claude/CLAUDE.md`. Dipendenze: nessuna prevista in questo giro.

## Come è nata

Sei letture indipendenti, in sola lettura, il 2026-11-12:
1. prodotti che mostrano agenti AI come personaggi in un ufficio o in una
   città (Pixel Agents, Claude Office, Vibecraft, AI Town, Smallville,
   ChatDev, Munder Difflin, Outworked, The Delegation…) e strumenti che
   seguono agenti (Devin, OpenHands, GitHub Mission Control, CrewAI,
   AutoGen Studio, Cursor);
2. uffici virtuali (Gather, WorkAdventure, Kumospace, SoWork, Teamflow,
   Virbela, Frame, Spatial, Horizon Workrooms);
3. editor di stanze (The Sims 4, Animal Crossing, Townscaper, Roblox
   Studio, Minecraft, Two Point, Planner 5D, IKEA Kreativ, Spline, Habbo);
4. 3D leggero senza z-buffer (renderer software in Flutter, three.js,
   Godot, Unity, la letteratura sull'algoritmo del pittore, xeokit);
5. avatar economici e inclusivi (Ready Player Me, Mii, Bitmoji, VRoid/VRM,
   kit CC0, WCAG 1.4.1, Fluent 2, Apple HIG);
6. una revisione del nostro R1 con un banco fuori dal repo.

Le fonti stanno nelle letture originali; qui sotto restano solo i link
principali. Quello che una lettura ha marcato **incerto** (pagine di
terzi, recensioni singole, dati di marketing) resta incerto anche qui, e
nessuna scelta poggia solo su quello. La lettura sugli avatar non ha potuto
aprire le pagine (solo estratti delle ricerche).

### Cosa abbiamo verificato nel nostro codice

Ogni affermazione sul nostro codice in questo documento è stata riletta
sul file. In particolare:

| Affermazione | Dove | Verificato |
|---|---|---|
| `toView` ricalcola `eye` (4 funzioni trigonometriche) e la base `_forward`/`_right`/`_up` (che a loro volta richiamano `eye`) a ogni chiamata | `render/room_camera.dart:110-128` | sì |
| Il pittore chiama `toView` 4 volte per triangolo (centroide + 3 vertici) | `render/scene_painter.dart:239-245` | sì |
| Due `ScenePainter` (lontano e vicino) percorrono **tutti** i triangoli e ne scartano metà | `scene_painter.dart:240`, `screens/workspace3d_screen.dart:1986-2052` | sì |
| Centroide, normale della faccia e luce si ricalcolano a ogni fotogramma, anche se la luce è fissa nel mondo | `render/shape_mesh.dart:41-51`, `scene_painter.dart:30, 315-325` | sì |
| Per triangolo: liste, record, `Offset`, `Color`; poi `ui.Vertices(...)` (non `.raw`) a ogni paint | `scene_painter.dart:224-293` | sì |
| Cilindro 24 spicchi = 96 triangoli, sfera 16×10 = 288, toro 20×10 = 400; una postazione predefinita ≈ 960 triangoli | `shape_mesh.dart:92-99`; banco | sì |
| `_move` fa `setState` su tutto lo schermo a ogni evento di trascinamento | `workspace3d_screen.dart:494-496` | sì |
| `build()` guarda `ambientLevelProvider`: con l'ascolto ambientale acceso tutto lo schermo (2578 righe) si ricostruisce a ~16,7 Hz (50 frame audio al secondo, un livello ogni 3) | `workspace3d_screen.dart:1656-1658`; `core/services/ambient_listening.dart:367-369, 555-557` | sì |
| `JarvisCore` fa `_clock.repeat()` (vsync, 60-144 Hz) quando il risparmio è spento, con sfocature di raggio 30 e 18 | `dashboard/widgets/hud/jarvis_core.dart:84-88, 225, 232` | sì |
| Lo strato vivo dell'ufficio usa un `Timer` a 33 ms, non un Ticker, e si ferma con risparmio, animazioni spente o `TickerMode` | `widgets/office_live_layer.dart:64, 161-200` | sì |
| Durante il trascinamento `withComponent` crea un'entità nuova: la cache `Expando` manca e la forma si ritriangola; `build()` chiama anche `_scene.check` | `workspace3d_screen.dart:1873-1890`, `scene_painter.dart:50-53` | sì |
| Griglia della stanza: un `drawLine` per segmento | `render/room_painter.dart:148-150` | sì |
| `SceneEntity.get<T>` è una scansione lineare | `scene/entity.dart:29-34` | sì |
| La selezione col raggio usa gli AABB, non i triangoli | `render/picking.dart:15-49` | sì |
| `shouldRepaint` confronta per valore (tinte, aspetti vivi, entità): la stanza non si ridisegna col solo orologio | `scene_painter.dart:327-350` | sì |
| Un'op sconosciuta nel file della persona è una `FormatException` → il file finisce in `user.json.bad-<ms>` e la stanza riparte | `scene/scene_ops.dart:19-34`, `data/workspace_store.dart:176-190` | sì |
| La striscia «Ufficio» è già in ordine d'urgenza (Serve te, Fermo, Al lavoro, Aspetta, In coda per posto, …) | `office/presence.dart:114-127` | sì |
| Per lo stesso agente «Al lavoro» vince su «Serve te» (`_rank`): se l'agente lavora su un compito mentre un altro suo compito aspetta una risposta, «Serve te» non si vede | `office/presence.dart:303-320` | sì (difetto, task 9) |
| «Serve te» non scade mai; «Finito» e «Fermo» spariscono dopo 10 minuti | `office/office_live.dart:17, 69-82` | sì |
| Nel Core la scritta è `'AGENTI'` oppure `'IDLE'` (italiano e inglese mescolati) | `jarvis_core.dart:153` | sì |
| Nessun banco per workspace3d in `tool/` (ci sono solo `graph_canvas_bench.dart` e `graph_layout_bench.dart`) e nessun `Timeline`/`FrameTiming` in `lib/features/workspace3d/` | `tool/`, ricerca nel codice | sì |
| La voce 11 delle scelte della stanza (`GlassmorphismDecoration` in `.claude/CLAUDE.md`) | `.claude/CLAUDE.md` | già corretta (commit `85c6dd31`) |

**Le misure.** Il banco della sesta lettura riusa il nostro codice Dart
puro (`shape_mesh.dart`, `room_camera.dart`) e riproduce il lavoro sui
triangoli che fa `ScenePainter.paint`, senza `dart:ui`. Compilato AOT e
rilanciato da me il 2026-11-12 su questa macchina, con l'«ufficio
affollato» (6 postazioni + 5 forme = 6 558 triangoli):

| Variante | Tempo per fotogramma (CPU) |
|---|---|
| Oggi (due pittori) | **13,4 ms** (13 365 µs) |
| Una passata, base della camera calcolata una volta, buffer tipizzati | **0,31 ms** (306 µs) |
| `toView` di oggi | 170 ns a chiamata |
| `toView` con la base già calcolata | ~1 ns a chiamata |

A 26k triangoli 61,3 ms contro 1,42 ms; a 105k 257 ms contro 6,2 ms.
Estrapolato al tetto (12 postazioni × 960 + 40k triangoli di modelli),
oggi la camera che gira scenderebbe sotto i 10 fotogrammi al secondo. Il
banco **non** misura la rasterizzazione di `drawVertices` né la
ricostruzione dei widget, e la variante veloce non taglia al piano vicino
(0,3 % di vertici in più): sono numeri sulla CPU, da confermare col banco
vero del task 1. Il banco sta fuori dal repo
(`…/scratchpad/bench/v3d_paint_bench.dart`) e non va committato così:
il task 1 ne fa uno nostro.

## 1. Mappa dei concorrenti

### Agenti come personaggi

| Prodotto | Cosa ci insegna | Cosa copiamo | Cosa non copiamo, di proposito |
|---|---|---|---|
| **Pixel Agents** (VS Code) | Lo stato preso dagli hook è affidabile; quello indovinato con i timer («probabilmente aspetta un permesso» dopo 7 s) è la sua fonte principale di disallineamento, e il README lo ammette. Lo stato di uno strumento resta almeno 300 ms perché i passaggi brevi non si perdano. | Una permanenza minima di ~300 ms per fase sulla targhetta e nell'overlay; il fumetto e un suono breve facoltativo su «Serve te» e «Finito»; l'idea delle aree per progetto. | Stati indovinati con timer; corpi che camminano verso le stazioni. La critica «teatro motivazionale» (guardare senza poter agire) è il nostro vantaggio: la Scheda deve stare a un clic da ogni corpo. |
| **Ufficio 3D su una RTX 4090** (HackerNoon, incerto) | Il caso più vicino al nostro: un solo modello locale, una sola inferenza per volta. «La fila al caffè è la fila della GPU, resa visibile.» Stato = funzione di stato salvato + tempo, quindi due finestre o un riavvio vedono la stessa scena. | La fila della GPU come **luogo**, senza muovere i corpi: biglietti numerati, un solo filo di luce dal Core a chi ha la GPU (c'è già), il Core occupato quando la GPU è della chat. Una lettura «sala macchine» sul basamento del Core (dopo). | Corpi che si alzano e vanno alla macchinetta: compenetrazioni e taglio vicino/lontano, che il validatore vieta. |
| **Claude Office** | La colonna «Ha bisogno di te» è l'idea più utile; aggiorna lo stato in un solo blocco per tick. | Ordine per urgenza (c'è già), aggiornamenti raggruppati in un'emissione per cambio (c'è già con `mapEquals`). | Riassunti generati dal modello per rendere leggibili le etichette: la GPU è una sola. Metafore decorative (il cestino del contesto) che non portano un numero vero. |
| **Vibecraft**, **agents-office** | Lo strumento in uso letto a colpo d'occhio dal punto della stanza. Il valore c'è con 3+ sessioni parallele; con una sola, `tail -f` dice quasi tutto. | Fase e strumento mostrati su una **parte della postazione** (schermo per «scrive», scaffale per «legge», puntini per «pensa»), con il corpo fermo. Il gemello testuale deve dire almeno quanto la stanza. | Spostare gli avatar fra le stazioni. |
| **a16z AI Town** | Motore separato dalle regole; l'inferenza non gira mai nel tick; un'operazione lunga per agente; il motore si spegne dopo 5 minuti senza attività. | L'invariante «un solo al lavoro» (c'è già) e un compito per volta per agente salvo scelta esplicita; animazioni calcolate dal **tempo** di inizio dello stato, non dal conteggio dei fotogrammi. | Chiacchiere fra agenti generate dal modello. |
| **Smallville** (Stanford) | Due livelli di stato: un segno piccolo sul personaggio, la frase intera al clic. Venticinque agenti per due giorni simulati: migliaia di dollari e giorni di calcolo. La demo pubblica è un replay, che non costa niente. | Segno + parole da una tabella sola (c'è già); «Rivedi» una run passata dai suoi dati salvati, senza inferenza (dopo). | Qualunque vita ambientale fatta con l'inferenza. |
| **ChatDev** | Ogni run scrive un registro rivedibile; il replay filtra il rumore. | «Rivedi» con le righe che contano e un espansore per l'uscita grezza (dopo). | — |
| **Munder Difflin** | Una sola casella delle approvazioni; budget per agente; un circuito che passa da «correggi» a «restringi» a «ferma»; posta a un destinatario che non c'è rimbalza, non si perde. Su HN metà lo trova «cringe»: la stanza deve aggiungere informazioni, non decorazione. | Rimbalza, non perdere: un compito a un agente mancante resta visibile nello storico (fallisce chiuso già oggi). I tetti dell'autopilota visibili per postazione (dopo). | Dodici CLI in parallelo; un orchestratore che smista da solo. |
| **Outworked**, **MetaGPT X/MGX**, **Devin** | Piano prima di eseguire; assegnare a un agente preciso funziona meglio della squadra mista (aneddoto MGX, incerto); Devin indicizza i log per passo. | «Indaga e proponi» come predefinito e «Affida» che salta il pianificatore (c'è già); la riga del mandato (cartelle, strumenti) prima di «Affida». | Un interruttore «approvazioni spente» raggiungibile dalla stanza. |
| **OpenHands** | Lo stato è un enum chiuso; ogni conferma è un evento nella cronologia. | Le azioni della persona come eventi della run («Hai risposto…», «Hai ripreso alle 14:02», «Hai lasciato stare»): dopo. | — |
| **GitHub Mission Control**, **CrewAI Traces**, **AutoGen Studio** | Segnali di deriva presi dal log (stesso test che fallisce, file inattesi, giri in tondo); una linea del tempo per run; un profilo per agente. | Righe «attenzione» calcolate dal log, mai dal modello; la linea del tempo con **attesa in coda** separata dal **lavoro**, che su una GPU sola è il vero collo di bottiglia; il curriculum con conteggi veri (c'è già in O6). | Stime di costo inventate. |
| **Cursor** (segnalazioni del forum) | Esempi negativi: un sottoagente bloccato su «Consenti» mostrato come «al lavoro»; il pulsante di approvazione in tre posti che si aggiornano separati; una richiesta di permesso sparita cambiando thread. | «Serve te» non deve mai sparire sotto «Al lavoro» (oggi può: task 9); una sola superficie che risponde (la Scheda), le altre la rispecchiano dallo stesso provider; la domanda vive nella coda, non nel widget (già vero). | — |

### Uffici virtuali

| Prodotto | Cosa ci insegna | Cosa copiamo | Cosa non copiamo, di proposito |
|---|---|---|---|
| **Gather** | Tre profili di prestazioni (Qualità 60 fps, Bilanciato 30, Efficiente 25) e il passaggio automatico con CPU alta o batteria bassa; vista semplificata quando la camera si allontana; stato in tre posti; tempo d'inattività vero invece di «online»; Ctrl+D torna alla scrivania; la sua guida dice «non affidarti al solo colore». | Profili «Piena · Bilanciata · Essenziale» con «Automatico» (task 4); meno dettagli da lontano; scorciatoie per andare al Core o a una postazione (dopo); «libera da 12 min» dai tempi della coda (dopo). | I pallini di stato solo colorati. |
| **WorkAdventure** | `isDirty()`: se nessuna scena è cambiata, Phaser non disegna (due terzi del tempo del fotogramma erano il disegno); gli strati fissi si preparano una volta. | Una guardia «stanza ferma = zero paint»; lo strato base preparato una volta per posa della camera, se il banco lo giustifica. | — |
| **Kumospace**, **SoWork**, **Teamflow** | Lo stato cambia il comportamento (Away spegne microfono e camera); bussare invece di interrompere; la stanza che tiene le cose quando la gente se ne va. Nessun dato pubblico sul motore. | «Serve te» alza la postazione nella striscia e si annuncia una volta; un «Non disturbare» della persona che trattiene gli annunci (dopo). | — |
| **Virbela** | I controlli più espliciti per macchine deboli: frequenza bersaglio 10/20/30 fps, distanza di disegno, avatar lontani resi piatti, un pannello delle risorse. | Un ritmo basso per l'ufficio (15-30 fps bastano per un anello); la scala dei caratteri rispettata dalle targhette. | — |
| **Frame** (Babylon.js) | Budget pubblicati con una diagnosi (valutazione delle prestazioni, «nascondi per misurare»); dividere una scena pesante in più stanze collegate. | Il costo di ogni oggetto nel pannello della selezione e nel Catalogo; oltre 12 postazioni una seconda stanza, non un budget più alto (dopo). | Alzare i budget di R1: la correttezza del pittore dipende da loro. |
| **Horizon Workrooms** | Il più immersivo dell'elenco: chiuso il 16 febbraio 2026, contenuti degli utenti cancellati. Gli uffici 2D e 2,5D sopravvivono. | La stanza resta una vista facoltativa, locale, su dati che vivono anche in Elenco, striscia e Scheda; gli strumenti veri (chat, Scheda, composer) restano widget Flutter sopra il canvas. | Qualunque cosa che si possa spegnere da remoto. |

### Editor di stanze

| Prodotto | Cosa ci insegna | Cosa copiamo | Cosa non copiamo, di proposito |
|---|---|---|---|
| **The Sims 4** | Griglia di default e libertà con un tasto tenuto; stanze arredate da posare e spostare intere; download con oggetti mancanti elencati, non fatali; «Laptop Mode»; i giocatori chiedono da anni i preferiti nel catalogo. | Il lotto annullabile in una volta (task 6); importazione che elenca e lascia fuori i modelli che mancano (task 8). Dopo: passo di griglia visibile, preferiti. | Il cheat per sovrapporre oggetti. |
| **Animal Crossing** | Pochi verbi (sposta, ruota, riponi, luce); togliere manda nel deposito, non distrugge; la luce è un preset della stanza. | «Riponi» verso «Il mio catalogo» e un preset di luce della stanza (dopo). | — |
| **Townscaper** | Iniziativa mista: la persona dà l'intento, il sistema sceglie la variante valida; mostra subito, rifinisce dopo; un errore resta locale (una cella vuota). | «Disponi l'ufficio» come proposta da confermare (task 6); un oggetto illeggibile come segnaposto grigio con il motivo invece della stanza in sola lettura (task 5, per le op). | — |
| **Roblox Studio** | `ChangeHistoryService`: tutto fra un inizio e un commit è **un** passo di Annulla; le impostazioni di aggancio in un oggetto solo; spostamenti con le frecce e con un valore scritto; i pacchetti con versione non sovrascrivono mai una copia modificata. | L'op `group` con inizio/commit nel controller (task 6). Dopo: aggancio unico, `sourceId`+`version` nel catalogo. | — |
| **Minecraft**, **Two Point** | Prendere dal mondo invece di cercare nel catalogo; modelli di stanza con nome; una copia di stanza va validata come una posa a mano (Two Point ha avuto il bug contrario). | Ogni posa di gruppo ripassa da validatore e `freeSpot` (task 6-8). Dopo: «Prendi da qui», «Recenti». | Incollare coordinate senza validazione. |
| **Planner 5D**, **Spline**, **Habbo** | Una vista dall'alto ortografica per la precisione; agganci semantici (schiena al muro); un misuratore del costo; altezza scritta accanto al trascinamento; impilare solo su piani di altezza uguale. | Il costo della stanza in vista (task 4, contatori); dopo: «Pianta», «Allinea», impilare sul piano. | — |
| **IKEA Kreativ** | Partire da ciò che la persona ha già; «svuota» come primo passo. | La stanza di partenza dalle postazioni esistenti, solo dopo conferma; «Svuota» annullabile (task 6). | L'IA nel cloud. |

### Motori e tecniche

| Riferimento | Cosa ci insegna | Per noi |
|---|---|---|
| **Renderer anni '70 in Flutter** (Filip Hracek) | Il primo guadagno è smettere di allocare per fotogramma: buffer tipizzati preallocati, una sola `drawVertices`; l'isolate viene dopo (e lì usa memoria FFI). | È il nostro caso esatto: task 2. L'isolate solo oltre una soglia, con `TransferableTypedData` (Dart puro), mai FFI. |
| **Linee guida Flutter** | Profilare in `--profile`; `Timeline` e `FrameTiming`; `setState` sul sottoalbero più piccolo; niente `saveLayer`. | Task 1 e 3. |
| **three.js / React Three Fiber**, **xeokit** | Disegnare su richiesta; cull per oggetto con la sfera; ordinare costa più che scartare; abbassare la qualità mentre la camera si muove e tornare dopo ~0,2-0,5 s ferma. | Cull per entità e «navigazione leggera» (task 2 e 4). |
| **Godot**, **Unity** | Luce «cotta» quando la luce non si muove; geometria statica preparata una volta; animazioni rallentate o ferme fuori vista. | La luce è fissa nel mondo: il colore di ogni triangolo si calcola una volta (task 2). |
| **Letteratura sul pittore** (Newell, BSP, Hargreaves) | Senza z-buffer: vietare le compenetrazioni (lo facciamo), ordinare per triangolo, suddividere le facce grandi quando il centroide inganna; il BSP solo per geometria ferma. | Teniamo la scelta di oggi; la suddivisione delle facce grandi solo se compaiono artefatti; il BSP resta un'opzione rinviata. |
| **DiTreDi**, **Zdog** | Ordinare in due livelli (oggetti, poi facce dove si sovrappongono); sfere come cerchi 2D. | Dopo, se il banco lo chiede. |
| **flutter_scene** (R2) | Motore vero su Flutter GPU/Impeller; chiede Flutter ≥ 3.47 (3.47.1 su Linux) e un flag nel runner; pre-1.0. | Resta all'utente. Copiamo ora solo l'idea dei contatori stampati ogni 120 fotogrammi. |

### Avatar

| Riferimento | Cosa ci insegna | Per noi |
|---|---|---|
| **Ready Player Me** | Livello di dettaglio scelto per richiesta; un materiale, una chiamata. Chiuso il 31 gennaio 2026 dopo l'acquisto di Netflix: ogni gioco che ne dipendeva ha perso gli avatar. | Il corpo resta dati locali, scritti solo dalla persona: è la ragione più forte del disegno di oggi, e va scritta. Un livello ridotto del corpo quando la postazione è piccola sullo schermo (task 4). |
| **Mii**, **Bitmoji**, **Meta Avatars** | Poche scelte fatte bene battono centinaia di opzioni; l'inclusione costa poco quando è un accessorio o una variante chiusa (apparecchi acustici, sedia a rotelle). | Il `BodySpec` chiuso va bene. I nostri corpi sono sempre seduti: una sedia a rotelle è una variante della seduta dentro lo stesso ingombro (dopo, con il suo test di proprietà). |
| **Habbo** | L'avatar è una stringa corta di indici di palette. | Una forma corta canonica di `BodySpec` per voce, catalogo e test (dopo). |
| **WCAG 1.4.1**, **Fluent 2**, **Apple HIG** | Mai il solo colore; sotto ~32 px un segno non si legge, servono le parole; con «riduci movimento» uno stato finale fermo e definito, non un'animazione congelata a metà. | Una guardia: ogni stato ha un segno di **forma** diversa; parole inline quando la targhetta è piccola (dopo). |

## 2. Come ottimizzano, e cosa entra in R1

### Disegno

| Tecnica | Da chi | R1 su Flutter 3.44, oggi | Solo R2 |
|---|---|---|---|
| Base della camera calcolata una volta per fotogramma | banco, Hracek | **sì** (task 2): da 170 ns a ~1 ns a punto | — |
| Una passata per i due lati del Core: cull, profondità, ordine una volta, poi divisione alla profondità del Core con una ricerca binaria | banco, three.js | **sì** (task 2) | — |
| Centroide, normale e colore illuminato calcolati una volta per triangolo (luce fissa) | Godot «baked lighting» | **sì** (task 2) | — |
| `Vertices.raw` con `Float32List`/`Int32List` riusati; tagliare al piano vicino solo i triangoli che lo attraversano | Hracek, Flutter | **sì** (task 2) | — |
| Cull per entità con sfera/AABB in cache prima del lavoro per triangolo | three.js, flutter3d | **sì** (task 2) | — |
| Ricostruzioni mirate: camera in un `ValueNotifier`, livello audio in un `Consumer`, un aggiornamento della camera per fotogramma | Flutter, three.js | **sì** (task 3) | — |
| Respiro del Core a ritmo limitato | Gather, il nostro `OfficeLiveLayer` | **sì** (task 3) | — |
| Tassellazione per misura: 8 spicchi per le parti piccole, testa 8×6 (≈ −56 % per postazione) | banco | **sì** (task 4) | LOD automatici |
| Navigazione leggera durante orbita e zoom, pieno dettaglio ~300 ms dopo | xeokit, R3F | **sì** (task 4) | — |
| Profili di qualità con passaggio automatico (risparmio, GPU in inferenza, fotogrammi lenti) | Gather, Virbela | **sì** (task 4) | — |
| Contatori stile `renderer.info` e banco AOT come guardia | flutter_scene, three.js | **sì** (task 1) | — |
| Immagine dello strato fisso con `toImageSync` quando la camera è ferma | WorkAdventure | solo se il banco lo chiede | — |
| Proiezione e ordine in un isolate | Hracek | solo oltre una soglia di triangoli, con `TransferableTypedData` | — |
| Sfere come cerchi 2D (impostori) | Zdog | possibile, dopo | — |
| Skinning, luce per pixel, ombre, PBR, z-buffer | flutter_scene, motori | **no**: su CPU non conviene | **sì** |
| Corpi `.glb` armati e clip per stato (O8) | kit CC0, VRM | no | **sì** |

### UX

| Lezione | Da chi | Stato da noi |
|---|---|---|
| Stato derivato da eventi veri, mai da timer | Pixel Agents, Cursor | **già** (`derivePresence`); da correggere la priorità di «Serve te» (task 9) |
| Ordine per urgenza | Claude Office | **già** (`officeUrgency`) |
| Segno + parole da una tabella sola, mai solo colore | Smallville, Gather, WCAG | **già**; guardia sulle forme dei segni (dopo) |
| Permanenza minima della fase | Pixel Agents | task 9 |
| Una sola superficie che risponde, domande nella coda | Cursor | **già** (Scheda, `needsInput` nella coda) |
| Annulla a lotti, modelli e stanza di partenza confermata | Roblox, Sims, Two Point, IKEA | task 5-7 |
| Condivisione con file locali, importazione che elenca ciò che manca | Sims, Minecraft | task 8 |
| Profili e vista che si alleggerisce | Gather, Virbela | task 4 |
| Linea del tempo per run, eventi della persona, «Rivedi», righe «attenzione» | CrewAI, OpenHands, ChatDev, GitHub | dopo |

## 3. Scelte su delega

### 3.1 Dalla spec della stanza («Scelte lasciate all'utente»)

1. **Annullare a lotti.** Scelta di Claude su delega (2026-11-12): **sì**,
   prima il lettore tollerante, poi un'op `group`. Motivo: sblocca stanza
   di partenza, «Disponi l'ufficio», «Duplica selezione», «Svuota» e
   importazioni con un solo Annulla, come `ChangeHistoryService` di
   Roblox; il lettore tollerante fa sì che una build vecchia metta la
   stanza in sola lettura invece di spostare il file in `.bad`.
2. **Rinomina dedicata.** Scelta di Claude su delega (2026-11-12): **sì**,
   un'op `rename` che cambia solo il nome. Motivo: con gli strati
   dell'agente (M3) un `AddEntity` della persona adotterebbe l'oggetto e
   spegnere lo strato non lo toglierebbe più; conviene farla prima di M3,
   insieme al lettore tollerante.
3. **Un tono per i mobili in `HudToken`.** Scelta di Claude su delega
   (2026-11-12): **no, per ora**. Motivo: cambia il formato di `Finish`
   per un guadagno solo estetico; la miscela di oggi basta, e la leva
   giusta è un preset di luce della stanza (Animal Crossing), che non
   tocca il formato.
4. **Condividere creazioni.** Scelta di Claude su delega (2026-11-12):
   **sì per la creazione singola, come file locale** `.brainiac3d.json`
   (modelli dentro, sempre riletti da `glb_reader` e dal validatore,
   anteprima fantasma prima di posare); **istantanee della stanza intera
   con «Torna a…» dopo**. Motivo: è condivisione senza rete, che passa dai
   confini di sicurezza che abbiamo già; le istantanee perdono la
   cronologia di Annulla e meritano un giro loro. Le postazioni non si
   esportano: legano agenti di questa macchina.
5. **Un componente «Arredo».** Scelta di Claude su delega (2026-11-12):
   **sì**, fino a 8 forme in un solo ingombro, con lo stesso test di
   proprietà della postazione. Motivo: è il prefab dei dati che manca
   (Sims, Two Point) e le build vecchie lo conservano come sconosciuto,
   senza cambiare schema.
6. **Parole e segni.** Scelta di Claude su delega (2026-11-12): «Libera»
   diventa **«Pronta»** sulla targhetta e **«Pronta per un compito»**
   nella Scheda e per Orca, con un segno calmo (cerchio vuoto) al posto
   della lampada spenta; nel Core **«IDLE» diventa «PRONTO»**. Motivo:
   «spenta» suona come guasto; il Core scrive già «AGENTI» in italiano, e
   la stessa parola per Core e postazione si impara una volta. Il cambio
   del Core tocca la plancia: commit a parte. *Corretto dopo la
   revisione (Scelta di Claude su delega, 2026-11-12):* **«Pronto»** e
   **«Pronto per un compito»**, al maschile come «Fermo» e «Finito» e come
   «PRONTO» del Core: i nomi degli agenti (Grafico, Revisore, Tester) sono
   maschili, e «Lasciato stare: «Grafico» è di nuovo pronta» era sbagliato.
   Il riepilogo a voce resta «1 postazione pronta» (concorda con
   «postazione»).
7. **«Serve te» e «Fermo» che restano.** Scelta di Claude su delega
   (2026-11-12): **sì per «Fermo»**, che resta finché la persona non apre
   la Scheda di quel compito (il «visto» è una comodità per chi guarda,
   nelle preferenze, per id di compito); **«Serve te» resta già** finché
   il compito è nella coda (verificato: `needsInput` non scade); **sì a
   «Lascia stare»**, che chiude il compito fermo in «Serve te» e lo
   scrive nella sua storia. Motivo: Cursor mostra cosa succede quando una
   richiesta sparisce; un esito negativo che svanisce in 10 minuti è lo
   stesso errore in piccolo.
8. **Ctrl+Invio per «Affida» e «Rispondi e riprendi».** Scelta di Claude
   su delega (2026-11-12): **sì, conta come un clic**. Motivo: è un gesto
   deliberato della persona alla tastiera, serve a chi usa Orca o non usa
   il mouse; la voce resta esclusa.
9. **Corpi da `.glb` e colori fuori palette.** Scelta di Claude su delega
   (2026-11-12): **no in R1**. Motivo: i colori fuori palette rischiano di
   confondersi con i colori di stato (verde, rosso, ambra); un `.glb` come
   corpo pesa sui 40k triangoli e su Canvas non si anima. Se ne parla con
   O8.
10. **O2, O3, O5, O8, M5, M6, M7.** Vedi 3.2 e 3.3.
11. **`GlassmorphismDecoration` in `.claude/CLAUDE.md`.** Già corretto nel
    commit `85c6dd31`; niente da decidere.

### 3.2 Dalla spec dell'ufficio («Domande per l'utente»)

1. **Chi abita l'ufficio.** Scelta di Claude su delega (2026-11-12):
   **sottoagenti + generalista di ogni progetto**, come oggi. Motivo: le
   12 personas puntano a `lib/features/*` di BrainiacPlus e non sono
   colleghi di altri progetti.
2. **Un ufficio o un piano per progetto.** Scelta di Claude su delega
   (2026-11-12): **un ufficio solo**; oltre le 12 postazioni una seconda
   stanza collegata (dopo), non un piano per progetto. Motivo: la GPU è
   una sola e la fila è una sola; un ufficio la mostra intera (Frame
   insegna a dividere solo quando serve).
3. **Predefinito di «Affida».** Scelta di Claude su delega (2026-11-12):
   **«Indaga e proponi»**. Motivo: Devin, Outworked e la nostra regola
   «plan-first» dicono la stessa cosa, e un compito in background senza
   nessuno davanti deve prima proporre.
4. **Solo «Serve te», O2 o O3.** Scelta di Claude su delega (2026-11-12):
   **sì a O2** (le domande dell'agente come card nella Scheda, il
   segmento sospeso), **nel giro dopo**; **no a O3 per ora**. Motivo: O2
   non tiene occupata la GPU mentre aspetta, e toglie il «decidi tu» che
   oggi indovina al posto della persona; O3 tiene chat e GPU insieme.
5. **Stile dei corpi.** Scelta di Claude su delega (2026-11-12): **le
   scelte chiuse bastano**, con «Casuale» (c'è già); niente colori liberi
   né corpi `.glb` in R1 (vedi 3.1.9); varianti inclusive (seduta a
   rotelle, apparecchio acustico) come voci chiuse in un giro futuro.
   Motivo: Mii e Bitmoji: poche scelte fatte bene, e l'inclusione costa
   poco quando è una variante chiusa.
6. **Tetto di 12 postazioni.** Scelta di Claude su delega (2026-11-12):
   **sì**. Motivo: con il tetto la stanza resta leggibile e dentro il
   budget di R1; oltre si divide, non si cresce.
7. **Movimento.** Scelta di Claude su delega (2026-11-12): **sì, animato
   solo mentre qualcuno lavora o serve te**, spento con risparmio,
   animazioni di sistema spente e profilo «Essenziale»; con «riduci
   movimento» uno stato finale fermo e definito. Motivo: Gather e Virbela
   mostrano che 15-30 fps bastano, e la GPU è la stessa dell'inferenza.
8. **L'ufficio crea o modifica sottoagenti?** Scelta di Claude su delega
   (2026-11-12): **no, apre soltanto il pannello «Sottoagenti»**. Motivo:
   un solo scrittore del file dell'agente; l'agente non decide i propri
   limiti.
9. **Annunci e frasi parlate.** Scelta di Claude su delega (2026-11-12):
   **annunci per Orca attivi di default** sui quattro passaggi (partito,
   serve te, finito, fermo), raccolti e limitati come oggi; **frasi
   parlate solo a richiesta**. Motivo: su Linux Orca non riceve regioni
   vive, quindi senza annunci non saprebbe niente; la sintesi vocale
   invece parla nella stanza di tutti.
10. **R2 per corpi animati.** **Resta all'utente**: chiede Flutter ≥
    3.47.1.

Le tappe aperte: **O2** sì, nel giro dopo (sopra); **O3** no per ora
(sopra); **O5** (le personas come «Reparti dell'app») **no per ora**,
scelta di Claude su delega (2026-11-12), perché i loro percorsi sono
BrainiacPlus e lo spazio va alle postazioni dei progetti; **O8** resta
all'utente.

### 3.3 Resta all'utente

- **M5 / R2 / O8**: upgrade di Flutter a ≥ 3.47.1, flag nel runner,
  `flutter_scene`. Dopo un upgrade va rifatto il banco: Impeller diventa
  il default su Linux con 3.47 e cambia la rasterizzazione di
  `drawVertices`.
- **M6**: OpenSCAD e Blender via apt.
- **M7**: modelli immagine→3D (scaricarli e farli girare sulla GPU).
- **M3, prova dal vivo su Qwen**: tutto il codice di M3 si può scrivere,
  ma la prova sul modello usa la GPU.
- Push e merge di `feat/workspace-office` e `feat/workspace-v3d`.
- Rete, condivisione in rete, qualunque servizio di avatar ospitato.

## 4. Questo giro

Nove task, un commit (o pochi) per responsabilità, nessuna dipendenza
nuova, nessun upgrade. **Prima si misura**: i task 2-4 si accettano solo
con i numeri del task 1. I task 5-8 cambiano il formato in modo
compatibile e vanno in quest'ordine, perché il lettore tollerante deve
esistere prima della prima op nuova.

1. **Banco e contatori.** `tool/workspace3d_bench.dart` sul modello di
   `tool/graph_canvas_bench.dart`: stanza vuota, «ufficio affollato», 12
   postazioni, 12 postazioni + 40k triangoli di modelli, giro della
   camera; tempo della CPU per paint (Dart puro, AOT) e, in `--profile`,
   UI contro raster p50/p90/over_16ms da `FrameTiming`. `Timeline.timeSync`
   attorno ai due pittori. Contatori (triangoli entrati, scartati,
   tagliati, emessi; µs per paint) con `--dart-define=WORKSPACE3D_PROFILE`,
   stampati ogni 120 fotogrammi. Test di widget: un tick del livello
   audio e un passo della camera, quante ricostruzioni dello schermo e
   quanti paint. Guardia: stanza ferma = zero paint in N secondi.
2. **Il pittore a passata unica.** Base della camera congelata una volta
   per fotogramma; per triangolo, in cache accanto all'`Expando`:
   centroide, normale della faccia, colore illuminato davanti e dietro,
   in `Float32List`/`Int32List`; cull per entità con l'AABB; **una**
   passata che proietta, ordina e divide alla profondità del Core,
   condivisa dai due `CustomPaint`; `Vertices.raw` con buffer riusati;
   taglio al piano vicino solo dove serve. Fatto quando: l'ufficio
   affollato scende da 13,4 ms a **< 1,5 ms** di CPU nel banco, le PNG
   di `WORKSPACE3D_PNG` non cambiano oltre l'ordine delle facce
   coincidenti, i test del pittore restano verdi.
3. **Ricostruzioni mirate.** La camera e il punto di trascinamento in
   `ValueNotifier` ascoltati solo dalla stanza e dalle scritte
   proiettate; un solo aggiornamento della camera per fotogramma; il
   livello audio in un `Consumer` attorno a `JarvisCore`; nella stanza il
   respiro del Core a ritmo limitato (≤ 30 fps, fermo in «Essenziale»);
   durante il trascinamento la forma in cache per (id, `Placement`) e il
   controllo del validatore fuori da `build()`, una volta per scatto; la
   griglia in un solo `Path`. Fatto quando: con l'ascolto ambientale
   acceso lo schermo non si ricostruisce più a ogni livello (test del
   task 1), e un passo di camera non ricostruisce intestazione, striscia
   e targhette che non si muovono.
4. **Costo adattivo.** Una tabella sola `room_quality.dart` (con test di
   parità, come `ModelProfiles.defaults`) per «Piena · Bilanciata ·
   Essenziale» e «Automatico» (predefinito): fps dello strato vivo e del
   Core (30 / 15 / fermi), tassellazione (24 / 12 / 8 spicchi; testa
   16×10 / 8×6), testa e accessori ridotti sotto ~40 px, scritte e
   oggetti piccoli da lontano. «Automatico» scende di un gradino col
   risparmio, mentre `InferenceActivity` dice che la GPU è in uso, o con
   p90 sopra il budget per 2 s; risale dopo 10 s buoni; lo dice una volta
   nella guida. Durante orbita e zoom, «navigazione leggera» con pieno
   dettaglio ~300 ms dopo. Il triangolo in meno non cambia l'ingombro
   validato.
5. **Lettore tollerante e op `rename`.** Un'op sconosciuta nel file della
   persona mette la stanza in sola lettura con la sua causa («scritta da
   una versione più nuova»), il file resta dov'è; poi `rename` (id,
   nome), applicata sopra qualunque strato senza adottare l'oggetto;
   «Rinomina…» la usa. Test: un file con un'op futura si apre in sola
   lettura e non diventa `.bad`; rinominare un oggetto di uno strato
   dell'agente e spegnere lo strato lo toglie.
6. **Op `group` e i suoi primi usi.** Inizio/commit in
   `WorkspaceSceneController`, un'op `group` con figli
   `add`/`set`/`unset`/`remove`/`rename` (niente gruppi annidati, figli
   contati nel tetto delle op), validata sullo stato finale, annullata
   intera. Usi: «Duplica selezione», «Svuota» (toglie i mobili, non le
   postazioni, con un solo Annulla), e al primo ingresso la proposta
   **«Disponi l'ufficio»**: una postazione per ogni sottoagente già
   letto, in anteprima, scritta solo se la persona conferma.
7. **Componente «Arredo».** Un caso sealed nuovo: fino a 8 parti
   (forma, misura, offset, token, luce propria) in un ingombro;
   validatore, `aabbOf`, `r1Support`, disegno via `shapeTris` + `Expando`,
   round-trip `UnknownComponent`; test di proprietà come
   `workstationParts` (parti che si toccano soltanto, dentro
   l'ingombro). «Salva in Il mio catalogo» per una selezione di forme
   che si toccano, posa come gruppo.
8. **File di condivisione locale.** «Esporta…» di una creazione del
   catalogo in `.brainiac3d.json` (`schemaVersion`, entità, modelli in
   base64) con `file_picker` (già in pubspec); «Importa…» legge con
   tetti di misura, ricalcola ogni sha256, rilegge ogni modello con
   `glb_reader`, valida ogni entità, mostra un'anteprima fantasma e
   posa come gruppo; un modello che non passa si elenca e si lascia
   fuori. Una `schemaVersion` più nuova si rifiuta con il motivo. Niente
   postazioni, niente rete.
9. **Ufficio onesto.** Per agente, un compito in «Serve te» non sparisce
   sotto «Al lavoro»: la presenza porta anche «e N compiti aspettano te»,
   la striscia la ordina come «Serve te», e un test di proprietà lo
   garantisce (anche per i figli di squadra). Permanenza minima ~300 ms
   per la fase sulla targhetta e nell'overlay, derivata dal tempo e mai
   salvata. «Fermo» resta finché la Scheda di quel compito non è stata
   aperta; «Lascia stare» per il compito in «Serve te» (nuovo metodo
   della coda dell'area AI, scritto nella storia del compito). Ctrl+Invio
   su «Affida» e «Rispondi e riprendi». Parole «Pronta» / «Pronta per un
   compito» col segno calmo; «IDLE» → «PRONTO» nel Core, commit a parte.

**Gate di ogni task**: `dart format lib test && flutter analyze && flutter
test`; per i task 1-4 anche il banco, con i numeri nel messaggio di
commit; per i task che cambiano la stanza le PNG di `WORKSPACE3D_PNG`
aperte e guardate.

## 5. Dopo

In ordine di valore, nessuno chiede l'ok dell'utente salvo dove scritto:

- **O2**: domande strutturate dal background come card nella Scheda.
- **Seguire una run**: linea del tempo (in coda / al lavoro / passi /
  serve te / fine, con le durate), le azioni della persona come eventi
  («Hai risposto…»), «Annulla le modifiche» per ogni run dello storico,
  avanzamento N/M dalle spunte di `plan.md` quando c'è, righe
  «attenzione» dal log, i tetti dell'autopilota come misuratore.
- **«Rivedi»**: una run finita ripercorsa dai suoi dati salvati, senza
  inferenza. *Rinviata (Scelta di Claude su delega, 2026-11-13):* i dati
  per farla non ci sono ancora — lo storico delle run (`AgentRunInfo`)
  tiene solo aggregati, e gli unici dati per passo sono i `TaskEvent` a
  grana grossa che la linea del tempo della Scheda mostra già. Prima serve
  un registratore dei passi (formato, tetto, migrazione): un giro suo.
- **«Sala macchine»** sul basamento del Core: motore, modello, token al
  secondo dal vivo e chi ha la GPU, da `InferenceActivity`; mai i gauge
  di `/metrics` che si svuotano a ogni lettura.
- ~~**Presenza fuori dalla stanza**: un chip nella testata della plancia
  che cambia solo sui passaggi e apre la Scheda.~~ **Fatta il 2026-11-13**
  (piano `2026-11-13-workspace-dialogs.md`, task 7). *Scelta di Claude su
  delega (2026-11-13):* fra le voci di questa lista che non chiedono niente
  di vietato era la sola che usa dati che esistono già
  (`officePresenceProvider`, `officeUrgency`) e serve ogni giorno dove la
  persona passa più tempo: un agente che ti aspetta non si vedeva finché
  non entravi nella stanza. Com'è fatta: `officeHeadlineProvider`
  (`providers/office_headline_provider.dart`) è un record (agente, nome,
  stato, quanti ti aspettano, se uno lavora) che fase del modello e passi
  non cambiano; `OfficePresenceChip` (`widgets/office_presence_chip.dart`,
  `ValueKey('dashboard.office')`) c'è solo quando qualcuno **ti aspetta**,
  **si è fermato** e la sua Scheda non è ancora stata aperta, o **lavora**
  — in pace la testata non prende spazio per dire «tutto fermo»; glifo e
  colore dello stato dell'ufficio sempre con le parole («Revisore ti
  aspetta», «Revisore e altri 2 ti aspettano», «Revisore si è fermato»,
  «Revisore al lavoro»); il nome si accorcia, lo stato mai. Un passaggio
  (chi, che cosa, quanti ti aspettano) si dice a Orca una volta, e solo se
  la plancia è la pagina in vista: con la stanza sopra parla la stanza. Il
  tocco apre la rotta `workspace3d` con l'agente come argomento
  (`Workspace3dScreen(openAgent:)`): letta la stanza, si apre la Scheda
  della sua postazione; senza postazione (o con una che il validatore
  scarta) la stanza resta all'ingresso e dice «‹nome› non ha una
  postazione: «Metti una postazione…» dal Catalogo.».
- **Navigazione**: viste salvate (Ingresso · Isometrica · Pianta · Core ·
  ogni postazione), «vai alla postazione di …» a voce, la vista
  «Pianta» ortografica per spostare con precisione.
- **Modifica**: un oggetto unico di aggancio (Maiusc per la libertà),
  spostamenti scritti in metri, «Allinea», «Riponi», «Recenti», «Prendi
  da qui», contagocce del colore, preset di luce della stanza, schiena al
  muro.
- **Catalogo**: preferiti, filtri che restano, `sourceId` + `version` con
  «Aggiorna le copie» che non tocca le copie modificate.
- **Istantanee** della stanza con «Torna a…».
- **Costo in vista**: «Vitali della stanza» (entità /64, triangoli /40k,
  ms per paint, postazioni /12, profilo) e il costo di ogni oggetto
  nella selezione e nel Catalogo; anteprima del costo all'importazione
  di un `.glb`, con una versione semplificata fatta all'importazione.
- **Ufficio**: «Non disturbare», una seconda stanza oltre le 12
  postazioni, una modalità «Esempio» etichettata per l'avvio e per le
  PNG, varianti inclusive dei corpi, la forma corta canonica di
  `BodySpec`, una guardia sui segni di forma diversa per ogni stato,
  parole inline sulle targhette piccole.
- **Disegno**: impostori per le teste, isolate oltre una soglia,
  suddivisione delle facce grandi se compaiono artefatti, BSP dello
  strato base solo come ultima risorsa.
- **Resta all'utente**: M5/R2/O8 (Flutter ≥ 3.47.1), M6 (apt), M7
  (modelli), la prova dal vivo di M3 su Qwen, push e merge.

## Fonti principali

- Pixel Agents: https://github.com/pablodelucca/pixel-agents
- Ufficio 3D su una 4090 (incerto): https://hackernoon.com/i-built-a-3d-office-where-local-ai-agents-share-one-rtx-4090
- Claude Office: https://cdn.jsdelivr.net/gh/paulrobello/claude-office@main/README.md
- AI Town: https://github.com/a16z-infra/ai-town/blob/main/ARCHITECTURE.md
- Generative Agents: https://arxiv.org/abs/2304.03442
- Cursor (esempi negativi): https://forum.cursor.com/t/glass-ui-session-bar-shows-working-dot-matrix-instead-of-orange-awaiting-confirmation-dot-when-a-subagent-needs-an-allow-confirm/164687
- GitHub Mission Control: https://github.blog/ai-and-ml/github-copilot/how-to-orchestrate-agents-using-mission-control/
- Gather, prestazioni: https://support.help.gather.town/articles/2155923390-performance-settings
- WorkAdventure, disegno saltato: https://thecodingmachine.io/energy-consumption-web-game-engine
- Virbela, prestazioni: https://support.virbela.com/en_US/application/managing-virbelas-performance
- Frame, budget: https://learn.framevr.io/tutorials/performance-optimization-any-device
- Horizon Workrooms chiuso: https://roadtovr.com/meta-horizon-workrooms-discontinued-2026/
- Roblox ChangeHistoryService: https://create.roblox.com/docs/reference/engine/classes/ChangeHistoryService
- Townscaper: https://www.gamedeveloper.com/game-platforms/how-townscaper-works-a-story-four-games-in-the-making
- Renderer di Filip Hracek: https://filiph.net/text/making-my-1970s-renderer-multi-threaded.html
- Prestazioni Flutter: https://docs.flutter.dev/perf/best-practices
- xeokit FastNav: https://xeokit.io/blog/smoother-navigation-with-fastnavplugin
- Godot, ottimizzare il 3D: https://docs.godotengine.org/en/stable/tutorials/performance/optimizing_3d_performance.html
- flutter_scene: https://pub.dev/packages/flutter_scene
- Ready Player Me, LOD: https://docs.readyplayer.me/ready-player-me/integration-guides/unity/optimize/avatar-configuration
- WCAG 1.4.1: https://www.w3.org/WAI/WCAG22/Understanding/use-of-color.html
