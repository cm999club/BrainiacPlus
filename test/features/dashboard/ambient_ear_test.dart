import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/ambient_ear.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';

import '../onboarding/wizard_test_utils.dart';

/// Un telefono collegato col QR: la porta si apre per lui.
final _phone = LinkedDevice(
  id: 'aaaa0001',
  name: 'telefono di prova',
  platform: DevicePlatform.android,
  token: 'token-di-prova',
  pairedAt: DateTime(2026, 10, 1),
);

/// Il telefono del sistema di prima: il PC rifiuta il suo codice.
final _legacy = LinkedDevice(
  id: 'legacy',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'CODICEV1',
  pairedAt: DateTime(2026, 8, 28),
  legacy: true,
);

/// L'orecchio sul telefono: la scelta, e un telefono che si collega.
final _onPhone = ExtendedAppSettings(
  micSource: MicSource.phone,
  linkedDevices: [_phone],
);

class _FixedAmbient extends AmbientListeningController {
  _FixedAmbient(super.ref, AmbientState value) {
    state = value;
  }

  @override
  Future<void> sync({
    required bool enabled,
    required bool micUsable,
    String? deviceId,
  }) async {}
}

Future<void> pump(
  WidgetTester tester,
  AmbientState state, {
  ExtendedAppSettings? settings,
  String? phone,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ambientListeningProvider.overrideWith(
          (ref) => _FixedAmbient(ref, state),
        ),
        if (settings != null)
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(settings),
          ),
        phoneClientProvider.overrideWith((ref) => Stream.value(phone)),
        // Il server dei telefoni si costruisce col microfono di rete, mai
        // aperto qui: senza, chiederebbe le interfacce vere della macchina.
        audioBindAddressesProvider.overrideWithValue(const []),
      ],
      child: const MaterialApp(home: Scaffold(body: AmbientEar())),
    ),
  );
  await tester.pump();
}

/// Il microfono che l'orecchio usa davvero: quello del listener che il
/// controller guida, costruito dalla regola vera.
AudioSource _activeSource(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(AmbientEar)),
).read(ambientListeningProvider.notifier).activeSource;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('porta del telefono aperta ma nessun telefono: in attesa, non '
      '«ascolto dal telefono»', (tester) async {
    // La porta si apre per un telefono che si collega: senza, l'orecchio
    // non ascolta dalla rete (vedi sotto).
    await pump(tester, AmbientState.listening, settings: _onPhone);
    await tester.pump();
    expect(find.text('In attesa del telefono'), findsOneWidget);
    expect(find.text('Ascolto dal telefono'), findsNothing);
    expect(_activeSource(tester), isA<NetworkAudioSource>());
  });

  testWidgets('con il telefono collegato lo dice', (tester) async {
    await pump(
      tester,
      AmbientState.listening,
      settings: _onPhone,
      phone: 'Pixel',
    );
    await tester.pump();
    expect(find.text('Ascolto dal telefono'), findsOneWidget);
  });

  // «Telefono» scelto senza un telefono che si colleghi (nessuno, o il solo
  // collegamento di prima, il cui codice il PC rifiuta): l'orecchio ascolta
  // dal microfono di questo computer. L'indicatore diceva «In attesa del
  // telefono» con l'icona del telefono sopra un microfono aperto qui.
  group('telefono scelto, nessun telefono che si colleghi', () {
    final cases = {
      'nessun telefono': <LinkedDevice>[],
      'solo un collegamento di prima': [_legacy],
    };
    for (final MapEntry(key: name, value: devices) in cases.entries) {
      final settings = ExtendedAppSettings(
        micSource: MicSource.phone,
        linkedDevices: devices,
      );

      testWidgets('$name: il microfono di questo computer, e lo dice', (
        tester,
      ) async {
        await pump(tester, AmbientState.listening, settings: settings);

        expect(_activeSource(tester), isA<ProcessAudioSource>());
        expect(find.text('In ascolto'), findsOneWidget);
        expect(find.byIcon(AppIcons.mic), findsOneWidget);
        expect(find.text('In attesa del telefono'), findsNothing);
        expect(find.byIcon(AppIcons.smartphone), findsNothing);
      });

      testWidgets('$name: senza microfono qui non dà la colpa al telefono', (
        tester,
      ) async {
        await pump(tester, AmbientState.unavailable, settings: settings);

        expect(find.text('Nessun microfono'), findsOneWidget);
        expect(find.text('Telefono non collegato'), findsNothing);
      });
    }
  });

  testWidgets('un microfono aperto lo dice, in chiaro', (tester) async {
    await pump(tester, AmbientState.listening);

    expect(find.text('In ascolto'), findsOneWidget);
    expect(find.byIcon(AppIcons.mic), findsOneWidget);
  });

  testWidgets('spento è spento, e si vede', (tester) async {
    await pump(tester, AmbientState.off);

    expect(find.text('Orecchio spento'), findsOneWidget);
    expect(find.byIcon(AppIcons.micOff), findsOneWidget);
  });

  testWidgets('senza microfono non finge di ascoltare', (tester) async {
    // La distinzione che conta: «acceso ma sordo» non deve leggersi come
    // «ti sto sentendo».
    await pump(tester, AmbientState.unavailable);

    expect(find.text('Nessun microfono'), findsOneWidget);
    expect(find.text('In ascolto'), findsNothing);
  });

  testWidgets('mentre risponde si distingue dall\'ascolto', (tester) async {
    await pump(tester, AmbientState.answering);
    expect(find.text('Rispondo'), findsOneWidget);
  });

  testWidgets('si spegne con un tocco solo', (tester) async {
    // Acceso a mano: un'installazione nuova parte col microfono chiuso.
    await pump(
      tester,
      AmbientState.listening,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.proactive,
      ),
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AmbientEar)),
    );
    expect(
      container.read(extendedSettingsProvider).ambientListeningEnabled,
      isTrue,
    );

    await tester.tap(find.byType(AmbientEar));
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).ambientListeningEnabled,
      isFalse,
    );
  });

  testWidgets('a conversazione aperta lo dice: non devi ripetere il nome', (
    tester,
  ) async {
    await pump(tester, AmbientState.engaged);

    expect(find.text('Parla pure'), findsOneWidget);
    expect(find.text('In ascolto'), findsNothing);
  });

  testWidgets('ogni stato ha un\'etichetta sua', (tester) async {
    final labels = <String>{};
    for (final state in AmbientState.values) {
      // Smontare fra un caso e l'altro: altrimenti Riverpod riusa il
      // container e l'override non viene rivalutato.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, state);
      labels.add(tester.widgetList<Text>(find.byType(Text)).first.data ?? '');
    }
    expect(labels, hasLength(AmbientState.values.length));
  });

  testWidgets('labels are sentence case in an allowed text colour', (
    tester,
  ) async {
    // Spaced capitals left the board's widgets (spec §4.5), and indigo and
    // violet do not read as words on glass: the icon keeps the state colour,
    // the words take one that reads.
    final cases = {
      AmbientState.off: (
        'Orecchio spento',
        Colors.white.withValues(alpha: 0.60),
      ),
      AmbientState.unavailable: ('Nessun microfono', HudTheme.amber),
      AmbientState.answering: ('Rispondo', HudTheme.violetSoft),
    };
    for (final MapEntry(key: state, value: (label, colour)) in cases.entries) {
      await tester.pumpWidget(const SizedBox());
      await pump(tester, state);

      final style = tester.widget<Text>(find.text(label)).style!;
      expect(style.color, colour, reason: label);
      expect(style.letterSpacing, isNull, reason: label);
    }
  });
}
