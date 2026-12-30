import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/dialogs/room_dialog.dart'
    show RoomDialog, RoomDialogSize, showRoomDialog;
import '../widgets/hud/hud_theme.dart';

/// One panel the page can show, as the gallery offers it.
class PanelGalleryEntry {
  final String id;
  final IconData icon;

  /// Instead of [icon]: the official sign of the product the panel is.
  final Widget Function(double size)? art;
  final String label;
  final String hint;
  final Color color;

  /// The section it is listed under.
  final String section;

  /// The size the panel opens at: the preview draws it at that size and
  /// scales it into the frame.
  final Size size;

  /// Already on the page (a tile or a floating window).
  final bool open;

  /// False for a panel whose content starts processes or probes the
  /// machine: the preview shows its card, not the panel.
  final bool livePreview;

  const PanelGalleryEntry({
    required this.id,
    required this.icon,
    this.art,
    required this.label,
    required this.hint,
    required this.color,
    required this.section,
    required this.size,
    this.open = false,
    this.livePreview = true,
  });
}

/// What the gallery answers for «Crea un pannello…».
const kGalleryCreatePanel = '__create__';

/// «Aggiungi una scheda»: every panel of the page as a card, grouped, with
/// a live preview of the one under the pointer (spec 2026-12-16, §1): what
/// the ⋯ menu listed as rows of text. Answers the chosen id, or
/// [kGalleryCreatePanel], or null.
Future<String?> showPanelGallery(
  BuildContext context, {
  required List<PanelGalleryEntry> entries,
  required Widget Function(String id) preview,
  String? title,
  String? subtitle,
  String? addLabel,
}) => showRoomDialog<String>(
  context,
  builder: (_) => PanelGallery(
    entries: entries,
    preview: preview,
    title: title,
    subtitle: subtitle,
    addLabel: addLabel,
  ),
);

class PanelGallery extends StatefulWidget {
  final List<PanelGalleryEntry> entries;
  final Widget Function(String id) preview;

  /// The board's own words; null = the project page's.
  final String? title, subtitle, addLabel;

  const PanelGallery({
    super.key,
    required this.entries,
    required this.preview,
    this.title,
    this.subtitle,
    this.addLabel,
  });

  @override
  State<PanelGallery> createState() => _PanelGalleryState();
}

class _PanelGalleryState extends State<PanelGallery> {
  String _query = '';
  late String _selected = kGalleryCreatePanel;
  final _search = FocusNode(debugLabel: 'gallery.search');

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  PanelGalleryEntry? get _entry {
    for (final e in widget.entries) {
      if (e.id == _selected) return e;
    }
    return null;
  }

  bool _matches(PanelGalleryEntry e) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return e.label.toLowerCase().contains(q) ||
        e.hint.toLowerCase().contains(q) ||
        e.section.toLowerCase().contains(q);
  }

  void _pick(String id) => Navigator.of(context).pop(id);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    // The shell is as wide as the window allows (RoomDialogSize.gallery).
    final width = MediaQuery.sizeOf(context).width - 32;
    final withPreview = width >= 820;
    final shown = widget.entries.where(_matches).toList();
    final sections = <String, List<PanelGalleryEntry>>{};
    for (final e in shown) {
      (sections[e.section] ??= []).add(e);
    }

    final grid = ListView(
      key: const ValueKey('gallery.list'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: [
        if (_query.trim().isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _CreateCard(
              selected: _selected == kGalleryCreatePanel,
              onHover: () => setState(() => _selected = kGalleryCreatePanel),
              onTap: () => _pick(kGalleryCreatePanel),
            ),
          ),
        for (final MapEntry(key: section, value: list) in sections.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
            child: Text(
              section.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                letterSpacing: 2,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final e in list)
                _EntryCard(
                  entry: e,
                  selected: e.id == _selected,
                  onHover: () => setState(() => _selected = e.id),
                  onTap: () => withPreview
                      ? (_selected == e.id
                            ? _pick(e.id)
                            : setState(() => _selected = e.id))
                      : _pick(e.id),
                ),
            ],
          ),
        ],
        if (shown.isEmpty && _query.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              t.pgNoMatch(_query.trim()),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60),
            ),
          ),
      ],
    );

    return RoomDialog(
      title: widget.title ?? t.pgTitle,
      subtitle: widget.subtitle ?? t.pgSubtitle,
      icon: Icons.dashboard_customize_outlined,
      iconColor: HudTheme.accentGlow,
      size: RoomDialogSize.gallery,
      maxHeight: 720,
      tight: true,
      closeKey: const ValueKey('gallery.close'),
      initialFocus: _search,
      top: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: TextField(
          key: const ValueKey('gallery.search'),
          focusNode: _search,
          onChanged: (v) => setState(() => _query = v),
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            hintText: t.pgSearch,
            prefixIcon: const Icon(Icons.search, size: 17),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(7),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
      body: const [],
      panel: withPreview
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: grid),
                SizedBox(
                  width: 380,
                  child: _PreviewPane(
                    entry: _entry,
                    preview: widget.preview,
                    onAdd: () => _pick(_selected),
                    addLabel: widget.addLabel,
                  ),
                ),
              ],
            )
          : grid,
    );
  }
}

