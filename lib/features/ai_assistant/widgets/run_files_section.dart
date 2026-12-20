import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/panel_windows.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/controllers/project_detail_provider.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/controllers/run_overlay_providers.dart';
import '../../dashboard/screens/code_graph_screen.dart';
import '../../dashboard/services/project_run_overlay.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../knowledge/run_touches.dart';

/// Where a file a run wrote stands, as the run detail says it (F4 spec
/// §5.4, §5.8).
@immutable
class RunFilePlace {
  const RunFilePlace({
    required this.name,
    required this.status,
    this.absolutePath,
    this.projectRoot,
    this.folder,
    this.dependents,
    this.high = false,
    this.test = false,
    this.legacyBase = false,
  });

  /// The file's name.
  final String name;

  /// Against the scan of its project; null while that is not known yet
  /// (the projects or the scan are still being read): «…».
  final TouchStatus? status;

  final String? absolutePath;

  /// The dashboard project that holds it (the longest), and its folder in
  /// there («» for the project's top).
  final String? projectRoot;
  final String? folder;

  /// Files that are not tests and depend on it within two imports, when
  /// that means something (a Dart file in the graph).
  final int? dependents;
  final bool high;

  /// A test of the project: its dependents are not the point.
  final bool test;

  /// The folder came from the run's project, recorded before roots were
  /// kept: «≈».
  final bool legacyBase;

  /// Whether [folder] is under a folder of tests (`test/`,
  /// `integration_test/`, `test_driver/`): there it says the file is one.
  static bool _testFolder(String? folder) {
    if (folder == null || folder.isEmpty) return false;
    final top = folder.split('/').first;
    return top == 'test' || top == 'integration_test' || top == 'test_driver';
  }

  /// What the row says after the name: the place, then where it stands.
  String get says => saysIn(italianL10n);

  /// [says] in the language of [t].
  String saysIn(AppLocalizations t) {
    final project = projectRoot == null ? null : p.posix.basename(projectRoot!);
    final legacy = legacyBase ? ' · ${t.rfLegacy}' : '';
    final where = [if (folder case final f? when f.isNotEmpty) f, ?project];
    switch (status) {
      case TouchStatus.joined:
        return [
              ...where,
              // Una cartella di test lo dice già: prima «test · rete7 ·
              // test», la stessa parola due volte con due sensi.
              if (test) ...[
                if (!_testFolder(folder)) t.rfTestFile,
              ] else if (dependents case final n? when n > 0)
                high ? t.rfDependHigh(n) : t.imDependAtLeast(n),
            ].join(' · ') +
            legacy;
      case TouchStatus.gone:
        return '${[?project, t.rfGone].join(' · ')}$legacy';
      case TouchStatus.unscanned:
        return '${[?project, t.rfUnscanned].join(' · ')}$legacy';
      case TouchStatus.outside:
        return t.rfOutside(p.posix.dirname(absolutePath!));
      case TouchStatus.noRoot:
        return t.rfNoRoot;
      case TouchStatus.pending:
      case null:
        return '${[...where, '…'].join(' · ')}$legacy';
    }
  }
}

/// [touch] placed against the dashboard's projects ([locator], null while
/// they are not known) and the scan of its project ([sourceOf], null while
/// it is being read).
RunFilePlace placeRunFile(
  RunTouch touch, {
  required ProjectLocator? locator,
  required SourceGraph? Function(String projectRoot) sourceOf,
}) {
  final path = touch.absolutePath;
  final name = p.posix.basename(path ?? touch.recordedPath);
  if (path == null) {
    return RunFilePlace(name: name, status: TouchStatus.noRoot);
  }
  if (locator == null) {
    return RunFilePlace(
      name: name,
      status: null,
      absolutePath: path,
      legacyBase: touch.legacyBase,
    );
  }
  final located = locator.locate(path);
  if (located == null) {
    return RunFilePlace(
      name: name,
      status: TouchStatus.outside,
      absolutePath: path,
    );
  }
  final folder = p.posix.dirname(located.relative);
  final source = sourceOf(located.root);
  final status = source == null
      ? null
      : ProjectRunOverlay.classify(
          source,
          located.relative,
          runEndedAt: touch.endedAt,
        );
  int? dependents;
  var high = false;
  var test = false;
  if (status == TouchStatus.joined) {
    final file = source!.indexOf(located.relative)!;
    test = source.kindOf(file) == SourceKind.test;
    final blast = BlastIndex.of(source);
    if (blast.available && located.relative.endsWith('.dart')) {
      final radius = blast.radiusOf(file);
      dependents = radius.withinTwo;
      high = radius.high;
    }
  }
  return RunFilePlace(
    name: name,
    status: status,
    absolutePath: path,
    projectRoot: located.root,
    folder: folder == '.' ? '' : folder,
    dependents: dependents,
    high: high,
    test: test,
    legacyBase: touch.legacyBase,
  );
}

