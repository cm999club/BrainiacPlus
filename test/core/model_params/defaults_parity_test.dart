import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/request_mapper.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the code held before the profiles existed, use by use: the
/// temperature and the largest reply it asked for (`maxTokens`), as read in
/// `ai_chat_controller.dart`, `research_pipeline.dart`, `project_architect.dart`
/// and `automation_assistant_service.dart` (spec 2026-10-20-model-params,
/// «Test di parità»).
///
/// A default that changes later must change THIS table on purpose: the day
/// someone edits `ModelProfiles.defaults`, this is the test that says «you
/// changed what the app does», not «you changed a constant».
const _today = <ModelUse, ({double temperature, int total})>{
  ModelUse.chatReply: (temperature: 0.7, total: 16384),
  ModelUse.agentStep: (temperature: 0.7, total: 16384),
  ModelUse.backgroundStep: (temperature: 0.7, total: 16384),
  ModelUse.teamPlanner: (temperature: 0.7, total: 16384),
  ModelUse.teamSynthesis: (temperature: 0.7, total: 16384),
  ModelUse.researchQuestions: (temperature: 0.2, total: 600),
  ModelUse.researchNote: (temperature: 0.1, total: 400),
  ModelUse.researchCompose: (temperature: 0.3, total: 3000),
  // The two calls the research gained after the spec was written: the claim
  // audit of a description (`c6b48826`) and the sources' context under it
  // (`5ecda431`), both at 0.1.
  ModelUse.researchAudit: (temperature: 0.1, total: 3000),
  ModelUse.researchContext: (temperature: 0.1, total: 600),
  ModelUse.architect: (temperature: 0.2, total: 4096),
  ModelUse.automationAssistant: (temperature: 0.3, total: 2000),
  // New with the machine pages' phase 2 (2026-10-26): no older number to
  // keep, so today is what it was born with — 2 048 + 2 048 to reason.
  ModelUse.machineExpert: (temperature: 0.2, total: 4096),
  // New on 2026-10-27, born with reasoning off: 1 024 answer tokens and
  // nothing to reason, so the total is the answer alone.
  ModelUse.newsDigest: (temperature: 0.3, total: 1024),
  // New on 2026-11-11 with the project history: two lines and a risk, or a
  // commit message, while the person waits; reasoning off like the news.
  ModelUse.historyExplainer: (temperature: 0.2, total: 1024),
};

/// The deliberate changes, written as the new values: C3 gives the
/// automations room to reason (1 024 + 2 048, up from a flat 2 000).
const _changedTotals = <ModelUse, int>{ModelUse.automationAssistant: 3072};

ModelParams _resolve(ModelUse use) =>
    resolveModelParams(ModelProfiles.defaults, use);

