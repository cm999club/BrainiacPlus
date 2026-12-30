import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_prompts.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const _questionsReply =
    '{"questions": ["Quale state management?"], '
    '"queries": ["flutter state management 2026"]}';

/// A model that tells the three calls apart by the prompt, like the real one
/// is asked to: questions (JSON), a note per page, the proposal.
String fakeLlm(String prompt) {
  if (prompt.contains('"queries"')) return _questionsReply;
  if (prompt.contains('IRRILEVANTE')) {
    return prompt.contains('junk.dev')
        ? 'IRRILEVANTE'
        : '- Riverpod 3 è stabile';
  }
  return '```content\n- Usa Riverpod 3\n```\n'
      'MOTIVAZIONE:\n- Riverpod 3 è stabile [1]';
}

class _Call {
  final String prompt;
  final ModelParams params;
  final CancellationSignal? signal;
  _Call(this.prompt, this.params, this.signal);
  ModelUse get use => params.use;
  double? get temperature => params.temperature;
  int? get maxTokens => params.maxTokens;
  bool get isQuestions => prompt.contains('"queries"');
  bool get isNote => prompt.contains('IRRILEVANTE');
  bool get isAudit => prompt.contains('FACTS OF THE PROJECT');
  bool get isContext => prompt.contains('CONTEXT FROM THE SOURCES');
  bool get isCompose => !isQuestions && !isNote && !isAudit && !isContext;
}

class _FakeNotebook implements NotebookResearch {
  List<SourceNote> notes;
  Object? error;
  Duration spends;
  void Function(Duration)? advance;
  int calls = 0;
  List<String>? gotQuestions;
  List<String>? gotPages;
  String? gotPath;
  CancellationSignal? gotSignal;

  _FakeNotebook({
    this.notes = const [],
    this.error,
    this.spends = Duration.zero,
    this.advance,
  });

  @override
  Future<List<SourceNote>> gather({
    required String projectPath,
    required List<String> questions,
    List<String> pages = const [],
    void Function(String message)? onStatus,
    CancellationSignal? signal,
  }) async {
    calls++;
    gotSignal = signal;
    gotPath = projectPath;
    gotQuestions = questions;
    gotPages = pages;
    onStatus?.call('Gemini Notebook 1/1');
    advance?.call(spends);
    if (error != null) throw error!;
    return notes;
  }
}

class _RefusingProposals extends ProjectProposalsService {
  const _RefusingProposals();
  @override
  bool save(String projectPath, ContextProposal p) => false;
}

SourceNote _nbNote(
  String note, {
  String url = 'https://notebooklm.google.com/n',
}) =>
    SourceNote(url: url, title: 'Notebook', provider: 'notebooklm', note: note);

/// The profiles with the research profile edited the way a settings file
/// would be: [edit] gets the profile's JSON and its `calls`.
ModelProfiles _researchEdited(
  void Function(Map<String, Object?> research, Map<String, Object?> calls) edit,
) {
  final json =
      jsonDecode(jsonEncode(ModelProfiles.defaults.toJson()))
          as Map<String, Object?>;
  final research =
      (json['profiles']! as Map<String, Object?>)['research']!
          as Map<String, Object?>;
  edit(research, research['calls']! as Map<String, Object?>);
  return ModelProfiles.fromJson(json);
}

/// What a call that ran out of tokens with no limit to raise tells.
const _outOfTokensNoLimit =
    'Il modello ha riempito il contesto ragionando e la risposta è vuota: '
    'senza un limite non c\'è niente da raddoppiare, quindi non l\'ho '
    'ripetuto';

