import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/widgets/project/project_identity_panel.dart';
import '../../providers/project_identity_provider.dart';
import '../hud/hud_theme.dart';
import '../../../../core/services/nullmotion/nullmotion_service.dart';
import 'brand_hub_panel.dart';

/// The two faces of a project's brand: who it is (the identity: name,
/// tagline, logo, palette, schemes, font names) and what it is made of (the
/// files under `.brainiac/identity/`: logo variants, graphics, fonts and
/// where each font comes from, the site, the video drafts).
enum BrandTab { identity, files }

/// «Brand» of a project (2026-12-19): the Identità editor and the brand's
/// files in one panel, one tab each, where they used to be two panels that
/// each showed the identity and each offered «Applica». One editor, one
/// «Applica» (in the Identità footer, beside «Salva»), one place for fonts.
///
/// Both tabs stay alive while the other shows (an [IndexedStack]): an edit
/// not yet saved in Identità survives a look at the files.
class ProjectBrandPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// The tab shown first, and the one the page switches to when it opens
  /// the panel on a given face (the old «Hub del brand» opens on [files]).
  final ValueListenable<BrandTab>? tab;

  /// Told whether the Identità editor holds edits the file does not have.
  final ValueNotifier<bool>? dirty;

  /// «Applica al progetto ▸» in the Identità footer.
  final VoidCallback? onApply;

  /// After a write that reached the disk (a save, a logo, a file).
  final VoidCallback? onSaved;

  /// Passed to the files tab; tests give a fake one.
  final NullMotionService? nullMotion;

  const ProjectBrandPanel({
    super.key,
    required this.projectPath,
    this.tab,
    this.dirty,
    this.onApply,
    this.onSaved,
    this.nullMotion,
  });

  @override
  ConsumerState<ProjectBrandPanel> createState() => _ProjectBrandPanelState();
}

class _ProjectBrandPanelState extends ConsumerState<ProjectBrandPanel> {
  late BrandTab _tab = widget.tab?.value ?? BrandTab.identity;

  /// The files are read when their tab is first built: not before it shows.
  late bool _filesBuilt = _tab == BrandTab.files;

  void _show(BrandTab tab) => setState(() {
    _tab = tab;
    if (tab == BrandTab.files) _filesBuilt = true;
  });

  @override
  void initState() {
    super.initState();
    widget.tab?.addListener(_followTab);
  }

  @override
  void didUpdateWidget(ProjectBrandPanel old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      old.tab?.removeListener(_followTab);
      widget.tab?.addListener(_followTab);
    }
  }

  @override
  void dispose() {
    widget.tab?.removeListener(_followTab);
    super.dispose();
  }

  void _followTab() {
    final next = widget.tab?.value;
    if (next != null && next != _tab && mounted) _show(next);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final identity = ref.watch(projectIdentityProvider(widget.projectPath));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: _TabButton(
                  key: const ValueKey('brand.tab.identity'),
                  icon: AppIcons.identity,
                  label: t.brTabIdentity,
                  hint: t.brTabIdentityHint,
                  selected: _tab == BrandTab.identity,
                  onTap: () => _show(BrandTab.identity),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TabButton(
                  key: const ValueKey('brand.tab.files'),
                  icon: Icons.perm_media_outlined,
                  label: t.brTabFiles,
                  hint: t.brTabFilesHint,
                  selected: _tab == BrandTab.files,
                  onTap: () => _show(BrandTab.files),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab.index,
            sizing: StackFit.expand,
            children: [
              ProjectIdentityPanel(
                projectPath: widget.projectPath,
                dirty: widget.dirty,
                onApply: widget.onApply,
                onSaved: widget.onSaved,
              ),
              if (_filesBuilt)
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                  child: BrandHubPanel(
                    nullMotion: widget.nullMotion,
                    projectPath: widget.projectPath,
                    identity: identity,
                    onChanged: widget.onSaved,
                    onShowIdentity: () => _show(BrandTab.identity),
                  ),
                )
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}

/// One of the two tabs: an icon, the name and a line under it; the chosen
/// one lit in the accent, as the page's other choices are.
class _TabButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    super.key,
    required this.icon,
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? HudTheme.accent : Colors.white;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      hint: hint,
      excludeSemantics: true,
      child: Material(
        color: selected
            ? HudTheme.accent.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected
                ? HudTheme.accent.withValues(alpha: 0.7)
                : Colors.white.withValues(alpha: 0.1),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color.withValues(alpha: 0.9)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? Colors.white : Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 11,
                        ),
                      ),
                    ],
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
