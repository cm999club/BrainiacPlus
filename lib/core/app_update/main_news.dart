/// Cosa è già nel main del repository pubblico e non ancora nella versione
/// che si guarda. Dart puro: la richiesta sta in `io/app_updater.dart`.
///
/// Una pull request unita è codice, non un pacchetto: qui si dice soltanto
/// che c'è. Chi la vuole subito passa al canale beta, che ne fa un pacchetto.
library;

import 'dart:convert';

import 'app_update.dart';

/// Una pull request unita nel main.
class MergedPull {
  const MergedPull(this.number, this.title);

  final int number;

  /// Il titolo, senza il prefisso dei commit («feat: »).
  final String title;

  @override
  bool operator ==(Object other) =>
      other is MergedPull && other.number == number && other.title == title;

  @override
  int get hashCode => Object.hash(number, title);

  @override
  String toString() => '#$number $title';
}

/// Il confronto fra una versione ([base]) e il main.
class MainNews {
  const MainNews({required this.base, this.commits = 0, this.pulls = const []});

  /// Il tag o il commit da cui si conta.
  final String base;

  /// Quanti commit il main ha in più; 0 anche quando cambiano solo i
  /// documenti, che non arrivano in nessun pacchetto.
  final int commits;

  /// Le pull request unite, dalla più nuova.
  final List<MergedPull> pulls;

  bool get isEmpty => commits == 0;

  /// Il numero da mostrare: le pull request, o i commit se nessuna si legge.
  int get count => pulls.isEmpty ? commits : pulls.length;

  /// La pagina del confronto.
  Uri get page =>
      Uri.parse('https://github.com/$kReleaseRepo/compare/$base...main');
}

/// Un tag di versione o un commit intero: niente altro finisce in un
/// indirizzo.
final _baseShape = RegExp(
  r'^(?:v\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?|[0-9a-f]{40})$',
);

/// Dove si chiede il confronto di [base] col main; null se [base] non è un
/// tag di versione o un commit.
Uri? mainCompareUrl(String base) => _baseShape.hasMatch(base)
    ? Uri.parse(
        'https://api.github.com/repos/$kReleaseRepo/compare/$base...main',
      )
    : null;

final _mergeCommit = RegExp(r'^Merge pull request #(\d+) from ');
final _squashCommit = RegExp(r'^(.+) \(#(\d+)\)$');
final _commitPrefix = RegExp(r'^[a-z]+(?:\([^)]*\))?!?: +');

/// Caratteri di controllo e di direzione: il titolo lo scrive chi apre la
/// pull request, qui è solo testo da mostrare.
final _unprintable = RegExp(
  '[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]',
);

/// Il titolo più lungo che si tiene.
const _maxTitle = 160;

String _cleanTitle(String raw) {
  final title = raw
      .replaceAll(_unprintable, ' ')
      .trim()
      .replaceFirst(_commitPrefix, '');
  final runes = title.runes;
  return runes.length <= _maxTitle
      ? title
      : '${String.fromCharCodes(runes.take(_maxTitle))}…';
}

MergedPull? _pullOf(String message) {
  final lines = message.split('\n');
  final merge = _mergeCommit.firstMatch(lines.first);
  if (merge != null) {
    final title = lines
        .skip(1)
        .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
    return MergedPull(int.parse(merge.group(1)!), _cleanTitle(title));
  }
  final squash = _squashCommit.firstMatch(lines.first.trim());
  if (squash == null) return null;
  return MergedPull(int.parse(squash.group(2)!), _cleanTitle(squash.group(1)!));
}

/// I file che il workflow `beta-release` ignora (`paths-ignore`): da soli non
/// fanno un pacchetto.
bool _isDocument(String path) =>
    path.startsWith('docs/') ||
    path.startsWith('.claude/') ||
    path.endsWith('.md');

/// L'elenco dei file dell'API si ferma qui: pieno, può mancarne qualcuno.
const _maxListedFiles = 300;

/// Legge la risposta dell'API di confronto. [FormatException] se non ha la
/// forma attesa.
MainNews parseMainNews(String json, {required String base}) {
  final body = jsonDecode(json);
  if (body is! Map || body['ahead_by'] is! int) {
    throw const FormatException('non è un confronto');
  }
  final files = body['files'];
  final onlyDocuments =
      files is List &&
      files.isNotEmpty &&
      files.length < _maxListedFiles &&
      files.every(
        (f) =>
            f is Map &&
            f['filename'] is String &&
            _isDocument(f['filename'] as String),
      );
  final ahead = body['ahead_by'] as int;
  if (ahead <= 0 || onlyDocuments) return MainNews(base: base);
  final pulls = <int, MergedPull>{};
  final commits = body['commits'];
  if (commits is List) {
    for (final c in commits.reversed) {
      final message = c is Map && c['commit'] is Map
          ? (c['commit'] as Map)['message']
          : null;
      if (message is! String) continue;
      final pull = _pullOf(message);
      if (pull != null) pulls.putIfAbsent(pull.number, () => pull);
    }
  }
  return MainNews(
    base: base,
    commits: ahead,
    pulls: List.unmodifiable(pulls.values),
  );
}
