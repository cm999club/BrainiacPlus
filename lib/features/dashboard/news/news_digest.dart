/// The model's reading of a news feed, by index only: it sees the newest
/// headlines numbered, with no link, and answers three lines plus some
/// titles rewritten under their number. Links, sources and dates always come
/// from the search; a line with a link, an index it was not given or a second
/// title for the same index is dropped.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_params/model_params.dart';
import '../../../core/model_params/model_profile.dart' show ModelUse;
import '../../../core/services/inference_scope.dart';
import '../../../core/services/ollama_service.dart';
import '../../ai_assistant/models/ai_message.dart' show splitReasoning;
import '../../ai_assistant/services/inference_gate.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import 'news_cache.dart';
import 'news_search.dart';

const _maxLines = 3, _maxTitles = 5, _maxLine = 240, _maxTitle = 160;

/// What the template of the answer holds in place of a line and of a title.
/// A model that echoes the template has said nothing, so the parser drops
/// these (see [_isPlaceholder]).
const _summaryPlaceholders = {'prima riga', 'seconda riga', 'terza riga'};
const _titlePlaceholders = {'titolo riscritto'};

/// The answer the prompt asks for, verbatim.
final _replyFormat = [
  'SINTESI',
  for (final line in _summaryPlaceholders) '- $line',
  'TITOLI',
  for (final index in [3, 7]) '[$index] ${_titlePlaceholders.first}',
].join('\n');

/// A link with a scheme or a bare `www.` one, with the word it is stuck to.
final _link = RegExp(r'\S*(?:https?://|\bwww\.)\S*', caseSensitive: false);
final _space = RegExp(r'\s+');
final _bullet = RegExp(r'^[-•*]\s*');
final _titleLine = RegExp(r'^(?:[-•*]\s*)?\[(\d+)\]\s*(.+)$');
final _headerNoise = RegExp(r'[*#:_\s]');

/// [text] on one line with every link taken out.
String _clean(String text) =>
    text.replaceAll(_link, ' ').replaceAll(_space, ' ').trim();

/// Whether [text] holds a link: one with a scheme or a bare `www.` one.
bool _hasLink(String text) {
  final lower = text.toLowerCase();
  return lower.contains('http') || lower.contains('www.');
}

/// Whether [text] is one of the template's [placeholders], whatever its case
/// and its spaces. Nothing else counts: «Prima riga.» with a full stop is
/// text the model wrote.
bool _isPlaceholder(String text, Set<String> placeholders) =>
    placeholders.contains(text.replaceAll(_space, ' ').trim().toLowerCase());

/// [text] on one line, cut to [max] characters with an ellipsis.
String _short(String text, int max) {
  final line = text.replaceAll(_space, ' ').trim();
  final runes = line.runes;
  if (runes.length <= max) return line;
  return '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
}

