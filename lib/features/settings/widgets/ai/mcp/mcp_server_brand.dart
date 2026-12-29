import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';

/// Who an MCP server is, for its icon: the program's official logo when the
/// app has it ([logo]), otherwise a Lucide [icon] on a glass tile of
/// [tint], otherwise the [monogram] of the server's name.
///
/// The user asked on 2026-12-08 for «icone degli mcp»: every server on the
/// page, in the add form and in «Incolla configurazione» has one, from the
/// one rule [mcpBrandOf].
@immutable
class McpBrand {
  const McpBrand({
    required this.id,
    required this.label,
    required this.tint,
    this.logo,
    this.icon,
    this.monogram,
  });

  /// Stable id: a template's id for the ready-made servers, [otherId] for a
  /// server the rule does not know.
  final String id;

  /// The program's name, as its makers write it (empty for [otherId]).
  final String label;

  /// The glow of its tile, and the colour of its icon or monogram.
  final Color tint;

  /// The official logo, never recoloured.
  final ServiceLogo? logo;

  /// The icon of what it does, when there is no logo.
  final IconData? icon;

  /// One or two letters of the server's name, for [otherId].
  final String? monogram;

  /// The id of a server the rule does not know.
  static const otherId = 'other';

  bool get known => id != otherId;

  @override
  bool operator ==(Object other) =>
      other is McpBrand &&
      other.id == id &&
      other.label == label &&
      other.tint == tint &&
      other.logo == logo &&
      other.icon == icon &&
      other.monogram == monogram;

  @override
  int get hashCode => Object.hash(id, label, tint, logo, icon, monogram);
}

/// The neon of the tiles: light enough to read on the night of the page.
abstract final class McpTint {
  static const cyan = Color(0xFF22D3EE);
  static const teal = Color(0xFF2DD4BF);
  static const green = HudTheme.ok;
  static const amber = Color(0xFFFBBF24);
  static const orange = Color(0xFFFB923C);
  static const coral = Color(0xFFF4634E);
  static const pink = Color(0xFFF472B6);
  static const violet = Color(0xFFA78BFA);
  static const blue = Color(0xFF60A5FA);

  /// The monograms' colours, chosen by the name: the same server keeps its
  /// colour from one launch to the next.
  static const cycle = [cyan, violet, pink, amber, green, blue, orange, teal];
}

/// One known program: [match] is tested against the server's package (the
/// first argument of `npx`/`uvx`/…, or the command's file name), then its
/// name, both in lower case.
typedef _Known = ({
  String id,
  String label,
  List<String> match,
  ServiceLogo? logo,
  IconData? icon,
  Color tint,
});

