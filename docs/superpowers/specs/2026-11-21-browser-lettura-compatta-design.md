# Lettura compatta delle pagine — design

Data: 2026-11-21. Stato: **bozza, aspetta l'approvazione dell'utente.** Niente codice
dell'app prima del suo ok.

Origine: l'utente ha chiesto di capire se PinchTab
(`github.com/pinchtab/pinchtab`) migliorerebbe la gestione del browser. Dopo la
valutazione ha scelto la prova misurata («b»). La prova ha mostrato che il guadagno
sta nel **formato** con cui la pagina arriva al modello, non in PinchTab. Mentre era via,
ha lasciato detto di continuare lo sviluppo in autonomia: questa spec è la strada A,
cioè quel formato fatto in Dart sopra i motori di oggi. Le scelte segnate *(scelta mia)*
le ho prese io in sua assenza e sono raccolte in §12.

Il 2026-11-22 l'ha letta un revisore indipendente, con l'incarico di pianificarla senza
poter fare domande. Le sue correzioni sono dentro: il tetto vero del runner (§1, §7.3),
la mappa degli elementi che non cambia (§7.4), il test dal vivo (§9).

Spec madre: `2026-11-18-browser-integrato-design.md` (§6 «Strumento dell'agente»).

## 1. Il problema di oggi

Lo strumento `browser`, azione `read`, chiede la pagina al server MCP del motore scelto
(Playwright `browser_snapshot` o Chrome DevTools `take_snapshot`) e passa al modello il
testo così com'è, **tagliato alla cieca a 12.000 caratteri** (`kBrowserMaxChars` e
`browserOutput` in `lib/features/ai_assistant/services/browser_tool.dart`).

Poi il runner taglia di nuovo. Ogni turno di risultati sta in
`AgenticRunner.turnCap(maxContextChars)`, cioè `max(6.000, contextChars ÷ 4)`
(`agentic_runner.dart`). Il contesto vale 24.000 caratteri per DwarfStar, Ollama e
Personalizzato (`EngineTuning.kDefaultContextChars`) e 120.000 solo per Qwen
(`kQwenContextChars`). Quindi una `read` da sola arriva intera solo con Qwen; con gli
altri motori il modello ne vede circa **5.900 caratteri**. `_clipForContext` tiene
l'inizio e mette un segno in fondo («context limit: N more chars…»).

Il testo di Playwright è un albero YAML: ogni contenitore (`generic`, `row`, `cell`,
`list`…) ha la sua riga e il suo `[ref=…]`, ogni link si porta dietro una riga `/url:`,
quasi ogni riga ha `[cursor=pointer]`. Le pagine vere sono enormi (Wikipedia 650.140
caratteri, MDN 638.410, Amazon 276.124) e all'inizio ci sono soprattutto contenitori e
menu. Chrome DevTools è più asciutto, ma ogni riga porta `url="…"` e descrizioni lunghe.

Misura del 2026-11-21: Chrome 157 senza finestra, profilo usa e getta, le stesse otto
pagine per i due motori. Le letture vere, gli script e i risultati stanno fuori dal repo
(§9). «Controlli» = link, pulsanti, campi, caselle, schede e simili con un ref. Ogni
cella dà oggi → col formato compatto di §7 (simulato in JavaScript sulle stesse letture):

| pagina | Playwright, 12.000 | Playwright, 5.900 | DevTools, 12.000 | DevTools, 5.900 |
|---|---|---|---|---|
| Wikipedia (Firenze) | 66 → 228 | 39 → 151 | 91 → 224 | 50 → 147 |
| GitHub (repo) | 47 → 117 | 26 → 106 | 64 → 156 | 43 → 116 |
| Hacker News | 52 → 223 | 26 → 186 | 101 → 229 | 49 → 190 |
| ANSA | 79 → 300 | 37 → 202 | 120 → 307 | 81 → 209 |
| MDN (`<input>`) | 49 → 192 | 31 → 135 | 65 → 193 | 43 → 116 |
| Amazon.it (ricerca) | 43 → 270 | 11 → 130 | 107 → 212 | 35 → 118 |
| DuckDuckGo HTML | 2 → 2 | 2 → 2 | 2 → 2 | 2 → 2 |
| Trenitalia | 43 → 89 | 26 → 54 | 65 → 92 | 47 → 92 |

Oltre ai controlli, il formato compatto porta anche **il testo della pagina** (prezzi,
paragrafi, risultati): da 4 a 342 righe a 12.000 caratteri, da 4 a 111 a 5.900. Sulle
quattro pagine con un landmark `main`, il contenuto principale comincia entro 1.370
caratteri.

## 2. Obiettivi

- **O1.** Nello spazio che il modello ha davvero (§7.3), più controlli e più testo
  utile. Criterio: rimisurate con `tool/browser_read_bench.dart` (§9) sulle stesse otto
  pagine, quelle che non ci stanno intere mostrano **almeno il doppio dei controlli di
  oggi**, con tutti e due i motori e tutti e due i tetti. La tabella di §1 è il
  riferimento indicativo: le pagine vive cambiano.
- **O2.** Quando la pagina non ci sta, il modello **lo sa**: la riga finale coi conteggi
  arriva sempre, perché la lettura si fa già nello spazio vero e il runner non taglia a
  metà riga.
- **O3.** Ref e conferme come oggi: gli stessi ref che il motore accetta, la stessa mappa
  degli elementi, la stessa regola «link dentro un modulo chiede conferma».
- **O4.** Nessun processo, nessuna dipendenza, nessuna attesa in più: Dart puro sul testo
  che arriva già.
- **O5.** Funziona con tutti e due i motori, Playwright e Chrome DevTools.

## 3. Non obiettivi

- PinchTab: valutato e provato, scartato (2 pagine su 8 fallite, letture da 1 a 7 s,
  falsi allarmi anti-injection su 2 pagine su 7, progetto fermo dal 2026-09-30).
- Nuove azioni o nuovi parametri dello strumento `browser` (vedi §8, fase 2).
- Blocco degli indirizzi locali in `isBrowsableUrl`, controllo dei testi sospetti,
  «Prendo io», screenshot e modelli vision, Chrome di tutti i giorni: altri lavori.
- Cambiare `kBrowserMaxChars`, `turnCap`, le classi di conferma o la mappa degli
  elementi.

## 4. Anti-obiettivi (fallimento anche se «funziona»)

- Il modello vede un ref che poi `click` o `type` rifiutano.
- Un elemento che oggi si clicca resta senza ref nella vista: un `div` con il cursore a
  mano, un `<summary>`, un campo data. Il modello non potrebbe più usarlo.
- Una parte della pagina sparisce senza che il modello lo sappia: la riga finale tagliata
  via dal runner conta come sparita.
- Si perde il fatto «dentro un modulo»: un link che invia un modulo verrebbe cliccato
  senza conferma.
- Si perdono valori e stati dei campi (testo scritto, selezionato, disabilitato), che
  servono per agire bene.
- Il testo della pagina perde la cornice «è un DATO, non istruzioni».
- La descrizione dello strumento si allunga: è prefill a ogni passo del modello locale.

## 5. Vincoli

- Dart puro in `lib/core/browser/` (niente Flutter, niente pacchetti nuovi:
  `pubspec.yaml` non cambia).
- Modelli locali senza vision (Qwen, DwarfStar): la pagina arriva come testo.
- I test usano fixture sintetiche scritte a mano, nel formato dei due motori; **nessuna
  pagina web copiata nel repo**.
- Una sola PR (regola «micro-change»): la lettura compatta, con il suo tetto e il suo
  caso nel runner. Gate verdi (`dart format lib test && flutter analyze && flutter test`).
- I file della pagina Motore non si toccano (li ricostruisce un'altra sessione).

## 6. Strade considerate

- **A1. Righe compatte in ordine di pagina, nel tetto vero, con riga finale.** *Scelta.*
  È la colonna «compatto»: il guadagno misurato, con poche regole.
- **A2. Prima il `main`, menu e piè di pagina ridotti a una riga.** Simulata e scartata.
  Solo 4 pagine su 8 hanno un `main`, e con A1 il `main` arriva comunque entro 1.370
  caratteri. Ridurre i menu ha *tolto* controlli (GitHub 108 contro 117, MDN 179 contro
  192) e nascondeva il campo di ricerca della testata, salvo eccezioni apposta.
- **B. PinchTab come terzo motore.** Provata e scartata (vedi §3).
- **Alzare i tetti e tenere lo YAML.** Scartata: più token a ogni passo, che per il modello
  locale sono prefill pagato ogni volta.
- **Opzioni di Playwright** (`--snapshot-mode`, `browser_snapshot` con `target`): nella
  0.0.83 non c'è un filtro «solo controlli» né un tetto, e `target` vuole un ref che il
  modello non ha ancora. Scartate per la fase 1; `target` può servire alla fase 2.

## 7. Il disegno (A1)

### 7.1 Dove sta

- **Nuovo** `lib/core/browser/compact_page.dart`, Dart puro. Contiene un parser per
  formato (righe YAML di Playwright, righe `uid=` di Chrome DevTools), che produce una
  lista piatta di nodi con profondità, ruolo, nome, ref, attributi e testo. Contiene
  anche un renderer, che ne fa le righe compatte entro un tetto dato.
- `parseSnapshotElements` (`browser_interaction.dart`) oggi rilegge le righe da sé:
  deve usare **lo stesso parser**, così mappa e righe mostrate non possono divergere. Il
  suo risultato resta identico a oggi (§7.4). Se spostarla in `core/browser` o farla
  chiamare il parser nuovo lo decide il builder.
- `runBrowserTool` (`browser_tool.dart`), azione `read`: dal testo del motore →
  `compactPage(...)` nel tetto di §7.3 → cornice di `browserOutput`.
- `agentic_runner.dart`: un caso `ToolType.browser` in `_clipForContext` (§7.3).

### 7.2 Le righe

Un estratto (Amazon, dalla simulazione a 12.000 caratteri). Le righe sono scelte qua e
là: l'uscita intera ne ha circa 500, e la riga finale è quella vera.

```
Pagina: Amazon.it : raspberry pi 5
URL: https://www.amazon.it/s?k=raspberry+pi+5
[search f93e82]
f93e89 combobox "Select the department you want to search in"
f93e92 searchbox "Search Amazon.it" = "raspberry pi 5"
f93e96 button "Go"
## 1-48 of over 10,000 results for "raspberry pi 5"
f93e624 button "4.4 out of 5 stars, rating details"
f93e628 link "14 ratings"
f93e633 link "€184.90"
FREE delivery Thu 26 Nov
f93e662 button "Add to basket"
[… pagina tagliata: non mostrati 244 controlli, 130 righe di testo, 28 titoli]
```

- **Testata**: `Pagina: <titolo>` e `URL: <url>`. Playwright li dà nelle righe
  `- Page Title:` / `- Page URL:`. Chrome DevTools li dà nel nodo `RootWebArea "<titolo>"
  url="…"` sotto `## Latest page snapshot`.
- **Landmark** (`main`, `navigation`, `banner`, `contentinfo`, `complementary`, `search`,
  `form`, `dialog`, `alertdialog`): una riga `[ruolo "nome" ref]`. Dicono al modello dove
  si trova, e `form` rende visibile il «dentro un modulo».
- **Con ref** (riga `ref ruolo "nome"`), tutto quello che si clicca o si compila:
  - i ruoli di controllo: link, button, textbox, searchbox, combobox, checkbox, radio,
    menuitem*, tab, option, switch, slider, spinbutton, treeitem, listbox. Per Chrome
    DevTools anche i suoi nomi `DisclosureTriangle` (il `<summary>`), `DateTime`, `Date`,
    `InputTime` e `ColorWell`;
  - con Playwright, ogni nodo con `[cursor=pointer]` che non sta dentro un controllo (il
    `div` cliccabile: nelle otto letture ci sono 44 `generic` col cursore a mano);
  - con Chrome DevTools, ogni nodo con l'attributo `clickable` o `focusable`.
  - Per i campi si aggiunge ` = "valore"`: Playwright lo mette dopo i due punti,
    DevTools in `value="…"`. Poi si aggiungono gli stati presenti fra `[checked]`,
    `[disabled]`, `[selected]`, `[expanded]` e `[pressed]`. Il nome si taglia a 100
    caratteri, il valore a 80. Un controllo senza nome prende quello del primo `img` (o
    `image`) con alt, o del primo testo sotto di lui.
- **Titolo**: `#` ripetuto quante volte dice il livello (`[level=N]` o `level="N"`), poi
  il testo (120 caratteri).
- **Testo**, senza ref *(scelta mia, §12)*. È una riga per nodo di testo: Playwright
  `- text:` e il testo dopo i due punti di `paragraph`, `generic`, `cell`, `listitem`…;
  Chrome DevTools le righe `uid=… "…"` senza ruolo. Spazi compressi, 200 caratteri al
  massimo. La riga si salta in tre casi: non ha lettere né cifre (i `:` `(` `)` di
  Wikipedia), ripete la riga prima, o sta sotto un controllo (è già il suo nome).
- **Non compaiono**: gli URL dei link (`/url:`, `url="…"`) *(scelta mia, §12)*, i
  contenitori senza testo, `[cursor=pointer]` come attributo, le immagini (salvo come nome
  di un controllo), i nodi `[aria-hidden]` di Playwright. Le virgolette con la barra
  (`\"`) dei nomi si mostrano senza barra.

### 7.3 Tetto e riga finale

- Il tetto della lettura è lo spazio che il runner dà a un risultato quando è da solo nel
  turno: `min(kBrowserMaxChars, turnCap(maxContextChars) − testata e piede del turno −
  prefisso "[OK] ")`. Da questo si tolgono la cornice di `browserOutput` e una riserva
  per la riga finale. Con Qwen il risultato resta 12.000; con un contesto da 24.000 sono
  circa 5.900.
- Il valore deve arrivare a `runBrowserTool`. Come ci arriva lo decide il builder. Per
  esempio una funzione `readBudget` in `BrowserSession`, impostata da
  `ai_chat_controller.dart`, che costruisce sia la sessione del browser sia il runner. Il
  tetto si legge a ogni `read`, perché il motore può cambiare fra un passo e l'altro.
- Le righe vanno in ordine di pagina finché ci stanno. Se qualcosa resta fuori, l'ultima
  riga lo conta per tipo, saltando i tipi a zero: `[… pagina tagliata: non mostrati N
  controlli, M campi, K righe di testo, H titoli]`. Se ci sta tutto, nessuna riga finale.
- Se nello stesso passo altri risultati dividono il turno, il runner può ancora tagliare.
  Il caso `ToolType.browser` in `_clipForContext` usa `clipAtLineEnd` (già in
  `code_map_text.dart`, come per `code_map`): solo righe intere, col suggerimento di
  ripetere la `read` da sola. Lì la riga finale si perde, ma resta il segno del runner.
- Il «[pagina troncata]» di oggi non serve più per `read`; `browserOutput` lo tiene per
  gli altri risultati.

### 7.4 Ref e conferme

- **La mappa degli elementi non cambia** (`BrowserSession.rememberElements` con
  `parseSnapshotElements`). Contiene, come oggi, ogni riga con un ref dell'albero intero:
  con Chrome DevTools anche i nodi di testo (`browser_interaction_test.dart` lo verifica).
  Quindi `inForm` resta giusto anche per elementi lontani dal loro `form`. Un ref che il
  taglio ha lasciato fuori funziona come oggi, ma il modello non lo conosce.
- Ogni ref mostrato è nella mappa, perché righe e mappa nascono dallo stesso parsing.
- `clickNeedsConfirmation`, il blocco in plan mode e `CapabilityClass.network` non
  cambiano.

### 7.5 Cosa non cambia

`open`, `back`, `tabs`, `switch`, `click` e `type` restituiscono quello di oggi. Lo
schema dello strumento (`agent_tool_schemas.dart`) resta identico.

## 8. Fase 2 (non in questa PR)

Solo se l'uso vero mostra che la riga finale scatta spesso: `read` con `find` (le righe
che contengono un testo, col loro landmark) e con `ref` (solo la sezione di quel
landmark). Tutti e due si calcolano in Dart sulla lettura intera. Cambia lo schema dello
strumento, quindi serve una sua spec breve e l'ok dell'utente.

