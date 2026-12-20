import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/git/safe_git.dart';
import '../../../core/services/github/project_repo.dart' show GitRunner;
import '../controllers/project_detail_provider.dart'
    show projectCommandRunnerProvider, projectGitRunnerProvider;
import 'serial_command_queue.dart';

/// What a project card says about the git state of its folder: the files
/// changed and the commits to push. Null where it is not known: not a git
/// folder, no upstream to be ahead of, a git that failed or ran out of time.
typedef ProjectGitFacts = ({int? changes, int? ahead});

const ProjectGitFacts _unknown = (changes: null, ahead: null);

/// The line [readProjectGitFactsOutput] puts first: `prefix=` and the
/// folder's place inside its repository (`git rev-parse --show-prefix`),
/// empty at the root.
const String _prefixMark = 'prefix=';

/// How long each of the two gits of a card may take before it is killed.
const Duration projectGitFactsTimeout = Duration(seconds: 5);

/// What a card reads from git, as one text [parseGitFacts] reads: where the
/// folder sits in its repository, and the `status --porcelain --branch` (a
/// header that carries «ahead N», then one line per changed file) only when
/// that is the root: inside another repository git would answer for the
/// enclosing one, its branch and every change of its whole tree (spec
/// §6.7: a project's repository counts only when its root is the project
/// folder). Empty when the folder is not a repository or git fails.
///
/// Both run through [git] (SafeGit in the app: an argument list, the
/// folder never part of a shell line, nothing of `.git/config` runs) with
/// `--no-optional-locks`, so they never race a commit the user is making in
/// that folder; each is cut at [projectGitFactsTimeout].
Future<String> readProjectGitFactsOutput(String path, GitRunner git) async {
  try {
    final prefix = await git([
      '--no-optional-locks',
      '-C',
      path,
      'rev-parse',
      '--show-prefix',
    ]);
    if (!prefix.ok) return '';
    final p = prefix.stdout.trim();
    if (p.isNotEmpty) return '$_prefixMark$p\n';
    final status = await git([
      '--no-optional-locks',
      '-C',
      path,
      'status',
      '--porcelain',
      '--branch',
    ]);
    if (!status.ok) return '';
    return '$_prefixMark\n${status.stdout}';
  } catch (_) {
    return '';
  }
}

/// The key of a card's git facts in the queue ([projectGitQueueProvider]).
String projectGitFactsKey(String path) => 'git-facts\u0000$path';

/// The facts of the folder at [path], read with the app's real git.
Future<ProjectGitFacts> readProjectGitFacts(String path) async => parseGitFacts(
  await readProjectGitFactsOutput(
    path,
    (args) => runSafeGit(args, timeout: projectGitFactsTimeout),
  ),
);

final RegExp _ahead = RegExp(r'\[ahead (\d+)');

/// The facts in the output of [readProjectGitFactsOutput].
///
/// Nothing is known unless the first line says the folder is the root of
/// its repository and a `## ` header follows. Then the changes are the
/// other non-empty lines; the commits to push are the N of «[ahead N» when
/// the header names an upstream (`main...origin/main`), 0 when it names one
/// without it, and unknown when it names none.
ProjectGitFacts parseGitFacts(String output) {
  final lines = output.split('\n');
  if (lines.first != _prefixMark) return _unknown;
  if (lines.length < 2 || !lines[1].startsWith('## ')) return _unknown;
  final header = lines[1];
  final changes = lines.skip(2).where((l) => l.trim().isNotEmpty).length;
  if (!header.contains('...')) return (changes: changes, ahead: null);
  final ahead = _ahead.firstMatch(header);
  return (
    changes: changes,
    ahead: ahead == null ? 0 : int.parse(ahead.group(1)!),
  );
}

/// The one line the cards' gits wait in: a `git` starts only when the one
/// before it has finished. It is not the line of the sizes
/// (`projectSizeQueueProvider`), so a slow `du` never delays a card's git
/// state.
final projectGitQueueProvider = Provider<SerialCommandQueue>(
  (ref) => SerialCommandQueue(ref.watch(projectCommandRunnerProvider)),
);

/// The git state of the project folder at `path`, for its card.
///
/// Cached per path and never disposed: read once, and again only on
/// «Rileggi» (`refreshProjects` invalidates the family), never on the return
/// to the window (`rescanProjects`). The queue starts the `git` a turn after
/// the read, so a card that watches this provider spawns nothing in its own
/// `build`; any failure reads as unknown, never as an error.
final projectGitFactsProvider = FutureProvider.family<ProjectGitFacts, String>((
  ref,
  path,
) async {
  try {
    final git = ref.read(projectGitRunnerProvider);
    return parseGitFacts(
      await ref
          .read(projectGitQueueProvider)
          .runJob(
            projectGitFactsKey(path),
            () => readProjectGitFactsOutput(path, git),
          ),
    );
  } catch (_) {
    return _unknown;
  }
});
