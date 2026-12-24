import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/model_maker.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/model_logo.dart';
import '../usage_format.dart';
import '../usage_pricing.dart';
import '../usage_providers.dart';
import 'usage_panel.dart';

/// The prices behind every figure of the page. Nothing here touches the
/// ledger: tokens and energy stay, only the euros are recomputed.
class UsageCalcPanel extends ConsumerWidget {
  const UsageCalcPanel({
    super.key,
    required this.totals,
    required this.wattsFocus,
    required this.tariffFocus,
  });

  /// The period on the page: what its work would cost on each model.
  final UsageTotals totals;
  final FocusNode wattsFocus;
  final FocusNode tariffFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(usageSettingsProvider);
    final notifier = ref.read(usageSettingsProvider.notifier);
    // Read when it is typed, not when this was built: two fields changed in
    // a row must not undo each other.
    void change(UsageSettings Function(UsageSettings) f) =>
        notifier.update(f(ref.read(usageSettingsProvider)));
    return UsagePanel(
      title: l.usCalc,
      icon: AppIcons.slidersHorizontal,
      trailing: TextButton(
        key: const ValueKey('usage.reset'),
        onPressed: () => notifier.update(UsageSettings.defaults),
        child: Text(l.commonRestore),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.usCalcIntro, style: UsageInk.note),
          const SizedBox(height: 18),
          Text(l.usReference, style: UsageInk.body),
          const SizedBox(height: 8),
          // On the glass in the light theme too: there the chips were white
          // pills on the dark panel, and the chosen one black on violet,
          // 3.7:1.
          GlassChipTheme(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in PricePreset.all)
                  ChoiceChip(
                    // The presets are Claude's prices: Anthropic's logo, from
                    // the preset, never from a model's name.
                    avatar: const ModelLogo(
                      maker: ModelMaker.anthropic,
                      size: 16,
                    ),
                    tooltip: l.usPresetTip(
                      formatPlain(p.inPerMillionUsd),
                      formatPlain(p.outPerMillionUsd),
                    ),
                    label: Text(
                      totals.answers == 0
                          ? p.label
                          : '${p.label} · '
                                '${formatEur(totals.cloudEur(s.withPreset(p)))}',
                    ),
                    selected: s.presetId == p.id,
                    onSelected: (_) => change((s) => s.withPreset(p)),
                  ),
                if (s.presetId == 'custom') Chip(label: Text(l.usCustom)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, c) {
              final perRow = ((c.maxWidth + 12) ~/ 202).clamp(1, 5);
              final width = ((c.maxWidth + 12) / perRow - 12).floorToDouble();
              return Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  _NumberField(
                    width: width,
                    key: const ValueKey('usage.kwh'),
                    label: l.usKwh,
                    value: s.eurPerKwh,
                    focusNode: tariffFocus,
                    onChanged: (v) => change((s) => s.copyWith(eurPerKwh: v)),
                  ),
                  _NumberField(
                    width: width,
                    key: const ValueKey('usage.watts'),
                    label: l.usWatts,
                    value: s.fallbackWatts,
                    focusNode: wattsFocus,
                    onChanged: (v) =>
                        change((s) => s.copyWith(fallbackWatts: v)),
                  ),
                  _NumberField(
                    width: width,
                    key: const ValueKey('usage.in'),
                    label: l.usPriceIn,
                    value: s.inPerMillionUsd,
                    onChanged: (v) =>
                        change((s) => s.copyWith(inPerMillionUsd: v)),
                  ),
                  _NumberField(
                    width: width,
                    key: const ValueKey('usage.out'),
                    label: l.usPriceOut,
                    value: s.outPerMillionUsd,
                    onChanged: (v) =>
                        change((s) => s.copyWith(outPerMillionUsd: v)),
                  ),
                  _NumberField(
                    width: width,
                    key: const ValueKey('usage.fx'),
                    label: l.usFx,
                    value: s.usdToEur,
                    onChanged: (v) => change((s) => s.copyWith(usdToEur: v)),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          for (final note in [l.usNotePower, l.usNoteCloud, l.usNoteEstimate])
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Text(note, style: UsageInk.note),
              ),
            ),
        ],
      ),
    );
  }
}

/// A number that saves as it is typed. It follows a value changed elsewhere
/// (a preset, «Ripristina», the settings read from the disk) unless the
/// person is writing in it.
class _NumberField extends StatefulWidget {
  const _NumberField({
    super.key,
    required this.width,
    required this.label,
    required this.value,
    required this.onChanged,
    this.focusNode,
  });

  final double width;
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final FocusNode? focusNode;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(text: formatPlain(widget.value));

  @override
  void didUpdateWidget(_NumberField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && parsePlain(_text.text) != widget.value) {
      _text.text = formatPlain(widget.value);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: TextField(
      controller: _text,
      focusNode: widget.focusNode,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      style: UsageInk.body.copyWith(fontSize: 15),
      decoration: InputDecoration(
        labelText: widget.label,
        labelStyle: UsageInk.note.copyWith(fontSize: 13),
        errorText: parsePlain(_text.text) == null
            ? context.l10n.usInvalid
            : null,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) {
        setState(() {});
        final v = parsePlain(text);
        if (v != null) widget.onChanged(v);
      },
    ),
  );
}
