/// The three SEO tools that run on this computer: lychee, Unlighthouse and
/// Crawl4AI. Pure Dart: where they live, the argument lists that run them
/// (no shell, ever) and how their output is read. Running them is
/// `io/seo_local_runner.dart`.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;

import 'seo_catalog.dart';

/// The page or site a tool reads: `http`/`https` with a host and no
/// credentials in it. Null for anything else.
Uri? seoTargetUrl(String text) {
  final u = Uri.tryParse(text.trim());
  if (u == null) return null;
  if (u.scheme != 'http' && u.scheme != 'https') return null;
  if (u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  return u;
}

// ── lychee ───────────────────────────────────────────────────────────────

/// The official Linux x86-64 build of lychee 0.24.2 (release
/// `lychee-v0.24.2`), checked 2026-12-14.
const kLycheeDownloadUrl =
    'https://github.com/lycheeverse/lychee/releases/download/lychee-v0.24.2/'
    'lychee-x86_64-unknown-linux-gnu.tar.gz';
const kLycheeSha256 =
    '1f4e0ef7f6554a6ed33dd7ac144fb2e1bbed98598e7af973042fc5cd43951c9a';

/// The member of the archive that is the program.
const kLycheeArchiveMember = 'lychee-x86_64-unknown-linux-gnu/lychee';

/// Where the app's own tools live: `~/.brainiac/seo`.
class SeoPaths {
  const SeoPaths(this.home, {this.windows = false});

  final String home;

  /// On Windows a venv keeps its programs in `Scripts` and each ends in
  /// `.exe`; everywhere else in `bin`, without a suffix.
  final bool windows;

  String get _venvBin => windows ? 'Scripts' : 'bin';
  String _exe(String name) => windows ? '$name.exe' : name;

  String get root => p.join(home, '.brainiac', 'seo');
  String get bin => p.join(root, 'bin');
  String get lychee => p.join(bin, _exe('lychee'));
  String get downloads => p.join(root, 'downloads');

  /// Crawl4AI's own Python environment, beside Heretic's.
  String get crawl4aiRoot => p.join(home, 'ai', 'crawl4ai');
  String get crawl4aiVenv => p.join(crawl4aiRoot, '.venv');
  String get crawl4aiPython => p.join(crawl4aiVenv, _venvBin, _exe('python'));
  String get crawl4aiSetup =>
      p.join(crawl4aiVenv, _venvBin, _exe('crawl4ai-setup'));
  String get crwl => p.join(crawl4aiVenv, _venvBin, _exe('crwl'));

  /// The compose folders of the services: `~/ai/compose/seo/<id>`.
  String serviceDir(SeoToolId id) =>
      p.join(home, 'ai', 'compose', 'seo', id.name);
  String composeFile(SeoToolId id) => p.join(serviceDir(id), 'compose.yml');
  String envFile(SeoToolId id) => p.join(serviceDir(id), '.env');
}

/// lychee on [target] (a URL or an existing folder), JSON on stdout.
List<String> lycheeArgs(String target) => [
  '--format',
  'json',
  '--no-progress',
  '--timeout',
  '20',
  '--max-concurrency',
  '8',
  '--',
  target,
];

/// One link that does not work.
class BrokenLink {
  const BrokenLink({
    required this.source,
    required this.url,
    required this.status,
    this.code,
  });

  final String source;
  final String url;
  final String status;
  final int? code;
}

/// What lychee found.
class LinkReport {
  const LinkReport({
    required this.total,
    required this.successful,
    required this.errors,
    required this.timeouts,
    required this.redirects,
    required this.excluded,
    required this.broken,
  });

  final int total;
  final int successful;
  final int errors;
  final int timeouts;
  final int redirects;
  final int excluded;
  final List<BrokenLink> broken;

  bool get clean => errors == 0 && timeouts == 0;

  String toText({int limit = 60}) {
    final b = StringBuffer(
      'Link controllati: $total · funzionano $successful · rotti $errors · '
      'scaduti $timeouts · reindirizzati $redirects · esclusi $excluded\n',
    );
    for (final l in broken.take(limit)) {
      b.writeln('- ${l.url} — ${l.status} (in ${l.source})');
    }
    if (broken.length > limit) b.writeln('… e altri ${broken.length - limit}');
    return b.toString().trimRight();
  }
}

/// Reads `lychee --format json`. Null when it is not lychee's report.
LinkReport? parseLycheeJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?> || decoded['total'] is! int) {
    return null;
  }
  final json = decoded;
  int n(String k) => json[k] is int ? json[k] as int : 0;
  final broken = <BrokenLink>[];
  for (final mapKey in const ['error_map', 'timeout_map']) {
    final m = json[mapKey];
    if (m is! Map) continue;
    for (final entry in m.entries) {
      final list = entry.value;
      if (list is! List) continue;
      for (final item in list) {
        if (item is! Map) continue;
        final status = item['status'];
        broken.add(
          BrokenLink(
            source: '${entry.key}',
            url: '${item['url'] ?? ''}',
            status: status is Map
                ? '${status['text'] ?? ''}'
                : (mapKey == 'timeout_map' ? 'Timeout' : '$status'),
            code: status is Map && status['code'] is int
                ? status['code'] as int
                : null,
          ),
        );
      }
    }
  }
  return LinkReport(
    total: n('total'),
    successful: n('successful'),
    errors: n('errors'),
    timeouts: n('timeouts'),
    redirects: n('redirects'),
    excluded: n('excludes'),
    broken: broken,
  );
}

