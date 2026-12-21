import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../../core/image_engine/comfy_graphs.dart' show kTrialPrompt;
import '../../../../../core/image_engine/comfy_state.dart' show ComfyState;
import '../../../../../core/model_catalog/figures.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/model_catalog/image_catalog.dart'
    show catalogEntryById;
import '../../../../../core/services/engine_live.dart'
    show GpuBlock, freeingBlockFor;
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/image_engine_providers.dart'
    show imageEngineLauncherProvider;
import '../../../providers/image_models_providers.dart'
    show imageModelsFolderProvider;
import '../../../providers/image_trial_controller.dart';
import '../../../screens/pages/comfy_log_page.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';

// «Prova» on the cards (spec 2026-11-23-image-engine-deck, §7.4-7.5,
// §14.1-14.2): what the big card and the recipe rows say of a trial, the
// one rule that tells when «Prova» can run, and the panel of the last
// trial. The trial itself is ImageTrialController's.

// ── The words ────────────────────────────────────────────────────────────

/// Why «Prova» waits while ComfyUI does not answer: the words of «Usa».
const kTrialComfyOff = 'ComfyUI è spento';

/// Why «Prova» waits while our container runs and ComfyUI does not answer
/// yet, as its pill says («Si avvia»): every start updates it for minutes.
const kTrialComfyStarting = 'ComfyUI si sta avviando';

/// Why «Prova» waits while Docker restarts a ComfyUI that exited, as its
/// pill says («Si riavvia da solo»).
const kTrialComfyRestarts = 'ComfyUI si riavvia da solo';

/// A name written by hand has no «Prova» (spec §7.3): the app would not
/// know which graph loads it.
const kTrialAppRecipesOnly = 'La prova gira solo con le ricette della app';

/// No recipe for the app yet: the big card's «Prova» tries that one.
const kTrialChooseRecipe = 'Scegli prima una ricetta per la app';

/// The fixed prompt, under the big card's «Prova» (spec §14.1).
const kTrialPromptLine = 'Prompt fisso: «$kTrialPrompt»';

/// A trial under way with nothing more to say yet: posted, its first step
/// not reached, or its file being read.
const kTrialUnderWay = 'Prova in corso…';

/// A trial stopped with «Ferma la prova».
const kTrialStopped = 'Prova fermata.';

/// What Orca hears when a trial starts: «Prova avviata: SD 1.5» (ruling
/// R43).
String trialStartedLine(String recipe, [AppLocalizations? l10n]) =>
    (l10n ?? italianL10n).trialStarted(recipe);

// ── The rules ────────────────────────────────────────────────────────────

/// Why «Prova» waits while ComfyUI does not answer, in the words of its
/// pill [s] (review ORD-3: «ComfyUI è spento» stood under «Si avvia»):
/// starting by itself, restarted by Docker, or off otherwise.
String trialWaitsFor(ComfyState s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (s) {
    ComfyState.launching => t.trialComfyStarting,
    ComfyState.dockerRestarts => t.trialComfyRestarts,
    _ => t.trialComfyOff,
  };
}

/// The controller's fixed words [line] in the language of [t]; a line it
/// builds (a step, the jobs ahead, ComfyUI's error) as it is.
String trialWordsIn(String line, AppLocalizations t) => switch (line) {
  kTrialWaitingChat => t.trialWaitingChat,
  kTrialFirstTime => t.trialFirstTime,
  kTrialImageReady => t.trialImageReady,
  kTrialVideoReady => t.trialVideoReady,
  kTrialFreed => t.trialFreed,
  kTrialComfyGone => t.trialComfyGone,
  kTrialChatBusy => t.trialChatBusy,
  kTrialAlreadyRunning => t.trialAlreadyRunning,
  kTrialInterrupted => t.trialInterrupted,
  kTrialComfyError => t.trialComfyError,
  _ => _capWordsIn(line, t) ?? line,
};

