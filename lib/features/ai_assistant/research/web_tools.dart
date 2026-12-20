import '../services/agent_tool_executor.dart' show WebSearcher;
import '../services/web_search_service.dart';
import 'web_fetch.dart';

/// The `search` tool's text: which provider answered, then title · url ·
/// snippet per hit, so the model can pick what to `fetch`.
Future<String> webSearchText(String query, WebSearchService service) async {
  final results = await service.search(query);
  if (results.isEmpty) return '';
  final providers = {
    for (final r in results)
      if (r.provider.isNotEmpty) r.provider,
  };
  final via = providers.isEmpty ? '' : ' (via ${providers.join(', ')})';
  final buf = StringBuffer('Search results for "$query"$via:\n');
  for (final r in results) {
    buf.writeln('• ${r.title}\n  ${r.url}');
    if (r.snippet.isNotEmpty && r.snippet != r.title) {
      final s = r.snippet.length > 200
          ? '${r.snippet.substring(0, 200)}…'
          : r.snippet;
      buf.writeln('  $s');
    }
  }
  return buf.toString().trimRight();
}

/// The `search` tool bound to the user's SearXNG endpoint. [searxngEndpoint]
/// is asked at every search, so a change in the settings reaches a runner
/// that was built before it; [fetcher] is the test seam.
WebSearcher webSearcherFor(
  String? Function() searxngEndpoint, {
  JsonFetcher? fetcher,
}) =>
    (query) => webSearchText(
      query,
      WebSearchService(searxngEndpoint: searxngEndpoint(), fetcher: fetcher),
    );

/// The `fetch` tool: the page as readable text.
Future<String> fetchReadableText(String url) async =>
    (await fetchReadable(url)).render();