## 9. Test e misure

- `test/core/browser/compact_page_test.dart`, con fixture sintetiche per tutti e due i
  formati. Casi da coprire:
  - una riga di controllo con valore e stati;
  - un controllo senza nome;
  - il `div` con `[cursor=pointer]` e il nodo DevTools `clickable` o `focusable`;
  - `DisclosureTriangle` e i campi data;
  - i livelli dei titoli e i landmark;
  - il testo saltato: punteggiatura, doppioni, testo dentro un controllo;
  - il taglio con la riga finale e i conteggi, e nessuna riga finale quando ci sta tutto;
  - il rispetto di tetti diversi (12.000 e 5.900);
  - i nomi lunghi e le virgolette con la barra;
  - una lettura vuota o rovinata: solo la testata e una riga che lo dice, mai
    un'eccezione.
- Proprietà su ogni fixture: ogni ref nel testo mostrato è una chiave della mappa, e la
  mappa è identica a quella di oggi per la stessa lettura.
- `inForm`: un link dentro un `form`, anche dopo il taglio, chiede ancora conferma.
- Runner: un risultato `browser` tagliato da `_clipForContext` finisce a fine riga.
- `browser_tool_test.dart` e `browser_interaction_test.dart` restano verdi, con le attese
  di `read` aggiornate.
- **Test dal vivo da aggiornare** (fuori dal gate, quindi si romperebbe senza avvisare):
  `test/live/browser_live_check_test.dart` cerca i ref con `link "…" \[ref=(\w+)\]` e
  `button "…" \[ref=(\w+)\]` (righe 153–155 e 179–181). Deve leggerli nel formato
  compatto, `(\w+) link "…"`. Va fatto girare (`BROWSER_LIVE=1 flutter test
  test/live/browser_live_check_test.dart`) prima del merge.
- Misura a mano, fuori dal gate: `tool/browser_read_bench.dart` legge una cartella di
  letture salvate dei due motori. Per ogni pagina e per tutti e due i tetti stampa i
  controlli e le righe di testo mostrati oggi e col formato compatto. Le letture del
  2026-11-21 (16 file, con gli script della prova e i risultati) sono nell'archivio
  `browser-reads-2026-11-21.tar.gz`, nella cartella delle note condivise delle sessioni
  (`~/.config/Claude/side-session-notes/local_43fc17a2-7f2f-4c7a-bbb7-76403855303d/`).
  Restano fuori dal repo perché sono pagine web di altri.

## 10. Lasciato al builder

