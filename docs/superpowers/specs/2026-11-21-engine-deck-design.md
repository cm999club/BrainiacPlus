# Pagina Motore: la card grande è il motore che guardi — design

Data: 2026-11-21. Ramo: `feat/engine-deck` (da main `f2db7b83`).

Richiesta dell'utente (testuale): «Migliora la visibilità delle car del
motore ai, la card selezionata deve eserre più grande con dettalgi e con il
selettore del dropdown per ogni tipo di motore, mentre quelle disattivate e
appaiono più piccole ridotte in una colomma di lato alla cadd pincipale
aelzionata, ogni cand exansa dovra avere dei bittoni azione per azionare,
riavviare, vederel il log, ed anche pfima le informazioni del motore».

Scelte dell'utente, nella conversazione:
- **B**: la card grande è il motore *che guardi*; il motore *in uso* cambia
  solo col pulsante «Usa questo motore». Un clic su una card piccola non
  cambia mai il motore in uso.
- **Strada 1**: un componente nuovo al posto delle quattro schede e della
  card del motore in uso, con un controllo unico per avviare, fermare e
  riavviare ogni motore.

Tutto il resto di questo documento, dove non è una frase dell'utente, è una
scelta mia: è segnato «(scelta mia)» quando non discende dal codice.

## 1. Intento e perché

Oggi le informazioni di un motore stanno nelle quattro schede in fila
(`engine_picker.dart`), i comandi nella card del motore in uso sotto
(`runtime_hero_card.dart`), il modello di DS4 e Qwen in quella card ma
quello di Ollama e Personalizzato nella colonna di destra («Modelli»,
`ModelPickerSection`), il log in un link a parte e solo per il motore in uso
e solo per DS4/Qwen (`engine_log_link_row.dart`). Riavviare non esiste:
succede solo come effetto del cambio di modello. L'utente vuole vedere bene
un motore alla volta, con tutto quello che lo riguarda nello stesso posto:
prima chi è, poi il modello, poi i comandi.

## 2. Obiettivi

1. **Una card grande** per il motore che guardi. Dall'alto:
   1. intestazione: logo del servizio (`EngineMark`/`ServiceMark`, regola
      in `.claude/CLAUDE.md` «Loghi dei modelli»), nome, stato
      (Acceso/Spento/Avvio…/Arresto…/Riavvio…), il segno «In uso» se è il
      motore in uso;
   2. **informazioni**: il server e l'indirizzo, la spiegazione che oggi è
      «Come funziona» (`EngineProfile.explanation`), poi le righe Dove vive ·
      Architettura · Velocità · Avvio · GPU (`engine_profiles.dart`), per
      Ollama anche «In memoria»;
   3. **modello**: il menu del modello per quel tipo di motore (§6);
   4. **azioni** (§5): «Usa questo motore» quando non è in uso, Avvia o
      Ferma, Riavvia, Log, Prova la connessione;
   5. sotto le azioni, i loro esiti (messaggi, errori, la prova).
2. **Tre card piccole** in colonna accanto alla grande: logo, nome, stato,
   il modello in una riga, «In uso» se lo è, e solo l'azione urgente quando
   c'è (la `GpuBlockNote` di oggi: «Ferma Qwen», «Togli X da Ollama»). Un
   clic su una card piccola la porta in grande; il motore in uso non cambia.
3. **All'apertura** della pagina Motore la grande è il motore in uso. Il
   motore guardato vive solo in memoria finché resti nella pagina
   (scelta mia: niente da salvare, niente sorprese alla riapertura).
4. **Un controllo unico** per avvio, arresto e riavvio, con uno stato di
   attività per motore, usato da tutti i pulsanti che oggi fanno queste
   cose: la card grande, l'azione urgente delle piccole, Avvia/Ferma della
   riserva in «Instradamento», le note della GPU (§7).
5. **Riavvia** per DS4, Qwen e Ollama (§5).
6. **Log per ogni motore** che ne ha uno (§8).
7. **Un modello per motore**: Personalizzato smette di condividere il campo
   del modello con Ollama (§6.4).
8. **Uno stato per motore**, da una fonte sola, uguale nella grande e nelle
   piccole (§9).

## 3. Non obiettivi

- Nessun cambio a instradamento, riserva, modelli per agente, motori cloud
  per progetto (`cloud_projects_section.dart`), IMMAGINI, COME RISPONDE: si
  spostano solo se lo dice §10. «Modelli di Ollama» e «Installazione di
  Ollama» cambiano solo dove lo dicono §6.3 e §5.5.
