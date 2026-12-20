import 'dart:async';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_expert_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/disk_io_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/disk_security.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_expert.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_snapshot.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_snapshot_builders.dart';
import 'package:brainiac_plus/features/dashboard/machine/process_risk.dart';
import 'package:brainiac_plus/features/dashboard/machine/swap_probe.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A model that answers from a script, chunk by chunk, and remembers what
/// it was asked.
class _ScriptedLlm extends OllamaService {
  final List<String> chunks;
  final Completer<void>? hold;
  List<ChatMessage>? asked;
  ModelParams? params;

  _ScriptedLlm(this.chunks, {this.hold});

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    asked = messages;
    this.params = params;
    for (final c in chunks) {
      if (hold != null) await hold!.future;
      yield c;
    }
  }
}

class _FixedCollector extends MachineSnapshotCollector {
  final MachineSnapshot snapshot;
  _FixedCollector(super.ref, this.snapshot);

  @override
  Future<MachineSnapshot> collect(MachinePart part) async => snapshot;
}

final _at = DateTime(2026, 10, 26, 14, 5, 9);

SystemMetrics _metrics() => SystemMetrics(
  cpuUsage: 37,
  memoryUsage: 42.6,
  diskUsage: 63,
  totalMemoryMB: 124115,
  usedMemoryMB: 52900,
  freeMemoryMB: 71215,
  unusedMemoryMB: 17578,
  totalDiskGB: 0,
  usedDiskGB: 0,
  freeDiskGB: 0,
  lastUpdate: _at,
  loadAverages: const [11.2, 9.8, 7.4],
  swapTotalMB: 8192,
  swapUsedMB: 6592,
  swapUsagePercent: 80.5,
  perCoreUsage: [for (var i = 0; i < 4; i++) i == 2 ? 98.0 : 1.0],
  cpuTempC: 69.8,
  cpuFreqMHz: 4820,
  cpuCores: 4,
  cpuModel: 'AMD Ryzen 9 9950X3D 16-Core Processor',
);

