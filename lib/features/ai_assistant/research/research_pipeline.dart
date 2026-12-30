import 'dart:async';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../../core/model_params/model_params.dart';
import '../../../core/model_params/model_profile.dart'
    show ModelProfileId, ModelProfiles, ModelUse;
import '../../../core/services/ollama_service.dart';
import '../services/agentic_runner.dart';
import '../services/outgoing_scrub.dart';
import '../services/project_context.dart';
import '../services/project_description_service.dart';
import '../services/project_skills_service.dart';
import '../services/web_search_service.dart';
import 'context_field.dart';
import 'context_field_store.dart';
import 'context_proposal.dart';
import 'notebooklm_client.dart' show isPublicWebUrl;
import 'project_research_link.dart';
import 'project_sources_service.dart';
import 'readable_page.dart';
import 'research_prompts.dart';

/// One call to the local model. The caller owns the transport: the GPU gate,
/// the per-call silence limit and aborting the request when [signal] is
/// cancelled. What the call asks of the model — reasoning, length,
/// temperature, protections — is [params]: the research profile's, resolved
/// for this call (Impostazioni → Motore → Parametri del modello).
typedef ResearchLlm =
    Future<String> Function(
      String prompt, {
      required ModelParams params,
      CancellationSignal? signal,
    });

/// What a [ResearchLlm] throws when the answer is empty because the model
/// reached the token budget: a thinking model that cannot be told not to
/// reason (a custom backend) and spent it all on the reasoning. The pipeline
/// asks once more with twice the budget — or, when the call has no limit,
/// says so and goes on: there is no cap to raise.
class ResearchOutOfTokens implements Exception {
  const ResearchOutOfTokens();
}

/// A web search; the pipeline treats a failure as «no results».
typedef ResearchSearch = Future<List<SearchResult>> Function(String query);

/// Fetches and reduces one page; a failure skips that page.
typedef ResearchFetch = Future<ReadablePage> Function(String url);

/// The project's NotebookLM notebook (and shared knowledge bases) as a source
/// of notes. Optional: the pipeline works on the web alone.
abstract class NotebookResearch {
  /// One note per answer, already condensed — the pipeline asks the model
  /// nothing about them. [pages] are addresses to add to the project's
  /// notebook before asking. [onStatus] reports what it is doing («NotebookLM
  /// 1/2»). Throws when NotebookLM cannot be used: the research goes on
  /// without it and says so in [ResearchOutcome.warnings]. [signal] is the
  /// research's: a cancel must stop the work in hand and end with
  /// [AgentRunCancelled], which the pipeline turns into «cancelled».
  Future<List<SourceNote>> gather({
    required String projectPath,
    required List<String> questions,
    List<String> pages = const [],
    void Function(String message)? onStatus,
    CancellationSignal? signal,
  });
}

/// What to research: one field of one project.
class ResearchRequest {
  final String projectPath;
  final ContextField field;

  /// The skill's name, for [ContextField.skill] (existing or new).
  final String? skill;

  /// What the user asked to look into, if anything.
  final String? focus;

  /// Ask the project's NotebookLM too (only when one is wired in).
  final bool useNotebook;

  /// Also add the pages this research found useful to that notebook.
  final bool feedNotebook;

  const ResearchRequest({
    required this.projectPath,
    required this.field,
    this.skill,
    this.focus,
    this.useNotebook = false,
    this.feedNotebook = false,
  });
}

/// The steps of a research, in the order they are reported: [reading] is the
/// fetching of pages, [notes] the model's note on each, [checking] the claim
/// audit of a description proposal.
enum ResearchStage {
  questions,
  searching,
  reading,
  notes,
  notebook,
  composing,
  checking,
  done,
}

/// Where the research is: [done] of [total] within [stage] (0 when the stage
/// has no count), and [message] to show as it is.
class ResearchProgress {
  final ResearchStage stage;
  final int done;
  final int total;
  final String message;

  const ResearchProgress({
    required this.stage,
    this.done = 0,
    this.total = 0,
    this.message = '',
  });
}

enum ResearchOutcomeKind {
  proposed,
  noSources,
  nothingToChange,
  cancelled,
  modelUnavailable,
  timedOut,
  failed,
}

