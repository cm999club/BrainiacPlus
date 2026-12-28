// The task card's words, pure: no widget, no colour. The card
// (`run_card_live.dart`) maps the tone and the glyph to the HUD; the tests
// read the strings as the user does. Italian, like the rest of the card
// (D15, D18).
import '../../../../core/services/engine_profiles.dart' show EngineProfile;
import '../../../../core/services/inference_activity.dart'
    show
        CallEnd,
        InferenceCall,
        InferenceCallSnapshot,
        InferencePhase,
        ScopeTotals;
import '../../../../core/l10n/l10n.dart';
import '../../models/agent_activity.dart';
import '../../models/answer_stats.dart' show formatDurationMs, formatTokens;

/// The colour band of row 1: the spine, the icon and the label take it.
enum RunCardTone { waiting, reading, thinking, writing, tools, verifying, done }

/// The icon of row 1, named so the widget picks it from `AppIcons`.
enum RunCardGlyph {
  hourglass,
  brain,
  edit,
  terminal,
  shieldCheck,
  fileText,
  activity,
  image,
  send,
  check,
}

/// Where the run is, in one word, with its glyph and tone.
class RunCardPhase {
  const RunCardPhase(this.label, this.glyph, this.tone);

  final String label;
  final RunCardGlyph glyph;
  final RunCardTone tone;
}

/// One metric of row 2: the text, what the tooltip says, and whether it
/// asks for attention (amber) or waits (hourglass instead of the bolt).
class RunCardMetric {
  const RunCardMetric(
    this.text,
    this.tooltip, {
    this.warn = false,
    this.waiting = false,
  });

  final String text;
  final String tooltip;
  final bool warn;
  final bool waiting;
}

/// Badge beside the label when the run's call is served by the reserve.
const String reserveBadge = 'riserva';

/// Badge when the last call stopped at the output ceiling.
const String limitBadge = 'al limite';

/// The ceiling is the profile's token total (or the engine's context, when
/// the profile has none), so the sentence names no number: it used to quote
/// the retired 16 384 constant, and a profile with another total made it lie.
const String limitTooltip =
    'L\'ultima chiamata si è fermata al tetto di token del profilo, o al '
    'contesto del motore se il profilo non ne ha uno';

const String verifyPendingLabel = 'verifica in sospeso';

/// Row 1: the engine wait, then the run's open call, then the tools of a
/// call that closed after the last step, then the step's own phase.
RunCardPhase runCardPhase(
  AgentActivity activity,
  InferenceCallSnapshot? call, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  if (activity.waitUntil != null) {
    return RunCardPhase(
      t.runPhaseWaitEngine,
      RunCardGlyph.hourglass,
      RunCardTone.waiting,
    );
  }
  if (call != null) {
    if (call.open) return _openCall(call, t);
    final ended = call.endedAt;
    final step = activity.lastStepAt;
    if (call.end == CallEnd.ok &&
        ended != null &&
        (step == null || ended.isAfter(step))) {
      return _toolsRunning(call.toolNames.lastOrNull, t);
    }
  }
  if (activity.stepCount == 0) {
    return RunCardPhase(
      t.runPhaseStart,
      RunCardGlyph.hourglass,
      RunCardTone.reading,
    );
  }
  return switch (activity.phase) {
    AgentPhase.thinking => RunCardPhase(
      t.runPhaseEvaluate,
      RunCardGlyph.brain,
      RunCardTone.thinking,
    ),
    AgentPhase.writing => RunCardPhase(
      t.runPhaseWrote,
      RunCardGlyph.edit,
      RunCardTone.writing,
    ),
    AgentPhase.running => RunCardPhase(
      t.runPhaseRan,
      RunCardGlyph.terminal,
      RunCardTone.tools,
    ),
    AgentPhase.verifying => RunCardPhase(
      t.runPhaseVerify,
      RunCardGlyph.shieldCheck,
      RunCardTone.verifying,
    ),
    AgentPhase.done => RunCardPhase(
      t.runPhaseDone,
      RunCardGlyph.check,
      RunCardTone.done,
    ),
  };
}

