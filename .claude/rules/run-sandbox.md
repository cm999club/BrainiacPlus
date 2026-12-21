---
paths:
  - "lib/features/ai_assistant/services/{run_sandbox,credential_file_guard}.dart"
  - "lib/core/services/{agent_sandbox_store,trusted_tools}.dart"
  - "lib/**/*sandbox*.dart"
  - "gateway/**/*landlock*"
  - "test/**/*sandbox*"
---

# Sandbox dei comandi (`run`)

- `run` gira in **bubblewrap** (`run_sandbox.dart`) con `--unshare-user
  --disable-userns` (niente namespace annidati: il kernel mainline non ha la
  restrizione AppArmor di Ubuntu) e, se il kernel ha Landlock e il bundle il
  gateway, dentro `brainiac-gateway landlock-exec` (dal 2026-12-09): scritture
  solo nel progetto, in `/tmp`, fuori dalla home, nelle voci senza punto della
  home e nelle cache dei toolchain (`landlockHomeTools`); socket astratti e
  segnali chiusi (ABI 6), socket per percorso esterni solo sotto `/run`,
  `/var/run`, X11, `/dev` e il progetto (ABI 9); regole non applicate =
  rifiuto 126.
- I comandi della coda in background partono dietro `ionice -c2 -n7` e `nice
  -n 10`.
- `setsid`, `bwrap`, `true`, `bash`, `chmod` e `id` partono dal loro percorso
  nelle cartelle di sistema di root (`trustedTool`), mai per nome, e le prove
  con `PATH=/usr/bin:/bin`; il comando dell'agente, dentro, tiene il PATH
  della persona; `bwrap` si cerca a ogni prova, e uno che c'è ma non risulta
  di root rifiuta `run`.
- Dentro c'è un namespace dei processi suo (`--unshare-pid`, `/proc` suo): i
  processi dell'app non si vedono, e un processo lasciato in background da un
  `run` (un server) finisce con quel `run`, al seguente non c'è più; `verify`
  ha il tempo massimo nel runner.
- Le cartelle dei token (`gateway`, `social`, `github`, `env_vault`,
  `device_link`) sono sempre tmpfs vuoti, senza eccezioni, quindi glob, `cd` a
  pezzi e apici non le leggono; il timeout chiude l'albero (`setsid` + SIGKILL
  al gruppo).
- Dentro sono nascosti anche `/run/user/<uid>` (bus di sessione, `systemd-run
  --user`, portali; restano solo Wayland, PipeWire e Pulse), i socket di
  Docker e LXD, e tmux/screen.
- Docker si accende per progetto («Sandbox dei comandi»,
  `~/.brainiac/agent_sandbox.json`, `AgentSandboxStore`): con Docker l'agente
  legge ogni file, token compresi.
- Niente credenziali di `gh` e `git` dentro (`~/.ssh`, `~/.config/gh`,
  `~/.git-credentials`, `~/.netrc`, le cache di git, i portachiavi
  `~/.local/share/keyrings` e `$XDG_DATA_HOME/keyrings`, KWallet `kwalletd` e
  `~/.kde*/share/apps/kwallet`, `GH_TOKEN`/`GITHUB_TOKEN`/`SSH_AUTH_SOCK`;
  coperti anche gli agenti SSH nominati da `IdentityAgent` nel `~/.ssh/config`
  della persona, 1Password `~/.1password/agent.sock` e Bitwarden, e il bus di
  sessione in un `unix:path=` fuori da `/run/user`; un bus `unix:abstract=`
  rifiuta `run`, con la rete condivisa non si copre).
- Un `/dev` suo (`--dev /dev`, devpts nuovo: i terminali della persona non si
  aprono da dentro) con solo `/dev/dri`, `/dev/kfd`, `/dev/kvm`, `/dev/snd` e
  `/dev/nvidia*` se ci sono.
- Ogni maschera sta sul percorso vero; un bersaglio di credenziale che è `/`,
  la home o sopra, `/tmp` stessa, o (fuori dalla home) sotto `/usr` `/bin`
  `/sbin` `/lib*` `/etc` `/proc` `/sys` `/dev` `/boot` `/run` `/var` `/opt`
  `/snap` `/srv` rifiuta `run` col motivo (un deposito piantato come link
  verso `/dev/shm` o `/var/tmp` non resta mai scoperto); per le cartelle
  `ssh-*` degli agenti valgono solo `/` e la home, e si saltano.
