import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/ai_chat_controller.dart'
    show activeProjectProvider, agentRegistryProvider;
import '../models/agent_profile.dart';
import '../models/chat_composition.dart';
import '../providers/skill_catalog_provider.dart';
import 'agent_labels_it.dart';
import 'skill_catalog.dart';

/// One row in the `@`-mention picker: a thing the user can pull into a message
/// as context (a file, a domain agent, a skill).
class MentionCandidate {
  final AttachmentKind kind;

  /// Machine-facing reference stored on the resulting [ChatAttachment].
  final String value;

  /// Primary text shown in the picker.
  final String label;

  /// Optional secondary text (a path, a description).
  final String? sublabel;

  /// The catalogue entry behind a skill row.
  final SkillEntry? skill;

  const MentionCandidate({
    required this.kind,
    required this.value,
    required this.label,
    this.sublabel,
    this.skill,
  });

  /// The chip stays compact: files/images shorten to their basename and
  /// agents/skills/links show their reference, so the friendly picker [label]
  /// is intentionally dropped here.
  ChatAttachment toAttachment() => switch (skill) {
    final entry? => skillChip(entry),
    null => ChatAttachment(kind: kind, value: value),
  };
}

/// Answers "what can I mention with `@` here?" — files in the current
/// project/workspace, the domain agents, and the skills the assistant knows.
/// Kept as a plain, injectable object (no I/O in [query]) so ranking is unit
/// tested without touching the disk.
class MentionSource {
  final List<AgentProfile> agents;

  /// The active project's skill catalogue (its skills, MCP prompts).
  final List<SkillEntry> skills;

  /// Project-relative file paths (e.g. `lib/features/dashboard/x.dart`).
  final List<String> files;

  const MentionSource({
    this.agents = const [],
    this.skills = const [],
    this.files = const [],
  });

  /// Candidates matching [raw] (case-insensitive substring), best matches
  /// first. An empty query returns a capped slice of everything so the picker
  /// is useful the instant `@` is typed.
  List<MentionCandidate> query(String raw, {int limit = 24}) {
    final q = raw.trim().toLowerCase();
    final scored = <(int, MentionCandidate)>[];

    void add(MentionCandidate c, String haystack, String secondary) {
      final h = haystack.toLowerCase();
      final s = secondary.toLowerCase();
      if (q.isEmpty) {
        scored.add((2, c));
      } else if (h.startsWith(q)) {
        scored.add((0, c));
      } else if (h.contains(q)) {
        scored.add((1, c));
      } else if (s.contains(q)) {
        scored.add((2, c));
      }
    }

    for (final a in agents) {
      // Prima il menu mostrava i nomi inglesi del registro, mentre
      // Impostazioni li chiama in italiano. Ora si vede il nome italiano;
      // l'inglese resta nella ricerca, così chi cerca «review» trova ancora
      // l'agente, e il valore resta l'id che va nel prompt.
      final (it, itDesc) = agentLabelIt(a);
      add(
        MentionCandidate(
          kind: AttachmentKind.agent,
          value: a.id,
          label: it,
          sublabel: itDesc,
        ),
        a.id,
        '${a.name} ${a.description} $it $itDesc',
      );
    }
    for (final s in skills) {
      add(
        MentionCandidate(
          kind: AttachmentKind.skill,
          value: s.name,
          label: s.name,
          sublabel: s.description,
          skill: s,
        ),
        s.name,
        s.description,
      );
    }
    for (final f in files) {
      final base = f.split('/').last;
      add(
        MentionCandidate(
          kind: AttachmentKind.file,
          value: f,
          label: base,
          sublabel: f,
        ),
        base,
        f,
      );
    }

    // Stable sort by match quality; keep insertion order within a tier.
    final indexed = scored.indexed.toList()
      ..sort((a, b) {
        final byScore = a.$2.$1.compareTo(b.$2.$1);
        return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
      });
    return indexed.map((e) => e.$2.$2).take(limit).toList();
  }
}

/// Scans [root]/lib for Dart files and returns their root-relative paths,
/// guarded and capped so a huge tree can't stall the picker or the UI thread.
List<String> scanProjectFiles(String root, {int cap = 500}) {
  final lib = Directory('$root/lib');
  if (!lib.existsSync()) return const [];
  try {
    final prefix = root.endsWith('/') ? root : '$root/';
    return lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map(
          (f) => f.path.startsWith(prefix)
              ? f.path.substring(prefix.length)
              : f.path,
        )
        .take(cap)
        .toList();
  } catch (_) {
    return const [];
  }
}

/// Builds a [MentionSource] for the current context: the active project if one
/// is selected, otherwise the running app's own repo, plus the registered
/// agents and the project's skill catalogue.
final mentionSourceProvider = Provider<MentionSource>((ref) {
  final registry = ref.watch(agentRegistryProvider);
  final project = ref.watch(activeProjectProvider);
  final root = project != null && Directory(project).existsSync()
      ? project
      : Directory.current.path;
  return MentionSource(
    agents: registry.agents,
    skills: ref.watch(skillCatalogProvider),
    files: scanProjectFiles(root),
  );
});