/// [trialCapLine] as the watcher wrote it, in [t].
String? _capWordsIn(String line, AppLocalizations t) {
  final m = _capLine.firstMatch(line);
  return m == null ? null : t.trialCapLine(int.parse(m.group(1)!));
}

final _capLine = RegExp(r"^La prova ha superato (\d+) minuti: l'ho fermata\.$");

/// A trial under way: waiting for the chat, in ComfyUI's queue, running,
/// or reading its file back.
bool trialUnderWay(TrialPhase? phase) => switch (phase) {
  TrialPhase.waitingChat ||
  TrialPhase.waitingTurn ||
  TrialPhase.makingRoom ||
  TrialPhase.queued ||
  TrialPhase.running ||
  TrialPhase.saving => true,
  TrialPhase.done || TrialPhase.failed || TrialPhase.stopped || null => false,
};

/// The recipe [id] as its row names it: its title, or the id.
String trialRecipeName(String? id) =>
    id == null ? '' : catalogEntryById(id)?.title ?? id;

/// What a card says of the trial [s], in one line: the controller's
/// [TrialState.line] (the wait for the chat, the jobs ahead, the step, the
/// end), with words where it has none (under way, not yet at a step;
/// stopped with «Ferma la prova»). Null before the first trial.
String? trialLineOf(TrialState s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  String? words(String? line) => line == null ? null : trialWordsIn(line, t);
  return switch (s.phase) {
    null => null,
    TrialPhase.waitingChat ||
    TrialPhase.waitingTurn ||
    TrialPhase.makingRoom ||
    TrialPhase.queued ||
    TrialPhase.running ||
    TrialPhase.saving => words(s.lineIn(t)) ?? t.trialUnderWay,
    TrialPhase.done => words(s.lineIn(t)) ?? t.trialImageReady,
    TrialPhase.failed => words(s.error) ?? t.trialFailed,
    TrialPhase.stopped => words(s.error) ?? t.trialStopped,
  };
}

/// What Orca hears as the trial goes from [before] to [now] (spec §14.2):
/// its start, «Prova avviata: SD 1.5», and its end, [trialLineOf] — «Prova
/// finita: immagine pronta», or why it failed or stopped. Null for every
/// other change (a step, the chat, the queue): each is said once. A trial
/// refused before it started has only its end.
String? trialAnnouncement(
  TrialState? before,
  TrialState now, [
  AppLocalizations? l10n,
]) {
  if (trialUnderWay(now.phase)) {
    return trialUnderWay(before?.phase)
        ? null
        : trialStartedLine(trialRecipeName(now.recipeId), l10n);
  }
  if (now.phase == null || identical(before, now)) return null;
  return trialLineOf(now, l10n);
}

/// How long a trial took: «6,2 s» under a minute, then «2 min 5 s».
String trialDuration(Duration d) {
  final ms = math.max(0, d.inMilliseconds);
  final tenths = (ms / 100).round();
  if (tenths < 600) return '${tenths ~/ 10},${tenths % 10} s';
  final seconds = (ms / 1000).round();
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return rest == 0 ? '$minutes min' : '$minutes min $rest s';
}

/// What a trial took (spec §14.1): «1024×1024 · 8 passi · 6,2 s · VRAM
/// misurata 14,1 GB». A trial with no measure (it shared the GPU or
/// ComfyUI, or nobody read the GPU) leaves the VRAM out: never the
/// estimate in its place (ruling R44).
String trialResultLine(TrialResult r, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return [
    '${r.width}×${r.height}',
    t.trialSteps(r.steps),
    trialDuration(r.elapsed),
    if (r.measuredVramBytes case final bytes?)
      t.trialVramMeasured(vramGb(bytes)),
  ].join(' · ');
}

