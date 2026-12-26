import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/core/project_recipes/slug.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('slugifyProjectName', () {
    test('rende il nome valido come cartella e pacchetto', () {
      expect(slugifyProjectName('Il Mio Progetto!'), 'il_mio_progetto');
      expect(slugifyProjectName('  app-web 2.0  '), 'app_web_2_0');
      expect(slugifyProjectName('già_pronto'), 'gia_pronto');
    });

    test('un nome che inizia per cifra viene prefissato', () {
      // dart e cargo rifiutano nomi che iniziano per cifra.
      expect(slugifyProjectName('3d viewer'), 'p_3d_viewer');
    });

    test('un nome senza niente di usabile diventa vuoto', () {
      expect(slugifyProjectName('!!!'), '');
    });
  });

  group('effectiveProjectRoots', () {
    test('i default vengono prima, le aggiunte dopo', () {
      final roots = effectiveProjectRoots(
        home: '/home/u',
        extra: ['/data/lavoro'],
      );

      expect(roots, [
        '/home/u/BrainiacPlus/agent_workspace',
        '/home/u/sviluppo',
        '/data/lavoro',
      ]);
    });

    test('la tilde si espande e i duplicati spariscono', () {
      final roots = effectiveProjectRoots(
        home: '/home/u',
        extra: ['~/sviluppo/', '~/altro', '/home/u/altro'],
      );

      // «~/sviluppo/» è già un default; «~/altro» e «/home/u/altro» sono la
      // stessa cartella.
      expect(roots, [
        '/home/u/BrainiacPlus/agent_workspace',
        '/home/u/sviluppo',
        '/home/u/altro',
      ]);
    });

    test('righe vuote e spazi non diventano radici', () {
      final roots = effectiveProjectRoots(home: '/home/u', extra: ['  ', '']);

      expect(roots, hasLength(2));
    });
  });
}
