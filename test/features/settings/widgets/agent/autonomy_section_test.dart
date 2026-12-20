import 'dart:convert';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/autonomy_dial.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ambient_ear_toggle.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/agent/autonomy_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Le impostazioni in memoria, e ogni scrittura in fila: chi scrive cosa.
class _Recorder extends ExtendedSettingsController {
  _Recorder(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }

  final writes = <ExtendedAppSettings>[];

  @override
  Future<void> setSettings(ExtendedAppSettings settings) async {
    writes.add(settings);
    state = settings;
  }
}

final _page = GlobalKey();

/// [child] in una card delle impostazioni, come la scheda Agente la
/// disegna: sul gradiente della schermata, coi temi veri dell'app quando
/// [dark] è dato.
Future<_Recorder> _pump(
  WidgetTester tester, {
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  Widget child = const AutonomySection(),
  bool? dark,
  Size size = const Size(900, 1400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final recorder = _Recorder(settings);
  await tester.pumpWidget(
    ProviderScope(
      // Nuovo a ogni pompa: un secondo albero nello stesso test ha il suo
      // contenitore e le sue impostazioni, non quelle del primo.
      key: UniqueKey(),
      overrides: [extendedSettingsProvider.overrideWith((ref) => recorder)],
      child: MaterialApp(
        theme: dark == null ? null : AppTheme.lightTheme,
        darkTheme: dark == null ? null : AppTheme.darkTheme,
        themeMode: dark == null
            ? ThemeMode.system
            : (dark ? ThemeMode.dark : ThemeMode.light),
        home: Scaffold(
          body: RepaintBoundary(
            key: _page,
            child: Builder(
              builder: (context) => Container(
                decoration: AppTheme.backgroundGradient(
                  Theme.of(context).brightness == Brightness.dark,
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 712,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: SettingsCard(child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return recorder;
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(SettingsCard).first));

Finder _choice(AutonomyLevel level) =>
    find.byKey(ValueKey('autonomy.${level.name}'));

/// Il livello che il gruppo di scelte segna come quello di adesso.
AutonomyLevel? _checked(WidgetTester tester) => tester
    .widget<RadioGroup<AutonomyLevel>>(find.byType(RadioGroup<AutonomyLevel>))
    .groupValue;

/// Se il fuoco della tastiera è sulla scelta [level].
bool _hasFocus(WidgetTester tester, AutonomyLevel level) {
  final focused = FocusManager.instance.primaryFocus;
  return focused != null &&
      find
          .descendant(
            of: _choice(level),
            matching: find.byWidgetPredicate(
              (w) => w is Focus && w.focusNode == focused,
            ),
          )
          .evaluate()
          .isNotEmpty;
}

String _json(ExtendedAppSettings s) => jsonEncode(s.toJson());

void main() {
  testWidgets('le tre autonomie, ognuna col suo nome e con cosa comporta', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
      ),
    );

    for (final level in AutonomyLevel.values) {
      expect(
        find.descendant(of: _choice(level), matching: find.text(level.label)),
        findsOneWidget,
        reason: level.name,
      );
      expect(
        find.descendant(
          of: _choice(level),
          matching: find.text(level.description),
        ),
        findsOneWidget,
        reason: level.name,
      );
    }
    // Nell'ordine della manopola.
    double top(AutonomyLevel l) => tester.getTopLeft(_choice(l)).dy;
    expect(top(AutonomyLevel.onDemand), lessThan(top(AutonomyLevel.assisted)));
    expect(top(AutonomyLevel.assisted), lessThan(top(AutonomyLevel.proactive)));
    expect(_checked(tester), AutonomyLevel.assisted);
  });

  // Per chi legge lo schermo un gruppo di scelte che si escludono, con
  // quella di adesso segnata: non tre pulsanti.
  testWidgets('un gruppo di scelte: segnata quella di adesso', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
      ),
    );

    for (final level in AutonomyLevel.values) {
      final node = tester.getSemantics(_choice(level));
      expect(
        node,
        isSemantics(
          isInMutuallyExclusiveGroup: true,
          hasCheckedState: true,
          isChecked: level == AutonomyLevel.onDemand,
          hasTapAction: true,
          isFocusable: true,
        ),
        reason: level.name,
      );
      // La conseguenza si sente col nome.
      expect(
        node.getSemanticsData().label,
        allOf(contains(level.label), contains(level.description)),
        reason: level.name,
      );
    }
    semantics.dispose();
  });

  // La regola della manopola, la stessa: `copyWith(autonomyLevel: …)` sulle
  // impostazioni di adesso. Le altre chiavi restano com'erano.
  for (final level in AutonomyLevel.values) {
    testWidgets('«${level.label}» scrive autonomyLevel come la manopola', (
      tester,
    ) async {
      // Da un livello diverso, con altre impostazioni accanto.
      final start = ExtendedAppSettings(
        autonomyLevel: level == AutonomyLevel.onDemand
            ? AutonomyLevel.proactive
            : AutonomyLevel.onDemand,
        automationEnabled: false,
        powerSaveEnabled: true,
        projectRoots: const ['/data/repos'],
      );

      final section = await _pump(tester, settings: start);
      await tester.tap(_choice(level));
      await tester.pump();
      expect(section.writes, hasLength(1));
      expect(section.writes.single.autonomyLevel, level);

      final dial = await _pump(
        tester,
        settings: start,
        child: const AutonomyDial(),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AutonomyDial),
          matching: find.text(level.label),
        ),
      );
      await tester.pump();
      expect(dial.writes, hasLength(1));

      expect(_json(section.writes.single), _json(dial.writes.single));
      expect(
        _json(section.writes.single),
        _json(start.copyWith(autonomyLevel: level)),
      );
    });
  }

  // Una sola impostazione, due posti dove si cambia: la manopola della
  // plancia e la sezione, accanto, si seguono.
  testWidgets('la manopola e la sezione restano allineate, nei due sensi', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [AutonomyDial(), SizedBox(height: 16), AutonomySection()],
      ),
    );
    Finder dialShows(AutonomyLevel l) => find.descendant(
      of: find.byType(AutonomyDial),
      matching: find.text(l.description),
    );

    // Dalla manopola alla sezione.
    await tester.tap(
      find.descendant(
        of: find.byType(AutonomyDial),
        matching: find.text(AutonomyLevel.assisted.label),
      ),
    );
    await tester.pump();
    expect(_checked(tester), AutonomyLevel.assisted);
    expect(dialShows(AutonomyLevel.assisted), findsOneWidget);

    // Dalla sezione alla manopola.
    await tester.tap(_choice(AutonomyLevel.proactive));
    await tester.pump();
    expect(dialShows(AutonomyLevel.proactive), findsOneWidget);
    expect(dialShows(AutonomyLevel.assisted), findsNothing);
    expect(_checked(tester), AutonomyLevel.proactive);
  });

  // Tab porta sulla scelta di adesso, le frecce passano alla prossima e la
  // scelgono, come in ogni gruppo di scelte; ai capi non girano in tondo.
  testWidgets('dalla tastiera: le frecce e Spazio', (tester) async {
    final recorder = await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!;
    expect(
      find.descendant(
        of: _choice(AutonomyLevel.onDemand),
        matching: find.byWidgetPredicate(
          (w) => w is Focus && w.focusNode == focused,
        ),
      ),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(recorder.state.autonomyLevel, AutonomyLevel.assisted);
    expect(_checked(tester), AutonomyLevel.assisted);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(recorder.state.autonomyLevel, AutonomyLevel.onDemand);

    // In su dalla prima: niente. Prima girava in tondo fino a «Proattivo»,
    // che apre l'orecchio sempre acceso.
    final writes = recorder.writes.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(recorder.state.autonomyLevel, AutonomyLevel.onDemand);
    expect(recorder.writes, hasLength(writes));
  });

  // Ai capi del gruppo una freccia verso fuori non fa niente: RadioGroup
  // gira in tondo, e un tasto solo portava da «Solo su richiesta» a
  // «Proattivo» (l'orecchio sempre acceso, le pianificate che partono da
  // sole) o da «Proattivo» a «Solo su richiesta». Il fuoco resta dov'è.
  for (final (level, keys) in [
    (
      AutonomyLevel.onDemand,
      [
        (LogicalKeyboardKey.arrowUp, 'in su'),
        (LogicalKeyboardKey.arrowLeft, 'a sinistra'),
      ],
    ),
    (
      AutonomyLevel.proactive,
      [
        (LogicalKeyboardKey.arrowDown, 'in giù'),
        (LogicalKeyboardKey.arrowRight, 'a destra'),
      ],
    ),
  ]) {
    for (final (key, name) in keys) {
      testWidgets('da «${level.label}» la freccia $name non gira in tondo', (
        tester,
      ) async {
        final recorder = await _pump(
          tester,
          settings: ExtendedAppSettings(autonomyLevel: level),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(_hasFocus(tester, level), isTrue);

        await tester.sendKeyEvent(key);
        await tester.pump();

        expect(recorder.writes, isEmpty);
        expect(_checked(tester), level);
        expect(_hasFocus(tester, level), isTrue);
      });
    }
  }

  // Dentro il gruppo le frecce scelgono come prima, nei due versi: le
  // scorciatoie dei capi non tolgono niente alla scelta di mezzo.
  testWidgets('da «Assistito» le frecce scelgono nei due versi', (
    tester,
  ) async {
    final recorder = await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_hasFocus(tester, AutonomyLevel.assisted), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(recorder.state.autonomyLevel, AutonomyLevel.onDemand);
    expect(_hasFocus(tester, AutonomyLevel.onDemand), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(recorder.state.autonomyLevel, AutonomyLevel.proactive);
    expect(_hasFocus(tester, AutonomyLevel.proactive), isTrue);
    expect(recorder.writes.map((s) => s.autonomyLevel), [
      AutonomyLevel.onDemand,
      AutonomyLevel.assisted,
      AutonomyLevel.proactive,
    ]);
  });

  group('le automazioni pianificate', () {
    const fromAssisted =
        'Da «Assistito» in su le automazioni pianificate partono da sole.';

    testWidgets('con l\'area accesa la sezione dice cosa parte da sé', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );

      final note = find.byKey(const ValueKey('autonomy.automations'));
      expect(note, findsOneWidget);
      expect(
        find.descendant(of: note, matching: find.text(fromAssisted)),
        findsOneWidget,
      );
    });

    // Lo dice a ogni livello: è la regola, non lo stato di adesso.
    for (final level in AutonomyLevel.values) {
      testWidgets('la stessa frase con «${level.label}»', (tester) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(autonomyLevel: level),
        );
        expect(find.text(fromAssisted), findsOneWidget);
      });
    }

    // AutomationGate: con le pianificazioni spente non parte niente, a
    // nessun livello. «Partono da sole» sarebbe falso.
    testWidgets('con le pianificazioni spente lo dice, e dove si '
        'riaccendono', (tester) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
          automationEnabled: false,
        ),
      );

      expect(find.text(fromAssisted), findsNothing);
      expect(
        find.text(
          'Da «Assistito» in su le automazioni pianificate partono da sole '
          'se le pianificazioni sono accese. Ora sono spente: si '
          'riaccendono dalla pagina Automazioni.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('con l\'area spenta niente frase', (tester) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
        ),
        child: const AutonomySection(automationsEnabled: false),
      );

      expect(find.byKey(const ValueKey('autonomy.automations')), findsNothing);
      expect(find.textContaining('Da «Assistito» in su'), findsNothing);
    });
  });

  group('l\'orecchio', () {
    final earNote = find.byKey(const ValueKey('autonomy.ear'));

    String backTo(AutonomyLevel level) =>
        'L\'orecchio sempre aperto è acceso: spegnerlo riporta l\'autonomia '
        'a «${level.label}».';

    for (final level in [AutonomyLevel.onDemand, AutonomyLevel.assisted]) {
      testWidgets('spento con «${level.label}»: niente frase', (tester) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(autonomyLevel: level),
        );
        expect(earNote, findsNothing);
      });
    }

    // «Proattivo» scelto a mano: spegnere l'orecchio porta ad «Assistito»
    // (earToggleTarget senza un livello di prima).
    testWidgets('acceso a mano: spegnerlo porta ad «Assistito»', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );
      await tester.tap(_choice(AutonomyLevel.proactive));
      await tester.pump();

      expect(earNote, findsOneWidget);
      expect(find.text(backTo(AutonomyLevel.assisted)), findsOneWidget);
    });

    // L'orecchio acceso dalla Voce (o dalla plancia) alza l'autonomia a
    // «Proattivo» e si ricorda da dove: la sezione segna «Proattivo», il
    // livello vero adesso, e dice dove torna. Spento, torna lì, e la
    // sezione lo segue.
    testWidgets('alzata dall\'orecchio: segna «Proattivo» e dice che torna a '
        '«Solo su richiesta»', (tester) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
        ),
      );
      final container = _container(tester);

      setAmbientEar(container.read, on: true);
      await tester.pump();
      expect(_checked(tester), AutonomyLevel.proactive);
      expect(find.text(backTo(AutonomyLevel.onDemand)), findsOneWidget);
      expect(find.text(backTo(AutonomyLevel.assisted)), findsNothing);

      setAmbientEar(container.read, on: false);
      await tester.pump();
      expect(_checked(tester), AutonomyLevel.onDemand);
      expect(earNote, findsNothing);
    });

    // Dopo un riavvio il livello di prima non c'è più
    // (levelBeforeEarProvider vive in memoria): la frase dice quello che
    // l'interruttore farebbe davvero, «Assistito», non «il livello di
    // prima».
    testWidgets('senza il livello di prima dice «Assistito», non «il livello '
        'di prima»', (tester) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
        ),
      );

      expect(_container(tester).read(levelBeforeEarProvider), isNull);
      expect(find.text(backTo(AutonomyLevel.assisted)), findsOneWidget);
      expect(find.textContaining('di prima'), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // Leggibile nei due temi: la notte del tema scuro e il gradiente
  // indaco-viola del tema chiaro, sotto il vetro della card.
  // ---------------------------------------------------------------------------

  Future<ui.Image> shoot(WidgetTester tester) async {
    late ui.Image image;
    await tester.runAsync(() async {
      image = await tester
          .renderObject<RenderRepaintBoundary>(find.byKey(_page))
          .toImage();
    });
    return image;
  }

  Future<Color Function(Offset)> pixels(WidgetTester tester) async {
    final image = await shoot(tester);
    late ByteData bytes;
    await tester.runAsync(() async {
      bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    });
    final width = image.width;
    image.dispose();
    return (p) {
      final i = (p.dy.floor() * width + p.dx.floor()) * 4;
      return Color.fromARGB(
        255,
        bytes.getUint8(i),
        bytes.getUint8(i + 1),
        bytes.getUint8(i + 2),
      );
    };
  }

  for (final dark in [true, false]) {
    final theme = dark ? 'scuro' : 'chiaro';

    testWidgets('le parole si leggono sulla card — tema $theme', (
      tester,
    ) async {
      await _pump(
        tester,
        dark: dark,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
          automationEnabled: false,
        ),
      );
      final at = await pixels(tester);

      final texts = [
        for (final level in AutonomyLevel.values) ...[
          find.text(level.label),
          find.text(level.description),
        ],
        find.descendant(
          of: find.byKey(const ValueKey('autonomy.automations')),
          matching: find.byType(Text),
        ),
        find.descendant(
          of: find.byKey(const ValueKey('autonomy.ear')),
          matching: find.byType(Text),
        ),
      ];
      for (final text in texts) {
        expect(text, findsOneWidget);
        final ink = tester
            .renderObject<RenderParagraph>(text)
            .text
            .style!
            .color!;
        final r = tester.getRect(text);
        final ground = at(Offset(r.left - 3, r.center.dy));
        final ratio = contrastRatio(Color.alphaBlend(ink, ground), ground);
        expect(
          ratio,
          greaterThanOrEqualTo(wcagAaRatio),
          reason:
              '${tester.widget<Text>(text).data}: $ink su $ground è '
              '${ratio.toStringAsFixed(2)}:1',
        );
      }
    });

    // Il cerchio di una scelta è un controllo: 3:1, quella di adesso e le
    // altre.
    testWidgets('i cerchi delle scelte si vedono — tema $theme', (
      tester,
    ) async {
      await _pump(
        tester,
        dark: dark,
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
        ),
      );
      final at = await pixels(tester);

      for (final level in AutonomyLevel.values) {
        final radio = find.descendant(
          of: _choice(level),
          matching: find.byType(Radio<AutonomyLevel>),
        );
        final r = tester.getRect(radio);
        final ground = at(Offset(r.left - 3, r.center.dy));
        var most = 1.0;
        for (var y = r.top.ceil(); y < r.bottom.floor(); y++) {
          for (var x = r.left.ceil(); x < r.right.floor(); x++) {
            final ratio = contrastRatio(
              at(Offset(x.toDouble(), y.toDouble())),
              ground,
            );
            if (ratio > most) most = ratio;
          }
        }
        expect(
          most,
          greaterThanOrEqualTo(3.0),
          reason: '${level.name}: ${most.toStringAsFixed(2)}:1',
        );
      }
      // Nel tema scuro la scelta di adesso è corallo, come sulla plancia.
      if (dark) {
        final radio = tester.widget<RadioListTile<AutonomyLevel>>(
          _choice(AutonomyLevel.assisted),
        );
        expect(
          radio.fillColor!.resolve({WidgetState.selected}),
          HudTheme.accent,
        );
      }
    });
  }
}
