import 'dart:io';

import 'package:brainiac_plus/core/web_images/image_refs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  List<String> refs(String text) => [
    ...{for (final (r, _) in imageRefsIn(text)) r},
  ];

  test('pictures in tags, styles and constants', () {
    expect(
      refs(
        '''
const PHOTOS = {
  one: 'https://loremflickr.com/800/600/bedroom?lock=2',
  two: "https://cdn.example/two.jpg",
}
<img className="x" src="/img/hero.jpg" alt="">
<img src={`./near.png`} />
<img src="https://cdn.example/picture?id=4">
import room from '../assets/room.webp'
.hero { background: linear-gradient(#0003), url('https://picsum.photos/9') }''',
      ),
      unorderedEquals([
        'https://loremflickr.com/800/600/bedroom?lock=2',
        'https://cdn.example/two.jpg',
        '/img/hero.jpg',
        './near.png',
        'https://cdn.example/picture?id=4',
        '../assets/room.webp',
        'https://picsum.photos/9',
      ]),
    );
  });

  test('fonts, scripts, pages and what is built at run time are not', () {
    expect(
      refs(r'''
@import url('https://fonts.googleapis.com/css2?family=Inter');
@font-face { src: url("/fonts/a.woff2") }
<script src="/main.js"></script>
<img src="data:image/png;base64,AA"> <img src={photos[id]}>
<img src={`/img/${id}.jpg`}> <a href="https://inn.example/rooms">
fetch('https://api.example/v1/rooms'); import './index.css';
.x { fill: url(#gradient) }'''),
      isEmpty,
    );
  });

  test('where a local picture is looked for', () {
    final root = Directory.systemTemp.createTempSync('refs-');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final f in [
      'web/public/img/hero one.jpg',
      'web/src/assets/room.jpg',
      'web/src/pages/near.png',
    ]) {
      File(p.joinAll([root.path, ...f.split('/')])).createSync(recursive: true);
    }
    bool there(String ref) => localImageExists(
      root.path,
      ImageRef(file: 'web/src/pages/Home.tsx', line: 1, ref: ref),
    );
    expect(there('/img/hero%20one.jpg?v=2'), isTrue);
    expect(there('../assets/room.jpg'), isTrue);
    expect(there('@/assets/room.jpg'), isTrue);
    expect(there('./near.png'), isTrue);
    expect(there('/img/gone.jpg'), isFalse);
    expect(there('./gone.png'), isFalse);
    expect(there('@/gone.png'), isFalse);
  });

  test('generated folders are not pages; the line is said', () {
    final root = Directory.systemTemp.createTempSync('refs-');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final f in ['node_modules/x', 'dist', '.brainiac', 'src']) {
      File(p.joinAll([root.path, ...f.split('/'), 'a.css']))
        ..createSync(recursive: true)
        ..writeAsStringSync('\n\n.a{background:url(/x.png)}');
    }
    final found = imageRefs(root.path, pageFiles(root.path));
    expect(found.map((r) => '$r'), ['/x.png (src/a.css:3)']);
  });
}
