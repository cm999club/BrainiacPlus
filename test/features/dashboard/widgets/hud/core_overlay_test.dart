// The Core in overlay: Brainiac leaves her tile and floats over the window.
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_shown.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/core_overlay.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard_fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    Size size = const Size(1440, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith((ref) => FixedSettings(settings)),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pump();
    return container;
  }

  Future<void> drain(WidgetTester tester, ProviderContainer container) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  }

  group('the Core tile steps aside', () {
    testWidgets('with the Core in overlay the board has no Core tile', (
      tester,
    ) async {
      final c = await pump(tester, const JarvisDashboard());
      expect(find.byKey(const ValueKey('tile.core')), findsNothing);
      expect(find.byKey(const ValueKey('tile.projects')), findsOneWidget);
      await drain(tester, c);
    });

    for (final (size, there) in const [
      (Size(1440, 900), false),
      (Size(1100, 900), true),
    ]) {
      testWidgets('while editing at ${size.width} the Core tile is '
          '${there ? 'back in the list' : 'still away'}', (tester) async {
        final c = await pump(tester, const JarvisDashboard(), size: size);
        c.read(boardEditModeProvider.notifier).state = true;
        await tester.pump();
        expect(
          find.byKey(const ValueKey('tile.core')),
          there ? findsOneWidget : findsNothing,
        );
        await drain(tester, c);
      });
    }

    for (final settings in const [
      ExtendedAppSettings(coreOverlayEnabled: false),
      ExtendedAppSettings(brainiacGuideEnabled: false),
    ]) {
      testWidgets('with the overlay off the tile stays '
          '(guide ${settings.brainiacGuideEnabled}, '
          'overlay ${settings.coreOverlayEnabled})', (tester) async {
        final c = await pump(
          tester,
          const JarvisDashboard(),
          settings: settings,
        );
        expect(find.byKey(const ValueKey('tile.core')), findsOneWidget);
        await drain(tester, c);
      });
    }
  });

  group('withoutCoreTile', () {
    const a = BoardTile(id: 'a', type: 'lastProject', span: TileSpan(2, 4));
    const core = BoardTile(id: 'core', type: 'core', span: TileSpan(1, 4));
    const b = BoardTile(id: 'b', type: 'quickActions', span: TileSpan(1, 4));

    test('the lanes go to the tile before it', () {
      final out = withoutCoreTile(
        const BoardLayout([a, core, b]),
        maxLanesOf: (_) => 4,
      );
      expect(out.tiles.map((t) => t.id), ['a', 'b']);
      expect(out.tiles.first.span.w, 3);
      expect(out.tiles.first.span.h, 4);
    });

    test('first in the row: the lanes go to the tile after it', () {
      final out = withoutCoreTile(
        const BoardLayout([core, b]),
        maxLanesOf: (_) => 4,
      );
      expect(out.tiles.single.span.w, 2);
    });

    test('never past the widest span of that tile', () {
      final out = withoutCoreTile(
        const BoardLayout([a, core]),
        maxLanesOf: (_) => 2,
      );
      expect(out.tiles.single.span.w, 2);
    });

    test('on a board arranged by hand nobody grows', () {
      final out = withoutCoreTile(
        BoardLayout([
          a.copyWith(rect: const BoardRect(0, 0, 24, 16)),
          core.copyWith(rect: const BoardRect(24, 0, 12, 16)),
        ]),
        maxLanesOf: (_) => 4,
      );
      expect(out.tiles.single.rect, const BoardRect(0, 0, 24, 16));
      expect(out.tiles.single.span, const TileSpan(2, 4));
    });

    test('a board without the Core is the same board', () {
      const board = BoardLayout([a, b]);
      expect(
        identical(withoutCoreTile(board, maxLanesOf: (_) => 4), board),
        isTrue,
      );
    });
  });

  group('CoreOverlay', () {
    const overlay = Stack(children: [Positioned.fill(child: CoreOverlay())]);

    testWidgets('she is there, with the Core line in her bubble', (
      tester,
    ) async {
      final c = await pump(tester, overlay);
      expect(find.byType(BrainiacFigure), findsOneWidget);
      expect(find.byKey(const ValueKey('core-overlay')), findsOneWidget);
      await drain(tester, c);
    });

    testWidgets('a tap asks for the chat', (tester) async {
      final c = await pump(tester, overlay);
      expect(c.read(chatOverlayRequestProvider), 0);
      await tester.tap(find.byKey(const ValueKey('core-overlay')));
      await tester.pump();
      expect(c.read(chatOverlayRequestProvider), 1);
      await drain(tester, c);
    });

    testWidgets('dragged, she lands inside the window and remembers it', (
      tester,
    ) async {
      final c = await pump(tester, overlay);
      final her = find.byKey(const ValueKey('core-overlay'));
      final before = tester.getTopLeft(her);
      await tester.drag(her, const Offset(-600, -400));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final after = tester.getTopLeft(her);
      expect(after.dx, lessThan(before.dx - 500));
      expect(after.dy, lessThan(before.dy - 300));

      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(kCoreOverlayPrefsKey);
      expect(saved, isNotNull);
      expect(double.parse(saved![0]), lessThan(0.94));

      // Thrown past the edge, she stays inside.
      await tester.drag(her, const Offset(-3000, -3000));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getTopLeft(her).dx, greaterThanOrEqualTo(0));
      expect(tester.getTopLeft(her).dy, greaterThanOrEqualTo(0));
      await drain(tester, c);
    });
  });
}
