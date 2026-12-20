import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graphify_graph_loader.dart';
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/code_map_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../support/git_runner_fakes.dart';

const _built = '3eb04a2c99d01300e0da4c2e4e5f881715812b92';
const _head = '0592335049bea86079e711e10ed6d0ebb12b8b52';

/// Un loader che non tocca il disco: restituisce [result] o lancia [error].
class _FakeLoader extends GraphifyGraphLoader {
  _FakeLoader({this.result, this.error});
  final GraphifyGraph? result;
  final Object? error;
  final roots = <String>[];

  @override
  Future<GraphifyGraph?> load(String projectRoot) async {
    roots.add(projectRoot);
    if (error != null) throw error!;
    return result;
  }
}

/// A loader that reads graph.json each time, as the real one does: a new
/// instance per load.
class _ParsingLoader extends GraphifyGraphLoader {
  var loads = 0;

  @override
  Future<GraphifyGraph?> load(String projectRoot) async {
    loads++;
    return GraphifyGraph.parse(
      File(GraphifyGraphLoader.graphPath(projectRoot)).readAsStringSync(),
    );
  }
}

GraphifyGraph _graphBuiltAt(String? sha) => GraphifyGraph.parse(
  '{"nodes": [{"id": "a", "label": "a.dart", "source_file": "lib/a.dart"}]'
  '${sha == null ? '' : ', "built_at_commit": "$sha"'}}',
);

/// Una scansione dei sorgenti che finisce quando lo decide il test.
class _HeldScan implements SourceScan {
  final _done = Completer<SourceGraph>();
  bool _cancelled = false;

  @override
  Future<SourceGraph> get result => _done.future;

  @override
  bool get isCancelled => _cancelled;

  @override
  void cancel() {
    if (_done.isCompleted) return;
    _cancelled = true;
    _done.completeError(const SourceScanCancelled());
  }

  void finish(SourceGraph graph) => _done.complete(graph);
}

/// The app's [SourceChanges], counting who listens: the sources of a
/// project that goes must stop, or every later change in the session
/// still reaches them.
class _Listening extends SourceChanges {
  int listening = 0;

  @override
  void Function() listen(void Function(SourceChange change) listener) {
    final stop = super.listen(listener);
    listening++;
    var stopped = false;
    return () {
      if (!stopped) {
        stopped = true;
        listening--;
      }
      stop();
    };
  }
}

/// The timers [body] starts (a rescan's pause is one), to see whether
/// they are still running later.
List<Timer> _timersOf(void Function() body) {
  final timers = <Timer>[];
  runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        final timer = parent.createTimer(zone, duration, callback);
        timers.add(timer);
        return timer;
      },
    ),
  );
  return timers;
}

/// Uno scanner che non tocca il disco: registra ogni scansione avviata.
class _HeldScanner extends SourceGraphScanner {
  final scans = <(String, _HeldScan)>[];

  @override
  SourceScan start(String projectRoot, {int maxFiles = 5000}) {
    final scan = _HeldScan();
    scans.add((projectRoot, scan));
    return scan;
  }
}

SourceGraph _sources(String root, List<String> files) => SourceGraph.build(
  root: root,
  files: files,
  packageName: null,
  readDart: (_) => null,
);

/// Legge il valore di un provider autoDispose tenendolo in vita finché il
/// future non si compie.
Future<T> _settle<T>(ProviderContainer c, AutoDisposeFutureProvider<T> p) {
  c.listen(p, (_, _) {});
  return c.read(p.future);
}

