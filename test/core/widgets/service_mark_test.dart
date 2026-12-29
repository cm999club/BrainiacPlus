import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/logo_tile.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/find_service_mark.dart';

const _trio = [ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google];

Widget _host(Widget child, {TextDirection direction = TextDirection.ltr}) =>
    Directionality(
      textDirection: direction,
      child: Center(child: child),
    );

/// The tile of [logo] inside the mark.
Finder _tileOf(ServiceLogo logo) => find.byWidgetPredicate(
  (w) => w is LogoTile && w.asset == logo.asset,
  description: 'LogoTile(${logo.name})',
);

/// The clip of the tile of [logo]: the one around it, cut by the tile above.
CustomClipper<Path> _clipOf(WidgetTester t, ServiceLogo logo) => t
    .widget<ClipPath>(
      find.ancestor(of: _tileOf(logo), matching: find.byType(ClipPath)),
    )
    .clipper!;

void main() {
  testWidgets('one logo is one tile of the size asked, plus its gap', (
    t,
  ) async {
    await t.pumpWidget(
      _host(const ServiceMark(logos: [ServiceLogo.ollama], size: 24, gap: 8)),
    );
    expect(
      t.getSize(findServiceMark([ServiceLogo.ollama], size: 24)),
      const Size(32, 24),
    );
    expect(find.byType(LogoTile), findsOneWidget);
    expect(find.byType(ClipPath), findsNothing);
  });

  testWidgets('three overlap by 38 %, the middle one on top, in the order '
      'given', (t) async {
    await t.pumpWidget(_host(const ServiceMark(logos: _trio, size: 24)));
    final mark = findServiceMark(_trio, size: 24);
    final size = t.getSize(mark);
    expect(size.width, moreOrLessEquals(53.76));
    expect(size.height, 24);
    final left = t.getTopLeft(mark).dx;
    const starts = {
      ServiceLogo.claude: 0.0,
      ServiceLogo.chatGpt: 14.88,
      ServiceLogo.google: 29.76,
    };
    for (final MapEntry(key: logo, value: start) in starts.entries) {
      expect(
        t.getTopLeft(_tileOf(logo)).dx - left,
        moreOrLessEquals(start),
        reason: logo.name,
      );
    }
    // Painted in tree order: the ends first, the middle one, ChatGPT, last
    // and on top. Its knot has no part that survives a cut; Claude's spark
    // and Google's G still read with their inner edge covered (review,
    // 2026-11-20: with Claude on top, 41 % of the knot was gone at 24 px).
    expect(t.widgetList<LogoTile>(find.byType(LogoTile)).map((w) => w.asset), [
      ServiceLogo.claude.asset,
      ServiceLogo.google.asset,
      ServiceLogo.chatGpt.asset,
    ]);
  });

  testWidgets('staggered: the one on top sits lower, the box holds them all, '
      'and one logo alone stays put', (tester) async {
    Future<List<Rect>> tiles(List<ServiceLogo> logos) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: ServiceMark(logos: logos, size: 40, stagger: 0.45),
          ),
        ),
      );
      final box = tester.getRect(find.byType(ServiceMark));
      return [
        for (final l in logos)
          tester
              .getRect(
                find.byWidgetPredicate(
                  (w) => w is LogoTile && w.asset == l.asset,
                ),
              )
              .shift(-box.topLeft),
        Offset.zero & box.size,
      ];
    }

    final three = await tiles([
      ServiceLogo.claude,
      ServiceLogo.chatGpt,
      ServiceLogo.google,
    ]);
    expect([for (final r in three.take(3)) r.top], [0, 18, 0]);
    expect(three.last.height, 58);
    expect(
      ServiceMark.heightOf(3, 40, stagger: 0.45),
      moreOrLessEquals(three.last.height),
    );
    final one = await tiles([ServiceLogo.dwarfStar]);
    expect(one.first.top, 0);
    expect(one.last.height, 40);
  });

  testWidgets('a tile under another is cut around it, so the surface shows '
      'through', (t) async {
    await t.pumpWidget(_host(const ServiceMark(logos: _trio, size: 24)));
    // ChatGPT starts 14.88 px into Claude's tile; the cut (1.44 px) starts
    // at 13.44, so Claude keeps its left side.
    final claude = _clipOf(t, ServiceLogo.claude).getClip(const Size(24, 24));
    expect(claude.contains(const Offset(4, 12)), isTrue);
    expect(claude.contains(const Offset(12, 12)), isTrue);
    expect(claude.contains(const Offset(13.8, 12)), isFalse);
    expect(claude.contains(const Offset(20, 12)), isFalse);
    // ChatGPT's tile ends at 9.12 in Google's coordinates; the cut runs to
    // 10.56, so Google keeps its right side.
    final google = _clipOf(t, ServiceLogo.google).getClip(const Size(24, 24));
    expect(google.contains(const Offset(8, 12)), isFalse);
    expect(google.contains(const Offset(10.2, 12)), isFalse);
    expect(google.contains(const Offset(12, 12)), isTrue);
    expect(google.contains(const Offset(20, 12)), isTrue);
    // ChatGPT is drawn whole.
    expect(
      find.ancestor(
        of: _tileOf(ServiceLogo.chatGpt),
        matching: find.byType(ClipPath),
      ),
      findsNothing,
    );
  });

  test('widthOf and cutOf at every size the app uses', () {
    // Size → width of three, as in the spec's table.
    const widths = [
      (14.0, 31.36),
      (16.0, 35.84),
      (20.0, 44.8),
      (24.0, 53.76),
      (40.0, 89.6),
    ];
    for (final (size, width) in widths) {
      expect(
        ServiceMark.widthOf(3, size),
        moreOrLessEquals(width),
        reason: '$size px',
      );
      expect(ServiceMark.widthOf(1, size), size);
    }
    expect(ServiceMark.widthOf(0, 24), 0);
    // Size → cut, as in the spec's table, and the cap above it.
    const cuts = [
      (14.0, 1.0),
      (16.0, 1.0),
      (20.0, 1.2),
      (24.0, 1.44),
      (40.0, 2.4),
      (60.0, 2.5),
    ];
    for (final (size, cut) in cuts) {
      expect(
        ServiceMark.cutOf(size),
        moreOrLessEquals(cut),
        reason: '$size px',
      );
    }
  });

  testWidgets('decorative: nothing a screen reader reads', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      _host(const ServiceMark(logos: _trio, size: 24, gap: 8)),
    );
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'\S')), findsNothing);
    expect(
      find.semantics.byPredicate(
        (n) => n.getSemanticsData().flagsCollection.isImage,
      ),
      findsNothing,
    );
    for (final logo in _trio) {
      expect(
        find.ancestor(
          of: _tileOf(logo),
          matching: find.byType(ExcludeSemantics),
        ),
        findsWidgets,
        reason: logo.name,
      );
    }
    semantics.dispose();
  });

  testWidgets('right to left: Claude on the right', (t) async {
    await t.pumpWidget(
      _host(
        const ServiceMark(logos: _trio, size: 24),
        direction: TextDirection.rtl,
      ),
    );
    final mark = t.getRect(findServiceMark(_trio));
    final claude = t.getRect(_tileOf(ServiceLogo.claude));
    final chatGpt = t.getRect(_tileOf(ServiceLogo.chatGpt));
    final google = t.getRect(_tileOf(ServiceLogo.google));
    expect(claude.right, moreOrLessEquals(mark.right));
    expect(claude.left, greaterThan(chatGpt.left));
    expect(chatGpt.left, greaterThan(google.left));
    // The cut follows ChatGPT, still on top in the middle: it is on
    // Claude's left and on Google's right.
    final claudeClip = _clipOf(
      t,
      ServiceLogo.claude,
    ).getClip(const Size(24, 24));
    expect(claudeClip.contains(const Offset(4, 12)), isFalse);
    expect(claudeClip.contains(const Offset(16, 12)), isTrue);
    final googleClip = _clipOf(
      t,
      ServiceLogo.google,
    ).getClip(const Size(24, 24));
    expect(googleClip.contains(const Offset(16, 12)), isFalse);
    expect(googleClip.contains(const Offset(4, 12)), isTrue);
    expect(
      find.ancestor(
        of: _tileOf(ServiceLogo.chatGpt),
        matching: find.byType(ClipPath),
      ),
      findsNothing,
    );
  });

  testWidgets('two logos: the second on top; one logo is never cut', (t) async {
    const pair = [ServiceLogo.claude, ServiceLogo.google];
    await t.pumpWidget(_host(const ServiceMark(logos: pair, size: 24)));
    expect(t.widgetList<LogoTile>(find.byType(LogoTile)).map((w) => w.asset), [
      ServiceLogo.claude.asset,
      ServiceLogo.google.asset,
    ]);
    final claude = _clipOf(t, ServiceLogo.claude).getClip(const Size(24, 24));
    expect(claude.contains(const Offset(4, 12)), isTrue);
    expect(claude.contains(const Offset(20, 12)), isFalse);
    expect(
      find.ancestor(
        of: _tileOf(ServiceLogo.google),
        matching: find.byType(ClipPath),
      ),
      findsNothing,
    );
  });
}
