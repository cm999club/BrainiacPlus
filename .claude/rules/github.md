---
paths:
  - "lib/core/services/{git,github,env_vault}/**"
  - "lib/features/connections/*git*.dart"
  - "lib/features/ai_assistant/services/{github_context,agent_git_identity}.dart"
  - "lib/features/**/*github*"
  - "lib/features/**/project_env_panel.dart"
---

# GitHub, SafeGit e variabili

Tre cose: parlare con GitHub attraverso `gh`, far passare ogni git dell'app
da SafeGit, mandare le variabili del `.env` a GitHub. Codice in
`lib/core/services/{github,git,env_vault}/`.

## Da non rompere

- **Ogni git lanciato dall'app passa da SafeGit** (`runSafeGit`,
  `SafeGit.plan`): `safe_git_guard_test.dart` rifiuta ogni altro
  `Process.run('git', …)`, runner o riga di shell in `lib/`.
- Mai `--force`. Gli hook del progetto non girano mai dall'app.
- Pubblicare è `CapabilityClass.publication` (`publishesOutward` in
  `command_guard.dart`): con qualcuno davanti chiede conferma, da sola si
  rifiuta.
- I `run` dell'agente non hanno le credenziali di `gh` e `git` (scelta
  dell'utente, 2026-11-24): l'agente pubblica solo dallo strumento `github` o
  dalla card.
- Il valore di un segreto va a `gh` **solo su stdin**, mai negli argomenti.
- Il token dell'app è un segreto pieno: cartella coperta, valore fra quelli
  noti degli scrubber, forme `ghu_`/`ghr_`/`gho_`/`ghp_`/`ghs_`/`github_pat_`
  nascoste anche in Go.

## GitHub

| Pezzo | File o nome |
|---|---|
| Legge | `GhClient` |
| Scrive (`gh repo create`, `git push`) | `GhPublisher` |
| Lancia `gh`, col token come `GH_TOKEN` | `runGhProcess` |
| GitHub App «BrainiacPlus»: device flow, solo Client ID, nessun secret | `github_app.dart`; token in `~/.brainiac/github/app_token.json` |
| Dove andrebbe un progetto: account, repository, chi lo vede, che cosa manca | `readGithubDestination` in `github_destination.dart` |
| Scheda in «Connessioni» (stato, mai il token) | `github_connection_card.dart` |

- L'app crea repository solo se la sua installazione ha il permesso
  (`GhInstallation.canCreateRepos`): non l'ha, ed è una scelta dell'utente.
  Senza, «Salva versione» apre github.com/new già compilato.
- Una visibilità che GitHub non dice è «sconosciuta», mai «privato».
- I commit dell'agente hanno autore `BrainiacPlus (<motore> · <modello>)
  <brainiacplus@local>`, messo dall'ambiente di ogni `run`; il committer è
  l'utente.

## SafeGit (`lib/core/services/git/safe_git.dart`)

Perché esiste: un `run` dell'agente può riscrivere `.git/config` o piantare
link, e il git dell'app eseguirebbe ciò che ci trova.

- **Repository fissato** (`GIT_DIR`, `GIT_WORK_TREE`) e git di sistema.
- **Configurazione letta una volta** e copiata in una cartella comune privata
  (`~/.brainiac/safe_git/`, `GIT_COMMON_DIR` lì; il resto sono link alla vera):
  git legge esattamente ciò che SafeGit ha elencato.
- **Ritorno**: ciò che git riscrive (`config`, `packed-refs`, `shallow`,
  l'`HEAD` del worktree principale) torna con un `.lock` attraverso il
  descrittore tenuto dall'inizio (`openat`/`renameat`). Se intanto `.git` è
  stato spostato o sostituito, non si scrive niente e la chiamata fallisce.
- **Chiavi che avviano programmi** ricoperte dalla riga di comando (anche
  `gpg.*program` e `merge.verifySignatures`); niente config globale o di
  sistema, salvo identità e poche chiavi passate una a una.
- **Rete**: solo https e ssh, un solo credential helper, `gh auth
  git-credential`.
- **`worktree`** solo per le copie dei thread (`add -b thread/…`, `remove`,
  `prune`, `list --porcelain`), dentro `~/BrainiacPlus/thread` e senza link
  sulla via. Dopo `add` il file `.git` della copia si ripunta sulla cartella
  vera.

Rifiuta, e va lasciato rifiutare:

- `include`/`includeIf`, `commondir` piantato, `extensions.worktreeConfig`;
- `http.*`/`url.*` nel repository per push e fetch;
- `add` e `stash` coi sottomoduli; il push di un repository Git LFS (si fa dal
  terminale);
- un `config` che è un link, o un link nella cartella comune (salvo `hooks`),
  nei figli di `objects/`, in `objects/info`, `refs` e `logs`.

## Variabili su GitHub (sezione GITHUB di «Variabili d'ambiente»)

- Manda le variabili scelte ai segreti o alle variabili delle Actions, al
  repository o a un ambiente, o il file intero in `ENV_FILE_B64` (base64).
  Codice: `gh_secrets.dart`, stati e conferma in `github_env_plan.dart`.
- Pubblica solo un clic della persona sul riepilogo.
- I segreti non si rileggono: «da aggiornare» viene dalle impronte salate di
  `~/.brainiac/github_env_sync.json`; una `run` che lo nomina è rifiutata.

### Copia cifrata `.env.age` (`env_vault/`)

- Cifrata con `age` per la chiave della persona, una per persona, in
  `~/.brainiac/env_vault/brainiac-env-key.txt`: generata, mai nel progetto, mai
  sostituita dall'app.
- Si aggiorna a ogni salvataggio solo se esiste già, mai sopra una copia di
  un'altra chiave senza conferma.
- Agli agenti la cartella è vietata e ogni `AGE-SECRET-KEY-1…` è nascosto al
  modello, anche nel prompt.

## Sistemi

- **Linux**: git, gh e age solo se di root (`trustedTool`).
- **macOS** (scelta dell'utente, 2026-12-21: protezioni piene): stesso
  SafeGit coi descrittori. Fidati anche i programmi di Homebrew, se di root o
  della persona e non scrivibili da altri. Suite di git, cloud e env_vault
  obbligatorie nel workflow `macos-build`.
- **Windows**: `plainMode`, cioè stesse coperture ma senza copia privata della
  configurazione. git, ssh, gh e age dai percorsi di
  `windowsTrustedCandidates`. Le copie dei thread non funzionano ancora (il
  controllo vuole una home che comincia con `/`); gh e age da winget non sono
  provati.

## Prove

- `test/core/services/{git,github,env_vault}/`,
  `test/windows/safe_git_plain_test.dart`.
- Dal vivo in `test/live/`: `github_live_check_test.dart`,
  `env_github_live_check_test.dart`, `env_vault_live_check_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-11-05-github-link-design.md`,
  `2026-11-24-github-app-design.md`, `2026-11-23-env-github-design.md`.
