/// The pictures of one web page the person named. Pure Dart, no network.
library;

import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'web_image.dart';

/// The most pictures listed for one page.
const kPageImagesMax = 40;

/// The pictures [html] shows, the ones it presents first (social preview,
/// structured data), then the largest version of each `<img>`. Icons, SVGs
/// and inline data are left out. All are [ImageRights.draft].
List<WebImage> pageImages(String html, Uri pageUrl) {
  final doc = html_parser.parse(html);
  final base =
      _resolve(pageUrl, doc.querySelector('base[href]')?.attributes['href']) ??
      pageUrl;
  final seen = <String>{};
  final out = <WebImage>[];

  void add(String? raw, {String title = '', int? width, int? height}) {
    if (out.length >= kPageImagesMax) return;
    final url = _resolve(base, raw);
    if (url == null || _notAPhoto(url)) return;
    // Declared small: an icon, a flag, a tracking pixel.
    if ((width != null && width < 120) || (height != null && height < 80)) {
      return;
    }
    if (!seen.add('$url')) return;
    out.add(
      WebImage(
        url: url,
        rights: ImageRights.draft,
        title: _short(title),
        page: '$pageUrl',
        author: pageUrl.host,
        width: width,
        height: height,
      ),
    );
  }

  for (final m in doc.querySelectorAll('meta[content]')) {
    final name = m.attributes['property'] ?? m.attributes['name'];
    if (name == 'og:image' || name == 'twitter:image') {
      add(m.attributes['content']);
    }
  }
  for (final s in doc.querySelectorAll('script[type="application/ld+json"]')) {
    try {
      _structured(jsonDecode(s.text), add, 0);
    } on FormatException {
      // Broken structured data: the <img> tags still count.
    }
  }
  for (final img in doc.querySelectorAll('img')) {
    final a = img.attributes;
    add(
      _largest(a['srcset'] ?? a['data-srcset']) ??
          _pictureSource(img) ??
          a['data-src'] ??
          a['data-lazy-src'] ??
          a['src'],
      title: a['alt'] ?? '',
      width: int.tryParse(a['width'] ?? ''),
      height: int.tryParse(a['height'] ?? ''),
    );
  }
  for (final link in doc.querySelectorAll('a[href]')) {
    final href = link.attributes['href']!;
    if (_photoPath.hasMatch(Uri.tryParse(href)?.path ?? '')) {
      add(href, title: link.text);
    }
  }
  return out;
}

/// Whether [body] is a robot check instead of the page: the site is asking
/// for a person, and the app does not pretend to be one.
bool looksLikeRobotCheck(String body) {
  final head = (body.length > 60000 ? body.substring(0, 60000) : body)
      .toLowerCase();
  return const [
    'awswaf',
    'aws-waf',
    'cf-chl',
    'cf_chl',
    'just a moment...',
    'px-captcha',
    'g-recaptcha',
    'h-captcha',
    'hcaptcha.com',
    'captcha-delivery',
    'making sure you&#39;re not a bot',
    "making sure you're not a bot",
    'verify you are human',
  ].any(head.contains);
}

final _photoPath = RegExp(r'\.(?:jpe?g|png|webp)$', caseSensitive: false);

bool _notAPhoto(Uri url) =>
    RegExp(r'\.(?:svg|ico)$', caseSensitive: false).hasMatch(url.path) ||
    RegExp(
      r'(?:^|[/_-])(?:sprite|favicon|pixel|spacer|blank)[._/-]',
      caseSensitive: false,
    ).hasMatch(url.path);

Uri? _resolve(Uri base, String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty) return null;
  final parsed = Uri.tryParse(text.replaceAll(' ', '%20'));
  if (parsed == null) return null;
  final url = base.resolveUri(parsed);
  return url.host.isNotEmpty && (url.isScheme('http') || url.isScheme('https'))
      ? url.removeFragment()
      : null;
}

String? _pictureSource(Element img) {
  final parent = img.parent;
  if (parent == null || parent.localName != 'picture') return null;
  for (final s in parent.querySelectorAll('source')) {
    if (_largest(s.attributes['srcset']) case final best?) return best;
  }
  return null;
}

/// The widest address of a `srcset`.
String? _largest(String? srcset) {
  if (srcset == null) return null;
  String? best;
  var most = -1.0;
  // A comma followed by a space separates: addresses may hold commas.
  for (final part in srcset.split(RegExp(r',\s+'))) {
    final words = part.trim().split(RegExp(r'\s+'));
    if (words.first.isEmpty || words.first.startsWith('data:')) continue;
    final size = words.length < 2
        ? 1.0
        : double.tryParse(words[1].replaceAll(RegExp(r'[wx,]'), '')) ?? 1.0;
    if (size > most) {
      most = size;
      best = words.first;
    }
  }
  return best;
}

void _structured(Object? node, void Function(String?) add, int depth) {
  if (depth > 8) return;
  if (node is List) {
    for (final n in node) {
      _structured(n, add, depth + 1);
    }
  } else if (node is Map) {
    for (final e in node.entries) {
      if (e.key == 'image' || e.key == 'photo' || e.key == 'contentUrl') {
        for (final v in e.value is List ? e.value as List : [e.value]) {
          if (v is String) add(v);
          if (v is Map && v['url'] is String) add(v['url'] as String);
        }
      }
      _structured(e.value, add, depth + 1);
    }
  }
}

String _short(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 80 ? '${t.substring(0, 80)}…' : t;
}
