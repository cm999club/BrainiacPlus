import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/code_graph_query.dart';
import '../../../core/graph/code_graph_view.dart';
import '../../../core/graph/graph_groups.dart';
import '../../../core/graph/graph_view_settings.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../../core/widgets/graph/graph_view_model.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/models/run_verdict.dart';
import '../widgets/hud/hud_theme.dart';
import 'project_run_overlay.dart';

/// A [CodeGraphView] as a graph view (spec F3 §3): one node per unit, in
/// the view's order and keyed by its path (`dir:`, `file:`, `lib:`), named
/// by the view, spoken in Italian, styled by its kind
/// ([GraphNodeStyle.code]), with the view's edges, import directions,
/// weights, sizes, label ranks and pinned labels.
///
/// With colour groups (spec F3 §6.4) a unit takes the colour of the group
/// that wins it ([codeUnitWinners]: a folder the one most of its files
/// have) and, while any group paints, the units no group takes go
/// [GraphNodeStyle.rest]; the glyph always says the kind. Groups change
/// styles only: the same view with other groups is the same layout.
///
/// The same view gives an equal model, so a reload that read the same
/// files never restarts the layout. It also says what the info bar shows
/// of a unit: its kind, its name and a line of details.
///
/// With a [BlastIndex] of the view's sources (F4 spec §3.6) a Dart file
/// says who depends on it, directly or through one other («ne dipendono
/// almeno N», only when N is more than «importato da», and «impatto alto»
/// from [BlastIndex.highFrom]); a file outside the Dart says that is where
/// dependencies are read. With the runs on the project's files
/// ([ProjectRunOverlay]) the screen reader hears who wrote a file or a
/// folder, and how the last of them went. Both change words only: the
/// same view is the same graph.
///
/// With [marks] (F4 spec §3.7, the «Esecuzioni sui file» of Display) a
/// file a run wrote is marked with the tone of the last run that wrote it,
/// and a folder with that of the last run among the files it shows: the
/// map draws the ring and the badge. Marks repaint, they never restart
/// the layout.
@immutable
class CodeGraphModel {
  const CodeGraphModel._(
    this.view,
    this.model,
    this._kinds,
    this._blast,
    this._tests, {
    required bool blastAsked,
    required this.runFiles,
    required this.runTones,
  }) : _blastAsked = blastAsked;

  /// [winners]: per unit, the index in [groups] of the group that paints
  /// it, or −1; null (no group paints) keeps the kinds' colours. [blast]
  /// is the index of `view.source`; [tests] whether the view shows the
  /// tests (they count among the dependents then, as among the importers).
  factory CodeGraphModel.of(
    CodeGraphView view, {
    List<GraphGroup> groups = const [],
    Int32List? winners,
    BlastIndex? blast,
    ProjectRunOverlay? runs,
    bool tests = false,
    bool marks = false,
  }) {
    final u = view.unitCount;
    final kinds = Uint8List(u);
    for (var k = 0; k < u; k++) {
      kinds[k] = _kindOf(view, k).index;
    }
    // I file scritti che la vista mostra, per tono: la riga della legenda.
    var runFiles = 0;
    final runTones = <RunTone, int>{};
    if (runs != null) {
      final source = view.source;
      for (var f = 0; f < source.fileCount; f++) {
        if (view.unitOfFile(f) < 0) continue;
        final stats = runs.ofFile(f);
        if (stats == null) continue;
        runFiles++;
        runTones[stats.last.tone] = (runTones[stats.last.tone] ?? 0) + 1;
      }
    }
    final index = blast != null && blast.available ? blast : null;
    // Senza gruppi lo stile è il tipo: la palette ha uno stile per tipo.
    final (styles, palette) = winners == null
        ? (kinds, GraphNodeStyle.codePalette)
        : _grouped(kinds, groups, winners);
    return CodeGraphModel._(
      view,
      GraphViewModel(
        keys: view.keys,
        labels: [for (var k = 0; k < u; k++) view.labelOf(k)],
        semanticLabels: [
          for (var k = 0; k < u; k++)
            _spoken(view, k, index, runs, tests: tests),
        ],
        styles: styles,
        palette: palette,
        edgeSources: view.edgeSources,
        edgeTargets: view.edgeTargets,
        edgeDirected: view.edgeDirected,
        edgeWeightClass: view.edgeWeightClasses,
        sizeClasses: view.sizeClasses,
        rank: view.rank,
        labelPinned: view.labelPinned,
        marks: marks && runs != null && runFiles > 0
            ? _marksOf(view, runs)
            : null,
      ),
      kinds,
      index,
      tests,
      blastAsked: blast != null,
      runFiles: runFiles,
      runTones: Map.unmodifiable(runTones),
    );
  }

