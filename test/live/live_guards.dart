/// The guards of the live checks that use the GPU (test/live/): what they ask
/// the machine goes through seams, so [live_guards_test.dart] runs them in the
/// gate without an engine.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart' show fail;

/// Whether a live check of the agent runs (`project_agent_drive_test`): it
/// holds the GPU for minutes.
Future<bool> agentRunning() async {
  final found = await Process.run('pgrep', [
    '-f',
    '[p]roject_agent_drive_test',
  ]);
  return found.exitCode == 0;
}

/// No live check of the agent is running. Fails, never waits.
Future<void> requireNoAgentRun({
  Future<bool> Function() running = agentRunning,
}) async {
  if (await running()) {
    fail(
      'a live check of the agent is running (project_agent_drive_test): '
      'the GPU is not free',
    );
  }
}

/// No slot of llama-server is processing. A Qwen that does not answer has no
/// slots to look at: Ollama and DS4 are checked on a GPU Qwen does not hold
/// (DS4 needs it stopped), so its being down is not a failure here. Fails,
/// never waits.
Future<void> requireQwenIdle({
  required Future<bool> Function() answers,
  required Future<Object?> Function() slots,
}) async {
  if (!await answers()) return;
  final list = await slots();
  if (list is List && list.any((s) => s is Map && s['is_processing'] == true)) {
    fail('a slot of llama-server is processing: the GPU is not free');
  }
}

/// [bytes] in GiB, one decimal: «31.7».
String _gib(int bytes) => (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

/// The GPU holds less than [limit] bytes: no engine and no model is loaded
/// on it (the desktop alone takes well under a gigabyte). A GPU whose
/// [used] VRAM cannot be read is not known to be free. Fails, never waits,
/// never frees anything.
Future<void> requireVramUnder(
  int limit, {
  required Future<int?> Function() used,
}) async {
  final bytes = await used();
  if (bytes == null) {
    fail('the VRAM in use cannot be read: the GPU is not known to be free');
  }
  if (bytes >= limit) {
    fail(
      'the GPU holds ${_gib(bytes)} GiB, the limit is ${_gib(limit)}: the '
      'GPU is not free (an engine is loaded, or ComfyUI keeps a model: its '
      'card has «Libera la VRAM»)',
    );
  }
}

/// ComfyUI answers, with no job running or waiting in its [queue]: a job of
/// the browser would share the GPU. Fails, never waits.
Future<void> requireComfyIdle({
  required Future<({int running, int pending})?> Function() queue,
}) async {
  final jobs = await queue();
  if (jobs == null) {
    fail(
      'ComfyUI does not answer: start it first (the card\'s «Avvia», or '
      '`docker start comfyui`)',
    );
  }
  if (jobs.running + jobs.pending > 0) {
    fail(
      'ComfyUI has ${jobs.running} job(s) running and ${jobs.pending} '
      'waiting: the GPU is not free',
    );
  }
}
