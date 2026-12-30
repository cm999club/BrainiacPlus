// Pure Dart: what the console knows about the service it is running — which
// one, on what address, since when, what is wrong with it.

import '../../../core/services/project_kind.dart';

/// The services the console treats by name; the others get the common ones.
enum ServiceKind {
  vite,
  next,
  nuxt,
  astro,
  angular,
  node,
  flutter,
  dart,
  python,
  java,
  go,
  rust,
  blood,
  docker,
  site,
  other;

  /// The service of a detected stack (`node.vite`, `python.django`…) or,
  /// without one, of the project's language.
  static ServiceKind of(String? stackId, ProjectKind kind) => switch (stackId) {
    'node.vite' => vite,
    'node.next' => next,
    'node.nuxt' => nuxt,
    'node.astro' => astro,
    'node.angular' => angular,
    'web.static' => site,
    _ => switch (kind) {
      ProjectKind.flutter => flutter,
      ProjectKind.dart => dart,
      ProjectKind.node => node,
      ProjectKind.python => python,
      ProjectKind.java => java,
      ProjectKind.go => go,
      ProjectKind.rust => rust,
      ProjectKind.blood => blood,
      ProjectKind.web => site,
      _ => other,
    },
  };

  /// True when the service listens to keys on its input: `flutter run` reads
  /// them from a pipe too, Vite only from a real terminal.
  bool get hotReloads => this == flutter;
}

/// A problem the console recognises, with what gets out of it.
enum ConsoleTrouble {
  /// The packages the project names are not in its folder.
  packagesMissing,

  /// Another program is on the port.
  portBusy,

  /// The program that runs the project is not on this computer.
  toolMissing,
}

final _address = RegExp(
  r'https?://(?:127\.0\.0\.1|localhost|0\.0\.0\.0|\[::1?\])(?::\d{1,5})?'
  r'''[^\s"'<>)\]]*''',
);
final _devToolsLine = RegExp(
  r'DevTools|VM Service|Observatory|debugger',
  caseSensitive: false,
);
final _version = RegExp(
  r'(?:\bVITE\s+v|\bNext\.js\s+|\bNuxt\s+|\bastro\s+v|\bDjango version\s+'
  r'|:: Spring Boot ::\s+\(v)(\d+\.\d+(?:\.\d+)?)',
  caseSensitive: false,
);
final _readyIn = RegExp(
  r'\bready (?:in|started in)\s+(\d+(?:\.\d+)?)\s*(ms|s)\b'
  r'|\bStarted \w+ in (\d+(?:\.\d+)?) (seconds)',
  caseSensitive: false,
);
final _ready = RegExp(
  r'Flutter run key commands|Uvicorn running on|Running on http'
  r'|Starting development server at|Serving HTTP on|Local:\s+http'
  r'|\blistening (?:on|at)\b|Application startup complete',
  caseSensitive: false,
);
final _portBusy = RegExp(
  r'EADDRINUSE|address already in use|Port \d+ is (?:already )?in use'
  r'|Only one usage of each socket address',
  caseSensitive: false,
);
final _portNamed = RegExp(
  r'EADDRINUSE.*?:(\d{2,5})\b|\bPort (\d{2,5}) is'
  r'|address already in use.*?:(\d{2,5})\b|:(\d{2,5}).*address already in use',
  caseSensitive: false,
);

/// The port a line says is taken; null when it says none.
int? portTakenIn(String line) {
  if (!_portBusy.hasMatch(line)) return null;
  final m = _portNamed.firstMatch(line);
  if (m == null) return null;
  return int.tryParse(
    m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4) ?? '',
  );
}

final _packagesMissing = RegExp(
  r"Cannot find (?:module|package) '[^./\\]"
  // «python3: No module named flask» is what `python3 -m flask` says.
  r'|(?:ModuleNotFoundError|python[\w.]*): No module named (?!pip\b)'
  r'|Failed to resolve import "[^./]'
  r'|node_modules (?:is )?missing|Run "?(?:flutter|dart) pub get'
  r'|no required module provides package',
);
final _toolMissing = RegExp(
  r'^(?:/?[\w./]*(?:bash|sh): (?:line \d+: )?)([\w.+-]+): '
  r'(?:command )?not found',
);
final _tidyEnd = RegExp(r'[.,;:]+$');

/// What the output has said so far.
class ServiceFacts {
  /// The version the service names itself with.
  final String? version;

  /// Where it answers, as a person opens it (never `0.0.0.0`).
  final String? url;

  /// Flutter's DevTools.
  final String? devToolsUrl;

  /// How long it said it took to start.
  final Duration? readyIn;
  final bool ready;
  final ConsoleTrouble? trouble;

  /// The program [ConsoleTrouble.toolMissing] is about.
  final String? missingTool;

  const ServiceFacts({
    this.version,
    this.url,
    this.devToolsUrl,
    this.readyIn,
    this.ready = false,
    this.trouble,
    this.missingTool,
  });

  /// The facts after one more [line].
  ServiceFacts after(String line) {
    if (line.trim().isEmpty) return this;
    var url = this.url, devTools = devToolsUrl;
    final found = _address
        .firstMatch(line)
        ?.group(0)!
        .replaceFirst(RegExp(r'0\.0\.0\.0|\[::1?\]'), '127.0.0.1')
        .replaceFirst(_tidyEnd, '');
    if (found != null) {
      if (_devToolsLine.hasMatch(line)) {
        if (line.contains('DevTools')) devTools ??= found;
      } else {
        url ??= found;
      }
    }
    final ms = _readyIn.firstMatch(line);
    Duration? took;
    if (ms != null) {
      final n = double.parse(ms.group(1) ?? ms.group(3)!);
      final millis = (ms.group(2) ?? 's').toLowerCase() == 'ms' ? n : n * 1000;
      took = Duration(microseconds: (millis * 1000).round());
    }
    final tool = _toolMissing.firstMatch(line)?.group(1);
    return ServiceFacts(
      version: version ?? _version.firstMatch(line)?.group(1),
      url: url,
      devToolsUrl: devTools,
      readyIn: readyIn ?? took,
      ready: ready || took != null || _ready.hasMatch(line),
      trouble:
          trouble ??
          (tool != null
              ? ConsoleTrouble.toolMissing
              : _portBusy.hasMatch(line)
              ? ConsoleTrouble.portBusy
              : _packagesMissing.hasMatch(line)
              ? ConsoleTrouble.packagesMissing
              : null),
      missingTool: missingTool ?? tool,
    );
  }
}

/// «1 h 04 min», «3 min 09 s», «12 s»: how long something has been running.
String runningFor(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  if (d.inHours > 0) return '${d.inHours} h ${two(d.inMinutes % 60)} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min ${two(d.inSeconds % 60)} s';
  return '${d.inSeconds < 0 ? 0 : d.inSeconds} s';
}

/// «89 ms», «1.4 s».
String tookLabel(Duration d) => d.inMilliseconds < 1000
    ? '${d.inMilliseconds} ms'
    : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
