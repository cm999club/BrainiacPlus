import 'dart:io';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/dashboard/console/console_dock.dart';
import 'package:brainiac_plus/features/dashboard/console/console_links.dart';
import 'package:brainiac_plus/features/dashboard/console/console_log.dart';
import 'package:brainiac_plus/features/dashboard/console/console_output.dart';
import 'package:brainiac_plus/features/dashboard/console/console_sky.dart';
import 'package:brainiac_plus/features/dashboard/console/project_console.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/first_steps_card.dart'
    show openUrlProvider;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/find_tooltip.dart';

/// Shows a state decided by the test, and records what is asked of it.
class _Run extends ProjectRunController {
  _Run(ProjectRunState shown) : super(shell: _NoShell()) {
    state = shown;
  }
  final asked = <String>[];
  void show(ProjectRunState s) => state = s;

  @override
  void stop() => asked.add('stop');
  @override
  Future<void> restart([String? command]) async => asked.add('restart');
  @override
  void sendKey(String key) => asked.add('key $key');
}

class _NoShell extends ShellService {
  _NoShell([this.asked]);
  final List<String>? asked;

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    asked?.add(command);
    return 0;
  }
}

/// A computer without programs: no process is started to ask a version.
class _NoTools extends ToolchainProbe {
  @override
  String? which(String binary) => null;
}

ProjectRunState _running(String output, {DateTime? since}) {
  final log = ConsoleLogBuffer()..append(output);
  return ProjectRunState(
    output: output,
    log: log.snapshot(),
    facts: log.facts,
    running: true,
    outcome: RunOutcome.running,
    command: 'npm run dev',
    startedAt: since ?? DateTime.now(),
  );
}

