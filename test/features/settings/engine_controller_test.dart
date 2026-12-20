import 'dart:async';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/engine_control_fakes.dart';

void main() {
  /// How many times the controller said the engines changed.
  var changed = 0;
  setUp(() => changed = 0);

  /// A controller on the fakes: its probe answers nothing unless one is
  /// given, and its waits are 200 ms long in steps of 5 ms.
  EngineController controller({
    FakeEngineControl? control,
    FakeOllamaServiceControl? ollama,
    FakeEngineProcesses? processes,
    EngineProbe? probe,
  }) {
    final c = EngineController(
      control: control ?? FakeEngineControl(),
      ollama: ollama ?? FakeOllamaServiceControl(),
      processes: processes ?? FakeEngineProcesses(),
      probe: probe ?? EngineProbe(getJson: (_) async => null),
      onEnginesChanged: () => changed++,
      settleTimeout: const Duration(milliseconds: 200),
      settlePoll: const Duration(milliseconds: 5),
    );
    addTearDown(c.dispose);
    return c;
  }

  group('EngineController', () {
    test(
      'a start shows «Avvio…» until the script answers, then its outcome',
      () async {
        final control = FakeEngineControl()..holds['start ds4'] = Completer();
        final c = controller(control: control);
        final started = c.start(LocalAiBackend.ds4);
        await pumpEventQueue();
        expect(c.state.activityOf(LocalAiBackend.ds4), EngineActivity.starting);
        control.holds['start ds4']!.complete((
          ok: true,
          message: 'DS4 avviato.',
        ));
        expect((await started).message, 'DS4 avviato.');
        expect(c.state.activityOf(LocalAiBackend.ds4), isNull);
        expect(c.state.lastOf(LocalAiBackend.ds4)?.message, 'DS4 avviato.');
        expect(changed, 1);
      },
    );
    test('a second stop of DS4 while one runs never reaches ds4ctl', () async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      final c = controller(control: control);
      final first = c.stop(LocalAiBackend.ds4);
      final second = await c.stop(LocalAiBackend.ds4);
      expect(
        (second.ok, second.message),
        (false, 'DS4: c\'è già un\'azione in corso (Arresto…).'),
      );
      control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
      await first;
      expect(control.calls, ['stop ds4']);
    });
    // Review focus 2.
    test(
      'a stop that leaves DS4 saving its cache keeps «Arresto…»: a second stop never reaches ds4ctl',
      () async {
        final control = FakeEngineControl()
          ..answers['stop ds4'] = (
            ok: false,
            message:
                'ds4-server: ancora in chiusura dopo 60 s (scrive la cache); un altro stop lo chiude subito',
          );
        final c = controller(
          control: control,
          processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}),
        );
        final first = c.stop(LocalAiBackend.ds4);
        await pumpEventQueue();
        expect(c.state.activityOf(LocalAiBackend.ds4), EngineActivity.stopping);
        expect(
          (await c.stop(LocalAiBackend.ds4)).message,
          'DS4: c\'è già un\'azione in corso (Arresto…).',
        );
        final outcome = await first;
        expect(
          (outcome.ok, outcome.message),
          (
            false,
            'DS4 non si è ancora fermato dopo un minuto: sta salvando la cache. '
                'Aspetta che esca: un secondo arresto la perderebbe.',
          ),
        );
        expect(control.calls, ['stop ds4']);
      },
    );
    test(
      'a stop whose script gave up, with DS4 gone during the wait: stopped',
      () async {
        final control = FakeEngineControl()
          ..answers['stop ds4'] = (
            ok: false,
            message:
                'ds4-server: ancora in chiusura dopo 60 s (scrive la cache); un altro stop lo chiude subito',
          );
        final outcome = await controller(
          control: control,
          processes: FakeEngineProcesses(
            running: {LocalAiBackend.ds4},
            goneAfterScans: 2,
          ),
        ).stop(LocalAiBackend.ds4);
        expect((outcome.ok, outcome.message), (true, 'DS4 fermato.'));
      },
    );
    test(
      'a restart waits for the process to go and the port to fall silent',
      () async {
        final control = FakeEngineControl();
        final processes = FakeEngineProcesses(
          running: {LocalAiBackend.llamacpp},
          goneAfterScans: 3,
        );
        var portAsked = 0;
        final probe = EngineProbe(
          getJson: (u) async => u.port == 8081 && ++portAsked < 3
              ? <String, Object?>{'data': []}
              : null,
        );
        final c = controller(
          control: control,
          processes: processes,
          probe: probe,
        );
        final restart = c.restart(LocalAiBackend.llamacpp);
        await pumpEventQueue();
        expect(
          c.state.activityOf(LocalAiBackend.llamacpp),
          EngineActivity.restarting,
        );
        expect((await restart).ok, isTrue);
        expect(control.calls, ['stop llamacpp', 'start llamacpp']);
        expect(processes.scans, greaterThanOrEqualTo(4));
        expect(portAsked, greaterThanOrEqualTo(3));
      },
    );
    test('a restart whose wait runs out says so and never starts', () async {
      final control = FakeEngineControl();
      final c = controller(
        control: control,
        processes: FakeEngineProcesses(running: {LocalAiBackend.llamacpp}),
      );
      final outcome = await c.restart(LocalAiBackend.llamacpp);
      expect(
        (outcome.ok, outcome.message),
        (
          false,
          'Qwen non si è fermato entro un minuto: non lo riavvio. Guarda il log.',
        ),
      );
      expect(control.calls, ['stop llamacpp']);
    });
    test('a restart ends at a stop that failed', () async {
      final control = FakeEngineControl()
        ..answers['stop ds4'] = (
          ok: false,
          message: 'ds4ctl stop è uscito con codice 1.',
        );
      final outcome = await controller(
        control: control,
      ).restart(LocalAiBackend.ds4);
      expect(outcome.message, 'ds4ctl stop è uscito con codice 1.');
      expect(control.calls, ['stop ds4']);
    });
    test(
      'a restart of Qwen while DS4 holds the GPU is refused before Qwen stops',
      () async {
        final control = FakeEngineControl();
        final outcome = await controller(
          control: control,
          processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}),
          // DS4 answers: it is up, and stopping it is the way.
          probe: EngineProbe(
            getJson: (u) async =>
                u.port == 8000 ? <String, Object?>{'data': []} : null,
          ),
        ).restart(LocalAiBackend.llamacpp);
        expect(
          outcome.message,
          'Qwen non parte: DS4 tiene la GPU. Prima fermalo.',
        );
        expect(control.calls, isEmpty);
      },
    );
    // Review F2: a DS4 alive with its port closed is leaving or loading,
    // and a second stop from a terminal would lose its cache.
    test(
      'Qwen does not start while DS4 holds the GPU with its port closed: wait, do not stop it again',
      () async {
        final control = FakeEngineControl();
        final c = controller(
          control: control,
          processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}),
        );
        expect(
          (await c.start(LocalAiBackend.llamacpp)).message,
          'Qwen non parte: DS4 tiene ancora la GPU: sta uscendo o caricando '
          'il modello. Aspetta che finisca: se sta uscendo salva la cache, e '
          'un secondo arresto la perderebbe.',
        );
        expect(control.calls, isEmpty);
      },
    );
    test('DS4 does not start while Qwen is starting: wait for it', () async {
      final control = FakeEngineControl()
        ..holds['start llamacpp'] = Completer();
      final c = controller(control: control);
      unawaited(c.start(LocalAiBackend.llamacpp));
      await pumpEventQueue();
      expect(
        (await c.start(LocalAiBackend.ds4)).message,
        'DS4 non parte: Qwen si sta avviando e tiene la GPU. Aspetta che '
        'finisca, poi fermalo.',
      );
      expect(control.calls, ['start llamacpp']);
    });
    // Review F2.
    test(
      '«Ferma DS4» held, «Avvia Qwen» says to wait: never to stop it again',
      () async {
        final control = FakeEngineControl()..holds['stop ds4'] = Completer();
        final c = controller(control: control);
        unawaited(c.stop(LocalAiBackend.ds4));
        await pumpEventQueue();
        final refused = await c.start(LocalAiBackend.llamacpp);
        expect(
          refused.message,
          'Qwen non parte: DS4 si sta fermando e tiene ancora la GPU. Aspetta '
          'che finisca: salva la cache, e un secondo arresto la perderebbe.',
        );
        expect(refused.message, isNot(contains('Prima fermalo')));
        control.holds['stop ds4']!.complete((ok: true, message: 'Fatto.'));
        await pumpEventQueue();
        expect(control.calls, ['stop ds4']);
      },
    );
    test(
      'a restart of DS4 whose wait runs out with DS4 still alive warns about its cache',
      () async {
        final control = FakeEngineControl();
        final outcome = await controller(
          control: control,
          processes: FakeEngineProcesses(running: {LocalAiBackend.ds4}),
        ).restart(LocalAiBackend.ds4);
        expect(
          (outcome.ok, outcome.message),
          (
            false,
            'DS4 non si è ancora fermato dopo un minuto: sta salvando la '
                'cache, e non lo riavvio. Aspetta che esca, poi avvialo: un '
                'secondo arresto la perderebbe.',
          ),
        );
        expect(control.calls, ['stop ds4']);
      },
    );
    test(
      'Ollama goes to its service; a closed password dialog is not an error',
      () async {
        final ollama = FakeOllamaServiceControl()
          ..answer = const PackageActionResult(
            ok: false,
            cancelled: true,
            message: 'Autenticazione annullata: non ho fatto niente.',
          );
        final c = controller(ollama: ollama);
        expect((await c.stop(LocalAiBackend.ollama)).cancelled, isTrue);
        await c.restart(LocalAiBackend.ollama);
        expect(ollama.verbs, ['stop', 'restart']);
      },
    );
    // Review: the unit can be loaded while another Ollama (a container, an
    // `ollama serve`) holds 11434; systemctl's exit 0 said «fermato» over
    // it, and a restart looped on the port taken.
    group('Ollama, checked against its port', () {
      EngineProbe ollamaAnswers(bool Function() up) => EngineProbe(
        getJson: (u) async =>
            u.port == 11434 && up() ? <String, Object?>{'data': []} : null,
      );

      test('another Ollama answers while ollama.service is fermo: Ferma and '
          'Riavvia refused, no password asked', () async {
        final ollama = FakeOllamaServiceControl()
          ..state = (active: 'inactive', result: 'success');
        final c = controller(ollama: ollama, probe: ollamaAnswers(() => true));
        for (final act in [c.stop, c.restart]) {
          final outcome = await act(LocalAiBackend.ollama);
          expect(
            (outcome.ok, outcome.message),
            (false, OllamaServiceControl.notTheServiceNote),
          );
        }
        expect(ollama.verbs, isEmpty);
        expect(changed, 0);
      });

      test(
        'a stop said done with the port still answering is not «fermato»',
        () async {
          final ollama = FakeOllamaServiceControl()
            ..answer = const PackageActionResult(
              ok: true,
              message: 'Ollama fermato.',
            );
          final outcome = await controller(
            ollama: ollama,
            probe: ollamaAnswers(() => true),
          ).stop(LocalAiBackend.ollama);
          expect(
            (outcome.ok, outcome.message),
            (
              false,
              'ollama.service è fermo, ma su 127.0.0.1:11434 risponde ancora '
                  'un Ollama: non è il servizio di sistema. Chiudilo da dove '
                  'l\'hai avviato.',
            ),
          );
          expect(ollama.verbs, ['stop']);
        },
      );

      test('a start or a restart said done whose port never answers says '
          'what the unit says', () async {
        final ollama = FakeOllamaServiceControl()
          ..answer = const PackageActionResult(
            ok: true,
            message: 'Ollama riavviato.',
          )
          ..state = (active: 'activating', result: 'exit-code');
        final c = controller(ollama: ollama, probe: ollamaAnswers(() => false));
        for (final act in [c.start, c.restart]) {
          final outcome = await act(LocalAiBackend.ollama);
          expect(
            (outcome.ok, outcome.message),
            (
              false,
              'Ollama non risponde su 127.0.0.1:11434 dopo un minuto (stato '
                  'del servizio: activating, esito: exit-code). Guarda il suo '
                  'log.',
            ),
          );
        }
      });

      test('said done and the port agrees: the service\'s own words', () async {
        var up = false;
        final ollama = FakeOllamaServiceControl()
          ..answer = const PackageActionResult(
            ok: true,
            message: 'Ollama avviato.',
          );
        final c = controller(ollama: ollama, probe: ollamaAnswers(() => up));
        final starting = c.start(LocalAiBackend.ollama);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        up = true;
        expect((await starting).message, 'Ollama avviato.');
        ollama.answer = const PackageActionResult(
          ok: true,
          message: 'Ollama fermato.',
        );
        final stopping = c.stop(LocalAiBackend.ollama);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        up = false;
        expect((await stopping).message, 'Ollama fermato.');
      });
    });
    test('Personalizzato is never started or stopped', () async {
      final control = FakeEngineControl();
      expect(
        (await controller(
          control: control,
        ).start(LocalAiBackend.custom)).message,
        'Personalizzato è un server che l\'app non avvia né ferma.',
      );
      expect(control.calls, isEmpty);
    });
    test(
      '«Ferma Qwen» of a GPU note is a stop of Qwen; an unload goes to the door',
      () async {
        final control = FakeEngineControl();
        final c = controller(control: control);
        await c.free(
          const GpuBlock(
            message: '',
            action: GpuFreeAction.stopQwen,
            actionLabel: 'Ferma Qwen',
          ),
        );
        await c.free(
          const GpuBlock(
            message: '',
            action: GpuFreeAction.unloadOllama,
            actionLabel: '',
            ollamaModel: 'qwen3:32b',
          ),
        );
        expect(control.calls, ['stop llamacpp', 'free unloadOllama qwen3:32b']);
      },
    );
    test('the provider is wired to the overridable doors', () async {
      final control = FakeEngineControl();
      final container = ProviderContainer(
        overrides: engineControlOverrides(control: control),
      );
      addTearDown(container.dispose);
      await container
          .read(engineControllerProvider.notifier)
          .start(LocalAiBackend.ds4);
      expect(control.calls, ['start ds4']);
    });
    test(
      'an action reads the engines again at once: their state and Ollama\'s models',
      () async {
        var probes = 0, inventories = 0;
        final container = ProviderContainer(
          overrides: [
            ...engineControlOverrides(),
            enginesLiveProvider.overrideWith((ref) async {
              probes++;
              return const EngineLive(up: {LocalAiBackend.ollama: true});
            }),
            ollamaInventoryProvider.overrideWith((ref) async {
              inventories++;
              return const <OllamaInstalledModel>[];
            }),
          ],
        );
        addTearDown(container.dispose);
        container.listen(enginesLiveProvider, (_, _) {});
        container.listen(ollamaInventoryProvider, (_, _) {});
        await container.read(enginesLiveProvider.future);
        await container.read(ollamaInventoryProvider.future);
        await container
            .read(engineControllerProvider.notifier)
            .start(LocalAiBackend.ollama);
        await container.read(enginesLiveProvider.future);
        await container.read(ollamaInventoryProvider.future);
        expect((probes, inventories), (2, 2));
      },
    );
  });

  // The ways out the plan's cases do not take (coverage ≥ 90 %).
  group('EngineController, the other ways out', () {
    test(
      'canControl: DS4 and Qwen by their scripts, Ollama always, Personalizzato never',
      () {
        // LocalAiBackend.values: ollama, ds4, llamacpp, custom.
        final none = controller(
          control: FakeEngineControl()..controllable = false,
        );
        expect(
          [for (final e in LocalAiBackend.values) none.canControl(e)],
          [true, false, false, false],
        );
        final all = controller();
        expect(
          [for (final e in LocalAiBackend.values) all.canControl(e)],
          [true, true, true, false],
        );
      },
    );
    test(
      '«Ferma DS4» of a GPU note stops DS4; «Ferma Rizzo Flow» goes to the door, with no lock',
      () async {
        final control = FakeEngineControl();
        final c = controller(control: control);
        await c.free(
          const GpuBlock(
            message: '',
            action: GpuFreeAction.stopDs4,
            actionLabel: 'Ferma DS4',
          ),
        );
        final rizzo = await c.free(
          const GpuBlock(
            message: '',
            action: GpuFreeAction.stopRizzo,
            actionLabel: 'Ferma Rizzo Flow',
          ),
        );
        expect(rizzo.ok, isTrue);
        expect(control.calls, ['stop ds4', 'free stopRizzo']);
        expect(c.state.lastOf(LocalAiBackend.ds4)?.message, 'Fatto.');
        expect(c.state.activity, isEmpty);
        expect(changed, 2);
      },
    );
    // Review: a stop that never left (no ds4ctl, DS4 started from a
    // terminal) waited a minute, then blamed the cache.
    test(
      'without its script a stop or a restart says why at once: no wait, no cache',
      () async {
        const why =
            'Script di controllo non trovato: avvia DS4 da terminale con '
            '~/ai/scripts/ds4ctl start.';
        final control = FakeEngineControl()
          ..controllable = false
          ..answers['stop ds4'] = (ok: false, message: why);
        final processes = FakeEngineProcesses(running: {LocalAiBackend.ds4});
        final c = controller(control: control, processes: processes);
        for (final act in [c.stop, c.restart]) {
          final outcome = await act(LocalAiBackend.ds4);
          expect((outcome.ok, outcome.message), (false, why));
        }
        expect(processes.scans, 0);
        expect(control.calls, ['stop ds4', 'stop ds4']);
        expect(changed, 0);
      },
    );
    test('a Qwen that outlives its stop: said, with where to look', () async {
      final outcome = await controller(
        processes: FakeEngineProcesses(running: {LocalAiBackend.llamacpp}),
      ).stop(LocalAiBackend.llamacpp);
      expect(
        (outcome.ok, outcome.message),
        (false, 'Qwen non si è ancora fermato dopo un minuto. Guarda il log.'),
      );
    });
    test(
      'a door that throws: the outcome says so, and the lock is let go',
      () async {
        final control = FakeEngineControl()
          ..holds['start ds4'] = Completer()
          ..holds['free unloadOllama gemma4:12b'] = Completer();
        final c = controller(control: control);
        final started = c.start(LocalAiBackend.ds4);
        await pumpEventQueue();
        control.holds['start ds4']!.completeError(StateError('ds4ctl sparito'));
        final outcome = await started;
        expect(outcome.ok, isFalse);
        expect(outcome.message, startsWith('DS4: '));
        expect(outcome.message, contains('ds4ctl sparito'));
        expect(c.state.activityOf(LocalAiBackend.ds4), isNull);
        expect(c.state.lastOf(LocalAiBackend.ds4)?.ok, isFalse);
        final freed = c.free(
          const GpuBlock(
            message: '',
            action: GpuFreeAction.unloadOllama,
            actionLabel: 'Togli gemma4:12b da Ollama',
            ollamaModel: 'gemma4:12b',
          ),
        );
        await pumpEventQueue();
        control.holds['free unloadOllama gemma4:12b']!.completeError(
          StateError('Ollama sparito'),
        );
        final unloaded = await freed;
        expect(unloaded.ok, isFalse);
        expect(unloaded.message, startsWith('Togli gemma4:12b da Ollama: '));
      },
    );
    test(
      'an action that ends after the controller is gone writes nothing',
      () async {
        final control = FakeEngineControl()..holds['stop ds4'] = Completer();
        final c = EngineController(
          control: control,
          ollama: FakeOllamaServiceControl(),
          processes: FakeEngineProcesses(),
          probe: EngineProbe(getJson: (_) async => null),
          onEnginesChanged: () => changed++,
        );
        final stopping = c.stop(LocalAiBackend.ds4);
        await pumpEventQueue();
        c.dispose();
        control.holds['stop ds4']!.complete((
          ok: true,
          message: 'DS4 fermato.',
        ));
        expect((await stopping).message, 'DS4 fermato.');
        expect(changed, 0);
        final afterwards = await c.start(LocalAiBackend.ds4);
        expect(afterwards.ok, isFalse);
        expect(control.calls, ['stop ds4']);
      },
    );
    test('a restart waits at most a minute, looking every half second', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(engineSettleTimingProvider), (
        timeout: const Duration(seconds: 60),
        poll: const Duration(milliseconds: 500),
      ));
    });
  });
}
