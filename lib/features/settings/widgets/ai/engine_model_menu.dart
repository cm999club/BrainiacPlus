import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/model_maker.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';

/// The look of an engine's model menu, shared by Qwen's GGUF menu and DS4's
/// model menu: the closed trigger, one card per model with its logo and its
/// specs in groups, the state pill. Each engine keeps its own choosing and
/// restarting; this file only draws (the user's «dropdown moderno … con
/// tutte le specifiche», 2026-11-20).

/// One spec row: icon, label, value, and when it was measured if it says.
class EngineModelSpec {
  final IconData icon;
  final String label;
  final String value;
  final String? note;

  const EngineModelSpec(this.icon, this.label, this.value, {this.note});
}

/// A titled group of spec rows: «Memoria», «Prestazioni»…
class EngineModelGroup {
  final String title;
  final List<EngineModelSpec> specs;

  const EngineModelGroup(this.title, this.specs);
}

/// What the menu says of one model.
class EngineModelEntry {
  /// Part of its widget key: `<prefix>.item.<id>`.
  final String id;
  final String title;

  /// The closed menu's second line.
  final String line;

  /// The logo; null draws the generic brain (a model with no known maker).
  final ModelMaker? maker;
  final ModelMaker? badge;

  /// Who made what, under the title: each with its small logo.
  final List<(ModelMaker, String)> credits;
  final List<EngineModelGroup> groups;

  /// False: shown greyed, not chosen — [disabledReason] says why.
  final bool enabled;
  final String? disabledReason;

  const EngineModelEntry({
    required this.id,
    required this.title,
    required this.line,
    required this.maker,
    this.badge,
    this.credits = const [],
    this.groups = const [],
    this.enabled = true,
    this.disabledReason,
  });
}

/// What the closed menu says of the model it shows. [busy]: the engine is
/// starting, stopping or restarting.
enum EngineModelSlot { loaded, nextStart, busy, unknown }

/// The menu panel: the dark glass of the settings cards, opaque. At 0.97 the
/// page under the menu showed through its rows (review, 2026-11-20).
const engineModelMenuPanel = HudTheme.panel;

/// [value] with no line break after its hyphens: «UD-Q4_K_XL» split as
/// «UD-» / «Q4_K_XL» in a narrow column. A WORD JOINER after each hyphen
/// forbids the break (UAX #14) and draws nothing; the non-breaking hyphen
/// U+2011 would have been simpler, but Ubuntu, the font Linux gives the app,
/// has no glyph for it (a box, in a real-font render). Spaces still break a
/// long value.
String unbreakable(String value) => value.replaceAll('-', '-⁠');

/// The menu's style: as wide as its trigger, opaque, rounded.
MenuStyle engineModelMenuStyle(double width) => MenuStyle(
  backgroundColor: const WidgetStatePropertyAll(engineModelMenuPanel),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(10),
  padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
  minimumSize: WidgetStatePropertyAll(Size(width, 0)),
  maximumSize: WidgetStatePropertyAll(Size(width, double.infinity)),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
    ),
  ),
);

/// A menu item's style.
ButtonStyle engineModelItemStyle() => MenuItemButton.styleFrom(
  padding: const EdgeInsets.all(14),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  overlayColor: Colors.white,
);

/// The closed menu: logo, name, one line of specs, the state pill and ⌄.
class EngineModelTrigger extends StatelessWidget {
  final FocusNode focusNode;
  final bool focused;

  /// The widget keys' prefix: `<prefix>.trigger`, `<prefix>.state`.
  final String keyPrefix;

  /// What Orca calls the menu: «Modello di Qwen».
  final String semanticsName;

  /// What the engine is doing right now, when [slot] is busy.
  final String? activity;

  /// Null: a model outside the list is loaded ([fileName]).
  final EngineModelEntry? entry;
  final String? fileName;

  /// The second line, and what Orca adds, for a model outside the list.
  final String? unknownLine;
  final EngineModelSlot slot;
  final bool open;
  final VoidCallback onTap;