  /// Per unit of [view], what [runs] left on it (see
  /// [GraphViewModel.marks]): a file the tone of the last run that wrote
  /// it, a folder that of the last run among the files it shows.
  static Uint8List _marksOf(CodeGraphView view, ProjectRunOverlay runs) {
    final marks = Uint8List(view.unitCount);
    for (var k = 0; k < view.unitCount; k++) {
      final stats = switch (view.kindOf(k)) {
        CodeUnitKind.file => runs.ofFile(view.filesOf(k).first),
        CodeUnitKind.folder => runs.ofFiles(view.filesOf(k)),
        CodeUnitKind.library || CodeUnitKind.symbol => null,
      };
      if (stats != null) marks[k] = stats.last.tone.index + 1;
    }
    return marks;
  }

  /// The query «Evidenzia» takes for a legend entry (F4 spec §5.1, §3.8):
  /// every file a run wrote ([tone] null), or those whose last run had
  /// [tone], with the memory's words. «fallita» takes the runs the AI
  /// engine or the app stopped too: on the map the ⏻ tells them apart.
  static String runQueryOf(RunTone? tone) => switch (tone) {
    null => 'run:*',
    RunTone.passed => 'verdict:passata',
    RunTone.attention => 'verdict:conriserva OR verdict:bloccata',
    RunTone.failed || RunTone.external => 'verdict:fallita',
    RunTone.unknown => 'run:* -verdict:*',
  };

  /// What [runs] left on each file of [source], as the code's query reads
  /// it ([CodeGraphQuery.withRuns]): null for a file no run wrote, the
  /// lower-case verdict of the last run that wrote it, '' without one.
  /// Null without runs.
  static List<String?>? queryRunsOf(
    ProjectRunOverlay? runs,
    SourceGraph source,
  ) {
    if (runs == null) return null;
    return [
      for (var f = 0; f < source.fileCount; f++)
        switch (runs.ofFile(f)) {
          null => null,
          final stats => _verdictName(stats.last),
        },
    ];
  }

  /// The verdict of a run's [tone] as the query names it: the
  /// `RunVerdict` whose word it says, lower case; '' without a verdict.
  static String _verdictName(RunToneInfo tone) {
    if (tone.tone == RunTone.unknown) return '';
    for (final v in RunVerdict.values) {
      if (v.label == tone.word) return v.name.toLowerCase();
    }
    return '';
  }

  /// Files a run wrote that the view shows (alone or inside a folder):
  /// the legend's «scritto da un agente N».
  final int runFiles;

  /// [runFiles] by the tone of the last run that wrote each.
  final Map<RunTone, int> runTones;

  /// What a screen reader hears of unit [k]: the view's words, then who
  /// wrote it and who depends on it (F4 spec §5.1).
  static String _spoken(
    CodeGraphView view,
    int k,
    BlastIndex? blast,
    ProjectRunOverlay? runs, {
    required bool tests,
  }) {
    final base = view.semanticLabelOf(k);
    switch (view.kindOf(k)) {
      case CodeUnitKind.file:
        final file = view.filesOf(k).first;
        final stats = runs?.ofFile(file);
        final dependents = _dependents(view, file, blast, tests: tests);
        return [
          base,
          if (stats != null) _spokenRuns(stats),
          if (dependents != null) 'ne dipendono almeno ${dependents.$1} file',
        ].join(', ');
      case CodeUnitKind.folder:
        if (runs == null) return base;
        final files = view.filesOf(k);
        final written = files.where((f) => runs.ofFile(f) != null).length;
        if (written == 0) return base;
        final stats = runs.ofFiles(files)!;
        return [
          base,
          '$written file scritti da agenti',
          _spokenLast(stats, alone: false),
        ].join(', ');
      case CodeUnitKind.library:
      case CodeUnitKind.symbol:
        return base;
    }
  }

  static String _spokenRuns(FileRunStats stats) => stats.runs == 1
      ? 'scritto da un\'esecuzione, ${_spokenLast(stats, alone: true)}'
      : 'scritto da ${stats.runs} esecuzioni, '
            '${_spokenLast(stats, alone: false)}';

  /// «l'ultima fallita, errore di comunicazione, l'11/10/2026», or for a
  /// run [alone] «passata, il 12/10/2026».
  static String _spokenLast(FileRunStats stats, {required bool alone}) {
    final last = stats.last;
    final end = stats.lastEndedAt?.toLocal();
    return [
      alone ? last.word : 'l\'ultima ${last.word}',
      ?last.reason,
      if (end != null) _spokenDay(end),
    ].join(', ');
  }

