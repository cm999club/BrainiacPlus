import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/ai_settings_providers.dart';
import '../../../../core/services/engine_profiles.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/ollama_service.dart' show OllamaModel;
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../ai_assistant/services/agent_labels_it.dart';
import '../../../ai_assistant/services/agent_registry.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/extended_settings.dart';
import '../../providers/extended_settings_provider.dart';
import '../../services/model_catalog.dart';
import '../settings_warning.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Assign a `(backend, model)` to each agent persona.
///
/// One picker per persona instead of two coupled dropdowns: every entry of
/// [assignableModels] is already a `(backend, model)` pair, so
/// "Ollama · qwen3:32b" is one choice, not two. Personas left on "Globale"
/// follow the app-wide preset, which is the default and stays the behavior
/// of the whole app when nothing here is touched.
class AgentModelsSection extends ConsumerWidget {
  const AgentModelsSection({super.key, this.registry});

  /// Injectable for tests; production uses the shared persona catalog.
  final AgentRegistry? registry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final agents = (registry ?? AgentRegistry()).agents;
    final overrides = settings.agentModelOverrides;
    final installed =
        ref
            .watch(ollamaAvailableModelsProvider(LocalAiPresets.ollamaBaseUrl))
            .valueOrNull ??
        const <OllamaModel>[];
    final choices = assignableModels([
      for (final m in installed) m.name,
    ], ds4ModelId: settings.ds4ModelId);

    final thrashing = LocalAiPresets.ollamaModelsInUse(
      overrides: overrides,
      presetId: settings.aiBackendPreset,
      ollamaModel: settings.ollamaModelName,
    );
    final globalLabel = LocalAiPresets.describe(
      ds4ModelId: settings.ds4ModelId,
      presetId: settings.aiBackendPreset,
      customEndpoint: settings.ollamaEndpoint,
      ollamaModel: settings.ollamaModelName,
      customModelName: settings.customModelName,
    );
    final global = settings.aiTarget;
    // Gli agenti senza un modello proprio ereditano quello globale: se è
    // un modello Ollama che il demone non ha, falliscono tutti, e prima la
    // sezione non lo diceva (lo diceva solo la testata del motore).
    final globalMissing =
        LocalAiPresets.parse(settings.aiBackendPreset) ==
            LocalAiBackend.ollama &&
        ModelCatalog.missingFromServer(global.model, installed);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Dodici chip «Globale» non dicevano quale modello intendono: il
        // nome si leggeva solo aprendo un menu.
        Text(
          context.l10n.amGlobalIs(globalLabel),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12.5,
          ),
        ),
        if (globalMissing) ...[
          const SizedBox(height: 6),
          // Il modello scelto per Ollama che Ollama non ha (la card del
          // motore lo dice «non installato» nel suo menu), detto qui per gli
          // agenti che ereditano il modello globale. La sezione sta nella
          // scheda Agente, lontano dalla card del motore e da «Modelli di
          // Ollama»: dice dove si sceglie e dove si scarica.
          SettingsWarning(
            context.l10n.amGlobalMissing(
              context.l10n.spModels,
              context.l10n.spOllamaModels,
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (thrashing.length > 1) ...[
          SettingsWarning(
            _thrashingWarning(thrashing, context.l10n),
            boxed: true,
          ),
          const SizedBox(height: 12),
        ],
        for (final agent in agents)
          _AgentRow(
            // In italiano, ma solo qui: il registro resta in inglese
            // perché i suoi nomi finiscono nei prompt del pianificatore.
            name: agentLabelIt(agent).$1,
            description: agentLabelIt(agent).$2,
            assignment: _shown(overrides[agent.id], settings.ds4ModelId),
            choices: choices,
            notInstalled: _notInstalled(overrides[agent.id], installed),
            globalLabel: globalLabel,
            onPicked: (picked) => _assign(ref, settings, agent.id, picked),
          ),
      ],
    );
  }

  /// DS4 runs one model, the one chosen in its card's menu: an agent on it
  /// shows (and its menu ticks) that one, whatever model was saved with the
  /// assignment before a pick — the one its requests ask for (review,
  /// 2026-11-20). The saved assignment is not rewritten.
  static AgentModelOverride? _shown(
    AgentModelOverride? assignment,
    String ds4ModelId,
  ) => assignment != null && assignment.backendId == LocalAiBackend.ds4.name
      ? AgentModelOverride(backendId: assignment.backendId, model: ds4ModelId)
      : assignment;

  /// Un agente assegnato a un modello Ollama che il demone non ha: ogni
  /// sua run finisce in un 404, e il failover non scatta perché il server
  /// risponde. L'assegnazione resta (non la si riscrive di nascosto), ma
  /// si dice. Un elenco vuoto non prova niente: è anche ciò che si legge
  /// con Ollama spento.
  static bool _notInstalled(
    AgentModelOverride? assignment,
    List<OllamaModel> installed,
  ) =>
      assignment != null &&
      assignment.backendId == LocalAiBackend.ollama.name &&
      ModelCatalog.missingFromServer(assignment.model, installed);

  /// Persist one assignment. A null pick REMOVES the entry rather than
  /// storing a "same as global" marker: the global preset can change later,
  /// and a persona on "Globale" must follow it.
  void _assign(
    WidgetRef ref,
    ExtendedAppSettings settings,
    String agentId,
    AgentModelOverride? picked,
  ) {
    final next = Map<String, AgentModelOverride>.from(
      settings.agentModelOverrides,
    );
    if (picked == null) {
      next.remove(agentId);
    } else {
      next[agentId] = picked;
    }
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(settings.copyWith(agentModelOverrides: next));
  }
}

