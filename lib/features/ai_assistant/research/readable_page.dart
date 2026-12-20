import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// A web page reduced to what a model can read: its title and the main
/// text, with headings, lists, code and links kept and menus, scripts and
/// styles gone. The `fetch` tool used to hand the model the raw body cut
/// at 8000 characters — on most sites that was the `<head>` alone.
class ReadablePage {
  final String url;
  final String title;
  final String text;

  const ReadablePage({
    required this.url,
    required this.title,
    required this.text,
  });

  /// The page as the `fetch` tool shows it: title, address, text. A page
  /// with no text says so, instead of showing the model an empty page.
  String render() {
    final body = text.isEmpty
        ? '(no readable text: the page is empty or built by JavaScript)'
        : text;
    return [
      if (title.isNotEmpty) '# $title',
      url,
      '',
      body,
    ].join('\n').trimRight();
  }
}

/// Elements that never carry the page's content. `aside` and `form` are
/// not here: a callout lives in `aside`, and legacy sites wrap their whole
/// body in one `form`. `aside` is dropped only outside the content.
const _dropped = [
  'script',
  'style',
  'noscript',
  'svg',
  'nav',
  'iframe',
  'template',
  'button',
  'footer',
];

const _blocks = {
  'p',
  'div',
  'section',
  'article',
  'main',
  'table',
  'tr',
  'ul',
  'ol',
  'blockquote',
  'dl',
  'dt',
  'dd',
  'figure',
  'figcaption',
  'details',
  'summary',
  'hr',
  'header',
  'aside',
  'form',
};

final _htmlSniff = RegExp(r'<!doctype html|<html|<body', caseSensitive: false);

/// Turns a response [body] into readable text. HTML is parsed and reduced;
/// JSON, plain text and Markdown pass through unchanged; any other declared
/// type is named, not dumped.
ReadablePage readablePage(
  String body, {
  required Uri url,
  String? contentType,
}) {
  final type = (contentType ?? '').toLowerCase();
  if (type.isNotEmpty && !_isTextLike(type)) {
    return ReadablePage(
      url: '$url',
      title: '',
      text: '(binary content: $contentType, not shown)',
    );
  }
  final head = body.length > 2048 ? body.substring(0, 2048) : body;
  final isHtml =
      type.contains('html') || (type.isEmpty && _htmlSniff.hasMatch(head));
  if (!isHtml) return ReadablePage(url: '$url', title: '', text: body.trim());

  final doc = html_parser.parse(body);
  final title = _squash(doc.querySelector('title')?.text ?? '');
  for (final tag in _dropped) {
    for (final e in doc.querySelectorAll(tag)) {
      e.remove();
    }
  }
  // The site's header and sidebar go; an article's own header (its title)
  // and a callout inside the content stay.
  for (final tag in const ['header', 'aside']) {
    for (final e in doc.querySelectorAll(tag)) {
      if (!_insideContent(e)) e.remove();
    }
  }
  final out = StringBuffer();
  final root = _contentRoot(doc);
  if (root != null) _walk(root, out, _baseFor(doc, url));
  return ReadablePage(url: '$url', title: title, text: _tidy(out.toString()));
}

/// Content-type fragments that mark a body as text, whatever the top type.
const _textTypeMarks = ['json', 'xml', 'javascript', 'html', 'markdown'];

/// Whether a declared content type is readable as text.
bool _isTextLike(String type) =>
    type.startsWith('text/') ||
    _textTypeMarks.any((mark) => type.contains(mark));

/// The element whose text is the page's content: `main`, else the only
/// `article`, else the whole body. A root with little text yields to the
/// body when the body has more, so content outside `main` is not lost.
dom.Element? _contentRoot(dom.Document doc) {
  final whole = doc.body ?? doc.documentElement;
  final main = doc.querySelector('main');
  final articles = doc.querySelectorAll('article');
  final chosen =
      main ?? (articles.length == 1 ? articles.first : null) ?? whole;
  if (chosen == null || whole == null) return chosen;
  if (_textLength(chosen) < 200 && _textLength(whole) > _textLength(chosen)) {
    return whole;
  }
  return chosen;
}

int _textLength(dom.Element e) => _squash(e.text).length;

/// The base for relative links: the page's `<base href>` when it sets one,
/// otherwise the page's own address.
Uri _baseFor(dom.Document doc, Uri url) {
  final href = doc.querySelector('base[href]')?.attributes['href']?.trim();
  if (href == null || href.isEmpty) return url;
  try {
    return url.resolve(href);
  } on FormatException {
    return url;
  }
}

bool _insideContent(dom.Element e) {
  for (var p = e.parent; p != null; p = p.parent) {
    if (p.localName == 'main' || p.localName == 'article') return true;
  }
  return false;
}

String _squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

final _heading = RegExp(r'^h([1-6])$');

void _walk(dom.Node node, StringBuffer out, Uri base) {
  for (final child in node.nodes) {
    if (child is dom.Text) {
      out.write(child.text.replaceAll(RegExp(r'\s+'), ' '));
      continue;
    }
    if (child is! dom.Element) continue;
    final tag = child.localName ?? '';
    final h = _heading.firstMatch(tag);
    if (h != null) {
      out.write(
        '\n\n${'#' * int.parse(h.group(1)!)} ${_squash(child.text)}\n\n',
      );
    } else if (tag == 'pre') {
      out.write('\n\n```\n${child.text.trimRight()}\n```\n\n');
    } else if (tag == 'code') {
      out.write('`${child.text.trim()}`');
    } else if (tag == 'br') {
      out.write('\n');
    } else if (tag == 'li') {
      out.write('\n- ');
      _walk(child, out, base);
    } else if (tag == 'a') {
      final text = _squash(child.text);
      final href = child.attributes['href'];
      final abs = href == null ? null : _absolute(base, href);
      out.write(abs == null || text.isEmpty ? text : '[$text]($abs)');
    } else if (tag == 'td' || tag == 'th') {
      _walk(child, out, base);
      out.write(' | ');
    } else if (_blocks.contains(tag)) {
      out.write('\n\n');
      _walk(child, out, base);
      out.write('\n\n');
    } else {
      _walk(child, out, base);
    }
  }
}

String? _absolute(Uri base, String href) {
  final h = href.trim();
  if (h.isEmpty || h.startsWith('#')) return null;
  try {
    final u = base.resolve(h);
    return (u.scheme == 'http' || u.scheme == 'https') ? '$u' : null;
  } catch (_) {
    return null;
  }
}

/// Collapses spaces and blank lines outside code fences; leaves fences as
/// they are, indentation included.
String _tidy(String raw) {
  final out = <String>[];
  var inFence = false;
  var blank = false;
  for (final line in raw.split('\n')) {
    if (line.trim() == '```') {
      inFence = !inFence;
      out.add('```');
      blank = false;
      continue;
    }
    if (inFence) {
      out.add(line);
      continue;
    }
    final t = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (t.isEmpty) {
      if (!blank && out.isNotEmpty) out.add('');
      blank = true;
      continue;
    }
    out.add(t);
    blank = false;
  }
  return out.join('\n').trim();
}
