import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  const svc = ProjectMemoryService();

  setUp(() => project = Directory.systemTemp.createTempSync('proj_memory'));
  tearDown(() => project.deleteSync(recursive: true));

  test('read on a project without memory returns empty', () {
    expect(svc.read(project.path), '');
    expect(svc.projectMemoryBlock(project.path), '');
  });

  test('save/read roundtrip in .brainiac/memory.md', () {
    svc.save(project.path, '# Note\n- endpoint su :8080');
    expect(svc.read(project.path), contains('endpoint su :8080'));
    expect(File('${project.path}/.brainiac/memory.md').existsSync(), isTrue);
  });

  test('append adds dated facts at the end, keeping existing content', () {
    svc.save(project.path, '# Note');
    svc.append(project.path, 'il DB è sqlite', now: DateTime(2026, 8, 25));
    svc.append(project.path, 'CI su fly.io', now: DateTime(2026, 8, 25));
    final content = svc.read(project.path);
    expect(content, startsWith('# Note'));
    expect(content, contains('- [2026-08-25] il DB è sqlite'));
    expect(content, contains('- [2026-08-25] CI su fly.io'));
  });

  test('append on a project without memory creates the file', () {
    svc.append(project.path, 'primo fatto', now: DateTime(2026, 8, 25));
    expect(svc.read(project.path), contains('- [2026-08-25] primo fatto'));
  });

  test('memory block carries the header and the content', () {
    svc.save(project.path, 'il backend è solo loopback');
    final block = svc.projectMemoryBlock(project.path);
    expect(block, contains('PROJECT MEMORY'));
    expect(block, contains('il backend è solo loopback'));
    // The model is told how to persist new facts itself.
    expect(block, contains('.brainiac/memory.md'));
  });

  test('memory block is capped', () {
    svc.save(project.path, 'x' * 5000);
    final block = svc.projectMemoryBlock(project.path);
    expect(block.length, lessThan(4300));
    expect(block, contains('…[memory truncated'));
  });

  test('a full memory keeps the newest facts, not the oldest', () {
    final facts = [
      for (var i = 0; i < 200; i++) '- [2026-01-01] fatto numero $i',
    ].join('\n');
    svc.save(project.path, facts);
    final block = svc.projectMemoryBlock(project.path);
    expect(block, contains('fatto numero 199'));
    expect(block, isNot(contains('fatto numero 0\n')));
    expect(block, contains(ProjectMemoryService.olderNotShown));
    // Whole lines only: the first fact shown starts a line.
    final shown = block.split('${ProjectMemoryService.olderNotShown}\n').last;
    expect(shown, startsWith('- [2026-01-01] fatto numero'));
  });

  test('save dichiara se ha scritto davvero', () {
    final project = Directory.systemTemp.createTempSync('mem_ok');
    addTearDown(() => project.deleteSync(recursive: true));
    final svc = ProjectMemoryService();

    expect(svc.save(project.path, 'il deploy passa da fly'), isTrue);
  });

  test('save su un percorso impossibile risponde di no', () {
    final svc = ProjectMemoryService();
    final blocker = File(
      '${Directory.systemTemp.createTempSync('mem_ko').path}/non-cartella',
    )..writeAsStringSync('x');
    addTearDown(() => blocker.parent.deleteSync(recursive: true));

    expect(svc.save(blocker.path, 'nota'), isFalse);
  });
}
