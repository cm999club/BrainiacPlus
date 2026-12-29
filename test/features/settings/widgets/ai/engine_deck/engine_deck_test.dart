import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  group('EngineDeck', () {
    testWidgets('it opens on the engine in use', (t) async {
      await pumpEnginePart(t, const EngineDeck(), settings: _llamacpp);
      expect(find.byKey(const ValueKey('engine-big-ollama')), findsOneWidget);
      // The engines are three, and all there: Qwen is a model of Ollama's.
      final tiles = t.widgetList<EngineTile>(find.byType(EngineTile));
      expect(tiles.map((w) => w.family), EngineFamily.values);
      expect(tiles.map((w) => w.watched), [true, false, false]);
    });

    testWidgets('a tile shows its engine below; the engine in use stays', (
      t,
    ) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-tile-ds4')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'llamacpp');
    });

    testWidgets('away from the page and back: the engine in use again', (
      t,
    ) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-tile-ds4')));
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
            home: Scaffold(body: SingleChildScrollView(child: EngineDeck())),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('engine-big-ollama')), findsOneWidget);
    });

    testWidgets('Orca hears «Ora guardi DwarfStar (DS4)» once the focus is on '
        'its card', (t) async {
      final heard = hearing(t);
      await pumpEnginePart(t, const EngineDeck(), settings: _llamacpp);
      await t.tap(find.byKey(const ValueKey('engine-tile-ds4')));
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

    testWidgets('reduced motion: the new card at once', (t) async {
      await pumpEnginePart(
        t,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const EngineDeck(),
          ),
        ),
        settings: _llamacpp,
      );
      await t.tap(find.byKey(const ValueKey('engine-tile-ds4')));
      await t.pump();
      await t.pump(Duration.zero);
      expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
      expect(find.byKey(const ValueKey('engine-big-ollama')), findsNothing);
    });

    testWidgets('the engines in a row, one per row when narrow', (t) async {
      double top(String e) =>
          t.getTopLeft(find.byKey(ValueKey('engine-tile-$e'))).dy;
      for (final (width, rows) in const [(900.0, 1), (560.0, 3)]) {
        await pumpEnginePart(
          t,
          const EngineDeck(),
          settings: _llamacpp,
          size: Size(width, 2400),
        );
        expect({top('ollama'), top('ds4'), top('custom')}, hasLength(rows));
      }
    });

    testWidgets('Tab: the engines first, then the card of the one shown', (
      t,
    ) async {
      await pumpEnginePart(t, const EngineDeck(), settings: _llamacpp);
      final where = StringBuffer();
      for (var i = 0; i < 8; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final e = FocusManager.instance.primaryFocus?.context;
        if (e == null) continue;
        where.write(
          inside(e, const ValueKey('engine-big-ollama'))
              ? 'B'
              : inside(e, const ValueKey('engine-step-engine'))
              ? 'T'
              : '-',
        );
      }
      expect(where.toString(), startsWith('TTTB'));
    });

    testWidgets('the first line says who answers: the Qwen loaded, with '
        'Ollama', (t) async {
      await pumpEnginePart(
        t,
        const EngineDeck(),
        settings: _llamacpp,
        live: const EngineLive(up: {LocalAiBackend.llamacpp: true}),
        qwenLoaded: '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf',
      );
      await t.pump();
      final line = find.byKey(const ValueKey('engine.answering'));
      for (final text in ['Adesso risponde', 'Qwen3.8-27B', 'con Ollama']) {
        expect(
          find.descendant(of: line, matching: find.text(text)),
          findsOneWidget,
        );
      }
    });

    for (final (platform, families) in const [
      (TargetPlatform.macOS, ['ollama', 'ds4', 'custom']),
      (TargetPlatform.windows, ['ollama', 'custom']),
    ]) {
      testWidgets('${platform.name}: the engines it can have, and how each is '
          'installed in place of the buttons', (t) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await pumpEnginePart(
            t,
            const EngineDeck(),
            settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
            scripts: false,
          );
          expect([
            for (final w in t.widgetList<EngineTile>(find.byType(EngineTile)))
              w.family.name,
          ], families);
          expect(
            find.byKey(const ValueKey('engine.mac.ollama')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('engine.group.server')),
            findsNothing,
          );
          expect(find.byKey(const ValueKey('engine.how')), findsNothing);
          await t.tap(find.byKey(const ValueKey('engine-tile-custom')));
          await t.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('engine.mac.llamacpp')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('engine.mac.ollama')), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets(
      'no overflow from a small window to a wide one, with text at 1 and 2',
      (t) async {
        for (final (width, scale) in const [
          (519.0, 1.3),
          (800.0, 1.0),
          (800.0, 2.0),
          (1280.0, 1.0),
          (1280.0, 2.0),
          (1920.0, 1.0),
        ]) {
          for (final watched in EngineFamily.values) {
            await pumpEnginePart(
              t,
              _scaled(scale, const EngineDeck()),
              settings: _llamacpp,
              size: Size(width, 3600),
            );
            await t.tap(find.byKey(ValueKey('engine-tile-${watched.name}')));
            await t.pumpAndSettle();
            expect(t.takeException(), isNull, reason: '$width $scale $watched');
          }
        }
      },
    );

    testWidgets('Personalizzato\'s address: «Salva» validates it and saves it '
        'normalized, and saves nothing else', (t) async {
      final c = await pumpEnginePart(
        t,
        const EngineDeck(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'llamacpp',
          customModelName: 'gpt-oss:20b',
        ),
      );
      await t.tap(find.byKey(const ValueKey('engine-tile-custom')));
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
        const EngineDeck(),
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

    group('more', () {
      testWidgets('«Dimentica l\'indirizzo» empties the field too', (t) async {
        await pumpEnginePart(
          t,
          const EngineDeck(),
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
          const EngineDeck(),
          settings: _llamacpp,
        );
        await t.tap(find.byKey(const ValueKey('engine-tile-ds4')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('engine.use')));
        await t.pumpAndSettle();
        expect(c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
        expect(find.byKey(const ValueKey('engine-big-ds4')), findsOneWidget);
      });

      testWidgets('«Scarica altri modelli» reaches the page through the deck', (
        t,
      ) async {
        var shown = 0;
        await pumpEnginePart(
          t,
          EngineDeck(onShowOllamaModels: () => shown++),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
        );
        await t.tap(find.byKey(const ValueKey('engine.allModels')));
        expect(shown, 1);
      });

      testWidgets('one primary button at most, also with an address typed '
          'and none saved', (t) async {
        await pumpEnginePart(
          t,
          const EngineDeck(),
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        );
        await t.tap(find.byKey(const ValueKey('engine-tile-custom')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const ValueKey('custom.address')),
          'http://127.0.0.1:9000/v1',
        );
        await t.pump();
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Salva'), findsOneWidget);
      });
    });
  });
}
