/// Every service BrainiacPlus talks to on the loopback, in one list (spec
/// 2026-12-15-local-services-hub-design). Pure Dart: what each one is,
/// its port, whether it has a page a person opens, and who runs it.
///
/// The list is what the app already uses, read from the code on
/// 2026-12-15 (each port is also a constant elsewhere; the test of this
/// file checks the two agree). A new loopback integration is one entry
/// here: the «Servizi locali» page, its status and its «Apri qui» come
/// from it.
///
/// Opening a page inside the app never widens what a service is: only its
/// own loopback address opens ([LocalService.allowsInView]), never another
/// site, and nothing of the agent runs in that view.
library;

import '../lophius/lophius.dart' show kLophiusPort;
import '../platform/host_os_kind.dart';
import '../seo/seo_catalog.dart';

/// What a service is for, to group the list.
enum LocalServiceGroup {
  /// The language models and their helpers.
  models,

  /// Image generation.
  images,

  /// Messages, automations and search.
  connections,

  /// The SEO services (spec 2026-12-14-seo-tools-design).
  seo,

  /// Metrics and traces of the workstation.
  observability,

  /// The app's own doors.
  app,
}

/// Who keeps a service running. The app manages it from here; it never
/// becomes a child of the app's process (a container or a system unit
/// outlives the app, which is the point: closing the window does not stop
/// WhatsApp or n8n).
enum LocalServiceRunner {
  /// A Docker container (the name is the container's).
  docker,

  /// A systemd unit (the name is the unit's).
  systemd,

  /// A control script in `~/ai/scripts` (the name is the script's).
  script,

  /// A process of the app itself, or the app.
  app,

  /// Something else on the machine: Blender, the workstation's own stack.
  other,
}

/// One service on the loopback.
class LocalService {
  const LocalService({
    required this.id,
    required this.name,
    required this.port,
    required this.group,
    required this.runner,
    required this.runnerName,
    this.pagePath,
    this.hosts = const {'127.0.0.1'},
    this.ours = true,
    this.onlyOn,
    this.runnerOffLinux,
    this.runnerNameOffLinux,
    this.installId,
  });

  /// Stable id: the key of its row and of its page.
  final String id;

  final String name;

  final int port;

  final LocalServiceGroup group;

  final LocalServiceRunner runner;

  /// The container (or compose project), unit or script that runs it (as `docker ps`,
  /// `systemctl` or `~/ai/scripts` name it).
  final String runnerName;

  /// The path of its page, when it has one a person opens («/»,
  /// «/chats»). Null for an API with no page: then the app shows its
  /// state, not a page.
  final String? pagePath;

  /// The hosts its page may use. `127.0.0.1` alone, unless the service
  /// sends the browser to `localhost` by itself (Grafana's root_url).
  final Set<String> hosts;

  /// Whether the app drives it. False for what lives on the machine but
  /// belongs to someone else (the workstation's `llamacpp` container): the
  /// app shows it and opens its page, nothing more.
  final bool ours;

  /// The systems where this entry is listed at all; null is every one.
  /// For what only exists elsewhere: MLX is a Mac's, the workstation's
  /// `llamacpp` container is Linux's. A Linux service that has a stand-in
  /// on the other systems stays listed there with «Solo su Linux» (see
  /// [runsOn]); one with no meaning there is left out by this.
  final Set<HostOs>? onlyOn;

  /// Who runs it off Linux, when that differs: Ollama is a systemd unit
  /// on Linux and the person's own app on a Mac or a Windows PC.
  final LocalServiceRunner? runnerOffLinux;
  final String? runnerNameOffLinux;

  /// The id in `kInstallables` (system_install.dart) that brings this
  /// service to a machine, when the app knows one: the row offers it
  /// while the service does not answer.
  final String? installId;

  bool get hasPage => pagePath != null;

  /// Whether the «Servizi locali» page lists it on [os].
  bool shownOn(HostOs os) => onlyOn == null || onlyOn!.contains(os);

  /// Who runs it on [os].
  LocalServiceRunner runnerOn(HostOs os) =>
      os == HostOs.linux ? runner : (runnerOffLinux ?? runner);

