/// Where every picture saved from the web came from:
/// `<project>/.brainiac/images.json`, written only by the app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../services/bookkeeping_io.dart';
import 'web_image.dart';

/// The file, relative to the project.
const kImageCreditsPath = '.brainiac/images.json';

class ImageCredit {
  const ImageCredit({
    required this.file,
    required this.sha256,
    required this.rights,
    this.url = '',
    this.page = '',
    this.title = '',
    this.author = '',
    this.license = '',
    this.licenseUrl = '',
    this.savedAt = '',
  });

  /// Relative to the project, with `/` on every system.
  final String file;

  /// Of the saved bytes: a file replaced since is no longer this picture.
  final String sha256;
  final ImageRights rights;
  final String url;
  final String page;
  final String title;
  final String author;
  final String license;
  final String licenseUrl;
  final String savedAt;

  ImageCredit withRights(ImageRights rights) => ImageCredit(
    file: file,
    sha256: sha256,
    rights: rights,
    url: url,
    page: page,
    title: title,
    author: author,
    license: license,
    licenseUrl: licenseUrl,
    savedAt: savedAt,
  );

  Map<String, String> toJson() => {
    'file': file,
    'rights': rights.name,
    if (title.isNotEmpty) 'title': title,
    if (author.isNotEmpty) 'author': author,
    if (license.isNotEmpty) 'license': license,
    if (licenseUrl.isNotEmpty) 'licenseUrl': licenseUrl,
    if (page.isNotEmpty) 'page': page,
    if (url.isNotEmpty) 'url': url,
    if (savedAt.isNotEmpty) 'savedAt': savedAt,
    'sha256': sha256,
  };

  static ImageCredit? fromJson(Object? json) {
    if (json is! Map) return null;
    String s(String key) => json[key] is String ? json[key] as String : '';
    if (s('file').isEmpty) return null;
    return ImageCredit(
      file: s('file'),
      sha256: s('sha256'),
      // An unknown word is the careful reading.
      rights: ImageRights.values.asNameMap()[s('rights')] ?? ImageRights.draft,
      url: s('url'),
      page: s('page'),
      title: s('title'),
      author: s('author'),
      license: s('license'),
      licenseUrl: s('licenseUrl'),
      savedAt: s('savedAt'),
    );
  }
}

/// The credits of the project in [root]; empty when there are none or the
/// file cannot be read.
List<ImageCredit> readImageCredits(String root) {
  try {
    final file = File(p.join(root, '.brainiac', 'images.json'));
    if (isOffLimitsToReaders(file.path) || !file.existsSync()) return const [];
    final json = jsonDecode(file.readAsStringSync());
    final list = json is Map ? json['images'] : null;
    return [
      if (list is List)
        for (final e in list) ?ImageCredit.fromJson(e),
    ];
  } on FileSystemException {
    return const [];
  } on FormatException {
    return const [];
  }
}

/// Replaces the credits of the project in [root]. Throws like
/// [writeBookkeepingFile].
void writeImageCredits(String root, List<ImageCredit> credits) =>
    writeBookkeepingFile(
      p.join(root, '.brainiac', 'images.json'),
      '${const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'images': [for (final c in credits) c.toJson()],
      })}\n',
    );

/// Adds [added]: a file named again takes the new credit.
void addImageCredits(String root, List<ImageCredit> added) {
  final names = {for (final c in added) c.file};
  writeImageCredits(root, [
    for (final c in readImageCredits(root))
      if (!names.contains(c.file)) c,
    ...added,
  ]);
}

/// The pictures of the project in [root] still to replace or authorise
/// before it goes online: a file removed or replaced since is not one.
List<ImageCredit> draftImages(String root) => [
  for (final c in readImageCredits(root))
    if (c.rights == ImageRights.draft && _stillThere(root, c)) c,
];

bool _stillThere(String root, ImageCredit credit) {
  final path = p.normalize(p.joinAll([root, ...credit.file.split('/')]));
  if (!p.isWithin(root, path)) return false;
  try {
    final file = File(path);
    return file.existsSync() &&
        '${sha256.convert(file.readAsBytesSync())}' == credit.sha256;
  } on FileSystemException {
    // There, but unreadable: it still counts.
    return true;
  }
}

/// The warning the person reads before the project leaves this computer;
/// empty when no picture asks for one.
String draftImagesNote(List<ImageCredit> drafts) {
  if (drafts.isEmpty) return '';
  final names = drafts.take(4).map((c) => c.file).join(', ');
  final more = drafts.length > 4 ? ' e altre ${drafts.length - 4}' : '';
  return drafts.length == 1
      ? 'Attenzione: 1 immagine presa da un sito è solo per la bozza, da '
            'sostituire o autorizzare prima di metterla online ($names).'
      : 'Attenzione: ${drafts.length} immagini prese da altri siti sono solo '
            'per la bozza, da sostituire o autorizzare prima di metterle '
            'online ($names$more).';
}
