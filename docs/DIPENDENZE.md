# Le dipendenze di BrainiacPlus, sistema per sistema

Tutto ciò che va installato perché BrainiacPlus lavori, a cosa serve e chi lo
installa su Linux, macOS e Windows. Nell'app la stessa mappa è
**Connessioni → Dipendenze**: dice cosa c'è e cosa manca su questo computer,
con «Installa» accanto.

La tabella è scritta dal codice (`lib/core/platform/dependencies.dart` e
`system_install.dart`): non si modifica a mano.

## Programmi

In **grassetto** i consigliati, quelli del pulsante «Installa i consigliati».
«app» vuol dire che lo installa BrainiacPlus con un clic, dopo aver mostrato
il comando. «Archivio ufficiale» vuol dire scaricato dal sito di chi lo fa,
a versione fissata e con l'impronta SHA-256 controllata, nella cartella della
persona, senza password (`lib/core/platform/tool_downloads.dart`).

<!-- tabella: dart run tool/dependency_map.dart --write -->

### Le fondamenta

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| **Git** | Cronologia dei progetti, thread, GitHub e GitLab; su Windows porta anche Bash. | app, con apt: git | app, con Homebrew: git | app, con winget: Git.Git |
| GitHub CLI | Pubblicare su GitHub e aprire le pull request. | app, con apt: gh | app, con Homebrew: gh | app, con winget: GitHub.cli |
| **curl** | Scaricamenti dei progetti nuovi e delle verifiche. | app, con apt: curl | non serve | non serve |
| unzip | Aprire gli archivi, anche quelli di Flutter. | app, con apt: unzip | non serve | non serve |
| **Bubblewrap** | Il recinto dei comandi dell'agente. | app, con apt: bubblewrap | non serve | non serve |
| OpenSSL | Il certificato con cui il telefono riconosce questo computer. | app, con apt: openssl | non serve | non serve |
| age | La copia cifrata delle variabili d'ambiente. | app, con apt: age | app, con Homebrew: age | app, con winget: FiloSottile.age |

### Motori AI e servizi

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| Ollama | Il motore AI più semplice, con i suoi modelli. | app, col suo installer ufficiale | app, con Homebrew (cask): ollama-app | app, con winget: Ollama.Ollama |
| llama.cpp (llama-server) | Il motore AI per i file GGUF, come Qwen. | a mano: https://github.com/ggml-org/llama.cpp/blob/master/docs/install.md | app, con Homebrew: llama.cpp | app, con winget: ggml.llamacpp |
| MLX (mlx-lm) | Il motore AI dei Mac con Apple Silicon. | non serve | app, con Homebrew: mlx-lm | non serve |
| LM Studio | Un motore AI con la sua finestra. | a mano: https://lmstudio.ai/download | app, con Homebrew (cask): lm-studio | app, con winget: ElementLabs.LMStudio |
| Docker | I servizi in contenitore: ricerca web, n8n, WhatsApp, SEO e, su Linux, ComfyUI. | app, con apt: docker.io, docker-compose-v2 | app, con Homebrew (cask): docker-desktop | app, con winget: Docker.DockerDesktop |

### Strumenti dell'agente

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| **Node.js** | La maggior parte dei server MCP, il browser dell'agente, i siti web. | app, archivio ufficiale | app, con Homebrew: node | app, con winget: OpenJS.NodeJS.LTS |
| **uv** | I server MCP in Python, Google Workspace, i progetti Python. | app, archivio ufficiale | app, con Homebrew: uv | app, con winget: astral-sh.uv |
| Python | Crawl4AI, Lophius, Heretic, DS4 e gli script. | app, con apt: python3 | app, con Homebrew: python@3.13 | app, con winget: Python.Python.3.13 |
| Google Chrome | Il browser che l'agente guida. | a mano: https://www.google.com/chrome/ | app, con Homebrew (cask): google-chrome | app, con winget: Google.Chrome |
| lychee | Il controllo dei link nella pagina SEO. | app, dalla pagina SEO | app, con Homebrew: lychee | app, con winget: lycheeverse.lychee |
| Obscura | Leggere pagine web senza aprire una finestra (server MCP). | app, archivio ufficiale | app, con Homebrew: obscura | a mano: https://github.com/h4ckf0r0day/obscura/releases |

### Voce, video e 3D

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| **PipeWire e PulseAudio** | Ascoltare il microfono e far parlare BrainiacPlus. | app, con apt: pipewire-bin, pulseaudio-utils | non serve | non serve |
| Handy | La trascrizione più veloce della tua voce. | a mano: https://handy.computer | non serve | non serve |
| FFmpeg | Audio e video: tagli, conversioni, anteprime. | app, con apt: ffmpeg | app, con Homebrew: ffmpeg | app, con winget: Gyan.FFmpeg |
| Blender | Le scene 3D guidate dall'agente. | app, archivio ufficiale | app, con Homebrew (cask): blender | app, con winget: BlenderFoundation.Blender |

