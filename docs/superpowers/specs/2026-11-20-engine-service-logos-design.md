# Loghi ufficiali dei servizi sui motori — design

Stato: approvato e costruito (2026-11-20), corretto dopo la revisione della
sera. Ramo `feat/engine-service-logos`, da `main` `90a51d91`; non unito a
`main`. Il piano approvato, con le idee scartate e il perché:
`docs/superpowers/plans/2026-11-20-engine-service-logos.md`.

## Perché

Il 2026-11-20, nel pomeriggio, l'utente ha chiesto per la scheda Motore delle
Impostazioni: «Qui nei motori devono esserci i loghi ufficiali dei servizi».
Il lama di Ollama per Ollama, il simbolo di DwarfStar per DS4, Qwen com'è
(«per Qwen va bene così») e, per Personalizzato, Claude, ChatGPT e Google:
«Metticene tutti e tre». Insieme, una rifinitura UX/UI della sezione.

La mattina (`2026-11-20-model-logos-everywhere-design.md`), dove l'app nomina
solo un motore, il logo era quello del modello che il motore fa girare: la
balena di DeepSeek su DS4, il logo del modello scelto su Ollama e su
Personalizzato. Questo design la sostituisce nella scheda Motore; il resto di
quella regola resta.

## Decisioni

- **Il motore mostra il suo servizio.** Dove la scheda nomina solo il motore,
  `EngineMark` disegna il logo ufficiale del suo servizio: nella testata
  della tessera (24 px), nella card del motore (40), nelle tappe
  dell'Instradamento (20) e nel menu del motore di riserva (16). Ollama il
  lama, DS4 il simbolo di DwarfStar, Qwen il logo di Qwen com'era (col
  distintivo huihui-ai da 24 px), Personalizzato Claude, ChatGPT e Google, in
  quest'ordine, in un segno solo.
- **Il modello tiene il suo autore.** Dovunque è scritto il nome di un
  modello, anche in «motore · modello» (chip e voci degli agenti in
  `agent_models_section.dart`, righe «Come risponde» in
  `model_params/profile_summary.dart`), il logo è `ModelMark`, con gli
  stessi pixel di prima. Le righe che il segno del motore rappresentava
  ricevono il logo del modello: «Modello» e «In memoria» delle tessere
  (13 px, al posto dell'icona, che resta se l'autore non è noto), la riga
  del modello della card (14) e quelle delle tappe (14). Senza, Mistral su
  Ollama o GLM su DS4 avrebbero perso il loro logo; la regola dell'utente (i
  loghi dei modelli ovunque compare un modello) resta una sola.
- **Un registro dei servizi a sé**: `enum ServiceLogo` in
  `lib/core/services/service_logo.dart`, non voci di `ModelMaker`, che dice
  chi ha fatto un modello e alimenta `modelBrandOf`. Un servizio non è
  l'autore di un modello, e i nomi del cloud restano senza logo (in Ollama un
  `claude-…` è un modello locale rinominato). ChatGPT e Google usano i file
  di `ModelMaker.openai` e `ModelMaker.google`: una fonte per immagine.
- **Una regola sola, in Dart puro**: `engineLogo(engine, {qwenGguf})` dà un
  `EngineLogo` sealed, `ServiceLogos(List<ServiceLogo>)` oppure
  `ModelBrandLogo(ModelBrand)`. Lo switch è esaustivo: chi aggiunge un
  `LocalAiBackend` deve sceglierne il logo. `engineBrand` non c'è più
  (`model_brand.dart`).
- **`EngineMark`** (`lib/features/settings/widgets/ai/engine_mark.dart`)
  **perde `model` e `fallback`** (un logo di servizio non chiede un modello
  e si disegna sempre; togliendo `model` il compilatore ha elencato ogni
  chiamata) e guadagna
  `static double widthOf(LocalAiBackend engine, {required double size})`,
  la larghezza vera che la testata misura. Solo Qwen, e solo da 24 px
  (`kModelLogoBadgeMinSize`), legge lo stato di Qwen
  (`qwenVramModelProvider`): nessun altro segno avvia una sonda.
- **Il segno di Personalizzato** (`ServiceMark`,
  `lib/core/widgets/service_mark.dart`): tre tessere intere sovrapposte,
  separate da un taglio trasparente invece che da un anello colorato. Vedi
  sotto.
