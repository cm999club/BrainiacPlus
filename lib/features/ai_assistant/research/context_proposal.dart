import 'dart:convert';
import 'dart:io';

import '../services/project_skills_service.dart';
import 'context_field.dart';
import '../../../core/services/bookkeeping_io.dart';

/// Who produced a proposal: the research pipeline (web sources cited) or the
/// agent while working on the project.
enum ProposalOrigin { research, agent }

/// A change to one of the project's fields, waiting for the user. It carries
/// what the field said when the change was drafted ([baseContent], to spot
/// edits made since), the full new text ([content]), why ([rationale], with
/// `[n]` pointing into [sourceIds]) and the sources it rests on.
class ContextProposal {
  final String id;
  final ContextField field;

  /// The skill's name when [field] is [ContextField.skill], else null.
  final String? skill;
  final ProposalOrigin origin;

  /// What the user asked the research to look into, if anything.
  final String? focus;
  final DateTime createdAt;
  final String baseContent;
  final String content;
  final String rationale;

  /// Ids in the project's source registry, in citation order.
  final List<String> sourceIds;

  const ContextProposal({
    required this.id,
    required this.field,
    required this.origin,
    required this.createdAt,
    required this.baseContent,
    required this.content,
    required this.rationale,
    required this.sourceIds,
    this.skill,
    this.focus,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'field': field.wire,
    'skill': skill,
    'origin': origin.name,
    'focus': focus,
    'createdAt': createdAt.toIso8601String(),
    'baseContent': baseContent,
    'content': content,
    'rationale': rationale,
    'sourceIds': sourceIds,
  };

  /// Throws on an entry that could not be accepted later — an id that is not
  /// a plain file name, an unknown field, no text, a skill with no name. The
  /// service treats that as a damaged file and skips it.
  factory ContextProposal.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || !isSafeProposalId(id)) {
      throw FormatException('bad proposal id', id);
    }
    final field = contextFieldFromWire(json['field'] as String?);
    if (field == null) {
      throw FormatException('bad proposal field', json['field']);
    }
    final content = json['content'];
    if (content is! String) throw const FormatException('proposal has no text');
    final skill = json['skill'];
    if (skill != null && skill is! String) {
      throw FormatException('bad proposal skill', skill);
    }
    // The skill's file is named after its slug: a name that slugs down to
    // nothing could never be accepted.
    if (field == ContextField.skill &&
        ProjectSkillsService.slugify((skill as String?) ?? '').isEmpty) {
      throw const FormatException('skill proposal has no usable skill name');
    }
    final created = json['createdAt'];
    return ContextProposal(
      id: id,
      field: field,
      skill: skill as String?,
      origin: ProposalOrigin.values.firstWhere(
        (o) => o.name == json['origin'],
        orElse: () => ProposalOrigin.agent,
      ),
      focus: json['focus'] as String?,
      createdAt:
          (created is String ? DateTime.tryParse(created) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      baseContent: (json['baseContent'] as String?) ?? '',
      content: content,
      rationale: (json['rationale'] as String?) ?? '',
      sourceIds: ((json['sourceIds'] as List?) ?? const [])
          .whereType<String>()
          .toList(),
    );
  }
}

/// `prop-<microsecondsSinceEpoch>`.
String newProposalId(DateTime now) => 'prop-${now.microsecondsSinceEpoch}';

final _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// Whether [id] can be a file name under `.brainiac/proposals/` — no
/// separators, no leading dot — so a damaged or hostile file cannot make
/// the service write or delete anywhere else.
bool isSafeProposalId(String id) => _safeId.hasMatch(id);

/// The proposals waiting in a project, one file each in
/// `.brainiac/proposals/<id>.json`. Defensive sync IO like the sibling
/// project services: a missing folder reads as empty, a damaged file is
/// skipped, a write answers yes or no.
class ProjectProposalsService {
  const ProjectProposalsService();

  Directory dir(String projectPath) =>
      Directory('$projectPath/.brainiac/proposals');

  File _file(String projectPath, String id) =>
      File('${dir(projectPath).path}/$id.json');

  /// Every readable proposal, newest first. A file that is not JSON, is not
  /// a proposal, or whose id is not its own name (nothing could delete it)
  /// is skipped.
  List<ContextProposal> list(String projectPath) {
    final out = <ContextProposal>[];
    try {
      final d = dir(projectPath);
      if (!d.existsSync()) return const [];
      for (final entry in d.listSync()) {
        if (entry is! File || !entry.path.endsWith('.json')) continue;
        try {
          final decoded = jsonDecode(entry.readAsStringSync());
          final p = ContextProposal.fromJson(
            Map<String, dynamic>.from(decoded as Map),
          );
          if ('${p.id}.json' != entry.uri.pathSegments.last) continue;
          out.add(p);
        } catch (_) {
          // One damaged file must not hide the others.
        }
      }
    } catch (_) {
      return const [];
    }
    out.sort((a, b) {
      final byDate = b.createdAt.compareTo(a.createdAt);
      return byDate != 0 ? byDate : b.id.compareTo(a.id);
    });
    return out;
  }

  /// The proposals for one field, newest first. For [ContextField.skill],
  /// [skill] narrows to that skill (compared by slug, like the skill's
  /// file); without it every skill proposal comes.
  List<ContextProposal> forField(
    String projectPath,
    ContextField field, {
    String? skill,
  }) {
    final slug = skill == null ? null : ProjectSkillsService.slugify(skill);
    return [
      for (final p in list(projectPath))
        if (p.field == field &&
            (field != ContextField.skill ||
                slug == null ||
                ProjectSkillsService.slugify(p.skill ?? '') == slug))
          p,
    ];
  }

  /// Writes the proposal to `<id>.json`. False — and nothing written — when
  /// [list] would skip the file: an id that is not a file name, a skill with
  /// no usable name, anything that does not read back through
  /// [ContextProposal.fromJson]. A proposal the user could never see is
  /// refused here, where the caller still knows.
  bool save(String projectPath, ContextProposal p) {
    try {
      final text = const JsonEncoder.withIndent('  ').convert(p.toJson());
      ContextProposal.fromJson(
        Map<String, dynamic>.from(jsonDecode(text) as Map),
      );
      final f = _file(projectPath, p.id);
      writeBookkeepingFile(f.path, text);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// True when no file is left under [id] (also when there never was one).
  bool delete(String projectPath, String id) {
    if (!isSafeProposalId(id)) return false;
    try {
      final f = _file(projectPath, id);
      if (f.existsSync()) f.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }
}