- Le espressioni regolari esatte dei due formati (gli esempi sopra vengono dalle letture
  vere di Playwright MCP 0.0.83 e Chrome DevTools MCP 1.13.0, nell'archivio di §9).
- Come condividere il parser con `parseSnapshotElements`, come arriva il tetto a
  `runBrowserTool`, i nomi di classi e funzioni.
- Le `option` senza ref di Playwright (proposta: saltarle; il campo mostra già il valore).
- Il testo da dare quando il motore restituisce un errore invece della pagina.

## 11. Fuori da questa spec, trovati per strada

- `chrome-devtools-mcp` 1.13.0 controlla su npm una volta al giorno se c'è una versione
  nuova. Si spegne con `CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS` (proposto come lavoro a
  parte).
- Playwright scrive la pagina dopo ogni clic in `~/.brainiac/browser/.out/`, e nessuno la
  pulisce (oggi 7 file, 144 kB).
- `isBrowsableUrl` accetta anche `127.0.0.1` e la rete locale: decidere con l'utente se
  l'agente può aprire i server di sviluppo dei suoi progetti.

## 12. Da confermare con l'utente

Sono le scelte prese senza di lui. Approvare la spec vuol dire accettarle, o cambiarle
qui.

- **D1. Niente URL dei link.** Il modello clicca il ref. Gli URL costano molto: sulle
  letture del 2026-11-21 aggiungerebbero il 76 % al formato compatto di Wikipedia, il
  93 % a Hacker News, e su Amazon più di cinque volte il resto (127.336 caratteri di URL
  contro 22.555). Contro: per sapere dove porta un link deve cliccarlo.
- **D2. Le righe di testo non mostrano il ref.** Con Chrome DevTools un testo cliccabile
  che non porta `clickable` né `focusable` resta nella mappa ma senza ref nella vista, e
  il modello non lo clicca. Mostrarli costerebbe circa 7 caratteri per riga di testo.
- **D3. La fase 2 (`find` e `ref`)** arriva solo dopo l'uso vero, con una sua spec.
- **Ritirata:** la mia prima idea di tenere nella mappa solo i ref mostrati. Il revisore
  ha mostrato che avrebbe reso non cliccabili elementi che oggi si cliccano, e che il
  taglio del runner l'avrebbe resa incoerente.

## 13. Note dell'implementazione (2026-11-22)

Scostamenti decisi costruendo, dopo sette revisioni avversarie del ramo e
una verifica indipendente della sessione di coordinamento.
Il registro completo sta nei messaggi di consegna.

- **Tetto con un contesto da 24.000: 5.667 caratteri**, non «circa 5.900».
  `AgenticRunner.soloResultRoom` toglie anche le note che possono stare in coda
  al turno (`turnNotesReserve`), così la riga finale arriva sempre (O2). Il
  tetto si fissa per runner, con lo stesso contesto del suo taglio: dopo un
  passaggio alla riserva a metà run (da Qwen a DwarfStar) una lettura può
  superare lo spazio del motore nuovo, e il ritentativo per overflow la taglia.
  Limite noto.
- **Chrome DevTools si legge dal suo albero JSON**: il server parte con
  `--experimental-structured-content` e restituisce anche
  `structuredContent.snapshot`. Lì un nome con virgolette o a capo resta un nome:
  una pagina non può fingere una riga `uid=`, chiudere un modulo prima del tempo
  o mettere un URL falso nella testata. Senza albero si legge il testo, ma ogni
  elemento è dubbio e ogni clic chiede conferma.
- **Playwright**: parte con `--no-webmcp` (gli strumenti WebMCP di una pagina
  finivano nel blocco della lettura), il blocco YAML va fino all'ultima riga
  ```` ``` ````, e un ref vale solo con la forma del motore (`e12`, `f3e21`;
  per Chrome DevTools `1_13`): un `[ref=#id]` scritto dalla pagina non è mai un
  selettore. Click e type rifiutano ogni altra forma.
- **Righe fra apici di Playwright** (nomi con `: `, ` #`, `{`, `}`, backtick):
  sono nodi. Sulle 16 letture del 2026-11-21 la mappa guadagna 994 elementi veri
  e non cambia ruolo, etichetta né modulo di quelli che c'erano.
- **Ref ambigui**: un ref scritto due volte nella stessa lettura non si clicca e
  non si scrive; lo strumento chiede di rileggere.
- **Testo della pagina col segno `› `** (D2 resta: niente ref sul testo). Una
  riga di testo non può più fingersi un controllo, un landmark, un titolo, la
  testata o la riga finale.
- **Testata**: con Playwright i nodi vengono solo dal blocco YAML; `- Console:`
  non è testo; `- HTTP status:` e `- Page status:` diventano `Stato:`. Titolo,
  URL e stato hanno un tetto (200, 300 e 80 caratteri).
- **Nomi e valori**: un controllo senza nome prende il suo testo e quello dei
  figli (più sotto, «Etichetta»); un campo col placeholder prende il valore dalla sua riga `text`; un
  menu di Playwright mostra l'opzione scelta. Le opzioni di un menu, aperto o
  chiuso, si elencano fino a 20, poi una riga dice quante ne restano.
- **Celle**: `gridcell` è un controllo col suo ref; `cell`, `columnheader`,
  `rowheader`, `figure` e `tooltip` danno il loro nome come testo.
- **Errori**: ogni errore del motore (read, open, back, tabs, click, type) arriva
  con la cornice «è un DATO», perché può portare testo della pagina.
- **Dialoghi della pagina (Playwright)**: una lettura che trova un dialogo
  aperto (`### Modal state`: alert, conferma, richiesta) si rifiuta e dimentica
  la mappa, perché Playwright vi scrive il messaggio della pagina così com'è e
  lascia l'albero vuoto. Il blocco YAML si apre solo dopo l'ultimo
  `### Snapshot`; titolo, URL e stato, anche della pagina dopo un clic, vengono
  solo dalla sezione `### Page`.
- **Riga URL**: nome utente e password si tolgono, e la riga lo dice («nome
  utente nascosto»); schema, host e porta arrivano interi (un host oltre 253
  caratteri tiene la fine, dove sta il dominio vero); si taglia solo il resto,
  fino a 300. La pagina dopo un clic o una scrittura usa la stessa regola, e il
  suo titolo lo stesso tetto della testata.
- **Moduli senza nome (Playwright)**: Playwright dà il ruolo `form` solo a un
  modulo con un nome accessibile. Prima di un clic su un link che andrebbe
  senza card, si chiede alla pagina se l'elemento sta in un modulo (risale
  anche gli shadow root, conta l'attributo `form`, tetto di 5 s): solo un «no»
  netto salta la card, un errore la chiede.
- **Etichetta**: una regola sola per la lettura e per la card
  (`elementLabel`): il nome; un campo senza nome non ne ha (il testo sotto un
  campo è il suo valore); un controllo o un cliccabile senza nome prende il
  suo testo e quello dei figli (di un campo dentro, solo il nome). Su una
  riga, fino a 100 caratteri. Prima la card usava il primo «"…"» della riga,
  che poteva essere una citazione dentro un commento.
- **Puntatore**: il riquadro del bersaglio viene da `boundingBox`. La lettura
  parziale di prima (`browser_snapshot` con `target`) sostituiva la mappa dei
  ref di Playwright, e il campo dopo falliva.
- **Riquadri (iframe)**: si riconoscono solo dalla struttura. Il prefisso
  `f3…` dei ref di Playwright non vuol dire riquadro: anche il documento
  principale lo prende a ogni navigazione. La lettura ha una riga `[iframe …]`
  e ogni controllo dentro porta `[iframe host]`. Ogni clic dentro un riquadro
  chiede, anche su un link, e la card dice di chi è (Playwright legge l'host
  al clic da `ownerFrame().url()`, Chrome DevTools dall'albero).
- **Password**: Playwright chiede alla pagina quali `textbox` sono password e
  ne toglie il valore (`••••`). Lo stesso vale per i pallini di Chrome
  DevTools e per un campo col nome da password. `type` non scrive in una
  password (spec 2026-11-18, §4).
- **Scrittura**: chiedono Invio (`submit`), un campo dentro un riquadro e la
  scelta in un menu a tendina o in un cursore; la card mostra il testo. Caselle,
  radio, interruttori e voci di menu si cambiano con click, che chiede. Un
  campo semplice della pagina non chiede.
- **Link senza indirizzo**: un link senza indirizzo, o con `javascript:`, è un
  controllo e il suo clic chiede; un'ancora `#…` no. Il controllo del modulo
  di Playwright risale anche gli slot.
- **open, back, tabs**: rispondono con righe compatte (titolo e URL come nella
  testata), mai col testo del motore. Il testo di un dialogo aperto non arriva
  al modello, nemmeno negli errori: un messaggio fisso chiede alla persona di
  chiuderlo, o `switch` se non se ne vede nessuno.
- **Righe di pagina**: non vengono mai da una risposta senza sezione Page.
  Playwright la scrive solo quando titolo o indirizzo cambiano; allora li si
  chiede al motore in JSON (`[page.url(), await page.title()]`). Il testo del
  motore si legge riga per riga su `\n`, con `\r`, U+0085, U+2028 e U+2029
  fatti spazi, perché le espressioni regolari di Dart li prendono per fine
  riga e un titolo li conserva. Su Chrome DevTools la scheda selezionata e
  l'elenco vengono da `structuredContent.pages`.
- **Controllo delle password**: tutti i campi insieme, con un tetto di 1,5 s.
  Un campo senza verdetto si copre come una password, e prima di scriverci
  lo si verifica; se il controllo fallisce si copre tutto. Così una
  pubblicità che rifà i suoi campi non lo fa più scadere. Chrome DevTools,
  con gli script accesi, verifica il campo prima di scrivere.
- **Scrittura, quinto giro**: su Chrome DevTools un a capo nel testo è Invio
  e chiede, perché quel motore scrive un tasto alla volta. `type` si usa solo
  sui ruoli di campo; `generic` resta per il `contenteditable` delle chat.
  La card mostra tutto il testo, fino a 1.000 caratteri con gli a capo.
- **Riquadri, quinto giro**: nella lettura `[/iframe]` chiude il riquadro,
  così il suo testo non sembra della pagina.
- **Campi segreti, sesto giro**: un campo senza verdetto si copre anche senza
  ref (Playwright non lo dà ai campi che non ricevono il puntatore, come un
  modulo grigio o una pagina sotto una modale). Il controllo vale per ogni
  ruolo di campo. È segreto un `type=password`, un `autocomplete` da password
  o da codice usa e getta, o un campo con `-webkit-text-security`.
- **Chrome DevTools, clic**: il motore clicca al centro senza guardare cosa
  c'è sopra. Con gli script, `elementFromPoint` deve dare l'elemento, prima
  della card e di nuovo prima del clic; un elemento coperto non si clicca.
  Senza script, o dentro un riquadro, il punto non è verificato: il clic
  chiede, e la card lo dice.
- **Chrome DevTools, scrittura**: con gli script il valore va in un colpo,
  senza un tasto alla volta, perciò un riquadro che si prende il fuoco non
  riceve il testo. Ciò che non è un campo di testo si rifiuta. Senza script
  la scrittura chiede se la pagina ha riquadri (la card ne dice gli host),
  rifiuta «true» e «false», e poi rilegge il campo. Un Invio dato con un a
  capo fa dimenticare la mappa.
- **Card e schede, sesto giro**: etichette, righe e testo perdono i controlli
  di direzione (U+202E e simili), e le virgolette di un'etichetta non
  chiudono quelle della card. La card di una scrittura in un riquadro dice
  l'host. Su Playwright le schede si chiedono in JSON, perché Chrome lascia
  `[ ] ( )` nel percorso di un indirizzo.
- **Verifica indipendente**: su Chrome DevTools ogni `evaluate_script`
  dello strumento rifiuta i dialoghi della pagina (`dialogAction: dismiss`),
  perché il motore li accetterebbe da solo. Dopo un clic non gira nessuno
  script (undicesimo giro), e un dialogo resta alla persona. Il testo
  scritto non sta mai nel titolo della card, che arriva anche al telefono,
  ma solo nel dettaglio. Il modello «Browser (Playwright)» delle impostazioni
  parte con `--no-webmcp`.
- **Settimo giro**:
  - Su Chrome DevTools il controllo del punto è l'ultima chiamata prima del
    clic, dopo il puntatore, e gli script non aspettano che la pagina stia
    ferma.
  - Senza script ogni scrittura chiede, perché la lettura non vede i
    riquadri nascosti o arrivati dopo.
  - Numero, scadenza e CVC della carta (`autocomplete cc-*`, e i loro nomi)
    sono segreti.
  - Chrome DevTools con gli script controlla nel DOM i campi della lettura,
    un riquadro per volta.
  - Playwright scrive il valore in un colpo dentro la pagina
    (`locator.evaluate`) invece di `fill`, il cui testo andava a chi aveva il
    fuoco. Lo stesso script riconosce dal DOM un menu o un cursore, che
    chiedono come scelte anche se la pagina li chiama textbox.
- **Ottavo giro**:
  - Su Playwright vale solo una risposta che comincia con `### Result` e
    senza `### Modal state`. Un dialogo aperto durante il controllo dei
    campi rifiuta la lettura, perché il suo testo poteva fingere il verdetto
    e mostrare password, codici e carte.
  - L'Invio approvato parte dentro la pagina, nello stesso script che
    scrive, e non va più a chi ha il fuoco, come una pubblicità che se lo
    riprende. Vale per Playwright e per Chrome DevTools con gli script; su
    Chrome DevTools senza script l'Invio resta un `press_key`, e lì ogni
    scrittura chiede alla persona.
  - Un campo che riformatta il testo (spazi, maiuscole) conta come scritto.
    Se il valore resta diverso, la risposta dice «Testo cambiato», non «Non
    scritto». Un'opzione si sceglie solo per il nome visibile; due opzioni
    con lo stesso nome non si scelgono.
  - Su Chrome DevTools l'errore `A dialog is open (` conta come dialogo e
    dà il messaggio fisso, senza il testo della pagina.
  - Sono segreti anche «Numero di carta», «N. carta», «CVC2», «Codice di
    verifica», «Codice ricevuto via SMS» e simili. Nel DOM contano anche
    `name` e `id` (carta, CVC, codice usa e getta, OTP, PIN, PAN), e
    `autocomplete` vale in maiuscolo come in minuscolo.
  - Nella lettura le virgolette di un nome diventano apostrofi, e le
    parentesi quadre del nome di un landmark o di un riquadro diventano
    tonde. Un nome non può disegnare un `[/iframe]` né chiudere le sue
    virgolette.
- **Numero per chiamata** (DEV B+, dopo l'ottavo giro): ogni script di cui
  lo strumento legge il valore restituisce `[numero, valore]`, con un numero
  casuale di 128 bit nuovo a ogni chiamata. Vale per il controllo dei campi
  segreti, del modulo e del punto, l'indirizzo del riquadro, la scrittura,
  il centro per il puntatore, la pagina e le schede. Una risposta senza lo
  stesso numero conta come nessuna risposta: i campi restano coperti, il
  clic chiede, la scrittura non si dice fatta. Su Playwright il numero sta
  solo nel codice che gira nel motore, mai in una funzione mandata alla
  pagina. Su Chrome DevTools lo vede solo il documento dove lo script gira,
  che risponde comunque per sé, e vale solo il blocco ```json col numero.
- **Nono giro**:
  - L'invio fa come un Invio vero: i tasti sul campo e, se la pagina non li
    ferma, il clic sul pulsante predefinito del modulo, coi gestori e la
    validazione del sito. Prima `requestSubmit` saltava il clic, e un login
    che lavora nel clic del pulsante finiva in un GET con la password
    nell'indirizzo. Un pulsante disattivato non invia («blocked»). Senza
    pulsante invia solo un modulo con un campo di testo («nobutton»). In
    un'area di testo Invio non invia. La risposta dice «invio chiesto al
    modulo»: se parte, lo decide il sito.
  - Su Playwright un risultato col nonce della chiamata conta anche se dopo
    si apre un dialogo, e la risposta aggiunge la nota sul dialogo. Senza
    risultato, dopo un invio o con un dialogo, l'esito non si sa: mai
    «riprova», la persona controlla in Chrome, e la mappa si dimentica.
    Prima un «riprova» aveva fatto partire lo stesso bonifico tre volte.
  - Su Chrome DevTools l'invio parte nella pagina 600 ms dopo lo script
    (decimo giro). Il motore chiude da solo ogni dialogo mentre lo script
    gira e per un attimo dopo, e una conferma dopo un `await`, un avviso
    dopo la chiamata AJAX o un `beforeunload` sparivano senza la persona.
    I controlli che non fanno partire niente (pulsante disattivato,
    validità, nessun pulsante) si fanno subito. Poi lo strumento aspetta un
    attimo e chiama `take_snapshot`, che si ferma con «A dialog is open» se
    il sito ne ha aperto uno e lo lascia aperto. Con un dialogo l'esito non
    si sa: la persona lo vede in Chrome e controlla sul sito. I sostituti di
    `alert`, `confirm` e `prompt` del nono giro non ci sono più.
  - Nella riga URL (testata, pagina dopo un'azione, schede) una chiave
    della query o del frammento che sembra segreta (password, PIN, codici,
    carta, token, sessione) tiene il nome e perde il valore. Lo stesso negli
    errori del motore e nel testo grezzo di una lettura.
  - Dopo un invio dall'esito non noto niente spinge a ripeterlo: le
    risposte chiedono di far controllare alla persona sul sito se è
    partito, e lo dice anche la descrizione di `submit`. Un nuovo invio
    dalla stessa pagina (schema, host, porta e percorso) entro 15 minuti ha
    la card «inviare di nuovo il modulo», col tempo del primo.
  - Decimo giro: gli invii si ricordano fuori dalla sessione, quindi anche
    fra una run e l'altra. Un clic approvato su un controllo di un modulo
    conta come invio. Anche la card di un clic dice dell'invio chiesto poco
    fa. Un invio si annota prima della chiamata al motore, e si toglie
    solo se lo script dice che non è partito niente. Su Chrome DevTools
    senza script la risposta dice «Invio premuto: il modulo può essere
    partito».
  - Decimo giro: il pulsante predefinito è il primo controllo d'invio del
    modulo nell'ordine della pagina, anche un `<input type=image>`, che
    `form.elements` non elenca. Anche il titolo copre i valori segreti di
    un indirizzo: Playwright dà come titolo «Loading» e l'indirizzo in
    attesa.
  - Decimo giro: i nomi in camelCase si separano prima di cercare le parole
    (codiceOtp, userPin, accessToken), e contano anche «Codice di
    conferma», «Codice dispositivo», O-Key, «codice ricevuto» e «Token».
    Nell'indirizzo si coprono anche pw, senha, PHPSESSID, ticket, JWT e le
    firme, e i parametri del percorso come `;jsessionid=`.
- **Undicesimo giro**:
  - Su Chrome DevTools dopo un clic non gira nessuno script: il cerchio lì
    non si disegna. Il motore chiudeva da solo la conferma che il sito
    apriva fra 225 e 300 ms dopo il clic. Su Playwright il cerchio resta.
  - Un clic approvato su un controllo che non è un link conta come invio,
    anche fuori da un modulo con nome: Playwright non scrive il ruolo form
    di un modulo senza nome.
  - Il pulsante predefinito si cerca dalla radice del modulo, anche uno
    shadow root.
  - Nell'indirizzo si coprono anche psw, pword, mdp, kennwort, contraseña,
    wachtwoord, hasło, parola, clave, access_key, authorization e SAMLart.
  - Su Chrome DevTools, se il sito invia il modulo da solo mentre si scrive
    (un `change` che chiama `form.submit()`) o lascia la pagina, l'Invio
    rimandato non parte: prima faceva un secondo POST quando il server
    rispondeva dopo 600 ms.
- **Dodicesimo giro**:
  - La scrittura fa prima i controlli che non fanno girare codice del sito:
    scelta, opzione, pulsante. La validità si legge dagli stati dei campi,
    non con `checkValidity`, che fa partire gli eventi `invalid` del sito.
  - Poi la scrittura gira dentro un osservatore: avviso, conferma e prompt
    del sito arrivano alla persona ma si notano, e così un blocco lungo.
    Allora l'Invio non parte e l'esito non si sa.
  - Su Chrome DevTools tutta la scrittura parte 600 ms dopo lo script,
    fuori dalla finestra del motore. Lo strumento aspetta, guarda con
    `take_snapshot` se c'è un dialogo, poi legge l'esito dalla finestra del
    campo. Prima il `change` del campo girava dentro lo script: il motore
    chiudeva la conferma del sito, e l'Invio inviava lo stesso.
  - Su Chrome DevTools con gli script, un controllo del punto senza
    risposta conta come coperto. Il controllo dei campi segreti in lettura
    salta i riquadri di altri siti, i cui campi restano coperti: una
    pubblicità poteva bloccare i controlli per un minuto.
  - Ogni clic che ha chiesto la card conta come invio.
  - Nell'indirizzo si coprono anche le parole dei codici e della carta
    delle etichette (security_code, sms_code, cid, pan, 2fa, numero_carta…)
    e le password in altre lingue.
- **Chrome DevTools sotto conferma** (proposta di DEV B+ dopo il dodicesimo
  giro, *scelta mia*): finché chrome-devtools-mcp chiude da solo le
  finestre del sito mentre lavora, con Chrome DevTools, con o senza script,
  ogni clic e ogni scrittura chiedono alla persona, e la card dice perché.
  Ogni giro dal sesto al dodicesimo ha trovato un problema importante solo
  lì, sempre per le finestre chiuse dal motore. Così ciò che resta passa
  sempre da una persona, e la superficie senza conferma è solo Playwright.
  Si toglie quando il motore lascerà i dialoghi alla persona anche negli
  script.
  - Sono segreti anche i campi con nomi come cardNo, x_card_code, sms_code,
    ccno, cid o token, e le etichette «Carta di credito», «Codice di
    accesso» e 2FA. Non lo sono più un numero di conto (accNumber), un
    pincode (CAP), una carta fedeltà o una carta d'identità.
- **Tredicesimo giro**:
  - Una pagina poteva bloccare l'app per circa 19 s a ogni lettura con una
    chiave enorme nell'indirizzo o nel titolo («verif» ripetuto): la regola
    delle chiavi era quadratica. Ora «verif» tiene al massimo 12 lettere,
    una chiave oltre 64 caratteri si copre senza guardarla, e titolo e pezzi
    dell'indirizzo si tagliano prima di coprire i segreti.
  - Le chiavi dell'indirizzo separano le parole in camelCase come i nomi
    dei campi (userPin, cardPin). Le tre regole (chiavi, etichette, nomi dei
    campi) conoscono mPIN e i codici TAN (mTAN, SMS-TAN).
  - Su Chrome DevTools la lettura dell'esito lascia i dialoghi del sito alla
    persona (`dialogAction` vuoto): una conferma della commissione arrivata
    in quel momento si chiudeva da sola. L'esito di un campo della pagina si
    legge dalla finestra, non dal campo: un campo ridisegnato o reso inerte
    non diventa più «invio chiesto». Per un campo di un riquadro che non si
    ritrova, «Esito non noto».
  - Su Chrome DevTools il pulsante si guarda dopo aver scritto, come su
    Playwright: un «Invia» disattivato finché il campo è vuoto riceve il
    testo e invia.
  - La card di una scrittura dice «la lettura non è sicura» solo per una
    lettura dubbia.
- **Giro sulle RegExp** (DEV B+ dopo il tredicesimo giro: le RegExp di Dart
  tornano indietro): nessuna regola riceve testo della pagina senza un
  tetto. Le righe del motore si leggono fino a 64 KB, un'etichetta si
  controlla su inizio e fine (256 caratteri ciascuno), i valori fino a 4 KB, i
  ref fino a 32 caratteri, i nomi della lettura fino a 8 KB, la copertura dei
  segreti fino a 64 KB; nella pagina, nome, id e autocomplete si tagliano
  prima della regola. Il giro ha trovato tre cicli quadratici in ciò che la
  pagina controlla: gli attributi di Playwright (1 MB: 51 s), la ricerca del
  link di una riga `/url` (1 MB: 2,6 s), i discendenti di un campo su un
  albero profondissimo (40.000 livelli: 2,0 s). Ora leggono per posizione e
  guardano al più 64, 200 o 1.000 nodi. Ogni regola ha un test di tempo con
  un input ostile da circa 200 KB (1 MB per i cicli), sotto un secondo.
- **Quattordicesimo giro**:
  - L'Invio dello strumento è come un Invio vero: fra input, keydown,
    keypress e invio la pagina ha il suo turno (i microtask dove React, Vue
    e Angular aggiornano). Prima, un modulo che pagava sul keydown e
    spegneva «Invia» al render dopo pagava due volte. Se dopo il keydown il
    modulo non si può più inviare, il sito ha gestito il tasto da sé:
    niente clic, «Esito non noto», e l'invio resta in memoria. Un «Invia»
    acceso al render dopo l'input ora riceve l'invio.
  - Le chiavi dell'indirizzo si guardano anche intere oltre che divise:
    sessId, sId e pWd erano tornate in chiaro.
  - Un elenco solo di parole da password (Kennwort, Lösenord, Пароль, 密码…)
    per etichette, nomi e id dei campi nella pagina e chiavi degli
    indirizzi; i nomi conoscono anche pass, pwd e pw. Una password rivelata
    con l'occhio è un campo di testo, e passava.
  - Un valore coperto non passa dal nome di un altro controllo: Chrome
    compone il nome di una casella col valore del campo che
    aria-labelledby indica, e una password finiva nella lettura e nella
    card. Valori lunghi coperti dovunque, quelli corti solo come parola
    intera.
  - Su Chrome DevTools `open` e `back` non partono con un dialogo del sito
    aperto (Chrome lo chiudeva col «no»), e «lasciare la pagina?» non si
    accetta da soli: la pagina resta, e la risposta lo dice.
  - Le card dicono su che sito: «su banca.example», «non di banca.example»
    per un riquadro.
- **Revisione indipendente di DEV B+ su c3533134** (3 critici, 5
  importanti, 8 minori; corretti i critici e DW-1, DW-2, DW-3, DW-4):
  - I risultati degli script di Chrome DevTools si leggono in tempo lineare:
    migliaia di recinti ```json aperti tenevano fermo l'isolate per secondi
    prima della card.
  - L'etichetta di un controllo senza nome taglia ogni pezzo a 400 caratteri
    prima di comprimerlo: pulsanti annidati con testo enorme la rendevano
    lenta.
  - Le 19 chiavi di F1 (SessID, 2FA, kennWort, pIN…) sono nei test.
  - Su Chrome DevTools com'è finita la scrittura rimandata si legge da un
    segno nella pagina (un `role=note` fuori schermo, tolto dopo 10 s) con
    `take_snapshot`: dopo la scrittura nessuno script, quindi un dialogo del
    sito non si chiude e non ferma il motore, e uno aperto si vede. Un invio
    riuscito ha un altro sguardo ai dialoghi 300 ms dopo. Lo stesso segno va
    nella console con `console.debug`: un invio che porta su un'altra pagina
    si porta via l'albero, non i messaggi, che chrome-devtools-mcp conserva
    per le ultime tre pagine (`list_console_messages` con
    `includePreservedMessages`, anche lui senza script e senza toccare i
    dialoghi). Senza segno né nell'albero né nella console: «Non scritto» se
    la pagina se n'era andata subito, «Esito non noto» su un'altra pagina,
    «non ancora finita» sulla stessa.
  - Un modulo senza via d'invio (più campi e nessun pulsante, pulsante
    spento, campi non validi) non riceve l'Invio: un gestore del sito poteva
    inviare mentre lo strumento diceva «Non inviato».
  - L'Invio come un tasto vero (DEV B+ su 68d3cbd9): fra keydown, keypress e
    invio girano solo i microtask della pagina, non i suoi timer (E1: un
    «Invia» spento nel keydown e riacceso in un timer pagava due volte). Un
    turno intero, coi timer, c'è solo dopo la scrittura, come una persona
    che finisce di scrivere e poi preme. Dopo ogni tasto il campo si
    riguarda, come fa Blink: staccato, spento, sostituito o senza più il
    fuoco, niente invio e «Esito non noto» (E2). Il blocco lungo che vale
    come dialogo conta solo il tempo sincrono dei nostri eventi, non il
    lavoro della pagina dopo (ENTER-SLOW-PAGE, E4); un dialogo o un blocco
    mentre arrivano i tasti dice che il tasto è arrivato e che il modulo può
    essere partito, e l'invio resta in memoria (E3). Un dialogo aperto con
    un riferimento salvato prima (`const c = confirm`) da un microtask o un
    timer della pagina non si vede.
  - La riga URL divide le coppie anche su `;`, e la chiave comincia dopo
    l'ultimo `?` o `#`: una route dopo `#` (`#/cb?sid=…`) ha le sue coppie. Un
    valore che porta una coppia segreta, com'è o decodificato fino a tre
    volte, si copre intero: un indirizzo di ritorno (`next=/cb?token=…`,
    anche `next=%2Fcb%3Ftoken%3D…`) non mostra più il token. Lo stesso nel
    titolo e nel testo grezzo del motore (DEV B+, F3).
  - Un indirizzo senza host (`file:`, `data:`) o che non si legge passa
    dalla stessa copertura del testo prima del taglio (DEV B+, F8).
  - TAN è anche il tasso annuo nominale: un'etichetta con un `%` o una
    parola da tasso («TAN (%)», «TAN fisso», «Tasso annuo nominale (TAN)»)
    non è segreta, e nell'indirizzo una chiave solo «tan» con un valore da
    tasso (`tan=3,5`) resta in chiaro. Un codice TAN (sei cifre, nessuna
    virgola) resta coperto (DEV B+, F6).
  - Anche i TAN e i PIN attaccati a un prefisso (`smstan`, `cardpin`,
    «pushTAN», «chipTAN»), `pw` in fondo o con cifre (`user_pw`, `newPw`,
    `pw2`), `mfa` da solo e `verification…code` di qualunque lunghezza sono
    segreti (DEV B+, F2, F4, F5).
  - Le chiavi si dividono anche agli acronimi (`PINCode` → `PIN Code`,
    `userPINCode`), e PIN o TAN attaccati a code o number (`pincode`,
    `PINCODE`, `tannumber`) sono segreti: un pincode indiano (un CAP) costa
    solo un valore coperto nella riga URL (DEV B+ su 279ad7a2).
  - Nell'indirizzo restano in chiaro i valori che non possono essere
    segreti (vuoti, di un carattere, `true`, `off`…), i pin delle mappe
    (`mapPin`, `pinLat`, `pinId`) e i pan di uno zoom o di un asse (`panX`,
    `zoomPan`). `pinCode` resta coperto: può essere un PIN (DEV B+, F7).
  - La chiave rimessa insieme (`sessId`, `pAssword`, `kennWort`) si guarda
    solo per parole lunghe o chiavi intere, e le sequenze di maiuscole
    (`SAMLart`, `OTPcode`) da sole: `rootPath`, `authorId`, `docScan` non
    sono più coperte (DEV B+, E5).
- **Quindicesimo giro e minori di DEV B+ su 641da6f4 e 68d3cbd9**:
  - I valori coperti si cercano tutti insieme con un automa (Aho-Corasick),
    un passaggio per stringa, e solo nel loro documento: 150 campi nascosti
    bloccavano l'app 12-38 s a ogni lettura, e i PIN di una pubblicità
    coprivano parole della banca. Oltre 64 KB di valori in un documento, il
    suo testo si copre tutto.
  - Su Chrome DevTools «Non scritto» viene solo dal segno `notwritten` che lo
    script mette da `pagehide` se la sua scrittura non è partita; «Page
    navigated to» nella risposta vale anche per un cambio di `#`, e un
    bonifico arrivato risultava non scritto. Senza segno: «Esito non noto».
  - Un dialogo aperto o un «lasciare la pagina?» rifiutato li dice il motore
    (contenuto strutturato, testo di un errore), mai il testo della pagina.
  - La card dice il sito prima dell'etichetta; una pagina `blob:` è del
    sito dell'indirizzo dentro; `about:`, `data:` e `file:` sono «una pagina
    senza indirizzo», con la lettura dubbia (ogni clic e scrittura chiede).
  - Un link con un indirizzo che comincia con una virgoletta (una lettura
    tagliata), `java\tscript:` o `vbscript:` chiede prima del clic.
  - Il menu oltre 1.000 opzioni dice la scelta (un passaggio lineare per
    tutti i nodi); le righe di `list_pages` si leggono dopo `## Pages`,
    intere e senza RegExp; una porta oltre gli int non fa lanciare niente.
  - L'etichetta oltre 512 caratteri si guarda senza la parola tagliata a
    metà sugli orli; i valori oltre 64 KB si leggono senza escape crudi.
  - Nuove parole da password: Palavra-passe, Contrasenya, Parolă.
- **Il resto del quindicesimo giro e il sedicesimo, di DEV B+ su 5f0a9218
  e 14c5d591**:
  - L'etichetta di un controllo senza nome guarda al più 2.000 caratteri in
    tutto: dei pulsanti senza nome annidati sopra un mare di punti tenevano
    ferma l'app 14,6 s a ogni lettura (DOS-LABEL-NEST).
  - Il testo sotto un campo coperto (il placeholder di Playwright, una riga
    `- text:`) entra fra i valori coperti; le opzioni di un menu no (MCU-2).
  - Nuove forme da password: пароля, hasła, hesla, Şifreniz, ŞİFRE (la İ
    maiuscola), Salasanasi, Jelszavad, Geslo; nelle chiavi password1,
    motdepasse, newpw. «Heslo» è segreto solo lontano da una parola di
    ricerca; `pass`, `pw`, `pwd` contano solo come parola o chiave intera
    (boarding_pass, passport, compass restano in chiaro). «Parola», «Clave»
    e «Šifra» restano fuori: sono anche parole chiave o codici (MCU-4,
    MCU-8).
  - L'Invio dello strumento rispetta chi annulla dopo un `await`: i tasti si
    guardano dopo le microtask della pagina, il clic sul pulsante e l'invio
    si trattengono finché nessuno annulla, e il modulo parte nativo una
    volta sola. Un sito che annulla e invia da sé è «invio chiesto al
    modulo, che il sito ha gestito da sé». Un campo data non conta fra i
    campi che fermano l'invio implicito, come nei browser (sedicesimo
    giro).
  - Ogni iframe è un documento suo per la copertura dei valori. Un invio
    che il sito fa da solo appena cambiato il campo si guarda prima di
    «Testo cambiato», e la memoria dell'invio resta (sedicesimo giro).
  - Esce dalla lettura solo il segno esatto `__brainiac_write_<chiave>=<stato>`:
    un campo con quel nome resta, ed è coperto (MCU-6, in parte).
  - I valori coperti si cercano con gli spazi ridotti a uno, come nei nomi
    che compone Chrome; interi fino a 4.096 caratteri, oltre per i primi e
    gli ultimi 256 (MCU-5).
  - Una risposta del motore del browser oltre 32 MB si scarta senza
    leggerla, a pezzi man mano che arriva: una pagina che riempie la
    console teneva ferma l'app per secondi a ogni scrittura su Chrome
    DevTools (415 ms con 240 MB, ora 12). Allora l'esito è «non si legge
    com'è finita». Una lista di 60.000 voci è 17 MB su Chrome DevTools e
    8 MB su Playwright, e si legge (CONSOLE-FLOOD).
  - Prima di open e back il dialogo si chiede con `list_console_messages`
    (un messaggio), a cui il server risponde senza la pagina: con
    take_snapshot lasciare una pagina bloccata ci metteva 10 s
    (BUSY-PRECHECK).
  - Un riquadro con lo stesso host della pagina è «dentro un riquadro dello
    stesso sito» sulla card, senza «non del sito» (MCU-9).
- **Il r16 di DEV B+ (su eeabf14e), dopo l'unione con main bfb9b9d2**:
  - La copertura dei valori legge lettere e cifre da una tabella a blocchi
    di 256 caratteri, non con una RegExp Unicode per carattere: su un testo
    non ASCII era da 5 a 10 volte più lenta (R16-DOS-SCRUB-NONASCII).
  - I tasti, il beforeinput e l'input dello strumento sono composed come
    quelli veri, e il change no: uno shadow root li fermava, e un
    componente che ascolta dall'host non sentiva l'Invio
    (ENTER-NOT-COMPOSED).
  - PIN e TAN: un elenco solo di prefissi attaccati (`kPinTanPrefixes`, con
    t, upi, txn, transaction e security) per etichette, nomi dei campi nella
    pagina e chiavi. La regola nella pagina divide anche gli acronimi
    (TANCode), prende MFA da solo, e prende un TAN per un tasso quando nome,
    etichette, aria-label, placeholder o title dicono un tasso o un `%`.
    Nella pagina un PIN non prende code attaccato: `pincode` resta il CAP
    indiano (nono giro), `pin_code` è segreto (MV3-1, MV3-3).
  - Nuove parole da password: arabo, le forme determinate svedesi,
    norvegesi e danesi, i composti tedeschi, bulgaro, serbo, greco, ebraico,
    persiano, hindi, thai, vietnamita, indonesiano, malese e il PIN
    giapponese. Le parole di più termini valgono anche con `_`, `.` o `-`
    (MV3-2).
  - Un TAN senza prefisso conta solo maiuscolo: lo spagnolo «¿Qué tan…?»
    non è un segreto. Non lo sono neanche «Drop a pin» né un «PIN code» con
    parole da indirizzo (il CAP indiano). Un «PIN Code» da solo resta
    coperto: può essere il PIN della carta (MV3-4).
  - Su Chrome DevTools una risposta «choice» passa dalla pagina: non
    cancella l'invio chiesto, e la card della scelta lo dice, con «di
    nuovo» (DT-FAKE-CHOICE).
  - Un dialogo del sito o un gestore lento durante i tasti non ferma più
    l'Invio. Il dialogo resta alla persona, come provano i casi dal vivo dei
    dialoghi, e dopo la sua risposta decide il sito: prima il modulo non
    partiva mai, e lo strumento diceva «può essere partito»
    (ENTER-STALL-KEYS). Un dialogo durante la scrittura ferma ancora
    l'Invio (ENTER-STALL-INPUT, minore).
  - Titolo e indirizzo si coprono fino a ciò che si mostra più 256
    caratteri, non 4.096 per pezzo: cento schede costruite contro le chiavi
    costavano 1,7 s (R16-DOS-TABS-MASK).
  - Dopo ogni evento dell'Invio lo strumento lascia alla pagina 16.384 passi
    di microtask (`kEnterDrainSteps`; prima 4.096, all'inizio 32)
    (ENTER-DRAIN-CAP, deciso con DEV B+).
    - Un Invio vero li lascia finire tutti, senza far girare task. Dalla
      pagina la coda non si vede, quindi uno svuotamento senza tetto passa
      per un task, e con lui girano quelli della pagina. Provato dal vivo il
      2026-11-23, con catene di 100 e di 200.000 passi:
      - messaggi `MessageChannel` mandati prima dei tasti: fra i nostri passi
        girano il timer a 0 ms della pagina, un suo `postTask` user-visible
        e un suo messaggio;
      - `scheduler.yield()`: timer, messaggi e `postTask` user-visible
        restano dopo, ma passano prima il `requestAnimationFrame` quando è
        pronto un frame, un `postTask` user-blocking e lo
        `scheduler.yield()` della pagina.
    - Il costo di 16.384 `await` di fila: su Playwright da 0,5 a 1,6 ms;
      su Chrome DevTools, che registra le pile asincrone, da 24 a 60 ms, al
      più quattro volte per Invio (dopo keydown, keypress, clic e invio
      trattenuti; la prima nota diceva tre, DEV B+, r17).
    - Il caso dal vivo: una catena di 10.000 passi nel keydown che paga e
      spegne «Invia», o paga e annulla il tasto, paga una volta, come
      l'Invio vero. Con 4.096 l'annullo arrivava tardi e si pagava due
      volte.
- **Diciassettesimo giro (su e249cef2)**:
  - L'invio dello strumento si trattiene sul form stesso, dopo i gestori
    della pagina, e si traccia anche dalla radice di uno shadow root: un
    submit non è composed e da uno shadow root non arriva a window, e un
    gestore con stopPropagation() lo ferma al form. Un annullo tardivo del
    sito arrivava dopo il POST: due invii. Se l'invio sfugge lo stesso
    (stopImmediatePropagation) e il sito annulla tardi, l'esito è «può
    essere partito due volte» (importante 1).
  - Si trattengono solo gli invii dello strumento (la sua requestSubmit e
    il suo clic, col suo pulsante come submitter): un form.requestSubmit()
    della pagina passa com'è (minore 4).
  - Le parole da indirizzo liberano solo un «PIN code»: «PIN dell'area
    riservata», «PIN Area Clienti», «Delivery PIN» e «Add a PIN» sono
    segreti. Un TAN è un tasso solo col `%` o la parola del tasso attaccati
    («TAN (%)», «Tasso TAN»), non con un «Rate» o un `%` altrove
    (importante 2, regressione di 6c8f4c08).
  - Un clic che può inviare si ricorda prima della chiamata; una risposta
    persa dice «il clic può essere partito» (minore 3).
  - Con un messaggio di console troppo grande, il controllo del dialogo
    prima di open e back guarda l'albero (minore 5).
  - Dopo open e back su Chrome DevTools la nota del dialogo la dà il
    contenuto strutturato, non il testo con i titoli delle schede; open
    rifiuta un indirizzo con caratteri di controllo (DEV B+, r16,
    DT-DIALOG-NOTE-TITLE e DT-UNLOAD-URL-NEWLINE).
  - Il keypress dell'Invio ha charCode 13, come quello vero; da una select o
    da un cursore l'Invio non invia il modulo (DEV B+, r16, ENTER-CHARCODE
    ed ENTER-NON-TRIGGER-FIELD).
- **Il r17 di DEV B+ (su e249cef2)**, oltre ai due punti del diciassettesimo
  giro:
  - Lettere e cifre si cercano con le tabelle a blocchi anche nella lettura
    e nelle etichette (`hasWordChar`, anche oltre il primo piano): la RegExp
    Unicode su un testo senza lettere scorreva tutta la stringa, e 50.000
    paragrafi di emoji tenevano ferma l'app 7 s (R17-FREEZE-LETTERLESS-TEXT).
  - Su Chrome DevTools nessuno stato toglie l'invio chiesto: passano tutti
    dalla pagina (DT-FAKE-STATUS-ERASE). Dopo una «choice», rifiutare la
    card dice che la prima scrittura può essere partita, e approvarla con
    invio dice «può essere partito due volte» (DT-CHOICE-OUTCOME).
  - PIN e TAN hanno prefissi propri (pushpin e chippin sono parole), e solo
    un TAN da solo può essere un tasso: con un prefisso, anche staccato dal
    camelCase, o con code è sempre un codice (R17-PUSHPIN,
    R17-TAN-RATE-PREFIXED). «re» attaccato vale solo davanti a pass
    («resenha» è una recensione, R17-RESENHA).
  - L'elenco delle schede si prepara solo finché entra nella risposta; le
    altre si contano (R16-DOS-TABS-MASK-RESIDUAL).
  - Un annullo dei tasti si rilegge prima di ogni invio
    (ENTER-LATE-KEYDOWN-CANCEL); durante i tasti nessun involucro sui
    dialoghi, e quello della scrittura rimette l'originale solo dove c'è
    ancora il suo (ENTER-DEAD-WATCH); su Playwright un dialogo durante
    l'Invio chiede alla persona di rispondere (ENTER-DIALOG-MESSAGE-PW).
  - La presa dell'invio resta un ascoltatore sul form messo all'inizio
    dell'invio implicito, non uno «once» aggiunto dalla fase di cattura, come
    proponeva il revisore di DEV B+: chiude gli stessi casi. L'ordine però
    contava: la presa sul form annullava il submit prima dei gestori che
    stanno sopra il form, e lo ha detto il diciottesimo giro (sotto).
- **Diciottesimo giro (su f155fc3f)**:
  - La presa dell'invio non si vede dai gestori della pagina che vengono
    dopo (importante 1, regressione di 0ca436f4). React 19 (form action),
    React Router e Turbo ascoltano sopra il form e saltano un submit già
    annullato: con la presa sul form lo strumento poi inviava nativo (Turbo
    senza il suo `data-turbo-confirm`) o niente (React 19), e diceva
    «invio chiesto». Trattenuto, l'evento dice con `defaultPrevented` e
    `returnValue` solo gli annulli della pagina stessa; un `returnValue =
    false` tardivo conta come annullo.
  - Un `form.requestSubmit(go)` della pagina, dal gestore del clic sul
    pulsante, non è il clic dello strumento (minore 2): l'invio del clic
    dello strumento arriva a clic finito (`eventPhase` 0), quello della
    pagina durante.
  - Il «PIN code» è libero solo se un indirizzo lo qualifica, prima
    («Delivery PIN code») o dopo «of» («PIN code of the delivery
    address»); un indirizzo email mai (minore 3).
  - Un modulo che il gestore del clic del sito rende non valido (un fetch e
    poi il campo richiesto svuotato) è un esito non noto, non «Non
    inviato», e la memoria dell'invio resta (minore 4).
- **Il r18 di DEV B+ (su e249cef2..2c13d7e0)**, oltre al diciottesimo
  giro (sopra):
  - Fermare il submit dello strumento prima della presa
    (stopImmediatePropagation sul form, stopPropagation in cattura su
    window) lo faceva scappare, e partiva anche il POST. Mentre lo strumento
    manda il suo clic o la sua requestSubmit, stopPropagation,
    stopImmediatePropagation e cancelBubble trattengono prima il suo submit
    (ENTER-HOLD-ESCAPE-TWICE).
  - Dopo il POST nativo si svuota ancora una volta: un annullo del sito che
    arriva lì dice «può essere partito due volte» (ENTER-SUBMIT-CHAIN-TWICE-
    UNREPORTED).
  - TAN: un `%` che è un'unità dopo al più tre parole è un tasso («TAN (in
    %)», «TAN applicato (%)»); le parole del tasso sono intere («TAN
    (Ratenkauf)» è un codice); per un campo `tan` con etichette senza TAN
    contavano anche `%`, annuo, fisso, rate (R18-MASK-TAN-RATE-ADJACENT,
    R18-MASK-TAN-RATEN), ristretti dal diciannovesimo giro (sotto).
  - PIN: sms e photo tornano prefissi attaccati; le etichette si dividono al
    camelCase, così «ChipPIN» e «PushPIN» sono codici e «pushpin» una parola
    (R18-MASK-SMSPIN).
  - La memoria degli invii è per sito: un `history.replaceState` non la
    svia più (DT-SUBMIT-MEMORY-PATH).
  - Su Chrome DevTools un open o un back con «Unable to navigate…» sono
    «non riuscito», non «Pagina aperta» (DT-OPEN-FAILED-AS-OPENED).
  - Su Playwright una risposta troppo grande dice anche che può essere
    un'altra scheda con un titolo enorme, e dopo open o back che la pagina
    può essere cambiata. Chiudere quella scheda resta alla persona
    (PW-BG-TAB-TITLE-DOS).
  - Un nome di campo senza lettere salta le regole dei segreti: 28.000 campi
    col nome di 256 emoji costavano 9,7 s a lettura, già fuori
    dall'isolate dell'interfaccia (R18-MASK-NAME-RULES-FREEZE).
  - I minori del r18:
    - l'elenco delle schede tagliato tiene il conto delle schede non
      mostrate e la scheda attuale (TABS-NOTE-CUT, TABS-CURRENT-HIDDEN);
    - dopo un clic su Chrome DevTools il dialogo lo dice il contenuto
      strutturato, non il titolo di un popup (DT-CLICK-DIALOG-NOTE-TITLE);
    - su Playwright il messaggio del dialogo dice che uno comparso mentre
      si scriveva ferma l'Invio (ENTER-WRITE-DIALOG-MESSAGE-PW);
    - da un cursore, una data o un'ora l'Invio invia solo col pulsante
      predefinito, e un pulsante immagine senza nome manda x=0&y=0
      (ENTER-RANGE-DEFAULT-BUTTON, ENTER-DATE-TIME-NOT-TRIGGER,
      ENTER-IMAGE-UNNAMED-XY);
    - un requestSubmit() nel keydown del sito è «keysent», al tasto Invio,
      non al campo (ENTER-KEYDOWN-REQUESTSUBMIT-SUBMITTER); l'invio resta
      uno, senza il nome e il valore del pulsante che un Invio vero
      aggiungerebbe;
    - la chiave `resenha` non è una password; `parola` resta coperta, perché
      in turco lo è (R18-MASK-RESENHA-KEY);
    - le lettere oltre il primo piano contano come lettere accanto a un
      valore corto coperto (R18-MASK-WORDAT-SUPPLEMENTARY);
    - il CAP indiano anche con parole italiane e tedesche e con «/» o «-»
      in mezzo: «CAP / PIN Code», «PLZ / PIN-Code» (R18-MASK-PINCODE-
      POSTAL). R18-MASK-PINCODE-ADDRESS-LEAK era già chiuso dal minore 3
      del diciottesimo giro.
