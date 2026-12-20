/// What a project's `.env` has on GitHub and what it may send there (spec
/// 2026-11-23-env-github, §6.1–§6.2). Pure Dart, no IO: the states of the
/// rows, why a variable cannot go, the whole-file secret, and the sentence
/// the person confirms.
library;

import 'dart:convert';

import '../cloud/project_env_file.dart';
import 'gh_secrets.dart';
import 'github_env_sync_store.dart';

/// GitHub's limit for a secret and for a variable.
const int kGithubValueMaxBytes = 48 * 1024;

/// How much later than the recorded send GitHub's `updatedAt` may be before
/// the secret reads as changed on GitHub (clocks and the request itself).
const Duration kGithubChangeSlack = Duration(minutes: 2);

/// The whole-file secret's name when the person has not chosen one: the
/// one the workflow of `verdeurbano` reads.
const String kDefaultFileSecret = 'ENV_FILE_B64';

/// Where a `.env` name stands on GitHub, at one level.
enum GithubRowState {
  absent,
  variableSame,
  variableDiffers,
  secretCurrent,
  secretStale,
  secretChangedOnGithub,
  secretUnknown,
}

/// The state of a secret named [name] (upper) whose `.env` value is
/// [value], from what this PC recorded sending.
GithubRowState _secretState(
  GhSecretRow row,
  String value,
  SentRecord? record,
  SentKind kind,
) {
  if (record == null || record.kind != kind) {
    return GithubRowState.secretUnknown;
  }
  if (row.updatedAt.isAfter(record.sentAt.add(kGithubChangeSlack))) {
    return GithubRowState.secretChangedOnGithub;
  }
  return record.matches(value)
      ? GithubRowState.secretCurrent
      : GithubRowState.secretStale;
}

/// The state of every distinct name of [env] at [level], keyed by the name
/// as the `.env` writes it. The value of a name is its last line. A name
/// that is both a secret and a variable reads as the secret.
Map<String, GithubRowState> githubStatesFor({
  required ProjectEnvFile env,
  required List<GhSecretRow> secrets,
  required List<GhVariableRow> variables,
  required RepoSync? sync,
  required GhEnvLevel level,
}) {
  final secretByName = {for (final s in secrets) s.name: s};
  final variableByName = {for (final v in variables) v.name: v};
  final out = <String, GithubRowState>{};
  for (final e in env.entries) {
    if (out.containsKey(e.name)) continue;
    final upper = e.name.toUpperCase();
    final value = env.valueOf(e.name) ?? '';
    final secret = secretByName[upper];
    final variable = variableByName[upper];
    if (secret != null) {
      out[e.name] = _secretState(
        secret,
        value,
        sync?.sent[RepoSync.keyOf(level, upper)],
        SentKind.secret,
      );
    } else if (variable != null) {
      out[e.name] = variable.value == value
          ? GithubRowState.variableSame
          : GithubRowState.variableDiffers;
    } else {
      out[e.name] = GithubRowState.absent;
    }
  }
  return out;
}

/// The words beside a row of the panel; empty when the name is not on
/// GitHub.
String githubBadge(GithubRowState s) => switch (s) {
  GithubRowState.absent => '',
  GithubRowState.variableSame => 'GitHub: variabile, uguale',
  GithubRowState.variableDiffers => 'GitHub: variabile, diversa',
  GithubRowState.secretCurrent => 'GitHub: segreto, aggiornato',
  GithubRowState.secretStale => 'GitHub: segreto, da aggiornare',
  GithubRowState.secretChangedOnGithub => 'GitHub: segreto, cambiato su GitHub',
  GithubRowState.secretUnknown => 'GitHub: segreto, valore sconosciuto',
};

/// The names GitHub has both as a secret and as a variable (upper-case):
/// the row reads as the secret, and says the variable is there too (a
/// variable sent as a secret later stays on GitHub, in clear).
Set<String> alsoVariable({
  required List<GhSecretRow> secrets,
  required List<GhVariableRow> variables,
}) {
  final secretNames = {for (final s in secrets) s.name};
  return {
    for (final v in variables)
      if (secretNames.contains(v.name)) v.name,
  };
}

/// [githubBadge] for the `.env` name [name], with « · anche variabile»
/// when GitHub has a variable of that name too ([both], from
/// [alsoVariable]).
String githubBadgeOf(String name, GithubRowState state, Set<String> both) {
  final badge = githubBadge(state);
  if (badge.isEmpty || !both.contains(name.toUpperCase())) return badge;
  return '$badge · anche variabile';
}

/// The names GitHub has (secrets and variables) that no name of [env]
/// matches once upper-cased, without [exclude] (the whole-file secrets,
/// shown apart), sorted.
List<String> onlyOnGithub({
  required ProjectEnvFile env,
  required List<GhSecretRow> secrets,
  required List<GhVariableRow> variables,
  Set<String> exclude = const {},
}) {
  final local = {for (final e in env.entries) e.name.toUpperCase()};
  final skip = {for (final x in exclude) x.toUpperCase()};
  return {
    for (final s in secrets) s.name,
    for (final v in variables) v.name,
  }.where((n) => !local.contains(n) && !skip.contains(n)).toList()..sort();
}

