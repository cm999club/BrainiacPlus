import 'dart:convert';
import 'dart:io';

import 'process_runner.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The subcommands the app is allowed to hand to `ds4ctl`.
///
/// Kept as an enum (never a free string) so no caller — or user input — can
/// widen the set of things we run. The DeepSeek DS4 server is on-demand
/// (`~/ai/scripts/ds4ctl`, loopback :8000); this service is the app's only
/// door to starting/stopping it and reading its log.
enum Ds4Command { start, stop, log }

/// Outcome of a lifecycle action, for surfacing a message to the user.
class Ds4ActionResult {
  final bool ok;
  final String message;
  const Ds4ActionResult({required this.ok, required this.message});
}

/// Runs `ds4ctl` safely on behalf of the UI.
///
/// Security posture (see also commit 618aa18): the executable is a fixed path
/// under `$HOME`, the argument is one of a fixed [Ds4Command] set, and
/// execution goes through [ProcessRunner] with `runInShell: false` — so there
/// is no shell string to inject into. Everything is Linux-only and degrades
/// gracefully (never throws to the UI) when the script is missing or the
/// platform is unsupported.
class Ds4ControlService {
  final ProcessRunner _runner;
  final String _home;

  /// Linux, or a Mac: `ds4ctl` is a script for both.
  final bool _isLinux;
  final bool Function(String path) _pathExists;

  /// Asks :8000 which models it serves. Null = nothing answers there.
  /// Injectable so tests never touch a real port.
  final Future<List<String>?> Function() _probeModels;

  /// Who else holds the R9700, as the advice to free it, or null. ds4 needs
  /// ~33 GB of the card's 34: next to Qwen (llama.cpp :8081, ~26 GB) or Rizzo
  /// Flow on the GPU (:8017, ~5.6 GB) its model arena fails with out of
  /// memory after minutes of loading. Injectable like [_probeModels].
  final Future<String?> Function() _gpuHolder;

  /// `GET :8000/v1/models`, the whole reply; null when nothing answers.
  final Future<Object?> Function() _modelsJson;

  Ds4ControlService({
    ProcessRunner? runner,
    String? home,
    bool? isLinux,
    bool Function(String path)? pathExists,
    Future<List<String>?> Function()? probeModels,
    Future<String?> Function()? gpuHolder,
    Future<Object?> Function()? modelsJson,
  }) : _probeModels = probeModels ?? (() => _probeModelsAt(8000)),
       _modelsJson =
           modelsJson ?? (() => _getJson('http://127.0.0.1:8000/v1/models')),
       _gpuHolder = gpuHolder ?? _probeGpuHolders,
       _runner = runner ?? const SystemProcessRunner(),
       _home = home ?? (userHomeDir() ?? ''),
       _isLinux = isLinux ?? (Platform.isLinux || Platform.isMacOS),
       _pathExists = pathExists ?? ((p) => File(p).existsSync());

  /// Fixed location of the control script.
  String get scriptPath => '$_home/ai/scripts/ds4ctl';

  /// Fixed location of the server log, shown in the log viewer.
  String get logFilePath => '$_home/ai/logs/ds4-server.log';

  /// DS4's `gguf/` folder, where `download_model.sh` puts the models and
  /// where `DS4_MODEL` looks.
  String get modelsDir => '$_home/ai/ds4/gguf';

  /// The `ds4-server` binary `ds4-server.sh` runs (its `DS4_DIR` default):
  /// which model families it loads is read off it.
  String get binaryPath => '$_home/ai/ds4/ds4-server';

  /// The model `ds4-server` holds, from `/v1/models`: its id
  /// (`glm-5.3-flash`) and name (`GLM 5.3 Flash`). Null while nothing
  /// answers on :8000, or when what answers is not DS4.
  Future<({String id, String? name})?> loadedModel() async {
    final json = await _modelsJson();
    final data = json is Map ? json['data'] : null;
    if (data is! List || data.isEmpty) return null;
    final first = data.first;
    if (first is! Map || first['id'] == null) return null;
    final id = first['id'].toString();
    if (!isDs4Model(id)) return null;
    final name = first['name']?.toString().trim();
    return (id: id, name: name == null || name.isEmpty ? null : name);
  }

  /// Whether lifecycle control can work here at all (Linux or macOS, script present).
  bool get isAvailable => _isLinux && _pathExists(scriptPath);

  /// Why control is unavailable, phrased for the user; null when available.
  String? get unavailableReason {
    if (!_isLinux) return 'Il controllo di DS4 funziona solo su Linux e Mac.';
    if (!_pathExists(scriptPath)) {
      return 'Script di controllo non trovato in $scriptPath: avvia DS4 '
          'da terminale, o ripristina la cartella ~/ai.';
    }
    return null;
  }

  String _sub(Ds4Command c) => switch (c) {
    Ds4Command.start => 'start',
    Ds4Command.stop => 'stop',
    Ds4Command.log => 'log',
  };

  Future<ProcessRunResult?> _exec(
    Ds4Command c, {
    required Duration timeout,
    Map<String, String>? environment,
  }) {
    if (!isAvailable) return Future.value(null);
    return _runner.run(
      scriptPath,
      [_sub(c)],
      timeout: timeout,
      environment: environment,
    );
  }

