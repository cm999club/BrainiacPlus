# Spazio di lavoro del progetto — design

Data: 2026-10-09 · Blocco 5 della roadmap UX.

## Cosa c'è oggi (verificato nel codice)

- La pagina progetto è una colonna: header, barra azioni, area di lavoro,
  console. L'area di lavoro è uno split chat | contesto (mappa, git) |
  codice, con frazioni fisse **che non vengono salvate**.
- Ci sono **due meccanismi di distacco diversi** e nessuno dei due
  ricorda niente:
  - **pannelli fluttuanti in-app** (mappa, git, agenti, regole, memoria,
    skill): si spostano e ridimensionano e tornano ancorati. Posizione,
    dimensione e stato si perdono alla chiusura della pagina;
  - **finestre del sistema** (documento, terminale, monitor, agenti,
    progetti): finestre GTK vere, si aprono a (140,140) con una dimensione
    fissa e **non si possono ri-ancorare**.
- Chat, codice e console non si staccano.
- **Plan non ha una forma**: la modalità Plan simula le scritture e finisce
  con un messaggio «📋 Piano pronto» in prosa. Non ci sono passi, spunte né
  un modo di eseguirli uno alla volta.
- Il target Android è solo `flutter run -d android`. Non c'è scelta del
  dispositivo, e l'avvio rapido su Android installa l'APK ma non apre l'app.

## Design

Il blocco si divide in tre parti, ognuna con il suo branch.

### 5a · Pannelli: un solo modello, ricordato per progetto

Ogni pannello della pagina progetto (chat, mappa, git, codice, console,
regole, memoria, skill, agenti, terminale, Plan) ha **tre stati**, con lo
stesso controllo nell'intestazione di ogni pannello:

| stato | cosa è | come ci si arriva |
|---|---|---|
| **fissato** | riquadro nella griglia della pagina | «Fissa al progetto» |
| **fluttuante** | sopra la pagina, si sposta e si ridimensiona | «Fai fluttuare» |
| **finestra** | finestra del sistema, si sposta e si ridimensiona | «Apri in una finestra» |

- Da una finestra del sistema, il bottone **«Fissa al progetto»** nella
  sua intestazione manda `panel.action dock` sul `window_bus` esistente. La
  finestra principale rimette il pannello nella griglia e nasconde la
  finestra: chiuderla per davvero fa crashare il runner, come già
  documentato.
- **Lo stato è salvato per progetto** in
  `.brainiac/workspace.json`: frazioni degli split, altezza della console,
  per ogni pannello stato e geometria (posizione e dimensione del
  fluttuante o della finestra). Riaprire il progetto ritrova tutto com'era.
  Le finestre si riaprono con la loro geometria tramite `setFrame`.
- **Geometria al sicuro**: se un monitor non c'è più, la posizione salvata
  viene riportata dentro l'area visibile.
- Le finestre del sistema ottengono anche chat, codice e console, perché
  il pannello può già vivere in un altro processo (`PanelWindowApp`).

### 5b · Plan come lista di passi

- Una run in modalità Plan, finendo, produce un **piano strutturato**: il
  preambolo Plan chiede al modello di chiudere con una lista numerata di
  passi. Dalla lista si genera `.brainiac/plan.md` nel formato
  `- [ ] passo` (Markdown leggibile, versionabile, scrivibile anche a
  mano).
- **Pannello Plan** nella pagina progetto:
  - i passi con la spunta;
  - **«Esegui»** su un passo: lo manda in modalità Agent con il contesto
    del piano, e lo spunta quando la run finisce con verdetto positivo;
  - **«Esegui i prossimi»**: i passi aperti in sequenza sulla coda seriale
    (la GPU regge una inferenza alla volta), fermandosi al primo che
    fallisce;
  - modifica, riordino, aggiunta e cancellazione di un passo.
- Il piano entra nel contesto del progetto, insieme a regole, memoria e
  skill (`projectAssistantContext`): l'agente sa a che punto si è.
- «📋 Piano pronto» in chat diventa un link al pannello.

### 5c · Barra azioni e dispositivi

- Il target Android diventa un **selettore di dispositivo**: `adb devices`
  più l'emulatore integrato (blocco 6) con il suo stato. Senza
  dispositivi, «Avvia l'emulatore» direttamente lì.
- L'avvio rapido su Android installa **e apre** l'app (`adb shell monkey
  -p <package> 1`, package letto dal manifest).
- La barra mostra a destra lo stato del progetto in una riga: branch git,
  modifiche non salvate, ultima build e ultima run con il loro esito.

## Ordine

5a, poi 5b, poi 5c insieme al blocco 6, perché il selettore di
dispositivo ha bisogno dell'emulatore.

## Test

- 5a: serializzazione di `workspace.json`, ripristino di split e pannelli,
  geometria fuori schermo riportata dentro, `dock` dal bus che rimette il
  pannello nella griglia. Dal vivo con Marionette: far fluttuare la mappa,
  uscire, rientrare e ritrovarla dov'era.
- 5b: parsing della lista dei passi dalla risposta del modello; spunta
  dopo una run riuscita; «Esegui i prossimi» che si ferma al primo
  fallimento; il piano nel contesto dell'agente.
- 5c: parsing di `adb devices`; lettura del package dal manifest; il
  comando di avvio rapido su Android.
