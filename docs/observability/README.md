# Osservabilità — export Prometheus + OTLP delle run agent

> **Fase 3 (2026-08-25)**: oltre alle metriche Prometheus, ogni run agent
> viene esportata come **span OTLP** verso l'ingest openlit dello stack
> (`127.0.0.1:4318/v1/traces`, OTLP/HTTP JSON): un span `agent.run` con
> esito, durata, iterazioni, token e richiesta (cap 500 char). Toggle
> "OTLP traces (openlit)" nella runtime card, default ON; collector spento
> = un POST silenzioso fallito per run, mai un errore. UI openlit:
> <http://localhost:3026>.

L'app espone le metriche degli agenti su **`:9464`** (`GET /metrics`, formato
Prometheus). Il server binda **solo loopback** (`127.0.0.1:9464`): Prometheus
gira in rete host su `127.0.0.1:9090` e lo legge da lì, la LAN no. Fino al
2026-10-11 binda anche i gateway dei bridge Docker, perché Prometheus stava
su una rete bridge e non vedeva il loopback dell'host. Interruttore in
Impostazioni → Sistema → **Osservabilità** («Metriche Prometheus», acceso di
default).

Spec: [`docs/superpowers/specs/2026-08-24-prometheus-export-design.md`](../superpowers/specs/2026-08-24-prometheus-export-design.md)

## Metriche

| Metrica | Tipo | Label |
|---|---|---|
| `brainiacplus_runs_total` | counter | `outcome`, `source`, `plan_mode` |
| `brainiacplus_run_duration_seconds` | histogram | `source` (il padre di un team no: lo osservano i sottocompiti) |
| `brainiacplus_run_iterations` | histogram | `source` (il padre di un team no: lo osservano i sottocompiti) |
| `brainiacplus_run_tokens_total` | counter | `direction` |
| `brainiacplus_run_energy_joules_total` | counter | `source` |
| `brainiacplus_run_stop_total` | counter | `stop_code`, `verdict` |
| `brainiacplus_agent_runs_total` | counter | `agent`, `outcome` |
| `brainiacplus_tool_executions_total` | counter | `tool`, `result` |
| `brainiacplus_tool_duration_seconds` | histogram | `tool` |
| `brainiacplus_knowledge_edges_total` | counter | `source_type`, `target_type`, `relation` |
| `brainiacplus_knowledge_nodes` | gauge | `type` |
| `brainiacplus_knowledge_runs_pruned_total` | counter | — |
| `brainiacplus_project_runs_total` | counter, opt-in | `project`, `outcome` |
| `brainiacplus_project_tokens_total` | counter, opt-in | `project`, `direction` |
| `brainiacplus_project_energy_joules_total` | counter, opt-in | `project` |
| `brainiacplus_queue_depth` | gauge | `state` |
| `brainiacplus_backend_up` | gauge | `backend` |
| `brainiacplus_failover_active` | gauge | — |
| `brainiacplus_build_info` | gauge | `version` |

I counter ripartono da zero al riavvio dell'app (semantica standard: usare
`rate()`/`increase()`). Solo numeri e label chiuse: mai prompt, summary o path.

**Ogni serie con label dichiarate esiste, a 0, dal primo scrape** (dal
2026-10-12). Prima nasceva al primo evento già a 1, e `increase()` non
contava mai quell'evento: con sessioni brevi, quasi ogni metrica leggeva 0.
Fanno eccezione `queue_depth`, `backend_up` e `failover_active`, che il
wiring imposta all'avvio (a 0 prima della sonda direbbero «giù»). La regola
completa, con gli insiemi di valori di ogni label: spec, sezione «Regola del
set chiuso».

Alcune note per leggere i numeri:

- `run_energy_joules_total` è l'energia **dell'intera GPU** nella finestra di
  ogni esecuzione: finestre concorrenti si sovrappongono, la somma è un
  massimo. I pannelli la mostrano in Wh (÷ 3600).
- Il padre di un team conta solo in `runs_total`, `run_stop_total` e
  `agent_runs_total`: token, energia e progetti li contano i sottocompiti.
- `tool_executions_total` conta le chiamate arrivate all'esecutore: i rifiuti
  del gate QA e i «Not run again» del runner non ci passano.
