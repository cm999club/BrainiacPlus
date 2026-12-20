import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:brainiac_plus/core/heretic/heretic_journal.dart';
import 'package:brainiac_plus/features/settings/providers/heretic_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/heretic_fakes.dart';

String _fixture(String name) =>
    File('test/core/heretic/fixtures/$name').readAsStringSync();

void main() {
  const paths = HereticPaths('/h');
  final model = HereticModelRef.parse('/tmp/tinymodel')!;
  late FakeHereticLauncher launcher;
  late HereticController controller;

  void installed() {
    launcher.files[paths.binary] = '';
    launcher.files['${paths.venv}/lib/python3.13/site-packages/heretic_llm-2.1.0.dist-info/METADATA'] =
        '';
  }

  setUp(() {
    launcher = FakeHereticLauncher();
    controller = HereticController(
      launcher: launcher,
      paths: paths,
      stopGrace: const Duration(milliseconds: 50),
    );
  });
  tearDown(() => controller.dispose());

  test('sees the installed version, and none before', () async {
    await controller.refresh();
    expect(controller.state.installChecked, isTrue);
    expect(controller.state.installed, isFalse);
    installed();
    await controller.refresh();
    expect(controller.state.installedVersion, '2.1.0');
  });

  test(
    'installs in four steps with the system Python, then reads it',
    () async {
      launcher.files['/usr/bin/python3'] = '';
      for (var i = 0; i < 4; i++) {
        launcher.scripts.add((
          lines: ['step $i'],
          code: 0,
          effect: i == 3 ? installed : null,
          hold: null,
        ));
      }
      final out = await controller.install(torchIndex: 'https://x/rocm7.2');
      expect(out.kind, HereticOutcomeKind.installed);
      expect(launcher.started.map((s) => s.exe), [
        '/usr/bin/python3',
        paths.python,
        paths.python,
        paths.python,
      ]);
      expect(controller.state.installedVersion, '2.1.0');
      expect(launcher.files['${paths.root}/install.log'], contains('step 3'));
    },
  );

  test('without Python 3 it says so and runs nothing', () async {
    final out = await controller.install(torchIndex: null);
    expect(out.kind, HereticOutcomeKind.noPython);
    expect(launcher.started, isEmpty);
  });

  test('a failed install step stops there with its error', () async {
    launcher.files['/usr/bin/python3'] = '';
    launcher.scripts.add((lines: ['ok'], code: 0, effect: null, hold: null));
    launcher.scripts.add((
      lines: ['ERROR: No matching distribution found for torch'],
      code: 1,
      effect: null,
      hold: null,
    ));
    final out = await controller.install(torchIndex: null);
    expect(out.kind, HereticOutcomeKind.installFailed);
    expect(launcher.started, hasLength(2));
    expect(controller.state.busy, isFalse);
  });

  test(
    'a search: config, environment, progress, then the finished study',
    () async {
      installed();
      await controller.refresh(model: model);
      launcher.scripts.add((
        lines: _fixture('search.log').split('\n'),
        code: 1, // EOFError at the trial prompt: the search is over.
        effect: () => launcher.files[paths.journalFile(model)] = _fixture(
          'tiny_journal.jsonl',
        ),
        hold: null,
      ));
      final out = await controller.search(
        HereticRequest(model: model, trials: 6),
        resume: false,
      );
      expect(out.kind, HereticOutcomeKind.searchDone);
      final run = launcher.started.single;
      expect(run.exe, paths.binary);
      expect(run.cwd, paths.jobDir(model));
      expect(run.env!['HERETIC_CONFIG_FILE'], paths.configFile(model));
      expect(run.env!['NO_COLOR'], '1');
      expect(
        launcher.files[paths.configFile(model)],
        contains('checkpoint_action = "restart"'),
      );
      expect(controller.state.study!.finished, isTrue);
      expect(controller.state.progress.trial, 6);
      expect(
        launcher.files[paths.logFile(model)],
        contains('Running trial 6 of 6'),
      );
    },
  );

  test('a search that dies early reports its error', () async {
    installed();
    await controller.refresh(model: model);
    launcher.scripts.add((
      lines: ['Loading model x...', 'torch.OutOfMemoryError: out of memory'],
      code: 1,
      effect: null,
      hold: null,
    ));
    final out = await controller.search(
      HereticRequest(model: model),
      resume: false,
    );
    expect(out.kind, HereticOutcomeKind.searchFailed);
    expect(out.detail, 'torch.OutOfMemoryError: out of memory');
  });

  test('Ferma interrupts (SIGINT) and says the search can resume', () async {
    installed();
    await controller.refresh(model: model);
    final hold = Completer<void>();
    launcher.scripts.add((
      lines: ['Running trial 2 of 6...'],
      code: 0,
      effect: null,
      hold: hold,
    ));
    final running = controller.search(
      HereticRequest(model: model),
      resume: false,
    );
    await pumpEventQueue();
    expect(controller.state.activity, HereticActivity.searching);
    controller.stop();
    expect(launcher.last!.signals, 1);
    hold.complete();
    final out = await running;
    expect(out.kind, HereticOutcomeKind.searchStopped);
  });

  test(
    'save: chooses the trial in the journal, checks it, clears it',
    () async {
      installed();
      final journal = paths.journalFile(model);
      launcher.files[journal] = _fixture('tiny_journal.jsonl');
      await controller.refresh(model: model);
      launcher.scripts.add((
        lines: _fixture('export.log').split('\n'),
        code: 0,
        effect: () {
          // At the start Heretic reads the last settings: trial_index 0.
          final s = HereticStudy.parse(launcher.files[journal]!)!;
          expect(s.settingsJson, contains('"trial_index":0'));
          expect(s.settingsJson, contains('"model_action":"save"'));
        },
        hold: null,
      ));
      final out = await controller.save(0);
      expect(out.kind, HereticOutcomeKind.saved);
      expect(out.detail, '/tmp/hjob/out');
      expect(
        launcher.files[paths.configFile(model)],
        contains('checkpoint_action = "continue"'),
      );
      final after = HereticStudy.parse(launcher.files[journal]!)!;
      expect(after.settingsJson, contains('"trial_index":null'));
    },
  );

  test('save refuses a trial Heretic did not restore', () async {
    installed();
    launcher.files[paths.journalFile(model)] = _fixture('tiny_journal.jsonl');
    await controller.refresh(model: model);
    launcher.scripts.add((
      lines: _fixture(
        'export.log',
      ).replaceAll('from trial 5', 'from trial 2').split('\n'),
      code: 0,
      effect: null,
      hold: null,
    ));
    final out = await controller.save(0);
    expect(out.kind, HereticOutcomeKind.saveMismatch);
    expect(out.detail, '2');
  });

  test('save needs a finished search and a trial of its front', () async {
    installed();
    await controller.refresh(model: model);
    expect((await controller.save(0)).kind, HereticOutcomeKind.saveFailed);
    launcher.files[paths.journalFile(model)] = _fixture('tiny_journal.jsonl');
    await controller.refresh(model: model);
    expect((await controller.save(5)).kind, HereticOutcomeKind.saveFailed);
    expect(launcher.started, isEmpty);
  });

  test('a search running since a previous launch blocks a new one', () async {
    installed();
    launcher.files[paths.pidFile(model)] = '777\n';
    launcher.processes[777] = '/usr/bin/python3 ${paths.binary}';
    await controller.refresh(model: model);
    expect(controller.state.orphanPid, 777);
    final out = await controller.search(
      HereticRequest(model: model),
      resume: true,
    );
    expect(out.kind, HereticOutcomeKind.searchFailed);
    expect(launcher.started, isEmpty);
    await controller.stopOrphan();
    expect(launcher.interrupted, [777]);

    // A pid that is now another program is not Heretic.
    launcher.processes[777] = '/usr/bin/vim';
    await controller.refresh(model: model);
    expect(controller.state.orphanPid, isNull);
  });

  test('the pid is written while Heretic runs and cleared after', () async {
    installed();
    await controller.refresh(model: model);
    String? during;
    final hold = Completer<void>();
    launcher.scripts.add((lines: ['x'], code: 1, effect: null, hold: hold));
    final run = controller.search(HereticRequest(model: model), resume: false);
    await pumpEventQueue();
    during = launcher.files[paths.pidFile(model)];
    hold.complete();
    await run;
    expect(during, '4242\n');
    expect(launcher.files[paths.pidFile(model)], '');
  });
}