/// What a research did, counted as it went: the web searches it ran, the
/// results they gave, the pages it could read, the notes it kept (web and
/// NotebookLM), the calls to the model (a call asked again counts twice) and
/// how many of them came back empty.
class ResearchStats {
  final int queries;
  final int hits;
  final int pagesRead;
  final int notesKept;
  final int modelCalls;
  final int emptyAnswers;

  const ResearchStats({
    this.queries = 0,
    this.hits = 0,
    this.pagesRead = 0,
    this.notesKept = 0,
    this.modelCalls = 0,
    this.emptyAnswers = 0,
  });

  Map<String, int> toJson() => {
    'queries': queries,
    'hits': hits,
    'pagesRead': pagesRead,
    'notesKept': notesKept,
    'modelCalls': modelCalls,
    'emptyAnswers': emptyAnswers,
  };

  /// «3 ricerche, 12 risultati, 8 pagine lette, 0 note», and the empty
  /// answers when there were any.
  String get summary {
    String n(int count, String one, String many) =>
        '$count ${count == 1 ? one : many}';
    return [
      n(queries, 'ricerca', 'ricerche'),
      n(hits, 'risultato', 'risultati'),
      n(pagesRead, 'pagina letta', 'pagine lette'),
      n(notesKept, 'nota', 'note'),
      if (emptyAnswers > 0)
        n(
          emptyAnswers,
          'risposta vuota del modello',
          'risposte vuote del modello',
        ),
    ].join(', ');
  }
}

/// How a research ended. Only [ResearchOutcomeKind.proposed] carries a
/// [proposal] (already saved); [warnings] are things that went wrong without
/// stopping it, such as NotebookLM being out of reach; [stats] is what it did
/// up to the end, whatever the end.
class ResearchOutcome {
  final ResearchOutcomeKind kind;
  final ContextProposal? proposal;
  final String message;
  final List<String> warnings;
  final ResearchStats stats;

  /// What the claim audit saw and took out, for a description research that
  /// reached it; null for the other fields and for an earlier end.
  final ResearchAudit? audit;

  const ResearchOutcome({
    required this.kind,
    required this.message,
    this.proposal,
    this.warnings = const [],
    this.stats = const ResearchStats(),
    this.audit,
  });
}

/// The claim audit of a description proposal, for whoever reports it: the
/// proposal as composed ([before]) and the sentences the audit took out of
/// it, in order ([removed]).
class ResearchAudit {
  final String before;
  final List<String> removed;
  const ResearchAudit({required this.before, required this.removed});
}

/// The app-driven research behind «Approfondisci». The local model gets short
/// single-purpose calls — what to look up, one note per page, the complete new
/// field from the notes — while the app does the searching, the reading, the
/// bookkeeping and the cancelling. Nothing is written to the field itself: the
/// result is a proposal and its sources, which the user accepts or discards.
class ResearchPipeline {
  static const maxQueries = researchMaxQueries;
  static const maxSources = 6;
  static const maxPageChars = researchPageChars;
  static const fetchParallel = 3;

  /// One page, connect to last byte. The fetcher has its own deadline; this
  /// is the pipeline's, for a fetcher that does not.
  static const pageFetchTimeout = Duration(seconds: 30);

  /// The whole research, not counting the time spent waiting for NotebookLM
  /// (it has its own cap): the Ricerca profile's `researchCeiling`, 15
  /// minutes by default, read when the research starts.
  final Duration ceiling;

  final ResearchLlm llm;

  /// The parameters of a call of the given use, resolved at the moment of
  /// the call: a slider moved while a research runs counts from the next one.
  final ModelParams Function(ModelUse use) paramsFor;
  final ResearchSearch search;
  final ResearchFetch fetch;
  final NotebookResearch? notebook;
  final ProjectProposalsService proposals;
  final ProjectSourcesService sources;
  final ContextFieldStore store;

  /// Where every run's end is recorded (`lastRun` in `research.json`).
  final ProjectResearchLinkService links;
  final Duration fetchTimeout;
  final DateTime Function() _now;

