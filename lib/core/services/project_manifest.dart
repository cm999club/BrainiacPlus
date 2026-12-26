import 'dart:convert';
import 'dart:io';

import '../project_recipes/plan_recipe.dart';
import '../project_recipes/recipe.dart';
import 'project_kind.dart';
import 'stack_detector.dart';
import 'bookkeeping_io.dart';

/// `<project>/.brainiac/project.json`: what a project created from a recipe
/// IS (type, recipe, kind) and how it runs — a snapshot of the recipe at
/// creation time, so a later change to the catalogue never changes what an
/// existing project's «Avvia» does. Projects without one keep the kind's
/// default commands.
class ProjectManifest {
  static const schemaVersion = 1;

  final String type;
  final String recipe;
  final ProjectKind kind;
  final RunShape shape;
  final int? port;
  final List<String> targets;

  /// Shell commands run inside the project folder. Null = not available.
  final String? run;
  final String? build;
  final String? test;
  final String? verify;
  final String? clean;

  /// Where a server is opened: always http://127.0.0.1 or localhost.
  final String? open;

  /// The «Primi passi» card was dismissed.
  final bool onboarded;

  /// The project's PostgreSQL (Docker, 127.0.0.1) listens here; null when
  /// it has none.
  final int? postgresPort;

  /// What the person set out to make: a `ProjectOutcome` id (`reel`,
  /// `site`…). Null for a project made without choosing one, or by a
  /// version that did not have them.
  final String? outcome;

  /// The project's name in the person's words («Caffè del mattino»), where
  /// the folder's is `caffe_del_mattino`. Null = the folder's name.
  final String? title;

  const ProjectManifest({
    required this.type,
    required this.recipe,
    required this.kind,
    this.shape = RunShape.none,
    this.port,
    this.targets = const [],
    this.run,
    this.build,
    this.test,
    this.verify,
    this.clean,
    this.open,
    this.onboarded = false,
    this.postgresPort,
    this.outcome,
    this.title,
  });

  /// The snapshot for a project just created from [plan].
  factory ProjectManifest.fromPlan(
    RecipePlan plan, {
    String? outcome,
    String? title,
  }) {
    final r = plan.recipe;
    return ProjectManifest(
      type: r.type.name,
      recipe: r.id,
      kind: r.kind,
      shape: r.shape,
      port: plan.port,
      targets: r.targets,
      run: plan.command(r.run),
      build: plan.command(r.build),
      test: plan.command(r.test),
      verify: plan.command(r.verify),
      clean: plan.command(r.clean),
      open: r.openPath == null || plan.port == null
          ? null
          : 'http://127.0.0.1:${plan.port}${r.openPath}',
      outcome: outcome,
      title: cleanTitle(title),
    );
  }

  /// The longest name a project is shown with.
  static const maxTitle = 80;

  /// What a name never shows: controls, and the characters that turn or hide
  /// text. The joiner stays, it holds emoji together.
  static final _unseen = RegExp(r'(?!\u200D)[\p{Cc}\p{Cf}]', unicode: true);

  /// [raw] as a project's name: one line, only what can be seen, at most
  /// [maxTitle] characters. Null when nothing is left. The file travels with
  /// the project, and a project can come from anyone.
  static String? cleanTitle(String? raw) {
    if (raw == null) return null;
    final line = raw
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(_unseen, '')
        .trim();
    if (line.isEmpty) return null;
    final runes = line.runes;
    return runes.length <= maxTitle
        ? line
        : String.fromCharCodes(runes.take(maxTitle)).trim();
  }

  /// The snapshot for an existing project the user adopted («Usa questi
  /// comandi»): its detected stack, the port fixed. Already onboarded —
  /// «Primi passi» is for projects the wizard just made.
  factory ProjectManifest.fromStack(DetectedStack stack, {int? port}) {
    final p = stack.needsPort ? port : null;
    return ProjectManifest(
      type: stack.type.name,
      recipe: 'adopted.${stack.id}',
      kind: stack.kind,
      shape: stack.shape,
      port: p,
      targets: stack.targets,
      run: fillPort(stack.run, p),
      build: fillPort(stack.build, p),
      test: fillPort(stack.test, p),
      verify: fillPort(stack.verify, p),
      clean: fillPort(stack.clean, p),
      open: p == null || stack.shape != RunShape.server
          ? null
          : 'http://127.0.0.1:$p${stack.openPath ?? '/'}',
      onboarded: true,
    );
  }

