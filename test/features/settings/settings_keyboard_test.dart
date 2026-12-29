// The settings walked with Tab, as a keyboard or Orca user does: every
// control reached, in the order the code writes them, and none focused out
// of sight. The default reading order mixed the fixed header (title bar, tab
// strip) with the content that scrolls, and the default focus callback only
// scrolled one way: in the wide Motore Tab climbed to the strip between the
// two columns, controls scrolled above the view came before the title bar,
// and the second pass landed on controls above the visible part. In Sistema
// at 800×600 Tab never reached the observability, the engine log and the
// tour (lib/features/settings/widgets/settings_focus.dart).
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/screens/pages/settings_subpage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/reading_images_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/routing_section.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/ai_services_tab.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_small_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_focus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';
import 'settings_screen_fakes.dart';

late LinkIdentity _tls;

/// The whole settings screen on [tab], in a window of [size].
Future<void> _pumpScreen(
  WidgetTester t, {
  required Size size,
  required int tab,
  ExtendedAppSettings settings = const ExtendedAppSettings(),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: settingsScreenOverrides(tls: _tls, settings: settings),
      child: MaterialApp(home: ModernSettingsScreen(initialTabIndex: tab)),
    ),
  );
  await _settle(t);
}

/// Long enough for a key to land, frame by frame as on screen: the scroll,
/// the rows the list builds after it, a card that grows once its data is
/// read (an animation of 150 ms) before the next key.
Future<void> _settle(WidgetTester t) async {
  await t.pump();
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

Future<FocusNode?> _tab(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.tab);
  await _settle(t);
  return FocusManager.instance.primaryFocus;
}

/// A control as a person tells it: its first words, or its tooltip.
String _nameOf(FocusNode node) {
  final context = node.context;
  if (context is! Element) return '?';
  String? text;
  void visit(Element e) {
    if (text != null) return;
    final widget = e.widget;
    if (widget is Text) {
      final words = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      if (words.trim().isNotEmpty) {
        text = words;
        return;
      }
    }
    e.visitChildren(visit);
  }

  visit(context);
  if (text != null) return text!;
  String? tip;
  context.visitAncestorElements((e) {
    final widget = e.widget;
    if (widget is Tooltip) {
      tip = widget.message;
      return false;
    }
    return true;
  });
  return tip ?? '?';
}

/// Whether [node] is a control of the content that scrolls under the
/// header: below a widget of type [area] (the tabs, or a page's list).
bool _inside(FocusNode node, Type area) {
  var found = false;
  node.context?.visitAncestorElements((e) {
    found = e.widget.runtimeType == area;
    return !found;
  });
  return found;
}

/// A control the walk passed: its name, where it was when it had the focus,
/// and what [_pass]'s `tag` said of it while it was there (which column).
typedef _Stop = ({String name, Rect rect, String tag});

/// From where the focus is, Tab until a control of [area] has it, then
/// through every control of [area], until the focus leaves it.
Future<List<_Stop>> _pass(
  WidgetTester t, {
  Type area = TabBarView,
  String Function(Element)? tag,
}) async {
  var node = FocusManager.instance.primaryFocus;
  var presses = 0;
  while (node == null || !_inside(node, area)) {
    node = await _tab(t);
    expect(++presses, lessThan(30), reason: 'the content never had focus');
  }
  final stops = <_Stop>[];
  while (node != null && _inside(node, area)) {
    stops.add((
      name: _nameOf(node),
      rect: node.rect,
      tag: tag?.call(node.context! as Element) ?? '',
    ));
    node = await _tab(t);
    expect(++presses, lessThan(200), reason: 'the focus never left');
  }
  return stops;
}

List<String> _names(List<_Stop> stops) => [for (final s in stops) s.name];

/// Every stop fully inside [view] when it had the focus.
void _expectInSight(List<_Stop> stops, Rect view, String what) {
  for (final s in stops) {
    expect(
      s.rect.top >= view.top - 1 && s.rect.bottom <= view.bottom + 1,
      isTrue,
      reason: '$what: «${s.name}» had the focus at ${s.rect}, out of $view',
    );
  }
}