/// The programs the page knows, the more specific first. The first eight are
/// the ready-made servers ([McpServerTemplate.all]); the rest are common
/// servers a README may bring in with «Incolla configurazione».
const List<_Known> _known = [
  (
    id: 'playwright',
    label: 'Playwright',
    match: ['@playwright/mcp', 'playwright'],
    logo: ServiceLogo.playwright,
    icon: null,
    tint: McpTint.green,
  ),
  // Prima di GitHub e Git: Freefall parte da `git+https://github.com/…`.
  (
    id: 'freefall',
    label: 'Freefall',
    match: ['walidboulanouar/freefall', 'freefall'],
    logo: null,
    icon: AppIcons.mousePointer,
    tint: McpTint.cyan,
  ),
  (
    id: 'obscura',
    label: 'Obscura',
    match: ['obscura'],
    logo: null,
    icon: AppIcons.glasses,
    tint: McpTint.violet,
  ),
  (
    id: 'files',
    label: 'Filesystem',
    match: ['server-filesystem', 'mcp-filesystem', 'filesystem'],
    logo: null,
    icon: AppIcons.folder,
    tint: McpTint.cyan,
  ),
  (
    id: 'git',
    label: 'Git',
    match: ['mcp-server-git', 'server-git', 'git-mcp'],
    logo: ServiceLogo.git,
    icon: null,
    tint: McpTint.orange,
  ),
  (
    id: 'fetch',
    label: 'Fetch',
    match: ['mcp-server-fetch', 'server-fetch'],
    logo: null,
    icon: AppIcons.download,
    tint: McpTint.teal,
  ),
  (
    id: 'memory',
    label: 'Memory',
    match: ['server-memory'],
    logo: null,
    icon: AppIcons.brain,
    tint: McpTint.violet,
  ),
  (
    id: 'time',
    label: 'Time',
    match: ['mcp-server-time', 'server-time'],
    logo: null,
    icon: AppIcons.clock,
    tint: McpTint.amber,
  ),
  (
    id: 'blender',
    label: 'Blender',
    match: ['blender-mcp', 'blender'],
    logo: ServiceLogo.blender,
    icon: null,
    tint: McpTint.orange,
  ),
  (
    id: 'sculta',
    label: 'Sculta',
    match: ['sculta'],
    logo: null,
    icon: AppIcons.shapeCylinder,
    tint: McpTint.pink,
  ),
  (
    id: 'context7',
    label: 'Context7',
    match: ['context7'],
    logo: null,
    icon: AppIcons.bookOpen,
    tint: McpTint.green,
  ),
  (
    id: 'github',
    label: 'GitHub',
    match: ['github-mcp-server', 'server-github', 'github'],
    logo: ServiceLogo.github,
    icon: null,
    tint: McpTint.violet,
  ),
  (
    id: 'brainiac',
    label: 'BrainiacPlus',
    match: ['brainiac-mcp', 'brainiac-gateway', 'brainiac'],
    logo: null,
    icon: AppIcons.ai,
    tint: McpTint.coral,
  ),
  (
    id: 'chrome-devtools',
    label: 'Chrome DevTools',
    match: ['chrome-devtools-mcp', 'chrome-devtools'],
    logo: ServiceLogo.chrome,
    icon: null,
    tint: McpTint.blue,
  ),
  (
    id: 'puppeteer',
    label: 'Puppeteer',
    match: ['server-puppeteer', 'puppeteer'],
    logo: null,
    icon: AppIcons.globe,
    tint: McpTint.teal,
  ),
  (
    id: 'supabase',
    label: 'Supabase',
    match: ['supabase'],
    logo: null,
    icon: AppIcons.typeData,
    tint: McpTint.green,
  ),
  (
    id: 'database',
    label: 'Database',
    match: ['postgres', 'sqlite', 'mysql', 'mongo', 'redis', 'supabase'],
    logo: null,
    icon: AppIcons.typeData,
    tint: McpTint.blue,
  ),
  (
    id: 'search',
    label: 'Search',
    match: ['brave-search', 'searxng', 'tavily', 'exa-mcp', 'search'],
    logo: null,
    icon: AppIcons.search,
    tint: McpTint.cyan,
  ),
  (
    id: 'thinking',
    label: 'Sequential Thinking',
    match: ['sequential-thinking'],
    logo: null,
    icon: AppIcons.sparkles,
    tint: McpTint.violet,
  ),
  (
    id: 'docs',
    label: 'Docs',
    match: ['context7', 'docs'],
    logo: null,
    icon: AppIcons.bookOpen,
    tint: McpTint.amber,
  ),
  (
    id: 'chat',
    label: 'Chat',
    match: ['slack', 'discord', 'telegram', 'whatsapp'],
    logo: null,
    icon: AppIcons.chat,
    tint: McpTint.pink,
  ),
  (
    id: 'notion',
    label: 'Notion',
    match: ['notion'],
    logo: null,
    icon: AppIcons.stickyNote,
    tint: McpTint.blue,
  ),
  (
    id: 'linear',
    label: 'Linear',
    match: ['linear'],
    logo: null,
    icon: AppIcons.listChecks,
    tint: McpTint.violet,
  ),
  (
    id: 'atlassian',
    label: 'Atlassian',
    match: ['atlassian', 'jira', 'confluence'],
    logo: null,
    icon: AppIcons.layoutGrid,
    tint: McpTint.blue,
  ),
  (
    id: 'sentry',
    label: 'Sentry',
    match: ['sentry'],
    logo: null,
    icon: AppIcons.warning,
    tint: McpTint.violet,
  ),
  (
    id: 'figma',
    label: 'Figma',
    match: ['figma'],
    logo: null,
    icon: AppIcons.palette,
    tint: McpTint.pink,
  ),
  (
    id: 'stripe',
    label: 'Stripe',
    match: ['stripe'],
    logo: null,
    icon: AppIcons.zap,
    tint: McpTint.violet,
  ),
  (
    id: 'cloud',
    label: 'Cloud',
    match: ['vercel', 'cloudflare', 'netlify', 'aws', 'azure', 'gcloud'],
    logo: null,
    icon: AppIcons.cloud,
    tint: McpTint.cyan,
  ),
  (
    id: 'social',
    label: 'Instagram',
    match: ['instagram'],
    logo: null,
    icon: AppIcons.smartphone,
    tint: McpTint.pink,
  ),
];

