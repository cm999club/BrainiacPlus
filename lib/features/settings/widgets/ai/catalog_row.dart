import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/reader_vram_provider.dart';
import '../settings_action.dart';
import 'capability_chip.dart';
import 'fit_pill.dart';

/// The small print of a row: white 70 %. The settings' 60 % reads 4,46:1
/// on a row's own white 8 % in the light theme (measured). Public, so what
/// a card puts in [CatalogRow.details] reads the same.
const catalogRowDetail = TextStyle(
  color: Colors.white70,
  fontSize: 11.5,
  height: 1.35,
);

/// Why a row waits: the amber of a warning, three tenths toward white. The
/// plain amber reads 4,25:1 on a row in the light theme (measured). Public,
/// so a line a card adds under the row warns the same.
final catalogRowWarning = TextStyle(
  color: Color.lerp(HudTheme.amber, Colors.white, 0.3),
  fontSize: 12,
  height: 1.35,
);

/// Why its last download failed: the settings' red, a little lighter.
/// Theirs reads 4,0:1 on a row in the light theme (measured). Public, as
/// [catalogRowWarning].
final catalogRowError = TextStyle(
  color: Color.lerp(HudTheme.danger, Colors.white, 0.55),
  fontSize: 12,
  height: 1.35,
);

/// One model of the curated catalog, as the image cards list it (spec
/// 2026-11-20-images-settings): the maker's logo and the name, what it is
/// for and how heavy, its size with the source's own figure in the tooltip,
/// how it fits this machine, a licence chip when the licence is not plainly
/// free, and one action. Under it what the row has to say: where it would
/// go, why the action waits, the download under way with «Annulla», the
/// last failure, a note.
///
/// Shared by the readers («Leggere le immagini»), the recipes («Creare
/// immagini») and the image engine's pages (a workflow of ComfyUI, a
/// suggestion): each card decides what goes in the slots.
class CatalogRow extends StatelessWidget {
  const CatalogRow({
    super.key,
    required this.entry,
    required this.name,
    required this.fit,
    this.measured,
    this.gpuShortName,
    this.sizeSource = 'ollama.com',
    this.sizeLabel,
    this.showSize = true,
    this.leading,
    this.cover,
    this.subtitle,
    this.action,
    this.secondary,
    this.underLine,
    this.warning,
    this.blocker,
    this.blockerAction,
    this.progressLine,
    this.progress,
    this.onCancel,
    this.failure,
    this.note,
    this.details = const [],
    this.actionBesideFrom,
  });

  final ModelCatalogEntry entry;

  /// The name the user knows it by: the Ollama tag, a recipe's title.
  final String name;

  /// How it fits; null when nobody can tell (a size not known yet, a
  /// repository only to look at): no pill rather than a made-up one.
  final FitVerdict? fit;

  /// The size as the row writes it («19,4 GB»); null: the entry's download
  /// size, in [sizeGb].
  final String? sizeLabel;

  /// False when the size is not known: no figure rather than «0,0 GB».
  final bool showSize;

  /// Before the maker's logo: a workflow's preview.
  final Widget? leading;

  /// Above everything, the whole width of the row: the big preview of a
  /// tile in a grid ([SettingsGrid]), in place of [leading].
  final Widget? cover;

  /// The line under the name; null: what the entry is for and how heavy
  /// («Da testo a immagine · Equilibrato»).
  final String? subtitle;

  /// What this machine measured of it, for the pill's tooltip.
  final ReaderMeasure? measured;
  final String? gpuShortName;

  /// Where the source's decimal size comes from: «ollama.com», «Hugging
  /// Face».
  final String sizeSource;

  /// The one action: «Scarica e usa · 3,1 GB», «Usa», «In uso».
  final Widget? action;

  /// A small icon beside it («Copia comando»).
  final Widget? secondary;

  /// Where it would go and the room there.
  final String? underLine;

  /// What keeps it from running here though it can be downloaded («Serve
  /// il nodo ComfyUI-GGUF»): in the amber of [blocker], but it holds no
  /// action back.
  final String? warning;

  /// Why the action waits.
  final String? blocker;

  /// What clears [blocker] («Aggiorna Ollama»).
  final Widget? blockerAction;

  /// The download under way: «2,1 di 5,8 GB · 36 % · circa 1 min».
  final String? progressLine;

