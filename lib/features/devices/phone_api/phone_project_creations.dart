import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/toolchain_probe.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../../ai_assistant/services/projects_tool.dart' show ScaffoldResult;
import '../../dashboard/providers/project_creation_controller.dart';
import '../../dashboard/providers/project_title_provider.dart';
import '../../dashboard/providers/unattended_project_creation.dart';
import '../../dashboard/services/buildable_recipes.dart';
import '../../dashboard/services/project_architect.dart' show composeBuildBrief;
import 'phone_project_create.dart';
import 'phone_session_api.dart' show PhoneApiError;

/// Chi crea davvero il progetto chiesto dal telefono.
typedef PhoneProjectCreator =
    Future<ScaffoldResult> Function(
      PhoneProjectAsk ask, {
      void Function(CreationState state)? onState,
    });

/// La stessa creazione del wizard e della chat, nella prima cartella dei
/// progetti. Sostituibile nei test.
final phoneProjectCreatorProvider = Provider<PhoneProjectCreator>(
  (ref) => (ask, {onState}) async {
    final t = ref.read(appL10nProvider);
    final recipe = await _buildable(ref, ask);
    return createProjectUnattended(
      ref,
      name: ask.name,
      autoName: ask.autoName,
      recipe: recipe,
      description: ask.description,
      craftApps: ask.apps,
      outcome: ask.outcome,
      choices: ask.choices,
      made: ask.outcome?.labelIn(t),
      brief: ask.briefIn(t),
      agentBrief: ask.start
          ? composeBuildBrief(
              features: const [],
              recipe: recipe,
              description: ask.description,
            )
          : '',
      onState: onState,
    );
  },
);

/// Con che cosa si costruisce: come nel wizard, il primo stack del tipo che
/// questo computer sa già costruire. Nessuno: quello consigliato, e la
/// creazione dice cosa manca.
Future<Recipe> _buildable(Ref ref, PhoneProjectAsk ask) async {
  if (ask.recipe.requires.isEmpty) return ask.recipe;
  final ready = await buildableRecipes(ref.read(toolchainProbeProvider), [
    ask.recipe,
    if (ask.outcome?.recipeId == null)
      for (final r in recipesFor(ask.recipe.type))
        if (r != ask.recipe && !r.experimental) r,
  ]);
  return ready.firstOrNull ?? ask.recipe;
}

/// Le creazioni chieste dai telefoni: una per volta, perché due tocchi su
/// «Crea» non facciano due cartelle.
///
/// Un progetto di codice ci mette minuti (scarica, compila, si verifica) e
/// una richiesta del telefono scade prima: `project.create` risponde subito
/// con un id e il telefono segue l'avanzamento con `project.creation`. Se nel
/// frattempo si scollega, la creazione va avanti, e al ritorno la ritrova.
class PhoneProjectCreations {
  PhoneProjectCreations(this._ref);

  final Ref _ref;

  var _running = false;
  var _id = 0;
  CreationState? _state;
  ScaffoldResult? _result;

  /// Un telefono di prima aspetta la fine: la risposta è il progetto.
  Future<Map<String, Object?>> createAndWait(PhoneProjectAsk ask) async {
    final result = await _start(ask);
    final path = result.projectPath;
    if (!result.ok || path == null) {
      throw PhoneApiError('refused', result.message);
    }
    return {
      'path': path,
      'name': projectTitleOf(path),
      'message': result.message,
    };
  }

  /// Comincia e torna l'id da seguire.
  Map<String, Object?> begin(PhoneProjectAsk ask) {
    _refuseIfBusy();
    unawaited(_start(ask));
    return {'creation': '$_id'};
  }

  void _refuseIfBusy() {
    if (!_running) return;
    throw const PhoneApiError(
      'busy',
      'Il computer sta già creando un progetto: aspetta che finisca.',
    );
  }

  Future<ScaffoldResult> _start(PhoneProjectAsk ask) async {
    _refuseIfBusy();
    _running = true;
    _id++;
    _state = null;
    _result = null;
    ScaffoldResult result;
    try {
      result = await _ref.read(phoneProjectCreatorProvider)(
        ask,
        onState: (s) => _state = s,
      );
    } catch (e) {
      result = ScaffoldResult(ok: false, message: 'Creazione non riuscita: $e');
    } finally {
      _running = false;
    }
    return _result = result;
  }

  /// Com'è messa la creazione [id]: `running` con i passi fatti e quello in
  /// corso, `done` col progetto, `failed` col motivo. `unknown` se non è
  /// l'ultima, o se nel frattempo BrainiacPlus è ripartito.
  Map<String, Object?> status(Object? id) {
    if (id != '$_id' || _id == 0) return {'phase': 'unknown'};
    final result = _result;
    if (result != null) {
      final path = result.projectPath;
      if (!result.ok || path == null) {
        return {'phase': 'failed', 'message': result.message};
      }
      return {
        'phase': 'done',
        'path': path,
        'name': projectTitleOf(path),
        'message': result.message,
        'agent': _agentStarted,
      };
    }
    final stages = _state?.stages ?? const <CreationStage>[];
    return {
      'phase': 'running',
      'done': [
        for (final s in stages)
          if (s.state == StageState.done || s.state == StageState.skipped) s,
      ].length,
      'total': stages.length,
      'step': stages
          .where((s) => s.state == StageState.running)
          .firstOrNull
          ?.label,
    };
  }

  /// L'ultimo passo, «Metto in coda l'agente», è andato.
  bool get _agentStarted =>
      _state?.agentNote != null &&
      _state?.stages.lastOrNull?.state == StageState.done;
}

final phoneProjectCreationsProvider = Provider<PhoneProjectCreations>(
  PhoneProjectCreations.new,
);
