import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/adopt_stack_card.dart';
import 'package:brainiac_plus/features/dashboard/widgets/first_steps_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

class _HangingShell extends ShellService {
  final _done = Completer<int?>();

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) =>
      _done.future;

  @override
  void killProcess() {
    if (!_done.isCompleted) _done.complete(143);
  }

  @override
  void dispose() {}
}

void main() {
  late Directory dir;
  late List<String> opened;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('adopt');
    opened = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void vite() {
    File('${dir.path}/package.json').writeAsStringSync(
      jsonEncode({
        'devDependencies': {'vite': '7'},
        'scripts': {'dev': 'vite', 'build': 'vite build'},
      }),
    );
    Directory('${dir.path}/node_modules').createSync();
  }

  Future<ProviderContainer> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1400, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          adoptPortProvider.overrideWithValue((path) async => 5142),
          openUrlProvider.overrideWithValue((url) async => opened.add(url)),
          projectRunProvider.overrideWith(
            (ref, path) => ProjectRunController(shell: _HangingShell()),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return Column(children: [child]);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  group('ProjectManifest.fromStack', () {
    test('the stack\'s commands with the port filled, its address, '
        'marked as adopted and already onboarded', () {
      final stack = detectStackFromFiles(
        {'package.json', 'node_modules'},
        (rel) => rel == 'package.json'
            ? jsonEncode({
                'dependencies': {'next': '16'},
                'scripts': {'dev': 'next dev', 'build': 'next build'},
              })
            : null,
      )!;
      final m = ProjectManifest.fromStack(stack, port: 5142);

      expect(m.recipe, 'adopted.node.next');
      expect(m.type, 'fullstack');
      expect(m.kind, ProjectKind.node);
      expect(m.shape, RunShape.server);
      expect(m.port, 5142);
      expect(m.run, 'npm run dev -- --hostname 127.0.0.1 --port 5142');
      expect(m.open, 'http://127.0.0.1:5142/');
      // Non è appena nato: «Primi passi» non ha niente da raccontargli.
      expect(m.onboarded, isTrue);
    });
  });

  group('what is adopted, and how', () {
    test('a project with no manifest and a recognised stack is offered it', () {
      vite();
      expect(adoptableStack(dir.path)?.id, 'node.vite');
    });

    test(
      'nothing is offered when there is a manifest, no stack, or Flutter',
      () {
        expect(adoptableStack(dir.path), isNull);
        vite();
        const ProjectManifest(
          type: 'web',
          recipe: 'adopted.web.vite',
          kind: ProjectKind.node,
        ).save(dir.path);
        expect(adoptableStack(dir.path), isNull);

        final bare = Directory.systemTemp.createTempSync('adopt_bare');
        addTearDown(() => bare.deleteSync(recursive: true));
        expect(adoptableStack(bare.path, detect: (_) => null), isNull);
        expect(
          adoptableStack(
            bare.path,
            detect: (_) =>
                detectStackFromFiles({'pubspec.yaml'}, (rel) => 'flutter:\n'),
          ),
          isNull,
        );
      },
    );

    test('adopting writes the manifest and hands it back', () {
      vite();
      final stack = adoptableStack(dir.path)!;
      final m = adoptStack(dir.path, stack, port: 5142);
      expect(m.port, 5142);
      expect(ProjectManifest.load(dir.path)!.toJson(), m.toJson());
    });
  });

  group('AdoptStackCard', () {
    testWidgets('says what it recognised and the commands it would use', (
      tester,
    ) async {
      vite();
      await pump(tester, AdoptStackCard(projectPath: dir.path));

      expect(find.text('Riconosciuto: Vite · npm'), findsOneWidget);
      expect(find.textContaining('npm run dev'), findsOneWidget);
      expect(find.text('Usa questi comandi'), findsOneWidget);
    });

    testWidgets('«Usa questi comandi» writes the manifest with a fixed '
        'port, and the card goes away', (tester) async {
      vite();
      await pump(tester, AdoptStackCard(projectPath: dir.path));

      await tester.tap(find.text('Usa questi comandi'));
      await tester.pumpAndSettle();

      final m = ProjectManifest.load(dir.path)!;
      expect(m.recipe, 'adopted.node.vite');
      expect(m.port, 5142);
      expect(m.run, contains('--port 5142'));
      expect(find.text('Usa questi comandi'), findsNothing);
    });

    testWidgets('«Usa questi comandi» tells whoever shows project.json that '
        'it was written', (tester) async {
      vite();
      final container = await pump(
        tester,
        AdoptStackCard(projectPath: dir.path),
      );
      final told = <String>[];
      container.read(sourceChangesProvider).listen((c) => told.add(c.path));

      await tester.tap(find.text('Usa questi comandi'));
      await tester.pumpAndSettle();

      expect(told, [ProjectManifest.fileFor(dir.path).path]);
    });

    testWidgets('«Non ora» hides it without writing anything', (tester) async {
      vite();
      await pump(tester, AdoptStackCard(projectPath: dir.path));

      await tester.tap(findTooltip('Non ora'));
      await tester.pump();

      expect(find.text('Usa questi comandi'), findsNothing);
      expect(ProjectManifest.load(dir.path), isNull);
    });

    testWidgets('nothing to offer: a manifest already, Flutter, or no stack', (
      tester,
    ) async {
      await pump(tester, AdoptStackCard(projectPath: dir.path));
      expect(find.byType(AdoptStackCard), findsOneWidget);
      expect(find.textContaining('Riconosciuto'), findsNothing);

      File('${dir.path}/pubspec.yaml').writeAsStringSync(
        'name: a\ndependencies:\n  flutter:\n    sdk: flutter',
      );
      await pump(tester, AdoptStackCard(projectPath: dir.path));
      expect(find.textContaining('Riconosciuto'), findsNothing);
    });
  });

  group('OpenServerButton', () {
    testWidgets('appears while a server project runs, and opens its address', (
      tester,
    ) async {
      vite();
      final container = await pump(
        tester,
        OpenServerButton(projectPath: dir.path),
      );
      expect(find.text('Apri nel browser'), findsNothing);

      unawaited(
        container.read(projectRunProvider(dir.path).notifier).start('run'),
      );
      await tester.pump();
      await tester.tap(find.text('Apri nel browser'));

      expect(opened.single, startsWith('http://127.0.0.1:'));
    });
  });
}