void main() {
  group('istantanee: quello che il modello legge è testo leggibile', () {
    test('processore: stato, thread, processi, segnali raggruppati, limiti', () {
      final s = cpuSnapshot(
        m: _metrics(),
        history: const MachineHistory(cpu: [10, 37, 50]),
        top: [
          ProcessInfo.fromPsLine(
            'me 42 160 0.1 1 131072 ? Sl 21:06 0:10 /usr/bin/flutter_tester -x',
          ),
        ],
        risks: [
          for (var i = 0; i < 3; i++)
            ProcessRisk(
              pid: i,
              name: 'chrome',
              signals: const [RiskSignal.deletedExecutable],
              hint: 'succede dopo un aggiornamento',
            ),
        ],
        at: _at,
      );
      final text = s.toText();
      expect(text, startsWith('# Processore: istantanea delle 14:05:09'));
      expect(text, contains('Carico adesso: 37'));
      expect(text, contains('minimo 10'));
      expect(text, contains('Il più carico: thread 2 a 98'));
      expect(text, contains('flutter_tester (PID 42, utente me): 1,6 thread'));
      expect(text, contains('chrome ×3'));
      expect(text, contains('spiegazione probabile: succede dopo'));
      expect(text, contains('## Cosa questa istantanea non vede'));
    });

    test('memoria: cache e libera davvero separate, chi sta nello swap', () {
      final text = memorySnapshot(
        m: _metrics(),
        history: const MachineHistory(),
        top: const [],
        swap: const [SwapUsage(pid: 7, name: 'java', swapKb: 303104)],
        at: _at,
      ).toText();
      expect(text, contains('Cache che il kernel libera da sé: 52,4'));
      expect(text, contains('Swap: 6,4'));
      expect(text, contains('java (PID 7): 296'));
      expect(text, contains('non ancora raccolto'));
    });

    test('GPU: la principale per esteso, chi usa la VRAM, i motori AI', () {
      final text = gpuSnapshot(
        cards: const [
          GpuMetrics(
            cardId: 'card2',
            vramUsedBytes: 1 << 29,
            vramTotalBytes: 1 << 31,
          ),
          GpuMetrics(
            cardId: 'card1',
            busyPercent: 67,
            vramUsedBytes: 20 << 30,
            vramTotalBytes: 32 << 30,
            temperatureC: 61,
            junctionTempC: 78,
            powerWatts: 212,
            powerCapWatts: 300,
          ),
        ],
        gpuName: 'AMD Radeon AI PRO R9700',
        history: const MachineHistory(),
        processes: const [
          GpuProcessUsage(
            pid: 9,
            name: 'llama-server',
            command: 'llama-server -m q.gguf',
            card: 'card1',
            vramBytes: 24 << 30,
            gttBytes: 0,
          ),
        ],
        engines: const EngineLive(
          up: {LocalAiBackend.llamacpp: true, LocalAiBackend.ds4: false},
        ),
        at: _at,
      ).toText();
      expect(
        text,
        contains('## Scheda principale\n- AMD Radeon AI PRO R9700, card1'),
      );
      expect(text, contains('libera 12,0'));
      expect(text, contains('giunzione 78 °C'));
      expect(text, contains('su un tetto di 300 W'));
      expect(text, contains('## Altra scheda'));
      expect(text, contains('llama-server (PID 9) su card1: 24,0'));
      expect(text, contains('Qwen (llama.cpp): acceso'));
      expect(text, contains('DS4: spento'));
    });

    test('dischi: pieno, cifratura e opzioni, traffico, cartelle', () {
      final text = diskSnapshot(
        mounts: [
          MountPoint.fromDfLine('/dev/nvme0n1p2 ext4 1.8T 1.1T 650G 63% /'),
        ],
        security: const [
          MountSecurity(
            mountPoint: '/tmp',
            device: 'tmpfs',
            fsType: 'tmpfs',
            encrypted: false,
            nosuid: true,
            nodev: true,
          ),
        ],
        rates: const [
          DiskRate(
            device: 'nvme0n1',
            readBytesPerSecond: 2 * 1024 * 1024,
            writeBytesPerSecond: 0,
            busyPercent: 4,
          ),
        ],
        directories: [DirectoryInfo.fromDuLine('412G /home')],
        directoriesOf: '/',
        at: _at,
      ).toText();
      expect(text, contains('/ su /dev/nvme0n1p2 (ext4): 63 % pieno'));
      expect(text, contains('/tmp (tmpfs): non cifrato, nosuid, nodev'));
      expect(text, contains('nvme0n1: lettura 2\u202fMB/s'));
      expect(text, contains('/home: 412'));
      expect(text, contains('SMART'));
    });
  });

  group('il verdetto si legge dalla prima riga, anche mentre arriva', () {
    test('le tre parole, in grassetto o no', () {
      expect(
        parseVerdict('**Verdetto**: Tutto a posto, niente'),
        ExpertVerdict.fine,
      );
      expect(
        parseVerdict('**Verdetto:** Da guardare: lo swap'),
        ExpertVerdict.look,
      );
      expect(
        parseVerdict('Verdetto: URGENTE, disco pieno'),
        ExpertVerdict.urgent,
      );
      expect(parseVerdict('**Verd'), ExpertVerdict.unknown);
    });
  });

  group('l\'esperto', () {
    test('il prompt nomina la parte, le quattro sezioni e i limiti', () {
      final p = expertSystemPrompt(MachinePart.gpu);
      expect(p, contains('esperto di sicurezza della gpu'));
      for (final section in [
        '**Verdetto**',
        '**Cosa vedo**',
        '**Cosa farei**',
        '**Cosa non posso sapere da qui**',
      ]) {
        expect(p, contains(section));
      }
      expect(p, contains('tu non esegui niente'));
    });

    test('entra nel cancello della GPU finché risponde: gli agenti in '
        'background aspettano', () async {
      final gate = InferenceGate();
      final hold = Completer<void>();
      final llm = _ScriptedLlm(['**Verdetto**: ', 'Tutto a posto'], hold: hold);
      final expert = MachineExpert(
        llm: llm,
        params: () => ModelParams.serverDefaults,
        gate: gate,
      );
      final snapshot = MachineSnapshot(
        part: MachinePart.cpu,
        takenAt: _at,
        sections: const [],
      );
      final done = expert.analyze(snapshot).join();
      await Future<void>.delayed(Duration.zero);
      expect(gate.busy, isTrue);
      hold.complete();
      expect(await done, '**Verdetto**: Tutto a posto');
      expect(gate.busy, isFalse);
      expect(llm.asked!.last.content, contains('# Processore'));
    });
  });

  group('la richiesta all\'agente', () {
    test('sola lettura, la stessa istantanea, le stesse sezioni', () {
      final prompt = agentInvestigationPrompt(
        MachineSnapshot(
          part: MachinePart.disk,
          takenAt: _at,
          sections: const [
            SnapshotSection('Stato', ['/ 93 % pieno']),
          ],
        ),
      );
      expect(prompt, contains('sola lettura'));
      expect(prompt, contains('Non terminare processi, non cancellare'));
      expect(prompt, contains('- / 93 % pieno'));
    });
  });

  group('lo stato dell\'esperto', () {
    MachineExpertNotifier notifier(_ScriptedLlm llm) {
      final snapshot = MachineSnapshot(
        part: MachinePart.memory,
        takenAt: _at,
        sections: const [],
      );
      return MachineExpertNotifier(
        part: MachinePart.memory,
        collector: _FixedCollector(_NoRef(), snapshot),
        expert: MachineExpert(
          llm: llm,
          params: () => ModelParams.serverDefaults,
          gate: InferenceGate(),
        ),
      );
    }

    test('raccoglie, pensa, finisce col rapporto intero', () async {
      final n = notifier(
        _ScriptedLlm(['**Verdetto**: Da guardare', ' lo swap']),
      );
      final seen = <ExpertStatus>[];
      n.addListener((s) => seen.add(s.status), fireImmediately: false);
      await n.analyze();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(seen.first, ExpertStatus.collecting);
      expect(seen, contains(ExpertStatus.thinking));
      expect(n.state.status, ExpertStatus.done);
      expect(n.state.report, '**Verdetto**: Da guardare lo swap');
      expect(n.state.verdict, ExpertVerdict.look);
      expect(n.state.snapshot, isNotNull);
      n.dispose();
    });

    test('«Ferma» tiene quello che è arrivato', () async {
      final hold = Completer<void>();
      final n = notifier(_ScriptedLlm(['parte'], hold: hold));
      await n.analyze();
      expect(n.state.status, ExpertStatus.thinking);
      await n.stop();
      expect(n.state.status, ExpertStatus.stopped);
      n.dispose();
    });
  });
}

/// The collector's ref is never touched by [_FixedCollector].
class _NoRef implements Ref<Object?> {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