RunCardPhase _openCall(InferenceCallSnapshot call, AppLocalizations t) =>
    switch (call.phase) {
      InferencePhase.reading => RunCardPhase(
        t.runPhaseReading,
        RunCardGlyph.hourglass,
        RunCardTone.reading,
      ),
      InferencePhase.thinking => RunCardPhase(
        t.runPhaseThinking,
        RunCardGlyph.brain,
        RunCardTone.thinking,
      ),
      InferencePhase.writing => RunCardPhase(
        t.runPhaseWriting,
        RunCardGlyph.edit,
        RunCardTone.writing,
      ),
      InferencePhase.calling => RunCardPhase(
        switch (call.toolNames.lastOrNull) {
          null => t.runPhasePrepareTool,
          'write_file' || 'edit_file' => t.runPhaseWriteFile,
          'run' => t.runPhasePrepareCommand,
          'generate' => t.runPhasePrepareGeneration,
          final tool => t.runPhasePrepare(_toolName(tool)),
        },
        RunCardGlyph.edit,
        RunCardTone.tools,
      ),
    };

RunCardPhase _toolsRunning(String? tool, AppLocalizations t) => switch (tool) {
  null => RunCardPhase(
    t.runPhaseTools,
    RunCardGlyph.activity,
    RunCardTone.tools,
  ),
  'run' => RunCardPhase(
    t.runPhaseCommand,
    RunCardGlyph.terminal,
    RunCardTone.tools,
  ),
  'verify' => RunCardPhase(
    t.runPhaseVerify,
    RunCardGlyph.shieldCheck,
    RunCardTone.verifying,
  ),
  'write_file' || 'edit_file' => RunCardPhase(
    t.runPhaseSaveFile,
    RunCardGlyph.edit,
    RunCardTone.tools,
  ),
  'read_file' => RunCardPhase(
    t.runPhaseReadFile,
    RunCardGlyph.fileText,
    RunCardTone.tools,
  ),
  'ask' => RunCardPhase(
    t.runPhaseAsk,
    RunCardGlyph.hourglass,
    RunCardTone.waiting,
  ),
  'images' => RunCardPhase(
    t.runPhaseImages,
    RunCardGlyph.image,
    RunCardTone.tools,
  ),
  'generate' => RunCardPhase(
    t.runPhaseGenerate,
    RunCardGlyph.image,
    RunCardTone.tools,
  ),
  _ => RunCardPhase(
    switch (tool) {
      'grep' => t.runPhaseSearchFiles,
      'list_dir' => t.runPhaseLookFolders,
      'code_map' => t.runPhaseLookMap,
      'search' => t.runPhaseSearchWeb,
      'fetch' => t.runPhaseOpenPage,
      'browser' => t.runPhaseBrowser,
      _ => t.runPhaseUse(_toolName(tool)),
    },
    RunCardGlyph.activity,
    RunCardTone.tools,
  ),
};

/// `mcp__server__tool` as «server: tool»; any other name as it is.
String _toolName(String tool) {
  final parts = tool.split('__');
  return parts.length >= 3 && parts.first == 'mcp'
      ? '${parts[1]}: ${parts.skip(2).join('__')}'
      : tool;
}

/// Where a generation asked by this run is; `idle` while there is none.
enum RunGenerationStage {
  idle,
  waitingTurn,
  makingRoom,
  queued,
  running,
  saving,
}

/// Whether the text model is on the card, as far as the card has to say.
enum RunTextModel { on, paused, resuming }

/// What the graphics card is doing, for the card: the generation and the
/// text model it sent away.
class RunCardGpuWork {
  const RunCardGpuWork({
    this.stage = RunGenerationStage.idle,
    this.video = false,
    this.at,
    this.of,
    this.text = RunTextModel.on,
  });

  final RunGenerationStage stage;
  final bool video;

  /// The step ComfyUI is at, and how many there are. A video restarts the
  /// count: every part of its graph counts its own.
  final int? at;
  final int? of;
  final RunTextModel text;

  @override
  bool operator ==(Object other) =>
      other is RunCardGpuWork &&
      other.stage == stage &&
      other.video == video &&
      other.at == at &&
      other.of == of &&
      other.text == text;

  @override
  int get hashCode => Object.hash(stage, video, at, of, text);
}

/// The headline of the card: the phase, one line under it, and how far it
/// is when somebody counts it.
class RunCardNow {
  const RunCardNow(
    this.phase, {
    this.detail,
    this.isPath = false,
    this.progress,
    this.progressText,
  });

  final RunCardPhase phase;
  final String? detail;

  /// [detail] is a file: its name comes first, then the folder, which is
  /// what gives way when both do not fit.
  final bool isPath;

  /// 0 to 1; null when nobody knows, and the bar stays empty.
  final double? progress;
  final String? progressText;
}

