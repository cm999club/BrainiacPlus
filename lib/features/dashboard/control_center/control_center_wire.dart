import 'dart:ui' show Size;

/// The «Centro di controllo» the tray opens is a window with a Flutter
/// engine of its own (linux/runner/control_center.cc): it shares nothing
/// with the app. Everything it shows is a [ControlPulse] the app sends, and
/// everything it does is an action it asks the app for.
///
/// Wire names. Small and fixed on purpose: a typo here fails silently
/// across two engines, where no stack trace points at it.
abstract final class ControlCenterWire {
  /// One channel per engine; the runner carries what it does not handle
  /// itself from one to the other.
  static const channel = 'brainiac/control_center';

  // Handled by the runner.
  static const show = 'show';
  static const hide = 'hide';

  /// Hides the control center and presents the app's window.
  static const showMain = 'showMain';

  /// App → runner: the words of the tray menu and its live lines.
  static const tray = 'tray';

  // Sent by the runner: the window was shown or hidden.
  static const opened = 'opened';
  static const closed = 'closed';
  static const shown = 'shown';

  /// App → panel: a [ControlPulse].
  static const pulse = 'pulse';

  /// Panel → app: `{name, …}`, one of [ControlAction].
  static const action = 'action';

  // The desktop shell's own panel (linux/gnome-extension), through the
  // runner's D-Bus actions (linux/runner/shell_panel.cc).

  /// App → runner: «tell me whether the shell's panel is there».
  static const panelReady = 'panelReady';

  /// Runner → app: the shell's panel appeared (true) or left (false).
  static const panelHost = 'panelHost';

  /// App → runner: the status the shell's panel draws, as JSON text.
  static const status = 'status';

  /// Runner → app: an action the shell's panel asked for, as JSON text
  /// (`{"name": …}`, one of [ControlAction]).
  static const panelAction = 'panelAction';

  /// App → runner: the frame of the Core on the screen, as JSON text (spec
  /// 2026-12-16-core-companion-design); the runner puts it in the state of
  /// the `core-state` action, where the extension reads it.
  static const core = 'core';

  // The Core's own window on macOS and Windows (lib/features/companion/
  // window/), through the runner. It hears [core] and answers with
  // [panelAction], as the extension does; the rest is about the window.
  // Every number is in logical pixels from the corner of the work area.

  /// Runner → window: `{x, y, width, height}`, where the window is and how
  /// large the work area; at the start, after a drag, when screens change.
  static const coreScreen = 'coreScreen';

  /// Window → runner: go there, `{x, y}`.
  static const coreMove = 'coreMove';

  /// Window → runner: `start`, `move`, `end`. The runner follows the
  /// pointer itself: a position read by Flutter is relative to a window
  /// that is moving under it.
  static const coreDrag = 'coreDrag';

  /// Window → runner: the rectangles that answer the pointer, as
  /// `[left, top, right, bottom, …]`; a click elsewhere is not ours.
  static const coreHit = 'coreHit';

  /// Window → runner: whether it may take the keyboard, `{on, now}`.
  static const coreKeyboard = 'coreKeyboard';
}

/// What the panel may ask the app to do.
abstract final class ControlAction {
  static const cancelTask = 'cancelTask';
  static const openRoute = 'openRoute';
  static const openProject = 'openProject';
  static const quit = 'quit';

  /// From the Core on the screen: listen once, as Ctrl+M does.
  static const coreTalk = 'coreTalk';

  /// From the Core (its menu, or Super+Esc): stop everything now — the
  /// voice, the capture, the chat's run, the hands.
  static const coreStop = 'coreStop';

  /// From the Core's menu: show the app's window with the chat.
  static const coreOpenChat = 'coreOpenChat';

  /// From the Core outside the window: «I am here, and I am the only one».
  static const coreHello = 'coreHello';

  /// Words written to the Core: `{text}`.
  static const coreSay = 'coreSay';

  /// The always-on ear, open or closed: `{on}`.
  static const coreEar = 'coreEar';

  /// A notice was read (`{id}`), or all of them.
  static const coreRead = 'coreRead';

  /// Open in the app what a notice is about: `{id}`.
  static const coreOpenNotice = 'coreOpenNotice';

  /// The answer to a plain question: `{request, option}`. Never to an
  /// approval (core_notices.dart, answerableHere).
  static const coreAnswer = 'coreAnswer';

  /// A button of an approval was pressed: `{request}`. From the Core's own
  /// window also `{yes, title, text}`; over the session bus those would
  /// prove nothing, and the app asks the shell (companionVerdict).
  static const coreVerdict = 'coreVerdict';

  /// «Progetto» and «Chat» in the Core's panel.
  static const coreNewProject = 'coreNewProject';
  static const coreNewChat = 'coreNewChat';

