import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_params/rejection.dart';
import '../../../core/services/local_ai_presets.dart';

/// The parameter groups the transport gave up because a backend refused the
/// request, newest last: what the profile and «Avanzato» show, so a refusal
/// is never silent (spec 2026-10-20-model-params, «Rifiuti»).
///
/// Fed by every LLM client (`llmClientForAgentProvider`), whoever made the
/// call. In memory only: a refusal is about this session's backends, and the
/// transport forgets it with the session too.
class ParamsRejectedNotifier extends Notifier<List<ParamRejection>> {
  /// How many of the one-request refusals (a mute 400) are kept: «what did
  /// it just give up» needs the last few, and a list that grows would be a
  /// log nobody reads.
  ///
  /// The cap is theirs alone. A refusal the backend named is a standing
  /// omission in the transport — the group stays out until «Riprova» — so it
  /// is the one thing this list must never lose: it is also how «Riprova»
  /// finds what to forget. It cannot grow either: a named group is left out,
  /// so it is named once per `(url, model)` and group.
  static const int keep = 20;

  @override
  List<ParamRejection> build() => const [];

  void record(ParamRejection rejection) {
    // Two requests refused at once report the same thing twice.
    if (rejection.remembered && state.any((r) => _same(r, rejection))) return;
    final next = [...state, rejection];
    var excess = next.where((r) => !r.remembered).length - keep;
    state = excess <= 0
        ? next
        : [
            for (final r in next)
              if (r.remembered || excess-- <= 0) r,
          ];
  }

  static bool _same(ParamRejection a, ParamRejection b) =>
      a.remembered == b.remembered &&
      a.url == b.url &&
      a.model == b.model &&
      a.groups.length == b.groups.length &&
      a.groups.containsAll(b.groups) &&
      a.keys.length == b.keys.length &&
      a.keys.containsAll(b.keys);

  /// «Riprova i parametri rifiutati» forgets them in the transport; the list
  /// is then a stale account of what is no longer true.
  void clear() => state = const [];

  /// Forgets the refusals of [engine] and keeps the others': each engine's
  /// «Riprova» is its own.
  void clearFor(LocalAiBackend engine) => state = [
    for (final r in state)
      if (LocalAiPresets.backendForUrl(r.url) != engine) r,
  ];
}

final paramsRejectedProvider =
    NotifierProvider<ParamsRejectedNotifier, List<ParamRejection>>(
      ParamsRejectedNotifier.new,
    );

/// The refusals of one engine, as the transport addressed them: the engine a
/// URL belongs to is the one that refused, whatever preset reached it. What a
/// tab of «Avanzato» lists at its foot.
final paramsRejectedForProvider =
    Provider.family<List<ParamRejection>, LocalAiBackend>(
      (ref, engine) => [
        for (final r in ref.watch(paramsRejectedProvider))
          if (LocalAiPresets.backendForUrl(r.url) == engine) r,
      ],
    );
