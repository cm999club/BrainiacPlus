import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/update_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

HistoryFakes _fakes() =>
    HistoryFakes(reader: FakeReader(commits: [commit('c1', 'feat: first')]));

Future<void> _open(
  WidgetTester t,
  HistoryFakes f,
  Widget Function(BuildContext) open,
) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: f.overrides,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () =>
                    showDialog<void>(context: context, builder: open),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('apri'));
  await t.pumpAndSettle();
}

Widget _update(BuildContext _) => const UpdateDialog(projectPath: kRoot);

void main() {
  testWidgets('update shows what arrives and fast-forwards', (t) async {
    final f = _fakes();
    f.save.preview = UpdatePreview(incoming: [commit('n1', 'fix: dal sito')]);
    await _open(t, f, _update);
    expect(find.text('fix: dal sito'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('hist.update.ok')));
    await t.pumpAndSettle();
    expect(f.save.calls, ['ff']);
  });

  testWidgets('update warns before bringing back thrown-away commits', (
    t,
  ) async {
    final f = _fakes();
    final back = commit('n1', 'feat: buttato');
    f.save.preview = UpdatePreview(incoming: [back], thrownAway: [back.sha]);
    await _open(t, f, _update);
    expect(
      find.textContaining('Tornano dei commit che avevi buttato via'),
      findsOneWidget,
    );
    expect(find.text('Sì, riportali'), findsOneWidget);
  });

  testWidgets('diverged says so and offers no update', (t) async {
    final f = _fakes();
    f.save.preview = UpdatePreview(
      diverged: true,
      incoming: [commit('n1', 'x')],
    );
    await _open(t, f, _update);
    expect(find.text(kDivergedText), findsOneWidget);
    expect(find.byKey(const ValueKey('hist.update.ok')), findsNothing);
  });

  testWidgets('up to date', (t) async {
    await _open(t, _fakes(), _update);
    expect(find.text('Sei già aggiornato con GitHub.'), findsOneWidget);
  });
}