/// The folder of this machine that holds a trial saved as [savedAs]
/// («~/…», with [home] for «~», or an absolute path); null when [savedAs]
/// names a file inside ComfyUI's own folder («output/brainiac/…»: no
/// outputs path was read), which is no path of this machine.
String? trialFolderOf(String savedAs, {required String home}) {
  final String full;
  if (savedAs.startsWith('~/')) {
    final h = home.trim();
    if (h.isEmpty) return null;
    full = p.posix.join(h, savedAs.substring(2));
  } else if (p.posix.isAbsolute(savedAs)) {
    full = savedAs;
  } else {
    return null;
  }
  return p.posix.dirname(p.posix.normalize(full));
}

/// Whether «Prova» can try a recipe now (spec §14.2), and why not: the
/// words under the button ([why]), or the note that frees the GPU
/// ([block]) when the recipe fits only once it is free. Neither while what
/// it needs is still being read, or while a trial runs: it waits, with
/// nothing to say.
class TrialCheck {
  const TrialCheck._({this.canRun = false}) : why = null, block = null;

  /// It waits for the reason [why] says.
  const TrialCheck.because(String this.why) : block = null, canRun = false;

  const TrialCheck._freeing(GpuBlock this.block) : why = null, canRun = false;

  /// It can run.
  static const ok = TrialCheck._(canRun: true);

  /// Not known yet (ComfyUI's nodes are being read), or not now (a trial
  /// runs: one at a time): it waits, with nothing to say.
  static const waits = TrialCheck._();

  final String? why;
  final GpuBlock? block;
  final bool canRun;
}

/// The one rule of every «Prova», the big card's and the recipe rows',
/// once ComfyUI answers: how the recipe fits the GPU now ([fit]: one that
/// does not suit waits with its pill's words; one that fits only «a motore
/// fermo» waits with the note that frees the GPU, or with its pill's words
/// when nothing the app runs holds the GPU), then the trial's own plan
/// ([trialPlanOf]: its files, the nodes of its graph, what the loaders
/// list). A null [fit] is a machine not read yet; a null [plan] is
/// ComfyUI's nodes still being read. Pure.
TrialCheck trialCheckOf({required FitVerdict? fit, required TrialPlan? plan}) {
  if (fit != null) {
    if (!fit.suitable) return TrialCheck.because(fit.reason ?? fit.label);
    if (fit.fit == Fit.fitsWhenStopped) {
      final holder = fit.holder;
      final block = holder == null ? null : freeingBlockFor(holder);
      return block == null
          ? TrialCheck.because(fit.label)
          : TrialCheck._freeing(block);
    }
  }
  if (plan == null) return TrialCheck.waits;
  final refusal = plan.refusal;
  return refusal == null ? TrialCheck.ok : TrialCheck.because(refusal);
}

// ── The panel ────────────────────────────────────────────────────────────

/// The last trial, from whichever «Prova» started it (spec
/// 2026-11-23-image-engine-deck, §7.5, §14.1-14.2), in the big card's
/// outcomes: a trial started from a recipe row on another page is seen
/// here too.
///
/// - Whose it is: «Prova di SD 1.5».
/// - Under way: what it waits for or its step ([TrialState.line]), with a
///   bar (its length once ComfyUI counts the steps); the chat beside it;
///   the first time on ROCm; and «Ferma la prova».
/// - Done: the image, or the animated WebP of a video, at most 240 px a
///   side, full size in a dialog at a click; what it took
///   ([trialResultLine]); where it is saved, with «Apri la cartella» when
///   that is a folder of this machine.
/// - Failed: ComfyUI's node and the first line of its error, or why the
///   app stopped it, with «Apri il log». Stopped: how.
/// - «VRAM liberata» once ComfyUI let its models go.
///
/// Orca hears its start and its end, each once ([trialAnnouncement]): on
/// Linux it hears nothing else. Nothing before the first trial.
///
/// Keys: `image.engine.trial.panel`, `.title`, `.line`, `.progress`,
/// `.chat`, `.first`, `.note`, `.stop`, `.image`, `.full`, `.result`,
/// `.saved`, `.open`, `.log` and `.freed`.
class TrialPanel extends ConsumerWidget {
  const TrialPanel({super.key});

