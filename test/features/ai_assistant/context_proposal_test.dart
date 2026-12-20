import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:flutter_test/flutter_test.dart';

ContextProposal proposal(
  String id, {
  ContextField field = ContextField.rules,
  String? skill,
  DateTime? createdAt,
  ProposalOrigin origin = ProposalOrigin.research,
  String? focus,
}) => ContextProposal(
  id: id,
  field: field,
  skill: skill,
  origin: origin,
  focus: focus,
  createdAt: createdAt ?? DateTime.utc(2026, 10, 13, 9),
  baseContent: 'prima',
  content: 'dopo',
  rationale: 'perché sì [1]',
  sourceIds: const ['src-0123abcd', 'src-0123abcd-2'],
);

void main() {
  late Directory proj;
  const service = ProjectProposalsService();
  setUp(() => proj = Directory.systemTemp.createTempSync('proposals'));
  tearDown(() => proj.deleteSync(recursive: true));

  group('ContextField', () {
    test('wire and label', () {
      expect(
        [for (final f in ContextField.values) f.wire],
        ['rules', 'description', 'plan', 'skill', 'identity', 'memory'],
      );
      expect(
        [for (final f in ContextField.values) f.label],
        ['Regole', 'Descrizione', 'Piano', 'Skill', 'Identità', 'Memoria'],
      );
    });

    test('contextFieldFromWire knows every wire name and nothing else', () {
      for (final f in ContextField.values) {
        expect(contextFieldFromWire(f.wire), f);
      }
      expect(contextFieldFromWire('nope'), isNull);
      expect(contextFieldFromWire(null), isNull);
    });
  });

  group('ContextProposal json', () {
    test('round-trips every field, skill null', () {
      final p = proposal('prop-1', focus: 'sicurezza');
      final back = ContextProposal.fromJson(p.toJson());
      expect(back.toJson(), p.toJson());
      expect(back.id, 'prop-1');
      expect(back.field, ContextField.rules);
      expect(back.skill, isNull);
      expect(back.origin, ProposalOrigin.research);
      expect(back.focus, 'sicurezza');
      expect(back.createdAt, DateTime.utc(2026, 10, 13, 9));
      expect(back.baseContent, 'prima');
      expect(back.content, 'dopo');
      expect(back.rationale, 'perché sì [1]');
      expect(back.sourceIds, ['src-0123abcd', 'src-0123abcd-2']);
    });

    test('round-trips a skill proposal from the agent', () {
      final p = proposal(
        'prop-2',
        field: ContextField.skill,
        skill: 'deploy',
        origin: ProposalOrigin.agent,
        createdAt: DateTime.fromMicrosecondsSinceEpoch(1760000000123456),
      );
      final back = ContextProposal.fromJson(p.toJson());
      expect(back.field, ContextField.skill);
      expect(back.skill, 'deploy');
      expect(back.origin, ProposalOrigin.agent);
      expect(back.focus, isNull);
      expect(back.createdAt, p.createdAt);
    });

    test('json uses the documented keys', () {
      expect(proposal('prop-1').toJson().keys.toSet(), {
        'id',
        'field',
        'skill',
        'origin',
        'focus',
        'createdAt',
        'baseContent',
        'content',
        'rationale',
        'sourceIds',
      });
    });

    test('an entry that cannot be written back is refused', () {
      final good = proposal('prop-1').toJson();
      for (final broken in [
        {...good, 'id': null},
        {...good, 'id': '../evil'},
        {...good, 'id': 'a/b'},
        {...good, 'field': 'nope'},
        {...good, 'content': null},
        {...good, 'field': 'skill', 'skill': null},
        {...good, 'field': 'skill', 'skill': ' '},
        {...good, 'field': 'skill', 'skill': '###'},
      ]) {
        expect(() => ContextProposal.fromJson(broken), throwsA(anything));
      }
    });
  });

  test('newProposalId is prop- plus the microseconds since the epoch', () {
    final now = DateTime.fromMicrosecondsSinceEpoch(1760000000123456);
    expect(newProposalId(now), 'prop-1760000000123456');
  });

  group('ProjectProposalsService', () {
    test('lives in .brainiac/proposals', () {
      expect(service.dir(proj.path).path, '${proj.path}/.brainiac/proposals');
    });

    test('nothing there reads as empty', () {
      expect(service.list(proj.path), isEmpty);
      expect(service.forField(proj.path, ContextField.rules), isEmpty);
    });

    test('save writes <id>.json and list reads it back', () {
      expect(service.save(proj.path, proposal('prop-1')), isTrue);
      expect(
        File('${proj.path}/.brainiac/proposals/prop-1.json').existsSync(),
        isTrue,
      );
      expect(service.list(proj.path).single.id, 'prop-1');
    });

    test('list is newest first by createdAt', () {
      service.save(
        proj.path,
        proposal('prop-old', createdAt: DateTime.utc(2026, 10, 1)),
      );
      service.save(
        proj.path,
        proposal('prop-new', createdAt: DateTime.utc(2026, 10, 12)),
      );
      service.save(
        proj.path,
        proposal('prop-mid', createdAt: DateTime.utc(2026, 10, 5)),
      );
      expect(
        [for (final p in service.list(proj.path)) p.id],
        ['prop-new', 'prop-mid', 'prop-old'],
      );
    });

    test('a junk or damaged file is skipped, the rest still read', () {
      service.save(proj.path, proposal('prop-1'));
      final dir = service.dir(proj.path);
      File('${dir.path}/junk.json').writeAsStringSync('not json {');
      File('${dir.path}/list.json').writeAsStringSync('[1, 2]');
      File('${dir.path}/empty.json').writeAsStringSync('{}');
      File('${dir.path}/notes.txt').writeAsStringSync('ignored');
      expect([for (final p in service.list(proj.path)) p.id], ['prop-1']);
    });

    test('a file whose id is not its name is skipped: delete could never '
        'reach it', () {
      service.save(proj.path, proposal('prop-1'));
      File(
        '${service.dir(proj.path).path}/prop-8.json',
      ).writeAsStringSync('{"id":"prop-other","field":"rules","content":"x"}');
      expect([for (final p in service.list(proj.path)) p.id], ['prop-1']);
    });

    test('forField filters by field', () {
      service.save(proj.path, proposal('prop-r'));
      service.save(
        proj.path,
        proposal('prop-d', field: ContextField.description),
      );
      expect(
        [for (final p in service.forField(proj.path, ContextField.rules)) p.id],
        ['prop-r'],
      );
      expect([
        for (final p in service.forField(proj.path, ContextField.plan)) p.id,
      ], isEmpty);
    });

    test('forField(skill: a) keeps only that skill; without a name all '
        'skill proposals come', () {
      service.save(
        proj.path,
        proposal('prop-a', field: ContextField.skill, skill: 'a'),
      );
      service.save(
        proj.path,
        proposal('prop-b', field: ContextField.skill, skill: 'b'),
      );
      service.save(proj.path, proposal('prop-r'));
      expect(
        [
          for (final p in service.forField(
            proj.path,
            ContextField.skill,
            skill: 'a',
          ))
            p.id,
        ],
        ['prop-a'],
      );
      expect(service.forField(proj.path, ContextField.skill), hasLength(2));
    });

    test('forField matches a skill by its slug, like the skill file', () {
      service.save(
        proj.path,
        proposal('prop-a', field: ContextField.skill, skill: 'Deploy Fly'),
      );
      expect(
        service.forField(proj.path, ContextField.skill, skill: 'deploy-fly'),
        hasLength(1),
      );
    });

    test('delete removes the file; unknown ids are fine; ids that are not '
        'file names are refused', () {
      service.save(proj.path, proposal('prop-1'));
      expect(service.delete(proj.path, 'prop-1'), isTrue);
      expect(service.list(proj.path), isEmpty);
      expect(service.delete(proj.path, 'prop-1'), isTrue);
      expect(service.delete(proj.path, '../sources'), isFalse);
    });

    test('save refuses an id that is not a file name', () {
      expect(service.save(proj.path, proposal('../escape')), isFalse);
      expect(File('${proj.path}/.brainiac/escape.json').existsSync(), isFalse);
    });

    test('save refuses a proposal list() would skip, and writes nothing', () {
      // A skill whose name slugs to nothing, and a skill with no name.
      expect(
        service.save(
          proj.path,
          proposal('prop-1', field: ContextField.skill, skill: '###'),
        ),
        isFalse,
      );
      expect(
        service.save(proj.path, proposal('prop-2', field: ContextField.skill)),
        isFalse,
      );
      expect(service.dir(proj.path).existsSync(), isFalse);
      expect(service.list(proj.path), isEmpty);
    });

    test('whatever save accepts, list reads back', () {
      final p = proposal(
        'prop-1',
        field: ContextField.skill,
        skill: 'Deploy Fly',
        focus: 'ci',
      );
      expect(service.save(proj.path, p), isTrue);
      expect(service.list(proj.path).single.toJson(), p.toJson());
    });

    test('save says no when the project folder cannot be written', () {
      expect(
        service.save('${proj.path}/missing/deeper/\u0000', proposal('prop-1')),
        isFalse,
      );
    });
  });
}
