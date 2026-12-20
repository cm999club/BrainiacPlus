import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/theme/glassmorphism.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_log_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import 'settings_screen_fakes.dart' show SeededSettings;

class _FakeDs4 extends Ds4ControlService {
  _FakeDs4(this.log)
    : super(isLinux: true, home: '/fake', pathExists: (_) => true);
  final String log;

  /// Quante volte il pannello ha letto il log.
  int reads = 0;

  @override
  Future<String> tailLog() async {
    reads++;
    return log;
  }
}

/// The engines' probe as the badge reads it: every engine [up] or not.
Override _engines({required bool up}) => enginesLiveProvider.overrideWith(
  (ref) async => EngineLive(up: {for (final e in LocalAiBackend.values) e: up}),
);

void main() {
  // The panel reads the profiles' totals from the settings store: an empty
  // one.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('classifyLogLine spots errors and warnings', () {
    expect(
      classifyLogLine('ggml_cuda: out of memory allocating'),
      LogLineLevel.error,
    );
    expect(classifyLogLine('request failed: 500'), LogLineLevel.error);
    expect(classifyLogLine('WARNING: slow prefill'), LogLineLevel.warning);
    expect(classifyLogLine('prefill 1024 tok/s'), LogLineLevel.normal);
  });

  // Il pannello e la card «Binario ds4» leggono la stessa coda: prima il
  // pannello aveva parole sue, e due card una sopra l'altra dicevano
  // «Nessun problema» ed «Errori nel log» per le stesse righe.
  test('classifyLogLine calls an error what «Binario ds4» calls one', () {
    expect(
      classifyLogLine('refusing to start: port 8000 busy'),
      LogLineLevel.error,
    );
    expect(classifyLogLine('model not device-cached'), LogLineLevel.error);
    // Il client che se ne va a metà risposta non è un guasto del server.
    expect(
      classifyLogLine('client stream write failed: broken pipe'),
      LogLineLevel.normal,
    );
  });

  testWidgets('the badge tells the real state and «Solo problemi» filters', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(
            _FakeDs4(
              'loading model\nWARNING: slow disk\nready on :8000\nerror: out of memory',
            ),
          ),
          _engines(up: false),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(refreshEvery: Duration(hours: 1)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // DS4 si accende a richiesta: spento è normale, grigio come nella
    // testata del motore. Prima qui era rosso, un guasto che non c'era.
    expect(find.text('Spento'), findsOneWidget);
    expect(
      tester.widget<StatusPill>(find.byType(StatusPill).first).tone,
      StatusTone.idle,
    );
    // Accanto, quanti problemi ha il log: era un FilterChip che sembrava
    // un pulsante.
    expect(find.text('2 problemi'), findsOneWidget);
    expect(find.text('live'), findsNothing);
    expect(find.textContaining('ready on :8000'), findsOneWidget);

    await tester.tap(find.text('Problemi (2)'));
    await tester.pump();
    expect(find.textContaining('ready on :8000'), findsNothing);
    expect(find.textContaining('out of memory'), findsOneWidget);
  });

  testWidgets('the badge speaks of the engine of the panel, not the one in '
      'use', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => SeededSettings(
              const ExtendedAppSettings(aiBackendPreset: 'ds4'),
            ),
          ),
          backendLiveStatusProvider.overrideWith(
            (ref) async => BackendLiveStatus.offline,
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {LocalAiBackend.ds4: false, LocalAiBackend.llamacpp: true},
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                engine: LocalAiBackend.llamacpp,
                title: 'Log di Qwen (llama.cpp)',
                readLog: (_) async => 'ready on :8081',
                refreshEvery: const Duration(hours: 1),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('Acceso'), findsOneWidget);
  });

  testWidgets('before the engines\' first round the badge says it checks', (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          enginesLiveProvider.overrideWith(
            (ref) => Completer<EngineLive>().future,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                readLog: (_) async => 'ok',
                refreshEvery: const Duration(hours: 1),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('Controllo…'), findsOneWidget);
  });

  testWidgets('another server\'s log goes through the same panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_FakeDs4('ds4 line')),
          _engines(up: true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                readLog: (_) async => 'qwen: n_gen = 600, tg = 67 t/s',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('tg = 67 t/s'), findsOneWidget);
    expect(find.textContaining('ds4 line'), findsNothing);
  });

  testWidgets('the DS4 panel copies the log path, in Italian', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_FakeDs4('ds4 line')),
          _engines(up: true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(refreshEvery: Duration(hours: 1)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(findTooltip('Copia il percorso del log'));
    await tester.pump();

    expect(copied, '/fake/ai/logs/ds4-server.log');
    expect(find.text('Percorso del log copiato'), findsOneWidget);
  });

  testWidgets('the title keeps the free room, the badge sits beside it', (
    tester,
  ) async {
    // Con il pulsante del percorso le icone a destra sono tre: se il
    // titolo spartisce lo spazio libero con un Spacer, si tronca (o
    // sparisce) anche quando la riga ha posto.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_FakeDs4('ds4 line')),
          _engines(up: true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: 800,
                  child: Ds4LogPanel(refreshEvery: Duration(hours: 1)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final title = find.text('Log di DwarfStar (DS4)');
    expect(
      tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
      false,
    );
    expect(
      tester.getTopLeft(find.byType(StatusPill).first).dx -
          tester.getTopRight(title).dx,
      lessThan(40),
    );
  });

  // «Rileggi adesso» era un IconButton suo, da 48 px e quasi bianco: ora
  // è l'icona di aggiornamento condivisa delle impostazioni.
  testWidgets('«Rileggi adesso» è l\'icona condivisa e rilegge il log', (
    tester,
  ) async {
    final ds4 = _FakeDs4('ds4 line');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(ds4),
          _engines(up: true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(refreshEvery: Duration(hours: 1)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(SettingsRefreshButton), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SettingsRefreshButton),
        matching: findTooltip('Rileggi adesso'),
      ),
      findsOneWidget,
    );
    final before = ds4.reads;
    await tester.tap(find.byType(SettingsRefreshButton));
    await tester.pump();
    expect(ds4.reads, before + 1);
  });

  // Review control-4: a read every 3 s while the one before still ran.
  // ComfyUI's log is a `docker logs` process each time, killed only after
  // 20 s: with Docker slow, about seven piled up.
  testWidgets('one read at a time: a tick while a read still runs skips '
      'it, and the reads go on once it ends', (tester) async {
    var reads = 0;
    final slow = Completer<String>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_FakeDs4('ds4 line')),
          _engines(up: true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                readLog: (_) {
                  reads++;
                  return reads == 1 ? slow.future : Future.value('fresh line');
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 21));
    expect(reads, 1);

    // «Rileggi adesso» while it runs starts no second read either.
    await tester.tap(find.byType(SettingsRefreshButton));
    await tester.pump();
    expect(reads, 1);

    slow.complete('slow line');
    await tester.pump();
    expect(find.textContaining('slow line'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(reads, 2);
    expect(find.textContaining('fresh line'), findsOneWidget);
  });

  testWidgets('another server\'s panel offers no DS4 path, only its own', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ds4ControlServiceProvider.overrideWithValue(_FakeDs4('ds4 line')),
          _engines(up: true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                readLog: (_) async => 'qwen line',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(findTooltip('Copia il percorso del log'), findsNothing);
  });

  // L'ultimo GlassCard della scheda AI: un secondo vetro, col suo rientro
  // di 16 dentro quello di 16 della card, e un titolo a 14 dove le altre
  // card hanno 15.
  testWidgets('il pannello è una SettingsCard, col titolo delle card', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [_engines(up: true)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                readLog: (_) async => 'ok',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(GlassCard), findsNothing);
    expect(find.byType(SettingsCard), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Log di DwarfStar (DS4)')).style,
      SettingsText.cardTitle,
    );
  });

  Future<void> pumpQwen(WidgetTester tester, String log) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [_engines(up: true)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                title: 'Log di Qwen (llama.cpp)',
                logFilePath: '/fake/ai/logs/qwen-server.log',
                readLog: (_) async => log,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  const qwenLog =
      'srv  update_slots: all slots are idle\n'
      'x | n_gen =  16189, tg =  44.48 t/s, tg_3s =  56.79 t/s\n'
      'x | n_gen =  16362, tg =  44.58 t/s, tg_3s =  56.52 t/s\n'
      'x |        eval time =  367523.90 ms / 16384 tokens (   22.43 ms per '
      'token,    44.58 tokens per second)\n'
      'x | draft acceptance = 0.60091 (10537 accepted / 17535 generated)\n';

  // Il log di Qwen è fatto quasi solo di righe di avanzamento, una ogni tre
  // secondi: la riga che conta, come è andata l'ultima risposta, scorreva
  // via. Ora la si legge in parole sopra il log, e l'avanzamento si
  // nasconde finché non lo si chiede.
  testWidgets('Qwen: the last answer in words, and the progress ticks only '
      'in «Tutto»', (tester) async {
    await pumpQwen(tester, qwenLog);

    expect(find.text('Log di Qwen (llama.cpp)'), findsOneWidget);
    expect(
      find.text(
        'Ultima risposta: 16.384 token in 6 min 8 s · 44,6 tok/s · bozza '
        'accettata 60%',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('n_gen =  16189'), findsNothing);
    expect(find.textContaining('all slots are idle'), findsOneWidget);

    await tester.tap(find.text('Tutto'));
    await tester.pump();
    expect(find.textContaining('n_gen =  16189'), findsOneWidget);
  });

  testWidgets('Qwen copies its own log path', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpQwen(tester, qwenLog);
    await tester.tap(findTooltip('Copia il percorso del log'));
    await tester.pump();
    expect(copied, '/fake/ai/logs/qwen-server.log');
  });

  testWidgets('no problems: no pill, and «Problemi (0)» cannot be chosen', (
    tester,
  ) async {
    await pumpQwen(tester, qwenLog);
    expect(find.textContaining('problem'), findsNothing);
    final problems = tester
        .widget<SegmentedButton<LogView>>(find.byType(SegmentedButton<LogView>))
        .segments
        .firstWhere((s) => s.value == LogView.problems);
    expect(problems.enabled, isFalse);
  });

  testWidgets('an empty log is one line, not a black box of 260 px', (
    tester,
  ) async {
    await pumpQwen(tester, '');
    expect(
      find.text('Il log è ancora vuoto: il server non ha scritto niente.'),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(SettingsCard)).height, lessThan(220));
  });

  testWidgets('«al tetto» is read against the totals of the profiles, not a '
      'number of the panel\'s own', (tester) async {
    const fileLog = """
818.45.380.257 I slot print_timing: id  2 | task 1 | prompt eval time =     143.01 ms /     4 tokens (   35.75 ms per token,    27.97 tokens per second)
818.45.380.259 I slot print_timing: id  2 | task 1 |        eval time =   9000.00 ms /   401 tokens (   22.43 ms per token,    44.58 tokens per second)
818.45.380.651 I slot      release: id  2 | task 1 | stop processing: n_tokens = 900, truncated = 0
818.58.954.324 I slot print_timing: id  2 | task 2 | prompt eval time =     143.01 ms /     4 tokens (   35.75 ms per token,    27.97 tokens per second)
818.58.954.327 I slot print_timing: id  2 | task 2 |        eval time =  367523.90 ms / 16384 tokens (   22.43 ms per token,    44.58 tokens per second)
818.58.954.608 I slot      release: id  2 | task 2 | stop processing: n_tokens = 30223, truncated = 0
""";
    Future<void> pump(Set<int> caps) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _engines(up: true),
            replyCapsProvider.overrideWithValue(caps),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Ds4LogPanel(
                  refreshEvery: const Duration(hours: 1),
                  title: 'Log di Qwen (llama.cpp)',
                  logFilePath: '/logs/qwen-server.log',
                  readFile: (path) async =>
                      (text: fileLog, modified: DateTime(2026, 10, 12, 9, 4)),
                  readLog: (_) async => 'script',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    // The agent's 16 384 is no cap here: a reply of 401 is, and the panel
    // says that total and not another.
    await pump({401});
    expect(
      find.text('Nel log: 2 richieste, 1 al tetto di 401 token'),
      findsOneWidget,
    );

    // Both totals are caps of some profile: the count says two, and does not
    // pick a number.
    await pump({401, 16384});
    expect(find.text('Nel log: 2 richieste, 2 al tetto'), findsOneWidget);

    // No profile with a limit: nothing is at a cap.
    await pump(const {});
    expect(find.text('Nel log: 2 richieste'), findsOneWidget);
    expect(find.textContaining('Al tetto:'), findsNothing);
  });

  // Gli script danno 30 righe: su Qwen un minuto e mezzo di avanzamento.
  // Il file letto direttamente dà ore di storia, e le richieste finite si
  // leggono una per una, datate dall'ultima scrittura del file.
  testWidgets('the file is read directly: requests listed, dated, and the '
      'ones cut at the cap explained', (tester) async {
    const fileLog = """
812.37.713.121 I slot launch_slot_: id  2 | task 34941 | processing task, is_child = 0
818.45.380.257 I slot print_timing: id  2 | task 34941 | prompt eval time =     143.01 ms /     4 tokens (   35.75 ms per token,    27.97 tokens per second)
818.45.380.259 I slot print_timing: id  2 | task 34941 |        eval time =  367523.90 ms / 16384 tokens (   22.43 ms per token,    44.58 tokens per second)
818.45.380.651 I slot      release: id  2 | task 34941 | stop processing: n_tokens = 30223, truncated = 0
818.50.000.000 W srv         alloc:  - prompt state size 8744.318 MiB exceeds cache size limit 8192.000 MiB, skipping
""";
    var scriptReads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [_engines(up: true)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Ds4LogPanel(
                refreshEvery: const Duration(hours: 1),
                title: 'Log di Qwen (llama.cpp)',
                logFilePath: '/logs/qwen-server.log',
                readFile: (path) async =>
                    (text: fileLog, modified: DateTime(2026, 10, 12, 9, 4, 30)),
                readLog: (_) async {
                  scriptReads++;
                  return 'script';
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(scriptReads, 0);
    expect(
      find.text('Nel log: 1 richiesta, 1 al tetto di 16.384 token'),
      findsOneWidget,
    );
    expect(
      find.text(
        '09:04 · 16.384 token in 6 min 8 s · 44,6 tok/s · prompt 4 token · '
        'contesto 30.223 · al tetto',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Al tetto: una risposta si è fermata'),
      findsOneWidget,
    );
    // Not a number written in the panel: the profile's.
    expect(find.textContaining(kSettingsModelParams), findsOneWidget);
    // The cache warning has a known meaning: said under «Cosa vuol dire».
    expect(find.text('Cosa vuol dire'), findsOneWidget);
    expect(find.textContaining('cache dei prompt'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'release');
    await tester.pump();
    expect(find.text('1 riga con «release».'), findsOneWidget);
    expect(find.textContaining('launch_slot_'), findsNothing);
  });

  testWidgets('no file: the script\'s tail, as before', (tester) async {
    await pumpQwen(tester, 'srv  update_slots: all slots are idle');
    expect(find.textContaining('all slots are idle'), findsOneWidget);
  });

  test('no English log viewer is left in Settings', () {
    final english = RegExp(
      r"'(Copy path|Log path copied|DS4 server log|Refresh|Close)'",
    );
    final offenders = [
      for (final f in Directory(
        'lib/features/settings',
      ).listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            english.hasMatch(f.readAsStringSync()))
          f.path,
    ];
    expect(offenders, isEmpty);
  });
}
