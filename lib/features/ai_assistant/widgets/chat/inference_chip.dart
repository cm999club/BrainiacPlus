import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/inference_activity_provider.dart';
import '../../../../core/providers/inference_telemetry_provider.dart';
import '../../../../core/services/engine_profiles.dart' show EngineProfile;
import '../../../../core/services/inference_activity.dart';
import '../../../../core/services/inference_telemetry_service.dart'
    show InferenceTelemetry;
import '../../../../core/services/local_ai_presets.dart' show LocalAiPresets;
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/model_namer_provider.dart';
import '../../models/answer_stats.dart' show formatDurationMs, formatTokens;

/// The three fields of `/metrics` the chip and the wait line read (D10):
/// the average since the server started, and busy and queued. A record,
/// so a `select` on the provider rebuilds the leaf only when one of them
/// moves, not on every three-second scrape.
typedef ChipTelemetry = ({
  double? averagePredictedTps,
  int? requestsProcessing,
  int? requestsDeferred,
});

ChipTelemetry? chipTelemetryOf(InferenceTelemetry? t) => t == null
    ? null
    : (
        averagePredictedTps: t.averagePredictedTps,
        requestsProcessing: t.requestsProcessing,
        requestsDeferred: t.requestsDeferred,
      );

/// Indigo while the engine works for this chat, amber when it has gone
/// quiet, white at half for what is not of a live call.
enum ChipTone { working, warn, quiet }

enum ChipGlyph { hourglass, zap }

/// What the chip says: the text, its tooltip, how to paint it, and the
/// number the text prints — for the test that checks the chip's «ultima»
/// and the line under the answer are the same double.
@immutable
class InferenceChipView {
  const InferenceChipView({
    required this.text,
    required this.tooltip,
    required this.tone,
    required this.glyph,
    this.rate,
  });

  final String text;
  final String tooltip;
  final ChipTone tone;
  final ChipGlyph glyph;
  final double? rate;
}

/// Whose call it is, seen from this chat (D9).
enum CallOrigin { own, background, research, news, otherChat, other }

CallOrigin callOrigin(InferenceScope? scope, Object? owner) {
  if (scope == null) return CallOrigin.other;
  return switch (scope.kind) {
    ScopeKind.background => CallOrigin.background,
    ScopeKind.research => CallOrigin.research,
    ScopeKind.news => CallOrigin.news,
    ScopeKind.chat || ScopeKind.task =>
      owner != null && identical(scope.owner, owner)
          ? CallOrigin.own
          : CallOrigin.otherChat,
  };
}

/// The word that takes the place of the phase for a call that is not this
/// chat's; null for its own.
String? originLabel(CallOrigin origin, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (origin) {
    CallOrigin.own => null,
    CallOrigin.background => t.chipOriginBackground,
    CallOrigin.research => t.chipOriginResearch,
    CallOrigin.news => t.chipOriginNews,
    CallOrigin.otherChat => t.chipOriginOtherChat,
    CallOrigin.other => t.chipOriginOther,
  };
}

/// The chip's text from the meter's snapshot, `/metrics` and this chat's
/// controller: this chat's open call first, then the others' current, then
/// the engine busy for someone else, then the last finished call, then the
/// server's average. Every number that is not of a live call carries its
/// source in the text («ultima», «media», D8), and nothing under
/// [InferenceCall.minRate] is a number: no reader ever says «0 tok/s».
InferenceChipView? inferenceView(
  InferenceActivitySnapshot snapshot,
  ChipTelemetry? telemetry,
  Object? owner, [
  AppLocalizations? l10n,
  ModelNamer? nameOf,
]) {
  final t = l10n ?? italianL10n;
  final own = owner == null ? null : snapshot.ownOpen(owner);
  final call = own ?? snapshot.current;
  if (call != null) {
    return _openView(call, snapshot, telemetry, owner, t, nameOf);
  }
  if ((telemetry?.requestsProcessing ?? 0) > 0) {
    return InferenceChipView(
      text: t.chipEngineBusy,
      tooltip: t.chipEngineBusyTooltip,
      tone: ChipTone.quiet,
      glyph: ChipGlyph.hourglass,
    );
  }
  final last = snapshot.lastCompleted;
  final lastRate = last?.finalTokensPerSecond;
  if (last != null && lastRate != null && lastRate >= InferenceCall.minRate) {
    return _lastView(last, lastRate, owner, t, nameOf);
  }
  final average = telemetry?.averagePredictedTps;
  if (average != null && average >= InferenceCall.minRate) {
    return InferenceChipView(
      text: t.chipAverage(EngineProfile.formatRate(average)),
      tooltip: t.chipAverageTooltip,
      tone: ChipTone.quiet,
      glyph: ChipGlyph.zap,
      rate: average,
    );
  }
  return null;
}