class _CreateCard extends StatelessWidget {
  final bool selected;
  final VoidCallback onHover, onTap;
  const _CreateCard({
    required this.selected,
    required this.onHover,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: InkWell(
        key: const ValueKey('gallery.create'),
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HudTheme.accentGlow.withValues(
              alpha: selected ? 0.16 : 0.08,
            ),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: HudTheme.accentGlow.withValues(
                alpha: selected ? 0.9 : 0.4,
              ),
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.add_circle_outline, color: HudTheme.accentGlow),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.pdCreatePanel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      t.pgCreateHint,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  final PanelGalleryEntry entry;
  final bool selected;
  final VoidCallback onHover, onTap;

  const _EntryCard({
    required this.entry,
    required this.selected,
    required this.onHover,
    required this.onTap,
  });

  /// 112 px at the normal text size: 24 of padding, the 30 px icon and the
  /// 8 under it, a 13 px name and two lines of 11.5 px hint (1.3 each).
  /// Larger text makes the card taller, never cuts the hint.
  static double _cardHeight(TextScaler s) => math.max(
    112,
    24 + 30 + 8 + 2 + s.scale(13) * 1.4 + s.scale(11.5) * 1.3 * 2 + 4,
  );

  @override
  Widget build(BuildContext context) {
    final c = entry.color;
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          key: ValueKey('gallery.entry.${entry.id}'),
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 196,
            // Room for the icon, a line of name and two of hint at the text
            // size the person chose: at 112 px fixed, a larger text cut the
            // hint's second line in half.
            height: _cardHeight(MediaQuery.textScalerOf(context)),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: selected
                  ? c.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected
                    ? c.withValues(alpha: 0.9)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    entry.art?.call(30) ??
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: c.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(entry.icon, size: 16, color: c),
                        ),
                    const Spacer(),
                    if (entry.open)
                      Tooltip(
                        key: const ValueKey('gallery.open'),
                        message: context.l10n.pgOnPage,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: HudTheme.ok,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Expanded(
                  child: Text(
                    entry.hint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 11.5,
                      height: 1.3,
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
}

/// The selected panel, drawn for real at the size it opens at, scaled into
/// the frame and out of reach of the pointer.
class _PreviewPane extends StatelessWidget {
  final PanelGalleryEntry? entry;
  final Widget Function(String id) preview;
  final VoidCallback onAdd;
  final String? addLabel;

  const _PreviewPane({
    required this.entry,
    required this.preview,
    required this.onAdd,
    this.addLabel,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = entry;
    final color = e?.color ?? HudTheme.accentGlow;
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 4, 20, 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t.pgGalleryPreview,
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 2,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            e?.label ?? t.pdCreatePanel,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            e?.hint ?? t.pgCreateHint,
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: HudTheme.background,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: e == null || !e.livePreview
                    ? Center(
                        child: Icon(
                          e?.icon ?? Icons.dashboard_customize_outlined,
                          size: 56,
                          color: color.withValues(alpha: 0.7),
                        ),
                      )
                    : IgnorePointer(
                        child: ExcludeFocus(
                          child: ExcludeSemantics(
                            child: FittedBox(
                              key: ValueKey('gallery.preview.${e.id}'),
                              child: SizedBox.fromSize(
                                size: e.size,
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: preview(e.id),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('gallery.add'),
            onPressed: onAdd,
            icon: Icon(e == null ? Icons.add : Icons.add_to_queue, size: 18),
            label: Text(
              e == null
                  ? t.pdCreatePanel
                  : (e.open ? t.pgShow : addLabel ?? t.pgAdd),
            ),
          ),
        ],
      ),
    );
  }
}