  /// [ceiling] null is the Ricerca profile's default.
  ResearchPipeline({
    required this.llm,
    required this.search,
    required this.fetch,
    required this.paramsFor,
    Duration? ceiling,
    this.notebook,
    this.proposals = const ProjectProposalsService(),
    this.sources = const ProjectSourcesService(),
    this.store = const ContextFieldStore(),
    this.links = const ProjectResearchLinkService(),
    this.fetchTimeout = pageFetchTimeout,
    DateTime Function()? now,
  }) : ceiling =
           ceiling ??
           ModelProfiles.defaults
               .profileFor(ModelProfileId.research)
               .researchCeiling!,
       _now = now ?? DateTime.now;

  /// Runs the research; never throws — every way it can end is an outcome.
  Future<ResearchOutcome> run(
    ResearchRequest r, {
    void Function(ResearchProgress p)? onProgress,
    CancellationSignal? signal,
  }) async {
    final run = _Run(_now, signal, onProgress, ceiling)
      ..projectPath = r.projectPath;
    ResearchOutcome outcome;
    try {
      outcome = await _research(r, run);
    } on AgentRunCancelled {
      outcome = run.end(ResearchOutcomeKind.cancelled, 'Ricerca annullata');
    } on OllamaCancelledException {
      // The request was aborted: by the user, or by the adapter's own time
      // limit for one call. Only the signal tells which.
      outcome = (signal?.isCancelled ?? false)
          ? run.end(ResearchOutcomeKind.cancelled, 'Ricerca annullata')
          : run.end(ResearchOutcomeKind.timedOut, _modelTimedOutMessage);
    } on OllamaException {
      outcome = run.end(
        ResearchOutcomeKind.modelUnavailable,
        'Il modello locale non risponde',
      );
    } on _CeilingExceeded {
      outcome = run.end(ResearchOutcomeKind.timedOut, _ceilingMessage(ceiling));
    } on TimeoutException {
      // Only a model call throws this: the research itself ends with
      // [_CeilingExceeded].
      outcome = run.end(ResearchOutcomeKind.timedOut, _modelTimedOutMessage);
    } catch (e) {
      outcome = run.end(ResearchOutcomeKind.failed, 'Ricerca non riuscita: $e');
    }
    _record(r, run, outcome);
    run.report(ResearchStage.done, message: outcome.message);
    return outcome;
  }

  /// Writes how the research ended to the project's `research.json`, for
  /// every end: a research that found nothing still leaves a trace. A record
  /// that cannot be written costs the record, never the outcome.
  void _record(ResearchRequest r, _Run run, ResearchOutcome outcome) {
    try {
      links.recordRun(r.projectPath, {
        'kind': outcome.kind.name,
        'message': outcome.message,
        'field': r.field.wire,
        'skill': ?r.skill,
        'stats': outcome.stats.toJson(),
        'warnings': outcome.warnings,
        'startedAt': run.start.toIso8601String(),
        'endedAt': _now().toIso8601String(),
      });
    } catch (_) {}
  }

