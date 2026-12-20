/// The Actions secrets and variables of a repository, read and written
/// through the `gh` already logged in on the machine (spec
/// 2026-11-23-env-github, §6.3). A value reaches `gh` on stdin only: never
/// `--body`, never `-f`, never an argument, which every process of the
/// user could read.
library;

import 'dart:convert';
import 'dart:io';

import '../process_runner.dart';
import 'gh_client.dart' show GhCallFailed, isGithubRepoName;
import 'gh_process.dart';
import '../trusted_tools.dart';

/// How [GhSecrets] runs `gh`: an argument list, and the value on stdin.
typedef GhInputRunner =
    Future<ProcessRunResult> Function(List<String> args, {String? input});

/// The real `gh` with [input] on stdin, except under `flutter test`, where
/// it reads as not installed: no test reaches `gh` or GitHub unless it hands
/// a runner of its own, or sets [debugTrustedBinDirs]. gh comes from the
/// system folders (review of 7a8aa9c6, merge-5): it receives every value
/// sent, and a gh earlier on PATH would get them first.
Future<ProcessRunResult> appGhInput(List<String> args, {String? input}) async {
  if (Platform.environment['FLUTTER_TEST'] == 'true' &&
      debugTrustedBinDirs == null) {
    return const ProcessRunResult.failed(
      'gh disabilitato nei test',
      exitCode: 127,
    );
  }
  final gh = trustedTool('gh');
  if (gh == null) {
    return ProcessRunResult.failed(
      'gh non è in ${(debugTrustedBinDirs ?? kTrustedBinDirs).join(', ')}: '
      'i valori partono solo con un gh di sistema',
      exitCode: 127,
    );
  }
  return runGhProcess(args, executable: gh, stdinText: input);
}

final RegExp _secretName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

/// A name GitHub takes for a secret or a variable: letters, digits and
/// `_`, not starting with a digit nor with `GITHUB_` (in any case).
bool isGithubSecretName(String name) =>
    _secretName.hasMatch(name) && !name.toUpperCase().startsWith('GITHUB_');

/// Where a secret or a variable lives: the repository, or one of its
/// deployment environments.
class GhEnvLevel {
  const GhEnvLevel.repository() : environment = null;
  const GhEnvLevel.environment(String this.environment);

  /// The environment's name; null for the repository.
  final String? environment;

  /// How the registry keys this level: `repo` or `env:<name>`.
  String get key => environment == null ? 'repo' : 'env:$environment';

  /// The level of a [key]; anything unknown is the repository.
  static GhEnvLevel fromKey(String key) {
    if (key.startsWith('env:') && key.length > 4) {
      return GhEnvLevel.environment(key.substring(4));
    }
    return const GhEnvLevel.repository();
  }

  /// What `gh secret|variable` adds for this level.
  List<String> get flags =>
      environment == null ? const [] : ['--env', environment!];

  /// The level in the panel's words.
  String get label =>
      environment == null ? 'repository' : 'ambiente $environment';

  @override
  bool operator ==(Object other) =>
      other is GhEnvLevel && other.environment == environment;

  @override
  int get hashCode => environment.hashCode;

  @override
  String toString() => key;
}

/// One secret on GitHub: its name (upper-case, as GitHub keeps it) and when
/// it last changed. Never its value: GitHub does not give it back.
class GhSecretRow {
  const GhSecretRow(this.name, this.updatedAt);

  final String name;
  final DateTime updatedAt;
}

/// One variable on GitHub: name (upper-case), value in clear, last change.
class GhVariableRow {
  const GhVariableRow(this.name, this.value, this.updatedAt);

  final String name;
  final String value;
  final DateTime updatedAt;
}

/// [text] with every occurrence of [value] replaced: what an error line
/// says must never carry the value that was sent (it should not be there;
/// this costs nothing). Values shorter than four characters are left: they
/// would hide ordinary words.
String withoutValue(String text, String value) =>
    value.length < 4 ? text : text.replaceAll(value, '[valore nascosto]');

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

/// The host every call names: `-R owner/name` alone would resolve against
/// a `GH_HOST` set in the session, while the person confirms a github.com
/// account.
const String kGithubHost = 'github.com';

/// Reads and writes the secrets and variables of a repository. Argument
/// lists only, always `-R github.com/owner/name`: never the folder `gh` runs
/// in, never another host.
class GhSecrets {
  GhSecrets(this._run);

  final GhInputRunner _run;

