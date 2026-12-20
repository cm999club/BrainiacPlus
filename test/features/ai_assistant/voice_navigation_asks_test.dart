import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sorgente muta: il controller dell'orecchio si esercita senza hardware.
class _SilentSource implements AudioSource {
  bool _open = false;

  @override
  String get label => 'sorgente finta';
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

/// La voce finta: ricorda cosa le si fa dire.
class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker() : super(home: '/fake');

  final spoken = <String>[];

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}

// «Vai alla dashboard» takes away every page above the shell, like a click
// on the sidebar: a page with unsaved edits (the project page) is asked
// first, and a no keeps it. Before, the voice went through
// navigateFromAnywhere without asking and the draft was gone.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late List<String> shellCalls;
  late ShellHandle shell;
  setUp(() {
    shellCalls = [];
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t'),
      goHome: () => shellCalls.add('home'),
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  /// The app with a page that answers [allow] when asked, the voice wired
  /// to it; returns what the page was asked and what the Core said.
  Future<({List<String> asked, List<String> spoken})> sayToTheRoom(
    WidgetTester tester,
    String phrase, {
    required bool allow,
  }) async {
    final speaker = _FakeSpeaker();
    final container = ProviderContainer(
      overrides: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        voiceOutputServiceProvider.overrideWithValue(speaker),
      ],
    );
    late BuildContext root;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (c) {
              root = c;
              return const Text('page');
            },
          ),
        ),
      ),
    );
    final before = NavigationService().rootContext;
    NavigationService().rootContext = () => root;
    addTearDown(() => NavigationService().rootContext = before);

    final asked = <String>[];
    container.read(leaveGuardsProvider).register(() async {
      asked.add('page');
      return allow;
    });

    final heard = container
        .read(ambientListeningProvider.notifier)
        .handleHeard(AmbientHeard(phrase, addressed: true));
    // The echo tail after the spoken confirmation.
    await tester.pump(const Duration(milliseconds: 500));
    await heard;

    // The follow-up window's timer goes with the controller.
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    return (asked: asked, spoken: speaker.spoken);
  }

  testWidgets('«vai alla dashboard» while a page says no: the page stays, and '
      'the Core does not announce a jump that did not happen', (tester) async {
    final r = await sayToTheRoom(
      tester,
      'brainiac vai alla dashboard',
      allow: false,
    );
    expect(r.asked, ['page']);
    expect(shellCalls, isEmpty);
    expect(r.spoken, isEmpty);
  });

  testWidgets('«vai alla dashboard» while a page says yes: it goes, and says '
      'so', (tester) async {
    final r = await sayToTheRoom(
      tester,
      'brainiac vai alla dashboard',
      allow: true,
    );
    expect(r.asked, ['page']);
    expect(shellCalls, ['home']);
    expect(r.spoken, ['Dashboard.']);
  });
}
