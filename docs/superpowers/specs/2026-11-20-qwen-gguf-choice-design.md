# Scelta del GGUF di Qwen — design

Data: 2026-11-20. Richiesta: scegliere dall'app quale GGUF carica il motore
llama.cpp (Qwen, avviato da `~/ai/scripts/qwenctl`): «normale» o
«abliterated». Decisioni dell'utente (2026-11-20):

- **Agente: ovunque, come il normale.** Chat, Agente, coda e automazioni
  usano il GGUF caricato; CommandGuard, conferme e trust MCP restano come
  sono.
- **Come si sceglie:** «nella card del motore selezionato un dropdown
  moderno che cambia il modello disponibile, con tutte le specifiche nel
  dropdown, bello grosso».
- **Dettagli e loghi** (dopo il primo mockup): «aggiungi icone nei
  dettagli, organizzali meglio, e cerca di mettere sempre le immagini loghi
  ufficiali dei modelli».

Stato: **da approvare.**

## Perché

L'utente ha scaricato e verificato (SHA-256)
`Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf` (huihui-ai, Apache-2.0,
strato MTP presente) per le richieste che il normale rifiuta. Oggi lo si
sceglie solo da terminale (`QWEN_MODEL=abliterated qwenctl start`): i
pulsanti dell'app avviano sempre il normale, e la nota del modello dice
«unsloth UD-Q4_K_XL con MTP» anche quando gira l'altro.

## Cosa c'è oggi

- `qwenctl` legge `QWEN_MODEL=normale|abliterated|<file.gguf>`; senza
  variabile parte il normale. Se è acceso un altro GGUF e `QWEN_MODEL` è
  dato, `start` esce con 1: «prima qwenctl stop». L'alias resta
  `qwen3.8-27b`: llama-server con un solo modello risponde a qualunque nome,
  il preset `llamacpp` non cambia.
- `GET :8081/props` dice il GGUF caricato in `model_path`, in cima alla
  risposta (letto dal vivo il 2026-11-20, b11081). L'app legge già `/props`
  (`EngineProbe.readQwenProps`, `qwenPropsProvider`) per i parametri del
  server.
- `LocalServerControl` esegue `qwenctl start|stop` senza shell, ma
  `ProcessRunner.run` non sa passare variabili d'ambiente.
- Qwen parte da due porte: il pulsante della card del motore
  (`RuntimeHeroCard` → `LocalServerControls`) ed `EngineControl.start`
  (Instradamento, azioni della macchina).
- Precedente: «Automatico · GPU · CPU» di Rizzo (`DecisionEngineDevice`,
  salvato come testo in `ExtendedAppSettings.decisionEngineDevice`, passato
  a `LocalServerControls`).
- `InferenceActivity` sa se una chiamata al modello è aperta
  (`InferenceActivitySnapshot.busy`).
- La nota del modello è `PinnedModelNote` (sezione «Modelli» del Motore),
  con un testo fisso.

## Obiettivi

1. Nella card del motore, con Qwen scelto: un menu a tendina moderno, grande,
   che mostra il modello e, aperto, tutte le specifiche di ogni GGUF.
2. Scegliere una voce cambia il modello: da spento resta la scelta per il
   prossimo avvio; da acceso con l'altro GGUF, Qwen si riavvia con quello
   scelto.
3. La scelta resta nelle impostazioni, e ogni avvio di Qwen dall'app la usa,
   da qualunque porta.
4. La nota del modello dice quale GGUF è caricato (da `/props`) e, da spento,
   quale partirà.

## Non obiettivi

- Lo stesso menu per DS4, Ollama e Personalizzato: Qwen è l'unico motore con
  più GGUF fra cui scegliere. Il componente non sa di Qwen nelle sue parti
  grafiche, così potrà ospitarli dopo, se l'utente lo chiede.
- Un GGUF qualunque scritto a mano: solo l'elenco fisso.
  `QWEN_MODEL=/percorso` resta da terminale.
- Cambiare `qwenctl` (sta in `~/ai`, fuori dal repo) o l'alias.
- Un cancello per Agente, coda o automazioni.
- Scaricare il GGUF dall'app.

## Anti-obiettivi

- Testo libero o una shell fra l'app e il processo.
- Un menu che mostra un modello mentre il server ne ha caricato un altro.
- Interrompere una risposta in corso senza chiederlo.
- Numeri non misurati presentati come misure.

## Approcci

**Come si sceglie**

