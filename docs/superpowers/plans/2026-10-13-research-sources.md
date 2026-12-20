# Ricerca e fonti per il contesto di progetto — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the assistant researches the web (and, opt-in, NotebookLM) to improve a project's rules, description, skills and plan, and every change arrives as a proposal with diff and cited sources that the user accepts, edits or discards.

**Architecture:** better primitives first (readable `fetch`, a SearXNG-first `search` chain), then per-project files under `.brainiac/` (`description.md`, `sources.json`, `proposals/`, `research.json`), then an app-driven `ResearchPipeline` (questions → search/fetch → per-source notes → proposal) run by one app-level controller, then the agent's `propose_update` tool with write bans on context files, then a `NotebookLmClient` over the `nlm` CLI plugged into the pipeline's gathering step.

**Tech Stack:** Flutter/Dart, Riverpod (`StateNotifier`), `dart:io` `HttpClient`/`Process`, `package:html` (new), `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-10-13-research-sources-design.md` — read it before any task.

## Global Constraints

- Repo root for every path: `/home/utente/BrainiacPlus/.claude/worktrees/agent-search-sources-improvement-e23a5c`. Never write into another worktree.
- Locked, never touch: `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`, `android/app/`, `ios/`.
- `pubspec.yaml`: only Task 1 adds ONE dependency, `html` (publisher tools.dart.dev, BSD-3). Commit message states why and the licence.
- Gate before every commit: `dart format lib test` then `flutter analyze` (zero issues) then the task's tests. Full `flutter test` at the end of Tasks 5, 8 and 9. Never pipe `flutter test` into `tail` (it hides the exit code).
- Semantic commits in English, message = what + why, ending with the line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. No push.
- No `print`/`debugPrint` in production code. Code comments in the language of the surrounding file (these services mix English doc comments and Italian notes; new files: English doc comments, Italian UI strings).
- AI endpoints and SearXNG are loopback only (`127.0.0.1`). The SearXNG endpoint setting must be validated with `isLoopbackUrl` from `lib/core/services/project_manifest.dart`.
- The GPU runs one inference at a time: every LLM call of the research pipeline goes through `InferenceGate.enter()/leave()` (`lib/features/ai_assistant/services/inference_gate.dart`, provider `inferenceGateProvider`).
- Proposals never write a field without the user's click. The agent never writes `.brainiac/rules.md`, `.brainiac/description.md`, `.brainiac/plan.md`, `.brainiac/skills/`, `.brainiac/proposals/`, `.brainiac/sources.json`, `.brainiac/research.json` (Task 8).
- UI: existing panels use `Icons.*` + `AppColors` from `lib/core/theme/colors.dart`; follow `project_rules_panel.dart`. Italian labels.
- Tests live flat in `test/features/ai_assistant/` (existing convention).

---

## File Structure

New folder `lib/features/ai_assistant/research/` (one responsibility per file):

| File | Responsibility |
|---|---|
| `readable_page.dart` | HTML → readable text (pure) |
| `web_fetch.dart` | HTTP GET with charset + size cap; `fetchReadable` |
| `web_tools.dart` | the agent's `search`/`fetch` tool adapters (formatting) |
| `context_field.dart` | `ContextField` enum + labels + wire names |
| `project_sources_service.dart` | `.brainiac/sources.json` |
| `line_diff.dart` | LCS line diff (pure) |
| `context_proposal.dart` | `ContextProposal` model + `ProjectProposalsService` (`.brainiac/proposals/`) |
| `context_field_store.dart` | read/write any field through its service; accept/discard |
| `research_prompts.dart` | prompt builders + reply parsers + field normalisers (pure) |
| `research_pipeline.dart` | the pipeline (pure, injected deps) |
| `research_controller.dart` | app-level Riverpod controller (one research at a time) |
| `notebooklm_client.dart` | `nlm` CLI client |
| `project_research_link.dart` | `.brainiac/research.json` |
| `notebooklm_research.dart` | `NotebookResearch` implementation over the client |

New services/widgets elsewhere:
- `lib/features/ai_assistant/services/project_description_service.dart`
- `lib/features/ai_assistant/widgets/project/project_description_panel.dart`
- `lib/features/ai_assistant/widgets/project/project_sources_panel.dart`
- `lib/features/ai_assistant/widgets/project/proposal_banner.dart` (banner + review dialog)
- `lib/features/ai_assistant/widgets/project/research_button.dart` (Approfondisci button, dialog, status line)
- `lib/features/settings/widgets/ai/research_section.dart`

Modified: `web_search_service.dart`, `ai_chat_controller.dart`, `background_agents_provider.dart`, `project_context.dart`, `workspace_scanner.dart`, `project_detail_screen.dart`, the four panels, `agent_tool_call.dart`, `tool_call_parser.dart`, `agent_tool_schemas.dart`, `agent_tool_executor.dart`, `agentic_runner.dart`, `execution_policy.dart`, `tool_result_format.dart`, `graph_recorder.dart`, `background_agent_queue.dart`, `extended_settings.dart`, `ai_services_tab.dart`, `pubspec.yaml`.

---

### Task 1: Readable fetch

**Files:**
- Modify: `pubspec.yaml` (add `html: ^0.15.6` under dependencies, alphabetical neighbourhood of `http`)
- Create: `lib/features/ai_assistant/research/readable_page.dart`
- Create: `lib/features/ai_assistant/research/web_fetch.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`_fetchUrl` ~line 546)
- Test: `test/features/ai_assistant/readable_page_test.dart`, `test/features/ai_assistant/web_fetch_test.dart`

**Interfaces:**
- Produces: `class ReadablePage { final String url; final String title; final String text; String render(); }`, `ReadablePage readablePage(String body, {required Uri url, String? contentType})`, `class HttpTextResponse { final int status; final String? contentType; final String body; }`, `typedef HttpTextGet = Future<HttpTextResponse> Function(Uri url);`, `Future<HttpTextResponse> httpTextGet(Uri url)`, `Future<ReadablePage> fetchReadable(String url, {HttpTextGet? get})` (throws `HttpException('HTTP <code>')` on non-2xx).

- [ ] **Step 1: Add the dependency**

Run: `flutter pub add html` then check `pubspec.yaml` has `html: ^0.15.x` and `flutter pub get` succeeds. Confirm on pub.dev that the publisher is `tools.dart.dev` and licence BSD-3-Clause (`dart pub deps | grep html` shows the version).

- [ ] **Step 2: Write the failing tests**

`test/features/ai_assistant/readable_page_test.dart`:

```dart
import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:flutter_test/flutter_test.dart';

final _base = Uri.parse('https://pub.dev/packages/riverpod');

void main() {
  test('keeps main content, drops nav/script/style/footer', () {
    const html = '''
<!doctype html><html><head><title> Riverpod | Dart package </title>
<style>.x{color:red}</style><script>var tracking = 1;</script></head>
<body><nav><a href="/">Home</a> <a href="/help">Help</a></nav>
<main><h1>riverpod 2.6.1</h1><p>A reactive caching and   data-binding framework.</p>
<ul><li>Compile safe</li><li>No <code>BuildContext</code> needed</li></ul></main>
<footer>© Google</footer></body></html>''';
    final page = readablePage(html, url: _base, contentType: 'text/html');
    expect(page.title, 'Riverpod | Dart package');
    expect(page.text, contains('# riverpod 2.6.1'));
    expect(page.text, contains('A reactive caching and data-binding framework.'));
    expect(page.text, contains('- Compile safe'));
    expect(page.text, contains('- No `BuildContext` needed'));
    expect(page.text, isNot(contains('tracking')));
    expect(page.text, isNot(contains('color:red')));
    expect(page.text, isNot(contains('Help')));
    expect(page.text, isNot(contains('© Google')));
  });

  test('a header inside the article survives, the site header does not', () {
    const html = '<body><header>Site menu</header><article><header>'
        '<h2>Release notes</h2></header><p>Body</p></article></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('## Release notes'));
    expect(text, isNot(contains('Site menu')));
  });

  test('pre blocks keep indentation inside a fence', () {
    const html = '<body><main><pre>void main() {\n  runApp(App());\n}</pre></main></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('```\nvoid main() {\n  runApp(App());\n}\n```'));
  });

  test('links become absolute markdown links; anchors and js are dropped', () {
    const html = '<body><main><p>See <a href="/docs/start">the guide</a>, '
        '<a href="#top">top</a> and <a href="javascript:void(0)">x</a>.</p></main></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('[the guide](https://pub.dev/docs/start)'));
    expect(text, contains('top'));
    expect(text, isNot(contains('javascript')));
  });

  test('json and plain text pass through unchanged', () {
    const json = '{"name": "riverpod", "version": "2.6.1"}';
    expect(readablePage(json, url: _base, contentType: 'application/json').text, json);
    expect(readablePage('# Title\ntext', url: _base, contentType: 'text/plain').text, '# Title\ntext');
  });

  test('html without content type is still detected', () {
    const html = '<!DOCTYPE html><html><body><p>Hello</p></body></html>';
    expect(readablePage(html, url: _base).text, 'Hello');
  });

  test('a page of only scripts reads as empty, not as code', () {
    const html = '<html><head><script>window.__DATA__={}</script></head><body><script>boot()</script></body></html>';
    expect(readablePage(html, url: _base, contentType: 'text/html').text, isEmpty);
  });

  test('render puts title and url on top', () {
    const page = ReadablePage(url: 'https://a.dev/x', title: 'X', text: 'body');
    expect(page.render(), '# X\nhttps://a.dev/x\n\nbody');
  });
}
```

`test/features/ai_assistant/web_fetch_test.dart`:

```dart
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/web_fetch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a 2xx html response comes back readable', () async {
    final page = await fetchReadable(
      'https://example.com/a',
      get: (_) async => const HttpTextResponse(
        status: 200,
        contentType: 'text/html',
        body: '<html><head><title>A</title></head><body><main><p>Hi</p></main></body></html>',
      ),
    );
    expect(page.title, 'A');
    expect(page.text, 'Hi');
  });

  test('a non-2xx response throws with the status code', () async {
    expect(
      () => fetchReadable(
        'https://example.com/missing',
        get: (_) async => const HttpTextResponse(status: 404, contentType: 'text/html', body: 'nope'),
      ),
      throwsA(isA<HttpException>().having((e) => e.message, 'message', 'HTTP 404')),
    );
  });
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `flutter test test/features/ai_assistant/readable_page_test.dart test/features/ai_assistant/web_fetch_test.dart`
Expected: FAIL (files do not exist).

- [ ] **Step 4: Implement `readable_page.dart`**

