import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../../core/local_services/local_services.dart';
import '../../../../../core/lophius/lophius.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart' show Accel;
import '../../../../../core/platform/host_os.dart';
import '../../../../../core/platform/system_open.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/theme/glass_chips.dart';
import '../../../../../core/widgets/install/system_install_banner.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../connections/local_services/local_web_screen.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/heretic_models_provider.dart';
import '../../../providers/lophius_controller.dart';
import '../../../providers/machine_providers.dart';
import '../../settings_action.dart';
import '../../settings_card.dart';
import '../../settings_input.dart';
import '../../settings_status_line.dart';
import '../../status_pill.dart';
import '../heretic/heretic_parts.dart';

/// Shows Lophius's notebook: inside the app on Linux, in the system's
/// browser elsewhere, where the app has no web view. A fake in tests.
final lophiusPageOpenerProvider =
    Provider<Future<void> Function(BuildContext context, Uri page)>((ref) {
      if (ref.watch(hostOsProvider) == HostOs.linux) {
        final service = kLocalServices.firstWhere((s) => s.id == 'lophius');
        return (context, page) =>
            openLocalPage(context, service, url: page, browserUrl: page);
      }
      final browser = ref.watch(localPageBrowserProvider);
      return (_, page) => browser(page);
    });

/// Lophius's card in the Motore tab, group «OFFICINA DEI MODELLI» (spec
/// 2026-12-22-lophius-design): install it, choose a model, open the
/// notebook on it and close it. Everything goes through
/// [lophiusControllerProvider]; the card only draws and asks. Folded to its
/// header, like Heretic's beside it, until it works or has something to say.
class LophiusCard extends ConsumerStatefulWidget {
  const LophiusCard({super.key});

  @override
  ConsumerState<LophiusCard> createState() => _LophiusCardState();
}

class _LophiusCardState extends ConsumerState<LophiusCard> {
  final _model = TextEditingController(text: kLophiusFirstModel);

  /// The reader's choice to open or fold; null until they make one.
  bool? _open;

