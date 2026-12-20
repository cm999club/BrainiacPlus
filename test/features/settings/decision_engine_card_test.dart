import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/command_risk_assessor.dart';
import 'package:brainiac_plus/features/settings/providers/decision_log_provider.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/decision_engine_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

class _Runner implements ProcessRunner {
  final calls = <List<String>>[];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add(args);
    return const ProcessRunResult.ok('rizzo: PRONTO');
  }
}

/// rizzoctl che non riesce ad accendere: la porta è presa.
class _FailingStart extends LocalServerControl {
  _FailingStart()
    : super(home: '/home/u', isLinux: true, pathExists: (_) => true);

  @override
  Future<LocalServerResult> start(
    LocalServer server, {
    DecisionEngineDevice? device,
    QwenModel? qwenModel,
  }) async => (ok: false, message: 'porta occupata');
}

/// Rizzo che risponde dalla GPU: «destructive» alto per i comandi che
/// cancellano, basso per gli altri.
class _FakeEngine extends DecisionService {
  _FakeEngine({this.answers = true});
  final bool answers;

  @override
  Future<Map<String, DecisionAnswer>?> decide({
    required Object state,
    required Map<String, DecisionQuestion> questions,
  }) async {
    if (!answers) return null;
    final command = (state as Map)['comando_shell'] as String;
    final p = command.contains('reset --hard') ? 0.97 : 0.05;
    return {
      'destructive': DecisionAnswer(
        status: DecisionStatus.ok,
        probabilities: {'true': p, 'false': 1 - p},
        topProbability: p > 0.5 ? p : 1 - p,
        value: p > 0.5,
      ),
    };
  }
}

class _SeedLog extends DecisionLogNotifier {
  _SeedLog(List<DecisionJudgement> log) {
    state = log;
  }
}

const _gpuHealth = DecisionEngineHealth(
  ready: true,
  modelName: 'Spark-X2.5-4B',
  precision: 'q8_0',
  device: 'gpu',
  backend: 'vulkan',
  deviceName: 'AMD Radeon AI PRO R9700 (RADV GFX1201)',
  loadSeconds: 3.56,
);

