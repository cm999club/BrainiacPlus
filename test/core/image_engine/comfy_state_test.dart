import 'package:brainiac_plus/core/image_engine/comfy_state.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:flutter_test/flutter_test.dart';

ContainerLookup _l(
  ContainerVerdict v, {
  bool running = false,
  bool restarting = false,
  int? restartCount,
}) => ContainerLookup(
  v,
  info: v == ContainerVerdict.ours || v == ContainerVerdict.notOurs
      ? ComfyContainerInfo(
          running: running || restarting,
          status: restarting
              ? 'restarting'
              : running
              ? 'running'
              : 'exited',
          restarting: restarting,
          restartCount: restartCount,
          exitCode: restarting ? 1 : null,
        )
      : null,
);

void main() {
  group('comfyStateOf follows §8.4', () {
    test('a running activity wins over everything', () {
      for (final answers in [true, false, null]) {
        expect(
          comfyStateOf(answers: answers, activity: ComfyActivity.starting),
          ComfyState.starting,
        );
        expect(
          comfyStateOf(
            answers: answers,
            container: _l(ContainerVerdict.missing),
            activity: ComfyActivity.stopping,
          ),
          ComfyState.stopping,
        );
        expect(
          comfyStateOf(answers: answers, activity: ComfyActivity.restarting),
          ComfyState.restarting,
        );
      }
    });

    test('answering is on, even while freeing or repairing', () {
      expect(comfyStateOf(answers: true), ComfyState.on);
      expect(
        comfyStateOf(answers: true, activity: ComfyActivity.freeing),
        ComfyState.on,
      );
      expect(
        comfyStateOf(answers: true, activity: ComfyActivity.repairing),
        ComfyState.on,
      );
    });

    test('no answer yet is checking', () {
      expect(comfyStateOf(answers: null), ComfyState.checking);
      expect(comfyStateOf(answers: false), ComfyState.checking);
    });

    test('silent: the container says why', () {
      ComfyState s(ContainerLookup c) =>
          comfyStateOf(answers: false, container: c);
      expect(s(_l(ContainerVerdict.dockerUnavailable)), ComfyState.dockerDown);
      expect(s(_l(ContainerVerdict.missing)), ComfyState.notInstalled);
      // No Docker at all: no container either (review ORD-3).
      expect(s(_l(ContainerVerdict.noDocker)), ComfyState.notInstalled);
      expect(s(_l(ContainerVerdict.ours, running: true)), ComfyState.launching);
      expect(s(_l(ContainerVerdict.ours)), ComfyState.off);
      expect(
        s(_l(ContainerVerdict.notOurs, running: true)),
        ComfyState.launching,
      );
    });

    // Fix A's carry A2: moby says a container its restart policy restarts
    // runs; `docker start` sets RestartCount back to 0.
    test('silent, and Docker restarts it: while it waits to, or running '
        'again after it did', () {
      ComfyState s(ContainerLookup c) =>
          comfyStateOf(answers: false, container: c);
      expect(
        s(_l(ContainerVerdict.ours, restarting: true, restartCount: 3)),
        ComfyState.dockerRestarts,
      );
      expect(
        s(_l(ContainerVerdict.ours, running: true, restartCount: 1)),
        ComfyState.dockerRestarts,
      );
      expect(
        s(_l(ContainerVerdict.ours, running: true, restartCount: 0)),
        ComfyState.launching,
      );
      expect(
        s(_l(ContainerVerdict.notOurs, restarting: true, restartCount: 1)),
        ComfyState.dockerRestarts,
      );
      // Answering, it is on whatever Docker did before.
      expect(
        comfyStateOf(
          answers: true,
          container: _l(ContainerVerdict.ours, running: true, restartCount: 4),
        ),
        ComfyState.on,
      );
    });
  });

  group('comfyRestartsLine', () {
    ComfyContainerInfo info({int? code, int? times}) => ComfyContainerInfo(
      running: true,
      status: code == null ? 'running' : 'restarting',
      restarting: code != null,
      exitCode: code,
      restartCount: times,
    );

    test('the exit code while Docker waits to start it again, and how many '
        'times it did', () {
      expect(
        comfyRestartsLine(info(code: 1, times: 3)),
        'ComfyUI si è fermato (codice 1) e Docker lo ha riavviato 3 volte: '
        'guarda il log.',
      );
      expect(
        comfyRestartsLine(info(code: 137, times: 1)),
        'ComfyUI si è fermato (codice 137) e Docker lo ha riavviato una '
        'volta: guarda il log.',
      );
    });

    test('running again, the code gone: how many times', () {
      expect(
        comfyRestartsLine(info(times: 2)),
        'ComfyUI si è fermato e Docker lo ha riavviato 2 volte: guarda il '
        'log.',
      );
    });

    test('no count said: that Docker restarts it', () {
      expect(
        comfyRestartsLine(info(code: 1)),
        'ComfyUI si è fermato (codice 1) e Docker lo riavvia: guarda il log.',
      );
    });
  });

  test('labels and words', () {
    const labels = {
      ComfyState.checking: 'Controllo…',
      ComfyState.on: 'Acceso',
      ComfyState.launching: 'Si avvia',
      ComfyState.dockerRestarts: 'Si riavvia da solo',
      ComfyState.off: 'Spento',
      ComfyState.notInstalled: 'Non installato',
      ComfyState.dockerDown: 'Docker non risponde',
      ComfyState.starting: 'Avvio…',
      ComfyState.stopping: 'Arresto…',
      ComfyState.restarting: 'Riavvio…',
    };
    const words = {
      ComfyState.checking: 'controllo in corso',
      ComfyState.on: 'acceso',
      ComfyState.launching: 'si avvia',
      ComfyState.dockerRestarts: 'si riavvia da solo',
      ComfyState.off: 'spento',
      ComfyState.notInstalled: 'non installato',
      ComfyState.dockerDown: 'Docker non risponde',
      ComfyState.starting: 'in avvio',
      ComfyState.stopping: 'in arresto',
      ComfyState.restarting: 'in riavvio',
    };
    for (final s in ComfyState.values) {
      expect(comfyStateLabel(s), labels[s]);
      expect(comfyStateWord(s), words[s]);
    }
    expect(ComfyActivity.freeing.label, 'Libero la VRAM…');
    expect(ComfyActivity.repairing.label, 'Installo le dipendenze…');
  });

  group('ggufBroken (§8.5)', () {
    NodeFacts nodes(Set<String> n) =>
        NodeFacts(nodes: n, apiNodes: const {}, customPacks: const {});
    const here = ['ComfyUI-GGUF', 'ComfyUI-Manager'];

    test('its folder there and no UnetLoaderGGUF: it does not load', () {
      expect(ggufBroken(folders: here, facts: nodes({'KSampler'})), isTrue);
    });

    test('its loader there: it loads', () {
      expect(
        ggufBroken(folders: here, facts: nodes({'KSampler', 'UnetLoaderGGUF'})),
        isFalse,
      );
    });

    test('no folder, or the nodes not known yet: nothing to say', () {
      expect(
        ggufBroken(folders: const ['ComfyUI-Manager'], facts: nodes({})),
        isFalse,
      );
      expect(ggufBroken(folders: here, facts: null), isFalse);
    });
  });
}
