import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/ds4_model.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/model_brand.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/ds4_models_provider.dart';
import '../../providers/engine_controller.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/local_server_providers.dart';
import '../settings_text.dart';
import 'engine_confirm.dart';
import 'engine_model_menu.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The model DS4 loads, as a large menu in the engine card, like Qwen's
/// GGUF menu.
///
/// DS4 (DwarfStar) runs DeepSeek, GLM and Qwen, not only DeepSeek (the
/// user, 2026-11-20). The menu lists the GGUFs in DS4's `gguf/` folder to
/// choose from, then the rest of DwarfStar's catalog, greyed, with the
/// command that downloads each. Closed, it shows the model DS4 holds (from
/// `/v1/models`) or, with DS4 off, the one that starts next. Picking one
/// saves it; with DS4 up holding another model it restarts DS4 with the
/// pick through the engine controller (its wait and its lock), asking
/// first when DS4 has work. While the controller acts on DS4 the menu stays
/// shut and says what it is doing. Design:
/// `docs/superpowers/specs/2026-11-20-ds4-model-choice-design.md`, and
/// `2026-11-21-engine-deck-design.md` §6.1.
class Ds4ModelDropdown extends ConsumerStatefulWidget {
  const Ds4ModelDropdown({super.key});

  @override
  ConsumerState<Ds4ModelDropdown> createState() => _Ds4ModelDropdownState();
}

/// [bytes] in GiB, with the Italian comma.
String _gib(int bytes) =>
    '${(bytes / (1 << 30)).toStringAsFixed(1).replaceAll('.', ',')} GiB';

/// [archs]: the families the installed build loads, null while unknown.
List<EngineModelGroup> _groups(
  Ds4Model m,
  String fileSize,
  Set<String>? archs,
  AppLocalizations t,
) => [
  EngineModelGroup(t.emMemory, [
    EngineModelSpec(AppIcons.disk, t.emFile, fileSize),
    EngineModelSpec(AppIcons.memory, t.emMemory, m.memory),
    EngineModelSpec(AppIcons.quantization, t.emQuantization, m.quantization),
  ]),
  EngineModelGroup(t.emOnThisMachine, [
    if (archs != null)
      EngineModelSpec(
        AppIcons.binary,
        t.emInstalledBuild,
        m.loadsWith(archs) ? t.emLoadsIt : t.emDoesNotLoad,
      ),
    EngineModelSpec(AppIcons.gpu, 'ROCm', m.rocmShort),
    EngineModelSpec(AppIcons.network, t.emServerName, m.serverId),
  ]),
];

/// A GGUF on disk: its catalog entry, or its file name when the catalog
/// does not know it. One that DwarfStar does not run on ROCm, or that the
/// installed build ([archs]) does not load, shows but cannot be chosen
/// here.
EngineModelEntry _diskEntry(
  Ds4DiskModel d,
  Set<String>? archs,
  AppLocalizations t,
) {
  final size = _gib(d.bytes);
  final m = d.model;
  if (m == null) {
    final brand = modelBrandOf(d.file);
    return EngineModelEntry(
      id: 'disk.${d.file}',
      title: d.file,
      line: t.emOutsideCatalog(size),
      maker: brand?.maker,
      badge: brand?.remaker,
      groups: [
        EngineModelGroup(t.emMemory, [
          EngineModelSpec(AppIcons.disk, t.emFile, size),
        ]),
      ],
    );
  }
  final runs = m.rocm != Ds4Rocm.no;
  final loads = m.loadsWith(archs);
  return EngineModelEntry(
    id: 'disk.${d.file}',
    title: m.label,
    line: '${m.quantization} · $size',
    maker: m.maker,
    groups: _groups(m, size, archs, t),
    enabled: runs && loads,
    disabledReason: !runs
        ? t.emNotHere(m.rocmLabel)
        : !loads
        ? t.emNotHereBuild
        : null,
  );
}

/// A model of the catalog that is not on disk: greyed, with the command
/// that downloads it — and, before a download of 90-430 GB, whether it
/// would run here at all.
EngineModelEntry _catalogEntry(
  Ds4Model m,
  Set<String>? archs,
  AppLocalizations t,
) => EngineModelEntry(
  id: 'catalog.${m.target}',
  title: m.label,
  line: t.emToDownload(m.diskSize),
  maker: m.maker,
  groups: _groups(m, m.diskSize, archs, t),
  enabled: false,
  disabledReason:
      '${t.emNotOnDiskCmd(m.command, m.diskSize)}'
      '${m.rocm == Ds4Rocm.no
          ? t.emWouldNotRun
          : !m.loadsWith(archs)
          ? t.emBuildTooOld
          : ''}.',
);

