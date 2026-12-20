import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every git the app starts goes through SafeGit
/// (lib/core/services/git/safe_git.dart, fix/app-git-hardening): `run` can
/// write a project's `.git/`, and a git started any other way would run
/// what its config names, outside the sandbox. This guard reads lib/ and
/// fails on a `Process.run`/`start`/`runSync`, a runner's `run(…)`,
/// `runExecutable` or `runGhProcess(…, executable: …)` that starts `git` —
/// by its name or through a variable that holds it — and on a shell line
/// that runs git (`git -C …`, `&& git …`, `exec git …`).
const _door = 'lib/core/services/git/safe_git.dart';

/// The calls that start a program, with the program as first argument (or
/// the `executable:` of runGhProcess).
final _starts = RegExp(
  r'''(?:Process\.(?:run|start|runSync)|runExecutable|\.run|\.start)\(\s*([A-Za-z_$][\w.$]*|'git'|"git")\s*,'''
  r'''|executable:\s*('git'|"git"|[A-Za-z_$][\w$]*\b)''',
);

/// A string literal that is a shell line running git: `git -C`/`git -c` at
/// its start (how the old shell runners spelled it), or a git verb after
/// `&&`, `;`, `|`, `$(`, `exec` or `timeout N`. A string that is only
/// `git push` is a pattern or a word (the guards, the suggestions).
final _shellGit = RegExp(
  r'''['"](?:git\s+-[Cc]\b|[^'"\n]*(?:&&|;|\||\$\(|\bexec\b|\btimeout\s[^'"\n]*?)'''
  r'''\s*git\s+(?:-C|-c|status|log|diff|show|rev-parse|rev-list|init|add|'''
  r'''commit|push|fetch|pull|stash|switch|checkout|reset|rm|ls-files|branch|'''
  r'''config|clone|merge|remote|cat-file|for-each-ref|check-ignore|'''
  r'''update-ref|worktree|submodule)\b)[^'"\n]*['"]''',
);

/// A string literal that names git by an absolute path (`'/usr/bin/git'`),
/// or `trustedTool('git')`: the door finds git itself.
final _gitByPath = RegExp(
  r'''['"][^'"\s]*/git['"]|trustedTool\(\s*['"]git['"]''',
);

/// `git <verb>` handed straight to a shell runner.
final _gitToShell = RegExp(
  r'''(?:executeSync|readOutput|_shell|_run|runCommand|shell|tryRun|run)\(\s*'''
  r'''['"]git\s+[a-z-]+''',
);

/// Files whose git shell line is shown to the person, never run.
const _shownNotRun = {
  'lib/features/dashboard/history/widgets/go_back_actions.dart':
      'a command for the person to copy into a terminal',
  'lib/core/image_engine/io/comfy_setup_reader.dart':
      'a line searched for in the ComfyUI container script',
};

/// Names declared as `= 'git'` in [text] (a variable that holds git).
Set<String> _gitNames(String text) => {
  for (final m in RegExp(
    r'''(?:final|const|var|String\??)\s+([A-Za-z_$][\w$]*)\s*=\s*['"]git['"]''',
  ).allMatches(text))
    m.group(1)!,
};

/// The lines of [text] that start git outside the door.
List<String> offendingLines(String text) {
  final names = _gitNames(text);
  final out = <String>[];
  // Joined lines: a call may wrap after its parenthesis.
  final code = [
    for (final line in text.split('\n'))
      if (!line.trimLeft().startsWith('//')) line,
  ].join('\n');
  for (final m in _starts.allMatches(code)) {
    final program = m.group(1) ?? m.group(2)!;
    final isGit =
        program == "'git'" || program == '"git"' || names.contains(program);
    if (isGit) out.add(m.group(0)!.replaceAll(RegExp(r'\s+'), ' '));
  }
  for (final re in [_shellGit, _gitByPath, _gitToShell]) {
    for (final m in re.allMatches(code)) {
      out.add(m.group(0)!);
    }
  }
  return out;
}

void main() {
  test('no file of lib starts git except SafeGit', () {
    final offenders = <String, List<String>>{};
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final path = e.path.replaceAll('\\', '/');
      if (path == _door || _shownNotRun.containsKey(path)) continue;
      final bad = offendingLines(e.readAsStringSync());
      if (bad.isNotEmpty) offenders[path] = bad;
    }
    expect(
      offenders,
      isEmpty,
      reason: 'run git through runSafeGit / SafeGit.plan ($_door)',
    );
  });

  test('the guard sees each way of starting git (control)', () {
    for (final sample in [
      "Process.run('git', ['status']);",
      'Process.start("git", args);',
      "Process.runSync('git', ['-C', d, 'log']);",
      "const KillOnTimeoutProcessRunner().run('git', args, timeout: t);",
      "runner.run(\n  'git',\n  args,\n);",
      "final exe = 'git';\nawait Process.run(exe, args);",
      "String bin = 'git';\nrunExecutable(bin, args);",
      "runGhProcess(args, executable: 'git');",
      "f({String executable = 'git'}) => runGhProcess(a, executable: executable);",
      "'timeout \$secs git -c core.quotepath=off -C \$q log';",
      "_run('git -C \$q rev-parse HEAD');",
      "shell('cd \$q && git init -q && git add -A');",
      r"""final s = r'p=$(git -C "$1" rev-parse --show-prefix)';""",
      "'timeout 10 git -c core.quotepath=off log';",
      "Process.run('/usr/bin/git', args);",
      "final g = trustedTool('git');",
      "await _shell('git status --porcelain');",
      "ShellService().executeSync('git log -1');",
    ]) {
      expect(offendingLines(sample), isNotEmpty, reason: sample);
    }
    for (final sample in [
      "runSafeGit(['-C', root, 'status']);",
      "Process.run('gh', args);",
      "'git dice: \${err.trim()}'",
      "'A ogni avvio si aggiorna (git pull e pip install)'",
      "'Il file resta; git smette di seguirlo'",
      "'Il progetto non è un repository git: prima git init.'",
      "// Process.run('git', args) was here",
      "String executable = 'git',",
      "tags: ['progetti', 'git', 'test'],",
      "const suggestions = ['git status', 'git push --force'];",
      "'\$home/.config/git/credentials'",
      "import 'package:x/services/git/safe_git.dart';",
    ]) {
      expect(offendingLines(sample), isEmpty, reason: sample);
    }
  });
}