/// One menu entry. Wraps a nullable assignment because [PopupMenuButton]
/// treats a null selection as "menu dismissed" and never fires `onSelected`
/// for it — which would leave the "Globale" entry silently dead.
@immutable
class AgentModelChoice {
  const AgentModelChoice(this.value);

  /// Null = follow the app-wide preset.
  final AgentModelOverride? value;

  @override
  bool operator ==(Object other) =>
      other is AgentModelChoice && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Ogni `(backend, modello)` assegnabile: per Ollama i modelli che il
/// demone elenca come installati ([ollamaInstalled]), per DS4 e Qwen l'unico
/// modello che il loro server carica.
///
/// Prima l'elenco era il catalogo statico: offriva tag mai scaricati (o
/// inesistenti, come mistral:large) e i modelli DS4 che ds4-server non
/// carica, mentre i modelli davvero installati non si potevano assegnare.
/// Gli endpoint custom non si elencano: si configurano una volta, sopra, e
/// si raggiungono col preset globale.
///
/// [ds4ModelId] is the model chosen in DS4's engine card: DS4 runs one
/// model at a time, so that is the one an agent can have on it.
List<AgentModelOverride> assignableModels(
  List<String> ollamaInstalled, {
  String ds4ModelId = LocalAiPresets.ds4Model,
}) => [
  for (final name in ollamaInstalled)
    AgentModelOverride(backendId: LocalAiBackend.ollama.name, model: name),
  AgentModelOverride(backendId: LocalAiBackend.ds4.name, model: ds4ModelId),
  AgentModelOverride(
    backendId: LocalAiBackend.llamacpp.name,
    model: LocalAiPresets.llamacppModel,
  ),
];

class _AgentRow extends StatelessWidget {
  const _AgentRow({
    required this.name,
    required this.description,
    required this.assignment,
    required this.choices,
    required this.notInstalled,
    required this.globalLabel,
    required this.onPicked,
  });

  final String name;
  final String description;

  /// Named `assignment`, not `override`: a field called `override` shadows
  /// the `@override` annotation inside this class.
  final AgentModelOverride? assignment;

  /// Le voci del menu, da [assignableModels].
  final List<AgentModelOverride> choices;

  /// L'assegnazione punta a un modello Ollama che il demone non ha.
  final bool notInstalled;
  final String globalLabel;
  final void Function(AgentModelOverride?) onPicked;

  /// The model whose logo the chip shows: the one assigned, or, for a null
  /// or blank model, the backend's own, so Qwen keeps Qwen's logo.
  static String? _logoModel(AgentModelOverride a) {
    final m = a.model?.trim() ?? '';
    return m.isEmpty
        ? EngineProfile.of(LocalAiPresets.parse(a.backendId)).fixedModel
        : m;
  }

  @override
  Widget build(BuildContext context) {
    final assigned = assignment != null;
    final label = assigned
        ? '${LocalAiPresets.label(LocalAiPresets.parse(assignment!.backendId))}'
              ' · ${assignment!.model ?? context.l10n.amServerModel}'
        : context.l10n.amGlobal;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (notInstalled) ...[
            Tooltip(
              message: context.l10n.amNotInstalledTip,
              child: Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
            ),
            const SizedBox(width: 6),
          ],
          PopupMenuButton<AgentModelChoice>(
            tooltip: context.l10n.amModelFor(name),
            onSelected: (choice) => onPicked(choice.value),
            itemBuilder: (context) => [
              PopupMenuItem<AgentModelChoice>(
                value: const AgentModelChoice(null),
                child: Text(context.l10n.amGlobalDash(globalLabel)),
              ),
              const PopupMenuDivider(),
              if (notInstalled)
                PopupMenuItem<AgentModelChoice>(
                  enabled: false,
                  child: Text(context.l10n.amNotInstalled(label)),
                ),
              for (final choice in choices)
                PopupMenuItem<AgentModelChoice>(
                  value: AgentModelChoice(choice),
                  child: Row(
                    children: [
                      ModelMark(model: choice.model, gap: 8),
                      Flexible(
                        child: Text(
                          '${LocalAiPresets.label(LocalAiPresets.parse(choice.backendId))}'
                          ' · ${choice.model}',
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Colors.white.withValues(alpha: assigned ? 0.28 : 0.12),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The logo of the model the persona runs; «Globale»
                  // names no model, so it has none.
                  if (assignment case final a?)
                    ModelMark(model: _logoModel(a), gap: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(
                        alpha: assigned ? 0.9 : 0.5,
                      ),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    AppIcons.chevronDown,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Warns that the assignment pins more than one model on the single Ollama
/// daemon, which reloads weights on every swap between agents. A warning and
/// not a block: on a 32 GB card it is a legitimate trade if the user wants
/// the quality.
String _thrashingWarning(Set<String> models, AppLocalizations t) =>
    // «Il daemon» era gergo inglese in una riga italiana: chi tiene il
    // modello in memoria è Ollama, e lo si dice.
    t.amThrashing(models.join(', '), models.length);
