# Cronologia del progetto: versioni, rami, diff e AI locale

Data: 2026-11-10. Stato: approvata dall'utente il 2026-11-11.
Bozze approvate in chat («Bello mi piace», poi «Procediamo»):
[cronologia](assets/2026-11-10-project-history/history2.png),
[modifiche](assets/2026-11-10-project-history/diff2.png),
[tornare indietro e salvare](assets/2026-11-10-project-history/restore.png).

## 1. Perché

Oggi la pagina di un progetto mostra solo gli ultimi 10 commit (hash,
oggetto, autore, data) e le modifiche in sospeso, più «Sincronizza»
(commit + pull --rebase + push). Non si vede **cosa** è cambiato, non si
può **tornare** a una versione vecchia, i rami non esistono. L'agente fa
commit da solo (firmati `BrainiacPlus (<motore> · <modello>)`, spec
2026-11-05): la persona deve poter vedere, capire e annullare quello che
ha fatto, senza aprire un terminale o IntelliJ.

Riferimento esplicito dell'utente: **il diff come lo mostra IntelliJ IDEA**
(affiancato, blocchi colorati, frecce fra le modifiche) e il log coi rami.

## 2. Obiettivi

1. **Cronologia** di un progetto: commit raggruppati per Oggi · Ieri ·
   Questa settimana · Prima, grafo dei rami (linee colorate come IntelliJ),
   chi l'ha scritto (✦ agente / iniziale della persona), tag, `HEAD`,
   ↑ da pubblicare / ↓ da scaricare rispetto a `origin`, ricerca per
   messaggio, file e autore, filtro Tutti · Miei · Dell'agente.
2. **Barra del tempo** con ◀ ▶: un passo = un commit del ramo corrente
   (prima-genitore); «sei qui» e «adesso (non salvato)».
3. **Modifiche (diff)** di un commit, o fra due commit qualsiasi
   («confrontato con ▾»), o delle modifiche non salvate: lista file con
   barrette +/−, vista **Affiancato** e **Unico**, parole cambiate
   evidenziate dentro la riga, righe uguali chiuse («⋯ N righe uguali —
   mostra»), mappa delle modifiche a destra, ▲ ▼ fra i blocchi.
   Tastiera: ↑↓ blocco, ←→ file, `A` chiedi all'AI, `Esc` chiude.
4. **Tornare indietro**, tre strade in ordine di sicurezza:
   - **Prova questa versione** (consigliata): il codice torna a quel commit
     per provarlo; le modifiche non salvate vengono messe al sicuro prima;
     «Torna al presente» rimette ramo e modifiche com'erano. Una striscia
     gialla resta visibile finché si è nel passato.
   - **Riparti da qui in un ramo nuovo**: ramo nuovo da quel commit, ci si
     sposta sopra; il ramo di prima non si tocca.
   - **Butta via i commit dopo**: il ramo corrente torna a quel commit;
     **prima** l'app crea il ramo di riserva `riserva/<AAAA-MM-GG-hhmm>`
     sul punto di prima, così si annulla.
5. **Rami locali**: elenco locali e remoti, cambia ramo, nuovo ramo (dal
   ramo corrente o da un commit), rinomina, elimina (solo se già unito).
6. **Salva versione** (commit): scegli i file con le spunte, i segreti
   esclusi da soli e non spuntabili, messaggio **proposto dall'AI dal
   diff** (riscrivi · più breve · in italiano), autore la persona.
   «Salva e pubblica ↑» = commit + push passando dallo strumento GitHub
   esistente (`GhPublisher.push`, con la sua conferma).
