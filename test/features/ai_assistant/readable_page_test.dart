import 'package:brainiac_plus/features/ai_assistant/research/readable_page.dart';
import 'package:flutter_test/flutter_test.dart';

final _base = Uri.parse('https://pub.dev/packages/riverpod');

void main() {
  test('keeps main content, drops nav/script/style/footer', () {
    const html = '''
<!doctype html><html><head><title> Riverpod | Dart package </title>
<style>.x{color:red}</style><script>var tracking = 1;</script></head>
<body><nav><a href="/">Home</a> <a href="/help">Help</a></nav>
<main><h1>riverpod 2.6.1</h1><p>A reactive caching and   data-binding framework.</p>
<ul><li>Compile safe</li><li>No <code>BuildContext</code> needed</li></ul></main>
<footer>© Google</footer></body></html>''';
    final page = readablePage(html, url: _base, contentType: 'text/html');
    expect(page.title, 'Riverpod | Dart package');
    expect(page.text, contains('# riverpod 2.6.1'));
    expect(
      page.text,
      contains('A reactive caching and data-binding framework.'),
    );
    expect(page.text, contains('- Compile safe'));
    expect(page.text, contains('- No `BuildContext` needed'));
    expect(page.text, isNot(contains('tracking')));
    expect(page.text, isNot(contains('color:red')));
    expect(page.text, isNot(contains('Help')));
    expect(page.text, isNot(contains('© Google')));
  });

  test('a header inside the article survives, the site header does not', () {
    const html =
        '<body><header>Site menu</header><article><header>'
        '<h2>Release notes</h2></header><p>Body</p></article></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('## Release notes'));
    expect(text, isNot(contains('Site menu')));
  });

  test('pre blocks keep indentation inside a fence', () {
    const html =
        '<body><main><pre>void main() {\n  runApp(App());\n}</pre></main></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('```\nvoid main() {\n  runApp(App());\n}\n```'));
  });

  test('links become absolute markdown links; anchors and js are dropped', () {
    const html =
        '<body><main><p>See <a href="/docs/start">the guide</a>, '
        '<a href="#top">top</a> and <a href="javascript:void(0)">x</a>.</p></main></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('[the guide](https://pub.dev/docs/start)'));
    expect(text, contains('top'));
    expect(text, isNot(contains('javascript')));
  });

  test('json and plain text pass through unchanged', () {
    const json = '{"name": "riverpod", "version": "2.6.1"}';
    expect(
      readablePage(json, url: _base, contentType: 'application/json').text,
      json,
    );
    expect(
      readablePage('# Title\ntext', url: _base, contentType: 'text/plain').text,
      '# Title\ntext',
    );
  });

  test('html without content type is still detected', () {
    const html = '<!DOCTYPE html><html><body><p>Hello</p></body></html>';
    expect(readablePage(html, url: _base).text, 'Hello');
  });

  test('a page of only scripts reads as empty, not as code', () {
    const html =
        '<html><head><script>window.__DATA__={}</script></head><body><script>boot()</script></body></html>';
    expect(
      readablePage(html, url: _base, contentType: 'text/html').text,
      isEmpty,
    );
  });

  test('render puts title and url on top', () {
    const page = ReadablePage(url: 'https://a.dev/x', title: 'X', text: 'body');
    expect(page.render(), '# X\nhttps://a.dev/x\n\nbody');
  });

  test('a body wrapped in one form keeps its content', () {
    const html =
        '<html><body><form action="/x" method="post">'
        '<h1>Real content</h1><p>Hello world</p></form></body></html>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('# Real content'));
    expect(text, contains('Hello world'));
  });

  test('two sibling articles without main keep both', () {
    const html =
        '<body><article><h2>First</h2><p>Alpha text</p></article>'
        '<article><h2>Second</h2><p>Beta text</p></article></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('Alpha text'));
    expect(text, contains('Beta text'));
  });

  test('a callout inside main is kept, a sidebar outside main is dropped', () {
    const html =
        '<body><aside>Sidebar links</aside><main>'
        '<aside>Important: deprecated</aside><p>Body</p></main></body>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('Important: deprecated'));
    expect(text, isNot(contains('Sidebar links')));
  });

  test(
    'a main with little text falls back to the body when the body has more',
    () {
      final long = 'Long sentence. ' * 20;
      final html =
          '<body><main><p>Tiny</p></main><div><p>$long</p></div></body>';
      final text = readablePage(
        html,
        url: _base,
        contentType: 'text/html',
      ).text;
      expect(text, contains('Tiny'));
      expect(text, contains('Long sentence.'));
    },
  );

  test('render of a page with no text says why', () {
    const page = ReadablePage(url: 'https://a.dev/x', title: 'X', text: '');
    expect(
      page.render(),
      contains('(no readable text: the page is empty or built by JavaScript)'),
    );
  });

  test('a base href sets the base for relative links', () {
    const html =
        '<html><head><base href="https://cdn.dev/x/"></head>'
        '<body><main><a href="y">go</a></main></body></html>';
    final text = readablePage(html, url: _base, contentType: 'text/html').text;
    expect(text, contains('[go](https://cdn.dev/x/y)'));
  });

  test('a non-text body is named, not dumped', () {
    final page = readablePage(
      '%PDF-1.4 binary stream',
      url: _base,
      contentType: 'application/pdf',
    );
    expect(page.title, isEmpty);
    expect(page.text, '(binary content: application/pdf, not shown)');
  });
}
