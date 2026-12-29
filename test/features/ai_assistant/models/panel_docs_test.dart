import 'package:brainiac_plus/features/ai_assistant/models/description_doc.dart';
import 'package:brainiac_plus/features/ai_assistant/models/memory_doc.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_frontmatter.dart';
import 'package:flutter_test/flutter_test.dart';

const _headings = {
  DescriptionPart.audience: {'Per chi è', 'Who it is for'},
  DescriptionPart.does: {'Cosa fa', 'What it does'},
};

void main() {
  group('DescriptionDoc', () {
    const file =
        'Un gestionale.\n\n## Per chi è\nLa reception.\n\n'
        '## Note mie\nTesto a mano.\n\n```\n# non un titolo\n```';

    test('reads its parts and gives the same file back', () {
      final doc = DescriptionDoc.parse(file, _headings);
      expect(doc.bodyOf(DescriptionPart.what), 'Un gestionale.');
      expect(doc.bodyOf(DescriptionPart.audience), 'La reception.');
      expect(doc.others.single.title, 'Note mie');
      expect(doc.others.single.body, contains('# non un titolo'));
      expect(doc.filled, 2);
      expect(doc.text, file);
    });

    test('a heading in another language is the same part', () {
      final doc = DescriptionDoc.parse('## who it is for\nX', _headings);
      expect(doc.bodyOf(DescriptionPart.audience), 'X');
    });

    test('a new part goes in its place; an emptied one goes away', () {
      final doc = DescriptionDoc.parse(
        'Cosa\n\n## Cosa fa\nFa.',
        _headings,
      ).withPart(DescriptionPart.audience, 'Tutti', heading: 'Per chi è');
      expect(doc.text, 'Cosa\n\n## Per chi è\nTutti\n\n## Cosa fa\nFa.');
      expect(
        doc.withPart(DescriptionPart.audience, ' ', heading: 'Per chi è').text,
        'Cosa\n\n## Cosa fa\nFa.',
      );
    });

    test('a README gives its first real paragraph', () {
      expect(
        readmeSummary(
          '# Nome\n[![ci](x)](y)\n<p>logo</p>\n\n'
          'Un **gioco** da [tavolo](http://x)\ncon `dadi`.\n\nAltro.',
        ),
        'Un gioco da tavolo con dadi.',
      );
      expect(readmeSummary('# Solo titolo\n```\ncodice\n```'), isNull);
    });
  });

  group('MemoryDoc', () {
    const file =
        '# Memoria\n\n- [2026-11-03] SQLite.\n  Niente Postgres.\n'
        '- Senza data.\n\nUn paragrafo\nsu due righe.\n';

    test('facts, dates and the lines that go on', () {
      final notes = MemoryDoc.parse(file).notes;
      expect(notes.map((n) => n.text), [
        'SQLite.\nNiente Postgres.',
        'Senza data.',
        'Un paragrafo\nsu due righe.',
      ]);
      expect(notes.map((n) => n.date), ['2026-11-03', null, null]);
      expect(file.substring(notes[1].offset), startsWith('- Senza data.'));
    });

    test('a change touches only the lines of its fact', () {
      final doc = MemoryDoc.parse(file);
      expect(
        doc.withText(doc.notes.first, 'Ora Postgres.'),
        file.replaceFirst('SQLite.\n  Niente Postgres.', 'Ora Postgres.'),
      );
      expect(
        doc.without(doc.notes[1]),
        file.replaceFirst('- Senza data.\n', ''),
      );
      expect(doc.withText(doc.notes[1], '  '), doc.without(doc.notes[1]));
    });

    test('a new fact goes last, with its date', () {
      expect(
        MemoryDoc.parse('- a').adding('b', now: DateTime(2026, 12, 28)),
        '- a\n- [2026-12-28] b\n',
      );
    });

    test('the assistant reads from a whole line, the newest facts', () {
      expect(ProjectMemoryService.injectedFrom('- corta\n'), 0);
      final long = List.generate(4000, (i) => '- fatto numero $i').join('\n');
      final from = ProjectMemoryService.injectedFrom(long);
      expect(from, greaterThan(0));
      expect(long.substring(from), startsWith('- fatto'));
      expect(
        long.length - from,
        lessThanOrEqualTo(ProjectMemoryService.maxInjectedChars),
      );
    });
  });

  group('withSkillMeta', () {
    test('adds, changes and removes one line', () {
      final added = withSkillMeta('Corpo', 'when', 'la sera');
      expect(added, '---\nwhen: la sera\n---\nCorpo');
      expect(
        withSkillMeta(added, 'when', 'al\nmattino'),
        '---\nwhen: al mattino\n---\nCorpo',
      );
      expect(withSkillMeta(added, 'when', ''), 'Corpo');
      const two = '---\nwhen: x\napps: a\n---\nCorpo';
      expect(withSkillMeta(two, 'when', ''), '---\napps: a\n---\nCorpo');
    });
  });

  test('a pasted list becomes plan steps, bullets off', () {
    expect(planStepsIn('- uno\n\n* due\ntre').map((s) => s.text), [
      'uno',
      'due',
      'tre',
    ]);
  });

  test('a removed step goes back where it was; an empty goal is none', () {
    final plan = PlanChecklist(goal: null, steps: planStepsIn('a\nc'));
    final back = plan.inserted(1, planStepsIn('b').single);
    expect(back.steps.map((s) => s.text), ['a', 'b', 'c']);
    expect(plan.withGoal(' G ').goal, 'G');
    expect(plan.withGoal('  ').goal, isNull);
  });
}