- **Il margine di DwarfStar sta nel file.** Rispetto al `logo.svg` di
  upstream (`viewBox` `0 0 462 372`), tolto il gruppo `logotipo` e il
  `viewBox` portato a `-31.5 -106 524 524`, centrato sul simbolo (230,5;
  156); i tracciati sono intatti. Il simbolo occupa il 73–75 % della
  larghezza, con circa il 12,5 % di margine per lato, come gli avatar. Nero
  sulla tessera bianca, mai ricolorato: un marchio non si ritinge, e il nero
  sul bianco si legge nei due temi.
- **Una tessera per ogni logo**: `LogoTile`
  (`lib/core/widgets/logo_tile.dart`), spostata senza cambiamenti da
  `ModelLogo`, con la tessera bianca opaca arrotondata (raggio 22 % della
  grandezza) e l'iniziale di riserva (bianca su `HudTheme.violet`, al 45 %
  della grandezza). I raster con `Image.asset`, i file `.svg` con
  `SvgPicture.asset` (`excludeFromSemantics: true`, nessun segnaposto,
  nessun `colorFilter`): senza `excludeFromSemantics`, vector_graphics
  avvolge il disegno in `Semantics(image: true)`, che si fonde col nodo del
  pulsante della tessera. `ModelLogo` non cambia API.
- **La tessera resta com'era**: pallino, una riga di testata, la pillola, e il
  logo che si fa da parte quando taglierebbe il nome. Cambia la misura, che
  ora usa la larghezza vera del segno e la pillola su cui la testata si
  ferma, e gli spazi prima del nome e prima della pillola scendono a 6 e
  4 px (vedi «La testata»).
- **La testata di Personalizzato è alta come una con la pillola** (vedi «La
  testata»).
- **Il vetro delle impostazioni** sotto le tessere e «Come funziona», nei due
  temi (vedi «Tema chiaro»).
- **Introduzione nuova**: «Quattro motori: tre server su questa macchina e
  uno all'indirizzo che scrivi. Il motore decide dove vive il modello e
  quanto va veloce; la GPU ne regge uno grande per volta.» Con Claude,
  ChatGPT e Google su Personalizzato, «quattro server su questa macchina» si
  leggeva falso: Personalizzato è qualunque indirizzo.
- **Il trio è illustrativo e decorativo**: nessun suggerimento (tooltip),
  nessun testo nuovo. `EngineProfile._custom` resta «Un server compatibile
  con OpenAI, all'indirizzo che scrivi».
- **`pubspec.yaml` dichiara `assets/images/engine_logos/`**: una riga di
  asset, nessuna dipendenza nuova. Le cartelle degli asset non sono
  ricorsive: senza quella riga app e test mostrerebbero solo le iniziali, e
  nessuno lo direbbe. Un test carica e decodifica ogni logo.

## Il registro

`ServiceLogo` (`lib/core/services/service_logo.dart`), con fonte e data anche
nel doc dell'enum. `label` è il nome del servizio come lo scrive il servizio,
ed è anche l'iniziale di riserva; `asset` è il file nel bundle.

| Voce | Etichetta | File | Fonte | Data |
|---|---|---|---|---|
| `ollama` | Ollama | `engine_logos/ollama.png` | `https://github.com/ollama.png?size=200`, l'avatar GitHub di Ollama (il lama), PNG 200×200, tenuto com'era | 2026-11-20 |
| `dwarfStar` | DwarfStar | `engine_logos/dwarfstar.svg` | `logo.svg` di `github.com/antirez/ds4` al commit `cb51034` (2026-07-20; il README ne dà il merito a Salvatore Sanfilippo e Ben Gnomino). Tolto il logotipo (il gruppo `logotipo`), `viewBox` da `0 0 462 372` a `-31.5 -106 524 524`; tracciati intatti. ds4 è MIT (Copyright (c) 2026 The ds4.c authors): il file porta in testa, in un commento, fonte, modifiche e il testo del suo `LICENSE` a quel commit | 2026-11-20 |
| `claude` | Claude | `engine_logos/claude.png` | `https://claude.ai/apple-touch-icon.png`, l'icona di Claude del sito, PNG 180×180, tenuta com'era (SHA-256 del file: `7cc4dedd98fdb563e214fbf59994fdd03bb3e1c918a5f5035453253186489b89`) | 2026-11-20 |
| `chatGpt` | ChatGPT | `model_logos/openai.webp` | lo stesso file di `ModelMaker.openai` (il nodo di OpenAI) | 2026-11-20, coi loghi dei modelli |
| `google` | Google | `model_logos/google.webp` | lo stesso file di `ModelMaker.google` (la G) | 2026-11-20, coi loghi dei modelli |