```dart
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// A web page reduced to what a model can read: its title and the main
/// text, with headings, lists, code and links kept and menus, scripts and
/// styles gone. The `fetch` tool used to hand the model the raw body cut
/// at 8000 characters — on most sites that was the `<head>` alone.
class ReadablePage {
  final String url;
  final String title;
  final String text;

  const ReadablePage({
    required this.url,
    required this.title,
    required this.text,
  });

  /// The page as the `fetch` tool shows it: title, address, text.
  String render() =>
      [if (title.isNotEmpty) '# $title', url, '', text].join('\n').trimRight();
}

/// Elements that never carry the page's content.
const _dropped = [
  'script', 'style', 'noscript', 'svg', 'nav', 'aside', 'form', 'iframe',
  'template', 'button', 'footer',
];

const _blocks = {
  'p', 'div', 'section', 'article', 'main', 'table', 'tr', 'ul', 'ol',
  'blockquote', 'dl', 'dt', 'dd', 'figure', 'figcaption', 'details',
  'summary', 'hr', 'header',
};

final _htmlSniff = RegExp(r'<!doctype html|<html|<body', caseSensitive: false);

/// Turns a response [body] into readable text. HTML is parsed and reduced;
/// JSON, plain text and Markdown pass through unchanged.
ReadablePage readablePage(String body, {required Uri url, String? contentType}) {
  final type = (contentType ?? '').toLowerCase();
  final head = body.length > 2048 ? body.substring(0, 2048) : body;
  final isHtml = type.contains('html') || (type.isEmpty && _htmlSniff.hasMatch(head));
  if (!isHtml) return ReadablePage(url: '$url', title: '', text: body.trim());

  final doc = html_parser.parse(body);
  final title = _squash(doc.querySelector('title')?.text ?? '');
  for (final tag in _dropped) {
    for (final e in doc.querySelectorAll(tag)) {
      e.remove();
    }
  }
  // The site's header goes; an article's own header (its title) stays.
  for (final e in doc.querySelectorAll('header')) {
    if (!_insideContent(e)) e.remove();
  }
  final root = doc.querySelector('main') ??
      doc.querySelector('article') ??
      doc.body ??
      doc.documentElement;
  final out = StringBuffer();
  if (root != null) _walk(root, out, url);
  return ReadablePage(url: '$url', title: title, text: _tidy(out.toString()));
}

bool _insideContent(dom.Element e) {
  for (var p = e.parent; p != null; p = p.parent) {
    if (p.localName == 'main' || p.localName == 'article') return true;
  }
  return false;
}

String _squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

final _heading = RegExp(r'^h([1-6])$');

void _walk(dom.Node node, StringBuffer out, Uri base) {
  for (final child in node.nodes) {
    if (child is dom.Text) {
      out.write(child.text.replaceAll(RegExp(r'\s+'), ' '));
      continue;
    }
    if (child is! dom.Element) continue;
    final tag = child.localName ?? '';
    final h = _heading.firstMatch(tag);
    if (h != null) {
      out.write('\n\n${'#' * int.parse(h.group(1)!)} ${_squash(child.text)}\n\n');
    } else if (tag == 'pre') {
      out.write('\n\n```\n${child.text.trimRight()}\n```\n\n');
    } else if (tag == 'code') {
      out.write('`${child.text.trim()}`');
    } else if (tag == 'br') {
      out.write('\n');
    } else if (tag == 'li') {
      out.write('\n- ');
      _walk(child, out, base);
    } else if (tag == 'a') {
      final text = _squash(child.text);
      final href = child.attributes['href'];
      final abs = href == null ? null : _absolute(base, href);
      out.write(abs == null || text.isEmpty ? text : '[$text]($abs)');
    } else if (tag == 'td' || tag == 'th') {
      _walk(child, out, base);
      out.write(' | ');
    } else if (_blocks.contains(tag)) {
      out.write('\n\n');
      _walk(child, out, base);
      out.write('\n\n');
    } else {
      _walk(child, out, base);
    }
  }
}

String? _absolute(Uri base, String href) {
  final h = href.trim();
  if (h.isEmpty || h.startsWith('#')) return null;
  try {
    final u = base.resolve(h);
    return (u.scheme == 'http' || u.scheme == 'https') ? '$u' : null;
  } catch (_) {
    return null;
  }
}

/// Collapses spaces and blank lines outside code fences; leaves fences as
/// they are, indentation included.
String _tidy(String raw) {
  final out = <String>[];
  var inFence = false;
  var blank = false;
  for (final line in raw.split('\n')) {
    if (line.trim() == '```') {
      inFence = !inFence;
      out.add('```');
      blank = false;
      continue;
    }
    if (inFence) {
      out.add(line);
      continue;
    }
    final t = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (t.isEmpty) {
      if (!blank && out.isNotEmpty) out.add('');
      blank = true;
      continue;
    }
    out.add(t);
    blank = false;
  }
  return out.join('\n').trim();
}
```

Note: `javascript:` links resolve to scheme `javascript` and are dropped by `_absolute` (text kept, here `x`); the test only requires the word `javascript` to be absent.

- [ ] **Step 5: Implement `web_fetch.dart`**

```dart
import 'dart:convert';
import 'dart:io';

import 'readable_page.dart';

/// One HTTP response as text.
class HttpTextResponse {
  final int status;
  final String? contentType;
  final String body;

  const HttpTextResponse({
    required this.status,
    required this.contentType,
    required this.body,
  });
}

typedef HttpTextGet = Future<HttpTextResponse> Function(Uri url);

/// Bodies past this are cut: a readable page never needs more, and a
/// multi-megabyte download would only stall the run.
const _maxBytes = 2 * 1024 * 1024;

/// Some sites refuse an unknown agent; this one says who we are.
const webUserAgent = 'Mozilla/5.0 (X11; Linux x86_64) BrainiacPlus/1.0';

/// GET [url] following redirects, decoded by the declared charset (UTF-8
/// with malformed bytes tolerated when none is declared).
Future<HttpTextResponse> httpTextGet(Uri url) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = webUserAgent;
  try {
    final req = await client.getUrl(url);
    req.headers.set(
      HttpHeaders.acceptHeader,
      'text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.5',
    );
    final resp = await req.close();
    final bytes = <int>[];
    await for (final chunk in resp) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) break;
    }
    final charset = resp.headers.contentType?.charset?.toLowerCase();
    final body = (charset == 'iso-8859-1' || charset == 'latin1')
        ? latin1.decode(bytes)
        : utf8.decode(bytes, allowMalformed: true);
    return HttpTextResponse(
      status: resp.statusCode,
      contentType: resp.headers.contentType?.mimeType,
      body: body,
    );
  } finally {
    client.close(force: true);
  }
}

/// Fetches [url] and reduces it to a [ReadablePage]. A non-2xx status is an
/// error, not a page: the model used to read error pages as content.
Future<ReadablePage> fetchReadable(String url, {HttpTextGet? get}) async {
  final uri = Uri.parse(url);
  final resp = await (get ?? httpTextGet)(uri);
  if (resp.status < 200 || resp.status >= 300) {
    throw HttpException('HTTP ${resp.status}', uri: uri);
  }
  return readablePage(resp.body, url: uri, contentType: resp.contentType);
}
```

- [ ] **Step 6: Wire the tool**

In `ai_chat_controller.dart` replace the body of `_fetchUrl`:

```dart
/// Fetches a URL for the agent's `fetch` tool as readable text: title,
/// address, then the page's main content (the executor caps its size).
Future<String> _fetchUrl(String url) async =>
    (await fetchReadable(url)).render();
```

and add `import '../research/web_fetch.dart';`. Remove now-unused imports only if the analyzer flags them.

- [ ] **Step 7: Run tests**

Run: `flutter test test/features/ai_assistant/readable_page_test.dart test/features/ai_assistant/web_fetch_test.dart test/features/ai_assistant/agent_fetch_tool_test.dart`
Expected: PASS. Then `dart format lib test && flutter analyze` → no issues.

- [ ] **Step 8: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/features/ai_assistant/research/readable_page.dart lib/features/ai_assistant/research/web_fetch.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart test/features/ai_assistant/readable_page_test.dart test/features/ai_assistant/web_fetch_test.dart
git commit -m "feat(ai): fetch returns the page's readable text, not raw HTML

The fetch tool handed the model the raw body cut at 8000 chars — on most
sites only <head>, scripts and CSS — and read error pages as content.
Pages are now reduced to title, headings, lists, code and absolute links;
non-2xx is an error. Adds package:html (tools.dart.dev, BSD-3-Clause) to
parse HTML instead of regex-stripping it.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Search chain with SearXNG and DuckDuckGo HTML

**Files:**
- Modify: `lib/features/ai_assistant/services/web_search_service.dart`
- Create: `lib/features/ai_assistant/research/web_tools.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`_webSearch`, `buildAgenticRunner` param, caller ~line 130)
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart` (caller ~line 228)
- Modify: `lib/features/settings/models/extended_settings.dart` (`researchSearxngEndpoint`)
- Create: `~/ai/compose/search.yml`, `~/ai/compose/searxng/settings.yml` (separate repo `~/ai`, separate commit there)
- Test: `test/features/ai_assistant/web_search_service_test.dart` (extend), `test/features/ai_assistant/web_tools_test.dart`

**Interfaces:**
- Consumes: `fetchReadable` (Task 1).
- Produces: `SearchResult.provider` (String, default `''`); `WebSearchService({JsonFetcher? fetcher, Duration timeout, String? searxngEndpoint})`; `static const defaultSearxngEndpoint = 'http://127.0.0.1:8888'`; `static List<SearchResult> parseSearxng(String)`; `static List<SearchResult> parseDuckDuckGoHtml(String)`; in `web_tools.dart`: `Future<String> webSearchText(String query, WebSearchService service)`, `WebSearcher webSearcherFor(String? searxngEndpoint)`, `Future<String> fetchReadableText(String url)`; `ExtendedAppSettings.researchSearxngEndpoint` (String, default `WebSearchService.defaultSearxngEndpoint`); `buildAgenticRunner(..., String? searxngEndpoint)`.

- [ ] **Step 1: Read the existing test** `test/features/ai_assistant/web_search_service_test.dart` to see how the fake fetcher is keyed. Keep its tests passing: DDG Instant + Wikipedia stay ONE step of the chain (merged as today).

- [ ] **Step 2: Write the failing tests** (append to `web_search_service_test.dart`):

```dart
  group('chain', () {
    const searx = '{"results": ['
        '{"url": "https://riverpod.dev/docs", "title": "Riverpod docs", "content": "Getting started"},'
        '{"url": "https://pub.dev/packages/riverpod", "title": "riverpod", "content": "pkg"},'
        '{"url": "https://github.com/rrousselGit/riverpod", "title": "GitHub", "content": "repo"}]}';
    const ddgHtml = '<div class="result results_links"><a class="result__a" '
        'href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdocs.flutter.dev%2Fstate&rut=x">State mgmt</a>'
        '<a class="result__snippet">Options for state</a></div>'
        '<div class="result result--ad"><a class="result__a" href="https://ads.example">Ad</a></div>';

    test('searxng answers first and stops the chain at 3 results', () async {
      final asked = <String>[];
      final service = WebSearchService(
        searxngEndpoint: 'http://127.0.0.1:8888',
        fetcher: (uri) async {
          asked.add(uri.host);
          return searx;
        },
      );
      final results = await service.search('riverpod');
      expect(results.map((r) => r.url), contains('https://riverpod.dev/docs'));
      expect(results.first.provider, 'searxng');
      expect(asked, ['127.0.0.1']);
    });

    test('searxng down → duckduckgo html, ads skipped, uddg decoded', () async {
      final service = WebSearchService(
        searxngEndpoint: 'http://127.0.0.1:8888',
        fetcher: (uri) async {
          if (uri.host == '127.0.0.1') throw const SocketException('refused');
          if (uri.host == 'html.duckduckgo.com') return ddgHtml;
          throw const SocketException('offline');
        },
      );
      final results = await service.search('flutter state');
      expect(results.single.url, 'https://docs.flutter.dev/state');
      expect(results.single.provider, 'ddg');
      expect(results.single.snippet, 'Options for state');
    });

    test('no endpoint configured skips searxng', () async {
      final asked = <String>[];
      final service = WebSearchService(fetcher: (uri) async {
        asked.add(uri.host);
        throw const SocketException('offline');
      });
      expect(await service.search('x'), isEmpty);
      expect(asked, isNot(contains('127.0.0.1')));
    });
  });

  test('parseSearxng tolerates junk', () {
    expect(WebSearchService.parseSearxng('not json'), isEmpty);
    expect(WebSearchService.parseSearxng('{"results": [{"title": "no url"}]}'), isEmpty);
  });
