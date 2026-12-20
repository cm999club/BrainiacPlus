/// The seven SEO tools BrainiacPlus offers (spec
/// 2026-12-14-seo-tools-design). Pure Dart: what each tool is, where it
/// comes from, the version it is pinned to and its licence. Every fact was
/// read from the tool's own repository and registry on 2026-12-14, never
/// from memory: change a version only together with its source.
library;

/// Where a tool runs.
enum SeoToolKind {
  /// A command on this computer, run by the app (and by the chat agent).
  local,

  /// A local web service in Docker, on the loopback only.
  service,
}

/// The seven tools, by id.
enum SeoToolId {
  serpbear,
  seonaut,
  unlighthouse,
  umami,
  plausible,
  lychee,
  crawl4ai,
}

/// One tool of the catalogue.
class SeoTool {
  const SeoTool({
    required this.id,
    required this.name,
    required this.kind,
    required this.repo,
    required this.licence,
    required this.version,
    required this.replaces,
    this.port,
    this.attribution,
  });

  final SeoToolId id;
  final String name;
  final SeoToolKind kind;

  /// `owner/name` on GitHub.
  final String repo;

  /// SPDX id(s) of what the app runs.
  final String licence;

  /// The pinned version.
  final String version;

  /// The paid product it stands in for, as the person wrote it.
  final String replaces;

  /// The loopback port of a [SeoToolKind.service].
  final int? port;

  /// A sentence the tool's licence asks to show where it is used.
  final String? attribution;

  String get repoUrl => 'https://github.com/$repo';

  /// Where the person opens a service: only the loopback.
  Uri? get localUrl =>
      port == null ? null : Uri.parse('http://127.0.0.1:$port/');
}

/// Crawl4AI's licence (Apache-2.0 plus an attribution clause) asks for this
/// sentence wherever it is used.
const kCrawl4aiAttribution =
    'This product includes software developed by UncleCode '
    '(https://x.com/unclecode) as part of the Crawl4AI project '
    '(https://github.com/unclecode/crawl4ai).';

/// The catalogue, in the order the person listed it.
const kSeoTools = <SeoTool>[
  SeoTool(
    id: SeoToolId.serpbear,
    name: 'SerpBear',
    kind: SeoToolKind.service,
    repo: 'towfiqi/serpbear',
    licence: 'MIT',
    version: '3.1.2',
    replaces: 'SE Ranking',
    port: 3010,
  ),
  SeoTool(
    id: SeoToolId.seonaut,
    name: 'SEOnaut',
    kind: SeoToolKind.service,
    repo: 'StJudeWasHere/seonaut',
    licence: 'MIT',
    // No version tags: the image tag of the last commit of main.
    version: 'main-a67387f',
    replaces: 'Screaming Frog',
    port: 9010,
  ),
  SeoTool(
    id: SeoToolId.unlighthouse,
    name: 'Unlighthouse',
    kind: SeoToolKind.local,
    repo: 'harlan-zw/unlighthouse',
    licence: 'MIT',
    // npm `latest`; 1.0 is still a beta.
    version: '0.20.0',
    replaces: 'DebugBear',
  ),
  SeoTool(
    id: SeoToolId.umami,
    name: 'Umami',
    kind: SeoToolKind.service,
    repo: 'umami-software/umami',
    licence: 'MIT',
    version: '3.5.1',
    replaces: 'Fathom Analytics',
    port: 3011,
  ),
  SeoTool(
    id: SeoToolId.plausible,
    name: 'Plausible CE',
    kind: SeoToolKind.service,
    repo: 'plausible/community-edition',
    // The image is AGPL-3.0, run unmodified; the compose files are MIT.
    licence: 'AGPL-3.0 (immagine) · MIT (compose)',
    version: 'v3.2.2',
    replaces: 'Plausible Cloud',
    port: 8010,
  ),
  SeoTool(
    id: SeoToolId.lychee,
    name: 'lychee',
    kind: SeoToolKind.local,
    repo: 'lycheeverse/lychee',
    licence: 'MIT OR Apache-2.0',
    version: '0.24.2',
    replaces: 'Dr. Link Check',
  ),
  SeoTool(
    id: SeoToolId.crawl4ai,
    name: 'Crawl4AI',
    kind: SeoToolKind.local,
    repo: 'unclecode/crawl4ai',
    licence: 'Apache-2.0 (+ attribuzione)',
    version: '0.9.6',
    replaces: 'Firecrawl',
    attribution: kCrawl4aiAttribution,
  ),
];

SeoTool seoTool(SeoToolId id) => kSeoTools.firstWhere((t) => t.id == id);