/// [runCardPhase], corrected by what the graphics card is doing: while it
/// makes an image or a video, that is the news, not «usa generate».
RunCardNow runCardNow(
  AgentActivity activity,
  InferenceCallSnapshot? call,
  RunCardGpuWork gpu, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  final open = call?.open ?? false;
  final paused = gpu.text == RunTextModel.paused ? t.runTextPaused : null;
  if (!open || gpu.text != RunTextModel.on) {
    RunCardPhase making(String label) =>
        RunCardPhase(label, RunCardGlyph.image, RunCardTone.tools);
    RunCardPhase waiting(String label) =>
        RunCardPhase(label, RunCardGlyph.hourglass, RunCardTone.waiting);
    switch (gpu.stage) {
      case RunGenerationStage.waitingTurn || RunGenerationStage.queued:
        return RunCardNow(waiting(t.runPhaseCardBusy), detail: paused);
      case RunGenerationStage.makingRoom:
        return RunCardNow(waiting(t.runPhaseGenRoom), detail: paused);
      case RunGenerationStage.running:
        final at = gpu.at;
        final of = gpu.of;
        final known = at != null && of != null && of > 0;
        return RunCardNow(
          making(gpu.video ? t.runPhaseGenVideo : t.runPhaseGenImage),
          detail: paused,
          progress: known ? (at / of).clamp(0.0, 1.0) : null,
          progressText: known ? t.runProgressSteps(at, of) : null,
        );
      case RunGenerationStage.saving:
        return RunCardNow(making(t.runPhaseGenSave), detail: paused);
      case RunGenerationStage.idle:
        // The page of ComfyUI has the card, or the model is on its way back.
        if (gpu.text == RunTextModel.paused) {
          return RunCardNow(waiting(t.runPhaseCardBusy), detail: paused);
        }
        if (gpu.text == RunTextModel.resuming) {
          return RunCardNow(waiting(t.runPhaseTextBack));
        }
    }
  }
  final reading = open && call!.firstTokenAt == null
      ? call.promptProgress?.fraction
      : null;
  return RunCardNow(
    runCardPhase(activity, call, t),
    detail: activity.currentFile,
    isPath: true,
    progress: reading,
    progressText: reading == null ? null : '${(reading * 100).round()} %',
  );
}

/// «0:08», «4:33», «1:04:33»: always minutes, so the digits do not jump.
String clockText(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final s = d.isNegative ? 0 : d.inSeconds;
  return s >= 3600
      ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}'
      : '${s ~/ 60}:${two(s % 60)}';
}

