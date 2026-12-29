// La pagina «Automazioni» (spec 2026-11-03 §4 e §7): una pagina sola che
// scorre, con la barra delle impostazioni, un'intestazione che dice cosa
// succede e quando, il banner dei blocchi, la lista e i modelli; e le
// intenzioni con cui ci si arriva (la lista, i modelli, una nuova
// precompilata).
import 'dart:async';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/navigation/automation_navigation_service.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/screens/automation_main_screen.dart';
import 'package:brainiac_plus/features/automation/services/automation_create_args.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;

import 'automation_test_harness.dart';

import '../../support/find_tooltip.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni ferme a [initial]: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

/// Una shell finta: dice cosa le si chiede.
class _FakeShell {
  final calls = <String>[];
  late final handle = ShellHandle(
    selectTab: (tab, {settingsTab}) => calls.add('tab:$tab'),
    goHome: () => calls.add('home'),
    route: () => null,
  );
}

const _title = 'Quello che faccio da solo, e quando';
const _subtitle =
    'Partono solo mentre BrainiacPlus è aperto, una alla volta sulla GPU.';
const _newKey = ValueKey('auto.page.new');
const _summaryKey = ValueKey('auto.page.summary');
const _summaryGlyphKey = ValueKey('auto.page.summary.glyph');
const _summaryFixKey = ValueKey('auto.page.summary.fix');

/// La riga del riassunto come si dice: intera, anche dove il pallino rosso
/// fa da separatore, e a virgole: il «·» letto ad alta voce è un rumore.
String summaryOf(WidgetTester tester) =>
    tester.widget<Semantics>(find.byKey(_summaryKey)).properties.label!;

/// Il testo del riassunto come si disegna.
Text summaryText(WidgetTester tester) => tester.widget<Text>(
  find.descendant(of: find.byKey(_summaryKey), matching: find.byType(Text)),
);

