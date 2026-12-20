import 'package:brainiac_plus/features/ai_assistant/artifacts/answer_style.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_artifact.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final orchestrator = AiOrchestratorService(
    registry: AgentRegistry(),
    guardrails: AiGuardrailsService(),
  );

  test('la conversazione chiede Markdown, non più «concise» e solo Dart', () {
    final prompt = orchestrator.route('dammi 3 notizie').systemPrompt;
    expect(prompt, contains(kAnswerFormatRules));
    expect(prompt, contains(kArtifactRules));
    expect(prompt, isNot(contains('concise explanations')));
    expect(prompt, isNot(contains('use Dart code blocks')));
  });

  test('anche l\'Agente sa scrivere un artefatto, e dove', () {
    expect(AgenticRunner.systemPrompt, contains(kArtifactRules));
    expect(AgenticRunner.systemPrompt, contains(kArtifactAgentRule));
  });

  test('l\'esempio del prompt è proprio un artefatto che la chat legge', () {
    final example = kArtifactRules.substring(
      kArtifactRules.indexOf('<artifact'),
      kArtifactRules.indexOf('</artifact>') + '</artifact>'.length,
    );
    final a = artifactsIn(example).single;
    expect(a.title, 'Short title');
    expect(a.type, ArtifactType.markdown);
    expect(a.complete, isTrue);
  });
}