/// [text] with its first letter as a sentence starts.
String sentenceCase(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// «passo 3» while the run works (the step being made), «7 passi» once
/// done.
///
/// With [since], how long this step has lasted too: «passo 3, da 0:08».
String stepLabel(
  AgentActivity activity, [
  AppLocalizations? l10n,
  Duration? since,
]) {
  final t = l10n ?? italianL10n;
  if (activity.phase == AgentPhase.done) return t.runSteps(activity.stepCount);
  final n = activity.stepCount + 1;
  return since == null ? t.runStepN(n) : t.runStepSince(n, clockText(since));
}

String countLabel(int n, String one, String many) =>
    '$n ${n == 1 ? one : many}';

String filesWrittenLabel(int n, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).runFilesWritten(n);
String filesReadLabel(int n, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).runFilesRead(n);
String commandsLabel(int n, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).runCommands(n);
String mapLookupsLabel(int n, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).runMapLookups(n);

/// «token 182k → ~9,4k»: the run's context in, its output out; null while
/// no call has said anything.
String? runTokensLabel(ScopeTotals? totals, [AppLocalizations? l10n]) {
  if (totals == null ||
      (totals.promptTokens <= 0 && totals.outputTokens <= 0)) {
    return null;
  }
  return (l10n ?? italianL10n).runTokens(
    formatTokens(totals.promptTokens),
    '${_mark(totals.exact)}${formatTokens(totals.outputTokens)}',
  );
}

/// Honest about the cache (D14): the context is the sum of what each call
/// sent, the GPU re-read only `prompt_n` of it.
String runTokensTooltip(ScopeTotals totals, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final head = totals.calls == 1
      ? t.runTokensOneCall
      : t.runTokensCalls(totals.calls);
  final context = formatTokens(totals.promptTokens);
  final reread = totals.promptReread;
  final cache = reread == null
      ? t.runTokensCacheUnknown(context)
      : t.runTokensCacheReread(context, formatTokens(reread));
  return t.runTokensTooltip(
    head,
    cache,
    '${_mark(totals.exact)}${formatTokens(totals.outputTokens)}',
  );
}

/// Row 2's first metric: the live speed, or why there is none yet.
RunCardMetric? speedMetric(
  InferenceCallSnapshot? call, {
  bool compact = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (call == null) return null;
  if (call.open) {
    final elapsed = formatDurationMs(call.sinceStart.inMilliseconds);
    // Compact: the call's tokens have no chip of their own, so every state
    // of this one carries them in its tooltip, not only the live speed.
    final tokens = compact && call.outputTokens > 0
        ? t.runTokensSoFar(
            '${_mark(call.outputExact)}${formatTokens(call.outputTokens)}',
          )
        : '';
    if (!call.streaming) {
      return RunCardMetric(
        t.runWorking(elapsed),
        t.runNoStreamTooltip(tokens),
        waiting: true,
      );
    }
    if (call.firstTokenAt == null) {
      final progress = call.promptProgress;
      final percent = progress == null
          ? ''
          : ' · ${(progress.fraction * 100).round()} %';
      return RunCardMetric(
        t.runReadingContext(elapsed, percent),
        t.runReadingTooltip(tokens),
        waiting: true,
      );
    }
    final silent = call.silentFor;
    if (silent != null) {
      final since = formatDurationMs(silent.inMilliseconds);
      return RunCardMetric(
        t.runSilent(since),
        t.runSilentTooltip(since, tokens),
        warn: true,
      );
    }
    final rate = call.tokensPerSecond;
    if (rate == null || rate < InferenceCall.minRate) return null;
    final mark = _mark(call.outputExact);
    final source = call.outputExact
        ? t.runCountedByServer
        : t.runEstimatedFromStream;
    return RunCardMetric(
      '$mark${EngineProfile.formatRate(rate)} tok/s',
      t.runLast2s(source, tokens),
    );
  }
  final rate = call.finalTokensPerSecond;
  if (rate == null || rate < InferenceCall.minRate) return null;
  final estimated = !call.finalRateFromServer && !call.outputExact;
  final source = call.finalRateFromServer
      ? t.runMeasuredServer
      : estimated
      ? t.runEstimatedApp
      : t.runMeasuredApp;
  return RunCardMetric(
    t.runLastRate('${_mark(!estimated)}${EngineProfile.formatRate(rate)}'),
    t.runLastCall(source),
  );
}

/// «~1,2k tok»: what this call generated so far.
RunCardMetric? callTokensMetric(
  InferenceCallSnapshot? call, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  if (call == null || call.outputTokens <= 0) return null;
  final mark = _mark(call.outputExact);
  final tokens = '$mark${formatTokens(call.outputTokens)}';
  final how = call.outputExact ? t.runCountedServerPl : t.runEstimatedChunks;
  final prompt = call.promptTokens;
  final context = prompt == null ? '' : t.runOfContext(formatTokens(prompt));
  return RunCardMetric(
    '$tokens tok',
    t.runCallTokensTooltip(tokens, how, context),
  );
}

/// White under 80 %, amber from 80 %, red from 95 % (D13).
enum ContextFill { normal, high, critical }

ContextFill contextFill(int used, int window) {
  if (window <= 0) return ContextFill.normal;
  final ratio = used / window;
  if (ratio >= 0.95) return ContextFill.critical;
  if (ratio >= 0.8) return ContextFill.high;
  return ContextFill.normal;
}

/// «38,4k/65,5k».
String contextText(int used, int window) =>
    '${formatTokens(used)}/${formatTokens(window)}';

String contextTooltip({
  required int used,
  required int window,
  required bool fromServer,
  required bool lastCall,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final percent = window <= 0 ? 0 : (used / window * 100).round();
  return t.runContextTooltip(
    formatThousands(used),
    formatThousands(window),
    '$percent',
    fromServer ? t.runWindowServer : t.runWindowScript,
    lastCall ? t.runOfLastCall : '',
  );
}

/// 65536 → «65 536».
String formatThousands(int n) {
  final digits = n.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  return '${n < 0 ? '-' : ''}$buf';
}

/// The end of the last non-empty line of [text], at most [maxChars]
/// characters with «…» in front when cut: the word the model is writing
/// stays in view. Characters, not UTF-16 units: a cut inside an emoji's
/// surrogate pair would start the tail with a replacement glyph.
String tailLine(String text, int maxChars) {
  var last = '';
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) last = trimmed;
  }
  final runes = last.runes.toList();
  if (runes.length <= maxChars) return last;
  return '…${String.fromCharCodes(runes.sublist(runes.length - maxChars))}';
}

/// «sta ragionando · 14 s» live, «ha ragionato · 41 s» after.
String thoughtLabel({
  required bool live,
  required Duration? thinking,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final head = live ? t.runThinkingLive : t.runThinkingDone;
  if (thinking == null) return head;
  return '$head · ${formatDurationMs(thinking.inMilliseconds)}';
}

String _mark(bool exact) => exact ? '' : '~';