  /// 0..1; null while the total is not known.
  final double? progress;

  /// «Annulla» of the download under way.
  final VoidCallback? onCancel;

  /// Why its last download failed.
  final String? failure;
  final String? note;

  /// What a card adds under the row's own lines: a recipe's files, what
  /// it shares with another recipe.
  final List<Widget> details;

  /// The action at the row's end instead of under the facts: for a row wide
  /// enough that the words keep their room.
  ///
  /// From this width of the row; null: always under them (a row in a grid
  /// that asks its height).
  final double? actionBesideFrom;

  @override
  Widget build(BuildContext context) => switch (actionBesideFrom) {
    null => _face(actionBeside: false),
    final from => LayoutBuilder(
      builder: (context, c) => _face(
        actionBeside:
            c.maxWidth >= MediaQuery.textScalerOf(context).scale(from),
      ),
    ),
  };

  Widget _face({required bool actionBeside}) {
    final licence = entry.licence.chip;
    final hasAction = action != null || secondary != null;
    final actions = Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [?action, ?secondary],
    );
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (leading case final leading?) ...[
          leading,
          const SizedBox(width: 10),
        ],
        ModelMark(
          model: entry.maker,
          size: 24,
          gap: 10,
          fallback: Icon(AppIcons.fileImage, size: 24, color: Colors.white60),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle ?? '${entry.purpose.label} · ${entry.tier.label}',
                style: catalogRowDetail,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showSize)
                    Tooltip(
                      message:
                          'Su $sizeSource: ${decimalGb(entry.downloadBytes)} '
                          'GB (là un GB è un miliardo di byte)',
                      child: Text(
                        sizeLabel ?? '${sizeGb(entry.downloadBytes)} GB',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  if (fit case final fit?)
                    FitPill(
                      fit,
                      measured: measured,
                      gpuShortName: gpuShortName,
                    ),
                  if (licence != null)
                    Tooltip(
                      message: entry.licence.name,
                      child: CapabilityChip(licence, Colors.white70),
                    ),
                ],
              ),
              if (underLine != null) ...[
                const SizedBox(height: 6),
                Text(underLine!, style: catalogRowDetail),
              ],
              if (warning != null) ...[
                const SizedBox(height: 4),
                Text(warning!, style: catalogRowWarning),
              ],
              if (blocker != null) ...[
                const SizedBox(height: 4),
                Text(blocker!, style: catalogRowWarning),
                ?blockerAction,
              ],
              // Under the facts, not beside them: on the right the button
              // took the width the words need, and in the column of the
              // wide layout each row wrapped to a dozen lines.
              if (hasAction && !actionBeside) ...[
                const SizedBox(height: 6),
                actions,
              ],
              if (progressLine != null) ...[
                const SizedBox(height: 6),
                DownloadProgress(
                  line: progressLine!,
                  progress: progress,
                  onCancel: onCancel,
                ),
              ],
              if (failure != null) ...[
                const SizedBox(height: 4),
                Text(failure!, style: catalogRowError),
              ],
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(note!, style: catalogRowDetail),
              ],
              ...details,
            ],
          ),
        ),
        if (hasAction && actionBeside) ...[const SizedBox(width: 12), actions],
      ],
    );
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: switch (cover) {
        null => row,
        final cover => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [cover, const SizedBox(height: 10), row],
        ),
      },
    );
  }
}

/// A download under way: «2,1 di 5,8 GB · 36 % · circa 1 min», its bar
/// and «Annulla». A row shows it, and so does the status line of «Leggere
/// le immagini» for the reader it downloads: wherever a download starts,
/// it can be followed and stopped there.
class DownloadProgress extends StatelessWidget {
  const DownloadProgress({
    super.key,
    required this.line,
    this.progress,
    this.onCancel,
  });

  final String line;

  /// 0..1; null while the total is not known.
  final double? progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(line, style: const TextStyle(color: Colors.white, fontSize: 12)),
      const SizedBox(height: 4),
      ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: progress,
          minHeight: 4,
          color: HudTheme.ok,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
        ),
      ),
      SettingsAction(
        label: 'Annulla',
        icon: AppIcons.close,
        weight: ActionWeight.quiet,
        onPressed: onCancel,
      ),
    ],
  );
}
