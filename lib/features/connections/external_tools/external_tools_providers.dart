import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/external_tools/external_tools.dart';
import '../../../core/external_tools/io/tool_machine.dart';
import '../../../core/external_tools/io/tool_registry.dart';
import '../../../core/google/google_workspace.dart' show kWorkspaceMcpVersion;
import '../../../core/heretic/heretic_job.dart';
import '../../../core/local_services/service_kit.dart';
import '../../../core/lophius/lophius.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/platform/tool_downloads.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/project_recipes/sculta3d_files.dart' show scultaPackage;
import '../../../core/supabase/supabase_local.dart';
import '../../../core/seo/seo_catalog.dart';
import '../../../core/seo/seo_local.dart';
import '../../../core/seo/seo_services.dart' show kSeoServices;
import '../../../core/services/toolchain_probe.dart';
import '../../ai_assistant/mcp/mcp_library.dart';
import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../ai_assistant/services/browser_tool.dart'
    show kChromeDevtoolsMcpPackage, kPlaywrightMcpPackage;
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/lophius_controller.dart';
import '../../settings/providers/mcp_servers_controller.dart';
import '../../settings/providers/ollama_inventory_provider.dart'
    show ollamaAdminProvider;
import '../../settings/widgets/ai/mcp/mcp_server_templates.dart';
import '../local_services/local_services_section.dart'
    show serviceKitMachineProvider;
import '../seo/seo_providers.dart';
import 'external_tool_choices.dart';

/// Seams of the tests.
final toolMachineProvider = Provider<ToolMachine>((_) => const ToolMachine());
final toolRegistryClientProvider = Provider<ToolRegistryClient>(
  (_) => ToolRegistryClient(),
);
final externalToolsHomeProvider = Provider<String>((_) => userHomeDir() ?? '');

/// The version BrainiacPlus fixes of every package of the ready-made
/// servers, read from where each is written. A template wins over the
/// library: it is the one the page offers first.
final Map<ToolSource, String> kOurPackageVersions = () {
  final out = <ToolSource, String>{};
  void take(String command, List<String> args) {
    final found = launchedPackage(command, args);
    if (found?.version case final v?) {
      out.putIfAbsent(found!.source, () => v);
    }
  }

  for (final t in McpServerTemplate.all) {
    take(t.command, t.args);
  }
  take('uvx', ['workspace-mcp==$kWorkspaceMcpVersion']);
  for (final e in kMcpLibrary) {
    take(e.command, e.args);
  }
  return Map<ToolSource, String>.unmodifiable(out);
}();

/// The row of one configured server; null when its version is not one the
/// app can read (a remote server, a program by its path, a git address).
ExternalTool? toolOfServer(McpServerConfig s, {String? previous}) {
  if (s.isRemote) return null;
  final found = launchedPackage(s.command, s.args);
  if (found == null) return null;
  final ours = kOurPackageVersions[found.source];
  return ExternalTool(
    id: 'mcp.${s.name}',
    name: s.name,
    change: ToolChange.mcpServer,
    source: found.source,
    ours: ours,
    tried: ours != null && wasTried(found.source, ours),
    inUse: found.version,
    floating: found.version == null,
    previous: previous,
    server: s.name,
  );
}

const _kLophius = ToolSource(ToolRegistry.pypi, 'lophius');
const _kCrawl4ai = ToolSource(ToolRegistry.pypi, 'crawl4ai');

/// GitHub's name of a Docker service whose releases say its version. The
/// others (SearXNG, SEOnaut) publish images by date or by commit.
const _imageReleases = {
  'n8n': 'n8n-io/n8n',
  'whatsapp': 'rmyndharis/OpenWA',
  'serpbear': 'towfiqi/serpbear',
  'umami': 'umami-software/umami',
  'plausible': 'plausible/community-edition',
};

/// The repository of each SEO service's own image in its compose file.
const _seoImages = {
  SeoToolId.serpbear: 'towfiqi/serpbear',
  SeoToolId.seonaut: 'ghcr.io/stjudewashere/seonaut',
  SeoToolId.umami: 'ghcr.io/umami-software/umami',
  SeoToolId.plausible: 'ghcr.io/plausible/community-edition',
};

const _kitImages = {
  KitService.searxng: ('SearXNG', 'searxng/searxng', kSearxngImage),
  KitService.n8n: ('n8n', 'n8nio/n8n', kN8nImage),
  KitService.whatsapp: ('OpenWA', 'rmyndharis/openwa', kOpenWaImage),
};

