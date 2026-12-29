import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../../core/heretic/heretic_install.dart';
import '../../../../../core/heretic/heretic_job.dart';
import '../../../../../core/heretic/heretic_journal.dart';
import '../../../../../core/heretic/heretic_local_models.dart';
import '../../../../../core/heretic/heretic_progress.dart';
import '../../../../../core/heretic/heretic_suggested_models.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart' show Accel;
import '../../../../../core/platform/system_open.dart';
import '../../../../../core/services/engine_live.dart'
    show GpuBlock, freeingBlockFor;
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/heretic_controller.dart';
import '../../../providers/heretic_models_provider.dart';
import '../../../providers/machine_providers.dart';
import '../../settings_action.dart';
import '../../settings_card.dart';
import '../../settings_input.dart';
import '../../settings_status_line.dart';
import '../../settings_switch_row.dart';
import '../../settings_text.dart';
import '../../status_pill.dart';
import '../engine_confirm.dart';
import '../gpu_block_note.dart';
import 'heretic_guide.dart';
import 'heretic_model_picker.dart';
import 'heretic_parts.dart';

/// Heretic's card in the Motore tab, group «OFFICINA DEI MODELLI» (spec
/// 2026-12-05-heretic-design): install it, run a search on a model, choose
/// one of the best trials and save it. Everything goes through
/// [hereticControllerProvider]; the card only draws and asks.
///
/// Drawn as three numbered sections, each with its icon and one line on
/// what it is for: 1 Modello, 2 Ricerca (with the track of its stages),
/// 3 Scegli e salva (each trial a tile with its scores as bars).
///
/// [foldable]: in the Motore tab the card starts folded to its header and
/// its state pill (2026-12-14, «ancora troppe informazioni»: the workshop is
/// the rarest thing on the tab, and folded it was a whole screen). It opens
/// by itself while something runs or has an outcome to read, and the
/// header's chevron opens and folds it.
class HereticCard extends ConsumerStatefulWidget {
  const HereticCard({super.key, this.foldable = false});

  final bool foldable;

  @override
  ConsumerState<HereticCard> createState() => _HereticCardState();
}

/// Colours of the two default scores, and of anything else.
const _refusalColor = HudTheme.accent;
const _klColor = HudTheme.violetSoft;
const _otherColor = HudTheme.indigo;

class _HereticCardState extends ConsumerState<HereticCard> {
  final _model = TextEditingController();
  final _trials = TextEditingController(
    text: '${HereticRequest.defaultTrials}',
  );
  bool _fourBit = false;
  bool _showLog = false;

  /// Where the model comes from: one already on this PC, or a name on
  /// Hugging Face that Heretic downloads.
  _ModelSource _source = _ModelSource.local;

  /// The model chosen among those on this PC.
  HereticLocalModel? _selected;

  /// Folders the person chose with «Scegli una cartella…», this session.
  final List<HereticLocalModel> _picked = [];

  /// Why the folder just chosen is not a model.
  String? _pickError;

  /// The 4-bit switch was turned on by the card, because the chosen model
  /// fits the GPU only so: it goes off again with a model that fits.
  bool _fourBitAuto = false;

  /// Whether the job the controller remembers was matched against the
  /// models found.
  bool _reconciled = false;

  /// The reader's choice to open or fold; null until they make one.
  bool? _open;

  /// What the card shows: the work, the guide, or the project.
  _HereticView _view = _HereticView.work;