void main() {
  late Directory dir;
  late List<String> opened;
  late List<String> commands;
  late List<String> asked;
  late List<String> files;

  /// Keeps what is copied, and gives [paste] to who pastes.
  String? Function() clipboard(WidgetTester tester, {String paste = ''}) {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        if (call.method == 'Clipboard.hasStrings') return {'value': true};
        if (call.method == 'Clipboard.getData') return {'text': paste};
        return null;
      },
    );
    return () => copied;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('console_dock');
    opened = [];
    commands = [];
    asked = [];
    files = [];
    SharedPreferences.setMockInitialValues({});
    File('${dir.path}/package.json').writeAsStringSync(
      '{"scripts":{"dev":"vite","lint":"eslint ."},'
      '"dependencies":{"react":"^19.0.0"},'
      '"devDependencies":{"vite":"^7.0.0"}}',
    );
    File('${dir.path}/package-lock.json').writeAsStringSync('{}');
    File('${dir.path}/node_modules/react/package.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"version":"19.1.0"}');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<_Run> pump(
    WidgetTester tester,
    ProjectRunState state, {
    double width = 1200,
    double height = 300,
  }) async {
    tester.view.physicalSize = Size(width, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final run = _Run(state);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectRunProvider.overrideWith((ref, _) => run),
          projectConsoleProvider.overrideWith(
            (ref, path) =>
                ProjectConsoleController(path, shell: () => _NoShell(commands)),
          ),
          toolchainProbeProvider.overrideWithValue(_NoTools()),
          openUrlProvider.overrideWithValue((url) async => opened.add(url)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ConsoleDock(
                  projectPath: dir.path,
                  open: true,
                  height: height,
                  onToggle: () => asked.add('toggle'),
                  onMaximize: () => asked.add('page'),
                  onOpenFile: files.add,
                  onOpen: () {},
                  onResize: (_) {},
                  onResolve: null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    return run;
  }

  const vite =
      '  VITE v7.1.2  ready in 412 ms\n'
      '  ➜  Local:   http://localhost:5104/\n';

  testWidgets('a line with its own tick gets no second one', (tester) async {
    await pump(tester, _running('✓ 21 modules transformed.\n'));
    expect(find.text('✓'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, _running(vite));
    expect(find.text('✓'), findsOneWidget);
  });

  testWidgets('a running Vite: what it is, where, and what it can do', (
    tester,
  ) async {
    final run = await pump(tester, _running(vite));
    expect(find.text('Vite 7.1.2'), findsOneWidget);
    expect(find.textContaining('pronto in 412 ms'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('console.address')));
    expect(opened, ['http://localhost:5104/']);
    expect(findTooltip("Aggiorna l'app al volo"), findsNothing);
    await tester.tap(findTooltip('Riavvia'));
    await tester.tap(findTooltip('Ferma'));
    expect(run.asked, ['restart', 'stop']);
  });

  testWidgets('from 360 px to a wide screen, nothing overflows', (
    tester,
  ) async {
    for (final w in [360.0, 500.0, 700.0, 950.0, 1900.0]) {
      await pump(tester, _running(vite), width: w, height: 160);
      for (final tab in ConsoleTab.values) {
        await tester.tap(find.byKey(ValueKey('console.tab.${tab.name}')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$w ${tab.name}');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('missing packages: one click installs and restarts', (
    tester,
  ) async {
    final run = await pump(
      tester,
      _running("Error: Cannot find package 'vite'\n"),
    );
    await tester.tap(find.byKey(const ValueKey('console.trouble')));
    await tester.pumpAndSettle();
    expect(commands.single, contains('npm install'));
    expect(run.asked, ['restart']);
  });

  testWidgets('only errors, and the search', (tester) async {
    await pump(tester, _running('one\nError: two\nthree\n'));
    expect(find.textContaining('three'), findsOneWidget);
    await tester.tap(findTooltip('Solo errori e avvisi'));
    await tester.pump();
    expect(find.textContaining('three'), findsNothing);
    expect(find.textContaining('two'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('console.search')),
        matching: find.byType(TextField),
      ),
      'zzz',
    );
    await tester.pump();
    expect(find.text('Nessuna riga corrisponde.'), findsOneWidget);
  });

  testWidgets('a typed command runs beside the service, and ↑ brings it back', (
    tester,
  ) async {
    await pump(tester, _running(vite));
    final prompt = find.byKey(const ValueKey('console.prompt'));
    await tester.enterText(prompt, 'git status');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(commands.single, contains('git status'));
    expect(find.text('Tutto'), findsOneWidget);
    expect(find.text('git status'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(tester.widget<TextField>(prompt).controller!.text, 'git status');
  });

  testWidgets('packages: what is missing comes first; removing asks', (
    tester,
  ) async {
    await pump(tester, _running(vite), height: 400);
    await tester.tap(find.byKey(const ValueKey('console.tab.packages')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 da installare'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('vite')).dy,
      lessThan(tester.getTopLeft(find.text('react')).dy),
    );
    await tester.tap(findTooltip('Togli react'));
    await tester.pumpAndSettle();
    expect(commands, isEmpty);
    await tester.tap(find.byKey(const ValueKey('console.remove')));
    await tester.pumpAndSettle();
    expect(commands.single, contains("npm uninstall 'react'"));
  });

  testWidgets('who reads above stays there while lines arrive', (tester) async {
    String upTo(int n) => [for (var i = 0; i < n; i++) 'line $i\n'].join();
    final run = await pump(tester, _running(upTo(300)));
    expect(find.textContaining('line 299'), findsOneWidget);
    final started = run.state.startedAt;
    await tester.drag(find.byType(ConsoleOutput), const Offset(0, 600));
    await tester.pump();
    String seen() => tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(ConsoleOutput),
            matching: find.byType(RichText),
          ),
        )
        .map((t) => t.text.toPlainText())
        .where((t) => t.startsWith('line'))
        .join();
    final before = seen();
    run.show(_running(upTo(310), since: started));
    await tester.pump();
    expect(seen(), before);
    await tester.tap(find.byKey(const ValueKey('console.toEnd')));
    await tester.pumpAndSettle();
    expect(find.textContaining('line 309'), findsOneWidget);
  });

  testWidgets('two lines copied together stay two', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await pump(tester, _running('first\nsecond\n'));
    final a = tester.getTopLeft(find.textContaining('first'));
    final b = tester.getBottomRight(find.textContaining('second'));
    final g = await tester.startGesture(a, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await g.moveTo(b - const Offset(1, 3));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied?.trim(), 'first\nsecond');
  });

  Future<TestGesture> mouse(WidgetTester tester, Offset at) async {
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    await g.moveTo(at);
    await tester.pump();
    return g;
  }

  Future<void> rightClick(WidgetTester tester, Finder on) async {
    await tester.tap(
      on,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the time has a column of its own, and is never copied', (
    tester,
  ) async {
    final copied = clipboard(tester);
    await pump(tester, _running('first\nsecond\n'));
    final time = find.textContaining(RegExp(r'^\d\d:\d\d:\d\d$'));
    expect(time, findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('console.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Orario di ogni riga'));
    await tester.pumpAndSettle();
    expect(time, findsNothing);
    await tester.tap(findTooltip('Copia le righe mostrate'));
    await tester.pump();
    expect(copied(), 'first\nsecond');
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  testWidgets('right button: copies the line, or everything, and cuts', (
    tester,
  ) async {
    final copied = clipboard(tester);
    // More lines than fit: «select all» takes those too.
    await pump(
      tester,
      _running([for (var i = 0; i < 200; i++) 'line $i\n'].join()),
    );
    await rightClick(tester, find.text('line 198'));
    await tester.tap(find.text('Seleziona tutto'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied(), startsWith('line 0\nline 1\n'));
    expect(copied(), endsWith('line 199'));
    await tester.tap(find.byKey(const ValueKey('console.more')));
    await tester.pumpAndSettle();
    expect(find.text('Copia tutto e svuota'), findsOneWidget);
    expect(find.text('Salva in un file'), findsOneWidget);
  });

  testWidgets('Esc closes the menu and never leaves the project', (
    tester,
  ) async {
    await pump(tester, _running('hello\n'));
    await rightClick(tester, find.text('hello'));
    expect(find.text('Seleziona tutto'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Seleziona tutto'), findsNothing);
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isTrue);
  });

  testWidgets('the wheel: with Ctrl the text grows, over the tabs it turns '
      'them', (tester) async {
    await pump(tester, _running('hello\n'));
    double size() => tester
        .widget<RichText>(
          find.descendant(
            of: find.text('hello'),
            matching: find.byType(RichText),
          ),
        )
        .text
        .style!
        .fontSize!;
    final before = size();
    final pointer = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(ConsoleOutput)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -20)));
    await tester.pump();
    expect(size(), before);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -20)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(size(), before + 1);

    pointer.hover(
      tester.getCenter(find.byKey(const ValueKey('console.tab.output'))),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 20)));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('console.command.npm run lint')),
      findsOneWidget,
    );
  });

  testWidgets('the commands of the project run from their tab, and again from '
      'the menu of their chip; the middle button puts them away', (
    tester,
  ) async {
    await pump(tester, _running(vite), height: 400);
    await tester.tap(find.byKey(const ValueKey('console.tab.commands')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('console.command.npm run lint')),
    );
    await tester.pumpAndSettle();
    expect(commands.single, contains('npm run lint'));
    final chip = find.byKey(const ValueKey('console.source.1'));
    await rightClick(tester, chip);
    await tester.tap(find.text('Esegui di nuovo'));
    await tester.pumpAndSettle();
    expect(commands, hasLength(2));
    await tester.tap(
      chip,
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
  });

  testWidgets('the field: right button cuts and pastes, a pasted script keeps '
      'its lines', (tester) async {
    final copied = clipboard(tester, paste: 'cd web\nnpm test');
    await pump(tester, _running(vite));
    final prompt = find.byKey(const ValueKey('console.prompt'));
    String text() => tester.widget<TextField>(prompt).controller!.text;
    await tester.enterText(prompt, 'git status');
    await tester.pump();
    tester.widget<TextField>(prompt).controller!.selection =
        const TextSelection(baseOffset: 0, extentOffset: 10);
    await tester.pump();
    await rightClick(tester, prompt);
    await tester.tap(find.text('Taglia'));
    await tester.pumpAndSettle();
    expect((copied(), text()), ('git status', ''));
    await rightClick(tester, prompt);
    await tester.tap(find.text('Incolla'));
    await tester.pumpAndSettle();
    expect(text(), 'cd web\nnpm test');
  });

  testWidgets('double click on the bar takes the page, a single one does not '
      'close it', (tester) async {
    await pump(tester, _running(vite));
    final bar = tester.getCenter(find.text('CONSOLE'));
    await tester.tapAt(bar);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 350)),
    );
    expect(asked, isEmpty);
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 500));
    expect(asked, ['page']);
    await tester.tap(find.byKey(const ValueKey('console.toggle')));
    expect(asked, ['page', 'toggle']);
  });

  testWidgets('a file named in the output opens, one outside does not', (
    tester,
  ) async {
    File('${dir.path}/src/App.tsx').createSync(recursive: true);
    await pump(tester, _running('hmr update /src/App.tsx\nsee ../x.ts:3\n'));
    final line = find.textContaining('hmr update');
    final box = tester.getRect(line);
    final g = await mouse(tester, box.centerLeft + const Offset(170, 0));
    await g.down(box.centerLeft + const Offset(170, 0));
    await g.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(files, ['${dir.path}/src/App.tsx']);
    expect(projectFile(dir.path, '../x.ts:3'), isNull);
    expect(projectFile(dir.path, 'src/App.tsx:12:3'), isNotNull);
  });

  testWidgets('the stars move only when they may', (tester) async {
    CosmicMotion.enabled = true;
    addTearDown(() => CosmicMotion.enabled = false);
    var crowded = false;
    Widget sky({bool still = false}) => ProviderScope(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: ConsoleSky(crowded: () => crowded),
        ),
      ),
    );
    ConsoleSkyState state() => tester.state(find.byType(ConsoleSky));
    await tester.pumpWidget(sky());
    await tester.pump(const Duration(milliseconds: 200));
    expect(state().twinkling, isTrue);
    crowded = true;
    await tester.pump(const Duration(milliseconds: 1200));
    expect(state().twinkling, isFalse);
    crowded = false;
    await tester.pump(const Duration(milliseconds: 1200));
    expect(state().twinkling, isTrue);
    await tester.pumpWidget(sky(still: true));
    expect(state().twinkling, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
