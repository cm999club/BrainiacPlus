import 'package:brainiac_plus/core/platform/window_bus.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/agent_runs_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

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

BackgroundTask _task({
  String id = 'bgtask:1',
  String prompt = 'esegui i test',
  TaskStatus status = TaskStatus.running,
  int steps = 0,
  String? error,
}) => BackgroundTask(
  id: id,
  prompt: prompt,
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 8, 27),
  stepCount: steps,
  error: error,
);

void main() {
  late _Wire mainWire;
  late _Wire panelWire;
  late MainWindowBus main;
  late PanelWindowBus panelBus;

  setUp(() {
    mainWire = _Wire(WindowWire.mainWindowId);
    panelWire = _Wire(11);
    mainWire.connect(panelWire);
    main = MainWindowBus(mainWire)..start();
    panelBus = PanelWindowBus(panelId: 'agents', transport: panelWire);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: AgentRunsWindow(bus: panelBus)));
    await tester.pump();
  }

  testWidgets('prima di ricevere qualcosa dice che si sta collegando, non '
      'che la coda è vuota', (tester) async {
    await pump(tester);

    expect(find.textContaining('in collegamento'), findsOneWidget);
    expect(find.textContaining('Nessun agente'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mostra i task che la finestra principale pubblica', (
    tester,
  ) async {
    await pump(tester);

    await main.publish(
      WindowTopics.agents,
      encodeAgentsSnapshot([
        _task(prompt: 'analizza il repository', steps: 4),
        _task(
          id: 'bgtask:2',
          prompt: 'fallito male',
          status: TaskStatus.failed,
          error: 'modello non raggiungibile',
        ),
      ]),
    );
    await tester.pump();

    expect(find.text('analizza il repository'), findsOneWidget);
    expect(find.text('4 passi'), findsOneWidget);
    expect(find.text('modello non raggiungibile'), findsOneWidget);
    expect(find.text('1 attivi'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coda vuota è diverso da non collegato', (tester) async {
    await pump(tester);
    await main.publish(WindowTopics.agents, encodeAgentsSnapshot(const []));
    await tester.pump();

    expect(find.textContaining('Nessun agente'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('«Annulla» torna alla finestra principale con l\'id giusto', (
    tester,
  ) async {
    String? cancelled;
    main.onAction(
      WindowActions.cancelTask,
      (args) => cancelled = args['id']?.toString(),
    );

    await pump(tester);
    await main.publish(
      WindowTopics.agents,
      encodeAgentsSnapshot([_task(id: 'bgtask:99')]),
    );
    await tester.pump();

    await tester.tap(find.text('Annulla'));
    await tester.pump();

    expect(cancelled, 'bgtask:99');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('un task finito offre riprova e rimuovi, non annulla', (
    tester,
  ) async {
    String? retried;
    main.onAction(
      WindowActions.retryTask,
      (args) => retried = args['id']?.toString(),
    );

    await pump(tester);
    await main.publish(
      WindowTopics.agents,
      encodeAgentsSnapshot([
        _task(id: 'bgtask:7', status: TaskStatus.completed),
      ]),
    );
    await tester.pump();

    expect(find.text('Annulla'), findsNothing);
    await tester.tap(find.text('Riprova'));
    await tester.pump();

    expect(retried, 'bgtask:7');
    await tester.pumpWidget(const SizedBox());
  });

  group('decodifica difensiva', () {
    test('un messaggio malformato non fa saltare la finestra', () {
      expect(decodeAgentsSnapshot(null), isEmpty);
      expect(decodeAgentsSnapshot('ciao'), isEmpty);
      expect(decodeAgentsSnapshot({'tasks': 'non una lista'}), isEmpty);
    });

    test('una voce senza id viene scartata, non mostrata come riga vuota', () {
      // fromJson tollera un oggetto vuoto e restituisce un task con id ''.
      // Nel pannello sarebbe una riga bianca il cui «Annulla» non annulla
      // niente: meglio non mostrarla affatto.
      final snapshot = encodeAgentsSnapshot([_task(), _task(id: 'bgtask:2')]);
      (snapshot['tasks']! as List).insert(1, {'rotto': true});

      final back = decodeAgentsSnapshot(snapshot);
      expect(back, hasLength(2));
      expect(back.every((t) => t.id.isNotEmpty), isTrue);
    });

    test('andata e ritorno: il task sopravvive al passaggio fra processi', () {
      final back = decodeAgentsSnapshot(
        encodeAgentsSnapshot([_task(prompt: 'ciao', steps: 3)]),
      );

      expect(back.single.prompt, 'ciao');
      expect(back.single.stepCount, 3);
      expect(back.single.status, TaskStatus.running);
    });
  });
}
