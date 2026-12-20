import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/utils/relative_future.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_templates_gallery.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'automation_png.dart' show loadDashboardPngFonts;
import 'automation_test_harness.dart';

const _runnable = AutomationTemplates.runnable;

Finder _card(AutomationTemplate t) =>
    find.byKey(ValueKey('auto.template.${t.id}'));

Finder _use(AutomationTemplate t) =>
    find.byKey(ValueKey('auto.template.${t.id}.use'));

Finder _inUse(AutomationTemplate t) =>
    find.byKey(ValueKey('auto.template.${t.id}.inUse'));

/// Il chip dell'orario di [t]: il riquadro attorno alle sue parole.
Finder _whenTag(AutomationTemplate t) => find
    .ancestor(
      of: find.descendant(
        of: _card(t),
        matching: find.text(automationTemplateWhen(t)),
      ),
      matching: find.byType(Container),
    )
    .first;

/// Un limite come lo scrive una scheda: «Non cancella niente», con o
/// senza gli spazi che non vanno a capo.
final _limit = RegExp(r'Non[ \u00a0]\p{L}+[ \u00a0]niente', unicode: true);

/// Lo spazio che non va a capo.
const _nbsp = '\u00a0';

/// Per ogni limite che una scheda può promettere, la frase che l'istruzione
/// deve dire all'agente perché la promessa sia vera. Un limite nuovo si
/// aggiunge qui, insieme alla sua frase: la scheda non promette niente che
/// l'agente non si sia sentito chiedere.
const _orders = {
  'Non corregge niente': 'Non correggere niente',
  'Non cancella niente': 'Non cancellare niente',
  'Non aggiorna niente': 'Non aggiornare niente',
  'Non modifica niente': 'Non modificare niente',
};

/// I due fondi della pagina dietro la galleria: la notte e il punto più
/// chiaro del suo alone (quello di `AutomationMainScreen`).
final _pageFloors = [
  HudTheme.background,
  Color.lerp(HudTheme.panel, HudTheme.background, 0.2)!,
];

/// Se ci sono i font con cui l'app disegna (quelli delle PNG): le misure
/// del testo ingrandito sono una questione di glifi veri.
final bool _realFonts = [
  for (final w in ['L', 'R', 'M', 'B'])
    '/usr/share/fonts/truetype/ubuntu/Ubuntu-$w.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
].every((f) => File(f).existsSync());

