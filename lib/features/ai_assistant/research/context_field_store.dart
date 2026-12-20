import 'dart:convert';

import '../services/project_description_service.dart';
import '../services/project_identity_service.dart';
import '../services/project_memory_service.dart';
import '../services/project_plan_service.dart';
import '../services/project_rules_service.dart';
import '../services/project_skills_service.dart';
import 'context_field.dart';
import 'context_proposal.dart';
import 'project_sources_service.dart';

/// Reads and writes the project fields through the services that own them, so
/// a proposal is applied exactly as the panel would save it. This is the only
/// way a proposal reaches a field, and only [accept] does it.
class ContextFieldStore {
  const ContextFieldStore();

  /// The field's text as it stands now; empty when there is none. [skill]
  /// names the skill for [ContextField.skill].
  String read(String projectPath, ContextField field, {String? skill}) =>
      switch (field) {
        ContextField.rules =>
          const ProjectRulesService().resolve(projectPath).content,
        ContextField.description => const ProjectDescriptionService().read(
          projectPath,
        ),
        ContextField.plan =>
          const ProjectPlanService().load(projectPath)?.toMarkdown() ?? '',
        ContextField.skill =>
          skill == null
              ? ''
              : const ProjectSkillsService().readSkill(projectPath, skill) ??
                    '',
        ContextField.identity => _identityText(projectPath),
        ContextField.memory => const ProjectMemoryService().read(projectPath),
      };

  /// The text [write] puts in the field for [content]: the plan as the
  /// checklist it parses to, a description cut at the length the editor and
  /// the prompt allow, the identity as the indented JSON it parses to
  /// ([identityToWrite]), everything else as it is. The review shows this, and
  /// «Modifica» puts it in the editor, so the user sees what will be written.
  ///
  /// For a plan, [current] is the plan as it stands now: a step done there
  /// stays done in the result ([keepDoneSteps]), so a proposal drafted before
  /// it was ticked does not reopen it. Without [current] the plan is only
  /// normalised. For the identity, [current] is the identity as it stands now
  /// ([read]): the result keeps its logo, ledger and `updatedAt` (see
  /// [identityToWrite]), so the review shows no change that [write] is not
  /// going to make.
  String textToWrite(ContextField field, String content, {String? current}) {
    switch (field) {
      case ContextField.plan:
        final kept = current == null
            ? content
            : keepDoneSteps(current, content) ?? content;
        final plan = PlanChecklist.parse(kept);
        // No steps: write refuses it, and the review shows it as it came.
        return plan.steps.isEmpty ? content : plan.toMarkdown();
      case ContextField.description:
        return _cut(content, ProjectDescriptionService.maxChars);
      case ContextField.identity:
        // What does not parse stays as it came (like a plan with no steps):
        // [write] refuses it, and the review shows what was proposed.
        return identityToWrite(content, current: current) ?? content;
      case ContextField.rules:
      case ContextField.skill:
      case ContextField.memory:
        return content;
    }
  }

  /// The identity [content] describes, as the indented JSON the file is saved
  /// in; null when [content] is not the complete `identity.json` object — not
  /// JSON, not an object, schema other than 1, a malformed colour, a missing
  /// part. Laid out like [read], so a diff between the two shows what changed
  /// and nothing else.
  ///
  /// With [current] (the text of [read], empty when there is no identity yet)
  /// the Kit's own bookkeeping comes from it, not from [content]: the logo
  /// (digests of the files in `identity/`), the ledger of what was applied and
  /// the stamp. Those describe files on disk, which a whole-file proposal
  /// drafted earlier — or invented — must not rewrite; without an identity
  /// there are no logo files and nothing applied. Without [current] [content]
  /// is only re-serialised.
  String? identityToWrite(String content, {String? current}) {
    final identity = _identityFor(content, current);
    return identity == null ? null : _prettyJson(identity.toJson());
  }

  /// Whether [content], a complete `identity.json`, carries a logo other
  /// than the one in [current] (the text of [read], empty when there is no
  /// identity): a new one, another one, or none where there is one. The logo
  /// is files the user picks in the Identità panel; a proposal cannot bring
  /// them, so [identityToWrite] keeps the current logo and the agent is told.
  /// False when [content] is not an identity.
  bool changesLogo(String content, {required String current}) {
    final proposed = _parseIdentity(content);
    return proposed != null && proposed.logo != _parseIdentity(current)?.logo;
  }

  ProjectIdentity? _identityFor(String content, String? current) {
    final proposed = _parseIdentity(content);
    if (proposed == null || current == null) return proposed;
    final now = _parseIdentity(current);
    return proposed.copyWith(
      logo: now?.logo,
      applied: now?.applied ?? const {},
      updatedAt: now?.updatedAt,
    );
  }

