import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:brainiac_plus/features/phone/phone_channel.dart';
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'projects/phone_session_fakes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentSource implements AudioSource {
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => false;
  @override
  String get label => 'muto';
  @override
  Future<bool> open() async => false;
  @override
  Future<void> close() async {}
}

class _FakeChannel implements PhoneChannel {
  final String? name;
  final String? launchLink;
  final String? scanResult;
  final bool scannerBroken;

  /// Codice d'errore del canale, per i dispositivi senza fotocamera.
  final String? scanError;
  final StreamController<String> warm = StreamController<String>.broadcast();
  final spoken = <String>[];
  var stops = 0;
  bool? screenOn;

  _FakeChannel({
    this.name,
    this.launchLink,
    this.scanResult,
    this.scannerBroken = false,
    this.scanError,
  });

  @override
  Future<String?> deviceName() async => name;

  @override
  Future<String?> takeLink() async => launchLink;

  @override
  Stream<String> get links => warm.stream;

  var scans = 0;

  @override
  Future<String?> scanQr() async {
    scans++;
    if (scanError != null) throw PlatformException(code: scanError!);
    if (scannerBroken) throw Exception('niente Play Services');
    return scanResult;
  }

  /// When true, each sentence «plays» until the test completes it.
  bool holdSpeech = false;
  final playing = <Completer<void>>[];

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    if (!holdSpeech) return;
    final done = Completer<void>();
    playing.add(done);
    await done.future;
  }

  @override
  Future<void> stopSpeak() async => stops++;

  @override
  Future<void> keepScreenOn(bool on) async => screenOn = on;
}

/// Un sender pilotabile: stati ed eventi si spingono a mano, la rete non
/// esiste. Serve per collaudare la carta del Core senza un desktop vero.
class _ScriptedSender extends PhoneAudioSender {
  final _scriptStates = StreamController<SendingState>.broadcast();
  final _scriptEvents = StreamController<Map<String, dynamic>>.broadcast();
  SendingState scripted = SendingState.idle;

  _ScriptedSender()
    : super(
        source: _SilentSource(),
        connect: (_, _) async => throw const SocketException('test'),
      );

  @override
  SendingState get state => scripted;

  @override
  Stream<SendingState> get states => _scriptStates.stream;

  @override
  Stream<Map<String, dynamic>> get events => _scriptEvents.stream;

  void goStreaming() {
    scripted = SendingState.streaming;
    _scriptStates.add(SendingState.streaming);
  }

  void goIdle() {
    scripted = SendingState.idle;
    _scriptStates.add(SendingState.idle);
  }

  void emit(Map<String, dynamic> event) => _scriptEvents.add(event);

  /// The desktop vanished mid-stream.
  void goLost() {
    refusalReason = PhoneAudioSender.lostLinkReason;
    scripted = SendingState.refused;
    _scriptStates.add(SendingState.refused);
  }

  var starts = 0;
  final hosts = <String>[];
  final mutes = <Duration>[];

  @override
  void muteFor(Duration duration) => mutes.add(duration);

  /// What [pair] answers: null = the desktop refused.
  PairResult? pairAnswer;

  /// When set, [pair] waits for it before answering.
  Completer<void>? pairGate;

  /// Addresses where [pair] finds nobody: the desktop never answers there.
  final unreachableHosts = <String>{};

  /// Addresses that answer with a certificate other than the QR's: the TLS
  /// pin fails there, for [pair] and [start] alike.
  final wrongCertHosts = <String>{};

  /// The certificate each address really shows: a [pair] pinned to another
  /// fingerprint fails the pin there, as TLS would.
  final certs = <String, String>{};

  /// What [pair] answers at one address, when it is not [pairAnswer]: the
  /// key of another computer.
  final pairAnswers = <String, PairResult>{};

  /// Addresses where [start] reaches the right computer (the pin holds) but
  /// the desktop never answers the handshake.
  final silentHosts = <String>{};
  final pairHosts = <String>[];
  final pairedInvites = <String>[];
  final pairFingerprints = <String?>[];
  final streamFingerprints = <String?>[];
  final tokens = <String?>[];

  @override
  Future<PairResult?> pair({
    required String host,
    required int port,
    required String invite,
    required String deviceName,
    String? fingerprint,
    String platform = 'android',
    String? deviceId,
  }) async {
    pairHosts.add(host);
    // Un appaiamento ancora in volo: risponde quando il test lo dice,
    // anche dopo un «Annulla» (la risposta del desktop era già partita).
    if (pairGate case final gate?) await gate.future;
    pinMismatch = false;
    final shown = certs[host];
    if (wrongCertHosts.contains(host) ||
        (fingerprint != null && shown != null && shown != fingerprint)) {
      desktopAnswered = false;
      pinMismatch = true;
      refusalReason = PhoneAudioSender.wrongComputerReason;
      _refused();
      return null;
    }
    if (unreachableHosts.contains(host)) {
      desktopAnswered = false;
      refusalReason = unreachableReason(host, port);
      _refused();
      return null;
    }
    pairedInvites.add(invite);
    pairFingerprints.add(fingerprint);
    desktopAnswered = true;
    final answer = pairAnswers[host] ?? pairAnswer;
    if (answer == null) {
      refusalReason = HandshakeRefusal.inviteInvalid.message;
      refusal = HandshakeRefusal.inviteInvalid;
      _refused();
    }
    return answer;
  }

  /// Come il sender vero: un tentativo fallito, rifiutato o muto, è uno
  /// stato.
  void _refused() {
    scripted = SendingState.refused;
    _scriptStates.add(SendingState.refused);
  }

  /// When set, [start] answers with this refusal (the desktop spoke).
  HandshakeRefusal? refuseWith;

  /// When set, [start] waits for it: an attempt still in flight.
  Completer<void>? startGate;

  /// When set, [cancel] waits for it: an cancellation still in flight.
  Completer<void>? cancelGate;

  /// When set, [cancel] throws: the channel refused to stop.
  var cancelThrows = false;

  /// When set, [start] waits for it after the desktop's answer, as the real
  /// one waits for stop() before reporting: a cancel landing then does not
  /// take the answer back.
  Completer<void>? stopGate;
  var cancels = 0;
  var _cancelled = false;

  /// Come il sender vero: annullato, il tentativo in corso finisce senza
  /// rifiuto, e lo stato torna fermo.
  @override
  Future<void> cancel() async {
    cancels++;
    _cancelled = true;
    // ATTACK-11: un annullamento che si ferma a metà (stop() del canale ancora in
    // volo): la card e i pulsanti restano com'erano fino al suo ritorno.
    if (cancelGate case final gate?) await gate.future;
    if (cancelThrows) throw StateError('annullamento fallito');
    refusalReason = null;
    goIdle();
  }

  @override
  Future<bool> start({
    required String host,
    required int port,
    String? deviceId,
    String? token,
    String? fingerprint,
    required String deviceName,
  }) async {
    starts++;
    streamFingerprints.add(fingerprint);
    hosts.add(host);
    tokens.add(token);
    _cancelled = false;
    // Come il sender vero: senza token non parte nulla, si ricollega col QR.
    if (token == null) {
      desktopAnswered = true;
      refusalReason = PhoneAudioSender.relinkReason;
      _refused();
      return false;
    }
    if (startGate case final gate?) {
      // Come il sender vero: mentre si collega lo dice.
      scripted = SendingState.connecting;
      _scriptStates.add(SendingState.connecting);
      await gate.future;
      if (_cancelled) return false;
    }
    // Come il sender vero: ogni tentativo parte da zero.
    desktopAnswered = false;
    pinMismatch = false;
    if (refuseWith case final r?) {
      desktopAnswered = true;
      refusal = r;
      refusalReason = r.message;
    } else if (wrongCertHosts.contains(host)) {
      pinMismatch = true;
      refusalReason = PhoneAudioSender.wrongComputerReason;
    } else if (silentHosts.contains(host)) {
      refusalReason = 'Il desktop non ha risposto.';
    } else {
      // Still unreachable: the retry must keep going on its own.
      refusalReason = unreachableReason(host, port);
    }
    if (stopGate case final gate?) await gate.future;
    _refused();
    return false;
  }

  @override
  Future<void> stop() async => goIdle();
}

/// Collegato, i campi di appaiamento stanno fuori mano: il tocco che li
/// riporta (non fa niente se sono già lì).
Future<void> showPairingFields(WidgetTester tester) async {
  final edit = find.byKey(const ValueKey('phone.voice.edit'));
  if (edit.evaluate().isEmpty) return;
  await tester.ensureVisible(edit);
  await tester.tap(edit);
  await tester.pump();
  await tester.pump();
}

const _fp = 'Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g';

/// Il pulsante può stare sotto la piega su un telefono basso: lo si porta a
/// vista prima di toccarlo.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
}