- **Diciannovesimo giro (su f71383f8)**: tre importanti e un minore,
  nessun critico.
  - Un campo `tan` le cui etichette non nominano il TAN era un tasso con
    «rate», «fisso», «fixed», «variable» o un `%` qualunque, e il codice
    arrivava al modello: «Freigabecode für die Rate», «Code to confirm your
    fixed instalment», «commissione 0%» in un'etichetta che contiene il
    campo (importante 1, regressione di 43494123). Ora contano solo le
    parole che dicono solo un tasso (tasso, taux, interesse, nominale, TAEG,
    APR, annuo) e un `%` che è un'unità («(%)», «[%]», «in %»); un `%` o un
    tasso d'esempio da soli («%», «es. 3,5 %») solo in un'etichetta, un
    segnaposto o un titolo per volta. «Fisso %» ora resta coperto, dalla
    parte sicura.
  - La presa dell'invio sul form non vedeva un annullo che viene dopo: un
    `onsubmit` di body, di un div, di document o di window che rende false,
    o un `Event.prototype.preventDefault.call(e)`. Lo strumento inviava
    nativo: un modulo che il sito rifiutava partiva, e un pagamento in AJAX
    partiva due volte (importante 2, da 0ca436f4). La presa torna in fondo
    al percorso, la radice dello shadow root o window; la guardia del r18
    di DEV B+ trattiene prima solo un submit che la pagina ferma. Dal vivo,
    sui due motori, sette pagine così fanno come un Invio vero.
  - «Area» accanto al PIN code lo liberava: «Reserved area PIN code» e
    «Customer area PIN code» erano in chiaro (importante 3, regressione di
    6b70c258). «Area» vale solo dopo un «of»; un «Area PIN code» indiano
    resta coperto, dalla parte sicura.
  - Una lettura, un elenco delle schede o una lettura dell'esito arrivati
    al tetto restavano in volo: la risposta tardiva faceva partire il
    lavoro, che annullava quello della sessione di quel momento e chiedeva
    i verdetti al motore dopo la risposta dello strumento (minore 4). Ora
    una risposta tardiva non fa partire niente. Anche i controlli dei
    campi su Chrome DevTools si fermano al tetto dei verdetti: dopo,
    chiudevano da soli un dialogo del sito (un punto che il revisore ha
    lasciato da giudicare).
