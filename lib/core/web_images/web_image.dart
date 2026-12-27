/// Pictures from the web for a project (spec 2026-12-26-web-images-design):
/// what a found picture is, and where a saved one came from. Pure Dart.
library;

/// Whether a picture may go out with the project.
enum ImageRights {
  /// A free licence, kept with its author.
  free,

  /// From a page of someone else: fine as a placeholder on this computer, to
  /// replace or get authorised before the project goes online.
  draft,

  /// A [draft] the person said they may use.
  cleared,

  /// A file the person put in the project, with no web page named.
  own,
}

/// A picture found by a search or on a page, not saved yet.
class WebImage {
  const WebImage({
    required this.url,
    required this.rights,
    this.title = '',
    this.page = '',
    this.author = '',
    this.license = '',
    this.licenseUrl = '',
    this.width,
    this.height,
  });

  /// The address of the picture itself.
  final Uri url;
  final ImageRights rights;
  final String title;

  /// The page that shows it, for a person to open.
  final String page;
  final String author;
  final String license;
  final String licenseUrl;
  final int? width;
  final int? height;

  String get size => width == null || height == null ? '' : '$width×$height';

  /// Who made it and under which licence, in one line.
  String get credit => [
    if (author.isNotEmpty) author,
    if (license.isNotEmpty) license,
  ].join(', ');
}