7. **AI locale** dappertutto, in sola lettura:
   - «In breve» sul commit scelto (due righe + rischio basso/medio/alto);
   - «✦ Spiega» su ogni blocco del diff;
   - riquadro domande sotto il diff (scritte o a voce, Ctrl+M) con chip
     «Spiegami questa modifica», «Può rompere qualcosa?», «Cosa perdo se
     torno indietro?», «Scrivi un test per questo»;
   - «Porta in chat»: la domanda e il riferimento al diff vanno nella chat
     del progetto (lì l'agente può anche agire).
8. **Grafica e UX** curate quanto le bozze: colori della plancia
   (`HudTheme`), stati vuoti che invitano, niente testo inglese visibile,
   etichette per Orca.

## 3. Non obiettivi (questa volta)

- Merge, rebase, cherry-pick, risoluzione dei conflitti, stash a mano.
- Scrivere su GitHub oltre al push già esistente (PR = passo 7 della spec
  GitHub).
- Diff di file binari (si dice «file binario, N KB → M KB») o immagini.
- Riscrivere commit già pubblicati. **Mai `--force`**, mai `reset` di un
  ramo remoto.
- Blame riga per riga.

## 4. Anti-obiettivi (sarebbe un fallimento anche se funziona)

- **Perdere lavoro**: nessuna azione può far sparire modifiche non salvate
  o commit senza che esista una via per riaverli (stash per le modifiche,
  ramo di riserva per i commit). Se la messa al sicuro fallisce, l'azione
  non parte.
- L'AI che **cambia** qualcosa da questo pannello: qui legge e spiega
  soltanto; per agire si passa alla chat.
- Bloccare la GPU: «In breve» non deve mettersi in coda dietro una run o
  una ricerca (vedi §6.4).
- Rimuovere o rompere «Sincronizza» e la lista commit esistente prima che
  la nuova sia in piedi (poi «Sincronizza» se ne va: §6.7).

## 5. Vincoli

- git solo con **liste di argomenti**, mai stringhe di shell (come
  `readProjectRepo`, `GhPublisher`): `ProjectGitService` interpola nella
  shell e non va esteso. Timeout e kill come `runGit`.
- Sotto `flutter test` i provider dell'app non lanciano git (come
  `projectRepoGitProvider`); i test che vogliono git veri usano repo
  temporanei.
- Ogni chiamata al modello passa da `InferenceGate`; parametri da un
  `ModelUse` nuovo nel profilo **Strumenti rapidi** (i numeri solo in
  `ModelProfiles.defaults`, guardia `no_hardcoded_params_test`).
- Lo stash di git è condiviso con altri worktree e sessioni: mai `stash
  pop` alla cieca, sempre per sha (vedi §6.3).
- Gate: `dart format lib test && flutter analyze && flutter test`;
  coverage ≥ 80 % sul nuovo codice, ≥ 90 % sulla parte che sposta il
  codice nel tempo (è la parte che può perdere lavoro).
- Nessuna dipendenza nuova prevista (diff e parsing si scrivono in Dart).

## 6. Come (deciso)

### 6.1 Dove vive

- **Dart puro** in `lib/core/git_history/`: lettura del log con i genitori
  e calcolo delle corsie del grafo, parser del diff unificato in file →
  blocchi → righe (affiancate e uniche) con le parole cambiate, modello
  della prova nel tempo, filtri e raggruppamenti per giorno.
- **Operazioni git** in un servizio con `GitRunner` iniettabile (lo stesso
  typedef di `project_repo.dart`).
- **UI** in `lib/features/dashboard/history/`:
  - la card **GIT** della pagina progetto diventa la versione compatta
    (barra del tempo, ultimi commit con icona autore, modifiche non
    salvate, «Salva…») con ⤢ che apre la schermata;
  - **`ProjectHistoryScreen`** a tutto schermo (come `CodeGraphScreen`):
    cronologia + dettaglio, e il diff che si apre al posto del dettaglio
    o sotto, come nelle bozze;
  - il pannello staccabile `_pGit` mostra la versione compatta.
- La riga nella mappa di `.claude/CLAUDE.md` va aggiunta.

### 6.2 Cosa legge

