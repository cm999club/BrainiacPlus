import '../../../../core/l10n/l10n.dart';

/// The mind-state of the HUD core — which of the three semantic accents the
/// instrument speaks with. Never mixed: teal = body at rest, violet = mind at
/// work, amber = something needs the user.
enum JarvisMood { idle, thinking, alert }

/// The core's derived presence: a mood for the instrument and one honest
/// sentence for the human. Pure data — testable without a widget.
class JarvisPresence {
  final JarvisMood mood;
  final String line;
  final int queued;
  final int running;

  const JarvisPresence({
    required this.mood,
    required this.line,
    required this.queued,
    required this.running,
  });
}

/// Derives the presence from real state. [backendUp] is null while the first
/// probe is still in flight — treated as "warming up", not as an alert.
///
/// [vitals] sono i verdetti sulle risorse della macchina sopra soglia, il
/// peggiore per primo: prima non arrivavano fin qui, e con il disco al 97%
/// la riga di stato continuava a dire «CORE ONLINE» mentre il conto lo
/// doveva fare l'utente leggendo gli anelli.
///
/// [fallbackLabel] è il nome del motore di riserva che HA SERVITO l'ultima
/// risposta (letto dall'indirizzo servito): prima la riga diceva «dal
/// backend secondario» senza dire quale.
///
/// [reserveLabel] è invece il motore di riserva CONFIGURATO, e [fallbackUp]
/// dice se la sonda lo trova acceso. Servono quando il primario è giù: prima
/// la riga diceva solo «non risponde — avvialo da Settings» anche mentre la
/// riserva stava già rispondendo, e la riserva non compariva mai.
///
/// [startHint] è come si avvia quel motore: DS4 e Qwen da Impostazioni,
/// Ollama da terminale. Prima era «avvialo da Settings» per tutti, anche per
/// Ollama, che da Impostazioni non si avvia.
///
/// [pausedLine]: il motore è spento perché una generazione tiene la scheda
/// video, e questo è cosa dire. Non è un guasto, e la riserva non risponde
/// al suo posto.
JarvisPresence derivePresence({
  required bool? backendUp,
  required bool failover,
  required int queued,
  required int running,
  required String backendLabel,
  String? fallbackLabel,
  bool? fallbackUp,
  String? reserveLabel,
  String? startHint,
  List<String> vitals = const [],
  bool voiceAnswering = false,
  bool voiceEngaged = false,
  String? pausedLine,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final hint = startHint ?? t.jpStartSettings(t.spEngine);
  if (pausedLine != null) {
    return JarvisPresence(
      mood: JarvisMood.thinking,
      line: pausedLine,
      queued: queued,
      running: running,
    );
  }
  if (backendUp == false) {
    return JarvisPresence(
      mood: JarvisMood.alert,
      line: fallbackUp == true && reserveLabel != null
          ? t.jpDownReserve(backendLabel, reserveLabel)
          : t.jpDown(backendLabel, hint),
      queued: queued,
      running: running,
    );
  }
  if (failover) {
    return JarvisPresence(
      mood: JarvisMood.alert,
      line: fallbackLabel == null
          ? t.jpReserve
          : t.jpReserveFrom(fallbackLabel),
      queued: queued,
      running: running,
    );
  }
  // I vitali passano davanti al lavoro in corso: che tre agenti stiano
  // girando è un'informazione; che il disco sia al 97% è un problema.
  if (vitals.isNotEmpty) {
    return JarvisPresence(
      mood: JarvisMood.alert,
      line: vitals.first,
      queued: queued,
      running: running,
    );
  }
  if (voiceAnswering) {
    return JarvisPresence(
      mood: JarvisMood.thinking,
      line: t.jpVoice,
      queued: queued,
      running: running,
    );
  }
  if (running > 0) {
    final tail = queued > 0 ? t.jpQueuedTail(queued) : '';
    return JarvisPresence(
      mood: JarvisMood.thinking,
      line: t.jpWorking(tail, running),
      queued: queued,
      running: running,
    );
  }
  if (queued > 0) {
    return JarvisPresence(
      mood: JarvisMood.thinking,
      line: t.jpQueued(queued),
      queued: queued,
      running: running,
    );
  }
  if (backendUp == null) {
    return JarvisPresence(
      mood: JarvisMood.idle,
      line: t.jpSensors,
      queued: queued,
      running: running,
    );
  }
  if (voiceEngaged) {
    return JarvisPresence(
      mood: JarvisMood.idle,
      line: t.jpListening,
      queued: queued,
      running: running,
    );
  }
  return JarvisPresence(
    mood: JarvisMood.idle,
    line: t.jpOnline(backendLabel),
    queued: queued,
    running: running,
  );
}
