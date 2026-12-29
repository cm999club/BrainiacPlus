import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_tile.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_watermark.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_mark.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/find_service_mark.dart';
import '../engine_test_harness.dart';

// The user, 2026-11-22: «mostra le grandissime sulla destra come filigrana,
// e le lasci piccole sulla sinistra come titolo». Qwen in use: the small
// cards are Ollama, DS4 and Personalizzato, as in the user's screenshot.

/// Ollama's model, as in the user's screenshot: long enough for its line to
/// run under the watermark.
const _ollamaModel = 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M';

const _settings = ExtendedAppSettings(
  aiBackendPreset: 'llamacpp',
  ollamaModelName: _ollamaModel,
);

const _small = [
  LocalAiBackend.ollama,
  LocalAiBackend.ds4,
  LocalAiBackend.custom,
];

/// Personalizzato's mark, in the order the user named them.
const _trio = [ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google];

/// The whole small card of [e].
Finder _card(LocalAiBackend e) => find.byWidgetPredicate(
  (w) => w is EngineTile && w.family == EngineFamily.of(e),
  description: 'EngineTile(${e.name})',
);

Finder _watermark(LocalAiBackend e) =>
    find.descendant(of: _card(e), matching: find.byType(EngineWatermark));

/// The logo the watermark draws, where it is drawn (its scale included).
Finder _watermarkLogo(LocalAiBackend e) =>
    find.descendant(of: _watermark(e), matching: find.byType(EngineMark));

/// The settings page under the deck, as the app paints it near the deck
/// (sampled off `settings_png_test.dart`'s pictures), but even: the app's
/// own Scaffold is transparent over the screen's gradient, and a test needs
/// an opaque ground the same everywhere to tell what the watermark adds.
const _nightPage = Color(0xFF1A1745);
const _dayPage = Color(0xFF6C56EF);

Future<void> _pumpDeck(
  WidgetTester t, {
  bool dark = true,
  EngineLive live = const EngineLive(
    up: {
      LocalAiBackend.ollama: false,
      LocalAiBackend.ds4: false,
      LocalAiBackend.llamacpp: false,
    },
  ),
}) => pumpEnginePart(
  t,
  ColoredBox(color: dark ? _nightPage : _dayPage, child: const EngineDeck()),
  settings: _settings,
  live: live,
  size: const Size(1280, 800),
  dark: dark,
);

/// [c]'s three channels, 0–255.
List<int> _rgb(Color c) => [
  for (final v in [c.r, c.g, c.b]) (v * 255).round(),
];

/// [painted] is [want] within [within] per channel.
bool _near(Color painted, List<double> want, {int within = 3}) => [
  for (final (i, v) in _rgb(painted).indexed) (v - want[i]).abs() <= within,
].every((ok) => ok);

