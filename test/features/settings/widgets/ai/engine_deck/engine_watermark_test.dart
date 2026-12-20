import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/widgets/logo_tile.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_small_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_state.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_watermark.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_mark.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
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

/// How dark the watermark's black ink is at its darkest, by theme (spec
/// 2026-11-21-engine-deck, §15): written here, not read from the widget, so
/// a change to the widget's numbers shows.
const _inkDark = 0.6;
const _inkLight = 0.45;
const _small = [
  LocalAiBackend.ollama,
  LocalAiBackend.ds4,
  LocalAiBackend.custom,
];

/// Personalizzato's mark, in the order the user named them.
const _trio = [ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google];

/// The whole small card of [e].
Finder _card(LocalAiBackend e) => find.byWidgetPredicate(
  (w) => w is EngineSmallCard && w.engine == e,
  description: 'EngineSmallCard(${e.name})',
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
  ColoredBox(
    color: dark ? _nightPage : _dayPage,
    child: const EngineDeck(wide: true),
  ),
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

/// Where [element] is drawn on the screen, its transforms included.
Rect _rectOf(Element element) {
  final box = element.renderObject! as RenderBox;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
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
        expect(
          t
              .widget<SettingsCard>(
                find.descendant(
                  of: _card(e),
                  matching: find.byType(SettingsCard),
                ),
              )
              .clipBehavior,
          isNot(Clip.none),
          reason: e.name,
        );
        // The title keeps its small logo, at the left.
        final title = find.descendant(
          of: _card(e),
          matching: findServiceMark(logos, size: 20),
        );
        expect(title, findsOneWidget, reason: e.name);
        expect(t.getRect(title).left, lessThan(card.left + 24));
      }
    });

    testWidgets('Orca: each card is still one node with its name and state; '
        'the watermark says nothing', (t) async {
      final semantics = t.ensureSemantics();
      await _pumpDeck(t);
      for (final (e, state) in [
        (LocalAiBackend.ollama, EngineState.off),
        (LocalAiBackend.ds4, EngineState.off),
        (LocalAiBackend.custom, EngineState.unprobed),
      ]) {
        expect(_watermark(e), findsOneWidget, reason: e.name);
        final card = t.getSemantics(
          find.descendant(of: _card(e), matching: find.byType(SettingsCard)),
        );
        final nodes = card.debugListChildrenInOrder(
          DebugSemanticsDumpOrder.traversalOrder,
        );
        expect(nodes, hasLength(1), reason: e.name);
        expect(
          nodes.single.label,
          '${LocalAiPresets.label(e)}, ${engineStateWord(state)}',
        );
        expect(nodes.single.childrenCount, 0, reason: e.name);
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

    // Review of 2026-11-22, M8: without its IgnorePointer the watermark
    // took the pointer wherever the card's content leaves room, here the
    // margin of DS4's urgent action, «Ferma Qwen», at the card's foot.
    testWidgets('a pointer never lands on the watermark, also where the '
        'card\'s content leaves room', (t) async {
      await _pumpDeck(
        t,
        live: const EngineLive(
          up: {
            LocalAiBackend.ollama: false,
            LocalAiBackend.ds4: false,
            LocalAiBackend.llamacpp: true,
          },
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: _card(LocalAiBackend.ds4),
          matching: find.text('Ferma Qwen'),
        ),
        findsOneWidget,
      );
      final card = t.getRect(_card(LocalAiBackend.ds4));
      final point = Offset(card.right - 6, card.bottom - 6);
      expect(
        t.getRect(_watermarkLogo(LocalAiBackend.ds4)).contains(point),
        isTrue,
      );
      final watermark = <Object>{
        for (final el
            in find
                .descendant(
                  of: _watermark(LocalAiBackend.ds4),
                  matching: find.byWidgetPredicate((_) => true),
                )
                .evaluate())
          ?el.renderObject,
      };
      final hits = [
        for (final entry in t.hitTestOnBinding(point).path)
          if (watermark.contains(entry.target)) entry.target,
      ];
      expect(hits, isEmpty);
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
      testWidgets('the watermark only darkens the card, so the text on it '
          'reads as before, and it shows — ${dark ? 'dark' : 'light'} '
          'theme', (t) async {
        await _pumpDeck(t, dark: dark);
        await _decodeLogos(t);
        final shot = await _shoot(t);
        for (final e in _small) {
          final card = t.getRect(_card(e));
          // What the card paints with nothing on it: low at its left, under
          // the model line, where neither text nor watermark goes.
          final ground = shot.at(Offset(card.left + 20, card.bottom - 10));
          expect(ground.a, 1.0, reason: '${e.name}: an opaque page');
          final groundLum = relativeLuminance(ground);
          // What the card draws besides the watermark: text and icons, the
          // title's and the model's logos, the pills.
          final drawn = [
            for (final type in const [
              RichText,
              StatusPill,
              EngineInUseTag,
              LogoTile,
            ])
              for (final el
                  in find
                      .descendant(of: _card(e), matching: find.byType(type))
                      .evaluate())
                if (el.findAncestorWidgetOfExactType<EngineWatermark>() == null)
                  _rectOf(el).inflate(3),
          ];
          final area = t.getRect(_watermarkLogo(e)).intersect(card);
          // The card's rounded corners (radius 16) and its border left out.
          final inside = RRect.fromRectAndRadius(
            card,
            const Radius.circular(16),
          ).deflate(3);
          expect(area.isEmpty, isFalse, reason: e.name);
          var lightest = 0.0;
          var darkest = ground;
          var sampled = 0;
          var untouched = 0;
          for (var y = area.top.ceil(); y < area.bottom.floor(); y += 2) {
            for (var x = area.left.ceil(); x < area.right.floor(); x += 2) {
              final p = Offset(x.toDouble(), y.toDouble());
              if (!inside.contains(p) || drawn.any((r) => r.contains(p))) {
                continue;
              }
              final pixel = shot.at(p);
              final lum = relativeLuminance(pixel);
              sampled++;
              if (lum > lightest) lightest = lum;
              if (lum < relativeLuminance(darkest)) darkest = pixel;
              if (_near(pixel, [for (final v in _rgb(ground)) v.toDouble()])) {
                untouched++;
              }
            }
          }
          expect(
            lightest,
            lessThanOrEqualTo(groundLum + 0.002),
            reason: '${e.name}: nothing lighter than the card under its text',
          );
          // It shows, at the theme's strength: the logo's black (Ollama's
          // llama, DwarfStar's symbol, ChatGPT's knot) lays exactly that
          // much black over the card.
          final ink = dark ? _inkDark : _inkLight;
          final want = [for (final v in _rgb(ground)) v * (1 - ink)];
          expect(
            _near(darkest, want),
            isTrue,
            reason:
                '${e.name}: darkest ${_rgb(darkest)}, expected about '
                '${want.map((v) => v.round()).toList()} (ink $ink)',
          );
          // Only the logo's dark parts lay ink: the white of its tile, most
          // of the logo, leaves the card as it is.
          expect(
            untouched / sampled,
            greaterThan(0.4),
            reason: '${e.name}: $untouched of $sampled untouched',
          );
        }

        // Review of 2026-11-22, M12: the watermark is behind the content.
        // Ollama's model line runs under it: its glyphs keep their ink
        // there, where a watermark over the text would darken them.
        final ollama = t.getRect(_card(LocalAiBackend.ollama));
        final logo = t
            .getRect(_watermarkLogo(LocalAiBackend.ollama))
            .intersect(ollama);
        final text = t.getRect(
          find.descendant(
            of: _card(LocalAiBackend.ollama),
            matching: find.text(_ollamaModel),
          ),
        );
        var inside = 1.0;
        var outside = 1.0;
        var under = 0;
        // The glyph rows only (the test font fills each glyph's box; the
        // line's height leaves ground above and below), and not the last
        // glyph, the «…».
        for (
          var y = (text.center.dy - 4).ceil();
          y < (text.center.dy + 4).floor();
          y++
        ) {
          for (var x = text.left.ceil(); x < (text.right - 14).floor(); x++) {
            final p = Offset(x.toDouble(), y.toDouble());
            final lum = relativeLuminance(shot.at(p));
            if (logo.contains(p)) {
              under++;
              if (lum < inside) inside = lum;
            } else if (lum < outside) {
              outside = lum;
            }
          }
        }
        expect(under, greaterThan(100), reason: 'the line runs under it');
        expect(
          inside,
          greaterThan(outside - 0.1),
          reason:
              'the darkest glyph pixel under the watermark ($inside) as '
              'the darkest away from it ($outside)',
        );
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
