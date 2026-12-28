import 'dart:io';

import '../../image_engine/io/comfy_container.dart'
    show ComfyContainerControl, ComfyContainerInfo, ContainerVerdict;
import '../../services/process_runner.dart';
import 'package:brainiac_plus/core/platform/docker_locator.dart';

/// What `docker inspect openwa-personale` says, for the WhatsApp card.
class OpenWaContainerLookup {
  const OpenWaContainerLookup(this.verdict, {this.info, this.reason});

  final ContainerVerdict verdict;
  final ComfyContainerInfo? info;
  final String? reason;

  bool get running => info?.running ?? false;
}

/// The only door through which the app drives the personal OpenWA
/// container: inspect, start and stop, with fixed argv, no shell, the
/// docker of the system (`/usr/bin/docker` or `/usr/local/bin/docker`),
/// and only the container born from `~/ai/compose/whatsapp.yml` as service
/// `openwa-personale`. another project's `openwa-api` is never touched: another
/// name, another compose file.
class OpenWaContainerControl {
  OpenWaContainerControl({
    required ProcessRunner runner,
    required String home,
    bool Function(String path)? exists,
  }) : _runner = runner,
       _home = home,
       _exists = exists ?? ((p) => File(p).existsSync());

  factory OpenWaContainerControl.onThisMachine({required String home}) =>
      OpenWaContainerControl(
        runner: const KillOnTimeoutProcessRunner(),
        home: home,
      );

  static const containerName = 'openwa-personale';
  static final _dockerPaths = dockerCandidates();

  /// The command that creates the container the first time.
  static const createCommand =
      'docker compose -f ~/ai/compose/whatsapp.yml up -d';

  static const notOursMessage =
      'Il container openwa-personale non viene da '
      '~/ai/compose/whatsapp.yml: la app non lo comanda.';

  final ProcessRunner _runner;
  final String _home;
  final bool Function(String path) _exists;

  String? get dockerPath {
    for (final p in _dockerPaths) {
      if (_exists(p)) return p;
    }
    return null;
  }

  /// Born from `<home>/ai/compose/whatsapp.yml` as service
  /// `openwa-personale`.
  static bool isOurs(ComfyContainerInfo info, String home) =>
      info.service == containerName &&
      // On Windows Docker writes the path with its own separators.
      info.configFiles
          .map((f) => f.replaceAll(r'\', '/'))
          .contains('${home.replaceAll(r'\', '/')}/ai/compose/whatsapp.yml');

  Future<OpenWaContainerLookup> inspect() async {
    final docker = dockerPath;
    if (docker == null) {
      return const OpenWaContainerLookup(
        ContainerVerdict.noDocker,
        reason: 'Docker non è installato',
      );
    }
    final ProcessRunResult r;
    try {
      r = await _runner.run(docker, const [
        'inspect',
        '--type',
        'container',
        '--format',
        '{{json .}}',
        containerName,
      ], timeout: const Duration(seconds: 20));
    } catch (e) {
      return OpenWaContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: $e',
      );
    }
    if (!r.ok) {
      final err = r.stderr.trim();
      final lower = err.toLowerCase();
      if (lower.contains('no such object') ||
          lower.contains('no such container')) {
        return const OpenWaContainerLookup(ContainerVerdict.missing);
      }
      return OpenWaContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: lower.contains('permission denied')
            ? 'Docker non risponde: permesso negato'
            : (err.isEmpty ? 'Docker non risponde' : err.split('\n').first),
      );
    }
    final info = ComfyContainerControl.parseInspect(r.stdout);
    if (info == null) {
      return const OpenWaContainerLookup(
        ContainerVerdict.dockerUnavailable,
        reason: 'Docker non risponde: risposta illeggibile',
      );
    }
    return OpenWaContainerLookup(
      isOurs(info, _home) ? ContainerVerdict.ours : ContainerVerdict.notOurs,
      info: info,
    );
  }

  Future<({bool ok, String message})> start() =>
      _guarded(const ['start', containerName], const Duration(seconds: 30));

  Future<({bool ok, String message})> stop() => _guarded(const [
    'stop',
    '--time',
    '30',
    containerName,
  ], const Duration(seconds: 60));

  /// The last [lines] lines OpenWA wrote, for «Dettagli» under the card:
  /// `docker logs --tail N openwa-personale`, only for our container. Shown
  /// to the person on request, never sent to a model.
  Future<({bool ok, String message})> logs({int lines = 80}) => _guarded([
    'logs',
    '--tail',
    '${lines.clamp(1, 500)}',
    containerName,
  ], const Duration(seconds: 20));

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
      return (ok: r.ok, message: ComfyContainerControl.stripAnsi(r.combined));
    } catch (e) {
      return (ok: false, message: 'Docker non risponde: $e');
    }
  }
}
