import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/theme/contrast.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/project_identity_service.dart';

/// One brand colour in the Identità panel: a big swatch, a `#RRGGBB` field
/// under it and, from the swatch, a popover with three HSL sliders, «Incolla» and — for
/// an optional colour — «Nessuno». A tap outside or Esc closes the popover
/// and leaves the colour as the sliders left it; with the popover closed, Esc
/// goes on to whoever holds the field (a panel, the page).
///
/// Every part says what it is to a screen reader: the chip its colour and
/// value («Primario: #6366F1»), the popover the colour it edits, each slider
/// its channel.
///
/// The field owns only what is being typed. [value] is the owner's: the
/// swatch shows it, and [onChanged] is called with every colour the user
/// arrives at (a valid hex normalised to uppercase, a slider position, the
/// clipboard) — never with a half-typed one, which instead says «Colore non
/// valido» and leaves the owner's colour alone ([onValidChanged] reports
/// that, so the owner can keep «Salva» off). An optional colour ([nullable])
/// may be emptied: that is `onChanged(null)`.
class HexSwatchField extends StatefulWidget {
  final String label;
  final BrandColor? value;
  final ValueChanged<BrandColor?> onChanged;

  /// May be empty («Nessuno»): secondary and accent.
  final bool nullable;

  /// Called with false when the text stops being a colour and with true when
  /// it is one again; not on every keystroke.
  final ValueChanged<bool>? onValidChanged;

  /// The clipboard's text for «Incolla». Defaults to the system clipboard;
  /// tests inject theirs.
  final Future<String?> Function()? readClipboard;

  const HexSwatchField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.nullable = false,
    this.onValidChanged,
    this.readClipboard,
  });

  @override
  State<HexSwatchField> createState() => _HexSwatchFieldState();
}

class _HexSwatchFieldState extends State<HexSwatchField> {
  static const double _chip = 58;
  static const double _popoverWidth = 300;

  late final TextEditingController _controller;
  final LayerLink _link = LayerLink();
  final OverlayPortalController _portal = OverlayPortalController();
  // One tap region for the field and its popover: a tap on either is not a
  // tap «outside».
  final Object _region = Object();

  /// The popover, focused when it opens so that Esc reaches it; and the
  /// chip, where the focus goes back when Esc closes it.
  final FocusNode _popoverFocus = FocusNode(debugLabel: 'hex-popover');
  final FocusNode _chipFocus = FocusNode(debugLabel: 'hex-chip');