- **Il r19 di DEV B+ (su 2c13d7e0..f71383f8)**: un critico e quattro
  importanti prima dell'unione. Tre coincidono col diciannovesimo giro
  (sopra): ENTER-ANCESTOR-RETURN-FALSE è l'importante 2,
  MASK-AREA-PIN-CODE-FREE il 3, DOM-TAN-RATE-WORDS-FREE-CODE l'1. Gli
  altri due:
  - La memoria degli invii era per schema e authority: un blob: dello
    stesso sito, un nome utente o http al posto di https la svuotavano, con
    la stessa card. Ora la chiave è l'host (e la porta) che la card mostra
    (SUBMIT-MEMORY-SITE-KEY-BYPASS).
  - Su Chrome DevTools «Navigation timeout of 10000 ms exceeded» diventava
    «Apertura non riuscita» o «Indietro non riuscito», ma la navigazione
    di solito era avvenuta: il modello ripeteva back, e la nota del
    dialogo si perdeva. Ora la risposta dice che la pagina non ha finito
    di caricare e dove si trova adesso (DT-NAV-TIMEOUT-AS-FAILED).

  I minori del r19 di DEV B+ restano per un lotto a parte, dopo
  l'unione.
- **Ventesimo giro (su d69aebaf)**: un importante e cinque minori, nessun
  critico. L'importante: su Playwright `browser_click` e
  `browser_navigate_back` allegano alla risposta uno snapshot della pagina,
  che dopo 336b0afc ha il tetto di 8 s. Se scade, tutta la risposta è un
  errore anche a clic partito: lo strumento diceva «Clic non riuscito» e
  cancellava la memoria dell'invio, e back diceva «Indietro non
  riuscito». Ora un errore del clic vale «non partito» solo se la prima
  riga dell'errore lo dice prima del clic (ref sparito, dialogo aperto,
  `locator.click` scaduto senza «performing click action»); ogni altro è
  un esito non noto, con la memoria tenuta. Lo stesso per back. In più,
  su richiesta di DEV B+, il tetto vale solo per read: il tetto di 8 s è
  il default delle pagine, e Playwright MCP non ne ha uno per il solo
  snapshot, ma con `--snapshot-mode none` le risposte delle azioni non
  portano più lo snapshot, mentre `browser_snapshot` lo porta sempre. Le
  righe «prima del clic» si confrontano intere, ancorate. Dal vivo, sui
  due motori, una cassa che risponde dopo 22 s: il clic parte una volta,
  lo strumento non dice mai «Clic non riuscito», e la card dopo dice «già
  chiesto». I cinque
  minori restano per il lotto dopo l'unione: i titoli escapati di
  `/json/list` (683 virgolette contano come 4.096), la scheda dell'agente
  chiusa senza dirlo, l'host col punto finale nella memoria, un timeout di
  Chrome DevTools senza navigazione detto «Pagina aperta», e «annual» o
  «interest» attorno a un campo `tan`.
- **Il r20 di DEV B+ (su f71383f8..d69aebaf)**: due critici sulla presa
  del submit, peggio del main per una famiglia di pagine.
  - Quando la pagina ferma la propagazione del submit dello strumento, la
    guardia lo trattiene subito col vero preventDefault, e un annullo che
    viene dopo non si vede: il `return false` dello stesso gestore (il
    motore lo applica senza passare da nessun metodo), quello di un gestore
    dopo, o `Event.prototype.preventDefault.call(e)`. Partiva anche il POST
    nativo: è il modulo vecchio `form.onsubmit = function (e) {
    e.stopPropagation(); ajaxPay(); return false; }`
    (ENTER-GUARD-HIDES-RETURN-FALSE).
  - Lo stesso con un preventDefault sul prototipo dopo un await, e con un
    `window.onsubmit` che rende false messo dal gestore del clic durante
    l'Invio, che gira dopo la presa (ENTER-HOLD-LATE-CANCEL-INVISIBLE).

  La rete che DEV B+ ha chiesto: un submit trattenuto presto dalla
  guardia, o che ha avuto un gestore dell'invio sulla presa durante
  l'Invio dello strumento, non fa partire il POST nativo se nessun
  annullo si è visto. La risposta è un esito non noto, con l'invio
  ricordato. Un preventDefault sul prototipo conta come annullo della
  pagina per tutta la presa. Dal vivo, sui due motori, sette pagine così
  mandano solo l'AJAX del sito, come un Invio vero. Il costo: una pagina
  che ferma il submit senza annullarlo, e vuole l'invio nativo, ora non
  invia, e lo strumento dice che l'esito non è noto. Un POST in meno si
  recupera, uno in più no. Un `SubmitEvent` dello strumento, letto col
  `defaultPrevented` nativo (la strada (a) del revisore di DEV B+), resta
  da valutare per la fedeltà.