/// The walk starts from the tab strip, on the tab that is open.
void _focusStripTab(WidgetTester t, String label) {
  Focus.of(
    t.element(
      find.descendant(of: find.byType(TabBar), matching: find.text(label)),
    ),
  ).requestFocus();
}

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The smallest window the app allows (kMinWindowWidth/Height) and two
  // laptop ones, where the walk lost Sistema's lower groups.
  for (final size in const [Size(800, 600), Size(1024, 700), Size(1280, 720)]) {
    testWidgets('Sistema a ${size.width.toInt()}×${size.height.toInt()}: '
        'il Tab arriva a ogni controllo, fino al registro del motore e al '
        'tour, e ognuno si vede quando ha il fuoco', (t) async {
      await _pumpScreen(
        t,
        size: size,
        tab: SettingsTab.system,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      );
      _focusStripTab(t, 'Sistema');
      await _settle(t);

      final pass = await _pass(t);
      const app = [
        'Risparmio energia',
        // La dimensione del testo: quattro chip.
        'Normale',
        'Grande · Consigliata',
        'Più grande',
        'Molto grande',
        // ACCESSIBILITÀ: sotto la dimensione del testo.
        'Riduci animazioni',
        'Testo in grassetto',
        'Notifiche di sistema',
        'Avvia con il computer',
        // Gli interruttori del Core nella card dell'estensione GNOME.
        'Core sullo schermo',
        'Controllo del PC, senza sandbox',
      ];
      // «Adesso»: le misure (senza scheda grafica nel test) e gli agenti,
      // ognuna apre la sua pagina.
      const machine = [
        'Processore',
        'Memoria',
        'Nessun agente in background',
        'Metriche Prometheus',
        'Nomi dei progetti nelle metriche',
        'Tracce OTLP (openlit)',
        'Riprova',
        'Apri dashboard agenti',
        'Registro del motore',
      ];
      const guide = [
        'Rivedi la configurazione iniziale',
        // La scelta della lingua: un gruppo di scelte è una fermata sola,
        // quella scelta (di serie la lingua del sistema).
        'Lingua del sistema',
      ];
      // In fondo, a tutta larghezza: i link e «Copia» dell'app.
      const about = [
        // Il canale degli aggiornamenti: anche qui una fermata sola.
        'Stabile',
        'Controlla ora',
        'Strumenti esterni',
        'Sito',
        'Privacy',
        'Termini',
        'Licenze open source',
        'Copia i dettagli',
      ];
      // Dalla finestra larga due colonne, e il Tab finisce la sinistra
      // (come si comporta l'app, guida compresa) prima della destra.
      expect(
        _names(pass),
        size.width >= Breakpoints.wide
            ? [...app, ...guide, ...machine, ...about]
            : [...app, ...machine, ...guide, ...about],
      );
      _expectInSight(pass, t.getRect(find.byType(TabBarView)), 'Sistema');
    });
  }

  // Voce and Telefoni at the smallest window: the same controls as when the
  // whole tab fits (a window tall enough to show everything), in the same
  // order, on the first pass and on the next one, after Tab went round the
  // title bar: the list used to drop the rows scrolled away at the top, and
  // the next pass started from the first one left.
  for (final (tab, name, settings) in [
    // Motore stretto, Agente, Strumenti e Sistema: come Voce e Telefoni si
    // costruiscono interi (settingsWholeTabCache). Motore a 800 px è il
    // layout stretto: si fermava dopo «Instradamento» e MODELLI, IMMAGINI e
    // COME RISPONDE non si raggiungevano col Tab.
    (SettingsTab.engine, 'Motore', const ExtendedAppSettings()),
    (SettingsTab.agent, 'Agente', const ExtendedAppSettings()),
    (SettingsTab.tools, 'Strumenti', const ExtendedAppSettings()),
    (SettingsTab.system, 'Sistema', const ExtendedAppSettings()),
    (SettingsTab.voice, 'Voce', const ExtendedAppSettings()),
    (SettingsTab.voice, 'Voce', earOnPhoneSettings(earOn: true)),
    (SettingsTab.devices, 'Telefoni', const ExtendedAppSettings()),
    (
      SettingsTab.devices,
      'Telefoni',
      ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.proactive,
        micSource: pairing.MicSource.phone,
        linkedDevices: [
          fakePhone(),
          fakePhone(id: 'aaaa0002', name: 'iPhone'),
          fakePhone(id: 'aaaa0003', name: 'Tablet'),
        ],
      ),
    ),
  ]) {
    final phones = settings.linkedDevices.length;
    testWidgets('$name a 800×600 con $phones telefoni: ogni controllo, in '
        'ordine, al primo giro e al secondo, sempre in vista', (t) async {
      // Linux, come l'app: altrove il Motore è solo «Dove gira l'AI».
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await _pumpScreen(
          t,
          size: const Size(800, 4000),
          tab: tab,
          settings: settings,
        );
        _focusStripTab(t, name);
        await _settle(t);
        final all = _names(await _pass(t));
        expect(all, isNotEmpty);

        await _pumpScreen(
          t,
          size: const Size(800, 600),
          tab: tab,
          settings: settings,
        );
        _focusStripTab(t, name);
        await _settle(t);
        final view = t.getRect(find.byType(TabBarView));
        final first = await _pass(t);
        final second = await _pass(t);

        expect(_names(first), all);
        expect(_names(second), all);
        _expectInSight(first, view, '$name, primo giro');
        _expectInSight(second, view, '$name, secondo giro');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // The wide Motore (every section across, 2026-12-29): the content is one
  // block after the header, in the order of the code: the engine deck, the
  // route (R), the cloud projects, Ollama's models (M) and installation, the
  // image reader (I), then the image engine's deck and the model workshop,
  // folded. The two columns of the route and of the reader are a traversal
  // group each; the strip and the title bar never come in between. With
  // ComfyUI in use the image deck holds the big card's controls and its
  // three small cards; with «Nessuno», «Usa ComfyUI».
  for (final comfy in [false, true]) {
    testWidgets('Motore largo a 1280×800${comfy ? ', con ComfyUI' : ''}: '
        'motori, instradamento, modelli, immagini, motore delle immagini; '
        'la testata mai in mezzo', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await _pumpScreen(
          t,
          size: const Size(1280, 800),
          tab: SettingsTab.engine,
          settings: ExtendedAppSettings(
            imageBackend: comfy
                ? ExtendedAppSettings.imageBackendComfyui
                : ExtendedAppSettings.imageBackendNone,
          ),
        );
        expect(find.byType(AIServicesTab), findsOneWidget);
        _focusStripTab(t, 'Motore');
        await _settle(t);

        // Part of them may be built below the view.
        Element rowOf(Finder f) => t.element(f);
        final route = rowOf(find.byType(RoutingSection, skipOffstage: false));
        final reading = rowOf(
          find.byType(ReadingImagesSection, skipOffstage: false),
        );
        final models = rowOf(
          find.byType(OllamaModelsSection, skipOffstage: false),
        );
        final deck = t.element(
          find.byType(ImageEngineDeck, skipOffstage: false),
        );
        // The small cards the walk stopped on, by their door.
        final cards = <String>{};
        String where(Element e) {
          var at = '-';
          e.visitAncestorElements((a) {
            if (a == route) at = 'R';
            if (a == models) at = 'M';
            if (a == reading) at = 'I';
            if (a == deck) return false;
            for (final door in ImageDeckDoor.values) {
              if (a.widget.key == ValueKey('image.deck.${door.name}')) {
                cards.add(door.name);
              }
            }
            return at == '-';
          });
          return at;
        }

        // The walk stops when the focus leaves the content: a header stop
        // in the middle would cut it short, before the end of the tab.
        final pass = await _pass(t, tag: where);
        final classes = pass.map((s) => s.tag).join();
        expect(
          RegExp(r'^-+R+-*M+-*I+-+$').hasMatch(classes),
          isTrue,
          reason: '${_names(pass)} → $classes',
        );
        // After the image reader: the image deck, then the workshop.
        final after = [
          for (final (i, s) in pass.indexed)
            if (i > classes.lastIndexOf('I')) s.name,
        ];
        expect(
          after,
          comfy
              ? containsAll(['Funzioni', 'Modelli', 'Consigliati'])
              : contains('Usa ComfyUI'),
        );
        expect(cards, comfy ? {'functions', 'models', 'suggestions'} : isEmpty);
        // COME RISPONDE is in Agente.
        expect(_names(pass), isNot(contains('Parametri del modello')));
        _expectInSight(pass, t.getRect(find.byType(TabBarView)), 'Motore');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // A dedicated page longer than the window: its rows after the title bar,
  // on the first pass and after the round through the title bar, each in
  // sight. With the reading order the rows scrolled above came first, out
  // of sight, and the list had dropped the first ones.
  testWidgets('una pagina dedicata più lunga della finestra: le righe in '
      'ordine dopo la barra, al primo giro e al secondo, sempre in vista', (
    t,
  ) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final navKey = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('la scheda')),
      ),
    );
    final rows = [for (var i = 1; i <= 14; i++) 'Riga $i'];
    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsSubpage(
          title: 'Parametri del modello',
          subtitle: 'Ragionamento, lunghezza e tempo di ogni uso.',
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SettingsCard(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(onPressed: () {}, child: Text(row)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    final view = t.getRect(find.byType(ListView));

    final first = await _pass(t, area: ListView);
    final second = await _pass(t, area: ListView);

    expect(_names(first), rows);
    expect(_names(second), rows);
    _expectInSight(first, view, 'primo giro');
    _expectInSight(second, view, 'secondo giro');
  });

  // The reveal is the traversal's callback, and it scrolls both ways: a
  // control below the view comes up to its bottom edge, one above it comes
  // down to its top edge, one in sight stays where it is.
  testWidgets('revealFocus porta in vista da sotto e da sopra, e non muove '
      'chi si vede già', (t) async {
    t.view.physicalSize = const Size(400, 300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final nodes = [for (var i = 0; i < 20; i++) FocusNode(debugLabel: '$i')];
    addTearDown(() {
      for (final n in nodes) {
        n.dispose();
      }
    });
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: [
              for (final n in nodes)
                Focus(focusNode: n, child: const SizedBox(height: 100)),
            ],
          ),
        ),
      ),
    );

    // The default callback of a forward Tab: it only ever scrolls down.
    revealFocus(
      nodes[5],
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    await t.pump();
    expect(nodes[5].hasPrimaryFocus, isTrue);
    expect(controller.offset, 300, reason: 'at the bottom edge of the view');

    revealFocus(
      nodes[1],
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    await t.pump();
    expect(nodes[1].hasPrimaryFocus, isTrue);
    expect(controller.offset, 100, reason: 'at the top edge of the view');

    revealFocus(nodes[2]);
    await t.pump();
    expect(controller.offset, 100, reason: 'already in sight');
  });

  // The order of the code, not the order nodes were attached in: a row the
  // list builds again (scrolled back into view) or a button that appears
  // after an answer kept its place, instead of going to the end.
  testWidgets('settingsTraversalPolicy segue l\'ordine del codice anche per '
      'un controllo nato dopo', (t) async {
    var showMiddle = false;
    late StateSetter setState;
    Widget button(String label) =>
        TextButton(key: ValueKey(label), onPressed: () {}, child: Text(label));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsTraversalGroup(
            child: StatefulBuilder(
              builder: (context, set) {
                setState = set;
                return Column(
                  children: [
                    button('primo'),
                    if (showMiddle) button('secondo'),
                    button('terzo'),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    // «secondo» nasce dopo «terzo»: nell'albero del fuoco viene dopo.
    setState(() => showMiddle = true);
    await t.pump();

    Focus.of(t.element(find.text('primo'))).requestFocus();
    await t.pump();
    final seen = <String>[];
    for (var i = 0; i < 2; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      seen.add(_nameOf(FocusManager.instance.primaryFocus!));
    }
    expect(seen, ['secondo', 'terzo']);
  });
}
