// The tokens of the Git servers never reach the agent: not its files, not its
// commands, not what it reads.
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/io/git_host_store.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:brainiac_plus/features/ai_assistant/services/gateway_secret_scrubber.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart'
    show gatewayKnownSecrets;
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

const _hidden = '[valore nascosto: token]';

void main() {
  test('their folder is closed to the file tools and to the commands', () {
    expect(isGatewaySecretPath('/h/.brainiac/git_hosts/accounts.json'), isTrue);
    expect(isGatewaySecretPath('/h/.brainiac/git_hosts'), isTrue);
    expect(isGatewaySecretPath('/h/.brainiac/git_hosts_notes'), isFalse);
    expect(RunSandbox.tokenFolderNames, contains(kGitHostsFolder));
    expect(
      credentialFileNamedIn('cat ~/.brainiac/git_hosts/accounts.json'),
      isNotNull,
    );
    expect(credentialFileNamedIn(r'type .brainiac\git_hosts'), isNotNull);
  });

  test('the token of a Gitea has no shape: its value is known', () {
    final home = Directory.systemTemp.createTempSync('git_hosts_known');
    addTearDown(() => home.deleteSync(recursive: true));
    const token = '0123456789abcdef0123456789abcdef01234567';
    GitHostStore(home.path).put(
      GitHostAccount(
        kind: GitHostKind.gitea,
        server: GitServer.parse('git.example.com'),
        username: 'ada',
        token: token,
      ),
    );
    expect(gatewayKnownSecrets(home.path), [token]);
    expect(
      scrubGatewaySecrets('t=$token.', known: gatewayKnownSecrets(home.path)),
      't=$_hidden.',
    );
  });

  test('a GitLab token is told by its shape, new and old', () {
    for (final kind in [
      'glpat',
      'gloas',
      'gldt',
      'glrt',
      'glrtr',
      'glcbt',
      'glptt',
      'glft',
      'glimt',
      'glagent',
      'glwt',
      'glsoat',
      'glffct',
      'glhcat',
      'gljsrt',
    ]) {
      final old = '$kind-${'a_B-' * 5}';
      final routable = '$kind-${'Zz9' * 9}.01.${'ab1' * 3}';
      expect(
        scrubGatewaySecrets('A=$old, B="$routable".'),
        'A=$_hidden, B="$_hidden".',
        reason: kind,
      );
    }
    const words = 'glpat-short glossary- single-glrt x.y';
    expect(scrubGatewaySecrets(words), words);
  });
}
