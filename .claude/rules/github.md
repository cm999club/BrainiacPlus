---
paths:
  - "lib/core/services/{git,github,env_vault}/**"
  - "lib/features/connections/*git*.dart"
  - "lib/features/ai_assistant/services/{github_context,agent_git_identity}.dart"
  - "lib/features/**/*github*"
  - "lib/features/**/project_env_panel.dart"
---

# GitHub

- `lib/core/services/github/`.
- Si delega a `gh`.
- Accanto al suo login c'è la GitHub App «BrainiacPlus» (device flow, solo il
  Client ID in `github_app.dart`, nessun secret): token in
  `~/.brainiac/github/app_token.json`, `runGhProcess` lo passa a `gh` come
  `GH_TOKEN`, anche al `git push` di SafeGit (il suo unico credential helper è
  `gh auth git-credential`) (spec `2026-11-24-github-app-design`).
- È un segreto pieno: `github` sta fra le cartelle dei token (tmpfs in `run`,
  rifiutata dagli strumenti dei file), il valore è fra quelli noti degli
  scrubber e le forme `ghu_`/`ghr_`/`gho_`/`ghp_`/`ghs_`/`github_pat_` si
  nascondono anche in Go.
- `GhClient` legge, `GhPublisher` scrive (`gh repo create`, `git push`, mai
  `--force`); l'agente della chat ha lo strumento `github` e il blocco GITHUB
  nel prompt.
- Pubblicare è `CapabilityClass.publication` (`publishesOutward` in
  `command_guard.dart`): presidiata chiede conferma, non presidiata si
  rifiuta.
- I commit dell'agente hanno autore `BrainiacPlus (<motore> · <modello>)
  <brainiacplus@local>` messo dall'ambiente di ogni `run`; il committer è
  l'utente.
- Scheda in «Connessioni»:
  `lib/features/connections/github_connection_card.dart` (stato di `gh auth`,
  mai il token).
- Design: `docs/superpowers/specs/2026-11-05-github-link-design.md`.
- I comandi `run` dell'agente girano senza le credenziali di `gh` e `git`
  (sandbox, scelta dell'utente del 2026-11-24): l'agente pubblica solo dallo
  strumento `github` o dalla card.

## Ogni git che l'app lancia passa da SafeGit

- `lib/core/services/git/safe_git.dart`, `runSafeGit`/`SafeGit.plan`; la
  guardia `test/core/services/git/safe_git_guard_test.dart` rifiuta ogni altro
  `Process.run('git', …)`, runner o riga di shell in `lib/`.
- Git di sistema, repository fissato (`GIT_DIR`, `GIT_WORK_TREE`), la
  configurazione letta **una volta** (un descrittore; un `config` che è un
  link è rifiutato) e copiata in una cartella comune privata
  (`~/.brainiac/safe_git/`, in sola lettura dentro `run`: `config` copiato, il
  resto link alla vera, come `git-new-workdir`; `GIT_COMMON_DIR` lì), così git
  legge esattamente ciò che SafeGit ha elencato anche se un `run` riscrive il
  `.git/config` intanto; quello che git riscrive lì (`config`, `packed-refs`,
  `shallow`, l'`HEAD` del worktree principale) torna nel repository con un
  `.lock` a fine chiamata, attraverso il descrittore della cartella comune
  tenuto dall'inizio della chiamata (`openat`/`renameat`): se intanto `.git` è
  stato spostato o sostituito da un link, non si scrive niente e la chiamata
  fallisce.
- Il verbo `worktree` passa solo per le copie dei thread (`add -b thread/…`,
  `remove`, `prune`, `list --porcelain`, con la cartella dentro
  `~/BrainiacPlus/thread`, nessun link sulla via; dopo `add` il file `.git`
  della copia si ripunta sulla cartella git vera).
- Ogni chiave che avvia un programma è ricoperta dalla riga di comando (anche
  `gpg.*program` e `merge.verifySignatures`), niente config globale né di
  sistema (identità e poche chiavi passate una a una), `include`/`includeIf` e
  un `commondir` piantato rifiutati, `extensions.worktreeConfig` rifiutato
  (`config.worktree` non si copia), `add`/`stash` rifiutati coi sottomoduli,
  il push di un repository Git LFS rifiutato (dal terminale), un link nella
  cartella comune rifiutato (le sue voci salvo `hooks`, i figli di `objects/`,
  tutto `objects/info`, `refs` e `logs`: un `run` li pianta e il git dell'app
  li seguirebbe).
- I push e i fetch hanno solo https e ssh e un solo credential helper, il `gh`
  di sistema; `http.*`/`url.*` nel repository li rifiutano.
- Gli hook del progetto non girano mai dall'app (nemmeno il pre-push di Git
  LFS).

## Variabili su GitHub

- Sezione GITHUB di «Variabili d'ambiente».
- Manda le variabili scelte del `.env` ai segreti o alle variabili delle
  Actions, al repository o a un ambiente, o il file intero in un segreto
  (`ENV_FILE_B64`, righe come sono scritte, base64).
- `GhSecrets` (`lib/core/services/github/gh_secrets.dart`): il valore va a
  `gh` **solo su stdin**, mai negli argomenti; stati e conferma in
  `github_env_plan.dart`.
- I segreti non si rileggono: «da aggiornare» viene dalle impronte salate di
  `~/.brainiac/github_env_sync.json` (mai il valore; una `run` che lo nomina è
  rifiutata).
- Pubblica solo un clic della persona sul riepilogo.
- Sotto, la **copia cifrata** `.env.age` (`lib/core/services/env_vault/`,
  `age` da apt): cifrata per la chiave della persona, una per persona, in
  `~/.brainiac/env_vault/brainiac-env-key.txt` (mai nel progetto, mai
  sostituita dall'app; la «password» è quella riga, generata, non scelta); si
  aggiorna a ogni salvataggio solo se esiste già, mai sopra una copia di
  un'altra chiave senza conferma.
- Agli agenti la cartella è vietata e ogni `AGE-SECRET-KEY-1…` è nascosto al
  modello, anche nel prompt della chat.
- Design: `docs/superpowers/specs/2026-11-23-env-github-design.md`.
