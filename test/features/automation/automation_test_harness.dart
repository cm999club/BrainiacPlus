import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/widgets/project_field.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Il banco comune dei test delle automazioni: un database in memoria al
/// posto di quello nella home, una coda di agenti senza lavoratore, un
/// orologio fermo e un cancello aperto.
///
/// Niente legge il disco vero: i progetti della plancia sono quelli che il
/// test passa (nessuno, di base), ogni cartella c'è tranne quelle sotto
/// [kMissingFolderRoot] (o in `missingFolders`), e la memoria degli agenti è
/// [FakeAgentMemory], senza file. Prima un test che apriva l'editor faceva
/// scandire `~/sviluppo` al vero `workspaceProjectsProvider`, e la memoria
/// cercava `.brainiac/knowledge_graph.json` nella cartella da cui girava
/// la suite.
///
/// Un test che sostituisce uno di questi provider con il suo, in `extra`,
/// vince: Riverpod 2 (2.6.1) non rifiuta un provider sostituito due volte
/// nello stesso ProviderScope, e tiene l'ultima sostituzione della lista,
/// sia quando lo scope nasce sia quando si ridisegna
/// (`ProviderContainer.updateOverrides`). Le sostituzioni del banco vengono
/// prima di `extra`. Lo prova `automation_test_harness_test.dart`.
///
/// Il database gira senza isolate: dentro `testWidgets` il tempo è finto, e
/// una lettura che passa da un altro isolate non arriverebbe mai. Così il
/// controller vero carica e scrive con un `pump`.
///
/// Uso:
/// ```dart
/// late AutomationTestBench bench;
/// setUp(() async => bench = await AutomationTestBench.open());
/// tearDown(() => bench.close());
///
/// testWidgets('…', (tester) async {
///   await bench.seed([automation('a1')]);
///   await tester.pumpWidget(bench.scope(child: MaterialApp(…)));
///   await tester.pumpAndSettle();
/// });
/// ```
class AutomationTestBench {
  final Database db;

  /// La parola che la coda finta rifiuta, come il controllo di sicurezza.
  final String? refuse;

  FakeAgentQueue? _queue;
  FakeAgentMemory? _memory;

  AutomationTestBench._(this.db, this.refuse);

  /// La coda dell'ultimo scope (o container) che l'ha letta.
  ///
  /// Nasce con lo scope e muore con lui: Riverpod chiude la coda quando lo
  /// scope se ne va, e una coda chiusa non si riusa. Così un test che
  /// disegna più volte (le PNG) ne ha una nuova a ogni giro.
  FakeAgentQueue get queue =>
      _queue ??
      (throw StateError(
        'La coda nasce quando lo scope la legge: chiedila dopo pumpWidget '
        'o dopo aver letto il controller.',
      ));

  /// La memoria degli agenti dell'ultimo scope (o container) che l'ha letta,
  /// come la [queue]: nasce quando qualcuno la legge (lo storico, o una riga
  /// il cui compito la coda non tiene più).
  FakeAgentMemory get memory =>
      _memory ??
      (throw StateError(
        'La memoria nasce quando lo scope la legge: chiedila dopo averla '
        'letta (o dopo aver letto knowledgeGraphProvider).',
      ));

  /// Martedì 3 novembre 2026, 07:00: prima delle 08:00 e delle 20:00, così
  /// «prossima oggi alle 08:00» si legge.
  static final now = DateTime(2026, 11, 3, 7);

  static Future<AutomationTestBench> open({String? refuse}) async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await AutomationRepository.createTables(db);
    AutomationRepository.useDatabase(db);
    return AutomationTestBench._(db, refuse);
  }

  /// La coda la chiude il ProviderScope (o il container) che l'ha letta.
  Future<void> close() => db.close();

  /// Scrive [automations] (e [logs]) sul database prima che il controller
  /// le legga.
  Future<void> seed(
    List<Automation> automations, {
    List<AutomationLog> logs = const [],
  }) async {
    for (final a in automations) {
      await AutomationRepository.insertAutomation(a);
    }
    for (final l in logs) {
      await AutomationRepository.insertLog(l);
    }
  }

  /// I provider che ogni test delle automazioni vuole fermi: un cancello
  /// aperto ([gate]), l'orologio a [at] (di base [now]) e, con [offDisk],
  /// niente disco vero: i progetti della plancia sono [projects], ogni
  /// cartella c'è tranne quelle in [missingFolders] o sotto
  /// [kMissingFolderRoot], la memoria degli agenti è una [FakeAgentMemory].
  ///
  /// [offDisk] falso lascia i provider veri del disco: solo per un test che
  /// prova proprio quella lettura.
  List<Override> overrides({
    AutomationGate gate = AutomationGate.open,
    DateTime? at,
    List<WorkspaceProject> projects = const [],
    Set<String> missingFolders = const {},
    bool offDisk = true,
  }) => [
    backgroundAgentQueueProvider.overrideWith(
      (ref) => _queue = FakeAgentQueue(refuse: refuse),
    ),
    automationGateProvider.overrideWithValue(gate),
    automationClockProvider.overrideWith(
      (ref) => AutomationClock(now: () => at ?? now, ticking: false),
    ),
    if (offDisk) ...[
      workspaceProjectsProvider.overrideWith((ref) async => projects),
      automationFolderExistsProvider.overrideWith(
        (ref, path) =>
            !missingFolders.contains(path) &&
            path != kMissingFolderRoot &&
            !path.startsWith('$kMissingFolderRoot/'),
      ),
      knowledgeGraphProvider.overrideWith((ref) => _memory = FakeAgentMemory()),
    ],
  ];

  /// [child] dentro un ProviderScope con [overrides], e dopo quelle del
  /// banco le [extra] del test, che vincono.
  Widget scope({
    required Widget child,
    AutomationGate gate = AutomationGate.open,
    DateTime? at,
    List<WorkspaceProject> projects = const [],
    Set<String> missingFolders = const {},
    bool offDisk = true,
    List<Override> extra = const [],
  }) => ProviderScope(
    overrides: [
      ...overrides(
        gate: gate,
        at: at,
        projects: projects,
        missingFolders: missingFolders,
        offDisk: offDisk,
      ),
      ...extra,
    ],
    child: child,
  );
}