  /// A copy with the given fields replaced; left out means kept. A `null`
  /// cannot say «none» for the optional commands, the address and the ports,
  /// so each has a `clear…` flag that does.
  ProjectManifest copyWith({
    String? type,
    String? recipe,
    ProjectKind? kind,
    RunShape? shape,
    int? port,
    List<String>? targets,
    String? run,
    String? build,
    String? test,
    String? verify,
    String? clean,
    String? open,
    bool? onboarded,
    int? postgresPort,
    String? outcome,
    String? title,
    bool clearPort = false,
    bool clearRun = false,
    bool clearBuild = false,
    bool clearTest = false,
    bool clearVerify = false,
    bool clearClean = false,
    bool clearOpen = false,
    bool clearPostgresPort = false,
  }) => ProjectManifest(
    type: type ?? this.type,
    recipe: recipe ?? this.recipe,
    kind: kind ?? this.kind,
    shape: shape ?? this.shape,
    port: clearPort ? null : port ?? this.port,
    targets: targets ?? this.targets,
    run: clearRun ? null : run ?? this.run,
    build: clearBuild ? null : build ?? this.build,
    test: clearTest ? null : test ?? this.test,
    verify: clearVerify ? null : verify ?? this.verify,
    clean: clearClean ? null : clean ?? this.clean,
    open: clearOpen ? null : open ?? this.open,
    onboarded: onboarded ?? this.onboarded,
    postgresPort: clearPostgresPort ? null : postgresPort ?? this.postgresPort,
    outcome: outcome ?? this.outcome,
    title: title ?? this.title,
  );

  Map<String, dynamic> toJson() => {
    'schema': schemaVersion,
    'type': type,
    'recipe': recipe,
    'kind': kind.name,
    'shape': shape.name,
    'port': port,
    'targets': targets,
    'run': run,
    'build': build,
    'test': test,
    'verify': verify,
    'clean': clean,
    'open': open,
    'onboarded': onboarded,
    'postgresPort': ?postgresPort,
    'outcome': ?outcome,
    'title': ?title,
  };

  /// Null for anything that isn't a manifest this version understands: the
  /// project then falls back to its kind, never to half-read commands.
  static ProjectManifest? tryFromJson(Object? json) {
    if (json is! Map) return null;
    if (json['schema'] != schemaVersion) return null;
    String? str(String k) => json[k] is String ? json[k] as String : null;
    final kind = ProjectKind.values.where((k) => k.name == json['kind']);
    final type = str('type'), recipe = str('recipe');
    if (kind.isEmpty || type == null || recipe == null) return null;
    final shape = RunShape.values.where((s) => s.name == json['shape']);
    final port = json['port'];
    final targets = json['targets'];
    return ProjectManifest(
      type: type,
      recipe: recipe,
      kind: kind.first,
      shape: shape.isEmpty ? RunShape.none : shape.first,
      port: port is int && port > 0 && port < 65536 ? port : null,
      targets: targets is List
          ? targets.whereType<String>().toList()
          : const [],
      run: str('run'),
      build: str('build'),
      test: str('test'),
      verify: str('verify'),
      clean: str('clean'),
      open: str('open'),
      onboarded: json['onboarded'] == true,
      postgresPort: json['postgresPort'] is int
          ? json['postgresPort'] as int
          : null,
      outcome: str('outcome'),
      title: cleanTitle(str('title')),
    );
  }

  static File fileFor(String projectPath) =>
      File('$projectPath/.brainiac/project.json');

  static ProjectManifest? load(String projectPath) {
    try {
      final f = fileFor(projectPath);
      if (!f.existsSync()) return null;
      return tryFromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  void save(String projectPath) {
    final f = fileFor(projectPath);
    writeBookkeepingFile(
      f.path,
      const JsonEncoder.withIndent('  ').convert(toJson()),
    );
  }
}

/// True for the only URLs a project may ask the app to open: plain http on
/// the loopback. Anything else in a manifest is ignored.
bool isLoopbackUrl(String? url) {
  if (url == null) return false;
  final u = Uri.tryParse(url);
  return u != null &&
      u.scheme == 'http' &&
      (u.host == '127.0.0.1' || u.host == 'localhost') &&
      u.userInfo.isEmpty;
}
