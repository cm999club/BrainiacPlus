---
paths:
  - "lib/features/ai_assistant/services/{run_sandbox,credential_file_guard}.dart"
  - "lib/core/services/{agent_sandbox_store,trusted_tools}.dart"
  - "lib/**/*sandbox*.dart"
  - "gateway/**/*landlock*"
  - "test/**/*sandbox*"
---

# Sandbox dei comandi (`run`)

I comandi `run` e `verify` dell'agente girano chiusi in **bubblewrap**
(`run_sandbox.dart`) e, dove il kernel lo permette, anche in **Landlock**
(`brainiac-gateway landlock-exec`). Gli altri processi dell'app non passano da
qui: per il git c'è SafeGit (`github.md`).

## Da non rompere

- **Mai un ripiego silenzioso.** Se una cartella non si prepara, un montaggio
  fallisce o la prova dà un errore inatteso, `run` è rifiutato (exit 126) col
  motivo.
- `run` va **senza** sandbox in due soli casi: bwrap manca, o la macchina
  rifiuta i namespace utente (`RunSandbox.namespaceRefusals`, e l'ENOSPC di
  bwrap con `/proc/sys/user/max_user_namespaces` a 0). Restano allora la guardia
  lessicale (`credential_file_guard.dart`, ferma solo il comando che *nomina*
  quei percorsi) e lo scrubber; il log lo dice una volta e un no si riprova dopo
  60 s.
- `setsid`, `bwrap`, `true`, `bash`, `chmod` e `id` partono dal percorso di root
  (`trustedTool`), mai per nome; le prove usano `PATH=/usr/bin:/bin`. Un `bwrap`
  che non risulta di root rifiuta `run`. Il comando dell'agente, dentro, tiene
  il PATH della persona.
- Ogni maschera sta sul percorso **vero**, non sul link.
- `~/.brainiac` dev'essere una cartella vera: un link o un file rifiuta ogni
  `run`; se manca si crea (0700).
- Una cartella segreta nuova in `~/.brainiac` va aggiunta a
  `RunSandbox.tokenFolderNames` e ai controlli di `segreti-in-uscita.md`.

## Cosa vede un `run`

### Nascosto

- **Token dell'app**: `gateway`, `social`, `github`, `git_hosts`, `env_vault`,
  `device_link`, `mcp_oauth`, `whatsapp`, `n8n`, `google`, `echo`, `expenses`:
  tmpfs vuoti, senza eccezioni (glob e `cd` a pezzi non li leggono).
- **Dati dell'app** (`~/.local/share/com.cm999club.brainiac_plus`, in sola
  lettura): `shared_preferences.json*` su `/dev/null` (server MCP e token dei
  telefoni); `background_tasks/` è un tmpfs vuoto. Le cartelle dei browser sono
  in `browser.md`.
- **Credenziali di `gh` e `git`**: `~/.ssh`, `~/.config/gh`,
  `~/.git-credentials`, `~/.netrc`, le cache di git, `GH_TOKEN`,
  `GITHUB_TOKEN`, `SSH_AUTH_SOCK`.
- **La chiave di Instagram di `instagram-mcp`** (`~/.config/instagram-mcp`):
  apre gli stessi profili di quella dell'app.
- **Portachiavi**: `~/.local/share/keyrings`, `$XDG_DATA_HOME/keyrings`,
  KWallet (`kwalletd`, `~/.kde*/share/apps/kwallet`), `~/.gnupg` o `GNUPGHOME`,
  `~/.password-store` o `PASSWORD_STORE_DIR`.
- **Agenti SSH** nominati da `IdentityAgent`, 1Password
  (`~/.1password/agent.sock`), Bitwarden.
- **Sessione**: `/run/user/<uid>` (bus, `systemd-run --user`, portali; restano
  Wayland, PipeWire e Pulse), un bus `unix:path=` altrove, i socket di Docker e
  LXD, tmux e screen, ogni socket unix in ascolto della persona sotto la home o
  `/tmp` (da `/proc/net/unix`), salvo quelli del progetto e di X11.
- **Processi**: namespace suo (`--unshare-pid`). Un server lasciato in
  background finisce col suo `run`.
- **Terminali e tastiere**: `/dev` suo con devpts nuovo; mai `/dev/input`, per
  scelta.

Si vedono, se ci sono: `/dev/dri`, `/dev/kfd`, `/dev/kvm`, `/dev/snd`,
`/dev/nvidia*`, `/dev/bus/usb`, `/dev/fuse`, `/dev/video*`, `/dev/hidraw*`.

### In sola lettura

- `~/.brainiac`: l'agente non riscrive `agent_sandbox.json`, `approvals.json`,
  `cloud_engines.json`; l'app li scrive con `writeGatewayTokenFile`.
- La cartella dell'app se sta nella home (anche il bundle di debug).
- I file d'avvio che esistono: `~/.bashrc`, `~/.profile`, `~/.bash_profile`,
  `~/.bash_login`, `~/.zshrc`, `~/.zprofile`, `~/.config/autostart`,
  `~/.config/systemd/user`, `~/.local/share/applications`.
- **Il controllo del git del progetto** (`RunSandbox.gitControlPaths`):
  `config`, `config.worktree`, `commondir`, `hooks/`, `info/`, il file `.git`
  di un worktree, le stesse voci dei sottomoduli (`modules/`) e, dei worktree
  collegati, `commondir`, `gitdir` e `config.worktree`. L'agente fa commit,
  rami e stage; non cambia configurazione né hook. Vale solo per il repository
  del `run`: gli altri progetti restano scrivibili.

### Con Landlock (dal 2026-12-09)