/// The launchers whose first plain argument is the program.
const _launchers = {
  'npx',
  'bunx',
  'pnpx',
  'uvx',
  'pipx',
  'deno',
  'node',
  'python',
  'python3',
};

/// The program a server runs: for a launcher, its first argument that is
/// not an option (`-y`, `--from x` is taken as option + value), with the
/// version pin dropped; otherwise the command's file name.
String mcpProgramOf(String command, List<String> args) {
  final base = command.split('/').last.toLowerCase();
  if (_launchers.contains(base) || base == 'docker') {
    for (final a in args) {
      if (a.startsWith('-') || a == 'run' || a == 'exec' || a == 'dlx') {
        continue;
      }
      return _unpinned(a.toLowerCase());
    }
  }
  return base;
}

/// `@scope/pkg@1.2` → `@scope/pkg`, `pkg==1.2` → `pkg`.
String _unpinned(String spec) {
  final pip = spec.indexOf('==');
  if (pip > 0) return spec.substring(0, pip);
  final at = spec.lastIndexOf('@');
  if (at > 0) return spec.substring(0, at);
  return spec;
}

/// The brand of a server, from what it runs and then its name. A server the
/// rule does not know gets the monogram of its name, in a colour that stays
/// the same for that name.
McpBrand mcpBrandOf({
  required String name,
  required String command,
  required List<String> args,
  String? url,
}) {
  // Un server remoto si riconosce dall'indirizzo: host e percorso.
  final remote = url == null ? null : Uri.tryParse(url);
  final program = remote != null
      ? '${remote.host}${remote.path}'.toLowerCase()
      : mcpProgramOf(command, args);
  final lowerName = name.toLowerCase();
  for (final subject in [program, lowerName]) {
    for (final k in _known) {
      if (k.match.any(subject.contains)) {
        return McpBrand(
          id: k.id,
          label: k.label,
          tint: k.tint,
          logo: k.logo,
          icon: k.icon,
        );
      }
    }
  }
  return McpBrand(
    id: McpBrand.otherId,
    label: '',
    tint: _tintOf(name),
    monogram: mcpMonogramOf(name),
  );
}

/// [mcpBrandOf] of a configured server.
McpBrand mcpBrandOfConfig(McpServerConfig s) =>
    mcpBrandOf(name: s.name, command: s.command, args: s.args, url: s.url);

/// One or two letters for [name]: the initials of its first two words
/// (`my-notes` → `MN`), or its first two letters (`notion` → `NO`).
String mcpMonogramOf(String name) {
  final words = name
      .split(RegExp(r'[^A-Za-z0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  if (words.length >= 2) {
    return (words[0][0] + words[1][0]).toUpperCase();
  }
  final w = words.first;
  return w.substring(0, w.length >= 2 ? 2 : 1).toUpperCase();
}

Color _tintOf(String name) {
  // Una somma e non hashCode: deve restare uguale fra un avvio e l'altro.
  var sum = 0;
  for (final c in name.codeUnits) {
    sum = (sum * 31 + c) & 0x7fffffff;
  }
  return McpTint.cycle[sum % McpTint.cycle.length];
}
