# Server MCP di BrainiacPlus

BrainiacPlus presta i propri strumenti a un client MCP esterno — Claude
Code, o qualunque altro. È la direzione opposta del client in
`lib/features/ai_assistant/mcp/`: là l'app consuma strumenti altrui con un
cancello di fiducia per server, qui li offre.

## Compilare e registrare

**Claude Code** passa dal ponte del gateway (`brainiac-gateway bridge`), come
Claude Desktop: in Connessioni → «Client collegati», «Aggiungi Claude Code»
scrive il token in `~/.brainiac/gateway/claude-code.token` (`0600`) e mostra
il comando `claude mcp add --scope user brainiacplus -- … bridge --token-file
…`, che non contiene nessun token (in argv lo leggerebbe ogni utente del
computer). Il ponte controlla chi ascolta la porta prima di mandarlo. Chi aveva
registrato il vecchio server stdio lo toglie prima, così nessun client vede due
copie degli stessi strumenti: `brainiac-mcp` non si registra più in Claude Code.
Una registrazione senza `--scope` è `local`, legata alla cartella dove l'hai
aggiunta: `claude mcp remove brainiacplus` lì la toglie, e va ripetuto in ogni
cartella dove l'hai fatto (`claude mcp list` lì la mostra; da un'altra cartella
Claude Code risponde che non esiste, e la vecchia continua a vincere in
silenzio). `-s user` si usa solo prima di rieseguire il comando della card.

**Chi aveva usato la scheda della parte A** (registrazione HTTP con il token nel
comando: `claude mcp add --transport http … Authorization: Bearer …`) ha ancora
quella registrazione in Claude Code, ed è la forma non sicura: il token sta in
chiaro nella configurazione di Claude Code e va a qualunque programma ascolti su
quella porta. All'avvio BrainiacPlus revoca ogni client Claude Code la cui impronta
non è quella di `claude-code.token` e la card «Client collegati» lo dice, una volta,
con i comandi per toglierla: `claude mcp remove brainiacplus -s local` (nella
cartella dove era stata aggiunta) e `claude mcp remove brainiacplus -s user`. Poi
«Aggiungi Claude Code» e il comando nuovo. Un ponte senza riserva dice perché non
parte: manca il file del token (premi «Aggiungi Claude Code»), il file non è 0600,
la porta non è di questo utente, oppure BrainiacPlus non è aperto.

`brainiac-mcp` resta: è l'eseguibile stdio per Codex CLI e Cursor, e la
riserva dentro il `.mcpb`.

```bash
dart compile exe tool/brainiac_mcp_server.dart -o build/brainiac-mcp
```

Il binario porta nei suoi byte il marcatore `brainiac-mcp scrub=N` (`N` è
`kMcpScrubLevel` di `lib/features/ai_assistant/mcp/mcp_scrub_level.dart`, oggi 4);
`build/brainiac-mcp --version` stampa la stessa riga, per le persone. La pagina
Connessioni cerca il marcatore nel file, **senza eseguirlo**, e lo confronta col
livello dell'app; nessun file accanto al binario decide niente. Un binario
compilato prima che ogni risposta passasse dal filtro dei segreti **serve i token
e le chiavi in chiaro**: se il marcatore manca o dichiara un livello più basso,
la pagina chiede «Ricostruisci il binario» e **non lo mette**
nel `--fallback` del ponte di Claude Code né nei comandi di Codex CLI e Cursor
finché non è ricostruito.

**Dopo un cambio dello scrub, in ordine:**

1. ricompila il binario col comando qui sopra (lo stesso della pagina);
2. ricostruisci l'estensione, `tool/mcpb/build.sh` (versione 1.4.1, scrive
   `build/brainiacplus.mcpb.json`), e reinstallala in Claude Desktop
   (Impostazioni → Estensioni): il binario sta dentro il pacchetto. Un'estensione
   1.0–1.2 rimasta installata usa il suo vecchio `brainiac-mcp`, che l'app non
   può correggere: va reinstallata la 1.4.1;
3. in Connessioni → «Client collegati» premi «Aggiungi Claude Desktop»;
4. riavvia Claude Desktop e Claude Code: un client tiene vivo il processo
   stdio che ha lanciato, con il codice di prima.

Il percorso, nel client che lo lancia, va assoluto: il binario parte da una
cwd che non controlliamo. Niente runtime da installare — è un eseguibile
nativo, non uno script Node o Python.

### Claude Desktop: come estensione, non dal file

```bash
tool/mcpb/build.sh      # → build/brainiacplus.mcpb
```

