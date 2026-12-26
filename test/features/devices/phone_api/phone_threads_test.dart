import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_threads.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = '/home/u/progetto';
const _other = '/home/u/altro';
const _fixtures = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

void main() {
  late Directory data;
  late List<String> queued;
  late List<String> cancelled;
  late List<BackgroundTask> tasks;
  late ProjectThreadsController controller;
  late PhoneThreads api;

  setUp(() {
    data = Directory.systemTemp.createTempSync('phone_threads_');
    queued = [];
    cancelled = [];
    tasks = [];
    controller = ProjectThreadsController(
      storeFor: (p) =>
          ProjectThreadsStore(() async => projectThreadsFileIn(data, p)),
      enqueue: (prompt, {required projectPath}) {
        queued.add(prompt);
        return 'bgtask:${queued.length}';
      },
    );
    api = PhoneThreads(
      controller: controller,
      tasks: () => tasks,
      cancel: cancelled.add,
    );
  });
  tearDown(() => data.deleteSync(recursive: true));

  BackgroundTask task(String id, TaskStatus status, {String? summary}) =>
      BackgroundTask(
        id: id,
        prompt: 'p',
        projectPath: _project,
        planMode: false,
        status: status,
        createdAt: DateTime.utc(2026, 12, 3),
        summary: summary,
      );

  test('list: state, rounds, summary and what the phone can do', () async {
    final t = await controller.open(
      projectPath: _project,
      title: 'Logo',
      goal: 'Disegna il logo',
    );
    tasks = [task('bgtask:1', TaskStatus.completed, summary: 'Fatto il logo')];

    final out = await api.list(_project);
    final rows = out['threads']! as List;
    expect(out['unreadable'], isFalse);
    expect(rows, hasLength(1));
    final row = rows.single as Map<String, Object?>;
    expect(row['id'], t.id);
    expect(row['title'], 'Logo');
    expect(row['state'], 'reviewReady');
    expect(row['rounds'], 1);
    expect(row['summary'], 'Fatto il logo');
    expect(row['canAccept'], isTrue);
    expect(row['canMessage'], isTrue);
    expect(row['canStop'], isTrue);
  });

  test('the iPhone fixtures have the fields the computer sends', () async {
    Map result(String name) =>
        ((jsonDecode(File('$_fixtures/$name.json').readAsStringSync())
                as Map)['message']
            as Map)['result'];
    final t = await controller.open(
      projectPath: _project,
      title: 'Logo',
      goal: 'Disegna il logo',
    );
    tasks = [task('bgtask:1', TaskStatus.completed, summary: 'Fatto')];
    // `canRunAgent` is added by the router, per device.
    final list = await api.list(_project);
    final wantedList = result('session_threads_list');
    expect([...list.keys, 'canRunAgent'], unorderedEquals(wantedList.keys));
    expect(
      ((list['threads']! as List).single as Map).keys,
      unorderedEquals((wantedList['threads'][0] as Map).keys),
    );

    final get = await api.get(_project, t.id);
    final wanted = result('session_threads_get')['thread'] as Map;
    final thread = get['thread']! as Map;
    expect(thread.keys, unorderedEquals(wanted.keys));
    expect(
      ((thread['rounds'] as List).single as Map).keys,
      unorderedEquals((wanted['rounds'][0] as Map).keys),
    );
  });

  test('a summary with a secret reaches the phone hidden', () async {
    await controller.open(projectPath: _project, title: 'A', goal: 'g');
    const secret = 'ghp_abcdefghijklmnopqrstuvwxyz0123456789';
    tasks = [task('bgtask:1', TaskStatus.completed, summary: 'token $secret')];
    final row = ((await api.list(_project))['threads']! as List).single as Map;
    expect(row['summary'], isNot(contains(secret)));
  });

  test('get: the rounds the queue still knows', () async {
    final t = await controller.open(
      projectPath: _project,
      title: 'A',
      goal: 'g',
    );
    tasks = [task('bgtask:1', TaskStatus.needsInput, summary: 'domanda')];
    await controller.syncTasks(tasks);
    await controller.message(t.id, 'usa il blu');
    tasks = [...tasks, task('bgtask:2', TaskStatus.running)];

    final thread = (await api.get(_project, t.id))['thread']! as Map;
    expect(thread['state'], 'working');
    expect(thread['canMessage'], isFalse);
    final rounds = thread['rounds']! as List;
    expect(rounds, [
      {'number': 1, 'status': 'needsInput', 'summary': 'domanda'},
      {'number': 2, 'status': 'running', 'summary': null},
    ]);
  });

  test('a thread of another project is not reachable', () async {
    final t = await controller.open(projectPath: _other, title: 'A', goal: 'g');
    await expectLater(
      api.get(_project, t.id),
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', 'badThread')),
    );
    await expectLater(
      api.get(_project, '../etc'),
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', 'badThread')),
    );
  });

  test('message queues a round; a working thread refuses', () async {
    final t = await controller.open(
      projectPath: _project,
      title: 'A',
      goal: 'g',
    );
    tasks = [task('bgtask:1', TaskStatus.running)];
    await expectLater(
      api.message(_project, t.id, 'altro'),
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', 'refused')),
    );
    tasks = [task('bgtask:1', TaskStatus.completed)];
    await controller.syncTasks(tasks);
    await api.message(_project, t.id, 'usa il blu');
    expect(queued.last, contains('usa il blu'));
  });

  test('stop cancels the running round; accept only after a round', () async {
    final t = await controller.open(
      projectPath: _project,
      title: 'A',
      goal: 'g',
    );
    tasks = [task('bgtask:1', TaskStatus.running)];
    await expectLater(
      api.resolve(_project, t.id, true),
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', 'refused')),
    );
    final out = await api.resolve(_project, t.id, false);
    expect(cancelled, ['bgtask:1']);
    expect((out['thread']! as Map)['canStop'], isFalse);
  });
}
