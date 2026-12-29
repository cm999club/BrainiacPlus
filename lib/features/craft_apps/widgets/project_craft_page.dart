import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../ai_assistant/widgets/project/panel_chrome.dart';
import '../../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../../settings/providers/extended_settings_provider.dart';
import '../craft_context_block.dart' show craftRootsSee;
import '../craft_open_plan.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import '../providers/project_craft_provider.dart';
import 'craft_app_logo.dart';
import 'craft_file_tile.dart';
import 'craft_l10n.dart';
import 'project_craft_card.dart';
import 'project_craft_panel.dart';

/// The «App creative» panel of the Kit: which app to add now (the ones that
/// open files already in the project come as big buttons), then the linked
/// apps and their files ([ProjectCraftPanel]). The bar of the ticked files is
/// the foot of the panel, always in sight.
class ProjectCraftPage extends ConsumerStatefulWidget {
  const ProjectCraftPage({super.key, required this.projectPath});

  final String projectPath;

  @override
  ConsumerState<ProjectCraftPage> createState() => _ProjectCraftPageState();
}

class _ProjectCraftPageState extends ConsumerState<ProjectCraftPage> {
  /// How many suggestions show as buttons; the rest are in the menu.
  static const _suggested = 3;

  late final Map<String, int> _counts = craftFileCountsByApp(
    craftFilesOf(widget.projectPath, limit: 200),
  );

  Future<void> _link(String id) =>
      linkCraftApp(context, ref, widget.projectPath, id);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final link = ref.watch(projectCraftProvider(widget.projectPath));
    final suite = ref.watch(craftSuiteProvider);
    final extraRoots = ref.watch(
      extendedSettingsProvider.select((s) => s.projectRoots),
    );
    final roots = effectiveProjectRoots(
      home: userHomeDir() ?? '',
      extra: extraRoots,
    );
    final unseen = !link.isEmpty && !craftRootsSee(widget.projectPath, roots);
    // Until the suite is read no app is taken for missing.
    final known = suite.loaded && suite.error == null;
    final suggestions = [
      for (final app in craftSuite)
        if (!link.apps.contains(app.id) &&
            (_counts[app.id] ?? 0) > 0 &&
            (!known || suite.installed.containsKey(app.id)))
          app,
    ]..sort((a, b) => _counts[b.id]!.compareTo(_counts[a.id]!));
    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.craftApps,
            title: t.cafTitle,
            hint: t.cafHint,
          ),
          if (unseen) GlassNotice(text: t.cafFolderWarning),
          for (final id in link.unknown) GlassNotice(text: t.cafUnknownApp(id)),
        ],
        content: [
          if (link.isEmpty && link.unknown.isEmpty)
            GlassEmpty(
              icon: AppIcons.craftApps,
              title: t.cafEmptyTitle,
              text: t.cafEmptyBody,
            ),
          if (suggestions.isNotEmpty)
            GlassSection(
              title: t.cafForProjectFiles,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final app in suggestions.take(_suggested))
                    GlassTile(
                      key: ValueKey('craft.suggest.${app.id}'),
                      leading: CraftAppLogo(
                        app: app,
                        iconPath: suite.icons[app.id],
                        size: 36,
                      ),
                      title: t.cafLinkApp(app.name),
                      subtitle: t.cafLabelOpens(
                        app.labelIn(t),
                        '${_counts[app.id]}',
                      ),
                      trailing: const Icon(
                        AppIcons.add,
                        size: 20,
                        color: Colors.white,
                      ),
                      onTap: () => _link(app.id),
                    ),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: CraftAddAppButton(
                linked: link.apps.toSet(),
                installed: suite.installed,
                icons: suite.icons,
                fileCounts: _counts,
                known: known,
                onOpened: () => readSuiteOnce(ref),
                onPick: _link,
              ),
            ),
          ),
          // Keyed: a suggestion that comes or goes above must not make it a
          // new panel (its filter and «Ripristina» live in there).
          ProjectCraftPanel(
            key: const ValueKey('craft.panel'),
            projectPath: widget.projectPath,
            showSelectionBar: false,
          ),
        ],
        footer: CraftSelectionBar(
          projectPath: widget.projectPath,
          docked: true,
        ),
      ),
    );
  }
}
