import 'dart:async';

import 'package:brainiac_plus/features/phone/android_mic_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMic implements MicChannel {
  _FakeMic({
    this.granted = true,
    this.grantOnRequest = true,
    this.startSucceeds = true,
  });

  bool granted;
  final bool grantOnRequest;
  final bool startSucceeds;

  var requests = 0;
  var starts = 0;
  var stops = 0;

  final _frames = StreamController<List<int>>.broadcast();
  void emit(List<int> f) => _frames.add(f);

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<bool> requestPermission() async {
    requests++;
    granted = grantOnRequest;
    return grantOnRequest;
  }

  @override
  Future<bool> start() async {
    starts++;
    return startSucceeds;
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Stream<List<int>> get frames => _frames.stream;
}

void main() {
  test('con il permesso già dato non chiede niente', () async {
    // Una richiesta di permesso quando non serve insegna a premere «nega».
    final mic = _FakeMic();
    final source = AndroidMicSource(channel: mic);

    expect(await source.open(), isTrue);
    expect(mic.requests, 0);
    expect(mic.starts, 1);
  });

  test('senza permesso lo chiede una volta e poi parte', () async {
    final mic = _FakeMic(granted: false);
    final source = AndroidMicSource(channel: mic);

    expect(await source.open(), isTrue);
    expect(mic.requests, 1);
    expect(mic.starts, 1);
  });

  test('permesso negato: risposta dichiarata, non un crash', () async {
    // È una risposta che la persona ha dato, e la schermata deve poterla
    // spiegare invece di mostrare un pulsante che non fa niente.
    final mic = _FakeMic(granted: false, grantOnRequest: false);
    final source = AndroidMicSource(channel: mic);

    expect(await source.open(), isFalse);
    expect(source.lastFailure, MicOpenFailure.permissionDenied);
    expect(mic.starts, 0, reason: 'non prova nemmeno a registrare');
  });

  test('permesso dato ma dispositivo che rifiuta: motivo diverso', () async {
    // Due cause molto diverse, due messaggi diversi: «hai negato» e «il
    // microfono non si apre» non si risolvono allo stesso modo.
    final mic = _FakeMic(startSucceeds: false);
    final source = AndroidMicSource(channel: mic);

    expect(await source.open(), isFalse);
    expect(source.lastFailure, MicOpenFailure.deviceRefused);
  });

  test('aprire due volte non riapre niente', () async {
    final mic = _FakeMic();
    final source = AndroidMicSource(channel: mic);

    await source.open();
    await source.open();

    expect(mic.starts, 1);
  });

  test('chiudere ferma la registrazione', () async {
    final mic = _FakeMic();
    final source = AndroidMicSource(channel: mic);

    await source.open();
    await source.close();

    expect(mic.stops, 1);
    expect(source.isOpen, isFalse);
  });

  test('i frame passano così come arrivano', () async {
    final mic = _FakeMic();
    final source = AndroidMicSource(channel: mic);
    final got = <List<int>>[];
    source.frames.listen(got.add);

    await source.open();
    mic.emit([1, 2, 3, 4]);
    await Future<void>.delayed(Duration.zero);

    expect(got.single, [1, 2, 3, 4]);
  });

  group('il motivo del no dice cosa fare', () {
    test('permesso negato rimanda alle impostazioni di sistema', () async {
      final source = AndroidMicSource(
        channel: _FakeMic(granted: false, grantOnRequest: false),
      );
      expect(await source.open(), isFalse);
      expect(micOpenFailureReason(source), contains('Autorizzazioni'));
    });

    test('microfono occupato dice di chiudere l\'altra app', () async {
      final source = AndroidMicSource(channel: _FakeMic(startSucceeds: false));
      expect(await source.open(), isFalse);
      expect(micOpenFailureReason(source), contains('occupato'));
    });
  });
}
