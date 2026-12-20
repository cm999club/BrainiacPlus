/// The catalogue of MCP servers: the official MCP Registry
/// (`registry.modelcontextprotocol.io`, API v0; spec
/// 2026-12-08-mcp-catalog-remote). Read only when the person opens the
/// catalogue or searches, anonymously: a search sends the words typed and
/// nothing about the machine. No icon of the registry is loaded (an image
/// from any host would tell it the person's address): the page draws its
/// own ([McpBrand]).
///
/// The registry is open: anyone publishes in it. So nothing from it is
/// trusted. A server becomes a draft for the add form, with its version
/// pinned, untrusted like every server, and nothing runs before the person
/// adds it.
library;

import 'dart:convert';
import 'dart:io';

import 'mcp_server_config.dart';

/// One value the server asks for: an environment variable, a header, an
/// argument.
class McpCatalogInput {
  const McpCatalogInput({
    required this.name,
    this.description = '',
    this.required = false,
    this.secret = false,
    this.value,
    this.defaultValue,
  });

  final String name;
  final String description;
  final bool required;
  final bool secret;

  /// A fixed value; may hold `{placeholders}`.
  final String? value;
  final String? defaultValue;

  static McpCatalogInput? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    if (name is! String || name.isEmpty) return null;
    String? str(String k) => raw[k] is String ? raw[k] as String : null;
    return McpCatalogInput(
      name: name,
      description: str('description') ?? '',
      required: raw['isRequired'] == true,
      secret: raw['isSecret'] == true,
      value: str('value'),
      defaultValue: str('default'),
    );
  }
}

/// One argument of a package: positional (`value` or `valueHint`) or named
/// (`--flag value`).
class McpCatalogArgument {
  const McpCatalogArgument({
    required this.named,
    this.name,
    this.value,
    this.valueHint,
    this.required = false,
  });

  final bool named;
  final String? name;
  final String? value;
  final String? valueHint;
  final bool required;

  static McpCatalogArgument? tryParse(Object? raw) {
    if (raw is! Map) return null;
    String? str(String k) => raw[k] is String ? raw[k] as String : null;
    final type = raw['type'];
    final value = str('value') ?? str('default');
    return McpCatalogArgument(
      named: type == 'named',
      name: str('name'),
      value: value,
      valueHint: str('valueHint'),
      required: raw['isRequired'] == true,
    );
  }

  /// The argv words, with `<hint>` where the person has to write a value.
  /// An optional argument without a value is left out.
  List<String> words() {
    final v = value ?? (required ? '<${valueHint ?? name ?? 'valore'}>' : null);
    if (named) {
      final n = name;
      if (n == null) return const [];
      if (v == null) return required ? [n] : const [];
      return [n, v];
    }
    return v == null ? const [] : [v];
  }
}

/// How a package runs: npm (`npx`), PyPI (`uvx`); others the app does not
/// launch yet.
enum McpPackageKind { npm, pypi, other }

class McpCatalogPackage {
  const McpCatalogPackage({
    required this.kind,
    required this.registryType,
    required this.identifier,
    required this.version,
    required this.stdio,
    this.env = const [],
    this.arguments = const [],
  });

  final McpPackageKind kind;
  final String registryType;
  final String identifier;
  final String? version;

  /// Whether it speaks over stdin/stdout: the only way a package runs here.
  final bool stdio;
  final List<McpCatalogInput> env;
  final List<McpCatalogArgument> arguments;

  bool get runnable => kind != McpPackageKind.other && stdio && version != null;

  static McpCatalogPackage? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['registryType'];
    final id = raw['identifier'];
    if (type is! String || id is! String || id.isEmpty) return null;
    final transport = raw['transport'];
    final version = raw['version'];
    return McpCatalogPackage(
      kind: switch (type) {
        'npm' => McpPackageKind.npm,
        'pypi' => McpPackageKind.pypi,
        _ => McpPackageKind.other,
      },
      registryType: type,
      identifier: id,
      // Una versione vera, non un intervallo: viene fissata.
      version: version is String && _exactVersion.hasMatch(version)
          ? version
          : null,
      stdio: transport is Map && transport['type'] == 'stdio',
      env: [
        for (final e in (raw['environmentVariables'] as List? ?? const []))
          ?McpCatalogInput.tryParse(e),
      ],
      arguments: [
        for (final a in (raw['packageArguments'] as List? ?? const []))
          ?McpCatalogArgument.tryParse(a),
      ],
    );
  }

  static final _exactVersion = RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+_-]*$');
}

