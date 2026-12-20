import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'small graphs step on the calling isolate, big ones in an isolate',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final create = container.read(layoutRunnerFactoryProvider);

      final small = create(40);
      final edge = create(inlineLayoutMaxNodes);
      final big = create(inlineLayoutMaxNodes + 1);
      final code = create(10347);
      expect(small, isA<InlineLayoutRunner>());
      expect(edge, isA<InlineLayoutRunner>());
      expect(big, isA<IsolateLayoutRunner>());
      expect(code, isA<IsolateLayoutRunner>());
      // Each call is a new runner: two views never share one layout.
      expect(identical(create(40), small), isFalse);
      await Future.wait([
        for (final r in [small, edge, big, code]) r.dispose(),
      ]);
    },
  );

  test('tests override the factory', () async {
    final made = <int>[];
    final container = ProviderContainer(
      overrides: [
        layoutRunnerFactoryProvider.overrideWithValue((n) {
          made.add(n);
          return InlineLayoutRunner();
        }),
      ],
    );
    addTearDown(container.dispose);
    final runner = container.read(layoutRunnerFactoryProvider)(20000);
    expect(runner, isA<InlineLayoutRunner>());
    expect(made, [20000]);
    runner.start(
      LayoutInput(
        nodeCount: 2,
        edgeSources: Int32List.fromList([0]),
        edgeTargets: Int32List.fromList([1]),
      ),
    );
    final frame = await runner.frames.firstWhere((f) => f.settled);
    expect(frame.positions, hasLength(4));
    await runner.dispose();
  });
}
