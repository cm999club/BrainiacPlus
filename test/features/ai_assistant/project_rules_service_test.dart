import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_rules_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory proj;
  final svc = ProjectRulesService();

  setUp(() => proj = Directory.systemTemp.createTempSync('rules'));
  tearDown(() => proj.deleteSync(recursive: true));

  File file(String rel) =>
      File('${proj.path}/$rel')..createSync(recursive: true);

  group('resolve — detection priority', () {
    test('none when the project has no rules file', () {
      final r = svc.resolve(proj.path);
      expect(r.source, RulesSource.none);
      expect(r.content, isEmpty);
    });

    test('adopts CLAUDE.md when present', () {
      file('CLAUDE.md').writeAsStringSync('use riverpod');
      final r = svc.resolve(proj.path);
      expect(r.source, RulesSource.claudeMd);
      expect(r.content, 'use riverpod');
    });

    test('falls back to .claude/CLAUDE.md', () {
      file('.claude/CLAUDE.md').writeAsStringSync('scoped rules');
      final r = svc.resolve(proj.path);
      expect(r.source, RulesSource.claudeMd);
      expect(r.content, 'scoped rules');
    });

    test('AGENTS.md and .cursorrules are detected', () {
      file('AGENTS.md').writeAsStringSync('agents md');
      expect(svc.resolve(proj.path).source, RulesSource.agentsMd);
      file('AGENTS.md').deleteSync();
      file('.cursorrules').writeAsStringSync('cursor');
      expect(svc.resolve(proj.path).source, RulesSource.cursorRules);
    });

    test('.brainiac/rules.md wins over an external CLAUDE.md', () {
      file('CLAUDE.md').writeAsStringSync('external');
      file('.brainiac/rules.md').writeAsStringSync('canonical');
      final r = svc.resolve(proj.path);
      expect(r.source, RulesSource.canonical);
      expect(r.content, 'canonical');
    });
  });

  group('save', () {
    test('always writes .brainiac/rules.md, never touches CLAUDE.md', () {
      file('CLAUDE.md').writeAsStringSync('external');
      svc.save(proj.path, 'my rules');
      expect(
        File('${proj.path}/.brainiac/rules.md').readAsStringSync(),
        'my rules',
      );
      expect(File('${proj.path}/CLAUDE.md').readAsStringSync(), 'external');
      // Now canonical wins on the next resolve.
      expect(svc.resolve(proj.path).source, RulesSource.canonical);
    });

    test('creates the .brainiac directory if missing', () {
      svc.save(proj.path, 'x');
      expect(Directory('${proj.path}/.brainiac').existsSync(), isTrue);
    });
  });

  group('projectRulesBlock', () {
    test('empty when there are no rules', () {
      expect(svc.projectRulesBlock(proj.path), isEmpty);
    });

    test('wraps the rules in a labeled block', () {
      file('.brainiac/rules.md').writeAsStringSync('always test');
      final block = svc.projectRulesBlock(proj.path);
      expect(block, contains('PROJECT RULES'));
      expect(block, contains('always test'));
    });

    test('caps overly long rules and notes the truncation', () {
      file('.brainiac/rules.md').writeAsStringSync('a' * 20000);
      final block = svc.projectRulesBlock(proj.path);
      expect(block.length, lessThan(20000));
      expect(block.toLowerCase(), contains('truncated'));
    });

    test('whitespace-only rules produce no block', () {
      file('.brainiac/rules.md').writeAsStringSync('   \n\t  ');
      expect(svc.projectRulesBlock(proj.path), isEmpty);
    });
  });

  test('save dichiara se ha scritto davvero', () {
    final project = Directory.systemTemp.createTempSync('rules_ok');
    addTearDown(() => project.deleteSync(recursive: true));
    final svc = ProjectRulesService();

    expect(svc.save(project.path, 'usa il tab'), isTrue);
    expect(svc.resolve(project.path).content, 'usa il tab');
  });

  test('save su un percorso impossibile risponde di no', () {
    final svc = ProjectRulesService();

    // Un file al posto della cartella del progetto: createSync fallisce.
    final blocker = File(
      '${Directory.systemTemp.createTempSync('rules_ko').path}/non-cartella',
    )..writeAsStringSync('x');
    addTearDown(() => blocker.parent.deleteSync(recursive: true));

    // Prima l'errore veniva ingoiato e il pannello mostrava «Saved».
    expect(svc.save(blocker.path, 'regole'), isFalse);
  });
}
