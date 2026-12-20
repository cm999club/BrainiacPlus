import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/run_tone_style.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_query.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/dashboard/widgets/code_map_overlay.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/runs_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec, commit 16: one word per run, the same on every surface that
// already shows a run. A failed run whose engine stopped answering was an
// orange «Fermata» in Agent Runs, «non superata» in the memory and
// «fallita» in the detail.

/// Seeds the graph controller with a fixed graph and no persistence.
class _Seeded extends KnowledgeGraphController {
  _Seeded(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

GraphNode _task(String id, String label, Map<String, String> props) =>
    GraphNode(id: id, type: NodeType.task, label: label, props: props);

/// The shapes of `~/.brainiac` (prompts invented): a run cut off by the
/// engine, a run that went fine, and one recorded before verdicts.
KnowledgeGraph _memory() {
  final at = DateTime.utc(2026, 10, 11, 16, 12);
  return KnowledgeGraph()
    ..upsertNode(
      _task('task:engine', 'fix the water grid', {
        'outcome': 'stopped',
        'verdict': 'failed',
        'stopCode': 'transportError',
        'rationale': 'errore di comunicazione',
        'startedAt': at.toIso8601String(),
        'durationMs': '2303915',
        'source': 'inline',
        'planMode': 'false',
      }),
    )
    ..upsertNode(
      _task('task:done', 'add the level screen', {
        'outcome': 'completed',
        'verdict': 'passed',
        'stopCode': 'done',
        'rationale': 'Ha fatto quello che le era stato chiesto.',
        'startedAt': at.add(const Duration(hours: 14)).toIso8601String(),
        'durationMs': '787757',
        'source': 'inline',
        'planMode': 'false',
      }),
    )
    ..upsertNode(
      _task('task:legacy', 'an old stopped run', {
        'outcome': 'stopped',
        'startedAt': at.subtract(const Duration(days: 60)).toIso8601String(),
      }),
    );
}

Widget _host(KnowledgeGraphController Function() controller) => ProviderScope(
  overrides: [knowledgeGraphProvider.overrideWith((ref) => controller())],
  child: const MaterialApp(home: AgentRunsScreen()),
);

Finder _toneOf(String id) => find.byKey(ValueKey('agentRuns.tone.$id'));

void main() {
  final graph = _memory();
  final engine = AgentRunInfo.fromNode(graph.nodeById('task:engine')!);
  final legacy = AgentRunInfo.fromNode(graph.nodeById('task:legacy')!);

  group('Agent Runs', () {
    testWidgets('a failed run cut off by the engine says «fallita · errore '
        'di comunicazione» in its row, never an orange «Fermata»', (
      tester,
    ) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      final tone = runToneOfInfo(engine);
      expect(tone.text, 'fallita · errore di comunicazione');
      expect(tester.widget<Text>(_toneOf('task:engine')).data, tone.text);
      expect(find.textContaining('Fermata'), findsNothing);

      final row = find.ancestor(
        of: _toneOf('task:engine'),
        matching: find.byType(InkWell),
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: row, matching: find.byType(Icon)).first,
      );
      expect(icon.icon, AppIcons.unplug);
      expect(icon.color, RunToneStyle.of(RunTone.external).color);
      expect(icon.color, isNot(AppColors.systemOrange));
    });

    testWidgets('a run that went fine says «passata», without a reason', (
      tester,
    ) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      expect(tester.widget<Text>(_toneOf('task:done')).data, 'passata');
    });

    testWidgets('a run recorded before verdicts uses its outcome\'s word', (
      tester,
    ) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      expect(
        tester.widget<Text>(_toneOf('task:legacy')).data,
        'fermata (prima dei verdetti)',
      );
      expect(runToneOfInfo(legacy).tone, RunTone.unknown);
    });

