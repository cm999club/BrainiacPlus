import 'dart:io';
import 'project_file_io.dart';
import 'project_rules_model.dart';

/// Where a project's rules were found.
enum RulesSource {
  /// Our canonical file, `.brainiac/rules.md`.
  canonical,

  /// Adopted from a `CLAUDE.md` (root or `.claude/`).
  claudeMd,

  /// Adopted from an `AGENTS.md`.
  agentsMd,

  /// Adopted from a `.cursorrules`.
  cursorRules,

  /// No rules file present.
  none,
}

extension RulesSourceLabel on RulesSource {
  /// Human-readable badge for the UI.
  String get label => switch (this) {
    RulesSource.canonical => '.brainiac/rules.md',
    RulesSource.claudeMd => 'adottate da CLAUDE.md',
    RulesSource.agentsMd => 'adottate da AGENTS.md',
    RulesSource.cursorRules => 'adottate da .cursorrules',
    RulesSource.none => 'nessuna regola ancora',
  };
}

/// The resolved rules for a project.
class ProjectRules {
  final String content;

  /// Absolute path of the file the content came from, or null when [source]
  /// is [RulesSource.none].
  final String? filePath;
  final RulesSource source;

  const ProjectRules({
    required this.content,
    required this.filePath,
    required this.source,
  });
}

/// Resolves, reads, and writes per-project rules — user-authored instructions
/// injected into every chat and agent run so the assistant follows the
/// project's conventions. Detects the common rule files (`CLAUDE.md`,
/// `AGENTS.md`, `.cursorrules`) but always saves to a canonical
/// `.brainiac/rules.md`, so a repo's own docs are never clobbered.
class ProjectRulesService {
  /// Max characters of rules injected into a prompt, so a long rules file can't
  /// crowd out the local model's context window.
  static const int maxInjectedChars = 6000;

  const ProjectRulesService();

  /// Candidate files in priority order (relative to the project root).
  static const _candidates = <(String, RulesSource)>[
    ('.brainiac/rules.md', RulesSource.canonical),
    ('CLAUDE.md', RulesSource.claudeMd),
    ('.claude/CLAUDE.md', RulesSource.claudeMd),
    ('AGENTS.md', RulesSource.agentsMd),
    ('.cursorrules', RulesSource.cursorRules),
  ];

  /// The canonical file this project's rules are saved to.
  File canonicalFile(String projectPath) =>
      File('$projectPath/.brainiac/rules.md');

  /// Finds the highest-priority existing rules file and reads it. Returns a
  /// [RulesSource.none] result when none exists or on any read error.
  ProjectRules resolve(String projectPath) {
    for (final (rel, source) in _candidates) {
      final file = File('$projectPath/$rel');
      // Unreadable, or a link into a token folder: keep looking down the
      // priority list.
      final text = readProjectFileText(file.path);
      if (text == null) continue;
      return ProjectRules(content: text, filePath: file.path, source: source);
    }
    return const ProjectRules(
      content: '',
      filePath: null,
      source: RulesSource.none,
    );
  }

  /// Writes [content] to the canonical `.brainiac/rules.md`, creating the
  /// directory if needed. Restituisce se la scrittura è riuscita.
  ///
  /// Prima ingoiava l'errore e non tornava niente: il pannello mostrava la
  /// spunta verde «Saved» anche quando il file non era stato scritto, e le
  /// regole si perdevano in silenzio.
  bool save(String projectPath, String content) {
    try {
      writeBookkeepingFile(canonicalFile(projectPath).path, content);
      return true;
    } catch (_) {
      // Non si lancia mai dalla UI: si risponde di no.
      return false;
    }
  }

  /// The rules formatted for injection into a system prompt, or an empty string
  /// when the project has no (non-blank) rules. Capped at [maxInjectedChars].
  ///
  /// Rules switched off in the panel are left out, and a rule's comment
  /// (obbligatoria, where it applies) is told to the model in words
  /// ([compileRulesForAgent]).
  String projectRulesBlock(String projectPath) {
    final rules = compileRulesForAgent(resolve(projectPath).content).trim();
    if (rules.isEmpty) return '';
    final capped = rules.length > maxInjectedChars
        ? '${rules.substring(0, maxInjectedChars)}\n…[rules truncated]'
        : rules;
    return 'PROJECT RULES (authored by the user — follow these strictly; '
        'they override defaults):\n$capped';
  }
}
