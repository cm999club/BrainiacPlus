import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/services/device_link/tls_support.dart';

/// Un telefono già appaiato con la v2: id e token come li dà [pair].
final _paired = LinkedDevice(
  id: 'dev-genna',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'p' * 43,
  pairedAt: DateTime(2026, 8, 28),
);

/// Stands in for the phone's microphone.
class _FakeMicSource implements AudioSource {
  final _frames = StreamController<List<int>>.broadcast();
  bool _open = false;
  var closed = 0;
  final bool refuses;

  _FakeMicSource({this.refuses = false});

  void emit(List<int> f) => _frames.add(f);
  Future<void> endOnItsOwn() => _frames.close();

  @override
  Stream<List<int>> get frames => _frames.stream;
  @override
  bool get isOpen => _open;
  @override
  String get label => 'microfono finto';
  @override
  Future<bool> open() async => refuses ? false : (_open = true);
  @override
  Future<void> close() async {
    _open = false;
    closed++;
  }
}

/// A microphone whose permission dialog stays open until the test says so.
/// Un microfono che lancia all'apertura, come il servizio in primo piano
/// negato quando l'app è in background.
class _ThrowingMicSource extends _FakeMicSource {
  @override
  Future<bool> open() async => throw StateError('servizio non permesso');
}

class _SlowMicSource extends _FakeMicSource {
  final asked = Completer<void>();
  final grant = Completer<bool>();

  @override
  Future<bool> open() async {
    asked.complete();
    final ok = await grant.future;
    if (ok) _open = true;
    return ok;
  }
}

/// A microphone whose first close waits until the test says so: the
/// platform round trip of MicStreamer.stop, held open.
class _SlowCloseMicSource extends _FakeMicSource {
  final closing = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> close() async {
    if (!closing.isCompleted) {
      closing.complete();
      await release.future;
    }
    await super.close();
  }
}

/// A microphone whose permission dialog stays open until the test says so,
/// and whose first close after the dialog waits too: start() closing the
/// microphone it just opened, because the socket fell meanwhile.
class _SlowOpenThenCloseMicSource extends _SlowMicSource {
  final closingAfterOpen = Completer<void>();
  final releaseClose = Completer<void>();
  var _answered = false;

  @override
  Future<bool> open() async {
    final ok = await super.open();
    _answered = true;
    return ok;
  }

  @override
  Future<void> close() async {
    if (_answered && !closingAfterOpen.isCompleted) {
      closingAfterOpen.complete();
      await releaseClose.future;
    }
    await super.close();
  }
}

