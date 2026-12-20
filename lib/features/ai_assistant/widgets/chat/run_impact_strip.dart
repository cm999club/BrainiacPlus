import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/graph/blast_radius.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/hud_tap_target.dart';
import '../../../dashboard/controllers/projects_provider.dart';
import '../../../dashboard/controllers/run_overlay_providers.dart';
import '../../../dashboard/services/project_run_overlay.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../dashboard/widgets/impact_chip.dart' show impactTooltip;
import '../../models/agent_task_record.dart';
import '../run_files_section.dart' show openInCodeGraph;

/// A file a run wrote or proposed, in a project of the dashboard, and who
/// depends on it.
@immutable
class RunImpactFile {
  const RunImpactFile({
    required this.projectRoot,
    required this.absolutePath,
    required this.relative,
    required this.radius,
  });

  final String projectRoot;
  final String absolutePath;

  /// The file inside [projectRoot], POSIX.
  final String relative;
  final BlastRadius radius;

  String get name => p.posix.basename(relative);

  /// Files that are not tests and depend on it within two imports: what
  /// the chip says, as a minimum (F4 spec §3.6).
  int get dependents => radius.withinTwo;

  /// «levels.dart · ne dipendono almeno 4», or «… · impatto alto: almeno
  /// 45»: never «low», never red.
  String get says => saysIn(italianL10n);

  /// [says] in the language of [t].
  String saysIn(AppLocalizations t) => '$name · ${impactIn(t)}';

  /// [says] after the name: what a chip keeps whole when the name gives
  /// way.
  String get impact => impactIn(italianL10n);

  /// [impact] in the language of [t].
  String impactIn(AppLocalizations t) =>
      radius.high ? t.imHighAtLeast(dependents) : t.imDependAtLeast(dependents);
}

