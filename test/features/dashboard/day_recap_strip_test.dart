import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/day_recap.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/day_recap_strip.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pump(WidgetTester tester, DayRecap recap) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dayRecapProvider.overrideWithValue(recap)],
      child: const MaterialApp(home: Scaffold(body: DayRecapStrip())),
    ),
  );
  await tester.pump();
}

DayRecap empty() => summariseDay(const [], now: DateTime(2026));

void main() {
  testWidgets('senza niente da dire, non dice niente', (tester) async {
    // Una striscia che ogni mattina annuncia «0 fallimenti» insegna a non
    // leggerla più.
    await pump(tester, empty());
    expect(find.byType(Icon), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('una giornata pulita si legge in una riga', (tester) async {
    await pump(
      tester,
      const DayRecap(
        total: 3,
        passed: 3,
        withConditions: 0,
        blocked: 0,
        failed: 0,
        unclassified: 0,
      ),
    );

    expect(find.textContaining('tutte a posto'), findsOneWidget);
    expect(find.byIcon(AppIcons.checkCircle), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quando qualcosa è andato storto, dice anche perché', (
    tester,
  ) async {
    await pump(
      tester,
      const DayRecap(
        total: 4,
        passed: 1,
        withConditions: 0,
        blocked: 0,
        failed: 3,
        unclassified: 0,
        dominantReason: (code: StopCode.backendUnavailable, count: 3),
      ),
    );

    expect(find.textContaining('3 fallite'), findsOneWidget);
    expect(find.textContaining('modello non raggiungibile'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a failed run's reason line is amber, not danger", (
    tester,
  ) async {
    // Danger as text on glass measures 3.77:1: the icon and the border keep
    // it, the words move to amber.
    const recap = DayRecap(
      total: 4,
      passed: 1,
      withConditions: 0,
      blocked: 0,
      failed: 3,
      unclassified: 0,
      dominantReason: (code: StopCode.backendUnavailable, count: 3),
    );
    await pump(tester, recap);

    expect(
      tester.widget<Text>(find.text(recap.reasonLine)).style!.color,
      HudTheme.amber,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('framed: false drops the frame', (tester) async {
    // Inside a board tile the glass and the border are the tile's.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dayRecapProvider.overrideWithValue(
            const DayRecap(
              total: 4,
              passed: 1,
              withConditions: 0,
              blocked: 0,
              failed: 3,
              unclassified: 0,
              dominantReason: (code: StopCode.backendUnavailable, count: 3),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: DayRecapStrip(framed: false)),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('3 fallite'), findsOneWidget);
    final bordered = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) => (c.decoration as BoxDecoration?)?.border != null);
    expect(bordered, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le run vecchie senza verdetto sono dichiarate, non nascoste', (
    tester,
  ) async {
    await pump(
      tester,
      const DayRecap(
        total: 2,
        passed: 0,
        withConditions: 0,
        blocked: 0,
        failed: 0,
        unclassified: 2,
      ),
    );

    expect(find.textContaining('senza verdetto'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('legge il grafo vero attraverso il provider, non dati finti', (
    tester,
  ) async {
    // Il collegamento che conta: le run registrate diventano il riassunto.
    final now = DateTime(2026, 8, 28, 20);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          recapClockProvider.overrideWithValue(() => now),
          agentRunsProvider.overrideWithValue([
            AgentRunInfo(
              nodeId: 'a',
              prompt: 'x',
              startedAt: now.subtract(const Duration(hours: 1)),
              verdict: RunVerdict.failed,
              stopCode: StopCode.qaGateFailed,
            ),
          ]),
        ],
        child: const MaterialApp(home: Scaffold(body: DayRecapStrip())),
      ),
    );
    await tester.pump();

    expect(find.textContaining('1 fallita'), findsOneWidget);
    expect(
      find.textContaining('controlli di qualità non superati'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('toccando il riassunto si arriva alle run', (tester) async {
    // Un riassunto che non porta da nessuna parte lascia in sospeso la
    // domanda successiva: quali run, e cosa hanno fatto.
    var pushed = '';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dayRecapProvider.overrideWithValue(
            const DayRecap(
              total: 1,
              passed: 1,
              withConditions: 0,
              blocked: 0,
              failed: 0,
              unclassified: 0,
            ),
          ),
        ],
        child: MaterialApp(
          home: const Scaffold(body: DayRecapStrip()),
          onGenerateRoute: (settings) {
            pushed = settings.name ?? '';
            return MaterialPageRoute(builder: (_) => const SizedBox());
          },
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(DayRecapStrip));
    await tester.pumpAndSettle();

    expect(pushed, '/agent-runs');
    await tester.pumpWidget(const SizedBox());
  });
}