```

`test/features/ai_assistant/web_tools_test.dart`:

```dart
import 'package:brainiac_plus/features/ai_assistant/research/web_tools.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the search tool names the provider that answered', () async {
    final service = WebSearchService(
      searxngEndpoint: 'http://127.0.0.1:8888',
      fetcher: (_) async => '{"results": [{"url": "https://a.dev", "title": "A", "content": "aa"}]}',
    );
    final text = await webSearchText('a', service);
    expect(text, startsWith('Search results for "a" (via searxng):'));
    expect(text, contains('• A\n  https://a.dev\n  aa'));
  });

  test('no results → empty string (the executor says "No results")', () async {
    final service = WebSearchService(fetcher: (_) async => throw Exception('x'));
    expect(await webSearchText('a', service), isEmpty);
  });
}
```

Add `import 'dart:io';` to the search test if missing (for `SocketException`).

- [ ] **Step 3: Run to verify failure**

Run: `flutter test test/features/ai_assistant/web_search_service_test.dart test/features/ai_assistant/web_tools_test.dart`
Expected: FAIL (no `searxngEndpoint`, no `provider`, no `web_tools.dart`).

- [ ] **Step 4: Implement the chain in `web_search_service.dart`**

- `SearchResult` gains `final String provider;` (constructor `this.provider = ''`). Existing parsers set `provider: 'ddg-instant'` / `'wikipedia'`.
- Constructor: `WebSearchService({JsonFetcher? fetcher, this.timeout = const Duration(seconds: 12), this.searxngEndpoint})`, field `final String? searxngEndpoint;`, `static const defaultSearxngEndpoint = 'http://127.0.0.1:8888';`, `static const enoughResults = 3;`.
- Replace `search`:

```dart
  Future<List<SearchResult>> search(String query, {int limit = 6}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final results = <SearchResult>[];
    for (final step in _chain(q, limit)) {
      try {
        results.addAll(await step().timeout(timeout));
      } catch (_) {
        // provider unavailable — the next one tries
      }
      if (_dedupeByUrl(results).length >= enoughResults) break;
    }
    return _dedupeByUrl(results).take(limit).toList();
  }

  /// Providers in order of quality: the user's SearXNG on loopback, then
  /// DuckDuckGo's HTML page, then the keyless instant-answer pair.
  List<Future<List<SearchResult>> Function()> _chain(String q, int limit) {
    final encoded = Uri.encodeQueryComponent(q);
    final endpoint = searxngEndpoint?.trim() ?? '';
    return [
      if (endpoint.isNotEmpty)
        () async => parseSearxng(
          await _fetch(Uri.parse('${_noTrailingSlash(endpoint)}/search?q=$encoded&format=json')),
        ),
      () async => parseDuckDuckGoHtml(
        await _fetch(Uri.parse('https://html.duckduckgo.com/html/?q=$encoded')),
      ),
      () => _instantAnswers(encoded, limit),
    ];
  }

  /// Today's pair, kept as one step: an abstract plus encyclopedic hits.
  Future<List<SearchResult>> _instantAnswers(String encoded, int limit) async {
    final out = <SearchResult>[];
    try {
      out.addAll(parseDuckDuckGo(await _fetch(Uri.parse(
        'https://api.duckduckgo.com/?q=$encoded&format=json&no_html=1&no_redirect=1',
      )).timeout(timeout)));
    } catch (_) {}
    try {
      out.addAll(parseWikipediaOpenSearch(await _fetch(Uri.parse(
        'https://en.wikipedia.org/w/api.php?action=opensearch&search=$encoded&limit=$limit&format=json',
      )).timeout(timeout)));
    } catch (_) {}
    return out;
  }

  static String _noTrailingSlash(String s) => s.endsWith('/') ? s.substring(0, s.length - 1) : s;
```

- Add parsers:

```dart
  /// SearXNG's JSON API: `{"results": [{"url", "title", "content"}]}`.
  static List<SearchResult> parseSearxng(String jsonText) {
    Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map || decoded['results'] is! List) return const [];
    return [
      for (final r in decoded['results'] as List)
        if (r is Map && (r['url']?.toString() ?? '').startsWith('http'))
          SearchResult(
            title: r['title']?.toString() ?? r['url'].toString(),
            url: r['url'].toString(),
            snippet: r['content']?.toString() ?? '',
            provider: 'searxng',
          ),
    ];
  }

  /// DuckDuckGo's no-JS results page. Result links go through a redirect
  /// whose `uddg` parameter is the real address; ads are skipped.
  static List<SearchResult> parseDuckDuckGoHtml(String htmlText) {
    final out = <SearchResult>[];
    final doc = html_parser.parse(htmlText);
    for (final r in doc.querySelectorAll('.result')) {
      if (r.classes.contains('result--ad')) continue;
      final a = r.querySelector('a.result__a');
      if (a == null) continue;
      final url = _ddgTarget(a.attributes['href'] ?? '');
      if (url == null) continue;
      out.add(SearchResult(
        title: a.text.trim(),
        url: url,
        snippet: r.querySelector('.result__snippet')?.text.trim() ?? '',
        provider: 'ddg',
      ));
    }
    return out;
  }

  static String? _ddgTarget(String href) {
    final h = href.startsWith('//') ? 'https:$href' : href;
    final u = Uri.tryParse(h);
    if (u == null) return null;
    final target = u.queryParameters['uddg'] ?? h;
    final t = Uri.tryParse(target);
    if (t == null || (t.scheme != 'http' && t.scheme != 'https')) return null;
    if (t.host.endsWith('duckduckgo.com')) return null;
    return target;
  }
```

with `import 'package:html/parser.dart' as html_parser;`. In `_httpGetJson` set `..userAgent = webUserAgent` (import `../research/web_fetch.dart`): DuckDuckGo refuses unknown agents.

- [ ] **Step 5: Create `research/web_tools.dart`**

```dart
import '../services/agent_tool_executor.dart' show WebSearcher;
import '../services/web_search_service.dart';
import 'web_fetch.dart';

/// The `search` tool's text: which provider answered, then title · url ·
/// snippet per hit, so the model can pick what to `fetch`.
Future<String> webSearchText(String query, WebSearchService service) async {
  final results = await service.search(query);
  if (results.isEmpty) return '';
  final providers = {for (final r in results) if (r.provider.isNotEmpty) r.provider};
  final via = providers.isEmpty ? '' : ' (via ${providers.join(', ')})';
  final buf = StringBuffer('Search results for "$query"$via:\n');
  for (final r in results) {
    buf.writeln('• ${r.title}\n  ${r.url}');
    if (r.snippet.isNotEmpty && r.snippet != r.title) {
      final s = r.snippet.length > 200 ? '${r.snippet.substring(0, 200)}…' : r.snippet;
      buf.writeln('  $s');
    }
  }
  return buf.toString().trimRight();
}

/// The `search` tool bound to the user's SearXNG endpoint.
WebSearcher webSearcherFor(String? searxngEndpoint) => (query) =>
    webSearchText(query, WebSearchService(searxngEndpoint: searxngEndpoint));

/// The `fetch` tool: the page as readable text.
Future<String> fetchReadableText(String url) async =>
    (await fetchReadable(url)).render();
```

Check `WebSearcher`/`UrlFetcher` typedefs are exported from `agent_tool_executor.dart` (they are declared there, lines ~36-42).

- [ ] **Step 6: Settings field**

In `extended_settings.dart`: field `final String researchSearxngEndpoint;` (constructor default `'http://127.0.0.1:8888'`), `copyWith({String? researchSearxngEndpoint})`, `fromJson`: `researchSearxngEndpoint: json['researchSearxngEndpoint'] as String? ?? 'http://127.0.0.1:8888'`, `toJson`: `'researchSearxngEndpoint': researchSearxngEndpoint`. Follow the pattern of `aiFallbackModel` in the same file. Use a `static const defaultSearxng = 'http://127.0.0.1:8888';` in `ExtendedAppSettings` to avoid importing the service into the model.

- [ ] **Step 7: Wire the runner**

- `buildAgenticRunner` gains `String? searxngEndpoint = ExtendedAppSettings.defaultSearxng,` and passes `fetchUrl: fetchReadableText, webSearch: webSearcherFor(searxngEndpoint),`. Delete the old `_fetchUrl`/`_webSearch` top-level functions (Task 1's `_fetchUrl` becomes `fetchReadableText`).
- Caller in `ai_chat_controller.dart` (~line 130) and in `background_agents_provider.dart` (~line 228): pass `searxngEndpoint: ref.read(extendedSettingsProvider).researchSearxngEndpoint,` — read at build time, never `watch` (see the comment at the top of `backgroundAgentQueueProvider`).

- [ ] **Step 8: Run tests + gates**

Run: `flutter test test/features/ai_assistant/web_search_service_test.dart test/features/ai_assistant/web_tools_test.dart test/features/ai_assistant/agent_fetch_tool_test.dart test/features/ai_assistant/project_context_injection_test.dart`, then `dart format lib test && flutter analyze`.
Expected: PASS, no issues.

- [ ] **Step 9: SearXNG container (repo `~/ai`)**

1. `ls ~/ai/compose` and read `monitoring.yml` to copy its conventions (network mode, restart policy, how secrets are passed).
2. `docker pull searxng/searxng:latest` then `docker image inspect searxng/searxng:latest --format '{{index .RepoDigests 0}}'` → pin the image by that digest.
3. Write `~/ai/compose/search.yml`:

```yaml
# SearXNG: metasearch for BrainiacPlus's agent `search` tool.
# Loopback only, no API keys. Start: docker compose -f ~/ai/compose/search.yml up -d
services:
  searxng:
    image: searxng/searxng@sha256:<digest from step 2>
    container_name: searxng
    restart: unless-stopped
    ports:
      - "127.0.0.1:8888:8080"
    environment:
      - SEARXNG_BASE_URL=http://127.0.0.1:8888/
    env_file:
      - searxng/secret.env
    volumes:
      - ./searxng/settings.yml:/etc/searxng/settings.yml:ro
```

4. `~/ai/compose/searxng/settings.yml`:

```yaml
use_default_settings: true
server:
  limiter: false
  image_proxy: false
search:
  safe_search: 0
  formats:
    - html
    - json
```

5. `~/ai/compose/searxng/secret.env` with `SEARXNG_SECRET=<openssl rand -hex 32>`; add `compose/searxng/secret.env` to `~/ai/.gitignore`.
6. `docker compose -f ~/ai/compose/search.yml up -d`, then `curl -s 'http://127.0.0.1:8888/search?q=riverpod&format=json' | head -c 400` → JSON with `results`.
7. Commit in `~/ai`: `git -C ~/ai add compose/search.yml compose/searxng/settings.yml .gitignore && git -C ~/ai commit -m "feat(search): SearXNG on loopback for BrainiacPlus agent search"`.

- [ ] **Step 10: Commit (BrainiacPlus)**

```bash
git add lib/features/ai_assistant/services/web_search_service.dart lib/features/ai_assistant/research/web_tools.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart lib/features/ai_assistant/controllers/background_agents_provider.dart lib/features/settings/models/extended_settings.dart test/features/ai_assistant/web_search_service_test.dart test/features/ai_assistant/web_tools_test.dart
git commit -m "feat(ai): search asks the local SearXNG first, then DuckDuckGo HTML

Instant answers + Wikipedia found almost nothing technical. The chain is
now SearXNG on loopback (endpoint in settings) → DuckDuckGo's HTML page →
the old pair, stopping at the first that gives 3 results; the tool output
names the provider that answered.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Source registry and «Fonti» panel

**Files:**
- Create: `lib/features/ai_assistant/research/project_sources_service.dart`
- Create: `lib/features/ai_assistant/widgets/project/project_sources_panel.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart` (panel id `_pSources = 'sources'`, spec entry, menu item)
- Test: `test/features/ai_assistant/project_sources_service_test.dart`, `test/features/ai_assistant/project_sources_panel_test.dart`

**Interfaces:**
- Consumes: `fetchReadable` (Task 1).
- Produces:

```dart
class SourceDraft { final String url; final String title; final String provider; final String excerpt; const SourceDraft({required this.url, required this.title, required this.provider, this.excerpt = ''}); }
class ProjectSource { final String id; final String url; final String title; final String provider; final DateTime addedAt; final String excerpt; final List<String> usedBy; Map<String, dynamic> toJson(); factory ProjectSource.fromJson(Map<String, dynamic>); ProjectSource copyWith({List<String>? usedBy, String? excerpt}); }
class ProjectSourcesService {
  static const maxExcerpt = 600;
  const ProjectSourcesService();
  File file(String projectPath);                      // <p>/.brainiac/sources.json
  List<ProjectSource> list(String projectPath);       // insertion order; [] on missing/corrupt
  List<ProjectSource> addAll(String projectPath, List<SourceDraft> drafts, {String? usedBy, DateTime? now});
  bool remove(String projectPath, String id);
  void releaseProposal(String projectPath, String proposalId);
}
```

- [ ] **Step 1: Failing tests** (`project_sources_service_test.dart`):