class _Ds4ModelDropdownState extends ConsumerState<Ds4ModelDropdown> {
  final _menu = MenuController();
  final _triggerFocus = FocusNode(debugLabel: 'ds4-model.trigger');
  Ds4DiskModel? _target;
  String? _message;
  bool _messageOk = true;

  @override
  void initState() {
    super.initState();
    // Orca hears a focused control by its semantics flag.
    _triggerFocus.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _triggerFocus.removeListener(_onFocus);
    _triggerFocus.dispose();
    super.dispose();
  }

  /// Saves [d] and, when DS4 is up holding another model, restarts it with
  /// [d] through the controller: stop, wait until the old server is gone,
  /// start (the controller reads the saved model at the start). It asks
  /// first only when DS4 has work; «Annulla» saves nothing. Nothing happens
  /// while the controller already acts on DS4.
  Future<void> _pick(
    Ds4DiskModel d,
    ({String id, String? name})? loaded,
  ) async {
    const engine = LocalAiBackend.ds4;
    if (ref.read(engineControllerProvider).activityOf(engine) != null) return;
    final controller = ref.read(engineControllerProvider.notifier);
    final up = ref.read(enginesLiveProvider).valueOrNull?.isUp(engine) ?? false;
    final running = up && loaded != null;
    // A file outside the catalog says nothing of its id: restart to be sure.
    final restart =
        running && (d.model == null || d.model!.serverId != loaded.id);
    final settings = ref.read(extendedSettingsProvider);
    if (restart) {
      final go = await confirmEngineStop(
        context,
        engine: engine,
        work: ref.read(engineRunningWorkProvider)(engine),
        settings: settings,
        restart: true,
      );
      if (!go || !mounted) return;
    }
    final now = ref.read(extendedSettingsProvider);
    if (now.ds4Model != d.file) {
      await ref
          .read(extendedSettingsProvider.notifier)
          .setSettings(now.copyWith(ds4Model: d.file));
    }
    if (!restart || !mounted) return;
    final title = d.model?.label ?? d.file;
    setState(() {
      _target = d;
      _message = context.l10n.emRestartingDs4(title);
      _messageOk = true;
    });
    final r = await controller.restart(engine);
    if (!mounted) return;
    // The outcome is the controller's last, which EngineOutcomeLine shows
    // beside the engine's buttons. One it did not keep — refused before
    // any door, another action having started meanwhile — is said here.
    final kept = identical(
      ref.read(engineControllerProvider).lastOf(engine),
      r,
    );
    setState(() {
      _target = null;
      _message = r.ok
          ? null
          : '${kept ? '' : '${r.message} '}'
                '${context.l10n.emChoiceKept('DS4')}';
      _messageOk = kept || r.ok;
    });
  }

  void _toggle() {
    final busy = ref
        .read(engineControllerProvider)
        .activityOf(LocalAiBackend.ds4);
    if (busy != null) return;
    _menu.isOpen ? _menu.close() : _menu.open();
  }

