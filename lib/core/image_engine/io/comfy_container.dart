import 'dart:convert';
import 'dart:io';

import '../../services/process_runner.dart';
import 'package:brainiac_plus/core/platform/docker_locator.dart';

/// What `docker inspect comfyui` says the container is, for the app.
enum ContainerVerdict {
  /// Born from `~/ai/compose/comfy.yml`, service `comfyui`: the app drives it.
  ours,

  /// A container called `comfyui` that is not from our compose file.
  notOurs,

  /// Docker answers and there is no such container.
  missing,

  /// No permission, or the daemon does not answer.
  dockerUnavailable,

  /// Neither /usr/bin/docker nor /usr/local/bin/docker: no Docker to ask,
  /// so no container either (review ORD-3: it said «Docker non risponde»
  /// over «Docker non è installato»).
  noDocker,
}

/// The few facts of `docker inspect` the app reads.
class ComfyContainerInfo {
  const ComfyContainerInfo({
    required this.running,
    required this.status,
    this.restarting = false,
    this.restartCount,
    this.exitCode,
    this.startedAt,
    this.service,
    this.configFiles = const [],
    this.image,
    this.command = const [],
    this.publishedPorts = const [],
  });

  final bool running;
  final String status;

  /// Docker is restarting it after it exited (`State.Restarting`, its
  /// restart policy): it counts as running, and [exitCode] says how it
  /// exited.
  final bool restarting;

  /// How many times Docker restarted it by its policy (`RestartCount`);
  /// null when inspect does not say.
  final int? restartCount;

  /// How it exited: while stopped, or while Docker restarts it.
  final int? exitCode;
  final DateTime? startedAt;

  /// Label `com.docker.compose.service`.
  final String? service;

  /// Label `com.docker.compose.project.config_files`, split on commas.
  final List<String> configFiles;
  final String? image;
  final List<String> command;

  /// Host ports the container publishes on this machine (not on one
  /// specific other address).
  final List<int> publishedPorts;
}

/// The outcome of [ComfyContainerControl.inspect].
class ContainerLookup {
  const ContainerLookup(this.verdict, {this.info, this.reason});

  final ContainerVerdict verdict;
  final ComfyContainerInfo? info;
  final String? reason;
}

/// The only door through which the app drives the `comfyui` container:
/// inspect, start, stop, logs and one fixed pip repair. Fixed argv, injected
/// runner, no shell, and nothing but a container born from our own compose
/// file is ever touched.
class ComfyContainerControl {
  /// Every verb through [runner]; `docker logs` through [logRunner] when
  /// given.
  ComfyContainerControl({
    required ProcessRunner runner,
    ProcessRunner? logRunner,
    required String home,
    bool Function(String path)? exists,
  }) : _runner = runner,
       _logRunner = logRunner ?? runner,
       _home = home,
       _exists = exists ?? ((p) => File(p).existsSync());

  /// The door on this machine: a `docker` that outlives its timeout is
  /// killed ([KillOnTimeoutProcessRunner]). What `docker logs` prints is
  /// read with the bytes that are not UTF-8 as U+FFFD: a log driver that
  /// keeps raw bytes (`local`, `journald`) and a file name in Latin-1 would
  /// otherwise turn the whole log into «Docker non risponde:
  /// FormatException …» (review control-6). `docker inspect`, whose JSON
  /// is read, stays strict: a reply that is not UTF-8 is no container.
  /// [start] starts the processes (tests hand in a fake).
  factory ComfyContainerControl.onThisMachine({
    required String home,
    ProcessStarter? start,
    bool Function(String path)? exists,
  }) => ComfyContainerControl(
    runner: start == null
        ? const KillOnTimeoutProcessRunner()
        : KillOnTimeoutProcessRunner(start: start),
    logRunner: start == null
        ? const KillOnTimeoutProcessRunner(allowMalformed: true)
        : KillOnTimeoutProcessRunner(start: start, allowMalformed: true),
    home: home,
    exists: exists,
  );