```dart
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  const svc = ProjectSourcesService();
  setUp(() => dir = Directory.systemTemp.createTempSync('sources'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('empty project → no sources', () => expect(svc.list(dir.path), isEmpty));

  test('addAll assigns ids, caps excerpts, links the proposal', () {
    final added = svc.addAll(dir.path, [
      SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng', excerpt: 'x' * 900),
      const SourceDraft(url: 'https://b.dev', title: 'B', provider: 'ddg'),
    ], usedBy: 'prop-1', now: DateTime(2026, 10, 13));
    expect(added.map((s) => s.id), ['src-1', 'src-2']);
    expect(added.first.excerpt.length, ProjectSourcesService.maxExcerpt);
    expect(svc.list(dir.path).every((s) => s.usedBy.contains('prop-1')), isTrue);
  });

  test('the same url is merged, not duplicated', () {
    svc.addAll(dir.path, [const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng')], usedBy: 'p1');
    final again = svc.addAll(dir.path, [const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng')], usedBy: 'p2');
    expect(svc.list(dir.path), hasLength(1));
    expect(again.single.usedBy, ['p1', 'p2']);
  });

  test('releaseProposal drops orphaned non-manual sources, keeps manual ones', () {
    svc.addAll(dir.path, [const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng')], usedBy: 'p1');
    svc.addAll(dir.path, [const SourceDraft(url: 'https://m.dev', title: 'M', provider: 'manual')], usedBy: 'p1');
    svc.addAll(dir.path, [const SourceDraft(url: 'https://c.dev', title: 'C', provider: 'ddg')], usedBy: 'p2');
    svc.releaseProposal(dir.path, 'p1');
    expect(svc.list(dir.path).map((s) => s.url), ['https://m.dev', 'https://c.dev']);
  });

  test('a corrupt file reads as empty and is set aside before a write', () {
    svc.file(dir.path)..parent.createSync(recursive: true)..writeAsStringSync('{oops');
    expect(svc.list(dir.path), isEmpty);
    svc.addAll(dir.path, [const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'manual')]);
    expect(svc.list(dir.path), hasLength(1));
    expect(dir.listSync(recursive: true).whereType<File>().any((f) => f.path.contains('sources.json.corrupt-')), isTrue);
  });

  test('remove deletes by id', () {
    final s = svc.addAll(dir.path, [const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'manual')]).single;
    expect(svc.remove(dir.path, s.id), isTrue);
    expect(svc.list(dir.path), isEmpty);
  });
}
```

- [ ] **Step 2: Run → FAIL**: `flutter test test/features/ai_assistant/project_sources_service_test.dart`.

- [ ] **Step 3: Implement the service** — sync, defensive IO like `ProjectSkillsService`. Key rules:
  - File content: JSON list of `toJson()` maps. `addedAt` ISO-8601.
  - Next id: `src-<max numeric suffix + 1>`.
  - `addAll` reads once, merges by exact `url`, appends `usedBy` without duplicates, writes once; a non-empty draft excerpt replaces an empty stored one.
  - Corrupt read inside a write path: rename the file to `sources.json.corrupt-<millisecondsSinceEpoch>` then start from `[]`.
  - `releaseProposal`: remove `proposalId` from every `usedBy`; drop sources whose `usedBy` became empty and `provider != 'manual'`.
  - Writes create `.brainiac/` if needed; write failures return quietly (the panel re-reads).

- [ ] **Step 4: Run → PASS.**

- [ ] **Step 5: Panel widget test** (`project_sources_panel_test.dart`): pump `MaterialApp(home: Scaffold(body: ProjectSourcesPanel(projectPath: dir.path, fetchTitle: (_) async => 'Fetched title')))` with two seeded sources; expect both titles and domains (`a.dev`); tap the delete icon (`Key('source-delete-src-1')`) → first disappears; tap «Aggiungi URL» (`Key('sources-add')`), enter `https://n.dev` in `Key('sources-add-field')`, tap `Key('sources-add-confirm')` → a row «Fetched title» appears and the file holds a `manual` source.

- [ ] **Step 6: Implement `ProjectSourcesPanel`**: `StatefulWidget(projectPath, service = const ProjectSourcesService(), Future<String> Function(String url)? fetchTitle)`; default `fetchTitle` = `(u) async => (await fetchReadable(u)).title`, falling back to the host on error. Layout like `ProjectRulesPanel`: header row (`Icons.travel_explore`, «Fonti del progetto», count badge), hint text «Le fonti citate dalle proposte e quelle aggiunte a mano. Salvate in .brainiac/sources.json.», `ListView` of rows (title bold; `host · provider · dd/MM` small; excerpt 2 lines max; trailing `IconButton(Icons.open_in_new)` via `url_launcher` `launchUrl(Uri.parse(url))` and `IconButton(Icons.delete_outline, key: Key('source-delete-<id>'))`), footer `FilledButton.icon(key: Key('sources-add'), …'Aggiungi URL')` opening an `AlertDialog` with a `TextField(key: Key('sources-add-field'))` that accepts only `http(s)` URLs. Leave a `// NotebookLM: Task 9` free slot — a `Column` child list where Task 9 inserts its section.

- [ ] **Step 7: Wire into the project screen**: in `project_detail_screen.dart` add `static const _pSources = 'sources';`, spec entry `_pSources: ('FONTI', Icons.travel_explore, const Size(480, 520), () => ProjectSourcesPanel(projectPath: project.path)),`, `case 'sources': _float(_pSources);` and a `PopupMenuItem(value: 'sources', child: _MenuRow(Icons.travel_explore, 'Fonti del progetto'))` after «Piano del progetto».

- [ ] **Step 8: Tests + gates + commit**

Run: `flutter test test/features/ai_assistant/project_sources_service_test.dart test/features/ai_assistant/project_sources_panel_test.dart`, `dart format lib test && flutter analyze`.

```bash
git add lib/features/ai_assistant/research/project_sources_service.dart lib/features/ai_assistant/widgets/project/project_sources_panel.dart lib/features/dashboard/screens/project_detail_screen.dart test/features/ai_assistant/project_sources_service_test.dart test/features/ai_assistant/project_sources_panel_test.dart
git commit -m "feat(ai): per-project source registry and Fonti panel

URLs the agent read vanished at the end of a run. Sources cited by
proposals (and ones added by hand) now live in .brainiac/sources.json,
merged by URL and linked to the proposals that use them.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Description as a real field

**Files:**
- Create: `lib/features/ai_assistant/services/project_description_service.dart`
- Create: `lib/features/ai_assistant/widgets/project/project_description_panel.dart`
- Modify: `lib/features/dashboard/services/workspace_scanner.dart:79-117` (use `manifestDescription`)
- Modify: `lib/features/ai_assistant/services/project_context.dart` (first block)
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart` (`_subtitle`, panel `_pDescription`, menu)
- Test: `test/features/ai_assistant/project_description_service_test.dart`, `test/features/ai_assistant/project_description_panel_test.dart`, extend `project_context_injection_test.dart`

**Interfaces:**
- Produces:

```dart
String? manifestDescription(String projectPath);   // pubspec.yaml or package.json, trimmed, null if none
class ProjectDescription { final String text; final bool fromManifest; }
class ProjectDescriptionService {
  static const maxChars = 1200;
  const ProjectDescriptionService();
  File canonicalFile(String projectPath);          // .brainiac/description.md
  ProjectDescription resolve(String projectPath);  // canonical, else manifest, else ''
  String read(String projectPath);                 // resolve(...).text
  bool save(String projectPath, String content);
  String descriptionBlock(String projectPath);     // 'PROJECT DESCRIPTION: …' capped, '' when empty
}
```

- [ ] **Step 1: Failing tests** (`project_description_service_test.dart`): (a) no files → `read == ''`, block `''`; (b) `pubspec.yaml` with `description: "An app"` → `resolve.text == 'An app'`, `fromManifest == true`; (c) `package.json` `{"description": "Node app"}` → `'Node app'`; (d) `save('Mine')` → canonical wins over pubspec, `fromManifest == false`; (e) a 2000-char description → block length ≤ `'PROJECT DESCRIPTION: '.length + 1200 + '…'.length` and starts with `PROJECT DESCRIPTION:`.

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Implement.** Move `_readDescription`/`_pubspecDescription` logic out of `WorkspaceScanner` into the top-level `manifestDescription(String projectPath)` (detect by file presence: `pubspec.yaml` first, then `package.json`; same quote-stripping), and make `WorkspaceScanner` call it (keep its behaviour: it previously switched on `ProjectKind`; presence-based detection returns the same for flutter/dart/node and also covers others with a pubspec/package.json — acceptable and intended). `descriptionBlock` = `'PROJECT DESCRIPTION: $capped'` where capped = first 1200 chars + `'…'` when longer.

- [ ] **Step 4: Run → PASS**, plus `flutter test test/features/dashboard` (scanner tests) → PASS.

- [ ] **Step 5: Prompt.** In `projectAssistantContext` insert `const ProjectDescriptionService().descriptionBlock(projectPath),` as the FIRST element of `blocks`. Add a test in `project_context_injection_test.dart`: a project with `.brainiac/description.md` = `Gestionale per palestre` and rules → the composed context starts with `PROJECT DESCRIPTION: Gestionale per palestre` and the rules block follows. Run the whole file; fix fixtures whose expectations changed ONLY because a pubspec description now appears (assert the new block, do not delete assertions).

- [ ] **Step 6: Panel.** `ProjectDescriptionPanel` = copy of `ProjectRulesPanel` structure: title «Descrizione del progetto», icon `Icons.short_text`, hint «Entra in ogni chat e run del progetto. Salvata in .brainiac/description.md.», badge «da pubspec.yaml / package.json» (orange) when `fromManifest`, `TextField(maxLength: ProjectDescriptionService.maxChars)`, Save → `service.save`. Widget test mirrors `project_rules_panel_test.dart`: seed pubspec description → badge visible, edit + Save → file written, badge gone.

- [ ] **Step 7: Screen.** `_subtitle`: first `final d = const ProjectDescriptionService().read(project.path).trim(); if (d.isNotEmpty) return d.split('\n').first;` then the existing fallbacks (drop the `project.description` branch — same source now). Panel `_pDescription = 'description'`, spec `('DESCRIZIONE', Icons.short_text, const Size(460, 360), () => ProjectDescriptionPanel(projectPath: project.path))`, menu item «Descrizione del progetto» FIRST in the context group (before «Regole del progetto»).

- [ ] **Step 8: Gates + commit**

```bash
git add lib/features/ai_assistant/services/project_description_service.dart lib/features/ai_assistant/widgets/project/project_description_panel.dart lib/features/dashboard/services/workspace_scanner.dart lib/features/ai_assistant/services/project_context.dart lib/features/dashboard/screens/project_detail_screen.dart test/features/ai_assistant/project_description_service_test.dart test/features/ai_assistant/project_description_panel_test.dart test/features/ai_assistant/project_context_injection_test.dart
git commit -m "feat(ai): project description is an editable field the assistant reads

It lived only in pubspec/package.json, had no editor after creation and
never reached the prompt. Now .brainiac/description.md (manifest as
fallback), its own panel, first block of the project context.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Proposals — model, store, diff, review UI

**Files:**
- Create: `lib/features/ai_assistant/research/context_field.dart`, `line_diff.dart`, `context_proposal.dart`, `context_field_store.dart`
- Create: `lib/features/ai_assistant/widgets/project/proposal_banner.dart`
- Modify: `project_rules_panel.dart`, `project_description_panel.dart`, `project_skills_panel.dart`, `widgets/project_plan_panel.dart`
- Test: `test/features/ai_assistant/line_diff_test.dart`, `context_proposal_test.dart`, `context_field_store_test.dart`, `proposal_banner_test.dart`

**Interfaces:**
- Consumes: `ProjectSourcesService` (Task 3), `ProjectDescriptionService` (Task 4), `ProjectRulesService`, `ProjectPlanService` + `PlanChecklist`, `ProjectSkillsService`.
- Produces:

```dart
// context_field.dart
enum ContextField { rules, description, plan, skill }
extension ContextFieldX on ContextField {
  String get wire;   // 'rules' | 'description' | 'plan' | 'skill'
  String get label;  // 'Regole' | 'Descrizione' | 'Piano' | 'Skill'
}
ContextField? contextFieldFromWire(String? s);

// line_diff.dart
enum DiffOp { same, added, removed }
class DiffLine { final DiffOp op; final String text; const DiffLine(this.op, this.text); }
List<DiffLine> lineDiff(String before, String after);

// context_proposal.dart
enum ProposalOrigin { research, agent }
class ContextProposal {
  final String id; final ContextField field; final String? skill; final ProposalOrigin origin;
  final String? focus; final DateTime createdAt; final String baseContent; final String content;
  final String rationale; final List<String> sourceIds;
  Map<String, dynamic> toJson(); factory ContextProposal.fromJson(Map<String, dynamic>);
}
String newProposalId(DateTime now);  // 'prop-<microsecondsSinceEpoch>'
class ProjectProposalsService {
  const ProjectProposalsService();
  Directory dir(String projectPath);                         // .brainiac/proposals
  List<ContextProposal> list(String projectPath);            // newest first, unreadable skipped
  List<ContextProposal> forField(String projectPath, ContextField field, {String? skill});
  bool save(String projectPath, ContextProposal p);          // <id>.json
  bool delete(String projectPath, String id);
}

