import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/heretic/heretic_local_models.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import 'heretic_parts.dart';

/// The models already on this machine, as Heretic's first step lists them
/// (2026-12-19): the usable ones as tiles to choose, each with where it
/// lives, its weight and whether it fits the GPU; below, folded, the ones
/// Heretic cannot read and why. Only draws: the card owns the choice.
class HereticModelPicker extends StatefulWidget {
  const HereticModelPicker({
    super.key,
    required this.models,
    required this.selectedPath,
    required this.vramBytes,
    required this.enabled,
    required this.places,
    required this.onSelect,
    required this.onRefresh,
    required this.onPickFolder,
    this.loading = false,
    this.failed = false,
  });

  /// Usable and not, in the order they are listed.
  final List<HereticLocalModel> models;

  /// The folder of the chosen model.
  final String? selectedPath;
  final int? vramBytes;
  final bool enabled;

  /// Where the scan looked, for the empty state.
  final List<String> places;
  final bool loading;
  final bool failed;
  final ValueChanged<HereticLocalModel> onSelect;
  final VoidCallback onRefresh;
  final VoidCallback onPickFolder;

  /// Tiles shown before «Mostra tutti».
  static const shown = 6;

  @override
  State<HereticModelPicker> createState() => _HereticModelPickerState();
}

class _HereticModelPickerState extends State<HereticModelPicker> {
  bool _all = false;
  bool _unfit = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final usable = [
      for (final m in widget.models)
        if (m.usable) m,
    ];
    final unfit = [
      for (final m in widget.models)
        if (!m.usable) m,
    ];
    // The chosen one always shows, even past the first six.
    final selected = usable.indexWhere((m) => m.path == widget.selectedPath);
    final cut = _all || usable.length <= HereticModelPicker.shown
        ? usable.length
        : HereticModelPicker.shown;
    final visible = [
      ...usable.take(cut),
      if (selected >= cut) usable[selected],
    ];

    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        SettingsAction(
          key: const ValueKey('heretic.pickFolder'),
          label: t.hrPickFolder,
          icon: AppIcons.folderOpen,
          weight: ActionWeight.quiet,
          onPressed: widget.enabled ? widget.onPickFolder : null,
        ),
        SettingsAction(
          key: const ValueKey('heretic.rescan'),
          label: t.hrRefresh,
          icon: AppIcons.refresh,
          weight: ActionWeight.quiet,
          busy: widget.loading,
          onPressed: widget.enabled ? widget.onRefresh : null,
        ),
      ],
    );

    if (widget.loading && widget.models.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HereticNote(icon: AppIcons.hourglass, text: t.hrScanning),
          const SizedBox(height: 10),
          actions,
        ],
      );
    }

    return Column(
      key: const ValueKey('heretic.picker'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.failed)
          HereticNote(
            icon: AppIcons.warning,
            color: HudTheme.amber,
            text: t.hrScanFailed,
          )
        else if (usable.isEmpty)
          Container(
            key: const ValueKey('heretic.noLocal'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HereticNote(
                  icon: AppIcons.packageSearch,
                  text: t.hrNoLocal(widget.places.join(' · ')),
                ),
                const SizedBox(height: 6),
                HereticNote(icon: AppIcons.info, text: t.hrNoLocalNext),
              ],
            ),
          )
        else
          for (final m in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _ModelTile(
                model: m,
                selected: m.path == widget.selectedPath,
                fit: hereticFitOf(m, widget.vramBytes),
                enabled: widget.enabled,
                onTap: () => widget.onSelect(m),
              ),
            ),
        if (usable.length > HereticModelPicker.shown)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('heretic.showAll'),
              onPressed: () => setState(() => _all = !_all),
              icon: Icon(
                _all ? AppIcons.chevronUp : AppIcons.chevronDown,
                size: 14,
              ),
              label: Text(
                _all ? t.hrShowLess : t.hrShowAll(usable.length),
                style: SettingsText.helper,
              ),
            ),
          ),
        const SizedBox(height: 6),
        actions,
        if (unfit.isNotEmpty) ...[
          const SizedBox(height: 10),
          InkWell(
            key: const ValueKey('heretic.unfit'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _unfit = !_unfit),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    _unfit ? AppIcons.chevronUp : AppIcons.chevronDown,
                    size: 14,
                    color: Colors.white54,
                  ),
                  const SizedBox(width: 6),
                  Text(t.hrUnfit(unfit.length), style: SettingsText.helper),
                ],
              ),
            ),
          ),
          if (_unfit)
            for (final m in unfit)
              Padding(
                padding: const EdgeInsets.only(left: 20, top: 4),
                child: HereticNote(
                  icon: AppIcons.xCircle,
                  text: '${m.name} · ${hereticWhyNot(context, m.verdict)}',
                ),
              ),
        ],
      ],
    );
  }
}

