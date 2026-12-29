import 'dart:async';

import 'package:brainiac_plus/features/onboarding/providers/setup_installs_provider.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/ios_toolchain_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/devices_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/voice_tab.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/voice/voice_commands_dialog.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';

import '../../support/find_tooltip.dart';
import '../onboarding/wizard_test_utils.dart' show FakeSetupMachine, newPc;

const _fullInput = VoiceTooling(
  recorder: '/usr/bin/pw-record',
  whisper: '/w/whisper-cli',
  model: '/w/ggml-small.bin',
);

const _fullOutput = TtsTooling(
  piper: '/p/piper',
  voice: '/p/paola.onnx',
  player: '/usr/bin/pw-play',
);

/// Cosa costa accendere l'orecchio da «Solo su richiesta». Con le
/// automazioni accese la frase nomina anche loro: da «Assistito» in su le
/// pianificate partono da sole.
const _earJump = kAutomationsEnabled
    ? 'Accenderlo alza l\'autonomia da «Solo su richiesta» a «Proattivo», '
          'che lascia partire da sole anche le automazioni pianificate.'
    : 'Accenderlo alza l\'autonomia da «Solo su richiesta» a «Proattivo».';

/// Seeds the settings state without touching real storage.
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// L'orecchio acceso che ascolta da [port].
class _ListeningOn extends AmbientListeningController {
  _ListeningOn(super.ref, this.port) {
    state = AmbientState.listening;
  }

  final NetworkAudioSource port;

  @override
  NetworkAudioSource get activeSource => port;
}

/// La macchina finta della prova microfono: dice cosa trova, e ricorda da
/// dove le si chiede di registrare.
class _FakeVoice extends VoiceInputService {
  _FakeVoice(
    this.diagnosis, {
    this.transcription,
    this.diagnosing,
    this.spawning,
  }) : super(home: '/fake');

  final MicDiagnosis diagnosis;

  /// Se c'è, la diagnosi aspetta lei: è il tempo in cui pactl risponde.
  final Completer<void>? diagnosing;

  /// Se c'è, il registratore si accende quando lo dice lei: è il tempo in
  /// cui pw-record parte. Come nel servizio vero, cancel in quel momento
  /// non trova ancora niente da spegnere.
  final Completer<void>? spawning;

  /// Se c'è, la trascrizione aspetta lei: è il tempo in cui il registratore
  /// si chiude e whisper lavora.
  final Completer<String?>? transcription;

  /// Ogni dispositivo passato a startRecording, nell'ordine.
  final recordedFrom = <String?>[];

  /// Se il registratore finto è acceso: come il servizio vero, lo
  /// accende startRecording e lo spengono stopAndTranscribe e cancel.
  bool _rec = false;

  /// Quante volte la registrazione è stata trascritta, e quante buttata.
  int transcribeCalls = 0;
  int cancelCalls = 0;

  @override
  bool get isRecording => _rec;

  @override
  Future<MicDiagnosis> diagnose() async {
    await diagnosing?.future;
    return diagnosis;
  }

  @override
  Future<bool> startRecording({String? deviceId}) async {
    recordedFrom.add(deviceId);
    await spawning?.future;
    _rec = true;
    return true;
  }

  /// La lingua chiesta all'ultima trascrizione.
  String? askedLanguage;

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async {
    askedLanguage = language;
    _rec = false;
    transcribeCalls++;
    return transcription?.future ?? 'ciao';
  }

  @override
  Future<void> cancel() async {
    _rec = false;
    cancelCalls++;
  }
}

/// La voce finta di «Prova voce»: ricorda cosa le si fa dire e risponde
/// come piper quando non produce audio.
class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker({this.result = false}) : super(home: '/fake');

  final bool result;

  /// Ogni frase passata a speak, nell'ordine.
  final spoken = <String>[];

  @override
  TtsTooling detect() => _fullOutput;

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return result;
  }
}

