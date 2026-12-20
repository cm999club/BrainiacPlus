import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Seeds the graph controller with a fixed graph and no persistence.
class SeededGraph extends KnowledgeGraphController {
  SeededGraph(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

Widget host(KnowledgeGraph graph) {
  return ProviderScope(
    overrides: [
      knowledgeGraphProvider.overrideWith((ref) => SeededGraph(graph)),
    ],
    child: const MaterialApp(
      home: Scaffold(
        body: SizedBox(width: 800, height: 600, child: KnowledgeGraphView()),
      ),
    ),
  );
}

void main() {
  testWidgets('shows the empty state when there is no memory', (tester) async {
    await tester.pumpWidget(host(KnowledgeGraph()));
    expect(find.text('MEMORIA VUOTA'), findsOneWidget);
  });

  // I nodi sono disegnati su un canvas: li si trova (e li si tocca) dalla
  // semantica che il canvas espone per ogni nodo etichettato.
  testWidgets('labels every node of a small graph', (tester) async {
    final g = KnowledgeGraph();
    g.upsertNode(
      const GraphNode(id: 'task:1', type: NodeType.task, label: 'build app'),
    );
    g.upsertNode(
      const GraphNode(id: 'file:a', type: NodeType.file, label: 'main.dart'),
    );
    g.addEdge('task:1', 'file:a', EdgeRelation.wrote);

    await tester.pumpWidget(host(g));

    // L'etichetta parlante: il tipo, il nome, l'esito e il giorno di una run.
    expect(find.semantics.byLabel('run senza esito, “build app”'), findsOne);
    expect(find.semantics.byLabel('file, “main.dart”'), findsOne);
    expect(find.text('MEMORIA VUOTA'), findsNothing);
  });
}
