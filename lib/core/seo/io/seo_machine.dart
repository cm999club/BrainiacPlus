import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../external_tools/external_tools.dart' show isToolVersion, splitPin;
import '../../services/process_runner.dart';
import '../seo_catalog.dart';
import '../seo_local.dart';
import '../seo_services.dart';
import 'package:brainiac_plus/core/platform/docker_locator.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';

/// The outcome of a step: ok, and what to show the person.
typedef SeoOutcome = ({bool ok, String message});

/// Downloads [url] into [file]; the default uses `HttpClient`.
typedef SeoDownload = Future<void> Function(Uri url, File file);

/// The only door through which the app installs and runs the SEO tools
/// (spec 2026-12-14-seo-tools-design): fixed argument lists, no shell,
/// executables found in the system's folders (`docker`, `python3`, `tar`)
/// or in the app's own (`~/.brainiac/seo`, `~/ai/crawl4ai`). `npx` is
/// looked for on the person's PATH, like every Node tool they run.
class SeoMachine {
  SeoMachine({
    required this.home,
    required ProcessRunner runner,
    bool Function(String path)? exists,
    String? pathEnv,
    SeoDownload? download,
    Random? random,
    HostOs? os,
    Map<String, String>? env,
    String? Function()? unlighthouseVersion,
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       _env = env ?? Platform.environment,
       _unlighthouseVersion = unlighthouseVersion ?? _ours,
       paths = SeoPaths(
         home,
         windows:
             (os ?? hostOsFrom(Platform.operatingSystem)) == HostOs.windows,
       ),
       _runner = runner,
       _exists = exists ?? ((f) => File(f).existsSync()),
       _pathEnv = pathEnv ?? Platform.environment['PATH'] ?? '',
       _download = download ?? _httpDownload,
       _random = random ?? Random.secure();

  factory SeoMachine.onThisMachine({
    required String home,
    String? Function()? unlighthouseVersion,
  }) => SeoMachine(
    home: home,
    runner: const KillOnTimeoutProcessRunner(),
    unlighthouseVersion: unlighthouseVersion,
  );

  /// The Unlighthouse the person chose in «Strumenti esterni», read at each
  /// run; null for the version of the catalogue.
  final String? Function() _unlighthouseVersion;
  static String? _ours() => null;

  /// The package `npx` fetches: the chosen version, only if it is one.
  String get _unlighthousePackage {
    final v = _unlighthouseVersion();
    return v != null && isToolVersion(v)
        ? '${splitPin(kUnlighthousePackage).name}@$v'
        : kUnlighthousePackage;
  }

  final String home;

  /// The system it runs on: paths, separators and installers differ.
  final HostOs os;
  final Map<String, String> _env;
  final SeoPaths paths;
  final ProcessRunner _runner;
  final bool Function(String path) _exists;
  final String _pathEnv;
  final SeoDownload _download;
  final Random _random;

  /// One SEO job at a time in the whole app (a person's click or the chat
  /// agent): each one opens a browser or a crawler and takes CPU and the
  /// network. A second waits for the first.
  Future<void> _queue = Future.value();

  Future<T> _oneAtATime<T>(Future<T> Function() job) {
    final done = Completer<void>();
    final previous = _queue;
    _queue = done.future;
    return previous.then((_) => job()).whenComplete(done.complete);
  }

  /// Runs [job] when no SEO tool is working, and keeps the others waiting:
  /// for changing a tool's version under it.
  Future<T> whileIdle<T>(Future<T> Function() job) => _oneAtATime(job);

  /// What the lychee in use says it is («lychee 0.24.2»); null without one.
  Future<String?> lycheeVersion() async {
    final bin = lycheePath;
    if (bin == null) return null;
    try {
      final r = await _runner.run(bin, const [
        '--version',
      ], timeout: const Duration(seconds: 10));
      return RegExp(r'^lychee (\S+)').firstMatch(r.stdout.trim())?[1];
    } on Object {
      return null;
    }
  }

  List<String> get _dockerPaths => dockerCandidates(os: os, env: _env);
  static const _tarPaths = ['/usr/bin/tar', '/bin/tar'];

  /// Python 3 from the system's folders, per system: Homebrew's first on a
  /// Mac (`/usr/bin/python3` there may be only the stub that asks for the
  /// developer tools), winget's per-person install or the `py` launcher
  /// on Windows.
  List<String> get _pythonPaths => switch (os) {
    HostOs.macos => const [
      '/opt/homebrew/bin/python3',
      '/usr/local/bin/python3',
      '/usr/bin/python3',
    ],
    HostOs.windows => [
      for (final v in const ['313', '312', '311', '310'])
        if (_env['LOCALAPPDATA'] case final l? when l.isNotEmpty)
          '$l\\Programs\\Python\\Python$v\\python.exe',
      '${_env['SystemRoot'] ?? r'C:\Windows'}\\py.exe',
    ],
    _ => const ['/usr/bin/python3', '/usr/local/bin/python3'],
  };

  /// lychee where each system's installer puts it, after the app's own.
  List<String> get _lycheePaths => switch (os) {
    HostOs.macos => [
      paths.lychee,
      '/opt/homebrew/bin/lychee',
      '/usr/local/bin/lychee',
    ],
    HostOs.windows => [
      paths.lychee,
      if (_env['LOCALAPPDATA'] case final l? when l.isNotEmpty)
        '$l\\Microsoft\\WinGet\\Links\\lychee.exe',
      if (_env['USERPROFILE'] case final u? when u.isNotEmpty)
        '$u\\.cargo\\bin\\lychee.exe',
    ],
    _ => [paths.lychee, '/usr/bin/lychee', '/usr/local/bin/lychee'],
  };

  String? _first(List<String> candidates) {
    for (final c in candidates) {
      if (_exists(c)) return c;
    }
    return null;
  }

  String? get dockerPath => _first(_dockerPaths);

  /// The lychee the app installed, or one from the system's folders.
  String? get lycheePath => _first(_lycheePaths);

  /// How to start `npx`: the program and the arguments before npx's own.
  /// On Linux and macOS `npx` on the person's PATH (Node is often under
  /// `~/.nvm`). On Windows `npx` is a `.cmd`, which only a shell runs: the
  /// app runs `node.exe` with npm's own `npx-cli.js` beside it instead,
  /// so no shell reads the arguments.
  ({String executable, List<String> prefix})? get npxLaunch {
    final windows = os == HostOs.windows;
    final style = windows ? p.windows : p.posix;
    for (final dir in _pathEnv.split(windows ? ';' : ':')) {
      if (dir.isEmpty || !style.isAbsolute(dir)) continue;
      if (windows) {
        final node = '$dir\\node.exe';
        final cli = '$dir\\node_modules\\npm\\bin\\npx-cli.js';
        if (_exists(node) && _exists(cli)) {
          return (executable: node, prefix: [cli]);
        }
        continue;
      }
      final f = p.join(dir, 'npx');
      if (_exists(f)) return (executable: f, prefix: const []);
    }
    return null;
  }

  /// The program [npxLaunch] runs; null without Node.
  String? get npxPath => npxLaunch?.executable;

  String? get crwlPath => _exists(paths.crwl) ? paths.crwl : null;

  /// Whether a local tool can run now.
  bool localReady(SeoToolId id) => switch (id) {
    SeoToolId.lychee => lycheePath != null,
    SeoToolId.unlighthouse => npxPath != null,
    SeoToolId.crawl4ai => crwlPath != null,
    _ => false,
  };

  // ── Installing the local tools ─────────────────────────────────────────

  /// lychee: the official archive, its SHA-256 checked, the program taken
  /// out with the system's `tar` into `~/.brainiac/seo/bin`.
  Future<SeoOutcome> installLychee() async {
    if (os != HostOs.linux) {
      return (
        ok: false,
        message: os == HostOs.macos
            ? 'Su macOS lychee si installa con Homebrew: brew install lychee.'
            : 'Su Windows lychee si scarica dalle release di GitHub '
                  '(github.com/lycheeverse/lychee/releases) o con '
                  '«cargo install lychee --locked».',
      );
    }
    if (!_isX64) {
      return (
        ok: false,
        message:
            'Il binario fissato è per x86-64: su questo processore si '
            'installa con «cargo install lychee --locked».',
      );
    }
    final tar = _first(_tarPaths);
    if (tar == null) return (ok: false, message: 'tar non è installato.');
    await Directory(paths.downloads).create(recursive: true);
    await Directory(paths.bin).create(recursive: true);
    final part = File(p.join(paths.downloads, 'lychee-0.24.2.tar.gz.part'));
    try {
      await _download(Uri.parse(kLycheeDownloadUrl), part);
      final digest = sha256.convert(await part.readAsBytes()).toString();
      if (digest != kLycheeSha256) {
        return (
          ok: false,
          message: 'Lo SHA-256 dell\'archivio non è quello atteso: scartato.',
        );
      }
      final r = await _runner.run(tar, [
        '-xzf',
        part.path,
        '-C',
        paths.bin,
        '--strip-components=1',
        '--no-same-owner',
        kLycheeArchiveMember,
      ], timeout: const Duration(minutes: 1));
      if (!r.ok) return (ok: false, message: r.combined);
      await _runner.run('/bin/chmod', [
        '0755',
        paths.lychee,
      ], timeout: const Duration(seconds: 10));
      return (ok: true, message: 'lychee 0.24.2 installato.');
    } catch (e) {
      return (ok: false, message: 'Scaricamento non riuscito: $e');
    } finally {
      if (part.existsSync()) await part.delete();
    }
  }

  static bool get _isX64 {
    final v = Platform.version.toLowerCase();
    return v.contains('x64') || v.contains('x86_64');
  }

  /// Crawl4AI: its own Python environment, the pinned package and its
  /// browser. [onStep] hears each step as it starts.
  Future<SeoOutcome> installCrawl4ai({
    void Function(String step)? onStep,
  }) async {
    final python = _first(_pythonPaths);
    if (python == null) {
      return (
        ok: false,
        message: switch (os) {
          HostOs.macos =>
            'Python 3 non è installato (brew install python@3.13).',
          HostOs.windows =>
            'Python 3 non è installato '
                '(winget install --id Python.Python.3.13 -e).',
          _ => 'Python 3 non è installato (apt install python3-venv).',
        },
      );
    }
    await Directory(paths.crawl4aiRoot).create(recursive: true);
    for (final s in crawl4aiInstallSteps(paths, systemPython: python)) {
      onStep?.call([p.basename(s.executable), ...s.args].join(' '));
      final r = await _runner.run(
        s.executable,
        s.args,
        timeout: const Duration(minutes: 20),
      );
      if (!r.ok) return (ok: false, message: _tail(r.combined));
    }
    return (ok: true, message: 'Crawl4AI 0.9.6 installato.');
  }

  // ── Running the local tools ────────────────────────────────────────────

  /// lychee on a URL or an existing folder.
  Future<({LinkReport? report, String message})> checkLinks(String target) =>
      _oneAtATime(() => _checkLinks(target));

  Future<({LinkReport? report, String message})> _checkLinks(
    String target,
  ) async {
    final bin = lycheePath;
    if (bin == null) return (report: null, message: 'lychee non è installato.');
    final url = seoTargetUrl(target);
    final isDir = url == null && Directory(target).existsSync();
    if (url == null && !isDir) {
      return (
        report: null,
        message: 'Serve un indirizzo http(s) o una cartella che esiste.',
      );
    }
    final r = await _runner.run(
      bin,
      lycheeArgs(url?.toString() ?? target),
      timeout: const Duration(minutes: 5),
    );
    // lychee exits 2 when it found broken links: the report is still there.
    final report = parseLycheeJson(r.stdout);
    if (report == null) {
      return (report: null, message: _tail(r.combined));
    }
    return (report: report, message: report.toText());
  }

  /// Unlighthouse on every page of [site] it finds.
  Future<({SpeedReport? report, String message})> checkSpeed(Uri site) =>
      _oneAtATime(() => _checkSpeed(site));

  Future<({SpeedReport? report, String message})> _checkSpeed(Uri site) async {
    final npx = npxLaunch;
    if (npx == null) {
      return (report: null, message: 'npx non c\'è: serve Node.js.');
    }
    final out = await Directory.systemTemp.createTemp('brainiac-unlighthouse-');
    try {
      final r = await _runner.run(npx.executable, [
        ...npx.prefix,
        ...unlighthouseArgs(site, out.path, package: _unlighthousePackage),
      ], timeout: const Duration(minutes: 20));
      final file = File(p.join(out.path, 'ci-result.json'));
      if (!file.existsSync()) {
        return (report: null, message: _tail(r.combined));
      }
      final report = parseUnlighthouseJson(await file.readAsString());
      if (report == null) {
        return (report: null, message: 'Rapporto illeggibile.');
      }
      return (report: report, message: report.toText());
    } finally {
      await out.delete(recursive: true);
    }
  }

  /// Crawl4AI's clean Markdown of one page, cut to [kSeoPageTextCap].
  Future<({String? text, String message})> pageText(Uri url) =>
      _oneAtATime(() => _pageText(url));

  Future<({String? text, String message})> _pageText(Uri url) async {
    final crwl = crwlPath;
    if (crwl == null) {
      return (text: null, message: 'Crawl4AI non è installato.');
    }
    final out = await Directory.systemTemp.createTemp('brainiac-crawl4ai-');
    try {
      final file = p.join(out.path, 'page.md');
      final r = await _runner.run(
        crwl,
        crwlArgs(url, file),
        timeout: const Duration(minutes: 3),
      );
      final f = File(file);
      if (!f.existsSync()) return (text: null, message: _tail(r.combined));
      final text = capPageText(await f.readAsString());
      return (text: text, message: '${text.length} caratteri');
    } finally {
      await out.delete(recursive: true);
    }
  }

  // ── The Docker services ────────────────────────────────────────────────

  /// Whether [id]'s compose file is there and is the app's.
  bool serviceInstalled(SeoToolId id) => _isOurs(paths.composeFile(id));

  bool _isOurs(String file) {
    final f = File(file);
    if (!f.existsSync()) return false;
    try {
      return f.readAsLinesSync().first == kSeoGeneratedHeader;
    } catch (_) {
      return false;
    }
  }

  /// Writes [id]'s folder: the compose file and its files, and a `.env`
  /// (0600) with secrets of this machine, kept when it is already there.
  /// Refuses a compose file that is not the app's.
  Future<SeoOutcome> installService(SeoToolId id) async {
    try {
      return await _installService(id);
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  Future<SeoOutcome> _installService(SeoToolId id) async {
    final compose = paths.composeFile(id);
    if (File(compose).existsSync() && !_isOurs(compose)) {
      return (
        ok: false,
        message: '$compose non è stato scritto dall\'app: non lo tocco.',
      );
    }
    final dir = Directory(paths.serviceDir(id));
    if (FileSystemEntity.isLinkSync(dir.path)) {
      return (ok: false, message: '${dir.path} è un link: non ci scrivo.');
    }
    await dir.create(recursive: true);
    for (final e in seoServiceFiles(id).entries) {
      final f = File(p.join(dir.path, e.key));
      await f.parent.create(recursive: true);
      await _writeAtomic(f, e.value);
    }
    final env = File(paths.envFile(id));
    if (!_isOurs(env.path)) {
      await _writeAtomic(
        env,
        seoEnvText(seoServiceSecrets(id, _hex)),
        mode: '0600',
      );
    }
    return (ok: true, message: 'File pronti in ${dir.path}.');
  }

  /// The `.env` of [id], read; empty when there is none.
  Map<String, String> serviceEnv(SeoToolId id) {
    final f = File(paths.envFile(id));
    if (!f.existsSync()) return const {};
    try {
      return parseSeoEnv(f.readAsStringSync());
    } catch (_) {
      return const {};
    }
  }

  Future<SeoServiceState> serviceState(SeoToolId id) async {
    final docker = dockerPath;
    if (docker == null || !serviceInstalled(id)) return SeoServiceState.absent;
    try {
      final r = await _runner.run(
        docker,
        seoPsArgs(id, paths.composeFile(id)),
        timeout: const Duration(seconds: 20),
      );
      if (!r.ok) return SeoServiceState.absent;
      return parseSeoPs(r.stdout, seoContainerCount(id));
    } catch (_) {
      return SeoServiceState.absent;
    }
  }

  /// `up -d`: the first time it pulls the images (minutes, and the network).
  Future<SeoOutcome> startService(SeoToolId id) =>
      _compose(id, seoUpArgs, const Duration(minutes: 20));

  Future<SeoOutcome> stopService(SeoToolId id) =>
      _compose(id, seoStopArgs, const Duration(minutes: 2));

  /// The last lines the containers wrote, for «Dettagli»: shown to the
  /// person, never sent to a model.
  Future<SeoOutcome> serviceLogs(SeoToolId id) =>
      _compose(id, seoLogsArgs, const Duration(seconds: 30));

  Future<SeoOutcome> _compose(
    SeoToolId id,
    List<String> Function(SeoToolId, String) args,
    Duration timeout,
  ) async {
    final docker = dockerPath;
    if (docker == null) return (ok: false, message: 'Docker non è installato.');
    if (!serviceInstalled(id)) {
      return (ok: false, message: 'Prima «Installa».');
    }
    try {
      final r = await _runner.run(
        docker,
        args(id, paths.composeFile(id)),
        timeout: timeout,
      );
      return (ok: r.ok, message: _tail(r.combined));
    } catch (e) {
      return (ok: false, message: 'Docker non risponde: $e');
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────

  String _hex(int bytes) => [
    for (var i = 0; i < bytes; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// Writes [f] through a temporary beside it, renamed over it. With
  /// [mode], the temporary gets it while still empty: a secret is never
  /// readable by others, not even for a moment.
  Future<void> _writeAtomic(File f, String text, {String? mode}) async {
    final tmp = File('${f.path}.tmp-${DateTime.now().microsecondsSinceEpoch}');
    await tmp.create(exclusive: true);
    // Windows has no chmod: a file in the person's profile is readable
    // only by them and the administrators already.
    if (mode != null && os != HostOs.windows) {
      final r = await _runner.run('/bin/chmod', [
        mode,
        tmp.path,
      ], timeout: const Duration(seconds: 10));
      if (!r.ok) {
        await tmp.delete();
        throw FileSystemException('chmod $mode non riuscito', tmp.path);
      }
    }
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  static String _tail(String text, {int lines = 30}) {
    final all = const LineSplitter().convert(text.trim());
    return all.length <= lines
        ? all.join('\n')
        : all.sublist(all.length - lines).join('\n');
  }

  static Future<void> _httpDownload(Uri url, File file) async {
    final client = HttpClient()..userAgent = 'BrainiacPlus';
    try {
      final req = await client.getUrl(url);
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}', uri: url);
      }
      final sink = file.openWrite();
      await res.pipe(sink);
    } finally {
      client.close(force: true);
    }
  }
}