- Scritture solo nel progetto, in `/tmp`, fuori dalla home, nelle voci senza
  punto della home e nelle cache dei toolchain (`landlockHomeTools`).
- Socket astratti e segnali chiusi (ABI 6); socket per percorso esterni solo
  sotto `/run`, `/var/run`, X11, `/dev` e il progetto (ABI 9). Regole non
  applicate = rifiuto 126.

## Cosa fallisce dentro, ed è voluto

- `git remote add`/`set-url`, `push -u`, `branch --set-upstream-to`, `submodule
  add`, `git lfs install`, husky e pre-commit, `sparse-checkout`, modifiche a
  `info/exclude`.
- `sudo` e `pkexec` (no_new_privs).
- I programmi col loro sandbox: Chrome e Chromium (Puppeteer, Karma, Lighthouse,
  `flutter run -d chrome`) partono solo con `--no-sandbox`; flatpak e bwrap
  annidati non partono (`--unshare-user --disable-userns`). Il modello riceve
  `RunSandbox.ownSandboxHint`.

## Quando rifiuta `run`

- Il progetto, risolto, è una cartella coperta o ci sta dentro.
- Un bersaglio di credenziale finisce su `/`, sulla home o sopra, su `/tmp`
  stessa o, fuori dalla home, in una cartella di sistema (`/usr`, `/bin`,
  `/sbin`, `/lib*`, `/etc`, `/proc`, `/sys`, `/dev`, `/boot`, `/run`, `/var`,
  `/opt`, `/snap`, `/srv`): un deposito piantato come link, per esempio verso
  `/dev/shm` o `/var/tmp`, non resta mai scoperto. Le cartelle `ssh-*` degli
  agenti si saltano, e per loro contano solo `/` e la home.
- Il bus di sessione è su `unix:abstract=` o `tcp:`: con la rete condivisa non
  si copre.

Per i link: al posto di tmux, screen o `SSH_AUTH_SOCK` si saltano; quelli di
Docker, LXD e di un agente nominato si seguono fino a un socket. Un bersaglio in
sola lettura che è `/`, la home o sopra, nel sistema, o che contiene il progetto
si salta: il progetto resta scrivibile. La home e le cartelle sopra ogni
bersaglio sono montate su se stesse (EBUSY), così non si rinominano. I bersagli
visti restano in memoria per la sessione dell'app, mai su disco.

## Da sapere

- **Docker** si accende per progetto («Sandbox dei comandi»,
  `~/.brainiac/agent_sandbox.json`, `AgentSandboxStore`): con Docker l'agente
  legge ogni file, token compresi.
- Il pannello chiede `RunSandbox.ready(cwd:)` ogni volta che si apre: non
  disponibile · rifiuta col motivo · pronta.
- Il timeout chiude l'albero intero (`setsid` + SIGKILL al gruppo); `verify` ha
  il suo tempo massimo. I comandi della coda partono con `ionice -c2 -n7` e
  `nice -n 10`.

## Sistemi

- **Linux**: tutto quanto sopra.
- **macOS e Windows**: niente bubblewrap né Landlock. `run` va senza sandbox,
  con la sola guardia lessicale e lo scrubber: è molto più debole, e va detto
  quando si tocca quest'area.

## Limiti noti

La sandbox protegge i segreti **durante** un `run`. Non ferma la persistenza
attraverso la home scrivibile: `~/.gitconfig`, `~/.config/git/config`,
`~/.config/environment.d`, `~/.local/share/systemd/user`,
`~/.local/share/dbus-1/services`, `~/.xprofile`, il Cestino, le copie `*.bak-*`.

- **Scelta dell'utente (2026-11-24)**: le cartelle della home prima di
  `/usr/bin` nel PATH (`~/.local/bin`, `~/.local/share/swiftly/bin`) restano
  scrivibili. Un programma messo lì gira fuori dalla sandbox quando un programma
  avviato dall'app lo chiama per nome.
- **Aperto**: la porta di debug del Chrome di BrainiacPlus si raggiunge da `run`
  (rete condivisa, `/json/version`); `DevToolsActivePort` invece è coperto.
- X11 (`/tmp/.X11-unix`); un secondo bind della home montato altrove; i percorsi
  scelti a mano (`credential.helper store --file X`, `GIT_CONFIG_GLOBAL`,
  `~/.authinfo`).
- Link di credenziali: tolto prima di un riavvio dell'app, il bersaglio torna
  scoperto; messo dall'agente verso una cartella fuori elenco, la nasconde, o fa
  rifiutare `run` se contiene il progetto (si toglie il link e, se la sessione
  l'aveva visto, si riavvia l'app); verso il file di uno strumento, lo copre con
  `/dev/null`.
- Un file d'avvio che è un link si può ripuntare; uno che non esiste si può
  creare.
- Decine di migliaia di cartelle `ssh-*` superano ARG_MAX e `run` fallisce.
- Il git dell'app fuori dalla sandbox è protetto da SafeGit solo con bubblewrap:
  senza, un `run` scrive anche `~/.brainiac` e legge i token. Restano:
  - Git LFS gira come filtro col `git-lfs` di sistema e legge il `.lfsconfig`
    del progetto;
  - il git che `gh repo create --push` avvia da sé si cerca nel PATH;
  - una cartella nuova creata da git nella cartella comune (il primo `logs/`)
    resta nella copia e si perde;
  - `ShellService` (verifica di un progetto nuovo), `go build` e i comandi di
    «Avvia» lanciano git a modo loro.

**La parte B del gateway (token Meta in `~/.brainiac/social`) resta bloccata
finché DEV B+ non accetta questi limiti.**

## Prove

- I test `*sandbox*` in `test/features/ai_assistant/`; `gateway/` per Landlock.
