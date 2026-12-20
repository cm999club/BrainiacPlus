/// `.env` variables on GitHub, live check (spec 2026-11-23-env-github,
/// §6.11): `GhSecrets` against the real GitHub, with the real `gh` of this
/// machine.
///
/// Run ONLY with the person's ok: it writes to GitHub. Skipped unless
/// `ENV_GITHUB_LIVE=1` and `ENV_GITHUB_LIVE_REPO` names a test repo
/// (`owner/name`) the active `gh` account can administer:
///
/// ```
/// ENV_GITHUB_LIVE=1 ENV_GITHUB_LIVE_REPO=owner/name \
///   flutter test test/live/env_github_live_check_test.dart
/// ```
///
/// It sets a secret and a variable with FAKE values
/// (`BRAINIAC_LIVE_CHECK_SECRET`, `BRAINIAC_LIVE_CHECK_VAR`), reads them
/// back (the secret by name and date, the variable by value), then deletes
/// both. No value of any `.env` is ever used.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_process.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:flutter_test/flutter_test.dart';

const String _skipReason =
    'live check — ENV_GITHUB_LIVE=1 ENV_GITHUB_LIVE_REPO=<owner/name> '
    'flutter test test/live/env_github_live_check_test.dart';

final bool _live =
    Platform.environment['ENV_GITHUB_LIVE'] == '1' &&
    (Platform.environment['ENV_GITHUB_LIVE_REPO'] ?? '').isNotEmpty;

void main() {
  test(
    'a fake secret and a fake variable go to GitHub and come back',
    () async {
      final repo = Platform.environment['ENV_GITHUB_LIVE_REPO']!;
      final gh = GhSecrets(
        (args, {input}) => runGhProcess(args, stdinText: input),
      );
      const level = GhEnvLevel.repository();
      const secretName = 'BRAINIAC_LIVE_CHECK_SECRET';
      const varName = 'BRAINIAC_LIVE_CHECK_VAR';
      final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
      final fake = 'fake-$stamp';

      addTearDown(() async {
        await runGhProcess(['secret', 'delete', secretName, '-R', repo]);
        await runGhProcess(['variable', 'delete', varName, '-R', repo]);
      });

      final before = DateTime.now().toUtc().subtract(
        const Duration(minutes: 2),
      );
      final s = await gh.setSecret(repo, level, secretName, fake);
      expect(s.ok, isTrue, reason: s.stderr);
      final v = await gh.setVariable(repo, level, varName, fake);
      expect(v.ok, isTrue, reason: v.stderr);

      final secrets = await gh.listSecrets(repo, level);
      final row = secrets.firstWhere((r) => r.name == secretName);
      expect(row.updatedAt.isAfter(before), isTrue);

      final variables = await gh.listVariables(repo, level);
      expect(
        variables.firstWhere((r) => r.name == varName).value,
        fake,
        reason: 'the value went on stdin and came back whole',
      );

      expect(await gh.isPublic(repo), isNotNull);
    },
    skip: _live ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
