import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// A small coloured label on a tile: «Debian», «Flatpak», «0.23.1
/// disponibile».
class AppTileBadge {
  const AppTileBadge(this.text, this.tone, {this.key});
  final String text;
  final Color tone;
  final Key? key;
}

/// Grid or list: the two views of a set of apps (Pacchetti, ArtCraft).
enum AppTilesView { grid, list }

/// The toggle between the two views, with the same keys everywhere.
class AppViewToggle extends StatelessWidget {
  const AppViewToggle({super.key, required this.view, required this.onChanged});

  final AppTilesView view;
  final ValueChanged<AppTilesView> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget button(AppTilesView v, IconData icon, String tip) {
      final on = v == view;
      return Semantics(
        button: true,
        selected: on,
        label: tip,
        excludeSemantics: true,
        child: Tooltip(
          message: tip,
          child: InkWell(
            key: ValueKey('apps-view-${v.name}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              if (!on) onChanged(v);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: on
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 18,
                color: Colors.white.withValues(alpha: on ? 1 : 0.6),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            AppTilesView.grid,
            Icons.grid_view_rounded,
            context.l10n.ctGrid,
          ),
          button(
            AppTilesView.list,
            Icons.view_list_rounded,
            context.l10n.ctList,
          ),
        ],
      ),
    );
  }
}

/// A search field for a set of apps.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    this.hint,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search,
            size: 18,
            color: Colors.white.withValues(alpha: 0.7),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              cursorColor: Colors.white,
              decoration: InputDecoration(
                isDense: true,
                hintText: hint ?? context.l10n.ctSearch,
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                ),
                border: InputBorder.none,
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => controller.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: context.l10n.ctClear,
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    color: Colors.white.withValues(alpha: 0.7),
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.badge);
  final AppTileBadge badge;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: badge.key,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: badge.tone.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: badge.tone.withValues(alpha: 0.45)),
      ),
      child: Text(
        badge.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: badge.tone,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// An app as a square tile: the icon big, the name under it.
class AppGridTile extends StatefulWidget {
  const AppGridTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badges = const [],
    this.onTap,
    this.accent = const Color(0xFF6366F1),
  });

  final Widget icon;
  final String title;
  final String? subtitle;
  final List<AppTileBadge> badges;
  final VoidCallback? onTap;
  final Color accent;

  @override
  State<AppGridTile> createState() => _AppGridTileState();
}

class _AppGridTileState extends State<AppGridTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _hover ? 1.03 : 1,
        duration: const Duration(milliseconds: 140),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(16),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    widget.accent.withValues(alpha: _hover ? 0.16 : 0.08),
                    Colors.white.withValues(alpha: 0.03),
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _hover
                      ? widget.accent.withValues(alpha: 0.6)
                      : Colors.white.withValues(alpha: 0.10),
                ),
              ),
              child: Column(
                children: [
                  widget.icon,
                  const SizedBox(height: 10),
                  Text(
                    widget.title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  if (widget.subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 4,
                    runSpacing: 4,
                    children: [for (final b in widget.badges) _Badge(b)],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An app as a row: icon, name and what it is, labels at the end.
class AppListRow extends StatelessWidget {
  const AppListRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.detail,
    this.badges = const [],
    this.trailing,
    this.onTap,
  });

  final Widget icon;
  final String title;
  final String? subtitle;

  /// A third, quieter line (a description).
  final String? detail;
  final List<AppTileBadge> badges;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: Colors.white.withValues(alpha: 0.05),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              icon,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 12,
                        ),
                      ),
                    if (detail != null)
                      Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Wrap(spacing: 4, children: [for (final b in badges) _Badge(b)]),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