  /// The Core's own window: where the person put it and how they keep it,
  /// `{x, y, open, quiet}`. The app remembers it: the window's engine must
  /// not write the same preferences file.
  static const corePlaced = 'corePlaced';
}

/// The card, and the window around it: the margin is where the glow is
/// drawn. Same numbers as kWindowWidth/Height in the runner.
const kControlCenterCardSize = Size(420, 680);
const kControlCenterMargin = 16.0;
const kControlCenterWindowSize = Size(452, 712);

/// One part of the machine as the app reads it now («cpu», «memory»,
/// «gpu», «disk»): the number, its last minutes and one or two facts
/// already written in the app's language.
class ControlVital {
  final String part;

  /// Null: the part is not there or does not say (no GPU, no reading yet).
  final double? percent;

  /// A part that fills up (memory, disk) rather than works.
  final bool fills;
  final List<double> series;
  final List<String> facts;

  /// The one fact that fits under a gauge («54 °C», «39,6 GB / 64 GB»).
  final String? note;

  /// The GPU's memory pools as mini bars (the card's VRAM, the borrowed
  /// RAM); empty: the gauge shows [note] instead.
  final List<ControlPool> pools;

  const ControlVital({
    required this.part,
    required this.percent,
    required this.fills,
    this.series = const [],
    this.facts = const [],
    this.note,
    this.pools = const [],
  });

  Map<String, Object?> toJson() => {
    'part': part,
    'percent': percent,
    'fills': fills,
    'series': series,
    'facts': facts,
    'note': note,
    'pools': [for (final p in pools) p.toJson()],
  };

  static ControlVital? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final part = raw['part'];
    if (part is! String || part.isEmpty) return null;
    return ControlVital(
      part: part,
      percent: _double(raw['percent']),
      fills: raw['fills'] == true,
      series: [
        for (final v in _list(raw['series']))
          if (_double(v) != null) _double(v)!,
      ],
      facts: _strings(raw['facts']),
      note: _string(raw['note']),
      pools: [for (final p in _list(raw['pools'])) ?ControlPool.fromJson(p)],
    );
  }
}

/// One memory pool of the GPU under its gauge: a short name, how full it
/// is, and whether it is the slow one (borrowed RAM).
class ControlPool {
  final String label;
  final double percent;
  final bool slow;

  /// «22,0 GB / 32,0 GB», for screen readers and the tooltip.
  final String usedOf;

  const ControlPool({
    required this.label,
    required this.percent,
    required this.slow,
    required this.usedOf,
  });

  Map<String, Object?> toJson() => {
    'label': label,
    'percent': percent,
    'slow': slow,
    'usedOf': usedOf,
  };

  static ControlPool? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final label = _string(raw['label']);
    final percent = _double(raw['percent']);
    if (label == null || percent == null) return null;
    return ControlPool(
      label: label,
      percent: percent,
      slow: raw['slow'] == true,
      usedOf: _string(raw['usedOf']) ?? '',
    );
  }
}

/// A task of the background queue, as much as the panel shows of it.
class ControlTask {
  final String id;

  /// The first line of the request.
  final String title;
  final String? projectPath;

  /// `TaskStatus.name`: queued, running, needsInput, completed, failed…
  final String status;
  final int steps;

  /// What it is on now («Autopilota · segmento 2 di 8», the subtask of a
  /// team), when the app knows.
  final String? detail;
  final DateTime? startedAt;
  final DateTime? finishedAt;

  const ControlTask({
    required this.id,
    required this.title,
    required this.status,
    this.projectPath,
    this.steps = 0,
    this.detail,
    this.startedAt,
    this.finishedAt,
  });

  bool get running => status == 'running';
  bool get queued => status == 'queued';
  bool get needsInput => status == 'needsInput';

  /// Still the queue's business: it runs, waits its turn or waits for you.
  bool get open => running || queued || needsInput;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'project': projectPath,
    'status': status,
    'steps': steps,
    'detail': detail,
    'startedAt': startedAt?.millisecondsSinceEpoch,
    'finishedAt': finishedAt?.millisecondsSinceEpoch,
  };

  /// Null without an id: «Ferma» sends it back, and a row whose button
  /// stops nothing is worse than no row.
  static ControlTask? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return ControlTask(
      id: id,
      title: _string(raw['title']) ?? '',
      status: _string(raw['status']) ?? '',
      projectPath: _string(raw['project']),
      steps: _int(raw['steps']) ?? 0,
      detail: _string(raw['detail']),
      startedAt: _time(raw['startedAt']),
      finishedAt: _time(raw['finishedAt']),
    );
  }
}

/// Work that is not a task of the queue: the chat answering, a research,
/// an engine starting. Already in the app's words.
class ControlWork {
  final String label;
  final String state;