  /// «il 12/10/2026», «l'11/10/2026»: the article Italian reads before the
  /// day (uno, otto, undici).
  static String _spokenDay(DateTime local) {
    String two(int n) => n.toString().padLeft(2, '0');
    final day = '${two(local.day)}/${two(local.month)}/${local.year}';
    return const {1, 8, 11}.contains(local.day) ? 'l\'$day' : 'il $day';
  }

  /// How many files depend on [file] in a view that shows the tests or
  /// not, and whether that is «impatto alto»; null when it adds nothing to
  /// «importato da» (or nothing is known).
  static (int, bool)? _dependents(
    CodeGraphView view,
    int file,
    BlastIndex? blast, {
    required bool tests,
  }) {
    if (blast == null || !view.source.files[file].endsWith('.dart')) {
      return null;
    }
    final radius = blast.radiusOf(file);
    final n = radius.dependents(withTests: tests);
    return n > view.importedByOf(file) ? (n, radius.high) : null;
  }

  /// Styles and palette when groups paint: one style per distinct colour ×
  /// glyph. The canvas paints its styles in palette order, so the rest
  /// comes first and the groups after it from the last to the first: the
  /// first group, the one that wins, is drawn on top.
  static (Uint8List, List<GraphNodeStyle>) _grouped(
    Uint8List kinds,
    List<GraphGroup> groups,
    Int32List winners,
  ) {
    int layer(int u) => winners[u] < 0 ? 0 : groups.length - winners[u];
    final order = List<int>.generate(kinds.length, (u) => u)
      ..sort((a, b) {
        final d = layer(a) - layer(b);
        return d != 0 ? d : kinds[a] - kinds[b];
      });
    final palette = <GraphNodeStyle>[];
    final index = <GraphNodeStyle, int>{};
    final styles = Uint8List(kinds.length);
    for (final u in order) {
      final w = winners[u];
      final style = GraphNodeStyle.grouped(
        w < 0 ? GraphNodeStyle.rest : Color(groups[w].argb),
        GraphNodeStyle.codePalette[kinds[u]],
      );
      styles[u] = index.putIfAbsent(style, () {
        palette.add(style);
        return palette.length - 1;
      });
    }
    return (styles, List.unmodifiable(palette));
  }

  /// «Per area», the code's default groups until the user sets some, and
  /// «Per linguaggio» (spec F3 §2.5), computed from the files outside
  /// [excludedFiles]: [areaPreset] and [languagePreset] in the six group
  /// colours, in order. Then [runPreset], the same for every project.
  static List<GraphGroupPreset> presetsOf(
    SourceGraph source, {
    Uint8List? excludedFiles,
  }) => [
    GraphGroupPreset(
      name: 'Per area',
      groups: _coloured(areaPreset(source, excludedFiles: excludedFiles)),
    ),
    GraphGroupPreset(
      name: 'Per linguaggio',
      groups: _coloured(languagePreset(source, excludedFiles: excludedFiles)),
    ),
    runPreset,
  ];

  /// «Per esecuzione» (F4 spec §3.8): each file a run wrote in the colour
  /// of the verdict of the last run that wrote it, with the memory's words
  /// (`verdict:fallita` takes the runs the AI engine or the app stopped
  /// too: the ⏻ badge tells them apart); the files no run wrote go with
  /// the rest. Groups paint the fills only: the ring stays white and the
  /// badges keep their glyphs.
  static final runPreset = GraphGroupPreset(
    name: 'Per esecuzione',
    groups: List.unmodifiable([
      GraphGroup(
        query: 'verdict:fallita',
        argb: HudTheme.danger.toARGB32(),
        name: 'ultima fallita',
      ),
      GraphGroup(
        query: 'verdict:bloccata OR verdict:conriserva',
        argb: HudTheme.amber.toARGB32(),
        name: 'da controllare',
      ),
      GraphGroup(
        query: 'verdict:passata',
        argb: HudTheme.ok.toARGB32(),
        name: 'passata',
      ),
      GraphGroup(
        query: 'run:* -verdict:*',
        argb: HudTheme.indigo.toARGB32(),
        name: 'senza verdetto',
      ),
    ]),
  );

  static List<GraphGroup> _coloured(List<CodePresetGroup> preset) =>
      List.unmodifiable([
        for (var k = 0; k < preset.length; k++)
          GraphGroup(
            query: preset[k].query,
            argb: GraphNodeStyle
                .groupColors[k % GraphNodeStyle.groupColors.length]
                .toARGB32(),
            name: preset[k].name,
          ),
      ]);

  /// The units, as the code graph lays them out.
  final CodeGraphView view;

