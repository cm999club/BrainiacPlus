/// The controls of «Parametri del modello» (spec 2026-10-20-model-params,
/// its «UI» section): a length stepper, a slider with its number, a
/// choice that can say nothing, the chips of a time, and the two that tell the
/// truth about engines — the dots Q · O · D · P and the dimming of a field the
/// engine in use ignores.
///
/// In Impostazioni there were no sliders nor steppers before these: they are
/// the first, and every section of the group shares them. Each takes an `id`
/// from which the keys of its parts derive (`<id>-field`, `<id>-double`…), so
/// a test and a screen reader reach the same thing.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/backend_caps.dart';
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/model_params/token_limit.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/theme/colors.dart';
import '../../../../../core/theme/glass_chips.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/model_params_provider.dart';
import '../../settings_input.dart';
import '../../settings_text.dart';
import 'model_params_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

// ---------------------------------------------------------------------------
// The field that commits.
// ---------------------------------------------------------------------------

/// A text field that hands over what was typed when it is done — Enter or
/// leaving it — not at every key, and takes back the parent's version of the
/// text if the parent did not accept what was typed (a number out of range, a
/// word where a number goes).
class _CommitField extends StatefulWidget {
  const _CommitField({
    super.key,
    required this.text,
    required this.onCommit,
    this.enabled = true,
    this.width = 96,
    this.hint,
    this.digitsOnly = false,
  });

  /// What the parent says the field holds.
  final String text;
  final ValueChanged<String> onCommit;
  final bool enabled;
  final double width;
  final String? hint;
  final bool digitsOnly;

  @override
  State<_CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<_CommitField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.text,
  );
  final FocusNode _focus = FocusNode();

  /// The text the field and its parent last agreed on: committing the same
  /// text again says nothing (Enter unfocuses, and both commit).
  late String _agreed = widget.text;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_CommitField old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text && !_focus.hasFocus) {
      _controller.text = widget.text;
      _agreed = widget.text;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    final typed = _controller.text;
    if (typed == _agreed) return;
    _agreed = typed;
    widget.onCommit(typed);
    // A parent that kept its value (it refused or clamped the text) does not
    // rebuild this with another one: put its own text back.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focus.hasFocus) return;
      if (_controller.text != widget.text) _controller.text = widget.text;
      _agreed = widget.text;
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: TextField(
      controller: _controller,
      focusNode: _focus,
      enabled: widget.enabled,
      style: settingsInputText,
      textAlign: TextAlign.center,
      keyboardType: widget.digitsOnly
          ? TextInputType.number
          : const TextInputType.numberWithOptions(decimal: true, signed: true),
      inputFormatters: [
        if (widget.digitsOnly) FilteringTextInputFormatter.digitsOnly,
      ],
      onSubmitted: (_) => _commit(),
      decoration: settingsInputDecoration(hint: widget.hint).copyWith(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      ),
    ),
  );
}

// The chips of the group sit on glass, in both themes: [GlassChips], the
// chips of the whole app since 2026-10-25, with the resting look these had
// in the dark theme — white 6 % on the glass, a white 70 % label, a faint
// outline.

/// The tint of a resting chip of the group: white 6 %.
final Color _chipRestTint = Colors.white.withValues(alpha: 0.06);

/// A chip that can be chosen: white 6 % on the glass.
final Color _chipQuiet = Color.alphaBlend(_chipRestTint, GlassChips.glass);

/// The surface, label and outline of a chip of the group, in each state.
final _chipColor = GlassChips.surface(rest: _chipRestTint);
final _chipInk = GlassChips.ink(rest: Colors.white70);
final _chipEdge = GlassChips.edge(rest: Colors.white.withValues(alpha: 0.12));

