import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';

import '../../../core/browser/chrome_profiles.dart' show ChromeFlavor;
import '../../../core/services/process_runner.dart';
import '../../../core/services/trusted_tools.dart';
import 'background_task_store.dart' show kBackgroundTasksFolder;

/// Lo stato della sandbox di `run` in un progetto, come lo dice
/// [RunSandbox.ready].
sealed class SandboxState {
  const SandboxState();
}

/// bubblewrap manca su questa macchina, o la macchina rifiuta i namespace
/// utente: l'unico caso del ripiego sulla guardia testuale.
class SandboxUnavailable extends SandboxState {
  const SandboxUnavailable();
}

/// La sandbox non si può usare per questo comando o progetto: ogni `run` è
/// rifiutato, e [reason] dice perché.
class SandboxRefusing extends SandboxState {
  final String reason;
  const SandboxRefusing(this.reason);
}

/// In questo progetto la riga di comando intera di `run` parte.
/// [landlockAbi] è l'ABI di Landlock che `run` usa come secondo muro (0:
/// nessuno, il kernel non lo offre o manca il gateway).
class SandboxReady extends SandboxState {
  final int landlockAbi;
  const SandboxReady({this.landlockAbi = 0});
}

/// La sandbox non può dare le sue garanzie a questo comando: non parte, e
/// non c'è ripiego.
class RunSandboxRefusal implements Exception {
  final String message;
  const RunSandboxRefusal(this.message);

  @override
  String toString() => message;
}

/// bubblewrap attorno ai comandi `run` e `verify` dell'agente (parte B, Task
/// B1c; credenziali di gh e git, Task S2).
///
/// La guardia testuale di `run` (`credential_file_guard.dart`) rifiuta solo
/// il comando che *nomina* le cartelle dei token: un glob, un `cd` a pezzi o
/// gli apici la aggirano. Qui la barriera è del sistema; il resto della
/// macchina resta com'è (progetto, rete, strumenti, ambiente). Un comando
/// può scrivere ovunque nella home tranne dove dice questa classe: fra un
/// comando e l'altro può mettere link, rinominare cartelle, fare della
/// cartella del progetto un link. L'app, fuori dalla sandbox, costruisce
/// ogni sandbox dallo stato del disco di quel momento, con queste regole.
///
/// - **Solo programmi fidati**: l'app avvia `setsid`, `bwrap`, `true`,
///   `bash`, `chmod` e `id` dal loro percorso nelle cartelle di sistema che
///   solo root scrive ([trustedTool]), mai per nome; le prove di bubblewrap
///   e gli strumenti dell'app girano con `PATH=/usr/bin:/bin` ([probePath]).
///   Il comando dell'agente, dentro, tiene il PATH della persona. `bwrap` si
///   cerca a ogni prova; uno che c'è in quelle cartelle ma non risulta di
///   root (o il controllo adesso non parte) rifiuta il comando.
/// - **Processi a parte**: `--unshare-pid` e un `/proc` suo; dentro non si
///   vedono i processi dell'app né il loro `/proc/<pid>/root`. Un processo
///   lasciato in background da un `run` (un server, un watcher) finisce con
///   quel `run`: al `run` seguente non c'è più, va riavviato lì.
/// - **`~/.brainiac`** deve essere una cartella vera: se è un link (valido o
///   spezzato) o un file, ogni comando è rifiutato (exit 126) finché la
///   persona non la rimette come cartella vera; se manca si crea (0700).
///   Dentro è in sola lettura: non si riscrive e non si scambia.
/// - **Cartelle dei token**: `gateway`, `social`, `env_vault`, `device_link`,
///   `whatsapp`, `n8n`, `google` ed `echo`
///   di `~/.brainiac` sono sempre tmpfs vuoti, sul percorso vero (una che è
///   un link, sul suo bersaglio), senza eccezioni. Se mancano si creano
///   (0700); una che non porta a una cartella rifiuta il comando.
/// - **Credenziali di gh e git** (scelta dell'utente, 2026-11-24: l'agente
///   pubblica solo dallo strumento `github` o dalla card, che girano fuori):
///   sono tmpfs `~/.ssh`, `~/.config/gh` (e la cartella di `GH_CONFIG_DIR`,
///   se l'app ce l'ha), `~/.git-credential-cache`, `~/.gcm`, la cache di git
///   e ogni cartella `ssh-*` degli agenti SSH sotto `/tmp` e `$TMPDIR`; sono
///   coperti da `/dev/null` `~/.git-credentials`, `~/.config/git/credentials`
///   e `~/.netrc` (anche nei posti `XDG_*`); sono tmpfs anche i portachiavi
///   (`~/.local/share/keyrings`, `$XDG_DATA_HOME/keyrings`, `kwalletd`,
///   `~/.kde*/share/apps/kwallet`). Solo ciò che esiste, sul percorso vero:
///   un link sul suo bersaglio, uno che porta a niente si salta. Un
///   bersaglio che è `/`, la home o una cartella sopra la home, o `/tmp`
///   stessa, o che sta (fuori dalla home) sotto `/usr`, `/bin`, `/sbin`,
///   `/lib`, `/lib32`, `/lib64`, `/libx32`, `/etc`, `/proc`, `/sys`, `/dev`,
///   `/boot`, `/run`, `/var`, `/opt`, `/snap` o `/srv` non si copre: il
///   comando è rifiutato col motivo (un deposito piantato come link verso
///   `/dev/shm` o `/var/tmp` resterebbe leggibile). Per le cartelle `ssh-*`
///   valgono solo `/` e la home, e si saltano col log.
/// - **Il progetto non si scopre mai**: se la cartella del progetto
///   (risolta) è una cartella coperta, dei token o delle credenziali, o ci
///   sta dentro, il comando è rifiutato (exit 126) con un motivo che nomina
///   la cartella, o il link che ci porta.
/// - **Memoria della sessione**: i bersagli risolti da ogni comando (token,
///   credenziali, cartelle `ssh-*`, e i socket coperti che stanno nella home)
///   restano in memoria (mai su disco) finché l'app è aperta; ogni comando
///   copre quelli di adesso più quelli ricordati che esistono ancora come
///   percorso vero, con le stesse regole: uno ricordato che contiene il
///   progetto rifiuta il comando come uno di adesso. [ready] la legge e non
///   la scrive.
/// - **Sola lettura**: la cartella dell'app (quella del suo eseguibile, con
///   `lib/libapp.so` e `libexec/brainiac-gateway`), se sta nella home, e i
///   file e le cartelle d'avvio `~/.bashrc`, `~/.profile`, `~/.bash_profile`,
///   `~/.bash_login`, `~/.zshrc`, `~/.zprofile`, `~/.config/autostart`,
///   `~/.config/systemd/user` (anche nei posti `XDG_CONFIG_HOME`) e
///   `~/.local/share/applications` sono montati in sola lettura sul percorso
///   vero (uno che è un link, sul suo bersaglio), se esistono; così la
///   cartella dei dati dell'app ([appDataDir]), dove `shared_preferences.json*`
///   (server MCP, token dei telefoni) sono coperti da `/dev/null` e la coda
///   dei compiti, `background_tasks/` ([backgroundTasksFolder]), è un tmpfs
///   vuoto (una maschera sul file si perdeva al primo salvataggio, che è un
///   temporaneo rinominato sopra). Anche il repository del progetto (il più
///   vicino salendo dalla cartella, come git): `config`, `config.worktree`,
///   `commondir`, `hooks/` e `info/` (con `attributes`) della sua cartella
///   git e della cartella comune, e il file `.git` di un worktree
///   ([gitControlPaths]); quello che sta in una cartella protetta (token,
///   credenziali, `~/.brainiac`) si salta. L'agente fa commit, rami e stage
///   (oggetti, ref e indice restano scrivibili), non cambia la
///   configurazione né gli hook, e la cartella `.git` non si rinomina. Solo
///   il repository del `run`: quelli degli altri progetti restano scrivibili,
///   e il git dell'app li legge da una copia (SafeGit). Un bersaglio in sola lettura che è `/`, la home o sopra,
///   nel sistema, o il progetto o una cartella che lo contiene si salta, e il
///   log lo dice una volta. Un'app che gira da una cartella di build nella
///   home (il bundle di debug) ha quella cartella in sola lettura dentro.
/// - **Niente rinomine**: la home e ogni cartella sopra un bersaglio coperto
///   o in sola lettura (sotto la home fino alla home esclusa; fuori dalla
///   home fino al secondo livello) sono montate su se stesse, qualunque sia
///   il progetto, subito dopo la radice; poi vengono il bind di
///   `~/.brainiac`, quelli in sola lettura e infine le maschere: dentro non
///   si rinominano (EBUSY).
/// - **Le altre uscite**: `/run/user/<uid>` è un tmpfs (niente bus di
///   sessione, gestore systemd dell'utente, portali, portachiavi, agente SSH;
///   si rimettono solo Wayland, PipeWire e PulseAudio). I socket di Docker
///   (salvo l'interruttore del progetto, `AgentSandboxStore`) e di LXD, e
///   quello di `SSH_AUTH_SOCK` fuori da `/run/user/<uid>`, gli agenti SSH
///   nominati da `IdentityAgent` nel `~/.ssh/config` della persona, quelli di
///   1Password e Bitwarden, e il bus di sessione di un `unix:path=` fuori da
///   `/run/user/<uid>`, sono coperti da `/dev/null`; un bus `unix:abstract=`
///   rifiuta il comando (la rete è condivisa), come uno su `tcp:`. Ogni
///   socket unix in ascolto sotto la home o `/tmp` (`/proc/net/unix`) è
///   coperto, salvo quelli del progetto e di X11. Sono tmpfs `~/.gnupg` e
///   `~/.password-store`. Le cartelle di tmux e screen sono tmpfs. Il `/dev` è suo (`--dev /dev`, un devpts nuovo: i terminali
///   della persona non si aprono da dentro), con solo [hostDevices]. Anche questi sul
///   percorso vero. Un percorso di Docker o LXD che è un link (li mette
///   root) si segue, e si copre il bersaglio se è un socket; un link al
///   posto di tmux, screen o di `SSH_AUTH_SOCK` si salta. Ogni salto il log
///   lo dice una volta. Sono tolte `GH_TOKEN`, `GITHUB_TOKEN`, le due
///   varianti Enterprise, `GITLAB_TOKEN`, `GITLAB_ACCESS_TOKEN`, `GITEA_TOKEN`, `GH_CONFIG_DIR`, `GIT_ASKPASS`, `SSH_ASKPASS`,
///   `SSH_AUTH_SOCK` e `DBUS_SESSION_BUS_ADDRESS`; git non chiede niente
///   (`GIT_TERMINAL_PROMPT=0`, `SSH_ASKPASS_REQUIRE=never`,
///   `credential.helper` e `core.askPass` vuoti). `sudo` e l'elevazione dei
///   privilegi dentro non funzionano (no_new_privs), né i programmi col loro
///   sandbox (Chrome e Chromium senza `--no-sandbox`, flatpak, bwrap
///   annidati): un comando che fallisce così riceve [ownSandboxHint].
/// - **Chiusa a chiave**: `run` ripiega sulla guardia testuale e lo scrubber
///   solo se bubblewrap manca (le cartelle di sistema non lo hanno) o se
///   dice che la macchina rifiuta i namespace utente ([namespaceRefusals], e
///   [namespaceEnospc] con `max_user_namespaces` a 0);
///   quel no si riprova dopo [unavailableRetry], un sì vale per la sessione.
///   Ogni altro errore della prova (tempo scaduto, ENOSPC, EAGAIN, un'altra
///   uscita) rifiuta il comando (exit 126, col motivo) e la prova si ripete
///   alla chiamata seguente; così anche un comando che la sandbox non può
///   coprire: rifiuto o l'errore di bubblewrap, mai un ripiego.
///
/// Limiti noti: X11 (`/tmp/.X11-unix`) e un secondo bind della home montato
/// altrove; un token nell'URL del remoto di `.git/config`; le credenziali di
/// altri strumenti (`~/.npmrc`, `~/.pypirc`, `~/.cargo/credentials.toml`,
/// `~/.docker/config.json`, `~/.aws`, ...) e i percorsi scelti a mano
/// (`credential.helper store --file X`, `GIT_CONFIG_GLOBAL`, `~/.authinfo`);
/// con Docker acceso l'agente legge ogni file attraverso Docker, e senza
/// bubblewrap non c'è niente di tutto questo. La memoria vale una sessione:
/// un comando che toglie il link di una credenziale ne ritrova il bersaglio
/// scoperto dopo un riavvio dell'app. Un comando che collega una credenziale
/// a una cartella fuori elenco la nasconde ai comandi seguenti, o li fa
/// rifiutare se contiene il progetto: si vede (un rifiuto o un comando che
/// fallisce) e si risolve togliendo il link, più un riavvio dell'app se la
/// sessione l'aveva già visto; un link di un file di credenziali verso un
/// file di uno strumento (`~/.cargo/bin/...`) lo copre con `/dev/null`.
/// Decine di migliaia di cartelle `ssh-*` possono superare ARG_MAX: il
/// comando allora fallisce. Le cartelle della home che vengono prima di
/// `/usr/bin` nel PATH (`~/.local/bin`, `~/.local/share/swiftly/bin`)
/// restano scrivibili (scelta dell'utente, 2026-11-24): un programma messo
/// lì gira fuori dalla sandbox quando un programma avviato dall'app lo
/// chiama per nome. Un file o una cartella d'avvio che è un link si può
/// ripuntare; uno che non esiste ancora si può creare. Il git che l'app
/// lancia fuori dalla sandbox passa tutto da SafeGit
/// (`lib/core/services/git/safe_git.dart`), che non esegue niente della
/// configurazione del repository; i suoi limiti sono nella sua classe.
/// Un `info/` o un `hooks/` che manca si può creare (ma git lanciato
/// dall'app non usa mai gli hook, e gli attributi scelgono solo driver che
/// SafeGit neutralizza). Le cartelle dei Chrome (`~/.config/google-chrome`,
/// `~/.config/chromium`, `~/.brainiac/browser`) sono tmpfs, quindi
/// `DevToolsActivePort` non si legge; la porta di debug del Chrome di
/// BrainiacPlus resta raggiungibile da `run` (rete condivisa, e
/// `/json/version` dice il WebSocket a chi trova la porta). La sandbox
/// protegge i segreti durante un `run`; non ferma la persistenza attraverso
/// la home scrivibile (`~/.gitconfig`, `~/.config/git/config`,
/// `~/.config/environment.d`, `~/.local/share/systemd/user`,
/// `~/.local/share/dbus-1/services`, `~/.xprofile`, il Cestino e le copie
/// `*.bak-*`) — salvo col secondo muro qui sotto.
///
/// **Secondo muro, Landlock** (dal 2026-12-09, kernel 7.4 di Nebula): se il
/// bundle ha il gateway e il kernel offre Landlock ([landlockAbi]), il
/// comando parte da `brainiac-gateway landlock-exec` dentro bubblewrap. Si
/// scrive solo dove dice [landlockWrites] (niente cartelle col punto della
/// home salvo [landlockHomeTools]: la persistenza qui sopra si ferma); con
/// l'ABI 6 socket astratti (X11, D-Bus) e segnali restano nel comando; con
/// l'ABI 9 i socket per percorso creati fuori si raggiungono solo sotto
/// [landlockUnixDirs]. Le regole che non si applicano rifiutano il comando
/// (126), mai un ripiego. La rete (porta di debug di Chrome) resta aperta.
/// Il namespace utente è suo e non ne crea altri (`--disable-userns`).
class RunSandbox {
  final String home;