  /// The path just copied by «Copia il percorso».
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    final current = ref.read(hereticControllerProvider).model;
    if (current != null) _model.text = current.id;
    Future.microtask(
      () => ref.read(hereticControllerProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    _model.dispose();
    _trials.dispose();
    super.dispose();
  }

  HereticModelRef? get _modelRef => _source == _ModelSource.local
      ? _selected?.ref
      : HereticModelRef.parse(_model.text);

  int? get _vramBytes =>
      ref.read(machineProfileProvider).valueOrNull?.usableGpu?.vramBytes;

  /// How the chosen model fits the GPU; unknown for a Hugging Face name.
  HereticFit get _fit {
    if (_source == _ModelSource.hub) {
      return _suggestedFor(_model.text)?.fitOn(_vramBytes) ??
          HereticFit.unknown;
    }
    final m = _selected;
    if (m == null) return HereticFit.unknown;
    return hereticFitOf(m, _vramBytes);
  }

  /// The suggested model named [text], if it is one.
  HereticSuggestedModel? _suggestedFor(String text) {
    final id = text.trim();
    for (final m in kHereticSuggestedModels) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// A suggested model chosen: its name in the Hugging Face tab, and the
  /// 4 bits on when only so it fits.
  void _pickSuggested(HereticSuggestedModel m, HereticController controller) {
    final fit = m.fitOn(_vramBytes);
    setState(() {
      _source = _ModelSource.hub;
      _model.text = m.id;
      _autoFourBit(fit);
    });
    final ref = HereticModelRef.parse(m.id);
    if (ref != null) controller.refresh(model: ref);
  }

  /// Turns the 4 bits on for a model that only so fits, and off again
  /// (when it was the card that turned them on) for one that fits.
  void _autoFourBit(HereticFit fit) {
    if (fit == HereticFit.fourBitOnly && !_fourBit) {
      _fourBit = true;
      _fourBitAuto = true;
    } else if (fit == HereticFit.fits && _fourBitAuto) {
      _fourBit = false;
      _fourBitAuto = false;
    }
  }

  void _select(HereticLocalModel m, HereticController controller) {
    final fit = hereticFitOf(m, _vramBytes);
    setState(() {
      _selected = m;
      _pickError = null;
      _autoFourBit(fit);
    });
    final r = m.ref;
    if (r != null) controller.refresh(model: r);
  }

  Future<void> _pickFolder(HereticController controller) async {
    final t = context.l10n;
    final inspect = ref.read(hereticFolderInspectorProvider);
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: t.hrPickFolder,
    );
    if (path == null || !mounted) return;
    final m = await inspect(path);
    if (!mounted) return;
    if (m == null) {
      setState(() => _pickError = t.hrPickedMissing);
      return;
    }
    if (!m.usable) {
      setState(
        () =>
            _pickError = t.hrPickedNotModel(hereticWhyNot(context, m.verdict)),
      );
      return;
    }
    setState(() {
      _picked.removeWhere((p) => p.path == m.path);
      _picked.insert(0, m);
    });
    _select(m, controller);
  }

  int? get _trialCount {
    final n = int.tryParse(_trials.text.trim());
    if (n == null ||
        n < HereticRequest.minTrials ||
        n > HereticRequest.maxTrials) {
      return null;
    }
    return n;
  }

  /// Which PyTorch this machine wants.
  TorchBuild _torchBuild() {
    final profile = ref.read(machineProfileProvider).valueOrNull;
    final accels = profile?.accels ?? const {Accel.cpu};
    if (accels.contains(Accel.rocm)) return TorchBuild.rocm;
    if (accels.contains(Accel.cuda)) return TorchBuild.cuda;
    return TorchBuild.cpu;
  }

  /// PyTorch's index for this machine's GPU.
  String? _torchIndex() {
    final build = _torchBuild();
    if (build == TorchBuild.rocm) {
      final label = ref.read(machineProfileProvider).valueOrNull?.accelLabel;
      return torchIndexFor(TorchBuild.rocm, rocmLabel: label);
    }
    return torchIndexFor(build);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = ref.watch(hereticControllerProvider);
    final controller = ref.read(hereticControllerProvider.notifier);
    // A model just saved joins the list of step 1.
    ref.listen(hereticControllerProvider.select((s) => s.last?.kind), (
      _,
      kind,
    ) {
      if (kind == HereticOutcomeKind.saved) {
        ref.invalidate(hereticLocalModelsProvider);
      }
    });
    if (s.installed) _reconcile(s);

    final pill = s.busy
        ? StatusPill(label: t.hrStateRunning, tone: StatusTone.busy)
        : s.installed
        ? StatusPill(
            label: t.hrStateInstalled(s.installedVersion!),
            tone: StatusTone.ok,
          )
        : StatusPill(label: t.hrStateNotInstalled, tone: StatusTone.idle);

    // Open by itself while it works or has something to say.
    final open =
        !widget.foldable ||
        (_open ??
            (s.busy ||
                s.last != null ||
                s.activity == HereticActivity.installing));
    final header = Padding(
      padding: widget.foldable ? const EdgeInsets.all(16) : EdgeInsets.zero,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SettingsCardHeader(
              badge: true,
              icon: AppIcons.shieldOff,
              title: t.hrTitle,
              subtitle: t.hrSubtitle,
            ),
          ),
          const SizedBox(width: 12),
          pill,
          if (widget.foldable) ...[
            const SizedBox(width: 12),
            // Chiusa ⌄, aperta ⌃, come le sezioni che si chiudono.
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: const Duration(milliseconds: 150),
              child: Icon(
                AppIcons.chevronDown,
                color: Colors.white.withValues(alpha: 0.5),
                size: AppIcons.smallSize,
              ),
            ),
          ],
        ],
      ),
    );
    final body = <Widget>[
      const SizedBox(height: 12),
      _viewSwitch(),
      const SizedBox(height: 14),
      ...switch (_view) {
        _HereticView.guide => [
          HereticGuide(
            root: _tilde(controller.paths.root),
            modelsRoot: _tilde(controller.paths.modelsRoot),
            onStart: () => setState(() => _view = _HereticView.work),
          ),
        ],
        _HereticView.about => [
          _archiveNote(),
          const SizedBox(height: 12),
          HereticAbout(
            version: kHereticVersion,
            onOpenRepo: () => launchUrl(
              Uri.parse('https://github.com/p-e-w/heretic'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
        _HereticView.work => [
          _archiveLine(),
          const SizedBox(height: 12),
          if (!s.installChecked)
            const SizedBox.shrink()
          else if (!s.installed || s.activity == HereticActivity.installing)
            _installSection(s, controller)
          else
            ..._jobSections(s, controller),
          if (s.last != null) ...[
            const SizedBox(height: 12),
            _outcome(s.last!),
          ],
          if (s.tail.isNotEmpty) ...[const SizedBox(height: 8), _log(s)],
        ],
      },
    ];

    if (!widget.foldable) {
      return SettingsCard(
        key: const ValueKey('heretic.card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [header, ...body],
        ),
      );
    }
    return SettingsCard(
      key: const ValueKey('heretic.card'),
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Il lettore di schermo sente un pulsante che si apre e si
          // chiude, come le sezioni della scheda.
          Semantics(
            button: true,
            expanded: open,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('heretic.fold'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _open = !open),
                child: header,
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: body,
              ),
            ),
        ],
      ),
    );
  }

  /// Lavora · Come si usa · Il progetto.
  Widget _viewSwitch() {
    final t = context.l10n;
    Widget tab(_HereticView v, IconData icon, String label) => _SourceTab(
      key: ValueKey('heretic.view.${v.name}'),
      icon: icon,
      label: label,
      selected: _view == v,
      onTap: () => setState(() => _view = v),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        tab(_HereticView.work, AppIcons.flaskConical, t.hrViewWork),
        tab(_HereticView.guide, AppIcons.bookOpen, t.hrViewGuide),
        tab(_HereticView.about, AppIcons.info, t.hrViewAbout),
      ],
    );
  }

  /// Archived, its version, its licence: one line, and the project view a
  /// tap away.
  Widget _archiveLine() {
    final t = context.l10n;
    return Row(
      children: [
        const Icon(AppIcons.license, size: 14, color: HudTheme.amber),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            t.hrArchivedShort(kHereticVersion),
            style: SettingsText.helper,
          ),
        ),
        const SizedBox(width: 8),
        SettingsAction(
          key: const ValueKey('heretic.learnMore'),
          label: t.hrLearnMore,
          weight: ActionWeight.quiet,
          onPressed: () => setState(() => _view = _HereticView.about),
        ),
      ],
    );
  }

  /// Archived by its author, AGPL: said once, in amber, with the scales.
  Widget _archiveNote() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HereticIconBadge(
            icon: AppIcons.license,
            tint: HudTheme.amber,
            size: 28,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.hrArchived(kHereticVersion),
              style: SettingsText.helper,
            ),
          ),
        ],
      ),
    );
  }

  Widget _installSection(HereticState s, HereticController controller) {
    final t = context.l10n;
    final installing = s.activity == HereticActivity.installing;
    final step = s.installStep ?? 1;

    // Steps 1-2 make the environment, 3 PyTorch, 4 Heretic.
    HereticMark? markFor(int first, int last) {
      if (!installing) return null;
      if (step > last) return HereticMark.done;
      if (step >= first) return HereticMark.current;
      return HereticMark.pending;
    }

    final build = switch (_torchBuild()) {
      TorchBuild.rocm => 'ROCm',
      TorchBuild.cuda => 'CUDA',
      TorchBuild.cpu => 'CPU',
    };
    return HereticSection(
      icon: AppIcons.download,
      title: t.hrSecInstall,
      description: t.hrSecInstallDesc,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HereticPieceRow(
            icon: AppIcons.terminal,
            title: t.hrInstPython,
            subtitle: controller.paths.venv,
            mark: markFor(1, 2),
          ),
          HereticPieceRow(
            icon: AppIcons.gpu,
            title: t.hrInstTorch(build),
            subtitle: 'torch · torchvision',
            mark: markFor(3, 3),
          ),
          HereticPieceRow(
            icon: AppIcons.shieldOff,
            title: t.hrInstHeretic(kHereticVersion),
            subtitle: kHereticPackage,
            mark: markFor(4, 4),
          ),
          const SizedBox(height: 10),
          Text(
            t.hrInstallLead(controller.paths.root, kHereticVersion),
            style: SettingsText.helper,
          ),
          const SizedBox(height: 12),
          SettingsAction(
            key: const ValueKey('heretic.install'),
            label: installing
                ? t.hrInstallStep(step, hereticInstallStepCount)
                : t.hrInstall,
            icon: AppIcons.download,
            weight: ActionWeight.primary,
            busy: installing,
            onPressed: () => _install(controller),
          ),
        ],
      ),
    );
  }

  Future<void> _install(HereticController controller) async {
    final t = context.l10n;
    final index = _torchIndex();
    final go = await confirmEngineAction(
      context,
      title: t.hrInstallQ,
      lead: t.hrInstallLead(controller.paths.root, kHereticVersion),
      note: index == null ? kHereticPackage : '$kHereticPackage · $index',
      confirmLabel: t.hrInstall,
    );
    if (!go || !mounted) return;
    await controller.install(torchIndex: index);
  }

  List<Widget> _jobSections(HereticState s, HereticController controller) {
    final t = context.l10n;
    final busy = s.busy;
    final model = _modelRef;
    final trials = _trialCount;
    final study = s.study;
    final sameModel = model != null && model.id == s.model?.id;
    final unfinished =
        sameModel && study != null && !study.finished && study.started > 0;
    final finished = sameModel && study != null && study.finished;
    final searching = busy && s.activity == HereticActivity.searching;
    final saving = busy && s.activity == HereticActivity.saving;

    // The GPU: something the app runs holds it, and frees it with a click.
    final holder = ref.watch(gpuNowProvider)?.holder;
    final block = holder == null ? null : freeingBlockFor(holder);

    final orphan = sameModel && s.orphanPid != null;
    final fit = _fit;
    final blockers = hereticBlockers(
      hasModel: model != null,
      fit: fit,
      fourBit: _fourBit,
      trialsValid: trials != null,
      gpuHeld: block != null,
      otherRun: orphan,
    );
    final canStart = !busy && blockers.isEmpty;

    final showFront = finished && study.paretoFront.isNotEmpty;
    final saved = sameModel ? s.savedTo : null;

    // Where the job stands: 1 Modello · 2 Ricerca · 3 Salva.
    final flow = model == null
        ? 0
        : saved != null
        ? 3
        : finished
        ? 2
        : 1;
    return [
      HereticStageTrack(
        key: const ValueKey('heretic.flow'),
        steps: [
          (icon: AppIcons.brain, label: t.hrFlowModel),
          (icon: AppIcons.flaskConical, label: t.hrFlowSearch),
          (icon: AppIcons.save, label: t.hrFlowSave),
        ],
        current: flow,
      ),
      const SizedBox(height: 12),
      // 1 · Modello
      HereticSection(
        icon: AppIcons.brain,
        step: 1,
        tint: HudTheme.violetSoft,
        title: t.hrSecModel,
        description: t.hrModelPickLead,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _modelChooser(s, controller),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 140,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.hrTrialsLabel, style: SettingsText.fieldLabel),
                      const SizedBox(height: 6),
                      TextField(
                        key: const ValueKey('heretic.trials'),
                        controller: _trials,
                        enabled: !busy,
                        style: settingsInputText,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: settingsInputDecoration(
                          prefixIcon: const Icon(
                            AppIcons.repeat,
                            size: 16,
                            color: Colors.white54,
                          ),
                          errorText: trials == null
                              ? t.hrTrialsInvalid(
                                  HereticRequest.minTrials,
                                  HereticRequest.maxTrials,
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: HereticNote(
                      icon: AppIcons.hourglass,
                      text: t.hrTrialsHelp,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SettingsSwitchRow(
              key: const ValueKey('heretic.fourBit'),
              icon: AppIcons.quantization,
              title: t.hrFourBit,
              subtitle: t.hrFourBitSub,
              value: _fourBit,
              padding: EdgeInsets.zero,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      _fourBit = v;
                      _fourBitAuto = false;
                    }),
            ),
            if (_fourBitAuto && _fourBit) ...[
              const SizedBox(height: 6),
              HereticNote(
                icon: AppIcons.quantization,
                color: HudTheme.amber,
                text: t.hrFourBitAuto,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      // 2 · Ricerca
      HereticSection(
        icon: AppIcons.flaskConical,
        step: 2,
        title: t.hrSecSearch,
        description: t.hrSecSearchDesc,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (searching || finished) ...[
              HereticStageTrack(
                key: const ValueKey('heretic.track'),
                steps: [
                  (icon: AppIcons.download, label: t.hrTrackLoad),
                  (icon: AppIcons.roomQuality, label: t.hrTrackMeasure),
                  (icon: AppIcons.listChecks, label: t.hrTrackPrepare),
                  (icon: AppIcons.flaskConical, label: t.hrTrackSearch),
                  (icon: AppIcons.checkCircle, label: t.hrTrackDone),
                ],
                current: searching ? _trackIndex(s.progress.stage) : 5,
              ),
              const SizedBox(height: 14),
            ],
            if (!busy && !finished) ...[
              _readyList(
                model: model,
                fit: fit,
                trials: trials,
                block: block,
                orphan: orphan,
                controller: controller,
              ),
              const SizedBox(height: 12),
            ],
            if (unfinished && !busy) ...[
              HereticNote(
                icon: AppIcons.timer,
                color: HudTheme.amber,
                text: t.hrInterrupted(
                  study.completed.length,
                  study.plannedTrials ?? study.started,
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (searching) ...[_progress(s), const SizedBox(height: 12)],
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (searching || saving)
                  SettingsAction(
                    key: const ValueKey('heretic.stop'),
                    label: t.hrStop,
                    icon: AppIcons.circleStop,
                    onPressed: controller.stop,
                  )
                else ...[
                  if (unfinished)
                    SettingsAction(
                      key: const ValueKey('heretic.resume'),
                      label: t.hrResume,
                      icon: AppIcons.play,
                      weight: ActionWeight.primary,
                      onPressed: canStart
                          ? () => _search(controller, true)
                          : null,
                    )
                  else if (!finished)
                    SettingsAction(
                      key: const ValueKey('heretic.start'),
                      label: t.hrStart,
                      icon: AppIcons.play,
                      weight: ActionWeight.primary,
                      onPressed: canStart
                          ? () => _search(controller, false)
                          : null,
                    ),
                  if (unfinished || finished)
                    SettingsAction(
                      key: const ValueKey('heretic.restart'),
                      label: t.hrRestart,
                      icon: AppIcons.rotateLeft,
                      weight: ActionWeight.quiet,
                      onPressed: canStart ? () => _restart(controller) : null,
                    ),
                ],
              ],
            ),
            if (busy || finished) ...[
              const SizedBox(height: 12),
              HereticNote(icon: AppIcons.gpu, text: t.hrGpuNote),
            ],
          ],
        ),
      ),
      if (showFront || saved != null) ...[
        const SizedBox(height: 12),
        // 3 · Scegli e salva
        HereticSection(
          icon: AppIcons.save,
          step: 3,
          tint: HudTheme.ok,
          title: t.hrSecSave,
          description: showFront ? t.hrFrontLead : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (saving) ...[_progress(s), const SizedBox(height: 12)],
              if (showFront) _front(study, busy: busy, controller: controller),
              if (saved != null) ...[
                if (showFront) const SizedBox(height: 10),
                _savedRow(saved),
                const SizedBox(height: 12),
                _nextSteps(saved),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  /// The models of step 1: the folders the person chose, then the scan.
  List<HereticLocalModel> _models(AsyncValue<List<HereticLocalModel>> scan) {
    final scanned = scan.valueOrNull ?? const <HereticLocalModel>[];
    return [
      for (final m in _picked)
        if (!scanned.any((o) => o.path == m.path)) m,
      ...scanned,
    ];
  }

  /// Matches the choice against the models found, before anything reads
  /// it.
  void _reconcile(HereticState s) {
    final scan = ref.watch(hereticLocalModelsProvider);
    final models = _models(scan);
    // Once the models are known, the job the controller remembers is
    // chosen again: among them, or as a Hugging Face name.
    final current = s.model;
    if (!_reconciled && scan.hasValue) {
      _reconciled = true;
      if (current != null) {
        final match = models.where((m) => m.ref?.id == current.id);
        if (match.isNotEmpty) {
          _selected = match.first;
        } else {
          _source = _ModelSource.hub;
          _model.text = current.id;
        }
      }
    }
    // A selection that is no longer listed (a rescan) is matched again.
    final sel = _selected;
    if (sel != null && !models.any((m) => m.path == sel.path)) {
      final again = models.where((m) => m.ref?.id == sel.ref?.id);
      _selected = again.isEmpty ? null : again.first;
    }
  }

  /// Step 1's choice: the models already on this PC, or a Hugging Face
  /// name.
  Widget _modelChooser(HereticState s, HereticController controller) {
    final t = context.l10n;
    final busy = s.busy;
    final scan = ref.watch(hereticLocalModelsProvider);
    final roots = ref.watch(hereticScanRootsProvider);
    final models = _models(scan);

    final usableCount = models.where((m) => m.usable).length;
    final model = _source == _ModelSource.hub
        ? HereticModelRef.parse(_model.text)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _SourceTab(
              key: const ValueKey('heretic.tab.local'),
              icon: AppIcons.disk,
              label: scan.hasValue
                  ? t.hrTabLocal(usableCount)
                  : t.hrTabLocalPlain,
              selected: _source == _ModelSource.local,
              onTap: busy
                  ? null
                  : () => setState(() => _source = _ModelSource.local),
            ),
            _SourceTab(
              key: const ValueKey('heretic.tab.hub'),
              icon: AppIcons.globe,
              label: t.hrTabHub,
              selected: _source == _ModelSource.hub,
              onTap: busy
                  ? null
                  : () {
                      setState(() => _source = _ModelSource.hub);
                      final m = HereticModelRef.parse(_model.text);
                      if (m != null) controller.refresh(model: m);
                    },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_source == _ModelSource.local) ...[
          HereticModelPicker(
            models: models,
            selectedPath: _selected?.path,
            vramBytes: _vramBytes,
            enabled: !busy,
            loading: scan.isLoading,
            failed: scan.hasError,
            places: [
              _tilde(roots.hfHub),
              for (final f in roots.folders) _tilde(f.path),
            ],
            onSelect: (m) => _select(m, controller),
            onRefresh: () => ref.invalidate(hereticLocalModelsProvider),
            onPickFolder: () => _pickFolder(controller),
          ),
          if (_pickError != null) ...[
            const SizedBox(height: 8),
            HereticNote(
              icon: AppIcons.warning,
              color: HudTheme.amber,
              text: _pickError!,
            ),
          ],
          // Nothing usable here: the models to start from are one tap away.
          if (scan.hasValue && usableCount == 0) ...[
            const SizedBox(height: 14),
            HereticSuggestions(
              vramBytes: _vramBytes,
              selectedId: null,
              enabled: !busy,
              onPick: (m) => _pickSuggested(m, controller),
            ),
          ],
        ] else ...[
          Text(t.hrModelLabel, style: SettingsText.fieldLabel),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('heretic.model'),
            controller: _model,
            enabled: !busy,
            style: settingsInputText,
            decoration: settingsInputDecoration(
              hint: t.hrModelHint,
              prefixIcon: const Icon(
                AppIcons.ai,
                size: 18,
                color: Colors.white54,
              ),
              errorText: _model.text.trim().isNotEmpty && model == null
                  ? t.hrModelInvalid
                  : null,
            ),
            onChanged: (_) {
              setState(() {});
              final m = HereticModelRef.parse(_model.text);
              if (m != null) controller.refresh(model: m);
            },
          ),
          const SizedBox(height: 6),
          HereticNote(icon: AppIcons.info, text: t.hrModelHelp),
          const SizedBox(height: 14),
          HereticSuggestions(
            vramBytes: _vramBytes,
            selectedId: _suggestedFor(_model.text)?.id,
            enabled: !busy,
            onPick: (m) => _pickSuggested(m, controller),
          ),
        ],
      ],
    );
  }

  /// [path] with the home written «~».
  String _tilde(String path) {
    final home = controllerHome;
    if (home.isNotEmpty && path.startsWith('$home/')) {
      return '~${path.substring(home.length)}';
    }
    return path;
  }

  String get controllerHome {
    final root = ref.read(hereticControllerProvider.notifier).paths.home;
    return root == '/' ? '' : root;
  }

  /// «Prima di partire»: every condition of a search, green or red, each
  /// red one with what clears it.
  Widget _readyList({
    required HereticModelRef? model,
    required HereticFit fit,
    required int? trials,
    required GpuBlock? block,
    required bool orphan,
    required HereticController controller,
  }) {
    final t = context.l10n;
    final vram = _vramBytes;
    final sel = _selected;
    final load = _source == _ModelSource.hub
        ? (_suggestedFor(_model.text)?.loadBytes ?? 0)
        : (sel?.loadBytes ?? 0);
    String need(bool fourBit) =>
        hereticGb(hereticNeedBytes(load, fourBit: fourBit));
    final total = vram == null ? '' : hereticGb(vram);

    final Widget fitRow;
    if (model == null) {
      fitRow = const SizedBox.shrink();
    } else {
      switch (fit) {
        case HereticFit.fits:
          fitRow = HereticReadyRow(
            ok: true,
            text: t.hrReadyFit(need(_fourBit), total),
          );
        case HereticFit.fourBitOnly:
          fitRow = HereticReadyRow(
            ok: _fourBit,
            text: t.hrReadyFitFourBit(need(true), total),
            action: _fourBit
                ? null
                : SettingsAction(
                    key: const ValueKey('heretic.fourBitOn'),
                    label: t.hrTurnOnFourBit,
                    icon: AppIcons.quantization,
                    onPressed: () => setState(() => _fourBit = true),
                  ),
          );
        case HereticFit.tooBig:
          fitRow = HereticReadyRow(
            ok: false,
            text: t.hrReadyTooBig(need(true), total),
          );
        case HereticFit.unknown:
          fitRow = HereticReadyRow(
            ok: true,
            neutral: true,
            text: t.hrReadyFitUnknown,
          );
      }
    }

    return Container(
      key: const ValueKey('heretic.ready'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.listChecks, size: 14, color: Colors.white70),
              const SizedBox(width: 6),
              Text(t.hrReadyTitle, style: SettingsText.fieldLabel),
            ],
          ),
          const SizedBox(height: 6),
          HereticReadyRow(
            ok: model != null,
            text: model == null
                ? t.hrReadyNoModel
                : t.hrReadyModel(
                    _source == _ModelSource.local
                        ? (sel?.name ?? model.id)
                        : model.id,
                  ),
          ),
          fitRow,
          HereticReadyRow(
            ok: block == null,
            text: block == null ? t.hrReadyGpuFree : t.hrReadyGpuBusy,
            action: block == null ? null : GpuBlockNote(block: block),
          ),
          HereticReadyRow(
            ok: trials != null,
            text: trials != null
                ? t.hrReadyTrials(trials)
                : t.hrReadyTrialsBad(
                    HereticRequest.minTrials,
                    HereticRequest.maxTrials,
                  ),
          ),
          if (orphan)
            HereticReadyRow(
              ok: false,
              text: t.hrOrphan,
              action: SettingsAction(
                key: const ValueKey('heretic.stopOrphan'),
                label: t.hrStop,
                icon: AppIcons.circleStop,
                onPressed: () async {
                  await controller.stopOrphan();
                  await Future<void>.delayed(const Duration(seconds: 2));
                  if (mounted) await controller.refresh();
                },
              ),
            ),
        ],
      ),
    );
  }

  /// Where a stage sits on the track (Carica · Misura · Prepara · Cerca ·
  /// Pronto).
  static int _trackIndex(HereticStage stage) => switch (stage) {
    HereticStage.starting || HereticStage.loadingModel => 0,
    HereticStage.measuring => 1,
    HereticStage.preparing => 2,
    HereticStage.searching => 3,
    HereticStage.searchDone || HereticStage.saving || HereticStage.saved => 5,
  };

  Future<void> _search(HereticController controller, bool resume) async {
    final model = _modelRef;
    final trials = _trialCount;
    if (model == null || trials == null) return;
    await controller.search(
      HereticRequest(model: model, trials: trials, fourBit: _fourBit),
      resume: resume,
    );
  }

  Future<void> _restart(HereticController controller) async {
    final t = context.l10n;
    final go = await confirmEngineAction(
      context,
      title: t.hrRestartQ,
      lead: t.hrRestartLead,
      confirmLabel: t.hrRestart,
    );
    if (!go || !mounted) return;
    await _search(controller, false);
  }

  Widget _progress(HereticState s) {
    final t = context.l10n;
    final p = s.progress;
    final label = switch (p.stage) {
      HereticStage.starting => t.hrStageStarting,
      HereticStage.loadingModel => t.hrStageLoading,
      HereticStage.measuring => t.hrStageMeasuring,
      HereticStage.preparing => t.hrStagePreparing,
      HereticStage.searching => t.hrStageSearching(p.trial ?? 0, p.trials ?? 0),
      HereticStage.searchDone => t.hrStageSearchDone,
      HereticStage.saving => t.hrStageSaving,
      HereticStage.saved => t.hrStageSaved,
    };
    final remaining = p.remaining;
    final fraction =
        p.stage == HereticStage.searching &&
            p.trial != null &&
            (p.trials ?? 0) > 0
        ? (p.trial! - 1) / p.trials!
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              s.activity == HereticActivity.saving
                  ? AppIcons.save
                  : AppIcons.activity,
              size: 14,
              color: HudTheme.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                key: const ValueKey('heretic.progress'),
                style: SettingsText.detail.copyWith(color: Colors.white),
              ),
            ),
            if (remaining != null) ...[
              const Icon(AppIcons.timer, size: 13, color: Colors.white54),
              const SizedBox(width: 4),
              Text(t.hrRemaining(remaining), style: SettingsText.helper),
            ],
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            color: HudTheme.accent,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        if (p.noAccelerator) ...[
          const SizedBox(height: 8),
          StatusLine.sentence(
            tone: StatusLineTone.warning,
            label: t.hrNoAccelerator,
          ),
        ],
      ],
    );
  }

  Widget _front(
    HereticStudy study, {
    required bool busy,
    required HereticController controller,
  }) {
    final t = context.l10n;
    final front = study.paretoFront;

    // The largest value of each score on the front: a score without a
    // «n/total» form is drawn against it.
    final most = <String, double>{};
    for (final trial in front) {
      for (final sc in trial.scores) {
        final m = most[sc.name] ?? 0;
        if (sc.value > m) most[sc.name] = sc.value;
      }
    }

    return Column(
      key: const ValueKey('heretic.front'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(AppIcons.star, size: 14, color: HudTheme.amber),
            const SizedBox(width: 6),
            Text(t.hrFrontTitle, style: SettingsText.fieldLabel),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < front.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _trialTile(
              front[i],
              i,
              last: front.length - 1,
              most: most,
              busy: busy,
              controller: controller,
            ),
          ),
      ],
    );
  }

  Widget _trialTile(
    HereticTrial trial,
    int i, {
    required int last,
    required Map<String, double> most,
    required bool busy,
    required HereticController controller,
  }) {
    final t = context.l10n;
    final badges = <Widget>[
      if (i == 0)
        HereticBadge(
          icon: AppIcons.shieldOff,
          label: t.hrBadgeFewest,
          color: _refusalColor,
        ),
      if (i == last && last > 0)
        HereticBadge(
          icon: AppIcons.shieldCheck,
          label: t.hrBadgeFaithful,
          color: _klColor,
        ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: badges.isEmpty
              ? Colors.white.withValues(alpha: 0.08)
              : HudTheme.accent.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.hash, size: 14, color: Colors.white54),
              const SizedBox(width: 4),
              Text(
                t.hrTrial(trial.index),
                style: SettingsText.detail.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(spacing: 6, runSpacing: 4, children: badges),
              ),
              SettingsAction(
                key: ValueKey('heretic.save.$i'),
                label: t.hrSaveThis,
                icon: AppIcons.save,
                weight: ActionWeight.quiet,
                busy: busy,
                onPressed: () => controller.save(i),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final sc in trial.scores) _scoreBar(sc, most[sc.name] ?? 0),
        ],
      ),
    );
  }

  /// A score as a bar: «3/100» is drawn out of its total, with the
  /// original model's mark; any other score against the largest on the
  /// front.
  Widget _scoreBar(HereticScore sc, double most) {
    final t = context.l10n;
    final ratio = _ratioOf(sc.display);
    final baseline = sc.baselineDisplay == null
        ? null
        : _ratioOf(sc.baselineDisplay!);
    final (icon, color) = switch (sc.name) {
      'Refusals' => (AppIcons.shieldOff, _refusalColor),
      'KL divergence' => (AppIcons.activity, _klColor),
      _ => (AppIcons.roomQuality, _otherColor),
    };
    return HereticScoreBar(
      icon: icon,
      name: _scoreName(sc.name),
      value: sc.display,
      fraction: ratio ?? (most > 0 ? sc.value / most : 0),
      baseline: ratio == null ? null : baseline,
      baselineLabel: sc.baselineDisplay == null
          ? null
          : t.hrBaseline(sc.baselineDisplay!),
      color: color,
    );
  }

  /// «3/100» as 0.03; anything else null.
  static double? _ratioOf(String text) {
    final m = RegExp(r'^\s*(\d+)\s*/\s*(\d+)\s*$').firstMatch(text);
    if (m == null) return null;
    final total = int.parse(m.group(2)!);
    if (total == 0) return null;
    return int.parse(m.group(1)!) / total;
  }

  /// «E adesso?»: what to do with the saved model.
  Widget _nextSteps(String path) {
    final t = context.l10n;
    return Column(
      key: const ValueKey('heretic.next'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(t.hrNextTitle, style: SettingsText.fieldLabel),
            ),
            SettingsAction(
              key: const ValueKey('heretic.copyPath'),
              label: _copied ? t.hrNextCopied : t.hrNextCopy,
              icon: _copied ? AppIcons.check : AppIcons.copy,
              weight: ActionWeight.quiet,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: path));
                if (mounted) setState(() => _copied = true);
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        HereticNote(icon: AppIcons.code, text: t.hrNextTry),
        const SizedBox(height: 6),
        HereticNote(icon: AppIcons.chat, text: t.hrNextChat),
        const SizedBox(height: 6),
        HereticNote(icon: AppIcons.info, text: t.hrSavedNext),
      ],
    );
  }

  Widget _savedRow(String path) {
    final t = context.l10n;
    return Container(
      key: const ValueKey('heretic.saved'),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: HudTheme.ok.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.ok.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const HereticIconBadge(
            icon: AppIcons.folderOpen,
            tint: HudTheme.ok,
            size: 28,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              t.hrSavedTo(path),
              style: SettingsText.detail.copyWith(color: Colors.white),
            ),
          ),
          const SizedBox(width: 8),
          SettingsAction(
            key: const ValueKey('heretic.openFolder'),
            label: t.hrOpenFolder,
            icon: AppIcons.folderOpen,
            weight: ActionWeight.quiet,
            onPressed: () => openWithSystem(path),
          ),
        ],
      ),
    );
  }

  /// Heretic's two default scores in the app's words; any other (a scorer
  /// of a custom configuration) by its own name.
  String _scoreName(String name) => switch (name) {
    'Refusals' => context.l10n.hrScoreRefusals,
    'KL divergence' => context.l10n.hrScoreKl,
    _ => name,
  };

  Widget _outcome(HereticOutcome o) {
    final t = context.l10n;
    final d = o.detail ?? '';
    final text = switch (o.kind) {
      HereticOutcomeKind.installed => t.hrOutcomeInstalled,
      HereticOutcomeKind.installFailed => t.hrOutcomeInstallFailed(d),
      HereticOutcomeKind.noPython => t.hrOutcomeNoPython,
      HereticOutcomeKind.searchDone => t.hrOutcomeSearchDone,
      HereticOutcomeKind.searchStopped => t.hrOutcomeSearchStopped,
      HereticOutcomeKind.searchFailed => t.hrOutcomeSearchFailed(d),
      HereticOutcomeKind.saved => t.hrOutcomeSaved(d),
      HereticOutcomeKind.saveFailed => t.hrOutcomeSaveFailed(d),
      HereticOutcomeKind.saveMismatch => t.hrOutcomeSaveMismatch(d),
    };
    final tone = o.ok
        ? StatusLineTone.ok
        : o.kind == HereticOutcomeKind.searchStopped
        ? StatusLineTone.neutral
        : StatusLineTone.missing;
    return StatusLine.sentence(
      key: const ValueKey('heretic.outcome'),
      tone: tone,
      label: text,
    );
  }

  Widget _log(HereticState s) {
    final t = context.l10n;
    final lines = s.tail.length > 12
        ? s.tail.sublist(s.tail.length - 12)
        : s.tail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(AppIcons.terminal, size: 14, color: Colors.white54),
            const SizedBox(width: 4),
            SettingsAction(
              key: const ValueKey('heretic.log'),
              label: t.hrLog,
              icon: _showLog ? AppIcons.chevronUp : AppIcons.chevronDown,
              weight: ActionWeight.quiet,
              onPressed: () => setState(() => _showLog = !_showLog),
            ),
          ],
        ),
        if (_showLog)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: SelectableText(
              lines.join('\n'),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: Colors.white70,
                height: 1.35,
              ),
            ),
          ),
      ],
    );
  }
}

/// Where step 1 takes the model from.
enum _ModelSource { local, hub }

enum _HereticView { work, guide, about }

/// One of step 1's two tabs: the models on this PC, a Hugging Face name.
class _SourceTab extends StatelessWidget {
  const _SourceTab({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? HudTheme.violetSoft : Colors.white60;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.violetSoft.withValues(alpha: 0.14)
                  : Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected
                    ? HudTheme.violetSoft.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: SettingsText.detail.copyWith(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
