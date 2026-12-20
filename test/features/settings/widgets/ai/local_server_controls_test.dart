import 'dart:async';

import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/local_server_controls.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Rizzo Flow's «Avvia» / «Ferma», in the decision engine card. Qwen starts,
// stops and restarts through the engine controller
// (engine_lifecycle_actions_test.dart); the GGUF its start carries is
// local_server_control_test.dart's and engines_live_provider_test.dart's.

class _Runner implements ProcessRunner {
  final calls = <List<String>>[];
  Completer<ProcessRunResult> next = Completer();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) {
    calls.add(args);
    return next.future;
  }
}

Widget _host(
  _Runner runner, {
  required bool online,
  VoidCallback? changed,
  ActionWeight startWeight = ActionWeight.primary,
}) => ProviderScope(
  overrides: [
    localServerControlProvider.overrideWithValue(
      LocalServerControl(
        runner: runner,
        home: '/home/u',
        isLinux: true,
        pathExists: (_) => true,
      ),
    ),
  ],
  child: MaterialApp(
    home: Scaffold(
      body: LocalServerControls(
        server: LocalServer.rizzo,
        isOnline: online,
        onChanged: changed ?? () {},
        startWeight: startWeight,
      ),
    ),
  ),
);

/// Il messaggio dello script: un SelectableText, che dentro ha anche un
/// EditableText con lo stesso testo.
SelectableText _selectable(WidgetTester t, String text) =>
    t.widget<SelectableText>(
      find.byWidgetPredicate(
        (w) => w is SelectableText && (w.data ?? '').contains(text),
      ),
    );

void main() {
  testWidgets('off: «Avvia Rizzo Flow», busy while the script runs, then its '
      'answer, and the caller re-probes', (t) async {
    final runner = _Runner();
    var changed = 0;
    await t.pumpWidget(_host(runner, online: false, changed: () => changed++));

    await t.tap(find.text('Avvia Rizzo Flow'));
    await t.pump();
    expect(runner.calls.single, ['start']);
    expect(find.text('Avvio…'), findsOneWidget);

    runner.next.complete(
      const ProcessRunResult.ok('rizzo: PRONTO su http://127.0.0.1:8017'),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('PRONTO'), findsOneWidget);
    expect(changed, 1);
  });

  testWidgets('on: «Ferma Rizzo Flow» runs stop', (t) async {
    final runner = _Runner();
    await t.pumpWidget(_host(runner, online: true));
    await t.tap(find.text('Ferma Rizzo Flow'));
    await t.pump();
    expect(runner.calls.single, ['stop']);
    runner.next.complete(const ProcessRunResult.ok('rizzo: fermato'));
    await t.pumpAndSettle();
  });

  testWidgets('a refusal is shown, not swallowed', (t) async {
    final runner = _Runner();
    await t.pumpWidget(_host(runner, online: false));
    await t.tap(find.text('Avvia Rizzo Flow'));
    runner.next.complete(
      const ProcessRunResult.failed(
        'rizzo: ds4 occupa la GPU. Prima: ~/ai/scripts/ds4ctl stop',
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('ds4ctl stop'), findsOneWidget);
    // Un rifiuto è un guasto: rosso come ogni guasto delle impostazioni,
    // non ambra come un avviso.
    expect(_selectable(t, 'ds4ctl stop').style!.color, SettingsText.errorColor);
  });

  testWidgets('un esito riuscito resta chiaro', (t) async {
    final runner = _Runner();
    await t.pumpWidget(_host(runner, online: false));
    await t.tap(find.text('Avvia Rizzo Flow'));
    runner.next.complete(const ProcessRunResult.ok('rizzo: PRONTO'));
    await t.pumpAndSettle();
    expect(
      _selectable(t, 'PRONTO').style!.color,
      Colors.white.withValues(alpha: 0.6),
    );
  });

  testWidgets('spento: «Avvia» pesa quanto chiede chi lo ospita', (t) async {
    await t.pumpWidget(_host(_Runner(), online: false));
    expect(
      find.widgetWithText(FilledButton, 'Avvia Rizzo Flow'),
      findsOneWidget,
    );

    await t.pumpWidget(
      _host(_Runner(), online: false, startWeight: ActionWeight.secondary),
    );
    expect(
      find.widgetWithText(OutlinedButton, 'Avvia Rizzo Flow'),
      findsOneWidget,
    );
  });

  testWidgets('acceso: «Ferma» è sempre secondario, mai un allarme', (t) async {
    await t.pumpWidget(_host(_Runner(), online: true));

    expect(
      find.widgetWithText(OutlinedButton, 'Ferma Rizzo Flow'),
      findsOneWidget,
    );
    expect(find.byType(FilledButton), findsNothing);
  });
}