/// Blood's own installer for Windows, from the tag of [version].
String bloodOnWindows(String version) =>
    'irm https://raw.githubusercontent.com/anomalyco/blood/v$version/tools/'
    r'install/install.ps1 -OutFile "$env:TEMP\blood-install.ps1"; '
    r'pwsh -File "$env:TEMP\blood-install.ps1" '
    '-Version $version';

/// Every tool the app knows, as it is on this machine. Reads files, asks
/// lychee and Ollama their version; nothing goes to the network.
final externalToolsProvider = FutureProvider.autoDispose<List<ExternalTool>>((
  ref,
) async {
  final machine = ref.watch(toolMachineProvider);
  final home = ref.watch(externalToolsHomeProvider);
  final os = ref.watch(hostOsProvider);
  final choices = ref.watch(externalToolChoicesProvider);
  final servers = ref.watch(
    extendedSettingsProvider.select((s) => s.mcpServers),
  );
  final seo = ref.watch(seoMachineProvider);
  final kit = ref.watch(serviceKitMachineProvider);
  ref.watch(seoVersionProvider);

  ExternalTool pinned(
    String id,
    String name,
    ToolChange change,
    ToolSource source,
    String ours, {
    String? inUse,
    bool present = true,
    String? command,
  }) => ExternalTool(
    id: id,
    name: name,
    change: change,
    source: source,
    ours: ours,
    tried: wasTried(source, ours),
    inUse: inUse,
    present: present,
    command: command,
  );

  final lophius = LophiusPaths(home, os: os);
  final heretic = HereticPaths(home);
  final obscuraPath = ref.watch(toolchainProbeProvider).which('obscura');
  final bloodPath = ref.watch(toolchainProbeProvider).which('blood');
  final cargoHome = Platform.environment['CARGO_HOME'] ?? '$home/.cargo';
  final (
    lophiusNow,
    crawlNow,
    hereticNow,
    lycheeNow,
    cargo,
    ollamaNow,
    obscuraNow,
    bloodNow,
  ) = await (
    machine.venvVersion(lophius.venv, 'lophius'),
    machine.venvVersion(seo.paths.crawl4aiVenv, 'crawl4ai'),
    machine.venvVersion(heretic.venv, 'heretic-llm'),
    seo.lycheeVersion(),
    machine.read('$cargoHome/.crates.toml'),
    ref.watch(ollamaAdminProvider).version(),
    machine.saysVersion(obscuraPath, 'obscura'),
    machine.saysVersion(bloodPath, 'blood'),
  ).wait;

  final unlighthouse = splitPin(kUnlighthousePackage);
  final blender = McpServerTemplate.blender;
  final blenderNow = cargo == null
      ? null
      : cargoInstalledVersion(cargo, blender.command);
  final blenderOurs = RegExp(
    r'--version (\S+)',
  ).firstMatch(blender.install!)![1]!;

  final images = <ExternalTool>[];
  Future<void> image(
    String id,
    String name,
    String file,
    String repository,
    String ours,
  ) async {
    final text = await machine.read(file);
    final now = text == null ? null : composeImage(text, repository)?.tag;
    images.add(
      ExternalTool(
        id: 'image.$id',
        name: name,
        change: ToolChange.image,
        source: switch (_imageReleases[id]) {
          final repo? => ToolSource(ToolRegistry.github, repo),
          null => null,
        },
        ours: ours,
        inUse: now,
        present: text != null,
      ),
    );
  }

  for (final e in _kitImages.entries) {
    final (name, repository, pin) = e.value;
    await image(
      e.key.name,
      name,
      kit.composeFile(e.key),
      repository,
      composeImage('image: $pin', repository)!.tag,
    );
  }
  for (final id in kSeoServices) {
    final t = seoTool(id);
    await image(
      id.name,
      t.name,
      seo.paths.composeFile(id),
      _seoImages[id]!,
      t.version,
    );
  }

  ExternalTool fixed(String id, String name, String pin) {
    final p = splitPin(pin);
    return pinned(
      id,
      name,
      ToolChange.app,
      ToolSource(ToolRegistry.npm, p.name),
      p.version,
      inUse: p.version,
    );
  }

  return [
    for (final s in servers)
      ?toolOfServer(s, previous: choices[previousVersionKey(s.name)]),
    pinned(
      'unlighthouse',
      'Unlighthouse',
      ToolChange.npx,
      ToolSource(ToolRegistry.npm, unlighthouse.name),
      unlighthouse.version,
      inUse: choices[kUnlighthouseChoice] ?? unlighthouse.version,
      present: seo.localReady(SeoToolId.unlighthouse),
    ),
    pinned(
      'crawl4ai',
      'Crawl4AI',
      ToolChange.venv,
      _kCrawl4ai,
      splitPin(kCrawl4aiPackage).version,
      inUse: crawlNow,
      present: crawlNow != null,
    ),
    pinned(
      'lophius',
      'Lophius',
      ToolChange.venv,
      _kLophius,
      kLophiusVersion,
      inUse: lophiusNow,
      present: lophiusNow != null,
    ),
    pinned(
      'blood',
      'Blood',
      // On Windows its own command cannot add a version: the installer is
      // run again, by hand.
      os == HostOs.windows ? ToolChange.outside : ToolChange.toolchain,
      const ToolSource(ToolRegistry.github, 'anomalyco/blood'),
      kToolDownloads['blood']!.version,
      inUse: bloodNow,
      present: bloodPath != null,
      command: os == HostOs.windows
          ? bloodOnWindows(kToolDownloads['blood']!.version)
          : null,
    ),
    ...images,
    fixed('sculta', 'Sculta', scultaPackage),
    fixed('playwright', 'Playwright MCP', kPlaywrightMcpPackage),
    fixed('chrome-devtools', 'Chrome DevTools MCP', kChromeDevtoolsMcpPackage),
    fixed('supabase', 'Supabase CLI', kSupabasePackage),
    pinned(
      'lychee',
      'lychee',
      ToolChange.app,
      const ToolSource(ToolRegistry.github, 'lycheeverse/lychee'),
      seoTool(SeoToolId.lychee).version,
      inUse: lycheeNow,
      present: seo.lycheePath != null,
    ),
    pinned(
      'heretic',
      'Heretic',
      ToolChange.app,
      const ToolSource(ToolRegistry.pypi, 'heretic-llm'),
      kHereticVersion,
      inUse: hereticNow,
      present: hereticNow != null,
    ),
    pinned(
      'blender-mcp-rs',
      'blender-mcp-rs',
      ToolChange.outside,
      ToolSource(ToolRegistry.crates, blender.command),
      blenderOurs,
      inUse: blenderNow,
      present: blenderNow != null,
      command: blender.install,
    ),
    pinned(
      'obscura',
      'Obscura',
      ToolChange.outside,
      const ToolSource(ToolRegistry.github, 'h4ckf0r0day/obscura'),
      kToolDownloads['obscura']!.version,
      inUse: obscuraNow,
      present: obscuraPath != null,
    ),
    ExternalTool(
      id: 'ollama',
      name: 'Ollama',
      change: ToolChange.outside,
      source: const ToolSource(ToolRegistry.github, 'ollama/ollama'),
      inUse: ollamaNow,
      present: ollamaNow != null,
    ),
  ];
});

