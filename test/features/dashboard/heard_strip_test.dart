import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/heard_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentSource implements AudioSource {
  bool _open = false;
  @override
  String get label => 'finta';
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => _open;
  @override
  Future<bool> open() async => _open = true;
  @override
  Future<void> close() async {
    _open = false;
  }
}

/// Controller vero con stato imposto e sendHeard registrato: il contratto
/// pubblico resta quello reale, il condotto no.
class _FixedAmbient extends AmbientListeningController {
  int sends = 0;

  _FixedAmbient(super.ref, AmbientState initial) {
    state = initial;
  }

  @override
  Future<bool> sendHeard() async {
    sends++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_FixedAmbient> pump(
    WidgetTester tester, {
    required AmbientState state,
    HeardEntry? entry,
  }) async {
    _FixedAmbient? controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ambientListenerProvider.overrideWith(
            (ref) => AmbientListener(
              source: _SilentSource(),
              transcribe: (_) async => null,
            ),
          ),
          ambientListeningProvider.overrideWith(
            (ref) => controller = _FixedAmbient(ref, state),
          ),
          ambientHeardProvider.overrideWith((ref) => entry),
        ],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: HeardStrip())),
        ),
      ),
    );
    await tester.pump();
    return controller!;
  }

  testWidgets('orecchio chiuso: nessuna striscia — niente promesse a '
      'microfono spento', (tester) async {
    await pump(tester, state: AmbientState.off);

    expect(find.byIcon(AppIcons.send), findsNothing);
  });

  testWidgets('in ascolto senza sentito: suggerisce la wake word, invio '
      'disabilitato', (tester) async {
    await pump(tester, state: AmbientState.listening);

    expect(find.textContaining('Brainiac'), findsOneWidget);
    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, AppIcons.send),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('col sentito: lo mostra tra virgolette e Invia chiama '
      'sendHeard', (tester) async {
    final controller = await pump(
      tester,
      state: AmbientState.listening,
      entry: HeardEntry(
        transcript: 'che ore sono',
        addressed: false,
        at: DateTime(2026, 9, 13),
      ),
    );

    expect(find.text('«che ore sono»'), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.send));
    expect(controller.sends, 1);
  });

  testWidgets('mentre risponde: lo dice e l\'invio resta disabilitato', (
    tester,
  ) async {
    await pump(
      tester,
      state: AmbientState.answering,
      entry: HeardEntry(
        transcript: 'che ore sono',
        addressed: true,
        at: DateTime(2026, 9, 13),
      ),
    );

    expect(find.text('Sto rispondendo…'), findsOneWidget);
    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, AppIcons.send),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('«Apri la conversazione» chiede l\'overlay alla shell', (
    tester,
  ) async {
    await pump(tester, state: AmbientState.listening);
    final context = tester.element(find.byType(HeardStrip));
    final container = ProviderScope.containerOf(context);

    expect(container.read(chatOverlayRequestProvider), 0);
    await tester.tap(find.byIcon(AppIcons.chat));
    expect(container.read(chatOverlayRequestProvider), 1);
  });

  testWidgets('its height is HeardStrip.height, the one the Core reserves', (
    tester,
  ) async {
    await pump(tester, state: AmbientState.listening);

    expect(tester.getSize(find.byType(HeardStrip)).height, HeardStrip.height);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('it is drawn only while the ear is open', (tester) async {
    for (final state in AmbientState.values) {
      // A fresh scope per state: the same tree would keep the old one.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, state: state);
      expect(
        find.byIcon(AppIcons.send).evaluate().isNotEmpty,
        HeardStrip.showsFor(state),
        reason: '$state',
      );
    }
  });
}
