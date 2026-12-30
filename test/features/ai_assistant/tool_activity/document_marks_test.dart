import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:brainiac_plus/features/ai_assistant/tool_activity/document_marks.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_activity/window_pointer.dart';
import 'package:brainiac_plus/features/companion/hands/hands_client.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

// The shapes of the answers are those of the real programs (28/12/2026).
Map<String, Object?> _shape(int id, List<num> at, {String fill = '#fff'}) => {
  'id': id,
  'name': '<Rectangle>',
  'fill': fill,
  'bounds': {'x': at[0], 'y': at[1], 'width': at[2], 'height': at[3]},
};

String _vector(
  List<Map<String, Object?>> shapes, {
  int artboards = 1,
  String title = 'Untitled-1',
}) => jsonEncode({
  'fileInfoTitle': title,
  'artboards': [
    for (var i = 0; i < artboards; i++)
      {'x': 0.0, 'y': 0.0, 'width': 900.0, 'height': 600.0},
  ],
  'layers': [
    {
      'id': 1,
      'bounds': {'x': 0, 'y': 0, 'width': 900, 'height': 600},
      'children': shapes,
    },
  ],
});

String _photo(List<Map<String, Object?>> layers) => jsonEncode({
  'name': 'Untitled',
  'width': 900,
  'height': 600,
  'layers': layers,
});

class _Hands implements Hands {
  final asked = <Map<String, Object?>>[];
  bool absent = false;

  @override
  Future<Map<String, Object?>> call(
    String op, [
    Map<String, Object?>? args,
  ]) async {
    if (absent) throw const HandsError('no extension');
    asked.add({'op': op, ...?args});
    return {'ok': true};
  }

  @override
  void pause() {}

  @override
  bool get paused => false;
}

