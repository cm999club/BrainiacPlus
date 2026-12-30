// The address of a server, an account, and the file they live in.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/io/git_host_store.dart';
import 'package:flutter_test/flutter_test.dart';

GitHostAccount account(
  String server, {
  String token = 'glpat-ABCDEFGHIJKLMNOP',
  GitHostKind kind = GitHostKind.gitlab,
  List<String> scopes = const ['api'],
  DateTime? expiresAt,
}) => GitHostAccount(
  kind: kind,
  server: GitServer.parse(server),
  username: 'ada',
  name: 'Ada',
  userId: 7,
  token: token,
  tokenName: 'BrainiacPlus',
  scopes: scopes,
  expiresAt: expiresAt,
  version: '19.7.0',
);

void main() {
  group('GitServer.parse', () {
    const good = {
      'gitlab.com': 'https://gitlab.com',
      ' GitLab.Example.com/ ': 'https://gitlab.example.com',
      'https://git.example.com:8443/': 'https://git.example.com:8443',
      'https://git.example.com:443': 'https://git.example.com',
      'https://user:secret@git.example.com/a?b#c': 'https://git.example.com/a',
      'example.com//gitlab/': 'https://example.com/gitlab',
      'git@git.example.com:group/name.git': 'https://git.example.com',
      'ssh://git@git.example.com:2222/a/b.git': 'https://git.example.com',
      '192.168.1.20:3000': 'https://192.168.1.20:3000',
    };
    good.forEach((typed, base) {
      test('«$typed»', () => expect('${GitServer.parse(typed)}', base));
    });

    const bad = {
      '': GitAddressProblem.empty,
      '   ': GitAddressProblem.empty,
      'http://git.example.com': GitAddressProblem.notEncrypted,
      'ftp://git.example.com': GitAddressProblem.invalid,
      'two words': GitAddressProblem.invalid,
      '-oProxyCommand=x': GitAddressProblem.invalid,
      'https://': GitAddressProblem.invalid,
      'git_lab.example.com': GitAddressProblem.invalid,
    };
    bad.forEach((typed, problem) {
      test('«$typed» → ${problem.name}', () {
        expect(
          () => GitServer.parse(typed),
          throwsA(
            isA<GitAddressException>().having(
              (e) => e.problem,
              'problem',
              problem,
            ),
          ),
        );
      });
    });

    test('a pasted page tries its own folders first, then the server', () {
      expect(
        [
          for (final s in GitServer.parse(
            'https://example.com:8443/gitlab/group/name',
          ).candidates)
            '$s',
        ],
        [
          'https://example.com:8443/gitlab/group/name',
          'https://example.com:8443/gitlab/group',
          'https://example.com:8443/gitlab',
          'https://example.com:8443',
        ],
      );
    });

    test('authority is what git matches a password with', () {
      expect(GitServer.parse('git.example.com').authority, 'git.example.com');
      expect(
        GitServer.parse('git.example.com:8443/x').authority,
        'git.example.com:8443',
      );
      expect(GitServer.parse('a.example/gitlab').label, 'a.example/gitlab');
    });
  });

  group('GitHostAccount', () {
    test('stops working at the instant it ends, not a day later', () {
      final end = DateTime.utc(2027, 1, 10);
      final a = account('gitlab.com', expiresAt: end);
      expect(a.expiredAt(end.subtract(const Duration(seconds: 1))), isFalse);
      expect(a.expiredAt(end), isTrue);
      expect(a.daysLeftAt(DateTime.utc(2027)), 9);
      expect(a.daysLeftAt(DateTime.utc(2028)), 0);
      expect(account('gitlab.com').daysLeftAt(end), isNull);
    });

    test('what the token may do decides what the app offers', () {
      expect(account('gitlab.com').canUseApi, isTrue);
      expect(account('gitlab.com').canRenew, isTrue);
      final gitOnly = account('gitlab.com', scopes: ['write_repository']);
      expect(gitOnly.canUseApi, isFalse);
      expect(gitOnly.canRenew, isFalse);
      final tea = account('gitea.com', kind: GitHostKind.gitea, scopes: []);
      expect(tea.canUseApi, isTrue);
      expect(tea.canRenew, isFalse);
      expect(
        account('bitbucket.org', kind: GitHostKind.other).canUseApi,
        isFalse,
      );
    });

    test('GitLab gives a private address for the commits', () {
      expect(
        account('git.example.com').privateEmail,
        '7-ada@users.noreply.git.example.com',
      );
      expect(
        account('gitea.com', kind: GitHostKind.gitea).privateEmail,
        isNull,
      );
    });

    test('a token with a line break cannot reach git', () {
      final json = account('gitlab.com').toJson();
      expect(GitHostAccount.tryFromJson(json)!.token, startsWith('glpat-'));
      expect(
        GitHostAccount.tryFromJson({...json, 'token': 'a\nhost=evil'}),
        isNull,
      );
      expect(GitHostAccount.tryFromJson({...json, 'username': ''}), isNull);
      expect(
        GitHostAccount.tryFromJson({...json, 'server': 'http://x.example'}),
        isNull,
      );
      expect(GitHostAccount.tryFromJson({...json, 'kind': 'svn'}), isNull);
      expect(GitHostAccount.tryFromJson('x'), isNull);
    });
  });

  group('GitHostStore', () {
    late Directory home;
    late GitHostStore store;
    setUp(() {
      home = Directory.systemTemp.createTempSync('git_hosts');
      store = GitHostStore(home.path);
    });
    tearDown(() => home.deleteSync(recursive: true));

    test('one account a server; a new one takes the old place', () {
      expect(store.read(), isEmpty);
      expect(store.put(account('gitlab.com')), isTrue);
      expect(store.put(account('git.example.com')), isTrue);
      expect(store.put(account('gitlab.com', token: 'glpat-new-one')), isTrue);
      expect(
        [for (final a in store.read()) (a.server.label, a.token)],
        [
          ('gitlab.com', 'glpat-new-one'),
          ('git.example.com', 'glpat-ABCDEFGHIJKLMNOP'),
        ],
      );
      final back = store.of(GitServer.gitlabCom)!;
      expect(back.scopes, ['api']);
      expect(back.version, '19.7.0');
      expect(store.secrets(), ['glpat-new-one', 'glpat-ABCDEFGHIJKLMNOP']);
    });

    test('the last one out takes the file away', () {
      store.put(account('gitlab.com'));
      store.put(account('git.example.com'));
      expect(store.remove(GitServer.gitlabCom), isTrue);
      expect(store.read().single.server.label, 'git.example.com');
      expect(store.remove(GitServer.parse('git.example.com')), isTrue);
      expect(store.file.existsSync(), isFalse);
      expect(store.remove(GitServer.gitlabCom), isTrue);
    });

    test('only the owner reads it', () {
      store.put(account('gitlab.com'));
      expect(store.file.statSync().modeString(), 'rw-------');
      expect(store.file.parent.statSync().modeString(), 'rwx------');
    }, testOn: '!windows');

    test('a file of a newer version is read, never written over', () {
      store.put(account('gitlab.com'));
      final newer = {
        'schema': 2,
        'accounts': [account('gitlab.com').toJson(), 'something new'],
      };
      store.file.writeAsStringSync(jsonEncode(newer));
      expect(store.read(), hasLength(1));
      expect(store.put(account('git.example.com')), isFalse);
      expect(store.remove(GitServer.gitlabCom), isFalse);
      expect(jsonDecode(store.file.readAsStringSync()), newer);
    });

    test('a broken file, or a link in its place, is no account', () {
      store.put(account('gitlab.com'));
      store.file.writeAsStringSync('{');
      expect(store.read(), isEmpty);
      store.file.deleteSync();
      final elsewhere = File('${home.path}/other.json')
        ..writeAsStringSync(
          jsonEncode({
            'accounts': [account('gitlab.com').toJson()],
          }),
        );
      Link(store.file.path).createSync(elsewhere.path);
      expect(store.read(), isEmpty);
    }, testOn: '!windows');
  });
}
