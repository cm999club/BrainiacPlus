import 'dart:async';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';

/// Un computer finto: risponde per metodo, spinge eventi a mano.
class FakeSessionClient extends PhoneSessionClient {
  FakeSessionClient() : super();

  final calls = <(String, Map<String, Object?>)>[];
  final handlers =
      <String, Future<Map<String, Object?>> Function(Map<String, Object?>)>{};
  final _fakeEvents = StreamController<PhoneEvent>.broadcast();
  final _fakeConnected = StreamController<bool>.broadcast();
  final _fakeProgress = StreamController<LinkProgress>.broadcast();
  var up = true;
  var connectCalls = 0;
  var disconnects = 0;

  @override
  Future<void> disconnect() async {
    disconnects++;
  }

  @override
  bool get isConnected => up;
  @override
  Stream<PhoneEvent> get events => _fakeEvents.stream;
  @override
  Stream<bool> get connected => _fakeConnected.stream;
  @override
  Stream<LinkProgress> get progress => _fakeProgress.stream;

  /// La strada della sessione aperta, quando il test la vuole dire.
  LinkRoute? route;
  @override
  LinkRoute? get connectedRoute => up ? route : null;

  void report(LinkProgress p) => _fakeProgress.add(p);

  @override
  Future<bool> connect({
    required String host,
    required int port,
    List<({String host, int port})> alternates = const [],
    required String deviceId,
    required String token,
    required String? fingerprint,
  }) async {
    connectCalls++;
    return up;
  }

  @override
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> params = const {},
    Duration? timeout,
  ]) async {
    calls.add((method, params));
    if (!up) {
      throw const PhoneApiException(
        'offline',
        'Il computer non è raggiungibile.',
      );
    }
    final h = handlers[method];
    if (h == null) throw PhoneApiException('unknownMethod', method);
    return h(params);
  }

  void push(String event, Map<String, Object?> data) =>
      _fakeEvents.add((event: event, data: data));

  void setUp(bool value) {
    up = value;
    _fakeConnected.add(value);
  }

  @override
  Future<void> close() async {}
}

class FakeStore extends PhonePairingStore {
  FakeStore(this.pairing);
  SavedPairing? pairing;
  @override
  Future<SavedPairing?> load() async => pairing;
}
