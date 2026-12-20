import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// `test/fixtures/nlm/`: `notebook_list.json` and `source_list.json` have the
/// shape `nlm` 0.8.4 prints with `--json`, with synthetic ids, dates, counts
/// and titles (nothing of the real account; the second source is hand-made
/// from the same schema, a YouTube source has `"url": null`). `query.json` is
/// written by hand from the documented `notebook query --json` shape.
String _fixture(String name) =>
    File('test/fixtures/nlm/$name').readAsStringSync();

const _nb = '11111111-1111-4111-8111-111111111111';

/// A fake `nlm`: records every call and answers with [reply].
class _FakeNlm {
  final List<List<String>> calls = [];
  final List<Duration> timeouts = [];
  final FutureOr<ProcessResult> Function(List<String> args) reply;

  _FakeNlm(this.reply);

  factory _FakeNlm.ok(String stdout) =>
      _FakeNlm((_) => ProcessResult(1, 0, stdout, ''));

  Future<ProcessResult> run(List<String> args, Duration timeout) async {
    calls.add(args);
    timeouts.add(timeout);
    return reply(args);
  }

  NotebookLmClient get client => NotebookLmClient(run: run);
}

Future<NlmException> _failure(Future<void> Function() action) async {
  try {
    await action();
  } on NlmException catch (e) {
    return e;
  }
  fail('expected an NlmException');
}