/// What the registries said, and when.
class LatestVersions {
  const LatestVersions({
    this.versions = const {},
    this.at,
    this.checking = false,
  });

  /// A null value: asked, no answer.
  final Map<ToolSource, String?> versions;
  final DateTime? at;
  final bool checking;
}

class LatestVersionsNotifier extends StateNotifier<LatestVersions> {
  LatestVersionsNotifier(this._client, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      super(const LatestVersions());

  final ToolRegistryClient _client;
  final DateTime Function() _now;

  /// Asks for [sources], four at a time. Without [force] only what is
  /// missing, or everything when the last answer is over an hour old.
  Future<void> check(Iterable<ToolSource> sources, {bool force = false}) async {
    if (state.checking) return;
    final old =
        force ||
        state.at == null ||
        _now().difference(state.at!) > const Duration(hours: 1);
    final ask = {
      for (final s in sources)
        if (old || !state.versions.containsKey(s)) s,
    }.toList();
    if (ask.isEmpty) return;
    state = LatestVersions(
      versions: state.versions,
      at: state.at,
      checking: true,
    );
    final answers = <ToolSource, String?>{};
    Future<void> worker() async {
      while (ask.isNotEmpty) {
        final s = ask.removeLast();
        answers[s] = await _client.latest(s);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (!mounted) return;
    state = LatestVersions(
      versions: {...state.versions, ...answers},
      at: old ? _now() : state.at,
    );
  }
}

/// Kept while the app runs, so leaving the page does not ask again.
final latestVersionsProvider =
    StateNotifierProvider<LatestVersionsNotifier, LatestVersions>(
      (ref) => LatestVersionsNotifier(ref.watch(toolRegistryClientProvider)),
    );

/// Whether [t] is on this machine and something newer than it is out.
bool hasNews(ExternalTool t, String? latest) =>
    t.present &&
    latest != null &&
    t.inUse != null &&
    compareToolVersions(latest, t.inUse!) > 0;

/// How many tools here have a newer version; null until the registries
/// were asked. Never asks by itself.
final externalToolNewsCountProvider = Provider.autoDispose<int?>((ref) {
  final latest = ref.watch(latestVersionsProvider);
  if (latest.at == null) return null;
  final tools = ref.watch(externalToolsProvider).valueOrNull;
  return tools?.where((t) => hasNews(t, latest.versions[t.source])).length;
});

/// Why a change did not happen, or null when it did.
sealed class ToolRefusal {
  const ToolRefusal();
}

/// The tool is working now.
class ToolBusy extends ToolRefusal {
  const ToolBusy();
}

class ToolFailed extends ToolRefusal {
  const ToolFailed(this.reason);
  final String reason;
}

/// Moves a tool to a version: only from a click, only to one of the
/// versions [movesOf] offered.
class ExternalToolsEditor {
  const ExternalToolsEditor(this._read);

  final McpRead _read;

  Future<ToolRefusal?> move(ExternalTool t, String version) async {
    // An image tag may be a commit: it comes from our own files, never
    // from the network.
    if (t.change != ToolChange.image && !isToolVersion(version)) {
      return ToolFailed(version);
    }
    return switch (t.change) {
      ToolChange.mcpServer => _server(t, version),
      ToolChange.npx => _npx(t, version),
      ToolChange.venv => _venv(t, version),
      ToolChange.toolchain => _blood(version),
      ToolChange.image => _image(t),
      ToolChange.app || ToolChange.outside => ToolFailed(version),
    };
  }

  Future<ToolRefusal?> _server(ExternalTool t, String version) async {
    final editor = McpServersEditor(_read);
    final now = editor.servers.where((s) => s.name == t.server).firstOrNull;
    final found = now == null ? null : launchedPackage(now.command, now.args);
    if (now == null || found == null || found.source != t.source) {
      return ToolFailed(t.name);
    }
    editor.replace(now.name, now.copyWith(args: found.at(version, now.args)));
    if (found.version != null) {
      await _read(
        externalToolChoicesProvider.notifier,
      ).set(previousVersionKey(now.name), found.version);
    }
    return null;
  }

  Future<ToolRefusal?> _npx(ExternalTool t, String version) async {
    await _read(
      externalToolChoicesProvider.notifier,
    ).set(kUnlighthouseChoice, version == t.ours ? null : version);
    return null;
  }

  Future<ToolRefusal?> _venv(ExternalTool t, String version) async {
    final machine = _read(toolMachineProvider);
    if (t.id == 'lophius') {
      if (_read(lophiusControllerProvider).busy) return const ToolBusy();
      final paths = LophiusPaths(
        _read(externalToolsHomeProvider),
        os: _read(hostOsProvider),
      );
      // Its viewers need the libraries of the pinned set at any version.
      final r = await machine.pipInstall(paths.python, [
        'lophius==$version',
        ...kLophiusPackages.skip(1),
      ]);
      await _read(lophiusControllerProvider.notifier).refresh();
      return r.ok ? null : ToolFailed(r.message);
    }
    final seo = _read(seoMachineProvider);
    final r = await seo.whileIdle(
      () => machine.pipInstall(seo.paths.crawl4aiPython, [
        'crawl4ai==$version',
      ], after: seo.paths.crawl4aiSetup),
    );
    return r.ok ? null : ToolFailed(r.message);
  }

  Future<ToolRefusal?> _blood(String version) async {
    final blood = _read(toolchainProbeProvider).which('blood');
    if (blood == null) return const ToolFailed('Blood non è installato.');
    final r = await _read(toolMachineProvider).moveBlood(blood, version);
    return r.ok ? null : ToolFailed(r.message);
  }

  Future<ToolRefusal?> _image(ExternalTool t) async {
    final key = t.id.substring('image.'.length);
    for (final e in _kitImages.entries) {
      if (e.key.name != key) continue;
      final (_, repository, pin) = e.value;
      final kit = _read(serviceKitMachineProvider);
      final docker = kit.dockerPath;
      if (docker == null) return const ToolFailed('Docker non è installato.');
      final machine = _read(toolMachineProvider);
      final path = kit.composeFile(e.key);
      final now = composeImage(await machine.read(path) ?? '', repository);
      if (now == null) return ToolFailed(path);
      final r = await machine.moveImage(
        docker: docker,
        path: path,
        header: kServiceKitHeader,
        from: now.line,
        image: pin,
      );
      return r.ok ? null : ToolFailed(r.message);
    }
    // The SEO services rewrite their own file, secrets kept.
    final id = SeoToolId.values.byName(key);
    final seo = _read(seoMachineProvider);
    final written = await seo.installService(id);
    if (!written.ok) return ToolFailed(written.message);
    final r = await seo.startService(id);
    return r.ok ? null : ToolFailed(r.message);
  }
}