// context_field_store.dart
class ContextFieldStore {
  const ContextFieldStore();
  String read(String projectPath, ContextField field, {String? skill});
  bool write(String projectPath, ContextField field, String content, {String? skill});
  bool changedSince(String projectPath, ContextProposal p);  // read(...).trim() != p.baseContent.trim()
  bool accept(String projectPath, ContextProposal p, {String? editedContent});  // write + delete proposal
  void discard(String projectPath, ContextProposal p);       // delete + sources.releaseProposal
}
```

- [ ] **Step 1: Failing tests**

`line_diff_test.dart`:

```dart
import 'package:brainiac_plus/features/ai_assistant/research/line_diff.dart';
import 'package:flutter_test/flutter_test.dart';

String show(List<DiffLine> d) => d.map((l) => '${switch (l.op) { DiffOp.same => ' ', DiffOp.added => '+', DiffOp.removed => '-' }}${l.text}').join('|');

void main() {
  test('identical → all same', () => expect(show(lineDiff('a\nb', 'a\nb')), ' a| b'));
  test('one line changed', () => expect(show(lineDiff('a\nb\nc', 'a\nB\nc')), ' a|-b|+B| c'));
  test('added at the end', () => expect(show(lineDiff('a', 'a\nb')), ' a|+b'));
  test('from empty', () => expect(show(lineDiff('', 'a')), '-|+a'));
  test('huge inputs fall back to remove-all/add-all', () {
    final a = List.generate(1000, (i) => 'a$i').join('\n');
    final b = List.generate(1000, (i) => 'b$i').join('\n');
    final d = lineDiff(a, b);
    expect(d.where((l) => l.op == DiffOp.removed), hasLength(1000));
    expect(d.where((l) => l.op == DiffOp.added), hasLength(1000));
  });
}
```

`context_field_store_test.dart` (temp dir): rules read/write via canonical file; description via `description.md`; plan: write `'- [ ] uno\n- [x] due'` → `ProjectPlanService().load` has 2 steps, `read` returns `toMarkdown()`; skill: write with `skill: 'deploy'` → `.brainiac/skills/deploy.md`; `accept` writes and deletes the proposal file; `accept(editedContent: 'X')` writes `X`; `changedSince` true after an external write; `discard` deletes the proposal and releases sources (seed one `searxng` source used only by it → gone).

`context_proposal_test.dart`: `toJson`/`fromJson` round-trip (all fields, `skill` null and set); `list` newest first by `createdAt`; a junk `.json` file is skipped; `forField(skill: 'a')` filters by skill.

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Implement**

`line_diff.dart`:

```dart
/// What happened to one line between two texts.
enum DiffOp { same, added, removed }

class DiffLine {
  final DiffOp op;
  final String text;
  const DiffLine(this.op, this.text);
}

/// Above this many cell comparisons the LCS table is not worth building:
/// a field that long is shown as fully replaced.
const _maxCells = 400000;

/// Line diff by longest common subsequence — the fields it compares are
/// a few hundred lines at most.
List<DiffLine> lineDiff(String before, String after) {
  final a = before.split('\n');
  final b = after.split('\n');
  if (a.length * b.length > _maxCells) {
    return [
      for (final l in a) DiffLine(DiffOp.removed, l),
      for (final l in b) DiffLine(DiffOp.added, l),
    ];
  }
  final lcs = List.generate(a.length + 1, (_) => List<int>.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final out = <DiffLine>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      out.add(DiffLine(DiffOp.same, a[i]));
      i++;
      j++;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      out.add(DiffLine(DiffOp.removed, a[i++]));
    } else {
      out.add(DiffLine(DiffOp.added, b[j++]));
    }
  }
  while (i < a.length) {
    out.add(DiffLine(DiffOp.removed, a[i++]));
  }
  while (j < b.length) {
    out.add(DiffLine(DiffOp.added, b[j++]));
  }
  return out;
}
```

`ContextFieldStore.read`: rules → `const ProjectRulesService().resolve(p).content`; description → `const ProjectDescriptionService().read(p)`; plan → `const ProjectPlanService().load(p)?.toMarkdown() ?? ''`; skill → `const ProjectSkillsService().readSkill(p, skill!) ?? ''`. `write`: rules → `ProjectRulesService().save`; description → `ProjectDescriptionService().save`; plan → parse with `PlanChecklist.parse(content)`, refuse (return false) when it has no steps, else `ProjectPlanService().save` in try/catch; skill → `ProjectSkillsService().save(...) == SkillSaveOutcome.saved`. `accept` returns false (proposal kept) when the write fails.

Proposal JSON keys: `id, field (wire), skill, origin (name), focus, createdAt (ISO), baseContent, content, rationale, sourceIds`.

- [ ] **Step 4: Run → PASS.**

- [ ] **Step 5: Widget test** `proposal_banner_test.dart`: seed `.brainiac/rules.md` = `'- a'` and a proposal (rules, content `'- a\n- b'`, rationale `'Aggiunge b [1]'`, one source `https://s.dev`); pump `ProposalBanner(projectPath, field: ContextField.rules, onChanged: () => changed++)`; expect text containing `Proposta`, `1 fonte`, `da ricerca`; tap `Key('proposal-review')` → dialog shows `+- b` row (find `Text('- b')` inside a widget keyed `Key('diff-added')`), the rationale, `s.dev`; tap `Key('proposal-accept')` → rules file is `'- a\n- b'`, proposal file gone, `changed == 1`. Second test: external edit after proposal → dialog shows `Key('proposal-stale-warning')`. Third: `Key('proposal-discard')` → proposal gone, file untouched.

- [ ] **Step 6: Implement `proposal_banner.dart`**:
  - `ProposalBanner extends StatefulWidget { projectPath, field, String? skill, VoidCallback? onChanged, void Function(ContextProposal p)? onEdit, ProjectProposalsService proposals = const ..., ContextFieldStore store = const ... }`. Re-reads `forField` in `initState` and `didUpdateWidget` (the parent passes a changing `key` to force reload after a research). Renders nothing when there is no proposal. Otherwise a `Container` (orange tint, `AppColors.systemOrange`) with: `Icons.auto_awesome`, text `Proposta · N fonti · da ricerca|dall'agente · dd/MM` (`1 fonte` singular), `+K altre` when more, buttons `Rivedi` (`Key('proposal-review')`).
  - `showProposalReview(context, …)` → `AlertDialog` (max width 720): stale warning row when `store.changedSince` (`Key('proposal-stale-warning')`, text «Il campo è cambiato dopo la proposta: il confronto è con il testo attuale»); diff = `lineDiff(store.read(...), p.content)` in a scrollable monospace list, `same` lines grey, `added` green bg (`Key('diff-added')` on each added row), `removed` red bg; runs of >3 unchanged lines collapsed to `… N righe invariate`; «Motivazione» = `p.rationale`; «Fonti» = `ProjectSourcesService().list` filtered by `p.sourceIds`, numbered `[1] title — host` (tap → `launchUrl`); actions `Scarta` (`Key('proposal-discard')`), `Modifica` (`Key('proposal-edit')`, only when `onEdit != null`), `Accetta` (`Key('proposal-accept')`). Accept failure → `SnackBar('Non sono riuscito a scrivere il campo')` and keep the proposal.
- [ ] **Step 7: Wire into panels**
  - Rules + Description panels: `ProposalBanner` under the hint text, `onChanged` → reload controller text from the service; `onEdit: (p) { _controller.text = p.content; _pending = p; }`; in `_save`, when `_pending != null` call `const ProjectProposalsService().delete(path, _pending!.id)` after a successful save and clear `_pending`.
  - Plan panel (`widgets/project_plan_panel.dart`): banner at the top, `onChanged` → reload plan; no `onEdit`.
  - Skills panel: in list view, for each skill a small `Icons.auto_awesome` chip when `forField(skill: name)` is non-empty, opening the review; at the top, banners for proposals whose skill does not exist yet («Nuova skill proposta: <name>»).
- [ ] **Step 8: Gates + FULL suite + commit**

Run: `flutter test test/features/ai_assistant/line_diff_test.dart test/features/ai_assistant/context_proposal_test.dart test/features/ai_assistant/context_field_store_test.dart test/features/ai_assistant/proposal_banner_test.dart test/features/ai_assistant/project_rules_panel_test.dart test/features/ai_assistant/project_plan_panel_test.dart test/features/ai_assistant/project_skills_panel_test.dart`, then `dart format lib test && flutter analyze && flutter test`.

```bash
git add lib/features/ai_assistant/research/context_field.dart lib/features/ai_assistant/research/line_diff.dart lib/features/ai_assistant/research/context_proposal.dart lib/features/ai_assistant/research/context_field_store.dart lib/features/ai_assistant/widgets/project/ lib/features/ai_assistant/widgets/project_plan_panel.dart test/features/ai_assistant/line_diff_test.dart test/features/ai_assistant/context_proposal_test.dart test/features/ai_assistant/context_field_store_test.dart test/features/ai_assistant/proposal_banner_test.dart
git commit -m "feat(ai): context proposals with diff, sources and accept/edit/discard

Changes to rules, description, plan and skills must reach the user as a
proposal, never as a silent write. Proposals live in .brainiac/proposals/,
the panels show a banner and a review with line diff, rationale and the
cited sources; a field edited after the proposal is flagged.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Research pipeline (pure)

**Files:**
- Create: `lib/features/ai_assistant/research/research_prompts.dart`, `research_pipeline.dart`
- Test: `test/features/ai_assistant/research_prompts_test.dart`, `research_pipeline_test.dart`

**Interfaces:**
- Consumes: `ContextField`, `ContextProposal`, `ProjectProposalsService`, `ContextFieldStore`, `ProjectSourcesService` + `SourceDraft`, `SearchResult`, `ReadablePage`, `PlanChecklist`, `ProjectDescriptionService`, `projectStackBlock` (from `project_context.dart`), `CancellationSignal` + `AgentRunCancelled` (from `services/agentic_runner.dart`).
- Produces:

```dart
// research_prompts.dart
class ResearchQuestions { final List<String> questions; final List<String> queries; const ResearchQuestions(this.questions, this.queries); }
class ComposedProposal { final String content; final String rationale; const ComposedProposal(this.content, this.rationale); }
class SourceNote { final String url; final String title; final String provider; final String note; const SourceNote({required this.url, required this.title, required this.provider, required this.note}); }
String questionsPrompt({required ContextField field, String? skill, required String current, required String description, required String stack, String? focus});
ResearchQuestions? parseQuestions(String reply);
String notePrompt({required List<String> questions, required ReadablePage page});
String? parseNote(String reply);                      // null = irrelevant
String composePrompt({required ContextField field, String? skill, required String current, required String description, String? focus, required List<SourceNote> notes});
ComposedProposal? parseComposed(String reply);
String? normalizeForField(ContextField field, String proposed, String base);  // null = unusable
String? keepDoneSteps(String base, String proposed);  // plan rule