  Future<ResearchOutcome> _research(ResearchRequest r, _Run run) async {
    final path = r.projectPath;
    final focus = r.focus?.trim();
    if (r.field == ContextField.skill &&
        ProjectSkillsService.slugify(r.skill ?? '').isEmpty) {
      return run.end(ResearchOutcomeKind.failed, 'Manca il nome della skill');
    }

    // 1. Questions: what to look up.
    run.check();
    final current = store.read(path, r.field, skill: r.skill);
    final description = const ProjectDescriptionService().read(path);
    final stack = projectStackBlock(path);
    run.report(ResearchStage.questions, message: 'Domande');
    final reply = await _ask(
      run,
      questionsPrompt(
        today: run.start,
        field: r.field,
        skill: r.skill,
        current: current,
        description: description,
        stack: stack,
        focus: focus,
      ),
      ModelUse.researchQuestions,
    );
    var asked = parseQuestions(reply);
    if (asked == null) {
      // The query goes to a third-party search, made of the person's text
      // (focus, description, the field): filtered as the Chat filters it
      // (review of 402cdb42, regress-1-2-research-and-records). A real key
      // and the known forms are hidden; a dummy value such as lm-studio is
      // the person's word and stays.
      final raw = fallbackQuery(
        focus: focus,
        description: description,
        current: current,
      );
      final fallback = raw == null
          ? null
          : scrubSecretValues(raw, projectPath: path);
      run.warn(
        fallback == null
            ? _noQuestionsNoSeed
            : 'Il modello non ha dato domande: cerco «$fallback»',
      );
      asked = ResearchQuestions(const [], [?fallback]);
    }
    // With no questions the sources answer the queries.
    final questions = asked.questions.isNotEmpty
        ? asked.questions
        : asked.queries;

    // 2. Collection: search, pick, read.
    final hits = await _searchAll(run, asked.queries);
    final pages = await _readAll(run, hits);
    run.pagesRead = pages.length;

    // 3. Notes: one model call per page; a page that answers nothing drops.
    // Each is taken for the project, which the prompt names.
    final project = researchProjectLine(p.basename(path), description);
    final notes = <SourceNote>[];
    if (pages.isNotEmpty) {
      run.report(
        ResearchStage.notes,
        total: pages.length,
        message: 'Annoto 0/${pages.length}',
      );
    }
    for (var i = 0; i < pages.length; i++) {
      run.check();
      final (hit, page) = pages[i];
      final title = page.title.trim().isEmpty ? hit.title : page.title.trim();
      final noteReply = await _ask(
        run,
        notePrompt(
          today: run.start,
          project: project,
          questions: questions,
          page: ReadablePage(url: hit.url, title: title, text: page.text),
        ),
        ModelUse.researchNote,
      );
      final note = parseNote(noteReply);
      if (note != null) {
        run.notesKept++;
        notes.add(
          SourceNote(
            url: hit.url,
            title: title,
            provider: hit.provider,
            note: note,
          ),
        );
      }
      run.report(
        ResearchStage.notes,
        done: i + 1,
        total: pages.length,
        message: 'Annoto ${i + 1}/${pages.length}',
      );
    }

    // NotebookLM answers are notes already; its wait is not ours.
    final nb = notebook;
    if (r.useNotebook && nb != null) {
      run.check();
      run.report(ResearchStage.notebook, message: 'Gemini Notebook');
      final began = _now();
      try {
        final answered = await nb.gather(
          projectPath: path,
          questions: questions,
          pages: r.feedNotebook ? [for (final n in notes) n.url] : const [],
          onStatus: (m) => run.report(ResearchStage.notebook, message: m),
          signal: run.signal,
        );
        notes.addAll(answered);
        run.notesKept += answered.length;
      } on AgentRunCancelled {
        rethrow;
      } catch (e) {
        run.warnings.add('Gemini Notebook non disponibile: $e');
      } finally {
        run.notebookTime += _now().difference(began);
      }
      run.check();
    }

    // [n] in the rationale must point at the nth source: one note per address.
    final cited = _onePerAddress(notes);
    if (cited.isEmpty) {
      return run.end(
        ResearchOutcomeKind.noSources,
        'Nessuna fonte utile: ${run.stats.summary}',
      );
    }

    // 4. The proposal: the complete new content, from the notes only.
    run.check();
    run.report(ResearchStage.composing, message: 'Scrivo la proposta');
    final composedReply = await _ask(
      run,
      composePrompt(
        today: run.start,
        field: r.field,
        skill: r.skill,
        current: current,
        description: description,
        stack: stack,
        focus: focus,
        notes: cited,
      ),
      ModelUse.researchCompose,
    );
    final composed = parseComposed(composedReply);
    var content = composed == null
        ? null
        : normalizeForField(r.field, composed.content, current);
    if (composed == null || content == null) {
      return run.end(
        ResearchOutcomeKind.failed,
        'Il modello non ha restituito un contenuto valido',
      );
    }
    if (r.field == ContextField.description) {
      content = await _audit(
        run,
        proposal: content,
        description: description,
        stack: stack,
        current: current,
        notes: cited,
      );
    }
    if (content.trim() == current.trim()) {
      return run.end(
        ResearchOutcomeKind.nothingToChange,
        'Le fonti confermano il contenuto attuale: niente da cambiare',
      );
    }

    // 5. Save: the sources first (the proposal cites them), then the proposal.
    run.check();
    final at = _now();
    final id = newProposalId(at);
    final stored = sources.addAll(
      path,
      [
        for (final n in cited)
          SourceDraft(
            url: n.url,
            title: n.title,
            provider: n.provider,
            excerpt: n.note,
          ),
      ],
      usedBy: id,
      now: at,
    );
    final proposal = ContextProposal(
      id: id,
      field: r.field,
      skill: r.field == ContextField.skill ? r.skill : null,
      origin: ProposalOrigin.research,
      focus: focus == null || focus.isEmpty ? null : focus,
      createdAt: at,
      baseContent: current,
      content: content,
      rationale: composed.rationale,
      sourceIds: [for (final s in stored) s.id],
    );
    if (!proposals.save(path, proposal)) {
      sources.releaseProposal(path, id);
      return run.end(
        ResearchOutcomeKind.failed,
        'Non sono riuscito a salvare la proposta',
      );
    }
    final n = stored.length;
    return run.end(
      ResearchOutcomeKind.proposed,
      'Proposta pronta: $n ${n == 1 ? 'fonte' : 'fonti'}',
      proposal: proposal,
    );
  }

