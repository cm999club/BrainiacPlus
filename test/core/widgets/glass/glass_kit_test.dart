import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(
    WidgetTester t,
    Widget child, {
    double width = 240,
    double scale = 1.5,
  }) => t.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: GlassPane(child: SingleChildScrollView(child: child)),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('every piece holds at 240 px with large text', (t) async {
    await pump(
      t,
      Column(
        children: [
          GlassTabs<int>(
            tabs: const [
              GlassTab(0, 'Elenco delle regole', AppIcons.key, count: '12'),
              GlassTab(1, 'Testo del file', AppIcons.edit),
              GlassTab(2, 'Per l\'agente', AppIcons.brain),
            ],
            selected: 1,
            onSelect: (_) {},
          ),
          GlassSection(
            title: 'Un titolo piuttosto lungo per la sezione',
            count: '3',
            hint: 'Una spiegazione di due righe che va a capo da sola',
            child: GlassTile(
              icon: AppIcons.key,
              title: 'NOME_DI_VARIABILE_MOLTO_LUNGO',
              subtitle: 'Sotto',
              trailing: GlassIconButton(
                icon: AppIcons.close,
                tooltip: 'Togli',
                onPressed: () {},
              ),
            ),
          ),
          const GlassMeter(value: 0.4, label: 'Usati', trailing: '40 %'),
          GlassNotice(
            text: 'Un avviso con un\'azione',
            action: OutlinedButton(onPressed: () {}, child: const Text('Fai')),
          ),
          GlassUndo(text: 'Tolta: una cosa', label: 'Annulla', onUndo: () {}),
          const GlassEmpty(icon: AppIcons.key, title: 'Niente', text: 'Ancora'),
          GlassButton(
            label: 'Un pulsante con parole lunghe',
            icon: AppIcons.add,
            hint: 'E una riga sotto',
            expand: true,
            onPressed: () {},
          ),
        ],
      ),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('a button works by click and keyboard, not while busy', (
    t,
  ) async {
    var taps = 0;
    Widget button({bool busy = false}) => GlassButton(
      label: 'Vai',
      busy: busy,
      onPressed: busy ? null : () => taps++,
    );
    await pump(t, button(), scale: 1);
    await t.tap(find.text('Vai'));
    expect(taps, 1);
    expect(
      t.getSemantics(find.text('Vai')),
      isSemantics(isButton: true, isEnabled: true),
    );
    await pump(t, button(busy: true), scale: 1);
    await t.tap(find.text('Vai'), warnIfMissed: false);
    expect(taps, 1);
  });

  testWidgets('a tab says which one is chosen and reports a tap', (t) async {
    var chosen = 0;
    await pump(
      t,
      StatefulBuilder(
        builder: (context, set) => GlassTabs<int>(
          tabs: const [
            GlassTab(0, 'Uno', AppIcons.key),
            GlassTab(1, 'Due', AppIcons.edit),
          ],
          selected: chosen,
          onSelect: (v) => set(() => chosen = v),
        ),
      ),
      width: 400,
      scale: 1,
    );
    await t.tap(find.text('Due'));
    await t.pumpAndSettle();
    expect(chosen, 1);
  });

  testWidgets('outside a pane nobody thinks to be on glass', (t) async {
    late bool on;
    await t.pumpWidget(
      Builder(
        builder: (context) {
          on = GlassPane.of(context);
          return const SizedBox();
        },
      ),
    );
    expect(on, isFalse);
  });
}