void main() {
  ProviderContainer container({
    required GraphifyGraphLoader loader,
    Map<String, String> git = const {},
    List<String>? commands,
  }) {
    final c = ProviderContainer(
      overrides: [
        graphifyGraphLoaderProvider.overrideWithValue(loader),
        projectGitRunnerProvider.overrideWithValue(
          gitAnswering((cmd) async {
            commands?.add(cmd);
            for (final e in git.entries) {
              if (cmd.contains(e.key)) return e.value;
            }
            return '';
          }),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('projectCodeGraphProvider loads the graph of that project', () async {
    final graph = _graphBuiltAt(_built);
    final loader = _FakeLoader(result: graph);
    final c = container(loader: loader);
    expect(await _settle(c, projectCodeGraphProvider('/p')), same(graph));
    expect(loader.roots, ['/p']);
  });

  test('a reload that finds graph.json as it was keeps the same graph, '
      'without reading it again; a new graph.json is read', () async {
    final dir = Directory.systemTemp.createTempSync('graphify_stamp');
    addTearDown(() => dir.deleteSync(recursive: true));
    final json = File('${dir.path}/graphify-out/graph.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"nodes": []}');
    final loader = _ParsingLoader();
    final c = container(loader: loader);
    final provider = projectCodeGraphProvider(dir.path);
    final first = await _settle(c, provider);
    expect(loader.loads, 1);

    // Ritorno alla finestra: si rilegge, ma il file è quello di prima.
    c.invalidate(provider);
    expect(await c.read(provider.future), same(first));
    expect(loader.loads, 1);

    json.writeAsStringSync('{"nodes": [{"id": "a", "label": "a.dart"}]}');
    json.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    c.invalidate(provider);
    final second = await c.read(provider.future);
    expect(second, isNot(same(first)));
    expect(loader.loads, 2);
  });

  group('codeGraphFreshnessProvider', () {
    test('no graph -> missing, and git is never asked', () async {
      final commands = <String>[];
      final c = container(loader: _FakeLoader(), commands: commands);
      final f = await _settle(c, codeGraphFreshnessProvider('/p'));
      expect(f.kind, CodeGraphFreshnessKind.missing);
      expect(commands, isEmpty);
    });

    test('an unreadable graph says so instead of failing', () async {
      final c = container(
        loader: _FakeLoader(error: const GraphifyFormatException('rotto')),
      );
      final f = await _settle(c, codeGraphFreshnessProvider('/p'));
      expect(f.kind, CodeGraphFreshnessKind.unreadable);
    });

    test('built at HEAD -> fresh, without counting commits', () async {
      final commands = <String>[];
      final c = container(
        loader: _FakeLoader(result: _graphBuiltAt(_built)),
        git: {'rev-parse HEAD': '$_built\n'},
        commands: commands,
      );
      final f = await _settle(c, codeGraphFreshnessProvider('/p'));
      expect(f.kind, CodeGraphFreshnessKind.fresh);
      expect(commands.where((c) => c.contains('rev-list')), isEmpty);
    });

    test('behind HEAD -> how many commits', () async {
      final c = container(
        loader: _FakeLoader(result: _graphBuiltAt(_built)),
        git: {'rev-parse HEAD': '$_head\n', 'rev-list --count': '2\n'},
      );
      final f = await _settle(c, codeGraphFreshnessProvider('/p'));
      expect(f.kind, CodeGraphFreshnessKind.behind);
      expect(f.commitsBehind, 2);
    });

    test('a graph that does not say its commit -> unknown', () async {
      final c = container(
        loader: _FakeLoader(result: _graphBuiltAt(null)),
        git: {'rev-parse HEAD': '$_head\n'},
      );
      final f = await _settle(c, codeGraphFreshnessProvider('/p'));
      expect(f.kind, CodeGraphFreshnessKind.unknown);
    });
  });

  group('projectSourceGraphProvider', () {
    ProviderContainer sources(_HeldScanner scanner, {SourceChanges? changes}) {
      final c = ProviderContainer(
        overrides: [
          sourceGraphScannerProvider.overrideWithValue(scanner),
          if (changes != null) sourceChangesProvider.overrideWithValue(changes),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('scans that project once for all its watchers', () async {
      final scanner = _HeldScanner();
      final c = sources(scanner);
      final p = projectSourceGraphProvider('/p');
      c.listen(p, (_, _) {});
      c.listen(p, (_, _) {});
      expect(scanner.scans.map((s) => s.$1), ['/p']);
      final graph = _sources('/p', ['lib/a.dart']);
      scanner.scans.single.$2.finish(graph);
      expect(await c.read(p.future), same(graph));
      // Un altro progetto, un'altra scansione.
      c.listen(projectSourceGraphProvider('/q'), (_, _) {});
      expect(scanner.scans.map((s) => s.$1), ['/p', '/q']);
    });

    test('a refresh cancels the scan still running and starts another, '
        'keeping the last graph meanwhile', () async {
      final scanner = _HeldScanner();
      final c = sources(scanner);
      final p = projectSourceGraphProvider('/p');
      c.listen(p, (_, _) {});
      final first = _sources('/p', ['lib/a.dart']);
      scanner.scans[0].$2.finish(first);
      await c.read(p.future);

      c.invalidate(p);
      expect(c.read(p).valueOrNull, same(first), reason: 'no blank map');
      expect(scanner.scans, hasLength(2));
      // Una seconda richiesta mentre la seconda scansione gira: quella si
      // cancella, nessuna si accumula.
      c.invalidate(p);
      c.read(p);
      expect(scanner.scans, hasLength(3));
      expect(scanner.scans[1].$2.isCancelled, isTrue);
      expect(scanner.scans[2].$2.isCancelled, isFalse);

      final next = _sources('/p', ['lib/a.dart', 'lib/b.dart']);
      scanner.scans[2].$2.finish(next);
      expect(await c.read(p.future), same(next));
    });

    // testWidgets per il tempo finto: l'attesa è un Timer.
    testWidgets('kept a while after its last watcher leaves, then dropped '
        'and a scan still running cancelled', (tester) async {
      final scanner = _HeldScanner();
      final c = ProviderContainer(
        overrides: [sourceGraphScannerProvider.overrideWithValue(scanner)],
      );
      final p = projectSourceGraphProvider('/p');
      var sub = c.listen(p, (_, _) {});
      scanner.scans.single.$2.finish(_sources('/p', ['a.dart']));
      await tester.pump();

      // La mappa che si stacca e si riaggancia, il contesto nascosto e
      // riaperto: nessuna nuova lettura.
      sub.close();
      await tester.pump(projectSourceGraphKeepAlive ~/ 2);
      sub = c.listen(p, (_, _) {});
      expect(scanner.scans, hasLength(1));
      expect(c.read(p).valueOrNull, isNotNull);

      // Lasciato il progetto più a lungo: si rilegge al ritorno.
      sub.close();
      await tester.pump(
        projectSourceGraphKeepAlive + const Duration(seconds: 1),
      );
      sub = c.listen(p, (_, _) {});
      expect(scanner.scans, hasLength(2));

      // Lasciato mentre legge: la lettura si ferma quando scade l'attesa,
      // o prima, se il contenitore si chiude.
      final running = scanner.scans.last.$2;
      sub.close();
      await tester.pump(projectSourceGraphKeepAlive ~/ 2);
      expect(running.isCancelled, isFalse);
      await tester.pump(projectSourceGraphKeepAlive);
      expect(running.isCancelled, isTrue);

      c.listen(p, (_, _) {});
      final last = scanner.scans.last.$2;
      c.dispose();
      expect(last.isCancelled, isTrue);
    });

    group('after a change the app made there', () {
      const pause = projectSourceRescanPause;

      testWidgets('a burst of writes in that project reads it again once, '
          'after a pause, keeping the last graph meanwhile', (tester) async {
        final scanner = _HeldScanner();
        final c = sources(scanner);
        final p = projectSourceGraphProvider('/p');
        c.listen(p, (_, _) {});
        final first = _sources('/p', ['lib/a.dart']);
        scanner.scans.single.$2.finish(first);
        await tester.pump();

        final changes = c.read(sourceChangesProvider);
        changes.wroteFile('/p/lib/a.dart');
        await tester.pump(pause ~/ 2);
        changes.wroteFile('/p/lib/b.dart');
        changes.ranIn('/p');
        await tester.pump(pause ~/ 2);
        expect(scanner.scans, hasLength(1), reason: 'the burst is not over');
        await tester.pump(pause);
        expect(scanner.scans, hasLength(2));
        expect(c.read(p).isLoading, isTrue);
        expect(c.read(p).valueOrNull, same(first), reason: 'no blank map');

        final next = _sources('/p', ['lib/a.dart', 'lib/b.dart']);
        scanner.scans.last.$2.finish(next);
        expect(await c.read(p.future), same(next));
        await tester.pump(pause * 4);
        expect(scanner.scans, hasLength(2), reason: 'one read per burst');
      });

      testWidgets('only the project concerned, and only for what its scan '
          'reads', (tester) async {
        final scanner = _HeldScanner();
        final c = sources(scanner);
        c.listen(projectSourceGraphProvider('/w/p'), (_, _) {});
        c.listen(projectSourceGraphProvider('/w/q'), (_, _) {});
        for (final (_, scan) in scanner.scans) {
          scan.finish(_sources('/w', ['lib/a.dart']));
        }
        await tester.pump();

        final changes = c.read(sourceChangesProvider);
        changes.wroteFile('/w/p/.brainiac/plan.md');
        changes.wroteFile('/w/p/build/app.dart');
        changes.wroteFile('/w/pq/lib/a.dart');
        changes.ranIn('/w/r');
        await tester.pump(pause * 2);
        expect(scanner.scans.map((s) => s.$1), ['/w/p', '/w/q']);

        changes.wroteFile('/w/q/lib/b.dart');
        await tester.pump(pause * 2);
        expect(scanner.scans.map((s) => s.$1), ['/w/p', '/w/q', '/w/q']);

        // Un comando nella cartella dei progetti può aver scritto in tutti.
        changes.ranIn('/w');
        await tester.pump(pause * 2);
        expect(scanner.scans.map((s) => s.$1).skip(3).toSet(), {
          '/w/p',
          '/w/q',
        });
      });

      testWidgets('a change while a read runs cancels it and reads again', (
        tester,
      ) async {
        final scanner = _HeldScanner();
        final c = sources(scanner);
        final p = projectSourceGraphProvider('/p');
        c.listen(p, (_, _) {});
        final changes = c.read(sourceChangesProvider);

        // Durante la prima lettura.
        changes.wroteFile('/p/lib/a.dart');
        await tester.pump(pause);
        expect(scanner.scans, hasLength(2));
        expect(scanner.scans[0].$2.isCancelled, isTrue);

        final first = _sources('/p', ['lib/a.dart']);
        scanner.scans[1].$2.finish(first);
        await tester.pump();
        changes.wroteFile('/p/lib/b.dart');
        await tester.pump(pause);
        expect(scanner.scans, hasLength(3));

        // E durante una rilettura: si cancella, il grafo di prima resta.
        changes.wroteFile('/p/lib/c.dart');
        await tester.pump(pause);
        expect(scanner.scans, hasLength(4));
        expect(scanner.scans[2].$2.isCancelled, isTrue);
        expect(scanner.scans[3].$2.isCancelled, isFalse);
        expect(c.read(p).valueOrNull, same(first));
      });

      testWidgets('while nobody watches, nothing is read; it is when the '
          'map comes back, from the last graph', (tester) async {
        final scanner = _HeldScanner();
        final changes = _Listening();
        final c = sources(scanner, changes: changes);
        final p = projectSourceGraphProvider('/p');
        var sub = c.listen(p, (_, _) {});
        final first = _sources('/p', ['lib/a.dart']);
        scanner.scans.single.$2.finish(first);
        await tester.pump();

        sub.close();
        changes.wroteFile('/p/lib/a.dart');
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(1), reason: 'nobody would see it');

        sub = c.listen(p, (_, _) {});
        expect(sub.read().valueOrNull, same(first), reason: 'no blank map');
        // Al giro dopo: chi torna mostra prima il grafo di prima.
        expect(scanner.scans, hasLength(1));
        await tester.pump(Duration.zero);
        expect(scanner.scans, hasLength(2));
        expect(sub.read().valueOrNull, same(first));
        sub.close();

        // Via e ritorno senza scritture nel frattempo: niente da rileggere.
        sub = c.listen(p, (_, _) {});
        await tester.pump(Duration.zero);
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(2), reason: 'nothing written since');
        sub.close();

        // Una scrittura e via prima della pausa: idem.
        await tester.pump(projectSourceGraphKeepAlive ~/ 4);
        sub = c.listen(p, (_, _) {});
        changes.wroteFile('/p/lib/b.dart');
        sub.close();
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(2));
        sub = c.listen(p, (_, _) {});
        await tester.pump(Duration.zero);
        expect(scanner.scans, hasLength(3));
        sub.close();

        // Lasciato oltre l'attesa: si lascia e smette di ascoltare, e una
        // pausa ancora in corso quando scade se ne va con lui.
        expect(changes.listening, 1);
        await tester.pump(projectSourceGraphKeepAlive - pause ~/ 2);
        final pauses = _timersOf(() => changes.wroteFile('/p/lib/c.dart'));
        expect(
          pauses.where((t) => t.isActive),
          hasLength(1),
          reason: 'a pause',
        );
        await tester.pump(pause * 3 ~/ 4);
        expect(scanner.scans, hasLength(3));
        expect(scanner.scans.last.$2.isCancelled, isTrue);
        expect(
          pauses.where((t) => t.isActive),
          isEmpty,
          reason: 'gone with it',
        );
        expect(changes.listening, 0, reason: 'nothing left listening');
        c.listen(p, (_, _) {});
        expect(changes.listening, 1);
        expect(scanner.scans, hasLength(4), reason: 'a fresh first read');
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(4));
      });

      testWidgets('writes while nobody watches, the last one still pausing '
          'at the return: one read for all', (tester) async {
        final scanner = _HeldScanner();
        final c = sources(scanner);
        final p = projectSourceGraphProvider('/p');
        var sub = c.listen(p, (_, _) {});
        scanner.scans.single.$2.finish(_sources('/p', ['lib/a.dart']));
        await tester.pump();

        sub.close();
        final changes = c.read(sourceChangesProvider);
        changes.wroteFile('/p/lib/a.dart');
        await tester.pump(pause * 2);
        changes.wroteFile('/p/lib/b.dart');
        await tester.pump(pause ~/ 2);
        sub = c.listen(p, (_, _) {});
        await tester.pump(Duration.zero);
        expect(scanner.scans, hasLength(2));
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(2), reason: 'the return reads both');
      });

      testWidgets('a pause still running goes with the container, which stops '
          'listening', (tester) async {
        final scanner = _HeldScanner();
        final changes = _Listening();
        final c = ProviderContainer(
          overrides: [
            sourceGraphScannerProvider.overrideWithValue(scanner),
            sourceChangesProvider.overrideWithValue(changes),
          ],
        );
        c.listen(projectSourceGraphProvider('/p'), (_, _) {});
        expect(changes.listening, 1);
        final pauses = _timersOf(() => changes.wroteFile('/p/lib/a.dart'));
        expect(
          pauses.where((t) => t.isActive),
          hasLength(1),
          reason: 'a pause',
        );
        c.dispose();
        expect(
          pauses.where((t) => t.isActive),
          isEmpty,
          reason: 'gone with it',
        );
        expect(changes.listening, 0, reason: 'nothing left listening');
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(1));
        // Nessuno ascolta più: un cambiamento dopo non arma niente.
        expect(_timersOf(() => changes.wroteFile('/p/lib/a.dart')), isEmpty);
        await tester.pump(pause * 2);
        expect(scanner.scans, hasLength(1));
      });
    });
  });
}