### Linguaggi e compilatori

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| Flutter | App per telefono e computer; porta anche Dart. | app, archivio ufficiale | app, con Homebrew (cask): flutter | a mano: https://docs.flutter.dev/get-started/install/windows |
| Go | Progetti in Go. | app, archivio ufficiale | app, con Homebrew: go | app, con winget: GoLang.Go |
| Rust | Progetti in Rust e alcuni server MCP; serve anche il compilatore C. | app, archivio ufficiale | app, con Homebrew: rust | app, con winget: Rustlang.Rustup |
| Blood | Progetti in Blood, un linguaggio ancora in canale alfa; serve anche Clang. | app, archivio ufficiale | app, archivio ufficiale | a mano: https://github.com/anomalyco/blood |
| Clang | Il compilatore con cui Blood costruisce i programmi. | app, con apt: clang, lld | a mano: https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/ | app, con winget: LLVM.LLVM |
| Java (JDK) | Progetti in Java e le app Android. | app, con apt: openjdk-21-jdk | app, con Homebrew (cask): temurin@21 | app, con winget: EclipseAdoptium.Temurin.21.JDK |
| Bun | Progetti web con Bun. | app, archivio ufficiale | app, con Homebrew: bun | app, con winget: Oven-sh.Bun |
| Compilatore C/C++ | Compilare C e C++, e ciò che Rust e Python costruiscono. | app, con apt: build-essential | a mano: https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/ | app, con winget: BrechtSanders.WinLibs.POSIX.UCRT |
| CMake | Progetti in C e C++, con Ninja. | app, con apt: cmake, ninja-build | app, con Homebrew: cmake, ninja | app, con winget: Kitware.CMake, Ninja-build.Ninja |
| Ninja | Compilare più in fretta, anche Flutter su Linux. | app, con apt: ninja-build | app, con Homebrew: ninja | app, con winget: Ninja-build.Ninja |
| NASM | Progetti in Assembly. | app, con apt: nasm | app, con Homebrew: nasm | app, con winget: NASM.NASM |

### Telefono

| Programma | A cosa serve | Linux | macOS | Windows |
|---|---|---|---|---|
| Android (adb) | Il telefono Android col cavo: schermo, file e app. | app, con apt: adb | app, con Homebrew (cask): android-platform-tools | app, con winget: Google.PlatformTools |

<!-- fine tabella -->

## Servizi

Girano su questo computer e rispondono solo a lui. Li installa il primo avvio
(passo «Servizi») o la loro pagina.

| Servizio | Linux | macOS | Windows |
|---|---|---|---|
| Voce (Whisper e Piper) | app | app | app |
| ComfyUI | app, contenitore Docker | app, Comfy Desktop | app, Comfy Desktop |
| DS4 | app, costruito qui | app, costruito qui | non c'è |
| SearXNG, n8n | app, contenitori Docker | app, contenitori Docker | app, contenitori Docker |
| WhatsApp (OpenWA) | app, contenitore Docker | app, contenitore Docker | app, contenitore Docker |
| SerpBear, SEOnaut, Umami, Plausible | app, contenitori Docker | app, contenitori Docker | app, contenitori Docker |
| Unlighthouse, Crawl4AI | app, con Node e Python | app, con Node e Python | app, con Node e Python |
| Lophius, Heretic | app, dalla scheda Motore | app, dalla scheda Motore dove compare | app, dalla scheda Motore dove compare |
| Rizzo Flow (decisioni, facoltativo) | a mano | non c'è | non c'è |

I server MCP si scaricano da soli al primo uso con `npx` (Node) o `uvx` (uv),
alla versione fissata nel catalogo: quale versione è in uso lo dice
**Connessioni → Strumenti esterni**.

## Ciò che il pacchetto porta con sé

Il `.deb` chiede da sé le librerie di sistema (GTK 3, WebKitGTK 4.1, libsoup
3, libsecret, libgcrypt, AppIndicator, PulseAudio, GBM, Epoxy) e consiglia
git, curl, bubblewrap e gli strumenti audio. Il `.tar.gz`, il pacchetto del
Mac e lo zip di Windows non installano niente: per questo c'è la pagina.

## Per sistema, cosa c'è da sapere

- **Linux senza apt** (Fedora, Arch): ciò che è «archivio ufficiale» si
  installa lo stesso; per il resto l'app dice il nome del pacchetto da
  mettere col gestore del sistema.
- **Linux su ARM**: Flutter e Blender non hanno un archivio ufficiale.
- **macOS**: serve [Homebrew](https://brew.sh). Il compilatore C è quello di
  Apple: `xcode-select --install`.
- **Windows**: serve winget («Programma di installazione app»). `curl` e
  `openssl` ci sono già, in Windows e in Git per Windows.

## Per compilare l'app

| Sistema | Serve |
|---|---|
| Linux | Flutter 3.50, Go 1.27, clang, cmake, ninja, `libgtk-3-dev`, `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`, `libsecret-1-dev`, `libgcrypt20-dev`, `libayatana-appindicator3-dev` |
| macOS | Flutter 3.50, Xcode, CocoaPods, Go 1.27 |
| Windows | Flutter 3.50, Visual Studio con «Sviluppo di applicazioni desktop con C++», Go 1.27 |
