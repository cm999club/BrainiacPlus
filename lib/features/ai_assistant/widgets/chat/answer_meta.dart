import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/widgets/model_logo.dart';
import '../../models/answer_stats.dart';

/// One quiet line under an answer — «1,2k token · 41 tok/s · 18 s» — with
/// the full breakdown in its tooltip. The local model's work used to be
/// invisible: an answer that took two minutes looked like one that took two
/// seconds.
class AnswerMeta extends StatelessWidget {
  final AnswerStats stats;

  const AnswerMeta({super.key, required this.stats});

  /// Where the speed comes from (D8): the server's timings, the app's
  /// meter — the last two seconds while the answer still streams, the
  /// whole generation once done — or the old computation over the clock.
  static String speedSource(AnswerStats s, [AppLocalizations? l10n]) {
    final t = l10n ?? italianL10n;
    if (s.reportedTokensPerSecond != null) return t.answerSpeedServer;
    if (s.measuredTokensPerSecond != null) {
      return s.live ? t.answerSpeedAppLive : t.answerSpeedApp;
    }
    return t.answerSpeedEstimated;
  }

  String _details(AppLocalizations t) {
    final s = stats;
    final lines = <String>[
      if (s.model != null && s.model!.isNotEmpty) t.answerModel(s.model!),
      if (s.promptTokens != null)
        t.answerPromptTokens(formatTokens(s.promptTokens!)),
      s.isEstimate
          ? t.answerOutputEstimated(formatTokens(s.outputTokens))
          : t.answerOutputTokens(formatTokens(s.outputTokens)),
      if (s.firstTokenMs != null)
        t.answerFirstWord(formatDurationMs(s.firstTokenMs!)),
      if (s.thinkingMs != null)
        t.answerThinking(formatDurationMs(s.thinkingMs!)),
      if (s.tokensPerSecond != null)
        t.answerSpeed(
          s.tokensPerSecond!.toStringAsFixed(1).replaceAll('.', ','),
          speedSource(s, t),
        ),
      t.answerTotalTime(formatDurationMs(s.totalMs)),
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: _details(context.l10n),
      waitDuration: const Duration(milliseconds: 400),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        // The logo of the model that wrote the answer: after a failover it
        // is not the one in the header. Its name stays in the tooltip.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ModelMark(model: stats.model, size: 12, gap: 5),
            Flexible(
              child: Text(
                answerMetaLine(stats),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
