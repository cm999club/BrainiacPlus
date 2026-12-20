// Every tile type at every size it allows, at the narrowest and the widest
// lane (spec §7): no exception, and no title cut. A one-lane board (a 320 px
// window) gives every tile one lane whatever its minimum, so that case is
// checked too, for exceptions only.
import 'dart:math';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/board_packing.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/heard_strip.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';
import '../jarvis_core_test.dart' show expectReadoutInsideOrb;

/// Draws [type] alone at [w]×[h] cells of a [laneWidth] lane.
Future<void> _pumpTile(
  WidgetTester tester,
  TileType type, {
  required int w,
  required int h,
  required double laneWidth,
  List<Override> overrides = const [],
}) async {
  // Big enough for the largest tile (4×10 at 460 px): a smaller view would
  // squeeze the SizedBox below the size under test.
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...boardOverrides(last: kLastRete7),
        sphereCoreSettings(),
        ...overrides,
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: w * laneWidth + (w - 1) * 16,
              height: h * 64.0 + (h - 1) * 16,
              child: Builder(
                builder: (ctx) => type.builder(
                  ctx,
                  BoardTile(id: type.id, type: type.id, span: TileSpan(w, h)),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Takes the tile down and lets its timers run out.
Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 3));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final type in builtInTileTypes) {
    for (final laneWidth in [260, 460]) {
      for (var w = type.minSpan.w; w <= min(type.maxSpan.w, 4); w++) {
        for (var h = type.minSpan.h; h <= type.maxSpan.h; h++) {
          testWidgets('${type.id} $w×$h at ${laneWidth}px', (tester) async {
            await _pumpTile(
              tester,
              type,
              w: w,
              h: h,
              laneWidth: laneWidth.toDouble(),
            );

            expect(tester.takeException(), isNull);
            expect(
              tester
                  .renderObject<RenderParagraph>(find.byKey(TileFrame.titleKey))
                  .didExceedMaxLines,
              isFalse,
            );
            await _drain(tester);
          });
        }
      }
    }

    // The one-lane board of a 320 px window: every tile gets one lane,
    // whatever its minimum. Exceptions only: in the box-glyph test font
    // «Riepilogo del giorno» alone is 280 px, wider than any frame there.
    if (type.minSpan.w > 1) {
      for (var h = type.minSpan.h; h <= type.maxSpan.h; h++) {
        testWidgets('${type.id} 1×$h at 280px', (tester) async {
          await _pumpTile(tester, type, w: 1, h: h, laneWidth: 280);

          expect(tester.takeException(), isNull);
          await _drain(tester);
        });
      }
    }
  }

  // With the ear open, the heard phrase and «Invia al Core» stay whole and
  // tappable at every Core height (3 rows is the lowest), on a one-lane
  // Core at both lane widths and on the 3-lane Core of a 1100 px window,
  // whether the presence line takes one line or two.
  group('core with the ear open', () {
    const heard =
        'Brainiac, apri il progetto rete7 e lancia i test di '
        'integrazione su Linux';
    const presences = {
      1: 'Qwen online',
      2:
          'Pronto · DwarfStar (DS4) online · una riga di presenza '
          'lunga come quelle vere, e anche di più',
    };
    final core = builtInTileTypes.firstWhere((t) => t.id == 'core');

    for (final (w, laneWidth) in [
      (1, 260.0),
      (1, 460.0),
      (3, laneWidthFor(1100 - 40, 3)),
    ]) {
      for (final MapEntry(key: lines, value: line) in presences.entries) {
        testWidgets('$w×3 at ${laneWidth.round()}px, a $lines-line '
            'presence: «Invia al Core» is whole and sends', (tester) async {
          FixedAmbient? ambient;
          await _pumpTile(
            tester,
            core,
            w: w,
            h: 3,
            laneWidth: laneWidth,
            overrides: [
              jarvisPresenceProvider.overrideWithValue(
                JarvisPresence(
                  mood: JarvisMood.thinking,
                  line: line,
                  queued: 2,
                  running: 3,
                ),
              ),
              ambientListeningProvider.overrideWith(
                (ref) => ambient = FixedAmbient(ref, AmbientState.listening),
              ),
              ambientHeardProvider.overrideWith(
                (ref) => HeardEntry(
                  transcript: heard,
                  addressed: true,
                  at: kBoardNow,
                ),
              ),
            ],
          );

          expect(tester.takeException(), isNull);
          // The case is the one its name says: 13 px at height 1.4.
          expect(
            tester.getSize(find.text(line)).height,
            closeTo(lines * 13 * 1.4, 0.5),
          );

          final viewport = tester.getRect(
            find.ancestor(
              of: find.byType(HeardStrip),
              matching: find.byType(Scrollable),
            ),
          );
          final send = find.widgetWithIcon(IconButton, AppIcons.send);
          for (final (what, part) in [
            ('the heard phrase', find.text('«$heard»')),
            ('«Invia al Core»', send),
          ]) {
            final rect = tester.getRect(part);
            expect(
              rect.top >= viewport.top - 0.01 &&
                  rect.bottom <= viewport.bottom + 0.01,
              isTrue,
              reason: '$what at $rect, the strip shows $viewport',
            );
          }

          // The smallest Core sphere: its readout is gone or in the orb.
          expectReadoutInsideOrb(tester, find.byType(JarvisCore));

          await tester.tap(send);
          expect(ambient!.sends, 1);
          await _drain(tester);
        });
      }
    }
  });
}