/// The files of [task] (written, or proposed by a plan) that other files
/// depend on, the most first; a tie keeps the record's order. Each is
/// placed in the dashboard's project that holds it ([locator]) and read
/// against that project's imports ([blastOf]: null while the scan is not
/// there, and then the file is left out, never «0»). Nothing for a
/// record from before [AgentTaskRecord.root], for a file outside the
/// dashboard's projects, a file the scan does not have, a language whose
/// imports are not read, or a file nobody depends on.
List<RunImpactFile> runImpactFiles(
  AgentTaskRecord task, {
  required ProjectLocator locator,
  required BlastIndex? Function(String projectRoot) blastOf,
}) {
  final root = task.root;
  if (root == null) return const [];
  final seen = <String>{};
  final files = <RunImpactFile>[];
  for (final path in [...task.changed, ...task.proposed]) {
    final absolute = p.posix.normalize(
      p.posix.isAbsolute(path) ? path : p.posix.join(root, path),
    );
    if (!seen.add(absolute) || !absolute.endsWith('.dart')) continue;
    final located = locator.locate(absolute);
    if (located == null) continue;
    final blast = blastOf(located.root);
    if (blast == null || !blast.available) continue;
    final file = blast.source.indexOf(located.relative);
    if (file == null) continue;
    final radius = blast.radiusOf(file);
    if (radius.withinTwo < 1) continue;
    files.add(
      RunImpactFile(
        projectRoot: located.root,
        absolutePath: absolute,
        relative: located.relative,
        radius: radius,
      ),
    );
  }
  // Stabile: a parità resta l'ordine del resoconto.
  final order = {for (var i = 0; i < files.length; i++) files[i]: i};
  files.sort((a, b) {
    final c = b.dependents.compareTo(a.dependents);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
  return files;
}

/// Under the report of an agent's run (F4 spec §5.5, D5, UX-04, UX-18):
/// who depends on the files it wrote, or that a plan proposed, before the
/// user keeps or undoes them. One chip per file other files depend on
/// («levels.dart · ne dipendono almeno 4»), the most first, at most
/// [maxChips] and «+N»; a tap opens the file's code graph on «Impatto».
///
/// Drawn from the message's record ([AgentTaskRecord.changed],
/// [AgentTaskRecord.proposed], [AgentTaskRecord.root]), never from its
/// text, which goes back to the model with the history: the strip is a
/// caution of the interface only, it gates and tells the model nothing.
/// It watches the scan of each project involved, so it appears as soon as
/// the files are read, without holding the report up. Nothing until the
/// dashboard has read its projects (it is the app's home: the chat never
/// starts a scan of the user's folders), and nothing for a record from
/// before roots were kept.
class RunImpactStrip extends ConsumerWidget {
  const RunImpactStrip({super.key, required this.task});

  final AgentTaskRecord task;

  /// Chips shown before «+N».
  static const maxChips = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (task.root == null || (task.changed.isEmpty && task.proposed.isEmpty)) {
      return const SizedBox.shrink();
    }
    if (!ref.exists(workspaceProjectsProvider) ||
        ref.watch(workspaceProjectsProvider).valueOrNull == null) {
      return const SizedBox.shrink();
    }
    final files = runImpactFiles(
      task,
      locator: ref.watch(projectLocatorProvider),
      blastOf: (root) => ref.watch(blastIndexProvider(root)),
    );
    if (files.isEmpty) return const SizedBox.shrink();
    final shown = files.take(maxChips).toList();
    final rest = files.skip(maxChips).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        key: const ValueKey('chat.impactStrip'),
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < shown.length; i++)
            _ImpactFileChip(
              key: ValueKey('chat.impact.$i'),
              file: shown[i],
              onTap: () => openInCodeGraph(
                context,
                projectRoot: shown[i].projectRoot,
                absolutePath: shown[i].absolutePath,
                impact: true,
              ),
            ),
          if (rest.isNotEmpty)
            Tooltip(
              message: [
                for (final f in rest) f.saysIn(context.l10n),
              ].join('\n'),
              child: Semantics(
                label: context.l10n.imOthers(
                  [for (final f in rest) f.saysIn(context.l10n)].join('; '),
                  rest.length,
                ),
                excludeSemantics: true,
                // As wide as «+N»: with `alignment` the Container took the
                // whole width the Wrap offers, a bar across the column.
                child: Container(
                  key: const ValueKey('chat.impact.more'),
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: _decoration(high: false),
                  child: Center(
                    widthFactor: 1,
                    child: Text('+${rest.length}', style: _textStyle),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const _textStyle = TextStyle(
  color: Colors.white,
  fontSize: 12,
  fontWeight: FontWeight.w600,
);

BoxDecoration _decoration({required bool high}) => BoxDecoration(
  color: high
      ? HudTheme.amber.withValues(alpha: 0.12)
      : HudTheme.panel.withValues(alpha: 0.9),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(
    color: high ? HudTheme.amber : Colors.white.withValues(alpha: 0.45),
  ),
);

/// One file of [RunImpactStrip]: white text, the glyph and the border
/// neutral, or amber from «impatto alto» on; never red.
class _ImpactFileChip extends StatelessWidget {
  const _ImpactFileChip({super.key, required this.file, required this.onTap});

  final RunImpactFile file;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final high = file.radius.high;
    // Senza InkWell (vive anche fuori da un Material), ma con Tab e Invio
    // come col mouse (F4-ADV-UXP-03). Il nodo del chip è il più esterno:
    // il tooltip sta dentro, e lo dice già l'etichetta.
    return HudTapTarget(
      label: file.saysIn(context.l10n).replaceFirst(' · ', ', '),
      hint: context.l10n.imShowDependents,
      onTap: onTap,
      radius: 12,
      child: Tooltip(
        message:
            '${file.relative} · '
            '${impactTooltip(file.radius, l10n: context.l10n)}\n'
            '${context.l10n.imTapHint}',
        waitDuration: const Duration(milliseconds: 400),
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: _decoration(high: high),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.radar,
                size: 12,
                color: high ? HudTheme.amber : Colors.white,
              ),
              const SizedBox(width: 5),
              // Il nome cede (…), il numero resta intero: un nome lungo in
              // una colonna stretta usciva dal bordo del chip.
              Flexible(
                child: Text(
                  file.name,
                  style: _textStyle,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                ' · ${file.impactIn(context.l10n)}',
                style: _textStyle,
                maxLines: 1,
                softWrap: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