InferenceChipView _openView(
  InferenceCallSnapshot call,
  InferenceActivitySnapshot snapshot,
  ChipTelemetry? telemetry,
  Object? owner,
  AppLocalizations t,
  ModelNamer? nameOf,
) {
  final origin = originLabel(callOrigin(call.scope, owner), t);
  final elapsed = formatDurationMs(call.sinceStart.inMilliseconds);
  // A call of someone else: the origin takes the place of the phase word,
  // or of the wait («legge il contesto · ricerca»).
  String withOrigin(String own) => origin == null ? own : ' · $origin';
  if (!call.streaming) {
    return InferenceChipView(
      text: '${t.chipWorking}${withOrigin(' · $elapsed')}',
      tooltip: t.chipNoStreamTooltip,
      tone: ChipTone.working,
      glyph: ChipGlyph.hourglass,
    );
  }
  if (call.firstTokenAt == null) {
    if ((telemetry?.requestsDeferred ?? 0) > 0) {
      return InferenceChipView(
        text: '${t.chipQueued}${withOrigin(' · $elapsed')}',
        tooltip: t.chipQueuedTooltip,
        tone: ChipTone.working,
        glyph: ChipGlyph.hourglass,
      );
    }
    final progress = call.promptProgress;
    final share = progress == null
        ? ''
        : ' · ${(progress.fraction * 100).round()} %';
    final others = snapshot.open.length > 1 ? t.chipOtherOpen : '';
    return InferenceChipView(
      text: '${t.chipReadingContext}$share${withOrigin(' · $elapsed')}',
      tooltip: '${t.chipReadingTooltip}$others',
      tone: ChipTone.working,
      glyph: ChipGlyph.hourglass,
    );
  }
  final silent = call.silentFor;
  if (silent != null) {
    final since = formatDurationMs(silent.inMilliseconds);
    return InferenceChipView(
      text: '${t.chipSilentFor(since)}${withOrigin('')}',
      tooltip: t.chipSilentTooltip(since),
      tone: ChipTone.warn,
      glyph: ChipGlyph.zap,
    );
  }
  final rate = call.tokensPerSecond;
  if (rate == null) {
    final word = switch (call.phase) {
      InferencePhase.thinking => t.chipThinking,
      InferencePhase.calling => t.chipPreparing(
        call.toolNames.lastOrNull ?? t.chipATool,
      ),
      _ => t.chipWriting,
    };
    return InferenceChipView(
      text: '${origin ?? word}…',
      tooltip: t.chipFirstMeasure,
      tone: ChipTone.working,
      glyph: ChipGlyph.zap,
    );
  }
  final phase = switch (call.phase) {
    InferencePhase.thinking => t.chipThinking,
    InferencePhase.calling => t.chipTool,
    _ => t.chipWriting,
  };
  final mark = call.outputExact ? '' : '~';
  final firstWord = call.timeToFirstToken;
  return InferenceChipView(
    text: '$mark${EngineProfile.formatRate(rate)} tok/s · ${origin ?? phase}',
    tooltip:
        '${t.chipLiveTooltip(call.outputExact ? t.chipCountedByServer : t.chipEstimatedFromStream, '$mark${formatTokens(call.outputTokens)}')}'
        '${firstWord == null ? '' : t.chipFirstWordAfter(formatDurationMs(firstWord.inMilliseconds))}'
        ' · ${LocalAiPresets.labelForUrl(call.backendUrl)} · '
        '${nameOf?.call(call.backendUrl, call.model) ?? call.model}'
        '${call.reserve ? t.chipFallback : ''}',
    tone: ChipTone.working,
    glyph: ChipGlyph.zap,
    rate: rate,
  );
}