void main() {
  late LinkIdentity tls;
  setUpAll(() async => tls = await testLinkIdentity());

  late DeviceLinkServer server;
  late NetworkAudioSource desktop;
  late _FakeMicSource mic;
  late PhoneAudioSender phone;
  late List<LinkedDevice> devices;
  PairingInvite? invite;

  /// Runs while the desktop saves a new key, before it answers.
  Future<void> Function()? whileSaving;

  setUp(() async {
    devices = [_paired];
    invite = null;
    whileSaving = null;
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => invite,
      onPaired: (d) async {
        await whileSaving?.call();
        devices = [...devices.where((x) => x.id != d.id), d];
        invite = null;
      },
      desktopName: 'workstation',
      security: tls.context(),
      port: 0,
    );
    desktop = NetworkAudioSource(server: server);
    await desktop.open();
    mic = _FakeMicSource();
    phone = PhoneAudioSender(source: mic);
  });

  tearDown(() async {
    await phone.dispose();
    await server.dispose();
  });

  Future<bool> connect({String? token}) => phone.start(
    host: '127.0.0.1',
    fingerprint: tls.fingerprint,
    port: desktop.boundPort!,
    deviceId: _paired.id,
    token: token ?? _paired.token,
    deviceName: 'telefono di Genna',
  );

  test('il telefono parla al desktop e i byte arrivano davvero', () async {
    // La prova che il PRD chiede: le due estremità costruite separatamente
    // si parlano, senza telefono e senza rete di casa.
    final received = <List<int>>[];
    desktop.frames.listen(received.add);

    expect(await connect(), isTrue);
    expect(phone.state, SendingState.streaming);

    mic.emit([1, 2, 3, 4]);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(received.single, [1, 2, 3, 4]);
    expect(desktop.label, 'telefono di Genna');
  });

  test(
    'token sbagliato: rifiutato, e il motivo è quello del desktop',
    () async {
      // Il messaggio non viene reinventato dal telefono: il desktop sa cosa
      // non va e l'ha già scritto per una persona.
      expect(await connect(token: 'z' * 43), isFalse);
      expect(phone.state, SendingState.refused);
      expect(phone.refusalReason, HandshakeRefusal.unknownDevice.message);
      // The desktop answered: other addresses of the same computer would
      // only hide this reason behind «non raggiungibile».
      expect(phone.desktopAnswered, isTrue);
    },
  );

  test('il microfono si apre solo dopo il sì del desktop', () async {
    // Chiedere il permesso e poi essere rifiutati sarebbe un dialogo per
    // niente.
    expect(await connect(token: 'z' * 43), isFalse);
    expect(mic.isOpen, isFalse);
  });

  test(
    'microfono che non si apre: connessione chiusa e motivo chiaro',
    () async {
      final refusing = _FakeMicSource(refuses: true);
      final sender = PhoneAudioSender(source: refusing);

      final ok = await sender.start(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        deviceId: _paired.id,
        token: _paired.token,
        deviceName: 'telefono',
      );

      expect(ok, isFalse);
      expect(sender.refusalReason, contains('microfono'));
      await sender.dispose();
    },
  );

  test('microfono che lancia invece di rispondere: è un rifiuto con un motivo, '
      'non un\'eccezione', () async {
    final throwing = _ThrowingMicSource();
    final sender = PhoneAudioSender(source: throwing);

    final ok = await sender.start(
      host: '127.0.0.1',
      fingerprint: tls.fingerprint,
      port: desktop.boundPort!,
      deviceId: _paired.id,
      token: _paired.token,
      deviceName: 'telefono',
    );

    expect(ok, isFalse);
    expect(sender.state, SendingState.refused);
    expect(sender.refusalReason, contains('microfono'));
    await sender.dispose();
  });

  test('un desktop irraggiungibile è un rifiuto, non un\'eccezione', () async {
    final sender = PhoneAudioSender(source: _FakeMicSource());

    // Porta chiusa: nessuno risponde.
    final ok = await sender.start(
      host: '127.0.0.1',
      fingerprint: tls.fingerprint,
      port: 1,
      deviceId: _paired.id,
      token: _paired.token,
      deviceName: 'telefono',
    );

    expect(ok, isFalse);
    expect(sender.state, SendingState.refused);
    expect(sender.refusalReason, contains('raggiungere'));
    await sender.dispose();
  });

  test('il desktop che sparisce a trasmissione avviata è un collegamento '
      'perso, detto come tale — non un «fermo» qualsiasi', () async {
    expect(await connect(), isTrue);
    await desktop.close();
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(phone.state, SendingState.refused);
    expect(phone.refusalReason, PhoneAudioSender.lostLinkReason);
    expect(mic.isOpen, isFalse);
  });

  test('il microfono che si interrompe da solo lo dice', () async {
    expect(await connect(), isTrue);
    await mic.endOnItsOwn();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(phone.state, SendingState.refused);
    expect(phone.refusalReason, PhoneAudioSender.micLostReason);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(desktop.isStreaming, isFalse);
  });

  test(
    'annullare un tentativo appeso lo chiude subito, senza rifiuto',
    () async {
      final sender = PhoneAudioSender(
        source: mic,
        connect: (_, _) => Completer<WebSocket>().future, // non risponde mai
        connectTimeout: const Duration(seconds: 30),
      );
      addTearDown(sender.dispose);
      final watch = Stopwatch()..start();
      final starting = sender.start(
        host: '192.0.2.1',
        port: 9465,
        deviceId: _paired.id,
        token: _paired.token,
        deviceName: 'telefono',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sender.cancel();

      expect(await starting, isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(sender.state, SendingState.idle);
      expect(sender.refusalReason, isNull);
      expect(mic.isOpen, isFalse);
    },
  );

  test(
    'annullare un appaiamento appeso lo chiude subito, senza rifiuto',
    () async {
      final sender = PhoneAudioSender(
        source: mic,
        connect: (_, _) => Completer<WebSocket>().future, // non risponde mai
        connectTimeout: const Duration(seconds: 30),
      );
      addTearDown(sender.dispose);
      final watch = Stopwatch()..start();
      final pairing = sender.pair(
        host: '192.0.2.1',
        port: 9465,
        invite: 'WXYZ6789',
        deviceName: 'Pixel 8',
        fingerprint: tls.fingerprint,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sender.cancel();

      expect(await pairing, isNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(sender.state, SendingState.idle);
      expect(sender.refusalReason, isNull);
    },
  );

  test('Stop premuto dall\'utente resta un fermo, senza motivo', () async {
    expect(await connect(), isTrue);
    await phone.stop();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(phone.state, SendingState.idle);
    expect(phone.refusalReason, isNull);
  });

  // Il desktop chiude mentre l'utente preme «Ferma»: la perdita stava
  // ancora chiudendo il microfono (un giro sul canale di piattaforma), e
  // finita dopo diceva «collegamento perso». Lo schermo allora riprovava
  // da solo e riapriva il microfono, con nessuno a toccare il telefono.
  test('«Ferma» premuto mentre un collegamento perso si chiude resta un '
      'fermo: niente «collegamento perso» dopo', () async {
    final slowMic = _SlowCloseMicSource();
    final sender = PhoneAudioSender(source: slowMic);
    addTearDown(sender.dispose);
    expect(
      await sender.start(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        deviceId: _paired.id,
        token: _paired.token,
        deviceName: 'telefono',
      ),
      isTrue,
    );
    final after = <SendingState>[];
    sender.states.listen(after.add);

    await desktop.close();
    await slowMic.closing.future; // la perdita sta chiudendo il microfono
    await sender.stop(); // «Ferma»
    after.clear();
    slowMic.release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(sender.state, SendingState.idle);
    expect(sender.refusalReason, isNull);
    expect(after, isNot(contains(SendingState.refused)));
  });

  test('«Ferma» premuto mentre il microfono interrotto si chiude resta un '
      'fermo, senza il motivo del microfono', () async {
    final slowMic = _SlowCloseMicSource();
    final sender = PhoneAudioSender(source: slowMic);
    addTearDown(sender.dispose);
    expect(
      await sender.start(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        deviceId: _paired.id,
        token: _paired.token,
        deviceName: 'telefono',
      ),
      isTrue,
    );
    final after = <SendingState>[];
    sender.states.listen(after.add);

    await slowMic.endOnItsOwn();
    await slowMic.closing.future;
    await sender.stop();
    after.clear();
    slowMic.release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(sender.state, SendingState.idle);
    expect(sender.refusalReason, isNull);
    expect(after, isNot(contains(SendingState.refused)));
  });

  test('il socket che cade mentre si apre il microfono non lascia il '
      'microfono acceso verso il nulla', () async {
    final slowMic = _SlowMicSource();
    final sender = PhoneAudioSender(source: slowMic);
    addTearDown(sender.dispose);
    final starting = sender.start(
      host: '127.0.0.1',
      fingerprint: tls.fingerprint,
      port: desktop.boundPort!,
      deviceId: _paired.id,
      token: _paired.token,
      deviceName: 'telefono',
    );
    await slowMic.asked.future; // permission dialog is «open»
    await desktop.close();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    slowMic.grant.complete(true);

    expect(await starting, isFalse);
    expect(sender.state, SendingState.refused);
    expect(slowMic.isOpen, isFalse);
  });

  // Il desktop cade mentre il dialogo del permesso è aperto, e start()
  // richiude il microfono appena aperto: «Annulla» premuto in quel momento
  // tornava «collegamento perso», lo schermo riprovava da solo e riapriva
  // il microfono verso il desktop, con nessuno a toccare il telefono.
  test('«Annulla» premuto mentre start() richiude il microfono dopo un '
      'collegamento caduto resta un annullo', () async {
    final slowMic = _SlowOpenThenCloseMicSource();
    final sender = PhoneAudioSender(source: slowMic);
    addTearDown(sender.dispose);
    final starting = sender.start(
      host: '127.0.0.1',
      fingerprint: tls.fingerprint,
      port: desktop.boundPort!,
      deviceId: _paired.id,
      token: _paired.token,
      deviceName: 'telefono',
    );
    await slowMic.asked.future; // permission dialog is «open»
    await desktop.close();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    slowMic.grant.complete(true);
    await slowMic.closingAfterOpen.future;

    final after = <SendingState>[];
    sender.states.listen(after.add);
    final cancelling = sender.cancel(); // «Annulla»
    slowMic.releaseClose.complete();

    expect(await starting, isFalse);
    await cancelling;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(sender.state, SendingState.idle);
    expect(sender.refusalReason, isNull);
    expect(after, isNot(contains(SendingState.refused)));
    expect(slowMic.isOpen, isFalse);
  });

  test(
    'mentre il telefono legge la risposta non inoltra la propria voce',
    () async {
      var now = DateTime(2026, 9, 27, 12);
      final sender = PhoneAudioSender(source: mic, now: () => now);
      addTearDown(sender.dispose);
      final received = <List<int>>[];
      desktop.frames.listen(received.add);
      expect(
        await sender.start(
          host: '127.0.0.1',
          fingerprint: tls.fingerprint,
          port: desktop.boundPort!,
          deviceId: _paired.id,
          token: _paired.token,
          deviceName: 'telefono',
        ),
        isTrue,
      );

      Future<void> say(List<int> frame) async {
        mic.emit(frame);
        await Future<void>.delayed(Duration.zero);
      }

      sender.muteFor(const Duration(seconds: 3));
      await say([1]);
      now = now.add(const Duration(seconds: 2));
      await say([2]);
      now = now.add(const Duration(seconds: 2));
      await say([3]);
      sender.muteFor(const Duration(seconds: 10));
      sender.muteFor(Duration.zero); // speaker switched off
      await say([4]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(received, [
        [3],
        [4],
      ]);
    },
  );

  test('la stima della lettura cresce col testo e ha un tetto', () {
    expect(
      estimatePhoneSpeech('Sì.') < estimatePhoneSpeech('Una frase lunga ' * 5),
      isTrue,
    );
    expect(estimatePhoneSpeech('x' * 100000), const Duration(seconds: 90));
  });

  test('fermarsi chiude microfono e connessione', () async {
    await connect();
    await phone.stop();

    expect(mic.closed, greaterThan(0));
    expect(phone.state, SendingState.idle);

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(desktop.isStreaming, isFalse);
  });

  test(
    'un desktop che non risponde al TCP è un rifiuto, non un\'attesa',
    () async {
      // Visto al primo collaudo reale: IP raggiungibile ma porta filtrata →
      // WebSocket.connect resta appeso per minuti e la schermata su
      // «Mi collego…». Il timeout deve coprire anche la connessione, non solo
      // l'handshake.
      final sender = PhoneAudioSender(
        source: mic,
        connect: (_, _) => Completer<WebSocket>().future, // non risponde mai
        connectTimeout: const Duration(milliseconds: 150),
      );

      final ok = await sender.start(
        host: '192.0.2.1',
        port: 9465,
        deviceId: _paired.id,
        token: _paired.token,
        deviceName: 'telefono',
      );

      expect(ok, isFalse);
      expect(sender.state, SendingState.refused);
      expect(sender.refusalReason, contains('raggiungere'));
      expect(sender.desktopAnswered, isFalse);
      await sender.dispose();
    },
  );

  test('gli eventi del Core tornano indietro sullo stesso socket', () async {
    // La metà di ritorno della wave 4: heard/reply/state dal desktop al
    // telefono, sulla stessa connessione dell'audio.
    final received = <Map<String, dynamic>>[];
    phone.events.listen(received.add);

    expect(await connect(), isTrue);
    desktop.sendEvent({'type': 'heard', 'text': 'che ore sono'});
    desktop.sendEvent({'type': 'reply', 'text': 'Sono le tre.'});
    desktop.sendEvent({'type': 'state', 'value': 'answering'});
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(received, hasLength(3));
    expect(received[0]['text'], 'che ore sono');
    expect(received[1]['type'], 'reply');
    expect(received[2]['value'], 'answering');
  });

  test('sendEvent senza telefono collegato è un no-op, non un errore', () {
    expect(() => desktop.sendEvent({'type': 'state'}), returnsNormally);
  });

  test('gli stati sono osservabili mentre succedono', () async {
    final seen = <SendingState>[];
    phone.states.listen(seen.add);

    await connect();
    await Future<void>.delayed(Duration.zero);

    expect(
      seen,
      containsAllInOrder([SendingState.connecting, SendingState.streaming]),
    );
  });

  group('v2: invito, poi token', () {
    setUp(() {
      invite = PairingInvite(
        code: 'WXYZ6789',
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      );
    });

    test('l\'invito diventa un token, e col token si trasmette', () async {
      final result = await phone.pair(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        invite: 'wxyz-6789',
        deviceName: 'Pixel 8',
      );
      expect(result, isNotNull);
      expect(result!.desktop, 'workstation');
      expect(result.token, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(devices.last.platform, DevicePlatform.android);

      final received = <List<int>>[];
      desktop.frames.listen(received.add);
      final ok = await phone.start(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        deviceId: result.deviceId,
        token: result.token,
        deviceName: 'Pixel 8',
      );
      expect(ok, isTrue);
      mic.emit([5, 6]);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(received.single, [5, 6]);
      expect(desktop.label, 'Pixel 8');
    });

    // La richiesta è arrivata: quando «Annulla» arriva il desktop ha già
    // salvato la chiave nuova (e, per un telefono che conosce, buttato la
    // vecchia). Buttare la sua risposta lasciava il telefono con una chiave
    // che il desktop non riconosce più.
    test('annullato dopo che la richiesta è partita: il sì del desktop '
        'torna lo stesso, senza stato né motivo', () async {
      final saving = Completer<void>();
      final release = Completer<void>();
      whileSaving = () {
        saving.complete();
        return release.future;
      };
      final pairing = phone.pair(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        invite: 'WXYZ6789',
        deviceName: 'Pixel 8',
      );
      await saving.future;
      await phone.cancel();
      release.complete();

      final result = await pairing;
      expect(result?.token, devices.last.token);
      expect(result?.fingerprint, tls.fingerprint);
      expect(phone.state, SendingState.idle);
      expect(phone.refusalReason, isNull);
    });

    test('invito già usato: null, col motivo e il nome del rifiuto', () async {
      await phone.pair(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        invite: 'WXYZ6789',
        deviceName: 'Pixel 8',
      );
      final again = await phone.pair(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        invite: 'WXYZ6789',
        deviceName: 'iPad',
      );
      expect(again, isNull);
      expect(phone.refusal, HandshakeRefusal.inviteInvalid);
      expect(phone.refusalReason, HandshakeRefusal.inviteInvalid.message);
      expect(phone.desktopAnswered, isTrue);
    });

    test('token di un telefono scollegato: unknownDevice', () async {
      final ok = await phone.start(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: desktop.boundPort!,
        deviceId: 'deadbeef',
        token: 'x' * 43,
        deviceName: 'Pixel 8',
      );
      expect(ok, isFalse);
      expect(phone.refusal, HandshakeRefusal.unknownDevice);
    });

    test(
      'orecchio spento sul desktop: notListening, non «irraggiungibile»',
      () async {
        await desktop.close();
        final ok = await phone.start(
          host: '127.0.0.1',
          fingerprint: tls.fingerprint,
          port: server.boundPort!,
          deviceId: _paired.id,
          token: _paired.token,
          deviceName: 'telefono di Genna',
        );
        expect(ok, isFalse);
        expect(phone.refusal, HandshakeRefusal.notListening);
      },
    );

    test('desktop spento: irraggiungibile, col cosa fare', () async {
      final port = server.boundPort!;
      await server.close();
      final result = await phone.pair(
        host: '127.0.0.1',
        fingerprint: tls.fingerprint,
        port: port,
        invite: 'WXYZ6789',
        deviceName: 'Pixel 8',
      );
      expect(result, isNull);
      expect(phone.refusalReason, contains('BrainiacPlus sia aperto'));
      expect(phone.desktopAnswered, isFalse);
    });

    test('un certificato diverso da quello del QR: niente collegamento, '
        'e il motivo giusto', () async {
      final result = await phone.pair(
        host: '127.0.0.1',
        port: desktop.boundPort!,
        invite: 'WXYZ6789',
        deviceName: 'Pixel 8',
        fingerprint: 'A' * 43,
      );
      expect(result, isNull);
      expect(phone.pinMismatch, isTrue);
      expect(phone.refusalReason, PhoneAudioSender.wrongComputerReason);
      // L'invito non è stato speso: nessun messaggio è partito.
      expect(devices, hasLength(1));
    });

    test(
      'appaiato a mano (senza impronta): l\'impronta vista si fissa',
      () async {
        final result = await phone.pair(
          host: '127.0.0.1',
          port: desktop.boundPort!,
          invite: 'WXYZ6789',
          deviceName: 'Pixel 8',
        );
        expect(result!.fingerprint, tls.fingerprint);
      },
    );

    // Un telefono di prima della v2, con l'impronta ma senza token: niente
    // parte, né codice né token, e il motivo dice di ricollegarlo col QR.
    test(
      'senza token, anche con impronta: ricollega, e niente parte',
      () async {
        final received = <String>[];
        server.clientChanges.listen((n) => received.add('$n'));
        expect(
          await phone.start(
            host: '127.0.0.1',
            fingerprint: tls.fingerprint,
            port: desktop.boundPort!,
            deviceName: 'Pixel',
          ),
          isFalse,
        );
        expect(phone.refusalReason, PhoneAudioSender.relinkReason);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(received, isEmpty);
      },
    );

    test('senza impronta un flusso non parte: né token né codice a un '
        'certificato qualsiasi', () async {
      final received = <String>[];
      server.clientChanges.listen((n) => received.add('$n'));
      for (final attempt in [
        () => phone.start(
          host: '127.0.0.1',
          port: desktop.boundPort!,
          deviceId: 'legacy',
          token: 'ABCD2345',
          deviceName: 'Pixel',
        ),
        () => phone.start(
          host: '127.0.0.1',
          port: desktop.boundPort!,
          deviceId: _paired.id,
          token: _paired.token,
          deviceName: 'Pixel',
        ),
      ]) {
        expect(await attempt(), isFalse);
        expect(phone.refusalReason, PhoneAudioSender.relinkReason);
        // Detto qui, non dal desktop: niente altri indirizzi da provare.
        expect(phone.desktopAnswered, isTrue);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(received, isEmpty);
    });
  });

  // Il telefono sulla Wi-Fi di casa senza Tailscale si collega dall'indirizzo
  // di casa del QR: il motivo non deve più dire che Tailscale serve anche in
  // casa, e quello di casa deve dire cosa serve fuori.
  group('unreachableReason', () {
    test('tailnet: Tailscale fuori casa, la Wi-Fi in casa', () {
      expect(
        unreachableReason('100.75.199.14', 9465),
        'Non riesco a raggiungere 100.75.199.14:9465, l\'indirizzo Tailscale '
        'del computer. Fuori casa questo telefono deve avere Tailscale '
        'acceso, con lo stesso account del computer. In casa basta la stessa '
        'Wi-Fi: se non si collega, inquadra di nuovo il QR. Sul computer '
        'BrainiacPlus deve essere aperto, e nell\'app Tailscale il computer '
        'deve risultare «Connected»: se dice che la chiave è scaduta, '
        'rinnovala da login.tailscale.com/admin/machines (⋯ → Disable key '
        'expiry).',
      );
    });

    test(
      'rete di casa: app aperta e stessa Wi-Fi, QR nuovo per fuori casa',
      () {
        expect(
          unreachableReason('192.168.0.103', 9465),
          'Non riesco a raggiungere 192.168.0.103:9465. Controlla che '
          'BrainiacPlus sia aperto sul computer e che telefono e computer '
          'siano sulla stessa Wi-Fi. Per collegarti anche fuori casa, '
          'inquadra un QR nuovo dal computer aggiornato.',
        );
      },
    );
  });

  // Ogni tentativo riscrive il motivo: dopo un giro di indirizzi senza
  // risposta restava quello dell'ultimo. Il giro si chiude con un motivo
  // solo, come l'iPhone.
  group('settleUnanswered', () {
    test('un certificato diverso visto su un indirizzo vince su «non '
        'raggiungibile» dell\'ultimo', () {
      final sender = PhoneAudioSender(source: _FakeMicSource())
        ..refusalReason = unreachableReason('100.75.199.14', 9465);
      sender.settleUnanswered(
        unansweredReason: PhoneAudioSender.wrongComputerReason,
        sawWrongComputer: true,
      );
      expect(sender.pinMismatch, isTrue);
      expect(sender.refusalReason, PhoneAudioSender.wrongComputerReason);
      expect(sender.desktopAnswered, isFalse);
    });

    test('nessuno ha risposto: resta il motivo scelto dal giro', () {
      final sender = PhoneAudioSender(source: _FakeMicSource())
        ..pinMismatch = true
        ..refusalReason = unreachableReason('100.75.199.14', 9465);
      sender.settleUnanswered(
        unansweredReason: unreachableReason('192.168.0.103', 9465),
        sawWrongComputer: false,
      );
      expect(sender.pinMismatch, isFalse);
      expect(sender.refusalReason, unreachableReason('192.168.0.103', 9465));
    });
  });
}