I tre file nuovi stanno nel repo, in `assets/images/engine_logos/`. I loghi
sono marchi dei loro proprietari, usati solo per dire di quale servizio si
tratta, e mai ricolorati.

## Il segno di Personalizzato

`ServiceMark` disegna uno o più `ServiceLogo` come un segno solo. Ogni logo è
una tessera intera (`LogoTile`) della grandezza del segno; ognuna parte al
62 % di una tessera dopo la precedente (`ServiceMark.stepOf`), che quindi ne
copre il 38 %. Quello di mezzo, ChatGPT, è dipinto per ultimo: intero, sopra
gli altri due. Il suo nodo non regge un taglio, mentre la scintilla di Claude
e la G di Google si leggono anche col bordo interno coperto (revisione del
2026-11-20: con Claude sopra, a 24 px mancava il 41 % del nodo).

Al posto di un anello colorato, attorno alla tessera di sopra corre un taglio
trasparente del 6 % della grandezza, fra 1 e 2,5 px (`ServiceMark.cutOf`): la
tessera di sotto è ritagliata (`ClipPath`, regola pari-dispari) lungo il
quadrato arrotondato di quella di sopra, allargato del taglio. Lì si vede la
superficie sotto il segno, nei due temi; un anello di colore fisso (come
quello `HudTheme.panel` del distintivo) disegnerebbe un contorno scuro sulle
tessere del tema chiaro. Il raggio delle tessere è il 22 % della grandezza
(5,28 px a 24). Da destra a sinistra Claude sta a destra, ChatGPT resta in
mezzo e sopra, e il taglio lo segue. Il segno sta in una scatola fissa, così l'`IntrinsicHeight` delle
tessere ha misure esatte senza `LayoutBuilder`.

La larghezza di n loghi è grandezza + (n − 1) × passo
(`ServiceMark.widthOf`):

| Grandezza (px) | Passo | Taglio | Larghezza dei tre |
|---|---|---|---|
| 14 | 8,68 | 1,0 | 31,36 |
| 16 | 9,92 | 1,0 | 35,84 |
| 20 | 12,4 | 1,2 | 44,8 |
| 24 | 14,88 | 1,44 | 53,76 |
| 40 | 24,8 | 2,4 | 89,6 |

Si legge da 20 px: sotto, il nodo di ChatGPT diventa una macchia. L'app lo
disegna solo a 20, 24 e 40 px: una riserva non è mai Personalizzato, e il
menu della riserva è l'unico punto a 16. 14 e 16 stanno nella tabella perché
i test provano `widthOf` e `cutOf` anche lì.

Il trio è illustrativo: l'app non manda nessuna chiave API (`OllamaService`
non ha l'intestazione `Authorization`). I tre loghi dicono «servizi che
parlano questa API», non «collegato a loro». Per questo è decorativo
(`ExcludeSemantics`, nessun suggerimento): il nome del motore è sempre nel
testo accanto, e Orca legge le tessere come prima.

## Dove e quanto grande

| Punto | File | Segno | Grandezza |
|---|---|---|---|
| Tessere dei motori: testata, fra il pallino e il nome | `engine_picker.dart` | `EngineMark` | 24 |
| Card del motore: accanto al nome del motore | `runtime_hero_card.dart` | `EngineMark` | 40 |
| Instradamento: le due tappe, accanto al motore | `routing_section.dart` | `EngineMark` | 20 |
| Instradamento: voci del menu del motore di riserva | `routing_section.dart` | `EngineMark` | 16 |
| Tessere: righe «Modello» e «In memoria», al posto dell'icona | `engine_picker.dart` | `ModelMark`, nuovo | 13 |
| Card del motore: riga del modello sotto il nome | `runtime_hero_card.dart` | `ModelMark`, nuovo | 14 |
| Instradamento: riga del modello di una tappa (la principale; una riserva DS4 o Qwen; una riserva Ollama nomina il modello nel suo menu) | `routing_section.dart` | `ModelMark`, nuovo | 14 |