  Future<List<GhSecretRow>> listSecrets(String repo, GhEnvLevel level) async {
    final list = await _json([
      'secret',
      'list',
      ..._where(repo, level),
      '--json',
      'name,updatedAt',
    ]);
    return [
      for (final e in list is List ? list : const [])
        if (e is Map &&
            e['name'] is String &&
            (e['name'] as String).isNotEmpty &&
            _date(e['updatedAt']) != null)
          GhSecretRow(
            (e['name'] as String).toUpperCase(),
            _date(e['updatedAt'])!,
          ),
    ];
  }

  Future<List<GhVariableRow>> listVariables(
    String repo,
    GhEnvLevel level,
  ) async {
    final list = await _json([
      'variable',
      'list',
      ..._where(repo, level),
      '--json',
      'name,value,updatedAt',
    ]);
    return [
      for (final e in list is List ? list : const [])
        if (e is Map &&
            e['name'] is String &&
            (e['name'] as String).isNotEmpty &&
            e['value'] is String &&
            _date(e['updatedAt']) != null)
          GhVariableRow(
            (e['name'] as String).toUpperCase(),
            e['value'] as String,
            _date(e['updatedAt'])!,
          ),
    ];
  }

  /// The deployment environments of [repo]; none when the repository has
  /// none to show (GitHub answers 404).
  Future<List<String>> listEnvironments(String repo) async {
    _checkRepo(repo);
    final r = await _run([
      'api',
      '--hostname',
      kGithubHost,
      'repos/$repo/environments?per_page=100',
    ]);
    if (!r.ok) {
      if (r.stderr.contains('HTTP 404')) return const [];
      throw GhCallFailed.from(r);
    }
    final Object? json;
    try {
      json = jsonDecode(r.stdout);
    } on FormatException {
      throw GhCallFailed('gh: output not JSON');
    }
    final list = json is Map ? json['environments'] : null;
    return [
      for (final e in list is List ? list : const [])
        if (e is Map && e['name'] is String && _isEnvironment(e['name']))
          e['name'] as String,
    ];
  }

  /// Whether [repo] is public: true for `PUBLIC`, false for `PRIVATE` and
  /// `INTERNAL`, null when `gh` cannot say. The encrypted copy of the
  /// `.env` warns in a public repo (spec §6.6).
  Future<bool?> isPublic(String repo) async {
    _checkRepo(repo);
    final r = await _run([
      'repo',
      'view',
      '$kGithubHost/$repo',
      '--json',
      'visibility',
    ]);
    if (!r.ok) return null;
    try {
      final json = jsonDecode(r.stdout);
      final v = json is Map ? json['visibility'] : null;
      return switch (v) {
        'PUBLIC' => true,
        'PRIVATE' || 'INTERNAL' => false,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  /// `gh secret set NAME -R repo [--env E]`, [value] on stdin.
  Future<ProcessRunResult> setSecret(
    String repo,
    GhEnvLevel level,
    String name,
    String value,
  ) => _set('secret', repo, level, name, value);

  /// `gh variable set NAME -R repo [--env E]`, [value] on stdin.
  Future<ProcessRunResult> setVariable(
    String repo,
    GhEnvLevel level,
    String name,
    String value,
  ) => _set('variable', repo, level, name, value);

  /// Async, so a refusal is the future's error like a failure of `gh`.
  Future<ProcessRunResult> _set(
    String group,
    String repo,
    GhEnvLevel level,
    String name,
    String value,
  ) async {
    if (!isGithubSecretName(name)) {
      throw ArgumentError.value(name, 'name', 'not a GitHub secret name');
    }
    final where = _where(repo, level);
    return _run([group, 'set', name, ...where], input: value);
  }

  /// `-R github.com/repo [--env E]`, after checking both: nothing
  /// malformed ever reaches `gh`, where it could read as a flag.
  List<String> _where(String repo, GhEnvLevel level) {
    _checkRepo(repo);
    final env = level.environment;
    if (env != null && !_isEnvironment(env)) {
      throw ArgumentError.value(env, 'environment', 'not an environment');
    }
    return ['-R', '$kGithubHost/$repo', ...level.flags];
  }

  void _checkRepo(String repo) {
    if (!isGithubRepoName(repo)) {
      throw ArgumentError.value(repo, 'repo', 'not owner/name');
    }
  }

  static bool _isEnvironment(Object? name) =>
      name is String &&
      name.trim().isNotEmpty &&
      name.length <= 255 &&
      !name.startsWith('-') &&
      !name.contains('\n') &&
      !name.contains('\r');

  Future<Object?> _json(List<String> args) async {
    final r = await _run(args);
    if (!r.ok) throw GhCallFailed.from(r);
    try {
      return jsonDecode(r.stdout);
    } on FormatException {
      throw GhCallFailed('gh: output not JSON');
    }
  }
}
