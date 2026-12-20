import 'dart:math' as math;

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_panels.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

/// «Valore vivo…» dalla barra di modifica (O6c): un mobile si collega a
/// una lettura dell'app con scelte chiuse, come una modifica della persona
/// che Ctrl+Z annulla; una postazione non si collega.

const rete7 = '/ws/rete7';

SceneEntity cube(
  String id, {
  DataBinding? binding,
  Vec3 pos = const Vec3(2.5, 0.25, 2.5),
}) => SceneEntity(
  id: id,
  name: 'Lampada',
  components: [
    Placement(pos: pos),
    const Shape(),
    ?binding,
  ],
);

WorkspaceLoad roomWith(List<SceneEntity> entities) {
  var state = WorkspaceState.empty;
  for (final e in entities) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

void main() {
  late ShellHandle shell;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) {},
      goHome: () {},
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  Future<ProviderContainer> pumpRoom(
    WidgetTester tester, {
    required FakeWorkspaceStore store,
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(const ExtendedAppSettings(powerSaveEnabled: true)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(store),
        workspaceRandomProvider.overrideWithValue(math.Random(7)),
        projectAgentsProvider.overrideWith(
          (ref, path) async => ProjectAgentListing(projectExists: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Workspace3dScreen()),
      ),
    );
    await settle(tester);
    return container;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
    await tester.pumpAndSettle();
  }

  DataBinding? bindingIn(ProviderContainer c, String id) =>
      c.read(workspaceSceneProvider).scene.entities[id]!.get<DataBinding>();

  String status(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
      .data!;

  ChoiceChip chip(WidgetTester tester, String key) =>
      tester.widget<ChoiceChip>(find.byKey(ValueKey(key)));

  Future<void> undo(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  test('le scelte sono chiuse: sette valori e quattro effetti, a parole', () {
    expect(BindingSource.values.map(bindingSourceName).toList(), [
      'CPU',
      'Memoria',
      'Disco',
      'GPU',
      'Agenti al lavoro',
      'In coda',
      'Il modello genera',
    ]);
    // Piano dei dialoghi (2026-11-13, task 3): gli effetti sono verbi brevi.
    expect(BindingTarget.values.map(bindingTargetName).toList(), [
      'Si abbassa',
      'Si illumina',
      'Appare e sparisce',
      'Mostra il valore',
    ]);
    // Mai la parola della scritta della persona («Altro → Scritta…»).
    expect(
      BindingTarget.values.map(bindingTargetName),
      everyElement(isNot(contains('Scritta'))),
    );
  });

  test('il collegamento in una frase e in breve, con gli estremi veri', () {
    const cpu = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.emissive,
    );
    expect(bindingSentence(cpu), 'Si illumina quanto la CPU, da 0 a 100 %.');
    expect(bindingShort(cpu), 'CPU · si illumina');
    expect(
      bindingSentence(
        const DataBinding(
          source: BindingSource.memory,
          target: BindingTarget.scaleY,
          min: 20,
          max: 80,
        ),
      ),
      'Si abbassa quando la memoria in uso scende, da 20 a 80 %.',
    );
    expect(
      bindingSentence(
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.visible,
        ),
      ),
      'Appare con la CPU e sparisce sotto il 5 % (da 0 a 100 %).',
    );
    expect(
      bindingSentence(
        const DataBinding(
          source: BindingSource.agentsQueued,
          target: BindingTarget.visible,
          min: 0,
          max: 5,
        ),
      ),
      'Appare con i compiti in coda e sparisce sotto 0,25 (da 0 a 5).',
    );
    expect(
      bindingSentence(
        const DataBinding(
          source: BindingSource.gpu,
          target: BindingTarget.labelText,
        ),
      ),
      'Mostra sopra il mobile «GPU» col suo valore.',
    );
    expect(
      bindingShort(
        const DataBinding(
          source: BindingSource.agentsQueued,
          target: BindingTarget.visible,
        ),
      ),
      'In coda · appare e sparisce',
    );
    // Ogni coppia ha la sua frase, che finisce col punto.
    for (final s in BindingSource.values) {
      for (final t in BindingTarget.values) {
        final b = DataBinding(source: s, target: t);
        expect(bindingSentence(b), endsWith('.'), reason: '$s $t');
      }
    }
  });

  test('«Si vede solo se c\'è» promette quello che fa: sparisce sotto un '
      'ventesimo dell\'intervallo, non solo a zero', () {
    final hint = bindingTargetHint(
      BindingTarget.visible,
      binding: const DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.visible,
      ),
    );
    expect(hint, isNot(contains('a zero')));
    expect(hint, contains('sotto un ventesimo'));
    expect(hint, contains('sotto il 5 %'));
  });

  test('la spiegazione di «Appare e sparisce» dice gli estremi del valore '
      'scelto, come la frase sotto (non sempre «da 0 a 100 %»)', () {
    const queued = DataBinding(
      source: BindingSource.agentsQueued,
      target: BindingTarget.visible,
      min: 0,
      max: 5,
    );
    final hint = bindingTargetHint(BindingTarget.visible, binding: queued);
    expect(hint, contains('da 0 a 5: sotto 0,25'));
    expect(hint, isNot(contains('%')));
    expect(bindingSentence(queued), contains('sotto 0,25 (da 0 a 5)'));
    const cpu = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.visible,
      min: 20,
      max: 80,
    );
    expect(
      bindingTargetHint(BindingTarget.visible, binding: cpu),
      contains('da 20 a 80 %: sotto il 23 %'),
    );
    // Senza un valore scelto, solo la regola: nessun numero inventato.
    final bare = bindingTargetHint(BindingTarget.visible);
    expect(bare, contains('sotto un ventesimo'));
    expect(bare, isNot(contains(RegExp(r'\d'))));
  });

  testWidgets('la barra dice a parole se il mobile è collegato, e a cosa, '
      'senza passare sul pulsante', (tester) async {
    const was = DataBinding(
      source: BindingSource.agentsQueued,
      target: BindingTarget.emissive,
      min: 0,
      max: 5,
    );
    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([
          cube('lampada', binding: was),
          cube('dado', pos: const Vec3(-2.5, 0.25, 2.5)),
        ]),
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.edit.bind')),
        matching: find.text('In coda · si illumina'),
      ),
      findsOneWidget,
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.dado');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.edit.bind')),
        matching: find.text('Valore vivo…'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('collegato, Orca sente la frase del collegamento una volta '
      'sola sul pulsante della barra', (tester) async {
    const was = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.emissive,
    );
    final handle = tester.ensureSemantics();
    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(roomWith([cube('lampada', binding: was)])),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    // Quello che Orca riceve per il nodo del pulsante, figli fusi compresi.
    final node = tester
        .getSemantics(find.byKey(const ValueKey('workspace3d.edit.bind')))
        .getSemanticsData();
    final heard = '${node.label} ${node.tooltip} ${node.hint}';
    expect(
      RegExp(RegExp.escape(bindingSentence(was))).allMatches(heard),
      hasLength(1),
      reason: heard,
    );
    expect(heard, contains('Cambia o scollega'));
    // Chi vede ha la frase nel suggerimento.
    expect(
      findTooltip(
        '${bindingSentence(was)} Cambia o scollega il valore '
        'vivo.',
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('«In coda» con «Si illumina» già scelto collega il mobile con '
      'gli estremi di partenza, come una modifica della persona; Ctrl+Z la '
      'toglie', (tester) async {
    final store = FakeWorkspaceStore(roomWith([cube('lampada')]));
    final c = await pumpRoom(tester, store: store);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    await tapKey(tester, 'workspace3d.edit.bind');

    expect(find.text('Valore vivo di «Lampada»'), findsOneWidget);
    // Niente da scollegare, e niente da collegare finché non si sceglie.
    expect(find.byKey(const ValueKey('workspace3d.bind.unlink')), findsNothing);
    ButtonStyleButton apply() => tester.widget<ButtonStyleButton>(
      find
          .descendant(
            of: find.byKey(const ValueKey('workspace3d.bind.apply')),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          )
          .first,
    );
    expect(apply().onPressed, isNull);
    expect(find.text('Scegli un valore: poi «Collega».'), findsOneWidget);
    // L'effetto parte già scelto: quello che sorprende meno.
    expect(chip(tester, 'workspace3d.bind.target.emissive').selected, true);

    await tapKey(tester, 'workspace3d.bind.source.agentsQueued');
    expect(chip(tester, 'workspace3d.bind.source.agentsQueued').selected, true);
    expect(chip(tester, 'workspace3d.bind.source.cpu').selected, false);
    // Gli estremi si dicono, non si indovinano.
    expect(
      find.text('Si illumina quanto i compiti in coda, da 0 a 5.'),
      findsOneWidget,
    );

    await tapKey(tester, 'workspace3d.bind.apply');
    expect(
      bindingIn(c, 'lampada'),
      const DataBinding(
        source: BindingSource.agentsQueued,
        target: BindingTarget.emissive,
        min: 0,
        max: 5,
      ),
    );
    expect(store.logged.last['author'], 'user');
    expect(
      status(tester),
      'Collegato: si illumina quanto i compiti in coda, da 0 a 5. '
      'Ctrl+Z la riporta com\'era.',
    );

    await undo(tester);
    expect(bindingIn(c, 'lampada'), isNull);
  });

  testWidgets('con un collegamento le scelte sono già segnate; «Scollega» '
      'lo toglie e Ctrl+Z lo riporta', (tester) async {
    const was = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.scaleY,
    );
    final store = FakeWorkspaceStore(roomWith([cube('lampada', binding: was)]));
    final c = await pumpRoom(tester, store: store);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    await tapKey(tester, 'workspace3d.edit.bind');

    expect(chip(tester, 'workspace3d.bind.source.cpu').selected, true);
    expect(chip(tester, 'workspace3d.bind.target.scaleY').selected, true);
    expect(
      find.text('Si abbassa quando la CPU scende, da 0 a 100 %.'),
      findsOneWidget,
    );

    await tapKey(tester, 'workspace3d.bind.unlink');
    expect(bindingIn(c, 'lampada'), isNull);
    expect(store.logged.last['author'], 'user');
    expect(status(tester), 'Scollegato. Ctrl+Z la riporta com\'era.');

    await undo(tester);
    expect(bindingIn(c, 'lampada'), was);
  });

  testWidgets('cambiare solo l\'effetto tiene gli estremi del collegamento', (
    tester,
  ) async {
    const was = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.scaleY,
      min: 20,
      max: 80,
    );
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(roomWith([cube('lampada', binding: was)])),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    await tapKey(tester, 'workspace3d.edit.bind');
    await tapKey(tester, 'workspace3d.bind.target.labelText');
    await tapKey(tester, 'workspace3d.bind.apply');
    expect(
      bindingIn(c, 'lampada'),
      const DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.labelText,
        min: 20,
        max: 80,
      ),
    );
    expect(kBindingDefaults[BindingSource.cpu], (min: 0.0, max: 100.0));
  });

  testWidgets('«Chiudi» dopo una scelta chiede, e scartare non cambia niente', (
    tester,
  ) async {
    final store = FakeWorkspaceStore(roomWith([cube('lampada')]));
    final c = await pumpRoom(tester, store: store);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.lampada');
    final logged = store.logged.length;
    await tapKey(tester, 'workspace3d.edit.bind');
    await tapKey(tester, 'workspace3d.bind.source.cpu');
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: findTooltip('Chiudi (Esc)'),
      ),
    );
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Scartare le modifiche?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Valore vivo di «Lampada»'), findsNothing);
    expect(bindingIn(c, 'lampada'), isNull);
    expect(store.logged.length, logged);
  });

  group('il dialogo a scelte (piano dei dialoghi, task 3)', () {
    Future<void> open(WidgetTester tester, String id) async {
      await tapKey(tester, 'workspace3d.list');
      await tapKey(tester, 'workspace3d.list.$id');
      await tapKey(tester, 'workspace3d.edit.bind');
    }

    testWidgets('a 1000 × 700 gli effetti si vedono senza scorrere; «CPU» e '
        'Ctrl+Invio collegano con una op', (tester) async {
      final store = FakeWorkspaceStore(roomWith([cube('lampada')]));
      final c = await pumpRoom(
        tester,
        store: store,
        size: const Size(1000, 700),
      );
      await open(tester, 'lampada');
      final panel = tester.getRect(
        find.byKey(const ValueKey('workspace3d.panel')),
      );
      final actions = tester.getRect(
        find.byKey(const ValueKey('workspace3d.bind.cancel')),
      );
      for (final t in BindingTarget.values) {
        final r = tester.getRect(
          find.byKey(ValueKey('workspace3d.bind.target.${t.name}')),
        );
        expect(r.top, greaterThan(panel.top), reason: t.name);
        // Sopra il filo della riga delle azioni: nel corpo visibile.
        expect(r.bottom, lessThan(actions.top - 8), reason: t.name);
      }
      expect(chip(tester, 'workspace3d.bind.target.emissive').selected, true);
      expect(findTooltip('Scegli prima un valore'), findsOneWidget);
      // Il focus parte dalla prima fonte, non dalla ✕.
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        focused.findAncestorWidgetOfExactType<ChoiceChip>()?.key ??
            (focused.widget is ChoiceChip ? focused.widget.key : null),
        const ValueKey('workspace3d.bind.source.cpu'),
      );

      final logged = store.logged.length;
      await tapKey(tester, 'workspace3d.bind.source.cpu');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('Valore vivo di «Lampada»'), findsNothing);
      expect(
        bindingIn(c, 'lampada'),
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.emissive,
        ),
      );
      expect(store.logged.length, logged + 1);
    });

    testWidgets(
      'collegato: «Scollega» a sinistra col segno rosso, e il Tab va dal '
      'corpo a Scollega, Annulla, Collega, ✕',
      (tester) async {
        const was = DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.emissive,
        );
        await pumpRoom(
          tester,
          store: FakeWorkspaceStore(roomWith([cube('lampada', binding: was)])),
        );
        await open(tester, 'lampada');
        // Cambiato l'effetto, «Collega» si accende (a collegamento uguale è
        // spento, e il Tab lo salta).
        await tapKey(tester, 'workspace3d.bind.target.scaleY');
        final unlink = find.byKey(const ValueKey('workspace3d.bind.unlink'));
        final cancel = find.byKey(const ValueKey('workspace3d.bind.cancel'));
        final apply = find.byKey(const ValueKey('workspace3d.bind.apply'));
        expect(
          tester.getRect(unlink).right,
          lessThan(tester.getRect(cancel).left),
        );
        final unlinkButton = tester.widget<TextButton>(
          find.descendant(of: unlink, matching: find.byType(TextButton)),
        );
        // Il rosso sul segno, le parole bianche: #EF4444 sul pannello sta a
        // 3,77:1, sotto i 4,5:1 del testo.
        expect(
          unlinkButton.style!.foregroundColor!.resolve({}),
          isNot(HudTheme.danger),
        );
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: unlink, matching: find.byType(Icon)),
              )
              .color,
          HudTheme.danger,
        );

        bool inside(Finder f) {
          final ctx = FocusManager.instance.primaryFocus?.context;
          if (ctx == null) return false;
          final target = tester.element(f);
          if (ctx == target) return true;
          var found = false;
          ctx.visitAncestorElements((e) {
            if (e == target) {
              found = true;
              return false;
            }
            return true;
          });
          return found;
        }

        final close = find.byKey(const ValueKey('workspace3d.panel.close'));
        final order = <String>[];
        for (var i = 0; i < 20 && order.length < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final now = inside(unlink)
              ? 'scollega'
              : inside(cancel)
              ? 'annulla'
              : inside(apply)
              ? 'collega'
              : inside(close)
              ? 'chiudi'
              : null;
          if (now != null && (order.isEmpty || order.last != now)) {
            order.add(now);
          }
        }
        expect(order, ['scollega', 'annulla', 'collega', 'chiudi']);
      },
    );

    testWidgets('cambiata la fonte, Esc chiede prima di chiudere', (
      tester,
    ) async {
      const was = DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.emissive,
      );
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([cube('lampada', binding: was)])),
      );
      await open(tester, 'lampada');
      // Senza cambi Esc chiude subito.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Valore vivo di «Lampada»'), findsNothing);
      expect(find.text('Scartare le modifiche?'), findsNothing);

      await tapKey(tester, 'workspace3d.edit.bind');
      await tapKey(tester, 'workspace3d.bind.source.gpu');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Valore vivo di «Lampada»'), findsOneWidget);
      expect(chip(tester, 'workspace3d.bind.source.gpu').selected, true);
    });

    testWidgets('ricollegare a quello che già c\'è non scrive niente', (
      tester,
    ) async {
      const was = DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.emissive,
      );
      final store = FakeWorkspaceStore(
        roomWith([cube('lampada', binding: was)]),
      );
      await pumpRoom(tester, store: store);
      await open(tester, 'lampada');
      final logged = store.logged.length;
      // «Collega» è spento finché non cambia niente, e dice perché.
      final apply = tester.widget<ButtonStyleButton>(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.bind.apply')),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      expect(apply.onPressed, isNull);
      expect(findTooltip(kSameBindingWhy), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.bind.apply')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(store.logged.length, logged);
      expect(find.text('Valore vivo di «Lampada»'), findsOneWidget);
      // Cambiato l'effetto, si accende.
      await tapKey(tester, 'workspace3d.bind.target.scaleY');
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.descendant(
                of: find.byKey(const ValueKey('workspace3d.bind.apply')),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      await tapKey(tester, 'workspace3d.bind.target.emissive');
      await tester.tap(find.byKey(const ValueKey('workspace3d.bind.cancel')));
      await tester.pumpAndSettle();
      expect(store.logged.length, logged);
      // La stanza non dice «Collegato» per niente.
      final said = find.byKey(const ValueKey('workspace3d.status'));
      if (said.evaluate().isNotEmpty) {
        expect(status(tester), isNot(startsWith('Collegato')));
      }
    });
  });

  testWidgets('una postazione non ha «Valore vivo…»', (tester) async {
    const ref = AgentRef(
      kind: AgentRefKind.project,
      projectPath: rete7,
      agentId: 'ricerca',
    );
    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([
          SceneEntity(
            id: 'postazione',
            name: 'postazione',
            components: [
              const Placement(pos: Vec3(0, 0.9, 2.5)),
              Workstation(agent: ref, body: BodySpec.forAgent(ref)),
            ],
          ),
        ]),
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.postazione');
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.edit.bind')), findsNothing);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}
