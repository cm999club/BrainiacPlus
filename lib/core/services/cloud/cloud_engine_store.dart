/// Which projects use a cloud engine, and how (spec
/// 2026-11-20-cloud-engine-keys, §6.2). The file is
/// `~/.brainiac/cloud_engines.json`, never the project's `.brainiac/`,
/// where agents write: only the app writes it, when the person acts.
///
/// Same shape as `ProjectApprovals` (`approvals.json`): a schema number
/// and one entry per project path, a temporary file then a rename, an
/// unreadable file read as empty. Two differences: the project's path is
/// normalised, and the file is only its owner's (0600).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../model_params/model_profile.dart' show ParamLimits;
import 'cloud_provider.dart';
import '../private_file.dart' show narrowToOwnerSync;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// One project's cloud engine.
class ProjectCloudEngine {
  const ProjectCloudEngine({
    required this.provider,
    required this.model,
    this.capUsd = kCloudDefaultCapUsd,
    this.contextChars = kCloudDefaultContextChars,
    this.refusalFallback = true,
    required this.acceptedAt,
    this.localUntil,
    this.warnedMonth,
  });

  final CloudProviderId provider;
  final String model;

  /// The monthly cap, in dollars.
  final double capUsd;

  /// How much conversation an agent call sends, in characters.
  final int contextChars;

  /// The server-side refusal fallback, where the model has it.
  final bool refusalFallback;

  /// When the person accepted «Cosa esce dalla macchina».
  final DateTime acceptedAt;

  /// «Continua in locale questo mese»: until this instant the project uses
  /// the app's engine.
  final DateTime? localUntil;

  /// The month (`yyyy-MM`) the 80 % warning was given for.
  final String? warnedMonth;

  /// Whether the project is on the app's engine at [now].
  bool localNow(DateTime now) =>
      localUntil != null && now.isBefore(localUntil!);

  ProjectCloudEngine copyWith({
    CloudProviderId? provider,
    String? model,
    double? capUsd,
    int? contextChars,
    bool? refusalFallback,
    DateTime? acceptedAt,
    DateTime? localUntil,
    bool clearLocalUntil = false,
    String? warnedMonth,
  }) => ProjectCloudEngine(
    provider: provider ?? this.provider,
    model: model ?? this.model,
    capUsd: capUsd ?? this.capUsd,
    contextChars: contextChars ?? this.contextChars,
    refusalFallback: refusalFallback ?? this.refusalFallback,
    acceptedAt: acceptedAt ?? this.acceptedAt,
    localUntil: clearLocalUntil ? null : (localUntil ?? this.localUntil),
    warnedMonth: warnedMonth ?? this.warnedMonth,
  );

  Map<String, Object?> toJson() => {
    'provider': provider.name,
    'model': model,
    'capUsd': capUsd,
    'contextChars': contextChars,
    'refusalFallback': refusalFallback,
    'acceptedAt': acceptedAt.toIso8601String(),
    'localUntil': ?localUntil?.toIso8601String(),
    'warnedMonth': ?warnedMonth,
  };

  /// Lenient: an entry from another build that does not read — an unknown
  /// service, no model, no acceptance — is no engine, never an exception.
  static ProjectCloudEngine? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final provider = CloudProviderId.values
        .where((v) => v.name == raw['provider'])
        .firstOrNull;
    final model = raw['model'];
    final accepted = DateTime.tryParse('${raw['acceptedAt']}');
    if (provider == null || model is! String || model.trim().isEmpty) {
      return null;
    }
    if (accepted == null) return null;
    final cap = raw['capUsd'];
    final chars = raw['contextChars'];
    final until = raw['localUntil'];
    final warned = raw['warnedMonth'];
    return ProjectCloudEngine(
      provider: provider,
      model: model.trim(),
      capUsd: cap is num && cap > 0 ? cap.toDouble() : kCloudDefaultCapUsd,
      contextChars: chars is num
          ? ParamLimits.contextChars.clampInt(chars)
          : kCloudDefaultContextChars,
      refusalFallback: raw['refusalFallback'] is bool
          ? raw['refusalFallback'] as bool
          : true,
      acceptedAt: accepted,
      localUntil: until is String ? DateTime.tryParse(until) : null,
      warnedMonth: warned is String ? warned : null,
    );
  }
}

class CloudEngineStore {
  const CloudEngineStore({this.home});

  static const int schemaVersion = 1;

  /// Null = `$HOME`.
  final String? home;

  File get file =>
      File('${home ?? userHomeDir() ?? ''}/.brainiac/cloud_engines.json');

  /// The key of [projectPath]: `/a/b/`, `/a/x/../b`, `/a/b` and a link to
  /// it are one. Links are resolved once per path: the ledger asks for
  /// every record.
  static String keyFor(String projectPath) {
    final normal = p.normalize(p.absolute(projectPath));
    return _resolved[normal] ??= _resolve(normal);
  }

  static final Map<String, String> _resolved = {};

  static String _resolve(String normal) {
    try {
      final dir = Directory(normal);
      if (dir.existsSync()) return p.normalize(dir.resolveSymbolicLinksSync());
    } catch (_) {
      // Unreadable: the written path is the key.
    }
    return normal;
  }

  /// Whether the file on disk was written by a newer version of the app: it
  /// is read as empty and never overwritten, so going back to an older
  /// version does not lose the other projects' choices.
  bool _newerOnDisk() {
    try {
      if (!file.existsSync()) return false;
      final json = jsonDecode(file.readAsStringSync());
      final schema = json is Map ? json['schema'] : null;
      return schema is int && schema > schemaVersion;
    } catch (_) {
      return false;
    }
  }

  Map<String, Object?> _readRaw() {
    try {
      if (!file.existsSync()) return {};
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map || json['schema'] != schemaVersion) return {};
      final projects = json['projects'];
      if (projects is! Map) return {};
      return {
        for (final e in projects.entries)
          if (e.key is String) e.key as String: e.value,
      };
    } catch (_) {
      return {};
    }
  }

  /// Every project with a cloud engine; entries that do not read are
  /// skipped.
  Map<String, ProjectCloudEngine> readAll() {
    final out = <String, ProjectCloudEngine>{};
    for (final e in _readRaw().entries) {
      final engine = ProjectCloudEngine.tryParse(e.value);
      if (engine != null) out[keyFor(e.key)] = engine;
    }
    return out;
  }

  ProjectCloudEngine? read(String projectPath) =>
      readAll()[keyFor(projectPath)];

  /// [engine] for [projectPath]; null removes it. False when the file could
  /// not be written (the previous one is intact).
  bool write(String projectPath, ProjectCloudEngine? engine) {
    if (_newerOnDisk()) return false;
    final projects = _readRaw();
    final key = keyFor(projectPath);
    projects.removeWhere((k, _) => keyFor(k) == key);
    if (engine != null) projects[key] = engine.toJson();
    final tmp = File('${file.path}.tmp');
    try {
      file.parent.createSync(recursive: true);
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent(
          '  ',
        ).convert({'schema': schemaVersion, 'projects': projects}),
        flush: true,
      );
      // The chmod of the system folders (review of 7a8aa9c6, merge-5).
      if (!narrowToOwnerSync(tmp.path, '600')) {
        tmp.deleteSync();
        return false;
      }
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      if (tmp.existsSync()) tmp.deleteSync();
      return false;
    }
  }
}
