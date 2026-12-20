import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the agents dashboard is the provisioned brainiacplus-agents', () {
    expect(grafanaAgentsDashboard.path, '/d/brainiacplus-agents');
    expect(grafanaAgentsDashboard.port, 3001);
  });

  // Il chip GPU della chat apre il dashboard GPU, com'è giusto: il link
  // agenti si aggiunge, non lo sostituisce.
  test('the GPU chip still opens the GPU dashboard', () {
    expect(grafanaGpuDashboard.path, '/d/llm-locale-r9700');
    expect(grafanaGpuDashboard.port, 3001);
  });

  test('both links stay on this machine', () {
    for (final uri in [grafanaAgentsDashboard, grafanaGpuDashboard]) {
      expect(uri.host, 'localhost');
      expect(uri.scheme, 'http');
    }
  });
}
