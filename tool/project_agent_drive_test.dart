// BrainiacPlus's own agent, headless, on a project: the run the chat makes
// in Agent mode, driven from a terminal, so that another agent (or a person)
// can develop a project through BrainiacPlus, and so that the app's agent is
// tested end to end on real work.
//
// It lives in tool/, so the gate never runs it, and it runs nothing unless a
// task is named (DRIVE_PROMPT, DRIVE_PROMPT_FILE or DRIVE_RESUME):
//
//   DRIVE_PROJECT=/abs/project DRIVE_OUT=/abs/out \
//   DRIVE_PROMPT='aggiungi …' flutter test tool/project_agent_drive_test.dart
//
//   DRIVE_OUT=/abs/out DRIVE_RESUME=1 \
//     flutter test tool/project_agent_drive_test.dart
//
// The environment:
//   DRIVE_PROJECT      the project, an absolute path (on a resume: optional,
//                      the run's own; a different one is refused)
//   DRIVE_PROMPT       the task, as the user would type it in the chat
//   DRIVE_PROMPT_FILE  … or a file holding it (one of the two)
//   DRIVE_OUT          where the run's record goes (an absolute path, never
//                      inside the project or the app's data)
//   DRIVE_URL          the model, on loopback only (default 127.0.0.1:8081)
//   DRIVE_MODEL        its name (default qwen3.8-27b)
//   DRIVE_MAX_MINUTES  this invocation's budget, counted from the start of
//                      `flutter test` (default 9: it stops cleanly before
//                      an outer 10-minute tool timeout)
//   DRIVE_RESUME=1     continue the run persisted in DRIVE_OUT
//   DRIVE_REVIEW=0     no goals up front and no skeptical review before
//                      `done` (DoneReviewer), to measure the run without them
//
// The 9-minute budget assumes ONE invocation per tool call: a tool that runs
// commands in the foreground (a Bash call, say) kills whatever is still
// running at its own 10-minute cap, and `flutter test` dies mid-write with
// «Bad state: Cannot close sink while adding stream». That is the cap, not a
// bug of the driver; what the run had written is in DRIVE_OUT, resumable. A
// chain of invocations (a resume after a resume, a whole milestone) must run
// detached — in the background, or from a script that outlives the call —
// and be read back from DRIVE_OUT/summary.json, not held in the foreground
// of one call.
//
// What runs is production's, the chat's Agent mode with nobody in front of
// it: [buildAgenticRunner] (the executor, CommandGuard, the project's
// perimeter, projectAssistantContext — rules, memory, skills —, the code map's
// switches as the user's Agente profile has them, which is what the app's runs
// read ([driveCodeMapFeatures]: with the defaults the map and `code_map` on,
// the API notes off), native tool calling, the QA gate), with
// `planMode: false` and `attended: false`, the background queue's
// collaborators (no MCP, no dialogs, no package installs, no project
// switching, the decision engine's unattended second opinion), and the
// [AutopilotDriver] with the ceilings of the user's settings (read, never
// written). Like AiChatController._runAgent
// it runs the safety pipeline first, keeps the agent's history digest, an
// undo checkpoint (here in DRIVE_OUT/checkpoint) and the run's verdict
// (classifyRun), and resumes a stopped run from its transcript
// ([SuspendedRun]) or, when there is none, from the request with the history
// digest, as the chat does after a restart.
//
// What differs, and why:
//  - the model is free before every call: GET /slots, polled every 30 s
//    while a slot is processing, up to 10 minutes (the GPU runs one
//    inference at a time); past that the invocation pauses, resumable;
//  - the invocation stops itself before DRIVE_MAX_MINUTES: the autopilot's
//    time ceiling (a pause with the transcript, not a cancel) fires early,
//    and a later DRIVE_RESUME continues the same task under the same
//    ceilings ([AutopilotDriver.drive]'s `continuing`);
//  - commands go through one more guard ([driveCommandRefusal]): nothing
//    that stops processes or services, never-ending commands, the home
//    folder, `..` or absolute paths outside the project (the program of a
//    sed or awk is a script, not a path), and nothing whose text is not what
//    runs: a substitution, `${…}`, `$PWD`, eval, exec, source, `sh -c`, a
//    shell that reads its program from the input, a quote or a here-document
//    that never closes. The app has no such filter; headless, nobody watches
//    what a command reaches;
//  - a resume after a model call the budget cut off, with no step done since,
//    adds a note to the next turn asking for a shorter reply, one change at
//    a time (the call, sent again as it was, would run out the same budget);
//    two invocations in a row cut like that stop the run (`abortedCalls`):
//    reduce the task, or raise DRIVE_MAX_MINUTES and resume;
//  - nothing goes to the app's run memory, chats, metrics or checkpoints:
//    the record is DRIVE_OUT's.
//
// DRIVE_OUT holds: summary.json (the run at a glance, rewritten after every
// step), state.json (what a resume needs), steps.jsonl (every step, its
// tool calls and their results), transcript.jsonl (every model call: what
// was sent, the reply, tokens, time), events.jsonl (invocations, the
// autopilot's decisions, the model's slots, refusals, stops),
// checkpoint/ (the files as they were before the run changed them) and,
// while an invocation works, drive.lock (one invocation at a time).
//
// The exit code: 0 when the invocation ended as it should (completed, or
// paused and resumable: summary.json says which, and `next` is the command
// that continues); not 0 when the driver refused (the failure names why), the
// safety pipeline blocked the task, or the run failed.
//
// `flutter test`, not `dart run`: buildAgenticRunner needs Flutter's
// foundation library, like tool/code_map_eval_test.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show AgentTools, ModelProfileId, ModelUse;
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show AiChatController, buildAgenticRunner;
import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart'
    show AgentVerdict;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart'
    show classifyRun;
import 'package:brainiac_plus/features/ai_assistant/services/agent_coordinator.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart'
    show RiskyCommandCheck;
import 'package:brainiac_plus/features/ai_assistant/services/agent_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_driver.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/command_risk_assessor.dart'
    show decisionEngineRiskCheck;
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:brainiac_plus/features/ai_assistant/services/verify_facts.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// ---------------------------------------------------------------------------
// The environment
// ---------------------------------------------------------------------------

/// Why the driver will not run, said before anything is written.
class DriveRefusal implements Exception {
  const DriveRefusal(this.reason);

  final String reason;

  @override
  String toString() => 'project agent drive refused: $reason';
}

/// Whether [env] names a task: only then does the driver run.
bool driveRequested(Map<String, String> env) => const [
  'DRIVE_PROMPT',
  'DRIVE_PROMPT_FILE',
  'DRIVE_RESUME',
].any((k) => (env[k] ?? '').trim().isNotEmpty);

/// What one invocation of the driver does.
class DriveConfig {
  const DriveConfig({
    required this.out,
    this.project,
    this.prompt,
    this.url,
    this.model,
    this.maxMinutes = defaultMaxMinutes,
    this.resume = false,
    this.home,
    this.settingsFile,
  });

  static const defaultUrl = 'http://127.0.0.1:8081';
  static const defaultModel = 'qwen3.8-27b';
  static const defaultMaxMinutes = 9;
  static const maxMaxMinutes = 120;

  /// Where the run's record goes: absolute and normalised.
  final String out;

  /// The project, absolute and normalised; null on a resume that takes the
  /// run's own.
  final String? project;

  /// The task; null on a resume.
  final String? prompt;

  /// The model's base and name; null: the defaults, or the run's own on a
  /// resume.
  final String? url;
  final String? model;

  /// This invocation's budget, from the start of `flutter test`.
  final int maxMinutes;
  final bool resume;

  /// The home folder (the sandbox and the app's data are under it).
  final String? home;

  /// The app's settings (shared_preferences.json), read for the autopilot's
  /// ceilings and never written. Null: the defaults.
  final String? settingsFile;

  /// The app's settings file under [home].
  static String appSettingsFile(String home) => p.join(
    home,
    '.local',
    'share',
    'com.cm999club.brainiac_plus',
    'shared_preferences.json',
  );

  factory DriveConfig.fromEnvironment(Map<String, String> env) {
    String? value(String key) {
      final v = env[key]?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    final home = value('HOME');
    final resume = switch (value('DRIVE_RESUME')?.toLowerCase()) {
      null || '0' || 'false' || 'no' => false,
      '1' || 'true' || 'yes' => true,
      final other => throw DriveRefusal(
        'DRIVE_RESUME=$other: 1 continues the run in DRIVE_OUT, 0 (or '
        'nothing) starts one',
      ),
    };

    final outRaw = value('DRIVE_OUT');
    if (outRaw == null) {
      throw const DriveRefusal(
        'DRIVE_OUT: where the run\'s record goes (an absolute path)',
      );
    }
    final out = absolutePathOf('DRIVE_OUT', outRaw);

    final projectRaw = value('DRIVE_PROJECT');
    final project = projectRaw == null
        ? null
        : absolutePathOf('DRIVE_PROJECT', projectRaw);

    final said = value('DRIVE_PROMPT');
    final file = value('DRIVE_PROMPT_FILE');
    if (said != null && file != null) {
      throw const DriveRefusal(
        'DRIVE_PROMPT and DRIVE_PROMPT_FILE: name the task once',
      );
    }
    String? prompt = said;
    if (file != null) {
      final f = File(file);
      if (!f.existsSync()) {
        throw DriveRefusal('DRIVE_PROMPT_FILE=$file does not exist');
      }
      prompt = f.readAsStringSync().trim();
      if (prompt.isEmpty) {
        throw DriveRefusal('DRIVE_PROMPT_FILE=$file is empty');
      }
    }
    if (!resume) {
      if (prompt == null) {
        throw const DriveRefusal(
          'name the task: DRIVE_PROMPT or DRIVE_PROMPT_FILE (or '
          'DRIVE_RESUME=1 to continue the run in DRIVE_OUT)',
        );
      }
      if (project == null) {
        throw const DriveRefusal(
          'DRIVE_PROJECT: the project to work on, an absolute path. The '
          'driver never works in the sandbox',
        );
      }
    }

    final minutesRaw = value('DRIVE_MAX_MINUTES');
    final minutes = minutesRaw == null
        ? defaultMaxMinutes
        : int.tryParse(minutesRaw);
    if (minutes == null || minutes < 1 || minutes > maxMaxMinutes) {
      throw DriveRefusal(
        'DRIVE_MAX_MINUTES=$minutesRaw: whole minutes, 1 to $maxMaxMinutes',
      );
    }

    final urlRaw = value('DRIVE_URL');
    return DriveConfig(
      out: out,
      project: project,
      prompt: prompt,
      url: urlRaw == null ? null : loopbackUrlOf(urlRaw),
      model: value('DRIVE_MODEL'),
      maxMinutes: minutes,
      resume: resume,
      home: home,
      settingsFile: home == null ? null : appSettingsFile(home),
    );
  }
}

/// [value] of [key], absolute and normalised; a `~` or a relative path is
/// refused (no shell expands it here, and the working directory of
/// `flutter test` is the app's checkout).
String absolutePathOf(String key, String value) {
  if (value.startsWith('~')) {
    throw DriveRefusal(
      '$key=$value names the home folder with ~: write it out',
    );
  }
  if (!p.isAbsolute(value)) {
    throw DriveRefusal('$key=$value is relative: give an absolute path');
  }
  return p.normalize(value);
}

/// [raw] as the model's base URL, `http://` when it names no scheme; only
/// on this machine (the app's AI endpoints are loopback only, by choice).
String loopbackUrlOf(String raw) {
  final withScheme = raw.contains('://') ? raw : 'http://$raw';
  final uri = Uri.tryParse(withScheme);
  const hosts = {'127.0.0.1', 'localhost', '::1'};
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      !hosts.contains(uri.host) ||
      uri.userInfo.isNotEmpty) {
    throw DriveRefusal(
      'DRIVE_URL=$raw: the model must be on this machine (loopback), as '
      'every AI endpoint of the app',
    );
  }
  final text = uri.toString();
  return text.endsWith('/') ? text.substring(0, text.length - 1) : text;
}

