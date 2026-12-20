# Sandbox di `run` su main, senza credenziali di pubblicazione (2026-11-24) — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** portare su `main` la sandbox bubblewrap dei comandi `run` (Task B1c del piano B)
senza aspettare il piano B, e togliere da dentro la sandbox le credenziali di `gh` e `git`.
L'agente pubblica solo dallo strumento `github` o dalla card, che girano fuori dalla sandbox.
È la scelta dell'utente del 2026-11-24, «Sì, toglile».

**Architecture:**
- I commit di B1c (`ac86c216`, `92cbd07a`, `8108cea4`, `6134d44f`, `a2045e90`) si applicano
  con `cherry-pick` su un ramo da `main` (S1).
- S2 estende `RunSandbox.wrap` con altre maschere. Le cartelle sono tmpfs vuoti, i file e i
  socket sono coperti da `/dev/null`, e le variabili d'ambiente si tolgono con `--unsetenv`.
- Si maschera solo quello che esiste, come oggi: bubblewrap non crea niente nella home.

**Tech Stack:** Dart; bubblewrap di sistema (`/usr/bin/bwrap`). Nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (la sezione della sandbox di
`run`, aggiunta con B1c).

## Global Constraints

- Dentro la sandbox spariscono:
  - `~/.config/gh` (tmpfs);
  - le variabili `GH_TOKEN`, `GITHUB_TOKEN`, `GH_ENTERPRISE_TOKEN`, `GITHUB_ENTERPRISE_TOKEN`
    e `SSH_AUTH_SOCK` (`--unsetenv`);
  - l'agente SSH: i socket `openssh_agent`, `gcr/ssh` e `keyring/ssh` non si rimettono più nel
    tmpfs di `/run/user/<uid>`, e il socket nominato da `SSH_AUTH_SOCK`, se sta altrove, è
    coperto da `/dev/null`;
  - `~/.ssh` (tmpfs: chiavi, `config`, `known_hosts`);
  - `~/.git-credentials`, `$XDG_CONFIG_HOME/git/credentials` (di solito
    `~/.config/git/credentials`) e `~/.netrc` (coperti da `/dev/null`);
  - i depositi degli helper di credenziali di git: `~/.git-credential-cache`,
    `$XDG_CACHE_HOME/git/credential` e `~/.gcm` (tmpfs).
- Per non restare appeso su una richiesta di password, dentro la sandbox valgono
  `GIT_TERMINAL_PROMPT=0` e `GCM_INTERACTIVE=never`. Inoltre `credential.helper` è azzerato
  con `GIT_CONFIG_COUNT=1`, `GIT_CONFIG_KEY_0=credential.helper` e `GIT_CONFIG_VALUE_0=`
  vuoto. È solo una comodità: la barriera vera sono le maschere, perché un comando può
  cambiare le sue variabili.
- Il portachiavi passa dal bus di sessione, che B1c nasconde già.
- I test usano HOME e cartelle temporanee, mai i file veri dell'utente.
- Non si toccano i file della sessione delle chiavi API: `command_guard.dart`, `gh_publisher.dart`,
  `env_vault.dart`, `project_env_store.dart`.
- Ramo `fix/run-sandbox-credentials` da `main`. Niente push.
- Commit semantici in inglese, che finiscono con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Gate: `dart format lib test && flutter analyze && flutter test`, con `rc=$?` letto subito.

## Review Focus

- **`git push` da `run` in un progetto con remoto GitHub e helper `store`**: fallisce subito,
  senza chiedere la password e senza aspettare il timeout. Test in S2 (un `git` finto che
  stampa l'helper e le variabili che vede, dentro la sandbox vera se c'è bwrap).
- **`ssh-add -l` e `cat ~/.ssh/id_ed25519` da `run`**: nessuna chiave. Test in S2.
- **`gh auth token` da `run`**: niente token, né dal file né dall'ambiente. Test in S2.
- **Un computer senza bubblewrap**: il pannello del progetto dice che `run` è difeso solo
  dalla regola lessicale. Test in S2.
- **Un progetto con un token dentro l'URL del remoto in `.git/config`**: resta visibile, è un
  limite scritto nei documenti, non un difetto nascosto.