// research_pipeline.dart
typedef ResearchLlm = Future<String> Function(String prompt, {required double temperature, required int maxTokens, CancellationSignal? signal});
typedef ResearchSearch = Future<List<SearchResult>> Function(String query);
typedef ResearchFetch = Future<ReadablePage> Function(String url);
abstract class NotebookResearch {
  Future<List<SourceNote>> gather({required String projectPath, required List<String> questions, required String firstQuery, required bool deep, void Function(String message)? onStatus});
}
class ResearchRequest { final String projectPath; final ContextField field; final String? skill; final String? focus; final bool useNotebook; final bool deep; const ResearchRequest({...}); }
enum ResearchStage { questions, searching, reading, notebook, composing, done }
class ResearchProgress { final ResearchStage stage; final int done; final int total; final String message; }
enum ResearchOutcomeKind { proposed, noSources, nothingToChange, cancelled, modelUnavailable, timedOut, failed }
class ResearchOutcome { final ResearchOutcomeKind kind; final ContextProposal? proposal; final String message; final List<String> warnings; }
class ResearchPipeline {
  static const maxQueries = 4, maxSources = 6, maxPageChars = 6000, fetchParallel = 3;
  static const totalCeiling = Duration(minutes: 15);
  ResearchPipeline({required ResearchLlm llm, required ResearchSearch search, required ResearchFetch fetch, NotebookResearch? notebook, ProjectProposalsService proposals = const ProjectProposalsService(), ProjectSourcesService sources = const ProjectSourcesService(), ContextFieldStore store = const ContextFieldStore(), DateTime Function()? now});
  Future<ResearchOutcome> run(ResearchRequest r, {void Function(ResearchProgress p)? onProgress, CancellationSignal? signal});
}
```

- [ ] **Step 1: Failing tests for the prompts module** (`research_prompts_test.dart`):

```dart
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_prompts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseQuestions', () {
    test('reads fenced json and caps the lists', () {
      final q = parseQuestions('Ecco:\n```json\n{"questions": ["a","b","c","d"], '
          '"queries": ["q1","q2","q3","q4","q5"]}\n```');
      expect(q!.questions, ['a', 'b', 'c']);
      expect(q.queries, ['q1', 'q2', 'q3', 'q4']);
    });
    test('junk → null', () => expect(parseQuestions('no idea'), isNull));
    test('empty queries → null', () => expect(parseQuestions('{"questions": ["a"], "queries": []}'), isNull));
  });

  group('parseNote', () {
    test('IRRILEVANTE → null', () => expect(parseNote('IRRILEVANTE'), isNull));
    test('IRRELEVANT → null', () => expect(parseNote('  irrelevant.'), isNull));
    test('keeps bullets, capped', () {
      expect(parseNote('- uno\n- due'), '- uno\n- due');
      expect(parseNote('x' * 2000)!.length, 800);
    });
  });

  group('parseComposed', () {
    test('content block + rationale', () {
      final c = parseComposed('```content\n- usa Riverpod\n- niente setState\n```\n'
          'MOTIVAZIONE:\n- Riverpod è lo standard [1]');
      expect(c!.content, '- usa Riverpod\n- niente setState');
      expect(c.rationale, '- Riverpod è lo standard [1]');
    });
    test('an unlabelled fence is accepted', () {
      expect(parseComposed('```\nnew\n```\nMOTIVAZIONE: perché [2]')!.content, 'new');
    });
    test('no fence → null', () => expect(parseComposed('solo testo'), isNull));
  });

  group('field rules', () {
    test('plan keeps done steps that the proposal dropped', () {
      const base = '# Piano\n\n- [x] Setup\n- [ ] Login';
      const proposed = '- [ ] Login con OAuth\n- [ ] Test';
      final out = keepDoneSteps(base, proposed)!;
      expect(out, contains('- [x] Setup'));
      expect(out.indexOf('Setup'), lessThan(out.indexOf('Login con OAuth')));
    });
    test('plan without steps is unusable', () => expect(normalizeForField(ContextField.plan, 'testo', ''), isNull));
    test('description is capped at 1200', () => expect(normalizeForField(ContextField.description, 'd' * 1500, '')!.length, 1200));
    test('skill needs a first line', () => expect(normalizeForField(ContextField.skill, '\n\n', ''), isNull));
  });

  test('prompts carry the field, current content and focus', () {
    final p = questionsPrompt(field: ContextField.rules, current: '- usa Riverpod',
        description: 'App Flutter', stack: 'PROJECT STACK: Flutter', focus: 'sicurezza');
    expect(p, contains('- usa Riverpod'));
    expect(p, contains('sicurezza'));
    expect(p, contains('"queries"'));
    final c = composePrompt(field: ContextField.plan, current: '- [ ] a', description: '',
        notes: const [SourceNote(url: 'https://s.dev', title: 'S', provider: 'searxng', note: '- fatto')]);
    expect(c, contains('[1] S (https://s.dev)'));
    expect(c, contains('```content'));
  });
}
```

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Implement `research_prompts.dart`.** Prompt texts (English instructions; the produced content in the language of the current content, Italian if empty):

```dart
String _fieldGuide(ContextField field, String? skill) => switch (field) {
  ContextField.rules => 'the project RULES: short imperative conventions the assistant must follow in every task (stack choices, style, safety, commands). Bullets.',
  ContextField.description => 'the project DESCRIPTION: what the project is, for whom, its main features and stack. One or two short paragraphs, at most 1200 characters.',
  ContextField.plan => 'the project PLAN: a Markdown checklist, one step per line as "- [ ] step", done steps as "- [x] step". Keep every done step.',
  ContextField.skill => 'the project SKILL "${skill ?? ''}": a reusable playbook. FIRST LINE = one-line summary; then numbered steps with exact commands.',
};

String questionsPrompt({required ContextField field, String? skill, required String current, required String description, required String stack, String? focus}) => '''
You help improve ${_fieldGuide(field, skill)}
Decide what to look up on the web to make it more accurate and complete.

PROJECT DESCRIPTION:
${description.isEmpty ? '(none)' : description}

$stack

CURRENT CONTENT:
${current.trim().isEmpty ? '(empty)' : current}
${focus == null || focus.trim().isEmpty ? '' : '\nTHE USER WANTS TO FOCUS ON: ${focus.trim()}\n'}
Reply with ONLY a JSON object:
{"questions": ["up to 3 precise questions the sources must answer"], "queries": ["up to 4 web search queries, in English, specific (names, versions)"]}''';
```

`notePrompt`: «From the page below extract ONLY what answers these questions, as at most 5 short bullets with concrete facts (versions, commands, names). If nothing answers them, reply exactly IRRILEVANTE.» + numbered questions + `PAGE: title (url)` + text cut at `ResearchPipeline.maxPageChars`.

`composePrompt`: guide + description + focus + CURRENT CONTENT + `NOTES:` with `[n] title (url)\n<note>` per note + rules: «Write the COMPLETE new content, improving the current one with what the notes support. Do not invent facts the notes do not support. Keep what is still right. Write in the same language as the current content (Italian if empty). Do NOT put citation markers in the content.» + output format:

```
```content
<the complete new content>
```
MOTIVAZIONE:
- <what changed and why, citing notes as [n]>
```

Parsers: `parseQuestions` strips fences, takes the substring from the first `{` to the last `}`, `jsonDecode`, keeps non-empty trimmed strings, caps 3/4, null when `queries` empty. `parseNote`: trim; null when empty or when it matches `^(irrilevante|irrelevant)\b` case-insensitive; cap 800. `parseComposed`: regex ``` ```(?:content)?\s*\n([\s\S]*?)\n``` ``` first match = content (trimmed); rationale = text after `MOTIVAZIONE:` or `RATIONALE:` (trimmed), `''` when absent; null when no fence or empty content. `normalizeForField`: plan → `keepDoneSteps(base, proposed)`; description → trim, cap 1200; skill → null when first non-empty line missing; rules → trimmed, null when empty. `keepDoneSteps`: parse both with `PlanChecklist.parse`; null when proposed has no steps; missing done = base steps with `done` whose text is not among proposed step texts; result `PlanChecklist(goal: proposed.goal ?? base.goal, steps: [...missing, ...proposed.steps]).toMarkdown()`.

- [ ] **Step 4: Run → PASS.**

- [ ] **Step 5: Failing pipeline tests** (`research_pipeline_test.dart`) with fakes. A fake LLM dispatches on the prompt text:

```dart
String fakeLlm(String prompt) {
  if (prompt.contains('"queries"')) return '{"questions": ["Quale state management?"], "queries": ["flutter state management 2026"]}';
  if (prompt.contains('IRRILEVANTE')) return prompt.contains('junk.dev') ? 'IRRILEVANTE' : '- Riverpod 3 è stabile';
  return '```content\n- Usa Riverpod 3\n```\nMOTIVAZIONE:\n- Riverpod 3 è stabile [1]';
}
```

Cases (temp project dir with `.brainiac/rules.md` = `- Usa Provider`):
1. Happy path: search returns `riverpod.dev` and `junk.dev`; fetch returns pages; outcome `proposed`; proposal content `- Usa Riverpod 3`, `baseContent` `- Usa Provider`, `sourceIds` length 1 (junk dropped); `sources.json` has `riverpod.dev` with `usedBy` = proposal id and excerpt `- Riverpod 3 è stabile`; progress stages seen in order `questions, searching, reading, composing, done`.
2. All pages irrelevant → `noSources`, no proposal file.
3. Composer returns the current content → `nothingToChange`, no proposal, no sources written.
4. Questions reply junk → falls back to one query = focus (when given) and still proposes.
5. Fetch throws for one URL → it is skipped, the other is used.
6. A `NotebookResearch` fake returning one `SourceNote(provider: 'notebooklm')` with `useNotebook: true` → note included without an LLM note call, `ResearchStage.notebook` reported; a fake that throws → outcome still `proposed`, `warnings` contains `NotebookLM`.
7. Signal cancelled before composing → `cancelled`, no proposal.
8. LLM throws `OllamaException` on the first call → `modelUnavailable`.
9. Clock past the 15-minute ceiling between steps (inject `now`) → `timedOut`.

- [ ] **Step 6: Run → FAIL.**

- [ ] **Step 7: Implement `ResearchPipeline.run`**:

```
1 questions: current = store.read(field, skill); description = ProjectDescriptionService().read; stack = projectStackBlock(path).
  reply = llm(questionsPrompt(...), temperature 0.2, maxTokens 600) → parseQuestions; fallback ResearchQuestions(const [], [focus ?? '<project folder name> ${field.label}']).
2 searching: for each query (≤4): results = await search(q) (errors → []); progress done/total.
  pick: round-robin over the per-query lists, dedupe by url, up to maxSources.
  reading: fetch in batches of fetchParallel (Future.wait); failures skipped; page text cut to maxPageChars.
  notebook (if r.useNotebook && notebook != null): try gather(...) → notebookNotes; catch → warnings.add('NotebookLM non disponibile: <e>').
3 notes: for each page: reply = llm(notePrompt(...), 0.1, 400) → parseNote → SourceNote(provider from the SearchResult). progress reading done/total.
  notes = webNotes + notebookNotes; empty → noSources.
4 composing: reply = llm(composePrompt(...), 0.3, 3000) → parseComposed → normalizeForField(field, content, current).
  null → failed('Il modello non ha restituito un contenuto valido').
  normalized.trim() == current.trim() → nothingToChange.
5 save: id = newProposalId(now()); stored = sources.addAll(path, notes→SourceDraft(url,title,provider,excerpt: note), usedBy: id);
  proposals.save(ContextProposal(... sourceIds: stored.map(id), baseContent: current, content: normalized, rationale, origin research, focus))
  → proposed.
