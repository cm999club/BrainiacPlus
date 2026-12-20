import 'package:brainiac_plus/core/git_history/branch_ops.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/features/dashboard/history/project_history_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

final _now = DateTime.now();
final _c3 = 'c3'.padRight(40, '0');
final _c2 = 'c2'.padRight(40, '0');

HistoryFakes _fakes() => HistoryFakes(
  reader: FakeReader(
    commits: [
      commit(
        'c3',
        'Menu: prezzi aggiornati',
        parents: ['c2'],
        when: _now,
        refs: ['HEAD', 'main'],
      ),
      commit('c2', 'Sistemato il footer', parents: ['c1'], when: _now),
      commit('c1', 'Primo', when: _now),
    ],
  ),
);

BranchInfo _b(String name, {bool current = false, bool merged = false}) =>
    BranchInfo(
      name: name,
      current: current,
      remote: false,
      merged: merged,
      sha: 'x',
      when: _now,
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

Future<void> _select(WidgetTester t, String short) async {
  await t.tap(find.byKey(ValueKey('hist.row.$short')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Prova is off while an agent works on the project', (t) async {
    final f = _fakes()..agentBusy = true;
    await _open(t, f);
    await _select(t, 'c200000');
    await t.tap(find.byKey(const ValueKey('hist.try')));
    await t.pumpAndSettle();
    expect(f.travel.calls.where((c) => c.startsWith('enter')), isEmpty);
    expect(
      find.text('Un agente sta lavorando qui: aspetta che finisca o fermalo.'),
      findsOneWidget,
    );
  });

  testWidgets('Prova enters the version', (t) async {
    final f = _fakes();
    await _open(t, f);
    await _select(t, 'c200000');
    await t.tap(find.byKey(const ValueKey('hist.try')));
    await t.pumpAndSettle();
    expect(f.travel.calls, contains('enter $_c2'));
  });

  testWidgets('the banner shows on open and resumes once', (t) async {
    final f = _fakes()
      ..trial = TimeTravelState(
        branch: 'main',
        headSha: _c3,
        trialSha: _c2,
        at: DateTime(2026, 11, 3, 9, 5),
      );
    await _open(t, f);
    expect(find.byKey(const ValueKey('hist.trial.banner')), findsOneWidget);
    expect(
      find.textContaining('Stai provando la versione del 3 nov, 09:05'),
      findsOneWidget,
    );
    expect(f.travel.calls.where((c) => c == 'resume'), hasLength(1));
  });

  testWidgets(
    'Torna al presente with edits asks, then saves to a free prova/…',
    (t) async {
      final f = _fakes()
        ..trial = TimeTravelState(
          branch: 'main',
          headSha: _c3,
          trialSha: _c2,
          at: DateTime(2026, 11, 3, 9, 5),
        );
      f.travel.next = const TravelDirty(2);
      await _open(t, f);
      await t.tap(find.byKey(const ValueKey('hist.trial.return')));
      await t.pumpAndSettle();
      expect(
        find.text('Hai cambiato 2 file nella versione del 3 nov, 09:05'),
        findsOneWidget,
      );
      await t.tap(find.text('Salvale in un ramo nuovo'));
      await t.pumpAndSettle();
      expect(
        f.travel.calls.last,
        // Two returns in the same minute: the name is checked first.
        matches(RegExp(r'^return prova/\d{4}-\d\d-\d\d-\d{4}-2$')),
      );
    },
  );

  testWidgets('a conflict on the way back says where the changes are', (
    t,
  ) async {
    final f = _fakes()
      ..trial = TimeTravelState(
        branch: 'main',
        headSha: _c3,
        trialSha: _c2,
        at: DateTime(2026, 11, 3, 9, 5),
      );
    f.travel.next = const TravelConflict(
      's1',
      'Le tue modifiche non si '
          'riapplicano da sole: sono al sicuro in «Modifiche messe da parte».',
    );
    await _open(t, f);
    await t.tap(find.byKey(const ValueKey('hist.trial.return')));
    await t.pumpAndSettle();
    expect(find.textContaining('sono al sicuro in'), findsOneWidget);
  });

  testWidgets('set-aside changes are listed with Riapplica', (t) async {
    final f = _fakes();
    f.travel.stashes = [
      AppStash(sha: 's1', message: 'brainiac:switch:x', at: _now),
    ];
    await _open(t, f);
    expect(find.byKey(const ValueKey('hist.stashes')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('hist.stash.reapply.s1')));
    await t.pumpAndSettle();
    expect(f.travel.calls, contains('reapply s1'));
  });

  testWidgets('Butta via warns about published commits', (t) async {
    final f = _fakes();
    f.ops.preview = ThrowAwayPreview(commits: 1, files: 2, published: [_c3]);
    await _open(t, f);
    await _select(t, 'c200000');
    await t.tap(find.byKey(const ValueKey('hist.throwAway')));
    await t.pumpAndSettle();
    expect(
      find.text(
        'Già pubblicati: sul sito restano; qui li togli solo in locale.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('1 commit'), findsWidgets);
  });

  testWidgets('Butta via, then Annulla in the toast restores', (t) async {
    final f = _fakes();
    await _open(t, f);
    await _select(t, 'c200000');
    await t.tap(find.byKey(const ValueKey('hist.throwAway')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('hist.throwAway.confirm')));
    await t.pumpAndSettle();
    expect(f.ops.calls, contains('throw $_c2'));
    expect(
      find.text('Fatto. Copia di riserva: riserva/2026-11-11-1042'),
      findsOneWidget,
    );
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('hist.restore.confirm')));
    await t.pumpAndSettle();
    expect(f.ops.calls, contains('restore riserva/2026-11-11-1042'));
  });

  testWidgets('Riparti da qui creates a branch at the commit', (t) async {
    final f = _fakes();
    await _open(t, f);
    await _select(t, 'c200000');
    await t.tap(find.byKey(const ValueKey('hist.branchFrom')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('hist.branchName')), 'a b');
    await t.pump();
    expect(find.text('Il nome non può avere spazi.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('hist.branchName')), 'idea');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('hist.branchName.ok')));
    await t.pumpAndSettle();
    expect(f.ops.calls, contains('create idea $_c2'));
  });

  testWidgets('branches: delete off when not merged, Riserve grouped', (
    t,
  ) async {
    final f = _fakes();
    f.ops.branches = [
      _b('main', current: true, merged: true),
      _b('side'),
      _b('done', merged: true),
      _b('riserva/2026-11-11-1042'),
    ];
    await _open(t, f);
    await t.tap(find.byKey(const ValueKey('hist.branch')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('hist.branches')), findsOneWidget);
    expect(find.text('RISERVE'), findsOneWidget);
    final side = t.widget<TextButton>(
      find.byKey(const ValueKey('hist.branch.delete.side')),
    );
    expect(side.onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('hist.branch.delete.done')));
    await t.pumpAndSettle();
    expect(f.ops.calls, contains('delete done'));
  });

  testWidgets('a refused switch offers to set the changes aside', (t) async {
    final f = _fakes();
    f.ops.branches = [_b('main', current: true), _b('side')];
    f.ops.next = const TravelRefused(kDirtySwitch);
    await _open(t, f);
    await t.tap(find.byKey(const ValueKey('hist.branch')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('hist.branch.switch.side')));
    await t.pumpAndSettle();
    await t.tap(find.text('Mettile al sicuro e cambia'));
    await t.pumpAndSettle();
    expect(f.ops.calls, ['switch side false', 'switch side true']);
  });

  testWidgets('during a trial Salva… is off: it would save on the past', (
    t,
  ) async {
    final f = _fakes()
      ..trial = TimeTravelState(
        branch: 'main',
        headSha: _c3,
        trialSha: _c2,
        at: DateTime(2026, 11, 3, 9, 5),
      );
    f.reader.changes = const [
      WorkingChange(path: 'a', code: ' M', untracked: false, secret: false),
    ];
    await _open(t, f);
    final b = t.widget<OutlinedButton>(
      find.byKey(const ValueKey('hist.save.open')),
    );
    expect(b.onPressed, isNull);
  });
}