const _headsetAndMonitor = MicDiagnosis(
  health: MicHealth.ok,
  sources: [
    AudioSource(
      id: 'alsa_input.usb-headset',
      label: 'Cuffie',
      isMonitor: false,
    ),
    AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  VoiceStatus status, {
  VoiceInputService? voice,
  VoiceOutputService? speaker,
  ExtendedAppSettings? settings,
  String? phoneClient,
  NetworkAudioSource? openPort,
  Widget home = const Scaffold(body: VoiceTab()),
  List<Override> extra = const [],
  bool settle = true,
}) async {
  // Il pannello è una colonna lunga: su una superficie di test 800x600
  // le sezioni finali non verrebbero costruite affatto. Sotto la finestra
  // larga: la colonna unica, nell'ordine della spec.
  tester.view.physicalSize = const Size(1100, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        setupMachineProvider.overrideWithValue(FakeSetupMachine()),
        if (extra.isEmpty)
          setupFactsProvider.overrideWith((ref) async => newPc),
        ...extra,
        if (voice != null) voiceInputServiceProvider.overrideWithValue(voice),
        if (speaker != null)
          voiceOutputServiceProvider.overrideWithValue(speaker),
        if (settings != null)
          extendedSettingsProvider.overrideWith(
            (ref) => _SeedSettings(settings),
          ),
        voiceStatusProvider.overrideWith((ref) async => status),
        if (openPort != null)
          ambientListeningProvider.overrideWith(
            (ref) => _ListeningOn(ref, openPort),
          ),
        // Il telefono che trasmette adesso, per nome; null se nessuno.
        phoneClientProvider.overrideWith((ref) => Stream.value(phoneClient)),
        streamingDeviceProvider.overrideWith((ref) => Stream.value(null)),
        // Il foglio «Collega un telefono» apre la porta: nei widget test
        // nessun socket vero (un HttpServer lascia timer vivi), e mai la
        // 9465 vera.
        audioBindAddressesProvider.overrideWithValue(const []),
        deviceLinkPortProvider.overrideWithValue(0),
        linkIdentityProvider.overrideWith((ref) async => _tls),
        iosToolchainProvider.overrideWith(
          (ref) =>
              const IosToolchain(xtoolInstalled: true, sdkInstalled: false),
        ),
        // Nessun timer vivo nel test: il polling dell'hardware audio
        // sopravvivrebbe al test e farebbe fallire il controllo dei timer.
        voiceStatusRefreshProvider.overrideWithValue(const Duration(days: 1)),
        // Senza questo il pannello chiederebbe a `tailscale` vero: un
        // processo e un timer che sopravvivono al test.
        tailnetHealthProvider.overrideWith(
          (ref) async => const TailnetHealth(
            active: true,
            selfName: 'Nebula',
            onlinePeers: 1,
            totalPeers: 2,
          ),
        ),
        // Nel sandbox dei test le interfacce di rete non si leggono: senza
        // indirizzi finti il QR non comparirebbe mai. Gli indirizzi del QR
        // vengono da pairingAddressesProvider, che legge questi.
        reachableAddressesProvider.overrideWith(
          (ref) async => const [
            pairing.ReachableAddress(
              '100.75.199.14',
              pairing.ReachKind.tailnet,
            ),
            pairing.ReachableAddress('192.168.0.103', pairing.ReachKind.lan),
          ],
        ),
      ],
      child: MaterialApp(home: home),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // La schermata intera ha attese che non finiscono (il motore non
    // risponde mai): due fotogrammi bastano a disegnarla.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Le sei schede come le tiene `ModernSettingsScreen`: un TabController
/// suo, passato alla TabBarView. La Voce al suo posto, le altre segnaposto.
class _SettingsTabs extends StatefulWidget {
  const _SettingsTabs();

  @override
  State<_SettingsTabs> createState() => _SettingsTabsState();
}

class _SettingsTabsState extends State<_SettingsTabs>
    with SingleTickerProviderStateMixin {
  late final controller = TabController(
    length: SettingsTab.count,
    vsync: this,
    initialIndex: SettingsTab.voice,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TabBarView(
      controller: controller,
      children: [
        for (var i = 0; i < SettingsTab.count; i++)
          i == SettingsTab.voice ? const VoiceTab() : Text('scheda $i'),
      ],
    ),
  );
}

/// Un telefono collegato, per le prove dell'orecchio sul telefono.
final _linkedPhone = LinkedDevice(
  id: 'aaaa0001',
  name: 'telefono di prova',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 10, 1),
);

/// L'orecchio che ascolta dal telefono: scelto e collegato. Orecchio spento
/// («Assistito»): nessuna porta da aprire nel test. [level] «Proattivo»:
/// l'orecchio acceso.
ExtendedAppSettings _earOnPhone({
  pairing.MicSource source = pairing.MicSource.phone,
  bool linked = true,
  AutonomyLevel level = AutonomyLevel.assisted,
}) => ExtendedAppSettings(
  autonomyLevel: level,
  linkedDevices: linked ? [_linkedPhone] : const [],
  micSource: source,
);

const _phoneRow = ValueKey('settings.voice.earOnPhone');

/// Il titolo della riga che porta ai Telefoni, a orecchio spento (il
/// [_earOnPhone] di default) e acceso.
const _phoneRowOff =
    'Quando è acceso, l\'orecchio ascolta dal telefono: vedi Telefoni';
const _phoneRowOn = 'L\'orecchio ascolta dal telefono: vedi Telefoni';
const _commandsRow = ValueKey('settings.voice.commands');

/// Nessun esito dell'avvio automatico: niente file scritti dal test.
class _NoAutostart extends LinuxAutostartController {
  _NoAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

/// Quello che la striscia e la testata delle impostazioni leggono, senza
/// rete: il motore non risponde mai, Ollama è spento e non ha modelli.
final _screenOverrides = <Override>[
  backendStatusProvider.overrideWith(
    (ref) => Completer<({bool primary, bool? fallback})>().future,
  ),
  backendLiveStatusProvider.overrideWith(
    (ref) async => BackendLiveStatus.online,
  ),
  ollamaProbeProvider.overrideWithValue(() async => false),
  ollamaReachableRefreshProvider.overrideWithValue(const Duration(hours: 1)),
  ollamaAvailableModelsProvider.overrideWith(
    (ref, url) async => const <OllamaModel>[],
  ),
  linuxAutostartControllerProvider.overrideWith((ref) => _NoAutostart()),
];

late LinkIdentity _tls;

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('con tutto a posto annuncia la voce pronta', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
        ),
      ),
    );

    expect(find.textContaining('Voce pronta'), findsOneWidget);
    expect(find.text('manca'), findsNothing);
  });

  // La card non era un contenitore di semantica: il testo di
  // «Trascrizione», righe «presente» comprese, finiva nel nodo del menu
  // della lingua, e un lettore di schermo lo leggeva come suo.
  testWidgets('il menu della lingua dice solo il suo, non la card intera', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
        ),
      ),
    );

    final language = find.descendant(
      of: find.widgetWithText(SettingsCard, 'Trascrizione'),
      matching: find.byType(DropdownButtonFormField<String>),
    );
    expect(language, findsOneWidget);
    expect(tester.getSemantics(language).label, isNot(contains('presente')));
    handle.dispose();
  });

  // Con la card contenitore il nome del campo, un Text sopra la tendina,
  // è diventato un nodo suo: col fuoco sulla tendina si sentiva solo
  // «Italiano» o «Automatica — Cuffie», senza dire di che campo.
  testWidgets('le tendine si annunciano col nome del loro campo', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
        ),
      ),
    );

    for (final (card, field) in [
      ('Trascrizione', 'Lingua parlata'),
      ('Microfono', 'Sorgente'),
    ]) {
      final dropdown = find.descendant(
        of: find.widgetWithText(SettingsCard, card),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(dropdown, findsOneWidget);
      final label = tester.getSemantics(dropdown).label;
      expect(label, startsWith(field), reason: card);
      // Il nome del campo, non la card intera.
      expect(label, isNot(contains(card)), reason: card);
    }
    handle.dispose();
  });

  // Il titolo verde diceva «il Core risponde a voce» proprio sopra
  // «Leggi le risposte ad alta voce» spento: in chat le risposte restavano
  // scritte, e niente lo diceva.
  group('il titolo dice se in chat le risposte restano scritte', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: MicDiagnosis(
        health: MicHealth.ok,
        sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
      ),
    );

    testWidgets('lettura spenta: lo dice', (tester) async {
      await _pump(
        tester,
        ready,
        settings: const ExtendedAppSettings(voiceRepliesEnabled: false),
      );

      expect(find.textContaining('restano scritte'), findsOneWidget);
    });

    testWidgets('lettura accesa: niente da dire', (tester) async {
      await _pump(
        tester,
        ready,
        settings: const ExtendedAppSettings(voiceRepliesEnabled: true),
      );

      expect(find.textContaining('restano scritte'), findsNothing);
    });
  });

  testWidgets('senza microfono spiega il perché invece di mostrare un '
      'pulsante muto', (tester) async {
    const mic = MicDiagnosis(
      health: MicHealth.onlyMonitors,
      sources: [
        AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true),
      ],
    );

    await _pump(
      tester,
      const VoiceStatus(input: _fullInput, output: _fullOutput, mic: mic),
    );

    expect(find.textContaining('sentirti'), findsOneWidget);
    expect(find.text(mic.explanation), findsOneWidget);
  });

  testWidgets('una sorgente monitor è etichettata come tale nel menu', (
    tester,
  ) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.onlyMonitors,
          sources: [
            AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true),
          ],
        ),
      ),
    );

    // Il primo è la sorgente; il secondo, ora, è la lingua.
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();

    // Chiave dell'onestà: si legge nel momento in cui stai scegliendo, non
    // dopo aver scoperto che la registrazione contiene l'audio del sistema.
    expect(find.textContaining('registra le casse'), findsWidgets);
  });

  testWidgets('il tooling mancante è elencato pezzo per pezzo', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: VoiceTooling(recorder: '/usr/bin/pw-record'),
        output: TtsTooling(),
        mic: MicDiagnosis(health: MicHealth.none, sources: []),
      ),
    );

    expect(find.text('Registrazione audio (pw-record)'), findsOneWidget);
    expect(
      find.text('Riconoscimento vocale (Handy o whisper.cpp)'),
      findsOneWidget,
    );
    expect(find.text('Sintesi vocale (piper)'), findsOneWidget);
    // Presente/manca per ciascun pezzo: 1 su 6 presente.
    expect(find.text('presente'), findsOneWidget);
    expect(find.text('manca'), findsNWidgets(5));
  });

  // Il suggerimento d'installazione compariva due volte: intero sotto il
  // titolo e di nuovo nella sua sezione. Sotto il titolo ora c'è solo dove
  // guardare; i comandi restano nella sezione.
  testWidgets('quel che manca si installa da un pulsante solo, senza comandi '
      'da copiare', (tester) async {
    const missing = VoiceStatus(
      input: VoiceTooling(recorder: '/usr/bin/pw-record'),
      output: TtsTooling(),
      mic: MicDiagnosis(health: MicHealth.none, sources: []),
    );
    await _pump(tester, missing);

    expect(find.byKey(const ValueKey('setup.install.voice')), findsOneWidget);
    expect(find.textContaining('cmake'), findsNothing);
    expect(
      find.text('Manca qualcosa per l\'ascolto: vedi «Trascrizione».'),
      findsOneWidget,
    );
    expect(
      find.text('Manca qualcosa per la voce del Core: vedi «Voce del Core».'),
      findsOneWidget,
    );
  });

  testWidgets('dove l\'app non può installarli dice cosa manca, per ciascuno', (
    tester,
  ) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: VoiceTooling(recorder: '/usr/bin/pw-record'),
        output: TtsTooling(),
        mic: MicDiagnosis(health: MicHealth.none, sources: []),
      ),
      extra: [
        setupFactsProvider.overrideWith(
          (ref) async => const SetupFacts(os: HostOs.macos),
        ),
      ],
    );
    expect(find.byKey(const ValueKey('setup.install.voice')), findsNothing);
    expect(find.textContaining('Per l\'ascolto manca'), findsOneWidget);
    expect(find.textContaining('Per la voce del Core manca'), findsOneWidget);
  });

  // Le righe dicevano «Registratore / whisper.cpp / Modello ggml» e
  // «piper / Voce italiana / Player audio», e i sottotitoli cominciavano
  // col nome di un programma: gergo e inglese per dire cosa manca.
  testWidgets('i pezzi della voce hanno nomi in italiano', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    for (final name in [
      'Registrazione audio (pw-record)',
      'Riconoscimento vocale (whisper.cpp)',
      'Modello di riconoscimento',
      'Sintesi vocale (piper)',
      'Voce italiana',
      'Riproduzione audio',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    for (final jargon in ['Registratore', 'Modello ggml', 'Player audio']) {
      expect(find.text(jargon), findsNothing, reason: jargon);
    }
    expect(
      find.text(
        'Il riconoscimento vocale gira su questa macchina: nessun audio esce '
        'da qui.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Una voce sintetica, su questa macchina, legge le risposte '
        'dell\'assistente.',
      ),
      findsOneWidget,
    );
  });

  // pw-record è il primo che si cerca, non l'unico: con parecord o arecord
  // la riga avrebbe nominato un programma che non c'è.
  testWidgets('la registrazione nomina il programma che ha trovato', (
    tester,
  ) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: VoiceTooling(
          recorder: '/usr/bin/arecord',
          whisper: '/w/whisper-cli',
          model: '/w/ggml-small.bin',
        ),
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    expect(find.text('Registrazione audio (arecord)'), findsOneWidget);
  });

  testWidgets('senza piper l\'interruttore delle risposte vocali è spento e '
      'non toccabile', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: TtsTooling(),
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [AudioSource(id: 'mic', label: 'Mic', isMonitor: false)],
        ),
      ),
    );

    // Per titolo, non per tipo: il pannello ha anche l'interruttore
    // dell'orecchio ambientale, che resta toccabile.
    final row = tester.widget<SettingsSwitchRow>(
      find.ancestor(
        of: find.text('Leggi le risposte ad alta voce'),
        matching: find.byType(SettingsSwitchRow),
      ),
    );
    expect(row.value, isFalse);
    expect(row.onChanged, isNull);
  });

  // Le righe con l'interruttore erano SwitchListTile coi caratteri di
  // default del tema (17 px il titolo, 15 px quasi bianco il sottotitolo):
  // più grandi e più chiare del titolo della card sopra di loro.
  testWidgets('le righe con l\'interruttore parlano più piano del titolo '
      'della card', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    TextStyle rendered(Finder text) =>
        tester.renderObject<RenderParagraph>(text).text.style!;

    for (final (row, card) in [
      ('Leggi le risposte ad alta voce', 'Voce del Core'),
      ('Ascolta e rispondi quando dico «Brainiac»', 'Orecchio sempre aperto'),
    ]) {
      expect(
        rendered(find.text(row)).fontSize!,
        lessThan(rendered(find.text(card)).fontSize!),
        reason: row,
      );
    }
    final subtitle = rendered(find.textContaining('Legge da sola'));
    expect(subtitle.color!.a, lessThan(1.0));
  });

  // «Vale anche per il pulsante 🔊 sui singoli messaggi» non è mai stato
  // vero: il pulsante sotto ogni risposta funziona a interruttore spento, e
  // chi lo voleva teneva accesa la lettura automatica per niente.
  testWidgets('il sottotitolo della lettura non promette di governare il '
      'pulsante del singolo messaggio', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [AudioSource(id: 'mic', label: 'Mic', isMonitor: false)],
        ),
      ),
    );

    expect(find.textContaining('funziona anche da spento'), findsOneWidget);
    expect(find.textContaining('Vale anche per'), findsNothing);
    // Il pulsante c'è solo sotto le risposte dell'assistente, non sotto i
    // messaggi di chi scrive.
    expect(find.textContaining('sotto ogni risposta'), findsOneWidget);
    expect(find.textContaining('sotto ogni messaggio'), findsNothing);
  });

  // Le due tendine della Voce avevano il contorno di default, l'etichetta
  // che galleggia nel bordo e il testo a 16-17 px: le cose più pesanti
  // delle loro card. Ora vestono come gli altri campi, l'etichetta sopra.
  testWidgets('le tendine vestono come gli altri campi, con l\'etichetta '
      'sopra', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    final decorators = tester.widgetList<InputDecorator>(
      find.byType(InputDecorator),
    );
    expect(decorators, hasLength(2));
    for (final d in decorators) {
      expect(d.decoration.filled, isTrue);
      expect(
        (d.decoration.border! as OutlineInputBorder).borderSide,
        BorderSide.none,
      );
      expect(d.decoration.labelText, isNull);
    }
    for (final dropdown in tester.widgetList<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    )) {
      expect(dropdown.style?.fontSize, 13);
      expect(dropdown.dropdownColor, HudTheme.panel);
    }
    expect(find.text('Sorgente'), findsOneWidget);
    expect(find.text('Lingua parlata'), findsOneWidget);
  });

  // Il pulsante del titolo era un IconButton da 48 px tinto col colore
  // dello stato: dettava l'altezza della card e stava una decina di pixel
  // sotto il titolo.
  group('«Ricontrolla» nel titolo', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: _headsetAndMonitor,
    );

    testWidgets('è l\'icona condivisa, senza la tinta dello stato', (
      tester,
    ) async {
      await _pump(tester, ready);

      expect(find.byType(SettingsRefreshButton), findsOneWidget);
      expect(
        findTooltip('Ricontrolla gli strumenti della voce'),
        findsOneWidget,
      );
      final button = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(SettingsRefreshButton),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.color, isNot(HudTheme.ok));
    });

    for (final repliesOn in [true, false]) {
      testWidgets('sta all\'altezza del titolo '
          '(lettura ${repliesOn ? 'accesa' : 'spenta'})', (tester) async {
        await _pump(
          tester,
          ready,
          settings: ExtendedAppSettings(voiceRepliesEnabled: repliesOn),
        );

        final refresh = tester.getCenter(find.byType(SettingsRefreshButton));
        final headline = tester.getCenter(find.textContaining('Voce pronta'));
        expect((refresh.dy - headline.dy).abs(), lessThanOrEqualTo(4));
      });
    }
  });

  // La Voce usava i pulsanti del tema: due primari corallo pieno (la prova
  // microfono e una barra larga quanto la card per appaiare il telefono,
  // l'elemento più forte della scheda per una funzione facoltativa) e i
  // secondari con il testo corallo. I pesi ora li decide SettingsAction.
  // «Collega un telefono» è andato nella scheda Telefoni
  // (devices_tab_test.dart), con le sue prove.
  group('i pulsanti della Voce pesano come nelle altre schede', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: _headsetAndMonitor,
    );

    testWidgets('nessun primario pieno: provare è secondario', (tester) async {
      await _pump(tester, ready);

      // Il predicato prende anche la sottoclasse privata di
      // FilledButton.icon, che find.byType non vede.
      expect(find.byWidgetPredicate((w) => w is FilledButton), findsNothing);
      for (final label in ['Prova microfono (4s)', 'Prova voce']) {
        expect(
          tester
              .widget<SettingsAction>(
                find.widgetWithText(SettingsAction, label),
              )
              .weight,
          ActionWeight.secondary,
          reason: label,
        );
      }
    });
  });

  // Le testate della Voce non avevano icona, quelle della scheda AI sì; e
  // i glifi della scheda erano Material, non Lucide come il resto.
  group('icone Lucide, anche nelle testate', () {
    final phone = LinkedDevice(
      id: 'aaaa0001',
      name: 'telefono di prova',
      platform: DevicePlatform.android,
      token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
      pairedAt: DateTime(2026, 10, 1),
    );

    for (final paired in [false, true]) {
      testWidgets('nessun glifo Material '
          '(${paired ? 'telefono appaiato' : 'non appaiato'})', (tester) async {
        await _pump(
          tester,
          const VoiceStatus(
            input: _fullInput,
            output: _fullOutput,
            mic: _headsetAndMonitor,
          ),
          settings: paired
              ? ExtendedAppSettings(
                  linkedDevices: [phone],
                  micSource: pairing.MicSource.phone,
                )
              : null,
        );

        // La freccia delle tendine è quella di Flutter, la stessa della
        // scheda AI: non è un glifo della scheda.
        final material = find.byWidgetPredicate(
          (w) => w is Icon && w.icon?.fontFamily == 'MaterialIcons',
        );
        final ownGlyphs = tester
            .widgetList<Icon>(material)
            .where(
              (icon) => find
                  .ancestor(
                    of: find.byWidget(icon),
                    matching: find.byType(DropdownButton<String>),
                  )
                  .evaluate()
                  .isEmpty,
            )
            .map((icon) => icon.icon);
        expect(ownGlyphs, isEmpty);
      });
    }

    testWidgets('ogni card ha la sua icona', (tester) async {
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
      );

      // «I telefoni come microfono» e la sua icona: nella scheda Telefoni
      // (devices_tab_test.dart).
      for (final (title, icon) in [
        ('Microfono', AppIcons.mic),
        ('Trascrizione', AppIcons.languages),
        ('Voce del Core', AppIcons.speaker),
        ('Orecchio sempre aperto', AppIcons.ear),
      ]) {
        final header = find.ancestor(
          of: find.text(title),
          matching: find.byType(SettingsCardHeader),
        );
        expect(tester.widget<SettingsCardHeader>(header).icon, icon);
      }
      // «Come si parla al Core» era una card: ora è la riga che apre il
      // dialogo, con l'icona che la card aveva.
      final commands = tester.widget<SettingsLinkRow>(find.byKey(_commandsRow));
      expect(commands.title, 'Come si parla al Core');
      expect(commands.icon, AppIcons.keyboard);
    });
  });

  // Le righe d'aiuto della Voce erano il grigio di bodySmall al 60-75%, a
  // 11,5 px: da 2,6 a 3,25:1 sulla card. Fra loro il requisito di
  // Tailscale sul telefono e la spiegazione della porta. Altre (la nota
  // sotto «Appaia un telefono», le scorciatoie) ereditavano il bianco
  // pieno, più chiare dei sottotitoli delle card.
  group('le righe d\'aiuto si leggono', () {
    /// Il rapporto di contrasto WCAG tra due colori opachi.
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    test('lo stile d\'aiuto passa 4,5:1 sulla card', () {
      final card = Color.alphaBlend(
        HudTheme.panel.withValues(alpha: 0.5),
        HudTheme.background,
      );
      final text = Color.alphaBlend(SettingsText.helper.color!, card);

      expect(contrast(text, card), greaterThanOrEqualTo(4.5));
    });

    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: _headsetAndMonitor,
    );

    testWidgets('le righe d\'aiuto usano tutte lo stesso stile', (
      tester,
    ) async {
      await _pump(tester, ready);

      // «Nessun telefono collegato» sta nella scheda Telefoni, con la
      // stessa prova (devices_tab_test.dart); «Avvia e ferma l'ascolto»
      // nel dialogo «Come si parla al Core»
      // (widgets/voice/voice_commands_dialog_test.dart).
      for (final line in ['Il riconoscimento vocale gira solo']) {
        final style = tester
            .renderObject<RenderParagraph>(find.textContaining(line))
            .text
            .style!;
        expect(style.color, SettingsText.helper.color, reason: line);
        expect(style.fontSize, SettingsText.helper.fontSize, reason: line);
      }
    });
  });

  // Le scorciatoie erano un blocco sempre aperto in fondo alla scheda: ora
  // le dice il dialogo «Come si parla al Core», che la riga di COMANDI
  // apre (le loro prove: widgets/voice/voice_commands_dialog_test.dart).
  group('COMANDI: una riga apre le scorciatoie', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: MicDiagnosis(
        health: MicHealth.ok,
        sources: [AudioSource(id: 'mic', label: 'Mic', isMonitor: false)],
      ),
    );

    testWidgets('le scorciatoie non stanno più in linea nella scheda', (
      tester,
    ) async {
      await _pump(tester, ready);

      for (final gone in [
        'Esc',
        'Tieni premuto 🎤',
        '🔊 sul messaggio',
        '«Brainiac …»',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.textContaining('Avvia e ferma'), findsNothing);
      expect(find.textContaining('🎤'), findsNothing);
      expect(find.textContaining('🔊'), findsNothing);
      // Il titolo c'è una volta sola: la riga, non più una card.
      expect(find.text('Come si parla al Core'), findsOneWidget);
    });

    testWidgets('la riga dice il tasto della piattaforma e apre il dialogo', (
      tester,
    ) async {
      await _pump(tester, ready);

      final row = tester.widget<SettingsLinkRow>(find.byKey(_commandsRow));
      expect(row.subtitle, startsWith('Ctrl+M, Esc'));
      expect(find.byType(VoiceCommandsDialog), findsNothing);

      await tester.ensureVisible(find.byKey(_commandsRow));
      await tester.tap(find.byKey(_commandsRow));
      await tester.pumpAndSettle();

      expect(find.byType(VoiceCommandsDialog), findsOneWidget);
      expect(find.text('Ctrl+M'), findsOneWidget);
      expect(find.text('Esc'), findsOneWidget);
    });

    testWidgets('sul Mac il registratore che manca è ffmpeg, non pw-record', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await _pump(
          tester,
          const VoiceStatus(
            input: VoiceTooling(os: HostOs.macos),
            output: _fullOutput,
            mic: _headsetAndMonitor,
          ),
        );
        expect(find.text('Registrazione audio (ffmpeg)'), findsOneWidget);
        expect(find.textContaining('pw-record'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('sul Mac la riga nomina ⌘M, come voice_key.dart', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await _pump(tester, ready);
        final row = tester.widget<SettingsLinkRow>(find.byKey(_commandsRow));
        expect(row.subtitle, startsWith('⌘M, Esc'));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    // Da tastiera: Invio sulla riga apre, Esc chiude, e il fuoco torna
    // sulla riga — non in cima alla pagina.
    testWidgets('da tastiera si apre e si chiude, e il fuoco torna sulla '
        'riga', (tester) async {
      await _pump(tester, ready);
      await tester.ensureVisible(find.byKey(_commandsRow));
      await tester.pumpAndSettle();

      final row = Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(_commandsRow),
            matching: find.text('Come si parla al Core'),
          ),
        ),
      );
      row.requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, row);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(VoiceCommandsDialog), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, isNot(row));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(VoiceCommandsDialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, row);
    });
  });

  // «Collega un telefono» e il suo foglio stanno nella scheda Telefoni:
  // le loro prove in devices_tab_test.dart.

  testWidgets('un dispositivo salvato e scollegato non fa esplodere il '
      'pannello', (tester) async {
    // Trovato aprendo il pannello sul vero: il menu aveva un valore che non
    // corrispondeva a nessuna voce e l'assertion di Flutter buttava giù
    // tutta la schermata.
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [
            AudioSource(id: 'integrato', label: 'Integrato', isMonitor: false),
          ],
        ),
        chosenDeviceId: 'cuffie-sparite',
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('non collegata'), findsOneWidget);
  });

  group('«Prova microfono» prova la sorgente della dettatura', () {
    // Senza una scelta la dettatura registra dalla sorgente migliore
    // (cuffie prima) e rifiuta i soli monitor; la prova passava null al
    // registratore, cioè il predefinito di PipeWire — anche quando era un
    // monitor, che registra le casse. Poteva riuscire o fallire a
    // prescindere dal pulsante che diceva di provare.
    testWidgets('l\'automatica dice quale sorgente userà, e la prova registra '
        'da lì', (tester) async {
      final voice = _FakeVoice(_headsetAndMonitor);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      expect(find.text('Automatica — Cuffie'), findsOneWidget);
      expect(find.text('Predefinita di sistema'), findsNothing);

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(voice.recordedFrom, ['alsa_input.usb-headset']);
      expect(find.text('Ho sentito: «ciao»'), findsOneWidget);
    });

    testWidgets('solo monitor: la prova non registra le casse, dice perché', (
      tester,
    ) async {
      // Le cuffie c'erano all'ultima lettura, ora non più.
      const onlyMonitors = MicDiagnosis(
        health: MicHealth.onlyMonitors,
        sources: [
          AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true),
        ],
      );
      final voice = _FakeVoice(onlyMonitors);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(voice.recordedFrom, isEmpty);
      expect(find.text(onlyMonitors.explanation), findsOneWidget);
      // Una prova fallita è un guasto: nel rosso che si legge, come la voce
      // che non parte. Il rosso pieno stava a 4,0:1 sulla card.
      expect(
        tester.widget<Text>(find.text(onlyMonitors.explanation)).style!.color,
        SettingsText.errorColor,
      );
    });

    testWidgets('una sorgente scelta a mano si prova così com\'è', (
      tester,
    ) async {
      final voice = _FakeVoice(_headsetAndMonitor);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
          chosenDeviceId: 'hdmi.monitor',
        ),
        voice: voice,
        settings: const ExtendedAppSettings(voiceInputDeviceId: 'hdmi.monitor'),
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(voice.recordedFrom, ['hdmi.monitor']);
    });

    // La dettatura e l'orecchio passano la lingua scelta; la prova no, e
    // trascriveva sempre in italiano: con «English» mostrava un risultato
    // che la dettatura non avrebbe mai dato.
    testWidgets('trascrive nella lingua scelta', (tester) async {
      final voice = _FakeVoice(_headsetAndMonitor);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
        settings: const ExtendedAppSettings(voiceInputLanguage: 'en'),
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));

      expect(voice.askedLanguage, 'en');
    });

    // Il pulsante diceva «Parla adesso…» anche dopo i 4 secondi, mentre il
    // registratore si chiudeva (fino a 3 s) e whisper trascriveva.
    testWidgets('finita la registrazione dice che trascrive', (tester) async {
      final transcription = Completer<String?>();
      final voice = _FakeVoice(
        _headsetAndMonitor,
        transcription: transcription,
      );
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      expect(find.text('Parla adesso…'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text('Trascrivo…'), findsOneWidget);
      expect(find.text('Parla adesso…'), findsNothing);

      transcription.complete('ciao');
      await tester.pump();
      expect(find.text('Ho sentito: «ciao»'), findsOneWidget);
      expect(find.text('Prova microfono (4s)'), findsOneWidget);
    });

    // «Ho sentito: …» di una sorgente restava sotto quella appena scelta,
    // come se l'avesse detto lei.
    Future<void> heardSomething(WidgetTester tester) async {
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: _FakeVoice(_headsetAndMonitor),
      );
      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text('Ho sentito: «ciao»'), findsOneWidget);
    }

    testWidgets('cambiare sorgente cancella il risultato della prova', (
      tester,
    ) async {
      await heardSomething(tester);

      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('HDMI — registra le casse').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Ho sentito'), findsNothing);
    });

    testWidgets('cambiare lingua cancella il risultato della prova', (
      tester,
    ) async {
      await heardSomething(tester);

      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('English').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Ho sentito'), findsNothing);
    });

    // Cambiare sorgente mentre la prova registra: la registrazione in corso
    // è della sorgente di prima, e il suo «Ho sentito» (o il «non ho capito
    // nulla» di un monitor) finiva sotto quella appena scelta.
    testWidgets('cambiare sorgente durante la prova ne scarta l\'esito', (
      tester,
    ) async {
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: _FakeVoice(_headsetAndMonitor),
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      expect(find.text('Parla adesso…'), findsOneWidget);

      // Niente pumpAndSettle: la rotella del pulsante occupato gira finché
      // la prova non finisce.
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('HDMI — registra le casse').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(find.textContaining('Ho sentito'), findsNothing);
      expect(find.text('Prova microfono (4s)'), findsOneWidget);
    });

    // Uscire dalla scheda durante la prova lasciava il registratore acceso
    // fino ai 5 minuti del watchdog, e la dettatura successiva trascriveva
    // quella registrazione al posto della nuova.
    testWidgets('lasciare la scheda durante la prova ferma la registrazione', (
      tester,
    ) async {
      final voice = _FakeVoice(_headsetAndMonitor);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      expect(voice.isRecording, isTrue);

      // I figli si smontano prima del ProviderScope: la scheda se ne va,
      // il servizio resta.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));

      expect(voice.isRecording, isFalse);
      expect(voice.cancelCalls, 1);
      expect(voice.transcribeCalls, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lasciare la scheda mentre cerca la sorgente non accende il '
        'registratore', (tester) async {
      final diagnosing = Completer<void>();
      final voice = _FakeVoice(_headsetAndMonitor, diagnosing: diagnosing);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      diagnosing.complete();
      await tester.pump(const Duration(seconds: 5));

      expect(voice.recordedFrom, isEmpty);
      expect(voice.isRecording, isFalse);
      expect(tester.takeException(), isNull);
    });

    // Lasciata mentre il registratore partiva, dispose non trovava ancora
    // niente da spegnere: il registratore restava acceso fino al watchdog,
    // come se la scheda non fosse mai stata lasciata.
    testWidgets('lasciare la scheda mentre il registratore parte lo spegne '
        'appena acceso', (tester) async {
      final spawning = Completer<void>();
      final voice = _FakeVoice(_headsetAndMonitor, spawning: spawning);
      await _pump(
        tester,
        const VoiceStatus(
          input: _fullInput,
          output: _fullOutput,
          mic: _headsetAndMonitor,
        ),
        voice: voice,
      );

      await tester.tap(find.textContaining('Prova microfono'));
      await tester.pump();
      expect(voice.recordedFrom, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      spawning.complete();
      await tester.pump(const Duration(seconds: 5));

      expect(voice.isRecording, isFalse);
      expect(voice.transcribeCalls, 0);
      expect(tester.takeException(), isNull);
    });
  });

  // «Prova voce» buttava via l'esito di speak: se piper non produceva
  // audio non succedeva niente, e niente lo diceva. E la frase di prova,
  // «Sono qui. In ascolto.», diceva di ascoltare anche a orecchio spento.
  group('«Prova voce»', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: _headsetAndMonitor,
    );

    testWidgets('se la voce non parte lo dice', (tester) async {
      final speaker = _FakeSpeaker(result: false);
      await _pump(tester, ready, speaker: speaker);

      await tester.ensureVisible(find.text('Prova voce'));
      await tester.tap(find.text('Prova voce'));
      await tester.pump();

      final error = find.textContaining('La voce non è partita');
      expect(error, findsOneWidget);
      expect(tester.widget<Text>(error).style!.color, SettingsText.errorColor);
      expect(speaker.spoken, hasLength(1));
      expect(speaker.spoken.single, isNot(contains('In ascolto')));
    });

    testWidgets('se parte non dice niente', (tester) async {
      final speaker = _FakeSpeaker(result: true);
      await _pump(tester, ready, speaker: speaker);

      await tester.ensureVisible(find.text('Prova voce'));
      await tester.tap(find.text('Prova voce'));
      await tester.pump();

      expect(find.textContaining('La voce non è partita'), findsNothing);
      expect(speaker.spoken, hasLength(1));
    });
  });

  // Accendere l'orecchio porta l'autonomia a «Proattivo». Chi aveva scelto
  // «Solo su richiesta» se la ritrovava cambiata senza che niente sul
  // pannello lo dicesse; ambient_ear_toggle racconta un incidente di
  // questo tipo.
  group('l\'interruttore dell\'orecchio dice che alza l\'autonomia', () {
    const jump = _earJump;
    const status = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: MicDiagnosis(
        health: MicHealth.ok,
        sources: [AudioSource(id: 'mic', label: 'Mic', isMonitor: false)],
      ),
    );

    for (final (level, expected) in [
      (AutonomyLevel.onDemand, findsOneWidget),
      (AutonomyLevel.assisted, findsNothing),
      // Orecchio acceso: il salto è già avvenuto.
      (AutonomyLevel.proactive, findsNothing),
    ]) {
      testWidgets('autonomia ${level.label}', (tester) async {
        await _pump(
          tester,
          status,
          settings: ExtendedAppSettings(autonomyLevel: level),
        );

        expect(find.text(jump), expected);
      });
    }
  });

  // Il telefono come microfono (la sorgente dell'orecchio, lo stato della
  // porta audio, scollegare) ha la sua scheda: le prove sono in
  // devices_tab_test.dart. Qui resta solo una cosa: la Voce non ha più il
  // blocco dei telefoni.
  testWidgets('il blocco dei telefoni non sta più nella Voce', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    expect(find.text('I telefoni come microfono'), findsNothing);
    expect(find.text('Collega un telefono'), findsNothing);
    expect(find.text('L\'orecchio ascolta da:'), findsNothing);
  });

  // Quattro gruppi, ognuno con la riga che dice a cosa risponde (spec
  // 2026-11-19-settings-ia, «Voce»), nell'ordine della spec; la testata di
  // stato resta in cima.
  testWidgets('i gruppi della Voce, nell\'ordine della spec, con le loro '
      'righe', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );

    final headers = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .toList();
    expect(
      [for (final h in headers) (h.label, h.description)],
      [
        ('QUELLO CHE ENTRA', 'Da dove ascolta e come trascrive.'),
        ('QUELLO CHE ESCE', 'Come ti risponde a voce.'),
        ('ASCOLTO CONTINUO', 'Chiamarlo per nome senza toccare niente.'),
        ('COMANDI', 'I tasti e i gesti della voce.'),
      ],
    );
    expect(
      [for (final h in headers) h.key],
      const [
        ValueKey('settings.voice.group.input'),
        ValueKey('settings.voice.group.output'),
        ValueKey('settings.voice.group.ambient'),
        ValueKey('settings.voice.group.commands'),
      ],
    );

    // Ogni sezione sotto il suo gruppo e sopra il gruppo dopo.
    double top(Finder f) => tester.getTopLeft(f).dy;
    final order = [
      find.textContaining('Voce pronta'),
      find.text('QUELLO CHE ENTRA'),
      find.text('Microfono'),
      find.text('Trascrizione'),
      find.text('QUELLO CHE ESCE'),
      find.text('Voce del Core'),
      find.text('ASCOLTO CONTINUO'),
      find.text('Orecchio sempre aperto'),
      find.text('COMANDI'),
      find.byKey(_commandsRow),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        top(order[i]),
        greaterThan(top(order[i - 1])),
        reason: '${order[i]} dopo ${order[i - 1]}',
      );
    }
  });

  // Se l'orecchio ascolta dal telefono, la Voce lo dice e porta alla scheda
  // dove si sceglie (spec 2026-11-19-settings-ia, «Voce»).
  group('ASCOLTO CONTINUO: la riga che porta ai Telefoni', () {
    const ready = VoiceStatus(
      input: _fullInput,
      output: _fullOutput,
      mic: _headsetAndMonitor,
    );

    testWidgets('col microfono del PC non c\'è', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(source: pairing.MicSource.local),
      );

      expect(find.byKey(_phoneRow), findsNothing);
      expect(find.textContaining('vedi Telefoni'), findsNothing);
    });

    // La stessa regola dell'orecchio (shouldUseNetworkMic): scelto il
    // telefono ma nessuno collegato, l'orecchio ascolta da questa macchina.
    testWidgets('scelto il telefono ma nessuno collegato non c\'è', (
      tester,
    ) async {
      await _pump(tester, ready, settings: _earOnPhone(linked: false));

      expect(find.byKey(_phoneRow), findsNothing);
    });

    testWidgets('con l\'orecchio sul telefono c\'è, sotto l\'orecchio e '
        'sopra i comandi', (tester) async {
      await _pump(tester, ready, settings: _earOnPhone());

      final row = tester.widget<SettingsLinkRow>(find.byKey(_phoneRow));
      expect(row.title, _phoneRowOff);
      expect(row.icon, AppIcons.smartphone);
      double top(Finder f) => tester.getTopLeft(f).dy;
      expect(
        top(find.byKey(_phoneRow)),
        greaterThan(top(find.text('Orecchio sempre aperto'))),
      );
      expect(top(find.byKey(_phoneRow)), lessThan(top(find.text('COMANDI'))));
    });

    // Subito sotto «Spento: il microfono resta chiuso.» la riga diceva al
    // presente che l'orecchio ascoltava dal telefono: a orecchio spento non
    // ascolta da nessuna parte. Resta (è la strada verso la sorgente), e
    // dice da dove ascolterà.
    testWidgets('a orecchio spento dice da dove ascolterà, non che ascolta', (
      tester,
    ) async {
      await _pump(tester, ready, settings: _earOnPhone());

      expect(find.text('Spento: il microfono resta chiuso.'), findsOneWidget);
      expect(
        tester.widget<SettingsLinkRow>(find.byKey(_phoneRow)).title,
        _phoneRowOff,
      );
      expect(find.text(_phoneRowOn), findsNothing);
      expect(earOnPhoneTitle(earOn: false), _phoneRowOff);
    });

    testWidgets('a orecchio acceso dice che ascolta dal telefono', (
      tester,
    ) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(level: AutonomyLevel.proactive),
      );

      expect(
        tester.widget<SettingsLinkRow>(find.byKey(_phoneRow)).title,
        _phoneRowOn,
      );
      expect(find.text('Spento: il microfono resta chiuso.'), findsNothing);
      expect(earOnPhoneTitle(earOn: true), _phoneRowOn);
    });

    testWidgets('si annuncia come pulsante', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, ready, settings: _earOnPhone());

      expect(
        tester.getSemantics(find.text(_phoneRowOff)),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('tornata la sorgente al microfono del PC, la riga sparisce', (
      tester,
    ) async {
      await _pump(tester, ready, settings: _earOnPhone());
      expect(find.byKey(_phoneRow), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(VoiceTab)),
        listen: false,
      );
      final current = container.read(extendedSettingsProvider);
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(current.copyWith(micSource: pairing.MicSource.local));
      await tester.pumpAndSettle();

      expect(find.byKey(_phoneRow), findsNothing);
    });

    testWidgets('un tocco porta le schede su Telefoni, col TabController '
        'delle schede', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: const _SettingsTabs(),
      );
      final tabs = tester
          .widget<TabBarView>(find.byType(TabBarView))
          .controller!;
      expect(tabs.index, SettingsTab.voice);

      await tester.tap(find.byKey(_phoneRow));
      await tester.pumpAndSettle();

      expect(tabs.index, SettingsTab.devices);
      expect(find.text('scheda ${SettingsTab.devices}'), findsOneWidget);
      expect(find.byType(VoiceTab), findsNothing);
    });

    testWidgets('da tastiera fa lo stesso', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: const _SettingsTabs(),
      );
      final tabs = tester
          .widget<TabBarView>(find.byType(TabBarView))
          .controller!;

      Focus.of(tester.element(find.text(_phoneRowOff))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(tabs.index, SettingsTab.devices);
    });

    testWidgets('sotto un DefaultTabController usa il suo', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: DefaultTabController(
          length: SettingsTab.count,
          initialIndex: SettingsTab.voice,
          child: Scaffold(
            body: TabBarView(
              children: [
                for (var i = 0; i < SettingsTab.count; i++)
                  i == SettingsTab.voice ? const VoiceTab() : Text('scheda $i'),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(_phoneRow));
      await tester.pumpAndSettle();

      expect(
        DefaultTabController.of(tester.element(find.byType(TabBarView))).index,
        SettingsTab.devices,
      );
    });

    // La schermata vera: la riga muove lo stesso TabController della
    // striscia delle schede, e la striscia segna Telefoni.
    testWidgets('nelle impostazioni vere la striscia passa a Telefoni', (
      tester,
    ) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: const ModernSettingsScreen(initialTabIndex: SettingsTab.voice),
        extra: _screenOverrides,
        settle: false,
      );
      final strip = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      expect(strip.index, SettingsTab.voice);

      await tester.tap(find.byKey(_phoneRow));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(strip.index, SettingsTab.devices);
      expect(find.byType(DevicesTab), findsOneWidget);
      expect(find.byType(VoiceTab), findsNothing);
    });

    // Da tastiera, nelle impostazioni vere: il fuoco va sulla linguetta
    // «Telefoni». Restava sulla riga, nella Voce uscita dallo schermo, e la
    // teneva in vita: il Tab dopo andava su «Come si parla al Core»
    // invisibile (e Invio apriva il dialogo sopra i Telefoni), Maiusc+Tab
    // riportava le schede sulla Voce.
    testWidgets('da tastiera il fuoco passa alla linguetta Telefoni, e il Tab '
        'dopo resta nei Telefoni', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: const ModernSettingsScreen(initialTabIndex: SettingsTab.voice),
        extra: _screenOverrides,
        settle: false,
      );
      final strip = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      FocusNode stripTab(String label) => Focus.of(
        tester.element(
          find.descendant(of: find.byType(TabBar), matching: find.text(label)),
        ),
      );
      bool inDevices() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<DevicesTab>() !=
          null;

      Focus.of(tester.element(find.text(_phoneRowOff))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle();

      expect(strip.index, SettingsTab.devices);
      expect(FocusManager.instance.primaryFocus, stripTab('Telefoni'));
      expect(find.byType(VoiceTab, skipOffstage: false), findsNothing);

      // Dopo la linguetta «Sistema», il primo controllo dei Telefoni.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle();
      expect(FocusManager.instance.primaryFocus, stripTab('Sistema'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle();
      expect(inDevices(), isTrue);
      expect(strip.index, SettingsTab.devices);
      expect(find.byType(VoiceCommandsDialog), findsNothing);

      // E all'indietro la striscia, non una riga della Voce.
      stripTab('Telefoni').requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle();
      expect(FocusManager.instance.primaryFocus, stripTab('Voce'));
      expect(strip.index, SettingsTab.devices);
    });

    // Il giro intero, come lo fa una persona: dalla Voce ai Telefoni con la
    // riga, lì «Microfono locale», poi di nuovo Voce dalla striscia. La riga
    // non c'è più: l'orecchio ascolta da questa macchina.
    testWidgets('scelto il microfono del PC in Telefoni, tornando in Voce la '
        'riga non c\'è più', (tester) async {
      await _pump(
        tester,
        ready,
        settings: _earOnPhone(),
        home: const ModernSettingsScreen(initialTabIndex: SettingsTab.voice),
        extra: _screenOverrides,
        settle: false,
      );
      final strip = tester.widget<TabBar>(find.byType(TabBar)).controller!;

      await tester.tap(find.byKey(_phoneRow));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(pairing.MicSource.local.label));
      await tester.pump();
      await tester.tap(find.widgetWithText(Tab, 'Voce'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(strip.index, SettingsTab.voice);
      expect(find.byType(VoiceTab), findsOneWidget);
      expect(find.byKey(_phoneRow), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(VoiceTab)),
        listen: false,
      );
      expect(
        container.read(extendedSettingsProvider).micSource,
        pairing.MicSource.local,
      );
    });

    // Fuori da una TabBarView (la scheda da sola) la riga non resta muta:
    // chiede alla shell la scheda Telefoni, come la barra laterale.
    testWidgets('fuori dalle schede lo chiede alla shell', (tester) async {
      final asked = <(int, int?)>[];
      final shell = ShellHandle(
        selectTab: (tab, {settingsTab}) => asked.add((tab, settingsTab)),
        goHome: () {},
        route: () => null,
      );
      NavigationService().attachShell(shell);
      addTearDown(() => NavigationService().detachShell(shell));
      await _pump(tester, ready, settings: _earOnPhone());

      await tester.tap(find.byKey(_phoneRow));
      await tester.pumpAndSettle();

      expect(asked, [(NavigationService.tabSettings, SettingsTab.devices)]);
    });
  });

  group('ear subtitle never contradicts the switch', () {
    test('switch off: off, whatever the runtime state', () {
      for (final state in AmbientState.values) {
        expect(earSubtitle(enabled: false, state: state), startsWith('Spento'));
      }
    });

    test('switch on but mic not open yet: says it is opening', () {
      final text = earSubtitle(enabled: true, state: AmbientState.off);
      expect(text, isNot(contains('Spento')));
      expect(text, contains('apro il microfono'));
    });

    test('switch on and listening: the mic is open', () {
      expect(
        earSubtitle(enabled: true, state: AmbientState.listening),
        contains('Microfono aperto'),
      );
    });
  });

  // «Acceso, ma senza un microfono da cui sentire.» valeva per ogni
  // orecchio bloccato: anche quando a mancare era whisper o il suo
  // modello, o quando la porta del telefono non si era aperta. Si andava
  // a cercare un microfono che c'era.
  group('ear subtitle names what is actually missing', () {
    const realMic = MicDiagnosis(
      health: MicHealth.ok,
      sources: [AudioSource(id: 'mic', label: 'Mic', isMonitor: false)],
    );
    const onlyMonitors = MicDiagnosis(
      health: MicHealth.onlyMonitors,
      sources: [
        AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true),
      ],
    );

    test('no whisper: speech recognition, not the microphone', () {
      final text = earSubtitle(
        enabled: true,
        state: AmbientState.unavailable,
        status: const VoiceStatus(
          input: VoiceTooling(recorder: '/usr/bin/pw-record'),
          output: TtsTooling(),
          mic: realMic,
        ),
      );
      expect(text, contains('riconoscimento vocale'));
      expect(text, isNot(contains('microfono da cui sentire')));
    });

    test('full tooling, only monitors: the microphone', () {
      expect(
        earSubtitle(
          enabled: true,
          state: AmbientState.unavailable,
          status: const VoiceStatus(
            input: _fullInput,
            output: _fullOutput,
            mic: onlyMonitors,
          ),
        ),
        contains('microfono'),
      );
    });

    test('full tooling, via phone: the audio port', () {
      expect(
        earSubtitle(
          enabled: true,
          state: AmbientState.unavailable,
          status: const VoiceStatus(
            input: _fullInput,
            output: _fullOutput,
            mic: realMic,
          ),
          viaPhone: true,
        ),
        contains('porta audio'),
      );
    });

    // Col microfono locale l'orecchio registra con pw-record: senza, la
    // frase dava la colpa a un microfono che c'era.
    const noRecorder = VoiceTooling(
      whisper: '/w/whisper-cli',
      model: '/w/ggml-small.bin',
    );

    test('no recorder, local microphone: the recorder', () {
      final text = earSubtitle(
        enabled: true,
        state: AmbientState.unavailable,
        status: const VoiceStatus(
          input: noRecorder,
          output: _fullOutput,
          mic: realMic,
        ),
      );
      expect(text, contains('registratore'));
      expect(text, isNot(contains('microfono da cui sentire')));
    });

    test('no recorder, via phone: the phone needs no recorder', () {
      final text = earSubtitle(
        enabled: true,
        state: AmbientState.unavailable,
        status: const VoiceStatus(
          input: noRecorder,
          output: _fullOutput,
          mic: realMic,
        ),
        viaPhone: true,
      );
      expect(text, contains('porta audio'));
      expect(text, isNot(contains('registratore')));
    });
  });

  // Lo stato audio illeggibile mostrava la card da sola, da bordo a bordo
  // della scheda: senza il margine a 24 e la larghezza leggibile delle
  // altre schede, e con il messaggio nel bianco pieno del tema.
  testWidgets('se lo stato audio non si legge, l\'errore sta sulla griglia '
      'della pagina', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          voiceStatusProvider.overrideWith(
            (ref) async => throw StateError('pactl assente'),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: VoiceTab())),
      ),
    );
    await tester.pumpAndSettle();

    final message = find.textContaining('Non riesco a leggere lo stato audio');
    expect(message, findsOneWidget);
    expect(tester.widget<Text>(message).style, SettingsText.helper);
    expect(
      tester.widget<ListView>(find.byType(ListView)).padding,
      SettingsSpacing.page,
    );
    final card = tester.getRect(find.byType(SettingsCard));
    expect(card.left, 24);
    expect(card.right, lessThanOrEqualTo(24 + Breakpoints.readableForm));
  });

  // A 1400 px la colonna unica arrivava al bordo: menu a tendina larghi
  // 1318 px e l'interruttore a 1250 px dalla sua etichetta. Come Generali,
  // la colonna ha una larghezza leggibile, allineata a sinistra.
  testWidgets('su una finestra larga l\'interruttore resta vicino alla sua '
      'etichetta', (tester) async {
    await _pump(
      tester,
      const VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: _headsetAndMonitor,
      ),
    );
    tester.view.physicalSize = const Size(1400, 2200);
    await tester.pumpAndSettle();

    final toggle = tester.getRect(
      find.descendant(
        of: find.byType(SettingsSwitchRow).first,
        matching: find.byType(Switch),
      ),
    );
    // Dalla finestra larga due colonne: ogni interruttore resta vicino
    // alla sua etichetta, nella sua colonna.
    final label = tester.getTopLeft(
      find
          .descendant(
            of: find.byType(SettingsSwitchRow).first,
            matching: find.byType(Text),
          )
          .first,
    );
    expect(toggle.right - label.dx, lessThan(Breakpoints.readableForm));
    expect(
      tester.getTopLeft(find.text('QUELLO CHE ENTRA')).dx,
      28,
      reason: 'la colonna resta sulla griglia a 24 della striscia',
    );
    // Quello che esce accanto a quello che entra, alla stessa altezza.
    expect(
      tester.getTopLeft(find.text('QUELLO CHE ESCE')).dy,
      tester.getTopLeft(find.text('QUELLO CHE ENTRA')).dy,
    );
  });
}
