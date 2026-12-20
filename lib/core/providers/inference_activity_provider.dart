import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/context_window_service.dart';
import '../services/inference_activity.dart';

/// The process-wide inference meter (D1). A `Provider`, never a
/// `ChangeNotifierProvider`: that one would dispose the process singleton
/// with the scope. Leaves `ref.watch` it only to get the instance (it never
/// changes, so nothing subscribes) and listen with `ValueListenableBuilder`.
/// Tests override it with a fresh `InferenceActivity`.
final inferenceActivityProvider = Provider<InferenceActivity>(
  (_) => InferenceActivity.instance,
);

/// Asks a server its context window (D13): `/slots`, then `/props`, then
/// the preset. One instance for the process keeps the ten-minute cache per
/// url; tests override it with a fake fetcher.
final contextWindowServiceProvider = Provider<ContextWindowService>(
  (_) => ContextWindowService(),
);

/// The window of the server at that base url, for the card's context fill
/// («12k / 65k»). Keyed by the url of the run's call; `autoDispose`, so a
/// card that goes away lets it go and the next one reads the cache.
final contextWindowProvider = FutureProvider.autoDispose
    .family<ContextWindow?, String>(
      (ref, url) => ref.watch(contextWindowServiceProvider).windowFor(url),
    );
