// Il banner dei blocchi (spec 2026-11-03 §4, H5): l'autonomia «Solo su
// richiesta» e le pianificazioni spente fermano tutte le automazioni
// pianificate, e il banner lo dice sopra la lista, con il gesto che le
// sblocca. Il cancello qui segue le impostazioni come quello vero, con
// l'area accesa: niente dipende da `kAutomationsEnabled`.
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_gate_banner.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

const _banner = ValueKey('auto.banner');
const _choice = ValueKey('auto.banner.autonomy.choice');
const _surface = ValueKey('auto.banner.autonomy.surface');

/// La scelta di [level] nel banner.
Finder _level(AutonomyLevel level) =>
    find.byKey(ValueKey('auto.banner.autonomy.${level.name}'));

/// Il fondo della scelta di [level]: il segno della scelta e del fuoco.
Container _surfaceOf(WidgetTester tester, AutonomyLevel level) =>
    tester.widget<Container>(
      find.descendant(of: _level(level), matching: find.byKey(_surface)),
    );
const _autonomySentence =
    'Le automazioni pianificate sono ferme: l\'autonomia è «Solo su '
    'richiesta».';
const _switchSentence = 'Le pianificazioni sono spente.';

/// Il dettaglio dell'autonomia quando è lei sola a fermarle.
const _autonomyDetail =
    'Da «Assistito» in su ripartono da sole. «Proattivo» apre anche il '
    'microfono.';

/// Il dettaglio delle pianificazioni spente: cosa resta. «Pianificate»:
/// anche «Solo a mano» è una scelta di «Quando», e prima la riga diceva che
/// non partiva.
const _switchDetail =
    'Le automazioni pianificate non partono da sole; «Esegui ora» funziona '
    'lo stesso.';

