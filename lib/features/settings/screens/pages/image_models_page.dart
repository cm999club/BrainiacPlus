import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/image_engine/model_types.dart';
import '../../../../core/layout/breakpoints.dart';
import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart' show ModelFile;
import '../../../../core/model_catalog/recipe_state.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/image_engine_providers.dart';
import '../../providers/image_models_providers.dart';
import '../../providers/machine_providers.dart';
import '../../providers/model_downloads_provider.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/ai/model_params/param_controls.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_grid.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_text.dart';
import 'settings_subpage.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The titles of the workflows and recipes that declare each file, by
/// `<folder pair head>/<file name>` (what [installedByType] reads). The
/// workflows come first, as ComfyUI names them; then the recipes.
final imageModelsUsageProvider =
    Provider.autoDispose<Map<String, List<String>>>((ref) {
      final usage = <String, List<String>>{};
      void add(String folder, String fileName, String title) {
        final titles = usage.putIfAbsent(
          '${pairHead(folder)}/$fileName',
          () => [],
        );
        if (!titles.contains(title)) titles.add(title);
      }

      final snapshot = ref.watch(comfyTemplatesProvider).valueOrNull;
      for (final t in snapshot?.templates ?? const []) {
        if (!t.workflowRead) continue;
        for (final f in t.files) {
          add(f.directory, f.name, t.title);
        }
      }
      for (final recipe in recipeEntries) {
        for (final f in recipe.files) {
          add(f.folder, f.fileName, recipe.title);
        }
      }
      return usage;
    });

/// «Modelli delle immagini»: what ComfyUI's models folder holds, by type,
/// and which workflows and recipes use each file.
class ImageModelsPage extends ConsumerWidget {
  const ImageModelsPage({super.key});

  static const title = 'Modelli delle immagini';

  /// Pushes the page over the settings: Esc and «Indietro» go back there.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ImageModelsPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(modelFolderIndexProvider).valueOrNull;
    final usage = ref.watch(imageModelsUsageProvider);
    final groups = index == null
        ? const <ModelTypeGroup>[]
        : installedByType(index, usedBy: usage);
    final withFiles = [
      for (final g in groups)
        if (g.files.isNotEmpty) g,
    ];
    final empty = [
      for (final g in groups)
        if (g.files.isEmpty) g.type.label,
    ];
    // A card gap between the cards and around the «Vuote» line, as on the
    // pages «Funzioni» and «Consigliati».
    const gap = SizedBox(height: SettingsSpacing.cardGap);
    return SettingsSubpage(
      title: context.l10n.pgModelsTitle,
      subtitle: context.l10n.pgModelsSub,
      // The types in a grid on a desktop (user, 2026-12-15).
      maxContentWidth: Breakpoints.maxContent,
      children: [
        if (index == null)
          SettingsCard(child: Text(context.l10n.pgReadingFolder))
        else ...[
          if (withFiles.isNotEmpty) ...[
            SettingsGrid(
              minTileWidth: 400,
              maxColumns: 3,
              gap: SettingsSpacing.cardGap,
              // Each card keeps its own height: one with 40 files would
              // stretch the two beside it.
              equalHeights: false,
              children: [for (final g in withFiles) _TypeCard(group: g)],
            ),
            gap,
          ],
          if (empty.isNotEmpty) ...[
            Text(
              context.l10n.pgEmptyTypes(empty.join(', ')),
              style: SettingsText.detail,
            ),
            gap,
          ],
          // Read only in part (ruling R61): their counts are what was read.
          if (index.cutFolders.isNotEmpty) ...[
            Text(
              _sentence(cutFoldersWords(index.cutFolders)),
              key: const ValueKey('image.models.cut'),
              style: SettingsText.detail,
            ),
            gap,
          ],
          _Foot(index: index),
        ],
      ],
    );
  }
}

/// [words] as a sentence: its first letter up, a full stop at its end.
String _sentence(String words) =>
    '${words[0].toUpperCase()}${words.substring(1)}.';

/// Which files of a type its card shows.
enum _Show { all, used, unused }

/// In which order.
enum _Order { name, size }

/// How many files a card lists before «Mostra tutti».
const _filesFirst = 6;

/// One type of model: its name, files and weight; two menus, which files
/// (all, in use, unused) and in which order (by name, by weight), when it
/// has more than one; then a tile per file with what uses it.
class _TypeCard extends StatefulWidget {
  const _TypeCard({required this.group});

  final ModelTypeGroup group;

  @override
  State<_TypeCard> createState() => _TypeCardState();
}

