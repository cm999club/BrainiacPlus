import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_suggestions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('senza progetto: offerte sulla macchina, non su un repo assente', () {
    final s = chatSuggestions();
    expect(s, isNotEmpty);
    expect(s.map((e) => e.label).join(), contains('sistema'));
    expect(
      s.every((e) => !e.isSkill),
      isTrue,
      reason: 'senza progetto non esistono skill da offrire',
    );
  });

  test('con progetto: le skill dell\'utente vengono per prime', () {
    final s = chatSuggestions(
      projectName: 'arcobaleno',
      kind: ProjectKind.flutter,
      skills: ['deploy-fly', 'triage-issue', 'terza-mai-mostrata'],
    );
    expect(s.first.label, 'deploy-fly');
    expect(s.first.isSkill, isTrue);
    expect(s[1].label, 'triage-issue');
    // Cap a 2 skill: l'empty state non è un elenco di skill.
    expect(s.where((e) => e.isSkill).length, 2);
    expect(s.map((e) => e.label), isNot(contains('terza-mai-mostrata')));
  });

  test('i prompt nominano il progetto reale, mai un placeholder', () {
    final s = chatSuggestions(projectName: 'motore_c', kind: ProjectKind.cpp);
    expect(
      s.any((e) => e.prompt.contains('motore_c')),
      isTrue,
      reason: 'un prompt generico non sfrutta il contesto di progetto',
    );
    // La revisione nomina la toolchain rilevata.
    expect(s.map((e) => e.label).join(), contains('C/C++'));
  });

  test('cosa chiedere per primo prende il posto delle domande sul codice', () {
    const asks = ['Scrivi tre idee', 'Scrivi la scaletta', 'Scrivi il testo'];
    final s = chatSuggestions(
      projectName: 'estate',
      kind: ProjectKind.generic,
      firstRequests: asks,
      hasTests: true,
    );
    expect(s.map((e) => e.label), asks);
    // Il chip manda la richiesta com'è scritta.
    expect(s.map((e) => e.prompt), asks);
    final withSkills = chatSuggestions(
      projectName: 'estate',
      skills: ['tono-di-voce', 'altra'],
      firstRequests: asks,
    );
    expect(withSkills.map((e) => e.label), ['tono-di-voce', ...asks]);
  });

  test('"Esegui i test" appare solo dove i test esistono', () {
    final withTests = chatSuggestions(
      projectName: 'x',
      kind: ProjectKind.go,
      hasTests: true,
    );
    expect(withTests.map((e) => e.label), contains('Esegui i test'));

    final without = chatSuggestions(
      projectName: 'x',
      kind: ProjectKind.asm,
      hasTests: false,
    );
    expect(without.map((e) => e.label), isNot(contains('Esegui i test')));
  });

  test('mai più di max chip', () {
    final s = chatSuggestions(
      projectName: 'x',
      kind: ProjectKind.flutter,
      skills: ['a', 'b'],
      hasTests: true,
      max: 3,
    );
    expect(s, hasLength(3));
  });
}
