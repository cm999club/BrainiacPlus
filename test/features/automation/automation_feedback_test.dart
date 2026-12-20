import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_feedback.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'automation_test_harness.dart';

/// Un motore che non parte mai, con il motivo [reason].
class _FailingEngine extends AutomationEngine {
  _FailingEngine(this.reason);

  final String reason;

  @override
  Future<AutomationLog> execute(Automation automation) async => AutomationLog(
    id: '',
    automationId: automation.id,
    executionMode: automation.preferredMode,
    status: AutomationStatus.failed,
    startTime: AutomationTestBench.now,
    endTime: AutomationTestBench.now,
    errorMessage: reason,
  );
}

/// Le impostazioni senza disco: quelle date, e basta.
class _NoStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Settings extends ExtendedSettingsController {
  _Settings(ExtendedAppSettings settings) : super(_NoStorage()) {
    state = settings;
  }
}

/// Su Linux, la piattaforma vera dell'app: lì le regioni vive non arrivano
/// a Orca, e il tema compatto stringe i pulsanti di Material a 32.
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

/// Il toast, e il suo pulsante.
const _toast = ValueKey('auto.toast');
const _action = ValueKey('auto.toast.action');

/// Il fuoco della tastiera è dentro [finder].
bool _focusedIn(Finder finder) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  return find
      .ancestor(
        of: find.byElementPredicate((e) => e == focus),
        matching: finder,
        matchRoot: true,
      )
      .evaluate()
      .isNotEmpty;
}