// ── Unlighthouse ─────────────────────────────────────────────────────────

/// The pinned package (npm `latest` on 2026-12-14).
const kUnlighthousePackage = 'unlighthouse@0.20.0';

/// `npx` runs the pinned Unlighthouse in CI mode on [site]; the report is
/// `<outputPath>/ci-result.json`. [package] is another version the person
/// chose in «Strumenti esterni».
List<String> unlighthouseArgs(
  Uri site,
  String outputPath, {
  String package = kUnlighthousePackage,
}) => [
  '-y',
  '-p',
  package,
  'unlighthouse-ci',
  '--site',
  site.toString(),
  '--reporter',
  'jsonSimple',
  '--output-path',
  outputPath,
];

/// Lighthouse's scores of one page, 0–100 (null when missing).
class PageScores {
  const PageScores({
    required this.path,
    this.score,
    this.performance,
    this.accessibility,
    this.bestPractices,
    this.seo,
  });

  final String path;
  final int? score;
  final int? performance;
  final int? accessibility;
  final int? bestPractices;
  final int? seo;
}

/// What Unlighthouse found, the worst pages first.
class SpeedReport {
  const SpeedReport(this.pages);

  final List<PageScores> pages;

  String toText({int limit = 60}) {
    if (pages.isEmpty) return 'Nessuna pagina analizzata.';
    String s(int? v) => v == null ? '–' : '$v';
    final b = StringBuffer(
      'Pagine: ${pages.length} (punteggi 0–100: totale · prestazioni · '
      'accessibilità · buone pratiche · SEO)\n',
    );
    for (final pg in pages.take(limit)) {
      b.writeln(
        '- ${pg.path}: ${s(pg.score)} · ${s(pg.performance)} · '
        '${s(pg.accessibility)} · ${s(pg.bestPractices)} · ${s(pg.seo)}',
      );
    }
    if (pages.length > limit) b.writeln('… e altre ${pages.length - limit}');
    return b.toString().trimRight();
  }
}

/// Reads `ci-result.json` of the `jsonSimple` reporter: a list of
/// `{path, score, performance, accessibility, best-practices, seo}` with
/// scores from 0 to 1. Null when it is not that.
SpeedReport? parseUnlighthouseJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (decoded is! List) return null;
  int? pct(Object? v) => v is num ? (v * 100).round().clamp(0, 100) : null;
  final pages = <PageScores>[
    for (final e in decoded)
      if (e is Map && e['path'] is String)
        PageScores(
          path: e['path'] as String,
          score: pct(e['score']),
          performance: pct(e['performance']),
          accessibility: pct(e['accessibility']),
          bestPractices: pct(e['best-practices']),
          seo: pct(e['seo']),
        ),
  ]..sort((a, b) => (a.score ?? 101).compareTo(b.score ?? 101));
  return SpeedReport(pages);
}

// ── Crawl4AI ─────────────────────────────────────────────────────────────

const kCrawl4aiPackage = 'crawl4ai==0.9.6';

/// One step of Crawl4AI's installation: an executable and its arguments.
typedef SeoStep = ({String executable, List<String> args});

/// The installation, in order, as its README says: the environment, pip,
/// the pinned package, then `crawl4ai-setup` (Playwright's browser).
List<SeoStep> crawl4aiInstallSteps(
  SeoPaths paths, {
  required String systemPython,
}) => [
  (executable: systemPython, args: ['-m', 'venv', paths.crawl4aiVenv]),
  (
    executable: paths.crawl4aiPython,
    args: ['-m', 'pip', 'install', '--upgrade', 'pip'],
  ),
  (
    executable: paths.crawl4aiPython,
    args: ['-m', 'pip', 'install', kCrawl4aiPackage],
  ),
  (executable: paths.crawl4aiSetup, args: const []),
];

/// `crwl crawl <url> -o markdown -O <file>`: the clean text of one page.
List<String> crwlArgs(Uri url, String outputFile) => [
  'crawl',
  url.toString(),
  '-o',
  'markdown',
  '-O',
  outputFile,
];

/// The most text of a page the app keeps (and hands to a model).
const kSeoPageTextCap = 40000;

/// [text] cut to [kSeoPageTextCap] characters, saying so.
String capPageText(String text) => text.length <= kSeoPageTextCap
    ? text
    : '${text.substring(0, kSeoPageTextCap)}\n\n[… testo tagliato: '
          '${text.length} caratteri in tutto]';