- `knowledge_nodes{type="task"}` è il numero di esecuzioni nella memoria
  dell'app (al più 200), letto dal file all'avvio.

### Nomi dei progetti (opt-in)

Impostazioni → Sistema → **Osservabilità** → «Nomi dei progetti nelle metriche»,
spento di default e disabilitato a metriche spente. Acceso, aggiunge le tre
serie `project_*` con il nome della cartella di al più 20 progetti della
dashboard (`other` oltre, o fuori dalla dashboard; `none` senza progetto), e
`brainiac.project` sugli span OTLP. Le serie partono a 0 all'accensione e
quando un progetto nuovo compare nella dashboard. Spegnendolo spariscono
subito dallo scrape, ma Prometheus tiene quello già letto per la sua
ritenzione (15 giorni). La preferenza vive in `metrics_labels_v1` nelle
SharedPreferences dell'app.

## Stack della workstation (già configurato il 2026-08-24)

- **Scrape**: job `brainiacplus` in
  `~/ai/monitoring/prometheus/prometheus.yml` → `127.0.0.1:9464`. Prometheus
  e Grafana girano in `network_mode: host` su 127.0.0.1
  (`~/ai/compose/monitoring.yml`, versionati nel repo git di `~/ai` dal
  2026-10-11) e leggono anche Qwen (`127.0.0.1:8081`, `qwenctl` lo avvia
  con `--metrics`), la GPU (`:5000`) e Grafana stesso. Reload:
  `docker kill -s HUP prometheus`.
- **Dashboard**: `grafana-brainiacplus-agents.json` (in questa cartella) è la
  copia versionata; quella attiva vive in
  `~/ai/monitoring/grafana/dashboards/brainiacplus-agents.json` (provisioning
  file-based, ricaricata ogni 30s). Per aggiornarla: modifica il JSON nel
  repo e ricopialo lì. Grafana: <http://localhost:3001/d/brainiacplus-agents>.
  La riga **«Dettaglio»** (2026-10-12) aggiunge quattro pannelli: strumenti
  eseguiti per ora e per esito, durata strumenti p95, perché si fermano
  (stop code × verdetto, 24 h), energia GPU nelle finestre (Wh/h, un
  massimo). Ogni espressione su un counter o un istogramma aggrega con
  `sum by (…)`, e nessuna filtra per `instance` (il target è cambiato il
  2026-10-11); lo controlla
  `test/docs/grafana_dashboard_test.dart`. La copia attiva si aggiorna solo
  ricopiando il file:

  ```bash
  cp docs/observability/grafana-brainiacplus-agents.json \
     ~/ai/monitoring/grafana/dashboards/brainiacplus-agents.json
  ```

## Verifica rapida

```bash
curl -s 127.0.0.1:9464/metrics | head          # con l'app in esecuzione
curl -s localhost:9090/api/v1/targets | grep -A2 brainiacplus
```

Il target risulta `down` quando l'app è chiusa: è il comportamento atteso,
le run esistono solo quando l'app gira.

## Come accorgersi che non funziona

Il setup sopra può rompersi in silenzio: il 2026-10-10 Prometheus non
rispondeva su `:9090` da settimane, ogni dashboard era vuota e l'app non lo
diceva. Ora lo dice Impostazioni → Sistema → **Osservabilità**:

- **«Ultimo scrape di /metrics: mai»** con le metriche accese = nessuno sta
  leggendo l'exporter (Prometheus giù, job `brainiacplus` sparito, bridge
  Docker non raggiungibile). Con l'app aperta da più di 15 s deve dire «ora»
  o «N min fa». Con le metriche spente la riga lo dice accanto: «mai» lì è
  atteso.
- **Tre pallini** — Prometheus `:9090` (`/-/ready`), Grafana `:3001`
  (`/api/health`), openlit `:4318` (una risposta HTTP qualunque) — sondati
  solo su `127.0.0.1`, con 1 s di tempo ciascuno, quando la sezione è aperta
  e su «Riprova». Nessun timer in background. Grigio = non risponde.

Dal terminale, gli stessi controlli:

