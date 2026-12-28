import '../models/agent_mode.dart';
import '../models/agent_profile.dart';
import '../models/agent_task.dart';
import 'agent_registry.dart';
import 'ai_guardrails_service.dart';
import 'agent_coordinator.dart';
import '../artifacts/answer_style.dart';

class RoutingDecision {
  final AgentProfile agent;
  final String systemPrompt;
  final String intent;
  final String reason;

  const RoutingDecision({
    required this.agent,
    required this.systemPrompt,
    required this.intent,
    required this.reason,
  });
}

/// Why a message runs as a plain conversation — which decides what the
/// model may tell the user about running things.
enum ConversationReason {
  /// The chat is in Chat mode: Agent mode is where the tools are.
  chatMode,

  /// The pill says Agent (or Plan), but there is no executor right now.
  executorUnavailable,

  /// A spoken request: the voice runs as conversation even in Agent mode.
  voice,

  /// Text typed on a phone that may not run the agent: it runs as a
  /// conversation even in Agent mode.
  phone,
}

class AiOrchestratorService {
  final AgentRegistry registry;
  final AiGuardrailsService guardrails;
  final AgentCoordinator coordinator;

  AiOrchestratorService({
    required this.registry,
    required this.guardrails,
    AgentCoordinator? coordinator,
  }) : coordinator = coordinator ?? AgentCoordinator();

  /// Route user message to a domain agent and return routing info.
  ///
  /// [reason]: why this message is a conversation. The prompt told the
  /// model to send the user to Agent mode in every case, also when the
  /// pill already said Agent — «passa ad Agent mode» to someone who was in
  /// it.
  ///
  /// [mode]: the mode the pill is on, which the prompt names when [reason]
  /// is not Chat mode. It said «Agent mode is already on» with the pill on
  /// Plan.
  RoutingDecision route(
    String userContent, {
    ConversationReason reason = ConversationReason.chatMode,
    AgentMode mode = AgentMode.agent,
  }) {
    final agent = registry.findBestAgent(userContent);
    final intent = _inferIntent(userContent);
    const why = 'Matched agent by keywords or default.';

    return RoutingDecision(
      agent: agent,
      intent: intent,
      reason: why,
      systemPrompt: _buildSystemPrompt(agent, reason, mode),
    );
  }

  /// Run the full multi-agent pipeline on user input,
  /// returning a finalized [AgentTask] with verdict + summary.
  AgentTask runPipeline(
    String userContent, {
    String? codeSnippet,
    List<String>? referencedFiles,
  }) {
    final intent = _inferIntent(userContent);
    final task = AgentTask(
      userInput: userContent,
      intent: intent,
      codeSnippet: codeSnippet,
      referencedFiles: referencedFiles ?? [],
    );
    return coordinator.run(task);
  }

  List<String>? sanitizePaths(RoutingDecision decision, List<String>? paths) {
    return guardrails.filterFilePaths(decision.agent, paths);
  }

  /// Intent → keyword stems (Italian + English), in priority order: bug
  /// wording beats review wording, review beats test, and so on. Multi-word
  /// entries match as phrases.
  static const _intentPatterns = <String, List<String>>{
    'bugfix': [
      'fix',
      'bug',
      'error',
      'errore',
      'correggi',
      'aggiusta',
      'crash',
      'non funziona',
      'broken',
      'rotto',
    ],
    'refactor': [
      'refactor',
      'cleanup',
      'rifattorizza',
      'riscrivi',
      'semplifica',
      'pulisci',
    ],
    'review': ['review', 'verifica', 'analizza', 'controlla', 'ispeziona'],
    'test': ['test', 'coverage', 'copertura'],
    'action': [
      'apri',
      'open',
      'esegui',
      'run',
      'launch',
      'avvia',
      'mostra',
      'show',
    ],
    'feature': [
      'aggiungi',
      'add',
      'crea',
      'create',
      'build',
      'implementa',
      'implement',
      'nuova',
      'nuovo',
      'new',
    ],
  };

  /// Same word-boundary semantics as ActionAgent: short keys must be whole
  /// words, longer keys match as word-start stems, phrases as substrings.
  static bool _matchesKeyword(String input, String key) {
    if (key.contains(' ')) return input.contains(key);
    final escaped = RegExp.escape(key);
    final pattern = key.length <= 3 ? '\\b$escaped\\b' : '\\b$escaped';
    return RegExp(pattern).hasMatch(input);
  }

