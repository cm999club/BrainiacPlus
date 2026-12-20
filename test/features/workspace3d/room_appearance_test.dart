// L'aspetto degli oggetti della stanza (piano 2026-11-12, task 6): «Colore…»
// coi colori naturali prima e la luce propria, il tasto C che gira solo
// sui naturali, e «Scritta…» disegnata sopra l'oggetto e letta da Orca.
import 'dart:math' as math;

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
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
import 'fake_live_metrics.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

const rete7 = '/ws/rete7';

const ricercaRef = AgentRef(
  kind: AgentRefKind.project,
  projectPath: rete7,
  agentId: 'ricerca',
);

final cube = SceneEntity(
  id: 'cubo',
  name: 'Cubo',
  components: const [
    Placement(pos: Vec3(-2.5, 0.25, 2.5)),
    Shape(),
  ],
);

final station = SceneEntity(
  id: 'postazione',
  name: 'postazione',
  components: [
    const Placement(pos: Vec3(0, 0.9, 2.5)),
    Workstation(agent: ricercaRef, body: BodySpec.forAgent(ricercaRef)),
  ],
);

WorkspaceLoad roomWith(List<SceneEntity> entities) {
  var state = WorkspaceState.empty;
  for (final e in entities) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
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
    WidgetTester tester,
    List<SceneEntity> entities, {
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1280, 900);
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
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(roomWith(entities)),
        ),
        projectAgentsProvider.overrideWith(
          (ref, path) async => path == rete7
              ? ProjectAgentListing(
                  projectExists: true,
                  agents: const [
                    ProjectAgent(id: 'ricerca', name: 'Ricerca', role: 'Cerca'),
                  ],
                )
              : ProjectAgentListing(projectExists: true),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        ...extra,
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

  /// Sceglie [id] dall'Elenco, per la barra.
  Future<void> choose(WidgetTester tester, String id) async {
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.$id');
  }

  String? status(WidgetTester tester) {
    final f = find.byKey(const ValueKey('workspace3d.status'));
    if (f.evaluate().isEmpty) return null;
    return tester.widget<Text>(f).data;
  }

  SceneEntity entity(ProviderContainer c, String id) =>
      c.read(workspaceSceneProvider).scene.entities[id]!;

  FakeWorkspaceStore storeOf(ProviderContainer c) =>
      c.read(workspaceStoreProvider) as FakeWorkspaceStore;

  /// Gli annunci per chi legge lo schermo, nell'ordine.
  List<String> listen(WidgetTester tester) {
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map;
        if (m['type'] == 'announce') {
          heard.add((m['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    return heard;
  }

  group('«Colore…»', () {
    testWidgets('una scelta fatta si legge: parole bianche su viola, la '
        'spunta al posto del segno, mai sopra', (tester) async {
      await pumpRoom(tester, [cube]);
      await choose(tester, 'cubo');
      await tapKey(tester, 'workspace3d.edit.color');
      await tapKey(tester, 'workspace3d.color.violet');
      await tapKey(tester, 'workspace3d.color.glow.25');
      for (final key in [
        'workspace3d.color.violet',
        'workspace3d.color.glow.25',
      ]) {
        final chip = tester.widget<ChoiceChip>(find.byKey(ValueKey(key)));
        expect(chip.selected, isTrue, reason: key);
        // Dal guscio dei dialoghi (2026-11-13): la spunta Lucide prende il
        // posto del segno, e quella disegnata da Material non c'è.
        expect((chip.avatar! as Icon).icon, AppIcons.check, reason: key);
        expect(chip.showCheckmark, isFalse, reason: key);
        expect(chip.selectedColor, HudTheme.violet);
        expect(chip.labelStyle?.color, Colors.white);
      }
      // Bianco su viola: almeno 4,5:1.
      double lum(Color c) {
        double ch(double v) => v <= 0.03928
            ? v / 12.92
            : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
        return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
      }

      expect(1.05 / (lum(HudTheme.violet) + 0.05), greaterThan(4.5));
      // Quelle non scelte tengono il loro segno.
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('workspace3d.color.glow.50')),
            )
            .avatar,
        isNotNull,
      );
    });

    testWidgets('prima i colori naturali, poi quelli che dicono uno stato; '
        'viola + luce 50 % → un solo Finish, Ctrl+Z lo riporta', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [cube]);
      final heard = listen(tester);
      await choose(tester, 'cubo');
      final ops = storeOf(c).logged.length;

      await tapKey(tester, 'workspace3d.edit.color');
      expect(find.text('Colore di «Cubo»'), findsOneWidget);
      for (final t in [...kNaturalFinishes, ...kStateFinishes]) {
        expect(
          find.byKey(ValueKey('workspace3d.color.${t.name}')),
          findsOneWidget,
        );
      }
      expect(find.text('COLORI DI STATO'), findsOneWidget);
      // I naturali vengono prima: viola sta sopra ambra.
      expect(
        tester
            .getRect(find.byKey(const ValueKey('workspace3d.color.violet')))
            .top,
        lessThan(
          tester
              .getRect(find.byKey(const ValueKey('workspace3d.color.amber')))
              .top,
        ),
      );

      await tapKey(tester, 'workspace3d.color.violet');
      await tapKey(tester, 'workspace3d.color.glow.50');
      expect(
        heard,
        containsAll(['Scelto: viola.', 'Scelto: luce propria 50 %.']),
      );
      // Niente cambia finché non si applica.
      expect(entity(c, 'cubo').get<Finish>(), isNull);
      await tapKey(tester, 'workspace3d.color.apply');

      expect(
        entity(c, 'cubo').get<Finish>(),
        const Finish(token: HudToken.violet, emissive: 0.5),
      );
      expect(storeOf(c).logged.length, ops + 1);
      expect(storeOf(c).logged.last['author'], 'user');
      expect(
        status(tester),
        'Colore di «Cubo»: viola, luce propria 50 %. '
        'Ctrl+Z la riporta com\'era.',
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(entity(c, 'cubo').get<Finish>(), isNull);
    });

    testWidgets('lo stesso colore non è una modifica; «Annulla» nemmeno', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [cube]);
      await choose(tester, 'cubo');
      final ops = storeOf(c).logged.length;

      await tapKey(tester, 'workspace3d.edit.color');
      await tapKey(tester, 'workspace3d.color.indigo');
      await tapKey(tester, 'workspace3d.color.apply');
      expect(storeOf(c).logged.length, ops);

      await tapKey(tester, 'workspace3d.edit.color');
      await tapKey(tester, 'workspace3d.color.ok');
      await tapKey(tester, 'workspace3d.color.cancel');
      expect(storeOf(c).logged.length, ops);
      expect(entity(c, 'cubo').get<Finish>(), isNull);
    });

    testWidgets('si apre col focus sul colore di oggi; Ctrl+Invio applica; '
        'Esc dopo una scelta chiede (piano dei dialoghi, task 3)', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [
        cube.withComponent(const Finish(token: HudToken.accent)),
      ]);
      await choose(tester, 'cubo');
      final ops = storeOf(c).logged.length;
      await tapKey(tester, 'workspace3d.edit.color');

      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(
        focused.findAncestorWidgetOfExactType<ChoiceChip>()?.key,
        const ValueKey('workspace3d.color.accent'),
      );
      // Il riassunto si legge sul campione, non è una riga in più.
      expect(
        find.byKey(const ValueKey('workspace3d.color.summary')),
        findsNothing,
      );

      // Una scelta, poi Esc: «Scartare le modifiche?»; «Annulla» lì resta.
      await tapKey(tester, 'workspace3d.color.violet');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Colore di «Cubo»'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('Colore di «Cubo»'), findsNothing);
      expect(
        entity(c, 'cubo').get<Finish>(),
        const Finish(token: HudToken.violet),
      );
      expect(storeOf(c).logged.length, ops + 1);
    });

    testWidgets('C gira solo fra i colori naturali e «notte»: mai ambra, '
        'verde o rosso', (tester) async {
      final c = await pumpRoom(tester, [cube]);
      await choose(tester, 'cubo');
      final seen = <HudToken>[];
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await settle(tester);
        seen.add(entity(c, 'cubo').get<Finish>()!.token);
      }
      expect(seen, [
        HudToken.violet,
        HudToken.violetSoft,
        HudToken.panel,
        HudToken.accent,
        HudToken.indigo,
      ]);
      expect(seen.toSet().intersection(kStateFinishes.toSet()), isEmpty);
    });

    testWidgets('C su un colore di stato torna ai naturali, e la luce resta', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [
        cube.withComponent(const Finish(token: HudToken.amber, emissive: 0.25)),
      ]);
      await choose(tester, 'cubo');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await settle(tester);
      expect(
        entity(c, 'cubo').get<Finish>(),
        const Finish(token: HudToken.accent, emissive: 0.25),
      );
    });
  });

  group('«Scritta…»', () {
    testWidgets('«Libri» → Label3d, disegnata sopra il cubo e letta da Orca; '
        '«Togli la scritta» la toglie', (tester) async {
      final handle = tester.ensureSemantics();
      final c = await pumpRoom(tester, [cube]);
      await choose(tester, 'cubo');

      await tapKey(tester, 'workspace3d.edit.more');
      expect(find.text('Scritta…'), findsOneWidget);
      await tapKey(tester, 'workspace3d.edit.label');
      final field = find.byKey(const ValueKey('workspace3d.labeleditor.field'));
      expect(field, findsOneWidget);
      // Senza scritta non c'è niente da togliere.
      expect(
        find.byKey(const ValueKey('workspace3d.labeleditor.remove')),
        findsNothing,
      );
      await tester.enterText(field, '  Li\tbri ');
      await tapKey(tester, 'workspace3d.labeleditor.apply');

      expect(entity(c, 'cubo').get<Label3d>(), const Label3d('Libri'));
      expect(
        status(tester),
        'Scritta su «Cubo»: «Libri». Ctrl+Z la riporta com\'era.',
      );
      expect(find.byKey(const ValueKey('workspace3d.label.cubo')), findsOne);
      expect(find.bySemanticsLabel('Libri'), findsOneWidget);
      // Si vede: ha la sua misura sullo schermo.
      final label = tester.getRect(
        find.byKey(const ValueKey('workspace3d.label.cubo')),
      );
      expect(label.width, greaterThan(20));

      // L'Elenco la dice sotto il nome.
      await tapKey(tester, 'workspace3d.list');
      expect(find.text('cubo · «Libri»'), findsOneWidget);
      await tester.tap(findTooltip('Chiudi (Esc)'));
      await tester.pumpAndSettle();

      await tapKey(tester, 'workspace3d.edit.more');
      await tapKey(tester, 'workspace3d.edit.label');
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('workspace3d.labeleditor.field')),
            )
            .controller!
            .text,
        'Libri',
      );
      await tapKey(tester, 'workspace3d.labeleditor.remove');
      expect(entity(c, 'cubo').get<Label3d>(), isNull);
      expect(
        status(tester),
        'Scritta tolta da «Cubo». Ctrl+Z la riporta com\'era.',
      );
      expect(
        find.byKey(const ValueKey('workspace3d.label.cubo')),
        findsNothing,
      );
      handle.dispose();
    });

    testWidgets('vuota non si conferma, e il pulsante spento dice perché', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [cube]);
      await choose(tester, 'cubo');
      await tapKey(tester, 'workspace3d.edit.more');
      await tapKey(tester, 'workspace3d.edit.label');
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.labeleditor.field')),
        '   ',
      );
      await tester.pump();
      final apply = find.descendant(
        of: find.byKey(const ValueKey('workspace3d.labeleditor.apply')),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(tester.widget<ButtonStyleButton>(apply).onPressed, isNull);
      expect(
        findTooltip('Scrivi qualcosa da mettere sopra l\'oggetto'),
        findsOneWidget,
      );
      expect(entity(c, 'cubo').get<Label3d>(), isNull);
    });

    testWidgets('con un valore vivo le due scritte stanno una sopra l\'altra, '
        'il valore vivo sopra', (tester) async {
      final handle = tester.ensureSemantics();
      final lamp = SceneEntity(
        id: 'lampada',
        name: 'Lampada',
        components: const [
          Placement(pos: Vec3(2.5, 0.25, 2.5)),
          Shape(),
          Label3d('Scrivania'),
          DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.labelText,
          ),
        ],
      );
      await pumpRoom(
        tester,
        [lamp],
        extra: [
          systemMetricsProvider.overrideWith((ref) => FakeLiveMetrics(38)),
        ],
      );
      await settle(tester);
      final live = tester.getRect(
        find.byKey(const ValueKey('workspace3d.live.lampada')),
      );
      final mine = tester.getRect(
        find.byKey(const ValueKey('workspace3d.label.lampada')),
      );
      expect(live.bottom, lessThanOrEqualTo(mine.top + 0.5));
      expect((live.center.dx - mine.center.dx).abs(), lessThan(1));
      expect(find.bySemanticsLabel('CPU 40 %'), findsOneWidget);
      expect(find.bySemanticsLabel('Scrivania'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('una postazione non prende scritte: niente «Scritta…»', (
      tester,
    ) async {
      final c = await pumpRoom(tester, [station]);
      await tapKey(tester, 'workspace3d.list');
      await tapKey(tester, 'workspace3d.list.move.postazione');
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.edit.label')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.edit.color')),
        findsNothing,
      );
      expect(entity(c, 'postazione').get<Label3d>(), isNull);
    });
  });

  group('parole pure', () {
    test('le palette: naturali (con «notte») e di stato, senza doppioni', () {
      expect(kNaturalFinishes, [...BodySpec.naturalTokens, HudToken.panel]);
      expect(kStateFinishes, [HudToken.amber, HudToken.ok, HudToken.danger]);
      expect({...kNaturalFinishes, ...kStateFinishes}, HudToken.values.toSet());
      expect(kGlowLevels, [0.0, 0.25, 0.5, 1.0]);
    });

    test('il giro veloce di C', () {
      expect(nextNaturalToken(HudToken.indigo), HudToken.violet);
      expect(nextNaturalToken(HudToken.panel), HudToken.accent);
      expect(nextNaturalToken(HudToken.danger), HudToken.accent);
    });

    test('il colore a parole', () {
      expect(finishWords(const Finish()), 'indaco');
      expect(
        finishWords(const Finish(token: HudToken.violet, emissive: 0.5)),
        'viola, luce propria 50 %',
      );
      expect(glowWords(0), 'spenta');
      expect(glowWords(1), '100 %');
    });

    test('il sottotitolo dell\'Elenco: cos\'è, la scritta, il valore vivo', () {
      final e = cube.withComponent(const Label3d('Libri'));
      expect(listSubtitle(e, null), 'cubo · «Libri»');
      expect(
        listSubtitle(
          e,
          const BindingLook(
            target: BindingTarget.labelText,
            level: 4,
            words: 'CPU 40 %',
          ),
        ),
        'cubo · «Libri» — CPU 40 %',
      );
      expect(listSubtitle(cube, null), 'cubo');
    });
  });
}
