import 'dart:async';
import 'dart:io';
import 'dart:ui' show CheckedState, Tristate;

import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/schedule_field.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'automation_test_harness.dart';

// L'editor delle automazioni sul banco: il controller vero su un database in
// memoria, la coda finta, l'orologio fermo a martedì 3 novembre 2026, 07:00.
// Prende il posto dei test del foglio di modifica: le stesse etichette
// («Nome», «Cosa deve fare», «Quando»), il FilledButton «Salva», i messaggi
// che dicono perché non si salva.

late AutomationTestBench bench;

/// Come si è chiuso l'editor. Aspettare il future della rotta dentro il
/// test bloccherebbe la zona finché resta aperto.
class _Closed {
  bool closed = false;
  Automation? saved;
}

/// Le finestre che si aprono sopra la pagina: l'editor e le sue domande.
class _Routes extends NavigatorObserver {
  int dialogs = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) dialogs++;
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

/// Il pulsante [label] del toast dell'area, qualunque widget lo disegni.
Finder _toastAction(String label) => find.descendant(
  of: find.byKey(const ValueKey('auto.toast')),
  matching: find.text(label),
);

/// Il testo nel campo [key].
String _textOf(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find
          .descendant(
            of: _key(key),
            matching: find.byType(TextField),
            matchRoot: true,
          )
          .first,
    )
    .controller!
    .text;

