import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_params/param_probe.dart';
import '../../../core/services/probe_http.dart';
import '../../ai_assistant/services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import '../../ai_assistant/services/inference_gate.dart';

/// The probe of «Prova sul motore», asking through Dio. Overridable in tests,
/// so no widget test reaches a real engine.
final paramProbeProvider = Provider<ParamProbe>(
  (ref) => ParamProbe(http: DioProbeHttp()),
);

/// The GPU's queue as the probe sees it: the app's one [InferenceGate]. The
/// probe takes its turn like a chat reply does — the background agents wait
/// behind it — and puts it back whatever happens.
final probeGateProvider = Provider<ProbeGate>(
  (ref) => InferenceGateAdapter(ref.watch(inferenceGateProvider)),
);

/// Lends an [InferenceGate] to the probe, which lives in `core` and knows
/// nothing of the agents' queue.
class InferenceGateAdapter implements ProbeGate {
  InferenceGateAdapter(this._gate);

  final InferenceGate _gate;

  @override
  bool get busy => _gate.busy;

  @override
  Future<void> whenIdle({ProbeCancel? cancel}) async {
    // The gate's own cancel is the agents' signal: this one is the probe's.
    final signal = CancellationSignal();
    cancel?.onCancel(signal.cancel);
    try {
      await _gate.whenIdle(signal: signal);
    } on AgentRunCancelled {
      throw const ProbeCancelled();
    }
  }

  @override
  void enter() => _gate.enter();

  @override
  void leave() => _gate.leave();
}