  /// The claim audit of a description proposal. The 27B does not keep to the
  /// compose rules by instruction alone (live, rete7 became «a browser game
  /// on WebGPU» from pages about web engines), so one more call checks the
  /// proposal against the project's own facts — description, stack block,
  /// current content, never the notes — and its text replaces the proposal.
  /// An audit that leaves under [minAuditedChars], or only the current text
  /// (compared on whitespace-normalised text, case-sensitive), keeps the
  /// description as it is and asks the sources for their context under it
  /// ([_context]).
  Future<String> _audit(
    _Run run, {
    required String proposal,
    required String description,
    required String stack,
    required String current,
    required List<SourceNote> notes,
  }) async {
    run.check();
    run.report(ResearchStage.checking, message: 'Controllo le affermazioni');
    final reply = await _ask(
      run,
      auditPrompt(
        today: run.start,
        description: description,
        stack: stack,
        current: current,
        proposal: proposal,
      ),
      ModelUse.researchAudit,
    );
    final audited = parseAudited(reply);
    // Compared on whitespace-normalised text: the model may rewrap a line.
    final kept = _ws(audited);
    final removed = [
      for (final s in _sentences(proposal))
        if (!kept.contains(_ws(s))) s,
    ];
    run.audit = ResearchAudit(before: proposal, removed: removed);
    final n = removed.length;
    final count =
        '$n ${n == 1 ? 'frase non sostenuta' : 'frasi non sostenute'}';
    // The description without a context block a previous round left under
    // it: an audit that returns either is an audit that kept the text.
    final base = withoutContextBlock(current);
    final tooLittle =
        audited.length < minAuditedChars ||
        kept == _ws(current) ||
        kept == _ws(base);
    if (!tooLittle) {
      if (n > 0) {
        run.warn('Il controllo ha tolto $count dai fatti del progetto');
      }
      final normalized = normalizeForField(
        ContextField.description,
        audited,
        current,
      );
      if (normalized != null) return normalized;
    }
    final context = await _context(
      run,
      description: description,
      stack: stack,
      base: base,
      current: current,
      notes: notes,
    );
    final head = n > 0
        ? 'Il controllo ha tolto $count dai fatti del progetto'
        : "Il controllo ha tenuto la descrizione com'è";
    run.warn(switch (context.added) {
      _ContextAdded.yes => '$head; il contesto delle fonti è sotto',
      _ContextAdded.noRoom =>
        "$head; per il contesto delle fonti non c'era spazio",
      _ContextAdded.noNotes => head,
    });
    return context.text;
  }

