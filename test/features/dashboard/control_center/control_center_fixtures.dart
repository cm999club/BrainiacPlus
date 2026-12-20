import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';

/// The instant the fixtures are read at.
final fixtureNow = DateTime(2026, 12, 2, 19, 30);

List<double> _wave(double base, double swing, {int n = 90, int phase = 0}) => [
  for (var i = 0; i < n; i++)
    (base + swing * (((i + phase) * 7) % 13 - 6) / 6 + (i / n) * swing)
        .clamp(0, 100)
        .toDouble(),
];

/// A busy evening: the GPU full on a model, two agents on a project and one
/// waiting, the chat answering, a phone and Claude Code connected.
ControlPulse busyPulse() => ControlPulse(
  language: 'it',
  engine: 'Qwen',
  model: 'qwen3.8-27b',
  speed: 41.4,
  vitals: [
    ControlVital(
      part: 'cpu',
      percent: 23,
      fills: false,
      series: _wave(22, 14),
      facts: const ['54 °C', 'core 7 al 61 %'],
      note: '54 °C',
    ),
    ControlVital(
      part: 'memory',
      percent: 62,
      fills: true,
      series: _wave(58, 3, phase: 4),
      facts: const ['39,6 GB di 64 GB'],
      note: '39,6 GB / 64 GB',
    ),
    ControlVital(
      part: 'gpu',
      percent: 91,
      fills: false,
      series: _wave(80, 12, phase: 9),
      facts: const ['VRAM 21,4 GB di 32 GB', '71 °C · 284 W'],
      note: 'VRAM 21,4 GB / 32 GB',
      pools: const [
        ControlPool(
          label: 'VRAM',
          percent: 67,
          slow: false,
          usedOf: '21,4 GB / 32 GB',
        ),
        ControlPool(
          label: 'Prestito',
          percent: 3,
          slow: true,
          usedOf: '1,8 GB / 60 GB',
        ),
      ],
    ),
    const ControlVital(
      part: 'disk',
      percent: 58,
      fills: true,
      facts: ['812 GB liberi di 2 TB'],
      note: '812 GB liberi di 2 TB',
    ),
  ],
  tasks: [
    ControlTask(
      id: 'bgtask:3',
      title: 'Approva il piano di migrazione del database',
      projectPath: '/home/c/progetti/cm999club-site',
      status: 'needsInput',
      steps: 14,
      startedAt: fixtureNow.subtract(const Duration(minutes: 26)),
    ),
    ControlTask(
      id: 'bgtask:1',
      title: 'Aggiungi il gamepad al menu principale',
      projectPath: '/home/c/progetti/rete7',
      status: 'running',
      steps: 12,
      detail: 'Autopilota · segmento 2 di 8 · 12 di 90 min',
      startedAt: fixtureNow.subtract(const Duration(minutes: 12)),
    ),
    const ControlTask(
      id: 'bgtask:2',
      title: 'Scrivi i test della schermata dei punteggi',
      projectPath: '/home/c/progetti/rete7',
      status: 'queued',
    ),
    ControlTask(
      id: 'bgtask:0',
      title: 'Riordina le dipendenze del gateway',
      projectPath: '/home/c/BrainiacPlus',
      status: 'completed',
      steps: 31,
      finishedAt: fixtureNow.subtract(const Duration(minutes: 8)),
    ),
  ],
  work: const [ControlWork(label: 'Risposta della chat', state: 'in corso')],
  phones: const ['Pixel di Salvo'],
  clients: const ['Claude Code'],
);

/// Nothing going on: the machine at rest, nobody connected.
ControlPulse quietPulse() => ControlPulse(
  language: 'it',
  engine: 'Ollama',
  model: 'gemma3:12b',
  vitals: [
    ControlVital(
      part: 'cpu',
      percent: 4,
      fills: false,
      series: _wave(5, 3),
      facts: const ['41 °C'],
      note: '41 °C',
    ),
    ControlVital(
      part: 'memory',
      percent: 31,
      fills: true,
      series: _wave(31, 1),
      facts: const ['19,8 GB di 64 GB'],
      note: '19,8 GB / 64 GB',
    ),
    const ControlVital(part: 'gpu', percent: null, fills: false),
    const ControlVital(
      part: 'disk',
      percent: 58,
      fills: true,
      facts: ['812 GB liberi di 2 TB'],
      note: '812 GB liberi di 2 TB',
    ),
  ],
);