/// «ultima 47 tok/s»: the same double the line under the answer prints
/// (`AnswerClock.snapshot` reads `finalTokensPerSecond` of the same call).
InferenceChipView _lastView(
  InferenceCallSnapshot last,
  double rate,
  Object? owner,
  AppLocalizations t,
  ModelNamer? nameOf,
) {
  final origin = originLabel(callOrigin(last.scope, owner), t);
  final estimated = !last.finalRateFromServer && !last.outputExact;
  final source = last.finalRateFromServer
      ? t.chipMeasuredByServer
      : estimated
      ? t.chipEstimatedByApp
      : t.chipMeasuredByApp;
  final tokens =
      '${last.outputExact ? '' : '~'}${formatTokens(last.outputTokens)}';
  return InferenceChipView(
    text:
        '${t.chipLast('${estimated ? '~' : ''}${EngineProfile.formatRate(rate)}')}'
        '${origin == null ? '' : ' · $origin'}',
    tooltip: t.chipLastTooltip(
      tokens,
      formatDurationMs(last.sinceStart.inMilliseconds),
      nameOf?.call(last.backendUrl, last.model) ?? last.model,
      source,
    ),
    tone: ChipTone.quiet,
    glyph: ChipGlyph.zap,
    rate: rate,
  );
}

/// The wait line's text before the first word: the routing comes before
/// any call («Sto pensando…»), then the wait this chat's own call is in.
/// Another chat's call is not this wait.
String replyWaitText(
  InferenceActivitySnapshot snapshot,
  ChipTelemetry? telemetry,
  Object? owner, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  final thinking = t.chipWaitThinking;
  final call = owner == null ? null : snapshot.ownOpen(owner);
  if (call == null) return thinking;
  final elapsed = formatDurationMs(call.sinceStart.inMilliseconds);
  if (!call.streaming) {
    return t.chipWaitNoStream(elapsed);
  }
  // From the first word on the bubble speaks: this line is about to go.
  if (call.firstTokenAt != null) return thinking;
  if ((telemetry?.requestsDeferred ?? 0) > 0) {
    final current = snapshot.current;
    final behind = current == null || current.id == call.id
        ? CallOrigin.other
        : callOrigin(current.scope, owner);
    final who = switch (behind) {
      CallOrigin.research => t.chipBehindResearch,
      CallOrigin.news => t.chipBehindNews,
      CallOrigin.background => t.chipBehindBackground,
      CallOrigin.otherChat => t.chipBehindOtherChat,
      CallOrigin.own || CallOrigin.other => t.chipBehindOther,
    };
    return t.chipWaitQueued(who, elapsed);
  }
  final progress = call.promptProgress;
  final share = progress == null
      ? ''
      : ' · ${(progress.fraction * 100).round()} %';
  return t.chipWaitReading(share, elapsed);
}

/// The chat header's speed, beside the Core's voice line: a leaf on the
/// meter (D16) that reads [inferenceView]. It rebuilds at most four times
/// a second; the panel around it never rebuilds for a tick.
class InferenceChip extends ConsumerWidget {
  const InferenceChip({super.key, required this.owner, this.maxWidth = 190});

  /// This chat's controller: the chip knows which calls are its own.
  final Object owner;

  /// The header fits 320 px: the text takes the ellipsis past this.
  final double maxWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meter = ref.watch(inferenceActivityProvider);
    final telemetry = ref.watch(
      inferenceTelemetryProvider.select(chipTelemetryOf),
    );
    final nameOf = ref.watch(modelNamerProvider);
    return ValueListenableBuilder<InferenceActivitySnapshot>(
      valueListenable: meter,
      builder: (context, snapshot, _) {
        final view = inferenceView(
          snapshot,
          telemetry,
          owner,
          context.l10n,
          nameOf,
        );
        if (view == null) return const SizedBox.shrink();
        final color = switch (view.tone) {
          ChipTone.working => HudTheme.indigo,
          ChipTone.warn => HudTheme.amber,
          ChipTone.quiet => Colors.white.withValues(alpha: 0.5),
        };
        final icon = switch (view.glyph) {
          ChipGlyph.hourglass => AppIcons.hourglass,
          ChipGlyph.zap => AppIcons.zap,
        };
        return Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Tooltip(
            message: view.tooltip,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 12, color: color),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      view.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// «Sto pensando…» under the messages until the first word, now a leaf on
/// the meter: it says which wait this chat's call is in ([replyWaitText]).
class ReplyWaitIndicator extends ConsumerWidget {
  const ReplyWaitIndicator({super.key, required this.owner});

  /// This chat's controller.
  final Object owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meter = ref.watch(inferenceActivityProvider);
    final telemetry = ref.watch(
      inferenceTelemetryProvider.select(chipTelemetryOf),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation(HudTheme.violet),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: ValueListenableBuilder<InferenceActivitySnapshot>(
              valueListenable: meter,
              builder: (context, snapshot, _) => Text(
                replyWaitText(snapshot, telemetry, owner, context.l10n),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.grey.shade400, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
