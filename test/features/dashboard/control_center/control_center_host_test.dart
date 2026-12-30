import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_host.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../../../support/live_machine_fakes.dart';
import 'control_center_fixtures.dart';

BackgroundTask _task(
  String id,
  TaskStatus status, {
  String prompt = 'esegui i test\ne poi il resto',
  String? project,
  DateTime? finishedAt,
  List<TeamSubtaskState>? team,
  String? autopilot,
}) => BackgroundTask(
  id: id,
  prompt: prompt,
  projectPath: project,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 12, 2, 18),
  startedAt: DateTime(2026, 12, 2, 19),
  finishedAt: finishedAt,
  stepCount: 5,
  teamSubtasks: team,
  autopilotLine: autopilot,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('controlTasksOf', () {
    test('who waits for you first, then who runs, then the queue', () {
      final tasks = controlTasksOf([
        _task('q', TaskStatus.queued),
        _task('r', TaskStatus.running, project: '/ws/rete7'),
        _task('n', TaskStatus.needsInput),
        _task('c', TaskStatus.cancelled),
        _task('i', TaskStatus.interrupted),
      ], now: fixtureNow);

      expect([for (final t in tasks) t.id], ['n', 'r', 'q']);
      expect(tasks[1].title, 'esegui i test');
      expect(tasks[1].projectPath, '/ws/rete7');
      expect(tasks[1].steps, 5);
    });

    test('the last three that ended in the last half hour, newest first', () {
      DateTime ago(int minutes) =>
          fixtureNow.subtract(Duration(minutes: minutes));
      final tasks = controlTasksOf([
        _task('old', TaskStatus.completed, finishedAt: ago(45)),
        _task('a', TaskStatus.completed, finishedAt: ago(20)),
        _task('b', TaskStatus.failed, finishedAt: ago(2)),
        _task('c', TaskStatus.completed, finishedAt: ago(10)),
        _task('d', TaskStatus.completed, finishedAt: ago(29)),
      ], now: fixtureNow);

      expect([for (final t in tasks) t.id], ['b', 'c', 'a']);
      expect(tasks.first.status, 'failed');
    });

    test('says what a running task is on: the autopilot, else the subtask '
        'of its team', () {
      final team = [
        const TeamSubtaskState(
          title: 'Scrivi il modello',
          agentId: 'coder',
          status: TeamSubtaskStatus.done,
        ),
        const TeamSubtaskState(
          title: 'Scrivi i test',
          agentId: 'tester',
          status: TeamSubtaskStatus.running,
        ),
      ];
      final tasks = controlTasksOf([
        _task('t', TaskStatus.running, team: team),
        _task('a', TaskStatus.running, team: team, autopilot: 'Autopilota'),
      ], now: fixtureNow);

      expect(tasks[0].detail, 'Scrivi i test');
      expect(tasks[1].detail, 'Autopilota');
    });
  });

  group('controlTrayOf', () {
    test('the machine, the agents and the engine, in three lines', () {
      final tray = controlTrayOf(busyPulse(), italianL10n);

      expect(tray['open'], 'Centro di controllo');
      expect(tray['show'], 'Mostra finestra');
      expect(tray['quit'], 'Esci');
      expect(tray['lines'], [
        'CPU 23 % · RAM 62 % · GPU 91 %',
        '1 agente al lavoro · 1 in coda · 1 ti aspetta',
        'Qwen · qwen3.8-27b',
      ]);
    });

    test('a part that does not say is left out, never a zero', () {
      final tray = controlTrayOf(quietPulse(), italianL10n);

      expect(tray['lines'], [
        'CPU 4 % · RAM 31 %',
        'Nessun agente al lavoro',
        'Ollama · gemma3:12b',
      ]);
    });
  });

  test('the panel may open the machine pages and the runs, nothing else', () {
    expect(controlCenterRoutes, {
      AppRoutes.cpuDetail,
      AppRoutes.ramDetail,
      AppRoutes.gpuDetail,
      AppRoutes.diskDetail,
      AppRoutes.agentRuns,
    });
  });

  group('ControlCenterHost', () {
    const channel = MethodChannel('test/control_center_host');
    late List<MethodCall> sent;
    late bool deaf;

    setUp(() {
      sent = [];
      deaf = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (deaf) throw MissingPluginException();
            sent.add(call);
            return null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    void fromRunner(String method, [Object? arguments]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, arguments),
            ),
            (_) {},
          );
    }

    // `panelReady` leaves once at the start: it has a test of its own.
    List<String> methods() => [
      for (final c in sent)
        if (c.method != ControlCenterWire.panelReady) c.method,
    ];

    testWidgets('sends the tray once, and again only when a line changes', (
      tester,
    ) async {
      var cpu = 12;
      final host = ControlCenterHost(
        channel: channel,
        readPulse: quietPulse,
        readTray: () => {
          'lines': ['CPU $cpu %'],
        },
        onAction: (_, _) {},
      )..start();
      await tester.pump();
      expect(methods(), ['tray']);

      await tester.pump(const Duration(seconds: 30));
      expect(methods(), ['tray']);

      cpu = 40;
      await tester.pump(const Duration(seconds: 5));
      expect(methods(), ['tray', 'tray']);
      expect((sent.last.arguments as Map)['lines'], ['CPU 40 %']);

      host.dispose();
    });

    testWidgets(
      'pulses only while the window is open: once at once, then every '
      'second',
      (tester) async {
        final host = ControlCenterHost(
          channel: channel,
          readPulse: busyPulse,
          readTray: () => const {},
          onAction: (_, _) {},
        )..start();
        await tester.pump(const Duration(seconds: 10));
        expect(methods().where((m) => m == 'pulse'), isEmpty);
        expect(host.open, isFalse);

        fromRunner(ControlCenterWire.opened);
        await tester.pump();
        expect(methods().where((m) => m == 'pulse'), hasLength(1));
        expect(host.open, isTrue);
        final pulse = ControlPulse.fromJson(
          sent.lastWhere((c) => c.method == 'pulse').arguments,
        );
        expect(pulse.engine, 'Qwen');
        expect(pulse.tasks, hasLength(4));

        await tester.pump(const Duration(seconds: 3));
        expect(methods().where((m) => m == 'pulse'), hasLength(4));

        fromRunner(ControlCenterWire.closed);
        await tester.pump();
        await tester.pump(const Duration(seconds: 10));
        expect(methods().where((m) => m == 'pulse'), hasLength(4));
        expect(host.open, isFalse);

        host.dispose();
      },
    );

    testWidgets(
      'hands the panel\'s actions over by name, and ignores a nameless '
      'one',
      (tester) async {
        final asked = <(String, Object?)>[];
        final host = ControlCenterHost(
          channel: channel,
          readPulse: quietPulse,
          readTray: () => const {},
          onAction: (name, args) => asked.add((name, args['id'])),
        )..start();

        fromRunner(ControlCenterWire.action, {
          'name': ControlAction.cancelTask,
          'id': 'bgtask:1',
        });
        fromRunner(ControlCenterWire.action, {'id': 'bgtask:2'});
        fromRunner(ControlCenterWire.action, 'cancelTask');
        await tester.pump();

        expect(asked, [(ControlAction.cancelTask, 'bgtask:1')]);
        host.dispose();
      },
    );

    testWidgets('asks at the start whether the shell draws a panel, and sends '
        'the status only while it does: once at once, then when it '
        'changes', (tester) async {
      var cpu = 12;
      final host = ControlCenterHost(
        channel: channel,
        readPulse: quietPulse,
        readTray: () => const {},
        onAction: (_, _) {},
        readStatus: () => {'v': 1, 'cpu': cpu},
      )..start();
      await tester.pump();
      expect(sent.map((c) => c.method), contains(ControlCenterWire.panelReady));

      await tester.pump(const Duration(seconds: 10));
      expect(methods().where((m) => m == 'status'), isEmpty);
      expect(host.hosted, isFalse);

      fromRunner(ControlCenterWire.panelHost, true);
      await tester.pump();
      expect(host.hosted, isTrue);
      expect(methods().where((m) => m == 'status'), hasLength(1));
      // JSON text: it crosses D-Bus as a string.
      expect(sent.last.arguments, '{"v":1,"cpu":12}');

      await tester.pump(const Duration(seconds: 10));
      expect(methods().where((m) => m == 'status'), hasLength(1));

      cpu = 40;
      await tester.pump(const Duration(seconds: 2));
      expect(methods().where((m) => m == 'status'), hasLength(2));
      expect(sent.last.arguments, '{"v":1,"cpu":40}');

      fromRunner(ControlCenterWire.panelHost, false);
      await tester.pump();
      cpu = 80;
      await tester.pump(const Duration(seconds: 10));
      expect(host.hosted, isFalse);
      expect(methods().where((m) => m == 'status'), hasLength(2));

      // Back: the whole status again, even if nothing changed meanwhile.
      cpu = 40;
      fromRunner(ControlCenterWire.panelHost, true);
      await tester.pump();
      expect(methods().where((m) => m == 'status'), hasLength(3));
      host.dispose();
    });

    testWidgets('does what the shell asks, sent as JSON text; anything else '
        'is ignored', (tester) async {
      final asked = <(String, Object?)>[];
      final host = ControlCenterHost(
        channel: channel,
        readPulse: quietPulse,
        readTray: () => const {},
        onAction: (name, args) => asked.add((name, args['id'])),
      )..start();

      fromRunner(
        ControlCenterWire.panelAction,
        '{"name":"cancelTask","id":"bgtask:1"}',
      );
      fromRunner(ControlCenterWire.panelAction, '{"id":"bgtask:2"}');
      fromRunner(ControlCenterWire.panelAction, 'not json');
      fromRunner(ControlCenterWire.panelAction, '"cancelTask"');
      fromRunner(ControlCenterWire.panelAction, {'name': 'quit'});
      fromRunner(
        ControlCenterWire.panelAction,
        // The runner's kMaxActionBytes: room for a long message to the Core.
        '{"name":"quit","pad":"${'x' * 16 * 1024}"}',
      );
      await tester.pump();

      expect(asked, [(ControlAction.cancelTask, 'bgtask:1')]);
      host.dispose();
    });

    testWidgets('a runner that does not answer is not asked again', (
      tester,
    ) async {
      deaf = true;
      var read = 0;
      final host = ControlCenterHost(
        channel: channel,
        readPulse: quietPulse,
        readTray: () => {'n': read++},
        onAction: (_, _) {},
      )..start();
      await tester.pump();

      deaf = false;
      await tester.pump(const Duration(seconds: 20));
      // The words change at every read, and still nothing leaves.
      expect(read, greaterThan(1));
      expect(sent, isEmpty);
      host.dispose();
    });
  });

  group('the GPU gauge carries its memory pools', () {
    const gib = 1024 * 1024 * 1024;
    final it = lookupAppLocalizations(const Locale('it'));
    List<ControlPool> poolsOf(GpuMetrics gpu) => controlVitalsOf(
      liveMachineReading(),
      const MachineHistory(),
      gpu,
      it,
    ).firstWhere((v) => v.part == 'gpu').pools;

    test('a discrete card: its VRAM, then the borrowed RAM, slow', () {
      final pools = poolsOf(
        const GpuMetrics(
          cardId: 'card1',
          vramUsedBytes: 16 * gib,
          vramTotalBytes: 32 * gib,
          gttUsedBytes: 6 * gib,
          gttTotalBytes: 60 * gib,
        ),
      );
      expect([for (final p in pools) p.label], ['VRAM', 'Prestito']);
      expect(pools.first.percent, 50);
      expect(pools.first.slow, isFalse);
      expect(pools.last.percent, 10);
      expect(pools.last.slow, isTrue);
    });

    test('an integrated GPU or a Mac: no bars, the note says it', () {
      for (final kind in [GpuMemoryKind.integrated, GpuMemoryKind.unified]) {
        expect(
          poolsOf(
            GpuMetrics(
              cardId: 'card0',
              vramUsedBytes: gib,
              vramTotalBytes: 2 * gib,
              gttUsedBytes: 6 * gib,
              gttTotalBytes: 60 * gib,
              memoryKind: kind,
            ),
          ),
          isEmpty,
        );
      }
    });
  });
}
