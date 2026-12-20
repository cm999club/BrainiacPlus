// Re-reads what lib/core/model_catalog/image_catalog.dart claims, from the
// sources, and prints every difference (spec 2026-11-20-images-settings,
// «Testi per vuoti ed errori»). Uses the network, so it never runs in the
// gates: run it by hand before changing the catalog.
//
//   dart run tool/model_catalog_check.dart              # compare, exit 1 on a difference
//   dart run tool/model_catalog_check.dart --print-main # the values at today's `main`
//
// Public, read-only metadata only, with User-Agent BrainiacPlus and no
// token or cookie: per repository the Hugging Face API at the pinned
// revision (gated flag, each file's size and SHA-256); per file one HEAD of
// its pinned `resolve` address, never followed, to record the host of the
// first redirect (a CDN outside huggingface.co and *.hf.co shows up before
// a download meets it); per Ollama tag its manifest in registry.ollama.ai
// (config plus layers: the exact size Ollama downloads). No model file is
// ever downloaded, and signed redirect addresses are never printed.
//
// --print-main reads `main` instead of the pinned revisions and prints the
// lines that fill the entries:
//   <repo>@<main sha> <repoPath> <bytes> <sha256>
//   <tag> <bytes>

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/catalog_differences.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';

const _timeout = Duration(seconds: 30);

Future<void> main(List<String> args) async {
  final client = HttpClient()
    ..userAgent = 'BrainiacPlus'
    ..connectionTimeout = const Duration(seconds: 15);
  try {
    exitCode = args.contains('--print-main')
        ? await _printMain(client)
        : await _check(client);
  } finally {
    client.close(force: true);
  }
}

/// What the Hugging Face API says of one repository at one revision.
class _Repo {
  final String id;
  final String sha;
  final bool gated;

  /// Each LFS file by its path in the repository.
  final Map<String, RemoteFileFacts> files;

  const _Repo(this.id, this.sha, this.gated, this.files);
}

/// GET [url] as JSON, or null. Redirects are followed by hand and only on
/// the same https host (a renamed repository answers 307 with its new
/// name), at most three.
Future<Object?> _getJson(
  HttpClient client,
  Uri url, {
  Map<String, String> headers = const {},
}) async {
  var current = url;
  for (var hop = 0; hop <= 3; hop++) {
    final request = await client.getUrl(current);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(_timeout);
    if (response.isRedirect) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>();
      if (location == null) return null;
      final next = current.resolve(location);
      if (next.scheme != 'https' || next.host != current.host) return null;
      current = next;
      continue;
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(_timeout);
    if (response.statusCode != 200) {
      stderr.writeln('${current.host}${current.path}: ${response.statusCode}');
      return null;
    }
    return jsonDecode(body);
  }
  return null;
}

Future<_Repo?> _repo(HttpClient client, String repo, String revision) async {
  final Object? json;
  try {
    json = await _getJson(
      client,
      Uri.https('huggingface.co', '/api/models/$repo/revision/$revision', {
        'blobs': 'true',
      }),
    );
  } on Exception catch (e) {
    stderr.writeln('huggingface.co non risponde per $repo: $e');
    return null;
  }
  if (json is! Map) return null;
  final files = <String, RemoteFileFacts>{};
  final siblings = json['siblings'];
  if (siblings is List) {
    for (final s in siblings) {
      if (s is! Map) continue;
      final name = s['rfilename'];
      final lfs = s['lfs'];
      if (name is! String || lfs is! Map) continue;
      final size = lfs['size'];
      final sha = lfs['sha256'];
      if (size is int && sha is String) {
        files[name] = RemoteFileFacts(size, sha);
      }
    }
  }
  final gated = json['gated'];
  return _Repo(
    json['id'] is String ? json['id'] as String : repo,
    json['sha'] is String ? json['sha'] as String : '',
    gated != null && gated != false,
    files,
  );
}

/// The host of the first redirect of [url], from a HEAD that is never
/// followed; null when it is not redirected or does not answer.
Future<String?> _firstRedirectHost(HttpClient client, Uri url) async {
  try {
    final request = await client.openUrl('HEAD', url);
    request.followRedirects = false;
    final response = await request.close().timeout(_timeout);
    await response.drain<void>();
    if (!response.isRedirect) return null;
    final location = response.headers.value(HttpHeaders.locationHeader);
    return location == null ? null : url.resolve(location).host;
  } on Exception catch (e) {
    stderr.writeln('${url.host} non risponde: ${e.runtimeType}');
    return null;
  }
}