  /// The name of what runs it on [os].
  String runnerNameOn(HostOs os) =>
      os == HostOs.linux ? runnerName : (runnerNameOffLinux ?? runnerName);

  /// Whether this service can exist on [os]. A systemd unit and the
  /// control scripts of `~/ai/scripts` are Linux's; a container runs
  /// wherever Docker does, and the app's own doors follow the app.
  bool runsOn(HostOs os) =>
      shownOn(os) &&
      (switch (runnerOn(os)) {
        LocalServiceRunner.systemd ||
        LocalServiceRunner.script => os == HostOs.linux,
        LocalServiceRunner.docker ||
        LocalServiceRunner.app ||
        LocalServiceRunner.other => true,
      });

  /// Its page: `http://<first host>:<port><path>`. Null without one.
  Uri? get pageUrl => pagePath == null
      ? null
      : Uri(scheme: 'http', host: hosts.first, port: port, path: pagePath);

  /// Whether the view of this service may go to [url]: only http, one of
  /// [hosts], this [port]; and the blank page a view starts from.
  bool allowsInView(String url) =>
      loopbackPageAllows(url, port: port, hosts: hosts);
}

/// The rule of every local page inside the app: http only, on [hosts]
/// (loopback names) and exactly [port]. A link to the internet, another
/// local port, `file:` or `javascript:` stays out.
bool loopbackPageAllows(
  String url, {
  required int port,
  Set<String> hosts = const {'127.0.0.1'},
}) {
  final u = Uri.tryParse(url.trim());
  if (u == null) return false;
  if (u.scheme == 'about') return u.path == 'blank';
  return u.scheme == 'http' &&
      hosts.contains(u.host) &&
      kLoopbackHosts.contains(u.host) &&
      u.port == port;
}

/// The names a loopback page may use. Never a LAN address.
const kLoopbackHosts = {'127.0.0.1', 'localhost'};

LocalService _seo(SeoTool t) => LocalService(
  id: 'seo.${t.id.name}',
  name: t.name,
  port: t.port!,
  group: LocalServiceGroup.seo,
  runner: LocalServiceRunner.docker,
  runnerName: 'brainiac-seo-${t.id.name}',
  pagePath: '/',
);

