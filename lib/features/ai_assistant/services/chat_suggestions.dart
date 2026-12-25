import '../../../core/services/project_kind.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// One starting point offered on an empty chat.
class ChatSuggestion {
  /// What the chip says.
  final String label;

  /// What lands in the conversation when tapped.
  final String prompt;

  /// True when the prompt is a user-authored skill: it goes to the composer
  /// for review instead of being sent, because a playbook is usually the
  /// beginning of a request, not the whole of it.
  final bool isSkill;

  const ChatSuggestion({
    required this.label,
    required this.prompt,
    this.isSkill = false,
  });
}

/// Starting points for an empty chat.
///
/// With a project open they come from THAT project — its toolchain and the
/// user's own skills. A generic "Add battery widget" offered inside a Python
/// repo is the kind of thing that makes an assistant look like it is not
/// paying attention. Pure: the panel just renders what this returns.
///
/// [firstRequests]: what to ask for the thing this project makes («Scrivi la
/// scaletta secondo per secondo» for a reel). They take the place of the
/// questions about code, which mean nothing there.
List<ChatSuggestion> chatSuggestions({
  String? projectName,
  ProjectKind kind = ProjectKind.unknown,
  List<String> skills = const [],
  bool hasTests = false,
  List<String> firstRequests = const [],
  int max = 4,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final out = <ChatSuggestion>[];

  if (projectName == null || projectName.trim().isEmpty) {
    // No project: the assistant is scoped to the machine and to
    // BrainiacPlus itself, so the offers are about that.
    return [
      ChatSuggestion(label: t.csSystem, prompt: t.csSystemPrompt),
      ChatSuggestion(label: t.csOpenProject, prompt: t.csOpenProjectPrompt),
      ChatSuggestion(label: t.csAutomate, prompt: t.csAutomatePrompt),
    ];
  }

  // The user's own playbooks come first: they are the most specific thing
  // this project has, and one tap should reach them.
  for (final skill in skills.take(firstRequests.isEmpty ? 2 : 1)) {
    out.add(
      ChatSuggestion(
        label: skill,
        prompt: t.csSkillPrompt(skill),
        isSkill: true,
      ),
    );
  }

  if (firstRequests.isNotEmpty) {
    for (final ask in firstRequests) {
      out.add(ChatSuggestion(label: ask, prompt: ask));
    }
    return out.take(max).toList();
  }

  out.add(
    ChatSuggestion(
      label: t.csArchitecture,
      prompt: t.csArchitecturePrompt(projectName),
    ),
  );

  if (hasTests) {
    out.add(
      ChatSuggestion(
        label: t.csRunTests,
        prompt: t.csRunTestsPrompt(projectName),
      ),
    );
  }

  out.add(
    ChatSuggestion(
      label: kind == ProjectKind.unknown
          ? t.csWhatsWrong
          : t.csReview(kind.label),
      prompt: t.csReviewPrompt(projectName),
    ),
  );

  return out.take(max).toList();
}