  @override
  void initState() {
    super.initState();
    final current = ref.read(lophiusControllerProvider).model;
    if (current != null) _model.text = current;
    Future.microtask(
      () => ref.read(lophiusControllerProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  /// PyTorch for this machine; null where it has none, or while the machine
  /// is still being read.
  LophiusTorch? _torch() {
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    if (profile == null) return null;
    return lophiusTorchFor(
      ref.watch(hostOsProvider),
      rocm: profile.accels.contains(Accel.rocm),
      cuda: profile.accels.contains(Accel.cuda),
      metal: profile.accels.contains(Accel.metal),
      rocmLabel: profile.accelLabel,
    );
  }

  Future<void> _openOn(String model, LophiusTorch? torch) async {
    final t = context.l10n;
    final page = await ref
        .read(lophiusControllerProvider.notifier)
        .open(
          model,
          text: LophiusNotebookText(
            intro: t.lophiusNbIntro,
            model: t.lophiusNbModel,
            prompts: t.lophiusNbPrompts,
            chat: t.lophiusNbChat,
          ),
          usesCard: torch?.gpu ?? true,
        );
    if (page == null || !mounted) return;
    await ref.read(lophiusPageOpenerProvider)(context, page);
  }

  Future<void> _pickFolder() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: context.l10n.lophiusPickFolder,
    );
    if (path != null && mounted) setState(() => _model.text = path);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = ref.watch(lophiusControllerProvider);
    final pill = s.isOpen
        ? StatusPill(label: t.lophiusStateOpen, tone: StatusTone.busy)
        : s.busy
        ? StatusPill(label: t.lophiusStateBusy, tone: StatusTone.busy)
        : s.installed
        ? StatusPill(
            label: t.lophiusStateReady(s.installedVersion!),
            tone: StatusTone.ok,
          )
        : StatusPill(label: t.lophiusStateMissing, tone: StatusTone.idle);
    final open = _open ?? (s.busy || s.last != null);

    return SettingsCard(
      key: const ValueKey('lophius.card'),
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('lophius.fold'),
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _open = !open),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SettingsCardHeader(
                          badge: true,
                          icon: AppIcons.packageSearch,
                          title: 'Lophius',
                          subtitle: t.lophiusSubtitle,
                        ),
                      ),
                      const SizedBox(width: 12),
                      pill,
                      const SizedBox(width: 12),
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
                  ),
                ),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _body(s),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _body(LophiusState s) {
    final t = context.l10n;
    final torch = _torch();
    final profileRead = ref.watch(machineProfileProvider).hasValue;
    final paths = ref.read(lophiusControllerProvider.notifier).paths;
    return [
      if (s.checked)
        if (!s.installed)
          if (profileRead && torch == null)
            HereticNote(
              key: const ValueKey('lophius.noTorch'),
              icon: AppIcons.warning,
              color: HudTheme.amber,
              text: t.lophiusNoTorch,
            )
          else
            _installSection(s, torch, paths)
        else
          _modelSection(s, torch),
      if (s.last != null) ...[const SizedBox(height: 12), _outcome(s.last!)],
      const SizedBox(height: 12),
      HereticNote(icon: AppIcons.gpu, text: t.lophiusCardNote),
      const SizedBox(height: 6),
      HereticNote(icon: AppIcons.globe, text: t.lophiusNetNote),
      const SizedBox(height: 6),
      HereticNote(
        icon: AppIcons.license,
        text: t.lophiusLicence(kLophiusVersion),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          SettingsAction(
            key: const ValueKey('lophius.site'),
            label: t.lophiusSite,
            icon: AppIcons.globe,
            weight: ActionWeight.quiet,
            onPressed: () => launchUrl(
              Uri.parse('https://github.com/p-e-w/lophius'),
              mode: LaunchMode.externalApplication,
            ),
          ),
          if (s.installed)
            SettingsAction(
              key: const ValueKey('lophius.notebooks'),
              label: t.lophiusNotebooks,
              icon: AppIcons.folderOpen,
              weight: ActionWeight.quiet,
              onPressed: () => openWithSystem(paths.notebooks),
            ),
          if (s.installed || s.busy || s.last != null)
            SettingsAction(
              key: const ValueKey('lophius.log'),
              label: t.lophiusLog,
              icon: AppIcons.terminal,
              weight: ActionWeight.quiet,
              onPressed: () => openWithSystem(paths.log),
            ),
        ],
      ),
    ];
  }

  Widget _installSection(
    LophiusState s,
    LophiusTorch? torch,
    LophiusPaths paths,
  ) {
    final t = context.l10n;
    final installing = s.activity == LophiusActivity.installing;
    // Steps 1-2 make the environment, 3 PyTorch, 4 Lophius.
    HereticMark? markFor(int first, int last) => !installing
        ? null
        : s.installStep > last
        ? HereticMark.done
        : s.installStep >= first
        ? HereticMark.current
        : HereticMark.pending;
    return HereticSection(
      icon: AppIcons.download,
      title: t.lophiusInstallTitle,
      description: t.lophiusInstallLead(paths.root),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HereticPieceRow(
            icon: AppIcons.terminal,
            title: t.lophiusPieceEnv,
            subtitle: paths.venv,
            mark: markFor(1, 2),
          ),
          HereticPieceRow(
            icon: AppIcons.gpu,
            title: t.lophiusPieceTorch(torch?.label ?? '…'),
            subtitle: 'torch · torchvision',
            mark: markFor(3, 3),
          ),
          HereticPieceRow(
            icon: AppIcons.packageSearch,
            title: 'Lophius · JupyterLab',
            subtitle: kLophiusPackages.take(2).join(' · '),
            mark: markFor(4, 4),
          ),
          const SizedBox(height: 12),
          SettingsAction(
            key: const ValueKey('lophius.install'),
            label: installing
                ? t.lophiusInstalling(s.installStep, lophiusInstallStepCount)
                : t.lophiusInstall,
            icon: AppIcons.download,
            weight: ActionWeight.primary,
            busy: installing,
            onPressed: torch == null
                ? null
                : () => ref
                      .read(lophiusControllerProvider.notifier)
                      .install(torch),
          ),
        ],
      ),
    );
  }

  Widget _modelSection(LophiusState s, LophiusTorch? torch) {
    final t = context.l10n;
    final controller = ref.read(lophiusControllerProvider.notifier);
    if (s.busy) {
      final model = s.model ?? '';
      return HereticSection(
        icon: AppIcons.brain,
        tint: HudTheme.violetSoft,
        title: switch (s.activity) {
          LophiusActivity.waiting => t.lophiusWaiting,
          LophiusActivity.closing => t.lophiusClosing,
          LophiusActivity.open => t.lophiusOpenOn(model),
          _ => t.lophiusStarting,
        },
        description: s.isOpen ? t.lophiusRunHint : null,
        trailing: ModelMark(model: model, size: 24),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            if (s.isOpen)
              SettingsAction(
                key: const ValueKey('lophius.show'),
                label: t.lophiusShow,
                icon: AppIcons.bookOpen,
                weight: ActionWeight.primary,
                onPressed: () =>
                    ref.read(lophiusPageOpenerProvider)(context, s.page!),
              ),
            SettingsAction(
              key: const ValueKey('lophius.close'),
              label: s.isOpen ? t.lophiusClose : t.commonCancel,
              icon: AppIcons.circleStop,
              busy: s.activity == LophiusActivity.closing,
              onPressed: controller.close,
            ),
          ],
        ),
      );
    }

    final parsed = parseLophiusModel(_model.text, ref.watch(hostOsProvider));
    final local = ref.watch(hereticLocalModelsProvider).valueOrNull ?? const [];
    // The first look, then what is already on this machine.
    final choices = <String>{
      kLophiusFirstModel,
      for (final m in local)
        if (m.usable) m.ref!.id,
    }.take(7);
    return HereticSection(
      icon: AppIcons.brain,
      tint: HudTheme.violetSoft,
      title: t.lophiusModelTitle,
      description: t.lophiusModelLead,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('lophius.model'),
            controller: _model,
            style: settingsInputText,
            decoration: settingsInputDecoration(
              prefixIcon: Padding(
                padding: const EdgeInsets.all(12),
                child: ModelMark(
                  model: _model.text,
                  fallback: const Icon(
                    AppIcons.brain,
                    size: 16,
                    color: Colors.white54,
                  ),
                ),
              ),
              errorText: parsed == null && _model.text.trim().isNotEmpty
                  ? t.lophiusModelInvalid
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          GlassChipTheme(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final id in choices)
                  ActionChip(
                    key: ValueKey('lophius.choice.$id'),
                    avatar: ModelMark(
                      model: id,
                      fallback: const Icon(AppIcons.brain, size: 14),
                    ),
                    label: Text(id.split(RegExp(r'[/\\]')).last),
                    tooltip: id,
                    onPressed: () => setState(() => _model.text = id),
                  ),
                SettingsAction(
                  key: const ValueKey('lophius.pickFolder'),
                  label: t.lophiusPickFolder,
                  icon: AppIcons.folderOpen,
                  weight: ActionWeight.quiet,
                  onPressed: _pickFolder,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SettingsAction(
              key: const ValueKey('lophius.open'),
              label: t.lophiusOpen,
              icon: AppIcons.play,
              weight: ActionWeight.primary,
              onPressed: parsed == null ? null : () => _openOn(parsed, torch),
            ),
          ),
        ],
      ),
    );
  }

  Widget _outcome(LophiusOutcome o) {
    final t = context.l10n;
    final why = o.detail ?? '';
    void again() => ref.read(lophiusControllerProvider.notifier).refresh();
    // A piece of the system is missing: the way to get it on this one.
    if (o.kind == LophiusOutcomeKind.noPython) {
      return SystemInstallBanner(
        id: 'python3',
        name: 'Python',
        message: t.lophiusNoPython,
        onInstalled: again,
      );
    }
    if (o.kind == LophiusOutcomeKind.noVenv) {
      return SystemInstallBanner(
        id: 'python3-venv',
        name: 'python3-venv',
        message: t.lophiusNoVenv,
        onInstalled: again,
      );
    }
    return StatusLine.sentence(
      key: const ValueKey('lophius.outcome'),
      tone: o.ok ? StatusLineTone.ok : StatusLineTone.missing,
      label: switch (o.kind) {
        LophiusOutcomeKind.installed => t.lophiusInstalled,
        LophiusOutcomeKind.installFailed => t.lophiusInstallFailed(why),
        LophiusOutcomeKind.noPython => t.lophiusNoPython,
        LophiusOutcomeKind.noVenv => t.lophiusNoVenv,
        LophiusOutcomeKind.openFailed => t.lophiusOpenFailed(why),
        LophiusOutcomeKind.portBusy => t.lophiusPortBusy(why),
        LophiusOutcomeKind.cardRefused => why,
        LophiusOutcomeKind.endedAlone => t.lophiusEndedAlone(why),
      },
    );
  }
}