void main() {
  late AutomationTestBench bench;

  /// Le volte che la pagina ha chiesto l'editor, con quello che ci metteva.
  late List<AutomationDraft?> opened;

  /// Le stesse richieste, intere.
  late List<AutomationEditorRequest> requests;

  setUp(() async {
    bench = await AutomationTestBench.open();
    opened = [];
    requests = [];
    AutomationNavigationService().reset();
  });

  tearDown(() async {
    AutomationNavigationService().reset();
    await bench.close();
  });

  /// L'editor che la pagina chiede, contato invece che aperto: la guardia
  /// «uno alla volta» resta quella vera, dell'opener.
  AutomationEditorOpener countingOpener() => AutomationEditorOpener(
    show: (context, request) async {
      requests.add(request);
      opened.add(request.prefill);
      return null;
    },
  );

  /// La pagina sul banco. Con [preload] il controller ha già letto il
  /// database quando la pagina si apre, come nell'app: la plancia lo tiene
  /// vivo per la barra laterale (dashboard_screen.dart), e i fermi della
  /// lista entrano nell'albero del fuoco insieme agli altri.
  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    AutomationGate gate = AutomationGate.open,
    AutomationIntent intent = AutomationIntent.list,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    bool preload = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shown = ValueNotifier(!preload);
    await tester.pumpWidget(
      bench.scope(
        gate: gate,
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(settings),
          ),
          automationEditorOpenerProvider.overrideWithValue(countingOpener()),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: ValueListenableBuilder<bool>(
            valueListenable: shown,
            builder: (context, page, _) => page
                ? AutomationMainScreen(initialIntent: intent)
                : const _ControllerReader(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (preload) {
      shown.value = true;
      await tester.pumpAndSettle();
    }
  }

  group('la pagina', () {
    for (final size in const [
      Size(1440, 900),
      Size(1100, 760),
      Size(560, 900),
    ]) {
      testWidgets('a ${size.width.toInt()} px dice cosa è e come se ne crea '
          'una: titolo, promessa, primario e le due sezioni', (tester) async {
        await bench.seed([
          automation('a1'),
          automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
        ]);
        await pumpPage(tester, size: size);

        // Il nome dell'area lo dice l'Isola.
        expect(
          find.descendant(
            of: find.byType(IslandBar),
            matching: find.text('Automazioni'),
          ),
          findsOneWidget,
        );
        expect(find.text(_title), findsOneWidget);
        expect(find.text(_subtitle), findsOneWidget);
        expect(find.text('Le tue automazioni'), findsOneWidget);
        expect(find.text('Parti da un modello'), findsOneWidget);
        expect(summaryOf(tester), '2 attive, prossima oggi alle 08:00');
        // Il primario sta tutto nella finestra, anche stretta.
        final primary = tester.getRect(find.byKey(_newKey));
        expect(primary.left, greaterThanOrEqualTo(0));
        expect(primary.right, lessThanOrEqualTo(size.width));
        expect(primary.height, greaterThanOrEqualTo(40));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('niente sotto-schede, niente glifo Facebook, niente lente '
        'che non cerca: era l\'intestazione di prima', (tester) async {
      await pumpPage(tester);

      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TabBarView), findsNothing);
      expect(find.text('Automations'), findsNothing);
      expect(findTooltip('Test Facebook Automation'), findsNothing);
      expect(find.byIcon(Icons.facebook), findsNothing);
      expect(find.byIcon(Icons.search), findsNothing);
      // La strada di casa delle impostazioni, nello stesso posto.
      expect(findTooltip('Indietro (Esc)'), findsOneWidget);
      expect(findTooltip('Apri l\'Isola'), findsOneWidget);
    });

    testWidgets('il riassunto conta anche quelle da sistemare, in cifre '
        'tabellari, col pallino rosso accanto alla parola', (tester) async {
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
        automation('a3', name: 'Senza istruzione', prompt: null),
      ]);
      await pumpPage(tester);

      expect(
        summaryOf(tester),
        '2 attive, prossima oggi alle 08:00, 1 da sistemare',
      );
      final summary = summaryText(tester);
      expect(
        summary.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      // Il pallino fa da separatore: niente «·» subito prima, che faceva
      // due punti di fila.
      final spans = (summary.textSpan! as TextSpan).children!;
      expect(
        (spans.first as TextSpan).text,
        '2 attive · prossima oggi alle 08:00',
      );
      expect((spans.last as TextSpan).text, '1 da sistemare');
      // Il rosso sta sul pallino, come nella barra laterale; la parola
      // resta bianca.
      final dot = tester.widget<Container>(find.byKey(_summaryFixKey));
      expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
      final ink = summary.style!.color!;
      expect((ink.r, ink.g, ink.b), (1.0, 1.0, 1.0));
      // E a voce la riga intera, senza segnaposti e a virgole: prima Orca
      // la leggeva coi «·».
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          '2 attive, prossima oggi alle 08:00, 1 da sistemare',
        ),
        findsOneWidget,
      );
      expect(summaryOf(tester), isNot(contains('·')));
      semantics.dispose();
    });

    testWidgets('il riassunto si dice a virgole: «1 attiva, prossima oggi '
        'alle 08:00, 1 da sistemare»', (tester) async {
      await bench.seed([
        automation('a1'),
        automation('a3', name: 'Senza istruzione', prompt: null),
      ]);
      await pumpPage(tester);

      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(_summaryKey)).label,
        '1 attiva, prossima oggi alle 08:00, 1 da sistemare',
      );
      // Si vede coi «·» e il pallino, come prima.
      final spans = (summaryText(tester).textSpan! as TextSpan).children!;
      expect(
        (spans.first as TextSpan).text,
        '1 attiva · prossima oggi alle 08:00',
      );
      semantics.dispose();
    });

    testWidgets('il glifo del riassunto dice lo stato, non decora: neutro '
        'quando partono, quello di «Ferma» quando un blocco le ferma', (
      tester,
    ) async {
      await bench.seed([automation('a1')]);
      await pumpPage(tester);
      Icon glyph() => tester.widget<Icon>(find.byKey(_summaryGlyphKey));
      // Prima era corallo, il colore delle azioni, anche sopra «ferme».
      expect(glyph().icon, AppIcons.scheduledWork);
      expect(glyph().color, isNot(HudTheme.accent));
      expect(glyph().color!.a, closeTo(0.60, 0.01));
      expect(find.byKey(_summaryFixKey), findsNothing);

      await pumpPage(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );
      expect(summaryOf(tester), '1 ferma');
      // Lo stesso segno della riga ferma e del banner: prima qui era una
      // pausa ambra, nel banner un triangolo e sulle righe un cerchio-stop.
      expect(glyph().icon, AppIcons.power);
      expect(glyph().color, HudTheme.amber);
      expect(glyph().icon, kStoppedLook.icon);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.a1')),
          matching: find.byKey(const ValueKey('auto.row.tile.stopped')),
        ),
        findsOneWidget,
      );
      final banner = tester.widgetList<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('auto.banner.autonomy')),
          matching: find.byWidgetPredicate(
            (w) => w is Icon && w.color == HudTheme.amber,
          ),
        ),
      );
      expect(banner.single.icon, AppIcons.power);
    });

    testWidgets('mentre legge le automazioni il posto del riassunto resta: '
        'la pagina non salta quando arriva', (tester) async {
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
      ]);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      // Il primo frame: il database non ha ancora risposto.
      expect(find.byKey(_summaryKey), findsNothing);
      final before = tester.getTopLeft(find.text('Le tue automazioni')).dy;

      await tester.pumpAndSettle();
      expect(find.byKey(_summaryKey), findsOneWidget);
      expect(tester.getTopLeft(find.text('Le tue automazioni')).dy, before);
    });

    for (final scale in const [1.0, 1.5]) {
      testWidgets('il primario sta centrato sulla prima riga del titolo, '
          'anche coi caratteri a ×$scale', (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          bench.scope(
            extra: [
              extendedSettingsProvider.overrideWith(
                (ref) => _FixedSettings(const ExtendedAppSettings()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              builder: (context, child) => MediaQuery.withClampedTextScaling(
                minScaleFactor: scale,
                maxScaleFactor: scale,
                child: child!,
              ),
              home: const AutomationMainScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Prima uno scarto fisso di 14 px: a ×1,5 il bottone finiva 15 px
        // sopra il titolo.
        final title = tester.getRect(find.text(_title));
        final firstLine = title.top + 22 * scale * 1.25 / 2;
        expect(tester.getCenter(find.byKey(_newKey)).dy, closeTo(firstLine, 1));
      });
    }

    testWidgets('la legenda dei tasti ha il suo posto anche nascosta: con il '
        'fuoco da tastiera su una riga i modelli non scendono', (tester) async {
      // Prima, comparendo sotto la lista, spingeva giù la galleria di 32 px.
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
        automation('p1', name: 'In pausa', active: false),
      ]);
      await pumpPage(tester, size: const Size(1100, 760));
      double models() => tester.getTopLeft(find.text('Parti da un modello')).dy;
      final rest = models();

      // Col Tab fino alla prima riga: prima la barra e il primario.
      for (var i = 0; i < 12; i++) {
        if (FocusManager.instance.primaryFocus?.debugLabel == 'auto.row.a1') {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'auto.row.a1');
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      double modelsInPage() => models() + scroll.pixels;
      expect(modelsInPage(), rest);

      // La riga in pausa: la legenda cambia parola, e non si sposta niente.
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'auto.row.p1');
      expect(modelsInPage(), rest);
    });

    testWidgets('a 2× i glifi dell\'intestazione crescono col testo', (
      tester,
    ) async {
      await bench.seed([automation('a1')]);
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
            automationEditorOpenerProvider.overrideWithValue(countingOpener()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // Prima restavano a 16 e 18 accanto a parole alte 27 e 28 px.
      expect(tester.getSize(find.byKey(_summaryGlyphKey)), const Size(32, 32));
      expect(
        tester.getSize(
          find.descendant(
            of: find.byKey(_newKey),
            matching: find.byIcon(AppIcons.add),
          ),
        ),
        const Size(36, 36),
      );
    });

    testWidgets('fermate da un blocco globale, il riassunto dice «ferme» '
        'come le righe, non «attive» sopra il banner', (tester) async {
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
        automation('a3', name: 'Senza istruzione', prompt: null),
      ]);
      await pumpPage(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );

      expect(summaryOf(tester), '2 ferme, 1 da sistemare');
    });

    test('summaryLine: una ferma, e il resto com\'è nel riassunto', () {
      final now = AutomationTestBench.now;
      expect(
        summaryLine(
          const AutomationsSummary(active: 1, nextRun: null, needsFix: 0),
          now,
        ),
        '1 ferma',
      );
      final running = AutomationsSummary(
        active: 1,
        nextRun: DateTime(2026, 11, 4, 8),
        needsFix: 2,
      );
      expect(summaryLine(running, now), running.line(now));
      expect(
        summaryLine(
          const AutomationsSummary(active: 0, nextRun: null, needsFix: 0),
          now,
        ),
        isEmpty,
      );
    });

    testWidgets('senza automazioni il riassunto non c\'è: non c\'è niente '
        'da riassumere', (tester) async {
      await pumpPage(tester);

      expect(find.byKey(_summaryKey), findsNothing);
      expect(find.text(_title), findsOneWidget);
    });

    testWidgets('il primario e Ctrl+Maiusc+N aprono l\'editor di una nuova, '
        'vuoto; il tooltip dice il tasto', (tester) async {
      await pumpPage(tester);

      expect(findTooltip('Nuova automazione (Ctrl+Maiusc+N)'), findsOneWidget);
      await tester.tap(find.byKey(_newKey));
      await tester.pumpAndSettle();
      expect(opened, [null]);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(opened, [null, null]);
    });

    testWidgets('vuota, la pagina ha un solo corallo: il primario '
        'dell\'intestazione; «Nuova automazione» della lista è un '
        'secondario', (tester) async {
      await pumpPage(tester);
      expect(find.byKey(const ValueKey('auto.list.create')), findsOneWidget);

      bool coral(Color? c) =>
          c != null &&
          (c.r, c.g, c.b) ==
              (HudTheme.accent.r, HudTheme.accent.g, HudTheme.accent.b);
      final lit = <String>[];
      for (final e
          in find
              .byWidgetPredicate(
                (w) =>
                    w is ButtonStyleButton &&
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith('auto.'),
              )
              .evaluate()) {
        final button = e.widget as ButtonStyleButton;
        final style = button.style;
        if (coral(style?.backgroundColor?.resolve(const {})) ||
            coral(style?.foregroundColor?.resolve(const {})) ||
            coral(style?.side?.resolve(const {})?.color)) {
          lit.add((button.key! as ValueKey<String>).value);
        }
      }
      expect(lit, ['auto.page.new']);
    });

    testWidgets('il primario col fuoco: l\'anello, e il velo leggero di '
        'Material come il primario dell\'editor, non il bianco al 20 %', (
      tester,
    ) async {
      // Il bianco al 20 % sul corallo pieno portava la scritta bianca da
      // 3,1:1 a 2,5:1, proprio col fuoco; l'editor l'aveva già tolto.
      await pumpPage(tester);

      final style = tester
          .widget<ButtonStyleButton>(find.byKey(_newKey))
          .style!;
      expect(
        style.side!.resolve(const {WidgetState.focused}),
        const BorderSide(color: HudTheme.violetSoft, width: 2),
      );
      expect(style.side!.resolve(const {}), isNull);

      final ink = onColor(HudTheme.accent);
      final material = FilledButton.styleFrom(foregroundColor: ink);
      for (final state in const [
        WidgetState.focused,
        WidgetState.hovered,
        WidgetState.pressed,
      ]) {
        final veil = style.overlayColor!.resolve({state});
        expect(veil, material.overlayColor!.resolve({state}), reason: '$state');
        expect(
          contrastRatio(ink, Color.alphaBlend(veil!, HudTheme.accent)),
          greaterThan(2.75),
          reason: '$state',
        );
      }
    });

    testWidgets('un aspetto solo: righe, schede dei modelli e banner hanno la '
        'stessa superficie, «Esegui ora» e «Riaccendile» lo stesso '
        'secondario', (tester) async {
      await bench.seed([automation('a1')]);
      await pumpPage(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: true,
          switchOn: false,
        ),
        settings: const ExtendedAppSettings(automationEnabled: false),
      );

      Color? surfaceOf(Finder scope) {
        final box = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: scope,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.position == DecorationPosition.background &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).borderRadius ==
                          BorderRadius.circular(8),
                ),
                matchRoot: true,
              )
              .first,
        );
        return (box.decoration as BoxDecoration).color;
      }

      final template = AutomationTemplates.runnable.first;
      expect(
        surfaceOf(find.byKey(const ValueKey('auto.row.a1'))),
        AutomationInk.card,
      );
      expect(
        surfaceOf(find.byKey(ValueKey('auto.template.${template.id}'))),
        AutomationInk.card,
      );
      expect(
        surfaceOf(find.byKey(const ValueKey('auto.banner'))),
        AutomationInk.card,
      );

      final shared = AutomationInk.secondary(
        tester.element(find.byKey(const ValueKey('auto.page'))),
      );
      for (final key in ['auto.row.a1.run', 'auto.banner.switch.on']) {
        final style = tester
            .widget<ButtonStyleButton>(find.byKey(ValueKey(key)))
            .style!;
        for (final states in const [
          <WidgetState>{},
          {WidgetState.hovered},
          {WidgetState.focused},
          {WidgetState.pressed},
          {WidgetState.disabled},
        ]) {
          expect(
            style.foregroundColor!.resolve(states),
            shared.foregroundColor!.resolve(states),
            reason: '$key $states',
          );
          expect(
            style.side!.resolve(states),
            shared.side!.resolve(states),
            reason: '$key $states',
          );
          expect(
            style.overlayColor!.resolve(states),
            shared.overlayColor!.resolve(states),
            reason: '$key $states',
          );
        }
        expect(style.visualDensity, VisualDensity.standard, reason: key);
        expect(
          tester.getSize(find.byKey(ValueKey(key))).height,
          greaterThanOrEqualTo(40),
          reason: key,
        );
      }
    });

    testWidgets('«Usa questo modello» apre l\'editor dalla stessa strada, '
        'compilato dal modello', (tester) async {
      await pumpPage(tester);
      final template = AutomationTemplates.runnable[1];

      await tester.ensureVisible(
        find.byKey(ValueKey('auto.template.${template.id}.use')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('auto.template.${template.id}.use')),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      final request = requests.single;
      expect(request.original, isNull);
      expect(request.duplicate, isFalse);
      final expected = AutomationDraft.fromTemplate(template);
      expect(request.prefill!.instruction, expected.instruction);
      expect(request.prefill!.name, expected.name);
      expect(request.prefill!.schedule, expected.schedule);
      expect(request.prefill!.category, expected.category);
      // Le note non vengono dalla scheda: sono di chi scrive.
      expect(request.prefill!.description, isEmpty);
    });

    testWidgets('Ctrl+Maiusc+N funziona appena arrivati, prima di toccare '
        'qualunque cosa', (tester) async {
      await pumpPage(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(opened, [null]);
    });

    testWidgets('Ctrl+N resta «Nuovo progetto»: la pagina non lo prende e '
        'arriva alla shell', (tester) async {
      // La shell vera lega Ctrl+N sopra la pagina: qui un suo sostituto.
      final shellKeys = <String>[];
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
            automationEditorOpenerProvider.overrideWithValue(countingOpener()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: CallbackShortcuts(
              bindings: {
                const SingleActivator(
                  LogicalKeyboardKey.keyN,
                  control: true,
                ): () =>
                    shellKeys.add('nuovo progetto'),
              },
              child: const AutomationMainScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(shellKeys, ['nuovo progetto']);
    });

    testWidgets('col tema chiaro di sistema la pagina resta notte: sfondo e '
        'controlli Material scuri', (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.light,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(
        find.byKey(const ValueKey('auto.page')),
      );
      expect(scaffold.backgroundColor, HudTheme.background);
      expect(
        Theme.of(tester.element(find.byKey(_newKey))).brightness,
        Brightness.dark,
      );
    });

    testWidgets('Esc torna alla plancia, come dalle impostazioni', (
      tester,
    ) async {
      final shell = _FakeShell();
      NavigationService().attachShell(shell.handle);
      addTearDown(() => NavigationService().detachShell(shell.handle));
      await pumpPage(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(shell.calls, ['home']);
    });

    testWidgets('il banner c\'è solo quando qualcosa ferma tutto', (
      tester,
    ) async {
      await bench.seed([automation('a1')]);
      await pumpPage(tester);
      expect(find.byKey(const ValueKey('auto.banner')), findsNothing);

      await pumpPage(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );
      expect(find.byKey(const ValueKey('auto.banner')), findsOneWidget);
      expect(
        find.text(
          'Le automazioni pianificate sono ferme: l\'autonomia è «Solo su '
          'richiesta».',
        ),
        findsOneWidget,
      );
      // Sopra la lista, sotto l'intestazione.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('auto.banner'))).dy,
        lessThan(tester.getTopLeft(find.text('Le tue automazioni')).dy),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('auto.banner'))).dy,
        greaterThan(tester.getTopLeft(find.text(_title)).dy),
      );
    });
  });

  group('le intenzioni', () {
    testWidgets('«modelli» porta la galleria in vista, dopo il primo frame', (
      tester,
    ) async {
      // Una finestra bassa: la sezione dei modelli parte sotto la piega.
      await pumpPage(
        tester,
        size: const Size(560, 420),
        intent: AutomationIntent.models,
      );

      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(position.pixels, greaterThan(0));
      // Il titolo della sezione è in vista.
      final title = tester.getRect(find.text('Parti da un modello'));
      expect(title.top, greaterThanOrEqualTo(0));
      expect(title.bottom, lessThanOrEqualTo(420));
    });

    testWidgets('col risparmio energia «modelli» salta alla galleria nel '
        'primo frame, senza scorrere', (tester) async {
      // Il movimento si spegne anche col «Risparmio energia» dell'app, non
      // solo con la richiesta del sistema.
      tester.view.physicalSize = const Size(560, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(
                const ExtendedAppSettings(powerSaveEnabled: true),
              ),
            ),
            automationEditorOpenerProvider.overrideWithValue(countingOpener()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(
              initialIntent: AutomationIntent.models,
            ),
          ),
        ),
      );

      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      // Dopo il primo frame la pagina è già arrivata, e niente si muove.
      final landed = position.pixels;
      expect(landed, greaterThan(0));
      expect(position.isScrollingNotifier.value, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(position.pixels, landed);
      await tester.pumpAndSettle();
      expect(position.pixels, landed);
    });

    testWidgets('«lista» resta in cima', (tester) async {
      await pumpPage(tester, size: const Size(560, 420));

      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(position.pixels, 0);
      expect(opened, isEmpty);
    });

    testWidgets('«nuova» apre l\'editor con istruzione, nome e quando che la '
        'rotta ha portato', (tester) async {
      await pumpPage(
        tester,
        intent: const AutomationIntent.create(
          AutomationCreateArgs(
            instruction: 'Controlla i test dei progetti',
            name: 'Test rossi',
            cron: '0 9 * * 1',
          ),
        ),
      );

      expect(opened, hasLength(1));
      final draft = opened.single!;
      expect(draft.instruction, 'Controlla i test dei progetti');
      expect(draft.name, 'Test rossi');
      expect(draft.schedule, '0 9 * * 1');
      expect(draft.resolvedCron, '0 9 * * 1');
    });

    testWidgets('«nuova» senza niente da precompilare apre l\'editor vuoto', (
      tester,
    ) async {
      await pumpPage(tester, intent: const AutomationIntent.create());
      expect(opened, [null]);
    });

    testWidgets('un\'intenzione chiesta mentre la pagina è aperta arriva '
        'subito', (tester) async {
      await pumpPage(tester);
      AutomationNavigationService().request(
        const AutomationIntent.create(
          AutomationCreateArgs(instruction: 'Fai il backup'),
        ),
      );
      await tester.pumpAndSettle();

      expect(opened.single?.instruction, 'Fai il backup');
    });

    testWidgets('un editor alla volta: la chat che chiede una nuova '
        'automazione mentre ne stai modificando una non apre un secondo '
        'editor sopra il primo', (tester) async {
      await bench.seed([automation('a1', name: 'Alfa')]);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // L'editor vero, aperto da una riga: la guardia della pagina non lo
      // sapeva, e la chat ne apriva un altro sopra.
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.name')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.editor')), findsOneWidget);

      AutomationNavigationService().request(
        const AutomationIntent.create(
          AutomationCreateArgs(instruction: 'Fai il backup'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.editor')), findsOneWidget);
      expect(find.text('MODIFICA AUTOMAZIONE'), findsOneWidget);
      expect(find.text('NUOVA AUTOMAZIONE'), findsNothing);
    });

    testWidgets('la richiesta della chat con l\'editor già aperto non si '
        'perde in silenzio: lo dice, e «Apri» la apre dopo', (tester) async {
      await bench.seed([automation('a1', name: 'Alfa')]);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.name')));
      await tester.pumpAndSettle();

      // Prima la richiesta spariva: nessun editor nuovo, e nessuno lo diceva.
      AutomationNavigationService().request(
        const AutomationIntent.create(
          AutomationCreateArgs(instruction: 'Fai il backup dei documenti'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('MODIFICA AUTOMAZIONE'), findsOneWidget);
      expect(
        find.text(
          'C\'è già un editor aperto: chiudilo, poi «Apri» apre la nuova '
          'automazione.',
        ),
        findsOneWidget,
      );

      // Chiuso l'editor, «Apri» del toast apre quella chiesta, compilata.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.editor')), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('auto.toast')),
          matching: find.text('Apri'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('NUOVA AUTOMAZIONE'), findsOneWidget);
      expect(find.text('Fai il backup dei documenti'), findsWidgets);
    });

    testWidgets('un\'intenzione chiesta mentre la scheda sta cambiando la '
        'trova la pagina al suo arrivo', (tester) async {
      AutomationNavigationService().request(
        const AutomationIntent.create(AutomationCreateArgs(name: 'Prima')),
      );
      await pumpPage(tester);

      expect(opened.single?.name, 'Prima');
    });

    testWidgets('un\'intenzione che nessuna pagina raccoglie scade: un salto '
        'rifiutato non apre l\'editor la volta dopo', (tester) async {
      AutomationNavigationService().request(const AutomationIntent.create());
      // Un frame senza pagina: il salto non c'è stato.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      await pumpPage(tester);
      expect(opened, isEmpty);
    });

    testWidgets('openAutomations cambia scheda nella shell che c\'è e porta '
        'l\'intenzione alla pagina', (tester) async {
      final shell = _FakeShell();
      NavigationService().attachShell(shell.handle);
      addTearDown(() => NavigationService().detachShell(shell.handle));
      await pumpPage(tester);

      await openAutomations(
        tester.element(find.text(_title)),
        const AutomationIntent.create(AutomationCreateArgs(cron: '0 8 * * *')),
      );
      await tester.pumpAndSettle();

      expect(shell.calls, ['tab:${NavigationService.tabAutomation}']);
      expect(opened.single?.schedule, '0 8 * * *');
    });

    test('il vecchio indice di sotto-scheda diventa un\'intenzione', () {
      expect(AutomationIntent.fromIndex(0), AutomationIntent.list);
      expect(AutomationIntent.fromIndex(1), AutomationIntent.models);
      expect(AutomationIntent.fromIndex(2), const AutomationIntent.create());
      // Fuori misura (le quattro schede di una volta) o assente: la lista.
      expect(AutomationIntent.fromIndex(3), AutomationIntent.list);
      expect(AutomationIntent.fromIndex(-1), AutomationIntent.list);
      expect(AutomationIntent.fromIndex(null), AutomationIntent.list);
    });
  });

  group('il giro del Tab', () {
    /// Tre automazioni: con meno, a 1440×900, la pagina sta quasi tutta
    /// nella finestra e il giro non si sbaglia.
    Future<void> seedThree() => bench.seed([
      automation('a1'),
      automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
      automation('a3', name: 'Riepilogo serale', cron: '0 21 * * *'),
    ]);

    Future<void> tab(WidgetTester tester, {bool back = false}) async {
      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    bool inGallery() => _focusUnder(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('auto.template.'),
    );

    for (final back in [false, true]) {
      testWidgets(
        '${back ? 'Maiusc+Tab' : 'Tab'}: ogni fermo della pagina si vede '
        'quando ha il fuoco, e il giro torna alla barra in alto',
        (tester) async {
          // Prima, con la pagina scorsa fino ai modelli, l'ordine si
          // decideva dalla posizione sullo schermo: «Nuova automazione»,
          // scorsa via sopra la finestra, prendeva il fuoco a y = -470 e non
          // si vedeva, e l'Isola e la freccia indietro non tornavano più.
          _compactTheme();
          await seedThree();
          await pumpPage(tester);
          final top = tester
              .getTopLeft(find.byKey(const ValueKey('auto.page.scroll')))
              .dy;

          for (var i = 0; i < 40 && !inGallery(); i++) {
            await tab(tester, back: back);
          }
          expect(inGallery(), isTrue, reason: 'una scheda dei modelli');

          final bar = <String>{};
          for (var i = 0; i < 25; i++) {
            await tab(tester, back: back);
            final node = FocusManager.instance.primaryFocus!;
            if (node.debugLabel == 'island') bar.add('isola');
            if (_focusUnder(
              (w) => w is Tooltip && w.message == 'Indietro (Esc)',
            )) {
              bar.add('indietro');
            }
            if (_focusUnder(
              (w) => w.key == const ValueKey('auto.page.scroll'),
            )) {
              final rect = node.rect;
              final said = '${node.debugLabel ?? node.context?.widget}: $rect';
              expect(rect.top, greaterThanOrEqualTo(top - 0.5), reason: said);
              expect(rect.bottom, lessThanOrEqualTo(900.5), reason: said);
            }
          }
          expect(bar, {'isola', 'indietro'});
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    for (final hosted in [false, true]) {
      testWidgets('col toast aperto il Tab arriva anche alla sua azione'
          '${hosted ? ', con la pagina dentro una shell' : ''}', (
        tester,
      ) async {
        // Il toast vive nello Scaffold più in alto, fuori dal gruppo del
        // Tab della pagina: il giro deve arrivarci lo stesso.
        await seedThree();
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const page = AutomationMainScreen();
        await tester.pumpWidget(
          bench.scope(
            extra: [
              extendedSettingsProvider.overrideWith(
                (ref) => _FixedSettings(const ExtendedAppSettings()),
              ),
              automationEditorOpenerProvider.overrideWithValue(
                countingOpener(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: hosted ? const Scaffold(body: page) : page,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Spazio sulla prima riga: il toast con «Annulla».
        for (var i = 0; i < 12; i++) {
          if (FocusManager.instance.primaryFocus?.debugLabel == 'auto.row.a1') {
            break;
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('auto.toast')), findsOneWidget);

        var reached = false;
        for (var i = 0; i < 20 && !reached; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          reached = _focusUnder((w) => w.key == const ValueKey('auto.toast'));
        }
        expect(reached, isTrue);
      });
    }
  });

  group('l\'ordine del Tab', () {
    const arrow = 'tooltip:Indietro (Esc)';
    const island = 'island';
    const templates = [
      'auto.template.tmpl_projects_checkup',
      'auto.template.tmpl_disk_watch',
      'auto.template.tmpl_weekly_digest',
      'auto.template.tmpl_dependency_check',
    ];

    Future<void> seedTwo() => bench.seed([
      automation('a1', name: 'Alfa'),
      automation('a2', name: 'Beta', cron: '0 20 * * *'),
    ]);

    /// Un giro intero di Tab (di Maiusc+Tab con [back]): dalla freccia
    /// della barra in alto fino al fermo prima di tornarci.
    Future<List<String>> lap(WidgetTester tester, {bool back = false}) async {
      final seen = <String>[];
      for (var i = 0; i < 40; i++) {
        if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        seen.add(_stop());
      }
      final start = seen.indexOf(arrow);
      final end = seen.indexOf(arrow, start + 1);
      expect(start, greaterThanOrEqualTo(0), reason: '$seen');
      expect(end, greaterThan(start), reason: '$seen');
      return seen.sublist(start, end);
    }

    /// Il giro va con la pagina: la barra in alto prima di «Nuova
    /// automazione», poi i fermi dell'area in [expected]; Maiusc+Tab fa lo
    /// stesso giro al contrario.
    Future<void> expectPageOrder(
      WidgetTester tester,
      List<String> expected,
    ) async {
      final forward = await lap(tester);
      expect(
        [
          for (final stop in forward)
            if (stop.startsWith('auto.')) stop,
        ],
        expected,
        reason: '$forward',
      );
      expect(forward, contains(island));
      expect(
        forward.indexOf(island),
        lessThan(forward.indexOf('auto.page.new')),
        reason: '$forward',
      );

      final backward = await lap(tester, back: true);
      expect(
        [
          for (final stop in backward)
            if (stop.startsWith('auto.')) stop,
        ],
        expected.reversed.toList(),
        reason: '$backward',
      );
      expect([backward.first, ...backward.skip(1).toList().reversed], forward);
    }

    testWidgets('col controller già letto, com\'è nell\'app: «Nuova '
        'automazione» prima della lista, la lista prima dei modelli', (
      tester,
    ) async {
      // Prima l'ordine era quello in cui i fermi entravano nell'albero del
      // fuoco: la riga, letta prima che la pagina si aprisse, veniva prima
      // di «Nuova automazione», che sta sopra di lei.
      await seedTwo();
      await pumpPage(tester, preload: true);

      await expectPageOrder(tester, [
        'auto.page.new',
        'auto.row.a1',
        ...templates,
      ]);
    }, variant: _bothPlatforms);

    testWidgets('col controller che legge mentre la pagina si apre: la lista '
        'resta prima dei modelli', (tester) async {
      // Prima la riga, arrivata dopo le schede, veniva dopo i modelli.
      await seedTwo();
      await pumpPage(tester);

      await expectPageOrder(tester, [
        'auto.page.new',
        'auto.row.a1',
        ...templates,
      ]);
    }, variant: _bothPlatforms);

    testWidgets('la prima automazione, creata con la pagina aperta, sta nel '
        'giro al posto della lista', (tester) async {
      await pumpPage(tester, preload: true);
      expect(find.byKey(const ValueKey('auto.list.empty')), findsOneWidget);

      // Come la salva l'editor: dal controller.
      final created =
          await ProviderScope.containerOf(
                tester.element(find.byType(AutomationMainScreen)),
              )
              .read(automationControllerProvider.notifier)
              .createAutomation(automation('n1', name: 'Nuova'));
      expect(created, isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.row.n1')), findsOneWidget);

      await expectPageOrder(tester, [
        'auto.page.new',
        'auto.row.n1',
        ...templates,
      ]);
    }, variant: _bothPlatforms);

    testWidgets('col banner aperto: le sue scelte fra «Nuova automazione» e '
        'la lista, nell\'ordine in cui si leggono', (tester) async {
      // Prima il banner, arrivato dopo, veniva dopo la riga.
      await seedTwo();
      await pumpPage(
        tester,
        preload: true,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: false,
        ),
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
          automationEnabled: false,
        ),
      );
      expect(find.byKey(const ValueKey('auto.banner')), findsOneWidget);

      await expectPageOrder(tester, [
        'auto.page.new',
        'auto.banner.autonomy.onDemand',
        'auto.banner.autonomy.assisted',
        'auto.banner.autonomy.proactive',
        'auto.banner.switch.on',
        'auto.row.a1',
        ...templates,
      ]);
    }, variant: _bothPlatforms);

    /// Quattro automazioni, a 1100×600: i modelli stanno ben sotto la piega.
    Future<void> pumpLong(WidgetTester tester) async {
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('a2', name: 'Beta', cron: '0 20 * * *'),
        automation('a3', name: 'Gamma', cron: '0 21 * * *'),
        automation('a4', name: 'Delta', cron: '0 22 * * *'),
      ]);
      await pumpPage(tester, size: const Size(1100, 600), preload: true);
    }

    Future<void> backTab(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    /// Il fermo col fuoco è [stop], e si vede tutto nella finestra alta 600.
    void expectShown(String stop) {
      expect(_stop(), stop);
      final rect = FocusManager.instance.primaryFocus!.rect;
      expect(rect.top, greaterThanOrEqualTo(0), reason: '$rect');
      expect(rect.bottom, lessThanOrEqualTo(600), reason: '$rect');
    }

    testWidgets('appena aperta, Maiusc+Tab entra dal fondo e porta in vista '
        'dove arriva', (tester) async {
      // Il fuoco sta fuori dalla pagina (sullo scope di Esc): il primo
      // Maiusc+Tab lo porta all'ultima scheda dei modelli, che prima restava
      // a 1231-1500 px in una finestra alta 600.
      await pumpLong(tester);

      // Ultima sezione: i workflow di n8n (spec 2026-12-10, F5), il cui
      // «Ricontrolla» è l'ultimo fermo; un Maiusc+Tab in più porta ai
      // modelli.
      await backTab(tester);
      expectShown('tooltip:Ricontrolla');
      await backTab(tester);
      expectShown(templates.last);
    });

    testWidgets('dall\'azione del toast, Maiusc+Tab rientra nella pagina e '
        'porta in vista dove arriva', (tester) async {
      await pumpLong(tester);
      for (var i = 0; i < 12 && _stop() != 'auto.row.a1'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(_stop(), 'auto.row.a1');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('auto.toast')), findsOneWidget);
      for (var i = 0; i < 20 && !_stop().startsWith('auto.toast'); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(_stop(), 'auto.toast.action');

      // In cima alla pagina, come chi l'ha scorsa per leggerla.
      tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .jumpTo(0);
      await tester.pump();

      // Ultima sezione: i workflow di n8n (spec 2026-12-10, F5), il cui
      // «Ricontrolla» è l'ultimo fermo; un Maiusc+Tab in più porta ai
      // modelli.
      await backTab(tester);
      expectShown('tooltip:Ricontrolla');
      await backTab(tester);
      expectShown(templates.last);
    });

    testWidgets('un clic su una riga mezza nascosta le dà il fuoco senza far '
        'saltare la pagina', (tester) async {
      // Il fuoco entra nella pagina anche col clic (la riga lo prende, perché
      // i tasti agiscano su di lei): portarla in vista si fa solo per un
      // tasto, o la pagina scorrerebbe sotto il puntatore.
      await pumpLong(tester);
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('auto.page.scroll')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      final row = find.byKey(const ValueKey('auto.row.a1'));
      // La riga per metà sotto il bordo alto della lista.
      final viewport = tester.getRect(
        find.byKey(const ValueKey('auto.page.scroll')),
      );
      scroll.jumpTo(
        scroll.pixels +
            tester.getRect(row).top -
            viewport.top +
            tester.getSize(row).height / 2,
      );
      await tester.pump();
      final before = scroll.pixels;
      expect(tester.getRect(row).top, lessThan(viewport.top));

      await tester.tapAt(
        Offset(tester.getCenter(row).dx, viewport.top + 12),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(_stop(), 'auto.row.a1');
      expect(scroll.pixels, before);
    });
  });

  group('Esc tenuto giù', () {
    /// La pagina con l'editor, lo storico, il menu e la domanda veri, e la
    /// shell finta che dice quante volte si è tornati alla plancia. Con
    /// [toRow] il Tab porta il fuoco sulla prima riga; senza, resta dove la
    /// pagina appena aperta lo mette, sul nodo dello scope di Esc.
    Future<_FakeShell> pumpReal(
      WidgetTester tester, {
      required bool reduced,
      AutomationIntent intent = AutomationIntent.list,
      bool toRow = true,
    }) async {
      final shell = _FakeShell();
      NavigationService().attachShell(shell.handle);
      addTearDown(() => NavigationService().detachShell(shell.handle));
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('a2', name: 'Beta', cron: '0 20 * * *'),
      ]);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(
                ExtendedAppSettings(powerSaveEnabled: reduced),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: AutomationMainScreen(initialIntent: intent),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!toRow) return shell;
      for (var i = 0; i < 12; i++) {
        if (FocusManager.instance.primaryFocus?.debugLabel == 'auto.row.a1') {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'auto.row.a1');
      return shell;
    }

    /// Esc giù, mezzo secondo, cinque ripetizioni ogni 33 ms, poi su: come
    /// lo manda una tastiera tenuta premuta.
    Future<void> holdEsc(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 33));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    final surfaces = <String, (Future<void> Function(WidgetTester), String)>{
      'l\'editor pulito (Invio)': (
        (tester) => tester.sendKeyEvent(LogicalKeyboardKey.enter),
        'auto.editor',
      ),
      'lo storico (Ctrl+H)': (
        (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        },
        'auto.history',
      ),
      'il menu ⋯ (Maiusc+F10)': (
        (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.f10);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        },
        'auto.row.menu.run',
      ),
      '«Eliminare…?» (Canc)': (
        (tester) => tester.sendKeyEvent(LogicalKeyboardKey.delete),
        'auto.delete.dialog',
      ),
    };

    for (final reduced in [true, false]) {
      final motion = reduced ? 'movimento ridotto' : 'movimento pieno';
      surfaces.forEach((name, surface) {
        final (open, key) = surface;
        testWidgets('$name, $motion: il primo Esc la chiude, le ripetizioni '
            'restano in «Automazioni»', (tester) async {
          // Prima la prima ripetizione arrivava allo scope di Esc, che le
          // accetta: una per ripetizione, si tornava alla plancia.
          final shell = await pumpReal(tester, reduced: reduced);
          await open(tester);
          await tester.pumpAndSettle();
          expect(find.byKey(ValueKey(key)), findsOneWidget);

          await holdEsc(tester);

          expect(find.byKey(ValueKey(key)), findsNothing);
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'auto.row.a1');
          expect(shell.calls, isEmpty);
        }, variant: _bothPlatforms);
      });
    }

    testWidgets('un Esc solo, con niente di aperto, torna alla plancia una '
        'volta', (tester) async {
      final shell = await pumpReal(tester, reduced: true);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(shell.calls, ['home']);
    }, variant: _bothPlatforms);

    // Appena aperta, la pagina tiene il fuoco sul nodo dello scope di Esc,
    // sopra tutto quello che sta nella pagina. Un editor aperto da lì
    // (Ctrl+Maiusc+N, un clic, la chat o la rotta) chiudendosi ce lo
    // rimetteva, e ogni ripetizione arrivava allo scope, che le accetta:
    // cinque volte alla plancia.
    final fresh =
        <String, (AutomationIntent, Future<void> Function(WidgetTester)?)>{
          'Ctrl+Maiusc+N': (
            AutomationIntent.list,
            (tester) async {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
              await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
              await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
              await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
              await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
            },
          ),
          'un clic su «Nuova automazione»': (
            AutomationIntent.list,
            (tester) =>
                tester.tap(find.byKey(_newKey), kind: PointerDeviceKind.mouse),
          ),
          'un clic su un modello': (
            AutomationIntent.list,
            (tester) async {
              final use = find.byKey(
                const ValueKey('auto.template.tmpl_projects_checkup.use'),
              );
              await tester.ensureVisible(use);
              await tester.pumpAndSettle();
              await tester.tap(use, kind: PointerDeviceKind.mouse);
            },
          ),
          'la rotta /automation/create': (
            const AutomationIntent.create(),
            null,
          ),
          'la chat, con l\'editor compilato': (
            const AutomationIntent.create(
              AutomationCreateArgs(
                instruction: 'controlla i progetti',
                name: 'Controllo',
                cron: '0 8 * * *',
              ),
            ),
            null,
          ),
        };

    for (final reduced in [true, false]) {
      final motion = reduced ? 'movimento ridotto' : 'movimento pieno';
      fresh.forEach((name, entry) {
        final (intent, open) = entry;
        testWidgets('a pagina appena aperta, l\'editor da $name, $motion: '
            'il primo Esc lo chiude, le ripetizioni restano in '
            '«Automazioni»', (tester) async {
          final shell = await pumpReal(
            tester,
            reduced: reduced,
            intent: intent,
            toRow: false,
          );
          if (open != null) {
            expect(
              FocusManager.instance.primaryFocus?.debugLabel,
              'DashboardEscapeScope',
            );
            await open(tester);
            await tester.pumpAndSettle();
          }
          expect(find.byKey(const ValueKey('auto.editor')), findsOneWidget);

          await holdEsc(tester);

          expect(find.byKey(const ValueKey('auto.editor')), findsNothing);
          expect(shell.calls, isEmpty);
        }, variant: _bothPlatforms);
      });
    }

    testWidgets('Esc tenuto giù con niente di aperto torna alla plancia una '
        'volta sola', (tester) async {
      final shell = await pumpReal(tester, reduced: true, toRow: false);

      await holdEsc(tester);
      expect(shell.calls, ['home']);
    }, variant: _bothPlatforms);

    testWidgets('la guardia ferma solo le ripetizioni di Esc: Tab tenuto giù '
        'scorre ancora i fermi', (tester) async {
      await pumpReal(tester, reduced: true);
      expect(_stop(), 'auto.row.a1');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final first = _stop();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final second = _stop();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(first, 'auto.template.tmpl_projects_checkup');
      expect(second, 'auto.template.tmpl_disk_watch');
    }, variant: _bothPlatforms);
  });

  group('il fuoco dopo un gesto del banner', () {
    /// La pagina col cancello vero: segue le impostazioni, come nell'app,
    /// così il banner se ne va quando il gesto lo sblocca.
    Future<void> pumpLive(
      WidgetTester tester,
      ExtendedAppSettings settings, {
      bool seed = true,
    }) async {
      if (seed) {
        await bench.seed([
          automation('a1'),
          automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
        ]);
      }
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(settings),
            ),
            automationGateProvider.overrideWith(
              (ref) => AutomationGate(
                featureEnabled: true,
                autonomyAllows: ref.watch(
                  extendedSettingsProvider.select(
                    (s) => s.autonomyLevel.allowsScheduledWork,
                  ),
                ),
                switchOn: ref.watch(
                  extendedSettingsProvider.select((s) => s.automationEnabled),
                ),
              ),
            ),
            automationEditorOpenerProvider.overrideWithValue(countingOpener()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const AutomationMainScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Tab finché il fuoco non sta in [key].
    Future<void> tabTo(WidgetTester tester, String key) async {
      bool there() => _focusUnder((w) => w.key == ValueKey(key));
      for (var i = 0; i < 20 && !there(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(there(), isTrue, reason: key);
    }

    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    testWidgets(
      '«Assistito» scelto da tastiera: il banner se ne va, e il fuoco va '
      'alla lista, non torna a «Nuova automazione»',
      (tester) async {
        await pumpLive(
          tester,
          const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
        );

        await tabTo(tester, 'auto.banner.autonomy.assisted');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('auto.banner')), findsNothing);
        expect(focused(), 'auto.row.a1');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      '«Assistito» da tastiera su Linux: il toast si sente quando il fuoco è '
      'già sulla riga, non prima',
      (tester) async {
        // Orca interrompe quello che sta dicendo quando il fuoco passa a
        // un'altra cosa: il toast annunciato prima del fuoco che il banner
        // passa alla lista si perdeva a metà. Le due metà di questo gesto
        // stanno in due posti (il banner passa il fuoco, il toast aspetta
        // due fotogrammi): qui si provano insieme.
        await pumpLive(
          tester,
          const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
        );
        await tabTo(tester, 'auto.banner.autonomy.assisted');

        // Ogni annuncio con il fuoco di quando parte.
        final heard = <(String, String?)>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          (message) async {
            final m = message! as Map;
            if (m['type'] == 'announce') {
              heard.add(((m['data'] as Map)['message'] as String, focused()));
            }
            return null;
          },
        );
        addTearDown(
          () => messenger.setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        final toast = [
          for (final (said, focus) in heard)
            if (said.startsWith('Autonomia «Assistito»')) focus,
        ];
        expect(toast, ['auto.row.a1'], reason: '$heard');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      '«Riaccendile» da tastiera: lo stesso, il fuoco va alla lista',
      (tester) async {
        await pumpLive(
          tester,
          const ExtendedAppSettings(automationEnabled: false),
        );

        await tabTo(tester, 'auto.banner.switch.on');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('auto.banner')), findsNothing);
        expect(focused(), 'auto.row.a1');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'con la lista ancora da leggere, il fuoco va a «Nuova automazione»',
      (tester) async {
        // Il database non risponde: la lista dice «Leggo le automazioni…» e
        // non ha niente che possa prendere il fuoco.
        AutomationRepository.useDatabase(_SilentDatabase());
        addTearDown(() => AutomationRepository.useDatabase(bench.db));
        await pumpLive(
          tester,
          const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          seed: false,
        );
        expect(find.byKey(const ValueKey('auto.list.loading')), findsOne);

        // Il fuoco sulla scelta direttamente, senza passare dal primario:
        // altrimenti ci tornerebbe da sé, come il fuoco che se ne va torna
        // all'ultimo che l'ha avuto.
        Focus.of(
          tester.element(find.text(AutonomyLevel.assisted.label)),
        ).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const ValueKey('auto.banner')), findsNothing);
        expect(focused(), 'auto.page.new');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'coi due blocchi, il gesto che toglie una riga lascia il fuoco a '
      'quella che resta',
      (tester) async {
        await pumpLive(
          tester,
          const ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.onDemand,
            automationEnabled: false,
          ),
        );

        await tabTo(tester, 'auto.banner.autonomy.assisted');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('auto.banner.autonomy')),
          findsNothing,
        );
        expect(
          _focusUnder((w) => w.key == const ValueKey('auto.banner.switch.on')),
          isTrue,
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });
}

/// Linux, dove l'app gira davvero, e Android, il suo telefono.
final _bothPlatforms = TargetPlatformVariant({
  TargetPlatform.linux,
  TargetPlatform.android,
});

/// Legge il controller senza mostrare la pagina: com'è nell'app, dove la
/// plancia lo tiene vivo prima che «Automazioni» si apra.
class _ControllerReader extends ConsumerWidget {
  const _ControllerReader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(automationControllerProvider);
    return const SizedBox();
  }
}

/// Il nome del fermo col fuoco: l'etichetta del suo nodo se è dell'area, o
/// la chiave «auto.» o il tooltip più vicini sopra di lui («tooltip:Apri il
/// menu»), o il nome del nodo.
String _stop() {
  final node = FocusManager.instance.primaryFocus;
  if (node == null) return 'nessuno';
  final label = node.debugLabel ?? '';
  if (label.startsWith('auto.') || label == 'island') return label;
  String? found;
  node.context?.visitAncestorElements((element) {
    final widget = element.widget;
    final key = widget.key;
    if (widget is Tooltip) {
      found = 'tooltip:${widget.message}';
    } else if (key is ValueKey<String> && key.value.startsWith('auto.')) {
      found = key.value;
    }
    return found == null;
  });
  return found ?? (label.isEmpty ? node.runtimeType.toString() : label);
}

/// Un database che non risponde mai: ogni lettura resta in volo.
class _SilentDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => Completer<Never>().future;
}

/// Se il fuoco sta sotto un widget per cui [test] è vero.
bool _focusUnder(bool Function(Widget widget) test) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  if (test(focused.widget)) return true;
  var found = false;
  focused.visitAncestorElements((e) {
    found = test(e.widget);
    return !found;
  });
  return found;
}

/// Il tema scuro dell'app com'è su Linux, dove l'app gira davvero: densità
/// compatta (ogni pulsante di Material 8 px più basso) e niente spazio per
/// il dito. La pagina si veste di `AppTheme.darkTheme` da sé.
void _compactTheme() {
  final before = AppTheme.darkTheme;
  AppTheme.darkTheme = before.copyWith(
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  addTearDown(() => AppTheme.darkTheme = before);
}
