import 'package:brainiac_plus/features/ai_assistant/models/agent_profile.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_labels_it.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ogni agente del registro ha un nome italiano: uno nuovo senza voce '
      'tornerebbe all\'inglese in silenzio', () {
    for (final agent in AgentRegistry().agents) {
      expect(
        agentLabelsIt.containsKey(agent.id),
        isTrue,
        reason: '«${agent.id}» manca da agentLabelsIt',
      );
    }
  });

  test('i nomi non usano «Core», che nell\'app è la presenza '
      'dell\'assistente, e non finiscono in «Agent»', () {
    for (final (name, description) in agentLabelsIt.values) {
      expect(name, isNot(contains('Core')));
      expect(name, isNot(endsWith('Agent')));
      expect(description, isNot(matches(RegExp(r'\b(and|the|for)\b'))));
    }
  });

  test('agentLabelIt dà il nome italiano, e per un id sconosciuto quello '
      'del registro', () {
    final coordinator = AgentRegistry().agents.firstWhere(
      (a) => a.id == 'coordinator',
    );
    final (name, description) = agentLabelIt(coordinator);
    expect(name, 'Coordinatore');
    expect(
      description,
      'Coordina la verifica fra più agenti e ne riassume l\'esito.',
    );

    const unknown = AgentProfile(
      id: 'nuovo',
      name: 'New Agent',
      description: 'Something new.',
    );
    expect(agentLabelIt(unknown), ('New Agent', 'Something new.'));
  });

  test('il registro resta in inglese: i nomi finiscono nei prompt del '
      'pianificatore e nella ricerca delle menzioni', () {
    final dashboard = AgentRegistry().agents.firstWhere(
      (a) => a.id == 'dashboard',
    );
    expect(dashboard.name, 'Dashboard Agent');
  });
}
