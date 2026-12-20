import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A store that answers when told to and counts what it writes.
class _FakeStore implements GraphViewSettingsStore {
  _FakeStore([Map<String, Object?>? saved, this.failWrites = false])
    : _answer = Completer<Map<String, Object?>?>()..complete(saved);

  _FakeStore.pending()
    : _answer = Completer<Map<String, Object?>?>(),
      failWrites = false;

  final Completer<Map<String, Object?>?> _answer;
  final writes = <Map<String, Object?>>[];

  /// Every write throws, as on a read-only `.brainiac` directory.
  final bool failWrites;

  void answer(Map<String, Object?>? saved) => _answer.complete(saved);

  @override
  Future<Map<String, Object?>?> read() => _answer.future;

  @override
  Future<void> write(Map<String, Object?> json) async {
    if (failWrites) throw const FileSystemException('sola lettura');
    writes.add(json);
  }
}

const _memory = GraphSettingsScope.memory();

ProviderContainer _containerWith(_FakeStore store) {
  final container = ProviderContainer(
    overrides: [
      graphViewSettingsStoreProvider.overrideWith((ref, scope) => store),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Settings that differ from [base] in the text fade, by [i] steps.
GraphViewSettings _step(GraphViewSettings base, int i) =>
    base.copyWith(display: base.display.copyWith(textFade: (i + 1) / 10));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('loading until the store answers, then its settings', (
    tester,
  ) async {
    final store = _FakeStore.pending();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);

    expect(container.read(provider), isA<AsyncLoading<GraphViewSettings>>());
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(provider).isLoading, isTrue);

    store.answer(const GraphViewSettings(panelOpen: true).toJson());
    await tester.pump();
    expect(container.read(provider).value?.panelOpen, isTrue);
  });

  testWidgets('nothing saved: the defaults', (tester) async {
    final container = _containerWith(_FakeStore());
    final value = await container.read(
      graphViewSettingsProvider(_memory).future,
    );
    expect(value, GraphViewSettings.defaultsFor(_memory));
  });

  testWidgets('change() changes the state now; ten updates in 100 ms write '
      'once, 300 ms after the last', (tester) async {
    final store = _FakeStore();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);
    final notifier = container.read(provider.notifier);

    late GraphViewSettings last;
    for (var i = 0; i < 10; i++) {
      if (i > 0) await tester.pump(const Duration(milliseconds: 10));
      last = _step(start, i);
      notifier.change(last);
      expect(container.read(provider).value, last);
    }
    await tester.pump(const Duration(milliseconds: 299));
    expect(store.writes, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(store.writes, [last.toJson()]);
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, hasLength(1));
  });

  testWidgets('a store that cannot write just does not remember', (
    tester,
  ) async {
    final store = _FakeStore(null, true);
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);
    final next = start.copyWith(panelOpen: true);
    container.read(provider.notifier).change(next);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(container.read(provider).value, next);
    await container.read(provider.notifier).flush();
    expect(store.writes, isEmpty);
  });

  testWidgets('change() before the settings are loaded does nothing, and '
      'saves nothing over them', (tester) async {
    final store = _FakeStore.pending();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    container
        .read(provider.notifier)
        .change(const GraphViewSettings(panelOpen: true));
    const saved = GraphViewSettings(display: GraphDisplay(arrows: false));
    store.answer(saved.toJson());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, isEmpty);
    expect(container.read(provider).value?.display.arrows, isFalse);
    expect(container.read(provider).value?.panelOpen, isFalse);
  });

  testWidgets('an equal change writes nothing', (tester) async {
    final store = _FakeStore();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);
    container.read(provider.notifier).change(start.copyWith());
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, isEmpty);
  });

  testWidgets('flush() writes the pending save now, and only once', (
    tester,
  ) async {
    final store = _FakeStore();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);
    final notifier = container.read(provider.notifier);

    await notifier.flush();
    expect(store.writes, isEmpty, reason: 'nothing pending');

    final next = start.copyWith(panelOpen: true);
    notifier.change(next);
    await notifier.flush();
    expect(store.writes, [next.toJson()]);
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, hasLength(1));
  });

  testWidgets('the app going to the background flushes', (tester) async {
    final store = _FakeStore();
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    container.read(provider.notifier).change(start.copyWith(panelOpen: true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(store.writes, hasLength(1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('an invalid filter query is never kept nor saved', (
    tester,
  ) async {
    final store = _FakeStore(
      const GraphViewSettings(
        filters: GraphFilters(query: 'type:compito'),
      ).toJson(),
    );
    final container = _containerWith(store);
    final provider = graphViewSettingsProvider(_memory);
    final start = await container.read(provider.future);
    final notifier = container.read(provider.notifier);

    notifier.change(
      start.copyWith(filters: start.filters.copyWith(query: 'path:')),
    );
    expect(container.read(provider).value!.filters.query, 'type:compito');
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, isEmpty);

    // Con un altro cambio insieme si salva il resto, con l'ultimo filtro
    // valido.
    notifier.change(
      start.copyWith(
        panelOpen: true,
        filters: start.filters.copyWith(query: '"aperta'),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(store.writes, hasLength(1));
    final saved = GraphViewSettings.fromJson(store.writes.single, _memory);
    expect(saved.panelOpen, isTrue);
    expect(saved.filters.query, 'type:compito');
  });

  group('real stores', () {
    late Directory a;
    late Directory b;

    setUp(() {
      a = Directory.systemTemp.createTempSync('graph_settings_a');
      b = Directory.systemTemp.createTempSync('graph_settings_b');
    });

    tearDown(() {
      a.deleteSync(recursive: true);
      b.deleteSync(recursive: true);
    });

    ProviderContainer realContainer() {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      return container;
    }

    testWidgets('code(A) writes A/.brainiac/graph.json and leaves B and the '
        'prefs alone', (tester) async {
      final container = realContainer();
      final scopeA = GraphSettingsScope.code(a.path);
      final provider = graphViewSettingsProvider(scopeA);
      final start = await container.read(provider.future);
      expect(start, GraphViewSettings.defaultsFor(scopeA));

      final next = start.copyWith(codeMapDepth: 2, panelOpen: true);
      container.read(provider.notifier).change(next);
      await tester.pump(const Duration(milliseconds: 300));

      final file = File('${a.path}/.brainiac/graph.json');
      expect(file.existsSync(), isTrue);
      final json = jsonDecode(file.readAsStringSync());
      expect(GraphViewSettings.fromJson(json, scopeA), next);
      expect(b.listSync(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
    });

    testWidgets('a project reads its own file, and B keeps its defaults', (
      tester,
    ) async {
      final saved = const GraphViewSettings(panelOpen: true, codeMapDepth: 2);
      Directory('${a.path}/.brainiac').createSync();
      File(
        '${a.path}/.brainiac/graph.json',
      ).writeAsStringSync(jsonEncode(saved.toJson()));

      final container = realContainer();
      final inA = await container.read(
        graphViewSettingsProvider(GraphSettingsScope.code(a.path)).future,
      );
      final inB = await container.read(
        graphViewSettingsProvider(GraphSettingsScope.code(b.path)).future,
      );
      expect(inA, saved);
      expect(inB, const GraphViewSettings());
    });

    testWidgets('an unreadable file reads as the defaults', (tester) async {
      Directory('${a.path}/.brainiac').createSync();
      File('${a.path}/.brainiac/graph.json').writeAsStringSync('{rotto');
      final container = realContainer();
      final value = await container.read(
        graphViewSettingsProvider(GraphSettingsScope.code(a.path)).future,
      );
      expect(value, const GraphViewSettings());
    });

    testWidgets('the memory writes only graph_view.memory.v1', (tester) async {
      final container = realContainer();
      final provider = graphViewSettingsProvider(_memory);
      final start = await container.read(provider.future);
      final next = start.copyWith(
        groups: () => const [
          GraphGroup(query: 'outcome:failed', argb: 0xFFEF4444),
        ],
      );
      container.read(provider.notifier).change(next);
      await tester.pump(const Duration(milliseconds: 300));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {'graph_view.memory.v1'});
      expect(PrefsGraphViewSettingsStore.key, 'graph_view.memory.v1');
      final json = jsonDecode(prefs.getString('graph_view.memory.v1')!);
      expect(GraphViewSettings.fromJson(json, _memory), next);
      expect(a.listSync(), isEmpty);
      expect(b.listSync(), isEmpty);
    });

    testWidgets('the memory reads what the prefs hold', (tester) async {
      SharedPreferences.setMockInitialValues({
        'graph_view.memory.v1': jsonEncode(
          const GraphViewSettings(panelOpen: true).toJson(),
        ),
      });
      final container = realContainer();
      final value = await container.read(
        graphViewSettingsProvider(_memory).future,
      );
      expect(value.panelOpen, isTrue);
    });
  });
}
