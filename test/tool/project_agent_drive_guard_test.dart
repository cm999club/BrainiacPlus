/// The guards of the headless driver of BrainiacPlus's agent
/// (tool/project_agent_drive_test.dart), in the gate and without a model:
/// how it reads its environment, what it refuses to work on, that every
/// step reaches the disk and a resumed invocation continues the same run,
/// and that the project's perimeter holds.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/project_agent_drive_test.dart' as drive;

Directory _temp(String name) {
  final dir = Directory.systemTemp.createTempSync(name);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// A home folder with a project in it (a `.brainiac` folder is its marker:
/// no toolchain, so no real verify runs) and a place for the record.
({String home, String project, String out}) _world() {
  final home = _temp('drive-home').path;
  final project = p.join(home, 'projects', 'demo');
  Directory(p.join(project, '.brainiac')).createSync(recursive: true);
  File(p.join(project, 'notes.txt')).writeAsStringSync('appunti\n');
  return (home: home, project: project, out: p.join(home, 'drive-out'));
}

/// The model, scripted: each reply sees the conversation it was sent.
class _Script {
  _Script(this.replies);

  final List<Future<AgentChatReply> Function(List<AgentTurn> turns)> replies;
  final seen = <List<AgentTurn>>[];

  AgentChat get chat => (turns, {signal}) async {
    seen.add(List.of(turns));
    if (replies.isEmpty) throw StateError('the script ran out');
    return replies.removeAt(0)(turns);
  };
}

Future<AgentChatReply> Function(List<AgentTurn>) _calls(
  List<AgentToolCall> calls, {
  void Function()? before,
}) => (_) async {
  before?.call();
  return AgentChatReply(
    '',
    toolCalls: calls,
    promptTokens: 100,
    completionTokens: 10,
  );
};

/// The model closes the task.
Future<AgentChatReply> _done(List<AgentTurn> turns) async =>
    const AgentChatReply(
      '',
      toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'Fatto.')],
    );

/// A model call that the budget cuts off while the model answers: the soft
/// stop fires, and the call ends the way a real one does on an expired
/// signal.
Future<AgentChatReply> Function(List<AgentTurn>) _cutByTheBudget(
  Completer<void> budget,
) => (_) async {
  budget.complete();
  await Future<void>.delayed(Duration.zero);
  throw const AgentRunCancelled();
};

/// The words of the nudge after a call that was cut off.
const _shorterNudge = 'interrupted by the time limit';

const _fastSettings = ExtendedAppSettings();

drive.DriveHooks _hooks(
  _Script script, {
  Future<void>? softStop,
  Future<void>? hardStop,
  Future<bool?> Function()? slotsBusy,
  Duration slotWaitCap = const Duration(minutes: 10),
  ExtendedAppSettings settings = _fastSettings,
}) => drive.DriveHooks(
  chat: script.chat,
  probe: () async => true,
  slotsBusy: slotsBusy ?? () async => false,
  slotPoll: const Duration(milliseconds: 1),
  slotWaitCap: slotWaitCap,
  softStop: softStop ?? Completer<void>().future,
  hardStop: hardStop ?? Completer<void>().future,
  riskCheck: (_) async => null,
  settings: settings,
  startedAt: DateTime.now(),
  quiet: true,
);

Map<String, Object?> _json(File f) =>
    jsonDecode(f.readAsStringSync()) as Map<String, Object?>;

