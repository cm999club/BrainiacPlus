import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('globalAssistantContext', () {
    test('porta sempre la data, nel formato che il modello sa leggere', () {
      final context = globalAssistantContext(
        now: DateTime(2026, 9, 13),
        memoryBlock: '',
      );
      expect(context, 'OGGI: 2026-09-13.');
    });

    test('giornata e memoria compaiono solo se esistono — niente blocchi '
        'vuoti nel prompt', () {
      final context = globalAssistantContext(
        now: DateTime(2026, 9, 13),
        memoryBlock: 'MEMORIA GLOBALE:\n- [2026-09-01] fatto',
        recapLine: 'In 24 ore: 3 run — 1 fallita.',
      );
      expect(context.split('\n\n'), hasLength(3));
      expect(context, contains('GIORNATA: In 24 ore'));
      expect(context, contains('fatto'));

      final soloData = globalAssistantContext(
        now: DateTime(2026, 9, 13),
        memoryBlock: '',
        recapLine: '   ',
      );
      expect(soloData.contains('GIORNATA'), isFalse);
    });
  });

  group('globalMemoryBlock', () {
    late Directory sandbox;
    setUp(() => sandbox = Directory.systemTemp.createTempSync('gmem_test'));
    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test('sandbox senza memoria: blocco vuoto, non un\'etichetta orfana', () {
      expect(
        const ProjectMemoryService().globalMemoryBlock(sandbox.path),
        isEmpty,
      );
    });

    test('rilegge DAVVERO i fatti che remember ha scritto — il buco '
        'chiuso da VOX-C', () {
      const service = ProjectMemoryService();
      service.append(
        sandbox.path,
        'l\'utente preferisce risposte brevi',
        now: DateTime(2026, 9, 1),
      );

      final block = service.globalMemoryBlock(sandbox.path);

      expect(block, contains('MEMORIA GLOBALE'));
      expect(block, contains('[2026-09-01] l\'utente preferisce'));
    });
  });
}
