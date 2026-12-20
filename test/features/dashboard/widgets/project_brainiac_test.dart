// Brainiac inside a project: bald, the voice of the project's work.
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/widgets/project_brainiac.dart';
import 'package:brainiac_plus/l10n/app_localizations_it.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final t = AppLocalizationsIt();

  ProjectVoice voice({
    RunOutcome outcome = RunOutcome.none,
    bool agent = false,
    bool replying = false,
    bool output = true,
  }) => projectVoiceOf(
    t: t,
    projectName: 'demo',
    outcome: outcome,
    agentAtWork: agent,
    replying: replying,
    hasOutput: output,
  );

  test('idle: she is there, in the project, and names it', () {
    final v = voice();
    expect(v.mood, BrainiacMood.calma);
    expect(v.pose, BrainiacPose.inPiedi);
    expect(v.line, contains('demo'));
    expect(v.canFix, isFalse);
  });

  test('a running command: at work, thinking', () {
    final v = voice(outcome: RunOutcome.running);
    expect(v.mood, BrainiacMood.lavoro);
    expect(v.pose, BrainiacPose.pensiero);
    expect(v.line, t.brPrRunning);
  });

  test('a failed command: alarm, and a click can fix it', () {
    for (final o in [RunOutcome.failed, RunOutcome.unstartable]) {
      final v = voice(outcome: o);
      expect(v.mood, BrainiacMood.allarme);
      expect(v.canFix, isTrue);
      expect(v.line, t.brPrFailed);
    }
  });

  test('a failure with no log to send: nothing to fix from her', () {
    final v = voice(outcome: RunOutcome.unstartable, output: false);
    expect(v.canFix, isFalse);
    expect(v.line, t.brPrFailedNoLog);
  });

  test('success is divine, a stop is calm', () {
    expect(voice(outcome: RunOutcome.succeeded).pose, BrainiacPose.divina);
    expect(voice(outcome: RunOutcome.stopped).mood, BrainiacMood.calma);
  });

  test('the agent at work speaks before the console', () {
    final v = voice(outcome: RunOutcome.failed, agent: true);
    expect(v.mood, BrainiacMood.lavoro);
    expect(v.canFix, isFalse);
    expect(v.line, t.jpWorking('', 1));
    expect(voice(replying: true).line, t.chipWaitThinking);
  });

  group('on the page', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<int> tapAfter(
      WidgetTester tester,
      ProjectRunState run, {
      bool busy = false,
    }) async {
      var fixes = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectRunProvider('/p').overrideWith((ref) => _FixedRun(run)),
            chatTaskRunningProvider.overrideWithValue(busy),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  Positioned.fill(
                    child: ProjectBrainiac(
                      projectPath: '/p',
                      projectName: 'demo',
                      onFix: () => fixes++,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final her = find.byKey(const ValueKey('project-brainiac'));
      expect(her, findsOneWidget);
      // Her hair follows her pose: short while she waits, long at work.
      final figure = tester.widget<BrainiacFigure>(find.byType(BrainiacFigure));
      expect(
        brainiacLookOf(figure.pose),
        figure.pose == BrainiacPose.pensiero ||
                figure.pose == BrainiacPose.divina
            ? BrainiacLook.capelli
            : BrainiacLook.corti,
      );
      await tester.tap(her);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      return fixes;
    }

    const failed = ProjectRunState(
      output: 'Error: boom',
      exitCode: 1,
      outcome: RunOutcome.failed,
    );

    testWidgets('after a failed command a tap asks for the fix', (
      tester,
    ) async {
      expect(await tapAfter(tester, failed), 1);
    });

    testWidgets('with a task already at work the tap does not', (tester) async {
      expect(await tapAfter(tester, failed, busy: true), 0);
    });

    testWidgets('with nothing wrong the tap only repeats her line', (
      tester,
    ) async {
      expect(await tapAfter(tester, const ProjectRunState()), 0);
    });
  });
}

class _FixedRun extends ProjectRunController {
  _FixedRun(ProjectRunState state) {
    this.state = state;
  }
}