/// The day of [at] in UTC, `yyyy-mm-dd`.
String _day(DateTime at) {
  final d = at.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

/// What the model is asked: the first [kNewsDigestItems] of [items] as
/// «[i] title — source, yyyy-mm-dd», and the two blocks of the answer, in
/// Italian (English when [language] is `en`). It never carries a URL: a
/// link inside a title, a source or a topic is taken out.
String newsDigestPrompt(
  List<NewsItem> items, {
  required List<String> topics,
  required String language,
}) {
  final list = StringBuffer();
  final shown = items.take(kNewsDigestItems).toList();
  for (var i = 0; i < shown.length; i++) {
    final item = shown[i];
    list.writeln(
      '[${i + 1}] ${_clean(item.title)} — ${_clean(item.source)}, '
      '${_day(item.publishedAt)}',
    );
  }
  final themes = [
    for (final topic in topics)
      if (_clean(topic) case final t when t.isNotEmpty) t,
  ].join(', ');
  final english = language.trim().toLowerCase() == 'en';
  return '''
Sei il redattore delle notizie di una plancia personale${themes.isEmpty ? '' : ', sui temi: $themes'}.

Ecco i titoli più recenti, numerati:
$list
Rispondi ${english ? 'in inglese' : 'in italiano'}, con esattamente questi due blocchi e nient'altro (le parole SINTESI e TITOLI restano così):
$_replyFormat

Regole:
- SINTESI: al più 3 righe, una frase ciascuna, su cosa sta succedendo in questi temi.
- TITOLI: al più 5, i più importanti, ciascuno col suo numero dell'elenco fra parentesi quadre, riscritto chiaro e breve. Solo i numeri dell'elenco, una volta sola ciascuno.
- Niente link e niente indirizzi web: link, fonti e date li aggiunge l'app.''';
}

enum _Block { summary, titles }

/// `SINTESI` or `TITOLI` on a line of its own, bold, a heading or with a
/// colon as models write them; null for any other line.
_Block? _header(String line) =>
    switch (line.replaceAll(_headerNoise, '').toUpperCase()) {
      'SINTESI' => _Block.summary,
      'TITOLI' => _Block.titles,
      _ => null,
    };

/// The digest in [reply], read after its reasoning is cut, or null when it
/// holds nothing usable.
///
/// The `SINTESI` block gives up to three lines: a bullet (`-`, `•`, `*`) is
/// stripped, a line containing `http` or `www.` is dropped, a long one is cut
/// to 240 characters. The `TITOLI` block gives up to five lines `[n] text`
/// with 1 ≤ n ≤ [count]: a title containing `http` or `www.` is dropped, the
/// first remaining title of each n wins, a long one is cut to 160 characters. A line or a title that is the template's own placeholder
/// («prima riga», «titolo riscritto») is dropped, so a reply that only echoes
/// the template is null. Lines outside the two blocks count for nothing.
NewsDigest? parseNewsDigest(
  String reply, {
  required int count,
  required String key,
}) {
  final lines = <String>[];
  final titles = <int, String>{};
  _Block? block;
  for (final raw in splitReasoning(reply).answer.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final header = _header(line);
    if (header != null) {
      block = header;
      continue;
    }
    switch (block) {
      case _Block.summary:
        final text = line.replaceFirst(_bullet, '');
        if (lines.length >= _maxLines ||
            text.isEmpty ||
            _hasLink(text) ||
            _isPlaceholder(text, _summaryPlaceholders)) {
          continue;
        }
        lines.add(_short(text, _maxLine));
      case _Block.titles:
        final m = _titleLine.firstMatch(line);
        final n = m == null ? null : int.tryParse(m.group(1)!);
        if (n == null ||
            n < 1 ||
            n > count ||
            _hasLink(m!.group(2)!) ||
            _isPlaceholder(m.group(2)!, _titlePlaceholders) ||
            titles.containsKey(n) ||
            titles.length >= _maxTitles) {
          continue;
        }
        titles[n] = _short(m.group(2)!, _maxTitle);
      case null:
        continue;
    }
  }
  if (lines.isEmpty && titles.isEmpty) return null;
  return NewsDigest(key: key, lines: lines, titles: titles);
}

/// Whether a digest may start now: the engine is known to be up, no one is
/// in the foreground of the gate, the background queue is empty and no
/// research is running. The GPU holds one inference at a time.
bool newsDigestCanRun({
  required bool? engineUp,
  required bool gateBusy,
  required int queueActive,
  required String? queueActiveId,
  required bool researchRunning,
}) =>
    engineUp == true &&
    !gateBusy &&
    queueActive == 0 &&
    queueActiveId == null &&
    !researchRunning;

/// How one digest went.
sealed class NewsDigestOutcome {}

final class NewsDigestDone extends NewsDigestOutcome {
  NewsDigestDone(this.digest);
  final NewsDigest digest;
}

/// A complete reply with nothing usable: not asked again for those items.
final class NewsDigestUnusable extends NewsDigestOutcome {}

/// An exception, or a stream that ended empty or at the time limit: worth
/// another try.
final class NewsDigestFailed extends NewsDigestOutcome {}

/// Asks the model for one digest.
///
/// It enters the [InferenceGate] for the whole reply, so background agents
/// wait for it, and every call runs in the news scope, so the chip names it.
class NewsDigester {
  const NewsDigester({
    required this.llm,
    required this.params,
    required this.gate,
  });

  final OllamaService llm;

  /// Read at each call: a slider in Impostazioni → Motore → Parametri del
  /// modello counts from the next digest.
  final ModelParams Function() params;
  final InferenceGate gate;

  /// The digest of the first [kNewsDigestItems] of [items], keyed by
  /// [newsDigestKeyOf]. No items asks nothing and is [NewsDigestUnusable].
  Future<NewsDigestOutcome> digest(
    List<NewsItem> items, {
    required List<String> topics,
    required String language,
  }) async {
    if (items.isEmpty) return NewsDigestUnusable();
    gate.enter();
    try {
      final reply = StringBuffer();
      final stream = InferenceScope(ScopeKind.news).bind(
        llm.chatStream([
          ChatMessage.user(
            newsDigestPrompt(items, topics: topics, language: language),
          ),
        ], params: params()),
      );
      await for (final piece in stream) {
        reply.write(piece);
      }
      final text = reply.toString();
      if (text.trim().isEmpty || llm.lastFinishReason == 'time_limit') {
        return NewsDigestFailed();
      }
      final digest = parseNewsDigest(
        text,
        count: items.length.clamp(0, kNewsDigestItems),
        key: newsDigestKeyOf(items),
      );
      return digest == null ? NewsDigestUnusable() : NewsDigestDone(digest);
    } catch (_) {
      return NewsDigestFailed();
    } finally {
      gate.leave();
    }
  }
}

final newsDigesterProvider = Provider<NewsDigester>((ref) {
  // The parameters are read at each call, never watched: a slider in
  // Impostazioni → Motore → Parametri del modello must not rebuild the
  // digester.
  final source = ref.read(modelParamsSourceProvider);
  return NewsDigester(
    llm: ref.watch(llmClientProvider),
    params: () => source(ModelUse.newsDigest),
    gate: ref.read(inferenceGateProvider),
  );
});
