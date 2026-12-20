import 'dart:async';

import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/screens/pages/engine_log_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/settings_subpage.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_binary_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_log_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import '../../../../support/find_tooltip.dart';

// «Registro del motore»: il binario di ds4 e il log del server di DS4 o di
// Qwen stavano in linea nella scheda Motore, sempre aperti; ora hanno questa
// pagina (spec 2026-11-19-settings-ia, «Pagine dedicate e dialog»), che si
// apre dalla riga `EngineLogLinkRow` (engine_log_link_row_test.dart). Le
// prove del binario nella scheda sono qui, con le stesse asserzioni.

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings settings) : super(_NullStorage()) {
    state = settings;
  }
}

/// Le ultime righe che `ds4ctl log` e `qwenctl log` stampano: un server che
/// parte e ascolta, nessun errore.
const _serverLog =
    'srv  load_model: loading model\n'
    'srv  main: server is listening on http://127.0.0.1:8000\n';

/// Nessun processo vero: lo script, quando c'è, risponde a `log` con
/// [_serverLog], e a ogni altro comando niente.
class _FakeRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(
    exitCode: 0,
    stdout: a.join(' ') == 'log' ? _serverLog : '',
    stderr: '',
  );
}

/// `ds4ctl`, se [ds4Script]: la sola fonte del «c'è lo script», da cui la
/// pagina (ds4ControlAvailableProvider) e il pannello del log leggono. Prima
/// le prove dicevano «c'è» al provider e «non c'è» al servizio: la pagina si
/// apriva, e il pannello mostrava «Script di controllo non trovato».
Ds4ControlService _ds4Service({required bool ds4Script}) => Ds4ControlService(
  runner: _FakeRunner(),
  home: '/home/tester',
  isLinux: true,
  pathExists: (p) => ds4Script && p.endsWith('/ds4ctl'),
);

final _binary = Ds4BinaryInfo(
  path: '/home/tester/ai/ds4/ds4-server',
  exists: true,
  sizeBytes: 9345008,
  modified: DateTime(2026, 7, 13, 2, 38),
  running: false,
  runningReplaced: false,
);

/// Ogni motore acceso, come lo dice la sonda dei motori.
const _allUp = EngineLive(
  up: {
    LocalAiBackend.ollama: true,
    LocalAiBackend.ds4: true,
    LocalAiBackend.llamacpp: true,
    LocalAiBackend.custom: true,
  },
);

/// La scheda «sotto», e la pagina di [engine] spinta sopra come la apre la
/// riga. [preset] è il motore in uso; [ds4Script] e [qwenScript]: se
/// `ds4ctl` e `qwenctl` ci sono; [ollama] è il servizio di Ollama, col suo
/// journal, e [unit] la sua unità (null: non ha ancora risposto). La spia
/// del pannello legge la sonda dei motori: [liveNow] a ogni giro, ogni
/// motore acceso senza. Con [control] start, stop e riavvii di DS4 e Qwen
/// arrivano a lui, e la sonda di un riavvio non sente niente.
Future<ProviderContainer> _open(
  WidgetTester tester, {
  required String preset,
  required LocalAiBackend engine,
  bool ds4Script = false,
  bool qwenScript = false,
  Size size = const Size(1280, 2400),
  // I temi dell'app, chiaro o scuro; null: il tema scuro di Flutter.
  bool? dark,
  FakeOllamaServiceControl? ollama,
  OllamaUnit? unit = OllamaUnit.present,
  EngineLive Function()? liveNow,
  FakeEngineControl? control,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      // A tree of its own: a second _open in one test starts over, with
      // its own overrides and no page left on the stack.
      key: UniqueKey(),
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(aiBackendPreset: preset)),
        ),
        ds4ControlServiceProvider.overrideWithValue(
          _ds4Service(ds4Script: ds4Script),
        ),
        ds4BinaryInfoProvider.overrideWithValue(_binary),
        localServerControlProvider.overrideWithValue(
          LocalServerControl(
            runner: _FakeRunner(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (p) => qwenScript && p.endsWith('/qwenctl'),
          ),
        ),
        enginesLiveProvider.overrideWith(
          (ref) async => liveNow?.call() ?? _allUp,
        ),
        // Nessun systemctl, journalctl o /proc veri.
        ...engineMachineFakes(ollama: ollama, unit: unit),
        if (control != null) ...[
          engineControlProvider.overrideWithValue(control),
          engineProbeProvider.overrideWithValue(
            EngineProbe(getJson: (_) async => null),
          ),
        ],
      ],
      child: MaterialApp(
        theme: dark == null ? ThemeData.dark() : AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: dark == null || dark ? ThemeMode.dark : ThemeMode.light,
        home: const Scaffold(body: Text('la scheda')),
      ),
    ),
  );
  final tab = tester.element(find.text('la scheda'));
  // Come la riga: la pagina si spinge, e la si lascia andare.
  unawaited(EngineLogPage.open(tab, engine));
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tab);
}

