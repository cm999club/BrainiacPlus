// The engine controller's doors, faked: no test runs ds4ctl, qwenctl,
// systemctl, journalctl or pkexec, or reads /proc. A test that can press a
// start, a stop, a restart or a model pick spreads engineControlOverrides();
// a harness that can build the Motore tab or «Modelli di Ollama» spreads
// engineMachineFakes(), itself or through its own overrides.
import 'dart:async';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_processes.dart';
import 'package:brainiac_plus/core/services/inference_telemetry_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_service_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// ds4ctl, qwenctl, rizzoctl and Ollama's unload, recorded and answered by
/// the test.
class FakeEngineControl implements EngineControl {
  /// What reached a door, in order: 'start ds4', 'stop llamacpp',
  /// 'free stopRizzo', 'free unloadOllama qwen3:32b'.
  final calls = <String>[];

  /// The answer of a call, keyed like [calls]; «Fatto.» when none is set.
  final answers = <String, ({bool ok, String message})>{};

  /// A call that waits until the test completes it, keyed like [calls].
  final holds = <String, Completer<({bool ok, String message})>>{};

  /// What [canControl] answers for DS4 and Qwen: false is a machine without
  /// their scripts.
  bool controllable = true;

  Future<({bool ok, String message})> _door(String call) {
    calls.add(call);
    final hold = holds[call];
    if (hold != null) return hold.future;
    return Future.value(answers[call] ?? (ok: true, message: 'Fatto.'));
  }

  @override
  bool canControl(LocalAiBackend engine) => switch (engine) {
    LocalAiBackend.ds4 || LocalAiBackend.llamacpp => controllable,
    _ => false,
  };

  @override
  Future<({bool ok, String message})> start(
    LocalAiBackend engine, {
    QwenModel? qwenModel,
  }) => _door(
    'start ${engine.name}${qwenModel == null ? '' : ' ${qwenModel.name}'}',
  );

  @override
  Future<({bool ok, String message})> stop(LocalAiBackend engine) =>
      _door('stop ${engine.name}');

  @override
  Future<({bool ok, String message})> free(GpuBlock block) => _door(
    block.action == GpuFreeAction.unloadOllama
        ? 'free ${block.action.name} ${block.ollamaModel ?? ''}'
        : 'free ${block.action.name}',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// `pkexec systemctl … ollama.service` and its journal, recorded and
/// answered by the test.
class FakeOllamaServiceControl implements OllamaServiceControl {
  /// The verbs asked, in order: 'start' | 'stop' | 'restart'.
  final verbs = <String>[];

  /// What every verb answers.
  PackageActionResult answer = const PackageActionResult(
    ok: true,
    message: 'Fatto.',
  );

  /// What the journal says.
  OllamaJournal journalAnswer = const OllamaJournal(text: '');

  /// What systemd says the unit is doing; null: it cannot be read.
  ({String active, String result})? state = (
    active: 'active',
    result: 'success',
  );

  Future<PackageActionResult> _verb(String verb) async {
    verbs.add(verb);
    return answer;
  }

  @override
  Future<PackageActionResult> start() => _verb('start');

  @override
  Future<PackageActionResult> stop() => _verb('stop');

  @override
  Future<PackageActionResult> restart() => _verb('restart');

  @override
  Future<OllamaJournal> journal() async => journalAnswer;

  @override
  Future<({String active, String result})?> serviceState() async => state;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The engine servers' processes as the test says: [running] for the first
/// [goneAfterScans] scans (always, when that is 0), nothing after them.
class FakeEngineProcesses implements EngineProcesses {
  FakeEngineProcesses({this.running = const {}, this.goneAfterScans = 0});

  final Set<LocalAiBackend> running;
  final int goneAfterScans;

  /// How many times [alive] was asked.
  int scans = 0;

  @override
  Future<Set<LocalAiBackend>> alive() async {
    scans++;
    if (goneAfterScans == 0 || scans <= goneAfterScans) return running;
    return const {};
  }
}

/// What the controller and the Ollama sections would read from this
/// machine, faked: the service of Ollama ([ollama]), the processes
/// ([processes]), short waits (200 ms in steps of 5 ms) and the unit of
/// Ollama ([unit]; null leaves it unanswered, a future that never
/// completes). The harness keeps its own `engineControlProvider`, built
/// from its fake ds4ctl and qwenctl services.
List<Override> engineMachineFakes({
  FakeOllamaServiceControl? ollama,
  FakeEngineProcesses? processes,
  OllamaUnit? unit = OllamaUnit.present,
}) => [
  ollamaServiceControlProvider.overrideWithValue(
    ollama ?? FakeOllamaServiceControl(),
  ),
  engineProcessesProvider.overrideWithValue(processes ?? FakeEngineProcesses()),
  engineSettleTimingProvider.overrideWithValue((
    timeout: const Duration(milliseconds: 200),
    poll: const Duration(milliseconds: 5),
  )),
  ollamaUnitProvider.overrideWith((ref) {
    final known = unit;
    if (known == null) return Completer<OllamaUnit>().future;
    return known;
  }),
];

/// Every door the controller reaches, faked: [control] for the scripts,
/// [probe] for the ports (a restart's wait asks it; by default nothing
/// answers and nothing leaves the process), then [engineMachineFakes].
List<Override> engineControlOverrides({
  FakeEngineControl? control,
  EngineProbe? probe,
  FakeOllamaServiceControl? ollama,
  FakeEngineProcesses? processes,
  OllamaUnit? unit = OllamaUnit.present,
}) => [
  engineControlProvider.overrideWithValue(control ?? FakeEngineControl()),
  engineProbeProvider.overrideWithValue(
    probe ??
        EngineProbe(
          getJson: (_) async => null,
          postJson: (_, _) async => false,
          postJsonBody: (_, _) async => null,
          telemetry: InferenceTelemetryService(fetcher: (_) async => ''),
        ),
  ),
  ...engineMachineFakes(ollama: ollama, processes: processes, unit: unit),
];