  const ControlWork({required this.label, required this.state});

  Map<String, Object?> toJson() => {'label': label, 'state': state};

  static ControlWork? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final label = _string(raw['label']);
    if (label == null) return null;
    return ControlWork(label: label, state: _string(raw['state']) ?? '');
  }
}

/// Everything the panel shows, as the app knows it at one instant.
class ControlPulse {
  /// The app's language («it», «en»…); null = the system's.
  final String? language;

  /// «Qwen», «Ollama»: the engine in use, and its model.
  final String engine;
  final String model;

  /// Tokens per second of the call that is streaming now.
  final double? speed;

  final List<ControlVital> vitals;
  final List<ControlTask> tasks;
  final List<ControlWork> work;

  /// Names of the linked phones and of the programs connected to the
  /// gateway (Claude Code, Claude Desktop).
  final List<String> phones;
  final List<String> clients;

  const ControlPulse({
    this.language,
    this.engine = '',
    this.model = '',
    this.speed,
    this.vitals = const [],
    this.tasks = const [],
    this.work = const [],
    this.phones = const [],
    this.clients = const [],
  });

  ControlVital? vital(String part) {
    for (final v in vitals) {
      if (v.part == part) return v;
    }
    return null;
  }

  Iterable<ControlTask> get openTasks => tasks.where((t) => t.open);

  /// Something is going on that a quit would cut.
  int get busyCount =>
      tasks.where((t) => t.running || t.queued).length + work.length;

  Map<String, Object?> toJson() => {
    'v': 1,
    'language': language,
    'engine': engine,
    'model': model,
    'speed': speed,
    'vitals': [for (final v in vitals) v.toJson()],
    'tasks': [for (final t in tasks) t.toJson()],
    'work': [for (final w in work) w.toJson()],
    'phones': phones,
    'clients': clients,
  };

  /// Reads a pulse back. Whatever is unreadable is left out, never thrown:
  /// the message came from another engine, and nobody here could catch it.
  static ControlPulse fromJson(Object? raw) {
    if (raw is! Map) return const ControlPulse();
    return ControlPulse(
      language: _string(raw['language']),
      engine: _string(raw['engine']) ?? '',
      model: _string(raw['model']) ?? '',
      speed: _double(raw['speed']),
      vitals: [
        for (final v in _list(raw['vitals']))
          if (ControlVital.fromJson(v) != null) ControlVital.fromJson(v)!,
      ],
      tasks: [
        for (final t in _list(raw['tasks']))
          if (ControlTask.fromJson(t) != null) ControlTask.fromJson(t)!,
      ],
      work: [
        for (final w in _list(raw['work']))
          if (ControlWork.fromJson(w) != null) ControlWork.fromJson(w)!,
      ],
      phones: _strings(raw['phones']),
      clients: _strings(raw['clients']),
    );
  }
}

/// A project with open work, for the panel's «Progetti» row.
class ControlProject {
  final String path;
  final String name;
  final int running;
  final int queued;
  final int needsInput;

  const ControlProject({
    required this.path,
    required this.name,
    this.running = 0,
    this.queued = 0,
    this.needsInput = 0,
  });

  int get total => running + queued + needsInput;
}

/// The projects the open tasks belong to, the busiest first. A task
/// without a project (the global sandbox) names none.
List<ControlProject> controlProjectsOf(Iterable<ControlTask> tasks) {
  final byPath = <String, List<ControlTask>>{};
  for (final t in tasks) {
    final path = t.projectPath;
    if (!t.open || path == null || path.isEmpty) continue;
    byPath.putIfAbsent(path, () => []).add(t);
  }
  final projects = [
    for (final MapEntry(key: path, value: list) in byPath.entries)
      ControlProject(
        path: path,
        name: projectNameOf(path),
        running: list.where((t) => t.running).length,
        queued: list.where((t) => t.queued).length,
        needsInput: list.where((t) => t.needsInput).length,
      ),
  ];
  projects.sort((a, b) {
    final byRunning = b.running.compareTo(a.running);
    if (byRunning != 0) return byRunning;
    final byTotal = b.total.compareTo(a.total);
    return byTotal != 0 ? byTotal : a.name.compareTo(b.name);
  });
  return projects;
}

/// The folder's name: what the app calls a project everywhere.
String projectNameOf(String path) {
  final parts = path
      .split(RegExp(r'[/\\]'))
      .where((p) => p.isNotEmpty)
      .toList();
  return parts.isEmpty ? path : parts.last;
}

String? _string(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is num ? v.toInt() : null;
double? _double(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
List<Object?> _list(Object? v) => v is List ? v : const [];
List<String> _strings(Object? v) => [
  for (final s in _list(v))
    if (s is String && s.isNotEmpty) s,
];
DateTime? _time(Object? v) =>
    v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
