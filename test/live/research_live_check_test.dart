/// «Approfondisci», live check: the real research pipeline on the real local
/// model and the real SearXNG, over real HTTP — the run that ended «Nessuna
/// fonte utile trovata» on Qwen3.8-27B before the thinking fix (2026-10-20).
///
/// Skipped unless `RESEARCH_LIVE=1`, so the normal suite ignores it:
///
///   RESEARCH_LIVE=1 flutter test test/live/research_live_check_test.dart
///
/// It needs llama-server with the `llamacpp` preset's model on
/// 127.0.0.1:8081 (`~/ai/scripts/qwenctl`) and SearXNG on 127.0.0.1:8888
/// (`docker compose -f ~/ai/compose/search.yml up -d`). The GPU runs one
/// inference at a time: do not run it beside another model call.
///
/// The research runs on a temporary copy of agent_workspace/rete7's
/// `.brainiac/` and `pubspec.yaml` (the description and the stack come from
/// the manifest), never on the real folder, for the description field; it
/// must end `proposed` with at least one source. `RESEARCH_LIVE_KEEP=1`
/// leaves the copy there.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/research/web_fetch.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const String _skipReason =
    'live check — RESEARCH_LIVE=1 flutter test '
    'test/live/research_live_check_test.dart';

const String _rete7 = '/home/utente/BrainiacPlus/agent_workspace/rete7';
const String _searxng = 'http://127.0.0.1:8888';

// ignore: avoid_print
void _log(String line) => print('RESEARCH-LIVE $line');

/// Every file under [dir] with its size and modification time, to prove the
/// real project was not touched.
Map<String, String> _snapshot(Directory dir) => {
  for (final e in dir.listSync(recursive: true).whereType<File>())
    e.path: '${e.lengthSync()}@${e.lastModifiedSync().toIso8601String()}',
};

Future<void> _mustAnswer(String what, String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    await response.drain<void>();
    if (response.statusCode >= 500) {
      fail('$what answered ${response.statusCode} at $url');
    }
  } on Object catch (e) {
    fail('$what is not reachable at $url: $e');
  } finally {
    client.close(force: true);
  }
}

void main() {
  final live = Platform.environment['RESEARCH_LIVE'] == '1';

  group('research live check', skip: live ? null : _skipReason, () {
    late Directory project;
    late Map<String, String> realBefore;

    setUpAll(() async {
      // The real network, not flutter_test's: nothing installs the mock
      // client unless a widget binding starts, but say it.
      HttpOverrides.global = null;
      await _mustAnswer(
        'llama-server',
        '${LocalAiPresets.llamacppBaseUrl}/v1/models',
      );
      await _mustAnswer('SearXNG', '$_searxng/healthz');

      realBefore = _snapshot(Directory('$_rete7/.brainiac'));
      project = Directory.systemTemp.createTempSync('research_live_rete7_');
      final brainiac = Directory('${project.path}/.brainiac')..createSync();
      for (final f in Directory(
        '$_rete7/.brainiac',
      ).listSync().whereType<File>()) {
        f.copySync('${brainiac.path}/${f.uri.pathSegments.last}');
      }
      File('$_rete7/pubspec.yaml').copySync('${project.path}/pubspec.yaml');
      _log('copy: ${project.path}');
    });

    tearDownAll(() {
      if (Platform.environment['RESEARCH_LIVE_KEEP'] == '1') return;
      if (project.existsSync()) project.deleteSync(recursive: true);
    });

    test('the description of rete7: a proposal with sources', () async {
      final model = OllamaService(
        baseUrl: LocalAiPresets.llamacppBaseUrl,
        model: LocalAiPresets.llamacppModel,
      );
      final pipeline = ResearchPipeline(
        paramsFor: ModelParamsSource.fixed().call,
        llm: gatedResearchLlm(InferenceGate(), model),
        search: (q) => WebSearchService(searxngEndpoint: _searxng).search(q),
        fetch: (url) => fetchReadable(url),
      );

      final started = DateTime.now();
      final stages = <String>[];
      ResearchStage? stage;
      var stageStart = started;
      void closeStage(DateTime at) {
        if (stage == null) return;
        stages.add('${stage!.name} ${at.difference(stageStart).inSeconds}s');
      }

      final out = await pipeline.run(
        ResearchRequest(
          projectPath: project.path,
          field: ContextField.description,
        ),
        onProgress: (p) {
          final at = DateTime.now();
          if (p.stage != stage) {
            closeStage(at);
            stage = p.stage;
            stageStart = at;
          }
          _log(
            '+${at.difference(started).inSeconds}s '
            '${p.stage.name}: ${p.message}',
          );
        },
      );
      final total = DateTime.now().difference(started);

      final st = out.stats;
      _log('outcome: ${out.kind.name} — ${out.message}');
      _log('total: ${total.inSeconds}s; stages: ${stages.join(', ')}');
      _log(
        'stats: ${st.queries} queries, ${st.hits} hits, '
        '${st.pagesRead} pages read, ${st.notesKept} notes kept, '
        '${st.modelCalls} model calls, ${st.emptyAnswers} empty answers',
      );
      for (final w in out.warnings) {
        _log('warning: $w');
      }
      final saved = const ProjectSourcesService().list(project.path);
      for (final s in saved) {
        _log('source: [${s.provider}] ${s.title} — ${s.url}');
      }
      final proposal = out.proposal;
      if (proposal != null) {
        _log('proposal:\n${proposal.content}');
        _log('rationale:\n${proposal.rationale}');
      }
      final lastRun = const ProjectResearchLinkService().lastRun(project.path);
      _log('lastRun: ${jsonEncode(lastRun)}');

      expect(out.kind, ResearchOutcomeKind.proposed, reason: out.message);
      expect(proposal!.sourceIds, isNotEmpty);
      expect(saved, isNotEmpty);
      expect(lastRun?['kind'], 'proposed');
      expect(
        _snapshot(Directory('$_rete7/.brainiac')),
        realBefore,
        reason: 'the real rete7 folder is never written',
      );
    }, timeout: const Timeout(Duration(minutes: 20)));
  });
}
