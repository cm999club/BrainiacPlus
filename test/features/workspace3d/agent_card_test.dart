import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_answers_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction_draft.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_agents_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/voice/voice_choice_target.dart';
import 'package:brainiac_plus/features/voice/voice_router.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

const rete7 = '/ws/rete7';

AgentRef sub(String id) =>
    AgentRef(kind: AgentRefKind.project, projectPath: rete7, agentId: id);

const gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Scrive le regole del gioco',
  folders: ['lib/game'],
  tools: {ToolType.readFile, ToolType.editFile},
  model: 'qwen3.8-27b',
);
const rotto = ProjectAgent(
  id: 'rotto',
  name: '',
  readable: false,
  problems: ['intestazione non leggibile'],
);

const brainiac = '/ws/brainiac';

final listings = {
  rete7: ProjectAgentListing(
    projectExists: true,
    agents: const [gameplay, rotto],
  ),
  brainiac: ProjectAgentListing(projectExists: true),
};

const stationPos = Vec3(0, 0.9, 2.5);

SceneEntity stationOf(String id, AgentRef ref, {Vec3 pos = stationPos}) =>
    SceneEntity(
      id: id,
      name: id,
      components: [
        Placement(pos: pos),
        Workstation(agent: ref, body: BodySpec.forAgent(ref)),
      ],
    );