  /// bubblewrap dato da chi costruisce (i test); null: quello che
  /// [trustedTool] trova nelle cartelle di sistema, cercato a ogni prova.
  final String? _bwrapGiven;
  final String? Function() _resolveBwrap;

  /// Dove si guarda se un bwrap c'è anche quando non risulta di root
  /// (di norma [kTrustedBinDirs]).
  final List<String> _bwrapDirs;

  /// I socket unix in ascolto (di norma da `/proc/net/unix`); i test ne
  /// danno una lista loro.
  final List<String> Function() _listeningSockets;

  /// I percorsi dei socket unix in ascolto di [procNetUnix] (il testo di
  /// `/proc/net/unix`): flag `00010000` (`__SO_ACCEPTCON`), con un percorso
  /// (non astratti).
  static List<String> listeningSocketsIn(String procNetUnix) {
    final out = <String>[];
    for (final line in procNetUnix.split('\n').skip(1)) {
      final cols = line.trim().split(RegExp(r'\s+'));
      if (cols.length < 8) continue;
      if (cols[3] != '00010000') continue;
      final path = cols.sublist(7).join(' ');
      if (path.startsWith('/')) out.add(path);
    }
    return out;
  }

  static List<String> _procListening() {
    try {
      return listeningSocketsIn(File('/proc/net/unix').readAsStringSync());
    } catch (_) {
      return const [];
    }
  }

  /// bubblewrap, dal suo percorso; vuoto se non se ne trova uno fidato.
  String get bwrap => _bwrapGiven ?? _resolveBwrap() ?? '';

  /// Il gateway che applica Landlock (`brainiac-gateway landlock-exec`):
  /// dato da chi costruisce, o quello del bundle in [appInstallDir].
  final String? _landlockGateway;
  String get landlockGateway =>
      _landlockGateway ??
      (appInstallDir.isEmpty ? '' : '$appInstallDir/libexec/brainiac-gateway');

  Future<int>? _landlockProbe;

  /// L'ABI di Landlock che `run` usa (0: nessuna), letta una volta per
  /// sessione da `brainiac-gateway landlock-abi`. Senza gateway nel bundle
  /// (una build senza Go) o con un kernel senza Landlock vale 0, e `run`
  /// resta com'era: solo bubblewrap.
  Future<int> landlockAbi() => _landlockProbe ??= _probeLandlock();

  Future<int> _probeLandlock() async {
    final gw = landlockGateway;
    if (gw.isEmpty ||
        FileSystemEntity.typeSync(gw) != FileSystemEntityType.file) {
      return 0;
    }
    try {
      final result = await Process.run(
        gw,
        const ['landlock-abi'],
        environment: _toolEnvironment,
        includeParentEnvironment: false,
      ).timeout(probeTimeout);
      if (result.exitCode != 0) return 0;
      final abi = int.tryParse('${result.stdout}'.trim()) ?? 0;
      if (abi > 0) {
        _log('Landlock ABI $abi: secondo muro attivo per i comandi `run`.');
      }
      return abi;
    } catch (_) {
      return 0;
    }
  }

  /// Le cartelle della home dove un comando dentro Landlock scrive anche se
  /// il loro nome comincia col punto: cache e cartelle dei toolchain, e le
  /// cartelle del PATH nella home (scelta dell'utente, 2026-11-24).
  /// Tutto il resto delle cartelle col punto (`~/.config`, `~/.local/share`,
  /// `~/.gitconfig`, `~/.xprofile`...) si legge e non si scrive: è lì la
  /// persistenza che bubblewrap da solo non fermava.
  static const landlockHomeTools = [
    '.cache',
    '.pub-cache',
    '.dart-tool',
    '.dartServer',
    '.flutter-devtools',
    '.cargo',
    '.rustup',
    '.blood',
    '.npm',
    '.yarn',
    '.pnpm-store',
    '.bun',
    '.deno',
    '.nvm',
    '.gradle',
    '.m2',
    '.android',
    '.conda',
    '.swiftpm',
    '.local/bin',
    '.local/lib',
    '.local/share/swiftly/bin',
    '.local/share/pnpm',
    '.local/share/virtualenvs',
    '.config/flutter',
    '.config/dart',
    '.config/go',
    '.config/configstore',
    '.config/yarn',
    '.config/pnpm',
  ];

  /// Dove un comando dentro Landlock scrive: il progetto, i file temporanei,
  /// `/dev` (il suo), tutto ciò che sta fuori dalla home (lo protegge già
  /// chi ne è padrone), le voci della home senza il punto davanti (cartelle
  /// di lavoro e progetti) e [landlockHomeTools]. Si scrive nelle voci che
  /// ci sono adesso: un file o una cartella nuova direttamente nella home no.
  /// [list] elenca i nomi di una cartella (i test ne danno uno loro).
  static List<String> landlockWrites({
    required String home,
    required String cwd,
    String tmpDir = '',
    String xdgCacheHome = '',
    List<String> Function(String dir)? list,
  }) {
    final names = list ?? _names;
    final out = <String>{cwd, '/tmp', '/var/tmp', '/dev', '/dev/shm'};
    if (tmpDir.startsWith('/')) out.add(tmpDir);
    if (!home.startsWith('/') || home == '/') {
      return [...out, '/'];
    }
    // Ogni voce lungo la strada verso la home, tranne la strada stessa.
    var parent = '/';
    for (final part in home.split('/').where((p) => p.isNotEmpty)) {
      for (final name in names(parent)) {
        if (name != part) out.add(parent == '/' ? '/$name' : '$parent/$name');
      }
      parent = parent == '/' ? '/$part' : '$parent/$part';
    }
    for (final name in names(home)) {
      if (!name.startsWith('.')) out.add('$home/$name');
    }
    for (final tool in landlockHomeTools) {
      out.add('$home/$tool');
    }
    if (xdgCacheHome.startsWith('/')) out.add(xdgCacheHome);
    return out.toList();
  }

