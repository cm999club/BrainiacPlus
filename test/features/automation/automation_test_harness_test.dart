import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/automation/widgets/project_field.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'automation_test_harness.dart';

// Il banco dei test delle automazioni: niente disco vero, e un test che
// sostituisce un provider del banco con il suo vince.

const _rete7 = WorkspaceProject(
  name: 'rete7',
  path: '/home/test/sviluppo/rete7',
  hasLib: true,
);

void main() {
  late AutomationTestBench bench;

  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  ProviderContainer container(List<Override> overrides) {
    final c = ProviderContainer(overrides: overrides);
    addTearDown(c.dispose);
    return c;
  }

  group('niente disco vero', () {
    test('i progetti della plancia: nessuno, o quelli che il test '
        'passa', () async {
      expect(
        await container(
          bench.overrides(),
        ).read(workspaceProjectsProvider.future),
        isEmpty,
      );
      expect(
        await container(
          bench.overrides(projects: const [_rete7]),
        ).read(workspaceProjectsProvider.future),
        [_rete7],
      );
    });

    test('ogni cartella c\'è, tranne quelle che il test dice sparite', () {
      final c = container(
        bench.overrides(missingFolders: const {'/home/test/vecchio'}),
      );

      expect(
        c.read(automationFolderExistsProvider('/qualunque/posto')),
        isTrue,
      );
      expect(
        c.read(automationFolderExistsProvider('/home/test/vecchio')),
        isFalse,
      );
      // La convenzione che i test usano già: sotto /non/esiste non c'è
      // niente.
      expect(
        c.read(automationFolderExistsProvider('$kMissingFolderRoot/vecchio')),
        isFalse,
      );
      expect(c.read(automationFolderExistsProvider('/non/esistente')), isTrue);
    });

    test('la memoria degli agenti è senza file, e ricorda quello che il '
        'test registra', () {
      final c = container(bench.overrides());

      final memory = c.read(knowledgeGraphProvider.notifier);
      expect(memory, isA<FakeAgentMemory>());
      expect(memory.persistPath, isNull);
      expect(c.read(knowledgeGraphProvider).nodes, isEmpty);

      bench.memory.remember('bgtask:1', const {'outcome': 'completed'});
      expect(c.read(knowledgeGraphProvider).nodeById('bgtask:1')?.props, {
        'outcome': 'completed',
      });
    });

    test('offDisk falso lascia i provider veri del disco', () {
      // Si contano le sostituzioni invece di leggere i provider veri: il
      // test non deve toccare il disco nemmeno per provarlo.
      expect(bench.overrides(), hasLength(6));
      expect(bench.overrides(offDisk: false), hasLength(3));
    });
  });

  group('la sostituzione del test vince su quella del banco', () {
    test('un provider sostituito due volte: vale l\'ultima', () async {
      final c = container([
        ...bench.overrides(),
        workspaceProjectsProvider.overrideWith((ref) async => [_rete7]),
      ]);

      expect(await c.read(workspaceProjectsProvider.future), [_rete7]);
    });

    test('una famiglia, intera o per una cartella sola', () {
      final whole = container([
        ...bench.overrides(),
        automationFolderExistsProvider.overrideWith((ref, path) => false),
      ]);
      expect(whole.read(automationFolderExistsProvider('/a')), isFalse);

      final one = container([
        ...bench.overrides(),
        automationFolderExistsProvider('/sparita').overrideWithValue(false),
      ]);
      expect(one.read(automationFolderExistsProvider('/sparita')), isFalse);
      expect(one.read(automationFolderExistsProvider('/a')), isTrue);
    });

    testWidgets('anche quando lo scope si ridisegna', (tester) async {
      // Un secondo pumpWidget con le stesse sostituzioni passa da
      // updateOverrides, che le riapplica in ordine.
      Future<List<WorkspaceProject>?> pump() async {
        List<WorkspaceProject>? seen;
        await tester.pumpWidget(
          bench.scope(
            extra: [
              workspaceProjectsProvider.overrideWith((ref) async => [_rete7]),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                seen = ref.watch(workspaceProjectsProvider).valueOrNull;
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pump();
        return seen;
      }

      expect(await pump(), [_rete7]);
      expect(await pump(), [_rete7]);
      expect(tester.takeException(), isNull);
    });
  });

  group('il nome dei bersagli su Linux', () {
    // Un pulsante a icona disegnato con un quadrato: il nome, se c'è, lo
    // dice chi lo costruisce.
    const glyph = SizedBox.square(dimension: 18);

    Future<Evaluation> judge(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Center(child: child)),
        ),
      );
      return linuxNamedTargetGuideline.evaluate(tester);
    }

    testWidgets('il nome solo nel suggerimento non arriva a Orca, anche se '
        'flutter_test lo accetta', (tester) async {
      final semantics = tester.ensureSemantics();
      final verdict = await judge(
        tester,
        IconButton(onPressed: () {}, tooltip: 'Aiuto', icon: glyph),
      );
      // La guida di flutter_test passa: per lei il suggerimento è un nome.
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(verdict.passed, isFalse);
      expect(verdict.reason, contains('non sente il suggerimento «Aiuto»'));
      semantics.dispose();
    });

    testWidgets('un\'eccezione che si sa, fuori dall\'area, per il suo '
        'suggerimento: le altre no', (tester) async {
      final semantics = tester.ensureSemantics();
      await judge(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(onPressed: () {}, tooltip: 'Apri il menu', icon: glyph),
            IconButton(onPressed: () {}, tooltip: 'Aiuto', icon: glyph),
          ],
        ),
      );
      final verdict = await const LinuxNamedTargetGuideline(
        knownOutside: {'Apri il menu': 'la barra di un\'altra area'},
      ).evaluate(tester);
      expect(verdict.passed, isFalse);
      expect(verdict.reason, contains('«Aiuto»'));
      expect(verdict.reason, isNot(contains('Apri il menu')));
      semantics.dispose();
    });

    testWidgets('un valore senza etichetta non è un nome: su Linux il valore '
        'arriva solo dai campi di testo', (tester) async {
      final semantics = tester.ensureSemantics();
      final verdict = await judge(
        tester,
        Semantics(
          button: true,
          value: 'rete7',
          onTap: () {},
          child: const SizedBox(width: 120, height: 40),
        ),
      );
      expect(verdict.passed, isFalse);
      expect(verdict.reason, contains('il valore «rete7»'));
      semantics.dispose();
    });

    testWidgets('un nome nell\'etichetta, dalle parole, dal genitore che lo '
        'fonde; e un campo di testo, che si salta', (tester) async {
      final semantics = tester.ensureSemantics();
      final verdict = await judge(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: () {},
              tooltip: 'Chiudi (Esc)',
              icon: Semantics(label: 'Chiudi', child: glyph),
            ),
            TextButton(onPressed: () {}, child: const Text('Salva')),
            MergeSemantics(
              child: SizedBox(
                width: 240,
                child: ListTile(
                  title: const Text('Attiva'),
                  trailing: Switch(value: true, onChanged: (_) {}),
                ),
              ),
            ),
            const SizedBox(width: 240, child: TextField()),
          ],
        ),
      );
      expect(verdict.passed, isTrue, reason: verdict.reason);
      semantics.dispose();
    });
  });
}