  @override
  Widget build(BuildContext context) {
    final chosenFile = ref.watch(
      extendedSettingsProvider.select((s) => s.ds4Model),
    );
    final disk = ref.watch(ds4DiskModelsProvider).valueOrNull ?? const [];
    final archs = ref.watch(ds4BuildArchsProvider).valueOrNull;
    final isOnline = ref.watch(
      enginesLiveProvider.select(
        (live) => live.valueOrNull?.isUp(LocalAiBackend.ds4) ?? false,
      ),
    );
    final activity = ref.watch(
      engineControllerProvider.select(
        (s) => s.activityOf(LocalAiBackend.ds4)?.labelIn(context.l10n),
      ),
    );
    final loaded = isOnline
        ? ref.watch(ds4LoadedModelProvider).valueOrNull
        : null;

    Ds4DiskModel? onDiskWithId(String id) {
      for (final d in disk) {
        if (d.model?.serverId == id) return d;
      }
      return null;
    }

    Ds4DiskModel? onDiskNamed(String file) {
      for (final d in disk) {
        if (d.file == file) return d;
      }
      return null;
    }

    // None chosen: ds4flash.gguf, DeepSeek V4 Flash on this machine.
    final chosenDisk = chosenFile.isEmpty
        ? onDiskWithId(Ds4Model.flashQ2.serverId)
        : onDiskNamed(chosenFile);
    final EngineModelEntry? chosenEntry = chosenDisk != null
        ? _diskEntry(chosenDisk, archs, context.l10n)
        : chosenFile.isEmpty
        ? _catalogEntry(Ds4Model.flashQ2, archs, context.l10n)
        : null;
    final loadedDisk = loaded == null ? null : onDiskWithId(loaded.id);

    final EngineModelSlot slot;
    final EngineModelEntry? shown;
    String? shownName;
    if (activity != null) {
      slot = EngineModelSlot.busy;
      shown = _target != null
          ? _diskEntry(_target!, archs, context.l10n)
          : chosenEntry;
      shownName = chosenFile;
    } else if (!isOnline) {
      slot = EngineModelSlot.nextStart;
      shown = chosenEntry;
      shownName = chosenFile;
    } else if (loaded == null) {
      slot = EngineModelSlot.unknown;
      shown = chosenEntry;
      shownName = chosenFile;
    } else {
      slot = EngineModelSlot.loaded;
      final known = Ds4Model.fromServerId(loaded.id);
      shown = loadedDisk != null
          ? _diskEntry(loadedDisk, archs, context.l10n)
          : known != null
          ? _catalogEntry(known, archs, context.l10n)
          : null;
      shownName = loaded.name ?? loaded.id;
    }

    final notOnDisk = [
      for (final m in Ds4Model.catalog)
        if (!disk.any((d) => d.model == m)) m,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final inner = width - 40;
            return MenuAnchor(
              controller: _menu,
              childFocusNode: _triggerFocus,
              alignmentOffset: const Offset(0, 6),
              style: engineModelMenuStyle(width),
              menuChildren: [
                for (final d in disk)
                  _item(
                    entry: _diskEntry(d, archs, context.l10n),
                    width: inner,
                    onPressed: () => _pick(d, loaded),
                    loaded: slot == EngineModelSlot.loaded && d == loadedDisk,
                    chosen: d == chosenDisk,
                    nextStart:
                        slot == EngineModelSlot.nextStart && d == chosenDisk,
                    hint:
                        slot == EngineModelSlot.loaded &&
                            d != loadedDisk &&
                            (d.model == null ||
                                (d.model!.rocm != Ds4Rocm.no &&
                                    d.model!.loadsWith(archs)))
                        ? context.l10n.emPickRestartsDs4
                        : null,
                  ),
                for (final m in notOnDisk)
                  _item(
                    entry: _catalogEntry(m, archs, context.l10n),
                    width: inner,
                    onPressed: null,
                    loaded: false,
                    chosen: false,
                    nextStart: false,
                    hint: null,
                  ),
              ],
              builder: (context, controller, _) => EngineModelTrigger(
                focusNode: _triggerFocus,
                focused: _triggerFocus.hasFocus,
                keyPrefix: 'ds4-model',
                semanticsName: context.l10n.emDs4Model,
                entry: shown,
                fileName: shownName,
                unknownLine: slot == EngineModelSlot.loaded
                    ? context.l10n.emStartedFromTerminal
                    : context.l10n.emNotOnDisk,
                slot: slot,
                activity: activity,
                open: controller.isOpen,
                onTap: _toggle,
              ),
            );
          },
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          SelectableText(
            _message!,
            style: TextStyle(
              color: _messageOk
                  ? Colors.white.withValues(alpha: 0.6)
                  : SettingsText.errorColor,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }

  Widget _item({
    required EngineModelEntry entry,
    required double width,
    required VoidCallback? onPressed,
    required bool loaded,
    required bool chosen,
    required bool nextStart,
    required String? hint,
  }) => MenuItemButton(
    key: ValueKey('ds4-model.item.${entry.id}'),
    // Greyed entries stay readable, but are not chosen.
    onPressed: entry.enabled ? onPressed : null,
    style: engineModelItemStyle(),
    child: SizedBox(
      width: width,
      child: EngineModelCard(
        entry: entry,
        width: width,
        loaded: loaded,
        chosen: chosen,
        nextStart: nextStart,
        hint: hint,
      ),
    ),
  );
}
