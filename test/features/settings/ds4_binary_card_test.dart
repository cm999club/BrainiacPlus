import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_binary_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_refresh_button.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

Ds4BinaryInfo info({
  bool running = true,
  bool replaced = false,
  bool exists = true,
}) => Ds4BinaryInfo(
  path: '/home/x/ai/ds4/ds4-server',
  exists: exists,
  sizeBytes: 9345008,
  modified: DateTime(2026, 7, 13, 2, 38),
  running: running,
  runningReplaced: replaced,
);

/// Quante volte la card ha letto gli errori del log.
int errorReads = 0;

Future<void> pump(
  WidgetTester tester, {
  required Ds4BinaryInfo binary,
  List<String> errors = const [],
}) async {
  errorReads = 0;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ds4BinaryInfoProvider.overrideWithValue(binary),
        ds4RecentErrorsProvider.overrideWith((ref) async {
          errorReads++;
          return errors;
        }),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: Ds4BinaryCard())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('dice quale binario, con dimensione e data di build', (
    tester,
  ) async {
    await pump(tester, binary: info());

    expect(find.textContaining('8,9 MB'), findsOneWidget);
    expect(find.textContaining('13/07/2026'), findsOneWidget);
    expect(find.text('/home/x/ai/ds4/ds4-server'), findsOneWidget);
  });

  testWidgets('binario sostituito sotto il processo: lo dice, ed è la '
      'domanda a cui il 16 settembre non si sapeva rispondere', (tester) async {
    await pump(tester, binary: info(replaced: true));

    expect(
      find.textContaining('non è più il binario su disco'),
      findsOneWidget,
    );
    // Un avvertimento, non un guasto: ambra. Era corallo, il colore di
    // «acceso».
    expect(
      tester
          .widget<Text>(find.textContaining('non è più il binario su disco'))
          .style!
          .color,
      HudTheme.amber,
    );
  });

  testWidgets('tutto in ordine: nessun avvertimento inventato', (tester) async {
    await pump(tester, binary: info());

    expect(find.textContaining('non è più il binario'), findsNothing);
    expect(find.text('Errori nel log'), findsNothing);
  });

  testWidgets('gli errori del log arrivano a schermo, non restano nel '
      'file', (tester) async {
    await pump(
      tester,
      binary: info(),
      errors: const [
        'ds4: ROCm model arena alloc failed for stream_span: out of memory',
      ],
    );

    expect(find.text('Errori nel log'), findsOneWidget);
    expect(find.textContaining('guarda la data'), findsOneWidget);
    expect(find.textContaining('out of memory'), findsOneWidget);
    // Rosse come ogni guasto delle impostazioni, nel rosso che si legge:
    // il rosso al 80% stava sotto 3,5:1 sulla card.
    final line = tester.widget<SelectableText>(
      find.byWidgetPredicate(
        (w) => w is SelectableText && (w.data ?? '').contains('out of memory'),
      ),
    );
    expect(line.style!.color, SettingsText.errorColor);
  });

  // La card è il corpo della sua sezione nella scheda AI: titolo e icona
  // li porta la testata condivisa. Prima aveva un'icona Material, un
  // titolo a 15 suo e l'occhiello corallo «ERRORI NEL LOG» in monospace.
  testWidgets('solo il corpo: niente titolo né icona Material, l\'etichetta '
      'parla come quelle dei campi', (tester) async {
    await pump(tester, binary: info(), errors: const ['ds4: out of memory']);

    expect(find.text('Binario ds4'), findsNothing);
    expect(find.byIcon(Icons.memory), findsNothing);
    expect(find.text('ERRORI NEL LOG'), findsNothing);
    expect(
      tester.widget<Text>(find.text('Errori nel log')).style,
      SettingsText.fieldLabel,
    );
  });

  // Lo stato del processo con la pillola di tutte le impostazioni: prima
  // era un pallino nudo, senza parole, in fondo alla riga del binario.
  testWidgets('a running server is «In uso», in the shared pill', (
    tester,
  ) async {
    await pump(tester, binary: info());

    final pill = tester.widget<StatusPill>(find.byType(StatusPill));
    expect(pill.label, 'In uso');
    expect(pill.tone, StatusTone.ok);
  });

  testWidgets('a binary replaced under the process is a warning, not work '
      'in progress', (tester) async {
    await pump(tester, binary: info(replaced: true));

    final pill = tester.widget<StatusPill>(find.byType(StatusPill));
    expect(pill.label, 'Sostituito');
    expect(pill.tone, StatusTone.warning);
    // Nessuna rotella: non sta succedendo niente, va solo riavviato.
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('no server running, no pill', (tester) async {
    await pump(tester, binary: info(running: false));

    expect(find.byType(StatusPill), findsNothing);
  });

  // «Rileggi» era un pulsante contornato in fondo alla card, l'unico
  // modo diverso di dire «ricontrolla» della scheda: ora è l'icona
  // condivisa, sulla riga del binario accanto allo stato.
  group('rileggere è l\'icona condivisa', () {
    testWidgets('niente pulsante «Rileggi», un\'icona sola', (tester) async {
      await pump(tester, binary: info());

      expect(find.widgetWithText(OutlinedButton, 'Rileggi'), findsNothing);
      expect(find.byType(SettingsRefreshButton), findsOneWidget);
      expect(findTooltip('Rileggi il binario e il log'), findsOneWidget);
    });

    testWidgets('sta sulla riga del binario, accanto allo stato', (
      tester,
    ) async {
      await pump(tester, binary: info());

      final refresh = tester.getCenter(find.byType(SettingsRefreshButton));
      final pill = tester.getRect(find.byType(StatusPill));
      expect((refresh.dy - pill.center.dy).abs(), lessThan(4));
      expect(refresh.dx, greaterThan(pill.right));
    });

    testWidgets('c\'è anche senza server acceso, e rilegge', (tester) async {
      await pump(tester, binary: info(running: false));

      expect(find.byType(SettingsRefreshButton), findsOneWidget);
      final before = errorReads;
      await tester.tap(find.byType(SettingsRefreshButton));
      await tester.pumpAndSettle();
      expect(errorReads, before + 1);
    });
  });
}
