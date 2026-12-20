import 'dart:convert';
import 'dart:math';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_plan.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _repo = GhEnvLevel.repository();
const _prod = GhEnvLevel.environment('production');
final _sent = DateTime.utc(2026, 11, 23, 21, 40);

SentRecord _fp(String value, {SentKind kind = SentKind.secret}) =>
    fingerprintOf(value, kind: kind, at: _sent, random: Random(1));

RepoSync _sync(Map<String, SentRecord> sent) => RepoSync(sent: sent);

void main() {
  group('githubStatesFor', () {
    final env = ProjectEnvFile.parse(
      'NEW=1\nCUR=c\nSTALE=s2\nCHG=x\nUNK=u\nVSAME=v\nVDIFF=local\n',
    );
    final secrets = [
      GhSecretRow('CUR', _sent),
      GhSecretRow('STALE', _sent),
      GhSecretRow('CHG', _sent.add(const Duration(minutes: 3))),
      GhSecretRow('UNK', _sent),
    ];
    final variables = [
      GhVariableRow('VSAME', 'v', _sent),
      GhVariableRow('VDIFF', 'remote', _sent),
    ];
    final sync = _sync({
      'repo|CUR': _fp('c'),
      'repo|STALE': _fp('s1'),
      'repo|CHG': _fp('x'),
    });

    test('ogni stato', () {
      final states = githubStatesFor(
        env: env,
        secrets: secrets,
        variables: variables,
        sync: sync,
        level: _repo,
      );
      expect(states, {
        'NEW': GithubRowState.absent,
        'CUR': GithubRowState.secretCurrent,
        'STALE': GithubRowState.secretStale,
        'CHG': GithubRowState.secretChangedOnGithub,
        'UNK': GithubRowState.secretUnknown,
        'VSAME': GithubRowState.variableSame,
        'VDIFF': GithubRowState.variableDiffers,
      });
    });

    test('changed on GitHub after 2 minutes, not before', () {
      GithubRowState stateAt(Duration after) => githubStatesFor(
        env: ProjectEnvFile.parse('A=v\n'),
        secrets: [GhSecretRow('A', _sent.add(after))],
        variables: const [],
        sync: _sync({'repo|A': _fp('v')}),
        level: _repo,
      )['A']!;
      expect(
        stateAt(const Duration(minutes: 3)),
        GithubRowState.secretChangedOnGithub,
      );
      expect(stateAt(const Duration(minutes: 1)), GithubRowState.secretCurrent);
      expect(stateAt(Duration.zero), GithubRowState.secretCurrent);
    });

    test('un altro livello non conta', () {
      final s = githubStatesFor(
        env: ProjectEnvFile.parse('A=v\n'),
        secrets: [GhSecretRow('A', _sent)],
        variables: const [],
        sync: _sync({'repo|A': _fp('v')}),
        level: _prod,
      );
      expect(s['A'], GithubRowState.secretUnknown);
    });

    test('duplicate name uses its last line', () {
      final s = githubStatesFor(
        env: ProjectEnvFile.parse('A=old\nA=new\n'),
        secrets: [GhSecretRow('A', _sent)],
        variables: const [],
        sync: _sync({'repo|A': _fp('new')}),
        level: _repo,
      );
      expect(s, {'A': GithubRowState.secretCurrent});
    });

    test('il nome del .env in minuscolo trova quello di GitHub', () {
      final s = githubStatesFor(
        env: ProjectEnvFile.parse('api_key=v\n'),
        secrets: [GhSecretRow('API_KEY', _sent)],
        variables: const [],
        sync: _sync({'repo|API_KEY': _fp('v')}),
        level: _repo,
      );
      expect(s, {'api_key': GithubRowState.secretCurrent});
    });

    test('segreto e variabile con lo stesso nome: vale il segreto', () {
      final s = githubStatesFor(
        env: ProjectEnvFile.parse('A=v\n'),
        secrets: [GhSecretRow('A', _sent)],
        variables: [GhVariableRow('A', 'v', _sent)],
        sync: null,
        level: _repo,
      );
      expect(s['A'], GithubRowState.secretUnknown);
    });

    test('un record di un file intero non dice niente di un nome', () {
      final s = githubStatesFor(
        env: ProjectEnvFile.parse('A=v\n'),
        secrets: [GhSecretRow('A', _sent)],
        variables: const [],
        sync: _sync({'repo|A': _fp('v', kind: SentKind.file)}),
        level: _repo,
      );
      expect(s['A'], GithubRowState.secretUnknown);
    });
  });

  test('alsoVariable: names both secret and variable', () {
    expect(
      alsoVariable(
        secrets: [GhSecretRow('URL', _sent), GhSecretRow('A', _sent)],
        variables: [GhVariableRow('URL', 'x', _sent)],
      ),
      {'URL'},
    );
    expect(
      githubBadgeOf('url', GithubRowState.secretCurrent, {'URL'}),
      'GitHub: segreto, aggiornato · anche variabile',
    );
    expect(
      githubBadgeOf('A', GithubRowState.secretCurrent, {'URL'}),
      'GitHub: segreto, aggiornato',
    );
    expect(githubBadgeOf('B', GithubRowState.absent, {'URL'}), '');
  });

  test('githubBadge', () {
    expect(githubBadge(GithubRowState.absent), '');
    expect(
      githubBadge(GithubRowState.variableSame),
      'GitHub: variabile, uguale',
    );
    expect(
      githubBadge(GithubRowState.variableDiffers),
      'GitHub: variabile, diversa',
    );
    expect(
      githubBadge(GithubRowState.secretCurrent),
      'GitHub: segreto, aggiornato',
    );
    expect(
      githubBadge(GithubRowState.secretStale),
      'GitHub: segreto, da aggiornare',
    );
    expect(
      githubBadge(GithubRowState.secretChangedOnGithub),
      'GitHub: segreto, cambiato su GitHub',
    );
    expect(
      githubBadge(GithubRowState.secretUnknown),
      'GitHub: segreto, valore sconosciuto',
    );
  });

  test('onlyOnGithub', () {
    final env = ProjectEnvFile.parse('api_key=1\n');
    final secrets = [
      GhSecretRow('API_KEY', _sent),
      GhSecretRow('SUPABASE_ACCESS_TOKEN', _sent),
      GhSecretRow('ENV_FILE_B64', _sent),
    ];
    final variables = [GhVariableRow('A_VAR', 'x', _sent)];
    expect(onlyOnGithub(env: env, secrets: secrets, variables: variables), [
      'A_VAR',
      'ENV_FILE_B64',
      'SUPABASE_ACCESS_TOKEN',
    ]);
    expect(
      onlyOnGithub(
        env: env,
        secrets: secrets,
        variables: variables,
        exclude: {'env_file_b64'},
      ),
      ['A_VAR', 'SUPABASE_ACCESS_TOKEN'],
    );
  });

  group('fileSecretsOf', () {
    final env = ProjectEnvFile.parse('A=1\nB=2\nC=3\n');
    final content = fileSecretContent(env, ['A', 'B']);

    test('uguale, da aggiornare, cambiato, sparito', () {
      FileSecretState? stateOf(
        ProjectEnvFile e, {
        Duration after = Duration.zero,
        bool onGithub = true,
      }) {
        final list = fileSecretsOf(
          env: e,
          secrets: [
            if (onGithub) GhSecretRow('ENV_FILE_B64', _sent.add(after)),
          ],
          sync: _sync({
            'repo|ENV_FILE_B64': fingerprintOf(
              content,
              kind: SentKind.file,
              at: _sent,
              names: const ['A', 'B'],
            ),
            'repo|A': _fp('1'),
          }),
          level: _repo,
        );
        return list.isEmpty ? null : list.single;
      }

      final same = stateOf(env)!;
      expect(same.name, 'ENV_FILE_B64');
      expect(same.count, 2);
      expect(same.state, GithubRowState.secretCurrent);
      expect(
        stateOf(ProjectEnvFile.parse('A=1\nB=changed\n'))!.state,
        GithubRowState.secretStale,
      );
      expect(
        stateOf(env, after: const Duration(minutes: 5))!.state,
        GithubRowState.secretChangedOnGithub,
      );
      expect(stateOf(env, onGithub: false), isNull);
    });
  });

  group('sendRefusal', () {
    test('un nome buono passa', () {
      expect(sendRefusal('A', 'v', takenUpper: const {}), isNull);
    });

    test('ogni motivo, in ordine', () {
      expect(
        sendRefusal('my.key', 'v', takenUpper: const {}),
        'nome non valido per GitHub (lettere, cifre e _; non GITHUB_)',
      );
      expect(
        sendRefusal('GITHUB_TOKEN', 'v', takenUpper: const {}),
        'nome non valido per GitHub (lettere, cifre e _; non GITHUB_)',
      );
      expect(sendRefusal('A', '', takenUpper: const {}), 'valore vuoto');
      expect(sendRefusal('A', null, takenUpper: const {}), 'valore vuoto');
    });

    test('case collision refuses the second', () {
      expect(
        sendRefusal('APIKEY', 'v', takenUpper: const {'APIKEY'}),
        "stesso nome di un'altra variabile, per GitHub",
      );
    });

    test('inner newline passes, trailing newline refused', () {
      expect(sendRefusal('A', 'a\nb', takenUpper: const {}), isNull);
      for (final v in ['ab\n', 'ab\r', 'ab\r\n']) {
        expect(
          sendRefusal('A', v, takenUpper: const {}),
          'finisce con un a capo: gh lo toglierebbe',
        );
      }
    });

    test('48 KB pass, one byte more is refused', () {
      expect(
        sendRefusal('A', 'x' * kGithubValueMaxBytes, takenUpper: const {}),
        isNull,
      );
      expect(
        sendRefusal(
          'A',
          'x' * (kGithubValueMaxBytes + 1),
          takenUpper: const {},
        ),
        'più di 48 KB',
      );
      // Bytes, not characters: «è» is two.
      expect(
        sendRefusal('A', 'è' * 24577, takenUpper: const {}),
        'più di 48 KB',
      );
    });
  });

  test('fileSecretValue decodes back to the content, in file order', () {
    final env = ProjectEnvFile.parse("B='x \$y'\nA=1\n");
    final content = fileSecretContent(env, {'A', 'B'});
    expect(content, "B='x \$y'\nA=1\n");
    final value = fileSecretValue(content);
    expect(value, isNot(contains('\n')));
    expect(utf8.decode(base64Decode(value)), content);
  });

  group('describeSend', () {
    test('una per volta', () {
      expect(
        describeSend(
          login: 'cm999club',
          repo: 'cm999club/verdeurbano',
          level: _repo,
          mode: SendMode.perName,
          choices: const [
            SendChoice('A', SentKind.secret),
            SendChoice('b', SentKind.secret),
            SendChoice('C', SentKind.variable),
          ],
        ),
        'Manda a GitHub come cm999club: 2 segreti (A, B) e 1 variabile (C) '
        '→ cm999club/verdeurbano, repository.',
      );
    });

    test('solo un segreto, senza account', () {
      expect(
        describeSend(
          login: null,
          repo: 'o/r',
          level: _prod,
          mode: SendMode.perName,
          choices: const [SendChoice('A', SentKind.secret)],
        ),
        'Manda a GitHub: 1 segreto (A) → o/r, ambiente production.',
      );
      expect(
        describeSend(
          login: null,
          repo: 'o/r',
          level: _repo,
          mode: SendMode.perName,
          choices: const [
            SendChoice('X', SentKind.variable),
            SendChoice('Y', SentKind.variable),
          ],
        ),
        'Manda a GitHub: 2 variabili (X, Y) → o/r, repository.',
      );
    });

    test('il file intero, che sostituisce', () {
      expect(
        describeSend(
          login: 'cm999club',
          repo: 'cm999club/verdeurbano',
          level: _prod,
          mode: SendMode.wholeFile,
          choices: [
            for (var i = 0; i < 9; i++) SendChoice('V$i', SentKind.file),
          ],
          fileSecret: 'ENV_FILE_B64',
          fileSecretUpdatedAt: DateTime.utc(2026, 7, 18, 12),
        ),
        'Manda a GitHub come cm999club: il segreto ENV_FILE_B64 con un file '
        'di 9 variabili → cm999club/verdeurbano, ambiente production. '
        "Sostituisce quello che c'è (aggiornato il 18/07/2026).",
      );
    });

    test('il file intero, nuovo, una variabile', () {
      expect(
        describeSend(
          login: 'cm999club',
          repo: 'o/r',
          level: _repo,
          mode: SendMode.wholeFile,
          choices: const [SendChoice('A', SentKind.file)],
          fileSecret: 'ENV_FILE_B64',
        ),
        'Manda a GitHub come cm999club: il segreto ENV_FILE_B64 con un file '
        'di 1 variabile → o/r, repository. Il segreto è nuovo.',
      );
    });

    test('niente', () {
      expect(
        describeSend(
          login: 'x',
          repo: 'o/r',
          level: _repo,
          mode: SendMode.perName,
          choices: const [],
        ),
        'Niente da mandare.',
      );
    });
  });
}
