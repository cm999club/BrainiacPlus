import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_thread.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/threads_tool.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory ws;
  late Directory data;
  late ProjectThreadsController controller;
  late List<String> queued;

  setUp(() {
    ws = Directory.systemTemp.createTempSync('threads_tool_ws_');
    data = Directory.systemTemp.createTempSync('threads_tool_data_');
    queued = [];
    controller = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(data, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
    );
  });
  tearDown(() {
    controller.dispose();
    ws.deleteSync(recursive: true);
    data.deleteSync(recursive: true);
  });

  AgentToolExecutor executor({bool desk = true, bool readOnly = false}) =>
      AgentToolExecutor(
        workspaceRoot: ws.path,
        policy: ExecutionPolicy.forProject(ws.path, attended: true),
        readOnly: readOnly,
        runCommand: (_) async => const ProcessRunResult.ok(''),
        threadsDesk: desk
            ? ControllerThreadsDesk(controller, ws.path, taskOf: (_) => null)
            : null,
      );

  AgentToolCall call(String action, {String? name, String? instruction}) =>
      AgentToolCall(
        tool: ToolType.threads,
        action: action,
        taskName: name,
        instruction: instruction,
      );

  test('the name maps both ways', () {
    expect(AgentToolCall.typeFromName('threads'), ToolType.threads);
    expect(AgentToolCall.nameOf(ToolType.threads), 'threads');
  });

  test('offered only to a project chat that asks for it', () {
    bool has(List<Map<String, dynamic>> c) =>
        c.any((t) => (t['function'] as Map)['name'] == 'threads');
    expect(
      has(AgentToolSchemas.forRun(CodeMapFeatures.shipped, sandbox: false)),
      isFalse,
    );
    expect(
      has(
        AgentToolSchemas.forRun(
          CodeMapFeatures.shipped,
          sandbox: false,
          threads: true,
        ),
      ),
      isTrue,
    );
  });

  test('list is a read, the rest change app state', () {
    expect(capabilityOfCall(call('list')), CapabilityClass.retrieval);
    expect(capabilityOfCall(call('open')), CapabilityClass.appStateMutation);
  });

  test('without a desk the tool refuses and says why', () async {
    final r = await executor(desk: false).execute(call('list'));
    expect(r.ok, isFalse);
    expect(r.output, contains('unattended'));
  });

  test('open, list, message after the round, accept', () async {
    final ex = executor();
    final opened = await ex.execute(
      call('open', name: 'Logo', instruction: 'Disegna il logo in SVG'),
    );
    expect(opened.ok, isTrue, reason: opened.output);
    expect(queued.single, contains('Obiettivo: Disegna il logo in SVG'));

    final listed = await ex.execute(call('list'));
    expect(listed.output, contains('«Logo» — lavora'));

    final busy = await ex.execute(
      call('message', name: 'Logo', instruction: 'più blu'),
    );
    expect(busy.ok, isFalse);
    expect(busy.output, contains('sta già lavorando'));

    final id = controller.current.of(ws.path).single.latestTaskId!;
    await controller.syncTasks([
      BackgroundTask(
        id: id,
        prompt: 'p',
        projectPath: ws.path,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: DateTime.now(),
      ),
    ]);
    final sent = await ex.execute(
      call('message', name: 'logo', instruction: 'più blu'),
    );
    expect(sent.ok, isTrue, reason: sent.output);
    expect(queued, hasLength(2));

    await controller.syncTasks([
      BackgroundTask(
        id: controller.current.of(ws.path).single.latestTaskId!,
        prompt: 'p',
        projectPath: ws.path,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: DateTime.now(),
      ),
    ]);
    final accepted = await ex.execute(call('accept', name: 'Logo'));
    expect(accepted.output, contains('fatto'));
    expect(
      threadStateOf(controller.current.of(ws.path).single),
      ThreadState.done,
    );
  });

  test('open needs a goal; an unknown thread lists the real ones', () async {
    final ex = executor();
    expect((await ex.execute(call('open', name: 'x'))).ok, isFalse);
    await ex.execute(call('open', name: 'Logo', instruction: 'g'));
    final r = await ex.execute(call('stop', name: 'nessuno'));
    expect(r.ok, isFalse);
    expect(r.output, contains('«Logo»'));
  });

  test('plan mode says what it would do and queues nothing', () async {
    final r = await executor(
      readOnly: true,
    ).execute(call('open', name: 'Logo', instruction: 'g'));
    expect(r.ok, isTrue);
    expect(r.output, startsWith('PLAN:'));
    expect(queued, isEmpty);
  });

  test('findThread: id, exact title, single prefix', () {
    final now = DateTime.utc(2026);
    ProjectThread t(String id, String title) => ProjectThread(
      id: id,
      projectPath: '/p',
      title: title,
      goal: '',
      createdAt: now,
      updatedAt: now,
    );
    final all = [
      t('th_a', 'Logo'),
      t('th_b', 'Logo animato'),
      t('th_c', 'Sito'),
    ];
    expect(findThread('th_b', all)?.id, 'th_b');
    expect(findThread('logo', all)?.id, 'th_a');
    expect(findThread('si', all)?.id, 'th_c');
    expect(findThread('lo', all), isNull);
  });
}
