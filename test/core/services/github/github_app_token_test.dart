import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_process.dart';
import 'package:brainiac_plus/core/services/github/github_app_token.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('gh_app_token'));
  tearDown(() => home.deleteSync(recursive: true));

  final token = GithubAppToken(
    token: 'ghu_${'a' * 36}',
    login: 'cm999club',
    createdAt: DateTime.utc(2026, 11, 24, 20),
  );

  String mode(String path) =>
      (Process.runSync('stat', ['-c', '%a', path]).stdout as String).trim();

  test('write and read back, folder 0700 and file 0600', () {
    final store = GithubAppTokenStore(home.path);
    expect(store.read(), isNull);
    expect(store.write(token), isTrue);
    final back = store.read()!;
    expect(back.token, token.token);
    expect(back.login, 'cm999club');
    expect(back.createdAt, token.createdAt);
    expect(back.expiresAt, isNull);
    expect(store.file.path, '${home.path}/.brainiac/github/app_token.json');
    expect(mode(store.file.path), '600');
    expect(mode(store.file.parent.path), '700');
    expect(store.file.parent.listSync().map((e) => e.path.split('/').last), [
      'app_token.json',
    ]);
  });

  test('a FIFO in place of the file reads as no token, without blocking', () {
    final store = GithubAppTokenStore(home.path);
    store.file.parent.createSync(recursive: true);
    expect(Process.runSync('mkfifo', [store.file.path]).exitCode, 0);
    expect(store.read(), isNull);
  });

  test('a link in place of the folder is not written through', () {
    final target = Directory('${home.path}/elsewhere')..createSync();
    Directory('${home.path}/.brainiac').createSync();
    Link('${home.path}/.brainiac/github').createSync(target.path);
    final store = GithubAppTokenStore(home.path);
    expect(store.write(token), isFalse);
    expect(target.listSync(), isEmpty);
  });

  test('delete forgets the token', () {
    final store = GithubAppTokenStore(home.path)..write(token);
    expect(store.delete(), isTrue);
    expect(store.read(), isNull);
    expect(store.delete(), isTrue);
  });

  test('a damaged file or a symlink reads as no token', () {
    final store = GithubAppTokenStore(home.path)..write(token);
    store.file.writeAsStringSync('{not json');
    expect(store.read(), isNull);
    store.file.writeAsStringSync('{"token":"","login":"x","createdAt":"z"}');
    expect(store.read(), isNull);

    final elsewhere = File('${home.path}/other.json')
      ..writeAsStringSync(
        '{"token":"ghu_x","login":"x","createdAt":"2026-11-24T00:00:00Z"}',
      );
    store.file.deleteSync();
    Link(store.file.path).createSync(elsewhere.path);
    expect(store.read(), isNull);
  });

  test('expiry is read one minute early', () {
    final t = GithubAppToken(
      token: 'ghu_x',
      login: 'x',
      createdAt: DateTime.utc(2026),
      expiresAt: DateTime.utc(2026, 1, 1, 8),
    );
    expect(t.expiredAt(DateTime.utc(2026, 1, 1, 7, 58)), isFalse);
    expect(t.expiredAt(DateTime.utc(2026, 1, 1, 7, 59)), isTrue);
    expect(token.expiredAt(DateTime.utc(2100)), isFalse);
  });

  group('withGithubAppToken', () {
    test('adds GH_TOKEN only with a live token', () {
      const base = {'A': '1'};
      expect(withGithubAppToken(base, home: home.path), base);
      expect(withGithubAppToken(base, home: null), base);
      GithubAppTokenStore(home.path).write(token);
      expect(withGithubAppToken(base, home: home.path), {
        'A': '1',
        'GH_TOKEN': token.token,
      });
    });

    test('an expired token adds nothing', () {
      GithubAppTokenStore(home.path).write(
        GithubAppToken(
          token: 'ghu_x',
          login: 'x',
          createdAt: DateTime.utc(2026),
          expiresAt: DateTime.utc(2026, 1, 1, 8),
        ),
      );
      expect(
        withGithubAppToken(
          const {},
          home: home.path,
          now: () => DateTime.utc(2026, 1, 2),
        ),
        isEmpty,
      );
    });

    test('runGhProcess hands the token to gh', () async {
      GithubAppTokenStore(home.path).write(token);
      final gh = File('${home.path}/fake_gh')
        ..writeAsStringSync('#!/bin/sh\necho "\$GH_TOKEN"\n');
      Process.runSync('chmod', ['+x', gh.path]);
      final r = await runGhProcess(
        const [],
        executable: gh.path,
        githubAppHome: home.path,
      );
      expect(r.stdout, '${token.token}\n');
    });

    test('under flutter test no home token is read by default', () async {
      final gh = File('${home.path}/fake_gh')
        ..writeAsStringSync('#!/bin/sh\necho "[\$GH_TOKEN]"\n');
      Process.runSync('chmod', ['+x', gh.path]);
      final r = await runGhProcess(
        const [],
        executable: gh.path,
        environment: const {'GH_TOKEN': ''},
      );
      expect(r.stdout, '[]\n');
    });
  });
}
