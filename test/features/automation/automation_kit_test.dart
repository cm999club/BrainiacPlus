// «Strumenti e skill»: la bozza che li tiene, il motore che li passa, la
// scelta nell'editor, il riepilogo e la riga della lista.
import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_kit_options.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_kit_words.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'automation_kit_fixtures.dart';
import 'automation_test_harness.dart';

Automation _with(Object? kit, {String id = 'k1', String name = 'Serate'}) {
  final base = automation(id, name: name);
  return base.copyWith(config: {...base.config, AutomationDraft.kitKey: ?kit});
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  final t = italianL10n;

  group('la bozza', () {
    test('tiene la scelta, avanti e indietro', () {
      final draft = AutomationDraft.from(_with(kitTestKit.toJson()));
      expect(jsonEncode(draft.kit), jsonEncode(kitTestKit));
      final built = draft.build(now: DateTime(2026, 12, 30), id: 'k1');
      expect(
        jsonEncode(built.config[AutomationDraft.kitKey]),
        jsonEncode(kitTestKit),
      );
    });

    test('senza scelta il config resta com\'era', () {
      final draft = AutomationDraft.from(_with(kitTestKit.toJson()));
      final built = draft
          .copyWith(clearKit: true)
          .build(
            now: DateTime(2026, 12, 30),
            id: 'k1',
            original: _with(kitTestKit.toJson()),
          );
      expect(built.config.containsKey(AutomationDraft.kitKey), isFalse);
    });

    test('WhatsApp senza una chat non si salva', () {
      final draft = AutomationDraft.from(
        _with(const WorkKit(whatsapp: KitWhatsapp()).toJson()),
      );
      expect(draft.blockedReason(creating: false), t.akNoChatChosen);
    });
  });

  test('il motore passa la scelta col nome dell\'automazione', () async {
    WorkKit? seen;
    var called = 0;
    final engine = AutomationEngine(
      dispatchToAgent: (prompt, {projectPath, kit}) async {
        seen = kit;
        called++;
        return 'bgtask:1';
      },
    );
    await engine.execute(_with(kitTestKit.toJson()));
    expect(seen!.owner, 'Serate');
    expect(seen!.servers.single.name, 'Agenda del circolo');

    await engine.execute(_with(null));
    expect(seen, isNull);

    // Una scelta che non si legge arriva come tale: la coda la rifiuta.
    await engine.execute(_with('rotta'));
    expect(seen!.readable, isFalse);
    expect(called, 3);
  });

  group('le parole', () {
    test('un fidato che chiede legge da solo, gli altri chiedono sempre', () {
      const kit = WorkKit(
        servers: [
          KitServer(name: 'Calendario', mode: KitServerMode.ask),
          KitServer(name: 'Agenda', mode: KitServerMode.ask),
          KitServer(name: 'Meteo', mode: KitServerMode.auto),
        ],
      );
      final d = kitDuties(kit, (s) => s == 'Calendario', t);
      expect(d.alone, [t.akAloneReads('Calendario'), t.akAloneServer('Meteo')]);
      expect(d.asks, [t.akAsksChange('Calendario'), t.akAsksAny('Agenda')]);
      expect(kitRisks(kit), isEmpty);
      expect(kitRisks(kit.copyWith(whatsapp: const KitWhatsapp())), ['Meteo']);
    });

    test('perché un server non va', () {
      String? why(String name, {List<String>? tools}) => kitServerProblem(
        KitServer(name: name, tools: tools),
        kitTestServers,
        t,
      );
      expect(why('Calendario'), isNull);
      expect(why('Calendario', tools: ['leggi']), isNull);
      expect(why('Calendario', tools: ['sparito']), t.akToolsGone);
      expect(why('Magazzino'), t.akServerDown);
      expect(why('Vecchio blog'), t.akServerOff);
      expect(why('mai visto'), t.akServerGone);
      expect(kitPromptProblem('Magazzino', kitTestServers, t), t.akServerDown);
    });
  });

  group('l\'editor', () {
    late AutomationTestBench bench;
    setUp(() async => bench = await AutomationTestBench.open());
    tearDown(() => bench.close());

    Future<Automation? Function()> open(
      WidgetTester tester,
      Automation original, {
      List<Override>? overrides,
      double textScale = 1,
      Size size = const Size(1280, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Automation? saved;
      await bench.seed([original]);
      await tester.pumpWidget(
        bench.scope(
          extra: overrides ?? kitTestOverrides(),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(automationControllerProvider);
                  return TextButton(
                    onPressed: () => unawaited(
                      ref
                          .read(automationEditorOpenerProvider)
                          .open(context, original: original)
                          .then((a) => saved = a),
                    ),
                    child: const Text('apri'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      return () => saved;
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(_key(key));
      await tester.pumpAndSettle();
      await tester.tap(_key(key));
      await tester.pumpAndSettle();
    }

    WorkKit? kitOf(Automation? a) =>
        WorkKit.fromJson(a?.config[AutomationDraft.kitKey]);

    testWidgets('sceglie un server, una chat e una skill, e li salva', (
      tester,
    ) async {
      final saved = await open(tester, _with(null));
      expect(find.text(t.akNoneNote), findsOneWidget);
      // Senza scelta il riepilogo è quello di prima.
      expect(_key('auto.editor.summary.alone'), findsNothing);

      await tap(tester, 'auto.editor.kit.add.servers');
      await tap(tester, 'auto.kit.server.Agenda del circolo');
      // Non è fra i fidati: di base chiede.
      expect(find.text(t.akModeAskNote), findsOneWidget);
      await tap(tester, 'auto.kit.server.Agenda del circolo.tools');
      await tap(tester, 'auto.kit.tool.Agenda del circolo.cancella_evento');
      await tap(tester, 'auto.kit.tab.whatsapp');
      await tap(tester, 'auto.kit.whatsapp');
      // Senza una chat non si finisce.
      expect(_key('auto.kit.blocked'), findsOneWidget);
      await tap(tester, 'auto.kit.chat.1@g.us');
      expect(_key('auto.kit.blocked'), findsNothing);
      await tap(tester, 'auto.kit.tab.skills');
      await tap(tester, 'auto.kit.skill.file:/progetti/circolo:estrai-serate');
      await tap(tester, 'auto.kit.done');

      expect(_key('auto.editor.kit.whatsapp'), findsOneWidget);
      expect(find.text(t.akOnlyTheseNote), findsOneWidget);
      expect(_key('auto.editor.summary.asks'), findsOneWidget);

      await tap(tester, 'auto.editor.save');
      expect(jsonEncode(kitOf(saved())), jsonEncode(kitTestKit));
    });

    testWidgets('annullare la scelta non cambia niente; il cestino toglie', (
      tester,
    ) async {
      final saved = await open(tester, _with(kitTestKit.toJson()));
      await tap(tester, 'auto.editor.kit.whatsapp');
      await tap(tester, 'auto.kit.whatsapp');
      await tap(tester, 'auto.kit.cancel');
      expect(_key('auto.editor.kit.whatsapp'), findsOneWidget);

      await tap(tester, 'auto.editor.kit.whatsapp.remove');
      expect(_key('auto.editor.kit.whatsapp'), findsNothing);
      await tap(tester, 'auto.editor.kit.server.Agenda del circolo.remove');
      await tap(
        tester,
        'auto.editor.kit.skill.file:/progetti/circolo:estrai-serate.remove',
      );
      await tap(tester, 'auto.editor.save');
      expect(saved(), isNotNull);
      expect(kitOf(saved()), isNull);
    });

    testWidgets('gli strumenti: tutti, qualcuno, nessuno', (tester) async {
      await open(tester, _with(null));
      await tap(tester, 'auto.editor.kit.add.servers');
      await tap(tester, 'auto.kit.server.Calendario');
      // Fidato: di base fa da solo.
      expect(find.text(t.akModeAutoNote), findsOneWidget);
      await tap(tester, 'auto.kit.server.Calendario.tools');
      expect(find.textContaining('(${t.akAllTools})'), findsOneWidget);
      await tap(tester, 'auto.kit.tool.Calendario.crea');
      expect(find.textContaining('(${t.akSomeTools(1)})'), findsOneWidget);
      await tap(tester, 'auto.kit.tool.Calendario.crea');
      expect(find.textContaining('(${t.akAllTools})'), findsOneWidget);
      await tap(tester, 'auto.kit.tool.Calendario.crea');
      await tap(tester, 'auto.kit.tool.Calendario.leggi');
      // Tolto l'ultimo, il server non è più scelto.
      expect(_key('auto.kit.server.Calendario.tools'), findsNothing);
    });

    testWidgets('con WhatsApp un fidato parte da «Ti chiede», e farlo fare '
        'da solo si dice', (tester) async {
      await open(
        tester,
        _with(WorkKit(whatsapp: kitTestKit.whatsapp).toJson()),
      );
      await tap(tester, 'auto.editor.kit.add.servers');
      await tap(tester, 'auto.kit.server.Calendario');
      expect(find.text(t.akModeAskTrustedNote), findsOneWidget);
      await tap(tester, 'auto.kit.server.Calendario.auto');
      await tap(tester, 'auto.kit.done');
      expect(find.text(t.akRisk('Calendario')), findsOneWidget);
    });

    testWidgets('WhatsApp non collegato: lo dice, e non si accende', (
      tester,
    ) async {
      await open(
        tester,
        _with(null),
        overrides: kitTestOverrides(linked: false),
      );
      await tap(tester, 'auto.editor.kit.add.whatsapp');
      expect(find.text(t.akWaNotLinked), findsOneWidget);
      await tap(tester, 'auto.kit.whatsapp');
      expect(_key('auto.kit.whatsapp.write'), findsNothing);
    });

    testWidgets('la ricerca filtra, anche per strumento', (tester) async {
      await open(tester, _with(null));
      await tap(tester, 'auto.editor.kit.add.servers');
      await tester.enterText(_key('auto.kit.search'), 'proponi');
      await tester.pumpAndSettle();
      expect(_key('auto.kit.server.Agenda del circolo'), findsOneWidget);
      expect(_key('auto.kit.server.Calendario'), findsNothing);
      await tester.enterText(_key('auto.kit.search'), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text(t.akNothingFound('zzz')), findsOneWidget);
    });

    testWidgets('una scelta che non si legge si dice, e si ricomincia', (
      tester,
    ) async {
      final saved = await open(tester, _with('rotta'));
      expect(_key('auto.editor.kit.unreadable'), findsOneWidget);
      await tap(tester, 'auto.editor.kit.restart');
      expect(find.text(t.akNoneNote), findsOneWidget);
      await tap(tester, 'auto.editor.save');
      expect(kitOf(saved()), isNull);
    });

    for (final tab in const ['servers', 'whatsapp', 'skills']) {
      testWidgets('«$tab»: ogni bersaglio ha un nome per Orca, e il testo '
          'doppio in una finestra piccola ci sta', (tester) async {
        final handle = tester.ensureSemantics();
        await open(
          tester,
          _with(kitTestKit.toJson()),
          textScale: 2,
          size: const Size(800, 600),
        );
        await tap(tester, 'auto.editor.kit.add.$tab');
        await expectLater(tester, meetsGuideline(linuxNamedTargetGuideline));
        expect(tester.takeException(), isNull);
        handle.dispose();
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }

    testWidgets('la riga della lista dice cosa usa, o cosa manca', (
      tester,
    ) async {
      await bench.seed([
        _with(kitTestKit.toJson()),
        _with(
          const WorkKit(servers: [KitServer(name: 'Magazzino')]).toJson(),
          id: 'k2',
          name: 'Scorte',
        ),
        _with(null, id: 'k3', name: 'Dischi'),
      ]);
      await tester.pumpWidget(
        bench.scope(
          extra: kitTestOverrides(),
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(body: AutomationList()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          t.akRowUses('WhatsApp, Agenda del circolo, estrai-serate'),
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          kitProblemLine('Magazzino', t.akServerDown, t),
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(_key('auto.row.k3.kit'), findsNothing);
    });
  });

  test('il file di una skill sta fra le skill del suo progetto', () {
    expect(
      kitSkillFile(kitTestKit.skills.single)!.replaceAll(r'\', '/'),
      '/progetti/circolo/.brainiac/skills/estrai-serate.md',
    );
    expect(kitSkillFile(const KitSkill.prompt('a', 'b')), isNull);
  });
}
