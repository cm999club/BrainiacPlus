// ImageEngineController (spec 2026-11-23-image-engine-deck, §8.2) on a fake
// door and a fake port: no docker process and no ComfyUI, and every wait is
// 200 ms long in steps of 5 ms.
import 'dart:async';

import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_probes_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'images_fakes.dart';

/// Reads nothing from the prefs and writes nothing to them.
class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// The settings, fixed: nothing read from or written to the prefs.
class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

const _busy = 'ComfyUI: c\'è già un\'azione in corso (Avvio…).';
const _trial = 'C\'è una prova in corso: fermala prima.';

void main() {
  /// How many times the controller said ComfyUI changed.
  var changed = 0;
  setUp(() => changed = 0);

  /// A controller on the fakes: our container running unless [docker] says
  /// otherwise, ComfyUI silent unless [answers] says otherwise, `/free`
  /// taken, no trial unless [trial] says so; its waits are 200 ms long in
  /// steps of 5 ms.
  ImageEngineController controller({
    FakeComfyContainerControl? docker,
    Future<bool> Function()? answers,
    Future<bool> Function()? freeVram,
    bool Function()? trial,
  }) {
    final c = ImageEngineController(
      docker: docker ?? FakeComfyContainerControl(lookup: ourComfyContainer()),
      answers: answers ?? () async => false,
      freeVram: freeVram ?? () async => true,
      trialRunning: trial ?? () => false,
      onChanged: () => changed++,
      startTimeout: const Duration(milliseconds: 200),
      stopTimeout: const Duration(milliseconds: 200),
      poll: const Duration(milliseconds: 5),
    );
    addTearDown(c.dispose);
    return c;
  }

  group('one action at a time', () {
    test(
      'a second stop() during start() is refused and reaches no door',
      () async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
          ..holds['start'] = Completer();
        var frees = 0;
        final c = controller(
          docker: docker,
          answers: () async => true,
          freeVram: () async {
            frees++;
            return true;
          },
        );
        final starting = c.start();
        await pumpEventQueue();
        expect(c.state.activity, ComfyActivity.starting);
        final second = await c.stop();
        expect((second.ok, second.message), (false, _busy));
        for (final act in [c.start, c.restart, c.freeVram, c.repairGguf]) {
          expect((await act()).message, _busy);
        }
        expect(docker.calls, ['start']);
        expect(frees, 0);
        // The refusals are answers, not the action's outcome.
        expect(c.state.activity, ComfyActivity.starting);
        expect(c.state.last, isNull);
        docker.holds['start']!.complete((ok: true, message: 'comfyui'));
        expect((await starting).message, 'ComfyUI acceso.');
        expect(docker.calls, ['start']);
      },
    );

    test('the activity is set before the first await: two calls in one '
        'frame cannot both pass', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..holds['stop'] = Completer();
      final c = controller(docker: docker);
      final first = c.stop();
      expect(c.state.activity, ComfyActivity.stopping);
      expect(
        (await c.stop()).message,
        'ComfyUI: c\'è già un\'azione in corso (Arresto…).',
      );
      docker.lookup = ourComfyContainer(running: false);
      docker.holds['stop']!.complete((ok: true, message: 'comfyui'));
      await first;
      expect(docker.calls.where((v) => v == 'stop'), hasLength(1));
    });
  });

  group('Avvia', () {
    test('waits until ComfyUI answers: «ComfyUI acceso.»', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      var asked = 0;
      final c = controller(docker: docker, answers: () async => ++asked >= 3);
      final starting = c.start();
      await pumpEventQueue();
      expect(c.state.activity, ComfyActivity.starting);
      final outcome = await starting;
      expect((outcome.ok, outcome.message), (true, 'ComfyUI acceso.'));
      expect(asked, 3);
      // Docker is asked only while the port is silent.
      expect(docker.calls, ['start', 'inspect', 'inspect']);
      expect(c.state.activity, isNull);
      expect(c.state.last?.message, 'ComfyUI acceso.');
      expect(changed, 1);
    });

    test(
      'a container that stops during the wait ends it with its code',
      () async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
          ..lookups.addAll([
            ourComfyContainer(),
            ourComfyContainer(running: false, exitCode: 1),
          ]);
        final outcome = await controller(docker: docker).start();
        expect(
          (outcome.ok, outcome.message),
          (
            false,
            'ComfyUI si è fermato durante l\'avvio (codice 1): guarda il log.',
          ),
        );
        expect(docker.calls, ['start', 'inspect', 'inspect']);
      },
    );

    // Review control-2: with `restart: unless-stopped`, a ComfyUI that
    // dies at its start never reads as exited: Docker restarts it.
    test('a container Docker restarts during the wait ends it with its '
        'code', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..lookups.addAll([
          ourComfyContainer(restartCount: 0),
          ourComfyContainer(restarting: true, exitCode: 1, restartCount: 0),
        ]);
      final outcome = await controller(docker: docker).start();
      expect(
        (outcome.ok, outcome.message),
        (
          false,
          'ComfyUI si è fermato durante l\'avvio (codice 1): guarda il log.',
        ),
      );
      expect(docker.calls, ['start', 'inspect', 'inspect']);
    });

    test('restarted by Docker between two looks: its restarts grew, and the '
        'wait ends', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..lookups.addAll([
          ourComfyContainer(restartCount: 0),
          ourComfyContainer(restartCount: 1),
        ]);
      final outcome = await controller(docker: docker).start();
      expect(
        (outcome.ok, outcome.message),
        (false, 'ComfyUI si è fermato durante l\'avvio: guarda il log.'),
      );
      expect(docker.calls, ['start', 'inspect', 'inspect']);
    });

    test('a ComfyUI that never answers ends at the cap', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final watch = Stopwatch()..start();
      final outcome = await controller(docker: docker).start();
      expect(
        (outcome.ok, outcome.message),
        (false, 'ComfyUI non risponde dopo 10 minuti: guarda il log.'),
      );
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 150)),
      );
      expect(docker.calls.where((v) => v == 'start'), hasLength(1));
    });

    test('a start the door refuses says why and waits for nothing', () async {
      const why =
          'Il container comfyui non viene da ~/ai/compose/comfy.yml: la app '
          'non lo comanda.';
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..answers['start'] = (ok: false, message: why);
      var asked = 0;
      final outcome = await controller(
        docker: docker,
        answers: () async {
          asked++;
          return false;
        },
      ).start();
      expect((outcome.ok, outcome.message), (false, why));
      expect(docker.calls, ['start']);
      expect(asked, 0);
      expect(changed, 1);
    });
  });

  group('Ferma', () {
    test('waits until the container stops and the port falls silent: '
        '«ComfyUI fermato.»', () async {
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      )..lookups.addAll([ourComfyContainer(), ourComfyContainer()]);
      var asked = 0;
      final c = controller(docker: docker, answers: () async => ++asked < 2);
      final stopping = c.stop();
      await pumpEventQueue();
      expect(c.state.activity, ComfyActivity.stopping);
      final outcome = await stopping;
      expect((outcome.ok, outcome.message), (true, 'ComfyUI fermato.'));
      // Twice running, then stopped with the port still answering once.
      expect(docker.calls, [
        'stop',
        'inspect',
        'inspect',
        'inspect',
        'inspect',
      ]);
      expect(asked, 2);
      expect(changed, 1);
    });

    test('a container that does not stop ends at the cap', () async {
      final outcome = await controller().stop();
      expect(
        (outcome.ok, outcome.message),
        (false, 'ComfyUI non si è fermato entro un minuto: guarda il log.'),
      );
    });

    test(
      'a stopped container whose port still answers ends at the cap too',
      () async {
        final docker = FakeComfyContainerControl(
          lookup: ourComfyContainer(running: false),
        );
        final outcome = await controller(
          docker: docker,
          answers: () async => true,
        ).stop();
        expect(
          outcome.message,
          'ComfyUI non si è fermato entro un minuto: guarda il log.',
        );
      },
    );

    test('a stop the door refuses says why and waits for nothing', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..answers['stop'] = (
          ok: false,
          message: 'Docker non risponde: permesso negato',
        );
      final outcome = await controller(docker: docker).stop();
      expect(
        (outcome.ok, outcome.message),
        (false, 'Docker non risponde: permesso negato'),
      );
      expect(docker.calls, ['stop']);
    });
  });

  group('Riavvia', () {
    test(
      'the door sees a stop, the wait, then a start: never a restart',
      () async {
        final docker = FakeComfyContainerControl(
          lookup: ourComfyContainer(running: false),
        )..lookups.addAll([ourComfyContainer(), ourComfyContainer()]);
        // ComfyUI answers once the door has started it again.
        final c = controller(
          docker: docker,
          answers: () async => docker.calls.contains('start'),
        );
        final restarting = c.restart();
        await pumpEventQueue();
        expect(c.state.activity, ComfyActivity.restarting);
        final outcome = await restarting;
        expect((outcome.ok, outcome.message), (true, 'ComfyUI riavviato.'));
        // No start while the container ran: it comes after the inspect that
        // saw it stopped.
        expect(docker.calls, [
          'stop',
          'inspect',
          'inspect',
          'inspect',
          'start',
        ]);
        expect(docker.calls, isNot(contains('restart')));
        expect(changed, 1);
      },
    );

    test('a stop that does not settle: no start', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final outcome = await controller(docker: docker).restart();
      expect(
        (outcome.ok, outcome.message),
        (
          false,
          'ComfyUI non si è fermato entro un minuto: non lo riavvio. Guarda il '
              'log.',
        ),
      );
      expect(docker.calls.first, 'stop');
      expect(docker.calls, isNot(contains('start')));
    });

    test('a stop the door refuses: no wait and no start', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..answers['stop'] = (ok: false, message: 'Docker non è installato');
      final outcome = await controller(docker: docker).restart();
      expect((outcome.ok, outcome.message), (false, 'Docker non è installato'));
      expect(docker.calls, ['stop']);
    });

    test('a start that the container does not survive says its code', () async {
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false, exitCode: 137),
      )..lookups.add(ourComfyContainer(running: false, exitCode: 0));
      final outcome = await controller(docker: docker).restart();
      expect(
        outcome.message,
        'ComfyUI si è fermato durante l\'avvio (codice 137): guarda il log.',
      );
      expect(docker.calls, ['stop', 'inspect', 'start', 'inspect']);
    });
  });

  group('during a trial', () {
    test('Ferma and Riavvia are refused before any door', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = controller(docker: docker, trial: () => true);
      for (final act in [c.stop, c.restart]) {
        final outcome = await act();
        expect((outcome.ok, outcome.message), (false, _trial));
        expect(c.state.last?.message, _trial);
        expect(c.state.activity, isNull);
      }
      expect(docker.calls, isEmpty);
      expect(changed, 0);
    });
  });

  group('Libera la VRAM', () {
    test('taken: «VRAM liberata.»; refused: ComfyUI does not answer', () async {
      var frees = 0;
      final c = controller(
        freeVram: () async {
          frees++;
          return frees == 1;
        },
      );
      final freeing = c.freeVram();
      expect(c.state.activity, ComfyActivity.freeing);
      final freed = await freeing;
      expect((freed.ok, freed.message), (true, 'VRAM liberata.'));
      final refused = await c.freeVram();
      expect(
        (refused.ok, refused.message),
        (false, 'ComfyUI non ha liberato la VRAM: non risponde.'),
      );
      expect(frees, 2);
      expect(changed, 2);
    });
  });

  group('the ComfyUI-GGUF repair', () {
    test('ok says to restart; a failure says what the door said', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = controller(docker: docker);
      final repairing = c.repairGguf();
      expect(c.state.activity, ComfyActivity.repairing);
      final ok = await repairing;
      expect(
        (ok.ok, ok.message),
        (
          true,
          'Dipendenze di ComfyUI-GGUF installate: riavvia ComfyUI per '
              'caricarle.',
        ),
      );
      docker.answers['repairGguf'] = (
        ok: false,
        message: 'ERROR: No matching distribution found for gguf>=0.13.0',
      );
      final failed = await c.repairGguf();
      expect(
        (failed.ok, failed.message),
        (false, 'ERROR: No matching distribution found for gguf>=0.13.0'),
      );
      expect(docker.calls, ['repairGguf', 'repairGguf']);
    });

    test('shows only the last lines of pip, each cut', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..answers['repairGguf'] = (
          ok: false,
          message: [
            for (var i = 1; i <= 300; i++) 'line $i ${'x' * 400}',
          ].join('\n'),
        );
      final c = controller(docker: docker);
      final lines = (await c.repairGguf()).message.split('\n');
      expect(lines, hasLength(6));
      expect(lines.first, startsWith('line 295 '));
      expect(lines.last, startsWith('line 300 '));
      expect(lines.every((l) => l.length <= 160), isTrue);
    });
  });

  group('since', () {
    test('set when an action starts, cleared with it', () async {
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      )..holds['stop'] = Completer();
      final c = controller(docker: docker);
      expect(c.state.since, isNull);
      final before = DateTime.now();
      final stopping = c.stop();
      final since = c.state.since;
      expect(since, isNotNull);
      expect(since!.isBefore(before), isFalse);
      expect(since.isAfter(DateTime.now()), isFalse);
      await pumpEventQueue();
      expect(c.state.since, since);
      docker.holds['stop']!.complete((ok: true, message: 'comfyui'));
      expect((await stopping).ok, isTrue);
      expect(c.state.since, isNull);
      expect(c.state.activity, isNull);
    });
  });

  group('the other ways out', () {
    test(
      'a door that throws: the outcome says so, and the lock is let go',
      () async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
          ..holds['stop'] = Completer();
        final c = controller(docker: docker);
        final stopping = c.stop();
        await pumpEventQueue();
        docker.holds['stop']!.completeError(StateError('docker sparito'));
        final outcome = await stopping;
        expect(outcome.ok, isFalse);
        expect(outcome.message, startsWith('ComfyUI: '));
        expect(outcome.message, contains('docker sparito'));
        expect(c.state.activity, isNull);
        expect(c.state.since, isNull);
        expect(c.state.last?.ok, isFalse);
        expect(changed, 1);
      },
    );

    test(
      'a door that refuses with nothing to say still says something',
      () async {
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
          ..answers['start'] = (ok: false, message: '  ')
          ..answers['stop'] = (ok: false, message: '')
          ..answers['repairGguf'] = (ok: false, message: '\n');
        final c = controller(docker: docker);
        expect((await c.start()).message, 'Docker non ha avviato ComfyUI.');
        expect((await c.stop()).message, 'Docker non ha fermato ComfyUI.');
        expect(
          (await c.repairGguf()).message,
          'Docker non ha installato le dipendenze di ComfyUI-GGUF.',
        );
      },
    );

    test('an action that ends after the controller is gone writes nothing '
        'and asks nothing more', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer())
        ..holds['start'] = Completer();
      var asked = 0;
      final c = ImageEngineController(
        docker: docker,
        answers: () async {
          asked++;
          return false;
        },
        freeVram: () async => true,
        trialRunning: () => false,
        onChanged: () => changed++,
      );
      final starting = c.start();
      await pumpEventQueue();
      c.dispose();
      docker.holds['start']!.complete((ok: true, message: 'comfyui'));
      final outcome = await starting;
      expect(
        (outcome.ok, outcome.message),
        (false, 'Il controllo di ComfyUI non è più attivo.'),
      );
      expect(asked, 0);
      expect(docker.calls, ['start']);
      expect(changed, 0);
      expect(
        (await c.stop()).message,
        'Il controllo di ComfyUI non è più attivo.',
      );
      expect(docker.calls, ['start']);
    });
  });

  group('imageEngineControllerProvider', () {
    test('wired to the overridable door and port; the address is read at '
        'each call, and a new one keeps the same controller', () async {
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final asked = <String>[];
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(_comfyui)),
          ...imageFakes(
            docker: docker,
            comfy: (endpoint) {
              asked.add(endpoint);
              return fakeComfyClient(
                endpoint,
                get: (url, timeout) async => const ComfyHttpReply(200, '{}'),
                post: (url, body, timeout) async =>
                    const ComfyHttpReply(200, ''),
              );
            },
          ),
        ],
      );
      addTearDown(c.dispose);
      final controller = c.read(imageEngineControllerProvider.notifier);
      expect((await controller.start()).message, 'ComfyUI acceso.');
      expect(docker.calls, ['start']);
      expect(asked, ['http://127.0.0.1:8188']);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(_comfyui.copyWith(imageEndpoint: 'http://[::1]:8189'));
      expect((await controller.freeVram()).message, 'VRAM liberata.');
      expect(asked.last, 'http://[::1]:8189');
      expect(
        identical(c.read(imageEngineControllerProvider.notifier), controller),
        isTrue,
      );
    });

    test('a trial is asked at each call', () async {
      var trial = true;
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      );
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(_comfyui)),
          ...imageFakes(docker: docker),
          imageTrialRunningProvider.overrideWithValue(() => trial),
        ],
      );
      addTearDown(c.dispose);
      final controller = c.read(imageEngineControllerProvider.notifier);
      expect((await controller.stop()).message, _trial);
      expect(docker.calls, isEmpty);
      trial = false;
      expect((await controller.stop()).message, 'ComfyUI fermato.');
      expect(docker.calls.first, 'stop');
    });

    test('an action reads ComfyUI, its loaders and the GPU again, only where '
        'someone reads them', () async {
      const at8188 = 'http://127.0.0.1:8188';
      var lives = 0, stats = 0, loaders = 0, gpus = 0, vram = 0, procs = 0;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(_comfyui)),
          comfyContainerControlProvider.overrideWithValue(
            FakeComfyContainerControl(lookup: ourComfyContainer()),
          ),
          comfyClientProvider.overrideWithValue(
            (endpoint) => fakeComfyClient(
              endpoint,
              post: (url, body, timeout) async => const ComfyHttpReply(200, ''),
            ),
          ),
          comfyLiveProvider.overrideWith((ref) {
            lives++;
            return Stream.value(const ComfyLive(answers: true));
          }),
          comfyStatsProvider.overrideWith((ref, endpoint) async {
            stats++;
            return null;
          }),
          comfyLoadersProvider.overrideWith((ref, endpoint) async {
            loaders++;
            return null;
          }),
          gpuNowProvider.overrideWith((ref) {
            gpus++;
            return null;
          }),
          gpuVramNowProvider.overrideWith((ref) async {
            vram++;
            return null;
          }),
          gpuProcessesProvider.overrideWith((ref) async {
            procs++;
            return const <GpuProcessUsage>[];
          }),
        ],
      );
      addTearDown(c.dispose);
      // Read: the probe, the stats and loaders at the saved address, the GPU
      // and its VRAM. Nobody reads the GPU's processes.
      c.listen(comfyLiveProvider, (_, _) {});
      c.listen(comfyStatsProvider(at8188), (_, _) {});
      c.listen(comfyLoadersProvider(at8188), (_, _) {});
      c.listen(gpuNowProvider, (_, _) {});
      c.listen(gpuVramNowProvider, (_, _) {});
      Future<void> readAll() async {
        await c.read(comfyLiveProvider.future);
        await c.read(comfyStatsProvider(at8188).future);
        await c.read(comfyLoadersProvider(at8188).future);
        await c.read(gpuVramNowProvider.future);
        c.read(gpuNowProvider);
      }

      await readAll();
      expect((lives, stats, loaders, gpus, vram, procs), (1, 1, 1, 1, 1, 0));
      expect(
        (await c.read(imageEngineControllerProvider.notifier).freeVram()).ok,
        isTrue,
      );
      await readAll();
      expect((lives, stats, loaders, gpus, vram, procs), (2, 2, 2, 2, 2, 0));
      expect(c.exists(gpuProcessesProvider), isFalse);
    });

    test('a refusal that reached no door reads nothing again', () async {
      var lives = 0;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(_comfyui)),
          ...imageFakes(),
          imageTrialRunningProvider.overrideWithValue(() => true),
        ],
      );
      addTearDown(c.dispose);
      // imageFakes' probe, counted through a listener.
      c.listen(comfyLiveProvider, (_, _) => lives++, fireImmediately: true);
      await c.read(comfyLiveProvider.future);
      final before = lives;
      expect(
        (await c.read(imageEngineControllerProvider.notifier).stop()).message,
        _trial,
      );
      await pumpEventQueue();
      expect(lives, before);
    });

    test('waits ten minutes for a start and a minute for a stop, looking '
        'every two seconds; no trial until one runs', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(imageEngineTimingProvider), (
        start: const Duration(minutes: 10),
        stop: const Duration(seconds: 60),
        poll: const Duration(seconds: 2),
      ));
      expect(c.read(imageTrialRunningProvider)(), isFalse);
    });
  });
}