```bash
curl -s 127.0.0.1:9090/-/ready          # «Prometheus Server is Ready.»
curl -s 127.0.0.1:3001/api/health       # JSON con "database": "ok"
curl -s -o /dev/null -w '%{http_code}\n' 127.0.0.1:4318/   # qualunque codice = in ascolto
```

Se Prometheus è giù, lo stack vive in `~/ai/compose/monitoring.yml` (fuori dal
repo, demone Docker di root): il riavvio si fa da lì.

## Vault Obsidian (F6, 2026-10-19)

La memoria dell'assistente si può leggere in **Obsidian**: l'app la scrive
come note Markdown in una cartella tua, che Obsidian apre come un vault. È
una **proiezione**, non un database: la verità resta
`~/.brainiac/knowledge_graph.json` (con il registro consumi e le
`.brainiac/` dei progetti), l'app riscrive il vault da lì e non legge mai
quello che scrivi nelle note. Spenta di default; si accende in
Impostazioni → **Strumenti** → «Vault Obsidian». Solo Linux.
Spec: [`docs/superpowers/specs/2026-10-18-graph-f6-obsidian-vault-design.md`](../superpowers/specs/2026-10-18-graph-f6-obsidian-vault-design.md)

### Dove

`~/Documents/BrainiacPlus Vault`, proposta dalla card; «Cambia…» ne sceglie
un'altra. «Crea il vault» la crea solo se va bene: non temporanea, fuori
dai progetti e da `agent_workspace`, fuori da un repository git sotto
`$HOME`, fuori da un vault Obsidian che usi già, vuota, e — con Obsidian
Flatpak — sotto `$HOME`, `/media`, `/mnt` o `/run/media`, dove Obsidian la
vede. La card dice il motivo di ogni rifiuto. La cartella è tua: backup e
sincronizzazioni la vedono.

### Cosa scrive

| Dove | Cosa |
|---|---|
| `BrainiacPlus.md` | l'indice: le viste, «Da guardare», i progetti, le board, gli ultimi 7 giorni |
| `esecuzioni/<AAAA-MM>/<giorno ora progetto>.md` | una nota per esecuzione: esito, motivo, tempi, token, energia, file scritti, programmi dei comandi, il riassunto di quelle riuscite |
| `codice/<progetto>/…` | una nota per file scritto dalle esecuzioni (`_fuori/` fuori dai progetti, `_senza-cartella/` le vecchie senza cartella) e, se accendi «Note del codice» per un progetto, una per ogni suo file di codice e di test, con import e dipendenti |
| `progetti/<nome>.md` | una per progetto, più «Sandbox degli agenti»: descrizione, esecuzioni, file toccati, link a `memory.md` e alle regole, nomi delle skill |
| `riepiloghi/<AAAA-MM-GG>.md` | un riepilogo per giorno locale, con il link a Grafana |
| `Esecuzioni.base`, `Codice toccato.base`, `Riepiloghi.base` | viste Bases (tabella, kanban «Per stato», «Da guardare», …) |
| `canvas/<progetto>.canvas` | una board per progetto con le esecuzioni che hanno scritto file |
| `.obsidian/` | solo alla creazione: si apre sull'indice, in lettura, con i colori dell'app nel grafo; poi è tuo |
| `.brainiac-vault/` | dell'app: `manifest.json` (cosa ha scritto, con le impronte), `journal.jsonl`, `lock`, `tmp/`, `backup/` |

**Privacy.** Di default struttura e numeri, e il riassunto delle sole
esecuzioni riuscite, filtrato. Mai output degli strumenti, contenuti dei
file, chat o segreti (ogni testo passa da un filtro dei segreti e viene
neutralizzato: niente HTML, template o URI non http(s)). Quattro opt-in,
spenti, sotto l'interruttore: testo delle richieste (80 caratteri), prima
riga dei comandi (120), prima riga degli errori (200), memoria dei
progetti (4.000). Spegnendone uno il testo sparisce da ogni nota dell'app
che non hai cambiato, anche d'archivio; le note cambiate da te restano
come sono e la card le conta; le copie di backup, sincronizzazioni o del
recupero file di Obsidian restano.

