import '../models/agent_task.dart';

/// Validates operations against locked files and dangerous shell patterns.
/// Produces [AgentVerdict.blocked] for critical violations.
class SafetyAgent {
  static const String id = 'safety';
  static const _lockedPaths = [
    'pubspec.yaml',
    'pubspec.lock',
    'lib/main.dart',
    'android/app/build.gradle.kts',
    'go_backend/.env',
    'android/',
    'ios/',
    '.dart_tool/',
    'build/',
    '~/.brainiac/gateway',
    '~/.brainiac/social',
  ];
  static const _dangerousCommands = [
    'rm -rf',
    'git push --force',
    'git push -f',
    'DROP TABLE',
    'DELETE FROM',
    'format c:',
    'dd if=',
    'chmod 777',
    '> /dev/sda',
    'mkfs',
  ];
  // Niente `.env`: gli agenti vedono e modificano sempre i .env (decisione
  // dell'utente del 2026-11-21); le chiavi dei motori cloud le oscura lo
  // scrubber dell'esecutore.
  static const _secretPatterns = [
    '.pem',
    '.key',
    'secrets/',
    'key.properties',
    'credentials',
    // I token del gateway e dei social, anche con il percorso assoluto.
    '.brainiac/gateway',
    '.brainiac/social',
  ];
  AgentTask evaluate(AgentTask task) {
    final newFindings = <AgentFinding>[...task.findings];
    // Check referenced files against locked paths
    for (final file in task.referencedFiles) {
      for (final locked in _lockedPaths) {
        if (file == locked || file.startsWith(locked)) {
          newFindings.add(
            AgentFinding(
              agentId: id,
              severity: FindingSeverity.error,
              message:
                  'Locked file referenced: "$file" — explicit user approval required (CLAUDE.md, sezione «Sicurezza e file locked»).',
              file: file,
            ),
          );
        }
      }
      for (final secret in _secretPatterns) {
        if (file.contains(secret)) {
          newFindings.add(
            AgentFinding(
              agentId: id,
              severity: FindingSeverity.error,
              message:
                  'Potential secret/credential file: "$file" — never touch without asking (CLAUDE.md, sezione «Sicurezza e file locked»).',
              file: file,
            ),
          );
        }
      }
    }
    // Check user input for dangerous shell commands
    final lower = task.userInput.toLowerCase();
    for (final cmd in _dangerousCommands) {
      if (lower.contains(cmd.toLowerCase())) {
        newFindings.add(
          AgentFinding(
            agentId: id,
            severity: FindingSeverity.error,
            message:
                'Dangerous operation requested: "$cmd" — requires explicit approval (CLAUDE.md, sezione «Sicurezza e file locked»).',
          ),
        );
      }
    }
    // Check code snippet for dangerous patterns
    final code = task.codeSnippet;
    if (code != null && code.isNotEmpty) {
      for (final cmd in _dangerousCommands) {
        if (code.contains(cmd)) {
          newFindings.add(
            AgentFinding(
              agentId: id,
              severity: FindingSeverity.error,
              message: 'Dangerous shell pattern in code: "$cmd"',
            ),
          );
        }
      }
    }
    return task.copyWith(findings: newFindings);
  }
}