class _TypeCardState extends State<_TypeCard> {
  _Show _show = _Show.all;
  _Order _order = _Order.name;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final n = group.files.length;
    final used = group.files.where((m) => m.usedBy.isNotEmpty).length;
    String showWords(_Show s) => switch (s) {
      _Show.all => context.l10n.pgFilesAll(n),
      _Show.used => context.l10n.pgFilesUsed(used),
      _Show.unused => context.l10n.pgFilesUnused(n - used),
    };
    String orderWords(_Order o) => switch (o) {
      _Order.name => context.l10n.pgSortName,
      _Order.size => context.l10n.pgSortSize,
    };
    final files = [
      for (final m in group.files)
        if (switch (_show) {
          _Show.all => true,
          _Show.used => m.usedBy.isNotEmpty,
          _Show.unused => m.usedBy.isEmpty,
        })
          m,
    ];
    if (_order == _Order.size) {
      files.sort((a, b) => b.file.bytes.compareTo(a.file.bytes));
    } else {
      files.sort(
        (a, b) => a.file.relPath.toLowerCase().compareTo(
          b.file.relPath.toLowerCase(),
        ),
      );
    }
    final type = group.type.name;
    return SettingsCard(
      key: ValueKey('image.models.type.$type'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCardHeader(
            title: '${group.type.label} · $n file · ${vramGb(group.bytes)} GB',
          ),
          if (n > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Menu<_Show>(
                  key: ValueKey('image.models.show.$type'),
                  tooltip: context.l10n.pgChooseShown,
                  icon: AppIcons.slidersHorizontal,
                  value: _show,
                  values: _Show.values,
                  label: context.l10n.pgShowFilter(showWords(_show)),
                  words: showWords,
                  onSelected: (s) => setState(() => _show = s),
                ),
                _Menu<_Order>(
                  key: ValueKey('image.models.order.$type'),
                  tooltip: context.l10n.pgChooseOrder,
                  icon: AppIcons.sort,
                  value: _order,
                  values: _Order.values,
                  label: orderWords(_order),
                  words: orderWords,
                  onSelected: (o) => setState(() => _order = o),
                ),
              ],
            ),
          ],
          if (files.isEmpty) ...[
            const SizedBox(height: 12),
            Text(context.l10n.pgNoFileHere, style: SettingsText.detail),
          ],
          for (final m in files.take(_filesFirst)) ...[
            const SizedBox(height: 8),
            _FileTile(model: m),
          ],
          if (files.length > _filesFirst)
            ParamExpansion(
              id: 'image.models.$type.all',
              title: context.l10n.pgShowAll(files.length),
              children: [
                for (final m in files.skip(_filesFirst)) ...[
                  _FileTile(model: m),
                  const SizedBox(height: 8),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

/// A file of a type: its path, family and size, and what uses it.
class _FileTile extends StatelessWidget {
  const _FileTile({required this.model});

  final InstalledModel model;

  @override
  Widget build(BuildContext context) {
    final m = model;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              m.file.relPath,
              ?familyLabelOf(m.file),
              '${sizeGb(m.file.bytes)} GB',
            ].join(' · '),
            style: SettingsText.fieldLabel,
          ),
          const SizedBox(height: 2),
          Text(
            m.usedBy.isEmpty
                ? context.l10n.pgUsedByNone
                : context.l10n.pgUsedBy(m.usedBy.join(', ')),
            style: SettingsText.detail,
          ),
        ],
      ),
    );
  }
}

/// A drop-down inside a card: its choice and a chevron; the choices on the
/// panel of the HUD, white in both themes.
class _Menu<T> extends StatelessWidget {
  const _Menu({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.value,
    required this.values,
    required this.label,
    required this.words,
    required this.onSelected,
  });

  final String tooltip;
  final IconData icon;
  final T value;
  final List<T> values;
  final String label;
  final String Function(T) words;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: tooltip,
    color: HudTheme.panel,
    initialValue: value,
    onSelected: onSelected,
    itemBuilder: (context) => [
      for (final v in values)
        PopupMenuItem<T>(
          value: v,
          child: Text(
            words(v),
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
    ],
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white70),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12.5),
          ),
          const SizedBox(width: 4),
          Icon(AppIcons.chevronDown, size: 14, color: Colors.white70),
        ],
      ),
    ),
  );
}

/// The `.part` of a file already on the disk: of no use, and room taken.
typedef _Leftover = ({ModelFile file, int bytes});

class _Foot extends ConsumerWidget {
  const _Foot({required this.index});

  final ModelFolderIndex index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folder = ref.watch(imageModelsFolderProvider);
    final free = ref.watch(diskFreeProvider(folder.path)).valueOrNull;
    final running = ref.watch(
      modelDownloadsProvider.select((s) => s.running != null),
    );
    final seen = <String>{};
    final leftovers = <_Leftover>[
      for (final recipe in recipeEntries)
        for (final f in recipeStateOf(recipe, index).files)
          if (f.leftoverBytes > 0 && seen.add(f.file.sha256))
            (file: f.file, bytes: f.leftoverBytes),
    ];
    final shown = folder.home.isNotEmpty && folder.path.startsWith(folder.home)
        ? '~${folder.path.substring(folder.home.length)}'
        : folder.path;
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in leftovers) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${l.file.fileName} · parziale · ${sizeGb(l.bytes)} GB',
                    style: SettingsText.fieldLabel,
                  ),
                ),
                SettingsAction(
                  label: context.l10n.commonDelete,
                  icon: AppIcons.delete,
                  weight: ActionWeight.quiet,
                  onPressed: running
                      ? null
                      : () => dropLeftovers(ref, [l.file]),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  free == null
                      ? context.l10n.pgFolder(shown)
                      : context.l10n.pgFolderFree(shown, diskGb(free)),
                  style: SettingsText.detail,
                ),
              ),
              SettingsAction(
                label: context.l10n.trialOpenFolder,
                icon: AppIcons.folderOpen,
                onPressed: () => ref.read(imageEngineLauncherProvider)(
                  Uri.file(folder.path),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
