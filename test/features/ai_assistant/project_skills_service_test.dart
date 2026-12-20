import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  const svc = ProjectSkillsService();

  setUp(() => project = Directory.systemTemp.createTempSync('proj_skills'));
  tearDown(() => project.deleteSync(recursive: true));

  group('slugify', () {
    test('lowercases, dashes spaces, strips the rest', () {
      expect(ProjectSkillsService.slugify('Fix CI Rossa!'), 'fix-ci-rossa');
      expect(ProjectSkillsService.slugify('Deploy  Fly.io'), 'deploy-fly.io');
      expect(ProjectSkillsService.slugify('  '), '');
      expect(ProjectSkillsService.slugify('###'), '');
    });
  });

  test('save creates the slugged file and reports saved', () {
    expect(
      svc.save(project.path, 'Deploy Fly', '1. flyctl deploy'),
      SkillSaveOutcome.saved,
    );
    final file = File('${project.path}/.brainiac/skills/deploy-fly.md');
    expect(file.existsSync(), isTrue);
    expect(file.readAsStringSync(), '1. flyctl deploy');
  });

  test('save with a name that slugs to empty is refused by name', () {
    expect(
      svc.save(project.path, '###', 'contenuto'),
      SkillSaveOutcome.nameRefused,
    );
    expect(Directory('${project.path}/.brainiac/skills').existsSync(), isFalse);
  });

  test('list returns skills sorted by name, ignoring non-md files', () {
    svc.save(project.path, 'zeta', 'z');
    svc.save(project.path, 'alfa', 'a');
    File('${project.path}/.brainiac/skills/nota.txt').writeAsStringSync('x');
    final skills = svc.list(project.path);
    expect(skills.map((s) => s.name).toList(), ['alfa', 'zeta']);
    expect(skills.first.content, 'a');
  });

  test('list on a project without skills returns empty', () {
    expect(svc.list(project.path), isEmpty);
    expect(svc.skillsIndexBlock(project.path), '');
  });

  test('readSkill and delete', () {
    svc.save(project.path, 'deploy', 'passi');
    expect(svc.readSkill(project.path, 'deploy'), 'passi');
    svc.delete(project.path, 'deploy');
    expect(svc.readSkill(project.path, 'deploy'), isNull);
    expect(svc.list(project.path), isEmpty);
  });

  test('index block lists name + first non-empty line, capped', () {
    svc.save(project.path, 'deploy', '\nRilascia su fly.io\ndettagli...');
    svc.save(project.path, 'triage', 'Analizza la issue');
    final block = svc.skillsIndexBlock(project.path);
    expect(block, contains('PROJECT SKILLS'));
    expect(block, contains('- deploy: Rilascia su fly.io'));
    expect(block, contains('- triage: Analizza la issue'));
    // Cap: many long skills never blow the index.
    for (var i = 0; i < 40; i++) {
      svc.save(project.path, 'skill-$i', 'descrizione ${'x' * 100}');
    }
    expect(svc.skillsIndexBlock(project.path).length, lessThan(1700));
  });

  test('index uses the frontmatter description and when', () {
    svc.save(
      project.path,
      'poster-bar',
      '---\ndescription: Locandina A3 per eventi\nwhen: serata o concerto\n'
          '---\nPassi...',
    );
    final block = svc.skillsIndexBlock(project.path);
    expect(
      block,
      startsWith(
        'PROJECT SKILLS (load one with the skill tool when it fits; the user '
        'can type /name):\n',
      ),
    );
    expect(
      block,
      contains(
        '- poster-bar: Locandina A3 per eventi — quando: serata o concerto',
      ),
    );
  });

  test('user_only skills are marked in the index', () {
    svc.save(
      project.path,
      'rilascio',
      '---\ndescription: Pubblica in produzione\nuser_only: true\n---\nPassi',
    );
    expect(
      svc.skillsIndexBlock(project.path),
      contains('- rilascio: Pubblica in produzione (solo su richiesta)'),
    );
  });

  test('ProjectSkill exposes meta and body without frontmatter', () {
    svc.save(project.path, 'a', '---\ndescription: d\n---\nCorpo');
    final skill = svc.list(project.path).single;
    expect(skill.meta.description, 'd');
    expect(skill.body, 'Corpo');
    expect(skill.content, startsWith('---'));
  });

  test('an unclosed fence falls back to the first line after it', () {
    svc.save(project.path, 'rotta', '---\nPrima riga utile\nresto');
    expect(
      svc.skillsIndexBlock(project.path),
      contains('- rotta: Prima riga utile'),
    );
  });

  test('frontmatter without description falls back to the body', () {
    svc.save(
      project.path,
      'rilascio',
      '---\nuser_only: true\napps: vectorcraft\n---\n\nPubblica in produzione',
    );
    svc.save(project.path, 'vuota', '---\ndescription:\n---\nPrima del corpo');
    final skills = {for (final s in svc.list(project.path)) s.name: s};
    expect(skills['rilascio']!.description, 'Pubblica in produzione');
    expect(skills['vuota']!.description, 'Prima del corpo');
  });
}
