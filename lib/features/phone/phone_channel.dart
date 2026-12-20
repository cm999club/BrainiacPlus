import 'package:flutter/services.dart';

/// What the Android shell knows and Flutter does not: the deep link that
/// launched the app, and what this phone is called.
///
/// An interface for the same reason as `MicChannel`: the interesting logic —
/// when to apply a link, what to do with the name — lives in the screen and
/// deserves tests that run without a device.
abstract class PhoneChannel {
  /// The pairing link the app was launched with, once. Null when the app was
  /// opened normally.
  Future<String?> takeLink();

  /// The phone's model name ("Pixel 8"), or null off-device.
  Future<String?> deviceName();

  /// Links arriving while the app is already open (QR scanned with the app
  /// warm in background).
  Stream<String> get links;

  /// Opens the system-provided QR scanner (Play Services) and returns the
  /// raw scanned value — null if the user backs out. Throws when the
  /// scanner is unavailable on this phone.
  Future<String?> scanQr();

  /// Reads [text] aloud with the Android system TTS — the phone's own voice
  /// for the Core's replies. Completes when the sentence has been spoken,
  /// interrupted, or could not be spoken at all. Best-effort: senza motore
  /// TTS non succede niente, e la risposta resta comunque scritta.
  Future<void> speak(String text);

  /// Stops any speech in progress.
  Future<void> stopSpeak();

  /// Keeps the screen awake while the phone is serving as a microphone —
  /// uno schermo che si spegne a metà frase chiude la conversazione senza
  /// dirlo. Best-effort.
  Future<void> keepScreenOn(bool on);
}

class PlatformPhoneChannel implements PhoneChannel {
  static const _methods = MethodChannel('brainiac/phone');
  static const _events = EventChannel('brainiac/phone/links');

  const PlatformPhoneChannel();

  @override
  Future<String?> takeLink() => _methods.invokeMethod<String>('takeLink');

  @override
  Future<String?> deviceName() => _methods.invokeMethod<String>('deviceName');

  @override
  Stream<String> get links => _events
      .receiveBroadcastStream()
      .map((event) => event?.toString() ?? '')
      .where((link) => link.isNotEmpty);

  @override
  Future<String?> scanQr() => _methods.invokeMethod<String>('scanQr');

  @override
  Future<void> speak(String text) =>
      _methods.invokeMethod<void>('speak', {'text': text});

  @override
  Future<void> stopSpeak() => _methods.invokeMethod<void>('stopSpeak');

  @override
  Future<void> keepScreenOn(bool on) =>
      _methods.invokeMethod<void>('keepScreenOn', {'on': on});
}
