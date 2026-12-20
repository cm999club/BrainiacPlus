import 'dart:io';

import 'process_runner.dart';
import 'qwen_model.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Local model servers the app may start and stop besides DS4, each through
/// its own control script in ~/ai/scripts.
enum LocalServer {
  /// Qwen3.8-27B on llama.cpp, 127.0.0.1:8081.
  qwen('qwenctl', 'Qwen', 'qwen-server.log'),

  /// Rizzo Flow decision engine, 127.0.0.1:8017.
  rizzo('rizzoctl', 'Rizzo Flow', 'rizzo-serve.log');

  const LocalServer(this.script, this.label, this.logFile);
  final String script;
  final String label;

  /// The file its script appends to, under ~/ai/logs (LOG= in the script).
  final String logFile;
}

/// Where Rizzo Flow runs. Measured 2026-10-01, four Italian decisions:
/// R9700 0.14 s (fits next to Qwen, not next to DS4), CPU 7.2 s.
enum DecisionEngineDevice {
  /// R9700 unless DS4 holds it, then CPU — rizzoctl decides.
  auto('Automatico'),
  gpu('GPU'),
  cpu('CPU');

  const DecisionEngineDevice(this.label);
  final String label;

  /// Lenient parse for persisted settings: unknown = [auto].
  static DecisionEngineDevice parse(String? name) => values.firstWhere(
    (d) => d.name == name,
    orElse: () => DecisionEngineDevice.auto,
  );
}

/// Outcome of a start/stop, phrased for the user.
typedef LocalServerResult = ({bool ok, String message});

/// Runs `qwenctl` / `rizzoctl` on behalf of the settings UI.
///
/// Same posture as Ds4ControlService: the executable is a fixed path under
/// $HOME chosen from [LocalServer], the argument is `start` or `stop`, and
/// nothing goes through a shell — there is no string to inject into. The
/// scripts own the policy (one big model per GPU, which device Rizzo uses)
/// and print an Italian line saying what they did; that line is the message.
class LocalServerControl {
  final ProcessRunner _runner;
  final String _home;
  final bool _isLinux;
  final bool Function(String path) _pathExists;

  LocalServerControl({
    ProcessRunner? runner,
    String? home,
    bool? isLinux,
    bool Function(String path)? pathExists,
  }) : _runner = runner ?? const SystemProcessRunner(),
       _home = home ?? (userHomeDir() ?? ''),
       _isLinux = isLinux ?? Platform.isLinux,
       _pathExists = pathExists ?? ((p) => File(p).existsSync());

  String scriptPath(LocalServer server) => '$_home/ai/scripts/${server.script}';

  /// Where [server]'s log lives, for copying the path.
  String logPath(LocalServer server) => '$_home/ai/logs/${server.logFile}';

  /// Whether [server] can be controlled here (Linux + its script present).
  bool isAvailable(LocalServer server) =>
      _isLinux && _pathExists(scriptPath(server));

  /// Starts [server]. The scripts wait until it answers (Qwen loads in
  /// seconds to minutes), so the timeout is generous. [device] only means
  /// something to Rizzo, [qwenModel] only to Qwen; both are fixed enums,
  /// never free text.
  ///
  /// Qwen always gets `QWEN_MODEL` in its environment, `normale` too: a
  /// `QWEN_MODEL` the app inherited (started from a terminal) must not
  /// decide which GGUF loads.
  Future<LocalServerResult> start(
    LocalServer server, {
    DecisionEngineDevice? device,
    QwenModel? qwenModel,
  }) => _exec(
    server,
    ['start', if (server == LocalServer.rizzo && device != null) device.name],
    const Duration(minutes: 4),
    environment: server == LocalServer.qwen
        ? {'QWEN_MODEL': (qwenModel ?? QwenModel.normale).name}
        : null,
  );

  /// The last lines of [server]'s log (`<script> log`), or why not.
  Future<String> tailLog(LocalServer server) async {
    if (!isAvailable(server)) {
      return 'Script ${server.script} non trovato in ~/ai/scripts.';
    }
    try {
      final r = await _runner.run(scriptPath(server), const [
        'log',
      ], timeout: const Duration(seconds: 10));
      final out = r.combined.trim();
      return out.isEmpty ? 'Il log di ${server.label} è ancora vuoto.' : out;
    } on Exception catch (e) {
      return 'Non riesco a leggere il log di ${server.label}: $e';
    }
  }

  Future<LocalServerResult> stop(LocalServer server) =>
      _exec(server, const ['stop'], const Duration(seconds: 30));

  Future<LocalServerResult> _exec(
    LocalServer server,
    List<String> args,
    Duration timeout, {
    Map<String, String>? environment,
  }) async {
    final command = args.first;
    if (!isAvailable(server)) {
      return (
        ok: false,
        message:
            'Script ${server.script} non trovato in ~/ai/scripts: '
            '${server.label} va avviato da terminale.',
      );
    }
    try {
      final r = await _runner.run(
        scriptPath(server),
        args,
        timeout: timeout,
        environment: environment,
      );
      final lines = r.combined
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final last = lines.isEmpty ? '' : lines.last;
      return (
        ok: r.ok,
        message: last.isNotEmpty
            ? last
            : r.ok
            ? '${server.label}: fatto.'
            : '${server.script} $command è uscito con codice ${r.exitCode}.',
      );
    } on Exception {
      return (
        ok: false,
        message:
            '${server.label} ci mette più del solito: controlla con '
            '${server.script} status.',
      );
    }
  }
}