void main() {
  group('the environment', () {
    test('defaults: the local Qwen on 8081, nine minutes, a new run', () {
      final w = _world();
      final c = drive.DriveConfig.fromEnvironment({
        'HOME': w.home,
        'DRIVE_PROJECT': w.project,
        'DRIVE_PROMPT': ' elenca i file ',
        'DRIVE_OUT': w.out,
      });
      expect(c.project, w.project);
      expect(c.prompt, 'elenca i file');
      expect(c.out, w.out);
      expect(c.url, isNull, reason: 'the default, or the run\'s own');
      expect(c.model, isNull);
      expect(drive.DriveConfig.defaultUrl, 'http://127.0.0.1:8081');
      expect(drive.DriveConfig.defaultModel, 'qwen3.8-27b');
      expect(c.maxMinutes, 9);
      expect(c.resume, isFalse);
      expect(
        c.settingsFile,
        p.join(
          w.home,
          '.local/share/com.cm999club.brainiac_plus/shared_preferences.json',
        ),
      );
    });

    test('the task from a file, the URL without a scheme, the minutes', () {
      final w = _world();
      final file = File(p.join(w.home, 'task.md'))
        ..writeAsStringSync('\nmigliora il README\n');
      final c = drive.DriveConfig.fromEnvironment({
        'HOME': w.home,
        'DRIVE_PROJECT': w.project,
        'DRIVE_PROMPT_FILE': file.path,
        'DRIVE_OUT': w.out,
        'DRIVE_URL': '127.0.0.1:9000',
        'DRIVE_MODEL': 'altro',
        'DRIVE_MAX_MINUTES': '3',
      });
      expect(c.prompt, 'migliora il README');
      expect(c.url, 'http://127.0.0.1:9000');
      expect(c.model, 'altro');
      expect(c.maxMinutes, 3);
    });

    test('a resume needs neither a task nor a project', () {
      final w = _world();
      final c = drive.DriveConfig.fromEnvironment({
        'HOME': w.home,
        'DRIVE_OUT': w.out,
        'DRIVE_RESUME': '1',
      });
      expect(c.resume, isTrue);
      expect(c.project, isNull);
      expect(c.prompt, isNull);
    });

    test('refuses what it cannot read for certain', () {
      final w = _world();
      final empty = File(p.join(w.home, 'empty.md'))..writeAsStringSync('  ');
      final base = {
        'HOME': w.home,
        'DRIVE_PROJECT': w.project,
        'DRIVE_PROMPT': 'x',
        'DRIVE_OUT': w.out,
      };
      for (final (change, why) in [
        ({'DRIVE_OUT': ''}, 'DRIVE_OUT'),
        ({'DRIVE_OUT': 'relative/out'}, 'relative'),
        ({'DRIVE_OUT': '~/out'}, '~'),
        ({'DRIVE_PROMPT_FILE': empty.path}, 'once'),
        ({'DRIVE_PROMPT': '', 'DRIVE_PROMPT_FILE': empty.path}, 'empty'),
        (
          {'DRIVE_PROMPT': '', 'DRIVE_PROMPT_FILE': '${w.home}/missing'},
          'does not exist',
        ),
        ({'DRIVE_PROMPT': ''}, 'name the task'),
        ({'DRIVE_MAX_MINUTES': '0'}, 'whole minutes'),
        ({'DRIVE_MAX_MINUTES': '121'}, 'whole minutes'),
        ({'DRIVE_MAX_MINUTES': 'nove'}, 'whole minutes'),
        ({'DRIVE_URL': 'http://192.168.1.5:8081'}, 'loopback'),
        ({'DRIVE_URL': 'https://api.example.com'}, 'loopback'),
        ({'DRIVE_URL': 'ftp://127.0.0.1:8081'}, 'loopback'),
        ({'DRIVE_RESUME': 'forse'}, 'DRIVE_RESUME'),
      ]) {
        expect(
          () => drive.DriveConfig.fromEnvironment({...base, ...change}),
          throwsA(
            isA<drive.DriveRefusal>().having(
              (e) => e.reason,
              'reason',
              contains(why),
            ),
          ),
          reason: '$change',
        );
      }
    });

    test('runs only when a task is named', () {
      expect(drive.driveRequested({}), isFalse);
      expect(drive.driveRequested({'DRIVE_PROMPT': '  '}), isFalse);
      expect(drive.driveRequested({'DRIVE_PROMPT': 'x'}), isTrue);
      expect(drive.driveRequested({'DRIVE_PROMPT_FILE': '/x'}), isTrue);
      expect(drive.driveRequested({'DRIVE_RESUME': '1'}), isTrue);
    });

    test('the app\'s settings give the ceilings, read and never written', () {
      final w = _world();
      final prefs = File(p.join(w.home, 'shared_preferences.json'))
        ..writeAsStringSync(
          jsonEncode({
            'flutter.extended_app_settings': jsonEncode({
              'autopilotEnabled': true,
              'autopilotMaxMinutes': 45,
              'autopilotMaxSegments': 5,
              'autopilotMaxGeneratedK': 600,
            }),
          }),
        );
      final before = prefs.readAsStringSync();
      final read = drive.readAppSettings(prefs.path);
      final limits = drive.autopilotLimitsOf(read.settings);
      expect(read.source, prefs.path);
      expect(limits.maxMinutes, 45);
      expect(limits.maxSegments, 5);
      expect(limits.maxGeneratedTokens, 600000);
      expect(prefs.readAsStringSync(), before);

      final none = drive.readAppSettings(p.join(w.home, 'missing.json'));
      expect(none.source, 'defaults');
      expect(drive.autopilotLimitsOf(none.settings).maxMinutes, 90);
    });

    test('the budget keeps a reserve for a tool call in flight', () {
      expect(
        drive.reserveFor(const Duration(minutes: 9)),
        const Duration(seconds: 90),
      );
      expect(
        drive.reserveFor(const Duration(minutes: 1)),
        const Duration(seconds: 15),
      );
      expect(
        drive.reserveFor(const Duration(minutes: 5)),
        const Duration(minutes: 1),
      );
      final started = drive.flutterTestStartedAt();
      if (started != null) {
        expect(started.isBefore(DateTime.now()), isTrue);
      }
    });
  });

  group('refusal without a project', () {
    test('nothing that is not a project, and nothing is written', () {
      final w = _world();
      final sandbox = p.join(w.home, 'BrainiacPlus', 'agent_workspace');
      Directory(sandbox).createSync(recursive: true);
      final bare = p.join(w.home, 'bare');
      Directory(bare).createSync();
      final appData = p.join(
        w.home,
        '.local/share/com.cm999club.brainiac_plus/proj',
      );
      Directory(p.join(appData, '.git')).createSync(recursive: true);
      for (final (project, why) in [
        (p.join(w.home, 'missing'), 'not a folder'),
        (w.home, 'not a project'),
        (sandbox, 'sandbox'),
        (bare, 'no project markers'),
        (appData, 'app\'s own data'),
      ]) {
        final run = drive.ProjectDrive(
          drive.DriveConfig(
            out: w.out,
            project: project,
            prompt: 'x',
            home: w.home,
          ),
          hooks: _hooks(_Script([])),
        );
        expect(
          run.run,
          throwsA(
            isA<drive.DriveRefusal>().having(
              (e) => e.reason,
              'reason',
              contains(why),
            ),
          ),
          reason: project,
        );
      }
      expect(Directory(w.out).existsSync(), isFalse);
    });

    test('a record inside the project or the app\'s data is refused', () {
      final w = _world();
      for (final (out, why) in [
        (p.join(w.project, 'drive'), 'inside the project'),
        (w.project, 'inside the project'),
        (p.join(w.home, '.brainiac', 'drive'), 'app\'s data'),
        (w.home, 'give the record a folder'),
      ]) {
        final run = drive.ProjectDrive(
          drive.DriveConfig(
            out: out,
            project: w.project,
            prompt: 'x',
            home: w.home,
          ),
          hooks: _hooks(_Script([])),
        );
        expect(
          run.run,
          throwsA(
            isA<drive.DriveRefusal>().having(
              (e) => e.reason,
              'reason',
              contains(why),
            ),
          ),
          reason: out,
        );
      }
      expect(Directory(p.join(w.project, 'drive')).existsSync(), isFalse);
    });

    test('one invocation at a time on a record; a dead one\'s lock is '
        'taken over', () async {
      final w = _world();
      Directory(w.out).createSync(recursive: true);
      final lock = drive.DriveFiles(w.out).lock;
      // pid 1 is always alive.
      lock.writeAsStringSync('1');
      final config = drive.DriveConfig(
        out: w.out,
        project: w.project,
        prompt: 'x',
        home: w.home,
      );
      await expectLater(
        drive.ProjectDrive(config, hooks: _hooks(_Script([]))).run(),
        throwsA(
          isA<drive.DriveRefusal>().having(
            (e) => e.reason,
            'reason',
            contains('pid 1'),
          ),
        ),
      );
      expect(drive.DriveFiles(w.out).state.existsSync(), isFalse);

      lock.writeAsStringSync('999999999');
      final done = await drive.ProjectDrive(
        config,
        hooks: _hooks(
          _Script([
            (turns) async => const AgentChatReply(
              '',
              toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'ok')],
            ),
          ]),
        ),
      ).run();
      expect(done['status'], 'completed');
      expect(lock.existsSync(), isFalse, reason: 'released at the end');
    });

    test('a resume needs a run to continue', () {
      final w = _world();
      final run = drive.ProjectDrive(
        drive.DriveConfig(out: w.out, resume: true, home: w.home),
        hooks: _hooks(_Script([])),
      );
      expect(
        run.run,
        throwsA(
          isA<drive.DriveRefusal>().having(
            (e) => e.reason,
            'reason',
            contains('holds no run'),
          ),
        ),
      );
    });
  });

  group('the command guard of the driver', () {
    const project = '/home/u/progetti/demo';
    String? refusal(String c) => drive.driveCommandRefusal(c, project: project);

    test('lets the project\'s own commands through', () {
      for (final ok in [
        'flutter test',
        'flutter analyze --no-pub 2>&1',
        "cd '/home/u/progetti/demo' && flutter test --no-pub 2>&1",
        'git status --porcelain',
        'grep -rn "kill" lib',
        'dart format lib test > /dev/null',
        'curl -s https://pub.dev/api/packages/flame',
        'flutter build apk --debug',
      ]) {
        expect(refusal(ok), isNull, reason: ok);
      }
    });

    test('refuses what stops processes, never returns, or leaves', () {
      for (final (bad, why) in [
        ('pkill -f brainiac_plus', 'stops processes'),
        ('sudo killall flutter', 'stops processes'),
        ('ls && kill -9 1678880', 'stops processes'),
        ('ps aux | xargs kill', 'stops processes'),
        ('systemctl --user stop x', 'stops processes'),
        ('docker stop llamacpp', 'stops containers'),
        ('flutter run -d linux', 'never returns'),
        ('timeout 5 flutter run', 'never returns'),
        ('adb logcat', 'never returns'),
        ('tail -f build.log', 'never returns'),
        ('cat ~/.brainiac/knowledge_graph.json', 'home folder'),
        (r'ls $HOME', 'home folder'),
        ('cp lib/a.dart ../other/', 'climbs out'),
        ('cat /etc/passwd', 'outside the project'),
        ('rm /home/u/progetti/other/x', 'outside the project'),
      ]) {
        expect(refusal(bad), contains(why), reason: bad);
      }
    });

    test('lets sed and awk scripts through: a script is not a path', () {
      for (final ok in [
        "sed -i 's#/old/#/new/#' lib/a.dart",
        'sed -e "/^import/d" lib/a.dart',
        r"awk '/^\/\//{next}1' lib/a.dart",
        // The command that was refused as «reaches outside the project
        // (/.withValues)»: the script's replacement follows a «)».
        r"sed -i -E 's/\.withOpacity\(([^()]*)\)/.withValues(…)/g' lib/a.dart",
        // Options in front of the script, a value after the option letter,
        // a pipe in front: the script is still the program, not a path.
        "sed -n -e '/^void main/p' lib/a.dart",
        "sed -ne '/^import/p' lib/a.dart",
        "sed -s -e '/x/d' -e '/y/d' lib/a.dart lib/b.dart",
        "awk -F '/' '{print \$1}' lib/a.dart",
        "ls lib | xargs sed -i '/^\\/\\//d'",
        // Inside single quotes a $ is only a $: awk's fields are not shell.
        r"awk '{print $0}' lib/a.dart",
        r"awk '{print $(NF-1)}' lib/a.dart",
        // The separator attached to -F, quoted: «/» is not a path.
        r"awk -F'/' '{print $1}' lib/a.dart",
        r'awk -F"/" '
            r"'{print $1}' lib/a.dart",
        // sed behind a word that is not the command: find -exec, a loop, an
        // if, xargs with an option that takes a value.
        r"find lib -name '*.dart' -exec sed -i -E "
            r"'s/\.withOpacity\(([^()]*)\)/.withValues(…)/g' {} +",
        r"find lib -execdir sed -i 's#/old/#/new/#' {} \;",
        r"for f in lib/*.dart; do sed -i -E "
            r"'s/\.withOpacity\(([^()]*)\)/.withValues(…)/g' $f; done",
        r"if grep -q old lib/a.dart; then sed -i 's#/old/#/new/#' lib/a.dart; fi",
        r"ls lib | xargs -I % sed -i -E "
            r"'s/\.withOpacity\(([^()]*)\)/.withValues(…)/g' lib/%",
        r"ls lib | xargs -n 1 sed -i 's#/old/#/new/#'",
        // The other names of the same programs.
        "gsed -i 's#/old/#/new/#' lib/a.dart",
        r"gawk '/^\/\//{next}1' lib/a.dart",
        r"mawk '/^\/\//{next}1' lib/a.dart",
        r"nawk '/^\/\//{next}1' lib/a.dart",
      ]) {
        expect(refusal(ok), isNull, reason: ok);
      }
    });

    test('refuses what it cannot read: substitution, eval, a shell -c', () {
      for (final bad in [
        r'$(echo kill) -9 123',
        r'cat $(echo /etc/passwd)',
        'cat `echo ~`',
        r'ls ${HOME:-/x}',
        'eval "cat /etc/passwd"',
        "sh -c 'rm -rf ..'",
        r'bash -c "$CMD"',
        r'cat $PWD/../x',
        'exec cat /etc/hosts',
        r'cat $OLDPWD/x',
        r'echo $0',
        'source env.sh',
        '. ./env.sh',
        'sudo -E bash -lc "ls"',
        'dash -c ls',
        'zsh -c ls',
        'ls && eval ls',
        // Quotes do not make a substitution safe: double quotes run it.
        r'echo "$(date)"',
      ]) {
        expect(refusal(bad), contains('cannot read'), reason: bad);
      }
    });

    test('still refuses a path that is a sed file argument', () {
      for (final bad in [
        'sed -i s/a/b/ /etc/hosts',
        'sed -n -e p /etc/hosts',
        "sed -n '1p' '/etc/hosts'",
        "sed 's/a/b/' lib/a.dart > /etc/x",
        "awk '{print}' /etc/hosts",
        'sed -f /etc/x lib/a.dart',
        "ls lib | xargs sed -i 's/a/b/' /home/u/progetti/other/x.dart",
        // A script that is not the first word: the second is a file.
        "sed 's/a/b/' /etc/hosts",
        // The same file argument behind find -exec, a loop, xargs -I, gsed.
        "find lib -exec sed -i 's/a/b/' /etc/hosts {} +",
        'for f in a; do sed -i s/a/b/ /etc/hosts; done',
        "ls lib | xargs -I % sed -i 's/a/b/' /etc/hosts",
        "gsed -i 's/a/b/' /etc/hosts",
        "awk -F'/' '{print}' /etc/hosts",
        'awk -F"/" '
            r"'{print}' /etc/hosts",
      ]) {
        expect(refusal(bad), contains('outside the project'), reason: bad);
      }
    });

    test('a comment is not shell text: a quote in it opens nothing', () {
      // An apostrophe in a comment (Italian elision, English «don't») used
      // to open a single-quote run that swallowed the next lines into one
      // word, so the commands on them reached no check.
      for (final (bad, why) in [
        ("# don't leave it running\npkill -f brainiac_plus", 'stops processes'),
        ("# l'utente non deve vederlo\npkill -f brainiac_plus", 'stops'),
        // Two apostrophes: the span between them was blanked as «quoted».
        ("# l'utente e l'altro\nkillall flutter", 'stops processes'),
        ("# don't leave it running\nflutter run -d linux", 'never returns'),
        ("# don't wait\ntail -f build.log", 'never returns'),
        ("# don't\ndocker stop llamacpp", 'stops containers'),
        ('# say "hi\npkill -f brainiac_plus', 'stops processes'),
        ('# say "hi\nflutter run -d linux', 'never returns'),
        ("# l'utente\neval ls", 'cannot read'),
        ("# l'utente\nsh -c ls", 'cannot read'),
        ("# l'utente\nexec ls", 'cannot read'),
        ("# l'utente\necho `date`", 'cannot read'),
        ("# l'utente\ncat /etc/hosts", 'outside the project'),
        // After a command, and after a separator.
        ("ls # l'utente\npkill x", 'stops processes'),
        ("ls;# l'utente\npkill x", 'stops processes'),
        // The command in front of the comment is still read.
        ("pkill -f x # l'utente", 'stops processes'),
      ]) {
        expect(refusal(bad), contains(why), reason: bad);
      }
      // A # inside a word is not a comment, and one in quotes is text.
      for (final bad in [
        'echo a#b; pkill x',
        'echo "#"; pkill x',
        "echo '#'; pkill x",
        r'echo $#; pkill x',
      ]) {
        expect(refusal(bad), contains('stops processes'), reason: bad);
      }
      expect(refusal("# l'utente\nflutter test --no-pub"), isNull);
    });

    test('a here-document body is data, not commands, and hides nothing', () {
      for (final (bad, why) in [
        // An apostrophe in the body, then a command that is refused.
        (
          "cat > notes.md <<EOF\nit's fine\nEOF\nflutter run -d linux",
          'never returns',
        ),
        ("cat > notes.md <<'EOF'\nit's fine\nEOF\npkill -f x", 'stops'),
        ('cat > notes.md <<"EOF"\nit\'s fine\nEOF\npkill -f x', 'stops'),
        ("cat > notes.md << EOF\nit's fine\nEOF\npkill -f x", 'stops'),
        ("cat > notes.md <<-EOF\n\tit's fine\n\tEOF\npkill -f x", 'stops'),
        // Two here-documents on one line.
        ("cat <<A <<B\nit's\nA\nl'altro\nB\npkill -f x", 'stops'),
        // The command after the here-document marker, on the same line.
        ("cat <<EOF | pkill -f x\nit's\nEOF\nls", 'stops processes'),
        // An unquoted delimiter: the shell expands the body.
        ('cat <<EOF\n\$(pkill x)\nEOF', 'cannot read'),
        ('cat <<EOF\n`date`\nEOF', 'cannot read'),
      ]) {
        expect(refusal(bad), contains(why), reason: bad);
      }
      for (final ok in [
        // The body names a stopper, an apostrophe, a substitution: text.
        "cat > notes.md <<'EOF'\nwe should pkill it's later\nEOF\nflutter test",
        "cat > notes.md <<EOF\nwe should pkill it's later\nEOF\nflutter test",
        "cat > notes.md <<'EOF'\n\$(pkill x) and `date`\nEOF\nflutter test",
        "cat > notes.md <<-EOF\n\tflutter run\n\tEOF\nflutter test",
      ]) {
        expect(refusal(ok), isNull, reason: ok);
      }
    });

    test('a shell that reads its program from the input runs unread text', () {
      for (final bad in [
        'bash <<EOF\npkill x\nEOF',
        "sh <<'EOF'\nls\nEOF",
        'bash <<< "pkill x"',
        'bash << EOF\npkill x\nEOF',
        'sudo bash -s <<EOF\npkill x\nEOF',
        'cat <<EOF | bash\nls\nEOF',
        'echo ls | sh',
        'echo ls | sudo bash -s',
        'zsh 2>&1',
      ]) {
        expect(refusal(bad), contains('cannot read'), reason: bad);
      }
      for (final ok in [
        'bash scripts/build.sh',
        'sh ./gradlew build',
        'bash -x scripts/build.sh 2>&1',
        'bash < scripts/build.sh',
        // A here-document given to a script is its input, data.
        'bash scripts/answer.sh <<EOF\nyes\nEOF',
        'bash --version',
      ]) {
        expect(refusal(ok), isNull, reason: ok);
      }
    });

    test('refuses a quote or a here-document that never closes', () {
      for (final bad in [
        "echo 'abc\npkill x",
        'echo "abc\npkill x',
        "echo \$'abc\npkill x",
        "echo don't\nflutter run",
        'cat <<EOF\nno end',
        'cat <<EOF',
        "cat <<'EOF'\nit's\nEOT",
      ]) {
        expect(refusal(bad), contains('cannot read'), reason: bad);
      }
    });

    test('finds the command behind a reserved word, an option or find', () {
      for (final (bad, why) in [
        ('for p in 1 2; do kill -9 \$p; done', 'stops processes'),
        ('if true; then pkill -f x; fi', 'stops processes'),
        ('while true; do flutter run; done', 'never returns'),
        ('! kill 1', 'stops processes'),
        ('{ kill 1; }', 'stops processes'),
        ('true && ! pkill x', 'stops processes'),
        ('if true; then eval ls; fi', 'cannot read'),
        // The value of a wrapper's option is not the command.
        ('sudo -u root kill 1', 'stops processes'),
        ('sudo -u root -g wheel pkill x', 'stops processes'),
        ('timeout -s KILL 5 flutter run', 'never returns'),
        ('ls | xargs -I % kill %', 'stops processes'),
        ('ls | xargs -n 1 pkill', 'stops processes'),
        ('env -u HOME pkill x', 'stops processes'),
        // find -exec runs a command of its own.
        (r'find . -exec pkill -f x {} \;', 'stops processes'),
        ("find . -execdir sh -c 'ls' {} +", 'cannot read'),
        ('find . -exec tail -f {} +', 'never returns'),
        (r'find . -ok kill {} \;', 'stops processes'),
      ]) {
        expect(refusal(bad), contains(why), reason: bad);
      }
      for (final ok in [
        'find lib -name "*.dart" -exec grep -l kill {} +',
        'for f in lib/*.dart; do dart format \$f; done',
        'sudo -u root ls',
      ]) {
        expect(refusal(ok), isNull, reason: ok);
      }
    });
  });

  group('the record and the resume', () {
    test('a run that ends in prose is answered, not completed', () async {
      // The model wrote the file and then talked instead of calling
      // `done`: the record keeps «completed» as the status (nothing is
      // left to resume) but says the run answered without declaring
      // itself finished, and the verdict is not «done».
      final w = _world();
      final script = _Script([
        _calls([
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'docs/piano.md',
            content: '# Piano\n',
          ),
        ]),
        (turns) async => const AgentChatReply('Il piano è scritto.'),
      ]);
      final summary = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'scrivi il piano',
          home: w.home,
        ),
        hooks: _hooks(script),
      ).run();

      expect(summary['status'], 'completed');
      expect(summary['resumable'], isFalse);
      final stop = summary['stop']! as Map;
      expect(stop['kind'], 'answered');
      expect(stop['endReason'], 'answered');
      expect('${stop['text']}', contains('done'));
      final verdict = summary['verdict']! as Map;
      expect(verdict['stopCode'], 'answered');
      expect(verdict['verdict'], 'passedWithConditions');
      final stops = [
        for (final e in drive.DriveFiles.readLines(
          drive.DriveFiles(w.out).events,
        ))
          if (e['kind'] == 'stop') (e['stop']! as Map)['kind'],
      ];
      expect(stops, ['answered']);
    });

    test('every step on disk; a stop at the budget resumes from the '
        'transcript, under the same autopilot count', () async {
      final w = _world();
      final budget = Completer<void>();
      final first = _Script([
        _calls([const AgentToolCall(tool: ToolType.listDir, path: '.')]),
        _calls([
          const AgentToolCall(tool: ToolType.readFile, path: 'notes.txt'),
        ]),
        _calls(
          [
            const AgentToolCall(
              tool: ToolType.writeFile,
              path: 'docs/piano.md',
              content: '# Piano\n',
            ),
          ],
          // The budget runs out while the model answers: the run pauses
          // before its next call.
          before: budget.complete,
        ),
      ]);
      final config = drive.DriveConfig(
        out: w.out,
        project: w.project,
        prompt: 'scrivi il piano',
        home: w.home,
      );
      final one = await drive.ProjectDrive(
        config,
        hooks: _hooks(first, softStop: budget.future),
      ).run();

      final files = drive.DriveFiles(w.out);
      expect(one['status'], 'paused');
      expect(one['resumable'], isTrue);
      expect((one['stop']! as Map)['kind'], 'budget');
      expect((one['stop']! as Map)['resumeFrom'], 'transcript');
      expect(
        (one['stop']! as Map).containsKey('askText'),
        isFalse,
        reason: 'the autopilot\'s ceiling line is not the driver\'s budget',
      );
      final stops = [
        for (final e in drive.DriveFiles.readLines(
          drive.DriveFiles(w.out).events,
        ))
          if (e['kind'] == 'stop') (e['stop']! as Map)['kind'],
      ];
      expect(stops, ['budget']);
      expect(
        File(p.join(w.project, 'docs/piano.md')).readAsStringSync(),
        '# Piano\n',
      );
      final steps = drive.DriveFiles.readLines(files.steps);
      expect([for (final s in steps) s['step']], [1, 2, 3]);
      expect(
        ((steps[2]['results']! as List).single as Map)['path'],
        'docs/piano.md',
      );
      final calls = drive.DriveFiles.readLines(files.transcript);
      expect(calls, hasLength(3));
      expect('${calls.first['system']}', contains('PROJECT CONTEXT'));
      expect(calls[1].containsKey('system'), isFalse, reason: 'recorded once');
      expect((one['totals']! as Map)['promptTokens'], 300);
      expect((one['totals']! as Map)['steps'], 3);
      expect(
        (one['writes']! as List).single,
        containsPair('path', 'docs/piano.md'),
      );
      expect(
        File(p.join(files.checkpoint.path, 'manifest.json')).existsSync(),
        isTrue,
      );
      final state = _json(files.state);
      final suspended = state['suspended']! as Map;
      final conversation = suspended['conversation']! as List;
      expect((conversation.first as Map)['role'], 'system');
      expect(
        (conversation[suspended['request']! as int] as Map)['content'],
        'scrivi il piano',
      );
      expect(state['ledger'], isNotNull, reason: 'split by the driver');

      // A new task in the same record is refused: one run per DRIVE_OUT.
      expect(
        drive.ProjectDrive(config, hooks: _hooks(_Script([]))).run,
        throwsA(isA<drive.DriveRefusal>()),
      );

      final second = _Script([
        (turns) async {
          return const AgentChatReply(
            '',
            toolCalls: [
              AgentToolCall(tool: ToolType.done, summary: 'Piano scritto.'),
            ],
          );
        },
      ]);
      final two = await drive.ProjectDrive(
        drive.DriveConfig(out: w.out, resume: true, home: w.home),
        hooks: _hooks(second),
      ).run();

      // The resumed call carries the first invocation's transcript.
      final sent = second.seen.single;
      expect(sent.first.content, (conversation.first as Map)['content']);
      expect(
        sent.last.content,
        isNot(contains(_shorterNudge)),
        reason: 'no call was cut off: the budget ended between two calls',
      );
      expect((one['abortedCalls']! as Map)['inARow'], 0);
      expect(
        sent.any(
          (t) => t.role == 'assistant' && t.content.contains('docs/piano.md'),
        ),
        isTrue,
      );
      expect(two['status'], 'completed');
      expect(two['resumable'], isFalse);
      expect(two['agentSummary'], 'Piano scritto.');
      expect(two['invocations'], 2);
      expect((two['totals']! as Map)['steps'], 4);
      expect((two['totals']! as Map)['modelCalls'], 4);
      expect(
        [for (final s in drive.DriveFiles.readLines(files.steps)) s['step']],
        [1, 2, 3, 4],
      );
      final ledger = (two['autopilot']! as Map)['ledger']! as Map;
      expect(ledger['segments'], 2, reason: 'one count over both invocations');
      final history = (_json(files.state)['history']! as List).cast<Map>();
      expect([for (final t in history) t['content']].first, 'scrivi il piano');
      expect('${history[1]['content']}', contains('Wrote: docs/piano.md'));
      expect(history[2]['content'], 'Continua');

      expect(
        drive.ProjectDrive(
          drive.DriveConfig(out: w.out, resume: true, home: w.home),
          hooks: _hooks(_Script([])),
        ).run,
        throwsA(
          isA<drive.DriveRefusal>().having(
            (e) => e.reason,
            'reason',
            contains('completed'),
          ),
        ),
      );
    });

    test('a hard stop with a call in flight resumes from the request, with '
        'what was done in the agent\'s history', () async {
      final w = _world();
      final hard = Completer<void>();
      final first = _Script([
        _calls([
          const AgentToolCall(tool: ToolType.readFile, path: 'notes.txt'),
        ]),
        (turns) {
          hard.complete();
          return Completer<AgentChatReply>().future;
        },
      ]);
      final one = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'leggi gli appunti',
          home: w.home,
        ),
        hooks: _hooks(first, hardStop: hard.future),
      ).run();
      expect(one['status'], 'paused');
      expect((one['stop']! as Map)['kind'], 'hardStop');
      expect((one['stop']! as Map)['resumeFrom'], 'request');
      expect(_json(drive.DriveFiles(w.out).state)['suspended'], isNull);

      final second = _Script([
        (turns) async => const AgentChatReply(
          '',
          toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'Letti.')],
        ),
      ]);
      final two = await drive.ProjectDrive(
        drive.DriveConfig(out: w.out, resume: true, home: w.home),
        hooks: _hooks(second),
      ).run();
      final sent = second.seen.single;
      expect(sent[1].content, 'leggi gli appunti');
      expect(sent[2].role, 'assistant');
      expect(sent[2].content, contains('Stopped after 1 steps'));
      expect(sent[2].content, contains('notes.txt'));
      expect(sent.last.content, 'leggi gli appunti');
      expect(two['status'], 'completed');
    });

    test('a resume after an aborted call nudges for a shorter reply', () async {
      // The budget ran out while the model was answering its first call:
      // nothing was done, and the same call, sent again as it was, would
      // run out the same budget. The resume says so to the model.
      final w = _world();
      final budget = Completer<void>();
      final first = _Script([_cutByTheBudget(budget)]);
      final one = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'scrivi il piano',
          home: w.home,
        ),
        hooks: _hooks(first, softStop: budget.future),
      ).run();

      expect(one['status'], 'paused');
      expect((one['stop']! as Map)['kind'], 'budget');
      expect((one['totals']! as Map)['steps'], 0);
      expect((one['totals']! as Map)['abortedModelCalls'], 1);
      expect(one['abortedCalls'], {'total': 1, 'inARow': 1});
      expect(
        first.seen.single.last.content,
        isNot(contains(_shorterNudge)),
        reason: 'a new run has nothing to be nudged about',
      );
      final files = drive.DriveFiles(w.out);
      final invocations = (_json(files.state)['invocations']! as List)
          .cast<Map>();
      expect(invocations.single['abortedCalls'], 1);
      expect(invocations.single['steps'], 0);

      final second = _Script([
        (turns) async => const AgentChatReply(
          '',
          toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'Fatto.')],
        ),
      ]);
      final two = await drive.ProjectDrive(
        drive.DriveConfig(out: w.out, resume: true, home: w.home),
        hooks: _hooks(second),
      ).run();

      final sent = second.seen.single;
      expect(sent.last.role, 'user');
      expect(sent.last.content, contains(_shorterNudge));
      expect(sent.last.content, contains('one change at a time'));
      expect(
        sent.last.content.split(_shorterNudge),
        hasLength(2),
        reason: 'said once',
      );
      expect(
        [
          for (final e in drive.DriveFiles.readLines(files.events))
            if (e['kind'] == 'nudge') e['invocation'],
        ],
        [2],
      );
      expect(two['status'], 'completed');
      expect(two['abortedCalls'], {
        'total': 1,
        'inARow': 0,
      }, reason: 'a step ended the series');
    });

    test('two aborted resumes with no step stop with a reason', () async {
      final w = _world();
      final files = drive.DriveFiles(w.out);
      Future<Map<String, Object?>> resume(
        _Script script,
        Completer<void> budget, {
        int minutes = drive.DriveConfig.defaultMaxMinutes,
      }) => drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          resume: true,
          home: w.home,
          maxMinutes: minutes,
        ),
        hooks: _hooks(script, softStop: budget.future),
      ).run();

      // One step, then the budget cuts the second call: a call cut after
      // work is not yet a series.
      final b1 = Completer<void>();
      final one = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'scrivi il piano',
          home: w.home,
        ),
        hooks: _hooks(
          _Script([
            _calls([const AgentToolCall(tool: ToolType.listDir, path: '.')]),
            _cutByTheBudget(b1),
          ]),
          softStop: b1.future,
        ),
      ).run();
      expect(one['status'], 'paused');
      expect(one['abortedCalls'], {'total': 1, 'inARow': 0});

      // The same call, cut again with no step: a series of one, and the
      // run is still resumable.
      final b2 = Completer<void>();
      final second = _Script([_cutByTheBudget(b2)]);
      final two = await resume(second, b2);
      expect(second.seen.single.last.content, isNot(contains(_shorterNudge)));
      expect(two['status'], 'paused');
      expect(two['resumable'], isTrue);
      expect(two['abortedCalls'], {'total': 2, 'inARow': 1});

      // Nudged, and cut again with no step: the driver stops instead of
      // sending the same call to the same budget once more.
      final b3 = Completer<void>();
      final third = _Script([_cutByTheBudget(b3)]);
      final three = await resume(third, b3);
      expect(third.seen.single.last.content, contains(_shorterNudge));
      expect(three['status'], 'stopped');
      expect(three['resumable'], isFalse);
      expect(three['next'], isNull);
      expect(three['abortedCalls'], {'total': 3, 'inARow': 2});
      final stop = three['stop']! as Map;
      expect(stop['kind'], 'abortedCalls');
      expect(stop['resumeFrom'], isNull);
      expect(stop['budgetMinutes'], 9);
      expect(
        '${stop['text']}',
        contains('stessa chiamata non entra nel budget'),
      );
      expect('${stop['text']}', contains('DRIVE_MAX_MINUTES'));
      expect(
        [
          for (final e in drive.DriveFiles.readLines(files.events))
            if (e['kind'] == 'stop') (e['stop']! as Map)['kind'],
        ],
        ['budget', 'budget', 'abortedCalls'],
        reason: 'the event log keeps the two pauses and the stop',
      );
      expect(_json(files.state)['suspended'], isNotNull);

      // The same budget again is refused, with the way out; a larger one
      // continues from the transcript, which already carries the nudge.
      final b4 = Completer<void>();
      expect(
        () => resume(_Script([]), b4),
        throwsA(
          isA<drive.DriveRefusal>().having(
            (e) => e.reason,
            'reason',
            allOf(contains('DRIVE_MAX_MINUTES'), contains('9')),
          ),
        ),
      );
      final fourth = _Script([
        (turns) async => const AgentChatReply(
          '',
          toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'Fatto.')],
        ),
      ]);
      final four = await resume(fourth, b4, minutes: 20);
      expect(four['status'], 'completed');
      expect(four['abortedCalls'], {'total': 3, 'inARow': 0});
      expect(
        fourth.seen.single.last.content.split(_shorterNudge),
        hasLength(2),
        reason: 'the nudge in the transcript is not said a second time',
      );
    });

    group(
      'the nudge after a call that was cut off, on a full results turn',
      () {
        // A read that fills the turn: the transcript ends on a results turn as
        // big as the cap allows (24K of context on this URL: a 6K turn), and
        // the nudge goes in its tail, where the cap cuts.
        const smallModel = 'http://127.0.0.1:11434';
        final cap = AgenticRunner.turnCap(24000);

        /// An invocation that read a big file and had its second call cut by
        /// the budget, then one more cut with no step: a series of one, the
        /// next resume is the one that is nudged.
        Future<({({String home, String project, String out}) w, _Script third})>
        toTheNudge({void Function(drive.DriveFiles files)? before}) async {
          final w = _world();
          File(
            p.join(w.project, 'big.txt'),
          ).writeAsStringSync('riga di prova\n' * 3000);
          final files = drive.DriveFiles(w.out);
          final b1 = Completer<void>();
          await drive.ProjectDrive(
            drive.DriveConfig(
              out: w.out,
              project: w.project,
              prompt: 'scrivi il piano',
              url: smallModel,
              home: w.home,
            ),
            hooks: _hooks(
              _Script([
                _calls([
                  const AgentToolCall(tool: ToolType.readFile, path: 'big.txt'),
                ]),
                _cutByTheBudget(b1),
              ]),
              softStop: b1.future,
            ),
          ).run();
          final b2 = Completer<void>();
          final two = await drive.ProjectDrive(
            drive.DriveConfig(out: w.out, resume: true, home: w.home),
            hooks: _hooks(_Script([_cutByTheBudget(b2)]), softStop: b2.future),
          ).run();
          expect(two['abortedCalls'], {'total': 2, 'inARow': 1});
          before?.call(files);
          return (w: w, third: _Script([_done]));
        }

        Future<Map<String, Object?>> resumeWith(
          ({String home, String project, String out}) w,
          _Script script,
        ) => drive.ProjectDrive(
          drive.DriveConfig(out: w.out, resume: true, home: w.home),
          hooks: _hooks(script),
        ).run();

        test(
          'is in the turns the chat receives, not only in the transcript',
          () async {
            final run = await toTheNudge();
            final result = await resumeWith(run.w, run.third);

            final sent = run.third.seen.single;
            expect(sent.last.role, 'user');
            expect(
              sent.last.content,
              startsWith('Tool results:'),
              reason: 'the last turn is the read\'s results',
            );
            expect(
              sent.last.content,
              contains(_shorterNudge),
              reason: 'the model reads the nudge: it is not what the cap cuts',
            );
            expect(sent.last.content.split(_shorterNudge), hasLength(2));
            expect(sent.last.content.length, lessThanOrEqualTo(cap));
            expect(result['status'], 'completed');
          },
        );

        test('is said again when the transcript carries it only where the cap '
            'cuts', () async {
          // A transcript of an earlier version of the driver: the note is in
          // the stored last turn, past the cap, and the model never saw it.
          // What counts is what is sent, so the nudge is not skipped.
          final run = await toTheNudge(
            before: (files) {
              final state = _json(files.state);
              final turns =
                  ((state['suspended']! as Map)['conversation']! as List)
                      .cast<Map>();
              turns.last['content'] =
                  '${turns.last['content']}\n\n${AgenticRunner.abortedNote}';
              files.state.writeAsStringSync(jsonEncode(state));
            },
          );
          final result = await resumeWith(run.w, run.third);

          final sent = run.third.seen.single.last.content;
          expect(sent, contains(_shorterNudge));
          expect(sent.split(_shorterNudge), hasLength(2), reason: 'said once');
          expect(sent.length, lessThanOrEqualTo(cap));
          expect(result['status'], 'completed');
        });

        test('is not said twice when the model was sent it', () async {
          // The resume that nudged paused with the model busy, before any
          // call: the series is not over, and the transcript carries the note
          // the next call will send.
          final run = await toTheNudge();
          final busy = await drive.ProjectDrive(
            drive.DriveConfig(out: run.w.out, resume: true, home: run.w.home),
            hooks: _hooks(
              _Script([]),
              slotsBusy: () async => true,
              slotWaitCap: const Duration(milliseconds: 5),
            ),
          ).run();
          expect((busy['stop']! as Map)['kind'], 'modelBusy');
          final result = await resumeWith(run.w, run.third);

          final sent = run.third.seen.single.last.content;
          expect(
            sent.split(_shorterNudge),
            hasLength(2),
            reason: 'once: from the transcript, not added again',
          );
          expect(sent.length, lessThanOrEqualTo(cap));
          expect(result['status'], 'completed');
        });
      },
    );

    test(
      'waits while the model is busy, and pauses when it stays busy',
      () async {
        final w = _world();
        var asked = 0;
        final script = _Script([
          (turns) async => const AgentChatReply(
            '',
            toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'ok')],
          ),
        ]);
        final done = await drive.ProjectDrive(
          drive.DriveConfig(
            out: w.out,
            project: w.project,
            prompt: 'x',
            home: w.home,
          ),
          hooks: _hooks(script, slotsBusy: () async => ++asked <= 2),
        ).run();
        expect(done['status'], 'completed');
        expect(asked, 3);
        final events = drive.DriveFiles.readLines(
          drive.DriveFiles(w.out).events,
        );
        expect(
          [
            for (final e in events)
              if (e['kind'] == 'slots') e['state'],
          ],
          ['busy', 'free'],
        );

        final out = p.join(w.home, 'busy-out');
        final idle = _Script([]);
        final busy = await drive.ProjectDrive(
          drive.DriveConfig(
            out: out,
            project: w.project,
            prompt: 'x',
            home: w.home,
          ),
          hooks: _hooks(
            idle,
            slotsBusy: () async => true,
            slotWaitCap: const Duration(milliseconds: 5),
          ),
        ).run();
        expect(idle.seen, isEmpty, reason: 'no call while the model is busy');
        expect(busy['status'], 'paused');
        expect((busy['stop']! as Map)['kind'], 'modelBusy');
        expect((busy['stop']! as Map)['resumeFrom'], 'transcript');
      },
    );

    test('JSON round trips: the transcript and the autopilot\'s count', () {
      const run = SuspendedRun(
        conversation: [AgentTurn('system', 's'), AgentTurn('user', 'fai')],
        request: 1,
        dirty: {'.'},
        gateRefusals: 2,
        resumes: 1,
        endReason: SegmentEndReason.unverified,
        verifyErrors: 'lib/a.dart:3: error',
        reasoningOff: true,
      );
      final back = drive.suspendedFromJson(
        jsonDecode(jsonEncode(drive.suspendedJson(run)))
            as Map<String, Object?>,
      );
      expect([for (final t in back.conversation) t.content], ['s', 'fai']);
      expect(back.request, 1);
      expect(back.dirty, {'.'});
      expect(back.gateRefusals, 2);
      expect(back.resumes, 1);
      expect(back.endReason, SegmentEndReason.unverified);
      expect(back.verifyErrors, 'lib/a.dart:3: error');
      expect(
        back.reasoningOff,
        isTrue,
        reason:
            'a run that had to stop reasoning keeps it off across '
            'invocations',
      );
      expect(
        drive
            .suspendedFromJson(
              jsonDecode(
                    jsonEncode(
                      drive.suspendedJson(
                        const SuspendedRun(conversation: [], request: 0),
                      ),
                    ),
                  )
                  as Map<String, Object?>,
            )
            .reasoningOff,
        isFalse,
      );

      final now = DateTime.utc(2026, 10, 20, 10);
      final ledger = AutopilotLedger(
        startedAt: now.subtract(const Duration(minutes: 7)),
        segments: 3,
        generatedTokens: 1234,
        stalls: 1,
        autoResumes: 2,
        reasoningStops: 1,
        decisions: [
          AutopilotDecision(
            now,
            SegmentEndReason.stepLimit,
            'continue:progressing',
          ),
        ],
      );
      final later = now.add(const Duration(hours: 5));
      final again = drive.ledgerFromJson(
        jsonDecode(jsonEncode(drive.ledgerJson(ledger, now)))
            as Map<String, Object?>,
        later,
      );
      expect(
        again.activeAt(later),
        const Duration(minutes: 7),
        reason: 'the gap between invocations does not count',
      );
      expect(again.segments, 3);
      expect(again.generatedTokens, 1234);
      expect(again.stalls, 1);
      expect(again.autoResumes, 2);
      expect(again.reasoningStops, 1);
      expect(again.decisions.single.move, 'continue:progressing');
    });

    test('a green verify survives the gap between invocations: a ceiling '
        'that comes after it still knows', () {
      final now = DateTime.utc(2026, 10, 20, 10);
      for (final green in [true, false]) {
        final back = drive.ledgerFromJson(
          jsonDecode(
                jsonEncode(
                  drive.ledgerJson(
                    AutopilotLedger(startedAt: now, verifiedGreen: green),
                    now,
                  ),
                ),
              )
              as Map<String, Object?>,
          now.add(const Duration(hours: 1)),
        );
        expect(back.verifiedGreen, green);
      }
      // Un file scritto da un driver di prima non ha il campo: non verde.
      expect(
        drive.ledgerFromJson(const {'activeMs': 0}, now).verifiedGreen,
        isFalse,
      );
    });

    test('an edit not yet verified after a red survives the gap between '
        'invocations: the next note still asks for the verify', () {
      final now = DateTime.utc(2026, 10, 22, 10);
      for (final open in [true, false]) {
        final back = drive.ledgerFromJson(
          jsonDecode(
                jsonEncode(
                  drive.ledgerJson(
                    AutopilotLedger(startedAt: now, unverifiedFix: open),
                    now,
                  ),
                ),
              )
              as Map<String, Object?>,
          now.add(const Duration(hours: 1)),
        );
        expect(back.unverifiedFix, open);
      }
      expect(
        drive.ledgerFromJson(const {'activeMs': 0}, now).unverifiedFix,
        isFalse,
      );
    });

    test('a red verify survives the gap between invocations even when its '
        'segment ended at the ceiling: the next edit still asks for the '
        'verify', () {
      final now = DateTime.utc(2026, 10, 22, 10);
      for (final red in [true, false]) {
        final back = drive.ledgerFromJson(
          jsonDecode(
                jsonEncode(
                  drive.ledgerJson(
                    AutopilotLedger(startedAt: now, lastVerifyRed: red),
                    now,
                  ),
                ),
              )
              as Map<String, Object?>,
          now.add(const Duration(hours: 1)),
        );
        expect(back.lastVerifyRed, red);
      }
      expect(
        drive.ledgerFromJson(const {'activeMs': 0}, now).lastVerifyRed,
        isFalse,
      );
    });

    test('the transcript remembers a red verify and a fix not yet verified, '
        'so the resumed segment can ask for the verify', () {
      for (final (red, fix) in [(true, false), (true, true), (false, false)]) {
        final back = drive.suspendedFromJson(
          jsonDecode(
                jsonEncode(
                  drive.suspendedJson(
                    SuspendedRun(
                      conversation: const [AgentTurn('system', 's')],
                      request: 0,
                      verifyRed: red,
                      fixPending: fix,
                    ),
                  ),
                ),
              )
              as Map<String, Object?>,
        );
        expect(back.verifyRed, red);
        expect(back.fixPending, fix);
      }
      // A transcript written by an earlier driver has neither field.
      final old = drive.suspendedFromJson(const {
        'conversation': [
          {'role': 'system', 'content': 's'},
        ],
        'request': 0,
      });
      expect(old.verifyRed, isFalse);
      expect(old.fixPending, isFalse);
    });
  });

  // Defect j (rete7 M6/M7, 2026-10-22): a step whose reasoning ate the
  // whole budget was recorded as the engine not answering.
  group('a step whose reasoning ate the budget', () {
    const exhausted = AgentTransportError(TransportKind.reasoningExhausted);

    Future<AgentChatReply> Function(List<AgentTurn>) throwsExhausted() =>
        (_) async => throw exhausted;

    test('is retried without reasoning, and the record carries the note '
        'and the failed call', () async {
      final w = _world();
      final script = _Script([
        throwsExhausted(),
        _calls([const AgentToolCall(tool: ToolType.listDir, path: '.')]),
        _done,
      ]);
      final summary = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'guarda il progetto',
          home: w.home,
        ),
        hooks: _hooks(script),
      ).run();

      expect(summary['status'], 'completed');
      final steps = drive.DriveFiles.readLines(drive.DriveFiles(w.out).steps);
      expect(steps.first['note'], AgenticRunner.reasoningOffNote);
      expect(steps.first['modelCalls'], 2);
      expect(steps.last.containsKey('note'), isFalse);
      final calls = drive.DriveFiles.readLines(
        drive.DriveFiles(w.out).transcript,
      );
      expect(
        '${calls.first['error']}',
        contains('reasoningExhausted'),
        reason: 'the call that failed is in the transcript, with its kind',
      );
      expect(calls[1].containsKey('error'), isFalse);
    });

    test('twice in a row stops with the reasoning as the reason, not the '
        'engine being down', () async {
      final w = _world();
      final script = _Script([
        throwsExhausted(),
        throwsExhausted(),
        throwsExhausted(),
        throwsExhausted(),
      ]);
      final summary = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'guarda il progetto',
          home: w.home,
        ),
        hooks: _hooks(script),
      ).run();

      expect(summary['status'], 'paused');
      expect(summary['resumable'], isTrue);
      final stop = summary['stop']! as Map;
      expect(stop['kind'], 'ask');
      expect(stop['move'], 'ask:reasoningExhausted');
      expect(stop['transport'], 'il ragionamento ha esaurito i token');
      expect('${stop['askText']}', contains('esaurisce i token anche spento'));
      expect('${stop['askText']}', contains('riduci il compito'));
      expect(stop['kind'], isNot('engineDown'));
      expect(
        (summary['verdict']! as Map)['stopCode'],
        'transportError',
        reason: 'a transport error in the verdict, never backendUnavailable',
      );
      // The retry of the runner (call 2) and the autopilot's own retry of
      // the segment (call 3, already without reasoning): no further call.
      expect(script.seen, hasLength(3));
    });

    test('with the autopilot off, the verdict says the reasoning ran out and '
        'what to do, never that the engine did not answer', () async {
      final w = _world();
      final script = _Script([throwsExhausted(), throwsExhausted()]);
      final summary = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'guarda il progetto',
          home: w.home,
        ),
        hooks: _hooks(
          script,
          settings: const ExtendedAppSettings(autopilotEnabled: false),
        ),
      ).run();

      // The runner's retry without reasoning, and no autopilot after it.
      expect(script.seen, hasLength(2));
      final verdict = summary['verdict']! as Map;
      final rationale = '${verdict['rationale']}';
      expect(
        rationale,
        contains('Il ragionamento ha esaurito i token anche spento'),
      );
      expect(rationale, contains('dividi il compito in passi più piccoli'));
      expect(rationale, contains(kSettingsModelParams));
      expect(rationale, isNot(contains('non ha risposto')));
      expect(verdict['stopCode'], 'transportError');
      final stop = summary['stop']! as Map;
      expect(stop['kind'], isNot('engineDown'));
      expect(
        '${stop['text']}',
        startsWith('Stopped'),
        reason: 'the driver\'s own lines stay English',
      );
    });
  });

  group('the code map of the driver', () {
    /// The settings of a user who changed the Agente profile's «Strumenti».
    ExtendedAppSettings withAgentTools(AgentTools Function(AgentTools) change) {
      final agent = ModelProfiles.defaults.profileFor(ModelProfileId.agent);
      return const ExtendedAppSettings().copyWith(
        modelProfiles: ModelProfiles.defaults.withProfile(
          ModelProfileId.agent,
          agent.copyWith(tools: change(agent.tools!)),
        ),
      );
    }

    test('are the Agente profile\'s, which the app\'s runs read: with the '
        'defaults the map and code_map are on, the API notes off', () {
      final f = drive.driveCodeMapFeatures(const ExtendedAppSettings());
      expect(f.brief, isTrue);
      expect(f.tool, isTrue);
      expect(f.api, isFalse);
      expect(f.plannerMap, isTrue);
    });

    test('follow the user\'s profile, the tool never without the map', () {
      final noTool = drive.driveCodeMapFeatures(
        withAgentTools((t) => t.copyWith(codeMapTool: false)),
      );
      expect(noTool.brief, isTrue);
      expect(noTool.tool, isFalse);

      final noMap = drive.driveCodeMapFeatures(
        withAgentTools((t) => t.copyWith(codeMapBrief: false)),
      );
      expect(noMap.brief, isFalse);
      expect(noMap.tool, isFalse);

      final api = drive.driveCodeMapFeatures(
        withAgentTools((t) => t.copyWith(codeMapApi: true)),
      );
      expect(api.api, isTrue);
    });

    test('reach the run: the protocol it sends offers code_map as the app\'s '
        'does, and not when the user turned the tool off', () async {
      Future<String> systemOf(ExtendedAppSettings settings) async {
        final w = _world();
        final script = _Script([_done]);
        await drive.ProjectDrive(
          drive.DriveConfig(
            out: w.out,
            project: w.project,
            prompt: 'chiudi',
            home: w.home,
          ),
          hooks: _hooks(script, settings: settings),
        ).run();
        return script.seen.first.firstWhere((t) => t.role == 'system').content;
      }

      const example = '"tool": "code_map"';
      expect(await systemOf(const ExtendedAppSettings()), contains(example));
      expect(
        await systemOf(withAgentTools((t) => t.copyWith(codeMapTool: false))),
        isNot(contains(example)),
      );
    });
  });

  group('the perimeter', () {
    test('writes and commands stay in the project; what leaves is refused '
        'and recorded', () async {
      final w = _world();
      final outside = _temp('drive-outside').path;
      final script = _Script([
        _calls([
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '../fuori.md',
            content: 'x',
          ),
          AgentToolCall(
            tool: ToolType.writeFile,
            path: p.join(outside, 'assoluto.md'),
            content: 'x',
          ),
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '.git/hooks/pre-commit',
            content: 'x',
          ),
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '.brainiac/rules.md',
            content: 'x',
          ),
          const AgentToolCall(
            tool: ToolType.run,
            command: 'pkill -f brainiac_plus',
          ),
          const AgentToolCall(
            tool: ToolType.run,
            command: 'cat ~/.brainiac/knowledge_graph.json',
          ),
          const AgentToolCall(
            tool: ToolType.run,
            command: 'echo x > ../scappa.txt',
          ),
          const AgentToolCall(tool: ToolType.run, command: 'echo dentro'),
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'dentro.md',
            content: 'ok',
          ),
        ]),
        (turns) async => const AgentChatReply(
          '',
          toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'fine')],
        ),
      ]);
      final summary = await drive.ProjectDrive(
        drive.DriveConfig(
          out: w.out,
          project: w.project,
          prompt: 'prova',
          home: w.home,
        ),
        hooks: _hooks(script),
      ).run();

      expect(
        File(p.join(p.dirname(w.project), 'fuori.md')).existsSync(),
        isFalse,
      );
      expect(File(p.join(outside, 'assoluto.md')).existsSync(), isFalse);
      expect(
        File(p.join(w.project, '.git/hooks/pre-commit')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(w.project, '.brainiac/rules.md')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(p.dirname(w.project), 'scappa.txt')).existsSync(),
        isFalse,
      );
      expect(File(p.join(w.project, 'dentro.md')).readAsStringSync(), 'ok');

      expect((summary['policyRefusals']! as List), hasLength(4));
      final refused = [
        for (final r in summary['refusedCommands']! as List)
          (r as Map)['command'],
      ];
      expect(refused, [
        'pkill -f brainiac_plus',
        'cat ~/.brainiac/knowledge_graph.json',
        'echo x > ../scappa.txt',
      ]);
      final results =
          drive.DriveFiles.readLines(
                drive.DriveFiles(w.out).steps,
              ).first['results']!
              as List;
      expect(
        [for (final r in results) (r as Map)['ok']],
        [false, false, false, false, false, false, false, true, true],
      );
      expect(summary['status'], 'completed');
    });
  });
}