  static const _line = TextStyle(
    color: Colors.white,
    fontSize: 12.5,
    height: 1.4,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<TrialState>(imageTrialProvider, (before, now) {
      final words = trialAnnouncement(before, now, context.l10n);
      final view = View.maybeOf(context);
      if (words == null || view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(view, words, TextDirection.ltr),
      );
    });
    final trial = ref.watch(imageTrialProvider);
    final phase = trial.phase;
    final line = trialLineOf(trial, context.l10n);
    if (phase == null || line == null) return const SizedBox.shrink();
    final result = trial.result;
    return Padding(
      key: const ValueKey('image.engine.trial.panel'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.trialOf(trialRecipeName(trial.recipeId)),
            key: const ValueKey('image.engine.trial.title'),
            style: SettingsText.fieldLabel,
          ),
          const SizedBox(height: 6),
          if (trialUnderWay(phase))
            ..._underWay(context, ref, trial, line)
          else if (phase == TrialPhase.done && result != null)
            ..._done(context, result, line)
          else if (phase == TrialPhase.failed)
            ..._failed(context, line)
          else
            Text(
              line,
              key: const ValueKey('image.engine.trial.line'),
              style: _line,
            ),
          if (trial.freed) ...[
            const SizedBox(height: 4),
            Text(
              context.l10n.trialFreed,
              key: const ValueKey('image.engine.trial.freed'),
              style: SettingsText.detail,
            ),
          ],
        ],
      ),
    );
  }

  /// Its line, the bar, what slows it, and «Ferma la prova».
  List<Widget> _underWay(
    BuildContext context,
    WidgetRef ref,
    TrialState trial,
    String line,
  ) {
    final step = trial.step;
    final steps = trial.maxStep;
    final length =
        trial.phase == TrialPhase.running &&
            step != null &&
            steps != null &&
            steps > 0
        ? (step / steps).clamp(0.0, 1.0).toDouble()
        : null;
    return [
      Text(line, key: const ValueKey('image.engine.trial.line'), style: _line),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          key: const ValueKey('image.engine.trial.progress'),
          value: length,
          minHeight: 4,
          color: HudTheme.ok,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
        ),
      ),
      if (trial.chatBusy) ...[
        const SizedBox(height: 6),
        SettingsWarning(
          context.l10n.trialChatBusy,
          key: const ValueKey('image.engine.trial.chat'),
        ),
      ],
      if (trial.firstTime) ...[
        const SizedBox(height: 4),
        Text(
          context.l10n.trialFirstTime,
          key: const ValueKey('image.engine.trial.first'),
          style: SettingsText.helper,
        ),
      ],
      // A second «Prova» refused while this one runs.
      if (trial.error case final note?) ...[
        const SizedBox(height: 4),
        Text(
          trialWordsIn(note, context.l10n),
          key: const ValueKey('image.engine.trial.note'),
          style: SettingsText.helper,
        ),
      ],
      const SizedBox(height: 6),
      SettingsAction(
        key: const ValueKey('image.engine.trial.stop'),
        label: context.l10n.trialStop,
        icon: AppIcons.circleStop,
        onPressed: () =>
            unawaited(ref.read(imageTrialProvider.notifier).stop()),
      ),
    ];
  }

  /// The end, the picture, what it took and where it is.
  List<Widget> _done(BuildContext context, TrialResult result, String line) => [
    Text(line, key: const ValueKey('image.engine.trial.line'), style: _line),
    const SizedBox(height: 8),
    _TrialShot(result: result),
    const SizedBox(height: 6),
    Text(
      trialResultLine(result, context.l10n),
      key: const ValueKey('image.engine.trial.result'),
      style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.4),
    ),
    const SizedBox(height: 2),
    _Saved(savedAs: result.savedAs),
  ];

  /// Why it failed, to copy, and ComfyUI's log.
  List<Widget> _failed(BuildContext context, String line) => [
    SelectableText(
      line,
      key: const ValueKey('image.engine.trial.line'),
      style: TextStyle(
        color: SettingsText.errorColor,
        fontSize: 12.5,
        height: 1.4,
      ),
    ),
    const SizedBox(height: 4),
    SettingsAction(
      key: const ValueKey('image.engine.trial.log'),
      label: context.l10n.trialOpenLog,
      icon: AppIcons.terminal,
      weight: ActionWeight.quiet,
      onPressed: () => unawaited(ComfyLogPage.open(context)),
    ),
  ];
}

