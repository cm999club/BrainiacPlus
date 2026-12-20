import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

const _repo = GhEnvLevel.repository();
const _prod = GhEnvLevel.environment('production');
final _at = DateTime.utc(2026, 11, 23, 21, 40);

void main() {
  late Directory home;
  late GithubEnvSyncStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('gh_sync');
    store = GithubEnvSyncStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('il percorso è in ~/.brainiac', () {
    expect(store.file.path, '${home.path}/.brainiac/github_env_sync.json');
  });

  test('round trip', () {
    expect(store.load(), isEmpty);
    final record = fingerprintOf('v1', kind: SentKind.secret, at: _at);
    expect(store.recordSent('o/r', _repo, 'api_key', record), isTrue);
    final sync = store.load()['o/r']!;
    final back = sync.sent['repo|API_KEY']!;
    expect(back.kind, SentKind.secret);
    expect(back.sentAt, _at);
    expect(back.matches('v1'), isTrue);
    expect(back.matches('v2'), isFalse);
    expect(sync.level, _repo);
  });

  test('the file holds no value, and is 0600', () {
    store.recordSent(
      'o/r',
      _prod,
      'API_KEY',
      fingerprintOf('sk-test-0001', kind: SentKind.secret, at: _at),
    );
    final text = store.file.readAsStringSync();
    expect(text, isNot(contains('sk-test-0001')));
    expect(text, contains('env:production|API_KEY'));
    expect(store.file.statSync().mode & 0x1ff, 0x180);
  });

  test('a new salt every time', () {
    final a = fingerprintOf('same', kind: SentKind.secret, at: _at);
    final b = fingerprintOf('same', kind: SentKind.secret, at: _at);
    expect(a.salt, isNot(b.salt));
    expect(a.sha256, isNot(b.sha256));
    expect(a.matches('same') && b.matches('same'), isTrue);
    expect(a.salt, hasLength(32));
    expect(a.sha256, hasLength(64));
  });

  test('a fixed random gives a fixed fingerprint', () {
    final a = fingerprintOf(
      'x',
      kind: SentKind.variable,
      at: _at,
      random: Random(1),
    );
    final b = fingerprintOf(
      'x',
      kind: SentKind.variable,
      at: _at,
      random: Random(1),
    );
    expect(a.sha256, b.sha256);
  });

  test('the file secret keeps its names', () {
    store.recordSent(
      'o/r',
      _repo,
      'ENV_FILE_B64',
      fingerprintOf(
        'A=1\n',
        kind: SentKind.file,
        at: _at,
        names: const ['A', 'B'],
      ),
    );
    final r = store.load()['o/r']!.sent['repo|ENV_FILE_B64']!;
    expect(r.kind, SentKind.file);
    expect(r.names, ['A', 'B']);
  });

  test('unreadable or newer schema reads as empty, newer is never written', () {
    store.file.parent.createSync(recursive: true);
    store.file.writeAsStringSync('{');
    expect(store.load(), isEmpty);
    store.file.writeAsStringSync(
      '{"schema": 2, "repos": {"o/r": {"lastLevel": "repo", "sent": {}}}}',
    );
    expect(store.load(), isEmpty);
    expect(
      store.recordSent(
        'o/r',
        _repo,
        'A',
        fingerprintOf('v', kind: SentKind.secret, at: _at),
      ),
      isFalse,
    );
    expect(store.file.readAsStringSync(), contains('"schema": 2'));
  });

  test('a broken record is skipped, the others stay', () {
    store.file.parent.createSync(recursive: true);
    store.file.writeAsStringSync('''
{"schema": 1, "repos": {"o/r": {"lastLevel": "env:production",
  "lastFileSecret": "ENV_FILE_B64",
  "sent": {"repo|A": {"kind": "secret", "salt": "00", "sha256": "11",
                      "sentAt": "2026-11-23T21:40:00.000Z"},
           "repo|B": {"kind": "nope"},
           "repo|C": 3}}}}
''');
    final sync = store.load()['o/r']!;
    expect(sync.sent.keys, ['repo|A']);
    expect(sync.level, _prod);
    expect(sync.fileSecret, 'ENV_FILE_B64');
  });

  test('rememberChoice keeps the sent records', () {
    store.recordSent(
      'o/r',
      _repo,
      'A',
      fingerprintOf('v', kind: SentKind.secret, at: _at),
    );
    expect(
      store.rememberChoice('o/r', level: _prod, fileSecret: 'ENV_FILE_B64'),
      isTrue,
    );
    final sync = store.load()['o/r']!;
    expect(sync.level, _prod);
    expect(sync.fileSecret, 'ENV_FILE_B64');
    expect(sync.sent['repo|A']!.matches('v'), isTrue);
    store.rememberChoice('o/r', level: _repo);
    expect(store.load()['o/r']!.fileSecret, 'ENV_FILE_B64');
  });
}
