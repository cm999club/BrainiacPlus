import 'package:brainiac_plus/core/services/github/project_repo.dart'
    show GitRunner;
import 'package:brainiac_plus/core/services/process_runner.dart';

/// A git for the providers' tests that answers like a command runner of the
/// old shell lines: [run] gets `git <args joined by spaces>` and its text is
/// git's output, always a success (an empty text reads as «no answer» where
/// it did before: not a repository, no HEAD, no facts).
GitRunner gitAnswering(Future<String> Function(String command) run) =>
    (args) async => ProcessRunResult.ok(await run('git ${args.join(' ')}'));