/// The pid a child wrote to [file] (`echo $$ > file`).
Future<int> _pidIn(File file) async {
  for (var i = 0; i < 200; i++) {
    final text = file.existsSync() ? file.readAsStringSync().trim() : '';
    if (text.isNotEmpty) return int.parse(text);
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  fail('the child never wrote its pid');
}

bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;

/// A shell that records its pid in `$0` and then becomes `sleep 30`.
const _sleeper = ['-c', r'echo $$ > "$0"; exec sleep 30'];

void main() {
  group('listNotebooks', () {
    test('parses what `nlm notebook list --json` prints', () async {
      final nlm = _FakeNlm.ok(_fixture('notebook_list.json'));

      final notebooks = await nlm.client.listNotebooks();

      expect(nlm.calls, [
        ['notebook', 'list', '--json'],
      ]);
      expect(notebooks.map((n) => n.id), [
        _nb,
        '22222222-2222-4222-8222-222222222222',
      ]);
      expect(notebooks.first.title, 'Biblioteca di prova');
      expect(notebooks.first.sourceCount, 7);
      expect(notebooks.last.sourceCount, 2);
    });

    test('skips entries without an id and tolerates a line before the '
        'JSON', () async {
      final nlm = _FakeNlm.ok(
        'Update available: 0.8.5\n'
        '[{"title": "no id"}, {"id": "abc", "title": "T", "source_count": 3}]',
      );

      final notebooks = await nlm.client.listNotebooks();

      expect(notebooks.map((n) => n.id), ['abc']);
      expect(notebooks.single.sourceCount, 3);
    });

    test('output that is not JSON is a failure, not a crash', () async {
      final nlm = _FakeNlm.ok('hello');

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.failed);
    });
  });

  group('query', () {
    test('asks with --json and a 120 s cap, and parses the answer with its '
        'references', () async {
      final nlm = _FakeNlm.ok(_fixture('query.json'));

      final answer = await nlm.client.query(_nb, 'Come si gestisce lo stato?');

      expect(nlm.calls.single, [
        'notebook',
        'query',
        _nb,
        'Come si gestisce lo stato?',
        '--json',
        '--timeout',
        '120',
      ]);
      // The process may run a little longer than nlm's own cap, never less.
      expect(nlm.timeouts.single, greaterThan(const Duration(seconds: 120)));
      expect(answer.answer, startsWith('Usa Riverpod per lo stato'));
      expect(answer.references, hasLength(2));
      expect(
        answer.references.first.sourceId,
        '33333333-3333-4333-8333-333333333333',
      );
      expect(answer.references.first.number, 1);
      expect(answer.references.first.citedText, contains('ConsumerWidget'));
    });

    test(
      'a question that starts with a dash is not read as an option',
      () async {
        final nlm = _FakeNlm.ok(_fixture('query.json'));

        await nlm.client.query(_nb, '--help me with state');

        final question = nlm.calls.single[3];
        expect(question.startsWith('-'), isFalse);
        expect(question.trim(), '--help me with state');
      },
    );

    test('an answer with no text is a failure', () async {
      final nlm = _FakeNlm.ok('{"answer": "", "references": []}');

      final e = await _failure(() => nlm.client.query(_nb, 'q'));

      expect(e.failure, NlmFailure.failed);
    });

    test('references that are not well formed are skipped', () async {
      final nlm = _FakeNlm.ok(
        '{"answer": "A", "references": ['
        '{"source_id": "s1", "citation_number": 1, "cited_text": "t"},'
        '{"citation_number": 2}, "junk"]}',
      );

      final answer = await nlm.client.query(_nb, 'q');

      expect(answer.references.map((r) => r.sourceId), ['s1']);
    });
  });

  group('research', () {
    test('deep: 8 minutes, and imports what it finds', () async {
      final nlm = _FakeNlm.ok('done');

      await nlm.client.research(_nb, 'riverpod testing', deep: true);

      expect(nlm.calls.single, [
        'research',
        'start',
        'riverpod testing',
        '--notebook-id',
        _nb,
        '--mode',
        'deep',
        '--auto-import',
      ]);
      expect(nlm.timeouts.single, const Duration(minutes: 8));
    });

    test('fast: 3 minutes', () async {
      final nlm = _FakeNlm.ok('done');

      await nlm.client.research(_nb, 'riverpod testing', deep: false);

      expect(nlm.calls.single[6], 'fast');
      expect(nlm.timeouts.single, const Duration(minutes: 3));
    });

    test('a failing research throws', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(1, 1, '', 'Error: research failed'),
      );

      final e = await _failure(() => nlm.client.research(_nb, 'q', deep: true));

      expect(e.failure, NlmFailure.failed);
    });
  });

  group('addUrls', () {
    test('one --url per address', () async {
      final nlm = _FakeNlm.ok('');

      await nlm.client.addUrls(_nb, [
        'https://a.example/x',
        'https://b.example/y',
      ]);

      expect(nlm.calls.single, [
        'source',
        'add',
        _nb,
        '--url',
        'https://a.example/x',
        '--url',
        'https://b.example/y',
      ]);
    });

    test('an address of this machine or of the local network never goes to '
        'Google, even if asked', () async {
      final nlm = _FakeNlm.ok('');

      await nlm.client.addUrls(_nb, [
        'http://localhost:8080/x',
        'https://a.example/x',
        'http://192.168.1.2/',
      ]);

      expect(nlm.calls.single, [
        'source',
        'add',
        _nb,
        '--url',
        'https://a.example/x',
      ]);
    });

    test('only such addresses: nothing is run', () async {
      final nlm = _FakeNlm.ok('');

      await nlm.client.addUrls(_nb, ['http://127.0.0.1:8080/']);

      expect(nlm.calls, isEmpty);
    });

    test('nothing to add runs nothing', () async {
      final nlm = _FakeNlm.ok('');

      await nlm.client.addUrls(_nb, const []);

      expect(nlm.calls, isEmpty);
    });
  });

  group('isPublicWebUrl: what may be handed to Google', () {
    test('public pages pass', () {
      for (final url in [
        'https://example.com/guide',
        'http://docs.flutter.dev/x?y=1#z',
        'https://sub.domain.co.uk:8443/p',
        'https://8.8.8.8/',
        'https://[2606:4700:4700::1111]/',
        'https://172.32.0.1/', // just outside 172.16.0.0/12
        'https://192.169.0.1/',
        'https://11.0.0.1/',
      ]) {
        expect(isPublicWebUrl(url), isTrue, reason: url);
      }
    });

    test('this machine does not', () {
      for (final url in [
        'http://localhost:8080/x',
        'http://LOCALHOST/',
        'http://localhost./',
        'http://app.localhost:3000/',
        'http://127.0.0.1:8888/',
        'http://127.1.2.3/',
        'http://0.0.0.0/',
        'http://[::1]:8080/',
        'http://[::]/',
      ]) {
        expect(isPublicWebUrl(url), isFalse, reason: url);
      }
    });

    test('the local network does not', () {
      for (final url in [
        'http://10.0.0.5/',
        'http://10.255.255.255/',
        'http://172.16.0.1/',
        'http://172.31.255.255/',
        'http://192.168.1.20:8080/',
        'http://169.254.169.254/latest',
        'http://100.64.0.7/', // carrier-grade NAT, also the tailnet
        'http://[fc00::1]/',
        'http://[fd12:3456::1]/',
        'http://[fe80::1]/',
        'http://[febf::1]/',
        'http://[::ffff:192.168.0.1]/',
        'http://printer.local/',
        'http://nas.lan/',
        'http://router.home.arpa/',
        'http://svc.internal/',
        'http://site.test/',
        'http://my.app.test:3000/',
        'http://nas/', // a name with no dot is not on the web
        'http://2130706433/', // 127.0.0.1 written as one number
        'http://127.1/',
      ]) {
        expect(isPublicWebUrl(url), isFalse, reason: url);
      }
    });

    test('credentials in the address, other schemes and junk do not', () {
      for (final url in [
        'https://user:pass@example.com/',
        'ftp://example.com/',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'example.com',
        '',
        '   ',
        'https:///nohost',
      ]) {
        expect(isPublicWebUrl(url), isFalse, reason: url);
      }
    });
  });

  group('sources', () {
    test('parses id, title and url (null for a YouTube source)', () async {
      final nlm = _FakeNlm.ok(_fixture('source_list.json'));

      final sources = await nlm.client.sources(_nb);

      expect(nlm.calls.single, ['source', 'list', _nb, '--json']);
      expect(sources, hasLength(2));
      expect(sources.first.id, '33333333-3333-4333-8333-333333333333');
      expect(sources.first.title, 'Video di prova');
      expect(sources.first.url, isNull);
      expect(sources.last.url, 'https://example.com/guida');
    });
  });

  group('createNotebook', () {
    test('creates with --json and returns the new notebook', () async {
      final nlm = _FakeNlm.ok(
        '{"id": "new-id", "title": "BrainiacPlus · app"}',
      );

      final nb = await nlm.client.createNotebook('BrainiacPlus · app');

      expect(nlm.calls.single, [
        'notebook',
        'create',
        'BrainiacPlus · app',
        '--json',
      ]);
      expect(nb.id, 'new-id');
      expect(nb.title, 'BrainiacPlus · app');
      expect(nb.sourceCount, 0);
    });

    test('finds the id when the CLI prints text instead of JSON', () async {
      final nlm = _FakeNlm.ok(
        'Created notebook\n'
        '  ID: 0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0\n',
      );

      final nb = await nlm.client.createNotebook('T');

      expect(nb.id, '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0');
      expect(nb.title, 'T');
    });

    test('a reply with no notebook in it is a failure', () async {
      final nlm = _FakeNlm.ok('{"status": "ok"}');

      final e = await _failure(() => nlm.client.createNotebook('T'));

      expect(e.failure, NlmFailure.failed);
    });
  });

  group('errors', () {
    test('an expired login: exit 1 and a message about nlm login', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(
          1,
          1,
          '',
          'Error: Authentication expired, run nlm login',
        ),
      );

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.authExpired);
      expect(e.message, contains('nlm login'));
    });

    test('an expired login is also read on stdout, as nlm prints it', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(
          1,
          1,
          "Error: Profile 'default' not found. Run 'nlm login' first.\n",
          '',
        ),
      );

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.authExpired);
    });

    test('the binary is not there', () async {
      final nlm = _FakeNlm(
        (_) => throw const ProcessException('nlm', ['notebook'], 'not found'),
      );

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.missing);
      expect(e.message, contains('nlm'));
    });

    test('a call that outlives its timeout', () async {
      final nlm = _FakeNlm((_) => throw TimeoutException('slow'));

      final e = await _failure(() => nlm.client.query(_nb, 'q'));

      expect(e.failure, NlmFailure.failed);
      expect(e.message, 'NotebookLM non ha risposto in tempo');
    });

    test('{"status": "error"} on exit 0 is a failure with its text', () async {
      final nlm = _FakeNlm.ok(
        '{"status": "error", "error": "Notebook not found"}',
      );

      final e = await _failure(() => nlm.client.query(_nb, 'q'));

      expect(e.failure, NlmFailure.failed);
      expect(e.message, contains('Notebook not found'));
    });

    test('{"status": "error"} about the login is an expired login', () async {
      final nlm = _FakeNlm.ok(
        '{"status": "error", "error": "Authentication expired"}',
      );

      final e = await _failure(() => nlm.client.sources(_nb));

      expect(e.failure, NlmFailure.authExpired);
    });

    test('any other non-zero exit is a failure with the last words', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(1, 2, '', 'Error: something broke\n'),
      );

      final e = await _failure(() => nlm.client.addUrls(_nb, ['https://a.b']));

      expect(e.failure, NlmFailure.failed);
      expect(e.message, contains('something broke'));
    });

    test('a UUID that happens to contain 401 is not a login problem', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(
          1,
          1,
          '',
          'Error: notebook 7a401c1e-0401-4401-8401-401401401401 not found',
        ),
      );

      final e = await _failure(() => nlm.client.query(_nb, 'q'));

      expect(e.failure, NlmFailure.failed);
      expect(e.message, contains('not found'));
    });

    test('a bare 401 from the server is', () async {
      final nlm = _FakeNlm(
        (_) => ProcessResult(1, 1, '', 'Error: HTTP 401 Unauthorized'),
      );

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.authExpired);
    });

    test('an unexpected exception from the runner is a failure', () async {
      final nlm = _FakeNlm((_) => throw StateError('boom'));

      final e = await _failure(nlm.client.listNotebooks);

      expect(e.failure, NlmFailure.failed);
    });
  });

  group('cancelling', () {
    test('a signal that is already cancelled runs nothing', () async {
      final nlm = _FakeNlm.ok(_fixture('query.json'));
      final signal = CancellationSignal()..cancel();

      await expectLater(
        nlm.client.query(_nb, 'q', signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      await expectLater(
        nlm.client.sources(_nb, signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      await expectLater(
        nlm.client.research(_nb, 'q', deep: false, signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      await expectLater(
        nlm.client.listNotebooks(signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      expect(nlm.calls, isEmpty);
    });

    test(
      'a cancel during a call ends it at once, whatever the runner',
      () async {
        // A runner that never answers (and cannot be told to stop).
        final hung = Completer<ProcessResult>();
        final nlm = _FakeNlm((_) => hung.future);
        final signal = CancellationSignal();

        final call = nlm.client.query(_nb, 'q', signal: signal);
        final failure = expectLater(call, throwsA(isA<AgentRunCancelled>()));
        await Future<void>.delayed(Duration.zero);
        signal.cancel();

        await failure.timeout(const Duration(seconds: 5));
      },
    );

    test('a call that finished before the cancel keeps its answer', () async {
      final nlm = _FakeNlm.ok(_fixture('query.json'));
      final signal = CancellationSignal();

      final answer = await nlm.client.query(_nb, 'q', signal: signal);
      signal.cancel();

      expect(answer.references, hasLength(2));
    });
  });

  group('notebook ids', () {
    test('the ones that are not an id never reach the command line', () async {
      for (final bad in [
        '--profile=x',
        '-n',
        '',
        ' nb',
        'nb 1',
        'nb;rm',
        'nb/../x',
        'a' * 129,
        '-abc',
      ]) {
        final nlm = _FakeNlm.ok('[]');
        final c = nlm.client;
        for (final call in <Future<Object?> Function()>[
          () => c.query(bad, 'q'),
          () => c.sources(bad),
          () => c.research(bad, 'q', deep: false),
          () => c.addUrls(bad, ['https://a.example/x']),
        ]) {
          final e = await _failure(() => call());
          expect(e.failure, NlmFailure.failed, reason: bad);
        }
        expect(nlm.calls, isEmpty, reason: 'id «$bad»');
      }
    });

    test('isValidNotebookId: letters, digits and dashes, 1 to 128, no dash '
        'first', () {
      for (final ok in [_nb, 'nb-1', 'A', 'a' * 128, '0abc-def']) {
        expect(isValidNotebookId(ok), isTrue, reason: ok);
      }
      for (final bad in ['', '-a', 'a b', 'a_b', 'a.b', 'a' * 129, 'è']) {
        expect(isValidNotebookId(bad), isFalse, reason: bad);
      }
    });

    test('a notebook listed with such an id is left out of the list', () async {
      final nlm = _FakeNlm.ok(
        '[{"id": "--profile=x", "title": "bad"}, {"id": "ok-1", "title": "ok"}]',
      );

      final notebooks = await nlm.client.listNotebooks();

      expect(notebooks.map((n) => n.id), ['ok-1']);
    });
  });

  group('the default runner under flutter test', () {
    test('never starts nlm: it would talk to a real Google account', () async {
      // FLUTTER_TEST is set by `flutter test` itself.
      expect(Platform.environment['FLUTTER_TEST'], 'true');

      final e = await _failure(NotebookLmClient().listNotebooks);

      expect(e.failure, NlmFailure.failed);
      expect(e.message, 'nlm disabilitato nei test');
    });

    test('an injected runner is not affected', () async {
      final nlm = _FakeNlm.ok('[]');

      expect(await nlm.client.listNotebooks(), isEmpty);
    });
  });

  test('notebookUrl is the notebook page', () {
    expect(
      NotebookLmClient.notebookUrl(_nb),
      'https://notebooklm.google.com/notebook/$_nb',
    );
  });

  group('runBounded (the default runner)', () {
    test('returns what the process printed', () async {
      final r = await runBounded('sh', [
        '-c',
        'echo out; echo err 1>&2; exit 3',
      ], const Duration(seconds: 10));

      expect(r.exitCode, 3);
      expect(r.stdout, contains('out'));
      expect(r.stderr, contains('err'));
    });

    test('a byte that is not UTF-8 does not lose the output', () async {
      final r = await runBounded('sh', [
        '-c',
        r"printf 'ok \377 fine'",
      ], const Duration(seconds: 10));

      expect(r.exitCode, 0);
      expect(r.stdout, allOf(startsWith('ok '), endsWith(' fine')));
    });

    test('kills a process that outlives its timeout: the pid is gone when '
        'the call ends', () async {
      final dir = Directory.systemTemp.createTempSync('runbounded');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pidFile = File('${dir.path}/pid');
      final watch = Stopwatch()..start();

      await expectLater(
        runBounded('sh', [
          ..._sleeper,
          pidFile.path,
        ], const Duration(milliseconds: 500)),
        throwsA(isA<TimeoutException>()),
      );

      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(_alive(await _pidIn(pidFile)), isFalse);
    });

    test('a cancel kills the process and ends the call as cancelled', () async {
      final dir = Directory.systemTemp.createTempSync('runbounded');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pidFile = File('${dir.path}/pid');
      final signal = CancellationSignal();

      final done = runBounded(
        'sh',
        [..._sleeper, pidFile.path],
        const Duration(seconds: 60),
        signal: signal,
      );
      final failure = expectLater(done, throwsA(isA<AgentRunCancelled>()));
      final pid = await _pidIn(pidFile);
      expect(_alive(pid), isTrue);
      signal.cancel();
      await failure.timeout(const Duration(seconds: 10));

      expect(_alive(pid), isFalse);
    });

    test('already cancelled: nothing is started', () async {
      final dir = Directory.systemTemp.createTempSync('runbounded');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pidFile = File('${dir.path}/pid');
      final signal = CancellationSignal()..cancel();

      await expectLater(
        runBounded(
          'sh',
          [..._sleeper, pidFile.path],
          const Duration(seconds: 60),
          signal: signal,
        ),
        throwsA(isA<AgentRunCancelled>()),
      );

      expect(pidFile.existsSync(), isFalse);
    });

    test('a binary that is not there is a ProcessException', () async {
      await expectLater(
        runBounded(
          'nlm-surely-not-installed',
          const [],
          const Duration(seconds: 5),
        ),
        throwsA(isA<ProcessException>()),
      );
    });
  });
}