- Nessun cambio dentro gli script `~/ai/scripts/ds4ctl` e `qwenctl`: le
  attese che mancano (§5.3) si fanno nell'app.
- Il consiglio «ollama serve» fuori dalla pagina Motore (presenza, pannello
  chat) resta com'è: è un seguito, segnalato a parte. Nella pagina Motore
  sparisce ovunque, anche in «Modelli di Ollama» (§5.4, §5.5).
- Rizzo Flow (motore delle decisioni) tiene i suoi comandi di oggi.
- Nessun motore nuovo, nessun cambio a `LocalAiBackend`.

## 4. Anti obiettivi (fallimenti anche se «funziona»)

- Due indicatori dello stesso motore che si contraddicono.
- Un clic su una card piccola che cambia il motore in uso.
- Fermare o riavviare un motore mentre un agente o una chat lo usa, senza
  chiedere.
- Un comando come root costruito con una shell (`runInShell`) o con
  argomenti variabili.
- DS4 e Qwen accesi insieme sulla GPU.

## 5. Azioni per motore

| Motore | Avvia / Ferma | Riavvia | Log | Prova la connessione |
| --- | --- | --- | --- | --- |
| DS4 | `ds4ctl` (come oggi, `Ds4ControlService`) | Ferma, attesa, Avvia col modello scelto | sì | sì |
| Qwen | `qwenctl` con `QWEN_MODEL` (come oggi) | Ferma, attesa, Avvia col GGUF scelto | sì | sì |
| Ollama | servizio di sistema: `pkexec systemctl start|stop ollama.service` | `pkexec systemctl restart ollama.service` | sì, dal journal | sì |
| Personalizzato | — (server remoto) | — | — | sì |

### 5.1 «Usa questo motore»

Rende in uso il motore guardato con la strada di oggi
(`_selectBackendPreset`, `ai_services_tab.dart`). Non avvia niente (scelta
mia: la card dice subito se è spento e offre Avvia). Se c'è lavoro in corso
(`collectRunningWork`) chiede prima, come i menu del modello oggi.

### 5.2 Conferme

- Ferma, Riavvia e un cambio di modello che riavvia chiedono conferma
  quando **quel motore** ha lavoro in corso, e dicono quale; altrimenti DS4
  e Qwen non chiedono (come oggi la card del motore in uso) — scelta mia,
  per non aggiungere un clic a ogni gesto.
- Un motore ha lavoro in corso (scelta mia) se:
  - una chiamata aperta (chat, compito, ricerca) va al suo indirizzo: le
    chiamate aperte portano già `backendUrl`;
  - oppure è il motore in uso e c'è un compito in background attivo: i
    compiti non portano il motore, e tra una chiamata e l'altra usano quello
    in uso;
  - oppure un compito attivo ha un modello per agente su quel motore.
  La riserva non conta: entra solo se il principale non risponde.
  `collectRunningWork` resta la lista di tutto; la regola per motore la
  filtra.
- Ollama chiede sempre conferma prima di Ferma e Riavvia, perché è la
  riserva di default e perché segue la finestra della password.

### 5.3 Riavvio e attese

Riavvia = Ferma, poi attesa finché il processo non c'è più **e** la porta
non risponde (massimo 60 s, come `ds4ctl`), poi Avvia col modello scelto.
Serve perché `qwenctl stop` dice «fermato» entro 10 s anche se
`llama-server` è ancora vivo: senza attesa il nuovo modello partirebbe
mentre il vecchio tiene la VRAM. Se l'attesa scade, l'azione si ferma e lo
dice; non avvia.

### 5.4 Ollama come servizio

Su questa macchina Ollama è `/etc/systemd/system/ollama.service`
(`User=ollama`, `Restart=always`, override con
`HSA_OVERRIDE_GFX_VERSION=12.0.0`): l'utente non può fermarlo né
ucciderlo, systemd lo riavvia. Avvia/Ferma/Riavvia passano da `pkexec` con
argomenti fissi, sul modello di `PackageService`
(`lib/core/platform/package_service.dart`): finestra della password di
sistema, 2 minuti di attesa, uscita 126 = «annullato». Mai
`local_ai_installer.dart` (usa `runInShell`). Se l'unità
`ollama.service` non esiste (altre macchine), i pulsanti non compaiono e la
card dice come si avvia Ollama lì. Il testo «ollama serve» nella pagina
Motore sparisce: avvierebbe un secondo Ollama come utente, con altri
modelli e la stessa porta.

### 5.5 Ollama fermo non è Ollama mancante

