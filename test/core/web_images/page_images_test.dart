import 'package:brainiac_plus/core/web_images/page_images.dart';
import 'package:brainiac_plus/core/web_images/web_image.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final page = Uri.parse('https://inn.example/rooms/one');
  List<String> urls(String html) => [
    for (final i in pageImages(html, page)) '${i.url}',
  ];

  test('social preview, structured data, then the largest of each img', () {
    expect(
      urls('''
<meta property="og:image" content="/social.jpg">
<script type="application/ld+json">
{"@graph":[{"@type":"Hotel","image":["https://cdn.example/a.jpg"],
"photo":{"url":"https://cdn.example/b.jpg"}}]}</script>
<script type="application/ld+json">{broken</script>
<img src="small.jpg" srcset="small.jpg 400w, big.jpg 1600w" alt="Room">
<img data-src="lazy.webp" src="data:image/gif;base64,AAAA">
<picture><source srcset="wide.jpg 2x"><img src="narrow.jpg"></picture>
<a href="/full/view.JPG">see</a>'''),
      [
        'https://inn.example/social.jpg',
        'https://cdn.example/a.jpg',
        'https://cdn.example/b.jpg',
        'https://inn.example/rooms/big.jpg',
        'https://inn.example/rooms/lazy.webp',
        'https://inn.example/rooms/wide.jpg',
        'https://inn.example/full/view.JPG',
      ],
    );
  });

  test('icons, SVGs, inline data and repeats are left out', () {
    expect(
      urls('''
<img src="logo.svg"><img src="/favicon.png"><img src="data:image/png,x">
<img src="flag.png" width="24"><img src="javascript:alert(1)">
<img src="room.jpg"><img src="room.jpg#again">'''),
      ['https://inn.example/rooms/room.jpg'],
    );
  });

  test('<base> counts, all are drafts of that site, forty at most', () {
    final found = pageImages(
      '<base href="https://cdn.example/x/">'
      '${[for (var i = 0; i < 60; i++) '<img src="$i.jpg" alt="n $i">'].join()}',
      page,
    );
    expect(found, hasLength(kPageImagesMax));
    expect('${found.first.url}', 'https://cdn.example/x/0.jpg');
    expect(found.first.title, 'n 0');
    expect(found.every((f) => f.rights == ImageRights.draft), isTrue);
    expect(found.first.author, 'inn.example');
    expect(found.first.page, '$page');
  });

  test('a robot check is told from a page', () {
    expect(looksLikeRobotCheck('<script src="//x.awswaf.com/c.js">'), isTrue);
    expect(looksLikeRobotCheck('<title>Just a moment...</title>'), isTrue);
    expect(looksLikeRobotCheck('<h1>Rooms by the sea</h1>'), isFalse);
  });
}