---

### Task S1 (controller): B1c su main

- [ ] Crea `fix/run-sandbox-credentials` da `main` e applica con `cherry-pick` i commit
  `ac86c216`, `92cbd07a`, `8108cea4`, `6134d44f` e `a2045e90`.
- [ ] Risolvi i conflitti. Togli dalle parti di `.claude/CLAUDE.md` e dello spec ogni frase che
  parla del piano B (social, token Meta), se arriva solo da B1.
  `RunSandbox.prepare` crea anche `~/.brainiac/social`: va bene anche senza B1, perché è
  una cartella vuota 0700.
- [ ] Gate verdi su `main` più B1c. Se B1c non si separa da B1, fermati e dillo a DEV B+.

### Task S2 (Dart): niente credenziali di gh e git dentro la sandbox; il pannello dice i limiti

**Files:**
- Modify: `lib/features/ai_assistant/services/run_sandbox.dart`. Aggiungi `wrap`, le maschere
  e le variabili dei Global Constraints, e il commento in testa al file.
- Modify: `lib/features/dashboard/widgets/project/project_sandbox_panel.dart`. Quando
  `RunSandbox.available()` è falso, o la sandbox non si prepara, il pannello dice: «Su questo
  computer bubblewrap non parte: `run` è difeso solo dalla regola che rifiuta i comandi che
  nominano le cartelle dei token.»
- Modify: `.claude/CLAUDE.md`.
  - Sezione GitHub: «I comandi `run` dell'agente girano senza le credenziali di `gh` e `git`
    (sandbox, scelta dell'utente del 2026-11-24): l'agente pubblica solo dallo strumento
    `github` o dalla card.»
  - Sezione Gateway: l'agente SSH non è più fra i socket che restano.
- Modify: lo spec del gateway, nella sezione della sandbox. Aggiungi le maschere nuove, e
  scrivi questi limiti:
  - un token dentro l'URL del remoto in `.git/config` del progetto resta visibile;
  - con Docker acceso per il progetto, o senza bubblewrap, le maschere non ci sono;
  - restano aperte le credenziali di `~/.npmrc`, `~/.pypirc`, `~/.cargo/credentials.toml` e
    `~/.docker/config.json` (e di altri strumenti, per esempio `~/.aws`).
- Test: `test/features/ai_assistant/run_sandbox_test.dart`,
  `test/features/dashboard/widgets/project_sandbox_panel_test.dart`.

- [ ] **Passo 1: test che falliscono**
  - `wrap` con una HOME temporanea che ha `.ssh/id_ed25519`, `.config/gh/hosts.yml`,
    `.git-credentials`, `.netrc`, `.config/git/credentials`, `.git-credential-cache/` e `.gcm/`:
    - la riga di comando copre ognuno: tmpfs le cartelle, `/dev/null` i file;
    - contiene `--unsetenv` per le cinque variabili;
    - contiene le variabili di git dei Global Constraints;
    - non rimette i socket dell'agente SSH.
  - Con una HOME senza quei file, la riga di comando non li nomina.
  - `SSH_AUTH_SOCK` che punta a un socket fuori da `/run/user/<uid>`: coperto da `/dev/null`.
  - Dal vivo, saltato se bwrap non parte. Dentro la sandbox vera:
    - `cat ~/.ssh/id_ed25519`, `cat ~/.config/gh/hosts.yml` e `cat ~/.git-credentials`
      danno vuoto o errore;
    - `printenv GH_TOKEN` è vuoto anche se fuori è impostato;
    - `git config --get-all credential.helper` non dà niente da usare;
    - `GIT_TERMINAL_PROMPT` vale `0`.
  - Il pannello con una sandbox finta non disponibile mostra la frase della regola lessicale;
    con una sandbox disponibile non la mostra.
- [ ] **Passo 2:** eseguili e verifica che falliscano.
- [ ] **Passo 3:** implementazione.
- [ ] **Passo 4:** PASS, gate verdi.
- [ ] **Passo 5:** commit `fix(agent): run has no gh or git credentials inside the sandbox; the panel says when only the lexical guard is left`.