  /// The sources' context under a description the audit kept as it is: one
  /// more call ([contextPrompt]) for at most three bullets of general context
  /// that cite a note; with none usable, the notes' first lines
  /// ([fallbackContextBullets]). Only whole bullets that fit under the
  /// description's cap are kept, never a cut one; with no room for one, or
  /// no note at all, the description alone ([base], without the context
  /// block a previous round left: the block is replaced, never stacked).
  Future<({String text, _ContextAdded added})> _context(
    _Run run, {
    required String description,
    required String stack,
    required String base,
    required String current,
    required List<SourceNote> notes,
  }) async {
    final facts = (base.trim().isEmpty ? description : base).trim();
    if (notes.isEmpty) return (text: facts, added: _ContextAdded.noNotes);
    final room =
        ProjectDescriptionService.maxChars - facts.length - _contextHead.length;
    if (room < _minContextBullet) {
      return (text: facts, added: _ContextAdded.noRoom);
    }
    run.check();
    run.report(
      ResearchStage.checking,
      message: 'Chiedo il contesto alle fonti',
    );
    final reply = await _ask(
      run,
      contextPrompt(
        today: run.start,
        description: description,
        stack: stack,
        current: current,
        notes: notes,
      ),
      ModelUse.researchContext,
    );
    var bullets = parseContextBullets(reply, sourceCount: notes.length);
    if (bullets.isEmpty) bullets = fallbackContextBullets(notes);
    final kept = <String>[];
    var used = 0;
    for (final b in bullets) {
      final cost = b.length + (kept.isEmpty ? 0 : 1);
      if (used + cost > room) break;
      kept.add(b);
      used += cost;
    }
    if (kept.isEmpty) return (text: facts, added: _ContextAdded.noRoom);
    final text = '$facts$_contextHead${kept.join('\n')}';
    return (
      text: normalizeForField(ContextField.description, text, current) ?? text,
      added: _ContextAdded.yes,
    );
  }

  /// The heading of the sources' context under a description.
  static const _contextHead = '\n\nContesto (dalle fonti):\n';

  /// The shortest bullet worth a model call («- x [1]»).
  static const _minContextBullet = 7;

  /// Shortest audited text kept as the proposal.
  static const minAuditedChars = 40;

  /// One model call for [use], with the cancel/ceiling checkpoint before it.
  /// Its parameters are the profile's as they are now. An answer the budget
  /// cut to nothing ([ResearchOutOfTokens]) is asked once more with twice
  /// the length; a second one is empty, and both are said in the warnings.
  /// A call with no limit has nothing to double: it says so and goes on.
  Future<String> _ask(_Run run, String prompt, ModelUse use) async {
    var params = paramsFor(use);
    var doubled = false;
    while (true) {
      run.check();
      run.modelCalls++;
      try {
        // The person's focus, rules and description and the page notes are
        // in the prompt: the real secrets are hidden, as for the Chat's
        // prompt (review of 402cdb42, regress-1-2-research-and-records); a
        // dummy .env value or a getenv line reach the model whole.
        final answer = await llm(
          scrubSecretValues(prompt, projectPath: run.projectPath),
          params: params,
          signal: run.signal,
        );
        if (answer.trim().isEmpty) run.emptyAnswers++;
        return answer;
      } on ResearchOutOfTokens {
        run.emptyAnswers++;
        if (params.maxTokens == null) {
          run.warn(_outOfTokensNoLimit);
          return '';
        }
        if (doubled) {
          run.warn(_outOfTokensAgain);
          return '';
        }
        run.warn(_outOfTokensRetried);
        doubled = true;
        params = params.doubled();
      }
    }
  }

  /// Searches every query and picks up to [maxSources] addresses, taking a
  /// turn from each query's list so no query crowds the others out.
  Future<List<_Hit>> _searchAll(_Run run, List<String> queries) async {
    final asked = queries.take(maxQueries).toList();
    final lists = <List<SearchResult>>[];
    run.report(
      ResearchStage.searching,
      total: asked.length,
      message: 'Cerco 0/${asked.length}',
    );
    for (var i = 0; i < asked.length; i++) {
      run.check();
      run.queries++;
      try {
        lists.add(await search(asked[i]));
      } catch (_) {
        lists.add(const []); // a search that fails costs only its results
      }
      run.hits += lists.last.length;
      run.report(
        ResearchStage.searching,
        done: i + 1,
        total: asked.length,
        message: 'Cerco ${i + 1}/${asked.length}',
      );
    }

    final picked = <_Hit>[];
    final seen = <String>{};
    final longest = lists.fold<int>(0, (m, l) => math.max(m, l.length));
    for (var turn = 0; turn < longest && picked.length < maxSources; turn++) {
      for (final list in lists) {
        if (turn >= list.length || picked.length == maxSources) continue;
        final result = list[turn];
        final url = result.url.trim();
        // Search results come from the web, and the web can point anywhere:
        // the research reads the public web, never this machine's services
        // or the local network (SearXNG may have been told to search them).
        if (!isPublicWebUrl(url) || !seen.add(url)) continue;
        picked.add(
          _Hit(
            url,
            result.title,
            result.provider.isEmpty ? 'web' : result.provider,
          ),
        );
      }
    }
    return picked;
  }

