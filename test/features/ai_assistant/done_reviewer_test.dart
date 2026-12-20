import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/done_reviewer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parse', () {
    test('PASS stands', () {
      expect(DoneReviewer.parse('PASS'), isNull);
      expect(DoneReviewer.parse('**PASS**\nall good'), isNull);
    });

    test('FAIL gives its gaps, at most five', () {
      final gaps = DoneReviewer.parse(
        'Thinking about it…\nFAIL\n- a.py: no tests\n* b.py: typo\n'
        '- 3\n- 4\n- 5\n- 6',
      )!;
      expect(gaps.split('\n'), hasLength(5));
      expect(gaps, startsWith('- a.py: no tests\n- b.py: typo'));
    });

    test('a FAIL without gaps, or no verdict at all, lets the run close', () {
      expect(DoneReviewer.parse('FAIL'), isNull);
      expect(DoneReviewer.parse('I think it is fine'), isNull);
      expect(DoneReviewer.parse(''), isNull);
    });
  });

  test('the prompt shows the request, the summary and the files, clipped', () {
    final text = DoneReviewer.prompt(
      DoneReview(
        request: 'add slugify',
        summary: 'done',
        lastVerify: 'passed',
        files: {
          'a.py': 'x' * (DoneReviewer.fileChars + 10),
          'b.py': 'b',
          'c.py': 'c',
          'd.py': 'd',
          'e.py': 'e',
        },
      ),
    );
    expect(text, contains('USER REQUEST:\nadd slugify'));
    expect(text, contains('AGENT SUMMARY: done'));
    expect(text, contains('LAST VERIFY: passed'));
    expect(text, contains('…[cut]'));
    expect(text, contains('(1 more files not shown)'));
    expect(text, isNot(contains('--- e.py')));
  });

  test('a model that fails is no verdict: the work stands', () async {
    final reviewer = DoneReviewer(
      (conv, {signal}) async => throw StateError('down'),
    );
    expect(
      await reviewer.review(const DoneReview(request: 'x', files: {})),
      isNull,
    );
  });

  test('the reviewer reads a fresh conversation, not the run', () async {
    late List<AgentTurn> seen;
    final reviewer = DoneReviewer((conv, {signal}) async {
      seen = conv;
      return const AgentChatReply('FAIL\n- a.py: wrong');
    });
    final gaps = await reviewer.review(
      const DoneReview(request: 'x', files: {'a.py': '1'}),
    );
    expect(gaps, '- a.py: wrong');
    expect(seen, hasLength(2));
    expect(seen.first.role, 'system');
  });

  group('goals', () {
    test('a JSON array after thinking aloud, blanks and repeats out', () {
      expect(
        DoneReviewer.parseGoals(
          'ok, so…\n["add slugify", "", "Add slugify", " test it "]',
        ),
        ['add slugify', 'test it'],
      );
    });

    test('no JSON: the "- " lines; at most eight', () {
      expect(DoneReviewer.parseGoals('- a\n- b\nnot one'), ['a', 'b']);
      expect(
        DoneReviewer.parseGoals(
          '[${List.generate(12, (i) => '"g$i"').join(',')}]',
        ),
        hasLength(DoneReviewer.maxGoals),
      );
    });

    test('one goal, an error or nothing readable: no block', () async {
      Future<List<String>?> withReply(Object reply) =>
          DoneReviewer((conv, {signal}) async {
            if (reply is Exception) throw reply;
            return AgentChatReply(reply as String);
          }).goalsFor('fai x');
      expect(await withReply('["x"]'), isNull);
      expect(await withReply(Exception('down')), isNull);
      expect(await withReply('boh'), isNull);
      expect(await withReply('["x", "y"]'), ['x', 'y']);
    });

    test('only a request with room for several goals is split', () {
      expect(DoneReviewer.worthGoals('aggiungi slugify'), isFalse);
      expect(DoneReviewer.worthGoals('a\nb\nc'), isTrue);
      expect(DoneReviewer.worthGoals('x' * DoneReviewer.goalsMinChars), isTrue);
    });

    test('the block numbers them under the heading', () {
      expect(
        DoneReviewer.withGoals('fai x e y', ['x', 'y']),
        'fai x e y\n\n${DoneReviewer.goalsHeading}\n1. x\n2. y',
      );
    });

    test('the gaps tell which goals are open', () {
      expect(DoneReviewer.openGoals('- #3: a\n- #1: b\n- #3: c\n- d'), [1, 3]);
      expect(DoneReviewer.openGoals('- a.py: x'), isEmpty);
    });
  });
}