void main() {
  test('every use is in the table of today', () {
    expect(_today.keys, unorderedEquals(ModelUse.values));
  });

  test('defaults resolve to today\'s numbers except C1–C4 and C6', () {
    for (final use in ModelUse.values) {
      final today = _today[use]!;
      final p = _resolve(use);
      expect(p.temperature, today.temperature, reason: '$use temperature');
      expect(
        p.maxTokens,
        _changedTotals[use] ?? today.total,
        reason: '$use total',
      );
    }
  });

  group('the deliberate changes', () {
    test('C2: thinking is on everywhere but the research, which stays off '
        'for the measure of 2026-10-20, and the news digest, the one quick '
        'use born with it off (three lines need no reasoning), and the '
        'history explainer, born off on 2026-11-11 for the same reason', () {
      for (final use in ModelUse.values) {
        expect(
          _resolve(use).thinking,
          use.profile == ModelProfileId.research ||
                  use == ModelUse.newsDigest ||
                  use == ModelUse.historyExplainer
              ? ThinkingMode.off
              : ThinkingMode.on,
          reason: '$use',
        );
      }
    });

    test('C2: on Qwen the reasoning closes at half the total (8 192 of '
        '16 384), 2 048 in the quick tools, and the totals do not move', () {
      for (final use in [
        ModelUse.chatReply,
        ModelUse.agentStep,
        ModelUse.backgroundStep,
        ModelUse.teamPlanner,
        ModelUse.teamSynthesis,
      ]) {
        final p = _resolve(use);
        expect(p.reasoningBudget, 8192, reason: '$use');
        expect(p.answerTokens, const TokenLimit.limited(8192), reason: '$use');
        expect(p.maxTokens, 16384, reason: '$use');
      }
      expect(_resolve(ModelUse.architect).reasoningBudget, 2048);
      expect(_resolve(ModelUse.automationAssistant).reasoningBudget, 2048);
      for (final use in ModelUse.values.where(
        (u) => u.profile == ModelProfileId.research,
      )) {
        expect(_resolve(use).reasoningBudget, isNull, reason: '$use');
      }
    });

    test('C3: the automations get the architect\'s 90 s, and nobody else '
        'has a time limit', () {
      for (final use in ModelUse.values) {
        final isQuick = use.profile == ModelProfileId.quick;
        expect(
          _resolve(use).timeLimit,
          isQuick ? const Duration(seconds: 90) : isNull,
          reason: '$use',
        );
      }
    });

    test('C4: an identical loop is stopped everywhere', () {
      for (final use in ModelUse.values) {
        expect(_resolve(use).stopOnRepetition, isTrue, reason: '$use');
      }
    });

    // The user asked for the advanced tools on (2026-10-20). F7 §15.9, n=5:
    // the `code_map` tool raises the T2 checklist 1.0 vs 0.6 at 156 s vs
    // 118 s; the map alone takes T2 from 8 turns to 6 but T3 from 5 to 8, and
    // T1 with both runs 57 s vs 40 s. The API notes stay off: T1 187 s vs 57 s.
    test('agent and background default to brief and tool on, api off, '
        'plannerMap on', () {
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        final tools = ModelProfiles.defaults.profiles[id]!.tools!;
        expect(tools.codeMapBrief, isTrue, reason: '$id brief');
        expect(tools.codeMapTool, isTrue, reason: '$id tool');
        expect(tools.codeMapApi, isFalse, reason: '$id api');
        expect(tools.plannerMap, isTrue, reason: '$id plannerMap');
        expect(tools.nativeToolCalls, isTrue, reason: '$id native');
      }
    });

    test('C6 reaches the runs: the features a default profile gives are the '
        'map, the tool and the planner\'s map, and never the API notes', () {
      for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
        final f = ModelProfiles.defaults.profiles[id]!.tools!.toFeatures();
        expect(
          (f.brief, f.tool, f.api, f.plannerMap),
          (true, true, false, true),
          reason: '$id',
        );
      }
    });

    test('the other profiles carry no tools to switch', () {
      for (final id in [
        ModelProfileId.chat,
        ModelProfileId.research,
        ModelProfileId.quick,
      ]) {
        expect(
          ModelProfiles.defaults.profiles[id]!.tools,
          isNull,
          reason: '$id',
        );
      }
    });
  });

  group('what stays exactly as it was', () {
    test('nothing but the temperature is sampled', () {
      for (final use in ModelUse.values) {
        final p = _resolve(use);
        expect(p.topP, isNull, reason: '$use');
        expect(p.seed, isNull, reason: '$use');
        expect(p.stop, isEmpty, reason: '$use');
        expect(p.presencePenalty, isNull, reason: '$use');
        expect(p.frequencyPenalty, isNull, reason: '$use');
        expect(p.effort, isNull, reason: '$use');
      }
    });

    test('the chat rereads ten messages, the research stops at fifteen '
        'minutes', () {
      expect(
        ModelProfiles.defaults.profiles[ModelProfileId.chat]!.historyMessages,
        10,
      );
      expect(
        ModelProfiles
            .defaults
            .profiles[ModelProfileId.research]!
            .researchCeiling,
        const Duration(minutes: 15),
      );
      for (final id in [
        ModelProfileId.agent,
        ModelProfileId.background,
        ModelProfileId.research,
        ModelProfileId.quick,
      ]) {
        expect(
          ModelProfiles.defaults.profiles[id]!.historyMessages,
          isNull,
          reason: '$id',
        );
      }
    });

    test('the agent\'s input budget is what the URL rule gave: 120 000 '
        'characters for Qwen, 24 000 for every other engine', () {
      final e = ModelProfiles.defaults.engines;
      expect(e[LocalAiBackend.llamacpp]!.contextChars, 120000);
      expect(e[LocalAiBackend.ollama]!.contextChars, 24000);
      expect(e[LocalAiBackend.ds4]!.contextChars, 24000);
      expect(e[LocalAiBackend.custom]!.contextChars, 24000);
    });

    test('no engine is tuned, and «Personalizzato» speaks strict OpenAI', () {
      for (final t in ModelProfiles.defaults.engines.values) {
        expect(t.toJson().keys, unorderedEquals(['contextChars', 'extraJson']));
      }
      expect(ModelProfiles.defaults.customDialect, CustomDialect.openai);
    });

    test(
      'native tool calls are on and the planner reads the map, as today',
      () {
        for (final id in [ModelProfileId.agent, ModelProfileId.background]) {
          final tools = ModelProfiles.defaults.profiles[id]!.tools!;
          expect(tools.nativeToolCalls, isTrue, reason: '$id');
          expect(tools.plannerMap, isTrue, reason: '$id');
          // `CodeMapFeatures.shipped` is the baseline of a run built without
          // a profile (no code graph, a test): the planner's map is what the
          // profile and the baseline still share, and the API notes stay off
          // in both. The map and the tool are the profile's alone (C6).
          expect(
            tools.toFeatures().plannerMap,
            CodeMapFeatures.shipped.plannerMap,
          );
          expect(tools.toFeatures().api, CodeMapFeatures.shipped.api);
        }
      },
    );
  });

  group('the research\'s requests are the ones it sent before it had a '
      'profile', () {
    /// What `gatedResearchLlm` built from the pipeline's literals: reasoning
    /// off, the call's temperature and its length as the only limit.
    ModelParams before(ModelUse use) => ModelParams(
      use: use,
      thinking: ThinkingMode.off,
      temperature: _today[use]!.temperature,
      answerTokens: TokenLimit.limited(_today[use]!.total),
    );

    test('on every dialect the body is the same, key for key', () {
      for (final use in ModelUse.values.where(
        (u) => u.profile == ModelProfileId.research,
      )) {
        for (final dialect in Dialect.values) {
          final now = mapRequest(_resolve(use), dialect, streaming: true);
          final then = mapRequest(before(use), dialect, streaming: true);
          expect(now.body, then.body, reason: '$use on $dialect');
          expect(
            now.body.keys.toList(),
            then.body.keys.toList(),
            reason: '$use on $dialect: the order is part of the body',
          );
          expect(now.dropped.length, then.dropped.length);
          expect(now.inert.length, then.inert.length);
        }
      }
    });

    test('what is new is app-side only: the repetition guard (C4)', () {
      for (final use in ModelUse.values.where(
        (u) => u.profile == ModelProfileId.research,
      )) {
        final now = _resolve(use);
        final then = before(use);
        expect(now.stopOnRepetition, isTrue, reason: '$use');
        expect(then.stopOnRepetition, isFalse, reason: '$use');
        expect(now.timeLimit, then.timeLimit, reason: '$use');
        expect(now.thinking, then.thinking, reason: '$use');
        expect(now.maxTokens, then.maxTokens, reason: '$use');
      }
    });
  });

  group('AgentTools.toFeatures', () {
    test('maps each switch to the code map\'s feature', () {
      const all = AgentTools(
        codeMapBrief: true,
        codeMapTool: true,
        codeMapApi: true,
        plannerMap: true,
      );
      final f = all.toFeatures();
      expect(f.brief, isTrue);
      expect(f.tool, isTrue);
      expect(f.api, isTrue);
      expect(f.plannerMap, isTrue);
      final none = const AgentTools().toFeatures();
      expect(none.brief, isFalse);
      expect(none.tool, isFalse);
      expect(none.api, isFalse);
      expect(none.plannerMap, isFalse);
    });

    test('the tool without the map is not a feature, and does not assert', () {
      final f = const AgentTools(codeMapTool: true).toFeatures();
      expect(f.tool, isFalse);
      expect(f.brief, isFalse);
    });
  });
}
