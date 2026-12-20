import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field_store.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/proposal_banner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// A store whose discard never gets the proposal file removed.
class _StuckDiscardStore extends ContextFieldStore {
  const _StuckDiscardStore();

  @override
  bool discard(String projectPath, ContextProposal p) => false;
}

/// A proposals service that counts how often the banner reads the folder.
class _CountingProposals extends ProjectProposalsService {
  int reads = 0;

  _CountingProposals();

  @override
  List<ContextProposal> forField(
    String projectPath,
    ContextField field, {
    String? skill,
  }) {
    reads++;
    return super.forField(projectPath, field, skill: skill);
  }
}

void main() {
  late Directory proj;
  const proposals = ProjectProposalsService();
  const sources = ProjectSourcesService();
  const store = ContextFieldStore();
  setUp(() => proj = Directory.systemTemp.createTempSync('banner'));
  tearDown(() => proj.deleteSync(recursive: true));

  File rules() => File('${proj.path}/.brainiac/rules.md');
  File proposalFile(String id) =>
      File('${proj.path}/.brainiac/proposals/$id.json');

  void writeRules(String text) {
    rules().parent.createSync(recursive: true);
    rules().writeAsStringSync(text);
  }

  /// A source in the registry, cited by [by]; returns its id.
  String seedSource(
    String url, {
    String title = 'Docs',
    String by = 'prop-1',
    String provider = 'searxng',
  }) => sources
      .addAll(proj.path, [
        SourceDraft(url: url, title: title, provider: provider),
      ], usedBy: by)
      .single
      .id;

  ContextProposal seed({
    String id = 'prop-1',
    ContextField field = ContextField.rules,
    String? skill,
    String base = '- a',
    String content = '- a\n- b',
    String rationale = 'Aggiunge b [1]',
    List<String> sourceIds = const [],
    ProposalOrigin origin = ProposalOrigin.research,
    DateTime? createdAt,
  }) {
    final p = ContextProposal(
      id: id,
      field: field,
      skill: skill,
      origin: origin,
      createdAt: createdAt ?? DateTime(2026, 10, 3, 12),
      baseContent: base,
      content: content,
      rationale: rationale,
      sourceIds: sourceIds,
    );
    expect(proposals.save(proj.path, p), isTrue);
    return p;
  }

  Widget host({
    String? projectPath,
    ContextField field = ContextField.rules,
    String? skill,
    String? label,
    VoidCallback? onChanged,
    void Function(ContextProposal p)? onEdit,
    Future<bool> Function(Uri url)? openUrl,
    ContextFieldStore store = const ContextFieldStore(),
    ProjectProposalsService proposals = const ProjectProposalsService(),
    Object? reloadToken,
  }) => MaterialApp(
    home: Scaffold(
      body: ProposalBanner(
        projectPath: projectPath ?? proj.path,
        field: field,
        skill: skill,
        label: label,
        onChanged: onChanged,
        onEdit: onEdit,
        openUrl: openUrl,
        store: store,
        proposals: proposals,
        reloadToken: reloadToken,
      ),
    ),
  );

  Future<void> openReview(WidgetTester t) async {
    await t.tap(find.byKey(const Key('proposal-review')));
    await t.pumpAndSettle();
  }

  group('banner', () {
    testWidgets('says what is waiting: how many sources, from where, when', (
      t,
    ) async {
      writeRules('- a');
      seed(sourceIds: [seedSource('https://s.dev')]);
      await t.pumpWidget(host());

      expect(find.textContaining('Proposta'), findsOneWidget);
      expect(find.textContaining('1 fonte'), findsOneWidget);
      expect(find.textContaining('1 fonti'), findsNothing);
      expect(find.textContaining('da ricerca'), findsOneWidget);
      expect(find.textContaining('03/10'), findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('plural sources, the agent as origin, and the older ones', (
      t,
    ) async {
      final a = seedSource('https://s.dev/a');
      final b = seedSource('https://s.dev/b');
      seed(id: 'prop-old', createdAt: DateTime(2026, 9, 1), content: 'vecchia');
      seed(
        id: 'prop-new',
        createdAt: DateTime(2026, 10, 3),
        origin: ProposalOrigin.agent,
        sourceIds: [a, b],
      );
      await t.pumpWidget(host());

      expect(find.textContaining('2 fonti'), findsOneWidget);
      expect(find.textContaining("dall'agente"), findsOneWidget);
      expect(find.text('+1 altre'), findsOneWidget);
    });

    testWidgets('a proposal with no sources says so', (t) async {
      seed(origin: ProposalOrigin.agent);
      await t.pumpWidget(host());
      expect(find.textContaining('nessuna fonte'), findsOneWidget);
    });

    testWidgets('renders nothing when there is no proposal', (t) async {
      seed(field: ContextField.description);
      await t.pumpWidget(host());

      expect(find.byKey(const Key('proposal-review')), findsNothing);
      expect(find.textContaining('Proposta'), findsNothing);
      expect(find.byIcon(Icons.auto_awesome), findsNothing);
    });

    testWidgets('reads the proposals again when its reload token changes, '
        'as the panels do when a research ends', (t) async {
      await t.pumpWidget(host(reloadToken: 0));
      expect(find.byKey(const Key('proposal-review')), findsNothing);

      seed();
      await t.pumpWidget(host(reloadToken: 1));

      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a parent that rebuilds for any other reason does not make '
        'it read the folder again', (t) async {
      final counting = _CountingProposals();
      await t.pumpWidget(host(proposals: counting, reloadToken: 0));
      expect(counting.reads, 1);

      // Typing in the editor beside it, a label, a callback: same token.
      seed();
      await t.pumpWidget(host(proposals: counting, reloadToken: 0));
      await t.pumpWidget(
        host(proposals: counting, reloadToken: 0, label: 'altro'),
      );
      await t.pumpWidget(
        host(proposals: counting, reloadToken: 0, onChanged: () {}),
      );
      expect(counting.reads, 1);
      expect(
        find.byKey(const Key('proposal-review')),
        findsNothing,
        reason: 'what it showed is what it showed',
      );

      await t.pumpWidget(host(proposals: counting, reloadToken: 1));
      expect(counting.reads, 2);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a banner with no token reads once and when it is pointed '
        'elsewhere', (t) async {
      final counting = _CountingProposals();
      final other = Directory.systemTemp.createTempSync('banner_other');
      addTearDown(() => other.deleteSync(recursive: true));

      await t.pumpWidget(host(proposals: counting));
      await t.pumpWidget(host(proposals: counting, label: 'x'));
      expect(counting.reads, 1);

      await t.pumpWidget(host(proposals: counting, projectPath: other.path));
      expect(counting.reads, 2, reason: 'another project');
      await t.pumpWidget(
        host(
          proposals: counting,
          projectPath: other.path,
          field: ContextField.plan,
        ),
      );
      expect(counting.reads, 3, reason: 'another field');
      await t.pumpWidget(
        host(
          proposals: counting,
          projectPath: other.path,
          field: ContextField.skill,
          skill: 'a',
        ),
      );
      expect(counting.reads, 4, reason: 'a skill');
      await t.pumpWidget(
        host(
          proposals: counting,
          projectPath: other.path,
          field: ContextField.skill,
          skill: 'b',
        ),
      );
      expect(counting.reads, 5, reason: 'another skill');
    });

    testWidgets('the review still looks again before it opens', (t) async {
      final counting = _CountingProposals();
      seed();
      await t.pumpWidget(host(proposals: counting, reloadToken: 0));
      expect(counting.reads, 1);

      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();

      expect(counting.reads, 2);
      expect(find.byKey(const Key('proposal-accept')), findsOneWidget);
    });

    testWidgets('a label replaces the leading word', (t) async {
      seed(field: ContextField.skill, skill: 'deploy');
      await t.pumpWidget(
        host(
          field: ContextField.skill,
          skill: 'deploy',
          label: 'Nuova skill proposta: deploy',
        ),
      );

      expect(
        find.textContaining('Nuova skill proposta: deploy · '),
        findsOneWidget,
      );
    });
  });

  group('review', () {
    testWidgets('shows the diff, the rationale and the sources; Accetta '
        'writes the field and removes the proposal', (t) async {
      writeRules('- a');
      seed(sourceIds: [seedSource('https://s.dev', title: 'Guida')]);
      var changed = 0;
      await t.pumpWidget(host(onChanged: () => changed++));

      await openReview(t);

      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- b'),
        ),
        findsOneWidget,
      );
      expect(find.text('Aggiunge b [1]'), findsOneWidget);
      expect(find.textContaining('[1] Guida'), findsOneWidget);
      expect(find.textContaining('s.dev'), findsOneWidget);
      expect(find.byKey(const Key('proposal-stale-warning')), findsNothing);
      // The field has not been touched by merely looking.
      expect(rules().readAsStringSync(), '- a');

      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();

      expect(rules().readAsStringSync(), '- a\n- b');
      expect(proposalFile('prop-1').existsSync(), isFalse);
      expect(changed, 1);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    testWidgets('unchanged lines show grey, removed ones red', (t) async {
      writeRules('- a\n- b');
      seed(base: '- a\n- b', content: '- a\n- c');
      await t.pumpWidget(host());
      await openReview(t);

      expect(
        find.descendant(
          of: find.byKey(const Key('diff-removed')),
          matching: find.text('- b'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- c'),
        ),
        findsOneWidget,
      );
      expect(find.text('- a'), findsOneWidget);
    });

    testWidgets('a field edited after the proposal is flagged', (t) async {
      writeRules('- a');
      seed();
      await t.pumpWidget(host());
      writeRules('- a\n- scritta dopo');

      await openReview(t);

      expect(find.byKey(const Key('proposal-stale-warning')), findsOneWidget);
      expect(
        find.textContaining('Il campo è cambiato dopo la proposta'),
        findsOneWidget,
      );
      // The comparison is with what is written now.
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-removed')),
          matching: find.text('- scritta dopo'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Scarta removes the proposal and leaves the field alone', (
      t,
    ) async {
      writeRules('- a');
      final id = seedSource('https://s.dev');
      seed(sourceIds: [id]);
      var changed = 0;
      await t.pumpWidget(host(onChanged: () => changed++));

      await openReview(t);
      await t.tap(find.byKey(const Key('proposal-discard')));
      await t.pumpAndSettle();

      expect(proposalFile('prop-1').existsSync(), isFalse);
      expect(rules().readAsStringSync(), '- a');
      expect(sources.list(proj.path), isEmpty, reason: 'only it cited it');
      expect(changed, 1);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
    });

    testWidgets('a proposal that went away since the banner was drawn '
        'is not reviewed from memory', (t) async {
      writeRules('- a');
      seed();
      await t.pumpWidget(host());
      proposalFile('prop-1').deleteSync();

      await t.tap(find.byKey(const Key('proposal-review')));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('proposal-accept')), findsNothing);
      expect(find.byKey(const Key('proposal-review')), findsNothing);
      expect(rules().readAsStringSync(), '- a');
    });

    testWidgets('closing the review without a choice changes nothing', (
      t,
    ) async {
      writeRules('- a');
      seed();
      var changed = 0;
      await t.pumpWidget(host(onChanged: () => changed++));

      await openReview(t);
      await t.tapAt(const Offset(5, 5)); // the barrier
      await t.pumpAndSettle();

      expect(proposalFile('prop-1').existsSync(), isTrue);
      expect(rules().readAsStringSync(), '- a');
      expect(changed, 0);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('Modifica only with onEdit, and hands the proposal over '
        'without touching anything', (t) async {
      writeRules('- a');
      seed();
      await t.pumpWidget(host());
      await openReview(t);
      expect(find.byKey(const Key('proposal-edit')), findsNothing);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();

      final edited = <String>[];
      await t.pumpWidget(host(onEdit: (p) => edited.add(p.id)));
      await openReview(t);
      await t.tap(find.byKey(const Key('proposal-edit')));
      await t.pumpAndSettle();

      expect(edited, ['prop-1']);
      expect(proposalFile('prop-1').existsSync(), isTrue);
      expect(rules().readAsStringSync(), '- a');
    });

    testWidgets('a field that cannot be written keeps the proposal and '
        'says so', (t) async {
      seed(
        field: ContextField.plan,
        base: '',
        content: 'solo prosa, niente passi',
      );
      var changed = 0;
      await t.pumpWidget(
        host(field: ContextField.plan, onChanged: () => changed++),
      );

      await openReview(t);
      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();

      expect(
        find.text('Non sono riuscito a scrivere il campo'),
        findsOneWidget,
      );
      expect(proposalFile('prop-1').existsSync(), isTrue);
      expect(changed, 0);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a discard that did not go through changes nothing and says '
        'so', (t) async {
      writeRules('- a');
      seed();
      var changed = 0;
      await t.pumpWidget(
        host(onChanged: () => changed++, store: const _StuckDiscardStore()),
      );

      await openReview(t);
      await t.tap(find.byKey(const Key('proposal-discard')));
      await t.pumpAndSettle();

      expect(
        find.text('Non sono riuscito a scartare la proposta'),
        findsOneWidget,
      );
      expect(proposalFile('prop-1').existsSync(), isTrue);
      expect(changed, 0);
      expect(find.byKey(const Key('proposal-review')), findsOneWidget);
    });

    testWidgets('a plan is compared in the form accept will write it', (
      t,
    ) async {
      store.write(proj.path, ContextField.plan, '- [ ] uno');
      seed(
        field: ContextField.plan,
        base: store.read(proj.path, ContextField.plan),
        content: '- [ ] uno\n- [ ] due',
      );
      await t.pumpWidget(host(field: ContextField.plan));
      await openReview(t);

      // The title and the blank line are not "removed": accept keeps them.
      expect(find.byKey(const Key('diff-removed')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- [ ] due'),
        ),
        findsOneWidget,
      );
      expect(find.text('# Piano'), findsOneWidget);
    });

    testWidgets('a step ticked after the proposal stays ticked: the diff '
        'does not show it reopening, and accept keeps it', (t) async {
      store.write(proj.path, ContextField.plan, '- [ ] uno\n- [ ] due');
      seed(
        field: ContextField.plan,
        base: store.read(proj.path, ContextField.plan),
        content: '- [ ] uno\n- [ ] due\n- [ ] tre',
      );
      await t.pumpWidget(host(field: ContextField.plan));
      // The step is done while the proposal waits.
      store.write(proj.path, ContextField.plan, '- [x] uno\n- [ ] due');

      await openReview(t);

      expect(find.byKey(const Key('proposal-stale-warning')), findsOneWidget);
      expect(find.byKey(const Key('diff-removed')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- [ ] tre'),
        ),
        findsOneWidget,
      );
      // Only the new step is a change; the ticked one is among the unchanged.
      expect(find.byKey(const Key('diff-added')), findsOneWidget);
      expect(find.text('- [ ] uno'), findsNothing);

      await t.tap(find.byKey(const Key('proposal-accept')));
      await t.pumpAndSettle();

      expect(
        File('${proj.path}/.brainiac/plan.md').readAsStringSync(),
        contains('- [x] uno'),
      );
    });

    testWidgets('a trailing newline alone is no change: no phantom empty '
        'row', (t) async {
      writeRules('- a\n');
      seed(base: '- a\n', content: '- a\n- b');
      await t.pumpWidget(host());
      await openReview(t);

      expect(find.byKey(const Key('diff-removed')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- b'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a proposal that empties the field shows only removals', (
      t,
    ) async {
      writeRules('- a\n- b');
      seed(base: '- a\n- b', content: '');
      await t.pumpWidget(host());
      await openReview(t);

      expect(find.byKey(const Key('diff-added')), findsNothing);
      expect(find.byKey(const Key('diff-removed')), findsNWidgets(2));
    });

    group('a proposal that throws most of the text away', () {
      Future<void> review(
        WidgetTester t, {
        required String now,
        required String content,
        ContextField field = ContextField.rules,
      }) async {
        if (field == ContextField.rules) writeRules(now);
        seed(field: field, base: now, content: content);
        await t.pumpWidget(host(field: field));
        await openReview(t);
      }

      const warning = Key('proposal-removal-warning');

      testWidgets('is flagged when it removes more than half of the lines', (
        t,
      ) async {
        await review(t, now: '- a\n- b\n- c\n- d', content: '- a');

        expect(find.byKey(warning), findsOneWidget);
        expect(
          find.text('La proposta toglie più di metà del testo attuale'),
          findsOneWidget,
        );
        // The diff is still there to read.
        expect(find.byKey(const Key('diff-removed')), findsNWidgets(3));
      });

      testWidgets('exactly half is not more than half', (t) async {
        await review(t, now: '- a\n- b\n- c\n- d', content: '- a\n- b');
        expect(find.byKey(warning), findsNothing);
      });

      testWidgets('blank lines are not counted', (t) async {
        // Two lines of text, three blank: one of two is half, not more.
        await review(t, now: '- a\n\n\n- b\n\n', content: '- a');
        expect(find.byKey(warning), findsNothing);

        await t.pumpWidget(const SizedBox());
        proposalFile('prop-1').deleteSync();
        // Two of three is more than half.
        await review(t, now: '- a\n\n- b\n\n- c', content: '- a');
        expect(find.byKey(warning), findsOneWidget);
      });

      testWidgets('a rewrite that keeps few lines is flagged, one that adds '
          'is not', (t) async {
        await review(t, now: '- a\n- b\n- c', content: '- x\n- y\n- z');
        expect(find.byKey(warning), findsOneWidget);

        await t.pumpWidget(const SizedBox());
        proposalFile('prop-1').deleteSync();
        await review(t, now: '- a\n- b', content: '- a\n- b\n- c\n- d');
        expect(find.byKey(warning), findsNothing);
      });

      testWidgets('emptying the field is flagged', (t) async {
        await review(t, now: '- a\n- b', content: '');
        expect(find.byKey(warning), findsOneWidget);
      });

      testWidgets('a field with nothing in it has nothing to lose', (t) async {
        await review(
          t,
          now: '',
          content: '- nuova',
          field: ContextField.description,
        );
        expect(find.byKey(warning), findsNothing);
      });

      testWidgets('sits with the stale warning, not instead of it', (t) async {
        writeRules('- a\n- b\n- c\n- d');
        seed(base: '- a', content: '- a\n- e');
        await t.pumpWidget(host());
        await openReview(t);

        // The field changed since the proposal (stale), and the proposal
        // drops three of its four lines.
        expect(find.byKey(const Key('proposal-stale-warning')), findsOneWidget);
        expect(find.byKey(warning), findsOneWidget);
      });
    });

    testWidgets('a description is shown cut at the cap it will be written '
        'with', (t) async {
      final cap = ProjectDescriptionService.maxChars;
      seed(
        field: ContextField.description,
        base: '',
        content: 'a' * (cap + 50),
      );
      await t.pumpWidget(host(field: ContextField.description));
      await openReview(t);

      final added = find.descendant(
        of: find.byKey(const Key('diff-added')),
        matching: find.byType(Text),
      );
      final texts = [for (final w in t.widgetList<Text>(added)) w.data];
      expect(texts, contains('a' * cap));
      expect(texts, isNot(contains('a' * (cap + 50))));
    });

    testWidgets('long runs of unchanged lines fold into one row', (t) async {
      final body = List.generate(10, (i) => 'riga $i').join('\n');
      writeRules(body);
      seed(base: body, content: '$body\nultima');
      await t.pumpWidget(host());
      await openReview(t);

      expect(find.text('… 10 righe invariate'), findsOneWidget);
      expect(find.text('riga 3'), findsNothing);
      expect(find.text('ultima'), findsOneWidget);
    });

    testWidgets('three unchanged lines or fewer stay visible', (t) async {
      writeRules('a\nb\nc\nd');
      seed(base: 'a\nb\nc\nd', content: 'a\nb\nc\nX');
      await t.pumpWidget(host());
      await openReview(t);

      expect(find.textContaining('invariate'), findsNothing);
      expect(find.text('b'), findsOneWidget);
    });

    testWidgets('a field that does not exist yet shows only additions', (
      t,
    ) async {
      seed(base: '', content: '- nuova');
      await t.pumpWidget(host());
      await openReview(t);

      expect(find.byKey(const Key('diff-removed')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('diff-added')),
          matching: find.text('- nuova'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('sources keep the numbers the rationale cites, also when '
        'one left the registry', (t) async {
      final kept = seedSource('https://s.dev/due', title: 'Due');
      seed(rationale: 'a [1] e b [2]', sourceIds: ['src-gone', kept]);
      await t.pumpWidget(host());
      await openReview(t);

      expect(
        find.textContaining('[1] fonte non più nel registro'),
        findsOneWidget,
      );
      expect(find.textContaining('[2] Due'), findsOneWidget);
    });

    testWidgets('fits a phone: long lines and sources wrap, nothing '
        'overflows', (t) async {
      t.view.physicalSize = const Size(360, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final long = List.generate(30, (i) => 'parola$i').join(' ');
      writeRules('- a');
      seed(
        content: '- a\n$long',
        rationale: long,
        sourceIds: [
          seedSource(
            'https://esempio.example.org/una/pagina/molto/lunga',
            title: long,
          ),
        ],
      );
      await t.pumpWidget(host());
      await openReview(t);

      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('proposal-accept')), findsOneWidget);
    });

    testWidgets('tapping a source opens it in the browser, http(s) only', (
      t,
    ) async {
      final web = seedSource('https://s.dev/pagina', title: 'Pagina');
      final local = seedSource('file:///etc/passwd', title: 'Locale');
      seed(sourceIds: [web, local]);
      final opened = <Uri>[];
      await t.pumpWidget(
        host(
          openUrl: (u) async {
            opened.add(u);
            return true;
          },
        ),
      );
      await openReview(t);

      await t.tap(find.textContaining('[1] Pagina'));
      await t.pump();
      expect(opened, [Uri.parse('https://s.dev/pagina')]);

      await t.tap(find.textContaining('[2] Locale'));
      await t.pump();
      expect(opened, hasLength(1), reason: 'file: is never launched');
      expect(find.text('Non riesco ad aprire il link'), findsOneWidget);
    });
  });
}