Poi si trascina `build/brainiacplus.mcpb` su Claude Desktop, o lo si apre
da Impostazioni → Estensioni.

Dalla versione 1.1.0 il pacchetto porta il ponte, dalla 1.2.0 quello che controlla
di chi è la porta, dalla 1.3.0 quello che legge il token da
`~/.brainiac/gateway/claude-desktop.token` (prima `desktop.token`, che l'app
cancella all'avvio insieme alla revoca dei client Desktop della parte A), e la
1.4.0 porta il `brainiac-mcp` con il livello di scrub 4 nei byte, la 1.4.1
quello di livello 5 (le righe delle chiavi cloud anche dopo il prefisso di
grep e nella forma `NOME: valore`): chi ha
installato una versione più vecchia reinstalla la 1.4.1, preme «Aggiungi Claude
Desktop» e riavvia Claude Desktop. Va ricostruito con
`tool/mcpb/build.sh` (scrive anche `build/brainiacplus.mcpb.json` con la
versione) e reinstallato. Per vedere l'app dal vivo si aggiunge Claude
Desktop in «Client collegati» e si riavvia Claude Desktop; con l'app chiusa
risponde dai file, come prima. Il gateway ascolta solo `127.0.0.1` e accetta
solo `Host: 127.0.0.1:<porta>` (`localhost` riceve 421).

**Il file `claude_desktop_config.json` non regge**, ed è stato provato:
il blocco `mcpServers` è stato scritto, riletto correttamente, l'app
riavviata — e al riavvio Claude Desktop (2.7032.0) ha riscritto quel file
scartando la chiave. Nessun processo `brainiac-mcp` figlio dell'app, nessun
`mcp-server-brainiacplus.log`. I server che le funzionano arrivano dalle
Estensioni, ed è lì che va questo.

Il binario sta **dentro** il pacchetto, così l'estensione funziona anche se
il repository si sposta. Il prezzo è che è una fotografia: quando il server
cambia, si rilancia lo script e si reinstalla il `.mcpb`. Il manifest
passa `HOME` esplicitamente, perché l'app avvia i server con un ambiente
ridotto; il pacchetto è stato provato con `env -i HOME=…`.

La pagina **Connessioni** (☰ → Connessioni) dice quale di queste strade è
pronta su questa macchina.

## Confini

Un client MCP è un'altra AI, e i suoi argomenti vanno trattati come non
fidati: un'iniezione di prompt in una pagina che legge può farglieli
scrivere.

- **`project_path`** è accettato solo se si risolve in un progetto che
  `list_projects` mostra, o nella sandbox. Il confronto è sul percorso
  risolto, link e `..` compresi, per uguaglianza — mai per prefisso.
- **`session_id`** è un id, non un percorso: `^[A-Za-z0-9_-]{1,64}$`.

Le guardie stanno nei punti che toccano il disco, non nel dispatcher degli
strumenti: anche le risorse ci arrivano, e `Uri.pathSegments` decodifica
`%2F`. Entrambe le falle che chiudono erano reali — `read_chat` leggeva un
JSON fuori dalla cartella dati, provato eseguendolo, e `remember` scriveva
in qualunque cartella una memoria che poi entra nel system prompt
dell'agente.

Un rifiuto torna come **risultato**, mai come eccezione: uno strumento
risponde `isError: true` col motivo, che il modello legge e corregge; una
risorsa, che `isError` non ce l'ha, risponde un testo che comincia con
`Rifiutato:`. Un'eccezione lasciata risalire arriverebbe al client **con lo
stack trace** — `dart_mcp` lo mette nel risultato degli strumenti,
`json_rpc_2` nel campo `data` degli errori — e a un'AI esterna non servono
percorsi e struttura interna del programma.

## Strumenti

| strumento | cosa fa | sorgente |
|---|---|---|
| `list_projects` | progetti del workspace, col linguaggio rilevato | `WorkspaceScanner` + `project_kind` |
| `list_chats` | conversazioni salvate (globali o di un progetto) | `chat_sessions.json` |
| `read_chat` | messaggi di una conversazione | `chat_history*.json` |
| `read_memory` | i fatti salvati col tool `remember` | `.brainiac/memory.md` |
| `remember` | **scrive** un fatto durevole | `.brainiac/memory.md` |
| `agent_runs` | run degli agenti: esito, durata, iterazioni, passi falliti | `.brainiac/knowledge_graph.json`, il più recente (sotto) |
| `project_context` | descrizione + identità + regole + memoria + skill di un progetto, composte | `projectAssistantContext` |
| `enqueue_agent` | **accoda** un'indagine all'agente, in plan mode forzato | buca `mcp-spool/` + `BackgroundAgentQueue` |
| `backend_status` | quale AI locale risponde adesso | sonda loopback `/v1/models` |
| `code_map` | la mappa del codice di un progetto: cartelle, import, dipendenti, file scritti dagli agenti | `CodeMapTool` + `ScannerCodeGraphAccess` (sotto) |
| `code_dependents` | chi importa un file, entro 1–3 import, dal più vicino | `BlastIndex.dependents` |

Le scritture sono due, `remember` e `enqueue_agent`, e funzionano
davvero: l'app rilegge la memoria a ogni costruzione del prompt, quindi un
fatto salvato da fuori entra nella conversazione successiva senza
riavviare niente.

## La struttura del codice

`code_map` è la mappa del codice di ogni progetto noto: cartelle, quali file
importano quali, quanti file dipendono da uno, quali file hanno scritto le
esecuzioni degli agenti. `code_dependents` dice chi importa un file, entro
`depth` import (da 1 a 3, default 2), dal più vicino, al più 300 path. Sono
gli stessi dati che l'agente dell'app legge col suo `code_map` (F7 spec §3):
il server costruisce lo stesso `CodeMapTool`, quindi path, perimetro e testo
sono quelli dell'agente, in inglese.

- **Senza `path`, la panoramica intera.** Il client non ha la mappa nel
  contesto, quindi riceve tutto, più una riga che l'agente non riceve: «Not
  imported by any Dart file the scan read». È un limite inferiore: un file
  può essere usato in altri modi (codice generato, riflessione, un comando).
- **Mai il contenuto dei file.** Nomi, import e conteggi, mai le
  dichiarazioni: `includeOutline` è fisso a `false` nel server.
- **Mai i sottoalberi vietati.** `secrets/`, `out/`, `target/` e gli altri
  di `ExecutionPolicy.alwaysForbidden` la scansione li legge, il server li
  toglie dal grafo prima di ogni vista, e un `path` che ci entra è un
  rifiuto.
- **Solo un progetto di `list_projects`.** La sandbox, che gli strumenti
  della memoria accettano, qui no: contiene molti progetti.
- **Fino a 30 s di ritardo.** Il server è un altro processo e non sente le
  scritture dell'app: una scansione resta buona 30 s per radice, e le
  descrizioni degli strumenti lo dicono.
- **Le esecuzioni** vengono dalla stessa memoria di `agent_runs`, la più
  recente; l'intestazione «Recently written by agent runs» dice quale file
  ha letto e quando è stato scritto.

Allarga ciò che esce dalla macchina: un client MCP passa ciò che questi
strumenti restituiscono a un modello cloud (F7 spec §5). Il manifest
dell'estensione lo dice, sotto «Legge».

### graphify

`code_map` è la mappa trasversale, per ogni progetto noto. **Dove esiste
`graphify-out/`, graphify resta la fonte per i simboli**: classi, funzioni,
chiamate, che `code_map` non legge. È così in questo repository, dove
Claude Code ha la skill graphify e gli hook git che tengono il grafo
aggiornato. graphify-mcp resta fuori dall'agente dell'app (F7 spec §10).
Le `instructions` del server dicono lo stesso a ogni client.

## Risorse

Oltre agli strumenti il server espone **resources**: il client le aggancia
come contesto invece di chiamare uno strumento e incollarne il testo.

| URI | cosa |
|---|---|
| `brainiac://memory/global` | memoria durevole fuori dai progetti |
| `brainiac://runs` | le ultime run degli agenti |
| `brainiac://chat/<id>` | una conversazione, una per sessione salvata |
| `brainiac://project-context/<percorso>` | descrizione + identità + regole + memoria + skill di un progetto |

Le risorse **non aggiungono informazione** rispetto agli strumenti: sono la
stessa verità in una forma attaccabile. Per questo `read_memory` e
`brainiac://memory/global` restituiscono lo stesso testo — una sorgente,
due forme, nessuna che può divergere.

L'elenco segue lo stato reale: una risorsa per ogni conversazione che
esiste, e il contesto di un progetto compare **solo se quel progetto ha
davvero regole, memoria o skill**. Un progetto nudo non diventa una
risorsa vuota.

Il percorso del progetto è codificato nell'URI (`Uri.encodeComponent`),
quindi una cartella con spazi sopravvive. Uno schema che non è
`brainiac://` viene rifiutato: il server non è un modo per leggere file
arbitrari.

## Dove sta il grafo delle run

`agent_runs` (e `brainiac://runs`) leggono `.brainiac/knowledge_graph.json`,
e quel file **segue la cwd da cui l'app è stata lanciata**:
`knowledgeGraphProvider` lo scrive in
`'${Directory.current.path}/.brainiac/knowledge_graph.json'`. Su questa
macchina ce ne sono due: l'app installata parte da `$HOME` e scrive in
`~/.brainiac/`; un avvio dal repository (`flutter run` da `~/BrainiacPlus`)
scrive in `~/BrainiacPlus/.brainiac/`.

Il server legge **il più recente dei due**, scelto a ogni chiamata
(`runMemoryCandidates` e `newestRunMemory`). La prima riga della risposta
dice quale file ha letto e quando è stato scritto l'ultima volta:
«Memoria delle run: … (ultima scrittura: 4 h fa).». `BRAINIAC_GRAPH`, se
c'è, è l'unico file letto. Se non ne trova nessuno, il server dice dove ha
cercato invece di riportare zero run.

Fino al 2026-10-13 il server leggeva soltanto `~/BrainiacPlus/.brainiac/`,
fermo da tre giorni mentre l'app installata scriveva altrove (F7 spec §6).

È una fragilità dell'app, non del server: due avvii da cartelle diverse
tengono due storie separate senza avvisare. Vale una decisione a parte.

## Accodare un task: la buca delle lettere

`enqueue_agent` non scrive `background_tasks.json`. Non può:
`BackgroundAgentQueue.restore()` gira **una volta** all'avvio dell'app,
poi la coda vive in memoria e riscrive quel file a ogni cambiamento — una
scrittura da fuori verrebbe sovrascritta e mai eseguita.

Passa quindi da una buca: `<dati app>/mcp-spool/`, un file JSON per
richiesta. Il formato vive in `mcp/mcp_spool.dart`, usato da **entrambi**
i processi, così i due lati non possono divergere su un nome di campo.
L'app la svuota su due inneschi, e servono entrambi: all'avvio raccoglie
ciò che è arrivato mentre era chiusa, e un `Directory.watch` raccoglie ciò
che arriva mentre è aperta (con 300 ms di attesa, perché un file appena
creato può essere ancora a metà scrittura).

**Plan mode è forzato, non chiesto.** Il drenaggio accoda sempre con
`planMode: true`: un task arrivato da fuori indaga e propone, e ogni
`write_file` o `run` che l'agente emette viene simulato. È la risposta al
cancello di fiducia al contrario — un client esterno non esegue comandi su
questa macchina, e il server lo dice in chiaro nella risposta invece di
lasciarlo indovinare.

Il server dice anche **quando** parte: se nessun processo dell'app gira
(letto da `/proc/*/exe`), la richiesta resta in attesa del prossimo avvio.
Un file illeggibile finisce in `mcp-spool/rejected/` invece di essere
cancellato in silenzio, e viene consumato **prima** di accodare, così un
accodamento che lancia non lo fa ripartire a ogni avvio per sempre.

L'esito si rilegge con `agent_runs`: il task entra nel registro come
qualunque altro.

## Architettura

Il protocollo lo parla [`dart_mcp`](https://pub.dev/packages/dart_mcp)
(labs.dart.dev, BSD-3-Clause): stretta di mano, negoziazione della versione
(dalla 2024-11-05 alla 2025-11-25), validazione degli argomenti contro lo
schema di ogni strumento. Il JSON-RPC scritto a mano che c'era prima
rispondeva sempre `2025-06-18`, qualunque versione chiedesse il client.

La logica di BrainiacPlus sta in
`lib/features/ai_assistant/mcp/brainiac_mcp_server.dart`: strumenti, risorse
e confini. La suite (`test/features/ai_assistant/brainiac_mcp_server_test.dart`)
la guida attraverso lo stesso codec della produzione — righe JSON su un
flusso di byte — quindi ogni test passa davvero da `dart_mcp`.
`tool/brainiac_mcp_server.dart` è solo il cablaggio: `stdioChannel` su
stdin/stdout, diagnostica su **stderr** — stdout è il canale del protocollo
e una riga non-JSON rompe il client.

Dart puro, non Flutter: il server è un processo figlio, non ha un motore
Flutter, quindi `path_provider` non esiste e il percorso XDG si
ricostruisce a mano. Tutti i servizi usati sono Dart puro, e per questo il
server riusa il codice vero dell'app invece di reimplementare il formato
dei suoi file.
