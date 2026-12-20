import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/features/dashboard/controllers/code_graph_exploration_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one exploration per project, kept while the app runs', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final a = container.read(codeGraphExplorationProvider('/a'));
    expect(a.isEmpty, isTrue);
    a
      ..state = const CodeViewState(openFolders: ['lib'])
      ..selectedKey = 'file:lib/main.dart'
      ..camera = (scale: 2, offset: const Offset(10, 20))
      ..positions = const {'dir:lib': Offset(1, 2)};
    expect(a.isEmpty, isFalse);

    // Nessuno lo guarda, eppure resta: dura quanto la sessione dell'app.
    expect(
      identical(container.read(codeGraphExplorationProvider('/a')), a),
      isTrue,
    );
    final b = container.read(codeGraphExplorationProvider('/b'));
    expect(identical(a, b), isFalse);
    expect(b.isEmpty, isTrue);
  });
}
