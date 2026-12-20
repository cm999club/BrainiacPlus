import 'dart:async';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// «Approfondisci» in a panel test: the research runs on fakes — one good
/// page, and a model that answers at once, with [content] as the proposal.
/// The proposal lands in the project folder like a real one.
Override fakeResearch({String content = '- Usa Riverpod 3'}) =>
    researchPipelineFactoryProvider.overrideWithValue(
      (ref, r) => ResearchPipeline(
        paramsFor: ModelParamsSource.fixed().call,
        llm: (prompt, {required params, signal}) async {
          if (prompt.contains('"queries"')) {
            return '{"questions": ["Quale?"], "queries": ["flutter 2026"]}';
          }
          if (prompt.contains('IRRILEVANTE')) return '- Riverpod 3 è stabile';
          return '```content\n$content\n```\n'
              'MOTIVAZIONE:\n- Riverpod 3 è stabile [1]';
        },
        search: (q) async => const [
          SearchResult(
            title: 'Riverpod',
            url: 'https://riverpod.dev/docs',
            provider: 'searxng',
          ),
        ],
        fetch: (url) async =>
            ReadablePage(url: url, title: 'Page', text: 'Testo'),
      ),
    );

/// The container of the app under test, to reach the research controller.
ProviderContainer containerOf(WidgetTester t, Type widget) =>
    ProviderScope.containerOf(t.element(find.byType(widget)));

/// «Approfondisci» whose model never answers, until the research is stopped.
Override stuckResearch() => researchPipelineFactoryProvider.overrideWithValue(
  (ref, r) => ResearchPipeline(
    paramsFor: ModelParamsSource.fixed().call,
    llm: (prompt, {required params, signal}) {
      final reply = Completer<String>();
      signal?.onCancel(() => reply.completeError(OllamaCancelledException()));
      return reply.future;
    },
    search: (q) async => const [],
    fetch: (url) async => ReadablePage(url: url, title: '', text: ''),
  ),
);
