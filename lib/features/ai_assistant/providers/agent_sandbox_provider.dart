import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/agent_sandbox_store.dart';
import '../controllers/ai_chat_controller.dart' show runSandboxProvider;
import '../services/run_sandbox.dart';

/// `~/.brainiac/agent_sandbox.json`: which projects let the agent's `run`
/// use Docker. Replaced in tests.
final agentSandboxStoreProvider = Provider<AgentSandboxStore>(
  (ref) => const AgentSandboxStore(),
);

/// How the `run` sandbox stands for one project (the key is its path):
/// unavailable (bwrap does not start here, only the lexical guard is left),
/// refusing (every `run` in that project is refused, with a reason) or
/// ready. [RunSandbox.ready] probes that project and writes nothing to the
/// sandbox's session memory. Disposed when no panel watches it, so it is
/// asked again each time the panel is shown. Replaced in tests.
///
/// On Linux outside tests a missing [RunSandbox] (HOME unset) means `run` goes
/// unsandboxed: unavailable. Tests and other platforms, where the panel does
/// not apply, count as ready.
final runSandboxReadyProvider = FutureProvider.autoDispose
    .family<SandboxState, String>((ref, projectPath) async {
      final box = ref.watch(runSandboxProvider);
      if (box != null) return box.ready(cwd: projectPath);
      return !Platform.isLinux || Platform.environment['FLUTTER_TEST'] == 'true'
          ? const SandboxReady()
          : const SandboxUnavailable();
    });
