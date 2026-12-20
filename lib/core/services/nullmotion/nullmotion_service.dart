import 'dart:io';

import 'nullmotion_setup.dart';

/// Una sonda: esegue [exe] con [args] e dà l'output, o null se non c'è o
/// fallisce. Non lancia mai: un eseguibile assente è un null, non un errore.
typedef NullMotionProbe =
    Future<String?> Function(String exe, List<String> args);

/// Avvia lo strumento e dà il processo. Iniettata per i test.
typedef NullMotionStart =
    Future<NullMotionRunning> Function(NullMotionSetup setup);

/// I percorsi di `node` da provare, in ordine. Iniettata per i test.
typedef NullMotionNodeCandidates = Future<List<String>> Function();

/// Lo strumento è partito: l'indirizzo dove aprirlo, e il processo per fermarlo.
class NullMotionRunning {
  final Uri url;
  final Process? process;

  const NullMotionRunning(this.url, {this.process});
}

/// Lo strumento non parte: le ragioni, una per riga, da mostrare all'utente.
class NullMotionRefused {
  final List<String> reasons;

  const NullMotionRefused(this.reasons);
}

/// Il servizio dietro l'hub: dice cosa manca e avvia lo strumento solo se è
/// tutto a posto. Niente installa, niente scarica: quelle restano all'utente.
class NullMotionService {
  final NullMotionSetup setup;
  final NullMotionProbe _probe;
  final NullMotionStart _start;
  final NullMotionNodeCandidates _nodeCandidates;

  NullMotionService({
    required String repoPath,
    int port = NullMotionSetup.defaultPort,
    NullMotionProbe? probe,
    NullMotionStart? start,
    NullMotionNodeCandidates? nodeCandidates,
  }) : setup = NullMotionSetup(repoPath: repoPath, port: port),
       _probe = probe ?? _runProbe,
       _start = start ?? _spawn,
       _nodeCandidates = nodeCandidates ?? _realNodeCandidates;

  /// Cosa manca, una riga per voce, in italiano. Lista vuota = pronto.
  Future<List<String>> missing() async => (await _check()).gaps;

  Future<bool> isReady() async => (await missing()).isEmpty;

  /// Parte solo se [missing] è vuoto. Altrimenti non lancia nulla e dice
  /// perché. Lancia con il `node` che ha passato la sonda.
  Future<Object> start() async {
    final check = await _check();
    if (check.gaps.isNotEmpty) return NullMotionRefused(check.gaps);
    return _start(
      NullMotionSetup(
        repoPath: setup.repoPath,
        port: setup.port,
        node: check.node!,
      ),
    );
  }

  /// Cerca il primo `node` 22+ tra i candidati. Se non c'è, [_Check.gaps]
  /// dice la versione del primo `node` trovato (o nulla).
  Future<_Check> _check() async {
    String? node;
    String? nodeOutput;
    String? firstAnswer;
    for (final candidate in await _nodeCandidates()) {
      final output = await _safe(() => _probe(candidate, const ['--version']));
      if (output == null) continue;
      firstAnswer ??= output;
      final major = NullMotionSetup.nodeMajor(output);
      if (major != null && major >= NullMotionSetup.minNodeMajor) {
        node = candidate;
        nodeOutput = output;
        break;
      }
    }
    final ffmpeg = await _safe(() => _probe('ffmpeg', const ['-version']));
    final repo = File('${setup.repoPath}/package.json').existsSync();
    final gaps = NullMotionSetup.missing(
      nodeVersion: node == null ? firstAnswer : nodeOutput,
      ffmpeg: ffmpeg != null,
      repo: repo,
    );
    return _Check(gaps, node);
  }

  static Future<String?> _safe(Future<String?> Function() probe) async {
    try {
      return await probe();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _runProbe(String exe, List<String> args) async {
    final result = await Process.run(exe, args);
    if (result.exitCode != 0) return null;
    final out = '${result.stdout}'.trim();
    return out.isEmpty ? null : out;
  }

  /// I candidati reali: PATH del processo e le versioni in `~/.nvm`.
  static Future<List<String>> _realNodeCandidates() async {
    final env = Platform.environment;
    final home = env['HOME'] ?? '';
    final pathDirs = (env['PATH'] ?? '').split(':');
    final versions = <String>[];
    try {
      final nvm = Directory('$home/.nvm/versions/node');
      if (home.isNotEmpty && nvm.existsSync()) {
        for (final entry in nvm.listSync()) {
          if (entry is Directory) {
            versions.add(
              entry.uri.pathSegments.where((s) => s.isNotEmpty).last,
            );
          }
        }
      }
    } catch (_) {
      // Niente nvm leggibile: restano il PATH e i prefissi di sistema.
    }
    return NullMotionSetup.nodeCandidates(
      pathDirs: pathDirs,
      nvmVersions: versions,
      home: home,
    );
  }

  static Future<NullMotionRunning> _spawn(NullMotionSetup setup) async {
    // Con il percorso assoluto di node, anche i processi che lo lanciano
    // (il server stesso) lo trovano: la sua cartella va in testa al PATH.
    final pathEnv = Platform.environment['PATH'] ?? '';
    final nodeDir = setup.node.contains('/')
        ? File(setup.node).parent.path
        : null;
    final process = await Process.start(
      setup.command.first,
      setup.command.sublist(1),
      workingDirectory: setup.repoPath,
      environment: {
        ...setup.environment,
        'PATH': nodeDir == null ? pathEnv : '$nodeDir:$pathEnv',
      },
    );
    return NullMotionRunning(setup.url, process: process);
  }
}

/// Il risultato del controllo: cosa manca, e il `node` scelto (null se manca).
class _Check {
  final List<String> gaps;
  final String? node;

  const _Check(this.gaps, this.node);
}
