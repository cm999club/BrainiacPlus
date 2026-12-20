import '../../../core/services/decision_service.dart';
import '../../settings/settings_paths.dart';
import 'agent_tool_executor.dart';

/// Above this probability of "destructive" the command needs a person.
///
/// Chosen on 22 real commands against Rizzo Flow 4B (2026-10-01): it flags
/// `git reset --hard`, `git clean -fdx`, `rm file`, `find -delete`,
/// `echo '' > file`, `DROP TABLE` (0.86–0.98) and lets through
/// `flutter test`, `ls`, `git status`, `git commit`, `rm -r build`
/// (0.05–0.77). It misses `git checkout -- .` (0.67): a second opinion,
/// not a replacement for CommandGuard.
const double kRiskyCommandThreshold = 0.85;

/// The one question the app asks the decision engine today. Shared with
/// the settings' «Prova», so the trial shows what the agent really asks.
const kDestructiveQuestion = BooleanDecision(
  'Questo comando può cancellare o sovrascrivere in modo '
  'irreversibile codice, dati o lavoro dell\'utente? File generati '
  'e ricostruibili (build/, cache, .dart_tool) non contano.',
  allowAbstain: false,
);

/// P(destructive) for [command], or null when the engine cannot answer.
Future<double?> destructiveProbability(
  DecisionService engine,
  String command,
) async {
  final answers = await engine.decide(
    state: {
      'comando_shell': command,
      'contesto': 'un agente sta lavorando nel progetto dell\'utente',
    },
    questions: const {'destructive': kDestructiveQuestion},
  );
  return answers?['destructive']?.probabilityOf('true');
}

/// One answer of the decision engine about one agent command.
class DecisionJudgement {
  final DateTime at;
  final String command;
  final double probability;

  /// The threshold in force: [flagged] is read against it.
  final double threshold;
  final Duration elapsed;

  /// Asked by a background run: nobody to ask, so a flagged command does
  /// not run at all.
  final bool unattended;

  const DecisionJudgement({
    required this.at,
    required this.command,
    required this.probability,
    required this.threshold,
    required this.elapsed,
    this.unattended = false,
  });

  bool get flagged => probability >= threshold;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'command': command,
    'p': probability,
    'threshold': threshold,
    'ms': elapsed.inMilliseconds,
    'unattended': unattended,
  };

  /// Lenient: an entry that does not parse is no judgement.
  static DecisionJudgement? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final at = DateTime.tryParse('${raw['at']}');
    final command = raw['command'];
    final p = raw['p'], t = raw['threshold'], ms = raw['ms'];
    if (at == null || command is! String || p is! num || t is! num) {
      return null;
    }
    return DecisionJudgement(
      at: at,
      command: command,
      probability: p.toDouble(),
      threshold: t.toDouble(),
      elapsed: Duration(milliseconds: ms is num ? ms.toInt() : 0),
      unattended: raw['unattended'] == true,
    );
  }
}

/// A [RiskyCommandCheck] backed by the local decision engine. Engine off,
/// slow or confused = null, so the command runs exactly as before.
///
/// [onJudged] hears every answer, flagged or not — the settings list them.
/// Fire-and-forget: a throwing listener never changes the verdict.
///
/// [currentThreshold], when given, is read at each judgement instead of
/// [threshold]: a setting changed mid-session applies to the next command
/// without rebuilding whoever holds the check (the chat, an agent run).
///
/// The reason is the detail of the approval card in the chat, and it names
/// where the engine and its «Prudenza» live: Impostazioni → Agente → Motore
/// decisioni. «Il motore decisioni» alone sent people to the tab called
/// Motore, which is the engine that answers, not this one.
RiskyCommandCheck decisionEngineRiskCheck(
  DecisionService engine, {
  double threshold = kRiskyCommandThreshold,
  double Function()? currentThreshold,
  void Function(DecisionJudgement judgement)? onJudged,
  bool unattended = false,
}) {
  return (command) async {
    final watch = Stopwatch()..start();
    final p = await destructiveProbability(engine, command);
    watch.stop();
    // Read only once the engine answered: off, nothing else is touched.
    final limit = p == null ? threshold : currentThreshold?.call() ?? threshold;
    if (p != null) {
      try {
        onJudged?.call(
          DecisionJudgement(
            at: DateTime.now(),
            command: command,
            probability: p,
            threshold: limit,
            elapsed: watch.elapsed,
            unattended: unattended,
          ),
        );
      } catch (_) {}
    }
    if (p == null || p < limit) return null;
    return 'il motore decisioni ($kSettingsDecisionEngine) lo giudica '
        'distruttivo, p=${p.toStringAsFixed(2)}';
  };
}