class McpCatalogRemote {
  const McpCatalogRemote({
    required this.type,
    required this.url,
    this.headers = const [],
  });

  final String type;
  final String url;
  final List<McpCatalogInput> headers;

  /// Streamable HTTP on an address the app opens; the old SSE no.
  bool get usable =>
      type == 'streamable-http' && remoteUrlRefusal(url) == null && !_templated;

  /// An address with `{variables}` the person would fill: not yet.
  bool get _templated => url.contains('{');

  static McpCatalogRemote? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final type = raw['type'];
    final url = raw['url'];
    if (type is! String || url is! String) return null;
    return McpCatalogRemote(
      type: type,
      url: url,
      headers: [
        for (final h in (raw['headers'] as List? ?? const []))
          ?McpCatalogInput.tryParse(h),
      ],
    );
  }
}

/// One server of the registry, at its latest version.
class McpCatalogEntry {
  const McpCatalogEntry({
    required this.name,
    required this.version,
    this.title,
    this.description = '',
    this.repository,
    this.website,
    this.packages = const [],
    this.remotes = const [],
  });

  /// Reverse-DNS name, `io.github.owner/server`: who published it.
  final String name;
  final String version;
  final String? title;
  final String description;
  final String? repository;
  final String? website;
  final List<McpCatalogPackage> packages;
  final List<McpCatalogRemote> remotes;

  /// The name to show: its title, or the last part of [name].
  String get displayName => (title?.trim().isNotEmpty ?? false)
      ? title!.trim()
      : name.split('/').last;

  /// Who published it: the part of [name] before the slash.
  String get publisher => name.contains('/') ? name.split('/').first : name;

  McpCatalogPackage? get package =>
      packages.where((p) => p.runnable).firstOrNull;
  McpCatalogRemote? get remote => remotes.where((r) => r.usable).firstOrNull;

  /// Whether the app can add it: a package it launches, or a remote it opens.
  bool get addable => package != null || remote != null;

  static McpCatalogEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final server = raw['server'];
    if (server is! Map) return null;
    final meta = raw['_meta'];
    final official = meta is Map
        ? meta['io.modelcontextprotocol.registry/official']
        : null;
    // Un server ritirato o cancellato non si offre.
    if (official is Map &&
        official['status'] != null &&
        official['status'] != 'active') {
      return null;
    }
    final name = server['name'];
    final version = server['version'];
    if (name is! String || version is! String) return null;
    final repo = server['repository'];
    String? str(String k) => server[k] is String ? server[k] as String : null;
    return McpCatalogEntry(
      name: name,
      version: version,
      title: str('title'),
      description: str('description') ?? '',
      repository: repo is Map && repo['url'] is String
          ? repo['url'] as String
          : null,
      website: str('websiteUrl'),
      packages: [
        for (final p in (server['packages'] as List? ?? const []))
          ?McpCatalogPackage.tryParse(p),
      ],
      remotes: [
        for (final r in (server['remotes'] as List? ?? const []))
          ?McpCatalogRemote.tryParse(r),
      ],
    );
  }
}

/// A draft for the add form, and the values it must have before adding.
typedef McpCatalogDraft = ({McpServerConfig config, Set<String> required});

/// The server name a catalogue entry gets: the last part of its name, made
/// of letters, digits, `-` and `_`, and not one of [taken].
String mcpCatalogServerName(McpCatalogEntry e, Set<String> taken) {
  var base = e.name
      .split('/')
      .last
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  if (base.endsWith('-mcp') && base.length > 4) {
    base = base.substring(0, base.length - 4);
  }
  if (base.startsWith('mcp-') && base.length > 4) base = base.substring(4);
  if (base.isEmpty) base = 'server';
  var name = base;
  for (var i = 2; taken.contains(name); i++) {
    name = '$base-$i';
  }
  return name;
}