  static List<String> _names(String dir) {
    try {
      return [
        for (final e in Directory(dir).listSync(followLinks: false))
          e.path.substring(dir == '/' ? 1 : dir.length + 1),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// I socket UNIX per percorso creati fuori dal comando che restano
  /// raggiungibili con l'ABI 9: quelli del sistema (`/run`, `/var/run`: DNS
  /// di systemd-resolved, nscd, database, Docker se acceso), X11, Wayland e
  /// l'audio (sotto `/run/user`), `/dev/log`, e quelli del progetto. Gli
  /// altri (agenti SSH, ControlMaster, gpg, ogni socket nella home o in
  /// `/tmp` aperto dopo la scansione di `/proc/net/unix`) no.
  static List<String> landlockUnixDirs({required String cwd}) => [
    cwd,
    '/run',
    '/var/run',
    '/tmp/.X11-unix',
    '/dev',
  ];

  /// Davanti al comando di un compito della coda in background: CPU con
  /// `nice 10` e disco nella classe «best effort» più bassa, così la
  /// finestra e la chat restano fluide mentre la coda compila o testa (lo
  /// scheduler EEVDF dà già la precedenza a chi ha fette corte). Solo i
  /// programmi di sistema di root; se mancano, il comando parte com'è.
  static List<String> backgroundPriority({
    String? Function(String name) find = trustedTool,
  }) {
    final nice = find('nice');
    final ionice = find('ionice');
    return [
      if (ionice != null) ...[ionice, '-c2', '-n7'],
      if (nice != null) ...[nice, '-n', '10'],
    ];
  }

  /// Detto al modello quando un comando dentro Landlock fallisce per un
  /// permesso.
  static const landlockHint =
      'Dentro run (Landlock) si scrive nel progetto, in /tmp, fuori dalla '
      'home, nelle cartelle senza punto della home e nelle cache dei '
      'toolchain (~/.cache, ~/.pub-cache, ~/.cargo, ~/.npm, ~/.gradle...). '
      'Non si scrive nelle altre cartelle col punto (~/.config, '
      '~/.local/share, ~/.gitconfig) né si crea un file nuovo direttamente '
      'nella home; i socket di agenti e programmi della persona non si '
      'raggiungono. Scrivi nel progetto o in /tmp.';

  static bool _mentionsDenied(String output) =>
      output.contains('Permission denied') || output.contains('EACCES');

  /// Il comando [argv] dentro Landlock all'ABI [abi], per il progetto [cwd].
  List<String> _landlocked(List<String> argv, int abi, String cwd) {
    final cwdReal = _realDir(cwd) ?? cwd;
    return [
      landlockGateway,
      'landlock-exec',
      '--min-abi',
      '$abi',
      for (final w in landlockWrites(
        home: _realDir(home) ?? home,
        cwd: cwdReal,
        tmpDir: tmpDir,
        xdgCacheHome: xdgCacheHome,
      )) ...['--write', w],
      for (final u in landlockUnixDirs(cwd: cwdReal)) ...['--unix', u],
      '--scope',
      '--',
      ...argv,
    ];
  }

  final void Function(String message) _log;
  final DateTime Function() _now;

  /// L'ambiente dell'app (di norma `Platform.environment`): la base dei
  /// processi che l'app avvia per la sandbox, con `PATH` sempre [probePath].
  final Map<String, String> _environment;

  /// La cartella dell'app (quella del suo eseguibile): in sola lettura
  /// dentro, se sta nella home. Vuota: nessuna.
  final String appInstallDir;

  /// La cartella dei dati dell'app (quella di `path_provider`,
  /// `$XDG_DATA_HOME/com.cm999club.brainiac_plus`): in sola lettura dentro,
  /// `shared_preferences.json*` (e un vecchio `background_tasks.json`)
  /// coperti da `/dev/null`, `background_tasks/` un tmpfs. Vuota: nessuna.
  final String appDataDir;

  /// La cartella della coda dei compiti nella cartella dei dati
  /// (`background_tasks/background_tasks.json`): un tmpfs vuoto dentro.
  static const backgroundTasksFolder = kBackgroundTasksFolder;

  /// Le cartelle dei dati dei siti che WebKitGTK scrive nella cartella dei
  /// dati dell'app per la finestra web di BrainiacPlus (localStorage,
  /// IndexedDB e gli altri archivi, le chiavi dei media): tmpfs vuoti dentro.
  static const webviewDataFolders = [
    'localstorage',
    'storage',
    'databases',
    'mediakeys',
  ];

  /// I file dei siti nella stessa cartella: i cookie (salvati su disco
  /// dal 2026-12-06, anche quelli importati da Chrome) e l'elenco HSTS (i siti visitati). Coperti da `/dev/null`.
  static const webviewDataFiles = ['cookies.sqlite', 'hsts-storage.sqlite'];

  /// Le cartelle della cache della finestra web in `$XDG_CACHE_HOME/<id
  /// dell'app>`: le risposte dei siti, anche quelle dopo un login.
  static const webviewCacheFolders = ['WebKitCache', 'CacheStorage'];

  /// I file e le cartelle di git che decidono che cosa git esegue, per il
  /// repository della cartella [cwd] (il più vicino salendo, come git): il
  /// file `.git` di un worktree, `config`, `config.worktree`, `commondir`,
  /// `hooks/` e `info/` (con `attributes`) della sua cartella git e della
  /// cartella comune; gli stessi delle cartelle git dei sottomoduli
  /// (`modules/`), e `commondir`, `gitdir` e `config.worktree` di ogni
  /// worktree collegato (`worktrees/`). Solo quelli che esistono; nessuno
  /// fuori da un repository.
  static List<String> gitControlPaths(String cwd) {
    final out = <String>[];
    var dir = cwd;
    while (true) {
      final dotGit = dir == '/' ? '/.git' : '$dir/.git';
      final type = FileSystemEntity.typeSync(dotGit);
      String? gitDir;
      if (type == FileSystemEntityType.directory &&
          FileSystemEntity.typeSync('$dotGit/HEAD') !=
              FileSystemEntityType.notFound) {
        gitDir = _realDir(dotGit);
      } else if (type == FileSystemEntityType.file) {
        out.add(dotGit);
        try {
          final line = File(dotGit).readAsStringSync().split('\n').first;
          if (line.startsWith('gitdir:')) {
            final named = line.substring('gitdir:'.length).trim();
            final abs = named.startsWith('/') ? named : '$dir/$named';
            gitDir = _realDir(abs);
          }
        } on FileSystemException {
          // Un file `.git` che non si legge: resta solo lui.
        }
        if (gitDir == null) return _existing(out);
      }
      if (gitDir != null) {
        var common = gitDir;
        final commondir = File('$gitDir/commondir');
        if (commondir.existsSync()) {
          try {
            final named = commondir.readAsStringSync().trim();
            if (named.isNotEmpty) {
              common =
                  _realDir(named.startsWith('/') ? named : '$gitDir/$named') ??
                  gitDir;
            }
          } on FileSystemException {
            // Resta la cartella git stessa.
          }
        }
        for (final base in {gitDir, common}) {
          out.addAll([
            '$base/config',
            '$base/config.worktree',
            '$base/commondir',
            '$base/hooks',
            '$base/info',
          ]);
          // The submodules' own git folders, and what points each linked
          // worktree to its common dir: a fsmonitor planted there ran in
          // the person's next `git status` (light check of 9c613e77, S2).
          _moduleControlPaths('$base/modules', out, 0);
          final worktrees = Directory('$base/worktrees');
          if (worktrees.existsSync()) {
            for (final e in worktrees.listSync(followLinks: false)) {
              if (e is! Directory) continue;
              out.addAll([
                '${e.path}/commondir',
                '${e.path}/gitdir',
                '${e.path}/config.worktree',
              ]);
            }
          }
        }
        return _existing(out);
      }
      if (dir == '/') return const [];
      final cut = dir.lastIndexOf('/');
      dir = cut <= 0 ? '/' : dir.substring(0, cut);
    }
  }

  /// The control files of every git folder under [dir] (`.git/modules`,
  /// nested ones and names with `/` included), at most 6 levels deep and
  /// about 200 folders: a module that appears during the run is not
  /// covered.
  static void _moduleControlPaths(String dir, List<String> out, int depth) {
    if (depth > 6 || out.length > 1200) return;
    if (FileSystemEntity.typeSync(dir, followLinks: false) !=
        FileSystemEntityType.directory) {
      return;
    }
    for (final e in Directory(dir).listSync(followLinks: false)) {
      if (e is! Directory) continue;
      final d = e.path;
      if (FileSystemEntity.typeSync('$d/HEAD', followLinks: false) !=
          FileSystemEntityType.notFound) {
        out.addAll([
          '$d/config',
          '$d/config.worktree',
          '$d/commondir',
          '$d/hooks',
          '$d/info',
        ]);
        _moduleControlPaths('$d/modules', out, depth + 1);
      } else {
        _moduleControlPaths(d, out, depth + 1);
      }
    }
  }

  static List<String> _existing(List<String> paths) => [
    for (final p in paths)
      if (FileSystemEntity.typeSync(p, followLinks: false) !=
          FileSystemEntityType.notFound)
        p,
  ];

  /// L'id dell'app su Linux (`LinuxDesktopIntegration.applicationId`): il
  /// nome della cartella dei dati.
  static const appId = 'com.cm999club.brainiac_plus';

  /// `/run/user/<uid>`: la cartella che diventa tmpfs.
  final String runUserDir;

  /// I socket di Docker (nascosti salvo l'interruttore del progetto) e di
  /// LXD (sempre nascosti).
  final List<String> dockerSockets;
  final List<String> lxdSockets;

  /// Cartelle di tmux e screen, vuotate se esistono.
  final List<String> hiddenDirs;

  /// `$XDG_CONFIG_HOME` e `$XDG_CACHE_HOME` (di norma `~/.config`, `~/.cache`).
  final String xdgConfigHome;
  final String xdgCacheHome;

  /// `$XDG_DATA_HOME` (di norma `~/.local/share`): lì stanno i portachiavi.
  final String xdgDataHome;

  /// `DBUS_SESSION_BUS_ADDRESS` dell'app: un `unix:path=` fuori da
  /// [runUserDir] si copre, un `unix:abstract=` rifiuta il comando (la rete
  /// è condivisa: un socket astratto non si copre).
  final String dbusAddress;

  /// Dove ssh-agent mette i suoi socket (`ssh-XXXX/agent.N`): ogni cartella
  /// `ssh-*` che esiste è un tmpfs, anche se `SSH_AUTH_SOCK` non la nomina.
  final String sshAgentTmp;

  /// `$TMPDIR` dell'app: anche lì si cercano le cartelle `ssh-*`.
  final String tmpDir;

  /// `GH_CONFIG_DIR` dell'app: la cartella che nomina si copre come
  /// `~/.config/gh`.
  final String ghConfigDir;

  /// `SSH_AUTH_SOCK` dell'app: se punta fuori da [runUserDir] si copre.
  final String sshAuthSock;

  static String _xdgDir(
    Map<String, String> env,
    String name,
    String home,
    String fallback,
  ) {
    final v = env[name];
    return (v != null && v.startsWith('/')) ? v : '$home/$fallback';
  }

  /// Quanto può durare una prova di bubblewrap ([available], [ready]).
  final Duration probeTimeout;

  /// Il PATH delle prove di bubblewrap e degli strumenti dell'app.
  static const probePath = '/usr/bin:/bin';

  /// Le cartelle dei token dell'app in `~/.brainiac`: sempre coperte.
  static const tokenFolderNames = [
    'gateway',
    'social',
    'github',
    'env_vault',
    'device_link',
    'mcp_oauth',
    'whatsapp',
    'n8n',
    'google',
    'echo',
    'expenses',
    'git_hosts',
  ];

  /// Ciò che bubblewrap scrive quando questa macchina rifiuta i namespace
  /// utente: gli unici errori della prova, oltre a bubblewrap che manca,
  /// che lasciano `run` alla guardia testuale. Testi esatti, di bubblewrap
  /// 0.11: «Creating new namespace failed» da solo no, perché è anche
  /// l'inizio di ENOSPC ed EAGAIN.
  static const namespaceRefusals = [
    'No permissions to create a new namespace',
    'setting up uid map: Permission denied',
    'Creating new namespace failed, likely because the kernel does not '
        'support user namespaces',
    'Creating new namespace failed: Operation not permitted',
  ];

  /// Il messaggio di bubblewrap quando un namespace non si crea per ENOSPC:
  /// la tabella piena (passa) o i namespace utente spenti
  /// (`user.max_user_namespaces=0`, per sempre).
  static const namespaceEnospc =
      'Creating new namespace failed: nesting depth or '
      '/proc/sys/user/max_*_namespaces exceeded (ENOSPC)';

  /// Se lo stderr di un bubblewrap che non parte dice che questa macchina
  /// rifiuta i namespace utente ([namespaceRefusals]); anche [namespaceEnospc]
  /// quando [maxUserNamespaces] (di norma `/proc/sys/user/max_user_namespaces`)
  /// dice 0: i namespace utente sono spenti, non finiti (review di 6476c16e,
  /// userns-off-refuses-forever).
  static bool namespaceRefused(
    String stderr, {
    String? Function()? maxUserNamespaces,
  }) {
    if (namespaceRefusals.any(stderr.contains)) return true;
    if (!stderr.contains(namespaceEnospc)) return false;
    final max = (maxUserNamespaces ?? _readMaxUserNamespaces)()?.trim();
    return max == '0';
  }

  static String? _readMaxUserNamespaces() {
    try {
      return File('/proc/sys/user/max_user_namespaces').readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  /// Dopo quanto un «bubblewrap non si può usare qui» si prova di nuovo.
  static const unavailableRetry = Duration(seconds: 60);

  /// La prova in corso: chi chiama nel frattempo ne aspetta l'esito.
  Future<SandboxState>? _probing;
  bool _works = false;
  DateTime? _unavailableAt;
  bool _unavailableLogged = false;

  /// I bersagli veri coperti in questa sessione dell'app (non su disco), col
  /// percorso che ci ha portato.
  final Map<String, String> _seenTokens = {};
  final Map<String, String> _seenDirs = {};
  final Map<String, String> _seenAgentDirs = {};
  final Map<String, String> _seenFiles = {};
  final Map<String, String> _seenSockets = {};
  final Map<String, String> _seenDockerSockets = {};
  final Set<String> _skippedLogged = {};
  final Set<String> _refusalsLogged = {};

  RunSandbox({
    required this.home,
    String? bwrap,
    void Function(String message)? log,
    String? runUserDir,
    List<String>? dockerSockets,
    List<String>? lxdSockets,
    List<String>? hiddenDirs,
    String? xdgConfigHome,
    String? xdgCacheHome,
    String? xdgDataHome,
    String? sshAuthSock,
    String? dbusAddress,
    this.sshAgentTmp = '/tmp',
    String? tmpDir,
    String? ghConfigDir,
    this.probeTimeout = const Duration(seconds: 10),
    DateTime Function()? clock,
    Map<String, String>? environment,
    String? appInstallDir,
    String? appDataDir,
    String? Function()? resolveBwrap,
    List<String>? bwrapDirs,
    List<String> Function()? listeningSockets,
    String? landlockGateway,
  }) : _bwrapGiven = bwrap,
       _landlockGateway = landlockGateway,
       _listeningSockets = listeningSockets ?? _procListening,
       _resolveBwrap = resolveBwrap ?? (() => trustedTool('bwrap')),
       _bwrapDirs = bwrapDirs ?? kTrustedBinDirs,
       appDataDir =
           appDataDir ??
           _defaultAppDataDir(environment ?? Platform.environment, home),
       _log = log ?? _defaultLog,
       _now = clock ?? DateTime.now,
       _environment = environment ?? Platform.environment,
       appInstallDir = appInstallDir ?? _executableDir(),
       xdgConfigHome =
           xdgConfigHome ??
           _xdgDir(
             environment ?? Platform.environment,
             'XDG_CONFIG_HOME',
             home,
             '.config',
           ),
       xdgCacheHome =
           xdgCacheHome ??
           _xdgDir(
             environment ?? Platform.environment,
             'XDG_CACHE_HOME',
             home,
             '.cache',
           ),
       xdgDataHome =
           xdgDataHome ??
           _xdgDir(
             environment ?? Platform.environment,
             'XDG_DATA_HOME',
             home,
             '.local/share',
           ),
       dbusAddress =
           dbusAddress ??
           (environment ?? Platform.environment)['DBUS_SESSION_BUS_ADDRESS'] ??
           '',
       sshAuthSock =
           sshAuthSock ??
           (environment ?? Platform.environment)['SSH_AUTH_SOCK'] ??
           '',
       tmpDir = tmpDir ?? (environment ?? Platform.environment)['TMPDIR'] ?? '',
       ghConfigDir =
           ghConfigDir ??
           (environment ?? Platform.environment)['GH_CONFIG_DIR'] ??
           '',
       runUserDir = runUserDir ?? '/run/user/${_uid(environment)}',
       dockerSockets =
           dockerSockets ?? const ['/var/run/docker.sock', '/run/docker.sock'],
       lxdSockets =
           lxdSockets ??
           const [
             '/var/snap/lxd/common/lxd/unix.socket',
             '/var/lib/lxd/unix.socket',
           ],
       hiddenDirs =
           hiddenDirs ??
           [
             '/tmp/tmux-${_uid(environment)}',
             '/run/screen/S-${_user(environment ?? Platform.environment)}',
           ];

  /// Il uid della persona, da `id -u` (quello di sistema, con [probePath]).
  /// Con l'ambiente dell'app si legge una volta sola.
  static String? _uidCache;
  static String _uid(Map<String, String>? environment) => environment == null
      ? _uidCache ??= _readUid(Platform.environment)
      : _readUid(environment);
  static String _readUid(Map<String, String> environment) {
    final id = trustedTool('id');
    if (id != null) {
      try {
        final r = Process.runSync(
          id,
          ['-u'],
          environment: {...environment, 'PATH': probePath},
          includeParentEnvironment: false,
        );
        if (r.exitCode == 0) return r.stdout.toString().trim();
      } catch (_) {}
    }
    return '1000';
  }

  static String _user(Map<String, String> environment) =>
      environment['USER'] ?? environment['LOGNAME'] ?? '';

  /// La cartella dei dati come la sceglie `path_provider` su Linux:
  /// `$XDG_DATA_HOME` (o `~/.local/share`) / [appId], o la vecchia col nome
  /// dell'eseguibile se c'è solo quella.
  static String _defaultAppDataDir(Map<String, String> env, String home) {
    final xdg = env['XDG_DATA_HOME'];
    final data = (xdg != null && xdg.startsWith('/'))
        ? xdg
        : '$home/.local/share';
    final dir = '$data/$appId';
    final legacy = '$data/brainiac_plus';
    if (!Directory(dir).existsSync() && Directory(legacy).existsSync()) {
      return legacy;
    }
    return dir;
  }

  /// La cartella dell'eseguibile dell'app, risolta; vuota se non si legge.
  static String _executableDir() {
    try {
      final exe = File(Platform.resolvedExecutable).resolveSymbolicLinksSync();
      return File(exe).parent.path;
    } catch (_) {
      return '';
    }
  }

  /// I dispositivi dell'host che tornano nel /dev della sandbox, se ci sono:
  /// la GPU (`/dev/dri`, `/dev/kfd` per ROCm, `/dev/nvidia*`), l'audio
  /// (`/dev/snd`), la virtualizzazione dell'emulatore Android (`/dev/kvm`).
  /// Mai `/dev/pts` né `/dev/tty*` dell'host.
  static List<String> hostDevices({String dev = '/dev'}) {
    final out = <String>[];
    for (final name in const [
      'dri',
      'kfd',
      'kvm',
      'snd',
      'bus/usb',
      // Mai `/dev/input`: tastiere e mouse si leggerebbero (quello che la
      // persona scrive, password comprese). Niente gamepad dentro `run`.
      'fuse',
    ]) {
      if (FileSystemEntity.typeSync('$dev/$name') !=
          FileSystemEntityType.notFound) {
        out.add('$dev/$name');
      }
    }
    try {
      final names = [
        for (final e in Directory(dev).listSync(followLinks: false))
          e.path.substring(dev.length + 1),
      ]..sort();
      for (final name in names) {
        if (name.startsWith('nvidia') ||
            name.startsWith('video') ||
            name.startsWith('hidraw')) {
          out.add('$dev/$name');
        }
      }
    } catch (_) {}
    return out;
  }

  /// Detto al modello quando un programma col suo sandbox (Chrome,
  /// Chromium, flatpak, un bwrap dentro) non parte dentro `run`
  /// (review di 6476c16e, own-sandbox-tools-break).
  static const ownSandboxHint =
      'Dentro run non si creano namespace né si diventa root: Chrome e '
      'Chromium partono solo con --no-sandbox (Puppeteer: args '
      "['--no-sandbox']; Karma: ChromeHeadlessNoSandbox; Lighthouse: "
      "--chrome-flags='--no-sandbox'; flutter run -d chrome: "
      '--web-browser-flag=--no-sandbox). flatpak e bwrap annidati non '
      'partono.';

  static bool _mentionsOwnSandbox(String output) =>
      output.contains('setuid_sandbox_host') ||
      output.contains('No usable sandbox') ||
      output.contains('Failed to move to new namespace') ||
      output.contains('No permissions to create a new namespace') ||
      output.contains('Creating new namespace failed') ||
      (output.contains('unshare') &&
          (output.contains('Operation not permitted') ||
              output.contains('No space left on device')));

  /// Detto al modello quando un comando fallisce sul socket di Docker e il
  /// progetto non l'ha acceso.
  static const dockerOffHint =
      "Docker è spento per questo progetto: si accende nel pannello «Sandbox "
      "dei comandi» del progetto («L'agente può usare Docker»).";

  static void _defaultLog(String message) =>
      dev.log(message, name: 'RunSandbox');

  /// `~/.brainiac`: dentro la sandbox si legge e basta. Lo stato dell'app
  /// (`agent_sandbox.json`, `approvals.json`, `cloud_engines.json`...) lo
  /// scrive solo l'app: un comando non deve poter accendere Docker o il
  /// cloud da solo.
  String get appStateDir => '$home/.brainiac';

  /// Le quattro cartelle dei token, come le nomina l'app.
  List<String> get tokenFolders => [
    for (final name in tokenFolderNames) '$appStateDir/$name',
  ];

  /// L'ambiente dei processi dell'app per la sandbox: il suo, con il PATH
  /// delle cartelle di sistema.
  Map<String, String> get _toolEnvironment => {
    ..._environment,
    'PATH': probePath,
  };

  /// Se bubblewrap parte su questa macchina: vero solo se la prova riesce.
  Future<bool> available() async => (await _availability()) is SandboxReady;

  /// La prova di bubblewrap (`bwrap … true`): [SandboxReady] (vale per la
  /// sessione), [SandboxUnavailable] (manca, o la macchina rifiuta i
  /// namespace utente: si riprova dopo [unavailableRetry], il log lo dice
  /// una volta) o [SandboxRefusing] (ogni altro errore: si riprova alla
  /// chiamata seguente). Chi chiama mentre la prova è in corso ne aspetta
  /// l'esito.
  Future<SandboxState> _availability() {
    if (_works) return Future.value(const SandboxReady());
    final at = _unavailableAt;
    if (at != null && _now().difference(at) < unavailableRetry) {
      return Future.value(const SandboxUnavailable());
    }
    return _probing ??= _probe().then((state) {
      _probing = null;
      if (state is SandboxReady) {
        _works = true;
        _unavailableAt = null;
        _unavailableLogged = false;
      } else if (state is SandboxUnavailable) {
        _unavailableAt = _now();
      }
      return state;
    });
  }

  /// Lo stato della sandbox per il progetto [cwd]: [SandboxUnavailable]
  /// (bubblewrap manca o la macchina rifiuta i namespace utente: `run`
  /// ripiega sulla guardia testuale), [SandboxRefusing] (`run` è rifiutato,
  /// e il motivo dice perché: la prova di bubblewrap non riesce, un
  /// programma di sistema manca, `~/.brainiac` non è una cartella vera, una
  /// cartella non si prepara, il progetto sta in una cartella coperta, o la
  /// riga di comando intera di `run`, con `true`, non parte) o
  /// [SandboxReady]. Legge la memoria della sessione e non la scrive; come
  /// un comando, crea `~/.brainiac` e le cartelle dei token se mancano.
  Future<SandboxState> ready({required String cwd}) async {
    final availability = await _availability();
    if (availability is! SandboxReady) return availability;
    final setsid = trustedTool('setsid');
    final yes = trustedTool('true');
    if (setsid == null || yes == null) {
      return const SandboxRefusing(_noSystemTools);
    }
    final abi = await landlockAbi();
    final List<String> argv;
    try {
      argv = _commandLine(
        abi > 0 ? _landlocked([yes], abi, cwd) : [yes],
        cwd: cwd,
        docker: false,
        remember: false,
      );
    } on RunSandboxRefusal catch (e) {
      return SandboxRefusing(e.message);
    } on FileSystemException catch (e) {
      return SandboxRefusing(_prepareReason(e));
    }
    try {
      final process = await Process.start(
        setsid,
        argv,
        environment: _toolEnvironment,
        includeParentEnvironment: false,
      );
      unawaited(process.stdin.close().catchError((_) {}));
      final err = process.stderr.transform(systemEncoding.decoder).join();
      unawaited(process.stdout.drain<void>().catchError((_) {}));
      try {
        final code = await process.exitCode.timeout(probeTimeout);
        if (code == 0) return SandboxReady(landlockAbi: abi);
        final msg = (await err).trim().split('\n').first;
        return SandboxRefusing('un montaggio non riesce ($msg)');
      } on TimeoutException {
        Process.killPid(-process.pid, ProcessSignal.sigkill);
        process.kill(ProcessSignal.sigkill);
        return const SandboxRefusing('la prova della sandbox non risponde');
      }
    } catch (e) {
      return SandboxRefusing('la prova della sandbox non parte ($e)');
    }
  }

  static const _noSystemTools =
      '`setsid`, `true` o `bash` non sono nelle cartelle di sistema che '
      'tiene root (/usr/bin, /bin, /usr/local/bin)';

  static String _prepareReason(FileSystemException e) =>
      'la sandbox non si prepara (${e.message} ${e.path ?? ''})';

  void _logUnavailable(String message) {
    if (_unavailableLogged) return;
    _unavailableLogged = true;
    _log(message);
  }

  Future<SandboxState> _probe() async {
    final bwrap = this.bwrap;
    if (bwrap.isEmpty) {
      // Un bwrap c'è ma non risulta di root, o il controllo non riesce
      // adesso (`stat` che non parte): mai un ripiego, si riprova.
      final present = _bwrapDirs.any(
        (d) =>
            FileSystemEntity.typeSync('$d/bwrap') !=
            FileSystemEntityType.notFound,
      );
      if (present) {
        return SandboxRefusing(
          "c'è un bwrap in ${_bwrapDirs.join(', ')}, ma non risulta un "
          'programma di root',
        );
      }
    }
    if (bwrap.isEmpty ||
        FileSystemEntity.typeSync(bwrap) == FileSystemEntityType.notFound) {
      _logUnavailable(
        'bubblewrap non c\'è${bwrap.isEmpty ? '' : ' ($bwrap)'}: i comandi '
        '`run` girano senza sandbox, con la sola guardia testuale.',
      );
      return const SandboxUnavailable();
    }
    final setsid = trustedTool('setsid');
    final yes = trustedTool('true');
    if (setsid == null || yes == null) {
      return const SandboxRefusing(_noSystemTools);
    }
    final Process process;
    try {
      // Le stesse opzioni che usa `run`: `--tmpfs` e `--chdir` comprese, e un
      // tempo massimo, perché un bwrap appeso non blocchi ogni comando.
      process = await Process.start(
        setsid,
        [
          bwrap,
          '--unshare-user',
          '--disable-userns',
          '--unshare-pid',
          '--dev-bind',
          '/',
          '/',
          '--dev',
          '/dev',
          '--proc',
          '/proc',
          '--tmpfs',
          '/tmp',
          '--chdir',
          '/tmp',
          '--die-with-parent',
          '--',
          yes,
        ],
        environment: _toolEnvironment,
        includeParentEnvironment: false,
      );
    } catch (e) {
      return SandboxRefusing('bubblewrap non parte ($e)');
    }
    unawaited(process.stdin.close().catchError((_) {}));
    final err = process.stderr.transform(systemEncoding.decoder).join();
    unawaited(process.stdout.drain<void>().catchError((_) {}));
    final int code;
    try {
      code = await process.exitCode.timeout(probeTimeout);
    } on TimeoutException {
      Process.killPid(-process.pid, ProcessSignal.sigkill);
      process.kill(ProcessSignal.sigkill);
      unawaited(err.then((_) {}, onError: (_) {}));
      return const SandboxRefusing('bubblewrap non risponde');
    }
    if (code == 0) return const SandboxReady();
    final msg = (await err.timeout(
      const Duration(seconds: 2),
      onTimeout: () => '',
    )).trim();
    if (namespaceRefused(msg)) {
      _logUnavailable(
        'bubblewrap non parte ($msg): i comandi `run` girano senza sandbox, '
        'con la sola guardia testuale.',
      );
      return const SandboxUnavailable();
    }
    final first = msg.isEmpty ? 'nessun messaggio' : msg.split('\n').first;
    return SandboxRefusing('bubblewrap non parte ($first, uscita $code)');
  }

  String get _notARealFolder =>
      '$appStateDir non è una cartella vera (è un link, spezzato o no, o un '
      'file): rimettila come cartella vera e riprova';

  /// Crea `~/.brainiac` e le quattro cartelle dei token (0700, col `chmod`
  /// di sistema) se mancano: bubblewrap monta solo su un punto che esiste.
  /// Lancia [RunSandboxRefusal] se `~/.brainiac` non è una cartella vera o
  /// una cartella dei token è un link che non porta a una cartella, e
  /// [FileSystemException] se una cartella non si crea (HOME in sola
  /// lettura, un file al suo posto, nessun `chmod` di sistema).
  void prepare() {
    // Una cartella vera, mai un link (valido o no): si rifiuta, non si ripara.
    final t = FileSystemEntity.typeSync(appStateDir, followLinks: false);
    if (t != FileSystemEntityType.notFound &&
        t != FileSystemEntityType.directory) {
      throw RunSandboxRefusal(_notARealFolder);
    }
    for (final folder in [appStateDir, ...tokenFolders]) {
      if (_isLink(folder) && _realDir(folder) == null) {
        throw RunSandboxRefusal(
          '${_tilde(folder)} è un link che non porta a una cartella: la '
          'sandbox non può coprirla',
        );
      }
      final dir = Directory(folder);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
        final chmod = trustedTool('chmod');
        if (chmod == null) {
          throw FileSystemException('nessun chmod di sistema', folder);
        }
        final r = Process.runSync(
          chmod,
          ['700', folder],
          environment: _toolEnvironment,
          includeParentEnvironment: false,
        );
        if (r.exitCode != 0) {
          throw FileSystemException('chmod 700 non riuscito', folder);
        }
      }
    }
  }

  static bool _isLink(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.link;

  /// Il percorso vero di una cartella che esiste (anche dietro un link), o
  /// null se manca o il link non porta a niente: bubblewrap monta sul bersaglio
  /// del link, non sul link.
  static String? _realDir(String path) {
    try {
      final dir = Directory(path);
      return dir.existsSync() ? dir.resolveSymbolicLinksSync() : null;
    } catch (_) {
      return null;
    }
  }

  /// Come [_realDir], per un file, un socket o una cartella.
  static String? _realEntry(String path) {
    try {
      if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
        return null;
      }
      return File(path).resolveSymbolicLinksSync();
    } catch (_) {
      return null;
    }
  }

  /// [p] è una cartella vera con questo stesso percorso (nessun link dentro).
  static bool _isRealDir(String p) {
    try {
      return FileSystemEntity.typeSync(p, followLinks: false) ==
              FileSystemEntityType.directory &&
          Directory(p).resolveSymbolicLinksSync() == p;
    } catch (_) {
      return false;
    }
  }

  /// Come [_isRealDir], per un file o un socket.
  static bool _isRealFile(String p) {
    try {
      final t = FileSystemEntity.typeSync(p, followLinks: false);
      return t != FileSystemEntityType.notFound &&
          t != FileSystemEntityType.link &&
          t != FileSystemEntityType.directory &&
          File(p).resolveSymbolicLinksSync() == p;
    } catch (_) {
      return false;
    }
  }

  /// I socket di [runDir] che non eseguono comandi, se esistono.
  static List<String> _passThrough(String runDir) {
    final out = <String>[];
    try {
      for (final e in Directory(runDir).listSync(followLinks: false)) {
        final name = e.path.substring(runDir.length + 1);
        if (RegExp(r'^wayland-\d+$').hasMatch(name)) out.add(e.path);
      }
    } catch (_) {}
    for (final rel in const ['pipewire-0', 'pulse/native']) {
      final path = '$runDir/$rel';
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        out.add(path);
      }
    }
    return out;
  }

  /// Le cartelle con le credenziali di gh e git (e le chiavi SSH), come le
  /// nomina l'app: tmpfs sul percorso vero.
  List<String> get _credentialDirPaths => [
    '$home/.ssh',
    '$home/.config/gh',
    '$xdgConfigHome/gh',
    if (ghConfigDir.startsWith('/')) ghConfigDir,
    // Gli accessi di `glab` (GitLab) e di `tea` (Gitea): token in chiaro.
    '$home/.config/glab-cli',
    '$xdgConfigHome/glab-cli',
    if ((_environment['GLAB_CONFIG_DIR'] ?? '').startsWith('/'))
      _environment['GLAB_CONFIG_DIR']!,
    '$home/.config/tea',
    '$xdgConfigHome/tea',
    // L'accesso all'account Supabase della persona: con quello un comando
    // cambierebbe il database in produzione senza passare dalla conferma.
    '$home/.supabase',
    // La chiave di Instagram di `instagram-mcp`: apre gli stessi profili
    // della copia dell'app, che sta fra i suoi token.
    '$home/.config/instagram-mcp',
    '$home/.git-credential-cache',
    '$home/.cache/git/credential',
    '$xdgCacheHome/git/credential',
    '$home/.gcm',
    // Il portachiavi stesso (GNOME Keyring, KWallet): gh ci tiene il token,
    // e il file si porta via e si attacca offline (review di 6476c16e,
    // keyring-files-readable).
    '$home/.local/share/keyrings',
    '$xdgDataHome/keyrings',
    '$home/.local/share/kwalletd',
    '$xdgDataHome/kwalletd',
    '$home/.kde/share/apps/kwallet',
    '$home/.kde4/share/apps/kwallet',
    // Le chiavi private di GnuPG (e i socket del suo agente) e il negozio di
    // `pass` (fix wave della revisione di fix/app-git-hardening).
    '$home/.gnupg',
    if ((_environment['GNUPGHOME'] ?? '').startsWith('/'))
      _environment['GNUPGHOME']!,
    '$home/.password-store',
    if ((_environment['PASSWORD_STORE_DIR'] ?? '').startsWith('/'))
      _environment['PASSWORD_STORE_DIR']!,
    // I Chrome: cookie, password salvate e `DevToolsActivePort`, l'indirizzo
    // del debug remoto (il Chrome di tutti i giorni da chrome://inspect, i
    // profili del Chrome di BrainiacPlus). Senza il file un comando non
    // conosce il percorso del WebSocket del Chrome di tutti i giorni.
    for (final flavor in ChromeFlavor.values) '$home/${flavor.userDataDir}',
    for (final flavor in ChromeFlavor.values)
      '$xdgConfigHome/${flavor.userDataDir.substring('.config/'.length)}',
    '$appStateDir/browser',
    // La cache della finestra web di BrainiacPlus (spec 2026-12-04).
    if (appDataDir.isNotEmpty)
      for (final name in webviewCacheFolders)
        '$xdgCacheHome/${appDataDir.split('/').last}/$name',
  ];

  /// Gli agenti SSH che non passano da `SSH_AUTH_SOCK`: quelli che il
  /// `~/.ssh/config` della persona nomina con `IdentityAgent` (letto qui,
  /// fuori dalla sandbox; dentro `~/.ssh` è un tmpfs), 1Password e
  /// Bitwarden (anche in Flatpak).
  List<String> get _namedAgentSockets => [
    '$home/.1password/agent.sock',
    '$home/.bitwarden-ssh-agent.sock',
    '$home/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock',
    ...identityAgentsIn(_readSshConfig(), home: home),
  ];

  String _readSshConfig() {
    try {
      return File('$home/.ssh/config').readAsStringSync();
    } catch (_) {
      return '';
    }
  }

  /// I percorsi delle righe `IdentityAgent` di un `ssh_config` ([config]):
  /// `~` e `%d` diventano la home, gli apici si tolgono; `none` e
  /// `SSH_AUTH_SOCK` (una variabile) non sono percorsi. Gli `Include` non si
  /// seguono.
  static List<String> identityAgentsIn(String config, {required String home}) {
    final out = <String>[];
    for (final raw in config.split('\n')) {
      final line = raw.trim();
      final m = RegExp(
        r'^identityagent\s*[= ]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (m == null) continue;
      var value = m.group(1)!.trim();
      if (value.length > 1 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      if (value.toLowerCase() == 'none' || value.startsWith(r'$')) continue;
      value = value.replaceAll('%d', home);
      if (value == '~') value = home;
      if (value.startsWith('~/')) value = '$home${value.substring(1)}';
      if (value.startsWith('/')) out.add(value);
    }
    return out;
  }

  /// Il percorso del bus di sessione da coprire, o null; lancia
  /// [RunSandboxRefusal] per un indirizzo astratto, che non si copre.
  static String? busSocketOf(String address) {
    String? path;
    for (final part in address.split(';')) {
      final a = part.trim();
      if (a.isEmpty) continue;
      if (a.startsWith('tcp:') || a.startsWith('nonce-tcp:')) {
        throw const RunSandboxRefusal(
          'il bus di sessione (DBUS_SESSION_BUS_ADDRESS) è su TCP: con la '
          'rete condivisa la sandbox non può coprirlo. Avvia BrainiacPlus in '
          'una sessione col bus in /run/user',
        );
      }
      if (a.startsWith('unix:')) {
        for (final kv in a.substring(5).split(',')) {
          if (kv.startsWith('abstract=') || kv.startsWith('tmpdir=')) {
            throw const RunSandboxRefusal(
              'il bus di sessione (DBUS_SESSION_BUS_ADDRESS) è un socket '
              'abstract: con la rete condivisa la sandbox non può coprirlo, '
              'e dentro si raggiungerebbe il portachiavi. Avvia BrainiacPlus '
              'in una sessione col bus in /run/user',
            );
          }
          if (kv.startsWith('path=')) path ??= kv.substring(5);
        }
      }
    }
    return path;
  }

  /// I file con le credenziali di git, come li nomina l'app: `/dev/null` sul
  /// percorso vero.
  List<String> get _credentialFilePaths => [
    '$home/.git-credentials',
    '$home/.config/git/credentials',
    '$xdgConfigHome/git/credentials',
    '$home/.netrc',
  ];

  /// I file e le cartelle d'avvio della sessione e delle shell: in sola
  /// lettura sul percorso vero.
  List<String> get _startupPaths => [
    '$home/.bashrc',
    '$home/.profile',
    '$home/.bash_profile',
    '$home/.bash_login',
    '$home/.zshrc',
    '$home/.zprofile',
    '$home/.config/autostart',
    '$xdgConfigHome/autostart',
    '$home/.config/systemd/user',
    '$xdgConfigHome/systemd/user',
    '$home/.local/share/applications',
  ];

  /// Ogni cartella `ssh-*` (vera, non un link) di [sshAgentTmp] e `$TMPDIR`:
  /// gli agenti non nominati da `SSH_AUTH_SOCK`. Percorso vero → percorso
  /// trovato.
  Map<String, String> get _agentDirs {
    final out = <String, String>{};
    for (final raw in {sshAgentTmp, tmpDir}) {
      final base = raw.length > 1 && raw.endsWith('/')
          ? raw.substring(0, raw.length - 1)
          : raw;
      if (base.isEmpty) continue;
      try {
        for (final e in Directory(base).listSync(followLinks: false)) {
          final name = e.path.substring(base.length + 1);
          if (name.startsWith('ssh-') && e is Directory) {
            final real = _realDir(e.path);
            if (real != null) out.putIfAbsent(real, () => e.path);
          }
        }
      } catch (_) {}
    }
    return out;
  }

  // ---- regole -------------------------------------------------------------

  static const _systemPrefixes = [
    '/usr',
    '/bin',
    '/sbin',
    '/lib',
    '/lib32',
    '/lib64',
    '/libx32',
    '/etc',
    '/proc',
    '/sys',
    '/dev',
    '/boot',
    '/run',
    '/var',
    '/opt',
    '/snap',
    '/srv',
  ];

  /// Perché il bersaglio [t] di una credenziale è un link messo lì e non un
  /// deposito (`/`, la home o sopra; e con [system] anche `/tmp` stessa e il
  /// sistema), o null.
  String? _poison(String t, String homeReal, {bool system = true}) {
    if (t == '/') return 'è la radice';
    bool isOrAbove(String path) => path == t || path.startsWith('$t/');
    if (isOrAbove(home) || isOrAbove(homeReal)) {
      return 'è la home o una cartella sopra la home';
    }
    if (!system) return null;
    // Una cartella nella home è un deposito come gli altri, anche se la
    // home sta sotto una cartella di sistema.
    if (t.startsWith('$homeReal/')) return null;
    if (t == '/tmp') return 'è /tmp';
    for (final prefix in _systemPrefixes) {
      if (t == prefix || t.startsWith('$prefix/')) return 'è nel sistema';
    }
    return null;
  }

  void _skipOnce(String path, String why) {
    if (_skippedLogged.add(path)) _log('la sandbox non copre $path: $why.');
  }

  /// Mette in [into] il bersaglio [real] della credenziale [origin], se c'è.
  /// Uno che [_poison] scarta non resta mai scoperto: con [refuse] il
  /// comando è rifiutato col motivo (review di 6476c16e,
  /// planted-link-system-skip: un deposito che non esiste ancora si crea
  /// come link verso `/dev/shm` o `/var/tmp`, e un helper della persona ci
  /// scrive), senza si salta e il log lo dice (le cartelle `ssh-*`).
  void _keep(
    Map<String, String> into,
    String? real,
    String origin,
    String homeReal, {
    bool system = true,
    bool refuse = false,
  }) {
    if (real == null) return;
    final poison = _poison(real, homeReal, system: system);
    if (poison != null) {
      if (refuse) {
        throw RunSandboxRefusal(
          '${_tilde(origin)} porta a ${_tilde(real)}, che $poison: un '
          'deposito di credenziali lì la sandbox non lo copre. Togli il link '
          '(o rimetti al suo posto il file vero)',
        );
      }
      _skipOnce(real, '$poison, non un deposito di credenziali ($origin)');
      return;
    }
    into.putIfAbsent(real, () => origin);
  }

  /// [path] con `~` al posto della home.
  String _tilde(String path) {
    for (final h in {home, _realDir(home) ?? home}) {
      if (path == h) return '~';
      if (path.startsWith('$h/')) return '~${path.substring(h.length)}';
    }
    return path;
  }

  String _tokenHoldsProject(String folder) =>
      'il progetto sta in ${_tilde(folder)}, una cartella dei token '
      "dell'app che la sandbox copre sempre: rimetti la cartella del progetto "
      'al suo posto';

  String _credentialHoldsProject(
    String folder,
    String origin, {
    required bool now,
  }) {
    if (!now) {
      return '${_tilde(folder)} è stata coperta in questa sessione (da '
          '${_tilde(origin)}) e contiene il progetto: togli il link e riavvia '
          'BrainiacPlus';
    }
    if (_isLink(origin)) {
      return '${_tilde(origin)} punta a ${_tilde(folder)}, una cartella che '
          'contiene il progetto: toglilo, o rimetti il progetto in una '
          'cartella sua';
    }
    return 'il progetto sta in ${_tilde(folder)}, una cartella di '
        'credenziali che la sandbox copre: rimetti la cartella del progetto '
        'al suo posto';
  }

  /// Le cartelle sopra i bersagli, dalla più esterna: montate su se stesse
  /// perché dentro non si possano rinominare (la maschera resterebbe sul
  /// vecchio nome, e il comando seguente non la troverebbe). Sotto la home
  /// fino alla home esclusa; fuori dalla home fino al secondo livello, mai
  /// il sistema né sopra la home. `~/.brainiac` ha il suo bind.
  List<String> _ancestorsOf(
    Iterable<String> targets,
    String homeReal,
    String appDir,
  ) {
    String parent(String p) {
      final cut = p.lastIndexOf('/');
      return cut <= 0 ? '' : p.substring(0, cut);
    }

    final out = <String>{};
    for (final path in targets) {
      final inHome = path.startsWith('$homeReal/');
      for (var d = parent(path); d.isNotEmpty && d != homeReal; d = parent(d)) {
        if (!inHome &&
            (d.split('/').length <= 2 || _poison(d, homeReal) != null)) {
          break;
        }
        if (d != appDir && _isRealDir(d)) out.add(d);
      }
    }
    return out.toList()..sort((a, b) => a.length.compareTo(b.length));
  }

  /// Il comando non vede le credenziali di gh e git: variabili tolte, e git
  /// non chiede niente. Le maschere sono la barriera; queste fanno fallire
  /// subito invece di restare in attesa di una password.
  static final _credentialEnv = [
    for (final name in [
      'GH_TOKEN',
      'GITHUB_TOKEN',
      'GH_ENTERPRISE_TOKEN',
      'GITHUB_ENTERPRISE_TOKEN',
      'GITLAB_TOKEN',
      'GITLAB_ACCESS_TOKEN',
      'GITEA_TOKEN',
      'SUPABASE_ACCESS_TOKEN',
      'SSH_AUTH_SOCK',
      'GIT_ASKPASS',
      'SSH_ASKPASS',
      'GH_CONFIG_DIR',
      'DBUS_SESSION_BUS_ADDRESS',
    ]) ...['--unsetenv', name],
    '--setenv',
    'SSH_ASKPASS_REQUIRE',
    'never',
    '--setenv',
    'GIT_TERMINAL_PROMPT',
    '0',
    '--setenv',
    'GCM_INTERACTIVE',
    'never',
    '--setenv',
    'GIT_CONFIG_COUNT',
    '2',
    '--setenv',
    'GIT_CONFIG_KEY_0',
    'credential.helper',
    '--setenv',
    'GIT_CONFIG_VALUE_0',
    '',
    '--setenv',
    'GIT_CONFIG_KEY_1',
    'core.askPass',
    '--setenv',
    'GIT_CONFIG_VALUE_1',
    '',
  ];

  /// La riga di comando di bubblewrap per [argv] nel progetto [cwd]: quello
  /// che dice la classe. [argv] parte dal suo percorso, non per nome.
  /// [docker] lascia visibile il socket di Docker (l'interruttore del
  /// progetto). Prepara `~/.brainiac` ([prepare]) e ricorda nella memoria
  /// della sessione i bersagli di adesso. Lancia [RunSandboxRefusal] se
  /// `~/.brainiac` non è una cartella vera, una cartella dei token non porta
  /// a una cartella o il progetto sta in una cartella coperta, e
  /// [FileSystemException] se non si prepara: chi chiama rifiuta il comando,
  /// non ripiega.
  List<String> wrap(
    List<String> argv, {
    required String cwd,
    bool docker = false,
  }) => _commandLine(argv, cwd: cwd, docker: docker, remember: true);

  List<String> _commandLine(
    List<String> argv, {
    required String cwd,
    required bool docker,
    required bool remember,
  }) {
    prepare();
    // `~/.brainiac` è una cartella vera (prepare() l'ha controllata): il suo
    // percorso vero è il suo percorso, a meno di un link sopra di essa.
    final appDir = _realDir(appStateDir);
    if (appDir == null) throw RunSandboxRefusal(_notARealFolder);
    final homeReal = _realDir(home) ?? home;
    final cwdReal = _realDir(cwd) ?? cwd;
    final runReal = _realDir(runUserDir);

    // I bersagli di adesso: percorso vero → percorso che ci porta.
    final tokensNow = <String, String>{};
    for (final name in tokenFolderNames) {
      final origin = '$appDir/$name';
      final real = _realDir(origin);
      if (real == null) {
        throw RunSandboxRefusal(
          '${_tilde(origin)} non è una cartella: la sandbox non può coprirla',
        );
      }
      tokensNow.putIfAbsent(real, () => origin);
    }
    final dirsNow = <String, String>{};
    for (final origin in _credentialDirPaths) {
      _keep(dirsNow, _realDir(origin), origin, homeReal, refuse: true);
    }
    final agentsNow = <String, String>{};
    for (final e in _agentDirs.entries) {
      _keep(agentsNow, e.key, e.value, homeReal, system: false);
    }
    final filesNow = <String, String>{};
    for (final origin in _credentialFilePaths) {
      _keep(filesNow, _realEntry(origin), origin, homeReal, refuse: true);
    }
    // I socket: Docker e LXD stanno dove scrive solo root, quindi un loro
    // link si segue fino a un socket; un link al posto di SSH_AUTH_SOCK si
    // salta.
    final socketsNow = <String, String>{};
    final dockerNow = <String, String>{};
    void socket(
      String path,
      Map<String, String> into, {
      required bool followLink,
    }) {
      // Sotto /run/user/<uid> è già nel tmpfs.
      if (path.startsWith('$runUserDir/')) return;
      final String? real;
      if (_isLink(path)) {
        final target = followLink ? _realEntry(path) : null;
        if (target == null ||
            FileSystemEntity.typeSync(target, followLinks: false) !=
                FileSystemEntityType.unixDomainSock) {
          _skipOnce(
            path,
            followLink
                ? 'è un link che non porta a un socket'
                : 'è un link, non il socket vero',
          );
          return;
        }
        real = target;
      } else {
        real = _realEntry(path);
      }
      if (real == null) return;
      if (runReal != null && real.startsWith('$runReal/')) return;
      into.putIfAbsent(real, () => path);
    }

    for (final path in dockerSockets) {
      socket(path, dockerNow, followLink: true);
    }
    for (final path in lxdSockets) {
      socket(path, socketsNow, followLink: true);
    }
    if (sshAuthSock.isNotEmpty) {
      socket(sshAuthSock, socketsNow, followLink: false);
    }
    // Gli agenti nominati altrove (IdentityAgent, 1Password, Bitwarden) e il
    // bus di sessione fuori da /run/user (review di 6476c16e,
    // unnamed-agent-and-bus-sockets): un link si segue fino a un socket.
    for (final path in _namedAgentSockets) {
      if (FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        continue;
      }
      socket(path, socketsNow, followLink: true);
    }
    // Ogni socket unix in ascolto della persona sotto la home o /tmp
    // (/proc/net/unix): le ControlMaster di ssh, l'agente di GnuPG, un
    // agente qualsiasi. Restano quelli del progetto e di X11; Wayland,
    // PipeWire e Pulse stanno in /run/user e passano dal loro bind.
    for (final path in _listeningSockets()) {
      final inScope =
          path.startsWith('$homeReal/') ||
          path.startsWith('$home/') ||
          path.startsWith('/tmp/');
      if (!inScope ||
          path.startsWith('/tmp/.X11-unix/') ||
          path == cwdReal ||
          path.startsWith('$cwdReal/')) {
        continue;
      }
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.unixDomainSock) {
        continue;
      }
      socket(path, socketsNow, followLink: false);
    }
    final bus = busSocketOf(dbusAddress);
    if (bus != null &&
        FileSystemEntity.typeSync(bus, followLinks: false) !=
            FileSystemEntityType.notFound) {
      socket(bus, socketsNow, followLink: true);
    }
    Map<String, String> inHome(Map<String, String> m) => {
      for (final e in m.entries)
        if (e.key.startsWith('$homeReal/')) e.key: e.value,
    };
    if (remember) {
      _seenTokens.addAll(tokensNow);
      _seenDirs.addAll(dirsNow);
      _seenAgentDirs.addAll(agentsNow);
      _seenFiles.addAll(filesNow);
      _seenSockets.addAll(inHome(socketsNow));
      _seenDockerSockets.addAll(inHome(dockerNow));
    }

    // Adesso più ricordati, se esistono ancora come percorso vero; le
    // regole valgono anche per i ricordati.
    Map<String, String> still(
      Map<String, String> seen,
      Map<String, String> now,
      bool Function(String) ok,
    ) => {
      for (final e in {...seen, ...now}.entries)
        if (ok(e.key)) e.key: e.value,
    };
    final tokens = still(_seenTokens, tokensNow, _isRealDir);
    final dirs = still(
      _seenDirs,
      dirsNow,
      (t) => _isRealDir(t) && _poison(t, homeReal) == null,
    );
    final agents = still(
      _seenAgentDirs,
      agentsNow,
      (t) => _isRealDir(t) && _poison(t, homeReal, system: false) == null,
    );
    final files = still(
      _seenFiles,
      filesNow,
      (t) => _isRealFile(t) && _poison(t, homeReal) == null,
    );
    final sockets = {
      ...still(_seenSockets, socketsNow, _isRealFile),
      if (!docker) ...still(_seenDockerSockets, dockerNow, _isRealFile),
    };

    // Il progetto in una cartella coperta: si rifiuta, non si scopre.
    bool holds(String t) => cwdReal == t || cwdReal.startsWith('$t/');
    for (final t in tokens.keys) {
      if (holds(t)) throw RunSandboxRefusal(_tokenHoldsProject(t));
    }
    for (final e in {...dirs, ...agents}.entries) {
      if (holds(e.key)) {
        throw RunSandboxRefusal(
          _credentialHoldsProject(
            e.key,
            e.value,
            now: dirsNow.containsKey(e.key) || agentsNow.containsKey(e.key),
          ),
        );
      }
    }

    // In sola lettura: la cartella dell'app nella home, i suoi dati e
    // l'avvio. Un bersaglio che è `/`, la home o sopra, il sistema, o il
    // progetto o una cartella che lo contiene si salta (come le
    // credenziali): il progetto resta scrivibile.
    final readOnly = <String>{};
    void readOnlyAt(String path, String? real) {
      if (real == null) return;
      final poison = _poison(real, homeReal);
      if (poison != null || holds(real)) {
        _skipOnce(
          real,
          '${poison ?? 'contiene il progetto'}: non diventa in sola lettura '
          '($path)',
        );
        return;
      }
      readOnly.add(real);
    }

    final appInstall = appInstallDir.isEmpty ? null : _realDir(appInstallDir);
    if (appInstall != null && appInstall.startsWith('$homeReal/')) {
      readOnlyAt(appInstallDir, appInstall);
    }
    for (final path in _startupPaths) {
      readOnlyAt(path, _realEntry(path));
    }
    // Il repository del progetto: config, hook e info/ (con attributes) in
    // sola lettura, e il file `.git` di un worktree; l'app ci lancia git
    // fuori dalla sandbox (SafeGit), e un comando non deve poterli cambiare.
    // Sul percorso vero; uno protetto (le cartelle dei token e delle
    // credenziali, `~/.brainiac`) si salta: le maschere restano.
    bool protectedPath(String real) {
      bool under(String t) => real == t || real.startsWith('$t/');
      return under(appDir) ||
          tokens.keys.any(under) ||
          dirs.keys.any(under) ||
          agents.keys.any(under) ||
          files.keys.any(under);
    }

    for (final path in gitControlPaths(cwdReal)) {
      final real = _realEntry(path);
      if (real == null) continue;
      if (protectedPath(real)) {
        _skipOnce(
          real,
          'è una cartella protetta: non diventa in sola lettura ($path)',
        );
        continue;
      }
      readOnlyAt(path, real);
    }
    // I dati dell'app: le impostazioni (server MCP, token dei telefoni) e la
    // coda non si leggono, il resto non si scrive.
    final dataMasks = <String>{};
    final dataHidden = <String>{};
    final appData = appDataDir.isEmpty ? null : _realDir(appDataDir);
    if (appData != null) {
      readOnlyAt(appDataDir, appData);
      try {
        for (final e in Directory(appData).listSync(followLinks: false)) {
          final name = e.path.substring(appData.length + 1);
          if (!name.startsWith('shared_preferences.json') &&
              name != 'background_tasks.json') {
            continue;
          }
          final real = _realEntry(e.path);
          if (real != null &&
              _isRealFile(real) &&
              _poison(real, homeReal) == null) {
            dataMasks.add(real);
          }
        }
      } catch (_) {}
      // La coda dei compiti sta in una cartella sua: un tmpfs vuoto dentro,
      // che resta anche quando l'app la riscrive (temporaneo + rinomina).
      final tasks = '$appData/$backgroundTasksFolder';
      // Creata subito (0700) se manca: il tmpfs c'è sempre, anche prima
      // che la coda salvi la prima volta.
      if (FileSystemEntity.typeSync(tasks, followLinks: false) ==
          FileSystemEntityType.notFound) {
        try {
          Directory(tasks).createSync();
          trustedChmodSync(tasks, '700');
        } catch (_) {}
      }
      if (_isRealDir(tasks)) {
        dataHidden.add(tasks);
      } else if (_isLink(tasks)) {
        _skipOnce(tasks, 'è un link, non la cartella vera');
      }
      // I dati dei siti della finestra web di BrainiacPlus (WebKitGTK li
      // mette qui, spec 2026-12-04): localStorage e IndexedDB tengono spesso
      // i token dei login. Tmpfs vuoti, create subito come la coda.
      for (final name in webviewDataFolders) {
        final dir = '$appData/$name';
        if (FileSystemEntity.typeSync(dir, followLinks: false) ==
            FileSystemEntityType.notFound) {
          try {
            Directory(dir).createSync();
            trustedChmodSync(dir, '700');
          } catch (_) {}
        }
        if (_isRealDir(dir)) {
          dataHidden.add(dir);
        } else if (_isLink(dir)) {
          _skipOnce(dir, 'è un link, non la cartella vera');
        }
      }
      for (final name in webviewDataFiles) {
        final real = _realEntry('$appData/$name');
        if (real != null &&
            _isRealFile(real) &&
            _poison(real, homeReal) == null) {
          dataMasks.add(real);
        }
      }
    }

    final hidden = <String>{};
    for (final dir in hiddenDirs) {
      if (_isLink(dir)) {
        _skipOnce(dir, 'è un link, non la cartella vera');
        continue;
      }
      final real = _realDir(dir);
      if (real != null) hidden.add(real);
    }
    final ancestors = _ancestorsOf(
      [
        ...tokens.keys,
        ...dirs.keys,
        ...agents.keys,
        ...files.keys,
        ...inHome(sockets).keys,
        ...readOnly,
      ],
      homeReal,
      appDir,
    );
    return [
      bwrap,
      // Un namespace utente suo, da cui non se ne crea un altro: sul kernel
      // mainline (senza la restrizione AppArmor di Ubuntu) un comando
      // poteva farsi un namespace annidato, la strada classica verso
      // un'escalation. uid e gid restano quelli veri.
      '--unshare-user',
      '--disable-userns',
      // Un suo /proc: dentro non si vedono i processi dell'app (né il loro
      // /proc/<pid>/root).
      '--unshare-pid',
      '--dev-bind',
      '/',
      '/',
      // Un /dev suo, con un devpts nuovo: i terminali della persona
      // (/dev/pts dell'host) non si aprono da dentro (review di 6476c16e,
      // pty-input-readable). Tornano solo i dispositivi che servono.
      '--dev',
      '/dev',
      for (final device in hostDevices()) ...['--dev-bind', device, device],
      '--proc',
      '/proc',
      // La home e le cartelle sopra i bersagli, montate su se stesse PRIMA
      // di ogni altro bind e di ogni maschera: dentro non si rinominano
      // (EBUSY). Dopo, coprirebbero le maschere.
      if (homeReal != '/' && _isRealDir(homeReal)) ...[
        '--bind',
        homeReal,
        homeReal,
      ],
      for (final dir in ancestors) ...['--bind', dir, dir],
      // Sola lettura, e PRIMA delle maschere: le cartelle dei token restano
      // tmpfs vuoti sopra questo bind.
      '--ro-bind',
      appDir,
      appDir,
      for (final path in readOnly) ...['--ro-bind', path, path],
      for (final folder in tokens.keys) ...['--tmpfs', folder],
      if (runReal != null) ...[
        '--perms',
        '0700',
        '--tmpfs',
        runReal,
        for (final socket in _passThrough(runReal)) ...[
          '--bind',
          socket,
          socket,
        ],
      ],
      for (final socket in sockets.keys) ...['--ro-bind', '/dev/null', socket],
      for (final dir in hidden) ...['--tmpfs', dir],
      // Credenziali di gh e git: solo ciò che esiste (e porta a qualcosa),
      // niente si crea in home.
      for (final dir in dirs.keys) ...['--tmpfs', dir],
      for (final dir in agents.keys) ...['--tmpfs', dir],
      for (final file in files.keys) ...['--ro-bind', '/dev/null', file],
      for (final file in dataMasks) ...['--ro-bind', '/dev/null', file],
      for (final dir in dataHidden) ...['--tmpfs', dir],
      ..._credentialEnv,
      '--die-with-parent',
      '--chdir',
      cwd,
      '--',
      ...argv,
    ];
  }

  /// Esegue [script] con la `bash` di sistema dentro la sandbox, nel
  /// progetto [cwd], o restituisce null se bubblewrap manca o la macchina
  /// rifiuta i namespace utente (chi chiama ripiega sulla shell di sempre:
  /// solo quel caso). Se la sandbox non può coprire il comando (la prova di
  /// bubblewrap non riesce per un altro motivo, manca un programma di
  /// sistema, [wrap] lo rifiuta, o non si prepara) il risultato è un errore
  /// con exit 126, non null; il log dice ogni motivo una volta. `setsid` e
  /// `bash` partono dal loro percorso di sistema; il comando, dentro, ha
  /// [environment] (il PATH della persona compreso).
  ///
  /// Parte in un gruppo di processi suo (`setsid`): allo scadere di [timeout]
  /// il gruppo intero riceve SIGKILL, figli e nipoti compresi. Lancia
  /// [TimeoutException] come lo `Future.timeout` di prima.
  Future<ProcessRunResult?> tryRun(
    String script, {
    required String cwd,
    required Map<String, String> environment,
    required Duration? timeout,
    bool docker = false,
    bool background = false,
  }) async {
    final availability = await _availability();
    if (availability is SandboxUnavailable) return null;
    if (availability is SandboxRefusing) return _refused(availability.reason);
    final setsid = trustedTool('setsid');
    final bash = trustedTool('bash');
    if (setsid == null || bash == null) return _refused(_noSystemTools);
    final abi = await landlockAbi();
    final List<String> argv;
    try {
      final inner = [
        if (background) ...backgroundPriority(),
        bash,
        '-c',
        script,
      ];
      argv = wrap(
        abi > 0 ? _landlocked(inner, abi, cwd) : inner,
        cwd: cwd,
        docker: docker,
      );
    } on RunSandboxRefusal catch (e) {
      return _refused(e.message);
    } on FileSystemException catch (e) {
      // Chiuso a chiave: senza maschere il comando non parte.
      return _refused(_prepareReason(e));
    }
    final Process process;
    try {
      process = await Process.start(
        setsid,
        argv,
        environment: environment,
        runInShell: false,
      );
    } catch (e) {
      return ProcessRunResult(exitCode: 127, stdout: '', stderr: '$e');
    }
    // Niente da leggere da stdin: chi lo aspetta deve vedere la fine.
    unawaited(process.stdin.close().catchError((_) {}));
    final out = process.stdout.transform(systemEncoding.decoder).join();
    final err = process.stderr.transform(systemEncoding.decoder).join();
    int code;
    try {
      code = timeout == null
          ? await process.exitCode
          : await process.exitCode.timeout(timeout);
    } on TimeoutException {
      // `setsid` ha fatto di questo processo il capogruppo: -pid è il gruppo.
      Process.killPid(-process.pid, ProcessSignal.sigkill);
      process.kill(ProcessSignal.sigkill);
      unawaited(out.then((_) {}, onError: (_) {}));
      unawaited(err.then((_) {}, onError: (_) {}));
      rethrow;
    }
    // Un nipote che tiene aperta la pipe non deve bloccare il comando.
    const drainCap = Duration(seconds: 2);
    final stdout = await out.timeout(drainCap, onTimeout: () => '');
    var stderr = await err.timeout(drainCap, onTimeout: () => '');
    if (!docker && code != 0 && _mentionsDocker('$stdout\n$stderr')) {
      stderr = '${stderr.trimRight()}\n$dockerOffHint';
    }
    if (code != 0 && _mentionsOwnSandbox('$stdout\n$stderr')) {
      stderr = '${stderr.trimRight()}\n$ownSandboxHint';
    }
    if (abi > 0 && code != 0 && _mentionsDenied('$stdout\n$stderr')) {
      stderr = '${stderr.trimRight()}\n$landlockHint';
    }
    return ProcessRunResult(exitCode: code, stdout: stdout, stderr: stderr);
  }

  ProcessRunResult _refused(String why) {
    if (_refusalsLogged.add(why)) {
      _log('i comandi `run` sono rifiutati: $why');
    }
    return ProcessRunResult(
      exitCode: 126,
      stdout: '',
      stderr:
          'Comando non eseguito: $why. La sandbox dei comandi non può '
          'proteggere le credenziali, e senza non si parte.',
    );
  }

  static bool _mentionsDocker(String output) =>
      output.contains('docker.sock') ||
      output.contains('Cannot connect to the Docker daemon');
}
