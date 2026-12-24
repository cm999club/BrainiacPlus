import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../external_tools.dart';

/// Asks the registries for the newest published version of a package.
///
/// Only when the person opens the page or presses «Controlla ora». What
/// goes out is the package's name, like `npx` and `uvx` do at every start:
/// nothing about the machine, no version in use, a plain `BrainiacPlus`
/// client name. Only the four hosts below, never a redirect elsewhere.
class ToolRegistryClient {
  ToolRegistryClient({
    HttpClient Function()? httpClient,
    Uri Function(Uri url)? route,
    this.timeout = const Duration(seconds: 15),
  }) : _http = httpClient ?? HttpClient.new,
       _route = route ?? _same;

  final HttpClient Function() _http;

  /// Where a request really goes: the registry, except in the tests.
  final Uri Function(Uri url) _route;
  final Duration timeout;

  static Uri _same(Uri url) => url;

  /// PyPI answers with every file of every release: some MB for old
  /// projects.
  static const maxBytes = 24 << 20;

  static Uri askUrl(ToolSource s) => switch (s.registry) {
    ToolRegistry.npm => Uri.parse(
      'https://registry.npmjs.org/${s.name.replaceAll('/', '%2F')}/latest',
    ),
    ToolRegistry.pypi => Uri.https('pypi.org', '/pypi/${s.name}/json'),
    ToolRegistry.crates => Uri.https('crates.io', '/api/v1/crates/${s.name}'),
    ToolRegistry.github => Uri.https(
      'github.com',
      '/${s.name}/releases/latest',
    ),
  };

  /// The newest stable version of [s]; null when the registry does not
  /// answer or says something that is not a version.
  Future<String?> latest(ToolSource s) async {
    final client = _http()
      ..userAgent = 'BrainiacPlus'
      ..connectionTimeout = timeout;
    try {
      return await _ask(client, s).timeout(timeout * 2);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _ask(HttpClient client, ToolSource s) async {
    final github = s.registry == ToolRegistry.github;
    final url = _route(askUrl(s));
    final req = await (github ? client.headUrl(url) : client.getUrl(url));
    req.followRedirects = false;
    final res = await req.close();
    if (github) {
      // The answer is the redirect itself: no API, no hourly limit.
      await res.drain<void>();
      return versionFromReleaseLocation(
        s.name,
        res.headers.value(HttpHeaders.locationHeader),
      );
    }
    if (res.statusCode != HttpStatus.ok) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in res) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) return null;
    }
    return versionFromRegistry(
      s.registry,
      jsonDecode(utf8.decode(bytes.takeBytes())),
    );
  }
}

/// The newest version in a registry's answer. npm's `latest` tag, PyPI's
/// current release (a withdrawn one is no answer), crates' newest stable.
String? versionFromRegistry(ToolRegistry registry, Object? json) {
  if (json is! Map) return null;
  final Object? v;
  switch (registry) {
    case ToolRegistry.npm:
      v = json['deprecated'] is String ? null : json['version'];
    case ToolRegistry.pypi:
      final info = json['info'];
      v = info is Map && info['yanked'] != true ? info['version'] : null;
    case ToolRegistry.crates:
      final crate = json['crate'];
      v = crate is Map ? crate['max_stable_version'] : null;
    case ToolRegistry.github:
      return null;
  }
  return v is String && isToolVersion(v) ? v : null;
}

/// The version of the release page `releases/latest` of [repo] points to.
/// Projects name their tags `v1.2.3`, `lychee-v1.2.3` or `n8n@1.2.3`: the
/// name before the number goes.
String? versionFromReleaseLocation(String repo, String? location) {
  final uri = Uri.tryParse(location ?? '');
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
    return null;
  }
  // A repository that moved answers with its new name: same project.
  final s = uri.pathSegments;
  if (s.length != 5 || s[2] != 'releases' || s[3] != 'tag') return null;
  final v = s[4].replaceFirst(RegExp(r'^[A-Za-z][A-Za-z0-9_]*[@-]'), '');
  final plain = v.startsWith('v') ? v.substring(1) : v;
  return isToolVersion(plain) ? plain : null;
}
