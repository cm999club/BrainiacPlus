import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Se internet funziona, come lo sa il sistema operativo: l'app non chiede
/// niente a nessun server. I nomi sono quelli del canale coi runner
/// (`linux/runner/network_state.h`) e del campo `internet` di `status.get`.
enum InternetStatus {
  /// Il sistema non lo dice (o non ancora): non si mostra niente.
  unknown,

  /// Il sistema ha controllato: internet risponde.
  online,

  /// C'è una rete, e il sistema non controlla oltre (macOS, o un Linux senza
  /// il controllo di NetworkManager).
  connected,

  /// C'è una rete ma internet non risponde: il router senza linea, un
  /// albergo che chiede l'accesso.
  limited,

  /// Nessuna rete.
  offline;

  static InternetStatus parse(Object? raw) => switch (raw) {
    'online' => online,
    'connected' => connected,
    'limited' => limited,
    'offline' => offline,
    _ => unknown,
  };

  /// Verde.
  bool get works => this == online || this == connected;

  /// Rosso.
  bool get fails => this == limited || this == offline;
}

/// Quanto deve durare una caduta per dirla: un passaggio da un Wi-Fi
/// all'altro non è «Senza rete».
const kInternetDropAfter = Duration(seconds: 1);

/// Il canale col runner. Null nei test, che non ne hanno uno e non hanno
/// sempre un binding: chi prova lo stato lo rimette.
final internetChannelProvider = Provider<MethodChannel?>(
  (ref) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? null
      : InternetStatusNotifier.runnerChannel,
);

/// Lo stato di internet di questo computer, dal runner (`start` risponde
/// com'è adesso, `changed` porta i cambi). Senza un runner che risponde resta
/// [InternetStatus.unknown].
final internetStatusProvider =
    NotifierProvider<InternetStatusNotifier, InternetStatus>(
      InternetStatusNotifier.new,
    );

class InternetStatusNotifier extends Notifier<InternetStatus> {
  static const runnerChannel = MethodChannel('brainiac/network_state');

  Timer? _drop;

  @override
  InternetStatus build() {
    final channel = ref.watch(internetChannelProvider);
    if (channel == null) return InternetStatus.unknown;
    var alive = true;
    ref.onDispose(() {
      alive = false;
      _drop?.cancel();
      channel.setMethodCallHandler(null);
    });
    channel.setMethodCallHandler((call) async {
      if (alive && call.method == 'changed') {
        _take(InternetStatus.parse(call.arguments));
      }
    });
    unawaited(() async {
      try {
        final now = await channel.invokeMethod<Object?>('start');
        if (alive) _take(InternetStatus.parse(now));
      } on MissingPluginException {
        // Android, un test, un runner di prima: nessuno lo sa dire.
      } on PlatformException {
        // Come sopra: meglio nessun pallino di uno inventato.
      }
    }());
    return InternetStatus.unknown;
  }

  void _take(InternetStatus next) {
    _drop?.cancel();
    _drop = null;
    if (next.fails && state.works) {
      _drop = Timer(kInternetDropAfter, () => state = next);
    } else {
      state = next;
    }
  }
}