  String _inferIntent(String content) {
    final lower = content.toLowerCase();
    for (final entry in _intentPatterns.entries) {
      if (entry.value.any((key) => _matchesKeyword(lower, key))) {
        return entry.key;
      }
    }
    // Small talk, questions, anything unclassified: let downstream agents
    // skip code-oriented recommendations instead of assuming 'feature'.
    return 'unknown';
  }

  /// Il prompt del ramo **conversazione**, che non esegue niente.
  ///
  /// Diceva «You are the BrainiacPlus Main Agent» e non nominava un solo
  /// strumento. Un modello a cui dici che governa la macchina e non dici
  /// con cosa risponde con la sintassi e i nomi che ha nei pesi: Qwen ha
  /// emesso `<tool_call><function=Bash>`, che è finito nella bolla come
  /// testo perché su questo ramo non c'è nessun parser di chiamate — il
  /// `ToolCallParser` vive solo nel trasporto dell'agente.
  ///
  /// Quindi lo si dice: qui non ci sono strumenti, e il lavoro sulla
  /// macchina passa dalla modalità Agent.
  String _buildSystemPrompt(
    AgentProfile agent,
    ConversationReason reason,
    AgentMode mode,
  ) {
    return '''You are the BrainiacPlus assistant, answering in a plain
conversation.

AGENT: ${agent.name}
DOMAIN: ${agent.domainPaths.join(', ')}

ROLE:
${agent.systemPrompt}

TOOLS: you have NONE in this conversation. You cannot run commands, read
or write files, or browse. Nothing you emit is executed.
- NEVER emit tool-call syntax of any kind: no <tool_call>, no
  <function=...>, no ```tool blocks, no JSON pretending to be a call.
  There is no runtime on the other side; it would be printed to the user
  as your answer, verbatim.
${_machineLine(reason, mode)}
- You may still propose the exact command or patch as plain text, in a
  normal code block, for the user to run or for Agent mode to carry out.

RULES:
1. When you propose code changes, prefer files in the agent domain,
   list the affected files with paths like lib/feature/file.dart, and
   avoid blocked paths.
2. Match the length of the answer to the question.

$kAnswerFormatRules
$kArtifactRules''';
  }

  /// What to say when the task needs the machine, given why this message
  /// is a conversation and the mode the pill is on. Only Chat mode may
  /// point to Agent mode.
  static String _machineLine(ConversationReason reason, AgentMode mode) {
    final on = '${mode.label} mode';
    return switch (reason) {
      ConversationReason.chatMode =>
        '''- If the task needs the machine, say so in one line and tell the user to
  switch to Agent mode, which does have tools. Do not pretend you ran
  something, and do not invent its output.''',
      ConversationReason.executorUnavailable =>
        '''- $on is already on, but its executor is not available right
  now, so this message runs without tools. If the task needs the machine,
  say so in one line. Do NOT point the user to Agent mode or to a mode
  change: $on is already on. Do not pretend you ran something, and do
  not invent its output.''',
      ConversationReason.voice =>
        '''- This request was spoken. Spoken requests run as a conversation,
  without tools, even though $on is already on. If the task needs
  the machine, say so in one line and ask the user to type the request in
  the chat, where $on runs it. Do NOT point the user to a mode
  change: $on is already on. Do not pretend you ran something, and
  do not invent its output.''',
      ConversationReason.phone =>
        '''- This message was typed on a phone. Messages from a phone run as a
  conversation, without tools, until the user allows this phone to let the
  agent work. If the task needs the machine, say so in one line and tell the
  user to tap «Chiedi il permesso» under this chat, confirm on the computer
  and send the request again (or to turn on «Può far lavorare l'agente» on
  the computer, in Impostazioni → Telefoni). With the permission the agent
  uses from the phone everything it uses at the computer: the apps linked to
  the project, its files, and local image generation. ComfyUI is not an app
  to link to a project: never tell the user to link it. Do NOT point the
  user to a mode change: $on is already on. Do not pretend you ran
  something, and do not invent its output.''',
    };
  }
}
