import '../services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import 'notebooklm_client.dart';
import 'project_research_link.dart';
import 'research_pipeline.dart';
import 'research_prompts.dart';

/// The project's NotebookLM notebook (and the shared library notebooks) as a
/// source of notes for the research pipeline: NotebookLM's own grounded
/// answers, one per question and notebook, each citing where it comes from.
///
/// Only for a project the user linked to NotebookLM. The questions and the
/// first search query leave the machine; nothing of the project's code does.
class NotebookLmResearch implements NotebookResearch {
  /// A note is cut to this many characters: the pipeline does not cap them.
  static const maxNoteChars = 1500;

  /// At most this many cited passages go after an answer, each cut to
  /// [maxCitedChars].
  static const maxCitations = 3;
  static const maxCitedChars = 300;

  /// On top of the NotebookLM research's own cap (3 or 8 minutes), the whole
  /// gather gets this long for its questions.
  static const questionsAllowance = Duration(minutes: 4);

  final NotebookLmClient client;

  /// The «biblioteca» notebooks, asked after the project's own.
  final List<String> sharedNotebookIds;
  final ProjectResearchLinkService links;
  final DateTime Function() _now;

  NotebookLmResearch({
    required this.client,
    required this.sharedNotebookIds,
    this.links = const ProjectResearchLinkService(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// With no link, nothing. Otherwise the project notebook first grows from a
  /// NotebookLM research on [firstQuery] (it only says so when that fails),
  /// then every question goes to the project notebook and to each shared one.
  ///
  /// A question that fails is skipped. An expired login or a missing `nlm`
  /// ends the gather with the [NlmException]: the next call would fail the
  /// same way. When every question failed the last failure is thrown too, so
  /// the research can say that NotebookLM gave nothing and why.
  ///
  /// [signal] is checked before every call to `nlm`, and handed to it: a
  /// cancel kills the call in hand and ends the gather with
  /// [AgentRunCancelled]. The whole gather has a deadline too, the research's
  /// own cap plus [questionsAllowance]: past it no new question is asked and
  /// the notes already in hand come back, with a status that says so.
  @override
  Future<List<SourceNote>> gather({
    required String projectPath,
    required List<String> questions,
    required String firstQuery,
    required bool deep,
    void Function(String message)? onStatus,
    CancellationSignal? signal,
  }) async {
    void checkpoint() {
      if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
    }

    checkpoint();
    final link = links.read(projectPath);
    if (link == null) {
      onStatus?.call('Progetto non collegato a NotebookLM');
      return const [];
    }
    final deadline = _now().add(
      (deep
              ? NotebookLmClient.deepResearchTimeout
              : NotebookLmClient.fastResearchTimeout) +
          questionsAllowance,
    );

    if (firstQuery.trim().isNotEmpty) {
      onStatus?.call(
        deep
            ? 'NotebookLM: ricerca profonda, può volerci qualche minuto'
            : 'NotebookLM: ricerca',
      );
      try {
        await client.research(
          link.notebookId,
          firstQuery,
          deep: deep,
          signal: signal,
        );
      } on NlmException catch (e) {
        if (_endsTheGather(e)) rethrow;
        onStatus?.call('NotebookLM: la ricerca non è riuscita (${e.message})');
      }
    }

    final shared = <String>[];
    for (final id in sharedNotebookIds) {
      final clean = id.trim();
      if (!isValidNotebookId(clean) ||
          clean == link.notebookId ||
          shared.contains(clean)) {
        continue;
      }
      shared.add(clean);
    }
    checkpoint();
    final titles = shared.isEmpty
        ? const <String, String>{}
        : await _titles(signal);
    final notebooks = <_Target>[
      _Target(link.notebookId, link.notebookTitle),
      for (final id in shared) _Target(id, titles[id] ?? ''),
    ];

    final asked = [
      for (final q in questions)
        if (q.trim().isNotEmpty) q,
    ];
    final total = asked.length * notebooks.length;
    final notes = <SourceNote>[];
    NlmException? lastFailure;
    var done = 0;
    var late = false;
    for (final nb in notebooks) {
      if (late) break;
      Map<String, NlmSource>? known; // read once per notebook, when needed
      for (final question in asked) {
        checkpoint();
        if (_now().isAfter(deadline)) {
          late = true;
          onStatus?.call(
            'NotebookLM: tempo esaurito, uso le risposte già avute',
          );
          break;
        }
        done++;
        onStatus?.call('NotebookLM $done/$total');
        final NlmAnswer answer;
        try {
          answer = await client.query(nb.id, question, signal: signal);
        } on NlmException catch (e) {
          if (_endsTheGather(e)) rethrow;
          lastFailure = e;
          continue;
        }
        checkpoint();
        known ??= await _sourcesOf(nb.id, signal);
        notes.add(
          _note(nb, answer, known, isProject: nb.id == link.notebookId),
        );
      }
    }
    if (notes.isEmpty && lastFailure != null) throw lastFailure;
    return notes;
  }

  /// What retrying would not change: the login or the binary is the problem.
  static bool _endsTheGather(NlmException e) =>
      e.failure == NlmFailure.authExpired || e.failure == NlmFailure.missing;

  /// Notebook id → title, from the account. Titles are only for the notes:
  /// a list that cannot be read leaves them with a plain name.
  Future<Map<String, String>> _titles(CancellationSignal? signal) async {
    try {
      return {
        for (final nb in await client.listNotebooks(signal: signal))
          nb.id: nb.title,
      };
    } on NlmException catch (e) {
      if (_endsTheGather(e)) rethrow;
      return const {};
    }
  }

  /// The sources of a notebook by id, to name and address what an answer
  /// cites. A list that cannot be read only costs the notes their own address.
  Future<Map<String, NlmSource>> _sourcesOf(
    String notebookId,
    CancellationSignal? signal,
  ) async {
    try {
      return {
        for (final s in await client.sources(notebookId, signal: signal))
          s.id: s,
      };
    } on NlmException catch (e) {
      if (_endsTheGather(e)) rethrow;
      return const {};
    }
  }

  SourceNote _note(
    _Target nb,
    NlmAnswer answer,
    Map<String, NlmSource> known, {
    required bool isProject,
  }) {
    NlmSource? cited;
    for (final r in answer.references) {
      cited = known[r.sourceId];
      if (cited != null) break;
    }
    final own = cited?.url;
    final label = cited == null || cited.title.trim().isEmpty
        ? 'risposta'
        : cited.title.trim();
    final name = nb.title.trim().isNotEmpty
        ? nb.title.trim()
        : (isProject ? 'NotebookLM' : 'Biblioteca condivisa');

    // NotebookLM's own [1] markers would be read as the research's [n].
    final text = _withoutCitationMarkers(answer.answer, {
      for (final r in answer.references)
        if (r.number > 0) r.number,
    }).trim();
    final passages = <String>[];
    for (final r in answer.references) {
      final passage = _cut(r.citedText.trim(), maxCitedChars);
      if (passage.isEmpty || passages.contains(passage)) continue;
      passages.add(passage);
      if (passages.length == maxCitations) break;
    }
    return SourceNote(
      url: own != null && own.isNotEmpty
          ? own
          : NotebookLmClient.notebookUrl(nb.id),
      title: '$name: $label',
      provider: 'notebooklm',
      note: _cut([text, ...passages].join('\n'), maxNoteChars),
    );
  }

  /// `[1]`, `[2, 3]`, `[4-6]`.
  static final _marker = RegExp(r'\[(\d+(?:\s*[,\-–]\s*\d+)*)\]');

  /// A fenced block (also one never closed) or an inline code span.
  static final _code = RegExp(r'```[\s\S]*?(?:```|$)|`[^`\n]*`');

  /// What code puts right before a `[`: `items[0]`, `a[1][2]`, `f(x)[3]`.
  static bool _glues(int unit) =>
      (unit >= 0x30 && unit <= 0x39) || // 0-9
      (unit >= 0x41 && unit <= 0x5A) || // A-Z
      (unit >= 0x61 && unit <= 0x7A) || // a-z
      unit == 0x5F || // _
      unit == 0x5D || // ]
      unit == 0x29; // )

  /// [text] without NotebookLM's citation markers, and nothing else. A
  /// bracket goes only when every number in it is one of this answer's
  /// [citations], it does not follow an identifier, `]` or `)` (that is code:
  /// `items[0]`), and it is not inside a code span or block. The space before
  /// a marker goes with it; nothing else is touched, so code keeps its
  /// indentation.
  static String _withoutCitationMarkers(String text, Set<int> citations) {
    if (citations.isEmpty) return text;
    final code = [for (final m in _code.allMatches(text)) (m.start, m.end)];
    bool inCode(int at) => code.any((r) => at >= r.$1 && at < r.$2);
    final out = StringBuffer();
    var copied = 0; // text[0, copied) is in [out], or was dropped
    var lastEnd = -1; // where the marker dropped last ended
    for (final m in _marker.allMatches(text)) {
      if (inCode(m.start)) continue;
      final numbers = [
        for (final n in RegExp(r'\d+').allMatches(m[1]!)) int.tryParse(n[0]!),
      ];
      if (!numbers.every((n) => n != null && citations.contains(n))) continue;
      // Next to a marker that went, it is part of the same run of markers.
      final glued =
          m.start != lastEnd &&
          m.start > 0 &&
          _glues(text.codeUnitAt(m.start - 1));
      if (glued) continue;
      out.write(
        text.substring(copied, m.start).replaceFirst(RegExp(r'[ \t]+$'), ''),
      );
      copied = lastEnd = m.end;
    }
    out.write(text.substring(copied));
    return out.toString();
  }

  /// [text] cut to [max] characters, never in the middle of a surrogate pair.
  static String _cut(String text, int max) {
    if (text.length <= max) return text;
    var end = max;
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return text.substring(0, end);
  }
}

/// A notebook to ask: its id and the name its notes carry.
class _Target {
  final String id;
  final String title;
  const _Target(this.id, this.title);
}
