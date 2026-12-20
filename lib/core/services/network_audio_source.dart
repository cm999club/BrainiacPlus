import 'dart:async';

import 'audio_source.dart';
import 'device_link/device_link_server.dart';

/// A microphone that lives on another device.
///
/// The socket, the handshake and every reason to refuse belong to
/// [DeviceLinkServer], which outlives the ear: pairing must work with the
/// ear off, and a phone talking to an ear that is off must be told so. This
/// class is only the ear's end of it — opening it means «accept audio from
/// linked phones now», closing it means «stop, and hang up on whoever is
/// talking».
class NetworkAudioSource implements AudioSource {
  final DeviceLinkServer server;

  NetworkAudioSource({required this.server});

  @override
  Stream<List<int>> get frames => server.frames;

  /// Open = the port is up AND this ear is accepting audio from it. The
  /// port alone (kept up for pairing) is not a listening microphone.
  @override
  bool get isOpen => server.isOpen && server.acceptingAudio;

  @override
  String get label => server.label;

  Stream<String?> get clientChanges => server.clientChanges;

  /// True while a device is actually sending audio, as opposed to the port
  /// merely being open. The indicator needs the difference.
  bool get isStreaming => server.isStreaming;

  int? get boundPort => server.boundPort;

  List<String> get boundAddresses => server.boundAddresses;

  @override
  Future<bool> open() async {
    // Senza un dispositivo che possa collegarsi (una riga legacy non lo è)
    // il server non apre: niente consenso, niente orecchio sulla rete.
    if (!await server.open()) return false;
    server.acceptingAudio = true;
    return true;
  }

  void sendEvent(Map<String, Object?> event) => server.sendEvent(event);

  @override
  Future<void> close() async {
    // La porta resta del server (serve ad appaiare e a dire «non sto
    // ascoltando»); qui si smette di accettare audio e si chiude il flusso
    // in corso.
    server.acceptingAudio = false;
  }
}
