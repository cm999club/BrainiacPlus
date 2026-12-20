import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'layout_runner.dart';

/// Makes a [LayoutRunner] for a graph of `nodeCount` nodes: inline up to
/// [inlineLayoutMaxNodes], in its own isolate above. Tests override it
/// (e.g. always [InlineLayoutRunner], driven by `tester.pump`).
///
/// A factory, not a `StreamProvider` keyed by graph as the spec sketched:
/// layout state belongs to a view instance (two views of one graph pan,
/// pin and drag independently), so each view asks for its own runner,
/// owns it and disposes it. Vive in un file a parte perché
/// `layout_runner.dart` resti Dart puro, usabile da `dart run tool/…`.
final layoutRunnerFactoryProvider =
    Provider<LayoutRunner Function(int nodeCount)>((ref) => createLayoutRunner);
