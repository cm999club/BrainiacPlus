import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_research.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_prompts.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

const _projectNb = 'nb-project';
const _libA = 'nb-lib-a';
const _libB = 'nb-lib-b';

/// A NotebookLM that answers from a table and records what it was asked.
class _FakeClient implements NotebookLmClient {
  /// Every call, in order: `add nb`, `settle nb`, `query nb question`,
  /// `list`.
  final List<String> calls = [];

  /// Per notebook, per question → what `query` does.
  final Map<String, NlmAnswer Function(String question)> answers = {};
  final Map<String, NlmException> queryErrors = {};
  NlmException? addError;
  NlmAdded added = const NlmAdded(added: 1);
  List<String>? pages;
  List<NlmNotebook> notebooks = const [];

  /// The signal each call was given, in order.
  final List<CancellationSignal?> signals = [];

  /// Runs inside every `query` (the clock moves, a cancel arrives, the call
  /// hangs until the signal says stop).
  FutureOr<void> Function(
    String notebookId,
    String question,
    CancellationSignal? signal,
  )?
  duringQuery;

  @override
  Future<NlmAdded> addUrls(
    String notebookId,
    List<String> urls, {
    CancellationSignal? signal,
  }) async {
    signals.add(signal);
    calls.add('add $notebookId');
    pages = urls;
    if (addError != null) throw addError!;
    return added;
  }

  @override
  Future<List<NlmSource>> settle(
    String notebookId, {
    Duration most = const Duration(minutes: 2),
    void Function(List<NlmSource> sources)? onRead,
    CancellationSignal? signal,
  }) async {
    signals.add(signal);
    calls.add('settle $notebookId');
    return const [];
  }

  @override
  Future<NlmAnswer> query(
    String notebookId,
    String question, {
    CancellationSignal? signal,
  }) async {
    signals.add(signal);
    calls.add('query $notebookId $question');
    await duringQuery?.call(notebookId, question, signal);
    final error = queryErrors[notebookId];
    if (error != null) throw error;
    final answer = answers[notebookId];
    if (answer == null) return NlmAnswer(answer: 'risposta di $notebookId');
    return answer(question);
  }