WorkspaceLoad roomWith(List<SceneEntity> entities) {
  var state = WorkspaceState.empty;
  for (final e in entities) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

/// Un punto di ripristino finto: dice quanti file rimette e conta i
/// ripristini, senza toccare il disco. Con [failAfter], dopo quei file il
/// ripristino si rompe com'è fatto quello vero: quello che ha fatto è
/// fatto, e lancia.
class _FakeCheckpoint extends FileCheckpoint {
  _FakeCheckpoint({
    this.files = const ['/ws/rete7/lib/a.dart', '/ws/rete7/lib/b.dart'],
    this.failAfter,
  }) : super(id: 'c1', store: Directory.systemTemp);

  final List<String> files;
  final int? failAfter;

  int restored = 0;

  @override
  int get length => files.length;

  @override
  List<String> get paths => files;

  @override
  Future<List<String>> restore({void Function(String path)? onRestored}) async {
    restored++;
    final done = <String>[];
    for (final (i, path) in files.indexed) {
      if (i == failAfter) {
        throw FileSystemException(
          'Cannot copy file',
          path,
          const OSError('Permission denied', 13),
        );
      }
      done.add(path);
      onRestored?.call(path);
    }
    return done;
  }
}

Future<AgentRunResult> _done(
  BackgroundTask task, {
  required void Function(AgentStep step) onStep,
  required bool Function() shouldContinue,
  required CancellationSignal signal,
  required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
}) async => const AgentRunResult(steps: [], completed: true, iterations: 0);

void main() {
  late ShellHandle shell;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) {},
      goHome: () {},
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  Future<(ProviderContainer, BackgroundAgentQueue)> pumpRoom(
    WidgetTester tester, {
    List<SceneEntity>? entities,
    BackgroundAgentQueue Function()? queue,
    List<AgentRunInfo> runs = const [],
    List<Override> extra = const [],
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final q = (queue ?? () => memAgentQueue(run: _done))();
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(const ExtendedAppSettings(powerSaveEnabled: true)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(
            roomWith(entities ?? [stationOf('postazione', sub('gameplay'))]),
          ),
        ),
        workspaceRandomProvider.overrideWithValue(math.Random(7)),
        projectAgentsProvider.overrideWith(
          (ref, path) async =>
              listings[path] ?? ProjectAgentListing(projectExists: false),
        ),
        backgroundAgentQueueProvider.overrideWith((ref) => q),
        agentRunsProvider.overrideWithValue(runs),
        // In memoria: il tetto del curriculum e il dettaglio di una run
        // lo leggono, mai dal file della macchina.
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Workspace3dScreen()),
      ),
    );
    await agentQueueRestored(q);
    await settle(tester);
    return (container, q);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
    await tester.pumpAndSettle();
  }

  String status(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
      .data!;

  String presence(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.card.presence')),
          matching: find.byType(Text),
        ),
      )
      .data!;

  Future<void> tapStation(WidgetTester tester, [Vec3 at = stationPos]) async {
    final room = tester.getRect(find.byKey(const ValueKey('workspace3d.far')));
    final s = OrbitCamera.home.project(at, room.width, room.height)!;
    await tester.tapAt(room.topLeft + Offset(s.x, s.y));
    await settle(tester);
    await tester.pumpAndSettle();
  }

  /// Lascia passare gli annunci raccolti (e il loro intervallo).
  Future<void> letAnnouncementsGo(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  }

  testWidgets('toccare la postazione apre la Scheda, non la barra; Esc la '
      'chiude; i dati sono quelli del file, in sola lettura', (tester) async {
    await pumpRoom(tester);
    await tapStation(tester);

    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
    expect(
      find.text('Ruolo: Scrive le regole del gioco', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Cartelle: lib/game', findRichText: true), findsOneWidget);
    expect(
      // I nomi del file e del pannello, mai quelli del codice.
      find.text('Strumenti: edit_file, read_file', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Modello: qwen3.8-27b', findRichText: true),
      findsOneWidget,
    );
    expect(presence(tester), 'Pronto per un compito');
    // Nessun campo per scrivere nel file: si apre il pannello vero.
    expect(
      find.byKey(const ValueKey('workspace3d.card.editAgents')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
  });

  testWidgets('la riga «Modello» della Scheda porta il logo del modello', (
    tester,
  ) async {
    await pumpRoom(tester);
    await tapStation(tester);
    final card = find.byKey(const ValueKey('workspace3d.card'));
    expect(
      find.descendant(
        of: card,
        matching: findModelLogo(ModelMaker.qwen, size: 14),
      ),
      findsOneWidget,
    );
    // The line itself reads as before.
    expect(
      find.text('Modello: qwen3.8-27b', findRichText: true),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
  });

  testWidgets('targhetta e striscia «Ufficio»: nome e stato per Orca, e '
      'aprono la Scheda', (tester) async {
    await pumpRoom(tester);
    final handle = tester.ensureSemantics();

    final tag = find.byKey(const ValueKey('workspace3d.tag.postazione'));
    expect(tag, findsOneWidget);
    expect(tester.getSemantics(tag).label, 'Gameplay, Pronto per un compito');
    // La parola corta sulla targhetta e sul gettone, col cerchio vuoto.
    expect(find.text('Pronto'), findsNWidgets(2));
    expect(
      find.descendant(of: tag, matching: find.byIcon(AppIcons.officeFree)),
      findsOneWidget,
    );
    final chip = find.byKey(const ValueKey('workspace3d.office.postazione'));
    expect(chip, findsOneWidget);
    expect(
      find.bySemanticsLabel('Gameplay, Pronto per un compito'),
      findsNWidgets(2),
    );

    await tapKey(tester, 'workspace3d.office.postazione');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    await tapKey(tester, 'workspace3d.card.close');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);

    await tester.tap(tag);
    await settle(tester);
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('con la Scheda aperta, una casella dell\'Elenco chiude la '
      'Scheda ma il focus resta nell\'Elenco', (tester) async {
    await pumpRoom(
      tester,
      entities: [
        stationOf('postazione', sub('gameplay')),
        SceneEntity(
          id: 'cubo',
          name: 'Cubo',
          components: const [
            Placement(pos: Vec3(3.75, 0.25, 2.5)),
            Shape(),
          ],
        ),
      ],
    );
    // La Scheda aperta dal suo gettone, col focus lì: chiusa, ci torna.
    final chip = find.byKey(const ValueKey('workspace3d.office.postazione'));
    Focus.of(tester.element(chip)).requestFocus();
    await tester.pump();
    await tapKey(tester, 'workspace3d.office.postazione');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);

    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.add.cubo');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
    final focused = FocusManager.instance.primaryFocus!.context!;
    var inDialog = false;
    focused.visitAncestorElements((e) {
      if (e.widget.key == const ValueKey('workspace3d.panel')) {
        inDialog = true;
        return false;
      }
      return true;
    });
    expect(inDialog, isTrue, reason: '$focused');
  });

  testWidgets('scorrendo la Scheda in fondo, nome e ✕ restano in cima e '
      'interi', (tester) async {
    await pumpRoom(tester);
    await tapKey(tester, 'workspace3d.office.postazione');
    final card = find.byKey(const ValueKey('workspace3d.card'));
    final top = tester.getRect(card).top;

    final close = find.byKey(const ValueKey('workspace3d.card.close'));
    final before = tester.getRect(close);
    await tester.drag(
      find
          .descendant(of: card, matching: find.byType(SingleChildScrollView))
          .first,
      const Offset(0, -2000),
    );
    await settle(tester);

    final after = tester.getRect(close);
    expect(after, before);
    expect(after.top, greaterThanOrEqualTo(top));
    await tapKey(tester, 'workspace3d.card.close');
    expect(card, findsNothing);
  });

  testWidgets('«Affida» spento dice a Orca perché, sul suo nodo', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpRoom(tester);
    await tapStation(tester);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('workspace3d.card.give')))
          .tooltip,
      'Scrivi il compito per affidarlo',
    );
    handle.dispose();
  });

  testWidgets('C su una postazione è un no, col segno dell\'avviso, non un '
      'fatto', (tester) async {
    await pumpRoom(tester);
    await tapStation(tester);
    await tapKey(tester, 'workspace3d.card.move');
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(
      status(tester),
      'Il colore di una postazione si sceglie da «Corpo…».',
    );
    final line = find.byKey(const ValueKey('workspace3d.status.line'));
    expect(
      find.descendant(of: line, matching: find.byIcon(AppIcons.warning)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.byIcon(AppIcons.check)),
      findsNothing,
    );
  });

  testWidgets('un problema sullo schermo non lo copre un agente che cambia '
      'stato: l\'annuncio va solo a Orca, il problema resta', (tester) async {
    final semantics = tester.ensureSemantics();
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map;
        if (m['type'] == 'announce') {
          said.add((m['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    final hold = Completer<AgentRunResult>();
    final (_, queue) = await pumpRoom(
      tester,
      entities: [
        stationOf('postazione', sub('gameplay')),
        SceneEntity(
          id: 'muro',
          name: 'Muro',
          components: const [
            Placement(pos: Vec3(3.75, 0.25, 2.5)),
            Shape(),
          ],
        ),
      ],
      queue: () => memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => hold.future,
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.muro');
    await tapKey(tester, 'workspace3d.edit.right');
    expect(status(tester), contains('esce dalla stanza'));

    queue.enqueue('Prova', planMode: true, agent: sub('gameplay'));
    await settle(tester);
    await letAnnouncementsGo(tester);
    expect(said, contains('«Gameplay» è al lavoro.'));
    expect(status(tester), contains('esce dalla stanza'));
    // E non sparisce da solo.
    await tester.pump(const Duration(seconds: 10));
    expect(status(tester), contains('esce dalla stanza'));

    hold.complete(
      const AgentRunResult(steps: [], completed: true, iterations: 1),
    );
    await settle(tester);
    await letAnnouncementsGo(tester);
    semantics.dispose();
  });

  testWidgets('«Affida»: «Indaga e proponi» è il predefinito; il compito '
      'entra in coda con l\'agente; gli annunci dicono partito e finito', (
    tester,
  ) async {
    final hold = Completer<AgentRunResult>();
    final (_, queue) = await pumpRoom(
      tester,
      queue: () => memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => hold.future,
      ),
    );
    await tapStation(tester);

    final give = find.byKey(const ValueKey('workspace3d.card.give'));
    expect(tester.widget<ButtonStyleButton>(give).onPressed, isNull);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.card.mode.plan')),
          )
          .selected,
      isTrue,
    );
    expect(
      find.text(
        'Lavora da solo in coda: decide da sé o si ferma con «Serve te».',
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.prompt')),
      'Aggiungi il salto doppio',
    );
    await settle(tester);
    // La Scheda finisce sopra la striscia: il pulsante può stare sotto lo
    // scorrimento.
    await tester.ensureVisible(give);
    await tester.pumpAndSettle();
    // Subito dopo il clic, prima che arrivi l'annuncio del passaggio.
    await tester.tap(give);
    await tester.pump();
    expect(status(tester), contains('Affidato a «Gameplay»'));

    final task = queue.state.tasks.single;
    expect(task.prompt, 'Aggiungi il salto doppio');
    expect(task.agent, sub('gameplay'));
    expect(task.projectPath, rete7);
    expect(task.planMode, isTrue);

    await letAnnouncementsGo(tester);
    expect(presence(tester), startsWith('Al lavoro'));
    expect(status(tester), '«Gameplay» è al lavoro.');
    expect(
      find.byKey(const ValueKey('workspace3d.card.cancel')),
      findsOneWidget,
    );
    expect(find.text('Aggiungi il salto doppio'), findsWidgets);

    hold.complete(
      const AgentRunResult(steps: [], completed: true, iterations: 1),
    );
    await settle(tester);
    await letAnnouncementsGo(tester);
    expect(presence(tester), 'Finito');
    expect(status(tester), '«Gameplay» ha finito.');
    expect(find.byKey(const ValueKey('workspace3d.card.retry')), findsOne);

    // «Esegui» è una scelta esplicita.
    await tapKey(tester, 'workspace3d.card.mode.run');
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.prompt')),
      'Ora fallo',
    );
    await settle(tester);
    await tapKey(tester, 'workspace3d.card.give');
    expect(queue.state.tasks.last.planMode, isFalse);
    expect(queue.state.tasks.last.agent, sub('gameplay'));
    await letAnnouncementsGo(tester);
  });

  testWidgets('«Serve te»: la domanda, poi «Rispondi e riprendi» col clic '
      'porta la risposta al giro ripreso', (tester) async {
    final notes = <String?>[];
    late BackgroundAgentQueue q;
    var round = 0;
    await pumpRoom(
      tester,
      queue: () => q = memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              notes.add(q.takeResumeNote(task.id));
              if (round++ == 0) {
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              }
              return const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 1,
              );
            },
      ),
    );
    await tapStation(tester);
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.prompt')),
      'Fisica',
    );
    await settle(tester);
    await tapKey(tester, 'workspace3d.card.give');
    await letAnnouncementsGo(tester);

    expect(presence(tester), 'Serve te · Mi serve: quale motore fisico?');
    expect(
      find.text('⏸ Mi fermo. Mi serve: quale motore fisico?'),
      findsOneWidget,
    );
    final resume = find.byKey(const ValueKey('workspace3d.card.resume'));
    expect(tester.widget<ButtonStyleButton>(resume).onPressed, isNull);
    expect(find.text('Ricomincia'), findsOneWidget);
    // Senza domande strutturate: il campo libero di sempre.
    expect(
      find.byKey(const ValueKey('workspace3d.card.questions')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.answer')),
      'Box2D',
    );
    await settle(tester);
    await tapKey(tester, 'workspace3d.card.resume');
    await letAnnouncementsGo(tester);

    expect(notes, [null, 'Risposta della persona: Box2D']);
    expect(q.state.tasks.single.status, TaskStatus.completed);
    expect(q.state.tasks.single.agent, sub('gameplay'));
    expect(presence(tester), 'Finito');
  });

  testWidgets('a 1000 × 700, con «Serve te», in fondo e in vista ci sono la '
      'domanda, la risposta e «Rispondi e riprendi»; la domanda una volta '
      'sola', (tester) async {
    await pumpRoom(
      tester,
      size: const Size(1000, 700),
      queue: () => memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async => const AgentRunResult(
              steps: [],
              completed: false,
              iterations: 1,
              askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
              resume: SuspendedRun(
                conversation: [AgentTurn('system', 's')],
                request: 0,
              ),
            ),
      ),
    );
    await tapStation(tester);
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.prompt')),
      'Fisica',
    );
    await settle(tester);
    await tapKey(tester, 'workspace3d.card.give');
    await letAnnouncementsGo(tester);
    // Riaperta da capo, come chi torna alla postazione.
    await tapKey(tester, 'workspace3d.card.close');
    await tapStation(tester);

    final card = tester.getRect(find.byKey(const ValueKey('workspace3d.card')));
    final screen = Offset.zero & tester.view.physicalSize;
    for (final key in [
      'workspace3d.card.question',
      'workspace3d.card.answer',
      'workspace3d.card.resume',
    ]) {
      final r = tester.getRect(find.byKey(ValueKey(key)));
      expect(card.contains(r.topLeft), isTrue, reason: '$key $r in $card');
      expect(
        card.contains(r.bottomRight - const Offset(1, 1)),
        isTrue,
        reason: '$key $r in $card',
      );
      expect(screen.contains(r.bottomRight), isTrue, reason: key);
      // Davvero toccabile: niente sopra.
      expect(
        tester
            .hitTestOnBinding(r.center)
            .path
            .any(
              (e) =>
                  e.target is RenderObject &&
                  (e.target as RenderObject).debugCreator.toString().contains(
                    key,
                  ),
            ),
        isTrue,
        reason: key,
      );
    }
    // La domanda, intera, una volta; lo stato dice solo «Serve te».
    expect(find.text('⏸ Mi fermo. Mi serve: quale motore fisico?'), findsOne);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.card.task.state')),
        matching: find.textContaining('quale motore', findRichText: true),
      ),
      findsNothing,
    );
    // Il campo di un compito nuovo c'è ancora, nello scorrimento.
    expect(find.byKey(const ValueKey('workspace3d.card.prompt')), findsOne);
  });

  testWidgets('dall\'Elenco toccare l\'agente apre la Scheda; «Sposta» '
      'entra nella modifica', (tester) async {
    await pumpRoom(tester);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.postazione');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);

    await tapKey(tester, 'workspace3d.card.move');
    expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    expect(status(tester), contains('Sposta «Gameplay»'));

    // Scelta, toccarla non riapre la Scheda: si può trascinare.
    await tapStation(tester);
    expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
  });

  testWidgets('«Modifica nei Sottoagenti» apre il pannello vero', (
    tester,
  ) async {
    await pumpRoom(tester);
    await tapStation(tester);
    await tapKey(tester, 'workspace3d.card.editAgents');
    expect(find.byType(ProjectAgentsPanel), findsOneWidget);
    // Nel guscio della stanza: il titolo è del dialogo, non c'è una
    // seconda testata; la spiegazione parte dal rientro del titolo; le
    // parole piccole sono bianche e leggibili; «Nuovo sottoagente» sta
    // sotto il filo, come le azioni dei dialoghi.
    expect(find.text('Sottoagenti del progetto'), findsNothing);
    final title = tester.getRect(find.text('Sottoagenti di «rete7»'));
    final hint = tester.getRect(find.byKey(const ValueKey('agents.hint')));
    expect(hint.left + 20, closeTo(title.left, 1));
    final hintText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('agents.hint')),
        matching: find.byType(Text),
      ),
    );
    expect(hintText.style!.fontSize, greaterThanOrEqualTo(13));
    expect(hintText.style!.color!.a, greaterThanOrEqualTo(0.55));
    final empty = tester.widget<Text>(
      find.byKey(const ValueKey('agents.empty')),
    );
    expect(empty.style!.color!.r, closeTo(1, 0.01));
    expect(empty.style!.color!.a, greaterThanOrEqualTo(0.55));
    final rule = tester.getRect(
      find
          .descendant(
            of: find.byType(ProjectAgentsPanel),
            matching: find.byType(Divider),
          )
          .last,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('agents.new'))).top,
      greaterThan(rule.bottom),
    );
    await tapKey(tester, 'workspace3d.card.agents.close');
    expect(find.byType(ProjectAgentsPanel), findsNothing);
  });

  testWidgets('un agente che non si legge: il perché, e niente «Affida»', (
    tester,
  ) async {
    await pumpRoom(tester, entities: [stationOf('postazione', sub('rotto'))]);
    await tapStation(tester);
    expect(presence(tester), 'Il file non si legge');
    expect(find.text('intestazione non leggibile'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.card.give')), findsNothing);
  });

  testWidgets('le ultime run sono le sue, al massimo cinque', (tester) async {
    await pumpRoom(
      tester,
      runs: [
        for (var i = 0; i < 7; i++)
          AgentRunInfo(
            nodeId: 'r$i',
            prompt: 'run $i',
            outcome: 'completed',
            agent: 'project:gameplay',
            project: rete7,
            startedAt: kBoardNow,
          ),
        const AgentRunInfo(
          nodeId: 'altro',
          prompt: 'di un altro',
          agent: 'project:level',
          project: rete7,
        ),
      ],
    );
    await tapStation(tester);
    for (var i = 0; i < 5; i++) {
      expect(find.byKey(ValueKey('workspace3d.card.run.r$i')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('workspace3d.card.run.r5')), findsNothing);
    expect(find.text('di un altro'), findsNothing);
    // La parola della stanza, non «run».
    expect(find.text('ULTIMI LAVORI'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.card.allRuns')),
        matching: find.text('Tutti i lavori'),
      ),
      findsOneWidget,
    );
    expect(find.text('ULTIME RUN'), findsNothing);
    expect(find.text('Tutte le run'), findsNothing);
  });

  testWidgets('il curriculum: esiti in parole con «su N», e ogni run si '
      'apre nel dettaglio', (tester) async {
    AgentRunInfo mine(String id, String outcome, {int? durationMs}) =>
        AgentRunInfo(
          nodeId: id,
          prompt: 'compito $id',
          outcome: outcome,
          agent: 'project:gameplay',
          project: rete7,
          startedAt: kBoardNow,
          durationMs: durationMs,
        );
    await pumpRoom(
      tester,
      runs: [
        mine('c1', 'completed', durationMs: 60000),
        mine('c2', 'completed', durationMs: 120000),
        mine('c3', 'completed', durationMs: 240000),
        mine('s1', 'stopped', durationMs: 180000),
        mine('f1', 'failed'),
        // Il contenitore di una squadra non è una sua run.
        const AgentRunInfo(
          nodeId: 'squadra',
          prompt: 'la squadra',
          outcome: 'completed',
          agent: 'project:gameplay',
          project: rete7,
          subtasks: 2,
        ),
      ],
    );
    await tapStation(tester);

    final curriculum = find.byKey(
      const ValueKey('workspace3d.card.curriculum'),
    );
    await tester.ensureVisible(curriculum);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: curriculum,
        matching: find.text('5 run: 3 completate · 1 fermata · 1 fallita'),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Tempo (orologio, attese comprese): mediana 3 min su 4'),
      findsOneWidget,
    );
    // L'esito inglese del registro non arriva mai alla Scheda.
    expect(find.textContaining('completed'), findsNothing);
    expect(find.textContaining('stopped'), findsNothing);
    expect(
      find.textContaining('compito f1 — fallita (prima dei verdetti)'),
      findsOneWidget,
    );
    expect(find.text('la squadra'), findsNothing);

    // Un bottone vero per Orca, che apre il dettaglio della run.
    final handle = tester.ensureSemantics();
    final row = find.byKey(const ValueKey('workspace3d.card.run.f1'));
    expect(tester.getSemantics(row), isSemantics(isButton: true));
    await tapKey(tester, 'workspace3d.card.run.f1');
    expect(
      find.text('Questa esecuzione non è più in memoria.'),
      findsOneWidget,
    );
    // Vestito per la stanza: il fondo dei pannelli e una ✕ che lo chiude.
    final sheet = tester.widget<Container>(
      find.byKey(const ValueKey('runs.detail.sheet')),
    );
    expect((sheet.decoration! as BoxDecoration).color, HudTheme.panel);
    await tapKey(tester, 'runs.detail.close');
    expect(find.text('Questa esecuzione non è più in memoria.'), findsNothing);
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    handle.dispose();
  });

  OrbitCamera roomCamera(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((c) => c.painter)
      .whereType<RoomPainter>()
      .single
      .camera;

  testWidgets('toccare, trascinare o girare la rotella sulla Scheda non '
      'arriva alla stanza sotto', (tester) async {
    await pumpRoom(tester);
    await tapStation(tester);
    final card = find.byKey(const ValueKey('workspace3d.card'));
    expect(card, findsOneWidget);
    final before = roomCamera(tester);

    // Una riga in sola lettura: prima il tocco andava alla stanza vuota
    // dietro, e la Scheda si chiudeva.
    await tester.tap(find.byKey(const ValueKey('workspace3d.card.role')));
    await settle(tester);
    expect(card, findsOneWidget);

    // La rotella sopra la Scheda non avvicina la stanza.
    final centre = tester.getCenter(card);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(centre));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await settle(tester);
    expect(roomCamera(tester), before);

    // Un trascinamento dentro la Scheda non la fa girare.
    await tester.dragFrom(
      tester.getTopLeft(card) + const Offset(40, 140),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(roomCamera(tester), before);
    expect(card, findsOneWidget);

    // La striscia «Ufficio» nemmeno: fuori dai gettoni, niente stanza.
    final chip = find.byKey(const ValueKey('workspace3d.office.postazione'));
    final beside = tester.getTopLeft(chip) - const Offset(30, -8);
    await tester.tapAt(beside);
    await settle(tester);
    expect(card, findsOneWidget);
    await tester.sendEventToBinding(mouse.hover(beside));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await tester.dragFrom(
      beside,
      const Offset(80, -20),
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(roomCamera(tester), before);
    expect(card, findsOneWidget);
  });

  testWidgets('da tastiera: Invio sul gettone apre la Scheda, che si prende '
      'il fuoco e lo dice; Esc la chiude e il fuoco torna al gettone', (
    tester,
  ) async {
    await pumpRoom(tester);
    final chip = find.byKey(const ValueKey('workspace3d.office.postazione'));
    Focus.of(
      tester.element(
        find.descendant(of: chip, matching: find.byType(Text)).first,
      ),
    ).requestFocus();
    await tester.pump();
    final chipFocus = FocusManager.instance.primaryFocus;
    expect(chipFocus?.context, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('workspace3d.card'));
    expect(card, findsOneWidget);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(of: find.byWidget(focused.widget), matching: card),
      findsOneWidget,
      reason: 'il fuoco è sulla Scheda',
    );
    expect(status(tester), 'Scheda di «Gameplay» aperta: Esc la chiude.');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(card, findsNothing);
    expect(FocusManager.instance.primaryFocus, chipFocus);
  });

  testWidgets('il gettone della striscia è un bottone vero per Orca: '
      'raggiungibile, abilitato, col suo nome', (tester) async {
    await pumpRoom(tester);
    final handle = tester.ensureSemantics();
    final node = tester.getSemantics(
      find.byKey(const ValueKey('workspace3d.office.postazione')),
    );
    expect(
      node,
      matchesSemantics(
        label: 'Gameplay, Pronto per un compito',
        isButton: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('una seconda postazione per lo stesso agente, che la stanza '
      'scarta, non entra nell\'Ufficio: mai due «Al lavoro»', (tester) async {
    final (container, _) = await pumpRoom(
      tester,
      entities: [
        stationOf('postazione', sub('gameplay')),
        stationOf('copia', sub('gameplay'), pos: const Vec3(2.5, 0.9, 0)),
      ],
    );
    expect(
      container.read(workspaceSceneProvider).scene.entities.keys,
      containsAll(['postazione', 'copia']),
    );
    // Il validatore ne tiene una sola: l'altra è un avviso, non un corpo.
    final drawn = container
        .read(workspaceSceneProvider)
        .drawable
        .map((e) => e.id)
        .where((id) => id == 'postazione' || id == 'copia')
        .single;
    final dropped = drawn == 'postazione' ? 'copia' : 'postazione';
    expect(find.byKey(ValueKey('workspace3d.office.$drawn')), findsOneWidget);
    expect(find.byKey(ValueKey('workspace3d.office.$dropped')), findsNothing);
    expect(find.byKey(ValueKey('workspace3d.tag.$dropped')), findsNothing);
    // Il nome sulla targhetta e sul gettone, uno per ciascuno.
    expect(find.text('Gameplay'), findsNWidgets(2));
  });

  group('la Scheda coperta', () {
    testWidgets('un dialogo della Scheda sopra: la dettatura non va nel '
        'campo nascosto e non ruba il fuoco; chiuso, la Scheda la riprende', (
      tester,
    ) async {
      final (container, _) = await pumpRoom(tester);
      await tapStation(tester);
      final mine = container.read(voiceTextSinkProvider);
      expect(mine, isNotNull);

      await tapKey(tester, 'workspace3d.card.editAgents');
      expect(find.byType(ProjectAgentsPanel), findsOneWidget);
      await tester.pumpAndSettle();
      expect(container.read(voiceTextSinkProvider), isNull);
      // Chi la chiama lo stesso (una parola arrivata prima) non scrive.
      mine!('scrivi i test');
      await settle(tester);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('workspace3d.card.prompt')),
            )
            .controller!
            .text,
        isEmpty,
      );

      await tapKey(tester, 'workspace3d.card.agents.close');
      await tester.pumpAndSettle();
      expect(container.read(voiceTextSinkProvider), same(mine));
    });

    testWidgets('«Rimetti i file» confermato ripristina anche se la '
        'Scheda se n\'è andata mentre il dialogo era aperto', (tester) async {
      final checkpoint = _FakeCheckpoint();
      final (container, queue) = await pumpRoom(
        tester,
        extra: [
          backgroundUndoProvider.overrideWith((ref, id) async => checkpoint),
        ],
      );
      queue.enqueue('Rifai il menu', planMode: false, agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks.single.status, TaskStatus.completed);
      await tapStation(tester);
      await tapKey(tester, 'workspace3d.card.undo');
      expect(find.text('Rimettere i file com\'erano?'), findsOneWidget);

      // La postazione tolta da un'altra parte: la Scheda si chiude sotto il
      // dialogo.
      await container
          .read(workspaceSceneProvider.notifier)
          .editEntity('postazione', (e) => RemoveEntity(e.id));
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey('workspace3d.card.undo.confirm')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(checkpoint.restored, 1);
      expect(status(tester), 'Rimessi 2 file com\'erano.');
    });
  });

  group('dettatura nella Scheda (mandare resta un clic)', () {
    TextField field(WidgetTester tester, String key) =>
        tester.widget<TextField>(find.byKey(ValueKey(key)));

    const hint = 'Ctrl+M detta · Ctrl+Invio manda, la voce mai';

    testWidgets('le parole vanno in «Cosa deve fare?», si aggiungono, e '
        'niente entra in coda; chiusa la Scheda il campo non ascolta più', (
      tester,
    ) async {
      final (container, queue) = await pumpRoom(tester);
      expect(container.read(voiceTextSinkProvider), isNull);

      await tapStation(tester);
      final sink = container.read(voiceTextSinkProvider);
      expect(sink, isNotNull);
      expect(find.text(hint), findsOneWidget);

      sink!('scrivi i test');
      await settle(tester);
      final prompt = field(tester, 'workspace3d.card.prompt');
      expect(prompt.controller!.text, 'scrivi i test');
      expect(prompt.focusNode!.hasFocus, isTrue);
      expect(
        status(tester),
        'Scritto in «Cosa deve fare?». Per mandarlo premi Affida.',
      );
      expect(queue.state.tasks, isEmpty);

      sink('e la doc');
      await settle(tester);
      expect(
        field(tester, 'workspace3d.card.prompt').controller!.text,
        'scrivi i test e la doc',
      );
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks, isEmpty, reason: 'mandare resta un clic');

      await tapKey(tester, 'workspace3d.card.close');
      expect(container.read(voiceTextSinkProvider), isNull);
    });

    testWidgets('con «Serve te» le parole vanno nella risposta, e la ripresa '
        'non parte da sola', (tester) async {
      late BackgroundAgentQueue q;
      var rounds = 0;
      final (container, _) = await pumpRoom(
        tester,
        queue: () => q = memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                rounds++;
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              },
        ),
      );
      await tapStation(tester);
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.prompt')),
        'Fisica',
      );
      await settle(tester);
      await tapKey(tester, 'workspace3d.card.give');
      await letAnnouncementsGo(tester);
      expect(q.state.tasks.single.status, TaskStatus.needsInput);
      expect(rounds, 1);

      container.read(voiceTextSinkProvider)!('Box2D');
      await settle(tester);
      final answer = field(tester, 'workspace3d.card.answer');
      expect(answer.controller!.text, 'Box2D');
      expect(answer.focusNode!.hasFocus, isTrue);
      expect(field(tester, 'workspace3d.card.prompt').controller!.text, '');
      expect(
        status(tester),
        'Scritto in «La tua risposta». Per mandarla premi Rispondi e '
        'riprendi.',
      );
      expect(find.text(hint), findsOneWidget);

      await letAnnouncementsGo(tester);
      // Nessuna ripresa senza il clic: un solo giro, sempre in attesa.
      expect(rounds, 1);
      expect(q.state.tasks.single.status, TaskStatus.needsInput);
      expect(q.state.tasks, hasLength(1));
    });

    testWidgets('una postazione che non prende compiti non scrive niente e '
        'lo dice', (tester) async {
      final (container, queue) = await pumpRoom(
        tester,
        entities: [stationOf('postazione', sub('rotto'))],
      );
      await tapStation(tester);
      container.read(voiceTextSinkProvider)!('fai qualcosa');
      await settle(tester);
      expect(
        status(tester),
        'Questa postazione non prende compiti: non ho scritto niente.',
      );
      expect(find.text('fai qualcosa'), findsNothing);
      expect(queue.state.tasks, isEmpty);
    });

    testWidgets('la Scheda A sostituita dalla B non toglie il sink della B', (
      tester,
    ) async {
      final (container, _) = await pumpRoom(
        tester,
        entities: [
          stationOf('postazione', sub('gameplay')),
          stationOf(
            'generale',
            const AgentRef(kind: AgentRefKind.generalist, projectPath: rete7),
            pos: const Vec3(2.5, 0.9, 0),
          ),
        ],
      );
      await tapKey(tester, 'workspace3d.office.postazione');
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );
      final sinkA = container.read(voiceTextSinkProvider);
      expect(sinkA, isNotNull);

      await tapKey(tester, 'workspace3d.office.generale');
      expect(
        find.byKey(const ValueKey('workspace3d.card.generale')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );
      // La A se n'è andata dopo che la B ha posato il suo: il microtask
      // della A non lo toglie.
      await letAnnouncementsGo(tester);
      final sinkB = container.read(voiceTextSinkProvider);
      expect(sinkB, isNotNull);
      expect(sinkB, isNot(same(sinkA)));

      sinkB!('rifai il menu');
      await settle(tester);
      expect(
        field(tester, 'workspace3d.card.prompt').controller!.text,
        'rifai il menu',
      );
      expect(status(tester), startsWith('Scritto in «Cosa deve fare?»'));
    });
  });

  testWidgets('scrivere nella Scheda non muove la stanza', (tester) async {
    await pumpRoom(tester);
    await tapStation(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.card.prompt')));
    await settle(tester);
    OrbitCamera camera() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<RoomPainter>()
        .single
        .camera;
    final before = camera();
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await settle(tester);
    expect(camera(), before);
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
  });

  group('l\'ufficio si legge, la Scheda non perde niente', () {
    const generalist = AgentRef(
      kind: AgentRefKind.generalist,
      projectPath: rete7,
    );
    const otherGeneralist = AgentRef(
      kind: AgentRefKind.generalist,
      projectPath: brainiac,
    );

    String prompt(WidgetTester tester) => tester
        .widget<TextField>(
          find.byKey(const ValueKey('workspace3d.card.prompt')),
        )
        .controller!
        .text;

    Future<void> tapEmptyRoom(WidgetTester tester) async {
      final room = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      await tester.tapAt(room.topLeft + const Offset(60, 140));
      await settle(tester);
      await tester.pumpAndSettle();
    }

    testWidgets('la bozza di ogni agente resta sua: chiusa e riaperta c\'è, '
        'un altro agente ha la sua, «Affida» la svuota', (tester) async {
      await pumpRoom(
        tester,
        entities: [
          stationOf('a', sub('gameplay')),
          stationOf('b', generalist, pos: const Vec3(3, 0.9, 2.5)),
        ],
      );
      await tapKey(tester, 'workspace3d.office.a');
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.prompt')),
        'Rileggi lib/game',
      );
      await settle(tester);

      // Chiusa toccando la stanza vuota: la bozza resta.
      await tapEmptyRoom(tester);
      expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
      await tapKey(tester, 'workspace3d.office.a');
      expect(prompt(tester), 'Rileggi lib/game');

      // Un altro agente: il suo campo è vuoto, quello di A non arriva qui.
      await tapKey(tester, 'workspace3d.office.b');
      expect(find.byKey(const ValueKey('workspace3d.card.b')), findsOneWidget);
      expect(prompt(tester), isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.prompt')),
        'Del generalista',
      );
      await settle(tester);

      // Esc e ✕ nemmeno la perdono.
      await tapKey(tester, 'workspace3d.office.a');
      expect(prompt(tester), 'Rileggi lib/game');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tapKey(tester, 'workspace3d.office.b');
      expect(prompt(tester), 'Del generalista');
      await tapKey(tester, 'workspace3d.card.close');

      // «Affida» riuscito la svuota.
      await tapKey(tester, 'workspace3d.office.a');
      await tapKey(tester, 'workspace3d.card.give');
      await tapKey(tester, 'workspace3d.card.close');
      await tapKey(tester, 'workspace3d.office.a');
      expect(prompt(tester), isEmpty);
      await tapKey(tester, 'workspace3d.office.b');
      expect(prompt(tester), 'Del generalista');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('una postazione nuova con lo stesso id, o ricollegata a un '
        'altro agente, non eredita la bozza di chi c\'era prima', (
      tester,
    ) async {
      final (c, _) = await pumpRoom(
        tester,
        entities: [stationOf('postazione', sub('gameplay'))],
      );
      final scene = c.read(workspaceSceneProvider.notifier);
      await tapKey(tester, 'workspace3d.office.postazione');
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.prompt')),
        'Rileggi lib/game',
      );
      await settle(tester);
      await tapKey(tester, 'workspace3d.card.close');

      // Tolta, e al suo posto una per il Generalista: stesso id.
      expect(await scene.applyUser(const RemoveEntity('postazione')), isEmpty);
      expect(
        await scene.addEntity(stationOf('postazione', generalist)),
        isEmpty,
      );
      await settle(tester);
      await tester.pumpAndSettle();
      await tapKey(tester, 'workspace3d.office.postazione');
      expect(prompt(tester), isEmpty);
      await tapKey(tester, 'workspace3d.card.close');

      // Ricollegata (stesso id, agente nuovo): nemmeno.
      await scene.applyUser(
        AddEntity(stationOf('postazione', sub('gameplay'))),
      );
      await settle(tester);
      await tester.pumpAndSettle();
      await tapKey(tester, 'workspace3d.office.postazione');
      // Lo stesso agente di prima ritrova la sua.
      expect(prompt(tester), 'Rileggi lib/game');
      await tapKey(tester, 'workspace3d.card.close');
      await scene.applyUser(AddEntity(stationOf('postazione', generalist)));
      await settle(tester);
      await tester.pumpAndSettle();
      await tapKey(tester, 'workspace3d.office.postazione');
      expect(prompt(tester), isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a 1000 × 700 «Affida» è sullo schermo senza scorrere, e '
        'il resto scorre sopra', (tester) async {
      await pumpRoom(tester, size: const Size(1000, 700));
      await tapStation(tester);
      final give = find.byKey(const ValueKey('workspace3d.card.give'));
      expect(give, findsOneWidget);
      final screen = Offset.zero & tester.view.physicalSize;
      final rect = tester.getRect(give);
      expect(screen.contains(rect.topLeft), isTrue, reason: '$rect');
      expect(screen.contains(rect.bottomRight), isTrue, reason: '$rect');
      // Dentro la Scheda, non sotto la striscia.
      final card = tester.getRect(
        find.byKey(const ValueKey('workspace3d.card')),
      );
      expect(card.contains(rect.center), isTrue);
      expect(
        tester
            .widget<Tooltip>(
              find.ancestor(of: give, matching: find.byType(Tooltip)).first,
            )
            .message,
        'Scrivi il compito per affidarlo',
      );
      expect(
        find.text('Ctrl+M detta · Ctrl+Invio manda, la voce mai'),
        findsOneWidget,
      );
      expect(
        find.text('Ancora nessun compito: affidagliene uno qui sotto.'),
        findsOneWidget,
      );
      // «Il compito» prima di «Chi è» (il compito non c'è ancora: la
      // sezione «Chi è» resta).
      expect(find.text('CHI È'), findsOneWidget);
    });

    testWidgets('nome lungo: lo stato si legge intero su targhetta e '
        'gettone, la frase intera nel Tooltip e per Orca', (tester) async {
      final long = 'N' * 60;
      final agent = sub('lungo');
      await pumpRoom(
        tester,
        entities: [stationOf('postazione', agent)],
        extra: [
          projectAgentsProvider.overrideWith(
            (ref, path) async => ProjectAgentListing(
              projectExists: true,
              agents: [ProjectAgent(id: 'lungo', name: long)],
            ),
          ),
          officePresenceProvider.overrideWithValue({
            agent: const AgentPresence(
              PresenceKind.working,
              step: 12,
              phase: 'scrive',
            ),
          }),
        ],
      );
      final handle = tester.ensureSemantics();
      final tag = find.byKey(const ValueKey('workspace3d.tag.postazione'));
      final chip = find.byKey(const ValueKey('workspace3d.office.postazione'));
      for (final where in [tag, chip]) {
        expect(
          find.descendant(
            of: where,
            matching: find.text('Al lavoro · passo 12'),
          ),
          findsOneWidget,
        );
        // Nessuna parola dello stato tagliata: il testo dello stato non va
        // mai in ellissi.
        final state = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: where,
            matching: find.text('Al lavoro · passo 12'),
          ),
        );
        expect(state.didExceedMaxLines, isFalse);
      }
      expect(
        tester.getSemantics(tag).label,
        '$long, Al lavoro · passo 12 · scrive',
      );
      expect(
        findTooltip('$long · Al lavoro · passo 12 · scrive'),
        findsWidgets,
      );
      handle.dispose();
    });

    testWidgets('la striscia va per urgenza: chi serve te prima, chi è '
        'libero in fondo; Tab segue l\'ordine visto', (tester) async {
      await pumpRoom(
        tester,
        entities: [
          stationOf('a', sub('gameplay')),
          stationOf('b', generalist, pos: const Vec3(3, 0.9, 2.5)),
          stationOf('c', otherGeneralist, pos: const Vec3(-3, 0.9, 2.5)),
        ],
        extra: [
          officePresenceProvider.overrideWithValue({
            generalist: const AgentPresence(PresenceKind.needsYou),
            otherGeneralist: const AgentPresence(PresenceKind.failed),
          }),
        ],
      );
      double x(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('workspace3d.office.$id'))).dx;
      expect(x('b'), lessThan(x('c')));
      expect(x('c'), lessThan(x('a')));

      // Due «Generalista»: il progetto li distingue, sulla targhetta, nel
      // gettone e nel titolo della Scheda.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.office.b')),
          matching: find.text('Generalista · rete7'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.tag.c')),
          matching: find.text('Generalista · brainiac'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.office.a')),
          matching: find.text('Gameplay'),
        ),
        findsOneWidget,
      );

      final first = find.descendant(
        of: find.byKey(const ValueKey('workspace3d.office.b')),
        matching: find.byType(Text),
      );
      Focus.of(tester.element(first.first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.office.c')),
          matching: find.byElementPredicate((e) => e == focused),
        ),
        findsOneWidget,
      );

      await tapKey(tester, 'workspace3d.office.b');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.card')),
          matching: find.text('Generalista · rete7'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('motore spento: «Fermo» lo dice a parole, l\'errore grezzo '
        'resta dietro «Dettagli»', (tester) async {
      const raw =
          'ClientException with SocketException: Connection refused (OS '
          'Error: Connection refused, errno = 111), address = 127.0.0.1, '
          'port = 52314, uri=http://127.0.0.1:8081/v1/chat/completions';
      final (_, queue) = await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => throw Exception(raw),
        ),
      );
      queue.enqueue('Prova', planMode: true, agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks.single.status, TaskStatus.failed);
      await tapStation(tester);
      expect(
        presence(tester),
        'Fermo: Il motore non risponde (Qwen su :8081 è spento?): '
        'accendilo e premi Riprova',
      );
      expect(find.textContaining('errno = 111'), findsNothing);
      await tapKey(tester, 'workspace3d.card.details');
      expect(find.textContaining('errno = 111'), findsOneWidget);
      await tapKey(tester, 'workspace3d.card.details');
      expect(find.textContaining('errno = 111'), findsNothing);
    });
  });
  group('l\'ufficio onesto', () {
    /// Una coda i cui compiti con «Fisica» si fermano a chiedere (la prima
    /// volta), «Lungo» resta al lavoro finché [hold] non finisce, il resto
    /// finisce subito. Le note di ogni giro restano in [notes].
    BackgroundAgentQueue Function() asking(
      Completer<AgentRunResult> hold,
      List<String?> notes,
    ) {
      late BackgroundAgentQueue q;
      return () => q = memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              final from = q.takeResume(task.id);
              notes.add(q.takeResumeNote(task.id));
              if (task.prompt == 'Lungo') return hold.future;
              if (task.prompt == 'Fisica' && from == null) {
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              }
              return const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 1,
              );
            },
      );
    }

    Future<void> ctrlEnter(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
    }

    testWidgets('Ctrl+Invio nel campo del compito è «Affida», una volta; a '
        'campo vuoto niente', (tester) async {
      final (_, queue) = await pumpRoom(tester);
      await tapStation(tester);
      final field = find.byKey(const ValueKey('workspace3d.card.prompt'));
      await tester.tap(field);
      await settle(tester);
      await ctrlEnter(tester);
      expect(queue.state.tasks, isEmpty);

      await tester.enterText(field, 'Aggiungi il salto doppio');
      await settle(tester);
      await ctrlEnter(tester);
      expect(queue.state.tasks, hasLength(1));
      expect(queue.state.tasks.single.prompt, 'Aggiungi il salto doppio');
      expect(queue.state.tasks.single.agent, sub('gameplay'));
      expect(status(tester), contains('Affidato a «Gameplay»'));
      // Il campo è vuoto di nuovo: un secondo Ctrl+Invio non affida altro.
      await ctrlEnter(tester);
      expect(queue.state.tasks, hasLength(1));
      await letAnnouncementsGo(tester);
    });

    testWidgets('Ctrl+Invio nella risposta è «Rispondi e riprendi»; «Lascia '
        'stare» c\'è solo in «Serve te»', (tester) async {
      final notes = <String?>[];
      final hold = Completer<AgentRunResult>();
      final (_, queue) = await pumpRoom(tester, queue: asking(hold, notes));
      await tapStation(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.letgo')),
        findsNothing,
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      expect(presence(tester), 'Serve te · Mi serve: quale motore fisico?');
      expect(find.byKey(const ValueKey('workspace3d.card.letgo')), findsOne);

      final answer = find.byKey(const ValueKey('workspace3d.card.answer'));
      await tester.tap(answer);
      await settle(tester);
      await ctrlEnter(tester);
      expect(notes, [null], reason: 'risposta vuota: niente');
      await tester.enterText(answer, 'Box2D');
      await settle(tester);
      await ctrlEnter(tester);
      await letAnnouncementsGo(tester);
      expect(notes, [null, 'Risposta della persona: Box2D']);
      expect(queue.state.tasks.single.status, TaskStatus.completed);
      expect(
        find.byKey(const ValueKey('workspace3d.card.letgo')),
        findsNothing,
      );
    });

    testWidgets('«Lascia stare» chiude il compito che aspetta, senza lavoro, '
        'e lo dice', (tester) async {
      final notes = <String?>[];
      final (_, queue) = await pumpRoom(
        tester,
        queue: asking(Completer(), notes),
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      // Non si torna indietro: prima chiede, e «Tienilo» non tocca niente
      // (nemmeno la risposta scritta).
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.answer')),
        'Box2D',
      );
      await settle(tester);
      await tapKey(tester, 'workspace3d.card.letgo');
      await tester.pumpAndSettle();
      expect(find.text('Lasciare stare il compito?'), findsOneWidget);
      expect(
        find.textContaining('La risposta che hai scritto va persa.'),
        findsOneWidget,
      );
      await tapKey(tester, 'workspace3d.card.letgo.keep');
      await tester.pumpAndSettle();
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('workspace3d.card.answer')),
            )
            .controller!
            .text,
        'Box2D',
      );
      await tapKey(tester, 'workspace3d.card.letgo');
      await tester.pumpAndSettle();
      await tapKey(tester, 'workspace3d.card.letgo.confirm');
      await tester.pumpAndSettle();
      final t = queue.state.tasks.single;
      expect(t.status, TaskStatus.cancelled);
      expect(t.summary, endsWith('Lasciato stare dalla persona.'));
      expect(notes, [null], reason: 'nessun giro in più');
      expect(status(tester), 'Lasciato stare: «Gameplay» è di nuovo pronto.');
      expect(presence(tester), 'Pronto per un compito');
      await letAnnouncementsGo(tester);
    });

    testWidgets('al lavoro con un compito che aspetta te: la targhetta dice '
        '«Serve te» con la mano, la Scheda mostra il compito che aspetta '
        'sopra quello al lavoro e risponde a quello', (tester) async {
      final notes = <String?>[];
      final hold = Completer<AgentRunResult>();
      final (_, queue) = await pumpRoom(tester, queue: asking(hold, notes));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      queue.enqueue('Lungo', agent: sub('gameplay'));
      // Gli annunci arrivano insieme, dopo l'intervallo dall'ultimo detto.
      final said = <String>{};
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        final line = find.byKey(const ValueKey('workspace3d.status'));
        if (line.evaluate().isNotEmpty) said.add(status(tester));
      }
      expect(
        said,
        contains(
          '«Gameplay» è al lavoro. «Gameplay» ha un compito che aspetta te.',
        ),
      );

      final tag = find.byKey(const ValueKey('workspace3d.tag.postazione'));
      expect(
        find.descendant(of: tag, matching: find.text('Serve te · al lavoro')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tag, matching: find.byIcon(AppIcons.hand)),
        findsOneWidget,
      );

      expect(presence(tester), 'Al lavoro · passo 0 · e 1 compito aspetta te');
      final waiting = find.byKey(const ValueKey('workspace3d.card.waiting'));
      final working = find.byKey(const ValueKey('workspace3d.card.task'));
      expect(waiting, findsOneWidget);
      expect(
        tester.getTopLeft(waiting).dy,
        lessThan(tester.getTopLeft(working).dy),
      );
      expect(tester.widget<Text>(working).data, 'Lungo');
      expect(find.byKey(const ValueKey('workspace3d.card.letgo')), findsOne);
      // Lo stato del compito al lavoro parla solo di lui; la risposta in
      // fondo dice per quale compito è.
      final state = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.card.task.state')),
          matching: find.byType(Text),
        ),
      );
      expect(state.textSpan!.toPlainText(), 'Stato: Al lavoro · passo 0');
      expect(find.text('SERVE TE · PER QUESTO COMPITO'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('workspace3d.card.answer.task')),
            )
            .data,
        '«Fisica»',
      );

      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.card.answer')),
        'Box2D',
      );
      await settle(tester);
      await tapKey(tester, 'workspace3d.card.resume');
      final fisica = queue.state.tasks.firstWhere((t) => t.prompt == 'Fisica');
      expect(fisica.status, TaskStatus.queued, reason: 'dopo «Lungo»');
      hold.complete(
        const AgentRunResult(steps: [], completed: true, iterations: 1),
      );
      await letAnnouncementsGo(tester);
      expect(notes.last, 'Risposta della persona: Box2D');
    });

    testWidgets('aprire la Scheda di un fermo lo segna come visto', (
      tester,
    ) async {
      final (container, queue) = await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async => throw Exception('rotto'),
        ),
      );
      queue.enqueue('Prova', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      final id = queue.state.tasks.single.id;
      expect(container.read(officeSeenProvider), isNot(contains(id)));
      await tapStation(tester);
      expect(presence(tester), startsWith('Fermo'));
      expect(container.read(officeSeenProvider), [id]);
    });

    testWidgets('un fermo con la Scheda già aperta è visto anche lui', (
      tester,
    ) async {
      final fail = Completer<void>();
      final (container, queue) = await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                await fail.future;
                throw Exception('rotto');
              },
        ),
      );
      queue.enqueue('Prova', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      expect(presence(tester), startsWith('Al lavoro'));
      final id = queue.state.tasks.single.id;
      fail.complete();
      await letAnnouncementsGo(tester);
      expect(presence(tester), startsWith('Fermo'));
      expect(container.read(officeSeenProvider), [id]);
    });
  });

  // O2: un agente dell'ufficio che si ferma a chiedere. Le domande sono
  // scelte nella Scheda; riprendere è un clic o Ctrl+Invio, mai Invio, Esc
  // o la voce.
  group('le domande come card nella Scheda', () {
    const two = InteractionRequest(
      id: 'ask-1-100',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(
          header: 'Database',
          question: 'Quale database?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite'),
          ],
          allowText: false,
        ),
        InteractionQuestion(
          header: 'Dove',
          question: 'Dove pubblico?',
          options: [
            InteractionOption(label: 'Fly'),
            InteractionOption(label: 'Render'),
          ],
        ),
      ],
    );
    const one = InteractionRequest(
      id: 'ask-2-200',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(
          header: 'Database',
          question: 'Quale database?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite'),
          ],
        ),
      ],
    );
    const suspended = SuspendedRun(
      conversation: [AgentTurn('system', 's')],
      request: 0,
    );

    /// Una coda i cui compiti chiedono [asks] (uno per giro, finché ce ne
    /// sono) e poi finiscono; [then] al posto della fine, se c'è. Le note
    /// di ogni giro restano in [notes].
    BackgroundAgentQueue Function() asking(
      List<String?> notes, {
      List<InteractionRequest> asks = const [two],
      Object? then,
    }) {
      late BackgroundAgentQueue q;
      var round = 0;
      return () => q = memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              q.takeResume(task.id);
              notes.add(q.takeResumeNote(task.id));
              if (round < asks.length) {
                return AgentRunResult(
                  steps: const [],
                  completed: false,
                  iterations: 1,
                  pendingAsk: asks[round++],
                  resume: suspended,
                );
              }
              if (then != null) throw then;
              return const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 1,
              );
            },
      );
    }

    OrbitCamera camera(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<RoomPainter>()
        .single
        .camera;

    VoidCallback? pressed(WidgetTester tester, String key) =>
        tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed;

    Future<void> ctrlEnter(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
    }

    testWidgets('due domande: il tasto 2 sceglie la prima, il clic la '
        'seconda; Invio ed Esc non riprendono, Ctrl+Invio sì, una volta', (
      tester,
    ) async {
      final notes = <String?>[];
      final (_, queue) = await pumpRoom(tester, queue: asking(notes));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);

      expect(
        find.byKey(const ValueKey('workspace3d.card.questions')),
        findsOneWidget,
      );
      // Al posto del campo libero.
      expect(
        find.byKey(const ValueKey('workspace3d.card.answer')),
        findsNothing,
      );
      expect(pressed(tester, 'workspace3d.card.resume'), isNull);
      expect(find.byKey(const ValueKey('workspace3d.card.letgo')), findsOne);
      expect(
        find.text(
          'Riprendere è un altro giro dell\'autopilota: parte solo col tuo '
          'clic.',
        ),
        findsOne,
      );
      // La striscia lo dice: due domande.
      expect(find.text('Serve te · 2 domande'), findsWidgets);

      // Il fuoco nel modulo, poi il 2: sceglie «SQLite» e non muove la
      // stanza.
      await tester.tap(find.text('Quale database?').last);
      await settle(tester);
      final before = camera(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await settle(tester);
      expect(camera(tester), before);
      expect(find.text('Dove pubblico?'), findsOneWidget);
      expect(pressed(tester, 'workspace3d.card.resume'), isNull);
      await tester.tap(find.text('Render'));
      await settle(tester);
      expect(pressed(tester, 'workspace3d.card.resume'), isNotNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(notes, [null], reason: 'Invio da solo non riprende');
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);

      // Esc chiude la Scheda come sempre, e non riprende; la bozza resta.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
      expect(notes, [null]);
      await tapStation(tester);
      expect(pressed(tester, 'workspace3d.card.resume'), isNotNull);

      await tester.tap(find.text('Quale database?').last);
      await settle(tester);
      await ctrlEnter(tester);
      await letAnnouncementsGo(tester);
      expect(notes, [
        null,
        'Risposta della persona: "Quale database?" → "SQLite"\n'
            '"Dove pubblico?" → "Render"',
      ]);
      expect(queue.state.tasks.single.status, TaskStatus.completed);
    });

    testWidgets('«Decidi tu» riprende con «decidi tu», un clic', (
      tester,
    ) async {
      final notes = <String?>[];
      final (_, queue) = await pumpRoom(tester, queue: asking(notes));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await tapKey(tester, 'workspace3d.card.decide');
      await letAnnouncementsGo(tester);
      expect(notes, [null, 'Risposta della persona: $kAskSkippedOutput']);
      expect(queue.state.tasks.single.status, TaskStatus.completed);
      expect(
        queue.state.tasks.single.events
            .where((e) => e.kind == TaskEventKind.answered)
            .single
            .text,
        kAskSkippedOutput,
      );
    });

    testWidgets('una risposta a una domanda vecchia non parte, e lo dice', (
      tester,
    ) async {
      final notes = <String?>[];
      final (_, queue) = await pumpRoom(
        tester,
        queue: asking(notes, asks: [two, one]),
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await tester.tap(find.text('Postgres'));
      await settle(tester);
      await tester.tap(find.text('Fly'));
      await settle(tester);
      // Il pulsante com'era sullo schermo, prima che il compito chiedesse
      // di nuovo.
      final stale = pressed(tester, 'workspace3d.card.resume')!;
      final id = queue.state.tasks.single.id;
      expect(queue.resume(id, answer: 'altro', askId: two.id), isTrue);
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks.single.pendingAsk?.id, one.id);
      stale();
      await settle(tester);
      expect(
        status(tester),
        'La domanda è cambiata: rileggi prima di rispondere.',
      );
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
      expect(notes, hasLength(2));
    });

    testWidgets('dopo un riavvio senza run salvata: le domande in sola '
        'lettura, il perché, e «Ricomincia»', (tester) async {
      await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          seed: [
            BackgroundTask(
              id: 'bgtask:1',
              prompt: 'Fisica',
              projectPath: rete7,
              planMode: true,
              status: TaskStatus.needsInput,
              createdAt: kBoardNow,
              agent: sub('gameplay'),
              summary: '⏸ Mi fermo a chiederti: Quale database? (+1 domande)',
              pendingAskJson: two.toJson(),
            ),
          ],
        ),
      );
      await tapStation(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.questions')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('ask.option.Quale database?.0')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.text('La conversazione non era salvata: puoi solo ricominciare.'),
        findsOneWidget,
      );
      expect(find.text('Ricomincia'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.card.resume')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.card.decide')),
        findsNothing,
      );
    });

    testWidgets('una ripresa fallita: le domande restano, con la risposta '
        'che non è partita e «Modifica nei Sottoagenti»', (tester) async {
      final notes = <String?>[];
      final (_, queue) = await pumpRoom(
        tester,
        queue: asking(notes, then: const _Widened()),
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await tester.tap(find.text('SQLite'));
      await settle(tester);
      await tester.tap(find.text('Render'));
      await settle(tester);
      await tapKey(tester, 'workspace3d.card.resume');
      await letAnnouncementsGo(tester);
      final task = queue.state.tasks.single;
      expect(task.status, TaskStatus.failed);
      expect(task.pendingAsk?.id, two.id);
      expect(
        find.byKey(const ValueKey('workspace3d.card.questions')),
        findsOneWidget,
      );
      expect(
        find.text('La tua risposta non è partita: ${const _Widened()}'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.card.failed.editAgents')),
        findsOneWidget,
      );
      // La risposta data si legge ancora, in sola lettura.
      final sqlite = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('ask.option.Quale database?.1')),
      );
      expect(sqlite.onPressed, isNull);
      expect(sqlite.style?.backgroundColor?.resolve({}), isNotNull);
    });

    testWidgets('a voce: una domanda singola si sceglie, mai si riprende; '
        'chiusa la Scheda la voce non sceglie più', (tester) async {
      final notes = <String?>[];
      final (container, queue) = await pumpRoom(
        tester,
        queue: asking(notes, asks: [one]),
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await settle(tester);
      expect(container.read(voiceChoiceTargetProvider)?.request.id, one.id);

      final out = await routeVoice(
        'postgres',
        read: container.read,
        confirm: (_) async => false,
        send: (_) async {},
      );
      await settle(tester);
      expect(out.route, VoiceRoute.card);
      expect(
        out.said,
        'Ho scelto «Postgres». Per riprendere, clicca Rispondi e riprendi.',
      );
      expect(
        find.text(
          'Scelto a voce: «Postgres». Per riprendere, clicca Rispondi e '
          'riprendi.',
        ),
        findsOneWidget,
      );
      expect(pressed(tester, 'workspace3d.card.resume'), isNotNull);
      expect(notes, [null], reason: 'la voce non riprende');
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);

      await tapKey(tester, 'workspace3d.card.close');
      await settle(tester);
      expect(container.read(voiceChoiceTargetProvider), isNull);
    });

    testWidgets('la dettatura va in «Altro…» della domanda sullo schermo; '
        'una domanda senza «Altro…» si risponde scegliendo', (tester) async {
      final notes = <String?>[];
      final (container, queue) = await pumpRoom(tester, queue: asking(notes));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await settle(tester);
      final sink = container.read(voiceTextSinkProvider)!;
      sink('MariaDB');
      await settle(tester);
      expect(status(tester), startsWith('Questa domanda si risponde'));
      await tester.tap(find.text('Postgres'));
      await settle(tester);
      sink('su Fly.io');
      await settle(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ask.text.1')))
            .controller!
            .text,
        'su Fly.io',
      );
      expect(status(tester), startsWith('Scritto in «Altro…»'));
      expect(pressed(tester, 'workspace3d.card.resume'), isNotNull);
      expect(notes, [null], reason: 'dettare non manda');
    });

    testWidgets('a 1000 × 700 «Rispondi e riprendi» e «Decidi tu» sono in '
        'vista anche con quattro opzioni descritte; le domande scorrono, con '
        'la barra', (tester) async {
      const big = InteractionRequest(
        id: 'ask-3-300',
        kind: InteractionKind.question,
        title: 'Quale motore fisico?',
        questions: [
          InteractionQuestion(
            header: 'Fisica',
            question: 'Quale motore fisico?',
            options: [
              InteractionOption(
                label: 'Box2D',
                description: 'Collaudato, 2D puro, tanta documentazione.',
              ),
              InteractionOption(
                label: 'Rapier',
                description: 'Rust, veloce, anche 3D, API più giovane.',
              ),
              InteractionOption(
                label: 'Forge2D',
                description: 'Box2D in Dart puro, si integra con Flame.',
              ),
              InteractionOption(
                label: 'Nessuno',
                description: 'Collisioni scritte a mano, solo il minimo.',
              ),
            ],
          ),
        ],
      );
      final (_, queue) = await pumpRoom(
        tester,
        size: const Size(1000, 700),
        queue: asking([], asks: [big]),
      );
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await settle(tester);
      final screen = Offset.zero & tester.view.physicalSize;
      final card = tester.getRect(
        find.byKey(const ValueKey('workspace3d.card')),
      );
      for (final key in [
        'workspace3d.card.resume',
        'workspace3d.card.decide',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(screen.contains(rect.bottomRight), isTrue, reason: key);
        expect(card.contains(rect.topLeft), isTrue, reason: key);
        expect(card.contains(rect.bottomRight), isTrue, reason: key);
      }
      // Le domande scorrono sopra i pulsanti, e la barra lo dice.
      final pinned = find.byKey(const ValueKey('workspace3d.card.pinned'));
      expect(
        find.ancestor(of: pinned, matching: find.byType(Scrollbar)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pinned,
          matching: find.byKey(const ValueKey('workspace3d.card.resume')),
        ),
        findsNothing,
        reason: 'i pulsanti non scorrono via',
      );
    });

    testWidgets('due domande: il nome di un\'opzione detto a voce la sceglie '
        'nella domanda in vista, con o senza «Altro…»; mai la riprende', (
      tester,
    ) async {
      final notes = <String?>[];
      final (container, queue) = await pumpRoom(tester, queue: asking(notes));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await settle(tester);
      InteractionDraft draft() =>
          container.read(backgroundAnswerDraftProvider(two.id));
      final sink = container.read(voiceTextSinkProvider)!;

      // La prima domanda non ha «Altro…»: prima rispondeva sempre «di' il
      // nome di un'opzione», anche dicendolo.
      sink('postgres');
      await settle(tester);
      expect(draft().choices['Quale database?'], ['Postgres']);
      expect(status(tester), startsWith('Scelto a voce: «Postgres»'));

      await tester.tap(find.text('Postgres'));
      await settle(tester);
      // La seconda ha «Altro…»: il nome di un'opzione la sceglie, non
      // finisce scritto nel campo.
      sink('Fly');
      await settle(tester);
      expect(draft().choices['Dove pubblico?'], ['Fly']);
      expect(draft().texts['Dove pubblico?'] ?? '', isEmpty);
      expect(pressed(tester, 'workspace3d.card.resume'), isNotNull);
      expect(notes, [null], reason: 'la voce non riprende');
    });

    testWidgets('due domande: la voce non sceglie (si risponde sulla Scheda)', (
      tester,
    ) async {
      final (container, queue) = await pumpRoom(tester, queue: asking([]));
      queue.enqueue('Fisica', agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      await settle(tester);
      expect(container.read(voiceChoiceTargetProvider), isNull);
    });
  });

  // Task 7: quando è stato in coda, al lavoro o ad aspettare te, solo da
  // orari registrati; i tetti dell'autopilota dove i numeri esistono.
  group('linea del tempo e misuratore nella Scheda', () {
    DateTime at(int s) => kBoardNow.toUtc().add(Duration(seconds: s));

    BackgroundTask done({
      List<TaskEvent> events = const [],
      AutopilotMeter? meter,
      int steps = 6,
    }) => BackgroundTask(
      id: 'bgtask:1',
      prompt: 'Fai rimbalzare la palla',
      projectPath: rete7,
      planMode: true,
      status: TaskStatus.completed,
      createdAt: kBoardNow,
      finishedAt: kBoardNow.add(const Duration(hours: 1)),
      stepCount: steps,
      agent: sub('gameplay'),
      events: events,
      meter: meter,
    );

    // Ripreso due volte: nove righe, sei in vista.
    final nine = [
      TaskEvent(TaskEventKind.given, at(0)),
      TaskEvent(TaskEventKind.started, at(5)),
      TaskEvent(TaskEventKind.paused, at(65), text: 'Quale motore?'),
      TaskEvent(TaskEventKind.answered, at(3600), text: 'Box2D'),
      TaskEvent(TaskEventKind.started, at(3602)),
      TaskEvent(TaskEventKind.asked, at(3650), text: 'Quale database?'),
      TaskEvent(TaskEventKind.resumed, at(3700)),
      TaskEvent(TaskEventKind.started, at(3701)),
      TaskEvent(TaskEventKind.ended, at(3800), status: 'completed'),
    ];

    testWidgets('un compito finito: i totali, le ultime sei righe e «Mostra '
        'tutto»', (tester) async {
      await pumpRoom(
        tester,
        queue: () => memAgentQueue(seed: [done(events: nine)]),
      );
      await tapStation(tester);
      expect(
        find.text(
          'In coda 8 s · in corso 3 min 27 s · ti ha aspettato 59 min 45 s',
        ),
        findsOneWidget,
      );
      for (final words in [
        'Hai risposto: Box2D',
        'Di nuovo al lavoro',
        'Si è fermato a chiederti: Quale database?',
        'Hai ripreso',
        'Finito',
      ]) {
        expect(find.text(words), findsWidgets, reason: words);
      }
      expect(find.text('Hai affidato'), findsNothing);
      expect(find.text('Si è fermato: Quale motore?'), findsNothing);
      await tapKey(tester, 'workspace3d.card.timeline.all');
      expect(find.text('Hai affidato'), findsOneWidget);
      expect(find.text('Si è fermato: Quale motore?'), findsOneWidget);
      // Ogni riga è una frase per Orca: l'ora e le parole insieme.
      expect(
        find.bySemanticsLabel(RegExp(r'^\d\d:\d\d, Hai affidato\.$')),
        findsOneWidget,
      );
    });

    testWidgets('un compito di prima, senza eventi: la linea del tempo non '
        'è registrata, niente è inventato', (tester) async {
      await pumpRoom(tester, queue: () => memAgentQueue(seed: [done()]));
      await tapStation(tester);
      expect(
        find.text('Linea del tempo non registrata per questo compito.'),
        findsOneWidget,
      );
      expect(find.textContaining('In coda'), findsNothing);
      expect(
        find.byKey(const ValueKey('workspace3d.card.timeline.all')),
        findsNothing,
      );
    });

    testWidgets('l\'orologio cambiato si dice', (tester) async {
      await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          seed: [
            done(
              events: [
                TaskEvent(TaskEventKind.given, at(0)),
                TaskEvent(TaskEventKind.started, at(100)),
                TaskEvent(TaskEventKind.ended, at(40), status: 'completed'),
              ],
            ),
          ],
        ),
      );
      await tapStation(tester);
      expect(
        find.text(
          'L\'orologio del computer è cambiato: un tratto non è contato.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('il misuratore solo con i numeri dell\'autopilota', (
      tester,
    ) async {
      await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          seed: [
            done(
              events: nine,
              meter: AutopilotMeter(
                segments: 8,
                maxSegments: 8,
                activeSeconds: 12 * 60,
                maxMinutes: 90,
                generatedTokens: null,
                maxGeneratedTokens: 300000,
                segmentSteps: 7,
                maxSegmentSteps: 12,
                at: at(3800),
              ),
            ),
          ],
        ),
      );
      await tapStation(tester);
      final meter = find.byKey(const ValueKey('workspace3d.card.meter'));
      expect(meter, findsOneWidget);
      Finder inMeter(String text) =>
          find.descendant(of: meter, matching: find.text(text));
      expect(inMeter('Segmenti 8 di 8 · al tetto'), findsOneWidget);
      expect(inMeter('Tempo 12 di 90 min'), findsOneWidget);
      expect(inMeter('Token: il motore non li riporta'), findsOneWidget);
      expect(inMeter('Passi del segmento 7 di 12'), findsOneWidget);
      // Tre barre: i token che il motore non riporta non ne hanno una.
      expect(
        find.descendant(
          of: meter,
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNWidgets(3),
      );
      expect(find.text('Passi: 6', findRichText: true), findsOneWidget);
    });

    testWidgets('senza misuratore solo «Passi: N», come prima', (tester) async {
      await pumpRoom(
        tester,
        queue: () => memAgentQueue(seed: [done(events: nine)]),
      );
      await tapStation(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.meter')),
        findsNothing,
      );
      expect(find.text('Passi: 6', findRichText: true), findsOneWidget);
    });
  });

  group('le conferme della Scheda (piano 2026-11-13, task 2)', () {
    /// Vero se il focus è su [key] o dentro di lui.
    bool focusedIn(WidgetTester tester, String key) {
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx == null) return false;
      final target = tester.element(find.byKey(ValueKey(key)));
      if (ctx == target) return true;
      var inside = false;
      ctx.visitAncestorElements((e) {
        if (e == target) {
          inside = true;
          return false;
        }
        return true;
      });
      return inside;
    }

    /// Il rosso del pulsante che toglie sotto [key]: sul bordo, con le
    /// parole bianche (pieno di rosso, il bianco stava a 3,76:1).
    Color? dangerEdgeOf(WidgetTester tester, String key) {
      final style = tester
          .widget<ButtonStyleButton>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
          )
          .style;
      expect(style?.foregroundColor?.resolve(const {}), Colors.white);
      return style?.side?.resolve(const {})?.color;
    }

    void inWindow(WidgetTester tester, Finder f, Size window) {
      final r = tester.getRect(f);
      expect(r.top, greaterThanOrEqualTo(0), reason: '$f');
      expect(r.left, greaterThanOrEqualTo(0), reason: '$f');
      expect(r.bottom, lessThanOrEqualTo(window.height), reason: '$f');
      expect(r.right, lessThanOrEqualTo(window.width), reason: '$f');
    }

    testWidgets('«Ferma»: il guscio, il nome dell\'agente, il focus sulla '
        'rinuncia e il pulsante rosso; Invio non ferma niente', (tester) async {
      final hold = Completer<AgentRunResult>();
      final (_, queue) = await pumpRoom(
        tester,
        queue: () => memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) => hold.future,
        ),
      );
      queue.enqueue('Rifai il menu', planMode: false, agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks.single.status, TaskStatus.running);
      await tapStation(tester);
      // La rinuncia di un dialogo è «Annulla»: il pulsante della Scheda
      // dice quello che fa.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.card.cancel')),
          matching: find.text('Ferma'),
        ),
        findsOneWidget,
      );

      await tapKey(tester, 'workspace3d.card.cancel');
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(find.text('Fermare «Gameplay»?'), findsOneWidget);
      expect(find.textContaining('«Rifai il menu»'), findsOneWidget);
      expect(
        find.textContaining(
          'I file già scritti restano: «Rimetti i file» li riporta com\'erano.',
        ),
        findsOneWidget,
      );
      expect(focusedIn(tester, 'workspace3d.card.cancel.keep'), isTrue);
      expect(
        dangerEdgeOf(tester, 'workspace3d.card.cancel.confirm'),
        HudTheme.danger,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsNothing);
      expect(queue.state.tasks.single.status, TaskStatus.running);

      await tapKey(tester, 'workspace3d.card.cancel');
      await tapKey(tester, 'workspace3d.card.cancel.confirm');
      expect(status(tester), 'Fermo «Gameplay».');
      hold.complete(
        const AgentRunResult(steps: [], completed: true, iterations: 1),
      );
      await settle(tester);
      await letAnnouncementsGo(tester);
    });

    testWidgets('«Rimetti i file»: l\'elenco (10 righe, poi «e altri»), e '
        'un ripristino rotto a metà dice quanti ne ha rimessi', (tester) async {
      final files = [for (var i = 0; i < 14; i++) '$rete7/lib/f$i.dart'];
      final checkpoint = _FakeCheckpoint(files: files, failAfter: 2);
      final (_, queue) = await pumpRoom(
        tester,
        extra: [
          backgroundUndoProvider.overrideWith((ref, id) async => checkpoint),
        ],
      );
      queue.enqueue('Rifai il menu', planMode: false, agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      await tapStation(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.card.undo')),
          matching: find.text('Rimetti i file'),
        ),
        findsOneWidget,
      );

      await tapKey(tester, 'workspace3d.card.undo');
      expect(find.text('Rimettere i file com\'erano?'), findsOneWidget);
      for (var i = 0; i < 10; i++) {
        expect(
          find.byKey(ValueKey('workspace3d.card.undo.path.$i')),
          findsOneWidget,
        );
      }
      // Relativi al progetto.
      expect(find.text('lib/f0.dart'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.card.undo.path.10')),
        findsNothing,
      );
      expect(find.text('e altri 4'), findsOneWidget);
      expect(focusedIn(tester, 'workspace3d.card.undo.keep'), isTrue);
      expect(
        dangerEdgeOf(tester, 'workspace3d.card.undo.confirm'),
        HudTheme.danger,
      );

      final wrote = <String>[];
      final stop = ProviderScope.containerOf(
        tester.element(find.byKey(const ValueKey('workspace3d.panel'))),
      ).read(sourceChangesProvider).listen((c) => wrote.add(c.path));
      addTearDown(stop);

      await tapKey(tester, 'workspace3d.card.undo.confirm');
      expect(tester.takeException(), isNull);
      expect(checkpoint.restored, 1);
      expect(status(tester), startsWith('Rimessi 2 file su 14: '));
      expect(status(tester), contains('«lib/f2.dart» non si scrive'));
      expect(status(tester), contains('(non hai il permesso)'));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.status.line')),
          matching: find.byIcon(AppIcons.warning),
        ),
        findsOneWidget,
      );
      // I file già rimessi arrivano lo stesso alla mappa del codice.
      expect(wrote, ['$rete7/lib/f0.dart', '$rete7/lib/f1.dart']);
      await letAnnouncementsGo(tester);
    });

    testWidgets('«Lascia stare» con un compito lunghissimo sta nella '
        'finestra 1000 × 700', (tester) async {
      const window = Size(1000, 700);
      late BackgroundAgentQueue q;
      final (_, queue) = await pumpRoom(
        tester,
        size: window,
        queue: () => q = memAgentQueue(
          run:
              (
                task, {
                required onStep,
                required shouldContinue,
                required signal,
                required onTeamProgress,
              }) async {
                q.takeResume(task.id);
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              },
        ),
      );
      final long = 'Rifai tutto il sistema di fisica ' * 63;
      expect(long.length, greaterThan(2000));
      queue.enqueue(long, agent: sub('gameplay'));
      await letAnnouncementsGo(tester);
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
      await tapStation(tester);
      await tapKey(tester, 'workspace3d.card.letgo');
      expect(find.text('Lasciare stare il compito?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final panel = find.byKey(const ValueKey('workspace3d.panel'));
      inWindow(tester, panel, window);
      inWindow(
        tester,
        find.byKey(const ValueKey('workspace3d.card.letgo.confirm')),
        window,
      );
      expect(tester.getSize(panel).height, lessThanOrEqualTo(620));
      // Il compito accorciato dentro le «», poi la conseguenza.
      expect(
        find.descendant(of: panel, matching: find.textContaining(long)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: panel,
          matching: find.textContaining('«Rifai tutto il sistema di fisica'),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('resta solo «Riprova», da capo.'),
        findsOneWidget,
      );
      expect(focusedIn(tester, 'workspace3d.card.letgo.keep'), isTrue);
      expect(
        dangerEdgeOf(tester, 'workspace3d.card.letgo.confirm'),
        HudTheme.danger,
      );
      await tapKey(tester, 'workspace3d.card.letgo.keep');
      expect(queue.state.tasks.single.status, TaskStatus.needsInput);
    });

    testWidgets('«Sottoagenti» a 1000 × 600: nel guscio, alto al massimo '
        '520; con una modifica Esc chiede, senza il clic fuori chiude', (
      tester,
    ) async {
      const window = Size(1000, 600);
      await pumpRoom(tester, size: window);
      await tapStation(tester);
      await tapKey(tester, 'workspace3d.card.editAgents');
      final panel = find.byKey(const ValueKey('workspace3d.panel'));
      expect(panel, findsOneWidget);
      expect(find.byType(ProjectAgentsPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(panel).height, lessThanOrEqualTo(520));
      inWindow(tester, panel, window);
      expect(find.text('Sottoagenti di «rete7»'), findsOneWidget);

      // Senza modifiche, il clic fuori chiude.
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectAgentsPanel), findsNothing);

      await tapKey(tester, 'workspace3d.card.editAgents');
      await tester.tap(find.text('Nuovo sottoagente'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('agent-name')),
        'Fisica',
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      // Una domanda sola: niente copie a mano.
      expect(find.text('Continua a modificare'), findsNothing);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectAgentsPanel), findsOneWidget);

      // Il clic fuori chiede anche lui; «Scarta» chiude una volta sola.
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.text('Scarta'));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectAgentsPanel), findsNothing);
      expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    });
  });
}

/// Il file del sottoagente cambiato prima della risposta: la ripresa
/// fallisce chiusa (come `AgentWidened`).
class _Widened implements Exception {
  const _Widened();

  @override
  String toString() =>
      'Il sottoagente "Gameplay" ora può fare più di quando ha preso il '
      'compito: nessun lavoro fatto.';
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}
