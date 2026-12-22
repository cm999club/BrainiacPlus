// Autonomia at its default size shows its three choices and the power-save
// row without scrolling, at the narrowest and the widest lane. Measured with
// the app's real fonts, the ones the PNG harness loads: the box-glyph test
// font is about twice as wide as Ubuntu and wraps the descriptions into
// lines the app never draws. Skipped where those fonts are missing.
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/autonomy_dial.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';
import '../dashboard_png.dart';

const _ubuntu = '/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf';

void main() {
  group(
    'with the real fonts',
    () {
      // Inside the group: a skipped group never swaps the test font.
      setUpAll(loadDashboardPngFonts);
      setUp(() => SharedPreferences.setMockInitialValues({}));

      final autonomy = builtInTileTypes.firstWhere((t) => t.id == 'autonomy');
      for (final laneWidth in [260.0, 460.0]) {
        testWidgets('Autonomia at its default span in a ${laneWidth.round()} '
            'px lane: the three choices and the power-save row, no '
            'scrolling', (tester) async {
          final span = autonomy.defaultSpan;
          tester.view.physicalSize = const Size(1920, 1080);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            ProviderScope(
              overrides: boardOverrides(),
              child: MaterialApp(
                theme: AppTheme.darkTheme,
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: span.w * laneWidth + (span.w - 1) * 16,
                      height: span.h * 64.0 + (span.h - 1) * 16,
                      child: Builder(
                        builder: (ctx) => autonomy.builder(
                          ctx,
                          BoardTile(
                            id: 'autonomy',
                            type: 'autonomy',
                            span: span,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);
          final scroll = find.ancestor(
            of: find.byType(AutonomyDial),
            matching: find.byType(Scrollable),
          );
          expect(
            tester.state<ScrollableState>(scroll).position.maxScrollExtent,
            0,
          );
          final viewport = tester.getRect(scroll);
          for (final part in [
            find.text('Solo su richiesta'),
            find.text('Assistito'),
            find.text('Proattivo'),
            find.byType(Switch),
          ]) {
            final rect = tester.getRect(part);
            expect(
              rect.top >= viewport.top && rect.bottom <= viewport.bottom,
              isTrue,
              reason: '$part at $rect, the tile shows $viewport',
            );
          }

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(minutes: 3));
        });
      }
    },
    skip: File(_ubuntu).existsSync()
        ? null
        : 'needs the Ubuntu fonts in /usr/share/fonts/truetype/ubuntu',
  );
}