  /// The models a server on 127.0.0.1:[port] advertises, or null when the
  /// port is free (or answers something that is not an OpenAI model list).
  static Future<List<String>?> _probeModelsAt(int port) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:$port/v1/models'),
      );
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return const [];
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      final data = json is Map ? json['data'] : null;
      if (data is! List) return const [];
      return [
        for (final m in data)
          if (m is Map && m['id'] != null) m['id'].toString(),
      ];
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// The servers that share the R9700 with ds4, checked in turn.
  static Future<String?> _probeGpuHolders() async {
    final qwen = await _probeModelsAt(8081);
    if (qwen != null && qwen.isNotEmpty) {
      return 'Qwen (llama.cpp) sta usando la GPU: ~/ai/scripts/qwenctl stop';
    }
    final rizzo = await _getJson('http://127.0.0.1:8017/health');
    final model = rizzo is Map ? rizzo['model'] : null;
    if (model is Map && model['device'] == 'gpu') {
      return 'Rizzo Flow sta usando la GPU: ~/ai/scripts/rizzoctl stop '
          '(poi RIZZO_DEVICE=cpu ~/ai/scripts/rizzoctl start per tenerlo '
          'sulla CPU accanto a DS4)';
    }
    return null;
  }

  static Future<Object?> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Whether a model id is one ds4 serves (DeepSeek, GLM, Qwen Flash Next and
  /// Qwen4-35B).
  static bool isDs4Model(String id) {
    final lower = id.toLowerCase();
    return lower.contains('deepseek') ||
        lower.contains('glm') ||
        lower.contains('flash-next') ||
        lower.contains('qwen4');
  }

  /// Start the DS4 server. `ds4ctl start` blocks until the server answers its
  /// health probe (the script waits up to ~3 minutes), so the timeout is
  /// generous; callers should show a "starting" state meanwhile.
  ///
  /// [model] is the GGUF chosen in the engine card's menu, a file in DS4's
  /// `gguf/` folder: it reaches `ds4ctl` as `DS4_MODEL=gguf/<file>`, which
  /// `ds4-server.sh` turns into `-m`. Only the file name passes, never a
  /// path. Without one, DS4 loads `ds4flash.gguf`, as before.
  Future<Ds4ActionResult> start({String? model}) async {
    final reason = unavailableReason;
    if (reason != null) return Ds4ActionResult(ok: false, message: reason);
    // `ds4ctl start` calls anything that answers on :8000 «already running».
    // With another server there (llama.cpp, vLLM…) the app said «DS4
    // started» and you ended up talking to a different model.
    final onPort = await _probeModels();
    if (onPort != null && onPort.isNotEmpty && !onPort.any(isDs4Model)) {
      return Ds4ActionResult(
        ok: false,
        message:
            'La porta 8000 è occupata da un altro server '
            '(${onPort.take(3).join(', ')}). Fermalo prima di avviare DS4.',
      );
    }
    final holder = await _gpuHolder();
    if (holder != null) {
      return Ds4ActionResult(
        ok: false,
        message: 'DS4 non ci starebbe nella GPU. $holder',
      );
    }
    try {
      final file = model?.trim().split('/').last ?? '';
      final r = await _exec(
        Ds4Command.start,
        timeout: const Duration(minutes: 4),
        environment: file.isEmpty ? null : {'DS4_MODEL': 'gguf/$file'},
      );
      if (r == null) {
        return const Ds4ActionResult(
          ok: false,
          message: 'Controllo di DS4 non disponibile.',
        );
      }
      return Ds4ActionResult(
        ok: r.exitCode == 0,
        message: r.exitCode == 0
            ? 'DS4 avviato.'
            : 'ds4ctl start è uscito con codice ${r.exitCode}: guarda il log.',
      );
    } on Exception {
      // Most likely a timeout: the server can still be coming up. Point the
      // user at the log rather than claiming failure.
      return const Ds4ActionResult(
        ok: false,
        message: 'DS4 ci mette più del solito ad avviarsi: guarda il log.',
      );
    }
  }

  /// Stop the DS4 server. `ds4ctl stop` returns once ds4-server has exited
  /// (it writes its KV cache, then lets go of the GPU: up to 60 s), so a
  /// restart never loads the new model beside the old one; this waits a
  /// little longer than the script.
  Future<Ds4ActionResult> stop() async {
    final reason = unavailableReason;
    if (reason != null) return Ds4ActionResult(ok: false, message: reason);
    try {
      final r = await _exec(
        Ds4Command.stop,
        timeout: const Duration(seconds: 90),
      );
      if (r == null) {
        return const Ds4ActionResult(
          ok: false,
          message: 'Controllo di DS4 non disponibile.',
        );
      }
      return Ds4ActionResult(
        ok: r.exitCode == 0,
        message: r.exitCode == 0
            ? 'DS4 fermato.'
            : 'ds4ctl stop è uscito con codice ${r.exitCode}.',
      );
    } on Exception {
      return const Ds4ActionResult(
        ok: false,
        message: 'Non riesco a fermare DS4.',
      );
    }
  }

  /// Read the tail of the server log via `ds4ctl log`. Returns human-readable
  /// guidance instead of throwing when control is unavailable.
  Future<String> tailLog() async {
    final reason = unavailableReason;
    if (reason != null) return reason;
    try {
      final r = await _exec(
        Ds4Command.log,
        timeout: const Duration(seconds: 15),
      );
      if (r == null) return 'Controllo di DS4 non disponibile.';
      final out = r.combined;
      return out.isEmpty ? 'Il log è ancora vuoto.\nFile: $logFilePath' : out;
    } on Exception catch (e) {
      return 'Non riesco a leggere il log: $e';
    }
  }
}