/// A whole-file secret sent from this PC, as it stands now.
class FileSecretState {
  const FileSecretState(this.name, this.count, this.state);

  /// The secret's name on GitHub.
  final String name;

  /// How many variables the file carried when it was sent.
  final int count;

  /// [GithubRowState.secretCurrent], [GithubRowState.secretStale] or
  /// [GithubRowState.secretChangedOnGithub].
  final GithubRowState state;
}

/// The whole-file secrets this PC sent at [level] that GitHub still has:
/// each recomposed from the lines of its names in [env] today, to say
/// whether it needs sending again.
List<FileSecretState> fileSecretsOf({
  required ProjectEnvFile env,
  required List<GhSecretRow> secrets,
  required RepoSync? sync,
  required GhEnvLevel level,
}) {
  if (sync == null) return const [];
  final secretByName = {for (final s in secrets) s.name: s};
  final prefix = '${level.key}|';
  final out = <FileSecretState>[];
  for (final e in sync.sent.entries) {
    if (!e.key.startsWith(prefix) || e.value.kind != SentKind.file) continue;
    final name = e.key.substring(prefix.length);
    final row = secretByName[name];
    if (row == null) continue;
    final content = fileSecretContent(env, e.value.names);
    out.add(
      FileSecretState(
        name,
        e.value.names.length,
        _secretState(row, content, e.value, SentKind.file),
      ),
    );
  }
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}

/// Why [name] with [value] cannot go to GitHub, or null. [takenUpper]: the
/// upper-cased names already chosen before this one (GitHub does not tell
/// `apiKey` from `APIKEY`).
String? sendRefusal(
  String name,
  String? value, {
  required Set<String> takenUpper,
}) {
  if (!isGithubSecretName(name)) {
    return 'nome non valido per GitHub (lettere, cifre e _; non GITHUB_)';
  }
  if (takenUpper.contains(name.toUpperCase())) {
    return "stesso nome di un'altra variabile, per GitHub";
  }
  if (value == null || value.isEmpty) return 'valore vuoto';
  if (value.endsWith('\n') || value.endsWith('\r')) {
    return 'finisce con un a capo: gh lo toglierebbe';
  }
  if (utf8.encode(value).length > kGithubValueMaxBytes) return 'più di 48 KB';
  return null;
}

/// The text of a whole-file secret: the lines of [names] as the `.env`
/// writes them (see [ProjectEnvFile.linesFor]).
String fileSecretContent(ProjectEnvFile env, Iterable<String> names) =>
    env.linesFor(names);

/// [content] as the secret's value: standard base64 on one line, as a
/// workflow decodes it (`echo "$ENV_FILE_B64" | base64 -d > .env`).
String fileSecretValue(String content) => base64Encode(utf8.encode(content));

/// One variable at a time, or the whole file in one secret.
enum SendMode { perName, wholeFile }

/// A `.env` name chosen to go, and how.
class SendChoice {
  const SendChoice(this.name, this.kind);

  final String name;
  final SentKind kind;
}

String _count(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

String _two(int n) => n.toString().padLeft(2, '0');

/// The sentence the person confirms: account, what, where.
String describeSend({
  required String? login,
  required String repo,
  required GhEnvLevel level,
  required SendMode mode,
  required List<SendChoice> choices,
  String? fileSecret,
  DateTime? fileSecretUpdatedAt,
}) {
  if (choices.isEmpty) return 'Niente da mandare.';
  final who = login == null ? 'Manda a GitHub' : 'Manda a GitHub come $login';
  final where = '→ $repo, ${level.label}.';
  if (mode == SendMode.wholeFile) {
    final name = fileSecret ?? kDefaultFileSecret;
    final file = _count(choices.length, 'variabile', 'variabili');
    final then = fileSecretUpdatedAt == null
        ? 'Il segreto è nuovo.'
        : () {
            final d = fileSecretUpdatedAt.toLocal();
            return "Sostituisce quello che c'è (aggiornato il "
                '${_two(d.day)}/${_two(d.month)}/${d.year}).';
          }();
    return '$who: il segreto $name con un file di $file $where $then';
  }
  final secrets = [
    for (final c in choices)
      if (c.kind != SentKind.variable) c.name.toUpperCase(),
  ];
  final variables = [
    for (final c in choices)
      if (c.kind == SentKind.variable) c.name.toUpperCase(),
  ];
  final parts = [
    if (secrets.isNotEmpty)
      '${_count(secrets.length, 'segreto', 'segreti')} (${secrets.join(', ')})',
    if (variables.isNotEmpty)
      '${_count(variables.length, 'variabile', 'variabili')} '
          '(${variables.join(', ')})',
  ];
  return '$who: ${parts.join(' e ')} $where';
}