  @override
  Future<List<NlmNotebook>> listNotebooks({CancellationSignal? signal}) async {
    signals.add(signal);
    calls.add('list');
    return notebooks;
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late Directory project;
  late _FakeClient client;
  final statuses = <String>[];

  setUp(() {
    project = Directory.systemTemp.createTempSync('notebooklm-research');
    client = _FakeClient();
    statuses.clear();
  });
  tearDown(() => project.deleteSync(recursive: true));

  void link([String title = 'BrainiacPlus · app']) =>
      const ProjectResearchLinkService().save(
        project.path,
        ResearchLink(notebookId: _projectNb, notebookTitle: title),
      );

  NotebookLmResearch research({
    List<String> shared = const [],
    DateTime Function()? now,
  }) => NotebookLmResearch(client: client, sharedNotebookIds: shared, now: now);

  Future<List<SourceNote>> gather(
    NotebookLmResearch r, {
    List<String> questions = const ['Q1', 'Q2'],
    List<String> pages = const [],
    CancellationSignal? signal,
  }) => r.gather(
    projectPath: project.path,
    questions: questions,
    pages: pages,
    onStatus: statuses.add,
    signal: signal,
  );

  test(
    'a project that is not linked contributes nothing and asks nothing',
    () async {
      final notes = await gather(research(shared: [_libA]));

      expect(notes, isEmpty);
      expect(client.calls, isEmpty);
      expect(statuses, contains('Progetto non collegato a Gemini Notebook'));
    },
  );

  group('the order of the calls', () {
    test('the pages first, then each question on the project notebook and on '
        'every shared one', () async {
      link();

      await gather(
        research(shared: [_libA, _libB]),
        pages: ['https://a.dev/g'],
      );

      expect(client.calls.take(2), ['add $_projectNb', 'settle $_projectNb']);
      expect(client.pages, ['https://a.dev/g']);
      expect(client.calls.where((c) => c.startsWith('query ')), [
        'query $_projectNb Q1',
        'query $_projectNb Q2',
        'query $_libA Q1',
        'query $_libA Q2',
        'query $_libB Q1',
        'query $_libB Q2',
      ]);
    });

    test('no pages: the notebook is not touched', () async {
      link();
      await gather(research());
      expect(client.pages, isNull);
      expect(client.calls, hasLength(2));
    });

    test('pages it already had: nothing to wait for', () async {
      link();
      client.added = const NlmAdded(already: 1);
      await gather(research(), pages: ['https://a.dev/g']);
      expect(client.calls, isNot(contains('settle $_projectNb')));
    });

    test('a shared notebook that is also the project one, or listed twice, is '
        'asked once', () async {
      link();

      await gather(
        research(shared: [_projectNb, _libA, _libA]),
        questions: ['Q'],
      );

      expect(client.calls.where((c) => c.startsWith('query ')), [
        'query $_projectNb Q',
        'query $_libA Q',
      ]);
    });

    test(
      'pages that cannot be added only say so; the questions still go',
      () async {
        link();
        client.addError = const NlmException(
          NlmFailure.failed,
          'Gemini Notebook non ha risposto in tempo',
        );

        final notes = await gather(research(), pages: ['https://a.dev/g']);

        expect(notes, hasLength(2));
        expect(
          statuses.any((s) => s.contains('non ha risposto in tempo')),
          isTrue,
        );
      },
    );

    test('a shared id that is not an id is never asked', () async {
      link();

      await gather(research(shared: ['--profile=x', _libA]), questions: ['Q']);

      expect(client.calls.where((c) => c.startsWith('query ')), [
        'query $_projectNb Q',
        'query $_libA Q',
      ]);
    });
  });

  group('a note', () {
    test('is a notebooklm source: the first cited source gives the address and '
        'the title', () async {
      link();
      client.answers[_projectNb] = (_) => const NlmAnswer(
        answer: 'Usa Riverpod [1].',
        references: [
          NlmReference(
            sourceId: 's-page',
            title: 'Una guida',
            url: 'https://x.example/g',
          ),
          NlmReference(sourceId: 's-video', title: 'Un video'),
        ],
      );

      final notes = await gather(research(), questions: ['Q']);

      final n = notes.single;
      expect(n.provider, 'notebooklm');
      expect(n.url, 'https://x.example/g');
      expect(n.title, 'BrainiacPlus · app: Una guida');
      // The markers of NotebookLM would collide with the research's own [n].
      expect(n.note, 'Usa Riverpod.');
    });

    group('NotebookLM\'s own citation markers', () {
      Future<String> noteFor(String answer, int cited) async {
        link();
        client.answers[_projectNb] = (_) => NlmAnswer(
          answer: answer,
          references: [
            for (var n = 1; n <= cited; n++) NlmReference(sourceId: 's$n'),
          ],
        );
        final notes = await gather(research(), questions: ['Q']);
        return notes.single.note;
      }

      test('only a real marker goes: code in the answer is kept', () async {
        expect(
          await noteFor('use items[0] and args[1, 2] ok [3]', 3),
          'use items[0] and args[1, 2] ok',
        );
      });

      test(
        "a marker that is not one of this answer's citations stays",
        () async {
          expect(await noteFor('vedi [7] e [1]', 1), 'vedi [7] e');
        },
      );

      test('with no citations at all, nothing is touched', () async {
        expect(await noteFor('a [1] b', 0), 'a [1] b');
      });

      test(
        'glued to an identifier, a ] or a ) it is code, not a marker',
        () async {
          expect(
            await noteFor('arr[1][2] f(x)[1] snake_case[2] fine [1]', 2),
            'arr[1][2] f(x)[1] snake_case[2] fine',
          );
        },
      );

      test('after a full stop or a space it is a marker', () async {
        expect(
          await noteFor('Prima frase.[1] Seconda [2].', 2),
          'Prima frase. Seconda.',
        );
      });

      test('several markers in a row, and one that lists numbers', () async {
        expect(
          await noteFor('ok [1][2] poi [1, 2] e [1] [2].', 2),
          'ok poi e.',
        );
        expect(await noteFor('ok [1-3].', 3), 'ok.');
      });

      test('inside an inline code span or a fenced block it stays', () async {
        expect(await noteFor('usa `foo [1]` qui [1]', 1), 'usa `foo [1]` qui');
        expect(
          await noteFor('```dart\nx = a [1];\n```\nvedi [1]', 1),
          '```dart\nx = a [1];\n```\nvedi',
        );
        expect(await noteFor('prima [1]\n```\nm [1]', 1), 'prima\n```\nm [1]');
      });

      test('the indentation of code is not squeezed', () async {
        const code = '```py\nif x:\n        y = 1\n```';
        expect(await noteFor('$code [1]', 1), code);
      });
    });

    test(
      'a cited source with no address of its own: the notebook page',
      () async {
        link();
        client.answers[_projectNb] = (_) => const NlmAnswer(
          answer: 'A',
          references: [NlmReference(sourceId: 's-video', title: 'Un video')],
        );

        final n = (await gather(research(), questions: ['Q'])).single;

        expect(n.url, NotebookLmClient.notebookUrl(_projectNb));
        expect(n.title, 'BrainiacPlus · app: Un video');
      },
    );

    test('no known cited source: the notebook page and «risposta»', () async {
      link();

      final n = (await gather(research(), questions: ['Q'])).single;

      expect(n.url, NotebookLmClient.notebookUrl(_projectNb));
      expect(n.title, 'BrainiacPlus · app: risposta');
      expect(n.note, 'risposta di $_projectNb');
    });

    test('a long answer is cut to 1500 characters', () async {
      link();
      client.answers[_projectNb] = (_) => NlmAnswer(
        answer: 'parola ' * 600,
        references: const [NlmReference(sourceId: 's')],
      );

      final n = (await gather(research(), questions: ['Q'])).single;

      expect(n.note.length, lessThanOrEqualTo(1500));
    });

    test('a shared notebook is named after the account\'s list', () async {
      link();
      client.notebooks = const [
        NlmNotebook(id: _libA, title: 'Biblioteca Flutter'),
      ];

      final notes = await gather(
        research(shared: [_libA, _libB]),
        questions: ['Q'],
      );

      expect(notes[1].title, 'Biblioteca Flutter: risposta');
      // One the list does not know is still asked, under a plain name.
      expect(notes[2].title, startsWith('Biblioteca condivisa'));
    });
  });

  group('failures', () {
    test('a question that fails is skipped; the others are kept', () async {
      link();
      client.answers[_projectNb] = (q) {
        if (q == 'Q1') {
          throw const NlmException(NlmFailure.failed, 'una domanda storta');
        }
        return const NlmAnswer(answer: 'ok');
      };

      final notes = await gather(research());

      expect(notes.map((n) => n.note), ['ok']);
    });

    test('a notebook that fails is skipped; the others are asked', () async {
      link();
      client.queryErrors[_projectNb] = const NlmException(
        NlmFailure.failed,
        'notebook non trovato',
      );

      final notes = await gather(research(shared: [_libA]), questions: ['Q']);

      expect(notes.map((n) => n.note), ['risposta di $_libA']);
    });

    test('an expired login stops the gather and throws', () async {
      link();
      client.queryErrors[_projectNb] = const NlmException(
        NlmFailure.authExpired,
        'Accesso a Gemini Notebook scaduto: accedi di nuovo',
      );

      await expectLater(
        gather(research(shared: [_libA])),
        throwsA(
          isA<NlmException>().having(
            (e) => e.failure,
            'failure',
            NlmFailure.authExpired,
          ),
        ),
      );
      expect(client.calls.any((c) => c.contains(_libA)), isFalse);
    });

    for (final failure in [
      NlmFailure.authExpired,
      NlmFailure.notConnected,
      NlmFailure.apiOff,
      NlmFailure.account,
    ]) {
      test('${failure.name} met while adding the pages stops it right '
          'there', () async {
        link();
        client.addError = NlmException(failure, 'no');

        await expectLater(
          gather(research(), pages: ['https://a.dev/g']),
          throwsA(isA<NlmException>()),
        );
        expect(client.calls.any((c) => c.startsWith('query')), isFalse);
      });
    }

    test('when every question failed, the last failure is reported', () async {
      link();
      client.queryErrors[_projectNb] = const NlmException(
        NlmFailure.failed,
        'Gemini Notebook non ha risposto in tempo',
      );

      await expectLater(
        gather(research()),
        throwsA(
          isA<NlmException>().having(
            (e) => e.message,
            'message',
            'Gemini Notebook non ha risposto in tempo',
          ),
        ),
      );
    });
  });

  group('cancelling', () {
    test('a cancel before the gather asks NotebookLM nothing', () async {
      link();
      final signal = CancellationSignal()..cancel();

      await expectLater(
        gather(research(shared: [_libA]), signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );

      expect(client.calls, isEmpty);
    });

    test('every call gets the signal', () async {
      link();
      client.notebooks = const [NlmNotebook(id: _libA, title: 'Lib')];
      final signal = CancellationSignal();

      await gather(research(shared: [_libA]), signal: signal);

      expect(client.signals, isNotEmpty);
      expect(client.signals.every((s) => identical(s, signal)), isTrue);
    });

    test('a cancel between two calls: the next one is never made', () async {
      link();
      final signal = CancellationSignal();
      client.duringQuery = (nb, q, s) {
        if (q == 'Q1') signal.cancel(); // the call itself still answers
      };

      await expectLater(
        gather(research(shared: [_libA]), signal: signal),
        throwsA(isA<AgentRunCancelled>()),
      );

      expect(client.calls.where((c) => c.startsWith('query ')), [
        'query $_projectNb Q1',
      ]);
      expect(client.calls.any((c) => c.contains(_libA)), isFalse);
    });

    test('a cancel during a slow query ends the gather at once', () async {
      link();
      final signal = CancellationSignal();
      client.duringQuery = (nb, q, s) {
        // What the real client does: the call ends when the signal says stop.
        final hung = Completer<void>();
        s!.onCancel(() => hung.completeError(const AgentRunCancelled()));
        return hung.future;
      };

      final done = gather(research(), signal: signal);
      final failure = expectLater(done, throwsA(isA<AgentRunCancelled>()));
      await Future<void>.delayed(Duration.zero);
      expect(client.calls, contains('query $_projectNb Q1'));
      signal.cancel();

      await failure.timeout(const Duration(seconds: 5));
      expect(client.calls.where((c) => c.startsWith('query ')), hasLength(1));
    });
  });

  group('the overall deadline', () {
    late DateTime clock;
    setUp(() => clock = DateTime.utc(2026, 10, 13, 9));

    test('4 minutes for the questions; past that, no new one and what it has '
        'comes back', () async {
      link();
      client.duringQuery = (_, _, _) =>
          clock = clock.add(const Duration(minutes: 3));

      final notes = await gather(
        research(now: () => clock),
        questions: ['Q1', 'Q2', 'Q3', 'Q4'],
      );

      // Q1 at 0, Q2 at 3 (< 4), Q3 at 6 (> 4): stop.
      expect(notes, hasLength(2));
      expect(client.calls.where((c) => c.startsWith('query ')), hasLength(2));
      expect(statuses.any((s) => s.contains('tempo')), isTrue);
    });

    test('plenty of time: nothing is cut', () async {
      link();
      client.duringQuery = (_, _, _) =>
          clock = clock.add(const Duration(seconds: 30));

      final notes = await gather(research(now: () => clock));

      expect(notes, hasLength(2));
      expect(statuses.any((s) => s.contains('tempo')), isFalse);
    });
  });

  test('tells where it is: NotebookLM i/n', () async {
    link();

    await gather(research(shared: [_libA]), questions: ['Q1', 'Q2']);

    expect(
      statuses,
      containsAll(['Gemini Notebook 1/4', 'Gemini Notebook 4/4']),
    );
  });
}
