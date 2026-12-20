import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service_control.dart';
import 'engines_live_provider.dart';

/// Ollama as the system service it is here: start, stop, restart and its
/// journal. Overridable in tests, so no test runs the system's service
/// tools or asks for a password.
final ollamaServiceControlProvider = Provider<OllamaServiceControl>(
  (ref) => OllamaServiceControl(),
);

/// Whether `ollama.service` is there, masked or missing, read without root
/// when a page asks. autoDispose: read again each time the page opens, so a
/// unit installed or unmasked meanwhile is seen.
final ollamaUnitProvider = FutureProvider.autoDispose<OllamaUnit>(
  (ref) => ref.watch(ollamaServiceControlProvider).unitState(),
);

/// What systemd says `ollama.service` is doing (`ActiveState`, `Result`),
/// read without root; null when it cannot be read. Read again whenever
/// Ollama's port starts or stops answering: a card that offers Ferma for an
/// Ollama that answers must know the answer comes from this service.
final ollamaServiceStateProvider =
    FutureProvider.autoDispose<({String active, String result})?>((ref) {
      ref.watch(
        enginesLiveProvider.select(
          (live) => live.valueOrNull?.isUp(LocalAiBackend.ollama),
        ),
      );
      return ref.watch(ollamaServiceControlProvider).serviceState();
    });

/// What `ollama.service` wrote in the system journal, read once when Ollama's
/// log page opens: whether the journal lets this user read it decides what
/// the page shows (the log, or the refusal with the command to run). The
/// panel of the page reads it again on its own beat. autoDispose: read again
/// each time the page opens.
final ollamaJournalProvider = FutureProvider.autoDispose<OllamaJournal>(
  (ref) => ref.watch(ollamaServiceControlProvider).journal(),
);