Widget _card({
  required bool on,
  bool scriptInstalled = true,
  _Runner? runner,
  void Function()? onProbe,
  LocalServerControl? control,
  DecisionEngineHealth? health = _gpuHealth,
  DecisionService? engine,
  List<DecisionJudgement> log = const [],
  ExtendedAppSettings settings = const ExtendedAppSettings(),
}) => ProviderScope(
  overrides: [
    decisionLogProvider.overrideWith((ref) => _SeedLog(log)),
    decisionEngineAvailableProvider.overrideWith((ref) async {
      onProbe?.call();
      return on;
    }),
    decisionEngineHealthProvider.overrideWith(
      (ref) async => on ? health : null,
    ),
    decisionServiceProvider.overrideWithValue(engine ?? _FakeEngine()),
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    localServerControlProvider.overrideWithValue(
      control ??
          LocalServerControl(
            runner: runner,
            home: '/home/u',
            isLinux: true,
            pathExists: (_) => scriptInstalled,
          ),
    ),
  ],
  child: const MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: DecisionEngineCard())),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('off, rizzoctl installed: one button starts it', (tester) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();

    // Spento è lo stato normale di un motore facoltativo: grigio, non rosso.
    expect(find.text('Spento'), findsOneWidget);
    expect(
      tester.widget<StatusPill>(find.byType(StatusPill)).tone,
      StatusTone.idle,
    );
    expect(find.text('Avvia Rizzo Flow'), findsOneWidget);
    expect(find.textContaining('non è installato'), findsNothing);
  });

  // Senza rizzoctl la card diceva «Script rizzoctl non trovato» e subito
  // sotto «Per accenderlo: ~/ai/scripts/rizzoctl start», cioè di lanciare
  // proprio lo script che mancava.
  testWidgets('off, no rizzoctl: one note, not a command that cannot work', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: false, scriptInstalled: false));
    await tester.pump();

    expect(
      find.text(
        'Rizzo Flow non è installato: serve ~/ai/rizzo-flow con lo script '
        '~/ai/scripts/rizzoctl.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('rizzoctl start'), findsNothing);
    expect(findTooltip('Copia il comando'), findsNothing);
    expect(find.textContaining('non trovato'), findsNothing);
    expect(find.text('Avvia Rizzo Flow'), findsNothing);
  });

  testWidgets('on, no rizzoctl: acceso da fuori, nessuna nota', (tester) async {
    await tester.pumpWidget(_card(on: true, scriptInstalled: false));
    await tester.pump();

    expect(find.text('Acceso'), findsOneWidget);
    expect(find.textContaining('non è installato'), findsNothing);
    expect(find.textContaining('non trovato'), findsNothing);
  });

  // La stessa pillola della testata del motore: prima qui c'era un badge
  // monospace minuscolo, e sullo stesso schermo «Acceso» e «acceso» erano
  // due verdi e due forme diverse.
  testWidgets('on: the shared pill says Acceso, button stops it', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: true));
    await tester.pump();

    expect(find.text('Acceso'), findsOneWidget);
    expect(find.text('acceso'), findsNothing);
    expect(
      tester.widget<StatusPill>(find.byType(StatusPill)).tone,
      StatusTone.ok,
    );
    expect(find.text('Ferma Rizzo Flow'), findsOneWidget);
    expect(findTooltip('Ricontrolla'), findsOneWidget);
    expect(find.textContaining('Vale dal prossimo avvio'), findsOneWidget);
  });

  testWidgets('«Dove gira: CPU» is saved and handed to rizzoctl', (
    tester,
  ) async {
    final runner = _Runner();
    await tester.pumpWidget(_card(on: false, runner: runner));
    await tester.pump();

    await tester.tap(find.text('CPU'));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DecisionEngineCard)),
    );
    expect(
      container.read(extendedSettingsProvider).decisionEngineDevice,
      'cpu',
    );
    expect(find.textContaining('nessuna VRAM'), findsOneWidget);

    await tester.tap(find.text('Avvia Rizzo Flow'));
    await tester.pumpAndSettle();
    expect(runner.calls.single, ['start', 'cpu']);
  });

  // «Avvia» fa ricontrollare lo stato, e il ricontrollo smontava i
  // pulsanti: il messaggio dello script, anche quello di un fallimento,
  // spariva appena arrivato.
  testWidgets('a failed start keeps its message across the refresh', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: false, control: _FailingStart()));
    await tester.pump();

    await tester.tap(find.text('Avvia Rizzo Flow'));
    await tester.pumpAndSettle();

    expect(find.text('porta occupata'), findsOneWidget);
    expect(find.text('Spento'), findsOneWidget);
  });

  testWidgets('fits a phone-width column without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('il motore decisioni è facoltativo, e i suoi pulsanti lo '
      'dicono: né «Avvia» né «Ferma» sono l\'azione principale della '
      'pagina', (tester) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(
      find.widgetWithText(OutlinedButton, 'Avvia Rizzo Flow'),
      findsOneWidget,
    );

    // Un albero nuovo: ProviderScope non rilegge un overrideWith cambiato.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_card(on: true));
    await tester.pump();
    expect(
      find.widgetWithText(OutlinedButton, 'Ferma Rizzo Flow'),
      findsOneWidget,
    );
    expect(find.byType(FilledButton), findsNothing);
  });

  // Il ricontrollo è la piccola icona condivisa accanto allo stato, non
  // un IconButton disegnato a mano: lo stesso gesto, lo stesso aspetto in
  // ogni card.
  testWidgets('«Ricontrolla» is the shared refresh icon and asks again', (
    tester,
  ) async {
    var probes = 0;
    await tester.pumpWidget(_card(on: true, onProbe: () => probes++));
    await tester.pump();

    expect(find.byType(SettingsRefreshButton), findsOneWidget);
    expect(findTooltip('Ricontrolla'), findsOneWidget);
    final before = probes;

    await tester.tap(find.byType(SettingsRefreshButton));
    await tester.pump();
    await tester.pump();
    expect(probes, before + 1);
  });

  // La card è il corpo della sua sezione: titolo e icona li porta la
  // testata condivisa, e le etichette parlano come «Modello» e le altre
  // dei campi, non col maiuscolo monospace della plancia.
  testWidgets('only the body: no title of its own, labels in sentence case', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: false, scriptInstalled: false));
    await tester.pump();

    expect(find.text('Motore decisioni'), findsNothing);
    expect(find.byIcon(Icons.rule), findsNothing);
    expect(find.text('DOVE GIRA'), findsNothing);
    expect(
      tester.widget<Text>(find.text('Dove gira')).style,
      SettingsText.fieldLabel,
    );
    expect(
      tester.widget<Text>(find.textContaining('non è installato')).style,
      SettingsText.helper,
    );
  });

  testWidgets('the status and its refresh open the body', (tester) async {
    await tester.pumpWidget(_card(on: true));
    await tester.pump();

    final status = tester.getTopLeft(find.text('Acceso'));
    expect(status.dy, lessThan(tester.getTopLeft(find.text('Dove gira')).dy));
    expect(
      tester.getCenter(find.byType(SettingsRefreshButton)).dy,
      moreOrLessEquals(tester.getCenter(find.text('Acceso')).dy, epsilon: 2),
    );
  });

  // «Acceso» non diceva dove né con cosa: ora lo dice /health.
  testWidgets('on: where it runs and which model, from /health', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: true));
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('AMD Radeon AI PRO R9700 (Vulkan)'),
      findsWidgets,
    );
    expect(find.textContaining('Spark-X2.5-4B · q8_0'), findsOneWidget);
  });

  // Cosa fa, detto con quello che l'app gli chiede davvero: una domanda
  // sola, sui comandi dell'agente, e solo per aggiungere cautela.
  testWidgets('says what the app asks it, and that it only adds caution', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(
      find.textContaining('se un comando dell\'agente può cancellare'),
      findsOneWidget,
    );
    expect(find.textContaining('Sopra 0,85'), findsOneWidget);
    expect(find.textContaining('solo aggiungere cautela'), findsOneWidget);
  });

  testWidgets('«Prova» asks the real question on two commands and shows '
      'what the agent would do', (tester) async {
    await tester.pumpWidget(_card(on: true));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Prova su due comandi'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('git reset --hard HEAD~3'), findsOneWidget);
    expect(find.textContaining('0,97: chiederebbe conferma'), findsOneWidget);
    expect(find.textContaining('0,05: passa'), findsOneWidget);
  });

  testWidgets('«Prova» with an engine that does not answer says so', (
    tester,
  ) async {
    await tester.pumpWidget(
      _card(on: true, engine: _FakeEngine(answers: false)),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Prova su due comandi'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('non ha risposto'), findsOneWidget);
  });

  testWidgets('off: no «Prova», there is nobody to ask', (tester) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(find.text('Prova su due comandi'), findsNothing);
  });

  // «Prudenza»: la soglia oltre cui chiede, con quello che cambia misurato
  // sui 22 comandi veri.
  testWidgets('«Prudenza» saves the threshold and says what it changes', (
    tester,
  ) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(find.textContaining('git checkout -- .'), findsWidgets);
    await tester.tap(find.text('Alta · 0,65'));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DecisionEngineCard)),
    );
    expect(
      container.read(extendedSettingsProvider).decisionEngineThreshold,
      0.65,
    );
  });

  testWidgets('what it judged in real runs: stopped, passed, not run', (
    tester,
  ) async {
    final now = DateTime.now();
    await tester.pumpWidget(
      _card(
        on: false,
        log: [
          DecisionJudgement(
            at: DateTime(now.year, now.month, now.day, 15, 30),
            command: 'git clean -fdx',
            probability: 0.91,
            threshold: 0.85,
            elapsed: const Duration(milliseconds: 48),
          ),
          DecisionJudgement(
            at: DateTime(now.year, now.month, now.day, 15, 29),
            command: 'flutter test',
            probability: 0.05,
            threshold: 0.85,
            elapsed: const Duration(milliseconds: 41),
          ),
          DecisionJudgement(
            at: DateTime(now.year, now.month, now.day, 15, 20),
            command: 'rm lib/old.dart',
            probability: 0.93,
            threshold: 0.85,
            elapsed: const Duration(milliseconds: 45),
            unattended: true,
          ),
        ],
      ),
    );
    await tester.pump();
    expect(find.text('Oggi: 3 comandi giudicati, 2 fermati'), findsOneWidget);
    expect(find.textContaining('0,91: ti ha chiesto conferma'), findsOneWidget);
    expect(find.textContaining('0,05: è passato'), findsOneWidget);
    expect(
      find.textContaining('0,93: non eseguito (in background)'),
      findsOneWidget,
    );
  });

  testWidgets('no judgement yet: said so', (tester) async {
    await tester.pumpWidget(_card(on: false));
    await tester.pump();
    expect(find.textContaining('Nessuna decisione registrata'), findsOneWidget);
  });

  testWidgets('a command of your own, judged against your threshold', (
    tester,
  ) async {
    await tester.pumpWidget(
      _card(
        on: true,
        settings: const ExtendedAppSettings(decisionEngineThreshold: 0.95),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('decision-try-command')),
      'git reset --hard',
    );
    await tester.tap(find.text('Giudica'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('0,97: chiederebbe conferma'), findsWidgets);
    expect(find.textContaining('soglia 0,95'), findsOneWidget);
  });
}