- Un link al posto di tmux, screen o di `SSH_AUTH_SOCK` si salta; un link di
  Docker o LXD (li mette root) e uno di un agente nominato si seguono fino a
  un socket.
- Se il progetto (risolto) è una cartella coperta o ci sta dentro, `run` è
  rifiutato (exit 126) col motivo, mai scoperto.
- I bersagli visti (anche i socket nella home) restano in memoria per la
  sessione dell'app (mai su disco).
- In sola lettura dentro: la cartella dell'app se sta nella home (quella
  dell'eseguibile, con `libexec/brainiac-gateway`) e i file e le cartelle
  d'avvio (`~/.bashrc`, `~/.profile`, `~/.bash_profile`, `~/.bash_login`,
  `~/.zshrc`, `~/.zprofile`, `~/.config/autostart`, `~/.config/systemd/user`,
  `~/.local/share/applications`), se esistono, sul percorso vero, e la
  cartella dei dati dell'app (`~/.local/share/com.cm999club.brainiac_plus`,
  dove `shared_preferences.json*` sono coperti da `/dev/null`: server MCP e
  token dei telefoni non si leggono; la coda dei compiti sta in
  `background_tasks/`, un tmpfs vuoto dentro, perché l'app la salva con
  temporaneo + rinomina; la cartella si crea subito).