/// La galleria nella colonna della pagina (al più 1080, margini di 24) in
/// una finestra di [size], col testo a [textScale]. Ogni modello usato
/// finisce nella lista che torna. Nell'app «Usa questo modello» lo passa
/// alla pagina, che apre l'editor: lo provano i test della pagina e
/// `template_prefill_test`.
Future<List<AutomationTemplate>> _pumpGallery(
  WidgetTester tester,
  AutomationTestBench bench, {
  Size size = const Size(1440, 900),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final used = <AutomationTemplate>[];
  await tester.pumpWidget(
    bench.scope(
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          backgroundColor: HudTheme.background,
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: AutomationTemplatesGallery(onUse: used.add),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return used;
}

/// I colori con cui [text] scrive: il suo, o quelli dei pezzi di un testo
/// ricco (le ore in monospace ereditano quello della frase).
List<Color> _inks(Text text) {
  final inks = <Color>[];
  void visit(InlineSpan span, Color? inherited) {
    final color = span.style?.color ?? inherited;
    if (span is TextSpan) {
      if ((span.text ?? '').trim().isNotEmpty && color != null) {
        inks.add(color);
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, color);
      }
    }
  }

  final own = text.style?.color;
  if (text.textSpan case final span?) {
    visit(span, own);
  } else if (own != null) {
    inks.add(own);
  }
  return inks;
}

/// I fondi dipinti sotto [element], dal più vicino: vetro, chip, pulsante.
List<Color> _fillsUnder(Element element) {
  final fills = <Color>[];
  element.visitAncestorElements((ancestor) {
    final w = ancestor.widget;
    if (w is DecoratedBox &&
        w.position == DecorationPosition.background &&
        w.decoration is BoxDecoration) {
      final color = (w.decoration as BoxDecoration).color;
      if (color != null) fills.add(color);
    }
    return w is! AutomationTemplatesGallery;
  });
  return fills;
}

void main() {
  group('i testi dei modelli eseguibili', () {
    test('ogni descrizione dice l\'ora del suo cron, scritta come la scrive '
        'la pagina', () {
      // Da un lunedì, due settimane: abbastanza per vedere ogni ora e ogni
      // giorno in cui la pianificazione parte.
      final monday = DateTime(2026, 11, 2);
      for (final t in _runnable) {
        final cron = t.cronSchedule;
        if (cron == null) {
          expect(t.description, contains('a mano'), reason: t.id);
          continue;
        }
        final fires = nextFires(cron, monday, count: 30);
        expect(fires, isNotEmpty, reason: t.id);
        for (final at in fires) {
          // «alle 08:00», come il chip accanto, le righe e i messaggi: la
          // stessa ora detta in un modo solo, non «alle 8» sopra «08:00».
          expect(
            t.description,
            contains('alle ${formatClock(at)}'),
            reason: '${t.id}: parte alle ${formatClock(at)}',
          );
        }
        // Un modello settimanale nomina il suo giorno.
        final weekdays = {for (final at in fires) at.weekday};
        if (weekdays.length < 7) {
          for (final day in weekdays) {
            expect(
              t.description.toLowerCase(),
              contains(_weekdayNames[day - 1]),
              reason: t.id,
            );
          }
        }
        // «Mattina» e «sera» devono essere vere anche loro.
        final hours = {for (final at in fires) at.hour};
        if (t.description.contains('mattina')) {
          expect(hours.every((h) => h >= 5 && h < 12), isTrue, reason: t.id);
        }
        if (t.description.contains('sera')) {
          expect(hours.every((h) => h >= 17), isTrue, reason: t.id);
        }
      }
    });

    test('ogni limite scritto sulla scheda è un\'istruzione per l\'agente', () {
      for (final t in _runnable) {
        final written = [
          for (final m in _limit.allMatches(t.description)) m[0]!,
        ];
        expect(
          written,
          isNotEmpty,
          reason: '${t.id}: la scheda non dice cosa non fa',
        );
        // Su una riga sola a ogni larghezza: «niente.» da solo sotto la
        // frase si legge come un'altra cosa.
        for (final limit in written) {
          expect(limit, isNot(contains(' ')), reason: '${t.id}: «$limit»');
        }
        final promised = [
          for (final limit in written) limit.replaceAll(_nbsp, ' '),
        ];
        for (final limit in promised) {
          final order = _orders[limit];
          expect(
            order,
            isNotNull,
            reason:
                '${t.id}: «$limit» non è tra i limiti noti: aggiungilo a '
                '_orders con la frase che l\'istruzione deve dire',
          );
          expect(
            t.prompt,
            contains(order),
            reason:
                '${t.id} promette «$limit», ma l\'istruzione non dice '
                '«$order»',
          );
        }
      }
    });

    test('una scheda non promette progetti che l\'agente non vede', () {
      // L'istruzione lavora sui progetti del workspace: senza un progetto
      // scelto è la sandbox, non ogni cartella dei «tuoi progetti». Dove
      // lavora lo dice la nota sotto le schede, e l'editor prima di creare.
      for (final t in _runnable) {
        expect(t.description, isNot(contains('tuoi')), reason: t.id);
      }
    });

    test('titoli e descrizioni in italiano, senza emoji', () {
      final english = RegExp(
        r'\b(template|daily|weekly|report|check|digest|schedule|update|'
        r'cron|prompt|ready)\b',
        caseSensitive: false,
      );
      final emoji = RegExp(
        r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]',
        unicode: true,
      );
      for (final t in _runnable) {
        for (final text in [t.name, t.description]) {
          expect(english.hasMatch(text), isFalse, reason: '${t.id}: $text');
          expect(emoji.hasMatch(text), isFalse, reason: '${t.id}: $text');
        }
        // Maiuscola solo all'inizio, come ogni titolo dell'app.
        expect(t.name[0], t.name[0].toUpperCase(), reason: t.id);
        expect(
          t.name.substring(1),
          t.name.substring(1).toLowerCase(),
          reason: t.id,
        );
      }
    });

    test('ogni modello ha un glifo suo', () {
      final glyphs = [for (final t in _runnable) automationTemplateGlyph(t)];
      expect(glyphs.toSet(), hasLength(_runnable.length));
      expect(glyphs, isNot(contains(AppIcons.scheduledWork)));
    });

    test('quando parte, a parole e con la maiuscola', () {
      expect(
        [for (final t in _runnable) automationTemplateWhen(t)],
        [
          'Ogni giorno alle 08:00',
          'Ogni giorno alle 20:00',
          'Ogni venerdì alle 18:00',
          'Ogni lunedì alle 09:00',
        ],
      );
      const manual = AutomationTemplate(
        id: 'x',
        name: 'A mano',
        description: 'Parte solo a mano.',
        category: AutomationCategory.custom,
        service: ServiceProvider.custom,
      );
      expect(automationTemplateWhen(manual), 'Solo a mano');
    });

    test('il glifo del chip: l\'orologio per una pianificazione, ⏵ per '
        '«Solo a mano», come la piastrella della riga; mai la mano, che è '
        'di «Serve te»', () {
      for (final t in _runnable) {
        expect(automationTemplateWhenGlyph(t), AppIcons.clock, reason: t.id);
      }
      for (final cron in [null, '', '  ']) {
        final manual = AutomationTemplate(
          id: 'x',
          name: 'A mano',
          description: 'Parte solo a mano.',
          category: AutomationCategory.custom,
          service: ServiceProvider.custom,
          cronSchedule: cron,
        );
        expect(automationTemplateWhen(manual), 'Solo a mano', reason: cron);
        expect(
          automationTemplateWhenGlyph(manual),
          AppIcons.circlePlay,
          reason: cron,
        );
      }
    });
  });

  group('i modelli già fra le tue', () {
    final checkup = _runnable[0];
    final disk = _runnable[1];
    final digest = _runnable[2];
    final dependencies = _runnable[3];

    test('per nome', () {
      expect(templatesInUse([automation('a1', name: checkup.name)]), {
        checkup.id,
      });
    });

    test('per istruzione, anche con un altro nome', () {
      expect(
        templatesInUse([
          automation('a1', name: 'La mia guardia', prompt: disk.prompt),
        ]),
        {disk.id},
      );
    });

    test('gli spazi attorno non contano, né nel nome né nell\'istruzione', () {
      expect(
        templatesInUse([
          automation('a1', name: '  ${digest.name}\n'),
          automation('a2', name: 'Altro', prompt: '\n ${dependencies.prompt} '),
        ]),
        {digest.id, dependencies.id},
      );
    });

    test('nessuna corrispondenza, nessun modello: un nome che comincia come '
        'quello del modello non basta', () {
      expect(templatesInUse(const []), isEmpty);
      // «Controllo mattutino», non «Controllo mattutino dei progetti».
      expect(templatesInUse([automation('a1')]), isEmpty);
      expect(
        templatesInUse([
          automation('a2', name: 'Altro', prompt: 'controlla i progetti'),
        ]),
        isEmpty,
      );
    });

    test('un\'istruzione che non è una stringa non conta', () {
      expect(
        templatesInUse([
          automation('a1', name: 'Altro').copyWith(config: {'prompt': 42}),
          automation('a2', name: 'Altro ancora').copyWith(
            config: {
              'prompt': [disk.prompt],
            },
          ),
        ]),
        isEmpty,
      );
    });
  });

  group('le colonne', () {
    test('al più tre, una sola sotto i 700 px', () {
      expect(automationGalleryColumns(1080, 3), 3);
      expect(automationGalleryColumns(1080, 6), 3);
      expect(automationGalleryColumns(800, 6), 2);
      expect(automationGalleryColumns(699, 6), 1);
      expect(automationGalleryColumns(528, 4), 1);
    });

    test('mai una scheda sola in fondo se una colonna in meno basta', () {
      // Quattro in tre colonne: 3 + 1. In due: 2 + 2, le stesse righe.
      expect(automationGalleryColumns(1080, 4), 2);
      expect(automationGalleryColumns(1080, 2), 2);
      expect(automationGalleryColumns(1080, 1), 1);
      // Cinque o sette: con due colonne servirebbe una riga in più.
      expect(automationGalleryColumns(1080, 5), 3);
      expect(automationGalleryColumns(1080, 7), 3);
    });
  });

  group('la galleria', () {
    late AutomationTestBench bench;
    setUp(() async => bench = await AutomationTestBench.open());
    tearDown(() => bench.close());

    testWidgets('mostra i modelli eseguibili, in ordine, e nient\'altro', (
      tester,
    ) async {
      await _pumpGallery(tester, bench);

      // Le schede, non i loro pezzi (`.use`, `.tile.…`, `.inUse`): la chiave
      // finisce con l'id del modello.
      final cards = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            RegExp(r'^auto\.template\.[^.]+$').hasMatch(key.value);
      });
      expect(cards, findsNWidgets(_runnable.length));

      // In ordine di lettura: per righe, da sinistra a destra.
      final positions = [
        for (final t in _runnable) tester.getTopLeft(_card(t)),
      ];
      for (var i = 1; i < positions.length; i++) {
        final before = positions[i - 1];
        final now = positions[i];
        expect(
          now.dy > before.dy || (now.dy == before.dy && now.dx > before.dx),
          isTrue,
          reason: '${_runnable[i].id} dopo ${_runnable[i - 1].id}',
        );
      }

      expect(
        [for (final t in _runnable) t.name],
        [
          'Controllo mattutino dei progetti',
          'Guardia dello spazio su disco',
          'Riepilogo della settimana',
          'Dipendenze da aggiornare',
        ],
      );
      for (final t in _runnable) {
        expect(
          find.descendant(of: _card(t), matching: find.text(t.name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _card(t), matching: find.text(t.description)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _card(t),
            matching: find.text(automationTemplateWhen(t)),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _use(t),
            matching: find.text('Usa questo modello'),
          ),
          findsOneWidget,
        );
      }

      // I modelli di servizi che non esistono restano nel codice, non qui.
      for (final t in AutomationTemplates.all.where((t) => !t.isRunnable)) {
        expect(find.text(t.name), findsNothing, reason: t.id);
      }
      expect(find.textContaining('Connect'), findsNothing);
      expect(find.textContaining('Template'), findsNothing);
    });

    testWidgets('il glifo di ogni modello sta nella piastrella degli stati '
        'delle righe, nel corallo; il chip dell\'orario ha l\'orologio', (
      tester,
    ) async {
      await _pumpGallery(tester, bench);

      for (final t in _runnable) {
        final tile = find.descendant(
          of: _card(t),
          matching: find.byType(AutomationStateTile),
        );
        expect(tile, findsOneWidget, reason: t.id);
        final look = tester.widget<AutomationStateTile>(tile).look;
        expect(look.icon, automationTemplateGlyph(t), reason: t.id);
        expect(look.tone, HudTheme.accent, reason: t.id);
        expect(
          find.byKey(ValueKey('auto.template.${t.id}.tile.template')),
          findsOneWidget,
          reason: t.id,
        );
        final glyph = tester.widget<Icon>(
          find.descendant(
            of: tile,
            matching: find.byIcon(automationTemplateGlyph(t)),
          ),
        );
        expect(glyph.color, HudTheme.accent, reason: t.id);
        // Il chip dell'orario: l'orologio, mai la mano di «Serve te».
        expect(
          find.descendant(
            of: _whenTag(t),
            matching: find.byIcon(AppIcons.clock),
          ),
          findsOneWidget,
          reason: t.id,
        );
        expect(
          find.descendant(of: _card(t), matching: find.byIcon(AppIcons.hand)),
          findsNothing,
          reason: t.id,
        );
      }
    });

    testWidgets('«Già tra le tue» solo sulle schede dei modelli che hai già, '
        'dopo il chip dell\'orario, e nel nome che sente chi legge lo '
        'schermo; «Usa questo modello» resta', (tester) async {
      final semantics = tester.ensureSemantics();
      await bench.seed([
        // Una col nome del modello, una con la sua istruzione.
        automation('a1', name: _runnable[0].name),
        automation(
          'a2',
          name: 'La mia guardia',
          cron: '0 20 * * *',
          prompt: _runnable[1].prompt,
        ),
      ]);
      final used = await _pumpGallery(tester, bench);
      final mine = {_runnable[0].id, _runnable[1].id};

      for (final t in _runnable) {
        final label = tester.getSemantics(_card(t)).label;
        if (!mine.contains(t.id)) {
          expect(_inUse(t), findsNothing, reason: t.id);
          expect(label, '${t.name}. ${t.description}', reason: t.id);
          continue;
        }
        final tag = _inUse(t);
        expect(tag, findsOneWidget, reason: t.id);
        expect(
          find.descendant(of: tag, matching: find.text('Già tra le tue')),
          findsOneWidget,
          reason: t.id,
        );
        expect(
          find.descendant(of: tag, matching: find.byIcon(AppIcons.check)),
          findsOneWidget,
          reason: t.id,
        );
        // Le etichette arrivano a Orca, i suggerimenti no.
        expect(
          label,
          '${t.name}, già tra le tue. ${t.description}',
          reason: t.id,
        );
        // Dopo il chip dell'orario: accanto, o sotto se non ci sta (i
        // quadratini del font dei test sono più larghi dei glifi veri; con
        // quelli, a 1440, sta accanto: lo prova il gruppo dei font
        // dell'app).
        final when = tester.getRect(_whenTag(t));
        final rect = tester.getRect(tag);
        expect(
          rect.left > when.right &&
                  (rect.center.dy - when.center.dy).abs() < 1 ||
              rect.top >= when.bottom,
          isTrue,
          reason: '${t.id}: «Già tra le tue» prima dell\'orario',
        );
        // La ricetta del chip dell'orario: il fondo bianco al 6 %, gli
        // angoli a 6, le parole a 12,5 nel corpo, il glifo da 14.
        final frame = find
            .descendant(of: tag, matching: find.byType(Container))
            .first;
        final box =
            tester.widget<Container>(frame).decoration! as BoxDecoration;
        expect(box.color, Colors.white.withValues(alpha: 0.06));
        expect(box.borderRadius, BorderRadius.circular(6));
        final words = tester.widget<Text>(
          find.descendant(of: tag, matching: find.text('Già tra le tue')),
        );
        final style = words.textSpan!.style ?? words.style!;
        expect(style.fontSize, 12.5);
        expect(style.color, AutomationInk.body);
        expect(
          tester.getSize(
            find.descendant(of: tag, matching: find.byIcon(AppIcons.check)),
          ),
          const Size(14, 14),
        );
      }

      // Una seconda copia resta una scelta: «Usa questo modello» c'è e va.
      await tester.tap(_use(_runnable[0]));
      await tester.pump();
      expect(used, [_runnable[0]]);
      semantics.dispose();
    });

    testWidgets('quando ne crei una dal modello, la scheda lo dice subito', (
      tester,
    ) async {
      await _pumpGallery(tester, bench);
      expect(_inUse(_runnable[2]), findsNothing);

      final container = ProviderScope.containerOf(
        tester.element(_card(_runnable[2])),
      );
      await container
          .read(automationControllerProvider.notifier)
          .createAutomation(
            _runnable[2].toAutomation(id: 'mia').copyWith(name: 'Mia'),
          );
      await tester.pumpAndSettle();

      // Il nome è un altro, l'istruzione è quella del modello.
      expect(_inUse(_runnable[2]), findsOneWidget);
    });

    testWidgets('sotto le schede, dove lavora l\'agente e dove trovi il '
        'risultato', (tester) async {
      await _pumpGallery(tester, bench);

      final note = find.byKey(const ValueKey('auto.templates.note'));
      expect(note, findsOneWidget);
      final words = tester
          .widget<Text>(note)
          .textSpan!
          .toPlainText()
          .replaceAll(_nbsp, ' ');
      expect(words, contains(kAgentSandboxPath));
      expect(words, contains('agenti in background'));
      // Sotto l'ultima riga di schede, non in mezzo.
      expect(
        tester.getTopLeft(note).dy,
        greaterThan(tester.getBottomLeft(_card(_runnable.last)).dy),
      );
    });

    testWidgets('«Usa questo modello» passa il modello giusto', (tester) async {
      final used = await _pumpGallery(tester, bench);

      await tester.tap(_use(_runnable[1]));
      await tester.pump();
      expect(used, [_runnable[1]]);

      // Tutta la scheda è il pulsante: anche il titolo.
      await tester.tap(
        find.descendant(
          of: _card(_runnable[3]),
          matching: find.text(_runnable[3].name),
        ),
      );
      await tester.pump();
      expect(used, [_runnable[1], _runnable[3]]);
    });

    testWidgets('da tastiera: una fermata per scheda, Invio e Spazio', (
      tester,
    ) async {
      final used = await _pumpGallery(tester, bench);

      bool focused(AutomationTemplate t) {
        final focus = FocusManager.instance.primaryFocus?.context;
        if (focus == null) return false;
        return find
            .ancestor(
              of: find.byElementPredicate((e) => e == focus),
              matching: _card(t),
            )
            .evaluate()
            .isNotEmpty;
      }

      // L'ordine del Tab è quello della lettura, una fermata per scheda.
      for (final t in _runnable) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focused(t), isTrue, reason: t.id);
      }

      // Indietro sulla prima e Invio; poi la seconda con lo Spazio.
      for (var i = 0; i < _runnable.length - 1; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
      }
      expect(focused(_runnable.first), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(used, [_runnable.first]);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(used, [_runnable.first, _runnable[1]]);
    });

    testWidgets('il fuoco da tastiera si vede: l\'anello, e il pulsante si '
        'accende come il secondario dell\'area sotto il puntatore', (
      tester,
    ) async {
      await _pumpGallery(tester, bench);

      Finder ring(AutomationTemplate t) => find.descendant(
        of: _card(t),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).border?.top.color ==
                  HudTheme.violetSoft,
        ),
      );
      BoxDecoration frameOf(AutomationTemplate t) =>
          tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: _use(t),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      final rest = AutomationInk.secondaryFrame(const {});
      final lit = AutomationInk.secondaryFrame(const {WidgetState.hovered});

      expect(ring(_runnable.first), findsNothing);
      expect(frameOf(_runnable.first), rest);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ring(_runnable.first), findsOneWidget);
      expect(ring(_runnable[1]), findsNothing);
      // Il pulsante dice cosa fa Invio: acceso sulla scheda col fuoco, a
      // riposo sulle altre. Lo stesso secondario di «Esegui ora», non un
      // corallo suo: l'anello è già quello della scheda.
      expect(frameOf(_runnable.first), lit);
      expect(frameOf(_runnable[1]), rest);
      expect(lit.color, isNotNull);
      for (final frame in [rest, lit]) {
        final edge = (frame.border! as Border).top.color;
        expect((edge.r, edge.g, edge.b), (1.0, 1.0, 1.0));
      }
    });

    testWidgets('«Usa questo modello» è disegnato con il secondario '
        'dell\'area: le stesse parole, lo stesso filo, alto 40', (
      tester,
    ) async {
      await _pumpGallery(tester, bench);
      final t = _runnable.first;

      final words = tester.widget<Text>(
        find.descendant(of: _use(t), matching: find.text('Usa questo modello')),
      );
      expect(words.style!.color, AutomationInk.secondaryInk(const {}));
      expect(words.style!.fontSize, AutomationInk.secondaryLabel.fontSize);
      expect(words.style!.fontWeight, AutomationInk.secondaryLabel.fontWeight);
      // Il filo disegnato davvero, letto dal riquadro sotto le parole, è
      // quello del secondario vero a riposo. Prima qui si confrontava
      // `secondaryFrame` con `AutomationInk.edge`, che non leggeva niente
      // di disegnato.
      final drawn =
          tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: _use(t),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      final secondary = AutomationInk.secondary(tester.element(_use(t)));
      expect((drawn.border! as Border).top, secondary.side!.resolve(const {}));
      expect(tester.getSize(_use(t)).height, greaterThanOrEqualTo(40));
    });

    testWidgets('le parole si leggono a riposo e col fuoco, sulla notte e '
        'sull\'alone della pagina', (tester) async {
      await _pumpGallery(tester, bench);

      // Il contrasto vero di ogni testo: il suo colore sopra tutti i fondi
      // che ha dietro (vetro della scheda, chip, pulsante), su ognuno dei
      // due fondi della pagina.
      void readable(Finder scope, String state) {
        final texts = find.descendant(
          of: scope,
          matching: find.byType(Text),
          matchRoot: true,
        );
        expect(texts, findsWidgets);
        for (final element in texts.evaluate()) {
          final text = element.widget as Text;
          final fills = _fillsUnder(element);
          for (final floor in _pageFloors) {
            var surface = floor;
            for (final fill in fills.reversed) {
              surface = Color.alphaBlend(fill, surface);
            }
            for (final ink in _inks(text)) {
              expect(
                contrastRatio(Color.alphaBlend(ink, surface), surface),
                greaterThanOrEqualTo(wcagAaRatio),
                reason:
                    '$state: «${text.data ?? text.textSpan?.toPlainText()}»',
              );
            }
          }
        }
      }

      // Il glifo corallo sulla sua piastrella: almeno 3:1, come quello dello
      // stato sulle righe, anche con la scheda col fuoco (niente velo che
      // lo spenga).
      void glyphsVisible(String state) {
        for (final t in _runnable) {
          final element = find
              .descendant(
                of: _card(t),
                matching: find.byIcon(automationTemplateGlyph(t)),
              )
              .evaluate()
              .single;
          final icon = element.widget as Icon;
          for (final floor in _pageFloors) {
            var surface = floor;
            for (final fill in _fillsUnder(element).reversed) {
              surface = Color.alphaBlend(fill, surface);
            }
            expect(
              contrastRatio(icon.color!, surface),
              greaterThanOrEqualTo(3),
              reason: '${t.id} $state',
            );
          }
        }
      }

      for (final t in _runnable) {
        readable(_card(t), '${t.id} a riposo');
      }
      glyphsVisible('a riposo');
      readable(
        find.byKey(const ValueKey('auto.templates.note')),
        'la nota sotto le schede',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      readable(_card(_runnable.first), '${_runnable.first.id} col fuoco');
      glyphsVisible('col fuoco');
    });

    testWidgets('una scheda è un nodo solo: nome e cosa fa nell\'etichetta, '
        'l\'ora una volta, e il tocco nel suggerimento', (tester) async {
      // Su Linux a Orca arrivano solo etichetta e valore: con la
      // descrizione nel suggerimento, ogni scheda si sentiva come un nome
      // nudo, senza cosa fa, quando, e cosa non fa.
      final semantics = tester.ensureSemantics();
      await _pumpGallery(tester, bench);

      for (final t in _runnable) {
        expect(
          tester.getSemantics(_card(t)),
          isSemantics(
            label: '${t.name}. ${t.description}',
            isButton: true,
            isFocusable: true,
            hasTapAction: true,
          ),
          reason: t.id,
        );
        final data = tester.getSemantics(_card(t)).getSemanticsData();
        expect(
          data.hint,
          'Usa questo modello: apre l\'editor già compilato.',
          reason: t.id,
        );
        // L'ora la dice già la descrizione: il chip non la ripete a chi
        // ascolta, come «Ogni giorno alle 08:00. Ogni mattina alle 08:00…».
        expect(
          data.label,
          isNot(contains(automationTemplateWhen(t))),
          reason: t.id,
        );
        // I testi visibili ripetono il nodo, non si aggiungono a lui.
        expect(
          find.bySemanticsLabel(RegExp('^${RegExp.escape(t.name)}')),
          findsOneWidget,
          reason: t.id,
        );
      }
      semantics.dispose();
    });

    for (final (size, columns) in [
      (const Size(1440, 900), 2),
      (const Size(1100, 760), 2),
      (const Size(760, 900), 2),
      (const Size(560, 900), 1),
      (const Size(375, 812), 1),
    ]) {
      testWidgets('a ${size.width.toInt()}×${size.height.toInt()}: '
          '${columns == 1 ? 'una colonna' : '$columns colonne'}, niente '
          'tagliato', (tester) async {
        await _pumpGallery(tester, bench, size: size);
        expect(tester.takeException(), isNull);

        final xs = {for (final t in _runnable) tester.getTopLeft(_card(t)).dx};
        expect(xs, hasLength(columns));
        final rows = {
          for (final t in _runnable) tester.getTopLeft(_card(t)).dy,
        };
        expect(rows, hasLength((_runnable.length / columns).ceil()));

        for (final t in _runnable) {
          final card = tester.getRect(_card(t));
          // Nessun testo che si tronca o sfuma, nemmeno il titolo: i
          // limiti stanno in fondo alla frase. E ogni parola dentro la
          // scheda.
          for (final element
              in find
                  .descendant(of: _card(t), matching: find.byType(Text))
                  .evaluate()) {
            final text = element.widget as Text;
            final said = text.data ?? text.textSpan?.toPlainText();
            expect(text.maxLines, isNull, reason: '${t.id}: «$said»');
            expect(text.overflow, isNull, reason: '${t.id}: «$said»');
            final box = element.findRenderObject()! as RenderBox;
            final rect = box.localToGlobal(Offset.zero) & box.size;
            expect(
              card.contains(rect.topLeft) &&
                  card.contains(rect.bottomRight - const Offset(1, 1)),
              isTrue,
              reason: '${t.id}: «$said» esce dalla scheda',
            );
          }
          final use = tester.getRect(_use(t));
          expect(card.contains(use.topLeft), isTrue, reason: t.id);
          expect(card.contains(use.bottomRight), isTrue, reason: t.id);
        }
        // Le schede di una riga sono alte uguali.
        for (var i = 0; i + 1 < _runnable.length; i += columns) {
          if (columns < 2) break;
          expect(
            tester.getSize(_card(_runnable[i])).height,
            tester.getSize(_card(_runnable[i + 1])).height,
          );
        }
      });
    }

    for (final size in const [
      Size(1100, 760),
      Size(560, 900),
      Size(375, 812),
    ]) {
      testWidgets(
        'col testo a una volta e mezza, a ${size.width.toInt()} px, niente '
        'esce dal bordo',
        (tester) async {
          await _pumpGallery(tester, bench, size: size, textScale: 1.5);
          expect(tester.takeException(), isNull);
          for (final t in _runnable) {
            final card = tester.getRect(_card(t));
            final use = tester.getRect(_use(t));
            expect(card.contains(use.topLeft), isTrue, reason: t.id);
            expect(card.contains(use.bottomRight), isTrue, reason: t.id);
            final tag = tester.getRect(
              find.descendant(
                of: _card(t),
                matching: find.text(automationTemplateWhen(t)),
              ),
            );
            expect(card.contains(tag.bottomRight), isTrue, reason: t.id);
          }
        },
      );
    }

    // Con i glifi veri: se una parola tocca il bordo del pulsante è una
    // questione di ascendenti e discendenti, che i quadratini del font dei
    // test non hanno. Gruppo per ultimo: i font veri restano caricati.
    group('con i font dell\'app', () {
      setUpAll(loadDashboardPngFonts);

      for (final (size, stacked) in const [
        (Size(1440, 900), false),
        (Size(1100, 760), false),
        (Size(760, 900), true),
        (Size(560, 900), false),
        (Size(375, 812), true),
      ]) {
        testWidgets('a ${size.width.toInt()} px '
            '${stacked ? 'il pulsante va sotto il chip, largo quanto la '
                      'scheda' : 'chip e pulsante stanno in una riga, il '
                      'pulsante nell\'angolo'}', (tester) async {
          await _pumpGallery(tester, bench, size: size);
          expect(tester.takeException(), isNull);
          for (final t in _runnable) {
            final card = tester.getRect(_card(t));
            final use = tester.getRect(_use(t));
            final tag = tester.getRect(
              find.descendant(
                of: _card(t),
                matching: find.text(automationTemplateWhen(t)),
              ),
            );
            if (stacked) {
              expect(use.width, closeTo(card.width - 32, 0.5), reason: t.id);
              expect(use.top, greaterThan(tag.bottom), reason: t.id);
            } else {
              expect(
                (tag.center.dy - use.center.dy).abs(),
                lessThan(1),
                reason: '${t.id}: chip e pulsante sulla stessa riga',
              );
              expect(use.right, closeTo(card.right - 16, 0.5), reason: t.id);
            }
            // In fondo alla scheda, alla stessa distanza dal bordo.
            expect(use.bottom, closeTo(card.bottom - 16, 0.5));
          }
        });
      }

      for (final (size, stacked) in const [
        (Size(1440, 900), false),
        (Size(1100, 760), true),
      ]) {
        testWidgets(
          'con «Già tra le tue», a ${size.width.toInt()} px '
          '${stacked ? 'il chip non ci sta accanto al pulsante: tutte le '
                    'schede mettono il pulsante sotto, largo quanto loro' : 'orario, «Già tra le tue» e pulsante stanno in una '
                    'riga'}',
          (tester) async {
            await bench.seed([
              automation('a1', name: _runnable[0].name),
              automation('a2', name: _runnable[1].name, cron: '0 20 * * *'),
            ]);
            await _pumpGallery(tester, bench, size: size);
            expect(tester.takeException(), isNull);
            expect(_inUse(_runnable[0]), findsOneWidget);
            for (final t in _runnable) {
              final card = tester.getRect(_card(t));
              final use = tester.getRect(_use(t));
              final when = tester.getRect(_whenTag(t));
              if (_inUse(t).evaluate().isNotEmpty) {
                // Accanto all'orario, sulla sua riga, a ogni misura.
                final tag = tester.getRect(_inUse(t));
                expect(tag.left, greaterThan(when.right), reason: t.id);
                expect(
                  (tag.center.dy - when.center.dy).abs(),
                  lessThan(1),
                  reason: t.id,
                );
                expect(card.contains(tag.bottomRight), isTrue, reason: t.id);
              }
              if (stacked) {
                expect(use.width, closeTo(card.width - 32, 0.5), reason: t.id);
                expect(use.top, greaterThan(when.bottom), reason: t.id);
              } else {
                expect(
                  (when.center.dy - use.center.dy).abs(),
                  lessThan(1),
                  reason: '${t.id}: chip e pulsante sulla stessa riga',
                );
                expect(use.right, closeTo(card.right - 16, 0.5), reason: t.id);
              }
              expect(use.bottom, closeTo(card.bottom - 16, 0.5), reason: t.id);
            }
          },
        );
      }

      for (final size in const [
        Size(1100, 760),
        Size(560, 900),
        Size(375, 812),
      ]) {
        testWidgets(
          'col testo al doppio, a ${size.width.toInt()} px: il pulsante '
          'va sotto il chip, largo quanto la scheda, e le sue parole hanno '
          'aria dentro il bordo',
          (tester) async {
            await _pumpGallery(tester, bench, size: size, textScale: 2);
            expect(tester.takeException(), isNull);
            for (final t in _runnable) {
              final card = tester.getRect(_card(t));
              final use = tester.getRect(_use(t));
              final words = tester.getRect(
                find.descendant(
                  of: _use(t),
                  matching: find.text('Usa questo modello'),
                ),
              );
              expect(card.contains(use.bottomRight), isTrue, reason: t.id);
              // Al doppio anche 528 px sono stretti: corto e appeso a
              // sinistra sotto il chip, il pulsante sembrava caduto.
              expect(use.width, closeTo(card.width - 32, 0.5), reason: t.id);
              expect(
                words.top - use.top,
                greaterThanOrEqualTo(4),
                reason: '${t.id}: sopra le parole',
              );
              expect(
                use.bottom - words.bottom,
                greaterThanOrEqualTo(4),
                reason: '${t.id}: sotto le parole',
              );
              expect(words.left, greaterThanOrEqualTo(use.left), reason: t.id);
              expect(words.right, lessThanOrEqualTo(use.right), reason: t.id);
            }
          },
        );
      }
    }, skip: _realFonts ? false : 'mancano i font Ubuntu e DejaVu');
  });
}

const _weekdayNames = [
  'lunedì',
  'martedì',
  'mercoledì',
  'giovedì',
  'venerdì',
  'sabato',
  'domenica',
];