- **A (scelto dall'utente).** Un menu a tendina ricco: chiuso mostra il
  modello e lo stato; aperto, una scheda grande per GGUF con tutte le
  specifiche. Scegliere una voce cambia il modello.
- B. Segmenti «Normale · Abliterated» più un pulsante «Riavvia con …» (la
  prima proposta): compatti, ma le specifiche non ci stanno.
- C. Due pulsanti «Avvia normale» / «Avvia abliterated»: niente di salvato,
  quindi Instradamento avvierebbe sempre il normale.

**Come arriva la scelta a qwenctl**

- **A (scelto).** `environment` su `ProcessRunner.run`, come in
  `Process.run`: `LocalServerControl.start(qwen)` passa sempre
  `QWEN_MODEL=<voce>`. Interfaccia pulita; costa una riga in ciascuno dei 27
  runner finti dei test.
- B. `/usr/bin/env QWEN_MODEL=… qwenctl start`: nessun cambio d'interfaccia,
  ma l'eseguibile non è più lo script, e un `$HOME` con «=» verrebbe letto
  da env come un'altra variabile.
- C. Un argomento, `qwenctl start abliterated`: tocca `qwenctl`, fuori dal
  repo.

## Il design

**Modello (Dart puro).** In `local_server_control.dart`, accanto a
`DecisionEngineDevice`: `enum QwenModel { normale, abliterated }`. Ogni voce
porta il file GGUF (`Qwen3.8-27B-UD-Q4_K_XL.gguf`,
`Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf`) e le sue specifiche, solo
quelle misurate o lette dal file, con la data:

| | Normale | Abliterated |
|---|---|---|
| Modello | Qwen3.8-27B (Qwen) | Huihui-Qwen3.8-27B-abliterated (huihui-ai) |
| Quantizzazione | unsloth UD-Q4_K_XL | UD-Q5_K_XL (base unsloth) |
| File | 17,6 GB | 20,7 GB |
| VRAM con 64k di contesto | ~24,2 GB | ~26,8 GB |
| Contesto | 64k token | 64k token |
| Velocità misurata | 52–67 tok/s (ottobre–novembre) | 47–59 tok/s (20/11, due domande brevi) |
| Bozza MTP | 3 token | 3 token |
| Rifiuti | sì, come l'originale | no: strati 17–52 ablati |
| Licenza | Apache-2.0 | Apache-2.0 |
| Provenienza | — | revisione c4b90228, SHA-256 verificato |

La VRAM è in GiB scritti «GB», come la memoria nel resto dell'app (scelta
dell'utente, 20/11): misurati 26,0 e 28,8 GB decimali
(`mem_info_vram_used` della scheda intera). Il file resta in GB decimali,
come lo mostra Hugging Face.

`parse` è indulgente (un valore sconosciuto è `normale`); `fromModelPath`
porta il file di `/props` alla voce, null per un GGUF fuori elenco.
`ExtendedAppSettings.qwenModel`: testo, predefinito `normale`, chiave JSON
`qwenModel`.

**Processo.** `ProcessRunner.run(…, {Duration? timeout,
Map<String, String>? environment})`: le variabili si aggiungono a quelle
dell'app, sempre senza shell. `SystemProcessRunner` e
`KillOnTimeoutProcessRunner` le passano al processo.
`LocalServerControl.start(LocalServer.qwen, qwenModel: …)` passa **sempre**
`QWEN_MODEL`, anche `normale`: un `QWEN_MODEL` ereditato dall'ambiente
dell'app non deve decidere. Rizzo e `stop` non passano niente.

**Porte di avvio.** `LocalServerControls` riceve `qwenModel` come riceve
`device`. `EngineControl` legge la scelta salvata a ogni avvio, non alla
costruzione: Instradamento e azioni della macchina avviano lo stesso GGUF del
menu.

**`/props`.** `QwenProps` aggiunge `modelPath` (`model_path`); una risposta
che dice solo quello non è più «vuota». Il GGUF caricato si rilegge quando
Qwen si accende o si spegne, e dopo ogni avvio, arresto o riavvio dalla card.

**Loghi ufficiali.** Le immagini con cui ogni organizzazione si presenta su
Hugging Face (`GET /api/organizations/<org>/avatar`, per huihui-ai
`/api/users/huihui-ai/avatar`), scaricate il 2026-11-20: Qwen, huihui-ai,
unsloth e deepseek-ai, WebP 200×200 da 3–6 KB. Entrano nel repo in
`assets/images/model_logos/` (una riga in `pubspec.yaml`: le cartelle degli
asset non includono le sottocartelle), con fonte e data scritte accanto al
registro che le nomina. Diversamente dalle app Craft, i cui loghi si leggono
dal disco e non entrano mai nel repo, un GGUF non porta un'icona: per un
modello non c'è un file da leggere. I loghi restano marchi dei proprietari,
usati solo per indicare il modello, senza modificarli; il repo è privato.

Un registro solo (`ModelLogo`, nel core, così lo può usare ogni schermata):
chi ha fatto cosa → quale immagine. Qwen è il logo grande di entrambe le voci
(il modello è Qwen3.8-27B in tutti e due i casi); huihui-ai è un distintivo
sull'angolo del logo di Abliterated; unsloth e huihui-ai compaiono piccoli
accanto al loro nome nella riga di chi l'ha fatto. In questo lavoro i loghi
vanno nel menu e nella nota del modello (Qwen; DeepSeek per DS4). Le altre
schermate che mostrano modelli verranno dopo, con lo stesso registro.

**Il menu** (`qwen_model_dropdown.dart`, su `MenuAnchor` di `material_ui`:
Tab, frecce, Invio ed Esc li dà lui), nella card del motore sopra il pulsante
Avvia/Ferma, largo quanto la card.

Chiuso:

```
┌──────────────────────────────────────────────────────────────┐
│ [Qwen]  Abliterated                            [● Caricato]  ⌄ │
│   [hh]  Huihui abliterated · UD-Q5_K_XL · 26,8 GB VRAM · senza rifiuti │
└──────────────────────────────────────────────────────────────┘
```

Aperto, una scheda grande per GGUF:

```
[Qwen 52px]  Abliterated                                [Caricato] ✓
   [hh]      [Qwen] Qwen3.8-27B · [hh] abliterato da huihui-ai · [unsloth] base unsloth
─────────────────────────────────────────────────────────────────────
Memoria              Prestazioni               Comportamento
▢ File 20,7 GB       ϟ Velocità 47–59 tok/s    ⛉ Rifiuti no, strati 17–52 ablati
▢ VRAM ~26,8 GB        20 novembre             ⚖ Licenza Apache-2.0
▢ Contesto 64k       ✦ Bozza MTP 3 token       ⌘ Provenienza c4b90228, SHA-256 ok
▢ Quant. UD-Q5_K_XL
↻ Sceglierlo riavvia Qwen con questo GGUF
```

Tre gruppi con titolo — Memoria, Prestazioni, Comportamento — e un'icona per
riga (Lucide di `AppIcons`; quelle che mancano si aggiungono lì): file,
VRAM, contesto, quantizzazione; velocità con la data della misura, bozza MTP;
rifiuti (scudo pieno sì, scudo barrato no), licenza, provenienza. Sotto una
certa larghezza i gruppi vanno uno sotto l'altro. La voce caricata ha la
pillola «Caricato», quella scelta il segno ✓; sotto la voce che non gira,
cosa succede sceglierla («Sceglierlo riavvia Qwen con questo GGUF» da acceso,
«Al prossimo avvio» da spento).

Stato nella pillola: «Caricato», «Al prossimo avvio» (spento), «Riavvio…»,
oppure, se `/props` nomina un GGUF fuori elenco, la riga diventa «X.gguf ·
avviato da terminale».

**Scegliere una voce.**

- Qwen spento: salva la scelta. «Avvia Qwen» la carica.
- Qwen acceso con quella voce: niente.
- Qwen acceso con un altro GGUF: salva, poi `stop` e `start` con la scelta.
  Se il modello sta rispondendo (`InferenceActivity` occupato), prima chiede:
  «Qwen sta rispondendo: riavviarlo interrompe la risposta. Riavvia ·
  Annulla». L'esito si legge sotto il menu, in rosso se fallisce, come oggi
  quello del pulsante.

**Nota del modello** (`PinnedModelNote`, sezione «Modelli»): il logo al
posto dell'icona del cervello (Qwen; DeepSeek per DS4), poi «Caricato:
Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf (abliterated, senza rifiuti).
Lo avvia ~/ai/scripts/qwenctl; si cambia dal menu nella card del motore.» Da
spento: «Spento. Al prossimo avvio: Normale.» Il testo di DS4 non cambia.

**Accessibilità e temi.** Il menu si apre e si sceglie da tastiera; ogni voce
si annuncia a Orca col nome e le specifiche principali; testi leggibili nel
tema chiaro (guardie esistenti: `settings_keyboard_test`,
`settings_light_theme_contrast_test`). Widget da `material_ui`, stile della
card (`SettingsCard`), icone `AppIcons`.

## Test

- `LocalServerControl`: `QWEN_MODEL=abliterated`, e `=normale` di
  predefinito, con argomenti `['start']`; nessuna variabile per Rizzo e per
  `stop`.
- `SystemProcessRunner`: un processo vero vede la variabile passata.
- `QwenProps.parse` con `model_path`; `QwenModel.fromModelPath`;
  `ExtendedAppSettings` andata e ritorno (valore sconosciuto = normale).
- `EngineControl.start(llamacpp)` usa la scelta salvata.
- `ModelLogo`: ogni voce del registro punta a un asset dichiarato che
  esiste ed è un'immagine leggibile.
- Widget: il menu si apre e mostra loghi, gruppi e specifiche delle due
  voci; da spento
  scegliere salva e non avvia; da acceso con l'altro GGUF scegliere fa stop e
  poi start con la variabile giusta; con una risposta in corso chiede prima;
  un GGUF fuori elenco si legge «avviato da terminale»; la nota nei casi
  normale, abliterated, fuori elenco e spento; il menu si apre con Tab e
  Invio.
- I tre gate.

## Fuori da questo lavoro

- `engine_live.dart` dice «Qwen tiene ~24,5 GB della GPU» e lascia a Ollama
  6 GiB accanto a Qwen (`_qwenRoomBytes`); la scheda di Qwen in
  `EnginePicker` dice «~24,5 GB su 32». Con abliterated Qwen tiene ~28,8 GB:
  le frasi sbagliano, e un modello Ollama da 5–6 GiB passerebbe il controllo
  senza starci.
  **Seguito, sullo stesso ramo:** ogni GGUF ha i suoi byte misurati
  (`QwenModel.vramBytes`, da cui `vram`); `gpuBlockFor` e
  `EngineProfile.gpuLine` ricevono il GGUF, e `qwenSpecsModelProvider` dice
  quale: quello che Qwen tiene (`/props`, riletto a ogni riaccensione nel
  sondaggio dei motori) o, a Qwen spento, la scelta salvata. Accanto al
  normale Ollama ha ancora 6 GiB; accanto ad abliterated 3,4 GiB. Ogni cifra
  è in GiB scritti «GB», come l'indicatore della pagina della scheda grafica
  e Ollama (scelta dell'utente, 20/11): con abliterated il menu dice
  «~26,8 GB», la scheda «~26,8 GB con 64k di contesto», la pagina della
  scheda grafica «circa 26,8 GB»; misurati, 28,8 GB decimali.
  Anche la velocità segue il GGUF (chiesto dall'utente, 20/11): senza una
  media dal vivo, la riga della scheda dice la misura del GGUF
  (`QwenModel.referenceSpeed`: «52–67 tok/s (misurato a ottobre–novembre)»,
  «47–59 tok/s (misurato il 20 novembre)») e la stima del tempo di GPU dei
  parametri del modello usa la metà dell'intervallo
  (`QwenModel.referenceTokPerSec`: 59,5 e 53 tok/s). Prima la scheda diceva
  «45–56 tok/s (misurato il 12/10)» e la stima usava 50, qualunque GGUF.
  **Terzo GGUF, la sera del 20/11:** `turbo`, il
  Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-Uncensored-NEO-CODER-MAX-MTP
  di DavidAU in Q6_K, scelto dall'utente («proprio questo»). Misurato quella
  sera: 33,2 GB decimali di VRAM («~30,9 GB»), 34–44 tok/s (stima a 39). I
  rifiuti sono le cifre di DavidAU, non nostre: 11 su 100 nella prova
  finale, quindi «pochi rifiuti», non «senza»: la nota del modello lo dice
  con `QwenModel.refusalsBrief`. Accanto a Turbo Ollama non ha posto: lo
  spazio è zero, non negativo, così un modello tutto sulla CPU non lo
  ferma. Il distintivo è l'avatar Hugging Face di DavidAU, scaricato con
  l'ok dell'utente. Nel menu un credito più lungo della card va a capo
  accanto al suo logo invece di sforare.

- I loghi ufficiali nelle altre schermate che mostrano modelli (le tessere
  dei motori in `EnginePicker`, l'elenco dei modelli di Ollama,
  Instradamento): stesso registro, lavoro a parte.

## Lasciato a chi costruisce

Testi esatti, chiavi dei widget, quale icona Lucide per riga, la larghezza
sotto cui i gruppi si impilano, e come il GGUF caricato si rilegge senza
aggiungere un sondaggio.