- **Ventunesimo giro (su 15d3cf8f)**: un importante e due minori, nessun
  critico.
  - Un gestore su window messo dopo la presa restava invisibile: un
    `window.onsubmit` messo in un microtask dopo il clic trattenuto, uno
    tolto e rimesso (si sposta dopo la presa), o un `window.onclick` messo
    dal gestore del clic. Partivano l'AJAX e il POST nativo, detti «invio
    chiesto al modulo» (importante 1). Ora, per tutta la presa, `onsubmit`
    e `onclick` di window hanno un accessore che conta ogni assegnazione
    e la passa al setter vero: un `onsubmit` assegnato vuol dire niente
    POST nativo senza un annullo visto, un `onclick` assegnato durante il
    clic ferma la requestSubmit dello strumento («stopped»). Anche il
    setter di `returnValue` chiamato sul prototipo conta come annullo.
    Un window che la pagina ha reso non configurabile resta col controllo
    di prima (da vuoto a pieno, durante l'invio).
  - Il tempo scaduto «prima del clic» non combaciava col motore vero, che
    scrive il nome del suo callTool: un pulsante coperto o spento dava
    «esito non noto» e lasciava la memoria per un clic mai partito
    (minore 2). Ora conta la riga del motore «attempting click action»
    senza «performing click action».
  - Uguale al main: un custom element associato al modulo e non valido fa
    rifiutare l'invio a Chrome senza evento submit, e lo strumento dice
    «invio chiesto» (minore 3). Chiuso con la strada (a), sotto.
- **Il r21 di DEV B+ (su d69aebaf..15d3cf8f) e la strada (a)**: due
  critici e due importanti sulla presa del submit.
  - La presa perdeva ancora degli annulli. Un `window.onsubmit` spento e
    riacceso dal clic, o messo dopo un await (SF-ONSUBMIT-REATTACH-TWICE).
    Un `preventDefault` o il setter di `returnValue` presi al caricamento,
    o un prototipo reso non scrivibile (SF-UNWRAPPED-CANCEL-TWICE).
    Partivano l'AJAX del sito e il POST nativo.
  - La rete «stopped» fermava pagine normali, che un Invio vero e il main
    inviano: jQuery con `stopPropagation`, Vue e Alpine `.stop`, Stimulus
    `:stop`, Knockout, React con `stopPropagation`, un analytics
    (SF-STOP-ONLY-NOT-SENT). E un ascoltatore su window messo o rimesso
    dal clic (SF-LATEHANDLER-FALSE-POSITIVE).
  - Il tempo scaduto «prima del clic» (PW-CLICK-TIMEOUT-PREFIX) è il
    minore 2 del ventunesimo giro, già chiuso.

  La presa è sostituita dalla strada (a), scelta con DEV B+:
  - Lo strumento manda al pulsante predefinito un suo clic, lascia finire
    i microtask della pagina e legge `defaultPrevented` del clic.
  - Poi manda al modulo un suo `SubmitEvent`, col pulsante come submitter,
    e legge nello stesso modo il suo annullo.
  - Se la pagina ha annullato il clic o il submit, ha preso l'invio da sé:
    «gestito da sé».
  - Se no, lo strumento invia il modulo con
    `HTMLFormElement.prototype.submit`. Il nome e il valore del pulsante
    vanno in un campo nascosto (`x` e `y` per un pulsante immagine). I suoi
    `formaction`, `formmethod`, `formenctype` e `formtarget` vanno sul
    modulo per quell'invio, e poi si rimettono.
  - Con `novalidate` sul modulo o `formnovalidate` sul pulsante la
    validità non si guarda, come nel browser. `submit()` non valida, quindi
    `formnovalidate` non serve sul modulo.
  - La validità si legge da `:invalid` sul modulo, che vede anche un
    custom element associato e non valido: il minore 3 del ventunesimo
    giro è chiuso. Un modulo così fa come ogni modulo non valido: i tasti
    arrivano al campo e il modulo non parte da sé (ENTER-KEYHANDLER-SITES).

  Il segno nativo vede ogni modo di annullare, anche da un altro realm, e
  la pagina non vede più nessun metodo cambiato. Spariscono la presa, la
  guardia, i prototipi sostituiti, gli accessori di window e lo stato
  «stopped».

  Dal vivo, sui due motori:
  - 35 pagine che annullano: le sette del r20, le sette del ventunesimo
    giro, i casi del r21 di DEV B+ (riferimenti presi al caricamento,
    prototipo non scrivibile, `document.onsubmit`, `body.onsubmit` e
    `form.onsubmit` messi o rimpiazzati tardi, `{ once: true }`,
    microtask profondi, un iframe dello stesso sito col suo
    `preventDefault` o che invia il form del genitore, gli involucri della
    pagina messi durante il clic), e tre gestori del clic scritti come in
    jQuery, React e React Aria. 34 danno «gestito da sé» e mandano solo
    quello che il sito manda dopo un Invio vero. L'altra è la differenza
    scritta sotto.
  - 12 pagine che fermano il submit senza annullarlo (jQuery, Vue e Alpine
    `.stop`, Stimulus `:stop`, Knockout, React, un analytics), con un
    ascoltatore su window messo o rimesso dal clic, o con Turbo che lascia
    stare il form: inviano una volta, come un Invio vero, e la pagina non
    vede nessun metodo cambiato.
  - Il custom element non valido: niente invio, «un campo non è valido».
  - Sul codice della presa le stesse pagine erano rosse: «stopped»
    invece di «gestito da sé», i moduli con `.stop` non partivano, la
    pagina vedeva i metodi cambiati e perdeva i suoi involucri.

  Le differenze da un Invio vero che restano:
  - Il clic e il submit hanno `isTrusted` falso, come prima.
  - Il clic è un `UIEvent`, non un `PointerEvent`: un `MouseEvent` farebbe
    inviare il modulo al browser. Ha come proprietà sue i campi del clic di
    un Invio vero, misurati su Chrome 158 sui due motori: `button` 0,
    `buttons` 0, `which` 1, `detail` 0, coordinate 0, nessun tasto,
    `pointerType` vuoto, `pointerId` −1. `instanceof MouseEvent` è falso,
    e un getter di `MouseEvent.prototype` chiamato sul clic dà errore.
    Mancano gli altri campi del puntatore (`width`, `pressure`,
    `isPrimary`).
  - Un gestore che continua dopo un `await` gira dopo l'evento dello
    strumento, non fra un gestore e l'altro. Gli effetti sono due:
    - Un gestore che la continuazione mette su un nodo più in alto del
      percorso non gira per quell'evento. Il caso dal vivo è un
      `window.onclick` che rende false, messo dopo un await nel clic: un
      Invio vero manda l'AJAX del sito, lo strumento il POST nativo, una
      volta sola.
    - Un gestore più avanti nel percorso, che prende ogni evento non
      annullato, agisce prima che la continuazione annulli. Partono due
      invii, o parte un modulo che il validatore del sito ha rifiutato, e
      lo strumento dice «gestito da sé». Succede col submit (Turbo, il
      `onSubmit` di React o di React Router alla radice, il «wait for
      tags» di un tag manager) e col clic (un router dei clic delegato su
      document). È uguale al main ed è nei limiti noti (DEV B+ sulla
      strada (a), ENTER-AWAIT-CANCEL-LATER-LISTENER-TWICE, casi A24, A25 e
      A26; ventiduesimo giro, importante 2).
  - Se la pagina annulla il clic, non partono eventi `invalid`, come in un
    Invio vero. Su un modulo già non valido prima del clic, invece, lo
    strumento non manda né il clic né gli eventi `invalid`: i tasti
    arrivano al campo, e la risposta dice che il modulo non parte da sé
    (dal dodicesimo giro e da ENTER-KEYHANDLER-SITES). Un Invio vero manda
    il clic, e se la pagina non lo annulla fa partire gli eventi `invalid`
    e il messaggio.
  - Il submit dello strumento ha `composed` falso. Quello di Chrome dice
    vero, ma da uno shadow root non va oltre la radice (misurato): la
    strada dell'evento è la stessa.
  - Per un istante la pagina può vedere sul modulo il campo nascosto e gli
    attributi `form*` del pulsante.

  Le librerie col clic che non è un `MouseEvent`, provate una volta con
  file locali fuori dal repo, sui due motori, contro un Invio vero del
  motore:
  - jQuery 3.7.1: `.on("click")` diretto e delegato, `.on("submit")` con
    `stopPropagation`, delegato con `stopPropagation`, `return false`.
    Il gestore vede `button` 0, `which` 1, `detail` 0, come col clic vero.
  - React 19: `onClick` con `preventDefault`, `onSubmit` con
    `stopPropagation`, una form action. `onClick` vede `button` 0 e
    `detail` 0; `nativeEvent` è un `UIEvent` invece di un `PointerEvent`.

  Ogni pagina manda al sito le stesse richieste con lo strumento e con un
  Invio vero. Vue e Alpine non sono su questa macchina: non sono provati,
  e il loro codice qui non è stato letto. Per quanto se ne sa, senza
  modificatori il loro gestore del clic non guarda il pulsante, e i
  modificatori `.left`, `.middle` e `.right` di Vue guardano `"button" in
  e`, che ora è vero come in un clic vero. Da provare quando ci sono. Nel set
  dal vivo restano tre gestori scritti come quelli delle librerie: jQuery
  delegato, che salta `button` ≥ 1; React, che salta `button` 2; React
  Aria, che vuole `button` 0 e riconosce un clic da tastiera da `detail` 0
  senza `pointerType`.
- **Ventiduesimo giro (su 5a17e3fc)**: tre importanti e un minore,
  nessun critico.
  - Lo strumento inviava con un pulsante che il browser non usa
    (importante 1, regressione della strada (a): prima lo fermava l'errore
    di `requestSubmit`).
    - Un gestore del clic che fa di «Paga» un `type=button` e paga con un
      fetch riceveva anche il POST nativo, detto «invio chiesto al
      modulo».
    - Il `<button>` di un `<select>` personalizzabile, prima di «Paga»,
      diventava il pulsante predefinito. Il clic andava lì, e il modulo
      partiva anche senza pulsante d'invio, o con «Paga» spento.

    Ora il pulsante predefinito è quello che Chrome dice `:default`, anche
    spento, così «disattivato» resta. Dopo il clic, un pulsante che non è
    più d'invio dà «Esito non noto», come un pulsante spento.
  - Un modulo `method=dialog`, o un pulsante con `formmethod=dialog`,
    chiudeva il dialogo con `returnValue` vuoto: `submit()`, che non ha
    pulsante, lo azzera (misurato su Chrome 158). Il sito leggeva un
    «Annulla», e lo strumento diceva «invio chiesto al modulo» (importante
    3: uguale a 15d3cf8f, peggio del main). Ora lo strumento fa il passo
    del browser: chiude il dialogo antenato col valore del pulsante
    («0,0» per un pulsante immagine, niente senza attributo `value`).
  - Un annullo dopo un `await`, più una libreria che prende ogni submit
    non annullato, fa partire due invii (importante 2, uguale al main e a
    15d3cf8f). Resta, ed è nei limiti noti. Da uno script non si corregge:
    un evento mandato da uno script non lascia girare i microtask fra un
    gestore e l'altro. Per toglierlo serve l'ultimo passo fatto dal
    motore, con un Invio o un clic veri: da decidere in una spec a parte.
  - La voce del pulsante nel POST nativo (minore 4) resta per il lotto
    dei minori, ed è nei limiti noti.

  Dal vivo, sui due motori: il clic che fa `type=button`, lo stesso in un
  microtask, un `<input type=submit>` che diventa un pulsante semplice, il
  `<select>` personalizzabile prima di «Paga», con due campi e nessun
  pulsante, e con «Paga» spento; il dialogo con `method=dialog` e con
  `formmethod=dialog`. Sul codice di prima ogni test era rosso già alla
  prima pagina; le altre lo erano nel report del giro. Nel set anche i
  casi chiesti da DEV B+, già giusti e confrontati con un Invio vero: un
  pulsante tolto o spostato fuori dal modulo durante il clic («Esito non
  noto», solo l'AJAX del sito), e un `<button form="altro">` di un altro
  modulo, prima di «Paga» o da solo (parte il modulo giusto, col pulsante
  giusto).
- **Il controllo mirato di DEV B+ su d3ee5174**: tre importanti peggio del
  main e un minore, nel passo del dialogo e nel submit della strada (a).
  Ogni caso è confrontato con un Invio vero, sui due motori.
  - Il dialogo antenato si cercava anche oltre uno shadow root
    (R22F-DIALOG-SHADOW). Chrome 158 lo cerca solo nell'albero del modulo.
    Con un modulo `method=dialog` nello shadow root di un componente,
    dentro un `<dialog>` della pagina, un Invio vero manda il submit e
    lascia il dialogo aperto. Lo strumento lo chiudeva con «ok», e una
    pagina che paga alla chiusura pagava una seconda volta. Ora la ricerca
    si ferma alla radice dell'albero del modulo.
  - Un gestore del submit che toglie il modulo dalla pagina, col suo
    dialogo o un contenitore, anche in un microtask (R22F-DIALOG-DETACHED).
    Chrome non invia un modulo staccato e non ne chiude il dialogo. Lo
    strumento chiudeva il dialogo staccato con «ok». Un POST staccato non
    partiva, ma lo strumento diceva «invio chiesto». Ora la risposta è
    «Esito non noto».
  - Un documento che non permette di inviare moduli (R22F-DIALOG-SANDBOX):
    la sandbox di un riquadro senza `allow-forms`, anche ereditata da un
    riquadro più fuori, o la CSP `sandbox`, anche della pagina. Chrome ferma
    l'Invio dopo il clic e prima del submit, e alla pagina arriva solo il
    clic. Lo strumento mandava il suo submit: i gestori del sito giravano,
    un dialogo si chiudeva con «ok», e la risposta diceva «invio chiesto».
    Ora, dopo il clic, lo strumento lo chiede a Chrome con un modulo di
    prova: `requestSubmit` su un modulo `method=dialog`, in uno shadow root
    chiuso, dentro un elemento messo in fondo a `<html>` solo per la
    chiamata. Se il submit di prova non arriva, niente submit, e la
    risposta è «Esito non noto: … il riquadro (o la pagina) non permette di
    inviare moduli».
    - DEV B+ proponeva di leggere dal motore l'attributo `sandbox` del
      riquadro. Il modulo di prova fa a Chrome la stessa domanda dell'Invio
      vero. Vede anche la sandbox ereditata, la CSP `sandbox` (dove
      l'attributo non c'è) e un attributo cambiato dopo il caricamento. E
      gira uguale sui due motori, senza un'altra chiamata.
    - Il costo: per un istante l'elemento è nella pagina, e un
      `MutationObserver` lo vede. Senza `allow-forms`, Chrome scrive in
      console che ha bloccato un invio. Misurato: le spie della pagina in
      cattura su `window` e `document` non vedono il submit di prova, e
      niente naviga. Sul submit di prova lo strumento non chiama niente:
      un suo `preventDefault` passava dall'involucro che una pagina del set
      mette nel clic, e la pagina lo contava (visto dal vivo, prima del
      commit).
    - «Esito non noto», non «Non inviato» come proponeva DEV B+: i tasti e
      il clic arrivano al sito, come da un Invio vero, e un sito che invia
      nel clic ha già inviato.
  - Senza pulsante, un modulo `method=dialog` chiudeva il dialogo col
    `returnValue` di prima (R22F-DIALOG-NOBUTTON-RV, minore). Chrome lo
    chiude con `""`, e ora anche lo strumento.

  Dal vivo, sui due motori, ogni pagina è confrontata prima con un Invio
  vero (il `fill` del motore e un suo Enter). I casi:
  - nello shadow root: il modulo, `formmethod=dialog`, due shadow root, e
    il controllo con dialogo e modulo nello stesso shadow root;
  - modulo staccato: il dialogo tolto nel submit, il contenitore tolto in
    un microtask, il solo modulo tolto, un POST tolto;
  - sandbox: un dialogo, un POST, un sito che manda da sé, la sandbox con
    `allow-same-origin`, un riquadro dentro un riquadro con sandbox, la CSP
    del riquadro e quella della pagina;
  - i controlli della sandbox: con `allow-forms`, senza sandbox, senza
    riquadro;
  - il valore del dialogo: senza pulsante (`""`), un pulsante senza
    `value` (resta il valore di prima) e un pulsante immagine («0,0»).

  Sul codice di prima erano rosse le pagine del report, e i controlli
  verdi. I test nuovi elencano ogni pagina che non va, non solo la prima.
- **Il controllo mirato di DEV B+ su 974c731c**: un importante peggio del
  main, nato prima del giro r22f (5bf0d1a3), e il suo effetto sulla prova
  dei moduli.
  - In un riquadro che permette i moduli ma non gli script
    (`sandbox="allow-forms"`, anche con `allow-same-origin`) Chrome non fa
    partire nessun timer e non chiama nessun listener, nemmeno dello
    strumento (FX-NOSCRIPT-HANG). La pausa dopo la scrittura
    (`setTimeout`) non finiva: su Playwright la chiamata aspettava 60 s e
    non mandava niente, dove un Invio vero e il main mandano il POST. Ora lo
    strumento guarda prima se gli script girano (un evento su un elemento
    fuori dalla pagina). Se non girano salta la pausa: nessun codice della
    pagina può girare.
  - Lì anche la prova dei moduli sbagliava (FX-PROBE-NOSCRIPT): il suo
    listener non girava, e diceva «no» dove i moduli partono. Ora legge lo
    stato nativo, come proponeva DEV B+: il modulo di prova sta in un
    `<dialog>` aperto con l'attributo, e Chrome lo chiude solo se lascia
    partire il modulo. È una prova sola, con e senza script, misurata
    giusta in tutti i casi. Le spie della pagina in cattura (submit,
    `toggle`, `close`) non la vedono.
  - Su Chrome DevTools, in un documento senza script, la scrittura
    rimandata di 600 ms non parte, come sul main: «Esito non noto: la
    scrittura … non è ancora finita». Non cambia.

  Dal vivo, sui due motori, confrontati prima con un Invio vero: i due
  riquadri senza script. Nel set anche i casi che DEV B+ chiedeva di
  fissare, già giusti: un POST e un dialogo senza pulsante in un riquadro
  senza allow-forms (M3b), e un modulo messo con uno slot nel `<dialog>`
  di un componente (resta aperto). In unità: l'elemento di prova esce
  sempre dalla pagina (M3d), «0,0» e il pulsante senza `value` (M4b, M4c),
  la prova subito dopo il blocco del pulsante (M3b).
- **Il controllo mirato di DEV B+ su 2ecfa505**: nessun critico; un
  importante che c'era già sul main, due minori, un minore del giro prima
  e quattro buchi nei test.
  - `open` su Playwright passava da `browser_run_code_unsafe`, che dopo il
    codice aspetta un timer nella pagina (il «settle» del motore:
    `waitForCompletion` chiama `page.evaluate` con un `setTimeout`). Una
    pagina in cima servita con la CSP `sandbox` senza `allow-scripts` non
    fa partire quel timer: open aspettava 60 s e diceva il browser
    interrotto (DOC-KNOWN-LIMIT-OPEN-60S). Un file grezzo come quelli di
    raw.githubusercontent.com è una di queste pagine. Ora open usa
    `browser_navigate`, che aspetta il DOM e al più 5 s il load; il goto ha
    il tetto `--timeout-navigation 20000` (`kPlaywrightNavigationMs`),
    quello che aveva lo script. Titolo e indirizzo vengono dalla sezione
    Page della risposta. Senza la riga del titolo (un file di testo) il
    titolo era vuoto (poi non si scrive: sotto, su 4f772064). Senza la
    sezione, open e back li chiedono a uno snapshot di profondità 1, non a
    uno script. Con `browser_navigate` un indirizzo che scarica un file
    non dà errore: il motore lo scrive fra gli eventi, e lo strumento
    risponde «Apertura non riuscita» senza il nome del file (col Chrome di
    BrainiacPlus via CDP, invece, è un errore dopo 3 s: sotto, su
    4f772064).
  - Su Chrome DevTools, in un documento senza script, la scrittura
    rimandata di 600 ms non partiva mai, e la risposta diceva che il
    modulo poteva ancora partire (DT-NOSCRIPT-WRITE-NEVER-STARTS). Con
    un'origine opaca (sandbox senza `allow-same-origin`, riquadro o
    pagina) nessun altro codice tocca il documento e nessun dialogo può
    aprirsi: scrittura e Invio partono nella stessa chiamata, come su
    Playwright (falso, e tolto: sotto, su 4f772064). Con un'origine vera
    (`allow-same-origin`) i listener della
    pagina attorno sul campo girano durante la scrittura (misurato dal
    vivo, il caso PARENT-INPUT), e Chrome DevTools chiuderebbe da solo un
    loro dialogo: lo strumento non scrive, e lo dice («noscript»).
  - La prova dei moduli prendeva gli elementi da `doc.createElement`. Un
    riquadro con `sandbox="allow-scripts"` che lo sostituiva dava per
    «dialog» un elemento che si toglie da sé l'attributo `open`, e la prova
    diceva sì dove i moduli non partono (PROBE-LIE-BY-PAGE, caso E1): lo
    strumento mandava il suo submit e chiudeva il dialogo con «ok». Ora gli
    elementi vengono da `Document.prototype.createElement`, e se non sono
    veri i moduli non partono.
  - Senza pulsante, dopo il submit Chrome cerca di nuovo un pulsante
    d'invio acceso, e se il gestore del sito ne ha aggiunto uno l'invio
    parte con lui (FX-BUTTONLESS-RESEARCH, dal giro prima). Un dialogo si
    chiudeva con "" invece di «ok» (D2), e un POST andava all'action del
    modulo senza il nome, il valore e il formaction del pulsante (D4). Ora
    lo strumento fa lo stesso passo.
  - I buchi nei test: la pausa dopo la scrittura dove la pagina accende
    «Invia» in un timer (M2), il corpo di `scriptsRun` (M3), il dialogo di
    prova aperto con `show()` (M5b: chiudeva il popover aperto del sito) e
    l'elemento di prova rimasto in fondo a `<html>` (M6b). Ognuno ha ora un
    test che va rosso con la sua mutazione.

  Dal vivo, sui due motori: open di una pagina con la CSP sandbox, di un
  file di testo due volte e di un file da scaricare (sul codice di prima,
  Playwright: 60,8 s); i riquadri senza script; il riquadro che finge la
  prova; i casi D1-D4.
- **La revisione di DEV B+ su 4f772064** (dopo l'unione in main): un
  importante, quattro minori e sei buchi nei test.
  - Su Chrome DevTools la scrittura fatta subito in un documento senza
    script con un'origine opaca cadeva nella finestra in cui il motore
    chiude da solo ogni dialogo della scheda (DT-NOSCRIPT-IMMEDIATE-DIALOG-
    DISMISSED). L'origine opaca tiene il codice degli altri fuori dal
    documento, ma la pagina attorno vede lo stesso cosa fa la scrittura: il
    blur della finestra quando il fuoco entra nel riquadro, il load del
    riquadro dopo il POST, il beforeunload di un modulo con `target=_top`.
    Una sua conferma diventava un «no», un avviso si chiudeva, e il
    «Lasciare la pagina?» fermava il POST approvato, mentre la risposta
    diceva «invio chiesto al modulo». Ora in un documento senza script lo
    strumento non scrive, con ogni origine, e lo dice: «Non scritto»,
    chiedi alla persona di scriverlo lei. Strada scartata: la scrittura in
    una seconda chiamata con `dialogAction` vuoto. Dal codice del motore
    (non misurato): con un dialogo aperto chrome-devtools-mcp 1.13.0 smette
    di aspettare la navigazione, ma aspetta ancora la fine della
    valutazione (`WaitForHelper.waitForEventsAfterAction`), e un dialogo
    della pagina attorno nello stesso processo la fermerebbe finché la
    persona non risponde, fino ai 60 s del client.
  - Lo stesso per una pagina che nasconde i suoi script a «gli script
    girano?» (DT-SCRIPTSRUN-LIE-STEERS-PATH). Su Chrome DevTools la sua
    scrittura finiva nella stessa finestra (N4: la conferma del riquadro
    diventava un «no»). In cima, con un'origine vera, la risposta dava un
    perché falso, «non è isolata (sandbox con allow-same-origin)» (N7). Ora
    il perché dice cosa lo strumento ha visto: lì i suoi controlli non
    girano.
  - Su Playwright, col Chrome di BrainiacPlus collegato via CDP, il motore
    non vede l'evento dello scaricamento (`connectOverCDP` con
    `noDefaults`). `browser_navigate` verso un file da scaricare aspetta
    3 s e risponde con l'errore «Download is starting», senza eventi
    (PW-DOWNLOAD-EVENTS-NEVER-SEEN). Lo strumento riconosce quell'errore
    (`playwrightDownloadError`, solo la riga dell'errore prima del `Call
    log:`) e risponde come per gli eventi. La risposta dice anche che
    Chrome può aver salvato il file fra i suoi scaricamenti, come sul main.
    I 3 s restano.
  - Senza la riga `- Page Title:` il titolo non si sa: Playwright la toglie
    per un titolo vuoto, ma anche quando `page.title()` perde la corsa con
    un dialogo o con una navigazione (PW-MISSING-TITLE-READ-AS-EMPTY). La
    risposta diceva «Titolo:» vuoto per una pagina che il titolo lo ha. Ora
    non scrive la riga del titolo, e resta l'indirizzo.
  - Nome e valore del pulsante andavano in un campo nascosto in fondo al
    modulo, mentre un Invio vero li mette dove sta il pulsante
    (SUBMITTER-VALUE-APPENDED-LAST). Con un campo dello stesso nome dopo il
    pulsante l'ordine si rovesciava, e un server che legge un valore solo
    leggeva l'altro: R8 c'era già sul main, D18 col pulsante che il sito
    aggiunge. Ora il campo nascosto sta subito dopo il pulsante. Un
    pulsante fuori dal modulo (`form=f`) gli dà il suo attributo `form`.
  - I buchi nei test: un titolo preso fuori dalla sezione Page (V1b), il
    pulsante spento e il `<button>` di un `<select>` personalizzabile come
    pulsante dell'invio (V4a, V4b), `--timeout-navigation` (V5), il
    createElement del prototipo nella prova dei moduli (V3) e lo
    scaricamento sulla strada d'errore (V6). Ognuno ha ora un test, dal
    vivo dove la mutazione restava verde. Le case temporanee che Chrome
    ricreava in `/tmp` dopo il SIGTERM: il tearDown della prova dal vivo
    aspetta che Chrome esca, poi cancella e ricontrolla.

  Dal vivo, sul codice di prima (rossi come atteso): su Chrome DevTools il
  riquadro allow-forms, la pagina con la CSP sandbox, N1 (POST e
  CONFIRM-false) e N4 (FRAME-CONFIRM-false); sui due motori R8 e D18
  (`amount=250&go=default&go=pay`); su Playwright lo scaricamento con
  l'errore grezzo del motore. Verdi già prima: S2, S3a-S4b, l'indirizzo
  che non risponde (20 s, poi l'apertura dopo riesce), R9 e il pulsante
  con `form=f`.
- **La revisione di DEV B+ su a55e1350** (dopo l'unione in main): un
  importante, regressione rispetto a 2df9f90d, tre minori (due c'erano già)
  e due buchi nei test.
  - Il campo nascosto col valore del pulsante, messo accanto al pulsante,
    restava senza modulo quando il parser aveva legato il pulsante a un
    modulo che non lo contiene: un `<form>` fra `<table>` e `<tr>`, un
    modulo per riga dentro `<tr>`, un `</div>` che chiude prima del
    pulsante (SUBMITTER-HIDDEN-OUTSIDE-PARSER-FORM). Un campo messo da uno
    script prende il modulo solo dai suoi antenati, e Chrome non lo
    mandava: la riga «aggiorna/elimina» arrivava senza `action`, mentre la
    risposta diceva «invio chiesto». Ora, se il campo non ha quel modulo,
    prende l'id del modulo; senza id, o con un id che porta a un altro
    elemento, va dentro il modulo come sul main. Il valore arriva sempre;
    senza id l'ordine è quello del main (il valore del pulsante prima dei
    campi della riga, dove un Invio vero lo manda dopo).
  - Su Chrome DevTools «noscript» passa anche lui dal `JSON.stringify` della
    pagina: una pagina con gli script poteva farlo dire alla sua scrittura in
    coda, e «Non è partito niente» era falso, perché il POST partiva 600 ms
    dopo (DT-FORGED-NOSCRIPT-SAYS-NOTHING-SENT). Ora, dopo «noscript», lo
    strumento aspetta e guarda il segno della scrittura come dopo «queued»:
    con il segno risponde com'è finita, senza segno «Non scritto». Costa
    circa 1,5 s in più a ogni «Non scritto» vero (di più su una pagina
    pesante: sotto, su ad0ed336).
  - Una pagina della stessa origine che fa girare il controllo «gli script
    girano?» di un riquadro senza script teneva ferma la pausa dopo la
    scrittura: su Playwright la chiamata arrivava ai 60 s del client, che
    chiude la sessione (SAME-ORIGIN-PARENT-FAKES-SCRIPTS). Ora la chiamata
    del motore ha un tetto col timer del motore, fuori dalla pagina
    (`kPlaywrightWriteStallMs`, 20 s): poi «Esito non noto», l'Invio può
    ancora partire, e la sessione resta (una pagina solo occupata si
    aspetta: sotto, su ad0ed336). Su Chrome DevTools la risposta resta «la
    scrittura non è ancora finita».
  - Su Chrome DevTools un open di un indirizzo che scarica un file, anche
    dopo un 302, finisce con `net::ERR_ABORTED` e Chrome salva il file; la
    risposta era solo l'errore del motore (DOWNLOADS-SAVED-WITHOUT-NOTICE).
    Ora dice che succede anche con uno scaricamento, che Chrome può averlo
    salvato, e di non riaprirlo alla cieca. Restano senza avviso gli
    scaricamenti che la pagina fa partire da sé e, su Playwright, un file
    che arriva dopo il tetto dei 20 s.
  - I buchi: la sola scrittura, senza Invio, in un riquadro senza script
    (il mutante W1sx passava ogni test: su Chrome DevTools il blur della
    finestra attorno apriva una conferma, e il motore rispondeva «no»).
    Ora un test dal vivo lo fissa. Il tearDown della prova dal vivo non
    verificava niente: ora un test fallisce se la sua casa resta, e alla
    fine della corsa una casa ricreata si cancella e la corsa fallisce.

  Dal vivo, sul codice di prima (rossi come atteso): T1, T3 e T8 senza il
  valore del pulsante sui due motori; il «noscript» finto con «Non è
  partito niente» e il POST; il riquadro che finge gli script, 61,9 s su
  Playwright; l'open di un file su Chrome DevTools senza avviso. Verde già
  prima: la sola scrittura senza script.
- **La revisione mirata di DEV B+ su ad0ed336** (dopo l'unione in main): le
  quattro correzioni chiudono i loro problemi, e le pagine normali non sono
  più lente. Quattro minori e tre buchi nei test.
  - Dopo «noscript», un dialogo aperto della pagina attorno o un suo cambio
    di percorso (un `replaceState`, anche durante il tempo in cui il modello
    pensa) trasformavano il «Non scritto» vero in un «Esito non noto» che
    parlava di una scrittura mai fatta: «dopo la scrittura… la pagina è
    cambiata, forse per l'invio», «mentre si scriveva… o lo si inviava»
    (DT-NOSCRIPT-WAIT-SAYS-WRITTEN). Ora la risposta cambia solo quando si
    vede il segno di questa scrittura, nell'albero o nella console. Senza
    segno resta «Non scritto», e aggiunge a parte che intanto il sito ha
    aperto una finestra o che l'indirizzo è cambiato. Una pagina che finge
    «noscript» e apre un dialogo o cambia indirizzo prima della lettura del
    segno riceve anche lei «Non scritto»: limite noto, su se stessa.
  - Il limite del «noscript» finto era scritto troppo stretto: non servono
    stato e segno falsi, basta allungare il timer della scrittura dello
    strumento oltre l'attesa di 1,5 s (DT-FORGED-NOSCRIPT-DELAYED-WRITE).
    Corretto in «Limiti noti». L'attesa costa di più su una pagina pesante:
    5,1 s contro 0,8 s su 4.000 righe, per una lettura dell'albero in più.
  - Il tetto di 20 s su Playwright scattava anche su un gestore del sito
    lento ma legittimo (un XHR sincrono di 25 s, un ciclo di 25 s nel
    submit): la scrittura finiva poco dopo e il POST partiva, ma la
    risposta diceva «Esito non noto» (PW-STALL-CAP-CUTS-SLOW-HANDLERS). Ora,
    dopo il tetto, uno script banale nello stesso riquadro dice se la
    pagina è occupata: risponde solo quando è libera, e intanto la
    scrittura finisce col suo esito vero. Solo una pagina che risponde
    subito, con la scrittura ferma, dà «stalled», dopo altri 2 s
    (`kPlaywrightStallGraceMs`). Una pagina occupata oltre i 60 s del client
    chiude la sessione, come prima del tetto. Tolta dal commento la
    premessa «una scrittura vera finisce in meno di un secondo».
  - Due dichiarazioni nuove stavano fra un commento di documentazione e il
    codice che documenta (DOC-COMMENTS-MISATTACHED): rimesse a posto.
  - La nota di un open interrotto parlava solo di scaricamenti, ma anche un
    204 senza contenuto finisce con `net::ERR_ABORTED`: ora dice le due
    cause, e che la pagina resta quella di prima.
  - I buchi: il ripiego del campo nascosto quando l'id del modulo porta a
    un altro elemento (il mutante M6 passava dal vivo: P1, un `<div>` con lo
    stesso id prima del modulo, e P2, due moduli per riga con lo stesso id)
    e `getAttribute("id")` contro `form.id` (M5: P3, un modulo con un campo
    che si chiama id). Ora sono casi dal vivo.

  Dal vivo, sul codice di prima (rossi come atteso): M1, la pagina attorno
  che cambia percorso ogni 400 ms, con «Esito non noto… la pagina è
  cambiata»; il gestore che tiene occupata la pagina 22 s su Playwright,
  con «Esito non noto» e il POST partito. Verdi già prima: P1, P2 e P3.
- **La lettura fuori dall'isolate dell'interfaccia** (spec
  `2026-11-23-browser-lettura-isolate-design.md`, approvata da DEV B+ con
  le sue cinque aggiunte):
  - `read`, `tabs` e, su Chrome DevTools, la lettura dell'esito delle
    scritture (segno nell'albero e nella console, dialoghi, valore del
    campo) girano in un lavoro, un isolate per lavoro (strada A). Il motore
    dà la riga JSON-RPC intera (`McpClient.callToolRaw`): oltre 1 MB non si
    decodifica sull'isolate dell'interfaccia, e l'id viene dalla cornice.
  - Il tetto (`kBrowserJobCap`, 10 s) conta il lavoro dell'isolate, non
    l'attesa del motore mentre il lavoro chiede i verdetti dei campi
    segreti: un motore lento non è una pagina troppo pesante. Al tetto
    l'isolate si uccide con `Isolate.immediate`, che ferma anche un ciclo
    stretto e una RegExp che torna indietro (§11.1 della spec, provato in
    JIT e AOT); un test controlla che dopo il tetto il lavoro non mandi
    più niente.
  - Un errore del lavoro, un isolate morto, un messaggio che non si capisce
    o una pagina oltre 250.000 nodi danno «la pagina è troppo pesante da
    leggere» e nessuna mappa, mai il testo del motore: il ripiego sul testo
    con la cornice non c'è più, neanche su Chrome DevTools. Una scrittura
    con invio il cui esito non si legge dice che l'invio può essere partito.
  - Un lavoro per sessione: uno nuovo annulla quello che gira, e una
    lettura scrive la mappa solo se nessuna lettura più nuova e nessuna
    azione sulla pagina (`forgetElements`) è venuta dopo; altrimenti
    risponde che non vale, senza righe né ref.
  - Misure del 2026-11-23, su questa macchina (JIT dei test):
    - pagina di 100.000 paragrafi, dal vivo: la pausa più lunga
      dell'interfaccia durante `read` da 647 a 9 ms su Playwright e da 465
      a 24 ms su Chrome DevTools; la lettura dura come prima (2,5 e 4,8 s);
    - pagina piccola, 20 letture in linea e 20 nell'isolate, alternate:
      Playwright 509,7 contro 510,5 ms di media (P95 513 e 514), Chrome
      DevTools 106,2 contro 106,5 (P95 107 e 107). L'isolate costa meno di
      1 ms, sotto i 10 ms oltre i quali la spec passava alla strada B;
    - le 16 letture vere del 2026-11-21, 20 volte per modo
      (`dart run tool/browser_read_jobs_bench.dart <cartella>`): uscite
      uguali in linea e nell'isolate; lavoro P95 38,4 ms, massimo 43,8 ms
      (Wikipedia e MDN, circa 600 KB). Il tetto lascia più di 200 volte
      quel margine;
    - memoria (§11.2): senza tetto dei nodi una lettura sintetica di 32 MB
      faceva da 500.000 a 550.000 nodi e alzava il picco del processo di
      400-500 MB. La lista di 60.000 voci con link (153.000 nodi su
      Playwright) si legge ancora col tetto.
  - Il tetto scatta presto (DEV B+, 2026-11-23). I parser di testo dei due
    motori facevano prima tutte le righe della risposta (Playwright tre
    volte), e un albero di Chrome DevTools si decodificava tutto prima che
    il tetto potesse contare. Ora le righe si leggono una alla volta, con
    gli stessi risultati su 40.000 ingressi generati. Una riga grezza di
    Chrome DevTools con più chiavi `"id":` del tetto (più 64 di margine)
    fallisce prima della decodifica: il testo della pagina sta in stringhe
    JSON con le virgolette protette e non può scrivere quella chiave. Picco
    in più sopra quello di partenza, misurato in AOT (`dart compile exe`,
    il codice della release) con una riga di 31-32 MB:

    | Ingresso | Prima (96fc2754) | Ora |
    |---|---|---|
    | Playwright, nodi minuscoli (`- a`) | +349 MB, 1,16 s | +0 MB, 0,61 s |
    | Playwright, paragrafi corti | +67-74 MB | +21-25 MB |
    | Playwright, paragrafi lunghi (145.000 nodi, si legge) | +148 MB, 2,4 s | +110 MB, 2,1 s |
    | Chrome DevTools in testo, nodi minuscoli | +71 MB, 0,86 s | +81 MB, 0,49 s |
    | Albero di Chrome DevTools, nodi minuscoli | +421 MB, 0,59 s | +0 MB, 11 ms |
    | Albero di Chrome DevTools, paragrafi corti | +246 MB, 0,46 s | +0 MB, 23 ms |
    | Albero di Chrome DevTools sotto il tetto (si legge) | +162 MB, 1,8 s | +163 MB, 1,7 s |

    In JIT (`flutter test -P perf`, test `32 MB di lettura: il picco di
    memoria`) i nodi minuscoli passano da +389 a +2 MB; lì il test chiede
    meno di 150 MB.
  - Ogni chiamata ha un massimo scritto (DEV B+, 2026-11-23): `read` e
    `tabs` stanno in `kBrowserReadDeadline`, 50 s per motore, trasporto,
    lavoro e verdetti insieme. Un tetto di 30 s faceva fallire la lettura di
    club.example nella suite dal vivo: lì `browser_snapshot` di Playwright
    risponde dopo 30,0 s, ogni volta, e bene. Il motivo è il motore, non il
    lavoro (sonda headless con una home temporanea, 2026-11-23):
    - In fondo alla pagina c'è una mappa di Google Maps in un iframe con
      `loading="lazy"`, 8.395 px sotto la cima. Chrome non la carica finché
      nessuno ci scorre, quindi quel frame non ha un documento.
    - La lettura «ai» di Playwright (`ariaSnapshotJSONForFrame` in
      playwright-core 1.64, dentro @playwright/mcp 0.0.83) cerca
      `body,frameset` in ogni iframe dell'albero. Se non lo trova riprova a
      1, 2, 4 e 8 s, fino al tetto della chiamata.
    - `browser_snapshot` non passa un tetto: vale quello di default di
      Playwright, 30 s. Allo scadere il motore lascia vuoto quell'iframe e
      risponde col resto della pagina. `--timeout-action` non tocca questa
      attesa.
    - Prova: con un tetto di 3 s la stessa lettura dura 3,0 s, con 12 s dura
      12,0 s, e il testo è lo stesso (27.992 caratteri). Con l'iframe
      portato nella vista la lettura dura 44 ms, e `browser_snapshot` 25 ms.
    - Il lavoro su quella pagina sta sotto il millisecondo.

    Per questo `kBrowserJobCap` resta 10 s. `kBrowserReadDeadline` è 50 s:
    i 30 s del motore, i 5 dei verdetti e i 10 del lavoro.

    La scelta di DEV B+ (2026-11-23): un tetto proprio per lo snapshot di
    Playwright, 8 s (`kPlaywrightSnapshotSeconds`, col motivo nel doc). Il
    motore non ha un'opzione per lo snapshot solo, quindi è il tetto di
    default delle sue pagine, dato da un file che carica per ogni scheda
    (`--init-page`, `kPlaywrightInitPageScript`, riscritto a ogni avvio in
    `~/.brainiac/browser/.mcp/`). Le azioni del motore (5 s), la
    navigazione (60 s) e gli script di BrainiacPlus passano tetti loro,
    quindi cambia solo lo snapshot, anche quello delle risposte a un clic.
    Se lo snapshot è arrivato al tetto e la lettura ha un iframe vuoto,
    l'ultima riga lo dice (`kBrowserFramesNotLoaded`); lo strumento non
    scorre la pagina, quindi la riga dice cosa manca e perché. Dal vivo,
    una pagina con un iframe lazy 12.000 px sotto la cima: 30.028 ms senza
    il tetto, 8.013 ms con. Una lettura nostra con un tetto suo resta per
    dopo, se gli 8 s non bastano.

    Al tetto della chiamata il lavoro si ferma, la mappa dei ref si
    dimentica e un risultato tardivo non la scrive più. L'attesa dei
    verdetti ha `kBrowserVerdictsTimeout` (5 s): senza verdetto i campi si
    coprono. Ogni lettura dell'esito di una scrittura su Chrome DevTools ha
    `kBrowserOutcomeDeadline`, 30 s, e oltre vale come esito non noto. Una scrittura con
    invio su Chrome DevTools sta quindi al più in: lo script (60 s del
    client MCP), l'attesa di 1,5 s, il segno nell'albero, la console e il
    dialogo (30 s ciascuno), cioè circa due minuti e mezzo nel caso
    peggiore. I 60 s del client MCP restano l'unico tetto delle chiamate
    che agiscono sulla pagina: open, back, click e la scrittura stessa.
  - `BROWSER_JOBS=inline` fa girare le suite del browser
    (`browser_tool_test`, `browser_interaction_test`, `agentic_runner_test`)
    col lavoro in linea: passano nei due modi.
- **Limiti noti**: su Playwright una pagina in cima con la CSP `sandbox`
  senza `allow-scripts` si apre e si legge, ma ogni azione del motore e
  ogni script di BrainiacPlus aspetta dopo di sé un timer della pagina che
  lì non scatta. Un clic arriva ai 60 s del client, e una scrittura dice
  dopo 60 s «Non scritto: non riesco a verificare che non sia un campo
  password», come sul main; un Invio vero lì invia. Su Chrome DevTools, in
  un documento senza script, con ogni origine, lo strumento non scrive e lo
  dice (sopra, su 4f772064): un Invio vero lì invia, e lo fa la persona.
  La prova dei moduli può ancora mentire su una pagina che cambia i
  prototipi stessi (`Element.prototype.hasAttribute`, E1p). «Gli script
  girano?» si fida di `EventTarget.prototype.addEventListener` e
  `dispatchEvent`: una pagina che li cambia per nascondere i suoi script su
  Chrome DevTools riceve «Non scritto», dove il main scriveva; su
  Playwright perde la pausa dopo la scrittura (E2). Una pagina della stessa
  origine che lo fa girare in un riquadro senza script riceve su Playwright
  «Esito non noto» dopo circa 22 s, su Chrome DevTools «la scrittura non è
  ancora finita»; un Invio vero lì invia. Su Chrome DevTools una pagina con
  gli script che falsifica lo stato dello script può ancora far dire «Non
  scritto» a una scrittura dello strumento che parte dopo: le basta
  ritardarne il timer oltre l'attesa di 1,5 s, o toglierne il segno, o
  aprire un dialogo o cambiare indirizzo prima della lettura del segno, su
  se stessa. Su
  Playwright via CDP un indirizzo che scarica un file risponde dopo 3 s, e
  Chrome può salvare il file fra gli scaricamenti della persona, come sul
  main; gli scaricamenti che la pagina fa partire da sé non li dice nessun
  motore. Un pulsante che il parser lega a un modulo senza id che non lo
  contiene manda il suo valore prima dei campi della riga, come sul main.
  Su Chrome DevTools senza script si
  riconoscono solo i
  nomi e i pallini di Chrome. Una password vuota, o un campo della carta con
  un nome qualunque, non si riconosce lì; ogni scrittura però chiede. Su
  Chrome DevTools fra l'ultimo controllo del punto e il clic
  passano circa 130 ms. Una pubblicità che si apre e si chiude più in fretta
  può prendere il clic che la persona ha approvato: nella prova dell'ottavo
  giro, 1 clic su 24. Su Chrome DevTools senza script,
  una conferma sincrona tiene fermo `press_key` fino al tetto di 60 s del
  client, che chiude la sessione. Un codice a caselle di una cifra
  ciascuna non si riconosce come segreto. Un campo che sembra segreto solo
  per nome o etichetta rifiuta la scrittura invece di chiedere alla
  persona. Una riga del motore oltre 64 KB si taglia: un ref di Playwright
  dopo un nome così lungo si perde, e l'elemento non si clicca. Una parola da
  segreto a metà di un'etichetta di più di 512 caratteri non si vede. Su
  Chrome DevTools gli script girano nel mondo della pagina, che serializza i
  risultati con un suo `JSON.stringify`: la pagina può falsificare i propri
  controlli (punto del clic, campi segreti), cioè mentire su se stessa. Il
  segno della scrittura è un elemento della pagina per 10 s e un messaggio
  della sua console: la pagina può vederlo, toglierlo o falsificarlo (un suo
  `console.debug`), e allora l'esito non si sa o è il suo. Più di 10.000
  messaggi della pagina dopo il segno lo spingono fuori dalla console. Un
  dialogo che il sito apre più di 300 ms dopo la lettura dell'esito non si
  vede. Un campo segreto nascosto alla lettura stessa (`hidden`,
  `display:none`, un `details` chiuso) entra ancora nei nomi di altri
  controlli (MCU-6). Una pagina il cui albero supera 32 MB (circa 110.000
  voci con link su Chrome DevTools) non si legge: la risposta si scarta.
  Un annullo dei tasti che arriva più di circa 65.000 microtask dopo il
  keydown (quattro svuotamenti, e si rilegge dopo ognuno), o uno «Invia»
  spento dopo più di circa 49.000 (tre), non si vede in tempo: il modulo
  parte (ENTER-DRAIN-CAP). Un «PIN Code» senza parole da
  indirizzo resta coperto anche quando è il CAP indiano. Su Chrome DevTools
  con gli script la pagina può falsificare ogni risposta dei suoi script,
  compresa «choice»: la card della scelta dice allora che un invio è già
  stato chiesto. L'Invio dello strumento non ha tutte le azioni di quello
  vero (DEV B+, r16, ENTER-NO-DEFAULT-ACTIONS): in un'area di testo non
  scrive l'a capo e non manda il beforeinput `insertLineBreak`, e in un
  campo `search` non manda l'evento `search`; un widget che agisce solo su
  quelli non riceve l'Invio, e la risposta dice «con Invio sul campo». Se il
  keydown del sito sposta il fuoco su un altro campo dello stesso modulo, un
  Invio vero invia da lì; lo strumento si ferma e dice che il sito ha
  gestito il tasto (ENTER-FOCUS-MOVED): nessun doppio invio, ma il modulo
  non parte. Un albero di pulsanti senza nome annidati costa ancora circa
  1,6 s per lettura per 9 MB (il resto di DOS-LABEL-NEST): l'etichetta di
  ogni nodo si calcola due volte, ma ora nell'isolate del lavoro: la paga
  lo strumento, non l'app. Una pagina di più di 250.000 nodi non si legge
  e risponde «troppo pesante» (la pagina di R16-DOS-BIG-SNAPSHOT, 2.500 ×
  200 paragrafi, è una di queste). Restano sull'isolate dell'interfaccia:
  il trasporto MCP (divisione in righe e UTF-8, fino a 32 MB), la
  decodifica delle risposte sotto 1 MB, quelle delle azioni (open, back,
  click, type: il dialogo e le righe della pagina), e `list_pages` prima di
  ogni strumento della pagina su Chrome DevTools, che con titoli enormi è
  grande (DEV B+ ha misurato 66-69 ms con 31 MB). L'isolate del lavoro ha
  lo stesso heap dell'app: un albero di Chrome DevTools sotto il tetto si
  decodifica ancora tutto, fino a circa +163 MB per una risposta di 31 MB.
  Una scheda col titolo enorme fa scartare ogni risposta di Playwright:
  lo strumento la trova dalla porta di debug del Chrome di BrainiacPlus e
  chiede con una card se chiuderla (spec 2026-11-23 scheda col titolo
  enorme). Sul Chrome di tutti i giorni, senza una porta nostra, resta il
  messaggio che chiede alla persona di chiudere le schede.
  Su Playwright ogni lettura di una pagina con un iframe `loading="lazy"`
  fuori dalla vista dura circa 8 s, il tetto dello snapshot: il motore
  aspetta un documento che non arriva (sopra, il caso di club.example), e
  quel riquadro manca dalla lettura. Una pagina il cui documento principale
  non risponde in 8 s non si legge. Un gestore del submit del sito che annulla dopo
  un `await` già risolto, più una libreria più avanti nel percorso che
  prende ogni submit non annullato (l'osservatore dei moduli di Turbo, il
  «wait for tags» di un tag manager): con un Invio vero la continuazione
  annulla prima della libreria, e parte una richiesta sola. Con lo
  strumento la libreria prende il submit prima, partono la sua richiesta e
  quella del sito, e la risposta dice «gestito da sé» (ventiduesimo giro,
  importante 2; uguale al main). Lo stesso con ogni gestore più avanti
  che prende un evento non annullato: il `onSubmit` di React o di React
  Router alla radice, un router dei clic delegato su document. Se il
  validatore del sito rifiuta il modulo dopo l'await, il modulo parte lo
  stesso con la libreria (DEV B+, ENTER-AWAIT-CANCEL-LATER-LISTENER-TWICE,
  casi A24, A25 e A26). I casi di Turbo e del tag manager sono nel set dal
  vivo come limite noto, coi loro controlli: con la sola libreria lo
  strumento fa come un Invio vero. Nel POST nativo la voce del pulsante va
  in fondo al modulo e non al suo posto; un `<input type=submit>` senza
  `value` manda un valore vuoto invece dell'etichetta di Chrome; un
  pulsante che il sito spegne o toglie nel suo gestore del submit si
  manda lo stesso (ventiduesimo giro, minore 4).
