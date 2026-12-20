/// What `tool/model_catalog_check.dart` found against the catalog, in one
/// Italian line per difference.
///
/// Pure Dart: the tool does the network, this compares, so the comparison
/// is tested without one.
library;

import 'model_catalog_entry.dart';

/// What Hugging Face says of one file at its pinned revision.
class RemoteFileFacts {
  const RemoteFileFacts(this.bytes, this.sha256);
  final int bytes;
  final String sha256;
}

/// The key every map of [catalogDifferences] uses for a file:
/// `<repo>@<revision>/<repoPath>`.
String remoteFileKey(ModelFile file) =>
    '${file.repo}@${file.revision}/${file.repoPath}';

String _short(String hex) => '${hex.length > 8 ? hex.substring(0, 8) : hex}…';

/// One line per difference between [entries] and what the sources say,
/// entry by entry: a gated repository, then each file (missing at its
/// revision, another size, another SHA-256, a first redirect outside
/// huggingface.co and *.hf.co), then the Ollama tag (absent from the
/// registry, or another exact layer sum). Empty when everything matches.
///
/// [files] and [firstRedirectHosts] are keyed by [remoteFileKey];
/// [gatedRepos] by repository; [ollamaSizes] by tag.
List<String> catalogDifferences(
  List<ModelCatalogEntry> entries, {
  required Map<String, RemoteFileFacts> files,
  required Map<String, bool> gatedRepos,
  required Map<String, int> ollamaSizes,
  Map<String, String> firstRedirectHosts = const {},
}) {
  final lines = <String>[];
  for (final entry in entries) {
    final repos = <String>{for (final f in entry.files) f.repo};
    for (final repo in repos) {
      if (gatedRepos[repo] ?? false) {
        lines.add('${entry.id}: il repo $repo è gated');
      }
    }
    for (final file in entry.files) {
      final key = remoteFileKey(file);
      final where = '${entry.id} · ${file.repoPath}';
      final facts = files[key];
      if (facts == null) {
        lines.add("$where: non c'è alla revisione ${_short(file.revision)}");
      } else {
        if (facts.bytes != file.bytes) {
          lines.add(
            '$where: ${file.bytes} byte nel catalogo, ${facts.bytes} su '
            'Hugging Face',
          );
        }
        if (facts.sha256 != file.sha256) {
          lines.add(
            '$where: SHA-256 diverso (catalogo ${_short(file.sha256)}, '
            'Hugging Face ${_short(facts.sha256)})',
          );
        }
      }
      final host = firstRedirectHosts[key];
      if (host != null && !allowedDownloadHost(host)) {
        lines.add('$where: rimanda a $host, fuori da huggingface.co e *.hf.co');
      }
    }
    final tag = entry.ollamaTag;
    if (tag != null) {
      final size = ollamaSizes[tag];
      if (size == null) {
        lines.add("$tag: non c'è nel registro di Ollama");
      } else if (size != entry.downloadBytes) {
        lines.add(
          '$tag: ${entry.downloadBytes} byte nel catalogo, $size nel '
          'registro di Ollama',
        );
      }
    }
  }
  return lines;
}
