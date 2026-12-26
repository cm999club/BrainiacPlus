/// The two libraries of free pictures that need no key: Wikimedia Commons
/// and Openverse. Addresses and parsers only, no network.
library;

import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import 'web_image.dart';

/// The longest side asked for: enough for a full-width picture on a page.
/// One of the widths Wikimedia keeps ready.
const kWebImageMaxSide = 1920;

/// Commons, photos only, wide enough for a page.
Uri commonsSearchUrl(String query, {int limit = 10}) =>
    Uri.https('commons.wikimedia.org', '/w/api.php', {
      'action': 'query',
      'format': 'json',
      'generator': 'search',
      'gsrnamespace': '6',
      'gsrsearch': 'filetype:bitmap filew:>900 $query',
      'gsrlimit': '$limit',
      'prop': 'imageinfo',
      'iiprop': 'url|size|mime|extmetadata',
      'iiurlwidth': '$kWebImageMaxSide',
      'iiextmetadatafilter': 'LicenseShortName|LicenseUrl|Artist',
    });

/// Openverse, only licences that allow a commercial site and a crop.
/// Without an account it answers a handful of searches a day: the second
/// choice, not the first.
Uri openverseSearchUrl(String query, {int limit = 10}) =>
    Uri.https('api.openverse.org', '/v1/images/', {
      'q': query,
      'license_type': 'commercial,modification',
      'category': 'photograph',
      'page_size': '$limit',
    });

/// What Commons found, in its order. A file without a licence is left out.
List<WebImage> parseCommons(String body) {
  final root = _json(body);
  final query = root is Map ? root['query'] : null;
  final pages = query is Map ? query['pages'] : null;
  if (pages is! Map) return const [];
  final sorted = [
    for (final p in pages.values)
      if (p is Map) p,
  ]..sort((a, b) => _int(a['index']).compareTo(_int(b['index'])));
  final out = <WebImage>[];
  for (final page in sorted) {
    final infos = page['imageinfo'];
    if (infos is! List || infos.isEmpty || infos.first is! Map) continue;
    final info = infos.first as Map;
    final meta = info['extmetadata'];
    String field(String name) {
      final f = meta is Map ? meta[name] : null;
      return f is Map ? plainText('${f['value'] ?? ''}') : '';
    }

    final license = field('LicenseShortName');
    final url = _web('${info['thumburl'] ?? info['url'] ?? ''}');
    if (license.isEmpty || url == null) continue;
    out.add(
      WebImage(
        url: url,
        rights: ImageRights.free,
        title: '${page['title'] ?? ''}'
            .replaceFirst('File:', '')
            .replaceFirst(RegExp(r'\.\w{3,4}$'), ''),
        page: '${info['descriptionurl'] ?? ''}',
        author: field('Artist'),
        license: license,
        licenseUrl: field('LicenseUrl'),
        width: _intOrNull(info['width']),
        height: _intOrNull(info['height']),
      ),
    );
  }
  return out;
}

/// Whether Commons answered that it could not search, which it does with a
/// good HTTP status: not the same as having found nothing.
bool commonsFailed(String body) {
  final root = _json(body);
  return root is! Map || root['error'] != null;
}

/// What Openverse found, in its order.
List<WebImage> parseOpenverse(String body) {
  final root = _json(body);
  final results = root is Map ? root['results'] : null;
  if (results is! List) return const [];
  final out = <WebImage>[];
  for (final r in results) {
    if (r is! Map) continue;
    final url = _web('${r['url'] ?? ''}');
    final license = openverseLicense(
      '${r['license'] ?? ''}',
      '${r['license_version'] ?? ''}',
    );
    if (url == null || license == null) continue;
    out.add(
      WebImage(
        url: url,
        rights: ImageRights.free,
        title: plainText('${r['title'] ?? ''}'),
        page: '${r['foreign_landing_url'] ?? ''}',
        author: plainText('${r['creator'] ?? ''}'),
        license: license,
        licenseUrl: '${r['license_url'] ?? ''}',
        width: _intOrNull(r['width']),
        height: _intOrNull(r['height']),
      ),
    );
  }
  return out;
}

/// An Openverse licence code as people write it, or null when it does not
/// allow a commercial site or a change (NC, ND, unknown).
String? openverseLicense(String code, String version) =>
    switch (code.toLowerCase()) {
      'cc0' => 'CC0',
      'pdm' => 'Public domain',
      'by' => 'CC BY $version'.trim(),
      'by-sa' => 'CC BY-SA $version'.trim(),
      _ => null,
    };

/// [html] as one line of text: authors come with links around them.
String plainText(String html) => (html_parser.parseFragment(html).text ?? '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Object? _json(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

Uri? _web(String url) {
  final u = Uri.tryParse(url);
  return u != null &&
          u.host.isNotEmpty &&
          (u.isScheme('https') || u.isScheme('http'))
      ? u
      : null;
}

int _int(Object? v) => v is num ? v.toInt() : 0;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
