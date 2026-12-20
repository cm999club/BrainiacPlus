import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/code_symbols.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_topology.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/dashboard/services/code_graph_model.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_test/flutter_test.dart';

/// A project of [files] (project-relative path → the URIs it imports, for
/// Dart files) under `/home/me/demo`, package `app`.
SourceGraph _project(Map<String, List<String>> files) => SourceGraph.build(
  root: '/home/me/demo',
  files: files.keys,
  packageName: 'app',
  readDart: (f) => files[f]?.map((u) => "import '$u';").join('\n'),
);

final _small = _project({
  'lib/main.dart': ['app/app.dart', 'dart:io'],
  'lib/app/app.dart': ['../widgets/button.dart'],
  'lib/widgets/button.dart': [],
  'test/app_test.dart': ['package:app/app/app.dart'],
  'README.md': [],
  'tool/run.py': [],
});

void main() {
  test('one node per unit, in the view\'s order, with its name, its spoken '
      'label and the view\'s columns', () {
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(level: CodeLevel.files),
    );
    final model = CodeGraphModel.of(view).model;
    expect(model.keys, view.keys);
    expect(model.labels, [
      for (var u = 0; u < view.unitCount; u++) view.labelOf(u),
    ]);
    expect(model.semanticLabels, [
      for (var u = 0; u < view.unitCount; u++) view.semanticLabelOf(u),
    ]);
    expect(model.edgeSources, view.edgeSources);
    expect(model.edgeTargets, view.edgeTargets);
    expect(model.edgeDirected, view.edgeDirected);
    expect(model.edgeWeightClass, view.edgeWeightClasses);
    expect(model.sizeClasses, view.sizeClasses);
    expect(model.rank, view.rank);
    expect(model.labelPinned, view.labelPinned);
    expect(model.palette, GraphNodeStyle.codePalette);
  });

  test('styles by kind: folder, code, test, document, library', () {
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(level: CodeLevel.files, closedFolders: {'tool'}),
      tests: true,
      docs: true,
      libraries: true,
    );
    final code = CodeGraphModel.of(view);
    CodeNodeKind kindAt(String key) => code.kindOf(view.indexOf(key)!);
    expect(kindAt('dir:tool'), CodeNodeKind.folder);
    expect(kindAt('file:lib/main.dart'), CodeNodeKind.code);
    expect(kindAt('file:test/app_test.dart'), CodeNodeKind.test);
    expect(kindAt('file:README.md'), CodeNodeKind.doc);
    expect(kindAt('lib:dart:io'), CodeNodeKind.library);
    for (var u = 0; u < view.unitCount; u++) {
      expect(code.model.styles[u], code.kindOf(u).index, reason: view.keys[u]);
    }
  });

  test('the same view gives an equal model: a reload never restarts', () {
    final a = CodeGraphModel.of(
      CodeGraphView.build(_small, const CodeViewState()),
    );
    final b = CodeGraphModel.of(
      CodeGraphView.build(_small, const CodeViewState()),
    );
    expect(b.model.sameContent(a.model), isTrue);
  });

  test('what the info bar says of a folder, a file, a test, a library', () {
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(level: CodeLevel.files, closedFolders: {'lib/app'}),
      tests: true,
      libraries: true,
    );
    final code = CodeGraphModel.of(view);
    int unit(String key) => view.indexOf(key)!;

    final folder = unit('dir:lib/app');
    expect(code.kindNameOf(folder), 'CARTELLA');
    expect(code.titleOf(folder), 'lib/app');
    expect(code.detailsOf(folder), ['1 file']);

    final main = unit('file:lib/main.dart');
    expect(code.kindNameOf(main), 'FILE');
    expect(code.titleOf(main), 'main.dart');
    expect(code.detailsOf(main), ['lib', 'importa 1, importato da 0']);

    final test = unit('file:test/app_test.dart');
    expect(code.kindNameOf(test), 'TEST');
    expect(code.detailsOf(test), ['test', 'importa 1, importato da 0']);

    // Fuori dal Dart gli import non si leggono: niente «importa 0».
    final script = unit('file:tool/run.py');
    expect(code.detailsOf(script), ['tool']);

    final io = unit('lib:dart:io');
    expect(code.kindNameOf(io), 'LIBRERIA');
    expect(code.titleOf(io), 'dart:io');
    expect(code.detailsOf(io), ['importata da 1 file']);
  });

  test('the project\'s top folder is named after the project folder', () {
    final top = _project({'main.dart': [], 'lib/a.dart': []});
    final view = CodeGraphView.build(top, const CodeViewState());
    final code = CodeGraphModel.of(view);
    final root = view.indexOf('dir:.')!;
    expect(code.titleOf(root), 'demo');
    final file = view.indexOf('dir:lib')!;
    expect(code.titleOf(file), 'lib');
    final files = CodeGraphView.build(
      top,
      const CodeViewState(level: CodeLevel.files),
    );
    final main = files.indexOf('file:main.dart')!;
    expect(CodeGraphModel.of(files).detailsOf(main).first, 'demo');
  });

  group('colour groups', () {
    final g = CodeGraphQuery(_small);
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(openFolders: ['lib']),
    );
    final red = GraphGroup(
      query: 'file:main OR file:button',
      argb: HudTheme.danger.toARGB32(),
    );
    CodeGraphModel grouped(List<GraphGroup> groups) => CodeGraphModel.of(
      view,
      groups: groups,
      winners: codeUnitWinners(view, g, groupWinners(groups, g)),
    );
    GraphNodeStyle styleOf(CodeGraphModel code, String key) {
      final u = view.indexOf(key)!;
      return code.model.palette[code.model.styles[u]];
    }

    test('a group paints its units with the glyph of their kind; the rest '
        'goes neutral, glyph kept; a folder takes most of its files', () {
      final code = grouped([red]);
      expect(styleOf(code, 'file:lib/main.dart').color, HudTheme.danger);
      expect(
        styleOf(code, 'file:lib/main.dart').icon,
        GraphNodeStyle.code(CodeNodeKind.code).icon,
      );
      // lib/widgets ha solo button: la bolla è del gruppo.
      expect(styleOf(code, 'dir:lib/widgets').color, HudTheme.danger);
      expect(
        styleOf(code, 'dir:lib/widgets').icon,
        GraphNodeStyle.code(CodeNodeKind.folder).icon,
      );
      expect(styleOf(code, 'dir:lib/app').color, GraphNodeStyle.rest);
      expect(styleOf(code, 'dir:tool').color, GraphNodeStyle.rest);
    });

    test('the first group is drawn on top: its style comes later in the '
        'palette the canvas paints in order', () {
      final blue = GraphGroup(
        query: 'file:app',
        argb: HudTheme.indigo.toARGB32(),
      );
      final code = grouped([red, blue]);
      int styleOf(String key) => code.model.styles[view.indexOf(key)!];
      expect(
        styleOf('file:lib/main.dart'),
        greaterThan(styleOf('dir:lib/app')),
        reason: 'red (first) after blue (second)',
      );
      expect(code.model.palette[styleOf('dir:lib/app')].color, HudTheme.indigo);
    });

    test('groups change styles only: the same graph, no new layout', () {
      final plain = CodeGraphModel.of(view);
      final code = grouped([red]);
      expect(code.model.sameGraph(plain.model), isTrue);
      expect(code.model.sameContent(plain.model), isFalse);
      expect(grouped(const []).model.sameContent(plain.model), isTrue);
    });

    test('the presets «Per area» and «Per linguaggio» take the six colours '
        'in order, named', () {
      final presets = CodeGraphModel.presetsOf(
        _small,
        excludedFiles: codeFilterMasks(g, const GraphFilters()).files,
      );
      expect(presets.map((p) => p.name), [
        'Per area',
        'Per linguaggio',
        'Per esecuzione',
      ]);
      final area = presets.first.groups;
      // lib dopo le cartelle che contiene: le sue vincono i loro file.
      expect(area.map((a) => a.name), [
        'lib/app',
        'lib/widgets',
        'lib',
        'tool',
      ]);
      expect(area.map((a) => a.argb), [
        for (final c in GraphNodeStyle.groupColors.take(4)) c.toARGB32(),
      ]);
      expect(area.first.query, 'path:/lib/app/');
      expect(presets[1].groups.map((l) => l.name), ['.dart', '.py']);
    });
  });

  test('a symbol is drawn and named as one; its file says how many symbols '
      'it leaves out', () {
    final source = _project({'lib/a.dart': []});
    final graphify = GraphifyGraph.fromDecoded({
      'nodes': [
        {'id': 'f', 'label': 'a.dart', 'source_file': 'lib/a.dart'},
        for (var k = 0; k < 125; k++)
          {'id': 's$k', 'label': 'Sym$k', 'source_file': 'lib/a.dart'},
      ],
      'links': [],
    });
    final view = CodeGraphView.build(
      source,
      const CodeViewState(level: CodeLevel.files, symbolFiles: ['lib/a.dart']),
      symbols: CodeSymbols(graphify),
    );
    final code = CodeGraphModel.of(view);
    final symbol = view.indexOf('sym:s0')!;
    expect(code.kindOf(symbol), CodeNodeKind.symbol);
    expect(code.kindNameOf(symbol), 'SIMBOLO');
    expect(code.titleOf(symbol), 'Sym0');
    expect(code.detailsOf(symbol), ['in lib/a.dart']);
    final file = view.indexOf('file:lib/a.dart')!;
    expect(code.detailsOf(file), [
      'lib',
      'importa 0, importato da 0',
      '120 simboli · +5 simboli',
    ]);
  });

  test('edges keep the import direction for the arrows', () {
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(level: CodeLevel.files),
    );
    final model = CodeGraphModel.of(view).model;
    final main = view.indexOf('file:lib/main.dart')!;
    final app = view.indexOf('file:lib/app/app.dart')!;
    // app viene prima di main nell'ordine delle chiavi: l'arco va da app a
    // main, e il verso dell'import (main importa app) è all'indietro.
    expect(app, lessThan(main));
    final e = [
      for (var e = 0; e < model.edgeSources.length; e++)
        if (model.edgeSources[e] == app && model.edgeTargets[e] == main) e,
    ].single;
    expect(model.edgeDirected![e], edgeBackward);
  });

  group('who wrote a file and who depends on it (F4 spec §3.6, §5.1)', () {
    /// lib/hub.dart, imported by lib/mid.dart, imported by [users] files;
    /// a test of hub, a script, a document.
    SourceGraph hub(int users) => _project({
      'lib/hub.dart': [],
      'lib/mid.dart': ['hub.dart'],
      for (var k = 0; k < users; k++) 'lib/u$k.dart': ['mid.dart'],
      'test/hub_test.dart': ['package:app/hub.dart'],
      'tool/run.py': [],
      'README.md': [],
    });

    CodeGraphModel model(
      SourceGraph source, {
      bool tests = false,
      ProjectRunOverlay? runs,
      bool blast = true,
    }) => CodeGraphModel.of(
      CodeGraphView.build(
        source,
        const CodeViewState(level: CodeLevel.files),
        tests: tests,
        docs: true,
      ),
      blast: blast ? BlastIndex.of(source) : null,
      runs: runs,
      tests: tests,
    );

    List<String> details(CodeGraphModel code, String path) =>
        code.detailsOf(code.view.indexOf('file:$path')!);

    String spoken(CodeGraphModel code, String path) =>
        code.model.semanticLabels![code.view.indexOf('file:$path')!];

    test('«ne dipendono almeno N» joins «importato da» only when N is more; '
        '«(impatto alto)» from 30', () {
      final high = model(hub(30));
      expect(details(high, 'lib/hub.dart'), [
        'lib',
        'importa 0, importato da 1, ne dipendono almeno 31 (impatto alto)',
      ]);
      expect(details(high, 'lib/mid.dart'), [
        'lib',
        'importa 1, importato da 30',
      ]);
      expect(
        spoken(high, 'lib/hub.dart'),
        endsWith(', ne dipendono almeno 31 file'),
      );
      expect(spoken(high, 'lib/mid.dart'), isNot(contains('dipendono')));

      final below = model(hub(28));
      expect(details(below, 'lib/hub.dart'), [
        'lib',
        'importa 0, importato da 1, ne dipendono almeno 29',
      ]);
    });

    test('a view with the tests counts them both ways: N is never less than '
        '«importato da»', () {
      final code = model(hub(30), tests: true);
      expect(details(code, 'lib/hub.dart'), [
        'lib',
        'importa 0, importato da 2, ne dipendono almeno 32 (impatto alto)',
      ]);
    });

    test('outside the Dart: «dipendenze: solo nel Dart»; nothing for a '
        'document; nothing new without an index', () {
      final code = model(hub(2));
      expect(details(code, 'tool/run.py'), [
        'tool',
        'dipendenze: solo nel Dart',
      ]);
      expect(details(code, 'README.md'), ['demo']);
      final plain = model(hub(2), blast: false);
      expect(details(plain, 'tool/run.py'), ['tool']);
      expect(details(plain, 'lib/hub.dart'), [
        'lib',
        'importa 0, importato da 1',
      ]);
      for (final d in [
        ...details(code, 'lib/hub.dart'),
        ...details(code, 'tool/run.py'),
      ]) {
        expect(d, isNot(contains('passi')));
      }
    });

    test('the screen reader hears who wrote a file, and when', () {
      final source = hub(2);
      RunTouch touch(
        String run,
        String path,
        DateTime end,
        String verdict,
        String stop,
      ) => RunTouch(
        runId: run,
        recordedPath: '/home/me/demo/$path',
        absolutePath: '/home/me/demo/$path',
        endedAt: end,
        verdict: verdict,
        stopCode: stop,
        outcome: verdict == 'passed' ? 'completed' : 'stopped',
      );
      final runs = ProjectRunOverlay.build(source, [
        touch(
          'task:1',
          'lib/hub.dart',
          DateTime.utc(2026, 10, 10, 10),
          'passed',
          'done',
        ),
        touch(
          'task:2',
          'lib/hub.dart',
          DateTime.utc(2026, 10, 11, 10),
          'failed',
          'transportError',
        ),
        touch(
          'task:1',
          'lib/u0.dart',
          DateTime.utc(2026, 10, 12, 10),
          'passed',
          'done',
        ),
      ]);
      final code = model(source, runs: runs);
      expect(
        spoken(code, 'lib/hub.dart'),
        'file hub.dart, importa 0, importato da 1, scritto da 2 esecuzioni, '
        'l\'ultima fallita, errore di comunicazione, l\'11/10/2026, ne '
        'dipendono almeno 3 file',
      );
      expect(
        spoken(code, 'lib/u0.dart'),
        'file u0.dart, importa 1, importato da 0, scritto da '
        'un\'esecuzione, passata, il 12/10/2026',
      );
      expect(spoken(code, 'lib/mid.dart'), isNot(contains('scritto')));
      // Gli stessi segni, la stessa vista: niente nuovo layout.
      expect(code.model.sameGraph(model(source).model), isTrue);
    });
  });
}
