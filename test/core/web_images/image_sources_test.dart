import 'dart:convert';

import 'package:brainiac_plus/core/web_images/image_sources.dart';
import 'package:brainiac_plus/core/web_images/web_image.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _page(int index, String title, {String? license}) => {
  'index': index,
  'title': 'File:$title.jpg',
  'imageinfo': [
    {
      'url': 'https://upload.wikimedia.org/full/$index.jpg',
      'thumburl': 'https://upload.wikimedia.org/thumb/$index.jpg',
      'descriptionurl': 'https://commons.wikimedia.org/wiki/File:$index',
      'width': 4000,
      'height': 3000,
      'extmetadata': {
        'Artist': {'value': '<a href="//x">Ada &amp;\n Co</a>'},
        if (license != null) 'LicenseShortName': {'value': license},
      },
    },
  ],
};

void main() {
  test('Commons: in its order, author as text, no licence no picture', () {
    final found = parseCommons(
      jsonEncode({
        'query': {
          'pages': {
            '9': _page(2, 'Second', license: 'CC0'),
            '5': _page(1, 'Salt pans', license: 'CC BY-SA 4.0'),
            '7': _page(3, 'Unknown'),
          },
        },
      }),
    );
    expect(found.map((f) => f.title), ['Salt pans', 'Second']);
    expect('${found.first.url}', 'https://upload.wikimedia.org/thumb/1.jpg');
    expect(found.first.credit, 'Ada & Co, CC BY-SA 4.0');
    expect(found.first.rights, ImageRights.free);
    expect(found.first.size, '4000×3000');
  });

  test('Openverse: only licences that allow a site and a crop', () {
    final found = parseOpenverse(
      jsonEncode({
        'results': [
          for (final l in ['by', 'by-nc', 'by-nd', 'cc0', 'odd'])
            {
              'title': l,
              'url': 'https://pics.example/$l.jpg',
              'license': l,
              'license_version': '2.0',
              'creator': 'Ada',
            },
          {'title': 'no address', 'license': 'by'},
        ],
      }),
    );
    expect(found.map((f) => f.license), ['CC BY 2.0', 'CC0']);
  });

  test('an answer that is not the expected one is no picture', () {
    for (final body in ['', '<html>', '[]', '{}', '{"query":[]}']) {
      expect(parseCommons(body), isEmpty);
      expect(parseOpenverse(body), isEmpty);
    }
  });
}