    testWidgets('the run detail\'s header and its rows say the same word and '
        'reason as the row', (tester) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      await tester.tap(find.text('fix the water grid'));
      await tester.pumpAndSettle();

      expect(find.text('FALLITA · ERRORE DI COMUNICAZIONE'), findsOneWidget);
      // Nel resto dell'app il foglio è quello di sempre: senza ✕.
      expect(find.byKey(const ValueKey('runs.detail.close')), findsNothing);
      final header = find.byKey(const ValueKey('runDetail.tone'));
      expect(
        tester.widget<Text>(header).data,
        'FALLITA · ERRORE DI COMUNICAZIONE',
      );
      final headerIcon = tester.widget<Icon>(
        find.byKey(const ValueKey('runDetail.toneIcon')),
      );
      expect(headerIcon.icon, AppIcons.unplug);
      expect(find.text('Verdetto'), findsOneWidget);
      expect(find.text('fallita'), findsOneWidget);
      expect(find.text('Motivo'), findsOneWidget);
      expect(find.text('errore di comunicazione'), findsOneWidget);
      expect(find.textContaining('Fermata'), findsNothing);
    });

    testWidgets('the detail of a run whose rationale says more keeps it, '
        'under the reason', (tester) async {
      final g = KnowledgeGraph()
        ..upsertNode(
          _task('task:gone', 'add the levels', {
            'outcome': 'stopped',
            'verdict': 'failed',
            'stopCode': 'backendUnavailable',
            'rationale':
                'Il motore AI non ha risposto per tutta la finestra di attesa.',
            'startedAt': DateTime.utc(2026, 10, 11, 15).toIso8601String(),
          }),
        );
      await tester.pumpWidget(_host(() => _Seeded(g)));
      await tester.tap(find.text('add the levels'));
      await tester.pumpAndSettle();
      expect(find.text('FALLITA · MODELLO NON RAGGIUNGIBILE'), findsOneWidget);
      expect(find.text('modello non raggiungibile'), findsOneWidget);
      expect(
        find.text(
          'Il motore AI non ha risposto per tutta la finestra di attesa.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a passed run\'s detail has no «Motivo»', (tester) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      await tester.tap(find.text('add the level screen'));
      await tester.pumpAndSettle();
      expect(find.text('PASSATA'), findsOneWidget);
      expect(find.text('Motivo'), findsNothing);
    });

    testWidgets('a legacy run\'s detail header uses its outcome\'s word', (
      tester,
    ) async {
      await tester.pumpWidget(_host(() => _Seeded(graph)));
      await tester.tap(find.text('an old stopped run'));
      await tester.pumpAndSettle();
      expect(find.text('FERMATA (PRIMA DEI VERDETTI)'), findsOneWidget);
      expect(find.text('Verdetto'), findsNothing);
    });

    testWidgets('an empty Agent Runs names the memory file it reads', (
      tester,
    ) async {
      // A file that is not there: the controller reads nothing and writes
      // nothing (no run is recorded here).
      const path = '/nonexistent-f4/.brainiac/knowledge_graph.json';
      await tester.pumpWidget(
        _host(() => KnowledgeGraphController(persistPath: path)),
      );
      expect(find.text('ANCORA NESSUNA ESECUZIONE'), findsOneWidget);
      expect(find.text('Memoria: $path'), findsOneWidget);
    });

    testWidgets('without a memory file (tests, a memory not kept) the empty '
        'state names none', (tester) async {
      await tester.pumpWidget(_host(() => _Seeded(KnowledgeGraph())));
      expect(find.text('ANCORA NESSUNA ESECUZIONE'), findsOneWidget);
      expect(find.textContaining('Memoria:'), findsNothing);
    });

    test('the memory file is named from the home folder', () {
      expect(
        memoryFileLabel(
          '/home/u/.brainiac/knowledge_graph.json',
          home: '/home/u',
        ),
        '~/.brainiac/knowledge_graph.json',
      );
      expect(
        memoryFileLabel(
          '/home/u/BrainiacPlus/.brainiac/knowledge_graph.json',
          home: '/home/u/',
        ),
        '~/BrainiacPlus/.brainiac/knowledge_graph.json',
      );
      // Only a whole folder: /home/user is not under /home/u.
      expect(
        memoryFileLabel('/home/user/.brainiac/k.json', home: '/home/u'),
        '/home/user/.brainiac/k.json',
      );
      expect(memoryFileLabel('/x/k.json', home: null), '/x/k.json');
    });
  });

  // A run whose reasoning used up its tokens even with reasoning off: the
  // engine answered, all reasoning, and the call failed anyway. It is
  // recorded as a communication error (the reason stays), and no surface
  // that reads the verdict back says the engine did not answer.
  group('a run whose reasoning used up its tokens', () {
    // The two ways it is recorded: the sentence the chat, the queue and
    // the driver close it with, and the autopilot's ask.
    const result = AgentRunResult(
      steps: [],
      completed: false,
      iterations: 4,
      endReason: SegmentEndReason.transport,
      transportKind: TransportKind.reasoningExhausted,
    );
    final byError = classifyRun(
      completed: false,
      iterations: 4,
      maxIterations: 12,
      error: result.transportStopText,
    );
    final byAsk = classifyRun(
      completed: false,
      iterations: 30,
      maxIterations: 12,
      stopCode: stopCodeForAsk(AskKind.reasoningExhausted),
    );
    const generic =
        'la chiamata al motore AI non è andata a buon fine: il file può '
        'essere a metà';

    RunToneInfo toneOf(RunOutcome o) =>
        runToneOf(verdict: o.verdict.name, stopCode: o.stopCode.name);

    test('is a failure from outside with the communication error\'s '
        'reason, by either way it is recorded', () {
      for (final o in [byError, byAsk]) {
        expect(o.verdict, RunVerdict.failed);
        expect(o.stopCode, StopCode.transportError);
        final tone = toneOf(o);
        expect(tone.tone, RunTone.external);
        expect(tone.text, 'fallita · errore di comunicazione');
      }
    });

    test('its hint says what it means for the file, never «il motore AI non '
        'ha risposto»', () {
      for (final o in [byError, byAsk]) {
        expect(toneOf(o).hint, generic);
        expect(toneOf(o).hint, isNot(contains('non ha risposto')));
      }
    });

    test('the pill of a file it wrote says the same', () {
      final tip = runsTooltip(
        toneOf(byError),
        null,
        runs: 1,
        what: 'questo file',
      );
      expect(
        tip,
        '1 esecuzione ha scritto questo file: fallita · errore di '
        'comunicazione · $generic',
      );
      expect(tip, isNot(contains('non ha risposto')));
    });

    test('the code map\'s ⏻ never says the engine stopped', () {
      final tip = codeMapRunsTooltip(
        const CodeMapRuns(files: 2, tones: {RunTone.external}),
      );
      expect(
        tip,
        contains(
          '⏻: fallita per il motore AI o perché l\'app si è chiusa, il '
          'file può essere a metà',
        ),
      );
      expect(tip, isNot(contains('si è fermato')));
    });

    testWidgets('Agent Runs: «fallita · errore di comunicazione» with ⏻ in '
        'its row, the advice in its detail, nowhere «non ha risposto»', (
      tester,
    ) async {
      final g = KnowledgeGraph()
        ..upsertNode(
          _task('task:reasoning', 'split the level loader', {
            'outcome': 'stopped',
            'verdict': byError.verdict.name,
            'stopCode': byError.stopCode.name,
            'rationale': byError.rationale,
            'startedAt': DateTime.utc(2026, 10, 25, 13).toIso8601String(),
            'source': 'inline',
            'planMode': 'false',
          }),
        );
      await tester.pumpWidget(_host(() => _Seeded(g)));
      expect(
        tester.widget<Text>(_toneOf('task:reasoning')).data,
        'fallita · errore di comunicazione',
      );
      final row = find.ancestor(
        of: _toneOf('task:reasoning'),
        matching: find.byType(InkWell),
      );
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: row, matching: find.byType(Icon)).first,
            )
            .icon,
        AppIcons.unplug,
      );
      expect(find.textContaining('non ha risposto'), findsNothing);

      await tester.tap(find.text('split the level loader'));
      await tester.pumpAndSettle();
      expect(find.text('FALLITA · ERRORE DI COMUNICAZIONE'), findsOneWidget);
      expect(find.text(result.transportStopText), findsOneWidget);
      expect(find.textContaining('non ha risposto'), findsNothing);
    });
  });

  group('tone styles', () {
    test('each tone has its glyph; the colour repeats it', () {
      expect(RunToneStyle.of(RunTone.passed).icon, AppIcons.check);
      expect(RunToneStyle.of(RunTone.passed).color, HudTheme.ok);
      expect(RunToneStyle.of(RunTone.attention).icon, AppIcons.triangleAlert);
      expect(RunToneStyle.of(RunTone.attention).color, HudTheme.amber);
      expect(RunToneStyle.of(RunTone.failed).icon, AppIcons.close);
      expect(RunToneStyle.of(RunTone.failed).color, HudTheme.danger);
      expect(RunToneStyle.of(RunTone.external).icon, AppIcons.unplug);
      // Neutral, never red: the engine or the app stopped, not the code.
      expect(RunToneStyle.of(RunTone.external).color, isNot(HudTheme.danger));
      expect(RunToneStyle.of(RunTone.unknown).hasBadge, isFalse);
      for (final tone in RunTone.values.where((t) => t != RunTone.unknown)) {
        expect(RunToneStyle.of(tone).hasBadge, isTrue, reason: tone.name);
      }
    });

    test('every badge colour reads at 3:1 on the HUD night', () {
      double contrast(Color a, Color b) {
        final x = a.computeLuminance();
        final y = b.computeLuminance();
        return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
      }

      for (final tone in RunTone.values) {
        expect(
          contrast(RunToneStyle.of(tone).color, HudTheme.background),
          greaterThanOrEqualTo(3),
          reason: tone.name,
        );
      }
    });
  });

  group('the memory', () {
    test('«Per verdetto» is the first preset, its groups named with the '
        'verdict words in the plural', () {
      final first = KnowledgeGraphScreen.groupPresets.first;
      expect(first.name, 'Per verdetto');
      expect(
        [for (final g in first.groups) g.name],
        [
          'fallite',
          'bloccate',
          'passate con riserva',
          'passate',
          'senza verdetto',
        ],
      );
      expect(KnowledgeGraphScreen.groupPresets[1].name, 'Per esito');
    });

    test('«Per verdetto» on the real memory\'s shape: the engine failure is '
        'with the failed, the passed with the passed', () {
      final presets = KnowledgeGraphScreen.groupPresets.first.groups;
      final model = MemoryGraphModel.of(graph);
      final query = MemoryGraphQuery(model.nodes, graph.edges);
      List<String> hits(String source) {
        final q = GraphQuery.parse(source, fields: query.fields);
        expect(q.isValid, isTrue, reason: q.error?.message);
        final mask = evaluate(q, query);
        return [
          for (var i = 0; i < mask.length; i++)
            if (mask[i] == 1) model.nodes[i].id,
        ];
      }

      expect(hits(presets[0].query), ['task:engine']);
      expect(hits(presets[3].query), ['task:done']);
      expect(hits(presets[4].query), ['task:legacy']);
    });

    test('verdict: knows «passata» and «passataconriserva»; «superata» '
        'stays', () {
      String? valueOf(String source) {
        final q = GraphQuery.parse(source, fields: QueryFields.memory);
        expect(q.isValid, isTrue, reason: q.error?.message);
        return q.toString();
      }

      expect(valueOf('verdict:passata'), valueOf('verdict:passed'));
      expect(
        valueOf('verdict:passataconriserva'),
        valueOf('verdict:passedWithConditions'),
      );
      expect(
        valueOf('verdict:"passata con riserva"'),
        valueOf('verdict:passedWithConditions'),
      );
      expect(valueOf('verdict:superata'), valueOf('verdict:passed'));
    });

    test('verdict:passata matches the run that passed', () {
      final model = MemoryGraphModel.of(graph);
      final query = MemoryGraphQuery(model.nodes, graph.edges);
      final q = GraphQuery.parse('verdict:passata', fields: query.fields);
      final mask = evaluate(q, query);
      expect(
        [
          for (var i = 0; i < mask.length; i++)
            if (mask[i] == 1) model.nodes[i].id,
        ],
        ['task:done'],
      );
    });
  });
}
