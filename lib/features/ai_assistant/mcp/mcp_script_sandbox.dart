import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mcp_script_prelude.dart';
import 'mcp_script_tool.dart';

/// One call a script makes, answered by whoever runs the script: in the app,
/// the executor's own MCP path, with every gate a direct call has.
typedef ScriptToolCall =
    Future<({bool ok, String text})> Function(
      String toolName,
      Map<String, dynamic> arguments,
    );

/// How one script ended.
class ScriptRun {
  const ScriptRun({
    required this.ok,
    required this.output,
    this.error = '',
    this.reason = '',
    this.calls = 0,
    this.failedCalls = 0,
  });

  /// The script ran to its end without an uncaught exception.
  final bool ok;

  /// What the script printed.
  final String output;

  /// Why it did not end well: the traceback, the time limit, a sandbox that
  /// would not start. Empty when [ok].
  final String error;

  /// The exception in one line («AttributeError: …»), without where it
  /// happened: what the person reads, and what tells two failures apart.
  /// Empty when [error] is not a traceback.
  final String reason;

  /// Tool calls the script made, and how many of them failed or were
  /// refused (a refused one is a failure the script saw as ToolError).
  final int calls;
  final int failedCalls;
}

/// Where a script runs. An interface so the executor's tests can answer
/// without a sandbox; the app's is [BwrapPythonSandbox].
abstract interface class ScriptSandbox {
  Future<ScriptRun> run(
    String code,
    List<ScriptFunction> functions,
    ScriptToolCall call,
  );
}

/// Python 3 inside bubblewrap (spec 2026-11-03, «La sandbox»): no network,
/// no home, no project, `/usr` read-only and an empty `/tmp`. The only way
/// out is the bridge on stdin/stdout, and every message on it is a tool call
/// the executor judges like any other.
class BwrapPythonSandbox implements ScriptSandbox {
  BwrapPythonSandbox({
    this.bwrap = '/usr/bin/bwrap',
    this.python = '/usr/bin/python3',
    this.timeout = const Duration(seconds: 120),
    this.maxCalls = 30,
  });

  final String bwrap;

  /// Must live under /usr: that is the only part of the system the sandbox
  /// binds.
  final String python;

  /// The script's own time. The time spent inside tool calls does not
  /// count: a call to an untrusted server waits for the person to answer.
  final Duration timeout;

  /// Calls past this one fail with ToolError instead of reaching a server.
  final int maxCalls;

  /// Whether this machine can run a sandbox at all. Checked once, when a
  /// runner is built: without it the tool is not offered.
  static bool availableAt({
    String bwrap = '/usr/bin/bwrap',
    String python = '/usr/bin/python3',
  }) =>
      python.startsWith('/usr/') &&
      File(bwrap).existsSync() &&
      File(python).existsSync();

  /// The bubblewrap command line for a box mounted from [boxDir].
  List<String> argumentsFor(String boxDir) => [
    '--unshare-all',
    '--die-with-parent',
    '--new-session',
    '--clearenv',
    '--setenv',
    'PATH',
    '/usr/bin',
    '--ro-bind',
    '/usr',
    '/usr',
    '--symlink',
    'usr/lib',
    '/lib',
    '--symlink',
    'usr/lib64',
    '/lib64',
    '--symlink',
    'usr/bin',
    '/bin',
    '--proc',
    '/proc',
    '--dev',
    '/dev',
    '--tmpfs',
    '/tmp',
    '--ro-bind',
    boxDir,
    '/box',
    '--chdir',
    '/tmp',
    python,
    '-I',
    '/box/prelude.py',
  ];

  @override
  Future<ScriptRun> run(
    String code,
    List<ScriptFunction> functions,
    ScriptToolCall call,
  ) async {
    final box = await Directory.systemTemp.createTemp('brainiac_mcp_script_');
    Process? process;
    var calls = 0;
    var failed = 0;
    try {
      await File('${box.path}/prelude.py').writeAsString(mcpScriptPrelude);
      await File('${box.path}/script.py').writeAsString(code);
      await File(
        '${box.path}/tools.json',
      ).writeAsString(jsonEncode([for (final f in functions) f.toJson()]));

      final started = await Process.start(bwrap, argumentsFor(box.path));
      process = started;
      // A script that dies while an answer is on its way breaks the pipe:
      // that error is the loop's to report, not the zone's.
      unawaited(started.stdin.done.catchError((_) {}));
      final stderr = StringBuffer();
      final stderrDone = started.stderr
          .transform(utf8.decoder)
          .listen(stderr.write)
          .asFuture<void>()
          .catchError((_) {});
      final lines = StreamIterator(
        started.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      final clock = Stopwatch()..start();

      ScriptRun broken(String why) => ScriptRun(
        ok: false,
        output: '',
        error: why,
        calls: calls,
        failedCalls: failed,
      );

      while (true) {
        final left = timeout - clock.elapsed;
        final bool more;
        try {
          more = left <= Duration.zero
              ? throw TimeoutException(null)
              : await lines.moveNext().timeout(left);
        } on TimeoutException {
          return broken(
            'Script stopped: it ran longer than ${timeout.inSeconds} s '
            '(time spent in tool calls is not counted).',
          );
        }
        if (!more) {
          await stderrDone.timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          final why = stderr.toString().trim();
          return broken(
            'The script sandbox ended without an answer'
            '${why.isEmpty ? '.' : ': $why'}',
          );
        }

        final Object? message;
        try {
          message = jsonDecode(lines.current);
        } catch (_) {
          return broken('The script sandbox sent a line that is not JSON.');
        }
        if (message is! Map) {
          return broken('The script sandbox sent a line that is not JSON.');
        }

        switch (message['t']) {
          case 'end':
            return ScriptRun(
              ok: message['ok'] == true,
              output: '${message['out'] ?? ''}',
              error: '${message['err'] ?? ''}',
              reason: '${message['why'] ?? ''}',
              calls: calls,
              failedCalls: failed,
            );
          case 'call':
            calls++;
            final ({bool ok, String text}) answer;
            if (calls > maxCalls) {
              answer = (
                ok: false,
                text:
                    'Call limit reached: a script makes at most $maxCalls '
                    'tool calls.',
              );
            } else {
              final args = message['args'];
              clock.stop();
              try {
                answer = await call(
                  '${message['name']}',
                  args is Map
                      ? args.cast<String, dynamic>()
                      : const <String, dynamic>{},
                );
              } finally {
                clock.start();
              }
            }
            if (!answer.ok) failed++;
            try {
              started.stdin.add(
                utf8.encode(
                  '${jsonEncode({'id': message['id'], 'ok': answer.ok, 'text': answer.text})}\n',
                ),
              );
              await started.stdin.flush();
            } catch (_) {
              // The script died while the call was out: the loop reads the
              // end of its output next and says so.
            }
          default:
            return broken('The script sandbox sent an unknown message.');
        }
      }
    } on ProcessException catch (e) {
      return ScriptRun(
        ok: false,
        output: '',
        error: 'The script sandbox could not start: ${e.message}',
        calls: calls,
        failedCalls: failed,
      );
    } finally {
      process?.kill(ProcessSignal.sigkill);
      try {
        await box.delete(recursive: true);
      } catch (_) {}
    }
  }
}