/// The exact bytes Ollama downloads for [tag]: its manifest's config plus
/// every layer.
Future<int?> _ollamaSize(HttpClient client, String tag) async {
  final colon = tag.indexOf(':');
  final name = colon < 0 ? tag : tag.substring(0, colon);
  final version = colon < 0 ? 'latest' : tag.substring(colon + 1);
  final Object? json;
  try {
    json = await _getJson(
      client,
      Uri.https('registry.ollama.ai', '/v2/library/$name/manifests/$version'),
      headers: {
        'Accept': 'application/vnd.docker.distribution.manifest.v2+json',
      },
    );
  } on Exception catch (e) {
    stderr.writeln('registry.ollama.ai non risponde per $tag: $e');
    return null;
  }
  if (json is! Map) return null;
  var total = 0;
  final config = json['config'];
  if (config is Map && config['size'] is int) total += config['size'] as int;
  final layers = json['layers'];
  if (layers is! List || layers.isEmpty) return null;
  for (final layer in layers) {
    if (layer is Map && layer['size'] is int) total += layer['size'] as int;
  }
  return total;
}

List<String> get _tags => [
  for (final e in imageCatalog)
    if (e.ollamaTag != null) e.ollamaTag!,
];

Future<int> _check(HttpClient client) async {
  final files = <String, RemoteFileFacts>{};
  final gated = <String, bool>{};
  final pairs = <(String, String)>{
    for (final e in imageCatalog)
      for (final f in e.files) (f.repo, f.revision),
  };
  for (final (repo, revision) in pairs) {
    final facts = await _repo(client, repo, revision);
    if (facts == null) continue;
    gated[repo] = facts.gated;
    if (facts.id != repo) {
      stdout.writeln('Nota: $repo su Hugging Face ora si chiama ${facts.id}');
    }
    for (final MapEntry(:key, :value) in facts.files.entries) {
      files['$repo@$revision/$key'] = value;
    }
  }
  // One HEAD per distinct file: a shared one (FLUX's VAE, qwen_3_4b) is
  // the same address in every recipe.
  final hosts = <String, String>{};
  final asked = <String>{};
  for (final e in imageCatalog) {
    for (final f in e.files) {
      if (!asked.add(remoteFileKey(f))) continue;
      final host = await _firstRedirectHost(client, f.url);
      if (host == null) continue;
      hosts[remoteFileKey(f)] = host;
      stdout.writeln('${e.id} · ${f.repoPath}: primo rimando a $host');
    }
  }
  final fileCount = asked.length;
  final sizes = <String, int>{};
  for (final tag in _tags) {
    final size = await _ollamaSize(client, tag);
    if (size != null) sizes[tag] = size;
  }
  final lines = catalogDifferences(
    imageCatalog,
    files: files,
    gatedRepos: gated,
    ollamaSizes: sizes,
    firstRedirectHosts: hosts,
  );
  for (final line in lines) {
    stdout.writeln(line);
  }
  if (lines.isEmpty) {
    stdout.writeln(
      'Nessuna differenza: $fileCount file di ${pairs.length} revisioni e '
      '${_tags.length} modelli di Ollama, come il catalogo del '
      '$imageCatalogCheckedOn.',
    );
  }
  return lines.isEmpty ? 0 : 1;
}

Future<int> _printMain(HttpClient client) async {
  var failed = false;
  final repos = <String>{
    for (final e in imageCatalog)
      for (final f in e.files) f.repo,
  };
  for (final repo in repos) {
    final facts = await _repo(client, repo, 'main');
    if (facts == null) {
      stdout.writeln('# $repo: Hugging Face non ha risposto');
      failed = true;
      continue;
    }
    if (facts.gated) stdout.writeln('# ${facts.id}: gated');
    final paths = <String>{
      for (final e in imageCatalog)
        for (final f in e.files)
          if (f.repo == repo) f.repoPath,
    };
    for (final path in paths) {
      final file = facts.files[path];
      if (file == null) {
        stdout.writeln("# ${facts.id}@${facts.sha} $path: non c'è");
        failed = true;
      } else {
        stdout.writeln(
          '${facts.id}@${facts.sha} $path ${file.bytes} ${file.sha256}',
        );
      }
    }
  }
  for (final tag in _tags) {
    final size = await _ollamaSize(client, tag);
    if (size == null) {
      stdout.writeln("# $tag: non c'è nel registro di Ollama");
      failed = true;
    } else {
      stdout.writeln('$tag $size');
    }
  }
  return failed ? 1 : 0;
}