/// Opens the code graph of the project at [projectRoot] on [absolutePath]
/// (its Vicinato, the file selected); a file it hands back («Apri
/// nell'editor») opens in a document window of its own, since there is no
/// editor here (F4 spec §5.4). [impact]: on «Impatto», who depends on the
/// file (the chat's impact strip, §5.5).
Future<void> openInCodeGraph(
  BuildContext context, {
  required String projectRoot,
  required String absolutePath,
  bool impact = false,
  Future<void> Function(PanelWindowArgs args)? openWindow,
}) async {
  final path = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) => CodeGraphScreen(
        projectPath: projectRoot,
        projectName: p.posix.basename(projectRoot),
        focusPath: absolutePath,
        impact: impact,
      ),
    ),
  );
  if (path == null) return;
  final open = openWindow ?? (args) => openPanelWindow(args);
  try {
    await open(
      PanelWindowArgs(
        DetachablePanel.document,
        extras: {
          'path': path,
          'title': p.basename(path),
          'project': projectRoot,
        },
      ),
    );
  } catch (e) {
    // Il perché, invece di un pulsante che non fa niente.
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.l10n.rfCannotOpen('$e'))));
    }
  }
}

/// The files a run wrote, or proposed in Plan mode (F4 spec §5.4), one row
/// each: its name («≈» when its folder is deduced from the run's project),
/// its folder and project of the dashboard, then where it stands against
/// the project's scan («…» still to be read, «non c'è più», «non è nel
/// grafo del codice», «fuori dai progetti della dashboard», «registrata
/// senza progetto: posizione sconosciuta») or, in the graph, who depends
/// on it, and «Grafo».
///
/// The dashboard's projects are read only when the dashboard has them
/// already (it is the app's home): opening a run never starts a scan of
/// the user's folders. The scans of the projects involved are read, one
/// per project.
class RunFilesSection extends ConsumerWidget {
  const RunFilesSection({
    super.key,
    required this.title,
    required this.touches,
    this.onFocusFile,
    this.keyPrefix = 'runSheet.file',
  });

  final String title;
  final List<RunTouch> touches;

  /// «Grafo» from a code graph: the file is shown there, in place. Null:
  /// «Grafo» opens the file's code graph ([openInCodeGraph]).
  final void Function(String absolutePath)? onFocusFile;

  /// Each row is keyed `<keyPrefix>.<i>`.
  final String keyPrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.exists(workspaceProjectsProvider)
        ? ref.watch(workspaceProjectsProvider)
        : null;
    final locator = projects?.hasValue == true
        ? ref.watch(projectLocatorProvider)
        : null;
    final places = [
      for (final t in touches)
        placeRunFile(
          t,
          locator: locator,
          sourceOf: (root) =>
              ref.watch(projectSourceGraphProvider(root)).valueOrNull,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(
            color: HudTheme.accent,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
          ),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < places.length; i++)
          _FileRow(
            key: ValueKey('$keyPrefix.$i'),
            place: places[i],
            onGraph: _graphAction(context, places[i]),
          ),
      ],
    );
  }

  /// What «Grafo» does on [place]: only for a file in the graph.
  VoidCallback? _graphAction(BuildContext context, RunFilePlace place) {
    final path = place.absolutePath;
    final root = place.projectRoot;
    if (place.status != TouchStatus.joined || path == null || root == null) {
      return null;
    }
    final focus = onFocusFile;
    if (focus != null) return () => focus(path);
    return () => unawaited(
      openInCodeGraph(context, projectRoot: root, absolutePath: path),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({super.key, required this.place, required this.onGraph});

  final RunFilePlace place;
  final VoidCallback? onGraph;

  @override
  Widget build(BuildContext context) {
    final outside = place.status == TouchStatus.outside;
    final pending = place.status == null || place.status == TouchStatus.pending;
    final says = Text(
      place.saysIn(context.l10n),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: outside ? 0.6 : 0.75),
        fontSize: 11,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          // Due colonne fisse: nomi, posti e «Grafo» allineati riga per riga.
          Expanded(
            flex: 2,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
                if (place.legacyBase) ...[
                  const SizedBox(width: 4),
                  Tooltip(
                    message: context.l10n.rfLegacy,
                    child: const Text(
                      '≈',
                      style: TextStyle(
                        color: HudTheme.amber,
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: pending
                ? Tooltip(message: context.l10n.rfPending, child: says)
                : says,
          ),
          if (onGraph != null)
            TextButton.icon(
              onPressed: onGraph,
              icon: const Icon(AppIcons.neighbourhood, size: 14),
              label: Text(context.l10n.rfGraph),
              style: TextButton.styleFrom(
                foregroundColor: HudTheme.accent,
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      ),
    );
  }
}