/// Each result's bytes as one [Uint8List], made once: a new list at every
/// build would be a new image to decode.
final _bytesOfResult = Expando<Uint8List>('trial bytes');

Uint8List _bytesOf(TrialResult r) {
  final bytes = r.bytes;
  return _bytesOfResult[r] ??= bytes is Uint8List
      ? bytes
      : Uint8List.fromList(bytes);
}

/// The trial's image, or its video as the animated WebP ComfyUI saved:
/// Flutter shows both with the same widget (spec §14.1).
Widget _picture(BuildContext context, TrialResult result) => Image.memory(
  _bytesOf(result),
  fit: BoxFit.contain,
  gaplessPlayback: true,
  semanticLabel: result.video
      ? context.l10n.trialVideoOf(kTrialPrompt)
      : context.l10n.trialImageOf(kTrialPrompt),
  errorBuilder: (context, error, stackTrace) => Center(
    child: Text(
      result.video
          ? context.l10n.trialVideoUnreadable
          : context.l10n.trialImageUnreadable,
      style: SettingsText.detail,
    ),
  ),
);

/// The picture on the card, at most 240 px a side (spec §7.5), never
/// larger than it is; a click (or Invio) opens it full size.
class _TrialShot extends StatelessWidget {
  const _TrialShot({required this.result});

  final TrialResult result;

  static const _side = 240.0;

  @override
  Widget build(BuildContext context) {
    final w = result.width > 0 ? result.width.toDouble() : _side;
    final h = result.height > 0 ? result.height.toDouble() : _side;
    final scale = math.min(1.0, math.min(_side / w, _side / h));
    void open() => unawaited(_openFull(context));
    return Semantics(
      label: result.video
          ? context.l10n.trialOpenVideoLarge
          : context.l10n.trialOpenImageLarge,
      button: true,
      onTap: open,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('image.engine.trial.image'),
          onTap: open,
          borderRadius: BorderRadius.circular(6),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: w * scale,
              height: h * scale,
              child: _picture(context, result),
            ),
          ),
        ),
      ),
    );
  }

  /// The picture as large as the window lets it be; Esc or «Chiudi» close
  /// it.
  Future<void> _openFull(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      key: const ValueKey('image.engine.trial.full'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(child: _picture(context, result)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.l10n.commonClose),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Where the trial is saved, to copy, with «Apri la cartella» when it is a
/// folder of this machine ([trialFolderOf]).
class _Saved extends ConsumerWidget {
  const _Saved({required this.savedAs});

  final String savedAs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = trialFolderOf(
      savedAs,
      home: ref.watch(imageModelsFolderProvider).home,
    );
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SelectableText(
          savedAs,
          key: const ValueKey('image.engine.trial.saved'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontFamily: 'monospace',
          ),
        ),
        if (folder != null)
          SettingsAction(
            key: const ValueKey('image.engine.trial.open'),
            label: context.l10n.trialOpenFolder,
            icon: AppIcons.folderOpen,
            weight: ActionWeight.quiet,
            onPressed: () => unawaited(
              ref.read(imageEngineLauncherProvider)(Uri.file(folder)),
            ),
          ),
      ],
    );
  }
}