  /// Fetches [hits], [fetchParallel] at a time. A page that cannot be read,
  /// has no text to read, or ended up (after redirects) on a non-public
  /// address, is left out.
  Future<List<(_Hit, ReadablePage)>> _readAll(_Run run, List<_Hit> hits) async {
    final pages = <(_Hit, ReadablePage)>[];
    run.report(
      ResearchStage.reading,
      total: hits.length,
      message: 'Leggo 0/${hits.length}',
    );
    for (var i = 0; i < hits.length; i += fetchParallel) {
      run.check();
      final batch = hits.sublist(i, math.min(i + fetchParallel, hits.length));
      final got = await Future.wait([
        for (final h in batch) _fetch(run, h.url),
      ]);
      for (var j = 0; j < batch.length; j++) {
        final page = got[j];
        // [ReadablePage.url] is where the redirects ended: a public address
        // that sent us to a local one is not a page to take notes from.
        if (page != null &&
            page.text.trim().isNotEmpty &&
            isPublicWebUrl(page.url)) {
          pages.add((batch[j], page));
        }
      }
      final read = i + batch.length;
      run.report(
        ResearchStage.reading,
        done: read,
        total: hits.length,
        message: 'Leggo $read/${hits.length}',
      );
    }
    return pages;
  }

  /// One page. The wait is bounded by [fetchTimeout] and raced against the
  /// research's cancel signal, so neither a page that goes quiet mid-read nor
  /// a Stop pressed during it can hold the research; a page that fails or
  /// times out is null. The fetch that lost the race is left to end on its
  /// own deadline, its answer unread.
  Future<ReadablePage?> _fetch(_Run run, String url) async {
    final stop = Completer<ReadablePage>();
    // Nothing listens to it unless the race is on: a cancel after the fetch
    // is done must not surface as an unhandled error.
    stop.future.ignore();
    run.signal?.onCancel(() {
      if (!stop.isCompleted) stop.completeError(const AgentRunCancelled());
    });
    try {
      return await Future.any([fetch(url).timeout(fetchTimeout), stop.future]);
    } on AgentRunCancelled {
      rethrow;
    } catch (_) {
      return null;
    }
  }
}

/// Notes of one address become one note, in the order the addresses first
/// came; a note with no address cannot be a source and is left out.
List<SourceNote> _onePerAddress(List<SourceNote> notes) {
  final byUrl = <String, SourceNote>{};
  for (final n in notes) {
    final url = n.url.trim();
    if (url.isEmpty) continue;
    final seen = byUrl[url];
    byUrl[url] = seen == null
        ? SourceNote(
            url: url,
            title: n.title,
            provider: n.provider,
            note: n.note,
          )
        : SourceNote(
            url: url,
            title: seen.title,
            provider: seen.provider,
            note: _capNote('${seen.note}\n${n.note}'),
          );
  }
  return byUrl.values.toList();
}

/// Longest note a merge of several notes for one address may be: each
/// NotebookLM answer is already up to 1500 characters.
const _maxMergedNote = 2000;

String _capNote(String note) {
  if (note.length <= _maxMergedNote) return note;
  var end = _maxMergedNote;
  // Do not cut a surrogate pair in half.
  final last = note.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return note.substring(0, end);
}

String _ceilingMessage(Duration ceiling) =>
    'Ricerca interrotta: oltre ${ceiling.inMinutes} minuti';
const _modelTimedOutMessage = 'Il modello non ha risposto in tempo';

/// Whether the sources' context went under the description, and if not why.
enum _ContextAdded { yes, noRoom, noNotes }

