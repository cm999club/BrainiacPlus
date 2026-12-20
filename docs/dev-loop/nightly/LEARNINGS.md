# LEARNINGS — memoria del team notturno

Lezioni concrete e riusabili. Massimo ~150 righe: si condensa, non si accumula.
Ultimo aggiornamento: 2026-11-16.

## Consegna prima di tutto (2026-11-09)
- **Le patch del 2026-11-07 sono andate perse**: il device bridge è caduto prima della consegna e
  sono rimaste solo negli allegati di quella conversazione. Regola: appena un pacchetto è
  approvato, `git format-patch` SUBITO nella cartella dell'utente (e il report nel progetto
  claude.ai con `project_write`), non alla fine della notte.
- La cartella non è connessa a inizio sessione: `device_request_folder_access` su `~/BrainiacPlus`
  viene concesso subito (sette notti su sette). `device_stage_files` dà ancora `session_stale_relogin`
  (11-06, 11-09, 11-10): niente cloud, si lavora nella VM. Il repo GitHub è privato e `GH_TOKEN` non vale.

## VM del 2026-11-16: toolchain di un altro utente, disco pieno (LEGGERE PRIMA)
- Ogni sessione ha un utente diverso (`id`): `/tmp/tc` della notte prima è di `nobody`, sola lettura,
  e parte di `pubcache` non è nemmeno leggibile. Non si può cancellare né scrivere. `/` aveva 1,3 GB liberi.
- Ricetta (5 min): `cp -as /tmp/tc/flutter /tmp/tc2/flutter` (albero di link, 158 MB), poi sostituire con
  copie vere i link dei file in `bin/` e `bin/internal/` (gli script risolvono il proprio path) e in
  `bin/cache/` (maxdepth 1: stamp, `flutter_tools.snapshot`), e i file in `packages/*/.dart_tool` e
  `packages/*/pubspec.lock`; `.git` → file `gitdir: /tmp/tc/flutter/.git`; `git config --global --add
  safe.directory '*'`. `PUB_CACHE=/tmp/tc2/pubcache` nuovo (523 MB). Go: `/tmp/tc/go` è leggibile, usarlo.
- `/dev/shm` (512 MB) si SVUOTA a ogni chiamata device_bash: buono per `TMPDIR`, `GOCACHE`, `~/.dartServer`
  (link a `/dev/shm/dartServer`, `mkdir -p` in env.sh). Il modcache Go (245 MB) si scarica, si usa per il
  pacchetto Go e poi `go clean -modcache` (fare il Go per primo).