/// Why Heretic cannot read a model, in the card's words.
String hereticWhyNot(BuildContext context, HereticModelVerdict v) {
  final t = context.l10n;
  return switch (v) {
    HereticModelVerdict.gguf => t.hrWhyGguf,
    HereticModelVerdict.notText => t.hrWhyNotText,
    HereticModelVerdict.noSafetensors => t.hrWhyNoSafetensors,
    HereticModelVerdict.usable => '',
  };
}

/// The pill of a fit: its words and colour.
(String, Color) hereticFitLabel(BuildContext context, HereticFit fit) {
  final t = context.l10n;
  return switch (fit) {
    HereticFit.fits => (t.hrFitOk, HudTheme.ok),
    HereticFit.fourBitOnly => (t.hrFitFourBit, HudTheme.amber),
    HereticFit.tooBig => (t.hrFitTooBig, HudTheme.danger),
    HereticFit.unknown => (t.hrFitUnknown, Colors.white54),
  };
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.model,
    required this.selected,
    required this.fit,
    required this.enabled,
    required this.onTap,
  });

  final HereticLocalModel model;
  final bool selected;
  final HereticFit fit;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final (source, sourceIcon) = switch (model.source) {
      HereticModelSource.hfCache => (t.hrSrcCache, AppIcons.cloud),
      HereticModelSource.folder => (t.hrSrcFolder, AppIcons.folder),
      HereticModelSource.heretic => (t.hrSrcHeretic, AppIcons.shieldOff),
    };
    final (fitText, fitColor) = hereticFitLabel(context, fit);
    final details = [
      source,
      if (model.bytes > 0) hereticGb(model.bytes),
      if (model.architecture != null) model.architecture!,
    ].join(' · ');
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('heretic.local.${model.path}'),
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.violetSoft.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? HudTheme.violetSoft.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected ? AppIcons.radioOn : AppIcons.radioOff,
                  size: 16,
                  color: selected ? HudTheme.violetSoft : Colors.white38,
                ),
                const SizedBox(width: 10),
                Icon(sourceIcon, size: 16, color: Colors.white54),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.name,
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.detail.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        details,
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.helper,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                HereticBadge(
                  icon: switch (fit) {
                    HereticFit.fits => AppIcons.checkCircle,
                    HereticFit.fourBitOnly => AppIcons.quantization,
                    HereticFit.tooBig => AppIcons.xCircle,
                    HereticFit.unknown => AppIcons.info,
                  },
                  label: fitText,
                  color: fitColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A line of the «Prima di partire» list: green tick or red cross, the
/// sentence, and what clears it underneath.
class HereticReadyRow extends StatelessWidget {
  const HereticReadyRow({
    super.key,
    required this.ok,
    required this.text,
    this.neutral = false,
    this.action,
  });

  final bool ok;

  /// Neither green nor red: a fact the card cannot check.
  final bool neutral;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final color = neutral
        ? Colors.white54
        : ok
        ? HudTheme.ok
        : HudTheme.danger;
    final icon = neutral
        ? AppIcons.info
        : ok
        ? AppIcons.checkCircle
        : AppIcons.xCircle;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: SettingsText.detail.copyWith(
                    color: ok || neutral ? Colors.white70 : Colors.white,
                  ),
                ),
                if (action != null) ...[const SizedBox(height: 6), action!],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
