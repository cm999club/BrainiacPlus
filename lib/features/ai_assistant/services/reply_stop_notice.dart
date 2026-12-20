/// What the chat says under a reply that ended before the model was done
/// (spec 2026-10-20-model-params, «Le parole per le fermate che ora decide
/// l'utente»).
///
/// The ends are four, and two of them are the app's own: `length` (the cap
/// of the profile, or the engine's context when there is none), `time_limit`
/// (the profile's «Tempo massimo per risposta») and `repetition` («Fermati se
/// si ripete»), besides `stop`, which says nothing. A fifth, `interrupted`,
/// is neither's: the connection closed before the backend said it was done
/// (no `[DONE]`, no finish_reason). The text names what the
/// profile decided instead of a constant: before, the sentence quoted a
/// number that was no setting.
library;

import '../../../core/model_params/model_params.dart';
import '../../settings/settings_paths.dart';

/// Whether [finishReason] says the reply was cut short — by the cap, by the
/// time limit, by the repetition guard, or by a connection that closed
/// mid-reply (`interrupted`) — rather than finished. The agent reads the
/// same four as `truncated`: the last fenced call of a cut reply is
/// incomplete and is never run (a half `write_file` would write half a
/// file).
bool replyWasCut(String? finishReason) =>
    finishReason == 'length' ||
    finishReason == 'time_limit' ||
    finishReason == 'repetition' ||
    finishReason == 'interrupted';

/// The italic line a cut reply ends with, or null for a reply that was not
/// cut. [params] are the ones the reply was asked with (their total and
/// time limit are the numbers named) and [profileName] is the profile's
/// name on screen.
String? replyStopNotice({
  required String? finishReason,
  required ModelParams params,
  String profileName = 'Chat',
}) {
  switch (finishReason) {
    case 'length':
      final total = params.maxTokens;
      return total == null
          ? '*Risposta troncata: ha riempito il contesto del motore. Scrivi '
                '«continua» per il resto.*'
          : '*Risposta troncata: ha raggiunto il limite di ${_grouped(total)} '
                'token del profilo $profileName. Scrivi «continua» per il '
                'resto, o alza la lunghezza in $kSettingsModelParams.*';
    case 'time_limit':
      final limit = params.timeLimit;
      return limit == null
          ? '*Risposta fermata: ha raggiunto il tempo massimo del profilo '
                '$profileName. Scrivi «continua» per il resto.*'
          : '*Risposta fermata dopo ${describeTimeLimit(limit)} (tempo '
                'massimo del profilo $profileName). Scrivi «continua» per il '
                'resto.*';
    case 'interrupted':
      return '*Risposta interrotta: il motore ha chiuso la connessione prima '
          'di finire. Scrivi «continua» per il resto.*';
    case 'repetition':
      return '*Fermata: stava ripetendo lo stesso testo. Riprova, o '
          'riformula la domanda.*';
    default:
      return null;
  }
}

/// «90 s», «30 min», «2 min 30 s», «1 h», «1 h 30 min»: a time limit as the
/// profile shows it.
String describeTimeLimit(Duration d) {
  final seconds = d.inSeconds;
  if (seconds < 120) return '$seconds s';
  final minutes = seconds ~/ 60;
  if (minutes < 60) {
    final rest = seconds % 60;
    return rest == 0 ? '$minutes min' : '$minutes min $rest s';
  }
  final hours = minutes ~/ 60;
  final restMinutes = minutes % 60;
  return restMinutes == 0 ? '$hours h' : '$hours h $restMinutes min';
}

/// 16384 → «16 384»: the spec's thousands.
String _grouped(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}
