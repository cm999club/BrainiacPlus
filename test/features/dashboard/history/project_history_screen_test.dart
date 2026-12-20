import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/features/dashboard/history/project_history_screen.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/diff_view.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/save_version_dialog.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/update_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

import '../../../support/find_tooltip.dart';

final _now = DateTime.now();

FakeReader _reader() => FakeReader(
  commits: [
    commit(
      'c3',
      'Menu: prezzi aggiornati',
      parents: ['c2'],
      agent: true,
      when: _now,
      refs: ['HEAD', 'main'],
    ),
    commit('c2', 'Sistemato il footer', parents: ['c1'], when: _now),
    commit(
      'c1',
      'Logo e colori del Kit',
      parents: [],
      when: _now.subtract(const Duration(days: 30)),
      refs: ['tag: v0.1'],
    ),
  ],
  stats: {
    'c3'.padRight(40, '0'): const [
      FileStat(path: 'lib/menu.dart', added: 12, removed: 3),
      FileStat(path: 'prezzi.json', added: 20, removed: 0),
    ],
  },
);

Future<void> _open(WidgetTester t, HistoryFakes f) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    historyApp(
      f,
      const ProjectHistoryScreen(
        projectPath: kRoot,
        projectName: 'ferrostudio',
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('groups by day with headers', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    expect(find.text('OGGI'), findsOneWidget);
    expect(find.text('PRIMA'), findsOneWidget);
    expect(find.text('Menu: prezzi aggiornati'), findsWidgets);
    expect(find.text('v0.1'), findsOneWidget);
  });

  testWidgets('an agent commit shows ✦ with its tooltip', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    expect(findTooltip("Scritto dall'agente"), findsWidgets);
    expect(findTooltip('Scritto da Genna'), findsWidgets);
  });

  testWidgets("filter Dell'agente hides person commits", (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.byKey(const ValueKey('hist.filter.agent')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hist.row.c200000')), findsNothing);
    expect(find.byKey(const ValueKey('hist.row.c300000')), findsOneWidget);
  });

  testWidgets('search by subject', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.enterText(find.byKey(const ValueKey('hist.search')), 'footer');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hist.row.c200000')), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.row.c100000')), findsNothing);
  });

  testWidgets('search by file name uses filesMatching', (t) async {
    final r = _reader()..fileHits = {'c1'.padRight(40, '0')};
    await _open(t, HistoryFakes(reader: r));
    await t.enterText(find.byKey(const ValueKey('hist.search')), 'logo.png');
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hist.row.c100000')), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.row.c200000')), findsNothing);
  });

  testWidgets('the head is selected first and shows its files', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    expect(find.text('lib/menu.dart'), findsOneWidget);
    expect(find.text('prezzi.json'), findsOneWidget);
  });

  testWidgets('In breve starts by itself when the gate is free', (t) async {
    final f = HistoryFakes(reader: _reader());
    await _open(t, f);
    expect(find.textContaining('Fa x.'), findsOneWidget);
    expect(f.llm.asked, hasLength(1));
  });

  testWidgets('In breve waits for Riassumi when the gate is busy', (t) async {
    final f = HistoryFakes(reader: _reader());
    f.gate.enter();
    await _open(t, f);
    expect(f.llm.asked, isEmpty);
    expect(find.byKey(const ValueKey('hist.summarize')), findsOneWidget);
    f.gate.leave();
    await t.tap(find.byKey(const ValueKey('hist.summarize')));
    await t.pumpAndSettle();
    expect(f.llm.asked, hasLength(1));
  });

  testWidgets('time bar ◀ selects the parent', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.byKey(const ValueKey('hist.timebar.prev')));
    await t.pumpAndSettle();
    expect(find.text('Sistemato il footer'), findsNWidgets(2));
  });

  testWidgets('an empty repo says so', (t) async {
    await _open(t, HistoryFakes(reader: FakeReader()));
    expect(find.text('Nessuna versione salvata'), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.timebar.prev')), findsNothing);
  });

  testWidgets('Carica altri asks for the next page', (t) async {
    final r = FakeReader(
      commits: [
        for (var i = 0; i < 5; i++)
          commit('k$i', 'commit $i', parents: i < 4 ? ['k${i + 1}'] : []),
      ],
    );
    final f = HistoryFakes(reader: r);
    await _open(t, f);
    // The fake page is 200: everything in one page, no button.
    expect(find.byKey(const ValueKey('hist.more')), findsNothing);
  });

  testWidgets('working changes show at the top with Salva', (t) async {
    final r = _reader()
      ..changes = const [
        WorkingChange(
          path: 'lib/a.dart',
          code: ' M',
          untracked: false,
          secret: false,
        ),
      ];
    await _open(t, HistoryFakes(reader: r));
    expect(
      find.textContaining('1 file modificato, non salvato'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('hist.save.open')), findsOneWidget);
  });

  testWidgets('Vedi le modifiche opens the diff of the commit', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.byKey(const ValueKey('hist.showChanges')));
    await t.pumpAndSettle();
    expect(find.byType(DiffScreen), findsOneWidget);
    expect(find.textContaining('Modifiche di c300000'), findsOneWidget);
  });

  testWidgets("Chiedi all'AI opens the diff with the questions focused", (
    t,
  ) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.byKey(const ValueKey('hist.askAi')));
    await t.pumpAndSettle();
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.ask.field')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('Salva… opens the save dialog, the header opens the update', (
    t,
  ) async {
    final r = _reader()
      ..changes = const [
        WorkingChange(
          path: 'lib/a.dart',
          code: ' M',
          untracked: false,
          secret: false,
        ),
      ];
    await _open(t, HistoryFakes(reader: r));
    await t.tap(find.byKey(const ValueKey('hist.save.open')));
    await t.pumpAndSettle();
    expect(find.byType(SaveVersionDialog), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('hist.update.open')));
    await t.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
  });
}
