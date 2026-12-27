import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/project_kind.dart' show shellQuote;

/// The email of every commit the agent writes (spec 2026-11-05 §4.6): not
/// an account, on purpose — GitHub shows the author as unlinked, and the
/// committer (the user) stays the linked one.
const String kAgentAuthorEmail = 'brainiacplus@local';

/// What the author of a commit says when the engine or the model that wrote
/// it is not known.
const String kUnknownEngine = 'motore non registrato';

/// `BrainiacPlus (<engine> · <model>)`: who wrote an agent's commit.
///
/// [engine] is the preset id (`ollama`, `ds4`, `llamacpp`, `custom`),
/// [model] the model that answered. Characters git refuses in a name
/// (`<`, `>`, line ends) are dropped; an empty part reads as
/// [kUnknownEngine].
String agentAuthorName({required String engine, required String model}) {
  String clean(String s) =>
      s.replaceAll(RegExp(r'[<>\u0000-\u001F\u007F]'), '').trim();
  final e = clean(engine);
  final m = clean(model);
  if (e.isEmpty && m.isEmpty) return 'BrainiacPlus ($kUnknownEngine)';
  if (m.isEmpty) return 'BrainiacPlus ($e)';
  if (e.isEmpty) return 'BrainiacPlus ($m)';
  return 'BrainiacPlus ($e · $m)';
}

/// The author name for the call that served last on [lastUrl] with
/// [lastModel], or, before any call, the configured [baseUrl] and [model].
/// A failover changes the url, and so the engine in the name. [nameOf]
/// turns Qwen's alias into the file it holds.
String agentAuthorFor({
  required String lastUrl,
  required String lastModel,
  required String baseUrl,
  required String model,
  String Function(String url, String model)? nameOf,
}) {
  final url = lastUrl.isEmpty ? baseUrl : lastUrl;
  final served = lastModel.isEmpty ? model : lastModel;
  return agentAuthorName(
    engine: url.isEmpty
        ? ''
        : (CloudProviders.forUrl(url)?.id.name ??
              LocalAiPresets.backendForUrl(url).name),
    model: served.isEmpty ? served : nameOf?.call(url, served) ?? served,
  );
}

/// [command] with the agent's author in its environment: any `git commit`
/// inside it — typed by hand, in a script, after `&&` — takes that author,
/// and the committer stays the user's git configuration. The environment
/// beats `-c user.name` for the author (tried with git on 2026-11-05).
String withAgentAuthor(String command, String authorName) =>
    'export GIT_AUTHOR_NAME=${shellQuote(authorName)} '
    'GIT_AUTHOR_EMAIL=${shellQuote(kAgentAuthorEmail)} && $command';

/// The rule in the agent's prompt: the app signs the commits.
const String gitAuthorRule =
    '\n\nGIT COMMITS: the app signs your commits — the author is set in the '
    'environment of every run command, the committer is the user. Run plain '
    '`git commit -m "..."`: never pass -c user.name, -c user.email or '
    '--author, and never change git config user.*.';
