import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck_wide_layout.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_small_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/engine_control_fakes.dart';
import '../../../../../support/fake_ollama_service.dart';
import '../engine_test_harness.dart';

/// Whether an ancestor of [element] has [key].
bool inside(BuildContext element, Key key) {
  if (element.widget.key == key) return true;
  var found = false;
  element.visitAncestorElements((a) {
    if (a.widget.key == key) found = true;
    return !found;
  });
  return found;
}

/// What the screen reader is told, in order: every announcement sent on
/// `SystemChannels.accessibility` (automation_editor_test.dart's `_hearing`,
/// its announcements only).
List<String> hearing(WidgetTester t) {
  final heard = <String>[];
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final Object text},
      }) {
        heard.add('$text');
      }
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return heard;
}

const _llamacpp = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
Widget _scaled(double s, Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(s)),
    child: child,
  ),
);

/// The whole small card of [e], its urgent action included (the key
/// `engine-small-<e>` is on its tappable part only).
Finder _smallCard(LocalAiBackend e) => find.byWidgetPredicate(
  (w) => w is EngineSmallCard && w.engine == e,
  description: 'EngineSmallCard(${e.name})',
);

/// The column of small cards beside the big card of [watched] ends where
/// it does, within a pixel: the first card level with its top, the last on
/// its base, 12 px between two cards. With [equal], the three are as tall.
void _expectColumnFills(
  WidgetTester t,
  LocalAiBackend watched, {
  bool equal = true,
}) {
  final big = t.getRect(find.byKey(ValueKey('engine-big-${watched.name}')));
  final cards = [
    for (final e in LocalAiBackend.values)
      if (e != watched) t.getRect(_smallCard(e)),
  ];
  expect(cards.first.top, closeTo(big.top, 1), reason: 'first card top');
  expect(cards.last.bottom, closeTo(big.bottom, 1), reason: 'last card base');
  for (var i = 1; i < cards.length; i++) {
    expect(cards[i].top - cards[i - 1].bottom, closeTo(12, 1), reason: 'gap');
  }
  if (equal) {
    for (final card in cards) {
      expect(card.height, closeTo(cards.first.height, 1), reason: 'height');
    }
  }
}

/// The small cards beside the big card of [watched] are laid out as the
/// deck lays them out from scratch: the deck followed every change of
/// theirs.
Future<void> _expectAsFromScratch(
  WidgetTester t,
  LocalAiBackend watched,
) async {
  final small = [
    for (final e in LocalAiBackend.values)
      if (e != watched) e,
  ];
  final now = [for (final e in small) t.getRect(_smallCard(e)).height];
  t
      .renderObject<RenderEngineDeckWideLayout>(
        find.byType(EngineDeckWideLayout),
      )
      .markNeedsLayout();
  await t.pump();
  expect(t.takeException(), isNull, reason: 'laid out from scratch');
  for (final (i, e) in small.indexed) {
    expect(
      now[i],
      closeTo(t.getRect(_smallCard(e)).height, 1),
      reason: '${e.name}, against a layout from scratch',
    );
  }
}

