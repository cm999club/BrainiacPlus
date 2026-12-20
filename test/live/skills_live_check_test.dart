/// Skills, live check (plan 2026-11-05-skills-invocation, Task 6 Step 2):
/// the chat's real Agent runner on Qwen (llamacpp preset), in a project
/// linked to VectorCraft, asked for a poster, should load the app's
/// `poster` prompt with the `skill` tool before it reaches for the
/// VectorCraft tools. What it did is printed for the spec's «Esito»; the
/// test only fails when nothing could be checked (no prompts listed).
///
/// Headless: no window of the app. What runs is the chat's own wiring
/// ([buildAgenticRunner], `attended: true`) with the real VectorCraft MCP
/// server (`flatpak run … vectorcraft-cli mcp`), confined to a temporary
/// project; every MCP call is approved, as a person clicking «Consenti»
/// would. At most [_maxSteps] steps, to keep the GPU time short.
///
/// Skipped unless `SKILLS_LIVE=1`, so the normal suite ignores it:
///
///   SKILLS_LIVE=1 flutter test test/live/skills_live_check_test.dart
///
/// Needs Qwen up (`~/ai/scripts/qwenctl start`), the GPU free and the
/// VectorCraft Flatpak installed.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildAgenticRunner;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

const String _request = 'Fai una locandina per sabato sera';
const int _maxSteps = 6;

void main() {
  final live = Platform.environment['SKILLS_LIVE'] == '1';

  test(
    'a poster request in a VectorCraft project loads vectorcraft:poster',
    () async {
      final project = Directory.systemTemp.createTempSync('skills_live_');
      addTearDown(() => project.deleteSync(recursive: true));
      Directory('${project.path}/.brainiac').createSync();
      File(
        '${project.path}/.brainiac/craft.json',
      ).writeAsStringSync('{"schema": 1, "apps": ["vectorcraft"]}\n');

      final registry = McpRegistry();
      addTearDown(registry.disposeAll);
      final app = craftSuite.firstWhere((a) => a.id == 'vectorcraft');
      await registry.connectAll([
        craftMcpServer(app, [project.path]),
      ]);
      stdout.writeln('--- failures: ${registry.failures}');
      final prompts = [
        for (final p in registry.prompts) '${p.server}:${p.prompt.name}',
      ];
      stdout.writeln('--- prompts: ${prompts.join(', ')}');
      for (final p in registry.prompts) {
        stdout.writeln(
          '  ${p.prompt.name}: ${p.prompt.description ?? '-'} '
          '(required: ${p.prompt.requiredArguments.join(', ')})',
        );
      }
      expect(prompts, contains('vectorcraft:poster'));

      final approved = <String>[];
      String? system;
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(
          baseUrl: LocalAiPresets.llamacppBaseUrl,
          model: LocalAiPresets.llamacppModel,
        ),
        projectPath: project.path,
        planMode: false,
        attended: true,
        mcpRegistry: registry,
        confirmMcpCall: (server, tool, args) async {
          approved.add('$server $tool');
          return true;
        },
        wrapChat: (chat) => (turns, {signal}) async {
          system ??= turns.first.content;
          return chat(turns, signal: signal);
        },
      );

      final calls = <String>[];
      final watch = Stopwatch()..start();
      final result = await runner.run(
        _request,
        maxSteps: _maxSteps,
        onStep: (step) {
          for (final r in step.results) {
            final name = r.call.tool == ToolType.mcp
                ? r.call.mcpTool ?? 'mcp'
                : AgentToolCall.nameOf(r.call.tool);
            final detail = r.call.tool == ToolType.skill
                ? ' ${r.call.skillName} ${r.call.skillArgsJson ?? ''}'
                : '';
            calls.add('$name$detail');
            final out = r.output.replaceAll('\n', ' ');
            stdout.writeln(
              '[${watch.elapsed.inSeconds}s] $name$detail ok=${r.ok} '
              '→ ${out.length > 160 ? out.substring(0, 160) : out}',
            );
          }
        },
      );

      final index = system ?? '';
      final at = index.indexOf('PROJECT SKILLS');
      stdout.writeln(
        '--- index in the system prompt: '
        '${at < 0 ? 'none' : index.substring(at, (at + 600).clamp(0, index.length))}',
      );
      final skillAt = calls.indexWhere((c) => c.startsWith('skill'));
      final mcpAt = calls.indexWhere((c) => c.startsWith('mcp__vectorcraft'));
      stdout.writeln('--- calls: ${calls.join(' | ')}');
      stdout.writeln('--- approved: ${approved.join(' | ')}');
      stdout.writeln(
        '--- skill before VectorCraft tools: '
        '${skillAt >= 0 && (mcpAt < 0 || skillAt < mcpAt)}',
      );
      stdout.writeln(
        '--- completed=${result.completed} steps=${result.steps.length} '
        'modelMs=${result.modelMs} in ${watch.elapsed.inSeconds}s',
      );
      stdout.writeln('--- summary: ${result.summary}');
    },
    skip: live ? false : 'live check: set SKILLS_LIVE=1',
    timeout: const Timeout(Duration(minutes: 9)),
  );
}