/// La cartella che sul banco non c'è, con tutto quello che sta sotto: un
/// test che vuole un progetto sparito lo mette qui («/non/esiste/vecchio»),
/// le altre cartelle ci sono tutte.
const kMissingFolderRoot = '/non/esiste';

/// Ogni bersaglio ha un nome che Orca sente su Linux:
/// `expectLater(tester, meetsGuideline(linuxNamedTargetGuideline))`.
///
/// Su Linux il motore dà ad ATK come nome solo l'etichetta del nodo
/// (`fl_view_accessible.cc`); il valore conta solo per i campi di testo
/// (`fl_accessible_text_field.cc`: per gli altri nodi
/// `fl_accessible_node_set_value` non fa niente), e il suggerimento non ci
/// arriva mai. `labeledTapTargetGuideline` di flutter_test invece si
/// accontenta del suggerimento: un pulsante a icona col nome solo lì passava
/// la prova, e Orca diceva «pulsante» e basta. È già successo nell'area (il
/// ⋯ delle righe, la ✕ di «Chiudi»), e ogni volta si è aggiustato a mano.
///
/// Non va un nodo che si tocca (tocco o pressione lunga), non fuso nel
/// genitore, visibile e non nascosto, con l'etichetta vuota: il suo valore,
/// se ne ha uno, non diventa un nome. I campi di testo si saltano: il nome
/// lo portano loro.
const AccessibilityGuideline linuxNamedTargetGuideline =
    LinuxNamedTargetGuideline();

/// [linuxNamedTargetGuideline], con le eccezioni che si sanno.
class LinuxNamedTargetGuideline extends AccessibilityGuideline {
  /// [knownOutside]: i bersagli senza nome che vengono da fuori dall'area e
  /// che si sanno, per il loro suggerimento, col perché restano. Non fanno
  /// fallire; chi li mette controlla anche che ci siano ancora, perché
  /// l'eccezione si tolga quando li sistemano.
  const LinuxNamedTargetGuideline({this.knownOutside = const {}});

  final Map<String, String> knownOutside;

  @override
  String get description =>
      'Su Linux ogni bersaglio ha un nome che Orca sente: un\'etichetta, '
      'mai il solo suggerimento';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) {
    var result = const Evaluation.pass();
    for (final view in tester.binding.renderViews) {
      final root = view.owner?.semanticsOwner?.rootSemanticsNode;
      if (root != null) result += _visit(root);
    }
    return result;
  }

  Evaluation _visit(SemanticsNode node) {
    var result = const Evaluation.pass();
    node.visitChildren((child) {
      result += _visit(child);
      return true;
    });
    if (node.isMergedIntoParent ||
        node.isInvisible ||
        node.flagsCollection.isHidden ||
        node.flagsCollection.isTextField) {
      return result;
    }
    final data = node.getSemanticsData();
    if (!data.hasAction(SemanticsAction.tap) &&
        !data.hasAction(SemanticsAction.longPress)) {
      return result;
    }
    if (data.label.trim().isNotEmpty) return result;
    if (knownOutside.containsKey(data.tooltip)) return result;
    // Quello che il nodo dice e Orca su Linux non sente: aiuta a trovarlo.
    final unheard = [
      if (data.tooltip.isNotEmpty) 'il suggerimento «${data.tooltip}»',
      if (data.value.isNotEmpty) 'il valore «${data.value}»',
      if (data.hint.isNotEmpty) 'l\'aiuto «${data.hint}»',
    ];
    return result +
        Evaluation.fail(
          'un bersaglio senza nome per Orca su Linux (nodo ${node.id}, '
          '${node.rect}): l\'etichetta è vuota'
          '${unheard.isEmpty ? '' : ', e non sente ${unheard.join(' né ')}'}.',
        );
  }
}

