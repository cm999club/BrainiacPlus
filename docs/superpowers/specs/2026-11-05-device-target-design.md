# Selettore del dispositivo — PC o telefono come bersaglio

Data: 2026-11-05 · Stato: in esecuzione sul branch `claude/phone-m2-chat-fe509a`.
Richiesta dell'utente: «nel momento in cui colleghiamo un telefono al PC
tramite l'app, viene visualizzato un selettore del dispositivo nella
dashboard, che permette di operare o sul PC o sul dispositivo mobile, sia da
telefono che da PC». Scelte dell'utente: **il telefono è un bersaglio** (chat
e agente lavorano su quel dispositivo), e il selettore compare **sulla
dashboard del desktop, sull'app telefono e nella chat del PC**.

## Modello

- **Bersaglio** = dove girano gli strumenti dell'agente: `pc` oppure un
  dispositivo collegato (`deviceId`). Uno solo per volta, **condiviso**: se lo
  cambia il telefono, lo vede il PC, e viceversa (evento `target.changed`).
- Il modello gira sempre sul PC (la GPU è lì). Cambia dove si eseguono gli
  strumenti: con il telefono come bersaglio l'agente ha lo strumento `phone`
  (info, elenco, lettura e scrittura di file **nella cartella dell'app sul
  telefono**) e il prompt gli dice su quale dispositivo sta lavorando.
- Il selettore compare solo con almeno un telefono collegato (v2, non
  legacy). Un telefono è «online» se ha una sessione dati aperta; uno
  offline resta selezionabile ma lo dice, e lo strumento fallisce con un
  motivo onesto invece di fingere.
- Se il dispositivo bersaglio viene scollegato, il bersaglio torna `pc`.
- Un telefono può scegliere solo **sé stesso** o il PC, mai un altro
  telefono.

## Limiti dichiarati (v1)

- Lo strumento `phone` vede solo la cartella privata dell'app (nessun
  permesso Android nuovo: `android/app/` è locked e non si tocca). Niente
  comandi di shell sul telefono, niente file condivisi, niente altre app.
- L'agente non cambia il bersaglio da solo: lo sceglie la persona.
- Le regole deterministiche (CommandGuard, perimetro della run) valgono
  come prima per tutto ciò che gira sul PC.

## Task

1. **T1 — stato e protocollo**: `DeviceTarget`, `DeviceTargetController`
   (salvato, torna a `pc` se il dispositivo sparisce), `sessionChanges` sul
   server, `onlinePhonesProvider`, metodi `target.get` / `target.set`,
   evento `target.changed`.
2. **T2 — UI desktop**: `DeviceTargetSelector` nella testata della dashboard
   e accanto al composer della chat.
3. **T3 — UI telefono**: selettore «Computer · Questo telefono» nella scheda
   Progetti, sincronizzato.
4. **T4 — PC→telefono**: `DeviceLinkServer.request` (richieste dal desktop
   alla sessione) e gestore sul telefono (`PhoneToolHost`: info, list, read,
   write nella cartella dell'app, con guardia sui percorsi e tetti di
   dimensione).
5. **T5 — strumento `phone`** dell'agente: `ToolType.phone`, schema, classe
   di capacità, instradamento sul dispositivo bersaglio.
6. **T6 — documentazione, gate, review finale, APK**.

## Esito (2026-11-05)

T1–T5 fatti. Cosa c'è:

- **Stato condiviso**: `DeviceTarget` / `DeviceTargetController`
  (`features/devices/target/`), salvato in `device_target_v1`, torna a `pc`
  se il dispositivo non è più collegato (`deviceTargetSyncProvider`).
  `target.get` / `target.set` (un telefono sceglie sé stesso o il PC,
  altrimenti `badTarget`) e l'evento `target.changed`.
- **Online**: `DeviceLinkServer.sessionChanges` e `onlinePhonesProvider`.
- **UI**: `DeviceTargetSelector` nella testata della dashboard (stretto sotto
  i 900 px) e nella chat accanto alla modalità; `PhoneTargetSelector`
  («Computer · Questo telefono») nella scheda Progetti del telefono.
- **PC→telefono**: `DeviceLinkServer.request` (id propri del desktop, le
  risposte tornano invertite, una sessione che cade fa fallire le attese) e
  `PhoneSessionClient.requestHandler`; sul telefono `PhoneToolHost`
  (`phone.info/list/read/write` nella cartella `brainiac_phone` dei
  documenti dell'app).
- **Agente**: `ToolType.phone` (azioni `info|list|read|write`), classe di
  capacità `retrieval` per le letture e `fileMutation` per la scrittura,
  `PhoneTarget` riletto a ogni chiamata (`agentPhoneTargetProvider`).

**Scelte prese eseguendo**:
- Il bersaglio **abilita** lo strumento `phone` (senza telefono scelto
  rifiuta con il perché), ma non toglie gli strumenti del PC: l'agente gira
  sul PC e i suoi strumenti restano lì. Togliere i file del PC quando il
  bersaglio è il telefono è un passo successivo, da decidere.
- `phone` si offre solo alla chat (`forRun(phone: true)`), anche in chat
  libera; la coda in background e i sottoagenti di progetto non lo hanno,
  così il loro catalogo e il prefill restano quelli di prima.
- Il PC filtra i percorsi prima di mandarli (relativi, senza `..`) e il
  telefono li ricontrolla, risolvendo anche i collegamenti simbolici.

**Non verificato dal vivo**: il giro completo con un agente vero che scrive
sul telefono (la sessione dati richiede il desktop con questo branch; il
telefono di prova parlava con la build vecchia). Provato con test dei
singoli pezzi e con un server TLS vero fra client e server.
