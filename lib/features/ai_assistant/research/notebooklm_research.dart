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
/// Only for a project the user linked to NotebookLM. The questions leave the
/// machine, and the addresses of the pages when the person asked to add them;
/// nothing of the project's code does.
class NotebookLmResearch implements NotebookResearch {
  /// A note is cut to this many characters: the pipeline does not cap them.
  static const maxNoteChars = 1500;

  /// How long NotebookLM gets to read the pages just added.
  static const readingAllowance = Duration(minutes: 2);

  /// The whole gather gets this long for its questions.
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

  /// With no link, nothing. Otherwise [pages] join the project notebook (it
  /// only says so when that fails) and, once NotebookLM has read them, every
  /// question goes to the project notebook and to each shared one.
  ///
  /// A question that fails is skipped. An access that does not work ends the
  /// gather with the [NlmException]: the next call would fail the same way.
  /// When every question failed the last failure is thrown too, so the
  /// research can say that NotebookLM gave nothing and why.
  ///
  /// [signal] is checked before every call, and handed to it: a cancel stops
  /// the call in hand and ends the gather with [AgentRunCancelled]. The
  /// questions have a deadline too, [questionsAllowance]: past it no new
  /// question is asked and the notes already in hand come back, with a status
  /// that says so.
  @override
  Future<List<SourceNote>> gather({
    required String projectPath,
    required List<String> questions,
    List<String> pages = const [],
    void Function(String message)? onStatus,
    CancellationSignal? signal,
  }) async {
    void checkpoint() {
      if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
    }

    checkpoint();
    final link = links.read(projectPath);
    if (link == null) {
      onStatus?.call('Progetto non collegato a Gemini Notebook');
      return const [];
    }

    if (pages.isNotEmpty) {
      onStatus?.call('Gemini Notebook: aggiungo le pagine lette');
      try {
        final sent = await client.addUrls(
          link.notebookId,
          pages,
          signal: signal,
        );
        if (sent.added > 0) {
          onStatus?.call('Gemini Notebook: legge le pagine nuove');
          await client.settle(
            link.notebookId,
            most: readingAllowance,
            signal: signal,
          );
        }
      } on NlmException catch (e) {
        if (e.failure.endsEverything) rethrow;
        onStatus?.call('Gemini Notebook: pagine non aggiunte (${e.message})');
      }
    }
    checkpoint();
    final deadline = _now().add(questionsAllowance);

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
      for (final question in asked) {
        checkpoint();
        if (_now().isAfter(deadline)) {
          late = true;
          onStatus?.call(
            'Gemini Notebook: tempo esaurito, uso le risposte già avute',
          );
          break;
        }
        done++;
        onStatus?.call('Gemini Notebook $done/$total');
        try {
          final answer = await client.query(nb.id, question, signal: signal);
          notes.add(_note(nb, answer, isProject: nb.id == link.notebookId));
        } on NlmException catch (e) {
          if (e.failure.endsEverything) rethrow;
          lastFailure = e;
        }
      }
    }
    if (notes.isEmpty && lastFailure != null) throw lastFailure;
    return notes;
  }

  /// Notebook id → title, from the account. Titles are only for the notes:
  /// a list that cannot be read leaves them with a plain name.
  Future<Map<String, String>> _titles(CancellationSignal? signal) async {
    try {
      return {
        for (final nb in await client.listNotebooks(signal: signal))
          nb.id: nb.title,
      };
    } on NlmException catch (e) {
      if (e.failure.endsEverything) rethrow;
      return const {};
    }
  }

  SourceNote _note(_Target nb, NlmAnswer answer, {required bool isProject}) {
    final cited = answer.references.firstOrNull;
    final label = cited == null || cited.title.isEmpty
        ? 'risposta'
        : cited.title;
    final name = nb.title.trim().isNotEmpty
        ? nb.title.trim()
        : (isProject ? 'Gemini Notebook' : 'Biblioteca condivisa');

    // A [1] of NotebookLM's would be read as the research's [n].
    final text = _withoutCitationMarkers(answer.answer, {
      for (var i = 1; i <= answer.references.length; i++) i,
    }).trim();
    return SourceNote(
      url: cited?.url ?? NotebookLmClient.notebookUrl(nb.id),
      title: '$name: $label',
      provider: 'notebooklm',
      note: _cut(text, maxNoteChars),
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