- Anche il repository **del progetto del `run`** (il più vicino salendo dalla
  cartella; gli altri progetti della home restano scrivibili, ed è SafeGit con
  la sua copia a proteggere il git dell'app): `config`, `config.worktree`,
  `commondir`, `hooks/` e `info/` della cartella git e di quella comune, e il
  file `.git` di un worktree, le stesse voci delle cartelle git dei
  sottomoduli (`modules/`) e `commondir`/`gitdir`/`config.worktree` dei
  worktree collegati, sul percorso vero (`RunSandbox.gitControlPaths`; uno in
  una cartella protetta si salta): l'agente fa commit, rami e stage, non
  cambia configurazione né hook, e `.git` non si rinomina.
- Per questo dentro `run` falliscono `git remote add`/`set-url`, `push -u`,
  `branch --set-upstream-to`, `submodule add`, `git lfs install`,
  l'installazione di husky e pre-commit, `sparse-checkout` e le modifiche a
  `info/exclude`.
- Sono tmpfs anche `~/.gnupg` (o `GNUPGHOME`) e `~/.password-store` (o
  `PASSWORD_STORE_DIR`); ogni socket unix in ascolto della persona sotto la
  home o `/tmp` (da `/proc/net/unix`: ControlMaster di ssh, agenti) è coperto,
  salvo quelli del progetto e di X11; un bus di sessione su `tcp:` rifiuta
  `run`.
- Dentro si vedono `/dev/bus/usb`, `/dev/fuse`, `/dev/video*` e `/dev/hidraw*`
  se ci sono; mai `/dev/input`: per scelta le run dell'agente non leggono
  tastiere, mouse né gamepad.
- Un bersaglio in sola lettura che è `/`, la home o sopra, nel sistema, o il
  progetto o una cartella che lo contiene si salta (il progetto resta
  scrivibile; il bundle di debug da cui gira l'app è in sola lettura dentro
  `run`).
- La home e le cartelle sopra ogni bersaglio e ogni bind in sola lettura sono
  montate su se stesse (EBUSY).
- `~/.brainiac` è in sola lettura dentro (l'agente non riscrive
  `agent_sandbox.json`, `approvals.json`, `cloud_engines.json`; l'app scrive
  con `writeGatewayTokenFile`).
- `sudo` e `pkexec` dentro non funzionano (no_new_privs), e nemmeno i
  programmi col loro sandbox: Chrome e Chromium (Puppeteer, Karma, Lighthouse,
  `flutter run -d chrome`) partono solo con `--no-sandbox`, flatpak e bwrap
  annidati non partono; quando un `run` fallisce così il modello riceve
  `RunSandbox.ownSandboxHint`.
- `~/.brainiac` deve essere una cartella vera: se è un link, spezzato o no, o
  un file, ogni `run` è rifiutato (exit 126); se manca si crea (0700).
- Così anche se le cartelle non si preparano o un montaggio fallisce, mai un
  ripiego.
- Solo se bwrap **manca** o dice che la macchina **rifiuta i namespace
  utente** (`RunSandbox.namespaceRefusals`, e l'ENOSPC di bwrap quando
  `/proc/sys/user/max_user_namespaces` è 0; un no si riprova dopo 60 s) `run`
  va senza, con la guardia lessicale (`credential_file_guard.dart`: rifiuta
  solo il comando che *nomina* quei percorsi) e lo scrubber (oscura solo il
  token intero) come riserva, e il log lo dice una volta; ogni altro errore
  della prova (tempo scaduto, ENOSPC, EAGAIN, un'altra uscita) rifiuta `run`
  (exit 126) e si riprova alla chiamata seguente.
- Il pannello «Sandbox dei comandi» chiede `RunSandbox.ready(cwd:)` per il suo
  progetto ogni volta che si apre (non disponibile · rifiuta col motivo ·
  pronta; non scrive la memoria).
- Copre `run` e `verify`, non gli altri processi dell'app.
- Limiti noti: X11 (`/tmp/.X11-unix`), un secondo bind della home montato
  altrove, i percorsi di credenziali scelti a mano (`credential.helper store
  --file X`, `GIT_CONFIG_GLOBAL`, `~/.authinfo`), il link di una credenziale
  tolto prima di un riavvio dell'app (il bersaglio torna scoperto), un link di
  credenziale verso una cartella fuori elenco messo dall'agente (la nasconde,
  o fa rifiutare `run` se contiene il progetto: si toglie il link, e si
  riavvia l'app se la sessione l'aveva già visto), un link di un file di
  credenziali verso un file di uno strumento (lo copre con `/dev/null`),
  decine di migliaia di cartelle `ssh-*` (superano ARG_MAX: `run` fallisce),
  un file o una cartella d'avvio che è un link (si può ripuntare) o che non
  esiste ancora (si può creare), e, per scelta dell'utente (2026-11-24), le
  cartelle della home prima di `/usr/bin` nel PATH (`~/.local/bin`,
  `~/.local/share/swiftly/bin`) che restano scrivibili: un programma messo lì
  gira fuori dalla sandbox quando un programma avviato dall'app lo chiama per
  nome.
- Il git lanciato dall'app fuori dalla sandbox (scheda GIT, cronologia, schede
  dei progetti, pubblicazione, pannelli del `.env`, creazione) passa da
  SafeGit e legge una copia privata della configurazione: la corsa fra la
  lettura e il comando è chiusa quando bubblewrap c'è (senza, un `run` scrive
  anche `~/.brainiac` e legge i token direttamente).
- Restano: Git LFS nella sua forma standard gira come filtro col `git-lfs` di
  sistema e legge il `.lfsconfig` del progetto (che git-lfs stesso limita); il
  git che `gh repo create --push` avvia da sé si cerca nel PATH (con
  l'ambiente di SafeGit); una cartella nuova che git crea nella cartella
  comune durante una chiamata dell'app (il primo `logs/`) resta nella copia e
  si perde; gli strumenti che l'app avvia per i progetti fuori da SafeGit (la
  verifica di un progetto nuovo via `ShellService`, `go build` che timbra la
  versione con `git status`, i comandi di «Avvia») avviano git a modo loro;
  gli hook non girano mai dall'app.
- **La parte B (token Meta in `~/.brainiac/social`) resta bloccata finché DEV
  B+ non accetta questi limiti.** Aperto: la porta di debug del Chrome di
  BrainiacPlus si raggiunge da `run` (rete condivisa: chi trova la porta legge
  il WebSocket da `/json/version`; `DevToolsActivePort` invece è coperto).
- La sandbox protegge i segreti durante un `run`; non ferma la persistenza
  attraverso la home scrivibile (`~/.gitconfig`, `~/.config/git/config`,
  `~/.config/environment.d`, `~/.local/share/systemd/user`,
  `~/.local/share/dbus-1/services`, `~/.xprofile`, il Cestino e le copie
  `*.bak-*`).
