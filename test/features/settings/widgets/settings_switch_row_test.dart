import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget row) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: SizedBox(width: 600, child: row)),
  ),
);

void main() {
  testWidgets('tapping the title toggles, not only the switch', (tester) async {
    bool? got;
    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Notifiche di sistema',
        subtitle: 'Un avviso del desktop.',
        value: true,
        onChanged: (v) => got = v,
      ),
    );

    await tester.tap(find.text('Notifiche di sistema'));
    expect(got, isFalse);

    got = null;
    await tester.tap(find.text('Un avviso del desktop.'));
    expect(got, isFalse);
  });

  testWidgets('the switch is announced with the row title', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Riparti al login',
        subtitle: 'Si riapre da solo.',
        value: false,
        onChanged: (_) {},
      ),
    );

    // Il nodo dello switch confluisce in quello della riga: il titolo è
    // il suo nome, e lo stato acceso/spento viaggia con lui.
    final node = tester.getSemantics(find.byType(Switch));
    expect(node.getSemanticsData().label, contains('Riparti al login'));
    expect(
      node,
      isSemantics(hasToggledState: true, isToggled: false, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('the icon does not change colour with the switch — on is the '
      'switch\'s job, not a coral icon', (tester) async {
    Color? iconColor() =>
        tester.widget<Icon>(find.byIcon(Icons.notifications_none)).color;

    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Notifiche',
        icon: Icons.notifications_none,
        value: true,
        onChanged: (_) {},
      ),
    );
    final on = iconColor();

    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Notifiche',
        icon: Icons.notifications_none,
        value: false,
        onChanged: (_) {},
      ),
    );
    final off = iconColor();

    expect(on, off);
    expect(on, isNot(HudTheme.accent));
  });

  testWidgets('one keyboard stop per row: Tab lands on it, Space toggles', (
    tester,
  ) async {
    bool? got;
    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Notifiche di sistema',
        value: true,
        onChanged: (v) => got = v,
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final first = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(got, isFalse);

    // Come SwitchListTile: lo switch dentro la riga non è una seconda
    // fermata. Con una sola fermata il Tab successivo torna alla riga.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(first));
  });

  testWidgets('without onChanged the row is inert and the switch disabled', (
    tester,
  ) async {
    await _pump(
      tester,
      const SettingsSwitchRow(title: 'Bloccato', value: true),
    );

    await tester.tap(find.text('Bloccato'));
    await tester.pump();
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('the footer sits under the texts', (tester) async {
    await _pump(
      tester,
      SettingsSwitchRow(
        title: 'Riparti al login',
        icon: Icons.power_settings_new,
        value: true,
        onChanged: (_) {},
        footer: const Text('Avvio automatico attivo.'),
      ),
    );

    expect(
      tester.getTopLeft(find.text('Avvio automatico attivo.')).dx,
      tester.getTopLeft(find.text('Riparti al login')).dx,
    );
  });
}