/// [text] without the context block a research left at its end («Contesto
/// (dalle fonti):» or the older «Contesto:», with its bullets), so a new
/// block replaces it instead of stacking under it.
String withoutContextBlock(String text) =>
    text.replaceFirst(_trailingContextBlock, '').trimRight();

final _trailingContextBlock = RegExp(
  r'\n\s*\nContesto(?: \(dalle fonti\))?:\n(?:- [^\n]*\n?)*\s*$',
);

/// [text] on whitespace-normalised form: runs of whitespace become one
/// space, the ends trimmed. What the audit compares on.
String _ws(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The sentences of [text]: split after a full stop, question or exclamation
/// mark, and at line breaks.
List<String> _sentences(String text) => [
  for (final s in text.split(RegExp(r'(?<=[.!?…])\s+|\n+')))
    if (s.trim().isNotEmpty) s.trim(),
];

const _noQuestionsNoSeed =
    'Il modello non ha dato domande e non ho un testo da cui partire: '
    'scrivi su cosa concentrarmi';
const _outOfTokensRetried =
    'Il modello ha esaurito i token ragionando: ripetuto con più spazio';
const _outOfTokensAgain =
    'Il modello ha esaurito i token ragionando anche con il doppio dello '
    'spazio: risposta vuota';
const _outOfTokensNoLimit =
    'Il modello ha riempito il contesto ragionando e la risposta è vuota: '
    'senza un limite non c\'è niente da raddoppiare, quindi non l\'ho '
    'ripetuto';

/// The research used up [ResearchPipeline.ceiling].
class _CeilingExceeded implements Exception {
  const _CeilingExceeded();
}

/// A search result worth reading.
class _Hit {
  final String url;
  final String title;
  final String provider;
  const _Hit(this.url, this.title, this.provider);
}

/// What one [ResearchPipeline.run] keeps between its steps.
class _Run {
  final DateTime Function() now;
  final CancellationSignal? signal;
  final void Function(ResearchProgress p)? _onProgress;
  final DateTime start;

  /// The research's own time, from [ResearchPipeline.ceiling].
  final Duration ceiling;
  final List<String> warnings = [];

  /// The project this research is about, for the scrub of what it sends.
  String? projectPath;

  /// What the claim audit saw, once it ran.
  ResearchAudit? audit;

  /// Time spent inside NotebookLM, which the ceiling does not count.
  Duration notebookTime = Duration.zero;

  // What [stats] counts, as the steps go.
  int queries = 0;
  int hits = 0;
  int pagesRead = 0;
  int notesKept = 0;
  int modelCalls = 0;
  int emptyAnswers = 0;

  ResearchStats get stats => ResearchStats(
    queries: queries,
    hits: hits,
    pagesRead: pagesRead,
    notesKept: notesKept,
    modelCalls: modelCalls,
    emptyAnswers: emptyAnswers,
  );

  _Run(this.now, this.signal, this._onProgress, this.ceiling) : start = now();

  /// Adds [warning] unless it was said already: six notes that ran out of
  /// tokens are one thing to tell, not six.
  void warn(String warning) {
    if (!warnings.contains(warning)) warnings.add(warning);
  }

  /// The checkpoint between steps: stops when the user cancelled, or when the
  /// research has used up its time.
  void check() {
    if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
    final spent = now().difference(start) - notebookTime;
    if (spent > ceiling) {
      throw const _CeilingExceeded();
    }
  }

  void report(
    ResearchStage stage, {
    int done = 0,
    int total = 0,
    String message = '',
  }) {
    // Progress is advisory: a listener that throws must not end a research
    // that may have been running for minutes.
    try {
      _onProgress?.call(
        ResearchProgress(
          stage: stage,
          done: done,
          total: total,
          message: message,
        ),
      );
    } catch (_) {}
  }

  ResearchOutcome end(
    ResearchOutcomeKind kind,
    String message, {
    ContextProposal? proposal,
  }) => ResearchOutcome(
    kind: kind,
    message: message,
    proposal: proposal,
    warnings: List.unmodifiable(warnings),
    stats: stats,
    audit: audit,
  );
}