void main() {
  group('EngineDeck', () {
    testWidgets('it opens on the engine in use', (t) async {
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsOneWidget);
      for (final e in ['ollama', 'ds4', 'custom']) {
        expect(find.byKey(ValueKey('engine-small-$e')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('engine-small-llamacpp')), findsNothing);
    });

    testWidgets('a small card comes up big; the engine in use stays', (
      t,
    ) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('engine-small-llamacpp')),
        findsOneWidget,
      );
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'llamacpp');
    });

    testWidgets('away from the page and back: the engine in use again', (
      t,
    ) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
      await t.pumpAndSettle();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: SizedBox()),
        ),
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: EngineDeck(wide: true)),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsOneWidget);
    });

    testWidgets('Orca hears «Ora guardi DwarfStar (DS4)» once the focus is on '
        'its card', (t) async {
      final heard = hearing(t);
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
      await t.pumpAndSettle();
      expect(heard, contains('Ora guardi DwarfStar (DS4)'));
      expect(
        inside(
          FocusManager.instance.primaryFocus!.context!,
          const ValueKey('engine-big-ds4'),
        ),
        isTrue,
      );
    });

    testWidgets('wide: the big card about two thirds, the column of three '
        'about one', (t) async {
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      final big = t
          .getSize(find.byKey(const ValueKey('engine-big-llamacpp')))
          .width;
      final small = t
          .getSize(find.byKey(const ValueKey('engine-small-ds4')))
          .width;
      expect(big / (big + small), closeTo(2 / 3, 0.03));
    });

    // The user, 2026-11-22: «la colonna dei motori non attivi deve essere
    // di riempimento al contenuto del motore selezionato / attivo».
    for (final size in const [Size(1280, 800), Size(1600, 1000)]) {
      testWidgets('wide at ${size.width.toInt()}×${size.height.toInt()}: the '
          'small cards fill the big card\'s height, as tall as each other', (
        t,
      ) async {
        await pumpEnginePart(
          t,
          const EngineDeck(wide: true),
          settings: _llamacpp,
          size: size,
        );
        _expectColumnFills(t, LocalAiBackend.llamacpp);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('the column stays on the big card\'s base when the big card '
        'changes: another engine, then a line more in it', (t) async {
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
        size: const Size(1280, 800),
      );
      await t.tap(find.byKey(const ValueKey('engine-small-custom')));
      await t.pumpAndSettle();
      _expectColumnFills(t, LocalAiBackend.custom);
      final before = t
          .getRect(find.byKey(const ValueKey('engine-big-custom')))
          .height;
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        'ftp://x',
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('custom.save')));
      await t.pump();
      expect(find.textContaining('Indirizzo non valido: '), findsOneWidget);
      expect(
        t.getRect(find.byKey(const ValueKey('engine-big-custom'))).height,
        greaterThan(before),
      );
      _expectColumnFills(t, LocalAiBackend.custom);
    });

    // Review of 2026-11-22 (COLUMN-1): a small card that grows by itself
    // kept the height the column had given it, and its content overflowed.
    testWidgets('a note that comes after the first frame («Ferma Qwen» on '
        'DS4) grows its card, and the column follows', (t) async {
      // Personalizzato in use, Qwen up: the engines' probe answers after
      // the first frame, and only then DS4's card says Qwen holds the GPU.
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: const ExtendedAppSettings(aiBackendPreset: 'custom'),
        live: const EngineLive(
          up: {
            LocalAiBackend.ollama: false,
            LocalAiBackend.ds4: false,
            LocalAiBackend.llamacpp: true,
          },
        ),
        size: const Size(1280, 800),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'no overflow');
      final ds4 = t.getRect(_smallCard(LocalAiBackend.ds4));
      final stop = t.getRect(
        find.descendant(
          of: _smallCard(LocalAiBackend.ds4),
          matching: find.text('Ferma Qwen'),
        ),
      );
      expect(ds4.contains(stop.bottomRight), isTrue, reason: '$stop in $ds4');
      await _expectAsFromScratch(t, LocalAiBackend.custom);
    });

    for (final (inUse, size) in const [
      ('custom', Size(1280, 800)),
      ('ollama', Size(1600, 1000)),
    ]) {
      testWidgets('$inUse in use at ${size.width.toInt()}: «Ferma Qwen» '
          'answers with a long message, which stays in DS4\'s card', (t) async {
        final control = FakeEngineControl()..controllable = false;
        control.answers['stop llamacpp'] = (
          ok: false,
          message:
              'Script qwenctl non trovato in ~/ai/scripts: Qwen3.8-27B va '
              'avviato da terminale.',
        );
        await pumpEnginePart(
          t,
          const EngineDeck(wide: true),
          settings: ExtendedAppSettings(aiBackendPreset: inUse),
          live: const EngineLive(
            up: {
              LocalAiBackend.ollama: true,
              LocalAiBackend.ds4: false,
              LocalAiBackend.llamacpp: true,
            },
          ),
          control: control,
          scripts: false,
          size: size,
        );
        await t.pumpAndSettle();
        final stop = find.descendant(
          of: _smallCard(LocalAiBackend.ds4),
          matching: find.text('Ferma Qwen'),
        );
        await t.ensureVisible(stop);
        await t.pumpAndSettle();
        await t.tap(stop);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'no overflow');
        final message = t.getRect(
          find.descendant(
            of: _smallCard(LocalAiBackend.ds4),
            matching: find.textContaining('non trovato'),
          ),
        );
        final card = t.getRect(_smallCard(LocalAiBackend.ds4));
        expect(
          message.bottom,
          lessThanOrEqualTo(card.bottom),
          reason: 'inside',
        );
        await _expectAsFromScratch(t, LocalAiBackend.values.byName(inUse));
      });
    }

    testWidgets('text at 2x: nothing overflows, wide at 1280×800 or narrow '
        'at the smallest window, 800×600', (t) async {
      for (final (wide, size) in const [
        (true, Size(1280, 800)),
        (false, Size(800, 600)),
      ]) {
        for (final scale in const [1.0, 2.0]) {
          await pumpEnginePart(
            t,
            _scaled(scale, EngineDeck(wide: wide)),
            settings: _llamacpp,
            size: size,
          );
          final why = '${size.width.toInt()} px at ${scale}x';
          expect(t.takeException(), isNull, reason: why);
          final cards = [
            for (final e in [
              LocalAiBackend.ollama,
              LocalAiBackend.ds4,
              LocalAiBackend.custom,
            ])
              t.getRect(_smallCard(e)),
          ];
          if (!wide) continue;
          // One under the other, never on top of each other; the last on
          // the big card's base or, with no room, below it.
          for (var i = 1; i < cards.length; i++) {
            expect(
              cards[i].top - cards[i - 1].bottom,
              closeTo(12, 1),
              reason: why,
            );
          }
          expect(
            cards.last.bottom,
            greaterThanOrEqualTo(
              t
                      .getRect(
                        find.byKey(const ValueKey('engine-big-llamacpp')),
                      )
                      .bottom -
                  1,
            ),
            reason: why,
          );
        }
      }
    });

    testWidgets('narrow: the big card across, then three in a row; one per '
        'row under 520 px', (t) async {
      double top(String e) =>
          t.getTopLeft(find.byKey(ValueKey('engine-small-$e'))).dy;
      await pumpEnginePart(
        t,
        const EngineDeck(wide: false),
        settings: _llamacpp,
        size: const Size(808, 2400),
      );
      expect({top('ollama'), top('ds4'), top('custom')}, hasLength(1));
      expect(
        top('ds4'),
        greaterThan(
          t.getBottomLeft(find.byKey(const ValueKey('engine-big-llamacpp'))).dy,
        ),
      );
      await pumpEnginePart(
        t,
        const EngineDeck(wide: false),
        settings: _llamacpp,
        size: const Size(567, 2400),
      );
      expect({top('ollama'), top('ds4'), top('custom')}, hasLength(3));
    });

    testWidgets('reduced motion: the new card at once', (t) async {
      await pumpEnginePart(
        t,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const EngineDeck(wide: true),
          ),
        ),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
      await t.pump();
      await t.pump(Duration.zero);
      expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
      expect(find.byKey(const ValueKey('engine-big-llamacpp')), findsNothing);
    });

    testWidgets('Tab: the big card\'s controls first, then the small cards', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: _llamacpp,
      );
      final where = StringBuffer();
      for (var i = 0; i < 20; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final e = FocusManager.instance.primaryFocus?.context;
        if (e == null) continue;
        where.write(
          inside(e, const ValueKey('engine-big-llamacpp'))
              ? 'B'
              : [
                  'ollama',
                  'ds4',
                  'custom',
                ].any((n) => inside(e, ValueKey('engine-small-$n')))
              ? 'S'
              : '-',
        );
      }
      expect(where.toString(), matches(RegExp(r'^B+S{3}')));
    });

    testWidgets('no overflow at 519 and 520 px, with text at 1,3', (t) async {
      for (final width in [519.0, 520.0]) {
        await pumpEnginePart(
          t,
          _scaled(1.3, const EngineDeck(wide: false)),
          settings: _llamacpp,
          size: Size(width + 48, 2400),
        );
        expect(t.takeException(), isNull, reason: '$width');
      }
    });

    testWidgets('Personalizzato\'s address: «Salva» validates it and saves it '
        'normalized, and saves nothing else', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'llamacpp',
          customModelName: 'gpt-oss:20b',
        ),
      );
      await t.tap(find.byKey(const ValueKey('engine-small-custom')));
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        'ftp://x',
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('custom.save')));
      await t.pump();
      expect(find.textContaining('Indirizzo non valido: '), findsOneWidget);
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        '127.0.0.1:9000/v1',
      );
      await t.pump();
      expect(find.textContaining('Indirizzo non valido: '), findsNothing);
      await t.tap(find.byKey(const ValueKey('custom.save')));
      await t.pump();
      final s = c.read(extendedSettingsProvider);
      expect(
        (s.ollamaEndpoint, s.customModelName),
        ('http://127.0.0.1:9000/v1', 'gpt-oss:20b'),
      );
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('custom.address')))
            .controller!
            .text,
        'http://127.0.0.1:9000/v1',
      );
    });

    testWidgets('rewriting Personalizzato\'s address forgets its check', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const EngineDeck(wide: true),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
        ),
        // The engines' probe says what the fake server says: off. Left
        // unsaid, Personalizzato in use stays «Controllo…», whose spinner
        // never lets pumpAndSettle settle.
        live: const EngineLive(up: {LocalAiBackend.custom: false}),
        extra: [
          ollamaServiceFactoryProvider.overrideWithValue(
            (_) => FakeOllamaService(reachable: false),
          ),
        ],
      );
      await t.tap(find.byKey(const ValueKey('engine.check')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine.check.result')), findsOneWidget);
      await t.enterText(
        find.byKey(const ValueKey('custom.address')),
        'http://127.0.0.1:9001/v1',
      );
      await t.pump();
      expect(find.byKey(const ValueKey('engine.check.result')), findsNothing);
    });

    testWidgets('the intro names three servers here and one at the address '
        'you write', (t) async {
      await pumpEnginePart(t, const EngineDeck(wide: true));
      expect(
        find.text(
          'Quattro motori: tre server su questa macchina e uno all\'indirizzo '
          'che scrivi. Il motore decide dove vive il modello e quanto va '
          'veloce; la GPU ne regge uno grande per volta.',
        ),
        findsOneWidget,
      );
    });

    group('more', () {
      testWidgets('«Dimentica l\'indirizzo» empties the field too', (t) async {
        await pumpEnginePart(
          t,
          const EngineDeck(wide: true),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://localhost:8080',
          ),
        );
        expect(
          t
              .widget<TextField>(find.byKey(const ValueKey('custom.address')))
              .controller!
              .text,
          'http://localhost:8080',
        );
        await t.tap(find.text('Dimentica l\'indirizzo'));
        await t.pump();
        expect(
          t
              .widget<TextField>(find.byKey(const ValueKey('custom.address')))
              .controller!
              .text,
          isEmpty,
        );
      });

      testWidgets('«Usa questo motore» makes the engine looked at the engine '
          'in use; the deck keeps showing it', (t) async {
        final c = await pumpEnginePart(
          t,
          const EngineDeck(wide: true),
          settings: _llamacpp,
        );
        await t.tap(find.byKey(const ValueKey('engine-small-ds4')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('engine.use')));
        await t.pumpAndSettle();
        expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
        expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('engine-small-llamacpp')),
          findsOneWidget,
        );
      });

      testWidgets('«Tutti i modelli» reaches the page through the deck', (
        t,
      ) async {
        var shown = 0;
        await pumpEnginePart(
          t,
          EngineDeck(wide: true, onShowOllamaModels: () => shown++),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );
        await t.tap(find.byKey(const ValueKey('engine.allModels')));
        expect(shown, 1);
      });

      testWidgets('one primary button at most, also with an address typed '
          'and none saved', (t) async {
        await pumpEnginePart(
          t,
          const EngineDeck(wide: true),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        );
        await t.tap(find.byKey(const ValueKey('engine-small-custom')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const ValueKey('custom.address')),
          'http://127.0.0.1:9000/v1',
        );
        await t.pump();
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Salva'), findsOneWidget);
      });

      testWidgets('the small cards come in the engines\' order, the one '
          'looked at left out', (t) async {
        await pumpEnginePart(
          t,
          const EngineDeck(wide: false),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          size: const Size(808, 2400),
        );
        final lefts = [
          for (final e in [
            LocalAiBackend.ollama,
            LocalAiBackend.llamacpp,
            LocalAiBackend.custom,
          ])
            t.getTopLeft(find.byKey(ValueKey('engine-small-${e.name}'))).dx,
        ];
        expect(lefts, orderedEquals([...lefts]..sort()));
      });
    });
  });
}