/// Lets the logos' files load and decode, outside the test's fake clock,
/// then paints them: as `settings_png_test.dart` does.
Future<void> _decodeLogos(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// The page as painted, read pixel by pixel, at global positions.
class _Shot {
  _Shot(this._bytes, this._width, this._origin);

  final ByteData _bytes;
  final int _width;
  final Offset _origin;

  Color at(Offset global) {
    final p = global - _origin;
    final i = (p.dy.floor() * _width + p.dx.floor()) * 4;
    return Color.fromARGB(
      _bytes.getUint8(i + 3),
      _bytes.getUint8(i),
      _bytes.getUint8(i + 1),
      _bytes.getUint8(i + 2),
    );
  }
}

/// The deck as painted, on its page: the outermost repaint boundary above
/// it.
Future<_Shot> _shoot(WidgetTester t) async {
  RenderRepaintBoundary? boundary;
  for (
    RenderObject? node = t.renderObject(find.byType(EngineDeck));
    node != null;
    node = node.parent
  ) {
    if (node is RenderRepaintBoundary) boundary = node;
  }
  final origin = boundary!.localToGlobal(Offset.zero);
  late _Shot shot;
  await t.runAsync(() async {
    final image = await boundary!.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    shot = _Shot(bytes!, image.width, origin);
    image.dispose();
  });
  return shot;
}

void main() {
  group('EngineWatermark', () {
    testWidgets('every small card wears its service\'s logo big on its '
        'right, cut by the card\'s edge; the small one stays at the left, '
        'as the title', (t) async {
      await _pumpDeck(t);
      for (final (e, logos) in [
        (LocalAiBackend.ollama, [ServiceLogo.ollama]),
        (LocalAiBackend.ds4, [ServiceLogo.dwarfStar]),
        (LocalAiBackend.custom, _trio),
      ]) {
        expect(_watermark(e), findsOneWidget, reason: e.name);
        expect(t.widget<EngineWatermark>(_watermark(e)).engine, e);
        final card = t.getRect(_card(e));
        final logo = t.getRect(_watermarkLogo(e));
        // Far bigger than the title's 20 px: four times for one logo,
        // three for each of Personalizzato's three side by side.
        expect(
          logo.height,
          greaterThanOrEqualTo(e == LocalAiBackend.custom ? 60 : 80),
          reason: e.name,
        );
        // On the right, clear of the title, and past the card's edge,
        // which cuts it.
        expect(logo.center.dx, greaterThan(card.center.dx), reason: e.name);
        expect(logo.left, greaterThan(card.left + card.width / 4));
        expect(logo.right, greaterThan(card.right), reason: e.name);
        // The title keeps its small logo, at the left.
        final title = find.descendant(
          of: _card(e),
          matching: findServiceMark(
            logos,
            size: e == LocalAiBackend.custom ? 20 : 34,
          ),
        );
        expect(title, findsOneWidget, reason: e.name);
        expect(t.getRect(title).left, lessThan(card.left + 24));
      }
    });

    // The user, 2026-12-29: DwarfStar's logo bigger and lower on the right,
    // Personalizzato's icons staggered.
    testWidgets('DwarfStar stands large on the lower right; the three logos '
        'of Personalizzato are staggered', (t) async {
      await _pumpDeck(t);
      final card = t.getRect(_card(LocalAiBackend.ds4));
      final ds4 = t.getRect(_watermarkLogo(LocalAiBackend.ds4));
      final ollama = t.getRect(_watermarkLogo(LocalAiBackend.ollama));
      expect(ds4.height, greaterThan(ollama.height * 1.5));
      // The peaks, inside their tile (dwarfstar.svg): their base on the
      // card's lower edge, all but their tip end inside it.
      final base = ds4.top + ds4.height * 0.742;
      expect(base, greaterThanOrEqualTo(card.bottom));
      expect(base, lessThan(card.bottom + card.height * 0.1));
      expect(ds4.top + ds4.height * 0.26, greaterThan(card.top));

      final marks = t
          .widgetList<EngineMark>(
            find.descendant(
              of: _card(LocalAiBackend.custom),
              matching: find.byType(EngineMark),
            ),
          )
          .toList();
      expect(marks, hasLength(2));
      for (final m in marks) {
        expect(m.stagger, EngineMark.cardStagger);
      }
    });

    testWidgets('Orca: each card is still one node with its name and state; '
        'the watermark says nothing', (t) async {
      final semantics = t.ensureSemantics();
      await _pumpDeck(t);
      for (final (e, state) in [
        (LocalAiBackend.ollama, 'Spento'),
        (LocalAiBackend.ds4, 'Spento'),
        (LocalAiBackend.custom, null),
      ]) {
        expect(_watermark(e), findsOneWidget, reason: e.name);
        final card = t.getSemantics(
          find.descendant(of: _card(e), matching: find.byType(InkWell)),
        );
        // Its name, what it is for, its state and, on Ollama, «In uso».
        final said = card.label.split('\n');
        expect(said.first, EngineFamily.of(e).label);
        expect(
          said,
          hasLength(state == null ? 2 : (e == _small.first ? 4 : 3)),
        );
        if (state != null) expect(said[2], state, reason: e.name);
        expect(card.childrenCount, 0, reason: e.name);
      }
      semantics.dispose();
    });

    testWidgets('a tap anywhere on a card brings it up big, on its watermark '
        'too and in the room the column gave it', (t) async {
      await _pumpDeck(t);
      final ds4 = t.getRect(_card(LocalAiBackend.ds4));
      await t.tapAt(
        t.getRect(_watermarkLogo(LocalAiBackend.ds4)).intersect(ds4).center,
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);

      // Under the model line: the room a full column adds to a card.
      final ollama = t.getRect(_card(LocalAiBackend.ollama));
      await t.tapAt(Offset(ollama.left + 24, ollama.bottom - 8));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine-big-ollama')), findsOneWidget);
    });

    // Review of 2026-11-22, M7: the marks it draws exclude themselves from
    // the semantics today (ServiceMark, images excluded), so Orca hears one
    // node per card with or without the watermark's own exclusion; the
    // watermark keeps it, so a mark that one day says its name stays
    // silent here.
    testWidgets('the watermark shuts its logo off from the screen reader '
        'itself', (t) async {
      await _pumpDeck(t);
      for (final e in _small) {
        expect(
          find.descendant(
            of: _watermark(e),
            matching: find.ancestor(
              of: _watermarkLogo(e),
              matching: find.byWidgetPredicate(
                (w) => w is ExcludeSemantics && w.excluding,
              ),
            ),
          ),
          findsOneWidget,
          reason: e.name,
        );
      }
    });

    for (final dark in [true, false]) {
      testWidgets('the watermark shows, darker than the glass beside it — '
          '${dark ? 'dark' : 'light'} theme', (t) async {
        await _pumpDeck(t, dark: dark);
        await _decodeLogos(t);
        final shot = await _shoot(t);
        for (final e in _small) {
          final card = t.getRect(_card(e));
          final logo = t.getRect(_watermarkLogo(e)).intersect(card.deflate(3));
          var darkest = 1.0;
          for (var y = logo.top.ceil(); y < logo.bottom.floor(); y += 2) {
            // The same line of the glass with nothing on it, at its left.
            final beside = relativeLuminance(
              shot.at(Offset(card.left + 6, y.toDouble())),
            );
            for (var x = logo.left.ceil(); x < logo.right.floor(); x += 2) {
              final lum = relativeLuminance(
                shot.at(Offset(x.toDouble(), y.toDouble())),
              );
              final ratio = (lum + .001) / (beside + .001);
              if (ratio < darkest) darkest = ratio;
            }
          }
          expect(darkest, lessThan(0.9), reason: e.name);
        }
      });
    }
  });

  // Review of 2026-11-22, M13: the ink's own arithmetic, away from any
  // logo's file. A pixel lays as much black as it is dark, times the
  // strength.
  testWidgets('inkOf: black lays the whole strength, white nothing, '
      'mid grey about half', (t) async {
    t.view.physicalSize = const Size(300, 100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const ground = _dayPage;
    const frame = ValueKey('ink');
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: frame,
            child: ColoredBox(
              color: ground,
              child: ColorFiltered(
                colorFilter: inkOf(0.5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final c in const [
                      Color(0xFFFFFFFF),
                      Color(0xFF000000),
                      Color(0xFF808080),
                    ])
                      SizedBox(
                        width: 100,
                        height: 100,
                        child: ColoredBox(color: c),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    late ByteData bytes;
    await t.runAsync(() async {
      final image = await t
          .renderObject<RenderRepaintBoundary>(find.byKey(frame))
          .toImage();
      bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
    });
    final shot = _Shot(bytes, 300, Offset.zero);
    List<double> times(double keep) => [for (final v in _rgb(ground)) v * keep];
    // Grey 0x80: luminance 128/255, so 0,5 × (1 − 0,502) of black.
    for (final (x, want, what) in [
      (50.0, times(1), 'white'),
      (150.0, times(0.5), 'black'),
      (250.0, times(1 - 0.5 * (1 - 128 / 255)), 'grey'),
    ]) {
      final painted = shot.at(Offset(x, 50));
      expect(
        _near(painted, want, within: 2),
        isTrue,
        reason:
            '$what: painted ${_rgb(painted)}, expected about '
            '${want.map((v) => v.round()).toList()}',
      );
    }
  });
}