/// Il journal di Ollama che non risponde finché la prova non lo dice.
class _SlowJournal extends FakeOllamaServiceControl {
  final pending = Completer<OllamaJournal>();

  @override
  Future<OllamaJournal> journal() => pending.future;
}

/// Il journal di Ollama che cambia fra una lettura e l'altra: [answers] in
/// ordine, l'ultima per sempre.
class _ChangingJournal extends FakeOllamaServiceControl {
  _ChangingJournal(this.answers);

  final List<OllamaJournal> answers;
  var reads = 0;

  @override
  Future<OllamaJournal> journal() async {
    final i = reads < answers.length ? reads : answers.length - 1;
    reads++;
    return answers[i];
  }
}

Finder _binarySection() =>
    find.widgetWithText(CollapsibleSection, 'Binario ds4');

void main() {
  testWidgets('il titolo è quello della riga che la apre', (tester) async {
    await _open(
      tester,
      preset: 'ds4',
      engine: LocalAiBackend.ds4,
      ds4Script: true,
    );

    final page = tester.widget<SettingsSubpage>(find.byType(SettingsSubpage));
    expect(page.title, 'Registro del motore');
    expect(EngineLogPage.title, 'Registro del motore');
    expect(find.text('Registro del motore'), findsOneWidget);
    expect(find.text(page.subtitle), findsOneWidget);
    expect(find.text('la scheda'), findsNothing);
  });

  group('DS4: il binario e il log del suo server', () {
    // Anche il binario di ds4 era un pannello fatto a mano: icona Material,
    // titolo a 15 senza sottotitolo. Porta la testata condivisa.
    testWidgets('il binario ha la testata condivisa e l\'icona Lucide', (
      tester,
    ) async {
      await _open(
        tester,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
      );

      expect(_binarySection(), findsOneWidget);
      expect(find.byIcon(Icons.memory), findsNothing);
      expect(
        find.descendant(
          of: _binarySection(),
          matching: find.byIcon(AppIcons.binary),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _binarySection(),
          matching: find.text('Quale ds4 è sul disco e quale gira'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('Binario ds4')), findsOneWidget);
    });

    // Resta aperto senza toccarlo: gli errori che mostra servono proprio a
    // chi non sa ancora di doverli cercare.
    for (final (what, size) in [
      ('stretta', const Size(800, 1400)),
      ('larga', const Size(1400, 1400)),
    ]) {
      testWidgets('su una finestra $what il binario è aperto senza toccarlo', (
        tester,
      ) async {
        await _open(
          tester,
          preset: 'ds4',
          engine: LocalAiBackend.ds4,
          ds4Script: true,
          size: size,
        );

        final section = tester.widget<CollapsibleSection>(_binarySection());
        expect(section.collapsible, isFalse);
        await tester.ensureVisible(find.text('/home/tester/ai/ds4/ds4-server'));
        await tester.pump();
        expect(
          find.text('/home/tester/ai/ds4/ds4-server').hitTestable(),
          findsOneWidget,
        );
        expect(find.byType(Ds4BinaryCard), findsOneWidget);
      });
    }

    testWidgets('sotto il binario, il log di DS4', (tester) async {
      await _open(
        tester,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
      );

      final panel = find.byKey(const ValueKey('engine.log.ds4'));
      expect(panel, findsOneWidget);
      expect(tester.widget<Ds4LogPanel>(panel).title, 'Log di DwarfStar (DS4)');
      expect(
        tester.getTopLeft(panel).dy,
        greaterThan(tester.getBottomLeft(_binarySection()).dy),
      );
      expect(find.text('Log di Qwen (llama.cpp)'), findsNothing);
      // Il log c'è davvero: le righe di `ds4ctl log`, non il perché manca.
      expect(
        find.descendant(
          of: panel,
          matching: find.textContaining('listening on http://127.0.0.1:8000'),
        ),
        findsWidgets,
      );
      expect(
        find.textContaining('Script di controllo non trovato'),
        findsNothing,
      );
    });

    // Aperta da Sistema la pagina non ha sotto la testata del motore, che
    // era la sola a ripetere la sonda: la pillola diceva «Acceso» sopra un
    // log che il server lo diceva fermo.
    testWidgets('la pillola del log segue il motore anche senza la testata '
        'sotto', (tester) async {
      var up = true;
      final container = await _open(
        tester,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
        liveNow: () => EngineLive(up: {LocalAiBackend.ds4: up}),
      );
      String pill() => tester
          .widget<StatusPill>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('engine.log.ds4')),
                  matching: find.byType(StatusPill),
                )
                .first,
          )
          .label;
      expect(pill(), 'Acceso');

      up = false;
      container.invalidate(enginesLiveProvider);
      await tester.pumpAndSettle();
      expect(pill(), 'Spento');
    });

    // Review F4: DS4 closes its port as soon as it stops and opens it once
    // the model is loaded; the cards say «Riavvio…» all the while.
    testWidgets('la pillola del log dice «Riavvio…» mentre il controllo '
        'riavvia il motore, come le card', (tester) async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      final container = await _open(
        tester,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
        liveNow: () => const EngineLive(up: {LocalAiBackend.ds4: false}),
        control: control,
      );
      unawaited(
        container
            .read(engineControllerProvider.notifier)
            .restart(LocalAiBackend.ds4),
      );
      await tester.pump();
      await tester.pump();
      String pill() => tester
          .widget<StatusPill>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('engine.log.ds4')),
                  matching: find.byType(StatusPill),
                )
                .first,
          )
          .label;
      expect(pill(), 'Riavvio…');
      control.holds['stop ds4']!.complete((ok: true, message: 'Fatto.'));
      await tester.pumpAndSettle();
      expect(pill(), 'Spento');
    });
  });

  group('Qwen: il log di qwenctl', () {
    testWidgets('il pannello del log di Qwen, col suo file, e niente '
        'binario di ds4', (tester) async {
      await _open(
        tester,
        preset: 'llamacpp',
        engine: LocalAiBackend.llamacpp,
        qwenScript: true,
      );

      final panel = find.byKey(const ValueKey('engine.log.qwen'));
      expect(panel, findsOneWidget);
      final widget = tester.widget<Ds4LogPanel>(panel);
      expect(widget.title, 'Log di Qwen (llama.cpp)');
      expect(widget.logFilePath, '/home/tester/ai/logs/qwen-server.log');
      expect(widget.readLog, isNotNull);
      expect(find.text('Log di Qwen (llama.cpp)'), findsOneWidget);
      // Le righe di `qwenctl log`, non il perché mancano.
      expect(
        find.descendant(
          of: panel,
          matching: find.textContaining('listening on http://127.0.0.1:8000'),
        ),
        findsWidgets,
      );
      expect(find.textContaining('non trovato'), findsNothing);
      // Il percorso del file si copia: è quello di Qwen.
      expect(findTooltip('Copia il percorso del log'), findsOneWidget);
      expect(_binarySection(), findsNothing);
      expect(find.byType(Ds4BinaryCard), findsNothing);
    });
  });

  // Aperta su un motore che qui non ha un registro: dice perché, invece di
  // una pagina vuota.
  group('senza un registro da mostrare', () {
    for (final (what, preset, engine, ds4, qwen, unit, sentence) in [
      (
        'DS4 senza ds4ctl',
        'ds4',
        LocalAiBackend.ds4,
        false,
        true,
        OllamaUnit.present,
        'Il log di DS4 c\'è quando ds4ctl è in ~/ai/scripts.',
      ),
      (
        'Qwen senza qwenctl',
        'llamacpp',
        LocalAiBackend.llamacpp,
        true,
        false,
        OllamaUnit.present,
        'Il log di Qwen c\'è quando qwenctl è in ~/ai/scripts.',
      ),
      (
        'Ollama senza il suo servizio',
        'ollama',
        LocalAiBackend.ollama,
        true,
        true,
        OllamaUnit.missing,
        'Il log di Ollama è il journal di ollama.service: su questa '
            'macchina il servizio non c\'è o è disattivato.',
      ),
      (
        'Ollama col servizio disattivato',
        'ds4',
        LocalAiBackend.ollama,
        true,
        true,
        OllamaUnit.masked,
        'Il log di Ollama è il journal di ollama.service: su questa '
            'macchina il servizio non c\'è o è disattivato.',
      ),
    ]) {
      testWidgets('$what: lo dice, e non mostra nessun pannello', (
        tester,
      ) async {
        await _open(
          tester,
          preset: preset,
          engine: engine,
          ds4Script: ds4,
          qwenScript: qwen,
          unit: unit,
        );

        expect(find.byKey(const ValueKey('engine.log.none')), findsOneWidget);
        expect(find.text(sentence), findsOneWidget);
        expect(find.byType(Ds4LogPanel), findsNothing);
        expect(find.byType(Ds4BinaryCard), findsNothing);
      });
    }
  });

  // Sulla card del tema chiaro il bianco al 60 % delle righe d'aiuto sta
  // sotto 4,5:1: la frase che dice perché non c'è un registro va in bianco
  // pieno lì, e resta la riga d'aiuto nel tema scuro.
  for (final dark in [false, true]) {
    testWidgets('il perché si legge — tema ${dark ? 'scuro' : 'chiaro'}', (
      tester,
    ) async {
      await _open(
        tester,
        preset: 'custom',
        engine: LocalAiBackend.custom,
        dark: dark,
      );

      final text = find.textContaining('Personalizzato è un indirizzo');
      expect(
        tester.widget<Text>(text).style!.color,
        dark ? SettingsText.helper.color : Colors.white,
      );
    });
  }

  group('per engine', () {
    testWidgets('each engine\'s log, whatever engine is in use', (t) async {
      await _open(
        t,
        preset: 'ollama',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
        qwenScript: true,
      );
      expect(find.byKey(const ValueKey('engine.log.ds4')), findsOneWidget);
      await _open(
        t,
        preset: 'ollama',
        engine: LocalAiBackend.llamacpp,
        ds4Script: true,
        qwenScript: true,
      );
      expect(find.byKey(const ValueKey('engine.log.qwen')), findsOneWidget);
      expect(find.byKey(const ValueKey('engine.log.ds4')), findsNothing);
      expect(_binarySection(), findsNothing);
    });

    testWidgets('the engine in use changes, the page stays on its engine', (
      t,
    ) async {
      final container = await _open(
        t,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
        qwenScript: true,
      );
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            container
                .read(extendedSettingsProvider)
                .copyWith(aiBackendPreset: 'llamacpp'),
          );
      await t.pump();
      expect(find.byKey(const ValueKey('engine.log.ds4')), findsOneWidget);
      expect(find.byKey(const ValueKey('engine.log.qwen')), findsNothing);
    });

    testWidgets('Ollama: the journal of ollama.service', (t) async {
      await _open(
        t,
        preset: 'ds4',
        engine: LocalAiBackend.ollama,
        ollama: FakeOllamaServiceControl()
          ..journalAnswer = const OllamaJournal(
            text: 'nov 21 10:00 ollama[812]: msg="starting runner"',
          ),
      );
      final panel = find.byKey(const ValueKey('engine.log.ollama'));
      expect(panel, findsOneWidget);
      expect(find.textContaining('starting runner'), findsWidgets);
      final widget = t.widget<Ds4LogPanel>(panel);
      expect(widget.title, 'Log di Ollama (journal di sistema)');
      expect(widget.engine, LocalAiBackend.ollama);
      expect(widget.logFilePath, isNull);
      // A journal has no file of its own to copy.
      expect(findTooltip('Copia il percorso del log'), findsNothing);
      expect(
        find.text(
          'Cosa scrive il servizio di Ollama nel journal di sistema: avvii, '
          'caricamenti, errori.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a journal that refuses: said, with the command to run', (
      t,
    ) async {
      await _open(
        t,
        preset: 'ds4',
        engine: LocalAiBackend.ollama,
        ollama: FakeOllamaServiceControl()
          ..journalAnswer = const OllamaJournal(
            text: '',
            refusal:
                'Il journal di Ollama non si legge da qui: serve il gruppo '
                'adm o systemd-journal.',
          ),
      );
      final refused = find.byKey(const ValueKey('engine.log.ollama.refused'));
      expect(refused, findsOneWidget);
      expect(
        find.descendant(
          of: refused,
          matching: find.text(
            'Il journal di Ollama non si legge da qui: serve il gruppo adm o '
            'systemd-journal.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: refused, matching: find.text('Da un terminale:')),
        findsOneWidget,
      );
      expect(
        find.text('sudo journalctl -u ollama.service --no-pager -n 2000'),
        findsOneWidget,
      );
      expect(find.byType(Ds4LogPanel), findsNothing);
    });

    testWidgets('an empty journal says so, and a refusal that comes later '
        'shows as text', (t) async {
      final ollama = _ChangingJournal(const [
        OllamaJournal(text: ''),
        OllamaJournal(text: ''),
        OllamaJournal(
          text: '',
          refusal: 'Il journal di Ollama non si legge da qui: codice 1.',
        ),
      ]);
      await _open(
        t,
        preset: 'ds4',
        engine: LocalAiBackend.ollama,
        ollama: ollama,
      );
      expect(find.byKey(const ValueKey('engine.log.ollama')), findsOneWidget);
      expect(
        find.textContaining('Il journal di Ollama è vuoto.'),
        findsWidgets,
      );

      await t.tap(findTooltip('Rileggi adesso'));
      await t.pump();
      await t.pump();
      expect(
        find.textContaining(
          'Il journal di Ollama non si legge da qui: codice 1.',
        ),
        findsWidgets,
      );
    });

    testWidgets('while the journal or the unit has not answered: it says it '
        'reads', (t) async {
      final slow = _SlowJournal();
      await _open(
        t,
        preset: 'ds4',
        engine: LocalAiBackend.ollama,
        ollama: slow,
      );
      expect(find.text('Leggo il journal di Ollama…'), findsOneWidget);
      expect(find.byType(Ds4LogPanel), findsNothing);
      slow.pending.complete(const OllamaJournal(text: 'ollama[1]: ok'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('engine.log.ollama')), findsOneWidget);

      await _open(t, preset: 'ds4', engine: LocalAiBackend.ollama, unit: null);
      expect(find.text('Leggo il journal di Ollama…'), findsOneWidget);
      expect(find.byKey(const ValueKey('engine.log.none')), findsNothing);
    });

    testWidgets('Personalizzato: no log here, and why', (t) async {
      await _open(t, preset: 'custom', engine: LocalAiBackend.custom);
      expect(find.byKey(const ValueKey('engine.log.none')), findsOneWidget);
      expect(
        find.text(
          'Personalizzato è un indirizzo: il suo server scrive il log dove '
          'gira, non su questa macchina.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Il server personalizzato non ha un log su questa macchina.'),
        findsOneWidget,
      );
    });
  });

  // Per la card del motore: quale motore ha un registro da aprire qui.
  group('engineHasLog', () {
    for (final (engine, ds4, qwen, unit, expected) in [
      (LocalAiBackend.ds4, true, false, OllamaUnit.missing, true),
      (LocalAiBackend.ds4, false, true, OllamaUnit.present, false),
      (LocalAiBackend.llamacpp, false, true, OllamaUnit.missing, true),
      (LocalAiBackend.llamacpp, true, false, OllamaUnit.present, false),
      (LocalAiBackend.ollama, false, false, OllamaUnit.present, true),
      (LocalAiBackend.ollama, true, true, OllamaUnit.missing, false),
      (LocalAiBackend.ollama, true, true, OllamaUnit.masked, false),
      (LocalAiBackend.ollama, true, true, null, false),
      (LocalAiBackend.custom, true, true, OllamaUnit.present, false),
    ]) {
      testWidgets('${engine.name}, ds4ctl ${ds4 ? 'sì' : 'no'}, qwenctl '
          '${qwen ? 'sì' : 'no'}, unità $unit: $expected', (tester) async {
        bool? seen;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              extendedSettingsProvider.overrideWith(
                (ref) => _Seed(const ExtendedAppSettings()),
              ),
              ds4ControlServiceProvider.overrideWithValue(
                _ds4Service(ds4Script: ds4),
              ),
              localServerControlProvider.overrideWithValue(
                LocalServerControl(
                  runner: _FakeRunner(),
                  home: '/home/tester',
                  isLinux: true,
                  pathExists: (p) => qwen && p.endsWith('/qwenctl'),
                ),
              ),
              ...engineMachineFakes(unit: unit),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                seen = engineHasLog(ref, engine);
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pump();
        expect(seen, expected);
      });
    }
  });

  // `engineLogOf` è la condizione unica della riga e della pagina: quella
  // con cui la scheda Motore mostrava i pannelli in linea.
  group('engineLogOf', () {
    for (final (preset, ds4, qwen, expected) in [
      ('ds4', true, false, LocalAiBackend.ds4),
      ('ds4', false, true, null),
      ('llamacpp', false, true, LocalAiBackend.llamacpp),
      ('llamacpp', true, false, null),
      ('ollama', true, true, null),
      ('custom', true, true, null),
    ]) {
      testWidgets('$preset, ds4ctl ${ds4 ? 'sì' : 'no'}, qwenctl '
          '${qwen ? 'sì' : 'no'}: $expected', (tester) async {
        LocalAiBackend? seen;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              extendedSettingsProvider.overrideWith(
                (ref) => _Seed(ExtendedAppSettings(aiBackendPreset: preset)),
              ),
              ds4ControlServiceProvider.overrideWithValue(
                _ds4Service(ds4Script: ds4),
              ),
              localServerControlProvider.overrideWithValue(
                LocalServerControl(
                  runner: _FakeRunner(),
                  home: '/home/tester',
                  isLinux: true,
                  pathExists: (p) => qwen && p.endsWith('/qwenctl'),
                ),
              ),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                seen = engineLogOf(ref);
                return const SizedBox();
              },
            ),
          ),
        );
        expect(seen, expected);
      });
    }
  });

  group('si torna indietro', () {
    testWidgets('con Esc', (tester) async {
      await _open(
        tester,
        preset: 'ds4',
        engine: LocalAiBackend.ds4,
        ds4Script: true,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(EngineLogPage), findsNothing);
      expect(find.text('la scheda'), findsOneWidget);
    });

    testWidgets('con «Indietro»', (tester) async {
      await _open(
        tester,
        preset: 'llamacpp',
        engine: LocalAiBackend.llamacpp,
        qwenScript: true,
      );

      await tester.tap(findTooltip('Indietro (Esc)'));
      await tester.pumpAndSettle();

      expect(find.byType(EngineLogPage), findsNothing);
      expect(find.text('la scheda'), findsOneWidget);
    });
  });
}