void main() {
  // Il guard della faccia (phone_privacy.dart) su Android passa dal canale
  // «SensitiveContent»: senza risposta il primo fotogramma è vuoto. Qui il
  // canale dice «non supportato», com'è sul desktop.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.sensitiveContent,
          (call) async =>
              call.method == 'SensitiveContent.isSupported' ? false : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.sensitiveContent, null);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpScreen(WidgetTester tester, _FakeChannel channel) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            // La connessione fallisce sul posto: questi test non devono mai
            // toccare la rete vera.
            sender: PhoneAudioSender(
              source: _SilentSource(),
              connect: (_, _) async => throw const SocketException('test'),
            ),
          ),
        ),
      ),
    );
    await tester.pump(); // lascia correre _bootstrap
  }

  String fieldText(WidgetTester tester, String label) {
    final field = tester.widget<TextField>(
      find.ancestor(of: find.text(label), matching: find.byType(TextField)),
    );
    return field.controller!.text;
  }

  testWidgets('il nome di default è il modello del telefono', (tester) async {
    await pumpScreen(tester, _FakeChannel(name: 'Pixel 8'));
    expect(fieldText(tester, 'Nome di questo telefono'), 'Pixel 8');
  });

  testWidgets('le due vie: QR, oppure indirizzo e codice a mano', (
    tester,
  ) async {
    await pumpScreen(tester, _FakeChannel());
    expect(find.byKey(const ValueKey('phone.pair.qr')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.pair.manual')), findsOneWidget);

    FilledButton connect() => tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Collega con questi numeri'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    // Senza indirizzo e codice non c'è niente da provare.
    expect(connect().onPressed, isNull);

    await tester.enterText(
      find.ancestor(
        of: find.text('Indirizzo del desktop'),
        matching: find.byType(TextField),
      ),
      'nebula.tail1234.ts.net',
    );
    await tester.enterText(
      find.ancestor(
        of: find.text('Codice di appaiamento'),
        matching: find.byType(TextField),
      ),
      'ABCD2345',
    );
    await tester.pump();
    expect(connect().onPressed, isNotNull);

    // Il tentativo parte e, senza rete nei test, finisce con un motivo che
    // parla di Tailscale: è un nome MagicDNS.
    await tapVisible(tester, find.text('Collega con questi numeri'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Non raggiungibile'), findsOneWidget);
  });

  testWidgets('senza shell sotto, il default resta «telefono»', (tester) async {
    await pumpScreen(tester, _FakeChannel());
    expect(fieldText(tester, 'Nome di questo telefono'), 'telefono');
  });

  testWidgets('il deep link di lancio compila indirizzo e codice', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        launchLink:
            'brainiacmic://pair?host=192.168.0.153&port=9465'
            '&code=ZZD77KQ4',
      ),
    );

    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.153:9465');
    expect(fieldText(tester, 'Codice di appaiamento'), 'ZZD7-7KQ4');
    // Con i campi pieni il suggerimento sul QR non serve più.
    expect(find.textContaining('Il QR è sul computer'), findsNothing);
  });

  testWidgets('un QR letto ad app già aperta compila i campi', (tester) async {
    final channel = _FakeChannel();
    await pumpScreen(tester, channel);
    expect(find.textContaining('Il QR è sul computer'), findsOneWidget);

    channel.warm.add(
      'brainiacmic://pair?host=10.0.0.7&port=9465&code=ABCD2345',
    );
    await tester.pump();

    expect(fieldText(tester, 'Indirizzo del desktop'), '10.0.0.7:9465');
    expect(fieldText(tester, 'Codice di appaiamento'), 'ABCD-2345');
  });

  testWidgets('un link che non è di pairing lascia tutto com\'era', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      _FakeChannel(launchLink: 'https://example.com/?host=x&code=y'),
    );
    expect(fieldText(tester, 'Indirizzo del desktop'), isEmpty);
    expect(fieldText(tester, 'Codice di appaiamento'), isEmpty);
  });

  testWidgets('il pairing salvato si fa trovare al riavvio', (tester) async {
    SharedPreferences.setMockInitialValues({
      'phone_pairing':
          '{"host":"192.168.0.153","port":9465,'
          '"code":"ZZD77KQ4","name":"999phone"}',
    });

    await pumpScreen(tester, _FakeChannel(name: 'Pixel 8'));

    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.153:9465');
    expect(fieldText(tester, 'Codice di appaiamento'), 'ZZD7-7KQ4');
    // Il nome scelto dall'utente vince sul modello del telefono.
    expect(fieldText(tester, 'Nome di questo telefono'), '999phone');
  });

  testWidgets('il deep link fresco vince sul pairing salvato', (tester) async {
    SharedPreferences.setMockInitialValues({
      'phone_pairing':
          '{"host":"10.0.0.9","port":9465,"code":"AAAA2222","name":"vecchio"}',
    });

    await pumpScreen(
      tester,
      _FakeChannel(
        launchLink:
            'brainiacmic://pair?host=192.168.0.153&port=9465&code=ZZD77KQ4',
      ),
    );

    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.153:9465');
    expect(fieldText(tester, 'Codice di appaiamento'), 'ZZD7-7KQ4');
  });

  testWidgets('lo scanner in-app compila i campi', (tester) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        scanResult:
            'brainiacmic://pair?host=192.168.0.103&port=9465&invite=ZZD77KQ4',
      ),
    );

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.103:9465');
    expect(fieldText(tester, 'Codice di appaiamento'), 'ZZD7-7KQ4');
    // Scansionare È collegarsi: il tentativo parte da solo (qui il connect
    // finto rifiuta, e il rifiuto onesto ne è la prova).
    expect(find.textContaining('Non riesco a raggiungere'), findsOneWidget);
  });

  // Nessun indirizzo ha risposto: il desktop non ha rifiutato niente, e
  // «Rifiutato» faceva cercare un codice sbagliato invece della rete.
  testWidgets('nessun indirizzo risponde: «Non raggiungibile», non '
      '«Rifiutato»', (tester) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        scanResult:
            'brainiacmic://pair?host=192.168.0.103&port=9465&invite=ZZD77KQ4'
            '&alt=100.75.199.14%3A9465',
      ),
    );

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.text('Non raggiungibile'), findsOneWidget);
    expect(find.text('Rifiutato'), findsNothing);
    // Il motivo nomina il primo indirizzo provato, quello di casa, come
    // l'iPhone: l'ultimo (la tailnet) manderebbe chi è in casa a cercare
    // Tailscale e a rinquadrare il QR appena inquadrato.
    expect(find.text(unreachableReason('192.168.0.103', 9465)), findsOneWidget);
  });

  // Durante una proiezione la faccia si oscura, e il bottone in testata la
  // accende o la spegne. Di default è accesa.
  testWidgets('la faccia è oscurabile in proiezione, col bottone in testata', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpScreen(tester, _FakeChannel());

    expect(
      tester
          .widget<SensitiveContent>(find.byType(SensitiveContent))
          .sensitivity,
      ContentSensitivity.sensitive,
    );
    await tester.tap(find.byKey(const ValueKey('phone.privacy.toggle')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SensitiveContent>(find.byType(SensitiveContent))
          .sensitivity,
      ContentSensitivity.notSensitive,
    );
  });

  // Lo stato del collegamento si annuncia da solo quando cambia: TalkBack
  // deve dire «Non raggiungibile», non aspettare che lo legga qualcuno.
  testWidgets('lo stato della trasmissione è una regione viva', (tester) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        scanResult:
            'brainiacmic://pair?host=192.168.0.103&port=9465&invite=ZZD77KQ4'
            '&alt=100.75.199.14%3A9465',
      ),
    );
    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(
      find.ancestor(
        of: find.text('Non raggiungibile'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('il desktop risponde di no: resta «Rifiutato»', (tester) async {
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: _FakeChannel(
              launchLink:
                  'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
                  '&invite=ABCD2345&fp=$_fp',
            ),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Trasmetti al desktop'));
    await tester.tap(find.text('Trasmetti al desktop'));
    await tester.pumpAndSettle();

    expect(sender.desktopAnswered, isTrue);
    expect(find.text('Rifiutato'), findsOneWidget);
    expect(find.text('Non raggiungibile'), findsNothing);
    expect(find.text(HandshakeRefusal.inviteInvalid.message), findsOneWidget);
  });

  testWidgets('fermarsi non butta fuori dalla conversazione', (tester) async {
    final channel = _FakeChannel();
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pump();

    sender.goStreaming();
    await tester.pumpAndSettle();
    sender.emit({'type': 'heard', 'text': 'che ore sono'});
    sender.emit({'type': 'reply', 'text': 'Sono le tre.'});
    await tester.pumpAndSettle();

    sender.goIdle();
    await tester.pumpAndSettle();

    // La chat resta, con la verità in testa e la ripresa a un tocco.
    expect(find.text('Trasmissione ferma'), findsOneWidget);
    expect(find.text('Sono le tre.'), findsOneWidget);
    expect(find.text('Riprendi'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    // E lo schermo torna libero di spegnersi.
    expect(channel.screenOn, isFalse);

    // «Collegamento» riporta all'onboarding solo su richiesta esplicita.
    await tester.tap(find.text('Collegamento'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
  });

  testWidgets('collegamento perso: riprova da solo con attese crescenti, e '
      'un tocco dell\'utente ferma i tentativi', (tester) async {
    // Un telefono con la sua chiave: da solo si ritenta solo con quella,
    // verso il computer che l'ha data.
    SharedPreferences.setMockInitialValues({
      'phone_pairing': jsonEncode({
        'host': '192.168.0.153',
        'port': 9465,
        'name': 'p',
        'deviceId': '7f3a9c1e',
        'token': 'tok-123',
        'tokenHosts': ['192.168.0.153:9465'],
        'fingerprint': _fp,
      }),
    });
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: _FakeChannel(),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pump();

    sender.goStreaming();
    await tester.pumpAndSettle();
    sender.goLost();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Riprovo da solo'), findsOneWidget);
    expect(sender.starts, 0);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(sender.starts, 1);
    // Next wait is 2 s, not 1: no hammering a desktop that is rebooting.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(sender.starts, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(sender.starts, 2);

    // The user takes over: one manual try, then no more automatic ones.
    await tester.tap(find.text('Riprendi'));
    await tester.pump();
    final afterTap = sender.starts;
    await tester.pump(const Duration(seconds: 60));
    await tester.pump();
    expect(sender.starts, afterTap);
    expect(find.textContaining('Riprovo da solo'), findsNothing);
  });

  testWidgets('un QR estraneo viene rifiutato con spiegazione', (tester) async {
    await pumpScreen(
      tester,
      _FakeChannel(scanResult: 'https://example.com/altro'),
    );

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.textContaining('non è un codice di appaiamento'), findsOne);
    expect(fieldText(tester, 'Indirizzo del desktop'), isEmpty);
  });

  testWidgets('scanner rotto: lo dice e lascia la via manuale', (tester) async {
    await pumpScreen(tester, _FakeChannel(scannerBroken: true));

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.textContaining('scrivere indirizzo'), findsOne);
  });

  testWidgets('permesso fotocamera negato: lo dice senza drammi', (
    tester,
  ) async {
    await pumpScreen(tester, _FakeChannel(scanError: 'no_camera_permission'));

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.textContaining('permesso fotocamera'), findsOne);
    expect(find.byType(TextField), findsNWidgets(3));
  });

  testWidgets('fotocamera che non si accende: lo dice e resta la via manuale', (
    tester,
  ) async {
    // Il difetto trovato collaudando: lo scanner si chiudeva in silenzio.
    // Adesso una fotocamera che rifiuta di accendersi è una cosa DETTA.
    await pumpScreen(tester, _FakeChannel(scanError: 'no_camera'));

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.textContaining('accendere la fotocamera'), findsOne);
    expect(find.byType(TextField), findsNWidgets(3));
  });

  testWidgets('QR illeggibile: invita a riprovare, non accusa il device', (
    tester,
  ) async {
    await pumpScreen(tester, _FakeChannel(scanError: 'scan_failed'));

    await tapVisible(tester, find.text('Scansiona il QR del desktop'));
    await tester.pumpAndSettle();

    expect(find.textContaining('più luce'), findsOne);
  });

  testWidgets('su schermo da tablet il contenuto non si stira', (tester) async {
    tester.view.physicalSize = const Size(1600, 2560);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await pumpScreen(tester, _FakeChannel());
    await tester.pumpAndSettle();

    // 1600/2 = 800 logici: senza il vincolo i campi sarebbero larghi 800.
    final field = tester.getSize(find.byType(TextField).first);
    expect(field.width, lessThanOrEqualTo(560));
  });

  testWidgets('la carta del Core mostra heard e reply e li legge a voce', (
    tester,
  ) async {
    final channel = _FakeChannel();
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pump();

    sender.goStreaming();
    await tester.pumpAndSettle();
    expect(find.textContaining('Di\' «Brainiac'), findsOneWidget);
    // Connesso = conversazione: i campi dell'onboarding spariscono, lo
    // schermo resta acceso, e fermarsi è a un tocco.
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Ferma la trasmissione'), findsOneWidget);
    expect(channel.screenOn, isTrue);

    sender.emit({'type': 'state', 'value': 'answering'});
    sender.emit({'type': 'heard', 'text': 'che ore sono'});
    sender.emit({'type': 'reply', 'text': 'Sono le tre.'});
    await tester.pumpAndSettle();

    expect(find.text('Sta rispondendo…'), findsOneWidget);
    expect(find.textContaining('che ore sono'), findsOneWidget);
    expect(find.text('Sono le tre.'), findsOneWidget);
    // E la voce: la risposta è stata letta dal TTS del telefono.
    expect(channel.spoken, ['Sono le tre.']);
    // …con il microfono sordo mentre la legge, o il Core si risponderebbe.
    // …then reopened, with the echo tail, once Android says it is done.
    expect(sender.mutes, [estimatePhoneSpeech('Sono le tre.'), speechEchoTail]);

    // 4c: il transcript è INTERO, non solo l'ultimo scambio.
    sender.emit({'type': 'heard', 'text': 'e domani che tempo fa'});
    sender.emit({'type': 'reply', 'text': 'Non lo so misurare da qui.'});
    await tester.pumpAndSettle();

    expect(find.textContaining('che ore sono'), findsOneWidget);
    expect(find.text('Sono le tre.'), findsOneWidget);
    expect(find.textContaining('domani che tempo fa'), findsOneWidget);
    expect(find.text('Non lo so misurare da qui.'), findsOneWidget);
  });

  testWidgets('lo speaker si spegne e ferma la voce in corso', (tester) async {
    final channel = _FakeChannel();
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pump();
    sender.goStreaming();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.volume_up));
    await tester.pumpAndSettle();
    expect(channel.stops, greaterThan(0));

    sender.emit({'type': 'reply', 'text': 'Non dovrei parlare.'});
    await tester.pumpAndSettle();
    expect(channel.spoken, isEmpty);
    // Ma la risposta resta scritta: spegnere la voce non spegne le parole.
    expect(find.text('Non dovrei parlare.'), findsOneWidget);
  });

  testWidgets('premere Trasmetti memorizza il pairing anche se fallisce', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        launchLink:
            'brainiacmic://pair?host=192.168.0.153&port=9465&code=ZZD77KQ4',
      ),
    );

    await tester.ensureVisible(find.text('Trasmetti al desktop'));
    await tester.tap(find.text('Trasmetti al desktop'));
    // Il sender muto rifiuta subito: il salvataggio deve esserci comunque.
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('phone_pairing')!;
    expect(saved, contains('"host":"192.168.0.153"'));
    expect(saved, contains('"code":"ZZD77KQ4"'));
  });

  // Un telefono di prima, senza token: niente parte agli altri indirizzi, e
  // il motivo dice di ricollegarlo col QR.
  testWidgets(
    'riaperta l\'app, un telefono di prima non prova altri indirizzi',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'code': 'ZZD77KQ4',
          'name': 'Pixel',
          'candidates': [
            {'host': '100.64.0.5', 'port': 9465},
          ],
        }),
      });
      final sender = _ScriptedSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _FakeChannel(),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      expect(sender.hosts, ['192.168.0.153']);
      expect(find.text(PhoneAudioSender.relinkReason), findsOneWidget);
      final saved = (await SharedPreferences.getInstance()).getString(
        'phone_pairing',
      )!;
      expect(saved, contains('100.64.0.5'));
    },
  );

  testWidgets('il microfono resta sordo finché la frase non è finita, e una '
      'frase interrotta dalla successiva non lo riapre', (tester) async {
    final channel = _FakeChannel()..holdSpeech = true;
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pump();
    sender.goStreaming();
    await tester.pumpAndSettle();

    sender.emit({'type': 'reply', 'text': 'Prima.'});
    await tester.pump();
    sender.emit({'type': 'reply', 'text': 'Seconda, più lunga.'});
    await tester.pump();
    expect(sender.mutes, [
      estimatePhoneSpeech('Prima.'),
      estimatePhoneSpeech('Seconda, più lunga.'),
    ]);

    // The first sentence ends (interrupted): the mic must stay deaf.
    channel.playing.first.complete();
    await tester.pump();
    expect(sender.mutes, hasLength(2));

    // The current one ends: reopened with the echo tail.
    channel.playing.last.complete();
    await tester.pump();
    expect(sender.mutes.last, speechEchoTail);
  });

  testWidgets('mentre prova a collegarsi il pulsante è «Annulla», e annulla', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: _FakeChannel(
              launchLink:
                  'brainiacmic://pair?host=192.0.2.1&port=9465&invite=ZZD77KQ4',
            ),
            sender: PhoneAudioSender(
              source: _SilentSource(),
              connect: (_, _) => Completer<WebSocket>().future,
              connectTimeout: const Duration(seconds: 5),
            ),
          ),
        ),
      ),
    );
    // Un link da fuori compila i campi; il tocco fa partire.
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('Trasmetti al desktop'));
    await tester.tap(find.text('Trasmetti al desktop'));
    await tester.pump();
    await tester.pump();

    await tester.ensureVisible(find.text('Annulla'));
    await tester.tap(find.text('Annulla'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Trasmetti al desktop'), findsOneWidget);
    expect(find.text('Annulla'), findsNothing);
    // Let the abandoned connect timeout fire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  group('device link v2', () {
    Future<_ScriptedSender> pumpWith(
      WidgetTester tester, {
      String? link,
      bool tap = false,
      void Function(_ScriptedSender)? setup,
      FakeSessionClient? client,
    }) async {
      final sender = _ScriptedSender();
      setup?.call(sender);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(
              client ?? FakeSessionClient(),
            ),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _FakeChannel(launchLink: link),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (tap) {
        await tester.ensureVisible(find.text('Trasmetti al desktop'));
        await tester.tap(find.text('Trasmetti al desktop'));
        await tester.pumpAndSettle();
      }
      return sender;
    }

    testWidgets('il QR nuovo: invito scambiato col token, poi si trasmette '
        'col token, e il campo si svuota', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&fp=$_fp',
        tap: true,
        setup: (s) => s.pairAnswer = const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-123',
          desktop: 'workstation',
          fingerprint: _fp,
        ),
      );

      expect(sender.pairedInvites, ['ABCD2345']);
      expect(sender.tokens, ['tok-123']);
      await showPairingFields(tester);
      expect(fieldText(tester, 'Codice di appaiamento'), isEmpty);
      expect(
        find.text('Già collegato: lascia vuoto per trasmettere.'),
        findsOneWidget,
      );
      final saved = jsonDecode(
        (await SharedPreferences.getInstance()).getString('phone_pairing')!,
      );
      expect(saved['token'], 'tok-123');
      expect(saved['deviceId'], '7f3a9c1e');
      expect(saved['tokenHosts'], ['192.168.0.153:9465']);
      // L'impronta del QR va all'appaiamento, poi resta fissata per il
      // flusso col token.
      expect(sender.pairFingerprints, [_fp]);
      expect(sender.streamFingerprints, [_fp]);
      expect(saved['fingerprint'], _fp);
      expect(saved.toString(), isNot(contains('ABCD2345')));
    });

    // Il QR porta la casa per prima: fuori casa il primo indirizzo non
    // risponde e l'appaiamento riesce dalla tailnet. La trasmissione, nello
    // stesso tocco, non deve riaspettare l'indirizzo morto.
    testWidgets('appaiato dal secondo indirizzo: la trasmissione parte da '
        'quello', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=100.64.0.5%3A9465',
        tap: true,
        setup: (s) => s
          ..unreachableHosts.add('192.168.0.153')
          ..pairAnswer = const PairResult(
            deviceId: '7f3a9c1e',
            token: 'tok-123',
            desktop: 'workstation',
            fingerprint: _fp,
          ),
      );

      expect(sender.pairHosts, ['192.168.0.153', '100.64.0.5']);
      expect(sender.hosts.first, '100.64.0.5');
      expect(sender.tokens.first, 'tok-123');
      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '100.64.0.5:9465');
    });

    testWidgets(
      'invito rifiutato: niente trasmissione, il motivo del desktop',
      (tester) async {
        final sender = await pumpWith(
          tester,
          link:
              'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
              '&invite=ABCD2345',
          tap: true,
        );
        expect(sender.pairedInvites, ['ABCD2345']);
        expect(sender.starts, 0);
      },
    );

    testWidgets('riaperta con la chiave: trasmette senza codice', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
        }),
      });
      final sender = await pumpWith(tester);
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      expect(sender.pairedInvites, isEmpty);
      expect(sender.tokens.first, 'tok-123');
    });

    testWidgets('scollegato dal desktop: la chiave si dimentica', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
        }),
      });
      await pumpWith(
        tester,
        setup: (s) => s.refuseWith = HandshakeRefusal.unknownDevice,
      );
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      final saved = jsonDecode(
        (await SharedPreferences.getInstance()).getString('phone_pairing')!,
      );
      expect(saved.containsKey('token'), isFalse);
      expect(saved['host'], '192.168.0.153');
    });

    testWidgets('il codice di prima non trasmette più: ricollega col QR', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing':
            '{"host":"192.168.0.153","port":9465,'
            '"code":"ZZD77KQ4","name":"999phone"}',
      });
      final sender = await pumpWith(tester);
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      expect(sender.pairedInvites, isEmpty);
      expect(sender.tokens.first, isNull);
      expect(find.text(PhoneAudioSender.relinkReason), findsOneWidget);
    });

    testWidgets('un link da fuori compila i campi ma non trasmette da solo', (
      tester,
    ) async {
      final sender = await pumpWith(
        tester,
        link: 'brainiacmic://pair?host=10.6.6.6&port=9465&code=AAAA2222',
      );
      expect(fieldText(tester, 'Indirizzo del desktop'), '10.6.6.6:9465');
      expect(sender.starts, 0);
      expect(sender.pairedInvites, isEmpty);
    });

    // Home: il link arriva da fuori, e «Ascolta» dal cruscotto non lo
    // conferma al buio. Porta alla vista conversazione, dove c'è l'avviso.
    testWidgets('da Home, «Ascolta» con un link da fuori non si appaia: '
        'apre la conversazione con l\'avviso', (tester) async {
      final sender = _ScriptedSender();
      final channel = _FakeChannel();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(channel: channel, sender: sender),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // La finestra del microfono è aperta quando arriva un link da un'altra app.
      await tester.tap(find.byKey(const ValueKey('phone.home.mic')));
      await tester.pumpAndSettle();
      channel.warm.add(
        'brainiacmic://pair?host=10.6.6.6&port=9465&invite=EVIL2345',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.mic.toggle')));
      await tester.pumpAndSettle();
      expect(sender.starts, 0);
      expect(sender.pairedInvites, isEmpty);
      expect(find.textContaining('Campi compilati'), findsOneWidget);
    });

    // Un telefono appaiato col QR nuovo: casa per prima, poi la tailnet.
    void savedLinkBothAddresses() => SharedPreferences.setMockInitialValues({
      'phone_pairing': jsonEncode({
        'host': '192.168.0.103',
        'port': 9465,
        'name': 'Pixel',
        'deviceId': '7f3a9c1e',
        'token': 'tok-123',
        'tokenHosts': ['192.168.0.103:9465', '100.75.199.14:9465'],
        'fingerprint': _fp,
        'candidates': [
          {'host': '192.168.0.103', 'port': 9465},
          {'host': '100.75.199.14', 'port': 9465},
        ],
      }),
    });

    Future<Map<String, dynamic>> savedPairing() async =>
        jsonDecode(
              (await SharedPreferences.getInstance()).getString(
                'phone_pairing',
              )!,
            )
            as Map<String, dynamic>;

    /// Un telefono che trasmetteva e ha perso il collegamento: il prossimo
    /// tentativo automatico è in programma.
    Future<void> lostWhileStreaming(
      WidgetTester tester,
      _ScriptedSender sender,
    ) async {
      sender.goStreaming();
      await tester.pumpAndSettle();
      sender.goLost();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Riprovo da solo'), findsOneWidget);
    }

    // Chiunque può pubblicare un `brainiacmic://` che punta al proprio
    // computer. Durante i tentativi automatici un link così riscriveva
    // indirizzo, invito e impronta, e il tentativo dopo si appaiava da solo
    // a quel computer: chiave nuova salvata al posto della vera, poi token
    // e microfono verso di lui, senza un tocco.
    testWidgets('un link da fuori durante i tentativi automatici non si '
        'appaia né trasmette da solo; il tocco dopo sì', (tester) async {
      savedLinkBothAddresses();
      final evilFp = 'E' * 43;
      final channel = _FakeChannel();
      final sender = _ScriptedSender()
        ..pairAnswer = PairResult(
          deviceId: 'evil-id',
          token: 'tok-evil',
          desktop: 'altro',
          fingerprint: evilFp,
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: channel,
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await lostWhileStreaming(tester, sender);

      channel.warm.add(
        'brainiacmic://pair?v=2&host=10.6.6.6&port=9465'
        '&invite=EVIL2345&fp=$evilFp',
      );
      await tester.pump();
      // Il timer dei tentativi scade, più volte: niente deve partire.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
      }

      expect(sender.pairHosts, isEmpty);
      expect(sender.hosts, isNot(contains('10.6.6.6')));
      expect(sender.starts, 0);
      final saved = await savedPairing();
      expect(saved['token'], 'tok-123');
      expect(saved['deviceId'], '7f3a9c1e');
      expect(saved['fingerprint'], _fp);
      expect(saved['tokenHosts'], ['192.168.0.103:9465', '100.75.199.14:9465']);
      // I campi del link sono in vista, segnati da confermare: il tocco
      // decide guardandoli, non sotto la conversazione.
      expect(fieldText(tester, 'Indirizzo del desktop'), '10.6.6.6:9465');
      expect(find.textContaining('solo se è il QR'), findsOneWidget);
      expect(find.textContaining('Riprovo da solo'), findsNothing);

      // Il tocco è la conferma: l'appaiamento va come sempre.
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      expect(sender.pairHosts, ['10.6.6.6']);
      expect(sender.pairedInvites, ['EVIL2345']);
      expect(sender.pairFingerprints, [evilFp]);
      expect(sender.tokens.first, 'tok-evil');
      expect(find.textContaining('solo se è il QR'), findsNothing);
    });

    testWidgets('un link da fuori ferma anche il tentativo automatico già '
        'in corso', (tester) async {
      savedLinkBothAddresses();
      final channel = _FakeChannel();
      final sender = _ScriptedSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: channel,
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await lostWhileStreaming(tester, sender);

      final gate = sender.startGate = Completer<void>();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(sender.hosts, ['192.168.0.103']);

      channel.warm.add(
        'brainiacmic://pair?v=2&host=10.6.6.6&port=9465'
        '&invite=EVIL2345&fp=${'E' * 43}',
      );
      await tester.pump();
      gate.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
      }

      expect(sender.cancels, 1);
      // Il secondo indirizzo non si prova più, e niente riparte.
      expect(sender.hosts, ['192.168.0.103']);
      expect(sender.pairHosts, isEmpty);
    });

    // Il tocco conferma i campi che si vedono. Chi guarda bene vede che
    // l'indirizzo del link non è il suo computer, lo corregge e scrive
    // l'invito che il suo computer mostra: l'impronta e gli indirizzi
    // nascosti del link portavano comunque l'appaiamento, con l'invito vero,
    // al computer del link, che ne prendeva chiave e microfono.
    testWidgets('campi di un link da fuori corretti a mano: si appaia solo '
        'all\'indirizzo scritto, senza l\'impronta del link', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      final evilFp = 'E' * 43;
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=10.6.6.6&port=9465'
            '&invite=EVIL2345&fp=$evilFp',
        setup: (s) => s
          ..certs.addAll({'192.168.0.103': _fp, '10.6.6.6': evilFp})
          ..pairAnswers.addAll({
            '192.168.0.103': const PairResult(
              deviceId: '7f3a9c1e',
              token: 'tok-nuovo',
              desktop: 'workstation',
              fingerprint: _fp,
            ),
            '10.6.6.6': PairResult(
              deviceId: 'evil-id',
              token: 'tok-evil',
              desktop: 'altro',
              fingerprint: evilFp,
            ),
          }),
      );
      Finder field(String label) =>
          find.ancestor(of: find.text(label), matching: find.byType(TextField));
      await tester.enterText(
        field('Indirizzo del desktop'),
        '192.168.0.103:9465',
      );
      await tester.enterText(field('Codice di appaiamento'), 'REAL2345');
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();

      expect(sender.pairHosts, ['192.168.0.103']);
      expect(sender.pairFingerprints, isNot(contains(evilFp)));
      expect(sender.hosts, isNot(contains('10.6.6.6')));
      final saved = await savedPairing();
      expect(saved['token'], 'tok-nuovo');
      expect(saved['fingerprint'], _fp);
      expect(saved['tokenHosts'], ['192.168.0.103:9465']);
      expect(saved.toString(), isNot(contains('10.6.6.6')));
    });

    Finder field(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(TextField));

    Future<void> tapTransmit(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pumpAndSettle();
    }

    // Un link armato di un altro computer, su un telefono già collegato: la
    // scheda non dice «Collegato al tuo computer», dice che c'è un link pronto
    // per l'altro, col suo indirizzo, e lo si può scartare.
    // Scarta mentre l'appaiamento è in corso: annulla prima, poi toglie il link.
    // La risposta tardiva del desktop non cambia la chiave, e nessun altro
    // indirizzo riceve l'invito senza impronta.
    testWidgets('Scarta durante un appaiamento in corso: annulla, il token '
        'resta, nessun pair senza impronta', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final otherFp = 'O' * 43;
      final gate = Completer<void>();
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=$otherFp',
        setup: (s) => s
          ..pairGate = gate
          ..pairAnswer = PairResult(
            deviceId: 'nuovo',
            token: 'tok-B',
            desktop: 'altro',
            fingerprint: otherFp,
          ),
      );
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pump();
      await tester.pump();
      expect(sender.pairHosts, ['192.168.0.200']);

      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pump();
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(sender.pairHosts, ['192.168.0.200']);
      expect(sender.pairFingerprints, isNot(contains(null)));
      final saved = await savedPairing();
      expect(saved['token'], 'tok-123');
      expect(saved['deviceId'], '7f3a9c1e');
    });

    testWidgets('un link armato di un altro computer non è «Collegato»: lo '
        'dice, e si scarta', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=${'O' * 43}',
        setup: (s) => s..unreachableHosts.add('192.168.0.200'),
      );
      await tapTransmit(tester);

      expect(find.text('Collegato al tuo computer'), findsNothing);
      expect(find.byKey(const ValueKey('phone.link.armed')), findsOneWidget);
      expect(find.textContaining('192.168.0.200:9465'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('phone.link.armed')), findsNothing);
      expect(find.text('Collegato al tuo computer'), findsOneWidget);
      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.153:9465');
    });

    // Dimenticare il computer: si conferma, Annulla non tocca niente, e
    // Dimentica torna a «mai collegato», con il QR come rimedio.
    testWidgets('dimenticare il computer: si conferma, e il telefono torna '
        '«mai collegato»', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(tester);
      expect(find.text('Collegato al tuo computer'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('phone.link.forget')),
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('resta finché non lo scolleghi lì'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.forget.cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Collegato al tuo computer'), findsOneWidget);
      expect(await PhonePairingStore().load(), isNotNull);

      await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.link.forget.confirm')));
      await tester.pumpAndSettle();

      expect(find.text('Collegato al tuo computer'), findsNothing);
      expect(find.textContaining('non è ancora collegato'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone.link.hero.scan')),
        findsOneWidget,
      );
      expect(await PhonePairingStore().load(), isNull);
      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), isEmpty);
    });

    // V1/V2: la chiave salvata si toglie subito, prima che il cancel finisca: se la
    // schermata va via durante il cancel, al riavvio il telefono non è più abbinato.
    testWidgets(
      'V1: dimenticare toglie la chiave salvata prima che il cancel finisca',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final cancelGate = Completer<void>();
        await pumpWith(tester, setup: (s) => s..cancelGate = cancelGate);
        await tester.ensureVisible(
          find.byKey(const ValueKey('phone.link.forget')),
        );
        await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('phone.link.forget.confirm')),
        );
        await tester.pump();

        // Il cancel è ancora appeso: lo store è già vuoto.
        expect(await PhonePairingStore().load(), isNull);
        cancelGate.complete();
        await tester.pumpAndSettle();
        expect(await PhonePairingStore().load(), isNull);
      },
    );

    // V3: un cancel che non torna mai non lascia «Dimentica» in corso per sempre.
    testWidgets(
      'V3: un cancel che non torna non blocca il telefono per sempre',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final cancelGate = Completer<void>(); // non si completa mai
        final sender = await pumpWith(
          tester,
          setup: (s) => s..cancelGate = cancelGate,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('phone.link.forget')),
        );
        await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('phone.link.forget.confirm')),
        );
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();

        await showPairingFields(tester);
        await tester.enterText(
          field('Indirizzo del desktop'),
          '192.168.0.160:9465',
        );
        await tester.enterText(field('Codice di appaiamento'), 'ABCD2345');
        await tapTransmit(tester);
        expect(sender.pairHosts, contains('192.168.0.160'));
      },
    );

    // V4: dopo «Dimentica» il telefono si riabbina: _forgetting torna falso.
    testWidgets('V4: dopo Dimentica si può riabbinare, senza riavviare', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final cancelGate = Completer<void>();
      final sender = await pumpWith(
        tester,
        setup: (s) => s..cancelGate = cancelGate,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone.link.forget')),
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.link.forget.confirm')));
      await tester.pump();
      cancelGate.complete();
      await tester.pumpAndSettle();

      await showPairingFields(tester);
      await tester.enterText(
        field('Indirizzo del desktop'),
        '192.168.0.160:9465',
      );
      await tester.enterText(field('Codice di appaiamento'), 'ABCD2345');
      await tapTransmit(tester);
      expect(sender.pairHosts, contains('192.168.0.160'));
    });

    // FORGET-RACE (urgente): mentre il cancel di «Dimentica» è in volo, un tocco su
    // «Trasmetti» non deve partire col token dimenticato.
    testWidgets(
      'FORGET-RACE: un tocco su Trasmetti mentre il cancel di Dimentica è '
      'in volo non parte col token vecchio',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final cancelGate = Completer<void>();
        final sender = await pumpWith(
          tester,
          setup: (s) => s..cancelGate = cancelGate,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('phone.link.forget')),
        );
        await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('phone.link.forget.confirm')),
        );
        await tester.pump();

        // Il cancel è ancora appeso: «Trasmetti» è visibile e si può toccare.
        expect(find.text('Trasmetti al desktop'), findsOneWidget);
        await tester.tap(find.text('Trasmetti al desktop'));
        await tester.pump();
        cancelGate.complete();
        await tester.pumpAndSettle();

        expect(sender.starts, 0);
        expect(sender.tokens, isNot(contains('tok-123')));
      },
    );

    // B1: «Dimentica» ferma un tentativo in corso (un giro di riprova, un
    // appaiamento): il trasmettitore riceve l'annullamento, non riparte col
    // token dimenticato.
    testWidgets('B1: dimenticare annulla il tentativo in corso nel '
        'trasmettitore', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final sender = await pumpWith(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone.link.forget')),
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.link.forget.confirm')));
      await tester.pumpAndSettle();

      expect(sender.cancels, greaterThan(0));
    });

    // B2: il dialogo di «Dimentica» scorre quando il testo cresce (360 dp, testo
    // grande): il contenuto sta in una vista che scorre.
    testWidgets('B2: il dialogo di Dimentica scorre col testo grande', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone.link.forget')),
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.forget')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    });

    // B7: l'etichetta «Dimentica il computer» ha un contrasto che si legge sul
    // fondo del telefono (WCAG AA, 4,5:1).
    testWidgets('B7: l\'etichetta di Dimentica ha contrasto AA sul fondo', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(tester);
      final button = tester.widget<TextButton>(
        find.byKey(const ValueKey('phone.link.forget')),
      );
      final color = button.style!.foregroundColor!.resolve(const {})!;

      expect(
        contrastRatio(
          color,
          // Il fondo vero: la card (panel al 70%) sopra la pagina, non la pagina.
          Color.alphaBlend(
            HudTheme.panel.withValues(alpha: 0.7),
            HudTheme.background,
          ),
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    // Un link con un host IPv6 scriveva «2001:db8::10:9465» nel campo, e il
    // campo si rileggeva come l'host 2001:db8::10:9465 sulla porta 9465: un
    // altro indirizzo della stessa rete, che chiunque lì può prendersi,
    // riceveva l'invito vero scritto a mano, senza impronta da verificare.
    testWidgets('un link con un host IPv6 lo mostra fra parentesi, e '
        'l\'invito corretto a mano va proprio a quello', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=2001%3Adb8%3A%3A10&port=9465'
            '&invite=EVIL2345&fp=${'E' * 43}',
        setup: (s) => s.pairAnswer = const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-nuovo',
          desktop: 'workstation',
          fingerprint: _fp,
        ),
      );
      expect(fieldText(tester, 'Indirizzo del desktop'), '[2001:db8::10]:9465');

      await tester.enterText(field('Codice di appaiamento'), 'REAL2345');
      await tapTransmit(tester);

      expect(sender.pairHosts, ['2001:db8::10']);
      expect(sender.hosts, ['2001:db8::10']);
      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '[2001:db8::10]:9465');
    });

    testWidgets('un link con un host IPv6 confermato com\'è prova solo '
        'l\'indirizzo che mostra', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=2001%3Adb8%3A%3A10&port=9465'
            '&invite=EVIL2345&fp=${'E' * 43}',
        setup: (s) =>
            s.unreachableHosts.addAll({'2001:db8::10', '2001:db8::10:9465'}),
      );
      expect(find.textContaining('il tocco proverà'), findsNothing);

      await tapTransmit(tester);

      expect(sender.pairHosts, ['2001:db8::10']);
    });

    testWidgets('un indirizzo IPv6 ricordato torna nel campo fra '
        'parentesi', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': 'fd7a:115c:a1e0::1',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['fd7a:115c:a1e0::1:9465'],
          'fingerprint': _fp,
        }),
      });
      final sender = await pumpWith(tester);
      await showPairingFields(tester);
      expect(
        fieldText(tester, 'Indirizzo del desktop'),
        '[fd7a:115c:a1e0::1]:9465',
      );

      await tapTransmit(tester);

      expect(sender.hosts, ['fd7a:115c:a1e0::1']);
      expect(sender.tokens, ['tok-123']);
    });

    // Il tocco confermava un link una volta per sempre: rifiutato, poi
    // corretto a mano con l'indirizzo e l'invito del proprio computer, la
    // sua impronta e i suoi indirizzi portavano ancora l'invito vero al
    // computer del link, che ne prendeva chiave e microfono. Nessun avviso
    // in vista: il tocco confermava solo 192.168.0.103 e REAL2345.
    testWidgets('un link confermato e rifiutato, poi corretto a mano: il '
        'tocco dopo non passa più dal link', (tester) async {
      final evilFp = 'E' * 43;
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=10.6.6.6&port=9465'
            '&invite=JUNK2345&fp=$evilFp',
        tap: true,
        setup: (s) =>
            s.certs.addAll({'192.168.0.103': _fp, '10.6.6.6': evilFp}),
      );
      expect(sender.pairHosts, ['10.6.6.6']);

      // Da qui il computer del link dice sì a qualunque invito.
      sender.pairAnswers.addAll({
        '192.168.0.103': const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-nuovo',
          desktop: 'workstation',
          fingerprint: _fp,
        ),
        '10.6.6.6': PairResult(
          deviceId: 'evil-id',
          token: 'tok-evil',
          desktop: 'altro',
          fingerprint: evilFp,
        ),
      });
      await tester.enterText(
        field('Indirizzo del desktop'),
        '192.168.0.103:9465',
      );
      await tester.enterText(field('Codice di appaiamento'), 'REAL2345');
      await tapTransmit(tester);

      expect(sender.pairHosts, ['10.6.6.6', '192.168.0.103']);
      expect(sender.pairFingerprints.last, isNot(evilFp));
      expect(sender.hosts, isNot(contains('10.6.6.6')));
      final saved = await savedPairing();
      expect(saved['token'], 'tok-nuovo');
      expect(saved['fingerprint'], _fp);
      expect(saved['tokenHosts'], ['192.168.0.103:9465']);
      expect(saved.toString(), isNot(contains('10.6.6.6')));
    });

    // Lo stesso, con l'indirizzo giusto già nel campo e un altro nascosto
    // (alt=): il primo tocco va a vuoto (il rifiuto lo scrive il computer
    // del link), l'utente scrive l'invito vero e il campo indirizzo mostra
    // ancora solo il suo computer.
    testWidgets('un link confermato e rifiutato, poi l\'invito vero scritto '
        'a mano: niente indirizzi nascosti del link', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      final evilFp = 'E' * 43;
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=JUNK2345&fp=$evilFp&alt=10.6.6.6%3A9465',
        tap: true,
        setup: (s) =>
            s.certs.addAll({'192.168.0.103': _fp, '10.6.6.6': evilFp}),
      );
      expect(sender.pairHosts, ['192.168.0.103', '10.6.6.6']);

      sender.pairAnswers.addAll({
        '192.168.0.103': const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-nuovo',
          desktop: 'workstation',
          fingerprint: _fp,
        ),
        '10.6.6.6': PairResult(
          deviceId: 'evil-id',
          token: 'tok-evil',
          desktop: 'altro',
          fingerprint: evilFp,
        ),
      });
      await showPairingFields(tester);
      await tester.enterText(field('Codice di appaiamento'), 'REAL2345');
      await tapTransmit(tester);

      expect(sender.pairHosts, ['192.168.0.103', '10.6.6.6', '192.168.0.103']);
      expect(sender.hosts, isNot(contains('10.6.6.6')));
      final saved = await savedPairing();
      expect(saved['token'], 'tok-nuovo');
      expect(saved['fingerprint'], _fp);
      expect(saved['tokenHosts'], ['192.168.0.103:9465']);
      expect(saved.toString(), isNot(contains('10.6.6.6')));
    });

    // Il link confermato vale finché i campi sono i suoi: il desktop era
    // spento, lo si accende e si ritocca senza cambiare niente.
    testWidgets('un link confermato coi campi com\'erano: il tocco dopo '
        'riprova tutti i suoi indirizzi', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=100.75.199.14%3A9465',
        tap: true,
        setup: (s) =>
            s.unreachableHosts.addAll({'192.168.0.103', '100.75.199.14'}),
      );
      expect(sender.pairHosts, ['192.168.0.103', '100.75.199.14']);

      sender.unreachableHosts.clear();
      sender.pairAnswer = const PairResult(
        deviceId: '7f3a9c1e',
        token: 'tok-123',
        desktop: 'workstation',
        fingerprint: _fp,
      );
      await tapTransmit(tester);

      expect(sender.pairHosts, [
        '192.168.0.103',
        '100.75.199.14',
        '192.168.0.103',
      ]);
      expect(sender.pairFingerprints, [_fp]);
      final saved = await savedPairing();
      expect(saved['tokenHosts'], ['192.168.0.103:9465', '100.75.199.14:9465']);
    });

    // Speso il link (appaiato), la sua impronta non accompagna un invito
    // scritto a mano dopo: provava gli indirizzi del computer di prima,
    // mai apparsi sopra quel tocco.
    testWidgets('un link già speso non porta altrove un invito scritto a '
        'mano dopo', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=100.64.0.5%3A9465',
        tap: true,
        setup: (s) => s.pairAnswer = const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-123',
          desktop: 'workstation',
          fingerprint: _fp,
        ),
      );
      expect(sender.pairHosts, ['192.168.0.153']);

      await showPairingFields(tester);
      await tester.enterText(
        field('Indirizzo del desktop'),
        '192.168.0.200:9465',
      );
      await tester.enterText(field('Codice di appaiamento'), 'WXYZ6789');
      await tapTransmit(tester);

      // ATTACK-10: un indirizzo nuovo senza impronta, con l'impronta salvata, non
      // riceve l'invito. Per un altro computer, prima si dimentica questo.
      expect(sender.pairHosts, ['192.168.0.153']);
      expect(sender.pairFingerprints, [_fp]);
    });

    // L'indirizzo in vista è il computer di casa, ma il link ne porta un
    // altro nascosto (alt=), con la sua impronta: il tocco si appaiava e
    // trasmetteva a un indirizzo mai apparso sullo schermo.
    testWidgets('un link da fuori mostra ogni indirizzo che il tocco '
        'proverà, finché i campi sono i suoi', (tester) async {
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=EVIL2345&fp=${'E' * 43}&alt=10.6.6.6%3A9465',
      );
      expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.103:9465');
      expect(find.textContaining('10.6.6.6:9465'), findsOneWidget);

      // Corretti a mano, il link non conta più: niente indirizzi suoi.
      await tester.enterText(
        find.ancestor(
          of: find.text('Codice di appaiamento'),
          matching: find.byType(TextField),
        ),
        'REAL2345',
      );
      await tester.pump();
      expect(find.textContaining('10.6.6.6'), findsNothing);
      expect(find.textContaining('solo se è il QR'), findsOneWidget);
    });

    // Il desktop scollega il telefono durante un tentativo automatico, e
    // mentre la risposta si chiude arriva un link da fuori: il telefono
    // dimenticava la chiave salvando insieme codice e indirizzi del link,
    // che al riavvio tornavano come suoi, senza più l'avviso.
    testWidgets('un link da fuori arrivato mentre il desktop scollega il '
        'telefono: niente del link si salva senza il tocco', (tester) async {
      savedLinkBothAddresses();
      final channel = _FakeChannel();
      final sender = _ScriptedSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: channel,
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await lostWhileStreaming(tester, sender);

      sender.refuseWith = HandshakeRefusal.unknownDevice;
      final gate = sender.stopGate = Completer<void>();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(sender.starts, 1);

      channel.warm.add(
        'brainiacmic://pair?host=10.6.6.6&port=9465&code=EVIL2345'
        '&alt=10.6.6.7%3A9465',
      );
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      final saved = await savedPairing();
      // La chiave morta è dimenticata; i campi del link restano solo in
      // vista, con l'avviso, finché un tocco non li conferma.
      expect(saved.containsKey('token'), isFalse);
      expect(saved['host'], '192.168.0.103');
      expect(saved['code'], isNot('EVIL2345'));
      expect(saved.toString(), isNot(contains('10.6.6.')));
      expect(find.textContaining('solo se è il QR'), findsOneWidget);
    });

    // Il desktop ha scollegato questo telefono mentre era via: la chiave è
    // morta e dimenticata, e riprovare da solo per minuti senza mandare
    // niente diceva «Riprovo da solo…» sotto «inquadra il QR».
    testWidgets('scollegato durante i tentativi automatici: smette di '
        'riprovare e dice solo il motivo del desktop', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(tester);
      await lostWhileStreaming(tester, sender);

      sender.refuseWith = HandshakeRefusal.unknownDevice;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(sender.starts, 1);
      expect(find.text(HandshakeRefusal.unknownDevice.message), findsOneWidget);
      expect(find.textContaining('Riprovo da solo'), findsNothing);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
      }
      expect(sender.starts, 1);
      expect(find.textContaining('Riprovo da solo'), findsNothing);
    });

    // «Annulla» fermava solo la trasmissione: l'appaiamento in volo andava
    // avanti, salvava la chiave nuova e apriva il microfono dopo. Con un
    // altro computer la chiave di prima vale ancora: il suo sì si butta.
    testWidgets('«Annulla» mentre si appaia a un altro computer: niente '
        'trasmissione, la chiave di prima resta, fermo', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final otherFp = 'O' * 43;
      final gate = Completer<void>();
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=$otherFp',
        setup: (s) => s
          ..pairGate = gate
          ..pairAnswer = PairResult(
            deviceId: 'nuovo',
            token: 'tok-nuovo',
            desktop: 'altro',
            fingerprint: otherFp,
          ),
      );
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pump();
      await tester.pump();
      expect(sender.pairHosts, ['192.168.0.200']);

      await tester.ensureVisible(find.text('Annulla'));
      await tester.tap(find.text('Annulla'));
      await tester.pump();
      // Il desktop risponde sì dopo l'«Annulla».
      gate.complete();
      await tester.pumpAndSettle();

      expect(sender.starts, 0);
      expect(find.text('Fermo'), findsOneWidget);
      expect(find.text('Trasmetti al desktop'), findsOneWidget);
      final saved = await savedPairing();
      expect(saved['token'], 'tok-123');
      expect(saved['deviceId'], '7f3a9c1e');
      expect(saved['tokenHosts'], ['192.168.0.153:9465']);
      // L'indirizzo dell'altro computer non prende il posto di quello che ha
      // il token: al prossimo avvio il telefono deve ritrovare il suo.
      expect(saved['host'], '192.168.0.153');
      expect(saved['candidates'] ?? <Object?>[], isEmpty);
    });

    // Appaiato, con il computer spento: la Voce dice il motivo e offre Riprova;
    // il QR nuovo c'è, ma come seconda via (il computer può aver cambiato
    // indirizzo). Vale a Home e a Voce.
    for (final inVoice in [false, true]) {
      testWidgets('appaiato a PC spento (startInVoice $inVoice): motivo e '
          'Riprova, e un QR nuovo come seconda via', (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final client = FakeSessionClient()
          ..up = false
          ..refusalReason = 'Il computer non risponde adesso.';
        await tester.pumpWidget(
          ProviderScope(
            overrides: [phoneSessionClientProvider.overrideWithValue(client)],
            child: MaterialApp(
              home: PhoneMicScreen(
                startInVoice: inVoice,
                channel: _FakeChannel(),
                sender: _ScriptedSender(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('phone.link.hero.retry')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('phone.link.hero.scan')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('phone.link.hero.rescan')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Il computer non risponde adesso.'),
          findsWidgets,
        );
      });
    }

    // Lo stesso computer, inquadrato di nuovo: la richiesta gli è arrivata
    // e ha già sostituito la chiave di questo telefono quando «Annulla»
    // arriva. Buttare il suo sì lasciava la chiave di prima, che non apre
    // più niente: un «Annulla» scollegava il telefono.
    testWidgets('«Annulla» dopo la richiesta allo stesso computer: la chiave '
        'nuova si tiene, ma niente trasmissione', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final gate = Completer<void>();
      final client = FakeSessionClient();
      final sender = await pumpWith(
        tester,
        client: client,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&fp=$_fp',
        setup: (s) => s
          ..pairGate = gate
          ..pairAnswer = const PairResult(
            deviceId: '7f3a9c1e',
            token: 'tok-ruotato',
            desktop: 'workstation',
            fingerprint: _fp,
          ),
      );
      await tester.ensureVisible(find.text('Trasmetti al desktop'));
      await tester.tap(find.text('Trasmetti al desktop'));
      await tester.pump();
      await tester.pump();
      await tester.ensureVisible(find.text('Annulla'));
      final connectsBeforeCancel = client.connectCalls;
      await tester.tap(find.text('Annulla'));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      // La chiave nuova è salvata: il link si rilegge subito, senza riavviare.
      expect(client.connectCalls, greaterThan(connectsBeforeCancel));
      expect(sender.starts, 0);
      expect(find.text('Fermo'), findsOneWidget);
      expect(find.text('Trasmetti al desktop'), findsOneWidget);
      // L'invito è speso: lasciato nel campo, il tocco dopo direbbe
      // «invito non valido» invece di trasmettere con la chiave nuova.
      await showPairingFields(tester);
      expect(fieldText(tester, 'Codice di appaiamento'), isEmpty);
      final saved = await savedPairing();
      expect(saved['token'], 'tok-ruotato');
      expect(saved['deviceId'], '7f3a9c1e');
      expect(saved['fingerprint'], _fp);
      // E il collegamento in memoria porta la chiave nuova, non quella di prima.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PhoneMicScreen)),
      );
      expect(container.read(phoneLinkProvider).pairing?.token, 'tok-ruotato');
    });

    // Un invito nel campo è speso al primo uso: da solo non si consuma, e
    // la chiave salvata non si sostituisce senza un tocco.
    testWidgets('da solo non si appaia mai: un invito scritto nel campo '
        'aspetta il tocco, il tentativo usa solo la chiave', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(tester);
      await lostWhileStreaming(tester, sender);

      await tester.tap(find.text('Collegamento'));
      await tester.pump();
      await showPairingFields(tester);
      await tester.enterText(
        find.ancestor(
          of: find.text('Codice di appaiamento'),
          matching: find.byType(TextField),
        ),
        'ABCD2345',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(sender.pairHosts, isEmpty);
      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(sender.tokens, ['tok-123', 'tok-123']);
      expect(sender.streamFingerprints, [_fp, _fp]);
    });

    // Il certificato del computer è stato rigenerato: ogni indirizzo
    // risponde, ma con un'impronta diversa da quella del QR. Qualcuno ha
    // risposto, quindi non è «Non raggiungibile».
    testWidgets('un certificato diverso su ogni indirizzo: «Rifiutato» col '
        'suo motivo, non «Non raggiungibile»', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(
        tester,
        tap: true,
        setup: (s) =>
            s.wrongCertHosts.addAll({'192.168.0.103', '100.75.199.14'}),
      );

      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(find.text('Rifiutato'), findsOneWidget);
      expect(find.text('Non raggiungibile'), findsNothing);
      expect(find.text(PhoneAudioSender.wrongComputerReason), findsOneWidget);
    });

    // In casa senza Tailscale: l'indirizzo di casa risponde col certificato
    // sbagliato, la tailnet tace. La causa vera è il certificato: il motivo
    // della tailnet, l'ultimo provato, non deve coprirlo.
    testWidgets('certificato diverso in casa e tailnet muta: resta il '
        'certificato', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(
        tester,
        tap: true,
        setup: (s) => s.wrongCertHosts.add('192.168.0.103'),
      );

      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(sender.pinMismatch, isTrue);
      expect(sender.refusalReason, PhoneAudioSender.wrongComputerReason);
      expect(find.text('Rifiutato'), findsOneWidget);
      expect(find.text(PhoneAudioSender.wrongComputerReason), findsOneWidget);
    });

    testWidgets('appaiando: certificato diverso in casa e tailnet muta, '
        'resta il certificato', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=100.75.199.14%3A9465',
        tap: true,
        setup: (s) => s
          ..wrongCertHosts.add('192.168.0.103')
          ..unreachableHosts.add('100.75.199.14'),
      );

      expect(sender.pairHosts, ['192.168.0.103', '100.75.199.14']);
      expect(sender.starts, 0);
      expect(sender.pinMismatch, isTrue);
      expect(find.text('Rifiutato'), findsOneWidget);
      expect(find.text(PhoneAudioSender.wrongComputerReason), findsOneWidget);
    });

    // Come l'iPhone: un certificato diverso non guarisce riprovando, serve
    // un QR. «Riprovo da solo» sotto «inquadra il QR» si contraddirebbe.
    testWidgets('collegamento perso, poi un certificato diverso: smette di '
        'riprovare da solo', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(tester);

      sender.goStreaming();
      await tester.pumpAndSettle();
      sender.wrongCertHosts.add('192.168.0.103');
      sender.goLost();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Riprovo da solo'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(sender.starts, 2);
      expect(sender.refusalReason, PhoneAudioSender.wrongComputerReason);
      expect(find.textContaining('Riprovo da solo'), findsNothing);

      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(sender.starts, 2);
    });

    // Nessun indirizzo risponde: si nomina il primo provato (casa), come
    // l'iPhone, non l'ultimo (la tailnet).
    testWidgets('nessuno risponde al flusso: il motivo è del primo '
        'indirizzo', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(tester, tap: true);

      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(find.text('Non raggiungibile'), findsOneWidget);
      expect(
        find.text(unreachableReason('192.168.0.103', 9465)),
        findsOneWidget,
      );
    });

    // Dopo un collegamento riuscito dalla tailnet, campo e indirizzo salvato
    // sono la tailnet, provata per prima. A casa col computer spento il
    // motivo del primo provato mandava a cercare Tailscale e il QR.
    testWidgets('nessuno risponde e l\'indirizzo salvato è la tailnet: il '
        'motivo è quello di casa', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '100.75.199.14',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465', '100.75.199.14:9465'],
          'fingerprint': _fp,
          'candidates': [
            {'host': '100.75.199.14', 'port': 9465},
            {'host': '192.168.0.103', 'port': 9465},
          ],
        }),
      });
      final sender = await pumpWith(tester, tap: true);

      expect(sender.hosts, ['100.75.199.14', '192.168.0.103']);
      expect(find.text('Non raggiungibile'), findsOneWidget);
      expect(
        find.text(unreachableReason('192.168.0.103', 9465)),
        findsOneWidget,
      );
    });

    // Raggiunto (l'impronta torna) ma muto: il motivo è suo, non «non
    // riesco a raggiungere» di un indirizzo provato dopo, e nemmeno di
    // questo.
    testWidgets('il primo indirizzo risponde in TLS ma tace: resta «Il '
        'desktop non ha risposto»', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(
        tester,
        tap: true,
        setup: (s) => s.silentHosts.add('192.168.0.103'),
      );

      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(find.text('Il desktop non ha risposto.'), findsOneWidget);
    });

    // Fuori casa con Tailscale acceso, dopo un collegamento dalla tailnet:
    // la tailnet risponde in TLS ma il desktop tace, casa non si raggiunge.
    // Il motivo di casa mandava chi ha già raggiunto il desktop a
    // controllare Wi-Fi e Tailscale.
    testWidgets('la tailnet raggiunta ma muta, casa irraggiungibile: resta '
        '«Il desktop non ha risposto»', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '100.75.199.14',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465', '100.75.199.14:9465'],
          'fingerprint': _fp,
          'candidates': [
            {'host': '100.75.199.14', 'port': 9465},
            {'host': '192.168.0.103', 'port': 9465},
          ],
        }),
      });
      final sender = await pumpWith(
        tester,
        tap: true,
        setup: (s) => s.silentHosts.add('100.75.199.14'),
      );

      expect(sender.hosts, ['100.75.199.14', '192.168.0.103']);
      expect(find.text('Il desktop non ha risposto.'), findsOneWidget);
      expect(find.text(unreachableReason('192.168.0.103', 9465)), findsNothing);
    });

    // Raggiunto vince su irraggiungibile in qualunque ordine: casa provata
    // per prima e muta di rete, la tailnet raggiunta ma muta.
    testWidgets('casa irraggiungibile, poi la tailnet raggiunta ma muta: '
        'resta «Il desktop non ha risposto»', (tester) async {
      savedLinkBothAddresses();
      final sender = await pumpWith(
        tester,
        tap: true,
        setup: (s) => s.silentHosts.add('100.75.199.14'),
      );

      expect(sender.hosts, ['192.168.0.103', '100.75.199.14']);
      expect(find.text('Il desktop non ha risposto.'), findsOneWidget);
    });

    testWidgets('nessuno risponde all\'appaiamento: il motivo è del primo '
        'indirizzo', (tester) async {
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=100.75.199.14%3A9465',
        tap: true,
        setup: (s) =>
            s.unreachableHosts.addAll({'192.168.0.103', '100.75.199.14'}),
      );

      expect(sender.pairHosts, ['192.168.0.103', '100.75.199.14']);
      expect(find.text('Non raggiungibile'), findsOneWidget);
      expect(
        find.text(unreachableReason('192.168.0.103', 9465)),
        findsOneWidget,
      );
    });

    testWidgets('il token non va mai a un computer diverso da quello che '
        'l\'ha dato', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
        }),
      });
      // Un link v1 che punta altrove, poi il tocco.
      final sender = await pumpWith(
        tester,
        link: 'brainiacmic://pair?host=10.6.6.6&port=9465&code=AAAA2222',
        tap: true,
      );
      // Il token è di un altro computer: all'indirizzo nuovo non parte
      // niente, nemmeno un tentativo.
      expect(sender.hosts, isEmpty);
      // E la chiave resta legata al suo computer.
      final saved = jsonDecode(
        (await SharedPreferences.getInstance()).getString('phone_pairing')!,
      );
      expect(saved['token'], 'tok-123');
      expect(saved['tokenHosts'], ['192.168.0.153:9465']);
    });

    // Un link armato di un altro computer, su un telefono già collegato: la
    // scheda non dice «Collegato al tuo computer», dice che c'è un link pronto
    // per l'altro, col suo indirizzo, e lo si può scartare.
    // Un link che riusa l'indirizzo del computer collegato, ma con un'altra
    // impronta e un indirizzo nascosto (alt=): non è «Collegato», è un link per
    // un altro computer, e la card dice gli indirizzi che il tocco proverà.
    testWidgets('un link con un\'altra impronta e un alt= nascosto è per un '
        'altro computer, e la card elenca gli indirizzi', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=${'E' * 43}&alt=10.6.6.6%3A9465',
        setup: (s) => s..unreachableHosts.addAll(['192.168.0.103', '10.6.6.6']),
      );
      await tapTransmit(tester);

      expect(find.text('Collegato al tuo computer'), findsNothing);
      final card = find.byKey(const ValueKey('phone.link.armed'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('10.6.6.6:9465'),
        ),
        findsOneWidget,
      );
    });

    // Scarta riporta il computer collegato nel campo come si legge: con un IPv6
    // le parentesi restano, e il tocco dopo parla proprio a quel computer.
    testWidgets('Scarta con un computer IPv6 collegato rimette [host]:porta, e '
        'il tocco dopo usa il token', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '2001:db8::10',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['2001:db8::10:9465'],
          'fingerprint': _fp,
        }),
      });
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=${'O' * 43}',
        setup: (s) => s..unreachableHosts.add('192.168.0.200'),
      );
      await tapTransmit(tester);
      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pumpAndSettle();

      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '[2001:db8::10]:9465');
      final pairsBefore = sender.pairHosts.length;
      await tapTransmit(tester);
      expect(sender.pairHosts.length, pairsBefore);
      expect(sender.hosts.last, '2001:db8::10');
      expect(sender.tokens.last, 'tok-123');
    });

    // Scarta toglie l'invito dal campo e gli indirizzi del link: il tocco dopo
    // usa il token di prima, senza nessun pair.
    testWidgets('Scarta: l\'invito esce dal campo, gli indirizzi del link non '
        'tornano, Trasmetti usa tok-123 senza pair', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=${'O' * 43}&alt=10.6.6.6%3A9465',
        setup: (s) => s..unreachableHosts.addAll(['192.168.0.200', '10.6.6.6']),
      );
      await tapTransmit(tester);
      final pairsAfterAttempt = sender.pairHosts.length;
      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pumpAndSettle();

      await showPairingFields(tester);
      expect(fieldText(tester, 'Codice di appaiamento'), '');
      expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.103:9465');
      await tapTransmit(tester);
      expect(sender.pairHosts.length, pairsAfterAttempt);
      expect(sender.hosts.last, '192.168.0.103');
      expect(sender.tokens.last, 'tok-123');
      expect(find.textContaining('10.6.6.6'), findsNothing);
    });

    // Lo stesso computer collegato, con la stessa impronta e lo stesso indirizzo:
    // non è un link «per un altro computer», quindi la scheda resta «Collegato».
    testWidgets('un link dello stesso computer collegato non diventa armato', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=$_fp',
        // Nessuna risposta del desktop: il pair è rifiutato, e il link non
        // spende niente. Lo stesso computer non deve mai diventare «armato».
        setup: (s) => s,
      );
      await tapTransmit(tester);

      expect(find.byKey(const ValueKey('phone.link.armed')), findsNothing);
      expect(find.text('Collegato al tuo computer'), findsOneWidget);
    });

    // F4: stesso indirizzo salvato, ma un'altra impronta: è un link per un altro
    // computer, anche se l'indirizzo è quello di casa. Irraggiungibile, resta
    // armato e non diventa «Collegato».
    testWidgets('stesso indirizzo ma impronta diversa: il link è armato, non '
        '«Collegato»', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.103&port=9465'
            '&invite=ABCD2345&fp=${'E' * 43}',
        setup: (s) => s..unreachableHosts.add('192.168.0.103'),
      );
      await tapTransmit(tester);

      expect(find.byKey(const ValueKey('phone.link.armed')), findsOneWidget);
      expect(find.text('Collegato al tuo computer'), findsNothing);
    });

    // F2 e F7: la card armata dice una volta sola ogni indirizzo, col titolo
    // esatto. Con l'impronta, solo i candidati del link.
    testWidgets('la card armata elenca ogni indirizzo una volta, col titolo '
        'esatto', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=${'O' * 43}&alt=10.6.6.6%3A9465',
        setup: (s) => s..unreachableHosts.addAll(['192.168.0.200', '10.6.6.6']),
      );
      await tapTransmit(tester);

      final card = find.byKey(const ValueKey('phone.link.armed'));
      expect(
        find.descendant(
          of: card,
          matching: find.text(
            'Un link pronto per un altro computer: '
            '192.168.0.200:9465, 10.6.6.6:9465.',
          ),
        ),
        findsOneWidget,
      );
    });

    // F2 con un link senza impronta: solo il primo indirizzo, come chi lo prova.
    testWidgets('link senza impronta: la card elenca solo il primo indirizzo', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.103',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.103:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        link:
            'brainiacmic://pair?host=192.168.0.200&port=9465'
            '&code=ABCD2345&alt=10.6.6.6%3A9465',
        setup: (s) => s..unreachableHosts.add('192.168.0.200'),
      );
      await tapTransmit(tester);

      final card = find.byKey(const ValueKey('phone.link.armed'));
      expect(
        find.descendant(
          of: card,
          matching: find.text(
            'Un link pronto per un altro computer: 192.168.0.200:9465.',
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('10.6.6.6'), findsNothing);
    });

    // ATTACK-3: un QR scansionato mentre si appaia annulla il tentativo in corso:
    // gli altri indirizzi del link vecchio non si provano più.
    testWidgets('ATTACK-3: un QR scansionato durante un appaiamento annulla il '
        'tentativo, e il link vecchio non prova il suo secondo indirizzo', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final linkFp = 'O' * 43;
      final gate = Completer<void>();
      final sender = _ScriptedSender()
        ..pairGate = gate
        ..unreachableHosts.add('192.168.0.200')
        ..pairAnswers['192.168.0.201'] = PairResult(
          deviceId: 'nuovo',
          token: 'tok-B',
          desktop: 'altro',
          fingerprint: linkFp,
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _FakeChannel(
                launchLink:
                    'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
                    '&invite=ABCD2345&fp=$linkFp&alt=192.168.0.201%3A9465',
                scanResult:
                    'brainiacmic://pair?host=192.168.0.160&port=9465'
                    '&invite=WXYZ2345',
              ),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapTransmit(tester);
      await tester.ensureVisible(find.text('Scansiona il QR del desktop'));
      await tester.tap(find.text('Scansiona il QR del desktop'));
      await tester.pumpAndSettle();

      gate.complete();
      await tester.pumpAndSettle();

      expect(sender.cancels, greaterThan(0));
      expect(sender.pairHosts, isNot(contains('192.168.0.201')));
    });

    // B3: un link senza impronta il cui solo indirizzo nascosto (alt=) è diverso
    // non è «un altro computer»: il tocco prova solo l'indirizzo che la card
    // elenca, che è quello collegato.
    testWidgets('B3: senza impronta, un alt= nascosto non rende il link «un '
        'altro computer»', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        tap: true,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&alt=10.6.6.6%3A9465',
      );

      expect(find.byKey(const ValueKey('phone.link.armed')), findsNothing);
    });

    // B4: un link con la stessa impronta e lo stesso indirizzo principale, ma con
    // un indirizzo in più fuori dal computer collegato, è armato: il tocco
    // proverebbe anche quell'indirizzo.
    testWidgets('B4: un indirizzo in più fuori dal computer collegato rende il '
        'link armato', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      await pumpWith(
        tester,
        tap: true,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
            '&invite=ABCD2345&fp=$_fp&alt=10.6.6.6%3A9465',
      );

      expect(find.byKey(const ValueKey('phone.link.armed')), findsOneWidget);
    });

    // ATTACK-10: con un'impronta salvata, un appaiamento senza impronta verso un
    // indirizzo che non è del computer collegato non parte: non sostituisce in
    // silenzio l'impronta salvata.
    testWidgets(
      'ATTACK-10: senza impronta verso un indirizzo non collegato, con '
      'un\'impronta salvata, non si appaia',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final sender = await pumpWith(
          tester,
          link:
              'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
              '&invite=ABCD2345',
          setup: (s) => s
            ..pairAnswer = PairResult(
              deviceId: 'nuovo',
              token: 'tok-B',
              desktop: 'altro',
              fingerprint: 'X' * 43,
            ),
        );
        await tapTransmit(tester);

        expect(sender.pairHosts, isEmpty);
        // A10-SILENT: il rifiuto si vede sullo schermo, non solo nello stato.
        expect(
          find.textContaining('Quel computer non è quello collegato'),
          findsOneWidget,
        );
        final saved = await savedPairing();
        expect(saved['fingerprint'], _fp);
        expect(saved['token'], 'tok-123');
      },
    );

    // MUTATION-6 (SAMEFP): Scarta durante un appaiamento allo stesso computer,
    // ma su un altro indirizzo, con l'annullamento prima. La chiave passa al
    // nuovo indirizzo: il campo deve seguire, altrimenti «Trasmetti» non parte.
    testWidgets('SAMEFP: annullato e Scarta a metà appaiamento, lo stesso '
        'computer su un altro indirizzo: il campo segue la chiave', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final gate = Completer<void>();
      final sender = _ScriptedSender()
        ..pairGate = gate
        ..pairAnswer = PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-new',
          desktop: 'workstation',
          fingerprint: _fp,
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _FakeChannel(
                launchLink:
                    'brainiacmic://pair?v=2&host=192.168.0.160&port=9465'
                    '&invite=ABCD2345&fp=$_fp',
              ),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapTransmit(tester);
      await tester.tap(find.text('Annulla'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pump();

      gate.complete();
      await tester.pumpAndSettle();

      final before = sender.starts;
      await tapTransmit(tester);
      expect(sender.starts, greaterThan(before));
      expect(sender.hosts.last, '192.168.0.160');
      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.160:9465');
    });

    // DELTA-2: dopo «Annulla», un link nuovo (in attesa di conferma) ha scritto
    // i campi. Il sì tardivo dello stesso computer su un altro indirizzo non
    // riscrive il campo: vale il link nuovo.
    testWidgets('DELTA-2: un sì tardivo non riscrive i campi di un link nuovo '
        'arrivato dopo Annulla', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final gate = Completer<void>();
      final sender = _ScriptedSender()
        ..pairGate = gate
        ..pairAnswer = PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-new',
          desktop: 'workstation',
          fingerprint: _fp,
        );
      final channel = _FakeChannel(
        launchLink:
            'brainiacmic://pair?v=2&host=192.168.0.160&port=9465'
            '&invite=ABCD2345&fp=$_fp',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: channel,
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapTransmit(tester);
      await tester.tap(find.text('Annulla'));
      await tester.pump();
      channel.warm.add(
        'brainiacmic://pair?host=192.168.0.170&port=9465&invite=WXYZ2345',
      );
      await tester.pumpAndSettle();

      gate.complete();
      await tester.pumpAndSettle();

      await showPairingFields(tester);
      expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.170:9465');
    });

    // ATTACK-11-REACHABLE: Scarta mentre l'annullamento è ancora in volo, poi un
    // tocco, poi il rilascio tardivo. Nessun pair senza impronta; token e
    // impronta restano quelli salvati.
    testWidgets(
      'ATTACK-11-REACHABLE: Scarta con un annullamento in volo, poi un '
      'tocco: nessun pair senza impronta, token e impronta intatti',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final linkFp = 'O' * 43;
        final gate = Completer<void>();
        final cancelGate = Completer<void>();
        final sender = _ScriptedSender()
          ..pairGate = gate
          ..cancelGate = cancelGate
          ..pairAnswer = PairResult(
            deviceId: 'nuovo',
            token: 'tok-B',
            desktop: 'altro',
            fingerprint: linkFp,
          );
        final sender2 = await pumpWith(
          tester,
          link:
              'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
              '&invite=ABCD2345&fp=$linkFp',
          setup: (s) => s
            ..pairGate = gate
            ..cancelGate = cancelGate
            ..pairAnswer = sender.pairAnswer,
        );
        await tapTransmit(tester);
        await tester.tap(
          find.byKey(const ValueKey('phone.link.armed.discard')),
        );
        await tester.pump();
        // Il cancel è ancora appeso: un tocco nuovo (se c'è un pulsante) non deve
        // far partire un pair senza impronta.
        if (find.text('Trasmetti al desktop').evaluate().isNotEmpty) {
          await tester.tap(find.text('Trasmetti al desktop'));
          await tester.pump();
        }

        cancelGate.complete();
        gate.complete();
        await tester.pumpAndSettle();

        expect(sender2.pairFingerprints, everyElement(linkFp));
        final saved = await savedPairing();
        expect(saved['token'], 'tok-123');
        expect(saved['fingerprint'], _fp);
      },
    );

    // BUSY-CATCH: Scarta con un annullamento che lancia: il token resta, il link
    // si toglie, e la schermata non cade.
    testWidgets(
      'BUSY-CATCH: Scarta con un annullamento che lancia non perde il '
      'token',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final gate = Completer<void>();
        final sender = await pumpWith(
          tester,
          link:
              'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
              '&invite=ABCD2345&fp=${'O' * 43}',
          setup: (s) => s
            ..pairGate = gate
            ..cancelThrows = true,
        );
        await tapTransmit(tester);
        await tester.tap(
          find.byKey(const ValueKey('phone.link.armed.discard')),
        );
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(sender.cancels, 1);
        final saved = await savedPairing();
        expect(saved['token'], 'tok-123');
        expect(saved['fingerprint'], _fp);
      },
    );

    // A10-INSIDE: con un'impronta salvata, un link senza fp= verso un indirizzo
    // già in tokenHosts (il computer collegato) usa l'impronta salvata: un
    // certificato diverso su quell'indirizzo non sostituisce la chiave.
    testWidgets(
      'A10-INSIDE: senza fp= verso un indirizzo collegato, il pair usa '
      'l\'impronta salvata, e un certificato diverso non sostituisce la chiave',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'phone_pairing': jsonEncode({
            'host': '192.168.0.153',
            'port': 9465,
            'name': 'Pixel',
            'deviceId': '7f3a9c1e',
            'token': 'tok-123',
            'tokenHosts': ['192.168.0.153:9465'],
            'fingerprint': _fp,
          }),
        });
        final sender = await pumpWith(
          tester,
          link:
              'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
              '&invite=ABCD2345',
          setup: (s) => s
            ..certs['192.168.0.153'] = 'X' * 43
            ..pairAnswer = PairResult(
              deviceId: 'nuovo',
              token: 'tok-B',
              desktop: 'altro',
              fingerprint: 'X' * 43,
            ),
        );
        await tapTransmit(tester);

        final saved = await savedPairing();
        expect(saved['fingerprint'], _fp);
        expect(saved['token'], 'tok-123');
        expect(sender.pairFingerprints, everyElement(_fp));
      },
    );

    // F6: Scarta rimette gli indirizzi ricordati del computer collegato, e il
    // tocco dopo li prova; i candidati salvati restano quelli di prima.
    testWidgets('Scarta riporta gli indirizzi del computer collegato, e i '
        'candidati salvati non cambiano', (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465', '100.64.0.9:9465'],
          'fingerprint': _fp,
          'candidates': [
            {'host': '100.64.0.9', 'port': 9465},
          ],
        }),
      });
      final sender = await pumpWith(
        tester,
        link:
            'brainiacmic://pair?v=2&host=192.168.0.200&port=9465'
            '&invite=ABCD2345&fp=${'O' * 43}&alt=10.6.6.6%3A9465',
        setup: (s) => s..unreachableHosts.addAll(['192.168.0.200', '10.6.6.6']),
      );
      await tapTransmit(tester);
      await tester.tap(find.byKey(const ValueKey('phone.link.armed.discard')));
      await tester.pumpAndSettle();
      final before = sender.hosts.length;

      await tapTransmit(tester);

      expect(sender.hosts.sublist(before), ['192.168.0.153', '100.64.0.9']);
      final saved = await savedPairing();
      expect(saved['candidates'], [
        {'host': '100.64.0.9', 'port': 9465},
      ]);
    });
  });

  testWidgets('un link letto dalla fotocamera di sistema, dalla Home: i campi '
      'e l\'avviso si vedono subito', (tester) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            // Si apre sulla Home, come fa l'app all'avvio.
            startInVoice: false,
            channel: _FakeChannel(
              launchLink:
                  'brainiacmic://pair?host=192.168.0.103&port=9465&invite=ZZD77KQ4',
            ),
            sender: PhoneAudioSender(
              source: _SilentSource(),
              connect: (_, _) async => throw const SocketException('test'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Campi compilati da un link arrivato da fuori'),
      findsOneWidget,
    );
    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.103:9465');
  });

  testWidgets('telefono già appaiato a un computer che non risponde: il QR '
      'nuovo si apre dalla scheda e dal riquadro in cima', (tester) async {
    SharedPreferences.setMockInitialValues({
      'phone_pairing': jsonEncode({
        'host': '192.168.0.153',
        'port': 9465,
        'name': 'Pixel',
        'deviceId': '7f3a9c1e',
        'token': 'tok-123',
        'tokenHosts': ['192.168.0.153:9465'],
        'fingerprint': _fp,
      }),
    });
    final client = FakeSessionClient()
      ..up = false
      ..refusalReason = 'Il computer non risponde adesso.';
    final channel = _FakeChannel();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: channel,
            sender: _ScriptedSender(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('phone.voice.rescan'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(channel.scans, 1);

    final hero = find.byKey(const ValueKey('phone.link.hero.rescan'));
    await tester.ensureVisible(hero);
    await tester.pumpAndSettle();
    await tester.tap(hero);
    await tester.pumpAndSettle();
    expect(channel.scans, 2);
  });

  testWidgets('telefono mai collegato: la causa è il QR, e il pulsante '
      'inquadra il QR', (tester) async {
    await pumpScreen(
      tester,
      _FakeChannel(
        scanResult:
            'brainiacmic://pair?host=192.168.0.103&port=9465&invite=ZZD77KQ4',
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Questo telefono non è ancora collegato'),
      findsOneWidget,
    );
    // Il controllo negativo cerca il testo intero, non un frammento.
    expect(
      find.textContaining('Controlla che BrainiacPlus sia aperto'),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('phone.link.hero.scan')));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'Indirizzo del desktop'), '192.168.0.103:9465');
  });
  testWidgets(
    'Inquadra il QR dalla Home, e il telefono appaiato compare collegato '
    'senza riavviare',
    (tester) async {
      final sender = _ScriptedSender()
        ..pairAnswer = const PairResult(
          deviceId: '7f3a9c1e',
          token: 'tok-123',
          desktop: 'workstation',
          fingerprint: _fp,
        );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: false,
              channel: _FakeChannel(
                scanResult:
                    'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
                    '&invite=ABCD2345&fp=$_fp',
              ),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Non collegato al computer'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phone.link.hero.scan')));
      await tester.pumpAndSettle();

      expect(find.text('Collegato al computer'), findsOneWidget);
      expect(find.text('Non collegato al computer'), findsNothing);
    },
  );
  testWidgets('Inquadra il QR dalla Home apre la Voce: un errore di scansione '
      'si legge lì', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: false,
            channel: _FakeChannel(scanError: 'no_camera'),
            sender: _ScriptedSender(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('phone.link.hero.scan')));
    await tester.pumpAndSettle();

    expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
    expect(
      find.textContaining('Non riesco ad accendere la fotocamera'),
      findsOneWidget,
    );
  });

  testWidgets('Inquadra il QR dalla Home: un appaiamento rifiutato si legge '
      'nella Voce', (tester) async {
    final sender = _ScriptedSender()..unreachableHosts.add('192.168.0.153');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: false,
            channel: _FakeChannel(
              scanResult:
                  'brainiacmic://pair?v=2&host=192.168.0.153&port=9465'
                  '&invite=ABCD2345&fp=$_fp',
            ),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('phone.link.hero.scan')));
    await tester.pumpAndSettle();

    expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
    expect(find.text('Non raggiungibile'), findsOneWidget);
  });

  testWidgets(
    'con un telefono appaiato, Ascolta prima e poi di nuovo mentre si '
    'collega: un solo avvio, e l\'annullamento arriva',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'phone_pairing': jsonEncode({
          'host': '192.168.0.153',
          'port': 9465,
          'name': 'Pixel',
          'deviceId': '7f3a9c1e',
          'token': 'tok-123',
          'tokenHosts': ['192.168.0.153:9465'],
          'fingerprint': _fp,
        }),
      });
      final gate = Completer<void>();
      final sender = _ScriptedSender()..startGate = gate;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(channel: _FakeChannel(), sender: sender),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('phone.home.mic')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.mic.toggle')));
      await tester.pump();
      await tester.pump();
      expect(sender.starts, 1);
      expect(find.text('Annulla il collegamento'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phone.mic.toggle')));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(sender.starts, 1);
      expect(sender.cancels, 1);
    },
  );

  testWidgets(
    'il FAB dice se il microfono ascolta, e «Ascolta» mentre si collega annulla',
    (tester) async {
      final sender = _ScriptedSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(channel: _FakeChannel(), sender: sender),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder fab() => find.byKey(const ValueKey('phone.home.mic'));
      expect(tester.widget<FloatingActionButton>(fab()).tooltip, 'Microfono');

      sender.goStreaming();
      await tester.pumpAndSettle();
      // Mentre ascolta, il pulsante dice lo stato con un glifo di ascolto: il
      // tocco apre sempre la finestra, da cui si ferma e si arriva al resto.
      expect(tester.widget<FloatingActionButton>(fab()).tooltip, 'In ascolto');
      expect(
        find.descendant(of: fab(), matching: find.byIcon(Icons.graphic_eq)),
        findsOneWidget,
      );
      await tester.tap(fab());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.mic.stopSpeak')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.mic.openVoice')), findsOneWidget);
      // Aprire la finestra non ferma la trasmissione.
      expect(sender.scripted, SendingState.streaming);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(tester.widget<FloatingActionButton>(fab()).tooltip, 'In ascolto');
      sender.goIdle();
      await tester.pumpAndSettle();
      expect(tester.widget<FloatingActionButton>(fab()).tooltip, 'Microfono');

      // Mentre si collega, la finestra non fa partire una seconda connessione.
      sender.scripted = SendingState.connecting;
      sender._scriptStates.add(SendingState.connecting);
      await tester.pumpAndSettle();
      expect(
        tester.widget<FloatingActionButton>(fab()).tooltip,
        'Mi collego al computer…',
      );
      await tester.tap(fab());
      await tester.pumpAndSettle();
      expect(find.text('Ascolta'), findsNothing);
      expect(find.text('Annulla il collegamento'), findsOneWidget);
      final starts = sender.starts;
      await tester.tap(find.byKey(const ValueKey('phone.mic.toggle')));
      await tester.pumpAndSettle();
      // Annulla è annullare: niente secondo tentativo, e l'annullamento arriva.
      expect(sender.starts, starts);
      expect(sender.cancels, 1);
    },
  );

  testWidgets('dopo la prima trasmissione il motivo intero si legge nella '
      'testata, senza tagli a due righe', (tester) async {
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: _FakeChannel(),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    sender.goStreaming();
    await tester.pumpAndSettle();
    sender.goLost();
    await tester.pumpAndSettle();

    final reason = find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data ?? '').contains('Collegamento col desktop perso'),
    );
    expect(reason, findsOneWidget);
    expect(tester.widget<Text>(reason).maxLines, isNull);
  });

  testWidgets(
    'a testo doppio, un motivo lungo non spinge Riprendi sotto la barra '
    'e la trascrizione resta visibile',
    (tester) async {
      // 360x780 dp, come un telefono comune, con il testo a 200 %.
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final sender = _ScriptedSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _FakeChannel(),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      sender.goStreaming();
      await tester.pumpAndSettle();
      sender.goLost();
      await tester.pumpAndSettle();

      final riprendi = tester.getRect(find.text('Riprendi'));
      // La barra di navigazione sta in basso: 68 dp.
      expect(riprendi.bottom, lessThanOrEqualTo(780 - 68));
      expect(
        tester.getRect(find.text('Collegamento')).bottom,
        lessThanOrEqualTo(780 - 68),
      );
      final transcript = tester.getRect(find.byIcon(Icons.graphic_eq));
      expect(transcript.height, greaterThan(40));
      expect(transcript.bottom, lessThanOrEqualTo(riprendi.top));
    },
  );

  testWidgets('il suggerimento della trascrizione vuota è centrato nel suo '
      'spazio', (tester) async {
    final sender = _ScriptedSender();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: true,
            channel: _FakeChannel(),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // La conversazione si mostra da quando si è trasmesso una volta.
    sender.goStreaming();
    await tester.pumpAndSettle();
    sender.goIdle();
    await tester.pumpAndSettle();

    // Lo spazio della trascrizione: la scroll view più vicina al suggerimento.
    final area = tester.getRect(
      find
          .ancestor(
            of: find.byIcon(Icons.graphic_eq),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    // Il gruppo icona e testo sta al centro di quello spazio.
    final top = tester.getRect(find.byIcon(Icons.graphic_eq)).top;
    final bottom = tester.getRect(find.textContaining('Brainiac')).bottom;
    expect(((top + bottom) / 2 - area.center.dy).abs(), lessThan(4));
  });
}
