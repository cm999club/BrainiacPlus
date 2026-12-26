import 'dart:ui';

import 'package:brainiac_plus/features/dashboard/layout/tiled_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const area = Size(1408, 816);
  // Chat in the middle, Files on the right: the default page of the spec.
  final base = TiledLayout(area, const [
    TiledPanel('chat', PanelRect(240, 0, 824, 816)),
    TiledPanel('files', PanelRect(1080, 0, 328, 520)),
  ]);
  PanelRect r(TiledLayout l, String id) => l.panel(id)!.rect;

  group('resize', () {
    test('the right edge stops a gap short of the neighbour', () {
      final from = r(base, 'chat');
      final l = base.resized('chat', PanelEdge.right, from, 400);
      expect(r(l, 'chat').right, 1080 - TiledLayout.gap);
    });

    test('the left edge grows into the free space up to the area', () {
      final from = r(base, 'chat');
      final l = base.resized('chat', PanelEdge.left, from, -1000);
      expect(r(l, 'chat').x, 0);
      expect(r(l, 'chat').right, from.right);
    });

    test('below the Files card there is room: its bottom reaches the edge', () {
      final from = r(base, 'files');
      final l = base.resized('files', PanelEdge.bottom, from, 900);
      expect(r(l, 'files').bottom, area.height);
    });

    test('never smaller than the minimum', () {
      final from = r(base, 'files');
      final l = base.resized('files', PanelEdge.left, from, 900);
      expect(r(l, 'files').w, TiledLayout.minW);
      expect(r(l, 'files').right, from.right);
    });

    test('snaps to the 8 px grid', () {
      final from = r(base, 'files');
      final l = base.resized('files', PanelEdge.bottom, from, 13);
      expect(r(l, 'files').h % TiledLayout.step, 0);
      expect(r(l, 'files').h, 536);
    });

    test('a neighbour that shares no rows does not limit the edge', () {
      final l = TiledLayout(area, const [
        TiledPanel('a', PanelRect(0, 0, 400, 300)),
        TiledPanel('b', PanelRect(600, 400, 300, 300)),
      ]);
      final out = l.resized('a', PanelEdge.right, r(l, 'a'), 2000);
      expect(r(out, 'a').right, area.width);
    });

    test('a floating panel ignores the others', () {
      final l = base.floated('files');
      final from = r(l, 'files');
      final out = l.resized('files', PanelEdge.left, from, -600);
      expect(r(out, 'files').x, 1080 - 600);
    });
  });

  group('move', () {
    test('a pinned panel never lands on another', () {
      final from = r(base, 'files');
      final out = base.moved('files', from, const Offset(-400, 0));
      expect(out, same(base));
    });

    test('a pinned panel moves into free space, snapped', () {
      final from = r(base, 'files');
      final out = base.moved('files', from, const Offset(3, 297));
      expect(r(out, 'files'), const PanelRect(1080, 296, 328, 520));
    });

    test('kept inside the area', () {
      final from = r(base, 'files');
      final out = base.moved('files', from, const Offset(500, 9000));
      expect(r(out, 'files').bottom, area.height);
      expect(r(out, 'files').right, area.width);
    });
  });

  group('free spot', () {
    test('the first free rectangle from the top left', () {
      final spot = base.freeSpot(const Size(200, 200));
      // Left of the chat there are 240 px: a 240 px panel needs a gap.
      expect(spot, isNotNull);
      expect(
        spot!.overlaps(r(base, 'chat').inflate(TiledLayout.gap - 1)),
        isFalse,
      );
      expect(
        spot.overlaps(r(base, 'files').inflate(TiledLayout.gap - 1)),
        isFalse,
      );
    });

    test('added: pinned in a free spot, or floating when there is none', () {
      final full = TiledLayout(area, const [
        TiledPanel('all', PanelRect(0, 0, 1408, 816)),
      ]);
      final out = full.added('note', const Size(320, 260));
      expect(out.panel('note')!.pinned, isFalse);
      final ok = base.added('note', const Size(320, 260));
      expect(ok.panel('note')!.pinned, isTrue);
    });

    test('an id already on the page is not added twice', () {
      expect(base.added('chat', const Size(300, 300)), same(base));
    });
  });

  group('pin', () {
    test('floating goes on top; pinning back finds a free spot', () {
      var l = base.floated('chat');
      expect(l.panels.last.id, 'chat');
      // Move the floating chat over the Files card, then pin it back.
      l = l.moved('chat', r(l, 'chat'), const Offset(400, 0));
      final back = l.pinnedBack('chat');
      expect(back, isNotNull);
      expect(back!.panel('chat')!.pinned, isTrue);
      expect(r(back, 'chat').overlaps(r(back, 'files')), isFalse);
    });

    test('no room to pin back: null', () {
      final l = TiledLayout(area, const [
        TiledPanel('all', PanelRect(0, 0, 1408, 816)),
        TiledPanel('x', PanelRect(100, 100, 300, 300), pinned: false),
      ]);
      expect(l.pinnedBack('x'), isNull);
    });
  });

  group('save and window size', () {
    test('round trip through fractions', () {
      final back = TiledLayout.tryFromJson(
        base.floated('files').toJson(),
        area,
      )!;
      expect(r(back, 'chat'), r(base, 'chat'));
      expect(r(back, 'files'), r(base, 'files'));
      expect(back.panel('files')!.pinned, isFalse);
    });

    test('a bigger window scales every panel in proportion', () {
      final big = base.scaledTo(const Size(2816, 1632));
      expect(r(big, 'chat'), const PanelRect(480, 0, 1648, 1632));
    });

    test('bad entries are dropped', () {
      final l = TiledLayout.tryFromJson({
        'panels': [
          {'id': 'ok', 'x': 0, 'y': 0, 'w': 0.5, 'h': 0.5},
          {'id': 'ok', 'x': 0, 'y': 0, 'w': 0.5, 'h': 0.5},
          {'id': 'nan', 'x': double.nan, 'y': 0, 'w': 0.5, 'h': 0.5},
          {'id': 'big', 'x': 0, 'y': 0, 'w': 2, 'h': 0.5},
          'junk',
        ],
      }, area);
      expect(l!.panels.map((p) => p.id), ['ok']);
      expect(TiledLayout.tryFromJson({'panels': []}, area), isNull);
    });
  });

  group('split and fill', () {
    test('the code column comes out of the rail and goes back into it', () {
      final rail = TiledLayout(area, const [
        TiledPanel('chat', PanelRect(0, 0, 864, 816)),
        TiledPanel('context', PanelRect(880, 0, 528, 816)),
      ]);
      final three = rail.splitOff('context', 'code');
      expect(r(three, 'context'), const PanelRect(880, 0, 264, 816));
      expect(r(three, 'code'), const PanelRect(1160, 0, 248, 816));
      final back = three.removedAndFilled('code');
      expect(r(back, 'context'), r(rail, 'context'));
      expect(back.contains('code'), isFalse);
    });

    test('too narrow to split: unchanged', () {
      expect(base.splitOff('files', 'code'), same(base));
    });

    test('with nothing on the left, the panel above fills the hole', () {
      final l = TiledLayout(area, const [
        TiledPanel('top', PanelRect(0, 0, 400, 400)),
        TiledPanel('low', PanelRect(0, 416, 400, 400)),
      ]);
      expect(r(l.removedAndFilled('low'), 'top').bottom, 816);
    });
  });

  group('the context column as tiles (2026-12-16)', () {
    final page = TiledLayout(area, const [
      TiledPanel('chat', PanelRect(0, 0, 864, 816)),
      TiledPanel('context', PanelRect(880, 0, 528, 816)),
    ]);

    test('replacedByStack shares the column top to bottom, in order', () {
      final l = page.replacedByStack('context', ['kit', 'sourcemap', 'git']);
      expect(l.contains('context'), isFalse);
      final ids = ['kit', 'sourcemap', 'git'];
      for (final id in ids) {
        expect(r(l, id).x, 880, reason: id);
        expect(r(l, id).w, 528, reason: id);
      }
      expect(r(l, 'kit').y, 0);
      expect(r(l, 'sourcemap').y, r(l, 'kit').bottom + TiledLayout.gap);
      expect(r(l, 'git').y, r(l, 'sourcemap').bottom + TiledLayout.gap);
      expect(r(l, 'git').bottom, 816);
    });

    test('replacedByStack can give the first one the larger part', () {
      final l = page.replacedByStack('context', ['files', 'kit'], first: 0.66);
      expect(r(l, 'files').y, 0);
      expect(r(l, 'files').h, closeTo(800 * 0.66, TiledLayout.step));
      expect(r(l, 'kit').y, r(l, 'files').bottom + TiledLayout.gap);
      expect(r(l, 'kit').bottom, 816);
      // Never at the price of the others: each keeps its least height.
      final greedy = page.replacedByStack('context', [
        'files',
        'kit',
      ], first: 0.98);
      expect(
        r(greedy, 'kit').h,
        greaterThanOrEqualTo(TiledLayout.minH - TiledLayout.step),
      );
      expect(page.replacedByStack('context', ['kit'], first: 0.66), isNotNull);
    });

    test('replacedByStack leaves out what does not fit, and what is already '
        'on the page', () {
      final short = TiledLayout(area, const [
        TiledPanel('chat', PanelRect(0, 0, 864, 816)),
        TiledPanel('context', PanelRect(880, 0, 528, 300)),
        TiledPanel('git', PanelRect(880, 316, 528, 500)),
      ]);
      final l = short.replacedByStack('context', ['kit', 'sourcemap', 'git']);
      // 300 px hold two of minH 140 (+ the gap): kit and the map.
      expect(l.contains('kit'), isTrue);
      expect(l.contains('sourcemap'), isTrue);
      expect(r(l, 'git'), const PanelRect(880, 316, 528, 500));
      expect(r(l, 'sourcemap').bottom, 300);
    });

    test('replacedByStack with nothing to put there gives the room back', () {
      final l = page.replacedByStack('context', const []);
      expect(l.contains('context'), isFalse);
      expect(r(l, 'chat').w, area.width);
    });

    test('splitColumnOff halves the whole column and spans it', () {
      final l = page
          .replacedByStack('context', ['kit', 'sourcemap', 'git'])
          .splitColumnOff('sourcemap', 'code', keep: 0.45);
      final code = r(l, 'code');
      expect(code.y, 0);
      expect(code.bottom, 816);
      for (final id in ['kit', 'sourcemap', 'git']) {
        expect(r(l, id).x, 880, reason: id);
        expect(r(l, id).right, code.x - TiledLayout.gap, reason: id);
      }
      expect(code.right, area.width);
      expect(r(l, 'chat'), r(page, 'chat'));
    });

    test('splitDown gives the bottom half; too short, nothing', () {
      final l = page.splitDown('context', 'git');
      expect(r(l, 'context').y, 0);
      expect(r(l, 'git').y, r(l, 'context').bottom + TiledLayout.gap);
      expect(r(l, 'git').bottom, 816);
      expect(r(l, 'git').w, 528);
      final low = TiledLayout(area, const [
        TiledPanel('a', PanelRect(0, 0, 400, 200)),
      ]);
      expect(identical(low.splitDown('a', 'b'), low), isTrue);
    });
  });

  group('the empty space and «+ Aggiungi scheda»', () {
    test('largestFree is the biggest hole, a gap from every panel', () {
      final hole = base.largestFree()!;
      for (final p in base.panels) {
        expect(
          hole.overlaps(p.rect.inflate(TiledLayout.gap - 1)),
          isFalse,
          reason: p.id,
        );
      }
      // Under the Files card: the only hole wider than the minimum.
      expect(hole.y, greaterThanOrEqualTo(520 + TiledLayout.gap));
      expect(hole.x, greaterThanOrEqualTo(1064 + TiledLayout.gap - 1));
      expect(hole.bottom, 816);
      expect(hole.right, 1408);
      expect(hole.w, greaterThanOrEqualTo(TiledLayout.minW));
      expect(hole.h, greaterThanOrEqualTo(TiledLayout.minH));
    });

    test('a full page has no hole; an empty one is all hole', () {
      final full = TiledLayout(area, const [
        TiledPanel('chat', PanelRect(0, 0, 1408, 816)),
      ]);
      expect(full.largestFree(), isNull);
      expect(
        TiledLayout(area, const []).largestFree(),
        const PanelRect(0, 0, 1408, 816),
      );
    });

    test('placed puts a panel in the hole; never over another', () {
      final hole = base.largestFree()!;
      final l = base.placed('notes', hole);
      expect(r(l, 'notes'), hole);
      expect(l.panel('notes')!.pinned, isTrue);
      final over = base.placed('notes', const PanelRect(300, 100, 400, 300));
      expect(over.contains('notes'), isFalse);
      // Already there: nothing moves.
      expect(identical(l.placed('notes', hole), l), isTrue);
    });
  });
}
