import 'package:brainiac_plus/core/platform/window_bus.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_can_run_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/projects_window.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart' show NoIdentityService, projectProcessOverrides;

import '../../support/find_tooltip.dart';

/// Same in-memory wiring used for the bus tests: the detached window talks
/// to a real MainWindowBus, so this exercises the whole round trip.
class _Wire implements WindowTransport {
  _Wire(this.myId);
  final int myId;
  final Map<int, _Wire> network = {};
  Future<Object?> Function(String, Object?, int)? _handler;

  void connect(_Wire other) {
    network[other.myId] = other;
    other.network[myId] = this;
  }

  @override
  Future<void> send(int target, String method, Object? arguments) async {
    await network[target]?._handler?.call(method, arguments, myId);
  }

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments, int from)?
    handler,
  ) => _handler = handler;

  @override
  Future<List<int>> peers() async => network.keys.toList();
}

void main() {
  testWidgets('tapping a project in the detached window asks the main '
      'window to open it, and never opens a detail screen locally', (
    tester,
  ) async {
    final mainWire = _Wire(WindowWire.mainWindowId);
    final panelWire = _Wire(7)..connect(mainWire);
    final main = MainWindowBus(mainWire)..start();
    final opened = <String>[];
    main.onAction(WindowActions.openProject, (args) {
      opened.add(args['path'].toString());
    });

    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          workspaceProjectsProvider.overrideWith(
            (ref) async => const [
              WorkspaceProject(name: 'alpha', path: '/tmp/alpha', hasLib: true),
            ],
          ),
          // No project folder is read to decide whether a card offers «Avvia»
          // or to draw its logo.
          projectCanRunCheckProvider.overrideWithValue((_) => false),
          projectIdentityServiceProvider.overrideWithValue(
            const NoIdentityService(),
          ),
        ],
        child: MaterialApp(
          home: ProjectsWindow(
            bus: PanelWindowBus(panelId: 'projects', transport: panelWire),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Opens expanded, without the actions that would write settings or
    // start the model from a second process.
    expect(find.text('alpha'), findsOneWidget);
    expect(findTooltip('Nuovo progetto'), findsNothing);
    expect(findTooltip('Stacca in una finestra'), findsNothing);

    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();

    expect(opened, ['/tmp/alpha']);
    expect(find.textContaining('aperto nella plancia'), findsOneWidget);
    expect(find.byType(ProjectsWindow), findsOneWidget);
  });

  testWidgets('the detached window offers no «Avvia»: it has no runner, and '
      'the main window would only open the page', (tester) async {
    final panelWire = _Wire(7)..connect(_Wire(WindowWire.mainWindowId));
    var checks = 0;

    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...projectProcessOverrides(),
          workspaceProjectsProvider.overrideWith(
            (ref) async => const [
              WorkspaceProject(name: 'alpha', path: '/tmp/alpha', hasLib: true),
            ],
          ),
          // alpha starts: on the board its card would offer «Avvia».
          projectCanRunCheckProvider.overrideWithValue((_) {
            checks++;
            return true;
          }),
          projectIdentityServiceProvider.overrideWithValue(
            const NoIdentityService(),
          ),
        ],
        child: MaterialApp(
          home: ProjectsWindow(
            bus: PanelWindowBus(panelId: 'projects', transport: panelWire),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('alpha'), findsOneWidget);
    expect(findTooltip('Avvia'), findsNothing, reason: 'grid');
    expect(checks, 0, reason: 'nothing asks whether a project starts');

    await tester.tap(find.text('Lista'));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    expect(findTooltip('Avvia'), findsNothing, reason: 'list');
    expect(checks, 0);
  });
}