  bool _valid = true;
  bool _pasteInvalid = false;
  late HSLColor _hsl;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value?.hex ?? '');
    _hsl = _hslOf(widget.value);
  }

  @override
  void didUpdateWidget(HexSwatchField old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    // The owner moved the colour (a suggestion, a reload). What the user
    // typed that already means this colour stays as typed.
    if (_parse(_controller.text, nullable: widget.nullable) ==
        _Parsed(widget.value)) {
      return;
    }
    _controller.text = widget.value?.hex ?? '';
    _hsl = _hslOf(widget.value);
    if (!_valid) {
      _valid = true;
      // The owner is rebuilding right now: tell it once it has finished.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onValidChanged?.call(true);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _popoverFocus.dispose();
    _chipFocus.dispose();
    super.dispose();
  }

  static HSLColor _hslOf(BrandColor? c) =>
      c == null ? HSLColor.fromAHSL(1, 0, 0, 0.5) : HSLColor.fromColor(c.color);

  /// The colour [text] means: `#RRGGBB`, with or without the `#`, either
  /// case. Empty is «none» for an optional colour; null is «not a colour».
  static _Parsed? _parse(String text, {required bool nullable}) {
    final t = text.trim();
    if (t.isEmpty) return nullable ? const _Parsed(null) : null;
    final c = BrandColor.tryParse(t.startsWith('#') ? t : '#$t');
    return c == null ? null : _Parsed(c);
  }

  void _setValid(bool valid) {
    if (valid == _valid) return;
    setState(() => _valid = valid);
    widget.onValidChanged?.call(valid);
  }

  void _onTyped(String text) {
    final parsed = _parse(text, nullable: widget.nullable);
    if (parsed == null) {
      _setValid(false);
      return;
    }
    _setValid(true);
    final color = parsed.color;
    if (color != null) {
      _hsl = HSLColor.fromColor(color.color);
      if (_controller.text != color.hex) {
        _controller.value = TextEditingValue(
          text: color.hex,
          selection: TextSelection.collapsed(offset: color.hex.length),
        );
      }
    }
    if (color != widget.value) widget.onChanged(color);
  }

  /// A colour the user arrived at without typing (slider, clipboard, none).
  void _choose(BrandColor? color) {
    _controller.value = TextEditingValue(
      text: color?.hex ?? '',
      selection: TextSelection.collapsed(offset: color?.hex.length ?? 0),
    );
    _pasteInvalid = false;
    _setValid(true);
    setState(() {});
    if (color != widget.value) widget.onChanged(color);
  }

  void _slide({double? hue, double? saturation, double? lightness}) {
    _hsl = HSLColor.fromAHSL(
      1,
      hue ?? _hsl.hue,
      saturation ?? _hsl.saturation,
      lightness ?? _hsl.lightness,
    );
    _choose(brandColorFromColor(_hsl.toColor()));
  }

  Future<void> _paste() async {
    final raw = await (widget.readClipboard ?? _systemClipboard)();
    if (!mounted) return;
    final parsed = _parse(raw ?? '', nullable: false);
    final color = parsed?.color;
    if (color == null) {
      setState(() => _pasteInvalid = true);
      return;
    }
    _hsl = HSLColor.fromColor(color.color);
    _choose(color);
  }

  static Future<String?> _systemClipboard() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  void _toggle() {
    if (_portal.isShowing) {
      _portal.hide();
    } else {
      _pasteInvalid = false;
      _hsl = _hslOf(widget.value);
      _portal.show();
      // Built in the next frame: focused once it is there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _portal.isShowing) _popoverFocus.requestFocus();
      });
    }
    setState(() {});
  }

  /// Esc while the popover is open, from the popover or from the field:
  /// it closes, and the colour stays as it is. Closed, Esc is not ours.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_portal.isShowing) {
      return KeyEventResult.ignored;
    }
    final fromPopover = _popoverFocus.hasFocus;
    _portal.hide();
    setState(() {});
    if (fromPopover) _chipFocus.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      // Above the portal: the popover is its child in the focus tree too.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: _popover,
          child: TapRegion(
            groupId: _region,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _chipButton(context),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('hex-input'),
                  controller: _controller,
                  onChanged: _onTyped,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
                    LengthLimitingTextInputFormatter(7),
                  ],
                  style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    // A size down: three fields side by side on a phone
                    // leave «Secondario» barely 80 px.
                    label: Text(
                      widget.label,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    hintText: widget.nullable
                        ? context.l10n.hexNone
                        : '#RRGGBB',
                    errorText: _valid ? null : context.l10n.hexInvalid,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chipButton(BuildContext context) {
    final color = widget.value?.color;
    // A swatch is only a colour to the eye: the screen reader hears whose
    // colour it is and what it holds.
    return Semantics(
      container: true,
      button: true,
      label:
          '${widget.label}: ${widget.value?.hex ?? context.l10n.hexNoneLower}',
      child: Tooltip(
        message: context.l10n.hexChoose,
        child: InkWell(
          key: const Key('hex-chip'),
          focusNode: _chipFocus,
          borderRadius: BorderRadius.circular(16),
          onTap: _toggle,
          child: Container(
            key: const Key('hex-swatch'),
            height: _chip,
            alignment: Alignment.bottomRight,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _portal.isShowing
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.35),
                width: _portal.isShowing ? 2 : 1,
              ),
            ),
            child: Icon(
              color == null ? AppIcons.add : AppIcons.pipette,
              size: 15,
              color: color == null ? Colors.white : onColor(color),
            ),
          ),
        ),
      ),
    );
  }

  /// How far left the popover goes to stay in the window.
  double _inside(BuildContext context) {
    final box = this.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return 0;
    final left = box.localToGlobal(Offset.zero).dx;
    final room = MediaQuery.sizeOf(context).width - 12 - _popoverWidth - left;
    return room >= 0 ? 0 : math.max(room, 12 - left);
  }

  Widget _popover(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: Offset(_inside(context), 4),
        child: TapRegion(
          groupId: _region,
          onTapOutside: (_) {
            _portal.hide();
            setState(() {});
          },
          child: Focus(
            focusNode: _popoverFocus,
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: context.l10n.hexColorOf(widget.label),
              child: Material(
                elevation: 12,
                color: HudTheme.panel,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                ),
                child: SizedBox(
                  width: _popoverWidth,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _slider(context.l10n.hexHue, _hsl.hue, 360, [
                          for (var h = 0; h <= 360; h += 60)
                            HSLColor.fromAHSL(1, h % 360, 0.9, 0.55),
                        ], (v) => _slide(hue: v)),
                        _slider(
                          context.l10n.hexSaturation,
                          _hsl.saturation,
                          1,
                          [_hsl.withSaturation(0), _hsl.withSaturation(1)],
                          (v) => _slide(saturation: v),
                        ),
                        _slider(context.l10n.hexLightness, _hsl.lightness, 1, [
                          _hsl.withLightness(0),
                          _hsl.withLightness(0.5),
                          _hsl.withLightness(1),
                        ], (v) => _slide(lightness: v)),
                        Wrap(
                          children: [
                            TextButton.icon(
                              onPressed: _paste,
                              icon: Icon(AppIcons.paste, size: 15),
                              label: Text(context.l10n.hexPaste),
                            ),
                            if (widget.nullable)
                              TextButton(
                                onPressed: () => _choose(null),
                                child: Text(context.l10n.hexNone),
                              ),
                          ],
                        ),
                        if (_pasteInvalid)
                          Padding(
                            padding: EdgeInsets.only(left: 8, bottom: 4),
                            child: Text(
                              context.l10n.hexInvalid,
                              style: TextStyle(
                                color: AppColors.systemRed,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double max,
    List<HSLColor> track,
    ValueChanged<double> onChanged,
  ) {
    // One node: the slider is read with the channel written beside it.
    return MergeSemantics(
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          // The track shows where the thumb would take the colour.
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 20,
                  right: 20,
                  height: 12,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      gradient: LinearGradient(
                        colors: [for (final c in track) c.toColor()],
                      ),
                    ),
                  ),
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 12,
                    activeTrackColor: Colors.transparent,
                    inactiveTrackColor: Colors.transparent,
                    thumbColor: Colors.white,
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 20,
                    ),
                  ),
                  child: Slider(
                    value: value.clamp(0, max).toDouble(),
                    min: 0,
                    max: max,
                    onChanged: onChanged,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What a hex field's text means: a colour, or — for an optional colour —
/// none. A wrapper because «none» (null) must be told from «not a colour».
class _Parsed {
  final BrandColor? color;
  const _Parsed(this.color);

  @override
  bool operator ==(Object other) => other is _Parsed && other.color == color;

  @override
  int get hashCode => color.hashCode;
}