  /// Writes [content] (as [textToWrite] shapes it) into the field; false
  /// when it was not written. A plan must keep at least one `- [ ]` step,
  /// and a skill needs a usable name.
  bool write(
    String projectPath,
    ContextField field,
    String content, {
    String? skill,
  }) {
    switch (field) {
      case ContextField.rules:
        return const ProjectRulesService().save(projectPath, content);
      case ContextField.description:
        return const ProjectDescriptionService().save(
          projectPath,
          textToWrite(field, content),
        );
      case ContextField.plan:
        final plan = PlanChecklist.parse(content);
        if (plan.steps.isEmpty) return false;
        try {
          const ProjectPlanService().save(projectPath, plan);
          return true;
        } catch (_) {
          return false;
        }
      case ContextField.skill:
        if (skill == null) return false;
        return const ProjectSkillsService().save(projectPath, skill, content) ==
            SkillSaveOutcome.saved;
      case ContextField.identity:
        // Through the service, never a raw file write: it stamps `updatedAt`
        // and answers false for anything that would not read back. The logo
        // digests and the ledger stay as the file has them ([identityToWrite]),
        // so the schema and the files in identity/ stay consistent.
        final identity = _identityFor(content, _identityText(projectPath));
        if (identity == null) return false;
        return const ProjectIdentityService().save(projectPath, identity);
      case ContextField.memory:
        return const ProjectMemoryService().save(projectPath, content);
    }
  }

  /// Whether the field was edited after the proposal was drafted.
  ///
  /// For the identity the Kit's bookkeeping does not count: Applica rewrites
  /// the ledger (`applied`) and `updatedAt`, a logo import or removal the
  /// `logo`, and none of them is an edit the proposal missed — [write] keeps
  /// them as the file has them anyway. The base is compared with them taken
  /// from the file now ([identityToWrite]); a base that is not an identity
  /// (none yet) is compared as text.
  bool changedSince(String projectPath, ContextProposal p) {
    final now = read(projectPath, p.field, skill: p.skill);
    if (p.field == ContextField.identity) {
      final base = identityToWrite(p.baseContent, current: now);
      if (base != null) return base != now;
    }
    return now.trim() != p.baseContent.trim();
  }

  /// The user said yes: writes [editedContent] (or the proposal's own text)
  /// and removes the proposal. False, with the proposal kept, when the
  /// field could not be written. The sources it cited stay in the registry:
  /// they back what was accepted.
  ///
  /// A plan is written with the steps done *now* kept done: the proposal may
  /// be older than a tick, and accepting it must not undo the work.
  bool accept(String projectPath, ContextProposal p, {String? editedContent}) {
    final content = editedContent ?? p.content;
    final ok = write(
      projectPath,
      p.field,
      p.field == ContextField.plan
          ? textToWrite(
              p.field,
              content,
              current: read(projectPath, p.field, skill: p.skill),
            )
          : content,
      skill: p.skill,
    );
    if (!ok) return false;
    const ProjectProposalsService().delete(projectPath, p.id);
    return true;
  }

  /// The user said no: removes the proposal and lets go of the sources only
  /// it cited. The field is never touched. False when the proposal file could
  /// not be removed: then nothing was released either, and it is still there.
  bool discard(String projectPath, ContextProposal p) {
    if (!const ProjectProposalsService().delete(projectPath, p.id)) {
      return false;
    }
    const ProjectSourcesService().releaseProposal(projectPath, p.id);
    return true;
  }
}

/// The saved identity as indented JSON; empty when there is none or the file
/// is not an identity.
String _identityText(String projectPath) {
  final identity = const ProjectIdentityService().load(projectPath);
  return identity == null ? '' : _prettyJson(identity.toJson());
}

String _prettyJson(Map<String, dynamic> json) =>
    const JsonEncoder.withIndent('  ').convert(json);

/// The identity [text] holds, or null when it is not JSON or not an identity.
ProjectIdentity? _parseIdentity(String text) {
  try {
    return ProjectIdentity.tryFromJson(jsonDecode(text));
  } on FormatException {
    return null;
  }
}

/// [text] cut to at most [max] UTF-16 units, never in the middle of a
/// surrogate pair.
String _cut(String text, int max) {
  if (text.length <= max) return text;
  var end = max;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return text.substring(0, end);
}

/// The plan rule: every step already done in [base] stays done. [proposed]
/// as a checklist, with the steps it rewrote as open ticked again and the
/// done steps it dropped put back at the top; null when [proposed] has no
/// step at all.
String? keepDoneSteps(String base, String proposed) {
  final next = PlanChecklist.parse(proposed);
  if (next.steps.isEmpty) return null;
  final old = PlanChecklist.parse(base);
  final done = {
    for (final s in old.steps)
      if (s.done) s.text,
  };
  final steps = [
    for (final s in next.steps)
      done.contains(s.text) ? s.copyWith(done: true) : s,
  ];
  final present = {for (final s in steps) s.text};
  final dropped = [
    for (final s in old.steps)
      if (s.done && !present.contains(s.text)) s,
  ];
  return PlanChecklist(
    goal: next.goal ?? old.goal,
    steps: [...dropped, ...steps],
  ).toMarkdown();
}
