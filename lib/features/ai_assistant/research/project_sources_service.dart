import 'dart:convert';
import 'dart:io';

import '../../../core/services/bookkeeping_io.dart';

/// What the research pipeline hands over for a page it read: the address, the
/// page title, which search backend found it and a short excerpt. The service
/// turns it into a [ProjectSource] (id, date, links).
class SourceDraft {
  final String url;
  final String title;
  final String provider;
  final String excerpt;

  const SourceDraft({
    required this.url,
    required this.title,
    required this.provider,
    this.excerpt = '',
  });
}

/// A web source kept in `.brainiac/sources.json`: cited by one or more
/// proposals ([usedBy] holds their ids) or added by hand (`provider ==
/// 'manual'`, which no proposal ever takes away).
class ProjectSource {
  /// Identity of the page, derived from its URL (`src-` + 8 hex chars, see
  /// [ProjectSourcesService.idFor]; `-2`, `-3`… only when two different URLs
  /// hash alike). It is never reused for another page after a delete, and a
  /// page removed and added again gets it back: proposals cite sources by
  /// this id.
  final String id;
  final String url;
  final String title;
  final String provider;
  final DateTime addedAt;
  final String excerpt;
  final List<String> usedBy;

  const ProjectSource({
    required this.id,
    required this.url,
    required this.title,
    required this.provider,
    required this.addedAt,
    this.excerpt = '',
    this.usedBy = const [],
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'title': title,
    'provider': provider,
    'addedAt': addedAt.toIso8601String(),
    'excerpt': excerpt,
    'usedBy': usedBy,
  };

  /// Throws on an entry without a text `id` or `url`: the service treats
  /// that as a damaged entry instead of inventing one.
  factory ProjectSource.fromJson(Map<String, dynamic> json) {
    final added = json['addedAt'];
    return ProjectSource(
      id: json['id'] as String,
      url: json['url'] as String,
      title: (json['title'] as String?) ?? '',
      provider: (json['provider'] as String?) ?? '',
      addedAt:
          (added is String ? DateTime.tryParse(added) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      excerpt: (json['excerpt'] as String?) ?? '',
      usedBy: ((json['usedBy'] as List?) ?? const [])
          .whereType<String>()
          .toList(),
    );
  }

  ProjectSource copyWith({List<String>? usedBy, String? excerpt}) =>
      ProjectSource(
        id: id,
        url: url,
        title: title,
        provider: provider,
        addedAt: addedAt,
        excerpt: excerpt ?? this.excerpt,
        usedBy: usedBy ?? this.usedBy,
      );
}

/// The project's source registry, `.brainiac/sources.json`: a JSON list of
/// [ProjectSource]. Defensive sync IO like the sibling project services:
/// a missing or unreadable file reads as empty, a write that fails returns
/// quietly (the panel re-reads and shows what is really on disk).
class ProjectSourcesService {
  /// Longest excerpt kept per source; longer ones are cut.
  static const maxExcerpt = 600;

  /// Provider of a source the user added by hand.
  static const manualProvider = 'manual';

  const ProjectSourcesService();

  /// FNV-1a 32 of the URL's UTF-8 bytes: `src-` + 8 lowercase hex chars.
  static String idFor(String url) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(url)) {
      h ^= b;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return 'src-${h.toRadixString(16).padLeft(8, '0')}';
  }

  File file(String projectPath) => File('$projectPath/.brainiac/sources.json');

  /// Sources in insertion order. `[]` when the file is missing or corrupt.
  List<ProjectSource> list(String projectPath) => _load(projectPath).sources;

  /// Registers what the pipeline read. A URL already in the registry is
  /// merged, not duplicated: [usedBy] joins its list and a non-empty excerpt
  /// fills an empty one. Reads once, writes once. Returns the sources the
  /// drafts ended up as, in draft order.
  List<ProjectSource> addAll(
    String projectPath,
    List<SourceDraft> drafts, {
    String? usedBy,
    DateTime? now,
  }) {
    final loaded = _load(projectPath);
    final sources = [...loaded.sources];
    final touched = <String>[]; // ids, in draft order, no repeats

    for (final draft in drafts) {
      final url = draft.url.trim();
      if (url.isEmpty) continue;
      final excerpt = _cap(draft.excerpt.trim());
      final at = sources.indexWhere((s) => s.url == url);
      if (at >= 0) {
        final old = sources[at];
        var merged = old;
        if (usedBy != null && !old.usedBy.contains(usedBy)) {
          merged = merged.copyWith(usedBy: [...old.usedBy, usedBy]);
        }
        if (old.excerpt.isEmpty && excerpt.isNotEmpty) {
          merged = merged.copyWith(excerpt: excerpt);
        }
        // A URL the user adds by hand must survive the proposals that found
        // it first: it takes the «manual» provider, which releaseProposal
        // never drops.
        if (draft.provider == manualProvider &&
            old.provider != manualProvider) {
          merged = ProjectSource(
            id: merged.id,
            url: merged.url,
            title: merged.title,
            provider: manualProvider,
            addedAt: merged.addedAt,
            excerpt: merged.excerpt,
            usedBy: merged.usedBy,
          );
        }
        sources[at] = merged;
        if (!touched.contains(old.id)) touched.add(old.id);
      } else {
        final source = ProjectSource(
          id: _freeId(sources, url),
          url: url,
          title: draft.title,
          provider: draft.provider,
          addedAt: now ?? DateTime.now(),
          excerpt: excerpt,
          usedBy: usedBy == null ? const [] : [usedBy],
        );
        sources.add(source);
        touched.add(source.id);
      }
    }

    if (touched.isEmpty) return const [];
    _write(projectPath, sources, damaged: loaded.damaged);
    return [for (final id in touched) sources.firstWhere((s) => s.id == id)];
  }

  /// Removes one source. False when the id is unknown or the write failed.
  bool remove(String projectPath, String id) {
    final loaded = _load(projectPath);
    final kept = loaded.sources.where((s) => s.id != id).toList();
    if (kept.length == loaded.sources.length) return false;
    return _write(projectPath, kept, damaged: loaded.damaged);
  }

  /// Puts back a source just removed, where it was ([at]), as it was. False
  /// when its page is in the registry again or the write failed.
  bool restore(String projectPath, ProjectSource source, {required int at}) {
    final loaded = _load(projectPath);
    if (loaded.sources.any((s) => s.id == source.id || s.url == source.url)) {
      return false;
    }
    final sources = [...loaded.sources]
      ..insert(at.clamp(0, loaded.sources.length), source);
    return _write(projectPath, sources, damaged: loaded.damaged);
  }

  /// A proposal was discarded or replaced: it stops citing its sources. The
  /// ones nobody cites any more go with it — except the user's own.
  void releaseProposal(String projectPath, String proposalId) {
    final loaded = _load(projectPath);
    var changed = false;
    final kept = <ProjectSource>[];
    for (final s in loaded.sources) {
      if (!s.usedBy.contains(proposalId)) {
        kept.add(s);
        continue;
      }
      changed = true;
      final rest = s.usedBy.where((p) => p != proposalId).toList();
      if (rest.isEmpty && s.provider != manualProvider) continue;
      kept.add(s.copyWith(usedBy: rest));
    }
    if (changed) _write(projectPath, kept, damaged: loaded.damaged);
  }

  // --- storage --------------------------------------------------------------

  /// Reads the registry. [_Loaded.damaged] is true when the file could not be
  /// fully understood: the whole file (not JSON, not a list) or some entries.
  /// The good entries are still returned; a write sets the old file aside
  /// first so nothing the user might want back is overwritten.
  _Loaded _load(String projectPath) {
    try {
      final f = file(projectPath);
      if (!f.existsSync()) return const _Loaded([], damaged: false);
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const _Loaded([], damaged: true);
      final sources = <ProjectSource>[];
      var damaged = false;
      for (final entry in decoded) {
        try {
          sources.add(
            ProjectSource.fromJson(Map<String, dynamic>.from(entry as Map)),
          );
        } catch (_) {
          damaged = true; // skip one bad entry rather than hiding them all
        }
      }
      return _Loaded(sources, damaged: damaged);
    } catch (_) {
      // Unreadable or not JSON. If the file exists, a write must not bury it.
      return const _Loaded([], damaged: true);
    }
  }

  /// False when the file could not be written.
  bool _write(
    String projectPath,
    List<ProjectSource> sources, {
    required bool damaged,
  }) {
    try {
      final f = file(projectPath);
      f.parent.createSync(recursive: true);
      if (damaged &&
          FileSystemEntity.typeSync(f.path, followLinks: false) ==
              FileSystemEntityType.file) {
        f.renameSync(
          '${f.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}',
        );
      }
      writeBookkeepingFile(
        f.path,
        const JsonEncoder.withIndent(
          '  ',
        ).convert([for (final s in sources) s.toJson()]),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The URL's id, or the first `<id>-N` (N from 2) not held by another page.
  static String _freeId(List<ProjectSource> sources, String url) {
    final base = idFor(url);
    var candidate = base;
    for (var n = 2; sources.any((s) => s.id == candidate); n++) {
      candidate = '$base-$n';
    }
    return candidate;
  }

  static String _cap(String text) {
    if (text.length <= maxExcerpt) return text;
    var end = maxExcerpt;
    // Do not cut a surrogate pair in half.
    if (text.codeUnitAt(end - 1) >= 0xD800 &&
        text.codeUnitAt(end - 1) <= 0xDBFF) {
      end--;
    }
    return text.substring(0, end);
  }
}

class _Loaded {
  final List<ProjectSource> sources;
  final bool damaged;
  const _Loaded(this.sources, {required this.damaged});
}
