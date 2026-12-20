/// When each file of a project was added to git, for the code graph's
/// time-lapse (F4 spec §6.1, §1.7). One `git log --diff-filter=A` from the
/// project's folder, with renames as an add at the new name
/// (`--no-renames`), paths relative to the folder (`--relative`) and
/// unquoted (`core.quotepath=off`), killed after 10 s.
///
/// The output is read with a sentinel line carrying git's exit code
/// ([fileBirthsOutput]): a history, an empty one (a folder its repository
/// ignores, exit 0 and no lines) and a failure (no commits, no git: a code
/// other than 0) are three answers, never mixed up.
library;

/// The most files a project's births are read for; above, none (a
/// time-lapse of tens of thousands of births says nothing).
const fileBirthsMaxPaths = 20000;

/// Seconds `git log` may take before it is killed.
const fileBirthsTimeoutSeconds = 10;

/// The births of a project's files at one HEAD.
class FileBirths {
  const FileBirths({
    required this.headSha,
    required this.bornAt,
    this.skippedQuoted = 0,
  });

  /// The HEAD they were read at: the same HEAD, the same births.
  final String headSha;

  /// Path relative to the project → when the file as it is now was added,
  /// in UTC (a file deleted and added again counts from the last time).
  final Map<String, DateTime> bornAt;

  /// Paths git printed quoted (a tab, a newline, a quote in the name),
  /// left out: they could not be matched to a file of the scan.
  final int skippedQuoted;
}

/// The git arguments that read the births from the project at [path].
List<String> fileBirthsArgs(String path) => [
  '-c',
  'core.quotepath=off',
  '-C',
  path,
  'log',
  '--no-renames',
  '--diff-filter=A',
  '--name-only',
  '--format=@%ct',
  '--relative',
  '--',
  '.',
];

/// What git printed for [fileBirthsArgs], with the `@@EXIT <code>` line
/// [parseFileBirths] reads.
String fileBirthsOutput(String stdout, int exitCode) =>
    '${stdout.endsWith('\n') || stdout.isEmpty ? stdout : '$stdout\n'}'
    '@@EXIT $exitCode\n';

final _moment = RegExp(r'^@(\d+)$');
final _exit = RegExp(r'^@@EXIT (\d+)$');

/// The births in [fileBirthsOutput]: each `@<epoch>` line
/// sets the moment of the paths under it, the first occurrence of a path
/// wins (git log goes from the newest), a quoted path is skipped and
/// counted. Null when the sentinel is missing or not the last line, when
/// git's exit code is not 0, or when there are more than
/// [fileBirthsMaxPaths] files; an empty map when git said nothing.
FileBirths? parseFileBirths(String output, {required String headSha}) {
  final lines = output.split('\n');
  var last = lines.length - 1;
  while (last >= 0 && lines[last].trim().isEmpty) {
    last--;
  }
  if (last < 0) return null;
  final sentinel = _exit.firstMatch(lines[last].trim());
  if (sentinel == null || sentinel.group(1) != '0') return null;

  final bornAt = <String, DateTime>{};
  var skipped = 0;
  DateTime? at;
  for (var i = 0; i < last; i++) {
    var line = lines[i];
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    if (line.isEmpty) continue;
    final moment = _moment.firstMatch(line);
    if (moment != null) {
      at = DateTime.fromMillisecondsSinceEpoch(
        int.parse(moment.group(1)!) * 1000,
        isUtc: true,
      );
      continue;
    }
    if (line.startsWith('"')) {
      skipped++;
      continue;
    }
    // Un path prima di ogni momento non ha una data: non la si inventa.
    final when = at;
    if (when == null) continue;
    bornAt.putIfAbsent(line, () => when);
    if (bornAt.length > fileBirthsMaxPaths) return null;
  }
  return FileBirths(headSha: headSha, bornAt: bornAt, skippedQuoted: skipped);
}
