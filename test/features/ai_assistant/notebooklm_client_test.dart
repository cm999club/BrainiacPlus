import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../../support/fake_notebook.dart';
import '../../support/notebook_check.dart';

const _nb = 'nb-1';

Future<NlmException> _failure(Future<Object?> Function() call) async {
  try {
    await call();
  } on NlmException catch (e) {
    return e;
  }
  fail('no NlmException');
}

void main() {
  late FakeNotebook google;
  late NotebookLmClient client;
  final waits = <Duration>[];

  setUp(() {
    google = FakeNotebook()..notebooks[_nb] = 'Il mio';
    waits.clear();
    client = NotebookLmClient(
      open: google.client,
      token: () async => FakeNotebook.token,
      pause: (d) async => waits.add(d),
    );
  });

  group('listNotebooks', () {
    test('every page of the list, id and title', () async {
      google
        ..notebooks.addAll({'nb-2': 'Due', 'nb-3': 'Tre'})
        ..pageSize = 2;

      final found = await client.listNotebooks();

      expect(found.map((n) => n.id), ['nb-1', 'nb-2', 'nb-3']);
      expect(found.first.title, 'Il mio');
      expect(google.calls, hasLength(2));
    });

    test('an account with none: Google leaves the list out', () async {
      google.notebooks.clear();
      expect(await client.listNotebooks(), isEmpty);
    });

    test('an entry whose id is not an id is left out', () async {
      google.notebooks['a?b'] = 'Storto';
      expect((await client.listNotebooks()).map((n) => n.id), [_nb]);
    });
  });

  test('createNotebook makes it with its title', () async {
    final made = await client.createNotebook('BrainiacPlus · app');
    expect(made.title, 'BrainiacPlus · app');
    expect(google.notebooks[made.id], 'BrainiacPlus · app');
  });

  group('query', () {
    // «Però» has a letter of two bytes: Google counts bytes, Dart does not.
    const answer = 'Però sì. Usa Riverpod.';
    int bytes(String s) => utf8.encode(s).length;

    setUp(() {
      google.answer = {
        'answer': answer,
        'groundingMetadata': {
          'groundingChunks': [
            {
              'sourceReference': {
                'source': 'notebooks/$_nb/sources/s1',
                'displayName': 'Una guida',
                'originalUrl': 'https://a.dev/g',
              },
            },
            {
              'sourceReference': {
                'source': 'notebooks/$_nb/sources/s2',
                'displayName': 'appunti.pdf',
              },
            },
            {
              'sourceReference': {
                'source': 'notebooks/$_nb/sources/s1',
                'displayName': 'Una guida',
              },
            },
          ],
          'groundingSupports': [
            {
              'segment': {'startIndex': 0, 'endIndex': bytes('Però sì.')},
              'groundingChunkIndices': [1],
            },
            {
              'segment': {'startIndex': 0, 'endIndex': bytes(answer)},
              'groundingChunkIndices': [0, 1, 2],
            },
          ],
        },
      };
    });

    test('asks the notebook, and each source is one reference', () async {
      final a = await client.query(_nb, '  Che uso?  ');

      expect(google.calls, ['ask notebooks/$_nb Che uso?']);
      expect(a.answer, answer);
      expect(a.references.map((r) => r.title), ['Una guida', 'appunti.pdf']);
      expect(a.references.map((r) => r.url), ['https://a.dev/g', null]);
    });

    test('the marks fall on characters, not on bytes', () async {
      final a = await client.query(_nb, 'Che uso?');
      expect(a.withMarks, 'Però sì. [2] Usa Riverpod. [1][2]');
    });

    test('an answer that comes as a stream of events', () async {
      google.events = true;
      expect((await client.query(_nb, 'Q')).answer, answer);
    });

    test('a support outside the answer, or in the middle of a letter, marks '
        'nothing', () async {
      final grounding = google.answer['groundingMetadata']! as Map;
      grounding['groundingSupports'] = [
        for (final end in [bytes('Per') + 1, 9999, 0, 'x'])
          {
            'segment': {'endIndex': end},
            'groundingChunkIndices': [0],
          },
      ];
      expect((await client.query(_nb, 'Q')).withMarks, answer);
    });

    test('the sources do not answer: it says so', () async {
      google.answer = {'noAnswerReason': 'NOT_IN_SOURCES'};
      final e = await _failure(() => client.query(_nb, 'Q'));
      expect(e.failure, NlmFailure.noAnswer);
      expect(e.message, contains('non rispondono'));
    });

    test('an error inside a good MCP answer is an error', () async {
      google.refuse(200, {
        'jsonrpc': '2.0',
        'id': 1,
        'result': {
          'isError': true,
          'content': [
            {'type': 'text', 'text': 'Requested entity NOT_FOUND'},
          ],
        },
      });
      final e = await _failure(() => client.query(_nb, 'Q'));
      expect(e.failure, NlmFailure.notFound);
    });
  });

  group('addUrls', () {
    test('one request for each page, not twice what is there', () async {
      await client.addUrls(_nb, ['https://a.dev/g']);
      final sent = await client.addUrls(_nb, [
        'https://a.dev/g',
        'https://b.dev/p',
        ' https://b.dev/p ',
      ]);

      expect(sent.added, 1);
      expect(sent.already, 1);
      expect(sent.refused, isEmpty);
      expect(google.sources[_nb]!.map((s) => s['originalUrl']), [
        'https://a.dev/g',
        'https://b.dev/p',
      ]);
    });

    test('an address of this machine or of the network never goes; with only '
        'such ones nothing is asked', () async {
      final sent = await client.addUrls(_nb, [
        'http://localhost:8080/',
        'http://192.168.1.4/x',
      ]);
      expect(sent.added, 0);
      expect(google.calls, isEmpty);
    });

    test('a page Google refuses does not stop the others', () async {
      google
        ..refuse(200, {})
        ..refuse(
          400,
          FakeNotebook.error(400, 'INVALID_ARGUMENT', 'Cannot read the page.'),
        );
      final sent = await client.addUrls(_nb, [
        'https://a.dev/g',
        'https://b.dev/p',
      ]);
      expect(sent.added, 1);
      expect(sent.refused.single.url, 'https://a.dev/g');
      expect(sent.refused.single.reason, 'Cannot read the page.');
    });

    test('too many: it waits as Google says, then goes on', () async {
      google
        ..refuse(200, {})
        ..refuse(
          429,
          FakeNotebook.error(429, 'RESOURCE_EXHAUSTED', 'Quota'),
          headers: {'retry-after': '7'},
        );
      final sent = await client.addUrls(_nb, ['https://a.dev/g']);
      expect(sent.added, 1);
      expect(waits, [const Duration(seconds: 7)]);
    });

    test(
      'still too many after the waits: the rest is not even tried',
      () async {
        google.refuse(200, {});
        for (var i = 0; i < 5; i++) {
          google.refuse(
            429,
            FakeNotebook.error(429, 'RESOURCE_EXHAUSTED', 'Quota'),
          );
        }
        final sent = await client.addUrls(_nb, [
          'https://a.dev/g',
          'https://b.dev/p',
        ]);
        expect(sent.refused, hasLength(2));
        expect(waits.map((w) => w.inSeconds), [5, 10, 20, 40]);
        expect(google.calls, hasLength(6));
      },
    );
  });

  group('addFile', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('nlm-file'));
    tearDown(() => dir.deleteSync(recursive: true));

    File file(String name, List<int> bytes) =>
        File(p.join(dir.path, name))..writeAsBytesSync(bytes);

    test('goes whole, with its name and its type', () async {
      final f = file('Relazione è.pdf', [0x25, 0x50, 0x44, 0x46, 1, 2, 3]);
      await client.addFile(_nb, f.path);

      expect(google.calls, ['POST /upload/v1/notebooks/$_nb/sources:upload']);
      expect(google.sources[_nb]!.single['displayName'], 'Relazione è.pdf');
      expect(google.bodies.single, contains('content-type: application/pdf'));
      expect(google.bodies.single, contains('%PDF\x01\x02\x03\r\n--'));
    });

    test('a text goes without the keys it holds', () async {
      final key = 'ghp_${'a1B2' * 9}';
      final f = file('note.md', utf8.encode('Però: $key fine'));
      await client.addFile(_nb, f.path);
      expect(google.bodies.single, isNot(contains(key)));
      expect(google.bodies.single, contains('Però: '));
    });

    test('a refused file is sent again whole after the wait', () async {
      google.refuse(429, FakeNotebook.error(429, 'RESOURCE_EXHAUSTED', 'Q'));
      await client.addFile(_nb, file('a.png', [1, 2, 3]).path);
      expect(google.bodies, hasLength(2));
      expect(google.bodies.last, contains('\x01\x02\x03'));
    });

    test('a type it does not read, an empty one, one that is not there: '
        'nothing leaves', () async {
      for (final path in [
        file('prog.exe', [1]).path,
        file('vuoto.pdf', []).path,
        p.join(dir.path, 'manca.pdf'),
      ]) {
        final e = await _failure(() => client.addFile(_nb, path));
        expect(e.message, contains(p.basename(path)));
      }
      expect(google.calls, isEmpty);
    });
  });

  group('sources', () {
    test('title, address and how far it is', () async {
      google.sources[_nb] = [
        {'name': 'notebooks/$_nb/sources/a', 'displayName': 'A'},
        {
          'name': 'notebooks/$_nb/sources/b',
          'displayName': 'B',
          'originalUrl': 'https://b.dev',
          'state': 'PROCESSING',
        },
        {'name': 'notebooks/$_nb/sources/c', 'state': 'FAILED'},
        {'name': 'notebooks/$_nb/sources/d', 'state': 'DELETING'},
      ];
      final found = await client.sources(_nb);
      expect(found.map((s) => s.id), ['a', 'b', 'c']);
      expect(found.map((s) => s.state), [
        NlmSourceState.ready,
        NlmSourceState.reading,
        NlmSourceState.failed,
      ]);
      expect(found[1].url, 'https://b.dev');
    });

    test('settle reads until all are read, telling each time', () async {
      google.readings = 3;
      google.sources[_nb] = [
        {'name': 'notebooks/$_nb/sources/a', 'state': 'PROCESSING'},
      ];
      final seen = <NlmSourceState>[];
      final last = await client.settle(
        _nb,
        onRead: (now) => seen.add(now.single.state),
      );
      expect(last.single.state, NlmSourceState.ready);
      expect(seen, hasLength(3));
    });

    test('settle gives up after its time', () async {
      google.sources[_nb] = [
        {'name': 'notebooks/$_nb/sources/a', 'state': 'PROCESSING'},
      ];
      await client.settle(_nb, most: const Duration(seconds: 10));
      expect(google.calls, hasLength(4));
    });
  });

  group('errors', () {
    final cases = <String, (int, Object, NlmFailure)>{
      'an access that expired': (
        401,
        FakeNotebook.error(401, 'UNAUTHENTICATED', 'Invalid credentials'),
        NlmFailure.authExpired,
      ),
      'the API is off': (
        403,
        {
          'error': {
            'code': 403,
            'status': 'PERMISSION_DENIED',
            'message': 'Notebook API has not been used in project 1 before',
            'details': [
              {'reason': 'SERVICE_DISABLED'},
            ],
          },
        },
        NlmFailure.apiOff,
      ),
      'a Workspace account': (
        403,
        {
          'error': {
            'message': 'No',
            'details': [
              {'reason': 'WORKSPACE_ACCOUNT_NOT_SUPPORTED'},
            ],
          },
        },
        NlmFailure.account,
      ),
      'an account that never opened it': (
        404,
        FakeNotebook.error(404, 'NOT_FOUND', 'Account not found for user.'),
        NlmFailure.account,
      ),
      'a notebook that is gone': (
        404,
        FakeNotebook.error(404, 'NOT_FOUND', 'Requested entity not found.'),
        NlmFailure.notFound,
      ),
      'a page of HTML': (502, '<html>Bad gateway</html>', NlmFailure.failed),
    };
    for (final MapEntry(key: name, value: (status, body, failure))
        in cases.entries) {
      test(name, () async {
        google.refuse(status, body);
        final e = await _failure(() => client.sources(_nb));
        expect(e.failure, failure);
        expect(e.message, isNot(contains('<html>')));
      });
    }

    test('nobody signed in: nothing leaves', () async {
      final out = NotebookLmClient(
        open: google.client,
        token: () async => null,
      );
      final e = await _failure(out.listNotebooks);
      expect(e.failure, NlmFailure.notConnected);
      expect(google.calls, isEmpty);
    });

    test('no network: a sentence, not an exception of the socket', () async {
      final out = NotebookLmClient(
        open: () => MockClient((_) => throw const SocketException('no route')),
        token: () async => 't',
      );
      final e = await _failure(out.listNotebooks);
      expect(e.message, contains('controlla la connessione'));
    });

    test('200 with something that is not JSON', () async {
      google.refuse(200, 'boh');
      final e = await _failure(client.listNotebooks);
      expect(e.message, contains('non leggibile'));
    });
  });

  group('cancelling', () {
    test('already cancelled: nothing leaves', () async {
      final signal = CancellationSignal()..cancel();
      await expectLater(
        client.query(_nb, 'Q', signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      expect(google.calls, isEmpty);
    });

    test('a cancel ends the call in hand, and closes its connection', () async {
      final hung = Completer<http.Response>();
      final signal = CancellationSignal();
      final slow = NotebookLmClient(
        open: () => MockClient((_) => hung.future),
        token: () async => 't',
      );
      final done = expectLater(
        slow.query(_nb, 'Q', signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
      await Future<void>.delayed(Duration.zero);
      signal.cancel();
      await done.timeout(const Duration(seconds: 5));
    });

    test('a cancel ends a wait too', () async {
      final signal = CancellationSignal();
      google.refuse(429, FakeNotebook.error(429, 'RESOURCE_EXHAUSTED', 'Q'));
      final waiting = NotebookLmClient(
        open: google.client,
        token: () async => FakeNotebook.token,
        pause: (_) {
          scheduleMicrotask(signal.cancel);
          return Completer<void>().future;
        },
      );
      await expectLater(
        waiting.sources(_nb, signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );
    });
  });

  test('an id that is not an id never reaches an address', () async {
    for (final id in ['', '../x', 'a/b', '-x', 'a?b', 'a' * 129]) {
      expect(isValidNotebookId(id), isFalse, reason: id);
      await _failure(() => client.query(id, 'Q'));
      await _failure(() => client.sources(id));
      await _failure(() => client.addUrls(id, ['https://a.dev']));
      await _failure(() => client.addFile(id, '/x.pdf'));
    }
    expect(isValidNotebookId('0f1e2d3c-4b5a'), isTrue);
    expect(google.calls, isEmpty);
  });

  test('under flutter test the real account is out of reach', () async {
    final e = await _failure(NotebookLmClient().listNotebooks);
    expect(e.message, contains('disabilitato nei test'));
  });

  test('notebookUrl is the notebook page', () {
    expect(
      NotebookLmClient.notebookUrl(_nb),
      'https://notebook.google.com/notebook/$_nb',
    );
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

  test('on the sockets and the disk of this system', () async {
    final folder = Directory.systemTemp.createTempSync('nlm_here');
    addTearDown(() => folder.deleteSync(recursive: true));
    await checkNotebook(folder);
  });
}