/// [e] as a server to add: a remote when [preferRemote] (or when it has no
/// package), else its package with the version pinned. Null when the app
/// can add neither. Untrusted, like every server.
McpCatalogDraft? mcpCatalogDraft(
  McpCatalogEntry e, {
  required Set<String> taken,
  bool preferRemote = false,
}) {
  final package = e.package;
  final remote = e.remote;
  final name = mcpCatalogServerName(e, taken);
  if (remote != null && (preferRemote || package == null)) {
    final headers = <String, String>{};
    final required = <String>{};
    for (final h in remote.headers) {
      // Un valore fisso con un segnaposto («Bearer {token}») resta da
      // scrivere: si lascia vuoto, e il modulo lo chiede se serve.
      final fixed = h.value;
      headers[h.name] = fixed != null && !fixed.contains('{') ? fixed : '';
      if (h.required) required.add(h.name);
    }
    return (
      config: McpServerConfig(
        name: name,
        command: '',
        url: remote.url,
        headers: headers,
      ),
      required: required,
    );
  }
  if (package == null) return null;
  final env = <String, String>{};
  final required = <String>{};
  for (final v in package.env) {
    final fixed = v.value ?? v.defaultValue;
    if (!v.required && fixed == null && !v.secret) continue;
    env[v.name] = fixed != null && !fixed.contains('{') ? fixed : '';
    if (v.required) required.add(v.name);
  }
  final words = [for (final a in package.arguments) ...a.words()];
  final config = switch (package.kind) {
    McpPackageKind.npm => McpServerConfig(
      name: name,
      command: 'npx',
      args: ['-y', '${package.identifier}@${package.version}', ...words],
      env: env,
    ),
    McpPackageKind.pypi => McpServerConfig(
      name: name,
      command: 'uvx',
      args: ['${package.identifier}==${package.version}', ...words],
      env: env,
    ),
    McpPackageKind.other => null,
  };
  return config == null ? null : (config: config, required: required);
}

/// One page of a search.
typedef McpCatalogResults = ({List<McpCatalogEntry> entries, String? next});

/// One GET within the timeout: the status and the body.
typedef CatalogGet = Future<({int status, String body})> Function(Uri url);

/// The registry's client: search and next page. Never throws: a registry
/// that does not answer is a null.
class McpCatalogClient {
  McpCatalogClient({CatalogGet? get}) : _get = get ?? _ioGet;

  static final base = Uri.parse('https://registry.modelcontextprotocol.io');

  final CatalogGet _get;

  static const pageSize = 30;

  Uri searchUrl(String query, {String? cursor}) => base.replace(
    path: '/v0/servers',
    queryParameters: {
      'limit': '$pageSize',
      'version': 'latest',
      if (query.trim().isNotEmpty) 'search': query.trim(),
      'cursor': ?cursor,
    },
  );

  Future<McpCatalogResults?> search(String query, {String? cursor}) async {
    try {
      final r = await _get(searchUrl(query, cursor: cursor));
      if (r.status != 200) return null;
      return parseCatalogPage(r.body);
    } catch (_) {
      return null;
    }
  }

  static Future<({int status, String body})> _ioGet(Uri url) async {
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'BrainiacPlus';
    try {
      final request = await http.getUrl(url);
      request
        ..followRedirects = false
        ..headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 4 * 1024 * 1024) {
          return (status: 413, body: '');
        }
      }
      return (status: response.statusCode, body: utf8.decode(bytes));
    } finally {
      http.close(force: true);
    }
  }
}

/// A page of the registry's answer; null when it is not one.
McpCatalogResults? parseCatalogPage(String body) {
  try {
    final raw = jsonDecode(body);
    if (raw is! Map || raw['servers'] is! List) return null;
    final meta = raw['metadata'];
    final next = meta is Map ? meta['nextCursor'] : null;
    return (
      entries: [
        for (final s in raw['servers'] as List) ?McpCatalogEntry.tryParse(s),
      ],
      next: next is String && next.isNotEmpty ? next : null,
    );
  } catch (_) {
    return null;
  }
}
