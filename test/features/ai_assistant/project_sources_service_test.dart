import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  const svc = ProjectSourcesService();
  setUp(() => dir = Directory.systemTemp.createTempSync('sources'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('empty project → no sources', () => expect(svc.list(dir.path), isEmpty));

  test('addAll assigns ids, caps excerpts, links the proposal', () {
    final added = svc.addAll(
      dir.path,
      [
        SourceDraft(
          url: 'https://a.dev',
          title: 'A',
          provider: 'searxng',
          excerpt: 'x' * 900,
        ),
        const SourceDraft(url: 'https://b.dev', title: 'B', provider: 'ddg'),
      ],
      usedBy: 'prop-1',
      now: DateTime(2026, 10, 13),
    );
    final idPattern = RegExp(r'^src-[0-9a-f]{8}(-\d+)?$');
    expect(added.map((s) => s.id), everyElement(matches(idPattern)));
    expect(
      added.first.id,
      isNot(added.last.id),
      reason: 'different urls, different ids',
    );
    expect(added.first.excerpt.length, ProjectSourcesService.maxExcerpt);
    expect(
      svc.list(dir.path).every((s) => s.usedBy.contains('prop-1')),
      isTrue,
    );
  });

  test('the same url is merged, not duplicated', () {
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng'),
    ], usedBy: 'p1');
    final again = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng'),
    ], usedBy: 'p2');
    expect(svc.list(dir.path), hasLength(1));
    expect(again.single.usedBy, ['p1', 'p2']);
  });

  test(
    'releaseProposal drops orphaned non-manual sources, keeps manual ones',
    () {
      svc.addAll(dir.path, [
        const SourceDraft(
          url: 'https://a.dev',
          title: 'A',
          provider: 'searxng',
        ),
      ], usedBy: 'p1');
      svc.addAll(dir.path, [
        const SourceDraft(url: 'https://m.dev', title: 'M', provider: 'manual'),
      ], usedBy: 'p1');
      svc.addAll(dir.path, [
        const SourceDraft(url: 'https://c.dev', title: 'C', provider: 'ddg'),
      ], usedBy: 'p2');
      svc.releaseProposal(dir.path, 'p1');
      expect(svc.list(dir.path).map((s) => s.url), [
        'https://m.dev',
        'https://c.dev',
      ]);
    },
  );

  test('a corrupt file reads as empty and is set aside before a write', () {
    svc.file(dir.path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{oops');
    expect(svc.list(dir.path), isEmpty);
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'manual'),
    ]);
    expect(svc.list(dir.path), hasLength(1));
    expect(
      dir
          .listSync(recursive: true)
          .whereType<File>()
          .any((f) => f.path.contains('sources.json.corrupt-')),
      isTrue,
    );
  });

  test('remove deletes by id', () {
    final s = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'manual'),
    ]).single;
    expect(svc.remove(dir.path, s.id), isTrue);
    expect(svc.list(dir.path), isEmpty);
  });

  test('a non-empty excerpt fills an empty one on merge, never replaces', () {
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
    ]);
    svc.addAll(dir.path, [
      const SourceDraft(
        url: 'https://a.dev',
        title: 'A',
        provider: 'ddg',
        excerpt: 'first',
      ),
    ]);
    final kept = svc.addAll(dir.path, [
      const SourceDraft(
        url: 'https://a.dev',
        title: 'A',
        provider: 'ddg',
        excerpt: 'second',
      ),
    ]);
    expect(kept.single.excerpt, 'first');
  });

  test('adding by hand a url a proposal found first keeps it on release', () {
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'searxng'),
    ], usedBy: 'p1');
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'manual'),
    ]);
    svc.releaseProposal(dir.path, 'p1');
    final left = svc.list(dir.path).single;
    expect(left.provider, 'manual');
    expect(left.usedBy, isEmpty);
  });

  test('one damaged entry is skipped and set aside, the rest survive', () {
    svc.file(dir.path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '[{"id":"src-4","url":"https://ok.dev","title":"Ok","provider":"ddg"},'
        '{"id":7}]',
      );
    expect(svc.list(dir.path).map((s) => s.url), ['https://ok.dev']);
    final added = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://n.dev', title: 'N', provider: 'manual'),
    ]);
    expect(added.single.id, ProjectSourcesService.idFor('https://n.dev'));
    expect(svc.list(dir.path).map((s) => s.url), [
      'https://ok.dev',
      'https://n.dev',
    ]);
    expect(
      dir
          .listSync(recursive: true)
          .whereType<File>()
          .any((f) => f.path.contains('sources.json.corrupt-')),
      isTrue,
    );
  });

  test('nothing to add (no drafts, blank urls) writes nothing', () {
    expect(svc.addAll(dir.path, const []), isEmpty);
    expect(
      svc.addAll(dir.path, [
        const SourceDraft(url: '  ', title: 'x', provider: 'manual'),
      ]),
      isEmpty,
    );
    expect(svc.file(dir.path).existsSync(), isFalse);
  });

  test('releasing a proposal nobody cites writes nothing', () {
    svc.releaseProposal(dir.path, 'ghost');
    expect(svc.file(dir.path).existsSync(), isFalse);
  });

  test('the registry survives a round trip through the file', () {
    svc.addAll(
      dir.path,
      [
        const SourceDraft(
          url: 'https://a.dev',
          title: 'A',
          provider: 'searxng',
          excerpt: 'hello',
        ),
      ],
      usedBy: 'p1',
      now: DateTime(2026, 10, 13, 9, 30),
    );
    final s = svc.list(dir.path).single;
    expect(s.addedAt, DateTime(2026, 10, 13, 9, 30));
    expect(s.excerpt, 'hello');
    expect(s.usedBy, ['p1']);
    expect(s.title, 'A');
    expect(s.provider, 'searxng');
  });

  test('FNV-1a 32 of the url, as 8 lowercase hex chars', () {
    // Reference vectors of the algorithm (offset 0x811c9dc5, prime 0x01000193).
    expect(ProjectSourcesService.idFor(''), 'src-811c9dc5');
    expect(ProjectSourcesService.idFor('a'), 'src-e40c292c');
    expect(ProjectSourcesService.idFor('foobar'), 'src-bf9cf968');
    // Over the UTF-8 bytes, not the UTF-16 code units.
    expect(ProjectSourcesService.idFor('https://è.dev'), 'src-779f9220');
    expect(ProjectSourcesService.idFor('https://a.dev'), 'src-bdd89590');
  });

  test('the same url removed and re-added gets the same id back', () {
    const draft = SourceDraft(
      url: 'https://a.dev',
      title: 'A',
      provider: 'ddg',
    );
    final first = svc.addAll(dir.path, [draft], usedBy: 'p1').single;
    svc.addAll(dir.path, [
      const SourceDraft(url: 'https://b.dev', title: 'B', provider: 'ddg'),
    ]);
    expect(svc.remove(dir.path, first.id), isTrue);
    final again = svc.addAll(dir.path, [draft]).single;
    expect(again.id, first.id, reason: 'citations by id survive a re-add');
  });

  test('the id of a deleted source is not handed to another page', () {
    final a = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
    ]).single;
    final b = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://b.dev', title: 'B', provider: 'ddg'),
    ]).single;
    svc.remove(dir.path, b.id); // the newest one: max+1 used to reuse its id
    final c = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://c.dev', title: 'C', provider: 'ddg'),
    ]).single;
    expect({a.id, b.id, c.id}, hasLength(3));
  });

  test('an id already taken by a different url gets -2, then -3', () {
    final taken = ProjectSourcesService.idFor('https://a.dev');
    svc.file(dir.path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '[{"id":"$taken","url":"https://other.dev","title":"O","provider":"ddg"}]',
      );
    final first = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
    ]).single;
    expect(first.id, '$taken-2');

    // Re-adding the same url merges; it does not take another suffix.
    final again = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
    ]).single;
    expect(again.id, '$taken-2');
    expect(svc.list(dir.path), hasLength(2));

    // A third url on the same hash walks past -2.
    svc
        .file(dir.path)
        .writeAsStringSync(
          '[{"id":"$taken","url":"https://other.dev","title":"O","provider":"ddg"},'
          '{"id":"$taken-2","url":"https://other2.dev","title":"O2","provider":"ddg"}]',
        );
    final third = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
    ]).single;
    expect(third.id, '$taken-3');
  });

  test('two urls in the same call never share an id', () {
    final taken = ProjectSourcesService.idFor('https://a.dev');
    svc.file(dir.path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '[{"id":"$taken","url":"https://other.dev","title":"O","provider":"ddg"}]',
      );
    final added = svc.addAll(dir.path, [
      const SourceDraft(url: 'https://a.dev', title: 'A', provider: 'ddg'),
      const SourceDraft(url: 'https://b.dev', title: 'B', provider: 'ddg'),
    ]);
    expect(added.map((s) => s.id).toSet(), hasLength(2));
  });
}