- Log: `git log --all --date-order --format=<campi con %x00>` con sha,
  genitori, autore, email, data, oggetto, ref; a pagine (200 per volta,
  «Carica altri»). Corsie calcolate in Dart.
- ↑↓: `rev-list --left-right --count HEAD...@{upstream}` se c'è upstream.
- Diff: `git diff --no-color --find-renames -U<n> <a> <b> -- <file>`, file
  per file quando servono; lista file con `--numstat`. Binari e file oltre
  una soglia (es. 1 MB o 5 000 righe) mostrano un riassunto, non il testo.
- Autore agente = email `brainiacplus@local`.

### 6.3 Prova nel tempo (time travel)

Stato salvato in `.git/brainiac/time_travel.json` (dentro `.git`: non
finisce nei commit e sopravvive al riavvio dell'app):
`{branch, headSha, stashSha | null, at}`.

- Entrata: se ci sono modifiche (anche file non tracciati, non gli
  ignorati) → `git stash push --include-untracked -m "brainiac:time-travel:<ts>"`,
  si legge lo sha dello stash appena creato e lo si scrive nello stato
  **prima** di muoversi; poi `git switch --detach <sha>`.
- «Torna al presente»: `git switch <branch>`, poi se c'è `stashSha`
  `git stash apply <stashSha>` e, solo se l'apply riesce, si toglie
  quella voce cercandola per sha (mai `stash@{0}` alla cieca). Se l'apply
  va in conflitto: la voce resta, la striscia lo dice con parole semplici
  e offre «Apri nel terminale».
- «Tienila (nuovo ramo)»: `git switch -c <nome>` dal punto provato, poi lo
  stash si riapplica come sopra se la persona lo chiede.
- All'avvio, se lo stato esiste, la striscia gialla ricompare.
- **Durante la prova l'agente non scrive in quel progetto**: gli strumenti
  di scrittura e `run` che non sono in sola lettura rispondono «il
  progetto è in prova della versione di <quando>: torna al presente
  prima». La coda in background idem.

### 6.4 AI locale

- Un servizio sola lettura, `ModelUse` nuovo (es. `historyExplainer`,
  profilo Strumenti rapidi), sempre via `InferenceGate`, risposta in
  streaming, «Ferma». Contesto: oggetto e corpo del commit, lista file con
  numstat, e il testo del diff **tagliato** a un tetto (es. 12 000
  caratteri, prima i blocchi scelti); il prompt dice cosa è stato tagliato.
- «In breve» parte da solo solo se il gate è libero; altrimenti mostra
  «Riassumi» e non si accoda. I riassunti si tengono per sha in
  `.git/brainiac/history_notes.json`.
- Messaggio del commit: stesso servizio, formato commit semantico in
  inglese (la convenzione del repo); «in italiano» lo riscrive.
- «Porta in chat»: riempie il composer della chat del progetto
  (`composerPrefillProvider`) con la domanda e il riferimento
  `commit <sha7>, file <percorso>`.

### 6.5 Sicurezza delle azioni

- «Butta via»: conferma con conteggio commit e file; se fra quei commit ce
  n'è qualcuno già su `origin`, lo dice («già pubblicati: sul sito restano;
  qui li togli solo in locale») e non offre nulla che riscriva il remoto.
- Cambio ramo con modifiche non salvate: prova `git switch`; se git
  rifiuta, propone «Mettile al sicuro e cambia» (stash per sha, come
  §6.3) o «Annulla».
- Eliminare un ramo: solo `git branch -d` (già unito); mai il ramo
  corrente né `main`.
- Segreti nella «Salva versione»: le stesse regole di `trackedSecrets`.
- Le voci approvate a voce: nessuna di queste azioni si conferma a voce
  (come le approvazioni in chat).

### 6.6 Scelte mie dopo la lettura del revisore (da controllare)

Decise da me, non dall'utente; l'utente le vede elencate alla consegna.