void main() {
  late Directory proj;
  late List<_Call> calls;
  late List<String> searched;
  late List<String> fetched;
  const sources = ProjectSourcesService();
  const proposals = ProjectProposalsService();

  setUp(() {
    proj = Directory.systemTemp.createTempSync('research');
    File('${proj.path}/.brainiac/rules.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('- Usa Provider');
    calls = [];
    searched = [];
    fetched = [];
  });
  tearDown(() => proj.deleteSync(recursive: true));

  /// A pipeline on fakes. [reply] answers the model; by default the search
  /// finds a good page and a junk one for every query.
  ResearchPipeline pipeline({
    String Function(String prompt)? reply,
    Future<List<SearchResult>> Function(String query)? search,
    Future<ReadablePage> Function(String url)? fetch,
    NotebookResearch? notebook,
    DateTime Function()? now,
    ProjectProposalsService? store,
    Future<String> Function(_Call call)? llm,
    Duration? fetchTimeout,
    ModelParams Function(ModelUse use)? paramsFor,
    Duration? ceiling,
  }) {
    return ResearchPipeline(
      paramsFor: paramsFor ?? ModelParamsSource.fixed().call,
      ceiling: ceiling,
      llm: (prompt, {required params, signal}) {
        final call = _Call(prompt, params, signal);
        calls.add(call);
        if (llm != null) return llm(call);
        return Future.value((reply ?? fakeLlm)(prompt));
      },
      search:
          search ??
          (q) async {
            searched.add(q);
            return const [
              SearchResult(
                title: 'Riverpod',
                url: 'https://riverpod.dev/docs',
                provider: 'searxng',
              ),
              SearchResult(
                title: 'Junk',
                url: 'https://junk.dev/x',
                provider: 'searxng',
              ),
            ];
          },
      fetch:
          fetch ??
          (url) async {
            fetched.add(url);
            return ReadablePage(
              url: url,
              title: 'Page $url',
              text: 'Testo di $url',
            );
          },
      notebook: notebook,
      proposals: store ?? const ProjectProposalsService(),
      now: now,
      fetchTimeout: fetchTimeout ?? ResearchPipeline.pageFetchTimeout,
    );
  }

  ResearchRequest rules({
    String? focus,
    bool useNotebook = false,
    bool feedNotebook = false,
  }) => ResearchRequest(
    projectPath: proj.path,
    field: ContextField.rules,
    focus: focus,
    useNotebook: useNotebook,
    feedNotebook: feedNotebook,
  );

  group('what goes to the model', () {
    test('a token or key in the project text does not reach it', () async {
      final token = 'bpgw_${'a' * 43}';
      File('${proj.path}/.brainiac/rules.md').writeAsStringSync(
        '- Usa Provider $token\nANTHROPIC_API_KEY=sk-ant-zzzzzzzzzzzzzzzz',
      );
      await pipeline().run(rules(focus: 'sicurezza'));
      expect(calls, isNotEmpty);
      for (final c in calls) {
        expect(c.prompt, isNot(contains(token)));
        expect(c.prompt, isNot(contains('sk-ant-zzzzzzzzzzzzzzzz')));
      }
    });
  });

  // Review of 402cdb42, regress-1-2-research-and-records: the focus, the
  // rules and the description are the person's text, filtered as the Chat
  // filters it (scrubSecretValues): a dummy .env value such as lm-studio
  // stays whole, a value that looks like a real key does not.
  group('the person\'s text, as the Chat sends it', () {
    const realLooking = 'k3y-made-up-0123456789abcdefghij0123';
    setUp(() {
      File('${proj.path}/.env').writeAsStringSync(
        'OPENAI_API_KEY=lm-studio\nANTHROPIC_API_KEY=$realLooking\n',
      );
      File('${proj.path}/.brainiac/rules.md').writeAsStringSync(
        '- Il backend locale è lm-studio sulla porta 1234.\n'
        '- La chiave è $realLooking\n',
      );
    });

    test('to the model', () async {
      await pipeline().run(rules(focus: 'come collego lm-studio al progetto'));
      expect(calls, isNotEmpty);
      final all = calls.map((c) => c.prompt).join('\n');
      expect(all, contains('come collego lm-studio al progetto'));
      expect(all, contains('Il backend locale è lm-studio sulla porta 1234.'));
      expect(all, isNot(contains('[valore nascosto: OPENAI_API_KEY]')));
      expect(all, isNot(contains(realLooking)));
    });

    test('to the fallback web search', () async {
      await pipeline(
        reply: (prompt) => 'nessuna idea',
      ).run(rules(focus: 'come collego lm-studio con $realLooking'));
      expect(searched, isNotEmpty);
      for (final q in searched) {
        expect(q, contains('come collego lm-studio'));
        expect(q, isNot(contains(realLooking)));
      }
    });
  });

  group('the fallback web query', () {
    test('a key or token in the focus never reaches the web search', () async {
      final token = 'bpgw_${'a' * 43}';
      final age = 'AGE-SECRET-KEY-1${'Q' * 58}';
      final out = await pipeline(
        reply: (prompt) => 'nessuna idea',
      ).run(rules(focus: 'come usare $token con $age'));
      expect(searched, isNotEmpty, reason: 'the fallback query was searched');
      for (final q in searched) {
        expect(q, isNot(contains(token)));
        expect(q, isNot(contains(age)));
        expect(q, contains('come usare'));
      }
      expect(out.warnings.join('\n'), isNot(contains(token)));
      expect(out.warnings.join('\n'), isNot(contains(age)));
    });
  });

  group('happy path', () {
    test('proposes the new content, cites the useful page only', () async {
      final stages = <ResearchStage>[];
      final at = DateTime.utc(2026, 10, 13, 12);
      final out = await pipeline(now: () => at).run(
        rules(focus: 'sicurezza'),
        onProgress: (p) {
          if (stages.isEmpty || stages.last != p.stage) stages.add(p.stage);
        },
      );

      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.message, 'Proposta pronta: 1 fonte');
      final p = out.proposal!;
      expect(p.content, '- Usa Riverpod 3');
      expect(p.baseContent, '- Usa Provider');
      expect(p.rationale, '- Riverpod 3 è stabile [1]');
      expect(p.field, ContextField.rules);
      expect(p.origin, ProposalOrigin.research);
      expect(p.focus, 'sicurezza');
      expect(p.id, newProposalId(at));
      expect(p.createdAt, at);
      expect(p.sourceIds, hasLength(1)); // the junk page was dropped

      final saved = sources.list(proj.path);
      expect(saved, hasLength(1));
      expect(saved.single.id, p.sourceIds.single);
      expect(saved.single.url, 'https://riverpod.dev/docs');
      expect(saved.single.provider, 'searxng');
      expect(saved.single.usedBy, [p.id]);
      expect(saved.single.excerpt, '- Riverpod 3 è stabile');

      expect(proposals.list(proj.path).single.id, p.id);
      // Never writes the field itself: only accepting does.
      expect(
        File('${proj.path}/.brainiac/rules.md').readAsStringSync(),
        '- Usa Provider',
      );
      expect(stages, [
        ResearchStage.questions,
        ResearchStage.searching,
        ResearchStage.reading,
        ResearchStage.notes,
        ResearchStage.composing,
        ResearchStage.done,
      ]);
    });

    test('every outcome carries what the research did', () async {
      final out = await pipeline().run(rules());
      final st = out.stats;
      expect(
        (
          st.queries,
          st.hits,
          st.pagesRead,
          st.notesKept,
          st.modelCalls,
          st.emptyAnswers,
        ),
        (1, 2, 2, 1, 4, 0),
      );
    });

    test(
      'a call asked again counts twice, and its empty answers too',
      () async {
        var first = true;
        final out = await pipeline(
          llm: (call) async {
            if (call.isQuestions && first) {
              first = false;
              throw const ResearchOutOfTokens();
            }
            return fakeLlm(call.prompt);
          },
        ).run(rules());
        expect(out.stats.modelCalls, 5);
        expect(out.stats.emptyAnswers, 1);
      },
    );

    test('plural of the message follows the number of sources', () async {
      final out = await pipeline(
        reply: (p) => p.contains('"queries"')
            ? _questionsReply
            : p.contains('IRRILEVANTE')
            ? '- nota'
            : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.message, 'Proposta pronta: 2 fonti');
    });

    test('each call has its own temperature, budget and the signal', () async {
      final signal = CancellationSignal();
      await pipeline().run(rules(), signal: signal);
      final questions = calls.firstWhere((c) => c.isQuestions);
      final note = calls.firstWhere((c) => c.isNote);
      final compose = calls.firstWhere((c) => c.isCompose);
      expect((questions.temperature, questions.maxTokens), (0.2, 600));
      expect((note.temperature, note.maxTokens), (0.1, 400));
      expect((compose.temperature, compose.maxTokens), (0.3, 3000));
      expect(calls.every((c) => identical(c.signal, signal)), isTrue);
      expect(calls.where((c) => c.isQuestions), hasLength(1));
      expect(calls.where((c) => c.isNote), hasLength(2));
      expect(calls.where((c) => c.isCompose), hasLength(1));
    });

    group('the research reads its profile, per call', () {
      test('every call names its use and carries the profile\'s reasoning: '
          'off by default, so the body is the one of before', () async {
        await pipeline().run(rules());
        expect(
          {for (final c in calls) c.use},
          {
            ModelUse.researchQuestions,
            ModelUse.researchNote,
            ModelUse.researchCompose,
          },
        );
        for (final c in calls) {
          expect(c.params.thinking, ThinkingMode.off, reason: '${c.use}');
          expect(c.params.reasoningBudget, isNull, reason: '${c.use}');
          expect(c.params.timeLimit, isNull, reason: '${c.use}');
        }
      });

      test('a profile that lets the model reason reaches every call, and '
          'the room to reason is added to each answer', () async {
        final profiles = _researchEdited((r, _) => r['thinking'] = 'on');
        await pipeline(
          paramsFor: ModelParamsSource.fixed(profiles).call,
        ).run(rules());
        for (final c in calls) {
          expect(c.params.thinking, ThinkingMode.on, reason: '${c.use}');
          expect(c.params.reasoningBudget, 4096, reason: '${c.use}');
        }
        expect([for (final c in calls) c.maxTokens]..sort(), [
          400 + 4096,
          400 + 4096,
          600 + 4096,
          3000 + 4096,
        ]);
      });

      test('a row override turns reasoning on for the proposal only: one '
          'call that reasons instead of four', () async {
        final profiles = _researchEdited(
          (_, calls) =>
              (calls['researchCompose']! as Map<String, Object?>)['thinking'] =
                  'on',
        );
        await pipeline(
          paramsFor: ModelParamsSource.fixed(profiles).call,
        ).run(rules());
        for (final c in calls) {
          expect(
            c.params.thinking,
            c.isCompose ? ThinkingMode.on : ThinkingMode.off,
            reason: '${c.use}',
          );
        }
        expect(calls.firstWhere((c) => c.isCompose).maxTokens, 3000 + 4096);
        expect(calls.firstWhere((c) => c.isQuestions).maxTokens, 600);
        expect(calls.firstWhere((c) => c.isNote).maxTokens, 400);
      });

      test('a change made while a research runs reaches its next call, and '
          'no call before it', () async {
        var profiles = ModelProfiles.defaults;
        final out = await pipeline(
          paramsFor: (use) => resolveModelParams(profiles, use),
          llm: (call) async {
            // The user flips the switch while the questions are answered.
            if (call.isQuestions) {
              profiles = _researchEdited((r, _) => r['thinking'] = 'on');
            }
            return fakeLlm(call.prompt);
          },
        ).run(rules());
        expect(out.kind, ResearchOutcomeKind.proposed);
        expect(
          [for (final c in calls) c.params.thinking],
          [
            ThinkingMode.off,
            for (var i = 1; i < calls.length; i++) ThinkingMode.on,
          ],
        );
      });
    });

    test('all three kinds of call are told today\'s date, from the '
        'pipeline\'s clock', () async {
      await pipeline(now: () => DateTime(2026, 10, 18, 9, 30)).run(rules());
      expect(calls.where((c) => c.isQuestions), hasLength(1));
      expect(calls.where((c) => c.isNote), isNotEmpty);
      expect(calls.where((c) => c.isCompose), hasLength(1));
      for (final c in calls) {
        expect(c.prompt, contains('OGGI: 2026-10-18'), reason: c.prompt);
      }
    });

    test('the proposal is told what the project is: its stack, and the '
        'notes are taken for it', () async {
      File('${proj.path}/index.html').writeAsStringSync('<html></html>');
      File(
        '${proj.path}/.brainiac/description.md',
      ).writeAsStringSync('Un sito statico per la palestra. Ha tre pagine.');
      final stack = projectStackBlock(proj.path);
      expect(stack, isNotEmpty);
      final folder = proj.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

      await pipeline().run(rules());

      expect(calls.firstWhere((c) => c.isCompose).prompt, contains(stack));
      final notes = calls.where((c) => c.isNote).toList();
      expect(notes, isNotEmpty);
      for (final n in notes) {
        expect(
          n.prompt,
          contains(
            'THE NOTES ARE FOR THE PROJECT: $folder — Un sito statico per la '
            'palestra',
          ),
        );
      }
    });

    test('the model sees the field, its content and the notes', () async {
      await pipeline().run(rules(focus: 'sicurezza'));
      expect(calls.first.prompt, contains('- Usa Provider'));
      expect(calls.first.prompt, contains('sicurezza'));
      final compose = calls.firstWhere((c) => c.isCompose).prompt;
      expect(compose, contains('- Usa Provider'));
      expect(compose, contains('[1] Page https://riverpod.dev/docs'));
      expect(compose, contains('- Riverpod 3 è stabile'));
    });

    test('a plan keeps the steps already done', () async {
      File(
        '${proj.path}/.brainiac/plan.md',
      ).writeAsStringSync('# Piano\n\n- [x] Setup\n- [ ] Login\n');
      final out = await pipeline(
        reply: (p) => fakeLlm(p).contains('```content')
            ? '```content\n- [ ] Login con OAuth\n- [ ] Test\n```\n'
                  'MOTIVAZIONE:\n- OAuth [1]'
            : fakeLlm(p),
      ).run(ResearchRequest(projectPath: proj.path, field: ContextField.plan));
      expect(out.kind, ResearchOutcomeKind.proposed);
      final content = out.proposal!.content;
      expect(content, contains('- [x] Setup'));
      expect(
        content.indexOf('Setup'),
        lessThan(content.indexOf('Login con OAuth')),
      );
      expect(out.proposal!.baseContent, contains('- [ ] Login'));
    });

    test('a done step the model rewrote as open stays done', () async {
      File(
        '${proj.path}/.brainiac/plan.md',
      ).writeAsStringSync('# Piano\n\n- [x] Setup\n- [ ] Login\n');
      final out = await pipeline(
        reply: (p) => fakeLlm(p).contains('```content')
            ? '```content\n- [ ] Setup\n- [ ] Login con OAuth\n```\n'
                  'MOTIVAZIONE:\n- OAuth [1]'
            : fakeLlm(p),
      ).run(ResearchRequest(projectPath: proj.path, field: ContextField.plan));
      expect(out.kind, ResearchOutcomeKind.proposed);
      final content = out.proposal!.content;
      expect('- [x] Setup'.allMatches(content).length, 1);
      expect(content, isNot(contains('- [ ] Setup')));
    });

    test('a new skill is proposed under its name', () async {
      final out =
          await pipeline(
            reply: (p) => fakeLlm(p).contains('```content')
                ? '```content\nCome rilasciare\n1. `make release`\n```\n'
                      'MOTIVAZIONE:\n- comando [1]'
                : fakeLlm(p),
          ).run(
            ResearchRequest(
              projectPath: proj.path,
              field: ContextField.skill,
              skill: 'deploy',
            ),
          );
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(calls.first.prompt, contains('SKILL "deploy"'));
      final p = out.proposal!;
      expect(p.field, ContextField.skill);
      expect(p.skill, 'deploy');
      expect(p.baseContent, '');
      expect(
        proposals.forField(proj.path, ContextField.skill, skill: 'deploy'),
        hasLength(1),
      );
    });
  });

  test('a skill with no usable name is refused before any call', () async {
    for (final name in <String?>[null, '', '日本語']) {
      final out = await pipeline().run(
        ResearchRequest(
          projectPath: proj.path,
          field: ContextField.skill,
          skill: name,
        ),
      );
      expect(out.kind, ResearchOutcomeKind.failed, reason: '$name');
    }
    expect(calls, isEmpty);
    expect(searched, isEmpty);
  });

  test('a listener that throws does not stop the research', () async {
    final out = await pipeline().run(
      rules(),
      onProgress: (p) => throw StateError('ui gone'),
    );
    expect(out.kind, ResearchOutcomeKind.proposed);
  });

  group('collecting sources', () {
    test('round-robin over the queries, deduped, six at most', () async {
      var inFlight = 0;
      var peak = 0;
      final out = await pipeline(
        reply: (p) => p.contains('"queries"')
            ? '{"questions": [], "queries": ["q1", "q2", "q3", "q4", "q5"]}'
            : p.contains('IRRILEVANTE')
            ? '- nota'
            : fakeLlm(p),
        search: (q) async {
          searched.add(q);
          return [
            const SearchResult(
              title: 'Shared',
              url: 'https://shared.dev',
              provider: 'searxng',
            ),
            for (final n in ['a', 'b'])
              SearchResult(
                title: '$q$n',
                url: 'https://$q.dev/$n',
                provider: 'searxng',
              ),
          ];
        },
        fetch: (url) async {
          fetched.add(url);
          inFlight++;
          peak = math.max(peak, inFlight);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          inFlight--;
          return ReadablePage(url: url, title: 'T', text: 'testo');
        },
      ).run(rules());

      expect(searched, ['q1', 'q2', 'q3', 'q4']); // four queries at most
      expect(fetched, [
        'https://shared.dev',
        'https://q1.dev/a',
        'https://q2.dev/a',
        'https://q3.dev/a',
        'https://q4.dev/a',
        'https://q1.dev/b',
      ]);
      expect(peak, ResearchPipeline.fetchParallel);
      expect(out.proposal!.sourceIds, hasLength(6));
    });

    test('a search that fails costs only its own results', () async {
      final out = await pipeline(
        reply: (p) => p.contains('"queries"')
            ? '{"questions": ["d?"], "queries": ["rotta", "buona"]}'
            : fakeLlm(p),
        search: (q) async {
          searched.add(q);
          if (q == 'rotta') throw const SocketException('down');
          return const [
            SearchResult(
              title: 'Riverpod',
              url: 'https://riverpod.dev/docs',
              provider: 'searxng',
            ),
          ];
        },
      ).run(rules());
      expect(searched, ['rotta', 'buona']);
      expect(out.kind, ResearchOutcomeKind.proposed);
    });

    test('a page that cannot be fetched is skipped', () async {
      final out = await pipeline(
        reply: (p) => p.contains('IRRILEVANTE') ? '- nota' : fakeLlm(p),
        fetch: (url) async {
          fetched.add(url);
          if (url.contains('junk.dev')) throw const HttpException('HTTP 404');
          return ReadablePage(url: url, title: 'T', text: 'testo');
        },
      ).run(rules());
      expect(fetched, hasLength(2));
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.proposal!.sourceIds, hasLength(1));
      expect(sources.list(proj.path).single.url, 'https://riverpod.dev/docs');
    });

    test('a page that never finishes is skipped after its time and the '
        'research goes on', () async {
      final out = await pipeline(
        fetchTimeout: const Duration(milliseconds: 50),
        reply: (p) => p.contains('IRRILEVANTE') ? '- nota' : fakeLlm(p),
        fetch: (url) {
          fetched.add(url);
          // junk.dev sends its headers and stalls: the future never completes.
          if (url.contains('junk.dev')) return Completer<ReadablePage>().future;
          return Future.value(
            ReadablePage(url: url, title: 'T', text: 'testo'),
          );
        },
      ).run(rules()).timeout(const Duration(seconds: 10));
      expect(fetched, hasLength(2));
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.proposal!.sourceIds, hasLength(1));
      expect(sources.list(proj.path).single.url, 'https://riverpod.dev/docs');
    });

    test(
      'a fetch that times out by itself is skipped like any failure',
      () async {
        final out = await pipeline(
          reply: (p) => p.contains('IRRILEVANTE') ? '- nota' : fakeLlm(p),
          fetch: (url) async {
            if (url.contains('junk.dev')) throw TimeoutException('30 s');
            return ReadablePage(url: url, title: 'T', text: 'testo');
          },
        ).run(rules());
        expect(out.kind, ResearchOutcomeKind.proposed);
        expect(out.proposal!.sourceIds, hasLength(1));
      },
    );

    test('Stop during a fetch that never completes ends the research at '
        'once, not at the page deadline', () async {
      final signal = CancellationSignal();
      final fetching = Completer<void>();
      final run = pipeline(
        // The page deadline is far off: only the cancel can end this in time.
        fetchTimeout: const Duration(minutes: 5),
        fetch: (url) {
          if (!fetching.isCompleted) fetching.complete();
          return Completer<ReadablePage>().future;
        },
      ).run(rules(), signal: signal);
      await fetching.future;
      signal.cancel();

      final out = await run.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw StateError('Stop did not end the research'),
      );
      expect(out.kind, ResearchOutcomeKind.cancelled);
      expect(out.message, 'Ricerca annullata');
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
    });

    test('a page with no readable text costs no model call', () async {
      await pipeline(
        fetch: (url) async => ReadablePage(
          url: url,
          title: 'T',
          text: url.contains('junk.dev') ? '  ' : 'testo',
        ),
      ).run(rules());
      expect(calls.where((c) => c.isNote), hasLength(1));
    });

    test('only http and https addresses are read', () async {
      await pipeline(
        search: (q) async => const [
          SearchResult(title: 'F', url: 'file:///etc/passwd', provider: 'x'),
          SearchResult(title: 'N', url: 'not a url', provider: 'x'),
          SearchResult(title: 'R', url: 'https://riverpod.dev/docs'),
        ],
        fetch: (url) async {
          fetched.add(url);
          return ReadablePage(url: url, title: 'T', text: 'testo');
        },
      ).run(rules());
      expect(fetched, ['https://riverpod.dev/docs']);
    });
  });

  group('only the public web is read', () {
    test('this machine and the local network are never fetched', () async {
      await pipeline(
        search: (q) async => const [
          SearchResult(title: 'L', url: 'http://localhost:8080/admin'),
          SearchResult(title: 'L', url: 'http://127.0.0.1:8080/health'),
          SearchResult(title: 'L', url: 'http://[::1]/x'),
          SearchResult(title: 'R', url: 'http://192.168.1.1/router'),
          SearchResult(title: 'N', url: 'http://10.0.0.5/wiki'),
          SearchResult(title: 'T', url: 'http://100.64.0.1/tail'),
          SearchResult(title: 'I', url: 'http://intranet/wiki'),
          SearchResult(title: 'D', url: 'http://nas.local/share'),
          SearchResult(title: 'U', url: 'https://user:pw@riverpod.dev/x'),
          SearchResult(title: 'R', url: 'https://riverpod.dev/docs'),
        ],
        fetch: (url) async {
          fetched.add(url);
          return ReadablePage(url: url, title: 'T', text: 'testo');
        },
      ).run(rules());
      expect(fetched, ['https://riverpod.dev/docs']);
    });

    test(
      'a hit that is not public does not take a place among the six',
      () async {
        final out = await pipeline(
          reply: (p) => p.contains('"queries"')
              ? '{"questions": ["d?"], "queries": ["q"]}'
              : p.contains('IRRILEVANTE')
              ? '- nota'
              : fakeLlm(p),
          search: (q) async => [
            for (var i = 0; i < 6; i++)
              SearchResult(title: 'L$i', url: 'http://192.168.0.$i/x'),
            for (var i = 0; i < 6; i++)
              SearchResult(title: 'P$i', url: 'https://p$i.dev/x'),
          ],
          fetch: (url) async {
            fetched.add(url);
            return ReadablePage(url: url, title: 'T', text: 'testo');
          },
        ).run(rules());
        expect(fetched, hasLength(6));
        expect(fetched, everyElement(startsWith('https://p')));
        expect(out.proposal!.sourceIds, hasLength(6));
      },
    );

    test('a page that redirected to a local address is left out, unread '
        'by the model', () async {
      final out = await pipeline(
        reply: (p) => p.contains('IRRILEVANTE') ? '- nota' : fakeLlm(p),
        fetch: (url) async {
          fetched.add(url);
          return ReadablePage(
            url: url.contains('junk.dev') ? 'http://192.168.1.1/admin' : url,
            title: 'T',
            text:
                'testo di ${url.contains('junk.dev') ? 'una pagina interna' : 'riverpod'}',
          );
        },
      ).run(rules());

      expect(fetched, hasLength(2), reason: 'both were asked for');
      expect(calls.where((c) => c.isNote), hasLength(1));
      expect(
        calls.map((c) => c.prompt),
        everyElement(isNot(contains('interna'))),
      );
      expect(out.proposal!.sourceIds, hasLength(1));
      expect(sources.list(proj.path).single.url, 'https://riverpod.dev/docs');
    });
  });

  group('NotebookLM and cancelling', () {
    test('the pipeline hands its cancellation signal to NotebookLM', () async {
      final nb = _FakeNotebook(notes: [_nbNote('- x')]);
      final signal = CancellationSignal();

      await pipeline(
        notebook: nb,
      ).run(rules(useNotebook: true), signal: signal);

      expect(nb.gotSignal, same(signal));
    });

    test('a cancel met inside NotebookLM ends the research as cancelled, not '
        'as a warning', () async {
      final nb = _FakeNotebook(error: const AgentRunCancelled());

      final out = await pipeline(notebook: nb).run(rules(useNotebook: true));

      expect(out.kind, ResearchOutcomeKind.cancelled);
      expect(out.warnings, isEmpty);
      expect(proposals.list(proj.path), isEmpty);
    });
  });

  group('one note per address', () {
    String composePrompt() => calls.firstWhere((c) => c.isCompose).prompt;

    test('notes of one NotebookLM address are merged and the merge is cut to '
        '2000 characters, never inside a surrogate pair', () async {
      // 1990 + a newline + emoji of two code units each: the cut at 2000
      // would fall in the middle of the fifth emoji.
      final nb = _FakeNotebook(
        notes: [
          _nbNote('a' * 1990, url: 'https://nb.example/doc'),
          _nbNote('😀' * 20, url: 'https://nb.example/doc'),
        ],
      );

      await pipeline(notebook: nb).run(rules(useNotebook: true));

      final prompt = composePrompt();
      final merged = '${'a' * 1990}\n${'😀' * 4}';
      final at = prompt.indexOf(merged);
      expect(at, isNonNegative);
      final next = prompt.codeUnitAt(at + merged.length);
      expect(
        next >= 0xD800 && next <= 0xDBFF,
        isFalse,
        reason: 'a lone high surrogate follows the cut',
      );
      expect(prompt, isNot(contains('😀' * 5)));
    });

    test('a merge that fits is left whole', () async {
      final nb = _FakeNotebook(
        notes: [
          _nbNote('prima parte', url: 'https://nb.example/doc'),
          _nbNote('seconda parte', url: 'https://nb.example/doc'),
        ],
      );

      await pipeline(notebook: nb).run(rules(useNotebook: true));

      expect(composePrompt(), contains('prima parte\nseconda parte'));
    });

    test('a single note is not cut by the merge rule', () async {
      final nb = _FakeNotebook(
        notes: [_nbNote('b' * 2500, url: 'https://nb.example/doc')],
      );

      await pipeline(notebook: nb).run(rules(useNotebook: true));

      expect(composePrompt(), contains('b' * 2500));
    });
  });

  group('citations', () {
    test('[1], [2], [3] in the prompt are sourceIds[0], [1], [2]', () async {
      final nb = _FakeNotebook(
        notes: [_nbNote('- dal notebook', url: 'https://nb.example/doc')],
      );
      final out = await pipeline(
        notebook: nb,
        reply: (p) => p.contains('IRRILEVANTE') ? '- nota' : fakeLlm(p),
      ).run(rules(useNotebook: true));
      expect(out.kind, ResearchOutcomeKind.proposed);
      final p = out.proposal!;
      expect(p.sourceIds, hasLength(3));

      final registry = {for (final s in sources.list(proj.path)) s.id: s};
      final urls = [for (final id in p.sourceIds) registry[id]!.url];
      expect(urls, [
        'https://riverpod.dev/docs',
        'https://junk.dev/x',
        'https://nb.example/doc',
      ]);
      // The prompt numbered them in that order: [n] names sourceIds[n - 1].
      final compose = calls.firstWhere((c) => c.isCompose).prompt;
      for (var n = 1; n <= urls.length; n++) {
        expect(compose, contains('[$n] '), reason: 'label [$n]');
        final line = compose
            .split('\n')
            .firstWhere((l) => l.startsWith('[$n] '));
        expect(line, contains('(${urls[n - 1]})'), reason: 'label [$n]');
      }
      expect(compose, isNot(contains('[4] ')));
    });
  });

  group('questions', () {
    test('a reply that is not JSON falls back to the focus', () async {
      final out = await pipeline(
        reply: (p) => p.contains('"queries"') ? 'boh' : fakeLlm(p),
      ).run(rules(focus: 'sicurezza'));
      expect(searched, ['sicurezza']);
      expect(out.kind, ResearchOutcomeKind.proposed);
      // With no questions, the notes answer the query.
      expect(
        calls
            .where((c) => c.isNote)
            .every((c) => c.prompt.contains('1. sicurezza')),
        isTrue,
      );
    });

    String Function(String) noQuestions() =>
        (p) => p.contains('"queries"') ? 'boh' : fakeLlm(p);

    test('the warning says the model gave no questions, and what is '
        'searched instead', () async {
      final out = await pipeline(
        reply: noQuestions(),
      ).run(rules(focus: 'sicurezza'));
      expect(
        out.warnings,
        contains('Il modello non ha dato domande: cerco «sicurezza»'),
      );
    });

    test('with no focus, the first sentence of the description — never the '
        'folder name and the field', () async {
      File('${proj.path}/.brainiac/description.md').writeAsStringSync(
        'Calcetto 7 vs 7 — multigiocatore in stile FC 26. Si gioca '
        'online.\n\nAltro testo.',
      );
      await pipeline(reply: noQuestions()).run(rules());
      expect(searched, ['Calcetto 7 vs 7 — multigiocatore in stile FC 26']);
    });

    test('with no description either, the first line of the current '
        'content, without its list marker', () async {
      File(
        '${proj.path}/.brainiac/rules.md',
      ).writeAsStringSync('\n- Usa **Riverpod** per lo stato\n- Altro');
      await pipeline(reply: noQuestions()).run(rules());
      expect(searched, ['Usa Riverpod per lo stato']);
    });

    test('at most 12 words', () async {
      File('${proj.path}/.brainiac/rules.md').writeAsStringSync(
        '- uno due tre quattro cinque sei sette otto nove dieci undici '
        'dodici tredici quattordici',
      );
      await pipeline(reply: noQuestions()).run(rules());
      expect(searched, [
        'uno due tre quattro cinque sei sette otto nove dieci undici dodici',
      ]);
    });

    test('nothing to start from: no search at all, and the warning asks '
        'for a focus', () async {
      File('${proj.path}/.brainiac/rules.md').writeAsStringSync('');
      final out = await pipeline(reply: noQuestions()).run(rules());
      expect(searched, isEmpty);
      expect(out.kind, ResearchOutcomeKind.noSources);
      expect(
        out.warnings,
        contains(
          'Il modello non ha dato domande e non ho un testo da cui partire: '
          'scrivi su cosa concentrarmi',
        ),
      );
    });
  });

  group('a model that spends the whole budget reasoning', () {
    const retried =
        'Il modello ha esaurito i token ragionando: ripetuto con più spazio';
    const gaveUp =
        'Il modello ha esaurito i token ragionando anche con il doppio dello '
        'spazio: risposta vuota';

    test('is asked once more with twice the budget, and the warning says '
        'so', () async {
      var questionsCalls = 0;
      final out = await pipeline(
        llm: (call) async {
          if (call.isQuestions && questionsCalls++ == 0) {
            throw const ResearchOutOfTokens();
          }
          return fakeLlm(call.prompt);
        },
      ).run(rules());

      final asked = calls.where((c) => c.isQuestions).toList();
      expect([for (final c in asked) c.maxTokens], [600, 1200]);
      expect(searched, ['flutter state management 2026']);
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.warnings, [retried]);
    });

    test('out of tokens retries once with doubled params: both the answer '
        'and the room to reason, when the call reasons', () async {
      final profiles = _researchEdited((r, _) => r['thinking'] = 'on');
      var questionsCalls = 0;
      await pipeline(
        paramsFor: ModelParamsSource.fixed(profiles).call,
        llm: (call) async {
          if (call.isQuestions && questionsCalls++ == 0) {
            throw const ResearchOutOfTokens();
          }
          return fakeLlm(call.prompt);
        },
      ).run(rules());

      final asked = calls.where((c) => c.isQuestions).toList();
      expect(
        [for (final c in asked) c.maxTokens],
        [600 + 4096, 2 * 600 + 2 * 4096],
      );
      expect(
        [for (final c in asked) c.params.reasoningBudget],
        [4096, 2 * 4096],
      );
      // Only the length moves: the rest of the call is the same.
      expect(asked.last.params.use, ModelUse.researchQuestions);
      expect(asked.last.params.temperature, asked.first.params.temperature);
      expect(asked.last.params.thinking, asked.first.params.thinking);
    });

    test('with no limit an empty answer that hit the context warns without '
        'asking again: there is nothing to double', () async {
      final profiles = _researchEdited(
        (_, calls) =>
            (calls['researchNote']! as Map<String, Object?>)['answerTokens'] =
                'unlimited',
      );
      final out = await pipeline(
        paramsFor: ModelParamsSource.fixed(profiles).call,
        llm: (call) async => call.isNote
            ? throw const ResearchOutOfTokens()
            : fakeLlm(call.prompt),
      ).run(rules());

      final notes = calls.where((c) => c.isNote).toList();
      expect(notes, hasLength(2), reason: 'one call per page, not two');
      for (final c in notes) {
        expect(c.params.answerTokens, TokenLimit.unlimited);
        expect(c.maxTokens, isNull, reason: 'no max_tokens is sent');
      }
      expect(out.kind, ResearchOutcomeKind.noSources);
      expect(out.warnings, [_outOfTokensNoLimit]);
      expect(out.stats.emptyAnswers, 2);
    });

    test('a call with a limit on the answer but none on the reasoning has no '
        'cap to double either', () async {
      final profiles = _researchEdited((r, _) {
        r['thinking'] = 'on';
        r['thinkingTokens'] = 'unlimited';
      });
      var asked = 0;
      final out = await pipeline(
        paramsFor: ModelParamsSource.fixed(profiles).call,
        llm: (call) async {
          if (call.isQuestions) {
            asked++;
            throw const ResearchOutOfTokens();
          }
          return fakeLlm(call.prompt);
        },
      ).run(rules());
      expect(asked, 1);
      expect(out.warnings, contains(_outOfTokensNoLimit));
    });

    test('a second empty answer is a warning too, never a silent nothing, '
        'and the research goes on', () async {
      final out = await pipeline(
        llm: (call) async => call.isNote
            ? throw const ResearchOutOfTokens()
            : fakeLlm(call.prompt),
      ).run(rules());

      final notes = calls.where((c) => c.isNote).toList();
      expect([for (final c in notes) c.maxTokens], [400, 800, 400, 800]);
      expect(out.kind, ResearchOutcomeKind.noSources);
      // Said once each, however many calls ran out.
      expect(out.warnings, [retried, gaveUp]);
    });
  });

  group('no change, no sources, no proposal', () {
    test('every page irrelevant → noSources, nothing written', () async {
      final out = await pipeline(
        reply: (p) => p.contains('IRRILEVANTE') ? 'IRRILEVANTE' : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.noSources);
      expect(
        out.message,
        'Nessuna fonte utile: 1 ricerca, 2 risultati, 2 pagine lette, 0 note',
      );
      expect(out.proposal, isNull);
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
      expect(calls.where((c) => c.isCompose), isEmpty);
    });

    test('the message counts what was done: searches, results, pages, '
        'notes, and the empty answers of the model', () async {
      final out = await pipeline(
        reply: (p) => p.contains('IRRILEVANTE') ? '' : fakeLlm(p),
      ).run(rules());
      expect(
        out.message,
        'Nessuna fonte utile: 1 ricerca, 2 risultati, 2 pagine lette, 0 note, '
        '2 risposte vuote del modello',
      );
    });

    test('nothing found at all → noSources', () async {
      final out = await pipeline(search: (q) async => const []).run(rules());
      expect(out.kind, ResearchOutcomeKind.noSources);
      expect(fetched, isEmpty);
    });

    test(
      'the composer returns the current content → nothingToChange',
      () async {
        final out = await pipeline(
          reply: (p) => fakeLlm(p).contains('```content')
              ? '```content\n- Usa Provider\n```\nMOTIVAZIONE:\n- uguale [1]'
              : fakeLlm(p),
        ).run(rules());
        expect(out.kind, ResearchOutcomeKind.nothingToChange);
        expect(
          out.message,
          'Le fonti confermano il contenuto attuale: niente da cambiare',
        );
        expect(proposals.list(proj.path), isEmpty);
        expect(sources.file(proj.path).existsSync(), isFalse);
      },
    );

    test('an unusable composition → failed, nothing written', () async {
      final out = await pipeline(
        reply: (p) =>
            fakeLlm(p).contains('```content') ? 'solo chiacchiere' : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.failed);
      expect(out.message, 'Il modello non ha restituito un contenuto valido');
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
    });

    test('a reply cut off inside a code block is refused', () async {
      final out = await pipeline(
        reply: (p) => fakeLlm(p).contains('```content')
            ? '```content\n1. Esegui:\n```bash\nflutter te'
            : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.failed);
      expect(out.message, 'Il modello non ha restituito un contenuto valido');
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
    });

    test('a proposal that cannot be saved lets its sources go', () async {
      final out = await pipeline(
        store: const _RefusingProposals(),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.failed);
      expect(out.message, 'Non sono riuscito a salvare la proposta');
      expect(out.proposal, isNull);
      expect(sources.list(proj.path), isEmpty);
    });
  });

  group('NotebookLM', () {
    test('its notebook gets no page unless the person asked', () async {
      final nb = _FakeNotebook();
      await pipeline(notebook: nb).run(rules(useNotebook: true));
      expect(nb.gotPages, isEmpty);
    });

    test(
      'its notes join the web ones with no model call of their own',
      () async {
        final nb = _FakeNotebook(notes: [_nbNote('- risposta del notebook')]);
        final stages = <ResearchStage>[];
        final messages = <String>[];
        final out = await pipeline(notebook: nb).run(
          rules(useNotebook: true, feedNotebook: true),
          onProgress: (p) {
            if (stages.isEmpty || stages.last != p.stage) stages.add(p.stage);
            if (p.stage == ResearchStage.notebook) messages.add(p.message);
          },
        );

        expect(out.kind, ResearchOutcomeKind.proposed);
        // Two web pages → two note calls; the notebook's answer needs none.
        expect(calls.where((c) => c.isNote), hasLength(2));
        expect(nb.calls, 1);
        expect(nb.gotPath, proj.path);
        // Only the page that was useful, for the notebook to keep.
        expect(nb.gotPages, ['https://riverpod.dev/docs']);
        expect(nb.gotQuestions, ['Quale state management?']);
        expect(messages, contains('Gemini Notebook 1/1'));
        expect(stages, [
          ResearchStage.questions,
          ResearchStage.searching,
          ResearchStage.reading,
          ResearchStage.notes,
          ResearchStage.notebook,
          ResearchStage.composing,
          ResearchStage.done,
        ]);
        final compose = calls.firstWhere((c) => c.isCompose).prompt;
        expect(compose, contains('- risposta del notebook'));
        expect(out.proposal!.sourceIds, hasLength(2));
        expect(sources.list(proj.path).map((s) => s.provider).toSet(), {
          'searxng',
          'notebooklm',
        });
        expect(out.warnings, isEmpty);
      },
    );

    test('is not asked unless the request says so', () async {
      final nb = _FakeNotebook(notes: [_nbNote('- x')]);
      await pipeline(notebook: nb).run(rules());
      expect(nb.calls, 0);
      // Asked for, but nothing linked: the web alone does the job.
      final out = await pipeline().run(rules(useNotebook: true));
      expect(out.kind, ResearchOutcomeKind.proposed);
    });

    test('failing leaves a warning, the research goes on', () async {
      final nb = _FakeNotebook(error: StateError('sessione scaduta'));
      final out = await pipeline(notebook: nb).run(rules(useNotebook: true));
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.warnings, hasLength(1));
      expect(out.warnings.single, contains('Gemini Notebook'));
      expect(out.warnings.single, contains('sessione scaduta'));
    });

    test('alone, when the web finds nothing', () async {
      final nb = _FakeNotebook(notes: [_nbNote('- solo notebook')]);
      final out = await pipeline(
        notebook: nb,
        search: (q) async => const [],
      ).run(rules(useNotebook: true));
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.proposal!.sourceIds, hasLength(1));
    });

    test(
      'notes of one address are one source; a note with none is dropped',
      () async {
        final nb = _FakeNotebook(
          notes: [
            _nbNote('- a'),
            _nbNote('- b'),
            _nbNote('- senza indirizzo', url: ' '),
          ],
        );
        final out = await pipeline(
          notebook: nb,
          search: (q) async => const [],
        ).run(rules(useNotebook: true));
        final compose = calls.firstWhere((c) => c.isCompose).prompt;
        // «[n]» in the rationale must point at the nth source id.
        expect(compose, contains('[1] Notebook'));
        expect(compose, isNot(contains('[2]')));
        expect(compose, contains('- a'));
        expect(compose, contains('- b'));
        expect(compose, isNot(contains('senza indirizzo')));
        expect(out.proposal!.sourceIds, hasLength(1));
        expect(sources.list(proj.path), hasLength(1));
      },
    );
  });

  group('claim audit, for the description only', () {
    const facts = 'Calcetto 7 vs 7 — multigiocatore in stile FC 26.';
    const invented =
        'Calcetto 7 vs 7 — multigiocatore in stile FC 26. Si gioca nel '
        'browser con WebGPU. Come in FC 26, le partite sono rapide.';
    const audited =
        'Calcetto 7 vs 7 — multigiocatore in stile FC 26. Come in FC 26, '
        'le partite sono rapide.';

    ResearchRequest description() => ResearchRequest(
      projectPath: proj.path,
      field: ContextField.description,
    );

    setUp(() {
      File('${proj.path}/.brainiac/description.md').writeAsStringSync(facts);
    });

    const contextReply =
        '- Nel calcetto 7 contro 7 si gioca su campo ridotto [1]\n'
        '- FC 26 è un gioco di calcio di EA [2]';
    const withContext =
        '$facts\n\nContesto (dalle fonti):\n'
        '- Nel calcetto 7 contro 7 si gioca su campo ridotto [1]\n'
        '- FC 26 è un gioco di calcio di EA [2]';

    Future<String> model(
      _Call call, {
      String audit = audited,
      String context = contextReply,
    }) async {
      if (call.isQuestions) return _questionsReply;
      if (call.isNote) {
        return call.prompt.contains('junk.dev')
            ? '- nota junk'
            : '- nota riverpod';
      }
      if (call.isAudit) return audit;
      if (call.isContext) return context;
      return '```content\n$invented\n```\nMOTIVAZIONE:\n- piattaforma [1]';
    }

    test('a platform the compose invented is removed: the proposal is the '
        'audited text, and the warning says how many sentences went', () async {
      final stages = <ResearchStage>[];
      final messages = <String>[];
      final out = await pipeline(llm: model).run(
        description(),
        onProgress: (p) {
          if (stages.isEmpty || stages.last != p.stage) stages.add(p.stage);
          messages.add(p.message);
        },
      );

      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(out.proposal!.content, audited);
      expect(
        out.warnings,
        contains(
          'Il controllo ha tolto 1 frase non sostenuta dai fatti del '
          'progetto',
        ),
      );
      expect(stages.sublist(stages.length - 3), [
        ResearchStage.composing,
        ResearchStage.checking,
        ResearchStage.done,
      ]);
      expect(messages, contains('Controllo le affermazioni'));
      // questions + 2 notes + compose + audit
      expect(out.stats.modelCalls, 5);

      final audit = calls.singleWhere((c) => c.isAudit);
      expect(audit.prompt, contains(facts));
      expect(audit.prompt, contains(projectStackBlock(proj.path)));
      expect(audit.prompt, contains(invented));
      expect(
        audit.prompt,
        contains(
          'Return the proposal with every sentence removed, or rewritten, '
          'that states something about THIS project (its platform, engine, '
          'stack, networking, features, modes) that the facts do not say.',
        ),
      );
      expect(audit.prompt.trimRight(), endsWith('Reply with the text only.'));
      expect(audit.prompt, isNot(contains('nota riverpod')));
    });

    test('the audit has its own row, at the numbers it had before the '
        'profile', () async {
      await pipeline(llm: model).run(description());
      final audit = calls.singleWhere((c) => c.isAudit);
      expect(audit.use, ModelUse.researchAudit);
      expect((audit.temperature, audit.maxTokens), (0.1, 3000));
      expect(audit.params.thinking, ThinkingMode.off);
    });

    test('the sources\' context has its own row too: asked when the audit '
        'keeps the text as it is', () async {
      await pipeline(llm: (c) => model(c, audit: facts)).run(description());
      final context = calls.singleWhere((c) => c.isContext);
      expect(context.use, ModelUse.researchContext);
      expect((context.temperature, context.maxTokens), (0.1, 600));
      expect(context.params.thinking, ThinkingMode.off);
    });

    test('an audit that keeps everything says nothing', () async {
      final out = await pipeline(
        llm: (c) => model(c, audit: invented),
      ).run(description());
      expect(out.proposal!.content, invented);
      expect(out.warnings.where((w) => w.contains('controllo')), isEmpty);
    });

    test('an audit that leaves (almost) nothing keeps the description as it '
        'is, with the sources\' context below it', () async {
      for (final empty in ['', 'Calcetto 7 vs 7.']) {
        calls.clear();
        final out = await pipeline(
          llm: (c) => model(c, audit: empty),
        ).run(description());
        expect(out.kind, ResearchOutcomeKind.proposed, reason: empty);
        expect(out.proposal!.content, withContext, reason: empty);
        expect(out.warnings, [
          'Il controllo ha tolto 3 frasi non sostenute dai fatti del '
              'progetto; il contesto delle fonti è sotto',
        ], reason: empty);
      }
    });

    test('an audit that leaves only the current text still hands over the '
        'sources\' context: proposed, the description unchanged, the context '
        'below it with its [n]', () async {
      // The same text, up to spaces at the ends and runs of spaces.
      for (final same in [
        facts,
        '  Calcetto 7 vs 7 —  multigiocatore\nin '
            'stile FC 26.  ',
      ]) {
        calls.clear();
        final out = await pipeline(
          llm: (c) => model(c, audit: same),
        ).run(description());
        expect(out.kind, ResearchOutcomeKind.proposed, reason: same);
        expect(out.proposal!.content, withContext, reason: same);
        expect(out.proposal!.baseContent, facts);
        expect(out.warnings, [
          'Il controllo ha tolto 2 frasi non sostenute dai fatti del '
              'progetto; il contesto delle fonti è sotto',
        ]);
        // What the audit saw and what it took out, for whoever reports it.
        expect(out.audit!.before, invented);
        expect(out.audit!.removed, [
          'Si gioca nel browser con WebGPU.',
          'Come in FC 26, le partite sono rapide.',
        ]);
        // questions + 2 notes + compose + audit + context
        expect(out.stats.modelCalls, 6);
        final context = calls.singleWhere((c) => c.isContext).prompt;
        expect(context, contains('[1] '));
        expect(context, contains('- nota riverpod'));
        expect(context, contains('[2] '));
        expect(context, contains('- nota junk'));
        expect(context, contains(facts));
      }
    });

    test('the comparison is case-sensitive: a text that differs only in '
        'case is the audited proposal', () async {
      final lower = facts.toLowerCase();
      final out = await pipeline(
        llm: (c) => model(c, audit: lower),
      ).run(description());
      expect(out.proposal!.content, lower);
      expect(calls.where((c) => c.isContext), isEmpty);
    });

    test('the context keeps at most 3 bullets that cite a real source; with '
        'none usable it falls back to the notes\' first lines', () async {
      final many = await pipeline(
        llm: (c) => model(
          c,
          audit: facts,
          context:
              'Ecco:\n- a [1]\n- b [2]\n- c senza fonte\n- d [9]\n'
              '- e [1]\n- f [2]',
        ),
      ).run(description());
      expect(
        many.proposal!.content,
        '$facts\n\nContesto (dalle fonti):\n- a [1]\n- b [2]\n- e [1]',
      );

      final junk = await pipeline(
        llm: (c) => model(c, audit: facts, context: 'non so'),
      ).run(description());
      expect(
        junk.proposal!.content,
        '$facts\n\nContesto (dalle fonti):\n- nota riverpod [1]\n'
        '- nota junk [2]',
      );
    });

    test(
      'a description that already carries a context block gets the block '
      'replaced, not stacked, whether the audit returns the block or not',
      () async {
        const withOld = '$facts\n\nContesto (dalle fonti):\n- vecchio [1]';
        File(
          '${proj.path}/.brainiac/description.md',
        ).writeAsStringSync(withOld);
        for (final same in [withOld, facts]) {
          calls.clear();
          final out = await pipeline(
            llm: (c) => model(c, audit: same),
          ).run(description());
          expect(out.kind, ResearchOutcomeKind.proposed, reason: same);
          expect(out.proposal!.content, withContext, reason: same);
          expect(out.proposal!.baseContent, withOld);
          expect(calls.where((c) => c.isContext), hasLength(1), reason: same);
        }
      },
    );

    test('near the 1200-char cap only the whole bullets that fit are kept; '
        'with no room at all the description stays, nothing is asked and '
        'the warning says so', () async {
      final long = (facts + ' z' * 700).substring(0, 1160);
      File('${proj.path}/.brainiac/description.md').writeAsStringSync(long);
      final fits = await pipeline(
        llm: (c) => model(c, audit: long, context: '- a [1]\n- b [2]\n- c [1]'),
      ).run(description());
      expect(fits.kind, ResearchOutcomeKind.proposed);
      // room = 1200 − 1160 − 26 = 14: «- a [1]» (7) fits, «\n- b [2]» no more.
      expect(
        fits.proposal!.content,
        '$long\n\nContesto (dalle fonti):\n- a [1]',
      );
      expect(fits.proposal!.content.length, lessThanOrEqualTo(1200));

      calls.clear();
      final full = (facts + ' z' * 700).substring(0, 1190);
      File('${proj.path}/.brainiac/description.md').writeAsStringSync(full);
      final none = await pipeline(
        llm: (c) => model(c, audit: full),
      ).run(description());
      expect(none.kind, ResearchOutcomeKind.nothingToChange);
      expect(calls.where((c) => c.isContext), isEmpty);
      expect(none.stats.modelCalls, 5);
      expect(none.warnings, [
        'Il controllo ha tolto 2 frasi non sostenute dai fatti del progetto; '
            "per il contesto delle fonti non c'era spazio",
      ]);
    });

    test('the other fields are not audited', () async {
      final out = await pipeline().run(rules());
      expect(out.kind, ResearchOutcomeKind.proposed);
      expect(calls.where((c) => c.isAudit), isEmpty);
    });
  });

  group('the last run in research.json', () {
    const links = ProjectResearchLinkService();

    test('a research that found nothing leaves its trace: kind, message, '
        'field, stats, warnings, start and end', () async {
      var t = DateTime.utc(2026, 10, 20, 9);
      final out = await pipeline(
        now: () => t = t.add(const Duration(seconds: 1)),
        reply: (p) => p.contains('IRRILEVANTE') ? 'IRRILEVANTE' : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.noSources);

      final last = links.lastRun(proj.path)!;
      expect(last['kind'], 'noSources');
      expect(last['message'], out.message);
      expect(last['field'], 'rules');
      expect(last['stats'], out.stats.toJson());
      expect(last['warnings'], isEmpty);
      final started = DateTime.parse(last['startedAt']! as String);
      final ended = DateTime.parse(last['endedAt']! as String);
      expect(started, DateTime.utc(2026, 10, 20, 9, 0, 1));
      expect(ended.isAfter(started), isTrue);
      // Recording a run never links the project to NotebookLM.
      expect(links.read(proj.path), isNull);
    });

    test('a proposal is recorded too, with its warnings', () async {
      final out = await pipeline(
        reply: (p) => p.contains('"queries"') ? 'boh' : fakeLlm(p),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.proposed);
      final last = links.lastRun(proj.path)!;
      expect(last['kind'], 'proposed');
      expect(last['warnings'], out.warnings);
      expect(out.warnings, isNotEmpty);
    });

    test('a cancel is recorded too, and the link stays', () async {
      links.save(
        proj.path,
        const ResearchLink(notebookId: 'nb-1', notebookTitle: 'N'),
      );
      await pipeline().run(rules(), signal: CancellationSignal()..cancel());
      expect(links.lastRun(proj.path)!['kind'], 'cancelled');
      expect(links.read(proj.path)!.notebookId, 'nb-1');
    });
  });

  group('stopping', () {
    test('cancelled before composing → cancelled, nothing written', () async {
      final signal = CancellationSignal();
      final out = await pipeline(
        reply: (p) {
          final r = fakeLlm(p);
          if (p.contains('IRRILEVANTE')) signal.cancel();
          return r;
        },
      ).run(rules(), signal: signal);
      expect(out.kind, ResearchOutcomeKind.cancelled);
      expect(out.message, 'Ricerca annullata');
      expect(calls.where((c) => c.isCompose), isEmpty);
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
    });

    test('cancelled while the proposal is written → nothing saved', () async {
      final signal = CancellationSignal();
      final out = await pipeline(
        reply: (p) {
          final r = fakeLlm(p);
          if (r.contains('```content')) signal.cancel();
          return r;
        },
      ).run(rules(), signal: signal);
      expect(out.kind, ResearchOutcomeKind.cancelled);
      expect(proposals.list(proj.path), isEmpty);
      expect(sources.file(proj.path).existsSync(), isFalse);
    });

    test('cancelled before it starts → no call at all', () async {
      final signal = CancellationSignal()..cancel();
      final out = await pipeline().run(rules(), signal: signal);
      expect(out.kind, ResearchOutcomeKind.cancelled);
      expect(calls, isEmpty);
      expect(searched, isEmpty);
    });

    test('a call aborted because the user cancelled → cancelled', () async {
      for (final error in <Object>[
        OllamaCancelledException(),
        const AgentRunCancelled(),
      ]) {
        final signal = CancellationSignal();
        final out = await pipeline(
          llm: (c) {
            signal.cancel(); // the stop button, then the transport's own type
            return Future.error(error);
          },
        ).run(rules(), signal: signal);
        expect(out.kind, ResearchOutcomeKind.cancelled, reason: '$error');
        expect(out.message, 'Ricerca annullata');
      }
      // The runner's own type needs no signal to be a cancel.
      final out = await pipeline(
        llm: (c) => Future.error(const AgentRunCancelled()),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.cancelled);
    });

    test(
      'a call stopped by its own time limit is a timeout, not a cancel',
      () async {
        // The adapter cancels its request token after 120 s: the user did not.
        for (final signal in <CancellationSignal?>[
          null,
          CancellationSignal(),
        ]) {
          final out = await pipeline(
            llm: (c) => Future.error(OllamaCancelledException()),
          ).run(rules(), signal: signal);
          expect(out.kind, ResearchOutcomeKind.timedOut);
          expect(out.message, 'Il modello non ha risposto in tempo');
          expect(proposals.list(proj.path), isEmpty);
        }
      },
    );

    test('the model unreachable → modelUnavailable', () async {
      final out = await pipeline(
        llm: (c) => Future.error(OllamaException('connessione rifiutata')),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.modelUnavailable);
      expect(out.message, 'Il modello locale non risponde');
      expect(calls, hasLength(1));
      expect(proposals.list(proj.path), isEmpty);
    });

    test(
      'a call that outlives its own cap → timedOut, says the model',
      () async {
        final out = await pipeline(
          llm: (c) => Future.error(TimeoutException('120 s')),
        ).run(rules());
        expect(out.kind, ResearchOutcomeKind.timedOut);
        expect(out.message, 'Il modello non ha risposto in tempo');
      },
    );

    test('anything else → failed, with what went wrong', () async {
      final out = await pipeline(
        llm: (c) => Future.error(StateError('boom')),
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.failed);
      expect(out.message, contains('boom'));
    });

    test('past the 15-minute ceiling between steps → timedOut', () async {
      var t = DateTime.utc(2026, 10, 13, 9);
      final out = await pipeline(
        now: () => t,
        llm: (c) {
          // The first answer takes a quarter of an hour and a minute.
          t = t.add(const Duration(minutes: 16));
          return Future.value(fakeLlm(c.prompt));
        },
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.timedOut);
      expect(out.message, 'Ricerca interrotta: oltre 15 minuti');
      expect(calls, hasLength(1));
      expect(proposals.list(proj.path), isEmpty);
    });

    test('the ceiling of the whole research is the profile\'s: a shorter '
        'one stops the research sooner and says its own minutes', () async {
      var t = DateTime.utc(2026, 10, 13, 9);
      final out = await pipeline(
        now: () => t,
        ceiling: const Duration(minutes: 5),
        llm: (c) {
          t = t.add(const Duration(minutes: 6));
          return Future.value(fakeLlm(c.prompt));
        },
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.timedOut);
      expect(out.message, 'Ricerca interrotta: oltre 5 minuti');
      expect(calls, hasLength(1));
    });

    test('a longer ceiling lets a slow step through', () async {
      var t = DateTime.utc(2026, 10, 13, 9);
      final out = await pipeline(
        now: () => t,
        ceiling: const Duration(minutes: 30),
        llm: (c) {
          // The questions take 16 minutes: over the default, inside 30.
          if (c.isQuestions) t = t.add(const Duration(minutes: 16));
          return Future.value(fakeLlm(c.prompt));
        },
      ).run(rules());
      expect(out.kind, ResearchOutcomeKind.proposed);
    });

    test('with no ceiling given it is the research profile\'s default: '
        'fifteen minutes', () async {
      final default15 = ModelProfiles
          .defaults
          .profiles[ModelProfileId.research]!
          .researchCeiling;
      expect(default15, const Duration(minutes: 15));
      expect(pipeline().ceiling, default15);
      expect(
        pipeline(ceiling: const Duration(minutes: 45)).ceiling,
        const Duration(minutes: 45),
      );
    });

    test('time spent waiting for NotebookLM does not count', () async {
      var t = DateTime.utc(2026, 10, 13, 9);
      final nb = _FakeNotebook(
        notes: [_nbNote('- x')],
        spends: const Duration(minutes: 20),
        advance: (d) => t = t.add(d),
      );
      final out = await pipeline(
        now: () => t,
        notebook: nb,
      ).run(rules(useNotebook: true));
      expect(out.kind, ResearchOutcomeKind.proposed);
    });

    test('NotebookLM time off, the rest still counts', () async {
      var t = DateTime.utc(2026, 10, 13, 9);
      final nb = _FakeNotebook(
        notes: [_nbNote('- x')],
        spends: const Duration(minutes: 5),
        advance: (d) => t = t.add(d),
      );
      final out = await pipeline(
        now: () => t,
        notebook: nb,
        llm: (c) {
          if (c.isCompose) t = t.add(const Duration(minutes: 16));
          return Future.value(fakeLlm(c.prompt));
        },
      ).run(rules(useNotebook: true));
      // The proposal call itself took 16 minutes of our own time.
      expect(out.kind, ResearchOutcomeKind.timedOut);
      expect(proposals.list(proj.path), isEmpty);
    });
  });
}
