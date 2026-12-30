import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../browser/chrome_profiles.dart';
import '../browser/everyday_link.dart';

/// Il Chrome della persona, per chi lo apre o lo mostra. Nei test, finto.
final everydayLinkProvider = Provider<EverydayLink>(
  (_) => const EverydayLink(),
);

/// I profili di Chrome su questo computer. Nei test, finti.
final chromeProfilesProvider = Provider<ChromeProfiles>(
  (_) => const ChromeProfiles(),
);

/// Ogni quanto si riguarda il collegamento mentre è sullo schermo; null = una
/// volta sola (nei test).
final chromeLinkPollProvider = Provider<Duration?>(
  (_) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? null
      : const Duration(seconds: 2),
);

/// Com'è il collegamento con Chrome, tenuto aggiornato finché qualcuno lo
/// guarda: la persona accende il debug remoto in Chrome, e qui diventa verde
/// da solo.
final chromeLinkStateProvider = StreamProvider.autoDispose
    .family<ChromeLinkState, ChromeFlavor>((ref, flavor) {
      final link = ref.watch(everydayLinkProvider);
      final every = ref.watch(chromeLinkPollProvider);
      final out = StreamController<ChromeLinkState>();
      Timer? next;
      Future<void> look() async {
        final state = await link.state(flavor);
        if (out.isClosed) return;
        out.add(state);
        if (every != null) next = Timer(every, look);
      }

      ref.onDispose(() {
        next?.cancel();
        out.close();
      });
      unawaited(look());
      return out.stream.distinct();
    });
