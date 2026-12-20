import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/services/audio_source.dart';

/// The platform side of the phone's microphone.
///
/// An interface rather than direct channel calls so the permission dance and
/// the state machine around it can be tested without an Android device — the
/// part most likely to be wrong is the sequence, not the channel.
abstract class MicChannel {
  Future<bool> hasPermission();

  /// Shows the system dialog. Returns what the user answered.
  Future<bool> requestPermission();

  Future<bool> start();
  Future<void> stop();

  /// Raw PCM frames, 16 kHz mono 16-bit.
  Stream<List<int>> get frames;
}

/// Talks to MicStreamer.kt.
class PlatformMicChannel implements MicChannel {
  static const _methods = MethodChannel('brainiac/mic');
  static const _events = EventChannel('brainiac/mic/frames');

  const PlatformMicChannel();

  @override
  Future<bool> hasPermission() async =>
      await _methods.invokeMethod<bool>('hasPermission') ?? false;

  @override
  Future<bool> requestPermission() async =>
      await _methods.invokeMethod<bool>('requestPermission') ?? false;

  @override
  Future<bool> start() async =>
      await _methods.invokeMethod<bool>('start') ?? false;

  @override
  Future<void> stop() => _methods.invokeMethod<void>('stop');

  @override
  Stream<List<int>> get frames => _events
      .receiveBroadcastStream()
      .map((event) => event is List<int> ? event : const <int>[])
      .where((frame) => frame.isNotEmpty);
}

/// Why the phone's microphone could not be opened.
///
/// A refused permission is not a failure to report as a crash: it is an
/// answer the person gave, and the screen has to say what it means rather
/// than showing a button that silently does nothing.
enum MicOpenFailure { permissionDenied, deviceRefused }

/// The phone's own microphone, as an [AudioSource].
///
/// Implementing the same interface as the desktop recorder is not tidiness
/// for its own sake: it means the phone could one day run the whole listening
/// pipeline locally without any of it being rewritten.
class AndroidMicSource implements AudioSource {
  final MicChannel channel;

  AndroidMicSource({MicChannel? channel})
    : channel = channel ?? const PlatformMicChannel();

  bool _open = false;

  /// Set when [open] returns false, so the caller can say which of the two
  /// very different reasons it was.
  MicOpenFailure? lastFailure;

  @override
  Stream<List<int>> get frames => channel.frames;

  @override
  bool get isOpen => _open;

  @override
  String get label => 'microfono del telefono';

  @override
  Future<bool> open() async {
    if (_open) return true;
    lastFailure = null;

    // Asked only when it is actually needed, and only once: a permission
    // dialog at startup, before the user has asked for anything, is the kind
    // of prompt people learn to dismiss without reading.
    if (!await channel.hasPermission()) {
      if (!await channel.requestPermission()) {
        lastFailure = MicOpenFailure.permissionDenied;
        return false;
      }
    }

    if (!await channel.start()) {
      lastFailure = MicOpenFailure.deviceRefused;
      return false;
    }
    _open = true;
    return true;
  }

  @override
  Future<void> close() async {
    _open = false;
    await channel.stop();
  }
}