// ---------------------------------------------------------------------------
// The perimeter of the driver itself
// ---------------------------------------------------------------------------

/// The app's own data under [home]: the driver never works or writes there.
List<String> appDataDirs(String home) => [
  p.join(home, '.brainiac'),
  p.join(home, '.local', 'share', 'com.cm999club.brainiac_plus'),
  p.join(home, '.local', 'share', 'brainiac'),
];

bool _sameOrWithin(String parent, String path) =>
    p.equals(parent, path) || p.isWithin(parent, path);

/// [path] with the links of its longest existing prefix resolved.
String resolvedPrefix(String path) {
  var existing = p.normalize(path);
  final rest = <String>[];
  while (FileSystemEntity.typeSync(existing, followLinks: false) ==
      FileSystemEntityType.notFound) {
    final parent = p.dirname(existing);
    if (parent == existing) return path;
    rest.insert(0, p.basename(existing));
    existing = parent;
  }
  return p.joinAll([File(existing).resolveSymbolicLinksSync(), ...rest]);
}

/// The project at [path], its links resolved, when the driver may work in
/// it: an existing folder with a project's markers (a toolchain file, .git
/// or .brainiac) that is not the root, the home folder, the agent's sandbox
/// or the app's data. A [DriveRefusal] otherwise.
String checkProject(String path, {required String home}) {
  if (FileSystemEntity.typeSync(path) != FileSystemEntityType.directory) {
    throw DriveRefusal('DRIVE_PROJECT=$path is not a folder');
  }
  final real = p.normalize(Directory(path).resolveSymbolicLinksSync());
  final realHome = resolvedPrefix(home);
  if (real == p.rootPrefix(real) || p.equals(real, realHome)) {
    throw DriveRefusal('DRIVE_PROJECT=$path is not a project: it is $real');
  }
  final sandbox = resolvedPrefix(
    resolveAgentWorkspace(null, home: home, dirExists: (_) => false).root,
  );
  if (p.equals(real, sandbox)) {
    throw DriveRefusal(
      'DRIVE_PROJECT=$path is the agent\'s sandbox, not a project: name one '
      'of the projects in it',
    );
  }
  for (final data in appDataDirs(home)) {
    if (_sameOrWithin(resolvedPrefix(data), real)) {
      throw DriveRefusal('DRIVE_PROJECT=$path is the app\'s own data ($data)');
    }
  }
  final marked =
      detectProjectKind(real) != ProjectKind.unknown ||
      Directory(p.join(real, '.git')).existsSync() ||
      Directory(p.join(real, '.brainiac')).existsSync();
  if (!marked) {
    throw DriveRefusal(
      'DRIVE_PROJECT=$path has no project markers (a toolchain file, .git '
      'or .brainiac)',
    );
  }
  return real;
}

/// [out] when the record may go there: not inside [project] (the agent
/// would see, and could change, its own record), not the root or the home
/// folder, not the app's data. A [DriveRefusal] otherwise.
String checkOut(String out, {required String project, required String home}) {
  final real = resolvedPrefix(out);
  if (_sameOrWithin(project, real)) {
    throw DriveRefusal(
      'DRIVE_OUT=$out is inside the project: the agent would see, and could '
      'change, its own record',
    );
  }
  if (real == p.rootPrefix(real) || p.equals(real, resolvedPrefix(home))) {
    throw DriveRefusal('DRIVE_OUT=$out is $real: give the record a folder');
  }
  for (final data in appDataDirs(home)) {
    if (_sameOrWithin(resolvedPrefix(data), real)) {
      throw DriveRefusal('DRIVE_OUT=$out is inside the app\'s data ($data)');
    }
  }
  return real;
}

/// The command names that stop processes or services: never from here,
/// where nobody sees what they reach (the user's apps keep running).
const _stoppers = {
  'kill',
  'pkill',
  'killall',
  'xkill',
  'skill',
  'fuser',
  'systemctl',
  'service',
  'loginctl',
  'reboot',
  'shutdown',
  'poweroff',
  'halt',
};

/// Words in front of a command that still run it. (Not `exec`: it is refused
/// on its own, see [_unreadableCommands].)
const _wrappers = {
  'sudo',
  'doas',
  'pkexec',
  'nohup',
  'time',
  'nice',
  'command',
  'builtin',
  'env',
  'xargs',
  'timeout',
  'setsid',
};

/// The options of a wrapper that take the next word as their value (`sudo -u
/// root kill 1`: `root` is not the command). Only these separate forms: an
/// attached value (`-n1`, `--user=root`) is one word with its option.
const _wrapperValued = {
  'sudo': {
    '-u', '-g', '-h', '-p', '-C', '-D', '-R', '-T', '-U', '-r', '-t', //
    '--user', '--group', '--host', '--prompt', '--chdir',
  },
  'doas': {'-u', '-C'},
  'pkexec': {'--user'},
  'env': {'-u', '-C', '--unset', '--chdir'},
  'nice': {'-n', '--adjustment'},
  'timeout': {'-s', '-k', '--signal', '--kill-after'},
  'time': {'-f', '-o'},
  'xargs': {
    '-I', '-L', '-n', '-P', '-s', '-d', '-E', '-a', //
    '--max-args', '--max-lines', '--max-procs', '--max-chars',
    '--delimiter', '--arg-file',
  },
};

/// Reserved words that stand in front of a command and still run it
/// (`do kill $p`, `then pkill x`, `! kill 1`, `{ kill 1; }`).
const _reserved = {
  'if',
  'then',
  'elif',
  'else',
  'do',
  'while',
  'until',
  '!',
  '{',
};

/// The `find` options that run a command of their own, up to a `;` or `+`.
const _findExecs = {'-exec', '-execdir', '-ok', '-okdir'};

/// Commands that run text the guard cannot read: what they run is built
/// when they run (`eval`, `source`, `.`, `exec`), so the words in front of it
/// say nothing about what happens.
const _unreadableCommands = {'eval', 'exec', 'source', '.'};

/// Shells, which run the text of their `-c` (also in a cluster: `-lc`).
const _shells = {'sh', 'bash', 'dash', 'zsh'};
final _shellDashC = RegExp(r'^-[A-Za-z]*c[A-Za-z]*$');

/// Text the shell expands into something else before it runs: a command
/// substitution (`$(…)`, backticks), `${…}`, and the variables that carry a
/// directory (`$PWD`, `$OLDPWD`, `$0`). Checked outside single quotes, where
/// a `$` is only a `$` (awk's `$0` and `$(NF-1)`).
final _unreadable = RegExp(r'\$\(|`|\$\{|\$(?:PWD|OLDPWD|0)\b');

final _climb = RegExp(r'''(^|[\s/=:;|&<>()'"`])\.\.($|[\s/;|&<>()'"`])''');
final _absolutePath = RegExp(
  r'''(?:^|[\s=:;|&<>()'"`,])(/[^\s;|&<>()'"`,]*)''',
);
const _harmlessPaths = {'/dev/null', '/dev/stdout', '/dev/stderr', '/dev/zero'};

/// A word of a command: its text with the quotes taken off, and where it
/// sits in the command line (quotes included).
class _Word {
  const _Word(this.text, this.start, this.end);

  final String text;
  final int start;
  final int end;

  /// What the word names once the folder is dropped (`/bin/sh` → `sh`).
  String get base => p.posix.basename(text);
}

/// A command line read the way the shell splits it, as far as the guard
/// needs: [segments] are the words of each simple command (cut at an
/// unquoted `;` `&` `|` newline or parenthesis), and [unquoted] is the
/// command with the text the shell takes literally blanked: inside single
/// quotes, and the body of a here-document whose delimiter is quoted.
class _Shell {
  const _Shell(this.segments, this.unquoted, {this.unclosed = false});

  final List<List<_Word>> segments;
  final String unquoted;

  /// A quote, `$'…'` or here-document that never closes: where the words
  /// end is not known, so nothing the guard reads from it can be trusted.
  final bool unclosed;
}

/// A here-document announced on a line (`<<EOF`): its body is the lines
/// after that line, up to one that is the [tag]. [literal] when the
/// delimiter is quoted (`<<'EOF'`): the shell expands nothing in the body.
/// [stripTabs] for `<<-`, where the tag line may be indented with tabs.
typedef _Heredoc = ({String tag, bool literal, bool stripTabs});

/// The delimiter of the here-document whose `<<` ends just before [from],
/// or null when there is none to read (`<<)`, an open quote).
_Heredoc? _heredocAt(String s, int from) {
  var i = from;
  var stripTabs = false;
  if (i < s.length && s[i] == '-') {
    stripTabs = true;
    i++;
  }
  while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
    i++;
  }
  final tag = StringBuffer();
  var literal = false;
  while (i < s.length && !' \t\r\n;&|()<>'.contains(s[i])) {
    final c = s[i];
    if (c == "'" || c == '"') {
      final end = s.indexOf(c, i + 1);
      if (end < 0) return null;
      tag.write(s.substring(i + 1, end));
      literal = true;
      i = end + 1;
    } else if (c == r'\') {
      if (i + 1 < s.length) tag.write(s[i + 1]);
      literal = true;
      i += 2;
    } else {
      tag.write(c);
      i++;
    }
  }
  if (tag.isEmpty) return null;
  return (tag: tag.toString(), literal: literal, stripTabs: stripTabs);
}

const _wordEnds = ' \t\r\n;&|()';

