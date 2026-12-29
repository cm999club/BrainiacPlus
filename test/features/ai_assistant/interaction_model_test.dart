import 'dart:convert';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

InteractionRequest _question({bool multi = false}) => InteractionRequest(
  id: 'ask-1',
  kind: InteractionKind.question,
  title: 'Che stile?',
  questions: [
    InteractionQuestion(
      header: 'Stile',
      question: 'Che stile?',
      options: const [
        InteractionOption(label: 'Minimal', description: 'Poco testo'),
        InteractionOption(label: 'Ricco'),
      ],
      multiSelect: multi,
    ),
  ],
);

void main() {
  group('InteractionAnswer.toModelText', () {
    test('one choice reads as "question" → "label"', () {
      const answer = InteractionAnswer(
        choices: {
          'Che stile?': ['Minimal'],
        },
      );
      expect(answer.toModelText(_question()), '"Che stile?" → "Minimal"');
    });

    test('multiSelect joins the labels with a comma', () {
      const answer = InteractionAnswer(
        choices: {
          'Che stile?': ['Minimal', 'Ricco'],
        },
      );
      expect(
        answer.toModelText(_question(multi: true)),
        '"Che stile?" → "Minimal, Ricco"',
      );
    });

    test('free text is appended', () {
      const answer = InteractionAnswer(
        choices: {
          'Che stile?': ['Minimal'],
        },
        texts: {'Che stile?': 'più scuro'},
      );
      expect(
        answer.toModelText(_question()),
        '"Che stile?" → "Minimal" (testo: più scuro)',
      );
    });

    test('free text alone, without a choice', () {
      const answer = InteractionAnswer(texts: {'Che stile?': 'boh'});
      expect(answer.toModelText(_question()), '"Che stile?" → (testo: boh)');
    });

    test('a skipped card tells the model to decide', () {
      const answer = InteractionAnswer(skipped: true);
      expect(answer.toModelText(_question()), kAskSkippedOutput);
      expect(
        kAskSkippedOutput,
        'La persona ha saltato la domanda: decidi tu e dichiara l\'ipotesi.',
      );
    });
  });

  group('JSON', () {
    test('request and answer survive a round trip', () {
      final request = InteractionRequest(
        id: 'ap-2',
        kind: InteractionKind.approval,
        title: 'chiamare gridcraft',
        detail: '{"a":1}',
        offerAlways: true,
        actionKind: 'mcp:gridcraft',
        sessionId: 's1',
      );
      final back = InteractionRequest.fromJson(request.toJson())!;
      expect(back.id, 'ap-2');
      expect(back.kind, InteractionKind.approval);
      expect(back.title, 'chiamare gridcraft');
      expect(back.detail, '{"a":1}');
      expect(back.offerAlways, isTrue);
      expect(back.actionKind, 'mcp:gridcraft');
      expect(back.sessionId, 's1');
      expect(back.questions, isEmpty);

      final q = InteractionRequest.fromJson(_question(multi: true).toJson())!;
      expect(q.questions.single.header, 'Stile');
      expect(q.questions.single.multiSelect, isTrue);
      expect(q.questions.single.allowText, isTrue);
      expect(q.questions.single.options.first.description, 'Poco testo');
      expect(q.questions.single.options.last.description, isNull);

      const answer = InteractionAnswer(
        choices: {
          'Che stile?': ['Ricco'],
        },
        texts: {'Che stile?': 'x'},
        approval: ApprovalScope.project,
      );
      final a = InteractionAnswer.fromJson(answer.toJson())!;
      expect(a.choices, {
        'Che stile?': ['Ricco'],
      });
      expect(a.texts, {'Che stile?': 'x'});
      expect(a.approval, ApprovalScope.project);
      expect(a.skipped, isFalse);
    });

    test('groups and tile fields survive a round trip', () {
      const q = InteractionQuestion(
        header: 'Browser',
        question: 'Dove?',
        options: [
          InteractionOption(
            label: 'Il tuo Chrome: Mario',
            group: 'everyday',
            title: 'Mario',
            subtitle: 'mario@gmail.com',
            mark: InteractionMark.chrome,
            person: true,
            image: '/foto.png',
            tint: 0xFF112233,
          ),
          InteractionOption(label: 'Semplice'),
        ],
        groups: [
          InteractionOptionGroup(
            id: 'everyday',
            label: 'Il tuo Chrome',
            note: 'Nota',
            tone: InteractionTone.amber,
            mark: InteractionMark.chrome,
          ),
        ],
      );
      final back = InteractionQuestion.fromJson(
        jsonDecode(jsonEncode(q.toJson())),
      )!;
      final o = back.options.first;
      expect(
        (o.group, o.title, o.subtitle, o.mark, o.person, o.image, o.tint),
        (
          'everyday',
          'Mario',
          'mario@gmail.com',
          InteractionMark.chrome,
          true,
          '/foto.png',
          0xFF112233,
        ),
      );
      expect(back.options.last.toJson(), {'label': 'Semplice'});
      final g = back.groups.single;
      expect(
        (g.id, g.label, g.note, g.tone, g.mark),
        (
          'everyday',
          'Il tuo Chrome',
          'Nota',
          InteractionTone.amber,
          InteractionMark.chrome,
        ),
      );
      // Una domanda senza gruppi non li scrive: il JSON di prima.
      expect(
        const InteractionQuestion(
          header: 'h',
          question: 'q',
          options: [],
        ).toJson().containsKey('groups'),
        isFalse,
      );
    });

    test('unknown kind or garbage gives null, never a throw', () {
      expect(InteractionRequest.fromJson({'kind': 'x'}), isNull);
      expect(InteractionRequest.fromJson('nope'), isNull);
      expect(InteractionAnswer.fromJson(42), isNull);
    });

    test('the post of an Instagram card is not saved, its words are', () {
      final request = InteractionRequest(
        id: 'ig',
        kind: InteractionKind.approval,
        title: 'pubblicare questo reel su @casa.di.prova',
        detail: 'reel.mp4 · 0:32',
        look: InteractionLook(
          subject: InteractionSubject.instagram,
          label: 'Instagram · @casa.di.prova',
          instagram: (post: kFakeInstagramPost, before: null),
        ),
      );
      final json = jsonEncode(request.toJson());
      expect(json, isNot(contains('/video/')));
      final back = InteractionRequest.fromJson(jsonDecode(json))!;
      expect(back.detail, 'reel.mp4 · 0:32');
      expect(back.look!.subject, InteractionSubject.instagram);
      expect(back.look!.label, 'Instagram · @casa.di.prova');
      expect(back.look!.instagram, isNull);
    });

    test('a record keeps a missing answer as null', () {
      final record = InteractionRecord(request: _question());
      final back = InteractionRecord.fromJson(record.toJson())!;
      expect(back.answer, isNull);
      expect(back.request.title, 'Che stile?');
    });
  });
}