Oggi «Installazione di Ollama» e «Modelli di Ollama» trattano un Ollama che
non risponde come non installato: offrono «Installa Ollama» e «Installa con
snap» (uno snap litigherebbe col servizio per la porta 11434) o consigliano
«ollama serve». Con Ferma nella card, un Ollama fermo diventa normale. Le
due sezioni distinguono (scelta mia) con lo stesso controllo di §5.4
(l'unità `ollama.service` esiste): servizio fermo → «Ollama è fermo»,
nessun pulsante d'installazione, rimando ad Avvia nella card; unità
assente e nessuna risposta → come oggi.

## 6. Il modello, per tipo di motore

1. **DS4**: `Ds4ModelDropdown` (oggi nella card del motore in uso), con le
   sue regole: GGUF sul disco più il catalogo in grigio, riavvio se DS4 è
   acceso, conferma se c'è lavoro in corso. Vale anche se DS4 non è in uso.
2. **Qwen**: `QwenModelDropdown` (normale / abliterated / turbo), stesse
   regole. `qwenLoadedModelProvider` oggi dipende dallo stato del motore in
   uso: deve leggere lo stato di Qwen (§9), perché la card può guardare
   Qwen mentre in uso c'è DS4.
3. **Ollama**: un menu dei modelli di chat installati, con `ModelMark`.
   Salva `ollamaModelName` come oggi. Trovare e scaricare un modello nuovo
   (scelta mia) si sposta in «Modelli di Ollama», la sezione a tutta
   larghezza che oggi elenca gli installati: vi arrivano da «Modelli» i
   «Consigliati per il tuo sistema» coi loro «Scarica», il menu del
   catalogo e il campo «Altro modello, per nome», con lo scaricamento che
   oggi fa «Scarica <modello> · N GB» di «Installazione di Ollama». Quella
   sezione tiene solo Installa e Aggiorna Ollama. La card grande ha un link
   «Tutti i modelli» che porta a «Modelli di Ollama». Il nome da scaricare
   non passa più dal campo del modello della pagina
   (`_modelController`): lo dà la riga su cui premi «Scarica».
4. **Personalizzato**: l'indirizzo (campo e «Salva», come oggi), poi un
   menu dei modelli che il server elenca su `/v1/models`, con un campo
   libero se il server non elenca niente. Salva un campo **nuovo**,
   `customModelName`: oggi Personalizzato e Ollama scrivono lo stesso
   `ollamaModelName`, così cambiare l'uno cambia l'altro e, senza
   `aiFallbackModel`, anche la riserva Ollama. Migrazione: alla prima
   lettura, se `customModelName` manca e il preset in uso è `custom`, si
   copia `ollamaModelName` (scelta mia). La risoluzione del modello di
   Personalizzato (`local_ai_presets.dart`) legge il campo nuovo.
5. Il riquadro «Modelli» della colonna di destra sparisce: il suo
   contenuto è nella card grande. `PinnedModelNote` non serve più.

## 7. Il controllo unico

Oggi ci sono tre strade senza uno stato comune: DS4 dentro lo stato privato
della card del motore in uso (`_RuntimeHeroCardState._lifecycle`), Qwen con
`qwenControlActivityProvider` e `LocalServerControls`, la riserva e le note
della GPU con `engineControlProvider` (che non ha `restart()`). Il design
le unisce in un controllo (nome al costruttore) che:
- espone per ogni motore l'attività in corso (niente, Avvio…, Arresto…,
  Riavvio…) e l'ultimo esito;
- ha `start`, `stop`, `restart` per DS4, Qwen e Ollama;
- tiene i controlli di oggi: DS4 non parte se c'è Qwen e viceversa
  (`EngineControl`, `Ds4ControlService`), una sola azione alla volta per
  motore, e mai uno `ds4ctl stop` doppio (chiude DS4 senza salvare la
  cache);
- è l'unica strada usata da: card grande, azione urgente delle piccole,
  menu del modello di DS4 e Qwen (il loro riavvio), Avvia/Ferma della
  riserva, `GpuBlockNote`;
- e anche, fuori dalle Impostazioni (scelta mia, per sicurezza): «Ferma
  Qwen», «Ferma DS4» e «Togli dalla GPU» della pagina Scheda grafica
  (`machine_actions.dart`) e l'avvio di DS4 nel benvenuto
  (`brain_step.dart`). Un riavvio partito dalla card continua anche se esci
  dalla pagina: se la pagina della GPU avesse una strada sua, un secondo
  `ds4ctl stop` chiuderebbe DS4 senza salvare la cache. Rizzo Flow resta
  fuori (§3).

## 8. Log

