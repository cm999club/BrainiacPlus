// What the «Consumi e risparmio» tests hand to the page instead of the
// files in the person's home.
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';

class MemoryLedger implements UsageLedger {
  MemoryLedger(this.rows);
  final List<UsageRecord> rows;
  @override
  Future<void> append(UsageRecord record) async => rows.add(record);
  @override
  Future<List<UsageRecord>> readAll() async => List.of(rows);
}

class MemorySpend implements CloudSpendLedger {
  MemorySpend(this.records);
  final List<CloudSpendRecord> records;
  @override
  Future<void> append(CloudSpendRecord record) async => records.add(record);
  @override
  Future<List<CloudSpendRecord>> readAll() async => List.of(records);
}

/// The projects' cloud engines in memory: [set] never touches a file.
class FakeEngines extends CloudEnginesNotifier {
  FakeEngines(Map<String, ProjectCloudEngine> engines)
    : super(const CloudEngineStore(home: '/nonexistent-home')) {
    state = engines;
  }

  @override
  bool set(String projectPath, ProjectCloudEngine? engine) {
    final key = CloudEngineStore.keyFor(projectPath);
    state = {
      for (final e in state.entries)
        if (e.key != key) e.key: e.value,
      key: ?engine,
    };
    return true;
  }
}
