import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_settings_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/adopt_stack_card.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A probe that answers from a table instead of looking at this machine.
class _FakeProbe extends ToolchainProbe {
  _FakeProbe(this.answers)
    : super(env: const {}, jdkCandidates: const <String>[]);

  /// Tool id → state; a tool not listed is missing.
  final Map<String, ToolCheck> answers;
  final asked = <String>[];

  @override
  Future<ToolCheck> check(String id, {String? min}) async {
    asked.add('$id@${min ?? ''}');
    return answers[id] ??
        ToolCheck(
          id,
          ToolState.missing,
          need: min,
          installHint: 'installa $id',
        );
  }
}

const _viteStack = DetectedStack(
  id: 'web.vite',
  label: 'Vite',
  manager: 'pnpm',
  kind: ProjectKind.node,
  type: AppType.web,
  shape: RunShape.server,
  needsPort: true,
  openPath: '/',
  run: 'pnpm dev --port {port} --host 127.0.0.1',
  build: 'pnpm build',
  test: 'pnpm test',
  verify: 'pnpm lint',
);

void main() {
  late Directory root;
  late String proj;

  setUp(() {
    root = Directory.systemTemp.createTempSync('settings_panel');
    proj = (Directory('${root.path}/ledger_api')..createSync()).path;
  });
  tearDown(() {
    // A test may have made the manifest read-only.
    final f = ProjectManifest.fileFor(proj);
    if (f.existsSync()) Process.runSync('chmod', ['644', f.path]);
    root.deleteSync(recursive: true);
  });

  ProjectManifest fromRecipe(String id, {int? port}) =>
      ProjectManifest.fromPlan(
        planRecipe(
          recipeById(id)!,
          slug: 'ledger_api',
          root: root.path,
          port: port,
        ),
      );

  ProjectManifest goApi({int port = 5123}) => fromRecipe('api.go', port: port);

  ProjectManifest adoptedVite() =>
      ProjectManifest.fromStack(_viteStack, port: 5142);

  void seed(ProjectManifest m) => m.save(proj);

  Future<ProviderContainer> pump(
    WidgetTester t, {
    Key? panelKey,
    VoidCallback? onSaved,
    ToolchainProbe? probe,
    DetectedStack? Function(String)? detect,
    Future<bool> Function(int)? portFree,
    Set<int> claimedPorts = const {},
    List<Override> overrides = const [],
    ValueNotifier<bool>? dirty,
  }) async {
    t.view.physicalSize = const Size(520, 4200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectSettingsPanel(
              key: panelKey,
              projectPath: proj,
              onSaved: onSaved,
              probe:
                  probe ??
                  _FakeProbe({'go': const ToolCheck('go', ToolState.ok)}),
              detect: detect ?? (_) => null,
              portFree: portFree ?? (_) async => true,
              claimedPorts: claimedPorts,
              dirty: dirty,
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    return ProviderScope.containerOf(t.element(find.byType(Scaffold)));
  }

  Finder field(String name) => find.byKey(Key('settings-$name'));
  TextField textField(WidgetTester t, String name) =>
      t.widget<TextField>(field(name));
  String textOf(WidgetTester t, String name) =>
      textField(t, name).controller!.text;
  String? errorOf(WidgetTester t, String name) =>
      textField(t, name).decoration?.errorText;

  Future<void> type(WidgetTester t, String name, String value) async {
    await t.enterText(field(name), value);
    await t.pump();
    await t.pump();
  }

  Finder saveButton() => find.byKey(const ValueKey('panel-save'));
  bool canSave(WidgetTester t) =>
      t.widget<FilledButton>(saveButton()).onPressed != null;

  Future<void> ctrlS(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  Future<void> save(WidgetTester t) async {
    await t.tap(saveButton());
    await t.pump();
    await t.pump();
  }

  testWidgets('fits the 460 x 560 window it floats in, long commands '
      'and all', (t) async {
    seed(
      goApi().copyWith(
        run:
            'cd services/api-gateway-with-a-very-long-folder-name && '
            'go run ./cmd/api -addr 127.0.0.1:5123 --verbose --log-level debug',
        postgresPort: 5433,
      ),
    );
    t.view.physicalSize = const Size(460, 560);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectSettingsPanel(
              projectPath: proj,
              probe: _FakeProbe({}),
              detect: (_) => null,
              portFree: (_) async => true,
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(t.takeException(), isNull);
    // The bar is pinned: «Salva» is in reach whatever the form's length.
    expect(saveButton(), findsOneWidget);
    expect(t.getRect(saveButton()).bottom, lessThanOrEqualTo(560));
  });

  testWidgets('wears the shared chrome: the Lucide gear and the hint, «Salva» '
      'and «Ripristina dalla ricetta» in the bar', (t) async {
    seed(goApi());
    await pump(t);

    final header = find.byKey(const ValueKey('panel-header'));
    expect(
      find.descendant(of: header, matching: find.byIcon(AppIcons.settings)),
      findsOneWidget,
    );
    expect(find.text('Impostazioni del progetto'), findsOneWidget);
    expect(
      find.descendant(
        of: header,
        matching: find.text(
          'Come si avvia, si compila e si prova. '
          'Salvate in .brainiac/project.json.',
        ),
      ),
      findsOneWidget,
    );
    expect(saveButton(), findsOneWidget);
    expect(find.byKey(const Key('settings-restore')), findsOneWidget);
    expect(
      t.getTopLeft(find.byKey(const Key('settings-restore'))).dx,
      lessThan(t.getTopLeft(saveButton()).dx),
    );
  });

  group('the Stack card', () {
    testWidgets('says what the project is, read-only', (t) async {
      seed(goApi());
      await pump(t);
      String txt(String key) => t.widget<Text>(find.byKey(Key(key))).data ?? '';
      expect(txt('stack-type'), 'API / backend');
      expect(txt('stack-stack'), 'Go (net/http)');
      expect(txt('stack-kind'), 'GO');
      expect(txt('stack-shape'), 'Server su una porta');
      // Read-only: nothing here is an input.
      expect(
        find.descendant(
          of: find.byKey(const Key('settings-stack')),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
    });

    testWidgets('a missing tool gets a red check, a present one a green', (
      t,
    ) async {
      seed(goApi());
      final probe = _FakeProbe({});
      await pump(t, probe: probe);
      expect(probe.asked, contains('go@1.22'));
      expect(find.byKey(const Key('tool-go-missing')), findsOneWidget);
      expect(find.byKey(const Key('tool-go-ok')), findsNothing);
      final icon = t.widget<Icon>(find.byKey(const Key('tool-go-missing')));
      expect(icon.color, HudTheme.danger);
      expect(find.textContaining('go'), findsWidgets);
      expect(find.textContaining('1.22'), findsWidgets);
    });

    testWidgets('a tool that is there is green; one too old says what it is', (
      t,
    ) async {
      seed(goApi());
      await pump(
        t,
        probe: _FakeProbe({'go': const ToolCheck('go', ToolState.ok)}),
      );
      final ok = t.widget<Icon>(find.byKey(const Key('tool-go-ok')));
      expect(ok.color, HudTheme.ok);
      expect(find.byKey(const Key('tool-go-missing')), findsNothing);
    });

    testWidgets('too old: red, with the version found and the one needed', (
      t,
    ) async {
      seed(goApi());
      await pump(
        t,
        probe: _FakeProbe({
          'go': const ToolCheck(
            'go',
            ToolState.tooOld,
            found: '1.20',
            need: '1.22',
          ),
        }),
      );
      expect(find.byKey(const Key('tool-go-old')), findsOneWidget);
      expect(find.textContaining('1.20'), findsOneWidget);
    });

    testWidgets('an adopted project shows its detected stack and toolchain', (
      t,
    ) async {
      seed(adoptedVite());
      await pump(
        t,
        detect: (_) => _viteStack,
        probe: _FakeProbe({'node': const ToolCheck('node', ToolState.ok)}),
      );
      expect(
        t.widget<Text>(find.byKey(const Key('stack-stack'))).data,
        'Vite · pnpm',
      );
      expect(find.byKey(const Key('tool-node-ok')), findsOneWidget);
    });

    testWidgets('«Rileva di nuovo» shows what it finds and writes nothing', (
      t,
    ) async {
      seed(adoptedVite());
      var found = _viteStack;
      await pump(t, detect: (_) => found);
      final before = ProjectManifest.fileFor(proj).readAsStringSync();
      expect(find.byKey(const Key('stack-redetected')), findsNothing);

      found = const DetectedStack(
        id: 'web.static',
        label: 'Sito statico',
        kind: ProjectKind.web,
        type: AppType.web,
        shape: RunShape.server,
        needsPort: true,
        run: 'python3 -m http.server {port} --bind 127.0.0.1',
      );
      await t.tap(find.byKey(const Key('stack-redetect')));
      await t.pump();
      expect(find.byKey(const Key('stack-redetected')), findsOneWidget);
      expect(find.textContaining('Sito statico'), findsWidgets);
      expect(ProjectManifest.fileFor(proj).readAsStringSync(), before);
    });

    testWidgets('«Rileva di nuovo» says so when nothing is recognised', (
      t,
    ) async {
      seed(adoptedVite());
      await pump(t, detect: (_) => null);
      await t.tap(find.byKey(const Key('stack-redetect')));
      await t.pump();
      expect(find.textContaining('Nessuno stack riconosciuto'), findsOneWidget);
    });

    testWidgets('«Rileva di nuovo» puts what it finds in the form: the draft '
        'is dirty and the file waits for «Salva»', (t) async {
      seed(adoptedVite());
      var found = _viteStack;
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await pump(t, detect: (_) => found, dirty: dirty);
      final before = ProjectManifest.fileFor(proj).readAsStringSync();
      expect(canSave(t), isFalse);

      found = const DetectedStack(
        id: 'python.fastapi',
        label: 'FastAPI',
        kind: ProjectKind.python,
        type: AppType.api,
        shape: RunShape.server,
        needsPort: true,
        openPath: '/docs',
        run: 'uvicorn main:app --port {port} --host 127.0.0.1',
        test: 'pytest',
        clean: 'rm -rf .pytest_cache',
      );
      await t.tap(find.byKey(const Key('stack-redetect')));
      await t.pump();

      expect(
        textOf(t, 'run'),
        'uvicorn main:app --port {port} --host 127.0.0.1',
      );
      expect(textOf(t, 'test'), 'pytest');
      expect(textOf(t, 'clean'), 'rm -rf .pytest_cache');
      expect(textOf(t, 'open'), 'http://127.0.0.1:{port}/docs');
      // What the folder did not say stays as the form had it.
      expect(textOf(t, 'build'), 'pnpm build');
      expect(textOf(t, 'verify'), 'pnpm lint');
      expect(textOf(t, 'port'), '5142', reason: 'the port is the project\'s');
      expect(canSave(t), isTrue);
      expect(dirty.value, isTrue);
      expect(
        ProjectManifest.fileFor(proj).readAsStringSync(),
        before,
        reason: 'only «Salva» writes',
      );

      await save(t);
      final m = ProjectManifest.load(proj)!;
      expect(m.run, 'uvicorn main:app --port 5142 --host 127.0.0.1');
      expect(m.test, 'pytest');
      expect(m.clean, 'rm -rf .pytest_cache');
      expect(m.open, 'http://127.0.0.1:5142/docs');
      expect(m.build, 'pnpm build');
      expect(m.port, 5142);
    });

    testWidgets('«Rileva di nuovo» with nothing recognised leaves the form as '
        'it was', (t) async {
      seed(adoptedVite());
      await pump(t, detect: (_) => null);
      final run = textOf(t, 'run');
      await t.tap(find.byKey(const Key('stack-redetect')));
      await t.pump();
      expect(textOf(t, 'run'), run);
      expect(canSave(t), isFalse);
    });

    group(
      'what «Rileva di nuovo» found goes when the form stops holding it',
      () {
        final card = find.byKey(const Key('stack-redetected'));
        const fastApi = DetectedStack(
          id: 'python.fastapi',
          label: 'FastAPI',
          kind: ProjectKind.python,
          type: AppType.api,
          shape: RunShape.server,
          needsPort: true,
          run: 'uvicorn main:app --port {port} --host 127.0.0.1',
        );

        testWidgets(
          '«Ricarica dal file» throws the commands away, and the card '
          'with them',
          (t) async {
            seed(adoptedVite());
            final c = await pump(t, detect: (_) => fastApi);
            await t.tap(find.byKey(const Key('stack-redetect')));
            await t.pump();
            expect(card, findsOneWidget);
            expect(find.textContaining('Messi nel modulo'), findsOneWidget);

            adoptedVite().copyWith(test: 'pnpm vitest').save(proj);
            c
                .read(sourceChangesProvider)
                .wroteFile(ProjectManifest.fileFor(proj).path);
            await t.pump();
            await t.tap(find.byKey(const Key('settings-reload')));
            await t.pump();
            await t.pump();

            expect(textOf(t, 'run'), 'pnpm dev --port {port} --host 127.0.0.1');
            expect(textOf(t, 'test'), 'pnpm vitest');
            expect(canSave(t), isFalse);
            expect(card, findsNothing);
            expect(find.textContaining('Messi nel modulo'), findsNothing);
          },
        );

        testWidgets('a file that moves under a form with no edits takes the '
            'card too', (t) async {
          seed(adoptedVite());
          final c = await pump(t, detect: (_) => null);
          await t.tap(find.byKey(const Key('stack-redetect')));
          await t.pump();
          expect(card, findsOneWidget);
          expect(canSave(t), isFalse);

          adoptedVite().copyWith(test: 'pnpm vitest').save(proj);
          c
              .read(sourceChangesProvider)
              .wroteFile(ProjectManifest.fileFor(proj).path);
          await t.pump();

          expect(textOf(t, 'test'), 'pnpm vitest');
          expect(card, findsNothing);
        });

        testWidgets('«Salva» writes them: the card that says it would goes', (
          t,
        ) async {
          seed(adoptedVite());
          await pump(t, detect: (_) => fastApi);
          await t.tap(find.byKey(const Key('stack-redetect')));
          await t.pump();
          expect(card, findsOneWidget);

          await save(t);
          expect(
            ProjectManifest.load(proj)!.run,
            'uvicorn main:app --port 5142 --host 127.0.0.1',
          );
          expect(card, findsNothing);
        });
      },
    );

    testWidgets('a project from a recipe has no «Rileva di nuovo»', (t) async {
      seed(goApi());
      await pump(t);
      expect(find.byKey(const Key('stack-redetect')), findsNothing);
    });
  });

  group('the commands', () {
    testWidgets('are shown with the port as {port}, highlighted', (t) async {
      seed(goApi());
      await pump(t);
      expect(textOf(t, 'run'), 'go run . -addr 127.0.0.1:{port}');
      expect(textOf(t, 'build'), 'go build ./...');
      expect(textOf(t, 'test'), 'go test ./...');
      expect(textOf(t, 'verify'), 'go vet ./... && go test ./...');
      expect(textOf(t, 'clean'), '');
      final style = textField(t, 'run').style;
      expect(style?.fontFamily, 'monospace');

      final span = textField(t, 'run').controller!.buildTextSpan(
        context: t.element(field('run')),
        withComposing: false,
      );
      final accented = <String>[];
      span.visitChildren((s) {
        if (s is TextSpan && s.style?.color == HudTheme.accent) {
          accented.add(s.text ?? '');
        }
        return true;
      });
      expect(accented, ['{port}']);
    });

    testWidgets('save nothing until something changed', (t) async {
      seed(goApi());
      await pump(t);
      expect(canSave(t), isFalse);
    });

    testWidgets('Salva writes project.json and tells the screen', (t) async {
      seed(goApi());
      var saved = 0;
      await pump(t, onSaved: () => saved++);
      await type(t, 'run', 'go run ./cmd/api -addr 127.0.0.1:{port}');
      await type(t, 'test', 'go test -race ./...');
      await type(t, 'clean', 'go clean -cache');
      expect(canSave(t), isTrue);
      await save(t);

      final back = ProjectManifest.load(proj)!;
      expect(back.run, 'go run ./cmd/api -addr 127.0.0.1:5123');
      expect(back.test, 'go test -race ./...');
      expect(back.clean, 'go clean -cache');
      // What was not touched is as it was.
      expect(back.build, 'go build ./...');
      expect(back.recipe, 'api.go');
      expect(back.port, 5123);
      expect(back.open, 'http://127.0.0.1:5123/health');
      expect(saved, 1);
      expect(find.text('Salvato'), findsOneWidget);
      expect(canSave(t), isFalse);
    });

    testWidgets('the dirty notifier is the form differing from the file, even '
        'when the form cannot be written', (t) async {
      seed(goApi());
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await pump(t, dirty: dirty);
      bool unsaved() => dirty.value;
      expect(unsaved(), isFalse);

      await type(t, 'test', 'go test -race ./...');
      expect(unsaved(), isTrue);
      await type(t, 'test', 'go test ./...');
      expect(unsaved(), isFalse, reason: 'typed and put back');

      await type(t, 'port', '80');
      expect(canSave(t), isFalse);
      expect(unsaved(), isTrue, reason: 'unwritable, but not saved either');
    });

    testWidgets('the dirty notifier goes off on the save, is told once per '
        'change, and a failed write leaves it on', (t) async {
      seed(goApi());
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await pump(t, dirty: dirty);
      final seen = <bool>[];
      dirty.addListener(() => seen.add(dirty.value));

      await t.tap(field('test'));
      await t.pump();
      expect(seen, isEmpty, reason: 'focus is not an edit');

      await type(t, 'test', 'go test -race');
      await type(t, 'test', 'go test -race ./...');
      expect(seen, [true]);

      await save(t);
      expect(seen, [true, false]);
      expect(ProjectManifest.load(proj)!.test, 'go test -race ./...');

      // A write that fails keeps the edit unsaved.
      Process.runSync('chmod', ['444', ProjectManifest.fileFor(proj).path]);
      await type(t, 'test', 'go test ./...');
      expect(dirty.value, isTrue);
      await save(t);
      expect(dirty.value, isTrue, reason: 'nothing reached the disk');
    });

    testWidgets('is told in the keystroke itself: no frame between the edit '
        'and a close', (t) async {
      seed(goApi());
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await pump(t, dirty: dirty);
      await t.enterText(field('test'), 'go test -race ./...');
      expect(dirty.value, isTrue);
    });

    testWidgets('with no manifest there is nothing to lose', (t) async {
      final dirty = ValueNotifier(false);
      addTearDown(dirty.dispose);
      await pump(t, dirty: dirty);
      expect(find.byKey(const ValueKey('panel-save')), findsNothing);
      expect(dirty.value, isFalse);
    });

    testWidgets('Ctrl+S saves the form, once it differs from the file', (
      t,
    ) async {
      seed(goApi());
      var saved = 0;
      await pump(t, onSaved: () => saved++);
      await ctrlS(t);
      expect(saved, 0, reason: 'the form is what is on disk');

      await type(t, 'test', 'go test -race ./...');
      await ctrlS(t);
      await t.pump();
      expect(ProjectManifest.load(proj)!.test, 'go test -race ./...');
      expect(saved, 1);
      expect(find.text('Salvato'), findsOneWidget);

      // Saved and clean again: the shortcut has nothing to do.
      await ctrlS(t);
      expect(saved, 1);
    });

    testWidgets('Ctrl+S does not write a form the manifest cannot take', (
      t,
    ) async {
      seed(goApi());
      var saved = 0;
      await pump(t, onSaved: () => saved++);
      await type(t, 'port', '80');
      expect(canSave(t), isFalse);

      await ctrlS(t);
      expect(saved, 0);
      expect(ProjectManifest.load(proj)!.port, 5123);
    });

    testWidgets('an emptied command is «not available»', (t) async {
      seed(goApi());
      await pump(t);
      await type(t, 'verify', '   ');
      await save(t);
      expect(ProjectManifest.load(proj)!.verify, isNull);
      expect(textOf(t, 'verify'), '');
    });

    testWidgets('a failed write says so and keeps the edits to save', (
      t,
    ) async {
      seed(goApi());
      var saved = 0;
      await pump(t, onSaved: () => saved++);
      Process.runSync('chmod', ['444', ProjectManifest.fileFor(proj).path]);
      await type(t, 'build', 'go build -o bin/api .');
      await save(t);
      expect(
        find.text('Non sono riuscito a scrivere project.json'),
        findsOneWidget,
      );
      expect(saved, 0);
      expect(canSave(t), isTrue);
      expect(textOf(t, 'build'), 'go build -o bin/api .');
    });

    testWidgets('a server before && is warned about, not forbidden', (t) async {
      seed(goApi());
      await pump(t);
      expect(find.byKey(const Key('settings-run-warning')), findsNothing);
      await type(t, 'run', 'go run . -addr :{port} && echo ready');
      expect(find.byKey(const Key('settings-run-warning')), findsOneWidget);
      expect(
        find.textContaining('Un server in catena && non ritorna'),
        findsOneWidget,
      );
      expect(canSave(t), isTrue);
      await type(t, 'run', 'go build ./... && go run . -addr :{port}');
      expect(find.byKey(const Key('settings-run-warning')), findsNothing);
    });

    testWidgets('a command the guard refuses says why it will not be offered', (
      t,
    ) async {
      seed(goApi());
      await pump(t);
      await type(t, 'clean', 'rm -rf /');
      expect(find.byKey(const Key('settings-clean-blocked')), findsOneWidget);
    });

    testWidgets('{port} with no port to fill cannot be saved', (t) async {
      seed(
        const ProjectManifest(
          type: 'cli',
          recipe: 'adopted.cli',
          kind: ProjectKind.generic,
          run: 'echo hi',
        ),
      );
      await pump(t);
      await type(t, 'run', 'serve --port {port}');
      expect(errorOf(t, 'run'), 'Serve una porta: scrivila in «Porta»');
      expect(canSave(t), isFalse);
      await type(t, 'port', '5200');
      expect(errorOf(t, 'run'), isNull);
      expect(canSave(t), isTrue);
      await save(t);
      expect(ProjectManifest.load(proj)!.run, 'serve --port 5200');
    });
  });

  group('the port', () {
    testWidgets('1024 to 65535', (t) async {
      seed(goApi());
      await pump(t);
      expect(textOf(t, 'port'), '5123');
      await type(t, 'port', '80');
      expect(errorOf(t, 'port'), 'Un numero da 1024 a 65535');
      expect(canSave(t), isFalse);
      await type(t, 'port', 'abc');
      expect(errorOf(t, 'port'), 'Un numero da 1024 a 65535');
      await type(t, 'port', '70000');
      expect(canSave(t), isFalse);
    });

    testWidgets('a port something is listening on is «occupata»', (t) async {
      seed(goApi());
      final asked = <int>[];
      await pump(
        t,
        portFree: (p) async {
          asked.add(p);
          return false;
        },
      );
      await type(t, 'port', '5200');
      expect(asked, [5200]);
      expect(errorOf(t, 'port'), 'Porta occupata');
      expect(canSave(t), isFalse);
    });

    testWidgets('a port another project manifest claims is refused unasked', (
      t,
    ) async {
      // portsInManifests: another project's manifest says 5200, its server
      // may be down right now, so the bind probe alone would call it free.
      seed(goApi());
      final asked = <int>[];
      await pump(
        t,
        claimedPorts: {5200},
        portFree: (p) async {
          asked.add(p);
          return true;
        },
      );
      await type(t, 'port', '5200');
      expect(errorOf(t, 'port'), 'Porta già usata da un altro progetto');
      expect(canSave(t), isFalse);
      expect(asked, isEmpty);
    });

    testWidgets('a port another project frees while the panel is open is '
        'asked about, not left waiting', (t) async {
      // The screen builds the same panel again (same key) with the ports it
      // reads from the manifests now: the other project moved off 5200.
      seed(goApi());
      const key = ValueKey('settings-panel');
      final asked = <int>[];
      Future<bool> free(int p) async {
        asked.add(p);
        return true;
      }

      await pump(t, panelKey: key, claimedPorts: {5200}, portFree: free);
      await type(t, 'port', '5200');
      expect(errorOf(t, 'port'), 'Porta già usata da un altro progetto');
      expect(asked, isEmpty);

      await pump(t, panelKey: key, claimedPorts: {5300}, portFree: free);
      expect(asked, [5200]);
      expect(errorOf(t, 'port'), isNull);
      expect(canSave(t), isTrue);

      // Built again with the same ports: nothing new to ask.
      await pump(t, panelKey: key, claimedPorts: {5300}, portFree: free);
      expect(asked, [5200]);

      // And back: the project takes 5200 again, the field is refused.
      await pump(t, panelKey: key, claimedPorts: {5200}, portFree: free);
      expect(errorOf(t, 'port'), 'Porta già usata da un altro progetto');
      expect(canSave(t), isFalse);
      expect(asked, [5200]);
    });

    testWidgets('a port being asked about is not asked again when the claimed '
        'ports change', (t) async {
      seed(goApi());
      const key = ValueKey('settings-panel');
      final asked = <int>[];
      final answer = Completer<bool>();
      Future<bool> free(int p) {
        asked.add(p);
        return answer.future;
      }

      await pump(t, panelKey: key, claimedPorts: {5300}, portFree: free);
      await type(t, 'port', '5200');
      expect(asked, [5200]);
      expect(canSave(t), isFalse);

      await pump(t, panelKey: key, claimedPorts: {5400}, portFree: free);
      expect(asked, [5200]);
      answer.complete(true);
      await t.pump();
      expect(canSave(t), isTrue);
    });

    testWidgets('a free port is saved, and the commands follow it', (t) async {
      seed(goApi());
      await pump(t);
      await type(t, 'port', '5200');
      expect(errorOf(t, 'port'), isNull);
      expect(canSave(t), isTrue);
      await save(t);
      final back = ProjectManifest.load(proj)!;
      expect(back.port, 5200);
      expect(back.run, 'go run . -addr 127.0.0.1:5200');
      expect(back.open, 'http://127.0.0.1:5200/health');
    });

    testWidgets('while the check is running Salva waits', (t) async {
      seed(goApi());
      final answer = Completer<bool>();
      await pump(t, portFree: (_) => answer.future);
      await type(t, 'port', '5200');
      expect(canSave(t), isFalse);
      answer.complete(true);
      await t.pump();
      expect(canSave(t), isTrue);
    });

    testWidgets('the port the project already has is not asked about', (
      t,
    ) async {
      // The project\'s own server may be running on it right now.
      seed(goApi());
      final asked = <int>[];
      await pump(
        t,
        portFree: (p) async {
          asked.add(p);
          return false;
        },
      );
      await type(t, 'port', '5200');
      await type(t, 'port', '5123');
      expect(asked, [5200]);
      expect(errorOf(t, 'port'), isNull);
    });

    testWidgets('a port other services count on is refused without asking', (
      t,
    ) async {
      seed(goApi());
      final asked = <int>[];
      await pump(
        t,
        portFree: (p) async {
          asked.add(p);
          return true;
        },
      );
      await type(t, 'port', '8080');
      expect(errorOf(t, 'port'), 'Porta riservata ad altri servizi');
      expect(canSave(t), isFalse);
      expect(asked, isEmpty);
    });

    testWidgets('a project may have none', (t) async {
      seed(
        const ProjectManifest(
          type: 'cli',
          recipe: 'adopted.cli',
          kind: ProjectKind.generic,
          run: 'echo hi',
        ),
      );
      await pump(t);
      expect(textOf(t, 'port'), '');
      expect(errorOf(t, 'port'), isNull);
    });
  });

  group('«Apri»', () {
    testWidgets('only the loopback', (t) async {
      seed(goApi());
      await pump(t);
      expect(textOf(t, 'open'), 'http://127.0.0.1:{port}/health');
      await type(t, 'open', 'http://192.168.1.2');
      expect(errorOf(t, 'open'), 'Solo indirizzi locali');
      expect(canSave(t), isFalse);
      await type(t, 'open', 'https://127.0.0.1:5123');
      expect(errorOf(t, 'open'), 'Solo indirizzi locali');
      await type(t, 'open', 'ciao');
      expect(errorOf(t, 'open'), 'Solo indirizzi locali');
      await type(t, 'open', 'http://localhost:{port}/docs');
      expect(errorOf(t, 'open'), isNull);
      expect(canSave(t), isTrue);
      await save(t);
      expect(ProjectManifest.load(proj)!.open, 'http://localhost:5123/docs');
    });

    testWidgets('empty means it opens nothing', (t) async {
      seed(goApi());
      await pump(t);
      await type(t, 'open', '');
      expect(canSave(t), isTrue);
      await save(t);
      expect(ProjectManifest.load(proj)!.open, isNull);
    });
  });

  group('the other settings', () {
    testWidgets('targets are chips for a Flutter project', (t) async {
      seed(fromRecipe('mobile.flutter'));
      await pump(t);
      FilterChip chip(String id) =>
          t.widget<FilterChip>(find.byKey(Key('target-$id')));
      expect(chip('android').selected, isTrue);
      expect(chip('linux').selected, isTrue);
      expect(chip('web').selected, isFalse);
      await t.tap(find.byKey(const Key('target-web')));
      await t.pump();
      await t.tap(find.byKey(const Key('target-android')));
      await t.pump();
      expect(canSave(t), isTrue);
      await save(t);
      expect(ProjectManifest.load(proj)!.targets, ['linux', 'web']);
    });

    testWidgets('targets are a set: a hand-ordered manifest is not "changed"', (
      t,
    ) async {
      seed(
        fromRecipe(
          'mobile.flutter',
        ).copyWith(targets: const ['web', 'linux', 'android']),
      );
      await pump(t);
      expect(canSave(t), isFalse);
      // Off and on again is the same set.
      await t.tap(find.byKey(const Key('target-web')));
      await t.pump();
      expect(canSave(t), isTrue);
      await t.tap(find.byKey(const Key('target-web')));
      await t.pump();
      expect(canSave(t), isFalse);
      // A real change is written in the chips' order.
      await t.tap(find.byKey(const Key('target-linux')));
      await t.pump();
      await save(t);
      expect(ProjectManifest.load(proj)!.targets, ['android', 'web']);
    });

    testWidgets('the Target hint promises only what the code does', (t) async {
      seed(fromRecipe('mobile.flutter'));
      await pump(t);
      expect(find.textContaining('«Avvia»'), findsWidgets);
      // «Applica» picks icon platforms from the android/ and web/ folders,
      // not from the chips: the hint must not say it does.
      expect(find.textContaining('crea le icone'), findsNothing);
    });

    testWidgets('and not there for anything else', (t) async {
      seed(goApi());
      await pump(t);
      expect(find.byKey(const Key('target-android')), findsNothing);
      expect(find.byKey(const Key('target-web')), findsNothing);
    });

    testWidgets('«Primi passi» is a switch on onboarded', (t) async {
      seed(goApi());
      await pump(t);
      expect(
        t.widget<Switch>(find.byKey(const Key('settings-onboarded'))).value,
        isFalse,
      );
      await t.tap(find.byKey(const Key('settings-onboarded')));
      await t.pump();
      await save(t);
      expect(ProjectManifest.load(proj)!.onboarded, isTrue);
      await t.tap(find.byKey(const Key('settings-onboarded')));
      await t.pump();
      await save(t);
      expect(ProjectManifest.load(proj)!.onboarded, isFalse);
    });

    testWidgets('the PostgreSQL port is shown and cannot be edited', (t) async {
      seed(goApi().copyWith(postgresPort: 5433));
      await pump(t);
      expect(find.byKey(const Key('settings-postgres')), findsOneWidget);
      expect(find.textContaining('127.0.0.1:5433'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('settings-postgres')),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      await type(t, 'build', 'go build -v ./...');
      await save(t);
      expect(ProjectManifest.load(proj)!.postgresPort, 5433);
    });

    testWidgets('no PostgreSQL, no row', (t) async {
      seed(goApi());
      await pump(t);
      expect(find.byKey(const Key('settings-postgres')), findsNothing);
    });
  });

  group('«Ripristina dalla ricetta»', () {
    testWidgets('puts the recipe\'s commands back and keeps the port', (
      t,
    ) async {
      seed(
        goApi().copyWith(
          run: 'go run ./cmd/api -addr 127.0.0.1:5123',
          test: 'make test',
          clearVerify: true,
          clean: 'rm -rf bin',
          clearOpen: true,
        ),
      );
      await pump(t);
      await t.tap(find.byKey(const Key('settings-restore')));
      await t.pump();
      expect(textOf(t, 'run'), 'go run . -addr 127.0.0.1:{port}');
      expect(textOf(t, 'test'), 'go test ./...');
      expect(textOf(t, 'verify'), 'go vet ./... && go test ./...');
      expect(textOf(t, 'clean'), '');
      expect(textOf(t, 'port'), '5123');
      // A draft, like any edit: nothing is written until Salva.
      expect(ProjectManifest.load(proj)!.test, 'make test');
      expect(canSave(t), isTrue);
      await save(t);
      final back = ProjectManifest.load(proj)!;
      expect(back.run, 'go run . -addr 127.0.0.1:5123');
      expect(back.test, 'go test ./...');
      expect(back.clean, isNull);
      expect(back.open, 'http://127.0.0.1:5123/health');
      expect(back.port, 5123);
    });

    testWidgets('restores a Flutter project\'s targets', (t) async {
      seed(fromRecipe('mobile.flutter').copyWith(targets: const ['web']));
      await pump(t);
      await t.tap(find.byKey(const Key('settings-restore')));
      await t.pump();
      await save(t);
      expect(ProjectManifest.load(proj)!.targets, ['android', 'linux']);
    });

    const slugMessage =
        'Nome cartella non valido per i comandi della ricetta: i comandi con '
        '{slug} sono rimasti com\'erano';

    /// A `cli.python` project (its «Avvia» is `uv run python -m {slug}`) in a
    /// folder called [folder], whose run and test commands were edited by hand.
    Future<void> restoreIn(WidgetTester t, String folder) async {
      proj = (Directory('${root.path}/$folder')..createSync()).path;
      seed(
        fromRecipe(
          'cli.python',
        ).copyWith(run: 'uv run python -m old_name', test: 'make test'),
      );
      await pump(t);
      await t.tap(find.byKey(const Key('settings-restore')));
      await t.pump();
    }

    testWidgets('the folder\'s name fills {slug} when it is a valid slug', (
      t,
    ) async {
      await restoreIn(t, 'ledger_api');
      expect(textOf(t, 'run'), 'uv run python -m ledger_api');
      expect(textOf(t, 'test'), 'uv run pytest -q');
      expect(find.byKey(const Key('settings-slug-invalid')), findsNothing);
    });

    for (final folder in [
      'ledger-api',
      'Ledger',
      '1ledger',
      'x;touch pwn',
      r'a$(id)',
    ]) {
      testWidgets('a folder called «$folder» is never put in a command: the '
          '{slug} commands stay, the rest is restored', (t) async {
        await restoreIn(t, folder);
        expect(textOf(t, 'run'), 'uv run python -m old_name');
        // Not touched by the slug: restored all the same.
        expect(textOf(t, 'test'), 'uv run pytest -q');
        expect(textOf(t, 'verify'), 'uv run ruff check && uv run pytest -q');
        expect(find.byKey(const Key('settings-slug-invalid')), findsOneWidget);
        expect(find.text(slugMessage), findsOneWidget);

        await save(t);
        final back = ProjectManifest.load(proj)!;
        expect(back.run, 'uv run python -m old_name');
        expect(back.test, 'uv run pytest -q');
        for (final c in [back.run, back.build, back.test, back.verify]) {
          expect(c ?? '', isNot(contains('pwn')));
        }
      });
    }

    testWidgets('the message goes away once the restore can be done', (
      t,
    ) async {
      await restoreIn(t, 'ledger-api');
      expect(find.text(slugMessage), findsOneWidget);
      await save(t);
      expect(find.text(slugMessage), findsNothing);
    });

    testWidgets('a recipe with no {slug} command is restored in any folder, '
        'and says nothing', (t) async {
      proj = (Directory('${root.path}/ledger-api')..createSync()).path;
      seed(goApi().copyWith(test: 'make test'));
      await pump(t);
      await t.tap(find.byKey(const Key('settings-restore')));
      await t.pump();
      expect(textOf(t, 'test'), 'go test ./...');
      expect(find.byKey(const Key('settings-slug-invalid')), findsNothing);
    });

    testWidgets('is off for a project adopted without a recipe', (t) async {
      seed(adoptedVite());
      await pump(t, detect: (_) => _viteStack);
      final button = t.widget<OutlinedButton>(
        find.byKey(const Key('settings-restore')),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('when the file changes under the form', () {
    testWidgets('a form with no edits follows the file', (t) async {
      seed(goApi());
      final c = await pump(t);
      goApi().copyWith(test: 'go test -race ./...').save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(textOf(t, 'test'), 'go test -race ./...');
      expect(find.byKey(const Key('settings-file-moved')), findsNothing);
    });

    testWidgets('a form with edits keeps them and says the file moved', (
      t,
    ) async {
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      goApi().copyWith(test: 'go test -race ./...').save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(textOf(t, 'build'), 'go build -v ./...');
      expect(textOf(t, 'test'), 'go test ./...');
      expect(find.byKey(const Key('settings-file-moved')), findsOneWidget);
      expect(
        find.text('project.json è cambiato fuori dal pannello'),
        findsOneWidget,
      );
    });

    testWidgets('the notice goes once the form says what the file says, and '
        'not before', (t) async {
      final moved = find.byKey(const Key('settings-file-moved'));
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      goApi().copyWith(test: 'go test -race ./...').save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(moved, findsOneWidget);

      // The build typed back; the test still says what the file no longer
      // does.
      await type(t, 'build', 'go build ./...');
      expect(moved, findsOneWidget);
      expect(canSave(t), isTrue);

      await type(t, 'test', 'go test -race ./...');
      expect(moved, findsNothing);
      expect(canSave(t), isFalse);

      // A new edit is one against the file as it is: no notice.
      await type(t, 'build', 'go build -o bin/api ./...');
      expect(moved, findsNothing);
      expect(canSave(t), isTrue);
    });

    testWidgets('a file that goes away under edits keeps the notice when they '
        'are typed back, and «Salva» writes the form again', (t) async {
      final moved = find.byKey(const Key('settings-file-moved'));
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      ProjectManifest.fileFor(proj).deleteSync();
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(moved, findsOneWidget);

      await type(t, 'build', 'go build ./...');
      expect(moved, findsOneWidget, reason: 'the file has none of the form');
      expect(canSave(t), isTrue);
      await save(t);
      expect(ProjectManifest.load(proj)!.build, 'go build ./...');
      expect(moved, findsNothing);
    });

    testWidgets('a port moved by the file is checked again, not waited for', (
      t,
    ) async {
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      // The project\'s port changed in the file; the field still says 5123.
      goApi(port: 5300).save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      await t.pump();
      expect(textOf(t, 'port'), '5123');
      expect(errorOf(t, 'port'), isNull);
      expect(canSave(t), isTrue);
    });

    testWidgets('«Ricarica dal file» drops the draft and shows the file', (
      t,
    ) async {
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      await type(t, 'port', '5200');
      goApi().copyWith(test: 'go test -race ./...').save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(find.byKey(const Key('settings-file-moved')), findsOneWidget);
      expect(find.byKey(const Key('settings-reload')), findsOneWidget);
      expect(find.text('Ricarica dal file'), findsOneWidget);

      await t.tap(find.byKey(const Key('settings-reload')));
      await t.pump();
      await t.pump();

      expect(textOf(t, 'build'), 'go build ./...');
      expect(textOf(t, 'test'), 'go test -race ./...');
      expect(textOf(t, 'port'), '5123');
      expect(find.byKey(const Key('settings-file-moved')), findsNothing);
      expect(find.byKey(const Key('settings-reload')), findsNothing);
      expect(canSave(t), isFalse);
      // The file is as the other writer left it.
      expect(ProjectManifest.load(proj)!.test, 'go test -race ./...');
    });

    testWidgets('a form with no edits shows no «Ricarica dal file»', (t) async {
      seed(goApi());
      final c = await pump(t);
      goApi().copyWith(test: 'go test -race ./...').save(proj);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(find.byKey(const Key('settings-reload')), findsNothing);
    });

    testWidgets('our own save is not news', (t) async {
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      await save(t);
      c
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(proj).path);
      await t.pump();
      expect(find.byKey(const Key('settings-file-moved')), findsNothing);
      expect(textOf(t, 'build'), 'go build -v ./...');
    });

    testWidgets('a change to another file is not looked at', (t) async {
      seed(goApi());
      final c = await pump(t);
      await type(t, 'build', 'go build -v ./...');
      goApi().copyWith(test: 'x').save(proj);
      c.read(sourceChangesProvider).wroteFile('$proj/main.go');
      await t.pump();
      expect(find.byKey(const Key('settings-file-moved')), findsNothing);
    });
  });

  group('without a project.json', () {
    testWidgets('«Usa questi comandi» writes one from the detected stack', (
      t,
    ) async {
      var saved = 0;
      await pump(
        t,
        detect: (_) => _viteStack,
        onSaved: () => saved++,
        overrides: [adoptPortProvider.overrideWithValue((path) async => 5142)],
      );
      expect(ProjectManifest.load(proj), isNull);
      expect(find.textContaining('Vite · pnpm'), findsWidgets);
      expect(field('run'), findsNothing);

      await t.tap(find.byKey(const Key('settings-adopt')));
      await t.pump();
      await t.pump();

      final m = ProjectManifest.load(proj)!;
      expect(m.recipe, 'adopted.web.vite');
      expect(m.port, 5142);
      expect(m.run, 'pnpm dev --port 5142 --host 127.0.0.1');
      expect(saved, 1);
      // The form takes its place.
      expect(find.byKey(const Key('settings-adopt')), findsNothing);
      expect(textOf(t, 'run'), 'pnpm dev --port {port} --host 127.0.0.1');
      expect(textOf(t, 'port'), '5142');
    });

    testWidgets('Flutter keeps its own commands: nothing to adopt', (t) async {
      File('$proj/pubspec.yaml').writeAsStringSync(
        'name: app\nflutter:\n  uses-material-design: true\n',
      );
      await pump(
        t,
        detect: (p) => detectStackFromFiles({
          'pubspec.yaml',
          'android',
        }, (rel) => 'flutter:\n'),
      );
      expect(find.byKey(const Key('settings-adopt')), findsNothing);
      expect(find.byKey(const Key('settings-no-manifest')), findsOneWidget);
      expect(find.textContaining('Flutter'), findsWidgets);
    });

    testWidgets('no stack recognised: says so', (t) async {
      await pump(t, detect: (_) => null);
      expect(find.byKey(const Key('settings-adopt')), findsNothing);
      expect(find.textContaining('Nessuno stack riconosciuto'), findsOneWidget);
    });

    testWidgets('an unreadable project.json is told, and can be rewritten', (
      t,
    ) async {
      ProjectManifest.fileFor(proj)
        ..createSync(recursive: true)
        ..writeAsStringSync('{x');
      await pump(
        t,
        detect: (_) => _viteStack,
        overrides: [adoptPortProvider.overrideWithValue((path) async => 5142)],
      );
      expect(find.byKey(const Key('settings-unreadable')), findsOneWidget);
      await t.tap(find.byKey(const Key('settings-adopt')));
      await t.pump();
      await t.pump();
      expect(ProjectManifest.load(proj), isNotNull);
      expect(find.byKey(const Key('settings-unreadable')), findsNothing);
    });

    testWidgets('a write that fails is told', (t) async {
      Directory('$proj/.brainiac').createSync();
      Process.runSync('chmod', ['555', '$proj/.brainiac']);
      addTearDown(() => Process.runSync('chmod', ['755', '$proj/.brainiac']));
      await pump(
        t,
        detect: (_) => _viteStack,
        overrides: [adoptPortProvider.overrideWithValue((path) async => 5142)],
      );
      await t.tap(find.byKey(const Key('settings-adopt')));
      await t.pump();
      await t.pump();
      expect(
        find.text('Non sono riuscito a scrivere project.json'),
        findsOneWidget,
      );
      expect(ProjectManifest.load(proj), isNull);
    });
  });
}
