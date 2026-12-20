/// The LLM client of a call that belongs to a project (spec
/// 2026-11-20-cloud-engine-keys, §6.5): the client of today, unless the
/// project uses a cloud engine and the work is the person's.
///
/// - A project without a cloud engine gets exactly the client of
///   [llmClientForAgentProvider]: nothing changes outside the cloud.
/// - Work a program started ([TaskOrigin.automation], [TaskOrigin.mcp])
///   stays local.
/// - In a cloud project the project wins over the per-agent assignments. A
///   project subagent with its own model goes to the cloud when the model
///   is one of the service's, and stays local otherwise.
/// - The local reserve of a cloud client is the app's engine, always: the
///   user's decision «passa al locale e avvisa». Never the other way round.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/services/cloud/cloud_bridge_adapter.dart';
import '../../../core/services/cloud/cloud_engine_store.dart';
import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../core/services/cloud/project_env_store.dart';
import '../../../core/services/ollama_service.dart';
import '../../ai_assistant/models/task_origin.dart';
import 'cloud_engine_providers.dart';
import 'extended_settings_provider.dart';
import 'last_failover_provider.dart';
import 'llm_client_provider.dart';
import 'params_rejected_provider.dart';

/// Which client: the project, the persona, who started the work, and the
/// model a project subagent names.
class ProjectClientKey {
  const ProjectClientKey({
    this.projectPath,
    this.agentId,
    this.origin = TaskOrigin.person,
    this.model,
  });

  final String? projectPath;
  final String? agentId;
  final TaskOrigin origin;
  final String? model;

  @override
  bool operator ==(Object other) =>
      other is ProjectClientKey &&
      other.projectPath == projectPath &&
      other.agentId == agentId &&
      other.origin == origin &&
      other.model == model;

  @override
  int get hashCode => Object.hash(projectPath, agentId, origin, model);
}

final projectLlmClientProvider =
    Provider.family<OllamaService, ProjectClientKey>((ref, key) {
      // The client of today: the app's ([llmClientProvider], the very
      // instance the chat used) or the persona's.
      OllamaService local() {
        final model = key.model;
        final base = key.agentId == null
            ? ref.watch(llmClientProvider)
            : ref.watch(llmClientForAgentProvider(key.agentId));
        if (model == null || model.trim().isEmpty) return base;
        return ref.watch(llmClientProvider).copyWithModel(model);
      }

      final projectPath = key.projectPath;
      if (key.origin != TaskOrigin.person || projectPath == null) {
        return local();
      }
      // Only what the client is built from: a new cap, a new context size
      // or the month of the 80 % warning must not rebuild it under a run.
      final chosen = ref.watch(
        projectCloudEngineProvider(projectPath).select(
          (e) => e == null ? null : (e.provider, e.model, e.refusalFallback),
        ),
      );
      if (chosen == null) return local();
      final (providerId, engineModel, refusalFallback) = chosen;
      final provider = CloudProviders.byId(providerId);
      final asked = key.model?.trim();
      final model = (asked == null || asked.isEmpty)
          ? engineModel
          : (provider.model(asked) != null ? asked : null);
      if (model == null) return local();

      final reserve = ref.watch(
        extendedSettingsProvider.select(
          (s) => (s.aiTarget.baseUrl, s.aiTarget.model),
        ),
      );
      final keys = ProjectKeyReader(projectPath);
      // The callbacks run during a run, long after this build: through the
      // container, because `ref` refuses (in debug) once a dependency
      // changed and the provider has not rebuilt yet.
      final container = ref.container;
      return OllamaService(
        baseUrl: provider.baseUrl,
        model: model,
        fallbackBaseUrl: reserve.$1,
        fallbackModel: reserve.$2,
        activity: ref.read(inferenceActivityProvider),
        onFailover: (event) {
          try {
            container.read(lastFailoverProvider.notifier).record(event);
          } catch (_) {}
        },
        onParamsRejected: (rejection) {
          try {
            container.read(paramsRejectedProvider.notifier).record(rejection);
          } catch (_) {}
        },
        httpClientAdapter: CloudBridgeAdapter(
          provider: provider,
          projectPath: projectPath,
          keyOf: () => keys.keyFor(provider.envVar),
          ledger: ref.read(cloudSpendLedgerProvider),
          // Asked at every call, never cached: whether the project still
          // uses this service, the cap of now and the spend of this month
          // (it starts again on the first, with or without a new record).
          gate: () async {
            final history = container.read(cloudSpendRecordsProvider.notifier);
            final read = await history.ensureLoaded();
            final now = container.read(cloudClockProvider)();
            final stored = container.read(
              cloudEnginesProvider,
            )[CloudEngineStore.keyFor(projectPath)];
            // Turned off, exempted for the month, or another service: a
            // run that holds this client finishes on the local engine.
            if (stored == null ||
                stored.provider != provider.id ||
                stored.localNow(now)) {
              return const CloudGate(
                state: BudgetState.ok,
                capUsd: 0,
                spentUsd: 0,
                switchedOff: true,
              );
            }
            final cap = stored.capUsd;
            if (!read) {
              return CloudGate(
                state: BudgetState.ok,
                capUsd: cap,
                spentUsd: 0,
                stopReason:
                    'Non riesco a leggere la spesa del mese '
                    '(~/.brainiac/cloud_spend.jsonl): la chiamata cloud non '
                    'parte, per non superare il tetto',
              );
            }
            final spent = monthToDateUsd(
              container.read(cloudSpendRecordsProvider),
              projectPath,
              now,
            );
            final state = budgetState(spentUsd: spent, capUsd: cap);
            if (state == BudgetState.capReached) {
              // The project's chat asks what to do, whoever made the call.
              container
                  .read(cloudCapNoticesProvider.notifier)
                  .raise(
                    CloudCapNotice(
                      projectPath: CloudEngineStore.keyFor(projectPath),
                      capUsd: cap,
                      spentUsd: spent,
                    ),
                  );
            }
            return CloudGate(state: state, capUsd: cap, spentUsd: spent);
          },
          refusalFallback: (m) =>
              refusalFallback && provider.model(m)?.refusalFallback == true,
          onRecord: (record) {
            try {
              container.read(cloudSpendRecordsProvider.notifier).add(record);
            } catch (_) {}
          },
          inner: ref.read(cloudInnerAdapterProvider),
          // The same clock as the spend gate and the month total: a record
          // dated by another clock fell outside the month it was summed in
          // (the spend test went red on 2026-12-01 with its clock fixed on
          // November).
          clock: ref.read(cloudClockProvider),
        ),
      );
    });

/// How much conversation an agent call of [projectPath] sends when the
/// project uses a cloud engine; null for the local engines, which keep
/// their own tuning.
int? cloudContextCharsFor(Ref ref, String? projectPath) =>
    ref.read(projectCloudEngineProvider(projectPath))?.contextChars;
