import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Core's hands: mouse, keyboard and windows of the desktop, held by
/// the GNOME extension (hands.js) inside the shell — on Wayland only the
/// shell may move the pointer and press keys without a portal asking (spec
/// 2026-12-16-core-companion-design).
///
/// The way there is the runner (`brainiac/hands`): it calls the extension
/// with the app's own bus connection, and the extension answers only the
/// owner of the app's bus name. One request: one JSON object in, one out.
abstract class Hands {
  /// Runs [op] with [args]; the extension's answer, or a [HandsError].
  Future<Map<String, Object?>> call(String op, [Map<String, Object?>? args]);

  /// Refuse for a while: Super+Esc or «Ferma» on the Core.
  void pause();

  bool get paused;
}

class HandsError implements Exception {
  final String message;
  const HandsError(this.message);
  @override
  String toString() => message;
}

/// After «Ferma» the hands refuse this long, whatever the model asks.
const kHandsPause = Duration(seconds: 10);

class HandsClient implements Hands {
  HandsClient({MethodChannel? channel, DateTime Function()? now})
    : _channel = channel ?? const MethodChannel(channelName),
      _now = now ?? DateTime.now;

  static const channelName = 'brainiac/hands';

  /// The runner's one method: `do`, JSON text in and out.
  static const method = 'do';

  /// Which button of an approval was pressed on the Core. The runner carries
  /// it only to the desktop's shell itself: whoever else holds the
  /// extension's name gets nothing (linux/runner/shell_panel.cc).
  static const verdictMethod = 'verdict';

  final MethodChannel _channel;
  final DateTime Function() _now;
  DateTime? _pausedUntil;

  @override
  bool get paused {
    final until = _pausedUntil;
    return until != null && _now().isBefore(until);
  }

  @override
  void pause() {
    _pausedUntil = _now().add(kHandsPause);
    // Let go of anything held down (a drag, a modifier): best effort.
    unawaited(
      _channel
          .invokeMethod<String>(method, jsonEncode({'op': 'release'}))
          .catchError((_) => null),
    );
  }

  @override
  Future<Map<String, Object?>> call(
    String op, [
    Map<String, Object?>? args,
  ]) async {
    if (paused) {
      throw const HandsError(
        'Stopped by the user (Super+Esc or «Ferma» on the Core): the hands '
        'refuse for a few seconds. Do not retry; tell the user.',
      );
    }
    final String? raw;
    try {
      raw = await _channel.invokeMethod<String>(
        method,
        jsonEncode({'op': op, ...?args}),
      );
    } on MissingPluginException {
      throw const HandsError(
        'This build of the app cannot reach the desktop (no hands channel).',
      );
    } on PlatformException catch (e) {
      throw HandsError(_why(e.code, e.message));
    }
    if (raw == null) throw const HandsError('No answer from the desktop.');
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const HandsError('The desktop answered something unreadable.');
    }
    if (decoded is! Map) {
      throw const HandsError('The desktop answered something unreadable.');
    }
    final answer = decoded.cast<String, Object?>();
    final error = answer['error'];
    if (error is String && error.isNotEmpty) throw HandsError(error);
    return answer;
  }

  /// What the person pressed for [request], once; null when nothing was.
  /// Works also while the hands are stopped: it moves nothing.
  Future<Map<String, Object?>?> verdict(String request) async {
    try {
      final raw = await _channel.invokeMethod<String>(
        verdictMethod,
        jsonEncode({'op': 'verdict', 'request': request}),
      );
      final decoded = raw == null ? null : jsonDecode(raw);
      return decoded is Map && decoded['error'] == null
          ? decoded.cast<String, Object?>()
          : null;
    } on Exception {
      return null;
    }
  }

  static String _why(String code, String? message) => switch (code) {
    'absent' =>
      'The BrainiacPlus GNOME extension is not running: the user installs '
          'it from Impostazioni → Sistema → Estensioni and logs in again.',
    _ => message ?? code,
  };
}

/// Asks the desktop what was pressed on the Core ([HandsClient.verdict]).
final coreVerdictReaderProvider =
    Provider<Future<Map<String, Object?>?> Function(String request)>(
      (ref) => HandsClient().verdict,
    );

final handsClientProvider = Provider<Hands>((ref) => HandsClient());