/// Reads [command]: quotes group words (a `;` or a space inside them is
/// text), a backslash outside single quotes escapes the next character. An
/// unquoted `#` at the start of a word is a comment, to the end of the line:
/// a quote in it opens nothing. The body of a here-document is data, not
/// shell text: the lines after the one with the `<<TAG`, up to the TAG line.
/// A quote or here-document that never closes sets [_Shell.unclosed], and
/// its text stays in [_Shell.unquoted] so that nothing hides in it. Comment
/// text and an unquoted here-document's body stay there too: the shell
/// expands the body, and the guard prefers a refusal to a doubt.
_Shell _shellOf(String command) {
  final segments = <List<_Word>>[[]];
  final literal = <(int, int)>[];
  final heredocs = <_Heredoc>[];
  var unclosed = false;
  final n = command.length;
  var i = 0;
  while (i < n) {
    final c = command[i];
    if (c == ' ' || c == '\t' || c == '\r') {
      i++;
      continue;
    }
    if (c == '#') {
      // Only a word can start here, so this # starts a comment.
      while (i < n && command[i] != '\n') {
        i++;
      }
      continue;
    }
    if (_wordEnds.contains(c)) {
      if (segments.last.isNotEmpty) segments.add([]);
      i++;
      if (c == '\n' && heredocs.isNotEmpty) {
        for (final heredoc in heredocs) {
          final bodyStart = i;
          var closed = false;
          while (i < n) {
            final lineStart = i;
            final eol = command.indexOf('\n', i);
            final line = command.substring(lineStart, eol < 0 ? n : eol);
            i = eol < 0 ? n : eol + 1;
            final tagLine = heredoc.stripTabs
                ? line.replaceFirst(RegExp(r'^\t+'), '')
                : line;
            if (tagLine == heredoc.tag) {
              closed = true;
              if (heredoc.literal) literal.add((bodyStart, lineStart));
              break;
            }
          }
          if (!closed) unclosed = true;
        }
        heredocs.clear();
      }
      continue;
    }
    final start = i;
    final text = StringBuffer();
    while (i < n && !_wordEnds.contains(command[i])) {
      final d = command[i];
      if (d == r'\') {
        if (i + 1 < n) text.write(command[i + 1]);
        i = i + 2 > n ? n : i + 2;
      } else if (d == "'") {
        final end = command.indexOf("'", i + 1);
        if (end < 0) {
          text.write(command.substring(i + 1));
          unclosed = true;
          i = n;
        } else {
          text.write(command.substring(i + 1, end));
          literal.add((i + 1, end));
          i = end + 1;
        }
      } else if (d == r'$' && i + 1 < n && command[i + 1] == "'") {
        // $'…': backslashes escape inside it, even a quote.
        i += 2;
        while (i < n && command[i] != "'") {
          if (command[i] == r'\' && i + 1 < n) i++;
          text.write(command[i]);
          i++;
        }
        if (i < n) {
          i++;
        } else {
          unclosed = true;
        }
      } else if (d == '"') {
        i++;
        while (i < n && command[i] != '"') {
          if (command[i] == r'\' && i + 1 < n) i++;
          text.write(command[i]);
          i++;
        }
        if (i < n) {
          i++;
        } else {
          unclosed = true;
        }
      } else if (d == '<' && i + 1 < n && command[i + 1] == '<') {
        if (i + 2 < n && command[i + 2] == '<') {
          // <<<: a here-string, one word, no body.
          text.write('<<<');
          i += 3;
        } else {
          final heredoc = _heredocAt(command, i + 2);
          if (heredoc != null) heredocs.add(heredoc);
          text.write('<<');
          i += 2;
        }
      } else {
        text.write(d);
        i++;
      }
    }
    segments.last.add(_Word(text.toString(), start, i));
  }
  // A here-document announced on the last line has no body to read.
  if (heredocs.isNotEmpty) unclosed = true;
  final chars = command.codeUnits.toList();
  for (final (from, to) in literal) {
    for (var k = from; k < to; k++) {
      chars[k] = 0x20;
    }
  }
  return _Shell(segments, String.fromCharCodes(chars), unclosed: unclosed);
}

/// The commands in [shell]: the words of each simple command from its name
/// on, with reserved words, wrappers (and their options), assignments aside,
/// plus the command a `find -exec` runs. This is the one place that says what
/// a command is called, for the refusals and for the sed / awk program skip.
List<List<_Word>> _commandsIn(_Shell shell) {
  final commands = <List<_Word>>[];
  void add(List<_Word> words) {
    final at = _commandStart(words);
    if (at >= words.length) return;
    final call = words.sublist(at);
    commands.add(call);
    if (call.first.base != 'find') return;
    for (var k = 1; k < call.length; k++) {
      if (!_findExecs.contains(call[k].text)) continue;
      var end = k + 1;
      while (end < call.length &&
          call[end].text != ';' &&
          call[end].text != '+') {
        end++;
      }
      add(call.sublist(k + 1, end));
    }
  }

  for (final words in shell.segments) {
    add(words);
  }
  return commands;
}

int _commandStart(List<_Word> words) {
  var i = 0;
  String? wrapper;
  while (i < words.length) {
    final w = words[i].text;
    final base = words[i].base;
    if (RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=').hasMatch(w) ||
        _reserved.contains(w)) {
      i++;
    } else if (_wrappers.contains(base)) {
      wrapper = base;
      i++;
    } else if (i > 0 && w.startsWith('-')) {
      // An option of the wrapper; a valued one has its value in the next word.
      i += (_wrapperValued[wrapper]?.contains(w) ?? false) ? 2 : 1;
    } else if (i > 0 && RegExp(r'^\d+[smhd]?$').hasMatch(w)) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

/// Long options of sed and awk that take a value in the next word.
const _valuedLongOptions = {
  '--expression',
  '--file',
  '--line-length',
  '--field-separator',
  '--assign',
  '--source',
};

/// The programs whose first word (or `-e` value) is a script, by the kind
/// they behave as: the other names of sed and awk read the same way.
const _programTools = {
  'sed': 'sed',
  'gsed': 'sed',
  'awk': 'awk',
  'gawk': 'awk',
  'mawk': 'awk',
  'nawk': 'awk',
};

/// The words of a `sed` or `awk` command that are program text or a
/// pattern, never a path: the value of `-e` / `--expression` (awk: also
/// `--source`) and of awk's `-F`, or else the first word that is not an
/// option. [args] are the words after the command's name. File arguments
/// stay out: they are paths, and `-f` / `--file` names a path too.
List<_Word> _programWords(String tool, List<_Word> args) {
  final valued = tool == 'sed' ? 'efl' : 'eFvf';
  final programs = <_Word>[];
  _Word? first;
  var explicit = false;
  var i = 0;
  while (i < args.length) {
    final w = args[i].text;
    if (w == '--') {
      if (first == null && i + 1 < args.length) first = args[i + 1];
      break;
    }
    if (w.startsWith('--')) {
      final eq = w.indexOf('=');
      final name = eq < 0 ? w : w.substring(0, eq);
      final takesNext = eq < 0 && _valuedLongOptions.contains(name);
      if (name == '--expression' || name == '--source') {
        explicit = true;
        if (eq >= 0) {
          programs.add(args[i]);
        } else if (i + 1 < args.length) {
          programs.add(args[i + 1]);
        }
      } else if (name == '--file') {
        explicit = true;
      } else if (name == '--field-separator' && takesNext) {
        if (i + 1 < args.length) programs.add(args[i + 1]);
      }
      i += takesNext ? 2 : 1;
      continue;
    }
    if (w.startsWith('-') && w.length > 1) {
      var takesNext = false;
      for (var k = 1; k < w.length; k++) {
        // sed -i: what follows in the word is the backup suffix.
        if (tool == 'sed' && w[k] == 'i') break;
        if (!valued.contains(w[k])) continue;
        final attached = k + 1 < w.length;
        if (w[k] == 'e') {
          explicit = true;
          if (attached) {
            programs.add(args[i]);
          } else if (i + 1 < args.length) {
            programs.add(args[i + 1]);
          }
        } else if (w[k] == 'F') {
          if (attached) {
            programs.add(args[i]);
          } else if (i + 1 < args.length) {
            programs.add(args[i + 1]);
          }
        } else if (w[k] == 'f') {
          explicit = true;
        }
        takesNext = !attached;
        break;
      }
      i += takesNext ? 2 : 1;
      continue;
    }
    first ??= args[i];
    i++;
  }
  if (!explicit && first != null) programs.add(first);
  return programs;
}

/// [command] with the program text of its sed and awk commands blanked: a
/// script (`s/a/b/`, `/^import/d`, `/^\/\//{next}1`) is not a path, and the
/// absolute-path scan must not read it as one. The files they name stay.
/// What a script itself reads or runs (sed's `r` / `w` / `e`, awk's
/// `system` / `getline` / `>`) is not scanned: the guard does not read
/// scripts.
String _withoutPrograms(String command, List<List<_Word>> commands) {
  final chars = command.codeUnits.toList();
  for (final words in commands) {
    final tool = _programTools[words.first.base];
    if (tool == null) continue;
    for (final word in _programWords(tool, words.sublist(1))) {
      for (var k = word.start; k < word.end; k++) {
        chars[k] = 0x20;
      }
    }
  }
  return String.fromCharCodes(chars);
}

/// Whether the shell [call] takes its program from its input instead of from
/// a script file: through a pipe (`echo … | sh`), a here-document or a
/// here-string, with no script among its arguments. What it runs is not on
/// the command line. A script that is given a here-document (`bash a.sh
/// <<EOF`) or is read from a file (`bash < a.sh`) is not this case.
bool _shellReadsInput(List<_Word> call) {
  final args = [for (final w in call.skip(1)) w.text];
  if (args.contains('--version') || args.contains('--help')) return false;
  for (var k = 0; k < args.length; k++) {
    final a = args[k];
    if (a.startsWith('-')) continue;
    if (RegExp(r'^\d*<<').hasMatch(a)) {
      // `<<` and `<<<` alone take the next word as their delimiter or text.
      if (RegExp(r'^\d*<<<?-?$').hasMatch(a)) k++;
    } else if (RegExp(r'^\d*>').hasMatch(a)) {
      if (RegExp(r'^\d*>+[&|]?$').hasMatch(a)) k++;
    } else {
      return false;
    }
  }
  return true;
}

/// Why the driver refuses [command] in [project] before it runs, or null:
/// it has a quote or here-document that never closes, it runs text the
/// driver cannot read (a substitution, `${…}`, `$PWD`, `eval`, `exec`,
/// `source`, `.`, a shell's `-c` or a shell that reads its program from the
/// input), it stops processes or services, it never returns (flutter run /
/// drive / attach, an emulator, a log that follows), it names the home
/// folder, it climbs out with `..`, or it names an absolute path outside
/// the project. It does not resolve
/// paths: a `..` is refused even when it would stay inside. The program of a
/// `sed` or `awk` is a script, not a path: only its file arguments count. A
/// comment and the body of a here-document are not commands; the commands
/// behind a reserved word (`do`, `then`), a wrapper's option (`sudo -u root`)
/// or `find -exec` are.
/// Production has no such filter ([buildAgenticRunner]'s `commandFilter` is
/// null there); headless, nobody watches.
String? driveCommandRefusal(String command, {required String project}) {
  final shell = _shellOf(command);
  if (shell.unclosed) {
    return 'it has a quote or a here-document that never closes, so the '
        'driver cannot read where its commands end';
  }
  final unreadable = _unreadable.firstMatch(shell.unquoted);
  if (unreadable != null) {
    return 'it runs text the driver cannot read (a "${unreadable.group(0)}" '
        'is expanded when it runs, so the text is not what runs)';
  }
  final commands = _commandsIn(shell);
  for (final call in commands) {
    final words = [for (final w in call) w.base];
    final name = words.first;
    if (_unreadableCommands.contains(name) ||
        (_shells.contains(name) &&
            call.any((w) => _shellDashC.hasMatch(w.text)))) {
      return 'it runs text the driver cannot read ($name builds what it runs, '
          'so the text is not what runs)';
    }
    if (_shells.contains(name) && _shellReadsInput(call)) {
      return 'it runs text the driver cannot read ($name is given no script, '
          'so it runs what it is fed)';
    }
    if (_stoppers.contains(name)) {
      return 'it stops processes or services ($name): the driver never does';
    }
    if ((name == 'docker' || name == 'podman') &&
        words.length > 1 &&
        const {'stop', 'kill', 'rm', 'restart', 'pause'}.contains(words[1])) {
      return 'it stops containers ($name ${words[1]}): the driver never does';
    }
    if (name == 'flutter' &&
        words.length > 1 &&
        const {'run', 'drive', 'attach'}.contains(words[1])) {
      return 'it never returns (flutter ${words[1]}): headless, nobody would '
          'stop it';
    }
    if (name == 'emulator' ||
        name == 'watch' ||
        (name == 'adb' && words.contains('logcat')) ||
        (name == 'tail' && (words.contains('-f') || words.contains('-F')))) {
      return 'it never returns ($name): headless, nobody would stop it';
    }
  }
  if (command.contains('~')) return 'it names the home folder (~)';
  if (command.contains(r'$HOME') || command.contains(r'${HOME}')) {
    return r'it names the home folder ($HOME)';
  }
  if (_climb.hasMatch(command)) return 'it climbs out of the project with ..';
  final root = p.normalize(project);
  for (final m in _absolutePath.allMatches(
    _withoutPrograms(command, commands),
  )) {
    final path = m.group(1)!;
    // L'autorità di un URL (https://…), non un path.
    if (path.startsWith('//') || _harmlessPaths.contains(path)) continue;
    if (_sameOrWithin(root, p.normalize(path))) continue;
    return 'it reaches outside the project ($path)';
  }
  return null;
}

// ---------------------------------------------------------------------------
// The app's settings: the autopilot's ceilings
// ---------------------------------------------------------------------------

/// The app's settings in [file] (shared_preferences.json, read, never
/// written), or the defaults when there is none or it does not parse.
({ExtendedAppSettings settings, String source}) readAppSettings(String? file) {
  if (file != null) {
    try {
      final prefs = jsonDecode(File(file).readAsStringSync());
      final raw = (prefs as Map)['flutter.extended_app_settings'];
      if (raw is String) {
        return (
          settings: ExtendedAppSettings.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          ),
          source: file,
        );
      }
    } catch (_) {
      // Nessun file, o illeggibile: valgono i default dell'app.
    }
  }
  return (settings: const ExtendedAppSettings(), source: 'defaults');
}

/// The autopilot's ceilings in [s], as the app reads them
/// (autopilotLimitsProvider).
AutopilotLimits autopilotLimitsOf(ExtendedAppSettings s) => AutopilotLimits(
  enabled: s.autopilotEnabled,
  maxMinutes: s.autopilotMaxMinutes,
  maxSegments: s.autopilotMaxSegments,
  maxGeneratedTokens: s.autopilotMaxGeneratedK * 1000,
);

/// The code map's switches of the run, as the app's Agent runs read them
/// (codeMapFeaturesProvider of the Agente profile): the «Strumenti» of the
/// user's profile in [s], which with the defaults have the map and `code_map`
/// on and the API notes off (C6). Not [CodeMapFeatures.shipped], which is only
/// the baseline of a run built without a profile.
CodeMapFeatures driveCodeMapFeatures(ExtendedAppSettings s) =>
    (s.modelProfiles.profileFor(ModelProfileId.agent).tools ??
            const AgentTools())
        .toFeatures();

Map<String, Object?> _limitsJson(AutopilotLimits l) => {
  'enabled': l.enabled,
  'maxMinutes': l.maxMinutes,
  'maxSegments': l.maxSegments,
  'maxGeneratedTokens': l.maxGeneratedTokens,
  'maxStalls': l.maxStalls,
  'waitWindowSeconds': l.waitWindow.inSeconds,
  'leash': l.leash,
};

// ---------------------------------------------------------------------------
// What a resume needs, as JSON
// ---------------------------------------------------------------------------

Map<String, Object?> turnJson(AgentTurn t) => {
  'role': t.role,
  'content': t.content,
};

AgentTurn turnFromJson(Object? json) {
  final m = json! as Map<String, Object?>;
  return AgentTurn('${m['role']}', '${m['content']}');
}

Map<String, Object?> suspendedJson(SuspendedRun r) => {
  'conversation': [for (final t in r.conversation) turnJson(t)],
  'request': r.request,
  'dirty': r.dirty.toList(),
  'gateRefusals': r.gateRefusals,
  'resumes': r.resumes,
  'endReason': r.endReason.name,
  'verifyErrors': r.verifyErrors,
  'verifyRed': r.verifyRed,
  'fixPending': r.fixPending,
  'reasoningOff': r.reasoningOff,
};

SuspendedRun suspendedFromJson(Map<String, Object?> m) => SuspendedRun(
  conversation: [for (final t in m['conversation']! as List) turnFromJson(t)],
  request: (m['request']! as num).toInt(),
  dirty: {for (final d in (m['dirty'] as List?) ?? const []) '$d'},
  gateRefusals: (m['gateRefusals'] as num?)?.toInt() ?? 0,
  resumes: (m['resumes'] as num?)?.toInt() ?? 0,
  endReason: SegmentEndReason.values.byName(
    (m['endReason'] as String?) ?? SegmentEndReason.stepLimit.name,
  ),
  verifyErrors: m['verifyErrors'] as String?,
  verifyRed: m['verifyRed'] == true,
  fixPending: m['fixPending'] == true,
  reasoningOff: m['reasoningOff'] == true,
);

/// [l] as JSON at [now]: the active time it has counted, not its start, so
/// that the gap until the next invocation does not count.
Map<String, Object?> ledgerJson(AutopilotLedger l, DateTime now) => {
  'activeMs': l.activeAt(now).inMilliseconds,
  'segments': l.segments,
  'generatedTokens': l.generatedTokens,
  'stalls': l.stalls,
  'lastSignature': l.lastSignature,
  'lastErrorCount': l.lastErrorCount,
  'autoResumes': l.autoResumes,
  'verifiedGreen': l.verifiedGreen,
  'unverifiedFix': l.unverifiedFix,
  'lastVerifyRed': l.lastVerifyRed,
  'incidentStart': l.incidentStart?.toIso8601String(),
  'retries': l.retries,
  'timeouts': l.timeouts,
  'reasoningStops': l.reasoningStops,
  'decisions': [
    for (final d in l.decisions)
      {'at': d.at.toIso8601String(), 'end': d.end.name, 'move': d.move},
  ],
};

/// The ledger of [m] continued at [now]: as much active time behind it as
/// it had counted.
AutopilotLedger ledgerFromJson(Map<String, Object?> m, DateTime now) =>
    AutopilotLedger(
      startedAt: now.subtract(
        Duration(milliseconds: (m['activeMs'] as num?)?.toInt() ?? 0),
      ),
      segments: (m['segments'] as num?)?.toInt() ?? 0,
      generatedTokens: (m['generatedTokens'] as num?)?.toInt(),
      stalls: (m['stalls'] as num?)?.toInt() ?? 0,
      lastSignature: m['lastSignature'] as String?,
      lastErrorCount: (m['lastErrorCount'] as num?)?.toInt(),
      autoResumes: (m['autoResumes'] as num?)?.toInt() ?? 0,
      verifiedGreen: m['verifiedGreen'] == true,
      unverifiedFix: m['unverifiedFix'] == true,
      lastVerifyRed: m['lastVerifyRed'] == true,
      incidentStart: m['incidentStart'] is String
          ? DateTime.parse(m['incidentStart']! as String)
          : null,
      retries: (m['retries'] as num?)?.toInt() ?? 0,
      timeouts: (m['timeouts'] as num?)?.toInt() ?? 0,
      reasoningStops: (m['reasoningStops'] as num?)?.toInt() ?? 0,
      decisions: [
        for (final d in (m['decisions'] as List?) ?? const [])
          if (d is Map)
            AutopilotDecision(
              DateTime.parse('${d['at']}'),
              SegmentEndReason.values.byName('${d['end']}'),
              '${d['move']}',
            ),
      ],
    );

String _clip(String? text, int max) {
  if (text == null) return '';
  if (text.length <= max) return text;
  return '${text.substring(0, max)}\n…[clipped by the driver: '
      '${text.length} chars]';
}

/// A tool call as the record keeps it: what the model asked for.
Map<String, Object?> callJson(AgentToolCall c) => {
  'tool': c.tool.name,
  'path': ?c.path,
  'command': ?c.command,
  'query': ?c.query,
  'url': ?c.url,
  'summary': ?c.summary,
  'fact': ?c.fact,
  'action': ?c.action,
  'startLine': ?c.startLine,
  'endLine': ?c.endLine,
  if (c.content != null) 'content': _clip(c.content, 8000),
  if (c.content != null) 'contentChars': c.content!.length,
  if (c.oldText != null) 'oldText': _clip(c.oldText, 4000),
  if (c.newText != null) 'newText': _clip(c.newText, 4000),
};

/// FNV-1a, 32 bits: whether a system prompt was already recorded.
String _fnv(String text) {
  var hash = 0x811c9dc5;
  for (final b in utf8.encode(text)) {
    hash ^= b;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// When `flutter test` started: the start of this process's parent, the
/// flutter tool, read from /proc; null when it cannot be read or does not
/// look like it (then the budget counts from the driver's start).
DateTime? flutterTestStartedAt() {
  try {
    List<String> fieldsOf(String stat) =>
        stat.substring(stat.lastIndexOf(')') + 2).trim().split(' ');
    final self = fieldsOf(File('/proc/self/stat').readAsStringSync());
    final ppid = int.parse(self[1]);
    final cmdline = File(
      '/proc/$ppid/cmdline',
    ).readAsStringSync().replaceAll('\u0000', ' ');
    if (!cmdline.contains('flutter')) return null;
    final parent = fieldsOf(File('/proc/$ppid/stat').readAsStringSync());
    final ticks = int.parse(parent[19]);
    final btime = int.parse(
      File('/proc/stat')
          .readAsLinesSync()
          .firstWhere((l) => l.startsWith('btime '))
          .split(' ')[1],
    );
    var hz = 100;
    try {
      final r = Process.runSync('getconf', ['CLK_TCK']);
      hz = int.tryParse('${r.stdout}'.trim()) ?? 100;
    } catch (_) {}
    final at = DateTime.fromMillisecondsSinceEpoch(
      btime * 1000 + ticks * 1000 ~/ hz,
    );
    final age = DateTime.now().difference(at);
    if (age.isNegative || age > const Duration(hours: 1)) return null;
    return at;
  } catch (_) {
    return null;
  }
}

/// How long before the end of the budget the driver asks the run to stop:
/// a model call stops at once, a tool call (a verify, a build) finishes
/// first. A fifth of the budget, from 15 to 90 seconds.
Duration reserveFor(Duration budget) {
  final fifth = Duration(milliseconds: budget.inMilliseconds ~/ 5);
  if (fifth < const Duration(seconds: 15)) return const Duration(seconds: 15);
  if (fifth > const Duration(seconds: 90)) return const Duration(seconds: 90);
  return fifth;
}

// ---------------------------------------------------------------------------
// The run's record
// ---------------------------------------------------------------------------

/// The files of DRIVE_OUT.
class DriveFiles {
  DriveFiles(this.dir);

  final String dir;

  File get state => File(p.join(dir, 'state.json'));
  File get summary => File(p.join(dir, 'summary.json'));
  File get steps => File(p.join(dir, 'steps.jsonl'));
  File get transcript => File(p.join(dir, 'transcript.jsonl'));
  File get events => File(p.join(dir, 'events.jsonl'));
  Directory get checkpoint => Directory(p.join(dir, 'checkpoint'));

  /// The pid of the invocation at work on this record, while it works.
  File get lock => File(p.join(dir, 'drive.lock'));

  void append(File file, Map<String, Object?> line) =>
      file.writeAsStringSync('${jsonEncode(line)}\n', mode: FileMode.append);

  void write(File file, Object json) {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(json));
    tmp.renameSync(file.path);
  }

  static List<Map<String, Object?>> readLines(File file) => !file.existsSync()
      ? const []
      : [
          for (final line in file.readAsLinesSync())
            if (line.trim().isNotEmpty)
              jsonDecode(line) as Map<String, Object?>,
        ];
}

/// The run as state.json keeps it: what a resume needs, and the totals the
/// summary shows, over every invocation.
class DriveState {
  DriveState({
    required this.runId,
    required this.project,
    required this.request,
    required this.url,
    required this.model,
    required this.createdAt,
  });

  static const version = 1;

  final String runId;
  final String project;
  final String request;
  String url;
  String model;
  final DateTime createdAt;

  /// new | running | paused | completed | stopped | blocked
  String status = 'new';

  /// The agent's history, as the chat keeps it (AiChatController's
  /// `_agentHistory`): what each invocation was asked, and its digest.
  List<AgentTurn> history = [];

  /// Where the next invocation continues: the transcript, when the run
  /// stopped with one. Null: from the request, with [history].
  SuspendedRun? suspended;

  /// The autopilot's count, carried when the run was split by the driver
  /// (its budget, a busy model, a hard stop). Null: the next invocation is
  /// a new round, as «Continua» after an ask is in the chat.
  Map<String, Object?>? ledger;

  /// The autopilot's last count, for the summary.
  Map<String, Object?>? lastLedger;
  int round = 1;

  /// The digest of the invocation under way, so that a hard stop leaves
  /// it in [history].
  String? pendingDigest;
  String? pendingSaid;
  String? systemHash;

  int steps = 0;
  int iterations = 0;
  int segments = 0;
  int modelCalls = 0;
  int failedModelCalls = 0;
  int abortedModelCalls = 0;

  /// The invocations in a row that ended with a model call cut off and no
  /// step done: the same call, sent again as it was, ran out the budget
  /// again. Zero after a step.
  int abortedStreak = 0;
  int modelMs = 0;
  int waitMs = 0;
  int? promptTokens;
  int? completionTokens;
  int toolCalls = 0;
  int failedToolCalls = 0;

  final invocations = <Map<String, Object?>>[];
  final writes = <String, Map<String, Object?>>{};
  final verifies = <Map<String, Object?>>[];
  final refusedCommands = <Map<String, Object?>>[];
  final policyRefusals = <String>[];
  Map<String, Object?>? stop;
  Map<String, Object?>? verdict;
  String? agentSummary;

  Map<String, Object?> toJson() => {
    'version': version,
    'runId': runId,
    'project': project,
    'request': request,
    'url': url,
    'model': model,
    'createdAt': createdAt.toIso8601String(),
    'status': status,
    'history': [for (final t in history) turnJson(t)],
    'suspended': suspended == null ? null : suspendedJson(suspended!),
    'ledger': ledger,
    'lastLedger': lastLedger,
    'round': round,
    'abortedStreak': abortedStreak,
    'pendingDigest': pendingDigest,
    'pendingSaid': pendingSaid,
    'systemHash': systemHash,
    'totals': totals(),
    'invocations': invocations,
    'writes': writes.values.toList(),
    'verifies': verifies,
    'refusedCommands': refusedCommands,
    'policyRefusals': policyRefusals,
    'stop': stop,
    'verdict': verdict,
    'agentSummary': agentSummary,
  };

  Map<String, Object?> totals() => {
    'steps': steps,
    'iterations': iterations,
    'segments': segments,
    'modelCalls': modelCalls,
    'failedModelCalls': failedModelCalls,
    'abortedModelCalls': abortedModelCalls,
    'modelMs': modelMs,
    'waitMs': waitMs,
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'toolCalls': toolCalls,
    'failedToolCalls': failedToolCalls,
  };

  factory DriveState.fromJson(Map<String, Object?> m) {
    if (m['version'] != version) {
      throw DriveRefusal(
        'state.json is version ${m['version']}, this driver reads $version',
      );
    }
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final totals = (m['totals'] as Map?) ?? const {};
    final s =
        DriveState(
            runId: '${m['runId']}',
            project: '${m['project']}',
            request: '${m['request']}',
            url: '${m['url']}',
            model: '${m['model']}',
            createdAt: DateTime.parse('${m['createdAt']}'),
          )
          ..status = '${m['status']}'
          ..history = [
            for (final t in (m['history'] as List?) ?? const [])
              turnFromJson(t),
          ]
          ..suspended = m['suspended'] is Map
              ? suspendedFromJson(m['suspended']! as Map<String, Object?>)
              : null
          ..ledger = (m['ledger'] as Map?)?.cast<String, Object?>()
          ..lastLedger = (m['lastLedger'] as Map?)?.cast<String, Object?>()
          ..round = n(m['round']) == 0 ? 1 : n(m['round'])
          ..abortedStreak = n(m['abortedStreak'])
          ..pendingDigest = m['pendingDigest'] as String?
          ..pendingSaid = m['pendingSaid'] as String?
          ..systemHash = m['systemHash'] as String?
          ..steps = n(totals['steps'])
          ..iterations = n(totals['iterations'])
          ..segments = n(totals['segments'])
          ..modelCalls = n(totals['modelCalls'])
          ..failedModelCalls = n(totals['failedModelCalls'])
          ..abortedModelCalls = n(totals['abortedModelCalls'])
          ..modelMs = n(totals['modelMs'])
          ..waitMs = n(totals['waitMs'])
          ..promptTokens = (totals['promptTokens'] as num?)?.toInt()
          ..completionTokens = (totals['completionTokens'] as num?)?.toInt()
          ..toolCalls = n(totals['toolCalls'])
          ..failedToolCalls = n(totals['failedToolCalls'])
          ..stop = (m['stop'] as Map?)?.cast<String, Object?>()
          ..verdict = (m['verdict'] as Map?)?.cast<String, Object?>()
          ..agentSummary = m['agentSummary'] as String?;
    for (final i in (m['invocations'] as List?) ?? const []) {
      s.invocations.add((i as Map).cast<String, Object?>());
    }
    for (final w in (m['writes'] as List?) ?? const []) {
      final write = (w as Map).cast<String, Object?>();
      s.writes['${write['path']}'] = write;
    }
    for (final v in (m['verifies'] as List?) ?? const []) {
      s.verifies.add((v as Map).cast<String, Object?>());
    }
    for (final r in (m['refusedCommands'] as List?) ?? const []) {
      s.refusedCommands.add((r as Map).cast<String, Object?>());
    }
    for (final r in (m['policyRefusals'] as List?) ?? const []) {
      s.policyRefusals.add('$r');
    }
    return s;
  }
}

// ---------------------------------------------------------------------------
// The driver
// ---------------------------------------------------------------------------

/// What the guard tests put in place of the world: never set by a real run.
class DriveHooks {
  const DriveHooks({
    this.chat,
    this.probe,
    this.slotsBusy,
    this.slotPoll = const Duration(seconds: 30),
    this.slotWaitCap = const Duration(minutes: 10),
    this.softStop,
    this.hardStop,
    this.riskCheck,
    this.settings,
    this.startedAt,
    this.quiet = false,
  });

  /// In place of the model: the runner is built as production builds it,
  /// then this answers its calls.
  final AgentChat? chat;

  /// In place of `GET /v1/models` (the autopilot's probe of the engine).
  final Future<bool> Function()? probe;

  /// In place of `GET /slots`: true while a slot is processing, null when
  /// it cannot be read.
  final Future<bool?> Function()? slotsBusy;
  final Duration slotPoll;
  final Duration slotWaitCap;

  /// In place of the budget's timers: the run is asked to stop when
  /// [softStop] completes, and left behind when [hardStop] does.
  final Future<void>? softStop;
  final Future<void>? hardStop;

  /// In place of the decision engine's second opinion.
  final RiskyCommandCheck? riskCheck;

  /// In place of the app's settings file.
  final ExtendedAppSettings? settings;

  /// In place of the start of `flutter test`.
  final DateTime? startedAt;

  /// No progress lines on stdout.
  final bool quiet;
}

/// How many invocations in a row may end with a model call cut off and no
/// step done before the driver stops: the first is sent again with a note
/// asking for a shorter reply, the second means the call does not fit.
const maxAbortedInARow = 2;

/// One invocation of the driver on [config].
class ProjectDrive {
  ProjectDrive(this.config, {this.hooks = const DriveHooks()})
    : home = config.home ?? Platform.environment['HOME'] ?? '/nonexistent';

  final DriveConfig config;
  final DriveHooks hooks;
  final String home;

  late final DriveFiles _files;
  late final DriveState _state;
  late final CancellationSignal _signal;
  final _over = Completer<void>();
  final _hard = Completer<void>();
  final _timers = <Timer>[];
  final _doneSteps = <AgentStep>[];
  HttpClient? _direct;
  bool _closed = false;
  bool _locked = false;
  bool _budgetHit = false;
  bool _busyHit = false;
  bool _slotsUnknownSaid = false;
  int _segment = 0;
  int _invocation = 0;

  /// The model calls this invocation saw cut off (the budget, a stop).
  int _abortedHere = 0;
  AutopilotLedger? _lastLedger;

  void _log(String line) {
    if (!hooks.quiet) stdout.writeln('[drive] $line');
  }

  void _event(String kind, [Map<String, Object?> data = const {}]) {
    if (_closed) return;
    _files.append(_files.events, {
      ...data,
      'at': DateTime.now().toIso8601String(),
      'invocation': _invocation,
      'kind': kind,
    });
  }

  /// Runs this invocation: a new task, or the one in DRIVE_OUT continued.
  /// Returns the summary it wrote.
  Future<Map<String, Object?>> run() async {
    try {
      return await _run();
    } finally {
      for (final t in _timers) {
        t.cancel();
      }
      _direct?.close(force: true);
      if (_locked) {
        try {
          _files.lock.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<Map<String, Object?>> _run() async {
    final now = DateTime.now();
    final files = DriveFiles(config.out);
    final hasState = files.state.existsSync();
    DriveState state;
    final String said;
    if (config.resume) {
      if (!hasState) {
        throw DriveRefusal(
          'DRIVE_RESUME=1 but ${config.out} holds no run (no state.json)',
        );
      }
      state = DriveState.fromJson(
        jsonDecode(files.state.readAsStringSync()) as Map<String, Object?>,
      );
      if (config.project != null && !p.equals(config.project!, state.project)) {
        throw DriveRefusal(
          'DRIVE_PROJECT=${config.project} is not this run\'s project '
          '(${state.project})',
        );
      }
      if (config.prompt != null && config.prompt != state.request) {
        throw const DriveRefusal(
          'DRIVE_RESUME=1 continues the run\'s own task: leave DRIVE_PROMPT '
          'out, or start a new task in a new DRIVE_OUT',
        );
      }
      if (state.status == 'stopped' &&
          state.stop?['kind'] == 'abortedCalls' &&
          state.suspended != null) {
        // Stopped because the same call did not fit the budget: a larger
        // budget is the way on, the same one would stop the same way.
        final was = (state.stop!['budgetMinutes'] as num?)?.toInt() ?? 0;
        if (config.maxMinutes <= was) {
          throw DriveRefusal(
            'the run in ${config.out} stopped because the same model call '
            'did not fit in $was min: DRIVE_MAX_MINUTES above $was '
            'continues it, or reduce the task in a new DRIVE_OUT',
          );
        }
        state
          ..status = 'paused'
          ..abortedStreak = 0;
      } else if (const {
        'completed',
        'blocked',
        'stopped',
      }.contains(state.status)) {
        throw DriveRefusal(
          'the run in ${config.out} is ${state.status}: nothing to continue. '
          'A new task needs a new DRIVE_OUT',
        );
      }
      checkProject(state.project, home: home);
      checkOut(config.out, project: state.project, home: home);
      if (config.url != null) state.url = config.url!;
      if (config.model != null) state.model = config.model!;
      said = 'Continua';
    } else {
      final project = checkProject(config.project!, home: home);
      checkOut(config.out, project: project, home: home);
      if (hasState) {
        throw DriveRefusal(
          '${config.out} already holds a run (state.json): DRIVE_RESUME=1 '
          'continues it; a new task needs a new DRIVE_OUT',
        );
      }
      state = DriveState(
        runId: 'drive-${now.toUtc().toIso8601String().replaceAll(':', '')}',
        project: project,
        request: config.prompt!,
        url: config.url ?? DriveConfig.defaultUrl,
        model: config.model ?? DriveConfig.defaultModel,
        createdAt: now,
      );
      said = config.prompt!;
    }
    Directory(config.out).createSync(recursive: true);
    _files = files;
    _lock();
    _state = state;
    _invocation = state.invocations.length + 1;
    return _invoke(said, now);
  }

  /// One invocation at a time on a record: two would write the same
  /// state. A lock whose process is gone (killed by an outer timeout) is
  /// taken over.
  void _lock() {
    final lock = _files.lock;
    if (lock.existsSync()) {
      final other = int.tryParse(lock.readAsStringSync().trim());
      if (other != null &&
          other != pid &&
          Directory('/proc/$other').existsSync()) {
        throw DriveRefusal(
          'another invocation (pid $other) is at work on ${config.out}: wait '
          'for it to end',
        );
      }
    }
    lock.writeAsStringSync('$pid');
    _locked = true;
  }

  Future<Map<String, Object?>> _invoke(String said, DateTime now) async {
    final state = _state;
    final read = hooks.settings == null
        ? readAppSettings(config.settingsFile)
        : (settings: hooks.settings!, source: 'given');
    final settings = read.settings;
    final limits = autopilotLimitsOf(settings);

    // The budget: from the start of `flutter test`, so that compiling
    // counts too.
    final flutterStart = hooks.startedAt ?? flutterTestStartedAt();
    final start = flutterStart ?? now;
    final budget = Duration(minutes: config.maxMinutes);
    final deadline = start.add(budget);
    final softAt = deadline.subtract(reserveFor(budget));
    final hardAt = deadline.subtract(const Duration(seconds: 5));

    final mode = state.status == 'new'
        ? 'new'
        : state.suspended != null
        ? 'resume'
        : 'restart';
    final carried = state.ledger == null
        ? null
        : ledgerFromJson(state.ledger!, now);
    if (state.status != 'new' && carried == null) state.round++;
    final invocation = <String, Object?>{
      'n': _invocation,
      'pid': pid,
      'startedAt': now.toIso8601String(),
      'flutterTestStartedAt': flutterStart?.toIso8601String(),
      'budgetMinutes': config.maxMinutes,
      'softStopAt': softAt.toIso8601String(),
      'hardStopAt': hardAt.toIso8601String(),
      'mode': mode,
      'said': said,
      'round': state.round,
      'ledgerCarried': carried != null,
    };
    state.invocations.add(invocation);
    _event('invocation', invocation);
    _log(
      'invocation $_invocation ($mode, round ${state.round}) on '
      '${state.project}, model ${state.model} at ${state.url}, budget '
      '${config.maxMinutes} min (soft stop ${softAt.toIso8601String()})',
    );

    // Il controllo di sicurezza, prima di qualunque esecuzione: come
    // _startAgentTask in chat, solo per un compito nuovo.
    if (mode == 'new') {
      final pipeline = AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
        coordinator: AgentCoordinator(),
      ).runPipeline(state.request);
      if (pipeline.verdict == AgentVerdict.blocked) {
        state
          ..status = 'blocked'
          ..stop = {
            'kind': 'blocked',
            'at': DateTime.now().toIso8601String(),
            'text': pipeline.summary,
          };
        invocation['endedAt'] = DateTime.now().toIso8601String();
        invocation['stop'] = 'blocked';
        _event('stop', {'stop': state.stop});
        return _persist(limits: limits, settingsSource: read.source);
      }
    }

    if (!DateTime.now().isBefore(softAt)) {
      // Compilare si è preso il budget: niente da far partire.
      state.stop = {
        'kind': 'budget',
        'at': DateTime.now().toIso8601String(),
        'text':
            'The budget (${config.maxMinutes} min, counted from the start of '
            '`flutter test`) was used up before the first model call: raise '
            'DRIVE_MAX_MINUTES.',
        'beforeStart': true,
      };
      if (state.status == 'new') {
        // Nello stesso giro: non è partito niente.
        state
          ..status = 'paused'
          ..ledger = ledgerJson(_fresh(now), now);
      }
      invocation['endedAt'] = DateTime.now().toIso8601String();
      invocation['stop'] = 'budget';
      _event('stop', {'stop': state.stop});
      return _persist(limits: limits, settingsSource: read.source);
    }

    // The timers of the budget.
    _signal = CancellationSignal();
    void soft() {
      if (_over.isCompleted) return;
      _budgetHit = true;
      _event('budget', {'text': 'soft stop: the run is asked to pause'});
      _log('budget: asking the run to pause');
      _signal.expire();
      _over.complete();
    }

    void hard() {
      if (!_hard.isCompleted) _hard.complete();
    }

    if (hooks.softStop != null) {
      unawaited(hooks.softStop!.then((_) => soft()));
    } else {
      _timers.add(Timer(softAt.difference(DateTime.now()), soft));
    }
    if (hooks.hardStop != null) {
      unawaited(hooks.hardStop!.then((_) => hard()));
    } else {
      _timers.add(Timer(hardAt.difference(DateTime.now()), hard));
    }

    // Il runner della chat in modalità Agent, senza nessuno davanti.
    final ollama = OllamaService(baseUrl: state.url, model: state.model);
    final runner = buildAgenticRunner(
      use: ModelUse.agentStep,
      ollama: ollama,
      projectPath: state.project,
      planMode: false,
      attended: false,
      // DRIVE_REVIEW=0: senza il revisore di `done`, per misurarne l'effetto.
      doneReview: Platform.environment['DRIVE_REVIEW'] != '0',
      assessRisk:
          hooks.riskCheck ??
          decisionEngineRiskCheck(
            DecisionService(timeout: const Duration(seconds: 3)),
            currentThreshold: () => settings.decisionEngineThreshold,
            unattended: true,
            onJudged: (j) => _event('risk', {
              'command': j.command,
              'probability': j.probability,
              'threshold': j.threshold,
              'ms': j.elapsed.inMilliseconds,
            }),
          ),
      wrapChat: _wrapChat,
      sourceChanges: SourceChanges(),
      features: driveCodeMapFeatures(settings),
      codeGraph: ScannerCodeGraphAccess(),
      commandFilter: (command) {
        final why = driveCommandRefusal(command, project: state.project);
        if (why != null) {
          final refused = {
            'step': state.steps + 1,
            'command': command,
            'reason': why,
          };
          state.refusedCommands.add(refused);
          _event('refused', refused);
          _log('refused command: $command ($why)');
        }
        return why;
      },
      searxngEndpoint: () => settings.researchSearxngEndpoint,
    );
    final checkpoint =
        await FileCheckpoint.load(_files.checkpoint) ??
        FileCheckpoint(id: state.runId, store: _files.checkpoint);
    runner.executor.checkpoint = checkpoint;

    state
      ..status = 'running'
      ..pendingSaid = said
      ..pendingDigest = null;
    _persist(limits: limits, settingsSource: read.source);

    // The call the budget cut off with no step done is sent again as it was:
    // a reply that long does not fit the time that is left, and nothing
    // tells the model so. The transcript may already carry the note (a
    // resume that never reached a call): once is enough. «Carries» means in
    // the turns the model is sent, not in the stored text: a turn is cut at
    // the cap before the call, and a note in the cut part was never read.
    final cutRun = state.suspended;
    final lastSent = cutRun == null
        ? const <AgentTurn>[]
        : AgenticRunner.trimConversation(
            cutRun.conversation,
            runner.maxContextChars,
            request: cutRun.request,
          );
    final nudge =
        state.abortedStreak > 0 &&
            cutRun != null &&
            !(lastSent.isNotEmpty &&
                lastSent.last.content.contains(AgenticRunner.abortedNote))
        ? AgenticRunner.abortedNote
        : null;
    if (nudge != null) {
      _event('nudge', {'text': nudge, 'abortedInARow': state.abortedStreak});
      _log('the last call was cut off: asking for a shorter reply');
    }

    final history = List<AgentTurn>.unmodifiable(state.history);
    final driver = AutopilotDriver(
      runSegment: ({resume, note, maxSteps}) {
        _segment++;
        state.segments++;
        _event('segment', {
          'segment': _segment,
          'fromTranscript': resume != null,
          'note': ?note,
          'maxSteps': ?maxSteps,
        });
        return runner.run(
          state.request,
          history: history,
          signal: _signal,
          resume: resume,
          note: note ?? (_segment == 1 ? nudge : null),
          maxSteps: maxSteps,
          onStep: (step) => _onStep(step, limits, read.source),
        );
      },
      probe: hooks.probe ?? ollama.isAnyBackendAvailable,
      // L'attesa del motore finisce anche col budget: poi decide il tetto.
      delay: (duration, signal) => Future.any([
        cancellableDelay(duration, signal),
        _over.future.then((_) => true),
      ]),
      limits: limits,
      planMode: false,
      attended: false,
      onEvent: (event) {
        _lastLedger = event.ledger;
        _event('autopilot', {
          'line': event.line,
          'waitUntil': event.waitUntil?.toIso8601String(),
          'segments': event.ledger.segments,
          'autoResumes': event.ledger.autoResumes,
        });
        _log('autopilot: ${event.line.split('\n').first}');
      },
    );

    final driving = driver.drive(
      signal: _signal,
      resume: state.suspended,
      continuing: carried,
    );
    AutopilotOutcome? outcome;
    Object? crash;
    try {
      outcome = await Future.any<AutopilotOutcome?>([
        driving,
        _hard.future.then((_) {
          // Niente più chiamate: lo strumento in corso finisce da solo.
          _signal.cancel();
          return null;
        }),
      ]);
    } catch (e, trace) {
      crash = '$e\n${_clip('$trace', 2000)}';
    }

    final ended = DateTime.now();
    invocation['endedAt'] = ended.toIso8601String();
    invocation['segments'] = _segment;
    invocation['steps'] = _doneSteps.length;
    invocation['abortedCalls'] = _abortedHere;
    // A step ends the series; a cut call with no step makes it longer (a
    // hard stop restarts from the request, not from this call: it is not
    // one of the series).
    if (_doneSteps.isNotEmpty) {
      state.abortedStreak = 0;
    } else if (_abortedHere > 0 && outcome != null) {
      state.abortedStreak++;
    }

    if (outcome == null) {
      // Fermo duro, o la run è caduta: si riparte dalla richiesta, con
      // quello che ha fatto nella memoria dell'agente (come la chat dopo un
      // riavvio). Il conto dell'autopilota va avanti: il compito è lo
      // stesso.
      final hardStop = crash == null;
      final partial = AgentRunResult(
        steps: List.of(_doneSteps),
        completed: false,
        iterations: _doneSteps.length,
        workspaceRoot: runner.executor.workspaceRoot,
      );
      _remember(said, AiChatController.historyDigestOf(partial));
      state
        ..iterations += _doneSteps.length
        ..suspended = null
        ..ledger = ledgerJson(_lastLedger ?? carried ?? _fresh(now), ended)
        ..lastLedger = state.ledger
        ..status = 'paused'
        ..stop = {
          'kind': hardStop ? 'hardStop' : 'failed',
          'at': ended.toIso8601String(),
          'text': hardStop
              ? 'Hard stop at the end of the budget with a tool call in '
                    'flight (it may still be running). The next resume '
                    'starts again from the request, with what was done in '
                    'the agent\'s history.'
              : 'The run failed: $crash',
          'resumeFrom': 'request',
        };
      _addPolicyRefusals(runner.executor.policyRefusals);
      invocation['stop'] = state.stop!['kind'];
      _event('stop', {'stop': state.stop});
      final summary = _persist(limits: limits, settingsSource: read.source);
      _closed = true;
      _log('stop: ${state.stop!['kind']} — ${state.stop!['text']}');
      return summary;
    }

    final result = outcome.result;
    final move = outcome.move;
    final ask = move is AskMove && move.kind != AskKind.planLimit ? move : null;
    final String kind;
    if (outcome.engineDown) {
      kind = 'engineDown';
    } else if (outcome.cancelled) {
      kind = 'cancelled';
    } else if (result.completed && ask == null) {
      // A prose ending is a finish for the autopilot, but the model never
      // called `done`: the record says so instead of «completed».
      kind = result.endReason == SegmentEndReason.answered
          ? 'answered'
          : 'completed';
    } else if (_busyHit && result.endReason == SegmentEndReason.ceiling) {
      kind = 'modelBusy';
    } else if (_budgetHit &&
        (result.endReason == SegmentEndReason.ceiling ||
            ask?.kind == AskKind.ceiling)) {
      kind = 'budget';
    } else if (ask != null) {
      kind = 'ask';
    } else {
      kind = 'stopped';
    }

    _remember(said, AiChatController.historyDigestOf(result));
    _addPolicyRefusals(result.policyRefusals);
    state
      ..iterations += result.iterations
      ..lastLedger = ledgerJson(outcome.ledger, ended)
      ..agentSummary = result.summary ?? state.agentSummary
      ..verdict = classifyRun(
        completed: result.completed,
        answered: result.endReason == SegmentEndReason.answered,
        lastVerifyGreen: result.verifiedGreen,
        iterations: result.iterations,
        maxIterations: runner.maxIterations,
        // The app's own Italian sentence, which the verdict reads: the
        // reasoning that ate the tokens is said as such, never as the engine
        // not answering.
        error: ask == null && result.endReason == SegmentEndReason.transport
            ? result.transportStopText
            : null,
        stopCode: ask == null ? null : stopCodeForAsk(ask.kind),
        changedSomething: result.steps.any(
          (s) => s.results.any(
            (r) => r.ok && !r.unchanged && isChangingTool(r.call.tool),
          ),
        ),
        cancelled: outcome.cancelled,
        policyRefusals: result.policyRefusals.length,
        delivery: result.delivery,
      ).toJson();
    final split = kind == 'budget' || kind == 'modelBusy';
    // The budget cut the same call again and again, with no step between:
    // another invocation would do the same, so the chain stops here.
    final stalled = kind == 'budget' && state.abortedStreak >= maxAbortedInARow;
    final stopKind = stalled ? 'abortedCalls' : kind;
    switch (kind) {
      case 'completed' || 'answered':
        state
          ..status = 'completed'
          ..suspended = null
          ..ledger = null;
      case 'engineDown':
        // Non è partito niente: la prossima riparte da dove era, nello
        // stesso giro.
        state
          ..status = 'paused'
          ..ledger = ledgerJson(outcome.ledger, ended);
      case 'cancelled':
        state
          ..status = 'stopped'
          ..suspended = null
          ..ledger = null;
      default:
        final next = result.resume;
        state
          ..status = stalled || (next == null && !split) ? 'stopped' : 'paused'
          ..suspended = next ?? (split ? state.suspended : null)
          ..ledger = split ? ledgerJson(outcome.ledger, ended) : null;
    }
    final resumable = state.status == 'paused';
    state.stop = {
      'kind': stopKind,
      'at': ended.toIso8601String(),
      'endReason': result.endReason.name,
      if (stalled) 'budgetMinutes': config.maxMinutes,
      'move': switch (move) {
        ContinueMove() => 'continue',
        RetryMove() => 'retry',
        AskMove(kind: final asked) => 'ask:${asked.name}',
        FinishMove() => 'finish',
      },
      if (kind == 'ask') 'askText': ask!.text,
      'transport': ?result.transportCauseText,
      'resumeFrom': resumable
          ? (state.suspended != null ? 'transcript' : 'request')
          : null,
      'text': switch (stopKind) {
        'completed' => result.summary ?? 'The run completed.',
        'answered' =>
          'The run answered in prose without calling done: check that '
              'everything was done.'
              '${result.summary == null ? '' : ' ${result.summary}'}',
        'abortedCalls' =>
          'La stessa chiamata non entra nel budget (${config.maxMinutes} '
              'min): ridurre il compito o alzare DRIVE_MAX_MINUTES. '
              '${state.abortedStreak} invocazioni di fila sono state '
              'interrotte a metà di una chiamata al modello, senza un passo '
              'fatto.',
        'budget' =>
          'Paused at the end of this invocation\'s budget '
              '(${config.maxMinutes} min): DRIVE_RESUME=1 continues it.',
        'modelBusy' =>
          'Paused: the model stayed busy (GET /slots) for '
              '${hooks.slotWaitCap.inMinutes} min. DRIVE_RESUME=1 continues '
              'it once it is free.',
        'engineDown' => 'The AI engine did not answer: nothing started.',
        'ask' => ask!.text,
        'cancelled' => 'Cancelled.',
        _ =>
          'Stopped (${result.endReason.name}) without completing'
              '${resumable ? ': DRIVE_RESUME=1 continues it' : ''}.',
      },
    };
    invocation['stop'] = stopKind;
    _event('stop', {'stop': state.stop});
    final summary = _persist(limits: limits, settingsSource: read.source);
    _closed = true;
    _log('stop: $stopKind — ${'${state.stop!['text']}'.split('\n').first}');
    return summary;
  }

  AutopilotLedger _fresh(DateTime now) => AutopilotLedger.start(now);

  /// The turn the chat records after a task ([AiChatController]'s
  /// `_recordAgentTurn`): what was said, and the digest; 16 turns at most.
  void _remember(String said, String digest) {
    _state.history
      ..add(AgentTurn('user', said))
      ..add(AgentTurn('assistant', digest));
    const maxTurns = 16;
    if (_state.history.length > maxTurns) {
      _state.history.removeRange(0, _state.history.length - maxTurns);
    }
    _state
      ..pendingDigest = null
      ..pendingSaid = null;
  }

  void _addPolicyRefusals(List<String> refusals) {
    for (final r in refusals) {
      _state.policyRefusals.add(r);
    }
  }

  /// One step: on disk before the next one starts.
  void _onStep(AgentStep step, AutopilotLimits limits, String source) {
    if (_closed) return;
    final state = _state;
    _doneSteps.add(step);
    state.steps++;
    final index = state.steps;
    final results = <Map<String, Object?>>[];
    for (final (i, r) in step.results.indexed) {
      state.toolCalls++;
      if (!r.ok) state.failedToolCalls++;
      final call = r.call;
      results.add({
        ...callJson(call),
        'ok': r.ok,
        if (r.unchanged) 'unchanged': true,
        if (step.partiallySeen.contains(i)) 'partiallySeen': true,
        'output': _clip(r.output, 16000),
      });
      final path = call.path?.trim();
      if (r.ok &&
          (call.tool == ToolType.writeFile || call.tool == ToolType.editFile) &&
          path != null &&
          !r.output.startsWith('PLAN:') &&
          !r.unchanged) {
        final w = state.writes.putIfAbsent(
          path,
          () => {'path': path, 'steps': <Object?>[]},
        );
        w['lastTool'] = call.tool.name;
        (w['steps']! as List).add(index);
      }
      if (call.tool == ToolType.verify) {
        final fact = classifyVerify(r);
        state.verifies.add({
          'step': index,
          'ok': r.ok,
          'kind': fact.kind.name,
          'errors': fact.errorCount,
          if (fact.first != null)
            'first': '${fact.first!.file}:${fact.first!.line}',
          'head': _clip(r.output, 600),
        });
      }
    }
    _files.append(_files.steps, {
      'step': index,
      'invocation': _invocation,
      'segment': _segment,
      'at': DateTime.now().toIso8601String(),
      'modelCalls': step.modelCalls,
      'modelMs': step.modelMs,
      // What the runner changed to get here (reasoning switched off after
      // it ate the budget), for whoever reads the record.
      'note': ?step.note,
      'assistantText': _clip(step.assistantText, 20000),
      'results': results,
    });
    state.pendingDigest = AiChatController.historyDigestOf(
      AgentRunResult(
        steps: List.of(_doneSteps),
        completed: false,
        iterations: _doneSteps.length,
      ),
    );
    _persist(limits: limits, settingsSource: source);
    final tools = [
      for (final r in step.results)
        '${r.call.tool.name}'
            '${r.call.path != null ? ' ${r.call.path}' : ''}'
            '${r.call.command != null ? ' `${_clip(r.call.command, 80)}`' : ''}'
            ' ${r.ok ? 'ok' : 'FAILED'}',
    ];
    if (step.note != null) _log('step $index: ${step.note}');
    _log(
      'step $index: ${tools.isEmpty ? '(no tool: answered)' : tools.join(' · ')}',
    );
  }

  /// The model's chat as the runner gets it: the model free first (GET
  /// /slots), then the call, recorded.
  AgentChat _wrapChat(AgentChat real) {
    final base = hooks.chat ?? real;
    return (turns, {signal}) async {
      final waited = await _waitForFreeModel(signal);
      final at = DateTime.now();
      final watch = Stopwatch()..start();
      try {
        final reply = await base(turns, signal: signal);
        _recordCall(turns, at, watch.elapsed, waited, reply: reply);
        return reply;
      } catch (e) {
        _recordCall(turns, at, watch.elapsed, waited, error: e);
        rethrow;
      }
    };
  }

  /// Waits while the model works for someone else: GET /slots every
  /// [DriveHooks.slotPoll], up to [DriveHooks.slotWaitCap] (past it, the
  /// run pauses) or the end of the budget.
  Future<Duration> _waitForFreeModel(CancellationSignal? signal) async {
    final watch = Stopwatch()..start();
    var said = false;
    while (true) {
      if (_over.isCompleted ||
          (signal?.isExpired ?? false) ||
          (signal?.isCancelled ?? false)) {
        throw const AgentRunCancelled();
      }
      final busy = await (hooks.slotsBusy ?? _slotsBusy)();
      if (busy == null && !_slotsUnknownSaid) {
        _slotsUnknownSaid = true;
        _event('slots', {'state': 'unknown'});
        _log('GET /slots cannot be read: calling the model anyway');
      }
      if (busy != true) {
        if (said) {
          _event('slots', {
            'state': 'free',
            'waitedMs': watch.elapsed.inMilliseconds,
          });
        }
        return watch.elapsed;
      }
      if (!said) {
        said = true;
        _event('slots', {'state': 'busy'});
        _log('the model is busy (GET /slots): waiting');
      }
      if (watch.elapsed >= hooks.slotWaitCap) {
        _busyHit = true;
        _event('slots', {
          'state': 'busy too long',
          'waitedMs': watch.elapsed.inMilliseconds,
        });
        _log('the model stayed busy: pausing the run');
        _signal.expire();
        throw const AgentRunCancelled();
      }
      final polled = await Future.any([
        Future<bool>.delayed(hooks.slotPoll, () => true),
        _over.future.then((_) => false),
      ]);
      if (!polled) throw const AgentRunCancelled();
    }
  }

  /// Whether a slot of the model is processing; null when /slots cannot be
  /// read. Straight to the model, never through anybody's HTTP overrides.
  Future<bool?> _slotsBusy() async {
    try {
      final uri = Uri.parse(_state.url).replace(path: '/slots');
      final client = _direct ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final slots = jsonDecode(body);
      if (slots is! List) return null;
      return slots.any((s) => s is Map && s['is_processing'] == true);
    } catch (_) {
      return null;
    }
  }

  void _recordCall(
    List<AgentTurn> turns,
    DateTime at,
    Duration took,
    Duration waited, {
    AgentChatReply? reply,
    Object? error,
  }) {
    if (_closed) return;
    final state = _state;
    state.modelCalls++;
    state.modelMs += took.inMilliseconds;
    state.waitMs += waited.inMilliseconds;
    // Una chiamata interrotta dal budget (o da un fermo) non è fallita.
    final aborted = error is AgentRunCancelled;
    if (aborted) {
      state.abortedModelCalls++;
      _abortedHere++;
    }
    if (error != null && !aborted) state.failedModelCalls++;
    if (reply?.promptTokens != null) {
      state.promptTokens = (state.promptTokens ?? 0) + reply!.promptTokens!;
    }
    if (reply?.completionTokens != null) {
      state.completionTokens =
          (state.completionTokens ?? 0) + reply!.completionTokens!;
    }
    String? system;
    if (turns.isNotEmpty && turns.first.role == 'system') {
      final hash = _fnv(turns.first.content);
      if (hash != state.systemHash) {
        state.systemHash = hash;
        system = turns.first.content;
      }
    }
    final last = turns.isEmpty ? null : turns.last;
    _files.append(_files.transcript, {
      'call': state.modelCalls,
      'invocation': _invocation,
      'segment': _segment,
      'at': at.toIso8601String(),
      'ms': took.inMilliseconds,
      'waitedMs': waited.inMilliseconds,
      'turns': turns.length,
      'chars': turns.fold<int>(0, (n, t) => n + t.content.length),
      'system': ?system,
      if (last != null)
        'lastTurn': {'role': last.role, 'content': _clip(last.content, 12000)},
      if (reply != null) 'reply': reply.text,
      if (reply != null && reply.toolCalls.isNotEmpty)
        'toolCalls': [for (final c in reply.toolCalls) callJson(c)],
      'promptTokens': ?reply?.promptTokens,
      'completionTokens': ?reply?.completionTokens,
      if (reply?.truncated ?? false) 'truncated': true,
      if (aborted) 'aborted': true,
      if (error != null && !aborted) 'error': _clip('$error', 2000),
    });
  }

  /// state.json and summary.json as they stand: the summary is returned.
  Map<String, Object?> _persist({
    required AutopilotLimits limits,
    required String settingsSource,
  }) {
    final state = _state;
    _files.write(_files.state, state.toJson());
    final resumable = state.status == 'paused';
    final lastVerify = state.verifies.isEmpty ? null : state.verifies.last;
    final summary = <String, Object?>{
      'runId': state.runId,
      'updatedAt': DateTime.now().toIso8601String(),
      'project': state.project,
      'request': state.request,
      'model': state.model,
      'url': state.url,
      'status': state.status,
      'resumable': resumable,
      'stop': state.stop,
      'verdict': state.verdict,
      'agentSummary': state.agentSummary,
      'totals': state.totals(),
      'abortedCalls': {
        'total': state.abortedModelCalls,
        'inARow': state.abortedStreak,
      },
      'invocations': state.invocations.length,
      'round': state.round,
      'writes': state.writes.values.toList(),
      'verifies': state.verifies.length,
      'lastVerify': lastVerify,
      'refusedCommands': state.refusedCommands,
      'policyRefusals': state.policyRefusals,
      'autopilot': {
        'limits': _limitsJson(limits),
        'settings': settingsSource,
        'ledger': state.lastLedger,
        'carried': state.ledger != null,
      },
      'files': {
        'summary': _files.summary.path,
        'state': _files.state.path,
        'steps': _files.steps.path,
        'transcript': _files.transcript.path,
        'events': _files.events.path,
        'checkpoint': _files.checkpoint.path,
      },
      'next': resumable
          ? 'cd ${shellQuote(Directory.current.path)} && '
                'DRIVE_OUT=${shellQuote(config.out)} DRIVE_RESUME=1 '
                'DRIVE_MAX_MINUTES=${config.maxMinutes} flutter test '
                'tool/project_agent_drive_test.dart'
          : null,
    };
    _files.write(_files.summary, summary);
    return summary;
  }
}

class _Direct extends HttpOverrides {}

void main() {
  final env = Platform.environment;
  test(
    'BrainiacPlus\'s agent on ${env['DRIVE_PROJECT'] ?? 'the run in DRIVE_OUT'}',
    () async {
      final drive = ProjectDrive(DriveConfig.fromEnvironment(env));
      // Un client vero anche se qualcuno ha messo degli HttpOverrides
      // globali (il binding dei test lo fa).
      final summary = await HttpOverrides.runWithHttpOverrides(
        drive.run,
        _Direct(),
      );
      final stop = summary['stop'] as Map?;
      stdout.writeln(
        '[drive] ${summary['status']}: ${stop?['kind']} — '
        '${'${stop?['text']}'.split('\n').first}\n'
        '[drive] summary: ${(summary['files'] as Map)['summary']}'
        '${summary['next'] == null ? '' : '\n[drive] continue: ${summary['next']}'}',
      );
      if (summary['status'] == 'blocked') {
        fail('the safety pipeline blocked the task: ${stop?['text']}');
      }
      if (stop?['kind'] == 'failed') fail('the run failed: ${stop?['text']}');
    },
    skip: driveRequested(env)
        ? false
        : 'runs only with a task: DRIVE_PROMPT, DRIVE_PROMPT_FILE or '
              'DRIVE_RESUME (see the header)',
    timeout: Timeout.none,
  );
}