  const EngineModelTrigger({
    super.key,
    required this.focusNode,
    required this.focused,
    required this.keyPrefix,
    required this.semanticsName,
    required this.activity,
    required this.entry,
    required this.fileName,
    this.unknownLine,
    required this.slot,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final title = e?.title ?? fileName ?? '';
    final unknownLine = this.unknownLine ?? context.l10n.emStartedFromTerminal;
    final line = e?.line ?? unknownLine;
    final state = switch (slot) {
      EngineModelSlot.loaded => e == null ? null : context.l10n.mmLoaded,
      EngineModelSlot.nextStart => context.l10n.mmNextStart,
      EngineModelSlot.busy => activity,
      EngineModelSlot.unknown => null,
    };
    final outside = e == null ? ', $unknownLine' : '';
    final maker = e?.maker;
    return Semantics(
      button: true,
      expanded: open,
      focusable: true,
      focused: focused,
      enabled: slot != EngineModelSlot.busy,
      label:
          '$semanticsName: $title$outside'
          '${state == null ? '' : ', $state'}',
      onTap: slot == EngineModelSlot.busy ? null : onTap,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('$keyPrefix.trigger'),
          focusNode: focusNode,
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.white.withValues(alpha: open ? 0.30 : 0.14),
              ),
            ),
            child: Row(
              children: [
                if (maker != null)
                  ModelLogo(maker: maker, badge: e?.badge)
                else
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      AppIcons.brain,
                      size: 24,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                if (state != null) ...[
                  const SizedBox(width: 10),
                  EngineModelPill(
                    key: ValueKey('$keyPrefix.state'),
                    label: state,
                    busy: slot == EngineModelSlot.busy,
                  ),
                ],
                const SizedBox(width: 8),
                Icon(
                  open ? AppIcons.chevronUp : AppIcons.chevronDown,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The state of a model: «Caricato», «Al prossimo avvio», «Riavvio…».
class EngineModelPill extends StatelessWidget {
  final String label;
  final bool busy;

  const EngineModelPill({super.key, required this.label, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final tone = busy ? HudTheme.amber : HudTheme.ok;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tone.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// One model in the open menu: logo, name, who made what, then the specs in
/// groups, one icon per row; greyed with its reason when it cannot be
/// chosen.
class EngineModelCard extends StatelessWidget {
  final EngineModelEntry entry;
  final double width;
  final bool loaded;
  final bool chosen;
  final bool nextStart;
  final String? hint;

  const EngineModelCard({
    super.key,
    required this.entry,
    required this.width,
    required this.loaded,
    required this.chosen,
    required this.nextStart,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final maker = entry.maker;
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (maker != null)
              ModelLogo(maker: maker, size: 52, badge: entry.badge)
            else
              SizedBox(
                width: 52,
                height: 52,
                child: Icon(
                  AppIcons.brain,
                  size: 28,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (entry.credits.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        for (final (maker, what) in entry.credits)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ModelLogo(maker: maker, size: 16),
                              const SizedBox(width: 6),
                              // A credit longer than the card (DavidAU's on
                              // Turbo, a narrow window) wraps beside its
                              // logo instead of overflowing.
                              Flexible(
                                child: Text(
                                  what,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.7),
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (loaded) ...[
              const SizedBox(width: 10),
              EngineModelPill(label: context.l10n.mmLoaded),
            ] else if (nextStart) ...[
              const SizedBox(width: 10),
              EngineModelPill(label: context.l10n.mmNextStart),
            ],
            const SizedBox(width: 8),
            SizedBox(
              width: 20,
              child: chosen
                  ? Icon(AppIcons.check, size: 18, color: HudTheme.accent)
                  : null,
            ),
          ],
        ),
        if (entry.groups.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.10),
            ),
          ),
          const SizedBox(height: 12),
          EngineModelSpecs(groups: entry.groups, width: width),
        ],
        if (hint != null) _Note(icon: AppIcons.refresh, text: hint!),
        if (!entry.enabled && entry.disabledReason != null)
          _Note(icon: AppIcons.info, text: entry.disabledReason!),
      ],
    );
    // Greyed, not hidden: what it would take to choose it stays readable.
    return entry.enabled ? card : Opacity(opacity: 0.6, child: card);
  }
}

/// A line under a card: why it restarts the engine, or why it cannot be
/// chosen.
class _Note extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Note({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: 14,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The spec groups of a model: side by side from 560 px, else stacked.
class EngineModelSpecs extends StatelessWidget {
  final List<EngineModelGroup> groups;

  /// The room there is, when the caller knows it. A menu must say it: it
  /// measures its rows before laying them out, and a [LayoutBuilder] cannot
  /// be measured.
  final double? width;

  const EngineModelSpecs({super.key, required this.groups, this.width});

  @override
  Widget build(BuildContext context) {
    final width = this.width;
    return width != null
        ? _groups(width)
        : LayoutBuilder(
            builder: (context, constraints) => _groups(constraints.maxWidth),
          );
  }

  Widget _groups(double width) {
    final wide = width >= 560;
    final gap = wide ? const SizedBox(width: 18) : const SizedBox(height: 10);
    return Flex(
      direction: wide ? Axis.horizontal : Axis.vertical,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) gap,
          if (wide) Expanded(child: _Group(g)) else _Group(g),
        ],
      ],
    );
  }
}

/// A titled group of spec rows.
class _Group extends StatelessWidget {
  final EngineModelGroup group;

  const _Group(this.group);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          group.title,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.75),
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 6),
        for (final spec in group.specs) _Spec(spec),
      ],
    );
  }
}

/// One spec: icon, label, value, and when it was measured if it says.
class _Spec extends StatelessWidget {
  final EngineModelSpec spec;

  const _Spec(this.spec);

  @override
  Widget build(BuildContext context) {
    final dim = Colors.white.withValues(alpha: 0.75);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(spec.icon, size: 15, color: dim),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${spec.label} ',
                    style: TextStyle(color: dim),
                  ),
                  TextSpan(
                    text: unbreakable(spec.value),
                    style: const TextStyle(color: Colors.white),
                  ),
                  if (spec.note != null)
                    TextSpan(
                      text: '\n${spec.note}',
                      style: TextStyle(color: dim, fontSize: 11.5),
                    ),
                ],
              ),
              style: const TextStyle(fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
