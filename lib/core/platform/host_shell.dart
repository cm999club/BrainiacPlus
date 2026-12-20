import 'dart:io';

import 'host_os_kind.dart';

/// The Bash that runs the app's commands (terminal, «Avvia», the agent's
/// `run`), or why there is none.
class HostShell {
  /// The program to start with `-c <command>`; null when there is none.
  final String? executable;

  /// What to tell the person when [executable] is null.
  final String? missingReason;

  const HostShell.found(String this.executable) : missingReason = null;
  const HostShell.missing(String this.missingReason) : executable = null;

  bool get available => executable != null;
}

/// Said when Windows has no Git Bash.
const kWindowsBashMissing =
    'Su Windows i comandi girano nella Bash di Git for Windows, che su '
    'questo PC non c\'è. Installala con: winget install --id Git.Git -e '
    '(oppure da https://git-scm.com/download/win), poi riprova.';

/// Where Git for Windows keeps its Bash, in the order tried.
List<String> windowsBashCandidates(Map<String, String> env) {
  String? v(String name) {
    for (final MapEntry(:key, :value) in env.entries) {
      if (key.toUpperCase() == name.toUpperCase() && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  final roots = <String>{
    ?v('ProgramFiles'),
    ?v('ProgramW6432'),
    ?v('ProgramFiles(x86)'),
    if (v('LOCALAPPDATA') != null) '${v('LOCALAPPDATA')}\\Programs',
    r'C:\Program Files',
  };
  return [for (final root in roots) '$root\\Git\\bin\\bash.exe'];
}

/// The shell of [os] (this machine's by default).
///
/// Linux and macOS: `bash`, as always. Windows: the Bash of Git for
/// Windows by its full path, never a bare `bash`: that name finds
/// `System32\bash.exe`, the WSL launcher, which would run the command in
/// another system with other paths. PowerShell is not used: the command
/// guard reads Bash, and a shell it cannot read would run unguarded.
HostShell hostShell({
  HostOs? os,
  Map<String, String>? env,
  bool Function(String path)? exists,
}) {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  if (host != HostOs.windows) return const HostShell.found('bash');
  final has = exists ?? (p) => File(p).existsSync();
  for (final candidate in windowsBashCandidates(env ?? Platform.environment)) {
    if (has(candidate)) return HostShell.found(candidate);
  }
  return const HostShell.missing(kWindowsBashMissing);
}