/// The chip the group uses for a choice: coral when chosen, quiet otherwise,
/// focused as in the dark theme. [onSelected] null: a tap has nothing to do
/// (the chip is the choice already), and does nothing. The chip stays on all
/// the same: Material paints a chip that is off at 38 %, and at 38 % no
/// label reads on the glass.
Widget _choiceChip({
  Key? key,
  required String label,
  required bool selected,
  required VoidCallback? onSelected,
}) => Builder(
  builder: (context) => GlassChips.focusable(
    context,
    ChoiceChip(
      key: key,
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onSelected?.call(),
      labelStyle: TextStyle(fontSize: 12.5, color: _chipInk),
      color: _chipColor,
      side: _chipEdge,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  ),
);

// ---------------------------------------------------------------------------
// A length in tokens.
// ---------------------------------------------------------------------------

/// A length: ÷2 · the number · ×2, and «Nessun limite». The floor is [min]
/// (64 for a reply, 256 for the space to reason); the ceiling is 262 144.
/// «Nessun limite» is written as [TokenLimit.unlimited] — never a number nor
/// a null — and going back from it lands on [restoreTo].
class TokenStepper extends StatelessWidget {
  const TokenStepper({
    super.key,
    required this.id,
    required this.value,
    required this.min,
    required this.onChanged,
    this.restoreTo,
  });

  final String id;
  final TokenLimit value;
  final int min;
  final ValueChanged<TokenLimit> onChanged;

  /// Where «Nessun limite» goes back to: the field's default. The floor
  /// when none is given.
  final TokenLimit? restoreTo;

  static const int _max = ParamLimits.tokensMax;

  void _set(int tokens) {
    final next = tokens.clamp(min, _max);
    if (value.tokens != next) onChanged(TokenLimit.limited(next));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = value.tokens;
    final unlimited = tokens == null;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton.outlined(
          key: Key('$id-halve'),
          tooltip: context.l10n.mpHalve,
          visualDensity: VisualDensity.compact,
          onPressed: unlimited || tokens <= min
              ? null
              : () => _set(tokens ~/ 2),
          icon: const Text('÷2', style: TextStyle(fontSize: 13)),
        ),
        _CommitField(
          key: Key('$id-field'),
          text: unlimited ? '∞' : '$tokens',
          enabled: !unlimited,
          width: 96,
          digitsOnly: true,
          onCommit: (text) {
            final n = int.tryParse(text.trim());
            if (n != null) _set(n);
          },
        ),
        IconButton.outlined(
          key: Key('$id-double'),
          tooltip: context.l10n.mpDouble,
          visualDensity: VisualDensity.compact,
          onPressed: unlimited || tokens >= _max
              ? null
              : () => _set(tokens * 2),
          icon: const Text('×2', style: TextStyle(fontSize: 13)),
        ),
        _choiceChip(
          key: Key('$id-unlimited'),
          label: context.l10n.mpNoLimit,
          selected: unlimited,
          onSelected: () => onChanged(
            unlimited
                ? restoreTo ?? TokenLimit.limited(min)
                : TokenLimit.unlimited,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// A number on a scale.
// ---------------------------------------------------------------------------

/// A slider with its number and «Predefinito del server» (null: the key is
/// not sent). The value is written when the drag ends or the number is
/// typed, not at every pixel: a write is a file.
class ParamSlider extends StatefulWidget {
  const ParamSlider({
    super.key,
    required this.id,
    required this.value,
    required this.range,
    required this.step,
    required this.onChanged,
    this.decimals = 2,
    this.nullLabel,
  });

  final String id;

  /// Null is «Predefinito del server».
  final double? value;
  final NumRange range;
  final double step;
  final ValueChanged<double?> onChanged;

  /// How many decimals the number shows.
  final int decimals;
  final String? nullLabel;

  @override
  State<ParamSlider> createState() => _ParamSliderState();
}

class _ParamSliderState extends State<ParamSlider> {
  /// The value while a drag is going, before it is written.
  double? _drag;

  double _snap(double v) {
    final r = widget.range;
    final steps = ((v - r.min) / widget.step).round();
    return r.clampDouble(
      double.parse((r.min + steps * widget.step).toStringAsFixed(6)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.range;
    final shown = _drag ?? widget.value;
    final isNull = widget.value == null && _drag == null;
    final divisions = ((r.max - r.min) / widget.step).round();
    return Row(
      children: [
        Expanded(
          child: SliderTheme(
            // A theme of its own, not the ancestor's changed: the colours
            // here are the track and the thumb, never text.
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: isNull ? Colors.white24 : HudTheme.accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
              thumbColor: isNull ? Colors.white38 : HudTheme.accent,
              overlayColor: HudTheme.accent.withValues(alpha: 0.12),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              key: Key('${widget.id}-slider'),
              value: (shown ?? r.min.toDouble()).clamp(
                r.min.toDouble(),
                r.max.toDouble(),
              ),
              min: r.min.toDouble(),
              max: r.max.toDouble(),
              divisions: divisions,
              onChanged: (v) => setState(() => _drag = _snap(v)),
              onChangeEnd: (v) {
                final snapped = _snap(v);
                setState(() => _drag = null);
                widget.onChanged(snapped);
              },
            ),
          ),
        ),
        const SizedBox(width: 6),
        _CommitField(
          key: Key('${widget.id}-field'),
          text: shown == null
              ? ''
              : formatDecimal(shown, maxDecimals: widget.decimals),
          width: 72,
          hint: 'server',
          onCommit: (text) {
            if (text.trim().isEmpty) {
              widget.onChanged(null);
              return;
            }
            final n = parseDecimal(text);
            if (n != null) widget.onChanged(r.clampDouble(n));
          },
        ),
        const SizedBox(width: 8),
        _choiceChip(
          key: Key('${widget.id}-default'),
          label: widget.nullLabel ?? context.l10n.mpServerDefault,
          selected: widget.value == null,
          onSelected: widget.value == null
              ? null
              : () => widget.onChanged(null),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// A choice that can say nothing.
// ---------------------------------------------------------------------------

/// A choice among a few, one of which may be «no choice» (a null: «come il
/// profilo», «Predefinita»). A segmented button; [compact] is a menu, for a
/// row that repeats it.
class NullableChoice<T> extends StatelessWidget {
  const NullableChoice({
    super.key,
    required this.id,
    required this.options,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final String id;

  /// The values and what they say; a null value is one of them.
  final List<(T?, String)> options;
  final T? value;
  final ValueChanged<T?> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final index = options.indexWhere((o) => o.$1 == value);
    if (compact) {
      return DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          key: Key(id),
          value: index < 0 ? null : index,
          isDense: true,
          style: settingsInputText,
          dropdownColor: HudTheme.panel,
          icon: Icon(
            AppIcons.chevronDown,
            size: AppIcons.smallSize,
            color: Colors.white70,
          ),
          items: [
            for (var i = 0; i < options.length; i++)
              DropdownMenuItem(value: i, child: Text(options[i].$2)),
          ],
          onChanged: (i) {
            if (i != null) onChanged(options[i].$1);
          },
        ),
      );
    }
    return SegmentedButton<int>(
      key: Key(id),
      segments: [
        for (var i = 0; i < options.length; i++)
          ButtonSegment(value: i, label: Text(options[i].$2)),
      ],
      selected: index < 0 ? const {} : {index},
      emptySelectionAllowed: true,
      showSelectedIcon: false,
      onSelectionChanged: (s) {
        if (s.isNotEmpty) onChanged(options[s.first].$1);
      },
      style: SegmentedButton.styleFrom(
        foregroundColor: Colors.white70,
        selectedForegroundColor: Colors.white,
        selectedBackgroundColor: AppColors.brandCoral.withValues(alpha: 0.3),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// A time.
// ---------------------------------------------------------------------------

/// The chips of a time: «Nessuno» (when the field can be none), a few usual
/// ones, and «Altro…» for the rest, within [min]..[max]. A time that is not
/// one of the options shows as «Altro: 45 min».
class DurationChips extends StatelessWidget {
  const DurationChips({
    super.key,
    required this.id,
    required this.value,
    required this.options,
    required this.onChanged,
    this.allowNone = true,
    this.min = ParamLimits.timeLimitMin,
    this.max = ParamLimits.timeLimitMax,
  });

  final String id;

  /// Null is «Nessuno».
  final Duration? value;
  final List<Duration> options;
  final ValueChanged<Duration?> onChanged;
  final bool allowNone;
  final Duration min;
  final Duration max;

  Future<void> _askOther(BuildContext context) async {
    final picked = await showDialog<Duration>(
      context: context,
      builder: (_) => _OtherDurationDialog(id: id, min: min, max: max),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final current = value;
    final inOptions = current != null && options.contains(current);
    final other = current != null && !inOptions;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (allowNone)
          _choiceChip(
            key: Key('$id-none'),
            label: context.l10n.mpNone,
            selected: current == null,
            onSelected: () => onChanged(null),
          ),
        for (final o in options)
          _choiceChip(
            key: Key('$id-${o.inSeconds}'),
            label: formatLimit(o),
            selected: current == o,
            onSelected: () => onChanged(o),
          ),
        _choiceChip(
          key: Key('$id-other'),
          label: other
              ? context.l10n.mpOtherValue(formatLimit(current))
              : context.l10n.mpOther,
          selected: other,
          onSelected: () => _askOther(context),
        ),
      ],
    );
  }
}

class _OtherDurationDialog extends StatefulWidget {
  const _OtherDurationDialog({
    required this.id,
    required this.min,
    required this.max,
  });

  final String id;
  final Duration min;
  final Duration max;

  @override
  State<_OtherDurationDialog> createState() => _OtherDurationDialogState();
}

class _OtherDurationDialogState extends State<_OtherDurationDialog> {
  final TextEditingController _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _ok() {
    final d = parseDurationInput(_text.text);
    if (d == null) {
      setState(() => _error = context.l10n.mpWriteTime);
      return;
    }
    if (d < widget.min || d > widget.max) {
      setState(
        () => _error = context.l10n.mpBetween(
          formatLimit(widget.min),
          formatLimit(widget.max),
        ),
      );
      return;
    }
    Navigator.of(context).pop(d);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: HudTheme.panel,
    title: Text(context.l10n.mpMaxTime, style: SettingsText.cardTitle),
    content: SizedBox(
      width: 320,
      child: TextField(
        key: Key('${widget.id}-other-field'),
        controller: _text,
        autofocus: true,
        style: settingsInputText,
        onSubmitted: (_) => _ok(),
        decoration: settingsInputDecoration(hint: '45 min, 90 s, 2 h').copyWith(
          error: _error == null
              ? null
              : Text(
                  _error!,
                  key: Key('${widget.id}-other-error'),
                  style: TextStyle(
                    color: SettingsText.errorColor,
                    fontSize: 12,
                  ),
                ),
        ),
      ),
    ),
    actions: [
      TextButton(
        key: Key('${widget.id}-other-cancel'),
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.commonCancel),
      ),
      FilledButton(
        key: Key('${widget.id}-other-ok'),
        onPressed: _ok,
        child: Text(context.l10n.mpSetAction),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// What the engines do with a field (D7).
// ---------------------------------------------------------------------------

/// How an engine takes a field: respected, only on a condition, or not.
enum SupportLevel { full, half, ring }

/// The level of a cell of the capability table: what is sent, and what the
/// app does itself, is respected; what an engine overrides while it reasons
/// is a condition; what is not sent is a ring.
SupportLevel supportLevelOf(Cell cell) => switch (cell) {
  Send() || AppSide() => SupportLevel.full,
  WhenThinkingOff() => SupportLevel.half,
  Drop() => SupportLevel.ring,
};

String? _noteOf(Cell cell) => switch (cell) {
  Send(:final note) => note,
  WhenThinkingOff(:final note) => note,
  Drop(:final note) => note,
  AppSide(:final note) => note,
};

String _levelText(Cell cell, AppLocalizations t) => switch (cell) {
  Send() => t.mpLevelSend,
  AppSide() => t.mpLevelApp,
  WhenThinkingOff() => t.mpLevelThinkingOff,
  Drop() => t.mpLevelDrop,
};

/// What the tooltip of a dot says: the engine, what it does, and the note of
/// the table.
String _dialectName(Dialect d, AppLocalizations t) => switch (d) {
  Dialect.llamacpp => 'Qwen (llama.cpp)',
  Dialect.ollama => 'Ollama',
  Dialect.ds4 => 'DS4',
  Dialect.openai => t.mpDialectOpenai,
  Dialect.anthropic => t.mpDialectAnthropic,
};

String _dialectLetter(Dialect d) => switch (d) {
  Dialect.llamacpp => 'Q',
  Dialect.ollama => 'O',
  Dialect.ds4 => 'D',
  Dialect.openai => 'P',
  Dialect.anthropic => 'A',
};

/// A dot: full, half (the left half) or a ring.
class SupportDot extends StatelessWidget {
  const SupportDot({super.key, required this.level});

  final SupportLevel level;

  static const double _size = 10;

  @override
  Widget build(BuildContext context) {
    final color = switch (level) {
      SupportLevel.full => HudTheme.ok,
      SupportLevel.half => HudTheme.amber,
      SupportLevel.ring => Colors.white54,
    };
    return Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: level == SupportLevel.full ? color : null,
        gradient: level == SupportLevel.half
            ? LinearGradient(
                colors: [color, color, Colors.transparent, Colors.transparent],
                stops: const [0, 0.5, 0.5, 1],
              )
            : null,
        border: Border.all(color: color, width: 1.4),
      ),
    );
  }
}

/// «Q · O · D · P»: next to a field, which engines respect it. A full dot is
/// respected, a half one only on a condition, a ring is ignored or not sent;
/// the note of the capability table is the tooltip. The engine in use is
/// brighter. The table is the one the request reads, so the screen and the
/// wire cannot disagree.
class EngineSupportDots extends ConsumerWidget {
  const EngineSupportDots({super.key, required this.field});

  /// The Dart name of the field, as `capRowFor` knows it.
  final String field;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = capRowFor(field);
    if (row == null) return const SizedBox.shrink();
    final active = ref.watch(activeDialectProvider);
    final cells = [
      for (final d in Dialect.values)
        if (row.cells[d] case final cell?) (d, cell),
    ];
    return Semantics(
      container: true,
      label: context.l10n.mpEnginesHonour(
        [
          for (final (d, c) in cells)
            '${_dialectName(d, context.l10n)} ${_levelText(c, context.l10n)}',
        ].join(', '),
      ),
      excludeSemantics: true,
      child: Row(
        key: Key('dots-$field'),
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (d, cell) in cells)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Tooltip(
                key: Key('dot-$field-${d.name}'),
                message: [
                  '${_dialectName(d, context.l10n)}: ${_levelText(cell, context.l10n)}',
                  ?_noteOf(cell),
                ].join(' — '),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _dialectLetter(d),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: d == active
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: d == active ? Colors.white : Colors.white54,
                      ),
                    ),
                    const SizedBox(width: 3),
                    SupportDot(level: supportLevelOf(cell)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A field the engine in use does not take is dimmed to 0,55 and says so —
/// and stays editable: the reserve may reach an engine that uses it, so it
/// is never locked (D7).
class DimmedWhenIgnored extends ConsumerWidget {
  const DimmedWhenIgnored({
    super.key,
    required this.field,
    required this.child,
  });

  final String field;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cell = capRowFor(field)?.cells[ref.watch(activeDialectProvider)];
    if (cell is! Drop) return child;
    final engine = ref.watch(activeEngineProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Opacity(key: Key('dimmed-$field'), opacity: 0.55, child: child),
        const SizedBox(height: 4),
        Text(
          context.l10n.mpActiveIgnores(
            engineShortName(engine, context.l10n),
            cell.note,
          ),
          key: Key('dimmed-note-$field'),
          style: SettingsText.detail,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// A labelled field.
// ---------------------------------------------------------------------------

/// A field of the editor: its label with the dots of the engines on the
/// right, the control (dimmed when the engine in use ignores the field), and
/// a line of help under it.
class ParamField extends StatelessWidget {
  const ParamField({
    super.key,
    required this.field,
    required this.label,
    required this.child,
    this.help,
    this.warnings = const [],
    this.dimmed = true,
    this.badge,
  });

  /// The field of the capability table; no dots for one the table has no row
  /// for (the chat's history, the research's ceiling).
  final String field;
  final String label;
  final Widget child;
  final String? help;

  /// W1–W6 that stand next to the field.
  final List<Widget> warnings;

  /// Whether the field is dimmed when the engine that answers now ignores it
  /// (D7). «Avanzato per motore» turns it off: the engine is chosen there, and
  /// every field of a tab is the one being set for it.
  final bool dimmed;

  /// A short condition said next to the label («solo a ragionamento
  /// spento»).
  final String? badge;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(label, style: SettingsText.fieldLabel),
                if (badge != null) _Badge(badge!),
              ],
            ),
          ),
          EngineSupportDots(field: field),
        ],
      ),
      const SizedBox(height: 6),
      if (dimmed) DimmedWhenIgnored(field: field, child: child) else child,
      if (help != null) ...[
        const SizedBox(height: 6),
        Text(help!, style: SettingsText.helper),
      ],
      for (final w in warnings) ...[const SizedBox(height: 6), w],
    ],
  );
}

/// A condition in a pill, next to a label.
class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      color: HudTheme.amber.withValues(alpha: 0.12),
      border: Border.all(color: HudTheme.amber.withValues(alpha: 0.4)),
    ),
    child: Text(
      text,
      style: const TextStyle(color: HudTheme.amber, fontSize: 11),
    ),
  );
}

// ---------------------------------------------------------------------------
// Small numbers and words.
// ---------------------------------------------------------------------------

/// A whole number in a small range: − · the number · +.
class IntStepper extends StatelessWidget {
  const IntStepper({
    super.key,
    required this.id,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String id;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  void _set(int n) {
    final next = n.clamp(min, max);
    if (next != value) onChanged(next);
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.outlined(
        key: Key('$id-dec'),
        tooltip: context.l10n.mpLess,
        visualDensity: VisualDensity.compact,
        onPressed: value <= min ? null : () => _set(value - 1),
        icon: const Text('−', style: TextStyle(fontSize: 16)),
      ),
      _CommitField(
        key: Key('$id-field'),
        text: '$value',
        width: 72,
        digitsOnly: true,
        onCommit: (text) {
          final n = int.tryParse(text.trim());
          if (n != null) _set(n);
        },
      ),
      IconButton.outlined(
        key: Key('$id-inc'),
        tooltip: context.l10n.mpMore,
        visualDensity: VisualDensity.compact,
        onPressed: value >= max ? null : () => _set(value + 1),
        icon: const Text('+', style: TextStyle(fontSize: 16)),
      ),
    ],
  );
}

/// The seed: a whole number, or «Casuale» (null: the engine draws its own).
class SeedField extends StatelessWidget {
  const SeedField({
    super.key,
    required this.id,
    required this.value,
    required this.onChanged,
  });

  final String id;
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      _CommitField(
        key: Key('$id-field'),
        text: value == null ? '' : '$value',
        width: 140,
        hint: 'casuale',
        digitsOnly: true,
        onCommit: (text) {
          if (text.trim().isEmpty) {
            onChanged(null);
            return;
          }
          final n = int.tryParse(text.trim());
          if (n != null) {
            onChanged(ParamLimits.seed.clampInt(n));
          }
        },
      ),
      _choiceChip(
        key: Key('$id-random'),
        label: context.l10n.mpRandom,
        selected: value == null,
        onSelected: value == null ? null : () => onChanged(null),
      ),
    ],
  );
}

/// The stop words: at most four, of at most 32 characters. The engine stops
/// the reply when it writes one.
class StopWordsField extends StatefulWidget {
  const StopWordsField({
    super.key,
    required this.id,
    required this.words,
    required this.onChanged,
  });

  final String id;
  final List<String> words;
  final ValueChanged<List<String>> onChanged;

  @override
  State<StopWordsField> createState() => _StopWordsFieldState();
}

class _StopWordsFieldState extends State<StopWordsField> {
  final TextEditingController _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _add() {
    final word = _text.text.trim();
    if (word.isEmpty) return;
    if (widget.words.length >= ParamLimits.stopMaxCount) {
      setState(() => _error = context.l10n.mpStopMax(ParamLimits.stopMaxCount));
      return;
    }
    if (word.length > ParamLimits.stopMaxChars) {
      setState(
        () => _error = 'Al massimo ${ParamLimits.stopMaxChars} caratteri.',
      );
      return;
    }
    setState(() => _error = null);
    _text.clear();
    if (!widget.words.contains(word)) {
      widget.onChanged([...widget.words, word]);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.words.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final w in widget.words)
                // The glass of the other chips, and the white the dark
                // theme gave its label, its × and its outline (onSurface
                // and outlineVariant of ColorScheme.dark): from the light
                // theme they came black on a near-white pill.
                InputChip(
                  key: Key('${widget.id}-chip-$w'),
                  label: Text(w, style: const TextStyle(fontSize: 12.5)),
                  onDeleted: () => widget.onChanged([
                    for (final x in widget.words)
                      if (x != w) x,
                  ]),
                  deleteButtonTooltipMessage: context.l10n.mpRemoveWord(w),
                  color: WidgetStatePropertyAll(_chipQuiet),
                  labelStyle: const TextStyle(color: Colors.white),
                  deleteIconColor: Colors.white,
                  side: const BorderSide(color: Colors.white),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      Row(
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              key: Key('${widget.id}-input'),
              controller: _text,
              style: settingsInputText,
              onSubmitted: (_) => _add(),
              decoration: settingsInputDecoration(
                hint: context.l10n.mpOneStopWord,
                errorText: _error,
              ).copyWith(isDense: true),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: Key('${widget.id}-add'),
            onPressed: _add,
            child: Text(context.l10n.mpAdd),
          ),
        ],
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// «Avanzato»: a count of characters, a word, an object, a command.
// ---------------------------------------------------------------------------

/// A count of characters — the agent's input per call — in [min]..[max]:
/// ÷2 · the number · ×2, and «Predefinito» for the engine's own value.
class CharsStepper extends StatelessWidget {
  const CharsStepper({
    super.key,
    required this.id,
    required this.value,
    required this.min,
    required this.max,
    required this.defaultValue,
    required this.onChanged,
  });

  final String id;
  final int value;
  final int min;
  final int max;

  /// What the engine has until someone changes it.
  final int defaultValue;
  final ValueChanged<int> onChanged;

  void _set(int n) {
    final next = n.clamp(min, max);
    if (next != value) onChanged(next);
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      IconButton.outlined(
        key: Key('$id-halve'),
        tooltip: context.l10n.mpHalve,
        visualDensity: VisualDensity.compact,
        onPressed: value <= min ? null : () => _set(value ~/ 2),
        icon: const Text('÷2', style: TextStyle(fontSize: 13)),
      ),
      _CommitField(
        key: Key('$id-field'),
        text: '$value',
        width: 110,
        digitsOnly: true,
        onCommit: (text) {
          final n = int.tryParse(text.trim());
          if (n != null) _set(n);
        },
      ),
      IconButton.outlined(
        key: Key('$id-double'),
        tooltip: context.l10n.mpDouble,
        visualDensity: VisualDensity.compact,
        onPressed: value >= max ? null : () => _set(value * 2),
        icon: const Text('×2', style: TextStyle(fontSize: 13)),
      ),
      _choiceChip(
        key: Key('$id-default'),
        label: context.l10n.mpDefaultValue(formatTokens(defaultValue)),
        selected: value == defaultValue,
        onSelected: value == defaultValue
            ? null
            : () => onChanged(defaultValue),
      ),
    ],
  );
}

/// A line of text that can be «Predefinito del server» (empty: the key is not
/// sent). Handed over when it is done — Enter or leaving it — and only if
/// [validate] has nothing to say; otherwise the message stands under the field
/// and nothing is written.
class TextParamField extends StatefulWidget {
  const TextParamField({
    super.key,
    required this.id,
    required this.value,
    required this.onChanged,
    this.validate,
    this.hint,
  });

  final String id;

  /// Null is «Predefinito del server».
  final String? value;

  /// The text that passed [validate]; null when the field was emptied.
  final ValueChanged<String?> onChanged;

  /// The message to show for a text that must not be written, or null.
  final String? Function(String text)? validate;
  final String? hint;

  @override
  State<TextParamField> createState() => _TextParamFieldState();
}

class _TextParamFieldState extends State<TextParamField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value ?? '',
  );
  final FocusNode _focus = FocusNode();
  String? _error;
  late String _agreed = widget.value ?? '';

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(TextParamField old) {
    super.didUpdateWidget(old);
    final value = widget.value ?? '';
    if (old.value != widget.value && !_focus.hasFocus && value != _agreed) {
      _controller.text = value;
      _agreed = value;
      _error = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    final typed = _controller.text.trim();
    if (typed == _agreed) return;
    final message = typed.isEmpty ? null : widget.validate?.call(typed);
    if (message != null) {
      setState(() => _error = message);
      return;
    }
    setState(() => _error = null);
    _agreed = typed;
    widget.onChanged(typed.isEmpty ? null : typed);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        key: Key('${widget.id}-field'),
        controller: _controller,
        focusNode: _focus,
        style: settingsInputText,
        onSubmitted: (_) => _commit(),
        decoration: settingsInputDecoration(
          hint: widget.hint ?? context.l10n.mpServerDefault,
        ).copyWith(isDense: true),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _error!,
            key: Key('${widget.id}-error'),
            style: TextStyle(color: SettingsText.errorColor, fontSize: 12),
          ),
        ),
    ],
  );
}

/// «JSON extra»: an object merged into the request last. Checked when the
/// field is left ([validateExtraJson]): a message stands under it and nothing
/// is written until the text is an object the app can send. Empty clears it.
class JsonExtraField extends StatefulWidget {
  const JsonExtraField({
    super.key,
    required this.id,
    required this.value,
    required this.onChanged,
  });

  final String id;
  final Map<String, Object?> value;
  final ValueChanged<Map<String, Object?>> onChanged;

  @override
  State<JsonExtraField> createState() => _JsonExtraFieldState();
}

class _JsonExtraFieldState extends State<JsonExtraField> {
  static const JsonEncoder _pretty = JsonEncoder.withIndent('  ');

  late final TextEditingController _controller = TextEditingController(
    text: _show(widget.value),
  );
  final FocusNode _focus = FocusNode();
  String? _error;

  /// What the field and its parent last agreed on, as JSON.
  late String _agreed = jsonEncode(widget.value);

  static String _show(Map<String, Object?> v) =>
      v.isEmpty ? '' : _pretty.convert(v);

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(JsonExtraField old) {
    super.didUpdateWidget(old);
    final now = jsonEncode(widget.value);
    if (now != _agreed && !_focus.hasFocus) {
      _controller.text = _show(widget.value);
      _agreed = now;
      _error = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    final result = validateExtraJson(_controller.text, context.l10n);
    final error = result.error;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _error = null);
    final value = result.value!;
    final encoded = jsonEncode(value);
    if (encoded == _agreed) return;
    _agreed = encoded;
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextField(
        key: Key('${widget.id}-field'),
        controller: _controller,
        focusNode: _focus,
        minLines: 3,
        maxLines: 10,
        keyboardType: TextInputType.multiline,
        style: settingsInputText.copyWith(fontFamily: 'monospace'),
        onSubmitted: (_) => _commit(),
        decoration: settingsInputDecoration(
          hint: '{"top_k": 40}',
        ).copyWith(isDense: true),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _error!,
            key: Key('${widget.id}-error'),
            style: TextStyle(color: SettingsText.errorColor, fontSize: 12),
          ),
        ),
    ],
  );
}

/// A command or a line to copy, in monospace with a copy button: what the
/// app never runs itself and the person pastes where it belongs.
class CopyBlock extends StatelessWidget {
  const CopyBlock({
    super.key,
    required this.id,
    required this.text,
    required this.label,
  });

  final String id;
  final String text;

  /// What the button says to a screen reader: «Copia il comando».
  final String label;

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.l10n.mpCopied;
    await Clipboard.setData(ClipboardData(text: text));
    messenger?.showSnackBar(SnackBar(content: Text(copied)));
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      color: Colors.black.withValues(alpha: 0.25),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SelectableText(
            text,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.4,
              color: Colors.white,
            ),
          ),
        ),
        IconButton(
          key: Key(id),
          tooltip: label,
          visualDensity: VisualDensity.compact,
          onPressed: () => _copy(context),
          icon: Icon(AppIcons.copy, size: AppIcons.smallSize),
          color: Colors.white70,
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Blocks.
// ---------------------------------------------------------------------------

/// A block of the editor: a title and its fields, with room between blocks.
class ParamBlock extends StatelessWidget {
  const ParamBlock({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        child: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      const SizedBox(height: 10),
      ...children,
    ],
  );
}

/// A block that starts closed: the sampling fields that most people leave.
class ParamExpansion extends StatelessWidget {
  const ParamExpansion({
    super.key,
    required this.id,
    required this.title,
    required this.children,
  });

  final String id;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
    child: ExpansionTile(
      key: Key(id),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 4),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      iconColor: Colors.white70,
      collapsedIconColor: Colors.white70,
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      children: children,
    ),
  );
}