void main() {
  /// Il banner in una pagina larga [width], sulle impostazioni [settings].
  Future<ProviderContainer> pumpBanner(
    WidgetTester tester,
    ExtendedAppSettings settings, {
    double width = 1100,
    double height = 700,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(settings),
          ),
          // Il cancello vero legge le impostazioni allo stesso modo; l'area
          // è accesa per costruzione, così il flag non conta.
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
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          home: const Scaffold(
            backgroundColor: HudTheme.background,
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AutomationGateBanner(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(AutomationGateBanner)),
    );
  }

  testWidgets('niente ferma niente: il banner non c\'è', (tester) async {
    await pumpBanner(tester, const ExtendedAppSettings());

    expect(find.byKey(_banner), findsNothing);
    expect(find.byKey(_choice), findsNothing);
  });

  testWidgets('«Solo su richiesta»: la frase, e il selettore dell\'autonomia '
      'con la scelta di adesso', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );

    expect(find.byKey(_banner), findsOneWidget);
    expect(find.text(_autonomySentence), findsOneWidget);
    // Cosa apre «Proattivo» si legge prima di sceglierlo, non solo nel
    // tooltip: un clic da qui apriva un microfono sempre acceso.
    expect(
      find.text(
        'Da «Assistito» in su ripartono da sole. «Proattivo» apre anche il '
        'microfono.',
      ),
      findsOneWidget,
    );
    expect(find.text(_switchSentence), findsNothing);
    expect(find.byKey(_choice), findsOneWidget);
    final semantics = tester.ensureSemantics();
    for (final level in AutonomyLevel.values) {
      // Le tre scelte, nell'ordine della plancia; accesa quella di adesso,
      // e detta: un pulsante di scelta (radio) segnato, non solo un bordo
      // colorato. Prima era un «pulsante» senza stato per Orca, e la
      // conseguenza stava nel suggerimento, che su Linux non arriva: ora sta
      // nel nome.
      expect(_level(level), findsOneWidget);
      final node = tester.getSemantics(
        find.descendant(of: _level(level), matching: find.byKey(_surface)),
      );
      expect(
        node,
        isSemantics(
          label:
              '${level == AutonomyLevel.proactive ? 'Proattivo, apre il microfono' : level.label}. '
              '${level.description}',
          hasCheckedState: true,
          isChecked: level == AutonomyLevel.onDemand,
          isInMutuallyExclusiveGroup: true,
          isButton: false,
          isFocusable: true,
          hasTapAction: true,
        ),
        reason: level.name,
      );
      expect(node.hint, isEmpty, reason: level.name);
      expect(node.label, contains(level.description), reason: level.name);
      // La conseguenza di ogni scelta, prima di farla: «Proattivo» apre
      // anche il microfono.
      expect(findTooltip(level.description), findsOneWidget);
    }
    semantics.dispose();
    // Segnata, non riempita: bordo corallo e velo bianco, le parole
    // bianche. Le altre hanno solo un filo bianco.
    final on =
        _surfaceOf(tester, AutonomyLevel.onDemand).decoration! as BoxDecoration;
    expect(on.border!.top.color, HudTheme.accent.withValues(alpha: 0.55));
    expect(on.color, Colors.white.withValues(alpha: 0.08));
    final off =
        _surfaceOf(tester, AutonomyLevel.assisted).decoration! as BoxDecoration;
    expect(off.color, isNull);
    for (final level in AutonomyLevel.values) {
      final label = tester.widget<Text>(find.text(level.label));
      final color = label.style!.color!;
      expect((color.r, color.g, color.b), (1.0, 1.0, 1.0));
      expect(color.a, greaterThanOrEqualTo(0.55));
    }
  });

  testWidgets('un gesto la sblocca: «Assistito» cambia l\'autonomia, il '
      'banner se ne va e un toast dice cosa cambia', (tester) async {
    final container = await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );

    await tester.tap(
      find.byKey(const ValueKey('auto.banner.autonomy.assisted')),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.assisted,
    );
    expect(find.byKey(_banner), findsNothing);
    expect(
      find.text('Autonomia «Assistito»: le automazioni pianificate ripartono.'),
      findsOneWidget,
    );

    // «Annulla» rimette quella di prima, anche se la riga non c'è più.
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.onDemand,
    );
    expect(find.byKey(_banner), findsOneWidget);
  });

  testWidgets('«Proattivo» porta l\'orecchio prima della parola; le altre '
      'due no', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );

    final ear = find.descendant(
      of: _level(AutonomyLevel.proactive),
      matching: find.byIcon(AppIcons.ear),
    );
    expect(ear, findsOneWidget);
    final glyph = tester.widget<Icon>(ear);
    expect(glyph.size, 14);
    expect(glyph.color, AutomationInk.body);
    final word = find.descendant(
      of: _level(AutonomyLevel.proactive),
      matching: find.text(AutonomyLevel.proactive.label),
    );
    // Sei px fra il glifo e la parola, sulla stessa riga.
    expect(tester.getTopLeft(word).dx - tester.getTopRight(ear).dx, 6);
    expect(tester.getCenter(ear).dy, closeTo(tester.getCenter(word).dy, 1));
    for (final other in [AutonomyLevel.onDemand, AutonomyLevel.assisted]) {
      expect(
        find.descendant(of: _level(other), matching: find.byType(Icon)),
        findsNothing,
        reason: other.name,
      );
    }
  });

  testWidgets('«Proattivo» lo dice: oltre alle automazioni apre il '
      'microfono', (tester) async {
    final container = await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );

    await tester.tap(_level(AutonomyLevel.proactive));
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.proactive,
    );
    expect(
      find.text(
        'Autonomia «Proattivo»: le automazioni pianificate ripartono, e il '
        'microfono resta aperto.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('il fuoco da tastiera si vede sulla scelta su cui sei, non '
      'intorno a tutte e tre; Invio la sceglie', (tester) async {
    final container = await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );

    Focus.of(
      tester.element(find.text(AutonomyLevel.assisted.label)),
    ).requestFocus();
    await tester.pumpAndSettle();

    final ring =
        _surfaceOf(tester, AutonomyLevel.assisted).foregroundDecoration!
            as BoxDecoration;
    expect(ring.border!.top.color, HudTheme.violetSoft);
    expect(ring.border!.top.width, 2);
    expect(ring.color, Colors.white.withValues(alpha: 0.20));
    for (final other in [AutonomyLevel.onDemand, AutonomyLevel.proactive]) {
      expect(
        _surfaceOf(tester, other).foregroundDecoration,
        isNull,
        reason: other.name,
      );
    }

    // Un Tab porta alla scelta dopo, nell'ordine in cui si leggono.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      _surfaceOf(tester, AutonomyLevel.proactive).foregroundDecoration,
      isNotNull,
    );
    expect(
      _surfaceOf(tester, AutonomyLevel.assisted).foregroundDecoration,
      isNull,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.proactive,
    );
  });

  testWidgets('pianificazioni spente: «Riaccendile» rimette '
      'automationEnabled a vero', (tester) async {
    final container = await pumpBanner(
      tester,
      const ExtendedAppSettings(automationEnabled: false),
    );

    expect(find.text(_switchSentence), findsOneWidget);
    expect(find.text(_autonomySentence), findsNothing);

    await tester.tap(find.byKey(const ValueKey('auto.banner.switch.on')));
    await tester.pumpAndSettle();

    expect(container.read(extendedSettingsProvider).automationEnabled, isTrue);
    expect(find.byKey(_banner), findsNothing);
    // Ripartono le pianificate: quelle in pausa e quelle a mano no, e prima
    // il toast diceva «le automazioni ripartono».
    expect(
      find.text(
        'Pianificazioni riaccese: le automazioni pianificate ripartono.',
      ),
      findsOneWidget,
    );

    // È l'unico posto dove si riaccendono: anche l'unico dove si torna
    // indietro.
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(container.read(extendedSettingsProvider).automationEnabled, isFalse);
    expect(find.text(_switchSentence), findsOneWidget);
  });

  testWidgets('«Riaccendile» è il secondario dell\'area: bianco su un filo, '
      'alto 40 anche col tema compatto di Linux', (tester) async {
    final before = AppTheme.darkTheme;
    AppTheme.darkTheme = before.copyWith(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    addTearDown(() => AppTheme.darkTheme = before);
    await pumpBanner(
      tester,
      const ExtendedAppSettings(automationEnabled: false),
    );

    final on = find.byKey(const ValueKey('auto.banner.switch.on'));
    final style = tester.widget<ButtonStyleButton>(on).style!;
    // Il filo delle righe e dello storico, non uno suo più chiaro.
    final side = style.side!.resolve(const {})!;
    expect(side.color.a, closeTo(0.16, 0.005));
    final ink = style.foregroundColor!.resolve(const {})!;
    expect((ink.r, ink.g, ink.b), (1.0, 1.0, 1.0));
    expect(ink.a, closeTo(0.92, 0.005));
    expect(tester.getSize(on).height, greaterThanOrEqualTo(40));
  });

  testWidgets('pianificazioni spente: la riga dice che «Esegui ora» funziona '
      'lo stesso', (tester) async {
    // Vero: l'esecuzione a mano non legge il cancello. Prima la riga non lo
    // diceva, e sembrava che si fermasse tutto.
    await pumpBanner(
      tester,
      const ExtendedAppSettings(automationEnabled: false),
    );

    expect(find.text(_switchDetail), findsOneWidget);
    final detail = tester.widget<Text>(find.text(_switchDetail)).style!;
    expect(detail.color, AutomationInk.muted);
  });

  testWidgets('i due blocchi insieme: l\'autonomia non promette che '
      'ripartono «da sole», e la riga delle pianificazioni dice cosa resta', (
    tester,
  ) async {
    // Prima la riga dell'autonomia diceva «ripartono da sole» anche con le
    // pianificazioni spente, che le tengono ferme lo stesso.
    await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
    );

    expect(
      find.text(
        'Da «Assistito» in su ripartono, ma prima riaccendi le '
        'pianificazioni qui sotto. «Proattivo» apre anche il microfono.',
      ),
      findsOneWidget,
    );
    expect(find.text(_autonomyDetail), findsNothing);
    expect(find.text(_switchDetail), findsOneWidget);
  });

  testWidgets('l\'autonomia da sola: il dettaglio di sempre', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
    );

    expect(find.text(_autonomyDetail), findsOneWidget);
    expect(find.text(_switchDetail), findsNothing);
  });

  testWidgets('a 2× i glifi crescono col testo: il segno di «Ferma» a 36, '
      'l\'orecchio a 28', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
      width: 1100,
      height: 1200,
      textScale: 2,
    );

    expect(tester.takeException(), isNull);
    for (final line in ['auto.banner.autonomy', 'auto.banner.switch']) {
      final amber = find.descendant(
        of: find.byKey(ValueKey(line)),
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.color == HudTheme.amber,
        ),
      );
      expect(tester.getSize(amber), const Size(36, 36), reason: line);
    }
    expect(
      tester.getSize(
        find.descendant(
          of: _level(AutonomyLevel.proactive),
          matching: find.byIcon(AppIcons.ear),
        ),
      ),
      const Size(28, 28),
    );
    // «Riaccendile», il secondario dell'area, cresce con lui.
    expect(
      tester.getSize(
        find.descendant(
          of: find.byKey(const ValueKey('auto.banner.switch.on')),
          matching: find.byIcon(AppIcons.power),
        ),
      ),
      const Size(32, 32),
    );
  });

  testWidgets('i due blocchi insieme: due righe, e togliere l\'uno non '
      'promette che ripartono', (tester) async {
    final container = await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
    );

    expect(find.text(_autonomySentence), findsOneWidget);
    expect(find.text(_switchSentence), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('auto.banner.switch.on')));
    await tester.pumpAndSettle();

    expect(container.read(extendedSettingsProvider).automationEnabled, isTrue);
    expect(find.text(_switchSentence), findsNothing);
    expect(find.text(_autonomySentence), findsOneWidget);
    expect(
      find.text(
        'Pianificazioni riaccese. Restano ferme finché l\'autonomia è «Solo '
        'su richiesta».',
      ),
      findsOneWidget,
    );
  });

  testWidgets('il tono ambra va sul glifo e sul bordo, le parole restano '
      'bianche', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
    );

    for (final sentence in [_autonomySentence, _switchSentence]) {
      final color = tester.widget<Text>(find.text(sentence)).style!.color!;
      expect(color.r, 1.0);
      expect(color.g, 1.0);
      expect(color.b, 1.0);
      expect(color.a, greaterThanOrEqualTo(0.55));
    }
    final glyphs = tester.widgetList<Icon>(
      find.descendant(of: find.byKey(_banner), matching: find.byType(Icon)),
    );
    expect(glyphs.where((i) => i.color == HudTheme.amber), hasLength(2));
    // Tutte e due le righe col glifo di «Ferma», quello delle righe della
    // lista ferme: prima l'autonomia aveva un triangolo, che nella lista
    // vuol dire «da sistemare».
    for (final line in ['auto.banner.autonomy', 'auto.banner.switch']) {
      final amber = tester.widgetList<Icon>(
        find.descendant(
          of: find.byKey(ValueKey(line)),
          matching: find.byWidgetPredicate(
            (w) => w is Icon && w.color == HudTheme.amber,
          ),
        ),
      );
      expect(amber.single.icon, AppIcons.power, reason: line);
      expect(amber.single.icon, kStoppedLook.icon, reason: line);
    }
    // Il bordo è il filo ambra; il fondo è la superficie delle righe, la
    // stessa, non un velo ambra (sulla notte diventava marrone) né un
    // pannello appena diverso.
    final box =
        tester.widget<Container>(find.byKey(_banner)).decoration!
            as BoxDecoration;
    final edge = (box.border! as Border).top.color;
    expect(
      (edge.r, edge.g, edge.b),
      (HudTheme.amber.r, HudTheme.amber.g, HudTheme.amber.b),
    );
    expect(edge, AutomationGateBanner.edge);
    expect(box.color, AutomationInk.card);
  });

  testWidgets('stretto, il gesto va sotto la frase e niente deborda', (
    tester,
  ) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
      width: 560,
    );

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.byKey(_choice)).dy,
      greaterThan(tester.getBottomLeft(find.text(_autonomySentence)).dy),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('auto.banner.switch.on'))).dy,
      greaterThan(tester.getBottomLeft(find.text(_switchSentence)).dy),
    );
  });

  testWidgets('stretta e coi caratteri grandi, le tre scelte vanno a capo '
      'invece di debordare', (tester) async {
    await pumpBanner(
      tester,
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
      // Alta come serve: nella pagina il banner sta in una lista che
      // scorre, qui no.
      width: 375,
      height: 1200,
      textScale: 1.5,
    );

    expect(tester.takeException(), isNull);
    final banner = tester.getRect(find.byKey(_banner));
    for (final level in AutonomyLevel.values) {
      final rect = tester.getRect(_level(level));
      expect(rect.right, lessThanOrEqualTo(banner.right), reason: level.name);
      // Bersagli da almeno 40 di altezza anche così.
      expect(rect.height, greaterThanOrEqualTo(40), reason: level.name);
    }
  });
}