  /// What the canvas draws: node `k` is the view's unit `k`.
  final GraphViewModel model;

  final Uint8List _kinds;

  /// The view's [BlastIndex], when it knows the imports; null elsewhere.
  final BlastIndex? _blast;
  final bool _tests;

  /// Whether the screen asked about dependents at all: then a file outside
  /// the Dart says where they are read.
  final bool _blastAsked;

  /// Whether «Impatto» means anything on the view's sources: a radius is
  /// known (the sources are Dart, with imports between them).
  bool get knowsDependents => _blast != null;

  /// Each kind as the info bar names it.
  static const kindNames = {
    CodeNodeKind.folder: 'CARTELLA',
    CodeNodeKind.code: 'FILE',
    CodeNodeKind.test: 'TEST',
    CodeNodeKind.doc: 'DOCUMENTO',
    CodeNodeKind.library: 'LIBRERIA',
    CodeNodeKind.symbol: 'SIMBOLO',
  };

  CodeNodeKind kindOf(int unit) => CodeNodeKind.values[_kinds[unit]];

  /// «CARTELLA», «FILE», «TEST», …
  String kindNameOf(int unit) => kindNames[kindOf(unit)]!;

  /// What the info bar calls [unit]: a folder by its whole path (the
  /// project folder's name for its top), a file by its name, a library or
  /// a symbol by its own.
  String titleOf(int unit) => switch (view.kindOf(unit)) {
    CodeUnitKind.folder =>
      view.pathOf(unit) == '.' ? view.labelOf(unit) : view.pathOf(unit),
    CodeUnitKind.file => _baseName(view.pathOf(unit)),
    CodeUnitKind.library => view.pathOf(unit),
    CodeUnitKind.symbol => view.labelOf(unit),
  };

  /// The info bar's second line, in parts: how many files a folder holds;
  /// where a file is, for Dart its imports either way, and how many
  /// symbols it shows and leaves out; how many files import a library;
  /// which file a symbol is in.
  List<String> detailsOf(int unit) {
    switch (view.kindOf(unit)) {
      case CodeUnitKind.folder:
        return ['${view.cardinalityOf(unit)} file'];
      case CodeUnitKind.file:
        final file = view.filesOf(unit).first;
        final path = view.source.files[file];
        final slash = path.lastIndexOf('/');
        final where = slash < 0
            ? _projectName(view.source.root)
            : path.substring(0, slash);
        final symbols = view.symbols?.of(path).length ?? 0;
        final hidden = view.hiddenSymbolsOf(path);
        final dependents = _dependents(view, file, _blast, tests: _tests);
        return [
          where,
          // Gli import si leggono solo nel Dart: altrove non dire
          // «importa 0». Chi ne dipende si fonde con chi lo importa.
          if (path.endsWith('.dart'))
            [
              'importa ${view.importsOf(file)}, '
                  'importato da ${view.importedByOf(file)}',
              if (dependents case (final n, final high))
                'ne dipendono almeno $n${high ? ' (impatto alto)' : ''}',
            ].join(', ')
          else if (_blastAsked && view.source.kindOf(file) != SourceKind.doc)
            'dipendenze: solo nel Dart',
          if (view.showsSymbolsOf(path))
            [
              '${symbols - hidden} ${symbols - hidden == 1 ? 'simbolo' : 'simboli'}',
              if (hidden > 0) '+$hidden simboli',
            ].join(' · '),
        ];
      case CodeUnitKind.library:
        // Il rango di una libreria è chi la importa (§4.2).
        return ['importata da ${view.rank[unit]} file'];
      case CodeUnitKind.symbol:
        return ['in ${view.source.files[view.symbolFileOf(unit)]}'];
    }
  }

  static CodeNodeKind _kindOf(CodeGraphView view, int unit) => switch (view
      .kindOf(unit)) {
    CodeUnitKind.folder => CodeNodeKind.folder,
    CodeUnitKind.library => CodeNodeKind.library,
    CodeUnitKind.symbol => CodeNodeKind.symbol,
    CodeUnitKind.file => switch (view.source.kindOf(view.filesOf(unit).first)) {
      // Un file di piattaforma è codice, che i filtri tengono a parte.
      SourceKind.code || SourceKind.platform => CodeNodeKind.code,
      SourceKind.test => CodeNodeKind.test,
      SourceKind.doc => CodeNodeKind.doc,
    },
  };

  static String _baseName(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

  static String _projectName(String root) {
    final parts = root.replaceAll(r'\', '/').split('/')
      ..removeWhere((s) => s.isEmpty);
    return parts.isEmpty ? '.' : parts.last;
  }
}