/// Every loopback service of the app, by group. The order is the page's.
final List<LocalService> kLocalServices = List.unmodifiable([
  // ── Models ─────────────────────────────────────────────────────────
  const LocalService(
    id: 'ollama',
    name: 'Ollama',
    port: 11434,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.systemd,
    runnerName: 'ollama.service',
    // On a Mac and on Windows it is the Ollama app, not a unit.
    runnerOffLinux: LocalServiceRunner.other,
    runnerNameOffLinux: 'Ollama',
    installId: 'ollama',
  ),
  const LocalService(
    id: 'ds4',
    name: 'DwarfStar (DS4)',
    port: 8000,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.script,
    runnerName: 'ds4ctl',
  ),
  // llama-server serves its own chat page at «/».
  const LocalService(
    id: 'qwen',
    name: 'Qwen (llama.cpp)',
    port: 8081,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.script,
    runnerName: 'qwenctl',
    pagePath: '/',
  ),
  const LocalService(
    id: 'rizzo',
    name: 'Rizzo Flow',
    port: 8017,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.script,
    runnerName: 'rizzoctl',
  ),
  const LocalService(
    id: 'llamacpp-docker',
    name: 'llama.cpp (container)',
    port: 8080,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.docker,
    runnerName: 'llamacpp',
    pagePath: '/',
    ours: false,
    onlyOn: {HostOs.linux},
  ),
  // The engines of a Mac or a Windows PC (Settings → Motore there): each
  // the person's own program, on the port that section uses.
  const LocalService(
    id: 'llama-server',
    name: 'llama.cpp (llama-server)',
    port: 8080,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.other,
    runnerName: 'llama-server',
    pagePath: '/',
    onlyOn: {HostOs.macos, HostOs.windows},
    installId: 'llamacpp',
  ),
  const LocalService(
    id: 'mlx',
    name: 'MLX (mlx_lm.server)',
    port: 8082,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.other,
    runnerName: 'mlx_lm.server',
    onlyOn: {HostOs.macos},
    installId: 'mlx',
  ),
  const LocalService(
    id: 'lmstudio',
    name: 'LM Studio',
    port: 1234,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.other,
    runnerName: 'LM Studio',
    onlyOn: {HostOs.macos, HostOs.windows},
    installId: 'lmstudio',
  ),
  // The notebook server of Lophius, on while its card (Motore) has it open.
  // No page here: its address carries a token only that card knows.
  const LocalService(
    id: 'lophius',
    name: 'Lophius (Jupyter)',
    port: kLophiusPort,
    group: LocalServiceGroup.models,
    runner: LocalServiceRunner.app,
    runnerName: 'lophius',
  ),
  // ── Images ─────────────────────────────────────────────────────────
  const LocalService(
    id: 'comfyui',
    name: 'ComfyUI',
    port: 8188,
    group: LocalServiceGroup.images,
    runner: LocalServiceRunner.docker,
    runnerName: 'comfyui',
    pagePath: '/',
    installId: 'comfyui',
  ),
  // ── Connections ────────────────────────────────────────────────────
  const LocalService(
    id: 'whatsapp',
    name: 'WhatsApp (OpenWA)',
    port: 2790,
    group: LocalServiceGroup.connections,
    runner: LocalServiceRunner.docker,
    runnerName: 'openwa-personale',
    pagePath: '/chats',
    installId: 'openwa',
  ),
  const LocalService(
    id: 'n8n',
    name: 'n8n',
    port: 5678,
    group: LocalServiceGroup.connections,
    runner: LocalServiceRunner.docker,
    runnerName: 'n8n',
    pagePath: '/',
  ),
  const LocalService(
    id: 'searxng',
    name: 'SearXNG',
    port: 8888,
    group: LocalServiceGroup.connections,
    runner: LocalServiceRunner.docker,
    runnerName: 'searxng',
    pagePath: '/',
  ),
  // ── SEO ────────────────────────────────────────────────────────────
  for (final t in kSeoTools)
    if (t.kind == SeoToolKind.service && t.port != null) _seo(t),
  // ── Observability ──────────────────────────────────────────────────
  const LocalService(
    id: 'grafana',
    name: 'Grafana',
    port: 3001,
    group: LocalServiceGroup.observability,
    runner: LocalServiceRunner.docker,
    runnerName: 'grafana',
    pagePath: '/',
    hosts: {'localhost', '127.0.0.1'},
  ),
  const LocalService(
    id: 'prometheus',
    name: 'Prometheus',
    port: 9090,
    group: LocalServiceGroup.observability,
    runner: LocalServiceRunner.docker,
    runnerName: 'prometheus',
    pagePath: '/',
  ),
  const LocalService(
    id: 'otlp',
    name: 'OpenTelemetry (OTLP)',
    port: 4318,
    group: LocalServiceGroup.observability,
    runner: LocalServiceRunner.docker,
    runnerName: 'openlit',
  ),
  // ── The app's own doors ────────────────────────────────────────────
  const LocalService(
    id: 'gateway',
    name: 'Gateway MCP',
    port: 9466,
    group: LocalServiceGroup.app,
    runner: LocalServiceRunner.app,
    runnerName: 'brainiac-gateway',
  ),
  const LocalService(
    id: 'device-link',
    name: 'Telefoni (device link)',
    port: 9465,
    group: LocalServiceGroup.app,
    runner: LocalServiceRunner.app,
    runnerName: 'DeviceLinkServer',
  ),
  const LocalService(
    id: 'metrics',
    name: 'Metriche dell\'app',
    port: 9464,
    group: LocalServiceGroup.app,
    runner: LocalServiceRunner.app,
    runnerName: 'metrics_http_server',
  ),
  const LocalService(
    id: 'blender',
    name: 'Blender (addon MCP)',
    port: 9876,
    group: LocalServiceGroup.app,
    runner: LocalServiceRunner.other,
    runnerName: 'blender',
    installId: 'blender',
  ),
]);

/// The service with [id]; null for an unknown one.
LocalService? localServiceById(String id) {
  for (final s in kLocalServices) {
    if (s.id == id) return s;
  }
  return null;
}
