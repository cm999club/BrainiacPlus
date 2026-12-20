import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/features/dashboard/history/project_history_screen.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/compact_git_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

final _now = DateTime.now();

FakeReader _reader() => FakeReader(
  commits: [
    for (var i = 6; i >= 1; i--)
      commit(
        'c$i',
        'commit numero $i',
        parents: i > 1 ? ['c${i - 1}'] : [],
        agent: i.isEven,
        when: _now,
        refs: i == 6 ? ['HEAD', 'main'] : [],
      ),
  ],
  ahead: const AheadBehind(ahead: 2, behind: 0, upstream: 'origin/main'),
);

Future<void> _open(
  WidgetTester t,
  HistoryFakes f, {
  bool isRepo = true,
  VoidCallback? onInit,
}) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: f.overrides,
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 380,
            child: CompactGitCard(
              projectPath: kRoot,
              projectName: 'ferrostudio',
              isRepo: isRepo,
              onInit: onInit ?? () {},
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('shows the last five commits and ↑ to publish', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    expect(find.text('commit numero 6'), findsOneWidget);
    expect(find.text('commit numero 2'), findsOneWidget);
    expect(find.text('commit numero 1'), findsNothing);
    expect(find.text('↑2 da pubblicare · ↓0'), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.update.open')), findsOneWidget);
  });

  testWidgets('opens the full history on a commit', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.text('commit numero 4'));
    await t.pumpAndSettle();
    expect(find.byType(ProjectHistoryScreen), findsOneWidget);
    final screen = t.widget<ProjectHistoryScreen>(
      find.byType(ProjectHistoryScreen),
    );
    expect(screen.focusSha, 'c4'.padRight(40, '0'));
  });

  testWidgets('the button opens the history too', (t) async {
    await _open(t, HistoryFakes(reader: _reader()));
    await t.tap(find.byKey(const ValueKey('hist.card.open')));
    await t.pumpAndSettle();
    expect(find.byType(ProjectHistoryScreen), findsOneWidget);
  });

  testWidgets('a folder that is not a repo offers Inizializza git', (t) async {
    var inits = 0;
    await _open(
      t,
      HistoryFakes(reader: FakeReader()),
      isRepo: false,
      onInit: () => inits++,
    );
    await t.tap(find.byKey(const ValueKey('hist.card.init')));
    expect(inits, 1);
    expect(find.byKey(const ValueKey('hist.timebar.prev')), findsNothing);
  });

  testWidgets('shows the banner when a trial is on, and resumes once', (
    t,
  ) async {
    final f = HistoryFakes(reader: _reader())
      ..trial = TimeTravelState(
        branch: 'main',
        headSha: 'c6'.padRight(40, '0'),
        trialSha: 'c3'.padRight(40, '0'),
        at: DateTime(2026, 11, 3, 9, 5),
      );
    await _open(t, f);
    expect(find.byKey(const ValueKey('hist.trial.banner')), findsOneWidget);
    expect(f.travel.calls.where((c) => c == 'resume'), hasLength(1));
  });

  testWidgets('unsaved changes with Salva…', (t) async {
    final r = _reader()
      ..changes = const [
        WorkingChange(
          path: 'a.dart',
          code: ' M',
          untracked: false,
          secret: false,
        ),
      ];
    await _open(t, HistoryFakes(reader: r));
    expect(find.text('1 file modificato, non salvato'), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.card.save')), findsOneWidget);
  });

  testWidgets('during a trial the card offers no Salva…', (t) async {
    final r = _reader()
      ..changes = const [
        WorkingChange(path: 'a', code: ' M', untracked: false, secret: false),
      ];
    final f = HistoryFakes(reader: r)
      ..trial = TimeTravelState(
        branch: 'main',
        headSha: 'c6'.padRight(40, '0'),
        trialSha: 'c3'.padRight(40, '0'),
        at: DateTime(2026, 11, 3, 9, 5),
      );
    await _open(t, f);
    expect(find.byKey(const ValueKey('hist.card.save')), findsNothing);
  });
}