void main() {
  List<DocumentItem> changed(String before, String after) =>
      changedItems(documentLayoutOf(before)!, documentLayoutOf(after)!);

  test('VectorCraft: the new and the different, oldest first', () {
    final items = changed(
      _vector([
        _shape(2, [0, 0, 10, 10]),
        _shape(3, [5, 5, 10, 10]),
      ]),
      _vector([
        _shape(4, [90, 60, 180, 60]),
        _shape(3, [5, 5, 10, 10], fill: '#000'),
        _shape(2, [0, 0, 10, 10]),
      ]),
    );
    expect(items.map((i) => i.at.left), [5, 90]);
    expect(items.first.name, 'Rectangle');
  });

  test('PhotoCraft: selecting a layer is not a change', () {
    Map<String, Object?> layer(int id, bool selected, List<num>? bounds) => {
      'id': id,
      'name': 'Ciao',
      'selected': selected,
      'bounds': bounds,
    };
    final items = changed(
      _photo([
        layer(2, true, [0, 0, 900, 600]),
      ]),
      _photo([
        layer(4, true, [303, 254, 122, 47]),
        layer(3, false, null),
        layer(2, false, [0, 0, 900, 600]),
      ]),
    );
    expect(items.single.at, const Rect.fromLTWH(303, 254, 122, 47));
  });

  test('DesignCraft and DeckCraft say it in their own way', () {
    final page = documentLayoutOf(
      jsonEncode({
        'title': 'Untitled-2',
        'spreads': [
          {
            'items': [
              {
                'id': 8,
                'kind': '<rectangle>',
                'name': '',
                'bounds': [100.0, 100.0, 300.0, 250.0],
              },
            ],
            'pages': [
              {
                'bounds': [0.0, 0.0, 612.0, 792.0],
              },
            ],
          },
        ],
      }),
    )!;
    expect(page.items[8]!.name, 'rectangle');
    // Two corners, as the real app writes them: 200 wide, 150 tall.
    expect(page.items[8]!.at, const Rect.fromLTRB(100, 100, 300, 250));
    expect(page.page, const Rect.fromLTWH(0, 0, 612, 792));

    final slide = documentLayoutOf(
      jsonEncode({
        'id': 257,
        'shapes': [
          {
            'id': 258,
            'name': 'Title 1',
            'box': [96.0, 54.0, 480.0, 108.0],
          },
        ],
      }),
    )!;
    // The slide does not say its size: the picture does.
    expect(
      marksOnPicture(
        [slide.items[258]!],
        slide,
        const Size(960, 540),
      ).single.at,
      const Rect.fromLTRB(.1, .1, .6, .3),
    );
  });

  test('no mark when the place is not certain', () {
    final one = _vector([
      _shape(2, [90, 60, 180, 60]),
    ]);
    expect(documentLayoutOf(_vector(const [], artboards: 2)), isNull);
    expect(documentLayoutOf('fatto'), isNull);
    expect(documentLayoutOf('{"entities": []}'), isNull);
    // Another document in front.
    expect(changed(_vector(const [], title: 'Other'), one), isEmpty);

    final layout = documentLayoutOf(one)!;
    final items = changed(_vector(const []), one);
    expect(
      marksOnPicture(items, layout, const Size(720, 480)).single,
      const WorkMark('Rectangle', Rect.fromLTRB(.1, .1, .3, .2)),
    );
    // A picture of something else, or one whose size cannot be read.
    expect(marksOnPicture(items, layout, const Size(720, 720)), isEmpty);
    expect(marksOnPicture(items, layout, pngSize(Uint8List(40))), isEmpty);
  });

  test('a run of changes keeps the last ones', () {
    final items = changed(
      _vector(const []),
      _vector([
        for (var i = 1; i <= 20; i++) _shape(i, [i, 0, 10, 10]),
      ]),
    );
    expect(items, hasLength(kMaxMarks));
    expect(items.last.at.left, 20);
  });

  group('over the open window', () {
    // As VectorCraft answered with its window at 1440 by 852: the rectangle
    // drawn at 80,80 was seen at 165,195 in the window.
    String inspect({num rotation = 0.0}) => jsonEncode({
      'window': [1440.0, 852.0],
      'canvasRect': [48.0, 67.0, 1044.0, 737.0],
      'view': {
        'center': {'x': 450.0, 'y': 300.0},
        'zoom': 1.0933333333333333,
        'rotation': rotation,
      },
    });
    late _Hands hands;
    setUp(() {
      hands = _Hands();
      final real = WindowPointer.hands;
      WindowPointer.hands = hands;
      addTearDown(() => WindowPointer.hands = real);
    });

    test('the place in the window is the one seen on the real one', () {
      final at = windowViewOf(
        inspect(),
      )!.place(const Rect.fromLTWH(80, 80, 300, 220))!;
      expect(at.left, closeTo(165.5, 1));
      expect(at.top, closeTo(195, 1));
      expect(at.width, closeTo(328, 1));
      expect(windowViewOf(inspect(rotation: 15)), isNull);
      expect(windowViewOf('{"canvasRect": null}'), isNull);
    });

    test('DesignCraft: the frame where the real window drew it', () {
      Map<String, Object?> inspect() => {
        'window': [1296.0, 766.0],
        'canvasRect': [80.0, 78.0, 944.0, 645.0],
        'currentPage': 0,
        'dialog': null,
        'view': {
          'origin': {'x': -398.28509177158475, 'y': -58.97651585145553},
          'zoom': 0.6782360643471753,
          'rotation': 0,
        },
      };
      final at = windowViewOf(
        jsonEncode(inspect()),
      )!.place(const Rect.fromLTRB(120, 250, 475, 600))!;
      expect(at.left, closeTo(431, 1.5));
      expect(at.right, closeTo(672, 1.5));
      expect(at.bottom, closeTo(524, 1.5));
      expect(windowViewOf(jsonEncode(inspect()..['currentPage'] = 1)), isNull);
      expect(
        windowViewOf(jsonEncode(inspect()..['dialog'] = 'preferences')),
        isNull,
      );
    });

    test('only what is in sight is sent, and a secret is not', () async {
      final view = windowViewOf(inspect())!;
      const secret = 'ghp_abcdefghijklmnopqrstuvwxyz0123456789';
      await WindowPointer.show(craftAppById('vectorcraft')!, view, const [
        (name: secret, at: Rect.fromLTWH(80, 80, 300, 220), looks: ''),
        (name: 'far', at: Rect.fromLTWH(9000, 80, 300, 220), looks: ''),
      ], label: 'BrainiacPlus · shape');
      final sent = hands.asked.single;
      expect(sent['op'], 'mark');
      expect(sent['classes'], contains('ai.storyteller.vectorcraft'));
      expect(sent['stops'], hasLength(1));
      expect(jsonEncode(sent), isNot(contains(secret)));
    });

    test('without the extension nothing happens', () async {
      hands.absent = true;
      await WindowPointer.show(
        craftAppById('vectorcraft')!,
        windowViewOf(inspect())!,
        const [(name: 'a', at: Rect.fromLTWH(80, 80, 30, 20), looks: '')],
        label: '',
      );
    });
  });
}
