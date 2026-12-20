import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'control_center_fixtures.dart';

void main() {
  test('a pulse survives the trip between the two engines', () {
    final sent = busyPulse();
    // The channel's codec keeps maps and lists but not their types.
    final back = ControlPulse.fromJson(jsonDecode(jsonEncode(sent.toJson())));

    expect(back.language, 'it');
    expect(back.engine, 'Qwen');
    expect(back.model, 'qwen3.8-27b');
    expect(back.speed, 41.4);
    expect(back.vital('gpu')!.percent, 91);
    expect(back.vital('gpu')!.facts, sent.vital('gpu')!.facts);
    expect(
      [for (final p in back.vital('gpu')!.pools) p.label],
      ['VRAM', 'Prestito'],
    );
    expect(back.vital('gpu')!.pools.last.slow, isTrue);
    expect(back.vital('gpu')!.pools.first.usedOf, '21,4 GB / 32 GB');
    expect(back.vital('cpu')!.series, sent.vital('cpu')!.series);
    expect(back.vital('memory')!.fills, isTrue);
    expect(
      [for (final t in back.tasks) t.id],
      ['bgtask:3', 'bgtask:1', 'bgtask:2', 'bgtask:0'],
    );
    expect(back.tasks[1].startedAt, sent.tasks[1].startedAt);
    expect(back.tasks[1].detail, sent.tasks[1].detail);
    expect(back.work.single.label, 'Risposta della chat');
    expect(back.phones, ['Pixel di Salvo']);
    expect(back.clients, ['Claude Code']);
  });

  test('what cannot be read is left out, never thrown', () {
    expect(ControlPulse.fromJson(null).tasks, isEmpty);
    expect(ControlPulse.fromJson('pulse').vitals, isEmpty);

    final pulse = ControlPulse.fromJson({
      'engine': 7,
      'speed': 'fast',
      'vitals': [
        {'percent': 3},
        'cpu',
        {
          'part': 'cpu',
          'percent': double.nan,
          'series': [1, 'x', 2.5],
        },
      ],
      'tasks': [
        {'title': 'senza id'},
        {'id': 'bgtask:9', 'status': 'running', 'steps': '4'},
        42,
      ],
      'work': [
        {'state': 'in corso'},
      ],
      'phones': ['', 3, 'Pixel'],
    });

    expect(pulse.engine, '');
    expect(pulse.speed, isNull);
    // A NaN would draw an arc to nowhere: the part reads as not there.
    expect(pulse.vitals.single.percent, isNull);
    expect(pulse.vitals.single.series, [1, 2.5]);
    // A row without an id has a «Ferma» that stops nothing.
    expect(pulse.tasks.single.id, 'bgtask:9');
    expect(pulse.tasks.single.steps, 0);
    expect(pulse.work, isEmpty);
    expect(pulse.phones, ['Pixel']);
  });

  test('busyCount counts what a quit would cut', () {
    // Running and queued and the chat; the one waiting for an answer and
    // the finished one are not cut by a quit.
    expect(busyPulse().busyCount, 3);
    expect(quietPulse().busyCount, 0);
  });

  test('the projects of the open tasks, the one at work first', () {
    final projects = controlProjectsOf(busyPulse().tasks);

    expect([for (final p in projects) p.name], ['rete7', 'cm999club-site']);
    expect(projects.first.running, 1);
    expect(projects.first.queued, 1);
    expect(projects.first.total, 2);
    expect(projects.last.needsInput, 1);
    // The finished task's project is not «at work».
    expect(projects.any((p) => p.name == 'BrainiacPlus'), isFalse);
  });

  test('a task of the global sandbox names no project', () {
    expect(
      controlProjectsOf(const [
        ControlTask(id: 'a', title: 'x', status: 'running'),
        ControlTask(id: 'b', title: 'y', status: 'running', projectPath: ''),
      ]),
      isEmpty,
    );
  });

  test('the window is the card plus its margin', () {
    expect(
      kControlCenterWindowSize.width,
      kControlCenterCardSize.width + 2 * kControlCenterMargin,
    );
    expect(
      kControlCenterWindowSize.height,
      kControlCenterCardSize.height + 2 * kControlCenterMargin,
    );
  });
}
