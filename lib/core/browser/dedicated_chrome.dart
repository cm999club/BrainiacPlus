import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// I binari di Chrome o Chromium da provare, in ordine, per [platform]
/// (`Platform.operatingSystem`: `linux`, `macos`, `windows`). Una voce senza
/// separatori di percorso è un nome da cercare nel PATH; le altre sono
/// percorsi assoluti. Altri sistemi: nessuna voce.
///
/// ATTENZIONE: le voci macOS e Windows sono i percorsi di installazione
/// standard e NON sono state provate su un Mac né su un PC Windows (non c'è
/// un runner Windows, e il port macOS è in corso). Da verificare sull'hardware.
List<String> chromeCandidates(String platform, Map<String, String> env) {
  switch (platform) {
    case 'linux':
      return const [
        'google-chrome',
        'google-chrome-stable',
        'chromium',
        'chromium-browser',
        '/opt/google/chrome/chrome',
        '/usr/bin/chromium',
      ];
    case 'macos':
      return const [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Chromium.app/Contents/MacOS/Chromium',
        '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ];
    case 'windows':
      final pf = env['ProgramFiles'];
      final pf86 = env['ProgramFiles(x86)'];
      final local = env['LOCALAPPDATA'];
      return [
        if (pf != null && pf.isNotEmpty)
          '$pf\\Google\\Chrome\\Application\\chrome.exe',
        if (pf86 != null && pf86.isNotEmpty)
          '$pf86\\Google\\Chrome\\Application\\chrome.exe',
        if (local != null && local.isNotEmpty)
          '$local\\Google\\Chrome\\Application\\chrome.exe',
        if (pf != null && pf.isNotEmpty)
          '$pf\\Microsoft\\Edge\\Application\\msedge.exe',
        if (pf86 != null && pf86.isNotEmpty)
          '$pf86\\Microsoft\\Edge\\Application\\msedge.exe',
      ];
    default:
      return const [];
  }
}

/// Il Chrome di BrainiacPlus (spec 2026-11-18 browser integrato, strada C):
/// un Chrome vero, con finestra, che l'app avvia da sé con i dati in
/// `~/.brainiac/browser/<profilo>` e la porta di debug solo su loopback.
///
/// La porta la sceglie Chrome (`--remote-debugging-port=0`, se non ne è
/// fissata una) e la scrive in `DevToolsActivePort` dentro la cartella del
/// profilo: nessuna porta fissa da contendere (la 8080 del container llamacpp insegna). Un Chrome
/// già aperto sullo stesso profilo si riusa invece di avviarne un secondo.
class DedicatedChrome {
  /// La home dell'utente; null = `$HOME` (o `%USERPROFILE%`).
  final String? home;

  /// Il PATH dove cercare i nomi di Chrome; null = il PATH del sistema.
  final String? searchPath;

  /// Il sistema per cui cercare Chrome; null = quello in esecuzione.
  final String? platform;

  /// L'elenco dei binari da provare al posto di [chromeCandidates]; null =
  /// quello del sistema. Nei test, per non trovare un Chrome vero.
  final List<String>? candidates;

  /// L'ambiente per i percorsi di Windows e il PATH; null = quello vero.
  final Map<String, String>? env;

  /// Il binario scelto dalla persona. Vuoto = si cerca da soli.
  final String executablePath;

  /// Chrome senza finestra (`--headless=new`).
  final bool headless;

  /// La porta di debug fissa; 0 = la sceglie Chrome.
  final int debugPort;

  /// Spento: `--no-usage-statistics` e `--no-performance-crux`.
  final bool telemetryOff;

  /// Avvia il processo; nei test se ne passa uno finto.
  final Future<void> Function(String executable, List<String> args) spawn;

  /// Risponde l'endpoint? Nei test se ne passa uno finto.
  final Future<bool> Function(Uri endpoint) probe;

  /// Quanto aspettare che Chrome scriva la sua porta.
  final Duration startTimeout;

  DedicatedChrome({
    this.home,
    this.searchPath,
    this.platform,
    this.env,
    this.candidates,
    this.executablePath = '',
    this.headless = false,
    this.debugPort = 0,
    this.telemetryOff = true,
    Future<void> Function(String, List<String>)? spawn,
    Future<bool> Function(Uri)? probe,
    this.startTimeout = const Duration(seconds: 20),
  }) : spawn = spawn ?? _spawnDetached,
       probe = probe ?? probeDevTools;

  String get _platform => platform ?? Platform.operatingSystem;

  bool get _windows => _platform == 'windows';

  Map<String, String> get _env => env ?? Platform.environment;

  String get _home => home ?? _env['HOME'] ?? _env['USERPROFILE'] ?? '';

  /// La cartella dei dati del profilo [profileId] (già validato da
  /// `BrainiacChrome.isValidId`).
  Directory userDataDir(String profileId) =>
      Directory('$_home/.brainiac/browser/$profileId');

  /// Il primo Chrome o Chromium trovato per questo sistema; null se non c'è.
  /// Non legge [executablePath]: quella la risolve [resolveExecutable].
  String? findExecutable() {
    for (final candidate in candidates ?? chromeCandidates(_platform, _env)) {
      final found = _isPathLike(candidate)
          ? (_runnable(candidate) ? candidate : null)
          : _onSearchPath(candidate);
      if (found != null) return found;
    }
    return null;
  }

  /// Il binario da avviare: quello scelto dalla persona se c'è, altrimenti
  /// quello trovato da solo. Lancia [DedicatedChromeException] con una frase
  /// per la persona se il percorso scelto non è un programma eseguibile, o se
  /// non si trova nessun Chrome.
  String resolveExecutable() {
    final chosen = executablePath.trim();
    if (chosen.isNotEmpty) {
      final problem = executableProblem(chosen, windows: _windows);
      if (problem != null) throw DedicatedChromeException(problem);
      return chosen;
    }
    final exe = findExecutable();
    if (exe == null) {
      throw const DedicatedChromeException(
        'Chrome o Chromium non è installato: serve per il Chrome di '
        'BrainiacPlus.',
      );
    }
    return exe;
  }

  /// Gli argomenti con cui si avvia il profilo [profileId].
  List<String> launchArgs(String profileId) => [
    '--user-data-dir=${userDataDir(profileId).path}',
    '--remote-debugging-port=${debugPort > 0 ? debugPort : 0}',
    '--no-first-run',
    '--no-default-browser-check',
    if (headless) '--headless=new',
    if (telemetryOff) ...const [
      '--no-usage-statistics',
      '--no-performance-crux',
    ],
    'about:blank',
  ];

  /// La porta scritta da Chrome in `DevToolsActivePort` (prima riga);
  /// null se il file manca o è rovinato.
  int? activePort(String profileId) {
    try {
      final f = File('${userDataDir(profileId).path}/DevToolsActivePort');
      if (!f.existsSync()) return null;
      final first = const LineSplitter().convert(f.readAsStringSync()).first;
      final port = int.tryParse(first.trim());
      return port != null && port > 0 && port < 65536 ? port : null;
    } catch (_) {
      return null;
    }
  }

  static Uri endpointFor(int port) => Uri.parse('http://127.0.0.1:$port');

  /// L'endpoint CDP del Chrome di [profileId]: quello già aperto se
  /// risponde, altrimenti ne avvia uno e aspetta la sua porta.
  ///
  /// Lancia [DedicatedChromeException] con una frase per la persona se
  /// Chrome non c'è o non parte.
  Future<Uri> ensureRunning(String profileId) async {
    final running = activePort(profileId);
    if (running != null && await probe(endpointFor(running))) {
      return endpointFor(running);
    }
    final exe = resolveExecutable();
    final dir = userDataDir(profileId);
    dir.createSync(recursive: true);
    // Una porta vecchia di un Chrome chiuso male non deve ingannare l'attesa.
    final stale = File('${dir.path}/DevToolsActivePort');
    if (stale.existsSync()) stale.deleteSync();
    await spawn(exe, launchArgs(profileId));

    final deadline = DateTime.now().add(startTimeout);
    while (DateTime.now().isBefore(deadline)) {
      final port = activePort(profileId);
      if (port != null && await probe(endpointFor(port))) {
        return endpointFor(port);
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw const DedicatedChromeException(
      'Il Chrome di BrainiacPlus non ha aperto la porta di controllo in '
      'tempo: chiudilo e riprova.',
    );
  }

  /// Vero se [candidate] ha un separatore di percorso (è un percorso, non un
  /// nome da cercare nel PATH).
  static bool _isPathLike(String candidate) =>
      candidate.contains('/') || candidate.contains('\\');

  bool _runnable(String path) =>
      executableProblem(path, windows: _windows) == null;

  /// Il primo `name` trovato in una cartella del PATH e che si può eseguire.
  String? _onSearchPath(String name) {
    final path = searchPath ?? _env['PATH'] ?? '';
    final sep = _windows ? ';' : ':';
    for (final dir in path.split(sep)) {
      if (dir.isEmpty) continue;
      final f = '$dir/$name';
      if (_runnable(f)) return f;
    }
    return null;
  }

  /// Un messaggio per la persona se [path] non è un programma eseguibile,
  /// altrimenti null. Su Windows basta che sia un file: non c'è il bit x.
  static String? executableProblem(String path, {bool windows = false}) {
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.directory) {
      return 'È una cartella, non un programma: $path';
    }
    if (type != FileSystemEntityType.file) {
      return 'Il file non esiste: $path';
    }
    if (windows) return null;
    final mode = File(path).statSync().mode;
    // Bit di esecuzione per proprietario, gruppo e altri.
    return (mode & 0x49) == 0 ? 'Il file non è eseguibile: $path' : null;
  }

  static Future<void> _spawnDetached(String exe, List<String> args) async {
    await Process.start(exe, args, mode: ProcessStartMode.detached);
  }

  /// Vero se a [endpoint] risponde DevTools (`/json/version`).
  static Future<bool> probeDevTools(Uri endpoint) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(endpoint.resolve('/json/version'));
      final res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

class DedicatedChromeException implements Exception {
  final String message;
  const DedicatedChromeException(this.message);

  @override
  String toString() => message;
}