A 13 px il logo ha la grandezza dell'icona che sostituisce, e le etichette
restano allineate. Un nome vuoto o senza autore noto tiene l'icona (il
cervello in «Modello», la memoria in «In memoria»); nella card e nelle tappe
il cervello a 14 px, così il nome del modello parte sempre nello stesso
punto (senza niente, scivolava 20 px a sinistra al cambio di modello; la
riga «Riserva» tiene invece l'icona del percorso). Nessun distintivo a
queste grandezze, tutte sotto i 24 px.

Invariati: «Chi risponde» (14), i modelli per agente (16: chip e voci ora
usano `ModelMark` con gli stessi pixel, e un modello vuoto è quello del
motore, così Qwen tiene il logo di Qwen), «Come risponde» di Parametri del
modello (14), la chat.

## La testata

Una riga: pallino 16 · 8 · segno 24 · 6 · nome (14,5 px, w600, fino a due
righe) · 4 · pillola. I segni sono a 24 px e non crescono col testo. Il segno
si fa da parte quando costerebbe al nome una riga o la sua fine:
`_logoFitsInHeader` misura il nome alla larghezza che avrebbe accanto al
segno, `EngineMark.widthOf(engine, size: 24) + 6` (30 px per un logo, 59,76
per il trio), e a un pixel di meno per l'arrotondamento. Prima la misura
usava 32 px fissi, e il trio sarebbe finito accanto a un «Personalizzato»
tagliato. Lo spazio dopo il segno è quello fra icona ed etichetta delle
righe; con 8 e 6, come nel piano, il trio non stava a 1280 accanto a
«Spento» (revisione, 2026-11-20).

La pillola misurata è quella su cui la testata si ferma, non quella del
momento: la più larga fra «Acceso» e «Spento» (`_steadyPillWidth`), per ogni
motore che ne avrà una (tutti; Personalizzato solo in uso e con un
indirizzo). Misurata sulla pillola del momento, la testata decideva prima su
«Controllo…» (98 px: ogni visita a Motore parte da lì, perché
`enginesLiveProvider` è autoDispose) e poi su «Acceso»: fra circa 1280 e
1380 px il trio entrava alla prima risposta e il nome scivolava di 62 px, e
tornava indietro quando «Acceso» diventava il più largo «Spento»; il logo di
Qwen faceva lo stesso a 1280. Finché la sonda non risponde, la tessera tiene
vuoto lo spazio della pillola invece di dire «Controllo…», che dice già la
card del motore subito sotto: segno, nome e altezza restano dove sono quando
la pillola arriva.

Misurato coi font veri (Ubuntu, testo a 1,0, come nei PNG di revisione):

- Le quattro colonne partono da finestre di circa 1200 px (tessere di
  279 px). Sotto, in due colonne, le tessere sono larghe 350 px e il trio
  sta.
- Con Personalizzato in uso, nelle quattro colonne il trio si fa da parte
  sotto i 1266 px di finestra (tessera di 295,5 px), qualunque cosa dica la
  pillola; prima serviva 1280 con «Acceso» e 1282 con «Spento». Quando si fa
  da parte, la card del motore subito sotto mostra il trio a 40 px e la
  tappa principale a 20.
- A 1280, la larghezza dei PNG di revisione, il trio c'è con l'una e con
  l'altra pillola. Alla larghezza dell'utente (contenuto al tetto di
  1600 px, tessere di 379 px, come nel suo screenshot del 2026-11-20) c'è
  sempre.
- Personalizzato non in uso non ha pillola: il trio sta già a 1200 px. Il
  logo di Qwen in uso c'è da circa 1220 px.

Nel font dei test, dove ogni glifo è largo un em, i nomi sono più larghi:
`engine_picker_test.dart` vede il trio di Personalizzato in uso a 1800 px e
non a 1280.

Personalizzato è sondato solo quando è in uso, e fino ad allora non ha
pillola: la sua testata era più bassa delle altre, le sue righe partivano
2–4 px più in alto e si spostavano alla prima risposta della sonda. Ora,
senza pillola, la riga finisce con una scatola larga zero e alta come la
pillola (`_pillHeight`: un `TextPainter` di «Spento» a 11,5 px w600, nello
stile e nella scala del testo in uso, più 5 px sopra e 5 sotto). È larga
zero, così nome e trio tengono il loro spazio: una `StatusPill` invisibile
avrebbe tenuto anche la sua larghezza, circa 72 px, anche dove una pillola
non verrà mai. La riga ha la chiave `engine-tile-<motore>.header`.

## Tema chiaro

Le quattro tessere stanno sulla pagina, non in una card. Nel tema chiaro,
sul gradiente viola, il bianco al 3 % lasciava il loro testo fra 2 e 3:1, il
bordo corallo del motore in uso a 1,6:1 e l'introduzione (bianco al 60 %) a
2,6:1.

- Tessere e «Come funziona» hanno il vetro delle card: `HudTheme.panel` a
  `SettingsCard.panelAlphaOf(context)` (0,5 nello scuro, 0,8 nel chiaro). La
  tessera scelta aggiunge sopra `AppColors.brandCoral` all'8 %
  (`Color.alphaBlend`). Il bordo non cambia: corallo 1,5 px la scelta,
  bianco al 12 % 1 px le altre. «Come funziona» tiene il raggio di 10.
- L'introduzione prende `SettingsGroupHeader.descriptionColorOf`: bianco nel
  chiaro e bianco al 60 % nello scuro, come la riga sotto «MOTORE».
- Il testo di «non installato» è l'ambra schiarita del 20 % verso il bianco
  (`Color.lerp(HudTheme.amber, Colors.white, 0.2)`), sulla sua tinta ambra:
  `_Tag` ha `ink`, il colore del testo, che senza vale la tinta.

Sul vetro del tema chiaro il testo grigio è almeno a 5,2:1, il bordo corallo
a 3,4:1 (WCAG chiede 3:1 a ciò che dice lo stato di un controllo) e
«non installato» passa da 4,3:1 a 5,0:1. Nel tema scuro una tessera non
scelta si sposta di 2 o meno per canale; quella scelta va da (47,33,75) a
(53,37,78) dove il gradiente comincia, e fino a 10 dove finisce: era corallo
all'8 % sulla notte, ora sul vetro delle card. Il piano approvato diceva 6 o
meno per canale: i 4 in più aspettano la parola dell'utente, e il test la
tiene entro 10 (alla sua tessera +8 per canale). Le tessere diventano lo
stesso materiale delle card.

## Test

- `test/core/services/service_logo_test.dart` (nuovo): ogni logo è
  dichiarato, si carica ed è quadrato (l'SVG 524×524, i raster almeno 80 px,
  cioè 40 px a densità 2); ChatGPT e Google sono i file di `ModelMaker`; ogni
  logo è mostrato da qualche motore; `engineLogo` per ogni motore, col
  distintivo huihui-ai sul GGUF abliterated, e il GGUF che non cambia altro
  che Qwen.
- `test/core/widgets/logo_tile_test.dart` (nuovo): l'SVG disegnato da
  flutter_svg sulla tessera bianca, mai tinto (nessun `colorFilter`);
  l'iniziale se non si carica; il raster della grandezza chiesta; decorativo
  (nessuna etichetta, nessun nodo immagine).
- `test/core/widgets/service_mark_test.dart` (nuovo): un logo è una tessera
  più lo spazio; tre si sovrappongono al 38 %, quello di mezzo sopra,
  nell'ordine dato; il taglio lascia vedere la superficie, sotto Claude e
  sotto Google, nei due versi; due loghi: il secondo sopra; `widthOf` e `cutOf` a ogni grandezza della tabella;
  decorativo; da destra a sinistra Claude a destra.
  `test/support/find_service_mark.dart` trova un segno per loghi e
  grandezza, come `findModelLogo`.
- `engine_mark_test.dart` (riscritto): Ollama il lama, qualunque modello
  faccia girare; DS4 DwarfStar, non la balena; Personalizzato i tre in un
  segno (61,76 × 24 px col suo spazio); il distintivo di Qwen segue il GGUF;
  un segno piccolo di Qwen non sonda; nessun motore tranne Qwen legge lo
  stato di Qwen, neanche a 24 px; `widthOf` è la larghezza disegnata.
- `engine_picker_test.dart`, gruppo «i loghi dei servizi»: ogni tessera col
  logo del suo servizio, Qwen col suo; col testo doppio un segno che c'è
  tiene la sua grandezza (e almeno uno c'è); Personalizzato in uso col trio
  accanto al nome intero a 1800 px, e a 1280 nessun trio piuttosto che un
  nome tagliato; nella sua testata niente si muove quando la prima sonda
  risponde; in uso senza indirizzo, nessuno spazio per una pillola che non
  verrà; la testata di Personalizzato alta come una con la pillola, a 1,3;
  l'introduzione «tre server su questa macchina»; col trio disegnato,
  nessun nodo immagine e nessuna etichetta con Claude, ChatGPT o Google. Il
  caso affollato gira a
  1280 px e non a 1100: nel font dei test, a 1100 la sola pillola «Acceso»
  taglia già «Personalizzato», logo o no; a 1280 i 32 px fissi di prima
  avrebbero messo il trio accanto a un nome tagliato (rimettendo 32, il test
  fallisce). Gruppo «Modello» e «In memoria»: il logo del modello al posto
  del cervello; un modello senza autore noto tiene il cervello; «In memoria»
  col logo del modello caricato.
- `runtime_hero_card_test.dart`, gruppo «il logo del servizio; il modello
  nella sua riga»: un caso per motore; DS4 che tiene un altro modello
  (DwarfStar a 40, Z.ai a 14); la riga del modello parte nello stesso punto
  per ogni modello (il cervello per uno vuoto o senza autore noto);
  Personalizzato a 2,0 e 800 px senza overflow.
- `routing_section_test.dart`: ogni tappa col logo del suo motore, e quello
  del modello accanto al modello; la riga del modello di una tappa parte
  nello stesso punto per ogni modello; il menu della riserva coi loghi dei
  servizi, e senza Personalizzato (il trio mai a 16 px); Personalizzato
  principale col trio nella tappa, e nessun overflow a 2,0; una riserva DS4
  con DwarfStar sulla tappa e DeepSeek accanto al modello.
- `agent_models_section_test.dart`: un agente su Qwen senza modello salvato
  tiene il logo di Qwen sul chip (`_logoModel`).
- `settings_light_theme_contrast_test.dart`, «the engine tiles read on the
  page», nei due temi: nove testi a 4,5:1 o meglio, il bordo corallo a 3:1
  sulla sua tessera, e nel tema scuro una tessera com'era e quella in uso
  entro 10 per canale dal corallo sulla pagina. Il selettore sta
  185 px sotto la cima di una pagina 1280×1200, dove l'app disegna una
  scheda: nell'angolo in alto a sinistra, sull'indaco puro del gradiente,
  dove l'app non disegna schede, nessun inchiostro chiaro arriva a 4,5:1.
- `model_brand_test.dart`: via il gruppo di `engineBrand`.
- Passano senza modifiche: `model_logo_test`, `model_mark_test`,
  `model_params_section_test` e `settings_keyboard_test` (nessun fermo del
  Tab e nessun suggerimento nuovi).
- PNG di revisione (`settings_png_test.dart`, con `SETTINGS_PNG`): oltre a
  quelli di sempre, `settings_engine_custom_1280` e
  `settings_engine_custom_1280_light`, con Personalizzato in uso
  (`http://127.0.0.1:9000/v1`, `qwen3:32b`) e la sonda dei motori finta come
  la spia della card (Personalizzato acceso), così tessera, tappa e card
  dicono la stessa cosa.

## Non obiettivi

Fuori da qui, ognuno un lavoro a sé (una PR ciascuno), segnalati come
seguiti:

- I pallini dei motori della chat e la riga del motore nella barra laterale:
  sono fuori da «qui nei motori», e lì il modello è chi risponde. Restano col
  logo del modello; è una domanda aperta per l'utente.
- I glifi di «Ferma …» e dello scaricare un modello (`AppIcons.stop`, il
  quadrato): lo stesso quadrato sta nella card del motore,
  nell'Instradamento, in `LocalServerControls` e in «Modelli di Ollama».
- La parola «Scarica» per togliere un modello dalla memoria: la usano anche
  le pagine della macchina e il riassunto dei log.
- Il testo di Personalizzato (`EngineProfile._custom`).
- Il dialogo di arresto, che non dice dove passa la chat.
- Tessera e card allineate durante un avvio o un arresto.
