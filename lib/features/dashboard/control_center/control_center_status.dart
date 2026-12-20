import '../../../core/l10n/l10n.dart';
import '../../../routes/app_routes.dart';
import '../machine/machine_format.dart';
import '../machine/machine_part.dart';
import '../widgets/machine/machine_l10n.dart';
import 'control_center_wire.dart';

/// What the GNOME extension draws in its drop-down
/// (linux/gnome-extension): the same [ControlPulse] as the control center,
/// already put into words.
///
/// The extension runs inside the shell, in another language and another
/// process: it holds no rule of the app and no translation. Every word, the
/// tone of every bar and the id every button sends back are decided here,
/// so the drop-down cannot say something different from the app.
///
/// Tones: `calm`, `warm`, `hot` for the machine and `ok`, `busy`, `ask`,
/// `bad`, `idle` for the work; the extension maps each to a colour.
Map<String, Object?> controlStatusOf(ControlPulse pulse, AppLocalizations t) {
  final running = pulse.tasks.where((x) => x.running).length;
  final queued = pulse.tasks.where((x) => x.queued).length;
  final waiting = pulse.tasks.where((x) => x.needsInput).length;
  final working = running > 0 || pulse.work.isNotEmpty;

  final engine = [
    pulse.engine,
    pulse.model,
  ].where((s) => s.isNotEmpty).join(' · ');
  final speed = pulse.speed;
  final open = pulse.openTasks.toList();
  final recent = pulse.tasks.where((x) => !x.open).toList();
  final busy = pulse.busyCount;

  return {
    'v': kControlStatusVersion,
    'title': t.ccTitle,
    'state': {
      'word': waiting > 0
          ? t.ccStateNeedsYou
          : working
          ? t.ccStateWorking
          : t.ccStateIdle,
      'tone': waiting > 0
          ? 'ask'
          : working
          ? 'busy'
          : 'ok',
    },
    'badge': waiting,
    'engine': engine,
    'speed': speed == null || speed <= 0
        ? null
        : t.ccSpeed(speed.round().toString()),
    'summary': [
      if (running > 0) t.ccTrayRunning(running),
      if (queued > 0) t.ccTrayQueued(queued),
      if (waiting > 0) t.ccTrayNeedsYou(waiting),
    ].join(' · '),
    'sections': {
      'machine': t.ccSectionMachine,
      'work': t.ccSectionWork,
      'projects': t.ccSectionProjects,
      'recent': t.ccSectionRecent,
      'linked': t.ccSectionLinked,
    },
    'vitals': [for (final v in pulse.vitals) ?_vital(v, t)],
    'tasks': [
      for (final x in open)
        {
          'id': x.id,
          'title': x.title,
          'project': x.projectPath == null
              ? null
              : projectNameOf(x.projectPath!),
          'state': [
            t.ccTaskState(x.status),
            if (x.steps > 0) t.ccTaskSteps(x.steps),
          ].join(' · '),
          'detail': x.detail,
          'tone': _taskTone(x),
          'stop': x.running || x.queued ? t.ccStopTask(x.title) : null,
        },
    ],
    'work': [
      for (final w in pulse.work) {'label': w.label, 'state': w.state},
    ],
    'empty': open.isEmpty && pulse.work.isEmpty
        ? {'title': t.ccNoWork, 'hint': t.ccNoWorkHint}
        : null,
    'projects': [
      for (final p in controlProjectsOf(pulse.tasks))
        {
          'name': p.name,
          'path': p.path,
          'count': t.ccProjectCount(p.total),
          'open': t.ccProjectOpen(p.name),
        },
    ],
    'recent': [
      for (final x in recent)
        {
          'title': x.title,
          'project': x.projectPath == null
              ? null
              : projectNameOf(x.projectPath!),
          'state': t.ccTaskState(x.status),
          'tone': _taskTone(x),
        },
    ],
    'linked': [...pulse.phones, ...pulse.clients],
    'actions': {
      'open': t.ccOpenApp,
      'agents': t.ccAgents,
      'agentsRoute': AppRoutes.agentRuns,
      'quit': t.ccQuit,
      'quitWarn': busy > 0 ? t.ccQuitWarn(busy) : null,
    },
  };
}

/// Raised when a field changes meaning: the extension shows nothing rather
/// than draw a status it does not understand.
const kControlStatusVersion = 1;

const _routes = {
  MachinePart.cpu: AppRoutes.cpuDetail,
  MachinePart.memory: AppRoutes.ramDetail,
  MachinePart.gpu: AppRoutes.gpuDetail,
  MachinePart.disk: AppRoutes.diskDetail,
};

const _short = {
  MachinePart.cpu: 'CPU',
  MachinePart.memory: 'RAM',
  MachinePart.gpu: 'GPU',
};

Map<String, Object?>? _vital(ControlVital v, AppLocalizations t) {
  MachinePart? part;
  for (final p in MachinePart.values) {
    if (p.name == v.part) part = p;
  }
  if (part == null) return null;
  final p = v.percent;
  final attention = v.fills ? fillAttention : 50.0;
  final alarm = v.fills ? fillAlarm : 85.0;
  return {
    'part': v.part,
    'fills': v.fills,
    'series': _trace(v.series),
    'label': _short[part] ?? t.machinePartTitle(part.name, part.title),
    'percent': p,
    'value': p == null ? '—' : itPercent(p),
    'word': p == null
        ? null
        : v.fills
        ? fillWordIn(t, p)
        : loadWordIn(t, p),
    'note': v.note,
    'tone': p == null
        ? 'idle'
        : p >= alarm
        ? 'hot'
        : p >= attention
        ? 'warm'
        : 'calm',
    'route': _routes[part],
    'open': t.machineOpenInBoard(t.machinePartTitle(part.name, part.title)),
  };
}

/// The last minute of a part, light enough to cross the bus every two
/// seconds: whole percents, the newest [kControlStatusTrace] of them.
const kControlStatusTrace = 40;

List<int> _trace(List<double> series) {
  final from = series.length > kControlStatusTrace
      ? series.length - kControlStatusTrace
      : 0;
  return [for (final p in series.skip(from)) p.clamp(0, 100).round()];
}

String _taskTone(ControlTask x) => switch (x.status) {
  'needsInput' => 'ask',
  'running' => 'busy',
  'completed' => 'ok',
  'failed' => 'bad',
  _ => 'idle',
};
