import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// A `gh` that records what it is asked and answers [reply].
class _Gh {
  _Gh([this.reply = const ProcessRunResult.ok('[]')]);

  ProcessRunResult reply;
  final calls = <(List<String>, String?)>[];

  Future<ProcessRunResult> call(List<String> args, {String? input}) async {
    calls.add((args, input));
    return reply;
  }
}

const _prod = GhEnvLevel.environment('production');
const _repo = GhEnvLevel.repository();

void main() {
  group('isGithubSecretName', () {
    test('lettere, cifre e _, non GITHUB_', () {
      for (final ok in ['A', '_x', 'ENV_FILE_B64', 'api_key1']) {
        expect(isGithubSecretName(ok), isTrue, reason: ok);
      }
      for (final bad in [
        '',
        '1A',
        'A-B',
        'A.B',
        'A B',
        'github_x',
        'GITHUB_X',
        'GitHub_token',
      ]) {
        expect(isGithubSecretName(bad), isFalse, reason: bad);
      }
    });
  });

  group('GhEnvLevel', () {
    test('chiave, flag, etichetta', () {
      expect(_repo.key, 'repo');
      expect(_repo.flags, isEmpty);
      expect(_repo.label, 'repository');
      expect(_prod.key, 'env:production');
      expect(_prod.flags, ['--env', 'production']);
      expect(_prod.label, 'ambiente production');
      expect(GhEnvLevel.fromKey('env:production'), _prod);
      expect(GhEnvLevel.fromKey('repo'), _repo);
      expect(GhEnvLevel.fromKey('boh'), _repo);
      expect(GhEnvLevel.fromKey('env:'), _repo);
    });
  });

  group('liste', () {
    test('listSecrets legge nomi e date', () async {
      final gh = _Gh(
        const ProcessRunResult.ok(
          '[{"name":"api_key","updatedAt":"2026-11-20T10:00:00Z"}]',
        ),
      );
      final rows = await GhSecrets(gh.call).listSecrets('o/r', _repo);
      expect(rows.single.name, 'API_KEY');
      expect(rows.single.updatedAt, DateTime.utc(2026, 11, 20, 10));
      expect(gh.calls.single.$1, [
        'secret',
        'list',
        '-R',
        'github.com/o/r',
        '--json',
        'name,updatedAt',
      ]);
      expect(gh.calls.single.$2, isNull);

      await GhSecrets(gh.call).listSecrets('o/r', _prod);
      expect(gh.calls.last.$1, [
        'secret',
        'list',
        '-R',
        'github.com/o/r',
        '--env',
        'production',
        '--json',
        'name,updatedAt',
      ]);
    });

    test('listVariables legge anche i valori', () async {
      final gh = _Gh(
        const ProcessRunResult.ok(
          '[{"name":"URL","value":"https://x","updatedAt":"2026-11-20T10:00:00+01:00"}]',
        ),
      );
      final rows = await GhSecrets(gh.call).listVariables('o/r', _prod);
      expect(rows.single.name, 'URL');
      expect(rows.single.value, 'https://x');
      expect(rows.single.updatedAt, DateTime.utc(2026, 11, 20, 9));
      expect(gh.calls.single.$1, [
        'variable',
        'list',
        '-R',
        'github.com/o/r',
        '--env',
        'production',
        '--json',
        'name,value,updatedAt',
      ]);
    });

    test('malformed rows are skipped', () async {
      final gh = _Gh(
        const ProcessRunResult.ok(
          '[{"name":1},{"updatedAt":"x"},{"name":"NO_DATE"},'
          '{"name":"OK","updatedAt":"2026-11-20T10:00:00Z"},"junk"]',
        ),
      );
      final rows = await GhSecrets(gh.call).listSecrets('o/r', _repo);
      expect(rows.map((r) => r.name), ['OK']);

      final variables = _Gh(
        const ProcessRunResult.ok(
          '[{"name":"V","updatedAt":"2026-11-20T10:00:00Z"},'
          '{"name":"W","value":"w","updatedAt":"2026-11-20T10:00:00Z"}]',
        ),
      );
      final vRows = await GhSecrets(variables.call).listVariables('o/r', _repo);
      expect(vRows.map((r) => r.name), ['W']);

      gh.reply = const ProcessRunResult.ok('not json');
      expect(
        () => GhSecrets(gh.call).listSecrets('o/r', _repo),
        throwsA(isA<GhCallFailed>()),
      );
      gh.reply = const ProcessRunResult.ok('{"a":1}');
      expect(await GhSecrets(gh.call).listSecrets('o/r', _repo), isEmpty);
    });

    test('una lista fallita è GhCallFailed con la prima riga', () async {
      final gh = _Gh(
        const ProcessRunResult.failed('HTTP 403: Resource not accessible\nx'),
      );
      await expectLater(
        GhSecrets(gh.call).listVariables('o/r', _repo),
        throwsA(
          isA<GhCallFailed>().having(
            (e) => e.line,
            'line',
            'HTTP 403: Resource not accessible',
          ),
        ),
      );
    });

    test('environments list and 404', () async {
      final gh = _Gh(
        const ProcessRunResult.ok(
          '{"total_count":2,"environments":[{"name":"production"},'
          '{"name":"staging"},{"id":3}]}',
        ),
      );
      expect(await GhSecrets(gh.call).listEnvironments('o/r'), [
        'production',
        'staging',
      ]);
      expect(gh.calls.single.$1, [
        'api',
        '--hostname',
        'github.com',
        'repos/o/r/environments?per_page=100',
      ]);
      gh.reply = const ProcessRunResult.failed(
        'gh: Not Found (HTTP 404)\nHTTP 404: Not Found',
      );
      expect(await GhSecrets(gh.call).listEnvironments('o/r'), isEmpty);
      gh.reply = const ProcessRunResult.failed('HTTP 401: Bad credentials');
      expect(
        () => GhSecrets(gh.call).listEnvironments('o/r'),
        throwsA(isA<GhCallFailed>()),
      );
    });
  });

  test('isPublic legge la visibilità', () async {
    final gh = _Gh(const ProcessRunResult.ok('{"visibility":"PUBLIC"}'));
    final s = GhSecrets(gh.call);
    expect(await s.isPublic('o/r'), isTrue);
    expect(gh.calls.single.$1, [
      'repo',
      'view',
      'github.com/o/r',
      '--json',
      'visibility',
    ]);
    gh.reply = const ProcessRunResult.ok('{"visibility":"PRIVATE"}');
    expect(await s.isPublic('o/r'), isFalse);
    gh.reply = const ProcessRunResult.ok('{"visibility":"INTERNAL"}');
    expect(await s.isPublic('o/r'), isFalse);
    gh.reply = const ProcessRunResult.ok('{"visibility":"BOH"}');
    expect(await s.isPublic('o/r'), isNull);
    gh.reply = const ProcessRunResult.failed('HTTP 404');
    expect(await s.isPublic('o/r'), isNull);
    gh.reply = const ProcessRunResult.ok('nope');
    expect(await s.isPublic('o/r'), isNull);
    await expectLater(s.isPublic('bad'), throwsArgumentError);
  });

  group('scritture', () {
    test('the value goes on stdin only', () async {
      final gh = _Gh(const ProcessRunResult.ok(''));
      const value = 'sk-test-0001';
      final r = await GhSecrets(
        gh.call,
      ).setSecret('o/r', _repo, 'API_KEY', value);
      expect(r.ok, isTrue);
      expect(gh.calls.single.$1, [
        'secret',
        'set',
        'API_KEY',
        '-R',
        'github.com/o/r',
      ]);
      expect(gh.calls.single.$2, value);

      await GhSecrets(gh.call).setVariable('o/r', _prod, 'URL', 'https://x');
      expect(gh.calls.last.$1, [
        'variable',
        'set',
        'URL',
        '-R',
        'github.com/o/r',
        '--env',
        'production',
      ]);
      expect(gh.calls.last.$2, 'https://x');

      for (final (args, _) in gh.calls) {
        expect(args.join(' '), isNot(contains(value)));
        expect(args.join(' '), isNot(contains('https://x')));
        expect(args, isNot(contains('--body')));
        expect(args, isNot(contains('-b')));
        expect(args, isNot(contains('-f')));
      }
    });

    test('bad inputs never reach gh', () async {
      final gh = _Gh();
      final s = GhSecrets(gh.call);
      await expectLater(
        s.setSecret('o/r;x', _repo, 'A', 'v'),
        throwsArgumentError,
      );
      await expectLater(
        s.setSecret('o/r', _repo, '1A', 'v'),
        throwsArgumentError,
      );
      await expectLater(
        s.setVariable('o/r', _repo, 'GITHUB_TOKEN', 'v'),
        throwsArgumentError,
      );
      await expectLater(
        s.setSecret('o/r', const GhEnvLevel.environment('-x'), 'A', 'v'),
        throwsArgumentError,
      );
      await expectLater(
        s.setSecret('o/r', const GhEnvLevel.environment('a\nb'), 'A', 'v'),
        throwsArgumentError,
      );
      await expectLater(s.listSecrets('-R', _repo), throwsArgumentError);
      expect(gh.calls, isEmpty);
    });
  });

  test('withoutValue hides the value', () {
    expect(
      withoutValue('error sk-test-0001 x', 'sk-test-0001'),
      'error [valore nascosto] x',
    );
    expect(withoutValue('abc abc', 'abc'), 'abc abc');
    expect(withoutValue('', 'sk-test-0001'), '');
  });

  test('appGhInput spawns nothing under flutter test', () async {
    final r = await appGhInput(const ['secret', 'list']);
    expect(r.exitCode, 127);
  });
}
