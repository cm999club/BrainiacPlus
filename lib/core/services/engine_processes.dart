import 'dart:isolate';

import 'ds4_binary_info.dart';
import 'local_ai_presets.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Which engine servers live as processes right now, whether or not their
/// port answers.
///
/// A DS4 that loads or saves its KV cache, or a Qwen still alive after
/// `qwenctl stop`, keeps the GPU with its port closed: the port alone says
/// «spento» while the VRAM is taken. The engine controller reads this to
/// keep DS4 and Qwen apart and to wait for the old server before a restart.
class EngineProcesses {
  EngineProcesses({Future<List<String>> Function()? exeTargets, String? home})
    : _exeTargets = exeTargets ?? _scanInIsolate,
      _home = home ?? userHomeDir() ?? '';

  /// The executables of the visible processes
  /// ([Ds4BinaryReader.runningExeTargets], Linux only), read off the UI
  /// isolate: the scan walks every process of the machine.
  static Future<List<String>> _scanInIsolate() =>
      Isolate.run(Ds4BinaryReader.runningExeTargets);

  final Future<List<String>> Function() _exeTargets;
  final String _home;

  static const _deleted = ' (deleted)';

  /// The engines whose server process lives: one scan of the processes per
  /// call, for both engines.
  ///
  /// - DS4: a binary named `ds4-server`, wherever its build lives
  ///   (`ds4-server.sh` runs `$DS4_DIR/ds4-server`, and `DS4_DIR` moves:
  ///   `~/ai/ds4-next` is being tried).
  /// - Qwen: a `llama-server` of the official llama.cpp releases qwenctl
  ///   runs since 2026-12-08 (`~/ai/llama.cpp/<release>/…/llama-server`;
  ///   `current` is a link, and the process shows its target), or of a ROCm
  ///   runtime of Rizzo Flow, qwenctl's reserve
  ///   (`~/ai/rizzo-flow/runtimes/<…-rocm>/…/llama-server`), whatever its
  ///   version. Without the first, a stop of today's Qwen looked done while
  ///   it still held 24 GB, and DS4 could start beside it.
  ///   Rizzo Flow's own server runs the vulkan or cpu runtime
  ///   (`~/ai/scripts/rizzoctl`), so it never counts as Qwen. qwenctl's stop
  ///   says «fermato» within 10 s even while llama-server lives
  ///   (2026-11-21), so the app watches the process itself.
  /// - Ollama and Personalizzato never: one is systemd's, the other may not
  ///   even be on this machine.
  ///
  /// A scan that fails says nothing is alive: the port checks of the
  /// scripts still stand.
  Future<Set<LocalAiBackend>> alive() async {
    final List<String> targets;
    try {
      targets = await _exeTargets();
    } catch (_) {
      return const {};
    }
    final runtimes = '$_home/ai/rizzo-flow/runtimes/';
    final releases = '$_home/ai/llama.cpp/';
    final out = <LocalAiBackend>{};
    for (final raw in targets) {
      // Linux names a binary replaced under its process «<path> (deleted)».
      final target = raw.endsWith(_deleted)
          ? raw.substring(0, raw.length - _deleted.length)
          : raw;
      if (target.split('/').last == 'ds4-server') {
        out.add(LocalAiBackend.ds4);
      }
      if (target.endsWith('/llama-server') && target.startsWith(runtimes)) {
        final runtime = target.substring(runtimes.length).split('/').first;
        if (runtime.endsWith('-rocm')) out.add(LocalAiBackend.llamacpp);
      }
      if (target.endsWith('/llama-server') && target.startsWith(releases)) {
        out.add(LocalAiBackend.llamacpp);
      }
    }
    return out;
  }
}
