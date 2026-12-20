import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../process_runner.dart';
import 'github_app_token.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// How a [GhClient] or a [GhPublisher] runs `gh`: an argument list, never a
/// line of shell. Tests hand it a recorder.
typedef GhRunner = Future<ProcessRunResult> Function(List<String> args);

/// What every `gh` call adds to the environment: no prompt (a prompt would
/// wait forever on a closed stdin), no update notice, no colour codes in
/// the output we parse. `GIT_TERMINAL_PROMPT=0` reaches the `git push`
/// that `gh repo create --push` starts: without a credential helper it
/// fails at once instead of asking for a username nobody can type.
const Map<String, String> kGhEnvironment = {
  'GH_PROMPT_DISABLED': '1',
  'GIT_TERMINAL_PROMPT': '0',
  'GH_NO_UPDATE_NOTIFIER': '1',
  'NO_COLOR': '1',
};

/// Runs `gh` (or another [executable]: `git push`, see `runPublisherGit`)
/// with [args] (no shell), stdin closed at once, both streams
/// read as they come, decoded as UTF-8 with malformed bytes as U+FFFD.
///
/// At [timeout] the process is killed (SIGKILL) and the result is exit 124
/// «timeout», without waiting for the streams: a child `gh` left behind can
/// keep the pipes open. A missing executable is exit 127.
///
/// [workingDirectory] is where `gh` runs: `gh repo create --source` and the
/// repo-less commands read the folder they are started in.
///
/// [stdinText], when given, is written to stdin (UTF-8) before it closes:
/// how a secret reaches `gh secret set` without ever being an argument,
/// which every process of the user could read.
///
/// [includeParentEnvironment] false: [environment] is the whole of it (a
/// git of [SafeGit], whose environment is built in full).
///
/// [githubAppHome] is where the BrainiacPlus GitHub App keeps its token
/// ([withGithubAppToken]): when there is a live one, `GH_TOKEN` joins the
/// environment, also of a SafeGit `git push` (its one credential helper is
/// `gh auth git-credential`, which reads it). Null means `$HOME`, except
/// under `flutter test`, where no token is read unless a test names a home.
Future<ProcessRunResult> runGhProcess(
  List<String> args, {
  String executable = 'gh',
  Duration timeout = const Duration(seconds: 20),
  String? workingDirectory,
  Map<String, String> environment = kGhEnvironment,
  String? stdinText,
  bool includeParentEnvironment = true,
  String? githubAppHome,
}) async {
  final home =
      githubAppHome ??
      (Platform.environment['FLUTTER_TEST'] == 'true' ? null : userHomeDir());
  final Process process;
  try {
    process = await Process.start(
      executable,
      args,
      environment: withGithubAppToken(environment, home: home),
      includeParentEnvironment: includeParentEnvironment,
      workingDirectory: workingDirectory,
      runInShell: false,
    );
  } on ProcessException catch (e) {
    return ProcessRunResult.failed(e.message, exitCode: 127);
  }
  if (stdinText != null) {
    // A process that died before reading makes the write fail: the exit
    // code says what happened, the broken pipe adds nothing.
    try {
      process.stdin.add(utf8.encode(stdinText));
    } catch (_) {}
  }
  unawaited(process.stdin.close().catchError((_) {}));
  // Malformed bytes (a Latin-1 path in git's stderr) become U+FFFD: a
  // strict decoder would throw out of `await out` past every caller.
  const decoder = Utf8Decoder(allowMalformed: true);
  final out = process.stdout.transform(decoder).join();
  final err = process.stderr.transform(decoder).join();
  final int code;
  try {
    code = await process.exitCode.timeout(timeout);
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    unawaited(out.then((_) {}, onError: (_) {}));
    unawaited(err.then((_) {}, onError: (_) {}));
    return const ProcessRunResult.failed('timeout', exitCode: 124);
  }
  return ProcessRunResult(exitCode: code, stdout: await out, stderr: await err);
}