- **Un solo cancello per la prova nel tempo.** Un provider unico dice se
  un progetto è in prova; lo controllano tutti quelli che scrivono:
  strumenti di scrittura e `run` dell'agente (anche quando il messaggio
  arriva dal telefono, `ComposeOrigin.phone`), la coda in background, le
  automazioni, gli strumenti MCP delle app ArtCraft collegate a quel
  progetto. Se un agente sta già lavorando su quel progetto, «Prova questa
  versione» non parte e lo dice («un agente sta lavorando qui: aspetta che
  finisca o fermalo»).
- **Modifiche fatte dalla persona mentre è nel passato.** Al «Torna al
  presente», se l'albero non è pulito, un dialogo: «Hai cambiato N file
  nella versione di <quando>» → «Salvale in un ramo nuovo»
  (`prova/<AAAA-MM-GG-hhmm>`, commit con autore la persona; predefinito)
  oppure «Annulla». Mai buttate, mai uno stash nascosto in più.
- **Modifiche messe al sicuro e non riapplicate** (conflitto, o «Tienila»):
  la card mostra «Modifiche messe da parte» con quelle create dall'app
  (messaggio `brainiac:`), ciascuna con «Riapplica» e «Vedi»; finché ce
  n'è una, resta visibile. Gli stash non creati dall'app non si mostrano e
  non si toccano. «Tienila (nuovo ramo)» riapplica da sé.
- **Riserve.** Dopo «Butta via» un avviso con «Annulla» (il ramo torna alla
  riserva, con conferma). Nell'elenco rami un gruppo «Riserve» con
  «Ripristina» ed «Elimina» (conferma; qui sì `branch -D`, solo per
  `riserva/*` e `prova/*`).
- **«Salva e pubblica ↑»** mostra la stessa conferma dello strumento
  GitHub (account, repo, branch, quanti commit, autori inattesi, dai fatti
  di `GhPublisher.inspect`): pubblicare chiede sempre un sì.
- **Messaggio del commit proposto dall'AI**: imita gli ultimi 10 commit del
  progetto (semantici o no, lingua); senza storia, semantico in inglese
  come BrainiacPlus.

### 6.7 «Sincronizza» se ne va (scelta dell'utente, 2026-11-11)

Il vecchio «Sincronizza» (`add -A` + commit + `pull --rebase` + push, in
stringhe di shell da `ProjectGitService`) fa tutto in un colpo e, dopo un
«Butta via» di commit già pubblicati, li riscaricherebbe. L'utente ha
scelto: **sostituirlo**.

- Nella card nuova al suo posto: **«Salva versione»**, **«Salva e
  pubblica ↑»** (§6.6, sempre con conferma) e **«Aggiorna da GitHub ↓»**.
- «Aggiorna da GitHub»: `git fetch` del remoto del ramo, poi solo
  `git merge --ff-only @{upstream}`. Se il ramo e GitHub hanno preso
  strade diverse non scarica nulla e lo dice con parole semplici («qui e
  su GitHub ci sono commit diversi: unirli è un'operazione che questa
  pagina non fa») con «Apri nel terminale». Mai rebase, mai merge con
  commit di unione.
- Prima di scaricare mostra quali commit arrivano. Se fra questi ci sono
  commit buttati via con «Butta via» (raggiungibili da un ramo
  `riserva/*`), lo dice («tornano i commit che hai buttato via il
  <quando>») e chiede un sì.
- Un push rifiutato perché GitHub ha commit che qui non ci sono (anche
  dopo un «Butta via») si spiega così, senza proporre `--force`.
- `_gitSyncButton`, `_CommitMessageDialog` e la parte di
  `ProjectGitService` che servono solo a «Sincronizza» si tolgono nello
  stesso passo in cui la card nuova li rimpiazza, non prima.

## 7. Lasciato al costruttore