**Quando.** 5 s dopo ogni esecuzione (una alla volta), una volta ~20 s dopo
l'avvio, su «Rigenera», quando cambi un opt-in o il codice di un progetto,
e subito prima di «Apri in Obsidian» se la nota non c'è ancora. Con il vault
spento non scrive niente. Per provarla su una copia della memoria, senza
l'app:

```bash
mkdir -p /tmp/vault-prova && cp ~/.brainiac/knowledge_graph.json /tmp/vault-prova/
dart run tool/vault_preview.dart --memory /tmp/vault-prova/knowledge_graph.json \
  --out /tmp/vault-prova/vault --repeat 2
```

### La prima apertura

Obsidian apre solo i vault che conosce, e l'app non scrive mai nel suo
registro. La prima volta «Apri in Obsidian» mostra due passi: «Copia il
percorso», poi «Apri Obsidian» → «Open folder as vault» («Apri cartella
come vault») → la cartella; tornando all'app, «Riprova» apre la nota. Da lì
i pulsanti «Obsidian» (card, dettaglio di un'esecuzione, intestazione delle
esecuzioni, grafo della memoria, grafo del codice) aprono la nota giusta
con `obsidian://open?path=…`.

### Se rinomini, cambi o togli una nota

- **Rinomini o sposti** una nota in Obsidian: l'app la segue (il manifest
  prende il nome nuovo), gli aggiornamenti dei link fatti da Obsidian non
  contano come una modifica, e alla prossima esportazione i link tornano
  col percorso intero.
- **Cambi** una nota: diventa tua e l'app non la aggiorna più; la card
  dice «N note cambiate da te». «Riprendi le note dell'app» (per le viste
  «Ripristina le viste», per le board «Ripristina») copia prima la tua
  versione in `.brainiac-vault/backup/<AAAA-MM-GG HH.MM>/` con il suo
  percorso, poi la riscrive: da lì è di nuovo dell'app.
- **Togli** una nota: non la riscrive finché non premi «Rimetti le note
  tolte».
- Un file tuo con il nome di una nota dell'app non si tocca mai: la nota
  dell'app non si scrive.
- Le note delle esecuzioni che la memoria dimentica (tetto 200) restano,
  come archivio. Si cancellano solo le note del codice intatte, quando
  spegni il codice di quel progetto o il file non c'è più, e mai dopo una
  scansione incompleta.

Un'altra istanza con un'altra memoria (per esempio `flutter run` dal repo)
non scrive nel vault: la card lo dice e offre «Collega questo vault a
questa memoria».

### Come si toglie

- **Solo smettere**: Impostazioni → Strumenti → spegni «Vault Obsidian».
  L'app smette di scrivere; le note restano.
- **«Togli le note dell'app»** (nella card, sotto «Rigenera»): dopo una
  conferma spegne il vault e toglie quello che l'app ha scritto e nessuno
  ha cambiato — lo decide l'impronta del manifest, quindi una nota a cui
  Obsidian ha solo aggiornato i link è ancora dell'app — poi le sue
  cartelle rimaste vuote, poi il suo registro (`manifest.json`,
  `journal.jsonl`, `tmp/`). Restano le note che hai cambiato (da lì sono
  tue), i file tuoi, `.obsidian/`, `.trash/` e le copie in
  `.brainiac-vault/backup/`; una nota che hai spostato non si segue: resta
  dove l'hai messa. Ogni file è ricontrollato subito prima di toglierlo:
  un salvataggio arrivato in quel momento resta tuo. La card, a vault
  spento, dice cosa ha tolto e cosa è rimasto, con «Apri la cartella»; se
  il disco rifiuta qualcosa, il registro resta per «Riprova». Senza un
  manifest di questa memoria non toglie niente. Siccome `.obsidian/`
  resta, «Crea il vault» nella stessa cartella la rifiuta come un vault
  Obsidian tuo: per ricrearlo lì togli prima `.obsidian/`, o scegline
  un'altra.
- Poi, in Obsidian, dal selettore dei vault togli il vault dalla lista;
  la cartella, con quello che è rimasto, è tua. La memoria resta in
  `~/.brainiac`; le preferenze del vault sono la chiave
  `obsidian_vault_v1` nelle SharedPreferences dell'app.
