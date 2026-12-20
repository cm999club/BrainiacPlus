# Script MCP (programmatic tool calling in locale) — design

Data: 2026-11-03 · Stato: fasi 1 e 2 realizzate (gate verdi: 11 317 test) sul branch
`claude/tool-calling-mcp-825612` · L'utente ha saltato le domande
(«scrivi la spec ed implementa in automode»): ogni scelta qui sotto è
**scelta mia**, salvo dove è citata la sua parola.

## Intento

La domanda: «programmatic tool calling … sono le nuove logiche di mcp?» e
«attualmente come utilizziamo i tool mcp? con questa tecnologia nuova o
quella vecchia?». Risposta data in chat: la vecchia. Oggi ogni chiamata MCP è
un giro completo del modello:

- `McpRegistry.toolSchemas` manda gli schemi di ogni strumento (dopo
  l'allowlist) a **ogni** richiesta dell'agente;
- il modello chiama un `mcp__<server>__<tool>`, l'executor passa dal trust
  gate e da `McpRegistry.call`;
- il risultato entra nel contesto, tagliato a 8 000 caratteri;
- un'altra inferenza decide il passo dopo.

Su questa macchina i giri costano doppio: la GPU regge **una inferenza per
volta** e Qwen 27B ha un contesto stretto (gli overflow 400 sono storia
recente). Il *programmatic tool calling* di Anthropic (beta, novembre 2025)
e l'articolo «Code execution with MCP» risolvono questo: il modello scrive
**uno script** che chiama gli strumenti come funzioni; i risultati
intermedi restano nello script, nel contesto entra solo quello che lo script
stampa.

Il PTC di Anthropic non si può usare (gira nel loro container, parla la loro
API). Il **pattern** sì: questa spec lo porta in locale.

## Obiettivi

1. Un nuovo strumento dell'agente, `mcp_script`: il modello manda codice
   Python; il codice gira in una sandbox; ogni strumento MCP visibile al
   modello è una funzione Python; quello che lo script stampa è il
   risultato dello strumento.
2. **Ogni chiamata dentro lo script passa dagli stessi controlli di una
   chiamata diretta**: perimetro della run (`ExecutionPolicy`), allowlist,
   trust gate (conferma in chat, rifiuto nelle run non presidiate), plan
   mode, metriche. Lo script non è un modo per aggirarli.
3. Acceso da un interruttore per profilo (Agente, Sfondo e team), **spento
   di default** finché non è misurato su Qwen.

## Non obiettivi (fase 1)

- Gli strumenti built-in (`read_file`, `run`, `write_file`…) **non** sono
  funzioni dello script. Hanno gate propri (QA, checkpoint per l'annulla,
  CommandGuard sul comando) che lo script dovrebbe replicare uno per uno.
  Fase 1 = solo MCP, dove stanno i risultati grossi.
- Niente ricerca degli strumenti su richiesta (il *Tool Search Tool*) nel
  primo commit: è la fase 2, sotto, in un commit a parte.
- Niente esecuzione parallela dentro lo script: le funzioni sono sincrone.
  La GPU è seriale e i server MCP stdio rispondono uno per volta: `asyncio`
  costerebbe al modello codice più difficile senza guadagno.
- Niente misura dal vivo in questa PR: l'interruttore nasce spento.

## Anti-obiettivi (un fallimento anche se funziona)

- Uno script che legge `~`, apre la rete, scrive nel progetto o lancia
  comandi. La sandbox deve renderlo **impossibile**, non vietato a parole.
- Uno script che chiama un server non fidato senza che la persona lo veda,
  o in una run in background.
- Un'opzione accesa di default che rende l'agente più lento o meno preciso
  sul 27B senza che nessuno l'abbia misurato.

## Vincoli

- Endpoint e servizi solo loopback; nessuna dipendenza nuova nel
  `pubspec.yaml` (non serve: `dart:io` basta).
- `bwrap` (bubblewrap) e `/usr/bin/python3` sono già sulla workstation
  (verificato il 2026-11-03: Python 3.14.4 nel contenitore, rete bloccata,
  `/home` assente, `/usr` in sola lettura). Senza uno dei due lo strumento
  non viene offerto.
- File locked intoccati (`lib/main.dart`, `.env`, `android/`).

## Come funziona

### Lo strumento

`mcp_script`, `ToolType.mcpScript`. Un parametro: `content`, il codice
Python (lo stesso campo di `write_file`, così il recupero lenient del
parser, che prende `content` fino in fondo, vale anche qui senza codice
nuovo).

La descrizione dello schema elenca le funzioni disponibili, una per riga,
col nome e i parametri presi dallo schema MCP:

```
github__search_issues(query, repo=None)
context7__get_docs(library_id, topic=None)
```

Il nome Python è `<slug>__<tool>` con i caratteri non validi in `_`; se
due strumenti collidono, vince il primo e l'altro resta raggiungibile con
`call_tool("mcp__server__tool", {...})`, sempre disponibile. Ogni funzione
ritorna **una stringa** (il testo del risultato MCP); se è JSON, lo script
fa `json.loads`. Una chiamata fallita o rifiutata solleva `ToolError` col
motivo: lo script può gestirla, e se non lo fa la traccia torna al modello.

### Dove si offre

Lo schema entra nel catalogo, accanto agli strumenti MCP, solo se:

1. l'interruttore `mcpScript` del profilo è acceso;
2. il registro ha almeno uno strumento visibile;
3. la sandbox è disponibile (`bwrap` e `python3` trovati, sondati una volta);
4. per un sottoagente: il suo mandato contiene `mcp` (lo script è un modo di
   usare MCP, non una capacità nuova). La policy legge `mcp_script` come
   `mcp` nell'insieme degli strumenti consentiti.

Classe di capacità: `externalTool`, come `mcp`. Per il gate QA e per il
verdetto «ha cambiato qualcosa» vale quello che vale per `mcp`: lo spazio di
lavoro può essere cambiato (un server può scrivere), quindi `verify` deve
ripassare.

### La sandbox

Un processo per script:

```
bwrap --unshare-all --die-with-parent --new-session --clearenv
      --setenv PATH /usr/bin
      --ro-bind /usr /usr --symlink usr/lib /lib --symlink usr/lib64 /lib64
      --symlink usr/bin /bin --proc /proc --dev /dev --tmpfs /tmp
      --ro-bind <cartella temporanea> /box --chdir /tmp
      /usr/bin/python3 -I /box/prelude.py
```

- `--unshare-all`: niente rete, niente IPC, nessun processo dell'host
  visibile.
- Niente `/home`, niente progetto, niente `/etc`: lo script vede solo
  `/usr` in lettura e un `/tmp` vuoto che sparisce con lui.
- Il preludio Python fissa i limiti con `resource`: CPU 60 s, memoria 1 GB,
  file scritti 16 MB.
- La cartella temporanea (`prelude.py`, `script.py`, `tools.json`) è creata
  nella temp di sistema e cancellata alla fine.

### Il ponte

Il canale è stdin/stdout del processo, una riga JSON per messaggio:

- Python → Dart: `{"t":"call","id":1,"name":"mcp__s__t","args":{…}}` e
  alla fine `{"t":"end","ok":true,"out":"…","err":"…"}`.
- Dart → Python: `{"id":1,"ok":true,"text":"…"}`.

Il preludio duplica lo stdout vero per il canale e mette `sys.stdout` e
`sys.stderr` su un buffer: un `print` dello script non può corrompere il
protocollo. Una riga che Dart non capisce chiude lo script con un errore.

Dart esegue ogni chiamata come un `AgentToolCall(tool: mcp, …)` passato allo
stesso percorso dell'executor di una chiamata diretta: policy, trust gate,
conferma, allowlist, metriche (contata come `mcp`). L'unica differenza: il
taglio del risultato è alto (200 000 caratteri) perché il risultato va allo
script, non al contesto.

### Limiti

- al più **30 chiamate** per script (la 31ª solleva `ToolError`);
- **120 s** di tempo dello script, **senza** contare il tempo passato nelle
  chiamate (una conferma in chat può aspettare la persona);
- codice al più 20 000 caratteri;
- risultato al modello: lo stdout, tagliato a 8 000 caratteri come ogni
  altro strumento, con in fondo `[mcp_script: N chiamate, M fallite]`;
- errore: lo stdout fin lì + le ultime righe della traccia, `ok: false`.

### Plan mode

Lo script **non gira**. Il risultato è un `PLAN:` che dice quali funzioni il
codice nomina (una ricerca dei nomi noti nel testo) e quante righe ha. Farlo
girare con le chiamate in anteprima darebbe allo script dati finti, e
quello che stampa sarebbe falso.

### Impostazioni

`AgentTools.mcpScript` (JSON `mcpScript`), default `false` in Agente e in
Sfondo e team, nella tabella unica `ModelProfiles.defaults`. In
Impostazioni → AI → profilo → «Strumenti», un interruttore «Script per gli
strumenti MCP», col testo «Non ancora misurato su Qwen: acceso, il modello
può chiamare più strumenti MCP in un passo solo, e nel contesto entra solo
quello che lo script stampa». Come gli altri strumenti, si legge quando si
costruisce il runner.

## Lasciato a chi costruisce

- Il testo esatto della descrizione dello schema (deve dire *quando*
  preferire lo script: «più di una chiamata, o un risultato grande da
  filtrare»).
- La forma dei parametri nella riga della firma (obbligatori prima,
  facoltativi `=None`).
- Dove sta la sonda della sandbox (una funzione pura con i percorsi
  iniettabili, per i test).

## Fase 2 — strumenti su richiesta

Realizzata sullo stesso branch, in un commit a parte, su richiesta
dell'utente («Esegui questa attività qui»). Scelte mie, salvo dove detto.

### Il problema

`McpRegistry.toolSchemas` manda gli schemi di **tutti** gli strumenti
visibili a ogni passo. L'unico freno è l'allowlist, che però si scrive a
mano e toglie lo strumento per sempre. Un server grande (la suite Craft,
161 strumenti, 465 KB di schemi) o lo si spegne o si sceglie in anticipo
cosa servirà.

### Come funziona

- **Per server**, un flag «Su richiesta» (`McpServerConfig.onDemand`, JSON
  `onDemand`, default `false`: un file di impostazioni vecchio si legge
  com'era). In Impostazioni → AI → Server MCP è una casella sotto quella
  della fiducia.
- Gli strumenti di un server su richiesta **escono dal catalogo** di ogni
  passo (`toolSchemas`). L'allowlist vale ancora: ciò che esclude resta
  escluso anche dalla ricerca.
- Un nuovo strumento built-in, **`mcp_search`** (`ToolType.mcpSearch`,
  parametro `query`), offerto solo se almeno un server su richiesta è
  collegato e ha strumenti. Cerca le parole della query nel nome e nella
  descrizione degli strumenti nascosti e restituisce fino a 8 risultati, col
  nome completo, la descrizione e lo schema dei parametri. La sua
  descrizione dice quali server sono su richiesta e quanti strumenti hanno:
  il modello sa che lì c'è qualcosa da cercare.
- **Gli strumenti trovati entrano nel catalogo nativo dal passo dopo, per il
  resto della vita del runner** (la chat ne usa uno per molte esecuzioni:
  vale per tutta la conversazione, finché il runner non si ricostruisce).
  Il motivo: llama.cpp vincola il nome di una chiamata nativa agli
  strumenti elencati nella richiesta, quindi uno schema letto solo nel
  testo del risultato non sarebbe chiamabile. Il catalogo si legge a ogni
  chiamata (`buildOllamaChat` prende un secondo elenco come funzione), e chi
  lo cresce è un `McpToolLoadout` per runner, condiviso fra executor e chat.
  Costo: il prompt cambia in cima e llama.cpp rilegge il contesto una volta
  per ogni ricerca che sblocca qualcosa.
- **Il gate non cambia.** Uno strumento nascosto è chiamabile come prima
  (`refusalFor`, allowlist, trust gate, plan mode): «su richiesta» decide
  cosa il modello *vede*, non cosa può fare.
- Classe di capacità di `mcp_search`: `retrieval` (legge un catalogo già in
  memoria, non parla con nessun server). Un sottoagente ce l'ha se ha `mcp`,
  come lo script; non lascia tracce (non è un «cambiamento» per il verdetto
  e non sporca il gate QA). In plan mode gira normalmente: è una lettura.

### Con lo script

Le firme dei server su richiesta **non** stanno nella descrizione di
`mcp_script`: rimetterle lì annullerebbe il risparmio. Gli strumenti già
sbloccati sono funzioni dello script come gli altri; quelli non ancora
trovati restano raggiungibili con `call_tool("mcp__server__tool", {...})`,
e la descrizione dello script lo dice.

## Misura (prima di accenderlo di default)

Come F7: tre compiti su un server MCP reale (un risultato grosso da
filtrare, una catena di 3–5 chiamate dipendenti, una sola chiamata
semplice), 5 prove per lato su Qwen 27B, contro la via diretta: turni,
tempo, token di contesto, compito riuscito. Solo se vince su almeno due su
tre e non perde sulla chiamata semplice, si propone all'utente di
accenderlo.