- La prossima notte `/tmp/tc2` sarà a sua volta di un altro utente: ripetere lo stesso trucco partendo da lì.
- Main ora è su Flutter 3.50 + `material_ui` (unite dall'utente il 15/11): niente più 3.44.

## Builder in parallelo con i reviewer: un worktree per builder (2026-11-16)
- Collisione: un builder Go ha trovato il clone sul branch di un builder Flutter e ci ha scritto. Regola:
  il clone resta su `main`, ogni builder `git -C repo worktree add -b <branch> /tmp/ntX/work/wt-<slug> main`
  (path FUORI dal clone), copia `.dart_tool/package_config.json` e `package_graph.json` dal clone (niente
  pub get, lock invariato), `worktree remove --force` alla fine. I reviewer leggono con `git show`.
- Ritmo: builder Flutter + reviewer in sola lettura in parallelo; i rilievi tornano allo stesso builder
  (SendMessage); 5 pacchetti in ~85 min con 8 agenti di ricognizione (~4 min).
- Verifica finale: worktree `combo` con `git am -3` delle 5 serie + analyze + test toccati (390 in 2 chiamate).
- Font di sistema assenti nella VM: 6 test PNG/`automation_row_test` falliscono in baseline (Ubuntu-L.ttf).

## Review 2026-11-16: cosa è stato bocciato
- Spostare file «nella cartella giusta» non basta: se quella cartella ha un proprietario (`ProjectIdentityStore`,
  `identity.json` con digest), ogni scrittura deve passare dal suo servizio, o il JSON resta incoerente e le
  cache per digest mostrano il vecchio. Cercare chi altro scrive in quella cartella prima di toccarla.
- `select` di Riverpod su un campo: emettere `copyWith()` identico non lo risveglia → contatore di revisione.
- Un processo avviato va drenato (stdout/stderr) e fermato anche se il widget si smonta DURANTE l'avvio.
- File privati: cartella 0700 prima del tmp, poi tmp → chmod 600 → contenuto → rename.
- Pulire uno stato (`clearPendingAsk`) può contraddire una scelta già testata: cercare il commit/test che la fissa.
- `grep $'\x00'` non trova i NUL (bash non passa NUL negli argomenti): usare `tr -cd '\000' | wc -c`.

## Toolchain nella VM (ricetta 2026-11-15, dopo il reset della VM del 11-14)
- La VM può essere ripristinata: `/tmp/tc*` sparisce, `/` torna a ~3,9 GB liberi, `/sessions` ~160 MB.
  Controllare `ls /tmp/tc/flutter/bin` all'inizio; se manca, reinstallare (~10 min in tutto):
  1. `curl -sL -C - -o /tmp/tc/fl.tar.xz <archive 3.44.9 da releases_linux.json>` (1,5 GB in <160 s; sha256 `a9120fa4…`).
  2. `tar xJf … --exclude='flutter/bin/cache/artifacts/engine/android-*' --exclude='flutter/bin/cache/flutter_web_sdk'
     --exclude='flutter/.pub-preload-cache'` → 1,4 GB (completo 2,4 GB: non ci sta); poi `rm` del tar.
  3. Go: `curl -sL https://go.dev/dl/go1.21.13.linux-amd64.tar.gz | tar xz` in `/tmp/tc`.
  4. `git config --global --add safe.directory /tmp/tc/flutter`; `flutter config --no-analytics`.
  5. `/tmp/tc/env.sh`: PATH flutter+go, `PUB_CACHE=/tmp/tc/pubcache`, GOPATH/GOCACHE in /tmp/tc,
     `GOTOOLCHAIN=local`, `GOFLAGS=`, `TMPDIR=/dev/shm/nt`. `flutter pub get` nel clone: 478 MB, lock invariato.
- Clone in `/tmp/nt<data>/work/repo`, `ln -sfn /tmp/nt<data>/work $HOME/work`; regole dei builder in
  `/tmp/nt<data>/work/BUILDER_RULES.md` (riscriverle se la VM è nuova: base, baseline, trailer, gate).
- Worktree sempre con path assoluto FUORI dal clone (dentro: l'analyze vede 63 errori). `go test -race` non ci sta.
- Dopo ogni test `rm -rf build /dev/shm/nt/*`. Prova del rosso con `git stash -- lib`, mai `checkout -- file`.
- Baseline rossa VM: vedi «Gate e tempi», più (dal merge office, da capire) `background_agents_recording_test` (3),
  `agent_transport_errors_test` (7), `code_map_wiring_test` (1), `team_lean_calls_test` (2), `inference_gate_test` (1).

## Pile di patch e ribasature (11-12, 11-13)
- Main fermo: niente ricognizione larga, si parte dal «Piano per la prossima notte».
- Pacchetti sugli stessi file: il builder parte dal branch del precedente (`BASE` nel brief); se il precedente
  cambia, `git rebase --onto <nuova> <vecchio-tip> <branch>`. Serie vecchia: `git am -3`, conflitto risolto
  tenendo entrambe le parti (riga nel commit); a fine notte `git am -q -3 … || git am --abort` per serie su main.
- Patch rigenerate con lo stesso nome (nella cartella non si cancella). I builder vogliono il TESTO delle note.
- Respinte (11-13): contatore di generazione → anche la generazione MOSTRATA e `identical(map[k], n)` dopo
  l'await; `git add -A -- <paths>` con una `D ` in indice fallisce; ogni `switch -c` → add → commit vuole il
  rollback; `Utf8Decoder(allowMalformed: true)` sull'output di processi; commenti che promettono più del codice.
- I fake `failingOn([...args])` confrontano gli argomenti in ordine: un flag nuovo a git li rompe.

## Flutter 3.50 nella VM (2026-11-15 pomeriggio)
- `~/.dartServer` riempie `/sessions` (163 MB): symlink a `/tmp/tc/dartServer`, o i test che scrivono in `$HOME`
  falliscono con «No space left» (falsi rossi: automation_repository, project_context_injection, restart).
- Suite completa: 841 file in blocchi da 40 con timeout 85 s, due blocchi per chiamata (~22 min); un blocco
  lento va diviso in due da 20. Report json per file: `--file-reporter json:<file>`. Mai `pkill -f flutter`
  dentro device_bash (uccide la chiamata stessa).
- 3.50: `SemanticsNode` confronta le azioni personalizzate con `mapEquals` (callback comprese); `FontLoader.load()`
  chiede un frame asincrono (nei test: `runAsync(delayed zero)` + `pump`); `NetworkInterface.addresses` è
  `List<InterfaceAddress>`; `material.dart` deprecato per `material_ui` (che vuole `intl ^0.20.2`).

## Notte del 2026-11-15 (5 pacchetti, 3 review respinte, ~1 h 50 da toolchain zero)
- Respinte: (a) letture alternative in un parser (opzioni sconosciute che forse prendono un valore) senza
  tetto = esplosione esponenziale: budget unico per chiamata, esaurito → fail-closed. (b) Un'opzione globale
  git prima del verbo sposta il verbo: chi lo legge a indice fisso (`historyGitTimeout` args[2]) sbaglia.
  (c) UI: avviso «Riprova con X» mentre X è disabilitato; con Riverpod 2.6 errore+valore+loading insieme:
  provare la sequenza ok → errore → ricarica in attesa.
- Un tetto in byte in lettura vuole la garanzia in scrittura: i tetti per numero non bastano (strato 3D
  valido fino a 58 MiB, il tetto proposto era 8 MB). Misurare 1-2-3 elementi ed estrapolare; round trip
  pesante sotto tag `perf` (escluso dal gate). «Illeggibile» ≠ «vuoto»: lo sweep si ferma finché c'è un `.bad-*`.

## Dove lavorare
- Container cloud inutile per il repo (`session_stale_relogin` fino al 11-15; 11-16 `GH_TOKEN` non valido, nessun `add_repo`: niente PR): tutto nella VM. Patch su una serie non in main:
  base `base/<data>` = main + serie pendenti. `git cherry-pick -q` NON esiste (errore nascosto da `>/dev/null`).

## VM (device_bash)
- Ogni chiamata è una `bash -c` nuova, ≤ ~170 s; **i processi in background muoiono a fine
  chiamata** (anche nohup/setsid: bwrap `--die-with-parent`). Tutto in passi ripetibili, in primo piano.
- **Mai due flutter insieme**: più device_bash nello stesso messaggio girano in parallelo. Reviewer
  in sola lettura (senza flutter) in parallelo a un builder: ok, ed è il ritmo migliore.
- `go.dev/dl/...` richiede `curl -L`. Attenzione a `cmd1 && cmd2 &` (mette in background tutto).
- Il clone: `git clone --no-hardlinks <bundle o cartella> $HOME/work/repo`; nella cartella
  dell'utente nessuna operazione git (lock non cancellabili).

## Toolchain
- **Versione Flutter da `pubspec.lock`, non da `.metadata`**: oggi 3.50.0 (Dart 3.14). Go 1.21.13.
  `pub get` non deve cambiare il lock. `--no-pub` su analyze/test.

## Gate e tempi (VM 2 core, 3,9 GB)
- `flutter analyze` completo: 10-24 s; `dart format lib test`: ~4 s; un file di test ~8 s.
- Suite completa: vedi «Flutter 3.50 nella VM» (841 file, ~22 min); delegarla a un runner, un blocco per messaggio.
- **Baseline rossa nella VM (38 test, uguale su main)**: `ai_chat_agent_task_test` (25, Ollama
  assente), `voice_input_service_test` (3), `voice_output_service_test` (1), `tool_env_test` (2),
  `project_creation_controller_test` (1, PostgreSQL), i 6 PNG/font delle automazioni
  (`png/*_png_test.dart`, `automation_row_test`). A volte `gpu_metrics`, `graph_settings_panel` sotto carico.
- Gate per pacchetto: format + analyze completi + test del settore e dei dipendenti
  (`grep -rl <simbolo> test`, escludere fixture JSON e harness senza `main`); suite completa una
  volta sul branch che unisce tutte le patch della notte e quelle pendenti.
- Prova del rosso: `git show main:<path> > <path>` nel worktree, test, poi ripristino. Un test che non
  compila su main prova poco: aggiungere un test di comportamento o mutazioni temporanee.

## Review: cosa è stato bocciato o corretto
- (11-10) RESPINTO: «blocco chiuso» non basta la ``` di chiusura: la prima ``` può stare DENTRO una
  stringa JSON e il ramo permissivo estrae un contenuto troncato. In una risposta tagliata conta come
  chiuso solo JSON stretto; ibrido/XML mai. Sempre cercare il controesempio con la ``` nel contenuto.
- (11-10) `everyElement(isFalse)` passa su una lista vuota: aggiungere `hasLength(n)`.
- (11-10) Distinguere «non letto» da «non collegato»: un exit 124/timeout o un output illeggibile non
  è un logout; controllare TUTTI i chiamanti (anche i messaggi dello strumento dell'agente).
- (11-09) Le modifiche alla UI (SnackBar) vogliono widget test; un testo ripetuto in 3 punti → costante.
- (11-09) Un doc-comment non deve promettere sicurezza che non c'è: `filterFilePaths` è solo UI
  (chip «File toccati»), le scritture le governa `ExecutionPolicy`. Leggere i chiamanti prima di dire «guardrail».
- I test devono fallire sul codice vecchio; un test di regressione che passa già su main va dichiarato tale.
  Test di caratterizzazione: provarli con mutazioni temporanee (`git checkout -- file` per ripristinare).
- Sicurezza shell: non mettere in minuscolo un comando prima di leggerne le opzioni (`xargs -P` ≠ `-p`).
  Bash toglie `VAR=…`, parole chiave e redirezioni prima del comando. apt: `install htop-` rimuove.
- CommandGuard/lexer: i reviewer trovano desync del parser (`)` consumata male). Ogni costrutto con
  parentesi va riconosciuto, `)` inattesa → non valutabile → blocco. `assess` non deve mai lanciare.
  Un wrapper senza comando (`sudo -i`, `pkexec`) resta escalation; nome calcolato fail-closed solo per
  `escalatesPrivilege`. (11-07) L'«ombra» delle funzioni (`f() {…}; trap f EXIT`) è stata aggirata 3
  volte (subshell, `unset`, `source`, `BASH_ALIASES`): serve la decisione dell'utente, non un 4º giro.
- Tool call native: possono arrivare tagliate, ma time_limit/repetition fermano anche dopo una chiamata
  intera: decidere dal JSON. «Backend ucciso» arriva come eccezione di Dio, non come chiusura pulita.
- Tetti in memoria: coprire quanto chiede il lettore (`kHistoryLimit + 1`). Niente I/O sincrono in `build`
  di widget ricostruiti spesso. Porta mostrata e porta scritta dallo stesso calcolo.
- Riverpod: una closure che sopravvive ai rebuild usa `ref.container`, con un commento.
- (11-11) Rilievi ricorrenti sui test: un test che legge una variabile d'ambiente dal figlio passa
  se la shell la ha già → asserire anche la costante. Un limite di attesa nel test deve stare
  sotto il timeout del test (30 s) e il rilascio va in `finally`. Una scelta «è un push?» va
  fatta sul verbo (`-C ROOT push`), non su `args.contains`.
- (11-11) Riverpod 2.6: dopo `invalidate`, un errore porta con sé il valore precedente
  (`valueOrNull` non è null): una card che mostra il valore deve guardare anche `hasError`.

- (11-12) git e file ignorati: `switch`/`merge`/`checkout` di default SOVRASCRIVONO i file ignorati
  e `stash -u` non li salva; `--no-overwrite-ignore` li protegge, `reset --keep` non ha l'opzione
  (usare `checkout --no-overwrite-ignore --no-track -B <ramo> X`: `--no-track` serve con
  `branch.autoSetupMerge=always`). Sempre provare i casi cartella↔file, non solo file↔file.
- (11-12) Una `.git` vuota in una sottocartella fa agire git sul repo padre: git dir valida solo con `HEAD`.
- (11-12) «Errore» ≠ «vuoto»: una lettura di `git status` fallita non deve valere «nessuna modifica».

## Repo: fatti scoperti
- La coda `## Dev-loop queue` di TASKS.md è superata (report 2026-11-02): non prendere da lì
  finché l'utente non decide. `graphify-out/` ha modifiche non committate dell'utente: non toccarle.
- Molti `.github/agents/*.agent.md` citano file inesistenti (`devices_mobile`, `security` non esistono):
  fidarsi del codice e della «Mappa» di `.claude/CLAUDE.md`.
- Automazioni accese dal 2026-11-03: la policy non presidiata (`execution_policy.dart:60`) dipende da
  `escalatesPrivilege` → i fix di CommandGuard hanno priorità di sicurezza.
- Su main (al 11-15): Craft, title bar e finestra (`lib/core/window/`), seam macOS, serie GitHub, voce
  (`lib/features/voice/`), `feat/workspace-office` (stanza 3D `lib/features/workspace3d/`, domande degli
  agenti sospese su disco `suspended_run_store.dart`). L'utente ha applicato TUTTE le patch fino al 11-13.
- Processo: 4-5 agenti di ricognizione mirati sui commit nuovi (~3 min), builder sequenziali, reviewer
  distinto con i rilievi rimandati allo stesso builder (SendMessage), max 3 cicli.