/// La memoria degli agenti senza file: ci sono i compiti che il test
/// registra con [remember], come la coda li registra quando finiscono.
class FakeAgentMemory extends KnowledgeGraphController {
  FakeAgentMemory() : super();

  /// Registra il compito [taskId] con le proprietà [props] (`outcome`,
  /// `summary`, `durationMs`, `stopCode`…). Il grafo è nuovo a ogni
  /// registrazione, come nella memoria vera, che si ricopia intera.
  void remember(String taskId, Map<String, String> props) {
    state = KnowledgeGraph.fromJson(state.toJson())
      ..upsertNode(
        GraphNode(id: taskId, type: NodeType.task, label: taskId, props: props),
      );
  }
}

/// Un'automazione di prova: ogni mattina alle 08:00, con un'istruzione.
Automation automation(
  String id, {
  String name = 'Controllo mattutino',
  String? prompt = 'guarda i progetti e dimmi quali hanno test rossi',
  String? cron = '0 8 * * *',
  bool active = true,
  String? projectPath,
  AutomationCategory category = AutomationCategory.custom,
}) => Automation(
  id: id,
  name: name,
  description: '',
  category: category,
  service: ServiceProvider.custom,
  preferredMode: AutomationMode.hybrid,
  triggerType: cron == null ? TriggerType.manual : TriggerType.scheduled,
  status: !active
      ? AutomationStatus.paused
      : cron == null
      ? AutomationStatus.idle
      : AutomationStatus.scheduled,
  isActive: active,
  config: {'prompt': ?prompt, 'projectPath': ?projectPath},
  cronSchedule: cron,
  createdAt: DateTime(2026, 11, 1),
  updatedAt: DateTime(2026, 11, 1),
);

/// Un'esecuzione di prova di [automationId] alle [hour] del 3 novembre:
/// consegnata a [taskId], o fallita con [error].
AutomationLog runLog(
  String automationId, {
  int hour = 3,
  String? taskId,
  String? error,
}) => AutomationLog(
  id: '$automationId-$hour',
  automationId: automationId,
  executionMode: AutomationMode.hybrid,
  status: taskId == null ? AutomationStatus.failed : AutomationStatus.completed,
  startTime: DateTime(2026, 11, 3, hour),
  endTime: DateTime(2026, 11, 3, hour),
  errorMessage: taskId == null ? (error ?? 'Non è partita.') : null,
  result: taskId == null ? null : {'agentTaskId': taskId},
);

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

Future<AgentRunResult> _neverRuns(
  BackgroundTask task, {
  required void Function(AgentStep step) onStep,
  required bool Function() shouldContinue,
  required CancellationSignal signal,
  required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
}) => Completer<AgentRunResult>().future;

/// Una coda senza lavoratore: `enqueue` mette il compito in coda e basta, e
/// il test ne decide lo stato. [refuse] fa da controllo di sicurezza: un
/// prompt che lo contiene nasce fallito, senza partire, come nella coda
/// vera.
class FakeAgentQueue extends BackgroundAgentQueue {
  FakeAgentQueue({this.refuse}) : super(run: _neverRuns, store: _MemStore());

  final String? refuse;
  var _n = 0;

  @override
  String enqueue(
    String prompt, {
    String? projectPath,
    bool planMode = false,
    List<String> requiredQa = const [],
    AgentRef? agent,
    TaskOrigin origin = TaskOrigin.person,
    String? words,
    String? chatSession,
    WorkKit? kit,
  }) {
    final id = 'bgtask:${++_n}';
    final refused = refuse != null && prompt.contains(refuse!);
    state = state.copyWith(
      tasks: [
        ...state.tasks,
        BackgroundTask(
          id: id,
          prompt: prompt,
          projectPath: projectPath,
          planMode: planMode,
          origin: origin,
          kit: kit,
          status: refused ? TaskStatus.failed : TaskStatus.queued,
          createdAt: AutomationTestBench.now,
          error: refused ? 'comando distruttivo' : null,
        ),
      ],
    );
    return id;
  }

  /// I compiti della coda, al posto di quelli che ci sono.
  void put(List<BackgroundTask> tasks) => state = state.copyWith(tasks: tasks);

  /// Il compito [id] passa a [status] (e parte, se non è più in coda).
  void setStatus(String id, TaskStatus status, {String? error}) =>
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            t.id == id
                ? t.copyWith(
                    status: status,
                    error: error,
                    startedAt: status == TaskStatus.queued
                        ? null
                        : (t.startedAt ?? AutomationTestBench.now),
                  )
                : t,
        ],
      );
}
