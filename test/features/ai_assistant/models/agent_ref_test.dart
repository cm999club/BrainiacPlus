import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const path = '/home/me/sviluppo/rete7';
  const tester = AgentRef(
    kind: AgentRefKind.project,
    projectPath: path,
    agentId: 'tester',
  );
  const generalist = AgentRef(kind: AgentRefKind.generalist, projectPath: path);

  group('AgentRef', () {
    test('uguaglianza per valore', () {
      expect(
        tester,
        const AgentRef(
          kind: AgentRefKind.project,
          projectPath: path,
          agentId: 'tester',
        ),
      );
      expect(tester.hashCode, isNot(0));
      expect(tester == generalist, isFalse);
      expect(
        tester ==
            const AgentRef(
              kind: AgentRefKind.project,
              projectPath: '/altro',
              agentId: 'tester',
            ),
        isFalse,
      );
      final copy = AgentRef.fromJson(tester.toJson());
      expect({tester, generalist, copy}, hasLength(2));
    });

    test('il JSON fa andata e ritorno', () {
      for (final ref in [tester, generalist]) {
        final back = AgentRef.fromJson(jsonDecode(jsonEncode(ref.toJson())));
        expect(back, ref);
      }
      expect(generalist.toJson().containsKey('agentId'), isFalse);
      expect(tester.toJson(), {
        'kind': 'project',
        'projectPath': path,
        'agentId': 'tester',
      });
    });

    test('un JSON malformato è una FormatException in italiano', () {
      final bad = <Object?>[
        null,
        'project',
        <String, Object?>{},
        {'kind': 'boh', 'projectPath': path},
        {'kind': 'project'},
        {'kind': 'project', 'projectPath': 3},
        {'kind': 'project', 'projectPath': path, 'agentId': 7},
        {'kind': 7, 'projectPath': path},
      ];
      for (final json in bad) {
        expect(
          () => AgentRef.fromJson(json),
          throwsA(isA<FormatException>()),
          reason: '$json',
        );
      }
    });

    test('«registry» è riservato e rifiutato', () {
      expect(
        () => AgentRef.fromJson({
          'kind': 'registry',
          'projectPath': path,
          'agentId': 'dashboard',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('riservat'),
          ),
        ),
      );
    });

    test('recordId parla come i registri delle run', () {
      expect(tester.recordId, 'project:tester');
      expect(tester.recordId, '${ProjectAgent.recordPrefix}tester');
      expect(generalist.recordId, ProjectAgent.generalistRecordId);
    });

    test('fromRecordId traduce project:<id> e project', () {
      expect(
        AgentRef.fromRecordId('project:tester', projectPath: path),
        tester,
      );
      expect(AgentRef.fromRecordId('project', projectPath: path), generalist);
      for (final id in [
        '',
        'project:',
        'dashboard',
        'projects',
        'project:Tester',
        'project:a/b',
        'project:..',
      ]) {
        expect(
          AgentRef.fromRecordId(id, projectPath: path),
          isNull,
          reason: id,
        );
      }
      expect(
        AgentRef.fromRecordId('project:tester', projectPath: 'relativo'),
        isNull,
      );
    });

    test('isValid: percorso assoluto, niente .., al massimo 512', () {
      expect(tester.isValid, isTrue);
      expect(generalist.isValid, isTrue);
      AgentRef withPath(String p) =>
          AgentRef(kind: AgentRefKind.generalist, projectPath: p);
      expect(withPath('').isValid, isFalse);
      expect(withPath('relativo/progetto').isValid, isFalse);
      expect(withPath('/home/me/../root').isValid, isFalse);
      expect(withPath('/home/me/..').isValid, isFalse);
      expect(withPath('/home/me/..nascosto').isValid, isTrue);
      expect(withPath('/home/\u0000x').isValid, isFalse);
      expect(withPath('/${'a' * 511}').isValid, isTrue);
      expect(withPath('/${'a' * 512}').isValid, isFalse);
    });

    test('isValid: id slug presente solo per kind project', () {
      AgentRef project(String? id) =>
          AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);
      expect(project('code-review_2.v1').isValid, isTrue);
      expect(project(null).isValid, isFalse);
      expect(project('').isValid, isFalse);
      expect(project('Maiuscolo').isValid, isFalse);
      expect(project('a/b').isValid, isFalse);
      expect(project('con spazio').isValid, isFalse);
      expect(project('.').isValid, isFalse);
      expect(project('..').isValid, isFalse);
      expect(
        const AgentRef(
          kind: AgentRefKind.generalist,
          projectPath: path,
          agentId: 'tester',
        ).isValid,
        isFalse,
      );
    });
  });
}
