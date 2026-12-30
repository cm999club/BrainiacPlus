/// How a step of a run becomes something to look at: its message and what it
/// adds to the live card. The chat and the background agents show the same.
library;

import '../models/agent_activity.dart';
import '../models/agent_tool_call.dart';
import '../models/ai_message.dart';
import '../tool_activity/tool_activity.dart';
import 'agent_turn.dart' show toolArgsOf;
import 'agentic_runner.dart' show AgentStep;
import 'tool_result_format.dart';
import 'verify_facts.dart';

/// Folds one step into the live activity: updates the file sets, command
/// count, phase (from the last tool), verify-pending flag, current file and
/// live reasoning. Returns a fresh [AgentActivity] for the state.
AgentActivity applyAgentStep(AgentActivity? prev, AgentStep step) {
  final base = prev ?? AgentActivity.start(DateTime.now());
  final written = {...base.filesWritten};
  final read = {...base.filesRead};
  var commands = base.commandsRun;
  var lookups = base.mapLookups;
  var phase = AgentPhase.thinking;
  var verifyPending = base.verifyPending;
  String? currentFile = base.currentFile;

  for (final r in step.results) {
    if (!r.ok) continue;
    switch (r.call.tool) {
      // Read-only navigation: nothing to record here.
      case ToolType.grep:
      case ToolType.listDir:
        break;
      case ToolType.codeMap:
        lookups++;
      case ToolType.editFile:
      case ToolType.writeFile:
        if (r.call.path != null) {
          written.add(r.call.path!);
          currentFile = r.call.path;
        }
        phase = AgentPhase.writing;
        verifyPending = true;
      case ToolType.images when r.writtenPaths.isEmpty:
        // Una ricerca o un controllo.
        break;
      case ToolType.generate:
      case ToolType.images:
        written.addAll(r.writtenPaths);
        currentFile = r.writtenPaths.lastOrNull ?? currentFile;
        phase = AgentPhase.writing;
      case ToolType.readFile:
        if (r.call.path != null) {
          read.add(r.call.path!);
          currentFile = r.call.path;
        }
      case ToolType.run:
        commands++;
        phase = AgentPhase.running;
      case ToolType.schedule:
      case ToolType.projects:
      case ToolType.package:
      case ToolType.apps:
      case ToolType.ask:
      case ToolType.skill:
      case ToolType.phone:
      case ToolType.github:
      case ToolType.browser:
      case ToolType.threads:
      case ToolType.room:
      case ToolType.whatsapp:
      case ToolType.instagram:
      case ToolType.seo:
      case ToolType.computer:
        // Automazioni, progetti, pacchetti e app aperte non sono scritture
        // di file né comandi del progetto: non muovono la fase né i
        // contatori.
        break;
      case ToolType.verify:
        phase = AgentPhase.verifying;
        verifyPending = false;
      case ToolType.done:
        phase = AgentPhase.done;
      case ToolType.fetch:
      case ToolType.search:
      case ToolType.status:
      case ToolType.remember:
      case ToolType.proposeUpdate:
      // An MCP server's effects are its own; we cannot attribute them to a
      // workspace file the way write_file's are attributed.
      case ToolType.mcp:
      case ToolType.mcpScript:
      case ToolType.mcpSearch:
      case ToolType.unknown:
        break;
    }
  }

  return base.copyWith(
    filesWritten: written,
    filesRead: read,
    commandsRun: commands,
    mapLookups: lookups,
    stepCount: base.stepCount + 1,
    phase: phase,
    verifyPending: verifyPending,
    currentFile: currentFile,
    reasoning: splitReasoning(step.assistantText).reasoning,
    lastStepAt: DateTime.now(),
  );
}

/// Renders one agent step (the model's prose plus its tool outcomes) as a
/// single chat message.
AiMessage agentStepMessage(AgentStep step) {
  final buf = StringBuffer();
  // Il runner dice qui cosa è cambiato per arrivare a questo passo (il
  // ragionamento spento dopo che aveva esaurito i token): prima di tutto,
  // perché è ciò che è successo prima della risposta.
  if (step.note != null) buf.writeln('_${step.note}_\n');
  // Pull the model's chain-of-thought out first, so tool-block stripping
  // and the visible prose both operate on the answer, not the reasoning.
  final split = splitReasoning(step.assistantText);
  final prose = split.answer
      // Closed tool blocks…
      .replaceAll(RegExp(r'```tool[\s\S]*?```'), '')
      // …and an unclosed trailing one (a local model often forgets the
      // closing fence), which otherwise leaks raw JSON into the chat.
      .replaceAll(RegExp(r'```tool[\s\S]*$'), '')
      // La forma XML di Qwen, chiusa e tronca: senza questo il blocco
      // finisce nella prosa dello step esattamente come finiva nella
      // bolla della chat.
      .replaceAll(RegExp(r'<tool_call>[\s\S]*?</tool_call>'), '')
      .replaceAll(RegExp(r'<tool_call>[\s\S]*$'), '')
      .trim();
  if (prose.isNotEmpty) buf.writeln(prose);
  for (final r in step.results) {
    // The QA gate is the one moment worth a distinct visual voice in the
    // feed: it is the difference between "wrote code" and "shipped code".
    if (r.call.tool == ToolType.verify) {
      // Plan mode simulates verify — don't claim the toolchain passed.
      if (r.output.startsWith('PLAN:')) {
        buf.writeln('\n📋 **QA Gate — skipped (plan mode)**\n${r.output}');
        continue;
      }
      // Nothing was checked: «passed» would be a judgement nobody gave.
      if (classifyVerify(r).kind == VerifyKind.noGate) {
        buf.writeln('\n📋 **QA Gate — no automatic check**\n${r.output}');
        continue;
      }
      final shield = r.ok ? '🛡️' : '⛔';
      final verdict = r.ok ? 'passed' : 'failed';
      buf.writeln('\n$shield **QA Gate $verdict**\n${r.output}');
      continue;
    }
    if (r.call.tool == ToolType.done && !r.ok) {
      buf.writeln('\n⛔ **QA Gate** — ${r.output}');
      continue;
    }
    buf.writeln('\n${toolResultMarkdown(r)}');
  }
  final message = assistantMessage(
    buf.toString().trim(),
    agentId: 'action',
    intent: 'action',
    reasoning: split.reasoning,
    toolArgs: toolArgsOf(step.results),
  );
  // So the answer finds again the pictures and times of its operations.
  ToolActivity.instance.bind(message.id, [
    for (final r in step.results) r.call,
  ]);
  return message;
}
