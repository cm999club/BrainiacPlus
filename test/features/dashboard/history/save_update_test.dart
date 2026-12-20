import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/save_version_dialog.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/update_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'history_fakes.dart';

import '../../../support/find_tooltip.dart';

Future<ProcessRunResult> _no(List<String> _) async =>
    const ProcessRunResult.failed('no');

class _Publisher extends GhPublisher {
  _Publisher({this.pushStderr})
    : super(gh: (_, _) async => const ProcessRunResult.ok(''), git: _no);
  final String? pushStderr;
  final pushed = <String>[];

  @override
  Future<OutgoingFacts> inspect(String root, {required bool first}) async =>
      const OutgoingFacts(
        repo: ProjectRepo(isGitRoot: true, hasOrigin: true, repo: 'me/app'),
        branch: 'main',
        commits: [
          OutgoingCommit(
            sha: 'abcdef1234',
            authorName: 'Persona',
            authorEmail: 'persona@example.it',
            committerEmail: 'persona@example.it',
          ),
        ],
      );

  @override
  Future<ProcessRunResult> push(String root, String branch) async {
    pushed.add(branch);
    return pushStderr == null
        ? const ProcessRunResult.ok('')
        : ProcessRunResult(exitCode: 1, stdout: '', stderr: pushStderr!);
  }
}

HistoryFakes _fakes() => HistoryFakes(
  reader: FakeReader(
    commits: [commit('c1', 'feat: first')],
    changes: const [
      WorkingChange(
        path: 'lib/a.dart',
        code: ' M',
        untracked: false,
        secret: false,
      ),
      WorkingChange(
        path: 'notes.md',
        code: '??',
        untracked: true,
        secret: false,
      ),
      WorkingChange(path: '.env', code: '??', untracked: true, secret: true),
    ],
  ),
  answer: 'feat: add a',
);

Future<void> _open(
  WidgetTester t,
  HistoryFakes f,
  Widget Function(BuildContext) open, {
  _Publisher? publisher,
}) async {
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...f.overrides,
        historyPublisherProvider.overrideWithValue(publisher ?? _Publisher()),
        ghAuthProvider.overrideWith(
          (ref) async => const GhAuth(installed: true, activeLogin: 'me'),
        ),
      ],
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

Widget _save(BuildContext _) => const SaveVersionDialog(projectPath: kRoot);
Widget _update(BuildContext _) => const UpdateDialog(projectPath: kRoot);

bool? _checked(WidgetTester t, String path) => t
    .widget<CheckboxListTile>(find.byKey(ValueKey('hist.save.file.$path')))
    .value;

void main() {
  testWidgets('a secret is unchecked and cannot be ticked', (t) async {
    await _open(t, _fakes(), _save);
    expect(_checked(t, '.env'), isFalse);
    final tile = t.widget<CheckboxListTile>(
      find.byKey(const ValueKey('hist.save.file..env')),
    );
    expect(tile.onChanged, isNull);
    expect(findTooltip('Segreto: non si salva'), findsOneWidget);
    expect(_checked(t, 'lib/a.dart'), isTrue);
  });

  testWidgets('the message is proposed from the diff', (t) async {
    final f = _fakes();
    await _open(t, f, _save);
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.save.message')),
    );
    expect(field.controller!.text, 'feat: add a');
    expect(f.llm.asked.single.first.content, contains('commit messages'));
  });

  testWidgets('In italiano asks again in Italian', (t) async {
    final f = _fakes();
    await _open(t, f, _save);
    f.llm.answer = 'feat: aggiunta a';
    await t.tap(find.byKey(const ValueKey('hist.save.italian')));
    await t.pumpAndSettle();
    expect(f.llm.asked.last.first.content, contains('in italiano'));
    final field = t.widget<TextField>(
      find.byKey(const ValueKey('hist.save.message')),
    );
    expect(field.controller!.text, 'feat: aggiunta a');
  });

  testWidgets('Salva versione saves the ticked files', (t) async {
    final f = _fakes();
    await _open(t, f, _save);
    await t.tap(find.byKey(const ValueKey('hist.save.file.notes.md')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('hist.save.ok')));
    await t.pumpAndSettle();
    expect(f.save.calls, ['save lib/a.dart | feat: add a']);
  });

  testWidgets('Salva e pubblica asks with the GitHub words and pushes on yes', (
    t,
  ) async {
    final f = _fakes();
    final pub = _Publisher();
    await _open(t, f, _save, publisher: pub);
    await t.tap(find.byKey(const ValueKey('hist.save.publish')));
    await t.pumpAndSettle();
    expect(
      find.text('Push su GitHub come me: me/app, branch main, 1 commit.'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('hist.publish.confirm')));
    await t.pumpAndSettle();
    expect(pub.pushed, ['main']);
  });

  testWidgets('no to the push pushes nothing; a rejected push is explained', (
    t,
  ) async {
    final f = _fakes();
    final pub = _Publisher(
      pushStderr: ' ! [rejected] main -> main (fetch first)',
    );
    await _open(t, f, _save, publisher: pub);
    await t.tap(find.byKey(const ValueKey('hist.save.publish')));
    await t.pumpAndSettle();
    await t.tap(find.text('Non ora'));
    await t.pumpAndSettle();
    expect(pub.pushed, isEmpty);
    expect(f.save.calls, hasLength(1));
  });

  testWidgets('a rejected push is explained', (t) async {
    final f = _fakes();
    final pub = _Publisher(
      pushStderr: ' ! [rejected] main -> main (fetch first)',
    );
    await _open(t, f, _save, publisher: pub);
    await t.tap(find.byKey(const ValueKey('hist.save.publish')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('hist.publish.confirm')));
    await t.pumpAndSettle();
    expect(find.text(kPushBehindText), findsOneWidget);
  });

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