void main() {
  late AutomationTestBench bench;

  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  /// Le automazioni di cui il toast ha aperto lo storico.
  late List<String> histories;
  setUp(() => histories = []);

  /// Un pulsante che fa «Esegui ora» su [target]; con [canOpenHistory],
  /// come la riga, sa aprire lo storico. Senza [toast], come lo storico.
  Future<void> pumpRunButton(
    WidgetTester tester,
    Automation target, {
    bool canOpenHistory = true,
    bool toast = true,
    List<Override> extra = const [],
  }) async {
    await tester.pumpWidget(
      bench.scope(
        extra: extra,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                // Il controller deve aver letto il database prima del clic.
                ref.watch(automationControllerProvider);
                return TextButton(
                  onPressed: () => runAutomationNow(
                    context,
                    ref,
                    target,
                    openHistory: canOpenHistory
                        ? (_, automation) => histories.add(automation.id)
                        : null,
                    toast: toast,
                  ),
                  child: const Text('esegui'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('«Esegui ora» dice quale automazione', () {
    testWidgets('consegnata: lo dice, e porta agli agenti', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await pumpRunButton(tester, a);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(
        find.text('«Controllo mattutino» affidata all\'agente in background.'),
        findsOneWidget,
      );
      expect(find.text('Segui'), findsOneWidget);
      expect(bench.queue.state.tasks, hasLength(1));
    });

    testWidgets('già al lavoro: non ne mette in coda un\'altra', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      await pumpRunButton(tester, a);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Controllo mattutino» è già al lavoro: il suo compito è in coda o '
          'in corso.',
        ),
        findsOneWidget,
      );
      expect(bench.queue.state.tasks, hasLength(1));
    });

    testWidgets('non partita: il motivo in italiano, e lo storico', (
      tester,
    ) async {
      final a = automation('a1', prompt: null);
      await bench.seed([a]);
      await pumpRunButton(tester, a);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Controllo mattutino» non è partita. Non aveva un\'istruzione: '
          'scrivi cosa deve fare.',
        ),
        findsOneWidget,
      );
      expect(find.text('Storico'), findsOneWidget);
      await tester.tap(find.text('Storico'));
      await tester.pumpAndSettle();
      expect(histories, ['a1']);
    });

    testWidgets('non partita, da chi non sa aprire lo storico: il motivo, '
        'senza «Storico»', (tester) async {
      final a = automation('a1', prompt: null);
      await bench.seed([a]);
      await pumpRunButton(tester, a, canOpenHistory: false);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Controllo mattutino» non è partita. Non aveva un\'istruzione: '
          'scrivi cosa deve fare.',
        ),
        findsOneWidget,
      );
      expect(find.text('Storico'), findsNothing);
    });

    testWidgets('fermata dal controllo di sicurezza: chi e perché', (
      tester,
    ) async {
      await bench.close();
      bench = await AutomationTestBench.open(refuse: 'rm -rf');
      final a = automation(
        'a1',
        name: 'Pulizia',
        prompt: 'svuota build/ con rm -rf',
      );
      await bench.seed([a]);
      await pumpRunButton(tester, a);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Pulizia» non è partita. Il controllo di sicurezza l\'ha fermata: '
          'comando distruttivo.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('un motivo qualunque continua la frase, senza ripeterla', (
      tester,
    ) async {
      // Prima: «Non è partita. Non è riuscita: …», la stessa cosa due volte.
      final cases = {
        'Il backend non risponde.':
            '«Rara» non è partita: il backend non risponde.',
        'Failed to launch URL: https://example.com':
            '«Rara» non è partita per un motivo che non so tradurre.',
        '': '«Rara» non è partita.',
      };
      for (final MapEntry(key: reason, value: toast) in cases.entries) {
        final a = automation('a1', name: 'Rara');
        await bench.seed([a]);
        await tester.pumpWidget(
          bench.scope(
            extra: [
              automationControllerProvider.overrideWith(
                (ref) => AutomationController(_FailingEngine(reason)),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    ref.watch(automationControllerProvider);
                    return TextButton(
                      onPressed: () => runAutomationNow(context, ref, a),
                      child: const Text('esegui'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('esegui'));
        await tester.pumpAndSettle();

        expect(find.text(toast), findsOneWidget, reason: reason);
        await tester.pumpWidget(const SizedBox());
        await bench.db.delete('automation_logs');
        await bench.db.delete('automations');
      }
    });

    testWidgets('eliminata nel frattempo: lo dice, col suo nome', (
      tester,
    ) async {
      final a = automation('a1', name: 'Rara');
      await bench.seed([a]);
      await pumpRunButton(tester, a);
      await ProviderScope.containerOf(
        tester.element(find.text('esegui')),
      ).read(automationControllerProvider.notifier).deleteAutomation('a1');
      await tester.pumpAndSettle();

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(find.text('«Rara» non è partita: non c\'è più.'), findsOneWidget);
    });

    testWidgets('il toast se ne va da solo, anche con un\'azione', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      await pumpRunButton(tester, a);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.toast')), findsOneWidget);

      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
    });
  });

  group('«Esegui ora» senza toast, come dallo storico: una frase sola', () {
    // Lo storico passa `toast: false`: l'esecuzione nuova compare lì dal
    // vivo, e lo storico la dice. Il toast finiva sotto il foglio, dietro
    // la sua barriera: «Segui» non si toccava e col Tab non ci si arrivava,
    // e su Linux un gesto solo si sentiva due volte, dal toast e dallo
    // storico.
    final both = TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    });

    testWidgets('partita: né toast né annuncio, la dice lo storico', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final a = automation('a1');
      await bench.seed([a]);
      await pumpRunButton(tester, a, toast: false);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(bench.queue.state.tasks, hasLength(1));
      expect(find.byKey(_toast), findsNothing);
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: both);

    testWidgets('già al lavoro: una frase, su ogni piattaforma, perché '
        'nessuna riga nuova la dirà', (tester) async {
      final semantics = tester.ensureSemantics();
      final a = automation('a1');
      await bench.seed([a]);
      await pumpRunButton(tester, a, toast: false);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(bench.queue.state.tasks, hasLength(1));
      expect(find.byKey(_toast), findsNothing);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(
          '«Controllo mattutino» è già al lavoro: il suo compito è in coda o '
          'in corso.',
        ),
      ]);
      semantics.dispose();
    }, variant: both);

    testWidgets('eliminata nel frattempo: una frase, su ogni piattaforma', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final a = automation('a1', name: 'Rara');
      await bench.seed([a]);
      await pumpRunButton(tester, a, toast: false);
      await ProviderScope.containerOf(
        tester.element(find.text('esegui')),
      ).read(automationControllerProvider.notifier).deleteAutomation('a1');
      await tester.pumpAndSettle();

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(find.byKey(_toast), findsNothing);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement('«Rara» non è partita: non c\'è più.'),
      ]);
      semantics.dispose();
    }, variant: both);

    testWidgets('non partita, col suo log: niente qui, la dice la riga nuova '
        'dello storico', (tester) async {
      final semantics = tester.ensureSemantics();
      final a = automation('a1', prompt: null);
      await bench.seed([a]);
      await pumpRunButton(tester, a, toast: false);

      await tester.tap(find.text('esegui'));
      await tester.pumpAndSettle();

      expect(find.byKey(_toast), findsNothing);
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: both);
  });

  group('un toast si sente una volta sola', () {
    /// Un pulsante che mostra un toast con «Annulla», detto a voce come
    /// [announcement].
    Future<void> pumpToast(WidgetTester tester, {String? announcement}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAutomationToast(
                  ScaffoldMessenger.of(context),
                  'In pausa: non parte finché non la riattivi.',
                  actionLabel: 'Annulla',
                  onAction: () {},
                  announcement: announcement,
                ),
                child: const Text('mostra'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();
    }

    SemanticsNode toastNode(WidgetTester tester) => tester.getSemantics(
      find
          .descendant(
            of: find.byKey(const ValueKey('auto.toast')),
            matching: find.byType(Text),
          )
          .first,
    );

    testWidgets('dove il sistema legge le regioni vive, la parla la '
        'SnackBar: nessun annuncio in più', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpToast(tester, announcement: 'Alfa: in pausa.');

      expect(tester.takeAnnouncements(), isEmpty);
      final node = toastNode(tester);
      expect(node.label, 'Alfa: in pausa.');
      expect(node.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
      // «Annulla» resta un pulsante a sé, da raggiungere e premere.
      final action = tester.getSemantics(find.text('Annulla'));
      expect(action.label, 'Annulla');
      expect(action.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
    });

    testWidgets(
      'su Linux le regioni vive non arrivano al lettore: lo annuncia il '
      'toast, una volta, e dice che c\'è «Annulla»',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpToast(tester, announcement: 'Alfa: in pausa.');

        // Senza, a Orca il pulsante non lo diceva nessuno: si sentiva il
        // messaggio, e «Annulla» restava da scoprire col Tab.
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'Alfa: in pausa. Nel messaggio c\'è «Annulla».',
          ),
        ]);
        expect(toastNode(tester).label, 'Alfa: in pausa.');
        expect(
          tester
              .getSemantics(find.text('Annulla'))
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue,
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('senza annuncio il toast resta com\'era: si legge il suo '
        'testo, e non annuncia niente', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpToast(tester);

      expect(tester.takeAnnouncements(), isEmpty);
      expect(
        toastNode(tester).label,
        'In pausa: non parte finché non la riattivi.',
      );
      semantics.dispose();
    });

    testWidgets(
      'su Linux anche senza annuncio si sente il suo testo, una volta',
      (tester) async {
        // Prima su Linux, dove le regioni vive non arrivano a Orca, si
        // sentiva solo il toast di Spazio: «Esegui ora» con Ctrl+Invio, un
        // interruttore rifiutato o un'eliminazione restavano muti.
        final semantics = tester.ensureSemantics();
        await pumpToast(tester);

        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(
            'In pausa: non parte finché non la riattivi. Nel messaggio c\'è '
            '«Annulla».',
          ),
        ]);
        expect(
          toastNode(tester).label,
          'In pausa: non parte finché non la riattivi.',
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });

  group('detto solo dove il sistema non lo sente da sé', () {
    /// Un contesto sullo schermo, da cui annunciare.
    Future<BuildContext> pumpHost(WidgetTester tester) async {
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              host = context;
              return const SizedBox();
            },
          ),
        ),
      );
      return host;
    }

    testWidgets('su Linux lo annuncia, una volta, due fotogrammi dopo', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final host = await pumpHost(tester);

      announceWhereUnspoken(host, 'Eliminare «Alfa»? Non si può annullare.');
      // Dopo il disegno: prima quello di cui parla deve esserci, e il
      // fuoco che lo stesso gesto sposta deve essere arrivato a Orca.
      expect(tester.takeAnnouncements(), isEmpty);
      await tester.pump();
      expect(tester.takeAnnouncements(), isEmpty, reason: 'un fotogramma');
      await tester.pump();
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement('Eliminare «Alfa»? Non si può annullare.'),
      ]);
      await tester.pump();
      expect(tester.takeAnnouncements(), isEmpty, reason: 'una volta');
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets(
      'su Linux, se chi lo chiede sparisce fra i due fotogrammi, tace',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final host = await pumpHost(tester);

        announceWhereUnspoken(host, 'Le tue automazioni: …');
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'su Linux un toast che arriva con uno spostamento del fuoco si sente '
      'dopo il fuoco, non prima: Orca lo interromperebbe',
      (tester) async {
        // Orca mette in fila l'annuncio e l'evento del fuoco, e un fuoco che
        // va altrove interrompe quello che sta dicendo: l'eliminazione e poi
        // la riga che resta, «Riaccendile» e poi il controllo dopo.
        final semantics = tester.ensureSemantics();
        final field = FocusNode(debugLabel: 'campo');
        addTearDown(field.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextField(focusNode: field),
                    TextButton(
                      onPressed: () {
                        field.requestFocus();
                        showAutomationToast(
                          ScaffoldMessenger.of(context),
                          'Automazione «Alfa» eliminata.',
                        );
                      },
                      child: const Text('elimina'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('elimina'));
        await tester.pump();
        expect(field.hasPrimaryFocus, isTrue);
        expect(tester.takeAnnouncements(), isEmpty);

        await tester.pump();
        await tester.pump();
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement('Automazione «Alfa» eliminata.'),
        ]);
        await tester.pumpAndSettle();
        expect(tester.takeAnnouncements(), isEmpty, reason: 'una volta');
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('su Linux, se chi lo chiede sparisce prima del disegno, tace', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final host = await pumpHost(tester);

      announceWhereUnspoken(host, 'Le tue automazioni: …');
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('dove le regioni vive e i nomi delle finestre arrivano, tace', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final host = await pumpHost(tester);

      announceWhereUnspoken(host, 'Eliminare «Alfa»?');
      await tester.pump();
      await tester.pump();
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('con un lettore di schermo che naviga (TalkBack, VoiceOver)', () {
    /// Un pulsante che mostra il toast [message], con «Annulla» se
    /// [onUndo] c'è; il sistema dice che un lettore di schermo naviga.
    Future<void> pumpToast(
      WidgetTester tester,
      String message, {
      VoidCallback? onUndo,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAutomationToast(
                  ScaffoldMessenger.of(context),
                  message,
                  actionLabel: onUndo == null ? null : 'Annulla',
                  onAction: onUndo,
                ),
                child: const Text('mostra'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();
    }

    testWidgets('un toast con un\'azione resta finché non la usi', (
      tester,
    ) async {
      // Prima se ne andava dopo sei secondi anche per chi ci arriva un
      // elemento alla volta.
      var undone = 0;
      await pumpToast(
        tester,
        'In pausa: non parte finché non la riattivi.',
        onUndo: () => undone++,
      );

      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.toast')), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(undone, 1);
      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
    });

    testWidgets('uno senza azione se ne va lo stesso', (tester) async {
      await pumpToast(tester, 'Automazione «Alfa» eliminata.');

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
    });
  });

  group('a voce il «·» è una virgola', () {
    // «Creata · partirà oggi alle 20:00.» si legge bene, ma a voce il punto
    // in mezzo si dice «punto», o non si dice e le due frasi si attaccano.
    const shown = 'Creata · partirà oggi alle 20:00.';
    const said = 'Creata, partirà oggi alle 20:00.';

    Future<void> pumpCreated(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showAutomationToast(ScaffoldMessenger.of(context), shown),
                child: const Text('mostra'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();
    }

    testWidgets('su Linux l\'annuncio dice la virgola; a vista resta il '
        'punto', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpCreated(tester);

      expect(tester.takeAnnouncements(), [isAccessibilityAnnouncement(said)]);
      expect(find.text(shown), findsOneWidget);
      semantics.dispose();
    }, variant: _linux);

    testWidgets('dove le regioni vive si leggono, la SnackBar dice le stesse '
        'parole', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpCreated(tester);

      expect(tester.takeAnnouncements(), isEmpty);
      final node = tester.getSemantics(
        find.descendant(of: find.byKey(_toast), matching: find.byType(Text)),
      );
      expect(node.label, said);
      expect(node.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
      expect(find.text(shown), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('anche quello che il toast dice al posto del testo', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAutomationToast(
                  ScaffoldMessenger.of(context),
                  'Riattivata · prossima oggi alle 20:00.',
                  announcement: '«Alfa» riattivata · prossima oggi alle 20:00.',
                ),
                child: const Text('mostra'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();

      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement(
          '«Alfa» riattivata, prossima oggi alle 20:00.',
        ),
      ]);
      semantics.dispose();
    }, variant: _linux);
  });

  group('col movimento ridotto o il risparmio energia il toast compare '
      'fermo', () {
    // La SnackBar flottante salta la sua entrata solo per chi naviga con un
    // lettore di schermo: col risparmio energia, come senza, 40 ms dopo era
    // a 0,16; col movimento ridotto passava un fotogramma a zero.

    /// Un pulsante per ogni toast di [messages]; con [powerSave] il
    /// risparmio energia è acceso. La pagina legge le impostazioni, come i
    /// widget dell'area che si muovono: il toast le chiede solo se ci sono.
    Future<void> pumpToasts(
      WidgetTester tester, {
      List<String> messages = const ['Uno.'],
      bool powerSave = false,
    }) async {
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) =>
                  _Settings(ExtendedAppSettings(powerSaveEnabled: powerSave)),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(extendedSettingsProvider);
                  return Column(
                    children: [
                      for (final message in messages)
                        TextButton(
                          onPressed: () => showAutomationToast(
                            ScaffoldMessenger.of(context),
                            message,
                          ),
                          child: Text('mostra $message'),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Quanto è entrato il toast [message]: 1 è tutto.
    double entered(WidgetTester tester, String message) => tester
        .widget<SnackBar>(
          find.ancestor(
            of: find.text(message),
            matching: find.byType(SnackBar),
          ),
        )
        .animation!
        .value;

    void reduceMotion(WidgetTester tester) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }

    testWidgets('col movimento ridotto è già tutto lì al primo fotogramma', (
      tester,
    ) async {
      // Il movimento ridotto del sistema accorcia le animazioni di Flutter
      // al 5 %, non le spegne: il toast passava un fotogramma a zero.
      reduceMotion(tester);
      await pumpToasts(tester);

      await tester.tap(find.text('mostra Uno.'));
      await tester.pump();
      expect(entered(tester, 'Uno.'), 1);
    });

    testWidgets('col risparmio energia, anche', (tester) async {
      await pumpToasts(tester, powerSave: true);

      await tester.tap(find.text('mostra Uno.'));
      await tester.pump();
      expect(entered(tester, 'Uno.'), 1);
      await tester.pump(const Duration(milliseconds: 40));
      expect(entered(tester, 'Uno.'), 1);
    });

    testWidgets('le impostazioni non le fa nascere lui: chiederle da un toast '
        'le caricherebbe dal disco', (tester) async {
      await tester.pumpWidget(
        bench.scope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAutomationToast(
                    ScaffoldMessenger.of(context),
                    'Uno.',
                  ),
                  child: const Text('mostra'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();

      expect(find.text('Uno.'), findsOneWidget);
      expect(
        ProviderScope.containerOf(
          tester.element(find.text('mostra')),
        ).exists(extendedSettingsProvider),
        isFalse,
      );
    });

    testWidgets('altrimenti entra come prima', (tester) async {
      await pumpToasts(tester);

      await tester.tap(find.text('mostra Uno.'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(entered(tester, 'Uno.'), lessThan(1));
      await tester.pumpAndSettle();
      expect(entered(tester, 'Uno.'), 1);
    });

    testWidgets('dopo uno fermo, uno che entra compare', (tester) async {
      reduceMotion(tester);
      await pumpToasts(tester, messages: const ['Uno.', 'Due.']);
      await tester.tap(find.text('mostra Uno.'));
      await tester.pump();
      expect(entered(tester, 'Uno.'), 1);

      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      await tester.tap(find.text('mostra Due.'));
      await tester.pumpAndSettle();
      expect(find.text('Uno.'), findsNothing);
      expect(find.text('Due.'), findsOneWidget);
      expect(entered(tester, 'Due.'), 1);
    });

    testWidgets('dopo uno che entra, uno fermo compare subito: prima si '
        'perdeva', (tester) async {
      // Cambiare l'animazione mentre la precedente esce buttava via il
      // controller a metà dell'uscita, e il toast nuovo restava in coda
      // dietro a uno che non finiva mai di uscire.
      await pumpToasts(tester, messages: const ['Uno.', 'Due.']);
      await tester.tap(find.text('mostra Uno.'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      reduceMotion(tester);
      await tester.pump();
      await tester.tap(find.text('mostra Due.'));
      await tester.pump();
      expect(find.text('Uno.'), findsNothing);
      expect(find.text('Due.'), findsOneWidget);
      expect(entered(tester, 'Due.'), 1);
      await tester.pumpAndSettle();
      expect(find.text('Due.'), findsOneWidget);
    });

    testWidgets('il toast di un\'altra parte dell\'app, mostrato senza '
        'un\'animazione sua, se ne va lo stesso, e i toast dopo compaiono', (
      tester,
    ) async {
      // Prima l'uscita dei nostri aveva 250 ms suoi: a vista quella di
      // Flutter, per il messaggero un'altra animazione. Lui buttava via il
      // controller a metà dell'uscita del toast di un altro (gli agenti in
      // background), che restava a schermo per sempre; e ogni toast dopo,
      // «Annulla» compreso, restava in coda dietro di lui.
      await pumpToasts(tester);
      final messenger = ScaffoldMessenger.of(
        tester.element(find.text('mostra Uno.')),
      );
      // Il tempo che passa, un fotogramma ogni 100 ms.
      Future<void> wait(Duration total) async {
        const step = Duration(milliseconds: 100);
        for (var t = Duration.zero; t < total; t += step) {
          await tester.pump(step);
        }
      }

      messenger.showSnackBar(
        const SnackBar(content: Text('altro'), duration: Duration(seconds: 5)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('altro'), findsOneWidget);

      showAutomationToast(messenger, 'Pausa');
      await wait(const Duration(seconds: 1));
      expect(find.text('Pausa'), findsOneWidget);
      expect(find.text('altro'), findsNothing);

      // Passati i suoi 4 secondi se ne va, e il toast dopo compare.
      await wait(const Duration(seconds: 4));
      expect(find.text('Pausa'), findsNothing);
      messenger.showSnackBar(const SnackBar(content: Text('dopo')));
      await wait(const Duration(seconds: 1));
      expect(find.text('dopo'), findsOneWidget);
    });
  });

  group('l\'azione del toast è un pulsante dell\'area', () {
    // «Annulla», «Segui», «Apri» erano SnackBarAction: alte 32 sul tema
    // compatto di Linux (l'unico bersaglio dell'area sotto i 40), col velo
    // corallo di Material (4,03:1 col fuoco, e nessun anello), e su Linux
    // nessuno diceva che il pulsante c'era.
    late int undone;
    late ScaffoldFeatureController<SnackBar, SnackBarClosedReason> shown;

    /// Il tema compatto di Linux, con un toast che offre «Annulla».
    Future<void> pumpUndo(WidgetTester tester) async {
      undone = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => shown = showAutomationToast(
                  ScaffoldMessenger.of(context),
                  'In pausa: non parte finché non la riattivi.',
                  actionLabel: 'Annulla',
                  onAction: () => undone++,
                ),
                child: const Text('mostra'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('mostra'));
      await tester.pumpAndSettle();
    }

    testWidgets('alto 40 anche sul tema compatto, dentro il toast', (
      tester,
    ) async {
      await pumpUndo(tester);

      final action = find.descendant(
        of: find.byKey(_toast),
        matching: find.byKey(_action),
      );
      expect(action, findsOneWidget);
      expect(tester.getSize(action).height, greaterThanOrEqualTo(40));
      expect(tester.getSize(action).width, greaterThanOrEqualTo(64));
      expect(
        find.descendant(of: action, matching: find.text('Annulla')),
        findsOneWidget,
      );
    }, variant: _linux);

    testWidgets('il Tab ci arriva, e col fuoco ha l\'anello viola tenue', (
      tester,
    ) async {
      await pumpUndo(tester);
      final action = find.byKey(_action);
      expect(action, findsOneWidget);

      for (var i = 0; i < 4 && !_focusedIn(action); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(_focusedIn(action), isTrue);
      final frame = tester.widget<Material>(
        find.descendant(of: action, matching: find.byType(Material)).first,
      );
      final side = (frame.shape! as OutlinedBorder).side;
      expect(side.color, HudTheme.violetSoft);
      expect(side.width, 2);
      expect(
        (frame.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(10),
      );
    }, variant: _linux);

    testWidgets('due pressioni: l\'azione una volta, e il toast si chiude '
        'per l\'azione', (tester) async {
      await pumpUndo(tester);
      final button = tester.widget<TextButton>(find.byKey(_action));

      button.onPressed!();
      button.onPressed!();
      await tester.pumpAndSettle();

      expect(undone, 1);
      expect(await shown.closed, SnackBarClosedReason.action);
      expect(find.byKey(_toast), findsNothing);
    }, variant: _linux);

    testWidgets('su Linux l\'annuncio finisce dicendo che c\'è il pulsante', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpUndo(tester);

      final said = tester.takeAnnouncements();
      expect(said, hasLength(1));
      expect(said.single.message, endsWith('Nel messaggio c\'è «Annulla».'));
      semantics.dispose();
    }, variant: _linux);

    testWidgets('le parole corallo restano a 4,5:1 sul pannello sotto il '
        'puntatore, col fuoco e premute: il velo scurisce', (tester) async {
      await pumpUndo(tester);
      final style = tester.widget<TextButton>(find.byKey(_action)).style!;

      for (final state in [
        WidgetState.hovered,
        WidgetState.focused,
        WidgetState.pressed,
      ]) {
        final ink = style.foregroundColor!.resolve({state})!;
        final veil = style.overlayColor?.resolve({state}) ?? Colors.transparent;
        expect(ink, HudTheme.accent, reason: '$state');
        expect(
          contrastRatio(ink, Color.alphaBlend(veil, HudTheme.panel)),
          greaterThanOrEqualTo(wcagAaRatio),
          reason: '$state',
        );
        expect(
          veil.computeLuminance(),
          lessThanOrEqualTo(HudTheme.panel.computeLuminance()),
          reason: '$state: mai un velo chiaro',
        );
      }
    }, variant: _linux);
  });
}