  static const containerName = 'comfyui';
  static final _dockerPaths = dockerCandidates();
  static const _logCap = 512 * 1024;

  static const _notInstalled = 'Docker non è installato';

  /// Why the app does not drive a `comfyui` container that is not ours: what
  /// a refused action says, and the card of ComfyUI in place of its
  /// buttons (spec §8.1).
  static const notOursMessage =
      'Il container comfyui non viene da ~/ai/compose/comfy.yml: '
      'la app non lo comanda.';

  final ProcessRunner _runner;
  final ProcessRunner _logRunner;
  final String _home;
  final bool Function(String path) _exists;

  /// The docker binary, or null when there is none.
  String? get dockerPath {
    for (final p in _dockerPaths) {
      if (_exists(p)) return p;
    }
    return null;
  }

  Future<ContainerLookup> inspect() async {
    final docker = dockerPath;
    if (docker == null) {
      return const ContainerLookup(
        ContainerVerdict.noDocker,
        reason: _notInstalled,
      );
    }
    final ProcessRunResult r;
    try {
      // Only a container: with none of that name, `docker inspect` goes on
      // to an image, a network or a volume called comfyui, prints it and
      // exits 0 (review control-5).
      r = await _runner.run(docker, const [
        'inspect',
        '--type',
        'container',
        '--format',
        '{{json .}}',
        containerName,
      ], timeout: const Duration(seconds: 20));
    } catch (e) {
      return ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: $e',
      );
    }
    if (!r.ok) {
      final err = r.stderr.trim();
      final lower = err.toLowerCase();
      if (lower.contains('no such object') ||
          lower.contains('no such container')) {
        return const ContainerLookup(ContainerVerdict.missing);
      }
      if (lower.contains('permission denied')) {
        return const ContainerLookup(
          ContainerVerdict.dockerUnavailable,
          reason: 'Docker non risponde: permesso negato',
        );
      }
      return ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: err.isEmpty ? 'Docker non risponde' : err.split('\n').first,
      );
    }
    final info = parseInspect(r.stdout);
    if (info == null) {
      return const ContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: risposta illeggibile',
      );
    }
    return ContainerLookup(
      isOurs(info, _home) ? ContainerVerdict.ours : ContainerVerdict.notOurs,
      info: info,
    );
  }

  Future<({bool ok, String message})> start() =>
      _guarded(const ['start', containerName], const Duration(seconds: 20));

  Future<({bool ok, String message})> stop() => _guarded(const [
    'stop',
    '--time',
    '30',
    containerName,
  ], const Duration(seconds: 60));

  /// What the GGUF repair runs inside the container: ComfyUI-GGUF's
  /// requirements into the container's venv, from PyPI, as the start script
  /// installs ComfyUI-Manager's. The card shows it as the line to add to the
  /// script (review ORD-7).
  static const ggufRepairCommand = [
    '/opt/venv/bin/pip',
    'install',
    '-r',
    '/comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt',
  ];

  /// The fixed repair: [ggufRepairCommand] in the container, as the user
  /// that owns its venv.
  Future<({bool ok, String message})> repairGguf() => _guarded(const [
    'exec',
    '--user',
    '1000:1000',
    containerName,
    ...ggufRepairCommand,
  ], const Duration(minutes: 10));

  /// The last 512 KB of the container's log, its two streams in time order
  /// ([inTimeOrder]), without colour codes.
  Future<String> logs() async {
    final docker = dockerPath;
    if (docker == null) return _notInstalled;
    final ProcessRunResult r;
    try {
      r = await _logRunner.run(docker, const [
        'logs',
        '--tail',
        '2000',
        '--timestamps',
        containerName,
      ], timeout: const Duration(seconds: 20));
    } catch (e) {
      return 'Docker non risponde: $e';
    }
    if (!r.ok) {
      final err = r.stderr.trim();
      return 'Docker non risponde: '
          '${err.isEmpty ? 'codice ${r.exitCode}' : err.split('\n').first}';
    }
    var text = stripAnsi(inTimeOrder(r.stdout, r.stderr));
    if (text.length > _logCap) {
      text = text.substring(text.length - _logCap);
      final nl = text.indexOf('\n');
      text = nl < 0 ? '' : text.substring(nl + 1);
    }
    return text;
  }

  Future<({bool ok, String message})> _guarded(
    List<String> args,
    Duration timeout,
  ) async {
    final lookup = await inspect();
    if (lookup.verdict != ContainerVerdict.ours) {
      return (
        ok: false,
        message: lookup.verdict == ContainerVerdict.notOurs
            ? notOursMessage
            : (lookup.reason ?? notOursMessage),
      );
    }
    try {
      final r = await _runner.run(dockerPath!, args, timeout: timeout);
      final out = stripAnsi(r.combined);
      return (ok: r.ok, message: out);
    } catch (e) {
      return (ok: false, message: 'Docker non risponde: $e');
    }
  }

  /// Reads `docker inspect --format '{{json .}}'`; null if it is not that.
  ///
  /// The ports are those `NetworkSettings.Ports` publishes now; a stopped
  /// container publishes none there, and its bindings
  /// (`HostConfig.PortBindings`) are read instead, so the port rule of spec
  /// §8.1 holds for it too. A container its restart policy restarts keeps
  /// `Running` true (moby): [ComfyContainerInfo.restarting], with the exit
  /// code that made it restart.
  static ComfyContainerInfo? parseInspect(String json) {
    final Object? root;
    try {
      root = jsonDecode(json);
    } on FormatException {
      return null;
    }
    if (root is! Map) return null;
    final state = root['State'];
    if (state is! Map) return null;
    final config = root['Config'] is Map ? root['Config'] as Map : const {};
    final labels = config['Labels'] is Map ? config['Labels'] as Map : const {};
    final running = state['Running'] == true;
    final restarting = state['Restarting'] == true;
    final net = root['NetworkSettings'];
    final host = root['HostConfig'];
    var ports = _hostPorts(net is Map ? net['Ports'] : null);
    if (ports.isEmpty) {
      ports = _hostPorts(host is Map ? host['PortBindings'] : null);
    }
    final files = (labels['com.docker.compose.project.config_files'] ?? '')
        .toString()
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final restarts = root['RestartCount'];
    return ComfyContainerInfo(
      running: running,
      status: (state['Status'] ?? '').toString(),
      restarting: restarting,
      restartCount: restarts is num ? restarts.toInt() : null,
      exitCode: running && !restarting
          ? null
          : (state['ExitCode'] as num?)?.toInt(),
      startedAt: DateTime.tryParse((state['StartedAt'] ?? '').toString()),
      service: labels['com.docker.compose.service']?.toString(),
      configFiles: files,
      image: config['Image']?.toString(),
      command: [
        if (config['Cmd'] is List)
          for (final c in config['Cmd'] as List) c.toString(),
      ],
      publishedPorts: ports,
    );
  }

  /// The host ports of a port map (`{"8188/tcp": [{HostIp, HostPort}]}`)
  /// open to this machine: on the loopback or on every interface, never one
  /// specific other address; a binding without a port is none.
  static List<int> _hostPorts(Object? portMap) {
    final ports = <int>[];
    if (portMap is! Map) return ports;
    for (final bindings in portMap.values) {
      if (bindings is! List) continue;
      for (final b in bindings) {
        if (b is! Map) continue;
        final ip = (b['HostIp'] ?? '').toString();
        if (ip != '127.0.0.1' && ip != '0.0.0.0' && ip != '::' && ip != '') {
          continue;
        }
        final port = int.tryParse((b['HostPort'] ?? '').toString());
        if (port != null && !ports.contains(port)) ports.add(port);
      }
    }
    return ports;
  }

  /// Born from `<home>/ai/compose/comfy.yml` as service `comfyui`.
  static bool isOurs(ComfyContainerInfo info, String home) =>
      info.service == containerName &&
      info.configFiles.contains('$home/ai/compose/comfy.yml');

  /// [stdout] and [stderr] of `docker logs --timestamps` as one log, in
  /// time order. Without a TTY Docker keeps the container's two streams
  /// apart and prints the one, then the other: a pip error at the start
  /// and the traceback it causes would sit far apart.
  ///
  /// A stable merge of their lines by the stamp each starts with, read as
  /// a time ([DateTime.tryParse], and the nanoseconds it drops): never
  /// compared as text, since Docker trims the nanoseconds' trailing zeros
  /// («…05.1Z» is before «…05.12Z»). On equal stamps stdout comes first; a
  /// line without a stamp stays after the line before it in its stream, and
  /// one with none before it comes first. The lines keep their stamps, so
  /// the log reads as it did, only in order; every line ends with `\n`.
  static String inTimeOrder(String stdout, String stderr) {
    final out = _stampedRuns(stdout);
    final err = _stampedRuns(stderr);
    final lines = <String>[];
    var i = 0;
    var j = 0;
    while (i < out.length || j < err.length) {
      final takeOut =
          j == err.length || (i < out.length && out[i].at <= err[j].at);
      lines.addAll(takeOut ? out[i++].lines : err[j++].lines);
    }
    return lines.isEmpty ? '' : '${lines.join('\n')}\n';
  }

  /// [text]'s lines in runs: a stamped line and the unstamped ones after
  /// it, at the stamp's time; the unstamped ones before any stamp first.
  static List<({int at, List<String> lines})> _stampedRuns(String text) {
    final lines = text.split('\n');
    if (lines.last.isEmpty) lines.removeLast();
    final runs = <({int at, List<String> lines})>[];
    for (final line in lines) {
      final space = line.indexOf(' ');
      final at = _nanosOf(space < 0 ? line : line.substring(0, space));
      if (at == null && runs.isNotEmpty) {
        runs.last.lines.add(line);
      } else {
        runs.add((at: at ?? _beforeAll, lines: [line]));
      }
    }
    return runs;
  }

  /// Before every stamp: a stream's lines before its first one.
  static const _beforeAll = -(1 << 62);

  /// RFC 3339 as Docker writes it, nanoseconds and all
  /// (`2026-11-24T10:32:05.977384158Z`): the fraction with its trailing
  /// zeros trimmed, or none.
  static final _stamp = RegExp(
    r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.(\d+))?(?:Z|[+-]\d\d:\d\d)$',
  );

  /// When Docker stamped [line] (`docker logs --timestamps`): its first
  /// token read as a time, to the microsecond; null for a line without a
  /// stamp.
  static DateTime? stampOf(String line) {
    final space = line.indexOf(' ');
    final token = space < 0 ? line : line.substring(0, space);
    return _stamp.hasMatch(token) ? DateTime.tryParse(token) : null;
  }

  /// The time [token] stamps, in nanoseconds since the epoch; null when it
  /// is no stamp. [DateTime] keeps microseconds: the three digits after
  /// them come from the text.
  static int? _nanosOf(String token) {
    final m = _stamp.firstMatch(token);
    if (m == null) return null;
    final at = DateTime.tryParse(token);
    if (at == null) return null;
    final fraction = (m.group(1) ?? '').padRight(9, '0');
    return at.microsecondsSinceEpoch * 1000 +
        int.parse(fraction.substring(6, 9));
  }

  static final _ansi = RegExp('\x1B\\[[0-9;?]*[ -/]*[@-~]');

  static String stripAnsi(String text) => text.replaceAll(_ansi, '');
}