/// Il testo del Text con la chiave [key], con gli spazi che non si
/// spezzano (le date di «Prossime») scritti come spazi.
String _shown(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data!.replaceAll('\u00a0', ' ');

FilledButton _primary(WidgetTester tester) =>
    tester.widget<FilledButton>(_key('auto.editor.save'));

bool _chosen(WidgetTester tester, SchedulePreset preset) => tester
    .widget<ChoiceChip>(_key('auto.editor.schedule.${preset.name}'))
    .selected;

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

/// Apre l'editor da un pulsante, dall'unica strada che lo apre, come fanno
/// la pagina e le righe, e restituisce come si chiude. Il controller è già
/// carico, come nell'app, dove la lista lo tiene vivo.
Future<_Closed> _open(
  WidgetTester tester, {
  Automation? original,
  AutomationDraft? prefill,
  bool duplicate = false,
  AutomationEditorFocus focus = AutomationEditorFocus.instruction,
  AutomationGate gate = AutomationGate.open,
  Size size = const Size(1280, 900),
  List<WorkspaceProject> projects = const [],
  bool reduceMotion = false,
  double textScale = 1,
  List<NavigatorObserver> observers = const [],
  ExtendedAppSettings? settings,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final closed = _Closed();
  await tester.pumpWidget(
    bench.scope(
      gate: gate,
      extra: [
        workspaceProjectsProvider.overrideWith((ref) async => projects),
        // Sopra chi apre l'editor: il «Risparmio energia» si legge
        // all'apertura (ProviderScope.containerOf), oltre che dentro.
        if (settings != null)
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(settings),
          ),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        navigatorObservers: observers,
        // Sopra il navigatore: il dialogo dell'editor vede lo stesso testo.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: textScale == 1 ? null : TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                key: const ValueKey('test.open'),
                onPressed: () async {
                  final saved = await ref
                      .read(automationEditorOpenerProvider)
                      .open(
                        context,
                        original: original,
                        prefill: prefill,
                        duplicate: duplicate,
                        focus: focus,
                      );
                  closed
                    ..closed = true
                    ..saved = saved;
                },
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  _container(tester).read(automationControllerProvider.notifier);
  await tester.pumpAndSettle();
  await tester.tap(_key('test.open'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // Un fotogramma alla volta, finché l'editor non c'è: quello che aspetta
    // i suoi fotogrammi (l'annuncio d'apertura) aspetta ancora.
    for (var i = 0; i < 10 && _key('auto.editor').evaluate().isEmpty; i++) {
      await tester.pump();
    }
    expect(_key('auto.editor'), findsOneWidget);
  }
  return closed;
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find
        .descendant(
          of: _key(key),
          matching: find.byType(TextField),
          matchRoot: true,
        )
        .first,
    text,
  );
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// La chiave «auto.*» più vicina al fuoco di adesso, senza «auto.editor.».
String _focusedKey() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (context == null) return 'nessuno (${node?.debugLabel})';
  String? keyOf(Widget w) => switch (w.key) {
    ValueKey<String>(:final value) when value.startsWith('auto.') =>
      value.replaceFirst('auto.editor.', ''),
    _ => null,
  };
  var found = keyOf(context.widget);
  if (found != null) return found;
  context.visitAncestorElements((e) {
    found = keyOf(e.widget);
    return found == null;
  });
  return found ?? 'senza chiave (${node?.debugLabel})';
}

/// Dove va il fuoco premendo Tab [count] volte (Maiusc+Tab con [back]).
Future<List<String>> _tabs(
  WidgetTester tester,
  int count, {
  bool back = false,
}) async {
  final order = <String>[];
  for (var i = 0; i < count; i++) {
    if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    order.add(_focusedKey());
  }
  return order;
}

/// I tre pulsanti di «Strumenti e skill», senza niente di scelto.
const _kitButtons = ['kit.add.servers', 'kit.add.whatsapp', 'kit.add.skills'];

/// I chip di «Quando», nell'ordine in cui stanno a schermo.
final _scheduleChips = [
  for (final p in SchedulePreset.values) 'schedule.${p.name}',
];

/// I modelli di «Parti da un modello», nell'ordine in cui stanno a schermo.
List<String> _templateKeys() => [
  for (final t in AutomationTemplates.runnable) 'template.${t.id}',
];

/// Il campo disegnato di «Su quale progetto»: il bordo, il fondo, tutto
/// quello che si vede come campo.
Finder _projectField() {
  final inside = find.descendant(
    of: _key('auto.editor.project'),
    matching: find.byType(InputDecorator),
  );
  return inside.evaluate().isNotEmpty
      ? inside.first
      : find
            .ancestor(
              of: _key('auto.editor.project'),
              matching: find.byType(InputDecorator),
            )
            .first;
}

const _instruction = 'guarda i progetti e dimmi quali hanno test rossi';

/// Le parole del Text [key] sono bianche, e non sotto il 55 %: il tono di
/// uno stato va sul glifo accanto, mai sulle parole.
void _expectWhiteWords(WidgetTester tester, String key) {
  final ink = tester.widget<Text>(_key(key)).style!.color!;
  expect((ink.r, ink.g, ink.b), (1.0, 1.0, 1.0), reason: key);
  expect(ink.a, greaterThanOrEqualTo(0.55), reason: key);
}

/// Il suggerimento dentro il campo [key].
String? _hintOf(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find
          .descendant(
            of: _key(key),
            matching: find.byType(TextField),
            matchRoot: true,
          )
          .first,
    )
    .decoration!
    .hintText;

/// Il colore del filo sopra il piede.
Color _footerEdge(WidgetTester tester) {
  final box =
      tester.widget<Container>(_key('auto.editor.footer')).decoration!
          as BoxDecoration;
  return (box.border! as Border).top.color;
}

/// Le regioni vive (`Semantics(liveRegion: true)`) dentro [of].
Finder _liveRegions(Finder of) => find.descendant(
  of: of,
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && (w.properties.liveRegion ?? false),
  ),
);

/// Ctrl+[key], come la tastiera vera.
Future<void> _ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// [actual] si disegna come [recipe] in ogni stato: le parole, il fondo, il
/// velo, il bordo, la forma e la misura.
void _expectSameButton(ButtonStyle actual, ButtonStyle recipe) {
  for (final states in const [
    <WidgetState>{},
    {WidgetState.hovered},
    {WidgetState.pressed},
    {WidgetState.focused},
  ]) {
    final why = '$states';
    expect(
      actual.foregroundColor?.resolve(states),
      recipe.foregroundColor?.resolve(states),
      reason: why,
    );
    expect(
      actual.backgroundColor?.resolve(states),
      recipe.backgroundColor?.resolve(states),
      reason: why,
    );
    expect(
      actual.overlayColor?.resolve(states),
      recipe.overlayColor?.resolve(states),
      reason: why,
    );
    expect(actual.side?.resolve(states), recipe.side?.resolve(states));
    expect(actual.shape?.resolve(states), recipe.shape?.resolve(states));
    expect(
      actual.minimumSize?.resolve(states),
      recipe.minimumSize?.resolve(states),
    );
  }
  expect(actual.visualDensity, recipe.visualDensity);
}

/// Il campo disegnato dentro [field]: quello che porta il bordo.
InputDecoration _decorationIn(WidgetTester tester, Finder field) => tester
    .widget<InputDecorator>(
      find.descendant(of: field, matching: find.byType(InputDecorator)).first,
    )
    .decoration;

/// Il fuoco di un campo è l'anello dell'area: viola tenue, 2 px, angoli 8.
/// Prima era il corallo delle impostazioni, a ΔE 12 dal rosso di un errore:
/// il campo vuoto appena aperto sembrava sbagliato.
void _expectVioletFocus(InputDecoration decoration, String why) {
  final edge = decoration.focusedBorder! as OutlineInputBorder;
  expect(edge.borderSide.color, HudTheme.violetSoft, reason: why);
  expect(edge.borderSide.width, 2, reason: why);
  expect(edge.borderRadius, BorderRadius.circular(8), reason: why);
}

/// Un campo che non va: il rosso dei guasti, 1,5 px a riposo e 2 col fuoco.
void _expectDangerEdges(InputDecoration decoration, String why) {
  final rest = decoration.enabledBorder! as OutlineInputBorder;
  final focused = decoration.focusedBorder! as OutlineInputBorder;
  expect(
    (rest.borderSide.color, rest.borderSide.width),
    (HudTheme.danger, 1.5),
    reason: why,
  );
  expect(
    (focused.borderSide.color, focused.borderSide.width),
    (HudTheme.danger, 2.0),
    reason: why,
  );
}

/// Il glifo davanti al motivo del piede.
void _expectReasonGlyph(WidgetTester tester, IconData icon, Color tone) {
  final glyph = tester.widget<Icon>(_key('auto.editor.reason.glyph'));
  expect(glyph.icon, icon);
  expect(glyph.color, tone);
  expect(glyph.size, 14);
}

/// Dov'è il cursore nel campo [key].
TextSelection _selectionOf(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find
          .descendant(
            of: _key(key),
            matching: find.byType(TextField),
            matchRoot: true,
          )
          .first,
    )
    .controller!
    .selection;

/// Il perché di «Sostituire quello che hai scritto?»: i campi che il modello
/// riscrive, coi loro nomi. Prima «riscrive cosa deve fare, quando e il
/// nome», con «quando» che si leggeva come una congiunzione.
String _replaceBody(AutomationTemplate template) =>
    'Il modello «${template.name}» riscrive «Cosa deve fare», «Quando» e '
    '«Nome».';

/// La domanda prima che un modello riscriva il modulo, come la legge il
/// lettore di schermo: il titolo e il perché.
String _replaceQuestion(AutomationTemplate template) =>
    'Sostituire quello che hai scritto? ${_replaceBody(template)}';

/// La vista che scorre del modulo, quella con la chiave «auto.editor.form».
ScrollPosition _formScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: _key('auto.editor.form'),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Il tema scuro dell'app com'è su Linux, per le prove che misurano Linux:
/// la sua piattaforma, la densità compatta, niente spazio per il dito.
///
/// `AppTheme.darkTheme` nasce una volta, al primo uso, con la piattaforma di
/// quel momento: nel file è Android, il primo test, e le prove «su Linux»
/// misuravano bersagli di Android, alti 48 col loro spazio per il dito.
/// Tolta la densità standard dai chip di «Quando», la prova restava verde
/// con tutto il file e diventava rossa solo da sola. Non basta il tema della
/// MaterialApp: l'editor si riveste del tema dell'app, tre volte. Da
/// chiamare prima di [_open].
void _linuxTheme() {
  final before = AppTheme.darkTheme;
  AppTheme.darkTheme = before.copyWith(
    platform: TargetPlatform.linux,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  addTearDown(() => AppTheme.darkTheme = before);
}

/// Dentro l'editor vale il tema compatto di Linux: la misura che segue è
/// quella vera.
void _expectLinuxTheme(WidgetTester tester, String key) {
  final theme = Theme.of(tester.element(_key(key)));
  expect(theme.materialTapTargetSize, MaterialTapTargetSize.shrinkWrap);
  expect(theme.visualDensity, VisualDensity.compact);
}

/// Impostazioni ferme: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Quello che sente chi usa un lettore di schermo, in ordine: «fuoco: …»
/// con l'etichetta del nodo quando il fuoco semantico passa a lui,
/// «annuncio: …» col testo quando l'editor parla. Orca interrompe quello che
/// sta dicendo quando il fuoco cambia oggetto: un annuncio partito prima del
/// fuoco nuovo si perde. Vuole la semantica accesa; al posto della cattura
/// di `takeAnnouncements`, che in queste prove resta vuota.
List<String> _hearing(WidgetTester tester) {
  final heard = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final Object text},
      }) {
        heard.add('annuncio: $text');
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
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
  String? last;
  void listen() {
    String? focused;
    void visit(SemanticsNode node) {
      if (node.getSemanticsData().flagsCollection.isFocused ==
          Tristate.isTrue) {
        focused = node.label;
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    final root = owner.rootSemanticsNode;
    if (root != null) visit(root);
    if (focused != last) {
      last = focused;
      if (focused != null) heard.add('fuoco: ${focused!.split('\n').first}');
    }
  }

  owner.addListener(listen);
  addTearDown(() => owner.removeListener(listen));
  return heard;
}

void main() {
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  group('l\'unica strada per l\'editor', () {
    testWidgets('una richiesta mentre l\'editor è aperto non ne apre un '
        'secondo; chiuso, il prossimo si apre', (tester) async {
      final shown = <AutomationEditorRequest>[];
      final closing = Completer<Automation?>();
      final opener = AutomationEditorOpener(
        show: (context, request) {
          shown.add(request);
          return closing.future;
        },
      );
      await tester.pumpWidget(const MaterialApp(home: Text('pagina')));
      final context = tester.element(find.text('pagina'));

      final first = opener.open(context, prefill: const AutomationDraft());
      expect(opener.isOpen, isTrue);
      // Da un'altra strada, con altro da aprire: non apre niente.
      expect(await opener.open(context, original: automation('a1')), isNull);
      expect(shown, hasLength(1));
      expect(shown.single.original, isNull);

      closing.complete(null);
      expect(await first, isNull);
      expect(opener.isOpen, isFalse);
      await opener.open(context, original: automation('a1'), duplicate: true);
      expect(shown, hasLength(2));
      expect(shown.last.original?.id, 'a1');
      expect(shown.last.duplicate, isTrue);
    });

    testWidgets('con l\'editor vero aperto, un secondo «apri» non apre '
        'niente; chiuso, si riapre', (tester) async {
      final closed = await _open(tester);
      final opener = _container(tester).read(automationEditorOpenerProvider);
      final page = tester.element(find.byKey(const ValueKey('test.open')));

      expect(await opener.open(page), isNull);
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed.closed, isTrue);
      expect(opener.isOpen, isFalse);
      unawaited(opener.open(page));
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsOneWidget);
    });

    testWidgets('se il navigatore se ne va con l\'editor aperto, la guardia '
        'non resta chiusa: il prossimo si apre', (tester) async {
      // Un navigatore che si chiude non completa le rotte che ha sopra: la
      // guardia aspettava un editor che non poteva più chiudersi, e fino al
      // riavvio nessun ingresso apriva più niente.
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Widget app(int generation) => bench.scope(
        child: KeyedSubtree(
          key: ValueKey(generation),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  key: const ValueKey('test.open'),
                  onPressed: () => unawaited(
                    ref.read(automationEditorOpenerProvider).open(context),
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(1));
      _container(tester).read(automationControllerProvider.notifier);
      await tester.pumpAndSettle();
      await tester.tap(_key('test.open'));
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsOneWidget);
      final opener = _container(tester).read(automationEditorOpenerProvider);

      // Lo stesso ProviderScope, un'app nuova: il navigatore di prima, con
      // l'editor sopra, se ne va.
      await tester.pumpWidget(app(2));
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsNothing);
      expect(
        identical(
          _container(tester).read(automationEditorOpenerProvider),
          opener,
        ),
        isTrue,
      );

      await tester.tap(_key('test.open'));
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsOneWidget);
      // E la guardia vale per questo: un secondo non si apre.
      expect(opener.isOpen, isTrue);
      expect(await opener.open(tester.element(_key('test.open'))), isNull);
      await tester.pumpAndSettle();
      expect(_key('auto.editor'), findsOneWidget);
    });
  });

  group('creare', () {
    testWidgets('da vuoto: l\'istruzione serve, il nome proposto vale, «Ogni '
        'sera» è 0 20 * * *, senza progetto niente projectPath; poi si '
        'illumina e arriva il toast', (tester) async {
      final closed = await _open(tester);

      expect(_shown(tester, 'auto.editor.eyebrow'), 'NUOVA AUTOMAZIONE');
      expect(_shown(tester, 'auto.editor.title'), 'Senza nome');
      // «Quando» c'è due volte: sopra i chip e nel riepilogo.
      for (final label in ['Cosa deve fare', 'Quando', 'Nome']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(find.text('Su quale progetto'), findsOneWidget);
      expect(find.text('Note (facoltative)'), findsOneWidget);
      // Creando l'interruttore non c'è.
      expect(_key('auto.editor.active'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Crea automazione'), findsOne);
      expect(_primary(tester).onPressed, isNull);
      expect(_shown(tester, 'auto.editor.reason'), 'Scrivi cosa deve fare');
      expect(_chosen(tester, SchedulePreset.manual), isTrue);

      await _type(tester, 'auto.editor.instruction', _instruction);
      final suggested = const AutomationDraft(
        instruction: _instruction,
      ).suggestedName;
      expect(suggested, isNotEmpty);
      expect(_shown(tester, 'auto.editor.title'), suggested);
      expect(_key('auto.editor.nameHint'), findsOneWidget);
      expect(_primary(tester).onPressed, isNotNull);

      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '20:00');
      // A due colonne la riga sotto il campo dice la prima: le tre le dice
      // il riepilogo accanto.
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima: oggi alle 20:00',
      );

      await _tapKey(tester, 'auto.editor.save');

      expect(closed.closed, isTrue);
      final saved = closed.saved!;
      expect(saved.cronSchedule, '0 20 * * *');
      expect(saved.name, suggested);
      expect(saved.config['prompt'], _instruction);
      expect(saved.config.containsKey('projectPath'), isFalse);
      expect(saved.service, ServiceProvider.custom);
      expect(saved.preferredMode, AutomationMode.hybrid);
      expect(saved.category, AutomationCategory.custom);
      expect(saved.isActive, isTrue);

      final container = _container(tester);
      expect(
        container
            .read(automationControllerProvider)
            .activeAutomations
            .map((a) => a.id),
        contains(saved.id),
      );
      expect(container.read(automationHighlightProvider), saved.id);
      expect(find.text('Creata · partirà oggi alle 20:00.'), findsOneWidget);
      expect(_toastAction('Esegui ora'), findsOne);
    });

    testWidgets('l\'esempio nei suggerimenti si dice esempio: «Per esempio:» '
        'davanti, nell\'istruzione e nel nome', (tester) async {
      await _open(tester);
      expect(
        _hintOf(tester, 'auto.editor.instruction'),
        'Per esempio: ogni mattina guarda i miei progetti e dimmi quali '
        'hanno test rossi',
      );
      expect(
        _hintOf(tester, 'auto.editor.name'),
        'Per esempio: Controllo mattutino',
      );

      // Il nome proposto dall'istruzione non è un esempio: è il nome che
      // userà, e resta com'è.
      await _type(tester, 'auto.editor.instruction', _instruction);
      expect(
        _hintOf(tester, 'auto.editor.name'),
        const AutomationDraft(instruction: _instruction).suggestedName,
      );
    });

    testWidgets('«Esegui ora» del toast la consegna all\'agente', (
      tester,
    ) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.save');

      await tester.tap(_toastAction('Esegui ora'));
      await tester.pumpAndSettle();

      expect(bench.queue.state.tasks, hasLength(1));
      expect(bench.queue.state.tasks.single.prompt, _instruction);
      // Il toast la nomina: è il nome proposto dall'istruzione.
      final name = const AutomationDraft(
        instruction: _instruction,
      ).suggestedName;
      expect(
        find.text('«$name» affidata all\'agente in background.'),
        findsOne,
      );
    });

    testWidgets('da un modello: il chip riempie istruzione, quando e nome', (
      tester,
    ) async {
      final closed = await _open(tester);
      final template = AutomationTemplates.runnable.first;

      await _tapKey(tester, 'auto.editor.template.${template.id}');

      expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);
      expect(_textOf(tester, 'auto.editor.name'), template.name);
      expect(_shown(tester, 'auto.editor.title'), template.name);
      final match = matchPreset(template.cronSchedule);
      expect(_chosen(tester, match.preset), isTrue);

      await _tapKey(tester, 'auto.editor.save');
      final saved = closed.saved!;
      expect(saved.name, template.name);
      expect(saved.config['prompt'], template.prompt);
      expect(saved.category, template.category);
      expect(saved.cronSchedule, template.cronSchedule);
    });

    testWidgets('un modello non riscrive quello che hai scritto senza '
        'chiedere', (tester) async {
      await _open(tester);
      final template = AutomationTemplates.runnable.last;
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');

      await _tapKey(tester, 'auto.editor.template.${template.id}');
      expect(find.text('Sostituire quello che hai scritto?'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.replace.keep');
      expect(_textOf(tester, 'auto.editor.instruction'), 'la mia istruzione');

      await _tapKey(tester, 'auto.editor.template.${template.id}');
      await _tapKey(tester, 'auto.editor.replace.confirm');
      expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);

      // Riempito da un modello e non toccato: un altro modello lo riscrive
      // senza chiedere, non c'è niente di tuo da perdere.
      final other = AutomationTemplates.runnable.first;
      await _tapKey(tester, 'auto.editor.template.${other.id}');
      expect(find.text('Sostituire quello che hai scritto?'), findsNothing);
      expect(_textOf(tester, 'auto.editor.instruction'), other.prompt);
    });

    testWidgets(
      'scelto un modello, il fuoco va in fondo a «Cosa deve fare» e si '
      'sente cosa ha compilato; Maiusc+Tab torna ai modelli',
      (tester) async {
        // Prima il fuoco restava sul modello e non si sentiva niente: la
        // regione viva del piede si svuotava e basta.
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final template = AutomationTemplates.runnable.firstWhere(
          (t) => t.id == 'tmpl_disk_watch',
        );
        // Dalla tastiera: Maiusc+Tab da «Cosa deve fare» fino al modello,
        // poi Invio.
        final keys = _templateKeys();
        await _tabs(
          tester,
          keys.length - keys.indexOf('template.${template.id}'),
          back: true,
        );
        expect(_focusedKey(), 'template.${template.id}');
        tester.takeAnnouncements();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);
        expect(_focusedKey(), 'instruction');
        expect(
          _selectionOf(tester, 'auto.editor.instruction'),
          TextSelection.collapsed(offset: template.prompt!.length),
        );
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'Compilata dal modello «Guardia dello spazio su disco». Partirà '
            'oggi alle 20:00.',
          ),
        ]);
        // Il piede non aggiunge niente dopo: su Linux il suo annuncio
        // aspetterebbe 700 ms.
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);

        expect(await _tabs(tester, 1, back: true), [_templateKeys().last]);
        semantics.dispose();
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
    );

    testWidgets(
      'dopo «Sostituisci» lo stesso: il fuoco in fondo all\'istruzione e un '
      'annuncio solo; «Tieni il mio» non cambia niente e non dice niente',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final template = AutomationTemplates.runnable.first;
        await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
        // Dalla tastiera: Maiusc+Tab fino al primo modello, poi Invio.
        await _tabs(tester, _templateKeys().length, back: true);
        expect(_focusedKey(), 'template.${template.id}');

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Sostituire quello che hai scritto?'), findsOneWidget);
        tester.takeAnnouncements();
        await _tapKey(tester, 'auto.editor.replace.keep');
        // Tenuto il modulo: niente cambia, il fuoco torna al modello.
        expect(_textOf(tester, 'auto.editor.instruction'), 'la mia istruzione');
        expect(_focusedKey(), 'template.${template.id}');
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        tester.takeAnnouncements();
        await _tapKey(tester, 'auto.editor.replace.confirm');

        expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);
        expect(_focusedKey(), 'instruction');
        expect(
          _selectionOf(tester, 'auto.editor.instruction'),
          TextSelection.collapsed(offset: template.prompt!.length),
        );
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'Compilata dal modello «${template.name}». Partirà oggi alle '
            '08:00.',
          ),
        ]);
        semantics.dispose();
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
    );

    testWidgets('«Sostituire…» dà il nome alla sua rotta: la domanda e il '
        'perché', (tester) async {
      // Il Dialog nudo non nomina la rotta: su Linux, dove ATK non ha il
      // ruolo del dialogo, Orca entrava in una finestra senza nome.
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      final template = AutomationTemplates.runnable.last;
      await _tapKey(tester, 'auto.editor.template.${template.id}');

      expect(
        tester.getSemantics(_key('auto.editor.replace')),
        isSemantics(
          label: _replaceQuestion(template),
          scopesRoute: true,
          namesRoute: true,
        ),
      );
      await _tapKey(tester, 'auto.editor.replace.keep');
      semantics.dispose();
    });

    testWidgets('su Linux «Sostituire…» si annuncia una volta, aprendosi', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      await tester.pump(const Duration(seconds: 1));
      tester.takeAnnouncements();
      final template = AutomationTemplates.runnable.last;

      await _tapKey(tester, 'auto.editor.template.${template.id}');
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(_replaceQuestion(template)),
      ]);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeAnnouncements(), isEmpty);
      await _tapKey(tester, 'auto.editor.replace.keep');
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'dove il lettore di schermo legge la rotta da sé, «Sostituire…» non '
      'si annuncia',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
        tester.takeAnnouncements();
        final template = AutomationTemplates.runnable.last;

        await _tapKey(tester, 'auto.editor.template.${template.id}');
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);
        await _tapKey(tester, 'auto.editor.replace.keep');
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('un modello non tocca le note: scritte da sole non fanno '
        'chiedere, e restano', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.notes', 'per il martedì');
      final template = AutomationTemplates.runnable.first;

      await _tapKey(tester, 'auto.editor.template.${template.id}');

      // Le note non sono fra quello che il modello riscrive: niente da
      // perdere, niente da chiedere.
      expect(find.text('Sostituire quello che hai scritto?'), findsNothing);
      expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);
      expect(_textOf(tester, 'auto.editor.notes'), 'per il martedì');
    });

    testWidgets('«Sostituisci» riscrive cosa deve fare, quando e il nome: le '
        'note restano tue, e la domanda non le promette', (tester) async {
      await _open(tester);
      final template = AutomationTemplates.runnable.last;
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      await _type(tester, 'auto.editor.notes', 'appunto mio');

      await _tapKey(tester, 'auto.editor.template.${template.id}');
      expect(find.text(_replaceBody(template)), findsOneWidget);
      expect(find.textContaining('le note'), findsNothing);
      expect(find.textContaining('«Note'), findsNothing);
      await _tapKey(tester, 'auto.editor.replace.confirm');

      expect(_textOf(tester, 'auto.editor.instruction'), template.prompt);
      expect(_textOf(tester, 'auto.editor.notes'), 'appunto mio');
    });

    testWidgets('«Sostituisci» ha le parole bianche, almeno a 4,5:1 sul suo '
        'fondo: il rosso sta sul bordo; il fuoco parte da «Tieni il mio»', (
      tester,
    ) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      final template = AutomationTemplates.runnable.first;
      await _tapKey(tester, 'auto.editor.template.${template.id}');

      final confirm = _key('auto.editor.replace.confirm');
      final ink = tester
          .widget<RichText>(
            find.descendant(of: confirm, matching: find.byType(RichText)),
          )
          .text
          .style!
          .color!;
      expect((ink.r, ink.g, ink.b), (1.0, 1.0, 1.0));
      // Il fondo del pulsante, se ne ha uno; senza, la notte del dialogo.
      // Prima era il rosso pieno: bianco su #EF4444, 3,76:1.
      final style = tester.widget<ButtonStyleButton>(confirm).style!;
      final fill = style.backgroundColor?.resolve(const {});
      final ground = fill == null || fill.a == 0
          ? HudTheme.background
          : Color.alphaBlend(fill, HudTheme.background);
      expect(
        contrastRatio(Color.alphaBlend(ink, ground), ground),
        greaterThanOrEqualTo(4.5),
      );
      expect(style.side?.resolve(const {})?.color, HudTheme.danger);
      expect(
        tester.widget<TextButton>(_key('auto.editor.replace.keep')).autofocus,
        isTrue,
      );
      await _tapKey(tester, 'auto.editor.replace.keep');
    });

    testWidgets('«Tieni il mio» e «Sostituisci» sono i pulsanti delle domande '
        'dell\'area, gli stessi di «Eliminare …?» nella lista', (tester) async {
      // Prima «Tieni il mio» era una pillola accanto al bordo squadrato di
      // «Sostituisci», e il velo rosso era al 12 % fisso: in «Eliminare
      // …?» all'8 % sotto il puntatore.
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      final template = AutomationTemplates.runnable.first;
      await _tapKey(tester, 'auto.editor.template.${template.id}');

      ButtonStyle styleOf(String key) =>
          tester.widget<ButtonStyleButton>(_key(key)).style!;
      _expectSameButton(
        styleOf('auto.editor.replace.keep'),
        AutomationInk.dismiss(),
      );
      _expectSameButton(
        styleOf('auto.editor.replace.confirm'),
        AutomationInk.destructive(),
      );
      await _tapKey(tester, 'auto.editor.replace.keep');
    });

    testWidgets('col movimento ridotto «Sostituire…» compare senza '
        'dissolvenza', (tester) async {
      await _open(tester, reduceMotion: true);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      final template = AutomationTemplates.runnable.first;
      await tester.tap(_key('auto.editor.template.${template.id}'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final fades = tester.widgetList<FadeTransition>(
        find.ancestor(
          of: find.text('Sostituire quello che hai scritto?'),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fades, isNotEmpty);
      for (final fade in fades) {
        expect(fade.opacity.value, 1);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('precompilato dalla chat: istruzione, quando e nome', (
      tester,
    ) async {
      await _open(
        tester,
        prefill: const AutomationDraft(
          name: 'Backup del lunedì',
          instruction: 'fai il backup dei progetti',
          schedule: 'ogni lunedì alle 9:30',
        ),
      );

      expect(_textOf(tester, 'auto.editor.name'), 'Backup del lunedì');
      expect(
        _textOf(tester, 'auto.editor.instruction'),
        'fai il backup dei progetti',
      );
      expect(_chosen(tester, SchedulePreset.monday), isTrue);
      expect(_textOf(tester, 'auto.editor.schedule.time'), '09:30');
      // Già compilato: i modelli non si offrono più.
      expect(_key('auto.editor.templates'), findsNothing);
      expect(_shown(tester, 'auto.editor.eyebrow'), 'NUOVA AUTOMAZIONE');
    });
  });

  group('modificare', () {
    testWidgets('mostra quello che è salvato, con il chip giusto', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);

      expect(_shown(tester, 'auto.editor.eyebrow'), 'MODIFICA AUTOMAZIONE');
      expect(_shown(tester, 'auto.editor.title'), 'Controllo mattutino');
      expect(_textOf(tester, 'auto.editor.name'), 'Controllo mattutino');
      expect(_textOf(tester, 'auto.editor.instruction'), a.config['prompt']);
      expect(_chosen(tester, SchedulePreset.morning), isTrue);
      expect(_textOf(tester, 'auto.editor.schedule.time'), '08:00');
      expect(find.widgetWithText(FilledButton, 'Salva'), findsOneWidget);
      expect(_key('auto.editor.active'), findsOneWidget);
      expect(_key('auto.editor.templates'), findsNothing);
    });

    testWidgets('un cron che non è un chip apre «Altro…» e lo dice in '
        'parole', (tester) async {
      final a = automation('a1', cron: '30 7 * * 1-5');
      await bench.seed([a]);
      await _open(tester, original: a);

      expect(_chosen(tester, SchedulePreset.custom), isTrue);
      expect(_textOf(tester, 'auto.editor.schedule.text'), '30 7 * * 1-5');
      expect(
        _shown(tester, 'auto.editor.schedule.meaning'),
        'Capito: dal lunedì al venerdì alle 07:30.',
      );
      expect(
        _shown(tester, 'auto.editor.summary.when'),
        'Dal lunedì al venerdì alle 07:30',
      );
    });

    testWidgets('un cron che non sa dire in parole: «Su misura» e le date, '
        'mai il cron nudo', (tester) async {
      final a = automation('a1', cron: '0 9 1-7 * *');
      await bench.seed([a]);
      await _open(tester, original: a);

      expect(_shown(tester, 'auto.editor.summary.when'), 'Su misura');
      // Le date le dicono la riga sotto il campo (la prima) e il
      // riepilogo (le prime tre).
      expect(find.textContaining('Prossima:'), findsOneWidget);
      expect(_key('auto.editor.summary.next.2'), findsOneWidget);
      expect(find.textContaining('con la pianificazione'), findsNothing);
    });

    testWidgets('svuotare l\'istruzione avvisa, e «Salva» la salva così', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);

      await _type(tester, 'auto.editor.instruction', '');

      expect(
        _shown(tester, 'auto.editor.instructionWarning'),
        'Senza istruzione non parte più.',
      );
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Senza istruzione non parte più.',
      );
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: manca l\'istruzione.',
      );
      expect(_primary(tester).onPressed, isNotNull);

      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.config.containsKey('prompt'), isFalse);
      expect(find.text('Modifiche salvate.'), findsOneWidget);
    });

    testWidgets('svuotata l\'istruzione, il suggerimento si dice esempio: '
        'non si legge come un\'istruzione salvata', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);

      await _type(tester, 'auto.editor.instruction', '');
      expect(
        _hintOf(tester, 'auto.editor.instruction'),
        startsWith('Per esempio:'),
      );
    });

    testWidgets('l\'avviso dice il tono col glifo, sotto il campo e nel '
        'piede: le parole restano bianche', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);

      await _type(tester, 'auto.editor.instruction', '');

      _expectWhiteWords(tester, 'auto.editor.instructionWarning');
      _expectWhiteWords(tester, 'auto.editor.reason');
      // L'ambra resta, sui triangoli accanto alle due frasi.
      for (final key in [
        'auto.editor.instructionWarning',
        'auto.editor.reason',
      ]) {
        final row = find
            .ancestor(of: _key(key), matching: find.byType(Row))
            .first;
        final glyph = tester.widget<Icon>(
          find.descendant(of: row, matching: find.byType(Icon)),
        );
        expect(glyph.icon, AppIcons.triangleAlert, reason: key);
        expect(glyph.color, HudTheme.amber, reason: key);
      }
    });

    testWidgets('«Salva» aggiorna l\'automazione e tiene i contatori', (
      tester,
    ) async {
      final a = automation(
        'a1',
      ).copyWith(executionCount: 3, successCount: 2, failureCount: 1);
      await bench.seed([a]);
      final closed = await _open(tester, original: a);

      await _type(tester, 'auto.editor.name', 'Giro del mattino');
      await _tapKey(tester, 'auto.editor.schedule.hourly');
      await _tapKey(tester, 'auto.editor.save');

      final saved = closed.saved!;
      expect(saved.id, 'a1');
      expect(saved.name, 'Giro del mattino');
      expect(saved.cronSchedule, '0 * * * *');
      final stored = _container(tester)
          .read(automationControllerProvider)
          .activeAutomations
          .singleWhere((x) => x.id == 'a1');
      expect(stored.name, 'Giro del mattino');
      expect(stored.executionCount, 3);
      expect(stored.successCount, 2);
      expect(_container(tester).read(automationHighlightProvider), 'a1');
    });

    testWidgets('«Attiva» spenta la salva in pausa', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);

      await _tapKey(tester, 'auto.editor.active');
      // La frase della pausa è quella delle righe (`automationRunState`):
      // non parte da sola, ma «Esegui ora» la fa partire lo stesso.
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa: non parte da sola finché non la riattivi.',
      );
      // Sotto l'interruttore: prima «non parte finché non la riattivi», e
      // «Esegui ora» la faceva partire.
      expect(
        find.text(
          'In pausa: non parte da sola; «Esegui ora» funziona lo '
          'stesso.',
        ),
        findsOneWidget,
      );
      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.isActive, isFalse);
      expect(closed.saved!.status, AutomationStatus.paused);
    });

    testWidgets('duplicare crea una copia «(copia)», senza storico', (
      tester,
    ) async {
      final a = automation('a1').copyWith(executionCount: 4, successCount: 4);
      await bench.seed([a]);
      final closed = await _open(tester, original: a, duplicate: true);

      expect(_shown(tester, 'auto.editor.eyebrow'), 'NUOVA AUTOMAZIONE');
      expect(
        _textOf(tester, 'auto.editor.name'),
        'Controllo mattutino (copia)',
      );
      expect(_key('auto.editor.active'), findsNothing);
      await _tapKey(tester, 'auto.editor.save');

      final copy = closed.saved!;
      expect(copy.id, isNot('a1'));
      expect(copy.name, 'Controllo mattutino (copia)');
      expect(copy.executionCount, 0);
      expect(copy.config['prompt'], a.config['prompt']);
      expect(copy.cronSchedule, a.cronSchedule);
      expect(
        _container(tester).read(automationControllerProvider).activeAutomations,
        hasLength(2),
      );
    });

    testWidgets('un salvataggio che non riesce lascia aperto e dice perché', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);
      // Eliminata da un'altra parte mentre la modificavi.
      await bench.db.delete('automations');

      await _type(tester, 'auto.editor.name', 'Nuovo nome');
      await _tapKey(tester, 'auto.editor.save');

      expect(closed.closed, isFalse);
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Non sono riuscito a salvare: l\'automazione non c\'è più.',
      );
      expect(_textOf(tester, 'auto.editor.name'), 'Nuovo nome');
    });

    testWidgets('un errore del database si dice in italiano, e uguale anche '
        'la seconda volta', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await bench.db.execute('DROP TABLE automations');

      // Le parole della traduzione delle automazioni, le stesse della lista
      // e dello storico: l'editor non ne ha più una sua.
      const reason =
          'Non sono riuscito a salvare: il database delle automazioni ha '
          'dato un errore.';
      await _tapKey(tester, 'auto.editor.save');
      expect(_shown(tester, 'auto.editor.reason'), reason);
      // Riprovando, lo stesso guasto dice lo stesso motivo: non «motivo
      // sconosciuto» perché l'errore è uguale a quello di prima.
      await _tapKey(tester, 'auto.editor.save');
      expect(_shown(tester, 'auto.editor.reason'), reason);
      expect(closed.closed, isFalse);
      expect(_textOf(tester, 'auto.editor.instruction'), _instruction);
    });

    testWidgets('modificando, un rifiuto con le parole di uno di prima dice '
        'il motivo, non che l\'automazione non c\'è più', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);
      await bench.db.execute('DROP TABLE automations');
      // Un interruttore della lista rifiutato prima per lo stesso guasto: il
      // suo errore resta nel controller, con le stesse parole. Prima
      // l'editor confrontava le parole, e la sua modifica rifiutata passava
      // per una che non aveva trovato la riga.
      final toggled = _container(
        tester,
      ).read(automationControllerProvider.notifier).toggleAutomation('a1');
      await tester.pumpAndSettle();
      expect(await toggled, isFalse);

      await _type(tester, 'auto.editor.name', 'Nuovo nome');
      await _tapKey(tester, 'auto.editor.save');

      expect(closed.closed, isFalse);
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Non sono riuscito a salvare: il database delle automazioni ha dato '
        'un errore.',
      );
    });
  });

  group('Quando', () {
    testWidgets('«Altro…» che non capisce: l\'errore, tre frasi da '
        'toccare, e una lo sistema', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');

      expect(
        _shown(tester, 'auto.editor.schedule.customError'),
        'Non capisco «quando mi va».',
      );
      for (var i = 0; i < kSchedulePhrases.length; i++) {
        expect(_key('auto.editor.schedule.phrase.$i'), findsOneWidget);
      }
      expect(_primary(tester).onPressed, isNull);
      // Il testo scritto lo ripete solo la riga sotto il campo: il piede
      // dice il rimedio, «Stato» il fatto.
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
      );
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: la pianificazione non si capisce.',
      );

      await _tapKey(tester, 'auto.editor.schedule.phrase.2');

      expect(_textOf(tester, 'auto.editor.schedule.text'), 'ogni 2 ore');
      expect(
        _shown(tester, 'auto.editor.schedule.meaning'),
        'Capito: ogni 2 ore.',
      );
      expect(_key('auto.editor.schedule.customError'), findsNothing);
      expect(_primary(tester).onPressed, isNotNull);
      expect(_shown(tester, 'auto.editor.summary.when'), 'Ogni 2 ore');
    });

    testWidgets('l\'ora: «7.30» diventa 07:30, «25» non è un\'ora', (
      tester,
    ) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '08:00');

      await _type(tester, 'auto.editor.schedule.time', '25');
      expect(
        _shown(tester, 'auto.editor.schedule.timeError'),
        'Scrivi l\'ora come 08:00 o 8:30',
      );
      expect(_primary(tester).onPressed, isNull);
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Scrivi l\'ora come 08:00 o 8:30',
      );

      await _type(tester, 'auto.editor.schedule.time', '7.30');
      // Uscendo dal campo l'ora si scrive per intero.
      await _tapKey(tester, 'auto.editor.name');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '07:30');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima: tra 30 min',
      );

      // Ogni scelta tiene la sua ora.
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '20:00');
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '07:30');

      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.cronSchedule, '30 7 * * *');
    });

    testWidgets('«Ogni lunedì» parte alle 09:00 di base', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.monday');
      expect(_textOf(tester, 'auto.editor.schedule.time'), '09:00');
      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.cronSchedule, '0 9 * * 1');
    });

    testWidgets('«Altro…» non dice «Capito» per quello che non legge: '
        '«ogni giorno lavorativo alle 9» non si capisce, e non si crea', (
      tester,
    ) async {
      // Prima diventava «Capito: ogni giorno alle 09:00.», e partiva anche il
      // sabato e la domenica.
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(
        tester,
        'auto.editor.schedule.text',
        'ogni giorno lavorativo alle 9',
      );

      expect(
        _shown(tester, 'auto.editor.schedule.customError'),
        'Non capisco «ogni giorno lavorativo alle 9».',
      );
      expect(_key('auto.editor.schedule.meaning'), findsNothing);
      for (var i = 0; i < kSchedulePhrases.length; i++) {
        expect(_key('auto.editor.schedule.phrase.$i'), findsOneWidget);
      }
      expect(_primary(tester).onPressed, isNull);
    });

    testWidgets('un cron con un campo di venti cifre: «Non capisco», e Esc '
        'chiede ancora prima di buttare la bozza', (tester) async {
      // Prima isValidCron lanciava FormatException in build: il modulo
      // diventava un ErrorWidget, e Esc chiudeva senza chiedere.
      const text = '0 99999999999999999999 * * *';
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', text);

      expect(tester.takeException(), isNull);
      expect(
        _shown(tester, 'auto.editor.schedule.customError'),
        'Non capisco «$text».',
      );
      expect(_primary(tester).onPressed, isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      expect(closed.closed, isFalse);
    });

    testWidgets('«Ogni sera» alle 7 non diventa in silenzio un lavoro del '
        'mattino: l\'errore sul campo, e non si salva', (tester) async {
      // Prima salvava «0 7 * * *» senza dire niente, e riaperta era «Ogni
      // mattina».
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      await _type(tester, 'auto.editor.schedule.time', '7');

      expect(
        _shown(tester, 'auto.editor.schedule.timeError'),
        'Per «Ogni sera» scegli un\'ora dalle 12:00 in poi',
      );
      expect(_primary(tester).onPressed, isNull);
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Per «Ogni sera» scegli un\'ora dalle 12:00 in poi',
      );
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: l\'ora non è di sera.',
      );

      await _type(tester, 'auto.editor.schedule.time', '19');
      expect(_key('auto.editor.schedule.timeError'), findsNothing);
      expect(_primary(tester).onPressed, isNotNull);

      await _tapKey(tester, 'auto.editor.schedule.morning');
      await _type(tester, 'auto.editor.schedule.time', '13:00');
      expect(
        _shown(tester, 'auto.editor.schedule.timeError'),
        'Per «Ogni mattina» scegli un\'ora prima delle 12:00',
      );
      expect(_primary(tester).onPressed, isNull);
    });

    testWidgets('riaperta, «0 7 * * *» è «Ogni mattina» alle 07:00, senza '
        'errore', (tester) async {
      final a = automation('a1', cron: '0 7 * * *');
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(_chosen(tester, SchedulePreset.morning), isTrue);
      expect(_textOf(tester, 'auto.editor.schedule.time'), '07:00');
      expect(_key('auto.editor.schedule.timeError'), findsNothing);
      expect(_primary(tester).onPressed, isNotNull);
    });
  });

  group('Riepilogo', () {
    testWidgets('pianificata: cosa farà, quando, dove, e quando partirà', (
      tester,
    ) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.morning');

      expect(_shown(tester, 'auto.editor.summary.what'), '«$_instruction»');
      expect(
        _shown(tester, 'auto.editor.summary.when'),
        'Ogni giorno alle 08:00',
      );
      // Le prossime tre una per riga, non una frase che va a capo.
      expect(
        [
          for (var i = 0; i < 3; i++)
            _shown(tester, 'auto.editor.summary.next.$i'),
        ],
        ['oggi alle 08:00', 'domani alle 08:00', 'gio alle 08:00'],
      );
      expect(_shown(tester, 'auto.editor.summary.where'), 'Nella sandbox');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Partirà oggi alle 08:00.',
      );
      expect(
        _shown(tester, 'auto.editor.summary.limits'),
        'Solo con BrainiacPlus aperto · una alla volta sulla GPU · il '
        'risultato lo trovi negli agenti in background.',
      );
    });

    testWidgets('a voce i limiti hanno la virgola dove si vede il «·», come '
        'le altre parole dell\'area', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      expect(
        tester.getSemantics(_key('auto.editor.summary.limits')).label,
        'Solo con BrainiacPlus aperto, una alla volta sulla GPU, il '
        'risultato lo trovi negli agenti in background.',
      );
      handle.dispose();
    });

    testWidgets('a mano: «Solo a mano: la avvii tu.»', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Solo a mano: la avvii tu.',
      );
      expect(_shown(tester, 'auto.editor.summary.when'), 'Solo a mano');
    });

    testWidgets('ferma per l\'autonomia «Solo su richiesta»', (tester) async {
      await _open(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Ferma: l\'autonomia è «Solo su richiesta».',
      );
    });

    testWidgets('un\'ora che non si legge e nessuna istruzione: «Stato» le '
        'dice tutte e due', (tester) async {
      await _open(tester);
      await _tapKey(tester, 'auto.editor.schedule.morning');
      await _type(tester, 'auto.editor.schedule.time', '25');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: manca l\'istruzione e l\'ora non si legge.',
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: l\'ora non si legge.',
      );
    });

    testWidgets('creando, il modulo ancora vuoto non è un difetto: la penna '
        'della bozza, niente triangolo ambra', (tester) async {
      await _open(tester);
      expect(
        find.descendant(
          of: _key('auto.editor.summary'),
          matching: find.byIcon(AppIcons.triangleAlert),
        ),
        findsNothing,
      );
      expect(_key('auto.editor.summary.tile.draft'), findsOneWidget);
      // «L'istruzione», la parola della riga sotto il campo e dello «Stato»
      // modificando: prima «Manca cosa deve fare.» accanto a «manca
      // l'istruzione».
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Manca l\'istruzione.',
      );
      // «Cosa farà» senza istruzione: un trattino quieto, non una frase.
      expect(_shown(tester, 'auto.editor.summary.what'), '—');
      expect(
        tester.widget<Text>(_key('auto.editor.summary.what')).style!.color,
        AutomationInk.faint,
      );
    });

    testWidgets('modificando, svuotare l\'istruzione è un difetto: il '
        'triangolo ambra, e il riepilogo non elenca partenze che non ci '
        'saranno', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(_key('auto.editor.summary.next.0'), findsOneWidget);

      await _type(tester, 'auto.editor.instruction', '');
      expect(_key('auto.editor.summary.tile.defect'), findsOneWidget);
      expect(_key('auto.editor.summary.next.0'), findsNothing);
      // «Quando» resta in parole: è la pianificazione, non una promessa.
      expect(
        _shown(tester, 'auto.editor.summary.when'),
        'Ogni giorno alle 08:00',
      );
      expect(_shown(tester, 'auto.editor.summary.what'), '—');
      // La riga sotto il campo dice da quando partirebbe, con una
      // proposizione come le altre: prima «appena scrivi cosa deve fare» e
      // «riaccese le pianificazioni», due forme diverse.
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima, appena scrivi l\'istruzione: oggi alle 08:00',
      );
    });

    testWidgets('con «Attiva» spenta la riga sotto «Quando» dice «quando la '
        'riattivi», e il riepilogo non elenca partenze', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);

      await _tapKey(tester, 'auto.editor.active');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith('Prossima, quando la riattivi:'),
      );
      expect(_key('auto.editor.summary.next.0'), findsNothing);
    });

    testWidgets('un\'attività del telefono che il PC non ha confermato: lo '
        'stato e la riga sotto «Quando» dicono anche la conferma', (
      tester,
    ) async {
      final a = automation(
        'p1',
        active: false,
      ).copyWith(tags: [phoneOriginTag('7f3a9c1e')]);
      await bench.seed([a]);
      await _open(tester, original: a);

      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà finché non la confermi.',
      );
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith('Prossima, quando la riattivi e la confermi:'),
      );
    });

    testWidgets('in pausa e senza istruzione: «Attiva» non promette «Esegui '
        'ora», e la riga sotto «Quando» dice tutte e due le cose che la '
        'farebbero partire', (tester) async {
      // Prima «Attiva» diceva che «Esegui ora» funziona lo stesso, con
      // «Esegui ora» spento, e «Quando» prometteva una partenza «quando la
      // riattivi» che, riattivata, non ci sarebbe stata.
      final a = automation('a1', prompt: '', active: false);
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(
        find.descendant(
          of: _key('auto.editor.active'),
          matching: find.text('In pausa, e senza istruzione non parte.'),
        ),
        findsOneWidget,
      );
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith('Prossima, quando scrivi l\'istruzione e la riattivi:'),
      );

      // Scritta l'istruzione, resta la pausa: le parole di prima.
      await _type(tester, 'auto.editor.instruction', _instruction);
      expect(
        find.descendant(
          of: _key('auto.editor.active'),
          matching: find.text(
            'In pausa: non parte da sola; «Esegui ora» funziona lo stesso.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith('Prossima, quando la riattivi:'),
      );
    });

    testWidgets('in pausa e «Solo a mano»: «Attiva» dice «la avvii solo tu» '
        'come «Stato», non «non parte da sola»', (tester) async {
      // «Non parte da sola» lo dice solo una pianificata con la sua
      // istruzione, l'unica che la ripresa farebbe partire: una a mano la
      // avvii tu prima e dopo. «Stato» qui accanto, la riga della lista e il
      // toast della pausa lo dicono con le stesse parole; prima «Attiva»
      // diceva l'altra cosa, nello stesso editor.
      final a = automation('a1', cron: null, active: false);
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa: la avvii solo tu, con «Esegui ora».',
      );
      // Le due copie con lo stesso spazio che non va a capo: nella colonna
      // di «Stato» la frase andava a capo fra «Esegui» e «ora».
      expect(
        tester.widget<Text>(_key('auto.editor.summary.state')).data,
        'In pausa: la avvii solo tu, con «Esegui\u00a0ora».',
      );
      expect(
        find.descendant(
          of: _key('auto.editor.active'),
          matching: find.text(
            'In pausa: la avvii solo tu, con «Esegui\u00a0ora».',
          ),
        ),
        findsOneWidget,
      );

      // Con una pianificazione torna la frase della pausa di una
      // pianificata.
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(
        find.descendant(
          of: _key('auto.editor.active'),
          matching: find.text(
            'In pausa: non parte da sola; «Esegui ora» funziona lo stesso.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('in pausa, «Altro…» che non capisce: «Stato» dice la pausa e '
        'poi il fatto, senza il testo scritto', (tester) async {
      // In pausa «Stato» dice anche quello che riattivarla non sistemerebbe,
      // con le frasi delle righe; la lista cita la frase che non capisce,
      // perché lì nient'altro la mostra. Qui, come senza pausa, la mostra il
      // campo e la ripete la riga sotto: prima «Stato» la citava una terza
      // volta («non capisco la pianificazione «quando mi va»»).
      final a = automation('a1', active: false);
      await bench.seed([a]);
      await _open(tester, original: a);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      expect(
        _shown(tester, 'auto.editor.schedule.customError'),
        'Non capisco «quando mi va».',
      );
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà: la pianificazione non si capisce.',
      );
    });

    testWidgets('in pausa, un\'ora che non si legge o «Altro…» vuoto: «Stato» '
        'dice prima la pausa, col suo glifo, come per «Altro…» che non '
        'capisce', (tester) async {
      // Prima questi due dicevano solo il fatto («Non partirà: l'ora non si
      // legge.»), col triangolo ambra, accanto ad «Attiva» che diceva la
      // pausa: la sola strada di «Stato» che saltava la pausa.
      final a = automation('a1', active: false);
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(_key('auto.editor.summary.tile.paused'), findsOneWidget);

      await _type(tester, 'auto.editor.schedule.time', '25');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà: l\'ora non si legge.',
      );
      expect(_key('auto.editor.summary.tile.paused'), findsOneWidget);
      expect(_key('auto.editor.summary.tile.defect'), findsNothing);

      // Riaccesa, resta il fatto da solo, col triangolo: la pausa conta
      // quella del modulo, non quella salvata.
      await _tapKey(tester, 'auto.editor.active');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: l\'ora non si legge.',
      );
      expect(_key('auto.editor.summary.tile.defect'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.active');

      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', '');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà: manca quando deve partire.',
      );
      expect(_key('auto.editor.summary.tile.paused'), findsOneWidget);
    });

    testWidgets('in pausa e senza istruzione, con un\'ora che non si legge: '
        'la pausa e poi tutti e due i fatti', (tester) async {
      final a = automation('a1', prompt: '', active: false);
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà: manca l\'istruzione.',
      );

      await _type(tester, 'auto.editor.schedule.time', '25');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'In pausa, e non partirà: manca l\'istruzione e l\'ora non si legge.',
      );
      expect(_key('auto.editor.summary.tile.paused'), findsOneWidget);
    });

    testWidgets('creando senza istruzione con l\'autonomia «Solo su '
        'richiesta»: la riga dice l\'istruzione e l\'autonomia', (
      tester,
    ) async {
      // Prima diceva solo l'istruzione e, scritta quella, passava
      // all'autonomia: quello che la farebbe partire erano tutte e due.
      await _open(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
      );
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith(
          'Prossima, quando scrivi l\'istruzione e l\'autonomia è da '
          '«Assistito» in su:',
        ),
      );
    });

    testWidgets('in pausa con l\'autonomia «Solo su richiesta»: «quando la '
        'riattivi e l\'autonomia è da «Assistito» in su»; con l\'istruzione '
        'che manca, tre cose, con le virgole', (tester) async {
      const gate = AutomationGate(
        featureEnabled: true,
        autonomyAllows: false,
        switchOn: true,
      );
      final a = automation('a1', active: false);
      await bench.seed([a]);
      await _open(tester, original: a, gate: gate);
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith(
          'Prossima, quando la riattivi e l\'autonomia è da «Assistito» in '
          'su:',
        ),
      );

      await _type(tester, 'auto.editor.instruction', '');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        startsWith(
          'Prossima, quando scrivi l\'istruzione, la riattivi e l\'autonomia '
          'è da «Assistito» in su:',
        ),
      );
    });

    // «Stato» e la riga sotto «Quando» dicono la stessa cosa: prima «Stato»
    // prometteva che bastasse riattivarla («finché non la riattivi»), e la
    // riga accanto elencava anche il blocco che la terrebbe ferma.
    for (final (why, gate, lead) in const [
      (
        'l\'autonomia «Solo su richiesta»',
        AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
        'Prossima, quando la riattivi e l\'autonomia è da «Assistito» in su:',
      ),
      (
        'le pianificazioni spente',
        AutomationGate(
          featureEnabled: true,
          autonomyAllows: true,
          switchOn: false,
        ),
        'Prossima, quando la riattivi e riaccendi le pianificazioni:',
      ),
    ]) {
      testWidgets('in pausa con $why: «Stato» non promette che basti '
          'riattivarla', (tester) async {
        final a = automation('a1', active: false);
        await bench.seed([a]);
        await _open(tester, original: a, gate: gate);
        expect(
          _shown(tester, 'auto.editor.summary.state'),
          'In pausa: non parte da sola.',
        );
        expect(_key('auto.editor.summary.tile.paused'), findsOneWidget);
        expect(_shown(tester, 'auto.editor.schedule.next'), startsWith(lead));
      });
    }

    testWidgets('ferma per l\'autonomia o per le pianificazioni spente: la '
        'riga sotto «Quando» dice cosa la farebbe partire', (tester) async {
      await _open(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.morning');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima, quando l\'autonomia è da «Assistito» in su: oggi alle '
        '08:00',
      );
      expect(_key('auto.editor.summary.next.0'), findsNothing);
    });

    testWidgets('con le pianificazioni spente: «quando riaccendi le '
        'pianificazioni»', (tester) async {
      await _open(
        tester,
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: true,
          switchOn: false,
        ),
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima, quando riaccendi le pianificazioni: oggi alle 20:00',
      );
    });

    testWidgets('con l\'area spenta: «quando riaccendi l\'area '
        'automazioni»', (tester) async {
      // Con l'area spenta l'editor non si apre; se succedesse, la riga
      // direbbe lo stesso il vero, con la forma delle altre.
      await _open(
        tester,
        gate: const AutomationGate(
          featureEnabled: false,
          autonomyAllows: true,
          switchOn: true,
        ),
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossima, quando riaccendi l\'area automazioni: oggi alle 20:00',
      );
    });

    testWidgets('a una colonna la riga sotto «Quando» dice le tre partenze, '
        'con il motivo davanti quando non partirà', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a, size: const Size(560, 900));
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossime: oggi alle 08:00 · domani alle 08:00 · gio alle 08:00',
      );

      await _type(tester, 'auto.editor.instruction', '');
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossime, appena scrivi l\'istruzione: oggi alle 08:00 · domani '
        'alle 08:00 · gio alle 08:00',
      );
    });

    testWidgets('a voce la riga sotto «Quando» ha la virgola dove si vede il '
        '«·», come le altre parole dell\'area', (tester) async {
      // Prima, stretto, si sentiva «Prossime: oggi alle 08:00 · domani alle
      // 08:00 · gio alle 08:00»: il «·» detto «punto», o niente.
      final handle = tester.ensureSemantics();
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a, size: const Size(560, 900));
      String spoken() =>
          tester.getSemantics(_key('auto.editor.schedule.next')).label;
      expect(
        spoken(),
        'Prossime: oggi alle 08:00, domani alle 08:00, gio alle 08:00',
      );

      await _tapKey(tester, 'auto.editor.active');
      expect(
        spoken(),
        'Prossime, quando la riattivi: oggi alle 08:00, domani alle 08:00, '
        'gio alle 08:00',
      );
      // A vista resta com'era.
      expect(
        _shown(tester, 'auto.editor.schedule.next'),
        'Prossime, quando la riattivi: oggi alle 08:00 · domani alle 08:00 · '
        'gio alle 08:00',
      );
      handle.dispose();
    });

    testWidgets('su un progetto: il menu lo sceglie, il riepilogo lo dice, '
        'e finisce in projectPath', (tester) async {
      final home = Platform.environment['HOME'] ?? '/home/test';
      final path = '$home/sviluppo/rete7';
      final closed = await _open(
        tester,
        projects: [WorkspaceProject(name: 'rete7', path: path, hasLib: true)],
      );
      await _type(tester, 'auto.editor.instruction', _instruction);

      await _tapKey(tester, 'auto.editor.project');
      await tester.tap(find.byKey(ValueKey('auto.editor.project.$path')).last);
      await tester.pumpAndSettle();

      expect(
        _shown(tester, 'auto.editor.summary.where'),
        'Nel progetto «rete7»',
      );
      expect(
        _shown(tester, 'auto.editor.project.helper'),
        'L\'agente lavora nella cartella del progetto.',
      );
      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.config['projectPath'], path);
    });

    testWidgets('un progetto salvato che non c\'è più: il campo e il '
        'riepilogo dicono la sandbox, dove l\'agente lavorerà davvero', (
      tester,
    ) async {
      final a = automation('a1', projectPath: '/non/esiste/vecchio');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);

      expect(
        _shown(tester, 'auto.editor.project.helper'),
        'Questa cartella non c\'è più: finché non la ritrova, l\'agente '
        'lavora in ~/BrainiacPlus/agent_workspace.',
      );
      // `resolveAgentWorkspace` ripiega sulla sandbox: il riepilogo dice
      // quello che succederà, non quello che c'è scritto.
      expect(_shown(tester, 'auto.editor.summary.where'), 'Nella sandbox');
      expect(
        _shown(tester, 'auto.editor.summary.whereNote'),
        'La cartella «vecchio» non c\'è più.',
      );

      // La cartella resta quella salvata: sparire dal menu la cambierebbe
      // in silenzio.
      await _type(tester, 'auto.editor.name', 'Altro nome');
      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved!.config['projectPath'], '/non/esiste/vecchio');
    });

    testWidgets('la cartella che non c\'è più: il triangolo ambra, le parole '
        'bianche', (tester) async {
      final a = automation('a1', projectPath: '/non/esiste/vecchio');
      await bench.seed([a]);
      await _open(tester, original: a);

      _expectWhiteWords(tester, 'auto.editor.project.helper');
      final row = find
          .ancestor(
            of: _key('auto.editor.project.helper'),
            matching: find.byType(Row),
          )
          .first;
      final glyph = tester.widget<Icon>(
        find.descendant(of: row, matching: find.byType(Icon)),
      );
      expect(glyph.icon, AppIcons.triangleAlert);
      expect(glyph.color, HudTheme.amber);
    });

    testWidgets('«Su quale progetto» si apre da tutto il campo, non dalla '
        'sola riga in mezzo', (tester) async {
      final home = Platform.environment['HOME'] ?? '/home/test';
      final path = '$home/sviluppo/rete7';
      await _open(
        tester,
        projects: [WorkspaceProject(name: 'rete7', path: path, hasLib: true)],
      );
      await tester.ensureVisible(_projectField());
      await tester.pumpAndSettle();

      // Il bersaglio è il campo che si vede, alto almeno 40 px: 48, come i
      // campi di testo accanto.
      final field = tester.getRect(_projectField());
      expect(tester.getSize(_key('auto.editor.project')).height, field.height);
      expect(field.height, greaterThanOrEqualTo(40));
      expect(field.height, 48);

      // Un clic vicino al bordo alto apre il menu.
      await tester.tapAt(Offset(field.center.dx, field.top + 5));
      await tester.pumpAndSettle();
      expect(_key('auto.editor.project.sandbox'), findsWidgets);
      await tester.tap(find.byKey(ValueKey('auto.editor.project.$path')).last);
      await tester.pumpAndSettle();
      expect(
        _shown(tester, 'auto.editor.summary.where'),
        'Nel progetto «rete7»',
      );
    });

    testWidgets('«Su quale progetto» dalla tastiera: Invio apre il menu, le '
        'frecce scelgono, Invio sceglie; poi il fuoco torna al campo', (
      tester,
    ) async {
      final home = Platform.environment['HOME'] ?? '/home/test';
      final path = '$home/sviluppo/rete7';
      await _open(
        tester,
        projects: [WorkspaceProject(name: 'rete7', path: path, hasLib: true)],
      );
      await _type(tester, 'auto.editor.instruction', _instruction);
      expect(
        (await _tabs(tester, SchedulePreset.values.length + 1)).last,
        'project',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('auto.editor.project.$path')), findsWidgets);

      // Giù finché il fuoco non è su «rete7», al massimo tre volte.
      for (var i = 0; i < 3 && _focusedKey() != 'project.$path'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(_focusedKey(), 'project.$path');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('auto.editor.project.$path')), findsNothing);
      expect(
        _shown(tester, 'auto.editor.summary.where'),
        'Nel progetto «rete7»',
      );
      expect(_focusedKey(), 'project');

      // Anche lo Spazio apre il menu, col fuoco sulla scelta di adesso, che
      // ora non è la prima voce; Esc lo chiude senza cambiare niente.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(_key('auto.editor.project.sandbox'), findsWidgets);
      expect(_focusedKey(), 'project.$path');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('auto.editor.project.sandbox'), findsNothing);
      expect(_key('auto.editor'), findsOneWidget);
      expect(
        _shown(tester, 'auto.editor.summary.where'),
        'Nel progetto «rete7»',
      );
    });

    group('il menu di «Su quale progetto» si apre come il ⋯ delle righe', () {
      /// Se il fuoco sta dentro la voce [key] del menu.
      bool focusIn(WidgetTester tester, String key) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final target = find.byKey(ValueKey(key));
        if (focused == null || target.evaluate().isEmpty) return false;
        final element = tester.element(target.last);
        var inside = false;
        focused.visitAncestorElements((e) {
          inside = e == element;
          return !inside;
        });
        return inside;
      }

      /// Se la voce [key] porta l'anello del fuoco dell'area.
      bool ringed(WidgetTester tester, String key) => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byKey(ValueKey(key)).last,
              matching: find.byType(DecoratedBox),
            ),
          )
          .any((box) {
            final decoration = box.decoration;
            return decoration is BoxDecoration &&
                decoration.border is Border &&
                (decoration.border! as Border).top ==
                    const BorderSide(color: HudTheme.violetSoft, width: 2);
          });

      /// Sotto la voce [key], col fuoco: l'anello viola tenue resta a 3:1 e
      /// la cartella al 60 % a 4,5:1 sul fondo che c'è davvero — il pannello
      /// del menu e, una sull'altra, le fasce fra lui e la voce (quella di
      /// Material sulla scelta di adesso) — anche col velo del puntatore.
      void expectRingReadable(WidgetTester tester, String key) {
        final face = find.descendant(
          of: find.byKey(ValueKey(key)).last,
          matching: find.byType(AutomationMenuItemFace),
        );
        final bands =
            tester
                .elementList(
                  find.ancestor(of: face, matching: find.byType(ColoredBox)),
                )
                .toList()
              ..sort((a, b) => a.depth.compareTo(b.depth));
        var ground = HudTheme.panel;
        for (final band in bands) {
          final color = (band.widget as ColoredBox).color;
          if (color.a > 0) ground = Color.alphaBlend(color, ground);
        }
        final hover = Theme.of(tester.element(face)).hoverColor;
        for (final (why, under) in [
          ('a riposo', ground),
          ('sotto il puntatore', Color.alphaBlend(hover, ground)),
        ]) {
          expect(
            contrastRatio(HudTheme.violetSoft, under),
            greaterThanOrEqualTo(3.0),
            reason: 'l\'anello, $why',
          );
          expect(
            contrastRatio(
              Color.alphaBlend(Colors.white.withValues(alpha: 0.60), under),
              under,
            ),
            greaterThanOrEqualTo(4.5),
            reason: 'la cartella al 60 %, $why',
          );
        }
      }

      /// Il fuoco sul campo, come col Tab.
      Future<void> focusField(WidgetTester tester) async {
        final field = _key('auto.editor.project');
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        Focus.of(
          tester.element(
            find
                .descendant(of: field, matching: find.byType(GestureDetector))
                .first,
          ),
        ).requestFocus();
        await tester.pumpAndSettle();
        expect(_focusedKey(), 'project');
      }

      Future<String> openWithProjects(WidgetTester tester) async {
        final home = Platform.environment['HOME'] ?? '/home/test';
        final path = '$home/sviluppo/rete7';
        await _open(
          tester,
          reduceMotion: true,
          projects: [WorkspaceProject(name: 'rete7', path: path, hasLib: true)],
        );
        await _type(tester, 'auto.editor.instruction', _instruction);
        expect(
          (await _tabs(tester, SchedulePreset.values.length + 1)).last,
          'project',
        );
        return path;
      }

      testWidgets('dalla tastiera il fuoco va sulla scelta di adesso, con '
          'l\'anello viola tenue da solo; le frecce lo portano avanti', (
        tester,
      ) async {
        // Prima il fuoco restava sul menu intero, e la voce a cui si
        // arrivava con le frecce aveva solo il velo di Material, senza
        // anello: come il ⋯ delle righe prima di questo giro.
        final path = await openWithProjects(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        const sandbox = 'auto.editor.project.sandbox';
        final rete7 = 'auto.editor.project.$path';
        expect(focusIn(tester, sandbox), isTrue);
        expect(ringed(tester, sandbox), isTrue);
        expect(ringed(tester, rete7), isFalse);
        // L'anello da solo, su quello che c'è davvero sotto la scelta di
        // adesso: il velo di Material sul fuoco non c'è più, ma la sua fascia
        // sì. Prima la prova guardava solo il velo, e la fascia al 25 %
        // teneva l'anello a 2,84:1.
        expectRingReadable(tester, sandbox);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(focusIn(tester, rete7), isTrue);
        expect(ringed(tester, rete7), isTrue);
        expect(ringed(tester, sandbox), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      });

      testWidgets('col puntatore nessuna voce prende il fuoco', (tester) async {
        final path = await openWithProjects(tester);
        await tester.tap(_key('auto.editor.project'));
        await tester.pumpAndSettle();
        for (final key in [
          'auto.editor.project.sandbox',
          'auto.editor.project.$path',
        ]) {
          expect(focusIn(tester, key), isFalse, reason: key);
          expect(ringed(tester, key), isFalse, reason: key);
        }
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
      });

      // Creando, la scelta di adesso è anche la prima voce: le prove sopra
      // non distinguevano «la scelta di adesso» da «la prima».
      for (final (name, key) in [
        ('Invio', LogicalKeyboardKey.enter),
        ('Spazio', LogicalKeyboardKey.space),
      ]) {
        testWidgets('modificando, $name porta il fuoco sul progetto salvato, '
            'anche quando non è la prima voce', (tester) async {
          final home = Platform.environment['HOME'] ?? '/home/test';
          final path = '$home/sviluppo/rete7';
          final a = automation('a1', projectPath: path);
          await bench.seed([a]);
          await _open(
            tester,
            original: a,
            reduceMotion: true,
            projects: [
              WorkspaceProject(name: 'rete7', path: path, hasLib: true),
            ],
          );
          await focusField(tester);

          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          const sandbox = 'auto.editor.project.sandbox';
          final rete7 = 'auto.editor.project.$path';
          expect(focusIn(tester, rete7), isTrue);
          expect(focusIn(tester, sandbox), isFalse);
          expect(ringed(tester, rete7), isTrue);
          expect(ringed(tester, sandbox), isFalse);
          expectRingReadable(tester, rete7);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(
            _shown(tester, 'auto.editor.summary.where'),
            'Nel progetto «rete7»',
          );
        });
      }

      // Invio e Spazio tenuti premuti: il campo apre il menu alla pressione,
      // e la prima ripetizione arriva alla voce col fuoco, che lo chiude
      // sulla stessa scelta. Prima le altre riaprivano il menu, sei volte in
      // dieci ripetizioni, e su Linux Orca sentiva sei volte «Su quale
      // progetto». Anche l'Invio del tastierino, che apre il menu come
      // l'altro.
      for (final (name, key) in [
        ('Invio', LogicalKeyboardKey.enter),
        ('Invio del tastierino', LogicalKeyboardKey.numpadEnter),
        ('Spazio', LogicalKeyboardKey.space),
      ]) {
        for (final reduce in [true, false]) {
          testWidgets(
            '$name tenuto premuto su «Su quale progetto» apre il menu una '
            'volta${reduce ? ', col movimento ridotto' : ''}',
            (tester) async {
              final semantics = tester.ensureSemantics();
              final routes = _Routes();
              final home = Platform.environment['HOME'] ?? '/home/test';
              await _open(
                tester,
                reduceMotion: reduce,
                observers: [routes],
                projects: [
                  WorkspaceProject(
                    name: 'rete7',
                    path: '$home/sviluppo/rete7',
                    hasLib: true,
                  ),
                ],
              );
              await _type(tester, 'auto.editor.instruction', _instruction);
              await focusField(tester);
              await tester.pump(const Duration(seconds: 1));
              tester.takeAnnouncements();
              routes.dialogs = 0;

              await tester.sendKeyDownEvent(key);
              await tester.pump(const Duration(milliseconds: 500));
              for (var i = 0; i < 10; i++) {
                await tester.sendKeyRepeatEvent(key);
                await tester.pump(const Duration(milliseconds: 33));
              }
              await tester.sendKeyUpEvent(key);
              await tester.pumpAndSettle();

              expect(routes.dialogs, 1);
              expect(
                tester.takeAnnouncements().where(
                  (a) => a.message == 'Su quale progetto',
                ),
                hasLength(1),
              );
              // La ripetizione ha chiuso il menu sulla scelta di prima.
              expect(_key('auto.editor.project.sandbox'), findsNothing);
              expect(
                _shown(tester, 'auto.editor.summary.where'),
                'Nella sandbox',
              );
              semantics.dispose();
            },
            variant: TargetPlatformVariant.only(TargetPlatform.linux),
          );
        }
      }

      for (final (platform, spoken) in const [
        (TargetPlatform.linux, true),
        (TargetPlatform.android, false),
      ]) {
        testWidgets(
          'su ${platform.name} il menu si chiama «Su quale progetto», non '
          '«Popup menu»; '
          '${spoken ? 'aperto dalla tastiera Orca lo sente, una volta' : 'nessun annuncio in più'}',
          (tester) async {
            debugDefaultTargetPlatformOverride = platform;
            try {
              final handle = tester.ensureSemantics();
              await openWithProjects(tester);
              tester.takeAnnouncements();

              await tester.sendKeyEvent(LogicalKeyboardKey.enter);
              await tester.pumpAndSettle();
              expect(
                tester.takeAnnouncements(),
                spoken
                    ? [isAccessibilityAnnouncement('Su quale progetto')]
                    : isEmpty,
              );
              final named = find.semantics
                  .byPredicate(
                    (node) =>
                        node.getSemanticsData().flagsCollection.namesRoute,
                  )
                  .evaluate()
                  .map((node) => node.label);
              expect(named, contains('Su quale progetto'));
              expect(named, isNot(contains('Popup menu')));
              await tester.pump(const Duration(seconds: 1));
              expect(tester.takeAnnouncements(), isEmpty, reason: 'una volta');
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
              handle.dispose();
            } finally {
              debugDefaultTargetPlatformOverride = null;
            }
          },
        );
      }
    });

    testWidgets('«Su quale progetto» si legge come un pulsante: il nome del '
        'campo e la scelta', (tester) async {
      final handle = tester.ensureSemantics();
      final home = Platform.environment['HOME'] ?? '/home/test';
      final path = '$home/sviluppo/rete7';
      final a = automation('a1', projectPath: path);
      await bench.seed([a]);
      await _open(
        tester,
        original: a,
        projects: [WorkspaceProject(name: 'rete7', path: path, hasLib: true)],
      );
      final data = tester
          .getSemantics(_key('auto.editor.project'))
          .getSemanticsData();
      expect(data.label, 'Su quale progetto');
      expect(data.value, 'rete7');
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });
  });

  group('l\'esito prima di tutto', () {
    testWidgets('il riepilogo comincia dalla piastrella e dalla frase dello '
        'stato, prima dei fatti; «Riepilogo» è una didascalia', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');

      expect(_key('auto.editor.summary.tile.scheduled'), findsOneWidget);
      final state = tester.widget<Text>(_key('auto.editor.summary.state'));
      expect(state.data, 'Partirà oggi alle 20:00.');
      expect(state.style!.fontSize, 15);
      expect(state.style!.fontWeight, FontWeight.w600);
      expect(state.style!.color, AutomationInk.title);
      expect(
        tester.getRect(_key('auto.editor.summary.state')).bottom,
        lessThan(tester.getRect(_key('auto.editor.summary.what')).top),
      );
      // Per il lettore di schermo «Riepilogo» resta un titolo.
      expect(
        tester.getSemantics(find.text('Riepilogo')),
        isSemantics(label: 'Riepilogo', isHeader: true),
      );
      semantics.dispose();
    });

    testWidgets('da 720 px il piede non ripete l\'esito: lo dice il '
        'riepilogo accanto', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(_key('auto.editor.outcome'), findsNothing);
    });

    testWidgets('sotto i 720 px il piede dice l\'esito, fuori dalla regione '
        'viva; un motivo prende il suo posto', (tester) async {
      await _open(tester, size: const Size(560, 900));
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');

      expect(_shown(tester, 'auto.editor.outcome'), 'Partirà oggi alle 20:00.');
      // Cambia ogni minuto («Partirà tra 30 min.»): in una regione viva
      // si riannuncerebbe da sola.
      expect(
        find.ancestor(
          of: _key('auto.editor.outcome'),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.liveRegion ?? false),
          ),
        ),
        findsNothing,
      );

      await _type(tester, 'auto.editor.instruction', '');
      expect(_key('auto.editor.outcome'), findsNothing);
      expect(_shown(tester, 'auto.editor.reason'), 'Scrivi cosa deve fare');
    });

    testWidgets('sotto i 680 px un motivo sta sopra i pulsanti, su una riga '
        'sola', (tester) async {
      await _open(tester, size: const Size(560, 900));
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');

      final reason = tester.getRect(_key('auto.editor.reason'));
      final save = tester.getRect(_key('auto.editor.save'));
      expect(reason.bottom, lessThanOrEqualTo(save.top));
      // Il suo spazio è largo quanto il piede (560 meno i 16 px ai lati), e
      // le parole stanno verso il pulsante. Che stia su una riga lo dice la
      // PNG: qui ogni lettera del carattere dei test è larga quanto è alta,
      // e va a capo.
      final slot = tester.getRect(
        _liveRegions(_key('auto.editor.footer')).first,
      );
      expect(slot.width, 528);
      expect(reason.right, slot.right);
      // Anche andando a capo, la croce dell'errore resta attaccata alla
      // prima parola: prima la riga prendeva tutto lo spazio, le parole
      // stavano a destra dentro di lei e il glifo restava all'altro capo.
      final glyph = tester.getRect(_key('auto.editor.reason.glyph'));
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: _key('auto.editor.reason'),
          matching: find.byType(RichText),
        ),
      );
      final first = words
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .first;
      expect(words.localToGlobal(Offset(first.left, 0)).dx - glyph.right, 6);
      expect(
        tester.widget<Text>(_key('auto.editor.reason')).textAlign,
        TextAlign.right,
      );
    });
  });

  group('un problema, detto una volta', () {
    testWidgets('«Altro…» che non capisce: il testo scritto solo nel campo e '
        'sotto, il piede dice il rimedio, il riepilogo «—»', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');

      expect(
        _shown(tester, 'auto.editor.schedule.customError'),
        'Non capisco «quando mi va».',
      );
      expect(
        _shown(tester, 'auto.editor.reason'),
        'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
      );
      expect(_shown(tester, 'auto.editor.summary.when'), '—');
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà: la pianificazione non si capisce.',
      );
      // Il campo stesso e la riga sotto: da nessun'altra parte.
      expect(find.textContaining('quando mi va'), findsNWidgets(2));
    });

    testWidgets('una data che non esiste: il piede dice il rimedio, e il '
        'testo scritto resta nel campo e sotto', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', '0 0 30 2 *');

      expect(
        _shown(tester, 'auto.editor.reason'),
        'Correggi «Quando»: quella data non esiste',
      );
      expect(_shown(tester, 'auto.editor.summary.when'), '—');
      // Parole semplici: «scattare» non è del glossario, e «la
      // pianificazione» non diceva quale campo guardare. Le stesse della
      // riga della lista, dalla stessa funzione: prima la riga diceva «Non
      // partirà mai: …» e il riepilogo «Non partirà: …».
      final row = automationRunState(
        automation('x', cron: '0 0 30 2 *'),
        gate: AutomationGate.open,
        now: AutomationTestBench.now,
      );
      expect(
        _shown(tester, 'auto.editor.summary.state'),
        'Non partirà mai: la data di «Quando» non esiste.',
      );
      expect(_shown(tester, 'auto.editor.summary.state'), row.blockSentence);
      expect(find.textContaining('30 2'), findsNWidgets(2));
    });

    testWidgets('nessuna regione viva nel riepilogo né sotto il campo: una '
        'sola, il motivo del piede', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');

      expect(_liveRegions(_key('auto.editor.summary')), findsNothing);
      expect(_liveRegions(find.byType(ScheduleErrorLine)), findsNothing);
      expect(_liveRegions(_key('auto.editor.footer')), findsOneWidget);
    });

    testWidgets('un errore nel piede ha la croce rossa davanti, come sotto il '
        'campo; le parole restano nel rosso che si legge', (tester) async {
      await _open(tester);
      // «Scrivi cosa deve fare» non è un errore: manca ancora, e basta.
      expect(_shown(tester, 'auto.editor.reason'), 'Scrivi cosa deve fare');
      expect(_key('auto.editor.reason.glyph'), findsNothing);

      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      _expectReasonGlyph(tester, AppIcons.xCircle, HudTheme.danger);
      expect(
        tester.widget<Text>(_key('auto.editor.reason')).style!.color,
        SettingsText.errorColor,
      );

      // Un salvataggio che non riesce: lo stesso segno.
      await _tapKey(tester, 'auto.editor.schedule.phrase.2');
      await bench.db.execute('DROP TABLE automations');
      await _tapKey(tester, 'auto.editor.save');
      expect(
        _shown(tester, 'auto.editor.reason'),
        startsWith('Non sono riuscito a salvare:'),
      );
      _expectReasonGlyph(tester, AppIcons.xCircle, HudTheme.danger);
      expect(
        tester.widget<Text>(_key('auto.editor.reason')).style!.color,
        SettingsText.errorColor,
      );
    });

    testWidgets('l\'avviso nel piede tiene il triangolo ambra', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);
      await _type(tester, 'auto.editor.instruction', '');
      _expectReasonGlyph(tester, AppIcons.triangleAlert, HudTheme.amber);
    });

    testWidgets('Ctrl+Invio con «Altro…» che non capisce porta il fuoco sul '
        'campo e dice il motivo; il campo porta il suo errore', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      await _tapKey(tester, 'auto.editor.name');
      expect(_focusedKey(), 'name');
      tester.takeAnnouncements();

      await _ctrl(tester, LogicalKeyboardKey.enter);
      expect(_focusedKey(), 'schedule.text');
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(
          'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
        ),
      ]);
      // L'errore nell'etichetta, non nel suggerimento: su Linux ATK riceve
      // solo etichetta e valore, e un errore nel suggerimento Orca non lo
      // sentiva mai.
      final field = tester.getSemantics(_key('auto.editor.schedule.text'));
      expect(
        field.label,
        contains(
          'Quando, a parole o con un cron, errore: Non capisco «quando mi '
          'va».',
        ),
      );
      expect(field.hint, isEmpty);
      semantics.dispose();
    });

    testWidgets('Ctrl+S con un\'ora che non si legge porta il fuoco sull\'ora '
        'e dice il motivo', (tester) async {
      final semantics = tester.ensureSemantics();
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.morning');
      await _type(tester, 'auto.editor.schedule.time', '25');
      await _tapKey(tester, 'auto.editor.name');
      tester.takeAnnouncements();

      await _ctrl(tester, LogicalKeyboardKey.keyS);
      expect(closed.closed, isFalse);
      expect(_focusedKey(), 'schedule.time');
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement('Scrivi l\'ora come 08:00 o 8:30'),
      ]);
      final field = tester.getSemantics(_key('auto.editor.schedule.time'));
      expect(
        field.label,
        contains(
          'Ora di «Ogni mattina», errore: Scrivi l\'ora come 08:00 o 8:30',
        ),
      );
      expect(field.hint, isEmpty);
      semantics.dispose();
    });

    testWidgets('creando senza istruzione, Ctrl+Invio torna a «Cosa deve '
        'fare» e dice il motivo', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _tapKey(tester, 'auto.editor.name');
      tester.takeAnnouncements();

      await _ctrl(tester, LogicalKeyboardKey.enter);
      expect(_focusedKey(), 'instruction');
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement('Scrivi cosa deve fare'),
      ]);
      semantics.dispose();
    });

    testWidgets(
      'su Linux il motivo del piede si annuncia una volta, quando resta lo '
      'stesso per 700 ms',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        await _type(tester, 'auto.editor.instruction', _instruction);
        await _tapKey(tester, 'auto.editor.schedule.custom');
        await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
        tester.takeAnnouncements();

        await tester.pump(const Duration(milliseconds: 699));
        expect(tester.takeAnnouncements(), isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
          ),
        ]);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    // Su Linux il motivo del piede aspetta 700 ms dall'ultimo tasto, non
    // dall'ultima volta che è cambiato: in «Altro…» ogni prefisso che non si
    // legge dà lo stesso motivo, e prima, scrivendo «ogni sera alle 22» a
    // un tasto ogni 150 ms, Orca diceva «Correggi «Quando»…» a «ogni sera
    // alle ». E quando la frase tornava a capirsi non diceva niente.
    Future<Finder> chooseCustom(WidgetTester tester) async {
      await _type(tester, 'auto.editor.instruction', _instruction);
      final chip = _key('auto.editor.schedule.custom');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      tester.takeAnnouncements();
      await tester.tap(chip);
      await tester.pump();
      return find.byKey(const ValueKey('auto.editor.schedule.text'));
    }

    /// [text] scritto un tasto alla volta, uno ogni 150 ms, dopo [typed].
    Future<void> typeSlowly(
      WidgetTester tester,
      Finder field,
      String text, {
      String typed = '',
    }) async {
      for (var i = 1; i <= text.length; i++) {
        await tester.enterText(field, typed + text.substring(0, i));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets(
      'su Linux, scrivendo in «Altro…» un tasto ogni 150 ms, nessun errore '
      'detto a metà parola',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final field = await chooseCustom(tester);
        await typeSlowly(tester, field, 'ogni sera alle 22');
        await tester.pump(const Duration(seconds: 1));
        expect(
          tester.takeAnnouncements().map((a) => a.message),
          isNot(contains(startsWith('Correggi «Quando»'))),
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final (platform, spoken) in const [
      (TargetPlatform.linux, true),
      (TargetPlatform.android, false),
    ]) {
      testWidgets(
        'su ${platform.name}, quando la frase di «Altro…» torna a capirsi '
        '${spoken ? 'dopo un errore detto, l\'editor dice cosa ha capito, '
                  'una volta' : 'l\'editor non dice niente: lo legge il '
                  'sistema'}',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await _open(tester);
          final field = await chooseCustom(tester);

          await tester.enterText(field, 'ogni sera a');
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeAnnouncements().map((a) => a.message), [
            if (spoken)
              'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
          ]);

          await typeSlowly(tester, field, 'lle 22', typed: 'ogni sera a');
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeAnnouncements().map((a) => a.message), [
            if (spoken) 'Capito: ogni giorno alle 22:00.',
          ]);
          // Una volta: la frase che resta capita non si ridice.
          await tester.enterText(field, 'ogni sera alle 22 ');
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeAnnouncements(), isEmpty);
          semantics.dispose();
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }

    // Le altre regole del piede su Linux, che nessuna prova teneva: un
    // motivo detto non si ridice finché resta quello; ogni tasto in un campo
    // di testo fa aspettare il motivo, non solo in «Altro…»; e «Capito: …»
    // anche dopo un difetto di «Quando» detto da Ctrl+Invio.
    testWidgets(
      'su Linux un motivo detto non si ridice finché resta quello, anche se '
      'scrivi ancora e ti fermi',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final field = await chooseCustom(tester);
        await tester.enterText(field, 'quando mi va');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeAnnouncements().map((a) => a.message), [
          'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
        ]);

        for (final text in ['quando mi va davvero', 'quando mi va e basta']) {
          await tester.enterText(field, text);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final (name, key, typed, text) in [
      ('«Nome»', 'auto.editor.name', '', 'Controllo serale'),
      (
        '«Cosa deve fare»',
        'auto.editor.instruction',
        _instruction,
        ' e poi riassumi',
      ),
    ]) {
      testWidgets(
        'su Linux, scrivendo in $name un tasto ogni 150 ms, il motivo che '
        'aspetta il suo turno tace fino alla pausa',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await _open(tester);
          final custom = await chooseCustom(tester);
          await tester.enterText(custom, 'quando mi va');
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeAnnouncements(), isEmpty);

          final field = find
              .descendant(
                of: _key(key),
                matching: find.byType(TextField),
                matchRoot: true,
              )
              .first;
          await typeSlowly(tester, field, text, typed: typed);
          expect(tester.takeAnnouncements(), isEmpty);
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeAnnouncements().map((a) => a.message), [
            'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
          ]);
          semantics.dispose();
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }

    testWidgets(
      'su Linux, Ctrl+Invio su un «Quando» che non si legge e poi la frase '
      'corretta: «Capito: …», una volta',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final field = await chooseCustom(tester);
        await tester.enterText(field, 'quando mi va');
        await tester.pump();
        // Prima dei 700 ms del piede: il motivo lo dice Ctrl+Invio.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeAnnouncements().map((a) => a.message), [
          'Correggi «Quando»: scegli un\'opzione o riscrivi la frase',
        ]);

        await tester.enterText(field, 'ogni giorno alle 9');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeAnnouncements().map((a) => a.message), [
          'Capito: ogni giorno alle 09:00.',
        ]);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('su Linux la riga dell\'esito nel piede non si annuncia', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, size: const Size(560, 900));
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(_key('auto.editor.outcome'), findsOneWidget);
      tester.takeAnnouncements();

      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('chiudere', () {
    testWidgets('Esc senza modifiche chiude subito', (tester) async {
      final closed = await _open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed.closed, isTrue);
      expect(closed.saved, isNull);
      expect(find.text('Scartare le modifiche?'), findsNothing);
    });

    testWidgets('Esc con il modulo sporco chiede: «Continua a modificare» '
        'tiene, «Scarta» chiude senza salvare', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      expect(find.text('Continua a modificare'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.discard.keep');
      expect(closed.closed, isFalse);
      expect(_textOf(tester, 'auto.editor.instruction'), 'mezza idea');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'auto.editor.discard.confirm');
      expect(closed.closed, isTrue);
      expect(closed.saved, isNull);
      expect(
        _container(tester).read(automationControllerProvider).activeAutomations,
        isEmpty,
      );
    });

    testWidgets('«Annulla» e un clic fuori passano dalla stessa domanda; un '
        'clic fuori dalla domanda tiene l\'editor', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.notes', 'appunto');

      await _tapKey(tester, 'auto.editor.cancel');
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.discard.keep');

      // Fuori dal dialogo, sulla barriera.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      // E fuori dalla domanda: come «Continua a modificare».
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(closed.closed, isFalse);
      expect(_textOf(tester, 'auto.editor.notes'), 'appunto');
    });

    testWidgets('un salto dalla barra laterale chiede anche lui', (
      tester,
    ) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');

      final guards = _container(tester).read(leaveGuardsProvider);
      bool? mayLeave;
      unawaited(guards.mayLeave().then((v) => mayLeave = v));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.discard.keep');
      expect(mayLeave, isFalse);
    });

    testWidgets('la domanda dice cosa si perde: l\'automazione, non «il '
        'pannello»', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.text('L\'automazione ha modifiche non salvate.'),
        findsOneWidget,
      );
      expect(find.textContaining('pannello'), findsNothing);
      await _tapKey(tester, 'auto.editor.discard.keep');
    });

    testWidgets('«Scartare le modifiche?» è la domanda dell\'area: il nome '
        'alla sua rotta, il fuoco su «Continua a modificare», i pulsanti di '
        '«Sostituire…»', (tester) async {
      // Prima era quella condivisa con i pannelli del progetto: pillole alte
      // 32, parole nere sul rosso, «Annulla» corallo, niente anello, niente
      // fuoco all'apertura, nessun nome alla rotta e nessun annuncio.
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(_key('auto.editor.discard')),
        isSemantics(
          label:
              'Scartare le modifiche? L\'automazione ha modifiche non '
              'salvate.',
          scopesRoute: true,
          namesRoute: true,
        ),
      );
      expect(_focusedKey(), 'discard.keep');
      ButtonStyle styleOf(String key) =>
          tester.widget<ButtonStyleButton>(_key(key)).style!;
      _expectSameButton(
        styleOf('auto.editor.discard.keep'),
        AutomationInk.dismiss(),
      );
      _expectSameButton(
        styleOf('auto.editor.discard.confirm'),
        AutomationInk.destructive(),
      );
      expect(find.text('Scarta'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.discard.keep');
      semantics.dispose();
    });

    testWidgets(
      'su Linux «Scartare le modifiche?» si annuncia una volta, aprendosi; i '
      'suoi pulsanti restano alti 40 sul tema compatto',
      (tester) async {
        final semantics = tester.ensureSemantics();
        _linuxTheme();
        await _open(tester);
        await _type(tester, 'auto.editor.instruction', 'mezza idea');
        await tester.pump(const Duration(seconds: 1));
        tester.takeAnnouncements();

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'Scartare le modifiche? L\'automazione ha modifiche non salvate.',
          ),
        ]);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements(), isEmpty);

        _expectLinuxTheme(tester, 'auto.editor.discard.keep');
        for (final key in ['discard.keep', 'discard.confirm']) {
          final size = tester.getSize(_key('auto.editor.$key'));
          expect(size.height, greaterThanOrEqualTo(40), reason: key);
          expect(size.width, greaterThanOrEqualTo(40), reason: key);
        }
        await _tapKey(tester, 'auto.editor.discard.keep');
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('dove il lettore di schermo legge la rotta da sé, «Scartare le '
        'modifiche?» non si annuncia', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');
      tester.takeAnnouncements();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeAnnouncements(), isEmpty);
      await _tapKey(tester, 'auto.editor.discard.keep');
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('col movimento ridotto «Scartare le modifiche?» compare '
        'senza dissolvenza', (tester) async {
      await _open(tester, reduceMotion: true);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final fades = tester.widgetList<FadeTransition>(
        find.ancestor(
          of: find.text('Scartare le modifiche?'),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fades, isNotEmpty);
      for (final fade in fades) {
        expect(fade.opacity.value, 1);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('«✕» si chiama «Chiudi l\'editor» anche per Orca; «Chiudi '
        '(Esc)» resta il suggerimento sotto il puntatore', (tester) async {
      // Su Linux ATK riceve dal motore solo l'etichetta e il valore: il
      // suggerimento, che prima era l'unico nome del pulsante, non arriva, e
      // Orca diceva un pulsante senza nome.
      final semantics = tester.ensureSemantics();
      await _open(tester);
      final node = tester.getSemantics(_key('auto.editor.close'));
      expect(node.label, 'Chiudi l\'editor');
      expect(node.tooltip, isEmpty);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
        location: tester.getCenter(_key('auto.editor.close')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chiudi (Esc)'), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await mouse.removePointer();
      semantics.dispose();
    });

    testWidgets('chiuso, non resta tra le guardie', (tester) async {
      await _open(tester);
      final guards = _container(tester).read(leaveGuardsProvider);
      expect(guards.isEmpty, isFalse);
      await _tapKey(tester, 'auto.editor.close');
      expect(guards.isEmpty, isTrue);
    });
  });

  group('tastiera', () {
    testWidgets('il fuoco parte da «Cosa deve fare»', (tester) async {
      await _open(tester);
      final field = tester.widget<EditableText>(
        find.descendant(
          of: _key('auto.editor.instruction'),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.focusNode.hasFocus, isTrue);
    });

    testWidgets('con focus «Quando» parte dall\'ora della scelta', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a, focus: AutomationEditorFocus.schedule);
      final time = tester.widget<EditableText>(
        find.descendant(
          of: _key('auto.editor.schedule.time'),
          matching: find.byType(EditableText),
        ),
      );
      expect(time.focusNode.hasFocus, isTrue);
    });

    testWidgets('Ctrl+Invio crea', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(closed.saved, isNotNull);
      expect(closed.saved!.config['prompt'], _instruction);
    });

    testWidgets('Ctrl+Invio con il pulsante spento non salva', (tester) async {
      final closed = await _open(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(closed.closed, isFalse);
    });

    // Anche quello del tastierino numerico: la sua scorciatoia ha le sue
    // ripetizioni, e prima nessuna prova le teneva.
    for (final (name, key) in [
      ('Invio', LogicalKeyboardKey.enter),
      ('Invio del tastierino', LogicalKeyboardKey.numpadEnter),
    ]) {
      testWidgets('Ctrl+$name tenuto premuto col pulsante spento dice il '
          'motivo una volta, non a ogni ripetizione', (tester) async {
        // Prima undici annunci per dieci ripetizioni: per Orca, una raffica.
        final semantics = tester.ensureSemantics();
        final closed = await _open(tester);
        await tester.pump(const Duration(seconds: 1));
        tester.takeAnnouncements();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(key);
        await tester.pumpAndSettle();
        for (var i = 0; i < 10; i++) {
          await tester.sendKeyRepeatEvent(key);
          await tester.pumpAndSettle();
        }
        await tester.sendKeyUpEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(seconds: 2));

        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement('Scrivi cosa deve fare'),
        ]);
        expect(closed.closed, isFalse);
        semantics.dispose();
      });
    }

    testWidgets('Esc tenuto premuto chiede una volta sola, non apre e chiude '
        'la domanda a raffica', (tester) async {
      final routes = _Routes();
      await _open(tester, reduceMotion: true, observers: [routes]);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');
      routes.dialogs = 0;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 33));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // La domanda di Flutter si chiude da sé con le ripetizioni di Esc: qui
      // conta solo che l'editor l'abbia aperta una volta.
      expect(routes.dialogs, 1);
      expect(_key('auto.editor'), findsOneWidget);
    });

    testWidgets('Ctrl+Invio del tastierino numerico crea anche lui', (
      tester,
    ) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _ctrl(tester, LogicalKeyboardKey.numpadEnter);
      expect(closed.saved?.config['prompt'], _instruction);
    });

    testWidgets('Ctrl+S salva, modificando', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      final closed = await _open(tester, original: a);
      await _type(tester, 'auto.editor.name', 'Altro nome');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(closed.saved?.name, 'Altro nome');
    });

    // L'ordine di Tab è quello a schermo, anche per i campi che compaiono
    // dopo (l'ora, il testo di «Altro…», le frasi) e per il primario che
    // si accende: prima seguiva l'ordine in cui i nodi erano nati, e l'ora
    // sotto i chip arrivava dopo «Crea automazione».
    testWidgets('Tab segue lo schermo: creando con «Ogni sera»', (
      tester,
    ) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      // Il campo torna in vista prima del clic: scelta «Ogni sera», il
      // modulo è sceso fin sotto l'istruzione.
      await _tapKey(tester, 'auto.editor.instruction');
      expect(_focusedKey(), 'instruction');

      final templates = _templateKeys();
      expect(await _tabs(tester, 17 + templates.length), [
        ..._scheduleChips,
        'schedule.time',
        'project',
        ..._kitButtons,
        'name',
        'notes',
        'cancel',
        'save',
        'close',
        ...templates,
        'instruction',
      ]);
    });

    testWidgets('Tab segue lo schermo: «Altro…» che non capisce, con le '
        'frasi e il primario spento', (tester) async {
      await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      expect(_focusedKey(), 'schedule.text');

      final templates = _templateKeys();
      expect(await _tabs(tester, 19 + templates.length), [
        'schedule.phrase.0',
        'schedule.phrase.1',
        'schedule.phrase.2',
        'project',
        ..._kitButtons,
        'name',
        'notes',
        // Il primario spento non prende il fuoco.
        'cancel',
        'close',
        ...templates,
        'instruction',
        ..._scheduleChips,
        'schedule.text',
      ]);
    });

    testWidgets('Tab segue lo schermo: modificando, fino ad «Attiva» e al '
        'piede', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);
      expect(_focusedKey(), 'instruction');

      expect(await _tabs(tester, 18), [
        ..._scheduleChips,
        'schedule.time',
        'project',
        ..._kitButtons,
        'name',
        'notes',
        'active',
        'cancel',
        'save',
        'close',
        'instruction',
      ]);
    });

    testWidgets('Maiusc+Tab da «Cosa deve fare» risale ai modelli e alla '
        'testata', (tester) async {
      await _open(tester);
      expect(_focusedKey(), 'instruction');
      final templates = _templateKeys();
      expect(await _tabs(tester, templates.length + 2, back: true), [
        ...templates.reversed,
        'close',
        // Il primario è spento: il giro riparte da «Annulla».
        'cancel',
      ]);
    });

    testWidgets('Tab non lascia l\'anello di un campo sotto la sfumatura di '
        '24 px, né andando avanti né tornando indietro', (tester) async {
      // Prima il Tab mostrava il campo raso al bordo della vista: a 1100×760
      // «Su quale progetto» finiva dentro la sfumatura in fondo, e il suo
      // bordo viola sfumava via.
      await _open(tester, size: const Size(1100, 760));
      expect(_focusedKey(), 'instruction');
      final view = tester.getRect(_key('auto.editor.form'));

      final ahead = await _tabs(tester, SchedulePreset.values.length + 1);
      expect(ahead.last, 'project');
      expect(
        tester.getRect(_key('auto.editor.project')).bottom,
        lessThanOrEqualTo(view.bottom - 24),
      );
      expect((await _tabs(tester, 5)).last, 'notes');
      expect(
        tester.getRect(_key('auto.editor.notes')).bottom,
        lessThanOrEqualTo(view.bottom - 24),
      );
      expect(_formScroll(tester).pixels, greaterThan(0));

      final back = await _tabs(
        tester,
        SchedulePreset.values.length + 6,
        back: true,
      );
      expect(back.last, 'instruction');
      expect(
        tester.getRect(_key('auto.editor.instruction')).top,
        greaterThanOrEqualTo(view.top + 24),
      );
      // Il primo modello, in cima al modulo: la vista torna all'inizio. Il
      // pulsante come si vede, dove sta l'anello: senza lo spazio per il
      // dito che Android gli aggiunge intorno.
      final templates = await _tabs(tester, _templateKeys().length, back: true);
      expect(templates.last, _templateKeys().first);
      final first = find.descendant(
        of: _key('auto.editor.${_templateKeys().first}'),
        matching: find.byType(InkWell),
      );
      expect(tester.getRect(first).top, greaterThanOrEqualTo(view.top + 24));
    });

    testWidgets('Invio nel nome passa alle note, non crea', (tester) async {
      final closed = await _open(tester);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.name');
      await _type(tester, 'auto.editor.name', 'Backup');
      final name = tester.widget<TextField>(
        find
            .descendant(
              of: _key('auto.editor.name'),
              matching: find.byType(TextField),
              matchRoot: true,
            )
            .first,
      );
      // Invio manda l'azione che il campo dichiara.
      await tester.testTextInput.receiveAction(
        name.textInputAction ?? TextInputAction.done,
      );
      await tester.pumpAndSettle();
      expect(closed.closed, isFalse);
      expect(_focusedKey(), 'notes');
      expect(_textOf(tester, 'auto.editor.name'), 'Backup');
    });
  });

  group('lettore di schermo', () {
    // Su Linux l'editor si apriva muto: niente diceva nuova, modifica o
    // copia, e una copia suonava come la modifica dell'originale. ATK non ha
    // il ruolo del dialogo, e il nome della rotta a Orca non arriva.
    final openings =
        <
          ({
            String why,
            String said,
            Automation? original,
            AutomationDraft? prefill,
            bool duplicate,
          })
        >[
          (
            why: 'vuota',
            said: 'Nuova automazione.',
            original: null,
            prefill: null,
            duplicate: false,
          ),
          (
            why: 'compilata, col nome',
            said: 'Nuova automazione: «Backup del lunedì».',
            original: null,
            prefill: const AutomationDraft(
              name: 'Backup del lunedì',
              instruction: 'fai il backup dei progetti',
            ),
            duplicate: false,
          ),
          (
            why: 'compilata, col nome proposto dall\'istruzione',
            said: 'Nuova automazione: «Guarda i progetti».',
            original: null,
            prefill: const AutomationDraft(instruction: _instruction),
            duplicate: false,
          ),
          (
            why: 'compilata senza nome né istruzione',
            said: 'Nuova automazione.',
            original: null,
            prefill: const AutomationDraft(schedule: '0 8 * * *'),
            duplicate: false,
          ),
          (
            why: 'una copia',
            said: 'Nuova automazione, copia di «Controllo mattutino».',
            original: automation('a1'),
            prefill: null,
            duplicate: true,
          ),
          (
            why: 'da modificare',
            said: 'Modifica «Controllo mattutino».',
            original: automation('a1'),
            prefill: null,
            duplicate: false,
          ),
        ];
    for (final request in openings) {
      final said = request.said;
      testWidgets(
        'aprendosi dice cosa è, ${request.why}: «$said»',
        (tester) async {
          final semantics = tester.ensureSemantics();
          if (request.original case final original?) {
            await bench.seed([original]);
          }
          await _open(
            tester,
            original: request.original,
            prefill: request.prefill,
            duplicate: request.duplicate,
          );
          final linux = defaultTargetPlatform == TargetPlatform.linux;
          expect(tester.takeAnnouncements(), [
            if (linux) isAccessibilityAnnouncement(said),
          ]);
          await tester.pump(const Duration(seconds: 2));
          expect(tester.takeAnnouncements(), isEmpty);
          semantics.dispose();
        },
        variant: TargetPlatformVariant(const {
          TargetPlatform.android,
          TargetPlatform.linux,
        }),
      );
    }

    testWidgets('aprendosi, parla dopo che il fuoco è arrivato al campo', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final heard = _hearing(tester);
      await _open(tester);
      final focus = heard.indexOf('fuoco: Cosa deve fare');
      final said = heard.indexOf('annuncio: Nuova automazione.');
      expect(focus, isNonNegative, reason: '$heard');
      expect(said, greaterThan(focus), reason: '$heard');
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'un modello: si sente cosa ha compilato dopo che il fuoco è arrivato a '
      '«Cosa deve fare», non prima, dove Orca lo taglierebbe',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        final template = AutomationTemplates.runnable.first;
        await _tabs(tester, _templateKeys().length, back: true);
        expect(_focusedKey(), 'template.${template.id}');
        final heard = _hearing(tester);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        final focus = heard.indexOf('fuoco: Cosa deve fare');
        final said = heard.indexWhere(
          (h) => h.startsWith('annuncio: Compilata dal modello'),
        );
        expect(focus, isNonNegative, reason: '$heard');
        expect(said, greaterThan(focus), reason: '$heard');
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'Ctrl+Invio dal nome col pulsante spento: il motivo dopo che il fuoco è '
      'tornato a «Cosa deve fare»',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester);
        await _tapKey(tester, 'auto.editor.name');
        await tester.pump(const Duration(seconds: 1));
        final heard = _hearing(tester);

        await _ctrl(tester, LogicalKeyboardKey.enter);

        final focus = heard.indexOf('fuoco: Cosa deve fare');
        final said = heard.indexOf('annuncio: Scrivi cosa deve fare');
        expect(focus, isNonNegative, reason: '$heard');
        expect(said, greaterThan(focus), reason: '$heard');
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    // Le due guardie dell'annuncio che aspetta il fuoco: sono il motivo per
    // cui l'editor tiene la sua attesa di due fotogrammi invece di quella
    // dell'area, e prima nessuna prova le teneva.
    testWidgets(
      'un annuncio più nuovo vince: Ctrl+Invio appena aperto, prima che '
      '«Nuova automazione.» parli, si sente solo il motivo',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, settle: false);
        tester.takeAnnouncements();

        await _ctrl(tester, LogicalKeyboardKey.enter);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.takeAnnouncements().map((a) => a.message), [
          'Scrivi cosa deve fare',
        ]);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('un fuoco che si è già spostato fa tacere l\'annuncio che lo '
        'aspettava: Ctrl+Invio, poi Tab prima del secondo fotogramma', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await tester.pump(const Duration(seconds: 2));
      tester.takeAnnouncements();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(_focusedKey(), isNot('instruction'));
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('ogni cosa da toccare ha un nome', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      // Anche con l'ora e il testo libero aperti.
      await _tapKey(tester, 'auto.editor.schedule.morning');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('un campo si annuncia con la sua etichetta, il titolo è un '
        'titolo', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      final instruction = tester.getSemantics(_key('auto.editor.instruction'));
      expect(instruction.label, contains('Cosa deve fare'));
      expect(
        tester.getSemantics(_key('auto.editor.title')),
        isSemantics(label: 'Senza nome', isHeader: true),
      );
      expect(
        tester.getSemantics(_key('auto.editor.eyebrow')).label,
        'Nuova automazione',
      );
      handle.dispose();
    });

    // Su Linux Material stringe pulsanti e chip a 32 px: ogni cosa da
    // toccare resta almeno 40×40, anche con l'ora, il testo di «Altro…» e
    // le frasi aperti, e modificando, con «Attiva».
    testWidgets('ogni bersaglio è almeno 40×40', (tester) async {
      // Misurati uno per uno, non con `MinimumTapTargetGuideline`: quella
      // prende per piccolo un chip che la vista che scorre taglia di
      // qualche pixel, e salta quelli che ne toccano il bordo.
      void expectTargets(List<String> keys) {
        for (final key in keys) {
          final size = tester.getSize(_key('auto.editor.$key'));
          expect(size.height, greaterThanOrEqualTo(40), reason: key);
          expect(size.width, greaterThanOrEqualTo(40), reason: key);
        }
      }

      final fields = ['instruction', 'project', 'name', 'notes'];
      final footer = ['close', 'cancel', 'save'];
      _linuxTheme();
      await _open(tester);
      _expectLinuxTheme(tester, 'auto.editor.schedule.manual');
      expectTargets([
        ..._templateKeys(),
        ..._scheduleChips,
        ...fields,
        ...footer,
      ]);
      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expectTargets(['schedule.time']);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      expectTargets([
        'schedule.text',
        for (var i = 0; i < kSchedulePhrases.length; i++) 'schedule.phrase.$i',
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('l\'ora, il testo di «Altro…» e il menu dei progetti dicono '
        'a cosa servono', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      expect(
        tester.getSemantics(_key('auto.editor.project')).label,
        contains('Su quale progetto'),
      );
      await _tapKey(tester, 'auto.editor.schedule.evening');
      expect(
        tester.getSemantics(_key('auto.editor.schedule.time')).label,
        contains('Ora di «Ogni sera»'),
      );
      await _tapKey(tester, 'auto.editor.schedule.custom');
      expect(
        tester.getSemantics(_key('auto.editor.schedule.text')).label,
        contains('Quando'),
      );
      handle.dispose();
    });

    testWidgets('un modello dice cosa fa nella sua etichetta, non solo nel '
        'suggerimento sotto il puntatore', (tester) async {
      // Su Linux ATK riceve solo etichetta e valore: la descrizione, che
      // stava solo nel suggerimento, a Orca non arrivava.
      final handle = tester.ensureSemantics();
      await _open(tester);
      for (final t in AutomationTemplates.runnable) {
        final node = tester.getSemantics(_key('auto.editor.template.${t.id}'));
        expect(node.label, contains('${t.name}. ${t.description}'));
        expect(node.tooltip, isEmpty);
      }
      handle.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('un modello che hai già lo dice, come nella galleria: la '
        'spunta, «già tra le tue» a vista e nell\'etichetta', (tester) async {
      // La galleria lo segnava e l'editor no: dall'editor una seconda copia
      // partiva alla stessa ora, sulla stessa GPU, senza un avviso.
      final used = AutomationTemplates.runnable.first;
      final free = AutomationTemplates.runnable[1];
      await bench.seed([
        automation(
          'a1',
          name: used.name,
          prompt: used.prompt,
          cron: used.cronSchedule,
        ),
      ]);
      final handle = tester.ensureSemantics();
      await _open(tester);

      Finder inChip(AutomationTemplate t, Finder what) => find.descendant(
        of: _key('auto.editor.template.${t.id}'),
        matching: what,
      );
      Tooltip tipOf(AutomationTemplate t) => tester.widget<Tooltip>(
        find
            .ancestor(
              of: _key('auto.editor.template.${t.id}'),
              matching: find.byType(Tooltip),
            )
            .first,
      );

      // Il glifo e le parole del chip «Già tra le tue» della galleria.
      expect(inChip(used, find.byIcon(AppIcons.check)), findsOneWidget);
      expect(
        inChip(used, find.byIcon(automationTemplateGlyph(used))),
        findsNothing,
      );
      expect(
        inChip(used, find.textContaining('già tra le tue')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(_key('auto.editor.template.${used.id}')).label,
        '${used.name}, già tra le tue. ${used.description}',
      );
      expect(
        tipOf(used).message,
        'Ce l\'hai già: una seconda copia partirebbe alla stessa ora.',
      );

      // Gli altri come prima: il loro glifo, la descrizione sotto il
      // puntatore.
      expect(inChip(free, find.byIcon(AppIcons.check)), findsNothing);
      expect(inChip(free, find.textContaining('già tra le tue')), findsNothing);
      expect(
        tester.getSemantics(_key('auto.editor.template.${free.id}')).label,
        '${free.name}. ${free.description}',
      );
      expect(tipOf(free).message, free.description);
      handle.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    // «Partirebbe alla stessa ora» solo se una tua la farebbe davvero: col
    // nome o l'istruzione del modello, attiva, con un'istruzione, e alla sua
    // ora. Prima bastava il nome, anche di una in pausa o spostata a un'altra
    // ora; poi bastava anche una senza istruzione, che non parte mai.
    final checkup = AutomationTemplates.runnable.first;
    for (final (why, mine, tip) in [
      (
        'in pausa, con un\'altra istruzione e a un\'altra ora',
        automation(
          'a1',
          name: checkup.name,
          prompt: 'un\'altra istruzione',
          cron: '0 22 * * 3',
          active: false,
        ),
        'Ce l\'hai già tra le tue.',
      ),
      (
        'in pausa, con la sua istruzione e alla sua ora',
        automation(
          'a1',
          name: checkup.name,
          prompt: checkup.prompt,
          cron: checkup.cronSchedule,
          active: false,
        ),
        'Ce l\'hai già tra le tue.',
      ),
      for (final (empty, prompt) in [
        ('senza istruzione', null),
        ('con l\'istruzione vuota', ''),
        ('con l\'istruzione di soli spazi', '   '),
      ])
        (
          'attiva e alla sua ora, ma $empty',
          automation(
            'a1',
            name: checkup.name,
            prompt: prompt,
            cron: checkup.cronSchedule,
          ),
          'Ce l\'hai già tra le tue.',
        ),
      (
        'attiva, con la sua istruzione e alla sua ora',
        automation(
          'a1',
          name: 'Il mio controllo',
          prompt: checkup.prompt,
          cron: '0 8 * * *',
        ),
        'Ce l\'hai già: una seconda copia partirebbe alla stessa ora.',
      ),
      (
        'attiva, ma a un\'altra ora',
        automation(
          'a1',
          name: 'Il mio controllo',
          prompt: checkup.prompt,
          cron: '0 10 * * *',
        ),
        'Ce l\'hai già tra le tue.',
      ),
    ]) {
      testWidgets('un modello che hai già, $why: «$tip»', (tester) async {
        await bench.seed([mine]);
        await _open(tester);
        final tooltip = tester.widget<Tooltip>(
          find
              .ancestor(
                of: _key('auto.editor.template.${checkup.id}'),
                matching: find.byType(Tooltip),
              )
              .first,
        );
        expect(tooltip.message, tip);
        expect(tooltip.excludeFromSemantics, isTrue);
      });
    }

    testWidgets('«· già tra le tue» resta a 4,5:1 sul modello col fuoco della '
        'tastiera', (tester) async {
      // Al 66 %, sotto il velo del fuoco al 20 %, scendeva a 4,3:1.
      await bench.seed([automation('a1', name: checkup.name)]);
      await _open(tester);
      final chip = _key('auto.editor.template.${checkup.id}');
      final rest = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.05),
        HudTheme.background,
      );
      final veil = tester.widget<TextButton>(chip).style!.overlayColor!.resolve(
        const {WidgetState.focused},
      )!;
      final focused = Color.alphaBlend(veil, rest);
      final label = tester.widget<Text>(
        find.descendant(of: chip, matching: find.byType(Text)),
      );
      final clause = (label.textSpan! as TextSpan).children!.single as TextSpan;
      expect(clause.text, ' · già tra le tue');
      final ink = clause.style!.color!;
      expect(
        contrastRatio(Color.alphaBlend(ink, focused), focused),
        greaterThanOrEqualTo(4.5),
      );
      // Più tenue del nome, che resta la cosa da leggere.
      expect(ink.a, lessThan(AutomationInk.title.a));
    });

    testWidgets(
      'i sei chip di «Quando» sono radio: uno solo scelto, nessuno un '
      'pulsante, e il fuoco si sente',
      (tester) async {
        // ATK prendeva i ChoiceChip per pulsanti: Orca non diceva mai quale
        // «Quando» era scelto.
        final handle = tester.ensureSemantics();
        await _open(tester);
        await _tapKey(tester, 'auto.editor.schedule.evening');

        SemanticsData chip(SchedulePreset p) => tester
            .getSemantics(_key('auto.editor.schedule.${p.name}'))
            .getSemanticsData();
        for (final p in SchedulePreset.values) {
          final data = chip(p);
          final flags = data.flagsCollection;
          expect(data.label, schedulePresetLabel(p), reason: p.name);
          expect(flags.isInMutuallyExclusiveGroup, isTrue, reason: p.name);
          expect(
            flags.isChecked,
            p == SchedulePreset.evening
                ? CheckedState.isTrue
                : CheckedState.isFalse,
            reason: p.name,
          );
          expect(flags.isButton, isFalse, reason: p.name);
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: p.name);
        }
        expect(
          SchedulePreset.values.where(
            (p) => chip(p).flagsCollection.isChecked == CheckedState.isTrue,
          ),
          hasLength(1),
        );

        // Il fuoco della tastiera arriva al chip anche per il lettore.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final chipNode = tester
            .widget<ChoiceChip>(_key('auto.editor.schedule.hourly'))
            .focusNode!;
        chipNode.requestFocus();
        await tester.pumpAndSettle();
        expect(
          chip(SchedulePreset.hourly).flagsCollection.isFocused,
          Tristate.isTrue,
        );

        // Il gesto del lettore sceglie, come un tocco.
        tester.semantics.tap(
          find.semantics.byLabel(schedulePresetLabel(SchedulePreset.hourly)),
        );
        await tester.pumpAndSettle();
        expect(_chosen(tester, SchedulePreset.hourly), isTrue);
        handle.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });

  group('misure', () {
    testWidgets('da 600 px è un dialogo, col riepilogo accanto al modulo', (
      tester,
    ) async {
      await _open(tester);
      expect(_key('auto.editor.dialog'), findsOneWidget);
      final field = tester.getRect(_key('auto.editor.instruction'));
      final summary = tester.getRect(_key('auto.editor.summary'));
      expect(summary.left, greaterThan(field.right));
    });

    testWidgets('sotto i 600 px è una pagina intera, col riepilogo sotto', (
      tester,
    ) async {
      final closed = await _open(tester, size: const Size(560, 900));
      expect(_key('auto.editor.dialog'), findsNothing);
      expect(_key('auto.editor'), findsOneWidget);
      expect(tester.getRect(_key('auto.editor')).width, 560);

      await _type(tester, 'auto.editor.instruction', _instruction);
      await tester.ensureVisible(_key('auto.editor.summary'));
      await tester.pumpAndSettle();
      final field = tester.getRect(_key('auto.editor.instruction'));
      final summary = tester.getRect(_key('auto.editor.summary'));
      expect(summary.top, greaterThan(field.bottom));

      await _tapKey(tester, 'auto.editor.save');
      expect(closed.saved, isNotNull);
    });

    testWidgets('il dialogo segue la finestra che cambia misura mentre è '
        'aperto', (tester) async {
      await _open(tester, size: const Size(900, 700));
      expect(tester.getSize(_key('auto.editor')), const Size(852, 652));

      // La finestra si allarga: il dialogo arriva alla sua misura piena.
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(_key('auto.editor')), const Size(1040, 760));
    });

    testWidgets('il modulo dice che scorre: la barra sempre visibile, e il '
        'filo del piede più chiaro finché sotto c\'è altro', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);

      final bar = tester.widget<Scrollbar>(
        find
            .ancestor(
              of: _key('auto.editor.form'),
              matching: find.byType(Scrollbar),
            )
            .first,
      );
      expect(bar.thumbVisibility, isTrue);
      expect(_formScroll(tester).extentAfter, greaterThan(0));
      expect(_footerEdge(tester), AutomationInk.edge);

      final position = _formScroll(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(_footerEdge(tester), Colors.white.withValues(alpha: 0.08));

      position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(_footerEdge(tester), AutomationInk.edge);
    });

    testWidgets('le sfumature seguono la vista: cambiano quando cambia cosa '
        'c\'è sopra o sotto, e solo allora', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await _open(tester, original: a);
      ShaderCallback fade() => tester
          .widget<ShaderMask>(
            find
                .ancestor(
                  of: _key('auto.editor.form'),
                  matching: find.byType(ShaderMask),
                )
                .first,
          )
          .shaderCallback;
      final position = _formScroll(tester);

      // In cima: niente sopra, altro sotto.
      final top = fade();
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      // A metà: altro sopra e sotto. Una sfumatura diversa (per `==`, come
      // la confronta la maschera), perché la maschera si ridisegni: un
      // metodo passato com'era resta uguale a sé stesso, e la maschera
      // teneva la sfumatura di prima.
      final middle = fade();
      expect(middle, isNot(equals(top)));
      position.jumpTo(position.maxScrollExtent / 2 + 10);
      await tester.pumpAndSettle();
      expect(fade(), equals(middle));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(fade(), isNot(equals(middle)));
    });

    testWidgets('a una colonna, la stessa barra sempre visibile', (
      tester,
    ) async {
      await _open(tester, size: const Size(560, 900));
      final bar = tester.widget<Scrollbar>(
        find
            .ancestor(
              of: _key('auto.editor.form'),
              matching: find.byType(Scrollbar),
            )
            .first,
      );
      expect(bar.thumbVisibility, isTrue);
      expect(_footerEdge(tester), AutomationInk.edge);
    });

    testWidgets('a schermo intero Esc chiude lo stesso, e chiede se c\'è '
        'qualcosa da perdere', (tester) async {
      final closed = await _open(tester, size: const Size(560, 900));
      await _type(tester, 'auto.editor.instruction', 'mezza idea');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await _tapKey(tester, 'auto.editor.discard.confirm');
      expect(closed.closed, isTrue);
      expect(_key('auto.editor'), findsNothing);
    });
  });

  // Il «Risparmio energia» spegne le animazioni come il movimento ridotto del
  // sistema, e si legge in tre posti: all'apertura, sopra l'editor
  // (ProviderScope.containerOf), nei chip e nelle domande. Prima nessuna
  // prova lo accendeva: togliendolo da tutti e tre la suite restava verde.
  group('il risparmio energia e il movimento ridotto', () {
    const powerSave = ExtendedAppSettings(powerSaveEnabled: true);

    Duration entrance(WidgetTester tester) =>
        ModalRoute.of(tester.element(_key('auto.editor')))!.transitionDuration;

    /// [what] è comparso tutto, senza dissolvenza, un fotogramma dopo il
    /// gesto che lo apre.
    void expectStill(WidgetTester tester, Finder what) {
      final fades = tester.widgetList<FadeTransition>(
        find.ancestor(of: what, matching: find.byType(FadeTransition)),
      );
      expect(fades, isNotEmpty);
      for (final fade in fades) {
        expect(fade.opacity.value, 1);
      }
    }

    testWidgets('di base il dialogo entra animato', (tester) async {
      // La misura delle prove qui sotto: senza niente di ridotto, l'entrata
      // dura.
      await _open(tester);
      expect(entrance(tester), greaterThan(Duration.zero));
    });

    testWidgets('di base, a schermo intero, la pagina entra animata', (
      tester,
    ) async {
      await _open(tester, size: const Size(560, 900));
      expect(entrance(tester), greaterThan(Duration.zero));
    });

    for (final (why, settings, reduce) in [
      ('col risparmio energia', powerSave, false),
      ('col movimento ridotto', null, true),
    ]) {
      testWidgets('$why il dialogo entra senza animazione', (tester) async {
        await _open(tester, settings: settings, reduceMotion: reduce);
        expect(entrance(tester), Duration.zero);
      });

      testWidgets('$why la pagina intera entra senza animazione', (
        tester,
      ) async {
        await _open(
          tester,
          size: const Size(560, 900),
          settings: settings,
          reduceMotion: reduce,
        );
        expect(_key('auto.editor.dialog'), findsNothing);
        expect(entrance(tester), Duration.zero);
      });
    }

    testWidgets('col risparmio energia i chip cambiano scelta senza '
        'dissolvenza', (tester) async {
      await _open(tester, settings: powerSave);
      for (final p in SchedulePreset.values) {
        expect(
          tester
              .widget<ChoiceChip>(_key('auto.editor.schedule.${p.name}'))
              .chipAnimationStyle,
          kStillChips,
          reason: p.name,
        );
      }
    });

    for (final (why, settings, reduce) in [
      ('col movimento ridotto', null, true),
      ('col risparmio energia', powerSave, false),
    ]) {
      testWidgets('$why «Su quale progetto» si apre tutto, subito, come il '
          'menu ⋯ delle righe', (tester) async {
        // Prima era il menu di DropdownButtonFormField: 300 ms e le voci che
        // comparivano una dopo l'altra, uguali col movimento ridotto, col
        // risparmio energia e senza. L'ultimo popup animato dell'area.
        final home = Platform.environment['HOME'] ?? '/home/test';
        await _open(
          tester,
          settings: settings,
          reduceMotion: reduce,
          projects: [
            WorkspaceProject(
              name: 'rete7',
              path: '$home/sviluppo/rete7',
              hasLib: true,
            ),
          ],
        );
        await tester.ensureVisible(_key('auto.editor.project'));
        await tester.pumpAndSettle();
        await tester.tap(_key('auto.editor.project'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        final item = find.byKey(const ValueKey('auto.editor.project.sandbox'));
        expect(item, findsWidgets);
        final route = ModalRoute.of(tester.element(item.last))!;
        expect(route.animation!.status, AnimationStatus.completed);
        for (final fade in tester.widgetList<FadeTransition>(
          find.ancestor(of: item.last, matching: find.byType(FadeTransition)),
        )) {
          expect(fade.opacity.value, 1);
        }
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
      });
    }

    testWidgets('col risparmio energia «Sostituire…» compare senza '
        'dissolvenza', (tester) async {
      await _open(tester, settings: powerSave);
      await _type(tester, 'auto.editor.instruction', 'la mia istruzione');
      final template = AutomationTemplates.runnable.first;
      await tester.tap(_key('auto.editor.template.${template.id}'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expectStill(tester, find.text('Sostituire quello che hai scritto?'));
      await tester.pumpAndSettle();
    });

    testWidgets('col risparmio energia «Scartare le modifiche?» compare '
        'senza dissolvenza', (tester) async {
      await _open(tester, settings: powerSave);
      await _type(tester, 'auto.editor.instruction', 'mezza idea');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expectStill(tester, find.text('Scartare le modifiche?'));
      await tester.pumpAndSettle();
    });
  });

  group('aspetto', () {
    testWidgets('il fuoco di ogni campo è l\'anello viola tenue di 2 px; il '
        'rosso resta a un campo che non va, 1,5 px a riposo e 2 col fuoco', (
      tester,
    ) async {
      await _open(tester);
      for (final key in [
        'auto.editor.instruction',
        'auto.editor.name',
        'auto.editor.notes',
      ]) {
        _expectVioletFocus(_decorationIn(tester, _key(key)), key);
      }
      _expectVioletFocus(
        tester.widget<InputDecorator>(_projectField()).decoration,
        'auto.editor.project',
      );
      await _tapKey(tester, 'auto.editor.schedule.evening');
      _expectVioletFocus(
        _decorationIn(tester, _key('auto.editor.schedule.time')),
        'auto.editor.schedule.time',
      );
      await _tapKey(tester, 'auto.editor.schedule.custom');
      _expectVioletFocus(
        _decorationIn(tester, _key('auto.editor.schedule.text')),
        'auto.editor.schedule.text',
      );

      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      _expectDangerEdges(
        _decorationIn(tester, _key('auto.editor.schedule.text')),
        'auto.editor.schedule.text',
      );
      await _tapKey(tester, 'auto.editor.schedule.morning');
      await _type(tester, 'auto.editor.schedule.time', '25');
      _expectDangerEdges(
        _decorationIn(tester, _key('auto.editor.schedule.time')),
        'auto.editor.schedule.time',
      );
    });

    testWidgets('i pulsanti del piede hanno gli angoli 7 dell\'area: '
        '«Annulla» è il pulsante che rinuncia, il primario un rettangolo come '
        '«Nuova automazione», non una pillola', (tester) async {
      await _open(tester);
      final cancel = tester
          .widget<ButtonStyleButton>(_key('auto.editor.cancel'))
          .style!;
      _expectSameButton(cancel, AutomationInk.dismiss());
      expect(cancel.foregroundColor!.resolve(const {}), AutomationInk.body);

      final save = _primary(tester).style!;
      for (final (name, style) in [('cancel', cancel), ('save', save)]) {
        final shape = style.shape!.resolve(const {})! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(7), reason: name);
      }
      // Il resto del primario com'era.
      const off = {WidgetState.disabled};
      expect(
        save.backgroundColor!.resolve(off),
        HudTheme.accent.withValues(alpha: 0.30),
      );
      expect(
        save.foregroundColor!.resolve(off),
        Colors.white.withValues(alpha: 0.6),
      );
      expect(save.minimumSize!.resolve(const {}), const Size(64, 40));
      expect(save.visualDensity, VisualDensity.standard);
      expect(
        save.side!.resolve(const {WidgetState.focused}),
        const BorderSide(color: HudTheme.violetSoft, width: 2),
      );
    });

    testWidgets('«✕» ha gli angoli e i veli dell\'area, come quello dello '
        'storico: non il cerchio di Material', (tester) async {
      await _open(tester);
      final style = tester.widget<IconButton>(_key('auto.editor.close')).style!;
      final shape = style.shape!.resolve(const {})!;
      expect(shape, isA<RoundedRectangleBorder>());
      expect(
        (shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(7),
      );
      expect(
        style.overlayColor!.resolve(const {WidgetState.hovered}),
        Colors.white.withValues(alpha: 0.08),
      );
      expect(
        style.overlayColor!.resolve(const {WidgetState.pressed}),
        Colors.white.withValues(alpha: 0.14),
      );
      // Il fuoco dell'area: il velo al 20 % e l'anello viola tenue.
      expect(
        style.overlayColor!.resolve(const {WidgetState.focused}),
        Colors.white.withValues(alpha: 0.20),
      );
      expect(
        style.side!.resolve(const {WidgetState.focused}),
        const BorderSide(color: HudTheme.violetSoft, width: 2),
      );
      final size = tester.getSize(_key('auto.editor.close'));
      expect(size.width, greaterThanOrEqualTo(40));
      expect(size.height, greaterThanOrEqualTo(40));
      final glyph = tester.widget<Icon>(
        find.descendant(
          of: _key('auto.editor.close'),
          matching: find.byIcon(AppIcons.close),
        ),
      );
      expect(glyph.color, AutomationInk.body);
    });

    testWidgets('col testo al doppio i glifi crescono con le parole: ✕ a 36, '
        'i chip di «Quando» a 32, la croce dell\'errore a 28', (tester) async {
      await _open(tester, textScale: 2, size: const Size(1100, 760));
      Size glyph(Finder of, IconData icon) =>
          tester.getSize(find.descendant(of: of, matching: find.byIcon(icon)));

      expect(
        glyph(_key('auto.editor.close'), AppIcons.close),
        const Size(36, 36),
      );
      // Il pulsante cresce con lei, 8 per lato, come la ✕ dello storico.
      expect(tester.getSize(_key('auto.editor.close')), const Size(52, 52));
      final template = AutomationTemplates.runnable.first;
      expect(
        glyph(
          _key('auto.editor.template.${template.id}'),
          automationTemplateGlyph(template),
        ),
        const Size(32, 32),
      );
      expect(
        glyph(_key('auto.editor.save'), AppIcons.check),
        const Size(32, 32),
      );
      for (final p in SchedulePreset.values) {
        expect(
          glyph(_key('auto.editor.schedule.${p.name}'), schedulePresetIcon(p)),
          const Size(32, 32),
          reason: p.name,
        );
      }
      // Il glifo davanti alla scelta di «Su quale progetto», e la freccia
      // del menu in fondo: prima restava a 18, accanto a parole di 28.
      expect(
        tester.getSize(
          find
              .descendant(
                of: _projectField(),
                matching: find.byIcon(AppIcons.flaskConical),
              )
              .first,
        ),
        const Size(32, 32),
      );
      expect(
        glyph(_key('auto.editor.project'), AppIcons.chevronDown),
        const Size(36, 36),
      );

      await _type(tester, 'auto.editor.instruction', _instruction);
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
      expect(
        glyph(find.byType(ScheduleErrorLine), AppIcons.xCircle),
        const Size(28, 28),
      );
      expect(
        tester.getSize(_key('auto.editor.reason.glyph')),
        const Size(28, 28),
      );
    });

    // La freccia di «Su quale progetto» cresce col testo senza allungare il
    // campo: sul tema compatto di Linux resta alto 48, e 58 col testo al
    // doppio, come prima che la freccia crescesse.
    for (final (scale, height) in const [(1.0, 48.0), (2.0, 58.0)]) {
      testWidgets(
        'su Linux «Su quale progetto» resta alto ${height.toInt()} col testo '
        'a ${scale.toInt()}×, con la freccia dentro',
        (tester) async {
          _linuxTheme();
          await _open(tester, textScale: scale, size: const Size(1100, 760));
          _expectLinuxTheme(tester, 'auto.editor.project');
          final field = tester.getSize(_key('auto.editor.project'));
          expect(field.height, height);
          final chevron = tester.getSize(
            find.descendant(
              of: _key('auto.editor.project'),
              matching: find.byIcon(AppIcons.chevronDown),
            ),
          );
          expect(chevron.height, lessThan(field.height));
          if (scale == 2) expect(chevron, const Size(36, 36));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );
    }
  });
}
