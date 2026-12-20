import '../../features/settings/settings_paths.dart';

/// The audio format this desktop accepts, and the only one it accepts.
///
/// Not a preference: the voice detector reads frames of 20 ms assuming this
/// rate, and whisper is fed the result. At 44.1 kHz stereo the detector sees
/// noise and the transcription comes back empty — a failure that looks like
/// "the microphone doesn't work" and is really a format nobody checked.
const requiredSampleRate = 16000;
const requiredChannels = 1;
const requiredFormat = 's16le';

/// Why a device was refused. A closed vocabulary rather than free text: the
/// phone shows this to a person who has to fix something.
enum HandshakeRefusal {
  /// No device that can still connect is linked on the desktop (a legacy
  /// row does not count), and no invite is on screen.
  notPaired,

  /// A v1 code was sent. Since 2026-11-22 none is accepted, not even the
  /// right code of a legacy row.
  wrongCode,

  /// The audio format does not match what the pipeline needs.
  wrongFormat,

  /// The handshake was not readable at all.
  malformed,

  /// Someone is already streaming.
  alreadyStreaming,

  /// The invite from the QR is wrong, expired or already used.
  inviteInvalid,

  /// The device is not (or no longer) linked to this desktop.
  unknownDevice,

  /// The device is fine, but the desktop is not listening through phones
  /// right now — said instead of a connection refused, so the person
  /// holding the phone knows the fix is on the computer.
  notListening,

  /// The device already has as many data sessions open as it may, or the
  /// desktop has as many in all as it will carry.
  sessionLimit;

  String get message => switch (this) {
    HandshakeRefusal.notPaired =>
      'Nessun dispositivo appaiato su questo desktop. Genera un codice '
          'nelle impostazioni e inseriscilo qui.',
    HandshakeRefusal.wrongCode => 'Codice di appaiamento non valido.',
    HandshakeRefusal.wrongFormat =>
      'Formato audio non accettato: servono $requiredSampleRate Hz, '
          '$requiredChannels canale, $requiredFormat.',
    HandshakeRefusal.malformed => 'Handshake non leggibile.',
    HandshakeRefusal.alreadyStreaming =>
      'Un altro dispositivo sta già trasmettendo.',
    HandshakeRefusal.inviteInvalid =>
      'Invito scaduto o già usato: sul computer genera un nuovo QR e '
          'inquadralo di nuovo.',
    HandshakeRefusal.unknownDevice =>
      'Questo telefono è stato scollegato dal computer: collegalo di nuovo '
          'inquadrando il QR.',
    HandshakeRefusal.notListening =>
      'Il computer non sta ascoltando dal telefono: in $kSettingsDevices '
          'accendi l\'orecchio e scegli «telefono».',
    HandshakeRefusal.sessionLimit =>
      'Troppe sessioni aperte con il computer: chiudi l\'app sugli altri '
          'telefoni e riprova.',
  };

  /// What goes back on the socket: [message] for the person, the name for
  /// the phone's code (a phone told `unknownDevice` forgets its token).
  Map<String, Object?> get reply => {
    'ok': false,
    'refusal': name,
    'reason': message,
  };

  static HandshakeRefusal? byName(String? name) {
    for (final r in values) {
      if (r.name == name) return r;
    }
    return null;
  }
}
