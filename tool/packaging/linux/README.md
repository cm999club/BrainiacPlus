# Pacchetti Linux

Due file per chi non ha il sorgente, fatti da `package.sh` sul bundle di
`flutter build linux --release`:

| File | Per chi | Come si installa |
|---|---|---|
| `brainiac-plus_<ver>-<build>_amd64.deb` | Ubuntu 22.04+, Debian 12+, Mint, Pop!_OS, Zorin | doppio clic, oppure `sudo apt install ./brainiac-plus_…deb` (apt porta le librerie) |
| `brainiac-plus-<ver>-linux-x64.tar.gz` | tutte le altre (Fedora, Arch, openSUSE…) | `tar xzf …` e `./install.sh`: installa in `~/.local/opt/brainiac_plus` senza root; se mancano librerie propone il comando di dnf, pacman, zypper o apt |

Il `.deb` mette l'app in `/opt/brainiac-plus`, il comando `brainiac-plus` in
`/usr/bin` (con `GDK_BACKEND=x11`, come il launcher che l'app scrive da sé) e
la voce del menu. Al primo avvio l'app riscrive comunque
`~/.local/share/applications/com.cm999club.brainiac_plus.desktop` puntato al
suo eseguibile: stesso id, nessun doppione nel menu.

## Costruire

`build-in-docker.sh` fa tutto in un Ubuntu 22.04 (glibc 2.35: il binario
chiede glibc ≥ 2.34). Una build fatta su una distro più nuova gira solo da
quella versione in su: per un pacchetto da dare agli altri, usa il container.

## Canale beta

Il workflow `beta-release` (solo su `cm999club/BrainiacPlus`) costruisce questi
pacchetti a ogni merge sul main e li pubblica come pre-release
`vX.Y.Z-beta.N`, coi nomi fissi che l'app cerca (`brainiac-plus_amd64.deb`,
`brainiac-plus-linux-x64.tar.gz`, `SHA256SUMS`). La versione arriva da
`BRAINIAC_BUILD_NAME`; nel `.deb` il trattino diventa una tilde, così apt mette
la beta fra la stabile di prima e quella dopo.

## Provato (2026-12-18, in container, schermo finto Xvfb)

- `.deb`: si installa con le dipendenze e parte su Ubuntu 24.04 e Debian 12;
  wizard fino alla plancia su Ubuntu 24.04.
- `.tar.gz`: `install.sh` trova le librerie mancanti, le installa e l'app parte
  su Fedora 42 e Arch.
- Non provato: un desktop vero (GNOME/KDE con GPU), Wayland, openSUSE.

## Niente AppImage né Flatpak, per ora

L'app usa WebKitGTK 4.1, che avvia i suoi processi da percorsi scritti nella
libreria: dentro un AppImage va rattoppata (come fa Tauri), e uno con le
librerie di sistema non è più «un file solo». Flatpak chiude la sandbox dei
comandi (bubblewrap annidato non parte), il gateway e la lettura di `~/ai`.