- Divisione in passi e PR (una responsabilità per PR), ordine.
- Algoritmo delle corsie e dei colori dei rami; l'algoritmo di diff per le
  parole dentro la riga.
- Dimensioni, animazioni, scorciatoie oltre quelle elencate, layout sotto
  una certa larghezza.
- Nome esatto del `ModelUse` e i suoi numeri nel profilo.
- Se la schermata tiene la cronologia a sinistra e il diff a destra o
  sopra/sotto, purché le tre bozze restino riconoscibili.

## 8. Prove

- Unità: parser del log e corsie (rami, merge, storia lineare), parser del
  diff (aggiunte, tolte, rinomine, binari, file nuovi/cancellati, `\ No
  newline`), parole cambiate, raggruppamento per giorno, filtri.
- Repo temporanei veri: prova nel tempo con modifiche e file non
  tracciati → torna al presente identico byte per byte; «Butta via» crea
  la riserva e si annulla; cambio ramo con modifiche; uno stash estraneo
  già presente non viene toccato.
- Widget: card compatta, schermata, diff affiancato/unico, striscia gialla,
  agente rifiutato durante la prova.
- PNG su richiesta come la plancia (`HISTORY_PNG=<cartella>`).
- Dal vivo, a GPU libera: «In breve» e «Spiega» su un commit vero.

## Esito (2026-11-11)

Costruita sul ramo `feat/project-history` dal piano
`docs/superpowers/plans/2026-11-11-project-history.md` (16 passi).

- **Dart puro** in `lib/core/git_history/`: log e corsie, parser del diff
  e righe affiancate/uniche con parole cambiate, `HistoryReader`,
  `TimeTravel` (prova nel tempo), `BranchOps` (rami, «Butta via» con
  `riserva/*`, `reset --keep`), `SaveAndUpdate` (salva i file scelti,
  aggiorna solo `--ff-only`), contesto per l'AI e note per sha.
- **Cancello unico** in `AgentToolExecutor._execute`
  (`time_travel_guard.dart`): durante una prova rifiuta scrittura, comandi
  non di sola lettura, MCP e pubblicazione; legge un file, non lancia
  processi.
- **UI** in `lib/features/dashboard/history/`: `ProjectHistoryScreen`,
  `DiffScreen`, finestre Salva/Aggiorna, pannello Rami, striscia gialla,
  «Modifiche messe da parte», card compatta al posto della vecchia.
- **«Sincronizza» tolto** (§6.7) con il dialogo del messaggio, quello
  dell'esito, `ProjectGitService.sync` e i suoi test, i provider dei
  commit e delle modifiche della card vecchia.
- **`ModelUse.historyExplainer`**: profilo Strumenti rapidi, 1 024 token,
  0,2, ragionamento spento (scelta mia: risposte brevi mentre si aspetta).

Scostamenti (le scelte sono nel registro del piano):

- «Apri nel terminale» è «Comandi»: un dialogo con
  `cd '<cartella>' && git status` da copiare (il terminale dell'app non
  prende una cartella).
- I file binari dicono «File binario: non si mostra come testo.» senza
  le dimensioni.
- L'avviso dei commit buttati via in «Aggiorna» non dice la data.
- Durante una prova i pulsanti per tornare indietro sono spenti: si esce
  dalla striscia.
- `ProjectGitService.recentCommits/changedFiles/hasRemote` restano ma nel
  codice dell'app non li chiama più nessuno: toglierli chiede l'ok.

Prove: 13 708 test verdi, analisi pulita, copertura del codice nuovo
90,2 % (prova nel tempo 96,3 %). Dal vivo il 2026-11-11
(`HISTORY_LIVE=1`), Qwen3.8-27B su llama.cpp, su un clone di questo
repository: «In breve» in 6,0 s con «Rischio: medio», «Spiega» in 9,1 s,
prova nel tempo andata e ritorno con un file modificato e uno nuovo,
stato git identico. PNG: `HISTORY_PNG=<cartella>`.
