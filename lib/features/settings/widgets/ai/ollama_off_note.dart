import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/services/ollama_service_control.dart';

/// An Ollama that does not answer, said one way on every line that says it
/// (spec 2026-11-21-engine-deck, §5.5), with how it starts on this machine:
///
/// - `ollama.service` there, or not read yet (this machine's case): from
///   «Avvia Ollama» in its card — «Installazione di Ollama» no longer
///   starts a stopped service;
/// - masked: from a terminal, [OllamaServiceControl.maskedNote];
/// - no service: the way it was installed, or install it.
///
/// [what] is what the line cannot say while Ollama is off («non so quali
/// modelli ha»), between the two.
String ollamaOffNote(OllamaUnit? unit, {String? what, AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final subject = unit == OllamaUnit.missing ? t.ooNotAnswering : t.ooOff;
  final hint = switch (unit) {
    OllamaUnit.masked => OllamaServiceControl.maskedNote,
    OllamaUnit.missing => t.ooStartAsInstalled,
    OllamaUnit.present || null => t.ooStartFromCard,
  };
  return what == null ? '$subject. $hint' : '$subject: $what. $hint';
}