`EngineLogPage` prende il motore come parametro invece di seguire quello
in uso:
- DS4 e Qwen: i file di oggi (gli ultimi 512 KB).
- Ollama: `journalctl -u ollama.service --no-pager -n 2000` (su questa
  macchina si legge senza password: l'utente è nel gruppo `adm`). Se il
  journal rifiuta, la pagina lo dice e mostra il comando da lanciare.
- Personalizzato: nessun pulsante Log.

Il link a parte (`EngineLogLinkRow`) sotto «Instradamento» sparisce; il
conteggio degli errori di oggi (solo DS4) diventa un segno sul pulsante Log
della card del motore che ne ha.

## 9. Stato

Una fonte per motore: `enginesLiveProvider` (tutti i motori, ogni 4 s).
Lo leggono la grande e le piccole; Personalizzato, che oggi si sonda solo
quando è in uso, si sonda anche quando lo guardi. La card del motore in uso
oggi legge invece `backendLiveStatusProvider` (solo quello in uso, ogni 3
s): nella pagina Motore non serve più alla card; resta per chi lo usa fuori
(chat, «Prova la connessione»).

## 10. Disposizione

- **Largo** (Linux, scheda ≥ 1200 px, come oggi `isWideDesktop`): titolo
  MOTORE e la riga d'introduzione; poi una riga con la card grande
  (circa due terzi) e la colonna delle tre piccole (circa un terzo); poi le
  due colonne di oggi senza la card del motore in uso, senza «Modelli» e
  senza il link al log: a sinistra «Instradamento» e «Progetti con motore
  cloud», a destra «Installazione di Ollama» e IMMAGINI; poi «Modelli di
  Ollama» e COME RISPONDE come oggi.
- **Stretto** (sotto 1200): la card grande a tutta larghezza, sotto le tre
  piccole in fila (una per riga sotto i 520 px), poi lo stesso ordine di
  oggi senza le parti che la card assorbe.
- Il cambio di card è un passaggio breve, spento con
  «riduci movimento» (scelta mia).

## 11. Tastiera, lettori di schermo, testi

- Ordine di Tab: la card grande (le sue azioni), poi le piccole, poi il
  resto della pagina come oggi.
- Ogni card piccola è un pulsante con etichetta «<nome>, <stato>[, in
  uso]»; quando cambia il motore guardato, un annuncio «Ora guardi <nome>»
  (su Linux a Orca arrivano solo annunci espliciti).
- Testi in italiano semplice, «GB» per i GiB come nel resto dell'app.
  Spariscono i rimandi a posizioni che non esistono più («qui sopra», «più
  in basso», «in «Modelli»»); `kSettingsModels` punta alla card del motore.
- Vincoli di `.claude/CLAUDE.md`: widget da
  `package:material_ui/material_ui.dart`, icone `AppIcons`, vetro del
  design system, `ConsumerWidget`, Riverpod.

## 12. Test da riscrivere e guardie

I test che fissano la disposizione di oggi cambiano con essa:
`engine_picker_test.dart`, `runtime_hero_card_test.dart` (o spariscono con
i loro widget), i casi di disposizione di `ai_services_tab_test.dart`,
`settings_keyboard_test.dart`, `settings_light_theme_contrast_test.dart`,
le PNG di `settings_png_test.dart`. Le guardie restano: icone, import
`material_ui`, `findTooltip`, `settings_paths_guard`. Nuovi test per: il
controllo unico (attività per motore, riavvio con attesa, niente DS4 e
Qwen insieme, `pkexec` con argomenti fissi e uscita 126), la migrazione di
`customModelName`, il clic su una piccola che non cambia il motore in uso,
«Usa questo motore» con lavoro in corso, i log per motore, la regola del
lavoro in corso per motore (§5.2), Ollama fermo contro mancante (§5.5), i
consigliati e lo scaricamento in «Modelli di Ollama» (§6.3), la pagina
della GPU e il benvenuto che passano dal controllo unico (§7).

## 13. Approcci

1. **Componente nuovo e controllo unico** (scelto dall'utente): una card
   per «il motore guardato» e la colonna delle piccole al posto di
   `EnginePicker` e `RuntimeHeroCard`; stato, azioni, log e modello per
   motore. Più test da riscrivere, ma una fonte sola per stato e azioni.
2. **Riusare la card del motore in uso, puntata sul motore guardato**:
   meno codice nuovo, ma quella card dà per scontato «in uso» ovunque
   (stato a 3 s del solo motore in uso, testi «qui sopra», ciclo di vita
   di DS4 privato) e terrebbe due sonde che possono dire cose opposte.
   Scartato.
3. **«La grande è quella in uso»** (A): un solo concetto di selezione, ma
   per guardare o comandare un motore bisognerebbe metterlo in uso.
   Scartato dall'utente.

## 14. Lasciato al costruttore

Nomi di file e classi, come dividere il controllo, larghezze esatte entro
§10, l'animazione, la forma esatta dei testi entro le regole di §11,
l'ordine dei compiti.

## 15. Aggiornamento del 2026-11-22: la colonna e la filigrana

Richiesta dell'utente (testuale): «migliora UX UI della colonna, mostra le
icone del motore dei servizi, molto più grandi, oppure mostra le
grandissime sulla destra come filigrana, e le lasci piccole sulla sinistra
come titolo. E la colonna dei motori non attivi deve essere di riempimento
al contenuto del motore selezionato / attivo.»

- **Filigrana** (scelta della sessione DEV B+ fra le due proposte):
  `EngineWatermark` (`engine_deck/engine_watermark.dart`), il logo del
  servizio (`EngineMark`) dietro ogni card piccola, a destra, alto quanto
  la card e per poco più di un quarto oltre il suo bordo, che lo taglia; il trio di
  Personalizzato più piccolo e tagliato meno, così si vedono tutti e tre.
  Mai oltre il 62 % circa della larghezza della card. Il logo piccolo resta
  nel titolo. Decorativa: fuori dalla semantica (la card resta un nodo
  solo, «<nome>, <stato>»), e un tocco la attraversa.
- **Come inchiostro** (scelta mia): ogni pixel posa tanto nero quanto è
  scuro (`inkOf`, una matrice di colore: alfa = 1 − luminanza, colore
  nero), così il bianco della tessera e i fondi chiari spariscono e la
  filigrana può solo scurire la card: il testo sopra si legge almeno come
  sulla card vuota, nei due temi. Scartata la copia sbiadita del logo come
  nel titolo (tessera bianca, colori a bassa opacità): schiariva la card
  sotto il testo (il bianco al 60 % passava da 5,28:1 a meno di 4,5:1 nel
  tema chiaro con la tessera all'8 %) e la tessera si vedeva come un
  quadrato chiaro. Scartato anche il fondere il logo col fondo
  (`BlendMode.multiply`): la scheda Motore sta in una `ListView`, ogni
  figlio ha il suo livello e lì il fondo della card è semitrasparente, così
  la tessera bianca riaffiorava. Il prezzo: nella filigrana i loghi a
  colori (Claude, Google, Qwen) sono in un tono solo; i colori restano nel
  logo del titolo. Forza: 0,6 nel tema scuro, 0,45 nel chiaro.
- **Colonna a riempimento**: `EngineDeckWideLayout`
  (`engine_deck/engine_deck_wide_layout.dart`), un render object che
  dispone nello stesso frame la card grande e la colonna: le card piccole
  si dividono l'altezza della grande il più possibile in parti uguali,
  nessuna sotto la sua altezza (`fillHeights`), 12 px fra loro, la prima
  alla cima e l'ultima alla base della grande; seguono la grande quando
  cambia altezza. Se non ci stanno (testo grande, card grande corta)
  tengono la loro altezza e la colonna prosegue sotto: la pagina scorre,
  niente overflow. Non un `IntrinsicHeight`: i menu del modello di DS4 e
  Qwen usano un `LayoutBuilder`, che non ha altezza intrinseca. L'altezza
  propria di una card piccola è invece la sua altezza intrinseca, non una
  prova di layout (revisione del 2026-11-22): una card che riempie ha
  un'altezza stretta ed è un relayout boundary, così quando cresceva da
  sola (la nota della GPU che arriva con la sonda, il messaggio dopo
  «Ferma Qwen») restava all'altezza vecchia e il contenuto traboccava.
  Chiederne gli intrinseci lega il deck alla card: una box di cui sono
  stati chiesti gli intrinseci avvisa il genitore quando cambia.
- Nella card piccola la parte cliccabile prende lo spazio in più (un
  `Flexible` lasco in una colonna `MainAxisSize.min`): un clic ovunque
  sulla card la porta in grande, e l'azione urgente sta al piede.
- Prove: `engine_deck_wide_layout_test.dart` (anche una card che cresce da
  sola), `engine_watermark_test.dart` (i pixel: la filigrana non schiarisce
  mai la card, posa il nero alla forza del tema, lascia intatto il bianco
  del logo e sta sotto il testo; `inkOf` da solo; nessun puntatore e
  nessun nodo per Orca), `engine_deck_test.dart` (la nota e il messaggio
  di «Ferma Qwen» che fanno crescere la card); PNG `settings_engine_deck_*`
  in `settings_png_test.dart`.
