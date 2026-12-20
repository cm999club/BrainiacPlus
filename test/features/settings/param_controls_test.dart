import 'package:brainiac_plus/core/model_params/backend_caps.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The space that does not break a line: a number and its unit stay
/// together («5 min», «≈ 90 s»).
const _n = '\u00A0';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// [child] in the world the controls live in: a dark surface with a Material
/// and the settings of an engine.
Widget _host(
  Widget child, {
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'llamacpp',
  ),
}) => ProviderScope(
  overrides: [extendedSettingsProvider.overrideWith((ref) => _Seed(settings))],
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 700, child: child),
      ),
    ),
  ),
);

TextField _field(WidgetTester tester, String key) => tester.widget<TextField>(
  find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField)),
);

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(Key(key)), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump();
}

void main() {
  group('TokenStepper', () {
    Widget stepper(
      TokenLimit value,
      ValueChanged<TokenLimit> onChanged, {
      int min = 64,
    }) => _host(
      TokenStepper(
        id: 's',
        value: value,
        min: min,
        onChanged: onChanged,
        restoreTo: const TokenLimit.limited(8192),
      ),
    );

    testWidgets('shows the number; ×2 and ÷2 move it by halves', (
      tester,
    ) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(1000), seen.add),
      );
      expect(_field(tester, 's-field').controller!.text, '1000');
      await tester.tap(find.byKey(const Key('s-double')));
      await tester.tap(find.byKey(const Key('s-halve')));
      expect(seen, const [TokenLimit.limited(2000), TokenLimit.limited(500)]);
    });

    testWidgets('floor 64: halving stops there and says nothing at the floor', (
      tester,
    ) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(stepper(const TokenLimit.limited(100), seen.add));
      await tester.tap(find.byKey(const Key('s-halve')));
      expect(seen, const [TokenLimit.limited(64)]);

      seen.clear();
      await tester.pumpWidget(stepper(const TokenLimit.limited(64), seen.add));
      await tester.tap(find.byKey(const Key('s-halve')));
      expect(seen, isEmpty);
      expect(
        tester.widget<IconButton>(find.byKey(const Key('s-halve'))).onPressed,
        isNull,
        reason: 'the button at the floor is off',
      );
    });

    testWidgets('the ceiling is 262 144', (tester) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(200000), seen.add),
      );
      await tester.tap(find.byKey(const Key('s-double')));
      expect(seen, const [TokenLimit.limited(262144)]);
    });

    testWidgets('a typed number below the floor becomes the floor', (
      tester,
    ) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(4096), seen.add),
      );
      await _type(tester, 's-field', '10');
      expect(seen, const [TokenLimit.limited(64)]);
    });

    testWidgets('a number out of reach is clamped, not refused', (
      tester,
    ) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(4096), seen.add),
      );
      await _type(tester, 's-field', '999999999');
      expect(seen, const [TokenLimit.limited(262144)]);
    });

    testWidgets('something that is not a number is put back', (tester) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(4096), seen.add),
      );
      await _type(tester, 's-field', '');
      await tester.pump();
      expect(seen, isEmpty);
      expect(_field(tester, 's-field').controller!.text, '4096');
    });

    testWidgets('leaving the field commits what was typed', (tester) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(4096), seen.add),
      );
      await tester.enterText(find.byKey(const Key('s-field')), '2000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(seen, const [TokenLimit.limited(2000)]);
    });

    testWidgets('«Nessun limite» writes unlimited, and again goes back', (
      tester,
    ) async {
      final seen = <TokenLimit>[];
      await tester.pumpWidget(
        stepper(const TokenLimit.limited(4096), seen.add),
      );
      await tester.tap(find.byKey(const Key('s-unlimited')));
      expect(seen, [TokenLimit.unlimited]);

      await tester.pumpWidget(stepper(TokenLimit.unlimited, seen.add));
      expect(find.text('Nessun limite'), findsWidgets);
      expect(_field(tester, 's-field').enabled, isFalse);
      expect(
        tester.widget<IconButton>(find.byKey(const Key('s-double'))).onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('s-unlimited')));
      expect(seen.last, const TokenLimit.limited(8192));
    });

    testWidgets('the field follows a value changed from outside', (
      tester,
    ) async {
      await tester.pumpWidget(stepper(const TokenLimit.limited(4096), (_) {}));
      await tester.pumpWidget(stepper(const TokenLimit.limited(8192), (_) {}));
      expect(_field(tester, 's-field').controller!.text, '8192');
    });
  });

  group('ParamSlider', () {
    Widget slider(double? value, ValueChanged<double?> onChanged) => _host(
      ParamSlider(
        id: 'p',
        value: value,
        range: const NumRange(0, 2),
        step: 0.05,
        onChanged: onChanged,
      ),
    );

    testWidgets('says the value with a comma; null is the server\'s', (
      tester,
    ) async {
      await tester.pumpWidget(slider(0.7, (_) {}));
      expect(_field(tester, 'p-field').controller!.text, '0,7');
      expect(find.text('Predefinito del server'), findsOneWidget);

      await tester.pumpWidget(slider(null, (_) {}));
      expect(_field(tester, 'p-field').controller!.text, '');
    });

    testWidgets('a typed number is read with a comma or a dot', (tester) async {
      final seen = <double?>[];
      await tester.pumpWidget(slider(0.7, seen.add));
      await _type(tester, 'p-field', '1,25');
      await _type(tester, 'p-field', '0.5');
      expect(seen, [1.25, 0.5]);
    });

    testWidgets('a number out of the range is brought into it', (tester) async {
      final seen = <double?>[];
      await tester.pumpWidget(slider(0.7, seen.add));
      await _type(tester, 'p-field', '5');
      await _type(tester, 'p-field', '-1');
      expect(seen, [2.0, 0.0]);
    });

    testWidgets('«Predefinito del server» clears it, and typing sets it', (
      tester,
    ) async {
      final seen = <double?>[];
      await tester.pumpWidget(slider(0.7, seen.add));
      await tester.tap(find.byKey(const Key('p-default')));
      expect(seen, [null]);

      await tester.pumpWidget(slider(null, seen.add));
      await _type(tester, 'p-field', '0,3');
      expect(seen.last, 0.3);
    });

    testWidgets('an empty field is the server\'s too', (tester) async {
      final seen = <double?>[];
      await tester.pumpWidget(slider(0.7, seen.add));
      await _type(tester, 'p-field', '');
      expect(seen, [null]);
    });

    testWidgets('a drag writes once, at its end, in steps', (tester) async {
      final seen = <double?>[];
      await tester.pumpWidget(slider(0.0, seen.add));
      await tester.drag(find.byType(Slider), const Offset(100, 0));
      await tester.pump();
      expect(seen, hasLength(1));
      final v = seen.single!;
      expect(v, greaterThan(0));
      expect((v / 0.05 - (v / 0.05).round()).abs(), lessThan(1e-6));
    });
  });

  group('NullableChoice', () {
    testWidgets('a segment that says nothing is a choice too', (tester) async {
      final seen = <ReasoningEffort?>[];
      await tester.pumpWidget(
        _host(
          NullableChoice<ReasoningEffort>(
            id: 'e',
            value: ReasoningEffort.low,
            options: const [
              (null, 'Predefinita'),
              (ReasoningEffort.low, 'Bassa'),
              (ReasoningEffort.medium, 'Media'),
              (ReasoningEffort.high, 'Alta'),
            ],
            onChanged: seen.add,
          ),
        ),
      );
      await tester.tap(find.text('Predefinita'));
      await tester.pump();
      await tester.tap(find.text('Alta'));
      await tester.pump();
      expect(seen, [null, ReasoningEffort.high]);
    });

    testWidgets('compact is a menu with the same options', (tester) async {
      final seen = <ThinkingMode?>[];
      await tester.pumpWidget(
        _host(
          NullableChoice<ThinkingMode>(
            id: 't',
            compact: true,
            value: null,
            options: const [
              (null, 'come il profilo'),
              (ThinkingMode.on, 'Acceso'),
              (ThinkingMode.off, 'Spento'),
            ],
            onChanged: seen.add,
          ),
        ),
      );
      expect(find.text('come il profilo'), findsOneWidget);
      await tester.tap(find.byKey(const Key('t')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Spento').last);
      await tester.pumpAndSettle();
      expect(seen, [ThinkingMode.off]);
    });
  });

  group('DurationChips', () {
    Widget chips(
      Duration? value,
      ValueChanged<Duration?> onChanged, {
      bool allowNone = true,
    }) => _host(
      DurationChips(
        id: 'd',
        value: value,
        options: const [
          Duration(seconds: 90),
          Duration(minutes: 5),
          Duration(minutes: 30),
        ],
        allowNone: allowNone,
        min: const Duration(seconds: 30),
        max: const Duration(hours: 6),
        onChanged: onChanged,
      ),
    );

    bool selected(WidgetTester tester, String key) =>
        tester.widget<ChoiceChip>(find.byKey(Key(key))).selected;

    testWidgets('«Nessuno» and the options, the value selected', (
      tester,
    ) async {
      await tester.pumpWidget(chips(const Duration(minutes: 5), (_) {}));
      expect(find.text('Nessuno'), findsOneWidget);
      expect(find.text('90${_n}s'), findsOneWidget);
      expect(find.text('5${_n}min'), findsOneWidget);
      expect(find.text('Altro…'), findsOneWidget);
      expect(selected(tester, 'd-300'), isTrue);
      expect(selected(tester, 'd-none'), isFalse);
      expect(selected(tester, 'd-other'), isFalse);

      await tester.pumpWidget(chips(null, (_) {}));
      expect(selected(tester, 'd-none'), isTrue);
    });

    testWidgets('a chip writes its time, «Nessuno» writes null', (
      tester,
    ) async {
      final seen = <Duration?>[];
      await tester.pumpWidget(chips(null, seen.add));
      await tester.tap(find.byKey(const Key('d-1800')));
      await tester.tap(find.byKey(const Key('d-90')));
      expect(seen, const [Duration(minutes: 30), Duration(seconds: 90)]);

      seen.clear();
      await tester.pumpWidget(chips(const Duration(minutes: 5), seen.add));
      await tester.tap(find.byKey(const Key('d-none')));
      expect(seen, [null]);
    });

    testWidgets('a field that can not be «Nessuno» has no such chip', (
      tester,
    ) async {
      await tester.pumpWidget(
        chips(const Duration(minutes: 5), (_) {}, allowNone: false),
      );
      expect(find.text('Nessuno'), findsNothing);
    });

    testWidgets('a time that is not an option is «Altro», and says so', (
      tester,
    ) async {
      await tester.pumpWidget(chips(const Duration(minutes: 45), (_) {}));
      expect(selected(tester, 'd-other'), isTrue);
      expect(find.text('Altro: 45${_n}min'), findsOneWidget);
    });

    testWidgets('«Altro…» asks for a time and takes it inside the range', (
      tester,
    ) async {
      final seen = <Duration?>[];
      await tester.pumpWidget(chips(null, seen.add));
      await tester.tap(find.byKey(const Key('d-other')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('d-other-field')), '45');
      await tester.tap(find.byKey(const Key('d-other-ok')));
      await tester.pumpAndSettle();
      expect(seen, const [Duration(minutes: 45)]);
    });

    testWidgets('outside 30 s – 6 h, or not a time, the dialog says why', (
      tester,
    ) async {
      final seen = <Duration?>[];
      await tester.pumpWidget(chips(null, seen.add));
      await tester.tap(find.byKey(const Key('d-other')));
      await tester.pumpAndSettle();

      for (final bad in ['10 s', '7 h', 'abc']) {
        await tester.enterText(find.byKey(const Key('d-other-field')), bad);
        await tester.tap(find.byKey(const Key('d-other-ok')));
        await tester.pump();
        expect(
          find.byKey(const Key('d-other-error')),
          findsOneWidget,
          reason: bad,
        );
      }
      expect(seen, isEmpty);
      // The dialog is still there; cancelling leaves the value alone.
      await tester.tap(find.byKey(const Key('d-other-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('d-other-field')), findsNothing);
      expect(seen, isEmpty);
    });
  });

  // Material paints the label of a chip that is off at 38 %, and at 38 % no
  // label reads on the glass. The chosen «Casuale», «Predefinito del
  // server» and «Predefinito (…)» stay on; a tap on them writes nothing.
  group('a chosen default', () {
    testWidgets('is not off, and a tap on it writes nothing', (tester) async {
      final seen = <Object?>[];
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              SeedField(id: 'seed', value: null, onChanged: seen.add),
              ParamSlider(
                id: 'temp',
                value: null,
                range: const NumRange(0, 2),
                step: 0.05,
                onChanged: seen.add,
              ),
              CharsStepper(
                id: 'chars',
                value: 16000,
                min: 1000,
                max: 64000,
                defaultValue: 16000,
                onChanged: seen.add,
              ),
            ],
          ),
        ),
      );
      for (final key in ['seed-random', 'temp-default', 'chars-default']) {
        final chip = find.byKey(Key(key));
        final w = tester.widget<ChoiceChip>(chip);
        expect(w.selected, isTrue, reason: key);
        expect(w.onSelected, isNotNull, reason: key);
        await tester.tap(chip);
        await tester.pump();
      }
      expect(seen, isEmpty);
    });
  });

  group('the dots Q · O · D · P', () {
    SupportLevel level(WidgetTester tester, String field, Dialect d) => tester
        .widget<SupportDot>(
          find.descendant(
            of: find.byKey(Key('dot-$field-${d.name}')),
            matching: find.byType(SupportDot),
          ),
        )
        .level;

    String tip(WidgetTester tester, String field, Dialect d) => tester
        .widget<Tooltip>(find.byKey(Key('dot-$field-${d.name}')))
        .message!;

    testWidgets('one dot per engine, from the capability table', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const EngineSupportDots(field: 'thinkingTokens')),
      );
      expect(
        level(tester, 'thinkingTokens', Dialect.llamacpp),
        SupportLevel.full,
      );
      expect(
        level(tester, 'thinkingTokens', Dialect.ollama),
        SupportLevel.ring,
      );
      expect(level(tester, 'thinkingTokens', Dialect.ds4), SupportLevel.ring);
      expect(
        level(tester, 'thinkingTokens', Dialect.openai),
        SupportLevel.ring,
      );
      for (final letter in ['Q', 'O', 'D', 'P', 'A']) {
        expect(find.text(letter), findsOneWidget);
      }
    });

    testWidgets('a field an engine respects only with the reasoning off is '
        'half', (tester) async {
      await tester.pumpWidget(
        _host(const EngineSupportDots(field: 'temperature')),
      );
      expect(level(tester, 'temperature', Dialect.llamacpp), SupportLevel.full);
      expect(level(tester, 'temperature', Dialect.ds4), SupportLevel.half);
    });

    testWidgets('what the app does itself is as good as respected', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const EngineSupportDots(field: 'stopOnRepetition')),
      );
      for (final d in Dialect.values) {
        expect(level(tester, 'stopOnRepetition', d), SupportLevel.full);
      }
    });

    testWidgets('the tooltip carries the note of the table', (tester) async {
      await tester.pumpWidget(
        _host(const EngineSupportDots(field: 'thinkingTokens')),
      );
      final row = capRowFor('thinkingTokens')!;
      final note = (row.cells[Dialect.ollama]! as Drop).note;
      expect(tip(tester, 'thinkingTokens', Dialect.ollama), contains(note));
      expect(tip(tester, 'thinkingTokens', Dialect.ollama), contains('Ollama'));
    });

    testWidgets('a field with no row draws nothing', (tester) async {
      await tester.pumpWidget(
        _host(const EngineSupportDots(field: 'noSuchField')),
      );
      expect(find.byType(SupportDot), findsNothing);
    });
  });

  group('a field the active engine ignores', () {
    var taps = 0;
    setUp(() => taps = 0);

    Widget dimmed(String preset) => _host(
      DimmedWhenIgnored(
        field: 'thinkingTokens',
        child: ElevatedButton(
          key: const Key('inner'),
          onPressed: () => taps++,
          child: const Text('campo'),
        ),
      ),
      settings: ExtendedAppSettings(aiBackendPreset: preset),
    );

    testWidgets('is dimmed to 0,55 and says which engine, and still takes a '
        'tap', (tester) async {
      await tester.pumpWidget(dimmed('ollama'));
      final opacity = tester.widget<Opacity>(
        find.byKey(const Key('dimmed-thinkingTokens')),
      );
      expect(opacity.opacity, 0.55);
      expect(
        find.textContaining('Il motore attivo (Ollama) lo ignora'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('inner')));
      expect(taps, 1);
    });

    testWidgets('is left as it is where the engine uses it', (tester) async {
      await tester.pumpWidget(dimmed('llamacpp'));
      expect(find.byKey(const Key('dimmed-thinkingTokens')), findsNothing);
      expect(find.textContaining('lo ignora'), findsNothing);
      expect(find.byKey(const Key('inner')), findsOneWidget);
    });

    testWidgets('a custom server follows the dialect it speaks', (
      tester,
    ) async {
      Widget custom(CustomDialect d) => ProviderScope(
        key: ValueKey(d),
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              ExtendedAppSettings(
                aiBackendPreset: 'custom',
                // A server this build does not know: with no endpoint, or
                // with Ollama's port, «Personalizzato» is Ollama.
                ollamaEndpoint: 'http://127.0.0.1:9000',
                modelProfiles: ModelProfiles(
                  profiles: ModelProfiles.defaults.profiles,
                  engines: ModelProfiles.defaults.engines,
                  customDialect: d,
                ),
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: DimmedWhenIgnored(field: 'thinkingTokens', child: Text('x')),
          ),
        ),
      );
      await tester.pumpWidget(custom(CustomDialect.llamacpp));
      expect(find.byKey(const Key('dimmed-thinkingTokens')), findsNothing);
      await tester.pumpWidget(custom(CustomDialect.openai));
      expect(find.byKey(const Key('dimmed-thinkingTokens')), findsOneWidget);
      expect(
        find.textContaining('Il motore attivo (Personalizzato) lo ignora'),
        findsOneWidget,
      );
    });
  });
}