Between steps: if signal?.isCancelled → cancelled; if now() - start - notebookTime > totalCeiling → timedOut,
  where notebookTime = time spent inside notebook.gather (Google's research has its own 8-minute cap in Task 9).
Exceptions: AgentRunCancelled → cancelled; OllamaCancelledException → cancelled; OllamaException → modelUnavailable; TimeoutException → timedOut; other → failed with message.
```

Italian outcome messages: `proposed` «Proposta pronta: N fonti», `noSources` «Nessuna fonte utile trovata», `nothingToChange` «Le fonti confermano il contenuto attuale: niente da cambiare», `cancelled` «Ricerca annullata», `modelUnavailable` «Il modello locale non risponde», `timedOut` «Ricerca interrotta: oltre 15 minuti».

- [ ] **Step 8: Run → PASS; gates; commit**

```bash
git add lib/features/ai_assistant/research/research_prompts.dart lib/features/ai_assistant/research/research_pipeline.dart test/features/ai_assistant/research_prompts_test.dart test/features/ai_assistant/research_pipeline_test.dart
git commit -m "feat(ai): research pipeline — questions, sources, notes, cited proposal

An app-driven pipeline keeps the local model on short, single-purpose
calls: plan the questions, read pages the search found (and NotebookLM
answers when linked), note each source, then write the complete new
field from the notes only. Plan done-steps always survive.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: Research controller and «Approfondisci» UI

**Files:**
- Create: `lib/features/ai_assistant/research/research_controller.dart`
- Create: `lib/features/ai_assistant/widgets/project/research_button.dart`
- Modify: rules, description, skills (per skill row + new-skill), plan panels
- Test: `test/features/ai_assistant/research_controller_test.dart`, `research_button_test.dart`

**Interfaces:**
- Consumes: `ResearchPipeline` and types (Task 6), `inferenceGateProvider`, `llmClientProvider` (`OllamaService.chat(messages, temperature:, maxTokens:, cancelToken:)`), `extendedSettingsProvider`, `WebSearchService`, `fetchReadable`, `CancellationSignal`.
- Produces:

```dart
class ResearchState {
  final ResearchRequest? request;      // running or last
  final ResearchProgress? progress;    // non-null while running
  final ResearchOutcome? outcome;      // non-null once finished
  final int generation;                // bumps on every finish (panels key their banner on it)
  bool get running;
  bool isFor(String projectPath, ContextField field, {String? skill});
}
typedef PipelineFactory = ResearchPipeline Function(Ref ref, ResearchRequest r);
final researchPipelineFactoryProvider = Provider<PipelineFactory>(...);   // test seam
final researchControllerProvider = StateNotifierProvider<ResearchController, ResearchState>(...);
class ResearchController extends StateNotifier<ResearchState> {
  /// null = started; otherwise the Italian reason it did not start.
  String? start(ResearchRequest r);
  void cancel();
  void dismiss();   // clears a finished outcome
}
```

- [ ] **Step 1: Failing controller tests** with `ProviderContainer(overrides: [researchPipelineFactoryProvider.overrideWithValue((ref, r) => fakePipeline)])` where the fake pipeline is a `ResearchPipeline` built on fake llm/search/fetch (reuse Task 6's fakes): `start` returns null and `running` becomes true then false with `outcome.kind == proposed` and `generation == 1`; a second `start` while running returns `'C'è già una ricerca in corso su <folder name>'`; `cancel` during a slow fake LLM ends with `cancelled`.

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Implement.** Default factory:

```dart
ResearchPipeline defaultPipeline(Ref ref, ResearchRequest r) {
  final gate = ref.read(inferenceGateProvider);
  final ollama = ref.read(llmClientProvider);
  final endpoint = ref.read(extendedSettingsProvider).researchSearxngEndpoint;
  return ResearchPipeline(
    llm: (prompt, {required temperature, required maxTokens, signal}) async {
      final token = CancelToken();
      signal?.onCancel(() => token.cancel('cancelled'));
      final timer = Timer(const Duration(seconds: 120), () => token.cancel('timeout'));
      gate.enter();
      try {
        return await ollama.chat([ChatMessage.user(prompt)], temperature: temperature, maxTokens: maxTokens, cancelToken: token);
      } finally {
        gate.leave();
        timer.cancel();
      }
    },
    search: (q) => WebSearchService(searxngEndpoint: endpoint).search(q),
    fetch: (url) => fetchReadable(url),
    notebook: null, // Task 9
  );
}
```

`start`: refuse when running; create a `CancellationSignal` (from `agentic_runner.dart`); set state running; run the pipeline unawaited with `onProgress` updating state; on completion set `outcome`, `progress = null`, `generation + 1`, and — unless cancelled — show `scaffoldMessengerKey.currentState?.showSnackBar(SnackBar(content: Text('Approfondisci ${r.field.label}: ${outcome.message}')))` (`scaffoldMessengerKey` from `lib/core/services/notification_service.dart`; the user may have closed the panel). `ResearchState.isFor` compares path, field, skill of `request`.

Check the exact `CancellationSignal` API in `agentic_runner.dart` (`cancel()`, `isCancelled`, `onCancel`) and `CancelToken` import (`package:dio/dio.dart`).

- [ ] **Step 4: Run → PASS.**

- [ ] **Step 5: Widget test** `research_button_test.dart` (override the factory with a fake pipeline): pump `ResearchButton(projectPath, field: ContextField.rules)` inside `ProviderScope`; tap `Key('research-open')` → dialog with `Key('research-focus')`; type `sicurezza`, tap `Key('research-start')` → `ResearchStatusLine` shows the progress text, then the outcome text `Proposta pronta: 1 fonte`; tap `Key('research-dismiss')` → line gone. With the project NOT linked to NotebookLM the checkboxes `Key('research-use-notebook')` are absent (Task 9 adds them).

- [ ] **Step 6: Implement `research_button.dart`**:
  - `ResearchButton extends ConsumerWidget { projectPath, field, String? skill, bool compact = false }` → `TextButton.icon(key: Key('research-open'), icon: Icon(Icons.travel_explore, size: 16), label: Text('Approfondisci'))`, disabled with tooltip «C'è già una ricerca in corso» when another research runs.
  - `showResearchDialog` → `AlertDialog` «Approfondisci <label>»: explanation «Cerco sul web, leggo le fonti e ti propongo una versione migliorata, con le fonti citate. Niente cambia finché non accetti.», `TextField(key: Key('research-focus'), hint: 'Su cosa concentrarmi? (facoltativo)')`, a `Column` slot for NotebookLM options (Task 9), actions Annulla / `FilledButton(key: Key('research-start'), 'Avvia')`. On start: `ref.read(researchControllerProvider.notifier).start(...)`; non-null result → `SnackBar`.
  - `ResearchStatusLine extends ConsumerWidget { projectPath, field, String? skill }`: when `state.isFor(...)`: running → `LinearProgressIndicator` (value done/total when total>0) + text «Domande…», «Cerco 2/4», «Leggo 3/6», «NotebookLM…», «Scrivo la proposta…» + `IconButton(Icons.stop)` cancel; finished → outcome message (+ warnings in small orange text) + `IconButton(key: Key('research-dismiss'), Icons.close)`.
- [ ] **Step 7: Wire into panels.** Rules/Description: `ResearchButton` in the header row before the badge; `ResearchStatusLine` under the hint; wrap `ProposalBanner` with `KeyedSubtree(key: ValueKey(ref.watch(researchControllerProvider).generation))` — convert the two panels to `ConsumerStatefulWidget`. Plan panel: same. Skills panel: `ResearchButton(compact: true, skill: name)` per skill row, and in the new-skill editor a button «Approfondisci» enabled once a name is typed (field skill with that slug).
- [ ] **Step 8: Gates + commit**

Run: the two new tests + the four panel tests, `dart format lib test && flutter analyze`.

```bash
git add lib/features/ai_assistant/research/research_controller.dart lib/features/ai_assistant/widgets/project/ lib/features/ai_assistant/widgets/project_plan_panel.dart test/features/ai_assistant/research_controller_test.dart test/features/ai_assistant/research_button_test.dart
git commit -m "feat(ai): «Approfondisci» on rules, description, skills and plan

One research at a time for the whole app, foreground on the inference
gate so background agents wait; progress and outcome in the panel, the
proposal banner refreshes when it finishes.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: `propose_update` and write bans on context files

**Files:**
- Modify: `lib/features/ai_assistant/models/agent_tool_call.dart` (enum, fields, `typeFromName`)
- Modify: `lib/features/ai_assistant/services/tool_call_parser.dart` (`_nativeStrict`, `_fromJson`, `_fieldsFrom`, `renderBlock`)
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart` (schema after `remember`)
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (dispatch + `_proposeUpdate`)
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`capabilityOf`, `contextPaths`, deny message)
- Modify: exhaustive switches: `tool_result_format.dart` (`'propone'`), `graph_recorder.dart`, `ai_chat_controller.dart` (2 switches ~2511, ~2653), `agentic_runner.dart` (`_updateGate` + block-format tool list + rule line), `background_agent_queue.dart` (`isChangingTool` includes it)
- Test: `test/features/ai_assistant/propose_update_tool_test.dart`, extend `execution_policy` tests (find with `ls test/features/ai_assistant | grep -i policy`)

**Interfaces:**
- Consumes: `ContextField`/`contextFieldFromWire`, `ContextProposal`, `ProjectProposalsService`, `ContextFieldStore`, `ProjectSourcesService`, `ProjectSkillsService.slugify`.
- Produces: `ToolType.proposeUpdate` (wire `propose_update`); `AgentToolCall.contextField` (JSON `field`), `AgentToolCall.reason` (JSON `reason`), `AgentToolCall.sources` (JSON `sources`: a string, or a list joined by `\n`); skill name rides in `taskName` (JSON `name`); content in `content`. `ExecutionPolicy.contextPaths` (const list).

- [ ] **Step 1: Failing tests** (`propose_update_tool_test.dart`, modelled on `remember_tool_test.dart`):

```dart
  test('first-class tool: enum, name, schema; done stays last', () {
    expect(AgentToolCall.typeFromName('propose_update'), ToolType.proposeUpdate);
    expect(AgentToolSchemas.names, contains('propose_update'));
    expect(AgentToolSchemas.names.last, 'done');
  });

  test('native args map to fields, a sources list is joined', () {
    final calls = ToolCallParser().parseNative([
      NativeToolCall(id: '1', name: 'propose_update', arguments:
        '{"field": "skill", "name": "deploy", "reason": "serve", "sources": ["https://a.dev", "https://b.dev"], "content": "Deploy\\n1. x"}'),
    ]);
    final c = calls.single;
    expect(c.contextField, 'skill');
    expect(c.taskName, 'deploy');
    expect(c.reason, 'serve');
    expect(c.sources, 'https://a.dev\nhttps://b.dev');
    expect(c.content, 'Deploy\n1. x');
  });
```

(check `NativeToolCall`'s constructor in `ollama_service.dart:908` and adapt the named params.)

Executor group (temp workspace with `.brainiac/rules.md` = `- a`):
- `field: rules, content: '- a\n- b', reason: 'r', sources: 'https://s.dev junk'` → `ok`, output mentions `Regole`; one proposal with `origin == agent`, `baseContent == '- a'`; `sources.json` has `https://s.dev` provider `agent`, title `s.dev`; `junk` ignored.
- same content as current → `ok == false`, output contains `same`.
- unknown field → `ok == false`; `skill` without `name` → `ok == false`; empty content → `ok == false`.
- the rules file is unchanged after the call.

Policy tests: `ExecutionPolicy.forProject('/p', attended: true).check(AgentToolCall(tool: ToolType.writeFile, path: '.brainiac/rules.md', content: 'x'), workspaceRoot: '/p')` → denied with reason containing `propose_update`; same for `.brainiac/skills/deploy.md` and `.brainiac/plan.md`; `.brainiac/memory.md` → allowed.

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Implement.**
  - Model: `proposeUpdate` enum value (doc comment «Propose a change to rules, description, plan or a skill; the user reviews it»), three new nullable `String` fields + constructor params, `case 'propose_update': return ToolType.proposeUpdate;`.
  - Parser: in `_nativeStrict` and `_fromJson` add `contextField: decoded['field']?.toString(), reason: decoded['reason']?.toString(), sources: _joinSources(decoded['sources']),` where `static String? _joinSources(Object? v) => v is List ? v.map((e) => '$e').join('\n') : v?.toString();`; in `_fieldsFrom` add `contextField: _field(raw, 'field'), reason: _field(raw, 'reason'), sources: _field(raw, 'sources'), taskName: _field(raw, 'name'),`; in `renderBlock` add `'field': call.contextField, 'reason': call.reason, 'sources': call.sources,` before `content`.
  - Schema (after `remember`):

```dart
    _tool(
      'propose_update',
      'Propose a change to this project\'s rules, description, plan or one '
          'of its skills. The user reviews it as a diff and decides — you '
          'never edit those files directly. Call it when your work reveals a '
          'convention, decision, version or risk that belongs there, and cite '
          'the pages you read.',
      {
        'field': _string('One of: rules, description, plan, skill.'),
        'name': _string('skill only: the skill name.'),
        'reason': _string('Why, in one or two sentences.'),
        'sources': _string('URLs that support it, one per line.'),
        'content': _string('The COMPLETE new content of the field, not a fragment. Last field.'),
      },
      required: ['field', 'reason', 'content'],
    ),
```

  - Executor `_proposeUpdate(call)`: `field = contextFieldFromWire(call.contextField)` (null → error listing the four values); `skill = field == skill ? ProjectSkillsService.slugify(call.taskName ?? '') : null` (empty → error); `content` empty → error; `base = const ContextFieldStore().read(workspaceRoot, field, skill: skill)`; same trimmed → `ok: false, 'Nothing to propose: the content is the same as the current one.'`; `normalizeForField(field, content, base)` null → error «not usable for <field>»; urls = `call.sources` split on whitespace/commas, keep `http(s)`; `id = newProposalId(DateTime.now())`; sources `addAll(provider: 'agent', title: host, usedBy: id)`; save proposal `origin: agent, rationale: call.reason`; output `'Proposal saved for ${field.label}: the user will review it in the ${field.label} panel.'`. In `readOnly` (Plan mode) treat it like `remember` (check how `remember` behaves under `readOnly` and mirror it).
  - Policy: `static const contextPaths = ['.brainiac/rules.md', '.brainiac/description.md', '.brainiac/plan.md', '.brainiac/skills', '.brainiac/proposals', '.brainiac/sources.json', '.brainiac/research.json'];` appended to `alwaysForbidden` via `...contextPaths`; in `check`, when the matching forbidden path ends with one of `contextPaths`, deny with `'Questo file è contesto del progetto ($target): non si scrive direttamente. Proponi la modifica con propose_update.'`. `capabilityOf`: `ToolType.proposeUpdate => CapabilityClass.bookkeeping`.
  - Switches: add `case ToolType.proposeUpdate:` next to `remember` in each (same no-op branch); `tool_result_format.dart` verb `'propone'`; `isChangingTool` include it.
  - Runner prompt (block format list after `remember`): ```` ```tool\n{"tool": "propose_update", "field": "rules", "reason": "why", "sources": "https://…", "content": "the complete new rules"}\n``` ````; rules list: «- If your work reveals something that belongs in the project's rules, description, plan or a skill, propose it with `propose_update` (complete new content + the URLs you read). Never write those files directly.»
- [ ] **Step 4: Run → PASS** (`propose_update_tool_test.dart`, `remember_tool_test.dart`, policy tests, `agentic_runner_test.dart`, `tool_call_parser` tests: `ls test/features/ai_assistant | grep -i parser`).
- [ ] **Step 5: Gates + FULL suite + commit**

`dart format lib test && flutter analyze && flutter test`

```bash
git add lib/features/ai_assistant test/features/ai_assistant/propose_update_tool_test.dart
git commit -m "feat(ai): propose_update — the agent proposes context changes, never writes them

With proposals in place the agent could still rewrite rules.md or a skill
behind the user's back via write_file. Context files are now forbidden
paths whose refusal points at propose_update, which saves a reviewed
proposal with the URLs the agent read.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: NotebookLM — client, link, shared libraries, pipeline source

**Files:**
- Create: `lib/features/ai_assistant/research/notebooklm_client.dart`, `project_research_link.dart`, `notebooklm_research.dart`
- Create: `lib/features/settings/widgets/ai/research_section.dart`
- Modify: `lib/features/settings/models/extended_settings.dart` (`researchSharedNotebooks`)
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart` (section «Ricerca» after «Server MCP»)
- Modify: `project_sources_panel.dart` (NotebookLM section), `research_button.dart` (checkboxes), `research_controller.dart` (pass `NotebookLmResearch`)
- Test: `test/features/ai_assistant/notebooklm_client_test.dart`, `project_research_link_test.dart`, `notebooklm_research_test.dart`, `research_section_test.dart`

**Interfaces:**
- Consumes: `resolveMcpLaunch` (`lib/features/ai_assistant/mcp/mcp_launch_path.dart`), `NotebookResearch`/`SourceNote` (Task 6), `ProjectSourcesService` (Task 3).
- Produces:

```dart
typedef NlmRun = Future<ProcessResult> Function(List<String> args, Duration timeout);
enum NlmFailure { missing, authExpired, failed }
class NlmException implements Exception { final NlmFailure failure; final String message; }
class NlmNotebook { final String id; final String title; final int sourceCount; }
class NlmReference { final String sourceId; final int number; final String citedText; }
class NlmAnswer { final String answer; final List<NlmReference> references; }
class NlmSource { final String id; final String title; final String? url; }
class NotebookLmClient {
  NotebookLmClient({NlmRun? run});
  Future<List<NlmNotebook>> listNotebooks();
  Future<NlmNotebook> createNotebook(String title);
  Future<NlmAnswer> query(String notebookId, String question);
  Future<void> research(String notebookId, String query, {required bool deep});
  Future<void> addUrls(String notebookId, List<String> urls);
  Future<List<NlmSource>> sources(String notebookId);
  static String notebookUrl(String id);  // https://notebooklm.google.com/notebook/<id>
}
class ResearchLink { final String notebookId; final String notebookTitle; }
class ProjectResearchLinkService { const ProjectResearchLinkService(); ResearchLink? read(String p); bool save(String p, ResearchLink l); bool clear(String p); }
class NotebookLmResearch implements NotebookResearch {
  NotebookLmResearch({required NotebookLmClient client, required List<String> sharedNotebookIds, ProjectResearchLinkService links = const ProjectResearchLinkService()});
}
ExtendedAppSettings.researchSharedNotebooks  // List<String>, default const []
```

- [ ] **Step 1: Capture the real CLI shapes** (read-only on the user's account). Run and save outputs as test fixtures under `test/fixtures/nlm/`:
  - `nlm notebook list --help`, `nlm notebook create --help`, `nlm source list --help`, `nlm research status --help` (find the `--json` flags and output).
  - `nlm notebook list --json > test/fixtures/nlm/notebook_list.json` (if `--json` is not a flag, the default output is already JSON — check `nlm notebook list | head`).
  - `nlm source list aaaaaaaa-1111-4222-8333-bbbbbbbbbbbb --json | head -c 4000` → trim to 2 entries → `test/fixtures/nlm/source_list.json`.
  - The `notebook query --json` shape is known (spec): `answer`, `conversation_id`, `sources_used`, `citations`, `references[{source_id, citation_number, cited_text}]` → write a small fixture `query.json` by hand from that shape.
  - Note how an expired login looks: `nlm doctor` output; match on `login`, `auth`, `expired`, `401`, `unauthenticated` (case-insensitive) in stdout+stderr.
  Do NOT run `create`, `research start` or `source add` against the real account in this step.
- [ ] **Step 2: Failing client tests** with a fake `NlmRun` returning `ProcessResult(0, 0, fixture, '')` and asserting the exact argv: `listNotebooks` parses the fixture; `query` passes `['notebook', 'query', id, question, '--json', '--timeout', '120']` and parses answer + references; `research(deep: true)` passes `['research', 'start', q, '--notebook-id', id, '--mode', 'deep', '--auto-import']` with timeout 8 min (fast: `'fast'`, 3 min); `addUrls` passes `--url` per URL; non-zero exit with `Authentication expired, run nlm login` → `NlmException(authExpired)`; `ProcessException` (binary missing) → `NlmException(missing)`; `{"status": "error", "error": "…"}` JSON → `NlmException(failed)`.
- [ ] **Step 3: Implement the client.** Default `run`: `final launch = resolveMcpLaunch('nlm'); Process.run(launch.executable, args, environment: {'PATH': launch.path}).timeout(timeout)`; timeouts → `NlmException(failed, 'NotebookLM non ha risposto in tempo')`.
- [ ] **Step 4: Link service + tests** (`.brainiac/research.json`, `{"notebookId", "notebookTitle"}`; corrupt → null).
- [ ] **Step 5: `NotebookLmResearch.gather` + tests** with a fake client:
  - project link missing → returns `[]` (and status «Progetto non collegato a NotebookLM»).
  - with link: `research(projectNb, firstQuery, deep)` first — its failure only adds a status message; then for each question × notebook (project first, then each shared id): `query` → `SourceNote(provider: 'notebooklm', url: <url of the first cited source when `sources(nb)` knows it, else NotebookLmClient.notebookUrl(nb)>, title: '<notebook title>: <source title or "risposta">', note: answer + '\n' + up to 3 cited texts (each cut to 300 chars), capped 1500)`. Cache `sources(nb)` per notebook per gather. Per-query failures are skipped; `authExpired` stops the gather and rethrows (the pipeline records the warning).
- [ ] **Step 6: Wire the pipeline.** In `defaultPipeline` (Task 7) pass `notebook: r.useNotebook ? NotebookLmResearch(client: NotebookLmClient(), sharedNotebookIds: ref.read(extendedSettingsProvider).researchSharedNotebooks) : null`.
- [ ] **Step 7: Settings.** `researchSharedNotebooks` in `ExtendedAppSettings` (List<String>, json list of strings, default `const []`). `ResearchSection` (`ConsumerStatefulWidget`):
  - «Motore di ricerca locale (SearXNG)»: `TextField` with the endpoint, Save validates `isLoopbackUrl` (error text «Solo indirizzi locali (127.0.0.1)» otherwise); status chip from `GET <endpoint>/healthz` (2 s timeout): «raggiungibile» / «spento — avvialo con docker compose -f ~/ai/compose/search.yml up -d».
  - «NotebookLM»: status from `listNotebooks()`: ready (count) / `missing` («nlm non trovato») / `authExpired` («Accesso scaduto: esegui `nlm login` nel terminale»); when ready, the notebook list with a checkbox «Biblioteca condivisa» each, saved to `researchSharedNotebooks`; note «Le biblioteche sono interrogate solo nei progetti collegati a NotebookLM».
  - Register in `ai_services_tab.dart` as `_sectionResearch()` (`icon: AppIcons.search` or the closest existing icon in `lib/core/theme/` — check `AppIcons`), title «Ricerca», subtitle «Da dove l'assistente prende le fonti: SearXNG locale e, se vuoi, NotebookLM», placed after `_sectionMcp()` in the same list.
  - Widget test with injected client/probe: auth-expired message shown; ticking a notebook stores its id.
- [ ] **Step 8: Project link UI** in `ProjectSourcesPanel` (insert in the Task 3 slot):
  - not linked: `OutlinedButton(key: Key('nlm-link'), 'Collega NotebookLM')` → dialog with the disclosure text «Le domande di ricerca (generate dal modello locale da descrizione e campo) e gli indirizzi delle fonti vanno a Google NotebookLM. Il codice del progetto no.», then a choice: existing notebook (dropdown from `listNotebooks`) or «Crea "BrainiacPlus · <cartella>"» → `createNotebook` → `ProjectResearchLinkService.save`.
  - linked: row «NotebookLM: <title>» + `Apri` (launch `notebookUrl`) + `Invia fonti al notebook` (`addUrls` of all registry URLs, SnackBar with count or error) + `Scollega` (`clear`).
  - Widget test with a fake client: link flow writes `research.json`; «Scollega» removes it.
- [ ] **Step 9: Approfondisci dialog options.** When `ProjectResearchLinkService().read(projectPath) != null`: `CheckboxListTile(key: Key('research-use-notebook'), 'Usa NotebookLM', value: true)` and, enabled only when that is on, `CheckboxListTile(key: Key('research-deep'), 'Ricerca profonda (~5 min)', value: false)`; pass to `ResearchRequest(useNotebook:, deep:)`. Extend `research_button_test.dart`: with a seeded `research.json` the two checkboxes appear and their values reach the fake pipeline factory.
- [ ] **Step 10: Gates + FULL suite + commit**

`dart format lib test && flutter analyze && flutter test`

```bash
git add lib/features/ai_assistant/research/ lib/features/ai_assistant/widgets/project/ lib/features/settings/ test/features/ai_assistant/notebooklm_client_test.dart test/features/ai_assistant/project_research_link_test.dart test/features/ai_assistant/notebooklm_research_test.dart test/features/ai_assistant/research_section_test.dart test/fixtures/nlm/
git commit -m "feat(ai): NotebookLM as an opt-in research source per project

Linked projects add NotebookLM's grounded answers (their own notebook plus
shared library notebooks) to the local sources; fast or deep research can
grow the notebook first. Driven by the nlm CLI from the app, not by the
model: searches take minutes and the MCP client times out at 30 s. Any
NotebookLM error leaves the local research going.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Live verification

- [ ] **Step 1:** SearXNG up: `curl -s 'http://127.0.0.1:8888/search?q=flutter%20riverpod&format=json' | python3 -c 'import sys,json; print(len(json.load(sys.stdin)["results"]))'` → > 3.
- [ ] **Step 2:** Agent tools against the live web, from a Dart script under the scratchpad (not committed) or a temporary test with `@Tags(['live'])` not added to the repo: `webSearchText('riverpod 3 migration', WebSearchService(searxngEndpoint: 'http://127.0.0.1:8888'))` names `searxng`; `fetchReadableText('https://pub.dev/packages/riverpod')` starts with `# riverpod` and holds no `<script`.
- [ ] **Step 3:** Run the app (`flutter run -d linux`, see the `run` skill and memory «Driving the GUI on Wayland»), open a sandbox project, «Approfondisci» on Regole with llamacpp up (`~/ai/scripts/qwenctl`): a proposal appears with ≥1 source; review shows the diff; Accept writes `.brainiac/rules.md`.
- [ ] **Step 4:** With the sandbox project linked to a NEW notebook created by the user's click in the app (ask the user before creating anything on their Google account), one research with «Usa NotebookLM» → the proposal cites a `notebooklm` source.
- [ ] **Step 5:** Update `docs/superpowers/specs/2026-10-13-research-sources-design.md` with an «Esito» section (what was verified live, what was not), and the `.claude/CLAUDE.md` «Mappa» line for `ai_assistant` with `research/` (one line). Commit `docs: research and sources — outcome and map`.
